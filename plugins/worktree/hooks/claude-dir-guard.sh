#!/usr/bin/env bash
# PreToolUse hook（matcher: Bash）: `.claude` を丸ごと消す・移す操作を、実行の前に拒否する（#2328）。
#
# 決まりの元は skills/wt-setup/SKILL.md の禁止事項、壊してはいけない決まりは specs/worktree-claude-dir-guard.md。
# 止めるのは rm・rmdir・mv の対象が、いまある `.claude` そのものか `.claude/*` のときだけ。下のファイル 1 つの操作は、
# 再起動の印を消すなどの正しい使い方が多いので止めない。一時領域の複製と、場所を読み取れないものも通す。
#
# 失敗したら知らせて通す（決まり: plugins/dev-workflow/references/hook-failure.md）。
# 切るときは、セッションの起動時の環境に WORKTREE_CLAUDE_DIR_GUARD=off を入れる（コマンドの前置きでは効かない）。
set -uo pipefail

[ "${WORKTREE_CLAUDE_DIR_GUARD:-on}" = "off" ] && exit 0
payload="$(cat)" || exit 0
# Bash のたびに動くので、対象の語が無ければ python3 を起動しない
[[ "$payload" =~ (rm|rmdir|mv)[[:space:]] ]] || exit 0

# 部品の欠落は 1 セッションに 1 回だけ知らせる（控えを置けないときと、画面に出ないサブエージェントからは毎回）
tell() {
  local sid='' mark
  [[ "$payload" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9._-]+)\" ]] && sid="${BASH_REMATCH[1]}"
  if [ -n "$sid" ] && ! [[ "$payload" =~ \"agent_id\"[[:space:]]*:[[:space:]]*\"[^\"] ]]; then
    mark="${TMPDIR:-/tmp}/worktree-claude-dir-guard-failed-${sid}"
    (set -C; : >"$mark") 2>/dev/null || { [ -e "$mark" ] && exit 0; }
  fi
  echo "[worktree claude-dir-guard] 効いていない: .claude を丸ごと消す操作を止める検査（$1）" >&2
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
    print("[worktree claude-dir-guard] 効いていない: .claude を丸ごと消す操作を止める検査（%s）" % cause, file=sys.stderr)


sys.excepthook = lambda kind, error, tb: tell(error)  # 終了コードは 1 になり、操作は通る
payload = json.load(sys.stdin)
if payload.get("tool_name", "Bash") != "Bash":
    sys.exit(0)
command, cwd = payload["tool_input"]["command"], payload.get("cwd") or os.getcwd()
sys.path.insert(0, sys.argv[1])
import shell_words as sh


def deny(reason):
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                             "permissionDecisionReason": "[claude-dir-guard] " + reason}}, ensure_ascii=False))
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


for c, here in sh.with_cwd(sh.parse(command), cwd):
    if c.name not in ("rm", "rmdir", "mv"):
        continue
    args, last_is_target = list(c.args), c.name == "mv"
    for i, a in enumerate(args):
        if last_is_target and (a == "-t" or a.startswith("--target-directory")):  # GNU の mv -t <移す先> <移すもの>...
            del args[i:i + (1 if "=" in a else 2)]
            last_is_target = False
            break
    paths = [a for a in args if not a.startswith("-")]
    for path in paths[:-1] if last_is_target else paths:
        if here and path in ("*", "./*"):  # cd .claude のあとの rm -rf *
            path = sh.Word(os.path.normpath(here))
        whole = re.sub(r"/+\*?$", "", path) if path.endswith(("/", "/*")) else str(path)
        if path.dyn or os.path.basename(whole) != ".claude":
            continue
        whole = os.path.expanduser(whole)
        if not os.path.isabs(whole):
            if not here:
                continue
            whole = os.path.join(here, whole)
        # 一時領域かは、.claude がリンクでも置いてある場所で決める
        if os.path.isdir(whole) and not sh.is_temp(os.path.dirname(whole)):
            deny("`.claude` を丸ごと消したり移したりしない: %s。設定・スキル・記録がまとめて失われ、git に無いものは戻せない。"
                 "worktree の準備や直しなら `/wt-setup` に任せる。中の 1 つだけを消すなら、そのファイルを名指しする。"
                 "丸ごと消す必要があるなら、理由を伝えて、オーナーに `! <コマンド>` と打ってもらう。" % os.path.normpath(whole))
PY
[ -n "$PY_SRC" ] || tell "判定の本体を読めない"

# 拒否の JSON は fd 3 で標準出力へ通し、標準エラーだけを受け取る
{ err="$(printf '%s' "$payload" | python3 -I -B -c "$PY_SRC" "$dir" 2>&1 >&3)"; } 3>&1
case $? in
  0) exit 0 ;;
  3) tell "$err" ;;
  *) echo "$err" >&2; exit 1 ;;
esac
