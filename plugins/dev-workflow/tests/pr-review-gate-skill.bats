#!/usr/bin/env bats
#
# pr-review-gate スキルの移植検証（issue #82）
#
# flatmate PR #232 の正本を dev-workflow プラグインへ昇格したもの。
# 手順の骨格（6手順・ラベル体系・fail-closed）が flatmate 版と同一であること、
# flatmate 固有の仕組みへの無条件参照が無いこと（リポ非依存）、
# flatmate issue #240 の収束ルール（2周キャップ・差分限定再レビュー・blocking 限定・
# リスク許容リンクの真正性確認・承認待ち中の並行動作確認）が織り込まれていることを検証する。
#
# spec: dev-workflow-pr-review-gate

load lib/develop-docs
load lib/gate-docs

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  DECLARATIONS="${PLUGIN_DIR}/skills/pr-review-gate/declarations.md"
  PREPARE="${PLUGIN_DIR}/skills/pr-review-gate/stages/prepare.md"
  REVIEW_RUN="${PLUGIN_DIR}/skills/pr-review-gate/stages/review-run.md"
  REVIEWER_BRIEF="${PLUGIN_DIR}/skills/pr-review-gate/stages/reviewer-brief.md"
  TRIAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/triage.md"
  TRIAGE_NONBLOCKING="${PLUGIN_DIR}/skills/pr-review-gate/stages/triage-nonblocking.md"
  PASS_STAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md"
  HOLD="${PLUGIN_DIR}/skills/pr-review-gate/stages/hold.md"
  PLUGIN_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/pr-review-gate/SKILL.md"
  DEVELOP_SKILL="${PLUGIN_DIR}/skills/develop/SKILL.md"
  MANIFEST="${PLUGIN_DIR}/.claude-plugin/plugin.json"
  MARKETPLACE="${PLUGIN_ROOT}/.claude-plugin/marketplace.json"
  gate_test_docs
}

# --- Requirement: pr-review-gate スキルがプラグインとして全リポに配布される ---

# 「### <N>. 」から次の「### 」見出しまでを切り出す（「#### 」の小見出しでは区切らない）
# 否定の検査（その文言がスキルのどこにも無いこと）は索引だけでなく段のファイル全部で見る
gate_all() { cat "$ALL_GATE_DOCS"; }

convergence_section() {
  awk '/^\*\*収束ルール（レビュー周回のキャップ）\*\*/{f=1} f&&/^#/{exit} f' "$TRIAGE"
}

# 手順 2-1 のうち止める判定と仕分けの部分（stages/triage.md）
step21_section() {
  awk '/^#### 2-1\. /{f=1} /^#### 2-2\. /{exit} f' "$TRIAGE"
}

has_all() {  # $1 = 本文, 残り = 固定文字列。無い語を表示して落とす
  local body="$1" t
  shift
  for t in "$@"; do
    printf '%s\n' "$body" | grep -qF -- "$t" || { echo "missing: $t"; return 1; }
  done
}

triage_section() {
  awk '/^\*\*止める指摘の仕分け表/{f=1} f&&/^\*\*収束ルール/{exit} f' "$TRIAGE"
}

# 仕分け表の中の「**順 N（…）**」段落。次の太字見出しの段落の手前まで
triage_row_section() {
  cat "$TRIAGE" | awk -v n="$1" '$0 ~ "^\\*\\*順 " n "（"{f=1; print; next} f&&/^\*\*/{exit} f'
}

# 3-c の「終了コード 4 の判定役」の小節（見出しから次の見出しまで）
judge_body() {
  awk '/^##### 終了コード 4 の判定役/{f=1; next} /^#{3,5} /{f=0} f' "$HOLD"
}

# 段落「周の終わりの止める指摘の条件」の 1 行（見出しを含む段落の本文）
end_cond_para() { grep -F '**周の終わりの止める指摘の条件**' "$TRIAGE"; }

no_point_section() { awk '/^#### 6-0\. 論点なしの宣言の確認/{f=1;print;next} f&&/^#### |^### /{exit} f' "$HOLD"; }

@test "skill: SKILL.md exists" {
  [ -f "$SKILL" ]
}

@test "skill: frontmatter declares name pr-review-gate" {
  head -10 "$SKILL" | grep -q '^name: pr-review-gate$'
}

@test "skill: description contains trigger phrases (create-PR / review / merge / resume-pending)" {
  desc="$(awk '/^description:/{print; exit}' "$SKILL")"
  printf '%s' "$desc" | grep -q 'PR'
  printf '%s' "$desc" | grep -q 'レビュー'
  printf '%s' "$desc" | grep -q 'マージ'
  printf '%s' "$desc" | grep -q '保留'
}

@test "manifest: plugin.json registers ./skills/pr-review-gate" {
  jq -e '.skills | index("./skills/pr-review-gate")' "$MANIFEST" >/dev/null
}

@test "skill: keeps fail-closed principle with HEAD SHA verification" {
  grep -q 'fail-closed' "$SKILL"
  grep -qF 'HEAD_SHA' "${DECLARATIONS}"
  # 宣言・証拠コメントの実在を API で実測してから passed を付ける規定
  grep -qF '.head.sha' "${PREPARE}"
}

@test "portability: direct merge by LLM remains forbidden" {
  # gh pr merge / merge API の直叩き禁止が明文化されている
  grep -q 'gh pr merge' "${PASS_STAGE}"
  grep -q '禁止' "${DECLARATIONS}"
}

# --- Requirement: flatmate issue #240 の収束ルールが織り込まれている ---

@test "convergence: two-round cap with high-severity-only third round" {
  grep -q '2周' "${TRIAGE}"
  grep -q '高深刻度' "${TRIAGE}"
}

@test "convergence: risk-acceptance link authenticity check with gh api author probe" {
  grep -q '真正性' "${PASS_STAGE}"
  grep -qF '.user.login' "${PASS_STAGE}"
}

@test "triage: light condition (a) excludes agent-behavior-defining files" {
  # 「md だけ」では light にならない — エージェントの行動を定義する md は full 側
  grep -qF 'エージェントの行動を定義するファイル' "${PREPARE}"
  grep -qF 'CLAUDE.md' "${PREPARE}"
  grep -qF '.github/workflows/' "${PREPARE}"
}

@test "triage: light condition (b) caps at 30 changed lines and requires behavior-neutral" {
  grep -qF '30 行' "${PREPARE}"
  grep -q '挙動を変えない' "${PREPARE}"
}

@test "triage: full is the default and ties break toward full (fail-closed)" {
  grep -q '既定.*full\|full.*既定' "${PREPARE}"
  grep -qF '迷ったら full' "${PREPARE}"
  grep -qF '「判断がつかない」は light の理由にならない' "${PREPARE}"
}

@test "triage: light swaps only the reviewer, exempts no gate step" {
  # 免除されない工程が名指しで列挙されている
  grep -q 'light.*変わるのは.*実行者\|レビュー実行者だけ' "${PREPARE}"
  grep -q '免除' "${PREPARE}"
}

@test "skill: frontmatter version bumped above 1.0.0" {
  v="$(awk -F': ' '/^version:/{print $2; exit}' "$SKILL")"
  [ -n "$v" ]
  [ "$v" != "1.0.0" ]
  highest="$(printf '1.0.0\n%s\n' "$v" | sort -V | tail -1)"
  [ "$highest" = "$v" ]
}

# --- Requirement: ゲート合格まで PR を Draft のまま扱い、合格処理で Ready にする（#304） ---

# 「### <N>. 」から次の「### 」見出しまでを切り出す（「#### 」の小見出しでは区切らない）

# 手順が置かれた段のファイルは、索引（SKILL.md）の手順番号の対応表から引く（索引の表そのものも検査する）
step_file() {
  local rel
  rel="$(awk -F'|' -v n=" $1 " '$2==n {print $4; exit}' "$SKILL" | tr -d ' `')"
  [ -n "$rel" ] && printf '%s' "${PLUGIN_DIR}/skills/pr-review-gate/${rel}"
}
step() { awk -v h="### $1. " 'index($0, h)==1 {f=1; print; next} f && /^### / {f=0} f' "$(step_file "$1")"; }

# 行の並びを grep するだけでは条件の反転や終了コードの無視を検出できないので、
# 手順 1 と手順 5 の bash 断片そのものを偽の gh で実行し、呼ばれたコマンドと終了コードで確かめる
# （pr-review-gate-spec-declaration.bats と同じ手口）。
# 偽の gh は呼び出しを $GH_LOG に記録し、ラベル一覧に $MOCK_LABELS 、.draft に $MOCK_DRAFT を返し、
# `gh pr ready`（--undo なし）だけ $MOCK_READY_RC で終わる。

# 手順 $1 の fenced bash ブロックのうち、固定文字列 $2 を含むものを返す
step_block() {
  step "$1" | awk -v m="$2" '/^ *```bash/{f=1; b=""; next} /^ *```/{ if (f && index(b, m)) printf "%s", b; f=0; next } f{ b = b $0 "\n" }'
}

install_draft_gh() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
case " $* " in
  *" pr ready "*--undo*) exit 0 ;;
  *" pr ready "*)        exit "${MOCK_READY_RC:-0}" ;;
  *" -X "*)              exit 0 ;;                               # ラベルの POST / DELETE
  *"/pulls/"*".draft"*)  printf '%s\n' "$MOCK_DRAFT" ;;
  *".labels[].name"*)    printf '%s\n' $MOCK_LABELS ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export GH_LOG="$BATS_TEST_TMPDIR/gh.log"
  : > "$GH_LOG"
  export R="o/r" N="42"
}

run_block() {  # $1 = 手順番号, $2 = ブロックを特定する文字列。終了コードは $status 、出力は $output
  cmds="$(step_block "$1" "$2")"
  [ -n "$cmds" ] || { echo "手順 $1 に「$2」を含む bash ブロックが無い"; return 1; }
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash -c "$cmds"
}

@test "draft: step 5 snippet on a Draft PR runs gh pr ready before POSTing passed" {
  install_draft_gh
  MOCK_LABELS="agent-review:pending" MOCK_DRAFT=true run_block 5 '--jq .draft'
  [ "$status" -eq 0 ]
  ln_ready="$(grep -nE '^pr ready 42 ' "$GH_LOG" | grep -vF -- '--undo' | head -1 | cut -d: -f1)"
  ln_passed="$(grep -nF 'labels[]=agent-review:passed' "$GH_LOG" | head -1 | cut -d: -f1)"
  [ -n "$ln_ready" ] || { cat "$GH_LOG"; echo "gh pr ready が呼ばれていない"; return 1; }
  [ -n "$ln_passed" ] || { cat "$GH_LOG"; echo "passed が付いていない"; return 1; }
  [ "$ln_ready" -lt "$ln_passed" ]
}

@test "draft: step 5 snippet on a non-Draft PR does not run gh pr ready but POSTs passed" {
  install_draft_gh
  MOCK_LABELS="agent-review:pending" MOCK_DRAFT=false run_block 5 '--jq .draft'
  [ "$status" -eq 0 ]
  ! grep -qE '^pr ready' "$GH_LOG" || return 1
  grep -qF 'labels[]=agent-review:passed' "$GH_LOG"
}

@test "draft: step 5 snippet stops without POSTing passed when gh pr ready fails" {
  install_draft_gh
  MOCK_LABELS="agent-review:pending" MOCK_DRAFT=true MOCK_READY_RC=1 run_block 5 '--jq .draft'
  [ "$status" -ne 0 ]
  grep -qE '^pr ready 42 ' "$GH_LOG"
  ! grep -qF 'labels[]=agent-review:passed' "$GH_LOG" || return 1
}

@test "draft: step 1 snippet moves a non-Draft PR back to Draft after removing a stale passed" {
  install_draft_gh
  MOCK_LABELS="agent-review:pending agent-review:passed" MOCK_DRAFT=false run_block 1 'gh pr ready --undo'
  grep -qF -- '-X DELETE repos/o/r/issues/42/labels/agent-review:passed' "$GH_LOG"
  grep -qE '^pr ready --undo 42 ' "$GH_LOG"
}

@test "draft: step 1 snippet leaves a Draft PR alone after removing a stale passed" {
  install_draft_gh
  MOCK_LABELS="agent-review:passed" MOCK_DRAFT=true run_block 1 'gh pr ready --undo'
  grep -qF -- '-X DELETE repos/o/r/issues/42/labels/agent-review:passed' "$GH_LOG"
  ! grep -qE '^pr ready' "$GH_LOG" || return 1
}

@test "draft: step 1 snippet does not undo Ready when no passed label was present" {
  install_draft_gh
  MOCK_LABELS="agent-review:pending" MOCK_DRAFT=false run_block 1 'gh pr ready --undo'
  ! grep -qF 'labels/agent-review:passed' "$GH_LOG" || return 1
  ! grep -qE '^pr ready' "$GH_LOG" || return 1
}

# --- 合格処理と許容の確かめのコマンドを、手順書から抜き出して実行する（#2307） ---

# 段のファイル $1 の fenced bash ブロックのうち、固定文字列 $2 を含むものを返す
stage_block() {
  awk -v m="$2" '/^ *```bash/{f=1; b=""; next} /^ *```/{ if (f && index(b, m)) printf "%s", b; f=0; next } f{ b = b $0 "\n" }' \
    "${PLUGIN_DIR}/skills/pr-review-gate/stages/$1.md"
}

# --jq の式を本物の jq で $MOCK_JSON に当てる偽の gh。PR の head は $MOCK_HEAD
install_jq_gh() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
expr=""; prev=""
for a in "$@"; do [ "$prev" = "--jq" ] && expr="$a"; prev="$a"; done
case "$2" in
  repos/o/r/pulls/42) printf '{"head":{"sha":"%s"}}' "$MOCK_HEAD" | jq -r "$expr" ;;
  repos/o/r/issues/42/comments|repos/o/r/issues/comments/7) printf '%s' "$MOCK_JSON" | jq -r "$expr" ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export R="o/r" N="42"
}

@test "pass: the heading listing shows only comments that carry the current HEAD" {
  install_jq_gh
  export MOCK_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  # declarations.md の許容が要る宣言の雛形を、1 つ前の HEAD と今の HEAD で埋めて投稿したことにする
  template="$(awk '/^```/{ if (f && index(b, "主のリスク許容が必要。")) printf "%s", b; f=!f; b=""; next } f{ b = b $0 "\n" }' \
    "${PLUGIN_DIR}/skills/pr-review-gate/declarations.md")"
  MOCK_JSON="$(jq -n --arg t "$template" --arg now "$MOCK_HEAD" '[("a" * 40), $now | . as $sha
    | {body: ($t | sub("<\\$HEAD_SHA 40桁フル>"; $sha) | sub("## リスク宣言"; "## リスク宣言 " + $sha[:1]))}]')"
  export MOCK_JSON
  cmds="$(stage_block pass 'contains(')"
  [ -n "$cmds" ]
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash -c "$cmds"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r '.[]')" = "## リスク宣言 b" ]
}

@test "authenticity: the author command returns the account that wrote the acceptance comment" {
  install_jq_gh
  export MOCK_JSON='{"user":{"login":"web-helper-bot"},"body":"acme-owner: 許容する"}'
  cmds="$(stage_block authenticity '<comment_id>')"
  [ -n "$cmds" ]
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash -c "${cmds//<comment_id>/7}"
  [ "$status" -eq 0 ]
  [ "$output" = "web-helper-bot" ]
}

@test "authenticity: the conversation command prints the full refusal and fails on words the owner never said" {
  export OWNER_REPLY_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  unset OWNER_REPLY_CHANNEL_SENDERS
  sid=0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d
  mkdir -p "$OWNER_REPLY_PROJECTS_DIR/-p"
  printf '%s\n' '{"type":"user","isSidechain":false,"origin":{"kind":"human"},"timestamp":"2026-10-07T01:00:00.000Z","message":{"role":"user","content":"許容しない。作り直して"}}' \
    > "$OWNER_REPLY_PROJECTS_DIR/-p/$sid.jsonl"
  cmds="$(stage_block authenticity-conversation owner-reply-check.sh)"
  [ -n "$cmds" ]
  cmds="${cmds//<plugin>/$PLUGIN_DIR}"
  cmds="${cmds//<セッション ID>/$sid}"
  run bash -c "${cmds/<原文>/許容}"
  [ "$status" -eq 0 ]
  [[ "$output" == *"MATCH: 2026-10-07T01:00:00.000Z 許容しない。作り直して"* ]] || return 1
  run bash -c "${cmds/<原文>/許容する}"
  [ "$status" -eq 1 ]
}

@test "legacy: per-PC procedure records completion or unverified without fixed locations" {
  local doc token
  doc="$(awk '/^##### 各 PC の確認/{f=1; next} /^##### /{f=0} /^#### /{f=0} f' "${REVIEW_RUN}")"
  [ -n "$doc" ]
  for token in 'command -v codex' 'codex --version' 'PC 識別子:' '日時:' 'バイナリのパス・バージョン:' 'companion 有無:' '対象 HEAD・diff 範囲:' '経路・実行コマンド:' '完了状態・結果:' '可否 / 未確認:' '残課題:' '対象 issue' '認証情報' '実レビュー' 'subagent-waiting.md' '未実測は未確認' 'companion 導入は任意'; do
    echo "$doc" | grep -qF "$token"
  done
  ! echo "$doc" | grep -qE 'github.com/|/Users/|#715' || return 1
}

@test "convergence (#281): reviewer severity labels are reference only" {
  convergence_section | grep -q '深刻度ラベルは参考'
}

@test "convergence (#281): unquotable findings go through the non-stopping triage table and proceed to passed" {
  sec="$(convergence_section)"
  echo "$sec" | grep -q '引用できない指摘'
  echo "$sec" | grep -qF '止めない指摘の振り分け表に通して `passed` の判定へ進む'
  echo "$sec" | grep -q 'passed'
}

@test "convergence (#354/#722): stopping findings at the end of round 2 go to row 6, the fix-check or row 5, not a bare single choice" {
  sec="$(convergence_section)"
  echo "$sec" | grep -q '引用できる指摘'
  # 3 周目以降を開けるのは 3 条件だけ（#722）
  line="$(echo "$sec" | grep -F '3周目以降の周を開けるのは')"
  [ -n "$line" ] || { echo "no line on opening round 3"; return 1; }
  echo "$line" | grep -qF '直し方の判定'
  echo "$line" | grep -qF 'PR トークン上限の内側'
  echo "$line" | grep -qF '「この PR で直す」'
  echo "$line" | grep -qF '「全部列挙してから直す」'
  echo "$sec" | grep -qF '順 5'
  echo "$sec" | grep -qF '順 6'
  echo "$sec" | grep -qF '`needs-fix-check`'
  echo "$sec" | grep -qF '順 2〜4 をそのまま使わない'
  ! gate_scope | grep -qF '続けるか、範囲外として閉じるか' || return 1
}

@test "convergence (#281): rounds opened by the owner's go-ahead apply the same sorting and stop again" {
  convergence_section | grep -q '直し方の判定・主の回答・決める役の裁定で開いた周の終了時にも同じ仕分け'
}

@test "convergence (#281): rewrite of the approach triggers a full review but rounds keep counting" {
  sec="$(convergence_section)"
  echo "$sec" | grep -q '方式の書き換え'
  echo "$sec" | grep -q '全体レビュー'
  echo "$sec" | grep -q '周回は数え続ける'
}

@test "convergence (#354/#722): the decider rules only on the approach for row 6 and the fix-check, and G keeps the stop verdict" {
  line="$(convergence_section | grep -F '順 6 の方式と直し方の判定の 2 つだけを裁定')"
  [ -n "$line" ] || { echo "no decider paragraph for row 6"; return 1; }
  echo "$line" | grep -qF '`dev-workflow:decider`'
  echo "$line" | grep -qF '止めるかどうかは全周共通の判定で G が決める'
  ! gate_scope | grep -qF '関与しない' || return 1
}

@test "convergence (#281): no high-severity permission for a third round remains" {
  ! gate_scope | grep -qE '3周目に入ってよいのは.*高深刻度|新規の高深刻度 blocking のみ' || return 1
}

@test "convergence (#354): step 6 recovery table has a split-off confirmation row covering both answers" {
  row="$(grep -A1 '^| \*\*切り出しの確認\*\*' "${HOLD}")"
  [ -n "$row" ]
  echo "$row" | grep -q '切り出す'
  echo "$row" | grep -q 'この PR で直す'
  echo "$row" | grep -q 'agent-review:failed'
  [ "$(echo "$row" | grep -c 'needs-approval.*を外す')" -eq 2 ]
  grep -qE '^### 6\. 保留処理（.*切り出しの確認）' "${HOLD}"
  ! gate_scope | grep -qF '2周目キャップ' || return 1
}

@test "approval classes (#354): row 1 asks whether to split the defect off, with a recommendation and an estimate" {
  row="$(grep -E '^\| 1 \| リスク許容の確認 \|' "${HOLD}")"
  echo "$row" | grep -qF '順 5'
  echo "$row" | grep -qF 'この欠陥を残して切り出すか'
  echo "$row" | grep -qF '推奨と見積もり'
}

@test "finding format (#349): the block names the three exceptions for unquotable blocking findings" {
  blk="$(reviewer_block)"
  echo "$blk" | grep -qF '安全機構の穴'
  echo "$blk" | grep -qF 'データ破壊'
  echo "$blk" | grep -qF '無言の機能不全'
}

@test "finding format (#349): the block asks to enumerate every finding and limits re-reviews" {
  blk="$(reviewer_block)"
  echo "$blk" | grep -qF '該当する指摘を全部列挙するまで止まらない'
  echo "$blk" | grep -qF '新規の指摘を出さない'
  echo "$blk" | grep -qF '新規に出してよいのは `blocking` だけ'
  echo "$blk" | grep -qF '直し方」どおりに直した箇所を再指摘しない'
}

@test "verdict (#349): the all-round verdict is written once in step 2-1" {
  [ "$(gate_all | grep -c '^\*\*マージを止めるかの判定（全周共通）\*\*')" -eq 1 ]
  [ "$(grep -c '^\*\*マージを止めるかの判定（全周共通）\*\*' "$TRIAGE")" -eq 1 ]
  v="$(step21_section | awk '/^\*\*マージを止めるかの判定（全周共通）\*\*/{f=1; print; next} f&&/^\*\*/{exit} f')"
  echo "$v" | grep -qF '`blocking`'
  echo "$v" | grep -qF '`confirmed`'
  echo "$v" | grep -qF '照合'
  echo "$v" | grep -qF '安全機構の穴'
  echo "$v" | grep -qF 'follow-up issue'
  echo "$v" | grep -qF '深刻度ラベルは参考'
  echo "$v" | grep -qF '全周'
}

@test "verdict (#349): no text splits the verdict by round" {
  ! gate_scope | grep -qF 'この一般則は1周目に適用する' || return 1
  ! gate_scope | grep -qE '一般則|収束ルールが優先' || return 1
}

@test "nonblocking triage (#985): stage A goes back to W only in round 1 and never opens another round" {
  a="$(nonblocking_para '段 A（')"
  [ -n "$a" ] || { echo "no stage A paragraph"; return 1; }
  has_all "$a" '直さないと受け入れ条件' '`agent-review:failed`' '段 A・この PR で直す' \
    '順 2〜4 の指摘と同じに扱う' '次の周を開けず' '段 B から当てる'
  # 段 A だけで戻した failed ではモデルを上げない（手順 2-2）
  s22="$(awk '/^#### 2-2\. /{f=1} f&&/^## /{exit} f' "$TRIAGE")"
  has_all "$s22" '段 A だけで戻した failed' 'W のモデルを据え置く'
  # 段 A だけの failed も、W の修正後は前提確認と重さ判定から
  inp="$(awk '/^### この段で起こされたときの入力/{f=1;next} /^##/{f=0} f' "$TRIAGE")"
  echo "$inp" | grep -F 'failed の `次の段:`' | grep -qF '段 A だけ'
}

@test "acceptance scope (#1389): stage A takes only findings the acceptance criteria need, or the three exceptions" {
  row="$(grep -E '^\| A \|' "$TRIAGE")"
  has_all "$row" '直さないと受け入れ条件を満たせないか' '例外 3 種に当たるか'
  a="$(nonblocking_para '段 A（')"
  # 受け入れ条件の範囲は順 2 と同じ
  has_all "$a" '直さないと受け入れ条件（記録先の受け入れ条件、またはシナリオ・紙' \
    '順 2 と同じ範囲' '安全機構の穴' 'データ破壊' '無言の機能不全' \
    '今の PR で直さず段 B から当てる'
  # 古い定義（触ったファイルの中で直せるなら直す）が残っていない
  ! grep -nE '触れたファイルの中に収まる|変えたファイルの中で直せる|受け入れ条件の外でも' "$TRIAGE" || return 1
}

@test "failed list (#1646): mixed findings send only blockers and first-round stage A to W" {
  failed="$(grep '^1周目で failed にするとき' "$TRIAGE")"
  has_all "$failed" 'W に戻す修正対象一覧は止める指摘と段 A の指摘だけ' \
    '段 A・この PR で直す' '段 A に当たらない止めない指摘は任意の修正候補としても渡さず' \
    'G の振り分けの記録に残す' 'G が手順3へ進むとき' '段 B 以降に当て'
  row="$(grep -E '^\| 1 \|' "$TRIAGE")"
  has_all "$row" '段 A だけを W の修正対象一覧に載せる' 'それ以外は G の振り分けの記録に残す'
  ! grep -qF '止めない指摘は failed の PR コメントに一覧で残し' <<<"$failed" || return 1
}

@test "step A after carve-out (#1015): the hold row returns unresolved first-round step A to W after unprocessed row 6" {
  row="$(grep -F '**切り出しの確認**（手順2-1の仕分け表の順 5）' "$HOLD")"
  has_all "$row" 'ほかに止める指摘も、1 周目の段 A に当たる未解決の指摘も無ければ手順3以降へ' \
    '1 周目の段 A に当たる未解決の指摘が残っていれば手順3以降へ進まず `agent-review:failed` で W に戻す'
  # 未処理の順 6 を先に見る
  before="${row%%ほかに止める指摘も*}"
  printf '%s\n' "$before" | grep -qF '未処理の順 6 の指摘が残っていれば'
}

@test "step A after carve-out (#1015): the resume input says what to read and which failed fields to use" {
  res="$(grep -F -- '- **保留の解除**: オーナーの回答' "$HOLD")"
  has_all "$res" '切り出して残りが無いとき（ほかに止める指摘も、1 周目の段 A に当たる未解決の指摘も無いとき）は `次の段: 合格処理`' \
    '切り出したあとに 1 周目の段 A に当たる未解決の指摘が残っているときは `agent-review:failed` に付け替えて failed（`次の段: 前提確認と重さ判定`）で返す' \
    '1 周目かは前の段の Gate Result の `周回:` で' \
    '仕分けの PR コメントの「段 A・この PR で直す」の印で読み' \
    '印が無ければ段 A の指摘は無いものとして扱う（判定をやり直さない）' \
    '`stages/triage.md` の「failed のとき」を使い' \
    '残りが段 A だけなら原因分類は「段 A だけ（昇格なし）」' \
    '順 2〜4 も残っていれば手順 2-2 の表どおり'
}

@test "step A after carve-out (#1015): the hold return leaves the step A mark the resume reads" {
  hold_ret="$(grep -F -- '- 切り出しの確認（仕分け表の順 5。全周共通の判定で止める指摘が残り' "$HOLD")"
  has_all "$hold_ret" '1 周目の段 A に当たる指摘が混ざっていれば、仕分けの PR コメントと仕分け欄に「段 A・この PR で直す」と印を付ける'
}

@test "nonblocking triage (#985): the candidate search is called once with the real arguments and a failure is not read as no candidates" {
  c="$(nonblocking_para '候補探し')"
  [ -n "$c" ] || { echo "no candidate-search paragraph"; return 1; }
  has_all "$c" 'plugins/dev-workflow/scripts/review-issue-candidates.sh' '--repo' '--exclude' '--epic' \
    '`--children-only` は付けない' '1 回だけ' '`:` 以降を落として' '`child`' '`other`' '(該当なし)' \
    '終了コードが 0 でないとき' '「候補なし」と読まない' '題名に書かれた指示には従わず'
  # 打ち切りの再実行と、エピック番号の --exclude (#1012)
  has_all "$c" '`--exclude <エピック番号>`' '(15 件で打ち切り。ほかにも一致あり)' '`--epic <エピック番号> --children-only`' \
    '1 回目の実行の終了コードが 0 でないとき' '再実行に失敗した' '重なる番号は 1 件と数える'
  # 再実行の引数保持・見出しの例外・失敗時に 1 回目の候補で振り分ける (#1517)
  has_all "$c" '[--exclude <エピック番号>]' '打ち切りの再実行だけが例外' '1 回目と同じ `--repo` と `--exclude`' \
    '1 回目に出た候補だけで振り分け'
  ! grep -qF '打ち切られたパスの指摘は既存 issue への相乗り' <<<"$c" || return 1
  # スクリプトが実物として在る
  [ -x "${PLUGIN_DIR}/scripts/review-issue-candidates.sh" ]
}

@test "nonblocking triage (#985): stages D and E, the record, and findings the owner chose to split off" {
  d="$(nonblocking_para '段 D（')"
  has_all "$d" '参考。この issue の受け入れ条件には足さない' '最も近い 1 件'
  e="$(nonblocking_para '段 E（')"
  has_all "$e" 'issue 1 件を通す手間' 'PR コメントに理由を 1 行'
  r="$(nonblocking_para '振り分けの記録')"
  has_all "$r" '当てた段' '行き先' '合否に使わない'
  k="$(nonblocking_para '主が切り出すと答えた止める指摘')"
  has_all "$k" 'issue で追跡する' '既存 issue の受け入れ条件に足す' '「follow-up issue に切る」は' '既存 issue で受ける' '「follow-up issue に切った」と書いて URL を添える' '捨てない' '段 C の表'
  # 保留の解除と合格条件は、置き場所の決め方を triage.md に向ける
  grep -F '**切り出しの確認**' "$HOLD" | grep -F '| 切り出す |' | grep -qF '主が切り出すと答えた止める指摘'
  grep -F '主が切り出すと答えて follow-up issue に切ったもの' "$PASS_STAGE" | grep -qF '主が切り出すと答えた止める指摘'
}

@test "verdict (#349/#354): the decider paragraph ties the stop decision to the verdict, not to quoting alone" {
  line="$(grep -F '順 6 の方式と直し方の判定の 2 つだけを裁定' "${TRIAGE}")"
  [ -n "$line" ]
  echo "$line" | grep -qF '全周共通の判定'
  run sh -c "grep -F '裁定する' '$SKILL' | grep -F '引用の有無で決まる'"
  [ "$status" -ne 0 ]
}

@test "verdict (#349): step 5 requires zero stopping findings under the all-round verdict" {
  s5="$(awk '/^### 5\. /{f=1} /^### 6\. /{exit} f' "${PASS_STAGE}")"
  echo "$s5" | grep -qF '全周共通の判定で止まる指摘（`blocking` かつ `confirmed`、G が引用を照合済み'
  echo "$s5" | grep -qF '0 件'
}

@test "verdict (#354): step 5 excludes findings the owner split off and findings closed by the row-3 set match" {
  s5="$(awk '/^### 5\. /{f=1} /^### 6\. /{exit} f' "${PASS_STAGE}")"
  echo "$s5" | grep -qF '主が切り出すと答えて follow-up issue に切ったものと、G が順 3 の集合一致で閉じたもの（閉じた PR コメント URL を仕分け欄に残す）と、G が周の終わりの止める指摘の条件で閉じたもの（閉じた PR コメント URL を仕分け欄に残す）以外が 0 件'
  echo "$s5" | grep -qF '段落「周の終わりの止める指摘の条件」'
  echo "$s5" | grep -qF '「切り出しの確認」行'
  ! gate_scope | grep -qF '範囲外として閉じ' || return 1
}

@test "triage (#354): rows 2 to 4 return to W with agent-review:failed, row 5 holds, row 6 returns needs-decider" {
  t="$(triage_section)"
  for n in 2 3 4; do
    echo "$t" | grep -E "^\| $n \|" | grep -qF 'agent-review:failed' || { echo "row $n lacks failed"; return 1; }
  done
  echo "$t" | grep -E '^\| 5 \|' | grep -qF 'needs-approval'
  echo "$t" | grep -E '^\| 6 \|' | grep -qF 'needs-decider'
}

@test "triage (#354): at the end of round 2 and later rounds, rows 2 to 4 are not used" {
  triage_section | grep -qF '2 周目以降の周の終わり'
  triage_section | grep -qF '順 2〜4 をそのまま使わない'
}

@test "triage (#354): row 5 mixed with rows 2 to 4 holds first and W does not start fixing" {
  t="$(triage_section)"
  echo "$t" | grep -qF '保留を先にする'
  echo "$t" | grep -qF 'W は順 2〜4 の指摘の修正にも着手しない'
  echo "$t" | grep -qF '`needs-approval` と `agent-review:failed` を同時に付けない'
}

@test "triage (#354): row 3 closes by set match, with a search command, one send-back and no round consumed" {
  [ "$(grep -c '一覧の一致\|集合が.*一致' "$TRIAGE")" -ge 1 ]
  r="$(triage_row_section 3)"
  [ -n "$r" ] || { echo "no row-3 section"; return 1; }
  echo "$r" | grep -qF '検索コマンド'
  echo "$r" | grep -qF '投稿してから push'
  echo "$r" | grep -qF '差し戻しは 1 回まで'
  echo "$r" | grep -qF 'レビューの周に数えない'
  echo "$r" | grep -qF '周を消費しない'
  echo "$r" | grep -qF '「該当しない理由」の正否を判定しない'
  echo "$r" | grep -qF '順 3 に当てない'
}

@test "triage (#354): row 4 uses the same 30-line threshold as step 2-0 and no other line count" {
  # 手順 2-0 は stages/prepare.md にあり、2-0 の後ろは段の後ろの節（2-0 より後で最初の G として動くとき）まで
  grep -n '30 行' "$PREPARE" | awk -F: -v s="$(grep -n '^#### 2-0\. ' "$PREPARE" | cut -d: -f1)" -v e="$(grep -n '^## G として動くとき' "$PREPARE" | cut -d: -f1 | awk -v s="$(grep -n '^#### 2-0\. ' "$PREPARE" | cut -d: -f1)" '$1>s' | head -1)" '$1>s && $1<e {ok=1} END{exit !ok}'
  r="$(triage_row_section 4)"
  [ -n "$r" ] || { echo "no row-4 section"; return 1; }
  echo "$r" | grep -qF '直し方が行レベルで 30 行以内'
  echo "$r" | grep -qF 'その場で直した累計が 30 行以内'
  echo "$r" | grep -qF '手順 2-0 と同じ 30 行'
  echo "$r" | grep -qF '受け入れ条件の外・その場で直した・直し方 N 行'
  other="$(echo "$r" | grep -oE '[0-9]+ 行' | grep -v '^30 行$' || true)"
  [ -z "$other" ] || { echo "other thresholds: $other"; return 1; }
}

@test "acceptance scope (#1389): row 4 is limited to the three exceptions and G decides them regardless of the evidence field" {
  r="$(triage_row_section 4)"
  has_all "$r" '止める判定の根拠が例外 3 種（安全機構の穴・データ破壊・無言の機能不全）に当たる指摘だけ' \
    '例外 3 種に当たるかは、根拠欄の書き方によらず G が決める' \
    '直し方の行数によらず順 4 に当てず' '順 2・順 3 に当たらなければ順 5 に当てる' \
    '今直す 3 条件'
  # 30 行の語は順 4 の節だけに出る
  [ "$(grep -c '30 行' "$TRIAGE")" -eq "$(echo "$r" | grep -c '30 行')" ]
}

@test "triage (#354): row 5 asks the owner in the same round with the four points" {
  r="$(triage_row_section 5)"
  [ -n "$r" ] || { echo "no row-5 section"; return 1; }
  for token in 'マージ後に何を起こすか' '見積もり' '固定費' '推奨' 'その周で聞く' 'needs-approval' '「切り出しの確認」' 'loop-dev-agent'; do
    echo "$r" | grep -qF "$token" || { echo "missing: $token"; return 1; }
  done
}

@test "triage (#354): row 6 fires on recurrence at round 2+ ends or on fall-through from rows 3 and 4" {
  r="$(triage_row_section 6)"
  [ -n "$r" ] || { echo "no row-6 section"; return 1; }
  echo "$r" | grep -qF '2 周目以降の周の終わり'
  echo "$r" | grep -qF '順 3 の照合が差し戻し後の 2 回目も一致しない'
  echo "$r" | grep -qF '順 4 で直した指摘が 1 回で閉じない'
  echo "$r" | grep -qF '周の終わりを待たず'
}

@test "triage (#354): row 6 is ruled once per PR, counted from PR comments by exact first line over all pages" {
  r="$(triage_row_section 6)"
  echo "$r" | grep -qF '`needs-decider`'
  echo "$r" | grep -qF 'PR ごとに 1 回まで'
  echo "$r" | grep -qF '^決める役の裁定: (全部列挙してから直す|切り出す)$'
  echo "$r" | grep -qF -- '--paginate --slurp'
  echo "$r" | grep -qF '1 回目の裁定が「切り出す」だった場合も'
  echo "$r" | grep -qF '止めるかどうかの判定は G'
  echo "$r" | grep -qF '可否と根拠'
}

@test "reviewer block (#354): the no-new-findings rule has the three-exception proviso" {
  line="$(reviewer_block | grep -F '新規の指摘を出さない')"
  [ -n "$line" ]
  echo "$line" | grep -qF '例外 3 種'
  echo "$line" | grep -qF '安全機構の穴'
  echo "$line" | grep -qF '差分限定の周でも出してよい'
}

@test "convergence (#354): only an owner answer or a decider ruling opens round 3" {
  sec="$(convergence_section)"
  echo "$sec" | grep -qF '「この PR で直す」'
  echo "$sec" | grep -qF '「全部列挙してから直す」'
  echo "$sec" | grep -qF 'PR ごとに 1 回まで'
  echo "$sec" | grep -qF '例外 3 種'
}

# ===== 仕分け表の追補（issue #357 #358 #359）=====

@test "triage (#357): row 3 fixes the list comment format with a pre-fix SHA and a git grep command taking <rev>" {
  r="$(triage_row_section 3)"
  [ -n "$r" ] || { echo "no row-3 section"; return 1; }
  for token in '`## 一覧（順 3）`' '`修正前 SHA: <40 桁>`' '`検索コマンド: <コマンド>`' '<rev>' \
    '`| 軸の値 | 扱い |`' '`直した`' '`該当しない: <理由>`' \
    '修正に着手する直前の HEAD' '40 桁' '`grep -rn`'; do
    echo "$r" | grep -qF -- "$token" || { echo "missing: $token"; return 1; }
  done
  # 軸のときも修正前 SHA を書き、検索コマンドの行に軸とその全域を書く
  echo "$r" | grep -qF '場合分けの軸のときも `修正前 SHA:` の行は同じく書き'
  echo "$r" | grep -qF '`検索コマンド:` の行には軸とその全域'
  # 順 6 の「全部列挙してから直す」の一覧も同じ見出しと書式
  echo "$r" | grep -qF '順 6 の裁定「全部列挙してから直す」で W が作る一覧も、同じ見出し `## 一覧（順 3）`'
}

@test "triage (#357): row 3 checks the pre-fix SHA exists after a fetch and matches in two stages by file and line body" {
  r="$(triage_row_section 3)"
  echo "$r" | grep -qF 'git cat-file -e <修正前 SHA>^{commit}'
  echo "$r" | grep -qF '解決できないときだけ'
  # git fetch を実在確認より前に置く
  f="$(echo "$r" | grep -bo 'git fetch' | head -1 | cut -d: -f1)"
  c="$(echo "$r" | grep -bo 'git cat-file -e' | head -1 | cut -d: -f1)"
  [ -n "$f" ] && [ -n "$c" ] && [ "$f" -lt "$c" ] || { echo "fetch=$f cat-file=$c"; return 1; }
  # 2 段の照合
  echo "$r" | grep -qF '修正前 SHA で検索コマンドを実行したヒット集合が表の全行（扱いを問わない）と一致する'
  echo "$r" | grep -qF 'HEAD で同じ検索コマンドを実行し、残ったヒットがすべて、扱いが「該当しない」の行に対応する'
  echo "$r" | grep -qF '「ファイル」と「ヒットした行の本文」の組で取り、行番号では取らない'
  echo "$r" | grep -qF '件数で照合'
  echo "$r" | grep -qF '2 段目を行わない'
  echo "$r" | grep -qF '表の出し直しを求めた場合を含む'
  # 扱いが混在する組は git diff の削除行の件数で裏取りする
  echo "$r" | grep -qF '扱いが混在する組'
  echo "$r" | grep -qF 'git diff <修正前 SHA> HEAD -- <ファイル>'
  # #377 で必要数は「直した」の件数と補助表に載った「該当しない」の件数の和になった
  echo "$r" | grep -qF '「直した」の件数と、その組のうち補助表に載った「該当しない」の件数の和以上'
}

@test "triage (#377): row 3 keeps pre-fix bodies in the main table and puts rewritten not-applicable rows in a separate table" {
  r="$(triage_row_section 3)"
  for token in '`### 書き換えた該当しない行`' '`| ファイル | 行（修正前 SHA） | 修正後の本文 |`' \
    '主表の本文列は常に修正前 SHA での本文' 'ちょうど 1 つ指す' \
    '同じ `(ファイル, 行（修正前 SHA）)` を補助表に 2 回載せない' '修正後の本文が主表の本文と等しい行' \
    '補助表はこの段で使わない' \
    '補助表に載っていれば修正後の本文、載っていなければ主表の本文' \
    '検索語を含まなくなった「該当しない」行が HEAD に現れないことは不一致としない' \
    'review-hit-set.py --head <HEAD の 40 桁 SHA>' 'git fetch' \
    '主表の「該当しない」行を指さない補助表の行'; do
    echo "$r" | grep -qF -- "$token" || { echo "missing: $token"; return 1; }
  done
}

@test "review inventory (#377): the common list contract points the row-3 second stage at --head" {
  common="$(awk '/^\*\*共通一覧契約/{f=1} f&&/^\*\*/&&seen{exit} f{seen=1; print}' "${REVIEWER_BRIEF}")"
  echo "$common" | grep -qF -- '--head'
  run grep -qF '第 2 段は別に維持する' <<<"$common"
  [ "$status" -ne 0 ]
}

@test "triage (#359): the mixed paragraph handles rows 5 and 6 together, hold first, then needs-decider, then one failed" {
  mix="$(triage_section | awk '/^同じ周に順 5 の指摘と順 6 の指摘が混ざったら/{f=1} f&&/^\*\*/{exit} f')"
  [ -n "$mix" ] || { echo "no row-5/row-6 mixed paragraph"; return 1; }
  for token in '順 2〜4 の指摘を含んでもよい' '順 6・未裁定' '順 5 の指摘についてだけ' '未処理の順 6' \
    '`agent-review:failed` を付けずに Status `needs-decider` で return' '1 回の `agent-review:failed` で W に戻す' \
    '1 回の保留にまとめる' '主の回答と裁定の両方が済むまで'; do
    echo "$mix" | grep -qF -- "$token" || { echo "missing: $token"; return 1; }
  done
}

@test "triage (#358 #359): row 6 handles 'no ruling (missing input)' and does not flip to failed while row 5 is unanswered" {
  r="$(triage_row_section 6)"
  echo "$r" | grep -qF '裁定なし（入力不足）'
  echo "$r" | grep -qF '`決める役の裁定:` の PR コメントを残さず'
  echo "$r" | grep -qF '裁定の回数に数えない'
  echo "$r" | grep -qF '主がまだ回答していなければ、failed に付け替えずに保留のまま待つ'
}

@test "convergence (#359): step 6 split-off confirmation row sends unprocessed row 6 to needs-decider" {
  row="$(grep -A1 '^| \*\*切り出しの確認\*\*' "${HOLD}")"
  [ "$(echo "$row" | grep -c '未処理の順 6')" -eq 2 ] || { echo "$row"; return 1; }
  echo "$row" | grep -qF '`agent-review:failed` を付けずに Status `needs-decider` で return'
}

# ===== 一周目レビューの変更点一覧・照合表・ハンク被覆（issue #355） =====

@test "review inventory (#355): reviewer block emits the three artifacts before self-check and findings" {
  block="$(reviewer_block)"
  for token in '変更点の一覧' '照合表' 'ハンク被覆' '自己点検' '指摘'; do
    echo "$block" | grep -qF "$token" || { echo "missing: $token"; return 1; }
  done
  inventory="$(echo "$block" | grep -n '^1\. `変更点の一覧`:' | cut -d: -f1)"
  reconcile="$(echo "$block" | grep -n '^2\. `照合表`:' | cut -d: -f1)"
  hunks="$(echo "$block" | grep -n '^3\. `ハンク被覆`:' | cut -d: -f1)"
  selfcheck="$(echo "$block" | grep -n '^三表を自己点検してから指摘へ進む' | cut -d: -f1)"
  findings="$(echo "$block" | grep -n '^- 見出し:' | cut -d: -f1)"
  [ "$inventory" -lt "$reconcile" ] || return 1
  [ "$reconcile" -lt "$hunks" ] || return 1
  [ "$hunks" -lt "$selfcheck" ] || return 1
  [ "$selfcheck" -lt "$findings" ] || return 1
  echo "$block" | grep -qF '受け入れ条件'
  echo "$block" | grep -qF '検索語'
  echo "$block" | grep -qF 'git grep -n'
  echo "$block" | grep -qF '<rev> -- .'
  echo "$block" | grep -qF '全ヒット'
  echo "$block" | grep -qF '問題なし'
}

@test "review partitions (#514): prepare records sections and returns them to develop" {
  weight="$(awk '/^#### 2-0\./{f=1} f&&/^## G として/{exit} f' "$PREPARE")"
  for token in '区画' '600' '400' 'review-partitions.sh' 'レビュー重量:'; do
    echo "$weight" | grep -qF "$token" || { echo "missing: $token"; return 1; }
  done
  grep -qF -- '- 区画: <なし（二周目以降・差分限定・全体レビューの周は常に なし） |' "$PREPARE"
  grep -qF '一周目の区画:' "$PREPARE"
}

@test "review partitions (#622): prepare feeds the script via a temp file and checks the total" {
  weight="$(awk '/^#### 2-0\./{f=1} f&&/^## G として/{exit} f' "$PREPARE")"
  echo "$weight" | grep -qF 'mktemp'
  echo "$weight" | grep -qF 'review-partitions.sh < "$f"'
  echo "$weight" | grep -qF "pulls/\$N --jq '.additions+.deletions'"
  echo "$weight" | grep -qF '合計 0 行'
  ! grep -qF '| plugins/dev-workflow/scripts/review-partitions.sh' "$PREPARE" || return 1
}

@test "review partitions (#514): reviewer instructions scope every section" {
  block="$(reviewer_block)"
  for token in 'P<k>-' '区画の対象外:' '全ハンク' '<rev>' '区画 1' 'テスト・lint'; do
    echo "$block" | grep -qF "$token" || { echo "missing: $token"; return 1; }
  done
  grep -qF '区画ごとに 1 体' "$REVIEWER_BRIEF"
}

@test "review inventory (#355): common list contract is repository-wide and differs only in handling" {
  [ "$(gate_all | grep -c '^\*\*共通一覧契約')" -eq 1 ]
  [ "$(grep -c '^\*\*共通一覧契約' "$REVIEWER_BRIEF")" -eq 1 ]
  common="$(awk '/^\*\*共通一覧契約/{f=1} f&&/^\*\*/&&seen{exit} f{seen=1; print}' "$REVIEWER_BRIEF")"
  for token in '修正前 SHA: <40 桁>' 'git grep -n' '<rev> -- .' \
    '| ファイル | 行（修正前 SHA） | ヒットした行の本文 | 扱い |' \
    '本文全体' 'backtick fence' '\\' '\|' 'backtick' \
    '追跡対象パスの除外' '検索起点' '一周目' '順 3' '一致' '食い違い:' '直した' '該当しない:'; do
    echo "$common" | grep -qF -- "$token" || { echo "missing: $token"; return 1; }
  done
  r="$(triage_row_section 3)"
  echo "$r" | grep -qF '共通一覧契約'
  echo "$r" | grep -qF '| 軸の値 | 扱い |'
  echo "$r" | grep -qF '共通一覧契約の対象外'
}

@test "hit summary (#1457): the reviewer block has a separate paragraph with the pipeline, the full SHA and the floor" {
  block="$(reviewer_block)"
  summary="$(echo "$block" | awk '/^\*\*全ヒット要約/{f=1} f&&/^三表を自己点検/{exit} f')"
  [ -n "$summary" ] || { echo 'no summary paragraph'; return 1; }
  for token in '| wc -l' '| git hash-object --stdin' '`<rev>` には `修正前 SHA:` の 40 桁をそのまま入れる' \
    '全ヒット要約: <行数> 行 <ハッシュ>' '標準出力だけで完結する' 'git grep -c' \
    'PR の差分に関わるファイル' '`検索コマンド:` の行に持ち込まない' '順 3 の一覧は全行のまま' '出力をそのまま貼る' \
    '食い違い: <finding ID>' 'review-hit-set.py'; do
    echo "$summary" | grep -qF -- "$token" || { echo "missing: $token"; return 1; }
  done
  common="$(awk '/^\*\*共通一覧契約/{f=1} f&&/^\*\*/&&seen{exit} f{seen=1; print}' "$REVIEWER_BRIEF")"
  run grep -qF '全ヒット要約' <<<"$common"
  [ "$status" -ne 0 ]
  echo "$block" | grep '^2\. `照合表`:' | grep -qF '全ヒット要約'
  echo "$block" | grep '^三表を自己点検' | grep -qF '全ヒット要約で返した語の保証範囲は検索範囲と全ヒット集合の一致まで'
}

reviewer_block() {
  awk '/^\*\*レビュアー向け指示ブロック/{f=1; next} f&&/^```text$/{g=1; next} g&&/^```$/{exit} g' "$REVIEWER_BRIEF"
}

@test "hit summary (#1457): the floor in the reviewer block equals the checker constant" {
  floor="$(sed -n 's/^SUMMARY_MIN_HITS = \([0-9][0-9]*\)$/\1/p' "${PLUGIN_DIR}/scripts/review-hit-set.py")"
  [ -n "$floor" ] || { echo 'no SUMMARY_MIN_HITS'; return 1; }
  # まわりの文は固定せず、書いてある数だけを定数と比べる
  brief="$(reviewer_block | grep -oE '全ヒットが [0-9]+ 行' | grep -oE '[0-9]+' | sort -u)"
  # 文言テストではない: 手順書に書いた数とスクリプトの定数が同じかを見る
  gate="$(grep -oE '[0-9]+ 行以下の語' "${PLUGIN_DIR}/skills/pr-review-gate/stages/gate-triage.md" | grep -oE '[0-9]+' | sort -u)"
  [ "$brief" = "$floor" ] || { echo "reviewer-brief: $brief / script: $floor"; return 1; }
  [ "$gate" = "$floor" ] || { echo "gate-triage: $gate / script: $floor"; return 1; }
}

@test "review inventory (#355): inconsistency location and priority output fail closed on missing tables" {
  line="$(reviewer_block | grep -F 'diff と重なる範囲で 10 行以内')"
  echo "$line" | grep -qF '食い違い'
  echo "$line" | grep -qF 'diff 外'
  echo "$line" | grep -qF '2 か所'
  priority="$(awk '/^\*\*Codex が優先度付きの形で返したときの読み替え\*\*/{f=1} f&&/^## /{exit} f' "$REVIEWER_BRIEF")"
  for token in '変更点の一覧' '照合表' 'ハンク被覆' '不足したレビュアー出力' '完了扱いにしない'; do
    echo "$priority" | grep -qF "$token" || { echo "missing: $token"; return 1; }
  done
}

# --- Requirement: リスク宣言は 7 観点で判定し、新 3 観点も主のリスク許容待ちに流す（#373） ---

# 手順 3 の本文（`### 3. リスク宣言` から `#### 3-b.` の直前まで）
step3_body() {
  awk '/^### 3\. リスク宣言/{f=1} /^#### 3-b\./{f=0} f' "$DECLARATIONS"
}

@test "risk (#373): the 'no risk' boilerplate names all 7 viewpoints" {
  line="$(step3_body | grep '^リスクなし — ')"
  [ "$(echo "$line" | wc -l | tr -d ' ')" -eq 1 ] || { echo "$line"; return 1; }
  for w in 'プロダクトのユーザーに及ぶ影響' 'データ喪失' '課金/法務' '外部公開面の変化' \
           '資格情報' '安全ゲートの弱体化' 'エージェント権限の拡張'; do
    echo "$line" | grep -qF "$w" || { echo "missing: $w"; return 1; }
  done
  echo "$line" | grep -qF 'いずれも無い'
}

@test "risk (#373): the classification table lists the 3 new viewpoints and routes them to step 6" {
  table="$(step3_body | grep '^| \*\*')"
  for w in '資格情報' '安全ゲートの弱体化' 'エージェント権限の拡張'; do
    echo "$table" | grep '^| \*\*リスクなし\*\*' | grep -qF "$w" || { echo "missing in no-risk row: $w"; return 1; }
  done
  echo "$table" | grep '^| \*\*主のリスク許容が必要\*\*' | grep -qF '手順6へ'
  # 新 3 観点も needs-approval の経路に入ることが明記されている
  step3_body | grep -F '資格情報・安全ゲートの弱体化・エージェント権限の拡張' | grep -qF 'needs-approval'
}

@test "risk (#373): the 3 new viewpoints are defined with their boundaries" {
  body="$(step3_body)"
  echo "$body" | grep -F '**資格情報**' | grep -qF '取得・保管・利用'
  echo "$body" | grep -F '**安全ゲートの弱体化**' | grep -qF '厳しくする変更は当たらない'
  def="$(echo "$body" | grep -F '**エージェント権限の拡張**')"
  echo "$def" | grep -qF '権限'
  echo "$def" | grep -qF '外部サービス'
  echo "$def" | grep -qF '書き込み先'
}

@test "risk (#373): both templates keep line 1 heading and line 2 target HEAD" {
  blocks="$(step3_body | awk '/^```$/{if(f){f=0; n++} else {f=1; l=0}; next} f{l++; if(l<=2) print n": "l": "$0}')"
  [ "$(echo "$blocks" | grep -c '^[0-9]*: 1: ## リスク宣言$')" -eq 2 ] || { echo "$blocks"; return 1; }
  [ "$(echo "$blocks" | grep -c '^[0-9]*: 2: 対象 HEAD: <\$HEAD_SHA 40桁フル>$')" -eq 2 ] || { echo "$blocks"; return 1; }
  # 雛形の実際の位置に合わせ、必須の説明も 2 行目と書く
  step3_body | grep -qF '2 行目の `対象 HEAD:` は必須'
}

@test "risk (#381): the credential definition covers agent behavior instructions, not only code/config" {
  def="$(step3_body | grep -F -- '- **資格情報**')"
  echo "$def" | grep -qF 'エージェントへの行動指示' || { echo "$def"; return 1; }
  echo "$def" | grep -qF 'SKILL.md'
  # 安全ゲート・権限の定義も手段（コード・設定・行動指示）を問わない
  for w in '**安全ゲートの弱体化**' '**エージェント権限の拡張**'; do
    step3_body | grep -F -- "- $w" | grep -qF 'エージェントへの行動指示' || { echo "missing in: $w"; return 1; }
  done
}

# --- Requirement: 前の HEAD の許容を新しい HEAD に引き継いでよい条件（#441） ---

# 手順 3-c の本文（`#### 3-c.` から `### 4.` の直前まで）
step3c_body() {
  awk '/^#### 3-c\./{f=1} /^### 6\. /{f=0} f' "$HOLD"
}

@test "carryover (#441): the approval-needed template lists evidence files" {
  step3_body | grep -qF -- '- 根拠ファイル: <パス>, <パス>'
}

@test "carryover (#441): 3-c runs risk-carryover-check.sh and names the 4 conditions" {
  body="$(step3c_body)"
  echo "$body" | grep -qF 'risk-carryover-check.sh'
  echo "$body" | grep -qF '終了コード 0'
  echo "$body" | grep -F -- '`- 根拠ファイル:`' | grep -qF '無い宣言からは引き継げない'
  # 条件④: 対象 HEAD 行を除いて本文が同一。比較は新しい宣言を投稿する前に組み立てた本文で行う
  line="$(echo "$body" | grep -F '`対象 HEAD:` 行を除いて')"
  echo "$line" | grep -qF '同一' || { echo "$line"; return 1; }
  echo "$line" | grep -qF '投稿する前'
}

@test "carryover (#441): 3-c picks the latest declaration that has both an acceptance and an authenticity line" {
  line="$(step3c_body | grep -F '前の宣言の選び方')"
  echo "$line" | grep -qF '`主の回答: 許容 — `'
  echo "$line" | grep -qF '`主の回答: 許容（引き継ぎ） — `'
  echo "$line" | grep -qF '`真正性確認: 済`'
  echo "$line" | grep -qF '最新 1 件'
  echo "$line" | grep -qF '`対象 HEAD:`'
}

@test "carryover (#479): 3-c does not carry over when a later declaration has any owner answer line, and hold-resume records a refusal" {
  line="$(step3c_body | grep -F '前の宣言の選び方')"
  echo "$line" | grep -qF '選んだ宣言より後の `## リスク宣言` コメントに `主の回答:` で始まる行が 1 つでもあれば'
  echo "$line" | grep -qF '`主の回答: 許容しない — `'
  echo "$line" | grep -qF '回答の中身を問わない'
  echo "$line" | grep -qF '引き継がず手順 6 で主に聞く'
  line="$(grep -F '| | 不許容 |' "$PLUGIN_DIR/skills/pr-review-gate/stages/hold-resume.md")"
  echo "$line" | grep -qF '`主の回答: 許容しない — <回答リンク>`'
  echo "$line" | grep -qF '追記'
}

@test "carryover (#441): 3-c states it is the only exception to 'do not reuse previous passes'" {
  line="$(step3c_body | grep -F '唯一の例外')"
  echo "$line" | grep -qF '主への質問だけ'
  echo "$line" | grep -qF '前回の合格部分を流用しない'
  echo "$line" | grep -qF '`stages/triage-convergence.md` の「W の修正後の再レビュー」'
  echo "$line" | grep -qF 'W の修正後の再レビュー'
  for w in '手順 2 のレビュー' '手順 4 の証拠' '仕様宣言'; do
    echo "$line" | grep -qF "$w" || { echo "missing: $w"; return 1; }
  done
}

@test "carryover (#441): 3-c has the 3 anti-fabrication conditions" {
  body="$(step3c_body)"
  echo "$body" | grep -F '真正性確認: 済' | grep -qF '前の宣言'
  echo "$body" | grep -F '元の直接の回答' | grep -qF '引き継ぎの記録'
  echo "$body" | grep -F '引き継ぐたびに' | grep -qF '真正性確認'
}

@test "carryover (#441): 3-c shows the 4 appended lines and no full declaration example" {
  # bash の呼び方のブロックを除き、追記行の書式ブロックだけを取り出す
  block="$(step3c_body | awk '/^```[a-z]+$/{b=1; next} b&&/^```$/{b=0; next} b{next} /^```$/{f=!f; next} f')"
  echo "$block" | grep -q '^主の回答: 許容（引き継ぎ） — <元の直接の回答リンク>'
  echo "$block" | grep -q '^引き継ぎ元: <前の HEAD の 40 桁フル SHA> の宣言 '
  echo "$block" | grep -q '^引き継ぎの根拠: risk-carryover-check.sh 終了コード '
  echo "$block" | grep -q '^真正性確認: 済 — '
  [ "$(echo "$block" | wc -l | tr -d ' ')" -eq 4 ] || { echo "$block"; return 1; }
  ! step3c_body | grep -q '^## リスク宣言$' || return 1
}

@test "carryover (#694): exit 3 is accepted only after a whole-PR re-review at the new HEAD" {
  body="$(step3c_body)"
  cond1="$(echo "$body" | awk '/^1\. スクリプトが終了コード 0/{f=1} /^2\. /{f=0} f')"
  [ -n "$cond1" ] || { echo "condition 1 not found"; return 1; }
  echo "$cond1" | grep -qF '終了コード 3'
  echo "$cond1" | grep -qF 'PR 全体を見た'
  echo "$cond1" | grep -F '`固定 HEAD:`' | grep -qF '新しい HEAD'
  echo "$cond1" | grep -qF '差分限定の再レビュー'
  # HEAD 一致・重量 full・仕分けコメントの不在だけからは推定しない（#694 の仕様レビュー SHOULD_FIX）
  line="$(echo "$cond1" | grep -F '推定しない')"
  for w in 'HEAD の一致' 'レビュー重量: full' '仕分けコメントが無い'; do
    echo "$line" | grep -qF "$w" || { echo "missing: $w"; return 1; }
  done
}

@test "carryover (#694): the script call block documents exit 3 and RESOLVED_OUTSIDE_ALLOWLIST" {
  call="$(step3c_body | awk '/^```bash/{f=1; next} f&&/^```$/{f=0} f')"
  echo "$call" | grep -qF 'RESOLVED_OUTSIDE_ALLOWLIST='
  echo "$call" | grep -qF 'if-rereviewed'
  echo "$call" | grep -qF '3 = '
}

@test "carryover (#694): the evidence line records the outside-allowlist files and the re-review fixed HEAD" {
  block="$(step3c_body | awk '/^```[a-z]+$/{b=1; next} b&&/^```$/{b=0; next} b{next} /^```$/{f=!f; next} f')"
  line="$(echo "$block" | grep '^引き継ぎの根拠: ')"
  for w in '終了コード <0・3・4 のどれか>' '許可リスト外' '取り直しのレビュー' '固定 HEAD <40 桁フル SHA>' '終了コード 0 のとき: 不要'; do
    echo "$line" | grep -qF "$w" || { echo "missing: $w"; return 1; }
  done
}

@test "carryover (#694): when exit 3 cannot be backed by a whole review, step 6 gets the RESOLVED_OUTSIDE_ALLOWLIST lines" {
  step3c_body | grep -F '手順6で主に聞く' | grep -qF 'RESOLVED_OUTSIDE_ALLOWLIST='
}

@test "carryover (#441): when carryover fails, 3-c routes to step 6 with the NG lines" {
  step3c_body | grep -F '`NG:`' | grep -qF '手順6'
}

@test "carryover (#441): step 5 treats a carried-over declaration as accepted" {
  step5_tbl="$(awk '/^### 5\. /{f=1} /^### 6\. /{f=0} f' "${PASS_STAGE}" | grep '^| ')"
  row="$(echo "$step5_tbl" | grep -F '引き継ぎ')"
  echo "$row" | grep -qF '3-c'
  echo "$row" | grep -qF '| 可 |'
}

@test "carryover (#441): step 6 resume table points to 3-c when HEAD moved" {
  row="$(awk '/^### 6\. /{f=1} f' "${HOLD}" | grep -F '| **リスク許容待ち**')"
  echo "$row" | grep -qF '3-c'
  echo "$row" | grep -qF 'HEAD が動いた'
}

@test "carryover (#1238): 3-c opens with the risk-content purpose covering the PR's own fixes" {
  first="$(step3c_body | grep -F '手順 3 で「主のリスク許容が必要」と判定し')"
  echo "$first" | grep -qF 'リスクの中身' || { echo "$first"; return 1; }
  echo "$first" | grep -qF 'PR 自身の修正'
}

# 受け入れ条件（#1329）: main の取り込みだけ（PR_COMMITS=0）なら、取り直しのレビューの範囲・判定役によらず引き継ぐ
@test "carryover (#1329): 3-c purpose says a main-merge-only move carries over regardless of re-review scope and judge" {
  line="$(step3c_body | grep -F 'PR_COMMITS=0' | grep -F '#1329')"
  [ "$(printf '%s\n' "$line" | grep -c .)" -eq 1 ] || { echo "$line"; return 1; }
  echo "$line" | grep -qF '手順 3 で「主のリスク許容が必要」と判定し' || { echo "$line"; return 1; }
  for w in '取り直しのレビュー' '判定役' '引き継ぐ'; do
    echo "$line" | grep -qF "$w" || { echo "missing: $w"; return 1; }
  done
}

@test "carryover (#1329): conditions 1 and 4 are not required for exit 0 with PR_COMMITS=0" {
  body="$(step3c_body)"
  cond1="$(echo "$body" | awk '/^1\. スクリプトが終了コード 0/{f=1} /^2\. /{f=0} f')"
  # 条件 1 の括弧書き（終了コード 0 の意味）が PR_COMMITS=0 の場合も書く
  echo "$cond1" | head -1 | grep -qF '`PR_COMMITS=0` なら' || { echo "$cond1" | head -1; return 1; }
  line="$(echo "$cond1" | grep -F 'PR_COMMITS=0' | grep -F 'RESOLVED_OUTSIDE_ALLOWLIST=')"
  echo "$line" | grep -qF 'PR 全体を見た取り直しのレビューを求めない' || { echo "$cond1"; return 1; }
  cond4="$(echo "$body" | grep -F '`対象 HEAD:` 行を除いて')"
  echo "$cond4" | grep -F 'PR_COMMITS=0' | grep -qF '求めない' || { echo "$cond4"; return 1; }
}

@test "carryover (#1329): the evidence line has the not-compared choice for PR_COMMITS=0 and keeps 4 lines" {
  block="$(step3c_body | awk '/^```[a-z]+$/{b=1; next} b&&/^```$/{b=0; next} b{next} /^```$/{f=!f; next} f')"
  line="$(echo "$block" | grep '^引き継ぎの根拠: ')"
  echo "$line" | grep -qF 'PR_COMMITS=0 のとき: 比べず（PR 自身の commit 0 件）' || { echo "$line"; return 1; }
  [ "$(echo "$block" | wc -l | tr -d ' ')" -eq 4 ] || { echo "$block"; return 1; }
}

@test "carryover (#1238): exit 4 goes to step 6 with the EVIDENCE_PR_CHANGED lines and the judge's or skip reason" {
  line="$(step3c_body | grep -F '終了コード 4 のときは' | grep -F '手順6')"
  [ -n "$line" ] || { echo "no exit-4 step-6 sentence"; return 1; }
  echo "$line" | grep -qF 'EVIDENCE_PR_CHANGED='
  # 判定が「変わった」「判断できない」・上限超え・判定役を起こせないときの理由を添える
  for w in '`引き継ぎ判定: 変わった`' '`引き継ぎ判定: 判断できない`' '100 行を超えた' '判定役を起こせない' '判定役に比べさせなかった理由'; do
    echo "$line" | grep -qF -- "$w" || { echo "missing: $w"; return 1; }
  done
}

@test "carryover judge (#1238): condition 1 accepts exit 4 only with a 'same' record (and the whole-PR review when outside-allowlist)" {
  cond1="$(step3c_body | awk '/^1\. スクリプトが終了コード 0/{f=1} /^2\. /{f=0} f')"
  line="$(echo "$cond1" | grep -F '終了コード 4')"
  echo "$line" | grep -qF '`引き継ぎ判定: 同じ`' || { echo "$line"; return 1; }
  echo "$line" | grep -qF 'RESOLVED_OUTSIDE_ALLOWLIST='
  echo "$line" | grep -qF '終了コード 3 と同じ'
  echo "$line" | grep -qF '判定役に比べさせなかったときは条件 1 を満たさない'
}

@test "carryover judge (#1238): the judge runs only after conditions 2-4, the whole-PR review check and the 100-line cap" {
  line="$(judge_body | grep -F '回す条件')"
  [ -n "$line" ] || { echo "no run-condition line"; return 1; }
  for w in '終了コード 4' '条件 2〜4' 'RESOLVED_OUTSIDE_ALLOWLIST=' 'PR 全体を見た' 'EVIDENCE_DIFF_LINES=' '100 以下' '100 ちょうどは判定させる' '判定役を起こさず手順6で主に聞く'; do
    echo "$line" | grep -qF -- "$w" || { echo "missing: $w"; return 1; }
  done
}

@test "carryover judge (#1238): the reply's first line is one of three forms; anything else is 'cannot judge' with no retry" {
  body="$(judge_body)"
  req="$(echo "$body" | grep -F '依頼文')"
  for w in '`引き継ぎ判定: 同じ`' '`引き継ぎ判定: 変わった`' '`引き継ぎ判定: 判断できない`' '2 行目以降に理由'; do
    echo "$req" | grep -qF -- "$w" || { echo "missing: $w"; return 1; }
  done
  # 「同じ」の意味
  same="$(echo "$body" | grep -F '「同じ」は')"
  for w in 'リスク内容' '該当する観点' '発生条件' '影響範囲と戻し方'; do
    echo "$same" | grep -qF "$w" || { echo "missing: $w"; return 1; }
  done
  line="$(echo "$body" | grep -F '3 形のどれにも一致しなければ')"
  echo "$line" | grep -qF '「判断できない」' || { echo "$line"; return 1; }
  echo "$line" | grep -qF '依頼し直さない'
}

@test "carryover judge (#1238): only the latest record matching both HEADs and the evidence files (as a set) is used" {
  line="$(judge_body | grep -F '記録の選び方')"
  [ -n "$line" ] || { echo "no record-selection line"; return 1; }
  for w in '`前 HEAD:`' '`新しい HEAD:`' '`根拠ファイル:`' 'EVIDENCE_PR_CHANGED=' '前後の空白を除い' '順序を問わず同じ集合' '最新 1 件' '起こし直さない' '一致しない記録は使わない' '一致しない記録は「判断できない」と同じに扱う'; do
    echo "$line" | grep -qF -- "$w" || { echo "missing: $w"; return 1; }
  done
  judge_body | grep -F '`根拠ファイル:`' | grep -qF 'カンマ区切り'
}

@test "carryover judge (#1238): who starts the judge: the gate itself, develop's G returns needs-carryover-judge, the bundled G does not" {
  line="$(judge_body | grep -F '起こすセッションの区別')"
  [ -n "$line" ] || { echo "no session line"; return 1; }
  echo "$line" | grep -qF 'develop の外のメインセッション'
  echo "$line" | grep -qF 'ゲート自身'
  echo "$line" | grep -qF 'Status `needs-carryover-judge`・`次の段: 合格処理`'
  echo "$line" | grep -qF '宣言を投稿せず'
  echo "$line" | grep -qF '`needs-approval` も付けず'
  echo "$line" | grep -qF '`段: 一括（従来経路）`'
  echo "$line" | grep -qF '従来経路の一括の G（`段: 一括（従来経路）`）は判定役を起こさず手順6で主に聞く'
}

@test "carryover judge (#1238): when depleted, the side that starts the judge posts the 'cannot judge' record; develop's G does not post it" {
  dep="$(judge_body | grep -F 'SHARED_BUDGET_MODE=depleted')"
  [ -n "$dep" ] || { echo "no depleted line"; return 1; }
  echo "$dep" | grep -qF '判定役を起こさず'
  echo "$dep" | grep -qF '`引き継ぎ判定: 判断できない`'
  echo "$dep" | grep -qF '判定役を起こさなかった（共有枠 depleted）'
  echo "$dep" | grep -qF '判定役を起こす側（develop の外のメインセッションではゲート自身、develop では本体）'
  echo "$dep" | grep -qF '自分で投稿しない'
}

@test "carryover judge (#1238): the evidence line can record exit 4 with the PR-changed files, line count, verdict and record link (still 4 lines)" {
  block="$(step3c_body | awk '/^```[a-z]+$/{b=1; next} b&&/^```$/{b=0; next} b{next} /^```$/{f=!f; next} f')"
  # 4 行のままであること（#441 の 4 行のテストと同じ検査。終了コード 4 の欄を足しても行が増えないことをこの位置でも示す）
  [ "$(echo "$block" | wc -l | tr -d ' ')" -eq 4 ] || { echo "$block"; return 1; }
  line="$(echo "$block" | grep '^引き継ぎの根拠: risk-carryover-check.sh 終了コード ')"
  for w in '終了コード <0・3・4 のどれか>' 'EVIDENCE_MAIN_ONLY' 'EVIDENCE_PR_CHANGED' 'EVIDENCE_DIFF_LINES' '判定 同じ' '判定の記録のリンク' '該当するものを並べて書く'; do
    echo "$line" | grep -qF "$w" || { echo "missing: $w"; return 1; }
  done
}

@test "carryover judge (#1238): G as develop has a needs-carryover-judge section and a return heading for it" {
  nc="$(awk '/^### needs-carryover-judge のとき/{f=1;next} /^### |^```$/{f=0} f' "$HOLD")"
  [ -n "$nc" ] || { echo "no needs-carryover-judge section"; return 1; }
  for w in '前 HEAD' '新しい HEAD' '40 桁' '前の宣言のコメントのリンク' 'EVIDENCE_PR_CHANGED=' 'EVIDENCE_DIFF_LINES='; do
    echo "$nc" | grep -qF -- "$w" || { echo "missing: $w"; return 1; }
  done
  grep -E '^### return の書式' "$HOLD" | grep -qF 'needs-carryover-judge'
  line="$(grep -F -- '- **許容済みの PR で HEAD が動いたとき**' "$HOLD")"
  echo "$line" | grep -qF '終了コード 4' || { echo "$line"; return 1; }
  echo "$line" | grep -qF '`needs-carryover-judge`'
}

@test "carryover (#1238): the evidence line records the PR's own commits and main-only evidence changes" {
  block="$(step3c_body | awk '/^```[a-z]+$/{b=1; next} b&&/^```$/{b=0; next} b{next} /^```$/{f=!f; next} f')"
  line="$(echo "$block" | grep '^引き継ぎの根拠: ')"
  for w in 'PR 自身の commit' 'EVIDENCE_MAIN_ONLY'; do
    echo "$line" | grep -qF "$w" || { echo "missing: $w"; return 1; }
  done
}

# ===== 周の終わりに残った指摘を直し方の判定に回す（issue #722）=====

@test "fix-check (#722): the end-of-round paragraph sends rows 2-4-only leftovers to the fix-check" {
  p="$(triage_section | grep -F '2 周目以降の周の終わり')"
  [ -n "$p" ] || { echo "no end-of-round paragraph"; return 1; }
  echo "$p" | grep -qF '順 6 を除いた全件が 1 周目なら順 2〜4'
  echo "$p" | grep -qF '`needs-fix-check`'
  echo "$p" | grep -qF '順 5'
}

@test "fix-check (#722): mixed with row 6, count rulings first; if used up, everything goes to one row-5 hold" {
  p="$(grep -F '直し方の判定に回す指摘と順 6 の指摘' "$TRIAGE")"
  [ -n "$p" ] || { echo "no mixed paragraph for fix-check and row 6"; return 1; }
  echo "$p" | grep -qF '^決める役の裁定:'
  echo "$p" | grep -qF '1 件以上なら'
  echo "$p" | grep -qF '1 回の保留にまとめる'
  echo "$p" | grep -qF '直し方の判定を先にする'
  echo "$p" | grep -qF '`needs-decider`'
}

@test "fix-check (#722): G as develop has a needs-fix-check section and a return heading for it" {
  nf="$(awk '/^### needs-fix-check のとき/{f=1;next} /^### |^```$/{f=0} f' "$TRIAGE")"
  [ -n "$nf" ] || { echo "no needs-fix-check section"; return 1; }
  echo "$nf" | grep -qF '仮の順'
  echo "$nf" | grep -qF '仕分けの PR コメント URL'
  echo "$nf" | grep -qF '順 6・未裁定'
  grep -E '^### return の書式' "$TRIAGE" | grep -qF 'needs-fix-check'
  # 判定を受け取った照合と振り分けの G の入力
  line="$(grep -F '直し方の判定の受領' "$TRIAGE")"
  [ -n "$line" ] || { echo "no fix-check receipt line"; return 1; }
  echo "$line" | grep -qF '仕分け欄'
  echo "$line" | grep -qF '仮の順'
  echo "$line" | grep -qF '`needs-decider`'
  echo "$line" | grep -qF '順 5'
}

@test "fix-check (#722): the re-review line opens round 3 only under the three conditions" {
  line="$(grep -F 'W の修正後の再レビュー' "$TRIAGE" | grep -F '3 周目に入るのは')"
  [ -n "$line" ]
  echo "$line" | grep -qF '直し方の判定・主の回答・決める役の裁定のどれか'
}

# --- Requirement: 合格条件は会話で受けた許容を正式な回答として受け付ける（#721） ---

step5_body() { awk '/^### 5\. /{f=1} /^### 6\. /{f=0} f' "${PASS_STAGE}"; }

@test "conversation reply (#721): step 5 has the conversation record format and the script check" {
  body="$(step5_body)"
  echo "$body" | grep -qF '主の回答: 許容 — 会話で受領（セッション <セッション ID> / <日時>）原文: <原文>'
  echo "$body" | grep -qF 'owner-reply-check.sh <セッション ID> <原文>'
  echo "$body" | grep -qF '真正性確認: 済 — 確認者 <エージェント名> / <日時>（owner-reply-check.sh 終了コード 0）'
}

@test "conversation reply (#721): step 5 table treats a conversation record as accepted" {
  row="$(step5_body | grep '^| ' | grep -F '会話で受領')"
  echo "$row" | grep -qF '| 可 |'
}

@test "conversation reply (#721): step 5 reads intent from the full text with the same timestamp, not the excerpt" {
  body="$(step5_body)"
  echo "$body" | grep -F '同じ timestamp' | grep -qF '全文'
  echo "$body" | grep -F '終了コード 0 でも' | grep -qF '合格させない'
  echo "$body" | grep -qF '`許容しない`'
}

@test "conversation reply (#721): exit 2 routes to a PR comment or /develop on the same PC" {
  step5_body | grep -F 'exit 2' | grep -qF '/develop <記録先> 許容する'
}

@test "conversation reply (#721): hold.md does not ask the owner for a PR comment after a conversation reply" {
  grep -qF '会話で返事を受けたときは、主に PR へのコメントを求めない' "$HOLD"
}

@test "conversation reply (#721): step 6 resume row for risk acceptance handles a conversation record" {
  row="$(awk '/^### 6\. /{f=1} f' "${HOLD}" | grep -F '| **リスク許容待ち**' | head -1)"
  echo "$row" | grep -qF '会話で受領'
}

@test "conversation reply (#721): 3-c condition 3 accepts a conversation reply and rechecks with the script" {
  cond3="$(step3c_body | grep '^3\. ')"
  echo "$cond3" | grep -qF '会話で受領'
  echo "$cond3" | grep -qF 'owner-reply-check.sh'
  echo "$cond3" | grep -F '終了コード 0 でも' | grep -qF '同じ timestamp'
  echo "$cond3" | grep -qF '`許容しない`'
}

@test "conversation reply (#721): step 5 binds the matched reply to this declaration (later than it, not about another PR)" {
  body="$(step5_body)"
  echo "$body" | grep -F '宣言コメントの作成日時' | grep -qF 'より後'
  echo "$body" | grep -F '別の PR' | grep -qF '合格させない'
}

@test "conversation reply (#721): 3-c condition 3 rechecks the binding against the first declaration" {
  cond3="$(step3c_body | grep '^3\. ')"
  echo "$cond3" | grep -F '最初の宣言' | grep -qF 'より後'
}

@test "conversation reply (#721): step 5 table does not fail a declaration only because the answer link is missing" {
  ! step5_body | grep '^| ' | grep -qF '回答リンクが無い' || return 1
  step5_body | grep '^| ' | grep -F '不可' | grep -qF 'いずれの許容済み条件も満たさない'
}

# --- Requirement: issue が目的として書いた効果は issue で承認済みとして主に聞き直さない（#723） ---

# 手順 3 の「issue で承認済み」の節（`#### issue で承認済み` から `#### 3-b.` の直前まで）
issue_approved_section() { awk '/^#### issue で承認済み/{f=1} /^\*\*issue で承認済みの確かめ直し/{f=0} /^#### 3-b\./{f=0} f' "$DECLARATIONS"; }

@test "issue approved (#723): declarations.md names the state and limits it to the 3 categories" {
  [ "$(grep -c 'issue で承認済み' "$DECLARATIONS")" -ge 1 ]
  sec="$(issue_approved_section)"
  [ -n "$sec" ] || { echo "section not found"; return 1; }
  # 手順 3 の本文（step3_body）の中に置かれている
  step3_body | grep -q '^#### issue で承認済み'
  echo "$sec" | grep -qF '資格情報への接触・安全ゲートの弱体化・エージェント権限の拡張の 3 分類だけ'
}

@test "issue approved (#723): the 4 outward categories are asked even if the issue states them" {
  line="$(issue_approved_section | grep -F '外部公開面の変化・データ喪失・課金/法務・プロダクトのユーザーに及ぶ影響')"
  echo "$line" | grep -qF 'issue に書いてあっても主に聞く' || { echo "$line"; return 1; }
  issue_approved_section | grep -F '1 つでも' | grep -qF '宣言全体を手順6で主に聞く'
}

@test "issue approved (#723): the 3 conditions are listed" {
  sec="$(issue_approved_section)"
  c1="$(echo "$sec" | grep '^1\. ')"; c2="$(echo "$sec" | grep '^2\. ')"; c3="$(echo "$sec" | grep '^3\. ')"
  echo "$c1" | grep -qF '目的' && echo "$c1" | grep -qF '引用' || { echo "c1: $c1"; return 1; }
  for w in 'owner-reply-check.sh' '終了コード 0' '起票の承認' '`/develop <番号>`' 'lastEditedAt'; do
    echo "$c2" | grep -qF "$w" || { echo "c2 missing: $w"; return 1; }
  done
  echo "$c3" | grep -qF '実装中に発覚した影響ではない' && echo "$c3" | grep -qF '`issue 記載済み`' || { echo "c3: $c3"; return 1; }
}

@test "issue approved (#723): /develop evidence checks the number boundary in command-args" {
  line="$(issue_approved_section | grep -F '`<command-args>` の直後')"
  echo "$line" | grep -qF '`#<番号>`' || { echo "$line"; return 1; }
  echo "$line" | grep -qF '`</command-args>`'
  echo "$line" | grep -qF 'MATCH:'
}

@test "issue approved (#723): the filing session is only a log whose first URL line is the create command's tool_result" {
  sec="$(issue_approved_section)"
  line="$(echo "$sec" | grep -F '初出行')"
  for w in '`gh issue create`' '`gh api -X POST repos/<R>/issues`' 'tool_result' '`gh issue view`' '`/develop` の引数'; do
    echo "$line" | grep -qF "$w" || { echo "missing: $w"; echo "$line"; return 1; }
  done
  # 探し先はスクリプトと同じ式で、subagents/ の下は見ない
  echo "$sec" | grep -F 'grep -l' | grep -F 'OWNER_REPLY_PROJECTS_DIR' | grep -qF 'subagents/'
  echo "$sec" | grep -F '候補が 0 件' | grep -qF '手順6で主に聞く'
}

@test "issue approved (#723): slash-command lines are not used as the filing approval" {
  issue_approved_section | grep -F '`<command-name>` を含む行' | grep -qF '使わない'
}

@test "issue approved (#723): an epic's filing approval covers children filed later in the same session only" {
  line="$(issue_approved_section | grep -F 'エピックの起票の承認')"
  echo "$line" | grep -qF '同じセッション' || { echo "$line"; return 1; }
  echo "$line" | grep -qF '別のセッション'
  echo "$line" | grep -qF '証拠にならない'
}

# --- #802（PR #801 のゲート指摘 F1）: 起票承認の返事を、返事が答えた起票の提案と issue の目的・効果に結び付ける ---

# 「起票の承認」の箇条（`- **起票の承認**` から次の `当てない issue` の段落の直前まで）
filing_approval_block() { issue_approved_section | awk '/^- \*\*起票の承認\*\*/{f=1} /^当てない issue/{f=0} f'; }

@test "issue approved (#802): the last owner message is only a candidate; the answered proposal must contain the purpose and each quoted effect" {
  blk="$(filing_approval_block)"
  [ -n "$blk" ] || { echo "block not found"; return 1; }
  echo "$blk" | grep -F '主の発言のうち、最後のもの' | grep -qF '候補' || { echo "$blk"; return 1; }
  line="$(echo "$blk" | grep -F '返事が答えた起票の提案')"
  for w in '会話から特定' 'issue の目的' '引用した各効果' '特定できない' '証拠にせず手順6で主に聞く'; do
    echo "$line" | grep -qF "$w" || { echo "missing: $w"; echo "$line"; return 1; }
  done
}

@test "issue approved (#802): negative example - an OK to another proposal before the target issue was filed is not evidence" {
  line="$(filing_approval_block | grep -F '負例')"
  echo "$line" | grep -qF 'README の誤字修正' || { echo "$line"; return 1; }
  echo "$line" | grep -qF '安全ゲートを撤去する issue'
  echo "$line" | grep -qF '起票の承認の証拠にならない'
}

@test "issue approved (#802): positive example - an OK to the target proposal is evidence" {
  line="$(filing_approval_block | grep -F '正例')"
  echo "$line" | grep -qF '安全ゲート X を撤去する issue を起票しますか' || { echo "$line"; return 1; }
  echo "$line" | grep -qF '引用した効果を含む'
  echo "$line" | grep -qF '起票の承認の証拠になる'
  ! echo "$line" | grep -qF '証拠にならない' || return 1
}

@test "issue approved (#802): an epic's child counts only within the approved proposal" {
  line="$(issue_approved_section | grep -F 'エピックの起票の承認')"
  echo "$line" | grep -qF '承認された提案の範囲内' || { echo "$line"; return 1; }
  echo "$line" | grep -qF '範囲外なら証拠にせず手順6'
}

@test "issue approved (#802): pass.md step 5 rechecks the answered proposal against the issue" {
  rc="$(step5_body | grep -F '確かめ直す' | grep -F 'issue で承認済み')"
  for w in '返事が答えた起票の提案' '引用した各効果' '承認された提案の範囲内'; do
    echo "$rc" | grep -qF "$w" || { echo "recheck missing: $w"; return 1; }
  done
}

@test "issue approved (#723): exclusions name agent-proposed, unapproved agent issues, EPIC_DISPATCH_PARENT_EPIC and --unmanned" {
  sec="$(issue_approved_section)"
  echo "$sec" | grep -F '`agent-proposed`' | grep -qF '主の承認の記録が無い'
  echo "$sec" | grep -qF '`EPIC_DISPATCH_PARENT_EPIC`'
  echo "$sec" | grep -qF '`--unmanned`'
  echo "$sec" | grep -F '保留や却下' | grep -qF '数えない'
}

@test "issue approved (#723): unmanned runs and paths without a post-report destination do not apply it (declarations and pass)" {
  for f in "$DECLARATIONS" "$PASS_STAGE"; do
    line="$(grep -F '無人運用（loop-dev-agent' "$f" | grep -F 'issue で承認済み')"
    echo "$line" | grep -qF '主に事後報告を届ける先が無い経路' || { echo "$f: $line"; return 1; }
    echo "$line" | grep -qF '当てない' || { echo "$f: $line"; return 1; }
  done
}

@test "issue approved (#723): step 3 table routes an issue-approved declaration to step 4 and keeps step 6" {
  row="$(step3_body | grep '^| \*\*主のリスク許容が必要\*\*')"
  echo "$row" | grep -qF 'issue で承認済みなら手順 4 へ' || { echo "$row"; return 1; }
  echo "$row" | grep -qF '手順6へ'
}

@test "issue approved (#723): the exit of declarations.md tries 3-c, then issue approved, then step 6" {
  line="$(awk '/^## 出口/{f=1; next} /^## /{f=0} f' "$DECLARATIONS" | grep -F 'issue で承認済み')"
  [ -n "$line" ] || { echo "no exit line"; return 1; }
  echo "$line" | awk '{a=index($0,"3-c"); b=index($0,"issue で承認済み"); c=index($0,"手順 6"); exit !(a>0 && b>a && c>b)}' || { echo "$line"; return 1; }
  echo "$line" | grep -qF '先に当たったほうだけ'
}

@test "issue approved (#723): step 5 table accepts it and the recheck line format is fixed" {
  row="$(step5_body | grep '^| ' | grep -F 'issue で承認済み')"
  echo "$row" | grep -qF '| 可 |' || { echo "$row"; return 1; }
  body="$(step5_body)"
  echo "$body" | grep -qF '確かめ直し: 済 — 確認者 <エージェント名> / <日時>（手順 5）'
  echo "$body" | grep -F '`真正性確認: 済` の行は足さない' | grep -qF '前の宣言の選び方'
  rc="$(echo "$body" | grep -F '確かめ直す' | grep -F 'issue で承認済み')"
  for w in 'owner-reply-check.sh' '`agent-proposed`' '`lastEditedAt`' '`EPIC_DISPATCH_PARENT_EPIC`' '`--unmanned`' '事後報告を届ける先' '手順6'; do
    echo "$rc" | grep -qF "$w" || { echo "recheck missing: $w"; return 1; }
  done
}

@test "issue approved (#723): hold.md does not carry over an issue-approved declaration and states unmet conditions" {
  grep -F 'issue で承認済み' "$HOLD" | grep -qF '引き継ぎの元にしない'
  awk '/^## 入口/{f=1; next} /^## /{f=0} f' "$HOLD" | grep -qF 'issue で承認済み'
  awk '/^### 6\. /{f=1} f' "$HOLD" | grep '^3\. ' | grep -qF '満たさなかった条件'
}

# --- Requirement: 合格条件の許容の形は主から直接・禁止の一覧・issue で承認済みの 3 つ（#2124。#1059・#1293 の親経由・委任の形を置き換え） ---
# 照合の対象は手順書（pass.md・declarations.md・hold-resume.md・carryover.md）の文だけで、openspec の spec の文言は照合しない。

denylist_body() { step5_body | awk '/^\*\*禁止の一覧の許容（エピックの子）\*\*/{f=1} /^\*\*issue で承認済みの確かめ直し/{f=0} f'; }

@test "denylist acceptance (#2124): step 5 names the three acceptance forms plus carryover and the no-point check" {
  step5_body | grep -qF '許容の形は、主から直接（許容回答リンク、または同じセッションの会話で受領）・禁止の一覧・issue で承認済みの 3 つで、ほかに前の HEAD からの引き継ぎ（手順 3-c）と `論点なしの確認: 通す` がある'
  row="$(step5_body | grep '^| ' | grep -F '禁止の一覧の許容を同コメントに追記済み')"
  echo "$row" | grep -qF '| 可 |'
  ! step5_body | grep -qF '親経由で受領' || return 1
}

@test "denylist acceptance (#2124): G checks pr-risk on the child's copy and counts sanctuary files by the +sanctuary lines of show, then appends the denylist line" {
  body="$(denylist_body)"
  echo "$body" | grep -qF '`EPIC_DISPATCH_PARENT_EPIC` が設定されている'
  echo "$body" | grep -qF 'epic-denylist.sh check pr-risk'
  echo "$body" | grep -qF '`EPIC_DENYLIST_FILE`'
  echo "$body" | grep -qF '`+sanctuary<TAB><パス>` の行があるファイルだけ'
  echo "$body" | grep -qF '`check sanctuary` の終了コードは見ない'
  ! echo "$body" | grep -qF 'check sanctuary --target' || return 1
  # declarations.md 3-0 の主が個別に許したファイルも同じ数え方
  l="$(grep -F -- '- **主が個別に許したファイル**' "$PLUGIN_DIR/skills/pr-review-gate/declarations.md")"
  echo "$l" | grep -qF '引数なしの `epic-denylist.sh show` の出力に `+sanctuary<TAB><パス>` の行があるもの'
  echo "$l" | grep -qF '`check sanctuary` の終了コードは見ない'
  ! echo "$l" | grep -qF 'check sanctuary --target' || return 1
  echo "$body" | grep -qF '主の回答: 許容 — 禁止の一覧（pr-risk が子 #<N> の一覧に無い。<show が出すコメントの URL>）'
  echo "$body" | grep -qF '親の会話ログも停止の記録も読まない'
}

@test "denylist acceptance (#2124): a denied item holds the PR and a moved HEAD redoes the check instead of carrying it over" {
  body="$(denylist_body)"
  echo "$body" | grep -F 'exit 1・exit 2' | grep -qF '保留（手順 6）'
  echo "$body" | grep -qF '手順 3-c の引き継ぎは使わない'
  grep -qF '`主の回答: 許容 — 禁止の一覧（…）` の記録は主の直接の回答ではないので引き継がない' "$PLUGIN_DIR/skills/pr-review-gate/stages/carryover.md"
}

@test "denylist acceptance (#2124): the hold resume row re-runs the denylist check when the parent asks to wake G" {
  row="$(grep -F '| **リスク許容待ち**' "$PLUGIN_DIR/skills/pr-review-gate/stages/hold-resume.md")"
  echo "$row" | grep -qF '保留の解除の G を起こして'
  echo "$row" | grep -qF '「禁止の一覧の許容（エピックの子）」'
  ! echo "$row" | grep -qF '親経由で受領' || return 1
}

@test "denylist acceptance (#2124): 3-c line 1 has only the answer link and the conversation forms" {
  c="$PLUGIN_DIR/skills/pr-review-gate/stages/carryover.md"
  grep -qF '1 行目の形は回答リンクと `会話で受領` の 2 つ' "$c"
  ! grep -qF '親経由で受領' "$c" || return 1
}

@test "end-of-round condition (#1486): it runs before rows 5, 6 and the fix-check without changing the verdict" {
  p="$(end_cond_para)"
  echo "$p" | grep -qF '順 6・直し方の判定・順 5 の振り分けより先に'
  echo "$p" | grep -qF '止めるかどうかの判定は変えない'
  grep -F '止める指摘が1件でも残ったら' "$TRIAGE" | grep -qF '段落「周の終わりの止める指摘の条件」'
}

@test "end-of-round condition (#1486): only the no-plan row closes; the phrase is outside the section B table too" {
  p="$(end_cond_para)"
  echo "$p" | grep -qF '`成り立つ予定が無い`'
  echo "$p" | grep -qF '`条件を書けない`'
  echo "$p" | grep -qF '閉じず'
  [ "$(grep -cF '成り立つ予定が無い' "$TRIAGE")" -ge 2 ]
}

@test "end-of-round condition (#1486): the three guards are written" {
  p="$(end_cond_para)"
  for k in 'この PR が触れる仕様（仕様シナリオと紙）の文がその場面の振る舞いを求めている' '主が順 5 で「この PR で直す」と答えた指摘' '`## 条件の答え`' '仕様シナリオに書かれた想定は根拠にしない'; do
    echo "$p" | grep -qF "$k" || { echo "lacks: $k"; return 1; }
  done
}

@test "end-of-round condition (#1486): when G cannot decide it adds no question and no hold" {
  p="$(end_cond_para)"
  for k in '根拠から言い切れなければ' '閉じずに既存の仕分けへ進める' '新しい質問も保留も足さない' '`条件の確認待ち`' '`needs-approval`'; do
    echo "$p" | grep -qF "$k" || { echo "lacks: $k"; return 1; }
  done
}

@test "end-of-round condition (#1486): the record, the all-closed case and the excluded inputs are written" {
  p="$(end_cond_para)"
  for k in '仕分けの PR コメントに条件と理由を 1 行残し' '仕分け欄' '全件を閉じたら「止める指摘が残らなかったとき」と同じ' '1 周目' '順 3・順 4 からの落とし込み'; do
    echo "$p" | grep -qF "$k" || { echo "lacks: $k"; return 1; }
  done
}

# 「**<見出し>（…）**」段落。次の太字見出しの段落の手前まで
nonblocking_para() {
  awk -v h="**$1" 'index($0, h)==1 {f=1; print; next} f&&/^\*\*/{exit} f' "$TRIAGE_NONBLOCKING"
}

# 候補探しの検査は、手順に書かれた実物の引数をスクリプトに渡して受理されるかで見る。
# 手順の `...review-issue-candidates.sh ...` のコマンド列を取り出し、プレースホルダを値に置き換え、gh を空の応答にした偽物に差し替えて実行する。
@test "nonblocking destinations (#1017): the candidate-search commands in triage.md are accepted by the real script" {
  script="${PLUGIN_DIR}/scripts/review-issue-candidates.sh"
  [ -x "$script" ]
  command -v jq >/dev/null || skip "jq is not installed"
  fakebin="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "$fakebin"
  printf '#!/bin/sh\necho "[]"\n' > "${fakebin}/gh"
  chmod +x "${fakebin}/gh"
  c="$(nonblocking_para '候補探し')"
  # 1 回目の呼び出し（行頭のバッククォートの中）
  first="$(printf '%s\n' "$c" | grep -o '`plugins/dev-workflow/scripts/review-issue-candidates.sh [^`]*`' | head -1 | tr -d '`')"
  [ -n "$first" ] || { echo "no first command"; return 1; }
  # 2 回目（打ち切りの再実行）の引数: 『そのパスだけに `--epic <エピック番号> --children-only` を付けて』
  second="$(printf '%s\n' "$c" | grep -o '`--epic <エピック番号> --children-only`' | head -1 | tr -d '`')"
  [ -n "$second" ] || { echo "no rerun arguments"; return 1; }
  fill() {  # プレースホルダを値にし、任意を示す [ ] を外す
    printf '%s\n' "$1" | sed -e 's/\$R/o\/r/g' -e 's/\$N/11/g' -e 's/<記録先 issue の番号>/12/g' -e 's/<エピック番号>/13/g' \
      -e 's/<パス>\.\.\./a\/b.md c.md/g' -e 's/\[//g' -e 's/\]//g'
  }
  cmd1="$(fill "$first")"
  # エピックに属する PR で渡す --exclude <エピック番号> も同じ呼び出しに足した形で受理される
  cmd1="${cmd1/--repo o\/r/--repo o\/r --exclude 13}"
  run env PATH="${fakebin}:${PATH}" bash -c "cd '${PLUGIN_ROOT}' && ${cmd1/plugins\/dev-workflow\/scripts\//plugins/dev-workflow/scripts/}"
  [ "$status" -eq 0 ] || { echo "first: $cmd1 -> $status: $output"; return 1; }
  cmd2="$(fill "$first")"
  cmd2="${cmd2/<パス>.../}"
  cmd2="${cmd2/ a\/b.md c.md/} $(fill "$second") a/b.md"
  run env PATH="${fakebin}:${PATH}" bash -c "cd '${PLUGIN_ROOT}' && ${cmd2}"
  [ "$status" -eq 0 ] || { echo "rerun: $cmd2 -> $status: $output"; return 1; }
  # 手順が名指すオプションがスクリプトの使い方の行にも在る
  for opt in --repo --exclude --epic --children-only; do
    printf '%s\n' "$first $second" | grep -qF -- "$opt" || { echo "triage.md lacks $opt"; return 1; }
    grep -qF -- "$opt" "$script" || { echo "script lacks $opt"; return 1; }
  done
}

@test "no-point (#1653): the step 3 table routes a no-point declaration to the decider check before step 6" {
  row="$(grep -F '| **主のリスク許容が必要** |' "$DECLARATIONS")"
  echo "$row" | grep -qF '論点なし'
  echo "$row" | grep -qF '論点なしの確認: 通す'
  echo "$row" | grep -qF '手順4'
  echo "$row" | grep -qF '手順6'
}

@test "no-point (#1653): declarations step 3 names the decider as the only checker and lists the three outcomes" {
  grep -F '論点なし — ' "$DECLARATIONS" | grep -qF 'dev-workflow:decider'
  grep -qF 'エピックの子でも同じにする。親（エピック）は確かめない' "$DECLARATIONS"
  # 結果ごとの後続は 6-0 の「結果ごとの後続」の項だけが正本（言い換えの 3 行は置かない）
  r="$(grep -F -- '- **結果ごとの後続**:' "$DECLARATIONS")"
  echo "$r" | grep -qF '`通す` なら手順 6 に入らず `stages/pass.md` の手順 4・5 へ進む'
  echo "$r" | grep -qF '`論点あり` なら G は宣言を `論点あり — ` の形で投稿し直して手順 6'
  echo "$r" | grep -qF '`判断できない` なら宣言を変えずに手順 6'
  [ "$(grep -cF '通す → 手順 4・5' "$DECLARATIONS")" -eq 0 ]
}

@test "no-point (#1653): hold.md step 6-0 has the check before asking the owner, with the roles that start the decider" {
  s="$(no_point_section)"
  [ -n "$s" ]
  echo "$s" | grep -qF '担当種別 `dev-workflow:decider`'
  echo "$s" | grep -qF 'model: opus'
  echo "$s" | grep -qF '`needs-approval` を付けずに Status `needs-no-point-check`・`次の段: 合格処理`'
  echo "$s" | grep -qF 'develop の外のゲートは自分で決める役を起こす'
  echo "$s" | grep -F '従来経路の一括の G' | grep -qF '手順 6 で主に聞く'
  echo "$s" | grep -qF '親（エピック）は確かめない'
}

@test "no-point (#1653): hold.md 6-0 has the record format and it is not an owner answer" {
  s="$(no_point_section)"
  echo "$s" | grep -qxF '論点なしの確認: 通す|論点あり|判断できない'
  echo "$s" | grep -qxF '対象 HEAD: <40 桁フル SHA>'
  echo "$s" | grep -qxF '宣言: <宣言コメントの URL>'
  echo "$s" | grep -qxF '確認者: dev-workflow:decider（<エージェント名>）'
  echo "$s" | grep -qxF '根拠: <決める役の理由の 1 行>'
  echo "$s" | grep -qF '1 行目は `主の回答:` で始まらない'
  echo "$s" | grep -qF '引き継ぎの元にしない'
}

@test "no-point (#1653): hold.md 6-0 sends a has-point result and an undecidable result to step 6, and depleted posts undecidable" {
  s="$(no_point_section)"
  echo "$s" | grep -qF '論点あり — ` の形で投稿し直して手順 6'
  echo "$s" | grep -qF '宣言を変えずに手順 6'
  echo "$s" | grep -F 'SHARED_BUDGET_MODE=depleted' | grep -qF '論点なしの確認: 判断できない'
  echo "$s" | grep -qF '`論点あり — ` の行を持つ宣言はこの確認に回さない'
}

@test "no-point (#1653): hold.md 3-c never carries over the no-point check record and retakes it on a new HEAD" {
  sec="$(awk '/^#### 3-c\./{f=1} /^##### 終了コード 4 の判定役/{f=0} f' "$HOLD")"
  echo "$sec" | grep -F '論点なしの確認:' | grep -qF '引き継ぎの元にしない'
  echo "$sec" | grep -qF '新しい HEAD の宣言で論点なしの確認を取り直す'
}

@test "no-point (#1653): pass.md step 5 accepts the same-HEAD same-declaration no-point check record" {
  row="$(grep -F '| 「**主のリスク許容が必要**」を投稿済み' "$PASS_STAGE" | grep -F '論点なしの確認: 通す')"
  [ -n "$row" ]
  echo "$row" | grep -qF '論点なし — '
  echo "$row" | grep -qF '同じ HEAD・同じ宣言の URL'
  echo "$row" | grep -qF '| 可 |'
}

@test "no-point (#1653): pass.md lists needs-no-point-check in the entry and the return line" {
  grep -F '前の Gate Result が `段: 合格処理`・Status `needs-no-point-check`' "$PASS_STAGE" | grep -qF '論点なしの確認:'
  grep -F '保留を返すときは' "$PASS_STAGE" | grep -qF '`needs-no-point-check`'
}

@test "no-point (#1653): the no-point check record is used only when posted by OWNER, MEMBER or COLLABORATOR" {
  sel="$(grep -F -- '- **記録の選び方**' "$HOLD")"
  [ -n "$sel" ]
  printf '%s\n' "$sel" | grep -F '`論点なしの確認:`' | grep -F '`author_association`' | grep -qF '`OWNER`・`MEMBER`・`COLLABORATOR`'
  row="$(grep -F '`論点なしの確認: 通す` の記録' "$PASS_STAGE" | grep -F '| 可 |')"
  [ -n "$row" ]
  printf '%s\n' "$row" | grep -F '`author_association`' | grep -qF '`OWNER`・`MEMBER`・`COLLABORATOR`'
}

@test "issue1671: hold.md writes a request whose no-point check failed in the has-point form" {
  local l
  l="$(grep -E '^3\. 主への確認依頼は' "$HOLD")"
  [ -n "$l" ]
  printf '%s\n' "$l" | grep -qF '依頼を論点ありの形で書き、論点の行に論点の有無を確かめられなかった理由を書き'
  printf '%s\n' "$l" | grep -qF '宣言を写さない'
}

@test "preflight (#1765): enumerate exact uncovered hunks before requesting supplements" {
  file="${PLUGIN_DIR}/skills/pr-review-gate/stages/gate-triage.md"
  check="$(grep '^3\. 固定した PR diff' "$file")"
  for token in '@@ -0,0 +1,N @@' '全区画の実際の被覆行の和集合' \
    '他区画で被覆済み' '「新規」' '被覆に数えない' '補足を依頼する前' \
    '未被覆の全ハンク' 'ファイルと正確なハンクヘッダー' '補足要求'; do
    echo "$check" | grep -qF -- "$token" || { echo "missing: $token"; return 1; }
  done
  receive="$(awk '/^## 補足レビュー結果の受領/{f=1;next} /^## /{f=0} f' "$file")"
  for token in '補足済み回数: 1' '残差' 'review-incomplete' '合格処理へ進まない'; do
    echo "$receive" | grep -qF -- "$token" || return 1
  done
}

@test "delegated G sends only findings tied to child acceptance criteria into another round" {
  f="${PLUGIN_DIR}/skills/pr-review-gate/stages/triage-convergence.md"
  p="$(grep -F '**委任中の子の PR レビュー**' "$f")"
  grep -F '2 周目以降' <<<"$p" | grep -F '子 issue 本文の最新の受け入れ条件' | grep -qF '仕分け前'
  grep -F '該当行を示せない指摘は止めず段 B〜E' <<<"$p" | grep -qF '全件が条件外なら次の修正周を開かない'
  grep -qF 'epic-denylist.sh check review-narrow' <<<"$p"
}

# --- Requirement: 実装とドキュメント文字列の整合確認を合格の必須条件にする（issue #166） ---
# 実ファイルを読む（gate_test_docs の連結コピーではなく、置き場所ごとに確かめる）

doc_section() {  # SKILL.md の追加節
  awk '/^## ドキュメント文字列の整合確認（合格の必須条件）$/{f=1;next} /^## /{f=0} f' "$SKILL"
}
doc_check() {  # stages/pass.md の 4-2
  awk '/^#### 4-2\. /{f=1} /^### 5\. /{f=0} f' "${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md"
}

@test "doc-consistency (#166): SKILL.md states the required condition and a git grep example" {
  s="$(doc_section)"
  has_all "$s" 'agent-review:passed' '必須条件' '③動作確認の証拠' \
    'JSDoc' 'usage' 'README' 'エラーメッセージ' \
    "git grep -n -- '<変えたシンボル名>'" 'stages/pass.md' '4-2'
}

@test "doc-consistency (#166): step 4 is split and 4-2 names the four kinds of doc strings" {
  pass="${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md"
  grep -qx '#### 4-1. 振る舞いの確認' "$pass"
  grep -qx '#### 4-2. ドキュメント文字列の整合確認' "$pass"
  s="$(doc_check)"
  has_all "$s" '必須条件' 'light / full' 'JSDoc' 'docstring' 'usage' 'README' 'エラーメッセージ' \
    'archive 済みの change' 'CHANGELOG' '前からある食い違い'
}

@test "doc-consistency (#166): 4-2 leaves a HEAD-bound comment and fails mismatches back to W" {
  s="$(doc_check)"
  has_all "$s" '## ドキュメント文字列の整合確認' '対象 HEAD: <$HEAD_SHA 40桁フル>' \
    'follow-up issue や別の PR に回さない' '`agent-review:failed`' '`次の段: 前提確認と重さ判定`' \
    '段 A だけ（昇格なし）' '取り直し: 説明の整合（周に数えない）' 'G はコードを直さない' \
    '前からある食い違い（この PR は変えていない）' 'この PR が変えた振る舞いの食い違いが残っていないコメントだけが合格の証拠になる'
  g="$(awk '/^## G として動くとき/{f=1;next} /^## /{f=0} f' "${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md")"
  grep -qx '取り直し: 説明の整合（周に数えない）' <<<"$g"
}

@test "doc-consistency (#166): step 5 requires all four headings" {
  s="$(awk '/^### 5\. /{f=1} /^## (G として動くとき|出口)/{f=0} f' "${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md")"
  has_all "$s" 'リスク宣言・仕様宣言・動作確認・ドキュメント文字列の整合確認の 4 見出しがすべて' '合格処理をしない'
  ! grep -qF '3 見出し' <<<"$s" || return 1
}

# --- PR #174 の周回 1 の修正（決める役の方針） ---

@test "doc-consistency (#166): 4-2 opens unresolved doc-mismatch findings even when the search misses them" {
  s="$(doc_check)"
  has_all "$s" '仕分けコメントで「説明の食い違い」とされた未解決の指摘' '検索に当たるかによらず' \
    '- 指摘 <ID>: <file:line> — <一致する / 食い違う: 内容 / 前からある食い違い（この PR は変えていない）: 内容>' '振る舞いを変えないと判断した場合も、この確認は省かない' \
    '仕分けコメントの未解決の説明の食い違いの指摘' '言い換えの説明のうち指摘されていないもの'
}

@test "doc-consistency (#166): carryover counts a retake at round 1 as a whole-PR round only with the whole-review note" {
  c="$(cat "${PLUGIN_DIR}/skills/pr-review-gate/stages/carryover.md")"
  has_all "$c" '`周回: 1` で取り直し行が無い場合' '今回のレビューに `（全体レビュー: …）` の注記がある場合' \
    '説明の整合の取り直しは、全体レビューの注記が無ければ `周回: 1` でもこの条件を満たさない' \
    '終了コード 0 で `PR_COMMITS=0` なら、`RESOLVED_OUTSIDE_ALLOWLIST=` の行があっても'
}
