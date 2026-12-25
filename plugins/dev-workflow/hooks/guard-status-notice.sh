#!/usr/bin/env bash
# SessionStart hook: 守りが設定のせいで効いていないとき、どの守りかを開始時に 1 行で知らせる（#2347）。
# 仕様書: specs/dev-workflow-guard-status-notice.md
#
# 見るのは 4 つ: hook の入ったこのハーネスのプラグインが無効／守りを切る環境変数／役ごとのモデルの置き換え／
# マージ済みのブランチへの push を止めるガードの未導入か、リポジトリの設定への負け。
# 知らせるだけで止めない（わざと切っている場合がある）。全部効いていれば何も出さない。
# 中で失敗したら references/hook-failure.md に従う。python3 が無いことは team-mode-warning.sh が知らせる。
set -uo pipefail
command -v python3 >/dev/null 2>&1 || exit 0

PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import json, os, subprocess, sys

NAME = "[dev-workflow guard-status-notice] 効いていない: "

def cause(error):
    return " ".join(f"{type(error).__name__}: {error}".split())

sys.excepthook = lambda kind, error, tb: print(f"{NAME}守りの状態の確かめが途中で落ちた（{cause(error)}）", file=sys.stderr)

MARKET = "@oratta-claude-harness"
# 守りの hook を切る環境変数（値が off のとき切れる）。hook に足したらここにも足す（テストが漏れを見つける）
SWITCHES = {
    "DEV_WORKFLOW_GIT_GUARD": "破壊的な git 操作の確認",
    "DEV_WORKFLOW_MODEL_GUARD": "サブエージェントのモデルの検査",
    "DEV_WORKFLOW_PROCESS_GUARD": "別プロジェクトのプロセスを止める操作の拒否",
    "DEV_WORKFLOW_STOP_GUARD": "サブエージェントの停止の検査",
    "DEV_WORKFLOW_CONTEXT_TRIPWIRE": "サブエージェントのコンテキスト上限",
    "DEV_WORKFLOW_OWNER_NUMBER_CHECK": "主への依頼の文面の検査",
    "WORKTREE_CLAUDE_DIR_GUARD": ".claude を丸ごと消す操作の拒否",
    "INFRA_GUARD": "infra の禁止操作の拒否",
    "CAPABILITY_REGISTRY_SECRET_GUARD": "秘密の値の表示の拒否",
}
env = os.environ
project = env.get("CLAUDE_PROJECT_DIR") or os.getcwd()
config = env.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
found = []

def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except FileNotFoundError:
        return {}
    if not isinstance(data, dict):
        raise ValueError(f"{path} がオブジェクトでない")
    return data

def plugins():
    enabled = {}
    for path in (f"{config}/settings.json", f"{project}/.claude/settings.json", f"{project}/.claude/settings.local.json"):
        try:
            enabled.update(load(path).get("enabledPlugins") or {})  # 後ろほど優先される
        except (OSError, ValueError, TypeError) as error:
            raise ValueError(f"{path}: {cause(error)}")
    for key, installs in (load(f"{config}/plugins/installed_plugins.json").get("plugins") or {}).items():
        here = [i for i in installs if i.get("scope") == "user"
                or os.path.realpath(i.get("projectPath") or "/") == os.path.realpath(project)]
        if key.endswith(MARKET) and not enabled.get(key) \
                and any(os.path.isfile(os.path.join(i.get("installPath") or "", "hooks/hooks.json")) for i in here):
            found.append(f"プラグイン {key.split('@')[0]} の hook（無効になっている。戻すなら claude plugin enable {key}）")

def switches():
    for name, what in SWITCHES.items():
        # 印の付いた役には、git ガードの off が効かない
        if env.get(name) == "off" and not (name == "DEV_WORKFLOW_GIT_GUARD" and env.get("DEVELOP_ROLE")):
            found.append(f"{what}（環境変数 {name}=off。戻すなら外して起動し直す）")

def model():
    # CLAUDE_CODE_SUBAGENT_MODEL だけなら役ごとの指定が優先される。FORCE が付くと、指定が無視される
    if (env.get("CLAUDE_CODE_SUBAGENT_MODEL_FORCE") or "").strip().lower() in ("1", "true", "yes", "on"):
        to = env.get("CLAUDE_CODE_SUBAGENT_MODEL") or "親の会話のモデル"
        found.append(f"役ごとのモデルの指定（CLAUDE_CODE_SUBAGENT_MODEL_FORCE で全部の役が {to} になる。戻すなら外して起動し直す）")

def git(*args):
    r = subprocess.run(["git", "-C", project, *args], capture_output=True, text=True, timeout=5)
    return r.stdout.strip() if r.returncode == 0 else ""

def guarded(directory):
    path = os.path.join(directory, "pre-push")
    if not directory or not os.access(path, os.X_OK) or not os.path.isfile(path):
        return False
    with open(path, encoding="utf-8", errors="replace") as f:
        return "PREPUSH_ALLOW_MERGED" in f.read()  # push-guard-setup が設置の確認に使う語と同じ

def push_guard():
    what = "マージ済みのブランチへの push を止めるガード"
    if env.get("PREPUSH_ALLOW_MERGED") == "1":
        found.append(f"{what}（環境変数 PREPUSH_ALLOW_MERGED=1。戻すなら外して起動し直す）")
        return
    top = git("rev-parse", "--show-toplevel") or project
    path = git("config", "--type=path", "--get", "core.hooksPath")
    used = os.path.join(top, path) if path else os.path.join(project, git("rev-parse", "--git-path", "hooks"))
    if guarded(used):
        return
    if guarded(git("config", "--global", "--type=path", "--get", "core.hooksPath")):
        found.append(f"{what}（このリポジトリの core.hooksPath={path} が優先されている。使うなら、その pre-push にガードを足す）")
    else:
        found.append(f"{what}（未導入。入れるなら /dev-workflow:push-guard-setup）")

for check, what in ((plugins, "プラグインの有効・無効の確かめ"), (switches, "環境変数の確かめ"),
                    (model, "モデルの確かめ"), (push_guard, "push のガードの確かめ")):
    try:
        check()
    except Exception as error:
        found.append(f"{what}（{cause(error)}）")

if found:
    print(json.dumps({"systemMessage": NAME + "／".join(found) + "。わざと切っているなら、このままでよい"}, ensure_ascii=False))
PY
python3 -I -c "$PY_SRC" </dev/null
exit $?
