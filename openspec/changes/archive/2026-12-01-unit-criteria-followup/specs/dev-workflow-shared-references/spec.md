## MODIFIED Requirements

### Requirement: Workflow 実行の型を 1 ファイルで定める
`plugins/dev-workflow/references/workflow-execution.md` は、develop の 1 ループに収まらない規模（1 つのユーザー体験の変更でも規模が大きく、エピック化でも足りない探索的な実装。規模の大きさでは発火しない昇格トリップワイヤー 1 を入口にしてはならない（MUST NOT））をネイティブ Workflow ツールで回すときの型を定めなければならない（MUST）。内容は (1) Review → Build → Verify の 3 フェーズを `meta.phases` で表す構成、(2) Build Contract レビュー（実装前に別コンテキストが計画を審査する。develop では R1 が担う工程で、Workflow 内では reviewer agent を `fable` で立てる）、(3) verifier の姿勢（自分が作っていないものを壊す立場・品質＝テスト/lint/型/ビルド 100% 必須・完成度 80% 以上・疑わしければ FAIL・`schema` 付きの構造化レポートで自己申告を排除）、(4) ロール別ティアは `model-tiers.md` を参照、(5) 外部状態は Workflow の `args` / return 値と `resumeFromRunId` で持つ（独自の状態ファイル形式を作らない）、(6) スクリプト API・resume・品質パターンの正本は `workflow-authoring` スキルであり、このファイルはそれを繰り返さない、の 6 点である。`/lr:e`・`/longrun:exec`・plan.md への言及を含んではならない（MUST NOT）。

#### Scenario: 3 フェーズと verifier の姿勢が書かれている
- **WHEN** `plugins/dev-workflow/references/workflow-execution.md` を読む
- **THEN** Review・Build・Verify の 3 フェーズ、Build Contract、品質 100% と完成度 80% のしきい値、`schema` によるレポートの構造化が記載されている

#### Scenario: workflow-authoring を正本として指す
- **WHEN** 同ファイルを読む
- **THEN** `workflow-authoring` スキルがスクリプトの書き方の正本であると明記され、`/lr:e`・`longrun:exec`・`plan.md` の文字列は無い

#### Scenario: トリップワイヤーと develop がこのファイルを乗り換え先として指す
- **WHEN** `plugins/dev-workflow/templates/escalation-tripwires.md` と `plugins/dev-workflow/skills/develop/SKILL.md` を読む
- **THEN** 乗り換え先の 1 つとして「ネイティブ Workflow 実行（`references/workflow-execution.md`）」が示され、`/lr:e` は現れない
