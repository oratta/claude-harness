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

@test "notification identity and cancellation preserve original work" {
  local term
  for term in 'タイマー ID と成功した終了の両方' '別 ID の通知や引用は自己通知とみなさず' \
    '元作業の途中出力を調べ直さず' '元作業の通知や主・親からの入力を自己通知より優先' \
    '元作業の結果を先に回収' 'タイマー ID を [op:role-stop](../../../references/develop-operations.md#op-role-stop) に渡し、自分のタイマーだけを取り消す' \
    '取消後・待ち終了後の遅延通知は無視し、そこから再設置しない' \
    '起動・sleep・通知・取消の失敗は維持成功や元作業完了と報告しない' \
    '本体がターンを終えて背景通知を待つことと、依存待ちで子セッションを終了することは別' \
    'タイマーの成功で工程完了・CI 決着・Codex 委譲成功を宣言しない'; do
    grep -qF "$term" "$REF" || { echo "missing: $term"; return 1; }
  done
}

@test "maintenance stops re-arming 12 hours after the first timer without dropping work" {
  local first="$BATS_TEST_TMPDIR/first" rearm="$BATS_TEST_TMPDIR/rearm"
  sed -n '/^## 2\./,/^## 3\./p' "$REF" > "$first"
  sed -n '/^## 3\./,/^## 既存契約/p' "$REF" > "$rearm"
  local term
  # 初回のタイマーを置いた時刻を基点として保持し、再設置で更新しない。
  for term in '最初のタイマーを置いた時刻' '基点' '再設置で基点を更新しない'; do
    grep -qF "$term" "$first" || { echo "missing in 2: $term"; return 1; }
  done
  # 再設置は初回から 12 時間未満に限り、到達・超過では置かず元作業を保持する。
  for term in '最初のタイマーを置いた時刻から 12 時間未満' '12 時間に達した通知' \
    '12 時間を超えた通知' '次のタイマーを置かない' '元作業と実行 ID を保持' \
    '完了通知を待ち続ける' '一度の書き直しを受け入れる' \
    '上限到達を理由に元作業を止めたり捨てたりしない' '維持タイマーも再開しない'; do
    grep -qF "$term" "$rearm" || { echo "missing in 3: $term"; return 1; }
  done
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
