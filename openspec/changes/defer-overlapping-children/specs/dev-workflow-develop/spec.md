## ADDED Requirements

### Requirement: launch は触る予定のファイルが動いている子と重なる子を後回しにする

`launch` は、`skipped` にならない子ごとに、空き枠の判定の前に、その子の触る予定のファイルを、同じリポジトリの動いている子と、同じ回にワークツリーまで作れた子の、予定とブランチの差分に突き合わせなければならない（MUST）。重なれば枠・記録・注意書きを使わず、`deferred <N> overlap <相手>=<候補側のパス>,… …` の 1 行を出す（MUST）。相手が読めないときは `<相手>=(unreadable)` とする。重なりの後回しは終了コードに影響しない（MUST）。

#### Scenario: 動いている子と同じファイルを触る予定の子を後回しにする
- **WHEN** 動いている子 11 と候補 12 の予定がどちらも `a/x.sh` を含む状態で `launch 400 12` を実行する
- **THEN** stdout は `deferred 12 overlap 11=a/x.sh`、子 12 のワークツリーも記録も注意書きも作られず、exit 0

#### Scenario: 同じ回に渡した子どうしは先の子だけを起動する
- **WHEN** 予定が重なる子 11・12 で `launch 400 11 12` を実行する
- **THEN** stdout は `launched 11` と `deferred 12 overlap 11=<パス>` の 2 行

#### Scenario: 後回しにした子と作れなかった子は相手にしない
- **WHEN** 先の子が後回しになったか、ワークツリーの作成に失敗したあとで、その子とだけ重なる子を判定する
- **THEN** 重なりでは後回しにならない

#### Scenario: 重ならない子は今までどおり起動する
- **WHEN** 動いている子 11 と予定も差分も重ならない子 12 で `launch 400 12` を実行する
- **THEN** stdout は `launched 12`

#### Scenario: 重なりの後回しは枠を使わない
- **WHEN** 空き枠 1 で、動いている子と重なる子 12 と、重ならない子 13 を `launch 400 12 13` で渡す
- **THEN** stdout は `deferred 12 overlap …` と `launched 13` の 2 行

### Requirement: 重なりの相手にする動いている子は状態の記録で決める

動いている子は、全エピックを横断して、`parent_worktree` が今のワークツリーで、`status` が `done` でなく、`worktree` が空でなく、issue の state が `closed` でない記録の子とする（MUST。state を読めない子と、止まった印のある子を含み、判定する子自身の記録は除く）。枠を使う子の数え方は変えない（MUST）。読めない記録・記録の無い起動部品のワークツリー・別の親ワークツリーが起動した子とは比べない（守備範囲の外）。

#### Scenario: 止まっている子とマージ待ちの子も相手にする
- **WHEN** 予定が候補と重なる子の記録が、`status` が `running` か `waiting`、`stop` が空・`stopped`・`stopped-seen`・`resumed` のいずれかで、issue が open である
- **THEN** どの場合も候補は後回しになる

#### Scenario: 相手が閉じたあとの launch で起動する
- **WHEN** 重なりで後回しにした子を、相手の issue が `closed` になってから再び `launch` に渡す
- **THEN** `launched <N>` になる

#### Scenario: 別の親ワークツリーの子とは比べない
- **WHEN** 予定が重なる子の記録の `parent_worktree` が別のワークツリーである
- **THEN** 重なりでは後回しにならない

### Requirement: 動いている子のブランチの差分も触るファイルに数える

`launch` は、動いている子の触るファイルに、記録の `worktree` の `origin/<記録の base>...HEAD` で変わったファイル（commit 済みの分。名前の変更は変更前と変更後の両方）を加えなければならない（MUST）。git が失敗した子は、読めない子とする（MUST）。未 commit の変更は見ない（守備範囲の外）。

#### Scenario: 予定外のファイルへ広がった子を差分で拾う
- **WHEN** 動いている子 11 の予定に無い `b/y.sh` が子 11 の差分にあり、候補 12 の予定が `b/y.sh` を含む
- **THEN** stdout は `deferred 12 overlap 11=b/y.sh`

#### Scenario: 差分を取れない子は読めない子とする
- **WHEN** 動いている子 11 の worktree で git が失敗し、同じリポジトリの候補 12 の予定が読める
- **THEN** stdout は `deferred 12 overlap 11=(unreadable)`

### Requirement: 触る予定のファイルは子 issue の触るファイルの欄から読む

`launch` は、子 issue の本文の、題名が「触るファイル」か「触る範囲」で始まる見出し（階層 1〜6）から、同じか上の階層の次の見出しまでを欄として、複数あれば合わせて読まなければならない（MUST）。バッククォートの中は空白で区切って `/` か拡張子を持つ語、外は拡張子を持つ語をパスとし、URL・`owner/repo#N`・`/` か `~` で始まる語は除く（MUST）。行番号・`#` 以降・先頭の `./`・末尾の `/` は落とし、`*`・`?`・`{`・`<` を含む成分から後ろは切る（MUST）。パスが 1 つも取れないか本文を取れない子は、読めない子とする（MUST）。

欄に書かれていない変更と、この書式に合わない書き方をすべて読むことは、守備範囲の外とする。

#### Scenario: 書式の違う欄を読む
- **WHEN** 欄が `## 触るファイル`・`### 触る範囲（推定）`・`## 触るファイル・関数` のどれかで、中に `` `a/x.sh:10-20` ``、`b/y.md`、`` `c/*.json` `` がある
- **THEN** 予定は `a/x.sh`・`b/y.md`・`c` である

#### Scenario: パスでない語は拾わない
- **WHEN** 欄に `https://example.com/a.md`、`oratta/claude-harness#1853`、`` `/develop` `` だけがある
- **THEN** その子は読めない子になる

#### Scenario: 次の見出しから先は欄に入れない
- **WHEN** `## 触るファイル` のあとの `## 受け入れ条件` に `` `z/w.sh` `` がある
- **THEN** 予定に `z/w.sh` は入らない

### Requirement: パスの重なりは成分の並びで比べる

`launch` は、同じリポジトリの子どうしだけを比べ、一方のパスの成分（`/` で区切った部分）の並びが、他方の成分の連続した並びとして現れるとき重なりとしなければならない（MUST）。広いディレクトリや裸のファイル名で後回しが増えることは通してよい（守備範囲の外）。

#### Scenario: ディレクトリと略記は重なりになる
- **WHEN** `p/q` と `p/q/r.sh`、`q/r.sh` と `p/q/r.sh`、`r.sh` と `p/q/r.sh` をそれぞれ比べる
- **THEN** どれも重なりになる

#### Scenario: 成分の途中の一致は重なりにしない
- **WHEN** `p/q.sh` と `p/qq.sh`、`p/q` と `p/q2/r.sh` をそれぞれ比べる
- **THEN** どれも重なりにならない

#### Scenario: 別のリポジトリの同じパスは重なりにしない
- **WHEN** 動いている子と候補のリポジトリが違い、予定のパスが同じである
- **THEN** 重なりでは後回しにならない

### Requirement: 触る予定のファイルが読めない子は同じリポジトリの子と同時に動かさない

`launch` は、候補が読めない子で、同じリポジトリに動いている子（同じ回にワークツリーまで作れた子を含む）がいれば、起動せずに `deferred <N> files-unreadable <相手>…` の 1 行を出さなければならない（MUST）。いなければ起動し、そのあとの同じリポジトリの子を、相手が読めない重なりとして後回しにする（MUST）。

#### Scenario: ほかの子が動いている間は起動しない
- **WHEN** 同じリポジトリの子 11 が動いている状態で、欄の無い子 12 を `launch 400 12` で渡す
- **THEN** stdout は `deferred 12 files-unreadable 11` で、ワークツリーは作られず、exit 0

#### Scenario: 動いている子がいなければ単独で起動する
- **WHEN** 動いている子がいない状態で、欄の無い子 11 と予定の読める子 12 を `launch 400 11 12` で渡す
- **THEN** stdout は `launched 11` と `deferred 12 overlap 11=(unreadable)` の 2 行

### Requirement: 候補の完了を待っている相手とは重なりで後回しにしない

`launch` は、重なる相手（読めない相手と、読めない候補の相手を含む）の open の `dependencies/blocked_by` に候補が直接あるとき、その相手を理由に候補を後回しにしてはならない（MUST NOT）。依存を読めないときは免除しない（MUST）。間接の依存は見ない（親が直接の依存を張って解く）。

#### Scenario: 候補を待って止まった相手とは重なっても起動する
- **WHEN** 動いている子 11 の open の `blocked_by` に 12 があり、11 と 12 の予定が重なる状態で `launch 400 12` を実行する
- **THEN** stdout は `launched 12`

#### Scenario: 依存を読めなければ後回しのまま
- **WHEN** 同じ状態で `blocked_by` の取得が失敗する
- **THEN** stdout は `deferred 12 overlap 11=<パス>`

### Requirement: すでに並列の子どうしの重なりは止めずに知らせる

`launch` は、同じリポジトリの動いている子どうしで、一方の差分が他方の予定か差分と重なるとき、stderr に `overlap between running children:` で始まり、両方の子と重なったパスを含む行を出さなければならない（MUST）。子を止めず、終了コードに影響しない（MUST）。`wait` では知らせない。

#### Scenario: 並列の子の重なりを stderr に出す
- **WHEN** 動いている子 11・12 の差分がどちらも `a/x.sh` を含む状態で、重ならない子 13 を `launch 400 13` で渡す
- **THEN** stderr に `overlap between running children:` と 11・12・`a/x.sh` を含む行が出て、stdout は `launched 13`、exit 0

### Requirement: エピックの手順書は触るファイルの欄を必須にし、重なりの後回しの扱いを定める

`references/epic.md` は、エピックの子 issue に `## 触るファイル` の欄を必須とし、repo 相対の実パス（ワイルドカードや広いディレクトリでない）で書くことを定めなければならない（MUST）。`references/epic-loop.md` の手順 1 は、欄が無いか読めない子と動いている子の issue に、本体が欄を書き足してから `launch` に渡すこと、`overlap between running children` の行を受けても子を止めないことを、状態表の規定は、相手が主の返事待ちの後回しの子を `未起動（#N と <ファイル> が重なる。#N は主の返事待ち）` と書くことを定めなければならない（MUST）。`tests/develop-skill.bats` でこれらの記述を確かめる（MUST）。

#### Scenario: 必須化と後回しの扱いが手順書にある
- **WHEN** `references/epic.md` の「作り方」と `references/epic-loop.md` の手順 1・状態表の規定を読む
- **THEN** 欄の必須・実パスの書き方・書き足してから渡すこと・並列の重なりで止めないこと・主の返事待ちの相手を載せる書き方がある

### Requirement: サブエージェント方式の W の並列でも同じ重なりの判定をする

`references/epic-worker-slots.md` は、新しい子の最初の W か同じ子の別の change の W を起こす前に、空き枠に加えて、触る予定のファイルを、動いている W と主の返事待ちで保留中の W の予定と差分に突き合わせ、重なるか予定が読めないなら `launch` と同じ規則（候補を直接待っている相手の免除を含む）で待ちに回すことを定めなければならない（MUST）。`references/epic-subagent.md` はこれを指す（MUST）。`tests/develop-skill.bats` で記述を確かめる（MUST）。

#### Scenario: サブエージェント方式の判定が手順書にある
- **WHEN** `references/epic-worker-slots.md` と `references/epic-subagent.md` を読む
- **THEN** 比べる相手（保留中の W を含む）・重なりと読めないときの待ち・直接の依存の免除があり、`epic-subagent.md` が `epic-worker-slots.md` の判定を指している

## MODIFIED Requirements

### Requirement: epic-dispatch.sh launch は空いた枠の分だけ子を起動し、残りを deferred で出す
`epic-dispatch.sh launch` は、子を起動する前に「枠を使っている子」を数え、上限（要件「epic-dispatch.sh は同時に枠を使う子の上限を環境変数か物理メモリから決める」）から枠を使っている子の数を引いた空き枠（0 未満なら 0。例えば上限 2・使用中 3 なら 0）の分だけ子を起動しなければならない（MUST）。これは要件「epic-dispatch.sh はエピックの子の経路判定・起動・待ち受けを LLM なしで行う」の `launch` の呼び出し順と `launched` / `skipped` / `failed` の判定を書き換えず、出力の語に `deferred <N>` を加え、create を呼ぶ前の判定に空き枠を加えるものである。

「枠を使っている子」は、`orca worktree list --json` のワークツリーのうち、`repoId` が今のワークツリーと同じ・`parentWorktreeId` が今のワークツリーの id（`orca worktree current --json` の `.result.worktree.id`）・`isArchived` が true でない・`linkedIssue` があるもので、さらに次をすべて満たすものとする（MUST）: `workspaceStatus` が `completed` でない（完了の印が無い）／`comment` が `epic-stopped` でも `epic-stopped-seen` でもない（主の返事待ちで止まった印が無い）／`gh api repos/{owner}/{repo}/issues/<linkedIssue> --jq .state` が `closed` でない。`gh` が非 0 で終わったか出力が `open` / `closed` 以外のときは、その子を枠を使っている子として数え、stderr にその子を出す（MUST。メモリを守る側に倒す）。今のワークツリーの id が取れないときは枠を使っている子を 0 件とし、stderr にその旨を出す（SHALL）。

引数の子は先頭から順に処理し、同じ呼び出しで処理済みの番号と、一覧に同じ子のワークツリーがある子は、今までどおり `skipped <N>` を出して空き枠を減らさない（MUST）。それ以外の子は、要件「launch は触る予定のファイルが動いている子と重なる子を後回しにする」の判定を先に受け、そこで後回しになれば空き枠を減らさない（MUST）。後回しにならなければ、空き枠が 1 以上なら `orca worktree create` 以降に進み、結果が `launched` でも `failed` でも空き枠を 1 減らす（MUST）。空き枠が 0 なら `orca worktree create` を呼ばず、注意書きも投稿せず、stdout に `deferred <N>` の 1 行を出す（MUST）。`deferred` は失敗ではなく、`failed` が 0 件なら exit 0 で終わる（MUST）。`launch` は stderr に、上限・その出どころ（`EPIC_DISPATCH_MAX_PARALLEL` か物理メモリか既定の 2 か）・枠を使っている子の番号を 1 行で出す（SHALL。全部が後回しになったときに、何が枠を塞いでいるかを主に示すため）。`EPIC_DISPATCH_MAX_PARALLEL` の値が誤っているときは、`orca` も `git` も呼ばず、子を 1 件も作らずに exit 1 で終わる（MUST）。

この要件の入力は、`orca worktree current --json` の `id` と `repoId`、`orca worktree list --json` の `repoId`・`parentWorktreeId`・`isArchived`・`linkedIssue`・`workspaceStatus`・`comment`、`gh` が返す子 issue の state、本体が渡す子の番号の並びである。拾いたい誤りは、上限を超えて子を起動すること、閉じた子・完了の印の子・止まった子が枠を塞いで後回しの子がいつまでも起動されないこと、後回しにした子が出力に出ずに親が見失うことである。次は通してよく、この要件では止めない: 主の返事待ちから戻った子（`epic-resumed`）の分だけ一時的に上限を超えること／`launch` が数えたあと、起動するまでのあいだに子が閉じること／別の親ワークツリーから同じリポジトリで起動された子は数えないこと／`failed` で create まで進まなかった子にも空き枠を使うこと。すり抜ける入力が見つかるたびに塞ぐことは、この要件の完了条件としない。

`plugins/dev-workflow/tests/epic-dispatch.bats` は、`orca`・`gh` のスタブで次の Scenario を確かめなければならない（MUST）。この要件と dev-workflow-epic-state の `launch` の Scenario の子は、特に書かないかぎり、触る予定のファイルが読めて互いに重ならないものとする。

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

**Orca 経路**: `epic-loop.md` の手順 1 に、`launch` の出力に `deferred <N>`（上限に達したか、動いている子と触る予定のファイルが重なる・触る予定のファイルが読めないために起動しなかった子。後回しの子。上限以外は行に理由が続く）があること、上限は `EPIC_DISPATCH_MAX_PARALLEL`（無ければ物理メモリから決める既定値）であることを書く。手順 2 に、後回しの子は `wait` の位置引数（動いている子）にも `--watch-done`（片付け待ちの子）にも入れないことを書く。`epic-loop.md` の手順 3（`done` を処理したあと）と `epic-stop.md` の手順 8（`stopped` を処理したあと）に、後回しの子が残っていれば、2 に戻る前に依存の解けた開いた子を `launch` に渡し直す（起動済みの子は `skipped`、枠がまだ無ければまた `deferred`）ことを書く。手順 4 の依存グラフを読み直して解けた子を `launch` する処理が後回しの子も含むことを書く。`completed` 以外で閉じたときも枠は空くので、見送りの子を前提にしていた子を除いて、後回しの子が残っていれば 2 に戻る前に依存の解けた開いた子を `launch` に渡し直すことを書く。後回しの子を `launch` に渡し直すときは、最初に渡したときと同じ `--note` を付けること（後回しの子には注意書きが投稿されていない）を書く。`launch` のあと動いている子も片付け待ちの子も 0 件なのに後回しの子が残るときは、`wait` を呼ばずに主に報告し、報告に `launch` の stderr の枠を使っている子の行と、理由の付いた `deferred` の行を添えることを書く。後回しの子の一覧はどこにも保存せず、起動し直した親（手順 7）は依存の解けた開いた子を `launch` に渡した出力で後回しの子を知ることを書く。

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
- **THEN** 動いている子も片付け待ちの子も 0 件で後回しの子が残るとき、`wait` を呼ばずに `launch` の stderr と理由の付いた `deferred` の行を添えて主に報告することが書かれている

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
