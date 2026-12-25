# dev-workflow の別プロジェクトのプロセスの停止を止める hook

## 目的

別のプロジェクトで動いているプロセスを止めて、ほかの作業を壊すのを、実行の前に防ぐ。元の決まりは `rules/dev-server.md`。

守備範囲: 入力は、Claude Code が PreToolUse の hook に渡す Bash のコマンド文字列と作業ディレクトリ。拾いたい誤りは、ポートを空けるためなどに、相手の持ち主を確かめずに止めること。

## 壊してはいけない決まり

- `kill <PID>`・`lsof` で調べたポートの相手への `kill`（変数・`for`・`xargs` を経たものを含む）・`pkill`・`killall`・`kill-port` の相手に、別の git リポジトリで動くプロセスがあれば拒否し、PID と場所を理由に書く。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「deny: stopping a process of another project by pid, port, variable, xargs, pkill and kill-port」
- プロセスグループへの `kill` は、グループの全部のプロセスで判定する。自分の全部のプロセスを止める `kill -9 -1` は拒否する。テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「deny: a process group of another project, and every process at once」
- プロセスの持ち主は、hook に渡る作業ディレクトリと `CLAUDE_PROJECT_DIR` のリポジトリと比べる。同じコマンドの中の `cd` では変わらない。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「deny: moving to the other project in the same command does not make its process ours」
- 同じリポジトリ（別の worktree を含む）・git の外・一時領域で動くプロセスと、このセッションが起こしたプロセスは通す。作業ディレクトリと `CLAUDE_PROJECT_DIR` のどちらも git の外なら判定しない。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「pass: processes of this project, its worktree, a non-repository, a temp area, or this session」
- 同じリポジトリのサブモジュールと、Homebrew の置き場（`/opt/homebrew`・`/usr/local`。それ自体が git リポジトリのことがある）で動くプロセスは通す。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「pass: processes in a submodule and in the Homebrew prefix」
- 生存を見るだけの `kill -0`・`pkill -0`、`kill -l`、相手を読み取れない `kill`、`kill` に触れるだけの文は通す。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「pass: liveness checks, unreadable targets, and text that only mentions kill」
- 表示名を変えて環境変数を読めないプロセス（Next.js の `next-server` など）は、同じリポジトリで動く親の環境変数で判定する。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「deny: a renamed child (next-server style) is judged by its parent; ours still passes」
- 変数と `for` に並べた 2 つ目以降の PID とポートも見る。`LISTEN` で絞らない `lsof` では、つないでいる側も見る。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「deny: the second pid or port in a variable or a for list, and a client on the port」
- 親をたどっても環境変数を読めないプロセスは、誰が起こしたか決められないので通す。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「pass: a process whose environment cannot be read is not judged」
- コマンド文字列は、引用符の中の文・ヒアドキュメントの本文・コメントをコマンドと読まない。丸括弧の中の `cd` は外に及ばない。3 つのプラグインの `shell_words.py` は同じ中身にする。 テスト: tests/hook-shell-words.bats「quoted text, heredoc bodies and comments are not commands; subshell cd stays inside」 テスト: tests/hook-shell-words.bats「shell_words.py is identical in the three plugins」
- 中で失敗したら知らせて通す。使うコマンドや部品の欠落は 1 セッションに 1 回だけ知らせ、python3 が無いときは黙って通す。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「failure: unreadable input, a missing part and a crash pass with one line; no python3 is silent」
- 切れるのは hook の環境変数 `DEV_WORKFLOW_PROCESS_GUARD=off` だけ。 テスト: plugins/dev-workflow/tests/bash-rule-guard.bats「switch: off in the hook environment passes」

## 守らないもの

- OS 付属の bash や python など、環境変数を読めないプログラムで動く別プロジェクトのプロセス
- `/clear` の前に別のリポジトリで自分が起こしたプロセスを止めること（セッション ID が変わるので拒否される。既知の止めすぎ）
- `bash -c '…'`・`eval`・スクリプトファイル・別の言語の中での実行と、値を読み取れない変数
- 書き方の穴を塞ぎ切ること。この hook はセキュリティの境界ではない

## 入口

- plugins/dev-workflow/hooks/bash-rule-guard.sh
- plugins/dev-workflow/hooks/shell_words.py
