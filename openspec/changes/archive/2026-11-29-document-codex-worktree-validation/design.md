# Design

## Context

対象は #1866 の受け入れ条件だけ。Dispatch HEAD は `c8236fc20a28ad1891ce7af1032bbebfe3327e90`。既存 `docs/codex-develop.md` は Claude を本体にする起動例と Codex role の委譲手順を持つが、Codex 本体の worktree 読込例を持たない。動機と変更範囲は proposal.md を参照する。

ユーザーは各工程の既存 profile/account 指定を維持するよう指示している。公開文書は、そのアカウントのディレクトリが存在しない利用者にも使える必要がある。実ホームの設定・キャッシュの変更、認証の表示・複製、破壊的 git 操作、worker からの agent 起動は禁止。

## Goals / Non-Goals

- 本体向けの準備と開始確認を、通常のインストール成果物を変えずに再現できるようにする。
- 開始証拠の限界と、その先の停止位置を記録し、一件完走・hook 有効性・品質承認を混同しない。
- 品質の正本は現 main の develop。provider 別入口、role 起動、hook 配布、同期処理の実装修正は行わない。

## Decisions

### 1. 既存 Codex 文書へ本文を置き、共通文書からリンクする

`plugins/dev-workflow/docs/codex-develop.md` に「Codex 本体で worktree の版を読む」節を追加し、既存の Claude 本体の例を識別できる小見出しにする。`docs/worktree-recovery.md` のマージ前確認にそこへのリンクを足す。新たな独立ファイルは入口を増やし、共通文書への全文追加は provider 固有の説明を混ぜるため採用しない。工程・レビュー・hook の規則は複製せず、既存 references と一覧へリンクする。

### 2. 新しい一時 CODEX_HOME にローカル marketplace を導入する

公開例は `harness_worktree` と `codex_account_home` を利用者が指定する絶対パスとして扱い、端末固有の値や `~/.codex` への暗黙 fallback を持たせない。前者は marketplace root で、plugin 単体ディレクトリではない。後者は既にログイン済みのアカウント。harness の profile は既存指定を保つ。Codex CLI 自身の `--profile` は設定ファイルの別機能なので `codex-standard` を CLI のフラグには渡さない。

準備ブロックは次の順序にする。scratch と証跡はすべて `mktemp -d` の外部領域に保存する。

1. worktree の HEAD・status と `codex --version` を記録し、対象が marketplace インストール先でないことを確認する。
2. 私有一時ディレクトリに `codex-home` を作る。`CODEX_HOME` はコマンドごとの環境指定とし、呼び出し元の変数や HOME を書き換えない。最小 config は既存 worker 同様 `cli_auth_credentials_store = "file"`、`features.apps = false` とし、通常 config をコピーしない。TOML 最上位の `default_permissions = "probe"` と `[permissions.probe]` の `extends = ":read-only"`、`[permissions.probe.network]` の `enabled = true` を加える。
3. `CODEX_HOME="$codex_probe_home" codex plugin marketplace add "$harness_worktree" --json`、次に `codex plugin add dev-workflow@oratta-claude-harness --json` を同じ一時 home で実行する。各 exit を直後に検査し、失敗したら起動しない。
4. `marketplace list --json` の local source/root と、add 結果の `installedPath` を読む。インストール先の `skills/develop/SKILL.md` と元 worktree の同ファイルの SHA-256 を照合する。キャッシュが別パスの実体であることも記録する。変更後の再検証は新しい一時 home へ再導入し、`local` という版名だけで同一性を判断しない。

ここまでのブロックには認証やモデル呼出しを含めず、回帰テストから安全に実行できる marker を付ける。モデルを使う段階だけ、一時 home の `auth.json` を指定 account home のファイルへ symlink する（`codex-worker.py:239-266` の方式）。中身は読まず、表示・コピー・ログ添付をしない。更新やログインが必要なら止める。終了後は所有するプロセスの終了を確認してこのリンクだけを外す。実ホームの設定やキャッシュには操作しない。

実インストールを上書きする方法、`sync.sh`、未対応の `--plugin-dir`、通常 home の config 全体のコピーは、この検証手順には使わない。

### 3. 開始の実測は本体が、入口に境界を置いて行う

spec worker は Codex/Claude の別モデルや subagent を起動しない。実機による `$develop` 開始確認は R1 後の本体作業として tasks に残す。既存 main の SKILL と references を変更せずに測定する。ユーザーの #1856 待ちの指定により、Codex 本体で完走する入口をこの子で実装する必要はない。

本体は上の一時 home を指定し、既知 CLI の `codex -C "$harness_worktree"`（非対話は `codex exec -C "$harness_worktree"`） で新規の対話セッションを開く。開始依頼は **文字どおりの `$develop`** と issue URL、既存の `--profile codex-standard --account-home current=<指定 account home>` を含め、入口確認だけで停止するよう明示する。公開文書では account の値を変数/プレースホルダーで示す。`$develop` を shell 展開させず、対話入力か引用済みファイルで渡す。worker の `run` を本体の代用にしない。

入口確認の依頼では「読込元 skill と記録先の実読取まで、対象の編集・仕様化・role 委譲の前で停止」を指定する。CLI 0.163.0 の実測で `--sandbox read-only` はネットワークも遮断し、開始証拠の `gh issue view` が接続エラー（exit 1）になったため、一時 config の read-only 継承＋network 許可へ変更する。worktree と一時領域への書込拒否は残るが GitHub への書込は防がず、CLI の `--sandbox` は permission profile より優先されるため起動時に渡さない。この依頼では記録先を読むだけとし、既存 coordinator と同じ issue を並行して進めない。入口の版検査へ進める場合は `procedure-freshness.md` の既存規則を適用し、古い版の exit 1 を無視しない。意図したマージ前候補に印が必要なら、対象手順を commit 後、既存 `mark-preview` と検査の `--preview-worktree` を用いる（新たな bypass は作らない）。

開始の証拠は次の **3 点を同じセッションに結び付ける**。セッションの最終文やコマンド exit 0 だけでは合格にしない。

- `$develop` を含む入力、時刻、セッション ID/rollout の所在、CLI 版、元 HEAD、実際の cwd と一時 home。
- 当該セッションが一時 cache の `skills/develop/SKILL.md` を実際に読み込んだ tool 記録（または skill 展開の記録）。その実体パスと元ファイルのハッシュ一致。SKILL 本文の別コピーを prompt に貼る方法は使わない。
- 記録先の解決に着手した実操作（例: `gh issue view 1866 -R oratta/claude-harness` とその結果）と、その後の停止位置。Agent など未対応の provider 固有機能が必要になるなら、要求と停止理由を残し、hook が走ったと偽装しない。

本体が実ログから秘密を除いた必要な抜粋を #1866 に投稿する。開始が観測できたかと、その後続行できたかを別欄にする。停止だけの観測や plugin install 成功を開始成功に読み替えない。開始証拠を取れなければ「未取得/失敗」とし、受け入れ条件をチェックしない。本体の停止記録・mark stopped が必要なときは既存 epic 手順を使う。

### 4. 版更新のチェックに、本体の一件と turn 上限を追加する

`provider-compat-update.md` の既存「Codex 構成で worker を一件」の項目は維持し、別項目として **Codex を本体にして一件を正本どおりに流す**ことを追加する。その項目から上記 worktree 手順を参照する。今回の開始だけの証跡を、その更新チェックの一件完走として数えない。

もう一項目は `claude -p --max-turns <正整数>` が実際に turn 上限へ達して停止し、上限後の継続や残留プロセスが無いことを確かめるものにする。既存 `references/claude-role-launch.md` と `scripts/claude-role-live-check.py` の capability/verification 手順へリンクし、CLI の受理や help 表示だけを証明にしない。probe の機械判定は品質合格ではない。拒否・不作動なら上限を外さず停止し、版・要求値・termination・観測・exit を記録する。

対象 provider ごとの実施条件と失敗時表の番号参照も追従させる。実モデルを呼ぶ項目は費用のあるチェックとして明示し、未実施はそのまま記録する。この子の受け入れ条件はチェック項目の追加であり、全項目の実機成功を新たに必須にはしない。

### 5. 準備の隔離と、記録の取り違えを回帰検査する

`plugins/dev-workflow/tests/test_codex_worktree_docs.py` を作る。文書の marker 付き準備ブロックを外部一時領域で実行し、fake codex で全呼出しの CODEX_HOME が専用領域であること、marketplace root と install selector、生成した cache の元との一致、非0/不一致なら後続起動しないことを確かめる。対照 home に sentinel を置き、設定/キャッシュの不変と認証未作成を確認する。外側の HOME や認証を利用せず、実モデルは呼ばない。

あわせて本文の導線・必要な二つの確認項目・既存 live-check へのリンク・未取得を成功としない説明を検査する。負例は一時コピーに誤った home/selector や不一致 cache、必須項目欠落を作り、検査が失敗することを確認する。文書だけの字面一致テストを実機開始の代用にはしない。

## Feasibility evidence

2026-11-29 の spec 段で `codex-cli 0.163.0` を実行し、新しい一時 CODEX_HOME で marketplace add / plugin add / marketplace list がすべて exit 0。登録元は local の worktree root、`installedPath` は一時 home 内の `dev-workflow/local`、元と cache の SKILL は SHA-256 `4640cbb9a9af51da7e64d4d37b058e7f808db49a3651ddefd7e05d7f9f43cf7f` で一致した。auth.json は作成していない。公式の [Package your plugin](https://developers.openai.com/plugins/build/plugins) も local marketplace と cache コピーを説明するが、0.163.0 の手順の根拠はこの実測と CLI help とする。

これはインストール経路の実現可能性の確認であり、モデルによる `$develop` 開始は未実施。worker の起動禁止を越えてその成功を宣言しない。実証跡の所在とコマンドの各 exit は #1866 に残す。

## Risks / Trade-offs

- 対話モデルが停止境界を守らない可能性 → read-only と単一担当、入口限定の依頼を併用し、委譲・編集へ進む前に所有セッションを止め、観測範囲を記録する。
- 一時 home は通常の config/接続を引き継がない → 足りないものは未取得として止め、実ホームのコピーや暗黙 fallback で埋めない。
- 認証リンクは既存アカウントを参照する → 秘密を一切出力せず、更新要求で止める。証跡に auth.json を含めない。
- main が検証前に更新される → 実際の検査結果と元 HEAD を残し、必要なら既存 preview 印で明示する。main 一致や完走を推測しない。

## Migration Plan

R1 承認後、文書・テスト・実測・変更記録を同じ PR に揃える。版更新や実ホームへの配線は不要。戻す場合はこの文書とテストの変更を PR で戻し、一時検証環境は所有プロセス終了後に片付ける。
