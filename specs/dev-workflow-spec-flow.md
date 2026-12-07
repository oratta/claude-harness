# dev-workflow の仕様の流れ

## 目的

develop と pr-review-gate が、仕様化判断が「する」の変更を、仕様をシナリオで確かめて地図・紙とテストだけを残す 1 つの流れで進めるための決まり。

## 壊してはいけない決まり

- 仕様化判断が「する」の変更は 1 つの流れで進み、openspec の変更フォルダを作らず、文言合わせの通し方も無い。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: spec-decision.md Step B has the scenario flow subsection」 テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: worker/spec.md does not create a change folder in the scenario flow」 テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: SKILL.md defines the scenario flow by the scenario line of a yes decision」
- 目次 `specs/index.md` の無いリポジトリは、`spec-setup.sh` で目次を作ってから「する」の流れに入り、目次があれば `spec-setup.sh` は何もしない。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: worker/spec.md runs spec-flow.sh before posting and writes the scenario line」 テスト: plugins/dev-workflow/tests/spec-setup.bats「spec-setup: an existing index is not changed」 テスト: plugins/dev-workflow/tests/spec-setup.bats「spec-setup: spec-decision.md says a repository without the index is set up first」
- ゲートの確認と合格の判定は、最新の仕様化判断の 1 行目が `仕様化判断: する` かどうかで同じ条件を使う。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: the changed-test check and the scenario pass row use the same condition」 テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: prepare-scenario.md enters only when the latest decision has the scenario line」
- 「する」の判断の記録は `仕様シナリオ` のコメント（`変えるテスト:` の行を含む）で表す。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: spec-reviewer.md decision contract has the scenario lines」 テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: worker/spec.md has the changed-test line format and the common part」
- 既存のテストの書き換え・削除が `変えるテスト:` の行に無ければ、突き合わせは漏れを出して 1 で終わる。テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: rewriting a bats test without the line reports it and exits 1」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a line outside any test is reported as the common part」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a python test function is named by its def」
- 書き換えが `変えるテスト:` の行にあるか、テストを足すだけなら、突き合わせは 0 で終わる。テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: the same rewrite with the line passes」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: adding a test only passes」
- 突き合わせは差分の書き方（`-- ` で始まる行・binary 属性・textconv・非 ASCII のパス）で書き換えを見落とさない。テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a deleted line starting with '-- ' is not read as a file header」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a binary attribute does not hide the rewrite」 テスト: plugins/dev-workflow/tests/changed-tests-check.bats「changed-tests-check: a textconv driver does not hide the rewrite」
- ゲートは、仕様化判断が「する」の PR で突き合わせが漏れを出したらレビュアーを起こさず failed にし、その failed を周に数えない。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: prepare-scenario.md fails without starting reviewers and does not count a round」 テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: gate-runner.md does not count the missing-line failed as a round」
- 仕様化判断が「する」の PR は `openspec/` の差分が無いことで落とさず、仕様レビューの APPROVE と今の HEAD の突き合わせの一致で合格を決める。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: pass.md consistency table has the scenario row」 テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: pass.md plain 'yes' row does not apply to a scenario PR」
- 規範パスの確かめ方は `SHEET_DIFF` を常に出し、`--flow` を渡すと 1 で終わる。`OPENSPEC_DIFF` と終了コード 2 は「しない」の照合のために残る。テスト: plugins/dev-workflow/tests/spec-touch-check.bats「--flow scenario: no exit 2 and reports SPEC_FLOW and SHEET_DIFF=no」 テスト: plugins/dev-workflow/tests/spec-touch-check.bats「--flow scenario: a change under specs/ reports SHEET_DIFF=yes」 テスト: plugins/dev-workflow/tests/spec-touch-check.bats「--flow omitted: same as before (OPENSPEC_DIFF=no and exit 2)」 テスト: plugins/dev-workflow/tests/spec-touch-check.bats「--flow with an unknown value -> exit 1」
- 「する」の流れの仕上げは `openspec archive` をせず、決まりを紙に足す。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: finish.md adds rules to the sheet and does not archive」
- ゲートが止める指摘の根拠にする引用元は、記録先の受け入れ条件・最新の `仕様シナリオ` のコメントのシナリオ・紙の `## 壊してはいけない決まり` で、存在しない change の delta spec や artifact を引用元に書かない。テスト: plugins/dev-workflow/tests/scenario-flow.bats「scenario-flow: triage-convergence.md counts the scenario and the sheet as citation sources」 テスト: plugins/dev-workflow/tests/pr-review-gate-skill.bats「end-of-round condition (#1486): the three guards are written」
- セットアップは、複数パッケージの形ではパッケージ、無ければソースのある最上位のディレクトリを分野にし、テスト・文書・設定を分野にせず、既存のファイルに触れず、同じ追跡されたファイルから同じ目次を作る。テスト: plugins/dev-workflow/tests/spec-setup.bats「spec-setup: a multi-package repository gets one area per package」 テスト: plugins/dev-workflow/tests/spec-setup.bats「spec-setup: a repository without packages gets one area per top-level source directory」 テスト: plugins/dev-workflow/tests/spec-setup.bats「spec-setup: test, doc and config directories never become areas (case-insensitive)」 テスト: plugins/dev-workflow/tests/spec-setup.bats「spec-setup: existing files are left as they are and not pointed to」 テスト: plugins/dev-workflow/tests/spec-setup.bats「spec-setup: the same files give the same index byte for byte」
- 仕様書の名前は入口のファイルから `spec-setup.sh --name` が決め、同じ入口を `## 入口` に持つ紙が 2 枚あると形の検査が落ちる。テスト: plugins/dev-workflow/tests/spec-setup.bats「spec-setup: --name derives the feature from the entry file name」 テスト: plugins/dev-workflow/tests/spec-setup.bats「spec-setup: --name gives the sheet and the area line, then the lint passes after adding them」 テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: two sheets with the same entry file fail」
- 形の検査は、1 行目が `# 仕様の目次` の 2 段の目次と `仕様書はまだない` の行を受け付け、2 段の目次では `<分野>-` で始まらない手書きの紙を検査しない。テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a two-level index with sheets and a no-sheet line passes」 テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a two-level index ignores hand-written sheets not named after an area」 テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a two-level index still checks unpointed sheets named after an area」
- 地図と紙はそれぞれ 200 行以内で、地図は実在する紙をすべて指し、紙は 4 つの節を持つ。テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a sheet over 200 lines fails」 テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a sheet the map does not point to fails」 テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a sheet missing one of the four sections fails」
- 紙の決まりは、実在するテストを 1 つ以上指す。テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a rule without a test reference fails」 テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: a rule pointing at a missing test name fails」
- 地図と紙の検査は、フィルタの無い `scripts/lint.sh` から走り、違反を終了コードに反映する。テスト: plugins/dev-workflow/tests/spec-sheets-lint.bats「spec-sheets-lint: lint.sh runs it without a filter and reflects its failure」
- 常時注入の文・全員に配るルール・ほかのプラグインは、openspec のコマンド（`/opsx:*`）を前提にしない（履歴の記録は除く）。PR 運用の自律実行の合図は「作業完了（テスト・lint 済み」で、ルールと参照文書と索引が同じ語句を持つ。テスト: tests/shipped-text-no-openspec-commands.bats「shipped text does not point at openspec commands」 テスト: tests/shipped-text-no-openspec-commands.bats「PR operation signal is the same in the rule, the reference and the rules index」

## 守らないもの

- `openspec/specs/` にある既存の仕様（この流れでは更新しない。紙への移し替えは #1979 の範囲）
- シナリオそのもの・決めた経緯・実装の説明（記録先のコメントと PR に残す）
- テストファイル以外（fixture・helper・手順書）の書き換えの突き合わせ（R1 と G のレビューで見る）

## 入口

- plugins/dev-workflow/skills/develop/references/spec-decision.md（Step B の「仕様化する（仕様シナリオで通す）」）
- plugins/dev-workflow/scripts/changed-tests-check.py
- plugins/dev-workflow/scripts/spec-sheets-lint.sh
- plugins/dev-workflow/scripts/spec-setup.sh
- plugins/dev-workflow/skills/pr-review-gate/stages/prepare-scenario.md
