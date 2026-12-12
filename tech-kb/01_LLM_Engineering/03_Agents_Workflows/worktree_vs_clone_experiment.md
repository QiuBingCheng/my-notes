---
title: 實驗：Bare Repo + Git Worktree vs. 多次 Clone 的體積與耗時
tags: [experiment, git-worktree, bare-repo, agent, benchmark]
status: evergreen
updated: 2026-12-12
---

# 實驗：Bare Repo + Git Worktree vs. 多次 Clone 的體積與耗時

驗證 [agent_runtime_isolation](agent_runtime_isolation.md) 中「Bare Repo + Worktree 能大幅減少多 Agent 並行時的磁碟與建立成本」這個主張是否成立。

**結論**：10 個沙盒下，總體積減少 **85.7%**，建立耗時從 500 秒降到 42 秒（約 12 倍）。省下的是重複的 `.git` 歷史，工作檔案仍是每個沙盒各一份。

---

## 1. 實驗設計

* **測試 repo**：`facebook/react`（歷史長，`.git` 約 1.16 GB）
* **沙盒數量**：N = 10
* **對照組 A（傳統做法）**：10 次完整 `git clone`
* **實驗組 B**：1 個 Bare Repo + 10 個 `git worktree`
* **公平性處理**：
  * 先抓一份種子 bare repo，A、B 都從本機建立，排除網路波動。
  * A 組使用 `--no-hardlinks`。本機 clone 預設會用硬連結共用 objects，不加的話 A 的體積會被低估。

## 2. 流程

```bash
# 種子（只下載一次）
git clone --bare <REPO> seed.git

# A：10 次完整 Clone
for i in $(seq 1 10); do git clone --no-hardlinks file://$PWD/seed.git A/task-$i; done

# B：1 Bare + 10 Worktree
cp -r seed.git B/repo.git
for i in $(seq 1 10); do
  git --git-dir=B/repo.git worktree add -b task-$i B/worktrees/task-$i <BRANCH>
done

# 量測
du -sk A B B/repo.git B/worktrees A/task-1/.git
```

完整腳本（含計時、獨立性與回收驗證、結果表）：[worktree_vs_clone.sh](../../../experiments/worktree_vs_clone.sh)

```bash
bash experiments/worktree_vs_clone.sh [REPO_URL] [N]
```

## 3. 結果（react, N=10）

| | A（10 次 Clone） | B（Bare + Worktree） |
|---|---|---|
| 總體積 | 12,176 MB | 1,742 MB |
| 歷史（`.git`） | 約 1,160 MB × 10 | 1,171 MB × 1 |
| 工作檔案 | 約 570 MB × 10 | 571 MB（10 個 worktree 合計） |
| 建立耗時 | 500 秒 | 42 秒 |
| 節省 | - | **85.7%** |

* **獨立性**：在 `task-1` commit 後，`task-2` 的 `git status` 為 0 個變更，互不影響。
* **回收**：`git worktree remove --force` 後體積由 1,744 MB 降到 1,686 MB，約釋放 58 MB，與單一沙盒大小相符。

## 4. 解讀

* **成本模型**：
  * A ≈ N × (歷史 + 工作檔案)，每多一個沙盒約增加 1.2 GB。
  * B ≈ 歷史 + N × 工作檔案，每多一個沙盒約增加 57 MB。
* **省下的是歷史，不是工作檔案**。歷史越大、沙盒越多，效益越明顯；歷史很短的小 repo，差距會小很多。
* **耗時差異**：B 只需 checkout 工作檔案，不用複製物件庫，所以建立速度快一個數量級。

## 5. 注意事項
* 同一個分支不能同時被兩個 worktree checkout，每個任務需要獨立分支（如 `multica/issue-101`）。
* Windows 上可能出現 `LF will be replaced by CRLF` 警告，僅是換行轉換，不影響結果。
* 實驗資料約 14 GB，跑完後請清理：`rm -rf ~/exp_worktree`。

---

## 相關筆記
* [agent_runtime_isolation](agent_runtime_isolation.md)：本實驗所驗證的架構設計
* 上層案例：[00_architecture_overview](../../05_Case_Studies/multica_ai/00_architecture_overview.md)
* [02_daemon_git_worktree](../../05_Case_Studies/multica_ai/02_daemon_git_worktree.md)：Multica 在原生 Worktree 之上的封裝
