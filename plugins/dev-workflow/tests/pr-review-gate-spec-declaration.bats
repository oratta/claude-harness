#!/usr/bin/env bats
#
# pr-review-gate の受け入れ条件・仕様化判断・仕様レビューの読み取り（issue #191 #211 #2076）。
# 手順 1（stages/prepare.md）と手順 5（stages/pass.md）のコマンドを抜き出し、偽の gh で実行して確かめる。
# spec: dev-workflow-pr-review-gate

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  PREPARE="${PLUGIN_DIR}/skills/pr-review-gate/stages/prepare.md"
  PASS_STAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md"
  SKILL="${PLUGIN_DIR}/skills/pr-review-gate/SKILL.md"
}

step5() { awk '/^### 5\. /{f=1} /^## (G として動くとき|出口)/{f=0} f' "$PASS_STAGE"; }

# --- Requirement: 合格処理は仕様宣言の実在と issue 記録との整合を実測する ---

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

# --- Requirement（issue #211）: issue 参照の無い PR では受け入れ条件・仕様化判断の取得先が PR 自身にフォールバックする ---
#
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
case " $* " in *" --slurp "*" --jq "*|*" --jq "*" --slurp "*) echo "--slurp is not supported with --jq" >&2; exit 1 ;; esac   # 本物の gh と同じ
path=""
for a in "$@"; do case "$a" in repos/*) path="$a" ;; esac; done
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
    printf '%s\n' "$MOCK_PR_BODY" ;;      # PR 本文（--jq .body）
  repos/*/issues/*)          printf 'ISSUE BODY %s\n' "${path##*/}" ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export GH_LOG="$BATS_TEST_TMPDIR/gh.log"
  : > "$GH_LOG"
  export MOCK_PAGES="$(fixture_pages)"
  export R="o/r" N="42"
}

run_step_cmds() {  # $1 = step 関数名, $2 = PR 本文
  cmds="$(issue_block_cmds "$1")"
  [ -n "$cmds" ]
  # set -e は付けない（issue 参照が無いとき grep が非 0 を返すのは正常経路。実行環境の Bash も -e ではない）
  MOCK_PR_BODY="$2" PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash -c "$cmds"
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

@test "no record: without a decision or a review the decision is empty and the review fails" {
  install_fake_gh
  export MOCK_PAGES='[[{"body":"雑談"},{"body":"仕様化判断: **する**"}]]'
  out="$(run_step_cmds step5 'Refs #7' 2>/dev/null)"
  [ "$(printf '%s\n' "$out" | grep -E '^SR_(OK|NG)$')" = "SR_NG" ]
  ! printf '%s\n' "$out" | grep -q '^仕様化判断: ' || return 1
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

@test "skill frontmatter: version above 1.3.0" {
  v="$(awk '/^version:/{print $2; exit}' "$SKILL")"
  [ "$(printf '1.3.0\n%s\n' "$v" | sort -V | tail -1)" = "$v" ] && [ "$v" != "1.3.0" ]
}
