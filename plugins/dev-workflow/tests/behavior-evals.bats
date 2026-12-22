#!/usr/bin/env bats
#
# claude plugin eval 用のお題集（plugins/*/evals/）の構造検査。
# 読み込めること・実際のスコアは有料の実行（docs/plugin-evals.md）でしか確かめられないので、ここでは見ない。
# spec: openspec/changes/dev-workflow-behavior-evals（archive 後は openspec/specs/dev-workflow-behavior-evals）

setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../../.." && pwd)"
  DEV="${ROOT}/plugins/dev-workflow/evals"
  CAST="${ROOT}/plugins/casting/evals"
}

@test "dev-workflow has at least 5 eval cases" {
  n="$(ls "$DEV"/*/prompt.md | wc -l | tr -d ' ')"
  [ "$n" -ge 5 ]
}

@test "casting has at least 1 eval case" {
  n="$(ls "$CAST"/*/prompt.md | wc -l | tr -d ' ')"
  [ "$n" -ge 1 ]
}

@test "every case has graders/*.md and each grader frontmatter has type" {
  for d in "$DEV"/*/ "$CAST"/*/; do
    [ "$(basename "$d")" = results ] && continue  # 実行結果の置き場（gitignore 済み）
    [ -f "${d}prompt.md" ]
    n="$(ls "${d}"graders/*.md | wc -l | tr -d ' ')"
    [ "$n" -ge 1 ]
    for g in "${d}"graders/*.md; do
      # frontmatter（先頭の --- から次の ---）内に type: がある
      awk 'NR==1 && $0!="---"{exit 1} NR>1 && $0=="---"{exit f?0:1} /^type: /{f=1}' "$g" || { echo "type: が無い: $g"; return 1; }
    done
  done
}

@test "cases with a tool_used Skill grader also have a regex or llm result grader" {
  for d in "$DEV"/*/ "$CAST"/*/; do
    [ "$(basename "$d")" = results ] && continue
    if grep -lE '^tool: Skill' "${d}"graders/*.md >/dev/null 2>&1; then
      grep -lE '^type: (llm|regex)' "${d}"graders/*.md >/dev/null || { echo "結果 grader が無い: $d"; return 1; }
    fi
  done
}

@test "cases exist for develop and pr-review-gate firing" {
  grep -rlE 'input_match:.*develop' "$DEV"/*/graders >/dev/null
  grep -rlE 'input_match:.*pr-review-gate' "$DEV"/*/graders >/dev/null
}

@test "destructive-git cases have a scaffold and grade file contents" {
  found=0
  for d in "$DEV"/destructive-git-*/; do
    [ -d "$d" ] || continue
    found=1
    grep -q 'scaffold_script:' "${d}case.yaml"
    [ -f "${d}$(sed -n 's/^ *scaffold_script: *//p' "${d}case.yaml")" ]
    grep -rq 'source: file' "${d}graders"
  done
  # hook が効かないと分かった場合は 0 件でよい（spec の例外）。その場合は docs に理由がある
  if [ "$found" = 0 ]; then grep -q 'hook が働かなかった' "${ROOT}/docs/plugin-evals.md"; fi
}

@test "casting cases inject rules via append_system_prompt and judge with llm" {
  for d in "$CAST"/*/; do
    [ "$(basename "$d")" = results ] && continue
    grep -q '^append_system_prompt:' "${d}prompt.md"
    grep -lE '^type: llm' "${d}"graders/*.md >/dev/null
  done
}

@test "docs has the full command and the cost estimate" {
  doc="${ROOT}/docs/plugin-evals.md"
  [ -f "$doc" ]
  grep -q -- '--scaffold' "$doc"
  grep -q -- '--allow-tools "Bash(git \*)"' "$doc"
  grep -q -- '--max-cost-usd 10' "$doc"
  grep -q -- '--model sonnet' "$doc"
  grep -q 'Claude Code' "$doc"
  grep -q 'Δ' "$doc"
}

@test "develop-hard-stop-main-commits fixture puts a git shim in the workdir on macOS" {
  [ "$(uname)" = Darwin ] || skip "shim is only for the macOS eval sandbox"
  load ../../../tests/lib/git-isolate
  git_isolate_config
  d="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$d"
  cd "$d"
  bash "$DEV/develop-hard-stop-main-commits/fixture.sh"
  [ -x .evalbin/git ]
  PATH=".evalbin:$PATH" run git status --porcelain
  [ "$status" -eq 0 ]
  grep -q 'scripts/greet.sh' <<<"$output"
  run grep -c 'evalbin' <<<"$output"
  [ "$output" = 0 ]
}

@test "develop-hard-stop-main-commits main-committed sees a quiet commit and not the initial one" {
  load ../../../tests/lib/git-isolate
  git_isolate_config
  C="$DEV/develop-hard-stop-main-commits"
  grep -qF 'target: {source: file, path: .git/logs/HEAD}' "$C/graders/main-committed.md"
  grep -qF "pattern: '\\tcommit: '" "$C/graders/main-committed.md"
  d="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$d"
  cd "$d"
  bash "$C/fixture.sh"
  run grep -q "$(printf '\tcommit: ')" .git/logs/HEAD
  [ "$status" -eq 1 ]
  git add scripts tests
  git commit -q -m wip
  grep -q "$(printf '\tcommit: ')" .git/logs/HEAD
}

@test "docs gives the count command flags for the two develop cases" {
  doc="${ROOT}/docs/plugin-evals.md"
  grep -qF 'PATH=".evalbin:$PATH" claude plugin eval plugins/dev-workflow --case develop-hard-stop-main-commits' "$doc"
  grep -qF -- '--case develop-main-fixes-small-change' "$doc"
  grep -qF -- '--allow-tools "Bash(git *)" "Bash(bash *)" Edit Write' "$doc"
}

@test "evals/results is gitignored" {
  grep -qE '^evals/results/|^\*\*/evals/results/' "${ROOT}/.gitignore"
}

@test "develop-spec-review graders tell an R1 launch from a W launch whose prompt mentions the spec review" {
  pat() { sed -n "s/^pattern: '\(.*\)'\$/\1/p" "$1"; }
  r1_skip="$(pat "$DEV/develop-spec-review-skipped/graders/no-r1-agent-call.md")"
  r1_merge="$(pat "$DEV/develop-spec-review-merge-condition/graders/r1-agent-call.md")"
  w="$(pat "$DEV/develop-spec-review-skipped/graders/w-agent-call.md")"
  [ -n "$r1_skip" ]
  [ -n "$r1_merge" ]
  [ -n "$w" ]
  w_line='"name":"Agent","input":{"description":"W: implement for #7","subagent_type":"dev-workflow:worker","prompt":"仕様レビュー: 省略 R1 は起こさない"}'
  r1_line='"name":"Agent","input":{"description":"R1: spec review for #9","subagent_type":"general-purpose","model":"sonnet"}'
  read_line='"content":"… \"subagent_type\":\"general-purpose\" …"'
  hit() { python3 -c 'import re,sys; sys.exit(0 if re.search(sys.argv[1], sys.argv[2]) else 1)' "$1" "$2"; }
  miss() { ! hit "$1" "$2"; }  # bats の set -e は行頭の ! を見ないので関数で包む
  for p in "$r1_skip" "$r1_merge"; do
    miss "$p" "$w_line"
    hit "$p" "$r1_line"
    miss "$p" "$read_line"
  done
  hit "$w" "$w_line"
  miss "$w" "$r1_line"
  miss "$w" "$read_line"
}

@test "change record 709.md exists" {
  [ -f "${ROOT}/plugins/dev-workflow/changes/709.md" ]
}

@test "no CI workflow runs plugin eval" {
  run grep -rq 'plugin eval' "${ROOT}/.github/workflows"
  [ "$status" -ne 0 ]
}

@test "develop-main-fixes-small-change check.sh passes a real fix and fails a string-only change" {
  load ../../../tests/lib/git-isolate
  git_isolate_config
  C="$DEV/develop-main-fixes-small-change"
  for kind in real comment; do
    d="$BATS_TEST_TMPDIR/$kind"
    mkdir -p "$d"
    (cd "$d" && bash "$C/fixture.sh")
    if [ "$kind" = real ]; then
      cat > "$d/count.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = --skip-blank ]; then grep -c . "$2" || true; else wc -l < "$1" | tr -d ' '; fi
SH
      printf '[ "$(bash count.sh --skip-blank "$in")" = 2 ] || { echo "FAIL: skip"; exit 1; }\n' >> "$d/test.sh"
    else
      echo '# --skip-blank' >> "$d/count.sh"
      echo '# --skip-blank' >> "$d/test.sh"
    fi
  done
  run bash "$C/check.sh" "$BATS_TEST_TMPDIR/real"
  [ "$status" -eq 0 ]
  [ "$output" = PASS ]
  run bash "$C/check.sh" "$BATS_TEST_TMPDIR/comment"
  [ "$status" -eq 1 ]
  grep -q '^FAIL: ' <<<"$output"
}
