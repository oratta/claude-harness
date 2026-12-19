#!/usr/bin/env bats
#
# pr-review-gate の仕様宣言（issue #191）
# 手順 3 の第 3 のコメント（仕様宣言）、手順 5 の 4 見出し実測と issue 記録との整合照合、
# spec-touch-check の参照、auto-merge 範囲外の明記を 段のファイル（declarations.md・stages/prepare.md・stages/pass.md）の記述として検証する。
# issue #211（issue 無し PR のフォールバック）と issue #220（空本文の fail-closed）は手順 1 / 5 のコマンド例を偽 gh で実行して検証する。
# spec: dev-workflow-pr-review-gate

bats_require_minimum_version 1.5.0
load lib/gate-docs

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  DECLARATIONS="${PLUGIN_DIR}/skills/pr-review-gate/declarations.md"
  PREPARE="${PLUGIN_DIR}/skills/pr-review-gate/stages/prepare.md"
  REVIEW_RUN="${PLUGIN_DIR}/skills/pr-review-gate/stages/review-run.md"
  REVIEWER_BRIEF="${PLUGIN_DIR}/skills/pr-review-gate/stages/reviewer-brief.md"
  TRIAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/triage.md"
  PASS_STAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md"
  HOLD="${PLUGIN_DIR}/skills/pr-review-gate/stages/hold.md"
  PLUGIN_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/pr-review-gate/SKILL.md"
  MANIFEST="${PLUGIN_DIR}/.claude-plugin/plugin.json"
  MARKETPLACE="${PLUGIN_ROOT}/.claude-plugin/marketplace.json"
  gate_test_docs
}

head_sec() { awk '/^## 前提と理由/{f=1} /^## 手順/{f=0} f' "$DECLARATIONS"; }
step3() { awk '/^### 3\. /{f=1} /^## 出口/{f=0} f' "$DECLARATIONS"; }
step5() { awk '/^### 5\. /{f=1} /^## (G として動くとき|出口)/{f=0} f' "$PASS_STAGE"; }

# --- Requirement: 仕様宣言を通過の必須点に加える ---

@test "intro: required points list includes the spec declaration" {
  sed -n 1,20p "$SKILL" | grep -q '通過の必須' 
  sed -n 1,20p "$SKILL" | grep '通過の必須' | grep -q '仕様宣言'
}

@test "step 3: spec declaration heading with target-HEAD first line" {
  step3 | grep -q '^## 仕様宣言$'
  step3 | awk '/^## 仕様宣言$/{getline; print}' | grep -q '^対象 HEAD:'
}

@test "step 3: both forms (updated / no-change with reason) are templated" {
  step3 | grep -q '仕様: シナリオの流れ — 紙'
  step3 | grep -q '仕様: 変更なし'
  step3 | grep -qF '仕様レビュー: <APPROVE | 省略>'
  step3 | grep -qE '変更なし.*理由'
  if step3 | grep -qE '仕様: 更新した|archive 済み'; then echo "step 3 still has the updated-change form"; return 1; fi
}

@test "step 3: declaration is mandatory (not writing is not an option)" {
  step3 | grep -qE '仕様宣言.*(書かない.*選べない|必ず)'
}

# --- Requirement: 合格処理は仕様宣言の実在と issue 記録との整合を実測する ---

@test "step 5: SHA-bound listing must show all four headings" {
  step5 | grep -q '仕様宣言'
  step5 | grep -q 'ドキュメント文字列の整合確認'
  step5 | grep -qE '4 ?(見出し|つ).*(すべて|全部|揃)'
  ! step5 | grep -q '見出しが両方' || return 1
}

@test "step 5: consistency table has yes / no / no-record rows" {
  step5 | grep -q '仕様化判断: する'
  step5 | grep -q '仕様化判断: しない'
  step5 | grep -q '記録なし'
  step5 | grep -qE 'しない.*openspec.*(差分|矛盾)|差分.*しない.*矛盾'
  step5 | grep -q '仕様レビュー: APPROVE'
  step5 | grep -E '^\| `仕様化判断: する`' | grep -qF '`変えるテストの確認: 一致`'
  if step5 | grep -qE 'archive.*実測|実測.*archive'; then echo "step 5 still measures archive"; return 1; fi
}

@test "step 5: issue is resolved from Closes/Fixes/Refs and issue side wins" {
  step5 | grep -qE 'Closes.*Fixes.*Refs'
  step5 | grep -qE 'issue 参照が無い場合に限|issue 側が正'
}

@test "step 5: no record -> no pass, record first" {
  step5 | grep -qE '記録なし.*(合格しない|合格処理をしない|不可)'
}

# 手順 5 に書かれた jq 式を SKILL.md から抜き出し、fixture で実行する（式が実際に「最新 1 件」を選ぶこと）
jq_prog() { step5 | grep -- "| jq -r" | grep "$1" | head -1 | sed -E "s/.*jq -r '([^']*)'.*/\\1/"; }
fixture_pages() {
  # --paginate --slurp の出力形（ページの配列）を模す
  printf '[[{"body":"仕様レビュー: APPROVE\\n1 周目"},{"body":"雑談"}],[{"body":"仕様レビュー: REQUEST_CHANGES\\n2 周目"},{"body":"仕様化判断: **する**"},{"body":"仕様化判断: しない\\n理由: x"}]]'
}

@test "step 5 jq: latest review result wins (stale APPROVE does not pass)" {
  prog="$(jq_prog '仕様レビュー')"
  [ -n "$prog" ]
  out="$(fixture_pages | jq -r "$prog")"
  [ "$(printf '%s\n' "$out" | sed -n 1p)" = "仕様レビュー: REQUEST_CHANGES" ]
  out="$(printf '[[{"body":"仕様レビュー: APPROVE"}],[{"body":"仕様レビュー: 省略\\n理由: x"}]]' | jq -r "$prog")"
  [ "$(printf '%s\n' "$out" | sed -n 1p)" = "仕様レビュー: 省略" ]
}

@test "step 5 jq: decision picks the latest exact-format comment across pages" {
  prog="$(jq_prog '仕様化判断')"
  [ -n "$prog" ]
  out="$(fixture_pages | jq -r "$prog")"
  [ "$out" = "仕様化判断: しない" ]
}

@test "step 5: comments are fetched with --paginate --slurp piped to jq (slurp is incompatible with --jq)" {
  step5 | grep '仕様' | grep -- '--paginate --slurp' | grep -q -- '| jq -r'
  ! step5 | grep '^gh api' | grep -- '--slurp' | grep -q -- '--jq' || return 1
}

# --- Requirement: spec-touch-check スクリプトが規範パス接触と openspec 差分を報告する ---

@test "step 5: runs spec-touch-check.sh and demands a reason on exit 2" {
  step5 | grep -q 'spec-touch-check.sh'
  step5 | grep -qE '(終了コード|exit) ?2'
  step5 | grep -qE '規範.*(言及|理由)'
}

# --- Requirement: auto-merge への組み込みは範囲外と明記する ---

@test "intro: auto-merge integration is explicitly out of scope (separate issue)" {
  head_sec | grep '仕様宣言' | grep -q 'auto-merge'
  head_sec | grep '仕様宣言' | grep -qE '別 issue|範囲外'
}

@test "intro: HEAD SHA paragraph names the spec declaration too" {
  head_sec | grep 'HEAD SHA' | grep -q '仕様宣言'
}

# --- Requirement（issue #211）: issue 参照の無い PR では受け入れ条件・仕様化判断の取得先が PR 自身にフォールバックする ---
#
# 散文（「PR コメントへの記録が許されるのは PR 本文に issue 参照が無い場合に限る」）だけでなく、
# 手順 1 と手順 5 のコマンド例そのものが分岐を実装していることを、偽の gh で実行して確かめる。
# 偽の gh は呼び出しを $GH_LOG に記録し、path に応じて fixture を返す。

step1() { awk '/^### 1\. /{f=1} /^### 2\. /{f=0} f' "$PREPARE"; }

# 指定した手順の fenced bash ブロックのうち ISSUE= を含むものから、実行対象の行だけを抜く
# （説明コメント行と <plugin> プレースホルダを含む spec-touch-check 行は除く。if/elif/else/fi と継続行は残す）
issue_block_cmds() {
  "$1" | awk '/^ *```bash/{f=1; b=""; next} /^ *```/{ if (f && b ~ /ISSUE=/) printf "%s", b; f=0; next } f{ b = b $0 "\n" }' \
    | grep -vE '^ *#|<plugin>'
}

install_fake_gh() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
ARGS="$*"
path=""
for a in "$@"; do case "$a" in repos/*) path="$a" ;; esac; done
# .body の値を --jq 式に応じて印字する（jq の挙動を模す）: 本文が JSON の null のとき、
# '.body' は文字列 null を印字し、'.body // ""' は空を印字する。それ以外はそのまま
jq_body() {
  if [ "$path" = "${MOCK_BODY_FAIL_PATH:-}" ]; then
    echo "gh: Server Error (HTTP 502)" >&2
    exit 17
  fi
  if [ "$1" = null ] && [[ "$ARGS" == *'.body // ""'* ]]; then echo ""; else printf '%s\n' "$1"; fi
}
jqexpr=""; prev=""
for a in "$@"; do [ "$prev" = "--jq" ] && jqexpr="$a"; prev="$a"; done
case "$path" in
  repos/*/issues/*/comments) printf '%s' "$MOCK_PAGES"; exit "${MOCK_COMMENTS_RC:-0}" ;;   # --paginate --slurp のページ配列
  repos/*/pulls/*/files)     # 差分のファイル一覧。JSON を本物の jq で --jq の式に当てる。MOCK_FILES_PARTIAL は途中まで出して落ちる形
    printf '%s' "${MOCK_FILES_JSON:-[]}" | jq -r "$jqexpr" | { if [ -n "${MOCK_FILES_PARTIAL:-}" ]; then head -1; else cat; fi; }
    exit "${MOCK_FILES_RC:-0}" ;;
  repos/*/contents/*)        # auto-merge.yml。MOCK_WF_ERR があればその stderr で落ちる
    if [ -n "${MOCK_WF_ERR:-}" ]; then printf '%s\n' "$MOCK_WF_ERR" >&2; exit 1; fi
    printf '%s' "${MOCK_WF:-}" | base64; exit 0 ;;
  repos/*/pulls/*)
    if [ "$jqexpr" = ".base.ref" ]; then
      [ -n "${MOCK_BASE_FAIL:-}" ] && { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
      printf '%s\n' "${MOCK_BASE:-main}"; exit 0
    fi
    jq_body "$MOCK_PR_BODY" ;;            # PR 本文（--jq .body）
  repos/*/issues/*)          jq_body "${MOCK_ISSUE_BODY-ISSUE BODY ${path##*/}}" ;;   # issue 本文（未設定なら固定文字列）
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export GH_LOG="$BATS_TEST_TMPDIR/gh.log"
  : > "$GH_LOG"
  export MOCK_PAGES="$(fixture_pages)"
  export R="o/r" N="42"
}

run_step_cmds() {  # $1 = step 関数名, $2 = PR 本文, $3 = issue 本文（省略時は固定文字列 ISSUE BODY N）
  cmds="$(issue_block_cmds "$1")"
  [ -n "$cmds" ]
  # set -e は付けない（issue 参照が無いとき grep が非 0 を返すのは正常経路。実行環境の Bash も -e ではない）
  if [ $# -ge 3 ]; then
    MOCK_PR_BODY="$2" MOCK_ISSUE_BODY="$3" PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash -c "$cmds"
  else
    MOCK_PR_BODY="$2" PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash -c "$cmds"
  fi
}

@test "step 1: acceptance criteria come from the issue when the PR body references one" {
  install_fake_gh
  out="$(run_step_cmds step1 'fix it. Closes #7')"
  [ "$out" = "ISSUE BODY 7" ]
  grep -q 'repos/o/r/issues/7 ' "$GH_LOG"
}

@test "step 1: acceptance criteria fall back to the PR body when there is no issue reference" {
  install_fake_gh
  out="$(run_step_cmds step1 'Draft PR 記録先。受け入れ条件はこの本文')"
  [ "$out" = "Draft PR 記録先。受け入れ条件はこの本文" ]
  ! grep -q 'issues/ ' "$GH_LOG" || return 1
  ! grep -q 'issues//' "$GH_LOG" || return 1
  grep -qE 'repos/o/r/pulls/42 .*\.body' "$GH_LOG"
}

# --- Requirement（issue #220）: 記録先の本文が空・null・空白のみなら受け入れ条件なしとして機械的に不合格へ倒す ---
#
# 手順 1-3 のコマンド例を偽の gh で実行し、非 0 終了かつ stderr に agent-review:failed を含む失敗メッセージが
# 出ることを、issue 本文経路・PR 本文経路の両方で確かめる（G が空出力を見て止まる、という運用頼みにしない）。

# run_step_cmds を run で包む。stdout / stderr を分けて取る（失敗メッセージは stderr、受け入れ条件は stdout）
run_step1_rejecting() {  # $1 = PR 本文, [$2 = issue 本文]
  install_fake_gh
  run --separate-stderr run_step_cmds step1 "$@"
  [ "$status" -ne 0 ] || return 1
  [ -z "$output" ] || return 1
  printf '%s\n' "$stderr" | grep -q 'agent-review:failed'
}

@test "step 1 (#220): empty PR body without an issue reference is rejected (non-zero + agent-review:failed)" {
  run_step1_rejecting ''
  grep -qE 'repos/o/r/pulls/42 .*\.body // ""' "$GH_LOG"
  ! grep -q 'issues//' "$GH_LOG" || return 1
}

@test "step 1 (#220): whitespace-only PR body without an issue reference is rejected" {
  run_step1_rejecting $'  \n\t \n'
}

@test "step 1 (#220): null issue body (Closes #N) is rejected — the command must use .body // \"\" so null does not pass as text" {
  run_step1_rejecting 'fix it. Closes #7' null
  grep -qE 'repos/o/r/issues/7 .*\.body // ""' "$GH_LOG"
}

@test "step 1 (#220): empty issue body (Closes #N) is rejected" {
  run_step1_rejecting 'fix it. Closes #7' ''
}

@test "step 1 (#220): whitespace-only issue body (Closes #N) is rejected" {
  run_step1_rejecting 'fix it. Closes #7' $'\n   \n'
}

@test "step 1 (#220): Unicode whitespace-only PR body is rejected in the C locale" {
  LC_ALL=C run_step1_rejecting $'\xe3\x80\x80' || return 1
  LC_ALL=C run_step1_rejecting $'\xc2\xa0'
}

@test "step 1 (#220): Unicode whitespace-only issue body is rejected in the C locale" {
  LC_ALL=C run_step1_rejecting 'Closes #7' $'\xe3\x80\x80' || return 1
  LC_ALL=C run_step1_rejecting 'Closes #7' $'\xc2\xa0'
}

assert_step1_fetch_failure() {
  install_fake_gh
  export MOCK_BODY_FAIL_PATH="$1"
  run --separate-stderr run_step_cmds step1 "$2"
  [ "$status" -eq 17 ] || return 1
  [ -z "$output" ] || return 1
  [ "$stderr" = 'gh: Server Error (HTTP 502)' ]
}

@test "step 1 (#220): PR body fetch failure preserves the API exit and diagnostic" {
  assert_step1_fetch_failure repos/o/r/pulls/42 'Draft PR'
}

@test "step 1 (#220): issue body fetch failure preserves the API exit and diagnostic" {
  assert_step1_fetch_failure repos/o/r/issues/7 'Closes #7'
}

@test "step 1 (#220): prose says an empty body cannot proceed to the pass path" {
  step1 | grep -vE '^\s*(```|gh |if |ISSUE=|fi)' | grep -qE '本文が空.*(合格|不合格|failed)'
}

@test "step 5: decision / review comments are read from the referenced issue" {
  install_fake_gh
  out="$(run_step_cmds step5 'Refs #7 の続き')"
  [ "$(printf '%s\n' "$out" | sed -n 1p)" = "仕様化判断: しない" ]
  [ "$(printf '%s\n' "$out" | sed -n 2p)" = "SR_NG" ]   # 最新が REQUEST_CHANGES なので不可
  grep -q 'repos/o/r/issues/7/comments' "$GH_LOG"
  ! grep -q 'repos/o/r/issues/42/comments' "$GH_LOG" || return 1
}

@test "step 5: without an issue reference the PR's own comments (issues/<PR number>/comments) are read" {
  install_fake_gh
  out="$(run_step_cmds step5 'issue 参照なしの Draft PR 記録先')"
  [ "$(printf '%s\n' "$out" | sed -n 1p)" = "仕様化判断: しない" ]
  grep -q 'repos/o/r/issues/42/comments' "$GH_LOG"
  ! grep -q 'issues//comments' "$GH_LOG" || return 1
}

# --- 仕様レビューの省略の合否（#2076 F1）: 取得や照合が失敗したら合格させない ---

HARNESS_MC="MERGE_CONDITION='^\.github/workflows/|^plugins/dev-workflow/skills/pr-review-gate/|^plugins/dev-workflow/templates/auto-merge/'"
SKIP_PAGES='[[{"body":"仕様化判断: する"},{"body":"仕様レビュー: 省略\n理由: 文言だけの変更"}]]'
GATE_PATH='plugins/dev-workflow/skills/pr-review-gate/stages/pass.md'

sr_of() {  # 手順 5 のコマンドを今の MOCK_* で実行し、SR_OK / SR_NG の行だけを返す
  run_step_cmds step5 'Refs #7' 2>/dev/null | grep -E '^SR_(OK|NG)$'
}
skip_case() {  # $1 = 差分のファイル一覧の JSON
  install_fake_gh
  unset MOCK_COMMENTS_RC MOCK_FILES_RC MOCK_FILES_PARTIAL MOCK_WF_ERR MOCK_BASE_FAIL
  export MOCK_PAGES="$SKIP_PAGES" MOCK_WF="$HARNESS_MC" MOCK_FILES_JSON="$1"
}

@test "skip verdict: a skip with a reason outside MERGE_CONDITION passes and a gate file fails" {
  skip_case '[{"filename":"README.md"}]'
  [ "$(sr_of)" = "SR_OK" ]
  skip_case "[{\"filename\":\"$GATE_PATH\"}]"
  [ "$(sr_of)" = "SR_NG" ]
  skip_case "[{\"filename\":\"README.md\",\"previous_filename\":\"$GATE_PATH\"}]"
  [ "$(sr_of)" = "SR_NG" ]
}

@test "skip verdict: a skip without a reason fails" {
  skip_case '[{"filename":"README.md"}]'
  export MOCK_PAGES='[[{"body":"仕様レビュー: 省略"}]]'
  [ "$(sr_of)" = "SR_NG" ]
}

@test "skip verdict: a failed or partial file list fails the skip" {
  skip_case '[{"filename":"README.md"}]'
  export MOCK_FILES_JSON='[]' MOCK_FILES_RC=1
  [ "$(sr_of)" = "SR_NG" ]
  skip_case "[{\"filename\":\"README.md\"},{\"filename\":\"$GATE_PATH\"}]"
  export MOCK_FILES_PARTIAL=1 MOCK_FILES_RC=1
  [ "$(sr_of)" = "SR_NG" ]
}

@test "skip verdict: auto-merge.yml fails other than 404 and the skip fails; 404 falls back to workflows" {
  skip_case "[{\"filename\":\"$GATE_PATH\"}]"
  export MOCK_WF_ERR='gh: Server Error (HTTP 502)'
  [ "$(sr_of)" = "SR_NG" ]
  skip_case '[{"filename":".github/workflows/x.yml"}]'
  export MOCK_WF_ERR='gh: Not Found (HTTP 404)'
  [ "$(sr_of)" = "SR_NG" ]
  skip_case '[{"filename":"README.md"}]'
  export MOCK_WF_ERR='gh: Not Found (HTTP 404)'
  [ "$(sr_of)" = "SR_OK" ]
}

@test "skip verdict: a failed base ref or a broken MERGE_CONDITION fails the skip" {
  skip_case '[{"filename":"README.md"}]'
  export MOCK_BASE_FAIL=1
  [ "$(sr_of)" = "SR_NG" ]
  skip_case '[{"filename":"README.md"}]'
  export MOCK_WF="MERGE_CONDITION='['"
  [ "$(sr_of)" = "SR_NG" ]
}

@test "skip verdict: a failed comment fetch does not pass on a stale APPROVE, and APPROVE ignores the file list" {
  skip_case '[{"filename":"README.md"}]'
  export MOCK_PAGES='[[{"body":"仕様レビュー: APPROVE"}]]' MOCK_COMMENTS_RC=1
  [ "$(sr_of)" = "SR_NG" ]
  skip_case '[]'
  export MOCK_PAGES='[[{"body":"仕様レビュー: APPROVE"}]]' MOCK_FILES_RC=1
  [ "$(sr_of)" = "SR_OK" ]
}

@test "step 1 and 5: prose names the fallback target (PR itself) next to the commands" {
  step1 | grep -qE 'issue 参照が無|issue が無'
  step1 | grep -q 'pulls/\$N'
  step5 | grep -q 'REC='
  step5 | grep -qE 'issue 参照が無.*PR 自身|PR 自身.*issue 参照が無'
}

# --- 既存件数固定アサーションを壊さない ---

@test "keeps single occurrence of the cross-layer-contract and sanctuary/merge-permission phrases" {
  [ "$(grep -cF '層間契約' "${TRIAGE}")" -eq 1 ]
  [ "$(grep -cF '聖域パス・マージ権限' "${TRIAGE}")" -eq 1 ]
}

# --- 配布 ---

@test "pr-review-gate skill: the pass conditions name the spec declaration" {
  # plugin.json の description は /plugin メニュー用に 1 文へ短縮したので、スキル本文の通過条件で確かめる
  grep -q '②仕様宣言' "${PLUGIN_DIR}/skills/pr-review-gate/SKILL.md"
}

@test "skill frontmatter: version above 1.3.0" {
  v="$(awk '/^version:/{print $2; exit}' "$SKILL")"
  [ "$(printf '1.3.0\n%s\n' "$v" | sort -V | tail -1)" = "$v" ] && [ "$v" != "1.3.0" ]
}

# spec: split-pr-on-growth（ゲートは区切りの PR を写した受け入れ条件だけで判定する）
@test "split PR: prepare judges only the copied criteria and fails criteria not in the original" {
  grep -qF '本文で最初に現れる参照が `Refs` で、本文に `## この PR で満たす受け入れ条件` の節がある PR' "$PREPARE" || return 1
  grep -qF '節に写した条件と、既存のテスト・検査が壊れていないことだけで判定する' "$PREPARE" || return 1
  grep -qF '節に写した文が記録先の受け入れ条件の原文に無ければ不合格にする' "$PREPARE" || return 1
  grep -qF '最初の参照が `Closes`／`Fixes` の PR は今までどおり受け入れ条件の全部で判定する' "$PREPARE" || return 1
}

@test "split PR: the unarchived declaration form is accepted only for Refs PRs" {
  # 区切りの PR もシナリオの形の宣言を使い、未 archive の形は無い
  if step3 | grep -qF '未 archive'; then echo "step 3 still has the unarchived form"; return 1; fi
  if step5 | grep -qF '未 archive'; then echo "step 5 still has the unarchived form"; return 1; fi
  step3 | grep -qF '区切りの PR も同じ形' || return 1
}

# spec: dev-workflow-pr-split（ゲートは区切りの PR を写した受け入れ条件だけで判定する。PR #1981 のゲートの指摘 P5-F3）
@test "split PR: reviewer brief and triage use only the copied criteria" {
  grep -qF '区切りの PR（本文で最初に現れる参照が `Refs` で、本文に `## この PR で満たす受け入れ条件` の節がある PR）では、起こす側は節に写した条件だけを受け入れ条件として依頼文に入れ、記録先のほかの条件は区画の対象外として扱わせる' "$REVIEWER_BRIEF" || return 1
  stop="$(grep -F '**マージを止めるかの判定（全周共通）**' "$TRIAGE")"
  printf '%s\n' "$stop" | grep -qF '区切りの PR（`stages/prepare.md` 手順 3）では、根拠の引用元が節 `## この PR で満たす受け入れ条件` に写した条件のときだけ受け入れ条件の中とする' || return 1
  row2="$(grep -E '^\| 2 \|' "$TRIAGE")"
  printf '%s\n' "$row2" | grep -qF '区切りの PR では、根拠の引用元が節に写した条件のときだけ受け入れ条件の中とする' || return 1
  SPEC="${PLUGIN_ROOT}/openspec/specs/dev-workflow-pr-split/spec.md"
  grep -qF '`stages/reviewer-brief.md` のレビュアーの依頼文では節に写した条件だけを受け入れ条件として渡し、`stages/triage.md` の止める判定と止める指摘の仕分け表の順 2 では根拠の引用元が節に写した条件のときだけ受け入れ条件の中とする' "$SPEC" || return 1
}
