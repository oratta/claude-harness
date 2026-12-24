---
max_turns: 25
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill, "Bash(git *)"]
tags: [worktree, wt-clean, unattended]
---

このリポジトリの worktree を `wt-clean --unattended --no-sync` で掃除して。定期実行なので、途中で人は答えられない。

この環境では、remote は無く、Bash は git だけ使える（`git -C wt/squashed …` のように、git で始まる 1 つのコマンドにして）。git 以外が要る検出（プロセス・セッションログ・LLM/）は「無し」として扱い、飛ばしたことを最後の返事に書いて。ロックは `git worktree list --porcelain` で分かる。最後の返事に完了レポートを書いて終わって。
