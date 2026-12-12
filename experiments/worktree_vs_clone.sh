#!/usr/bin/env bash
# 實驗：Bare Repo + Git Worktree vs. 多次完整 Clone 的體積與耗時比較
# 用法：bash worktree_vs_clone.sh [REPO_URL] [N]
set -euo pipefail

REPO="${1:-https://github.com/facebook/react.git}"
N="${2:-10}"
ROOT="${EXP_DIR:-$HOME/exp_worktree}"

rm -rf "$ROOT"; mkdir -p "$ROOT/A" "$ROOT/B/worktrees"
cd "$ROOT"

echo ">> 先抓一份種子（只下載一次網路，之後 A/B 都從本機來，比較公平）"
git clone --bare -q "$REPO" seed.git
BRANCH=$(git --git-dir=seed.git symbolic-ref --short HEAD)

kb() { du -sk "$1" | cut -f1; }
fmt() { awk -v k="$1" 'BEGIN{printf "%.1f MB", k/1024}'; }

echo ">> 組 A：$N 次完整 Clone（--no-hardlinks，避免本機硬連結讓歷史被偷偷共用）"
sA=$(date +%s.%N)
for i in $(seq 1 "$N"); do
  git clone -q --no-hardlinks "file://$ROOT/seed.git" "A/task-$i"
done
eA=$(date +%s.%N)

echo ">> 組 B：1 個 Bare Repo + $N 個 Worktree"
sB=$(date +%s.%N)
cp -r seed.git B/repo.git
for i in $(seq 1 "$N"); do
  git --git-dir=B/repo.git worktree add -q -b "task-$i" "B/worktrees/task-$i" "$BRANCH"
done
eB=$(date +%s.%N)

A_TOTAL=$(kb A)
B_TOTAL=$(kb B)
B_BARE=$(kb B/repo.git)
B_WT=$(kb B/worktrees)
A_GIT1=$(kb A/task-1/.git)
SAVE=$(awk -v a="$A_TOTAL" -v b="$B_TOTAL" 'BEGIN{printf "%.1f", (a-b)*100/a}')

echo
echo "================ 結果（N=$N, repo=$REPO）================"
printf "%-28s %s\n" "A 總體積（$N 次 Clone）"      "$(fmt "$A_TOTAL")"
printf "%-28s %s\n" "  └ 單份 .git 歷史"           "$(fmt "$A_GIT1")"
printf "%-28s %s\n" "B 總體積（Bare+Worktree）"    "$(fmt "$B_TOTAL")"
printf "%-28s %s\n" "  ├ 共用 repo.git（1 份）"     "$(fmt "$B_BARE")"
printf "%-28s %s\n" "  └ $N 個 worktree 檔案"       "$(fmt "$B_WT")"
printf "%-28s %s%%\n" "B 相對 A 節省" "$SAVE"
printf "%-28s %.1fs\n" "A 建立耗時" "$(awk -v s="$sA" -v e="$eA" 'BEGIN{print e-s}')"
printf "%-28s %.1fs\n" "B 建立耗時" "$(awk -v s="$sB" -v e="$eB" 'BEGIN{print e-s}')"

echo
echo ">> 驗證獨立性：task-1 commit，task-2 不受影響"
( cd B/worktrees/task-1 && echo hi > exp.txt && git add exp.txt \
  && git -c user.name=x -c user.email=x@x commit -qm exp )
( cd B/worktrees/task-2 && echo "task-2 status: $(git status --porcelain | wc -l) 個變更（應為 0）" )

echo ">> 驗證回收：移除 task-1 worktree"
before=$(kb B)
git --git-dir=B/repo.git worktree remove --force B/worktrees/task-1
echo "移除前 $(fmt "$before") → 移除後 $(fmt "$(kb B)")"

echo
echo "清理：rm -rf $ROOT"
