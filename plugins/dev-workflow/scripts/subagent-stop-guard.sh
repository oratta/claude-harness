#!/usr/bin/env bash
# SubagentStop / Stop（DEVELOP_ROLE の役）hook: サブエージェントの停止を次の 2 つで拒否する。
#   1. 自分が run_in_background で起動した背景タスクを終わらせないままターンを終えようとした（issue #264）
#   2. 強制停止（context-tripwire.sh）のあとの報告の 1 行目が `工程中断: <理由>` でない（issue #2334）
# 1 を先に見て、通すか見送ったあとで 2 を見る。拒否の回数は別々に数える。
#
#   未完了 = {自分のトランスクリプトの tool_result 本文 `Command running in background with ID: <id>` の id}
#          ∩ {payload background_tasks のうち status:"running" の id}
#   未完了があれば {"decision":"block","reason":…} を出す。拒否は同じサブエージェントに MAX_BLOCKS 回まで
#   全解除   DEV_WORKFLOW_STOP_GUARD=off
#
# 理由: 名前付き background サブエージェントは自分の背景タスクの完了では再起動されない。
# 「完了を待つ」と書いてターンを終えると親が SendMessage を送るまで止まる（#509 で 12 PR 中 7 件）。
# 手順書の禁止は文言検査でしか守れず、言い換えも「書いてあるのに従わない」も素通りするので、
# ターンを終える瞬間そのものを止める。規範の正本は references/subagent-waiting.md。
#
# 所有と生死を別の場所で見る（Claude Code 2.1.283、2026-09-27 の実測）:
#   - 所有: payload の background_tasks は親セッション全体の台帳で、本体の ci-watch.sh wait や
#     停止する本人（type:"subagent"）も入る。自分が起動したものだけをトランスクリプトで絞る。
#     サブエージェント側の tool_result には toolUseResult が無く、ID は本文からしか取れない
#   - 生死: 完了・失敗・TaskStop 後のタスクは background_tasks から消える。killed の通知は
#     トランスクリプトに書かれないので、通知では判定しない
#
# fail-open: 判定できないときは、終了コード 1 と stderr の 1 行で知らせて停止を通す（references/hook-failure.md。
# 差し戻しも出すときは、同じ JSON の systemMessage）。この hook は install 先の全サブエージェントの停止で走るので、
# 判定の失敗でサブエージェントを止め続けてはならない。python3 が無いことは team-mode-warning.sh が知らせる。
set -uo pipefail

[ "${DEV_WORKFLOW_STOP_GUARD:-on}" = "off" ] && exit 0
command -v python3 >/dev/null 2>&1 || exit 0

# メインセッション（agent_id 無し）は python3 を起動せずに切る。必要条件の根拠は
# context-tripwire.sh と同じ（生表記でない agent_id キーは必ず \u00 を含む）。
payload="$(cat)" || exit 0
if [ -z "${DEVELOP_ROLE:-}" ]; then
case "$payload" in
  *'"agent_id"'*) ;;
  *'\u00'*) ;;
  *) exit 0 ;;
esac
fi

# 理由文に載せる正本の絶対パス（install 先でも開けるように）
CANON_PATH="${0%/*}/../references/subagent-waiting.md"
export CANON_PATH

# Python 本体はヒアドキュメントで変数に読み、-c の引数で渡す。payload は stdin のまま読ませる
# （payload を環境変数や引数に載せると、長い入力で ARG_MAX を超えて hook が落ちる。本体は固定長で数十 KB）。
# 本体を fd 3 のヒアドキュメントに付けて /dev/fd/3 として python3 に読ませる形は使わない: Python 3.9（macOS 標準の
# /usr/bin/python3 など）は複数行の本体を実行せず rc=0・無出力で終わり、hook が何もしないまま通す（#869）。
# -I（隔離モード）で起動し、PYTHON* の環境変数・ユーザー site・カレントディレクトリを検索パスに使わない。
PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import json, os, re, stat, sys, tempfile, time

MAX_BLOCKS = 3           # 正本 subagent-waiting.md の総待ちの上限回数と一致させる（bats で突き合わせる）
MAX_REPORT_BLOCKS = 3    # 報告の 1 行目の差し戻しの上限
ENTRY_BUDGET = 200       # 探索で走査するディレクトリエントリの上限（context-tripwire.sh と同じ）
SCAN_SEC = 0.020         # 探索に費やす時間の上限（context-tripwire.sh と同じ）
NEEDLE = b"Command running in background with ID"
LAUNCH = re.compile(r"Command running in background with ID: ([A-Za-z0-9_-]+)\."
                    r"(?: Output is being written to: (\S+?)\.(?=\s|$))?")

REASON = (
    "[dev-workflow 停止の拒否 {n}/{max}] op:role-wait（references/develop-operations.md#op-role-wait）で自分が背景で起動したタスクが終わっていないのに、"
    "ターンを終えようとした: {tasks}\n"
    "完了を待つ目的でターンを終えてはならない（名前付き background サブエージェントは、"
    "自分の背景タスクが終わっても再起動されない）。このターンの中で、前景の待ちループ"
    "（Bash ツールの timeout を指定した until ループ）で完了を確認してから終えよ。\n"
    "上限まで待ち終えた、または結果を使わないと決めたなら、op:role-stop（references/develop-operations.md#op-role-stop）でそのタスクを停止してから終えよ"
    "（return には停止したタスクと、どこまで待ったかを書く）。\n"
    "待ち方の正本: {canon}"
)

REPORT_REASON = (
    "[dev-workflow 報告の差し戻し {n}/{max}] コンテキストの上限でツールを拒否された（強制停止）のに、"
    "報告の 1 行目が「工程中断: <理由>」になっていない。このままでは終わった報告と取り違えられる。\n"
    "1 行目を「工程中断: <理由>」（太字や全角コロンにしない。例: 工程中断: コンテキストの強制停止）にして、"
    "報告の全文を書き直して終えよ。親に届くのは最後の発言だけなので、1 行目だけや差分だけを書かない。"
)


failures = []            # 効いていないもの。最後に 1 行にまとめて知らせる
notes = []               # 失敗ではない stderr の行（上限に達して通した）。知らせを 1 行目にするため最後に出す


def failed(what, cause):
    if isinstance(cause, BaseException):
        cause = "%s: %s" % (type(cause).__name__, cause)
    failures.append("%s（%s）" % (what, " ".join(str(cause).split())))


def note(msg):
    notes.append("[dev-workflow subagent-stop-guard] %s" % msg)


def finish(reason=None):
    """結果を出して終わる。拒否するなら JSON、しないなら停止を通す。"""
    notice = "[dev-workflow subagent-stop-guard] 効いていない: " + "／".join(failures) if failures else ""
    if reason is not None:
        out = {"decision": "block", "reason": reason}
        if notice:
            out["systemMessage"] = notice
        print(json.dumps(out, ensure_ascii=False))
    elif notice:
        print(notice, file=sys.stderr)
    for line in notes:
        print(line, file=sys.stderr)
    sys.exit(1 if notice and reason is None else 0)


def crashed(kind, error, tb):
    failed("サブエージェントの停止の検査が途中で落ちた", error)
    finish()


sys.excepthook = crashed


def forget(path):
    """回数のファイルを消す。無ければ何もしない。消せなければ、知らせて停止は通す（残ると次の停止で数え違える）。"""
    try:
        os.remove(path)
    except (FileNotFoundError, NotADirectoryError):
        pass
    except OSError as error:
        failed("サブエージェントの停止の検査。回数のファイル %s を消せない" % path, error)


def find_transcript(root, fname):
    """subagents/ 以下を深さ 3 段まで幅優先で探す（context-tripwire.sh と同じ上限）。"""
    deadline = time.monotonic() + SCAN_SEC
    scanned = 0
    level = [root]
    for _ in range(3):
        nxt = []
        for d in level:
            try:
                with os.scandir(d) as it:
                    for e in it:
                        scanned += 1
                        if scanned > ENTRY_BUDGET or time.monotonic() > deadline:
                            return None
                        try:
                            if e.name == fname and e.is_file():
                                return e.path
                            if e.is_dir():
                                nxt.append(e.path)
                        except OSError:
                            continue
            except OSError:
                continue
        if not nxt:
            return None
        level = nxt
    return None


def strings(v):
    if isinstance(v, str):
        yield v
    elif isinstance(v, list):
        for x in v:
            yield from strings(x)
    elif isinstance(v, dict):
        for x in v.values():
            yield from strings(x)


def launches(path):
    """type:"user" の記録の本文から、背景起動の (id, 出力ファイル) を起動順に返す。"""
    found = {}
    with open(path, "rb") as f:
        for line in f:
            if NEEDLE not in line:          # 全行を JSON パースしないための前段フィルタ
                continue
            try:
                d = json.loads(line)
            except Exception:
                continue
            if not isinstance(d, dict) or d.get("type") != "user":
                continue
            for s in strings(d.get("message")):
                for m in LAUNCH.finditer(s):
                    found.setdefault(m.group(1), m.group(2))
    return found


try:
    payload = json.load(sys.stdin)
except Exception as error:
    failed("サブエージェントの停止の検査。入力を読めない", error)
    finish()
if not isinstance(payload, dict):
    failed("サブエージェントの停止の検査。入力を読めない", "JSON のオブジェクトでない")
    finish()

agent_id = payload.get("agent_id")
is_child = isinstance(agent_id, str) and bool(agent_id)
is_role = not is_child and bool(os.environ.get("DEVELOP_ROLE"))
if not (is_child or is_role):
    sys.exit(0)                     # メインセッションは対象外（stderr にも出さない）

session_id = payload.get("session_id")
transcript_path = payload.get("transcript_path")
bad = lambda v: not isinstance(v, str) or not v or os.sep in v or v in (".", "..")
if (is_child and bad(agent_id)) or bad(session_id):
    failed("サブエージェントの停止の検査", "agent_id / session_id が読めないので判定を見送る")
    finish()

# 背景タスクの拒否回数（後詰め）の置き場
counter_dir = os.path.join(os.environ.get("TMPDIR") or "/tmp", "dev-workflow-stop-guard")
if is_role:
    counter_dir = os.path.join(counter_dir, "role-sessions")
    counter = os.path.join(counter_dir, "%s.count" % session_id)
else:
    counter = os.path.join(counter_dir, "%s-%s.count" % (session_id, agent_id))


def task_check():
    """背景タスクの検査。(拒否の理由文 or None, 拒否が上限に達していたか) を返す。
    未完了が無いと分かったときは回数を消し（issue #561）、判定を見送ったときは残す（issue #1419）。"""
    tasks = payload.get("background_tasks")
    if not isinstance(tasks, list):
        failed("背景タスクの検査", "payload に background_tasks が無いので判定を見送る（Claude Code の版を確かめる）")
        return None, False

    running = {t.get("id") for t in tasks
               if isinstance(t, dict) and t.get("status") == "running" and isinstance(t.get("id"), str)}
    if is_child:
        running.discard(agent_id)           # 停止する本人（type:"subagent"）
    if not running:
        forget(counter)
        return None, False

    # 対象トランスクリプト: agent_transcript_path → 導出 → 上限つきの探索（後の 2 つは context-tripwire.sh と同じ）
    if is_role:
        target = transcript_path if isinstance(transcript_path, str) and os.path.isfile(transcript_path) else None
    else:
        target = payload.get("agent_transcript_path")
        if not (isinstance(target, str) and os.path.isfile(target)):
            target = None
            if isinstance(transcript_path, str) and transcript_path:
                root = os.path.join(os.path.dirname(transcript_path), session_id, "subagents")
                fname = "agent-%s.jsonl" % agent_id
                target = os.path.join(root, fname)
                if not os.path.isfile(target):
                    target = find_transcript(root, fname)
    if not target:
        failed("背景タスクの検査", "サブエージェントのトランスクリプトが見つからないので判定を見送る")
        return None, False

    try:
        mine = launches(target)
    except OSError:
        failed("背景タスクの検査", "サブエージェントのトランスクリプトが読めないので判定を見送る")
        return None, False

    pending = [(i, out) for i, out in mine.items() if i in running]
    if not pending:
        forget(counter)
        return None, False

    # 正当な出口は前景で待つか TaskStop で止めることで、ここから先は理由を無視し続ける場合の上限
    try:
        os.makedirs(counter_dir, exist_ok=True)
    except OSError:
        failed("背景タスクの検査", "拒否回数のディレクトリ %s が作れないので判定を見送る" % counter_dir)
        return None, False
    try:
        with open(counter) as f:
            n = int(f.read().strip())
    except FileNotFoundError:
        n = 0
    except (OSError, ValueError):
        failed("背景タスクの検査", "拒否回数のファイル %s が読めないので判定を見送る" % counter)
        return None, False
    if n < 0:
        failed("背景タスクの検査", "拒否回数のファイル %s の値が負なので 1 回目として数え直す" % counter)
        n = 0

    if n >= MAX_BLOCKS:
        note("未完了の背景タスク %s が残っているが、拒否が上限 %d 回に達したのでこの検査は通す"
             % (",".join(i for i, _ in pending), MAX_BLOCKS))
        return None, True

    try:
        with open(counter, "w") as f:
            f.write(str(n + 1))
    except OSError:
        failed("背景タスクの検査", "拒否回数のファイル %s に書けないので判定を見送る" % counter)
        return None, False

    listed = "、".join("%s（出力: %s）" % (i, out) if out else i for i, out in pending)
    canon = os.path.normpath(os.environ.get("CANON_PATH") or "plugins/dev-workflow/references/subagent-waiting.md")
    return REASON.format(n=n + 1, max=MAX_BLOCKS, tasks=listed, canon=canon), False


def hard_stop_mark():
    """context-tripwire.sh が残した強制停止の印のパス。置き場の決め方は同スクリプトの own_state_dir と揃える。
    置き場が無い・自分の持ち物でない・印が無いなら None（強制停止を受けていないとみなす）。
    あるかを確かめられないときも None だが、失敗として知らせる。"""
    base = os.environ["TMPDIR"] if "TMPDIR" in os.environ else tempfile.gettempdir()
    if not base:
        return None
    state_dir = os.path.join(base, "dev-workflow-context-tripwire")
    mark = os.path.join(state_dir, "hard-stop-%s-%s.count" % (session_id, agent_id if is_child else "role"))
    try:
        st = os.lstat(state_dir)
        if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid():
            return None
        os.lstat(mark)
    except (FileNotFoundError, NotADirectoryError):
        return None
    except OSError as error:
        failed("強制停止のあとの報告の検査", "強制停止の印 %s を確かめられないので、報告の 1 行目を見ずに通す（%s）" % (mark, type(error).__name__))
        return None
    return mark


def report_check():
    """強制停止のあとの報告の 1 行目の検査。差し戻しの理由文か None を返す。通すときは印を消す。"""
    mark = hard_stop_mark()
    if mark is None:
        return None
    message = payload.get("last_assistant_message")
    if not isinstance(message, str):
        failed("強制停止のあとの報告の検査", "payload に last_assistant_message が無いので報告の 1 行目を見ない（Claude Code の版を確かめる）")
        forget(mark)
        return None
    first = next((line for line in message.splitlines() if line.strip()), "")
    head = "工程中断: "
    if first.startswith(head) and first[len(head):].strip():     # strip は Unicode の空白も落とす
        forget(mark)
        return None
    try:
        with os.fdopen(os.open(mark, os.O_RDWR | os.O_NOFOLLOW), "r+") as f:
            text = f.read().strip()
            if not re.fullmatch(r"[0-9]{1,3}", text):
                raise ValueError(text)
            n = int(text)
            if n < MAX_REPORT_BLOCKS:
                f.seek(0)
                f.truncate()
                f.write(str(n + 1))
    except (OSError, ValueError):
        failed("強制停止のあとの報告の検査", "差し戻しの回数のファイル %s を読み書きできないので、報告の 1 行目を見ずに通す" % mark)
        forget(mark)
        return None
    if n >= MAX_REPORT_BLOCKS:
        note("強制停止のあとの報告の 1 行目が「工程中断: <理由>」でないが、差し戻しが上限 %d 回に達したので停止を通す"
             % MAX_REPORT_BLOCKS)
        forget(mark)
        return None
    return REPORT_REASON.format(n=n + 1, max=MAX_REPORT_BLOCKS)


reason, tasks_exhausted = task_check()
if reason is None:
    reason = report_check()
    # 差し戻しのあいだは背景タスクの拒否回数を上限のまま残す（消すと 1/3 から拒否し直してしまう）
    if reason is None and tasks_exhausted:
        forget(counter)
finish(reason)
PY
if [ -z "$PY_SRC" ]; then
  # 本体を読めなかった（ヒアドキュメントの一時ファイルを作れない等）。空の本体を python3 に渡すと
  # rc=0・無出力で終わって黙って通すので、渡さずに stderr で知らせる。
  echo "subagent-stop-guard: 判定の本体を読めなかったため、判定していない" >&2
  exit 1
fi
# 終了コード 2 は停止を止めるので、失敗はどれも 1 にする
printf '%s' "$payload" | python3 -I -c "$PY_SRC" || exit 1
