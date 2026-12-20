```Mermaid
sequenceDiagram
    autonumber
    participant UI as 前端 UI<br/>(Fetch / SSE)
    participant API as FastAPI 後端<br/>(Context Builder)
    participant DB as PostgreSQL<br/>(原文 / 摘要)
    participant LLM as Ollama<br/>(/api/chat)

    %% 1. 使用者送訊
    rect rgb(240, 248, 255)
        Note over UI, DB: ① 使用者送訊與留底
        UI->>API: POST /chat (user prompt)
        API->>DB: INSERT messages (role: user, Append-only)
    end

    %% 2. 讀摘要與近期原文
    rect rgb(245, 245, 245)
        Note over API, DB: ② 讀摘要並組裝上下文
        API->>DB: 撈取最新摘要 (covered_until_seq)
        API->>DB: 撈取邊界後的近期原文
        DB-->>API: 回傳摘要快照 + 近期原文
        API->>API: 組裝 messages (system摘要 + 近期原文)
    end

    %% 3. Tool Calling 迴圈
    rect rgb(255, 248, 235)
        Note over API, LLM: ③ Tool Calling 迴圈（非串流）
        loop 若需要呼叫工具
            API->>LLM: chat(messages, tools, stream=False)
            LLM-->>API: 回傳 tool_calls
            API-->>UI: (選配) SSE 狀態事件 {"status": "calling_tool"}
            API->>API: 本地執行工具函式並取得結果
            API->>API: 將 role: tool 結果附加回 messages
        end
    end

    %% 4. SSE 串流回覆
    rect rgb(235, 250, 240)
        Note over UI, LLM: ④ SSE 串流回覆（邊算邊推）
        API->>LLM: chat(messages, stream=True)
        loop 逐塊產出 Token
            LLM-->>API: chunk.message.content
            API-->>UI: data: {"token": "..."}\n\n
        end
        API-->>UI: data: [DONE]\n\n
    end

    %% 5. 寫入原文與條件式更新摘要
    rect rgb(248, 240, 255)
        Note over API, LLM: ⑤ 寫入原文與條件式更新摘要
        API->>DB: INSERT messages (role: assistant, Append-only)
        opt Token 水位超過 60%–80%
            API->>LLM: 背景任務：增量壓縮摘要 (stream=False)
            LLM-->>API: 回傳新摘要內容
            API->>DB: UPSERT session_summaries & 更新 covered_until_seq
        end
    end
```
