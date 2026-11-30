# handoff

## 本分支（claude/relayfield-chart-20261201）交接

- **任務**：把自研 PTT 對講伺服器 Relayfield 包成 Helm chart `charts/relayfield/0.1.0/`，讓 Edge 從 Rancher Apps 一鍵安裝。以 Relayfield 專案的 `deploy/k3s/relayfield.yaml` 為底改寫；與 `edgeai-ptt-gateway`（Asterisk ARI 骨架）是不同設計，沒有動它。
- **分支與 commit**：基於 `origin/main` `66b78df`。2026-12-01 使用者要求 chart 放進 edge-app 讓 Rancher 能部署，已 fast-forward 合進 `main`。
- **目前做到哪**：
  - chart 完成：`Chart.yaml`、`values.yaml`、`questions.yaml`（繁中表單）、`app-readme.md`、`README.md`、`templates/`（deployment、secrets、pvc、validate、NOTES）、`ci/test-values.yaml`；圖示 `assets/logos/relayfield.png`（沿用 App 圖示），`SOURCES.md`、`EDGE-AI-CHARTS.md`、`tools/edgeai/catalog.yaml` 各加一行說明。
  - 參數化：信令埠 30787、媒體埠 40000（UDP／TCP）、`RTC_ADDRESSES`（留空 = downward API `status.hostIP`，表單可填多個）、資料與地圖目錄（預設 hostPath，可改 PVC）、地端 AI 三組端點與模型（選填）、資源、nodeSelector／tolerations／affinity。
  - 機密：存取金鑰可引用既有 Secret，或由 chart `lookup`＋`randAlphaNum` 產生（升級沿用）；TLS 可引用既有 Secret，或測試用自簽（`genCA`，升級沿用）。values 與 README 沒有真實金鑰、密碼、內部位址或憑證。
  - 保留 hostNetwork、replicas 1、Recreate、非 root、唯讀根檔案系統、readiness／liveness probe。
- **已驗證的證據（2026-12-01）**：
  - `tools/edgeai/check.sh relayfield`：lint PASS、template PASS（3 個物件）；`helm lint --strict` 通過；`python tools/check_icons.py .` 49 個 chart 0 錯誤。
  - 自簽模式產生的憑證以 `openssl verify` 對 CA 驗證通過，SAN 含 `ipAddresses`、`dnsNames` 與 `rtc.addresses`。
  - 用等價 values 渲染後與原本的 Deployment 逐欄比對（env、volumeMounts、volumes 順序也相同），差異只有：標準標籤／selector、namespace 由 Helm 指定、加上 hostPort 宣告、`enableServiceLinks: false`。差異表與從 kubectl 部署遷移的步驟寫在 chart README。
  - 失敗情境（tls.mode 錯、自簽沒填位址、rtc.addresses 不是 IP、埠相同、儲存類型錯）都會在渲染時以中文訊息擋下。
- **edge-127 實裝（2026-12-01，使用者選 edge-127）**：
  - 映像：127 與開發機都沒有 docker，在 127 開臨時 kaniko Pod（namespace `relayfield-build`）照 Dockerfile 建 amd64，匯入 containerd 為 `relayfield:local` 與 `relayfield:d755aaf`（Relayfield commit `d755aaf`）；建置 namespace 與暫存檔已刪，kaniko 映像留在節點快取。
  - TLS：用 Relayfield 內部 CA（開發機 `%USERPROFILE%\.relayfield-ca\`，Android App 內建信任）另簽一張 edge-127 用的伺服器憑證，檔案在 `%USERPROFILE%\.relayfield-ca\edge-127\`（不在 repo），放進 127 的 Secret `relayfield/relayfield-tls`。原本 Thor 的憑證沒動。
  - 安裝：Rancher Apps → edge-127 → Relayfield 對講伺服器 0.1.0，表單預設值；namespace／release 都是 `relayfield`。Pod Ready、data 目錄 chown 成功、downward API 帶入節點位址、`/api/config` 節點上 200、thor-check（在 Pod 內跑）12/12。
  - 升級：表單把對外位址改成 LAN＋ZeroTier 兩個位址 → Recreate 正常、兩個位址都綁上、**金鑰 Secret 雜湊前後相同**（lookup 生效）。
  - ufw：127 預設拒絕進入。使用者同意可關 ufw；實際只放行 `30787/tcp`、`40000/udp`、`40000/tcp`（註解 relayfield-*），其他規則照舊。之後從開發機對 LAN 與 ZeroTier 兩個位址跑 thor-check 都 12/12。
  - Rancher：edge-11、edge-51、edge-127、jetson-thor、dgx-spark 的 edge-app 套件庫都已刷新（48 個 chart，含 relayfield）。edge-thor 與 local 目前沒有 edge-app 套件庫。
- **未完成的工作與下一步**：
  1. 使用者用手機登入、通話（手機未接 adb，要使用者操作）。要移除放行：`sudo ufw delete allow 30787/tcp` 等三條。
  2. **映像放哪裡等使用者決定**：私有 GHCR＋imagePullSecret／Lab Harbor（edgeai-harbor）／維持匯入節點 `pullPolicy: Never`（目前預設）。前兩者需要新帳號或金鑰，要先問使用者。
  3. 驗收完是否保留 127 上的 release `relayfield`，由使用者決定（移除：Rancher 刪 App、刪 namespace `relayfield`、`/var/lib/relayfield`）。
- **注意事項與禁區**：
  - 本 repo 公開：不寫帳密、token、內部位址、主機帳號；實裝用的位址清單放 repo 外。
  - Relayfield Android App 的 network security config 只信任系統 CA 與 App 內建的 Relayfield CA，**不信任使用者自行安裝的 CA**：自簽模式下 App 連不上，只適合瀏覽器測試。正式用 `tls.mode: existingSecret`（內部 CA 簽發）。
  - selector 與原本的 kubectl 部署不同（不可變）：從舊部署換成 chart 前要先刪舊 Deployment；Helm 也不會接手沒有 Helm 標記的同名物件。
  - 不動 edge-thor 的 vlm-edge 與其他 Demo 服務；不做叢集層級變更。
- **回復點／回滾**：叢集端沒有任何變更。本分支可直接刪除（`git push origin --delete claude/relayfield-chart-20261201`），main 不受影響。
- **更新**：2026-12-01，Claude（Relayfield Helm chart session）。
