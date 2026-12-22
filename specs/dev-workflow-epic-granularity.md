# dev-workflow の子の分け方（段とまとめ）

## 目的

エピックの子を作るとき、段のあいだに実機の確認待ちがある変更は別の子にし、同じファイルを触る小さい子どうしは実装の見積もりの合計が上限以下のあいだまとめて、子の数と待ちを増やしすぎないための決まり。

## 壊してはいけない決まり

- 後の段の項目の任意の欄 `device_check_after` が指す前の段の項目とは、同じファイルを触っても別の子にし、依存の辺にも数える。欄が無ければ空と同じ。テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_device_check_after_separates_stages」 テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_four_stage_fixture」
- `device_check_after` が配列でない・存在しない id・自分自身・同じ repo で同じ実効の体験の項目を指すときは exit 1 にし、stderr に `items[<id>].device_check_after` と理由を出す。テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_device_check_after_errors」
- 体験ごとに作った子のうち、同じ repo で編集するパスを共有し、承認待ちでなく、段の関係が無く、まとめても循環しない 2 つを、L の合計が上限以下のあいだまとめる。読むだけの共有・別 repo・承認待ち・上限超えの組はまとめない。テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_different_experiences_stay_apart」 テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_what_is_not_combined」
- まとめる組は L の合計の小さい順、同じなら 2 つの子の item id を合わせて昇順に並べた列の辞書順で選び、無くなるまで繰り返す。入力の順に依らない。テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_merge_order_and_tie_break」
- 上限は係数の設定ファイルの `merge_line_limit` に出典（https）と根拠つきで置き、欠けや不正は exit 1。テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_merge_line_limit_config」
- 上限はまとめるのを止めるときだけ効き、1 つの体験だけで上限を超える子は分けない。テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_epic_2476_fixture」 テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_different_experiences_stay_apart」
- 出力の子は `device_check_after`・`merged_from`・`shared_files` を必ず持つ。テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_historical_fixtures」 テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_split_by_capacity_fixture」
- `boundaries` の末尾は `device_check_wait`。テスト: plugins/dev-workflow/tests/test_epic_granularity.py「test_exit_code_and_output_contract」
- 基準の表に「段」と「まとめ」の行があり、上限は分ける理由にならないと書く。テスト: plugins/dev-workflow/tests/epic-granularity-workflow.bats「unit criteria: one table, four documents point to it」
- 子の本文に `体験:`・`実装の見積もり:`・段の確認待ちがあるときだけ `実機の確認待ち:` の行を書く。途中の合流は `体験:` に並べた体験のどれかと同じなら同じ体験で、見積もりの合計が同じ上限以下なら足す。行が無い子は今までどおり読む。テスト: plugins/dev-workflow/tests/epic-granularity-workflow.bats「stages, combining and child body lines have explicit instructions」 テスト: plugins/dev-workflow/tests/epic-granularity-workflow.bats「merge fixtures: exactly six cases with fixed destinations」
- 見込みの差分が 600 行を超える依頼は、独立にマージできる単位（単独で取り消せて残りが壊れないユーザー体験の変更）があるかを分割判定で確かめて記録し、体験が 1 つなら大きさを理由に子に分けない。テスト: plugins/dev-workflow/tests/spec-decision-and-review.bats「split (#1700): step C checks for independently mergeable units over 600 estimated lines」 テスト: plugins/dev-workflow/tests/spec-decision-and-review.bats「split (#1700): one experience is not split by size and falls back to PR cuts」

## 守らないもの

- `device_check_after` の 2 項目が実際に実機の確認待ちの関係にあるか、実際に同じファイルを触るか（申告のまま通す。段の関係を付け忘れた入力は同じファイルを触ればまとまる）
- 上限の値が実測と合っているか、出典の URL の中身が正しいか（決め直しは #1964）
- 見積もりが外れて、まとめた子が走っている途中で上限を超えること（動いている時の PR の区切りが受ける）

## 入口

- plugins/dev-workflow/scripts/epic-granularity.py
- plugins/dev-workflow/references/epic-granularity-coefficients.json
- plugins/dev-workflow/skills/develop/references/epic-granularity.md
