## ADDED Requirements

### Requirement: launch の重なりの判定の守備範囲

`launch` の重なりの判定の要件（下の 8 つ）の入力は、人・本体・issueify が書いた子 issue の本文の欄、状態の記録、記録の worktree の git の差分、`dependencies/blocked_by` とする（MUST）。拾う誤りは、同じファイルを変える予定の子を同時に起動すること、読めない子を同じリポジトリの子と同時に起動すること、後回しの理由が出力に出ないこと、候補を待つ相手を理由に候補が起動できなくなることである。下の Scenario の入力は通してよく、すり抜ける入力が見つかるたびに塞ぐことは完了条件にしない。dev-workflow-develop と dev-workflow-epic-state の `launch` を実行するすべての Scenario の子は、特に書かないかぎり、欄が読めて互いに重ならないものとする。

#### Scenario: 通してよい入力
- **WHEN** 別の親ワークツリーの子、読めない記録の子、記録の無い起動部品のワークツリー、未 commit の変更、欄に無い変更、起動後に書き換えられた欄、空白を含むパス、拡張子の無い裸のファイル名、パスの形をした別の語（`2.1` など）、間接の依存、要件「触る予定のファイルは子 issue の触るファイルの欄から読む」の読み方に合わない書き方の欄（題名が「触るファイル」「触る範囲」で始まらないなど）のどれかがある
- **THEN** それだけを理由に重なりを見落とすか余分に後回しにすることを許す

#### Scenario: 広い記載で後回しが増える
- **WHEN** 欄に広いディレクトリか、多くの場所にある裸のファイル名がある
- **THEN** 後回しが増えることを許す

### Requirement: launch は触る予定のファイルが重なる子を後回しにする

`launch` は、`skipped` にも `failed`（別リポジトリの解決の失敗を含む）にもならなかった子ごとに、空き枠の判定の前に、その子の触る予定のファイルを、同じリポジトリの重なりの相手（同じ回にワークツリーまで作れた子を含む）の予定と差分に突き合わせなければならない（MUST。同じ回の子は予定だけ）。重なれば新しい枠・記録・注意書きを使わず、`deferred <N> overlap <相手>=<候補側のパス>,… …` の 1 行を出す（MUST）。相手が読めないときは `<相手>=(unreadable)` とする。`<相手>` は、エピックと同じリポジトリの子は番号、別のリポジトリの子は `<owner>/<repo>#<番号>` と書く（MUST）。重なりの後回しは終了コードに影響しない（MUST）。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: 重なりの相手と同じファイルを触る予定の子を後回しにする
- **WHEN** 重なりの相手 11 と候補 12 の予定がどちらも `a/x.sh` を含む状態で `launch 400 12` を実行する
- **THEN** stdout は `deferred 12 overlap 11=a/x.sh`、子 12 のワークツリーも記録も注意書きも作られず、exit 0

#### Scenario: 同じ回に渡した子どうしは先の子だけを起動する
- **WHEN** 予定が重なる子 11・12 で `launch 400 11 12` を実行する
- **THEN** stdout は `launched 11` と `deferred 12 overlap 11=<パス>` の 2 行

#### Scenario: 別のリポジトリの相手は owner と repo を付けて書く
- **WHEN** 同じ別リポジトリ `o/r` の子 11 と 12 の予定が重なり、子 11 が重なりの相手である状態で `launch 400 o/r#12` を実行する
- **THEN** stdout は `deferred o/r#12 overlap o/r#11=<パス>`

#### Scenario: 後回しにした子と作れなかった子は相手にしない
- **WHEN** 先の子が後回しになったか、ワークツリーの作成に失敗したあとで、その子とだけ重なる子を判定する
- **THEN** 重なりでは後回しにならない

#### Scenario: 重ならない子は今までどおり起動する
- **WHEN** 重なりの相手 11 と予定も差分も重ならない子 12 で `launch 400 12` を実行する
- **THEN** stdout は `launched 12`

#### Scenario: 重なりの後回しは枠を使わない
- **WHEN** 空き枠 1 で、重なりの相手と重なる子 12 と、重ならない子 13 を `launch 400 12 13` で渡す
- **THEN** stdout は `deferred 12 overlap …` と `launched 13` の 2 行

### Requirement: 重なりの相手は状態の記録で決める

重なりの相手は、全エピックを横断して、`parent_worktree` が今のワークツリーで、`status` が `done` でなく、`worktree` が空でなく、issue の state が `closed` でない記録の子とする（MUST。state を読めない子と、止まった印のある子を含み、判定する子自身の記録は除く）。枠を使う子の数え方は変えない（MUST）。読めない記録・記録の無い起動部品のワークツリー・別の親ワークツリーが起動した子とは比べない。既存の手順の「動いている子」の意味は変えない。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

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

### Requirement: 重なりの相手のブランチの差分も触るファイルに数える

`launch` は、重なりの相手の触るファイルに、記録の `worktree` の `origin/<記録の base>...HEAD` で変わったファイル（commit 済みの分。名前の変更は変更前と変更後の両方）を加えなければならない（MUST）。git が失敗した子は、読めない子とする（MUST）。そのとき stderr に、その子と worktree のパスを書いた `could not diff the worktree of` の行を出す（MUST）。未 commit の変更は見ない。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: 予定外のファイルへ広がった子を差分で拾う
- **WHEN** 重なりの相手 11 の予定に無い `b/y.sh` が子 11 の差分にあり、候補 12 の予定が `b/y.sh` を含む
- **THEN** stdout は `deferred 12 overlap 11=b/y.sh`

#### Scenario: 差分を取れない子は読めない子とする
- **WHEN** 重なりの相手 11 の worktree で git が失敗し、同じリポジトリの候補 12 の予定が読める
- **THEN** stdout は `deferred 12 overlap 11=(unreadable)` で、stderr に子 11 と worktree のパスを含む `could not diff the worktree of` の行が出る

### Requirement: 触る予定のファイルは子 issue の触るファイルの欄から読む

`launch` は、子 issue の本文の、題名が「触るファイル」か「触る範囲」で始まる見出し（階層 1〜6）から、同じか上の階層の次の見出しまでを欄として、複数あれば合わせて読まなければならない（MUST）。バッククォートの中は空白で区切り、外は空白・「、」「・」「,」「。」・括弧で区切る。URL・`owner/repo#N`・`/` か `~` で始まる語は先に除く（MUST）。行番号・`#` 以降・先頭の `./`・末尾の `/` を落とし、`*`・`?`・`{`・`<` を含む成分から後ろを切ったあと、末尾が「.」と英数字 1〜8 文字の語と、バッククォートの中で切る前に `/` を含んでいた語をパスとする（MUST）。パスが 1 つも取れないか本文を取れない子は、読めない子とし、stderr にその子を書いた `could not read the touched files of` の行を出す（MUST）。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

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

### Requirement: パスの重なりは成分の並びで比べる

`launch` は、同じリポジトリの子どうしだけを比べ、一方のパスの成分（`/` で区切った部分）の並びが、他方の成分の連続した並びとして現れるとき重なりとしなければならない（MUST）。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: ディレクトリと略記は重なりになる
- **WHEN** `p/q` と `p/q/r.sh`、`q/r.sh` と `p/q/r.sh`、`r.sh` と `p/q/r.sh` をそれぞれ比べる
- **THEN** どれも重なりになる

#### Scenario: 成分の途中の一致は重なりにしない
- **WHEN** `p/q.sh` と `p/qq.sh`、`p/q` と `p/q2/r.sh` をそれぞれ比べる
- **THEN** どれも重なりにならない

#### Scenario: 別のリポジトリの同じパスは重なりにしない
- **WHEN** 重なりの相手と候補のリポジトリが違い、予定のパスが同じである
- **THEN** 重なりでは後回しにならない

### Requirement: 触る予定のファイルが読めない子は同じリポジトリの子と同時に動かさない

`launch` は、候補が読めない子で、同じリポジトリに重なりの相手がいれば、起動せずに `deferred <N> files-unreadable <相手>…` の 1 行を出さなければならない（MUST）。いなければ起動し、そのあとの同じリポジトリの子を、相手が読めない重なりとして後回しにする（MUST）。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: ほかの子が動いている間は起動しない
- **WHEN** 同じリポジトリの子 11 が動いている状態で、欄の無い子 12 を `launch 400 12` で渡す
- **THEN** stdout は `deferred 12 files-unreadable 11` で、ワークツリーは作られず、exit 0

#### Scenario: 重なりの相手がいなければ単独で起動する
- **WHEN** 重なりの相手がいない状態で、欄の無い子 11 と予定の読める子 12 を `launch 400 11 12` で渡す
- **THEN** stdout は `launched 11` と `deferred 12 overlap 11=(unreadable)` の 2 行

### Requirement: 候補の完了を待っている相手とは重なりで後回しにしない

`launch` は、重なる相手（読めない相手と、読めない候補の相手を含む）の open の `dependencies/blocked_by` に候補が直接あるとき、その相手を理由に候補を後回しにしてはならない（MUST NOT）。依存を読めないときは免除しない（MUST）。間接の依存は見ない（親が直接の依存を張って解く）。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: 候補を待って止まった相手とは重なっても起動する
- **WHEN** 重なりの相手 11 の open の `blocked_by` に 12 があり、11 と 12 の予定が重なる状態で `launch 400 12` を実行する
- **THEN** stdout は `launched 12`

#### Scenario: 依存を読めなければ後回しのまま
- **WHEN** 同じ状態で `blocked_by` の取得が失敗する
- **THEN** stdout は `deferred 12 overlap 11=<パス>`

### Requirement: すでに並列の子どうしの重なりは止めずに知らせる

`launch` は、同じリポジトリの重なりの相手どうしで、一方の差分が他方の予定か差分と重なるとき、stderr に `overlap between running children:` で始まり、両方の子と重なったパスを含む行を出さなければならない（MUST）。子を止めず、終了コードに影響しない（MUST）。`wait` では知らせない。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

#### Scenario: 並列の子の重なりを stderr に出す
- **WHEN** 重なりの相手 11・12 の差分がどちらも `a/x.sh` を含む状態で、重ならない子 13 を `launch 400 13` で渡す
- **THEN** stderr に `overlap between running children:` と 11・12・`a/x.sh` を含む行が出て、stdout は `launched 13`、exit 0

### Requirement: エピックの手順書は触るファイルの欄を必須にし、重なりの後回しの扱いを定める

`references/epic.md` は、エピックの子 issue に `## 触るファイル` の欄を必須とし、repo 相対の実パス（ワイルドカードや広いディレクトリでない）で書くことを定めなければならない（MUST）。`references/epic-loop.md` の手順 1 は、これから渡す子と重なりの相手のうち、欄が無いか読めないものの issue に、欄を書き足してから `launch` に渡すこと、差分を読めない相手は、欄では解けないので、パスを添えて主に報告すること、相手が候補を間接に待っているときは、親が直接の依存を張ってから渡し直すこと、`overlap between running children` の行を受けても子を止めないことを定めなければならない（MUST）。状態表の規定は、後回しの子を `未起動（#N と <ファイル> が重なる）` と書き、相手が主の返事待ちのときだけ括弧の中の末尾に `。#N は主の返事待ち`、依存待ちのときだけ `。#N は依存待ち` を足すことを定める（MUST）。`tests/develop-skill.bats` でこれらの記述を確かめる（MUST）。

#### Scenario: 必須化と後回しの扱いが手順書にある
- **WHEN** `references/epic.md` の「作り方」と `references/epic-loop.md` の手順 1・状態表の規定を読む
- **THEN** 欄の必須・実パスの書き方・書き足してから渡すこと・差分を読めない相手を主に報告すること・間接の依存を直接に張ること・並列の重なりで止めないこと・主の返事待ちか依存待ちの相手を載せる書き方がある

### Requirement: サブエージェント方式の W の並列でも同じ重なりの判定をする

`references/epic-worker-slots.md` は、新しい子の最初の W か同じ子の別の change の W を起こす前に、空き枠に加えて、触る予定のファイルを、枠を使っている W（レビュー待ち・マージ待ちを含む）と主の返事待ちで保留中の W の予定と差分に突き合わせ、重なるか予定が読めないなら `launch` と同じ規則（候補を直接待っている相手の免除を含む）で待ちに回すことを定めなければならない（MUST）。予定は、粒度計算の group の `files`、無ければその change の tasks.md の `触る範囲`、どちらも無ければ子 issue の欄から取る（MUST）。`references/epic-subagent.md` はこれを指す（MUST）。`tests/develop-skill.bats` で記述を確かめる（MUST）。

#### Scenario: サブエージェント方式の判定が手順書にある
- **WHEN** `references/epic-worker-slots.md` と `references/epic-subagent.md` を読む
- **THEN** 比べる相手（レビュー待ち・マージ待ち・保留中の W を含む）・予定の取り先・重なりと読めないときの待ち・直接の依存の免除があり、`epic-subagent.md` が `epic-worker-slots.md` の判定を指している

## MODIFIED Requirements

### Requirement: epic-dispatch.sh launch は空いた枠の分だけ子を起動し、残りを deferred で出す
`epic-dispatch.sh launch` は、子を起動する前に「枠を使っている子」を数え、上限（要件「epic-dispatch.sh は同時に枠を使う子の上限を環境変数か物理メモリから決める」）から枠を使っている子の数を引いた空き枠（0 未満なら 0。例えば上限 2・使用中 3 なら 0）の分だけ子を起動しなければならない（MUST）。これは要件「epic-dispatch.sh はエピックの子の経路判定・起動・待ち受けを LLM なしで行う」の `launch` の呼び出し順と `launched` / `skipped` / `failed` の判定を書き換えず、出力の語に `deferred <N>` を加え、create を呼ぶ前の判定に空き枠を加えるものである。

「枠を使っている子」は、`orca worktree list --json` のワークツリーのうち、`repoId` が今のワークツリーと同じ・`parentWorktreeId` が今のワークツリーの id（`orca worktree current --json` の `.result.worktree.id`）・`isArchived` が true でない・`linkedIssue` があるもので、さらに次をすべて満たすものとする（MUST）: `workspaceStatus` が `completed` でない（完了の印が無い）／`comment` が `epic-stopped` でも `epic-stopped-seen` でもない（主の返事待ちで止まった印が無い）／`gh api repos/{owner}/{repo}/issues/<linkedIssue> --jq .state` が `closed` でない。`gh` が非 0 で終わったか出力が `open` / `closed` 以外のときは、その子を枠を使っている子として数え、stderr にその子を出す（MUST。メモリを守る側に倒す）。今のワークツリーの id が取れないときは枠を使っている子を 0 件とし、stderr にその旨を出す（SHALL）。

引数の子は先頭から順に処理し、同じ呼び出しで処理済みの番号と、一覧に同じ子のワークツリーがある子は、今までどおり `skipped <N>` を出して空き枠を減らさない（MUST）。それ以外の子は、要件「launch は触る予定のファイルが重なる子を後回しにする」の判定を先に受け、そこで後回しになれば空き枠を減らさない（MUST）。後回しにならなければ、空き枠が 1 以上なら `orca worktree create` 以降に進み、結果が `launched` でも `failed` でも空き枠を 1 減らす（MUST）。空き枠が 0 なら `orca worktree create` を呼ばず、注意書きも投稿せず、stdout に `deferred <N>` の 1 行を出す（MUST）。`deferred` は失敗ではなく、`failed` が 0 件なら exit 0 で終わる（MUST）。`launch` は stderr に、上限・その出どころ（`EPIC_DISPATCH_MAX_PARALLEL` か物理メモリか既定の 2 か）・枠を使っている子の番号を 1 行で出す（SHALL。全部が後回しになったときに、何が枠を塞いでいるかを主に示すため）。`EPIC_DISPATCH_MAX_PARALLEL` の値が誤っているときは、`orca` も `git` も呼ばず、子を 1 件も作らずに exit 1 で終わる（MUST）。

この要件の入力は、`orca worktree current --json` の `id` と `repoId`、`orca worktree list --json` の `repoId`・`parentWorktreeId`・`isArchived`・`linkedIssue`・`workspaceStatus`・`comment`、`gh` が返す子 issue の state、本体が渡す子の番号の並びである。拾いたい誤りは、上限を超えて子を起動すること、閉じた子・完了の印の子・止まった子が枠を塞いで後回しの子がいつまでも起動されないこと、後回しにした子が出力に出ずに親が見失うことである。次は通してよく、この要件では止めない: 主の返事待ちから戻った子（`epic-resumed`）の分だけ一時的に上限を超えること／`launch` が数えたあと、起動するまでのあいだに子が閉じること／別の親ワークツリーから同じリポジトリで起動された子は数えないこと／`failed` で create まで進まなかった子にも空き枠を使うこと。すり抜ける入力が見つかるたびに塞ぐことは、この要件の完了条件としない。

`plugins/dev-workflow/tests/epic-dispatch.bats` は、`orca`・`gh` のスタブで次の Scenario を確かめなければならない（MUST）。

#### Scenario: 上限 2 で着手できる子を 5 件渡すと 2 件だけ起動し 3 件を後回しにする
- **WHEN** 枠を使っている子が 0 件で、`EPIC_DISPATCH_MAX_PARALLEL=2` のスタブ環境で `epic-dispatch.sh launch 400 11 12 13 14 15` を実行する
- **THEN** stdout は `launched 11`・`launched 12`・`deferred 13`・`deferred 14`・`deferred 15` の 5 行で、`orca worktree create` は子 11 と子 12 についてだけ呼ばれ、exit 0

#### Scenario: 動いている子が 1 件閉じると後回しにした子のうち 1 件が起動される
- **WHEN** `EPIC_DISPATCH_MAX_PARALLEL=2` で、一覧に今のワークツリーから作られた子 11 と子 12 のワークツリー（印なし）があり、`gh` が子 11 を `closed`、子 12 を `open` と返すスタブ環境で `epic-dispatch.sh launch 400 12 13 14 15` を実行する
- **THEN** stdout は `skipped 12`・`launched 13`・`deferred 14`・`deferred 15` の 4 行で、`orca worktree create` は子 13 についてだけ呼ばれる

#### Scenario: 完了の印と止まった印の子は枠を使わない
- **WHEN** `EPIC_DISPATCH_MAX_PARALLEL=2` で、一覧に今のワークツリーから作られた子 11（`workspaceStatus` が `completed`）と子 12（`comment` が `epic-stopped-seen`）のワークツリーがあり、`gh` がどちらも `open` と返すスタブ環境で `epic-dispatch.sh launch 400 13 14 15` を実行する
- **THEN** stdout は `launched 13`・`launched 14`・`deferred 15` の 3 行

#### Scenario: 戻った子は枠を使う
- **WHEN** `EPIC_DISPATCH_MAX_PARALLEL=2` で、一覧に今のワークツリーから作られた子 11（`comment` が `epic-resumed`）のワークツリーがあり、`gh` が `open` と返すスタブ環境で `epic-dispatch.sh launch 400 13 14` を実行する
- **THEN** stdout は `launched 13`・`deferred 14` の 2 行

#### Scenario: issue の state を読めない子は枠を使う側に数える
- **WHEN** `EPIC_DISPATCH_MAX_PARALLEL=1` で、一覧に今のワークツリーから作られた子 11 のワークツリーがあり、`gh` が子 11 について失敗するスタブ環境で `epic-dispatch.sh launch 400 13` を実行する
- **THEN** stdout は `deferred 13` の 1 行、stderr に子 11 の state を読めなかったことが出て、exit 0

#### Scenario: 別の親から作られた子と archive された子は数えない
- **WHEN** `EPIC_DISPATCH_MAX_PARALLEL=1` で、一覧に `parentWorktreeId` が別のワークツリーの子 11 と、`isArchived` が true の子 12 のワークツリーがあるスタブ環境で `epic-dispatch.sh launch 400 13` を実行する
- **THEN** stdout は `launched 13`

#### Scenario: 使用中が上限より多ければすべて後回しにする
- **WHEN** `EPIC_DISPATCH_MAX_PARALLEL=2` で、一覧に今のワークツリーから作られた子 11・12・13 のワークツリー（印なし）があり、`gh` がどれも `open` と返すスタブ環境で `epic-dispatch.sh launch 400 14 15` を実行する
- **THEN** stdout は `deferred 14`・`deferred 15` の 2 行で、`orca worktree create` は呼ばれず、exit 0

#### Scenario: 失敗した子も空き枠を使う
- **WHEN** `EPIC_DISPATCH_MAX_PARALLEL=1` で、子 11 の `orca worktree create` が失敗するスタブ環境で `epic-dispatch.sh launch 400 11 12` を実行する
- **THEN** stdout は `failed 11`・`deferred 12` の 2 行で exit 1

#### Scenario: 後回しの子には注意書きを投稿しない
- **WHEN** `EPIC_DISPATCH_MAX_PARALLEL=1` のスタブ環境で `epic-dispatch.sh launch --note 注意 400 11 12` を実行する
- **THEN** `gh issue comment` は子 11 についてだけ呼ばれ、stdout は `launched 11`・`deferred 12`

#### Scenario: 上限の値が誤っていれば何も呼ばない
- **WHEN** `EPIC_DISPATCH_MAX_PARALLEL=abc` で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** `orca` も `git` も呼ばれず、stderr に使い方が出て exit 1

### Requirement: 親は枠が空いたら後回しの子を起動し、サブエージェント方式でも同じ上限を当てる
develop の手順書は、別セッション方式の通常進行を `references/epic-loop.md`、停止処理の手順 8 を `references/epic-stop.md`、サブエージェント方式を `references/epic-worker-slots.md` に分け、次を書かなければならない（MUST）。これは要件「エピックの条件・作り方・回し方・完了条件を規定する」の回し方を書き換えず、上限と後回しの子の扱いを足すものである（「解けた子を件数にかかわらず `launch` する」は、`launch` に渡す子の選び方として今までどおりで、件数を抑えるのは `launch` である）。

**Orca 経路**: `epic-loop.md` の手順 1 に、`launch` の出力に `deferred <N>`（上限に達したか、重なりの相手と触る予定のファイルが重なる・触る予定のファイルが読めないために起動しなかった子。後回しの子。上限以外は行に理由が続く）があること、上限は `EPIC_DISPATCH_MAX_PARALLEL`（無ければ物理メモリから決める既定値）であることを書く。手順 2 に、後回しの子は `wait` の位置引数（動いている子）にも `--watch-done`（片付け待ちの子）にも入れないことを書く。`epic-loop.md` の手順 3（`done` を処理したあと）と `epic-stop.md` の手順 8（`stopped` を処理したあと）に、後回しの子が残っていれば、2 に戻る前に依存の解けた開いた子を `launch` に渡し直す（起動済みの子は `skipped`、枠がまだ無ければまた `deferred`）ことを書く。手順 4 の依存グラフを読み直して解けた子を `launch` する処理が後回しの子も含むことを書く。`completed` 以外で閉じたときも枠は空くので、見送りの子を前提にしていた子を除いて、後回しの子が残っていれば 2 に戻る前に依存の解けた開いた子を `launch` に渡し直すことを書く。後回しの子を `launch` に渡し直すときは、最初に渡したときと同じ `--note` を付けること（後回しの子には注意書きが投稿されていない）を書く。`launch` のあと動いている子も片付け待ちの子も 0 件なのに後回しの子が残るときは、`wait` を呼ばずに主に報告し、報告に `launch` の stderr の枠を使っている子の行と、理由の付いた `deferred` の行を添えることを書く。依存待ちの子が残り、その前提を見張っているあいだは、報告は出したうえで見張りを続けることも書く。後回しの子の一覧はどこにも保存せず、起動し直した親（手順 7）は依存の解けた開いた子を `launch` に渡した出力で後回しの子を知ることを書く。

**サブエージェント方式**: `epic-worker-slots.md` に、開始時に `scripts/epic-dispatch.sh max-parallel` を 1 回呼んでその値を上限にし（exit 1 なら stderr を添えて設定の誤りとして報告して止まる）、エピックの全部の子をまたいで、枠を使っている W の総数をその上限までに抑えることを書く（MUST）。W 1 体（名前付きで起こし SendMessage で再開する 1 系列）は、起こしてから、その W が担う change のループが終わる（PR がマージされる・記録先が閉じる）か、主の返事待ちで保留に入るまで、1 枠を使う。主の返事待ちは本体が `needs-approval` を付けて待つ場面（W の停止・G の保留のどちらも）とし、そこで枠を返す。コンテキスト上限で手渡した後任の W は前任の枠を引き継ぐ。1 つの子の中で change ごとに W を並列に起こすときは、その W ごとに 1 枠を使う。本体は、新しい子の最初の W を起こす前・同じ子の中で別の change の W を起こす前・保留から戻る W を再開する前に、そのつど空き枠（上限から枠を使っている W の数を引き、0 未満なら 0）を確かめ、空き枠が 0 なら起こさず再開もせずに待ちに回すことを書く（MUST）。枠が空いたら、待ちに回したもののうち、保留から戻る W の再開を先に、そのあと同じ子の中の別の change の W、そのあと依存の解けた新しい子の最初の W の順で起こすことを書く（SHALL。主の返事を受けた件と始まっている子を先に進めるため）。

**Orca 経路と両経路に共通の数え方**（Orca 側は `epic-loop.md`、サブエージェント側は `epic-worker-slots.md` に置く）: 「枠を使っている子」に、完了の印の子・閉じた子・主の返事待ちで止まった子を数えないこと、その理由（止まった子はアイドルで、数えると主の返事が遅れるあいだ全体が止まる）を書く。Orca 経路では止まった子が戻るのは子のセッションの中なので親が止められず、戻った子の分だけ一時的に上限を超えうることを書く。サブエージェント方式では再開を本体が行うので、上の手順で再開前に空きを確かめ、上限を超えないことを書く。

`plugins/dev-workflow/tests/epic-dispatch.bats`（または `tests/develop-skill.bats`）は、`references/epic-loop.md` の通常進行、`references/epic-stop.md` の手順 8、`references/epic-worker-slots.md` の枠・手渡し・再開優先順の記述と、各場面に入る前の読込指示があることを確かめなければならない（MUST）。

この要件の入力は `references/epic-loop.md`・`references/epic-stop.md`・`references/epic-worker-slots.md` の各担当部分の本文と読込指示である。拾いたい誤りは、親が `deferred` の子を動いている子として `wait` に渡して親が気づかないまま待ち続けること、枠が空いても後回しの子を起動しないこと、サブエージェント方式で上限を超えて W を起こすことである。次は通してよく、この要件では止めない: `timeout` で起こされたときに後回しの子を `launch` に渡し直さないこと（枠は変わっていない）／サブエージェント方式で R1・G・決める役など W 以外の役割を枠に数えないこと（上限が抑えるのは W の数）／W が R1 や G の結果を待って動いていないあいだも 1 枠を使い続けること。手順書の読み方の揺れ（すり抜ける入力）が見つかるたびに塞ぎ切ることは、この要件の完了条件としない。

別セッション方式の後回しの子の通常進行は epic-loop.md、手順 8 の停止処理後の起動し直しは epic-stop.md、サブエージェント方式の枠・手渡し・再開の優先順は epic-worker-slots.md に置く（MUST）。

#### Scenario: Orca 経路の手順に後回しの子の扱いが書かれている
- **WHEN** `references/epic-loop.md` の Orca 経路の手順 1〜4 と `references/epic-stop.md` の手順 8 を読む
- **THEN** `deferred <N>` の意味、後回しの子を `wait` に渡さないこと、手順 3 と手順 8 のあとで後回しの子があれば `launch` に渡し直すこと、手順 4 の `launch` が後回しの子を含むことが書かれている

#### Scenario: 後回しの子だけが残ったら主に報告する
- **WHEN** `references/epic-loop.md` の Orca 経路の手順を読む
- **THEN** 動いている子も片付け待ちの子も 0 件で後回しの子が残るとき、`wait` を呼ばずに `launch` の stderr と理由の付いた `deferred` の行を添えて主に報告することと、依存待ちの子の前提を見張っているあいだは報告を出したうえで見張りを続けることが書かれている

#### Scenario: サブエージェント方式に同じ上限が書かれている
- **WHEN** `references/epic-worker-slots.md` のサブエージェント方式の段落を読む
- **THEN** `epic-dispatch.sh max-parallel` の値を上限に、子をまたいだ W の総数を抑えること、W 1 体が枠を使う期間、新しい子の W・同じ子の別の change の W・保留から戻る W のどれも起こす前に空き枠を確かめること、待ちに回したものを起こす順（再開 → 同じ子の別の change → 新しい子）が書かれている

#### Scenario: 保留から戻る W は枠が空くまで再開しない
- **WHEN** 上限 2 のサブエージェント方式で、子 A と子 B の W を起こし、A が主の返事待ちで保留に入ったので子 C の W を起こしたあと、主が A に返事をした（B・C の W はまだ動いている）場面を、`references/epic-worker-slots.md` の手順に当てはめる
- **THEN** 手順からは、A の W を再開せずに待ちに回し、B か C の W が枠を返したら（ループが終わるか保留に入ったら）A を新しい子より先に再開する、と読める。同時に枠を使う W は 2 体を超えない

#### Scenario: 子の中で change ごとに W を起こすときも枠を使う
- **WHEN** 上限 2 のサブエージェント方式で、子 A の W と子 B の W が動いているあいだに、子 A が 2 つの change に割れて 2 つめの change の W を起こそうとする場面を、`references/epic-worker-slots.md` の手順に当てはめる
- **THEN** 手順からは、空き枠が 0 なので 2 つめの change の W を起こさずに待ちに回し、枠が空いたら新しい子より先に起こす、と読める

#### Scenario: Orca 経路で戻った子の扱いが書かれている
- **WHEN** `references/epic-loop.md` の Orca 経路と `references/epic-worker-slots.md` のサブエージェント方式の枠の数え方を読む
- **THEN** Orca 経路では戻った子の分だけ一時的に上限を超えうること、サブエージェント方式では再開前に空きを確かめるので超えないことが書かれている

#### Scenario: 枠を使っている子の数え方が書かれている
- **WHEN** `references/epic-loop.md` の「通常進行の手順」を読む
- **THEN** 完了の印の子・閉じた子・主の返事待ちで止まった子を数えないことと、戻った子の分だけ一時的に上限を超えうることが書かれている

### Requirement: epic-dispatch.sh はエピックの子の経路判定・起動・待ち受けを LLM なしで行う
`plugins/dev-workflow/scripts/epic-dispatch.sh` は、サブコマンド `route`・`launch`・`wait` を持たなければならない（MUST）。どのサブコマンドも LLM を呼んではならない（MUST NOT）。

`route <child>...` は stdout にちょうど 1 行を出して exit 0 で終わらなければならない（MUST）。判定は次の順で、最初に当たったものを出す: (1) エピックの子のセッション（環境変数 `EPIC_DISPATCH_PARENT_EPIC` があるか、今のワークツリーを `worktree` に持つ状態の記録がある）なら `nested`、(2) 引数の子が 0 件なら `subagent`、(3) 環境変数 `EPIC_DISPATCH_LAUNCHER` が `orca` か `tmux` ならその値（部品が使えるかを確かめ、使えなければ stderr に理由を出して `subagent`）、(4) Orca の部品の `here` が exit 0（`orca` が PATH にあり、今いるディレクトリが Orca 管理のワークツリー）なら `orca`、(5) 環境変数 `TMUX` が空でなく `tmux` コマンドが PATH にあれば `tmux`、(6) それ以外は `subagent`。`EPIC_DISPATCH_LAUNCHER` が `orca`・`tmux`・空のどれでもなければ stderr に使い方を出して exit 1 で終わる。子の番号が数字でなければ stderr に使い方を出して exit 1 で終わる（SHALL）。`launch` と `adopt` は、同じ順の (3)〜(5) で使う起動部品を決め、決められなければ exit 1 で終わる。

`launch [--note <text>] [--base <branch>] <epic> <child>...` は、起動部品が Orca のとき、次の順で呼び出さなければならない（MUST。tmux の部品のときの呼び出しは capability `dev-workflow-epic-state` の要件「tmux の部品は…」が決める。部品の選び方は要件「記録の launcher ごとに起動部品を選ぶ」）: `orca worktree current --json`（今の repo の `repoId` を得る）→ `git rev-parse --show-toplevel` → `git fetch origin <base>` → `orca worktree set --worktree path:<親> --issue <epic>` → `orca worktree list --json` → 子ごとに、本文を読む `gh api <子 issue> --jq .body`（要件「launch は触る予定のファイルが重なる子を後回しにする」）→ `orca worktree create --name issue-<N> --issue <N> --base-branch origin/<base> --parent-worktree path:<親> --json` → 子の端末を用意する（`orca terminal list --worktree path:<子> --json` で端末を数え、0 個のときだけ `orca terminal create --worktree path:<子> --command <cmd> --json` で作る。ちょうど 1 つのときは作らずにその端末を使う。詳細は要件「launch は worktree create が作った空のシェルの端末を子のセッションの端末に使い、子のワークツリーの端末を 1 つに保つ」）→ `orca terminal wait --terminal <handle> --for tui-idle --timeout-ms <ready> --json` → `orca terminal send --terminal <handle> --text <prompt> --enter --wait-submit <submit> --json`。worktree create に `--agent` と `--prompt` を渡してはならない（MUST NOT。`--agent` で起動すると子セッションのモデルを指定できず Claude Code の既定モデルで動くため。`--prompt` は Orca 1.4.209 では指示が子の入力欄に届かず、送信と併用すると指示が 2 回届くおそれがあるため）。`<子>` は worktree create の JSON 出力の `result.worktree.path` とする（MUST）。`<cmd>` は `<claude-cmd> --model <model>` で（`--dangerously-skip-permissions` などの許可に関わる引数は付けてはならない（MUST NOT）。付けるのは `<claude-cmd>` 側に任せる）、`<claude-cmd>` の既定は `plugins/dev-workflow/bin/cld` の絶対パス（スクリプト自身の位置から求め、空白の有無によらず常に単一引用符で包む。`bin/cld` が無いか実行できないときだけ従来の `cld`。ログイン zsh のシェル関数には頼らない）で環境変数 `EPIC_DISPATCH_CLAUDE_CMD` で変えられ、クォートせずそのまま置く（MUST。`--command` の文字列は Orca が開いたログインシェルに打ち込まれるのでシェル関数も解決され、`'<絶対パス>/bin/cld-account' b` のような引数付きも書けるため。名前だけで書くなら子のシェルの PATH に `bin` が要る）。`<model>` はシェルに打ち込まれても 1 語のまま渡るよう単一引用符で囲む（MUST。`opus[1m]` のような値がグロブとして解釈されないため）。`<model>` の既定は `opus` で、環境変数 `EPIC_DISPATCH_MODEL` で変えられる（MUST）。`launch` と、子の端末を作るすべての経路（`reply`・`notify-closed`・`wait --resolve` の起動し直し）を実行したシェルの環境に `CLD_DEFAULT_ARGS` が設定されていれば（空文字を除く）、その値を単一引用符で包んだ代入 `CLD_DEFAULT_ARGS='<値>'` を、`EPIC_DISPATCH_PARENT_EPIC=<epic>` の直後、`<claude-cmd>` の前に置かなければならない（MUST。先頭が `EPIC_DISPATCH_PARENT_EPIC=<epic>` である既存要件「エピックの並列起動は 1 段で止める」の規定は変えない。子の端末が Orca の既存シェルへの文字列送信でも tmux の新しいウィンドウでも、シェルの種類や `.zshrc` の読み込みに頼らず、親の環境の値が子の `claude` に届くようにするため）。値が未設定か空なら代入を付けない（子は `CLD_DEFAULT_ARGS` の既定フラグ、とくに `--dangerously-skip-permissions` を持たず許可の確認画面で止まる。この挙動と、親の環境に `CLD_DEFAULT_ARGS` を置くことは前提とする。`EPIC_DISPATCH_CLAUDE_CMD` が未設定のときは、`launch` が 1 回の実行につき 1 度だけ、その旨を stderr に出す（SHALL）。同じく既定の `bin/cld` が実行できず従来の `cld` に戻るときも stderr に理由を 1 度出す（SHALL））。`--command` の文字列は `EPIC_DISPATCH_PARENT_EPIC=<epic>[ CLD_DEFAULT_ARGS='<値>'] <claude-cmd> --settings '{"idleCompaction":false}' --model <model>` の形になり（起動部品が末尾に `--prompt-suggestions false` を足す。要件は capability `dev-workflow-epic-state`）、以下のシナリオが `--command` について書く起動コマンドは、先頭の環境変数の代入に続くコマンド部分（`<claude-cmd>` 以降）を指す（以降 `<cld>` は既定の `bin/cld` の絶対パスを指す）。この要件のシナリオと、この spec の他の要件（「エピックの並列起動は 1 段で止める」「launch は worktree create が作った空のシェルの端末を子のセッションの端末に使い、子のワークツリーの端末を 1 つに保つ」「子のセッションはアイドル時のコンパクトを切って起動する」）のシナリオが、代入に続くコマンド部分の先頭の語として書く `cld` は、既定の `bin/cld` の絶対パスを指す。`<handle>` は、端末を作ったときは terminal create の JSON 出力の `result.terminal.handle`、使い回したときはその端末のハンドルとする（MUST）。`<ready>` の既定は 60000（ミリ秒）で環境変数 `EPIC_DISPATCH_READY_TIMEOUT_MS` で、`<submit>` の既定は 30（秒）で環境変数 `EPIC_DISPATCH_SUBMIT_WAIT` で変えられる（SHALL）。`<親>` は `git rev-parse --show-toplevel` で求めた親ワークツリーの絶対パスで、親の指定は create と set の両方で `path:` を使わなければならない（MUST。`worktree:<id>` は set で `selector_not_found` になるため）。`<base>` の既定は `main` で、環境変数 `EPIC_DISPATCH_BASE` で既定を変えられ、`--base` が環境変数より優先する（MUST）。`<prompt>` は `/develop #<N>` で始まり、エピック番号を含み、`--note` があればその文を含む（SHALL）。子を `launched <N>` とするのは、worktree create が exit 0 で終わり、子のワークツリーのパスが取れ、端末を用意でき（terminal create が exit 0 で終わりハンドルが取れた、または使い回した端末が Claude Code になった）、`terminal wait` が exit 0 で終わり、`terminal send` が exit 0 で終わってその JSON 出力のどこかの `stages` 配列に `turn_started` が含まれるときだけでなければならない（MUST）。どれか 1 つでも満たさなければ `failed <N>` とし（MUST）、子のワークツリーのパスが取れていて、端末を作る経路でハンドルが取れていなければ（terminal create の失敗を含む）、端末を手で起動し直すための `orca terminal create --worktree path:<子> --command <cmd> --json` を stderr に出すに続けて、最初の指示を送るための `orca terminal send --terminal <作り直した端末のハンドル> --text <prompt> --enter --wait-submit <submit> --json` を stderr に出す（SHALL。ワークツリーは残るので、再実行ではその子は `skipped <N>` になり端末が作られないため）。端末を用意できたあと（`terminal wait` か `terminal send` の段）で失敗し、ハンドルが取れていれば、指示を手で送り直すための `orca terminal send --terminal <handle> --text <prompt> --enter --wait-submit <submit> --json` を stderr に出し、あわせて「送る前に `orca terminal read --terminal <handle>` で入力欄とターンの状態を確かめる」旨の案内を出す（SHALL。送信が非 0 やターン未観測で終わっても指示が届いていることがあり、確かめずに送ると 2 回届くため）。`terminal send` の JSON 出力に送り直し用の ID（キー `retryRequestId` または `retryRequest` の文字列値）があれば、送り直しのコマンドに `--retry-request <id>` を付ける（SHALL）。ワークツリーは残すので、再実行ではその子は `skipped <N>` になり、指示を送り直さない（SHALL）。一覧に、同じ `repoId` で `linkedIssue` が `<N>` の archive されていないワークツリーがある子には create を呼ばず `skipped <N>` を出さなければならない（MUST。再開時や取り違えで同じ子を二重に起動しないため）。`orca` が PATH に無いときは何も呼ばずに exit 1 で終わり、`orca worktree current`・`git fetch`・`orca worktree set`・`orca worktree list` のどれかが失敗したとき（`jq` が無くて一覧を読めないときを含む）は子を 1 件も作らずに exit 1 で終わらなければならない（MUST）。stdout には子ごとに `launched <N>`・`skipped <N>`・`failed <N>` のどれか 1 行だけを出し、`orca` 自身の出力は stderr に流す（SHALL）。1 件の失敗で残りの子の起動を止めず、`failed` が 0 件なら exit 0、1 件でもあれば exit 1 で終わる（MUST）。

`wait [--interval <sec>] [--timeout <sec>] <child>...` は、子ごとに `gh api repos/{owner}/{repo}/issues/<N> --jq .state` で state を確かめるポーリングを繰り返し、stdout にちょうど 1 行を出して終わらなければならない（MUST）。子ごとの結果は、出力が `closed` なら閉じている、`open` なら開いている、`gh` が非 0 で終わったか出力がそれ以外（空文字を含む）なら失敗とする（MUST）。1 件以上の子が閉じていれば `closed <N>...`（閉じていた子の番号）で exit 0、上限時間に達したら `timeout <N>...`（閉じていない子の番号）で exit 2、失敗したポーリングが 3 回続いたら `error gh <N>...`（3 回目で失敗した子の番号）で exit 1 で終わる（MUST）。失敗したポーリングとは、1 件以上の子が失敗し、かつ閉じた子が 1 件も無いポーリングを言い、一部の子だけが失敗してほかの子が `open` の場合も含む（MUST）。失敗の無いポーリングがあれば数え直す（SHALL）。閉じた子がいるポーリングでは、ほかの子の失敗より `closed` を優先する（SHALL）。間隔と上限は秒で、間隔の既定は 300、上限の既定は要件「上限を明示しない wait は親の会話キャッシュの有効期限で上限を決める」が決める（3000 か 21600）。環境変数 `EPIC_DISPATCH_INTERVAL` / `EPIC_DISPATCH_TIMEOUT` で既定を変えられ、フラグが環境変数より優先する（MUST）。ポーリングのあとで経過時間が上限に達しているか、経過時間と間隔の和が上限を超えるなら、眠らずに `timeout` で終わる（MUST。`--timeout 0` は間隔によらず 1 回だけ確かめて終わる）。子が 0 件、番号が数字でない、間隔・上限が非負整数でないときは stderr に使い方を出して exit 1 で終わる（SHALL）。

この要件の守備範囲で入力として扱うのは、本体（LLM）が依存グラフから求めた子の番号と、`references/epic-loop.md` の手順どおりに付けるフラグである。人が手で打つことは想定しない。引数の検査で拾う誤りは、番号の取り違えで引数が空になること、`#12` のように番号に記号が付くこと、フラグ値の打ち間違いである。数字でさえあれば、存在しない issue 番号・重複した番号・blocked されている子の番号は通してよく（`route` は依存を検証しない。存在しない番号は `wait` の失敗したポーリングとして数えられ `error` で表に出る）、非常に大きい `--timeout` も通してよい。検査をすり抜ける入力が見つかるたびに塞ぐことは、この要件の完了条件としない。`EPIC_DISPATCH_READY_TIMEOUT_MS` と `EPIC_DISPATCH_SUBMIT_WAIT` は非負の整数でなければ stderr に使い方を出し、子を 1 件も作らずに exit 1 で終わる（SHALL。`--interval` と同じ扱いで、上限は設けない）。`EPIC_DISPATCH_MODEL` か `EPIC_DISPATCH_CLAUDE_CMD` が設定されていて空文字のときも stderr に使い方を出し、子を 1 件も作らずに exit 1 で終わる（SHALL。空でない値はそのまま使い、モデル名やコマンドとしての正しさは検査しない）。worktree create の JSON 出力の `result.worktree.path` と terminal create の JSON 出力の `result.terminal.handle` は 2026-09-25 の実機での出力の形のとおりと信じ、`terminal send` の JSON 出力の `stages` 配列と `turn_started` の語は、2026-09-24 の実機での出力の形のとおりと信じ、読めないときは `failed` として表に出すだけで、形の変化そのものの検知は範囲外とする。`orca worktree list --json` の出力は確かめた形（`.result.worktrees[]` の `repoId`・`linkedIssue`・`isArchived`）のとおりと信じ、形が変わったときの検知は範囲外とする。

`plugins/dev-workflow/tests/epic-dispatch.bats` は、`orca`・`gh`・`git`・`sleep` を PATH 上のスタブにして、呼び出しの引数と順序、stdout の 1 行と exit code を確かめなければならない（MUST）。テストの途中に素の `[[ ]]` を置いてはならない（MUST NOT。bash 3.2 では偽でも素通りする）。

#### Scenario: orca が無く tmux の中でもない環境ではサブエージェント方式になる
- **WHEN** `orca` が PATH に無く、環境変数 `TMUX` が空の環境で `epic-dispatch.sh route 11 12` を実行する
- **THEN** stdout は `subagent` の 1 行で exit 0

#### Scenario: orca はあるが Orca 管理外のワークツリーで tmux の中でもなければサブエージェント方式になる
- **WHEN** `orca` が PATH にあり `orca worktree current` が exit 1 を返し、環境変数 `TMUX` が空の環境で `epic-dispatch.sh route 11 12` を実行する
- **THEN** stdout は `subagent` の 1 行で exit 0

#### Scenario: 並列にできる子が 2 件でも Orca 管理下なら Orca 経路になる
- **WHEN** `orca` が PATH にあり Orca 管理のワークツリーにいる環境で `epic-dispatch.sh route 11 12` を実行する
- **THEN** stdout は `orca` の 1 行で exit 0

#### Scenario: launch は fetch してから path: で親を渡して子を作る
- **WHEN** 一覧に子のワークツリーが無く、子のワークツリーの端末が 0 個のスタブ環境で `epic-dispatch.sh launch 400 11 12` を実行する
- **THEN** 呼び出しの記録は `orca worktree current --json`、`git rev-parse --show-toplevel`、`git fetch origin main`、`orca worktree set --worktree path:<親> --issue 400`、`orca worktree list --json`、子ごとに `gh api repos/{owner}/{repo}/issues/<N> --jq .body`、`orca worktree create`（`--name issue-<N> --issue <N> --base-branch origin/main --parent-worktree path:<親> --json`。`--agent` も `--prompt` も含まない）、`orca terminal list --worktree path:<子> --json`、`orca terminal create --worktree path:<子> --command "<cld> --model 'opus'" --json`、`orca terminal wait --terminal <handle> --for tui-idle`、`orca terminal send --terminal <handle> --text "/develop #<N> ..." --enter --wait-submit 30 --json` を子 11・子 12 の順に繰り返し、stdout は `launched 11` と `launched 12`、exit 0

#### Scenario: 子セッションのモデルを環境変数で変えられる
- **WHEN** `EPIC_DISPATCH_MODEL='opus[1m]'` のスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** `orca terminal create` の `--command` の代入に続くコマンド部分は `<cld> --model 'opus[1m]'`、stdout は `launched 11`、exit 0

#### Scenario: モデルの環境変数が空なら子を作らない
- **WHEN** `EPIC_DISPATCH_MODEL=` （空文字）のスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** `orca worktree create` は呼ばれず、exit 1

#### Scenario: 起動コマンドを環境変数でそのまま差し替えられる
- **WHEN** `EPIC_DISPATCH_CLAUDE_CMD='cld-account b'` のスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** `orca terminal create` の `--command` の代入に続くコマンド部分は `cld-account b --model 'opus'`、stdout は `launched 11`、exit 0

#### Scenario: 環境変数が未設定でも非ログインシェルから子を起動できる
- **WHEN** `EPIC_DISPATCH_CLAUDE_CMD` が未設定で PATH に `cld` が無い非ログインシェルのスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** `orca terminal create` の `--command` の代入に続くコマンド部分は単一引用符で包んだ `plugins/dev-workflow/bin/cld` の絶対パス（`'<絶対パス>/bin/cld'`）で始まり、stdout は `launched 11`、exit 0

#### Scenario: 親の CLD_DEFAULT_ARGS が子の起動コマンドに載る
- **WHEN** `CLD_DEFAULT_ARGS='--dangerously-skip-permissions --remote-control'` を設定したスタブ環境で `epic-dispatch.sh launch 400 11` を実行する（Orca と tmux の両方）
- **THEN** 起動コマンドは `EPIC_DISPATCH_PARENT_EPIC=400 CLD_DEFAULT_ARGS='--dangerously-skip-permissions --remote-control' <cld> …` の形で、`reply`・`notify-closed`・`wait --resolve` が子の端末を作る起動し直しでも同じ代入が付く

#### Scenario: 親に CLD_DEFAULT_ARGS が無ければ代入を付けない
- **WHEN** `CLD_DEFAULT_ARGS` が未設定か空のスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** 起動コマンドに `CLD_DEFAULT_ARGS` は含まれず、`EPIC_DISPATCH_PARENT_EPIC=400` から始まる

#### Scenario: 起動コマンドの環境変数が空なら子を作らない
- **WHEN** `EPIC_DISPATCH_CLAUDE_CMD=` （空文字）のスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** `orca worktree create` は呼ばれず、exit 1

#### Scenario: 端末を作れなければ送らずに failed で端末の作り直しのコマンドを出す
- **WHEN** 子 11 の `orca terminal create` が非 0 で終わるスタブ環境で `epic-dispatch.sh launch 400 11 12` を実行する
- **THEN** 子 11 には `orca terminal wait` も `orca terminal send` も呼ばれず、stderr には子 11 のワークツリーのパスと `<cld> --model` を含む `orca terminal create` のコマンドと、`/develop #11` を含む `orca terminal send` のコマンドが出て、stdout は `failed 11` と `launched 12`、exit 1

#### Scenario: ハンドルが取れなければ送らずに failed
- **WHEN** 子 11 の terminal create の JSON 出力に `result.terminal.handle` が無いスタブ環境で `epic-dispatch.sh launch 400 11 12` を実行する
- **THEN** 子 11 には `orca terminal wait` も `orca terminal send` も呼ばれず、stdout は `failed 11` と `launched 12`、exit 1

#### Scenario: 子のワークツリーのパスが取れなければ端末を作らずに failed
- **WHEN** 子 11 の worktree create の JSON 出力に `result.worktree.path` が無いスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** 子 11 には `orca terminal create` が呼ばれず、stdout は `failed 11`、exit 1

#### Scenario: 送信が失敗したら failed で送り直しのコマンドを出す
- **WHEN** 子 11 の `orca terminal send` が非 0 で終わるスタブ環境で `epic-dispatch.sh launch 400 11 12` を実行する
- **THEN** stdout は `failed 11` と `launched 12`、stderr には子 11 のハンドルと `/develop #11` を含む `orca terminal send` のコマンドが出て、exit 1

#### Scenario: 送り直し用の ID があれば送り直しのコマンドに付ける
- **WHEN** 子 11 の `orca terminal send` が非 0 で終わり、JSON 出力に `retryRequestId` の値 `rq-1` があるスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** stdout は `failed 11`、stderr の送り直しのコマンドに `--retry-request rq-1` が付き、`orca terminal read` で確かめる案内が出て、exit 1

#### Scenario: 時間の環境変数が整数でなければ子を作らない
- **WHEN** `EPIC_DISPATCH_SUBMIT_WAIT=abc` のスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** `orca worktree create` は呼ばれず、exit 1

#### Scenario: ターンの開始を確かめられなければ failed
- **WHEN** 子 11 の `orca terminal send` が exit 0 で終わるが、JSON 出力の `stages` に `turn_started` が無い（`input_accepted` だけ）スタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** stdout は `failed 11`、exit 1

#### Scenario: 起動完了待ちが失敗したら送らずに failed
- **WHEN** 子 11 の `orca terminal wait` が非 0 で終わるスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** 子 11 に `orca terminal send` は呼ばれず、stdout は `failed 11`、exit 1

#### Scenario: 起動完了待ちと送信の観測時間を環境変数で変えられる
- **WHEN** `EPIC_DISPATCH_READY_TIMEOUT_MS=5000`・`EPIC_DISPATCH_SUBMIT_WAIT=7` のスタブ環境で `epic-dispatch.sh launch 400 11` を実行する
- **THEN** `orca terminal wait` は `--timeout-ms 5000`、`orca terminal send` は `--wait-submit 7` で呼ばれる

#### Scenario: 起点のブランチを変えられる
- **WHEN** `EPIC_DISPATCH_BASE=develop` のスタブ環境で `epic-dispatch.sh launch --base trunk 400 11` を実行する
- **THEN** `git fetch origin trunk` と `--base-branch origin/trunk` で呼ばれる

#### Scenario: 起動済みの子は作らない
- **WHEN** 一覧に同じ `repoId` で `linkedIssue` が 11 の archive されていないワークツリーがあるスタブ環境で `epic-dispatch.sh launch 400 11 12` を実行する
- **THEN** 子 11 の `orca worktree create` は呼ばれず、stdout は `skipped 11` と `launched 12`、exit 0

#### Scenario: fetch に失敗したら子を作らない
- **WHEN** `git fetch` が失敗するスタブ環境で `epic-dispatch.sh launch 400 11 12` を実行する
- **THEN** `orca worktree create` は 1 回も呼ばれず、exit 1

#### Scenario: orca が無く tmux の中でもない環境では launch は何も呼ばない
- **WHEN** `orca` が PATH に無く、環境変数 `TMUX` が空で、`EPIC_DISPATCH_LAUNCHER` が空の環境で `epic-dispatch.sh launch 400 11 12` を実行する
- **THEN** `git` も `gh` も呼ばれず、exit 1

#### Scenario: 子が閉じたら closed で終わる
- **WHEN** 子 12 が 2 回目のポーリングから `closed` を返すスタブ環境で `epic-dispatch.sh wait --interval 0 --timeout 60 11 12` を実行する
- **THEN** stdout は `closed 12` の 1 行で exit 0

#### Scenario: 上限時間に達したら timeout で終わる
- **WHEN** どの子も `open` を返すスタブ環境で `epic-dispatch.sh wait --interval 0 --timeout 0 11 12` を実行する
- **THEN** stdout は `timeout 11 12` の 1 行で exit 2

#### Scenario: 間隔は sleep に渡される
- **WHEN** 3 回目のポーリングで子が閉じるスタブ環境で `epic-dispatch.sh wait --interval 7 --timeout 100 11` を実行する
- **THEN** `sleep 7` が 2 回呼ばれ、stdout は `closed 11` で exit 0

#### Scenario: gh が失敗し続けたら error で終わる
- **WHEN** `gh` が常に失敗するスタブ環境で `epic-dispatch.sh wait --interval 0 --timeout 60 11` を実行する
- **THEN** 3 回のポーリングのあと stdout は `error gh 11` の 1 行で exit 1

#### Scenario: 一部の子だけが失敗し続けても error で終わる
- **WHEN** 子 11 の `gh` が常に失敗し、子 12 は常に `open` を返すスタブ環境で `epic-dispatch.sh wait --interval 0 --timeout 60 11 12` を実行する
- **THEN** 3 回のポーリングのあと stdout は `error gh 11` の 1 行で exit 1

**守備範囲（起動コマンドの既定・`CLD_DEFAULT_ARGS` の受け渡し・空の起動コマンドの拒否）**: ①入力の出どころは、`launch` と、子の端末を作るすべての経路（`reply`・`notify-closed`・`wait --resolve` の起動し直し）を実行したシェルの環境変数（`EPIC_DISPATCH_CLAUDE_CMD`・`CLD_DEFAULT_ARGS`）と、スクリプト自身の位置から求める `bin/cld` のパスである。②拾いたい誤りは、非ログインシェルで `cld` が解けず子が起動しないこと、親の `CLD_DEFAULT_ARGS` が子に届かないこと、値の空白・引用符が起動コマンドを壊してシェルが別の語として解釈すること、`EPIC_DISPATCH_CLAUDE_CMD` が空文字のまま子の端末を作ること。③通ることを許す入力は、`CLD_DEFAULT_ARGS='--dangerously-skip-permissions --remote-control'`（空白区切りの語）、`EPIC_DISPATCH_CLAUDE_CMD='cld-account b'`（引数付き）、空白を含む clone のパス（単一引用符で包まれる）、`CLD_DEFAULT_ARGS` 未設定（代入なしで進む）。④値に単一引用符を含む `CLD_DEFAULT_ARGS` など、これ以外の書き損じを網羅して塞ぐことは完了条件にしない（単一引用符を含む値は `shq` の標準の組み立てで渡し、それ以上の検査を足さない）。`EPIC_DISPATCH_CLAUDE_CMD` が前置きの代入を受け付けない形（`exec` で始まる文字列など）のときは `CLD_DEFAULT_ARGS` が渡らないが、範囲外とする。
