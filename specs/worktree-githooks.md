# worktree の追跡された .githooks の有効化

## 目的

リポジトリが `.githooks/` を追跡していても、clone のローカル設定に `core.hooksPath` が無ければ git は一度も実行しない。wt-setup がワークツリーの準備のときにこの設定を入れ、入れた（または見送った）ことを利用者に知らせる。

## 壊してはいけない決まり

- `.githooks/` を git で追跡していて、実効の `core.hooksPath` が未設定か global / system の値のときは、clone のローカル設定に `.githooks` を書き、ワークツリーとメインチェックアウトの両方に効かせ、それまで走っていたフックの場所を出力に書く。 テスト: plugins/worktree/tests/setup-script.bats「githooks: a tracked .githooks is enabled and visible from the main checkout」 テスト: plugins/worktree/tests/setup-script.bats「githooks: with a global core.hooksPath, the notice names that value and push-guard-setup」
- ローカル側に既に値があれば（`config.worktree` と `include.path` 経由を含む）上書きしない。 テスト: plugins/worktree/tests/setup-script.bats「githooks: a different local value is never overwritten」 テスト: plugins/worktree/tests/setup-script.bats「githooks: a value in config.worktree (extensions.worktreeConfig) is left as is」 テスト: plugins/worktree/tests/setup-script.bats「githooks: a local value reached through include.path is left as is」
- clone の `.git/hooks/`（symlink を含む）に `.sample` 以外のフックがあれば切り替えず、見送ったことを 1 行出す。 テスト: plugins/worktree/tests/setup-script.bats「githooks: existing non-sample hooks in .git/hooks/ block the switch with one notice line」 テスト: plugins/worktree/tests/setup-script.bats「githooks: a .git/hooks that is a symlink to a dir with hooks blocks the switch」
- 追跡していない `.githooks/` は有効にしない。 テスト: plugins/worktree/tests/setup-script.bats「githooks: an untracked .githooks alone is not enabled」
- 設定の読み取りに失敗したら書かず、書き込みに失敗したら WARNING を 1 行出し、どちらも残りの準備を続ける。 テスト: plugins/worktree/tests/setup-script.bats「githooks: a read that exits other than 0/1 leaves the config untouched」 テスト: plugins/worktree/tests/setup-script.bats「githooks: a failed write prints one WARNING line and the rest of wt-setup.sh still runs」
- セッション開始時の自動実行では、`=== git フック:` の行を残っている判断に載せ、「残タスクなし」にしない。 テスト: plugins/worktree/tests/hooks.bats「wt-setup-guard: a git-hooks notice from wt-setup.sh is carried as remaining work」

## 守らないもの

- `.githooks/` の中身の検査（グローバルのフックを呼ぶか、何を拒否するか）
- ワークツリーを一度も作らない clone と、`.githooks/` を含まない古いブランチのワークツリー
- WorktreeCreate の経路で作ったワークツリーでの通知（出力が stderr に回る。https://github.com/oratta/claude-harness/issues/299 ）
- 入れ済みのローカルの値が、存在しない場所を指しているときの修復

## 入口

- plugins/worktree/scripts/wt-setup.sh
- plugins/worktree/scripts/wt-setup-guard.sh
