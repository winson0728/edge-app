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
- **未完成的工作與下一步**：
  1. **映像放哪裡等使用者決定**：私有 GHCR＋imagePullSecret／Lab Harbor（edgeai-harbor）／維持匯入節點 `pullPolicy: Never`（目前預設）。前兩者需要新帳號或金鑰，要先問使用者。
  2. **Rancher 實裝尚未做**（edge-127 或 edge-thor），要先問使用者：會佔用節點的 30787 與 40000。edge-thor 上已有 kubectl 部署的 Relayfield 佔著這兩個埠，要嘛先停掉舊部署（照 README「從原本的 kubectl 部署換成 chart」），要嘛選 edge-127（要先在那台匯入 amd64 映像）。驗收：`/api/config` 回 200、手機能登入、能通話；並實測升級後金鑰 Secret 不變（`lookup` 只有在真的叢集上才生效，`helm template` 驗不到）。
  3. 實裝時確認 hostPath `DirectoryOrCreate`＋chown init container 在 K3s 上行為正確（只在 template 層驗過）。
- **注意事項與禁區**：
  - 本 repo 公開：不寫帳密、token、內部位址、主機帳號；實裝用的位址清單放 repo 外。
  - Relayfield Android App 的 network security config 只信任系統 CA 與 App 內建的 Relayfield CA，**不信任使用者自行安裝的 CA**：自簽模式下 App 連不上，只適合瀏覽器測試。正式用 `tls.mode: existingSecret`（內部 CA 簽發）。
  - selector 與原本的 kubectl 部署不同（不可變）：從舊部署換成 chart 前要先刪舊 Deployment；Helm 也不會接手沒有 Helm 標記的同名物件。
  - 不動 edge-thor 的 vlm-edge 與其他 Demo 服務；不做叢集層級變更。
- **回復點／回滾**：叢集端沒有任何變更。本分支可直接刪除（`git push origin --delete claude/relayfield-chart-20261201`），main 不受影響。
- **更新**：2026-12-01，Claude（Relayfield Helm chart session）。
