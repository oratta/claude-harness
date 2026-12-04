## 1. スクリプトとテスト

- [ ] 1.1 `plugins/dev-workflow/scripts/review-switch-claude.sh` を作る（`--repo` `--target` `--kind issue|pr` `--from` `--to` `--approval` `--prepare-only` `--tmp-base`）。承認なし・パス超過は非ゼロ。触る範囲: plugins/dev-workflow/scripts/review-switch-claude.sh（新規）
- [ ] 1.2 `plugins/dev-workflow/tests/review-switch-claude.bats` を作る（gh をスタブ。承認つき・承認なし・prepare-only・パス超過・展開済みパスの 5 件）。触る範囲: plugins/dev-workflow/tests/review-switch-claude.bats（新規）

## 2. 手順書

- [ ] 2.1 `references/codex-develop.md` に条件表と呼び方を足す。触る範囲: plugins/dev-workflow/references/codex-develop.md:1-17
- [ ] 2.2 `skills/pr-review-gate/stages/review-run.md` の G の節に表を指す 1 行を足す。触る範囲: plugins/dev-workflow/skills/pr-review-gate/stages/review-run.md:105-107
- [ ] 2.3 `plugins/dev-workflow/changes/1943.md` を書く。触る範囲: plugins/dev-workflow/changes/1943.md（新規）

## 3. 確認

- [ ] 3.1 `bats plugins/dev-workflow/tests/review-switch-claude.bats` と injection-budget.bats を通す
