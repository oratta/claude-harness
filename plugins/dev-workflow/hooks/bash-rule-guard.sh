#!/usr/bin/env bash
# PreToolUse hook（matcher: Bash）: 別プロジェクトのプロセスを止める kill を、実行の前に拒否する（#2328）。
#
# 決まりの正本は rules/dev-server.md、壊してはいけない決まりは specs/dev-workflow-other-project-process.md。
# 止める相手の PID を、kill の引数・lsof -ti:<port>・pkill / killall の条件・kill-port のポートから求め、次の全部に
# 当たるプロセスが 1 つでもあれば拒否する: 作業ディレクトリが、このセッションのリポジトリ（hook に渡る cwd と
# CLAUDE_PROJECT_DIR。コマンドの中の cd では変わらない）と別の git リポジトリにある・一時領域と Homebrew の置き場でない・
# 環境変数（読めなければ、同じリポジトリで動く親のもの）を読めて、このセッションの ID が無い。決められないものは通す。
#
# 失敗したら知らせて通す（references/hook-failure.md）。python3 が無いことは team-mode-warning.sh が知らせる。
# 切るときは、セッションの起動時の環境に DEV_WORKFLOW_PROCESS_GUARD=off を入れる（コマンドの前置きでは効かない）。
set -uo pipefail

[ "${DEV_WORKFLOW_PROCESS_GUARD:-on}" = "off" ] && exit 0
payload="$(cat)" || exit 0
# Bash のたびに動くので、対象の語が無ければ python3 を起動しない
[[ "$payload" =~ (^|[^s])kill ]] || exit 0

# 部品の欠落は 1 セッションに 1 回だけ知らせる（控えを置けないときと、画面に出ないサブエージェントからは毎回）
tell() {
  local sid='' mark
  [[ "$payload" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9._-]+)\" ]] && sid="${BASH_REMATCH[1]}"
  if [ -n "$sid" ] && ! [[ "$payload" =~ \"agent_id\"[[:space:]]*:[[:space:]]*\"[^\"] ]]; then
    mark="${TMPDIR:-/tmp}/dev-workflow-bash-rule-guard-failed-${sid}"
    (set -C; : >"$mark") 2>/dev/null || { [ -e "$mark" ] && exit 0; }
  fi
  echo "[dev-workflow bash-rule-guard] 効いていない: 別プロジェクトのプロセスの停止を止める検査（$1）" >&2
  exit 1
}

command -v python3 >/dev/null 2>&1 || exit 0
dir="${BASH_SOURCE[0]%/*}"
[ -s "$dir/shell_words.py" ] || tell "shell_words.py が無い"

PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import json, os, re, subprocess, sys


def tell(error):
    cause = " ".join(("%s: %s" % (type(error).__name__, error)).split())
    print("[dev-workflow bash-rule-guard] 効いていない: 別プロジェクトのプロセスの停止を止める検査（%s）" % cause, file=sys.stderr)


sys.excepthook = lambda kind, error, tb: tell(error)  # 終了コードは 1 になり、操作は通る
payload = json.load(sys.stdin)
if payload.get("tool_name", "Bash") != "Bash":
    sys.exit(0)
command, cwd = payload["tool_input"]["command"], payload.get("cwd") or os.getcwd()
sys.path.insert(0, sys.argv[1])
import shell_words as sh


def deny(reason):
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                             "permissionDecisionReason": "[bash-rule-guard] " + reason}}, ensure_ascii=False))
    sys.exit(0)


def out(*argv):
    """コマンドの標準出力。終了コードは見ない（相手が無いときも 0 以外になるため）。"""
    try:
        child = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
        return child.communicate(timeout=8)[0].decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        child.terminate()  # SIGKILL では git が index.lock を残し、あとの git が失敗する
        child.wait(5)
        raise
    except FileNotFoundError:
        print("%s が無い" % argv[0], file=sys.stderr)
        sys.exit(3)  # 欠落は、呼んだ側のシェルが 1 セッションに 1 回だけ知らせる


BREW = ("/opt/homebrew", "/usr/local")
SIGNAL = re.compile(r"-(\d+|SIG[A-Z0-9]+|[A-Z]{2,}\d*)$")


def repo(path):
    """path のあるリポジトリの .git（worktree では元のリポジトリのもの）。リポジトリの外なら None。"""
    top = out("git", "-C", path, "rev-parse", "--git-common-dir").strip()
    return os.path.realpath(os.path.join(path, top)) if top else None


def users(ports, clients=False):
    """ポートで待ち受ける PID。clients なら、つないでいる側も含む（LISTEN で絞らない lsof -ti と同じ）。"""
    only = [] if clients else ["-sTCP:LISTEN"]
    return out("lsof", "-nP", "-t", "-iTCP:" + ",".join(ports), *only).split() if ports else []


def cwd_of(pid):
    lines = out("lsof", "-a", "-d", "cwd", "-Fn", "-p", pid).splitlines()
    return next((x[1:] for x in lines if x[:1] == "n"), "")


def environ(pid, top):
    """pid の環境変数。next-server や npm のように表示名を変えて読めないときは、同じリポジトリで動く親のもの。"""
    for _ in range(5):
        env = out("ps", "eww", "-o", "command=", "-p", pid)
        if " PATH=" in env:
            return env
        pid = out("ps", "-o", "ppid=", "-p", pid).strip()
        where = cwd_of(pid) if pid.isdigit() and int(pid) > 1 else ""
        if not where or repo(where) != top:
            break
    return ""


def lsof_ports(text):
    found = []
    if re.search(r"\blsof\b", text):
        for m in re.finditer(r"-[a-zA-Z]*i\s*[\"']?[^\s\"':]*:(\d+(?:[,-]\d+)*(?:\s+\d+\b)*)", text):
            found.append(",".join(m.group(1).split()))
    return found


def expand(raw):
    """このコマンドの中で代入された変数を、代入の右辺に置き換える。"""
    for _ in range(3):
        raw = re.sub(r"\$(?:\{(\w+)\}|(\w+))", lambda m: values.get(m.group(1) or m.group(2), m.group(0)), raw)
    return raw


def pids_of(command, upstream):
    """command が止める PID の一覧。読み取れない相手は含めない。"""
    name, args = command.name, command.args
    if name in ("npx", "bunx", "npm", "pnpm", "yarn", "bun"):
        rest = [a for a in args if not a.startswith("-") and a not in ("dlx", "exec", "x")]
        name, args = (rest[0].split("@")[0], rest[1:]) if rest else ("", [])
    if name == "kill-port":
        return users([a for a in args if a.isdigit()])
    piped = name == "xargs" and any(os.path.basename(a) == "kill" for a in args)
    if piped:
        args = args[[os.path.basename(a) for a in args].index("kill") + 1:]
    if name in ("pkill", "killall"):
        signals = [a for a in args if SIGNAL.match(a)]
        rest = [a for a in args if not SIGNAL.match(a)]
        if "-0" in signals or not rest or any(a.dyn for a in rest):
            return []
        return out("pgrep", *(["-x"] if name == "killall" else []), *rest).split()
    if name != "kill" and not piped:
        return []
    if args and args[0] in ("-0", "-l", "-L"):
        return []
    if args and args[0] in ("-s", "-n"):
        args = args[2:] if args[1:2] != ["0"] else []
    elif args and SIGNAL.match(args[0]):
        args = args[1:]
    texts = [expand(a.raw) for a in args] + ([upstream] if piped else [])
    found, ports = [], []
    for text in texts:
        bare = text.strip("\"'")
        if bare == "-1":
            deny("`kill` の相手が -1 だと、ほかのプロジェクトも含めて自分の全部のプロセスが止まる。止めたい PID を名指しする。")
        elif re.match(r"-\d+$", bare):  # プロセスグループ
            found += out("pgrep", "-g", bare[1:]).split()
        elif re.fullmatch(r"\d+(\s+\d+)*", bare):
            found += bare.split()
        else:
            ports += lsof_ports(text)
    return found + users(ports, not any("LISTEN" in x for x in texts))


commands = sh.parse(command)
values, targets, upstream = {}, [], ""
for c in commands:
    raw = " ".join(w.raw for w in c.words)
    upstream = upstream + " | " + expand(raw) if c.piped else expand(raw)
    for w in c.words:
        m = re.match(r"(\w+)=(.*)$", w.raw, re.S)
        if not m:
            break
        values[m.group(1)] = m.group(2).strip("\"'")
    if len(c.words) > 3 and c.words[0] == "for" and c.words[2] == "in":
        values[str(c.words[1])] = " ".join(w.raw for w in c.words[3:])
    targets += pids_of(c, upstream)

targets = sorted({p for p in targets if int(p) > 1}, key=int)[:200]
if not targets:
    sys.exit(0)
own = {r for r in map(repo, filter(None, (cwd, os.environ.get("CLAUDE_PROJECT_DIR")))) if r}
if not own:
    sys.exit(0)

others, pid = [], ""
for line in out("lsof", "-a", "-d", "cwd", "-Fpn", "-p", ",".join(targets)).splitlines():
    if line[:1] == "p":
        pid = line[1:]
        continue
    where = line[1:]
    if line[:1] != "n" or not os.path.isdir(where) or sh.is_temp(where) or sh.under(where, BREW):
        continue
    top = repo(where)
    # サブモジュールの .git は、親のリポジトリの .git の下にある
    if not top or any(sh.under(top, [o]) or sh.under(o, [top]) for o in own):
        continue
    env = environ(pid, top)
    if not env or "CLAUDE_CODE_SESSION_ID=%s" % payload.get("session_id") in env:
        continue
    others.append("PID %s（%s）" % (pid, where))
if others:
    deny("別のプロジェクトのプロセスなので止めない: %s。ほかの作業を止めてしまう。ポートが要るだけなら、空きポート"
         "（3001, 3002…）で起動してポートを報告する。どうしても止める必要があるなら、相手と理由を伝えて、オーナーに "
         "`! kill <PID>` と打ってもらう。言い換えて再実行しない。" % "、".join(others))
PY
[ -n "$PY_SRC" ] || tell "判定の本体を読めない"

# 拒否の JSON は fd 3 で標準出力へ通し、標準エラーだけを受け取る
{ err="$(printf '%s' "$payload" | python3 -I -B -c "$PY_SRC" "$dir" 2>&1 >&3)"; } 3>&1
case $? in
  0) exit 0 ;;
  3) tell "$err" ;;
  *) echo "$err" >&2; exit 1 ;;
esac
