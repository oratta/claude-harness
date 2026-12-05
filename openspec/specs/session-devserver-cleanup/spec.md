# session-devserver-cleanup Specification

## Purpose
Claude のセッションが Bash ツールから起動したプロセス（dev サーバー等）を、セッション終了時（落ちたセッションは次のセッション開始時の掃除）に止める。目印の環境変数を持たないプロセスや目印を外して起動したものは止めない（issue #470）。

## Requirements

### Requirement: セッション開始時に目印を付ける

worktree プラグインの SessionStart フックは、セッションの持ち主である Claude Code プロセスを表す目印 `CLAUDE_SESSION_PROC_MARK=<claude_pid>.<start_token>` を、`export CLAUDE_SESSION_PROC_MARK=<claude_pid>.<start_token>` の 1 行として `CLAUDE_ENV_FILE` に追記するものとする（SHALL）。`start_token` は `LC_ALL=C TZ=UTC ps -o lstart= -p <claude_pid>` の出力から英数字以外を除いた文字列とし、目印付け・後始末・掃除のどこで計算しても `LC_ALL=C` と `TZ=UTC` を付けるものとする（SHALL）。持ち主が見つからない、または `CLAUDE_ENV_FILE` が未設定・書き込めないときは目印を書かず、フックは会話に何も出力せず exit 0 で終わるものとする（SHALL）。既存の `CLAUDE_ENV_FILE` の内容を上書きしてはならない（SHALL NOT）。

#### Scenario: Bash ツールから起動したプロセスが目印を持つ

- **GIVEN** SessionStart フックが目印を `CLAUDE_ENV_FILE` に追記した
- **WHEN** そのセッションの Bash ツールから `nohup python3 -m http.server 4021 &` を起動する
- **THEN** 起動した python3 の環境変数に `CLAUDE_SESSION_PROC_MARK=<そのセッションの値>` が含まれる

#### Scenario: ロケールが違っても同じ目印になる

- **GIVEN** 持ち主の Claude Code プロセスが動いている
- **WHEN** `LC_TIME=ja_JP.UTF-8` の環境と `LC_ALL=C` の環境でそれぞれ `start_token` を計算する
- **THEN** 両者は同じ値になり、掃除は持ち主を生きていると判定する

#### Scenario: CLAUDE_ENV_FILE が無い

- **GIVEN** `CLAUDE_ENV_FILE` が未設定
- **WHEN** SessionStart フックが走る
- **THEN** 何も書かず、標準出力に何も出さず exit 0 で終わる

### Requirement: セッション終了時に目印を持つプロセスを止める

SessionEnd フックは、フックの PID から親をたどって持ち主の Claude Code プロセスを特定して目印の値を計算し（フックのプロセス環境の変数には頼らない）、新しいセッションとして切り離した後始末プロセスにその値を渡して起動し、すぐ exit 0 で戻るものとする（SHALL）。後始末プロセスはフックの親とそのプロセスグループが終了しても動き続けるものとする（SHALL）。後始末プロセスは目印の持ち主の Claude Code プロセスの終了を最大 30 秒（既定値）待ち、終了していればそのセッションの目印を持つ自分のユーザーのプロセスとその子孫と、その目印の記録（裏に回した Bash のシェルの子孫として記録したもの）のうち同じ PID・同じ開始時刻・同じコマンド名で生きているものを止め、その目印の記録のファイルを消すものとする（SHALL）。持ち主が待ちの上限を過ぎても同じ開始時刻で生きていれば、何も止めず、記録も消さずに終わるものとする（SHALL）。後始末プロセス自身は目印を持たずに起動するものとする（SHALL）。この要件と以下の要件の待ち時間・間隔の既定値は、テスト用の環境変数（`SESSION_REAPER_OWNER_WAIT_SECS` / `SESSION_REAPER_TERM_GRACE_SECS` / `SESSION_REAPER_SWEEP_INTERVAL_SECS`）で変えられる。

#### Scenario: 正常終了で dev サーバーと子プロセスが止まる

- **GIVEN** セッションの Bash ツールから `wrangler dev`・`next dev`・`python -m http.server` をバックグラウンドまたは `nohup` で起動している
- **WHEN** セッションを正常に終了する
- **THEN** それらと子プロセス（workerd・esbuild 等）が全部止まり、`ps` で 0 本になる

#### Scenario: /clear では止めない

- **GIVEN** セッションの Bash ツールから dev サーバーを起動している
- **WHEN** `/clear` を実行し、SessionEnd が走るが Claude Code プロセスは続く
- **THEN** dev サーバーは止まらない

#### Scenario: メインが裏で起動して TaskStop した tail がセッション終了で止まる

- **GIVEN** メインのセッションが Bash ツールの `run_in_background` で `tail -n +1 -f <ログ> | grep -m1 DONE` を起動して記録され、そのシェルを TaskStop で止めたので tail の親が launchd になっている
- **WHEN** セッションを正常に終了する
- **THEN** その tail が止まり、ログに `trigger=session-end` を含む行が追記され、その目印の記録のファイルが消える

### Requirement: 落ちたセッションの目印を持つプロセスを定期的に止める

SessionStart フックは、前回の掃除から 10 分（既定値）以上たっていれば、切り離した掃除プロセスを起動するものとする（SHALL）。掃除プロセスは、目印の持ち主（PID と開始時刻の組）がもう存在しない目印を持つ自分のユーザーのプロセスとその子孫と、持ち主がもう存在しない目印の記録のうち同じ PID・同じ開始時刻・同じコマンド名で生きているものを止め、その記録のファイルを消すものとする（SHALL）。目印を持つプロセスが 1 本も無くても、記録のファイルがあれば処理するものとする（SHALL）。持ち主が生きている目印を持つプロセスと、その目印の記録は止めてはならない（SHALL NOT）。

#### Scenario: KILL で落ちたセッションの残りが止まる

- **GIVEN** セッションの Bash ツールから dev サーバーを起動したあと、そのセッションの Claude Code を KILL で落とした（SessionEnd は走っていない）
- **WHEN** 10 分以上たってから別のセッションが始まる
- **THEN** 掃除プロセスが残った dev サーバーを止める

#### Scenario: 動いている別セッションのプロセスは止めない

- **GIVEN** 別の Claude Code セッションが動いていて、その Bash ツールから dev サーバーを起動している
- **WHEN** 掃除プロセスが走る
- **THEN** その dev サーバーは止まらない

#### Scenario: 落ちたセッションの記録だけが残っている

- **GIVEN** 落ちたセッションの記録に、親が launchd になった tail が同じ開始時刻で載っていて、そのセッションの目印を持つプロセスは 1 本も残っていない
- **WHEN** 掃除プロセスが走る
- **THEN** その tail が止まり、ログに `trigger=sweep` を含む行が追記され、その記録のファイルが消える

### Requirement: 目印を持たないプロセスと環境変数を読めないプロセスは止めない

止める対象は、環境変数に対象の目印を持つ自分のユーザーのプロセスと、その子孫のうち環境変数が読めないものと、対象の目印の記録に載っていて同じ PID・同じ開始時刻・同じコマンド名で生きている自分のユーザーのプロセスに限るものとする（SHALL）。子孫は PPID をたどって求め、環境変数が読めて対象の目印を持たないプロセス（無い・空・別の値）に当たったら、そのプロセスも配下も見ない（打ち切る）ものとする（SHALL）。読めない子孫を加えるのは、目印ありから読めないプロセスだけを経由して届く範囲に限る。「環境変数が読めない」とは、`ps -ww -E -o command=` の出力に `[A-Za-z_][A-Za-z0-9_]*=` の形の語が 1 つも無いことをいう。次のものは止めてはならない（SHALL NOT）: 目印を持たず記録にも載っていないプロセス（launchd から起動した住人・ダッシュボード、端末から人が手で起動したもの）、別の目印を持つプロセス、他ユーザーのプロセス、環境変数が読めず目印を持つ祖先もおらず記録にも載っていないプロセス、目印を空にして起動したプロセスとその配下。

守備範囲: 入力は `ps -U <自分の uid>` で列挙した自分のユーザーのプロセスの一覧と、自分のセッションのフックが書いた記録だけとする。拾いたいのは、持ち主が終了した目印を持つプロセスと、そこから環境変数が読めないプロセスだけを経由して届く子孫と、裏に回した Bash のシェルの子孫として記録したもの。通す例は、launchd の住人、端末から手で起動したもの、他ユーザーのプロセス、目印を外して起動したものとその配下、目印を持つ祖先がおらず記録にも載っていない環境変数が読めないプロセス（前景のコマンドが `&` で切り離した OS 付属のプロセスを含む）。止め漏れは wt-clean の `kill_devserver_under` が最後に拾うので、止め漏れの報告のたびに判定規則を足していくことを完了条件にしない。

#### Scenario: 目印の無いプロセスは残る

- **GIVEN** launchd から起動した住人と、端末から人が手で起動した `python3 -m http.server` が動いている
- **WHEN** 後始末または掃除が走る
- **THEN** どちらも止まらない

#### Scenario: 他ユーザーのプロセスは候補に入らない

- **GIVEN** root が所有するプロセスが動いていて、その環境変数は読めない
- **WHEN** 後始末または掃除が走る
- **THEN** そのプロセスは止める候補に入らず、止まらない

#### Scenario: 環境変数を読めない子孫は止める

- **GIVEN** 目印を持つ node の子として `/bin/sh` が動いていて、その環境変数は読めない
- **WHEN** 後始末が走る
- **THEN** node と `/bin/sh` の両方が止まる

#### Scenario: 目印を空にしたプロセスで子孫の探索を打ち切る

- **GIVEN** 目印付きの node の子として目印を空にして起動した node がいて、その子として `/bin/sh`（環境変数が読めない）がいる
- **WHEN** 後始末が走る
- **THEN** 目印付きの node だけが止まり、目印を空にした node と `/bin/sh` は残る

#### Scenario: 記録の PID が別のプロセスに使い回されている

- **GIVEN** 記録に載っている PID が、開始時刻の違う別のプロセスに使われている
- **WHEN** 後始末または掃除が走る
- **THEN** そのプロセスは止まらない

### Requirement: 目印を外して起動したプロセスはセッション終了後も残る

目印を空にして（`CLAUDE_SESSION_PROC_MARK= <cmd>`）起動したプロセスは、セッションが終わっても止めてはならない（SHALL NOT）。この書き方を worktree プラグインの references に文書化するものとする（SHALL）。

#### Scenario: 目印を外した dev サーバーは残る

- **GIVEN** セッションの Bash ツールから `CLAUDE_SESSION_PROC_MARK= nohup python3 -m http.server 4021 &` を起動した
- **WHEN** セッションを正常に終了する
- **THEN** その python3 は動き続ける

### Requirement: TERM で止まらないプロセスは KILL で止める

後始末と掃除と SubagentStop の停止は、対象に TERM を送り、3 秒（既定値）待って生存確認し、生きていれば KILL を送るものとする（SHALL）。TERM と KILL の直前に、目印ありとして拾ったものは同じ PID が同じ目印を持っていることを、子孫として加えたものは同じ PID・同じコマンド名・同じ PPID であることを、記録から加えたものは同じ PID・同じ開始時刻・同じコマンド名であることを確かめ、違えば送らないものとする（SHALL）。信号は子孫を親より先に送るものとする（SHALL）。信号は PID ごとに送り、プロセスグループ宛ての信号・`pkill` / `killall` は使ってはならない（SHALL NOT）。

#### Scenario: TERM を無視するプロセス

- **GIVEN** 目印を持ち、TERM を無視するプロセスが動いている
- **WHEN** 後始末が走る
- **THEN** TERM のあと 3 秒で生存が確認され、KILL で止まる

### Requirement: 止めたプロセスをログに残す

後始末と掃除と SubagentStop の停止は、止めた各プロセスについて時刻・送ったシグナル（`TERM` / `KILL`）・PID・コマンド名・目印・起動の種類（`session-end` / `sweep` / `subagent-stop`）を 1 行ずつログファイルに追記するものとする（SHALL）。止めるものが無かったときも、その旨の 1 行を残すものとする（SHALL）。ただし SubagentStop は、そのサブエージェントの記録が 1 件も無ければ何も書かないものとする（SHALL。サブエージェントが終わるたびに行が増えないため）。ログの場所は `${CLAUDE_PLUGIN_DATA}/session-devserver-cleanup.log`、`CLAUDE_PLUGIN_DATA` が未設定なら `~/.claude/logs/session-devserver-cleanup.log` とし、ディレクトリが無ければ作るものとする（SHALL）。

#### Scenario: 止めたものがログに残る

- **WHEN** 後始末が目印を持つ python3 を TERM で止める
- **THEN** ログに `TERM pid=<pid> comm=<comm> mark=<値> trigger=session-end` を含む行が追記される（`<comm>` は `ps -o comm=` の basename。たとえば Homebrew の python3 では `Python` になる）

### Requirement: 裏に回った Bash の呼び出しだけを記録の対象にする

worktree プラグインは PostToolUse（Bash）のフックで、裏に回った呼び出し（入力に `backgroundTaskId` があるか、`tool_input.run_in_background` が真。`run_in_background` で起動したものと時間切れで裏に回ったものの両方）のときだけ記録するものとする（SHALL）。入力の JSON の空白の有無（`"run_in_background": true` と `"run_in_background":true`）で判定を変えてはならない（SHALL NOT）。裏に回った呼び出しでも回っていない呼び出しでも、会話に何も出力せず exit 0 で終わるものとし（SHALL）、記録の失敗でフックを失敗させてはならない（SHALL NOT）。

#### Scenario: 前景の呼び出しは記録しない

- **GIVEN** Bash ツールの前景の呼び出しが終わった（入力に `backgroundTaskId` が無く、`run_in_background` も真でない）
- **WHEN** PostToolUse のフックが走る
- **THEN** 記録のファイルは変わらず、標準出力に何も出さず exit 0 で終わる

#### Scenario: 空白の無い JSON でも裏の呼び出しとして記録する

- **GIVEN** PostToolUse の入力の JSON が空白を詰めた形で、`"run_in_background":true` を含む
- **WHEN** PostToolUse のフックが走る
- **THEN** その呼び出しのシェルの子孫が記録され、標準出力に何も出さず exit 0 で終わる

### Requirement: 裏に回した Bash のシェルの子孫を記録する

記録するのは、その呼び出しのシェルから PPID をたどった子孫（シェル自身は含めない）のうち、環境変数が読めないプロセスだけを経由して届く、環境変数が読めないプロセスとする（SHALL。「読めない」の定義は「目印を持たないプロセスと環境変数を読めないプロセスは止めない」の要件と同じ）。環境変数が読めるプロセス（目印の有無・値を問わない）とその配下は記録してはならない（SHALL NOT。目印を持つ dev サーバー等は今までどおり目印でセッション終了時と掃除に止まり、SubagentStop では止まらない）。各行にはそのプロセスの PID・開始時刻（`start_token` と同じ計算）・コマンド名と、シェルの PID・開始時刻・持ち主の欄を書き、ログと同じディレクトリの `session-proc-ledger/<目印の値>` に追記するものとする（SHALL）。

#### Scenario: 裏で起動した tail と grep が記録される

- **GIVEN** サブエージェント（`agent_id` が `a1`）が Bash ツールの `run_in_background` で `tail -n +1 -f <ログ> | grep -m1 DONE` を起動した
- **WHEN** PostToolUse のフックが走る
- **THEN** 記録に `tail` と `grep` の PID・開始時刻・コマンド名が、シェルの PID・開始時刻と持ち主の欄 `a1` とともに追記される

#### Scenario: 目印を外した子は記録しない

- **GIVEN** 裏で起動したシェルの子として、目印を空にして起動した python3 がいて、その子として `/bin/sleep` がいる
- **WHEN** PostToolUse のフックが走る
- **THEN** python3 と `/bin/sleep` は記録されない

#### Scenario: 目印を持つ dev サーバーは記録しない

- **GIVEN** サブエージェント `a1` が裏で `nohup node server.js &` を起動し、目印を持つ node の子として `/bin/sh`（環境変数が読めない）がいる
- **WHEN** PostToolUse のフックが走る
- **THEN** node と `/bin/sh` はどちらも記録されない（`a1` の SubagentStop では止まらず、セッション終了時に目印によって止まる）

### Requirement: 記録するシェルを呼び出しと突き合わせて決める

候補（持ち主の Claude Code の直接の子でグループのリーダーのシェル）の引数から最初の `eval '` と最後の `' < /dev/null` に挟まれた部分を取り出し（無ければ候補にしない）、`tool_input.command` の `'` を `'"'"'` に置き換えたものと完全に一致するシェルを今の呼び出しのものとする（SHALL）。一致が無いときに限り、両方から引用符・空白・`\012` を除いて比べ直してよい（MAY）。一方が他方を含むことで一致としてはならない（SHALL NOT）。

守備範囲: 入力は候補の引数と、入力の `tool_input.command`・`agent_id`。拾いたい誤りは、別の呼び出しのシェルを今の呼び出しのものとして記録すること。通す例は、同じコマンドの並行起動（`-`）、自分のシェルが先に終わった（`record-miss`）、同じコマンドで別の呼び出しのシェルだけが残ったときの取り違え（同じ待ち合わせなので許す）、引数の形が変わった（`record-miss`）。形が変わるたびに取り出し方を足すことを完了条件にしない。

#### Scenario: 自分のシェルが先に終わり、別のシェルがコマンドを一部に含む

- **GIVEN** サブエージェント `a1` が裏で起動した `make` のシェルが PostToolUse の前に終わっていて、持ち主の子にメインの前景の `make test` のシェル（取り出した部分が `make test`）だけが生きている
- **WHEN** `a1` の呼び出しの PostToolUse のフックが走る
- **THEN** `make test` のシェルの子孫は記録されず、ログに `record-miss` を含む 1 行が追記され、exit 0 で終わる

#### Scenario: 引用符と改行を含むコマンドが一致する

- **GIVEN** 裏で起動したコマンドが `'` と改行を含み、そのシェルが生きている
- **WHEN** PostToolUse のフックが走る
- **THEN** そのシェルがちょうど 1 本に決まり、その子孫が入力の `agent_id` の持ち主の欄で記録される

### Requirement: 突き合わせたシェルの本数で持ち主の欄を決める

今の呼び出しのシェルがちょうど 1 本に決まれば、持ち主の欄に入力の `agent_id`（無ければ `main`）を書くものとする（SHALL）。2 本以上なら全部の子孫を持ち主の欄 `-` で記録するものとする（SHALL）。1 本も見つからなければ記録せず、ログに `record-miss` を含む 1 行を残すものとする（SHALL）。

#### Scenario: 同じコマンドを並行に裏で起動した

- **GIVEN** サブエージェント `a1` と `a2` が同じコマンドを同時に裏で起動し、持ち主の子に取り出した部分が一致するシェルが 2 本ある
- **WHEN** `a1` の呼び出しの PostToolUse のフックが走る
- **THEN** 2 本のシェルの子孫が持ち主の欄 `-` で記録される

#### Scenario: シェルが見つからない

- **GIVEN** 持ち主の Claude Code の子に、取り出した部分が `tool_input.command` と一致するシェルが無い
- **WHEN** PostToolUse のフックが走る
- **THEN** 何も記録せず、ログに `record-miss` を含む 1 行が追記され、exit 0 で終わる

### Requirement: サブエージェント終了時に、そのサブエージェントが記録した終わったシェルの子孫を止める

worktree プラグインは SubagentStop のフックで、持ち主の欄が入力の `agent_id` と同じ記録のうち、記録したシェル（PID と開始時刻の組）がもう存在せず、記録したプロセスが同じ PID・同じ開始時刻・同じコマンド名で生きているものを止めるものとする（SHALL）。止める処理は新しいセッションとして切り離して起動し、フックはすぐ exit 0 で戻るものとする（SHALL）。記録したシェルがまだ生きている記録、持ち主の欄が `main` か `-` か別の `agent_id` の記録は止めてはならない（SHALL NOT）。SubagentStop は記録のファイルを書き換えないものとする（SHALL）。入力に `agent_id` が無いか空のときは、何も止めず、ログにも書かずに exit 0 で戻るものとする（SHALL。そのサブエージェントの記録はセッション終了時に止まる）。SubagentStop で止まるのは、記録の対象（環境変数が読めないプロセス）だけであり、目印を持つプロセスは止まらない。

#### Scenario: TaskStop で止めたシェルの tail がサブエージェント終了時に止まる

- **GIVEN** サブエージェント `a1` が裏で起動した `tail -n +1 -f <ログ> | grep -m1 DONE` が記録されていて、`a1` がそのシェルを TaskStop で止めたので tail の親が launchd になっている
- **WHEN** `a1` が終わり、SubagentStop のフックが走る
- **THEN** その tail が止まり、ログに `trigger=subagent-stop` を含む行が追記される

#### Scenario: まだ動いている裏のタスクは止めない

- **GIVEN** サブエージェント `a1` が裏で起動したシェルがまだ動いている
- **WHEN** `a1` の SubagentStop のフックが走る
- **THEN** そのシェルの子孫は止まらない

#### Scenario: 別のサブエージェントとメインの記録は止めない

- **GIVEN** メインのセッションと別のサブエージェント `a2` が裏で起動したシェルがどちらも終わっていて、その tail が記録されて残っている
- **WHEN** `a1` の SubagentStop のフックが走る
- **THEN** どちらの tail も止まらない
