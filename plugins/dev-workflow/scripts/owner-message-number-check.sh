#!/usr/bin/env bash
# Stop hook: 主に判断・確認・操作を求める発言の区切りより上に issue・PR の番号（#数字）が残っているか、
# 番号を書いたのに issue・PR の URL が 1 本も無いとき、ターンを終える前に 1 回だけ差し戻す（issue #1215）。
# 2 行目がアクションの行の依頼に、聞く理由（「論点:」か「禁止事項:」の行）が無いときも差し戻す（issue #2333）。
#
# 仕様書: specs/dev-workflow-owner-message-check.md
#
# なぜ unclear-reply-rephrase.sh と別のスクリプトか:
#   あちらは主の発言の前（UserPromptSubmit）に文を差し込む hook で、こちらは Claude の発言のあと（Stop）に
#   停止を拒否する hook。起きる時点も入力の形も返し方も違うので混ぜない。
#
# 判定の要点:
#   - 本文は payload の last_assistant_message。逆引用符 3 つのブロック（閉じが無ければ最後まで）と空の行を除いて並べる。
#     `>` の引用の行は除かない（全行を主が読むので、引用の中の番号も主が探す手間になる）
#   - 1 行目（前後の空白と * を除く）が「主がすること: なし」なら対象外。1 行目が ？/? で終わるか、
#     1 行目の最初の文（引用と URL を 1 回の走査で隠し、。！!？? の最初まで）が ？/? で終わるか、
#     （URL の中で開いて閉じる引用の記号は URL の一部、外で開いた引用の閉じが URL の中に来たら URL はその手前で終わる、
#     URL の中で閉じない開きは引用にしない）
#     区切り（- が 3 つ以上だけの行）より上の最後の行が答え方の語を含むか（この 2 つは旧い書き分けの手がかりで、狭めない）、
#     並びの 2 番目の行が、* を除いて「アクション」で始まり、* を挟んで : か ： が続くとき（正本の新しい書き分けの、
#     1 行目が題名で 2 行目がアクションの行の依頼の手がかり）だけ対象
#   - 2 番目の行がアクションの行なのに、「論点:」か「禁止事項:」で始まる行（箇条書きの記号と * は除く。場所は問わない）が
#     無い（条件 3）と差し戻す。欄の中身が妥当かは見ない
#   - URL を取り除いてから #数字 を探す。区切りより上に番号がある（条件 1）か、番号があるのに
#     /issues/<数字> か /pull/<数字> を含む URL が無い（条件 2）と差し戻す
#   - 理由の文は事実と正本の場所だけを書き、正本の文言を写さない（正本を直すときの直す場所を 1 か所に保つ）
#
# 契約:
#   - 1 ターンに 1 回: stop_hook_active が真なら通す（差し戻しで続けたあとの停止）
#   - 全解除: DEV_WORKFLOW_OWNER_NUMBER_CHECK=off
#   - 全経路 fail-soft（判定できなければ無出力・exit 0・標準エラーなし）。セッションを止め続けない
set -uo pipefail

[ "${DEV_WORKFLOW_OWNER_NUMBER_CHECK:-on}" = "off" ] && exit 0

INPUT="$(cat 2>/dev/null || true)"
[ -n "$INPUT" ] || exit 0

# --- 速い道: 生の入力に #数字 も「アクション」も無ければ終わる（# と数字は JSON で逃がされない。
#     「アクション」は \u30a2 の形に逃がされることがあるので、その頭の 1 文字も見る） ---
# パイプで渡さない: GNU grep -q は一致で先に終わり、書き手が SIGPIPE で落ちると pipefail で失敗扱いになる
LC_ALL=C grep -qE '#[0-9]|アクション|\\u30[aA]2' 2>/dev/null <<<"$INPUT" || exit 0

command -v python3 >/dev/null 2>&1 || exit 0

# Python 本体はヒアドキュメントで変数に読み、-c の引数で渡す。payload は stdin のまま読ませる
# （長い入力を環境変数や引数に載せると ARG_MAX を超える）。/dev/fd/3 で読ませる形は Python 3.9 で
# 複数行の本体が実行されないので使わない（#869）。-I で PYTHON* の環境変数とカレントディレクトリを読まない。
PY_SRC=""
{ IFS= read -r -d '' PY_SRC <<'PY' || true
import json, re, sys

try:
    d = json.loads(sys.stdin.read())
except Exception:
    raise SystemExit(0)
if not isinstance(d, dict):
    raise SystemExit(0)
if d.get("stop_hook_active") is True or "agent_id" in d:
    raise SystemExit(0)
msg = d.get("last_assistant_message")
if not isinstance(msg, str) or not msg:
    raise SystemExit(0)

ANSWER_WORDS = ("と打って", "と打つ", "を押して", "と返して", "と答えて")
URL_RE = re.compile(r"https?://\S+")
ISSUE_URL_RE = re.compile(r"https?://\S*/(?:issues|pull)/[0-9]")
QUOTE_PAIRS = {"「": "」", "『": "』", "“": "”", "\"": "\""}
QUOTE_CLOSERS = set(QUOTE_PAIRS.values())
FIRST_END_RE = re.compile(r"[。！!？?]")
NUM_RE = re.compile(r"#[0-9]+")
SEP_RE = re.compile(r"-{3,}")
NO_ACTION_RE = re.compile(r"主がすること[:：]\s*なし")
ACTION_LINE_RE = re.compile(r"\**アクション\**[:：]")
ASK_REASON_RE = re.compile(r"[\s>*+-]*(?:論点|禁止事項)\**[:：]")

# 逆引用符のブロックを除き、空白だけでない行を並べる
lines = []
in_fence = False
for line in msg.splitlines():
    if line.lstrip().startswith("```"):
        in_fence = not in_fence
        continue
    if in_fence or not line.strip():
        continue
    lines.append(line)
if not lines:
    raise SystemExit(0)

first = lines[0].strip().strip("*").strip()
if NO_ACTION_RE.match(first):
    raise SystemExit(0)

sep = next((i for i, l in enumerate(lines) if SEP_RE.fullmatch(l.strip())), None)
above = lines if sep is None else lines[:sep]

def closes_outer(stack, ch):
    # ch が積んだ開きのどれかに対応する閉じか
    return ch in QUOTE_CLOSERS and any(QUOTE_PAIRS[o] == ch for o in stack)

def mask_quotes_and_urls(text):
    # 引用（「」『』“”""）と URL（http:// か https:// から空白の手前まで）を 1 回の走査で空白にする。
    # 引用: 開きと閉じを記号ごと隠す。入れ子は外側の閉じまで、閉じが無い引用（次の行で閉じるもの）は
    #   text の終わりまで隠す。対応する開きが無い閉じは引用として扱わない（そのまま残す）。
    # URL: 引用の外でも中でも入る。URL の中で開いて閉じる引用の記号は URL の一部とし、外で開いた引用の
    #   閉じが URL の中に来たら URL はその手前で終える。URL の中で閉じない開きは引用にしない。
    # 引用と URL を別々に消すと、どちらを先にしても反対側の重なり方で壊れるので、1 回で追う
    out = []
    stack = []
    i, n = 0, len(text)
    while i < n:
        if text.startswith(("http://", "https://"), i):
            local = []
            while i < n and not text[i].isspace():
                ch = text[i]
                if local and ch == QUOTE_PAIRS[local[-1]]:
                    local.pop()
                elif closes_outer(stack, ch):
                    break
                elif ch in QUOTE_PAIRS:
                    local.append(ch)
                out.append(" ")
                i += 1
            continue
        ch = text[i]
        if stack and ch == QUOTE_PAIRS[stack[-1]]:
            stack.pop()
            out.append(" ")
        elif stack and closes_outer(stack, ch):
            while QUOTE_PAIRS[stack.pop()] != ch:
                pass
            out.append(" ")
        elif ch in QUOTE_PAIRS:
            stack.append(ch)
            out.append(" ")
        else:
            out.append(" " if stack else ch)
        i += 1
    return "".join(out)

# 1 行目の最初の文が質問で終わる場合も質問として数える（従来の「1 行目の末尾が ？/?」は元の 1 行目で見て、狭めない）。
# 引用と URL を 1 回の走査で隠してから、最初の。！!？? までを最初の文として見る。
# 左から順に追うので、2 行目以降は 1 行目の隠し方を変えない
first_plain = mask_quotes_and_urls(first)
m_end = FIRST_END_RE.search(first_plain)
is_question = first.endswith(("？", "?")) or bool(m_end and m_end.group(0) in ("？", "?"))
has_answer_line = bool(above) and any(w in above[-1] for w in ANSWER_WORDS)
# 正本の新しい書き分け: 1 行目が題名、2 行目が「アクション:」で始まる行の依頼。行頭に限り、行の中ほどの語では拾わない
has_action_line = len(lines) > 1 and bool(ACTION_LINE_RE.match(lines[1].strip()))
if not (is_question or has_answer_line or has_action_line):
    raise SystemExit(0)

def numbers(line):
    return NUM_RE.findall(URL_RE.sub(" ", line))

hits = [(i + 1, numbers(l)) for i, l in enumerate(above)]
hits = [(n, nums) for n, nums in hits if nums]
any_number = bool(hits) or any(numbers(l) for l in lines)
no_url = any_number and not any(ISSUE_URL_RE.search(l) for l in lines)
no_reason = has_action_line and not any(ASK_REASON_RE.match(l) for l in lines)

if not hits and not no_url and not no_reason:
    raise SystemExit(0)

parts = ["[dev-workflow 主への発言の差し戻し] 主に判断・確認・操作を求める発言に、次の点がある。"]
if hits:
    parts.append("区切りより上に issue・PR の番号がある: " + " / ".join(
        "行 %d: %s" % (n, " ".join(nums)) for n, nums in hits) + "（逆引用符のブロックと空の行を除いて上から数えた順）。")
if no_url:
    parts.append("issue・PR の URL が 1 本も無い。")
if no_reason:
    parts.append("2 行目がアクションの行なのに、「論点:」の行も「禁止事項:」の行も無い。主に聞くことかを、下に書く節 3 の最初の表で照らし直す。")
parts.append(
    "~/.claude/output-styles/readable.md（Output Style readable）の節 3 の「ほかの決まり」の段落と、"
    "1 行目の書き分けの段落に従って、発言全体を書き直して出し直す。"
    "この差し戻しはこのターンで 1 回だけで、出し直した発言は確かめない。"
    "主に判断・確認・操作を求める発言でなければ、そのまま終えてよい。"
)
print(json.dumps({"decision": "block", "reason": "\n".join(parts)}, ensure_ascii=False))
PY
} 2>/dev/null
# 本体を読めなかった（ヒアドキュメントの一時ファイルを作れない等）ときは判定せずに通す（fail-soft）
[ -n "$PY_SRC" ] || exit 0

printf '%s' "$INPUT" | python3 -I -c "$PY_SRC" 2>/dev/null || true
exit 0
