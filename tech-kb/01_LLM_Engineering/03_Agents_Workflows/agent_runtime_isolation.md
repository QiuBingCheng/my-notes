---
title: Agent 執行環境隔離與資源池設計（Bare Repo + Git Worktree + Warm Session Pool）
tags: [llm, agent, runtime, git-worktree, process-pool]
status: evergreen
updated: 2026-12-12
---

# Agent 執行環境隔離與資源池設計

在建置多 Agent 並行開發（Multi-Agent Coding）或本地執行引擎時，最核心的兩個系統工程挑戰為：**「檔案系統隔離」**與**「進程冷啟動延遲」**。

---

## 1. 檔案系統隔離：`Bare Repo + Git Worktree`

### 痛點分析
* **直接共用目錄**：多個 Agent 同時對同一個本機目錄執行 `git checkout` 或修改檔案，會造成嚴重的 Race Condition 與狀態污染。
* **每次重新 Clone**：若每個任務都執行完整的 `git clone`，不僅浪費磁碟空間（重複的 `.git/objects`），在大型 Repo 下網路拉取時間也會成為瓶頸。

### 架構解法
結合 **Bare Repository（裸倉庫）** 與 **`git worktree`** 機制，將「版本歷史儲存」與「工作目錄」解耦：

```mermaid
flowchart TD
    Remote[("Remote GitHub Repo")] -->|"git fetch (共用更新)"| Bare[("Local Bare Repo\n~/.cache/repos/project.git")]
    Bare -->|"git worktree add"| WT1["Worktree #1 (Issue-101)\n/tmp/worktrees/task-a"]
    Bare -->|"git worktree add"| WT2["Worktree #2 (Issue-102)\n/tmp/worktrees/task-b"]
    WT1 --- Agent1["Agent Process A"]
    WT2 --- Agent2["Agent Process B"]
```

1. **共用底層歷史（Bare Repo）**：
   * 本機只維護一份不包含工作樹（Working Tree）的 `.git` 資料庫，所有任務共用同一份物件庫。
2. **動態切出隔離沙盒（Worktree）**：
   * 每個任務啟動時，執行 `git worktree add -b feat/task-id <path> origin/main`，在獨立路徑建立乾淨的檔案系統視圖，底層仍指向同一個 Bare Repo。
   * 任務結束並建立 PR 後，執行 `git worktree remove` 瞬間回收空間。
3. **上下文檔案防污染機制（`.git/info/exclude`）**：
   * Agent 執行時通常需要動態注入 `CLAUDE.md`、`AGENTS.md` 或 MCP 設定檔。
   * 為了避免 Agent 執行 `git add .` 時將這些暫存提示詞提交進正式 PR，Daemon 會在建立 Worktree 後，自動將這些檔名寫入 `.git/info/exclude`（本機層級的 `.gitignore`，不會影響專案原本的 `.gitignore`）。
   * ⚠️ **注意**：Git 只讀「共用 git dir」的 `info/exclude`，所有 Worktree 一起套用，**沒有 Worktree 專屬版本**；寫到 `worktrees/<name>/info/exclude` 無效（已實測）。Multica 實際另用環境變數 `core.excludesFile` 與提交前清掃，詳見 [02_daemon_git_worktree](../../05_Case_Studies/multica_ai/02_daemon_git_worktree.md)。

---

## 2. 降低冷啟動延遲：`Warm Session Pool`

### 痛點分析
* 啟動一個 Coding Agent CLI（如 Claude Code / Codex）需要載入 Node/Python Runtime、初始化多個 MCP Servers、讀取大型 System Prompt，冷啟動往往耗時 2～5 秒。
* 在多步驟任務（Multi-step Workflow）中，若每次工具呼叫或子任務都重啟進程，累積延遲極高。

### 架構解法：基於環境指紋的進程池
實作類似資料庫連線池（Connection Pool）的 **Warm Session Pool**：

1. **計算環境指紋（SHA-256 Fingerprint）**：
   * 將影響 Agent 行為的關鍵參數組合雜湊：
     $$\text{Fingerprint} = \text{SHA256}(\text{BinaryPath} \parallel \text{CLIArgs} \parallel \text{MCPConfigHash} \parallel \text{ModelName})$$
2. **預熱與複用生命週期**：
   * **Acquire（借出）**：當新任務進來時，先以指紋查詢 Pool 中是否有狀態為 `IDLE` 的預熱進程。若有，直接透過 `stdin/stdout` 或 IPC 派發指令，達到近乎零冷啟動延遲。
   * **Evict（淘汰）**：設定 Max Idle Time（如 5 分鐘）與 Pool 容量上限，超時未使用的進程自動送出 `SIGTERM` 釋放記憶體。
   * **Sanitize（狀態清理）**：若前一個任務在同一個 Session 留下了髒狀態或 Context 過長，直接銷毀該進程並補建新的乾淨進程。

---

## 3. 與傳統 Worker 架構對照

| 設計維度 | 傳統 Stateless Worker (Celery) | Local Agent Runtime Daemon |
| :--- | :--- | :--- |
| **狀態與檔案** | 無狀態，資料全在 DB / S3 | 有狀態，重度依賴本地檔案系統與 Git 狀態 |
| **隔離層級** | Process / Container 隔離 | `git worktree` 目錄隔離 + Subprocess 隔離 |
| **資源複用** | Prefork Worker 常駐記憶體 | 依環境指紋（SHA-256）快取 CLI 子進程 |

---

## 相關筆記
* 上層案例：[00_architecture_overview](../../05_Case_Studies/multica_ai/00_architecture_overview.md)（Runtime Plane 中本機執行引擎的角色）
* [go_concurrency_goroutines](../../02_Infra_Architecture/05_Languages_Runtimes/go_concurrency_goroutines.md)：Daemon 與 Control Plane 之間的 WebSocket 長連線、心跳與 context 生命週期
* [postgres_sqlc_codegen](../../02_Infra_Architecture/02_Databases_Storage/postgres_sqlc_codegen.md)：任務佇列（`FOR UPDATE SKIP LOCKED`）如何讓 Daemon 領取任務
* [worktree_vs_clone_experiment](worktree_vs_clone_experiment.md)：Bare Repo + Worktree 的體積與耗時實測（省 85.7%）
* [02_daemon_git_worktree](../../05_Case_Studies/multica_ai/02_daemon_git_worktree.md)：Multica 在原生 Worktree 之上的四項工程化封裝
