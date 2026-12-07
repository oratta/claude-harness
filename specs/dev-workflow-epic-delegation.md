# dev-workflow のエピックの委任（禁止の一覧）

## 目的

主がエピックの止まりや判断を全体として親に任せたとき、親が禁止の一覧に当たらない止まりを主に上げずに決め、禁止の一覧に当たるものだけを主に上げるための決まり。古い形の委任と、自動の判断（stop-judge.sh）の歯止めもここで守る。

## 壊してはいけない決まり

- 禁止の一覧は 6 項目（本番に影響する操作・お金が動く操作・主の名義で外へ出す操作・取り消せない操作・主の手でしかできない操作・聖域の変更）で、当たるか判断できないときは当たる側に読む。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist record: the six items keep the epic's wording and unclear cases count as hits」
- 禁止の一覧の 6 項目めの聖域は今の聖域の列挙（`CLAUDE.md`・`rules/`・hooks・権限設定・常時注入の予算ファイルなど。パスの正本は auto-merge 設定の `SACRED` の全体）のまま読み、禁止の一覧の委任の手順書で聖域を狭めない。聖域の変更の承認の止まりは委任中も主に上がる。範囲の変更は #2021 の範囲。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist sanctuary: item 6 reads the current sanctuary list, whole SACRED with CLAUDE.md and rules」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「epic-stop: under a denylist delegation, sanctuary-change approval stops go to the owner」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「sanctuary lists in the four files keep main's wording」
- 秘密情報の値を作業中のリポジトリの issue・PR・コメントに書く操作は、主の名義で外へ出す操作の除外に入らず、取り消せない操作（秘密情報を人前に出す）に当たる。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist record: the six items keep the epic's wording and unclear cases count as hits」
- 禁止の一覧に当たる止まりやマージ待ちは、委任の種類によらず親が決めず主に上げる。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist: which stops the parent decides and which go to the owner」
- 開いたエピックの最新の `主の委任:` が `リスク許容` か `論点なしの止まり` なら、読み替えず書かれた範囲の止まりにだけ効かせる。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「denylist: decided in a separate paragraph and old records keep their written scope」
- 子は PR のリスク許容で記録を残す止まりの `止まった理由:` を `PR のリスク許容: ` で始める。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「child stop: risk-tolerance stops prefix the reason and the old sentence is kept」
- `止まった理由:` が `PR のリスク許容: ` で始まる記録に、モデルが `判断: 通す` か `判断: 親が動く` を出しても、stop-judge.sh は委任の有無によらず exit 1 で何も出さない。接頭辞の無い記録はモデルの判断を今までどおり出す。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「stop-judge (#2009): a risk-tolerance prefixed stop is not passed」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「stop-judge (#2009): a risk-tolerance prefixed stop is not turned into a parent action」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「stop-judge (#2009): a CRLF risk-tolerance prefixed stop is not passed either」 テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「stop-judge (#2009): records without the prefix keep the model's pass」
- エピックの目的や原則が推奨を決める止まりは、主の側の情報が要らない条件を満たすと読む。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「criteria: an epic's purpose or principle that decides the recommendation satisfies the no-owner-information condition」

## 守らないもの

- 禁止の一覧の当てはめ。入力は子の停止の記録の `止まった理由:`・`推奨:`・`受け入れるリスク:`、PR のリスク宣言、PR の変更ファイルで、子が書き親が読む。拾いたい誤りは、禁止の一覧に当たる止まりやマージ待ちを親が決めて送ること。子の記録に書かれず実行の段で初めて出る禁止の操作（hook とゲートに任せる）と、子が禁止の操作を記録に書き落とした止まりは通ることを許す。穴を塞ぎ切ることを完了条件にしない
- stop-judge.sh の歯止め。入力は子の停止の記録の `止まった理由:`（子が書く）で、拾いたい誤りは `PR のリスク許容: ` で始まる止まりを自動の判断が通すこと。マージ前に起動した子が自由文で書いた記録、子が接頭辞を書き忘れた記録、停止の記録を残さずに止まった子は通ることを許す（リスク許容の止まりは今の基準でもモデルが本来通さず、歯止めはモデルが基準を外したときの備え）。穴を塞ぎ切ることを完了条件にしない

## 入口

- plugins/dev-workflow/skills/develop/references/epic-delegation.md
- plugins/dev-workflow/scripts/stop-judge.sh
