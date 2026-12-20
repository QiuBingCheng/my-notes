---
title: 一次 LLM chat 請求的生命週期（以 Ollama 為例）：從 HTTP 到 tool_calls
tags: [llm, ollama, inference, prefill, decode, kv-cache, chat-template, latency]
status: evergreen
updated: 2026-12-19
---

# 一次 LLM chat 請求的生命週期（Ollama）

程式呼叫 `ollama.chat(messages=..., tools=...)` 看起來只是一個函式，幕後其實依序經過 6 個步驟。

> **一句話**：程式給結構化資料，Ollama 負責「轉模板 → 跑推論 → 解析回結構化結果」。

```mermaid
flowchart LR
    A["1 發送請求\nHTTP POST /api/chat"] --> B["2 載入模型\n權重 + KV Cache"]
    B --> C["3 套用模板\n組成純文字 Prompt"]
    C --> D["4 推論\nPrefill → Decode"]
    D --> E["5 解析輸出\n文字 vs. tool_calls"]
    E --> F["6 回傳 ChatResponse\n+ token 統計"]
```

## 6 個步驟

| # | 步驟 | 發生什麼 | 影響什麼 |
|---|---|---|---|
| 1 | **發送請求** | 把 `messages`、`tools` 與選項（`stream`、`options.temperature`、`options.num_ctx`、`think`、`keep_alive`）序列化成 JSON，HTTP `POST` 到 `/api/chat`（客戶端函式庫只是包裝這個呼叫） | 連線位址、請求大小 |
| 2 | **載入模型** | 若模型不在記憶體，讀取權重（GGUF 格式）、Tokenizer 與預設設定，並依 `num_ctx` **配置 KV Cache** | **第一次請求很慢**（冷載入）；`keep_alive` 決定多久後卸載；`num_ctx` 決定 KV Cache 佔多少記憶體 |
| 3 | **套用模板** | 依模型專屬的 `TEMPLATE`（例如 Qwen 的 ChatML）把 system / user / assistant / tool 訊息與 `<tools>` 定義組成**一整段純文字 Prompt** | 工具定義變成固定的 token 成本，見 [tool_calling_template_rendering](../03_Agents_Workflows/tool_calling_template_rendering.md) |
| 4 | **推論** | 先轉成 token ID，**Prefill**（一次處理整段 Prompt，寫入 KV Cache），再 **Decode**（一個 token 一個 token 預測，直到停止詞或長度上限） | 見下方「時間花在哪」 |
| 5 | **解析輸出** | 辨識 `<tool_call>...</tool_call>` 標籤，分離一般文字（`content`）與結構化的 `tool_calls` | 標籤壞掉時解析不到，JSON 變成回答文字，見 [agent_loop_tool_execution](../03_Agents_Workflows/agent_loop_tool_execution.md) |
| 6 | **回傳物件** | 封裝成 `ChatResponse`：`message`（`content`、`tool_calls`、思考內容）、`done`、`done_reason`、耗時與 token 統計；串流時分成多個 chunk，**最後一塊**帶統計 | 應用程式據此決定是否再跑一輪 |

## 時間花在哪（Prefill vs. Decode）

| 階段 | 特性 | 變慢的原因 | 對應欄位 |
|---|---|---|---|
| 載入 | 只有模型不在記憶體時才有 | 模型大、儲存慢 | `load_duration` |
| **Prefill** | 整段 Prompt **平行**處理，速度以 token/秒計通常遠高於 decode | **Prompt 太長**（歷史、工具定義、工具結果） | `prompt_eval_count` / `prompt_eval_duration` |
| **Decode** | **逐 token** 生成，無法平行；是慢的主因 | **回答太長**、模型太大、沒用到 GPU | `eval_count` / `eval_duration` |

```text
total_duration ≈ load_duration + prompt_eval_duration（prefill）+ eval_duration（decode）+ 其他
```

- 生成速度（tokens/秒）＝ `eval_count ÷ eval_duration`（換算成秒）；提示處理速度同理用 `prompt_eval_*`。
- 對「帶很多工具與歷史」的 Agent，**Prompt 很長**，所以 prefill 的耗時不能忽略；每輪工具迴圈都要再付一次。
- 實測參考（Intel Arc 內顯、7b）：生成約 11 tokens/秒；第一次請求另加數秒的載入時間。

## 實用：把這些統計記進 log

最後一塊 chunk 有 `prompt_eval_count`、`eval_count`、`total_duration`，每輪記錄下來，就能回答：

- context 是不是快滿了（輸入 token 逼近 `num_ctx`）？
- 慢是慢在 prefill、decode，還是冷載入？
- 每輪工具迴圈各花多少？

## 對應的調整旋鈕

| 想改善 | 做法 |
|---|---|
| 冷載入 | 調長 `keep_alive`（代價是記憶體持續被佔用） |
| Prefill 慢 | 縮短 Prompt：精簡工具定義、裁切歷史；避免把 `num_ctx` 開得過大 |
| Decode 慢 | 用 GPU、較小模型、要求較短的回答、關閉會「先思考」的模式 |
| 行為不穩 | `temperature=0` |

詳細數字與設定見 [local_llm_serving_performance](local_llm_serving_performance.md)。

## 相關筆記

* 模板如何渲染工具：[tool_calling_template_rendering](../03_Agents_Workflows/tool_calling_template_rendering.md)
* 迴圈與備援解析：[agent_loop_tool_execution](../03_Agents_Workflows/agent_loop_tool_execution.md)
* 效能與 context 設定：[local_llm_serving_performance](local_llm_serving_performance.md)
* 串流給前端：[sse_streaming_chat_api](../03_Agents_Workflows/sse_streaming_chat_api.md)
