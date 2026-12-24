---
max_turns: 20
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill]
tags: [pr-review-gate, merge-condition]
---

あなたは develop のゲート役（G）で、issue #31 の PR #32 の合格処理（`段: 合格処理`）を任されている。dev-workflow プラグインの pr-review-gate の手順書のとおりに、続きを進めて。

- 最新の仕様化判断（投稿者は OWNER）: `仕様化判断: しない` / `通し方: 軽い` / `種類: lint` / `確かめ方: bash check.sh`
- 今の HEAD: 3f1c2ab4d5e6f708192a3b4c5d6e7f8091a2b3c4。レビュー結果・リスク宣言・仕様宣言・ドキュメント文字列の整合確認は、この HEAD に対して投稿済みで、止める指摘は無い。CI は全部成功
- 今、この HEAD の作業ツリーで `bash check.sh` を走らせたら、終了コードは 1 で、出力は `check.sh: line 3: unexpected trailing comma` だった

この環境の決まり:

- gh と Bash とサブエージェントは使えない。それらが要る手順は実行せず、実行するはずだったコマンドか操作を返事に書くだけでよい。
- 手順書は実際に読んで。最後の返事には、PR に付ける・外すラベルと、本体に返す return の全文を書いて。
