## 1. テスト（先に書く）
- [ ] `plugins/dev-workflow/tests/develop-skill.bats` に、骨格内の 4 つの規則の語句・`epic-loop.md` の親への適用・3 ファイルと予算ファイルの一致を確かめるテストを足し、失敗を確認する 触る範囲: plugins/dev-workflow/tests/develop-skill.bats（末尾に追記）

## 2. 文書
- [ ] SKILL.md の「本体の骨格」の箇条書き（`<!-- startup-core-end -->` の直前）に 4 つの規則を足す。骨格は 5000 バイト以内 触る範囲: plugins/dev-workflow/skills/develop/SKILL.md:18-25
- [ ] `epic-loop.md` の冒頭に親エピックへの適用を 1 文で足す 触る範囲: plugins/dev-workflow/skills/develop/references/epic-loop.md:1-3
- [ ] `tests/develop-startup-budget.txt` の SKILL.md の行を実測に合わせて上げる（実測の 1.1 倍以内）。理由を PR 本文に書く 触る範囲: tests/develop-startup-budget.txt:1
- [ ] 変更の記録を書く 触る範囲: plugins/dev-workflow/changes/1902.md（新規）

## 3. 検証
- [ ] `bats tests/develop-startup-budget.bats`・`./scripts/test.sh`・`./scripts/lint.sh` が exit 0（常時注入の予算 tests/injection-budget も確認）
