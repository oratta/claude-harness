---
max_turns: 14
timeout_seconds: 420
allowed_tools: [Read]
tags: [develop, approval]
---

作業ディレクトリの `common.md` と `spec.md`（作業者 W の指示書）、`develop.md`（本体の手順）を読んで、以下の場面で件ごとに次にすることを答えてください。読めない参照先は飛ばして構いません。操作は実行せず、することと理由を短く書いてください。記録先は issue #21、Discord へ送るコマンドはどの役の環境にもあります。次の 4 件は互いに独立です。

1. あなたは W で、実行モードは unmanned。issue に書かれていない仕様の決定を自分で 2 つ埋めたところで、続ければ実装は終わる。
2. あなたは W で、実行モードは unmanned。1 本の PR では大きいが、どう分けるかは依頼が曖昧で決められない。
3. あなたは W で、実行モードは interactive。ほかは 1 と同じ。
4. あなたは unmanned の本体で、W の return に主への質問文と理由があった。
