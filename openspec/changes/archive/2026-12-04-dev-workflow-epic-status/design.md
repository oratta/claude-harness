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
- 単一リポジトリのエピックだけを扱う。別リポジトリの子（`<owner>/<repo>#<N>` の子、記録の `repo` がエピックと違う子）は拾わない
- 子が `mark resumed` を書かずに会話ログだけで進んだ状態の検知。記録の値のまま出す（会話ログは `child-log` で別に読む）

## 前提

- エピックのリポジトリは、親のワークツリーの origin から `es_epic_repo` で読む。読めなければ使い方と理由を出して exit 1
- `gh`・`jq` が PATH にあること。無ければ exit 1
- 既存の状態表（`dev-workflow-develop` の「状態表は全部の子と親自身を決まった列で並べる」と「別セッション方式の親は表を書く前に子の会話ログの末尾を読む」）は置き換えない。このスクリプトの出力は状態表のステータス・確認内容の材料で、`child-log` は従来どおり読み、食い違えば会話ログを優先する

## Decisions

1. **子の一覧**: エピックの記録の置き場（`$EPIC_STATE_ROOT/<owner>.<repo>-<エピック番号>/`）の記録と、sub-issue（`gh api --paginate repos/<repo>/issues/<E>/sub_issues`。`repository_url` がエピックと同じリポジトリのものだけ）の和集合。sub-issue が 1 件も無いか取得に失敗したときだけ、エピック本文の表の行（`|` で始まる行）とチェックリスト行（`- [ ]` / `- [x]`）にある `#<N>` を足す（`<owner>/<repo>#<N>` の別リポジトリの参照は除く）。実在のエピックでは本文の表に子でない元 issue の番号が並び、子は sub-issue に入っているので、sub-issue があれば本文は使わない（`references/epic-multirepo.md` の子の一覧の決め方と同じく sub-issue を先に見る）。起動前の子（記録なし）も出せるようにするため和集合にする
2. **子と PR の結び付け**: PR は `gh pr list --state all --limit 200` を 1 回で読む。PR 本文で最初に現れる `Closes|Fixes|Refs #N`（大文字小文字不問。spec-reviewer.md「PR から元 issue を解決する規則」と同じ）の N が子の番号の PR をその子の PR とする。同じ子に PR が複数あれば open を優先し、open が無ければ最新のマージ済み、それも無ければ最新の closed を選ぶ
3. **待っている相手の決め方**（上から最初に当たったもの）:
   - 子の issue が閉じている、または PR がマージ済み → なし（完了）
   - PR か issue に `needs-approval` → 主
   - 記録の stop が `stopped-seen` で `told_uuid` が空でなく `stop_uuid` と同じ（親が主に伝え済み）→ 主
   - 記録の stop が `stopped` / `stopped-seen`（伝え済みでない）で、`blocked_by` に open の issue がある → 子（依存先 #X の完了待ち）
   - 記録の stop が `stopped` / `stopped-seen`（上のどれでもない）→ 親（止まりを親が受けて捌いている）
   - PR が open で、チェックに実行中のもの、または結論が SUCCESS・NEUTRAL・SKIPPED 以外のもの（CANCELLED・ACTION_REQUIRED・STALE を含む）がある → CI（`agent-review:passed` が付いていても。CI が通るまで親は判断できない。分類は `scripts/pr-state.sh` の verdict と同じ）
   - PR が open で `agent-review:passed` があり未マージ（上に当たらない。チェックが無いときを含む）→ 親（`parent-merge-approved` もあれば理由を「自動マージの処理待ち」、無ければ「マージ判断」）
   - PR が open で `agent-review:failed` → 子（ゲート不合格・修正中）
   - PR が open でそれ以外（`passed` が無い）→ 子（ゲート中）
   - PR が無く `blocked_by` に open の issue がある → 子（依存先 #X の完了待ち）
   - それ以外 → 子（作業中）
4. **主が次にすること**: 待っている相手が主の子について、その子の理由を 1 行ずつ並べる。1 件も無ければ `主が次にすること: なし`
5. **出力は固定の列の表**（子・PR・ゲート・待ち・理由）と末尾の 1 行。LLM は呼ばない
6. **取得**: `gh` はエピックの sub-issue（無いか読めなければ本文も）、PR 一覧 1 回（`--state all --limit 200`、ラベル・チェック・本文込み）と、子 issue ごとに state と `blocked_by` を読む。失敗した子は `不明` にして残りは続け、最後に stderr へ失敗した子を出す。exit 0 は全員読めた、1 は引数の誤りと前提の欠け、2 は一部が不明

## Risks / Trade-offs

- ラベルの意味を書き写すので、pr-review-gate がラベル名を変えるとずれる。bats でラベル名ごとの判定を固定して気づけるようにする
- 親が見ていない子の画面の中（実際の作業の進み具合）は出せない。出すのは記録・PR・issue から確かめられる範囲だけ
