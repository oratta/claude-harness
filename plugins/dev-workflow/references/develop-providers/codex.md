# Codex 本体の操作対応

[操作台帳](../develop-operations.md) と共有工程を使う。ここは具体的方法だけを定める。Codex 本体と役の executor を混同しない。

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

   profile 一般形は `--profile NAME [--profile-file PATH]`、旧形式は `--account NAME --model MODEL`、自動選択は両方省略。profile と旧形式を併用しない。account 対応は `--account-home NAME=PATH` の繰り返しか `--account-home-file PATH` の一方だけを渡す。値は既存絶対ディレクトリ。無指定の自動選択だけは既存 CODEX_HOME（未設定なら ~/.codex）の current 解決を使う。未登録 account を別 account に倒さない。開始時の明示指定は終わりまで維持し、変更は承認と `profile 変更:` の記録後だけ行う。

   格入力は該当する `--pre-class sacred|merge|contract|billing`（反復可）、`--design-judgment`、`--failure first|executor|judgment`、`--unmanned`。旧形式は受けて無視する。`pre-classification.md` の分類を保ち、聖域だけで読取判断役を上げない。profile 指定が無いときの margin・Codex オフ・残量による選択と登録境界は request が既存の選択表で処理する。本体は選択・上限を再計算しない。CLI が不在の場合の単独構成への自動選択は `--coordinator cli` が検査する。明示指定の上書きは禁止。負・欠測・未登録・オフで実行不能なら blocked・exit 2 で起動前に止まる。

   executor=codex なら上の `run` を前景で完了まで回す。executor=claude（status=agent-required）なら、[claude-role-launch](../claude-role-launch.md) の検証済み launcher を使う。

   ```sh
   python3 <plugin>/scripts/claude-role-launch.py \
     --assignment W --role implement --model <requestが返したmodel> \
     --cwd <準備済みworktree絶対パス> --instructions <外部指示ファイル> \
     --max-turns <正整数> --record <記録先番号> \
     --session-records <外部JSONL> --plugin-dir <同じplugin絶対パス> \
     --verification <同じ候補のprobe証拠>
   ```

   assignment は W/G/reviewer/R1/decider、role は request の返した profile role を使う。W の phase は spec/implement/finish、G は gate（role=implement）、R1 は spec-review、独立 reviewer は review（role=impl-review）、判断役は decider。探索/要約は PHASES の既存契約に従う。事前分類で role=decider が返った R1/reviewer は assignment=decider にする。役本文・ツール集合・孫禁止・turn上限・実効modelの verification は launcher 正本に従い、失敗したら起動しない。effort を独自の Claude 起動 option に変換しない。
3. stdout 1行 JSON を回収する。Codex の `text/status/usage/execution/thread_id/turn_id/error_kind/started_at/ended_at` と成功exit 0/失敗exit 2 を読む。Claude launcher の `session_id/transcript_path/requested_model/applied_models/cli_exit_code/termination_reason/role_return/cleanup/phase_declaration` は別々に確認する（exit 0=輸送正常、1=起動不可、2=中断）。輸送の完了は品質合格ではない。

executor/account/effort/head/selection、requested_model/model/tier_reason、requested_tier/tier/executed_tier/tier_cap、budget_modes を dispatch に記録する。`execution.model_resolution.requested` と `.resolved`、観測できた `execution.effective.model` と観測元を区別する。未観測は null/missing のまま。実行不能を別 provider/account で代行しない。request は保存後に replay せず、結果なしの中断は記録先と差分から同じ工程を fresh でやり直す。job 照会や永続 transport state を追加しない。

[例外契約](../codex-develop-exceptions.md) は visual-check/carryover-judge/no-point-check/一時書き込みレビューの分類前に読む。PR reviewer は砂場なしで関連テストを自己再実行し、対象編集/commit/push/GitHub投稿は禁止。本体とGは exit 0、completed、error_kind=null、review_integrity.valid=true を確認し、最終 verdict を独立に扱う。無効・比較欠落なら更新版workerで取り直し、自己再実行不能は未完了。Gは needs-reviewer を返し、本体が独立役を起こす。Gの全起動指示に `レビュー経路: adapter` を残す。

<a id="op-role-resume"></a>
## op:role-resume

同じ phase・今回の格入力（失敗の段の --failure を含む）・同じ実行先指定で request を再実行する。結果の tier/model だけを既存 thread の起動記録と比較し、executor/account/構成を選び直さない。tier 低下なし・同一modelの Claude W だけ、上の launcher 引数に `--resume <同じsession_id> --transcript <同じtranscript_path>` を付け再開する。再開前の計測は [op:context-refresh](#op-context-refresh) に従い、launcher の context 検査と終了理由を照合する。tier低下・model相違・担当境界・独立レビュー・G・Codex委譲は fresh。工程完了/停止確認後に前任returnと成果物を渡す。Gは各段fresh。verification/計測失敗を上限解除で回避しない。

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

起動した前景コマンドを同一ターン内でポーリングし、JSONと終了コードを回収する。session ID を元作業のIDとして保持する。役は [subagent-waiting](../subagent-waiting.md) の総待ち上限に従い、完了待ちでターンを終えない。完了通知と品質判定を分け、未回収なら工程中断で返す。Claude Monitor/TaskStop の存在を仮定せず、本体を再起動できない長時間待ちの条件は実行不能として止める。

<a id="op-usage-record"></a>
## op:usage-record

[claude-role-launch](../claude-role-launch.md) の Codex coordinator 登録例で実thread/log/homeを外部session-recordsへ登録し、`scripts/pr-token-measure.sh --repo <owner/repo> <番号> --session-records <外部JSONL>` と `scripts/pr-token-budget.sh` で測る。Claude役はlauncherが起動前に同じJSONLへ登録する。実際の cwd/git common dir に帰属させる。usage四項/request ID とCodex累計最大を使い、重複登録を二重計上しない。未登録/欠測を0にしない。消費の印は pr-token-budget.md を読む。

<a id="op-plugin-root"></a>
## op:plugin-root

明示 `$develop` で実際に読んだ SKILL.md の実体から `../..` を解決して plugin root を得る。同じrootの操作台帳・本対応・共通入口を読む。issueify は同じrootの skills/issueify/SKILL.md を直接読み、別pluginへ探索しない。候補導入/一時cacheの内容照合は [Codex worktree](../../docs/codex-develop.md#codex-worktree) に従う。版検査は [procedure-freshness](../../skills/develop/references/procedure-freshness.md) の記録先確定直後・編集前、WのDraft PR作成直後、候補commit後の mark-preview/check を維持する。cwdや開発cloneを読込元と偽らない。

<a id="op-context-refresh"></a>
## op:context-refresh

起動前・再開前の累計量は [op:usage-record](#op-usage-record) に従う。同じ Claude W の再開では、[op:role-resume](#op-role-resume) の同じ session_id / transcript_path を launcher に渡す。launcher が内部で `<plugin>/scripts/subagent-context.sh --file <同じ transcript_path>` を実行するため、役名指定の計測を重ねない。context.exit_code が 0 のときだけ再開する。2 は launcher の exit 2 / termination_reason=context_cap、欠測等のその他の非0は exit 2 / termination_reason=context_unavailable となり、継続再開しない。停止確認待ちの終端判定には、同じ transcript_path への `--file` 計測に `--stop-since <停止を指示した epoch 秒>` を加える（exit 3）。これは停止確認の代わりにはならない。Codex executor の W は毎回 fresh thread であり、この Claude transcript による再開前計測の対象外とする。累計量の計測は省略せず、Codex の usage=0 を空のコンテキストとも計測成功とも扱わない。Codex runtime は [hook inventory](../../docs/codex-hook-inventory.md) と CODEX-WORKER の導入・観測証拠を確認する。compact後は共有本文の該当節と正本を読み直す。欠測や上限超は decision-criteria.md と return-declaration.md の停止/交代契約に従う。Claude transcript カウンタをCodexへ適用せず、usage=0を空contextと推定しない。

<a id="op-idle-config"></a>
## op:idle-config

[reply-after-idle](../../skills/develop/references/reply-after-idle.md) の本体と子の区別・適用証拠を確認する。Claude役の設定はlauncherから継承する実設定を確認し、Codex本体へClaude settingsを書かない。Codexで必要な設定/自動再起動手段を確認できなければ、その条件を未適用として理由付き停止し、本体へ返す。

<a id="op-launch-account"></a>
## op:launch-account

Codex 本体は現在の起動 account/home と役の executor/account を区別し、[op:role-start](#op-role-start) の登録境界を使う。Claude役は現在の CLAUDE_CONFIG_DIR とログインをlauncherへ継承し、別accountへ切り替えない。subscription launcher/wrapperの認証経路は既存CLIを使い、再実装しない。

<a id="op-record-result"></a>
## op:record-result

writer は親環境とnetworkで GitHub読み書き・commit/push・Draft PR作成を完了する。read-onlyとreviewerの結果は本体が同じ書式で代理投稿してから進む。merge/auto-mergeは行わない。transport結果・最終verdict・canonical return宣言を別に確認し、失敗/未観測を合格扱いしない。
