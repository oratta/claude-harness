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

# $1=C（B は 20000 固定）→ 区画の直前の色コード（ANSI のまま）と N を "色<TAB>N" で返す
colorN() {
  { asst false 0 0 20000; asst false 0 0 "$1"; } > "$T"
  run_sl "$T" | sed -n 2p | sed -n $'s/.*\\(\033\\[[0-9;]*m\\)\\([0-9]*\\)往復以上.*/\\1\t\\2/p'
}

@test "breakeven: color codes by N (red <=10, yellow <=30, dim above) and boundaries" {
  RED=$'\033[31m'; YEL=$'\033[33m'; DIM=$'\033[2m'
  [ "$(colorN 120000)" = "${RED}"$'\t'4 ] || return 1
  [ "$(colorN 60000)" = "${RED}"$'\t'10 ] || return 1     # 境目 N=10
  [ "$(colorN 56364)" = "${YEL}"$'\t'11 ] || return 1     # N=11
  [ "$(colorN 33334)" = "${YEL}"$'\t'30 ] || return 1     # 境目 N=30
  [ "$(colorN 33000)" = "${DIM}"$'\t'31 ] || return 1     # N=31
  [ "$(colorN 30000)" = "${DIM}"$'\t'40 ] || return 1
}

@test "breakeven: C is found even when 400+ non-assistant lines follow the last assistant" {
  { asst false 0 0 20000; asst false 0 0 120000; for _ in $(seq 1 5000); do echo '{"type":"data-flow-records"}'; done; } > "$T"
  [[ "$(line2 "$T")" == *"4往復以上"* ]] || return 1
}

@test "breakeven: sidechain assistants count for neither B nor C" {
  { asst true 0 0 999999; asst false 0 0 20000; asst false 0 0 120000; asst true 0 0 5; } > "$T"
  [[ "$(line2 "$T")" == *"4往復以上"* ]] || return 1
}

# 表示しないケースは、transcript_path なしの出力全体（色つき）と cmp で一致する
same_as_base() {
  run_sl "" > "$WORK/base.out"
  run_sl "$1" > "$WORK/got.out"
  cmp "$WORK/base.out" "$WORK/got.out"
}

@test "breakeven: hidden when C <= B (whole output equals baseline)" {
  { asst false 0 0 20000; asst false 0 0 20000; } > "$T"
  same_as_base "$T" || return 1
  { asst false 0 0 20000; asst false 0 0 10000; } > "$T"
  same_as_base "$T" || return 1
}

@test "breakeven: hidden without transcript_path, missing file, or no assistant usage (whole output equals baseline)" {
  same_as_base "$WORK/none.jsonl" || return 1
  echo '{"type":"user"}' > "$T"
  same_as_base "$T" || return 1
  echo 'not json' > "$T"
  same_as_base "$T" || return 1
  { asst true 0 0 20000; asst true 0 0 120000; } > "$T"
  same_as_base "$T" || return 1
}

@test "breakeven: STATUSLINE_RESTART_BREAKEVEN=0 hides it" {
  { asst false 0 0 20000; asst false 0 0 120000; } > "$T"
  run_sl "" > "$WORK/base.out"
  STATUSLINE_RESTART_BREAKEVEN=0 run_sl "$T" > "$WORK/got.out"
  cmp "$WORK/base.out" "$WORK/got.out"
}
