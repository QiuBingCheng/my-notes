---
title: 一次工具呼叫的完整時序：天氣查詢範例
tags: [llm, agent, tool-calling, ollama, sequence-diagram, kv-cache]
status: evergreen
updated: 2026-12-26
---

# 一次工具呼叫的完整時序：天氣查詢範例

[agent_loop_tool_execution](agent_loop_tool_execution.md) 用流程圖講「誰負責什麼」；這篇用時序圖講「**按時間順序，每一步送出什麼、收到什麼**」。一次工具呼叫＝**兩次** `/api/chat` 請求。

```mermaid
sequenceDiagram
    autonumber
    actor User as 使用者
    participant App as 應用程式 (Client / Host)
    participant Ollama as Ollama Server (/api/chat)
    participant Tool as 本地工具 (get_weather)

    Note over User,Ollama: 階段 1：初次請求（攜帶 messages 與 tools schema）
    User->>App: 輸入「查台中天氣」
    App->>Ollama: POST /api/chat<br/>messages: [user]<br/>tools: [get_weather schema]
    activate Ollama
    Note right of Ollama: 以 Chat Template 渲染 Prompt<br/>並計算前綴的 KV Cache

    Note over App,Ollama: 階段 2：模型決定呼叫工具
    Ollama-->>App: assistant 回應<br/>tool_calls: [{name: get_weather, arguments: {city: 台中}}]
    deactivate Ollama

    Note over App,Tool: 階段 3：執行工具並帶回結果
    App->>Tool: get_weather(city="台中")
    activate Tool
    Tool-->>App: {"city": "台中", "temp_c": 22, "condition": "晴時多雲"}
    deactivate Tool

    App->>Ollama: POST /api/chat<br/>messages: [user, assistant(tool_calls), tool(result)]<br/>tools: [get_weather schema]
    activate Ollama
    Note right of Ollama: 前綴相同，命中 KV Cache<br/>只需運算新增的 tool 訊息

    Note over User,Ollama: 階段 4：整合資料並生成最終回覆
    Ollama-->>App: assistant 回應<br/>content: 「台中目前氣溫約 22°C，晴時多雲。」
    deactivate Ollama
    App-->>User: 顯示最終回覆
```

## 四個階段

| 階段 | 發生什麼 | 重點 |
|---|---|---|
| 1 初次請求 | App 送 `messages` 與 `tools` | `tools` 每次請求都要帶；引擎用模板把它渲染進提示，見 [tool_calling_template_rendering](tool_calling_template_rendering.md) |
| 2 模型提出呼叫 | 回應的 `tool_calls` 含工具名稱與參數 | 模型只「提出」，不執行 |
| 3 執行並帶回結果 | **App** 執行工具，把結果以 `tool` 訊息加入歷史，**再送一次請求** | 歷史要成對：`assistant(tool_calls)` 之後必須接對應的 `tool`；`tools` 要再帶一次 |
| 4 最終回覆 | 模型把工具結果轉成自然語言 | 若又要工具，回到階段 2（迴圈），受輪數上限約束 |

## `messages` 如何一步步變長

```text
請求 1：[user]
請求 2：[user, assistant(tool_calls), tool(result)]      ← 只在尾端追加，前面不動
```

## 為什麼第二次請求比較快：KV Cache 前綴命中

推論引擎把已處理過的 prompt 以 KV Cache 保存。請求 2 的開頭（system、tools、user）與請求 1 **完全相同**，這段不必重算（prefill），只需處理新增的 `assistant(tool_calls)` 與 `tool` 訊息。Prefill 與 decode 的成本見 [llm_chat_request_lifecycle](../04_Eval_Optimization/llm_chat_request_lifecycle.md)。

實務含意：**前綴要穩定**。system prompt、tools 定義、較早的歷史若在對話中途被改動（例如把當下時間寫進 system prompt、裁切或重排早期歷史），快取就失效，每次都要重算整段。

## 容易誤解的地方

- **階段 2 的 `content` 不保證為空。** 模型常在 `tool_calls` 旁附一句「我來幫你查一下…」。程式不能假設有 `tool_calls` 就沒有文字：該文字要照常處理，且 `tool_calls` 要以結構化欄位判斷，不是看 `content` 是否為空。
- **工具呼叫被寫成一般文字**（`tool_calls` 為空、JSON 出現在 `content`）主要發生在本機小模型，或模板／解析設定與模型不符（例如推論伺服器沒開對應的 tool parser）。高階託管模型很少見；需要時的備援見 [agent_loop_tool_execution](agent_loop_tool_execution.md)「備援」一節。
- **一次工具呼叫是兩次請求，不是一次。** 計 token、算延遲時，輸入端會算兩次（第二次含歷史與工具結果）。

## 相關筆記

* 迴圈、輪數上限與備援：[agent_loop_tool_execution](agent_loop_tool_execution.md)
* 工具定義如何變成提示：[tool_calling_template_rendering](tool_calling_template_rendering.md)
* 一次請求內部的 6 個步驟與時間花在哪：[llm_chat_request_lifecycle](../04_Eval_Optimization/llm_chat_request_lifecycle.md)
* 歷史必須保持 tool call 配對：[conversation_history_and_persistence](conversation_history_and_persistence.md)
