#!/usr/bin/env bats
#
# dev-workflow-usage-probe-account-binding:
#   usage-probe.sh が既定の認証ストアの既定スロット（とトップレベルの写し）に
#   storage_binding と account_id を書く（#1932）
#
# spec: specs/dev-workflow-usage-probe.md
#       dev-workflow-escalation-tripwires（usage-probe と snapshot 契約）

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  PROBE="${PLUGIN_DIR}/scripts/usage-probe.sh"
  WORK="$(mktemp -d)"
  SNAP="${WORK}/.usage-snapshot"
  ACCOUNTS="${WORK}/accounts.json"
  NOW=1000000000
  # 実機の ~/.claude と ~/.claude.json を読み書きしない
  export HOME="${WORK}/home"
  mkdir -p "$HOME"
  export USAGE_SESSIONS_DIR="${WORK}/sessions"
  export USAGE_PROBE_STATE="${WORK}/probe-state.json"
  export USAGE_PROBE_LOCK="${WORK}/probe.lock"
  export CLAUDE_CONFIG_DIR="${WORK}/claude-config"
  export CODEX_HOME="${WORK}/no-codex-home"
  unset CLAUDE_SECURESTORAGE_CONFIG_DIR
  write_resp "${WORK}/ra.json" 55 82 94
  write_resp "${WORK}/rb.json" 3 1 7
}

teardown() {
  rm -rf "$WORK"
}

# $1=出力先 $2=5h消化率 $3=7d消化率 $4=Fable週次消化率
write_resp() {
  cat > "$1" <<JSON
{
  "five_hour": { "utilization": $2, "resets_at": "2026-09-04T12:00:00+00:00" },
  "seven_day": { "utilization": $3, "resets_at": "2026-09-06T00:00:00+00:00" },
  "limits": [
    { "kind": "weekly_scoped", "group": "weekly", "percent": $4, "is_active": true,
      "scope": { "model": { "display_name": "Fable" } },
      "resets_at": "2026-09-06T00:00:00+00:00" }
  ]
}
JSON
}

# $1=accountUuid の JSON 値（文字列ならクオート込み）
write_claude_json() {
  printf '{"oauthAccount": {"accountUuid": %s, "emailAddress": "x@example.com"}}\n' "$1" > "$HOME/.claude.json"
}

write_two_slot_registry() {
  cat > "$ACCOUNTS" <<JSON
{ "schema": 1, "accounts": [
  { "id": "a", "label": "A", "securestorage": null },
  { "id": "b", "label": "B", "securestorage": "${WORK}/claude-b" }
] }
JSON
}

# 1 スロット（既定）の probe を走らせる
run_single() {
  run env USAGE_SNAPSHOT="$SNAP" CLAUDE_ACCOUNTS_FILE="${WORK}/absent.json" \
      USAGE_PROBE_RESPONSE_FILE="${WORK}/ra.json" USAGE_PROBE_NOW="$NOW" "$@" "$PROBE"
}

# ---------- 既定の認証ストアの既定スロット ----------

@test "binding: default store writes storage_binding and account_id to the default slot and top level" {
  write_claude_json '"  acct-uuid-1  "'
  run_single
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts.default.storage_binding' "$SNAP")" = "storage-v1:default" ]
  [ "$(jq -r '.accounts.default.account_id' "$SNAP")" = "acct-uuid-1" ]
  [ "$(jq -r '.storage_binding' "$SNAP")" = "storage-v1:default" ]
  [ "$(jq -r '.account_id' "$SNAP")" = "acct-uuid-1" ]
  # 他の個人情報は写さない
  ! grep -q 'example.com' "$SNAP" || return 1
}

@test "binding: an empty CLAUDE_SECURESTORAGE_CONFIG_DIR counts as the default store" {
  write_claude_json '"acct-uuid-1"'
  run_single CLAUDE_SECURESTORAGE_CONFIG_DIR=
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts.default.storage_binding' "$SNAP")" = "storage-v1:default" ]
  [ "$(jq -r '.accounts.default.account_id' "$SNAP")" = "acct-uuid-1" ]
}

@test "binding: no ~/.claude.json omits account_id but keeps storage_binding and usage" {
  run_single
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts.default | has("account_id")' "$SNAP")" = "false" ]
  [ "$(jq -r 'has("account_id")' "$SNAP")" = "false" ]
  [ "$(jq -r '.accounts.default.storage_binding' "$SNAP")" = "storage-v1:default" ]
  [ "$(jq -r '.storage_binding' "$SNAP")" = "storage-v1:default" ]
  [ "$(jq -r '.accounts.default.five_hour_pct' "$SNAP")" = "55" ]
}

@test "binding: invalid accountUuid values omit account_id" {
  long="$(printf 'a%.0s' $(seq 1 257))"
  for v in 'null' '123' '""' '"   "' '"a\nb"' '"a\rb"' "\"${long}\""; do
    rm -f "$SNAP" "$USAGE_PROBE_STATE"
    write_claude_json "$v"
    run_single
    [ "$status" -eq 0 ]
    [ "$(jq -r '.accounts.default | has("account_id")' "$SNAP")" = "false" ]
    [ "$(jq -r 'has("account_id")' "$SNAP")" = "false" ]
    [ "$(jq -r '.accounts.default.storage_binding' "$SNAP")" = "storage-v1:default" ]
  done
}

@test "binding: a broken ~/.claude.json omits account_id" {
  printf '{not json' > "$HOME/.claude.json"
  run_single
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts.default | has("account_id")' "$SNAP")" = "false" ]
  [ "$(jq -r '.accounts.default.five_hour_pct' "$SNAP")" = "55" ]
}

@test "binding: a 256-character accountUuid is kept" {
  long="$(printf 'a%.0s' $(seq 1 256))"
  write_claude_json "\"${long}\""
  run_single
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts.default.account_id' "$SNAP")" = "$long" ]
}

# ---------- 既定以外のストア・securestorage のあるスロット ----------

@test "binding: a slot with securestorage gets neither field under the default store" {
  write_claude_json '"acct-uuid-1"'
  write_two_slot_registry
  run env USAGE_SNAPSHOT="$SNAP" CLAUDE_ACCOUNTS_FILE="$ACCOUNTS" \
      USAGE_PROBE_RESPONSE_FILE_A="${WORK}/ra.json" USAGE_PROBE_RESPONSE_FILE_B="${WORK}/rb.json" \
      USAGE_PROBE_NOW="$NOW" "$PROBE"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts.a.account_id' "$SNAP")" = "acct-uuid-1" ]
  [ "$(jq -r '.accounts.b | has("storage_binding") or has("account_id")' "$SNAP")" = "false" ]
}

@test "binding: a non-default store writes neither field to any slot or the top level" {
  write_claude_json '"acct-uuid-1"'
  write_two_slot_registry
  for active_dir in "${WORK}/claude-b" "${WORK}/elsewhere"; do
    rm -f "$SNAP" "$USAGE_PROBE_STATE"
    run env USAGE_SNAPSHOT="$SNAP" CLAUDE_ACCOUNTS_FILE="$ACCOUNTS" \
        CLAUDE_SECURESTORAGE_CONFIG_DIR="$active_dir" \
        USAGE_PROBE_RESPONSE_FILE_A="${WORK}/ra.json" USAGE_PROBE_RESPONSE_FILE_B="${WORK}/rb.json" \
        USAGE_PROBE_NOW="$NOW" "$PROBE"
    [ "$status" -eq 0 ]
    [ "$(jq -r '.accounts.a.five_hour_pct' "$SNAP")" = "55" ]
    [ "$(jq -r '[.accounts[], .] | map(has("storage_binding") or has("account_id")) | any' "$SNAP")" = "false" ]
  done
}

# ---------- 前回値の引き継ぎ ----------

@test "binding: a slot that keeps its previous values keeps its previous fields" {
  write_claude_json '"acct-uuid-1"'
  write_two_slot_registry
  env USAGE_SNAPSHOT="$SNAP" CLAUDE_ACCOUNTS_FILE="$ACCOUNTS" \
      USAGE_PROBE_RESPONSE_FILE_A="${WORK}/ra.json" USAGE_PROBE_RESPONSE_FILE_B="${WORK}/rb.json" \
      USAGE_PROBE_NOW="$NOW" "$PROBE"
  [ "$(jq -r '.accounts.a.account_id' "$SNAP")" = "acct-uuid-1" ]
  # 2 回目: アカウントが替わり a は取得に失敗、b だけ取り直す
  write_claude_json '"acct-uuid-2"'
  run env USAGE_SNAPSHOT="$SNAP" CLAUDE_ACCOUNTS_FILE="$ACCOUNTS" USAGE_PROBE_INTERVAL=0 \
      USAGE_PROBE_RESPONSE_FILE_A="${WORK}/gone.json" USAGE_PROBE_RESPONSE_FILE_B="${WORK}/rb.json" \
      USAGE_PROBE_NOW="$((NOW + 7200))" "$PROBE"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts.a.fetched_at' "$SNAP")" = "$NOW" ]
  [ "$(jq -r '.accounts.a.storage_binding' "$SNAP")" = "storage-v1:default" ]
  [ "$(jq -r '.accounts.a.account_id' "$SNAP")" = "acct-uuid-1" ]
  [ "$(jq -r '.account_id' "$SNAP")" = "acct-uuid-1" ]
  [ "$(jq -r '.accounts.b | has("storage_binding") or has("account_id")' "$SNAP")" = "false" ]
}

@test "binding: a slot that keeps previous values without fields stays without them" {
  write_two_slot_registry
  # 1 回目: accountUuid が無く account_id 無し
  env USAGE_SNAPSHOT="$SNAP" CLAUDE_ACCOUNTS_FILE="$ACCOUNTS" \
      USAGE_PROBE_RESPONSE_FILE_A="${WORK}/ra.json" USAGE_PROBE_RESPONSE_FILE_B="${WORK}/rb.json" \
      USAGE_PROBE_NOW="$NOW" "$PROBE"
  [ "$(jq -r '.accounts.a | has("account_id")' "$SNAP")" = "false" ]
  # 2 回目: accountUuid が入っても、a は取り直していないので前回の（無い）まま
  write_claude_json '"acct-uuid-2"'
  run env USAGE_SNAPSHOT="$SNAP" CLAUDE_ACCOUNTS_FILE="$ACCOUNTS" USAGE_PROBE_INTERVAL=0 \
      USAGE_PROBE_RESPONSE_FILE_A="${WORK}/gone.json" USAGE_PROBE_RESPONSE_FILE_B="${WORK}/rb.json" \
      USAGE_PROBE_NOW="$((NOW + 7200))" "$PROBE"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts.a | has("account_id")' "$SNAP")" = "false" ]
  [ "$(jq -r 'has("account_id")' "$SNAP")" = "false" ]
  [ "$(jq -r '.accounts.a.storage_binding' "$SNAP")" = "storage-v1:default" ]
}
