# Proposal

## Why

develop の仕様化経路は、変更のたびに openspec の変更フォルダ（proposal・design・tasks・既存要件の書き写しを含む delta spec）を書き、archive で本体の仕様へ写す。2026-11-05〜12-05 の実測では、OpenSpec に触れた応答が全消費の 15.2%、変更フォルダに書いた文字の 87% が書き写しと使い捨ての文書、マージした差分の追加行の 38% が `openspec/` 配下で、本体の仕様は 405 万バイトに膨らんで通読できない（記録先 oratta/claude-harness#1977、親エピック #1980）。実装前にシナリオで設計を確かめる工程は残したまま、あとに残すものを「次に作業する人が少ない量で把握できる短い決まり」とテストだけにする。

## What Changes

- 新しい流れ（以下「シナリオの流れ」）を足す。作業役 W は変わるシナリオと `変えるテスト:` の行だけを記録先のコメント（1 行目 `仕様シナリオ`）に書き、`openspec/changes/` にファイルを作らない。仕様レビュー R1 はそのコメントを読む。実装はシナリオをテストにする。仕上げは領域ごとの紙に決まりを数行足し、`openspec archive` を実行しない
- どちらの流れかを記録先とリポジトリの状態から決めるスクリプト `scripts/spec-flow.sh` を足す。記録先に `通し方: シナリオ` の行の無い `仕様化判断: する` が既にある変更と、地図（`specs/index.md`）の無いリポジトリは、いままでの流れ（変更フォルダと archive）のまま進む
- シナリオの流れの判断は、`仕様化判断: する` のコメントの 2 行目以降に `通し方: シナリオ` の行を置いて記録する（既存の `通し方: 文言合わせ` / `通し方: 軽い` と同じ置き場）
- 残す文書を 3 層にする: 地図（`specs/index.md`。200 行以内）→ 領域ごとの紙（`specs/<領域>.md`。200 行以内）→ コード・テスト・手順書。地図と紙の形を確かめる `scripts/spec-sheets-lint.sh` を足し、`scripts/lint.sh` から走らせる
- 既存のテストの書き換えと `変えるテスト:` の行を突き合わせる `scripts/changed-tests-check.py` を足す。pr-review-gate は、シナリオの流れの PR でこれが 0 以外で終わったら、レビュアーを起こさず W へ戻す
- pr-review-gate の合格判定（`stages/pass.md` の整合表・`spec-touch-check.sh`・仕様宣言の形）は、シナリオの流れの PR で `openspec/` の差分が無いことを不合格の理由にしない
- マージを止める指摘の根拠として引用してよい原文に、記録先の `仕様シナリオ` のコメントと領域ごとの紙を足す（ゲートの仕分けとレビュアーへの指示書の両方）
- `openspec/specs/README.md` に、シナリオの流れの変更からは更新しないことと、正は領域ごとの紙とテストであることを書く
- いままでの流れの手順は消さない（進行中の PR がなくなってから別の issue で消す）。既存の仕様・既存のテストも消さない（#1979 の範囲）

## Capabilities

### New Capabilities

- `dev-workflow-scenario-flow`: シナリオの流れ（流れの選び方・記録の行の書式・地図と紙の形・既存テストの書き換えの突き合わせ・ゲートでの扱い・既存の仕様との関係）

### Modified Capabilities

なし。既存の `dev-workflow-develop`・`dev-workflow-spec-review`・`dev-workflow-pr-review-gate` の要件は書き換えず、新しい capability の要件「シナリオの流れには既存の openspec 前提の要件を当てない」で当てる範囲を外す（理由は design.md の D7）。

## Impact

- 手順書: `plugins/dev-workflow/skills/develop/SKILL.md`・`references/spec-decision.md`・`references/roles/worker/{spec,implement,finish}.md`・`references/roles/spec-reviewer.md`・`references/roles/gate-runner.md`・`references/light-path.md`、`plugins/dev-workflow/skills/pr-review-gate/{declarations.md,stages/prepare.md,stages/prepare-scenario.md（新規）,stages/pass.md,stages/triage.md,stages/reviewer-brief.md}`（pr-review-gate は auto-merge の MERGE_CONDITION に当たるので、この PR は人のマージになる）
- スクリプト: `plugins/dev-workflow/scripts/spec-flow.sh`（新規）・`changed-tests-check.py`（新規）・`spec-sheets-lint.sh`（新規）・`spec-touch-check.sh`（オプション追加）・`scripts/lint.sh`（lint の呼び出し追加）
- 文書: `specs/index.md`（新規。地図）・`specs/dev-workflow-spec-flow.md`（新規。この変更で触る領域の紙）・`openspec/specs/README.md`（新規）・`plugins/dev-workflow/changes/1977.md`
- テスト: `plugins/dev-workflow/tests/` に bats を足す
- 他のリポジトリ: 地図が無いので挙動は変わらない
