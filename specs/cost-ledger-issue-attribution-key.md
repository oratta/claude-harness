# cost-ledger の issue の帰属の鍵

## 目的

利用コストを issue ごとに集計するために、実行した Bash のコマンドから issue 番号を拾うときの決まり。取りこぼすと issue の累計が小さく出て、実行していない文字列を拾うとコストが別の issue に寄る。

## 壊してはいけない決まり

- `gh issue reopen <番号>` を実行した区間は、その issue に寄る。テスト: plugins/cost-ledger/tests/attribution.bats「issue key: gh issue reopen picks the number」
- コマンドの位置（行頭、または `;` `&&` `||` `|` `(` の直後。前の `VAR=値` は可）にある `gh api [-X|--method <値>] repos/<owner>/<repo>/issues/<番号>`（endpoint は引用符で囲んでもよい）を実行した区間は、その issue に寄る。テスト: plugins/cost-ledger/tests/attribution.bats「issue key: a quoted gh api endpoint picks the number」テスト: plugins/cost-ledger/tests/attribution.bats「issue key: gh api issues endpoint picks the number (POST comments, PATCH, plain, query)」 テスト: plugins/cost-ledger/tests/attribution.bats「issue key: gh api in a command position picks the number (line start, after && ; || |, VAR=x prefix)」
- `gh api` の番号は、endpoint の `<owner>/<repo>` が作業ディレクトリのリポジトリ（origin の URL の名前。大文字と小文字は区別しない）と同じときだけ拾う。違うとき・作業ディレクトリ側の名前が分からないときは拾わない。`{owner}`・`{repo}` は作業ディレクトリと同じとみなすが、同じコマンドのそれより前に `GH_REPO=` か `cd`・`pushd` があるときは拾わない。テスト: plugins/cost-ledger/tests/attribution.bats「issue key: a gh api endpoint of another repository is not a key」 テスト: plugins/cost-ledger/tests/attribution.bats「issue key: gh api placeholders mean the working directory repository」 テスト: plugins/cost-ledger/tests/attribution.bats「issue key: gh api is not a key when the working directory repository name is unknown」 テスト: plugins/cost-ledger/tests/attribution.bats「issue key: a continuation line is matched against its own working directory」
- 引数の値に書かれた `gh api` の文字列、バックスラッシュでエスケープした区切りや行継続の後ろ、次の行の endpoint は拾わない。テスト: plugins/cost-ledger/tests/attribution.bats「issue key: a gh api string inside a field value does not pick 99」 テスト: plugins/cost-ledger/tests/attribution.bats「issue key: a backslash-escaped separator or line continuation is not a command position」 テスト: plugins/cost-ledger/tests/attribution.bats「issue key: gh api does not take its endpoint from the next line」
- コメントの endpoint（`issues/comments/<id>`）・`gh api graphql`・Bash の `command` 以外の文字列は鍵にしない。テスト: plugins/cost-ledger/tests/attribution.bats「issue key: comment endpoint, graphql, and issues/42abc are not keys」 テスト: plugins/cost-ledger/tests/attribution.bats「issue key: strings in Agent prompts and Edit bodies are not keys (reopen too)」

## 守らないもの

- コマンドの位置以外の `gh api`（`xargs`・`time`・`if` の後ろ）。読み落とすだけで別の issue へは寄らない（テスト「issue key: gh api outside a command position is not read (xargs, time, if)」が現状を固定する）
- 引用符の中の `;` `&` `|` `(` の直後と、シェルのコメントの中の区切りの直後、ヒアドキュメントの本文と複数行の引用符の中の行頭に書かれた `gh api …/issues/<番号>` は拾う。塞ぐには行を読む解析器が要る（#879）
- `gh issue` の番号はコマンドから、リポジトリは作業ディレクトリから取る。別のリポジトリの issue を `gh issue <動詞> <番号> -R <owner/repo>`（番号が動詞の直後）で操作した区間は、作業ディレクトリ側のリポジトリの同じ番号に寄る。`-R` を番号より前に置いた `gh issue` は番号を拾わない
- `gh api` の照合はリポジトリの名前だけを見る。`GH_HOST` で別のホストの同じ名前のリポジトリを指したときは区別しない
- 過去に台帳へ書いた行は書き換えない

## 入口

- plugins/cost-ledger/scripts/cost_ledger.py
