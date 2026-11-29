# handoff

## 本分支（claude/edgeai-verify-20261129）交接

- **任務**：edge-app 套件在 edge-127（x86）與 edge-thor（arm64）實裝驗證，範圍 A（10 個 app）。屬 Edge AI 產品規劃的落地準備，非 A+ 查核點報告本身。
- **目前做到哪**：10 個 app 兩個叢集都驗完、都已移除並核對還原；結果寫在 `tools/edgeai/VERIFY.md` §7。**本分支只推分支，不合進 main**（負責人決定）。
- **分支與 commit**：基於 `origin/main` `66b78df`；驗證紀錄 commit `b011e28`；本交接檔為其後一個 commit。
- **已驗證的證據（2026-11-29）**：
  - edgeai-mosquitto／freeradius／mediamtx／edgex／valkey／victoria、srs：兩個叢集實裝、功能測試全部通過（Ready 5～47 秒，細節見 VERIFY.md §7 表格），Rancher 下游叢集都有對應的 App 物件。
  - vlm-app：edge-127 只 `--dry-run=server`（使用者要求 127 的 VLM 維持停用）；edge-thor 既有 release `vlm-edge` 第 6 版只看現況（/healthz 200、/metrics 正常），未重裝未移除。
  - doublinks、zerotier-planet：兩邊只 dry-run，列出需要的現場參數（網卡、IP、帳號、密碼 Secret），見 VERIFY.md §7.1。
  - 驗證前後比對：兩個叢集除記憶體快取外完全相同。
- **未完成的工作與下一步**：
  1. 負責人決定是否修 doublinks／zerotier-planet：補 questions.yaml、密碼改 existingSecret 並移除 values 裡的明碼預設、網卡改必填，然後升版（尚未改）。
  2. 範圍 A 以外的 chart（GPU、PVC、operator 類）需要有 StorageClass 的 Lab 叢集才能實裝驗證。
  3. 若要合併本分支的 VERIFY.md 到 main，由負責人決定。
- **注意事項與禁區**：
  - 正式環境（Core 網段、B51、B11、.41）不可動；不動 Rancher 主機。
  - edge-127 的 vlm-app 不可實裝；不動 vlm-edge／default／stream-bench 的 Deployment。
  - edge-thor 的 vlm-edge（Demo 用）不可重裝或移除；主機 ZeroTier（UDP 9993）與主網卡負責 Rancher 與監控連線，不可被 macvlan／hostNetwork 類 app 影響；不要大量呼叫 nvidia-smi。
  - 不做叢集層級變更（StorageClass、operator、CRD）。
  - 本 repo 公開：不寫帳密、token、內部位址、主機帳號。
- **回復點／回滾**：叢集端沒有留下任何變更（namespace 都已刪除）。本分支可直接刪除（`git push origin --delete claude/edgeai-verify-20261129`），main 不受影響。
- **更新**：2026-11-29，Claude（edge-ai Helm 套件庫 session）。
