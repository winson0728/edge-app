# Relayfield 對講伺服器 Helm chart

Relayfield 是自研的群組對講（PTT）伺服器：Node 22 加 mediasoup WebRTC 語音與影像、值班台網頁、離線地圖、地端 AI 回報（STT、LLM、TTS）。這個 chart 把它裝在 Edge 節點的 K3s／RKE2 上，可以從 Rancher Apps 一鍵安裝。

> 這個 chart 跟 `edgeai-ptt-gateway`（以 Asterisk ARI 為媒體面的骨架）是不同設計，兩者互不取代。

## 固定的設計與限制

| 項目 | 設定 | 原因 |
|---|---|---|
| 網路 | `hostNetwork: true`，沒有 Service | mediasoup 要對外宣告節點的真實位址，所有連線共用一個媒體埠，NodePort 轉不了 |
| 副本 | `replicas: 1`、`strategy: Recreate` | 登入階段與發話權在記憶體裡；主機網路也不能兩份同時綁埠 |
| 權限 | uid／gid 1000、`runAsNonRoot`、唯讀根檔案系統、drop ALL | 伺服器只寫 `/data` |
| 健康檢查 | readiness 與 liveness 都打 `GET /api/config`（HTTPS） | |

因此：

- **每個節點只能跑一份。** 容器宣告了 hostPort，排程器會避開已經有一份在跑的節點；多節點叢集用 `nodeSelector` 指定節點。
- **30787 與 40000 不能被其他 NodePort 佔用。** 30787 在 K8s 預設 NodePort 範圍（30000–32767）內，排程器不會替 NodePort Service 檢查這個衝突；之後新增 NodePort 服務要避開 30787，主機上的其他程式也不能聽 30787、40000（UDP 與 TCP）。
- **Android App 的伺服器位址填 `https://<Edge 位址>:30787`**，並填團隊金鑰（存取金鑰）。值班台用瀏覽器開同一個網址。

## 安裝前準備

### 1. 映像

映像還沒有公開的 registry。預設值是 `relayfield:local`、`pullPolicy: Never`：在節點上建好（或從別處匯入）containerd，不經 registry，跟 `vlm-app` 的做法相同。

映像以後放哪裡尚待決定，三個選項：

1. 私有 GHCR，加 `imagePullSecrets`；
2. Lab 自架 Harbor（`edgeai-harbor` chart）；
3. 維持現狀：匯入節點，`pullPolicy: Never`（目前的預設）。

#### 在節點上建置並匯入（目前做法）

Relayfield 原始碼的根目錄有 multi-arch Dockerfile（`node:22-bookworm-slim`，amd64 與 arm64 都有）。在節點本機建置最簡單，架構自然對得上：

```bash
# 在 Edge 節點上，於 Relayfield 原始碼目錄
docker build -t relayfield:local .
docker save relayfield:local | sudo k3s ctr images import -      # RKE2：sudo /var/lib/rancher/rke2/bin/ctr -a /run/k3s/containerd/containerd.sock -n k8s.io images import -
sudo k3s crictl images | grep relayfield
```

節點上沒有 docker 時，可以在開發機用 buildx 建出指定架構的 tar，再複製過去匯入：

```bash
docker buildx build --platform linux/arm64 -t relayfield:local --output type=docker,dest=relayfield-arm64.tar .
docker buildx build --platform linux/amd64 -t relayfield:local --output type=docker,dest=relayfield-amd64.tar .
# 複製到節點後
sudo k3s ctr images import relayfield-arm64.tar
```

節點和開發機都沒有 docker 時，可以在叢集裡開一個臨時的 kaniko Pod，照 Dockerfile 建出 tar 再匯入（2026-12-01 在 edge-127 用過，約 1 分鐘）：

```bash
# 在節點上：原始碼解到 /tmp/relayfield-build/ctx（只需要 Dockerfile、.dockerignore、package*.json、server/、public/）
kubectl create namespace relayfield-build
kubectl -n relayfield-build run kaniko --restart=Never --image=gcr.io/kaniko-project/executor:v1.23.2 \
  --overrides='{"spec":{"containers":[{"name":"kaniko","image":"gcr.io/kaniko-project/executor:v1.23.2",
    "args":["--context=dir:///ctx","--dockerfile=/ctx/Dockerfile","--no-push","--destination=relayfield:local","--tar-path=/out/relayfield.tar"],
    "volumeMounts":[{"name":"ctx","mountPath":"/ctx","readOnly":true},{"name":"out","mountPath":"/out"}]}],
    "volumes":[{"name":"ctx","hostPath":{"path":"/tmp/relayfield-build/ctx","type":"Directory"}},
               {"name":"out","hostPath":{"path":"/tmp/relayfield-build/out","type":"DirectoryOrCreate"}}]}}'
kubectl -n relayfield-build wait pod/kaniko --for=jsonpath='{.status.phase}'=Succeeded --timeout=15m
sudo k3s ctr -n k8s.io images import /tmp/relayfield-build/out/relayfield.tar
kubectl delete namespace relayfield-build && sudo rm -rf /tmp/relayfield-build
```

建議另外打上版本標籤（例如 `relayfield:<git 短 sha>`），在表單的「映像標籤」填它，換版與退版比較清楚；`local` 只是沿用現有部署的習慣。

#### 推到 registry（決定選項 1 或 2 之後）

```bash
docker buildx create --use --name relayfield-builder          # 第一次
docker login <registry>                                         # 由使用者自己登入，不要把密碼寫進腳本
docker buildx build --platform linux/amd64,linux/arm64 \
  -t <registry>/<project>/relayfield:<tag> --push .
docker buildx imagetools inspect <registry>/<project>/relayfield:<tag>   # 確認兩個架構都在
```

mediasoup 安裝時會下載對應架構的預建 media worker；下載不到時在 Dockerfile 第一段自己編譯，用 QEMU 模擬另一個架構時會慢很多。

安裝時設定：

```yaml
image:
  repository: <registry>/<project>/relayfield
  tag: <tag>
  pullPolicy: IfNotPresent
imagePullSecrets:
  - name: <pull-secret>     # 私有 registry 才需要；Secret 要先在 namespace 裡建好
```

### 2. Namespace 與 TLS Secret

Rancher 安裝時會建 namespace（預設 `relayfield`）。預設 `tls.mode: existingSecret`，要先建好 `relayfield-tls`：

```bash
kubectl create namespace relayfield
kubectl -n relayfield create secret tls relayfield-tls --cert=server.crt --key=server.key
```

伺服器憑證要涵蓋手機連線用的每個 Edge 位址，由內部 CA 簽發；**Relayfield Android App 內建信任這張內部 CA**，手機不必另外安裝。簽發方式見 Relayfield 專案的 `AGENTS.md`「部署到 Jetson Thor」。瀏覽器要另外信任這張 CA，才不會跳警告、才能用麥克風。

### 3. 資料與地圖目錄

預設用 hostPath（部分 Edge 的 K3s 停用了 local-storage，沒有 StorageClass）：

- 資料 `/var/lib/relayfield/data`：不存在時由 kubelet 建立，再由 init container 只把這一層改成 uid 1000（`persistence.data.hostPath.fixOwnership`）。init container 以 root 跑、只有 `CHOWN` 能力；不想要它就設 `fixOwnership: false`，並把 `type` 改成 `Directory`，自己先 `mkdir -p` 再 `chown 1000:1000`。
- 地圖 `/var/lib/relayfield/maps`（唯讀掛載）：放 `taiwan.pmtiles`、`fonts/`、`sprites/`，約 260 MB，要另外複製進去。沒有圖資時網頁照常運作，只是沒有底圖。

改用 PVC：`persistence.data.type: pvc`（`storageClass` 留空 = 叢集預設，或填 `existingClaim`）。chart 建的 PVC 帶 `helm.sh/resource-policy: keep`，移除 release 時不會刪掉資料。

### 4. 主機防火牆

Pod 用主機網路，連線走主機的 INPUT 鏈，**主機防火牆會擋**（NodePort 經 DNAT 走 FORWARD，不受 ufw 的 INPUT 規則影響，所以其他 app 沒遇過）。節點開著 ufw 時要放行：

```bash
sudo ufw allow 30787/tcp
sudo ufw allow 40000/udp
sudo ufw allow 40000/tcp
```

沒放行時症狀是：節點本機 `curl https://<Edge 位址>:30787/api/config` 回 200，從其他機器連則逾時。

## 安裝

### Rancher

Apps → Charts → **Relayfield 對講伺服器** → 選叢集與 namespace → 依表單填：

- 映像：名稱、標籤、拉取策略；
- 網路：信令埠、媒體埠、對外宣告位址（留空 = 節點 `status.hostIP`）；
- 存取金鑰：既有 Secret，或留空自動產生；
- TLS 憑證：既有 Secret，或測試用自簽；
- 儲存、地端 AI、資源。

nodeSelector、tolerations、affinity、extraEnv 等進階參數用 **Edit YAML**。

### Helm CLI

```bash
helm install relayfield charts/relayfield/0.1.0 -n relayfield --create-namespace \
  --set rtc.addresses="<位址1>,<位址2>"
```

## 參數

| 參數 | 預設 | 說明 |
|---|---|---|
| `image.repository`／`tag`／`pullPolicy` | `relayfield`／`local`／`Never` | `tag` 留空 = appVersion |
| `imagePullSecrets` | `[]` | 私有 registry 的 pull secret |
| `server.port` | `30787` | 信令與網頁（HTTPS／WebSocket），`PORT` |
| `server.host` | `0.0.0.0` | `HOST` |
| `server.publicOrigin` | `""` | 選填，`PUBLIC_ORIGIN` |
| `rtc.enabled` | `true` | `RTC_ENABLED=1` |
| `rtc.port` | `40000` | 媒體埠，UDP 與 TCP，`RTC_PORT` |
| `rtc.addresses` | `""` | 逗號分隔 IP，`RTC_ADDRESSES`；留空 = 節點 `status.hostIP`（downward API） |
| `accessKey.existingSecret` | `""` | 含 `accessKey.secretKey`（`FLEET_ACCESS_KEY`）的 Secret；留空 = chart 產生 `<fullname>-access` |
| `accessKey.length` | `32` | 自動產生金鑰的長度 |
| `tls.mode` | `existingSecret` | `existingSecret` 或 `selfSigned` |
| `tls.existingSecret` | `relayfield-tls` | kubernetes.io/tls Secret 名稱 |
| `tls.selfSigned.ipAddresses`／`dnsNames` | `""` | 自簽憑證的 SAN，逗號分隔，至少填一個；`rtc.addresses` 會自動加入 |
| `tls.selfSigned.days` | `825` | 自簽憑證有效天數 |
| `persistence.data.type` | `hostPath` | `hostPath`、`pvc`、`emptyDir`（只給測試） |
| `persistence.data.hostPath.path`／`type`／`fixOwnership` | `/var/lib/relayfield/data`／`DirectoryOrCreate`／`true` | |
| `persistence.data.pvc.*` | `existingClaim: ""`、`storageClass: ""`、`size: 2Gi` | |
| `persistence.maps.enabled` | `true` | `false` = 不設 `MAP_DIR` |
| `persistence.maps.type` | `hostPath` | `hostPath` 或 `pvc` |
| `persistence.maps.hostPath.path` | `/var/lib/relayfield/maps` | |
| `persistence.maps.tiles` | `""` | 選填，`MAP_TILES`（預設 `taiwan.pmtiles`） |
| `ai.stt.url`／`model` | `""` | `AI_STT_URL`／`AI_STT_MODEL`；網址留空不啟用 |
| `ai.llm.url`／`model` | `""` | `AI_LLM_URL`／`AI_LLM_MODEL` |
| `ai.tts.url`／`model`／`sid` | `""` | `AI_TTS_URL`／`AI_TTS_MODEL`／`AI_TTS_SID` |
| `extraEnv` | `[]` | 其他環境變數 |
| `resources` | requests 50m／128Mi，limits 2／512Mi | |
| `probes.*` | readiness 10s；liveness 20s、失敗 3 次 | |
| `nodeSelector`／`tolerations`／`affinity`／`podAnnotations` | 空 | |

地端 AI 的三個服務通常是節點上的 systemd 服務、只聽 `127.0.0.1`；Pod 用主機網路，所以填 `http://127.0.0.1:<埠>` 就連得到。沒設時回報照常走人工流程。

## 機密資料

這個 chart 與 values 不含任何金鑰、密碼、憑證或內部位址。

### 存取金鑰 `FLEET_ACCESS_KEY`

- **引用既有 Secret**：`accessKey.existingSecret: <名稱>`，chart 不建 Secret。
- **由 chart 產生**：留空時建 `<fullname>-access`。第一次安裝用 `randAlphaNum` 產生；之後每次升級用 `lookup` 讀回原值，**不會重產**。移除 release 會一起刪掉這個 Secret，重新安裝就是新的金鑰，手機要重新輸入。

讀出金鑰：

```bash
kubectl -n relayfield get secret relayfield-access -o jsonpath='{.data.FLEET_ACCESS_KEY}' | base64 -d; echo
```

`helm template` 與 `--dry-run=client` 沒有叢集可查，每次都會顯示新的隨機值，這是正常的；實際安裝與升級才會沿用。

### TLS 憑證

- **引用既有 Secret**（`tls.mode: existingSecret`，建議）：用內部 CA 簽發，Android App 內建信任。
- **測試用自簽**（`tls.mode: selfSigned`）：chart 用 `genCA` 產生一張測試 CA，再簽一張涵蓋 `tls.selfSigned.ipAddresses`、`dnsNames` 與 `rtc.addresses` 的伺服器憑證，存在 `<fullname>-tls`（含 `ca.crt`）。升級時用 `lookup` 沿用，不會重產；要換憑證就刪掉這個 Secret 再升級，然後重啟 Pod。

  **手機需信任 CA。** 而且 Relayfield Android App 的 network security config 只信任系統 CA 與 App 內建的 Relayfield CA，**不信任使用者自行安裝的 CA**，所以自簽模式下 App 連不上，只適合用瀏覽器（值班台、手機 Chrome）測試。要讓 App 連自簽模式，得把這張 CA 放進 App 的 `res/raw` 重新建置。

  取出 CA：

  ```bash
  kubectl -n relayfield get secret relayfield-tls -o jsonpath='{.data.ca\.crt}' | base64 -d > relayfield-ca.crt
  ```

## 與 `deploy/k3s/relayfield.yaml` 的差異

用等價的 values（`rtc.addresses` 填原本的四個位址、`accessKey.existingSecret: relayfield-access`、資料 hostPath `type: Directory` 且 `fixOwnership: false`、地圖與 AI 照原值）渲染，Deployment 逐欄比對，差異只有：

| 欄位 | 原本 | chart | 說明 |
|---|---|---|---|
| `metadata.namespace` | `relayfield` | 由 Helm／Rancher 指定 | chart 不建 Namespace 物件 |
| labels 與 `spec.selector` | `app: relayfield` | `app.kubernetes.io/name`、`app.kubernetes.io/instance` 等標準標籤 | **selector 不可變**：從原本的 kubectl 部署換成 chart 前要先刪掉舊 Deployment |
| `containers[].ports` | 沒有 | 30787/TCP、40000/UDP、40000/TCP，帶 `hostPort` | 讓排程器知道這些埠被佔用，避免同節點跑兩份 |
| `enableServiceLinks` | 預設 true | `false` | 不注入其他 Service 的環境變數，避免跟 `PORT` 之類的名稱撞到 |
| `RTC_ADDRESSES` | 寫死四個位址 | 表單填；留空時改用 `$(RELAYFIELD_NODE_IP)`（downward API `status.hostIP`） | 每台 Edge 位址不同 |
| Secret | 手動建 `relayfield-access`、`relayfield-tls` | 可引用既有，或由 chart 產生 | |
| 預設 hostPath | `/home/nvidia/relayfield/{data,maps}` | `/var/lib/relayfield/{data,maps}`，資料目錄預設 `DirectoryOrCreate` 加 chown init container | 不依賴特定使用者家目錄；Thor 沿用舊路徑時在表單改回 |
| 地端 AI | 寫死三個端點與模型名稱 | 預設不設，表單選填 | 沒有地端 AI 的 Edge 也能裝 |

其餘欄位（hostNetwork、dnsPolicy、replicas、Recreate、securityContext、env、volumeMounts、probes、resources、volumes）都相同。

### 從原本的 kubectl 部署換成 chart（例如 Jetson Thor）

```bash
kubectl -n relayfield scale deploy/relayfield --replicas=0      # 先停，再備份 data
sudo cp -a /home/nvidia/relayfield/data /home/nvidia/relayfield/data.bak-$(date -u +%Y%m%d-%H%M%S)-stopped
kubectl -n relayfield delete deploy/relayfield                  # selector 不同，不能直接接手
```

再從 Rancher 安裝，namespace 選 `relayfield`，並設定：

```yaml
accessKey: {existingSecret: relayfield-access}       # 沿用原本的金鑰，手機不用改
tls: {mode: existingSecret, existingSecret: relayfield-tls}
persistence:
  data: {hostPath: {path: /home/nvidia/relayfield/data, type: Directory, fixOwnership: false}}
  maps: {hostPath: {path: /home/nvidia/relayfield/maps}}
rtc: {addresses: "<原本的位址清單>"}
```

退回：`helm uninstall`（或 Rancher 刪除 App）後重新 `kubectl apply -f deploy/k3s/relayfield.yaml`。資料目錄兩邊共用，不受影響。

## 檢查

```bash
kubectl -n relayfield get pods -o wide
curl -sk -o /dev/null -w '%{http_code}\n' https://<Edge 位址>:30787/api/config    # 200
```

Relayfield 專案的 `tools/thor-check.mjs` 可以做完整檢查（登入、WebSocket、WebRTC 傳輸）。開發機連不到節點時，可以把腳本從 stdin 餵進 Pod 跑（Pod 裡有 `ws` 套件；`RELAY_URL` 要用節點位址，不要用 127.0.0.1，否則「媒體位址含伺服器本身」那項會失敗）：

```bash
kubectl -n relayfield exec -i deploy/relayfield -c server -- sh -c \
  'RELAY_URL=https://<Edge 位址>:30787 RELAY_KEY=$FLEET_ACCESS_KEY NODE_TLS_REJECT_UNAUTHORIZED=0 node --input-type=module - /app' \
  < tools/thor-check.mjs        # 應為 12/12 passed
```

### 實裝紀錄

2026-12-01 在 edge-127（x86_64，k3s v1.33.5）經 Rancher Apps 表單安裝 0.1.0：Pod 1/1 Ready；`RTC_ADDRESSES` 留空時由 downward API 帶入節點位址；data 目錄由 init container 改成 uid 1000；`/api/config` 在節點上回 200；thor-check 12/12 通過。再從表單升級（填兩個對外位址）：Recreate 換版正常，兩個位址都綁上，**存取金鑰 Secret 升級前後相同**（lookup 生效）。ufw 放行三個埠後，從開發機經網路對兩個位址跑 thor-check 都是 12/12（`NODE_EXTRA_CA_CERTS` 指內部 CA，憑證驗證通過）。

Windows 內建的 curl（schannel）對內部 CA 會因為查不到撤銷清單而失敗（exit 60），要加 `--ssl-no-revoke`；openssl 驗證是正常的。

## 疑難排解

- **Pod 起來就結束，log 是 mediasoup 建立 WebRtcServer 失敗（無法綁定位址）**：`rtc.addresses` 裡有不在節點網卡上的位址。留空改用 hostIP，或只列節點上真的有的位址。
- **`EADDRINUSE`**：節點上已有程式（或另一份 Relayfield）佔用 30787 或 40000。
- **Pod 停在 Pending，事件是 `didn't have free ports`**：節點上已經有一份 Relayfield 在跑。
- **Pod 停在 ContainerCreating**：TLS Secret 或金鑰 Secret 不存在；或節點登記的位址（`--node-ip`）不在任何介面上，叢集內部連不到 API。
- **節點本機連得到、其他機器連 30787 逾時**：主機防火牆（ufw）沒放行，見「主機防火牆」。
- **`ErrImageNeverPull`**：映像還沒匯入這個節點的 containerd，見「映像」。
- **手機登入失敗、憑證錯誤**：伺服器憑證沒有涵蓋手機填的位址；或用了自簽模式（Android App 不信任使用者安裝的 CA）。
- **用 hostIP 時手機連不到語音**：`status.hostIP` 是 K8s 登記的節點位址，可能不是手機所在網段的位址；在 `rtc.addresses` 列出手機能到的位址。
