# Tasks

行番号は仕様づくりの時点（4b6756f8）の値。`epic-dispatch.sh` は `plugins/dev-workflow/scripts/`、bats は `plugins/dev-workflow/tests/` の下。

## 1. worktree が消えた相手を比べない（launch）

- [ ] 1.1 テストを先に書き、失敗するのを確かめる: 「worktree が消えた子は相手にしない」（相手 11 の記録の worktree のディレクトリを消し、欄の無い本文か重なる予定で `launch 400 12` → `launched 12`、stderr に `the worktree of 11 is gone`・worktree のパス・`epic-dispatch.sh reap oratta/claude-harness#11`、記録 11 が残る、`git -C <11 の worktree>` の呼び出しが 0 回）、「別のリポジトリの子の片付けのコマンド」（`o/r#11` の worktree を消し `launch 400 o/r#12` → `launched o/r#12`、stderr に `the worktree of o/r#11 is gone` と `epic-dispatch.sh reap o/r#11`）、「worktree が消えた子だけなら欄の無い候補も起動する」（→ `launched 12`）、「worktree が消えた子も枠に数える」（`EPIC_DISPATCH_MAX_PARALLEL=1` → `deferred 12`）、「worktree が消えた子は並列の重なりの知らせに出ない」。触る範囲: plugins/dev-workflow/tests/epic-dispatch.bats:1690-1700（put_peer 付近の補助）、plugins/dev-workflow/tests/epic-dispatch.bats:1976-1997（並列の知らせ）
- [ ] 1.2 欄の無い相手のテストを直し・足し、失敗するのを確かめる: 既存の `a running child without the field is named on stderr as unreadable` を「欄の無い相手は差分だけで比べる」に置き換える（差分 `a/x.sh` と重なる候補 → `deferred 12 overlap 11=a/x.sh`、重ならない候補と差分が空 → `launched 12`、stderr に `could not read the touched files of 11` で始まり `comparing its committed changes only` を含む行、`could not diff` の行は出ない）。「欄も差分も読めない相手」（→ `deferred 12 overlap 11=(unreadable)`）を足す。相手あり・欄なしの候補が欄の無い記録の相手にも `files-unreadable` になることを足す。既存の「相手 0 体・欄なし → launched」（`a child without the field starts alone and defers the following ones`。同じ回の後続は `(unreadable)` のまま）、「相手あり・欄なし → files-unreadable」（`a child without the field waits for the other children of its repository`）、「差分を取れない相手 → (unreadable)」（`a child whose diff cannot be read is unreadable`）、免除のテスト（`the exemption also covers an unreadable peer and an unreadable candidate`）はそのまま通ることを確かめる。触る範囲: plugins/dev-workflow/tests/epic-dispatch.bats:1840-1850、plugins/dev-workflow/tests/epic-dispatch.bats:1905-1975
- [ ] 1.3 `ov_add_record` の入口で記録の worktree のディレクトリの有無を見て、無ければ stderr に `the worktree of <label> is gone: <worktree>; not compared for overlap (remove the record with: epic-dispatch.sh reap <記録の child>)` の形の 1 行を出し、相手に加えずに戻る（予定の `gh api` も git も呼ばない）。枠の数えのループと worktree を埋めた子の経路の両方がこの関数を通るのを確かめ、1.1 のテストが通るのを確かめる。触る範囲: plugins/dev-workflow/scripts/epic-dispatch.sh:870-883（ov_add_record）、plugins/dev-workflow/scripts/epic-dispatch.sh:997-1025（枠の数えのループ、呼び出し側は変えない見込み）、plugins/dev-workflow/scripts/epic-dispatch.sh:1069-1077（worktree を埋めた子）
- [ ] 1.4 `ov_add_record` で、予定を読めず差分を読めた相手は読めない子にせず（予定は空、差分だけ）、stderr の `could not read the touched files of <label>` の行に `; comparing its committed changes only` を足す（候補と同じ回の子の行は今のまま）。差分を読めなければ今までどおり読めない子にする。1.2 のテストと `bats plugins/dev-workflow/tests/epic-dispatch.bats` が exit 0 になるのを確かめる。触る範囲: plugins/dev-workflow/scripts/epic-dispatch.sh:863-883（ov_plan・ov_add_record）
- [ ] 1.5 先頭コメントと `--help` の重なりの相手の説明に「worktree のディレクトリが無い子は比べず stderr に reap のコマンドを出す」「欄の無い相手は差分だけで比べる」を足し、`--help` の既存テストが通るのを確かめる。触る範囲: plugins/dev-workflow/scripts/epic-dispatch.sh:77-85、plugins/dev-workflow/scripts/epic-dispatch.sh:323-326

## 2. 手順書

- [ ] 2.1 `develop-skill.bats` の #1877 の手順書テストに、手順 1 の `the worktree of <相手> is gone` の行と `reap <owner>/<repo>#<番号>` で記録を消す記述・書き足しも主への報告もしない記述・欄の無い相手は差分だけで比べられる記述の検査を足し、失敗するのを確かめる。触る範囲: plugins/dev-workflow/tests/develop-skill.bats:2325-2343
- [ ] 2.2 `epic-loop.md` 手順 1 の、差分を読めない相手の文のあとに、worktree が消えた相手の扱い（比べられないので欄の書き足しも主への報告もせず、stderr の `reap <owner>/<repo>#<番号>` で記録を消す。`reap` の出力の扱いは手順 3 と同じ）と、欄の無い相手は差分だけで比べられるので、予定まで比べたいときに欄を書き足すことを足し、2.1 のテストと `bats plugins/dev-workflow/tests/develop-skill.bats` が exit 0 になるのを確かめる。場面別の読込量の予算（`tests/develop-epic-scene-budget.txt`）に掛かれば実測で更新し、理由を PR 本文に書く。触る範囲: plugins/dev-workflow/skills/develop/references/epic-loop.md:75、tests/develop-epic-scene-budget.txt
- [ ] 2.3 変更の記録を書き、記録の検査が通るのを確かめる。触る範囲: plugins/dev-workflow/changes/1925.md（新規）

## 3. 全体の確認

- [ ] 3.1 `./scripts/test.sh` と `./scripts/lint.sh` が exit 0、`openspec validate launch-skip-gone-overlap-peers --type change --strict` が valid なのを確かめる。触る範囲: なし
