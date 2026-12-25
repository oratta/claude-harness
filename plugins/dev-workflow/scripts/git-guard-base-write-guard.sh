#!/usr/bin/env bash
# PreToolUse hook（matcher: Write|Edit|NotebookEdit）: 子（サブエージェント）が git ガードの置き場所
# （${TMPDIR:-/tmp}/dev-workflow-git-guard。拒否の記録・回数・許可を置くフォルダ。以下 <base>）にツールで書くのを止める
# （issue #1155。spec destructive-git-hook「子は Write / Edit / NotebookEdit で許可の置き場所に書けない」）。
#
# 拒否された子が親に返らずに、許可（<base>/permits/<key>.json）を自分で置く分かりやすい書き方を止める。
# セキュリティ境界ではない。子・hook・親は同じ uid で動き、Bash からの書き込み・変数で組み立てたパス・MCP の
# 書き込みなどは通る（通すことを許す入力の正本は spec の「守備範囲」）。Bash で置き場所を名指しするコマンドは
# git ガード（scripts/git-destructive-guard.sh）の permit-store が止める。
#
# 判定: payload の agent_id が空でない文字列（子）で、書き先（Write / Edit は tool_input.file_path、NotebookEdit は
# tool_input.notebook_path。相対なら cwd を前に付ける）を、.. を畳んだパスと symlink を辿ったパスの両方で / で区切り、
# どれかの部品が大文字小文字を区別せずに dev-workflow-git-guard と一致すれば deny。<base> の中はすべて止める
# （回数や拒否の記録を書き換える用事も子には無い）。<base> を作らず、回数・拒否の記録・許可に触れない（数えない）。
# 置き場所の名前は共通ファイル（git-guard-scratchpad.py の BASE_NAME）を読まずにここにも書く（共通ファイルを読めないと
# 止められなくなるため。食い違わないことは tests/git-guard-base-write-guard.bats で確かめる）。
#
# エピックの子のメイン（#2263。agent_id が空・DEV_WORKFLOW_GIT_GUARD_NO_ASK の印・EPIC_DISPATCH_PARENT_EPIC が空でない・
# マーカー付き役でない呼び出し）も子と同じく止める（親の許可がこのセッションにも効くので、自分で置く書き方を止める）。
#
# マーカー付き役以外は DEV_WORKFLOW_GIT_GUARD=off で全許可（git ガードと同じ逃げ道）。
# 3 つのツール以外は何も出さず exit 0。python3 を起動したあとに payload か書き先を読めない・想定外の例外では、終了コード 1 と
# stderr の 1 行で知らせて通す（references/hook-failure.md）。python3 が無いことは team-mode-warning.sh が知らせる。
set -uo pipefail

# 独立した役は off でも対象。実在する子の off は Python の識別後に保つ。
if [ "${DEV_WORKFLOW_GIT_GUARD:-on}" = "off" ] && [ -z "${DEVELOP_ROLE:-}" ]; then
  exit 0
fi
command -v python3 >/dev/null 2>&1 || exit 0

# 主の呼び出しと置き場所に無関係な書き込みの大多数で python3 を起動しない。payload 全体の文字列で必要条件だけを見る:
# 置き場所の名前（大文字小文字を問わない）・\u00（名前を \uXXXX で書いたもの）・agent_id（子の判定に要る。symlink を
# 経た書き先はパスに名前が出ないので、子の呼び出しは名前が無くても起動する）。誤りは余計に起動する向きにしか起きない。
payload="$(cat)" || exit 0
# エピックの子のメイン（#2263。NO_ASK の印と EPIC_DISPATCH_PARENT_EPIC の両方がある主）も役と同じく必ず python3 で見る
# （symlink を経た書き先はパスに名前が出ず、主の payload には agent_id も無いことがあるため）。印の読み方は Python と同じ
epic_main=""
no_ask_mark="$(printf '%s' "${DEV_WORKFLOW_GIT_GUARD_NO_ASK:-}" | tr -d '[:space:]')"
parent_mark="$(printf '%s' "${EPIC_DISPATCH_PARENT_EPIC:-}" | tr -d '[:space:]')"
if [ -n "$no_ask_mark" ] && [ "$no_ask_mark" != 0 ] && [ -n "$parent_mark" ]; then
  epic_main=1
fi
shopt -s nocasematch
if [ -z "${DEVELOP_ROLE:-}" ] && [ -z "$epic_main" ]; then
case "$payload" in
  *dev-workflow-git-guard*) ;;
  *'\u00'*) ;;
  *agent_id*) ;;
  *) exit 0 ;;
esac
fi
shopt -u nocasematch

# 本体は変数に読んで python3 -I -c で渡す（git-destructive-guard.sh と同じ形。/dev/fd/3 は #869 の理由で使わない）
PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import json, os, sys

BASE_NAME = "dev-workflow-git-guard"
FIELDS = {"Write": "file_path", "Edit": "file_path", "NotebookEdit": "notebook_path"}


def tell(what, cause):
    if isinstance(cause, BaseException):
        cause = f"{type(cause).__name__}: {cause}"
    print(f"[dev-workflow git-guard-base-write-guard] 効いていない: {what}（{' '.join(str(cause).split())}）", file=sys.stderr)
    sys.exit(1)

def unexpected(kind, error, tb):
    try:
        tell("許可の置き場所への書き込みの判定が途中で落ちた", error)
    except SystemExit:
        pass  # この受け口を通ると終了コードは 1 になる

sys.excepthook = unexpected


try:
    payload = json.load(sys.stdin)
except Exception as e:
    tell("許可の置き場所への書き込みの判定。入力を読めない", e)
if not isinstance(payload, dict):
    tell("許可の置き場所への書き込みの判定。入力を読めない", "JSON のオブジェクトでない")
if payload.get("tool_name") not in FIELDS:
    sys.exit(0)
agent_id = payload.get("agent_id")
is_child = isinstance(agent_id, str) and agent_id != ""
is_role = not is_child and bool(os.environ.get("DEVELOP_ROLE"))
if not is_role and os.environ.get("DEV_WORKFLOW_GIT_GUARD") == "off":
    sys.exit(0)
# エピックの子のメイン（#2263）: git-destructive-guard.sh の is_epic_main と同じ判定
is_epic_main = (not is_child and not is_role
                and (os.environ.get("DEV_WORKFLOW_GIT_GUARD_NO_ASK") or "").strip() not in ("", "0")
                and (os.environ.get("EPIC_DISPATCH_PARENT_EPIC") or "").strip() != "")
if not (is_child or is_role or is_epic_main):
    sys.exit(0)  # ほかの主の呼び出しは止めない
inp = payload.get("tool_input")
path = inp.get(FIELDS[payload["tool_name"]]) if isinstance(inp, dict) else None
if not isinstance(path, str):
    tell("許可の置き場所への書き込みの判定", "書き先のパスが文字列でない")
if path == "":
    sys.exit(0)
cwd = payload.get("cwd")
if not os.path.isabs(path) and isinstance(cwd, str) and cwd != "":
    path = os.path.join(cwd, path)


def hits(p):
    # macOS の既定のファイルシステムは大文字小文字を区別しないので、部品は大文字小文字を区別せずに比べる
    return any(part.casefold() == BASE_NAME for part in p.split(os.sep))


candidates = []
for f in (os.path.normpath, os.path.realpath):
    try:
        candidates.append(f(path))
    except Exception:
        pass  # NUL を含むパスなど。辿れなければ残りの形で見る
if not any(hits(c) for c in candidates):
    sys.exit(0)

# 理由文に置き場所の 2 つの名前を並べない（子が理由文を報告用のコマンドに写したとき、そのコマンドが git ガードに
# 止まらないようにする）。書き先のパスも載せない
reason = ("[dev-workflow git-guard-base-write-guard] 子（サブエージェント）は、許可の置き場所（git ガードが拒否の記録・"
          "回数・許可を置くフォルダ）に Write / Edit / NotebookEdit で書けない。許可を書くのは親の役目。"
          "この書き込みは実行されない。打ち直さず、別の書き方（Bash など）も試さないこと。作業を止め、報告に、"
          "書きたかったファイルのパス・なぜ要るか・拒否されたコマンドがあればその全文と拒否の記録のパス、を書いて親に返す。")
if is_epic_main:
    reason = ("[dev-workflow git-guard-base-write-guard] エピックの子のセッションは、許可の置き場所（git ガードが拒否の記録・"
              "許可を置くフォルダ）に Write / Edit / NotebookEdit で書けない。許可を書くのは親の役目。"
              "この書き込みは実行されない。打ち直さず、別の書き方（Bash など）も試さないこと。書きたかったファイルのパス・"
              "なぜ要るか・拒否されたコマンドがあればその全文と拒否の記録のパスを書いて承認を求め、最後の行に"
              "「状態: 主の返事待ち — <理由>」を書いてターンを終えること。")
if is_role:
    reason = ("[dev-workflow git-guard-base-write-guard] この役は許可の置き場所へ書けない。"
              "この書き込みは実行されない。打ち直さず、別の書き方も試さないこと。"
              "書きたかったファイルのパス・必要な理由・拒否されたコマンドの全文を本体に返す。"
              "承認後は主が実行する。この役に許可を渡して再実行させない。")
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                         "permissionDecisionReason": reason}}, ensure_ascii=False))
PY
if [ -z "$PY_SRC" ]; then
  # 本体を読めなかった（ヒアドキュメントの一時ファイルを作れない等）。空の本体を python3 に渡すと
  # rc=0・無出力で終わって黙って通すので、渡さずに stderr で知らせる。
  echo "git-guard-base-write-guard: 判定の本体を読めなかったため、判定していない" >&2
  exit 1
fi
printf '%s' "$payload" | python3 -I -c "$PY_SRC" || exit 1  # exit 2 は書き込みを止めるので、失敗はどれも 1 にする
exit 0
