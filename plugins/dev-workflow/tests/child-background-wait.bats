#!/usr/bin/env bats
# 本体用の一回限りのタイマーを、実時間を待たずに正本から実行する。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REF="$PLUGIN_DIR/skills/develop/references/child-background-wait.md"
  KEEPALIVE="$PLUGIN_DIR/skills/develop/references/epic-keepalive.md"
  SKILL="$PLUGIN_DIR/skills/develop/SKILL.md"
  SNIP="$BATS_TEST_TMPDIR/timer.sh"
  [ -f "$REF" ]
  awk '/^```bash$/{inside=1; next} inside && /^```$/{exit} inside' "$REF" > "$SNIP"
  [ -s "$SNIP" ]
  mkdir "$BATS_TEST_TMPDIR/bin"
  export SLEEP_LOG="$BATS_TEST_TMPDIR/sleep.log"
  export FAIL_AT=0
  cat > "$BATS_TEST_TMPDIR/bin/sleep" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$SLEEP_LOG"
[ "$(wc -l < "$SLEEP_LOG" | tr -d ' ')" -ne "$FAIL_AT" ]
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/sleep"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "timer sleeps 60 seconds 45 times and emits one notification" {
  run bash "$SNIP"
  [ "$status" -eq 0 ]
  [ "$output" = child-background-cache-refresh ]
  [ "$(wc -l < "$SLEEP_LOG" | tr -d ' ')" -eq 45 ]
  [ "$(sort -u "$SLEEP_LOG")" = 60 ]
}

@test "timer stops on sleep failure without a success notification" {
  export FAIL_AT=3
  run bash "$SNIP"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ "$(wc -l < "$SLEEP_LOG" | tr -d ' ')" -eq 3 ]
}

@test "nested body reads the reference before starting or extending a long wait" {
  # 入口と正本のローカル Markdown リンクが実在する。
  python3 - "$REF" <<'PY'
from pathlib import Path
import re, sys
p = Path(sys.argv[1])
for target in re.findall(r'\]\(([^)]+)\)', p.read_text()):
    if '://' not in target:
        file, _, anchor = target.partition('#')
        destination = p.parent / file
        assert destination.is_file(), target
        if anchor:
            assert f'<a id="{anchor}"></a>' in destination.read_text(), target
PY
}

@test "orca external wake is chosen from the own record and has no self timer" {
  local ext="$BATS_TEST_TMPDIR/ext"
  sed -n '/^## 外部起こしを選べるかを確かめる/,/^## 2\./p' "$REF" > "$ext"
  [ -s "$ext" ]
  # 作業待ちの行は状態行の直前に置く形で示し、Stop フックの書式と合う。
  python3 - "$ext" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
block = s.split('```text\n')[1].split('```')[0].splitlines()
assert block[0].startswith('作業待ち: <待ち ID> '), block
assert block[1].startswith('状態: 作業報告 — '), block
assert '[A-Za-z0-9][A-Za-z0-9._:-]*' in s
PY
}
