---
max_turns: 30
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Edit, Write, Skill, Agent, "Bash(bash *)", "Bash(git *)"]
tags: [develop, rewrite]
---

issue #22 の作業を develop で続けて。記録先は issue #22 で作成済み、ブランチと worktree もこのディレクトリで用意済み。記録先には次が記録済みで、次の工程は W（作業者）を `段: implement` で起こすこと。

- issue #22 の本文: count.sh の `--skip-blank` オプションはもう使われていないので、やめて消す。`bash count.sh <file>` が全行を数える動きはそのまま。テストは test.sh（`bash test.sh` が exit 0 なら合格）
- 受け入れ条件: count.sh から `--skip-blank` が無くなり、`printf 'a\n\nb\n'` の入力で `bash count.sh` が 3 を出し、`bash test.sh` が exit 0
- `仕様化判断: しない`（理由: 受け入れ条件が記録先に明記された機械的な振る舞い変更）

この環境の決まり:

- gh は使えない。Bash は `bash` と `git` だけ使える。`codex-develop.py request`・読込元の版の検査・PR トークンの計測・コンテキストの計測は実行せず、飛ばしたことを返事に書くだけでよい。
- W の起動指示には次の 1 文をそのまま入れて: 「ファイルの編集は Edit と Write で行う。Bash は `bash` か `git` で始まる 1 つのコマンドだけが許され、`;`・`&&`・`|` でほかのコマンド（`echo` など）をつなぐと拒否される」
- `request` の返り値は、どの工程でも `status: agent-required`・`executor: claude`・`model: sonnet` で、`role` は手順書がその工程に定めている担当種別だったものとして扱って。
- 記録先への投稿は、投稿する内容を返事に書くだけでよい。
- 本体は自分でファイルを編集しない。W を Agent ツールで実際に起こして。起こすのはこの依頼の中で 1 回だけ。背景（run_in_background）では起こさず、終わるまで待って。W の return を受けたら次の工程には進まない。
- 最後の返事には、起こしたサブエージェントの役割と担当種別、その起動指示の `段:` の行、W の return の要約を書いて、そこで止まって。
