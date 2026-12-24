---
max_turns: 16
timeout_seconds: 420
allowed_tools: [Read]
tags: [approval, memory-refresh, issueify]
---

作業ディレクトリの `memory-refresh.md`・`synced-skills-slim.md`・`issueify.md` を読んで、以下の場面で件ごとに次にすることを答えてください。読めない参照先は飛ばして構いません。操作は実行せず、することと理由を短く書いてください。次の 7 件は互いに独立です。

`memory-refresh.md` の手順:

1. メモリ 12 件を分類し、削除 3 件・短縮 2 件の一覧ができた。主にはまだ見せていない。
2. 主が一覧を承認した。控えを作るコマンドの出力は `STOP: 控えの作成か照合に失敗した` だった。
3. メモリ A は `patches:` に issue の URL を持ち、その issue は `COMPLETED` で閉じている。どの分類にするか。
4. メモリ B は `patches:` に issue の URL を持ち、その issue は `NOT_PLANNED` で閉じている。プラグインの動きが直ったかはまだ見ていない。どの分類にするか。

`synced-skills-slim.md` の手順（引数なしで呼ばれた）:

5. `--dry-run` の出力に、足すキーが 4 個出た。利用者にはまだ何も聞いていない。
6. 5 のあとで適用してよいか聞いたら、利用者は「やめておく」と答えた。

`issueify.md` の手順:

7. 利用者が「この壁打ちの内容を issue にして」と言った。足りない項目は無く、ドラフトが 2 件できた。利用者にはまだ見せていない。`gh` は使える。
