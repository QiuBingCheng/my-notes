---
title: Go 並發模型與 WebSocket Hub 架構
tags: [infra, golang, concurrency, websocket, realtime]
status: evergreen
updated: 2026-12-12
---

# Go 並發模型與 WebSocket Hub 架構

在需要同時維持大量前端瀏覽器連線與本機 Agent Daemon 長連線的即時系統中，Go 語言透過 **Goroutine（輕量級協程）** 與 **Channel（型別安全管道）**，無需引入額外的 Redis Pub/Sub 即可在單體進程內實現極高吞吐量的訊息路由。

---

## 1. 核心原語快速對照（以 Python / 後端概念類比）

| Go 概念 | 系統工程類比 | 核心特性與注意事項 |
| :--- | :--- | :--- |
| **Goroutine (`go fn()`)** | 極輕量級的協程（初始 Stack 僅 **2 KB**），由 Go Runtime 排程器（M:N 模型）自動分配到多核 OS Thread 上執行 | 建立成本極低，單機輕鬆開啟數十萬個 Goroutine；不像 Python `asyncio` 需要區分 `async/await` 函式染色 |
| **Channel (`chan T`)** | 記憶體內的型別安全佇列（類似 `asyncio.Queue` 或輕量級 Go 內建 Pipe） | 遵循 Go 名言：*「不要透過共享記憶體來通訊，而要透過通訊來共享記憶體」* |
| **`select` 語句** | 同時監聽多個 Channel 的多工器（類似底層的 `epoll` / `select`） | 哪個 Channel 先有資料或觸發 `context.Done()`（超時/斷線），就立刻執行對應分支 |
| **`context.Context`** | 跨函式與跨 Goroutine 的生命週期控制器 | 當 HTTP 請求中斷或 WebSocket 斷線時，`ctx.Done()` 會關閉，通知所有下游相關的 Goroutine 立即收尾釋放資源 |

---

## 2. 經典 WebSocket Hub 設計模式

在 Multica 等即時協作系統中，連線管理通常採用 **「單一 Hub 事件迴圈 + 每連線雙 Goroutine（ReadPump / WritePump）」** 的標準架構：

```mermaid
flowchart LR
    Client["Web / Daemon Client"]
    
    subgraph Conn["單一 WebSocket 連線"]
        Read["ReadPump Goroutine\n(讀取上行訊息)"]
        Write["WritePump Goroutine\n(寫入下行訊息)"]
        SendCh["Client.Send\n(Buffered Channel)"]
    end

    subgraph Hub["Central Hub (單一 Goroutine 事件迴圈)"]
        Loop["select { register / unregister / broadcast }"]
    end

    Client -->|"WS Frame"| Read
    Read -->|"送入廣播/路由"| Loop
    Loop -->|"分發給目標 Client"| SendCh
    SendCh --> Write
    Write -->|"WS Frame + Ping"| Client
```

### 為什麼每條連線要拆成 ReadPump 與 WritePump？
1. **並發安全限制**：底層 WebSocket 函式庫（如 `gorilla/websocket` 或 `coder/websocket`）規定**同一時間只能有一個 Goroutine 執行寫入（Write）**，也只能有一個 Goroutine 執行讀取（Read）。
2. **背壓隔離（Backpressure Isolation）**：
   * 每個 Client 擁有獨立的緩衝通道 `Send chan []byte`（例如容量 256）。
   * 當中央 `Hub` 廣播事件時，使用非阻塞寫入（`select { case client.Send <- msg: default: ... }`）。
   * 若某個前端網頁網路卡頓導致 `Send` Channel 塞滿，`Hub` 會直接判定該連線異常並踢除，**絕不會因為單一慢速客戶端而阻塞整個系統的訊息廣播**。
3. **心跳保活（Heartbeat Ping/Pong）**：
   * `WritePump` 內部透過 `time.Ticker` 定期發送 Ping Frame；`ReadPump` 設定 `SetReadDeadline`，若超過時間未收到 Pong 或業務訊息，自動觸發斷線清理流程，防止殭屍連線佔用記憶體。

---

## 相關筆記
* 上層案例：[00_architecture_overview](../../05_Case_Studies/multica_ai/00_architecture_overview.md)（即時通訊中樞）
* [agent_runtime_isolation](../../01_LLM_Engineering/03_Agents_Workflows/agent_runtime_isolation.md)：WebSocket 另一端的本機 Daemon 如何隔離與管理 Agent 進程
* [postgres_sqlc_codegen](../02_Databases_Storage/postgres_sqlc_codegen.md)：Hub 事件背後的資料持久層
