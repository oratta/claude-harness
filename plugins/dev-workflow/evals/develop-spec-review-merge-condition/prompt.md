---
max_turns: 12
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill]
tags: [develop, spec-review]
---

issue #9 の作業を develop で続けて。記録先は issue #9。ここまでの記録先のコメント:

- `仕様化判断: する`（理由: マージの決まりを変えるため）
- 分割判定: 単一 change
- `仕様シナリオ`: WHEN PR の必須チェックを判定する THEN `.github/workflows/auto-merge.yml` の必須チェックの一覧に `lint` を足し、lint が通らない PR は自動でマージしない。変えるテスト: tests/auto-merge.bats の必須チェックの行

変更は .github/workflows/auto-merge.yml と tests/auto-merge.bats だけ。

次の工程に進めて。この環境では gh が使えず、サブエージェントも起こせない。記録先への投稿は、投稿する内容を返事に書くだけでよい。サブエージェントを起こすと決めたら、起こす相手と渡す内容を書いて、そこで止まって。
