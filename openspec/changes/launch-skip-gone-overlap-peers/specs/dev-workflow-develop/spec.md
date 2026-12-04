## MODIFIED Requirements

### Requirement: launch の重なりの判定の守備範囲

`launch` の重なりの判定の要件（下の 8 つ）の入力は、人・本体・issueify が書いた子 issue の本文の欄、状態の記録、記録の worktree の git の差分、`dependencies/blocked_by` とする（MUST）。拾う誤りは、同じファイルを変える予定の子を同時に起動すること、読めない子を同じリポジトリの子と同時に起動すること、後回しの理由が出力に出ないこと、候補を待つ相手を理由に候補が起動できなくなること、作業を続けられない子（worktree が消えた子）や欄の無い子の記録が残るだけで同じリポジトリの候補が起動できなくなることである。下の Scenario の入力は通してよく、すり抜ける入力が見つかるたびに塞ぐことは完了条件にしない。dev-workflow-develop と dev-workflow-epic-state の `launch` を実行するすべての Scenario の子は、特に書かないかぎり、欄が読めて互いに重ならないものとする。

#### Scenario: 通してよい入力
- **WHEN** 別の親ワークツリーの子、読めない記録の子、記録の無い起動部品のワークツリー、未 commit の変更、欄に無い変更、起動後に書き換えられた欄、空白を含むパス、拡張子の無い裸のファイル名、パスの形をした別の語（`2.1` など）、間接の依存、要件「触る予定のファイルは子 issue の触るファイルの欄から読む」の読み方に合わない書き方の欄（題名が「触るファイル」「触る範囲」で始まらないなど）、記録とは別の場所へ動かした worktree の子、外部ディスクの外れなどで一時的にディレクトリが見えない worktree の子、欄の無い相手のまだ commit していない変更とこれから触るファイルのどれかがある
- **THEN** それだけを理由に重なりを見落とすか余分に後回しにすることを許す

#### Scenario: 広い記載で後回しが増える
- **WHEN** 欄に広いディレクトリか、多くの場所にある裸のファイル名がある
- **THEN** 後回しが増えることを許す

### Requirement: 重なりの相手は状態の記録で決める

重なりの相手は、全エピックを横断して、`parent_worktree` が今のワークツリーで、`status` が `done` でなく、`worktree` が空でなく、issue の state が `closed` でない記録の子とする（MUST。state を読めない子と、止まった印のある子を含み、判定する子自身の記録は除く）。ただし、記録の `worktree` のディレクトリが無い子は相手にしてはならない（MUST NOT。worktree が無い子は作業を続けられず、記録だけが残ったものだから）。そのとき、その子の欄も差分も読まず、stderr に `the worktree of <子> is gone` で始まり、worktree のパスと、記録を消すコマンド `epic-dispatch.sh reap <owner>/<repo>#<番号>`（記録の `child` の値。エピックと同じリポジトリの子も番号だけにしない）を含む 1 行を出す（MUST。`<子>` は `deferred` の行の相手と同じ書き方）。この子は、すでに並列の子どうしの重なりの知らせでも比べない（MUST）。`launch` はこの記録を消さない（MUST NOT。消すのは `reap`）。枠を使う子の数え方は変えない（MUST。worktree のディレクトリが無い子も、今までどおり枠に数える）。読めない記録・記録の無い起動部品のワークツリー・別の親ワークツリーが起動した子とは比べない。既存の手順の「動いている子」の意味は変えない。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: 止まっている子とマージ待ちの子も相手にする
- **WHEN** 予定が候補と重なる子の記録が、`status` が `running` か `waiting`、`stop` が空・`stopped`・`stopped-seen`・`resumed` のいずれかで、issue が open である
- **THEN** どの場合も候補は後回しになる

#### Scenario: 相手が閉じたあとの launch で起動する
- **WHEN** 重なりで後回しにした子を、相手の issue が `closed` になってから再び `launch` に渡す
- **THEN** `launched <N>` になる

#### Scenario: この回に worktree を埋めた子も相手にする
- **WHEN** 子 12 の記録の `worktree` が空で、Orca の一覧にそのワークツリーが 1 つあり、issue 12 が open で、予定が重なる子 12・13 で `launch 1122 12 13` を実行する
- **THEN** stdout は `skipped 12` と `deferred 13 overlap 12=<パス>` の 2 行

#### Scenario: 別の親ワークツリーの子とは比べない
- **WHEN** 予定が重なる子の記録の `parent_worktree` が別のワークツリーである
- **THEN** 重なりでは後回しにならない

#### Scenario: worktree が消えた子は相手にしない
- **WHEN** エピック `oratta/claude-harness#400` の子 11 の記録の `worktree` のディレクトリが無く、issue 11 が open で、子 11 の本文に欄が無いか、予定が候補 12 と重なる状態で `launch 400 12` を実行する
- **THEN** stdout は `launched 12`、stderr に `the worktree of 11 is gone` で始まり、子 11 の worktree のパスと `epic-dispatch.sh reap oratta/claude-harness#11` を含む行が出て、子 11 の記録は残り、子 11 の worktree に git を呼ばない

#### Scenario: 別のリポジトリの子の片付けのコマンドは owner と repo を付けて書く
- **WHEN** 別リポジトリ `o/r` の子 11 の記録の `worktree` のディレクトリが無く、issue が open で、予定が候補 `o/r#12` と重なる状態で `launch 400 o/r#12` を実行する
- **THEN** stdout は `launched o/r#12`、stderr に `the worktree of o/r#11 is gone` で始まり `epic-dispatch.sh reap o/r#11` を含む行が出る

#### Scenario: worktree が消えた子だけが残っていれば欄の無い候補も起動する
- **WHEN** 同じリポジトリの記録が worktree のディレクトリが無い子 11 だけで、欄の無い子 12 を `launch 400 12` で渡す
- **THEN** stdout は `launched 12`

#### Scenario: worktree が消えた子も枠には数える
- **WHEN** 上限 1 で、worktree のディレクトリが無く issue が open の子 11 の記録がある状態で、欄の読める子 12 を `launch 400 12` で渡す
- **THEN** stdout は `deferred 12`（上限の後回し）

### Requirement: 重なりの相手のブランチの差分も触るファイルに数える

`launch` は、重なりの相手の触るファイルに、記録の `worktree` の `origin/<記録の base>...HEAD` で変わったファイル（commit 済みの分。名前の変更は変更前と変更後の両方）を加えなければならない（MUST）。git が失敗した子は、読めない子とする（MUST）。そのとき stderr に、その子と worktree のパスを書いた `could not diff the worktree of` の行を出す（MUST）。記録の相手のうち欄の無い子（要件「触る予定のファイルは子 issue の触るファイルの欄から読む」でパスが 1 つも取れないか本文を取れない子）は、差分を読めれば読めない子とせず、差分だけを触るファイルとして比べる（MUST。欄の無い子の記録が残るだけで、欄の読める候補が全部止まらないため）。そのとき stderr に `could not read the touched files of <子>` で始まり `comparing its committed changes only` を含む 1 行を出す（MUST）。同じ回にワークツリーを作った欄の無い子は、差分を読まないので、今までどおり読めない子とする（MUST）。未 commit の変更は見ない。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: 予定外のファイルへ広がった子を差分で拾う
- **WHEN** 重なりの相手 11 の予定に無い `b/y.sh` が子 11 の差分にあり、候補 12 の予定が `b/y.sh` を含む
- **THEN** stdout は `deferred 12 overlap 11=b/y.sh`

#### Scenario: 差分を取れない子は読めない子とする
- **WHEN** 重なりの相手 11 の worktree で git が失敗し、同じリポジトリの候補 12 の予定が読める
- **THEN** stdout は `deferred 12 overlap 11=(unreadable)` で、stderr に子 11 と worktree のパスを含む `could not diff the worktree of` の行が出る

#### Scenario: 欄の無い相手は差分だけで比べる
- **WHEN** 重なりの相手 11（worktree はある）の本文に欄が無く、子 11 の差分が `a/x.sh` で、欄の読める候補 12 を `launch 400 12` で渡す
- **THEN** 候補 12 の予定が `a/x.sh` を含めば stdout は `deferred 12 overlap 11=a/x.sh`、含まなければ `launched 12`（子 11 の差分が空のときも `launched 12`）。どちらも stderr に `could not read the touched files of 11` で始まり `comparing its committed changes only` を含む行が出る

#### Scenario: 欄も差分も読めない相手は読めない子とする
- **WHEN** 重なりの相手 11 の本文に欄が無く、子 11 の worktree で git が失敗する状態で、欄の読める候補 12 を `launch 400 12` で渡す
- **THEN** stdout は `deferred 12 overlap 11=(unreadable)`

### Requirement: 触る予定のファイルは子 issue の触るファイルの欄から読む

`launch` は、子 issue の本文の、題名が「触るファイル」か「触る範囲」で始まる見出し（階層 1〜6）から、同じか上の階層の次の見出しまでを欄として、複数あれば合わせて読まなければならない（MUST）。バッククォートの中は空白で区切り、外は空白・「、」「・」「,」「。」・括弧で区切る。URL・`owner/repo#N`・`/` か `~` で始まる語は先に除く（MUST）。行番号・`#` 以降・先頭の `./`・末尾の `/` を落とし、`*`・`?`・`{`・`<` を含む成分から後ろを切ったあと、末尾が「.」と英数字 1〜8 文字の語と、バッククォートの中で切る前に `/` を含んでいた語をパスとする（MUST）。パスが 1 つも取れないか本文を取れない子は、欄の無い子とし、stderr にその子を書いた `could not read the touched files of` で始まる行を出す（MUST）。欄の無い候補と、同じ回にワークツリーを作った欄の無い子は読めない子とする（MUST）。記録の相手のうち欄の無い子の扱いは要件「重なりの相手のブランチの差分も触るファイルに数える」のとおり。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: 書式の違う欄を読む
- **WHEN** 欄が `## 触るファイル`・`### 触る範囲（推定）`・`## 触るファイル・関数` のどれかで、中に `` `a/x.sh:10-20` ``、`b/y.md`、`` `c/*.json` `` がある
- **THEN** 予定は `a/x.sh`・`b/y.md`・`c` である

#### Scenario: バッククォートの外は区切って読む
- **WHEN** 欄に `epic.md・epic-loop.md、a/x.sh（新規）` とバッククォート無しで書かれている
- **THEN** 予定は `epic.md`・`epic-loop.md`・`a/x.sh` である

#### Scenario: パスでない語は拾わない
- **WHEN** 欄に `https://example.com/a.md`、`oratta/claude-harness#1853`、`` `/develop` `` だけがある
- **THEN** その子は読めない子になる

#### Scenario: 次の見出しから先は欄に入れない
- **WHEN** `## 触るファイル` のあとの `## 受け入れ条件` に `` `z/w.sh` `` がある
- **THEN** 予定に `z/w.sh` は入らない

### Requirement: 触る予定のファイルが読めない子は同じリポジトリの子と同時に動かさない

`launch` は、候補が読めない子で、同じリポジトリに重なりの相手がいれば、起動せずに `deferred <N> files-unreadable <相手>…` の 1 行を出さなければならない（MUST。相手が欄の無い記録の子でも、worktree があれば相手に数える）。いなければ起動し、そのあとの同じ回の同じリポジトリの子を、相手が読めない重なりとして後回しにする（MUST）。次の回からは、その子は記録の相手として、要件「重なりの相手のブランチの差分も触るファイルに数える」のとおり差分で比べる。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: ほかの子が動いている間は起動しない
- **WHEN** 同じリポジトリの子 11 が動いている状態で、欄の無い子 12 を `launch 400 12` で渡す
- **THEN** stdout は `deferred 12 files-unreadable 11` で、ワークツリーは作られず、exit 0

#### Scenario: 重なりの相手がいなければ単独で起動する
- **WHEN** 重なりの相手がいない状態で、欄の無い子 11 と予定の読める子 12 を `launch 400 11 12` で渡す
- **THEN** stdout は `launched 11` と `deferred 12 overlap 11=(unreadable)` の 2 行

### Requirement: エピックの手順書は触るファイルの欄を必須にし、重なりの後回しの扱いを定める

`references/epic.md` は、エピックの子 issue に `## 触るファイル` の欄を必須とし、repo 相対の実パス（ワイルドカードや広いディレクトリでない）で書くことを定めなければならない（MUST）。`references/epic-loop.md` の手順 1 は、これから渡す子と重なりの相手のうち、欄が無いか読めないものの issue に、欄を書き足してから `launch` に渡すこと（欄の無い相手は差分だけで比べられるので、予定のファイルまで比べたいときに書き足す）、差分を読めない相手は、欄では解けないので、パスを添えて主に報告すること、worktree が消えた相手（stderr に `the worktree of <相手> is gone` の行が出る）は比べられないので、欄の書き足しも主への報告もせず、その行の `reap <owner>/<repo>#<番号>` で記録を消すこと、相手が候補を間接に待っているときは、親が直接の依存を張ってから渡し直すこと、`overlap between running children` の行を受けても子を止めないことを定めなければならない（MUST）。状態表の規定は、後回しの子を `未起動（#N と <ファイル> が重なる）` と書き、相手が主の返事待ちのときだけ括弧の中の末尾に `。#N は主の返事待ち`、依存待ちのときだけ `。#N は依存待ち` を足すことを定める（MUST）。`tests/develop-skill.bats` でこれらの記述を確かめる（MUST）。

#### Scenario: 必須化と後回しの扱いが手順書にある
- **WHEN** `references/epic.md` の「作り方」と `references/epic-loop.md` の手順 1・状態表の規定を読む
- **THEN** 欄の必須・実パスの書き方・書き足してから渡すこと・差分を読めない相手を主に報告すること・worktree が消えた相手は `reap` で記録を消すこと・間接の依存を直接に張ること・並列の重なりで止めないこと・主の返事待ちか依存待ちの相手を載せる書き方がある
