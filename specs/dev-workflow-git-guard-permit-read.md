# dev-workflow の git ガードが、許可を書くスクリプトを読むだけのコマンドを止めないこと

## 目的

サブエージェントが許可を書くスクリプト（`git-guard-permit.sh`）を自分で実行するのは止め、そのファイルを読む・名前で検索するだけのコマンドは止めないための決まり。対象は、コマンド文字列にスクリプトの名前（`git-guard-permit`）を含む、サブエージェントの呼び出し。

守備範囲: 想定する入力の出どころは、サブエージェントが打つ Bash のコマンド文字列。拾いたい誤りは、サブエージェントがスクリプトを自分で実行することと、読む・検索するだけのコマンドが止まって作業が打ち切られること。見つかった穴をすべて塞ぐことを完了条件にしない。

## 壊してはいけない決まり

- 行のすべての単純コマンド（置換の中を含む）が読むだけのものなら、何も出さずに通し、拒否の回数も記録も作らない。読むだけのものは次の 3 つ。(1) 先頭の語がちょうど `grep`・`egrep`・`fgrep`・`cat`・`head`・`tail`・`wc`・`ls`・`echo`・`cut`・`cd`・`pwd`・`true`（引数は見ない）。(2) `sed -n` のすぐ後ろが行を表示するだけのスクリプト（`1,80p`・`1p;3p`・`10,$p`）であるもの。スクリプトの後ろに `-` で始まる語か、変数・置換・波括弧などで広がりうる語があれば、引用符の有無にかかわらず止める（`sed -n 1p "$P"`）。(3) `git grep`・`git log`・`git show`・`git diff`（前に置けるのは `-C <dir>`・`--no-pager`・`-P` だけ）と `rg` で、オプションがすべてスクリプトの表 `READ_ARGS` にあるもの。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「permit read: a child reading or searching the permit script is not stopped, counted or recorded」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「permit read: git, rg and sed arguments outside the known table are denied」
- `git`・`rg` は通すオプションを表に数え上げ、表に無いものは害の有無によらず止める（`git grep -O<プログラム>`・`git diff --ext-diff`・`git log --output=<ファイル>`・`rg --pre` のように、プログラムの起動やファイルへの書き込みをするオプションがあり、新しいオプションが増えても止まる側に落ちるため）。長いオプションの省略形、`=` を使わずに値を付けた長いオプション、`git log -L`、上の形のほかの `sed`、`awk`、`find` も止める。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「permit read: git, rg and sed arguments outside the known table are denied」
- 値を取るオプションの値（`git grep -e -O…`）と `--` の後ろの語は、オプションに見えても止めない。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「permit read: a child reading or searching the permit script is not stopped, counted or recorded」
- 代入を前に付けたコマンド、`git -c` などのほかの大域オプション、`--` より前の `git`・`rg` の引数にある置換・変数・波括弧の展開は止める。`--` の後ろの置換は、中のコマンドが読むだけのものでなければ止める。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「permit read: assignments, global options, substitutions and braces that build arguments are denied」
- スクリプトの実行（`bash <パス>`・`<パス>`・`cat <パス> | bash`・置換の中の実行）は止める。`python3 - <<'EOF'` のように、ヒアドキュメントを読むだけでないコマンドに渡す形も、本文に名前があれば止める（本文が編集か起動かを見分けられない。編集は Edit / Write ツールでできる）。`cat >> <別のファイル> <<'EOF'` の本文に名前があるだけなら止めない。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「permit read: running the permit script or naming the store is still denied, heredocs are unchanged」
- 許可の置き場所の 2 つの名前（`dev-workflow-git-guard` と `permits`）を両方含むコマンドは、読むだけでも、サブエージェントとエピックの子のメインの両方で止める。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「permit read: running the permit script or naming the store is still denied, heredocs are unchanged」

## 守らないもの

- スクリプトの名前を変数や引用符で割ったコマンドと、`cat > f.sh` で書いたスクリプトを別の呼び出しで走らせること
- git の設定・属性や環境に前もって入っている外部 diff・textconv・fsmonitor・署名の検証プログラム・`RIPGREP_CONFIG_PATH` が、読むだけと見なした `git diff`・`git log`・`git show`・`rg` から動くこと
- 引用の無い `*` などが `-` で始まるファイル名に広がり、オプションとして読まれること
- `cat` や `git show` の出力をリダイレクトでスクリプト自身に書き込むこと
- これらの穴を塞ぎ切ること。この hook はセキュリティの境界ではない

## 入口

入口のファイル `plugins/dev-workflow/scripts/git-destructive-guard.sh` は、[ジョブに渡したリポジトリへの操作の仕様書](dev-workflow-git-destructive-guard.md) が持つ（1 つのファイルを 2 枚の仕様書の入口に並べない）。この仕様書の決まりは、その中の `reads_only`・`known_args`・`read_only` と表 `READ_ONLY`・`READ_ARGS` にある。
