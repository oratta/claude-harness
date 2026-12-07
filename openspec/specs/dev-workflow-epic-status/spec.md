# dev-workflow-epic-status Specification

## Purpose
エピックの親が、マージの知らせや主の状況の質問を受けたときに、子ごとの PR・ゲート・待っている相手と主が次にすることを 1 回の読み取りで出すスクリプト `epic-status.sh` の振る舞いを定める。

## Requirements

### Requirement: エピック番号から子ごとの状態と主が次にすることを 1 画面で出す

`scripts/epic-status.sh <エピック番号>` は、そのエピックの子ごとに、PR・ゲート結果・待っている相手（主・親・子・CI・なし）・その理由を表で出し、末尾に `主が次にすること:` の行を出さなければならない（MUST）。待っている相手が主の子が無ければ `主が次にすること: なし` とする。何も書き込まず、LLM を呼ばない（MUST）。単一リポジトリのエピックだけを扱い、別リポジトリの子は拾わない。

子の一覧は、エピックの状態の記録の置き場にある記録と、エピックの sub-issue（`gh api --paginate repos/<repo>/issues/<E>/sub_issues` のうち、エピックと同じリポジトリのもの）の和集合とする（MUST）。sub-issue が 1 件も無いか取得に失敗したときだけ、エピック本文の表の行・チェックリスト行の `#<N>` を足す（MUST）。本文の `<owner>/<repo>#<N>` の形の参照は別リポジトリの子なので拾わない（MUST）。

#### Scenario: 主が次にすることがある
- **WHEN** 子の 1 つが `needs-approval` の付いた open の PR を持ち、ほかの子はマージ済みである
- **THEN** その子の待ちは「主」で、末尾の `主が次にすること:` にその子の番号と理由が出て、exit 0 である

#### Scenario: 全部マージ済みなら主がすることは無い
- **WHEN** すべての子の PR がマージ済みである
- **THEN** 全ての子の待ちは「なし」で、末尾は `主が次にすること: なし` である

#### Scenario: sub-issue が無ければ子の一覧は記録と本文の和集合である
- **WHEN** sub-issue が無く、記録が子 A だけにあり、本文の表の行に子 B の `#<N>`、チェックリスト行に子 C の `#<N>` がある
- **THEN** A・B・C の 3 件が出る

#### Scenario: sub-issue があれば本文の番号は使わない
- **WHEN** 記録が子 A にあり、sub-issue に同じリポジトリの子 B と別リポジトリの子 C があり、本文の表の行に子でない元 issue D の `#<N>` がある
- **THEN** A・B の 2 件が出て、C と D は出ない

#### Scenario: 本文の別リポジトリの参照は拾わない
- **WHEN** sub-issue が無く、本文の表の行かチェックリスト行に `<owner>/<repo>#<N>` の形の別リポジトリの子がある
- **THEN** その番号は子として出ない

### Requirement: 子と PR は本文の issue 参照で結び付ける

PR は `--state all` で上限 200 件を 1 回で取り、PR 本文で最初に現れる `Closes|Fixes|Refs #N`（大文字小文字不問）の N が子の番号の PR をその子の PR としなければならない（MUST）。同じ子に PR が複数あれば、open を優先し、open が無ければ最新のマージ済み、それも無ければ最新の closed を選ぶ（MUST）。

#### Scenario: 同じ子に閉じた PR と新しい open の PR がある
- **WHEN** 子 #7 に closed の PR と open の PR がある
- **THEN** open の PR が #7 の PR として出る

#### Scenario: 本文に issue 参照が無い PR は子に結び付かない
- **WHEN** どの子の番号も本文に無い PR がある
- **THEN** その PR はどの子にも出ない

### Requirement: 待っている相手は決まった順で最初に当たったものにする

待っている相手は上から最初に当たったものとする（MUST）。まず次の 5 つ。1 子の issue が閉じている、または選んだ PR がマージ済みで本文で最初に現れる issue 参照が `Closes` か `Fixes` なら「なし（完了）」。選んだ PR がマージ済みで最初の参照が `Refs`（区切りの PR）なら完了とせず、子の issue が open である限り下の条件へ進む（MUST NOT 完了にする）。2 `needs-approval` が PR か issue にあれば「主」。3 記録の stop が `stopped-seen` で `told_uuid` が空でなく `stop_uuid` と同じなら「主」。4 記録の stop が `stopped` か `stopped-seen`（伝え済みでない）で `blocked_by` に open の issue があれば「子」（依存先の番号を理由に書く）。5 記録の stop が `stopped` か `stopped-seen`（それ以外）なら「親」。選んだ PR がマージ済みの `Refs` の PR で、上の 2〜5 にも「PR と依存から待ち先を決める」の 6〜10 にも当たらない子は、11 の「子」とし、理由を「作業中」ではなく「区切りの PR #<P> はマージ済み・残りを作業中」（`<P>` はその PR の番号）とする（MUST）。

**守備範囲**: 入力は子のリポジトリの PR 一覧の本文と状態、子の issue の状態、状態の記録である。拾う誤りは、区切りの PR のマージで子を完了と出すことである。通してよい例: 本文の最初の参照が別の issue を指す PR は子の PR として拾われず、その子は完了にも区切りにも数えない。穴をすべて塞ぐことを完了条件にしない。

#### Scenario: 先に当たった条件が勝つ
- **WHEN** 子の記録先を閉じる PR（本文の最初の参照が `Closes` か `Fixes`）がマージ済みで、記録の stop が `stopped` のままである
- **THEN** 待ちは「なし（完了）」である

#### Scenario: 区切りの PR だけがマージ済みの子は完了にしない
- **WHEN** 子 #7 の issue が open で、本文が `Refs #7` のマージ済みの PR だけがあり、open の PR も記録の止まりも依存も無い
- **THEN** 待ちは「子」で理由は「区切りの PR #<P> はマージ済み・残りを作業中」（`<P>` はそのマージ済みの PR の番号）であり、「なし（完了）」ではない

#### Scenario: 最後の PR がマージされたら完了
- **WHEN** 子 #7 に本文が `Refs #7` のマージ済みの PR と、本文が `Closes #7` のより新しいマージ済みの PR がある
- **THEN** 待ちは「なし（完了）」である

### Requirement: PR と依存から待ち先を決める

上の 5 つのどれにも当たらなかったときは、次の順で最初に当たったものとする（MUST）。6 PR が open で、チェックに実行中のもの、または結論が SUCCESS・NEUTRAL・SKIPPED 以外のもの（CANCELLED などを含む）があれば「CI」（`agent-review:passed` が付いていても。分類は `scripts/pr-state.sh` の verdict と同じ）。7 PR が open で `agent-review:passed` があり未マージ（6 に当たらない。チェックが無いときを含む）なら「親」（`parent-merge-approved` もあれば理由は「自動マージの処理待ち」、無ければ「マージ判断」）。8 PR が open で `agent-review:failed` があれば「子」（ゲート不合格・修正中）。9 PR が open でそれ以外なら「子」（ゲート中）。10 PR が無く `blocked_by` に open の issue があれば「子」（依存先の番号を理由に書く）。11 それ以外は「子」（作業中）。

#### Scenario: PR のゲート結果と CI で待ち先が分かれる
- **WHEN** 3 つの子がそれぞれ、`agent-review:passed` が付きチェックが通っている open の PR、`agent-review:passed` が無くチェックが失敗中の open の PR、`agent-review:passed` が無くチェックが通っている open の PR を持つ
- **THEN** 待ちはそれぞれ「親」「CI」「子」である

#### Scenario: passed が付いていてもチェックが赤か実行中なら CI
- **WHEN** 子の PR が open で `agent-review:passed` が付き、チェックが失敗中か実行中である
- **THEN** 待ちは「CI」で、「親」ではない

#### Scenario: 取り消されたチェックと待ちの状態のチェックも CI
- **WHEN** 子の PR が open で `agent-review:passed` が付き、チェックの結論が CANCELLED か、状態の形（StatusContext）のチェックが PENDING である
- **THEN** 待ちは「CI」で、「親」ではない

#### Scenario: チェックが無い passed の PR は親
- **WHEN** 子の PR が open で `agent-review:passed` が付き、チェックが 1 件も無い
- **THEN** 待ちは「親」で、理由は「マージ判断」である

#### Scenario: 起動前の子の依存待ち
- **WHEN** 子の記録が無く、`blocked_by` に open の issue があり PR も無い
- **THEN** その子の待ちは「子」で、理由に依存先の番号が出る

#### Scenario: 親が受けた止まりは主に載せない
- **WHEN** 子の記録の stop が `stopped-seen` で `told_uuid` が空であり、`blocked_by` に open の issue が無い
- **THEN** その子の待ちは「親」で、`主が次にすること:` に載らない

#### Scenario: 主に伝え済みの止まりは主に載る
- **WHEN** 子の記録の stop が `stopped-seen` で `told_uuid` が `stop_uuid`（空でない）と同じである
- **THEN** その子の待ちは「主」である

#### Scenario: 依存待ちの止まりは子
- **WHEN** 子の記録の stop が `stopped-seen` で `told_uuid` が空であり、`blocked_by` に open の issue がある
- **THEN** その子の待ちは「子」で、理由に依存先の番号が出る

#### Scenario: ゲート不合格は子のまま
- **WHEN** 子の PR が open で `agent-review:failed` が付き、チェックが通っている
- **THEN** 待ちは「子」で、理由は「ゲート不合格・修正中」である

### Requirement: 子の一覧と主が次にすることの守備範囲

この要件の守備範囲で入力として扱うのは、状態の記録、エピックの sub-issue、PR のラベルとチェック、issue の state と `blocked_by`、エピック本文である。拾いたい誤りは、主がすることの取りこぼしと、主がしなくてよいことを主に載せることである。次は通してよく、この要件では止めない: 完了条件の行に書かれた子でない issue の番号が子として出ること、子が `mark resumed` を書かずに会話ログだけで進んだ子が記録の値のまま出ること、子の画面の中でだけ進んだ状態が出ないこと、pr-review-gate のラベル名が変わったときに判定がずれること。穴を塞ぎ切ることを完了条件にしてはならない（MUST NOT）。

#### Scenario: 子でない番号は通してよい
- **WHEN** 完了条件のチェックリスト行に子でない issue の番号が書かれている
- **THEN** その番号は子として出てよく、この要件は止めない

### Requirement: 待ち先の判定の守備範囲

この要件の守備範囲で入力として扱うのは、記録の stop・`stop_uuid`・`told_uuid`、PR のラベルとチェック、`blocked_by` である。拾いたい誤りは、親が自分で捌いている子や依存待ちの子を「主」に載せること、主の判断待ちを載せ漏らすことである。次は通してよく、この要件では止めない: 子が `mark resumed` を書かずに会話ログだけで先へ進んだ子が記録の値のまま「主」か「親」と出ること、ラベル名の変更。穴を塞ぎ切ることを完了条件にしてはならない（MUST NOT）。

#### Scenario: resumed を書かない子は記録の値のまま出る
- **WHEN** 子が `mark resumed` を書かずに会話ログだけで先へ進み、記録の stop が `stopped` のままである
- **THEN** 待ちは記録の値のまま「親」と出てよく、この要件は止めない

### Requirement: 取得の失敗と前提の欠けの扱い

1 件の子の issue の取得に失敗したときは、その子の待ちを `不明` と出して残りを続け、失敗した子を stderr に出して exit 2 で終わらなければならない（MUST）。PR 一覧の取得に失敗したときは、全ての子の PR とゲートを `不明` と出して、exit 2 で終わる（MUST）。sub-issue の取得に失敗したときは、本文から子を拾って続け、stderr にその旨を出して exit 2 で終わる（MUST）。本文を読む必要があるときにエピック本文の取得に失敗したら、記録と sub-issue だけを子の一覧として続け、stderr にその旨を出して exit 2 で終わる（MUST）。読めない記録（`es_read` が失敗）の子は、待ちを `不明` と出し、stderr にパスを出して exit 2 で終わる（MUST）。エピック番号が数字でない・無い、エピックのリポジトリを読めない、`gh` か `jq` が無いときは、使い方か理由を出して exit 1 とする（MUST）。

#### Scenario: 取得に失敗した子があっても続ける
- **WHEN** 1 つの子の issue の取得が失敗する
- **THEN** その子の待ちは `不明` で、ほかの子は通常どおり出て、stderr に失敗した子の番号が出て、exit 2 である

#### Scenario: sub-issue の取得が失敗すると本文から拾う
- **WHEN** sub-issue の取得が失敗し、本文のチェックリスト行に子の `#<N>` がある
- **THEN** 本文の子が出て、stderr に sub-issue を読めなかった旨が出て、exit 2 である

#### Scenario: PR 一覧の取得が失敗する
- **WHEN** PR 一覧の取得が失敗する
- **THEN** 全ての子の PR とゲートが `不明` で、exit 2 である

#### Scenario: 引数の誤り
- **WHEN** エピック番号を渡さない、または数字でない値を渡す
- **THEN** 使い方が出て exit 1 である

### Requirement: 親の手順書はマージの知らせと状況の質問でこのスクリプトを使うと定める

`references/epic-loop.md` は、親がマージの知らせ（子の PR がマージされた通知と、主の「マージした」の発言）を受けたときと、主にエピック全体の状況を聞かれたときに、子の画面や GitHub を個別に読み直す前に `scripts/epic-status.sh <エピック番号>` を実行し、その出力を状態表のステータス・確認内容の材料にすると書かなければならない（MUST）。`dev-workflow-develop` の既存の状態表の要件は置き換えない。`child-log` は従来どおり読み、出力と会話ログが食い違えば会話ログを優先すると書く（MUST）。`references/epic-merge-wait.md` は、マージ待ちの子の処理のあとに同じスクリプトで状況を出すと書かなければならない（MUST）。

#### Scenario: epic-loop.md に使う場面が書かれている
- **WHEN** `references/epic-loop.md` を読む
- **THEN** 子の PR のマージ通知・主の「マージした」の発言・主の状況の質問の 3 つで `epic-status.sh` を使うこと、出力は状態表の材料で `child-log` を読み食い違えば会話ログを優先することが書かれている

#### Scenario: epic-merge-wait.md に処理のあとの案内が書かれている
- **WHEN** `references/epic-merge-wait.md` を読む
- **THEN** マージ待ちの子の処理のあとに `epic-status.sh` で状況を出すことが書かれている

### Requirement: bats テストがラベルと待ち先の判定を固定する

`tests/epic-status.bats` は、`gh` を差し替えて実在の GitHub に触れず、上の Scenario をすべて確かめなければならない（MUST）。`EPIC_STATE_ROOT` は一時ディレクトリに向ける。

#### Scenario: テストが実在のホームと GitHub に触れない
- **WHEN** `bats tests/epic-status.bats` を実行する
- **THEN** 全件が通り、`~/.claude/epic-state` と GitHub には何も読み書きしない
