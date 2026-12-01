# Tasks

行番号は仕様づくりの時点の値。`epic-dispatch.sh` は `plugins/dev-workflow/scripts/`、手順書は `plugins/dev-workflow/skills/develop/references/` の下。

## 1. 重なりの判定（launch）

- [ ] 1.1 既存の launch テストの gh スタブに、issue ごとに別のパスを持つ本文の既定応答を足し、本体を変える前の `bats plugins/dev-workflow/tests/epic-dispatch.bats` が exit 0 のままなのを確かめる。触る範囲: plugins/dev-workflow/tests/epic-dispatch.bats:36-112、plugins/dev-workflow/tests/epic-dispatch.bats:425-480
- [ ] 1.2 呼び出し順のテスト（745 行の launch の記録の照合）に子ごとの `gh api … --jq .body` を足し、ADDED の launch の要件と epic-state の Scenario のテストを先に書き、新しいテストが失敗するのを確かめる（受け入れ条件の 7 つを含む）。触る範囲: plugins/dev-workflow/tests/epic-dispatch.bats:745-776、plugins/dev-workflow/tests/epic-dispatch.bats:1495-1660
- [ ] 1.3 欄の読み取り（jq）とパスの比較を実装し、「欄から読む」「成分の並びで比べる」の Scenario のテストが通るのを確かめる。触る範囲: plugins/dev-workflow/scripts/epic-dispatch.sh:439-451
- [ ] 1.4 重なりの相手（止まった子を含む）の予定と差分の収集、並列どうしの重なりの stderr を実装し、枠の数えの既存テストと「差分」「並列の子どうし」のテストが通るのを確かめる。触る範囲: plugins/dev-workflow/scripts/epic-dispatch.sh:866-889
- [ ] 1.5 空き枠の判定の前に重なりの判定・読めない子・直接の依存の免除を入れ、ワークツリーを作れた子を相手に加え、`bats plugins/dev-workflow/tests/epic-dispatch.bats` が exit 0 になるのを確かめる。触る範囲: plugins/dev-workflow/scripts/epic-dispatch.sh:891-1020
- [ ] 1.6 先頭コメントと `--help` の `deferred` の説明に理由の付いた行を足し、`--help` の既存テストが通るのを確かめる。触る範囲: plugins/dev-workflow/scripts/epic-dispatch.sh:54-85、plugins/dev-workflow/scripts/epic-dispatch.sh:305-320

## 2. 手順書と issueify

- [ ] 2.1 文書の検査（必須化・書き足し・並列の重なり・状態表・W の枠・issueify の見出し）を先に書き、失敗するのを確かめる。触る範囲: plugins/dev-workflow/tests/develop-skill.bats（末尾）、plugins/dev-workflow/tests/issueify-skill.bats（末尾）
- [ ] 2.2 `epic.md` の「子 issue」に欄の必須と実パスの書き方を足し、2.1 の該当テストが通るのを確かめる。触る範囲: plugins/dev-workflow/skills/develop/references/epic.md:14-18
- [ ] 2.3 `epic-loop.md` の状態表の規定・手順 1（書き足し・間接の依存を直接に張る・並列の重なり）・手順 2（後回しだけの報告と依存待ち）を直し、2.1 と `epic-dispatch.bats` の手順書テストが通るのを確かめる。触る範囲: plugins/dev-workflow/skills/develop/references/epic-loop.md:40、plugins/dev-workflow/skills/develop/references/epic-loop.md:73-79
- [ ] 2.4 `epic-worker-slots.md` に同じ判定（予定の取り先を含む）を書き、`epic-subagent.md` から指し、2.1 の該当テストが通るのを確かめる。触る範囲: plugins/dev-workflow/skills/develop/references/epic-worker-slots.md:1-5、plugins/dev-workflow/skills/develop/references/epic-subagent.md:5
- [ ] 2.5 issueify の「触るファイル・関数」に見出しの書式とエピックの子での必須を足し、`bats plugins/dev-workflow/tests/issueify-skill.bats` が exit 0 になるのを確かめる。触る範囲: plugins/dev-workflow/skills/issueify/SKILL.md:40-56
- [ ] 2.6 場面別の予算を実測に合わせて更新し、`bats tests/develop-epic-scene-budget.bats` が exit 0 になるのを確かめる（理由を PR 本文に書く）。触る範囲: tests/develop-epic-scene-budget.txt:1-11
- [ ] 2.7 変更の記録を書き、記録の検査が通るのを確かめる。触る範囲: plugins/dev-workflow/changes/1877.md（新規）

## 3. 全体の確認

- [ ] 3.1 `./scripts/test.sh` と `./scripts/lint.sh` が exit 0、`openspec validate defer-overlapping-children --type change --strict` が valid なのを確かめる。触る範囲: なし
