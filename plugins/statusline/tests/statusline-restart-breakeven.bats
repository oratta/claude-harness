#!/usr/bin/env bats
#
# statusline-restart-breakeven:
#   2 行目の `Context N%` の隣に出す cost limit の線（`（cost limit M%）`）の契約。
#   M = 100 - (100 - R) × L / C。R=context_window.remaining_percentage、C=会話ログの最後の assistant の入力側トークン合計、
#   L=線のトークン数（キャッシュが続いていれば 20 万、最後の応答から 1 時間以上あいていれば 10 万）。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SL="${PLUGIN_DIR}/scripts/statusline.sh"
  WORK="$(mktemp -d)"
  export HOME="$WORK/home" FLATMATE_RATE_SHARE_CONF="$WORK/no-share-conf"
  unset FLATMATE_RATE_SHARE_DIR
  mkdir -p "$HOME"
  export CLAUDE_CONFIG_DIR="$WORK"
  export STATUSLINE_API_PACE=0
  export STATUSLINE_CODEX=0
  unset CLAUDE_ACCOUNTS_FILE CLAUDE_SECURESTORAGE_CONFIG_DIR STATUSLINE_RESTART_BREAKEVEN \
        STATUSLINE_RESTART_LINE_TOKENS STATUSLINE_RESTART_LINE_EXPIRED_TOKENS
  T="$WORK/t.jsonl"
}

teardown() {
  rm -rf "$WORK"
}

strip_ansi() {
  sed $'s/\033\\[[0-9;]*m//g'
}

# $1=sidechain(true/false) $2=input $3=cache_read $4=cache_creation $5=何秒前か（省略可。省略すると timestamp なし）
asst() {
  local ts=""
  if [ -n "${5:-}" ]; then ts=",\"timestamp\":\"$(jq -nr "(now - $5) | todate" | sed 's/Z$/.123Z/')\""; fi
  printf '{"type":"assistant","isSidechain":%s%s,"message":{"usage":{"input_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s,"output_tokens":5}}}\n' "$1" "$ts" "$2" "$3" "$4"
}

# $1=transcript_path（空なら入れない） $2=残量 %（既定 91。"none" なら入れない）
run_sl() {
  local rem="${2:-91}" j
  j="{\"workspace\":{\"current_dir\":\"$WORK\"},\"model\":{\"display_name\":\"Opus 5\"}"
  [ "$rem" != none ] && j="$j,\"context_window\":{\"remaining_percentage\":$rem}"
  [ -n "$1" ] && j="$j,\"transcript_path\":\"$1\""
  printf '%s}' "$j" | bash "$SL"
}

line2() { run_sl "$@" | strip_ansi | sed -n 2p; }

@test "line: C=400000 R=50 cache alive -> 200k line is 100-50*200000/400000=75 (shown next to Context)" {
  { asst false 0 0 400000 60; } > "$T"
  [[ "$(line2 "$T" 50)" == "Context 50%（cost limit 75%）"* ]] || return 1
  [[ "$(line2 "$T" 50)" != *往復* ]] || return 1
}

@test "line: C=250000 R=20 -> 100-80*200000/250000=36" {
  { asst false 0 0 250000 60; } > "$T"
  [[ "$(line2 "$T" 20)" == "Context 20%（cost limit 36%）"* ]] || return 1
}

@test "line: percent is computed, not fixed (same tokens, different auto-compact position)" {
  { asst false 0 0 250000 60; } > "$T"
  a=$(line2 "$T" 20); b=$(line2 "$T" 60)
  [[ "$a" == *"（cost limit 36%）"* ]] || return 1
  [[ "$b" == *"（cost limit 68%）"* ]] || return 1   # 100-40*200000/250000
}

@test "line: cache expired (last assistant 2h ago) uses the 100k line" {
  { asst false 0 0 250000 7200; } > "$T"
  [[ "$(line2 "$T" 20)" == *"（cost limit 68%）"* ]] || return 1   # 100-80*100000/250000
}

@test "line: exactly under 1h still uses 200k, over 1h uses 100k" {
  { asst false 0 0 250000 3500; } > "$T"
  [[ "$(line2 "$T" 20)" == *"（cost limit 36%）"* ]] || return 1
  { asst false 0 0 250000 3700; } > "$T"
  [[ "$(line2 "$T" 20)" == *"（cost limit 68%）"* ]] || return 1
}

@test "line: no timestamp is treated as cache alive" {
  { asst false 0 0 250000; } > "$T"
  [[ "$(line2 "$T" 20)" == *"（cost limit 36%）"* ]] || return 1
}

@test "line: yellow when remaining is below the line" {
  YEL=$'\033[33m'
  { asst false 0 0 250000 60; } > "$T"
  run_sl "$T" 20 | sed -n 2p | grep -qF "${YEL}（cost limit 36%）" || return 1   # 20 < 36
  run_sl "$T" 60 | sed -n 2p | grep -qF "${YEL}（cost limit 68%）" || return 1   # 60 < 68
}

@test "line: not yellow (dim) when remaining is at or above the line; line is clamped at 0" {
  DIM=$'\033[2m'
  { asst false 0 0 150000 60; } > "$T"
  run_sl "$T" 40 | sed -n 2p | grep -qF "${DIM}（cost limit 20%）" || return 1   # 100-60*200000/150000=20, 40 >= 20
  run_sl "$T" 20 | sed -n 2p | grep -qF "${DIM}（cost limit 0%）" || return 1    # 100-80*4/3<0 -> 0, 20 >= 0
}

@test "line: sidechain assistants are ignored for C" {
  { asst false 0 0 250000 60; asst true 0 0 999999 5; } > "$T"
  [[ "$(line2 "$T" 20)" == *"（cost limit 36%）"* ]] || return 1
}

@test "line: C is found even when 400+ non-assistant lines follow the last assistant" {
  { asst false 0 0 250000 60; for _ in $(seq 1 5000); do echo '{"type":"data-flow-records"}'; done; } > "$T"
  [[ "$(line2 "$T" 20)" == *"（cost limit 36%）"* ]] || return 1
}

# 出さないケースは、transcript_path なしの出力全体（色つき）と cmp で一致する
same_as_base() {
  run_sl "" "${2:-91}" > "$WORK/base.out"
  run_sl "$1" "${2:-91}" > "$WORK/got.out"
  cmp "$WORK/base.out" "$WORK/got.out"
}

@test "line: hidden when transcript is missing, unreadable, or has no assistant usage (Context N% still shown)" {
  same_as_base "$WORK/none.jsonl" || return 1
  echo '{"type":"user"}' > "$T"
  same_as_base "$T" || return 1
  echo 'not json' > "$T"
  same_as_base "$T" || return 1
  { asst true 0 0 250000; } > "$T"
  same_as_base "$T" || return 1
  [[ "$(line2 "$T")" == "Context 91%"* ]] || return 1
}

@test "line: hidden when remaining percentage is not passed" {
  { asst false 0 0 250000 60; } > "$T"
  same_as_base "$T" none || return 1
}

@test "line: hidden when usage totals are zero" {
  { asst false 0 0 0 60; } > "$T"
  same_as_base "$T" || return 1
}

@test "line: a trailing zero-usage synthetic assistant keeps C and timestamp of the last real one" {
  { asst false 0 0 250000 7200
    printf '{"type":"assistant","timestamp":"%s","message":{"model":"<synthetic>","usage":{"input_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":0}}}\n' "$(jq -nr 'now | todate')"
  } > "$T"
  [[ "$(line2 "$T" 20)" == "Context 20%（cost limit 68%）"* ]] || return 1
}

@test "line: zero-usage assistants beyond the first tail window do not hide the real C" {
  { asst false 0 0 250000 60; for _ in $(seq 410); do asst false 0 0 0 30; done; } > "$T"
  [[ "$(line2 "$T" 20)" == "Context 20%（cost limit 36%）"* ]] || return 1
}

@test "line: hidden when every assistant has zero usage totals" {
  { asst false 0 0 0 120; asst false 0 0 0 60; } > "$T"
  same_as_base "$T" || return 1
}

@test "line: STATUSLINE_RESTART_BREAKEVEN=0 hides it" {
  { asst false 0 0 250000 60; } > "$T"
  run_sl "" 20 > "$WORK/base.out"
  STATUSLINE_RESTART_BREAKEVEN=0 run_sl "$T" 20 > "$WORK/got.out"
  cmp "$WORK/base.out" "$WORK/got.out"
}

@test "line: token counts can be overridden by env" {
  { asst false 0 0 250000 60; } > "$T"
  [[ "$(STATUSLINE_RESTART_LINE_TOKENS=100000 line2 "$T" 20)" == *"（cost limit 68%）"* ]] || return 1
}

# R は整数に丸められているので、使用分が小さく文脈も小さいときは線の誤差が大きい。誤った線を出さない
@test "line: R=100 (used rounds to 0) hides the line" {
  { asst false 0 0 250000 60; } > "$T"
  same_as_base "$T" 100 || return 1
}

@test "line: hidden when C is below L/10 (rounding error of R above 5 points), shown at the boundary" {
  { asst false 0 0 19000 60; } > "$T"        # L/C = 10.5 -> 誤差 ±5.3
  same_as_base "$T" 99 || return 1
  { asst false 0 0 20000 60; } > "$T"        # L/C = 10 -> 境目は出す
  [[ "$(line2 "$T" 99)" == *"（cost limit 90%）"* ]] || return 1   # 100-1*200000/20000
}

@test "line: the 100k line tolerates a smaller C than the 200k line" {
  { asst false 0 0 10000 7200; } > "$T"      # キャッシュ切れ: L=10万, L/C=10
  [[ "$(line2 "$T" 99)" == *"（cost limit 90%）"* ]] || return 1
  { asst false 0 0 10000 60; } > "$T"        # キャッシュ継続: L=20万, L/C=20 -> 出さない
  same_as_base "$T" 99 || return 1
}
