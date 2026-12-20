---
title: Tool Calling 原理：工具定義如何被模板渲染成提示
tags: [llm, tool-calling, chat-template, ollama, qwen3, mcp]
status: evergreen
updated: 2026-12-19
---

# Tool Calling 原理：工具定義如何被模板渲染成提示

模型本身並不直接支援 MCP 協定，而是透過 **API 介面層統一標準** 加上 **推論引擎的模板轉譯** 來串接外部工具。

* **架構分工**：MCP Server 提供標準化工具清單；應用程式（Host / Client）把它轉成業界通用的 **OpenAI `tools`（JSON Schema）格式**傳給推論引擎。
* **模板轉譯**：模型不直接讀 JSON 物件。推論引擎透過 Modelfile 的 `TEMPLATE`，把工具定義渲染成純文字（例如塞進 system prompt 的 `<tools>...</tools>`）。
* **訓練條件反射**：模型在後訓練階段已熟習這套特殊標記，看到 `<tools>` 說明書後，就會依約定輸出 `<tool_call>...</tool_call>`。
* **反向解析**：推論引擎攔截模型輸出的 `<tool_call>` 文字，解析成程式可讀的 `tool_calls` 物件；應用程式執行工具後，再把結果包成訊息回傳給模型。

```mermaid
flowchart LR
    T["MCP Tool 定義"] --> S["OpenAI JSON Schema\n(API 統一介面層)"]
    S --> M["各模型專屬 TEMPLATE\n(純文字 system prompt + 特殊標記)"]
    M --> LLM["模型讀取並輸出 &lt;tool_call&gt;"]
    LLM --> P["引擎反向解析 → message.tool_calls"]
```

## 對照範例（Qwen3，來自 `ollama show --modelfile qwen3:14b`）

### 1. 應用程式傳給 Ollama API 的 JSON（OpenAI 格式）

```json
{
  "model": "qwen3:14b",
  "messages": [{ "role": "user", "content": "查台中天氣" }],
  "tools": [
    {
      "type": "function",
      "function": {
        "name": "get_weather",
        "description": "取得指定城市天氣",
        "parameters": {
          "type": "object",
          "properties": { "city": { "type": "string" } },
          "required": ["city"]
        }
      }
    }
  ]
}
```

### 2. 經 `TEMPLATE` 渲染後，模型實際收到的純文字

```text
<|im_start|>system
# Tools

You may call one or more functions to assist with the user query.

You are provided with function signatures within <tools></tools> XML tags:
<tools>
{"type": "function", "function": {"name": "get_weather", "description": "取得指定城市天氣", "parameters": {"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"]}}}
</tools>

For each function call, return a json object with function name and arguments within <tool_call></tool_call> XML tags:
<tool_call>
{"name": <function-name>, "arguments": <args-json-object>}
</tool_call><|im_end|>
<|im_start|>user
查台中天氣<|im_end|>
<|im_start|>assistant
```

### 3. 模型輸出與反向解析

模型吐出的原始文字：

```text
<tool_call>
{"name": "get_weather", "arguments": {"city": "台中"}}
</tool_call>
```

Ollama 解析後交給程式的是標準的 `message.tool_calls`，程式再執行對應工具（例如 `mcp.call_tool("get_weather", {"city": "台中"})`）。

## 這個原理解釋了哪些現象

| 現象 | 原因 |
|---|---|
| 工具越多，每次請求越吃 context | 渲染後的 `<tools>` 全部塞在 system prompt，是**每次請求的固定成本**（11 個工具約 3000 token） |
| `description` 寫得好壞直接影響選工具 | 它就是模型讀到的說明書 |
| 小模型有時把工具呼叫當一般文字輸出 | 沒照格式輸出標籤，引擎解析不到，`tool_calls` 為空 → 需要[文字備援](agent_loop_tool_execution.md) |
| 換模型時 MCP 與應用程式不用改 | 轉譯是各模型模板的工作；用 `ollama show --modelfile <模型>` 可看該模型的格式 |
| Qwen3 會先輸出 `<think>...</think>` | 模型的思考模式，可用 `think` 參數關閉 |

## 相關筆記

* 一次請求的完整流程：[llm_chat_request_lifecycle](../04_Eval_Optimization/llm_chat_request_lifecycle.md)
* 迴圈與備援：[agent_loop_tool_execution](agent_loop_tool_execution.md)
* 協定面：[mcp_protocol_and_tool_design](mcp_protocol_and_tool_design.md)
* Context 成本：[local_llm_serving_performance](../04_Eval_Optimization/local_llm_serving_performance.md)
