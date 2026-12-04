## 1. スクリプト
- [x] 1.1 `scripts/epic-status.sh` を作る。引数の検査・子の一覧（記録と sub-issue の和集合。sub-issue が無いか読めなければ本文の `#N` を足す）・子ごとの取得・待ち先の判定・表と末尾の行の出力・exit 0/1/2 触る範囲: plugins/dev-workflow/scripts/epic-status.sh（新規）。`epic-state.sh` の `es_root_init`・`es_read`・`es_get`・`es_name` を source して使う（plugins/dev-workflow/scripts/epic-state.sh:19-230）

## 2. テスト
- [x] 2.1 `tests/epic-status.bats` を作る。`gh` を PATH 先頭のスタブで差し替え、spec の Scenario 全件を確かめる 触る範囲: plugins/dev-workflow/tests/epic-status.bats（新規）。作りの手本は plugins/dev-workflow/tests/epic-child-state.bats:1-25

## 3. 手順書
- [x] 3.1 `epic-loop.md` に、マージの知らせと状況の質問で `epic-status.sh` を使う手順を足す 触る範囲: plugins/dev-workflow/skills/develop/references/epic-loop.md:27（「主への報告」節の近く）
- [x] 3.2 `epic-merge-wait.md` に、マージ待ちの子の処理のあとに状況を出す案内を足す 触る範囲: plugins/dev-workflow/skills/develop/references/epic-merge-wait.md:1-11

## 4. 記録
- [x] 4.1 `changes/1942.md` を書く（#991 の書き方に倣う） 触る範囲: plugins/dev-workflow/changes/1942.md（新規）
