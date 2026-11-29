# Edge AI 開源 chart 驗證紀錄

## 1. helm lint／template（2026-11-22，helm v3.19.0）
`bash tools/edgeai/check.sh`：32 個 `edgeai-*` chart **全部 lint PASS、template PASS**（有 `ci/test-values.yaml` 的帶入測試值，只含 Secret 名稱）。
另外確認：
- 沒給必填 Secret 時，Harbor、Gitea、Keycloak、MinIO、LiteLLM、FreeRADIUS、Mosquitto、EdgeX 會在 template 階段就拒絕（避免落到上游預設密碼）。
- 表單（questions.yaml）每個變數都對得到 values 或上游 chart 的參數（Headscale storageClass、Triton existingClaim、Qdrant storageClassName／apiKey 是樣板或上游 template 支援的選填參數）。

## 2. Lab 127 實裝（k3s v1.33.5 單節點、Rancher 2.14.3；只在 Lab）
做法：每個 chart 獨立 namespace `edgeai-verify-<name>`，不要求 GPU、不建 PV，Ready 後做功能測試，然後 `helm uninstall` 並刪 namespace。測試用密碼都是當下隨機產生，沒有印出或存檔。

| Chart | 類型 | 結果 | 功能測試 |
|---|---|---|---|
| edgeai-mosquitto | 自寫 | ✅ 10 秒 Ready | 帳密登入 pub/sub 收到訊息；錯誤密碼與匿名都被拒（not authorised） |
| edgeai-freeradius | 自寫 | ✅ 10 秒 Ready | 正確共用密鑰的 Access-Request 收到 Access-Reject（伺服器正常回應、使用者不存在）；錯誤密鑰被丟棄（log：Shared secret is incorrect） |
| edgeai-mediamtx | 自寫 | ✅ 10 秒 Ready | ffmpeg 以 RTSP 推流，ffprobe 讀回 h264 320×240；API／metrics 被 NetworkPolicy 擋在 release 外（設計如此） |
| edgeai-edgex | 自寫（7 元件＋bootstrap Job） | ✅ 15 秒 Ready | core-metadata／data／command ping 回應、UI 200、deviceprofile API 回 200 |
| edgeai-valkey | wrapper | ✅ 20 秒 Ready | SET／GET 成功，valkey 9.1.3 |
| edgeai-victoria | wrapper（2 個上游） | ✅ 30 秒 Ready | VictoriaMetrics、VictoriaLogs `/health` 皆 200 |

驗證中修正的問題（已改進 chart）：
- FreeRADIUS：官方映像設定目錄是 `/etc/freeradius`；預設 site 聽 IPv6 `::` 在 Pod 網路會失敗 → 改提供只聽 IPv4 的 default site。
- MediaMTX：補 RTP／RTCP UDP 8000／8001（UDP 傳輸的攝影機需要）。
- EdgeX：服務會綁 `SERVICE_HOST`（在 K8s 解析成 Service IP）→ 加 `SERVICE_SERVERBINDADDR=0.0.0.0`；DB 密碼要經 bootstrapper 的 `ALL_SERVICES_*` 下發；core-data／command 加等待 metadata 的 initContainer；core 服務加 `/api/v3/ping` readiness／liveness。

## 3. Rancher 讀取（127 `local` 叢集）
不推 GitHub 的前提下，暫時在 127 起一個只服務打包檔的 HTTP（`tools/edgeai/package-index.sh` 產生的 index.yaml），
建臨時 ClusterRepo `edgeai-verify-http` → `Downloaded=True`，Rancher 索引列出 **36 個 chart**（32 個 `edgeai-*`＋既有 4 個），
display-name、Pack 側標（certified）、預設 namespace 都正確；vlm-app 0.1.1 原樣在列。驗證後已刪 ClusterRepo、停 HTTP、刪暫存目錄。
Git 型 `edge-app` 套件庫要在推到 `main` 後 Refresh 才會出現新 chart。

## 4. 還原確認
127 驗證後：沒有 `edgeai*` namespace、ClusterRepo 剩原本 4 個、helm release 17 個（與驗證前相同）、pod 狀態與驗證前相同（31 Running、4 Completed、1 個原本就有的 Init）。

## 5. 未實裝（只 lint／template）
- 需要 GPU：Triton、vLLM（127 的 2 顆 GPU 已被既有服務配發）。
- 需要 PVC：127 沒有 StorageClass（Qdrant、Harbor、Gitea、Headscale、ThingsBoard、CVAT 等預設會建 PVC）。
- 叢集層級 operator／webhook，可能影響既有服務：CloudNativePG、Kyverno、Trivy Operator、External Secrets、Velero、Argo CD。
- hostNetwork 會占用節點埠：Kea DHCP、Asterisk（Asterisk 另需自建映像）。
- 需要外部資料庫或 Secret 的整合件：Keycloak、LiteLLM、MLflow、Open WebUI、step-ca、Loki、Grafana、MinIO、SeaweedFS、OTel Collector。
建議在有 StorageClass 的 Lab 叢集（或 127 裝 local-path 後）再做第二輪。

## 6. 第二輪：Layer 2 自研模組骨架（11 個）
- `check.sh`：11 個全部 lint PASS、template PASS；沒填映像位置時 template 階段即拒絕。
- 127 server 端驗證（不建立任何物件）：11 個 `helm install --dry-run=server` 全部 PASS（5～7 個物件），
  3 個 CRD `kubectl apply --dry-run=server` 通過；驗證後 127 沒有 `*.edgeai.internal` CRD、helm release 仍 17 個、暫存目錄已刪。
- 沒有實裝：模組尚無映像。
- 共用樣板 `tools/edgeai/common` 這輪加了 ServiceAccount 支援（沒設定 `serviceAccount` 時輸出不變）；第一輪 9 個自寫 chart 沒有重產，下次重產時要一併升版。

## 7. 第三輪：edge-127 與 edge-thor 實裝（2026-11-29，範圍 A：10 個 app）
- 叢集：**edge-127**（x86_64，k3s v1.33.5）、**edge-thor**（aarch64／Jetson Thor，k3s v1.33.5），兩者都已由 Rancher 管理、都已加 `edge-app` ClusterRepo（main `66b78df`）。
  兩邊都沒有 StorageClass、k3s 都關掉 ServiceLB（`disable: servicelb`）。
- chart 來源：`origin/main` `66b78df`；用 helm v3.19.0 直接 `helm install`（等同 Rancher 從 edge-app 套件庫安裝；Rancher 隨即在下游叢集建出對應的 `apps.catalog.cattle.io`）。
- 做法同 §2：每個 app 一個 namespace `edgeai-verify-<name>`，不要求 GPU、不建 PV，Ready 後功能測試、確認 Rancher App 物件，然後 `helm uninstall`＋刪 namespace。測試密碼當下隨機產生，未寫入任何檔案。
- Ready 秒數：從 `helm install` 開始算到所有 Pod Ready（含拉映像；第二次執行時映像已在節點快取）。

| App | edge-127（x86） | edge-thor（arm64） | 功能測試 | Rancher |
|---|---|---|---|---|
| edgeai-mosquitto | ✅ 6 s | ✅ 6 s | 帳密 pub/sub 收到訊息；錯誤密碼、匿名 2/2 被拒 | ✅ App 物件 |
| edgeai-freeradius | ✅ 5 s | ✅ 17 s | 正確密鑰 → Access-Reject（伺服器正常回應）；錯誤密鑰被丟棄並記錄 | ✅ |
| edgeai-mediamtx | ✅ 5 s | ✅ 11 s | RTSP 推流，ffprobe 讀回 h264 320×240；API 列出路徑 cam1 | ✅ |
| edgeai-edgex | ✅ 31 s | ✅ 47 s | 7 個 Pod Running；core-metadata／data／command ping 200、UI 200、deviceprofile API 200 | ✅ |
| edgeai-valkey | ✅ 15 s | ✅ 27 s | SET／GET 成功，valkey 9.1.3 | ✅ |
| edgeai-victoria | ✅ 21 s | ✅ 22 s | VictoriaMetrics 寫入後 export 讀回 42；VictoriaLogs 寫入後 LogsQL 查回 1 筆；兩者 /health 200 | ✅ |
| srs | ✅ 5 s | ✅ 6 s | RTMP 推流，API `/api/v1/streams` 列出 cam1、HLS m3u8 回 `#EXTM3U`；LoadBalancer 無外部 IP（ServiceLB 關閉，不佔主機埠） | ✅ |
| vlm-app | dry-run ✅（5 個物件，`--dry-run=server`） | 既有 release `vlm-edge` 第 6 版（0.1.2）：Pod 1/1 Running、`/healthz` 200、`/metrics` 74 行；驗證前後各查一次，未重裝、未移除 | — | edge-thor ✅（App vlm-app-0.1.2） |
| doublinks | dry-run ✅（2 個物件） | dry-run ✅（2 個物件） | 不實裝：**需要現場參數：網路介面、IP、帳號**（見下） | — |
| zerotier-planet | dry-run ✅（6 個物件） | dry-run ✅（6 個物件） | 不實裝：**需要現場參數：網路介面、IP、網域、管理密碼**（見下） | — |

- edge-127 的 vlm-app 依使用者要求維持停用：只做 dry-run，沒有動 vlm-edge／default／stream-bench 的任何 Deployment。
- 測試腳本修正（不是 chart 問題）：srs 的 Service 名稱是 `<release>-srs-tcp`；HLS 要 GOP 小（`-g 20`）並等第一個分片；VictoriaMetrics 即時查詢有 30 秒 latency offset，改用 export；VictoriaLogs jsonline 要帶 `Content-Type: application/stream+json`。
- 拉映像：所有用到的映像在兩個架構都拉得到（官方多架構映像），沒有 arm64 缺版的失敗。

### 7.1 需要現場參數的 chart（只做 dry-run 的原因）
| 參數 | doublinks 0.1.4 | zerotier-planet 0.1.4 |
|---|---|---|
| macvlan master 網卡 | 有（`network.masterInterface`／`networkAttachmentDefinition.master`），預設 `ens20`；**兩台叢集都沒有這張網卡**（edge-127 是 `enp130s0`、edge-thor 是 `enP2p1s0`），照預設裝 Pod 會起不來 | 同左 |
| 綁定 IP／子網／閘道／範圍 | 有（`multus.ip`、`cidr`、`gateway`、`networkAttachmentDefinition.subnet/rangeStart/rangeEnd/routes`），預設是固定的私有網段位址，現場一定要改 | 同左，另有 `env.MYADDR`（對外位址）與 `env.MYDOMAIN` |
| 帳號 | `env.PRIVATE_SERVER_ID` 有參數 | — |
| 密碼 | `env.PRIVATE_SERVER_PW` **明碼放在 values 並直接寫進 env，沒有 Secret／existingSecret** | `secret.existingSecret` 支援，但 `secret.ztncuiPassword` **預設是明碼弱密碼**，沒給 existingSecret 時會用它 |
| 權限 | `securityContext.privileged: true` | `privileged: true`＋`NET_ADMIN`，容器內跑 ZeroTier |
| Rancher 表單 | **沒有 questions.yaml** | **沒有 questions.yaml** |
| 實裝風險 | macvlan 綁錯網卡會影響主機網路；edge-thor 的 `enP2p1s0` 與主機 ZeroTier 負責 Rancher 與監控的連線 | 同左；另在 Pod 內跑第二個 ZeroTier（UDP 9993 在 Pod 自己的網路命名空間，不會搶主機的 9993，但仍不在共用 Lab 節點實裝） |

建議（待負責人決定、未改 chart）：兩個 chart 補 `questions.yaml`（網卡、IP／子網／閘道、帳號、密碼 Secret）、密碼改成 existingSecret 並移除 values 裡的明碼預設、網卡改為必填（`required`），再升版。

srs：不綁主機網卡。WebRTC 的 `config.candidate` 要填對外位址（表單已有欄位）；預設 LoadBalancer 在沒有 ServiceLB 的叢集只會有 NodePort（k8s 管理的 30000–32767），不佔用 1935／8080 等主機埠。

### 7.2 還原確認（兩個叢集）
驗證前後用同一支腳本比對：helm release、namespace、Pod 狀態分布、ClusterRepo（含 commit）、Rancher App 物件、CRD 數、StorageClass、監聽埠。
- edge-127：除記憶體 buff/cache 外**完全相同**（release 13、namespace 16、ClusterRepo 3、CRD 42；驗證前就有的 ContainerStatusUnknown／UnexpectedAdmissionError／Init Pod 不是本次造成，也沒有處理）。
- edge-thor：除記憶體 buff/cache 外**完全相同**（release 7、namespace 10、Pod 9 Running＋2 Completed、CRD 28）；vlm-edge 第 6 版維持 Running。
- 兩台的暫存目錄（chart、helm 3.19.0 執行檔、腳本）已刪除；拉下來的映像留在節點的 containerd 快取。
- 沒有安裝 StorageClass、operator、CRD；沒有碰 GPU 類 app；沒有呼叫 nvidia-smi；沒有動 Core 與 Rancher 主機。
