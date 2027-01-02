# Claude 本体の操作対応

[操作台帳](../develop-operations.md) の契約と、使用箇所の条件を併用する。

<a id="op-role-start"></a>
## op:role-start

# 手動 develop provider adapter

これは `skills/develop/SKILL.md` の provider 操作の差分。工程順、仕様化判断、レビュー回数、テスト、PR 宣言、ゲート条件の正本は develop と roles のまま。本体は工程管理だけを行う。

## 起動と role 解決

引数なしの追加依頼でも各 phase で profile なしの request を使って自動選択する。明示 profile・旧形式を引き継ぐ場合は初回の設定を再推測せず、実行先オプションと account-home の対応の両方を改めて明示する。

develop 開始コメントの本文は `develop 開始` で始める（読み取り側が本文の先頭で判定する）。このコメントには「実行モード」の節の `実行モード:` の行と、channel のときは channel.md の規則による `チャンネルの返事の確認:` の行を残す。開始・dispatch・消費の印を書く前に `skills/develop/references/pr-token-budget.md` を Read し、起動アカウントの印 `[消費記録 アカウント=claude:<登録名>]` もその規約に従って記録する。

`/dev-workflow:develop --profile hybrid-standard <issue URL または依頼>`

`request` は無指定の自動選択のほか、明示 profile（`--profile NAME [--profile-file PATH]`）と旧形式（`--account NAME --model MODEL`）を取る。明示指定のときは検証規則と外部 profile の書式を `references/codex-develop-explicit.md` で読む。各 role は設定を解決した直後に `executor` で一度だけ分岐する。`claude` は要求 tuple を保持して `request` が返した `model` で Agent ツールを使い、`codex` は request を作って前景コマンドを使う。effort は両 provider で監査値として保持するが、Claude Agent の option には変換しない。`request` にはどの形式でも格の入力（以下「格の入力」と呼ぶ。当たる事前分類の `--pre-class sacred|merge|contract|billing`（繰り返し可。順に聖域パス・マージ権限・層間契約・課金/法務）、記録先が設計判断を含むときの `--design-judgment`、失敗のラダーの段を示す `--failure first|executor|judgment`、自動実行のときの `--unmanned`）を渡す。旧形式は受けて無視する。事前分類の正本は `skills/develop/references/pre-classification.md`。事前分類に当たる R1 または G が要求したレビュアーは、`--pre-class` を渡した `request` が `role: decider` と構成の `decider` entry の投げ先/account を返すので、`subagent_type: dev-workflow:decider` として起動する。

Claude 本体は `--coordinator claude`（既定）で Agent ツールを使用できるため、PATH の claude の有無では実行不能としない。CLI が必要な本体はすべての request に `--coordinator cli` を渡す。この場合は PATH の実行可能な claude を検査し、不在なら通常の選択表より先に専用分岐を適用する。Codex の margin が 0 以上、または `codex.prefer_until` が期限内で margin が読めるなら Codex 単独構成、優先設定が無く負、または欠測・未登録・オフなら理由を示して起動前に blocked・exit 2 で止まり、役も実行可能な依頼ファイルも作らない。明示 profile・旧形式の指定は上書きせず、解決した Claude の役が実行不能なら起動前に止める。Claude の役が実行可能な場合の通常の選択表は次のとおり維持する。

無指定では各 canonical phase の開始時に Claude 起動 account と登録済み Codex accounts を再評価する。margin（週経過率 − 週次使用率）は headroom の行の値で、Codex は週次 snapshot、Claude はセッション記録と snapshot の実効値から取り、取得からの経過時間では捨てず、リセットを過ぎた窓は 0% で読む。Claude 実行可能時は Codex がオフ、または Codex の margin が欠測なら `claude-default`、Claude の margin だけが欠測なら `codex-standard` を選ぶ。登録簿の `codex.prefer_until` が期限内なら、Codex がオフでなく margin が読める限り、Claude の margin によらず `codex-standard` を reason `codex-preferred` で選ぶ。双方が読めれば（負の値も外さず）余裕が （`DEVELOP_SPARE_PACE_MULTIPLIER` − 1）× 週の残り率以上の側が Claude だけなら `claude-default`、Codex だけなら `codex-standard`、判定が同じなら `claude-write-codex-review`（倍率は既定 1.3、不正値は blocked）。通常の自動 gate も他の phase と同じく、選んだ構成の implement の entry に投げる（`codex-standard` なら Claude が実行可能でも代表 Codex account）。開始済み role の thread を途中で別 provider/account へ切り替えない（利用上限で止まった役の起こし直しは下の段落）。返された selection evidence（構成、reason、両 margin / fetched_at、代表 account）を最初の開始コメントと各 dispatch 記録に残し、欠測値は `missing` と書く。登録簿（`CLAUDE_ACCOUNTS_FILE`、未設定なら `${CLAUDE_CONFIG_DIR:-~/.claude}/accounts.json`）のトップレベルの `codex.enabled` が JSON の `false` のとき（Codex オフ）は使用量を読まずに `claude-default` を reason `codex-off` で選び、selection evidence の `codex` に `enabled: false` を載せる。

account 名から CODEX_HOME への対応は `--account-home NAME=PATH` の繰り返しか、平らな JSON を `--account-home-file PATH` で与える。2方式の併用は拒否し（合成も優先もしない）、値は既存の絶対ディレクトリでなければならない。profile も旧形式も対応表も無い自動選択だけは、`CODEX_HOME`（未設定なら `~/.codex`）が既存の絶対ディレクトリなら `current` の対応として評価し、存在しなければ Codex を欠測のままにする。明示対応表に無い名前を既定値や別 account へ倒さない。対応に無い名前は依頼ファイルを作る前に拒否する。

この入口は人間が手動で使うためのもので、burn 窓や cron/tick を要求しない。利用上限以外の失敗（Codex worker の認証失敗・権限拒否・`turn_failed`・`quota_unknown` など）は、そのまま停止理由とし、別 provider/account へ代行しない。同じ thread を別 account で続けない。

利用上限で止まった役（codex-worker の `error_kind` が `quota_headroom_insufficient`・`quota_exhausted`・`quota_exhausted_during_run` のどれか、または Claude の役が利用上限のエラーで止まった）は、自動選択のときだけ枠の戻りを待たずに起こし直す。同じ phase と格の入力に `--stopped <provider>:<止まった account>`（繰り返し可。Claude は `claude:current` でもよい）と `--stop-reason <理由>`（codex-worker の `error_kind`、Claude なら `claude_usage_limit`）を足して `request` を呼び直し、返った回し先で同じ工程を新しく起こす。`request` は止まった account を除き、動かす直前の確認（Codex は codex-worker と同じ判定で、余白はその `request` の `--quota-margin-pct`、無指定なら 5。Claude は週次と 5 時間枠のどちらも 100 未満）を通る account を、止まった役と同じ provider から先に、margin の大きい順に選び、止まった phase の実行先（provider と account）だけを差し替えて model を格の表から引き直す（selection は `selection_mode: limit-stop`・`reason: limit-stop:<理由>`・`stopped`・`switched_to`。`configuration` は止まる前の構成）。候補が無ければ blocked・exit 2 で、停止理由として報告する。明示 profile・旧形式では `--stopped` を拒否するので回さない。回し先で動いている役を同じ phase で再開・差し戻すときは、[op:role-resume](#op-role-resume) の `request` にも同じ `--stopped` と `--stop-reason` を付ける（付けないと止まる前の実行先と model が返る）。次の phase には `--stopped` を引き継がず、今の表で選び直す。例外の点検（Claude の経路で起こす V と判定役）に `--stopped` を付けると exit 2 で拒否するので回さない。実行中に止まった役は前の return が無いので、止まった thread を再開せず、起動指示に「前の担い手が利用上限で途中で止まった。git status / git diff と記録先から再出発する」と書く。

develop 開始時の profile の指定（`--profile NAME`・`--profile-file PATH`・旧形式の account/model・無指定のどれか）は、develop の終わりまで同じ値で `request` に渡し、工程の途中で変えない。無指定のときに phase ごとに構成を選び直す上の規則は変わらない（無指定から明示へ、明示から別の明示へ変えることを禁じる）。変える必要があるときは主に承認を求め、記録先に `profile 変更: <変更前の指定> → <変更後の指定>` の行と主の承認の発言を引いたコメントを残してから変える。この規則を `request` が機械的に拒否する仕組みは #615 の範囲で、ここでは文の規則だけを置く。

### 本体が行う操作

develop 入口 0 で記録先を確定し、対象 repo のルールで専用 worktree を用意する。CLI 自身は worktree を作らない。上記の入力で解決した account/model/effort と対象 HEAD を監査情報として保持する。Claude role でも同じ `request`（`--input` と `--out` は必須だが、Claude role ではどちらも読み書きしない）を呼び、`status: agent-required` を読む。

Claude role の新規起動では、`request` が返した `requested_model`・`model`・`tier_reason` を requested model / applied model / reason として別々に記録し、`tier`・`executed_tier`・`tier_cap` も dispatch 記録に残して、返った `model` で Agent を起動する。新しい起動の `model` を文章の規則で計算し直さない。`FABLE_BUDGET_MODE` / `SHARED_BUDGET_MODE` の適用は `request` が済ませているので、本体は上限を計算し直さない。`tier_reason` は `tier` の変化だけを表すので、`tier_cap` で値が変わった起動は `executed_tier` と `tier_cap` の記録で見分ける。W の phase `spec`／`implement`／`finish` は `dev-workflow:worker`、G の phase `gate` は `dev-workflow:gate-runner`、返った `role` が `decider` なら `subagent_type: dev-workflow:decider`、レビュアーは `dev-workflow:reviewer`、R1 は `general-purpose`、`explore`・`summarize` role は `general-purpose` として起動する。すべての上限の正本は `skills/develop/references/decision-criteria.md` の優先順位の表。`request` が上限を適用しても、返った `role: decider` の subagent_type は変えない。

同じ Claude role を再開する前にも毎回、同じ phase と、今回の再開に当たる格の入力（失敗ループの段なら、その段の `--failure` の値を含む。実行先オプションも同じ）で `request` を呼び直し、返った `tier`（上限を適用済み）と `model` を、動いている thread の格（起動時に記録した `tier`）と applied model（起動時に記録した `model`）と比べる。呼び直しの結果は `tier` と `model` だけを読み、投げ先・account・依頼ファイルは使わず、構成の選び直しにも使わない（`tier` は構成によらないので、役の途中切り替えにはならない）。呼び直しで書かれた依頼ファイルは使わず捨てる。SendMessage 再開前の `subagent-context.sh` によるコンテキスト上限計測は、profile 経路でも従来どおり適用する。返った `tier` が thread の格より低くなく、かつ返った `model` が thread の applied model と同じときだけ SendMessage で再開し、requested tuple と applied model を変えない。それ以外（返った `tier` が低いときと、返った `model` が applied model と違うとき。後者は失敗ループの昇格で格が上がったときを含む）は SendMessage せず、既存の工程完了または停止確認条件を満たしてから、requested tuple と成果物・必要な要約を fresh thread へ渡し、返った `model` を applied model として reason とともに記録する。SendMessage の再開では model を変えられないので、格が上がったときに SendMessage すると昇格が起きないまま再開される。格が上がっても model が変わらないとき（`tier_cap` で同じ格に下がる構成など）は SendMessage で再開してよい。applied model は返った `tier` を `references/model-tier-map.json` の claude で引いた値（起動時に `tier_cap` を記録していれば、その格まで下げた値）で、reason は返った `tier_reason` である。たとえば fable thread の再開前に exhausted へ変われば fresh opus、depleted へ変われば fresh sonnet、sonnet の W に実行側の失敗の `--failure executor` で上位が返れば fresh opus とする。profile role の境界、独立レビュー、Codex 委譲も fresh thread とし、会話履歴全体を渡さない。

失敗ループ（同じテストが 2 連続で落ちた・同じ箇所を 2 回書き直した。段と格の表は `templates/escalation-tripwires.md`）では、本体は Claude と Codex のどちらの profile でも同じ手順で動く。1 回目の失敗は `request --phase decider --failure first` で決める役を立て、実行役は格を変えずに再試行する。2 回目の失敗で原因が実行側（指示どおりやって結果が違う）なら、実行役の phase に `--failure executor` を足した `request` を呼び、返った model で実行役を起こす（Claude の thread は上の再開の条件で SendMessage か fresh thread かを決める）。原因が判断側（指示を解釈できなかった・指示自体が外れていた）なら、`request --phase decider --failure judgment` が返す構成の `decider` entry の投げ先・account・model で決める役を立てて修正方針を作らせ、実行役の格は変えない。決める役と実行役のどちらか一方だけを上げる（両方同時に上げない）。どの段でも、本体は昇格の手段として profile を作り直さず、`--profile` / `--profile-file` を開始時と違う値にせず、`request` が返した model と違う model を独自に指定・上書きしない（返った model を Agent の `model` に渡すのは既存の契約どおりで、これに当たらない）。effort を profile の entry の値から変えない（`request` は格の入力で effort を動かさない）。Codex の実行役では、上位を対応表で引いた結果が中位と同じ model なので、実行側の失敗でも実装役の model は変わらない。

Codex role は次の3手順で1回の委譲を行う。

1. 正本が次に呼ぶ role と工程を決め、その工程に限定した指示を UTF-8 ファイルに書く。依頼、完了条件、記録先 URL、対象 artifact、固定 HEAD を渡し、秘密情報や実装者の会話履歴を入れない。
2. role 別の account/model/effort と CODEX_HOME を固定した private request を作り、worker を前景コマンドとして起動する。

   ```sh
   python3 <plugin>/scripts/codex-develop.py request --phase PHASE --input <指示ファイル> \
     --cwd <worktree-root> --profile NAME [--profile-file /absolute/profiles.json] \
     --account-home current=/absolute/codex-home [<格の入力>] --out <依頼ファイル>
   python3 <plugin>/scripts/codex-worker.py run --request <依頼ファイル>
   ```

3. 標準出力の1行 JSON（`text` / `status` / `usage` / `execution` / `thread_id` / `turn_id` / `error_kind` / `started_at` / `ended_at`）を読む。成功は exit 0、失敗は exit 2。transport state は残らないので、照会・受領・live resume は行わない。記録先に委譲結果を書くときは、要求した model（`execution.model_resolution.requested`）と解決後のモデル ID（`execution.model_resolution.resolved`）を両方書き、観測できた `execution.effective.model` も添える。

Codex への委譲をセッションをまたいで引き継ぐ仕組みはないため、途中で切れた委譲はその工程の最初からやり直し、停止または中断時点の成果物と結果 JSON を記録する。再開には上の条件を適用する。

| 正本の委譲箇所 | phase | role |
|---|---|---|
| W: 仕様化判断・仕様作成・仕様差戻し | spec | spec-write |
| R1: 独立仕様レビュー・再レビュー | spec-review | spec-review（read-only） |
| W: 実装・TDD・verify・修正 | implement | implement |
| W: 紙に決まりを足す・Draft PR・仕様宣言 | finish | implement |
| G: ゲートの照合・記録 | gate | implement |
| G が必要とする独立 PR レビュー | review | impl-review（砂場なし・対象編集禁止） |
| 判断側の修正方針 | decider | decider（read-only） |

## 品質と transport 差分

- 仕様要否、review、必須検査、差戻し、次工程への進行は develop と roles の正本で管理する。adapter に別の承認台帳や品質 gate を置かない。phase は role 指示選択ラベルであり、工程順を強制しない。
- reviewer は GitHub 書き込み禁止。本体の代理投稿成功後に進む。write role は親環境で GitHub 読み書き・commit・push・Draft PR 作成まで完了する。read-only の強制は spec-review / decider / explore / summarize に維持し、review / impl-review は砂場なし・対象編集禁止と自己再実行の専用契約に従う。認証固定・実行失敗の扱いは維持する。
- completed は transport 完了だけを表す。本体は PR レビューの exit 0 / completed / error_kind=null / review_integrity.valid=true を確認してから G へ渡す。比較欠落・無効は更新版 worker で取り直し、G も無効結果を合格にしない。自己再実行不能は未完了。仕様承認・テスト証拠・独立 review・gate を省略せず、merge / auto-merge は禁止する。
- Claude hooks は Codex に自動適用されない。対象 repo の必須検査を指示と結果に明記し、実行不能を合格扱いしない。read-only policy 以外に sandbox 保証を推定しない。
- 停止は Agent または起動した前景 command を止める。結果 JSON を受け取れず終了した場合は、記録先と worktree から同じ工程を fresh phase としてやり直す。
- request は private directory に置く。worker は静的検証後、thread/start 前に model/list で系統名を解決するか完全 ID を照合し、そのモデルに対して effort を検証する。結果 JSON は要求値と実効値・観測元を分け、未観測値を推測しない。
- G は通常経路の `codex exec`、companion、Claude reviewer を実行せず `needs-reviewer` を返す。本体は「起動と role 解決」で phase `review` を開始し、結果を新しい G に渡す。request は正本 `skills/develop/references/roles/gate-runner.md` と `skills/pr-review-gate/stages/reviewer-brief.md` を含み、fresh reviewer も手順 2-1 の三表を含む指示ブロックを参照する。G は return 前に着手確認と同一 PR/HEAD の重複防止を実施する。本体は手渡しの後任を含む G を段ごとに新しく起こし（Claude の G も再開しない）、起動指示に `レビュー経路: adapter` を書く。義務は `skills/develop/SKILL.md` の「Role profile の選択」節が、経路判別は `skills/develop/references/roles/gate-runner.md`「レビュー経路の判別」が正本。起動指示に行が無い G は従来経路とする（Claude の G は Codex を直接呼ぶ。Codex の G は prompt の禁止により呼ばない）。
- 一時書き込みレビューと残る 3 例外を処理する前に `references/codex-develop-exceptions.md` を Read し、通常レビューへの復帰と起動不可時の非起動・dispatch に従う。
- `needs-reviewer` の補足要求と terminal `review-incomplete` は、処理前に `skills/develop/references/gate-result.md` の該当 Status を Read して従う。
- burn 接続、全 account の配分、使用量集計は別 issue の範囲とする。
- Codex が選ばれたことを理由に仕様を必須化しない。正本どおり W が理由付きで「仕様化判断: しない」を返した場合、本体は実装工程へ進む。仕様が必要な場合は正本の R1 承認条件を適用する。
- G には操作結果の証拠を渡し、照合させる。

同じ worktree に2本の job を同時に投げてはならない。これは本体の責任である。前景経路は同時実行の枠管理も作業ディレクトリの排他も行わない。

<a id="op-role-resume"></a>
## op:role-resume

同じ phase/格入力/実行先で request を再実行する（利用上限で回し先に移した役は、同じ `--stopped` と `--stop-reason` も付ける）。tier/model だけを比較し、同一 model かつ tier 低下なしの W は名前付き SendMessage で再開する。再開前の計測は [op:context-refresh](#op-context-refresh) に従う。model 相違・tier 低下・役境界・独立レビュー・G は前任完了/停止確認後、返った model で fresh Agent を起こす。

<a id="op-owner-ask"></a>
## op:owner-ask

interactive は AskUserQuestion。nested のエピックの子は epic-child-stop.md の既存の例外に従い、質問画面を使わず本文で質問してターンを終える。channel は依頼発言の chat_id に返信ツールで送り、ターンを終える。unmanned の印があると AskUserQuestion は hook に拒否される。役は質問を return する。channel.md と handover.md の承認・再開を守る。

<a id="op-workspace-prepare"></a>
## op:workspace-prepare

本体が既に専用 worktree にいればそこで起動し、それ以外は Agent に isolation: "worktree" を付ける。isolation: "remote" は禁止。WorktreeCreate / SessionStart hooks が .env 等を準備する。.worktreeinclude がなければ本体が /wt-setup を実行する。W は準備済み worktree を使う。

<a id="op-role-stop"></a>
## op:role-stop

実際に起動した Agent へ停止指示の SendMessage を送り、生存と停止を確認する。背景コマンドは保持した task ID を TaskStop へ渡す。他のプロジェクトのプロセスは止めない。停止通知の完了を元作業の停止と混同しない。

<a id="op-role-wait"></a>
## op:role-wait

名前付き Agent の return/通知を回収する。Bash の run_in_background は起動だけで、名前付き役の完了待ちは references/subagent-waiting.md の前景ループを使う。既存 Monitor の期限通知が45分以内に本体へ戻るなら利用し、重ねてタイマーを作らない。child-background-wait.md の12時間上限・45分自己通知と元作業ID/タイマーIDの区別を守る。

<a id="op-usage-record"></a>
## op:usage-record

skills/develop/references/pr-token-budget.md を読んで scripts/pr-token-measure.sh と scripts/pr-token-budget.sh を用いる。Claude ログは ~/.claude/projects の実体を測る。起動アカウントは [消費記録 アカウント=claude:<登録名>]。欠測を0としない。

<a id="op-plugin-root"></a>
## op:plugin-root

コマンド本文に埋め込まれた絶対パス → 環境変数 CLAUDE_PLUGIN_ROOT → 実際に読んだ SKILL.md の実体からの解決 → `commands/develop.md` の探索、の順で plugin root を決める。空または字面のままの値は使わない。Read で読む文書内の変数の字面は置き換わらないため、work-issue 経由では work-issue 側に埋め込まれた root を引き継ぐ。Read tool で本文をインライン実行し Skill tool に替えない。

issueify も、ここで解決した同じ plugin root の `skills/issueify/SKILL.md` を読む。存在しなければ共通入口の fail-soft に進み、別の clone や他プラグインを探索しない。

<a id="op-context-refresh"></a>
## op:context-refresh

Claude W を SendMessage で再開する前に毎回 `<plugin>/scripts/subagent-context.sh <名前>` を実行する。対象トランスクリプトの最後の有効な assistant usage の input + cache_creation + cache_read を測る。exit 0 は上限内、exit 1 は欠測で再開せず、exit 2 は上限超で継続再開しない。停止確認待ちの終端判定には、同じ名前に `--stop-since <停止を指示した epoch 秒>` を加える（exit 3）。SessionStart の初回注入、UserPromptSubmit の plugin root 変更時の再注入、SubagentStart の注入と context-tripwire.sh の本人計測を使う。compact 後は develop の該当節と正本を Read し直す。閾値・停止/手渡し条件は decision-criteria.md を読む。

<a id="op-idle-config"></a>
## op:idle-config

Claude の本体は、role 選択・工程・返事待ちより前に、現在の git worktree root を `<worktree>` として `python3 <plugin>/scripts/develop-idle-compaction.py --check <worktree>` を実行する（`<plugin>` はこの対応ファイルのあるディレクトリから `../..` の絶対パス）。親・子・単発、interactive / unmanned を分けず、新セッションでの引き継ぎ・compact 後の再読でも同じ入口を使う。委譲された Codex worker は Claude の実設定を変更せず、本体が適用する。

- exit 0: disk 上は false 済み。書き込まない
- exit 2: `python3 <plugin>/scripts/develop-idle-compaction.py --apply <worktree>` で `.claude/settings.local.json` の最上位 `idleCompaction` だけを boolean false にする。無ければそのキーだけのファイルを作る。書く前に共有 `info/exclude` へ同ファイルの 1 行を足し（既にあれば足さない）、porcelain に出さない。書けなければ設定も書かず失敗
- exit 1 または apply 失敗: 対象パスと原因を記録して開始を止める。壊れた JSON・重複キー・非 object・読めない設定・symlink を上書きせず、部品は symlink を追わない

これは #1385 の PR に記す「develop 開始時、現在の worktree の `.claude/settings.local.json` の idleCompaction だけを false にする。他の設定値は保持し、ホーム・共有設定には書かない。共有 `info/exclude` へ同ファイルの 1 行だけ足す」という継続適用への、主のマージ承認（リスク宣言の許容）を一度の承認とする仕組み。承認後は新しい worktree でも操作の承認確認・追加質問はしない。他キー・別ファイル・symlink 先は範囲外（上記 exclude の 1 行は範囲内）で、従来の聖域承認を要する。R1 APPROVE やエージェントの投稿を主の承認に代えず、マージ承認前の実設定には apply しない。部品の検証は一時 git repo で行う。

設定は同じ worktree の他セッションにも残り、終了時に自動復元しない。通常の自動 compact（会話が上限近くに達したとき）と既存の compact 後の手順書再読み込み hook は維持する。子の既存 `--settings '{"idleCompaction":false}'` も残す。戻すときは主が差分を確認・承認し、このキーだけ元の値に戻すか、元々無ければ削除する。設定ファイル全体を復元しない。

disk 上の成功を live 反映済みとは扱わない。check / apply の後は次の機械確認で判断し、確認した根拠と限界を記録する。

- 新規 worktree の子でも、現在のプロセスの起動引数を確認して `--settings '{"idleCompaction":false}'` が渡っており、矛盾する上書き指定が無ければ主に聞かず進む。local ファイルが無く check が exit 2 でも承認済み apply 後にこの経路を使う
- 既存 local false（check exit 0）は書き込まない。起動前から false で、矛盾する起動引数が無いと機械確認できた新セッション、または実効値を機械確認して off だったセッションも主に聞かず進む。起動時の値が不明、起動後の apply だけ、または上書き指定と矛盾する場合は disk false だけで現在の実効 off を断定しない
- 上の根拠が得られた場合は interactive / unmanned とも追加確認を求めない。主の `/config` 確認は初回の実機検証に限る
- 機械確認で off を確かめられず、on の証拠も無いとき（起動時の値が不明、起動後の apply だけ）は、interactive / unmanned とも再起動を求めず、主にも聞かず、止まらずに進む。「未確認」と develop 開始コメントに記録する。起きうるのは待機中のコンパクト 1 回で、compact 後の手順書再読み込み hook で戻せる。apply 前の disk の値は on の証拠にしない。on 判明の記録があるセッションはこの扱いにせず、下の on 判明の規則に従う。compact 後の再読で既に同じ記録があれば書き足さない
- on と判明した場合（矛盾する上書き指定は on 判明として扱う）は未反映として、状態と on 判明を issue に記録し、同じ worktree の新セッションで再起動して入口から機械確認する。interactive は主に新しいセッションでの再開を案内して終える。channel / unmanned は本体が新しいセッションを開けないので、記録して開始を止める。on 判明の記録がある再起動後のセッションでなお off を確認できなければ開始を止めて報告する

機械確認した設定・起動引数を超えて「live で off」とは報告しない。マージ後の親・子・単発の初回の実機検証と 60 分観測は `changes/1385.md` のチェックリストに従う。

<a id="op-launch-account"></a>
## op:launch-account

起動アカウントと request の executor/account を別々に監査する。Claude 本体は --coordinator claude（既定）。profile と account-home の入力検査・自動選択は role-start の既存契約を使い、利用上限以外の実行失敗を別 account/provider に代行しない（利用上限で止まった役は自動選択の段落のとおり `--stopped` で呼び直す）。

<a id="op-record-result"></a>
## op:record-result

writer は gh/commit/push を自分で実行する。read-only と reviewer の結果は本体が代理投稿する。request の要求/解決 model と execution.effective.model の観測を区別する。completed のみで合格にしない。

### slash command の探索

未解決時の探索ループは `commands/develop.md` にだけ置く。対応ファイルを読むための root が無い場合も、コマンド本文から探索を始める。

<a id="op-child-session"></a>
## op:child-session

同じ plugin の `scripts/epic-dispatch.sh` と Orca/tmux 部品を使う。子 CLI 未指定・保存欄の無い既存子は Claude。明示 Codex 子の起動・返事には [Codex 子の対応](codex.md#op-child-session) を使う。Claude 子の launch/relaunch は `--model` と `--settings '{"idleCompaction":false}'` を渡し、親の `CLD_DEFAULT_ARGS` を引き継ぐ（`bin/cld` がこの値を起動引数の先頭に置くため、`--dangerously-skip-permissions` は親が指定したときに限って届く）。権限省略フラグは dispatch が追加する設定ではない。既定の起動コマンドは `bin/cld`。Orca 側で変更した場合は `EPIC_DISPATCH_CLAUDE_CMD` も合わせて変える。起動コマンドの組み立ては `scripts/epic-dispatch.sh --help` を参照する。アイドル時の設定は v2.1.290 以降でそのプロセスだけに効き、通常の自動コンパクトは止めない。Orca/tmux の実画面で入力可能と到達を確かめ、保存 launcher で reply、notify-closed、reap を行う。

<a id="op-epic-watch"></a>
## op:epic-watch

`epic-dispatch.sh wait` は Bash の `run_in_background: true` で起動し、元タスク ID を控える。同じ親の手順に戻れると確認した場合は、途中報告後にターンを終え、完了通知で復帰し、元タスクの最終 stdout 全行・stderr・exit を回収する。結果は [共通契約](../develop-operations.md#op-epic-watch) に従い全行を処理する。Monitor を自己通知に使う場合はその ID も別に控え、通知自体を元結果にしない。待ちを中止するときは TaskStop で元タスクと残っている自己通知を止め、生存を確認する。背景実行・通知復帰が使えない場合は途中報告後も同一ターンで元タスクを回収する。背景実行を使えなければ前景で待つ。親の待ちの上限は [op:cache-keepalive](#op-cache-keepalive) のとおり。回収不能時は [op:epic-watch の共通契約](../develop-operations.md#op-epic-watch) に従い記録する。

<a id="op-owner-reply-check"></a>
## op:owner-reply-check

現セッションは `CLAUDE_CODE_SESSION_ID`、引継ぎでは保存した元セッション ID を使う。 `bash <plugin>/scripts/owner-reply-check.sh` に既定の二引数（セッション ID と原文）または `--locate` と対応する引数を渡し、MATCH/MATCHES と exit を読む。本人経路と許可済みチャンネル経路の照合はスクリプトの既存規則に従う。

<a id="op-child-log-read"></a>
## op:child-log-read

`epic-dispatch.sh child-log [--last] <子>...` で読む。Claude 子は従来の projects ログから本体一本を選ぶ。停止済み子の声かけに使うログは CLI 本体の assistant 行を持つ最新版一意の一本で、停止 uuid の一致を要する。保存 CLI が Codex の場合は [Codex 子の対応](codex.md#op-child-log-read) で読む。

<a id="op-cache-keepalive"></a>
## op:cache-keepalive

親 CLI が Claude または未指定の wait は、明示 timeout と環境の指定を優先し、指定が無ければ `cache_ttl_of` を一度読み、5m なら21600秒、1h/unknown なら3000秒。最初に stderr へ `wait limit <秒> (parent cache <5m|1h|unknown>)` を出す。純粋な timeout の掛け直しではキャッシュを読み出しで延ばす。超過利用や `CLAUDE_CODE_PROMPT_CACHE_TTL`、`promptCacheTtl` の設定による差は実際の書き込みで判断する。

- **使用量の超過中**: 使用量の上限を超えて追加の使用量で払っている間は、会話のキャッシュの有効期限が Claude Code によって 5 分に縮む（https://code.claude.com/docs/en/prompt-caching ）。トランスクリプトの書き込みが 5 分だけになるので、`wait` は 21600 秒に戻す。超過が明けると次のリクエストから 1 時間で書かれ、次の掛け直しから 3000 秒に戻る
- **有効期限を固定した人**: `CLAUDE_CODE_PROMPT_CACHE_TTL=1h` か設定 `promptCacheTtl` で 1 時間に固定していれば、超過中でも 1 時間で書かれるので 3000 秒で起きて延ばす。5 分に固定した人と、API キーの利用で 5 分になる人は常に 21600 秒になる
- **PC が寝ている間は効かない**: `wait` の経過時間（bash の `SECONDS`）は寝ていた時間も数えるので、起きた直後に `timeout` で親が起き、そのときキャッシュは切れている。60 分以上なら短い wait を掛け直すより先に記録から新セッションで再開する。5m の 21600 秒の長い timeout も時間分類を優先する
- **片付け待ちの子だけを待つ `wait`**（手順 2・4。位置引数の子なし）は `--timeout 21600` を付けて今までどおり最長 6 時間待つ。この待ちは `timeout` で終わったら待ちをやめるので、45 分でやめさせないため
- 戻すときは、親の環境で `EPIC_DISPATCH_TIMEOUT=21600` を付ければ上限は今までどおりになる

停止済みの Claude 子は最後のキャッシュ書き込みが TTL 1h で、最後の成功 CLI リクエストから3000 秒以上 3600 秒未満だけ送る。5m/unknown は送らない。超過利用などによる 5m への切替を観測するまでは検知できず、直後の書き直しを防げない場合がある。五分ごとには送らない。作業待ちの子は `turn_input.transcript_path` の一本と同じ送信窓を使い、Orca の補助判定にこの呼び出しだけ `EPIC_DISPATCH_KEEPALIVE_BACKGROUND_WAIT=1` を渡す。背景待機行と入力欄の間に空行と recap だけがある場合の例外で、前景・空欄・確認画面・到達は検査する。Codex 子の期限とログは [Codex 子の対応](codex.md#op-cache-keepalive) に従う。

<a id="op-child-state-sync"></a>
## op:child-state-sync

Claude 子では入力 hook と Stop hook が `epic-child-state.sh` に保存した現入力と終端を確認する。欠落・不正な状態行は再停止でも Stop が差し戻す。既存 Stop の拒否は維持し、処理失敗時に `stop_hook_active: true` なら診断を残す。依存待ちは Stop が `dependency_wait: true` を保存する。hook が保存した証拠が無ければ、状態更新済みとは扱わない。Codex 子は [Codex 子の対応](codex.md#op-child-state-sync) で明示同期する。
