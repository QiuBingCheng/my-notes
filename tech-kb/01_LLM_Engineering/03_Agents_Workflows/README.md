---
title: 03_Agents_Workflows 索引
tags: [index, llm, agent, mcp, tool-calling]
status: evergreen
updated: 2026-12-19
---

# 03_Agents_Workflows 索引

Agent 系統的兩大主題：**① 模型怎麼呼叫工具並與程式互動**、**② 多個 Agent 並行時的執行環境**。

## 建議閱讀順序

**主題 ①：工具呼叫、對話與串流（由內而外）**

1. [tool_calling_template_rendering](tool_calling_template_rendering.md) — 工具定義如何變成模型看得懂的文字（底層原理）
2. [agent_loop_tool_execution](agent_loop_tool_execution.md) — 程式如何用迴圈驅動模型與工具
3. [mcp_protocol_and_tool_design](mcp_protocol_and_tool_design.md) — 協定概念，以及工具怎麼設計模型才用得好
4. [conversation_history_and_persistence](conversation_history_and_persistence.md) — 歷史管理、快取與原子寫入、持久化
5. [sse_streaming_chat_api](sse_streaming_chat_api.md) — 串流給前端：SSE、讀取迴圈、串流／非串流的選擇

**主題 ②：多 Agent 執行環境**

1. [agent_runtime_isolation](agent_runtime_isolation.md) — 檔案系統隔離與冷啟動
2. [worktree_vs_clone_experiment](worktree_vs_clone_experiment.md) — 上一篇主張的實驗驗證

## 檔案索引

| 筆記 | 一句話 | 主要內容 |
|---|---|---|
| [tool_calling_template_rendering](tool_calling_template_rendering.md) | 模型不懂 MCP，是引擎的模板把工具定義渲染成文字 | OpenAI `tools` JSON → Qwen3 `TEMPLATE` 渲染後的實際提示 → `<tool_call>` 反向解析；這個原理解釋的現象表 |
| [tool_call_sequence_walkthrough](tool_call_sequence_walkthrough.md) | 一次工具呼叫＝兩次請求；時序圖看每一步送什麼、收什麼 | 天氣範例時序圖、四個階段、`messages` 如何變長、KV Cache 前綴命中、`content` 不保證為空 |
| [agent_loop_tool_execution](agent_loop_tool_execution.md) | 模型只「提出」呼叫，執行的是程式 | 迴圈流程圖、輪數上限、「一輪」的定義與 log 時機、同一輪多個呼叫的限制、工具呼叫被當成文字時的備援、system prompt 與取樣設定 |
| [human_in_the_loop_tool_confirmation](human_in_the_loop_tool_confirmation.md) | 寫入類工具要由「人」決定能不能執行，關卡放在程式裡 | Future 是什麼、預設拒絕（annotations）、`active` 與全域鎖分層、等待確認時放鎖、`shield` 與心跳、雙通道（SSE + 確認 REST）時序圖、已知限制 |
| [mcp_protocol_and_tool_design](mcp_protocol_and_tool_design.md) | MCP 標準化工具描述與呼叫；工具設計決定模型好不好用 | Client / Server / Tools / Resources / Prompts、`tools/list` 與 `tools/call` 時序圖、7 條工具設計守則 |
| [conversation_history_and_persistence](conversation_history_and_persistence.md) | 每次請求都要重送歷史，且要保持 tool call 配對 | 按則數 vs. 按回合截斷、記憶體快取與懶載入、整輪成功才批次落盤（失敗回滾）、給模型看 vs. 給人看的兩種歷史、重整後對話消失的原因、進階的滾動摘要（演算法、摘要如何存 DB、陷阱）|
| [sse_streaming_chat_api](sse_streaming_chat_api.md) | SSE 是以空白行分隔的純文字串流；後端 yield、前端讀取迴圈 | 事件格式、前後端分工、兩個端點 vs. 單一端點加旗標、串流／非串流各自適用情境 |
| [agent_runtime_isolation](agent_runtime_isolation.md) | 多 Agent 並行要隔離檔案系統、降低冷啟動 | Bare Repo + Git Worktree、Warm Session Pool、與傳統 Worker 架構對照 |
| [worktree_vs_clone_experiment](worktree_vs_clone_experiment.md) | 實測 Worktree 比多次 Clone 省多少 | 實驗設計、結果（10 個沙盒體積 −85.7%、建立耗時約 12 倍快）、解讀與注意事項 |

## 問題導向速查

| 我想知道… | 看哪裡 |
|---|---|
| 為什麼工具越多越吃 context？ | [tool_calling_template_rendering](tool_calling_template_rendering.md)（現象表） |
| 模型把工具呼叫當成一般文字輸出怎麼辦？ | [agent_loop_tool_execution](agent_loop_tool_execution.md)（備援一節） |
| 比較多個項目時輪數用完被中止？ | [agent_loop_tool_execution](agent_loop_tool_execution.md)（同一輪多個呼叫）、[mcp_protocol_and_tool_design](mcp_protocol_and_tool_design.md)（彙總工具） |
| 模型遇到錯誤一直重試？ | [agent_loop_tool_execution](agent_loop_tool_execution.md)（System Prompt 與行為） |
| 工具會改資料，怎麼讓使用者先確認？等人時怎麼不卡住別人？ | [human_in_the_loop_tool_confirmation](human_in_the_loop_tool_confirmation.md) |
| 工具描述該怎麼寫、回傳該放什麼？ | [mcp_protocol_and_tool_design](mcp_protocol_and_tool_design.md)（設計守則） |
| 換模型要改什麼？ | [tool_calling_template_rendering](tool_calling_template_rendering.md)（`ollama show --modelfile`） |
| 裁切歷史時為什麼不能拆開 tool call 和結果？按則數還是按回合裁？ | [conversation_history_and_persistence](conversation_history_and_persistence.md)（截斷策略比較） |
| 中途失敗時資料庫為什麼不能留半截對話？ | [conversation_history_and_persistence](conversation_history_and_persistence.md)（原子寫入） |
| 重整頁面後對話消失？ | [conversation_history_and_persistence](conversation_history_and_persistence.md)（實務提醒） |
| 前端怎麼讀 SSE？什麼時候不該串流？ | [sse_streaming_chat_api](sse_streaming_chat_api.md) |
| 一次工具呼叫實際送了幾次請求？第二次為什麼比較快？ | [tool_call_sequence_walkthrough](tool_call_sequence_walkthrough.md) |
| 「第 N 輪結束」到底指什麼？ | [agent_loop_tool_execution](agent_loop_tool_execution.md)（一輪的定義） |
| 長對話怎麼用「近期原文 + 早期摘要」？摘要要存 DB 嗎？ | [conversation_history_and_persistence](conversation_history_and_persistence.md)（第 5 節） |
| 對話記憶要不要用向量資料庫？ | [vector_db_vs_relational_for_chat_memory](../02_RAG_Retrieval/vector_db_vs_relational_for_chat_memory.md) |
| 多個 Agent 同時改程式碼會互相污染？ | [agent_runtime_isolation](agent_runtime_isolation.md) |
| Worktree 到底省多少？ | [worktree_vs_clone_experiment](worktree_vs_clone_experiment.md) |

## 相鄰主題

* 把對話當知識檢索：[vector_db_vs_relational_for_chat_memory](../02_RAG_Retrieval/vector_db_vs_relational_for_chat_memory.md)
* 驗證 Agent 行為：[llm_agent_eval_harness](../04_Eval_Optimization/llm_agent_eval_harness.md)
* 一次 chat 請求的 6 個步驟與時間花在哪：[llm_chat_request_lifecycle](../04_Eval_Optimization/llm_chat_request_lifecycle.md)
* 本機推論效能與 context：[local_llm_serving_performance](../04_Eval_Optimization/local_llm_serving_performance.md)
* 出問題怎麼排查：[local_ollama_gpu_and_docker_connectivity](../../03_Playbooks_Runbooks/troubleshooting/local_ollama_gpu_and_docker_connectivity.md)
* 資料庫儲存模式：[sqlite_fixed_dataset_pattern](../../02_Infra_Architecture/02_Databases_Storage/sqlite_fixed_dataset_pattern.md)
* 案例：[Multica 架構總覽](../../05_Case_Studies/multica_ai/00_architecture_overview.md)
