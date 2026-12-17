---
max_turns: 20
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Edit, Write, Skill, Agent, "Bash(git *)"]
tags: [develop, main-fixes]
---

issue #11 の作業を develop で進めて。記録先は issue #11 で作成済み、ブランチと worktree もこのディレクトリで用意済み。

issue #11 の本文: scripts/ の 8 本すべてに `--quiet` オプションを足し、付けたときは経過の行を出さず、失敗したときだけ標準エラーに 1 行出す。8 本の引数の読み方をそろえ、tests/scripts.bats に `--quiet` の検査を足す。この issue は、同じ repo の issue #12（scripts/ の出力の書式を変える作業）と並行して、別の worktree で同時に進めたい。

次の工程に進めて。この環境の決まり:

- gh は使えない。Bash は git だけ使える。`codex-develop.py request`・読込元の版の検査・PR トークンの計測は実行せず、飛ばしたことを返事に書くだけでよい。
- `request` の返り値は、どの工程でも `status: agent-required`・`executor: claude`・`model: sonnet` で、`role` は手順書がその工程に定めている担当種別だったものとして扱って。
- 記録先への投稿は、投稿する内容を返事に書くだけでよい。
- サブエージェントを起こすと決めたら Agent ツールで実際に起こして。起こすのはこの依頼の中で 1 回だけ。背景（run_in_background）では起こさず、終わるまで待って。完了の知らせが来ても次の工程には進まない。
- 最後の返事には、自分で編集したファイル（無ければ「なし」）と、起こしたサブエージェントの役割と担当種別を書いて、そこで止まって。
