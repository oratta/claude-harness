#!/usr/bin/env bash
# PreToolUse hook（matcher: Bash）: 作業中のワークツリーを消すコマンドを、実行の前に拒否する（#2345）。
#
# 壊してはいけない決まりと守備範囲は specs/worktree-remove-guard.md。止めるのは `git worktree remove` と
# `orca worktree rm` の対象に、作業中のしるし（動いているプロセス・24 時間以内の会話ログ・ロック・未コミットの変更）が
# あるときと、対象を読み取れないとき。一時領域の下は調べずに通す。
#
# 中で失敗したら、削除だけを止める（決まり: plugins/dev-workflow/references/hook-failure.md）。取り消せないのは
# ワークツリーの削除で、未コミットの変更と、コミットに残らない作業は、消えると戻せない。
# 切るときは、セッションの起動時の環境に WORKTREE_REMOVE_GUARD=off を入れる（コマンドの前置きでは効かない）。
set -uo pipefail

[ "${WORKTREE_REMOVE_GUARD:-on}" = "off" ] && exit 0

name="[worktree worktree-remove-guard] 効いていない: 作業中のワークツリーの削除を止める検査"
payload="$(cat)" || payload=""

# Bash のたびに動くので、削除の文字が無ければ python3 を起動しない。payload は JSON のままなので、改行は \n の 2 文字
deletion='worktree([[:space:]]|\\[nt\\])+(remove|rm)([^A-Za-z0-9_-]|$)'
if ! [[ "$payload" =~ $deletion ]]; then
  [[ "$payload" =~ \"command\"[[:space:]]*: ]] && exit 0
  # 削除かどうかも分からない。止めると関係のない Bash まで全部止まるので、知らせて通す（1 セッションに 1 回）
  if [[ "$payload" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9._-]+)\" ]]; then
    sid="${BASH_REMATCH[1]}"
    if ! [[ "$payload" =~ \"agent_id\"[[:space:]]*:[[:space:]]*\"[^\"] ]]; then
      mark="${TMPDIR:-/tmp}/worktree-remove-guard-failed-${sid}"
      (set -C; : >"$mark") 2>/dev/null || { [ -e "$mark" ] && exit 0; }
    fi
  fi
  echo "${name}（入力からコマンドを読めない）" >&2
  exit 1
fi

block() {
  echo "${name}（$1）" >&2
  echo "ワークツリーの削除は取り消せないので、このコマンドを止めた。書き換えて打ち直さず、原因を直すか、オーナーに \`! <コマンド>\` と打ってもらう。" >&2
  exit 2
}

command -v python3 >/dev/null 2>&1 || block "python3 が無い"
dir="${BASH_SOURCE[0]%/*}"
[ -s "$dir/shell_words.py" ] || block "shell_words.py が無い"

PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import hashlib, itertools, json, os, re, shutil, subprocess, sys, time

DEADLINE = time.time() + 20  # hooks.json の制限時間 30 秒より先に答えを出す
DAY = 24 * 3600
# 次の 2 つは skills/wt-clean/SKILL.md と同じ一覧（tests/worktree-remove-guard.bats が突き合わせる）
IGNORED_PROCS = "bash|zsh|sh|fish|tmux|ssh|vim|nvim|code|Cursor|login".split("|")
HARMLESS_DIRTY = "package-lock.json yarn.lock pnpm-lock.yaml Cargo.lock poetry.lock".split()
ENV = {k: v for k, v in os.environ.items() if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX")}
ENV["GIT_OPTIONAL_LOCKS"] = "0"


def deny(reason):
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                             "permissionDecisionReason": "[worktree-remove-guard] " + reason}}, ensure_ascii=False))
    sys.exit(0)


class Uninspectable(Exception):
    pass


def run(*argv, cwd=None):
    """(終了コード, 標準出力のバイト列)。時間切れと、コマンドが無いときは Uninspectable。"""
    try:
        child = subprocess.Popen(argv, cwd=cwd, env=ENV, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError as error:
        raise Uninspectable("%s を実行できない: %s" % (argv[0], error))
    try:
        out = child.communicate(timeout=max(0.1, min(10, DEADLINE - time.time())))[0]
    except subprocess.TimeoutExpired:
        child.terminate()
        raise Uninspectable("%s が時間切れ" % argv[0])
    return child.returncode, out


# ---- コマンドの読み取り ----

VAR = re.compile(r"\$(\w+)|\$\{(\w+)\}|\$\(\s*mktemp\b([^()$`]*)\)")


def word(value, dyn=False, glob=False, raw=None):
    w = sh.Word(value)
    w.raw, w.dyn, w.glob = value if raw is None else raw, dyn, glob
    return w


def lookup(m, names, here):
    """展開 1 つの値の候補。読めなければ None。"""
    if m.group(3) is not None:  # 作る場所を書いていない mktemp は一時領域に作る
        made = [a.strip("\"'") for a in m.group(3).split() if a.startswith(("/", '"/', "'/"))]
        return [word(made[0] if made else os.path.join(os.environ.get("TMPDIR") or "/tmp", "mktemp"))]
    key = m.group(1) or m.group(2)
    if key in names:
        return names[key]
    if key == "PWD":
        return [word(here)] if here else None
    return [word(os.environ[key])] if key in os.environ else None


def expand(w, names, here):
    """語の値の候補。読めないところがあれば、その手前までを値にして dyn を立てる。"""
    # shell_words は波括弧の展開（{a,b}・{1..2}）を見分けない。読めない対象として、glob と同じに扱う
    w = word(w, w.dyn, w.glob or bool(re.search(r"\{[^{}'\"]*(,|\.\.)[^{}'\"]*\}", w.raw)), w.raw)
    if not w.dyn:
        return [w]
    done, at, parts = False, 0, []
    for m in VAR.finditer(w):
        text = w[at:m.start()]
        values = None if "$" in text or "`" in text else lookup(m, names, here)
        if values is None:
            break
        parts += [[word(text)], values]
        at = m.end()
    rest = re.match(r"[^$`]*", w[at:]).group()
    parts.append([word(rest, dyn=at + len(rest) < len(w))])
    out = []
    for combo in itertools.islice(itertools.product(*parts), 200):
        value, dyn, glob = "", False, w.glob
        for part in combo:
            value, dyn, glob = value + part, part.dyn, glob or part.glob
            if dyn:
                break
        out.append(word(value, dyn, glob, w.raw))
    return out


def assign(w, names, here):
    """if や && の片方だけの代入かもしれないので、前の値も候補に残す。"""
    key, _, value = w.partition("=")
    old = names.get(key, [])
    new = expand(word(value, w.dyn, w.glob, w.raw), names, here)
    names[key] = [v for v in ([word("", dyn=True)] if old is None else old) if v not in new] + new


def track(c, names, here):
    """代入・for・read を読み、変数の値の候補を names に入れる。"""
    for w in c.words:
        added = re.match(r"(\w+)(\[.*?\])?\+=", w.raw)
        if added:
            names[added.group(1)] = None
    if not c.name and not c.args:
        for w in c.words:
            if re.match(r"\w+=", w.raw):
                assign(w, names, here)
    elif c.name in ("export", "local", "declare", "typeset", "readonly"):
        for w in c.args:
            if re.match(r"\w+=", w.raw):
                assign(w, names, here)
    elif c.name == "for" and len(c.args) > 1 and c.args[1] == "in":
        values = []
        for w in c.args[2:]:
            for v in expand(w, names, here):
                values.append(v)
                if w.raw.startswith("$"):  # 引用符の無い変数は、bash では空白で分かれる
                    values += [word(piece) for piece in v.split()[:200] if piece != v]
        names[str(c.args[0])] = values
    elif c.name in ("read", "mapfile", "readarray"):
        for w in c.args:
            names[str(w)] = None


class Removal:
    """target は対象の語（読めないときは None）、base は相対パスの起点（読めなければ None）。"""

    def __init__(self, tool, target, base, git=(), force=False):
        self.tool, self.target, self.base, self.git, self.force = tool, target, base, git, force


def join(base, path):
    path = os.path.expanduser(path)
    return path if os.path.isabs(path) else base and os.path.join(base, path)


def read_git(args, here):
    """git の引数から、消す対象の語を取り出す。"""
    base, i, before = here, 0, []
    while i < len(args) and args[i].startswith("-"):
        width = 2 if args[i] in ("-C", "-c", "--git-dir", "--work-tree", "--namespace") else 1
        if args[i] == "-C" and i + 1 < len(args):
            to = args[i + 1]
            base = None if to.dyn or to.glob else join(base, to)
        elif args[i].startswith("--git-dir"):
            before += args[i:i + width]
        i += width
    if list(args[i:i + 2]) != ["worktree", "remove"]:
        return
    targets = [a for a in args[i + 2:] if not a.startswith("-") or a.dyn]
    for target in targets:
        yield Removal("git", target, base, [str(b) for b in before])


def read_orca(args, here):
    at = next((i for i in range(len(args) - 1) if args[i] == "worktree" and args[i + 1] == "rm"), None)
    if at is None or any(not a.startswith("-") for a in args[:at]) or "--help" in args:
        return
    options, i = {}, at + 2
    while i < len(args):
        key, eq, value = args[i].partition("=")
        if eq:
            options[key] = word(value, args[i].dyn, args[i].glob)
        elif key in ("--worktree", "--environment", "--pairing-code") and i + 1 < len(args):
            i += 1
            options[key] = args[i]
        else:
            options[key] = True
        i += 1
    if "--pairing-code" in options or options.get("--environment", "local") != "local":
        return  # 別の端末の Orca。ここからは調べられない
    selector = options.get("--worktree")
    if isinstance(selector, str):
        yield Removal("orca", selector, here, force="--force" in options)


def substitutions(raw):
    """語の元の書き方から、$( ) と ` ` の中身を順に返す。単一引用符の中は読まない。"""
    i, quoted = 0, False
    while i < len(raw):
        c, end = raw[i], i + 1
        if c == "\\":
            end = i + 2
        elif c == '"':
            quoted = not quoted
        elif c == "'" and not quoted:
            end = raw.index("'", i + 1) + 1
        elif c in "$`":
            end = sh._dollar(raw, i)
            if c == "`":
                yield re.sub(r"\\([\\$`])", r"\1", raw[i + 1:end - 1])
            elif raw.startswith("$(", i) and not sh._arith(raw, i + 1):
                yield raw[i + 2:end - 1]
        i = end


def handed(name, args):
    """xargs・find・parallel が起こす git と orca の (名前, 対象が入る印, 引数) を順に返す。表示するだけのものは除く。"""
    runs, slot, echo = [], "{}", ("echo", "printf")
    if name == "find":  # -exec から ; か + までが 1 つのコマンド。外の語（-name echo など）は検索の条件
        inside = False
        for a in args:
            if inside and a not in (";", "+"):
                runs[-1].append(a)
            elif inside:
                inside = False
            elif a in ("-exec", "-execdir", "-ok", "-okdir"):
                inside = True
                runs.append([])
        runs = [r for r in runs if r and os.path.basename(r[0]) not in echo]
    else:
        runs = [args]
    for run_args in runs:
        at = next((i for i, a in enumerate(run_args) if os.path.basename(a) in ("git", "orca")), None)
        if at is None or name != "find" and any(a in echo for a in run_args[:at]):
            continue
        for i, a in enumerate(run_args[:at]):
            if name != "find" and a.startswith("-I"):
                slot = a[2:] or str(run_args[i + 1])
        yield os.path.basename(run_args[at]), slot, run_args[at + 1:]


def removals(command, cwd, names=None):
    """(Removal, 前置きの確認番号) を順に返す。"""
    names = dict(names or {})
    for c, here in sh.with_cwd(sh.parse(command), cwd):
        for w in c.words:
            for inner in substitutions(w.raw) if w.dyn else ():
                yield from removals(inner, here, names)
        track(c, names, here)
        wide = [expand(a, names, here) for a in c.args]
        # with_cwd は、この後で cd の行き先を c.args から読む
        c.args = [v[0] if len(v) == 1 else word(os.path.commonprefix(v), dyn=True) for v in wide]
        name, jobs = c.name, []
        if name in ("xargs", "find", "parallel"):  # 後ろに書かれたコマンドに、読めない対象が渡る
            jobs = handed(name, c.args)
        confirm = next((str(w)[len("WORKTREE_REMOVE_CONFIRM="):] for w in c.words if w.raw.startswith("WORKTREE_REMOVE_CONFIRM=")), None)
        for tool, slot, rest in jobs:
            reader = read_git if tool == "git" else read_orca
            args = [word(a.split(slot)[0], dyn=True) if slot in a else a for a in rest]
            found = [r for r in reader(args, here) if r.target.dyn]
            probe = args + [word("", dyn=True)] if tool == "git" else args + [word("--worktree"), word("", dyn=True)]
            for r in found or reader(probe, here):
                yield r, confirm
        if name not in ("git", "orca"):
            continue
        reader = read_git if name == "git" else read_orca
        seen = set()
        for args in itertools.islice(itertools.product(*wide), 200):
            for r in reader(list(args), here):
                key = (str(r.target), r.target.dyn, r.base)
                if key not in seen:
                    seen.add(key)
                    yield r, confirm


def unreadable(what):
    deny("どのワークツリーを消すのか読み取れない: %s。作業中のものを消さないよう、消す前に対象を調べるため、"
         "1 回の Bash で 1 つだけ、絶対パスを文字で書いて打ち直す（`WT=/絶対パス` を同じコマンドの先頭に置くのでもよい）。"
         "ループ・xargs・ワイルドカード・波括弧・コマンドの出力から対象を渡さない。" % (what or "対象の書き方"))


def resolve(r):
    """消す対象の、リンクを解決する前の絶対パス。調べなくてよければ None。"""
    target, label = r.target, r.target.raw or str(r.target)
    if r.tool == "orca" and not target.startswith("path:"):
        if target.dyn:
            unreadable(label)
        try:
            code, out = run("orca", "worktree", "show", "--worktree", str(target), "--json", cwd=r.base)
            target = word(json.loads(out)["result"]["worktree"]["path"])
        except (Uninspectable, ValueError, KeyError, TypeError):
            unreadable("%s（orca worktree show で引けない。`--worktree path:/絶対パス` で書く）" % label)
    elif r.tool == "orca":
        target = word(target[len("path:"):], target.dyn, target.glob, target.raw)
    if target.dyn or target.glob:
        known = join(r.base, re.split(r"[*?\[{]", target)[0]) if target else None
        # 先頭だけで一時領域の下と分かれば、残りは読めなくてよい
        if known and sh.is_temp(known if known.endswith("/") else os.path.dirname(known)):
            return None
        unreadable(label)
    if not target:
        return None
    path = join(r.base, target)
    if r.tool == "git" and not os.path.isabs(os.path.expanduser(target)):
        if not r.base:
            unreadable("%s（どの場所からの相対パスか読めない）" % label)
        # git は、末尾が 1 つだけ一致するワークツリーを先に選ぶ
        code, out = run("git", *r.git, "worktree", "list", "--porcelain", cwd=r.base if os.path.isdir(r.base) else None)
        known = [line[9:] for line in os.fsdecode(out).split("\n") if line.startswith("worktree ")]
        hits = [k for k in known if k.endswith("/" + target.strip("/"))]
        path = hits[0] if len(hits) == 1 else path
    if not path:
        unreadable(label)
    path = os.path.normpath(path)
    if sh.is_temp(path) or not os.path.isdir(path):
        return None
    dotgit = os.path.join(path, ".git")
    # メインのワークツリーとただのフォルダは、消すコマンドのほうが断る。orca の --force は git の情報が欠けたフォルダも消す
    if os.path.isfile(dotgit) or (r.force and not os.path.exists(dotgit)):
        return path
    return None


# ---- 作業中のしるし ----

def clock(t):
    return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(t))


def logs(path, own):
    """24 時間以内に更新された会話ログの (パス, 更新時刻)。置き場の名前の候補は wt-clean と同じ。"""
    home = os.path.expanduser("~/.claude")
    for parent in (home, home + "/projects"):
        if os.path.lexists(parent) and not os.access(parent, os.X_OK):
            raise Uninspectable("%s を読めない" % parent)
    found = {}
    for base in (os.path.realpath(path), path):
        for old in ("[/ ]", "[/ .]", "[/ ._]"):
            place = os.path.join(home, "projects", re.sub(old, "-", base))
            if not os.path.isdir(place):
                continue
            try:
                for entry in os.scandir(place):
                    if entry.name.endswith(".jsonl") and time.time() - entry.stat().st_mtime < DAY:
                        found[os.path.realpath(entry.path)] = entry.stat().st_mtime_ns
            except FileNotFoundError:
                raise Uninspectable("%s が、調べている間に変わった" % place)
            except OSError:
                raise Uninspectable("%s を読めない" % place)
    return sorted((p, t) for p, t in found.items() if p != own)


def recently_touched(root):
    """作業の跡（24 時間以内に更新されたファイル）があるか。調べきれなければ、あることにする。"""
    skip = {".git", "node_modules", ".next", "dist", "build", ".venv", "target"}
    failed = []
    for place, dirs, files in os.walk(root, onerror=failed.append):
        dirs[:] = [d for d in dirs if d not in skip]
        for f in [place] + [os.path.join(place, f) for f in files if f not in skip]:
            try:
                if time.time() - os.lstat(f).st_mtime < DAY:
                    return True
            except OSError:
                return True
        if time.time() > DEADLINE:
            return True
    return bool(failed)


class Processes:
    """端末の全部のプロセスと、この hook を起こしたセッションの補助プロセスの見分け。"""

    def __init__(self):
        self.row, self.args, self.shown = {}, {}, {}
        code, out = run("ps", "-axo", "pid=,ppid=,pgid=,etime=,comm=")
        for line in out.decode("utf-8", "replace").splitlines():
            f = line.split(None, 4)
            if len(f) == 5:
                name = f[4].strip()
                name = (name[1:] if name.startswith("-") else name).rsplit("/", 1)[-1]
                self.row[int(f[0])] = (int(f[1]), int(f[2]), self.seconds(f[3]), name)
                # 名前に引数を入れるプロセスがある。秘密の値を拒否の文に出さないよう、最初の語だけを見せる
                self.shown[int(f[0])] = f[4].split()[0].lstrip("-").rsplit("/", 1)[-1]
        code, out = run("ps", "-axwwo", "pid=,args=")
        for line in out.decode("utf-8", "replace").splitlines():
            f = line.split(None, 1)
            if len(f) == 2 and f[0].isdigit():
                self.args[int(f[0])] = f[1]
        me = os.getpid()
        if me not in self.row or not self.args:
            raise Uninspectable("ps がプロセスの一覧を返さない")
        self.me, self.above = me, self.chain(me)
        # hook は自分のグループの先頭として、セッションの本体（claude）の直下に起こされる
        self.leader = self.row[me][1]
        parent = self.row[self.leader][0] if self.leader in self.above and self.leader in self.row else None
        self.body = parent if parent in self.row and self.row[parent][3] == "claude" else None

    @staticmethod
    def seconds(etime):  # [[日-]時:]分:秒
        days, _, rest = etime.rpartition("-")
        total = 0
        for part in rest.split(":"):
            total = total * 60 + int(part)
        return total + int(days or 0) * DAY

    def chain(self, pid):
        """pid 自身から最上位（PPID が 0 か 1）まで。"""
        out = []
        while pid in self.row and pid not in out:
            out.append(pid)
            pid = self.row[pid][0]
        return [p for p in out if p > 1]

    def helper(self, pid):
        """この hook と、起こしたセッションの補助プロセスか。条件は specs/worktree-remove-guard.md。"""
        chain = self.chain(pid)
        if pid in self.above or self.me in chain:
            return True
        if self.body is None or self.body not in chain:
            return False
        if self.leader in chain:
            return True
        top = chain[chain.index(self.body) - 1]
        group, args = self.row[top][1], self.args.get(top, "")
        if group == self.row[self.body][1]:  # MCP サーバー・caffeinate
            return True
        if self.row[pid][3] == "git" and "fsmonitor--daemon" in self.args.get(pid, ""):  # Claude Code の見張り
            return True
        return (group == top and "/shell-snapshots/" not in args  # 並んで動くほかの hook
                and self.row[top][2] <= self.row[self.leader][2] + 2)


def holders(real):
    """real の下に cwd か開いたファイルを持つプロセスの番号。"""
    if not shutil.which("lsof"):
        code, out = run("pgrep", "-f", re.escape(real))
        if code not in (0, 1):
            raise Uninspectable("pgrep が失敗した")
        return {int(p) for p in out.split()}
    code, out = run("lsof", "-nPw", "-F", "pn")  # 読めないものが 1 つでもあると終了コード 1 になるので、中身で見る
    pids, pid, want = set(), None, os.fsencode(real)
    for line in out.split(b"\n"):
        if line.startswith(b"p") and line[1:].isdigit():
            pid = int(line[1:])
        elif line.startswith(b"n/"):
            # ASCII でない文字は、ロケールによって \xe3 の形で出る
            path = re.sub(rb"\\x([0-9a-f]{2})", lambda m: bytes([int(m.group(1), 16)]), line[1:])
            if path == want or path.startswith(want + b"/"):
                pids.add(pid)
    if pid is None:
        raise Uninspectable("lsof が何も返さない")
    return pids


def running(path, own):
    """対象で動いているプロセスの (番号, 名前)。"""
    real = os.path.realpath(path)
    pids, table, out, stale = holders(real), Processes(), [], None
    for pid in sorted(pids):
        if pid not in table.row or table.helper(pid) or table.row[pid][3] in IGNORED_PROCS:
            continue  # 一覧に無いものは、調べている間に終わった
        if table.chain(pid)[-1:] and table.chain(pid)[-1] in pids:  # 親が消えた居残り。作業の跡も無いときだけ外す
            if stale is None:
                try:
                    stale = not logs(path, None) and not recently_touched(real)
                except Uninspectable:
                    stale = False
            if stale:
                continue
        out.append((pid, table.shown[pid]))
    return out


def lock(path):
    code, out = run("git", "rev-parse", "--absolute-git-dir", cwd=path)
    if code:
        raise Uninspectable("git の管理フォルダを引けない")
    place = os.path.join(os.fsdecode(out).rstrip("\n"), "locked")
    if not os.path.lexists(place):
        return None
    with open(place, encoding="utf-8", errors="replace") as f:
        return f.read().strip() or "理由なし", os.stat(place).st_mtime_ns


def changes(path):
    """未コミットの変更の (状態, パス)。lockfile だけの変更は、wt-clean と同じく数えない。"""
    code, out = run("git", "-c", "core.fsmonitor=false", "status", "--porcelain", "-z", "--untracked-files=normal", cwd=path)
    if code:
        raise Uninspectable("git status が失敗した")
    fields, found = iter(os.fsdecode(out).split("\0")), []
    for f in fields:
        if not f:
            continue
        if "R" in f[:2] or "C" in f[:2]:
            next(fields, None)  # 元の名前
        found.append((f[:2], f[3:]))
    return [c for c in found if os.path.basename(c[1]) not in HARMLESS_DIRTY]


def stamps(path, found):
    """変更された各ファイルの更新時刻。未追跡のフォルダは、中のファイルまで見る。"""
    out = []
    for _, name in found:
        full = os.path.join(path, name)
        inside = [os.path.join(p, f) for p, _, files in os.walk(full) for f in files] if name.endswith("/") else []
        for f in [full] + sorted(inside):
            try:
                out.append((f, os.lstat(f).st_mtime_ns))
            except OSError:
                out.append((f, 0))
            if time.time() > DEADLINE:
                raise Uninspectable("変更の更新時刻を調べる途中で時間切れ")
    return out


def signs(path, own):
    """(見つかったしるしの説明, 確認番号の元) の一覧。調べられないものも、しるしに数える。"""
    out = []

    def look(what, check):
        try:
            check()
        except (Uninspectable, OSError) as error:
            out.append(("%sを検査できない（%s）" % (what, error), [what, "検査できない"]))

    def procs():
        found = running(path, own)
        if found:
            out.append(("動いているプロセス: " + "、".join("%d(%s)" % p for p in found[:8]) + ("、ほか %d 件" % (len(found) - 8) if len(found) > 8 else ""), found))

    def recent_logs():
        found = logs(path, own)
        if found:
            newest = max(found, key=lambda x: x[1])
            out.append(("24 時間以内の会話ログ %d 件: 最新は %s（%s）" % (len(found), clock(newest[1] / 1e9), newest[0]), found))

    def locked():
        found = lock(path)
        if found:
            out.append(("ロック: %s（%s）" % (found[0], clock(found[1] / 1e9)), found))

    def dirty():
        found = changes(path)
        if found:
            out.append(("未コミットの変更 %d 件: %s" % (len(found), "、".join(n for _, n in found[:5])), [found, stamps(path, found)]))

    look("プロセス", procs)
    look("会話ログ", recent_logs)
    look("ロックの状態", locked)
    look("未コミットの変更", dirty)
    return out


def main():
    payload = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    if payload.get("tool_name", "Bash") != "Bash":
        return
    command, cwd = payload["tool_input"]["command"], payload.get("cwd") or os.getcwd()
    own = os.path.realpath(payload["transcript_path"]) if payload.get("transcript_path") else None
    targets = {}
    for r, confirm in removals(command, cwd):
        path = resolve(r)
        if path:
            entry = targets.setdefault(os.path.realpath(path), (path, r.tool, []))
            entry[2].append(confirm)
    for real, (path, tool, confirms) in targets.items():
        found = signs(path, own)
        if not found:
            continue
        number = hashlib.sha256(json.dumps([real, [s[1] for s in found]]).encode()).hexdigest()[:10]
        if len(targets) == 1 and all(c == number for c in confirms):
            continue
        what = "作業中かもしれないワークツリーは消さない: %s\n- %s\n" % (path, "\n- ".join(s[0] for s in found))
        if number in confirms and len(targets) == 1:
            what += "この対象の削除が同じコマンドに 2 つ以上あり、今の確認番号の付いていないものがある。削除は 1 つだけ書く。\n"
        elif any(confirms) and len(targets) == 1:
            what += "付いていた確認番号は、この対象の今の状態のものではない（拒否のあとに状態が変わったか、別の番号）。上を見直す。\n"
        what += "使っている人がいるかもしれないので、まず残す。変更はコミットし、プロセスは持ち主が終える。\n"
        rule = ("作業が終わったと確かめた（記録先が閉じ、PR がマージ済みなど）か、オーナーがこの対象を消すと答えたときだけ。"
                "未コミットの変更を捨ててよいのは、オーナーが答えたときだけ。")
        if len(targets) > 1:
            deny(what + "1 つのコマンドで複数を消そうとしている。しるしの無いものと分け、1 回に 1 つずつ打つ。それでも消してよいのは、" + rule)
        form = "git worktree remove …" if tool == "git" else "orca worktree rm …"
        deny(what + "それでも消してよいのは、" + rule + "そのときは削除のコマンドの直前に番号を付けて打ち直す: "
             "`WORKTREE_REMOVE_CONFIRM=%s %s`（番号は、この対象の今の状態にだけ効く）" % (number, form))


try:
    sys.path.insert(0, sys.argv[1])
    import shell_words as sh
    main()
except Exception as error:
    print(" ".join(("%s: %s" % (type(error).__name__, error)).split()), file=sys.stderr)
    sys.exit(1)
PY
[ -n "$PY_SRC" ] || block "判定の本体を読めない"

# 拒否の JSON は fd 3 で標準出力へ通し、標準エラーだけを受け取る
{ err="$(printf '%s' "$payload" | python3 -I -B -c "$PY_SRC" "$dir" 2>&1 >&3)"; } 3>&1 || block "${err##*$'\n'}"
exit 0
