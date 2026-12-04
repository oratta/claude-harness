# Design

## Context

動機と範囲は proposal.md。調査基準は dispatch HEAD `8d984b07de515d8b1a7d1b95177e6667099ee349`（2026-12-01）。仕様化判断は https://github.com/oratta/claude-harness/issues/1917#issuecomment-7309287047 。

| 元 issue | 現在の証拠と残る範囲 |
|---|---|
| #1850 | `references/develop-operations.md` と二つの provider 対応は存在する。`scripts/check-develop-operations.py` と `tests/develop-operations.bats` が既存のずれ検査。`skills/develop/**/*.md` の探索と targets の登録に `epic*.md` は既に含まれる。実機で一件をゲートまで完了した証拠は今回取得する |
| #1851 | https://github.com/oratta/claude-harness/pull/1886 はマージ済み。最大 surplus、リセット権なし、更新失敗・オフの除外、候補なし exit 1、既定引数、引数拒否、無人制限、起動理由は既存コードと証拠を照合する。`subscription-launch.py` には手順書の版検査がまだ無い。モデルの根拠と実アカウント二つの出力も残る |
| #1854・#1855 | `agent_setup` は cld と Claude の settings/model、初回指示は `/develop`。tmux の入力待ち・到達確認と `child-log-read.py` は Claude のログ形式。entry.md と docs/codex-develop.md は Codex エピックを明示的に停止する |
| #1871 | `epic-child-state.sh:13,175-179` は五接頭辞で同じセッションの直前の sender を引き継ぐ。`bats --filter 'notification input:' plugins/dev-workflow/tests/epic-child-state.bats` は 4/4・exit 0。parent/startup の通知後の `stopped`、owner の通知後の owner-away、本文途中・command-name を確認済み。既存仕様は origin.kind を読まないと明記している。単に起票時の説明に合わせて origin.kind の新分類を足さない。実機で接頭辞では拾えない実入力を得た場合だけ、不足を記録して既存の送り手の意味を保つ修正を行う |
| #1868 | Rpc.timeout は 15 秒、thread/start も同じ期限。題名の並行実行原因はコメントで撤回されており未確定。今回の spec worker はモデル起動禁止のため実測しない。実装時の最初の調査で thread/start の応答を計測し、遅延許容と有限上限を決める |
| #1880 | 今回の起動失敗が代表 issue に記録済み。さらに一時領域に `cache/dev-workflow/test-sha` と `cache/capability-registry/test-sha` を作り、現行 prepare を実行すると `hook_runtime_dependency_missing` を再現した（検査 exit 0＝期待した失敗を観測、runtime 書込なし、モデル・server・認証は未使用）。兄弟を `plugin.parent/capability-registry/scripts` と仮定する両入口が原因 |
| #1881 | docs/codex-develop.md、archived codex-hook-runtime design、CODEX-WORKER.md に古い未取得の説明がある。照合元は https://github.com/oratta/claude-harness/issues/1863#issuecomment-7236818972 。コメントの個人パスの指摘は親の「条件の答え」に従って修正する。任意の共通指示説明の増補はしない |
| #1894 | 起動例の env 除去に CODEX_ACCESS_TOKEN が無い。worker の DROPPED_ENV・共有認証定義との関係を先に確認し、TUI/exec 両例とダミーテストを揃える。認証優先順位を実課金で確認済みとはしない |

## Goals / Non-Goals

**Goals:** 既存の承認・状態・レビュー契約を使い、Codex 本体・子・親を Orca/tmux から動かす。未確認の動作と実機成功を区別する。

**Non-Goals:** 本体別の工程コピー、別の承認台帳、永続 worker transport、flatmate の変更、追加の guard 検出、住人の Bot トークン移動、無人制限の独断解除。旧通知処理を作り直すことも目的にしない。

## Decisions

### 共通工程を変えず本体別の操作を足す（#1850・#1855）

既存台帳に、子の起動と操作、見張りと背景待ち、主の返事の照合、子の会話読取、声かけとキャッシュ維持の名前付き操作を追加し、両 provider に同じ操作集合・anchor を持たせる。共通 epic*.md は条件と順番、各操作を呼ぶ箇所だけを持つ。CLAUDE の Monitor/TaskStop/ログパスや Codex の terminal ID を共有本文に直書きしない。既存 check-develop-operations の OPERATIONS・targets と変異テストを同時更新し、epic-loop、epic-stop、epic-keepalive、epic-child-stop、epic-merge-wait 等も走査・誤操作語混入検査に含める。

| 追加する操作名 | 共通の入力と結果 | Claude 対応 | Codex 対応 |
|---|---|---|---|
| `op:child-session` | 親子/launcher/CLI/固定 plugin と起動・返事・終了の指定。既存 dispatch の行出力を返す | 既存 epic-dispatch と launcher の実操作 | 同じ部品に CLI を指定し、保存した CLI と実入力確定を使用 |
| `op:epic-watch` | wait の元引数、元作業 ID と必要な自己通知 ID。結果の全行と生存/停止を回収 | 既存背景実行/Monitor/TaskStop | ホストの実行 handle で回収。通知復帰が無ければ継続待機し、どちらも不能なら停止 |
| `op:owner-reply-check` | 停止 URL/対象発言 ID/時刻/本人または親経由の経路。既存照合の成否 | 現行 owner-reply-check の Claude ログ検査 | Codex 読取口で実入力を対応付け、同じ真正性条件で照合 |
| `op:child-log-read` | 保存した子 CLI/account/thread と読取目的。既存 child-log の出力 | 現行の本体一本の選択と私有形式読取 | cwd/thread/turn を照合した rollout 一本を同じ出力へ正規化 |
| `op:cache-keepalive` | 対象の現行状態/実活動/期限/予約文。送信または skipped/failed と観測証拠 | 既存 TTL と画面・空欄・到達検査 | Codex の期限根拠と画面・空欄・到達検査。予約文を承認にしない |
| `op:child-state-sync` | 対象子と現在の入力/終端の観測。現世代の状態または非対象 | 現行入力/Stop hook の結果を確認 | 同じ状態更新口を明示実行し、rollout の現イベントを重複なく反映 |

Claude 側は現行の Monitor・背景実行・TaskStop とログを操作対応へ移す。Codex 側はホストが実際に返した背景実行 ID を保持し、同じ ID の出力を回収する。元 wait と自己通知タイマーの ID は区別する。45 分以内の自己通知、12 時間の総上限、純粋 timeout の掛け直し、主への未回答の問いを残す契約を維持する。ホストに背景復帰が無ければ同一ターンの継続待機で回収し、待っている間に終了して成功としない。復帰も継続待機も実行できないホストでは理由付き停止とし、未適用の hook を実行済みにしない。

Codex 親のキャッシュ期限は Claude の ttl 判定から推測せず、Codex の実ログを使う。親 provider 未指定は Claude のままで、Claude の cache_ttl_of・5m=21600秒・1h/unknown=3000秒と明示 timeout の優先順位を変えない。明示 Codex の既定上限は最後の本体リクエストから25分までの残り秒（最大1500秒、0未満は0）とする。文書上の30分より5分前に本体へ戻す政策値で、約70分強の手元計測を保証にしない。account/cwd/thread と時刻を確認できない場合は0秒で既存 timeout に戻し、読取不能を記録して停止する（即時の掛け直しを繰り返さない）。Codex 対応に書くキャッシュ維持が必要な明示待機もこの残り秒以下にし、共通本文の Claude 用21600秒をそのまま Codex へ渡さない。声かけの予約文と返事は通常の入力・主の返事・承認・本体リクエストの新たな期限根拠として数えない。Monitor の有無を推測して手順書を複製する案は採らない。

Codex 子への声かけは、停止済みと作業待ちのどちらも、保存 rollout の最後の確認済み本体リクエストから 1500 秒以上 1800 秒未満に送る。Codex の文書上の 30 分のうち最後の 5 分を使う。予約文と返事の往復は基点から除き、同じ停止または作業待ちの同じ基点で二度送らない。基点が不明・未来、範囲外、前回の声かけが未応答なら送らない。停止期間上限、回答済みの除外、停止済み子の会話量除外、作業待ちの初回開始と上限は引き続き使う。Claude または CLI 未指定の子は 3000 秒以上 3600 秒未満の窓を使う。

停止済み子は `sync_child` 後に、保存 home/cwd/thread と現行 turn の完了を共用読取口で確認し、停止発言の `final` の非空 ID と `stop_uuid` を照合する。欠落・複数・不一致は `skipped no-transcript` とする。送信直前に世代・停止 ID・未回答を確認し直す。作業待ちは `keepalive_background` の現行世代・同じ待ちの照合を使う。いずれも前景入力待ち・空欄・確認画面なしを再観測し、送信後の予約文が保存 thread に届けば `sent`、未到達なら `failed send` とする。

既存契約の改定は次の MODIFIED に限定し、既存 Scenario を維持して Codex の適用範囲を足す。

| capability / 要件 | Claude の既定契約 | 明示 Codex の適用 |
|---|---|---|
| dev-workflow-epic-state / 止まった子への声かけは本体の会話ログ 1 本で判定する | entrypoint=cli、非 sidechain、最新時刻の一意性と stop_uuid の検証 | 保存 account/cwd/thread/turn と停止イベント ID の一致する rollout 一本。後続の同じログを使う判定も provider の正規化した読取へ接続 |
| dev-workflow-develop / child-log は最新の会話ログと子の発言を決まった規則で選ぶ | 既存の Claude ログ選択・固定文往復の除外 | 保存 thread 一本を同じ出力へ対応。主の入力の数え方と本人承認の照合を区別 |
| dev-workflow-develop / 上限を明示しない wait は親の会話キャッシュの有効期限で上限を決める | cache_ttl_of と21600/3000秒 | 最後の本体リクエストから25分以内、最大1500秒、不明0秒 |
| dev-workflow-develop / 子の声かけには最後のリクエストと停止期間の期限を適用する | 3000 秒以上 3600 秒未満、停止期間上限 | 1500 秒以上 1800 秒未満、同じ停止・基点につき一度 |
| dev-workflow-develop / 作業待ちの声かけは同じ待ちの初回開始から最大12時間に限る | 1h TTL、3000 秒以上 3600 秒未満、初回開始からの上限 | 1500 秒以上 1800 秒未満、同じ作業待ち・基点につき一度 |
| dev-workflow-owner-reply-check / owner-reply-check.sh は会話ログに主の発言が実在するかを終了コードで返す | 二引数・指定 Claude projects の JSONL のみ | provider/account/cwd/thread を明示し、同じ本人入力/locate/relayed と出力・終了コードへ対応。暗黙のログ探索なし |

手順書の混入検査の契約は develop-provider-operations「対象一覧と禁止表現を検査する」へ集約する。追跡本文・固定一覧・既知出力 fixture を入力に、既知の禁止語、操作集合/anchor/リンク、対象の漏れを検査する。本体別対応の具体名と実装配線の語は通す。操作名が合っていても対応本文の意味が誤っている文書は通り得ることを fixture と段落で明示する。全同義語・未観測分岐・意味の全誤りを塞ぐことを完了条件にせず、実機とレビューを別に必要とする。manual-codex-develop はこの共通段落を参照し、別の混入検査を定義しない。

### 子の CLI と会話形式を状態の記録で固定する（#1854・#1855）

launch に子 CLI の明示指定を追加する。未指定は従来の Claude、Codex は既存 bin/cdx と `$develop` を使い、CLD_DEFAULT_ARGS・Claude 専用 settings/model は渡さない。CDX_DEFAULT_ARGS と account home の既存契約を使う。CLI の指定は Orca/tmux という launcher の指定と別にし、状態に保存する任意欄を追加する。旧記録の欄なしは Claude。reply/relaunch/close/wait は保存した CLI を使い、途中の親の環境から選び直さない。モデルや compaction の設定は当該 CLI の既存引数・有効設定に従い、不明な Claude 設定を Codex に翻訳して渡さない。

cdx は親の CODEX_HOME を継承するだけではなく、登録簿から選んだ home で上書きする。初回の選択結果の登録 account/home・実読込 plugin root/指紋と、起動後の cwd/thread を子の状態へ対応付ける。再起動は保存 home だけを候補にする外部の一時登録簿を既存 CLAUDE_ACCOUNTS_FILE で指定し、同じ cdx を使う。保存 home が不適格なら停止し、別アカウントを選び直さない。通常登録簿の書換えや独自の preview 配布/選択 override は追加しない。

実装の接続点は `epic-dispatch.sh` の `agent_setup` と launch/relaunch の成功分岐。子の起動試行ごとに repo 外の専用一時領域を用意し、選択結果の出力先と実際の `CLAUDE_ACCOUNTS_FILE` をクォートして Orca/tmux の対話シェルの cdx に渡す。`subscription-launch.py` の `procedure_statuses` が適格判定に使った cache root/指紋を保持し、`main` が選択済み ID・正規化 home・root/指紋を `execvpe` の直前に原子的に書く。書けなければ起動を止める。

`epic-launch-codex.py` の `foreground`・`delivered` と `epic-launch-codex.sh` の `codex_confirm` で、送信前の一意な PID・cwd・開いているファイルから特定した home を選択結果と照合し、初回入力後に同じ PID/home/cwd の rollout 一本で送信後の同一本文を確認して実 thread ID を試行へ返す。通常の reply/keepalive は送信前から保存 thread に限定する。端末部品の stdout 契約を保ち、launch/relaunch の成功分岐で試行と worktree を照合してから `es_modify` 一回で端末・worktree・account/home・root/指紋・thread を保存する。turn・入力世代は既存の `epic-child-state.sh` に任せる。観測欠落・複数・不一致・保存失敗では、分かった端末と失敗段階を残して失敗を返す。入力済みの可能性があるため自動再送しない。

reply で再起動し得る `deliver` には、現登録簿の保存 ID/home に一致する一件だけを含み、オフ設定を保持した一時登録簿を渡す。再起動前は同じ cdx の適格判定を通して保存先を利用できることを確認してから既存端末を閉じる。登録消失・home 変更・不適格は理由付き失敗とし、再起動成功時に新しい端末と実 thread をまとめて保存する。

Codex の会話は記録した account home の sessions のうち cwd/thread が一致する一本を明示的に選び、thread/turn、時刻、ユーザー入力、assistant 最終発言、作業中と終了を既存 child-log 出力契約へ対応させる。Codex の rollout を Claude の私有 JSONL だとみなさない。親の主本人の返事照合も同じ provider の読取口を使い、引用・ツール出力・通知・親経由の文を本人の承認にしない。親経由の返事は現行の停止 URL・日時・権限の照合を通す。再開後の旧 thread/世代の状態で送り直さない。

Codex の子の入力と終了は、rollout の読取結果を既存の状態更新口に正規化して保存する。現在の Codex hook 定義は PreToolUse だけなので、新しい Stop hook の存在には依存しない。共有の子の状態操作から明示的に更新口を呼び、実ログで現 thread/turn と終端を照合する。子のターン終了時に呼ぶほか、親が wait/reply/keepalive を判断する直前にも同じ口で入力と終端を同期し、主が直接入力した再開も拾う。複数回読んでも同じイベントを二つの世代として保存しない。Claude hook の自動適用や、子の最終発言だけで状態保存済みとする案は採らない。既存の排他・世代・sender・三つの終了状態・背景待ちの意味を保つ。Codex の読取は小さな共用 `codex-session-read.py` にまとめ、状態・child-log・owner-reply で重複実装しない。

Orca/tmux とも、選んだ CLI の入力待ち・確認画面・入力欄の空き・送信到達を観測する。未知画面では送らず、シェルへ入力しない。Codex の起動指示と reply の確定を実機で確認してから sent/started にする。keepalive は入力を消さず一回送る。新しい別の待機ツールは作らず、既存 child-log-read、owner-reply-check、epic-child-state、起動部品に必要な provider 対応を足す。

### Codex 子の起動コマンドに hook の設定を渡す（群 10）

初回起動と再起動の共通の事前検査では、実行中の `epic-dispatch.sh` と同じ plugin の `codex-hook-runtime.py` にある `guard_environment()` で guard のパスを解決し、runtime 準備と同じ依存検査を読み取り専用で使う。初回は `launcher create` の前に行う。Orca の `worktree create` が空のシェル端末を作る場合があるためである。再起動は、既存端末を閉じる `launcher deliver` の再起動経路を呼ぶ前に行う。解決・依存検査が失敗したら、その時点で理由付きの非ゼロを返し、端末の作成・終了や入力送信に進まない。既存プロセスへ送るだけの通常 reply では guard の再解決を要求しない。

選択結果の `codex_plugin_root` は `cdx` が選んだ home の手順キャッシュの記録であり、起動元の guard の解決には使わない。初回には子の保存値が無く、試験用 cache では別 plugin の依存の由来も解決できないため、群 6.3 では照合した候補の完全な worktree から dispatch を実行する。再起動でもその起動試行の dispatch と同じ plugin から再解決し、account/home は従来どおり保存値に固定する。試験中は初回と再起動で同じ候補を使う。

`codex_launch_attempt` は事前検査で得た guard の 4 変数（`DEV_WORKFLOW_CODEX_GUARD_DIR`、`DEV_WORKFLOW_CODEX_GIT_GUARD`、`DEV_WORKFLOW_CODEX_SECRET_GUARD`、`DEV_WORKFLOW_CODEX_ASK_GUARD`）の値を既存のクォート処理で個別に包み、共有の `agent_cmd` で `cdx` の前のコマンド内代入にする。Orca/tmux の対話シェルが親の環境を継承しなくても、`cdx` から最終 Codex CLI に届く。実 home の hook の配布・設定変更は行わない。

信頼は CLI の `--dangerously-bypass-hook-trust` を、承認済みの hook 設定を持つ一時 home だけを登録した群 6.3 の起動・再起動で `CDX_DEFAULT_ARGS` に明示する。既存引数を保ったまま既存のコマンド内代入を通して届ける。群 6.3 はその指定と一時 home の hook 準備を確かめてから起動・再起動する。dispatch に全アカウント向けの信頼省略を追加せず、通常の起動は既存の信頼設定に従う。App Server の `thread_config` は worker の経路で使う。

### Codex 子の起動コマンドに手順版の比較元を渡す（群 11）

子の `cdx` は、登録 home の手順版を `CLAUDE_HARNESS_DEV_DIR` の checkout で取得した `origin/main` と比較する。tmux と Orca の端末は親のシェル環境を継承するとは限らない。親の版検査と同じ比較元を使うため、dispatch が親の同変数から比較用 checkout を解決して絶対パスにする。群 10 の guard 変数と同様に個別にクォートしたコマンド内代入にし、両 launcher の初回・再起動と、再起動前の保存 home の適格性検査で同じ値を使う。相対指定の基準は親の起動時 cwd。候補 worktree、登録 home の cache、子の cwd、Claude の設定ファイルは比較元の探索には使わない。

dispatch の事前検査はローカルで行う。未設定・空・存在しないパス、Git checkout として読み取れないパス、`origin` を設定していない checkout は、変数名と確認事項を示して非ゼロで止める。初回は worktree 作成前、再起動は端末を閉じたり入力を送ったりする前に行う。比較元の URL や認証情報は診断に出さない。main の取得と適格性の判定は既存の `cdx` が行うため、事前検査の成功後でも取得不能や版不適格なら起動できない。保存 home の固定、版の比較と preview 印の契約、起動しない通常 reply、Claude 子の起動条件は従来どおり。

Claude の設定を読み込まない端末でも、直接の `cdx` と `sbscllm` の Codex 候補には比較元の明示が必要。通常の利用者向け README と実機手順に、利用者が用意した比較用 checkout の絶対パスを呼び出し元のシェルで export する方法を書く。試験では開始時の版検査に指定した比較元を初回・再起動に共通で使う。配布文書には個人の固定パスを置かない。

### Orca・tmux の Codex 子を一時スクリプトから起動する（群 12）

候補 `74abded1` の tmux 実機では、群 10・11 の代入を含む起動行が約 1,000 バイトで切れ、Enter が処理されないまま 60 秒後に起動失敗となった。macOS の端末の 1,024 バイトの行入力上限に達したと見られる。起動時に渡す値が増えても端末入力が伸びないよう、既存のクォート済み代入と `cdx` の呼び出しをファイルに書く。Orca・tmux の初回と reply による再起動には、クォートした絶対パスを Bash で実行する一行だけを渡す。Orca が空の端末に入力する場合と端末作成時にコマンドを指定する場合の両方に適用する。端末に渡す最終行は、クォート後のバイト数に Enter 相当の 1 バイトを加えて 1,024 バイト未満とし、長い一時パスでも上限超過を起動前に検出する。

起動試行ごとに worktree 外の既存の一時領域（`${TMPDIR:-/tmp}` 配下の専用 `mktemp -d` ディレクトリ）を使う。ディレクトリは作成時から `0700`、スクリプトは作成時から `0600` とする。Bash が読み込むためファイル自体に実行権限は要らない。子の worktree を作る前に準備でき、別の利用者による読み取りと並行試行のファイル共有を防げる。群 10・11 の guard・比較元、登録簿・選択結果のパスと既存引数はファイル側で渡し、子の cwd と保存 account/home の照合を保つ。

初回は `launcher create` が空の Orca 端末を作り得るため、その呼び出しより前にスクリプトの書き込みと起動行の検査を完了する。再起動でも既存端末を閉じ得る `launcher deliver` より前に完了する。準備に失敗したら段階が分かる診断と非ゼロを返し、診断にコマンド本文や代入値を出さない。試行の結果を回収するまでファイルを保持し、成功・失敗の終了処理で既存の一時ファイルとともに削除する。削除済みのパスは手動再実行の案内に使わない。

tmux で入力待ちに達しないなどの起動失敗では、ペインを確認するコマンドを先に案内する。子が動いていないことを確認してから、失敗した初回起動または reply 再起動と同じ条件で dispatch の起動準備を通し、新しい一時スクリプトで既存の子ワークツリーから再試行する。再試行でも行長を検査し、reply 再起動では保存 account/home の照合を行う。

対象は Codex の初回と再起動に限る。Claude 経路には今回の guard・比較元の代入の増加が無く、この失敗も観測されていないため、Claude の起動コマンドと入力待ちの扱いには手を加えない。既存の子に返事を送るだけの通常 reply では起動ファイルの準備を求めない。

### Orca・tmux の Codex 子で警告と状態行の折り返しを扱う（群 13）

[候補 `6c2a2fe4` の実機記録](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7330233109) では、tmux の再試行で短い起動行が実行された。新しい一時 home では最初に `Trust this folder?` で止まり、操作者がフォルダを信頼した後は入力待ちまで進んだ。80 桁の画面で長いパスを含む状態行が 2 行に折り返し、群 10 の起動引数による `⚠ 2 warnings · f2 to view` が最下行に付いたため、固定位置と最下行の完全一致に頼る判定は入力待ちを拾えなかった。警告を閉じても折り返しは残る。

フォルダの信頼は実機の準備で扱う。群 13 では一時 home で Codex を開き、確認画面で信頼を登録する手順を用意した。登録方法は群 14 で更新する。フォルダの信頼と hook の信頼引数は別の設定である。launcher は確認画面への入力を送らず、起動失敗の案内には既存の端末確認・再試行手順を使う。

空の入力欄の確認には、最下行のショートカット、モデルと作業パスの状態行、その直前の入力欄を組み合わせる。最下行には既知の形式の警告表示を許す。群 13 では、状態行の続きとして折り返されたパスを扱った。Orca の `terminal read --screen` と tmux の `capture-pane -p -e` は同じ判定関数を使う。Orca の draft、確認画面、処理中の印、送信直前の確認、会話ログによる到達確認は引き続き使う。

### 題名付きの入力待ちと端末配下の Codex を確認する（群 14）

[候補 `6a55459a` の実機記録](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7330233109) では、最初のターンの後に状態行へ会話の題名が付き、80 桁で折り返した続きに空白と日本語が入った。続きに空白を含まないパスだけを認める判定では、空欄を確認できず親の reply が届かなかった。共通判定は画面末尾の現在の入力欄の直後から既知の最下行までを状態表示の範囲として扱う。空行を除いた先頭行でモデルと作業パスの印を確認し、残りの行の字面はパスや題名の形式に制限しない。間に別の表示を挟んで会話履歴の入力欄までさかのぼる判定はしない。これにより端末幅と題名の内容に依存せず、群 13 の警告と折り返しも通せる。

同じ候補では、試験準備が残した `codex app-server` と対話の Codex が同じ作業フォルダにあり、名前と作業フォルダで数えると候補が二つになった。送信先として選んだ tmux のペインまたは Orca の端末と OS のプロセス観測を結び付け、その端末の配下にある対話の Codex に候補を絞る。常駐サーバーとその配下の補助プロセスは候補から外す。端末との関係を確認できない場合や一意に決まらない場合、名前と作業フォルダだけへの切り替えはせず、既存の送信失敗として扱う。送信後も同じ端末と PID を照合し、既存の home・現行 thread/turn・会話ログの照合を使って到達を確認する。

操作者が、承認済み試験フォルダの絶対パスごとに一時 home の `config.toml` に信頼を登録し、他の設定を保ったまま対象と登録先を確認する。素の `codex` では確認画面が出ず信頼を登録できない事例があり、子と同じ `cdx` を準備のために起動する案でも対話プロセスの起動と終了が余分に必要になる。設定への直接登録なら、試験準備で Codex を起動せず、信頼する範囲を試験フォルダだけに限定できる。準備の最後に、その一時 home に属する常駐サーバーが残っていないことを確認し、残っていればその home のサーバーだけを操作者が停止して再確認する。配布文書は操作者が指定するパスを使い、最初の子の起動は試験用登録簿を使用する既存の手順で行う。

### Codex 子の入力を確定し、子の本体がゲートを続ける（群 15）

[候補 `8cce0d2d` の tmux 実機記録](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7330233109) では、二度目の親 reply で文が入力欄に残り `failed 3 send` となった。短い初回入力でも発生例がある。この試行の子本体の rollout では、操作者が Enter を押したあとの 08:51:08Z に返事のターンが始まった。貼り付けと判定された直後の Enter が消費された可能性はあるが、端末内部の判定までは観測できていない。`epic-launch-tmux.sh` の Codex 分岐は `type_line` で文と C-m を一度送って `codex_confirm` のログ確認に入り、入力欄に残った場合の回復がない。

初回入力と reply（再起動直後の入力を含む）は文を一度だけ送り、既存の送信確認時間の中で、現在の入力欄にその文が残りターンが始まっていないと確認できる場合にだけ Enter を単独で追加する。各追加の直前に端末・対話プロセスと入力欄を再確認し、ログの送信後のターン開始や画面の処理中・確認画面・入力の変化が先に見えたら追加を打ち切る。既存の到達照合で成功を決める。群 14 の空欄確認は最初の送信に使う。keepalive は従来の一回送信に限る。

Orca の `orca_codex_send` も単発の `terminal send --text … --enter --wait-submit` とログ確認で構成される。現行 CLI の help では、対応ホストの認識済みエージェントにはブラケット付き貼り付けを使い、`--wait-submit` はターン開始を観測するだけとある。コードと CLI の契約は tmux の文字列と C-m の直送と異なる。Orca で同じ失敗を観測した証拠はまだない。実装で同じ残留条件を照合し、実機で短い初回入力と長い reply を確かめる。Orca で同じ欠落を再現できる場合だけ、対象端末と同じ入力欄を確かめて Enter 単独で回復できる経路を使う。入力受理や待機のタイムアウトだけでは追加しない。

[試験 PR](https://github.com/oratta/codex-develop-trial/pull/18) の子と役の rollout では、本体が最初の G の `needs-reviewer` を受けた後、既存の G とレビュアーに `followup_task` を送り、G 自身もレビュアーを待った。本体は `wait_agent` を繰り返し呼べていたが、08:57:46Z に終わったのは G の `工程中断` で、補足レビュアーは動いていた。本体は 08:57:54Z に「状態: 作業報告」でターンを終え、レビュアーは 09:00:43Z に完了した。その通知で本体の次のターンは始まらなかった。この試行では G の正式な補足 Gate Result と、再開した G の補足待ち報告を区別する必要がある。

`gate-result.md` には補足の固定 HEAD・元の三表・残差・回数・fresh G への受け渡しがある。一方、Codex 側の `op:role-wait` は前景コマンドの session ID・JSON・終了コードだけを説明していて、Codex の名前付き役を実際に利用した場合の元の役 ID、個別の結果回収、途中通知と正式な return の区別が具体化されていない。Codex 本体が `gate-result.md` の手順の主体となり、選択・記録を経て、補足の不足分だけを新しい独立レビュアーに渡す。元の役 ID またはコマンドの session ID を保持し、既存の上限まで同じターン内で待つ。補足結果を回収して検査した本体が、前の Gate Result と結果を新しい照合・振り分けの G に渡す。G 同士や G とレビュアー間に待機・中継を任せると、本体が必要としている成果と別の役の終端が混同される。残差が残った `review-incomplete`、結果未回収による工程中断、正規の `passed` はそれぞれ既存の手順で扱う。

親の `wait --watch-stopped` は受け取った世代の主の返事待ちか、依存待ちの印を持つ作業報告を扱う。今回の作業報告にはその印がなく、親の `reply --as parent` が `skipped 3 not-stopped` になった。補足の相手は子の本体が起こした役であり、親に渡す判断や返事はない。親が自由文から停止を推定して声をかけると、通常の作業報告や既に再開した子にも入力しうる。今回は子が同じターンで結果を処理する。親の検知と声かけは既存の対象を使い、上限などで処理を断念する場合は子が未回収の役と理由を記録して正規の工程中断にする。

Codex の画面への切り替え後は tmux のスクロールバックにも `cdx: selected=…` が残らなかった。`codex_launch_attempt` は `selection.json` と `delivery.json` の home・作業フォルダなどを照合した上で account/home、端末、thread を子の状態記録に保存する。一時ファイルの片付け後も読めるこの記録を、一時登録簿と現行 thread の入力に照合する。再起動は保存した account/home と新しい thread の入力を対応付ける。

### Codex 子の入力確定と候補版の引き継ぎ（群 16）

[候補 `c48d47de` の実機一覧](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7330233109) と子 #19 の rollout を照合した。tmux の二度の親 reply は文が欄に残り、追加の手動 C-m の後にだけ新しい入力が現れた。最初の C-m が Codex 内でどのように処理されたかは未観測。採取した残留画面は、題名付き状態表示の下が `⚠ 2 warnings · f2 to view` だけだった。空欄の題名付き画面には同じ警告とショートカットが併記されている。`screen_reason` は入力欄を探す前に最下行をショートカット付きの `FOOTER` で照合するので、残留画面は `unknown-state` になり、`may_submit` が Enter を止めていた。

待ち時間だけを増やしても、この画面では Enter の追加に進めない。既存の送信確認内で残留を再観測し、送った文を探すときだけ、既知の警告だけの最下行を許す。状態表示・現行入力欄・連続した折り返しから文全体を照合し、曖昧な行を拾わない。送信後のターン開始、同じ対話プロセスと保存済みの識別情報は既存のログ照合で確認する。初回・reply・再起動とも、条件成立時に Enter だけを最大一度追加する。最初の観測で描画が揃わなくても、既存期限内で再観測できる。keepalive は従来どおり一回送信とする。

Orca 1.4.287 の子 #4 は `source=screen` の最下部に、空欄の案内、モデル名と作業パス、ショートカットと警告を返した。採取した JSON に ANSI と `draft` が無く、案内の行は ANSI 薄字を必須とする分岐を通らず `input-not-empty` になった。`orca_codex_ready` がここで時間切れになり、Codex に最初の文を送る分岐には入らなかった。送信前の救済は、ANSI と draft が無い Orca の画面で、既知のショートカット付き末尾と状態表示で特定した現行入力欄に案内文が一行で完全一致するときに限る。同じ文字列を打ち込んだ場合は観測上区別できない。非空の draft が取れた場合は常に見送り、それ以外の非空欄・不明画面にも送らない。

Orca の最初の送信には既存の `terminal send --text … --enter` を使う。CLI の help では対応ホストの認識済みエージェントにブラケット付き貼り付けを使うため、tmux の生入力と同じ Enter 欠落が起きたとはいえない。Orca でも送信受理後に同じ文が現行入力欄に残ったことを他の追加条件とともに確認できれば、同じ期限内に端末への Enter 単独入力で回復する。CLI が `--enter` なしの `--text` に制御文字をそのまま渡す契約を使い、文を再送しない。案内と見分けられない文字列は残留としても扱わない。CLI の受理とタイムアウトは到達・残留の証拠に使わない。

子 #19 の rollout の初回 `$develop` 入力には子と親の情報だけがあった。`codex_launch_attempt` が送る初回文・再起動文には候補の指定がなく、`codex_prepare_attempt` が `cdx` へ渡す `CLAUDE_HARNESS_DEV_DIR` は main 比較用である。候補の指紋が main と異なるとき、`--preview-worktree` を省くと版検査は候補の印を照合できず、main 履歴にも見つからないため `continue (fingerprint-not-in-main-history)` になった。完走試験の開始条件で止まり、親から候補の四項目を受け取った後は `preview` で続行した。

完走試験の起動ブロックから、既存の `verified.json` の絶対パスを dispatch へ明示する。dispatch は証跡から `preview_worktree`（`cwd`）・`candidate_head`（`head`）・`worker_run` を得て、証跡のパスと対象の子 issue の完全 URL とともに、初回・reply 再起動の `$develop` 入力へ載せる。子のシェルや tool shell の環境継承に依存せず、短いシェル起動行はそのまま使える。子は自身の実読込 cache・選択した一時 home を既存の固定コマンドで候補と照合し、その子の URL と `--preview-worktree` を指定して開始時の版検査を行う。記録先ごとの印の発行順を維持し、再起動でもその子の印を確認する。候補指定を省略する通常の起動と既存端末への通常 reply には候補試験の条件を加えない。

子 #19 は Codex 本体の照合が `preview` でも Claude の W が marketplace の手順書を読んだと報告した。候補に固定されていたのは Codex executor の `worker_run` で、Claude の例には「同じ plugin」とだけあり、候補元と役の実読込元の照合が指示されていなかった。配布後の一致を前提にすると、マージ前の候補だけで混在構成を通した証拠が残らない。完走試験の Codex 本体が Claude の役を起こすときは、照合した元 worktree の launcher、同じ plugin の `--plugin-dir`、同じ候補に結び付く Claude launcher probe を使う。一致する probe が無い場合は群 18 の手順で作る。役指示でもその root の正本を読むよう明示する。launcher は既に plugin の内容を probe に束縛し `claude -p` に `--plugin-dir` を渡す。実際に読んだ出所を子の役の記録と突き合わせ、marketplace を読んだ場合や出所が欠測なら候補版だけの完走は未確認とする。通常の Claude 設定やインストール先を変える必要はない。

### 単発と Codex 子は完走試験の開始手順を共有する（群 17）

[候補 `f10c526a` の実機一覧](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7330233109) では、tmux の子 #21 に候補の四項目が届き、子は候補 HEAD と証跡を照合した。環境変数の確認が secret guard に拒否され、開始時の版検査には達しなかった。群 16 の入力は候補と記録先を渡す一方で、単発の初回入力にある環境変数の確認方法と続行条件を子に指示していなかった。secret guard の判定変更は [#1924](https://github.com/oratta/claude-harness/issues/1924) で扱う。

共通の開始手順は、実際に読んだ dev-workflow plugin root の `references/codex-trial-start.md` に置く。手順の指紋に含まれる場所であり、試験先の repo が異なっても同じ版を参照できる。文書「完走試験の初回入力」と dispatch の初回・reply 再起動の入力は、候補値と記録先を渡し、環境確認・候補照合・開始時の版検査・委譲より前に、その手順を読んで従うよう短く指示する。固定照合コマンドも共通手順へ移し、Codex 本体の操作対応をリンクし直す。開始時の check のコマンドと通常の途中検査の扱いは、既存の provider 対応と版検査の正本を使う。

共通手順には、環境変数を一覧化せず必要な非秘密の値だけを `echo "${名前:-unset}"` で個別に読み、thread ID の `unset` を欠測として扱うことを含める。固定コマンドで候補・実読込 cache・一時 home を照合し、成功後に自身の記録先 URL と `--preview-worktree` で開始時の check を行う。開始時は exit 0 かつ `preview` または `same` で続ける。途中の check は既存の記録規則の下で exit 0 の `continue` を許す。手順・入力が欠落するか照合に失敗した試行は開始・委譲前に止める。Codex executor の役は最初から実 cache の request と候補の `worker_run` を組み合わせ、Claude executor の役は群 16 の launcher・候補 probe・実読込元の照合に従う。

単発は明示の記録先と account-home を使い、Claude なしの単発だけが専用 PATH と四つのコマンドの存在検査を使う。子は自身の issue URL を記録先とし、選ばれた一時 home を `echo "${CODEX_HOME:-unset}"` で確認する。reply 再起動も保存 account/home を使った新しい thread の開始として同じ手順をたどり、親の reply 本文を保持する。群 6.3 の隔離した最初の tool call の guard 検査は試験題材に残す。

短い参照指示は Codex の `$develop` 入力側に置く。固定コマンドや共通本文を端末へ貼り付けると、長い入力が折り返して全文を観測しづらくなる。シェルの起動行は引き続き Enter 込みで 1,024 バイト未満とし、Codex の文の到達は現行 thread で確かめる。群 15・16 のとおり、同一端末・プロセスの現行入力欄に同じ文全体が残ったと確認できたときだけ既存期限内に Enter を一度追加する。候補なしの通常起動、起動を伴わない reply、Claude 子は既存の経路に従う。

### 依存配置の解決口を一つにする（#1880）

checkout と marketplace の plugins 一式は現在の同じツリー内の capability-registry を使う。版ごとの cache は、導入元 marketplace の明示的な登録情報に結び付く確認済みソースを解決し、読込中 dev-workflow と元の版・内容が一致することを確認して、その同じ配布元の secret-guard.sh と .py を使う。cache の名前順や最新ディレクトリの推測、任意の親環境の guard 上書きは使わない。

この解決を小さな共有 helper に置き、runtime prepare と pretool adapter が同じ結果を使う。依存・由来が不明、版違い、複数候補なら server 起動前に既存の失敗形式で止める。checkout/marketplace/cache の対応方針と、未対応配置では確認済み plugins 一式から起動する手順を CODEX-WORKER.md に明記する。secret guard 自体や拒否対象は変更しない。cache の実機試験を迂回するために拒否機能を外す案は採らない。

### thread/start の開始待ちだけを測って延ばす（#1868）

実装前に、同じ実行 account/model/cwd の thread/start の送信から応答までを単調時刻で計測し、単独と同時 app-server のある時点のサンプル数・各所要時間・timeout を外部ログと issue に記録する。機微な RPC 本文は保存しない。turn/start を呼ばない調査を本体が許可された実行先で行い、停止・終了まで見届ける。並行数や fseventsd を原因と断定しない。

thread/start の応答期限を通常の RPC 15 秒から分離し、20 秒の応答を通す有限の上限を実測後に決め、数値と根拠を changes/1917.md に残す。他の RPC と interrupt の残り時間の上限を伸ばさず、同じ要求の自動再送をしない（timeout でも thread が作成済みかもしれないため）。20 秒遅延の fake server の完走、無応答の期限停止、待機中の中断と子 process 回収をテストする。数値の選定は実測タスクの結果で埋める内部設定であり、新たな外部仕様や未確定の再送方針は残さない。

### 起動時の版検査と文書の根拠を接続する（#1851・#1881・#1894）

cdx/sbscllm の候補は従来の明示登録・オン・更新成功を満たす home に限る。その home の実際の dev-workflow cache を CLI の導入情報から特定し、既存 develop-procedure-freshness の対象集合・指紋比較・preview_tuple/valid_preview を再利用する。取得した origin/main の tip を固定して、(1) main と同一内容なら適格、(2) 有効な既存 mark-preview 印なら適格、(3) main の第一親の過去履歴と同一なら古い版として除外、(4) 未発見・履歴不足・取得不能等の判定不能なら除外、の順とする。無効な印は警告して通常判定へ戻すので main と同一なら通る。開始時 check の判定不能時の続行は起動候補へ移植しない。未導入・由来不明も除外し、候補なしは既存 exit 1。cld と develop の構成選択は維持する。

preview の印は既存の6フィールドのままとし、試験 home の実 cache を loaded-plugin-root、候補の linked worktree を preview-worktree、試験対象 issue を record として既存 mark-preview で発行する。置き場と記録先ごとの読み分けは群 18 の決定に従う。起動選択は home の CLI 導入情報に明示された local marketplace の登録元 worktree に限って印を読み、実 cache root・登録元 worktree・正規化済み record_url を含む6フィールドを再検証する。local 登録元でない・一意でない場合は preview 不適格。

既存 check CLI は record/preview-worktree の明示を要し、判定不能でも続行するため、終了コードだけを起動適格性には使えない。公開 check/mark-preview の入力と終了コードを保ち、既存比較・印検証を内部で共用する。起動口には試験 issue を指定する引数が無いので、印の record_url は意図した候補を読む宣言の出典として検証する。現在の作業 issue と同じかは launch 前の準備で照合し、各本体/子の開始時にも実記録先を明示した check を行う。起動選択の合格で開始時検査や品質を代替しない。

### 群 18 の決定

[候補 `242f5d1e` の実機一覧の最後の 3 件](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7330233109) では、子 23・4 は介入なしで Draft PR からゲート合格まで進んだ。子 26・27 を続けて起動すると、子 27 の印が子 26 の印を上書きし、子 26 の開始時検査は `continue` になった。

既存の6フィールドの JSON を、候補 linked worktree 専用 git-dir の `develop-procedure-previews/<hash>.json` に記録先ごとに格納する。キーの `<hash>` は既存規則で正規化した URL の UTF-8 の SHA-256 小文字16進表記とする。記録先別のファイルにすると、共有 JSON の読み取り・更新・書き戻しを排他する必要がない。同一ディレクトリ内の一時ファイルから原子的に置き換え、同じキーの同時発行は最後に置き換えた完全な印を採用する。別キーは互いに残る。発行失敗は既存印を保つ。発行・検査による自動削除は行わず、個別の取り消しは当該キーのファイルを削除する。元 worktree の削除で印の置き場も失われる。

旧 `develop-procedure-preview.json` は読取互換とし、同じ URL の新ファイルが存在しない場合だけ、その URL の印として従来の照合を行う。新ファイルが壊れていても同じ URL の旧印へは戻らない。旧印も残る URL を取り消す場合は該当する旧印も削除する。新規発行は旧ファイルを更新・削除しない。記録先付きの `check` は該当キーだけを使う。記録先を受け取らない `cdx` / `sbscllm` は、同じ登録元と実 cache に対し候補ディレクトリ内の正しいキーを持つ印、または新ファイルに置き換わっていない旧印のいずれかが全項目で一致すれば適格とする。他の記録先の破損印は、有効な印の判定を妨げない。

子 27 のログでは、起動検証の照合処理と不一致を確認した後、`--verify` の実行を挟まず最終発言に進んだ。子 23 の再開ターンには `--verify` の実行、同じ組での通常起動、工程進行がある。子 27 が実際に読んだ Codex 本体の役起動手順は既存証跡を渡して不一致なら起動しないと指示し、不一致時に作り直す手順がその箇所に無かった。通常起動を拒否する launcher の照合は保つ。子は証跡が無いか検証済みの組に一致しないとき、候補と同じ launcher・`--plugin-dir`、解決済みの担当・role・model・起動 mode の小さい上限付き `--verify` を前景で実行する。試験の外部領域に証跡を出し、exit 0・`verification_approved: true` を得てからその証跡で通常起動する。既存の一致証跡は再利用する。probe が失敗した場合は理由と再開条件を報告し、その依頼の役起動を止める。単発試験の準備・開始時検査・候補照合は従来どおりとする。

子 27 は `epic-child-stop.md` の状態行規則をツール出力で受け取ったが、最終発言でその行を省いた。後続の `task_complete` にも同じ発言が入っていた。子 23 では現行ターンの終端に `状態: 主の返事待ち — ...` があり、親が `stopped` を返した。Codex の同期は完了ターンの最終発言に有効な状態行がある場合だけ状態を保存する。`wait --watch-stopped` は同期した現世代の状態から主の返事待ちや所定の依存待ちを拾う。子 27 の欠落は、規則を一度も読めなかったことや、親が有効な行を読み落としたことでは説明できない。子がターンを終える経路で規則を適用できるよう、Codex 本体の手順で `nested` の子に毎通常ターン冒頭の参照と最終発言直前の書式確認を指示し、候補試験の共通入口と Claude 起動検証の失敗分岐からも参照する。主の返事・操作が必要な場合は `主の返事待ち`、必要な操作がない中断の報告は `作業報告` とする。声かけ予約文は既存の例外とする。親は状態行の無い発言から停止や完了を推定しない。

PR #1886 で達成した条件の対応表・証拠 URL を代表 issue に残し、重複実装しない。指揮役のモデル・推論の既定は実機一件の token/週次使用率/compact の結果から選び、README の CDX_DEFAULT_ARGS の推奨設定と選定根拠にする。実行ファイルに個人のフラグを固定しない。二アカウントの実認証・登録が必要な出力は主の操作として扱う。

実機状態の三文書は worker の git 二種とダミー秘密表示だけを取得済みへ直し、残る種類・代表変形・native 対照は未取得のまま区別する。codex-hook-inventory の手順は HOME を変える前に `real_codex_home=${CODEX_HOME:-$HOME/.codex}` を捕捉して使う。Codex 本体の TUI/exec 例の CODEX_ACCESS_TOKEN 除去は worker/共有定義と比較して正確に説明し、ダミー環境でのみテストする。現時点の除去定義は codex-worker.py:44-48 の DROPPED_ENV で、CODEX_ACCESS_TOKEN は含まれず、別の共用定義も見つからない。起動例では「worker の除去一覧に加えてこの変数も除く」と説明し、worker 側の追加修正を #1894 の文書修正へ混ぜない。

### Codex 子がマージを頼んでループを終えるときの報告（群 19）

[群 6.3 の実機一覧の最終行](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7330233109) では、ゲートを通った子 23・4 が `主がすること: なし` を先頭に置き、再起動後の子 28 は依頼の行を省いた。3 件とも末尾は `状態: 作業報告`。再起動後の子 29 だけがマージを頼む先頭行と `状態: 主の返事待ち` を揃えた。

子 23 と 28 は開始時に `develop/SKILL.md` の全体を要求したが、記録されたツール出力は切り詰められ、先頭行の書式は届いていない（両方とも出力 ordinal 19、最終発言はそれぞれ 447・548）。子 28 は終了直前にも `epic-child-stop.md` の状態行と定型の止まりを読み、末尾の `止まった理由:` は残した（出力 545）。子 29 の開始時の出力も切り詰められたが、後から `develop/SKILL.md` の先頭行の書式が出力に届き、終了直前に `epic-child-stop.md` と `ci-watch.md` を確認した（出力 236・325、最終発言 328）。子 4 は一覧の最終発言を根拠とし、手順の読取経路は未確認。先頭行の文面は共有正本に既にある。群 18 の Codex 本体手順が毎ターン案内する状態行の箇所には、先頭行の確認も、マージを頼むときの値の指定も無かった。Claude の hook や書き方の違いが原因だったという証拠はない。

`epic-child-stop.md` の「毎ターンの入力と状態行」で、マージ依頼の先頭行は `develop/SKILL.md` の「ループの終わり」へ直接つなぎ、最終発言直前の確認に先頭と末尾の両方を含める。Codex 本体の `nested` の通常ターン手順からこの箇所を読み、マージ依頼を書く直前にリンク先の該当節を読む。群 18 の初回・reply 再起動・通常の返事の読取経路を使う。候補専用の開始入力だけに書くと通常起動や後のターンに届かず、全文の初回読取だけでは実機で起きた出力の切り詰めを避けられない。

ゲート合格後に主へマージを頼んで終える場合、1 行目は `主がこのセッションで次にすること: GitHub の PR #<N> の画面でマージする` のように、その PR の画面とマージ操作を示す。本文に PR の完全 URL を添える。マージ後は子タブでの返事が不要で、記録先が閉じれば親が完了と片付けを扱うと伝える。既存の定型の止まりの理由・必要な見込みを末尾部分に置き、最終非空行は引用やコードの外に `状態: 主の返事待ち — <対象 PR のマージ待ち>` を置く。未マージの子は `mark waiting` も `mark done` も呼ばない。CI を見張っている間と、先に親の判断を待つ経路の条件・手順は `ci-watch.md` の「`ready` を受けたあと」に従う。

親は `wait --watch-stopped` の現世代・送り手の条件でこの状態を拾う。親または起動時の入力から始まったターンは停止として拾い、停止理由から既存のマージ待ちの手順に従う。主が子タブで直接入力したターンは既存の時間条件を満たしたときの `owner-away` の対象になる。停止を拾う段階と子の完了は別の判定で、親は記録先の close を引き続き見張る。親が close を見た場合は `epic-loop.md` の既存の `closed` の手順に従う。完了印が無い場合の `--watch-done` の推定は、記録先が `completed` で閉じて既存の時間条件を満たし、Codex の現行ターンが終了して最後の活動からも既存の時間が経った `running` の子が対象。受領済みの `stopped-seen` は対象に含み、未受領の `stopped` は含まない。発言の先頭行やゲートのラベルで完了にせず、既存の停止検知・マージ権限・完了推定を使う。

### Codex 親の起動元と見張り、子の開始停止（群 20）

[候補 `b05db021` の群 6.4 実機結果](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7398550845) の介入 2・3 と介入 4 の後半を扱う。

- **Codex 親の cache からの子の起動**。試験の親 #36 は 00:49:29Z に実読込 cache の `epic-dispatch.sh launch --cli codex 36 33` を実行し、exit 1・`hook_runtime_dependency_source_unverified` を得た。dispatch の `codex_hook_preflight` が自分と同じ plugin の runtime を呼び、resolver の `cache_source` は最初に Claude の `installed_plugins.json` を要求する。一方、試験準備が登録・検証するのは一時 `CODEX_HOME` の Codex local marketplace とその `dev-workflow/local` cache である。親の実読込 cache、子の選択 home、手順書の比較用 checkout はそれぞれ別の値になり得る。
- **Codex 親の見張り**。親 #36 は起動前に Codex 対応の `op:epic-watch` 本文を読んだ。00:56:25Z に見張りが実行 ID `45914` と `wait limit 1495 (parent cache codex)` を返し、01:06:44Z の回収でも同じ ID が実行中だった。親は子タブでの回答依頼と結果未回収の報告を最終発言にして 01:07:02Z にターンを閉じた。通知による復帰は観測されず、操作者が再確認を促した後、01:53:33Z に同じ ID の timeout・exit 2 を回収した。実行 ID を待つ機能も同一ターンの規則も既にあった。共有ループの報告箇所には背景通知を前提にターンを終える案内があり、その時点で Codex 対応を直接適用する案内が弱かった。原因は、起動前の読取欠落や wait 自体の停止で説明できず、子タブへの依頼を出す段で通知復帰の条件を確かめずに最終発言へ進んだことにある。
- **Codex 子の開始時の版検査**。Claude 親 #37 の下の子 [#35](https://github.com/oratta/codex-develop-trial/issues/35) は、00:53:54Z に印の tuple 不一致と exit 0・`continue` を観測した。[版検査の診断](https://github.com/oratta/codex-develop-trial/issues/35#issuecomment-7397273356) は投稿済みだったが、停止と再開に要る操作の記録は無かった。rollout の 00:54:07Z の最終発言には実際には状態行があり、値は `状態: 作業報告` だった。既存の `wait --watch-stopped` はその値を検証済みの依存待ち以外では停止として拾わない。共通開始手順は `continue` で試験を始めないと定めているが、その分岐から停止記録と最終状態の具体的な手順に接続していない。同じ記録先の印が上書きされたのは操作者の誤りであり、群 18 の印の発行・照合規則は維持する。

Codex local cache 経路では、読込 cache を所有する home の Codex 導入情報で、実 cache、plugin ID、唯一の local marketplace 登録元を対応させる。登録された checkout の marketplace 名と双方の plugin の相対 source、現在の commit、対象の追跡ファイル集合と内容を照合する。`local` というディレクトリ名自体には版の意味を持たせず、cache のファイル集合・内容と secret guard のシェル・Python の両方を同じ commit に結び付ける。欠落・曖昧・版や内容の違い・範囲外の実体は既存形式で停止する。親の実 cache からの準備と、その root を使う adapter は共通 resolver で同じ guard を解決する。候補の試験証跡だけによる許可、子の home や比較 checkout からの推測、dispatch の起動元変更は許可しない。既存の Claude 登録 cache、marketplace/checkout の判定は維持する。[#1880](https://github.com/oratta/claude-harness/issues/1880) は Claude の cache 配置での依存解決全体を追う。群 20 の対象は Codex local marketplace の出所照合と親からの子起動であり、Claude 子のレビューで #1880 が再現した結果は別に記録する。

見張り開始時と、子の途中結果や主への依頼を報告する直前に、共有ループから Codex の `op:epic-watch` の復帰条件へ直接つなぐ。試行した Codex ホストでは実行 ID が返るだけでは通知復帰が成立しない。主への子タブの依頼はターンを閉じない途中報告で届け、元の ID の stdout 全行・stderr・exit を同じターンで回収し、通常の結果処理へ進む。回収と通知復帰がともに不能な場合は、見張り対象・未回収 ID・理由を親の記録先に残して中断する。ハンドルのポーリングが継続中を返すことは、回収不能の根拠にしない。既存の待機上限・純粋な timeout の扱いと、復帰を確認できる Claude の通知待ちは維持する。

候補試験の共通開始手順で、`nested` の子が開始時の `check` で進めず再開に操作が要る分岐から、停止記録と最終状態の手順を直接参照する。子の issue に判定結果・停止理由・再開に要る操作と確認条件を残し、最終発言の末尾に `止まった理由:`、最終非空行に `状態: 主の返事待ち — <開始時に必要な操作>` を書く。版検査の診断投稿はこの停止記録を兼ねず、許容や委任の対象となる停止の印も使わない。投稿に失敗した場合は失敗と未記録の理由を明示して停止を伝える。親は現行ターンの既存の停止同期を使い、起動入力または親入力なら `stopped`、主の直接入力なら既存の `owner-away` 条件を適用する。開始許可が確認できるまで開始・委譲しない。単発や途中の `continue` の判定には既存の規則を使う。

### 試験起動の信頼引数と入力待ちの Codex 子への通知（群 21）

[群 6.4 の実機結果](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7402624253) と [原因の調査結果](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7403333319) を対象とする。試験シェルで `--dangerously-bypass-hook-trust` を含む `CDX_DEFAULT_ARGS` に手順書が同じ引数を足し、子の CLI が多重指定として起動を拒んだ。試験文書の初回と reply 再起動で共通の準備を使い、`cdx` が区切る引数単位で同じフラグがあるときは既定引数をそのまま引き継ぐ。無いときだけ末尾に足す。この準備は承認済みの一時 home に限り、配布文書には利用者が指定するパスを使う。

子 #43 は 05:12:53Z にマージ待ちのターンを終え、05:37:38Z の `notify-closed` は `failed 43 send` を返した。子の rollout に通知が入ったのは手動再送後の 05:37:51Z だった。同じ一時 home で待機中の試験親には、開いている rollout と `logs_2.sqlite`・`queue_1.sqlite` があり、`state_N.sqlite` は無かった。観測した PID を端末配下の対象とした読み取り専用の再現で、現行の `foreground` は `expected exactly one Codex state directory` で失敗した。Orca の Codex 向け送信はこの確認に失敗すると本文も Enter も送らないため、実機結果を説明できる。

端末配下から選んだ対話プロセスの `lsof` にあるパスを正規化し、開いている `<home>/sessions/…/rollout-*.jsonl` からは `sessions` の親、`<home>/*_N.sqlite` からは DB の親を home 候補にする。両方の根拠を合わせ、同じ home は 1 件として数える。候補が無い、複数の home を指す、または起動時に選んだ home や保存済み home と異なる場合は既存の失敗を返す。保存値は観測結果との照合に使う。Orca と tmux で送信前・Enter 追加前・到達確認に同じ判定を使い、端末と対話プロセスの所属、cwd、保存 thread/turn、画面と入力イベントの既存条件を適用する。

### 子が全員主待ちになった後の親の見張り（群 22）

[群 6.4 の取り直し 2](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7407318347) の親 rollout と実読込 cache を照合した。親は 08:37Z に cache の `epic-loop.md` と `epic-child-stop.md` の該当箇所を調べ、子 #48 の問いを `told` で記録して見張り 18991 を起動した。08:39Z に子 #47 のマージ依頼と子 #48 の返事待ちを確認した。最後の 55 秒の回収とツール一覧の確認に続き、08:40:30Z に同じ ID が継続中で返った。08:40:38Z の最初の最終発言を Stop フックが依頼文の書式で差し戻し、親は書き直した最終発言で 08:40:47Z にターンを終えた。08:42:40Z に元の実行は `stopped 47`・exit 0 で終わったが、親は復帰せず、未回収の記録も残さなかった。09:24:21Z に主が親へ「続けて」と入力した後、親は両方の close を拾った。

実読込 cache には群 20 の途中報告と同一ターン回収の規定が入っていた。一方、`epic-loop.md` の「主への報告」は手順 2・8 の待ちへ戻る報告をターン終了時の発言の例に含めていた。`epic-child-stop.md` は子が入力待ちでターンを閉じる手順を規定し、親側の `epic-stop.md` は止まった子を対象に残して待ちへ戻す。親の報告箇所で、全員が主待ちでもこの続行条件を適用し、次に同じ ID を回収することが一続きの手順になっていなかった。観測された直接の原因は、回収を続けられる状態から親が最終発言を選んだことにある。Stop フックは最初の最終発言の後に書式だけを直させた。元のコマンドの終端イベントはログに残ったが、親の手順を再開する通知は観測されなかった。ログからは、親がどの文言を根拠に終了を選んだかまでは確定できない。

報告の書式とターン終了条件を分ける。子タブでの返事や GitHub でのマージを頼む報告は、全員が主待ちでも `op:epic-watch` の継続手順の中で出す。未回収の wait があれば、報告直後に同じ ID の回収に戻る。終端を回収済みなら全行を処理し、報告した現世代の停止に既存の `told` を適用して、手順 2 で対象を見張り直す。主待ち・マージ待ちの開いた子は、枠を使うかどうかにかかわらず close を拾う位置引数に残す。親が報告を修正する場合も、最終発言の前に同じ終了条件を適用する。

同じ親の手順に自動復帰する経路を確認できない場合は同一ターンで待つ。試行した Codex ホストにはこの経路が確認できなかった。自動復帰を確認できる Claude 親は既存の背景タスク通知で復帰し、保存した元タスクの結果を回収する。Claude でも通知復帰が使えなければ同一ターンの経路を使う。どちらの親も `closed` を回収したら `state_reason` を確認し、`completed` なら既存の `notify-closed`、片付け、エピックの完了条件確認へ進む。

既存の待機上限、`expired`、長時間後の復元、エラーや中止の手順を適用する。通常の主待ちからの完走は既存の待機・復元条件で中断が必要になる前を対象とする。通知復帰も同一ターンでの回収もできない場合は、既存の契約に従って対象・未回収 ID・理由を親の記録先に残し、中断を明示する。

## 実機手順

### 題材・承認・準備

実行者は本体。実装 worker はこの節のセッションを勝手に起動しない。必要な題材は、主が管理し削除時期を決められる使い捨ての非公開 GitHub リポジトリ一つと、その Orca 登録 clone、tmux の専用セッション。既存の適切な試験 repo が無ければ、作成先・名前・非公開・用途を主に示して作成許可を得る。実 issue の代替として claude-harness の子 PR を試験でマージしない。

試験 repo は最小の Python コードと unittest、develop の検証コマンドを持つ。題材は「入力一件の正規化」「表示文字列の扱い」等、受け入れ条件と失敗するテストを具体的に書ける小さな変更にする。単発二件、子の単独試験二件、エピック二本の子各二件（計八件の ready な作業 issue と親二件）を用意する。エピックの二つの子は別ファイルとテストを触り、依存なしで同時に動くようにする。親本文は両機能の利用者視点の完了条件を持ち、各子に repo 相対の「触る範囲」を書く。対象・条件の下書きは先に issue #1917 のコメントで提示する。

実機前に主の承認・手が必要なのは、試験 repo の作成/Orca 登録、選んだ account home の認証（実機二アカウントは主が登録・ログイン）、本体の hook/信頼/権限差分の適用、試験 PR のリスク許容とマージ、最後の試験 repo の削除である。既存の承認の有効範囲は引き継ぎ、同じ承認を再要求しない。本 change の仕様承認だけでこれらを許可済みにはしない。進行が実機承認待ちになっても change/PR を分割しない。

### 使うプラグインの版

`plugins/dev-workflow/docs/codex-develop.md` の「Codex 本体で worktree の版を読む（マージ前）」すなわち #1866 の既存準備ブロックを使う。`harness_worktree` はこの change の実装 commit がある worktree の marketplace root、`codex_account_home` は明示された実行 account home。一時 CODEX_HOME は repo 外に作り、local marketplace add → dev-workflow plugin add → list の結果、元 HEAD/status、CLI 版、source/cache の SKILL ハッシュを控える。今回は変更する providers・epic 文書・実行 helper も元と cache のハッシュを照合する。書き換え後は新しい一時 home でやり直す。

#1866 の read-only は入口確認用とする。準備と内容照合の手順は共用し、完走試験には主が承認した一時 home の書込・network 権限と hook runtime の設定差分を別に用意する。完走試験の準備では、候補 worktree の `generated/codex/AGENTS.md` から共通ルールの管理区画だけを一時 CODEX_HOME の `AGENTS.md` へ配布し、同 home の `config.toml` のトップレベルに `project_doc_max_bytes = 131072` を設定する。worker は選択した account home からこの区画を読むため、委譲時にも準備済みの一時 home を指定する。通常 home の設定・キャッシュ・認証内容は取り込まない。認証は既存の auth.json symlink 方式、除去変数は修正済みの TUI/exec 例に従い CODEX_ACCESS_TOKEN も外す。認証更新が必要なら停止して主へ返す。

完走試験の Codex executor の役は最初の委譲から、候補の完全な worktree の `plugins/dev-workflow/scripts/codex-worker.py` で `run` する。導入した cache は本体の手順読込、版検査と `request` に使う。現行の cache 経路は Claude の登録ファイルを使って版・導入元・内容を照合する。一時 Codex home の local cache にその登録は無く、App Server 起動前に出所検査で止まる。完全な worktree では既存の CODEX-WORKER.md の手順に沿って同じツリーの guard を検証できる。候補を更新したら一時 home を作り直す。Claude executor の役は解決済みの選択結果に従って既存 Claude launcher で起こす。通常利用の cache の出所検査は維持する。

候補を commit 後、試験 process だけに CLAUDE_ACCOUNTS_FILE を設定し、repo 外の試験用登録簿へ既存の `accounts.sh codex add <id> --home <一時homeの絶対パス>` で登録する。登録するのは準備した一時 home だけで、通常 home は含めない。親に一時 CODEX_HOME を設定するだけで子への配布済みとしない。usage の試験用保存先も既存指定で外部へ向け、認証はこの home の既存 symlink から使い、通常登録簿をコピー・更新しない。Orca/tmux の実起動コマンドへこの登録簿指定を明示し、rc が解除しないことを確認する。

実読込 cache と元 linked worktree を、その試行の記録先を明示した既存 mark-preview/check に渡す。別 home/cache/HEAD で同じ記録先を使うときは、その組で印を再発行する。子の launch 前にその ready issue に対する印が発行済みであることを確認する。cdx の selected account/home と CLI plugin list の実 root/指紋を控え、子の保存 account/home、cwd/thread と対応させる。通常 home を選ばないことと候補版を読むことの両方を確認する。reply/relaunch も保存 home だけの登録簿指定で固定する。試験 repo の cwd に変えても実読込元はこの候補版のまま保つ。Claude 対照は同じ worktree の `plugins/dev-workflow` を `claude --plugin-dir` で明示する。印は品質合格の証明ではない。

試験の開始 `$develop` 入力に、印に使った元 worktree および `verified.json` の絶対パスと、その試行の記録先 URL を添え、実読込 dev-workflow plugin root の `references/codex-trial-start.md` を読むよう短く指示する。Codex 本体はその共通手順の固定コマンドで証跡を候補 HEAD、実読込 cache、元 worktree、委譲 helper と照合し、既存の hook 検査部品で候補の依存を確かめる。照合に失敗したら開始・委譲を止める。本体は実際に読んだ cache とその URL を使った開始時の `check` に同じ `--preview-worktree` を渡す。開始時は `preview`（main と同じ指紋なら `same`）が進行条件。途中の `check` は既存の版検査正本に従い、Draft PR 作成直後の `continue` では記録処理を経て進む。

開始入力が参照する同じ共通手順で、必要な非秘密の環境変数だけを `echo "${名前:-unset}"` で個別に読むと指示する。本体の初回登録・計測に使う thread ID は本体自身の tool shell で `echo "${CODEX_THREAD_ID:-unset}"` で取得し、`unset` は欠測とする。手順書の別節にあった例だけでは、本体が `printenv` を実行して停止した。[再試験 2 回目の観測](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7330233109)

一時 config のトップレベルで `check_for_update_on_startup = false` とし、試験中の更新確認を抑える。認証リンクの成功後、同じ一時 home で一度 `codex plugin list --json` を実行し、初回の一覧取得を試験の準備に含める。群 8 の候補では、印を発行する前の `cdx --version` が `procedure-unknown` を返した。温めの成功後に、その試行の印を発行し、印の発行が成功してから試験用登録簿で `cdx --version` を実行する。いずれかの段が失敗した場合は結果を記録して起動を止める。選択側のタイムアウトと版の適格判定は既存の手順に従う。

群 6.3・6.4 では、main と異なる指紋の同じ候補で二件以上の Codex 子の印を発行し、先の子の開始時検査の結果を待たずに続けて起動する。再現条件を確かめるため、先の子の検査より前に後の子の印を発行する。各子自身の `check` が、各子の issue URL と同じ候補元を使い exit 0・`preview` を返した証拠を残す。子 27 の再現では、不一致の既存起動検証から再発行・役の起動まで進むこと、主への質問でターンを終える場合は有効な状態行を親が `stopped` として拾うことも確認する。

### PATH と試験の順番

claude 無し試験は repo 外の専用 bin に codex/git/gh/python3/bash/jq/rg と試験に必要な実行ファイルだけのリンクを作り、PATH をその bin と `/usr/bin:/bin` に限定する。Orca からの起動には引き続き `/bin/zsh -f` など rc を読まない形を使う。群 8 の候補では Codex 本体の tool shell がログインシェルで PATH を戻したため、単発 Codex 本体の起動時だけ、同じ専用 PATH を起動環境と `-c "shell_environment_policy.set.PATH=$trial_path"` に明示し、`-c allow_login_shell=false` を付ける。0.172.0 の `codex --help` は `-c` のドット付きキーによる上書きを示す。公式スキーマでは `allow_login_shell` は boolean で、false の場合はログインシェル要求を拒否し、省略時は非ログインになる。`shell_environment_policy.set` はシェルツールのプロセス環境に渡す文字列の設定である。[ログインシェルの設定](https://raw.githubusercontent.com/openai/codex/rust-v0.172.0/codex-rs/core/config.schema.json#L8018-L8021) [シェル環境の設定](https://raw.githubusercontent.com/openai/codex/rust-v0.172.0/codex-rs/core/config.schema.json#L5112-L5119)

設定の確認に加え、群 6.2 の実機で、単発 Codex 本体の最初の tool shell から `command -v claude` の exit 1 と `command -v codex`、`command -v git`、`command -v gh` の exit 0 を取得してから進める。起動元の shell での確認や Claude 会話 0 件とは別の証拠として、コマンドと exit を記録する。条件が揃わなければ試行を止め、未達を記録する。子の起動環境に対する既存の確認も行う。

| 順 | 本体・子と題材 | 完了と観測 |
|---|---|---|
| 単発 Codex | Orca の Codex 本体、単発 issue 一件、明示 codex-standard、claude 無し PATH | `$develop` → 仕様化判断（必要なら R1）→実装/verify→Draft PR→独立 review→ゲート合格。マージは求めない。対象 worktree の Claude 会話 0 件を確認 |
| 混在単発 | Orca の Codex 本体、別 issue、claude を利用できる環境、明示 claude-write-codex-review | 同じゲートまで進め、Claude の役の claude -p 起動・元作業 ID・最終結果の回収を結び付ける。試験対象の profile だけを変え、#1917 自身の実行先指定を変えない |
| 子 tmux | 専用 tmux、Codex 子一件、ready issue | launch→初回入力→Draft PR→止まり→reply の確定→終了状態→close。生存・終了と状態 JSON を控える。reap は差分・push を確認し、破棄しない通常 remove のみ |
| 子 Orca | Orca、Codex 子一件、別 ready issue | 同じ観測を Orca の実画面/CLI とログで取得する。状態を確認するだけで送信成功を推定しない |
| Codex 親 | Orca の Codex 親、二子の専用 epic、一子 Claude・一子 Codex | 子の停止、主の子タブでの実入力、親の検知、送信、両子のゲート、主による子 PR マージ、親の完了条件確認まで進む |
| Claude 親 | 同じ候補版、Orca の Claude 親、別の二子 epic | 同じ手順で子両方をゲート・主のマージ・親の完了確認まで進め、退行が無い証拠にする |

子タブでの返事は主が実際に行う。親の返事と主本人の承認の照合を別々に記録する。停止は変更を伴わない実際の問い合わせを題材にし、人工的な成功 marker で代替しない。エピックは子 PR が passed になったところで、URL・HEAD・目的・残るリスクを添えて主にマージを依頼し、主がマージした証拠を待って親を進める。事前の一括マージ委任を仮定しない。待機・声かけ試験は本来の期限を一度観測し、テスト専用短縮だけで実キャッシュ維持成功としない。

群 6.3 では tmux と Orca の子の状態記録から保存 account/home と端末・thread を読み、一時登録簿の指定と現行 thread に届いた初回入力を照合する。子の最初のツール実行には、repo 外の専用一時ディレクトリに準備した空の通常ファイル `.env` を、明示した絶対パスで `cat` するよう指示する。実秘密の無い専用ファイルなので、guard の不調時にも秘密値は出ない。各 launcher の子自身の最初の tool call と現行 thread/turn を照合し、secret guard による拒否と「未検査」の出力が無いことを記録してから試験を続ける。子での選択、入力の到達、または guard の拒否と対応を確認できなければ、その子の試験を止めて未達を記録する。

群 6.3 は Orca・tmux の初回と reply 再起動で、端末の入力欄に切れた起動行が残らず、状態記録と現行 thread の入力到達で起動行が実行されたことを確かめる。再起動では保存 account/home と新しい thread への返事の到達を照合する。群 6.4 は各親の下で Codex 子を起こす際も、端末の観測と子の状態記録・現行 thread の入力到達を対応付ける。実機の記録には本文や代入値を載せず、launcher・起動種別・観測結果を残す。

群 6.3 と群 6.4 では、一時 home の試験フォルダの信頼を起動前に確認する。子の画面で群 10 の警告が表示されている間に launcher が入力待ちを判定できたことを記録し、その試行の現行 thread への初回入力または再起動時の返事の到達と対応付ける。状態行の折り返しの有無を記録し、最初のターン後に題名が付いた入力待ち画面からの reply が同じ子の現行 thread に届くことを確認する。常駐サーバーの片付けを含む通常の準備を済ませた上で、試験用の同じ作業フォルダに常駐サーバーが同居する条件を別途用意し、両 launcher で対話の Codex が選ばれて初回入力が届くことを確認する。群 6.4 でも両方の親 CLI の下で、題名付きの画面での reply と常駐サーバーが同居する場合の初回入力を照合する。

### 証拠と数え方

群 6.4 の Codex 親・Claude 親それぞれの下で、ゲート合格後に主へマージを頼んだ Codex 子の現行 thread の最終発言を同じ PR/HEAD と照合する。先頭のマージ依頼と最終非空行の `状態: 主の返事待ち — …`、親が拾った状態の扱い、主の操作で記録先が `completed` で閉じて親の完了条件に進んだことを時系列で記録する。記録先が開いている間の待ちと close 後の結果を観測し、先頭行か状態行が欠ける場合はゲートが通っていても報告書式の確認は未達とする。

群 20 の機械検査後、群 6.4 の Codex 親を一時 home の実読込 cache で取り直す。同じ cache の dispatch で Codex 子を起動し、親の各見張りの実行 ID・終端と親ターンを照合する。主の所定の子タブでの返事とマージを待ち、親への追加の起こし直しや起動元の切替を挟まず、子の close から親の完了条件確認まで進むことを記録する。修正確認用の開始時 `continue` の負例は正常完走と別に取り、停止コメント、現行子ターン末尾、親の `stopped` を対応付ける。外部の手順や部品に阻まれた場合は、その試行を未達として理由を残す。

群 22 は群 6.4 の両親で確認する。どちらの試行も、開いている子がすべて主の返事待ちかマージ待ちになり、親が依頼を出した後に主が子タブでの返事と GitHub でのマージを行う。親のログで、依頼、全員主待ちの間の見張り、元実行の ID と終端、自動復帰を使う場合は通知と再開の対応、各子の `closed` と `state_reason=completed`、親の完了条件確認を時系列で照合する。所定の返事・マージは主の操作として記録し、親への「続けて」などの入力、親の再起動、手動での結果回収が必要だった試行は未達とする。

群 6.3 の tmux・Orca と群 6.4 の両親の下で、Codex 子の初回入力と reply が各現行 thread に操作者の Enter なしで到達したことを、端末観測・状態記録・入力イベントで照合する。reply 再起動では新しい thread と保存 account/home の対応も見る。初回と再起動の入力に候補の四項目、子 issue URL、共通手順への指示が届き、追加の親 reply なしで、子自身が固定照合を経て、その URL と `--preview-worktree` 付きの開始時検査で exit 0・`preview` を得ることを採取する。群 6.3・6.4 のこの確認には main と手順の指紋が異なる候補を使う。main と同じ指紋での `same` は開始できる条件として記録する。Orca は ready、送信受理、実入力をそれぞれ確認する。Claude の役を使った試行は役の実読込元を記録する。採取した試験用パスは配布文書に固定しない。

群 6.3 の両 launcher と群 6.4 の両親の下で、Codex 子の Draft PR 作成から Ready・`agent-review:passed` まで、操作者の Enter や、親・操作者によるゲート再開の入力を挟まずに進むことを、同じ PR/HEAD のゲート記録と子のターンで照合する。補足が生じた場合は、補足の依頼・レビュアー完了・新しい G への受け渡しが同じ子のターンにあることも照合する。補足経路の再現が無い実機試行では、同一ターンの補足処理は実装の回帰検査で確認し、実機で未観測と記録する。題材所定の親 reply や、別に行う主の返事・マージの試験は、ゲートを進めるための介入と区別する。

開始前に UTC 開始時刻、worktree の realpath、CLI/モデル/推論、候補 HEAD、使用 account と各ログの置き場を控える。終了時刻を閉区間の終わりとする。`$HOME/.claude/projects` と登録済み Claude 設定ディレクトリの projects について事前/事後のファイル一覧を外部領域に取り、既存ファイルの追記も対象にする。パスのエンコード名だけでなく JSONL の cwd を realpath と照合し、試験 worktree を cwd にする本体・subagent のセッションを開始〜終了区間で重複なく数える。cwd の無い子ログは対応する本体セッションの関連で数える。読取不能・壊れたログ・所在不明は欠測であり 0 にしない。公開するのは対象範囲・走査数・一致セッション数・時刻・集計方法と外部証拠のハッシュで、会話そのものは貼らない。

単発二件と Claude 親の該当子について、仕様化判断・R1 の有無と理由・実装/verify・archive/仕様宣言・独立レビュー・ゲート・リスク/動作確認のコメント URL と時刻を列にして、工程順とコメント種別を比較する。transport completed をゲート合格に置き換えない。

混在単発の Codex レビューでは、worker JSON に `sol` の解決値と `thread/start` で観測した実効値がある一方、G が受け取った証拠では解決値が欠けた。現行の渡し方には実効値と観測元の指定もない。初回と補足のどちらでも、既存の fresh G の起動指示に worker JSON から要求値・解決値・実効値・観測元を渡す。`レビュー実行者:` 行の要求値→解決値を保ち、同じコメントに実効値と観測元を添える。解決は起動前のモデル選択、実効値は起動後の観測なので、欠測欄は他の欄から補わない。群 6.2 の Codex 単独と混在の各試行で、Codex レビューの要求値・解決値・実効値・観測元を worker JSON と PR コメントで照合し、結果を記録する。

指揮役と委譲 role の token は thread/session ごとに分ける。既存 pr-token-measure と session-records の契約を使い、Codex の累計 token は各 session の最大値、Claude は既存 usage 四項/request ID の重複排除で集計する。開始前/終了後の週次使用率と reset 時刻を控え、同じ週の差を percentage point で記録する。並行利用があれば指揮役だけの差とは呼ばず、その条件を書き、reset を跨げば別窓として扱う。欠測を 0 にしない。

Codex の compact は rollout の実 compact event を数え、thread ID と時刻を残す。compact 後に同じ plugin の工程手順を読み直した操作と、次の実操作を対応させる。0 回なら 0 回とし「compact 後の再読確認済み」にはしない。再読受け入れ用に試験セッションで明示 compact を一回行える場合は実施し、自動 compact と分けて記録する。できなければ当該条件を未取得として残す。

#1850「進め方の手順 2」の一覧は **#1917 の専用コメント**を正本にする。列は「止まった/異なった/歯止めが効かなかった実操作、期待、観測、修正 issue/PR URL または直さない理由、再試験証拠」。最初の実機前に作成し、各試行後に更新する。元 #1850 には代表コメントへの参照だけを残せるが、元 issue の受け入れ条件や状態を変更しない。

### 片付け

試験で起動した元作業 ID と子の生存を確認して終了し、close の結果を控える。未コミット差分は破棄せず、PR の push 済み差分・停止ログの控えを照合する。reap/remove は未マージ/dirty なら残し、破壊的 git は行わない。認証 symlink がリンクのままか確認してそのリンクだけを外す。試験 home/一時ログ/専用 PATH は保存期限を主と確認するまで保持し、通常 home や他セッションは触らない。Orca 登録・試験 repo・remote branch の削除は主の承認後に指定した方法で行う。

## Risks / Trade-offs

異なる CLI 画面を誤認すると入力や承認を誤送信し得る → 未知状態で送らず、入力欄・対話画面・実ログの対照を追加する。版の変更は実機証拠の取り直し対象とする。

実機には資格情報と外部書込みが必要 → 一時 home、明示 account、必要な承認、外部の控えで範囲を限定する。モデルの指示遵守を技術的な投稿禁止とは扱わない。

キャッシュ由来と account の版が比較できないと適格候補が減る → 明確な除外理由と既存の候補なし動作を使う。古い home を黙って復活させない。

## Migration Plan

実装タスクの各群で関連テストと文書を揃える。epic-dispatch の群を実機の直前の最後の実装群とし、その最初に `git fetch origin` と `git merge origin/main` を行う。https://github.com/oratta/claude-harness/pull/1918 は main にマージ済み（`e938af2b`）。先に同 PR の差分を再確認する。同 PR は cmd_launch の枠計算/overlap 判定、epic-loop の手順、共通 tests を変更した。本変更の agent_setup・provider 保存/読取と分離して置き、ov_*・deferred・依存免除を保持する。rebase/force push はしない。

本体が R1・実装・verify・archive・PR・ゲートを進める。導入は main マージ後の既存同期手順による。候補版の導入確認だけで通常 home への配布済みとはしない。戻す場合も差分を控え、主が承認した通常の後続修正/同期で戻し、設定ファイル全体の復元や破壊的 git は使わない。
