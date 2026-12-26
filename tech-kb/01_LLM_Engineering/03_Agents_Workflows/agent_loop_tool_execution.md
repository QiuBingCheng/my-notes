---
title: Agent Loop：模型提出工具呼叫、程式負責執行
tags: [llm, agent, tool-calling, agent-loop, ollama]
status: evergreen
updated: 2026-12-19
---

# Agent Loop：模型提出工具呼叫、程式負責執行

Agent 的核心是一個由**應用程式**控制的循環：模型判斷 → 程式執行工具 → 結果交回模型。模型本身不會執行任何程式碼。

```mermaid
flowchart TD
    U["使用者輸入"] --> P["組合 system prompt + 對話歷史 + tools 定義"]
    P --> L["呼叫 LLM"]
    L --> D{"回覆含 tool call?"}
    D -- 否 --> A["最終答案"]
    D -- 是 --> X["解析工具名稱與參數"]
    X --> R["執行工具（例如經 MCP Client）"]
    R --> H["工具結果以 tool 訊息加入歷史"]
    H --> L
```

## 關鍵觀念

- **模型只「提出」呼叫**：輸出的是工具名稱與參數；實際執行的是應用程式。
- **工具結果必須再交回模型**，由模型把它轉成人話，或決定下一步。
- **輪數上限**（`MAX_TOOL_ROUNDS`）是必備的保險，避免無限呼叫；要意識到它限制的是「輪」，不是「呼叫次數」。
- 工具回傳要轉成模型讀得懂的文字（結構化物件、多段 content block 都要攤平），**並保留錯誤資訊**，模型才知道工具失敗了。

## 「一輪」的定義與 log 時機

- **一輪（`round_no`）**＝向模型發一次請求，並收完該次串流回應（`content` 與 `tool_calls`）。
- 「第 N 輪結束」的 log 通常印在**執行工具之前**：它表示「模型這一輪的推論輸出已交卷」，不是整題問答結束。先印出模型決定要呼叫哪些工具，再進入 `for call in tool_calls:` 逐一執行；有依賴關係的多步驟，要等工具結果放回歷史後才進下一輪。
- 每輪都記錄輸入／輸出 token 與模型耗時，才看得出 context 與延遲的問題，見 [local_llm_serving_performance](../04_Eval_Optimization/local_llm_serving_performance.md)。

## 同一輪的多個工具呼叫

模型可以在一次回覆裡要求多個工具，程式會把它們全部執行完才進下一輪。

- 好處：彼此獨立的查詢（例如一次查 6 個項目）可以只花 1 輪。
- 限制：同一輪的各個呼叫，**參數都在任何一個執行前就決定了**，後者看不到前者的結果；有先後依賴時一定要分輪。
- 實務：實測 14b 也常一輪只呼叫一個（prompt 裡「有依賴時一次一個」的規則可能被過度套用到獨立查詢），結果撞到輪數上限。與其靠 prompt 說服模型並行，不如針對常見問題（全部比較）提供**彙總工具**，見 [mcp_protocol_and_tool_design](mcp_protocol_and_tool_design.md)。

## 備援：工具呼叫被當成文字輸出

這主要發生在**本機小模型**或**模板／解析設定與模型不符**（例如推論伺服器沒開對應的 tool parser）；高階託管模型很少見，用雲端 API 時通常不需要這個備援。

小模型有時沒照格式輸出 `<tool_call>` 標籤（或標籤壞掉），推論引擎解析不出，`tool_calls` 是空的，JSON 就變成「回答文字」。原因見 [tool_calling_template_rendering](tool_calling_template_rendering.md)。

備援做法：從回覆文字中掃描 JSON，還原成真正的工具呼叫，且只接受：

1. `name` 是**已註冊的工具**。
2. `arguments` 是**物件**。

這兩條限制避免把一般回答（例如使用者要求「給我一個 JSON 範例」）誤判為工具呼叫。還原後要把那段原文從歷史丟掉，免得污染之後的對話。

## System Prompt 與行為

小模型的行為非常依賴 system prompt，實測出的規則：

- 沒寫「某類問題必須用工具」時，小模型會直接編造答案。
- 相對時間（「最近 7 天」）要規定怎麼取得基準時間，不能讓模型自己猜日期。
- 工具變多時，要說明「哪類問題用哪個工具」，否則會選錯相近的工具。
- 工具回傳錯誤時，要明講「向使用者說明原因，不要用相同參數重試，不要編造數字」；否則模型傾向換參數一直重試直到被輪數上限中止。

## 取樣設定

- `temperature=0` 讓工具選擇更穩定、也讓評測可重現（仍可能有微小的非確定性）。
- 會「先思考再回答」的模型（Qwen3 等）要決定是否關閉 thinking：開著會明顯變慢，且輸出含思考內容。

## 相關筆記

* 寫入類工具執行前的人工確認：[human_in_the_loop_tool_confirmation](human_in_the_loop_tool_confirmation.md)
* 一次工具呼叫的時序（兩次請求、KV Cache）：[tool_call_sequence_walkthrough](tool_call_sequence_walkthrough.md)
* 工具定義如何變成提示：[tool_calling_template_rendering](tool_calling_template_rendering.md)
* 協定與工具設計：[mcp_protocol_and_tool_design](mcp_protocol_and_tool_design.md)
* 歷史與持久化：[conversation_history_and_persistence](conversation_history_and_persistence.md)
* 串流給前端：[sse_streaming_chat_api](sse_streaming_chat_api.md)
* 如何驗證這些行為：[llm_agent_eval_harness](../04_Eval_Optimization/llm_agent_eval_harness.md)
