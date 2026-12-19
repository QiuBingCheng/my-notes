---
title: 對話歷史管理與持久化（含 tool call 配對、快取與原子寫入）
tags: [llm, conversation-history, sqlite, context, agent, persistence]
status: evergreen
updated: 2026-12-19
---

# 對話歷史管理與持久化

LLM 不會自動記得上一次呼叫，**應用程式每次請求都要把相關歷史再送給模型**。歷史越長，token、成本與延遲越高。

## 1. 歷史必須保持訊息結構完整

一次帶工具的對話包含三種訊息，彼此有配對關係：

1. assistant 的 **tool call**
2. 對應的 **tool result**
3. 後續 assistant 回答

對話格式要求 `tool` 訊息前面必須有對應的 `assistant(tool_calls)`，再往前要有 `user`。直接「只保留最後 N 則」可能切在工具呼叫鏈中間，留下孤立的 `tool` 訊息，導致 API 報錯，或讓小模型混亂。

### 截斷策略比較

| | 按固定「訊息則數」 | 按「完整回合（Turn）」 |
|---|---|---|
| 切割單位 | 單一訊息（user / assistant / tool 各算 1 則） | 一個完整問答（`user` 到最終 `assistant`） |
| 切斷工具鏈的風險 | 較高 | 很低（邊界天然落在 `user` 之間） |
| 做法 | 保留最近 N 則後，**往後丟到第一個 `user` 為止**（`while` 迴圈 pop 掉非 user 開頭的訊息） | 以回合為單位計數 |
| 建議 | 中短對話簡單夠用 | 工具輪次多時更穩；建議再疊加總字數／token 上限 |

## 2. 記憶體快取 + 資料庫

記憶體中的 session 在重啟後會消失，所以用資料庫持久化，並保留一層記憶體快取：

| 角色 | 說明 |
|---|---|
| **快取** | 避免每次追問都查資料庫、重做裁切 |
| **懶載入判斷鍵** | `if session_id not in sessions:` 只在**伺服器重啟後第一次用到該 session** 時，才從資料庫還原最近 N 則 |
| **交易暫存區** | 承載進行中的 user / assistant / tool 訊息，失敗時可回滾 |

資料表：

- 訊息表保存每則訊息（含 tool call / tool result 的 JSON）。
- 對話表保存列表資訊；**標題由第一句使用者訊息截取**（例如前 30 字）。
- 舊資料需要「補建」對話列表的遷移步驟（backfill）。

### 寫入時機：整輪成功才批次落盤（原子性）

```mermaid
flowchart TD
    A["記錄 base = len(history)"] --> B["提問期間：新訊息只 append 進記憶體"]
    B --> C{"整輪成功？"}
    C -- 是 --> D["db.save_messages(history[base:])\n+ 更新對話列表\n（在裁切之前）"]
    C -- 否/斷線 --> E["finally: del history[base:]\n撤銷半成品"]
```

- 若邊問邊寫，中途失敗會在資料庫留下不完整的對話鏈（有 tool call 沒有結果），之後還原就會出問題。
- 在**裁切之前**落盤，確保資料庫保存的是完整訊息，裁切只影響送給模型的內容。

## 3. 兩種「歷史」要分開

| 用途 | 內容 | 來源 |
|---|---|---|
| 給**模型**看（Prompt） | 受 context window 與成本限制：最近 N 則，或「近期原文 + 早期壓縮摘要」，結構要完整 | `load_recent` + 裁切 |
| 給**人**看（UI） | 完整歷史；工具結果併回對應的呼叫，一起顯示 | `load_all` → 轉成顯示項目 |

混用會出問題：給模型的要裁切，給人看的不能少。

## 4. 實務提醒

- **重整頁面後對話消失**：前端的 `localStorage` 通常只存 **session id**，不存對話內容。重整時 id 還在、後端也有資料，但畫面是重建的空白容器；載入時要呼叫「讀取歷史」端點並重新渲染。檢查方式：DevTools → Application → Local Storage 看 id 是否保持不變。
- **評測、測試用的對話要用獨立 session 並在結束後刪除**，免得污染使用者的對話列表。
- 歷史累積會讓每次請求變慢：實測一次含歷史的請求，模型耗時 74 秒（輸入約 4500 token）。換主題時開新對話。
- **對話要不要放向量資料庫**：單次連續對話重視時間順序，用關聯式資料庫即可，見 [vector_db_vs_relational_for_chat_memory](../02_RAG_Retrieval/vector_db_vs_relational_for_chat_memory.md)。
- 尚未處理的方向：長對話摘要（見下方第 5 節）、依使用者隔離、依 token 數裁切。

## 5. 進階：滾動摘要（近期原文 + 早期摘要）

單純截斷會把舊內容整段丟掉，模型就忘記對話開頭的條件。滾動摘要用另一次模型呼叫，把**要被擠出去的舊回合壓成一小段文字**留在 context 裡，用少量 token 保住重點（有損壓縮）。

```text
送給模型 = system prompt
        + 【早期摘要】（一小段文字，累積更新）
        + 近期原文（最近幾個完整回合，原封不動）
        + 這次的問題
```

### 演算法

1. 歷史超過預算（回合數或 token）時觸發。
2. 取出**最舊的幾個完整回合**（以回合為單位切，不拆開 tool call 與結果）。
3. 把「現有摘要 + 這幾個回合」交給模型，產生**新的摘要**（累積更新，不是每次重摘全部）。
4. 用新摘要取代舊摘要，並從送給模型的歷史移除那幾個回合。
5. 持久化摘要與涵蓋範圍。

```python
async def compact(session):
    turns = split_turns(session.history)           # 依 user 開頭切成完整回合
    if len(turns) <= KEEP_TURNS:
        return
    old, recent = turns[:-KEEP_TURNS], turns[-KEEP_TURNS:]
    session.summary = await llm_summarize(SUMMARY_PROMPT, session.summary, render(old))
    session.history = [m for t in recent for m in t]
    db.save_summary(session.id, session.summary, upto=last_msg_id(old))

def build_prompt(session):
    msgs = [{"role": "system", "content": SYSTEM_PROMPT}]
    if session.summary:
        msgs.append({"role": "system", "content": f"先前對話摘要：\n{session.summary}"})
    return msgs + session.history
```

### 摘要也要存資料庫（原始訊息仍保留）

| | 原始訊息 | 摘要 |
|---|---|---|
| 用途 | 畫面顯示、重新計算、除錯 | 只送給模型，代替被擠出去的舊內容 |
| 可否重建 | 真相來源 | 不可靠：模型產生，同樣輸入未必得到同樣輸出 |

不存的後果：重啟後只能重新摘要，要多一次慢的模型呼叫，且結果和之前不同，對話的「記憶」被悄悄改寫。

要存的不只是文字，還有**涵蓋到哪裡**：

```sql
-- 方案 A：加在對話表
ALTER TABLE conversations ADD COLUMN summary TEXT;
ALTER TABLE conversations ADD COLUMN summary_upto_msg_id INTEGER;   -- 已被摘要吃掉的最後一則
ALTER TABLE conversations ADD COLUMN summary_updated_at TEXT;

-- 方案 B：獨立 append-only 表（保留每個版本，利於追查摘要漂移）
CREATE TABLE summaries (conversation_id TEXT, upto_msg_id INTEGER, summary TEXT, model TEXT, created_at TEXT);
```

- **還原**：載入摘要，再載入 `id > summary_upto_msg_id` 的最近訊息；沒有 `upto` 就不知道哪些訊息已被摘要，會重複或遺漏。
- **寫入**：摘要與 `upto` 一次更新；壓縮失敗就不更新、下次重試；壓縮在回答完成後**非同步**進行，不要卡住使用者。

### 陷阱

| 問題 | 對策 |
|---|---|
| 摘要漂移與編造（反覆摘要逐漸失真，猜測被寫成事實） | prompt 要求「只保留已確認的事實，不要推測」；方案 B 保留版本以便追查 |
| 具體數字與識別碼被漏掉 | 要求保留關鍵數字；或把「已選的項目、時間範圍」等**結構化事實另存欄位**，不經過模型改寫（比摘要更可靠） |
| 額外的模型呼叫很慢（本機大模型可能數十秒） | 以 token 預算觸發而非每輪；非同步執行 |
| 工具結果很長（單次可能上千 token） | 摘要前先截短，或只留關鍵欄位 |
| 小模型的摘要品質不穩 | 用[評測](../04_Eval_Optimization/llm_agent_eval_harness.md)驗證「摘要後仍答得出之前的條件」 |

### 何時值得做

對話通常幾個回合就換主題時，滑動視窗加足夠大的 context 已夠用，摘要反而多一次慢呼叫。**很長、跨多個主題的對話**才有明顯收益。其他替代：依 token 而非則數裁切、檢索式記憶（見 [vector_db_vs_relational_for_chat_memory](../02_RAG_Retrieval/vector_db_vs_relational_for_chat_memory.md)）。

## 相關筆記

* 串流中途斷線與非串流降級：[sse_streaming_chat_api](sse_streaming_chat_api.md)
* Context 長度與成本：[local_llm_serving_performance](../04_Eval_Optimization/local_llm_serving_performance.md)
* 儲存模式：[sqlite_fixed_dataset_pattern](../../02_Infra_Architecture/02_Databases_Storage/sqlite_fixed_dataset_pattern.md)
* 迴圈：[agent_loop_tool_execution](agent_loop_tool_execution.md)
