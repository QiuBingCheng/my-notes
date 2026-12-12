---
title: Multica-AI 架構總覽與全端拆解
tags: [case-study, agent-platform, go, postgres, monorepo]
status: evergreen
updated: 2026-12-12
---

# Multica-AI 架構總覽

Multica 是一個開源的 **Managed Agents Platform（託管式智能體平台）**，核心定位是將 Claude Code、Codex、OpenClaw 等本機 CLI 編碼工具，轉化為可協作、可追蹤任務進度的非同步團隊成員。

## 1. 系統三層架構（Control / Runtime / UI Plane）

整個系統由三個獨立解耦的平面組成，透過雙向 WebSocket 維持即時狀態同步：

```mermaid
flowchart LR
    subgraph UI["UI Plane (Next.js / Electron)"]
        Web["Web / Desktop App"]
    end

    subgraph CP["Control Plane (Go + Postgres)"]
        API["Chi HTTP Server"]
        WS_Hub["WebSocket Hub (Goroutines)"]
        DB[("PostgreSQL 17 + pgvector")]
    end

    subgraph RP["Runtime Plane (Local Machine)"]
        Daemon["Multica Go CLI Daemon"]
        Pool["Warm Session Pool"]
        WT["Git Worktree 隔離區"]
        CLI["Claude Code / Codex CLI"]
    end

    Web <-->|"WebSocket (即時任務進度)"| WS_Hub
    API <-->|"sqlc 強型別查詢"| DB
    WS_Hub <-->|"WebSocket (任務派發/Heartbeat)"| Daemon
    Daemon --> Pool
    Pool --> WT
    WT --> CLI
```

---

## 2. 核心模組與原始碼導覽

| 系統平面 | 原始碼路徑 | 核心職責 | 對應原子技術筆記 |
| :--- | :--- | :--- | :--- |
| **前端與桌面端** | `apps/web/`, `apps/desktop/`, `packages/` | 任務看板、即時終端日誌串流、跨平台共用 UI 元件 | [monorepo_pnpm_turborepo](../../02_Infra_Architecture/04_Containers_CICD/monorepo_pnpm_turborepo.md) |
| **API 與資料層** | `server/cmd/server/`, `server/pkg/db/` | REST API 路由、組織權限隔離、Task 狀態機管理 | [postgres_sqlc_codegen](../../02_Infra_Architecture/02_Databases_Storage/postgres_sqlc_codegen.md) |
| **即時通訊中樞** | `server/internal/realtime/`, `daemonws/` | 維護前端與本機 Daemon 的長連線、斷線重連與事件廣播 | [go_concurrency_goroutines](../../02_Infra_Architecture/05_Languages_Runtimes/go_concurrency_goroutines.md) |
| **本機執行引擎** | `server/internal/daemon/` | 任務領取、Git 倉庫快取隔離、CLI 進程生命週期管理 | [agent_runtime_isolation](../../01_LLM_Engineering/03_Agents_Workflows/agent_runtime_isolation.md) |

---

## 3. 最值得借鏡的三個工程設計（High ROI）

### ① 本地執行環境隔離：`Bare Repo + Git Worktree`
* **痛點**：多個 Coding Agent 同時在本地修改同一個專案時，直接操作同一個目錄會導致 `git checkout` 衝突與檔案覆蓋。
* **Multica 解法**（詳見 `server/internal/daemon/repocache/`）：
  * 在本機維護一份共用的 **Bare Repository**（純 Git 歷史庫，無工作目錄）作為快取基底，節省每次 `git clone` 的網路與磁碟開銷。
  * 每接到一個新 Issue，動態執行 `git worktree add` 切出獨立的沙盒目錄供該 Agent 專屬操作，任務結束後回收。
  * **細節防呆**：自動在 `.git/info/exclude` 寫入規則，排除 `CLAUDE.md`、`AGENTS.md` 等動態注入的上下文檔案，防止 Agent 誤將系統提示詞提交進 PR。

### ② 降低冷啟動延遲：`Warm Session Pool`
* **痛點**：每次執行子任務都重新啟動 CLI 工具並載入 MCP Server 與系統提示詞，會產生數秒的啟動延遲。
* **Multica 解法**：
  * 實作進程池快取機制，將「執行指令 + 啟動參數 + MCP 設定 + 模型名稱」雜湊成 **SHA-256 指紋**。
  * 相同指紋的閒置進程會保留在 Pool 中待命（Warm），新任務進來時直接複用，大幅縮短首次 Token 回應時間（TTFT）。

### ③ 零 ORM 負擔的資料庫開發流：`PostgreSQL 17 + sqlc`
* **痛點**：Go 語言傳統 ORM（如 GORM）在複雜查詢與 `pgvector` 向量檢索時難以調校效能，且容易在執行期才暴露型別錯誤。
* **Multica 解法**（詳見 `server/pkg/db/`）：
  * 開發者直接撰寫純原生 `.sql` 查詢語句（包含 `pgvector` 語法）。
  * 透過編譯期工具 `sqlc` 自動分析 SQL Schema，生成**零反射、完全型別安全的 Go 程式碼**，兼顧原生 SQL 的掌控力與編譯期安全檢查。

---

## 4. 深入追蹤清單（Next Actions）
- [ ] 追蹤 `server/internal/daemonws/`，整理 Server 端如何透過 Go Channel 實作 WebSocket 訊息路由 $\rightarrow$ 寫入 [01_control_plane_and_ws](01_control_plane_and_ws.md)
- [ ] 追蹤 `server/internal/daemon/repocache/`，畫出從收到任務到建立 `git worktree` 的完整狀態轉換圖 $\rightarrow$ 寫入 [02_daemon_git_worktree](02_daemon_git_worktree.md)