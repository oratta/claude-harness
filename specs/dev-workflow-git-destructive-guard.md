# dev-workflow の破壊的 git 操作の hook が、ジョブに渡したリポジトリへの操作を通すこと

## 目的

flatmate のジョブの子セッションが、ジョブに渡したリポジトリ（置き場の下の作業ツリー）への破壊的 git 操作で止まらず、渡していないリポジトリ・置き場の外・判定と違う行き先には今までどおり止まるための決まり。入力は hook のプロセスの環境変数 `DEV_WORKFLOW_GIT_GUARD_GRANTED_REPOS`（owner/name の一覧）と `DEV_WORKFLOW_GIT_GUARD_GRANTED_WORKDIR`（置き場の絶対パス）。

## 壊してはいけない決まり

- 渡したリポジトリへの 7 種類の操作（force push・main / master への push・`reset --hard`・`branch -D`・`clean -f`・`checkout -- <path>` / `checkout .`・`restore`）は、作業ツリーの根（cwd に `-C` を順に重ねたもの）が置き場より下にあり、origin の正規化した名前が一覧にあるとき、何も出さずに通す（`permissionDecision: allow` は返さない）。判定の時点の origin で決めるので、別のコマンドで origin を渡した名前に書き換えた置き場の中の作業ツリーも通し、子の環境を引き継いだ入れ子のプロセスも同じジョブとして通す。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: the local kinds pass in a granted work tree under the workdir」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: -C decides the work tree, relative to cwd and stacked」
- push は書いた remote 名の `get-url --push --all` の全部か、書いた URL の正規化した名前が一覧にあるときだけ通す。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: push passes when the destination is in the list」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: push to a destination outside the list is stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: every pushurl of the remote must be in the list」
- 名前は小文字にし、https / git@ / ssh:// の github.com の形と末尾の `/`・`.git` を揃えて比べる。github.com 以外は当たらない。一覧の形に合わない要素は捨て、ほかの要素は使う。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: url forms and case are normalized before comparing」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: malformed list elements are dropped and the rest are used」
- 作業ツリーの根と `git rev-parse --git-common-dir` の realpath がどちらも置き場より下に無ければ止める（置き場そのもの・symlink で中に見えるもの・外の clone から `worktree add` で中に作った作業ツリーを含む）。置き場が未設定・空・相対・存在しないなら何も通さない。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: work trees not strictly under the workdir are stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: a worktree added inside the workdir from an outside clone is stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: an unusable workdir passes nothing」
- 決められないとき（cwd が無い・remote を書かない push と `--repo`・`-C` 以外の大域オプション・代入を前に置いた git・`bash -c` / `eval` の中・同じコマンドのどこかに `$(`・バッククォート・`<(`・`>(`・`$'` がある・`cd` / `pushd`・閉じていない引用符など）は止める。1 つのコマンドに破壊的操作が複数あれば、すべてが条件を満たすときだけ通す。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: what cannot be decided is stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: shell expansions in -C values and push destinations are stopped」
- 同じコマンドに `git remote`・`git config`・`git clone`・`git init`・`git worktree`・`git submodule` があれば止める。`git add`・`git commit` は止めない。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: remote and config rewrites in the same command are stopped」
- 同じ行で環境を書き換える単純コマンド（`export`・`declare`・`typeset`・`set`・`source`・`.`・`readonly`・`local`・`unset`・`read`・`mapfile`・`readarray`・`getopts`・`let`・`vared`・`zparseopts`・`integer`・`float`・`alias`・`unalias`・`hash`・`setopt`・`unsetopt`・`shopt`・`emulate`・`enable`・`disable`・`functions`・`autoload`・`zmodload` が先頭の語か、`-v` を付けた `printf`・`print` か、代入だけのもの（`+=` を含む）。予約語や関数定義のあとにあるものを含む）と、ループの変数や名前に代入する予約語（`for`・`select`・`foreach`・`coproc`）があれば止める。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: environment rewrites in the same command line are stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: builtins that set variables in the same command line are stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: builtins that change how later commands resolve are stopped」
- 引用の外に安全な文字（英数字・空白・タブ・改行と `_ . / : @ % + , - = ~ ^ # ; & |`）以外があれば止める。単一引用は除いて見る。二重引用は中に `$`・バッククォート・`\` が無いときだけ除いて見る。`{`・`}`・`!` は単独の語のときと `HEAD@{1}` のような `@{…}` のときだけ通す。出力の複製と `/dev/null` への捨ては除いて見る（zsh の `{cd /x}`・`&!cd /x`・`*(e:…:)`・`$[…]`・`[[ … ]]` の中の代入などを書き方ごとに追わず、通す側を小さく数え上げる）。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: only a safe character set outside quotes passes」
- hook の環境に `GIT_EDITOR`・`GIT_SEQUENCE_EDITOR`・`GIT_PAGER`・`GIT_TERMINAL_PROMPT` 以外の `GIT_` で始まる変数があれば止める。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: git location variables in the hook environment stop the grant」
- 出力のリダイレクトは止める。行き先の語全体が数字か `-` の複製（`2>&1`・`>&-`）と `/dev/null` への捨てだけは通す。引用の中の `>` も止める側。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: output redirects in the same command line are stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: only exact fd duplications and /dev/null discards are allowed as redirects」
- `-C` の値と push の行き先の語に `$`・先頭の `~`・`*`・`?`・`[`・`{`・バッククォートがあれば止める。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: shell expansions in -C values and push destinations are stopped」
- 予約語（zsh の `repeat`・`always`・`noglob`・`nocorrect` などを含む）か関数定義のあとの先頭の語が `cd`・`pushd`・`popd`・`chdir`・`eval`・シェル・wrapper・環境を書き換える語なら止める。`cd`・`pushd`・`popd`・`chdir`・`eval`・`trap` は単純コマンドのどこにあっても止める（zsh の `if [[ -d x ]] cd /x` のように先頭以外に来る）。zsh の `repeat`・`always`・`function` も単純コマンドのどこにあっても止める（`repeat N` の回数・`function -T f` のオプションと名前・`function f g` の 2 つ目以降の名前・`}` のあとの `always` の後ろにある環境の書き換えと別の git を見落とさない）。破壊的操作が予約語のあとにしか無いコマンドを除き、予約語か関数定義のあとの先頭の語が git でも止める。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: cd, eval and shells after reserved words are still stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: zsh chdir and cd behind zsh syntax are stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: environment rewrites and other gits behind repeat, always and function are stopped」
- `--no-verify`・`--no-gpg-sign` は通す条件を満たす作業ツリーでも止める。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: --no-verify and --no-gpg-sign are stopped even in a granted tree」
- 通す判定は NO_ASK・UNATTENDED・FORCE・子の拒否より先に行い、通すときは子の拒否の回数と記録を書かず、子が持つ親の許可を読まず使わない。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: decided before NO_ASK, UNATTENDED, FORCE and the child refusal」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: a child's permit is neither read nor used when the grant passes」
- マーカー付き役には効かず、今までどおり deny する。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: a marker role is still denied」
- 2 つの変数が揃わなければ git を起動せず、振る舞いは今までと変わらない。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「grant: without the two variables nothing changes and git is not started」

## 守らないもの

- 別のコマンドで先に remote・設定・`.git/config` を書き換えてから push すること（判定の時点の行き先で決める）
- symlink を同じコマンドで張り替えること、先頭の語が git でない単純コマンドから動く git（変数で組み立てた git・`xargs git`・`timeout 60 git`・`find -exec git`・alias）、スクリプトファイル経由の git、同じ行の git 以外のコマンド（`cp`・`mv`・`sed -i`・`python` など）での `.git/config` の書き換え（文字列を読む hook では見えない）
- `cd` の alias や関数（oh-my-zsh の `..` など）で作業ディレクトリを変えること（語の一覧では塞げない）
- 認証情報入りの URL（`https://x-access-token:...@github.com/o/n`）を渡したリポジトリとして当てること（止める側に外れる）
- これらの穴を塞ぎ切ること。この hook はセキュリティの境界ではない

## 入口

- plugins/dev-workflow/scripts/git-destructive-guard.sh
