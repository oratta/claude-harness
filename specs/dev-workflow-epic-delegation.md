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
- 主の環境の積み上げの一覧に当たっても parent-pass-criteria.md への照らしは外さず、一覧の行は「主の側の情報が要らない」の根拠にだけ使う（繰り返していない・CI の見張りのやり直しの上限の節はそのまま効き、リスクの許容が要る止まりは主に上げる）。一覧は委任で送らなかった止まりに、照らす直前の 1 か所（と pending-owner の復元）でだけ当てる。テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「epic-stop: a hit still goes through the pass criteria; the list line only grounds the no-owner-information condition」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「epic-stop: a listed kind is matched once, after delegation, right before the pass criteria, also on pending-owner」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「epic-stop: a second CI stop on the same PR, check and HEAD goes to the owner even when the kind is listed」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「epic-stop: a job-timeout escalated CI stop goes to the owner even when the kind is listed」
- 主の環境の一覧は環境変数 `DEV_WORKFLOW_STANDING_DELEGATION_FILE` で置き場を解決し、未設定や書き込み先が git の作業ツリーの中なら書かない。リポジトリには一覧のデータを置かない。テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「add: an unset location is not written anywhere and tells the parent to ask」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「add: a location inside a git work tree is refused, judged by the target path not the cwd」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「repository: only the script and the test are tracked, no data file」
- 主の会話ログで確かめた発言だけを積み、主の回答の記録や決まった返事が要る種類（PR のリスク許容・聖域の変更の承認・破壊的な git 操作の承認・PR のマージ待ち・PR トークン上限）は積まない。テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「add: kinds that need the owner's own answer or a fixed reply are refused」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「epic-delegation: the standing list is read from the env var, only located sayings are added, and refused kinds are named」
- 積んだ種類は別のエピックでも当たり、消した種類は再び外れて主に上がる。テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「match: a kind added in one epic hits for any epic, by the exact kind or the whole stop reason」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「remove: a removed kind misses again and goes back to the owner; an unknown id is exit 1」
- 有効な `聖域の委任:` の記録（主の発言か主の起動を確かめたもの）がある issue だけ、受け入れ条件どおりの聖域のファイルの変更で子・本体・親が止まらない。既存の「聖域の変更の承認の止まりは委任中も主に上がる」の文は残し、この除外は別に足す。テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「epic-delegation: the per-issue sanctuary record has fixed lines and is valid only when the owner's saying or launch is confirmed」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「sanctuary record issue: changes within the acceptance criteria do not stop the child, the main session or the parent」
- G はリスク宣言の前に聖域のファイルを受け入れ条件と突き合わせ、外側の差分は `原因: 聖域の範囲の外側` で不合格にする。主が止まりで個別に許したファイルは外側のまま保留に落とし、親のマージの印には効かせない。テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「sanctuary record issue: the gate checks sanctuary files against the acceptance criteria before the risk declaration」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「sanctuary record issue: a sanctuary change beyond the acceptance criteria fails the gate」 テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「parent merge: the parent passes a checked sanctuary record to the decider as a fenced section the scope names」
- 有効な `聖域の委任:` の記録が無い issue では、聖域の変更は今までどおり主に上がる。テスト: plugins/dev-workflow/tests/owner-standing-delegation.bats「sanctuary record issue: without a valid record a sanctuary change still goes to the owner」

## 守らないもの

- 禁止の一覧の当てはめ。入力は子の停止の記録の `止まった理由:`・`推奨:`・`受け入れるリスク:`、PR のリスク宣言、PR の変更ファイルで、子が書き親が読む。拾いたい誤りは、禁止の一覧に当たる止まりやマージ待ちを親が決めて送ること。子の記録に書かれず実行の段で初めて出る禁止の操作（hook とゲートに任せる）と、子が禁止の操作を記録に書き落とした止まりは通ることを許す。穴を塞ぎ切ることを完了条件にしない
- stop-judge.sh の歯止め。入力は子の停止の記録の `止まった理由:`（子が書く）で、拾いたい誤りは `PR のリスク許容: ` で始まる止まりを自動の判断が通すこと。マージ前に起動した子が自由文で書いた記録、子が接頭辞を書き忘れた記録、停止の記録を残さずに止まった子は通ることを許す（リスク許容の止まりは今の基準でもモデルが本来通さず、歯止めはモデルが基準を外したときの備え）。穴を塞ぎ切ることを完了条件にしない
- 積み上げの `add` の断り。入力は親が書く `--kind`・`--said`・`--where` と置き場の環境変数で、拾いたい誤りは、主の回答の記録や決まった返事が要る種類・禁止の一覧に当たる種類を積むこと、リポジトリの中に一覧を作ること、主の会話ログで確かめていない発言を積むこと。親が確かめた発言の要約で種類を取り違えたもの、断る 5 種類の表記ゆれ、シンボリックリンクで作業ツリーの外に見える置き場は通ることを許す。穴を塞ぎ切ることを完了条件にしない
- 積み上げの `match` の種類の一致。入力は子が書く `止まった理由:` で、拾いたい誤りは、主が積んでいない種類の止まりを親が決めること。子が接頭辞を書き違えて外れた止まりと、別の種類の接頭辞を書き間違えて当たった止まりは通ることを許す。穴を塞ぎ切ることを完了条件にしない
- `聖域の委任:` の記録の有効性。入力は主のアカウントで投稿される issue のコメントと同じ PC の会話ログで、拾いたい誤りは、主が委任していない issue で聖域のロックが外れること。確認を経た記録の写し間違い（範囲が狭まる側）と、主の起動の入力の受け入れ条件の読み違いは通ることを許す。穴を塞ぎ切ることを完了条件にしない
- G の聖域の範囲の判定。入力は PR の差分と受け入れ条件・触るファイルで、拾いたい誤りは、受け入れ条件の外の聖域の差分が通ること。受け入れ条件の文が広く書かれていて内側と読める差分は通ることを許す。穴を塞ぎ切ることを完了条件にしない

## 入口

- plugins/dev-workflow/skills/develop/references/epic-delegation.md
- plugins/dev-workflow/scripts/stop-judge.sh
- plugins/dev-workflow/scripts/owner-standing-delegation.sh
