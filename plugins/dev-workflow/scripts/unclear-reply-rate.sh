#!/usr/bin/env bash
# 会話ログから、期間の主の発言のうち聞き返しの語を含むものの割合を出す（issue #2101）。
# 書き方の決まりを変える前と後で、同じ定義の割合を比べるためのもの。
#
# 使い方: unclear-reply-rate.sh --since YYYY-MM-DD --until YYYY-MM-DD [--projects-dir <dir>]
#   期間は JST の日付で、since は含み until は含まない。読む場所の既定は ~/.claude/projects。
#   出力は 3 行: 「主の発言: <件数>」「聞き返し: <件数>」「割合: <百分率。小数 1 桁>%」。
#
# 数え方の定義:
#   - 語は unclear-reply-rephrase.sh の WORDS をそのファイルから読む（写しを持たない）。逆引用符 3 つの
#     ブロック（閉じが無ければ発言の終わりまで）と `>` の引用の行は探さない（同じスクリプトと同じ）
#   - 主の発言として数えるのは、type が user で、サブエージェントの会話（isSidechain・パスに subagents/）
#     でなく、isMeta でなく、tool_result でなく、本文が `<` で始まらず（task-notification・command・
#     local-command・pasted_contents などの包み）、`親エピック #` で始まらない（親から子への返事）ものだけ。
#     同じ uuid は 1 回だけ数える
#
# 守備範囲: 拾いたいのは、同じ定義で前後を比べられないこと（語の一覧の写しがずれる、期間の境目が揺れる）。
#   次の入力はこのふるい分けを通ってしまってよい: 包みに入らず本文に直接貼り付けた長文の中に語がある発言、
#   Claude の文を引用の印なしで写した発言、聞き返しでない意味で語を使った発言。比べるのは同じ定義での
#   変える前と後の割合なので、これらの穴を塞ぎ切ることは完了条件にしない。
set -euo pipefail

usage() { echo "usage: $0 --since YYYY-MM-DD --until YYYY-MM-DD [--projects-dir <dir>]" >&2; exit 2; }

SINCE="" UNTIL="" DIR="${HOME}/.claude/projects"
while [ $# -gt 0 ]; do
  case "$1" in
    --since) SINCE="${2:-}"; shift 2 || usage ;;
    --until) UNTIL="${2:-}"; shift 2 || usage ;;
    --projects-dir) DIR="${2:-}"; shift 2 || usage ;;
    *) usage ;;
  esac
done
[ -n "$SINCE" ] && [ -n "$UNTIL" ] || usage
[ -d "$DIR" ] || { echo "not a directory: $DIR" >&2; exit 2; }

WORDS_SRC="$(cd "$(dirname "$0")" && pwd)/unclear-reply-rephrase.sh"

python3 -I - "$SINCE" "$UNTIL" "$DIR" "$WORDS_SRC" <<'PY'
import json, os, re, sys
from datetime import datetime, timedelta, timezone

since_s, until_s, root, words_src = sys.argv[1:5]
JST = timezone(timedelta(hours=9))
try:
    since = datetime.strptime(since_s, "%Y-%m-%d").replace(tzinfo=JST)
    until = datetime.strptime(until_s, "%Y-%m-%d").replace(tzinfo=JST)
except ValueError:
    print("dates must be YYYY-MM-DD", file=sys.stderr); sys.exit(2)

m = re.search(r"^WORDS='(.*?)'", open(words_src, encoding="utf-8").read(), re.S | re.M)
if not m:
    print("WORDS not found in " + words_src, file=sys.stderr); sys.exit(2)
words = [w for w in m.group(1).split("\n") if w]

def text_of(content):
    if isinstance(content, str):
        return content
    if not isinstance(content, list):
        return None
    parts = []
    for c in content:
        if not isinstance(c, dict):
            continue
        if c.get("type") == "tool_result":
            return None
        if c.get("type") == "text" and isinstance(c.get("text"), str):
            parts.append(c["text"])
    return "\n".join(parts)

def searchable(text):
    kept, fence = [], False
    for line in text.splitlines():
        head = line.lstrip()
        if head.startswith("```"):
            fence = not fence
            continue
        if fence or head.startswith(">"):
            continue
        kept.append(line)
    return "\n".join(kept)

seen, total, hits = set(), 0, 0
for d, _, files in os.walk(root):
    if "subagents" in d.split(os.sep):
        continue
    for name in files:
        if not name.endswith(".jsonl"):
            continue
        with open(os.path.join(d, name), encoding="utf-8", errors="replace") as f:
            for line in f:
                try:
                    r = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(r, dict) or r.get("type") != "user":
                    continue
                if r.get("isSidechain") or r.get("isMeta"):
                    continue
                try:
                    at = datetime.fromisoformat(str(r.get("timestamp", "")).replace("Z", "+00:00"))
                except ValueError:
                    continue
                if at.tzinfo is None or not (since <= at < until):
                    continue
                msg = r.get("message")
                text = text_of(msg.get("content")) if isinstance(msg, dict) else None
                if not text or not text.strip():
                    continue
                head = text.lstrip()
                if head.startswith("<") or head.startswith("親エピック #"):
                    continue
                uid = r.get("uuid")
                if uid:
                    if uid in seen:
                        continue
                    seen.add(uid)
                total += 1
                body = searchable(text)
                if any(w in body for w in words):
                    hits += 1

print(f"主の発言: {total}")
print(f"聞き返し: {hits}")
print(f"割合: {(100.0 * hits / total) if total else 0.0:.1f}%")
PY
