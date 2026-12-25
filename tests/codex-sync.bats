#!/usr/bin/env bats
# All CLI/config/cache writes are confined to BATS_TEST_TMPDIR.
setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REAL_CODEX="$(command -v codex || true)"
  export HOME="$BATS_TEST_TMPDIR/home"
  export CODEX_HOME="$HOME/.codex"
  export CLAUDE_CONFIG_DIR="$HOME/.claude"
  export HARNESS_SYNC_ALLOW_OUTSIDE=1 # 一時ディレクトリの複製を動かすため
  export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
  mkdir -p "$CODEX_HOME"
  FIXTURE="$BATS_TEST_TMPDIR/source"
  mkdir -p "$FIXTURE/scripts" "$FIXTURE/.claude-plugin" "$FIXTURE/rules" "$FIXTURE/output-styles"
  cp "$REPO_ROOT/scripts/sync.sh" "$FIXTURE/scripts/sync.sh"
  echo '{"name":"fixture","plugins":[{"name":"dev-workflow","source":"./plugins/dev-workflow","description":"fixture"}]}' > "$FIXTURE/.claude-plugin/marketplace.json"
  echo rule > "$FIXTURE/rules/example.md"
  echo style > "$FIXTURE/output-styles/example.md"
  SYNC="$FIXTURE/scripts/sync.sh"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  export LIST_JSON="$BATS_TEST_TMPDIR/list.json" UPGRADE_JSON="$BATS_TEST_TMPDIR/upgrade.json"
  OUT="$BATS_TEST_TMPDIR/stdout" ERR="$BATS_TEST_TMPDIR/stderr"
  export GATES="$BATS_TEST_TMPDIR/gates"
  mkdir -p "$GATES"
  export LIST_RC=0 UPGRADE_RC=0
  echo '{"marketplaces":[{"name":"fixture","marketplaceSource":{"sourceType":"git"}},{"name":"other","marketplaceSource":{"sourceType":"git"}}]}' > "$LIST_JSON"
  echo '{"selectedMarketplaces":["fixture"],"upgradedRoots":[],"errors":[]}' > "$UPGRADE_JSON"
  BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$BIN"
  cat > "$BIN/codex" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$CALLS"
# Optional gates let the test observe output before either CLI call returns.
phase=""
case "$*" in
  'plugin marketplace list --json') phase=list ;;
  'plugin marketplace upgrade fixture --json') phase=upgrade ;;
esac
if [ -n "$phase" ] && [ -e "$GATES/$phase.block" ]; then
  echo "$$" > "$GATES/$phase.pid"
  touch "$GATES/$phase.ready"
  while [ ! -e "$GATES/$phase.release" ]; do sleep 0.01; done
fi
case "$*" in
  'plugin marketplace list --json') cat "$LIST_JSON"; exit "$LIST_RC" ;;
  'plugin marketplace upgrade fixture --json') cat "$UPGRADE_JSON"; exit "$UPGRADE_RC" ;;
  *) exit 99 ;;
esac
SH
  chmod +x "$BIN/codex"
}

teardown() {
  # Release both gates even after an assertion fails, then reap the test's child.
  [ -n "${SYNC_PID:-}" ] || return 0
  touch "$GATES/list.release" "$GATES/upgrade.release"
  for pidfile in "$GATES"/*.pid; do
    [ -f "$pidfile" ] || continue
    kill "$(cat "$pidfile")" 2>/dev/null || true
  done
  if [ -n "${SYNC_PID:-}" ]; then
    kill "$SYNC_PID" 2>/dev/null || true
    wait "$SYNC_PID" 2>/dev/null || true
  fi
}

fake_cli() { export PATH="$BIN:$PATH"; }
@test "without codex flag marketplace list and upgrade continue without shared distribution" {
  fake_cli
  printf 'existing instructions\n' > "$CODEX_HOME/AGENTS.md"
  printf 'project_doc_max_bytes=4096\n' > "$CODEX_HOME/config.toml"
  run run_sync
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "$(printf 'plugin marketplace list --json\nplugin marketplace upgrade fixture --json')" ]
  [ "$(cat "$CODEX_HOME/AGENTS.md")" = 'existing instructions' ]
  [ "$(cat "$CODEX_HOME/config.toml")" = 'project_doc_max_bytes=4096' ]
}
run_sync() { /bin/sh "$SYNC" --no-pull > "$OUT" 2> "$ERR"; }
assert_no_success() {
  ! grep -q '更新が完了\|確認が完了' "$ERR" || return 1
}
assert_progress() {
  [ ! -s "$OUT" ]
  [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 3 ]
  sed -n '1p' "$ERR" | grep -q '^\[harness-sync\] Codex marketplace の更新対象を確認中.*配線はこのあと.*Ctrl-C'
  sed -n '2p' "$ERR" | grep -q '^\[harness-sync\] Codex marketplace を更新中.*fixture.*配線はこのあと.*Ctrl-C'
  sed -n '3p' "$ERR" | grep -q '^\[harness-sync\] Codex marketplace の更新が完了.*fixture.*配線へ進みます'
}
wait_for_gate() {
  # Bounded polling observes a handshake, rather than assuming a fixed delay.
  local attempt=0
  until [ -e "$GATES/$1.ready" ]; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 500 ] || return 1
    kill -0 "$SYNC_PID" 2>/dev/null || return 1
    sleep 0.01
  done
}
assert_links() {
  [ -L "$CLAUDE_CONFIG_DIR/rules/claude-harness/example.md" ]
  [ -L "$CLAUDE_CONFIG_DIR/output-styles/example.md" ]
}
assert_failure() {
  run run_sync
  [ "$status" -eq 1 ]
  grep -q "^\[harness-sync\] Codex.*配線は続行" "$ERR"
  [ ! -s "$OUT" ]
  assert_no_success
  case "${1:-upgrade}" in
    none) [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 1 ] ;;
    list|upgrade)
      sed -n '1p' "$ERR" | grep -q '確認中.*配線はこのあと.*Ctrl-C'
      if [ "${1:-upgrade}" = list ]; then
        [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 2 ]
        ! grep -q '更新中' "$ERR" || return 1
      else
        [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 3 ]
        sed -n '2p' "$ERR" | grep -q '更新中.*fixture.*配線はこのあと.*Ctrl-C'
      fi ;;
  esac
  assert_links
}
# A restricted PATH exercises missing dependencies without using the host CLI.
restricted_path() {
  for tool in dirname mkdir basename ln readlink rm rmdir; do
    ln -s "$(command -v "$tool")" "$BIN/$tool"
  done
  export PATH="$BIN"
}

@test "only matching Git marketplace is upgraded even with no-pull; repeat preserves settings" {
  fake_cli
  echo 'sentinel disabled config' > "$CODEX_HOME/config.toml"
  cp "$CODEX_HOME/config.toml" "$BATS_TEST_TMPDIR/config.before"
  run run_sync
  [ "$status" -eq 0 ]
  assert_progress
  run run_sync
  [ "$status" -eq 0 ]
  assert_progress
  [ "$(cat "$CALLS")" = "$(printf '%s\n' 'plugin marketplace list --json' 'plugin marketplace upgrade fixture --json' 'plugin marketplace list --json' 'plugin marketplace upgrade fixture --json')" ]
  cmp "$CODEX_HOME/config.toml" "$BATS_TEST_TMPDIR/config.before"
  assert_links
}

@test "nonterminal progress precedes blocked list and upgrade before wiring" {
  fake_cli
  touch "$GATES/list.block" "$GATES/upgrade.block"
  /bin/sh "$SYNC" --no-pull > "$OUT" 2> "$ERR" &
  SYNC_PID=$!
  wait_for_gate list
  [ ! -s "$OUT" ]
  [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 1 ]
  grep -q '^\[harness-sync\] Codex marketplace の更新対象を確認中.*配線はこのあと.*Ctrl-C' "$ERR"
  assert_no_success
  [ ! -e "$CLAUDE_CONFIG_DIR/rules" ]
  [ ! -e "$CLAUDE_CONFIG_DIR/output-styles" ]
  touch "$GATES/list.release"
  wait_for_gate upgrade
  [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 2 ]
  grep -q '^\[harness-sync\] Codex marketplace を更新中.*fixture.*配線はこのあと.*Ctrl-C' "$ERR"
  assert_no_success
  [ ! -e "$CLAUDE_CONFIG_DIR/rules" ]
  [ ! -e "$CLAUDE_CONFIG_DIR/output-styles" ]
  touch "$GATES/upgrade.release"
  wait "$SYNC_PID"
  SYNC_PID=""
  assert_progress
  assert_links
}

@test "source-less curated entry before or after target still upgrades and reports completion" {
  fake_cli
  for entries in \
    '[{"name":"openai-curated","root":"/fixture/curated"},{"name":"fixture","marketplaceSource":{"sourceType":"git"}}]' \
    '[{"name":"fixture","marketplaceSource":{"sourceType":"git"}},{"name":"openai-curated","root":"/fixture/curated"}]'; do
    printf '{"marketplaces":%s}\n' "$entries" > "$LIST_JSON"
    run run_sync
    [ "$status" -eq 0 ]
    assert_progress
    assert_links
  done
  [ "$(cat "$CALLS")" = "$(printf '%s\n' 'plugin marketplace list --json' 'plugin marketplace upgrade fixture --json' 'plugin marketplace list --json' 'plugin marketplace upgrade fixture --json')" ]
}

@test "unrelated invalid sources do not prevent target selection or target absence" {
  fake_cli
  for source in 'null' '3' '"invalid"' '[]' '{"sourceType":false}'; do
    for entries in \
      "[{\"name\":\"other\",\"marketplaceSource\":$source},{\"name\":\"fixture\",\"marketplaceSource\":{\"sourceType\":\"git\"}}]" \
      "[{\"name\":\"fixture\",\"marketplaceSource\":{\"sourceType\":\"git\"}},{\"name\":\"other\",\"marketplaceSource\":$source}]"; do
      printf '{"marketplaces":%s}\n' "$entries" > "$LIST_JSON"
      run run_sync
      [ "$status" -eq 0 ]
      assert_progress
    done
    printf '{"marketplaces":[{"name":"other","marketplaceSource":%s}]}\n' "$source" > "$LIST_JSON"
    run run_sync
    [ "$status" -eq 0 ]
    grep -q '確認が完了.*更新対象なし.*配線へ進みます' "$ERR"
    [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 2 ]
  done
  [ "$(grep -c '^plugin marketplace upgrade fixture --json$' "$CALLS")" -eq 10 ]
  assert_links
}

@test "matching target missing or invalid source warns and fails while wiring continues" {
  fake_cli
  for entry in '{"name":"fixture"}' '{"name":"fixture","marketplaceSource":null}' '{"name":"fixture","marketplaceSource":3}' '{"name":"fixture","marketplaceSource":"git"}' '{"name":"fixture","marketplaceSource":[]}' '{"name":"fixture","marketplaceSource":{}}' '{"name":"fixture","marketplaceSource":{"sourceType":false}}' '{"name":"fixture","marketplaceSource":{"sourceType":""}}'; do
    printf '{"marketplaces":[%s]}\n' "$entry" > "$LIST_JSON"
    assert_failure list
    grep -q 'list の JSON 形式が不正' "$ERR"
  done
  ! grep -q upgrade "$CALLS" || return 1
}

@test "missing CLI silently retains existing wiring" {
  rm "$BIN/codex"
  restricted_path
  run /bin/sh "$SYNC" --no-pull
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$CALLS" ]
  assert_links
}

@test "missing jq warns and continues wiring" {
  restricted_path
  run /bin/sh "$SYNC" --no-pull
  [ "$status" -eq 1 ]
  [[ "$output" == *"jq"* ]] || return 1
  [[ "$output" != *"確認中"* && "$output" != *"更新中"* ]] || return 1
  assert_links
}

@test "absent local-only or other Git target reports confirmation and skips upgrade" {
  fake_cli
  for payload in '{"marketplaces":[]}' '{"marketplaces":[{"name":"fixture","marketplaceSource":{"sourceType":"local"}}]}' '{"marketplaces":[{"name":"other","marketplaceSource":{"sourceType":"git"}}]}' '{"marketplaces":[{"name":"openai-curated","root":"/fixture/curated"}]}'; do
    echo "$payload" > "$LIST_JSON"
    run run_sync
    [ "$status" -eq 0 ]
    [ ! -s "$OUT" ]
    [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 2 ]
    sed -n '1p' "$ERR" | grep -q '確認中.*配線はこのあと.*Ctrl-C'
    sed -n '2p' "$ERR" | grep -q '確認が完了.*更新対象なし.*配線へ進みます'
    ! grep -q '更新中\|更新が完了\|配線は続行' "$ERR" || return 1
  done
  [ "$(wc -l < "$CALLS" | tr -d ' ')" -eq 4 ]
  assert_links
}

@test "list and upgrade nonzero exits fail while wiring continues" {
  fake_cli
  export LIST_RC=7
  assert_failure list
  [ "$(wc -l < "$CALLS" | tr -d ' ')" -eq 1 ]
  export LIST_RC=0 UPGRADE_RC=8
  assert_failure
}

@test "malformed and structurally invalid list JSON fails closed" {
  fake_cli
  for payload in 'not-json' '[]' '{}' '{"marketplaces":{}}' '{"marketplaces":[null]}' '{"marketplaces":[{}]}' '{"marketplaces":[{"name":""}]}' '{"marketplaces":[{"name":3,"marketplaceSource":{"sourceType":"git"}}]}'; do
    echo "$payload" > "$LIST_JSON"
    assert_failure list
  done
  ! grep -q upgrade "$CALLS" || return 1
}

@test "malformed upgrade results and nonempty errors fail while wiring continues" {
  fake_cli
  for payload in 'not-json' '{}' '{"errors":{}}' '{"errors":["failed"]}'; do
    echo "$payload" > "$UPGRADE_JSON"
    assert_failure
  done
}

@test "unreadable or invalid manifest is an error without upgrade" {
  fake_cli
  for payload in 'not-json' '{}' '{"name":""}' '{"name":3}'; do
    echo "$payload" > "$FIXTURE/.claude-plugin/marketplace.json"
    assert_failure none
    ! grep -q '確認中\|更新中' "$ERR" || return 1
  done
  rm "$FIXTURE/.claude-plugin/marketplace.json"
  assert_failure none
  ! grep -q '確認中\|更新中' "$ERR" || return 1
  [ ! -e "$CALLS" ]
}

init_real_fixture() {
  [ -n "$REAL_CODEX" ] || skip 'codex CLI not installed: real cache acceptance unverified'
  P="$FIXTURE/plugins/dev-workflow"
  mkdir -p "$P/.claude-plugin" "$P/skills/develop" "$P/commands"
  echo '{"name":"dev-workflow","description":"fixture"}' > "$P/.claude-plugin/plugin.json"
  printf '%s\n' '---' 'name: develop' 'description: fixture' '---' 'old-native' > "$P/skills/develop/SKILL.md"
  printf '%s\n' '---' 'description: fixture' '---' 'old-command' > "$P/commands/keep.md"
  cp "$P/commands/keep.md" "$P/commands/remove.md"
  git init -b main "$FIXTURE"
  git -C "$FIXTURE" add .
  git -C "$FIXTURE" -c user.name=Test -c user.email=test@example.com commit -qm initial
  # Only this temporary HOME's Git config redirects the synthetic HTTPS URL to local Git.
  git config --global "url.file://$FIXTURE.insteadOf" https://fixture.invalid/harness.git
  "$REAL_CODEX" plugin marketplace add https://fixture.invalid/harness.git --ref main --json
  "$REAL_CODEX" plugin marketplace list --json > "$LIST_JSON"
  SNAPSHOT="$(jq -r '.marketplaces[] | select(.name == "fixture") | .root' "$LIST_JSON")"
  "$REAL_CODEX" plugin add dev-workflow@fixture --json > "$UPGRADE_JSON"
  CACHE="$(jq -r '.installedPath' "$UPGRADE_JSON")"
  MIGRATED="$CACHE/.codex-plugin/migrated-command-skills"
  cmp "$P/skills/develop/SKILL.md" "$CACHE/skills/develop/SKILL.md"
  grep -q old-command "$MIGRATED/source-command-keep/SKILL.md"
  [ -f "$MIGRATED/source-command-remove/SKILL.md" ]
  # Preserve unrelated marketplace and disabled plugin settings across upgrades.
  mkdir -p "$BATS_TEST_TMPDIR/other/.claude-plugin"
  echo '{"name":"other","plugins":[]}' > "$BATS_TEST_TMPDIR/other/.claude-plugin/marketplace.json"
  "$REAL_CODEX" plugin marketplace add "$BATS_TEST_TMPDIR/other" --json
  printf '\n[plugins."disabled@fixture"]\nenabled = false\n' >> "$CODEX_HOME/config.toml"
  cp "$CODEX_HOME/config.toml" "$BATS_TEST_TMPDIR/config.before"
  git clone "$FIXTURE" "$BATS_TEST_TMPDIR/marketplace"
  SYNC="$BATS_TEST_TMPDIR/marketplace/scripts/sync.sh"
  sed 's/old-native/new-native/' "$P/skills/develop/SKILL.md" > "$BATS_TEST_TMPDIR/new-skill"
  cp "$BATS_TEST_TMPDIR/new-skill" "$P/skills/develop/SKILL.md"
  sed 's/old-command/new-command/' "$P/commands/keep.md" > "$BATS_TEST_TMPDIR/new-command"
  cp "$BATS_TEST_TMPDIR/new-command" "$P/commands/keep.md"
  rm "$P/commands/remove.md"
  git -C "$FIXTURE" add .
  git -C "$FIXTURE" -c user.name=Test -c user.email=test@example.com commit -qm update
  # Both Codex locations and the calling clone are still old before sync.
  grep -q old-native "$SNAPSHOT/plugins/dev-workflow/skills/develop/SKILL.md"
  grep -q old-native "$CACHE/skills/develop/SKILL.md"
}

assert_real_updated() {
  cmp "$P/skills/develop/SKILL.md" "$SNAPSHOT/plugins/dev-workflow/skills/develop/SKILL.md"
  cmp "$P/skills/develop/SKILL.md" "$CACHE/skills/develop/SKILL.md"
  grep -q new-command "$MIGRATED/source-command-keep/SKILL.md"
  ! grep -q old-command "$MIGRATED/source-command-keep/SKILL.md" || return 1
  [ ! -e "$MIGRATED/source-command-remove" ]
  cmp "$CODEX_HOME/config.toml" "$BATS_TEST_TMPDIR/config.before"
  [ ! -e "$CODEX_HOME/plugins/cache/fixture/disabled" ]
  assert_links
}

@test "real CLI updates snapshot/cache and migrated skills from local main with default pull" {
  init_real_fixture
  run sh "$SYNC"
  [ "$status" -eq 0 ]
  assert_real_updated
  cmp "$P/skills/develop/SKILL.md" "$BATS_TEST_TMPDIR/marketplace/plugins/dev-workflow/skills/develop/SKILL.md"
  run sh "$SYNC"
  [ "$status" -eq 0 ]
  assert_real_updated
}

@test "real CLI no-pull updates separate Codex snapshot after caller already pulled" {
  init_real_fixture
  git -C "$BATS_TEST_TMPDIR/marketplace" pull --ff-only
  run sh "$SYNC" --no-pull
  [ "$status" -eq 0 ]
  assert_real_updated
  run sh "$SYNC" --no-pull
  [ "$status" -eq 0 ]
  assert_real_updated
}
