# worktree の `.claude` を丸ごと消す操作を止める hook

## 目的

`.claude/` の設定・スキル・記録が、直接の削除や移動でまとめて失われるのを、実行の前に防ぐ。

守備範囲: 入力は、Claude Code が PreToolUse の hook に渡す Bash のコマンド文字列と作業ディレクトリ。拾いたい誤りは、worktree の準備や直しを `/wt-setup` に任せず、`.claude` を直接消す・移すこと。

## 壊してはいけない決まり

- `rm`・`rmdir`・`mv` の対象が、いまある `.claude`（リンクを含む）か `.claude/*`（`.claude` に移ってからの `*` を含む）なら拒否する。`cd` のあとの相対パスも、その場所で判定する。 テスト: plugins/worktree/tests/claude-dir-guard.bats「deny: removing or moving .claude itself or everything in it」
- 読み取り・下のファイルやフォルダ 1 つの操作・`.claude` へ移す `mv`・一時領域の `.claude` は通す。 テスト: plugins/worktree/tests/claude-dir-guard.bats「pass: reading, one file under .claude, moving into it, and copies in a temp area」
- いま無い `.claude`・読み取れない場所・触れるだけの文は通す。 テスト: plugins/worktree/tests/claude-dir-guard.bats「pass: a missing .claude, unreadable places, and text that only mentions it」
- コマンド文字列は、引用符の中の文・ヒアドキュメントの本文・コメントをコマンドと読まない。丸括弧の中の `cd` は外に及ばない。3 つのプラグインの `shell_words.py` は同じ中身にする。 テスト: tests/hook-shell-words.bats「quoted text, heredoc bodies and comments are not commands; subshell cd stays inside」 テスト: tests/hook-shell-words.bats「shell_words.py is identical in the three plugins」
- 中で失敗したら知らせて通す。部品と python3 の欠落は 1 セッションに 1 回だけ知らせる。 テスト: plugins/worktree/tests/claude-dir-guard.bats「failure: a missing part or python3 is told once per session, a crash and unreadable input every time」
- 切れるのは hook の環境変数 `WORKTREE_CLAUDE_DIR_GUARD=off` だけ。 テスト: plugins/worktree/tests/claude-dir-guard.bats「switch: off in the hook environment passes」

## 守らないもの

- `find -delete`・`git rm`・`git clean`・`ln` による操作と、`.claude` を含む上のディレクトリの削除
- `bash -c '…'`・`eval`・スクリプトファイル・別の言語の中での実行と、値を読み取れない変数
- 書き方の穴を塞ぎ切ること。この hook はセキュリティの境界ではない

## 入口

- plugins/worktree/hooks/claude-dir-guard.sh
- plugins/worktree/hooks/shell_words.py
