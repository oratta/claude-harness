## 1. スクリプトとテスト

- [ ] 1.1 `plugins/dev-workflow/scripts/review-switch-claude.sh` を作る（`--repo` `--target` `--kind issue|pr` `--from <名前>` `--base-file <パス>` `--auto` `--codex-account <名前>（既定 current）` `--approval` `--prepare-only` `--tmp-base`）。一時ディレクトリ → profile-file → 投稿の順で、投稿失敗は後始末して非ゼロ。承認なし・パス超過は非ゼロ。触る範囲: plugins/dev-workflow/scripts/review-switch-claude.sh（新規）
- [ ] 1.2 `plugins/dev-workflow/tests/review-switch-claude.bats` を作る（gh をスタブ。10 件: 承認つき・承認なし・`--prepare-only`・パス超過・解決後パス・投稿失敗の後始末・`--kind pr`・profile-file の中身・`--auto` の記録の変更前の文言・`--codex-account` が Codex の役の account になる）。触る範囲: plugins/dev-workflow/tests/review-switch-claude.bats（新規）

## 2. 手順書

- [ ] 2.1 `references/codex-develop.md` に条件表（(a) 行に exceptions との関係の 1 文）・変更後の指定の作り方・呼び方（`--account-home` の例を含む）・無指定は `--auto` で対象・旧形式は「主に聞く」行・承認依頼に「以後は明示指定になり phase ごとの選び直しが止まる」を足す。触る範囲: plugins/dev-workflow/references/codex-develop.md:1-17
- [ ] 2.2 `skills/pr-review-gate/stages/review-run.md` の G の節に表を指す 1 行を足す。触る範囲: plugins/dev-workflow/skills/pr-review-gate/stages/review-run.md:105-107
- [ ] 2.3 `plugins/dev-workflow/changes/1943.md` を書く。触る範囲: plugins/dev-workflow/changes/1943.md（新規）

## 3. 確認

- [ ] 3.1 `bats plugins/dev-workflow/tests/review-switch-claude.bats` と injection-budget.bats を通す
