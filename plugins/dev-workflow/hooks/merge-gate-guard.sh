#!/usr/bin/env bash
# PreToolUse hook（matcher: Bash）: レビューゲートに合格していない PR の直接マージを、実行の前に止める（#2329）。
#
# 直接マージは gh pr merge・gh api での pulls/<番号>/merge への PUT・graphql の mergePullRequest と
# enablePullRequestAutoMerge。合格は、ラベルと、今の HEAD の合格の記録（PR のコメント）で読む。記録の条件は
# ここに書かず、同梱の自動マージ（templates/auto-merge/.github/workflows/auto-merge.yml の passed-head-binding）から
# jq のプログラムを読み出して掛ける。確認画面を出せる主の対話では ask、ほかでは deny。
#
# 失敗の扱い（references/hook-failure.md）: 直接マージだと見分ける前は、知らせて通す（マージは revert の PR で戻せる）。
# 見分けたあとは、gh・jq・auto-merge.yml の欠落や想定外の例外も「合格を確かめられない」として止め、systemMessage で知らせる。
# python3 が無いことは team-mode-warning.sh が知らせる。
# 切るときは、セッションの起動時の環境に DEV_WORKFLOW_MERGE_GUARD=off を入れる（コマンドの前置きでは効かない）。
set -uo pipefail

[ "${DEV_WORKFLOW_MERGE_GUARD:-on}" = "off" ] && exit 0
payload="$(cat)" || exit 0
# Bash のたびに動くので、対象の語が無ければ python3 を起動しない
[[ "$payload" == *gh* && "$payload" == *[Mm]erge* ]] || exit 0

# 部品の欠落は 1 セッションに 1 回だけ知らせる（控えを置けないときと、画面に出ないサブエージェントからは毎回）
tell() {
  local sid='' mark
  [[ "$payload" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9._-]+)\" ]] && sid="${BASH_REMATCH[1]}"
  if [ -n "$sid" ] && ! [[ "$payload" =~ \"agent_id\"[[:space:]]*:[[:space:]]*\"[^\"] ]]; then
    mark="${TMPDIR:-/tmp}/dev-workflow-merge-gate-guard-failed-${sid}"
    (set -C; : >"$mark") 2>/dev/null || { [ -e "$mark" ] && exit 0; }
  fi
  echo "[dev-workflow merge-gate-guard] 効いていない: 合格していない PR の直接マージを止める検査（$1）" >&2
  exit 1
}

command -v python3 >/dev/null 2>&1 || exit 0
dir="${BASH_SOURCE[0]%/*}"
[ -s "$dir/shell_words.py" ] || tell "shell_words.py が無い"

PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import json, os, re, subprocess, sys, time

BUDGET = 20  # 照会全体の秒数。hooks.json の timeout（30 秒）で hook ごと切られると、黙って通ってしまう
DEADLINE = time.monotonic() + BUDGET


def cause(error):
    return " ".join(("%s: %s" % (type(error).__name__, error)).split())


def notice(why):
    return "[dev-workflow merge-gate-guard] 効いていない: 合格していない PR の直接マージを止める検査（%s）" % why


sys.excepthook = lambda kind, error, tb: print(notice(cause(error)), file=sys.stderr)  # 終了コードは 1 になり、操作は通る
payload = json.load(sys.stdin)
if payload.get("tool_name", "Bash") != "Bash":
    sys.exit(0)
command, cwd = payload["tool_input"]["command"], payload.get("cwd") or os.getcwd()
sys.path.insert(0, sys.argv[1])
import shell_words as sh


# ── コマンドから、直接マージとその PR を読む ──
MERGE_LONG = {"author-email", "body", "body-file", "match-head-commit", "subject", "repo"}  # 値を取るオプション
MERGE_SHORT = {"A": "author-email", "b": "body", "F": "body-file", "t": "subject", "R": "repo"}
API_LONG = {"cache", "field", "header", "hostname", "input", "jq", "method", "preview", "raw-field", "template"}
API_SHORT = {"F": "field", "H": "header", "q": "jq", "X": "method", "p": "preview", "f": "raw-field", "t": "template"}
GRAPHQL = re.compile(r"\b(mergePullRequest|enablePullRequestAutoMerge)\b")
UNREAD = re.compile(r"[$`\s]")  # 置き換えたあとにこれが残る語は、値を読み取れていない
# GraphQL の文字列とコメント。その外の $( と ` から後ろ（シェルが埋める部分）は、読み分けずに残す
GRAPHQL_TEXT = re.compile(r'''(\$\(.*|`.*)|"""(?:\\"""|.)*?"""|"(?:\\.|[^"\\\n])*"|#[^\r\n]*''', re.S)
# 算術式の中で変えられる変数（N++・--N・N=・N+= など。比較は含まない）
CHANGED = re.compile(r"(?:\+\+|--)\s*(\w+)|(\w+)\s*(?:\+\+|--|(?:[-+*/%&^|]|<<|>>)?=(?!=))")
values = {}  # 同じコマンドの中で代入された変数。None は、値を 1 つに決められないもの


def parse(text):
    """sh.parse と同じ。プロセス置換（sh.parse は語に残さない）は、値を読み取れない 1 語 $(:) として残す。

    単純な代入（NAME=値）のほかで変えられる変数は、ループで前に戻ることもあるので、先に「決められない」と覚える。
    """
    spans, sums, close = [], [], sh._close

    def spy(source, i, end, code=True):
        after = close(source, i, end, code)
        if source[i - 2:i] in ("<(", ">("):
            spans.append((i - 2, after))
        elif source[i - 2:i] == "((":  # 算術式も、語に残らない
            sums.append(source[i:after - 1])
        return after

    sh._close = spy
    sh.parse(text)
    sh._close = close
    for start, after in reversed(spans):
        text = text[:start] + "$(:)" + text[after:]
    commands = sh.parse(text)
    for c in commands:
        sums += c.args if c.name == "let" else []
        named = [re.match(r"(\w+)\+=", w) for w in c.words]
        named += [re.search(r" -v ?(\w+)", " " + " ".join(c.args))] if c.name == "printf" else []
        values.update({m.group(1): None for m in named if m})
    values.update({m.group(1) or m.group(2): None for expr in sums for m in CHANGED.finditer(expr)})
    return commands


def subst(word):
    """word の中の変数を、同じコマンドの中で代入された値に置き換える。"""
    if not getattr(word, "dyn", False):
        return str(word)
    return re.sub(r"\$(?:\{(\w+)\}|(\w+))", lambda m: values.get(m.group(1) or m.group(2)) or m.group(0), str(word))


def resolved(word):
    """subst した Word。変数が残らなければ、値を読み取れた語にする。"""
    out = sh.Word(subst(word))
    out.raw, out.glob, out.dyn = word.raw, word.glob, word.dyn and bool(re.search(r"[$`]", out))
    return out


def note(c):
    """c が変数に入れる値を覚える。"""
    if c.name in ("for", "read", "unset", "mapfile", "readarray"):
        values.update({str(a): None for a in (c.args[:1] if c.name == "for" else c.args)})
    if c.name and c.name not in ("export", "declare", "local", "readonly", "typeset"):
        return
    for w in c.words:
        m = re.match(r"(\w+)=(.*)$", subst(w), re.S)
        if m:
            name, value = m.groups()
            known = not (w.dyn and re.search(r"[$`]", value)) and values.get(name, value) == value
            values[name] = value if known else None


def options(args, longs, shorts):
    """(位置引数, オプションの値)。"""
    found, opts, rest = [], {}, [subst(a) for a in args]
    while rest:
        t = rest.pop(0)
        if t == "--":
            return found + rest, opts
        if t.startswith("--") and not UNREAD.search(t.partition("=")[0]):
            key, eq, value = t[2:].partition("=")
            if key in longs and not eq:
                value = rest.pop(0) if rest else ""
            opts.setdefault(key, []).append(value if eq or key in longs else "true")
        elif t.startswith("-") and len(t) > 1 and t[1].isalpha():
            for i, ch in enumerate(t[1:], 2):
                if ch in shorts:
                    value = t[i:] or (rest.pop(0) if rest else "")
                    opts.setdefault(shorts[ch], []).append(value[1:] if t[i:i + 1] == "=" else value)
                    break
                opts.setdefault(ch, []).append("true")
        else:
            found.append(t)
    return found, opts


def on(opts, *names):
    return any(opts.get(n, ["false"])[-1].lower() not in ("false", "0", "f") for n in names)


def merge_of(args):
    """gh の引数が直接マージなら {repo, sel, why}。why は、PR を決められない理由。"""
    found, opts = options(args, MERGE_LONG, MERGE_SHORT)
    if found[:2] == ["pr", "merge"]:
        if on(opts, "help", "h", "disable-auto"):
            return None
        repo, sel = opts.get("repo", [None])[-1], found[2] if len(found) > 2 else None
        why = None
        if len(found) > 3 or any(x is not None and (not x or UNREAD.search(x)) for x in (repo, sel)):
            why = "番号やリポジトリを、コマンドの文字から読み取れない"
        return {"repo": repo, "sel": sel, "why": why}
    found, opts = options(args, API_LONG, API_SHORT)
    if found[:1] != ["api"] or len(found) < 2 or on(opts, "help"):
        return None
    if found[1].strip("/") == "graphql":
        queries = [f for f in opts.get("field", []) + opts.get("raw-field", []) if f.startswith("query=")]
        if any(GRAPHQL.search(GRAPHQL_TEXT.sub(lambda m: m.group(1) or " ", q)) for q in queries):
            return {"why": "graphql のマージは、PR の番号を文字で持たない"}
        return None
    path = re.sub(r"^https://api\.github\.com", "", found[1]).split("?")[0].strip("/")
    if not re.search(r"(^|/)pulls/.+/merge$", path, re.S):
        return None
    method = opts.get("method", ["GET"])[-1]
    if method.upper() != "PUT" and not UNREAD.search(method):
        return None
    m = re.match(r"repos/([^/]+/[^/]+)/pulls/(\d+)/merge$", path)
    if "hostname" in opts or not m or UNREAD.search(m.group(1) + method):
        return {"why": "番号やリポジトリを、コマンドの文字から読み取れない"}
    here = m.group(1) in ("{owner}/{repo}", ":owner/:repo")  # gh が、作業ディレクトリのリポジトリで埋める
    if not here and re.search(r"[{}:]", m.group(1)):
        return {"why": "リポジトリを、コマンドの文字から読み取れない"}
    return {"repo": None if here else m.group(1), "sel": m.group(2), "why": None}


def git_sub(args):
    rest = [str(a) for a in args]
    while rest and rest[0].startswith("-"):
        rest = rest[2 if rest[0] in ("-C", "-c", "--git-dir", "--work-tree", "--namespace") else 1:]
    return rest[0] if rest else ""


PREFIX = {"env", "timeout", "gtimeout", "sudo", "nice", "caffeinate", "nohup", "command", "time"}


def merges(found):
    pushed = switched = elsewhere = False
    for c, where in sh.with_cwd(parse(command), cwd):
        names, args, front = [os.path.basename(w) for w in c.words], c.args, len(c.words) - len(c.args)
        # xargs と、値を取るオプションのついた前置き（env -u FOO など。c.name がその値になる）では、語の並びから gh を探す
        searched = c.name == "xargs" or c.name not in ("gh", "git") and not PREFIX.isdisjoint(names[:front])
        if searched and "gh" in names:
            front = names.index("gh") + 1
            args = c.words[front:]
        is_gh = c.name == "gh" or searched and "gh" in names
        piped = is_gh and "xargs" in names[:front]
        before = c.words[:front] if is_gh else c.words  # gh の引数は環境を変えない
        sets_env = any(re.match(r"(-u|--unset=)?GH_(REPO|HOST)(=|$)", w) for w in before)
        if c.name in ("cd", "pushd"):  # with_cwd は、次のコマンドへ進むときにこの引数を読む
            c.args = [resolved(a) for a in c.args]
        if is_gh:
            merge = merge_of(args)
            if merge:
                if piped:
                    merge["why"] = "xargs が渡す引数は、コマンドの文字から読み取れない"
                elif elsewhere or sets_env:
                    merge["why"] = "GH_REPO か GH_HOST でリポジトリが変わる"
                elif not merge["why"] and not merge["repo"] and not re.match(r"https?://", merge["sel"] or ""):
                    if not where or not os.path.isdir(where):
                        merge["why"] = "どのディレクトリで打たれるかを読み取れない"
                    elif not merge["sel"] and switched:
                        merge["why"] = "同じコマンドの中でブランチが変わる"
                found.append(dict(merge, where=where, pushed=pushed))
            switched = switched or [str(a) for a in args[:2]] == ["pr", "checkout"]
        elif c.name == "git":
            pushed = pushed or git_sub(c.args) == "push"
            switched = switched or git_sub(c.args) in ("checkout", "switch")
        elif c.name in ("", "export", "unset", "declare"):
            elsewhere = elsewhere or sets_env
        note(c)


# ── GitHub に合格を照会する ──
class Unconfirmed(Exception):
    """合格を確かめられない。broken は、hook の中の故障が原因であること。"""

    def __init__(self, why, broken=False):
        super().__init__(why)
        self.broken = broken


def call(argv, what, where="/", data=None):
    """argv を残り時間のうちに動かす。(終了コード, 標準出力, 標準エラー)。"""
    try:
        child = subprocess.Popen(argv, cwd=where, stdin=subprocess.DEVNULL if data is None else subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                 env=dict(os.environ, GH_PROMPT_DISABLED="1", NO_COLOR="1"))
    except OSError as error:
        raise Unconfirmed("%s を起動できない（%s）" % (argv[0], cause(error)), broken=True)
    try:
        out, err = child.communicate(data, timeout=max(0.1, DEADLINE - time.monotonic()))
    except subprocess.TimeoutExpired:
        child.kill()
        raise Unconfirmed("%sが時間切れ" % what, broken=data is not None)
    return child.returncode, out.decode("utf-8", "replace"), " ".join(err.decode("utf-8", "replace").split())[:300]


def view(merge):
    """PR の今の HEAD・ラベル・コメント（gh が全ページ分を集める）。コメントは REST の応答と同じ形にする。"""
    argv = ["gh", "pr", "view"] + (["-R", merge["repo"]] if merge["repo"] else [])
    argv += ["--json", "number,url,headRefOid,labels,comments"] + (["--", merge["sel"]] if merge["sel"] else [])
    where = merge["where"] if merge["where"] and os.path.isdir(merge["where"]) else "/"
    code, out, err = call(argv, "GitHub への照会", where)
    if code:
        raise Unconfirmed("gh の失敗: %s" % (err or code))
    try:
        pr = json.loads(out)
        if not re.fullmatch(r"[0-9a-f]{40}", pr["headRefOid"]):
            raise ValueError("headRefOid が無い")
        labels = {x["name"] for x in pr["labels"]}
        comments = [{"author_association": x["authorAssociation"], "html_url": x["url"], "body": x["body"] or ""}
                    for x in pr["comments"]]
        return pr["url"], pr["headRefOid"], labels, comments
    except (ValueError, KeyError, TypeError) as error:
        raise Unconfirmed("gh の応答を読めない（%s）" % cause(error))


AUTO_MERGE = os.path.join(sys.argv[1], "../templates/auto-merge/.github/workflows/auto-merge.yml")


def records(head, comments):
    """自動マージの記録の判定が出した、通らない理由の行。通れば空。"""
    try:
        with open(AUTO_MERGE, encoding="utf-8") as f:
            block = re.search(r"# >>> passed-head-binding\n(.*?)# <<< passed-head-binding", f.read(), re.S)
    except (OSError, ValueError) as error:
        raise Unconfirmed("記録の判定（auto-merge.yml）を読めない（%s）" % cause(error), broken=True)
    programs = re.findall(r"""jq -r --arg head "\$HEAD_SHA" '([^']*)'""", block.group(1)) if block else []
    if len(programs) != 1:
        raise Unconfirmed("auto-merge.yml から記録の判定を取り出せない", broken=True)
    data = json.dumps([comments]).encode()  # gh api --paginate --slurp と同じ、ページの配列
    code, out, err = call(["jq", "-r", "--arg", "head", head, programs[0]], "記録の判定", data=data)
    if code or not out.strip():
        raise Unconfirmed("記録の判定に失敗: jq の終了コード %s %s" % (code, err), broken=True)
    return [] if out.strip() == "ok" else out.strip().split("\n")


def lacking(head, labels, comments):
    """(合格に足りないもの, 直し方)。"""
    found = [] if "agent-review:passed" in labels else ["ラベル agent-review:passed が無い"]
    bad = [x for x in ("agent-review:pending", "agent-review:failed", "needs-approval") if x in labels]
    found += ["ラベル %s が付いている" % "・".join(bad)] if bad else []
    verdict = records(head, comments)
    # stale は理由の文面だけに使う。通すかどうかは verdict で決まる
    stale = any(v.startswith("足りない記録") for v in verdict) and any(
        line.startswith("対象 HEAD:") and line != "対象 HEAD: " + head
        for c in comments if c["author_association"] in ("OWNER", "MEMBER", "COLLABORATOR")
        for line in c["body"].replace("\r", "").split("\n"))
    if stale:
        found.append("合格が今の HEAD（%s）のものでない" % head[:9])
    return found + verdict, "ゲート（pr-review-gate）を取り直す" if stale else "ゲート（pr-review-gate）に合格させる"


def stop(problems, broken=None):
    """problems は (理由, 直し方, 引き継ぐもの) の一覧。"""
    marks = (os.environ.get(n) or "" for n in ("DEV_WORKFLOW_UNATTENDED", "DEV_WORKFLOW_GIT_GUARD_NO_ASK"))
    alone = payload.get("agent_id") or os.environ.get("DEVELOP_ROLE") or any(m.strip() not in ("", "0") for m in marks)
    ask = not alone and payload.get("permission_mode") in ("default", "acceptEdits", "plan", "bypassPermissions")
    pick = lambda at: "／".join(dict.fromkeys(p[at] for p in problems if p[at]))
    reason = "[merge-gate-guard] レビューゲートの合格を確かめられない PR の直接マージなので止めた。%s。" % pick(0)
    if ask:
        reason += ("直し方: %s。" % pick(1) if pick(1) else "") + "オーナーが承認すれば、このまま実行される。"
    else:
        reason += "打ち直さず、親かオーナー（主）にマージを引き継ぐ。渡すもの: %s。" % pick(2)
    out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "ask" if ask else "deny",
                                  "permissionDecisionReason": reason}}
    if broken:
        out["systemMessage"] = notice(broken)
    print(json.dumps(out, ensure_ascii=False))
    sys.exit(0)


COMMAND = "元のコマンドと、止まった理由"


def link(merge):
    """照会せずに分かる PR の URL。分からなければ、元のコマンドを引き継ぐ。"""
    sel, repo = merge["sel"] or "", merge["repo"] or ""
    if re.match(r"https?://", sel):
        return sel
    return "https://github.com/%s/pull/%s" % (repo, sel) if sel.isdigit() and repo.count("/") == 1 else COMMAND


def judge(found):
    problems, broken = [], None
    for merge in found:
        if merge["why"]:
            problems.append(("どの PR か決められない（%s）" % merge["why"],
                             "PR の番号とリポジトリ（-R）を文字のまま書いて打ち直す", COMMAND))
            continue
        name, url = merge["sel"] or "今のブランチの PR", link(merge)
        try:
            url, head, labels, comments = view(merge)
            missing, fix = lacking(head, labels, comments)
        except Unconfirmed as error:
            problems.append(("%s の合格を確かめられない（%s）" % (name, error), "原因を直して打ち直す", url))
            broken = broken or (str(error) if error.broken else None)
        else:
            if missing:
                problems.append(("%s: %s" % (url, "\n".join(missing)), fix, url))
        if merge["pushed"]:
            problems.append(("%s: 同じコマンドの前の方に git push があり、確かめた HEAD とマージされる HEAD が違いうる" % url,
                             "push とマージを分けて打ち直す", url))
    if problems:
        stop(problems, broken)


found = []
try:
    merges(found)
    judge(found)
except Exception as error:
    if found:
        stop([("合格を確かめられない（%s）" % cause(error), "", COMMAND)], cause(error))
    raise
PY
[ -n "$PY_SRC" ] || tell "判定の本体を読めない"

# 止めるときの JSON は標準出力、知らせは標準エラーに、python がそのまま出す
printf '%s' "$payload" | python3 -I -B -c "$PY_SRC" "$dir"
[ $? -eq 0 ] || exit 1
