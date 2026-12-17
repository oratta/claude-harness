# dev-workflow のエピックの子の見張りと返事

## 目的

エピックの親が `epic-dispatch.sh wait` で子を見張り、主が子のタブに戻って打たなくても、止まった子に返事や続きを送れるようにするための決まり。

## 壊してはいけない決まり

- 回している途中で足された子は、エピックの記録の行（`起動待ち（主の判断待ち）: #N`・`起動の承認: #N`・`親の判断: 子 #N を起動した`）を正本に、再開した親でも承認の行が無ければ起動しない。テスト: plugins/dev-workflow/tests/epic-added-child-record.bats「epic-loop.md checks the record and the approval on resume and before launch」
- 区切りの PR のマージ待ちの子は `mark split-wait <N> <PR の URL>` で、PR の URL と今の `turn_input` の組を記録に残す。ターンの送り手によらず書け、ターンの記録が無ければ `skipped <N> no-turn`、PR の URL でなければ使い方の誤り。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「mark split-wait: writes the PR URL and the current turn whoever sent the turn」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「mark split-wait: no turn yet is skipped, a URL that is not a PR is a usage error」
- `wait --watch-stopped` は、記録の組が今の組で PR がマージ済みのときだけ `split-merged <N>` を出し（stderr に `split-merged <N> <PR の URL>`）、記録を受領済みの止まりにして、その子を `stopped`・`owner-away` に出さない。そのあと `reply --as parent` は `not-stopped` にならず送れる。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「wait split-merged: a merged split PR of the current turn wakes the parent and reply --as parent is sent」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「wait split-merged: comes after done, stopped and owner-away, and a received stop is not repeated」
- マージ前（open・マージされずに閉じた）の PR では何も出さず記録を変えない。組が古いときは PR を読まない（`gh` を呼ばない）。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「wait split-merged: an open or unmerged split PR sends nothing and leaves the record」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「wait split-merged: a split wait of an older turn does not read the PR」
- `split-merged` の判定が拾う誤りは、マージされていない PR・別の子や別のリポジトリの PR（URL の repo が記録の repo と違う、または PR の head が子のブランチでない）・古い組で続きを送ること。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「wait split-merged: a PR of another repository or another branch is not taken」
- 印の無い子のマージ済みの `Refs` の PR では、`gh pr` を呼ばず、issue が open のあいだ枠を使い続け `closed` を出さない。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「launch: a child whose split PR alone is merged keeps its slot while the issue is open」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「wait: a child whose split PR alone is merged is not reported closed while the issue is open」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「wait: the final PR closing the child issue reports closed exactly once」
- 手順書は、エピックの子に `mark split-wait` と「マージしたら子のタブは放っておいてよい。親がマージを見て子に続きを送る」を、親に `split-merged` を受けたら `reply --as parent` で続きを送ることを書く。テスト: plugins/dev-workflow/tests/develop-skill.bats「pr split (#1958): loop end does not mark on a split PR merge and asks for the signal」 テスト: plugins/dev-workflow/tests/develop-skill.bats「split merged (#2011): the parent sends the go-on to the child on split-merged」
- 親の返事待ちの子は `状態: 主の返事待ち — …` で終え、別のエピックの親も含め、子へ指示を送るときは頭の印が付く `reply` を使い、手で打ち込まない（`reply --as parent` は本文の頭を `親エピック #<エピック> の判断（主の承認ではない）: ` にする）。そのターンの止まりは `stopped` になり、`reply` で送れる。テスト: plugins/dev-workflow/tests/develop-skill.bats「parent wait state line (#1953): a child waiting for the parent ends with the owner-wait state line」 テスト: plugins/dev-workflow/tests/develop-skill.bats「parent direct send (#1998): a direct send to the child terminal starts with the parent judgement head」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「parent-started waiting (#1953, #1998): a parent's reply or direct send ending in owner-wait is stopped and repliable」
- 主が子のタブに打ち込んだターンの止まりは `stopped` にせず、`owner-away` で知らせるだけにする。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「owner-started waiting (#1998): a turn the owner typed in the child tab is not stopped」
- 手順書は、主が子のタブで始めたターンの子を止まりとして扱わず・端末を閉じず・起動し直さないと書き、主が親のタブで答えた返事（`reply`）と `notify-closed` の完了の促しは、止まっていない子にも今の端末へ送ると書く。テスト: plugins/dev-workflow/tests/develop-skill.bats「epic-stop: step 8 takes the stop from the state record only and leaves owner-started turns alone (#1760)」 テスト: plugins/dev-workflow/tests/develop-skill.bats「reply-after-idle: the child table applies to recorded stops only and is read from the top (#1760)」
- エピックの目的や原則が推奨を決める止まりは、主の側の情報が要らない条件を満たすと読む。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「criteria: an epic's purpose or principle that decides the recommendation satisfies the no-owner-information condition」
- 止まっていない子への `notify-closed` の送信の失敗は `skipped <N> busy`（exit 0）で、止まっている子への失敗は `failed <N> <段>` のまま。どちらもエピックに投稿しない。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「notify-closed: a failing send to a child that is not stopped is skipped busy and nothing is posted」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「notify-closed: a failing send to a stopped child stays failed」
- `reply` は止まっていない子（主が子のタブに打ち込んで再開済み・owner-away の子・止まりの印が無く送り手が owner のターンで主の返事待ちになった子を含む）にも `skipped <N> not-stopped` で捨てず、起動し直さずに今の端末へ送り、送る段が失敗したら `skipped <N> busy`。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「reply: a resumed child still gets the answer in its own terminal, which is not closed」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「reply: a failing send to a resumed child is skipped busy and nothing is posted」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「reply: a child waiting for the owner in an owner-started turn (no stop mark) gets the parent's reply in its terminal」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「reply: a failing send to that owner-started child is skipped busy, sends nothing twice and closes nothing」
- `wait --resolve` は送る直前に再開された子（止まっていない子）には何も送らず判断も記録せず、`reply` のように今の端末へ送らない。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「wait --resolve: a child resumed just before the send gets nothing and no decision is recorded」
- `launch` と `reply` の起動し直しは、子のコピーの禁止の一覧を書き、起動コマンドに `EPIC_DENYLIST_FILE=` でそのパスを付ける。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「launch: writes the child's copy of the epic denylist and passes it as EPIC_DENYLIST_FILE」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「reply: relaunching the child rewrites its denylist copy and passes it as EPIC_DENYLIST_FILE」
- 別セッション方式の親は、子の `stopped` か `split-merged` で起こされたとき、子の PR の変更ファイルの名前かゲートの最新の仕分けのコメントで「この PR で直す」に回った指摘が子 issue の受け入れ条件と `## 触るファイル` の外にあれば、差分のコードを読まずに `範囲外:` で始まる返事で別 issue への切り出しを指示し、エピックに `範囲外の指示:` の行を残す。判断できないときは指示しない。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「epic-loop.md: the parent checks the scope and tells the child to split out」
- `launch` の重なり判定は、触るファイルの欄の `<番号>`・`<N>`・`<issue 番号>`・`<issue番号>` を、その欄を持つ子（候補も重なりの相手も）の issue 番号に先に置き換えてから、残りの `*`・`?`・`{`・`<` で後ろを切る。番号以外の置き場所は従来どおり切る。テスト: plugins/dev-workflow/tests/epic-dispatch.bats「launch overlap: an issue number placeholder is read as the child's own number (#2170)」 テスト: plugins/dev-workflow/tests/epic-dispatch.bats「launch overlap: a placeholder in the running peer's field is read as the peer's own number (#2170)」

## 守らないもの

- 子が `mark split-wait` に書く URL は子の申告で、偽の URL を書く子は守らない
- 親が見張っていないあいだにマージされた PR・子が止まる前にマージされた PR・主が子のタブに打ち込んだターンの `split_wait` は、続きを送ってよい入力として通す
- 親の範囲外の判定。入力は子の PR の変更ファイルの名前（`gh pr view --json files`）、ゲートの最新の仕分けのコメント（1 行目から先頭の `## ` を除いた文字列が `仕分け` で始まる最新の PR コメント）、子 issue の受け入れ条件と `## 触るファイル`（親が書いた本文）。拾いたい誤りは、範囲外のファイルの変更や範囲外の指摘の直しを子の PR に混ぜたまま進めること。触るファイルの中で起きる範囲外の変更（差分のコードを読まないため）、純粋な timeout か closed で起こされたときの広がり、まだ PR が無い子の広がり、触るファイルに無いが受け入れ条件を満たすのに要ると読めるファイル、1 行目が `仕分け` で始まらないゲートのコメントは通ることを許す。塞ぎ切ることを完了条件にしない
- 穴が見つかるたびに塞ぎ切ることは完了条件にしない

## 入口

- plugins/dev-workflow/scripts/epic-dispatch.sh
- plugins/dev-workflow/skills/develop/references/epic-stop.md
- plugins/dev-workflow/skills/develop/references/epic-child-stop.md
