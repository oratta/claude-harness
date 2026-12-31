# プラグイン編集の詳細と、旧運用からの移行

`rules/plugin-editing.md`（常時注入される要点）から詳細を移した先。プラグインのコマンド・スキル・エージェント・ルールを編集するとき、マージ前の動作確認をするとき、worktree や plugin の状態が壊れたときに読む。

## 編集してはいけない 2 か所

- `~/.claude/plugins/marketplaces/...`（marketplace dir）— Claude Code が自動更新するインストール成果物。ここで feature ブランチを checkout すると、自動更新や `scripts/sync.sh` の pull がそのブランチ上で走り、`~/.claude/plugins/cache/` にもマージ前の内容が入る
- `~/.claude/commands/` や `~/.claude/skills/` へのローカルコピー — marketplace 版より優先されて更新が反映されなくなる事故が過去に繰り返し発生した

Claude Code が実行時に読むのは `~/.claude/plugins/cache/<marketplace>/<plugin>/<版>/` で、marketplace dir はそのコピー元にすぎない。版は `plugin.json`（または `marketplace.json` のエントリ）の `version` で決まり、`version` が無ければ marketplace dir の HEAD の commit SHA が版になる。版が同じ間は cache は更新されないので、`version` を書くとその値を変えない限り push しても利用者に届かない。marketplace dir を feature ブランチにしていると、Claude Code の自動更新や `scripts/sync.sh` の `git pull --ff-only` がそのブランチ上で走り、cache にもマージ前の内容が入る。

`~/.claude/rules/claude-harness/` 配下の `*.md`（別の Harness を重ねた場合は `~/.claude/rules/claude-harness/<名前>/` の下も）は marketplace dir 配下のファイルを指す symlink（`scripts/sync.sh` が張る）。別の Harness を重ねるには、`~/.claude/harness-overlays` にその marketplace のディレクトリ名を 1 行書く（書いていない marketplace は張られない。書いた行を消せば、次の sync.sh の実行で張った symlink も消える。詳細は `rules/README.md` の「導入・更新」）。ルールを直すときも symlink の実体ではなく開発用 clone 側の `rules/*.md` を編集し、マージしてから **marketplace dir 側の** `scripts/sync.sh`（`~/.claude/plugins/marketplaces/oratta-claude-harness/scripts/sync.sh`）で追随させる。

開発用 clone や worktree の `scripts/sync.sh` は実行しない。sync.sh は自分自身の位置からリポジトリを決め、公開側の配線は marketplace を指す symlink も張り替える。そのため実行すると、マージ前の rules と output style が全セッションに読まれる。これを防ぐため、次のどちらでもない置き場の sync.sh は、何もせず非 0 で終わる。テストで偽の `HOME` に向けて動かすときだけ `HARNESS_SYNC_ALLOW_OUTSIDE=1` を付ける。

- marketplace の clone そのもの（`<CLAUDE_CONFIG_DIR か ~/.claude>/plugins/marketplaces/<名前>/`。その中に切った作業ツリーは含まない）
- 前の版に戻した PC の固定版の複製（`~/.claude/flatmate-harness/pinned/<名前>/`）

## symlink が作業ツリーを向いてしまったとき

正規の `sync.sh` は、作業ツリーを指す symlink を直さないことがある（marketplace の外を指すものと、marketplace の中の作業ツリーで足したファイルを指すもの）。手で戻す。

先に 2 つを決める。「設定先」は `CLAUDE_CONFIG_DIR`（未設定なら `~/.claude`）。「配布元」はその PC がいま使っている置き場で、上の一覧のどちらか（公開版の clone の名前は `oratta-claude-harness`。設定先に clone が無ければ `~/.claude` の側）。

1. 向き先を見る。`ls -l <設定先>/rules/claude-harness/ <設定先>/output-styles/`
2. 作業ツリーを指している symlink だけを直す。それ以外の場所を指すものは手で張ったものかもしれないので触らない
   - 配布元に同じファイルがある: `ln -sfn <配布元>/rules/<ファイル名> <設定先>/rules/claude-harness/<ファイル名>`（output style は `output-styles/` 同士）
   - 配布元に無い（作業ツリーで足したもの）: 向き先を確かめてから symlink を消す
3. `<配布元>/scripts/sync.sh` を実行して終了コード 0 を確かめ、直した symlink が配布元を指すことを 1 本ずつ見る

## 開発用 clone の場所（他プロジェクトで作業中に harness を直したくなったとき）

**別のプロジェクトで作業していて harness の修正が必要になったら、その作業リポジトリの中で直さない。** 作業中のリポジトリに harness のファイルを作ったり書き換えたりすると、そのリポジトリの git 履歴に混ざり、harness 側には永久に届かない。marketplace dir で直すのも同じく禁止（上の理由）。

開発用 clone の場所は環境変数 **`CLAUDE_HARNESS_DEV_DIR`** で解決する。PC ごとに置き場所が違うので、パスをこのリポジトリの文書やスクリプトに固定で書かない（`LLM_LOG_DIR` と同じ扱い）。

```bash
# 開発用 clone の場所を確認する
echo "${CLAUDE_HARNESS_DEV_DIR:?未設定}"
```

未設定なら **主に置き場所を聞く**。デフォルトパスを勝手に決めない。`find ~ -name claude-harness` のような探索で当てにいくのも禁止（marketplace dir や過去の残骸を拾う）。変数の意味と入れ方は README の「開発用 clone の場所（`CLAUDE_HARNESS_DEV_DIR`）」の節にある。

解決できたら、そこから worktree を切って直す。作業中のプロジェクトのセッションから直接 harness を編集しにいかず、worktree を作ってそこで別セッションを立てるか、その worktree を作業ディレクトリに指定したサブエージェントに任せる。

```bash
# 開発用 clone は marketplace dir と違って自動更新されないので、origin/main は古いままになり得る
git -C "$CLAUDE_HARNESS_DEV_DIR" fetch origin
git -C "$CLAUDE_HARNESS_DEV_DIR" worktree add <worktree のパス> -b <ブランチ名> origin/main
```

`/wt-setup` は worktree を作るスキルではないので、worktree の作成に使わない（作成後に worktree の中で走らせるもので、カレントが worktree でなければ止まるが、**作業中のプロジェクトの worktree にいると判定が通り、そちらのリポジトリに Draft PR が作られる**）。harness の worktree で立てたセッションの中でなら、`/wt-setup --with-pr` で Draft PR まで用意できる。

元のプロジェクトの作業に戻る前に、harness 側は commit して push する（PR 運用のリポジトリなので Draft PR まで作る）。作業ツリーに置きっぱなしにしない。

## 版と変更の記録、反映

- 版は上げない。`plugin.json` と `marketplace.json` に `version` を書かなければ commit SHA が版になり、main に入るたびに利用者へ更新が届く。`version` があるとその値で版が固定されるので、`tests/marketplace-sync.bats` の S130・S131 が `version` の存在を CI で落とす
- 変更の記録は `plugins/<name>/changes/<番号>.md` に 1 PR 1 ファイルで書く。番号は記録先の issue 番号、無ければ PR 番号（同じ issue の 2 本目の PR は PR 番号）。`CHANGELOG.md` は凍結しているので追記しない
- `known_marketplaces.json` でリポジトリ URL を確認して commit & push
- マージ前の動作確認は `claude --plugin-dir <worktree のパス>/plugins/<プラグイン名>` でそのセッションだけ読み込ませる。`--plugin-dir` はプラグイン 1 個のディレクトリ（`.claude-plugin/plugin.json` を持つもの）を取る。リポジトリのルート（`.claude-plugin/marketplace.json` を持つ marketplace）を渡しても警告なしに何も読み込まれない。複数見るなら繰り返し指定する
- Codex 本体でのマージ前確認は [一時 CODEX_HOME に worktree の版を導入する手順](../plugins/dev-workflow/docs/codex-develop.md#codex-worktree) を使い、同一セッションの開始証拠と後続の停止位置を分けて記録する
- マージ後の反映は `/plugin marketplace update oratta-claude-harness`（または新規セッション起動時の自動更新）→ `/reload-plugins` か新規セッション。`/plugin update` というスラッシュコマンドは存在しない
- 状態がおかしくなったら手動削除せず `/plugin uninstall` → `/reload-plugins` → `/plugin install` → `/reload-plugins`

## 旧運用からの移行と、marketplace dir に残った worktree の扱い

以前は marketplace dir 自体で feature ブランチを checkout し、そこから worktree を生やしていた。この形の worktree は、管理情報が再 clone されうる `.git` の中にあるため、プラグイン自動更新で失われることがある。開発を marketplace dir の外に出すのはこの構造を避けるため。残っている場合も、失われた場合も、開発用 clone 側で作り直す:

```bash
# 1. 開発用 clone（marketplace dir の外に置いたもの）で branch を取得する
git -C <dev-clone> fetch origin <branch-name>

# 2. 開発用 clone から worktree を作り直す
git -C <dev-clone> worktree add <worktree-path> <branch-name>

# 3. wt-setup で開発環境を整える
cd <worktree-path>
# Claude Code を立ち上げて /wt-setup
```

marketplace dir 側に古い worktree の登録が残っている場合の掃除（`git worktree prune` や worktree dir の削除）は破壊的操作なので、主の承認を得てから行う。

commit して push 済みの内容は remote から復元できる。session.jsonl のような ephemeral ファイルは **復元対象外**。
