## Context

親は今、マージの知らせや主の質問のたびに、子の issue・PR・子の画面を個別に読んで状況を組み立てている。必要な情報は既にある。子の状態は `epic-state.sh` が読む記録（status・stop）、PR のゲート結果は PR のラベル（`agent-review:passed` / `agent-review:pending` / `needs-approval` / `parent-merge-approved`）、依存は issue の `blocked_by`、CI は PR のチェック結果。

## Goals / Non-Goals

**Goals**
- エピック番号 1 つで、子ごとの 1 行と、末尾の「主が次にすること」を出す
- 読み取りだけ。ネットワークの失敗は子の行に「不明」と出し、全体は止めない
- 親の手順書から、マージの知らせと状況の質問の 2 場面で呼ぶ

**Non-Goals**
- 待ちの検知（`epic-dispatch.sh wait` の仕事）。このスクリプトは今の時点の 1 回の読み取り
- 子の記録の項目の追加、ラベルの追加

## Decisions

1. **子の一覧**: エピックの記録の置き場（`$EPIC_STATE_ROOT/<owner>.<repo>-<エピック番号>/`）の記録と、エピック本文の表・チェックリスト行にある `#<N>` の和集合。サブ issue の API は、このエピックでは空だったので使わない。起動前の子（記録なし）も出せるようにするため和集合にする
2. **待っている相手の決め方**（上から最初に当たったもの）: 子の issue が閉じている → なし（完了）。PR がマージ済み → なし（完了）。PR か issue に `needs-approval` → 主。記録の stop が `stopped-seen`（親が主に伝え済み）→ 主。記録の stop が `stopped`（親がまだ受けていない）→ 親。PR が open で `agent-review:passed` と `parent-merge-approved` が揃い未マージ → 親（自動マージの処理待ちで、親が見届ける）。PR が open で `agent-review:passed` のみ → 親（マージ判断）。PR が open でチェックが実行中か失敗 → CI。PR が open で passed が無い → 子（ゲート中）。PR が無く `blocked_by` に open の issue → 子（依存先 #X の完了待ち）。それ以外 → 子（作業中）
3. **主が次にすること**: 待っている相手が主の子について、その子の理由を 1 行ずつ並べる。1 件も無ければ `主が次にすること: なし`
4. **出力は固定の列の表**（子・PR・ゲート・待ち・理由）と末尾の 1 行。LLM は呼ばない
5. **取得**: `gh` は PR 一覧 1 回（ラベル・チェック込み）と子 issue ごとに state と `blocked_by` を読む。失敗した子は `不明` にして残りは続け、最後に stderr へ失敗した子を出す。exit 0 は全員読めた、1 は引数の誤り、2 は一部の子が不明

## Risks / Trade-offs

- ラベルの意味を書き写すので、pr-review-gate がラベル名を変えるとずれる。bats でラベル名ごとの判定を固定して気づけるようにする
- 親が見ていない子の画面の中（実際の作業の進み具合）は出せない。出すのは記録・PR・issue から確かめられる範囲だけ
