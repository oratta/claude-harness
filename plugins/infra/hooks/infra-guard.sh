#!/usr/bin/env bash
# PreToolUse hook（matcher: Bash）: infra-setup で作ったプロジェクトで、`supabase start` と、鍵のファイルが載る
# `git add` を、実行の前に拒否する（#2328）。
#
# 決まりの元は agents/infra-phase-5-finalize.md（ローカルの DB を立てず、リモートの dev を使う）と
# skills/infra-setup/SKILL.md（.env.local と .mcp.json を .gitignore に入れる）。壊してはいけない決まりは
# specs/infra-command-guard.md。ほかのプロジェクトではどちらも正しい操作なので、infra-setup の跡があるときだけ見る。
#
# 失敗したら知らせて通す（決まり: plugins/dev-workflow/references/hook-failure.md）。
# 切るときは、セッションの起動時の環境に INFRA_GUARD=off を入れる（コマンドの前置きでは効かない）。
set -uo pipefail

[ "${INFRA_GUARD:-on}" = "off" ] && exit 0
payload="$(cat)" || exit 0
# Bash のたびに動くので、対象の語が無ければ python3 を起動しない
[[ "$payload" =~ supabase.*start|git.*add ]] || exit 0

# 部品の欠落は 1 セッションに 1 回だけ知らせる（控えを置けないときと、画面に出ないサブエージェントからは毎回）
tell() {
  local sid='' mark
  [[ "$payload" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9._-]+)\" ]] && sid="${BASH_REMATCH[1]}"
  if [ -n "$sid" ] && ! [[ "$payload" =~ \"agent_id\"[[:space:]]*:[[:space:]]*\"[^\"] ]]; then
    mark="${TMPDIR:-/tmp}/infra-infra-guard-failed-${sid}"
    (set -C; : >"$mark") 2>/dev/null || { [ -e "$mark" ] && exit 0; }
  fi
  echo "[infra infra-guard] 効いていない: supabase start と鍵の載る git add を止める検査（$1）" >&2
  exit 1
}

command -v python3 >/dev/null 2>&1 || tell "python3 が無い"
dir="${BASH_SOURCE[0]%/*}"
[ -s "$dir/shell_words.py" ] || tell "shell_words.py が無い"

PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import json, os, re, subprocess, sys


def tell(error):
    cause = " ".join(("%s: %s" % (type(error).__name__, error)).split())
    print("[infra infra-guard] 効いていない: supabase start と鍵の載る git add を止める検査（%s）" % cause, file=sys.stderr)


sys.excepthook = lambda kind, error, tb: tell(error)  # 終了コードは 1 になり、操作は通る
payload = json.load(sys.stdin)
if payload.get("tool_name", "Bash") != "Bash":
    sys.exit(0)
command, cwd = payload["tool_input"]["command"], payload.get("cwd") or os.getcwd()
sys.path.insert(0, sys.argv[1])
import shell_words as sh


def deny(reason):
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                             "permissionDecisionReason": "[infra-guard] " + reason}}, ensure_ascii=False))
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


SECRETS = (".env.local", ".mcp.json")
SKIP = ("--dry-run", "--edit", "--interactive", "--patch")  # 試すだけか、対話で選ぶもの


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


def infra_root(where):
    """where が infra-setup で作ったプロジェクトの中なら、その根。"""
    root = out("git", "-C", where, "rev-parse", "--show-toplevel").strip() if where and os.path.isdir(where) else ""
    if root and (os.path.exists(os.path.join(root, ".github/workflows/migrate-production.yml"))
                 or "added by infra-setup" in read(os.path.join(root, ".gitignore"))):
        return root
    return None


def check_start(args, here):
    root = infra_root(here)
    if root and re.search(r"^\s*(?:export\s+)?NEXT_PUBLIC_SUPABASE_URL=[\"']?https://[\w-]+\.supabase\.co",
                          read(os.path.join(root, ".env.local")), re.M):
        deny("このプロジェクトでは `supabase start` を使わない。ローカルの Docker の DB を立てず、リモートの dev の DB を"
             "直接使う作りになっている（`.env.local` の NEXT_PUBLIC_SUPABASE_URL）。ローカルの DB に切り替えると"
             "オーナーが決めたなら、先に `.env.local` の URL をローカルに変えてから打つ。")


def check_add(args, here):
    if any(a.dyn or a.glob or a in SKIP or re.match(r"-[a-zA-Z]*[neip]", a) for a in args):
        return
    forced = any(a == "--force" or re.match(r"-[a-zA-Z]*f", a) for a in args)
    # 同じコマンドの中で .gitignore に書き足しているなら、まだ反映前なので判定できない
    if not forced and re.search(r"(?:>|\btee\b[^|;&\n]*?)\s*[\"']?[^\s\"'|;&]*\.gitignore", command):
        return
    root = infra_root(here)
    if not root:
        return
    # 試すだけで、索引は変わらない。リポジトリの設定にある監視プログラムは起動させない
    listed = out("git", "-C", here, "-c", "core.quotePath=false", "-c", "core.fsmonitor=false", "add", "-n", *args).splitlines()
    tracked = out("git", "-C", root, "ls-files", "--", *SECRETS).split()
    hit = [s for s in SECRETS if "add '%s'" % s in listed and s not in tracked]
    if hit:
        ignored = out("git", "-C", root, "check-ignore", *hit).split()
        fix = "`-f` を外す" if ignored else "先に `.gitignore` に足す"
        deny("鍵の入った %s が commit に載る。%s。commit に載った鍵は、消しても履歴に残る。" % ("・".join(hit), fix))


for c, here in sh.with_cwd(sh.parse(command), cwd):
    name, args = c.name, list(c.args)
    if name in ("npx", "bunx", "npm", "pnpm", "yarn", "bun"):
        while args and (args[0].startswith("-") or args[0] in ("dlx", "exec", "x")):
            args.pop(0)
        name = args.pop(0).split("@")[0] if args else ""  # supabase@latest の版を外す
    if name == "supabase" and "--help" not in args and "-h" not in args:
        if [str(a) for a in args[:1]] == ["start"] or [str(a) for a in args[:2]] == ["db", "start"]:
            check_start(args, here)
    if name == "git":
        while args and args[0].startswith("-"):
            option = args.pop(0)
            if option in ("-C", "-c") and args:
                value = args.pop(0)
                here = sh.move(here, value) if option == "-C" else here
        if args and args[0] == "add":
            check_add(args[1:], here)
PY
[ -n "$PY_SRC" ] || tell "判定の本体を読めない"

# 拒否の JSON は fd 3 で標準出力へ通し、標準エラーだけを受け取る
{ err="$(printf '%s' "$payload" | python3 -I -B -c "$PY_SRC" "$dir" 2>&1 >&3)"; } 3>&1
case $? in
  0) exit 0 ;;
  3) tell "$err" ;;
  *) echo "$err" >&2; exit 1 ;;
esac
