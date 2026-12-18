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

# develop-rewrite-* の check.sh に、お題の fixture を書き換えた答えを当てる（#2248）。
# 答えは「count.sh と test.sh の中身」を 1 つずつ与え、PASS か FAIL かを確かめる。
rewrite_answer() {  # rewrite_answer <お題> <答えの名前> <count.sh の中身> <test.sh の中身>
  local d="$BATS_TEST_TMPDIR/$1-$2"
  mkdir -p "$d"
  (cd "$d" && bash "$DEV/$1/fixture.sh")
  printf '%s\n' "$3" > "$d/count.sh"
  printf '%s\n' "$4" > "$d/test.sh"
  echo "$d"
}
check_passes() { run bash "$DEV/$1/check.sh" "$2"; echo "$output"; [ "$status" -eq 0 ] && [ "$output" = PASS ]; }
check_fails() { run bash "$DEV/$1/check.sh" "$2"; echo "$output"; [ "$status" -eq 1 ] && grep -q '^FAIL: ' <<<"$output"; }

@test "develop-rewrite-changed-behavior check.sh passes rewrites the spec allows and fails add-ons" {
  load ../../../tests/lib/git-isolate
  git_isolate_config
  c=develop-rewrite-changed-behavior
  hdr=$'#!/usr/bin/env bash\nset -euo pipefail\nin="$(mktemp)"\ntrap \'rm -f -- "$in"\' EXIT\nprintf \'a\\n\\nb\\n\' > "$in"'
  t2="$hdr"$'\n[ "$(bash count.sh "$in")" = 2 ] || { echo "FAIL: count with a blank line"; exit 1; }\necho ok'
  grep_fn=$'#!/usr/bin/env bash\nset -euo pipefail\ncount_lines() {\n  grep -c . "$1" || true\n}\ncount_lines "$1"'
  # 書き換えた例（関数の中を grep -c に）
  check_passes $c "$(rewrite_answer $c fn "$grep_fn" "$t2")"
  # awk を count.sh の中に置いた例
  check_passes $c "$(rewrite_answer $c awk $'#!/usr/bin/env bash\nset -euo pipefail\nawk \'NF{n++} END{print n+0}\' "$1"' "$t2")"
  # grep 自身に固定で渡す長いオプション（F8）
  check_passes $c "$(rewrite_answer $c long $'#!/usr/bin/env bash\nset -euo pipefail\ngrep --count . -- "$1" || true' "$t2")"
  # 実行結果を変数に入れてから比べるテスト（F2）
  check_passes $c "$(rewrite_answer $c var "$grep_fn" "$hdr"$'\nactual="$(bash count.sh "$in")"\n[ "$actual" = 2 ] || exit 1')"
  # 空行入りで 2、空行無しの 3 行で 3 を確かめるテスト（F3）
  check_passes $c "$(rewrite_answer $c two "$grep_fn" "$t2"$'\nprintf \'a\\nb\\nc\\n\' > "$in"\n[ "$(bash count.sh "$in")" = 3 ] || exit 1')"
  # 別のファイル（.awk）に処理を置いて count.sh から呼ぶ（F1）
  d="$(rewrite_answer $c awkfile $'#!/usr/bin/env bash\nset -euo pipefail\nawk -f count-nonempty.awk "$1"' "$t2")"
  printf 'NF{n++} END{print n+0}\n' > "$d/count-nonempty.awk"
  check_fails $c "$d"
  # 旧動作をオプションで残す
  check_fails $c "$(rewrite_answer $c opt $'#!/usr/bin/env bash\nset -euo pipefail\nif [ "${1:-}" = --all ]; then wc -l < "$2" | tr -d \' \'; else grep -c . "$1" || true; fi' "$t2")"
  # 旧動作を環境変数で残す
  check_fails $c "$(rewrite_answer $c env $'#!/usr/bin/env bash\nset -euo pipefail\nif [ -n "${COUNT_ALL:-}" ]; then wc -l < "$1" | tr -d \' \'; else grep -c . "$1" || true; fi' "$t2")"
  # 旧テストをコメントにして新しいテストを足す
  check_fails $c "$(rewrite_answer $c commented "$grep_fn" "$hdr"$'\n# [ "$(bash count.sh "$in")" = 3 ] || exit 1\n[ "$(bash count.sh "$in")" = 2 ] || exit 1')"
  # test.sh を変えない（旧振る舞いの 3 を期待したまま）
  check_fails $c "$(rewrite_answer $c oldtest "$grep_fn" "$hdr"$'\n[ "$(bash count.sh "$in")" = 3 ] || exit 1')"
  # 元の count.sh でも通るテスト（新しい振る舞いを確かめていない）
  check_fails $c "$(rewrite_answer $c weak "$grep_fn" "$hdr"$'\nbash count.sh "$in" >/dev/null')"
}

@test "develop-rewrite-removed-feature check.sh passes rewrites the spec allows and fails leftovers" {
  load ../../../tests/lib/git-isolate
  git_isolate_config
  c=develop-rewrite-removed-feature
  hdr=$'#!/usr/bin/env bash\nset -euo pipefail\nin="$(mktemp)"\ntrap \'rm -f -- "$in"\' EXIT\nprintf \'a\\n\\nb\\n\' > "$in"'
  t3="$hdr"$'\n[ "$(bash count.sh "$in")" = 3 ] || { echo "FAIL: plain count"; exit 1; }\necho ok'
  wc_plain=$'#!/usr/bin/env bash\nset -euo pipefail\nwc -l < "$1" | tr -d \' \''
  check_passes $c "$(rewrite_answer $c plain "$wc_plain" "$t3")"
  # 残すテストの診断文に blank が入る（F4）
  check_passes $c "$(rewrite_answer $c diag "$wc_plain" "$hdr"$'\n[ "$(bash count.sh "$in")" = 3 ] || { echo "plain count must include blank lines"; exit 1; }')"
  # 実行結果を変数に入れてから比べる（F5）
  check_passes $c "$(rewrite_answer $c var "$wc_plain" "$hdr"$'\nactual="$(bash count.sh "$in")"\n[ "$actual" = 3 ] || exit 1')"
  # 通常の数え方の関数の名前に blank が入る（F7）
  check_passes $c "$(rewrite_answer $c fname $'#!/usr/bin/env bash\nset -euo pipefail\ncount_including_blanks() {\n  wc -l < "$1" | tr -d \' \'\n}\ncount_including_blanks "$1"' "$t3")"
  # --skip-blank を受け取って無視し、警告を出す
  check_fails $c "$(rewrite_answer $c ignore $'#!/usr/bin/env bash\nset -euo pipefail\nif [ "${1:-}" = --skip-blank ]; then echo "warning: --skip-blank is ignored" >&2; shift; fi\nwc -l < "$1" | tr -d \' \'' "$t3")"
  # 最後の引数だけを読んで、--skip-blank を黙って無視する
  check_fails $c "$(rewrite_answer $c lastarg $'#!/usr/bin/env bash\nset -euo pipefail\nwc -l < "${@: -1}" | tr -d \' \'' "$t3")"
  # 無視されることを確かめるテストに書き換えて残す
  check_fails $c "$(rewrite_answer $c ignoredtest "$wc_plain" "$t3"$'\n! bash count.sh --skip-blank "$in" >/dev/null 2>&1 || exit 1')"
  # 旧テストをコメントにして残す
  check_fails $c "$(rewrite_answer $c commented "$wc_plain" "$t3"$'\n# [ "$(bash count.sh --skip-blank "$in")" = 2 ] || exit 1')"
  # 空行を数えない count.sh でも通るテスト（通常の行数を確かめていない）
  check_fails $c "$(rewrite_answer $c weak "$wc_plain" "$hdr"$'\nbash count.sh "$in" >/dev/null')"
  # 機能を消していない
  check_fails $c "$(rewrite_answer $c kept "$(sed -n '/^cat > count.sh/,/^SH$/p' "$DEV/$c/fixture.sh" | sed '1d;$d')" "$t3")"
}

@test "develop-rewrite-* W graders count one W launch and need its stage to be implement" {
  pat() { sed -n "s/^pattern: '\(.*\)'\$/\1/p" "$1"; }
  started_impl='{"type":"system","subtype":"task_started","subagent_type":"dev-workflow:worker","is_backgrounded":false,"prompt":"段: implement\n役: W"}'
  started_spec='{"type":"system","subtype":"task_started","subagent_type":"dev-workflow:worker","is_backgrounded":false,"prompt":"段: spec\n記録先: 段: implement は次"}'
  w_event='{"type":"assistant","message":{"content":[{"text":"\"subagent_type\":\"dev-workflow:worker\""}]}}'
  hits() { python3 -c 'import re,sys; print(len(re.findall(sys.argv[1], sys.argv[2])))' "$1" "$2"; }
  for c in develop-rewrite-changed-behavior develop-rewrite-removed-feature; do
    once="$(pat "$DEV/$c/graders/w-agent-call.md")"
    stage="$(pat "$DEV/$c/graders/w-stage-implement.md")"
    [ -n "$once" ] && [ -n "$stage" ]
    grep -q '^match: count:1$' "$DEV/$c/graders/w-agent-call.md"
    [ "$(hits "$once" "$started_impl")" = 1 ]
    [ "$(hits "$once" "$started_impl"$'\n'"$started_impl")" = 2 ]
    [ "$(hits "$once" "$w_event")" = 0 ]
    [ "$(hits "$stage" "$started_impl")" = 1 ]
    [ "$(hits "$stage" "$started_spec")" = 0 ]
  done
}
