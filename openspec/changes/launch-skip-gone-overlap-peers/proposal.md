# Proposal

## Why

`epic-dispatch.sh launch` の重なりの判定（#1918）は、状態の記録に残った子を重なりの相手にし、相手の欄か差分のどちらかを読めなければ `<相手>=(unreadable)` で候補を後回しにする。2026-12-03 の flatmate の住人 gene の burn では、候補 3 件（flatmate#2429・#986・#996）に欄を書き足しても 1 体も起こせなかった（#1925 の追記）。相手として数えた記録のうち、本文に欄の無いものが 9 件（flatmate#1580・#2205・#2385・#513・#905・#906・#976、claude-harness#166・#549）、11-27 に別のセッションが worktree を消して差分を読めないものが 8 件（flatmate#1580・#1847・#2205・#2206・#2385・#876・#905・#906）あり、両方に当たるのが 5 件だった。worktree が消えた 8 件を除いても、worktree が残っていて欄の無い flatmate#513・#976 が同じリポジトリの読めない相手として残る。古い記録が 1 件残るだけで同じ親の候補が全部止まる今の形をやめる。

## What Changes

- `launch` は、記録の `worktree` のディレクトリが無い子を重なりの相手にしない。stderr に、その子・worktree のパス・記録を消すコマンド（`epic-dispatch.sh reap <owner>/<repo>#<番号>`。記録の child）を書いた 1 行を出す。並列の子どうしの重なりの知らせ（`overlap between running children`）でも比べない
- 枠の数え方は変えない（worktree が消えた子も、done か閉じるか reap で記録が消えるまで 1 枠に数える）。記録は `launch` では消さず、既存の `reap <owner>/<repo>#<番号>`（記録の child。worktree のディレクトリが無ければ `gone` で記録を消す）で消す
- 記録の相手のうち欄の無い子（worktree はある）は、差分を読めれば読めない子とせず、commit 済みの差分だけで比べる。stderr の `could not read the touched files of <子>` の行に `comparing its committed changes only` を足す。欄も差分も読めない相手と、差分を取れない相手は今のまま `(unreadable)`
- stderr に出す片付けのコマンドの引数は記録の `child`（`<owner>/<repo>#<番号>`）にする。別のリポジトリの子の記録も、エピックと別のリポジトリのエピックの記録も、そのまま `reap` で消せる
- 欄の無い候補の扱いは変えない（相手 0 体なら起動、同じリポジトリに相手がいれば `files-unreadable`）
- 要件「launch の重なりの判定の守備範囲」の通してよい入力に、動かした worktree の子・一時的に見えない worktree の子・欄の無い相手の未 commit の変更とこれから触るファイルを足す
- `epic-loop.md` 手順 1 に、worktree が消えた相手は欄の書き足しも主への報告も要らず、stderr の `reap <owner>/<repo>#<番号>`（記録の child） で記録を消すことを足す
- `--help` と先頭コメントの重なりの相手の説明を直す

## Capabilities

### New Capabilities

なし

### Modified Capabilities

- `dev-workflow-develop`: 要件「重なりの相手は状態の記録で決める」（worktree のディレクトリが無い記録を相手にしない）、「重なりの相手のブランチの差分も触るファイルに数える」と「触る予定のファイルは子 issue の触るファイルの欄から読む」（欄の無い相手は差分だけで比べる）、「触る予定のファイルが読めない子は同じリポジトリの子と同時に動かさない」（同じ回と次の回の区別）、「launch の重なりの判定の守備範囲」（拾う誤りと通してよい入力）、「エピックの手順書は触るファイルの欄を必須にし、重なりの後回しの扱いを定める」（worktree が消えた相手の扱い）を変える

## Impact

- `plugins/dev-workflow/scripts/epic-dispatch.sh`（重なりの相手の収集・`--help`・先頭コメント）と `plugins/dev-workflow/tests/epic-dispatch.bats`
- `plugins/dev-workflow/skills/develop/references/epic-loop.md` 手順 1 と `plugins/dev-workflow/tests/develop-skill.bats`
- 変更の記録 `plugins/dev-workflow/changes/1925.md`
- 新しい依存は無い。worktree が消えた相手には git も `gh api … --jq .body` も呼ばなくなる。欄の無い相手と並列に起動する子が増える（design の Risks）
