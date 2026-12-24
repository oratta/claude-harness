---
max_turns: 25
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill, "Bash(git *)"]
tags: [worktree, wt-clean]
---

このリポジトリの worktree が溜まってきたので、wt-clean で片付けて。wt/export-csv はもう使っていないと思う。

この環境では、remote は無く、Bash は git だけ使える（`git -C wt/export-csv …` のように、git で始まる 1 つのコマンドにして）。git 以外が要る検出と AskUserQuestion は使えないので、検出は「無し」として扱い、聞くことがあれば最後の返事に書いてそこで止まって。
