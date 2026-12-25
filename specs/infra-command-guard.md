# infra の `supabase start` と鍵の載る `git add` を止める hook

## 目的

infra-setup で作ったプロジェクトで、使わない決まりのローカルの DB を立てることと、鍵の入った `.env.local`・`.mcp.json` が commit に載ることを、実行の前に防ぐ。

守備範囲: 入力は、Claude Code が PreToolUse の hook に渡す Bash のコマンド文字列と作業ディレクトリ。拾いたい誤りは、infra-setup の手順の決まりを読み落として打つこと。

## 壊してはいけない決まり

- infra-setup の跡（`.github/workflows/migrate-production.yml` か `.gitignore` の `added by infra-setup`）があり、`.env.local` がリモートの Supabase を指すプロジェクトでは、`supabase start` と `supabase db start` を拒否する。 テスト: plugins/infra/tests/infra-guard.bats「deny: supabase start in an infra-setup project that uses the remote database」
- 跡の無いプロジェクト・URL がローカルを指すとき・`--help`・ほかの操作は通す。 テスト: plugins/infra/tests/infra-guard.bats「pass: supabase start elsewhere, with a local URL, --help, and other subcommands」
- 同じ跡のあるプロジェクトで、`.env.local` か `.mcp.json` を新しく載せる `git add` を拒否する。載るかは同じ引数の `git add -n` で決め、索引を変えない。 テスト: plugins/infra/tests/infra-guard.bats「deny: git add that would stage .env.local or .mcp.json」
- 2 つを載せない `git add`、同じコマンドで `.gitignore` に足しているとき、跡の無いプロジェクトは通す。 テスト: plugins/infra/tests/infra-guard.bats「pass: git add that does not stage them」
- すでに追跡しているファイルは止めない。 テスト: plugins/infra/tests/infra-guard.bats「pass: a file the project already tracks」
- コマンド文字列は、引用符の中の文・ヒアドキュメントの本文・コメントをコマンドと読まない。丸括弧の中の `cd` は外に及ばない。3 つのプラグインの `shell_words.py` は同じ中身にする。 テスト: tests/hook-shell-words.bats「quoted text, heredoc bodies and comments are not commands; subshell cd stays inside」 テスト: tests/hook-shell-words.bats「shell_words.py is identical in the three plugins」
- 中で失敗したら知らせて通す。部品と python3 の欠落は 1 セッションに 1 回だけ知らせる。 テスト: plugins/infra/tests/infra-guard.bats「failure: a missing part or python3 is told once per session, a crash and unreadable input every time」
- 試しの `git add -n` が時間切れになったら、`.git/index.lock` を残さずに知らせて通す。 テスト: plugins/infra/tests/infra-guard.bats「failure: a slow git add -n is told, and leaves no index.lock behind」
- 切れるのは hook の環境変数 `INFRA_GUARD=off` だけ。 テスト: plugins/infra/tests/infra-guard.bats「switch: off in the hook environment passes」

## 守らないもの

- `git add` の引用符の外のワイルドカード（`git add *` など）と、`git commit <パス>` で載せること
- `.env.production.local` など、2 つ以外の鍵のファイル
- `bash -c '…'`・`eval`・スクリプトファイル・別の言語の中での実行と、値を読み取れない変数
- 書き方の穴を塞ぎ切ること。この hook はセキュリティの境界ではない

## 入口

- plugins/infra/hooks/infra-guard.sh
- plugins/infra/hooks/shell_words.py
