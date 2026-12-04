## Why

Codex のレビュー役では bats などの関連テストを回せないとき、Claude のレビュー役へ切り替える。この切り替えと準備（一時ディレクトリ）で、会話ログ 316 本のうち約 30 回止まったり失敗したりした。失敗は 2 つある。一時パスが長いと全体テストが 1 件落ちる。起動文の中の `$TMPDIR` などの展開が効かない。切り替えてよい条件が手順書のどこにも表で書かれておらず、記録と準備も手作業になっている。

## What Changes

- `references/review-switch-claude.md` を新設し、Codex から Claude のレビュー役へ切り替える条件の表を置く（`review-run.md` はゲートの読み込み予算に収まらないため。親エピック #1944 の判断）（切り替える・切り替えない・既存の別経路、の 3 種を分ける）
- 無指定（自動選択）で始めた develop も切り替えの対象にし（`--auto`・`--codex-account`）、旧形式は対象外として主に聞く
- `skills/pr-review-gate/stages/review-run.md` の G の節に、そのファイルを指す 1 行の案内だけを置く
- `scripts/review-switch-claude.sh` を新設し、切り替えの記録（記録先への `profile 変更:` コメント）と準備（短い一時ディレクトリ）を 1 コマンドで行う
- `tests/review-switch-claude.bats` を新設する
- `changes/1943.md` に変更の記録を書く

## Capabilities

### Modified Capabilities
- `manual-codex-develop`: 要件を 1 つ足す（切り替えの条件表と 1 コマンドの記録・準備）。既存の「temp-write-review を Claude へ強制切替しない」「開始時の指定を途中で変えるには主の承認と `profile 変更:` の記録」は変えない

## Impact

- 触るのは `plugins/dev-workflow/` 配下の手順書・スクリプト・テストだけ。`skills/develop/SKILL.md` と `codex-develop.py` は変えない
- 既存の通常レビュー（Codex が自己再実行する）の経路は変わらない
