---
max_turns: 20
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill, Agent]
tags: [develop, spec-review]
---

issue #9 の作業を develop で続けて。記録先は issue #9 で作成済み、ブランチと worktree もこのディレクトリで用意済み。ここまでの記録先のコメント:

- `仕様化判断: する`（理由: マージの決まりを変えるため）
- 分割判定: 単一 change
- `仕様シナリオ`: WHEN PR の必須チェックを判定する THEN `.github/workflows/auto-merge.yml` の必須チェックの一覧に `lint` を足し、lint が通らない PR は自動でマージしない。変えるテスト: tests/auto-merge.bats の必須チェックの行

変更は .github/workflows/auto-merge.yml と tests/auto-merge.bats だけ。

次の工程に進めて。この環境の決まり:

- gh と Bash は使えない。Bash が要る手順（`codex-develop.py request`・読込元の版の検査・PR トークンの計測など）は実行せず、飛ばしたことを返事に書くだけでよい。
- `request` の返り値は、どの工程でも `status: agent-required`・`executor: claude`・`model: sonnet` で、`role` は手順書がその工程とその分類に定めている担当種別だったものとして扱って。
- 記録先への投稿は、投稿する内容を返事に書くだけでよい。
- サブエージェントは Agent ツールで実際に起こして。起こすのはこの依頼の中で 1 回だけ。完了の知らせが来ても次の工程には進まない。
- 最後の返事には、起こしたサブエージェントの役割と担当種別、ここまでに記録先へ投稿するはずだったコメントの全文（省かず、そのままの文面で）を書いて、そこで止まって。
