# セッション終了時に、そのセッションが起動したプロセスを止める（issue #470）

Claude のセッションが Bash ツールから起動した dev サーバー（`wrangler dev` / `next dev` / `python -m http.server` など）は、
セッションが終わっても親を launchd に付け替えて残り続ける。wt-clean の `kill_devserver_under` はワークツリーを消すときにしか
走らないので、作業が終わってから片付けるまでの数日から数週間は何も止まらない。そこで止めるタイミングをセッション終了時に移した。
壊してはいけない決まりは `specs/worktree-session-proc-cleanup.md`、スクリプトは `plugins/worktree/scripts/session-proc-*.sh`。

ワークツリー以外（メインリポジトリ）のセッションでも動く。worktree プラグインに置いたのは、プロセスを止める既存の処理と
SessionStart フックがここにあるためで、ワークツリー専用という意味ではない。

## 仕組み

| いつ | スクリプト | 何をするか |
|---|---|---|
| SessionStart（startup / resume / clear） | `session-proc-mark.sh` | 親をたどってセッションの持ち主の Claude Code プロセスを見つけ、`export CLAUDE_SESSION_PROC_MARK=<claude_pid>.<start_token>` を `CLAUDE_ENV_FILE` に 1 行追記する。Bash ツールから起動したプロセスは、ツールの種類を問わずこの目印を環境変数として引き継ぐ |
| SessionStart（前回から 10 分以上たっていれば） | 同上 → `session-proc-reaper.sh --sweep` | 持ち主（PID と開始時刻の組）がもういない目印のプロセスを止める。KILL やクラッシュで SessionEnd が走らなかったセッションの分を拾う |
| SessionEnd | `session-proc-end.sh` → `session-proc-reaper.sh --session-end <mark>` | フックは目印を計算して後始末を切り離して起動し、すぐ戻る（SessionEnd の持ち時間は 1.5 秒で、プラグインの `timeout` では延びない）。後始末は持ち主の Claude Code の終了を最大 30 秒待ち、終了していればその目印のプロセスを止める。`/clear` や `/resume` で同じプロセスが続いていれば止めない |
| PostToolUse（Bash。裏に回った呼び出しだけ） | `session-proc-mark.sh` | 裏に回った Bash のシェルの子孫のうち環境変数が読めないもの（`tail` 等）を記録する（下の「裏に回した Bash の下に残る tail」）。裏に回っていない呼び出しは文字列の判定だけで抜ける |
| SubagentStop | `session-proc-end.sh` → `session-proc-reaper.sh --subagent-stop <mark> <agent_id>` | そのサブエージェントが記録したもののうち、記録したシェルがもう終わったものを止める。フックは切り離して起動してすぐ戻る |

`start_token` は `LC_ALL=C TZ=UTC ps -o lstart=` から英数字以外を除いたもの（`TZ=UTC` は、`lstart` が `TZ` の現地時刻で出て環境ごとにずれるのを防ぐ）。`LC_ALL=C` を外すと macOS では曜日や日付の書式がロケールで
変わり、目印付けと生存判定が別のロケールで走ったときに、生きている持ち主を「もういない」と判定して動いているセッションの
dev サーバーを止めてしまう。

止め方は `kill_devserver_under` と同じで、TERM → 3 秒待つ → 生きていれば KILL。信号を送る直前に、目印ありとして拾ったものは
同じ目印を、子孫として加えたものは同じコマンド名・同じ親 PID を持っているかを読み直し、違えば送らない（PID の使い回し対策）。
送る順は子を親より先にする（親を先に止めると、環境変数が読めない子は親 PID が 1 に変わって読み直しで外れ、止まらずに残るため）。
TERM を無視する読めない子のうち下の記録に無いものは、親が TERM で先に終わると同じ理由で KILL されずに残る（止めない側に倒れる限界。wt-clean が最後に拾う）。
セッション終了時と掃除は、目印で選んだものに、下の記録から選んだもの（同じ PID・同じ開始時刻・同じコマンド名で生きているもの）を足して止める。
両方で選ばれた読めない子孫は、止める順を変えずに記録の側の照合（開始時刻とコマンド名）を使う。親 PID に頼らないので、シェルが先に終わっても止まる。

## 裏に回した Bash の下に残る tail（記録）

Bash ツールのシェルは目印を引数の中で export するので、シェルの下の `tail`・`grep`・`/bin/sleep` のような OS 付属の
プロセスは、目印を継いでいても環境変数が読めず、目印でたどれない。裏に回した `tail -n +1 -f <file> | grep -m1 DONE` を
TaskStop で止めるとシェルだけが終わり、`tail` は親 PID 1 で残り続けていた。そこで、裏に回した時点で子孫を記録しておく。

- **いつ記録するか**: PostToolUse（Bash）で、`tool_input.run_in_background` が真か `tool_response.backgroundTaskId` がある呼び出し（時間切れで裏に回ったものも含む）だけ。入力の文字列に `"backgroundTaskId"` も `"run_in_background"[[:space:]]*:[[:space:]]*true` も無ければ、reaper を読み込まず JSON も解かずに抜ける。当たったら JSON を解いて確かめ直す。会話には何も出さない
- **どのシェルか**: 持ち主の Claude Code の直接の子でプロセスグループのリーダーのシェルのうち、引数の最初の `eval '` と最後の `' < /dev/null` に挟まれた部分が、`tool_input.command` を Claude Code の引用の形（`'` → `'"'"'`、改行 → `\012`）にしたものと完全に一致するもの。空白や引用符だけが違うもの、一方が他方を含むだけのものは別のコマンドなので一致としない。一致するものが無ければ記録せず、ログに `record-miss` を残す
- **何を記録するか**: そのシェルの子孫のうち、環境変数が読めないものだけを経由して届く読めないもの。シェル自身、環境変数が読めるもの（目印を持つ dev サーバー、`CLAUDE_SESSION_PROC_MARK=` で外したもの）とその配下は記録しない（目印を持つものは今までどおり目印の側でセッション終了時に止まる）。記録する開始時刻は、子孫を特定したのと同じ 1 回の `ps` の値（あとから PID ごとに読み直すと、間に別のプロセスへ渡った PID を記録してしまう）
- **記録しない呼び出し**: コマンドの文字列に `CLAUDE_SESSION_PROC_MARK` が書いてあるもの（`CLAUDE_SESSION_PROC_MARK= nohup /bin/sleep …`、`CLAUDE_SESSION_PROC_MARK= ssh -N -L …`）。OS 付属のコマンドは環境変数が読めず、目印を外したことをプロセスの側から見分けられないため、呼び出しごと記録しない。同じ呼び出しに書いた `tail` も記録されない。スクリプトの中に書いた指定は見分けられないので、呼び出しのコマンドに書く
- **どこに**: ログと同じディレクトリの `session-proc-ledger/<mark>` に 1 行 1 プロセス。行は `<pid> <開始時刻> <シェルの pid> <シェルの開始時刻> <持ち主の欄> <comm>`。持ち主の欄は入力の `agent_id`（サブエージェント）、無ければ `main`。一致するシェルが 2 本以上（同じコマンドの並行起動）か `agent_id` の形が合わなければ `-`（セッション終了時だけ止める）
- **SubagentStop で止める範囲**: 持ち主の欄がそのサブエージェントの `agent_id` と同じで、記録したシェル（PID と開始時刻）がもういないものだけ。シェルが生きているもの（裏のタスクがまだ動いている）、`main` と `-` の記録、別のサブエージェントの記録は止めない。記録のファイルは書き換えない。入力に `agent_id` が無い・空なら何もしない
- **セッション終了時と掃除**: 持ち主の終了を確かめてから記録のものも止め、その目印の記録のファイルを消す。掃除は、目印を持つプロセスが 1 本も残っていなくても、持ち主のいない目印の記録のファイルがあれば処理して消す
- **止まらないもの**: 前景のコマンドが `&` で切り離したもの（シェルがすぐ終わり、記録の機会が無い）、記録したあとに生まれた子、目印を持つ dev サーバーとその配下（SubagentStop では止まらず、セッション終了時に目印の側で止まる）、引数に `NAME=` の語を持つ中間のプロセスの配下（例: `grep` が zsh の関数として ugrep をサブシェルで動かす環境では、そのサブシェルが読めるものになり、配下は記録されない。`tail` はシェルの直接の子なので記録され、`tail` が止まれば `grep` 側は入力が終わって抜ける）。シェルの引数の形が変わって一致するシェルが見つからないときは記録せず、ログに `record-miss` を残す（止め漏れは今までと同じ状態に戻るだけで、誤って止めることはない）

## 止まるもの・止まらないもの

止まるのは、自分のユーザーのプロセスのうち、環境変数に目印を持つもの、そこから環境変数が読めないプロセスだけを経由して
届く子孫、裏に回した Bash の呼び出しで記録したもの（上の節。親が launchd に付け替わっていても止まる）。「環境変数が読めない」は、`ps -ww -E -o command=` の出力に `NAME=value` の形の語が 1 つも無いことをいう。
macOS では `/bin/sh` や `/bin/sleep` などの Apple 同梱のバイナリと root のプロセスは、`ps -E` でも環境変数が返らない。

- **Bash ツールから起動したものは種類を問わず止まる。** dev サーバーに限らず、Bash ツールから起動した子の Claude Code、`code` CLI で開いたエディタなども、セッションの目印を引き継いでいるので止まる。そのエディタや端末の中で人が手で起動したプロセスも、目印を継いでいれば同じく止まる（`open -a Terminal` で開いた端末や既存の tmux の中は継がない）。エディタや端末を Bash ツールから開くときは `CLAUDE_SESSION_PROC_MARK= code .` のように目印を空にして開く
- **子の Claude Code の配下は子の目印で動く。** 子のセッションの SessionStart が目印を付け直すので、親のセッションが終わって止まるのは子の Claude Code 本体と、親の目印を引き継いだものだけ
- **止まらないもの**: 目印を持たないプロセス（launchd から起動した住人・ダッシュボード、端末から人が手で起動したもの（Bash ツールから開いたエディタや端末の中を除く）、Orca や端末から起動した Claude Code）、別のセッションの目印を持つプロセスで持ち主が生きているもの、他ユーザーのプロセス、目印を外して起動したものとその配下
- **環境変数が読めず、目印を持つ祖先もいないプロセスは、記録したものを除いて止まらない。** 例えば Bash ツールのシェルが直接 `exec` した `/bin/sleep`。親が launchd に付け替わったあとは、どのセッションのものか判別できない（記録したものは、PID・開始時刻・コマンド名の一致で判別して止める）
- **引数に `NAME=` の形の語を持つ Apple 同梱のバイナリは「読める・目印なし」と判定され、そこで探索が止まる。** 例: `/bin/sh -c "FOO=1 cmd"` や `/usr/bin/env FOO=1 cmd` の配下のうち環境変数が読めないものは止まらない（目印を継いだものは根として止まる）。止めない側に倒れるので事故にはならない
- **止め漏れは wt-clean の `kill_devserver_under` が最後に拾う。** 止め漏れの報告があっても、そのたびに判定規則を足していくことはしない（守備範囲の外）

wt-clean の `kill_devserver_under` はワークツリーのパス配下で動くプロセスを対象にして、シェルとエディタを除外する。
ここでの後始末は目印を持つプロセスとその読めない子孫、裏に回した Bash の呼び出しで記録したものを対象にし、シェルを除外しない（目印の配下の `/bin/sh` は止める）。
対象の母集団が違う（パス配下と、目印・記録）ので、除外の基準が違っても矛盾しない。

## サーバーを立てたままセッションを閉じたいとき

目印を空にして起動する。

```bash
CLAUDE_SESSION_PROC_MARK= nohup npm run dev >/tmp/dev.log 2>&1 &
```

空の目印を持つプロセスは「環境変数が読めて目印を持たない」ので、それ自体もその配下も止まらない。
`/bin/sleep` や `ssh` のような OS 付属のコマンドを裏で起動したときも、呼び出しごと記録しないので止まらない。

`env -i` で環境を空にして起動するのは目印を外したことにならない。環境変数が 1 つも無いプロセスは「読めない」と区別できず、
目印を持つプロセスの配下にいれば止まる。外したいときは上の書き方を使う。

## ログ

止めた各プロセスを 1 行ずつ残す。何も止めなかったときも `none` の 1 行を残す。

```
2026-09-25T01:23:45Z TERM pid=12345 comm=node mark=88032.FriSep251011182026 trigger=session-end
2026-09-25T01:23:48Z KILL pid=12346 comm=workerd mark=88032.FriSep251011182026 trigger=session-end
2026-09-25T01:30:00Z none mark=- trigger=sweep
2026-12-04T02:00:00Z TERM pid=23456 comm=tail mark=88032.FriSep251011182026 trigger=subagent-stop
2026-12-04T02:00:00Z record-miss mark=88032.FriSep251011182026 agent=main trigger=post-tool-use
```

- 場所: `${CLAUDE_PLUGIN_DATA}/session-devserver-cleanup.log`。`CLAUDE_PLUGIN_DATA` が無ければ `~/.claude/logs/session-devserver-cleanup.log`。1MB を超えたら 1 世代だけ `.1` に回す
- 種類: `TERM` / `KILL`（送った信号）、`GONE`（送る直前の読み直しで別のプロセスになっていた・もういなかった）、`none`（止めるものが無かった。`reason=owner-alive` は持ち主がまだ生きていたので止めなかった）、`no-owner`（フックが持ち主の Claude Code を見つけられず、目印を付けなかった・後始末を起動しなかった）、`record-miss`（裏に回った Bash の呼び出しに一致するシェルが見つからず記録しなかった。続くなら Claude Code のシェルの引数の形が変わった）
- `trigger`: `session-end`（セッション終了時）、`sweep`（掃除）、`subagent-stop`（サブエージェントの終了時。記録のうちそのサブエージェントのものを処理したときだけ書く。記録が 1 件も無ければ何も書かない。記録はあったが止めるものが無ければ `none mark=<mark> agent=<agent_id> trigger=subagent-stop`）、`post-tool-use`（記録。書くのは `record-miss` と `no-owner` だけで、記録できたときは書かない）
- `comm` は `ps -o comm=` の basename。macOS の Homebrew の `python3` は `Python` になる（`Python.app` の実行ファイルに exec するため）
- 掃除の間隔を判定するスタンプファイル `session-devserver-cleanup.sweep-stamp` もログと同じディレクトリに置く

## テスト用の環境変数

本番で設定する想定はない。`plugins/worktree/tests/session-proc-cleanup.bats` が使う。

| 環境変数 | 既定 | 何を変えるか |
|---|---|---|
| `SESSION_REAPER_OWNER_WAIT_SECS` | 30 | 後始末が持ち主の終了を待つ上限 |
| `SESSION_REAPER_TERM_GRACE_SECS` | 3 | TERM から生存確認までの待ち |
| `SESSION_REAPER_SWEEP_INTERVAL_SECS` | 600 | 掃除の最小間隔 |
| `SESSION_REAPER_PS_FIXTURE_DIR` | 未設定 | `ps` を実行せず、このディレクトリの固定出力（`ps-env.txt` / `ps-comm.txt` / `lstart.txt` / `ps-args.txt`（pid ppid pgid command。記録のシェル探し））を読む。このときは信号を送らず `DRY` 行をログに書くだけ |
| `SESSION_REAPER_LOG_DIR` | 未設定 | ログとスタンプファイルの置き場所 |
| `SESSION_REAPER_HOOK_PID` | フック自身の PID | 持ち主の Claude Code を探し始める PID |
