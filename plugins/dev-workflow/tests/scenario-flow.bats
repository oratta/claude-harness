#!/usr/bin/env bats
#
# シナリオの流れ（issue #1977）— develop と pr-review-gate の手順書に、シナリオの流れの要の語句があること。
# spec: dev-workflow-scenario-flow

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REPO_ROOT="$(cd "$PLUGIN_DIR/../.." && pwd)"
  DEV="$PLUGIN_DIR/skills/develop"
  REF="$DEV/references"
  GATE="$PLUGIN_DIR/skills/pr-review-gate"
}

has() { grep -qF -- "$2" "$1" || { echo "missing in $1: $2"; return 1; }; }

# <file> <始まりの行の正規表現> <終わりの行の正規表現>: 始まりの行から、終わりの行の手前までを出す
section() {
  awk -v s="$2" -v e="$3" 'f && $0 ~ e {exit} $0 ~ s {f=1} f' "$1"
}

sec_has() { printf '%s\n' "$1" | grep -qF -- "$2" || { echo "missing in section: $2"; return 1; }; }

# 軽い通し方から戻るときの節に、流れを決めるスクリプトと行の読み替えの文が無いこと
no_flow_rule() {
  for k in 'spec-flow.sh' '通し方: シナリオ' '`通し方: 軽い` と `通し方: 文言合わせ` の行の無い' '読み替える'; do
    if printf '%s\n' "$1" | grep -qF -- "$k"; then echo "section still has: $k"; return 1; fi
  done
}

# --- develop: 判断の記録 ---

@test "scenario-flow: worker/spec.md runs spec-flow.sh before posting and writes the scenario line" {
  f="$REF/roles/worker/spec.md"
  # 「する」なら spec-setup.sh を判断の投稿の前に走らせる。spec-flow.sh とシナリオの行は無い
  has "$f" 'spec-setup.sh'
  has "$f" '判断を投稿する前に'
  if grep -qF 'spec-flow.sh' "$f"; then echo "worker/spec.md still runs spec-flow.sh"; return 1; fi
  if grep -qF '通し方: シナリオ' "$f"; then echo "worker/spec.md still writes the scenario line"; return 1; fi
  if grep -qF 'openspec --version' "$f"; then echo "worker/spec.md still checks openspec --version"; return 1; fi
}

@test "scenario-flow: spec-reviewer.md decision contract has the scenario lines" {
  t=$(section "$REF/roles/spec-reviewer.md" '^## 判断記録の契約' '^## [^判]')
  sec_has "$t" '`^仕様シナリオ$`'
  if printf '%s\n' "$t" | grep -qF '通し方: シナリオ'; then echo "contract still has the scenario line"; return 1; fi
  if printf '%s\n' "$t" | grep -qF '文言合わせ'; then echo "contract still has the wording-sync line"; return 1; fi
  if printf '%s\n' "$t" | grep -qF 'spec-flow.sh'; then echo "contract still names spec-flow.sh"; return 1; fi
}

@test "scenario-flow: spec-decision.md Step B has the scenario flow subsection" {
  f="$REF/spec-decision.md"
  # 「する」は 1 つの流れで、シナリオ用の小節と文言合わせの小節は無い
  t=$(section "$f" '^### 仕様化する（' '^### ')
  sec_has "$t" '`仕様シナリオ`'
  sec_has "$t" 'spec-setup.sh'
  sec_has "$t" '`specs/<分野>-<機能>.md`'
  for k in '### 仕様化するがシナリオで通す' '### 仕様化するが軽く通す' 'spec-flow.sh' '通し方: シナリオ' '通し方: 文言合わせ' 'openspec new change'; do
    if grep -qF -- "$k" "$f"; then echo "spec-decision.md still has: $k"; return 1; fi
  done
}

# --- develop: シナリオの流れの (1) の終わり ---

@test "scenario-flow: worker/spec.md does not create a change folder in the scenario flow" {
  t=$(section "$REF/roles/worker/spec.md" '^## 仕様化する場合（[(]1[)] の終わり）' '^## [^仕]')
  sec_has "$t" '`openspec/changes/` にファイルを作らない'
  sec_has "$t" '1 行目が `仕様シナリオ`'
  sec_has "$t" '`触る範囲:`'
  sec_has "$t" 'return に書く'
}

@test "scenario-flow: worker/spec.md reposts the whole scenario when fixing" {
  t=$(section "$REF/roles/worker/spec.md" '^## 仕様化する場合（[(]1[)] の終わり）' '^## [^仕]')
  sec_has "$t" '直した全文を新しい `仕様シナリオ` のコメントとして投稿し直す'
  sec_has "$t" '照合は最新の 1 件'
}

@test "scenario-flow: worker/spec.md has the changed-test line format by file" {
  t=$(section "$REF/roles/worker/spec.md" '^## 仕様化する場合（[(]1[)] の終わり）' '^## [^仕]')
  sec_has "$t" '変えるテスト: <リポジトリ相対パス> — <振る舞いがどう変わるか>'
  sec_has "$t" '最初の `「` か ` — ` の手前まで'
  sec_has "$t" '`.md` は前者だけ'
  ! printf '%s\n' "$t" | grep -qF '共通部分' || return 1
  sec_has "$t" '足す決まり: <紙のパス> — <決まり>'
  sec_has "$t" '決めたこと:'
}

@test "scenario-flow: worker/spec.md handles the gate's return for a missing changed-test line" {
  t=$(section "$REF/roles/worker/spec.md" '^## 仕様化する場合（[(]1[)] の終わり）' '^## [^仕]')
  sec_has "$t" '`原因: 変えるテストの記録漏れ`'
}

@test "scenario-flow: spec-reviewer.md has the scenario inputs and viewpoint 7" {
  f="$REF/roles/spec-reviewer.md"
  has "$f" '最新の `仕様シナリオ` のコメント'
  has "$f" '書き換える前の本文'
  has "$f" '## レビュー観点（5 つ'
  has "$f" '5. **変えるテストの要否**'
  has "$f" '受け入れ条件から書き換えが必要と言えるか'
  has "$f" '既存との食い違いは探さない'
  for k in '7. **変えるテストの要否**' '6. **' '観点 2）と artifact の相互整合（観点 5）は当てない' 'シナリオの流れのとき'; do
    if grep -qF -- "$k" "$f"; then echo "spec-reviewer.md still has: $k"; return 1; fi
  done
}

# --- develop: 軽い通し方から戻るとき ---

@test "scenario-flow: light-path 'leaving midway' decides the flow and reads the line rule" {
  t=$(section "$REF/light-path.md" '^[*][*]途中で外れたとき[*][*]' '^[*][*]G の failed')
  [ -n "$t" ] || { echo "section not found"; return 1; }
  no_flow_rule "$t"
}

@test "scenario-flow: light-path 'G failed' decides the flow and reads the line rule" {
  t=$(section "$REF/light-path.md" '^[*][*]G の failed からの戻し方[*][*]' '^[*][*]CI 見張り')
  [ -n "$t" ] || { echo "section not found"; return 1; }
  no_flow_rule "$t"
}

@test "scenario-flow: light-path 'CI fix' decides the flow and reads the line rule" {
  t=$(section "$REF/light-path.md" '^[*][*]CI 見張りの fix からの戻し方[*][*]' '^([*][*]|## )')
  [ -n "$t" ] || { echo "section not found"; return 1; }
  no_flow_rule "$t"
}

@test "scenario-flow: worker/spec.md 'CI fix' pre-check decides the flow and reads the line rule" {
  t=$(section "$REF/roles/worker/spec.md" '^## CI fix から起きた場合の先行確認' '^## [^C]')
  [ -n "$t" ] || { echo "section not found"; return 1; }
  no_flow_rule "$t"
}

# --- develop: 実装と仕上げ ---

@test "scenario-flow: implement.md turns scenarios into tests and skips openspec validate" {
  f="$REF/roles/worker/implement.md"
  has "$f" 'シナリオをテストにしてから実装する'
  has "$f" '`openspec validate` を実行しない'
  has "$f" 'changed-tests-check.py'
  has "$f" '`変えるテスト:` の行に無い既存のテストを書き換えない'
  for k in '**シナリオの流れの場合**' '**文言合わせの通し方の場合**' 'openspec validate <change-name>' 'tasks.md'; do
    if grep -qF -- "$k" "$f"; then echo "implement.md still has: $k"; return 1; fi
  done
}

@test "scenario-flow: finish.md adds rules to the sheet and does not archive" {
  f="$REF/roles/worker/finish.md"
  has "$f" '紙に決まりを足す'
  has "$f" 'spec-sheets-lint.sh'
  has "$f" 'archive はしない（変更フォルダを作らず移さない）'
  has "$f" '仕様: シナリオの流れ — 紙'
  has "$f" '`specs/<分野>-<機能>.md`'
  for k in '**シナリオの流れの場合**' '<領域>' '文言合わせ' 'openspec archive <change-name>'; do
    if grep -qF -- "$k" "$f"; then echo "finish.md still has: $k"; return 1; fi
  done
}

# --- develop: 本体と G の戻し ---

@test "scenario-flow: SKILL.md resumes W at spec on a missing changed-test line" {
  f="$DEV/SKILL.md"
  if grep -qF 'spec-flow.sh' "$f"; then echo "SKILL.md still names spec-flow.sh"; return 1; fi
  has "$f" '`原因: 変えるテストの記録漏れ`'
  # 本文の (4) は 1 行に縮め、R1 が見る範囲と G の起こし方は参照文書にだけ置いた
  has "$REF/roles/spec-reviewer.md" '足した `変えるテスト:` の行だけ'
  has "$REF/roles/gate-runner.md" 'ゲートの開始として起こし'
}

@test "scenario-flow: SKILL.md defines the scenario flow by the scenario line of a yes decision" {
  line=$(grep -F '事前分類に当たれば R1 を起こし' "$DEV/SKILL.md")
  [ -n "$line" ] || { echo "no R1 line"; return 1; }
  sec_has "$line" '「する」'
  for k in '通し方: シナリオ' '通し方: 文言合わせ' 'FLOW=' 'openspec new change' 'openspec validate' 'openspec archive' 'openspec --version'; do
    if grep -qF -- "$k" "$DEV/SKILL.md"; then echo "SKILL.md still has: $k"; return 1; fi
  done
}

@test "scenario-flow: SKILL.md prerequisites limit the openspec CLI rule to FLOW=openspec" {
  # 節「前提」は消したので、frontmatter のあとの本文全体に openspec の CLI の決まりが無いことを見る
  t=$(awk 'n>=2 {print} /^---$/ {n++}' "$DEV/SKILL.md")
  [ -n "$t" ] || { echo "no body"; return 1; }
  for k in 'openspec' 'FLOW=' 'opsx'; do
    if printf '%s\n' "$t" | grep -qF -- "$k"; then echo "SKILL.md body still has: $k"; return 1; fi
  done
}

@test "scenario-flow: gate-runner.md returns the missing-line cause and resumes W at spec" {
  f="$REF/roles/gate-runner.md"
  has "$f" '`原因: 変えるテストの記録漏れ`'
  has "$f" '`段: spec`'
  grep -E '^\| *前提確認と重さ判定' "$f" | grep -qF 'failed（変えるテストの記録漏れ。'
}

@test "scenario-flow: gate-runner.md does not count the missing-line failed as a round" {
  f="$REF/roles/gate-runner.md"
  grep -F '周に数えない' "$f" | grep -qF '変えるテストの記録漏れ'
  grep -F 'W の修正後の再レビュー' "$f" | grep -qF '変えるテストの記録漏れ'
}

# --- pr-review-gate: 前提確認 ---

@test "scenario-flow: prepare.md has the entry line for the changed-test check" {
  f="$GATE/stages/prepare.md"
  has "$f" '`stages/prepare-scenario.md`'
  # 手順 1 の 6（軽い通し方の確認）は、行が無ければ手順 1 の 7 へ進む（7 を飛ばさない）
  grep -E '^6\. ' "$f" | grep -qF '手順 1 の 7 へ進む'
  # 手順 1 の 7 の入口は最新の仕様化判断の `通し方: シナリオ` の行で、spec-flow.sh の FLOW=scenario ではない
  line7=$(grep -E '^7\. ' "$f")
  sec_has "$line7" '最新の仕様化判断が `仕様化判断: する` の PR だけ'
  if printf '%s\n' "$line7" | grep -qF '通し方: シナリオ'; then echo "prepare.md step 7 still keys on the scenario line"; return 1; fi
  if printf '%s\n' "$line7" | grep -qF 'FLOW=scenario'; then echo "prepare.md step 7 still keys on FLOW=scenario"; return 1; fi
  grep -F 'G として動くとき' -A40 "$f" | grep -qF 'failed（変えるテストの記録漏れ）'
  grep -F 'W の修正後の再レビュー' "$f" | grep -qF '変えるテストの記録漏れ'
}

@test "scenario-flow: prepare-scenario.md fails without starting reviewers and does not count a round" {
  f="$GATE/stages/prepare-scenario.md"
  has "$f" 'changed-tests-check.py'
  has "$f" '`^変えるテストの確認: (一致|漏れあり)$`'
  has "$f" '対象 HEAD: <40 桁>'
  has "$f" 'レビュアーを起こさず'
  has "$f" 'agent-review:failed'
  has "$f" '`原因: 変えるテストの記録漏れ`'
  has "$f" '周に数えない'
  has "$f" '合格にも failed にもせず'
}

@test "scenario-flow: prepare-scenario.md enters only when the latest decision has the scenario line" {
  f="$GATE/stages/prepare-scenario.md"
  grep -E '^入口: ' "$f" | grep -qF '最新の仕様化判断が `仕様化判断: する` のときだけ'
  has "$f" "head -1 | grep -cx '仕様化判断: する'"
  if grep -qF '通し方: シナリオ' "$f"; then echo "prepare-scenario.md still keys on the scenario line"; return 1; fi
  if grep -qF 'FLOW=scenario' "$f"; then echo "prepare-scenario.md still keys on FLOW=scenario"; return 1; fi
}

@test "scenario-flow: the changed-test check and the scenario pass row use the same condition" {
  # 確認を走らせる範囲（prepare）と、合格に確認を求める範囲（pass の SCN）がそろっている
  has "$GATE/stages/pass.md" "SCN=\$(printf '%s\\n' \"\$DEC\" | head -1 | grep -cx '仕様化判断: する')"
  has "$GATE/stages/prepare-scenario.md" "SCN=\$(printf '%s\\n' \"\$DEC\" | head -1 | grep -cx '仕様化判断: する')"
}

@test "scenario-flow: prepare-scenario.md states the scope of the check" {
  f="$GATE/stages/prepare-scenario.md"
  has "$f" '想定する入力'
  has "$f" '拾いたい誤り'
  has "$f" '通ることを許す入力'
  has "$f" '塞ぎ切ることを完了条件にしない'
}

@test "scenario-flow: prepare-scenario.md copies the no-test-file line to the third line and reports misses by file" {
  f="$GATE/stages/prepare-scenario.md"
  has "$f" '`テストファイルなし（…）`'
  has "$f" '3 行目'
  has "$f" '`漏れ: <パス>`'
  if grep -qF '漏れ: <パス>「<テスト名>」' "$f"; then echo "prepare-scenario.md still reports misses by test name"; return 1; fi
}

@test "scenario-flow: prepare-scenario.md scope matches the file-level check" {
  t=$(awk '/守備範囲/{f=1} f && /^## /{exit} f' "$GATE/stages/prepare-scenario.md")
  sec_has "$t" 'cypress/e2e/login.cy.ts'
  sec_has "$t" '新しく拾うもの'
  sec_has "$t" 'latest'
  if printf '%s\n' "$t" | grep -qF 'bats と python'; then echo "scope still names bats and python"; return 1; fi
}

@test "scenario-flow: worker/implement.md lets the no-test-file output pass" {
  has "$REF/roles/worker/implement.md" '`テストファイルなし（…）`'
}

# --- pr-review-gate: 合格判定と宣言 ---

@test "scenario-flow: pass.md consistency table has the scenario row" {
  f="$GATE/stages/pass.md"
  rows=$(grep -E '^\| `仕様化判断: する`' "$f")
  [ "$(printf '%s\n' "$rows" | grep -c .)" -eq 1 ] || { echo "the yes row is not exactly one: $rows"; return 1; }
  sec_has "$rows" '`変えるテストの確認: 一致`'
  sec_has "$rows" 'APPROVE'
  sec_has "$rows" '理由つきの `省略`'
  sec_has "$rows" 'シナリオの形'
  sec_has "$rows" '`openspec/` の差分の有無は見ない'
  if printf '%s\n' "$rows" | grep -qF 'archive'; then echo "the yes row still asks for archive"; return 1; fi
  if grep -qF -- '--flow' "$f"; then echo "pass.md still passes --flow"; return 1; fi
  grep -F '`仕様レビュー: 省略`' "$f" | grep -F '`理由:`' | grep -qF 'MERGE_CONDITION'
}

@test "scenario-flow: pass.md plain 'yes' row does not apply to a scenario PR" {
  f="$GATE/stages/pass.md"
  for k in '（`通し方:` の行なし）' '通し方: シナリオ' '通し方: 文言合わせ' 'pass-wording' '未 archive'; do
    if grep -qF -- "$k" "$f"; then echo "pass.md still has: $k"; return 1; fi
  done
}

@test "scenario-flow: pass.md reads the latest of APPROVE, REQUEST_CHANGES and skip with one jq" {
  line=$(grep -F 'APPROVE|REQUEST_CHANGES|省略' "$GATE/stages/pass.md" | grep -F "jq -r '")
  [ "$(printf '%s\n' "$line" | grep -c .)" -eq 1 ] || { echo "not exactly one jq line: $line"; return 1; }
  prog=$(printf '%s\n' "$line" | sed -E "s/.*jq -r '([^']*)'.*/\1/")
  [ -n "$prog" ] && [ "$prog" != "$line" ]
  # (a) 理由つきの省略だけ
  run jq -r "$prog" <<<'[[{"body":"仕様レビュー: 省略\n理由: x"}]]'
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "仕様レビュー: 省略" ]
  [ "$(printf '%s\n' "$output" | sed -n 2p)" = "理由: x" ]
  # (b) 古い APPROVE のあとの理由の無い省略は、省略が返る（古い APPROVE は返らない）
  run jq -r "$prog" <<<'[[{"body":"仕様レビュー: APPROVE"}],[{"body":"仕様レビュー: 省略"}]]'
  [ "$status" -eq 0 ]
  [ "$output" = "仕様レビュー: 省略" ]
  # (c) 省略のあとの REQUEST_CHANGES
  run jq -r "$prog" <<<'[[{"body":"仕様レビュー: 省略\n理由: x"},{"body":"仕様レビュー: REQUEST_CHANGES\n直す点"}]]'
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "仕様レビュー: REQUEST_CHANGES" ]
  # (d) コメントなし
  run jq -r "$prog" <<<'[[]]'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "scenario-flow: declarations.md and finish.md accept the skip in the scenario declaration" {
  grep -qF '仕様レビュー: <APPROVE | 省略>（' "$GATE/declarations.md"
  grep -qF '仕様レビュー: <APPROVE | 省略>（' "$REF/roles/worker/finish.md"
}

@test "scenario-flow: pass.md states the scope of the scenario pass check" {
  t=$(section "$GATE/stages/pass.md" '^[*][*]シナリオの流れの合格判定の守備範囲[*][*]' '^$')
  sec_has "$t" '想定する入力'
  sec_has "$t" '拾いたい誤り'
  sec_has "$t" '通ることを許す入力'
  sec_has "$t" '塞ぎ切ることを完了条件にしない'
}

@test "scenario-flow: declarations.md 3-b has the scenario form and its condition" {
  f="$GATE/declarations.md"
  has "$f" '仕様: シナリオの流れ — 紙'
  has "$f" '`specs/<分野>-<機能>.md`'
  for k in '通し方: シナリオ' '文言合わせ' '仕様: 更新した' '未 archive' '<領域>'; do
    if grep -qF -- "$k" "$f"; then echo "declarations.md still has: $k"; return 1; fi
  done
}

@test "scenario-flow: triage.md and reviewer-brief.md cite the scenario and the sheet" {
  for f in "$GATE/stages/triage.md" "$GATE/stages/reviewer-brief.md"; do
    has "$f" '最新の `仕様シナリオ` のコメントのシナリオ'
    has "$f" '`## 壊してはいけない決まり`'
    if grep -qF '通し方: シナリオ' "$f"; then echo "$f still has the scenario-line condition"; return 1; fi
    if grep -qF '<領域>' "$f"; then echo "$f still names the sheet <領域>"; return 1; fi
  done
}

@test "scenario-flow: triage-convergence.md counts the scenario and the sheet as citation sources" {
  f="$GATE/stages/triage-convergence.md"
  sentence='記録先の最新の `仕様シナリオ` のコメントのシナリオと、PR が触れる分野の紙（地図 `specs/index.md` が指す紙。1 段の目次の紙を含む）の `## 壊してはいけない決まり` も引用元に数える。'
  has "$GATE/stages/triage.md" "$sentence"
  # 周の終わりの止める指摘の条件（閉じない指摘）と、2周目の終わりの引用元の両方
  grep -F '**周の終わりの止める指摘の条件**' "$f" | grep -qF -- "$sentence"
  grep -E '^1\. \*\*残った指摘ごとに、違反する文を引用する。\*\*' "$f" | grep -qF -- "$sentence"
}

# --- openspec/specs/dev-workflow-scenario-flow/spec.md ---

@test "scenario-flow: the spec runs the changed-test check only for the scenario line" {
  f="$REPO_ROOT/openspec/specs/dev-workflow-scenario-flow/spec.md"
  req=$(section "$f" '^### Requirement: ゲートは突き合わせが通らなければレビュアーを起こさず戻す' '^#### ')
  sec_has "$req" '最新の仕様化判断に `通し方: シナリオ` の行がある PR で'
  if printf '%s\n' "$req" | grep -qF '流れが `scenario` の PR'; then echo "spec still keys the check on the flow"; return 1; fi
}

# --- openspec/specs/README.md ---

@test "scenario-flow: openspec/specs/README.md says the scenario flow does not update it" {
  f="$REPO_ROOT/openspec/specs/README.md"
  has "$f" 'シナリオの流れの変更からは更新しない'
  has "$f" '`specs/index.md`'
  has "$f" '紙'
  has "$f" 'シナリオの流れには既存の openspec 前提の要件を当てない'
}

@test "scenario-flow: README lists the 14 requirements not applied and the 7 read differently" {
  f="$REPO_ROOT/openspec/specs/README.md"
  skip_list=$(section "$f" '^### 当てない要件' '^#')
  read_list=$(section "$f" '^### 読み替える要件' '^#')
  for r in "1 ループは W→R1→W→G の順で回る" "W の (3) は 2 回の return に分かれる" "W の仕様化経路は openspec CLI だけで進める" \
    "G は段ごとに新しく起こし、SendMessage で再開しない" "G が passed を返したら本体が CI を見張る" \
    "書いた仕様は実装前に別コンテキストがレビューする" "仕様レビューの観点は既存 spec との整合と受け入れ条件の一意性を含む" \
    "軽い通し方を途中で外れたら W を起こして通常の通し方に戻す" "仕様宣言を通過の必須点に加える" \
    "合格処理は仕様宣言の実在と issue 記録との整合を実測する" "spec-touch-check スクリプトが規範パス接触と openspec 差分を報告する" \
    "マージを止めるかの判定は全周共通にする" "2 周目終了時に残った指摘を違反文の引用で仕分ける" \
    "(1) で作業項目ごとに触る範囲を書く"; do
    printf '%s\n' "$skip_list" | grep -qxF -- "  - $r" || { echo "not in 当てない要件: $r"; return 1; }
    grep -qxF -- "### Requirement: $r" "$REPO_ROOT"/openspec/specs/dev-workflow-*/spec.md || { echo "no such requirement: $r"; return 1; }
  done
  [ "$(printf '%s\n' "$skip_list" | grep -c '^  - ')" -eq 14 ]
  for r in "1 ループは W→R1→W→G の順で回る" "G が passed を返したら本体が CI を見張る" "軽い通し方を途中で外れたら W を起こして通常の通し方に戻す" \
    "レビュアーの指摘に固定書式を課す" "指摘を受け取った G は仕分け表の順に当てる" "止めない指摘は振り分け表に上から当てる" \
    "レビュアーに受け入れ条件を渡し、指摘ごとに要否の印を付けさせる"; do
    printf '%s\n' "$read_list" | grep -qxF -- "  - $r" || { echo "not in 読み替える要件: $r"; return 1; }
    grep -qxF -- "### Requirement: $r" "$REPO_ROOT"/openspec/specs/dev-workflow-*/spec.md || { echo "no such requirement: $r"; return 1; }
  done
  [ "$(printf '%s\n' "$read_list" | grep -c '^  - ')" -eq 7 ]
}
