## MODIFIED Requirements

### Requirement: 重なりの相手は状態の記録で決める

重なりの相手は、全エピックを横断して、`parent_worktree` が今のワークツリーで、`status` が `done` でなく、`worktree` が空でなく、issue の state が `closed` でない記録の子とする（MUST。state を読めない子と、止まった印のある子を含み、判定する子自身の記録は除く）。ただし、記録の `worktree` のディレクトリが無い子は相手にしてはならない（MUST NOT。worktree が無い子は作業を続けられず、記録だけが残ったものだから）。そのとき stderr に、その子・worktree のパス・記録を消すコマンド `epic-dispatch.sh reap <N>` を書いた `the worktree of <子> is gone` で始まる行を出す（MUST）。この子は、すでに並列の子どうしの重なりの知らせでも比べない（MUST）。`launch` はこの記録を消さない（MUST NOT。消すのは `reap`）。枠を使う子の数え方は変えない（MUST。worktree のディレクトリが無い子も、今までどおり枠に数える）。読めない記録・記録の無い起動部品のワークツリー・別の親ワークツリーが起動した子とは比べない。既存の手順の「動いている子」の意味は変えない。守備範囲は要件「launch の重なりの判定の守備範囲」のとおり。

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
- **WHEN** 子 11 の記録の `worktree` のディレクトリが無く、issue 11 が open で、子 11 の本文に欄が無いか、予定が候補 12 と重なる状態で `launch 400 12` を実行する
- **THEN** stdout は `launched 12`、stderr に子 11・worktree のパス・`epic-dispatch.sh reap 11` を含む `the worktree of 11 is gone` の行が出て、子 11 の記録は残り、子 11 の worktree に git を呼ばない

#### Scenario: worktree が消えた子だけが残っていれば欄の無い候補も起動する
- **WHEN** 同じリポジトリの記録が worktree のディレクトリが無い子 11 だけで、欄の無い子 12 を `launch 400 12` で渡す
- **THEN** stdout は `launched 12`

#### Scenario: worktree が消えた子も枠には数える
- **WHEN** 上限 1 で、worktree のディレクトリが無く issue が open の子 11 の記録がある状態で、欄の読める子 12 を `launch 400 12` で渡す
- **THEN** stdout は `deferred 12`（上限の後回し）

#### Scenario: worktree はあるが読めない相手は今までどおり後回しの理由にする
- **WHEN** 子 11 の worktree のディレクトリはあり、本文に欄が無いか git の差分を取れない状態で、欄の読める子 12 を `launch 400 12` で渡す
- **THEN** stdout は `deferred 12 overlap 11=(unreadable)`

### Requirement: エピックの手順書は触るファイルの欄を必須にし、重なりの後回しの扱いを定める

`references/epic.md` は、エピックの子 issue に `## 触るファイル` の欄を必須とし、repo 相対の実パス（ワイルドカードや広いディレクトリでない）で書くことを定めなければならない（MUST）。`references/epic-loop.md` の手順 1 は、これから渡す子と重なりの相手のうち、欄が無いか読めないものの issue に、欄を書き足してから `launch` に渡すこと、差分を読めない相手は、欄では解けないので、パスを添えて主に報告すること、worktree が消えた相手（stderr に `the worktree of <相手> is gone` の行が出る）は比べられないので、欄の書き足しも主への報告もせず、その行の `reap <N>` で記録を消すこと、相手が候補を間接に待っているときは、親が直接の依存を張ってから渡し直すこと、`overlap between running children` の行を受けても子を止めないことを定めなければならない（MUST）。状態表の規定は、後回しの子を `未起動（#N と <ファイル> が重なる）` と書き、相手が主の返事待ちのときだけ括弧の中の末尾に `。#N は主の返事待ち`、依存待ちのときだけ `。#N は依存待ち` を足すことを定める（MUST）。`tests/develop-skill.bats` でこれらの記述を確かめる（MUST）。

#### Scenario: 必須化と後回しの扱いが手順書にある
- **WHEN** `references/epic.md` の「作り方」と `references/epic-loop.md` の手順 1・状態表の規定を読む
- **THEN** 欄の必須・実パスの書き方・書き足してから渡すこと・差分を読めない相手を主に報告すること・worktree が消えた相手は `reap` で記録を消すこと・間接の依存を直接に張ること・並列の重なりで止めないこと・主の返事待ちか依存待ちの相手を載せる書き方がある
