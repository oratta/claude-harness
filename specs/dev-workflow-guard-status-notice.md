# 守りが設定で切れていることの、開始時の知らせ

## 目的

止める仕組みが設定のせいで効いていないとき、どの守りが効いていないかをセッションの開始時に 1 行で出し、黙って効かなくなるのを防ぐ。

守備範囲: 入力は、起動時の環境変数・Claude Code の設定ファイルと入れたプラグインの一覧・git の `core.hooksPath` と `pre-push`。拾いたい誤りは、切ったまま、または入れていないまま気づかないこと。

## 壊してはいけない決まり

- `hooks/hooks.json` を持つこのハーネスのプラグインが、利用者かこのプロジェクトに入っていて有効になっていなければ知らせる。設定はローカル・プロジェクト・利用者の順に優先する。 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「plugin: a disabled plugin with hooks is told, in user, project and local settings」 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「plugin: the local settings are read at the repository root, from a subdirectory and a worktree」 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「plugin: an install in this project (project or local scope) is matched from a subdirectory and a worktree」
- hook の無いプラグイン・別の marketplace・別のプロジェクトにだけ入れたもの・入れていないものは知らせない。 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「plugin: no hooks, another marketplace, another project and not installed stay silent」
- 守りを切る環境変数が入っていれば、変数の名前と守りを知らせる。守りの hook に切る変数を足したら、この知らせにも足す。 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「switch: each guard turned off by an environment variable is told; other values are not」
- 役ごとのモデルが置き換わる `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` を知らせる。役ごとの指定が優先される `CLAUDE_CODE_SUBAGENT_MODEL` だけなら知らせない。 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「model: only the forced replacement is told」
- マージ済みのブランチへの push を止めるガードが、git の使う `pre-push` に無ければ知らせる。グローバルにも無い「未導入」と、リポジトリの `core.hooksPath` への負けを分けて書く。 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「push guard: missing, not executable, or another hook is told as not installed」 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「push guard: a repository hooksPath without the guard is told; with the guard it is not」 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「push guard: correct installations stay silent (own hook with the guard, relative and spaced paths, an included config)」
- 全部効いていれば何も出さない。 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「silent: every guard works, inside and outside a repository」
- 知らせは `systemMessage` の 1 行で、終了コードは 0。作業は止めない（わざと切っている場合があるため）。 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「several guards are told in one line」
- 設定（git の設定を含む）を読めなければ、その確かめが効いていないことを知らせ、ほかの確かめは続ける。 テスト: plugins/dev-workflow/tests/guard-status-notice.bats「failure: broken settings are told and the other checks go on; no python3 is silent」

## 守らないもの

- `disableAllHooks` と、dev-workflow 自身の無効。この hook も動かないので、hook からは知らせられない
- 管理者の設定（managed settings）と、起動時の `--settings` で変えたプラグインの有効・無効
- `CLAUDE_CODE_SUBAGENT_MODEL` だけで役ごとのモデルが置き換わる、2.1.251 より前の Claude Code
- `pre-push` から呼び出した先のファイルにあるガード（husky の `.husky/pre-push` など）。無いものとして知らせる
- セッションの途中で変わった設定

## 入口

- plugins/dev-workflow/hooks/guard-status-notice.sh
