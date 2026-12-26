#!/usr/bin/env bash
# tmux の起動部品。エピックの子のワークツリーを作る・tmux のウィンドウに Claude Code のセッションを開く・指示を送る・
# 閉じる・消す処理を、tmux と git のコマンドだけで行う。epic-dispatch.sh が
# `bash <同じディレクトリ>/epic-launch-tmux.sh <サブコマンド> <引数...>` で別のプロセスとして呼ぶ。
#
#   epic-launch-tmux.sh available
#   epic-launch-tmux.sh here
#   epic-launch-tmux.sh prepare <親のワークツリー> <エピックの番号>
#   epic-launch-tmux.sh list
#   epic-launch-tmux.sh repos
#   epic-launch-tmux.sh unregistered <clone>
#   epic-launch-tmux.sh create <clone> <repo_id> <子の番号> <起点> <親のワークツリー>
#   epic-launch-tmux.sh start <ワークツリー> <起動コマンド> <最初の指示> <子の呼び方>
#   epic-launch-tmux.sh deliver <ワークツリー> <relaunch 0|1> <送る文> <起動コマンド> <起動し直しの指示>
#   epic-launch-tmux.sh close <ワークツリー> <子の呼び方>
#   epic-launch-tmux.sh remove <ワークツリー>
#   epic-launch-tmux.sh mirror <current|ワークツリー> <done|waiting|stopped|resumed|stopped-seen> <記録のパス>
#
# orca は呼ばない。状態の記録は読み書きしない（記録は epic-dispatch.sh が持ち、この部品は子を知らない）。
# 親が tmux で常駐していること（TMUX が空でなく tmux が PATH にある）が前提。
# ワークツリーは <リポジトリ>/.claude/worktrees/issue-<N>、ブランチは worktree-issue-<N>（worktree プラグインの
# 置き場と名前の決まりに合わせる）。待ち時間（EPIC_DISPATCH_READY_TIMEOUT_MS・EPIC_DISPATCH_SUBMIT_WAIT・
# EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT）は epic-dispatch.sh が検査して既定を当てた値を受け取る。
# サブコマンドと出力の契約の正本は openspec の dev-workflow-epic-state spec
# 「起動部品は epic-launch-<名前>.sh の 1 本ずつで…」と「tmux の部品は…」。
set -uo pipefail
child_cli="${EPIC_DISPATCH_CHILD_CLI:-claude}"
# shellcheck source=plugins/dev-workflow/scripts/epic-launch-codex.sh
source "${BASH_SOURCE[0]%/*}/epic-launch-codex.sh"

# Claude Code が入力待ちのとき、ペインの画面の最下部に出ている文字列（grep -E の式）。Claude Code の版で変わりうるので
# ここ 1 か所に置く。変わると start は failed ready になり、黙って誤送信しない
# 実機で確かめた画面（Claude Code 2.1.305）: 既定の画面は「? for shortcuts」、状態行を持つ環境では「<モード> on (shift+tab to cycle)」。
# 2.1.332 の既定のモードの画面は「⏸ manual mode on」で、上の 2 つはどちらも出ない（#1829 の実機確認）。
# bypass 付きの子は、状態行に shell や agents の表示が付くと「⏵⏵ bypass permissions on · 1 shell · ← 3 agents」のように
# (shift+tab to cycle) が出ないので、行頭のこの印でも入力待ちと見る
READY_PATTERN='\? for shortcuts|\(shift\+tab to cycle\)|manual mode on|^[[:space:]]*⏵⏵ bypass permissions on'
# 許可・選択・信頼の確認画面が出ているときの文字列（grep -E の式）。最下部にこれが出ている間は何も送らない。
# 実機で確かめた画面（2.1.305）: フォルダの信頼の確認は「Enter to confirm · Esc to cancel」と選択肢の行、許可の確認は
# 「Do you want to ...?」と番号付きの選択肢の行。版で文言が変わると見逃すので、変わったら送らずに止まる側（READY_PATTERN が当たらない）に倒れる
DIALOG_PATTERN='Enter to confirm|Enter to select|Esc to cancel|Do you want to |^[[:space:]]*(❯ )?[0-9]+\. (Yes|No)\b'
# 画面の最下部として読む行数（空行を除いた末尾の行数。入力欄と状態行が入る長さ）
SCREEN_TAIL_LINES=12
# ペインの前面がこれらのコマンドなら、Claude Code ではなくシェル（指示を送るとシェルコマンドとして実行される）
SHELL_COMMANDS=' sh bash zsh fish dash ksh tcsh csh '

usage() {
  cat >&2 <<'EOF'
usage:
  epic-launch-tmux.sh available
  epic-launch-tmux.sh here
  epic-launch-tmux.sh prepare <parent worktree> <epic>
  epic-launch-tmux.sh list
  epic-launch-tmux.sh repos
  epic-launch-tmux.sh unregistered <clone>
  epic-launch-tmux.sh create <clone> <repo_id> <child number> <base> <parent worktree>
  epic-launch-tmux.sh start <worktree> <start command> <first prompt> <child label>
  epic-launch-tmux.sh deliver <worktree> <relaunch 0|1> <text> <start command> <relaunch prompt>
  epic-launch-tmux.sh keepalive <worktree> <text>
  epic-launch-tmux.sh close <worktree> <child label>
  epic-launch-tmux.sh remove <worktree>
  epic-launch-tmux.sh mirror <current|worktree> <done|waiting|stopped|resumed|stopped-seen> <state record>
EOF
  exit 2
}

# 引数の数を確かめる（<期待する数> <実際の数>）
argc() { [ "$2" -eq "$1" ] || usage; }

ready="${EPIC_DISPATCH_READY_TIMEOUT_MS:-60000}"
submit="${EPIC_DISPATCH_SUBMIT_WAIT:-30}"
close_wait="${EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT:-2}"

TAB=$'\t'
is_available() { command -v tmux >/dev/null 2>&1 && [ -n "${TMUX-}" ]; }

# 子のワークツリーのペインの一覧（1 行 1 件: <ペイン ID><TAB><前面のコマンド>）。読めなければ戻り値 1。
# ペインの現在のパスがワークツリーそのものか、その下にあるものを選ぶ
panes_of() {
  local wt="$1" all
  all="$(tmux list-panes -a -F "#{pane_id}${TAB}#{pane_current_path}${TAB}#{pane_current_command}")" || return 1
  printf '%s\n' "$all" | awk -F '\t' -v wt="$wt" 'NF >= 3 && ($2 == wt || index($2, wt "/") == 1) { print $1 "\t" $3 }'
}

# ペインの画面の最下部（空行を除いた末尾 SCREEN_TAIL_LINES 行）を出す（<ペイン ID>）
screen_tail() {
  tmux capture-pane -p -t "$1" 2>/dev/null | awk 'NF' | tail -n "$SCREEN_TAIL_LINES"
}

# 最下部が入力待ちで、確認画面が出ていないか（<ペイン ID>）。画面の上のほうにだけ入力待ちの印があっても入力待ちとは見ない
pane_ready() {
  local tail
  if [ "$child_cli" = codex ]; then
    local screen
    screen="$(tmux capture-pane -p -e -t "$1")" || return 1
    [ "$(printf '%s' "$screen" | codex_check tmux)" = ready ]
    return
  fi
  tail="$(screen_tail "$1")"
  printf '%s\n' "$tail" | grep -Eq -- "$READY_PATTERN" || return 1
  # bypass の状態行は作業中も出るので、作業中の印があれば入力待ちと見ない
  ! printf '%s\n' "$tail" | grep -iq -- 'esc to interrupt' || return 1
  ! printf '%s\n' "$tail" | grep -Eq -- "$DIALOG_PATTERN"
}

# 画面を 1 回だけ撮り、その 1 枚から入力欄の状態を決める（<ペイン ID> <送った文>）。確認画面と入力欄を別々に撮ると、
# 撮影の間に出た確認画面を見落として Enter を送ってしまう（#2099）。結果は次の 3 つに入れる。
#   INPUT_STATE  dialog  確認画面が出ている
#                held    送った文が入力欄に残っている（末尾 20 文字が入力欄の終わりに見えるか、先頭 20 文字が入力欄の頭に見える）
#                running 入力欄が空で、入力欄の下の状態行に実行中の印（esc to interrupt）が出ている
#                empty   入力欄が空
#                other   どれとも言えない（撮れない・入力欄を見つけられない・別の文がある）
#   INPUT_MATCH  whole   入力欄の見えている部分が、送った文の全体（上が隠れていれば、文の終わりまでの一続き）とちょうど一致する
#                part    入力欄の見えている部分が、送った文を後ろから消した残りとして読める
#                no      どちらでもない
#   INPUT_LEFT   入力欄に残っている量。「rows <隠れている行を含む行数>」か、上の端が画面の外で行数が分からなければ
#                「chars <見えている部分の終わりが、送った文の何文字目か>」（同じ並びが何度も出る文では、いちばん後ろの位置）
# 入力欄の枠の罫線は行頭から始まり、入力欄の中の行は「❯ 」か 2 文字の字下げで始まる（実機 2.1.356）。そのため、文の中に罫線・
# 「❯」・確認画面や実行中の印と同じ言葉があっても、枠や状態行と取り違えない。画面の高さを超える文では、上の罫線が画面の外に出る
# （実機 2.1.354）か「─── ↑ 44 more ───」になり（実機 2.1.356）、先頭が見えない。
# 送った文は NFC に正規化して比べる（実機 2.1.358 の入力欄は「か」+ 結合濁点を合成済みの「が」で出す）。held は空白・結合文字・
# 幅の無い文字を除いて比べる。INPUT_MATCH は消してよいかの判断に使うので、文の先頭の空白と改行、行の中の空白、結合文字も比べ、
# 折り返しで変わりうる行の境目の空白、行の中の空白がタブに替わった幅、幅の無い文字と制御文字だけを無視する
INPUT_STATE=other
INPUT_MATCH=no
INPUT_LEFT=""
read_input_state() {
  local screen out
  INPUT_STATE=other INPUT_MATCH=no INPUT_LEFT=""
  screen="$(tmux capture-pane -p -t "$1" 2>/dev/null)" || return 0
  out="$(SCREEN="$screen" TEXT="$2" DIALOG="$DIALOG_PATTERN" TAIL="$SCREEN_TAIL_LINES" PYTHONUTF8=1 python3 - <<'PYCODE'
import os, re, unicodedata
lines = os.environ["SCREEN"].split("\n")
dialog = re.compile(os.environ["DIALOG"].replace("[[:space:]]", r"\s"), re.M)
def visible(s, drop=("Cf", "Mn", "Me", "Cc")):
    return "".join(c for c in s if c.isspace() or unicodedata.category(c) not in drop)
def squeeze(s):
    return "".join(visible(unicodedata.normalize("NFC", s)).split())
def as_pattern(row):
    return "".join(re.escape(p) if p.strip(" ") else r"(?: {%d}|[ ]*\t[ \t]*)" % len(p)
                   for p in re.findall(r" +|[^ ]+", row) )
def rule(l):
    return re.fullmatch(r"[─━]+\s*", l)
def folded(l):
    return re.fullmatch(r"[─━]+ ↑ (\d+) more [─━]+\s*", l)
bottom = max((i for i, l in enumerate(lines) if rule(l)), default=None)
top, body = None, None
if bottom is not None:
    top = max((i for i in range(bottom) if rule(lines[i]) or folded(lines[i])), default=None)
    body = lines[(0 if top is None else top + 1):bottom]
    whole_visible = top is not None and bool(rule(lines[top]))
    first = 1 if whole_visible else 0
    if not body or (whole_visible and not body[0].startswith("❯")) \
            or not all(l.startswith("  ") or not l.strip() for l in body[first:]):
        body = None
state, match, left = "other", "no", ""
if body is None:
    if dialog.search("\n".join([l for l in lines if l.strip()][-int(os.environ["TAIL"]):])):
        state = "dialog"
else:
    status = "\n".join(lines[bottom + 1:])
    shown = squeeze("".join(body))
    if whole_visible:
        shown = shown[1:]
    text = squeeze(os.environ["TEXT"])
    if text and shown:
        keep = ("Cf", "Cc")
        sent = visible(unicodedata.normalize("NFC", os.environ["TEXT"]), keep).rstrip()
        rows = [visible(l[2:], keep).replace("\u00a0", " ").rstrip() for l in body]
        pattern = r"\s*".join(as_pattern(r) for r in rows if r.strip())
        # 上の端が見えていれば、文の先頭から合わせる。先頭の改行は、入力欄の頭の空の行の数と同じだけ認める
        blank = next((i for i, r in enumerate(rows) if r.strip()), 0)
        # 先頭の空白と最初の語が 1 行に収まらない長さなら、Claude Code は空白だけの行を残して語を次の行へ送る。空の行を空白とも読む
        lead = re.match(r"[^\S\n]*(\S*)", sent)
        need = len(lead.group()) + sum(unicodedata.east_asian_width(c) in "WF" for c in lead.group())
        wrap = r"|[ \u3000]+" if top is not None and need > len(lines[top].rstrip()) - 4 else ""
        head = r"(?:[^\S\n]*\n%s){%d}" % (wrap, blank)
        found = re.compile("(%s%s)" % (head, pattern) if whole_visible else r"(?s:.*)(%s)" % pattern).match(sent.replace("\u00a0", " "))
        if found:
            match = "whole" if found.end(1) == len(sent) else "part"
            if top is None:
                left = "chars %d" % found.end(1)
    if top is not None:
        more = folded(lines[top])
        left = "rows %d" % (len(body) + (int(more.group(1)) if more else 0))
    if dialog.search(status):
        state = "dialog"
    elif text and (shown.endswith(text[-20:]) or (whole_visible and shown.startswith(text[:20]))):
        state = "held"
    elif whole_visible and not shown:
        state = "running" if "esc to interrupt" in status.lower() else "empty"
print(state, match, left)
PYCODE
)" || return 0
  read -r INPUT_STATE INPUT_MATCH INPUT_LEFT <<<"$out"
}

# 入力欄に残った、送った文を消す（<ペイン ID> <送った文>）。C-u は 1 回に画面の 1 行ずつ消し、空の入力欄では何もしない。C-c と Esc は、
# ターンが動いていると中断させるので使わない（実機 2.1.356）。C-u を送る直前に毎回、入力欄にあるのが送った文か、それを後ろから消した
# 残りだと確かめ、そうでなければ何も送らずにやめる（別の下書きを消さない）。行数に上限は置かない。これまでで
# いちばん短くなったと確かめられない回が 5 回続いたらやめる（見える範囲が動いただけの回や、行数と文字数の数え方が替わった回は短くなったと見ない）
clear_input() {
  local least="" stuck=0 need=whole
  while :; do
    read_input_state "$1" "$2"
    case "$INPUT_STATE" in empty|running) return 0 ;; dialog) return 1 ;; esac
    [ "$INPUT_MATCH" = whole ] || [ "$INPUT_MATCH" = "$need" ] || return 1
    if [ -z "$least" ]; then
      least="$INPUT_LEFT"
    elif [ "${INPUT_LEFT% *}" != "${least% *}" ]; then
      stuck=$(( stuck + 1 )) least="$INPUT_LEFT"
    elif [ "${INPUT_LEFT#* }" -lt "${least#* }" ]; then
      stuck=0 least="$INPUT_LEFT"
    else
      stuck=$(( stuck + 1 ))
    fi
    [ "$stuck" -lt 5 ] || return 1
    need=part
    tmux send-keys -t "$1" -N 50 C-u || return 1
    sleep 1
  done
}

# ペインで Claude Code が動き、入力待ちの画面か（<ペイン ID> <前面のコマンド>）
is_child_pane() {
  if [ "$child_cli" = codex ]; then
    [ "$2" = codex ] || return 1
  fi
  case "$SHELL_COMMANDS" in *" $2 "*) return 1 ;; esac
  pane_ready "$1"
}

# 送った文が会話ログに現れたか（<ワークツリー> <この時刻より後> <送った文>）。ログは
# ${CLAUDE_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-~/.claude}/projects}/<パスの英数字以外を - にした名前>/*.jsonl で、送る直前に控えた時刻より後の
# user の行の本文が、送った文の先頭 40 文字（短ければ全体）を含むこと
log_has_prompt() {
  local wt="$1" since="$2" text="$3" root key d phys
  root="${CLAUDE_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"
  phys="$(cd "$wt" 2>/dev/null && pwd -P)" || phys=""
  for d in "$wt" "$phys"; do
    [ -n "$d" ] || continue
    key="$(printf '%s' "$d" | sed 's/[^A-Za-z0-9]/-/g')"
    [ -d "$root/$key" ] || continue
    # 先頭 40 文字は jq で数える（文字単位。ロケールに左右されない）。送った文が /<コマンド> で始まるときは、会話ログの
    # user 行が <command-name>/<名前空間付きコマンド></command-name><command-args>引数</command-args> に展開されて
    # 先頭のコマンド名が文面に残らないので、コマンド名のうしろの引数の先頭 40 文字で照合する（実機 Claude Code 2.1.305）
    # 一致したところで読むのをやめない（後ろで先に閉じると、前のコマンドが書けずに失敗し、届いた文を届いていないと見る）。
    # 読むのは 1 時間以内に更新されたログだけ。古いログを毎回読むと、ログの多い作業場所では 1 回の確認に何秒もかかる（#2099）
    # awk 1 は、末尾に改行の無いログにも改行を補う（書きかけのログの最後の行と、次のログの最初の行がつながって読めなくなるのを防ぐ）
    LC_ALL=C find "$root/$key/" -maxdepth 1 -name '*.jsonl' -mmin -60 -exec awk 1 {} + 2>/dev/null \
      | jq -Rne --arg t "$since" --arg x "$text" '
          ($x | if startswith("/") then (sub("^/[^ ]*[ ]*"; "") | if . == "" then $x else . end) else . end | .[0:40]) as $h
          | reduce (inputs | fromjson? | objects | select(.type == "user" and ((.timestamp // "") > $t))
              | (.message.content? | if type == "array" then map(.text? // "") | join("") elif type == "string" then . else "" end)
              | contains($h)) as $hit (false; . or $hit)' >/dev/null 2>&1 \
      && return 0
  done
  return 1
}

# ペインへ文字列を打ち込んで Enter（C-m = 改行コード 1 つ）を送る（<ペイン ID> <文字列>）。-l でキー名に解釈させない。
# キー名の Enter は、長い文を打ち込んだあとの入力欄に無視される（実機 Claude Code 2.1.305。C-m は届く）
type_line() {
  tmux send-keys -t "$1" -l -- "$2" && tmux send-keys -t "$1" C-m
}

# 文を送って、会話ログに届いたことを確かめる（<ペイン ID> <ワークツリー> <文>）。戻り値 0 = 届いた / 1 = 届かない
# 打ち込む前に最下部が入力待ちで確認画面が出ていないことを確かめ、そうでなければ何も打たずに 1 を返す。
# 文を打ち込めたら TYPED を 1 にする（打っていないのに失敗したとき、入力欄にある別の下書きを消さないため）
TYPED=0
send_and_confirm() {
  local pane="$1" wt="$2" text="$3" since i tries resend=1
  TYPED=0
  pane_ready "$pane" || return 1
  if [ "$child_cli" = codex ]; then
    local identity
    [ -n "${EPIC_CODEX_ATTEMPT:-}" ] || [ -z "${EPIC_CODEX_HANDLE:-}" ] || \
      [ "$pane" = "$EPIC_CODEX_HANDLE" ] || return 1
    identity="$(codex_check foreground "$wt" tmux "$pane")" && pane_ready "$pane" && since="$(codex_send_time)" || return 1
    type_line "$pane" "$text" && codex_confirm tmux "$wt" tmux "$pane" "$since" "$text" "$identity"
    return
  fi
  since="$(date -u +%Y-%m-%dT%H:%M:%S)"
  tmux send-keys -t "$pane" -l -- "$text" || return 1
  TYPED=1
  tmux send-keys -t "$pane" C-m || return 1
  tries="$submit"; [ "$tries" -ge 1 ] 2>/dev/null || tries=1
  for (( i = 0; i < tries; i++ )); do
    log_has_prompt "$wt" "$since" "$text" && return 0
    sleep 1
    # 起動して間もない Claude Code は最初の Enter を取りこぼすことがある（実機 2.1.305。指示は入力欄に残る）。
    # 文は打ち直さず、届くまで 4 秒ごとに Enter だけを重ねる（空の入力欄への Enter は何もしない）。重ねる前に毎回画面の
    # 最下部を読み、確認画面が出ておらず・送った文がまだ入力欄に残っている（INPUT_STATE が held）ときだけ重ねる。入力待ちの印は条件にしない。
    # 確認画面が一度でも出たら重ね送りをやめる（会話ログの確認は続ける。確認画面に Enter が選択として届くのを避けるため）。
    # 文が入力欄に見えないだけなら、その回は送らず次の回にまた見る（Claude Code が固まっていると、打った文が遅れて画面に出る）
    if [ "$resend" -eq 1 ] && [ $(( i % 4 )) -eq 3 ]; then
      read_input_state "$pane" "$text"
      case "$INPUT_STATE" in
        dialog) resend=0 ;;
        held) tmux send-keys -t "$pane" C-m ;;
      esac
    fi
  done
  log_has_prompt "$wt" "$since" "$text"
}


# Classify observed foreground input. An unknown display never authorizes a send.
# A background shell alone does not make the foreground busy.
keepalive_screen_reason() {
  if [ "$child_cli" = codex ]; then
    printf '%s' "$1" | codex_check tmux
    return
  fi
  SCREEN="$1" python3 - "$2" <<'PYCODE'
import json, os, re, sys
raw = os.environ["SCREEN"]
mode = sys.argv[1]
if mode == "orca":
    try:
        d = json.loads(raw)["result"]
        if not isinstance(d, dict) or not isinstance(d.get("tail"), list) or not all(isinstance(x, str) for x in d["tail"]):
            raise ValueError()
        if d.get("source") != "screen":
            print("skipped unknown-state"); sys.exit()
        raw = "\n".join(d["tail"])
        draft = d.get("draft", "")
        if not isinstance(draft, str):
            raise ValueError()
    except (ValueError, KeyError, TypeError):
        print("failed observe"); sys.exit()
else:
    draft = ""
ansi = r"\x1b\[[0-?]*[ -/]*[@-~]"
plain = re.sub(ansi, "", raw)
lines = [s for s in plain.splitlines() if s.strip()]
screen = "\n".join(lines)
if re.search(r"Enter to (?:select|confirm)|Esc to cancel|Do you want to ", screen, re.I):
    print("skipped dialog")
elif re.search(r"[^\w\s].*(?:…|\.\.\.).*\([^\n]*\d+(?:s|m).*·", screen) or "esc to interrupt" in screen.lower():
    print("skipped busy")
elif draft:
    print("skipped input-not-empty")
elif not re.search(r"\? for shortcuts|\(shift\+tab to cycle\)|manual mode on", screen):
    print("skipped unknown-state")
else:
    # Resolve the frame before inspecting input. Never choose a later prompt,
    # border or footer from the body: multiple possible openers are ambiguous.
    # Keep the complete observation so long input/busy/dialog evidence survives.
    rows = [(s, re.sub(ansi, "", s)) for s in raw.splitlines()]
    visible = [i for i, (_, p) in enumerate(rows) if p.strip()]
    footer = r"\s*(?:\? for shortcuts|.*\(shift\+tab to cycle\).*|.*manual mode on.*)\s*"
    border = r"\s*[─━]+\s*"
    openers = [i for i in range(len(rows) - 1)
               if re.fullmatch(border, rows[i][1])
               and re.match(r"^\s*❯(?:\s|$)", rows[i + 1][1])]
    if (len(openers) != 1 or len(visible) < 4
            or not re.fullmatch(footer, rows[visible[-1]][1])
            or not re.fullmatch(border, rows[visible[-2]][1])
            or openers[0] + 1 >= visible[-2]):
        print("skipped unknown-state")
    else:
        region = rows[openers[0] + 1:visible[-2]]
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
        print("skipped input-not-empty" if nonempty else "ready")
PYCODE
}

# Existing sessions only. Observe twice, literal text + Enter once, then read
# the log for arrival. Never create/kill, erase input, or repeat Enter.
# stdout/exit: sent or skipped <reason>/0, failed <reason>/1; arity/2.
cmd_keepalive() {
  argc 2 "$#"
  local all panes pane cmd screen reason i tries since selected="" selected_reason="" count=0
  all="$(tmux list-panes -a -F "#{pane_id}${TAB}#{pane_current_path}${TAB}#{pane_current_command}")" \
    || { echo 'failed terminal-list'; return 1; }
  # A nonempty malformed row is an observation failure, not an empty list.
  if ! printf '%s\n' "$all" | awk -F '\t' 'NF && (NF != 3 || $1 !~ /^%[0-9]+$/ || $2 == "" || $3 == "") {exit 1}'; then
    echo 'failed terminal-list'; return 1
  fi
  panes="$(printf '%s\n' "$all" | awk -F '\t' -v wt="$1" 'NF == 3 && ($2 == wt || index($2, wt "/") == 1) {print $1 "\t" $3}')"
  [ -n "$panes" ] || { echo 'skipped no-terminal'; return 0; }
  # A plain shell alongside Claude is not an additional Claude session. Use the
  # screen even when pane_current_command says bash (observed in Orca's tmux).
  while IFS=$'\t' read -r pane cmd; do
    if [ "$child_cli" = codex ] && [ "$cmd" != codex ]; then continue; fi
    screen="$(tmux capture-pane -p -e -t "$pane")" || { echo 'failed observe'; return 1; }
    reason="$(keepalive_screen_reason "$screen" tmux)" || { echo 'failed observe'; return 1; }
    case "$reason" in
      'failed observe') echo "$reason"; return 1 ;;
      'skipped unknown-state') continue ;;
    esac
    count=$((count + 1)); selected="$pane"; selected_reason="$reason"
  done <<EOF_PANES
$panes
EOF_PANES
  [ "$count" -gt 0 ] || { echo 'skipped unknown-state'; return 0; }
  [ "$count" -eq 1 ] || { echo 'skipped ambiguous-terminal'; return 0; }
  [ "$selected_reason" = ready ] || { echo "$selected_reason"; return 0; }
  pane="$selected"
  screen="$(tmux capture-pane -p -e -t "$pane")" || { echo 'failed observe'; return 1; }
  reason="$(keepalive_screen_reason "$screen" tmux)" || { echo 'failed observe'; return 1; }
  case "$reason" in
    ready) ;;
    failed*) echo "$reason"; return 1 ;;
    skipped*) echo "$reason"; return 0 ;;
    *) echo 'failed observe'; return 1 ;;
  esac
  if [ "$child_cli" = codex ]; then
    local identity now
    if ! { [ -z "${EPIC_CODEX_HANDLE:-}" ] || [ "$pane" = "$EPIC_CODEX_HANDLE" ]; } \
      || ! identity="$(codex_check foreground "$1" tmux "$pane")" || ! pane_ready "$pane" || ! since="$(codex_send_time)"; then
      echo 'failed send'; return 1
    fi
    if [ -n "${EPIC_CODEX_KEEPALIVE_DEADLINE:-}" ]; then
      now="$(date +%s)" || { echo 'failed observe'; return 1; }
      if ! [ "$now" -lt "$EPIC_CODEX_KEEPALIVE_DEADLINE" ]; then
        echo 'skipped out-of-window'; return 0
      fi
    fi
    if type_line "$pane" "$2" && codex_confirm none "$1" tmux "$pane" "$since" "$2" "$identity"; then
      echo sent; return 0
    fi
    echo 'failed send'; return 1
  fi
  since="$(date -u +%Y-%m-%dT%H:%M:%S)"
  type_line "$pane" "$2" || { echo 'failed send'; return 1; }
  tries="$submit"; [ "$tries" -ge 1 ] 2>/dev/null || tries=1
  for (( i = 0; i < tries; i++ )); do
    if log_has_prompt "$1" "$since" "$2"; then echo sent; return 0; fi
    sleep 1
  done
  echo 'failed send'; return 1
}

# シェルに貼れる形の単一引用符で囲む
shq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# 指示が届かなかった子の送り直しの案内を stderr に出す（<ペイン ID> <ワークツリー> <送る文> <起動コマンド> <起動し直しの指示>）。
# 先にペインと入力欄の状態を確かめる（届いているのに送ると二重に送る）。送り直しは deliver（relaunch 0。Claude Code が
# 動いているペインがちょうど 1 つのときだけ、入力待ちを確かめてから送る）
resend_hint() {
  local provider_prefix="" command="$4"
  [ -z "${EPIC_CODEX_ATTEMPT:-}" ] || command=""
  [ "$child_cli" != codex ] || provider_prefix="EPIC_DISPATCH_CHILD_CLI=codex "
  {
    echo "the prompt may not have reached pane $1 (worktree $2)."
    echo "the pane and the worktree are still there (not closed or removed), and the prompt may still sit in the input line."
    echo "check the input line and whether a turn started before resending: tmux capture-pane -p -t $1"
    echo "resend: ${provider_prefix}bash $(shq "$0") deliver $(shq "$2") 0 $(shq "$3") $(shq "$command") $(shq "$5")"
  } >&2
}

# 起動した子に最初の指示が届かなかったときの後始末と案内（<ペイン ID> <ワークツリー> <起動コマンド> <最初の指示>）。
# 呼び出し元は失敗として扱うので、指示を入力欄に残したペインを置いておくと、誤って Enter が届いたときに失敗扱いの作業が走る（#2099）。
# ターンが動いていると画面から確かめられたときだけペインを残し、それ以外は閉じる。入力欄が空に見えるだけでは残さない
# （Claude Code が固まっていると、打った指示がまだ画面に出ておらず、動き出したときに走る）
discard_unsent() {
  local pane="$1" wt="$2" cmd="$3" prompt="$4"
  [ "$child_cli" = codex ] || read_input_state "$pane" "$prompt"
  if [ "$child_cli" = codex ] || [ "$INPUT_STATE" = running ]; then
    resend_hint "$pane" "$wt" "$prompt" "$cmd" "$prompt"
    return
  fi
  if ! tmux kill-pane -t "$pane"; then
    echo "could not close pane $pane, and the prompt may still sit in its input line. close it by hand: tmux kill-pane -t $pane" >&2
    resend_hint "$pane" "$wt" "$prompt" "$cmd" "$prompt"
    return
  fi
  {
    echo "the prompt did not reach pane $pane, so the pane was closed (it could still hold the prompt in the input line). the worktree $wt is still there."
    echo "check that no other pane is already running claude there before starting again: tmux list-panes -a -F '#{pane_id} #{pane_current_path} #{pane_current_command}'"
    echo "the next command starts a new session in the worktree."
    echo "resend: bash $(shq "$0") deliver $(shq "$wt") 0 $(shq "$prompt") $(shq "$cmd") $(shq "$prompt")"
  } >&2
}

# ペインを作れなかった・起動できなかった子の作り直しの案内を stderr に出す（<ワークツリー> <起動コマンド> <最初の指示> [<残ったペイン ID>]）。
# 記録とワークツリーは残るので launch の再実行では skipped になる。先にワークツリーのペインを確かめる（Claude Code が
# 既に動いていれば作らず、上の送り直しにする。作ると同じ子が二重に走る）。残ったペインがシェルだけなら閉じてから start で作り直す
recreate_hint() {
  local provider_prefix="" agent=claude
  if [ "$child_cli" = codex ]; then
    provider_prefix="EPIC_DISPATCH_CHILD_CLI=codex "; agent=codex
  fi
  {
    echo "no agent session is running in $1 (relaunching launch skips this child: the record and worktree remain)."
    echo "check that no pane is already running $agent there before creating one: tmux list-panes -a -F '#{pane_id} #{pane_current_path} #{pane_current_command}'"
    [ -z "${4-}" ] || echo "close the stuck pane if it is not running $agent: tmux kill-pane -t $4"
    if [ -n "${EPIC_CODEX_RETRY:-}" ]; then
      echo "create: $EPIC_CODEX_RETRY"
    else
      echo "create: ${provider_prefix}bash $(shq "$0") start $(shq "$1") $(shq "$2") $(shq "$3") $(shq "${1##*/}")"
    fi
  } >&2
}

# シェルを開いて起動コマンドを打ち、入力待ちを待ち、最初の指示を送る（<ワークツリー> <起動コマンド> <指示>）。
# 結果は START_RESULT に入れる: started <ペイン> / failed terminal|ready|send [<ペイン>]
START_RESULT=""
start_session() {
  local wt="$1" cmd="$2" prompt="$3" pane tries i cmdname
  START_RESULT=""
  [ "$child_cli" = codex ] || cmd+=" --prompt-suggestions false"
  if ! pane="$(tmux new-window -d -P -F '#{pane_id}' -c "$wt")" || [ -z "$pane" ]; then
    echo "tmux new-window failed in $wt" >&2
    recreate_hint "$wt" "$cmd" "$prompt"
    START_RESULT="failed terminal"; return 1
  fi
  if ! type_line "$pane" "$cmd"; then
    if [ -n "${EPIC_CODEX_ATTEMPT:-}" ]; then
      echo "could not type the start command into pane $pane." >&2
    else
      echo "could not type the start command into pane $pane. type it by hand: $cmd" >&2
    fi
    recreate_hint "$wt" "$cmd" "$prompt" "$pane"
    START_RESULT="failed terminal $pane"; return 1
  fi
  tries=$(( ready / 1000 )); [ "$tries" -ge 1 ] || tries=1
  for (( i = 0; i < tries; i++ )); do
    cmdname="$(tmux display-message -p -t "$pane" '#{pane_current_command}' 2>/dev/null)"
    if is_child_pane "$pane" "$cmdname"; then break; fi
    sleep 1
  done
  if [ "$i" -ge "$tries" ]; then
    if [ "$child_cli" = codex ]; then
      echo "Codex did not reach an input prompt in pane $pane within ${ready}ms" >&2
    else
      echo "Claude Code did not reach an input prompt in pane $pane within ${ready}ms (looked for: $READY_PATTERN)" >&2
    fi
    recreate_hint "$wt" "$cmd" "$prompt" "$pane"
    START_RESULT="failed ready $pane"; return 1
  fi
  if ! send_and_confirm "$pane" "$wt" "$prompt"; then
    discard_unsent "$pane" "$wt" "$cmd" "$prompt"
    START_RESULT="failed send $pane"; return 1
  fi
  START_RESULT="started $pane"
  return 0
}

# ワークツリーのペインをすべて閉じる（<ワークツリー>）。戻り値 0 = 残らない / 1 = 残った / 2 = 一覧を読めない
kill_panes() {
  local panes line
  panes="$(panes_of "$1")" || return 2
  while IFS=$'\t' read -r line _; do
    [ -n "$line" ] || continue
    tmux kill-pane -t "$line" >/dev/null 2>&1 || true
  done <<EOF
$panes
EOF
  panes="$(panes_of "$1")" || return 2
  [ -z "$panes" ]
}

sub="${1-}"
[ -n "$sub" ] || usage
shift

case "$sub" in
  available)
    argc 0 "$#"
    is_available || { echo "tmux is not available (run inside a tmux session)" >&2; exit 1; }
    ;;
  here)
    argc 0 "$#"
    is_available || exit 1
    echo '{"repo_id":"","worktree_id":""}'
    ;;
  prepare) argc 2 "$#" ;;
  list|repos) argc 0 "$#" ;;
  unregistered) argc 1 "$#"; echo ok ;;
  create)
    argc 5 "$#"
    clone="$1"; num="$3"; base="$4"; parent="$5"
    src="$clone"; [ -n "$src" ] || src="$parent"
    if ! common="$(git -C "$src" rev-parse --path-format=absolute --git-common-dir)" || [ -z "$common" ]; then
      echo "git -C $src rev-parse --git-common-dir failed" >&2
      exit 1
    fi
    top="${common%/.git}"; top="${top%/}"
    branch="worktree-issue-$num"
    path="$top/.claude/worktrees/issue-$num"
    if [ -e "$path" ] || git -C "$top" show-ref --verify --quiet "refs/heads/$branch"; then
      echo "worktree or branch already exists: $path / $branch" >&2
      exit 1
    fi
    git -C "$top" worktree add -b "$branch" "$path" "origin/$base" >&2 || exit 1
    jq -cn --arg p "$path" --arg b "$branch" '{path: $p, branch: $b}' || exit 2
    ;;
  start)
    argc 4 "$#"
    start_session "$1" "$2" "$3" && rc=0 || rc=1
    echo "$START_RESULT"
    exit "$rc"
    ;;
  deliver)
    argc 5 "$#"
    wt="$1"; relaunch="$2"; text="$3"; cmd="$4"; rprompt="$5"
    if ! panes="$(panes_of "$wt")"; then
      echo "failed terminal-list"; exit 1
    fi
    if [ "$relaunch" = 0 ] && [ -n "$panes" ]; then
      cand=""; ncand=0
      while IFS=$'\t' read -r pid pcmd; do
        [ -n "$pid" ] || continue
        if is_child_pane "$pid" "$pcmd"; then cand="$pid"; ncand=$(( ncand + 1 )); fi
      done <<EOF
$panes
EOF
      if [ "$ncand" -ne 1 ]; then echo "failed ambiguous-terminal"; exit 1; fi
      if send_and_confirm "$cand" "$wt" "$text"; then echo sent; exit 0; fi
      # 動いている子は閉じず、今打った文が入力欄に残っていれば消す（残すと、あとから届いた Enter で古い文が走る）
      if [ "$TYPED" -eq 1 ]; then
        clear_input "$cand" "$text" || echo "could not empty the input line of pane $cand (a dialog is open, or it holds something other than the sent text)." >&2
      elif [ "$child_cli" != codex ]; then
        echo "nothing was typed into pane $cand, so its input line was left as it is (not emptied)." >&2
      fi
      resend_hint "$cand" "$wt" "$text" "$cmd" "$rprompt"
      echo "failed send"; exit 1
    fi
    if [ "$child_cli" = codex ] && { [ -z "$cmd" ] ||
      { [ -n "${EPIC_CODEX_THREAD:-}" ] && [ -z "${EPIC_CODEX_ATTEMPT:-}" ]; }; }; then
      echo "failed no-terminal"; exit 1
    fi
    if [ -n "$panes" ]; then
      kill_panes "$wt" || { echo "failed close"; exit 1; }
    fi
    if start_session "$wt" "$cmd" "$rprompt"; then
      echo "relaunched ${START_RESULT#started }"; exit 0
    fi
    stage="${START_RESULT#failed }"
    [ -n "${EPIC_CODEX_ATTEMPT:-}" ] || stage="${stage%% *}"
    [ "${stage%% *}" != terminal ] || stage="create${stage#terminal}"
    echo "failed $stage"; exit 1
    ;;
  keepalive) cmd_keepalive "$@"; exit $? ;;
  close)
    argc 2 "$#"
    kill_panes "$1"; rc=$?
    if [ "$rc" -ne 0 ]; then
      sleep "$close_wait"
      kill_panes "$1"; rc=$?
    fi
    if [ "$rc" -ne 0 ]; then
      echo "tmux kill-pane was incomplete for #$2; check: tmux list-panes -a" >&2
      exit 1
    fi
    ;;
  remove)
    argc 1 "$#"
    if ! common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)" || [ -z "$common" ]; then
      echo rm-failed; exit 1
    fi
    top="${common%/.git}"; top="${top%/}"
    git -C "$top" worktree remove "$1" >&2 || { echo rm-failed; exit 1; }
    ;;
  mirror) argc 3 "$#" ;;
  *) usage ;;
esac
exit 0
