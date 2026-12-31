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
    "DEV_WORKFLOW_GIT_GUARD": "破壊的な git 操作の確認と、git ガードの記録先への書き込みの拒否",
    "DEV_WORKFLOW_MODEL_GUARD": "サブエージェントのモデルと、Workflow の中の Fable の指定の検査",
    "DEV_WORKFLOW_MERGE_GUARD": "レビューゲートに合格していない PR の直接マージの検査",
    "DEV_WORKFLOW_PROCESS_GUARD": "別プロジェクトのプロセスを止める操作の拒否",
    "DEV_WORKFLOW_STOP_GUARD": "サブエージェントの停止の検査",
    "DEV_WORKFLOW_CONTEXT_TRIPWIRE": "サブエージェントのコンテキスト上限",
    "DEV_WORKFLOW_OWNER_NUMBER_CHECK": "主への依頼の文面の検査",
    "WORKTREE_CLAUDE_DIR_GUARD": ".claude を丸ごと消す操作の拒否",
    "WORKTREE_REMOVE_GUARD": "作業中のワークツリーの削除の拒否",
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

def git(*args):
    """出力。設定が無い（終了コード 1）と git の外は空。設定が壊れているなど、ほかの失敗は例外にする。"""
    r = subprocess.run(["git", "-C", project, *args], capture_output=True, text=True, timeout=5, env={**env, "LC_ALL": "C"})
    if r.returncode in (0, 1) or "not a git repository" in r.stderr:
        return r.stdout[:-1] if r.returncode == 0 else ""  # 末尾の空白はパスの一部なので、区切りの改行だけを除く
    raise OSError(r.stderr.strip() or f"git {args[0]} の終了コード {r.returncode}")

def roots():
    """(作業ツリーの直下, Claude Code が settings.local.json を置く場所)。後者は、worktree では main の checkout の直下。"""
    try:
        top = git("rev-parse", "--show-toplevel") or project
        common = git("rev-parse", "--path-format=absolute", "--git-common-dir")
    except OSError:
        return project, project  # git を読めないことは push のガードの確かめが知らせる
    local = os.path.dirname(common) if os.path.basename(common) == ".git" else top
    return top, project if os.path.realpath(local) == os.path.realpath(os.path.expanduser("~")) else local

def plugins():
    enabled = {}
    top, local_root = roots()
    places = {os.path.realpath(p) for p in (project, top, local_root)}  # このプロジェクトに入れたとみなす場所
    for path in (f"{config}/settings.json", f"{project}/.claude/settings.json", f"{project}/.claude/settings.local.json",
                 f"{local_root}/.claude/settings.local.json"):
        try:
            enabled.update(load(path).get("enabledPlugins") or {})  # 後ろほど優先される
        except (OSError, ValueError, TypeError) as error:
            raise ValueError(f"{path}: {cause(error)}")
    for key, installs in (load(f"{config}/plugins/installed_plugins.json").get("plugins") or {}).items():
        here = [i for i in installs if i.get("scope") == "user"
                or os.path.realpath(i.get("projectPath") or "/") in places]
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
        to = env.get("CLAUDE_CODE_SUBAGENT_MODEL") or "inherit"
        to = "親の会話のモデル" if to == "inherit" else to  # inherit は未設定と同じ
        found.append(f"役ごとのモデルの指定（CLAUDE_CODE_SUBAGENT_MODEL_FORCE で無視され、{to} で動く。戻すなら外して起動し直す）")

def guarded(path):
    if not path or not os.access(path, os.X_OK) or not os.path.isfile(path):
        return False
    with open(path, encoding="utf-8", errors="replace") as f:
        code = "\n".join(line for line in f if not line.lstrip().startswith("#"))
    return "PREPUSH_ALLOW_MERGED" in code and "gh pr list" in code  # push-guard-setup が置く判定の 2 つの部分

def push_guard():
    what = "マージ済みのブランチへの push を止めるガード"
    if env.get("PREPUSH_ALLOW_MERGED") == "1":
        found.append(f"{what}（環境変数 PREPUSH_ALLOW_MERGED=1。戻すなら外して起動し直す）")
        return
    top = git("rev-parse", "--show-toplevel") or project
    shared = git("config", "--global", "--includes", "--type=path", "--get", "core.hooksPath")
    shared = os.path.join(top, shared, "pre-push") if shared else ""
    # git が実際に使う pre-push。相対の core.hooksPath は作業ツリーの直下から読まれる
    if guarded(git("-C", top, "rev-parse", "--path-format=absolute", "--git-path", "hooks/pre-push") or shared):
        return
    if guarded(shared):
        path = git("config", "--type=path", "--get", "core.hooksPath")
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
    text = NAME + "／".join(found) + "。わざと切っているなら、このままでよい"
    print(json.dumps({"systemMessage": "\\n".join(text.splitlines())}, ensure_ascii=False))  # パスに改行があっても 1 行
PY
python3 -I -c "$PY_SRC" </dev/null
exit $?
