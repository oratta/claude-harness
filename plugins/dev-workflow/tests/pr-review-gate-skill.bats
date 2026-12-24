#!/usr/bin/env bats
#
# pr-review-gate スキルの検査。手順書の文があるかは見ず、スキルが配布されること、手順のコマンドを
# 抜き出して偽の gh で実行した結果、手順書の値とスクリプトの定数の一致を見る（#2307）。
#
# spec: dev-workflow-pr-review-gate

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REVIEWER_BRIEF="${PLUGIN_DIR}/skills/pr-review-gate/stages/reviewer-brief.md"
  TRIAGE_NONBLOCKING="${PLUGIN_DIR}/skills/pr-review-gate/stages/triage-nonblocking.md"
  PLUGIN_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/pr-review-gate/SKILL.md"
  MANIFEST="${PLUGIN_DIR}/.claude-plugin/plugin.json"
}

@test "skill: SKILL.md exists" {
  [ -f "$SKILL" ]
}

@test "skill: frontmatter declares name pr-review-gate" {
  head -10 "$SKILL" | grep -q '^name: pr-review-gate$'
}

@test "manifest: plugin.json registers ./skills/pr-review-gate" {
  jq -e '.skills | index("./skills/pr-review-gate")' "$MANIFEST" >/dev/null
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
