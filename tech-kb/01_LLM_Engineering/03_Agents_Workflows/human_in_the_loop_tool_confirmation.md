---
title: 寫入類工具的人工確認：預設拒絕、等待確認與併發控制
tags: [llm, agent, human-in-the-loop, tool-calling, mcp, fastapi, sse, asyncio, concurrency]
status: evergreen
updated: 2026-12-26
---

# 寫入類工具的人工確認：預設拒絕、等待確認與併發控制

> 核心設計：**SSE 串流負責把推理與「請確認」推給瀏覽器；另一個短連線 REST（`/api/confirm/{id}`）負責把使用者的決定送回來並喚醒等待中的 `Future`；等人的期間讓出全域鎖，不拖累其他對話。**

## 0. 先搞懂：要解決什麼問題

查詢工具查錯了頂多答錯；**寫入工具（改資料、刪資料）執行了就收不回來**。所以工具執行前要有一道由「人」決定的關卡。這帶來三個工程問題：

| 問題 | 為什麼難 | 對應的做法 |
|---|---|---|
| 誰來決定要不要確認？ | 靠 prompt 請模型「先問使用者」只是請求，模型可能忘記或被誘導 | **關卡放在程式裡**，且**預設拒絕**（§1） |
| 程式怎麼「停下來等人」？ | SSE 是單向的（伺服器→瀏覽器），瀏覽器的回答要走另一條路送回來；兩條路要接起來 | 用 `confirm_id` 配對 + `Future` 當「一次性信箱」（§3） |
| 等人的時候別人怎麼辦？ | 等人可能等一分鐘；若一直抓著全域鎖，所有人的對話都被卡住 | 等待期間**暫時放鎖**（§2） |

### Future 是什麼（最小說明）

`Future` 是「**還沒有、但承諾之後會有的一個值**」。把它想成一個一次性的信箱：

- 等的人：`await future` →「我睡到信箱裡有東西為止」，睡覺期間事件迴圈去處理別的事。
- 送的人：`future.set_result(True/False)` →「把結果放進信箱」，等的人就被喚醒、從原地繼續。

所以 `/api/confirm` 這個端點**很短**：它不呼叫模型、不執行工具，只是把「同意／拒絕」放進信箱就回傳。真正繼續工作的，是原本睡在 `await` 的那個流程。

## 1. 權限與確認策略（Fail-Closed）

* **用 MCP 工具的 `annotations` 推導**哪些工具要確認：
  * `needs_confirm = not (a and a.read_only_hint)`：**預設拒絕**，只有明確宣告 `read_only_hint=True` 才免確認；沒宣告的一律要確認。
  * `destructive = bool(a and a.destructive_hint)`：標記高風險操作，前端用紅框警示。
  * `description`：取說明首行當確認卡片摘要。
* **為什麼是預設拒絕**：新增工具時忘了標註，結果是「多問一次」，而不是「默默改資料」。出錯的方向是安全的。
* **信任邊界**：`annotations` 只是工具自己的**宣告**。自家可信的 MCP Server 可以直接信；接第三方 Server 就不能，要補白名單、參數審查或一律強制確認。
* **執行的是存下來的參數**：確認端點只收「同意與否」，**不接受新的參數**；卡片顯示的是伺服器實際要執行的那組，不是模型口頭描述的內容。

## 2. 併發與鎖定分層：`active` vs. 全域鎖

不是封鎖全站，而是把兩件事拆開：

| 層級 | 保護對象 | 行為 |
| :--- | :--- | :--- |
| 每個對話的「進行中」標記（如 `state.active`） | 同一個 `session_id` | 同對話並行提問直接拒絕（`409`），避免同一份歷史被兩次提問交錯寫入 |
| 全域鎖（如 `chat_lock`） | 跨對話共用資源（Ollama / MCP session） | 一次只讓一個 Turn 進去；其他對話排隊 |

**鎖的生命週期（`TurnLock`）**：

* Turn 開始取得全域鎖；結束、例外或取消時釋放。
* 進入人工確認時，用 `async with turn.released():` **暫時放開**，離開區塊時（`finally`）再取回。
* 要記錄「目前有沒有真的持有」（`held`）：等待中被取消、沒能重新取鎖時，離開時就不能再 `release()`，否則會釋放不屬於自己的鎖。

## 3. 雙通道確認交互與自動續答

### 分工

1. **SSE 通道**（`POST /api/chat/stream`）：推播 `token`、`discard`、`tool_call`、`confirm_required`、`waiting`、`tool_result`、`done`。
2. **確認通道**（`POST /api/confirm/{confirm_id}`）：只收 `session_id` 與 `approve`，驗證後對 `pending[cid]["future"]` 呼叫 `set_result(bool(approve))` 並立即回傳：
   * `404` 不存在或已逾時／`403` 不屬於這個對話／`409` 已處理過。

### 時序圖

```mermaid
sequenceDiagram
    autonumber
    actor User as 使用者
    participant FE as 前端 (Browser)
    participant API as FastAPI (run_agent / confirm)
    participant Lock as TurnLock (chat_lock)
    participant LLM as Ollama
    participant MCP as MCP Server

    User->>FE: 輸入提問並送出
    FE->>API: POST /api/chat/stream (SSE 連線建立)
    API->>Lock: acquire()
    API->>LLM: chat(stream=True, tools)
    LLM-->>FE: token / tool_call (經 SSE)

    alt 需要人工確認 (needs_confirm=True)
        API->>API: 建立 cid 與 Future，存入 pending[cid]
        API-->>FE: confirm_required (id, name, args, timeout)
        API->>Lock: released() 暫時放開 chat_lock
        FE->>User: 顯示確認卡片

        loop 等待確認（最長 CONFIRM_TIMEOUT）
            API-->>FE: waiting (心跳 / 斷線偵測)
        end

        User->>FE: 點擊「確認」或「拒絕」
        FE->>API: POST /api/confirm/{cid} (session_id, approve)
        API->>API: resolve_confirmation() -> future.set_result(approve)
        API-->>FE: 200 OK (前端仍須保持原 SSE)

        API->>Lock: 重新 acquire()，清理 pending[cid]

        alt 使用者同意
            API->>MCP: call_tool(name, args)
            MCP-->>API: 執行結果
            API->>API: history.append(role=tool, output)
        else 使用者拒絕或逾時
            API->>API: history.append(role=tool, "[DENIED] ...")
        end
    else 免確認工具
        API->>MCP: call_tool(name, args)
        MCP-->>API: 執行結果
        API->>API: history.append(role=tool, output)
    end

    API-->>FE: tool_result (經 SSE)
    API->>LLM: 下一輪 chat(stream=True, 含 tool 結果)
    LLM-->>FE: 最終回覆 token (經 SSE)
    API-->>FE: done (落盤 DB、清除進行中標記)
    API->>Lock: release()
```

### 為什麼確認完模型會自動回下一句？

* `/api/confirm` **只解鎖 `Future`，不呼叫模型**。
* 被喚醒的是原本暫停在確認閘門的 Agent 迴圈：
  * **同意** → 呼叫 MCP 取得結果。
  * **拒絕／逾時** → 跳過執行，改組一則 `[DENIED] ...`。
* 兩者都以 `role: "tool"` 寫入歷史，外層迴圈進入下一輪 `chat`，模型據此產生最終回覆。

> 拒絕不是錯誤，而是「一個工具結果」。`[DENIED]` 要明講：**操作沒有執行、不要重試、向使用者說明**；否則模型可能換個參數再試一次，或謊稱已完成。

## 4. 工具執行迴圈、中斷清理與等待細節

### 單一工具的處理管線

1. 發出 `tool_call`、複製參數、`output = None`。
2. 若 `needs_confirm`，用 `async with aclosing(confirm_gate(...))` 跑閘門；未核准就把 `output` 設為 `[DENIED] ...`。
3. 若 `output is None`，才委託 MCP 執行（例外轉成 `[ERROR] ...`）。
4. 發出 `tool_result`，把 `role: "tool"` 訊息加入歷史。
5. 同一輪的多個工具**循序**處理；`aclosing` 確保串流被提前關閉時，仍會走完清理與取回鎖。

### 閘門的 `yield` 與分段等待

* `yield {"type": "confirm_required", ...}` 會**暫停**這個 async generator（保留區域變數與 `pending[cid]`），把事件交給 SSE 送出；下游繼續拉取時，從下一行恢復。
* 等待迴圈用「分段等」兼顧逾時與連線存活：

  ```python
  while approved is None and (remaining := deadline - loop.time()) > 0:
      try:
          approved = await asyncio.wait_for(asyncio.shield(fut), min(HEARTBEAT, remaining))
      except asyncio.TimeoutError:
          yield {"type": "waiting"}   # 心跳
  ```

  * `min(HEARTBEAT, remaining)`：每次最多等一個心跳間隔，不會一次睡到逾時。
  * `asyncio.shield(fut)`：`wait_for` 逾時時會取消它包住的東西；用 `shield` 保護，`fut` 才不會被順手取消，之後 `set_result()` 還喚醒得了。沒有它的後果：逾時後 `fut` 已被取消，使用者再按確認時 `set_result()` 會丟 `InvalidStateError`（實測與原理見 [python_asyncio_wait_for_and_shield](../../02_Infra_Architecture/05_Languages_Runtimes/python_asyncio_wait_for_and_shield.md)）。
  * `TimeoutError` 時送出 `waiting`：保持連線活動，**也是偵測斷線的機會**——使用者關掉頁面時，伺服器要等到下一次寫出才會發現連線斷了；不送心跳就得等到完整逾時。
* **三個出口**：同意／拒絕（`fut` 完成）、逾時（`approved is None`）、斷線／關閉（`aclosing` 觸發 `finally`，清掉 `pending`）。

## 5. 端到端生命週期與落盤原則

1. 登記「進行中」標記、記下 `base = len(history)`、加入 user 訊息、取得 `TurnLock`。
2. 多輪推理與工具確認（必要時還原文字型工具呼叫並發 `discard`）。
3. 整輪成功才把 `history[base:]` 批次寫入資料庫；失敗或中途離開則回滾 `history[base:]`，最後清除標記與鎖。

## 6. 已知限制

* **MCP Server 本身不驗證「是否經過確認」**：關卡在自己的 chatbot；別的 client 直接連 MCP 就沒有。真實系統要在伺服器端做授權（身分、角色、簽核）。
* **確認期間重新整理頁面，這一輪就作廢**（沒執行、也不寫入歷史），要重問。
* 確認的是「這一組參數」，不保證參數在業務上正確；業務規則仍要由工具自己驗證（例如排程不得重疊）。

## 相關筆記

* `wait_for` / `shield` 的取消機制與實測：[python_asyncio_wait_for_and_shield](../../02_Infra_Architecture/05_Languages_Runtimes/python_asyncio_wait_for_and_shield.md)
* 迴圈、輪數上限與備援：[agent_loop_tool_execution](agent_loop_tool_execution.md)
* 協定與工具設計（annotations 屬於工具描述的一部分）：[mcp_protocol_and_tool_design](mcp_protocol_and_tool_design.md)
* SSE 事件格式與前後端分工：[sse_streaming_chat_api](sse_streaming_chat_api.md)
* 整輪成功才落盤、失敗回滾：[conversation_history_and_persistence](conversation_history_and_persistence.md)
* 一次工具呼叫的時序：[tool_call_sequence_walkthrough](tool_call_sequence_walkthrough.md)
