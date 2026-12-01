## 1. テスト（先に書く）
- [ ] `plugins/dev-workflow/tests/develop-skill.bats` に次を確かめるテストを足し、失敗を確認する: 骨格内に 4 つの規則と「親エピックの本体にも」の語句／規則 1 の 3 つのパスが `tests/develop-startup-budget.txt` の 3 行と一致し予算ファイルのパスを書かない／各節の Read・確認を省く理由にならない旨の文（固定語句）／作業ツリー・HEAD の状態確認を除く旨／コメント一覧に `author_association` を含める旨／`epic-loop.md` の冒頭に親への適用と `parent-merge-inputs.sh` の除外 触る範囲: plugins/dev-workflow/tests/develop-skill.bats（末尾に追記）

## 2. 文書
- [ ] SKILL.md の「本体の骨格」の箇条書き（`<!-- startup-core-end -->` の直前）に 4 つの規則と、各節の Read・確認を省かない旨の文を足す。骨格は 5000 バイト以内 触る範囲: plugins/dev-workflow/skills/develop/SKILL.md:18-25
- [ ] `epic-loop.md` の冒頭に親エピックへの適用を足し、同じファイルの既存文を意味を変えずに削って差し引き 0 バイト以下にする（design「epic-loop.md の予算」の手順 1〜3）。`tests/develop-epic-scene-budget.txt` は上げない 触る範囲: plugins/dev-workflow/skills/develop/references/epic-loop.md:1-12 と削る箇所
- [ ] `tests/develop-startup-budget.txt` の SKILL.md の行を実測に合わせて上げる（実測の 1.1 倍以内）。理由を PR 本文に書く 触る範囲: tests/develop-startup-budget.txt:1
- [ ] 変更の記録を書く（epic-loop.md で削った文の前後を並べる） 触る範囲: plugins/dev-workflow/changes/1902.md（新規）

## 3. 検証
- [ ] `bats tests/develop-startup-budget.bats`・`bats tests/develop-epic-scene-budget.bats`・`./scripts/test.sh`・`./scripts/lint.sh` が exit 0（tests/injection-budget も確認）
