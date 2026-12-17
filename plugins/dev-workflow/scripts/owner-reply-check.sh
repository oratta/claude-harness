#!/usr/bin/env bash
# owner-reply-check.sh — 主が会話で返した許容の発言が、そのセッションの会話ログに主の発言として実在するかを確かめる。
#
# 使い方（2 つ。どちらも前に --codex <Codex のホーム> <cwd> を置ける）:
#   owner-reply-check.sh <セッション ID> <原文>                 既定の使い方（引数がちょうど 2 個でなければ exit 2）
#   owner-reply-check.sh --locate <セッション ID> <原文>        主の発言の場所（uuid）を引く（エピックの親が使う。issue #1059）
#   ほかの -- で始まる最初の引数は使い方の誤りで exit 2（エピックの照合の使い方は禁止の一覧に置き換えてなくした）。
#   読むのは ${OWNER_REPLY_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}/*/<セッション ID>.jsonl だけ
#   （<セッション ID>/subagents/ の下は読まない）。OWNER_REPLY_PROJECTS_DIR はテスト用の差し替え口。
# 比べ方: 原文と各発言の本文の連続する空白（改行を含む）を 1 個の空白にまとめ、前後の空白を落として部分一致。
# 主の発言として数える行（次の 2 つの形のどちらか。2 つの使い方で同じ）:
#   [A] 親のターンの途中に届いた主の発言（issue #1955）: type が "attachment"、isSidechain と isMeta が true でない、
#       attachment.type が "queued_command"、attachment.commandMode が "prompt"、attachment.origin が {"kind": "human"}、
#       attachment.prompt が文字列。本文は attachment.prompt で、下の 6・7・9 を当てる。uuid と timestamp は行の最上位の値。
#       queue-operation の行は数えない（uuid が無く、本体の行が別にある）。
#   [B] 次のすべてを満たす type:"user" の行:
#   1. type が "user"            2. isSidechain が true でない
#   3. isMeta が true でない（4 のチャンネルの行は除かない。実物は isMeta: true で残る）
#   4. origin のキーがあるなら（null を含む）origin.kind が "human"、または "channel" で次のすべてを満たす（issue #1125）:
#      origin.server が空でない文字列／本文が先頭の空白なしに開きタグ <channel( 名前="値")*>＋改行で始まる／
#      属性名に重複が無い／source 属性が origin.server と同じ／user_id 属性が空でない／
#      末尾（後ろの空白を除く）が改行＋</channel>／(origin.server, user_id) が OWNER_REPLY_CHANNEL_SENDERS にある／
#      中身に </channel> や <channel の形のタグが無く（1 行に塊がちょうど 1 つ）、content が文字列か text 部品 1 つの配列／
#      中身に user_id=" が無く、中身のどの行も "> で終わらない（meta の値の " と改行で開きタグを早く閉じる偽装を落とす）。
#      OWNER_REPLY_CHANNEL_SENDERS は <server>=<ID> を空白かカンマで区切って並べる（例 plugin:discord:discord=<主の Discord ID>）。
#      未設定か空ならチャンネルの行は数えない。チャンネルの行は開きタグと閉じタグを外した中身を本文とし、6・7・9 は中身に当てる。
#      照合にユーザー名（user 属性）は使わない。
#   5. message.content が文字列、または type:"text" の要素だけの配列（tool_result を含む配列は数えない）
#   6. 本文が "Another Claude session sent a message" で始まらず、"<teammate-message" を含まない
#   7. 本文が <bash-stdout> / <bash-stderr> / <local-command-stdout> / <local-command-stderr> で始まらない
#   8. isCompactSummary が true でない（会話の圧縮後にモデルが書いた要約の行。本文の書き出しでは判定しない）
#   9. 本文（先頭の空白を除く）が "主の返事（親エピック #" / "親エピック #" で始まらず、<command-args> の中身
#      （先頭の空白を除く）が "#<数字> （エピック #<数字> の子。" か、子の "#<数字>" の前に "<owner>/<repo>" を付けた形で
#      始まらない（エピックの親が子の端末に打ち込んだ返事と、
#      子を起動する指示）。<command-args> の頭の出どころは scripts/epic-dispatch.sh の次の 2 つの文字列で、
#      ここはそれに結び付いている（epic-dispatch.sh の文を変えたらこの条件と bats の入力も直す）:
#        launch（epic-dispatch.sh の cmd_launch の prompt=）:            /develop #$n （エピック #$epic の子。親ワークツリー $parent から ${lname_label} で起動）（${lname_label} は Orca か tmux）
#        reply --relaunch（epic-dispatch.sh の deliver_reply の prompt=）: /develop #$n （エピック #$epic の子。返事を受けて起動し直し） $msg
#      別のリポジトリの子は、子の番号にリポジトリを付け、エピックのリポジトリの句を足す:
#        launch:           /develop $crepo#$num （エピック #$epic の子。エピックのリポジトリ ${erepo}。親ワークツリー $parent から ${lname_label} で起動）
#        reply --relaunch: /develop <repo>#<number> （エピック #$epic の子。エピックのリポジトリ <エピックの repo>。返事を受けて起動し直し） $msg
#   <command-args>（スラッシュコマンドの引数）と <bash-input>（主が ! で打った入力）は、9 に当たらなければタグごと本文として比べる。
# 出力:
#   既定:      一致した発言ごとに "MATCH: <timestamp> <空白をまとめた本文の全文>"、最後に "MATCHES=<件数>"
#   --locate:  一致した発言ごとに "MATCH: <timestamp> <uuid> <空白をまとめた本文の全文>"（uuid の無い行は出さず数えない）、
#              最後に "MATCHES=<件数>"
# 子のセッション（issue #1848）: 会話ログに 9 の子を起動する指示の行（type:"user" の行か queued_command の行。<command-args>
#   の形のほか、展開前の生の形として本文の先頭が "/develop"・"/dev-workflow:develop"・"$develop" に続けて "#<数字> （エピック #<数字> の子。" か "<owner>/<repo>#<数字> （エピック #<数字> の子。"
#   で始まる行）が 1 行でもあれば、そのセッションの端末はエージェントが打ち込める子のセッションとみなし、[A] と、[B] のうち
#   チャンネルの行でないもの（origin.kind が human か origin の無い行）を数えない（Codex では本人入力を数えない）。
#   許可した送信者のチャンネルの行だけを数え、その一致が 0 件なら終了コード 2（stderr に理由。端末の行に一致があってもなくても）。
# 終了コード: 0 = 一致 / 1 = 一致なし /
#   2 = 子のセッションで数えられる一致なし・引数の不備・不正なセッション ID・空の原文・会話ログなし・python3 なし・空白をまとめると空になる原文・会話ログを読めない・
#       OWNER_REPLY_CHANNEL_SENDERS に <server>=<ID> の形でない項目がある（空の項目は数えない）
#   （2 は「確かめられない」。呼び出し側は 1 と同じく通さない側に倒す）
#
# 許容の意思は見ない（部分一致なので「許容しない」の一部の「許容」も一致する）。呼び出し側（pr-review-gate 手順 5）が
# MATCH 行の全文で読む。会話ログの改変と、子を起動する指示の行が無いセッション（主が自分で開いたセッション・常駐エージェント・
# エピックの親など）に別のエージェントが tmux send-keys などで打ち込んだ文（origin.kind が human で残る）は区別できない
# （spec の守備範囲を参照）。子を起動する指示の行があるセッションへの打ち込みは、上の子のセッションの扱いで数えない。
set -euo pipefail

UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
# Explicit Codex input uses the same matching rules on the selected rollout.
codex_home=""; codex_cwd=""; provider="claude"
if [ "${1:-}" = --codex ]; then
  [ "$#" -ge 3 ] || exit 2
  provider=codex; codex_home="$2"; codex_cwd="$3"
  shift 3
fi
mode="default"
case "${1:-}" in
  --locate) mode="locate"; shift ;;
  --*) echo "usage: $0 [--codex <codex-home> <cwd>] [--locate] <session-id> <excerpt>" >&2; exit 2 ;;
esac

if [ "$#" -ne 2 ]; then
  echo "usage: $0 [--codex <codex-home> <cwd>] [--locate] <session-id> <excerpt>" >&2
  exit 2
fi
session_id="$1"; excerpt="$2"

if ! [[ "$session_id" =~ $UUID_RE ]]; then
  echo "owner-reply-check: session id is not a UUID: $session_id" >&2
  exit 2
fi

if [ -z "${excerpt//[[:space:]]/}" ]; then
  echo "owner-reply-check: excerpt is blank" >&2
  exit 2
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "owner-reply-check: python3 not found" >&2
  exit 2
fi

projects_dir="${OWNER_REPLY_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"

logs=()
if [ "$provider" = claude ]; then
  for f in "$projects_dir"/*/"$session_id".jsonl; do
    [ -f "$f" ] && logs+=("$f")
  done
  if [ "${#logs[@]}" -eq 0 ]; then
    echo "owner-reply-check: no conversation log for session $session_id under $projects_dir" >&2
    exit 2
  fi
fi

# Bash 3.2 treats an empty array as unset under nounset.
PYTHONDONTWRITEBYTECODE=1 python3 -I - "$provider" "$(dirname "$0")/codex-session-read.py" "$codex_home" "$codex_cwd" "$session_id" "$mode" "$excerpt" ${logs[@]+"${logs[@]}"} <<'PY'
import importlib.util
import json
import os
import re
import sys

FORWARD_PREFIX = "Another Claude session sent a message"
OUTPUT_PREFIXES = ("<bash-stdout>", "<bash-stderr>", "<local-command-stdout>", "<local-command-stderr>")
# 9 つ目の条件（issue #1059）。出どころは冒頭の説明（epic-dispatch.sh の cmd_launch / deliver_reply の prompt=）
RELAY_PREFIXES = ("主の返事（親エピック #", "親エピック #")
DISPATCH_ARGS = re.compile(r"<command-args>\s*(?:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#\d+\s*（エピック #\d+ の子。")
# 子のセッションの印（issue #1848）。展開前の生の形（epic-dispatch.sh の prompt= の文字列そのまま。queued_command の prompt や
# Codex の入力）は /develop・/dev-workflow:develop・$develop に続けて同じ形で始まる
RAW_DISPATCH = re.compile(r"\s*(?:/(?:dev-workflow:)?develop|\$develop)\s+(?:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#\d+\s*（エピック #\d+ の子。")


def dispatch_text(text):
    return bool(DISPATCH_ARGS.search(text) or RAW_DISPATCH.match(text))
# チャンネル経由の行（issue #1125）。開きタグは Claude Code がチャンネルプラグインの通知の meta から組み立てて本文の先頭に置く
CHANNEL_OPEN = re.compile(r'<channel((?: [A-Za-z_][A-Za-z0-9_]*="[^"\n]*")*)>\n')
CHANNEL_ATTR = re.compile(r' ([A-Za-z_][A-Za-z0-9_]*)="([^"\n]*)"')
CHANNEL_CLOSE = "\n</channel>"
# 中身にチャンネルのタグがあれば数えない（1 行に塊が 2 つ以上あると、続きの塊の送信者を確かめられないため）
CHANNEL_TAG = re.compile(r"</?channel[\s>]")
# 中身に user_id=" があるか、中身のどこかの行が "> で終われば数えない。user_id より前の meta の値に " と改行を入れると
# 開きタグが早く閉じ、偽の user_id を先頭に置いたまま本物の属性の残り（user_id=" と "> の行末）が中身へ押し出されるため
CHANNEL_SPOOF = re.compile(r'user_id="|">(?:\n|$)')
SENDERS_ENV = "OWNER_REPLY_CHANNEL_SENDERS"
SENDER_ITEM = re.compile(r"[^=\s,]+=[^=\s,]+")


def load_channel_senders():
    """OWNER_REPLY_CHANNEL_SENDERS を (server, ID) の組の集合にする。形の誤りは exit 2（確かめられない）。"""
    raw = os.environ.get(SENDERS_ENV, "")
    senders = set()
    for item in re.split(r"[\s,]+", raw):
        if not item:
            continue
        if not SENDER_ITEM.fullmatch(item):
            sys.stderr.write("owner-reply-check: %s has a malformed entry (expected <server>=<id>): %s\n" % (SENDERS_ENV, item))
            sys.exit(2)
        server, sender = item.split("=", 1)
        senders.add((server, sender))
    return senders


CHANNEL_SENDERS = load_channel_senders()


def channel_inside(origin, text, part_count):
    """チャンネルの行の送信者が許可されていれば、開きタグと閉じタグを外した中身を返す。読めない・許可されていなければ None。"""
    if part_count != 1:  # content が 2 つ以上の text 部品の配列なら数えない
        return None
    server = origin.get("server")
    if not isinstance(server, str) or not server:
        return None
    head = CHANNEL_OPEN.match(text)
    if head is None:
        return None
    attrs = CHANNEL_ATTR.findall(head.group(1))
    names = [name for name, _ in attrs]
    if len(names) != len(set(names)):
        return None
    attr = dict(attrs)
    if attr.get("source") != server or not attr.get("user_id"):
        return None
    # 末尾（後ろの空白を除く）が改行のあとの </channel>。閉じタグの前の改行は開きタグの行末の改行と兼ねてよい（中身が空のとき）
    full = text.rstrip()
    end = len(full) - len(CHANNEL_CLOSE)
    if not full.endswith(CHANNEL_CLOSE) or end < head.end() - 1:
        return None
    if (server, attr["user_id"]) not in CHANNEL_SENDERS:
        return None
    inside = full[head.end():end]
    if CHANNEL_TAG.search(inside) or CHANNEL_SPOOF.search(inside):
        return None
    return inside


def norm(text):
    return re.sub(r"\s+", " ", text).strip()


def body_ok(text):
    """本文の 6・7・9 の条件。通れば本文を、落ちれば None を返す。"""
    stripped = text.lstrip()
    if stripped.startswith(FORWARD_PREFIX) or "<teammate-message" in text:
        return None
    if stripped.startswith(OUTPUT_PREFIXES):
        return None
    if stripped.startswith(RELAY_PREFIXES) or DISPATCH_ARGS.search(text):
        return None
    return text


def queued_text(rec):
    """親のターンの途中に届いた主の発言（type:"attachment" の queued_command の行）なら本文を、そうでなければ None を返す（issue #1955）。"""
    if rec.get("isSidechain") is True or rec.get("isMeta") is True:
        return None
    att = rec.get("attachment")
    if not isinstance(att, dict) or att.get("type") != "queued_command":
        return None
    if att.get("commandMode") != "prompt":
        return None
    origin = att.get("origin")
    if not isinstance(origin, dict) or origin.get("kind") != "human":
        return None
    prompt = att.get("prompt")
    if not isinstance(prompt, str):
        return None
    return body_ok(prompt)


def is_dispatch(rec):
    """エピックの子を起動する指示の行（type:"user" の行か queued_command の行）なら True（issue #1848）。"""
    if not isinstance(rec, dict) or rec.get("isSidechain") is True:
        return False
    if rec.get("type") == "attachment":
        att = rec.get("attachment")
        if not isinstance(att, dict) or att.get("type") != "queued_command":
            return False
        prompt = att.get("prompt")
        return isinstance(prompt, str) and dispatch_text(prompt)
    if rec.get("type") != "user":
        return False
    message = rec.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    if isinstance(content, str):
        texts = [content]
    elif isinstance(content, list):
        texts = [item.get("text") for item in content if isinstance(item, dict) and isinstance(item.get("text"), str)]
        texts.append("\n".join(texts))  # 要素をまたいで書かれた起動の指示も拾う
    else:
        return False
    return any(dispatch_text(text) for text in texts)


def codex_child(session):
    """Codex の rollout に子を起動する入力があれば True（issue #1848）。"""
    return any(event["kind"] == "input" and isinstance(event.get("text"), str) and bool(RAW_DISPATCH.match(event["text"]))
               for turn in session["turns"] for event in turn["events"])


def owner_text(rec):
    """主の発言なら (本文, チャンネルの行か) を、そうでなければ (None, False) を返す。"""
    if isinstance(rec, dict) and rec.get("type") == "attachment":
        return queued_text(rec), False
    text = owner_text_user(rec)
    channel = isinstance(rec, dict) and isinstance(rec.get("origin"), dict) and rec["origin"].get("kind") == "channel"
    return text, channel


def owner_text_user(rec):
    """type:"user" の行が主の発言なら本文を、そうでなければ None を返す。"""
    if not isinstance(rec, dict) or rec.get("type") != "user":
        return None
    if rec.get("isSidechain") is True:
        return None
    if rec.get("isCompactSummary") is True:  # 会話の圧縮後にモデルが書いた要約（issue #756）
        return None
    channel = None
    if "origin" in rec:
        origin = rec.get("origin")
        if not isinstance(origin, dict) or origin.get("kind") not in ("human", "channel"):
            return None
        if origin.get("kind") == "channel":
            channel = origin
    # isMeta はチャンネルの行だけ見ない（実物のチャンネルの行は isMeta: true で残る。送信者の確かめで代える。issue #1125）
    if channel is None and rec.get("isMeta") is True:
        return None
    message = rec.get("message")
    if not isinstance(message, dict):
        return None
    content = message.get("content")
    if isinstance(content, str):
        text = content
        part_count = 1
    elif isinstance(content, list) and content:
        parts = []
        for item in content:
            if not isinstance(item, dict) or item.get("type") != "text" or not isinstance(item.get("text"), str):
                return None
            parts.append(item["text"])
        text = "\n".join(parts)
        part_count = len(parts)
    else:
        return None
    if channel is not None:
        text = channel_inside(channel, text, part_count)
        if text is None:
            return None
    return body_ok(text)


def read_records(paths):
    if codex is not None:
        yield from codex.owner_records(session)
        return
    for path in paths:
        try:
            with open(path, encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    try:
                        yield json.loads(line)
                    except ValueError:
                        continue
        except OSError as err:
            sys.stderr.write("owner-reply-check: cannot read %s: %s\n" % (path, err))
            sys.exit(2)


provider, source, home, cwd, thread = sys.argv[1:6]
mode, raw_excerpt = sys.argv[6:8]
paths = sys.argv[8:]
codex = None
if provider == "codex":
    spec = importlib.util.spec_from_file_location("codex_session_read", source)
    codex = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    try:
        spec.loader.exec_module(codex)
        session = codex.read_session(home, cwd, thread)
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        sys.stderr.write("owner-reply-check: unreadable Codex rollout\n")
        sys.exit(2)
excerpt = norm(raw_excerpt)
if not excerpt:
    sys.stderr.write("owner-reply-check: excerpt is blank after normalizing whitespace\n")
    sys.exit(2)
records = list(read_records(paths))
# 子のセッション（エージェントが端末に打ち込める）では、端末の入力を主の発言と数えない（issue #1848）
if codex is not None:
    try:
        child = codex_child(session)
    except (KeyError, TypeError, AttributeError):
        sys.stderr.write("owner-reply-check: unreadable Codex rollout\n")
        sys.exit(2)
else:
    child = any(is_dispatch(rec) for rec in records)
matches = 0
found = []
for rec in records:
    text, channel = owner_text(rec)
    if text is None:
        continue
    if child and (codex is not None or not channel):
        continue
    body = norm(text)
    searchable = map(norm, codex.unquoted(text)) if codex is not None else (body,)
    if not any(excerpt in part for part in searchable):
        continue
    if mode == "locate":
        uuid = rec.get("uuid")
        if not isinstance(uuid, str) or not uuid:
            continue
        found.append("MATCH: %s %s %s" % (rec.get("timestamp", ""), uuid, body))
    else:
        found.append("MATCH: %s %s" % (rec.get("timestamp", ""), body))
    matches += 1
for entry in found:
    print(entry)
print("MATCHES=%d" % matches)
if child and not matches:
    sys.stderr.write("owner-reply-check: this is an epic child session (a launch instruction from the parent is in the log); "
                     "terminal input is not counted as the owner's words because an agent can type into it. "
                     "Get the owner's reply again as a PR comment.\n")
    sys.exit(2)
sys.exit(0 if matches else 1)
PY
