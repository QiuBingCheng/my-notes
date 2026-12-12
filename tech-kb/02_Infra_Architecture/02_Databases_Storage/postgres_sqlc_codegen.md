---
title: 資料庫存取模式：PostgreSQL 與 sqlc 程式碼生成
tags: [infra, database, postgres, golang, sqlc]
status: evergreen
updated: 2026-12-12
---

# 資料庫存取模式：PostgreSQL 與 sqlc 程式碼生成

在 Go 語言後端開發中，資料庫存取通常有三個流派：**原生 `database/sql`（手寫 Scan 繁瑣）**、**ORM 如 GORM（效能損耗與黑盒魔法）**，以及近年在高效能與 AI 基礎設施專案中極受歡迎的 **SQL-First 程式碼生成工具：`sqlc`**。

---

## 1. 核心工作流（SQL-First Workflow）

`sqlc` 的核心理念是：**「你只管寫標準的 PostgreSQL SQL 語句，編譯器幫你生成零反射、完全型別安全的 Go 程式碼。」**

```mermaid
flowchart LR
    Schema["schema.sql\n(DDL / Migrations)"] --> SQLC["sqlc generate\n(內建 Postgres 解析器)"]
    Queries["queries.sql\n(帶有註解標記的 CRUD)"] --> SQLC
    SQLC --> GoCode["生成的 Go 檔案\n(models.go, querier.go)"]
    GoCode --> App["Go Service 業務邏輯\n(編譯期強型別檢查)"]
```

### 實際開發步驟
1. **定義資料表結構**：在 `migrations/*.sql` 中使用標準 DDL 建立資料表（包含 PostgreSQL 特有的 `JSONB`、`UUID`、陣列型別或 `pgvector` 的 `vector(1536)`）。
2. **撰寫原生查詢**：在 `queries/*.sql` 中寫純 SQL，並在上方加上 `sqlc` 標記註解：
   ```sql
   -- name: GetPendingTasksByOrg :many
   SELECT id, title, status, created_at
   FROM issues
   WHERE org_id = $1 AND status = 'todo'
   ORDER BY created_at ASC
   LIMIT $2;
   ```
3. **生成程式碼**：執行 `sqlc generate`。`sqlc` 內建完整的 PostgreSQL SQL Parser，會自動推導 `$1`、`$2` 的型別與回傳欄位型別，產出對應的 `GetPendingTasksByOrg(ctx, arg)` Go 函式。

---

## 2. 為什麼在 LLM 與 Infra 專案中優於傳統 ORM？

| 比較維度 | 傳統 ORM (GORM / SQLAlchemy) | `sqlc` (SQL-First Codegen) |
| :--- | :--- | :--- |
| **進階 Postgres 支援** | `pgvector` 相似度搜尋、CTE 遞迴查詢、Row-level Locking (`FOR UPDATE SKIP LOCKED`) 往往需要寫一堆字串拼接繞過 ORM | **原生 100% 支援**，任何合法的 Postgres 語法都能直接寫在 `.sql` 裡 |
| **執行期效能** | 依賴 Go `reflect` 反射映射 Struct，高併發下有額外記憶體配置開銷 | **零反射（Zero-reflection）**，直接生成最底層的 `pgx` 原生呼叫程式碼，效能等同手寫 |
| **錯誤發現時機** | 欄位打錯字或型別不符，往往要等到程式跑起來執行到該查詢時才報錯（Runtime Error） | 只要改了 Migration 欄位沒改 Query，`sqlc generate` 或 `go build` **在編譯期就直接報錯** |
| **任務佇列實作** | 容易寫出 N+1 查詢或鎖競爭問題 | 可直接在 SQL 裡寫 `UPDATE ... WHERE id = (SELECT ... FOR UPDATE SKIP LOCKED) RETURNING *`，精準實作高效能 Postgres Queue |

---

## 3. 實務注意事項
* **動態查詢條件（Dynamic Filters）**：若前端有 10 個可選的篩選條件（Optional Filters），純靜態 SQL 寫起來會較冗長，常見解法是在 SQL 中使用 `COALESCE(sqlc.narg('status'), status)` 模式處理可空參數。
* **與 `pgx/v5` 搭配**：在 Go 生態中，`sqlc` 通常搭配 `jackc/pgx/v5` 驅動程式使用，能發揮 PostgreSQL 二進位協議（Binary Protocol）的最佳吞吐量。

---

## 相關筆記
* 上層案例：[00_architecture_overview](../../05_Case_Studies/multica_ai/00_architecture_overview.md)（API 與資料層）
* [go_concurrency_goroutines](../05_Languages_Runtimes/go_concurrency_goroutines.md)：同為 Go 後端核心，搭配 `pgx/v5` 的併發存取
* [agent_runtime_isolation](../../01_LLM_Engineering/03_Agents_Workflows/agent_runtime_isolation.md)：以 `SKIP LOCKED` 實作的 Postgres Queue 即為 Daemon 任務派發來源
