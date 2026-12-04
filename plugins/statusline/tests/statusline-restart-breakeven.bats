#!/usr/bin/env bats
#
# statusline-restart-breakeven:
#   2 行目のコンテキスト残量の隣に出す「引き継いで再起動した方が安くなる損益分岐」の区画の契約。
#   N = 20B / (C - B) の切り上げ。B は最初の、C は最後の assistant の usage の入力側合計（サイドチェーンを除く）。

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
  unset CLAUDE_ACCOUNTS_FILE CLAUDE_SECURESTORAGE_CONFIG_DIR STATUSLINE_RESTART_BREAKEVEN
  T="$WORK/t.jsonl"
}

teardown() {
  rm -rf "$WORK"
}

strip_ansi() {
  sed $'s/\033\\[[0-9;]*m//g'
}

# $1=sidechain(true/false) $2=input $3=cache_read $4=cache_creation → assistant 1 行
asst() {
  printf '{"type":"assistant","isSidechain":%s,"message":{"usage":{"input_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s,"output_tokens":5}}}\n' "$1" "$2" "$3" "$4"
}

# $1=transcript_path（空なら入れない）
run_sl() {
  local j="{\"workspace\":{\"current_dir\":\"$WORK\"},\"model\":{\"display_name\":\"Opus 5\"},\"context_window\":{\"remaining_percentage\":91}"
  [ -n "$1" ] && j="$j,\"transcript_path\":\"$1\""
  printf '%s}' "$j" | bash "$SL"
}

line2() { run_sl "$1" | strip_ansi | sed -n 2p; }

@test "breakeven: B=20000 C=120000 shows N=4 next to Context" {
  { asst false 100 0 19900; echo '{"type":"user"}'; asst false 10 100000 19990; } > "$T"
  [[ "$(line2 "$T")" == "Context 91%  4往復以上続くなら再起動が得"* ]] || return 1
}

@test "breakeven: N rounds up" {
  { asst false 0 0 20000; asst false 0 0 90000; } > "$T"   # 400000/70000=5.71 -> 6
  [[ "$(line2 "$T")" == *" 6往復以上"* ]] || return 1
}

@test "breakeven: color differs by threshold" {
  col() { run_sl "$T" | sed -n 2p | grep -o $'\033\\[[0-9;]*m[0-9]*往復' | head -1 | sed 's/[0-9]*往復//'; }
  { asst false 0 0 20000; asst false 0 0 120000; } > "$T"; a=$(col)   # N=4
  { asst false 0 0 20000; asst false 0 0 40000; } > "$T"; b=$(col)    # N=20
  { asst false 0 0 20000; asst false 0 0 30000; } > "$T"; c=$(col)    # N=40
  [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] || return 1
  [ "$a" != "$b" ] && [ "$b" != "$c" ] && [ "$a" != "$c" ] || return 1
}

@test "breakeven: sidechain assistants count for neither B nor C" {
  { asst true 0 0 999999; asst false 0 0 20000; asst false 0 0 120000; asst true 0 0 5; } > "$T"
  [[ "$(line2 "$T")" == *"4往復以上"* ]] || return 1
}

@test "breakeven: hidden when C <= B" {
  { asst false 0 0 20000; asst false 0 0 20000; } > "$T"
  [[ "$(line2 "$T")" != *"再起動"* ]] || return 1
  [[ "$(line2 "$T")" == "Context 91%"* ]] || return 1
}

@test "breakeven: hidden without transcript_path, missing file, or no assistant usage" {
  [[ "$(line2 "")" != *"再起動"* ]] || return 1
  [[ "$(line2 "$WORK/none.jsonl")" != *"再起動"* ]] || return 1
  echo '{"type":"user"}' > "$T"
  [[ "$(line2 "$T")" != *"再起動"* ]] || return 1
  echo 'not json' > "$T"
  [[ "$(line2 "$T")" != *"再起動"* ]] || return 1
}

@test "breakeven: STATUSLINE_RESTART_BREAKEVEN=0 hides it" {
  { asst false 0 0 20000; asst false 0 0 120000; } > "$T"
  [[ "$(STATUSLINE_RESTART_BREAKEVEN=0 line2 "$T")" != *"再起動"* ]] || return 1
}
