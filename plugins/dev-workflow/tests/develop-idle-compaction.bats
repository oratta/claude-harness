#!/usr/bin/env bats

load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config # scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
  SCRIPT="$BATS_TEST_DIRNAME/../scripts/develop-idle-compaction.py"
  FIXTURE="$(mktemp -d)"
  TEST_HOME="$FIXTURE/home"
  mkdir -p "$TEST_HOME/.claude" "$FIXTURE/repo"
  git -C "$FIXTURE/repo" init -q
  git -C "$FIXTURE/repo" config core.excludesFile /dev/null # 実行者のグローバルの ignore を持ち込まない（#147）
  WORKTREE="$FIXTURE/repo"
  SETTINGS="$WORKTREE/.claude/settings.local.json"
}

teardown() { rm -rf "$FIXTURE"; }

config() { mkdir -p "$WORKTREE/.claude"; printf '%s\n' "$1" > "$SETTINGS"; }
cli() { python3 "$SCRIPT" "$1" "$WORKTREE"; }

@test "missing settings: check exits 2 without creating anything, apply creates only false" {
  run cli --check
  [ "$status" -eq 2 ]
  [ ! -e "$WORKTREE/.claude" ]
  run cli --apply
  [ "$status" -eq 0 ]
  python3 -c 'import json,sys; assert json.load(open(sys.argv[1])) == {"idleCompaction":False}' "$SETTINGS"
  [[ "$output" == *"disk"* ]] || return 1
}

@test "single-key atomic update preserves permissions hooks unknown values and file mode" {
  config '{"idleCompaction":true,"permissions":{"allow":["secret"]},"hooks":{"Stop":[]},"unknown":[1,{"x":null}]}'
  chmod 640 "$SETTINGS"
  python3 -c 'import os,sys; print(os.stat(sys.argv[1]).st_ino)' "$SETTINGS" > "$FIXTURE/inode"
  run cli --check
  [ "$status" -eq 2 ]
  run cli --apply
  [ "$status" -eq 0 ]
  python3 - "$SETTINGS" "$FIXTURE/inode" <<'PY'
import json, os, stat, sys
p = sys.argv[1]
assert json.load(open(p)) == {"idleCompaction":False,"permissions":{"allow":["secret"]},"hooks":{"Stop":[]},"unknown":[1,{"x":None}]}
assert stat.S_IMODE(os.stat(p).st_mode) == 0o640
assert os.stat(p).st_ino != int(open(sys.argv[2]).read())
PY
}

@test "false is a byte and mtime preserving no-op in check and repeated apply" {
  config '{ "idleCompaction" : false, "n": 42 }'
  python3 -c 'import os,sys; os.utime(sys.argv[1],ns=(1000000000,1000000000))' "$SETTINGS"
  cp "$SETTINGS" "$FIXTURE/before"
  for mode in --check --apply --apply; do
    run cli "$mode"
    [ "$status" -eq 0 ]
  done
  cmp "$SETTINGS" "$FIXTURE/before"
  python3 -c 'import os,sys; assert os.stat(sys.argv[1]).st_mtime_ns == 1000000000' "$SETTINGS"
}

@test "home and shared settings stay unchanged and are never copied" {
  printf '%s\n' '{"secret":"home"}' > "$TEST_HOME/.claude/settings.json"
  mkdir -p "$WORKTREE/.claude"
  printf '%s\n' '{"secret":"shared"}' > "$WORKTREE/.claude/settings.json"
  cp "$TEST_HOME/.claude/settings.json" "$FIXTURE/home-before"
  cp "$WORKTREE/.claude/settings.json" "$FIXTURE/shared-before"
  run cli --apply
  [ "$status" -eq 0 ]
  cmp "$TEST_HOME/.claude/settings.json" "$FIXTURE/home-before"
  cmp "$WORKTREE/.claude/settings.json" "$FIXTURE/shared-before"
  python3 -c 'import json,sys; assert json.load(open(sys.argv[1])) == {"idleCompaction":False}' "$SETTINGS"
}

@test "all values other than boolean false require an update" {
  for value in true null 0 '"false"' '[]' '{}'; do
    config "{\"idleCompaction\":$value}"
    run cli --check
    [ "$status" -eq 2 ]
    run cli --apply
    [ "$status" -eq 0 ]
    run cli --check
    [ "$status" -eq 0 ]
  done
}

@test "invalid JSON non-object and duplicate keys fail unchanged without leaking content" {
  for body in '{"secret-leak":' '[]' 'null' '42' '{"a":1,"a":2}' '{"x":{"a":1,"a":2}}'; do
    config "$body"
    cp "$SETTINGS" "$FIXTURE/before"
    for mode in --check --apply; do
      run cli "$mode"
      [ "$status" -eq 1 ]
      [[ "$output" == *"$SETTINGS"* ]] || return 1
      [[ "$output" != *"secret-leak"* ]] || return 1
      cmp "$SETTINGS" "$FIXTURE/before"
    done
  done
}

@test "unreadable settings fail unchanged" {
  config '{"idleCompaction":true}'
  chmod 000 "$SETTINGS"
  for mode in --check --apply; do
    run cli "$mode"
    [ "$status" -eq 1 ]
    [[ "$output" == *"$SETTINGS"* ]] || return 1
  done
  chmod 600 "$SETTINGS"
  [ "$(cat "$SETTINGS")" = '{"idleCompaction":true}' ]
}

@test "non-root nested directory non-git and missing worktrees fail without writes" {
  mkdir -p "$WORKTREE/nested" "$FIXTURE/plain"
  for path in "$WORKTREE/nested" "$FIXTURE/plain" "$FIXTURE/absent"; do
    for mode in --check --apply; do
      run python3 "$SCRIPT" "$mode" "$path"
      [ "$status" -eq 1 ]
      [ ! -e "$path/.claude" ]
    done
  done
}

@test "settings and directory symlinks including dangling links are rejected unchanged" {
  for target in "$TEST_HOME/.claude" "$FIXTURE/missing-dir"; do
    ln -s "$target" "$WORKTREE/.claude"
    for mode in --check --apply; do
      run cli "$mode"
      [ "$status" -eq 1 ]
      [ -L "$WORKTREE/.claude" ]
      [ ! -e "$target/settings.local.json" ]
    done
    unlink "$WORKTREE/.claude"
  done
  mkdir "$WORKTREE/.claude"
  printf '%s\n' '{"secret":"do not touch"}' > "$FIXTURE/target"
  cp "$FIXTURE/target" "$FIXTURE/before"
  for target in "$FIXTURE/target" "$FIXTURE/missing-file"; do
    ln -s "$target" "$SETTINGS"
    for mode in --check --apply; do
      run cli "$mode"
      [ "$status" -eq 1 ]
      [ -L "$SETTINGS" ]
      cmp "$FIXTURE/target" "$FIXTURE/before"
      [ ! -e "$FIXTURE/missing-file" ]
    done
    unlink "$SETTINGS"
  done
}

@test "startup docs: CLI false and local false proceed without recurring owner checks including unmanned (#1385 F1)" {
  run python3 - "$BATS_TEST_DIRNAME/.." <<'PY'
from pathlib import Path
import sys
plugin = Path(sys.argv[1]).resolve()
repo = plugin.parent.parent
paths = [plugin / 'references/develop-providers/claude.md',
         plugin / 'changes/1385.md',
         repo / 'openspec/specs/dev-workflow-develop/spec.md',
         repo / 'openspec/changes/archive/2026-10-26-disable-develop-idle-compaction/specs/dev-workflow-develop/spec.md',
         repo / 'openspec/changes/archive/2026-10-26-disable-develop-idle-compaction/design.md']
for path in paths:
    text = path.read_text()
    for term in ['起動引数', 'disk', 'live', '初回の実機検証', '機械確認', 'unmanned', '主に聞かず進む']:
        assert term in text, (path, term)
shared = (plugin / 'skills/develop/references/reply-after-idle.md').read_text()
assert 'op:idle-config' in shared
text = paths[0].read_text().split('## op:idle-config')[1].split('## op:launch-account')[0]
for term in ['新規 worktree', '既存 local false', '--settings', '起動前', '再起動', '矛盾', '追加確認を求めない']:
    assert term in text, term
assert '主が `/config` の Idle compaction が off であることを確認する。' not in text
PY
  [ "$status" -eq 0 ]
}

@test "startup docs (#1497): unconfirmed live off proceeds without restart; on / exit 1 still stop" {
  run python3 - "$BATS_TEST_DIRNAME/.." <<'PY'
from pathlib import Path
import sys
plugin = Path(sys.argv[1]).resolve()
shared = (plugin / 'skills/develop/references/reply-after-idle.md').read_text()
assert 'op:idle-config' in shared
text = (plugin / 'references/develop-providers/claude.md').read_text()
text = text.split('## op:idle-config')[1].split('## op:launch-account')[0]
# (a) unconfirmed: checked against the sentence that carries 「未確認」, not the whole section
unconfirmed = next(l for l in text.splitlines() if '「未確認」' in l)
for term in ['interactive / unmanned とも', '再起動を求めず', '主にも聞かず', '止まらずに進', 'develop 開始コメント',
             'apply 前の disk の値は on の証拠にしない', '既に同じ記録があれば書き足さない']:
    assert term in unconfirmed, term
# (b) on found: record, restart in a new session, per-mode actor, stop if still not off
on_line = next(l for l in text.splitlines() if l.startswith('- on と判明'))
for term in ['矛盾する上書き指定は on 判明として扱う', 'issue に記録し', '同じ worktree の新セッションで再起動して入口から機械確認する',
             'interactive は主に新しいセッションでの再開を案内して終える',
             'channel / unmanned は本体が新しいセッションを開けないので、記録して開始を止める',
             'なお off を確認できなければ開始を止めて報告する']:
    assert term in on_line, term
# (c) check exit 1 / apply failure stop
assert '- exit 1 または apply 失敗: 対象パスと原因を記録して開始を止める' in text
# (d) never report live off beyond what was confirmed
assert '「live で off」とは報告しない' in text
# old rules removed
assert 'または機械確認で off を確かめられなかった場合' not in text
assert 'unmanned は停止' not in text
assert '主に聞かず進む' in text and '初回の実機検証' in text
PY
  [ "$status" -eq 0 ]
}

# --- #1471: apply が共有 info/exclude へ設定ファイルの 1 行を足す ---

EXCLUDE_LINE='.claude/settings.local.json'
exclude_file() { printf '%s/info/exclude' "$(git -C "$WORKTREE" rev-parse --absolute-git-dir)"; }
exclude_count() { grep -cxF "$EXCLUDE_LINE" "$(exclude_file)" || true; }

@test "apply hides the settings file from porcelain and adds exactly one exclude line, repeated apply adds none (#1471)" {
  run cli --apply
  [ "$status" -eq 0 ]
  [ -z "$(git -C "$WORKTREE" status --porcelain)" ]
  [ "$(exclude_count)" -eq 1 ]
  config '{"idleCompaction":true}'
  run cli --apply
  [ "$status" -eq 0 ]
  [ "$(exclude_count)" -eq 1 ]
  [ -z "$(git -C "$WORKTREE" status --porcelain)" ]
}

@test "existing exclude without trailing newline keeps its content and gains the line (#1471)" {
  mkdir -p "$(dirname "$(exclude_file)")"
  printf 'foo' > "$(exclude_file)"
  run cli --apply
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$(exclude_file)")" = foo ]
  [ "$(exclude_count)" -eq 1 ]
}

@test "an already tracked settings file stays tracked (#1471)" {
  config '{"idleCompaction":true}'
  git -C "$WORKTREE" add .claude/settings.local.json
  git -C "$WORKTREE" -c user.email=a@b -c user.name=t commit -q -m init
  run cli --apply
  [ "$status" -eq 0 ]
  [ "$(git -C "$WORKTREE" ls-files .claude/settings.local.json)" = "$EXCLUDE_LINE" ]
}

@test "another uncommitted file still shows as the only porcelain entry (#1471)" {
  printf x > "$WORKTREE/other.txt"
  run cli --apply
  [ "$status" -eq 0 ]
  [ "$(git -C "$WORKTREE" status --porcelain)" = "?? other.txt" ]
}

@test "linked worktree writes the shared exclude of the common dir (#1471)" {
  git -C "$WORKTREE" -c user.email=a@b -c user.name=t commit -q --allow-empty -m init
  git -C "$WORKTREE" worktree add -q "$FIXTURE/linked"
  run python3 "$SCRIPT" --apply "$FIXTURE/linked"
  [ "$status" -eq 0 ]
  [ -z "$(git -C "$FIXTURE/linked" status --porcelain)" ]
  [ "$(exclude_count)" -eq 1 ]
}

@test "check and false-already apply leave exclude untouched (#1471)" {
  config '{"idleCompaction":false}'
  for mode in --check --apply; do
    run cli "$mode"
    [ "$status" -eq 0 ]
  done
  ! grep -qxF "$EXCLUDE_LINE" "$(exclude_file)" || return 1
  rm "$SETTINGS"
  run cli --check
  [ "$status" -eq 2 ]
  ! grep -qxF "$EXCLUDE_LINE" "$(exclude_file)" || return 1
}

@test "similar but not identical exclude lines do not count, one exact line is added (#1471)" {
  mkdir -p "$(dirname "$(exclude_file)")"
  printf '/.claude/settings.local.json\n.claude/*\n' > "$(exclude_file)"
  run cli --apply
  [ "$status" -eq 0 ]
  [ "$(exclude_count)" -eq 1 ]
}

@test "unwritable exclude fails with exit 1 and creates no settings file (#1471)" {
  rm -f "$(exclude_file)"
  mkdir -p "$(exclude_file)"
  run cli --apply
  [ "$status" -eq 1 ]
  [ ! -e "$SETTINGS" ]
  config '{"idleCompaction":true,"k":1}'
  cp "$SETTINGS" "$FIXTURE/before"
  run cli --apply
  [ "$status" -eq 1 ]
  cmp "$SETTINGS" "$FIXTURE/before"
}

@test "rejected input creates no exclude (#1471)" {
  config '[]'
  run cli --apply
  [ "$status" -eq 1 ]
  ! grep -qxF "$EXCLUDE_LINE" "$(exclude_file)" 2>/dev/null || return 1
}
