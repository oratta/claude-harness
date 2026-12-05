## 1. 流れの決め方（spec-flow.sh）

- [ ] 1.1 `plugins/dev-workflow/tests/spec-flow.bats` を先に書く（design D1 の 4 つの場合: `通し方:` の無い `仕様化判断: する` がある → `FLOW=openspec` `REASON=既存の判断`／地図なし → `openspec` `地図なし`／判断なし＋地図あり → `scenario` `判断なし`／`通し方: シナリオ` の判断だけ → `scenario` `シナリオの判断`、引数不足は終了コード 1）。`SPEC_FLOW_COMMENTS_FILE` と `SPEC_FLOW_ROOT` で `gh` と実リポジトリを使わない。確かめ方: 実装前に bats が落ちる。触る範囲: plugins/dev-workflow/tests/spec-flow.bats（新規）
- [ ] 1.2 `plugins/dev-workflow/scripts/spec-flow.sh <owner/repo> <記録先番号>` を design D1 どおりに書く（コメントは `gh api --paginate --slurp` で全ページ取得）。確かめ方: `bats plugins/dev-workflow/tests/spec-flow.bats` が exit 0、`shellcheck` が通る。触る範囲: plugins/dev-workflow/scripts/spec-flow.sh（新規）

## 2. 既存テストの書き換えの突き合わせ（changed-tests-check.py）

- [ ] 2.1 `plugins/dev-workflow/tests/changed-tests-check.bats` を先に書く。`$BATS_TMPDIR` に一時 git リポジトリを作り、spec の「既存のテストの書き換えを変えるテストの行と突き合わせる」の 5 シナリオ（行が無い → `漏れ:` と 1／行があれば `一致` と 0／追加だけ → 0／テストの外の行 → `共通部分`／python の `def test_…`）と、ファイル削除・リネーム（旧ファイルの全テストを拾う）・引数不足で 2 を確かめる。`--scenario-file` を使い `gh` を呼ばない。確かめ方: 実装前に bats が落ちる。触る範囲: plugins/dev-workflow/tests/changed-tests-check.bats（新規）
- [ ] 2.2 `plugins/dev-workflow/scripts/changed-tests-check.py` を design D6 どおりに書く（`--base` `--head` と `--repo`＋`--record` か `--scenario-file`。記録先は最新の `仕様シナリオ` のコメントを全ページから取る）。冒頭のコメントに守備範囲（入力・拾う誤り・通すもの）を書く。確かめ方: `bats plugins/dev-workflow/tests/changed-tests-check.bats` が exit 0。触る範囲: plugins/dev-workflow/scripts/changed-tests-check.py（新規）

## 3. 地図と紙と lint

- [ ] 3.1 `plugins/dev-workflow/tests/spec-sheets-lint.bats` を先に書く（spec の「地図と紙の形を lint で確かめる」の 6 シナリオ。一時ディレクトリに地図と紙を作る。`lint.sh から走る` は `scripts/lint.sh` の本文に `spec-sheets-lint.sh` の呼び出しがあることを確かめる）。確かめ方: 実装前に bats が落ちる。触る範囲: plugins/dev-workflow/tests/spec-sheets-lint.bats（新規）
- [ ] 3.2 `plugins/dev-workflow/scripts/spec-sheets-lint.sh [<リポジトリの根>]` を design D5 どおりに書き、`scripts/lint.sh` が引数（フィルタ）の無いときだけ最後に走らせて終了コードに反映するようにする。確かめ方: `bats plugins/dev-workflow/tests/spec-sheets-lint.bats` が exit 0、`bash scripts/lint.sh` が exit 0。触る範囲: plugins/dev-workflow/scripts/spec-sheets-lint.sh（新規）、scripts/lint.sh:118-147（末尾の集計と終了コード）
- [ ] 3.3 地図 `specs/index.md` と紙 `specs/dev-workflow-spec-flow.md` を作る。紙の `## 壊してはいけない決まり` は、この変更で足す決まり（流れの選び方・`通し方: シナリオ`・`仕様シナリオ` のコメント・`変えるテスト:` の行・突き合わせ・地図と紙の形）だけを、1 から 3 と 4・5 のテストを `テスト: <パス>「<テスト名>」` で指して書く（既存の仕様は移さない。#1979 の範囲）。確かめ方: `bash plugins/dev-workflow/scripts/spec-sheets-lint.sh` が exit 0（4・5 のテストを書いたあとにもう一度走らせる）。触る範囲: specs/index.md（新規）、specs/dev-workflow-spec-flow.md（新規）
- [ ] 3.4 `openspec/specs/README.md` に、シナリオの流れの変更からは更新しないこと・正は領域ごとの紙とテストであること・優先の要件（`dev-workflow-scenario-flow` の「シナリオの流れには既存の openspec 前提の要件を当てない」）の場所を書く。確かめ方: 5.1 の bats の README の場合が通る。触る範囲: openspec/specs/README.md（新規）

## 4. develop の手順書（W・R1・本体）

- [ ] 4.1 `plugins/dev-workflow/tests/scenario-flow.bats` を先に書き、spec の手順書の文言のシナリオ（通し方の行の書き方・変更フォルダを作らない・全文を投稿し直す・`変えるテスト:` の書式・R1 の入力と観点 7・実装でシナリオをテストにする・仕上げで紙に足し archive しない・突き合わせの守備範囲・本体が W を `段: spec` で再開）を、該当ファイルに要の語句があるかで確かめる。確かめ方: 実装前に落ちる。触る範囲: plugins/dev-workflow/tests/scenario-flow.bats（新規）
- [ ] 4.2 `references/spec-decision.md` Step B にシナリオの流れの小節（`spec-flow.sh` で流れを決める・`通し方: シナリオ` の記録・文言合わせと同時に置かない）を足し、`references/roles/spec-reviewer.md` の判断記録の契約の表に `通し方: シナリオ` と `仕様シナリオ` の行を足し、レビュアーへの入力と観点にシナリオの流れの入力（design D4）と観点 7 を足す。確かめ方: 4.1 の該当する場合が通る。触る範囲: plugins/dev-workflow/skills/develop/references/spec-decision.md:7-58（Step B）、plugins/dev-workflow/skills/develop/references/roles/spec-reviewer.md:15-28（判断記録の契約）、:37-60（レビュアーへの入力・レビュー観点）
- [ ] 4.3 `references/roles/worker/spec.md` に、判断の投稿前に `spec-flow.sh` を走らせることと、シナリオの流れの (1) の終わり（`仕様シナリオ` のコメントの書式・`変えるテスト:` / `足す決まり:` / `決めたこと:` の行・`openspec new change` をしない・作業項目と `触る範囲:` は return に書く・直すときは全文を投稿し直す・ゲートから戻されたとき）を足す。確かめ方: 4.1 の該当する場合が通る。触る範囲: plugins/dev-workflow/skills/develop/references/roles/worker/spec.md:36-63（仕様化判断と記録）、:79-87（仕様化する場合）
- [ ] 4.4 `references/roles/worker/implement.md` にシナリオの流れの実装（シナリオをテストにする・`openspec validate` を走らせない・`変えるテスト:` に無い既存テストを書き換えない）を、`worker/finish.md` にシナリオの流れの仕上げ（`openspec archive` をしない・`足す決まり:` を紙に書いて `spec-sheets-lint.sh` を通す・仕様宣言はシナリオの形）を足す。確かめ方: 4.1 の該当する場合が通る。触る範囲: plugins/dev-workflow/skills/develop/references/roles/worker/implement.md:5-12、:38-46（return）、plugins/dev-workflow/skills/develop/references/roles/worker/finish.md:5-13
- [ ] 4.5 `skills/develop/SKILL.md` の 1 ループに、本体が `spec-flow.sh` で流れを確かめて R1 にシナリオの流れの入力を渡すこと・(3a)(3b) の指示が変わること・G が `原因: 変えるテストの記録漏れ` で返したら W を `段: spec` で再開し、R1 の差分レビューのあと G をゲートの開始として起こすことを足し、`references/roles/gate-runner.md` の return の表にその `原因:` の行を足す。確かめ方: 4.1 の該当する場合が通る。触る範囲: plugins/dev-workflow/skills/develop/SKILL.md:111-160（1 ループ）、plugins/dev-workflow/skills/develop/references/roles/gate-runner.md:38-64（return の書式）

## 5. pr-review-gate（ゲート・合格判定・引用元）

- [ ] 5.1 `scenario-flow.bats` に pr-review-gate 側の場合（prepare の入口の行と `prepare-scenario.md` の `変えるテストの確認:` の書式とレビュアーを起こさない旨・pass.md の整合表のシナリオの行・declarations.md の 4 つ目の形・triage.md と reviewer-brief.md の引用元・README）を足し、`plugins/dev-workflow/tests/spec-touch-check.bats` に `--flow scenario` で `SPEC_FLOW=scenario` `SHEET_DIFF=yes|no` を出し 2 を返さない場合と、`--flow` 省略で今と同じ場合を足す（既存のテストは変えず、行を足すだけ）。確かめ方: 実装前に足した場合が落ちる。触る範囲: plugins/dev-workflow/tests/scenario-flow.bats、plugins/dev-workflow/tests/spec-touch-check.bats（末尾に追記）
- [ ] 5.2 `stages/prepare.md` の手順 1 に 7（入口の 1 行）を足し、`stages/prepare-scenario.md` に design D8 の突き合わせ（`spec-flow.sh` が `scenario` のときだけ・PR コメントの書式・0/1/2 の動き・failed は周に数えない）を書く。確かめ方: 5.1 の該当する場合が通る。触る範囲: plugins/dev-workflow/skills/pr-review-gate/stages/prepare.md:17-46（手順 1）、plugins/dev-workflow/skills/pr-review-gate/stages/prepare-scenario.md（新規）
- [ ] 5.3 `spec-touch-check.sh` に `--flow scenario|openspec` を足し、`stages/pass.md` の整合表にシナリオの行を足して `spec-flow.sh` の結果を `--flow` に渡し、`declarations.md` 3-b に仕様宣言の 4 つ目の形を足す。確かめ方: `bats plugins/dev-workflow/tests/spec-touch-check.bats` と 5.1 の該当する場合が通る。触る範囲: plugins/dev-workflow/scripts/spec-touch-check.sh:1-69、plugins/dev-workflow/skills/pr-review-gate/stages/pass.md:103-130（仕様宣言の照合と整合表）、plugins/dev-workflow/skills/pr-review-gate/declarations.md:75-107（3-b）
- [ ] 5.4 `stages/triage.md` の全周共通の判定と仕分け表の順 2、`stages/reviewer-brief.md` の根拠の欄と受け入れ条件の要否・深刻度の表に、引用元として最新の `仕様シナリオ` のコメントのシナリオと、PR が触れる領域の紙の `## 壊してはいけない決まり` を足す（既存の引用元は消さない）。確かめ方: 5.1 の該当する場合が通る。触る範囲: plugins/dev-workflow/skills/pr-review-gate/stages/triage.md:15-32、plugins/dev-workflow/skills/pr-review-gate/stages/reviewer-brief.md:45-60

## 6. 記録と計測

- [ ] 6.1 design D11 の手順で 2026-11-05〜2026-12-05 の「既存の `openspec/specs/` の引用を根拠にマージを止めた指摘」を数え、件数・内訳・該当コメントの URL・数え方の限界を記録先 #1977 にコメントする。確かめ方: そのコメントの URL を (3a) の return に書く。触る範囲: なし（記録先のコメントだけ）
- [ ] 6.2 `plugins/dev-workflow/changes/1977.md` に変更の記録（何を足したか・いままでの流れは残すこと・地図を消せば戻ること・6.1 の件数）を書く。確かめ方: ファイルがある。触る範囲: plugins/dev-workflow/changes/1977.md（新規）

## 7. 統合確認

- [ ] 7.1 `bash plugins/dev-workflow/scripts/spec-sheets-lint.sh`・`bash scripts/lint.sh`・この変更で足した・変えた bats（spec-flow・changed-tests-check・spec-sheets-lint・scenario-flow・spec-touch-check）と、変えた手順書のパスかファイル名を含むテストファイルを走らせ、すべて exit 0 にする。`openspec validate scenario-spec-flow --type change --strict` も exit 0。確かめ方: 各コマンドの exit code を (3a) の return に書く。触る範囲: なし（検査だけ）

## Workflow follow-up

- この変更自身はいままでの流れで通すので、(3b) で `openspec archive scenario-spec-flow --yes` を行う
- pr-review-gate の配下を変えるので、auto-merge の対象外で人のマージになる
