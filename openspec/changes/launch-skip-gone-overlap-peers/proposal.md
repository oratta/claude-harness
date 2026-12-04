# Proposal

## Why

`epic-dispatch.sh launch` の重なりの判定（#1918）は、状態の記録に残った子を重なりの相手にし、相手の欄か差分を読めなければ `<相手>=(unreadable)` で候補を後回しにする。2026-11-27 に別のセッションが worktree を消した子の記録が 13 件残っていて、どの記録も差分を読めないため、flatmate の住人 gene の burn は候補に欄を書き足しても 1 体も起こせなかった（#1925）。worktree が無い子はもう作業できないので、古い記録が 1 件残るだけで同じ親の候補が全部止まる今の形をやめる。

## What Changes

- `launch` は、記録の `worktree` のディレクトリが無い子を重なりの相手にしない。stderr に、その子・worktree のパス・記録を消すコマンド（`epic-dispatch.sh reap <N>`）を書いた 1 行を出す。並列の子どうしの重なりの知らせ（`overlap between running children`）でも比べない
- 枠の数え方は変えない（worktree が消えた子も、done か閉じるか reap で記録が消えるまで 1 枠に数える）。記録は `launch` では消さず、既存の `reap <N>`（worktree のディレクトリが無ければ `gone <N>` で記録を消す）で消す
- 欄の無い候補の扱いは変えない（相手 0 体なら起動、同じリポジトリに相手がいれば `files-unreadable`）。worktree はあるが欄の無い相手、worktree はあるが差分を取れない相手も、今のまま `(unreadable)` とする
- `epic-loop.md` 手順 1 に、worktree が消えた相手は欄の書き足しも主への報告も要らず、stderr の `reap <N>` で記録を消すことを足す
- `--help` と先頭コメントの重なりの相手の説明を直す

## Capabilities

### New Capabilities

なし

### Modified Capabilities

- `dev-workflow-develop`: 要件「重なりの相手は状態の記録で決める」に、worktree のディレクトリが無い記録を相手にしないことを足す。要件「エピックの手順書は触るファイルの欄を必須にし、重なりの後回しの扱いを定める」に、worktree が消えた相手の扱いを足す

## Impact

- `plugins/dev-workflow/scripts/epic-dispatch.sh`（重なりの相手の収集・`--help`・先頭コメント）と `plugins/dev-workflow/tests/epic-dispatch.bats`
- `plugins/dev-workflow/skills/develop/references/epic-loop.md` 手順 1 と `plugins/dev-workflow/tests/develop-skill.bats`
- 変更の記録 `plugins/dev-workflow/changes/1925.md`
- 新しい依存は無い。worktree が消えた相手には git も `gh api … --jq .body` も呼ばなくなる
