# dev-workflow のエピックの委任（禁止の一覧）

## 目的

主がエピックの止まりや判断を全体として親に任せたとき、親が禁止の一覧に当たらない止まりを主に上げずに決め、禁止の一覧に当たるものだけを主に上げるための決まり。古い形の委任と、自動の判断（stop-judge.sh）の歯止めもここで守る。

## 壊してはいけない決まり

- 禁止の一覧は 6 項目（本番に影響する操作・お金が動く操作・主の名義で外へ出す操作・取り消せない操作・主の手でしかできない操作・聖域の変更）で、当たるか判断できないときは当たる側に読む。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist record: the six items keep the epic's wording and unclear cases count as hits」
- 禁止の一覧の 6 項目めの聖域は今の聖域の列挙（エージェントの権限とマージの条件を決めるファイル。パスの正本は auto-merge 設定の `SACRED` の全体）のまま読み、禁止の一覧の委任の手順書で聖域を狭めも広げもしない。聖域の変更の承認の止まりは委任中も主に上がる。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist sanctuary: item 6 reads the current sanctuary list, the whole SACRED, neither narrowed nor widened」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「epic-stop: under a denylist delegation, sanctuary-change approval stops go to the owner」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「sanctuary lists in the four files keep main's wording」
- 秘密情報の値を作業中のリポジトリの issue・PR・コメントに書く操作は、主の名義で外へ出す操作の除外に入らず、取り消せない操作（秘密情報を人前に出す）に当たる。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist record: the six items keep the epic's wording and unclear cases count as hits」
- 禁止の一覧に当たる止まりやマージ待ちは、委任の種類によらず親が決めず主に上げる。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist: which stops the parent decides and which go to the owner」
- 開いたエピックの最新の `主の委任:` が `リスク許容` か `論点なしの止まり` なら、読み替えず書かれた範囲の止まりにだけ効かせる。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist: decided in a separate paragraph and old records keep their written scope」
- 子は PR のリスク許容で記録を残す止まりの `止まった理由:` を `PR のリスク許容: ` で始める。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「child stop: risk-tolerance stops prefix the reason and the old sentence is kept」
- `止まった理由:` が `PR のリスク許容: ` で始まる記録に、モデルが `判断: 通す` か `判断: 親が動く` を出しても、stop-judge.sh は委任の有無によらず exit 1 で何も出さない。接頭辞の無い記録はモデルの判断を今までどおり出す。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「stop-judge (#2009): a risk-tolerance prefixed stop is not passed」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「stop-judge (#2009): a risk-tolerance prefixed stop is not turned into a parent action」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「stop-judge (#2009): a CRLF risk-tolerance prefixed stop is not passed either」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「stop-judge (#2009): records without the prefix keep the model's pass」
- エピックの目的や原則が推奨を決める止まりは、主の側の情報が要らない条件を満たすと読む。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「criteria: an epic's purpose or principle that decides the recommendation satisfies the no-owner-information condition」
- 委任中（最新の有効な `主の委任: 禁止の一覧`）の PR トークン上限の止まりは、権限の照らし (a)(b) を使わず、1 回目は子の合計の見込みで、2 回目以降（子の記録先に `委任:` の行を持つ上限のコメントがある子）は親の見積もり直しの 6 行の記録を残して決める。`epic-cap-raise.sh --delegated` は、共有枠モードが depleted か導出できないとき、見込みが今の上限と今の合計の大きいほう以下のとき、委任していないか委任の URL が違うときは何も書かず exit 3 で広げない。テスト: plugins/dev-workflow/tests/epic-token-raise-delegated.bats「first raise under the delegation: posts the 6-line cap from the child's estimate, re-measures and removes the label」 テスト: plugins/dev-workflow/tests/epic-token-raise-delegated.bats「second stop, continue: records the re-estimate on the epic, then raises」 テスト: plugins/dev-workflow/tests/epic-token-raise-delegated.bats「an estimate not above the larger of the current cap and the current total writes nothing and exits 3」 テスト: plugins/dev-workflow/tests/epic-token-raise-delegated.bats「depleted: the first raise and the second continue write nothing and exit 3」 テスト: plugins/dev-workflow/tests/epic-token-raise-delegated.bats「cannot derive the shared mode (usage_view.py missing): writes nothing and exits 3 even with an explicit ok」 テスト: plugins/dev-workflow/tests/epic-token-raise-delegated.bats「--delegated without a valid latest denylist delegation writes nothing and exits 3」 テスト: plugins/dev-workflow/tests/epic-token-raise-delegated.bats「not delegated: without --delegated the authority ceiling still sends it to the owner」

## 守らないもの

- 禁止の一覧の当てはめ。入力は子の停止の記録の `止まった理由:`・`推奨:`・`受け入れるリスク:`、PR のリスク宣言、PR の変更ファイルで、子が書き親が読む。拾いたい誤りは、禁止の一覧に当たる止まりやマージ待ちを親が決めて送ること。子の記録に書かれず実行の段で初めて出る禁止の操作（hook とゲートに任せる）と、子が禁止の操作を記録に書き落とした止まりは通ることを許す。穴を塞ぎ切ることを完了条件にしない
- stop-judge.sh の歯止め。入力は子の停止の記録の `止まった理由:`（子が書く）で、拾いたい誤りは `PR のリスク許容: ` で始まる止まりを自動の判断が通すこと。マージ前に起動した子が自由文で書いた記録、子が接頭辞を書き忘れた記録、停止の記録を残さずに止まった子は通ることを許す（リスク許容の止まりは今の基準でもモデルが本来通さず、歯止めはモデルが基準を外したときの備え）。穴を塞ぎ切ることを完了条件にしない
- `epic-cap-raise.sh --delegated` の検査。入力は親が渡す `--delegated` の URL・`--estimate`・`--decision`・`--remaining`・`--reason`、エピックと子 issue のコメント、共有枠モード（環境変数と `usage_view.py`）で、親は協力的だが委任していないのに呼ぶ・取り消し後に呼ぶ・別の記録の URL を渡す・2 回目以降を 1 回目として呼ぶ前提で扱う。拾いたい誤りは、委任が最新でない・種類か URL が違うのに広げること、depleted か導出できないときに広げること、2 回目以降に見積もり直しの記録なしで広げること、今の上限か今の合計以下の値を書くこと。スクリプトが見ない委任の有効条件（1〜5 行目の定型、`lastEditedAt`、エピックが開いているか、`委任の確認の場所:` の行。親が確かめる）と、親の見込みと理由の中身の妥当性は通ることを許す。穴を塞ぎ切ることを完了条件にしない

## 入口

- plugins/dev-workflow/skills/develop/references/epic-delegation.md
- plugins/dev-workflow/scripts/stop-judge.sh
- plugins/dev-workflow/scripts/epic-cap-raise.sh
- plugins/dev-workflow/skills/develop/references/pr-token-delegated.md
