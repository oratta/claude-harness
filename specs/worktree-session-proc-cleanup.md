# worktree のセッション終了時のプロセスの後始末

## 目的

裏に回した Bash の下に残る `tail` などを止めながら、他のセッションのプロセスや、残すつもりで起動したプロセスを止めないための決まり。

## 壊してはいけない決まり

- 裏に回っていない Bash の呼び出しでは、記録も出力もせず exit 0 で終わる。テスト: plugins/worktree/tests/session-proc-cleanup.bats「mark.sh PostToolUse: foreground call writes nothing, outputs nothing, exit 0」
- 記録するのは、その呼び出しのシェルの子孫のうち環境変数が読めないものだけ。シェル自身、目印を持つ dev サーバー、目印を空にしたものとその配下は記録しない。テスト: plugins/worktree/tests/session-proc-cleanup.bats「record: the shell itself, empty-mark child and its subtree, marked node and its /bin/sh are not recorded」
- コマンドに `CLAUDE_SESSION_PROC_MARK` を書いた呼び出しは、呼び出しごと記録しない（OS 付属のコマンドは、目印を外したことをプロセスの側から見分けられない）。テスト: plugins/worktree/tests/session-proc-cleanup.bats「record: a command that clears the mark itself is not recorded (its OS-bundled child is unreadable)」
- 今の呼び出しのシェルは、取り出したコマンドの一致で決める。一方が他方を含むだけのもの、空白や引用符だけが違うものは一致とせず、一致するシェルが無ければ記録しない。テスト: plugins/worktree/tests/session-proc-cleanup.bats「record: 'make' does not match a shell running 'make test' or 'maketest'」 テスト: plugins/worktree/tests/session-proc-cleanup.bats「record: a shell whose command differs only in whitespace or quotes is another command -> record-miss」
- サブエージェントの終了時に止めるのは、そのサブエージェントが記録し、記録したシェルがもういないものだけ。テスト: plugins/worktree/tests/session-proc-cleanup.bats「subagent-stop: only a1's records whose shell is gone are stopped; ledger untouched」
- 持ち主が生きているあいだは、セッション終了の後始末は何も止めず、記録も消さない。テスト: plugins/worktree/tests/session-proc-cleanup.bats「ledger session-end: owner alive -> nothing stopped and the ledger is kept」
- 記録した PID でも、開始時刻が違えば止めない（PID の使い回し）。テスト: plugins/worktree/tests/session-proc-cleanup.bats「real ledger: a recorded pid whose start time differs is not stopped」
- 記録する開始時刻は、子孫を特定した一覧の時点のもの。あとから読み直した値を記録しない。テスト: plugins/worktree/tests/session-proc-cleanup.bats「record: the start time is the one in the listing that identified the descendant, not a later read」
- 目印の側で子孫として選ばれた PID に有効な記録があれば、止める順を変えずに記録の照合で止める（シェルが信号より先に終わっても残さない）。テスト: plugins/worktree/tests/session-proc-cleanup.bats「real ledger: a recorded tail also selected as desc is stopped even if its shell exits before the signal」

## 守らないもの

- 前景のコマンドが `&` で切り離したもの、記録のあとに生まれた子、目印を外す指定をスクリプトの中に書いたものは、記録の判定では見分けない。Claude Code のシェルの引数の形が変わったときは記録せずに終わる。報告のたびに判定を足すことを完了条件にしない

## 入口

- plugins/worktree/scripts/session-proc-mark.sh
- plugins/worktree/scripts/session-proc-end.sh
- plugins/worktree/scripts/session-proc-reaper.sh
