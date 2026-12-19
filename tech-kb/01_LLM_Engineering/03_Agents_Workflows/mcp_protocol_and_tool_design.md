---
title: MCP 協定與工具設計守則
tags: [llm, mcp, tool-design, agent]
status: evergreen
updated: 2026-12-19
---

# MCP 協定與工具設計守則

MCP（Model Context Protocol）標準化「模型應用程式」與「外部工具／資料來源」的整合方式。

## 概念

| 角色／能力 | 說明 |
|---|---|
| MCP Client | 由 Chatbot / Agent 端使用，負責連線與發出請求 |
| MCP Server | 提供工具或其他 context 能力 |
| Tools | 可被呼叫執行的函式 |
| Resources | 可供讀取的資料或 context |
| Prompts | 可重用的提示模板 |

> Tools 最常用；Resources（例如把「指標定義」當唯讀資料）與 Prompts（例如把「分析流程」當可重用模板）是較少人用的另外兩種能力。

## 呼叫流程

```mermaid
sequenceDiagram
    participant C as Chatbot / MCP Client
    participant S as MCP Server
    participant L as LLM
    C->>S: tools/list
    S-->>C: 工具名稱、描述、input schema
    C->>L: 把 tools 轉成模型格式一併送出
    L-->>C: tool call（名稱 + 參數）
    C->>S: tools/call + arguments
    S-->>C: tool result
    C->>L: 結果以 tool 訊息交回
```

- `tools/list` 用來**發現**有哪些工具；`tools/call` 用來**執行**。
- MCP **不是取代 API**：它提供一致的工具描述與呼叫協定，底層仍可呼叫資料庫、HTTP API 或任何函式。
- Client 要把 MCP 的 `input_schema` 轉成推論引擎接受的格式，見 [tool_calling_template_rendering](tool_calling_template_rendering.md)。

## 工具設計守則（實測得到）

1. **描述是給模型看的說明書**：寫清楚「什麼情況用、什麼情況**不要**用」。相近的工具（例如「整體統計」vs.「單一項目明細」）若描述含糊，模型會選錯。
2. **運算放進工具，不要讓模型心算**：數字、百分比、日期加減都由工具算好。實測 14b 曾把「最近 7 天」算成 6 天（較小的模型錯得更多）；工具描述也要註明「不可自行心算」。
3. **錯誤訊息要可操作**：用例外回報，訊息列出可用的值（例如「可用的項目：…」「資料範圍：…」），模型才能向使用者說明或自我修正。
4. **針對常見問題提供彙總／批次工具**：「比較全部 N 個項目」若只有單項查詢的工具，模型要呼叫 N 次，還會撞輪數上限。提供一個 `compare_all(...)` 比期待模型自己並行可靠得多（實測呼叫數由 5 次以上降為 1 次，耗時約 80 秒 → 30 秒）。
5. **在 prompt 裡明講錯誤處理**：模型遇到錯誤傾向換參數重試；要寫「說明原因，不要用相同參數重試，不要編造數字」。
6. **參數要精簡**：工具越多、參數越多，固定的 context 成本越高，選錯的機率也越高。
7. **限制回傳量**：回傳大量事件的工具要有上限參數（例如 `max_events`），避免一次吃掉大量 context。

## 相關筆記

* 迴圈：[agent_loop_tool_execution](agent_loop_tool_execution.md)
* 驗證工具行為：[llm_agent_eval_harness](../04_Eval_Optimization/llm_agent_eval_harness.md)
