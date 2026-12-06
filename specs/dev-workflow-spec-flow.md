# dev-workflow の仕様の流れ

## 目的

develop と pr-review-gate が、仕様をシナリオで確かめて地図・紙とテストだけを残す「シナリオの流れ」と、openspec の変更フォルダで進める「いままでの流れ」を取り違えずに使い分けるための決まり。

## 壊してはいけない決まり

- 記録先に `通し方: シナリオ` の行の無い `仕様化判断: する` が 1 件でもあれば、流れはいままでの流れのまま変わらない。テスト: plugins/dev-workflow/tests/spec-flow.bats「spec-flow: an existing plain 'yes' decision keeps the openspec flow」
- 地図 `specs/index.md` の無いリポジトリは、いままでの流れになる。テスト: plugins/dev-workflow/tests/spec-flow.bats「spec-flow: a repository without the map stays on the openspec flow」
- 判断がまだ無く地図があるか、判断がすべて `通し方: シナリオ` の行を持つときだけ、シナリオの流れになる。テスト: plugins/dev-workflow/tests/spec-flow.bats「spec-flow: no decision and a map gives the scenario flow」 テスト: plugins/dev-workflow/tests/spec-flow.bats「spec-flow: only scenario decisions give the scenario flow」
- `通し方: シナリオ` の行は行全体の一致でだけ数える。テスト: plugins/dev-workflow/tests/spec-flow.bats「spec-flow: the scenario line must match the whole line」
- シナリオの流れの判断の記録は `通し方: シナリオ` の行と `仕様シナリオ` のコメント（`変えるテスト:` の行を含む）で表す。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: spec-reviewer.md decision contract has the scenario lines」 テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: worker/spec.md has the changed-test line format and the common part」
- 既存のテストの書き換え・削除が `変えるテスト:` の行に無ければ、突き合わせは漏れを出して 1 で終わる。テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: rewriting a bats test without the line reports it and exits 1」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a line outside any test is reported as the common part」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a python test function is named by its def」
- 書き換えが `変えるテスト:` の行にあるか、テストを足すだけなら、突き合わせは 0 で終わる。テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: the same rewrite with the line passes」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: adding a test only passes」
- 突き合わせは差分の書き方（`-- ` で始まる行・binary 属性・textconv・非 ASCII のパス）で書き換えを見落とさない。テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a deleted line starting with '-- ' is not read as a file header」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a binary attribute does not hide the rewrite」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a textconv driver does not hide the rewrite」
- ゲートは、シナリオの流れの PR で突き合わせが漏れを出したらレビュアーを起こさず failed にし、その failed を周に数えない。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: prepare-scenario.md fails without starting reviewers and does not count a round」 テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: gate-runner.md does not count the missing-line failed as a round」
- シナリオの流れの PR は `openspec/` の差分が無いことで落とさず、仕様レビューの APPROVE と今の HEAD の突き合わせの一致で合格を決める。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: pass.md consistency table has the scenario row」 テスト: plugins/dev-workflow/tests/spec-touch-check.bats「--flow scenario: no exit 2 and reports SPEC_FLOW and SHEET_DIFF=no」
- `--flow` を付けない規範パスの確かめ方は、いままでと同じ結果を返す。テスト: plugins/dev-workflow/tests/spec-touch-check.bats「--flow omitted: same as before (OPENSPEC_DIFF=no and exit 2)」
- シナリオの流れの仕上げは `openspec archive` をせず、決まりを紙に足す。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: finish.md adds rules to the sheet and does not archive」
- 地図と紙はそれぞれ 200 行以内で、地図は実在する紙をすべて指し、紙は 4 つの節を持つ。テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a sheet over 200 lines fails」 テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a sheet the map does not point to fails」 テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a sheet missing one of the four sections fails」
- 紙の決まりは、実在するテストを 1 つ以上指す。テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a rule without a test reference fails」 テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a rule pointing at a missing test name fails」
- 地図と紙の検査は、フィルタの無い `scripts/lint.sh` から走り、違反を終了コードに反映する。テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: lint.sh runs it without a filter and reflects its failure」

## 守らないもの

- `openspec/specs/` にある既存の仕様（いままでの流れの変更が更新する。紙への移し替えは #1979 の範囲）
- シナリオそのもの・決めた経緯・実装の説明（記録先のコメントと PR に残す）
- テストファイル以外（fixture・helper・手順書）の書き換えの突き合わせ（R1 と G のレビューで見る）

## 入口

- plugins/dev-workflow/skills/develop/references/spec-decision.md（Step B の「仕様化するがシナリオで通す（シナリオの流れ）」）
- plugins/dev-workflow/scripts/spec-flow.sh
- plugins/dev-workflow/scripts/changed-tests-check.py
- plugins/dev-workflow/scripts/spec-sheets-lint.sh
- plugins/dev-workflow/skills/pr-review-gate/stages/prepare-scenario.md
