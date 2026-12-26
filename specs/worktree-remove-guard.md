# 作業中のワークツリーの削除を止める hook

## 目的

使っている途中のワークツリーが片付けのコマンドで消え、未コミットの変更や、コミットに残らない作業が失われるのを、実行の前に防ぐ。

守備範囲: 入力は、Claude Code が PreToolUse の hook に渡す Bash のコマンド文字列・作業ディレクトリ・会話ログのパス。拾いたい誤りは、Claude が Bash に直接打つ `git worktree remove` と `orca worktree rm`（`cd` のあと・`git -C`・`sudo` などの前置き・`xargs` 経由・`$( )` とバッククォートの中を含む）で、作業中のものを消すこと。

## 壊してはいけない決まり

- 対象に、動いているプロセス・24 時間以内の会話ログ・ロック・未コミットの変更のどれかがあれば拒否する。拒否の文に、見つけたものと、代わりにすることを書く。プロセスは番号と名前だけを出し、引数は出さない。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「deny: each sign of work stops git worktree remove and orca worktree rm」
- どれも無いもの・ほかの操作・文の中の文字・git 自身が断る形は通す。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「pass: no signs, other subcommands, text, and what git itself refuses」
- 一時領域の下は、調べずに通す。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「pass: a comparison tree in a temp area, even with signs」
- 自分のセッションの会話ログと、次のプロセスは数えない: hook を起こした claude とその祖先・この hook とその子孫・claude の直下でグループが claude と同じもの（MCP サーバー）とその子孫・claude の子孫の `git fsmonitor--daemon`・並んで動くほかの hook（claude の直下で自分のグループを持ち、始まりがこの hook の 2 秒前以降で、Bash ツールのシェルでない）とその子孫。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「pass: only helper processes and the log of this very session」
- 自分のセッションが起こした dev サーバーやテストは、claude の直下で動いていても数える。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「deny: servers and tests this session started, and other sessions」
- hook を起こした claude を決められないときは、hook の祖先と子孫だけを外す。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「deny: when the session body is unknown, its helpers count」
- 親が消えた居残りのプロセスは、ワークツリーの更新も会話ログの更新も 24 時間以上前のときだけ数えない。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「orphans: not counted only when nothing in the tree or the logs is recent」
- 普通の書き方の対象（相対パス・末尾だけの名前・同じコマンドの変数・文字の並びの `for`・条件で分かれる代入・`orca` の指定）は、実際のパスを求めて調べる。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「targets: ordinary ways of writing the path are read」
- 対象を読めない削除（ワイルドカードと波括弧で回すものを含む）は拒否し、書き直し方を示す。確認番号は出さない。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「targets: an unreadable target is denied with how to rewrite it, and no number」
- 確認番号は、その対象のその状態にだけ効く。1 つのコマンドで複数を消すときは効かない。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「confirm: a number passes only for that target in that state, one at a time」
- 調べられないものは、しるしに数える。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「uninspectable: a failed check counts as a sign, and a number still works」
- 中で失敗したときは、削除だけを終了コード 2 で止める。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「failure: a broken guard blocks deletions, and only deletions」
- 削除かどうかも分からない入力は、知らせて通す。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「failure: input that may or may not be a deletion passes, and is told」
- 外すプロセスの名前と、数えない lockfile の一覧は、wt-clean と同じにする。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「same lists as wt-clean, and registered in hooks.json」
- 切れるのは hook の環境変数 `WORKTREE_REMOVE_GUARD=off` だけ。 テスト: plugins/worktree/tests/worktree-remove-guard.bats「switch: only the hook environment turns it off」

## 守らないもの

- `bash -c '…'`・`eval`・スクリプトファイルの中（`epic-dispatch.sh reap` と `epic-launch-tmux.sh remove` は、中に自前の確かめがある）
- 値を取るオプション付きの前置き（`sudo -u <名前>`・`timeout -k 5 30`）のあとの削除
- `rm -rf`、別の端末の Orca（`--environment`・`--pairing-code`）、引用符が閉じず読めない文
- 確かめてから消えるまでの間の変化
- 書き方の穴を塞ぎ切ること。この hook はセキュリティの境界ではない

## 入口

- plugins/worktree/hooks/worktree-remove-guard.sh
