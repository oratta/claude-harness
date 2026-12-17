#!/usr/bin/env bats
#
# 会話ログから、期間の主の発言のうち聞き返しの語を含むものの割合を出す（issue #2101）。
# 作りもののログで、数える発言・数えない種類・期間の境目・語の一覧の読み取りを確かめる。
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。
# 否定検査と単独の [[ ]] は書かない（openspec/specs/bats-assertion-guard/spec.md）。

bats_require_minimum_version 1.5.0

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/unclear-reply-rate.sh"
  P="${BATS_TEST_TMPDIR}/projects"
  mkdir -p "$P/proj/sess1/subagents"
  LOG="$P/proj/sess1.jsonl"
  : > "$LOG"
}

# user_line <uuid> <UTC の時刻> <本文> [追加の JSON の欄] — 利用者の発言を 1 行足す
user_line() {
  local extra="${4:-}"
  [ -n "$extra" ] || extra='{}'
  python3 -I - "$1" "$2" "$3" "$extra" >> "${5:-$LOG}" <<'PY'
import json, sys
uid, at, text, extra = sys.argv[1:5]
r = {"type": "user", "uuid": uid, "timestamp": at, "message": {"role": "user", "content": text}}
r.update(json.loads(extra))
print(json.dumps(r, ensure_ascii=False))
PY
}

rate() { run --separate-stderr bash "$SCRIPT" --projects-dir "$P" "$@"; }

@test "counts owner messages and those with an unclear-reply word" {
  user_line a1 2026-12-01T01:00:00Z 'これは何言ってるの'
  user_line a2 2026-12-01T02:00:00Z '進めて'
  user_line a3 2026-12-01T03:00:00Z 'OK'
  user_line a4 2026-12-01T04:00:00Z 'わからん'
  rate --since 2026-12-01 --until 2026-12-02
  [ "$status" -eq 0 ]
  [ "$output" = $'主の発言: 4\n聞き返し: 2\n割合: 50.0%' ]
}

@test "kinds that are not owner messages are not counted" {
  user_line b1 2026-12-01T01:00:00Z 'わからん' '{"isSidechain": true}'
  user_line b2 2026-12-01T01:00:00Z 'わからん' '{"isMeta": true}'
  user_line b3 2026-12-01T01:00:00Z '<task-notification>わからん</task-notification>'
  user_line b4 2026-12-01T01:00:00Z '<command-name>/x</command-name> わからん'
  user_line b5 2026-12-01T01:00:00Z '親エピック #1 の判断: わからん'
  user_line b6 2026-12-01T01:00:00Z 'わからん' '{}' "$P/proj/sess1/subagents/agent-x.jsonl"
  user_line b7 2026-12-01T01:00:00Z 'x' '{"message": {"role": "user", "content": [{"type": "tool_result", "content": "わからん"}]}}'
  user_line b8 2026-12-01T01:00:00Z 'x' '{"type": "assistant"}'
  user_line b9 2026-12-01T01:00:00Z '数える'
  rate --since 2026-12-01 --until 2026-12-02
  [ "$status" -eq 0 ]
  [ "$output" = $'主の発言: 1\n聞き返し: 0\n割合: 0.0%' ]
}

@test "text blocks in a list are read and the same uuid is counted once" {
  user_line c1 2026-12-01T01:00:00Z 'x' '{"message": {"role": "user", "content": [{"type": "text", "text": "意味不明"}]}}'
  user_line c1 2026-12-01T01:00:00Z 'x' '{"message": {"role": "user", "content": [{"type": "text", "text": "意味不明"}]}}' "$P/proj/sess2.jsonl"
  rate --since 2026-12-01 --until 2026-12-02
  [ "$output" = $'主の発言: 1\n聞き返し: 1\n割合: 100.0%' ]
}

@test "fenced blocks and quoted lines are not searched" {
  user_line d1 2026-12-01T01:00:00Z $'これを見て\n```\nわからん\n```'
  user_line d2 2026-12-01T01:00:00Z $'> わからん\n了解'
  user_line d3 2026-12-01T01:00:00Z $'```\n閉じない わからん'
  rate --since 2026-12-01 --until 2026-12-02
  [ "$output" = $'主の発言: 3\n聞き返し: 0\n割合: 0.0%' ]
}

@test "the period is JST dates with since included and until excluded" {
  # JST 2026-12-01 00:00 = UTC 2026-11-30T15:00
  user_line e1 2026-11-30T14:59:59Z 'わからん'
  user_line e2 2026-11-30T15:00:00Z 'わからん'
  user_line e3 2026-12-01T14:59:59Z '進めて'
  user_line e4 2026-12-01T15:00:00Z 'わからん'
  rate --since 2026-12-01 --until 2026-12-02
  [ "$output" = $'主の発言: 2\n聞き返し: 1\n割合: 50.0%' ]
}

@test "the words are read from unclear-reply-rephrase.sh, not a copy" {
  local d="${BATS_TEST_TMPDIR}/scripts"
  mkdir -p "$d"
  cp "$SCRIPT" "$d/"
  python3 -I -c 'import sys; s=open(sys.argv[1],encoding="utf-8").read(); open(sys.argv[2],"w",encoding="utf-8").write(s.replace("なに言って'"'"'", "なに言って\nぴよぴよ'"'"'", 1))' \
    "${PLUGIN_DIR}/scripts/unclear-reply-rephrase.sh" "$d/unclear-reply-rephrase.sh"
  grep -qx "ぴよぴよ'" "$d/unclear-reply-rephrase.sh"
  user_line f1 2026-12-01T01:00:00Z 'ぴよぴよ'
  run --separate-stderr bash "$d/unclear-reply-rate.sh" --projects-dir "$P" --since 2026-12-01 --until 2026-12-02
  [ "$output" = $'主の発言: 1\n聞き返し: 1\n割合: 100.0%' ]
  rate --since 2026-12-01 --until 2026-12-02
  [ "$output" = $'主の発言: 1\n聞き返し: 0\n割合: 0.0%' ]
}

@test "missing or bad arguments exit 2" {
  rate --since 2026-12-01
  [ "$status" -eq 2 ]
  rate --since 2026/12/01 --until 2026-12-02
  [ "$status" -eq 2 ]
  run --separate-stderr bash "$SCRIPT" --projects-dir "${BATS_TEST_TMPDIR}/nope" --since 2026-12-01 --until 2026-12-02
  [ "$status" -eq 2 ]
}
