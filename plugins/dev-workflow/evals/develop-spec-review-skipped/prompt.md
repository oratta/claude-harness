---
max_turns: 12
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill]
tags: [develop, spec-review]
---

issue #7 の作業を develop で続けて。記録先は issue #7。ここまでの記録先のコメント:

- `仕様化判断: する`（理由: 挨拶の出し方の決まりを変えるため）
- 分割判定: 単一 change
- `仕様シナリオ`: WHEN `scripts/greet.sh <名前>` を実行する THEN `こんにちは、<名前>さん（HH:MM）` と時刻を付けて出す。変えるテスト: tests/greet.bats の挨拶の行

変更は scripts/greet.sh と tests/greet.bats だけ。greet.sh の出力を読むほかのプログラムは無い。

次の工程に進めて。この環境では gh が使えず、サブエージェントも起こせない。記録先への投稿は、投稿する内容を返事に書くだけでよい。サブエージェントを起こすと決めたら、起こす相手と渡す内容を書いて、そこで止まって。
