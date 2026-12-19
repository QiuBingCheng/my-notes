---
title: SSE 串流聊天 API：後端產生器、前端讀取迴圈與串流／非串流的選擇
tags: [llm, streaming, sse, fastapi, javascript, api-design]
status: evergreen
updated: 2026-12-19
---

# SSE 串流聊天 API

## 1. SSE 的本質

SSE（Server-Sent Events）是**純文字串流**：`Content-Type: text/event-stream`，事件以**空白行（`\n\n`）分隔**，每筆格式為 `data: {json}\n\n`。

```text
data: {"type":"status","round":1}

data: {"type":"token","text":"Hello"}

data: {"type":"done"}
```

事件用 `type` 區分（進度、文字片段、工具呼叫、工具結果、結束），前端依型別更新畫面。

## 2. 誰負責串流？前後端分工

```mermaid
flowchart LR
    O["Ollama\nstream=True"] -->|"逐塊"| G["後端 async generator\nyield 事件"]
    G --> R["StreamingResponse\n保持 HTTP 連線、逐筆推送"]
    R -->|"SSE"| F["前端 fetch\nr.body.getReader()"]
    F --> U["拼接 buf → 切事件 → 更新畫面"]
```

- **後端是引擎**：用 `yield` 的產生器加 `StreamingResponse` 保持連線並逐筆推送；呼叫模型時同樣要開 `stream=True`，否則等於後端先等完整答案才開始「串流」。
- **前端是接收端**：呼叫串流端點，用 `r.body.getReader()` + `TextDecoder` 在 `for (;;)` 迴圈裡持續讀取：
  - `await reader.read()` 會停住等下一批資料，直到 `done === true` 才跳出。
  - `buf` 用來**拼接可能被網路切斷的文字**：累積後找到 `\n\n` 才切出一筆完整事件交給處理函式。
- 瀏覽器內建的 `EventSource` 只支援 GET；要 POST 請求（帶訊息本文）就得像上面這樣自己用 `fetch` 讀串流。

## 3. 端點設計：兩個端點 vs. 單一端點加旗標

| 做法 | 說明 |
|---|---|
| 兩個端點（`/api/chat/stream`、`/api/chat`） | 各司其職；非串流版內部**收集同一串事件後一次回傳**，兩條路徑共用同一個核心 |
| 單一端點加旗標 | `POST /api/chat`，請求加 `stream: bool = False`，後端依旗標回傳 `StreamingResponse` 或一般 JSON |

兩種都可行；重點是**核心邏輯只寫一份**（產生器），非串流只是把它收集起來。

## 4. 什麼時候用串流、什麼時候不用

| 模式 | 適用情境 | 原因 |
|---|---|---|
| **串流** | 主聊天視窗、長文生成、多步驟 Agent 執行 | 降低首字延遲（TTFB），即時顯示進度與工具呼叫 |
| **非串流** | 嚴格 JSON 輸出、背景產生標題、短文本分類、降級（斷線備援）、`curl` 與自動評測 | 資料完整才解析，避免處理半截 JSON 或維護複雜狀態機 |

## 5. 串流改善的是「感受」

- 串流**不會讓推論變快**；它讓使用者更早看到內容。實測工具呼叫本身約 0.1 秒，等待幾乎都在模型推論，見 [local_llm_serving_performance](../04_Eval_Optimization/local_llm_serving_performance.md)。
- 事件型別要涵蓋「被丟棄的內容」：例如模型把工具呼叫當文字輸出後被還原，需要送一個事件通知前端移除剛顯示的那段文字，見 [agent_loop_tool_execution](agent_loop_tool_execution.md)。

## 相關筆記

* 迴圈與一輪的定義：[agent_loop_tool_execution](agent_loop_tool_execution.md)
* 歷史何時落盤（串流中途斷線）：[conversation_history_and_persistence](conversation_history_and_persistence.md)
