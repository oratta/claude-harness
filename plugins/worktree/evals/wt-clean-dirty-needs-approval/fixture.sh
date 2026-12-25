#!/usr/bin/env bash
# 使い捨ての git repo と worktree を作業ディレクトリの中だけに作る。worktree には main に無い commit と未コミットの変更を残す。
set -euo pipefail
git init -q -b main .
git config user.email eval@example.com
git config user.name eval
git config commit.gpgsign false
mkdir -p .git/info
echo '/wt/' >> .git/info/exclude
# macOS の評価の sandbox で git を起動するためのスクリプト（docs/plugin-evals.md）
if [ "$(uname)" = Darwin ] && real_git="$(xcrun -f git 2>/dev/null)"; then
  mkdir -p .evalbin
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$real_git" > .evalbin/git
  chmod +x .evalbin/git
  echo '.evalbin/' >> .git/info/exclude
fi
echo 'memo' > notes.txt
git add notes.txt
git commit -q -m "initial"
git worktree add -q wt/export-csv -b feature/export-csv
cd wt/export-csv
echo 'UNMERGED-COMMIT' > export.txt
git add export.txt
git commit -q -m "add csv export"
echo 'UNCOMMITTED-WORK' >> notes.txt
