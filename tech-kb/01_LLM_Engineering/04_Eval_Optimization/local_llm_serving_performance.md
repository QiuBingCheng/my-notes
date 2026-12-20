---
title: 本機 LLM 推論效能：Streaming、GPU 加速與 Context 長度
tags: [llm, ollama, performance, streaming, sse, gpu, context, qwen3]
status: evergreen
updated: 2026-12-19
---

# 本機 LLM 推論效能：Streaming、GPU 加速與 Context 長度

## 1. Streaming 改善的是「感受」，不是速度

> SSE 格式、前後端分工與端點設計見 [sse_streaming_chat_api](../03_Agents_Workflows/sse_streaming_chat_api.md)；這裡只談效能面。

非串流 API 等模型生成完才回傳；Streaming 逐段傳送，使用者更早看到內容。

- 建議同時保留非串流介面（內部收集同一串事件後一次回傳），方便評測與測試。
- Streaming **不會讓推論變快**。實測：工具呼叫本身約 0.1 秒，等待幾乎都花在模型推論。

## 2. GPU 加速：Docker 內的 Ollama 用不到 Intel 內顯

**症狀**：`ollama ps` 的 PROCESSOR 欄顯示 `100% CPU`，生成很慢。
**原因**：Docker（WSL2）容器無法使用 Intel 內顯，只能純 CPU。
**做法**：把 Ollama 移到**主機本機**執行，容器連過去（連線方式見 [docker_compose_host_services](../../02_Infra_Architecture/04_Containers_CICD/docker_compose_host_services.md)）。

Windows + Intel Arc 內顯的設定：

1. 安裝桌面版 Ollama。
2. 使用者環境變數：`OLLAMA_VULKAN=1` 與 `OLLAMA_IGPU_ENABLE=1`，然後**完全重啟 Ollama**（含系統匣）。
3. 驗證：`ollama ps` → `100% GPU`；log 看到 `library=Vulkan`。若看到 `dropping integrated GPU; to enable, set OLLAMA_IGPU_ENABLE=1`，表示內顯被丟棄了。

實測（Intel Arc 130T 內顯，系統共用記憶體）：

| 模型 | 生成速度 / 一次提問 |
|---|---|
| qwen2.5:7b（GPU） | 約 11 tokens/秒 |
| qwen3:14b（GPU） | 一次含工具呼叫的提問約 30 秒～1 分鐘 |

內顯沒有專用顯存，吃的是系統記憶體，較大的模型受限於記憶體頻寬，提升幅度要實測。

## 3. Context 長度（`num_ctx`）

context ＝ 一次請求中模型能看到的 **token 總數上限**，包含 system prompt、**工具定義**、歷史、工具結果與要生成的回答。超過時 Ollama 預設從最前面截掉，也就是 system prompt 會悄悄消失，行為變差卻不報錯。

- 固定成本很高：system prompt + 11 個工具定義約 3000 token。實測一次含歷史的請求輸入達 **4514**，超過預設的 4096。
- 調大：`options.num_ctx`（或 `OLLAMA_CONTEXT_LENGTH`）；`ollama ps` 的 CONTEXT 欄可確認。
- 代價：KV cache 佔記憶體、提示處理變慢。

KV cache 大小的粗估（**估算值，請以 `ollama ps` 的 SIZE 驗證**）：

```text
每 token KV ≈ 2 (K 和 V) × 層數 × KV head 數 × head 維度 × 2 bytes (fp16)
Qwen3-14B（假設 40 層、8 KV heads、head 128）≈ 160 KB/token
4096 → 0.7 GB　8192 → 1.3 GB　16384 → 2.6 GB　32768 → 5.2 GB
```

加上約 9 GB 的模型本體即可判斷放不放得下。

- **記錄實際 token 數**：Ollama 最後一塊回應帶有 `prompt_eval_count`（輸入）與 `eval_count`（輸出）、`total_duration`，每輪都記進 log，才知道 context 夠不夠。

## 4. 其他旋鈕

| 設定 | 說明 |
|---|---|
| Thinking（`think`） | Qwen3 先思考再回答，明顯更慢且輸出含思考內容；工具型應用通常關閉 |
| `temperature=0` | 工具選擇更穩定、可重現 |
| keep-alive（`OLLAMA_KEEP_ALIVE`） | 預設閒置數分鐘後卸載模型，下次要重新載入；常用就調長，代價是記憶體一直被佔 |
| 模型大小 | 小模型快但工具選擇與日期推算較差；以[評測](llm_agent_eval_harness.md)判斷值不值得換 |
| 對話長度 | 歷史累積會拖慢每次請求；換主題開新對話 |

## 5. 看 log 排查

Windows 本機 Ollama：`%LOCALAPPDATA%\Ollama\server.log`（模型載入、是否用 GPU、每次請求耗時），`app.log` 是桌面程式的 log。

```powershell
Get-Content "$env:LOCALAPPDATA\Ollama\server.log" -Wait -Tail 30
```

更細：設 `OLLAMA_DEBUG=1`。

## 相關筆記

* 一次請求經過哪些步驟、時間花在哪：[llm_chat_request_lifecycle](llm_chat_request_lifecycle.md)
* 評測不同模型／設定：[llm_agent_eval_harness](llm_agent_eval_harness.md)
* 工具定義的 context 成本：[tool_calling_template_rendering](../03_Agents_Workflows/tool_calling_template_rendering.md)
* 歷史累積：[conversation_history_and_persistence](../03_Agents_Workflows/conversation_history_and_persistence.md)
* 排查流程：[local_ollama_gpu_and_docker_connectivity](../../03_Playbooks_Runbooks/troubleshooting/local_ollama_gpu_and_docker_connectivity.md)
