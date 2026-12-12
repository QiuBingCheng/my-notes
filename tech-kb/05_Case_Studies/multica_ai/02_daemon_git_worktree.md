---
title: Multica Daemon：Git Worktree 之上的工程化封裝
tags: [case-study, multica, git-worktree, daemon, agent]
status: draft
updated: 2026-12-12
---

# Multica Daemon：Git Worktree 之上的工程化封裝

通用原理見 [agent_runtime_isolation](../../01_LLM_Engineering/03_Agents_Workflows/agent_runtime_isolation.md)，實測數據見 [worktree_vs_clone_experiment](../../01_LLM_Engineering/03_Agents_Workflows/worktree_vs_clone_experiment.md)。本篇只回答一個問題：**原生 `Bare Repo + Git Worktree` 已經能隔離了，Multica 又多做了什麼？**

> 一句話：原生 Worktree 解決「檔案隔離」；Multica 補上的是 **防污染、生命週期自動化、CLI 暖機適配、協作狀態同步** 四件事。

---

## 1. 目錄結構

```text
~/.multica/daemon/
├── repos/                          # 【共用層】Bare Repository 快取區
│   └── org_repo_hash.git/          # 純 Git 資料庫（無實體程式碼檔案）
│       ├── objects/                # 所有 Commit / Tree / Blob（全系統僅存一份）
│       ├── refs/                   # 遠端與本地分支指標
│       └── info/exclude            # 全局忽略規則（防呆關鍵）
│
└── worktrees/                      # 【隔離層】各 Agent 獨立沙盒
    ├── issue-101/                  # Agent 1 專屬 (Branch: multica/issue-101)
    │   ├── .git                    # 純文字「檔案」，指向 repos/org_repo_hash.git
    │   ├── src/
    │   └── CLAUDE.md               # 動態注入的上下文（被 exclude 隱藏）
    └── issue-102/                  # Agent 2 專屬，獨立的 HEAD 與 Index
        ├── .git
        └── src/
```

## 2. 原生做法 vs. Multica 封裝

| 維度 | 原生 Bare Repo + Worktree | Multica 的工程化封裝 |
| :--- | :--- | :--- |
| **1. 上下文注入防污染** | 在 Worktree 塞入任務說明或 `CLAUDE.md`，`git status` 會顯示為 Untracked，Agent 執行 `git add .` 容易誤把提示詞 commit 進 PR | **多層防污染**（見第 4 節）：寫入 exclude、以 `core.excludesFile` 環境變數隱藏、提交前清掃 sidecar，防止污染歷史與 PR。**原始資料說「寫進 Bare Repo」與原始碼不符** |
| **2. 生命週期與垃圾回收** | 手動 `git fetch`、`git worktree add -b ...`；結束後自己清理目錄與殘留的 prune 紀錄，忘記就越積越多 | **Issue 驅動全自動生命週期**：看板指派 Issue 時自動 fetch、開分支、建 Worktree；PR 合併或任務取消時自動回收目錄與分支，並避免併發建置的目錄競爭（Race Condition） |
| **3. 環境與工具適配** | 每個新 Worktree 都是冷啟動，CLI 要重新讀專案、初始化工具，且各 CLI 參數格式不同 | **Warm Session Pool + 多 CLI 抽象層**：預先維持暖機工作階段，統一轉接多種 CLI（Claude Code、Codex 等）的輸入輸出串流，並把即時進度推回看板 |
| **4. 跨協作狀態同步** | 純本地隔離，人類不知道各 Worktree 跑到哪、是否卡住，也無法中途介入 | **Control Plane 狀態機整合**：把每個 Worktree 的狀態（Running / Blocked / Review）與 WebSocket 日誌即時映射到團隊看板，支援人類中途插話修正，或指派 Reviewer Agent 接手審查 |

## 3. 各項對應的既有筆記
* **維度 3**：Warm Pool 的指紋與借出／淘汰機制 → [agent_runtime_isolation](../../01_LLM_Engineering/03_Agents_Workflows/agent_runtime_isolation.md)
* **維度 4**：Daemon 與 Control Plane 的 WebSocket 長連線 → [go_concurrency_goroutines](../../02_Infra_Architecture/05_Languages_Runtimes/go_concurrency_goroutines.md)、[01_control_plane_and_ws](01_control_plane_and_ws.md)
* **維度 2**：任務領取背後的 Postgres Queue → [postgres_sqlc_codegen](../../02_Infra_Architecture/02_Databases_Storage/postgres_sqlc_codegen.md)

## 4. 對照原始碼的發現（multica-ai/multica @ d6acf71）

### ① 防污染不是「寫進 Bare Repo 的 info/exclude」
原始碼有三種機制，行為各不相同：

| 機制 | 位置 | 寫入的地方 | 實際效果 |
| :--- | :--- | :--- | :--- |
| `excludeFromGitContext` | `repocache/cache.go` | `git rev-parse --git-dir` 的 `info/exclude` | 寫到 **該 worktree 自己的** git dir，不是 Bare Repo |
| `ExcludeRuntimeFilesFromGit` | `execenv/runtime_config_rules.go` | 環境變數 `GIT_CONFIG_*` 設 `core.excludesFile` | 只對 Agent 執行的 git 生效，不動任何 repo 設定 |
| 提交前清掃 | `execenv/local_worktree.go` | 不寫 exclude | 直接刪除 sidecar 檔案後才 commit |

被排除的清單（`agentGitExcludePatterns`）：`CLAUDE.md`、`AGENTS.md`、`.claude`、`.opencode`、`.codebuddy` 等。

### ② Git 的 `info/exclude` 到底讀哪一份（實測）
`rev-parse --git-dir` 在 linked worktree 回傳 `b.git/worktrees/wt1`，`--git-common-dir` 回傳 `b.git`。

| 步驟 | `git status` |
| :--- | :--- |
| 沒有任何 exclude | `?? CLAUDE.md` |
| 寫入 `--git-dir` 下的 `info/exclude` | 仍是 `?? CLAUDE.md`（**無效**） |
| 寫入共用 `b.git/info/exclude` | wt1、wt2 都乾淨（**共用生效**） |

* Git 只讀 **共用目錄** 的 `info/exclude`，所有 worktree 一起套用，不存在「Worktree 專屬 exclude」。
* Multica 自己在 `local_worktree.go` 的註解也明寫：linked worktree 從 COMMON git dir 讀 `info/exclude`，所以刻意不寫。
* `excludeFromGitContext` 對一般 linked worktree 看起來沒有實際效果。它的測試只檢查檔案內容含該 pattern，沒有檢查 `git status`。它只在「isolated checkout」（自有 git metadata）時才可能有效，這點我沒有進一步驗證。

### ③ 其餘維度
* **維度 2（生命週期）：** 屬實。有 `worktree remove --force`、`worktree prune`，並用 `gitroot_lock.go` 對同一 repo 的 `worktree add/remove/prune` 做鎖，避免併發競爭。
* **維度 3（CLI 數量）：** 我只對照了 `agents_probe_*` 等測試檔名，沒有數過支援的 CLI，「31 種」仍未驗證。

## 5. 任務啟動到回收的完整流程（原始碼 48a217c）

```mermaid
flowchart TD
    Claim["pollLoop → runBatchPoller → claimTasksWSFirst
(WebSocket 優先，HTTP 退回)"] --> Handle["handleTask → runTask"]
    Sync["repoCache.Sync (workspace 層級，更早發生)
git clone --bare / fetch"] -.->|"提供 Bare 快取"| Checkout
    Handle --> Prep["execenv.Prepare
取得 env root 獨占鎖 → 建 workdir/output/logs
寫入 CLAUDE.md、skills，記錄 manifest"]
    Prep --> Start["client.StartTask → 注入 runtime brief
設 core.excludesFile → 選 Warm Pool"]
    Start --> Run["executeAndDrain 執行 Agent
串流輸出回報看板"]
    Run -->|"Agent 執行 multica repo checkout"| Checkout["POST 127.0.0.1/repo/checkout"]
    Checkout --> Fetch["git fetch (失敗僅警告)"] --> Base["解析基準分支"] --> WT["git worktree add -b agent/{name}/{task-id}"]
    WT --> Excl["套用 exclude + 隔離 Git 身分"] --> Run
    Run --> Done["任務結束 (成功或失敗)"]
    Done --> Clean["CleanupRuntimeConfig + CleanupSidecars"] --> Fin["LocalWorktree.Finalize 提交成果"]
    Fin --> GC["gcLoop 回收：worktree remove --force + prune"]
```

### 分步敘述

| 階段 | 做了什麼 | 對應原始碼 |
| :--- | :--- | :--- |
| **0. 預先同步（更早）** | 以 workspace 為單位維護 Bare 快取：首次 `git clone --bare`（可用 `--filter` 做 partial clone），之後只 fetch。與單一任務無關 | `repocache/cache.go` 的 `Sync` |
| **1. 領取任務** | `pollLoop` 啟動 `runBatchPoller`，由它先佔槽位再呼叫 `claimTasksWSFirst`，優先走 WebSocket，失敗退回 HTTP；領到後每個任務另開 goroutine 進入 `handleTask` → `runTask` | `daemon.go` |
| **2. 準備環境** | 先取得 env root 的獨占鎖，避免同鍵兄弟任務互相清空；建立 `workdir/`、`output/`、`logs/` 與權限 0700 的設定目錄；寫入 `CLAUDE.md`、`AGENTS.md`、skills，並用 manifest 記錄寫了什麼，供之後精準清除。同一 issue 若有可重用的環境，改走 `reuseExecutionEnvironment` | `execenv/execenv.go` 的 `Prepare` |
| **3. 啟動前設定** | 呼叫 `StartTask` 回報開始；注入 runtime brief；用 `GIT_CONFIG_*` 設定 `core.excludesFile`；選擇 Warm Pool、解析 backend | `daemon.go` 的 `runTask` |
| **4. 執行 Agent** | `executeAndDrain` 啟動 Agent 並把串流輸出回報看板 | `daemon.go` |
| **5. 建立 Worktree（Agent 觸發）** | Agent 執行 `multica repo checkout`，CLI 打 `127.0.0.1/repo/checkout`。daemon 依序：fetch（失敗只警告，沿用舊快取）→ 解析基準分支 → 決定分支名 `agent/{agent名}/{task-id}` → `git worktree add -b`（撞名則加時間戳重試一次，失敗回滾並刪除剛建的分支）→ 套用 exclude 與隔離 Git 身分 | `repocache/cache.go` 的 `CreateWorktreeContext` |
| **6. 收尾** | 以 defer 反向順序執行：先清掉 runtime 設定與 sidecar，再 `Finalize` 提交成果，確保提交的是乾淨的樹 | `daemon.go`、`execenv/local_worktree.go` |
| **7. 回收** | `gcLoop` 依規則回收目錄，執行 `worktree remove --force` 與 `prune` | `daemon.go` 的 `gcLoop`、`repocache/cache.go` |

### 設計重點
* **分層時機**：昂貴的 clone 放在任務之外（階段 0），任務內只剩 fetch 和 `worktree add`，所以啟動快。
* **Worktree 由 Agent 要求才建**：不需要 repo 的任務（例如純討論）不會白建 worktree。
* **先清掃再提交**：清除順序刻意排在 `Finalize` 之前，避免把 `CLAUDE.md` 等注入檔提交進成果分支。
* **失敗可回滾**：建立 worktree 失敗、環境準備中途失敗，都會回滾已建立的分支與目錄，不留殘骸。
* **併發保護**：env root 獨占鎖保護任務目錄，`gitroot_lock.go` 保護同一 repo 的 `worktree add/remove/prune`。

### 與「指派即自動建 Worktree」說法的差異
* Bare Repo 的 clone 在更早的 `Sync` 完成，不是領取任務當下。
* Worktree 是 Agent 呼叫 `multica repo checkout` 後才建；fetch 也在這個請求裡。
* 另有 LocalWorktree 模式：worktree 取自使用者本機的 repo，而非 Bare 快取。
* 分支撞名時加時間戳重試一次；失敗會回滾並刪除剛建立的分支。
* 尚未確認：Agent 提示詞是否保證每個任務都會呼叫 checkout，以及 `gcLoop` 的完整觸發條件。

## 6. 待辦
- [ ] 確認 isolated checkout 模式下 `excludeFromGitContext` 是否真的生效
- [ ] 數出支援的 CLI 數量
- [ ] 確認 Agent 提示詞如何觸發 `multica repo checkout`
- [ ] 讀完 `gc.go` 的回收條件

---

## 相關筆記
* 上層案例：[00_architecture_overview](00_architecture_overview.md)
