# Relayfield 對講伺服器

Relayfield 群組對講伺服器：WebRTC 語音（mediasoup）、值班台、離線地圖、地端 AI 回報。

| 項目 | 內容 |
|---|---|
| Pack | Voice/PTT |
| 層級 | Node（Survivable，斷網可運作） |
| 架構 | amd64, arm64 |
| 授權 | 自研（專有） |
| 來源 | 自寫 chart |

安裝前請確認：

- **每個節點只能跑一份**（主機網路，固定綁埠）。
- 節點上的 **30787**（HTTPS 信令）與 **40000**（WebRTC 媒體 UDP／TCP）不能被其他 NodePort 或主機服務佔用。
- 節點開著主機防火牆（ufw）時，要放行 30787/tcp、40000/udp、40000/tcp（主機網路不走 NodePort，防火牆會擋）。
- 映像預設 `relayfield:local`、`pullPolicy: Never`：要先在節點上建好並匯入 containerd（見 README）。
- HTTPS 憑證：預設引用既有 Secret `relayfield-tls`（要先建好，用 Android App 內建信任的內部 CA 簽發）；測試可選「自簽」，但**手機需信任 CA**，而且 Android App 不信任使用者自行安裝的 CA，自簽模式只適合瀏覽器測試。
- 存取金鑰留空時自動產生，升級不會重產；安裝後依說明用 kubectl 讀出。

Android App 的伺服器位址填 `https://<Edge 位址>:30787`。
