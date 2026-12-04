# manual-codex-develop Specification

## Purpose
TBD - created by archiving change codex-develop-role-profiles. Update Purpose after archive.

## Requirements

### Requirement: 手動で実行先とアカウントを固定する
手動開発は旧形式の Codex account/model、または名前付き profile の役割別 executor/account/effort と `model-tier-resolution` の格から引いた model を委譲ごとに解決しなければならない（MUST）。role resolver は要求の値（`requested_tier`・`requested_model`）と適用の値（`tier`・`executed_tier`・`model`）を分けて返さなければならない（MUST）。前景実行では、Claude role は account=current で、resolver が返した `model` で Agent を起動する。Codex role は account 名を呼び出し側の設定から CODEX_HOME へ解決して依頼ファイルへ固定しなければならない（MUST）。profile と旧 account/model の同時指定を拒否し、どちらの executor が失敗しても他方へ fallback してはならない（MUST NOT）。Codex account 名から CODEX_HOME への対応は `--account-home NAME=PATH` の繰り返し指定、または同じ対応を書いた JSON ファイルで与え、対応に無い Codex account は拒否しなければならない（MUST）。

#### Scenario: 旧形式の手動依頼
- **WHEN** 人間が Codex の単一 account/model を指定する
- **THEN** burn 窓を要求せず同 account/model で全 Codex 委譲を行い、effort を後付けしない

#### Scenario: 混在設定セットの手動依頼
- **WHEN** 人間が混在 profile を指定して複数の role を順に委譲する
- **THEN** 各委譲は当該 role の executor/account/model/effort だけを解決し、Claude role は Agent、Codex role は前景 request/run を使う

#### Scenario: 前景実行で Codex role の設定を解決する
- **WHEN** executor=codex の role について前景依頼を組み立てる
- **THEN** その role の executor/account/model/effort を依頼ファイルへ固定し、account 名を呼び出し側の対応から解決した CODEX_HOME を同じ依頼に載せ、他 role の設定を持ち込まない

#### Scenario: 解決できない Codex account 名を指定する
- **WHEN** profile の Codex role が指す account 名が、呼び出し側が与えた対応に含まれていない
- **THEN** 依頼ファイルを作らずに拒否し、既定の CODEX_HOME や別 account の CODEX_HOME へ倒さない

### Requirement: 品質工程を維持する
工程管理は develop の正本を使用し、W/R1/G/追加レビュアー/decider の各役割を解決済み executor へ委譲しなければならない（MUST）。executor が Claude でも Codex でも、レビューは作業者と別 thread で対象を編集しない指示を持たなければならない（MUST）。spec-review は read-only を保ち、Codex の PR レビュー役 review / impl-review は codex-worker の専用要件に従い砂場なしで関連テストを再実行しなければならない（MUST）。本体は completed・error_kind=null・exit 0・review_integrity.valid=true が揃わない Codex PR レビューを合格の根拠として G に渡してはならない（MUST NOT）。未実行も合格扱いしてはならない（MUST NOT）。

**守備範囲（品質工程へ渡す結果）**: ①入力元は、解決済み executor、作業者とレビュアーの thread 記録、worker の最終回答・status・error_kind・exit code・review_integrity である。②拾う誤りは、独立レビューの省略、未実行や実行失敗の合格扱い、対象比較が無効または欠ける Codex PR レビューを G に渡すことである。③開始時から dirty でも HEAD/status が前後で同一のレビューは、他の実行条件も満たせば品質判断へ渡してよい。比較の守備範囲は `codex-worker` の要件「PR レビュー対象の前後比較を機械可読で返す」に従い、比較の有効性だけで品質合格にはしない。④最終回答の誤りや比較で検出しない変更をすべて見つけて塞ぎ切ることを、この要件の完了条件にしない。

#### Scenario: 仕様に差し戻し
- **WHEN** 独立仕様レビューが修正を要求する
- **THEN** 本体が正本の回数上限を確認し、profile の spec-write executor へ修正を委譲する

#### Scenario: 独立レビューへ到達する
- **WHEN** G が別レビューを要求する
- **THEN** 本体は profile の impl-review executor で新しい thread を作り、対象を編集しないことと関連テストの自己再実行を指示する。Codex では danger-full-access と前後比較を適用し、Claude と同じ内容の品質レビューを行う

#### Scenario: 完走しても対象比較が無効である
- **WHEN** Codex PR レビューの本文が返っていても review_integrity.valid が false または比較結果が無い
- **THEN** 本体はその結果を合格の根拠として渡さず、理由と変化を記録し、同じ対象を確定して独立レビューを取り直す経路へ戻す。G もその結果で合格にしない

### Requirement: provider指定で品質ワークフローを分岐させない
仕様要否・レビュー・検証・工程順序は既存 develop の正本に一元化しなければならない（MUST）。adapter は解決済み executor に応じた起動・停止・結果の受け取りだけを担当し、独自の仕様必須条件、品質 gate、永続 transport state を設けてはならない（MUST NOT）。phase は役割指示選択ラベルであり工程順序の強制ではない。

#### Scenario: 仕様不要の通常判断
- **WHEN** W が既存 develop に従い仕様化判断をしないと理由付きで返す
- **THEN** 本体はその記録を使って既存 develop の実装工程へ進み、adapter は仕様 artifact や R1 承認を追加要求しない

#### Scenario: 仕様が必要な通常判断
- **WHEN** W が既存 develop に従い仕様化すると判断する
- **THEN** 本体は正本の仕様作成・R1 レビュー・承認条件を適用し、adapter は指示された役割を解決済み executor へ委譲する

#### Scenario: 既存の検証で失敗する
- **WHEN** 正本が要求する検証で失敗する
- **THEN** 本体と担当役割は既存 develop の差戻し規則に従い、adapter に別の検証手順や承認 store を作らない

### Requirement: 輸送結果を品質承認にしない
worker の completed を品質合格として扱ってはならない（MUST NOT）。本体は最終回答と error_kind を確認して既存 develop のレビュー記録/判断契約へ渡さなければならない（MUST）。worker の認証固定を維持し、spec-review / decider / explore / summarize の read-only の強制を維持しなければならない（MUST）。review / impl-review の権限と対象比較は `codex-worker` の要件「PR レビュー役は砂場なしで関連テストを再実行する」「PR レビュー対象の前後比較を機械可読で返す」に従わなければならない（MUST）。前景実行が結果を返さず終了した場合は、保存依頼の replay や別 provider/account への fallback を行わず、記録先と worktree からその工程を fresh phase としてやり直さなければならない（MUST）。

この要件で結果をレビュー契約へ渡す判定の守備範囲は、要件「品質工程を維持する」の守備範囲（品質工程へ渡す結果）に従う。

#### Scenario: 途中APPROVEと最終差戻し
- **WHEN** commentary に APPROVE があり最終回答は REQUEST_CHANGES である
- **THEN** worker は最終回答を返し、本体は既存レビュー契約で差戻しを扱う

#### Scenario: 実行エラーを伴う結果
- **WHEN** 結果に認証変更や未対応要求の error_kind がある
- **THEN** 本体は品質承認として記録せず、実行失敗として扱う

#### Scenario: 前景実行の結果が得られないまま終わる
- **WHEN** 前景実行が結果の JSON を返す前に終了する
- **THEN** 本体は保存 request を再送せず、記録先と worktree を見てその工程を fresh phase としてやり直す

### Requirement: 委譲は前景実行の 3 手順で行う
手動 adapter 手順書（`references/codex-develop.md` が指す操作台帳と本体別対応を含む）は、role の設定を解決した直後に executor で一度だけ分岐しなければならない（MUST）。新規の Claude role は本体別対応に従い、Claude 本体では canonical role の Agent 呼び出し、Codex 本体では提供済みの claude-role-launch の起動契約を使う。Codex role の 1 回の委譲は「その工程に限定した指示を UTF-8 ファイルに書く → `codex-develop.py request` で依頼ファイルを作り `codex-worker.py run` を前景コマンドとして起動する → 完了通知で結果の JSON を読む」の 3 手順で行わなければならない（MUST）。account 名から CODEX_HOME への登録境界は `request` に渡す `--account-home NAME=PATH` または `--account-home-file PATH` だけとし、独立した register command や永続 account registry を設けてはならない（MUST NOT）。共通手順・本体別対応のいずれにも job の受領・再送・run directory・worker state・継続記録の操作を戻してはならない（MUST NOT）。停止は本体別対応で実際に起動した対象の停止操作で行わなければならない（MUST）。

Claude role の Agent 呼び出しの `subagent_type` は、canonical role で決めなければならない（MUST）。作業者 W（仕様化判断・仕様作成・仕様差戻し、実装・TDD・verify・修正、archive・Draft PR・仕様宣言）は `dev-workflow:worker`、ゲート実行者 G（ゲートの照合・記録）は `dev-workflow:gate-runner`、G が必要とする独立 PR レビューは `dev-workflow:reviewer`、仕様レビュー R1 は `general-purpose`、`decider` role は `dev-workflow:decider` とする（SHALL）。事前分類に当たる R1 または G が要求したレビュアーを profile の `decider` entry で起こす場合は、従来どおり `dev-workflow:decider` を使う（SHALL）。

名前付き profile では thread の新規作成と再開を profile role 単位で決めなければならない（MUST）。同じ profile role の Claude thread を canonical develop が本体別対応で再開する前には毎回、同じ phase と、今回の再開に当たる格の入力（失敗ループの段なら、その段の `--failure` の値を含む）で `request` を呼び直し、返った `tier` と `model` を、動いている thread の格（起動時に記録した `tier`）と applied model（起動時に記録した `model`）と比べなければならない（MUST）。呼び直しの結果は `tier` と `model` だけを読み、executor・account・依頼ファイルは使わず、構成の選び直しにも使ってはならない（MUST NOT）。返った `tier` が thread の格より低くなく、かつ返った `model` が thread の applied model と同じ場合に限って、既存の名前付き thread を本体別対応で再開する（Claude 本体は SendMessage、Codex 本体は同じ session/transcript の launcher 再開）。それ以外（返った `tier` が低い場合と、返った `model` が applied model と違う場合。後者は失敗ループの昇格で格が上がった場合を含む）は SendMessage で再開せず、既存の工程完了または停止確認の条件を満たしてから、同じ role の fresh thread を返った `model` で起こして前任の return と成果物を手渡し、要求値・適用値・変更理由を記録しなければならない（MUST）。SendMessage の再開では model を変えられないため、格が上がった場合を SendMessage にすると昇格が起きないまま再開される。profile role が変わる境界、独立レビュー、または executor=codex の委譲では fresh thread を使い、前工程の成果物と必要な要約だけを引き継がなければならない（MUST）。

**守備範囲（再開か fresh thread かの判定）**: ①入力の出どころは、本体が再開の直前に呼び直した `request` の結果 JSON の `tier` と `model`、および本体が起動時に dispatch 記録へ残した thread の `tier` と applied model だけである。②拾いたい誤りは、model が変わるのに SendMessage して昇格や降格が黙って起きないこと、呼び直しの結果で executor・account・構成を選び直すこと、失敗ループの段の `--failure` を付けずに呼び直して昇格を取りこぼすことである。③通してよい入力の例: 格は上がったが model が変わらない場合（codex の中位から上位、`tier_cap` で同じ格に下がる構成）は SendMessage で再開してよい。格も model も変わらない通常の再開も同じ。④dispatch 記録の欠けや改ざん、本体が `--failure` の値を誤って選ぶことなど、入力の穴をすべて見つけて塞ぐことはこの要件の完了条件にしない（失敗の原因の分類の守備範囲は `dev-workflow-escalation-tripwires` の要件「昇格トリップワイヤー3本の定義」に従う）。

#### Scenario: 手順書から旧状態操作が消えている
- **WHEN** adapter の通常手順を機械的に検索する
- **THEN** register、job の受領・再送、run directory、worker state、継続記録を操作する手順がいずれも見つからない

#### Scenario: Claude role を委譲する
- **WHEN** role resolver が executor=claude と account=current、`requested_model`、`model`、effort を返す
- **THEN** Codex request を作らず、返された `requested_model` を要求 model として保持し、返された `model` で canonical role を Agent に委譲する。本体は残量モードの上限を計算し直さない。W は `subagent_type: dev-workflow:worker`、G は `dev-workflow:gate-runner`、独立 PR レビューは `dev-workflow:reviewer`、R1 は `general-purpose`、`decider` role は `dev-workflow:decider` とし、`exhausted` で `model` が `opus` に下がっても `decider` の subagent_type は変えない。effort は監査情報として保持するだけで Agent の引数に変換しない

#### Scenario: 手順書が canonical role ごとの種別を書く
- **WHEN** `plugins/dev-workflow/references/codex-develop.md` から操作台帳と Claude 用の role-start の対応を読む
- **THEN** W に `dev-workflow:worker`、G に `dev-workflow:gate-runner`、レビュアーに `dev-workflow:reviewer`、`decider` role に `dev-workflow:decider` が書かれ、W / G とレビュアーを `general-purpose` で起こす記述が無い

#### Scenario: Codex role を委譲する
- **WHEN** role resolver が executor=codex を返す
- **THEN** 指示ファイル、request、foreground run の経路を使い、job id や永続 transport state を使わない

#### Scenario: 同じ Claude profile role を再開する
- **WHEN** canonical develop が差戻しまたは次段のため、同じ profile role の名前付き Claude thread を再開する
- **THEN** 再開前に同じ phase と今回の格の入力で `request` を呼び直し、返った `tier` が thread の格より低くなく、返った `model` が thread の applied model と同じ場合に限って、要求 tuple と適用 model を変えず SendMessage で再開する。呼び直しで構成は選び直さない

#### Scenario: 実行側の失敗で Claude の W の格が上がる
- **GIVEN** 中位（applied model=`sonnet`）で起動した名前付きの Claude の W があり、残量モードと構成の上限が無い
- **WHEN** W の 2 回目の失敗が実行側と分類され、本体が `request --phase implement --failure executor` を呼び直すと上位（`opus`）が返る
- **THEN** 既存 thread に SendMessage せず、工程完了または停止確認後に applied model=`opus` の fresh thread を起こして前任の return と成果物を手渡し、変更理由を記録する

#### Scenario: 格が上がっても model が変わらない
- **WHEN** 呼び直しで返った `tier` は thread の格より高いが、返った `model` は thread の applied model と同じである
- **THEN** 本体は SendMessage で再開してよい

#### Scenario: exhausted へ変更後に同じ Claude profile role を再開する
- **GIVEN** requested model=`fable`、applied model=`fable` で起動した名前付き Claude thread がある
- **WHEN** `FABLE_BUDGET_MODE=exhausted` へ変わった後に同じ profile role を再開し、共有枠は depleted でない
- **THEN** 既存 thread に SendMessage せず、工程完了または停止確認後に requested model=`fable` を保持した fresh thread を applied model=`opus` で起動し、変更理由=`FABLE_BUDGET_MODE=exhausted` を記録する

#### Scenario: depleted へ変更後に同じ Claude profile role を再開する
- **GIVEN** requested model=`fable`、applied model=`fable` で起動した名前付き Claude thread がある
- **WHEN** `SHARED_BUDGET_MODE=depleted` へ変わった後に同じ profile role を再開する
- **THEN** 既存 thread に SendMessage せず、工程完了または停止確認後に requested model=`fable` を保持した fresh thread を applied model=`sonnet` で起動し、変更理由=`SHARED_BUDGET_MODE=depleted` を記録する

#### Scenario: profile role が変わる
- **WHEN** canonical develop の次の委譲で profile role が spec-write から implement のように変わる
- **THEN** 次の role の tuple を解決して fresh thread を起動し、前の thread から会話履歴全体ではなく成果物と必要な要約だけを渡す

#### Scenario: 走行中の委譲を止める
- **WHEN** 本体が走行中の委譲を止める必要がある
- **THEN** 解決済み executor で起動した Agent または foreground command を停止し、別の状態操作を要求しない
#### Scenario: 本体が Codex で役の executor が Claude
- **WHEN** Codex 本体が role resolver の返した executor=claude の役を起こす
- **THEN** 共通工程を変えず、Codex 本体用の操作対応から提供済みの `references/claude-role-launch.md` と `scripts/claude-role-launch.py` の verification・起動・再開・計測・回収契約を使う。すべての request に `--coordinator cli` を渡す。実際の verification や CLI が使えなければ理由付きで停止し、Codex 自身を Claude Agent として扱ったり、別 account/model へ黙って倒したりしない。上記の Agent/SendMessage は Claude 本体での具体的方法であり、Codex 本体へ存在を仮定しない。例外と #1895 のレビュー結果の条件は既存 codex-develop-exceptions と品質工程の正本を参照して保持し、独自に複製しない

### Requirement: 失敗ループの昇格で profile と実装役の設定を差し替えない
`references/codex-develop.md` は、失敗ループでの本体の手順を実行側と判断側それぞれ格の言葉で書かなければならない（MUST）。実行側は `request` に W の phase と `--failure executor` を渡し、返った（上限適用後の）`model` で実行役を起こす（MUST）。判断側は `request --phase decider --failure judgment` が返す投げ先・account・model で決める役を立てる（MUST）。本体は昇格の手段として、profile の作り直し・`--profile` / `--profile-file` の差し替え・返った model と違う model の独自指定や上書き・effort の変更をしてはならない（MUST NOT。返った model を Agent に渡すのは禁止に当たらない）。

#### Scenario: Codex profile で実行側の失敗が起きる
- **WHEN** `codex-standard` の構成で、W の 2 回目の失敗が実行側と分類される
- **THEN** 本体は `request --phase implement --failure executor` を同じ profile の指定で呼び、返った model で実装役を起こし、別の profile を作らず、effort を変えない。残量モードと構成の上限が無いとき、返る model は対応表の上位（codex では中位と同じ値）である

#### Scenario: 判断側の失敗で決める役を立てる
- **WHEN** W の 2 回目の失敗が判断側と分類される
- **THEN** 本体は `request --phase decider --failure judgment` が返した投げ先・account・model で決める役を立て、実行役の格は変えない

#### Scenario: 返った model を Agent に渡すのは独自指定ではない
- **WHEN** 本体が Claude の W を、`request` が返した `opus` を Agent の `model` に渡して起こす
- **THEN** これは既存の契約どおりの起動で、model の独自指定・上書きの禁止に当たらない。`request` が `sonnet` を返したのに `opus` を渡すことは禁止に当たる

#### Scenario: 手順が文書にある
- **WHEN** `references/codex-develop.md` を読む
- **THEN** 失敗ループの実行側と判断側の手順、`--failure` の値、profile の差し替え・model の独自指定や上書き・effort の変更をしないことが書かれている

### Requirement: develop 開始時の profile の指定を工程の途中で変えない
本体は develop 開始時の profile の指定（`--profile NAME`・`--profile-file PATH`・旧形式の account/model・無指定のどれか）を、develop の終わりまで同じ値で `request` に渡さなければならない（MUST）。無指定のときに phase ごとに構成を選び直す既存の規則は変えない。指定を変える必要があるときは、主に承認を求め、記録先に `profile 変更: <変更前の指定> → <変更後の指定>` の行と主の承認の発言を引いたコメントを残してから変えなければならない（MUST）。この要件は文書の規則であり、`request` による機械的な拒否はこの要件の範囲に含めない（#615 の範囲）。

#### Scenario: 途中で外部 profile を作りたくなる
- **WHEN** develop の途中で、本体が別の `--profile-file` を作って渡そうとする
- **THEN** 文書の規則に従い、主の承認と記録先の `profile 変更:` の行が無ければ渡さない

#### Scenario: 規則が文書にある
- **WHEN** `references/codex-develop.md` を読む
- **THEN** 開始時の指定を途中で変えないこと、変えるときの承認の記録の書式が書かれている

### Requirement: 一時書き込みレビューと例外 3 種も共通 resolver を通す
本体は、一時領域への書き込みが必要なテスト再実行レビュー、画面確認 V、引き継ぎ判定、論点なし確認のいずれも、起動前に `codex-develop.py request` を通さなければならない（MUST）。開始時の実行先指定と account-home を保持し、依頼の種類を識別できなければならない（MUST）。temp-write-review は通常の phase review と同じ role・executor・model・effort・account の解決に従い、Claude へ強制切替してはならない（MUST NOT）。残る例外 3 種の起動不可を無視して Claude を直接起動してはならない（MUST NOT）。

依頼の分類と起動可否の守備範囲は、要件「Claude を使わない構成では残る例外 3 種を起動せず主への確認に回す」に従う。

#### Scenario: 4 例外の各呼び出し元が resolver の結果に従う
- **WHEN** 本体が一時書き込みレビューまたは残る例外 3 種のいずれかを要求する
- **THEN** その依頼と同じ実行先指定を request に渡す。一時書き込みレビューは通常レビューへ解決し、残る例外が起動不可なら役を起動せず理由を記録する。Claude を使える構成・環境での既存の確認内容と、depleted 時の判定役を起こさない条件は維持する

#### Scenario: 全工程 Codex で一時領域が必要なレビュー
- **WHEN** codex-standard / codex-economy / 全役 Codex の独自 profile または既存の Codex 指定経路で、phase review の temp-write-review を要求する
- **THEN** 通常レビューと同じ選択規則で Codex impl-review の実行可能な依頼を返す。主の再実行を求めず、CLI 不在の Claude を起動せず、temp-write-review という理由で blocked にしない

#### Scenario: 通常レビューが Claude に解決する
- **WHEN** 開始時の構成で通常の PR レビュー役が Claude に解決し、一時書き込みレビューを要求する
- **THEN** 同じ Claude の entry を使い、既存の実行可否と格の選択に従う。別の固定 model / account への切替は行わない

### Requirement: Claude を使わない構成では残る例外 3 種を起動せず主への確認に回す
`codex-standard` を含む Claude を使わない構成では、resolver は visual-check / carryover-judge / no-point-check に起動不可と役ごとの理由を返し、実行可能な依頼ファイルを作ってはならない（MUST NOT）。本体はこれらの Claude も代替の Codex 役も起動せず、既存の主への確認・保留経路に接続しなければならない（MUST）。未実行を品質合格と扱ってはならない（MUST NOT）。temp-write-review はこの非起動の対象に含めてはならない（MUST NOT）。

守備範囲は、本体が指定する依頼種別と解決済み構成から、残る例外 3 種による Claude への迂回と未実行の合格扱いを止めること。一時書き込みを要する通常レビューを含め、通常解決できる依頼は通す。resolver はテスト本文を解析せず、誤申告や実行中の失敗をすべて検知する保証は持たない。分類の穴や呼び出し側の誤申告をすべて塞ぎ切ることを、この要件の完了条件にしない。

#### Scenario: 一時領域が必要なレビュー
- **WHEN** codex-standard で、一時領域への書き込みを必要とするテストの独立再実行が要求される
- **THEN** 通常の Codex PR レビュアーを起動できる依頼を返し、主の確認待ちにしない。自己再実行と対象の前後比較を完了するまで品質合格とは扱わない

#### Scenario: 画面確認が必要
- **WHEN** codex-standard で W が画面確認を必要とする
- **THEN** V を起動せず、実行不能の理由を次の W に渡し、画面証拠を作らず既存のゲートの保留経路へ進む

#### Scenario: 引き継ぎ判定または論点なし確認が必要
- **WHEN** codex-standard で needs-carryover-judge または needs-no-point-check を受ける
- **THEN** 判定役を起動せず、本体が既存書式の「引き継ぎ判定: 判断できない」または「論点なしの確認: 判断できない」と起動しなかった理由を投稿する。その URL を渡して合格処理の G を新しく起こし、主への確認は G の既存手順に従う

#### Scenario: 書き込み不要な通常レビュー
- **WHEN** codex-standard で一時領域への書き込みを必要としない通常レビューを依頼する
- **THEN** 既存の独立した Codex PR レビュー役へ委譲し、残る例外 3 種の起動不可を適用しない

### Requirement: worktree の版を Codex 本体で隔離検証する手順を持つ
Codex 向け文書は、明示指定した worktree とログイン済み account home を使い、新しい一時 CODEX_HOME へ local marketplace と dev-workflow を導入する手順を提供しなければならない（MUST）。実ホームの設定・キャッシュを変えず、認証の中身を表示・複製・記録せず、インストール結果と読込元の一致を照合しなければならない（MUST）。端末固有の絶対パスを公開例に固定してはならない（MUST NOT）。共通の worktree 文書から案内し、既存の品質正本を参照する。

守備範囲: 入力は利用者の明示パスと一時 home の導入結果(JSON/exit)・登録元・installedPath・元/cache の SKILL 実体。導入失敗、登録元/home/cache の取り違えと古い SKILL を拾う。例えば、これらが一致し references は未照合の cache も開始確認へ進めてよい。プラグイン全体の同一性・hook 有効性・モデル動作は保証せず、照合外の穴をすべて塞ぐことを完了条件にしない。

#### Scenario: 別アカウントの利用者が試す
- **WHEN** 利用者が自分の worktree root と account home を明示して文書に従う
- **THEN** marketplace add と plugin add は専用の一時 CODEX_HOME を使い、通常の設定・キャッシュを更新せず、ハードコードされた個人パスや既定アカウントへの fallback を必要としない

#### Scenario: 読み込む版を照合する
- **WHEN** 一時 home への dev-workflow 導入が成功する
- **THEN** local 登録元と installedPath を確認し、cache と元 worktree の develop SKILL のハッシュを照合する。不一致または導入失敗なら開始確認へ進まない

#### Scenario: 認証を使うモデル実測を行う
- **WHEN** 本体が指定 account の認証を一時 home から使う
- **THEN** 既存 worker と同様のリンクを使い、内容をコピー/表示せず、更新が必要なら停止する。終了後は所有する実行の終了を確認してリンクを外す

### Requirement: Codex の develop 開始を実セッションの証拠で記録する
開始の確認は、同一セッションの `$develop` 入力、一時 cache 由来の SKILL 実読込、記録先への入口処理の実操作を証跡として記録しなければならない（MUST）。元 HEAD、CLI 版、読込元とハッシュ、cwd、一時 home、時刻、セッション識別、停止位置を含める。インストールの exit 0、worker completed、モデルの自己申告だけを開始成功にしてはならない（MUST NOT）。証跡は repo 外に置き、秘密を除いた抜粋を記録先へ投稿する。

守備範囲: 入力は本体が取得した同一実セッションの入力・tool/skill 展開記録・記録先の実読取結果と上記メタデータ。自己申告や別セッション/別 SKILL の混入、開始と完走の混同を拾う。例えば、開始3点が揃い、後続の未対応操作で編集/委譲前に停止した記録も開始として通してよい。一件完走・hook 有効性・品質承認・後続の互換性は保証せず、その穴をすべて塞ぐことを完了条件にしない。

#### Scenario: 現 main 由来の手順で入口を確認する
- **WHEN** 本体が照合済み worktree の版を一時 home へ読み、入口だけを確認する
- **THEN** 文字どおりの `$develop` と既存 profile/account 指定で実セッションを開始し、SKILL 実読込と記録先の実読取を観測して、編集や委譲の前で止める。新しい provider 別入口を実装して成功に読み替えない

#### Scenario: 後続が未対応で止まる
- **WHEN** 入口処理の後に provider 固有操作や認証・権限の不足で続行できない
- **THEN** 開始の観測と後続の停止を分け、観測した操作・理由・停止位置を記録する。一件完走・hook 有効性・品質承認として報告しない

#### Scenario: 証拠が足りない
- **WHEN** インストール成功だけ、別 SKILL の読込だけ、または開始したという最終文だけがある
- **THEN** 開始の受け入れ条件を完了にせず、未取得または失敗と記録する

### Requirement: provider 更新時に本体と turn 上限の互換性を確認する
provider 互換性更新文書は、既存の Codex role の確認とは別に、Codex を本体として正本の develop を一件流す項目と、現在の `claude -p --max-turns` の実効上限を確認する項目を持たなければならない（MUST）。上限検証は既存 live-check/launch 手順を参照し、実施した版・要求値・終了理由・観測・exit と未実施を記録しなければならない（MUST）。

守備範囲: 入力は Codex 本体の実セッションと正本の工程/レビュー/チェックの証跡、および既存 live-check/launch の実 CLI 版・要求値・transcript・終了理由・exit・回収/対照の観測。入口や worker completed の完走扱い、上限不作動・回収失敗を拾う。例えば、一件完走で他経路未検証の記録や、以下の既存 probe の条件で上限停止/回収を確認した記録は各確認を通してよい。全経路・全 CLI 動作・役の品質は保証せず、対象外の穴をすべて塞ぐことを完了条件にしない。

#### Scenario: Codex 本体の更新確認を行う
- **WHEN** 版更新の互換性チェックを行う
- **THEN** Codex 本体で一件を正本どおりに流し、入口だけの証拠や worker 単体の completed を完走の代わりにしない。未実施は未実施と記録する

#### Scenario: Claude の turn 上限を検査する
- **WHEN** 現在の CLI に正整数の max-turns を渡して既存 probe を実行する
- **THEN** オプションの受理だけでなく実際の上限停止と回収を照合し、拒否・不作動なら上限を外して再試行せずに停止と版を記録する

上限判定の具体例: `plugins/dev-workflow/references/claude-role-launch.md` の capability/verification を経て `plugins/dev-workflow/scripts/claude-role-live-check.py` の lifecycle probe を実行し、max-turns 経路で要求値2に対する `max_turns` と launcher exit 2、transcript の背景起動、cleanup.ok、外側の対照の生存が揃った記録は、その版・probe 条件での上限停止と回収として通す。所有 group を離脱した子孫までの回収は保証しない。未実施は未実施として残し、実施成功には数えない。この change ではチェック項目の追加を求め、全項目の実機成功を追加の受け入れ条件にしない。

### Requirement: 既存の一時書き込みレビュー待ちから通常レビューへ復帰する
旧記録の一時書き込みレビュー待ちは本体が引き取り、固定 HEAD を照合して通常の独立 PR レビューへ戻さなければならない（MUST）。主の再実行を求めず、レビュアーが自己再実行を完了し、有効な対象比較を持つ結果を fresh G に渡すまで合格にしてはならない（MUST NOT）。他の保留理由は維持し、HEAD が変わっていたら既存の再開確認に従わなければならない（MUST）。

**守備範囲（旧保留からの復帰）**: ①入力元は、旧 handover / hold-resume の保留記録、本体が照合する固定 HEAD と現在の HEAD、通常の独立 PR レビュアーの再実行記録と worker の結果である。②拾う誤りは、別 HEAD のままの復帰、主の証拠による自己再実行の省略、無効な対象比較での合格、他の保留理由の消失である。③固定 HEAD が一致し、開始時から dirty でも HEAD/status が前後同一で自己再実行を完了した結果は fresh G に渡してよい。他の保留理由が残る場合もレビュー待ちだけの解消は記録してよい。比較の限界は `codex-worker` の要件「PR レビュー対象の前後比較を機械可読で返す」に従う。④旧記録の誤申告や比較で検出しない変更をすべて見つけて塞ぎ切ることを、この要件の完了条件にしない。

#### Scenario: 旧保留を同じ HEAD で再開する
- **WHEN** 旧 handover / hold-resume の一時書き込みレビュー待ちを再開し、固定 HEAD が一致する
- **THEN** G は本体へ返し、本体が通常 review を request して W と別 thread のレビュアーを起こす。主の証拠を持っていても関連テストの自己再実行は省かず、有効な結果を fresh G に渡す

#### Scenario: 他の保留も残っている
- **WHEN** 一時書き込みレビューが完了しても他の needs-approval の理由が残る
- **THEN** 本体はレビュー待ちの解消を記録し、残る理由のラベルと手順を維持して G の既存合格条件を確認する

### Requirement: Codex から Claude のレビュー役への切り替えの条件を表で書く
`references/review-switch-claude.md` は、Codex のレビュー役から Claude のレビュー役へ切り替える条件の表を持ち、`skills/pr-review-gate/stages/review-run.md` はそのファイルへの 1 行の案内を持たなければならない（MUST）。表は、(a) 関連テストが Codex のレビュー役で自己再実行できず理由つきの未完了で返り、主が切り替えを承認した場合は切り替える、(b) 一時パスが長いだけで落ちた場合は切り替えず短い一時パスで同じ Codex に再実行させる、(c) Codex が使えない場合と Codex オフの場合はこの手順でなく既存の `needs-reviewer` と `claude-default` に従う、を区別する。(a) は主の承認による `profile 変更:` であり、`request` による Claude への強制切替（要件「一時書き込みレビューと例外 3 種も共通 resolver を通す」の MUST NOT）とは別で、`codex-develop-exceptions.md` の未完了の返却のあとに限る（MUST）。

#### Scenario: 条件表が文書にある
- **WHEN** `skills/pr-review-gate/stages/review-run.md` の案内から `references/review-switch-claude.md` を読む
- **THEN** (a) (b) (c) を区別した表、(a) と `codex-develop-exceptions.md` の関係の 1 文、変更後の指定の作り方、スクリプトの呼び方が書かれている

### Requirement: 切り替え後の指定は review と impl-review だけを Claude にした profile-file にする
(a) の変更後の指定は、変更前の構成のうち `review` と `impl-review` の entry だけを `executor: claude`（account=current。effort と `tier_cap` は変更前のまま）にした形式版 2 の profile 1 つを含む `--profile-file` と、その名前 `<変更前の名前>-claude-review` でなければならない（MUST）。他の role は変えてはならず（MUST NOT）、以後の `request` にはこの `--profile` と `--profile-file` を渡す。profile-file を作るのはスクリプトで、本体は作らない。

#### Scenario: 他の role を変えない
- **WHEN** 変更前が `codex-standard` で切り替える
- **THEN** 作る profile `codex-standard-claude-review` は `review` と `impl-review` だけが `executor: claude` で、実装役など他の role は変更前と同じである

### Requirement: 無指定で始めた develop も切り替えの対象にする
develop を profile 無指定（自動選択）で始めた場合も、(a) の切り替えの対象にしなければならない（MUST）。変更前の名前は、未完了を返した Codex レビューの `request` 結果の `execution_config.profile` とし、`--auto` を付けて記録の変更前を `無指定（直前の構成 <名前>）` と書く。Codex の役の account は `--codex-account`（既定 `current`）の値にした profile を作る。以後の `request` には `--profile` と `--profile-file` に加え、`--account-home <account>=<その request 結果の codex_home>` を渡す（開始時に対応表を明示していたときはその表を渡し続ける）。表と主への承認依頼に「以後は明示指定になり、phase ごとの構成の選び直しが止まる」と書く（MUST）。

#### Scenario: 無指定で始めて切り替える
- **WHEN** 無指定で始め、直前の Codex レビューが未完了を返し、主が承認する
- **THEN** `--auto --from <execution_config.profile>` で呼び、記録の変更前は `無指定（直前の構成 <名前>）` になる。`--codex-account` の値が Codex の役の account になり、以後の `request` に `--account-home` の対応も渡す

### Requirement: 旧形式で始めた develop はスクリプトの対象にしない
旧形式（`--account` / `--model`）で始めた場合は `execution_config` が無いので、スクリプトを呼ばず、表の「主に聞く」行に従わなければならない（MUST）。

#### Scenario: 旧形式で始めた
- **WHEN** 旧形式で始め、(a) に当たる
- **THEN** スクリプトを呼ばず、主に聞く

### Requirement: 切り替えの記録と準備は 1 コマンドで行う
`scripts/review-switch-claude.sh` は、一時ディレクトリの作成、その中への profile-file の作成、記録先への `profile 変更: <変更前の指定> → <変更後の指定>` と主の承認の引用を持つコメントの投稿を、この順に 1 回の呼び出しで行わなければならない（MUST）。投稿が失敗したら一時ディレクトリを消し、標準出力に何も返さず非ゼロで終了する（MUST）。承認の引用が空の切り替えは何も作らず投稿せず非ゼロで終了する（MUST）。`--prepare-only` は一時ディレクトリだけを作り、投稿も profile-file の作成もしない（MUST）。`--kind issue|pr` で `gh issue comment` と `gh pr comment` を呼び分ける。前提は `gh`（記録先へのコメント権限）・`mktemp`・`jq`。

**守備範囲**: ①入力元は、記録先・変更前の指定（組み込み名、または `--base-file` と名前）・主の承認の引用・一時ディレクトリの置き場。②拾う誤りは、承認の引用が空の切り替え、投稿されないまま残る profile-file。③通してしまう入力の例: 空でない任意の文字列の承認の引用は主の発言でなくても通る。表の条件（自己再実行不能の実測があったか）は検査せず申告を信じる。④承認の真偽・条件の実測の検証と、`request` による機械的な拒否（#615 の範囲）は完了条件にしない。

#### Scenario: 承認つきで切り替える
- **WHEN** 変更前の指定と主の承認の引用を付けて呼ぶ
- **THEN** 記録先に `profile 変更:` の行と承認の引用を持つコメントが 1 件投稿され、標準出力に `TMPDIR=` `PROFILE=` `PROFILE_FILE=` が出る。本体は以後の `request` にこの指定を渡す

#### Scenario: 承認が無い
- **WHEN** 承認の引用を付けずに切り替えを指定する
- **THEN** コメントを投稿せず、一時ディレクトリも profile-file も作らず、非ゼロで終了する

#### Scenario: 投稿に失敗する
- **WHEN** 承認つきで呼んだが記録先への投稿が失敗する
- **THEN** 作った一時ディレクトリを消し、標準出力に何も返さず、非ゼロで終了する

#### Scenario: 記録先が PR
- **WHEN** `--kind pr` で呼ぶ
- **THEN** `gh pr comment` で投稿する。`--kind issue` では `gh issue comment` で投稿する

#### Scenario: 一時パスが長いだけで落ちた
- **WHEN** `--prepare-only` で呼ぶ
- **THEN** コメントを投稿せず、短い一時ディレクトリの絶対パスだけを返す。条件表はこの場合に切り替えないと書いている

### Requirement: 一時ディレクトリは解決後の短い絶対パスを展開済みで返す
スクリプトは、symlink を解決したあとの絶対パス（macOS では `/private/tmp/rv-XXXXXX`）を展開済みの文字列で `TMPDIR=<パス>` として標準出力に返さなければならない（MUST）。呼び出し側は起動文に `$VAR` の形でなくこの値を埋める（MUST）。置き場の既定は `/tmp` で `--tmp-base` と `REVIEW_SWITCH_TMP_BASE` で変えられる。40 文字の判定は解決後のパスで行い、超える場合は何も作らず非ゼロで終了する（MUST）。

#### Scenario: 長いパスを拒否する
- **WHEN** `--tmp-base` を解決した後のディレクトリ名を含むパスが 40 文字を超える
- **THEN** 何も作らず非ゼロで終了する

#### Scenario: 解決後のパスを返す
- **WHEN** `--tmp-base` が symlink である
- **THEN** 返す `TMPDIR=` の値は symlink 解決後の絶対パスである
