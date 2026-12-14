# Codex 本体の操作対応

[操作台帳](../develop-operations.md) と共有工程を使う。ここは具体的方法だけを定める。Codex 本体と役の executor を混同しない。

## nested の子の通常ターン

`epic-dispatch.sh route` が `nested` の Codex 子は、初回・再起動・通常の返事を含む毎通常ターンの冒頭で
[子の状態行の正本](../../skills/develop/references/epic-child-stop.md#毎ターンの入力と状態行)を読む。
最終発言直前に同じ書式を確認し、主の答え・承認・操作が必要なら `状態: 主の返事待ち — …`、
主の操作が不要な中断なら `状態: 作業報告 — …` を引用・コード外の最終非空行に置く。
ゲートに合格したら、マージ待ちに進む前に [ci-watch.md](../ci-watch.md) の 2〜4 で見張りを始め（待ち方は[下の節](#ci-watch-wait)）、`ready` を受けてから同じ正本のマージ待ちの案内に進む。CI の workflow が無いリポジトリでも見張りを飛ばさない。主へマージを頼むときは、最終発言を書く直前にマージ待ちの案内をたどり、先頭と末尾を確認する。本文に対象 PR の完全 URL を添える。
候補試験の初回・reply 再起動で開始時の版検査が止まり、再開に操作が必要なら、[開始時の版検査で停止する手順](../codex-trial-start.md#開始時の版検査で停止する)で子 issue への記録と現行ターンの最終発言を行う。
声かけ予約文は正本の例外に従う。前景で回収すべき役が作業中なら、[同じターンで待つ](#op-role-wait)。

<a id="ci-watch-wait"></a>
## CI の見張りの待ち方

Codex 本体は [ci-watch.md](../ci-watch.md) の見張りで `ci-watch.sh wait`（`--until-merged` を含む）を背景タスクに任せず、[op:epic-watch](#op-epic-watch) と同じく実行 handle で回収する。シェル実行が継続を返したら実行 handle を保存し、同じターンのうちに同じ handle の出力回収（例えば `exec_command` の session ID を `write_stdin` に渡す）で、stdout の決着の 1 行・stderr・終了コードまで追ってから ci-watch.md の 4 の判定に進む。回収の途中経過を会話に出さない。同じ PR に 2 つ目の `wait` を起動しない。同じターンで回収できないときは、PR の URL・未回収の handle・回収できない理由を記録先に残し、`CI 見張り終了:` を投稿せずに工程中断とする（再開は ci-watch.md の切れた見張りの再開の節から入る）。マージ待ちには進まない。

<a id="op-role-start"></a>
## op:role-start

各 phase の直前に同じ plugin の `scripts/codex-develop.py request` を使う。全 request に `--coordinator cli` を付ける。入力は固定 HEAD、記録先、準備済み cwd、実行モード、担当/phase、完了条件だけに限定し、秘密や会話履歴全体を渡さない。

1. 工程限定の指示を UTF-8 ファイルへ、repo 外の private directory（`mktemp -d`、権限700）に書く。
2. 次の request を作り、executor で一度だけ分岐する。

   ```sh
   python3 <plugin>/scripts/codex-develop.py request --phase PHASE \
     --input <外部UTF-8指示ファイル> --cwd <準備済みworktree絶対パス> \
     --profile NAME --account-home current=<既存account-home絶対パス> \
     --coordinator cli --out <外部private依頼ファイル>
   python3 <plugin>/scripts/codex-worker.py run --request <外部private依頼ファイル>
   ```

   worktree 版の完走試験では `executor=codex` の役だけ、作業役・レビュー役とも最初の委譲から
   実際に読んだ cache の `request` が出力した private 依頼を、候補の `worker_run` に渡す。
   初回入力の [候補照合](../codex-trial-start.md#候補の固定照合) と開始時の版検査が成功してから使う。
   `request_file` はその private 依頼ファイルの絶対パス。照合や依存検査が失敗したら起動元を切り替えず停止する。

   ```sh
   python3 -B "$worker_run" run --request "$request_file"
   ```

   profile 一般形は `--profile NAME [--profile-file PATH]`、旧形式は `--account NAME --model MODEL`、自動選択は両方省略。profile と旧形式を併用しない。account 対応は `--account-home NAME=PATH` の繰り返しか `--account-home-file PATH` の一方だけを渡す。値は既存絶対ディレクトリ。無指定の自動選択だけは既存 CODEX_HOME（未設定なら ~/.codex）の current 解決を使う。未登録 account を別 account に倒さない。開始時の明示指定は終わりまで維持し、変更は承認と `profile 変更:` の記録後だけ行う。

   格入力は該当する `--pre-class sacred|merge|contract|billing`（反復可）、`--design-judgment`、`--failure first|executor|judgment`、`--unmanned`。旧形式は受けて無視する。`pre-classification.md` の分類を保ち、聖域だけで読取判断役を上げない。profile 指定が無いときの margin・Codex オフ・残量による選択と登録境界は request が既存の選択表で処理する。本体は選択・上限を再計算しない。CLI が不在の場合の単独構成への自動選択は `--coordinator cli` が検査する。明示指定の上書きは禁止。負・欠測・未登録・オフで実行不能なら blocked・exit 2 で起動前に止まる。

   executor=codex なら該当する上の `run` を前景で完了まで回す。executor=claude（status=agent-required）なら、[claude-role-launch](../claude-role-launch.md) の検証済み launcher を使う。

   ```sh
   python3 <plugin>/scripts/claude-role-launch.py \
     --assignment W --role implement --model <requestが返したmodel> \
     --cwd <準備済みworktree絶対パス> --instructions <外部指示ファイル> \
     --max-turns <正整数> --record <記録先番号> \
     --session-records <外部JSONL> --plugin-dir <同じplugin絶対パス> \
     --verification <同じ候補のprobe証拠>
   ```

   完走試験では `claude_plugin="$preview_worktree/plugins/dev-workflow"` とし、起動スクリプトを
   `"$claude_plugin/scripts/claude-role-launch.py"`、`--plugin-dir` を `"$claude_plugin"` に置き換える。
   同じ候補・担当・role・model・mode に一致する証跡は `--verification` で再利用する。
   証跡の欠落、または launcher が `verification required` として返した不一致・読取不能は、
   [起動検証の正本](../claude-role-launch.md#起動検証)に従い、同じ解決済みの組で作り直す。
   同じ候補の launcher と `--plugin-dir` を使い、外部の `--verification` へ小さい turn 上限付きの
   `--verify` を前景で実行する。exit 0 と `verification_approved: true` を確認してから、
   その証跡で同じ組を通常起動する。probe 失敗時はその役を起動せず、原因と再開条件を返す。
   `nested` の子がそこでターンを終える場合は
   [状態行の正本](../../skills/develop/references/epic-child-stop.md#毎ターンの入力と状態行)に従う。
   役への指示でその root の正本を明示し、役が返す実読込元を実行記録と照合する。別の版を読んだ場合と
   実読込元が欠測の場合は候補版だけの完走を未達とする。候補指定のない通常起動では上の共通手順を使う。

   assignment は W/G/reviewer/R1/decider、role は request の返した profile role を使う。W の phase は spec/implement/finish、G は gate（role=implement）、R1 は spec-review、独立 reviewer は review（role=impl-review）、判断役は decider。探索/要約は PHASES の既存契約に従う。事前分類で role=decider が返った R1/reviewer は assignment=decider にする。役本文・ツール集合・孫禁止・turn上限・実効modelの verification は launcher 正本に従い、失敗したら起動しない。effort を独自の Claude 起動 option に変換しない。
3. stdout 1行 JSON を回収する。Codex の `text/status/usage/execution/thread_id/turn_id/error_kind/started_at/ended_at` と成功exit 0/失敗exit 2 を読む。Claude launcher の `session_id/transcript_path/requested_model/applied_models/cli_exit_code/termination_reason/role_return/cleanup/phase_declaration` は別々に確認する（exit 0=輸送正常、1=起動不可、2=中断）。輸送の完了は品質合格ではない。

executor/account/effort/head/selection、requested_model/model/tier_reason、requested_tier/tier/executed_tier/tier_cap、budget_modes を dispatch に記録する。`execution.model_resolution.requested` と `.resolved`、観測できた `execution.effective.model` と観測元を区別する。未観測は null/missing のまま。利用上限以外の実行不能を別 provider/account で代行せず、同じ thread を別 account で続けない。`error_kind` が `quota_headroom_insufficient`・`quota_exhausted`・`quota_exhausted_during_run` なら、待たずに `--stopped codex:<account> --stop-reason <error_kind>` で `request` を呼び直し、返った回し先で同じ工程を新しく起こす（手順は `develop-providers/claude.md` の利用上限で止まった役の段落）。request は保存後に replay せず、結果なしの中断は記録先と差分から同じ工程を fresh でやり直す。job 照会や永続 transport state を追加しない。

[例外契約](../codex-develop-exceptions.md) は visual-check/carryover-judge/no-point-check/一時書き込みレビューの分類前に読む。PR reviewer は砂場なしで関連テストを自己再実行し、対象編集/commit/push/GitHub投稿は禁止。本体とGは exit 0、completed、error_kind=null、review_integrity.valid=true を確認し、最終 verdict を独立に扱う。無効・比較欠落なら更新版workerで取り直し、自己再実行不能は未完了。Gは needs-reviewer を返し、本体が独立役を起こす。Gの全起動指示に `レビュー経路: adapter` を残す。

<a id="op-role-resume"></a>
## op:role-resume

同じ phase・今回の格入力（失敗の段の --failure を含む）・同じ実行先指定で request を再実行する。結果の tier/model だけを既存 thread の起動記録と比較し、executor/account/構成を選び直さない。tier 低下なし・同一modelの Claude W だけ、上の launcher 引数に `--resume <同じsession_id> --transcript <同じtranscript_path>` を付け再開する。再開前の計測は [op:context-refresh](#op-context-refresh) に従い、launcher の context 検査と終了理由を照合する。tier低下・model相違・担当境界・独立レビュー・G・Codex委譲は fresh。工程完了/停止確認後に前任returnと成果物を渡す。Gは各段fresh。証跡の欠落・不一致は [役起動の検証手順](#op-role-start) に従う。probe は新規 session で実行する。verification/計測失敗を上限解除で回避しない。

<a id="op-owner-ask"></a>
## op:owner-ask

interactive はこのセッションの質問手段を使って実際の返事を待つ。channel は依頼元の返信手段で送りターンを終える。unmanned は所定連絡先、不明なら記録先に質問とneeds-approvalを残して止まる。委譲役は return で本体へ返し、承認を代行しない。Claude の質問ツールや hook を実行済みと仮定しない。[channel](../../skills/develop/references/channel.md) の宛先/引継ぎ条件を使う。

<a id="op-workspace-prepare"></a>
## op:workspace-prepare

本体が repo の規則で専用 worktree を用意する。既存の専用 cwd を優先し、必要なら `git worktree add <絶対パス> <branch>` を使う。W は準備済み cwd を受け取る。自動セットアップは [Codex hook inventory](../../docs/codex-hook-inventory.md) と [CODEX-WORKER](../../scripts/CODEX-WORKER.md) の導入/検証契約で実施を確認する。Claude の isolation/WorktreeCreate/SessionStart を実行したことにしない。[共通ルール配布](../../../../docs/codex-shared-instructions.md) に従い実読込を確認し、通常home/生成AGENTSを変更しない。

<a id="op-role-stop"></a>
## op:role-stop

実際に起動した前景コマンドの session/process ID へ中断を送り、終了と所有する process group の cleanup を確認する。Claude launcher の signal/cleanup 契約を使う。停止通知と元作業を区別し、停止未確認の前任と後任を同じ cwd で動かさない。他プロジェクトのプロセスを止めない。

<a id="op-role-wait"></a>
## op:role-wait

起動した前景コマンドの session ID、またはホストで利用できる名前付き役の元の役 ID を dispatch と対応付けて保持する。同じターンで、その ID に対象を絞ってホストの待機・回収手段を使う。前景コマンドでは同じ session ID をポーリングして JSON と終了コードを回収し、名前付き役ではその役の終端と正式な return を回収する。

別の役の終端、途中報告、個々の待機のタイムアウトを受けても、対象役の正式な return が未回収なら [subagent-waiting](../subagent-waiting.md#総待ちの上限と超過時の分岐) の総待ち上限まで同じターンで待機を続ける。終端通知や輸送完了を受けたら、同じ元 ID の正式な return と証拠を照合して品質を判定する。

総待ち上限に達した場合やホストで必要な結果を回収できない場合は、[op:role-stop](#op-role-stop) の契約に従って元作業の停止を扱い、未回収の役 ID と理由、停止を確認できたかを記録して `工程中断:` で返す。前景コマンドも名前付き役も、実際に使えるホストの手段で扱う。

エピックの子の Codex 本体も、同じ PR と固定 HEAD の正式な Gate Result を受けてから Status を処理する。補足の場合も子の本体が [gate-result.md](../../skills/develop/references/gate-result.md#needs-reviewer) の ①〜③ で選択・記録し、新しい独立レビュアーに残差だけを渡す。本体が同じターンで結果を回収して検査し、④ で前の Gate Result と補足結果・実行証拠を fresh G に渡す。G とレビュアーには待機や中継を任せず、親エピックの返事を要求しない。未回収のまま fresh G を起こさない。残差が残った正式な `review-incomplete` は [gate-result.md の終端手順](../../skills/develop/references/gate-result.md#review-incomplete) に従う。

<a id="op-usage-record"></a>
## op:usage-record

[claude-role-launch](../claude-role-launch.md) の Codex coordinator 登録例で実thread/log/homeを外部session-recordsへ登録し、`scripts/pr-token-measure.sh --repo <owner/repo> <番号> --session-records <外部JSONL>` と `scripts/pr-token-budget.sh` で測る。Claude役はlauncherが起動前に同じJSONLへ登録する。実際の cwd/git common dir に帰属させる。usage四項/request ID とCodex累計最大を使い、重複登録を二重計上しない。未登録/欠測を0にしない。消費の印は pr-token-budget.md を読む。

<a id="op-plugin-root"></a>
## op:plugin-root

明示 `$develop` で実際に読んだ SKILL.md の実体から `../..` を解決して plugin root を得る。同じrootの操作台帳・本対応・共通入口を読む。issueify は同じrootの skills/issueify/SKILL.md を直接読み、別pluginへ探索しない。候補導入/一時cacheの内容照合は [Codex worktree](../../docs/codex-develop.md#codex-worktree) に従う。版検査は [procedure-freshness](../../skills/develop/references/procedure-freshness.md) の記録先確定直後・編集前、WのDraft PR作成直後、候補commit後の mark-preview/check を維持する。cwdや開発cloneを読込元と偽らない。

候補を指定した完走試験の初回・reply 再起動では、実読込 plugin root の
[共通開始手順](../codex-trial-start.md) に従って環境確認、固定照合、開始時の版検査を済ませる。

<a id="op-context-refresh"></a>
## op:context-refresh

起動前・再開前の累計量は [op:usage-record](#op-usage-record) に従う。同じ Claude W の再開では、[op:role-resume](#op-role-resume) の同じ session_id / transcript_path を launcher に渡す。launcher が内部で `<plugin>/scripts/subagent-context.sh --file <同じ transcript_path>` を実行するため、役名指定の計測を重ねない。context.exit_code が 0 のときだけ再開する。2 は launcher の exit 2 / termination_reason=context_cap、欠測等のその他の非0は exit 2 / termination_reason=context_unavailable となり、継続再開しない。停止確認待ちの終端判定には、同じ transcript_path への `--file` 計測に `--stop-since <停止を指示した epoch 秒>` を加える（exit 3）。これは停止確認の代わりにはならない。Codex executor の W は毎回 fresh thread であり、この Claude transcript による再開前計測の対象外とする。累計量の計測は省略せず、Codex の usage=0 を空のコンテキストとも計測成功とも扱わない。Codex runtime は [hook inventory](../../docs/codex-hook-inventory.md) と CODEX-WORKER の導入・観測証拠を確認する。compact後は共有本文の該当節と正本を読み直す。欠測や上限超は decision-criteria.md と return-declaration.md の停止/交代契約に従う。Claude transcript カウンタをCodexへ適用せず、usage=0を空contextと推定しない。

<a id="op-idle-config"></a>
## op:idle-config

[reply-after-idle](../../skills/develop/references/reply-after-idle.md) の本体と子の区別・適用証拠を確認する。Claude役の設定はlauncherから継承する実設定を確認し、Codex本体へClaude settingsを書かない。
設定の検査・適用に失敗したら対象と理由を記録して開始を止める。
検査と必要な適用が成功し、on 判明後の再確認でもない場合は、実効値の on/off がともに不明なら開始コメントに「未確認」を一度記録し続行する。
実効値が on と判明したら正本に従って同じ worktree の新セッションで再確認し、再起動できない場合や再確認でも off を確認できない場合は開始を止める。

<a id="op-launch-account"></a>
## op:launch-account

Codex 本体は現在の起動 account/home と役の executor/account を区別し、[op:role-start](#op-role-start) の登録境界を使う。Claude役は現在の CLAUDE_CONFIG_DIR とログインをlauncherへ継承し、別accountへ切り替えない。subscription launcher/wrapperの認証経路は既存CLIを使い、再実装しない。

<a id="op-record-result"></a>
## op:record-result

writer は親環境とnetworkで GitHub読み書き・commit/push・Draft PR作成を完了する。read-onlyとreviewerの結果は本体が同じ書式で代理投稿してから進む。merge/auto-mergeは行わない。transport結果・最終verdict・canonical return宣言を別に確認し、失敗/未観測を合格扱いしない。

<a id="op-child-session"></a>
## op:child-session

同じ plugin の `epic-dispatch.sh launch` の子 CLI 指定で選ぶ。未指定は Claude。Codex 子は `cdx` で適格な home を選んで `$develop` を入力し、実読込 plugin と選択した account/home、thread、launcher を保存する。reply/relaunch は保存値を使い、home が不適格なら理由を返す。Claude の起動設定は付けない。Orca/tmux の入力確定と到達を観測し、未知画面・シェル・未到達では sent/started としない。端末のセッション ID と Codex thread ID を区別する。保存 CLI が Claude の子には [Claude 子の対応](claude.md#op-child-session) を使う。

<a id="op-epic-watch"></a>
## op:epic-watch

Codex の親は、`epic-dispatch.sh wait --codex <account-home> <cwd> <thread>` に確認済みの実行値を渡す。後ろに見張り対象と待機オプションを続ける。明示した上限も、同じ rollout で確認した残り秒に収まるよう `wait` が調整する。

親 CLI と account/cwd/thread を `wait` に渡す。ホストのシェル実行が継続を返したら、その実行 handle を保存し、同じ handle の出力回収で完了まで追う。例えば `exec_command` の session ID は `write_stdin` に渡す。ホストが両ストリームを混ぜて返す場合は起動時に一時領域の別ファイルに分ける。stdout 全行・stderr と終端の exit を回収する。完了通知で同じ手順に戻れるホストだけ、元作業 ID と自己通知 ID を保存してターンを終えてよい。通知復帰が無い場合は、子の途中結果や主への依頼を途中報告で出し、同じターンで元の実行を回収して通常の結果処理に進む。報告直後に同じ ID の回収へ戻る。終端を回収済みなら、[共通契約](../develop-operations.md#op-epic-watch) に従い全行を処理して停止条件と残る対象を確認する。ポーリングの「継続中」は引き続き同じ ID で待つ。通知復帰も同一ターンでの回収も不能な場合だけ、見張り対象・未回収の ID・回収できない理由を親の記録先に残して中断する。中止は元の実行 handle に対して行い、生存確認まで行う。親の待ち上限は [op:cache-keepalive](#op-cache-keepalive) を使う。

<a id="op-owner-reply-check"></a>
## op:owner-reply-check

`owner-reply-check.sh --codex <home> <cwd>` の後に既定照合または `--locate` を置き、保存 thread をセッション ID の位置に渡して残りの引数を続ける。引継ぎでは保存した元の account/home・cwd・thread と実入力イベント ID を使う。全文で主の発言を探し、MATCH/MATCHES と exit を読む。親が禁止の一覧を緩めるときは、`epic-denylist.sh` の `preset`・`allow`（`default` 以外の `init --preset` も）に、保存 thread を `--session` に、同じ `--codex <home> <cwd>` を添えて渡す（`--locate` はスクリプトが呼ぶ）。引用、予約文、ツール出力、通知は本人の入力にしない。

<a id="owner-reply-source"></a>
### 親会話の引き継ぎ

`epic-denylist.sh` は `--locate` で見つけた実イベント ID を `禁止の一覧` のコメントの主の発言の uuid に書く。管理元も分かるよう、親はコメントに `親 CLI codex` を付ける。会話の元の絶対 home・cwd と thread を、親が使うエピック状態ルートの `owner-reply-source/<thread>.json` に `{"cli":"codex","home":"…","cwd":"…","thread":"…"}` として保存する。引き継いだ親が同じローカルファイルを参照できるよう絶対パスも内部の申し送りに含める。ディレクトリは本人のみ読めるようにし、公開コメントには CLI・thread・実イベント ID のみを付け、home・cwd や参照ファイルのパスは載せない。既にファイルがあるときは保存値を照合し、食い違えば送らない。

復帰・再照合でも元の thread でこのファイルを読み、同じ CLI・thread と絶対 home・cwd を確認する。元の値を `parent_home`・`parent_cwd` とし、`owner-reply-check.sh --codex "$parent_home" "$parent_cwd"` を入口にする。後ろに該当モード・元 thread・実イベント ID と残りの引数を続ける。対応が取れない場合は確かめられない。受け側の CLI や home で探索しない。

<a id="op-child-log-read"></a>
## op:child-log-read

`child-log-read.py --codex <home> <cwd> <thread> <current-turn> [stop-id]` で保存値に合う rollout 一本の実入力と通常発言を読む。停止にひも付ける場合は実イベント ID と終端を確かめる。別 thread を探索して補わず、一致しない場合は unreadable。保存 CLI が Claude または欄なしなら [Claude 子の対応](claude.md#op-child-log-read) を使う。

直接の `reply` と `wait --resolve` の自動再起動は、同じ rollout から予約文を除いた最後の確認済みリクエストの時刻と入力トークン数を読み、子の既存閾値に照合する。

<a id="op-cache-keepalive"></a>
## op:cache-keepalive

Codex 親は確認済みの account/cwd/thread の rollout にある最後の本体リクエストから25分の残り秒を使う（最大1500秒、経過済み・対応不明は0秒）。既定の wait は最初に stderr へ `wait limit <秒> (parent cache codex)`、対応不明なら `wait limit 0 (parent cache codex-unknown)` を出す。片付け待ちなど上限を明示する wait にも残り秒以下を渡す。対応不明で変化なしの timeout/exit 2 は読取不能の理由を記録して停止し、経過済みなら新しい本体リクエストを観測してから再開する。0秒の同じ待ちを即時に掛け直し続けない。25分は30分の期限に先立って戻る運用値。予約文の往復は期限の根拠に数えない。

Codex 子は保存 account/home・cwd・thread/turn に対応する一本の rollout を読む。停止済みと作業待ちのどちらも、最後の確認済み本体リクエストから1500秒以上1800秒未満のとき、同じ停止または作業待ちの同じリクエストにつき一度だけ送る。停止済みの子では実停止イベント ID の一致が必要。対応不明・複数候補・停止 ID 不一致は `skipped no-transcript`。送信直前に実状態と前景入力待ち・空欄・確認画面なしを再確認し、保存 thread への到達を確かめる。保存 CLI が Claude または欄なしなら [Claude 子の対応](claude.md#op-cache-keepalive) を使う。

<a id="op-child-state-sync"></a>
## op:child-state-sync

親は wait/reply/keepalive の判断直前に `epic-child-state.sh --sync-codex <記録>` を実行する。更新のロック中に保存 thread の現行 turn を選ぶ。子が自身の終端を同期するときは `epic-child-state.sh --sync-codex <記録> <現行 turn>` を実行する。

保存した CLI/account/home・cwd/thread と現行 turn に合う実入力・終端を同じ更新口に反映する。現世代の重複・旧世代・別実行の終端・通知を区別し、主が子へ直接入力した再開も照合する。Claude の Stop hook の実行は前提にしない。前景作業中のターン、別のターン、状態行のない終端から停止・完了状態を保存しない。親の `wait --watch-stopped` は同期した現行ターンの有効な状態から停止を拾う。
