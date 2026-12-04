## ADDED Requirements

### Requirement: エピック番号から子ごとの状態と主が次にすることを 1 画面で出す

`scripts/epic-status.sh <エピック番号>` は、そのエピックの子ごとに、PR・ゲート結果・待っている相手（主・親・子・CI・なし）・その理由を表で出し、末尾に `主が次にすること:` の行を出さなければならない（MUST）。待っている相手が主の子が無ければ `主が次にすること: なし` とする。何も書き込まず、LLM を呼ばない（MUST）。子の一覧は、エピックの状態の記録の置き場にある記録と、エピック本文の表・チェックリスト行の `#<N>` の和集合とする。

#### Scenario: 主が次にすることがある
- **WHEN** 子の 1 つが `needs-approval` の付いた open の PR を持ち、ほかの子はマージ済みである
- **THEN** その子の待ちは「主」で、末尾の `主が次にすること:` にその子の番号と理由が出て、exit 0 である

#### Scenario: 全部マージ済みなら主がすることは無い
- **WHEN** すべての子の PR がマージ済みである
- **THEN** 全ての子の待ちは「なし」で、末尾は `主が次にすること: なし` である

### Requirement: 待っている相手は決まった順で最初に当たったものにする

待っている相手は上から最初に当たったものとする（MUST）: 子の issue が閉じている、または PR がマージ済みなら「なし（完了）」。`needs-approval` が PR か issue にあれば「主」。記録の stop が `stopped-seen` なら「主」、`stopped` なら「親」。PR が open で `agent-review:passed` があり未マージなら「親」。PR が open でチェックが実行中か失敗なら「CI」。PR が open で `agent-review:passed` が無ければ「子」（ゲート中）。PR が無く `blocked_by` に open の issue があれば「子」（依存先の番号を理由に書く）。それ以外は「子」（作業中）。

#### Scenario: PR のゲート結果と CI で待ち先が分かれる
- **WHEN** 3 つの子がそれぞれ、`agent-review:passed` の付いた open の PR、チェックが失敗中の open の PR、`agent-review:passed` が無い open の PR を持つ
- **THEN** 待ちはそれぞれ「親」「CI」「子」である

#### Scenario: 記録だけある起動前の子と依存待ち
- **WHEN** 子の記録が無く、`blocked_by` に open の issue があり PR も無い
- **THEN** その子の待ちは「子」で、理由に依存先の番号が出る

### Requirement: 取得の失敗と引数の誤りの扱い

1 件の子の取得に失敗したときは、その子の待ちを `不明` と出して残りを続け、失敗した子を stderr に出して exit 2 で終わらなければならない（MUST）。引数の誤り（エピック番号が数字でない・無い）は使い方を出して exit 1 とする。

#### Scenario: 取得に失敗した子があっても続ける
- **WHEN** 1 つの子の issue の取得が失敗する
- **THEN** その子の待ちは `不明` で、ほかの子は通常どおり出て、stderr に失敗した子の番号が出て、exit 2 である

#### Scenario: 引数の誤り
- **WHEN** エピック番号を渡さない、または数字でない値を渡す
- **THEN** 使い方が出て exit 1 である

### Requirement: 親の手順書はマージの知らせと状況の質問でこのスクリプトを使うと定める

`references/epic-loop.md` は、親がマージの知らせ（子の PR がマージされた通知）を受けたときと、主にエピック全体の状況を聞かれたときに、子の画面や GitHub を個別に読み直す前に `scripts/epic-status.sh <エピック番号>` を実行し、その出力を主への答えの基にすると書かなければならない（MUST）。`references/epic-merge-wait.md` は、マージ待ちの子の処理のあとに同じスクリプトで状況を出すと書かなければならない（MUST）。

#### Scenario: 手順書に使う場面が書かれている
- **WHEN** `references/epic-loop.md` と `references/epic-merge-wait.md` を読む
- **THEN** マージの知らせを受けたとき・主に状況を聞かれたときに `epic-status.sh` を使うことが両方に書かれている

### Requirement: bats テストがラベルと待ち先の判定を固定する

`tests/epic-status.bats` は、`gh` を差し替えて実在の GitHub に触れず、上の Scenario をすべて確かめなければならない（MUST）。`EPIC_STATE_ROOT` は一時ディレクトリに向ける。

#### Scenario: テストが実在のホームと GitHub に触れない
- **WHEN** `bats tests/epic-status.bats` を実行する
- **THEN** 全件が通り、`~/.claude/epic-state` と GitHub には何も読み書きしない
