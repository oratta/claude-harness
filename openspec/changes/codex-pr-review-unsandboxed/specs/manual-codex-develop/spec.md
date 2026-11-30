## RENAMED Requirements

- FROM: `### Requirement: 例外 4 役も共通 resolver を通す`
- TO: `### Requirement: 一時書き込みレビューと例外 3 種も共通 resolver を通す`
- FROM: `### Requirement: Claude を使わない構成では例外 4 役を起動せず主への確認に回す`
- TO: `### Requirement: Claude を使わない構成では残る例外 3 種を起動せず主への確認に回す`

## MODIFIED Requirements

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

## REMOVED Requirements

### Requirement: 主の再実行証拠を独立レビューしてから G に復帰する
**Reason**: PR レビュー役自身が一時書き込みを伴う関連テストを再実行できるため、主の証拠評価で代える限定例外は不要となる。
**Migration**: 既存の一時書き込みレビュー待ちは、新要件「既存の一時書き込みレビュー待ちから通常レビューへ復帰する」に従い、本体が同じ固定 HEAD の通常レビューへ戻す。

## ADDED Requirements

### Requirement: 既存の一時書き込みレビュー待ちから通常レビューへ復帰する
旧記録の一時書き込みレビュー待ちは本体が引き取り、固定 HEAD を照合して通常の独立 PR レビューへ戻さなければならない（MUST）。主の再実行を求めず、レビュアーが自己再実行を完了し、有効な対象比較を持つ結果を fresh G に渡すまで合格にしてはならない（MUST NOT）。他の保留理由は維持し、HEAD が変わっていたら既存の再開確認に従わなければならない（MUST）。

**守備範囲（旧保留からの復帰）**: ①入力元は、旧 handover / hold-resume の保留記録、本体が照合する固定 HEAD と現在の HEAD、通常の独立 PR レビュアーの再実行記録と worker の結果である。②拾う誤りは、別 HEAD のままの復帰、主の証拠による自己再実行の省略、無効な対象比較での合格、他の保留理由の消失である。③固定 HEAD が一致し、開始時から dirty でも HEAD/status が前後同一で自己再実行を完了した結果は fresh G に渡してよい。他の保留理由が残る場合もレビュー待ちだけの解消は記録してよい。比較の限界は `codex-worker` の要件「PR レビュー対象の前後比較を機械可読で返す」に従う。④旧記録の誤申告や比較で検出しない変更をすべて見つけて塞ぎ切ることを、この要件の完了条件にしない。

#### Scenario: 旧保留を同じ HEAD で再開する
- **WHEN** 旧 handover / hold-resume の一時書き込みレビュー待ちを再開し、固定 HEAD が一致する
- **THEN** G は本体へ返し、本体が通常 review を request して W と別 thread のレビュアーを起こす。主の証拠を持っていても関連テストの自己再実行は省かず、有効な結果を fresh G に渡す

#### Scenario: 他の保留も残っている
- **WHEN** 一時書き込みレビューが完了しても他の needs-approval の理由が残る
- **THEN** 本体はレビュー待ちの解消を記録し、残る理由のラベルと手順を維持して G の既存合格条件を確認する
