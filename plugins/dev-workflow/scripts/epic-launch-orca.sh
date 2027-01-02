#!/usr/bin/env bash
# Orca の起動部品。エピックの子のワークツリーを作る・セッションを開く・指示を送る・閉じる・消す・
# Orca の画面へ状態を写す処理を、orca のコマンドで行う。epic-dispatch.sh が
# `bash <同じディレクトリ>/epic-launch-orca.sh <サブコマンド> <引数...>` で別のプロセスとして呼ぶ。
#
#   epic-launch-orca.sh available
#   epic-launch-orca.sh here
#   epic-launch-orca.sh prepare <親のワークツリー> <エピックの番号>
#   epic-launch-orca.sh list
#   epic-launch-orca.sh repos
#   epic-launch-orca.sh unregistered <clone>
#   epic-launch-orca.sh create <clone> <repo_id> <子の番号> <起点> <親のワークツリー>
#   epic-launch-orca.sh start <ワークツリー> <起動コマンド> <最初の指示> <子の呼び方>
#   epic-launch-orca.sh deliver <ワークツリー> <relaunch 0|1> <送る文> <起動コマンド> <起動し直しの指示>
#   epic-launch-orca.sh close <ワークツリー> <子の呼び方>
#   epic-launch-orca.sh remove <ワークツリー>
#     （環境変数 EPIC_LAUNCH_STDOUT_FD に開いている FD の番号があれば、orca worktree rm の通常の stdout をその FD へ
#     中継する。epic-dispatch.sh の reap は自分の stdout を FD 3 に保持して渡す。渡されない・開いていない FD の
#     ときは stderr へ回す。部品自身の stdout は成功時に空、失敗時に理由の語の 1 行）
#   epic-launch-orca.sh mirror <current|ワークツリー> <done|waiting|stopped|resumed|stopped-seen> <記録のパス>
#
# orca のコマンドを呼ぶのはこのスクリプトだけ。状態の記録は読み書きしない（記録・見張り・上限・片付けの前の
# 確認は epic-dispatch.sh）。stdout にはサブコマンドごとに決めた行だけを出し、orca の出力のうち切り出す前の
# epic-dispatch.sh が stderr に出していたもの（worktree set・worktree create・terminal create・send・wait・
# close の出力、閉じ直しのときの terminal list、worktree rm の stderr）と、失敗の理由・手で続けるための案内の文
# だけを stderr に出す。中で解釈するだけの JSON（worktree current・worktree list・repo list・閉じ直し以外の
# terminal list）はどこにも出さない。
# 待ち時間（EPIC_DISPATCH_READY_TIMEOUT_MS・EPIC_DISPATCH_SUBMIT_WAIT・EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT）は
# epic-dispatch.sh が検査して既定を当てた値を受け取り、ここでは検査し直さない。
# 知らないサブコマンドと引数の数の違いは、stderr に使い方を出して exit 2。
# サブコマンドと出力の契約の正本は openspec の dev-workflow-epic-state spec
# 「起動部品は epic-launch-<名前>.sh の 1 本ずつで、同じサブコマンドと出力の契約を持つ」。
set -uo pipefail
child_cli="${EPIC_DISPATCH_CHILD_CLI:-claude}"
# shellcheck source=plugins/dev-workflow/scripts/epic-launch-codex.sh
source "${BASH_SOURCE[0]%/*}/epic-launch-codex.sh"

usage() {
  cat >&2 <<'EOF'
usage:
  epic-launch-orca.sh available
  epic-launch-orca.sh here
  epic-launch-orca.sh prepare <parent worktree> <epic>
  epic-launch-orca.sh list
  epic-launch-orca.sh repos
  epic-launch-orca.sh unregistered <clone>
  epic-launch-orca.sh create <clone> <repo_id> <child number> <base> <parent worktree>
  epic-launch-orca.sh start <worktree> <start command> <first prompt> <child label>
  epic-launch-orca.sh deliver <worktree> <relaunch 0|1> <text> <start command> <relaunch prompt>
  epic-launch-orca.sh keepalive <worktree> <text>
  epic-launch-orca.sh close <worktree> <child label>
  epic-launch-orca.sh remove <worktree>
  epic-launch-orca.sh mirror <current|worktree> <done|waiting|stopped|resumed|stopped-seen> <state record>
EOF
  exit 2
}

# 引数の数を確かめる（<期待する数> <実際の数>）
argc() { [ "$2" -eq "$1" ] || usage; }

ready="${EPIC_DISPATCH_READY_TIMEOUT_MS:-60000}"
submit="${EPIC_DISPATCH_SUBMIT_WAIT:-30}"

# シェルに貼れる形の単一引用符で囲む
shq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# 指示が届かなかった子の送り直しのコマンドを stderr に出す（<handle> <prompt> [<retry id>]）
resend_hint() {
  local cmd
  cmd="orca terminal send --terminal $(shq "$1") --text $(shq "$2") --enter --wait-submit $submit --json"
  [ -n "${3-}" ] && cmd="$cmd --retry-request $3"
  {
    echo "the first prompt may not have reached terminal $1."
    echo "check the input line and whether a turn started before resending: orca terminal read --terminal $(shq "$1")"
    echo "resend: $cmd"
  } >&2
}

# 端末を作れなかった子の、端末の作り直しと最初の指示の送信のコマンドを stderr に出す
# （<子のパス> <起動コマンド> <prompt>）
recreate_hint() {
  {
    echo "no agent terminal was started in $1 (relaunching launch skips this child)."
    echo "check that no terminal is already running claude there before creating one: orca terminal list --worktree path:$1 --json"
    if [ -n "${EPIC_CODEX_RETRY:-}" ]; then
      echo "create: $EPIC_CODEX_RETRY"
    else
      echo "create: orca terminal create --worktree path:$1 --command $(shq "$2") --json"
      echo "then send: orca terminal send --terminal <handle from create> --text $(shq "$3") --enter --wait-submit $submit --json"
    fi
  } >&2
}

# send の出力にターンの開始（stages の turn_started）があるか
turn_started() {
  printf '%s' "$1" | jq -e '[.. | objects | .stages? | arrays | .[]] | index("turn_started") != null' >/dev/null 2>&1
}

# send の出力から再試行の ID を取り出す（無ければ空）
retry_id() {
  printf '%s' "$1" | jq -r 'first(.. | objects | (.retryRequestId // .retryRequest) | strings) // empty' 2>/dev/null
}

# 端末の一覧の JSON から子のセッションの端末を 1 つ選ぶ。Orca は子のワークツリーにシェルの端末
# （Terminal 1）も作るので、agentIdentity が claude の端末、それが無ければタイトルに Claude Code を
# 含む端末（Claude Code はタイトルを書き換えるので agentIdentity を先に見る）がちょうど 1 つのときだけ
# そのハンドルを stdout に出す。決められなければ何も出さない
pick_session_term() {
  if [ "$child_cli" = codex ]; then
    printf '%s' "$1" | jq -r '
      [.result.terminals[] | select(.agentIdentity == "codex")]
      | if length == 1 then .[0].handle // empty else empty end' 2>/dev/null
    return 0
  fi
  printf '%s' "$1" | jq -r '[.result.terminals[] | select(.agentIdentity == "claude")] as $a
    | (if ($a | length) > 0 then $a
       else [.result.terminals[] | select((.title // "") | tostring | contains("Claude Code"))] end)
    | [.[] | .handle // empty | strings | select(. != "")]
    | if length == 1 then .[0] else empty end' 2>/dev/null
  return 0
}

# 端末の一覧の JSON から子のセッションの端末を決める（deliver と keepalive が使う。shell_start は一覧だけで決める
# pick_session_term を使う）。一覧で決まらず端末がちょうど 1 つのときだけ、その画面を 1 回読み、下端に Claude Code の
# 入力枠（keepalive_screen_reason の resolve_frame と同じ形）があればその端末に決める。端末が 2 つ以上なら読まない。
# Claude Code は題名をセッション名に書き換え、agentIdentity が null になることがあるため（#1598）。
# 戻り値 0 = 決まった（stdout にハンドル）/ 1 = 決められない（入力枠が無い・source が screen でない画面を含む）/
# 2 = 画面の読み取りが失敗した・出力の形を読めない（keepalive は failed observe、deliver は ambiguous-terminal にする）
pick_session_term_screen() {
  local h one observed id
  h="$(pick_session_term "$1")"
  if [ -n "$h" ]; then printf '%s\n' "$h"; return 0; fi
  one="$(printf '%s' "$1" | jq -r '.result.terminals | if type == "array" and length == 1 then (.[0].handle // empty | strings) else empty end' 2>/dev/null)"
  [ -n "$one" ] || return 1
  if [ "$child_cli" = codex ] \
    && printf '%s' "$1" | jq -e '.result.terminals[0].agentIdentity | strings | length > 0' >/dev/null; then
    return 1
  fi
  observed="$(orca terminal read --terminal "$one" --screen --json)" || return 2
  if [ "$child_cli" = codex ]; then
    id="$(printf '%s' "$observed" | codex_check orca)" || return 2
    case "$id" in
      ready|'skipped input-not-empty'|'skipped busy'|'skipped dialog') printf '%s\n' "$one"; return 0 ;;
      'skipped unknown-state') return 1 ;;
      *) return 2 ;;
    esac
  fi
  id="$(keepalive_screen_reason "$observed" orca identify)" || return 2
  case "$id" in
    claude) printf '%s\n' "$one"; return 0 ;;
    unknown) return 1 ;;
    *) return 2 ;;
  esac
}

# Classify observed foreground input. An unknown display never authorizes a send.
# A background shell alone does not make the foreground busy.
keepalive_screen_reason() {
  SCREEN="$1" python3 - "$2" "${3-}" <<'PYCODE'
import json, os, re, sys
raw = os.environ["SCREEN"]
mode = sys.argv[1]
after_send = sys.argv[2] == "after-send"
# identify: only report whether the Claude Code input frame is at the bottom
# (claude / unknown; unreadable when the observation shape is broken).
identify = sys.argv[2] == "identify"
bg_allowed = mode == "orca" and not after_send and os.environ.get("EPIC_DISPATCH_KEEPALIVE_BACKGROUND_WAIT") == "1"
if mode == "orca":
    try:
        d = json.loads(raw)["result"]["terminal"]
        if not isinstance(d, dict) or not isinstance(d.get("tail"), list) or not all(isinstance(x, str) for x in d["tail"]):
            raise ValueError()
        draft = d.get("draft", "")
        if not isinstance(draft, str):
            raise ValueError()
        if d.get("source") != "screen":
            print("unknown" if identify else "skipped unknown-state"); sys.exit()
        raw = "\n".join(d["tail"])
    except (ValueError, KeyError, TypeError):
        if identify:
            print("unreadable"); sys.exit()
        print("failed observe shape: expected result.terminal object, tail string[], optional draft string", file=sys.stderr)
        print("failed observe"); sys.exit()
else:
    draft = ""
ansi = r"\x1b\[[0-?]*[ -/]*[@-~]"
plain = re.sub(ansi, "", raw)
lines = [s for s in plain.splitlines() if s.strip()]
screen = "\n".join(lines)
busy = bool(re.search(r"[^\w\s].*(?:…|\.\.\.).*\([^\n]*\d+(?:s|m).*·", screen) or "esc to interrupt" in screen.lower())
rows = [(s, re.sub(ansi, "", s)) for s in raw.splitlines()]
def resolve_frame():
    # Resolve the frame before inspecting input. Never choose a later prompt,
    # border or footer from the body: multiple possible openers are ambiguous.
    # Keep the complete observation so long input/busy/dialog evidence survives.
    visible = [i for i, (_, p) in enumerate(rows) if p.strip()]
    footer = r"\s*(?:\? for shortcuts|.*\(shift\+tab to cycle\).*|.*manual mode on.*)\s*"
    bypass_footer = r"\s*⏵⏵ bypass permissions on(?: \(shift\+tab to cycle\))?(?:\s*·[^\n]+)?\s*"
    border = r"\s*[─━]+\s*"
    openers = [i for i in range(len(rows) - 1)
               if re.fullmatch(border, rows[i][1])
               and re.match(r"^\s*❯(?:\s|$)", rows[i + 1][1])]
    # The measured agent panel follows the footer: main, then named agent rows.
    # Strip only this known suffix. Unknown/wrapped panels and stale shell rows
    # stay visible, so they cannot turn an old Claude frame into ready.
    footers = [n for n, i in enumerate(visible)
               if re.fullmatch(bypass_footer, rows[i][1])]
    if len(footers) == 1:
        n = footers[0]
        panel = [rows[i][1] for i in visible[n + 1:]]
        if (len(panel) >= 2 and re.fullmatch(r"\s*⏺ main\s*", panel[0])
                and all(re.fullmatch(r"\s*◯ \S+\s{2,}\S.*", p) for p in panel[1:])):
            visible = visible[:n + 1]
    # Only the measured bypass footer permits intervening custom statuslines.
    bypass = bool(visible and re.fullmatch(bypass_footer, rows[visible[-1]][1]))
    borders = [i for i in visible[:-1] if re.fullmatch(border, rows[i][1])]
    lower = borders[-1] if bypass and borders else (visible[-2] if len(visible) >= 2 else -1)
    if (len(openers) != 1 or len(visible) < 4
            or not (bypass or re.fullmatch(footer, rows[visible[-1]][1]))
            or lower < 0 or not re.fullmatch(border, rows[lower][1])
            or openers[0] + 1 >= lower):
        return None
    return openers[0], lower

# Waiting on agents is busy, but is not proof of a new foreground turn after send.
# A stale wait line in history is released only by a later known foreground
# completion line; between that line and the input frame only blanks and the
# measured recap are allowed. Needs a resolved frame, else no wait is judged.
wait_re = r"\s*[✻✽✶✢✳✺]\s+Waiting for \d+ background agents?(?: to finish)?\s*"
done_re = (r"\s*[✻✽✶✢✳✺]\s+(?:Worked|Churned|Brewed|Sautéed|Cogitated|Baked|Cooked|Crunched)"
           r" for (?:\d+[hms]\s*)+ · done \d{1,2}:\d{2} [AP]M(?: · \d+ shells? still running)?\s*")
recap_re = r"\s*※ recap: .* \(turn off recaps in /config\)\s*"
def wait_state(frame):
    if frame is None:
        return "none"
    top = frame[0]
    waits = [i for i, (_, p) in enumerate(rows) if re.fullmatch(wait_re, p)]
    if not waits:
        return "none"
    last = waits[-1]
    if last >= top:
        return "busy"
    dones = [i for i in range(last + 1, top) if re.fullmatch(done_re, rows[i][1])]
    if not dones:
        # #1777: dispatch が検査済みの作業待ちの一呼び出しだけに渡す許可。最後の待機行が入力枠より前にあり、
        # その間が空行と recap だけのときに限り、待機行による busy を外す（前景・dialog・入力の検査は省かない）
        if (bg_allowed and all(not rows[i][1].strip() or re.fullmatch(recap_re, rows[i][1])
                               for i in range(last + 1, top))):
            return "none"
        return "busy"
    if all(not rows[i][1].strip() or re.fullmatch(recap_re, rows[i][1])
           for i in range(dones[-1] + 1, top)):
        return "released"
    return "unknown"
frame = resolve_frame()
if identify:
    print("claude" if frame is not None else "unknown"); sys.exit()
# History release authorizes only pre-send readiness. After send, delivery
# requires foreground execution and independently checked frame/draft emptiness.
wait = "none" if after_send else wait_state(frame)
footer_seen = re.search(r"\? for shortcuts|\(shift\+tab to cycle\)|manual mode on|⏵⏵ bypass permissions on", screen)
if re.search(r"Enter to (?:select|confirm)|Esc to cancel|Do you want to ", screen, re.I):
    print("skipped dialog")
elif (busy or wait == "busy") and not after_send:
    print("skipped busy")
elif draft:
    print("skipped input-not-empty")
elif not footer_seen or frame is None or wait == "unknown":
    print("skipped unknown-state")
else:
    region = rows[frame[0] + 1:frame[1]]
    candidate = "\n".join(s.replace("❯", "", 1) if i == 0 else s
                          for i, (s, _) in enumerate(region))
    # Track SGR dim across line wraps. A reset ends the suggestion; normal
    # characters after it are human input even when the first line was dim.
    dim = False
    nonempty = False
    for token in re.split("(" + ansi + ")", candidate):
        if re.fullmatch(ansi, token):
            if token.endswith("m"):
                for code in token[2:-1].split(";"):
                    if code in ("", "0", "22"):
                        dim = False
                    elif code == "2" and token == "\x1b[2m":
                        dim = True
        elif token.strip() and not (mode == "tmux" and dim):
            nonempty = True
    print("skipped input-not-empty" if nonempty else
          ("busy-empty" if after_send and busy else "ready"))
PYCODE
}

# keepalive observes twice and sends once to an existing session only. No create,
# close, relaunch, wait-for-idle, input clearing or retry is permitted here.
# stdout: sent/skipped <reason> (0), failed <reason> (1); arity error: usage (2).
orca_codex_reason() {
  local screen
  screen="$(orca terminal read --terminal "$1" --screen --json)" || return 1
  printf '%s' "$screen" | codex_check orca
}

orca_codex_ready() {
  local i tries=$((ready / 1000))
  [ "$tries" -ge 1 ] || tries=1
  for (( i = 0; i < tries; i++ )); do
    [ "$(orca_codex_reason "$1")" = ready ] && return 0
    sleep 1
  done
  return 1
}

orca_codex_send() {
  local wt="$1" handle="$2" text="$3" identity since now recovery=orca
  local wait_submit=()
  if [ "${4:-}" = keepalive ]; then wait_submit=(--wait-submit "$submit"); recovery=none; fi
  [ -n "${EPIC_CODEX_ATTEMPT:-}" ] || [ -z "${EPIC_CODEX_HANDLE:-}" ] || \
    [ "$handle" = "$EPIC_CODEX_HANDLE" ] || return 1
  identity="$(codex_check foreground "$wt" orca "$handle")" && since="$(codex_send_time)" || return 1
  [ "$(orca_codex_reason "$handle")" = ready ] || return 1
  if [ "$recovery" = none ] && [ -n "${EPIC_CODEX_KEEPALIVE_DEADLINE:-}" ]; then
    now="$(date +%s)" && [ "$now" -lt "$EPIC_CODEX_KEEPALIVE_DEADLINE" ] || return 3
  fi
  # The send receipt is distinct from submission in the active rollout.
  orca terminal send --terminal "$handle" --text "$text" --enter ${wait_submit[@]+"${wait_submit[@]}"} --json >&2 || return 1
  codex_confirm "$recovery" "$wt" orca "$handle" "$since" "$text" "$identity"
}

cmd_keepalive() {
  argc 2 "$#"
  local terms count handle observed reason sent rc i after pick=0
  if ! terms="$(orca terminal list --worktree "path:$1" --json)" \
    || ! count="$(printf '%s' "$terms" | jq -e '.result.terminals | if type == "array" and all(.[]; type == "object" and (.handle | type) == "string" and .handle != "") then length else error("terminals") end' 2>/dev/null)"; then
    echo 'failed terminal-list'; return 1
  fi
  [ "$count" -gt 0 ] || { echo 'skipped no-terminal'; return 0; }
  handle="$(pick_session_term_screen "$terms")" || pick=$?
  [ "$pick" -ne 2 ] || { echo 'failed observe'; return 1; }
  [ -n "$handle" ] || { echo 'skipped ambiguous-terminal'; return 0; }
  for (( i = 0; i < 2; i++ )); do
    observed="$(orca terminal read --terminal "$handle" --screen --json)" || { echo 'failed observe'; return 1; }
    if [ "$child_cli" = codex ]; then
      reason="$(printf '%s' "$observed" | codex_check orca)"
    else
      reason="$(keepalive_screen_reason "$observed" orca)"
    fi || { echo 'failed observe'; return 1; }
    case "$reason" in
      ready) ;;
      failed*) echo "$reason"; return 1 ;;
      skipped*) echo "$reason"; return 0 ;;
      *) echo 'failed observe'; return 1 ;;
    esac
  done
  if [ "$child_cli" = codex ]; then
    orca_codex_send "$1" "$handle" "$2" keepalive; rc=$?
    case "$rc" in
      0) echo sent; return 0 ;;
      3) echo 'skipped out-of-window'; return 0 ;;
      *) echo 'failed send'; return 1 ;;
    esac
  fi
  sent="$(orca terminal send --terminal "$handle" --text "$2" --enter --wait-submit "$submit" --json)"; rc=$?
  printf '%s\n' "$sent" >&2
  [ "$rc" -eq 0 ] || { echo 'failed send'; return 1; }
  if turn_started "$sent"; then echo sent; return 0; fi
  # Some providers report unsupported while the input reaches Claude. Reobserve
  # for a new foreground spinner and independently prove the entire input frame
  # and optional draft empty; never resend the input.
  if after="$(orca terminal read --terminal "$handle" --screen --json)" \
    && [ "$(keepalive_screen_reason "$after" orca after-send)" = 'busy-empty' ]; then
    echo sent; return 0
  fi
  echo 'failed send'; return 1
}

# 子のワークツリーに worktree create が作った空のシェルの端末がちょうど 1 つあれば、そこへ起動
# コマンドを打ち込み、端末が Claude Code になる（agentIdentity か タイトル）まで待つ（<子のパス> <起動コマンド>）。
# 戻り値 0 = 起動した（SHELL_HANDLE にハンドル）/ 1 = 端末が 0 個（呼び出し側が terminal create で作る）/
# 3 = 失敗（理由と手で続けるコマンドを stderr に出した。端末を増やすと二重になるので作らない）
SHELL_HANDLE=""
shell_start() {
  local terms cnt h out tries i cli_name="Claude Code"
  [ "$child_cli" != codex ] || cli_name=Codex
  SHELL_HANDLE=""
  if ! terms="$(orca terminal list --worktree "path:$1" --json)" \
    || ! cnt="$(printf '%s' "$terms" | jq -e '.result.terminals | if type == "array" then length else error("x") end' 2>/dev/null)"; then
    echo "orca terminal list --worktree path:$1 --json is not readable" >&2
    echo "check the terminals before creating one: orca terminal list --worktree path:$1 --json" >&2
    return 3
  fi
  [ "$cnt" -eq 0 ] && return 1
  h="$(printf '%s' "$terms" | jq -r '.result.terminals | select(length == 1) | .[0].handle // empty' 2>/dev/null)"
  if [ -z "$h" ]; then
    echo "terminals in $1: $cnt (expected the one empty shell from worktree create); not starting a second one" >&2
    echo "check: orca terminal list --worktree path:$1 --json" >&2
    return 3
  fi
  if ! out="$(orca terminal send --terminal "$h" --text "$2" --enter --json)"; then
    printf '%s\n' "$out" >&2
    if [ -n "${EPIC_CODEX_RETRY:-}" ]; then
      echo "could not type the start command into terminal $h." >&2
      recreate_hint "$1" "$2" ""
    else
      echo "could not type the start command into terminal $h. type it by hand: $2" >&2
    fi
    return 3
  fi
  tries=$(( ready / 1000 )); [ "$tries" -ge 1 ] || tries=1
  for (( i = 0; i < tries; i++ )); do
    if terms="$(orca terminal list --worktree "path:$1" --json)"; then
      cnt="$(printf '%s' "$terms" | jq -r '.result.terminals | if type == "array" then length else empty end' 2>/dev/null)"
      if [ -n "$cnt" ] && [ "$cnt" -ge 2 ]; then
        echo "terminals in $1: $cnt after typing the start command (expected 1); not sending the prompt" >&2
        echo "check: orca terminal list --worktree path:$1 --json" >&2
        return 3
      fi
      if [ "$(pick_session_term "$terms")" = "$h" ] \
        || { [ "$child_cli" = codex ] && [ "$(orca_codex_reason "$h")" = ready ]; }; then
        SHELL_HANDLE="$h"; return 0
      fi
    fi
    sleep 1
  done
  echo "terminal $h did not become $cli_name within ${tries}s. check: orca terminal read --terminal $(shq "$h")" >&2
  return 3
}

# 部品が使えるか（orca が PATH にあるか）
cmd_available() {
  argc 0 "$#"
  command -v orca >/dev/null 2>&1 || { echo "orca is not on PATH" >&2; exit 1; }
}

# 今のワークツリーが Orca 管理か。管理下の判定は orca worktree current --json の exit だけで決め、
# 識別子は読めなければ空にする（jq が無くても管理下なら exit 0）
cmd_here() {
  argc 0 "$#"
  local current rid="" wid=""
  command -v orca >/dev/null 2>&1 || { echo "not in an Orca-managed worktree" >&2; exit 1; }
  current="$(orca worktree current --json)" || { echo "not in an Orca-managed worktree" >&2; exit 1; }
  if command -v jq >/dev/null 2>&1; then
    rid="$(printf '%s' "$current" | jq -r '.result.worktree.repoId // empty' 2>/dev/null)" || rid=""
    wid="$(printf '%s' "$current" | jq -r '.result.worktree.id // empty' 2>/dev/null)" || wid=""
    jq -cn --arg r "$rid" --arg w "$wid" '{repo_id: $r, worktree_id: $w}'
  else
    printf '%s\n' '{"repo_id":"","worktree_id":""}'
  fi
}

# 親のワークツリーをエピックに紐づける
cmd_prepare() {
  argc 2 "$#"
  orca worktree set --worktree "path:$1" --issue "$2" >&2 \
    || { echo "orca worktree set failed" >&2; exit 1; }
}

# Orca が知っている子のワークツリーを 1 行 1 件の JSON で出す（archive 済みは出さない。Orca の印を記録の語に読み替える）
cmd_list() {
  argc 0 "$#"
  local list rows
  list="$(orca worktree list --json)" || { echo "orca worktree list failed" >&2; exit 1; }
  printf '%s' "$list" | jq -e '.result.worktrees | type == "array"' >/dev/null 2>&1 \
    || { echo "orca worktree list --json is not readable" >&2; exit 1; }
  rows="$(printf '%s' "$list" | jq -c '.result.worktrees
    | .[] | objects | select(.isArchived != true)
    | {repo_id: (.repoId // "" | tostring), issue: (.linkedIssue // "" | tostring),
       path: (.path // "" | tostring), branch: (.branch // "" | tostring | sub("^refs/heads/"; "")),
       parent_id: (.parentWorktreeId // "" | tostring),
       status: (.workspaceStatus // "" | if . == "completed" then "done" elif . == "in-review" then "waiting" else "running" end),
       stop: (.comment // "" | if . == "epic-stopped" then "stopped" elif . == "epic-stopped-seen" then "stopped-seen"
         elif . == "epic-resumed" then "resumed" else "" end)}' 2>/dev/null)" \
    || { echo "orca worktree list --json is not readable" >&2; exit 1; }
  [ -z "$rows" ] || printf '%s\n' "$rows"
}

# Orca に登録された clone を 1 行 1 件の JSON {"id","path"} で出す（読めなければ何も出さず exit 1）
cmd_repos() {
  argc 0 "$#"
  local out rows
  out="$(orca repo list --json 2>/dev/null)" || exit 1
  printf '%s' "$out" | jq -e '.result.repos | type == "array"' >/dev/null 2>&1 || exit 1
  rows="$(printf '%s' "$out" | jq -c '.result.repos
    | .[] | objects | {id: (.id // "" | tostring),
       path: (.path // "" | tostring | if . == "/" then . else rtrimstr("/") end)}' 2>/dev/null)" || exit 1
  [ -z "$rows" ] || printf '%s\n' "$rows"
}

# clone が Orca に登録されていないときの理由の語と、登録の仕方
cmd_unregistered() {
  argc 1 "$#"
  echo "$1 is not registered in Orca. Add it (launch does not add repositories): orca repo add --path $1" >&2
  echo not-in-orca
}

# 子のワークツリーを作る（repo_id が空なら親と同じリポジトリ。clone は使わない）
cmd_create() {
  argc 5 "$#"
  local rid="$2" num="$3" base="$4" parent="$5" out rc path branch
  if [ -n "$rid" ]; then
    out="$(orca worktree create --repo "id:$rid" --name "issue-$num" --issue "$num" --base-branch "origin/$base" \
      --parent-worktree "path:$parent" --json)"
    rc=$?
  else
    out="$(orca worktree create --name "issue-$num" --issue "$num" --base-branch "origin/$base" \
      --parent-worktree "path:$parent" --json)"
    rc=$?
  fi
  printf '%s\n' "$out" >&2
  [ "$rc" -eq 0 ] || exit 1
  path="$(printf '%s' "$out" | jq -r '.result.worktree.path // empty' 2>/dev/null)"
  [ -n "$path" ] || exit 2
  branch="$(printf '%s' "$out" | jq -r '.result.worktree.branch // empty' 2>/dev/null)"
  jq -cn --arg p "$path" --arg b "${branch#refs/heads/}" '{path: $p, branch: $b}'
}

# 子のワークツリーでセッションを起動して最初の指示を送る。worktree create が作った空のシェルの端末が
# あればそこで起動し（端末が 2 つになると deliver が ambiguous-terminal で止まる）、0 個なら端末を作る
cmd_start() {
  argc 4 "$#"
  local child="$1" agent_cmd="$2" prompt="$3" label="$4" handle="" shell_rc=0 stage="" out rc sent
  [ "$child_cli" = codex ] || agent_cmd+=" --prompt-suggestions false"
  # 起動コマンドを送る前にプラグインを更新する（失敗しても起動は続ける）
  bash "${BASH_SOURCE[0]%/*}/epic-plugin-update.sh" || true
  shell_start "$child" "$agent_cmd" || shell_rc=$?
  if [ "$shell_rc" -eq 0 ]; then
    handle="$SHELL_HANDLE"
  elif [ "$shell_rc" -eq 3 ]; then
    stage=terminal
  else
    out="$(orca terminal create --worktree "path:$child" --command "$agent_cmd" --json)"
    rc=$?
    printf '%s\n' "$out" >&2
    [ "$rc" -eq 0 ] && handle="$(printf '%s' "$out" | jq -r '.result.terminal.handle // empty' 2>/dev/null)"
    if [ -z "$handle" ]; then
      echo "no terminal handle for #$label from orca terminal create --json" >&2
      recreate_hint "$child" "$agent_cmd" "$prompt"
      stage=terminal
    fi
  fi
  if [ -z "$stage" ] && [ "$child_cli" = codex ]; then
    if ! orca_codex_ready "$handle"; then
      stage=ready
    elif orca_codex_send "$child" "$handle" "$prompt"; then
      echo "started $handle"; exit 0
    else
      stage=send
    fi
    resend_hint "$handle" "$prompt"
  fi
  if [ -z "$stage" ] && ! orca terminal wait --terminal "$handle" --for tui-idle --timeout-ms "$ready" --json >&2; then
    resend_hint "$handle" "$prompt"
    stage=ready
  fi
  if [ -z "$stage" ]; then
    sent="$(orca terminal send --terminal "$handle" --text "$prompt" --enter --wait-submit "$submit" --json)"
    rc=$?
    printf '%s\n' "$sent" >&2
    if [ "$rc" -eq 0 ] && turn_started "$sent"; then
      echo "started $handle"; exit 0
    fi
    resend_hint "$handle" "$prompt" "$(retry_id "$sent")"
    stage=send
  fi
  echo "failed $stage${handle:+ $handle}"
  exit 1
}

# 子のセッションに文を届ける。端末の一覧は 1 回だけ読み、送るか、閉じて起動し直すかをその場で決める
cmd_deliver() {
  argc 5 "$#"
  local path="$1" relaunch="$2" msg="$3" agent_cmd="$4" prompt="$5" terms tcount handle out rc sent
  [ "$child_cli" = codex ] || agent_cmd+=" --prompt-suggestions false"
  if ! terms="$(orca terminal list --worktree "path:$path" --json)" \
    || ! tcount="$(printf '%s' "$terms" \
      | jq -e '.result.terminals | if type == "array" then length else error("terminals is not an array") end' 2>/dev/null)"; then
    # terminals が欠落・null・配列以外なら 0 個と数えない（0 個として作り直すと、動いている子が二重に起動する）
    echo "orca terminal list --worktree path:$path --json is not readable" >&2
    echo "failed terminal-list"; exit 1
  fi
  # 端末があれば、子のセッションの端末（Claude Code の端末 1 つ）に送る
  # （止まっている子の入力欄に打ち込み、ターンの開始まで確かめる）。Orca は子のワークツリーにシェルの
  # 端末も作るので、端末の数では決めない。決められなければ送らない（シェルの端末だけのときも、
  # それが子のセッションでないと一覧から言い切れないので起動し直さない。主の判断で relaunch 1 を使う）。
  # 一覧で決まらず端末がちょうど 1 つなら、その画面を 1 回読み、下端に入力枠があればそこに送る
  # （読めない・入力枠が無いときは決められないのと同じ扱い）
  if [ "$relaunch" = 0 ] && [ "$tcount" -gt 0 ]; then
    handle="$(pick_session_term_screen "$terms")" || handle=""
    if [ -z "$handle" ]; then
      echo "terminals in $path: $tcount, but not exactly one is Claude Code (cannot tell which one runs the child session; use reply --relaunch to start it over)" >&2
      echo "failed ambiguous-terminal"; exit 1
    fi
    if [ "$child_cli" = codex ]; then
      if [ "$(orca_codex_reason "$handle")" = ready ] && orca_codex_send "$path" "$handle" "$msg"; then
        echo sent; exit 0
      fi
      resend_hint "$handle" "$msg"
      echo "failed send"; exit 1
    fi
    sent="$(orca terminal send --terminal "$handle" --text "$msg" --enter --wait-submit "$submit" --json)"
    rc=$?
    printf '%s\n' "$sent" >&2
    if [ "$rc" -eq 0 ] && turn_started "$sent"; then
      echo sent; exit 0
    fi
    resend_hint "$handle" "$msg" "$(retry_id "$sent")"
    echo "failed send"; exit 1
  fi
  if [ "$child_cli" = codex ] && [ -n "${EPIC_CODEX_THREAD:-}" ] && [ -z "${EPIC_CODEX_ATTEMPT:-}" ]; then
    echo "failed no-terminal"; exit 1
  fi
  # 端末が無いか relaunch 1: 古いセッションを残したまま二重に起動しないよう、先に全部閉じてから作る
  bash "${BASH_SOURCE[0]%/*}/epic-plugin-update.sh" || true
  if [ "$tcount" -gt 0 ]; then
    orca terminal close --worktree "path:$path" --all --json >&2 || { echo "failed close"; exit 1; }
  fi
  out="$(orca terminal create --worktree "path:$path" --command "$agent_cmd" --json)"
  rc=$?
  printf '%s\n' "$out" >&2
  handle=""
  [ "$rc" -eq 0 ] && handle="$(printf '%s' "$out" | jq -r '.result.terminal.handle // empty' 2>/dev/null)"
  if [ -z "$handle" ]; then
    recreate_hint "$path" "$agent_cmd" "$prompt"
    echo "failed create"; exit 1
  fi
  if [ "$child_cli" = codex ]; then
    if ! orca_codex_ready "$handle"; then
      resend_hint "$handle" "$prompt"
      echo "failed ready${EPIC_CODEX_ATTEMPT:+ $handle}"; exit 1
    fi
    if orca_codex_send "$path" "$handle" "$prompt"; then
      echo "relaunched $handle"; exit 0
    fi
    resend_hint "$handle" "$prompt"
    echo "failed send${EPIC_CODEX_ATTEMPT:+ $handle}"; exit 1
  fi
  if ! orca terminal wait --terminal "$handle" --for tui-idle --timeout-ms "$ready" --json >&2; then
    resend_hint "$handle" "$prompt"
    echo "failed ready"; exit 1
  fi
  sent="$(orca terminal send --terminal "$handle" --text "$prompt" --enter --wait-submit "$submit" --json)"
  rc=$?
  printf '%s\n' "$sent" >&2
  if [ "$rc" -eq 0 ] && turn_started "$sent"; then
    echo "relaunched $handle"; exit 0
  fi
  resend_hint "$handle" "$prompt" "$(retry_id "$sent")"
  echo "failed send"; exit 1
}

# 子のワークツリーの端末をすべて閉じる。閉じが失敗したら（子のターンが終わっておらず terminal_close_incomplete に
# なることがある）、原因の手がかりに端末の一覧を stderr に出し、待ってから 1 回だけ閉じ直す
cmd_close() {
  argc 2 "$#"
  local path="$1" cw="${EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT:-10}"
  orca terminal close --worktree "path:$path" --all >&2 && exit 0
  echo "terminal close was incomplete for #$2; listing terminals, waiting ${cw}s and retrying once" >&2
  orca terminal list --worktree "path:$path" --json >&2 || true
  sleep "$cw"
  orca terminal close --worktree "path:$path" --all >&2 || exit 1
}

# 子のワークツリーを消す。--force は付けない（未コミットの変更があれば rm が止まる）。
# 端末の片付けの失敗（stderr に terminal sweep failed）は別の理由で返す。再試行もしない
cmd_remove() {
  argc 1 "$#"
  local rmerr relay=2
  # rm の通常の stdout は部品の stdout に混ぜず、epic-dispatch.sh が EPIC_LAUNCH_STDOUT_FD で渡した FD
  # （reap の stdout を保持したもの）へ中継する。渡されない・開いていない FD なら stderr へ回す
  case "${EPIC_LAUNCH_STDOUT_FD:-}" in
    ''|*[!0-9]*) ;;
    *) { : >&"$EPIC_LAUNCH_STDOUT_FD"; } 2>/dev/null && relay="$EPIC_LAUNCH_STDOUT_FD" ;;
  esac
  rmerr="$(mktemp)" || { echo rm-failed; exit 1; }
  if ! { orca worktree rm --worktree "path:$1" 2>"$rmerr"; } >&"$relay"; then
    cat "$rmerr" >&2
    if grep -qF -- 'terminal sweep failed' "$rmerr"; then
      echo rm-failed-terminal-sweep
    else
      echo rm-failed
    fi
    rm -f "$rmerr"; exit 1
  fi
  cat "$rmerr" >&2; rm -f "$rmerr"
}

# 記録の状態を Orca の画面の印へ写す。写せなくても成功扱いで、stderr に出す。orca が無ければ何もしない
cmd_mirror() {
  argc 3 "$#"
  local wt rec="$3"
  local -a args
  case "$2" in
    done) args=(--workspace-status completed) ;;
    waiting) args=(--workspace-status in-review) ;;
    stopped) args=(--comment epic-stopped) ;;
    resumed) args=(--comment epic-resumed) ;;
    stopped-seen) args=(--comment epic-stopped-seen) ;;
    *) usage ;;
  esac
  case "$1" in current) wt=current ;; *) wt="path:$1" ;; esac
  command -v orca >/dev/null 2>&1 || exit 0
  orca worktree set --worktree "$wt" "${args[@]}" >&2 \
    || echo "could not mirror the state to Orca (orca worktree set --worktree $wt ${args[*]}); the state record is still written: $rec" >&2
  exit 0
}

[ "$#" -ge 1 ] || usage
sub="$1"; shift
case "$sub" in
  available) cmd_available "$@" ;;
  here) cmd_here "$@" ;;
  prepare) cmd_prepare "$@" ;;
  list) cmd_list "$@" ;;
  repos) cmd_repos "$@" ;;
  unregistered) cmd_unregistered "$@" ;;
  create) cmd_create "$@" ;;
  start) cmd_start "$@" ;;
  deliver) cmd_deliver "$@" ;;
  keepalive) cmd_keepalive "$@" ;;
  close) cmd_close "$@" ;;
  remove) cmd_remove "$@" ;;
  mirror) cmd_mirror "$@" ;;
  *) usage ;;
esac
