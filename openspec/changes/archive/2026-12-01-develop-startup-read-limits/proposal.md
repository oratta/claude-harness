# develop の本体が着手前に読む量を絞る

## Why
11-29 から本体が最初のサブエージェントを起こす時点の使用量が約 11.2〜12.5 万トークンから 15.7〜16.1 万に増えた。増えた分は、条件が成立する前の参照文書の先読みと、実装役に任せるはずのコードの読み込み。

## What Changes
`skills/develop/SKILL.md` の起動時に読む範囲（`<!-- startup-core-end -->` まで）に 4 つの規則を足す。
1. 起動時に必ず読むのは今の 3 ファイル（`skills/develop/SKILL.md`・`commands/develop.md`・`references/codex-develop.md`。`tests/develop-startup-budget.txt` の 3 行）だけ。ほかの参照文書は、それを読むと定めた節の条件が成立した時点で、必要な節だけ読む
2. 本体は W を起こす前に対象リポジトリのコード・差分を読まない（軽い通し方を除く）。親エピックの本体にも当てる
3. issue・PR は必要な項目だけ取り、コメントは 1 行目の一覧から選んで読む
4. 大きくて保存ファイルに回った出力は、必要な行だけ読み、全部読み直さない

親エピックの本体にも当てる（SKILL.md の規則 2 に「親エピックの本体にも」と書き、`references/epic-loop.md` の冒頭にも 1 文置く）。`epic-loop.md` に足した分は、同じファイルの既存文を意味を変えずに削って差し引き 0 バイト以下にする（`tests/develop-epic-scene-budget.txt` の予算は上げない）。

## Impact
- 変更: `plugins/dev-workflow/skills/develop/SKILL.md`、`plugins/dev-workflow/skills/develop/references/epic-loop.md`、`plugins/dev-workflow/tests/develop-skill.bats`、`tests/develop-startup-budget.txt`（SKILL.md の実測が増える分だけ）。親の場面別予算 `tests/develop-epic-scene-budget.txt` は上げない、`plugins/dev-workflow/changes/1902.md`
- 範囲外: 分け方の基準（#1900）、並列の衝突（#1877）、使用量の計測（エピック #1901 の完了条件）
- 効果が悪ければこの PR だけを取り消す
