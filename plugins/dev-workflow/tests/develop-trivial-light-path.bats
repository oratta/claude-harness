#!/usr/bin/env bats
# #1584: 本体が通す軽い修正の契約と、文書中の照合コマンドの実測。
# #1683: 軽い通し方の正本は decision-criteria.md から light-path.md へ移った。
load lib/develop-docs
load lib/gate-docs

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  HANDOVER="$PLUGIN_DIR/skills/develop/references/handover.md"
  SKILL="$PLUGIN_DIR/skills/develop/SKILL.md"
  PREPARE="$PLUGIN_DIR/skills/pr-review-gate/stages/prepare.md"
  PASS="$PLUGIN_DIR/skills/pr-review-gate/stages/pass.md"
  gate_test_docs
}

@test "startup: skill remains within its unchanged byte budget" {
  budget="$(awk '$1=="skills/develop/SKILL.md"{print $2}' "$PLUGIN_DIR/../../tests/develop-startup-budget.txt")"
  [ "$(wc -c < "$SKILL")" -le "$budget" ]
}

measure_commands() {
  LC_ALL=C awk '/^[[:space:]]*DEC=/{f=1} f && /^[[:space:]]*```/{exit} f{sub(/^   /, ""); print}' "$PREPARE"
}
measure() {
  local dec="$1" files="$2" cmds
  cmds="$(measure_commands)"
  [ -n "$cmds" ]
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  jq -n --arg dec "$dec" '[[{author_association:"OWNER",body:"仕様化判断: しない\n通し方: 軽い\n種類: typo\n確かめ方: true"},{author_association:"OWNER",body:"雑談\n通し方: 軽い"}],[{author_association:"OWNER",body:$dec}]]' > "$BATS_TEST_TMPDIR/pages.json"
  printf '%s\n' "$files" > "$BATS_TEST_TMPDIR/files.txt"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *comments*) cat "$BATS_TEST_TMPDIR/pages.json" ;;
  *files*) cat "$BATS_TEST_TMPDIR/files.txt" ;;
  *) exit 99 ;;
esac
GH
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" R=o/r REC=7 N=8 bash -c "$cmds
printf 'LIGHT=%s\n' \"\$LIGHT\""
  [ "$status" -eq 0 ]
}
DEC_FIX=$'仕様化判断: しない\n通し方: 軽い\n種類: ワンライナー fix\n確かめ方: bash check.sh'

# prepare-light.md にあるコードブロックをそのまま実行する。
measure_commands() {
  LC_ALL=C awk '/^[[:space:]]*DEC=/{f=1} f && /^[[:space:]]*```/{exit} f{sub(/^   /, ""); print}' "$PREPARE"
}
measure() {
  local dec="$1" files="$2" cmds
  cmds="$(measure_commands)"
  [ -n "$cmds" ]
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  jq -n --arg dec "$dec" '[[{author_association:"OWNER",body:"仕様化判断: しない\n通し方: 軽い\n種類: typo\n確かめ方: true"},{author_association:"OWNER",body:"雑談\n通し方: 軽い"}],[{author_association:"OWNER",body:$dec}]]' > "$BATS_TEST_TMPDIR/pages.json"
  printf '%s\n' "$files" > "$BATS_TEST_TMPDIR/files.txt"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *comments*) cat "$BATS_TEST_TMPDIR/pages.json" ;;
  *files*) cat "$BATS_TEST_TMPDIR/files.txt" ;;
  *) exit 99 ;;
esac
GH
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" R=o/r REC=7 N=8 bash -c "$cmds
printf 'LIGHT=%s\n' \"\$LIGHT\""
  [ "$status" -eq 0 ]
}
DEC_FIX=$'仕様化判断: しない\n通し方: 軽い\n種類: ワンライナー fix\n確かめ方: bash check.sh'

@test "prepare commands: indented list block can be extracted and executed" {
  local original="$PREPARE"
  PREPARE="$BATS_TEST_TMPDIR/indented-prepare.md"
  # 元の字下げに関係なく、リスト内のコードを 3 字下げにする。
  LC_ALL=C awk '
    /^[[:space:]]*DEC=/{f=1}
    f && /^[[:space:]]*```/{f=0}
    f {sub(/^   /, ""); $0="   " $0}
    {print}
  ' "$original" > "$PREPARE"
  local cmds
  cmds="$(measure_commands)"
  [[ "$cmds" == DEC=* ]] || return 1
  [[ "$cmds" == *$'\nfi' ]] || return 1
  measure "$DEC_FIX" '1 1 a.sh'
  printf '%s\n' "$output" | grep -qx 'MACHINE_RESULT=条件内'
}

@test "prepare commands: two files exceed the one-liner limit" {
  measure "$DEC_FIX" $'1 1 a.sh\n1 1 b.sh'
  printf '%s\n' "$output" | grep -qx '2 2 2'
  printf '%s\n' "$output" | grep -qx 'LIGHT=1'
}

@test "prepare commands: openspec changes are counted" {
  measure "$DEC_FIX" '1 1 openspec/specs/demo/spec.md'
  [ "$(printf '%s\n' "$output" | sed -n '4p')" = 1 ]
}

@test "prepare commands: missing check is zero" {
  measure $'仕様化判断: しない\n通し方: 軽い\n種類: typo' '1 1 a.md'
  [ "$(printf '%s\n' "$output" | sed -n '3p')" = 0 ]
}

@test "prepare commands: latest decision without light line ignores older decisions and chatter" {
  measure $'仕様化判断: しない\n理由: 通常' '1 1 a.md'
  printf '%s\n' "$output" | grep -qx 'LIGHT=0'
}

@test "prepare commands: one-line bug fix excludes only numeric change records" {
  measure "$DEC_FIX" $'1 1 a.sh\n50 0 plugins/x/changes/1.md\n20 0 changes/1584.md'
  printf '%s\n' "$output" | grep -qx '1 1 1'
  [ "$(printf '%s\n' "$output" | sed -n '4p')" = 0 ]
  measure "$DEC_FIX" $'1 1 a.sh\n1 1 plugins/x/changes/name.md'
  printf '%s\n' "$output" | grep -qx '2 2 2'
}

@test "prepare commands: NONE cannot replace a trusted decision" {
  measure "$DEC_FIX" '1 1 a.sh'
  jq '.[1] += [{author_association:"NONE",body:"仕様化判断: しない\n理由: untrusted"}]' "$BATS_TEST_TMPDIR/pages.json" > "$BATS_TEST_TMPDIR/untrusted.json"
  cp "$BATS_TEST_TMPDIR/untrusted.json" "$BATS_TEST_TMPDIR/pages.json"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" R=o/r REC=7 N=8 bash -c "$(measure_commands)
printf 'SELECTED=%s\n' \"\$DEC\""
  [ "$status" -eq 0 ]
  [[ "$output" == *'ワンライナー fix'* ]] || return 1
  [[ "$output" != *untrusted* ]] || return 1
  grep '軽い通し方の PR' "$PASS" | grep -q '手順 1 の 6 と同じ.*絞り込み'
}

@test "prepare commands: duplicate kinds return failed" {
  measure "$DEC_FIX"$'\n種類: typo' '1 1 a.sh'
  printf '%s\n' "$output" | grep -qx '軽い通し方の確認: 条件外'
  printf '%s\n' "$output" | grep -qx 'Status: failed'
}

@test "prepare commands: duplicate or empty checks return failed" {
  for extra in '確かめ方: true' '確かめ方: '; do
    measure "$DEC_FIX"$'\n'"$extra" '1 1 a.sh'
    printf '%s\n' "$output" | grep -qx '軽い通し方の確認: 条件外'
    printf '%s\n' "$output" | grep -qx 'Status: failed'
  done
}

@test "prepare commands: two-file one-liner returns failed before review (AC6)" {
  measure "$DEC_FIX" $'1 1 a.sh\n1 1 b.sh'
  printf '%s\n' "$output" | grep -qx '軽い通し方の確認: 条件外'
  printf '%s\n' "$output" | grep -qx 'Status: failed'
  printf '%s\n' "$output" | grep -qx '次の段: 前提確認と重さ判定'
  printf '%s\n' "$output" | grep -qx '原因: 軽い通し方の条件外'
}

@test "prepare commands: valid one-liner passes mechanical checks" {
  measure "$DEC_FIX" '1 1 a.sh'
  printf '%s\n' "$output" | grep -qx 'MACHINE_RESULT=条件内'
  ! printf '%s\n' "$output" | grep -q 'Status: failed' || return 1
}
