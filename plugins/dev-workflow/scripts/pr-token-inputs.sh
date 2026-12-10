#!/usr/bin/env bash
# PR トークン計測の hook（pr-token-guard.sh）が読む、記録先ごとの入力ファイルを書き直す（#2076）。
#
#   pr-token-inputs.sh --repo <owner>/<repo> --record <記録先番号> [--number <PR 番号>]... \
#     [--codex-home <dir>]... [--session-records <外部 JSONL>]
#
# 書き先は <git common dir>/dev-workflow/pr-token-inputs/<記録先番号>.json（同じリポジトリのどの worktree からも同じファイル）。
# 中身は repo・record・numbers（記録先と PR の番号）・codex_homes・session_records。毎回全体を書き直すので、
# 前に渡した値も含めて全部を渡す。書いたパスを stdout に出す。引数の誤り・git の外は何も書かず exit 1。
set -uo pipefail
repo="" record="" session_records=""
nums=() homes=()
fail() { echo "pr-token-inputs: $1" >&2; exit 1; }
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ -n "${2-}" ] || fail "--repo needs <owner>/<repo>"; repo="$2"; shift 2 ;;
    --record) [[ "${2-}" =~ ^[0-9]+$ ]] || fail "--record needs a number"; record="$2"; shift 2 ;;
    --number) [[ "${2-}" =~ ^[0-9]+$ ]] || fail "--number needs a number"; nums+=("$2"); shift 2 ;;
    --codex-home) [ -n "${2-}" ] || fail "--codex-home needs a directory"; homes+=("$2"); shift 2 ;;
    --session-records) [ -n "${2-}" ] || fail "--session-records needs a file"; session_records="$2"; shift 2 ;;
    *) fail "unknown arg: $1" ;;
  esac
done
[ -n "$repo" ] && [ -n "$record" ] || fail "missing --repo or --record"
common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || fail "not in a git repository"
dir="${common}/dev-workflow/pr-token-inputs"
mkdir -p "$dir" || fail "cannot create $dir"
out="${dir}/${record}.json"
python3 -I -c '
import json, sys
repo, record, sr, out = sys.argv[1:5]
rest = sys.argv[5:]
sep = rest.index("--")
nums, homes = rest[:sep], rest[sep + 1:]
numbers = []
for n in [int(record)] + [int(x) for x in nums]:
    if n not in numbers:
        numbers.append(n)
data = {"repo": repo, "record": int(record), "numbers": numbers, "codex_homes": homes}
if sr:
    data["session_records"] = sr
tmp = out + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False)
import os
os.replace(tmp, out)
' "$repo" "$record" "$session_records" "$out" ${nums[@]+"${nums[@]}"} -- ${homes[@]+"${homes[@]}"} || fail "cannot write $out"
echo "$out"
