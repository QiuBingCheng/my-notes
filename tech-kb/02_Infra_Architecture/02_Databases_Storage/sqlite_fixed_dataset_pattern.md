---
title: SQLite 固定資料集模式：seed 腳本、唯讀開啟與時間區間裁切查詢
tags: [sqlite, dataset, seed, read-only, time-series, sql]
status: evergreen
updated: 2026-12-19
---

# SQLite 固定資料集模式

適用：模擬／靜態資料集要被多個服務讀取（API、工具、離線腳本），且希望**結果可重現**。

## 1. 為什麼固定資料並存進 SQLite

最初是啟動時在記憶體動態產生，缺點：時間窗隨「現在」平移，重啟前後資料不是同一份；每個服務各自產生一份。

| | 啟動時動態產生 | 固定後存 SQLite |
|---|---|---|
| 重現性 | 時間窗每次平移 | 完全固定，問題可重現 |
| 多服務共用 | 各自產生 | 同一個檔案，唯讀掛載 |
| 查詢 | 自己用程式篩選 | SQL + 索引 |
| 換成真實資料 | 要重寫 | 換資料來源，查詢層不動 |

JSON 檔次之：5 萬筆事件要整檔載入，也沒有索引與聚合查詢。

## 2. 產生方式

```mermaid
flowchart LR
    G["產生器\n固定亂數種子 + 固定終點時間"] --> S["seed 腳本\n（每次重建）"]
    S --> D[("data/app.db\n不進 git")]
    D --> A["服務 A（唯讀掛載）"]
    D --> B["服務 B（唯讀掛載）"]
    D --> C["離線腳本"]
```

- **固定亂數種子 + 固定終點**：同樣輸入得到完全相同的資料。
- seed 腳本**刪除並重建**資料庫，改了產生規則就重跑。
- `meta` 表存資料範圍等常數（資料起訖、標準值），讓各服務不必硬編碼。
- 產生的 `.db` 加進 `.gitignore`；保留可重新產生的腳本即可。

## 3. 唯讀開啟

```python
sqlite3.connect(f"file:{path}?mode=ro", uri=True)
```

搭配容器的 `:ro` 掛載（見 [docker_compose_host_services](../04_Containers_CICD/docker_compose_host_services.md)），誤寫入會直接失敗。

## 4. 結構建議（時間區間資料）

```sql
CREATE TABLE events (
  entity_id TEXT NOT NULL, start TEXT NOT NULL, end TEXT NOT NULL,
  state TEXT NOT NULL, reason TEXT, detail TEXT
);
CREATE INDEX idx_events ON events (entity_id, start);
```

- 時間存成 `YYYY-MM-DD HH:MM:SS` **文字**：字典序即時間序，可直接比較與排序。
- 對外輸出的時間要先**正規化格式**再比較（`00:00` 與 `00:00:00` 要視為同一時刻）。

## 5. 時間區間裁切後彙總

要算「某窗口內各狀態花了幾分鐘」，事件可能跨過窗口邊界，需要先裁切再加總：

```sql
SELECT state, reason,
       SUM((julianday(MIN(end, :e)) - julianday(MAX(start, :s))) * 1440.0) AS minutes
FROM events
WHERE entity_id = :t AND end > :s AND start < :e      -- 與窗口有交集
GROUP BY state, reason;
```

- 重疊條件：`end > s AND start < e`。
- 裁切：`MAX(start, s)`、`MIN(end, e)`（SQLite 的多參數 `MIN` / `MAX` 是純量函式）。
- 不變式可拿來當測試：所有狀態的分鐘數總和 = 窗口長度（窗口被限制在資料範圍內時）。

## 相關筆記

* 對話儲存：[conversation_history_and_persistence](../../01_LLM_Engineering/03_Agents_Workflows/conversation_history_and_persistence.md)
* 工具如何查：[mcp_protocol_and_tool_design](../../01_LLM_Engineering/03_Agents_Workflows/mcp_protocol_and_tool_design.md)
