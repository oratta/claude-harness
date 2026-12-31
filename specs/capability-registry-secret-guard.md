# capability-registry の秘密ガード

## 目的

秘密の値が画面（会話ログ）に出る Bash と Read を、実行の前に止めるための決まり。実行の後では値がもう会話ログに載っている。秘密を使うこと自体は止めない。

守備範囲: 入力は、エージェントが打つ Bash のコマンド文字列と、Read のファイルのパス。拾いたい誤りは、値の出る形をそのまま、または下に挙げた書き方の違いで打つこと。

## 壊してはいけない決まり

- 秘密らしい名前の変数の表示・環境変数の一覧・秘密のファイルの表示・Keychain と 1Password の値の取り出しは、画面に出る形なら止める。テスト: plugins/capability-registry/tests/secret-guard.bats「deny: Bash forms that put a secret value on screen」
- 環境変数の一覧は、出力の向き先（最後の指定がファイルのときを除く）・前置きの代入・`( )` や `{ }`・ラッパー（`command`・`sudo` など）・`if` や `do` のうしろに変えても止める。ファイルに書く `env > file` は通す。テスト: plugins/capability-registry/tests/secret-guard.bats「deny: listing the environment in other spellings」
- ラッパーとシェルのキーワードは読み飛ばし、実際に動くコマンドで判定する。名前を調べるだけの `command -v` は通す。テスト: plugins/capability-registry/tests/secret-guard.bats「deny: commands behind wrappers and shell keywords」
- コマンド名の引用符と `\`・空白の無いリダイレクト・コマンド名より前の入力リダイレクト・まとめて書いた短いオプションで書いても止める。テスト: plugins/capability-registry/tests/secret-guard.bats「deny: other spellings of the command name, redirects and options」
- `.example` や `.template` などの除外は、秘密らしい名前の要素ごとに見る。パスの別の場所にその語があっても、秘密のファイルは止める。テスト: plugins/capability-registry/tests/secret-guard.bats「deny: a template word elsewhere in the path does not excuse a secret file」
- 秘密を `$( )` で変数に入れる使い方は通す。テスト: plugins/capability-registry/tests/secret-guard.bats「pass: command substitution into a variable」
- `$( )` で取り込んだ秘密を `echo` などでそのまま表示する形は止める。パイプやファイルに渡すなら通す（引用符の中の `>` は渡す先と読まない）。テスト: plugins/capability-registry/tests/secret-guard.bats「deny: captured output that is printed right away」
- 値を出さない確かめ方（`${VAR:+SET}`・`${#VAR}`）と、中身がダミーのテンプレート類の表示は通す。テスト: plugins/capability-registry/tests/secret-guard.bats「pass: checks that do not print the value, and template files」
- 名前の中の `_PAT` は、うしろに英字が続かないとき（複数形の `_PATS` を除く）だけ秘密とみなす。`READY_PATTERN` と `SOME_PATH` は通し、`GITHUB_PAT_READONLY` は止める。テスト: plugins/capability-registry/tests/secret-guard.bats「variable names: PATTERN and PATH pass, PAT stays denied」
- `printenv` は、指定した名前がすべて秘密らしくないときだけ通す。名前が無い・秘密らしい名前が混じる・名前が変数に入っているときは止める。テスト: plugins/capability-registry/tests/secret-guard.bats「printenv: only names that do not look secret pass」
- `gh issue` / `gh pr` の投稿コマンドの引用符の中の語（本文と題名）は、コマンドと読まない。テスト: plugins/capability-registry/tests/secret-guard.bats「gh post: words in the quoted body are not commands」
- 投稿コマンドの本文のうしろに続くコマンド・本文の中で実行される `$( )`・`bash -c` の中の投稿コマンドに続くコマンド・引用符を閉じ忘れた形・`$'…'` を含む形は止める。テスト: plugins/capability-registry/tests/secret-guard.bats「gh post: commands outside the body or run inside it stay denied」
- 投稿コマンドの本文のうち実行されない文（単一引用符の中や `\` を付けた `$( )` とバッククォート）と、秘密を出さない `$( )` は通す。テスト: plugins/capability-registry/tests/secret-guard.bats「gh post: text that is not run, and harmless substitutions in the body pass」
- Read は、字句として正規化したパスの最後の要素だけで判定する。親のディレクトリの名前では止めない。テスト: plugins/capability-registry/tests/secret-guard.bats「read: only the file name decides, a parent directory name does not」 テスト: plugins/capability-registry/tests/secret-guard.bats「read: the path is normalized lexically before the file name is taken」
- 入力が読めない（Bash の `command` か Read の `file_path` が文字列でないときを含む）・python3 か `secret-guard.py` が無い・検査が例外で落ちるか本体が壊れている（空を含む）ときは、終了コード 1 と、効いていないことと原因を書いた stderr の 1 行で知らせて、操作は通す。Bash と Read 以外のツールでは知らせない。テスト: plugins/capability-registry/tests/secret-guard.bats「fail-open: unreadable stdin passes and is told on one line」 テスト: plugins/capability-registry/tests/secret-guard.bats「fail-open: no python3 on PATH passes and is told」 テスト: plugins/capability-registry/tests/secret-guard.bats「fail-open: a missing body never exits 2 (exit 2 would block the tool call) and is told」 テスト: plugins/capability-registry/tests/secret-guard.bats「fail-open: an unreadable command or file_path passes and is told; other tools stay silent」 テスト: plugins/capability-registry/tests/secret-guard.bats「fail-open: a crash inside the check or a broken body passes and is told on one line」 テスト: plugins/capability-registry/tests/secret-guard.bats「fail-open: an empty body passes and is told」
- 無効にできるのは hook のプロセスの環境変数 `CAPABILITY_REGISTRY_SECRET_GUARD=off` だけで、コマンドの前置きでは無効にならない。テスト: plugins/capability-registry/tests/secret-guard.bats「switch: off in the hook process environment skips the check」 テスト: plugins/capability-registry/tests/secret-guard.bats「switch: a prefix inside the command does not disable the check」

## 守らないもの

- `bash -c '…'`・`eval`・`xargs`・ssh・スクリプトファイル・別の言語の中での実行
- `declare -p`・`export -p`・`set` による変数の一覧と、`sed`・`grep`・`awk` による秘密のファイルの表示
- 変数に入れた名前やパスと、名前から秘密と分からない変数（接続先の文字列にパスワードを含む `DATABASE_URL` など）
- ヒアドキュメントの本文の行をコマンドと読んで止めること、名前に秘密らしい語を含むだけのファイルの Read を止めること（既知の止めすぎ）
- 書き方の穴を塞ぎ切ること。このガードはセキュリティの境界ではない

## 入口

- plugins/capability-registry/scripts/secret-guard.sh
- plugins/capability-registry/scripts/secret-guard.py
