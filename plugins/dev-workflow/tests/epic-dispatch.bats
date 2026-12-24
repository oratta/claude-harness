#!/usr/bin/env bats
# epic-dispatch.sh（エピックの子の経路判定・起動・待ち受け）の振る舞いを、
# orca / gh / git / sleep を PATH 上のスタブにして確かめる。あわせて develop の
# references/epic-loop.md の通常進行と epic-subagent.md のサブエージェント方式に、この経路の記述があることを確かめる。
#
# スタブは自分の名前と引数（printf '%q'）を共通のログ（${STUB_LOG}）に 1 行ずつ追記する。
# 返り値は $STUB_CFG の設定ファイルで切り替える:
#   orca: current_exit / current_json / list_exit / list_json（list_json_<回数> があればその回だけ
#         それを返す。回数は listcount）/ set_exit / set_comment_exit（--comment 付きの set だけの終了コード。既定は set_exit。
#         --comment が成功したら current_json と list_json* の同じ path の comment をその値に書き換える）
#         / close_mkdir（terminal close が作るディレクトリのパス）/ close_exit / rm_exit / rm_err（rm の stderr）/ create_fail_<N>
#         / tlist_exit / tlist_json_<N>（terminal list。<N> は --worktree の path の issue-<N>。既定は端末 0 個）
#           / tlist_after_<N>（term-<N> に terminal send が届いたあとの terminal list。無ければ tlist_json_<N> のまま）
#         / create_json_<N>（既定は result.worktree.path が /work/issue-<N> の JSON）
#         / tcreate_fail_<N> / tcreate_json_<N>（terminal create。<N> は --worktree の path の issue-<N>。
#         既定は result.terminal.handle が term-<N> の JSON。--command は tcmd_<N> に書き出す）
#         / wait_exit_<handle> / send_exit_<handle> / send_json_<handle>
#         （既定は stages に turn_started を含む JSON）。
#         create に --prompt が渡されたら prompt_<N> に、terminal send の --text は sent_<handle> に書き出す
#   git : toplevel（rev-parse --show-toplevel の出力）/ origin_url・origin_exit（remote get-url origin。
#         既定は git@github.com:oratta/claude-harness.git・0）/ fetch_exit / status_exit / status_out
#         （-C <パス> status --porcelain）/ head（-C <パス> rev-parse HEAD。既定 aaa111）/ branch_tip
#         （rev-parse --verify --quiet refs/heads/<b> の出力。無ければ exit 1）/ branchd_exit（update-ref -d）
#         / wtlist_out・wtlist_out_<回数>・wtlist_exit（worktree list --porcelain。既定は空・0。回数は wtcount）
#           wtlist_sleep（1 回の worktree list にかかる実時間の秒数）/ wttip_<回数>（その回の呼び出しで branch_tip をこの内容にする）
#           update-ref -d は期待 OID（第 4 引数）が branch_tip と違えば exit 1、同じで成功すると branch_tip を消す。updref_advance があれば比べる前に branch_tip をその内容にする（直前に別プロセスが ref を進めた表現）（ブランチが消えたことの表現）
#   sysctl: -n hw.memsize は memsize の内容を出して sysctl_exit（既定 0）で終わる。memsize が無ければ exit 1
#   gh  : issue comment <N> --body <本文> は本文を comment_<N> に追記し（1 件ごとに "---" の行で区切る）、
#         comment_exit_<N>（無ければ comment_exit）で終わる（既定 0）。成功（exit 0）のときは実物の gh と同じに投稿先の URL を stdout に出す。pr list は pr_out を出して pr_exit で終わる（--search 付きは pr_search_out と pr_search_exit。既定は空・0）。それ以外は gh_<N> に 1 呼び出し 1 行の返り値（open / closed / FAIL / 空行）。最後の行を繰り返す。
#         呼び出し回数は ghcount_<N>。hook_<N>_<回数> があればその回の呼び出しで bash で走らせる（on_poll）。FAIL は stderr に "gh: mock failure for issue <N> (poll <count>)" も出す
# スクリプトは PATH="<スタブ置き場>:/usr/bin:/bin" で走らせる（jq は実物）。
# テストの途中に素の [[ ]] を置かない（bash 3.2 では偽でも素通りする）。
#
# spec: dev-workflow-develop（epic-dispatch.sh はエピックの子の経路判定・起動・待ち受けを LLM なしで行う）

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/epic-dispatch.sh"
  SKILL="${PLUGIN_DIR}/skills/develop/SKILL.md"
  # エピックの 2 節は SKILL.md から references/ へ移した（#1219）
  # Paragraph wording is checked across the epic references; reading boundaries have their own tests.
  EPIC="$BATS_TEST_TMPDIR/epic-all.md"
  cat "${PLUGIN_DIR}/skills/develop/references/epic.md" > "$EPIC"
  for doc in loop stop delegation merge-wait multirepo subagent keepalive; do
    if [ -f "${PLUGIN_DIR}/skills/develop/references/epic-$doc.md" ]; then cat "${PLUGIN_DIR}/skills/develop/references/epic-$doc.md" >> "$EPIC"; fi
  done
  EPIC_CHILD_STOP="${PLUGIN_DIR}/skills/develop/references/epic-child-stop.md"
  STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  export STUB_CFG="${BATS_TEST_TMPDIR}/cfg"
  export STUB_LOG="${BATS_TEST_TMPDIR}/calls.log"
  # put_turn の recorded_at は古い固定値なので、owner-away（#1745）に当たらないよう既定の時間を十分長くする。
  # owner-away を確かめるテストだけが EPIC_DISPATCH_OWNER_AWAY_SEC を上書きする
  export EPIC_DISPATCH_OWNER_AWAY_SEC=999999999
  mkdir -p "$STUB_BIN" "$STUB_CFG"
  : > "$STUB_LOG"
  printf '%s\n' '{"result":{"worktree":{"repoId":"repo-a","path":"/work/parent"}}}' > "$STUB_CFG/current_json"
  printf '%s\n' '{"result":{"worktrees":[]}}' > "$STUB_CFG/list_json"
  printf '%s\n' '/work/parent' > "$STUB_CFG/toplevel"
  make_stub gh
  make_stub git
  make_stub sleep
  make_stub sysctl
  # dispatch を通さずにスクリプトを直接呼んでも、本物の orca のワークツリーや tmux のセッションに届かないよう、
  # テスト自身の PATH の先頭に「必ず失敗して呼び出しを残す」orca と tmux を置く（#1508）。
  # dispatch は PATH を "$STUB_BIN:/usr/bin:/bin" に作り直すので、ここの守りは見えず、
  # 「PATH に orca が無い」テストも今までどおり。orca / tmux が要るテストは make_stub で STUB_BIN に置く
  GUARD_BIN="${BATS_TEST_TMPDIR}/guard-bin"
  mkdir -p "$GUARD_BIN"
  guard_stub orca
  guard_stub tmux
  export PATH="$GUARD_BIN:$PATH"
  # 外の環境（並列起動された子のセッション）の値をテストに漏らさない
  unset EPIC_DISPATCH_PARENT_EPIC EPIC_STATE_LOCK_TIMEOUT EPIC_DISPATCH_LAUNCHER TMUX EPIC_DISPATCH_TIMEOUT
  unset CLD_DEFAULT_ARGS CLAUDE_HARNESS_DEV_DIR EPIC_TEST_CHILD_COMPARISON EPIC_DENYLIST_FILE
  # 起動コマンドの既定の語は bin/cld の絶対パス（単一引用符で包む）
  CLD_Q="'${PLUGIN_DIR}/bin/cld'"
  # 既存の launch のテストが上限に当たらないよう大きくする（上限のテストだけで上書き・unset する）。
  # 物理メモリは sysctl のスタブ（memsize / sysctl_exit）だけから読ませ、実物の /proc/meminfo を読ませない
  export EPIC_DISPATCH_MAX_PARALLEL=99
  export EPIC_DISPATCH_MEMINFO_FILE="${BATS_TEST_TMPDIR}/no-meminfo"
  # 状態の記録は実在のホームの下に書かない
  export EPIC_STATE_ROOT="${BATS_TEST_TMPDIR}/state"
}

# 状態の記録を置く（<子の番号> [項目=値...]）。既定はエピック oratta/claude-harness#1122 の同じリポジトリの子で、
# 親は /work/parent、worktree は実在の $BATS_TEST_TMPDIR/work/issue-<N>、status は running、stop は空。
# epic= や child= を変えるとファイルの置き場もそれに合わせる。値が数のときは number=・schema= だけ数として書く
put_record() {
  local n="$1" j kv f
  shift
  mkdir -p "$BATS_TEST_TMPDIR/work/issue-$n"
  j="$(jq -cn --argjson n "$n" --arg w "$BATS_TEST_TMPDIR/work/issue-$n" '{schema: 1, epic: "oratta/claude-harness#1122",
    child: "oratta/claude-harness#\($n)", repo: "oratta/claude-harness", number: $n, launcher: "orca",
    parent_worktree: "/work/parent", worktree: $w, branch: "oratta/issue-\($n)", base: "main", session: "",
    launch_failed: "", status: "running", stop: "", created_at: "2026-01-01T00:00:00Z", updated_at: "2026-01-01T00:00:00Z"}')"
  for kv in "$@"; do
    j="$(printf '%s' "$j" | jq -c --arg k "${kv%%=*}" --arg v "${kv#*=}" \
      '.[$k] = (if $k == "number" or $k == "schema" then ($v | tonumber) else $v end)')"
  done
  f="$(rec_of "$(printf '%s' "$j" | jq -r .epic)" "$(printf '%s' "$j" | jq -r .child)")"
  mkdir -p "$(dirname "$f")"
  # These legacy fixtures describe a stopped child; include its recorded turn explicitly.
  case "$(printf '%s' "$j" | jq -r .stop)" in
    stopped|stopped-seen)
      j="$(printf '%s' "$j" | jq -c '.turn_input={generation:1,session_id:"s1",sender:"parent",
        received_at:"2026-01-01T00:00:00Z",transcript_path:"/tmp/child.jsonl",transcript_offset:0}
        | .turn_state={generation:1,session_id:"s1",value:"主の返事待ち",summary:"確認待ち",recorded_at:"2026-01-01T00:00:01Z"}
        | if .stop == "stopped-seen" then .stop_turn={generation:1,session_id:"s1"} else . end')" ;;
  esac
  printf '%s\n' "$j" > "$f"
}

# Explicit turn fixture: the hook's recorded input and terminal state, independent of logs/marks.
put_turn() {
  local f; f="$(rec_of 1122 "$1")"
  jq -c --arg sender "${2:-parent}" --arg value "${3:-主の返事待ち}" --argjson gen "${4:-1}" '
    .turn_input = {generation:$gen, session_id:"s1", sender:$sender,
      received_at:"2026-01-01T00:00:00Z", transcript_path:"/tmp/child.jsonl", transcript_offset:0}
    | .turn_state = {generation:$gen, session_id:"s1", value:$value, summary:"確認待ち",
      recorded_at:"2026-01-01T00:00:01Z"}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}

@test "wait recorded state: parent and startup waiting are detected without a log" {
  make_stub orca
  for sender in parent startup; do
    put_record 11
    put_turn 11 "$sender"
    wait_stop
    [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
    [ "$(rec_get 11 stop)" = stopped-seen ]
  done
}

# #2263: 印（DEV_WORKFLOW_GIT_GUARD_NO_ASK）のある子が git ガードに deny され、承認を求めてターンを終えた形。
# 子 issue に承認のコメントは置かず、会話ログも置かない。保存された現世代の状態だけで stopped になる
@test "wait recorded state: git guard approval request without an issue comment is detected" {
  make_stub orca
  local f
  for sender in parent startup; do
    put_record 11
    put_turn 11 "$sender"
    f="$(rec_of 1122 11)"
    jq -c '.turn_state.summary = "git ガードに止められた git checkout -- scripts の承認を求める（拒否の記録 /tmp/g/denied/k.json）"' \
      "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    wait_stop
    [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
    [ "$(rec_get 11 stop)" = stopped-seen ]
  done
}

@test "wait recorded state: owner and nonwaiting states never become stops even with a mark and question" {
  make_stub orca
  for pair in 'owner 主の返事待ち' 'owner 作業報告' 'parent 作業報告' 'parent 完了' 'startup 完了'; do
    put_record 11 stop=stopped
    put_turn 11 $pair
    put_chat 11 s1 "$(asked d1 "$(ago 300)")"
    wait_stop
    [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  done
}

@test "wait recorded state: missing null malformed or mismatched extensions do not use marks or logs" {
  make_stub orca
  local mutation f
  for mutation in 'del(.turn_input,.turn_state)' '.turn_state=null' '.turn_state=[]'     '.turn_input.generation=true' '.turn_state.generation=2' '.turn_state.session_id="other"'     '.turn_input.transcript_offset=-1' '.turn_input.transcript_path="relative"'     '.turn_state.summary=""' '.turn_state.summary="a\nb"' '.turn_state.recorded_at="2026-02-30T00:00:00Z"'; do
    put_record 11 stop=stopped
    put_turn 11
    f="$(rec_of 1122 11)"
    jq -c "$mutation" "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    put_chat 11 s1 "$(asked d1 "$(ago 300)")"
    wait_stop
    [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  done
}

# 記録のパス（<エピック o/r#E> <子 o/r#N>。既定はエピック oratta/claude-harness#1122 の子 <N> を番号だけで渡す形も可）
rec_of() {
  local e="$1" c="$2"
  case "$c" in *"#"*) ;; *) c="oratta/claude-harness#$c" ;; esac
  case "$e" in *"#"*) ;; *) e="oratta/claude-harness#$e" ;; esac
  printf '%s/%s-%s/%s-%s.json' "$EPIC_STATE_ROOT" "$(printf '%s' "${e%%#*}" | sed 's#/#.#')" "${e##*#}" \
    "$(printf '%s' "${c%%#*}" | sed 's#/#.#')" "${c##*#}"
}

# 子 <N>（エピック 1122）の記録の項目を読む
rec_get() { jq -r ".$2" "$(rec_of 1122 "$1")"; }

# 子 <N> の gh の <回数> 回目の呼び出しのときに、子 <N> の記録の項目を書き換える（<N> <回数> <項目>=<値>）。
# ポーリングの途中で子が印を付けたことの表現
on_poll() {
  local f; f="$(rec_of 1122 "$1")"
  printf 'jq -c --arg v %q %q %q > %q.tmp && mv %q.tmp %q\n' "${3#*=}" ".${3%%=*} = \$v" "$f" "$f" "$f" "$f" \
    > "$STUB_CFG/hook_$1_$2"
}

# 呼ばれたら必ず失敗（exit 99）し、呼び出しを ${STUB_LOG} に残すスタブを $GUARD_BIN に置く
guard_stub() {
  local name="$1"
  {
    echo '#!/bin/bash'
    echo "{ printf '%s' '$name'; printf ' %q' \"\$@\"; echo; } >> \"\$STUB_LOG\""
    echo "echo \"$name: guard stub (unstubbed call)\" >&2"
    echo 'exit 99'
  } > "$GUARD_BIN/$name"
  chmod +x "$GUARD_BIN/$name"
}

# 共通の前半（ログへの追記）と、名前ごとの返り値の処理を持つスタブを置く
make_stub() {
  local name="$1" body
  case "$name" in
    orca) body='
case "$1 $2" in
  "worktree current")
    rc=$(cat "$STUB_CFG/current_exit" 2>/dev/null || echo 0)
    [ "$rc" -eq 0 ] && cat "$STUB_CFG/current_json"
    exit "$rc" ;;
  "worktree list")
    lc=$(( $(cat "$STUB_CFG/listcount" 2>/dev/null || echo 0) + 1 ))
    echo "$lc" > "$STUB_CFG/listcount"
    rc=$(cat "$STUB_CFG/list_exit" 2>/dev/null || echo 0)
    if [ "$rc" -eq 0 ]; then
      if [ -e "$STUB_CFG/list_json_$lc" ]; then cat "$STUB_CFG/list_json_$lc"; else cat "$STUB_CFG/list_json"; fi
    fi
    exit "$rc" ;;
  "repo list")
    rc=$(cat "$STUB_CFG/repo_list_exit" 2>/dev/null || echo 0)
    if [ "$rc" -eq 0 ]; then
      if [ -e "$STUB_CFG/repo_list_json" ]; then cat "$STUB_CFG/repo_list_json"; else echo "{\"result\":{\"repos\":[]}}"; fi
    fi
    exit "$rc" ;;
  "worktree rm")
    cat "$STUB_CFG/rm_out" 2>/dev/null
    cat "$STUB_CFG/rm_err" >&2 2>/dev/null
    exit "$(cat "$STUB_CFG/rm_exit" 2>/dev/null || echo 0)" ;;
  "terminal close")
    cc=$(( $(cat "$STUB_CFG/closecount" 2>/dev/null || echo 0) + 1 ))
    echo "$cc" > "$STUB_CFG/closecount"
    if [ -e "$STUB_CFG/close_mkdir" ]; then mkdir -p "$(cat "$STUB_CFG/close_mkdir")"; fi
    if [ -e "$STUB_CFG/close_exit_$cc" ]; then exit "$(cat "$STUB_CFG/close_exit_$cc")"; fi
    exit "$(cat "$STUB_CFG/close_exit" 2>/dev/null || echo 0)" ;;
  "terminal list")
    issue=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --worktree) issue="${2##*issue-}"; shift ;;
      esac
      shift
    done
    rc=$(cat "$STUB_CFG/tlist_exit" 2>/dev/null || echo 0)
    if [ "$rc" -eq 0 ]; then
      if [ -e "$STUB_CFG/tlist_after_$issue" ] && [ -e "$STUB_CFG/sent_term-$issue" ]; then cat "$STUB_CFG/tlist_after_$issue"
      elif [ -e "$STUB_CFG/tlist_json_$issue" ]; then cat "$STUB_CFG/tlist_json_$issue"; else echo "{\"ok\":true,\"result\":{\"terminals\":[]}}"; fi
    fi
    exit "$rc" ;;
  "worktree set")
    echo "{\"ok\":true}"
    rc=$(cat "$STUB_CFG/set_exit" 2>/dev/null || echo 0)
    wt=""; cm=""; hasc=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --worktree) wt="$2"; shift ;;
        --comment) cm="$2"; hasc=1; shift ;;
      esac
      shift
    done
    if [ "$hasc" -eq 1 ]; then
      rc=$(cat "$STUB_CFG/set_comment_exit" 2>/dev/null || echo "$rc")
      if [ "$rc" -eq 0 ]; then
        case "$wt" in
          current) p=$(jq -r ".result.worktree.path // empty" "$STUB_CFG/current_json") ;;
          path:*) p="${wt#path:}" ;;
          *) p="" ;;
        esac
        for f in "$STUB_CFG"/current_json "$STUB_CFG"/list_json*; do
          [ -e "$f" ] || continue
          jq -c --arg p "$p" --arg c "$cm" \
            "if .result.worktree.path? == \$p then .result.worktree.comment = \$c else . end
             | if (.result.worktrees? | type) == \"array\" then .result.worktrees |= map(if .path == \$p then .comment = \$c else . end) else . end" \
            "$f" > "$f.tmp" && mv "$f.tmp" "$f"
        done
      fi
    fi
    exit "$rc" ;;
  "worktree create")
    issue=""; prompt=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --issue) issue="$2"; shift ;;
        --prompt) prompt="$2"; shift ;;
      esac
      shift
    done
    [ -n "$prompt" ] && printf "%s" "$prompt" > "$STUB_CFG/prompt_$issue"
    if [ -e "$STUB_CFG/create_json_$issue" ]; then
      cat "$STUB_CFG/create_json_$issue"
    else
      echo "{\"ok\":true,\"result\":{\"worktree\":{\"path\":\"/work/issue-$issue\"}}}"
    fi
    [ -e "$STUB_CFG/create_fail_$issue" ] && exit 1
    exit 0 ;;
  "terminal create")
    issue=""; cmd=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --worktree) issue="${2##*issue-}"; shift ;;
        --command) cmd="$2"; shift ;;
      esac
      shift
    done
    printf "%s" "$cmd" > "$STUB_CFG/tcmd_$issue"
    if [ -e "$STUB_CFG/run-codex-command" ]; then
      bash "$STUB_CFG/codex-child-shell" "$cmd" || exit 1
    fi
    if [ -e "$STUB_CFG/tcreate_json_$issue" ]; then
      cat "$STUB_CFG/tcreate_json_$issue"
    else
      echo "{\"ok\":true,\"result\":{\"terminal\":{\"handle\":\"term-$issue\"}}}"
    fi
    [ -e "$STUB_CFG/tcreate_fail_$issue" ] && exit 1
    exit 0 ;;
  "terminal show")
    [ "$3" = --terminal ] || exit 1
    jq -cn --arg handle "$4" "{result:{terminal:{handle:\$handle,ptyId:\"fixture-pty\",incarnationId:\"fixture-incarnation\",executionHostId:\"local\"}}}"
    exit 0 ;;
  "diagnostics memory")
    [ "${CODEX_PROCESS_CASE:-}" != unknown ] || exit 1
    pid=4000
    if [ "${CODEX_PROCESS_CASE:-}" = changed ] && [ -e "$STUB_CFG/identity-changed" ]; then pid=4600; fi
    jq -cn --argjson pid "$pid" "{result:{worktrees:[{sessions:[{sessionId:\"fixture-pty\",pid:\$pid}]}]}}"
    exit 0 ;;
  "terminal read")
    n=$(cat "$STUB_CFG/readcount" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$STUB_CFG/readcount"
    [ ! -e "$STUB_CFG/read_exit" ] || exit "$(cat "$STUB_CFG/read_exit")"
    if [ -e "$STUB_CFG/screen_$n" ]; then cat "$STUB_CFG/screen_$n"; else cat "$STUB_CFG/screen"; fi
    exit 0 ;;
  "terminal wait"|"terminal send")
    sub="$2"; handle=""; text=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --terminal) handle="$2"; shift ;;
        --text) text="$2"; shift ;;
      esac
      shift
    done
    if [ "$sub" = wait ]; then
      echo "{\"ok\":true}"
      exit "$(cat "$STUB_CFG/wait_exit_$handle" 2>/dev/null || echo 0)"
    fi
    printf "%s" "$text" > "$STUB_CFG/sent_$handle"
    [ ! -e "$STUB_CFG/hook_send_$handle" ] || bash "$STUB_CFG/hook_send_$handle"
    if [ -e "$STUB_CFG/send_json_$handle" ]; then
      cat "$STUB_CFG/send_json_$handle"
    else
      echo "{\"ok\":true,\"result\":{\"stages\":[\"input_accepted\",\"turn_started\"]}}"
    fi
    exit "$(cat "$STUB_CFG/send_exit_$handle" 2>/dev/null || echo 0)" ;;
esac
exit 0' ;;
    git) body='
if [ "$1" = "-C" ]; then
  cpath="$2"
  case "$cpath" in
    "${CODEX_TEST_MARKET_SOURCE-}"|"${EPIC_TEST_COMPARISON-}"|"${EPIC_TEST_NOT_CHECKOUT-}"|"${EPIC_TEST_NO_ORIGIN-}")
      exec /usr/bin/git "$@" ;;
  esac
  shift 2
  case "$1 ${2-}" in
    "remote get-url")
      of="$STUB_CFG/origin_for_$(printf "%s" "$cpath" | tr / _)"
      [ -e "$of" ] || exit 1
      cat "$of"; exit 0 ;;
    "fetch origin") exit "$(cat "$STUB_CFG/cfetch_exit" 2>/dev/null || echo 0)" ;;
    "status --porcelain")
      cat "$STUB_CFG/status_out" 2>/dev/null
      exit "$(cat "$STUB_CFG/status_exit" 2>/dev/null || echo 0)" ;;
    "-c core.quotePath=false")
      # launch の重なりの判定が読む子の差分（diff_<子の番号>。diff_fail_<子の番号> があれば失敗）
      [ "${3-}" = diff ] || exit 0
      dn="${cpath##*/issue-}"
      [ ! -e "$STUB_CFG/diff_fail_$dn" ] || exit 128
      cat "$STUB_CFG/diff_$dn" 2>/dev/null
      exit 0 ;;
    "rev-parse HEAD") cat "$STUB_CFG/head" 2>/dev/null || echo aaa111; exit 0 ;;
    "merge-base --is-ancestor") exit "$(cat "$STUB_CFG/ancestor_exit" 2>/dev/null || echo 0)" ;;
    "rev-parse --path-format=absolute")
      if [ -e "$STUB_CFG/commondir_out" ]; then cat "$STUB_CFG/commondir_out"; else echo /stub/common/.git; fi
      exit "$(cat "$STUB_CFG/commondir_exit" 2>/dev/null || echo 0)" ;;
    "worktree add")
      if [ -e "$STUB_CFG/codex-tmux" ]; then mkdir -p "$5"; fi
      exit 0 ;;
    "show-ref --verify") exit "$(cat "$STUB_CFG/show_ref_exit" 2>/dev/null || echo 1)" ;;
    "ls-remote origin"|"cat-file -e"|"worktree list"|"rev-parse --verify"|"update-ref -d") ;;
    *) exit 0 ;;
  esac
fi
case "$1 ${2-}" in
  "worktree list")
    wc=$(( $(cat "$STUB_CFG/wtcount" 2>/dev/null || echo 0) + 1 ))
    echo "$wc" > "$STUB_CFG/wtcount"
    [ -e "$STUB_CFG/wtlist_sleep" ] && /bin/sleep "$(cat "$STUB_CFG/wtlist_sleep")"
    [ -e "$STUB_CFG/wttip_$wc" ] && cp "$STUB_CFG/wttip_$wc" "$STUB_CFG/branch_tip"
    rc=$(cat "$STUB_CFG/wtlist_exit" 2>/dev/null || echo 0)
    if [ "$rc" -eq 0 ]; then
      if [ -e "$STUB_CFG/wtlist_out_$wc" ]; then cat "$STUB_CFG/wtlist_out_$wc"; else cat "$STUB_CFG/wtlist_out" 2>/dev/null; fi
    fi
    exit "$rc" ;;
  "rev-parse --verify")
    [ -e "$STUB_CFG/branch_tip" ] || exit 1
    cat "$STUB_CFG/branch_tip"; exit 0 ;;
  "ls-remote origin")
    if [ -e "$STUB_CFG/lsremote_out" ]; then cat "$STUB_CFG/lsremote_out"; else printf "ccc3330000000000000000000000000000000000\t%s\n" "$3"; fi
    exit "$(cat "$STUB_CFG/lsremote_exit" 2>/dev/null || echo 0)" ;;
  "cat-file -e")
    cc=$(( $(cat "$STUB_CFG/catfile_count" 2>/dev/null || echo 0) + 1 ))
    echo "$cc" > "$STUB_CFG/catfile_count"
    exit "$(cat "$STUB_CFG/catfile_exit_$cc" 2>/dev/null || cat "$STUB_CFG/catfile_exit" 2>/dev/null || echo 0)" ;;
  "update-ref -d")
    [ -e "$STUB_CFG/updref_advance" ] && cp "$STUB_CFG/updref_advance" "$STUB_CFG/branch_tip"
    [ "$(cat "$STUB_CFG/branch_tip" 2>/dev/null)" = "${4-}" ] || exit 1
    rc="$(cat "$STUB_CFG/branchd_exit" 2>/dev/null || echo 0)"
    [ "$rc" -eq 0 ] && rm -f "$STUB_CFG/branch_tip"
    exit "$rc" ;;
esac
if [ "$1 ${2-} ${3-}" = "remote get-url origin" ]; then
  [ -e "$STUB_CFG/origin_exit" ] && exit "$(cat "$STUB_CFG/origin_exit")"
  if [ -e "$STUB_CFG/origin_url" ]; then cat "$STUB_CFG/origin_url"; else echo git@github.com:oratta/claude-harness.git; fi
  exit 0
fi
case "$1" in
  rev-parse) cat "$STUB_CFG/toplevel"; exit 0 ;;
  fetch) exit "$(cat "$STUB_CFG/fetch_exit" 2>/dev/null || echo 0)" ;;
esac
exit 0' ;;
    gh) body='
if [ "$1 $2" = "api user" ]; then echo "stub-user"; exit 0; fi
# Dependency API fixture used by the child registration and parent re-read scenario.
case "${2-}" in
  */issues/[0-9]*)
    # launch が読む子 issue の本文。既定は issue ごとに別のパスの欄（body_<N> で差し替え、body_fail_<N> で失敗）。
    # 状態のポーリング（gh_<N>）の並びは消費しない
    if [ "$#" -eq 4 ] && [ "$3 $4" = "--jq .body" ]; then
      bn="${2##*/}"
      [ ! -e "$STUB_CFG/body_fail_$bn" ] || exit 1
      if [ -e "$STUB_CFG/body_$bn" ]; then cat "$STUB_CFG/body_$bn"
      else printf "## 触るファイル\n\n- \140stub/issue-%s.sh\140\n" "$bn"; fi
      exit 0
    fi ;;
esac
case "${2-}" in
  */dependencies/blocked_by)
    # 子ごとの blocked_by（blocked_<N>。blocked_fail_<N> があれば失敗）
    dn="${2%/dependencies/blocked_by}"; dn="${dn##*/}"
    if [ "$#" -eq 2 ]; then
      [ ! -e "$STUB_CFG/blocked_fail_$dn" ] || exit 1
      if [ -e "$STUB_CFG/blocked_$dn" ]; then cat "$STUB_CFG/blocked_$dn"; exit 0; fi
    fi
    if [ "${3-}" = -X ] && [ "${4-}" = POST ]; then
      [ "${6-}" = issue_id=22 ] || exit 1
      cp "$STUB_CFG/dependency_22" "$STUB_CFG/registered_dependency"
      cat "$STUB_CFG/registered_dependency"
    else
      if [ -e "$STUB_CFG/registered_dependency" ]; then
        jq -s . "$STUB_CFG/registered_dependency"
      else echo "[]"; fi
    fi
    exit 0 ;;
esac
case "$1 $2" in
  "api repos/"*/*)
    case "${2#repos/}" in
      */*/*) ;;
      *)
        rf="$STUB_CFG/repoinfo_$(printf "%s" "${2#repos/}" | tr / _)"
        rc=$(cat "$STUB_CFG/repoinfo_exit" 2>/dev/null || echo 0)
        if [ "$rc" -eq 0 ]; then
          if [ -e "$rf" ]; then cat "$rf"; else echo "{\"permissions\":{\"push\":true},\"default_branch\":\"main\"}"; fi
        fi
        exit "$rc" ;;
    esac ;;
esac
if [ "$1 $2" = "issue comment" ]; then
  cbody=""; prev=""
  for a in "$@"; do [ "$prev" = "--body" ] && cbody="$a"; prev="$a"; done
  printf "%s\n---\n" "$cbody" >> "$STUB_CFG/comment_$3"
  rc="$(cat "$STUB_CFG/comment_exit_$3" 2>/dev/null || cat "$STUB_CFG/comment_exit" 2>/dev/null || echo 0)"
  [ "$rc" -eq 0 ] && echo "https://github.com/o/r/issues/$3#issuecomment-1"
  exit "$rc"
fi
if [ "$1 $2" = "pr list" ]; then
  for a in "$@"; do
    if [ "$a" = "--search" ]; then
      cat "$STUB_CFG/pr_search_out" 2>/dev/null
      exit "$(cat "$STUB_CFG/pr_search_exit" 2>/dev/null || echo 0)"
    fi
    if [ "$a" = "all" ]; then
      cat "$STUB_CFG/pr_all_out" 2>/dev/null
      exit "$(cat "$STUB_CFG/pr_all_exit" 2>/dev/null || echo 0)"
    fi
  done
  cat "$STUB_CFG/pr_out" 2>/dev/null
  exit "$(cat "$STUB_CFG/pr_exit" 2>/dev/null || echo 0)"
fi
# stop-judge の --paginate 付きコメント取得（生 JSON）。
if [ "$1 $2" = "api --paginate" ] && [ "$#" -eq 3 ]; then
  issue="${3%/comments}"; issue="${issue##*/}"
  cat "$STUB_CFG/comments_$issue" 2>/dev/null || echo "[]"
  exit 0
fi
case "${2-}" in
  */comments)
    # Raw paginated JSON is used by keepalive. Existing --jq fixtures below
    # already contain the query result, and must retain their sequence behavior.
    if [ "$#" -eq 3 ]; then
      issue="${2%/comments}"; issue="${issue##*/}"
      [ ! -e "$STUB_CFG/comments_exit" ] || exit "$(cat "$STUB_CFG/comments_exit")"
      cat "$STUB_CFG/comments_$issue" 2>/dev/null || echo "[]"
      exit 0
    fi ;;
  */pulls/[0-9]*)
    # wait の区切りの PR の確かめ（#2011。gh api repos/<o>/<r>/pulls/<P>）。pull_<P> を返し、pull_fail_<P> で失敗する
    if [ "$#" -eq 2 ] && [ "$1" = api ]; then
      pn="${2##*/}"
      [ ! -e "$STUB_CFG/pull_fail_$pn" ] || { echo "gh: mock failure for pull $pn" >&2; exit 1; }
      cat "$STUB_CFG/pull_$pn" 2>/dev/null || echo "{\"merged\":false,\"state\":\"open\"}"
      exit 0
    fi ;;
  */issues/[0-9]*)
    # wait の判断し直しが版を読む呼び出し（gh api <issue>、--jq なし）。issue_<N> を返し、
    # issue_fail_<N> があれば失敗する。状態のポーリング（--jq .state）の並びは消費しない
    if [ "$#" -eq 2 ] && [ "$1" = api ]; then
      issue="${2##*/}"
      [ ! -e "$STUB_CFG/issue_fail_$issue" ] || { echo "gh: mock failure for issue read $issue" >&2; exit 1; }
      cat "$STUB_CFG/issue_$issue" 2>/dev/null \
        || echo "{\"updated_at\":\"2026-01-01T00:00:00Z\",\"body\":\"\",\"author_association\":\"OWNER\"}"
      exit 0
    fi ;;
esac
n="${2##*/}"
count=$(( $(cat "$STUB_CFG/ghcount_$n" 2>/dev/null || echo 0) + 1 ))
echo "$count" > "$STUB_CFG/ghcount_$n"
[ -e "$STUB_CFG/hook_${n}_$count" ] && bash "$STUB_CFG/hook_${n}_$count"
total=$(wc -l < "$STUB_CFG/gh_$n" | tr -d " ")
idx="$count"
[ "$idx" -gt "$total" ] && idx="$total"
val=$(sed -n "${idx}p" "$STUB_CFG/gh_$n")
[ "$val" = "FAIL" ] && { echo "gh: mock failure for issue $n (poll $count)" >&2; exit 1; }
echo "$val"
exit 0' ;;
    tmux) body='
case "$1" in
  new-window)
    cat "$STUB_CFG/new_window_out" 2>/dev/null || echo %5
    exit "$(cat "$STUB_CFG/new_window_exit" 2>/dev/null || echo 0)" ;;
  send-keys)
    if [ "$4" = -l ] && [ -e "$STUB_CFG/codex-tmux" ]; then
      case "$6" in
        CLAUDE_ACCOUNTS_FILE=*|"bash "*) bash "$STUB_CFG/codex-child-shell" "$6" ;;
        *) [ -e "$STUB_CFG/no-codex-input" ] || bash "$STUB_CFG/codex-input" "$6" ;;
      esac
      exit $?
    fi
    # -l で打った文を、子の会話ログ（tmux_log_file）に user の行として残す（送信の確かめ）
    if [ "$4" = -l ] && [ -e "$STUB_CFG/tmux_log_file" ]; then
      jq -cn --arg c "$6" "{type: \"user\", timestamp: \"2999-01-01T00:00:00\", message: {role: \"user\", content: \$c}}" >> "$(cat "$STUB_CFG/tmux_log_file")"
    fi
    exit 0 ;;
  capture-pane)
    if [ -e "$STUB_CFG/codex-tmux" ]; then cat "$STUB_CFG/screen"; else echo "  ? for shortcuts"; fi ;;
  display-message)
    if [[ "${*: -1}" == *pane_pid* ]]; then echo "4000 /dev/ttys001"; exit 0; fi
    if [ -e "$STUB_CFG/codex-tmux" ]; then
      if [ -e "$STUB_CFG/no-codex-ready" ]; then echo bash; else echo codex; fi
    else echo node; fi ;;
  list-panes) cat "$STUB_CFG/panes" 2>/dev/null ;;
  kill-pane) : > "$STUB_CFG/panes" ;;
esac
exit 0' ;;
    sleep) body='exit 0' ;;
    sysctl) body='
[ "$*" = "-n hw.memsize" ] || exit 1
[ -e "$STUB_CFG/memsize" ] || { echo "sysctl: unknown oid" >&2; exit 1; }
cat "$STUB_CFG/memsize"
exit "$(cat "$STUB_CFG/sysctl_exit" 2>/dev/null || echo 0)"' ;;
  esac
  {
    echo '#!/bin/bash'
    echo "{ printf '%s' '$name'; printf ' %q' \"\$@\"; echo; } >> \"\$STUB_LOG\""
    echo "$body"
  } > "$STUB_BIN/$name"
  chmod +x "$STUB_BIN/$name"
}

# stdout だけを $output に取る（stderr は別ファイル）
dispatch() { PATH="$STUB_BIN:/usr/bin:/bin" "$SCRIPT" "$@" 2>"$BATS_TEST_TMPDIR/stderr"; }

# jq の無い PATH で走らせる（スタブのほかは bash と cat だけ）
dispatch_nojq() {
  local d="$BATS_TEST_TMPDIR/nojq"
  mkdir -p "$d"
  ln -sf "$(command -v bash)" "$d/bash"
  ln -sf "$(command -v cat)" "$d/cat"
  PATH="$STUB_BIN:$d" "$SCRIPT" "$@" 2>"$BATS_TEST_TMPDIR/stderr"
}

# 区切りの PR（本文の最初の参照が Refs #11）だけがマージ済み、を gh pr list のスタブに置く。
# 子の記録に split_wait は無いので、epic-dispatch.sh はこれを読まない（#1993）
split_pr_merged_11() {
  printf '%s\n' '[{"number":501,"state":"MERGED","body":"Refs #11","headRefName":"oratta/issue-11"}]' > "$STUB_CFG/pr_out"
  cp "$STUB_CFG/pr_out" "$STUB_CFG/pr_all_out"
  cp "$STUB_CFG/pr_out" "$STUB_CFG/pr_search_out"
}

# 子 N の gh の返り値の並びを置く（1 引数 1 呼び出し）
gh_seq() { local n="$1"; shift; printf '%s\n' "$@" > "$STUB_CFG/gh_$n"; }

# ログの呼び出し回数（grep -c が 0 件で exit 1 になるのを吸収する）
calls() { LC_ALL=C grep -c -- "$1" "$STUB_LOG" || true; }

# 前方一致（失敗したら両方を出す）
starts_with() {
  case "$1" in
    "$2"*) return 0 ;;
  esac
  echo "expected prefix: $2" >&2
  echo "actual:          $1" >&2
  return 1
}

# エピック oratta/claude-harness#<E> の禁止の一覧（epic.txt）を先に置き、launch の init が一覧の作成を
# エピックに投稿しないようにする（gh の呼び出し数・コメント件数を数えるテストだけが呼ぶ）
denylist_ready() {
  local d="$EPIC_STATE_ROOT/oratta.claude-harness-$1/denylist"
  mkdir -p "$d"
  grep -v '^#' "$PLUGIN_DIR/scripts/denylist-presets/default.txt" > "$d/epic.txt"
}

# 起動コマンドに付く子の禁止の一覧のコピーの代入（エピック oratta/claude-harness#<E> の子 #<N>。末尾に空白）
dl_q() { printf "EPIC_DENYLIST_FILE='%s' " "$EPIC_STATE_ROOT/oratta.claude-harness-$1/denylist/oratta.claude-harness-$2.txt"; }

# 一覧の 1 件（<N> <workspaceStatus> [parentWorktreeId] [repoId] [isArchived] [comment]）。パスは実在のディレクトリ
wt_entry() {
  local n="$1" st="$2" par="${3-repo-a::/work/parent}" repo="${4-repo-a}" arch="${5-false}" cm="${6-}"
  local p="$BATS_TEST_TMPDIR/work/issue-$n"
  mkdir -p "$p"
  printf '{"id":"%s::%s","repoId":"%s","path":"%s","branch":"refs/heads/oratta/issue-%s","linkedIssue":%s,"isArchived":%s,"isMainWorktree":false,"workspaceStatus":"%s","parentWorktreeId":"%s","comment":"%s"}' \
    "$repo" "$p" "$repo" "$p" "$n" "$n" "$arch" "$st" "$par" "$cm"
}

# 一覧を置く（引数は wt_entry の出力。<file> の既定は list_json）
set_list() { local f="$1"; shift; local IFS=,; printf '{"result":{"worktrees":[%s]}}\n' "$*" > "$STUB_CFG/$f"; }

# 今のワークツリー（id と linkedIssue を持つ。2 番目の引数はコメント欄。既定は空）
set_current() {
  printf '{"result":{"worktree":{"id":"repo-a::/work/parent","repoId":"repo-a","path":"/work/parent","linkedIssue":%s,"comment":"%s"}}}\n' "$1" "${2-}" > "$STUB_CFG/current_json"
}

# 今のワークツリーを、親ワークツリー（linkedIssue が <1>。null も可）を持つ子にする
set_child_of() {
  printf '%s\n' '{"result":{"worktree":{"id":"repo-a::/work/issue-460","repoId":"repo-a","path":"/work/issue-460","linkedIssue":460,"parentWorktreeId":"repo-a::/work/parent"}}}' > "$STUB_CFG/current_json"
  printf '{"result":{"worktrees":[{"id":"repo-a::/work/parent","repoId":"repo-a","path":"/work/parent","linkedIssue":%s,"isArchived":false,"parentWorktreeId":null}]}}\n' "$1" > "$STUB_CFG/list_json"
}

# ログで最初に一致した行の番号
first_line() { LC_ALL=C awk -v re="$1" '$0 ~ re { print NR; exit }' "$STUB_LOG"; }

# reap の条件をすべて満たす子 11 の環境
reap_ready() {
  make_stub orca
  put_record 11 status=done
  echo aaa111 > "$STUB_CFG/pr_out"
}

# PR の無い子 11 の環境（reap_ready から merged PR を消し、issue 11 を closed にする）
reap_prless_ready() {
  reap_ready
  : > "$STUB_CFG/pr_out"
  gh_seq 11 closed
}

# SKILL.md の「## <見出し>」から次の「## 」まで
# 第 2 引数で読むファイルを変えられる（既定は SKILL.md）
section() {
  if [ "$1" = 'エピックの扱い' ] && [ "${2:-}" = "$EPIC" ]; then cat "$EPIC"; return; fi
  awk -v h="## $1" 'index($0, h)==1 && $0 !~ /^### /{f=1; print; next} /^## /{f=0} f' "${2:-$SKILL}"; }
# epic-loop.md を含む場面別手順の全文集合
run_section() { cat "$EPIC"; }

epic_step() {
  local number=$1
  awk -v start="^$number\\. " '
    $0 ~ start { reading=1; print; next }
    reading && /^[^[:space:]]/ { exit }
    reading { print }
  ' "$PLUGIN_DIR/skills/develop/references/epic-loop.md"
}


# --- route ---

@test "route: without orca on PATH, two children go to subagent" {
  run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "subagent" ]
}

@test "route: orca present but not an Orca-managed worktree goes to subagent" {
  make_stub orca
  echo 1 > "$STUB_CFG/current_exit"
  run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "subagent" ]
}

@test "route: one child under Orca goes to orca" {
  make_stub orca
  run dispatch route 11
  [ "$status" -eq 0 ]
  [ "$output" = "orca" ]
  [ "$(calls '^orca worktree current')" -eq 1 ]
}

@test "route: one child without orca on PATH goes to subagent" {
  run dispatch route 11
  [ "$status" -eq 0 ]
  [ "$output" = "subagent" ]
}

@test "route: one child outside an Orca-managed worktree goes to subagent" {
  make_stub orca
  echo 1 > "$STUB_CFG/current_exit"
  run dispatch route 11
  [ "$status" -eq 0 ]
  [ "$output" = "subagent" ]
}

@test "route: no children under Orca still goes to subagent" {
  make_stub orca
  run dispatch route
  [ "$status" -eq 0 ]
  [ "$output" = "subagent" ]
}

@test "route: EPIC_DISPATCH_PARENT_EPIC with one child is nested without calling orca" {
  make_stub orca
  EPIC_DISPATCH_PARENT_EPIC=420 run dispatch route 11
  [ "$status" -eq 0 ]
  [ "$output" = "nested" ]
  [ "$(calls '^orca')" -eq 0 ]
}

@test "route: two children under Orca go to orca" {
  make_stub orca
  run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "orca" ]
  [ "$(calls '^orca worktree current')" -eq 1 ]
}

@test "route: a non-numeric child is rejected" {
  make_stub orca
  run dispatch route '#12' 13
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "route: EPIC_DISPATCH_PARENT_EPIC goes to nested without calling orca" {
  make_stub orca
  EPIC_DISPATCH_PARENT_EPIC=420 run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "nested" ]
  [ "$(calls '^orca ')" -eq 0 ]
}

@test "route: EPIC_DISPATCH_PARENT_EPIC still rejects a non-numeric child" {
  make_stub orca
  EPIC_DISPATCH_PARENT_EPIC=420 run dispatch route '#11'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
}

@test "route: EPIC_DISPATCH_PARENT_EPIC prints the parent epic on stderr" {
  make_stub orca
  EPIC_DISPATCH_PARENT_EPIC=420 run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "nested" ]
  grep -qxF 'parent epic: #420' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca ')" -eq 0 ]
}

# spec: dev-workflow-epic-state（子の側は今いるワークツリーのパスで自分の記録を探す）

@test "route: a worktree with a state record goes to nested without the variable or the Orca list" {
  make_stub orca
  put_record 460
  echo "$BATS_TEST_TMPDIR/work/issue-460" > "$STUB_CFG/toplevel"
  run dispatch route 5
  [ "$status" -eq 0 ]
  [ "$output" = "nested" ]
  grep -qxF 'parent epic: #1122' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca worktree list')" -eq 0 ]
  run dispatch route
  [ "$status" -eq 0 ]
  [ "$output" = "nested" ]
}

@test "route: a record whose epic is in another repository prints the epic with its repository" {
  make_stub orca
  put_record 460 epic=genetta-inc/flatmate#1500
  echo "$BATS_TEST_TMPDIR/work/issue-460" > "$STUB_CFG/toplevel"
  run dispatch route 5
  [ "$output" = "nested" ]
  grep -qxF 'parent epic: genetta-inc/flatmate#1500' "$BATS_TEST_TMPDIR/stderr"
}

@test "route: Orca's parentWorktreeId alone does not make a child" {
  make_stub orca
  set_child_of 420
  run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "orca" ]
  [ "$(calls '^orca worktree list')" -eq 0 ]
}

@test "route: an unreadable record is not a candidate and the route is as before" {
  make_stub orca
  put_record 460
  echo '{' > "$(rec_of 1122 460)"
  echo "$BATS_TEST_TMPDIR/work/issue-460" > "$STUB_CFG/toplevel"
  run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "orca" ]
  grep -qF "$(rec_of 1122 460)" "$BATS_TEST_TMPDIR/stderr"
}

@test "route: without jq the record is not read and the route is as before" {
  make_stub orca
  put_record 460
  echo "$BATS_TEST_TMPDIR/work/issue-460" > "$STUB_CFG/toplevel"
  run dispatch_nojq route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "orca" ]
}

@test "route: a record of another worktree does not make this one a child" {
  make_stub orca
  put_record 460
  run dispatch route 11 12
  [ "$output" = "orca" ]
  [ "$(calls '^orca worktree current')" -eq 1 ]
}

# --- launch ---

@test "launch: call order is current, toplevel, origin, fetch, set, list, then body, create, terminal create, wait and send per child" {
  denylist_ready 400
  make_stub orca
  run dispatch launch 400 11 12
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "launched 11" ]
  [ "${lines[1]}" = "launched 12" ]
  [ "${#lines[@]}" -eq 2 ]
  log=()
  while IFS= read -r l; do log+=("$l"); done < "$STUB_LOG"
  [ "${#log[@]}" -eq 18 ]
  [ "${log[0]}" = "orca worktree current --json" ]
  [ "${log[1]}" = "git rev-parse --show-toplevel" ]
  [ "${log[2]}" = "git remote get-url origin" ]
  [ "${log[3]}" = "git fetch origin main" ]
  [ "${log[4]}" = "orca worktree set --worktree path:/work/parent --issue 400" ]
  [ "${log[5]}" = "orca worktree list --json" ]
  case "${log[6]}" in 'gh api repos/'*'/issues/11 --jq .body') ;; *) echo "${log[6]}" >&2; false ;; esac
  [ "${log[7]}" = "orca worktree create --name issue-11 --issue 11 --base-branch origin/main --parent-worktree path:/work/parent --json" ]
  [ "${log[8]}" = "orca terminal list --worktree path:/work/issue-11 --json" ]
  starts_with "${log[9]}" "orca terminal create --worktree path:/work/issue-11 --command "
  case "${log[9]}" in *' --json') ;; *) echo "terminal create must end with --json" >&2; false ;; esac
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 ${CLD_Q} --settings '{\"idleCompaction\":false}' --model 'opus' --prompt-suggestions false" ]
  [ "${log[10]}" = "orca terminal wait --terminal term-11 --for tui-idle --timeout-ms 60000 --json" ]
  starts_with "${log[11]}" "orca terminal send --terminal term-11 --text "
  case "${log[11]}" in *' --enter --wait-submit 30 --json') ;; *) echo "send must end with --enter --wait-submit 30 --json" >&2; false ;; esac
  case "${log[12]}" in 'gh api repos/'*'/issues/12 --jq .body') ;; *) echo "${log[12]}" >&2; false ;; esac
  [ "${log[13]}" = "orca worktree create --name issue-12 --issue 12 --base-branch origin/main --parent-worktree path:/work/parent --json" ]
  [ "${log[14]}" = "orca terminal list --worktree path:/work/issue-12 --json" ]
  starts_with "${log[15]}" "orca terminal create --worktree path:/work/issue-12 --command "
  [ "${log[16]}" = "orca terminal wait --terminal term-12 --for tui-idle --timeout-ms 60000 --json" ]
  starts_with "${log[17]}" "orca terminal send --terminal term-12 --text "
  [ "$(calls ' --prompt ')" -eq 0 ]
  [ "$(calls '--agent')" -eq 0 ]
}

# worktree create が空のシェルの端末（Terminal 1）を 1 つ作る実物の Orca の場面
@test "launch: the shell terminal from worktree create is reused, so the child has exactly one terminal running the session" {
  make_stub orca
  set_terms 11 term-11
  mv "$STUB_CFG/tlist_json_11" "$STUB_CFG/tlist_after_11"
  set_terms 11 term-11:shell
  run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "launched 11" ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  # 起動コマンドを同じ端末に打ち込み、そのあと指示を送る。環境変数の意味は従来の terminal create と同じ
  first_send="$(grep -m1 '^orca terminal send --terminal term-11 ' "$STUB_LOG")"
  case "$first_send" in *"EPIC_DISPATCH_PARENT_EPIC=400"*"/bin/cld"*"--settings"*"idleCompaction"*":false"*"--model"*" --enter --json") ;; *) echo "$first_send" >&2; false ;; esac
  case "$first_send" in *CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS*) echo "$first_send" >&2; false ;; esac
  [ "$(calls '^orca terminal send --terminal term-11 ')" -eq 2 ]
  [ "$(calls '^orca terminal wait --terminal term-11 --for tui-idle')" -eq 1 ]
  case "$(cat "$STUB_CFG/sent_term-11")" in "/develop #11 "*) ;; *) false ;; esac
  # 最後の端末一覧は 1 行で、その端末が Claude Code
  [ "$(jq '.result.terminals | length' "$STUB_CFG/tlist_after_11")" -eq 1 ]
  [ "$(jq -r '.result.terminals[0].agentIdentity' "$STUB_CFG/tlist_after_11")" = claude ]
}

@test "launch: the shell terminal never becomes Claude Code means failed without a second terminal" {
  make_stub orca
  set_terms 11 term-11:shell
  EPIC_DISPATCH_READY_TIMEOUT_MS=2000 run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "failed 11" ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal wait')" -eq 0 ]
  grep -qF 'did not become Claude Code' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: a second terminal appearing after the start command is typed is failed without sending the prompt" {
  make_stub orca
  set_terms 11 term-11 term-x:shell
  mv "$STUB_CFG/tlist_json_11" "$STUB_CFG/tlist_after_11"
  set_terms 11 term-11:shell
  run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "failed 11" ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal wait')" -eq 0 ]
  [ "$(calls '^orca terminal send --terminal term-11 ')" -eq 1 ]
  grep -qF 'terminals' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: two or more terminals in the new worktree is failed without creating another" {
  make_stub orca
  set_terms 11 term-11:shell term-x
  run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "failed 11" ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
}

@test "launch: an unreadable terminal list is failed without creating a terminal" {
  make_stub orca
  echo 1 > "$STUB_CFG/tlist_exit"
  run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "failed 11" ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
}

@test "launch: EPIC_DISPATCH_MODEL changes the model passed to --model" {
  make_stub orca
  EPIC_DISPATCH_MODEL='opus[1m]' run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 ${CLD_Q} --settings '{\"idleCompaction\":false}' --model 'opus[1m]' --prompt-suggestions false" ]
}

@test "launch: EPIC_DISPATCH_CLAUDE_CMD preserves the command prefix" {
  make_stub orca
  EPIC_DISPATCH_CLAUDE_CMD='cld-account b' run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 cld-account b --settings '{\"idleCompaction\":false}' --model 'opus' --prompt-suggestions false" ]
}

# --- 起動コマンドの既定（bin/cld の絶対パス）と CLD_DEFAULT_ARGS の受け渡し（#1232） ---

@test "launch: without an executable bin/cld next to scripts the default falls back to cld and says so on stderr" {
  make_stub orca
  mkdir -p "$BATS_TEST_TMPDIR/old" && cp -R "$PLUGIN_DIR/scripts" "$BATS_TEST_TMPDIR/old/scripts"
  run env PATH="$STUB_BIN:/usr/bin:/bin" sh -c "\"$BATS_TEST_TMPDIR/old/scripts/epic-dispatch.sh\" launch 400 11 12 2>\"$BATS_TEST_TMPDIR/stderr\""
  [ "$status" -eq 0 ]
  starts_with "$(cat "$STUB_CFG/tcmd_11")" "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 cld --settings"
  [ "$(grep -cF 'bin/cld is not executable' "$BATS_TEST_TMPDIR/stderr")" -eq 1 ]
}

@test "launch: without CLD_DEFAULT_ARGS the permission-prompt warning is printed once, and not with EPIC_DISPATCH_CLAUDE_CMD or a value set" {
  make_stub orca
  run dispatch launch 400 11 12
  [ "$status" -eq 0 ]
  [ "$(grep -cF 'CLD_DEFAULT_ARGS is not set' "$BATS_TEST_TMPDIR/stderr")" -eq 1 ]
  EPIC_DISPATCH_CLAUDE_CMD=mycld run dispatch launch 400 11
  ! grep -qF 'CLD_DEFAULT_ARGS is not set' "$BATS_TEST_TMPDIR/stderr" || return 1
  CLD_DEFAULT_ARGS='--remote-control' run dispatch launch 400 11
  ! grep -qF 'CLD_DEFAULT_ARGS is not set' "$BATS_TEST_TMPDIR/stderr" || return 1
}

@test "launch: the default command is the absolute bin/cld in single quotes, not the cld shell function" {
  make_stub orca
  run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
  [ -x "${PLUGIN_DIR}/bin/cld" ]
  cmd="$(cat "$STUB_CFG/tcmd_11")"
  starts_with "$cmd" "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 ${CLD_Q} --settings"
}

@test "launch: CLD_DEFAULT_ARGS of the parent goes right after EPIC_DISPATCH_PARENT_EPIC (Orca)" {
  make_stub orca
  CLD_DEFAULT_ARGS='--dangerously-skip-permissions --remote-control' run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 CLD_DEFAULT_ARGS='--dangerously-skip-permissions --remote-control' ${CLD_Q} --settings '{\"idleCompaction\":false}' --model 'opus' --prompt-suggestions false" ]
}

@test "launch: without CLD_DEFAULT_ARGS or with an empty one no assignment is added" {
  make_stub orca
  run dispatch launch 400 11
  [ "$status" -eq 0 ]
  case "$(cat "$STUB_CFG/tcmd_11")" in *CLD_DEFAULT_ARGS*) false ;; *) true ;; esac
  CLD_DEFAULT_ARGS= run dispatch launch 400 12
  [ "$status" -eq 0 ]
  case "$(cat "$STUB_CFG/tcmd_12")" in *CLD_DEFAULT_ARGS*) false ;; *) true ;; esac
}

@test "launch: CLD_DEFAULT_ARGS with a single quote is passed through shq intact" {
  make_stub orca
  CLD_DEFAULT_ARGS="--note it's" run dispatch launch 400 11
  [ "$status" -eq 0 ]
  cmd="$(cat "$STUB_CFG/tcmd_11")"
  starts_with "$cmd" "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 CLD_DEFAULT_ARGS='--note it'\\''s' "
}

@test "launch: an EPIC_DISPATCH_CLAUDE_CMD override still takes the CLD_DEFAULT_ARGS assignment" {
  make_stub orca
  CLD_DEFAULT_ARGS='--remote-control' EPIC_DISPATCH_CLAUDE_CMD='cld-account b' run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 CLD_DEFAULT_ARGS='--remote-control' cld-account b --settings '{\"idleCompaction\":false}' --model 'opus' --prompt-suggestions false" ]
}

@test "reply: the relaunch command carries the parent's CLD_DEFAULT_ARGS too" {
  reply_ready
  CLD_DEFAULT_ARGS='--remote-control' run dispatch reply --as parent 400 11 '推奨どおり'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "relaunched 11" ]
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 1122 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 CLD_DEFAULT_ARGS='--remote-control' ${CLD_Q} --settings '{\"idleCompaction\":false}' --model 'opus' --prompt-suggestions false" ]
}

@test "launch: the Orca command runs from a non-login sh with no cld on PATH and the flags reach claude" {
  make_stub orca
  CLD_DEFAULT_ARGS='--dangerously-skip-permissions --remote-control' run dispatch launch 400 11
  [ "$status" -eq 0 ]
  mkdir -p "${BATS_TEST_TMPDIR}/e2e/scripts" "${BATS_TEST_TMPDIR}/e2e/bin"
  printf '#!/usr/bin/env bash\nexit 0\n' > "${BATS_TEST_TMPDIR}/e2e/scripts/usage-probe.sh"
  printf '#!/usr/bin/env bash\necho\n' > "${BATS_TEST_TMPDIR}/e2e/scripts/select-account.sh"
  printf '#!/usr/bin/env bash\nprintf "<%%s>\\n" "$@" > "$E2E_ARGS"\n' > "${BATS_TEST_TMPDIR}/e2e/bin/claude"
  chmod +x "${BATS_TEST_TMPDIR}/e2e/scripts/"*.sh "${BATS_TEST_TMPDIR}/e2e/bin/claude"
  # 親の CLD_DEFAULT_ARGS を落とした環境で、起動コマンドの文字列だけを非ログインの sh で実行する
  run env -u CLD_DEFAULT_ARGS PATH="${BATS_TEST_TMPDIR}/e2e/bin:/usr/bin:/bin" E2E_ARGS="${BATS_TEST_TMPDIR}/e2e/args" \
    CLAUDE_HARNESS_SCRIPTS="${BATS_TEST_TMPDIR}/e2e/scripts" sh -c "$(cat "$STUB_CFG/tcmd_11")"
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$(tr '\n' ' ' < "${BATS_TEST_TMPDIR}/e2e/args")" = "<--dangerously-skip-permissions> <--remote-control> <--settings> <{\"idleCompaction\":false}> <--model> <opus> <--prompt-suggestions> <false> " ]
}

@test "tmux launch: CLD_DEFAULT_ARGS of the parent is typed into the child's window" {
  tmux_env
  tmux_log_for /stub/common/.claude/worktrees/issue-11
  CLD_DEFAULT_ARGS='--remote-control' run dispatch launch 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "launched 11" ]
  typed="$(jq -r 'select(.type == "user") | .message.content' "$(cat "$STUB_CFG/tmux_log_file")" | head -n 1)"
  [ "$typed" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 CLD_DEFAULT_ARGS='--remote-control' ${CLD_Q} --settings '{\"idleCompaction\":false}' --model 'opus' --prompt-suggestions false" ]
}

@test "tmux launch: without CLD_DEFAULT_ARGS no assignment is typed" {
  tmux_env
  tmux_log_for /stub/common/.claude/worktrees/issue-11
  run dispatch launch 400 11
  [ "$status" -eq 0 ]
  run grep -F 'CLD_DEFAULT_ARGS' "$STUB_LOG"
  [ "$status" -eq 1 ]
}


@test "launch: an empty EPIC_DISPATCH_CLAUDE_CMD creates nothing" {
  make_stub orca
  EPIC_DISPATCH_CLAUDE_CMD= run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "$(calls 'worktree create')" -eq 0 ]
}

@test "launch: an empty EPIC_DISPATCH_MODEL creates nothing" {
  make_stub orca
  EPIC_DISPATCH_MODEL= run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "$(calls 'worktree create')" -eq 0 ]
}

# EPIC_DISPATCH_IDLE_COMPACT_MIN_TOKENS は読まない（設定されていても値を検査せず、起動コマンドを変えない）
launch_ignores_idle_compact() {
  make_stub orca
  EPIC_DISPATCH_IDLE_COMPACT_MIN_TOKENS="$1" run dispatch launch 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "launched 11" ]
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 ${CLD_Q} --settings '{\"idleCompaction\":false}' --model 'opus' --prompt-suggestions false" ]
}

@test "launch: the child command turns off idle compaction and has no CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS" {
  make_stub orca
  run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 400 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 ${CLD_Q} --settings '{\"idleCompaction\":false}' --model 'opus' --prompt-suggestions false" ]
  run grep -F 'CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS' "$STUB_LOG"; [ "$status" -eq 1 ]
}

@test "launch: EPIC_DISPATCH_IDLE_COMPACT_MIN_TOKENS=150000 does not change the command" {
  launch_ignores_idle_compact 150000
}

@test "launch: an empty EPIC_DISPATCH_IDLE_COMPACT_MIN_TOKENS does not change the command" {
  launch_ignores_idle_compact ''
}

@test "launch: a non-numeric EPIC_DISPATCH_IDLE_COMPACT_MIN_TOKENS does not change the command" {
  launch_ignores_idle_compact 120k
}

@test "launch: a failing terminal create is failed and prints the terminal create and send commands" {
  make_stub orca
  touch "$STUB_CFG/tcreate_fail_11"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "failed 11" ]
  [ "${lines[1]}" = "launched 12" ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(calls '^orca terminal wait ')" -eq 1 ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
  grep -F 'orca terminal create --worktree path:/work/issue-11' "$BATS_TEST_TMPDIR/stderr" | grep -qF "/bin/cld'\\'' --settings"
  grep -F 'orca terminal send' "$BATS_TEST_TMPDIR/stderr" | grep -qF '/develop #11'
  grep -qF -- '--terminal <handle from create>' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: the recreate hint first tells to check for a terminal already running there" {
  make_stub orca
  touch "$STUB_CFG/tcreate_fail_11"
  run dispatch launch 420 11
  [ "$status" -eq 1 ]
  chk="$(grep -nF 'orca terminal list --worktree path:/work/issue-11 --json' "$BATS_TEST_TMPDIR/stderr" | head -1 | cut -d: -f1)"
  mk="$(grep -nF 'create: orca terminal create --worktree' "$BATS_TEST_TMPDIR/stderr" | head -1 | cut -d: -f1)"
  [ -n "$chk" ]
  [ -n "$mk" ]
  [ "$chk" -lt "$mk" ]
}

@test "launch: the recreate command carries the EPIC_DISPATCH_PARENT_EPIC prefix" {
  make_stub orca
  touch "$STUB_CFG/tcreate_fail_11"
  run dispatch launch 420 11
  [ "$status" -eq 1 ]
  grep -F 'orca terminal create --worktree path:/work/issue-11' "$BATS_TEST_TMPDIR/stderr" \
    | grep -qF -- "--command 'EPIC_DISPATCH_PARENT_EPIC=420 "
}

@test "launch: EPIC_DISPATCH_PARENT_EPIC creates nothing and calls neither orca nor git" {
  make_stub orca
  EPIC_DISPATCH_PARENT_EPIC=420 run dispatch launch 460 11 12
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^orca ')" -eq 0 ]
  [ "$(calls '^git ')" -eq 0 ]
  grep -qF '420' "$BATS_TEST_TMPDIR/stderr"
  grep -qF 'child epics are not expanded here' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: a session whose worktree has a state record creates nothing, before origin, fetch and set" {
  make_stub orca
  put_record 460 epic=oratta/claude-harness#420 worktree=/work/parent parent_worktree=/work/root
  run dispatch launch 460 11 12
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^git ')" -eq 1 ]
  [ "$(calls '^git remote')" -eq 0 ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
  grep -F '420' "$BATS_TEST_TMPDIR/stderr" | grep -qF 'child epics are not expanded here'
  [ ! -e "$(rec_of 460 11)" ]
}

@test "launch: Orca's parent worktree alone does not make the session a child" {
  make_stub orca
  set_child_of 420
  run dispatch launch 460 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "launched 11" ]
}

@test "launch: without a parent worktree a failing list still comes after fetch and set" {
  make_stub orca
  echo 1 > "$STUB_CFG/list_exit"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "$(calls '^git fetch ')" -eq 1 ]
  [ "$(calls '^orca worktree set')" -eq 1 ]
  [ "$(calls '^orca worktree list')" -eq 1 ]
  [ "$(first_line '^orca worktree set')" -lt "$(first_line '^orca worktree list')" ]
}

@test "launch: a parent worktree without a linked issue launches as before" {
  make_stub orca
  set_child_of null
  run dispatch launch 460 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
}

@test "launch: no worktree path in create means failed without terminal create" {
  make_stub orca
  printf '%s\n' '{"ok":true,"result":{}}' > "$STUB_CFG/create_json_11"
  run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
  [ "$(calls '^orca terminal create ')" -eq 0 ]
}

@test "launch: prompt starts with /develop #N and names the epic" {
  make_stub orca
  run dispatch launch 400 11
  [ "$status" -eq 0 ]
  p="$(cat "$STUB_CFG/sent_term-11")"
  starts_with "$p" "/develop #11 "
  printf '%s' "$p" | grep -qF '#400'
  printf '%s' "$p" | grep -qF '/work/parent'
}

@test "launch: --note text is appended to every child prompt" {
  make_stub orca
  run dispatch launch --note "do not touch the follow-up scope" 400 11 12
  [ "$status" -eq 0 ]
  grep -qF 'do not touch the follow-up scope' "$STUB_CFG/sent_term-11"
  grep -qF 'do not touch the follow-up scope' "$STUB_CFG/sent_term-12"
}

@test "launch: --note is posted once per child as an issue comment, before the terminal is created" {
  denylist_ready 400
  make_stub orca
  run dispatch launch --note "後続の範囲に手を出さない" 400 11 12
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "launched 11" ]
  [ "${lines[1]}" = "launched 12" ]
  [ "$(calls '^gh issue comment 11 --body ')" -eq 1 ]
  [ "$(calls '^gh issue comment 12 --body ')" -eq 1 ]
  [ "$(calls '^gh issue comment ')" -eq 2 ]
  for n in 11 12; do
    [ "$(sed -n 1p "$STUB_CFG/comment_$n")" = "親エピックからの注意書き: #400" ]
    [ -z "$(sed -n 2p "$STUB_CFG/comment_$n")" ]
    [ "$(sed -n 3p "$STUB_CFG/comment_$n")" = "後続の範囲に手を出さない" ]
    [ "$(first_line "^gh issue comment $n ")" -lt "$(first_line "^orca terminal create --worktree path:/work/issue-$n ")" ]
    [ "$(first_line "^gh issue comment $n ")" -gt "$(first_line "^orca worktree create --name issue-$n ")" ]
  done
}

@test "launch: stdout stays launched|skipped|failed lines only even though gh prints the comment URL on stdout" {
  denylist_ready 400
  make_stub orca
  run dispatch launch --note "x" 400 11 12
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ] || return 1
  for l in "${lines[@]}"; do
    printf '%s\n' "$l" | grep -Eq '^(launched|skipped|failed) [0-9]+$' || return 1
  done
  [ "$(calls '^gh issue comment ')" -eq 2 ] || return 1
}

@test "launch: without --note no comment is posted" {
  denylist_ready 400
  make_stub orca
  run dispatch launch 400 11 12
  [ "$status" -eq 0 ]
  # gh を呼ぶのは、触るファイルの欄を読む子 2 件の本文の取得だけ
  [ "$(calls '^gh api repos/[^ ]*/issues/1[12] --jq \.body$')" -eq 2 ]
  [ "$(calls '^gh ')" -eq 2 ]
}

@test "launch: skipped children and children whose worktree create failed get no comment" {
  denylist_ready 400
  make_stub orca
  printf '%s\n' '{"result":{"worktrees":[{"repoId":"repo-a","linkedIssue":11,"isArchived":false}]}}' > "$STUB_CFG/list_json"
  touch "$STUB_CFG/create_fail_12"
  run dispatch launch --note "x" 400 11 12 13 13
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "skipped 11" ]
  [ "${lines[1]}" = "failed 12" ]
  [ "${lines[2]}" = "launched 13" ]
  [ "${lines[3]}" = "skipped 13" ]
  [ "$(calls '^gh issue comment ')" -eq 1 ]
  [ "$(calls '^gh issue comment 13 ')" -eq 1 ]
}

@test "launch: a child whose terminal could not be created still gets the comment" {
  make_stub orca
  touch "$STUB_CFG/tcreate_fail_11"
  run dispatch launch --note "x" 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
  [ "$(calls '^gh issue comment 11 ')" -eq 1 ]
}

@test "launch: a child with no worktree path in create still gets the comment" {
  make_stub orca
  printf '%s\n' '{"ok":true,"result":{}}' > "$STUB_CFG/create_json_11"
  run dispatch launch --note "x" 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
  [ "$(calls '^gh issue comment 11 ')" -eq 1 ]
}

@test "launch: a failing comment does not change the result and prints the command to post it" {
  make_stub orca
  echo 1 > "$STUB_CFG/comment_exit"
  run dispatch launch --note "don't touch" 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
  grep -qF 'note not posted to #11' "$BATS_TEST_TMPDIR/stderr"
  grep -qF "gh issue comment 11 --body '親エピックからの注意書き: #400" "$BATS_TEST_TMPDIR/stderr"
  grep -qF "don'\\''t touch'" "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: EPIC_DISPATCH_BASE changes the base for fetch and --base-branch" {
  make_stub orca
  EPIC_DISPATCH_BASE=develop run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$(calls '^git fetch origin develop$')" -eq 1 ]
  [ "$(calls '--base-branch origin/develop ')" -eq 1 ]
}

@test "launch: --base wins over EPIC_DISPATCH_BASE" {
  make_stub orca
  EPIC_DISPATCH_BASE=develop run dispatch launch --base trunk 400 11
  [ "$status" -eq 0 ]
  [ "$(calls '^git fetch origin trunk$')" -eq 1 ]
  [ "$(calls '--base-branch origin/trunk ')" -eq 1 ]
  [ "$(calls 'origin develop')" -eq 0 ]
  [ "$(calls 'origin/develop')" -eq 0 ]
}

@test "launch: an existing worktree for the same repo and issue is skipped" {
  make_stub orca
  printf '%s\n' '{"result":{"worktrees":[{"repoId":"repo-a","path":"/w/issue-11","linkedIssue":11,"isArchived":false}]}}' > "$STUB_CFG/list_json"
  run dispatch launch 400 11 12
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "skipped 11" ]
  [ "${lines[1]}" = "launched 12" ]
  [ "$(calls '^orca worktree create --name issue-11 ')" -eq 0 ]
  [ "$(calls '^orca worktree create --name issue-12 ')" -eq 1 ]
  [ ! -e "$(rec_of 400 11)" ]
}

@test "launch: a duplicate child number in the same call is skipped after the first" {
  make_stub orca
  run dispatch launch 420 11 11
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "launched 11" ]
  [ "${lines[1]}" = "skipped 11" ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(calls '^orca worktree create --name issue-11 ')" -eq 1 ]
}

@test "launch: list-based skipped and same-call duplicate skipped coexist" {
  make_stub orca
  printf '%s\n' '{"result":{"worktrees":[{"repoId":"repo-a","path":"/w/issue-12","linkedIssue":12,"isArchived":false}]}}' > "$STUB_CFG/list_json"
  run dispatch launch 420 11 12 11
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "launched 11" ]
  [ "${lines[1]}" = "skipped 12" ]
  [ "${lines[2]}" = "skipped 11" ]
  [ "${#lines[@]}" -eq 3 ]
  [ "$(calls '^orca worktree create --name issue-11 ')" -eq 1 ]
  [ "$(calls '^orca worktree create --name issue-12 ')" -eq 0 ]
}

@test "launch: a failed first attempt still skips a later duplicate of the same number" {
  make_stub orca
  touch "$STUB_CFG/create_fail_11"
  run dispatch launch 420 11 11
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "failed 11" ]
  [ "${lines[1]}" = "skipped 11" ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(calls '^orca worktree create --name issue-11 ')" -eq 1 ]
}

@test "launch: a worktree of another repo or an archived one does not count as launched" {
  make_stub orca
  printf '%s\n' '{"result":{"worktrees":[{"repoId":"repo-b","path":"/w/x","linkedIssue":11,"isArchived":false},{"repoId":"repo-a","path":"/w/y","linkedIssue":12,"isArchived":true}]}}' > "$STUB_CFG/list_json"
  run dispatch launch 400 11 12
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "launched 11" ]
  [ "${lines[1]}" = "launched 12" ]
}

@test "launch: failing worktree current creates nothing" {
  make_stub orca
  echo 1 > "$STUB_CFG/current_exit"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "$(calls 'worktree create')" -eq 0 ]
}

@test "launch: failing fetch creates nothing" {
  make_stub orca
  echo 1 > "$STUB_CFG/fetch_exit"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "$(calls 'worktree create')" -eq 0 ]
}

@test "launch: failing set creates nothing" {
  make_stub orca
  echo 1 > "$STUB_CFG/set_exit"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "$(calls 'worktree create')" -eq 0 ]
}

@test "launch: failing list creates nothing" {
  make_stub orca
  echo 1 > "$STUB_CFG/list_exit"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "$(calls 'worktree create')" -eq 0 ]
}

@test "launch: one failed create still launches the rest and exits 1" {
  make_stub orca
  touch "$STUB_CFG/create_fail_11"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "failed 11" ]
  [ "${lines[1]}" = "launched 12" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "launch: no terminal handle means failed without wait or send" {
  make_stub orca
  printf '%s\n' '{"ok":true,"result":{}}' > "$STUB_CFG/tcreate_json_11"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "failed 11" ]
  [ "${lines[1]}" = "launched 12" ]
  [ "$(calls '^orca terminal wait --terminal term-12 ')" -eq 1 ]
  [ "$(calls '^orca terminal wait ')" -eq 1 ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
}

@test "launch: a failing send is failed and prints a resend command with a read hint" {
  make_stub orca
  echo 1 > "$STUB_CFG/send_exit_term-11"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "failed 11" ]
  [ "${lines[1]}" = "launched 12" ]
  [ "${#lines[@]}" -eq 2 ]
  grep -F "orca terminal send --terminal 'term-11' --text" "$BATS_TEST_TMPDIR/stderr" | grep -qF '/develop #11'
  grep -qF "orca terminal read --terminal 'term-11'" "$BATS_TEST_TMPDIR/stderr"
  [ "$(grep -c -- '--retry-request' "$BATS_TEST_TMPDIR/stderr" || true)" -eq 0 ]
}

@test "launch: a retry request id from send is added to the resend command" {
  make_stub orca
  echo 1 > "$STUB_CFG/send_exit_term-11"
  printf '%s\n' '{"ok":false,"result":{"retryRequestId":"rq-1","stages":["input_accepted"]}}' > "$STUB_CFG/send_json_term-11"
  run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
  grep -F "orca terminal send --terminal 'term-11'" "$BATS_TEST_TMPDIR/stderr" | grep -qF -- '--retry-request rq-1'
  grep -qF "orca terminal read --terminal 'term-11'" "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: a send without turn_started is failed" {
  make_stub orca
  printf '%s\n' '{"ok":true,"result":{"stages":["input_accepted"]}}' > "$STUB_CFG/send_json_term-11"
  run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
}

@test "launch: turn_started in a nested stages array counts" {
  make_stub orca
  printf '%s\n' '{"ok":true,"result":{"receipt":{"stages":["input_accepted","turn_started"]}}}' > "$STUB_CFG/send_json_term-11"
  run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
}

@test "launch: a failing tui-idle wait is failed without send" {
  make_stub orca
  echo 1 > "$STUB_CFG/wait_exit_term-11"
  run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "launch: EPIC_DISPATCH_READY_TIMEOUT_MS and EPIC_DISPATCH_SUBMIT_WAIT set the waits" {
  make_stub orca
  EPIC_DISPATCH_READY_TIMEOUT_MS=5000 EPIC_DISPATCH_SUBMIT_WAIT=7 run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$(calls '^orca terminal wait --terminal term-11 --for tui-idle --timeout-ms 5000 --json$')" -eq 1 ]
  [ "$(calls ' --enter --wait-submit 7 --json$')" -eq 1 ]
}

@test "launch: a non-numeric wait variable creates nothing" {
  make_stub orca
  EPIC_DISPATCH_SUBMIT_WAIT=abc run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "$(calls 'worktree create')" -eq 0 ]
  EPIC_DISPATCH_READY_TIMEOUT_MS=1s run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ "$(calls 'worktree create')" -eq 0 ]
}

@test "launch: without orca on PATH nothing is called" {
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ ! -s "$STUB_LOG" ]
}

@test "launch: a non-numeric epic or child is rejected before anything is called" {
  make_stub orca
  run dispatch launch '#400' 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch launch 400 '#11'
  [ "$status" -eq 1 ]
  [ ! -s "$STUB_LOG" ]
}

@test "launch: orca output goes to stderr, stdout has only the per-child lines" {
  make_stub orca
  run dispatch launch 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
  grep -q '"ok":true' "$BATS_TEST_TMPDIR/stderr"
}

# --- max-parallel と launch の上限 ---
# spec: dev-workflow-develop（epic-dispatch.sh は同時に枠を使う子の上限を環境変数か物理メモリから決める /
# epic-dispatch.sh launch は空いた枠の分だけ子を起動し、残りを deferred で出す）

@test "max-parallel: without the variable 16 GiB of memory gives 4 and calls neither orca, gh nor git" {
  make_stub orca
  unset EPIC_DISPATCH_MAX_PARALLEL
  echo 17179869184 > "$STUB_CFG/memsize"
  run dispatch max-parallel
  [ "$status" -eq 0 ]
  [ "$output" = "4" ]
  [ "$(calls '^orca')" -eq 0 ]
  [ "$(calls '^gh')" -eq 0 ]
  [ "$(calls '^git')" -eq 0 ]
}

@test "max-parallel: 2 GiB of memory still gives 1" {
  unset EPIC_DISPATCH_MAX_PARALLEL
  echo 2147483648 > "$STUB_CFG/memsize"
  run dispatch max-parallel
  [ "$status" -eq 0 ]
  [ "$output" = "1" ]
}

@test "max-parallel: unreadable memory gives 2 and says so on stderr" {
  unset EPIC_DISPATCH_MAX_PARALLEL
  run dispatch max-parallel
  [ "$status" -eq 0 ]
  [ "$output" = "2" ]
  grep -q 'physical memory' "$BATS_TEST_TMPDIR/stderr"
}

@test "max-parallel: a non-numeric sysctl output falls back to MemTotal in the meminfo file" {
  unset EPIC_DISPATCH_MAX_PARALLEL
  echo garbage > "$STUB_CFG/memsize"
  printf 'MemTotal:       33554432 kB\nMemFree:  1 kB\n' > "$BATS_TEST_TMPDIR/meminfo"
  EPIC_DISPATCH_MEMINFO_FILE="$BATS_TEST_TMPDIR/meminfo" run dispatch max-parallel
  [ "$status" -eq 0 ]
  [ "$output" = "8" ]
}

@test "max-parallel: a sysctl that prints a number but exits non-zero falls back to MemTotal" {
  unset EPIC_DISPATCH_MAX_PARALLEL
  echo 17179869184 > "$STUB_CFG/memsize"
  echo 1 > "$STUB_CFG/sysctl_exit"
  printf 'MemTotal:       33554432 kB\n' > "$BATS_TEST_TMPDIR/meminfo"
  EPIC_DISPATCH_MEMINFO_FILE="$BATS_TEST_TMPDIR/meminfo" run dispatch max-parallel
  [ "$status" -eq 0 ]
  [ "$output" = "8" ]
}

@test "max-parallel: EPIC_DISPATCH_MAX_PARALLEL wins over the memory" {
  echo 17179869184 > "$STUB_CFG/memsize"
  EPIC_DISPATCH_MAX_PARALLEL=3 run dispatch max-parallel
  [ "$status" -eq 0 ]
  [ "$output" = "3" ]
}

@test "max-parallel: 0, two or an empty EPIC_DISPATCH_MAX_PARALLEL prints the usage and exits 1" {
  local v
  for v in 0 two ''; do
    EPIC_DISPATCH_MAX_PARALLEL="$v" run dispatch max-parallel
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    grep -q 'EPIC_DISPATCH_MAX_PARALLEL' "$BATS_TEST_TMPDIR/stderr"
    grep -q 'usage:' "$BATS_TEST_TMPDIR/stderr"
  done
}

@test "launch: with max 2 and five startable children, two are launched and three deferred" {
  make_stub orca
  set_current 400
  EPIC_DISPATCH_MAX_PARALLEL=2 run dispatch launch 400 11 12 13 14 15
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'launched 11\nlaunched 12\ndeferred 13\ndeferred 14\ndeferred 15')" ]
  [ "$(calls '^orca worktree create')" -eq 2 ]
  [ "$(calls '^orca worktree create .*--issue 1[345] ')" -eq 0 ]
  grep -q 'max parallel 2 (EPIC_DISPATCH_MAX_PARALLEL); in use 0' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: one running child closing frees one slot for a deferred child" {
  make_stub orca
  set_current 400
  put_record 11
  put_record 12
  gh_seq 11 closed
  gh_seq 12 open
  EPIC_DISPATCH_MAX_PARALLEL=2 run dispatch launch 1122 12 13 14 15
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'skipped 12\nlaunched 13\ndeferred 14\ndeferred 15')" ]
  [ "$(calls '^orca worktree create')" -eq 1 ]
  [ "$(calls '^orca worktree create .*--issue 13 ')" -eq 1 ]
  grep -q 'in use 1: #12' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: children with the done mark or the stopped mark do not use a slot" {
  make_stub orca
  set_current 400
  put_record 11 status=done
  put_record 12 stop=stopped-seen
  put_record 16 stop=stopped
  gh_seq 11 open
  gh_seq 12 open
  gh_seq 16 open
  EPIC_DISPATCH_MAX_PARALLEL=2 run dispatch launch 400 13 14 15
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'launched 13\nlaunched 14\ndeferred 15')" ]
}

@test "launch: a resumed child uses a slot" {
  make_stub orca
  set_current 400
  put_record 11 stop=resumed
  gh_seq 11 open
  EPIC_DISPATCH_MAX_PARALLEL=2 run dispatch launch 400 13 14
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'launched 13\ndeferred 14')" ]
}

@test "launch: a child whose issue state cannot be read is counted as using a slot" {
  make_stub orca
  set_current 400
  put_record 11
  gh_seq 11 FAIL
  EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 400 13
  [ "$status" -eq 0 ]
  [ "$output" = "deferred 13" ]
  grep -q '#11' "$BATS_TEST_TMPDIR/stderr"
  grep -q 'could not read the state of #11' "$BATS_TEST_TMPDIR/stderr"
}

# spec: split-pr-on-growth（親の進捗は issue 単位で 1 回だけ数える）。子 #11 は区切りの PR（Refs #11）だけが
# マージ済みで issue は open。epic-dispatch.sh は PR を読まず issue の状態で数えるので、枠を使い続ける
@test "launch: a child whose split PR alone is merged keeps its slot while the issue is open" {
  make_stub orca
  set_current 400
  put_record 11
  gh_seq 11 open
  split_pr_merged_11
  EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 400 12
  [ "$status" -eq 0 ]
  [ "$output" = "deferred 12" ]
  [ "$(calls '^gh pr')" -eq 0 ]
}

@test "launch: records of another parent worktree are not counted, records of another epic under this parent are" {
  make_stub orca
  set_current 400
  put_record 11 parent_worktree=/work/other
  gh_seq 11 open
  EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 400 13
  [ "$status" -eq 0 ]
  [ "$output" = "launched 13" ]
  # 1 回目で作った子 13 の記録（エピック 400）と、同じ親のエピック 900 の子 12 の記録を数える。
  # 別の親の子 11 は数えない。並びは置き場のディレクトリの順（-400 → -900）
  [ -f "$(rec_of 400 13)" ]
  put_record 12 epic=oratta/claude-harness#900
  gh_seq 12 open
  gh_seq 13 open
  EPIC_DISPATCH_MAX_PARALLEL=2 run dispatch launch 400 14 15
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'deferred 14\ndeferred 15')" ]
  grep -q 'in use 2: #13 #12$' "$BATS_TEST_TMPDIR/stderr" || { cat "$BATS_TEST_TMPDIR/stderr"; false; }
}

@test "in-use: counts the children of every epic under this parent without launch, and not another parent or done (#1727)" {
  make_stub orca
  set_current 400
  put_record 11
  put_record 12 epic=oratta/claude-harness#900
  put_record 13 parent_worktree=/work/other
  put_record 14 status=done
  gh_seq 11 open
  gh_seq 12 open
  EPIC_DISPATCH_MAX_PARALLEL=2 run dispatch in-use
  [ "$status" -eq 0 ]
  [ "$output" = "max parallel 2 (EPIC_DISPATCH_MAX_PARALLEL); in use 2: #11 #12; free 0" ]
  EPIC_DISPATCH_MAX_PARALLEL=3 run dispatch in-use
  [ "$status" -eq 0 ]
  [ "${output%free 1}" != "$output" ]
  run dispatch in-use extra
  [ "$status" -eq 1 ]
}

@test "launch: an unreadable record of another child uses one slot" {
  make_stub orca
  set_current 400
  put_record 11
  printf '{\n' >| "$(rec_of 1122 11)"
  EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 400 13
  [ "$status" -eq 0 ]
  [ "$output" = "deferred 13" ]
  grep -q 'in use 1: ' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: the in-use count follows the records (running counts, done and stopped-seen do not)" {
  make_stub orca
  set_current 400
  put_record 11
  put_record 12 status=done
  put_record 16 stop=stopped-seen
  gh_seq 11 open
  EPIC_DISPATCH_MAX_PARALLEL=2 run dispatch launch 1122 21 22
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'launched 21\ndeferred 22')" ]
  grep -q 'in use 1: #11$' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: more children in use than the max defers everything without create" {
  make_stub orca
  set_current 400
  put_record 11
  put_record 12
  put_record 13
  gh_seq 11 open
  gh_seq 12 open
  gh_seq 13 open
  EPIC_DISPATCH_MAX_PARALLEL=2 run dispatch launch 400 14 15
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'deferred 14\ndeferred 15')" ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
}

@test "launch: a failed child also uses a free slot" {
  make_stub orca
  set_current 400
  touch "$STUB_CFG/create_fail_11"
  EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'failed 11\ndeferred 12')" ]
}

@test "launch: a deferred child gets no note" {
  make_stub orca
  set_current 400
  EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch --note 注意 400 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'launched 11\ndeferred 12')" ]
  [ -e "$STUB_CFG/comment_11" ]
  [ ! -e "$STUB_CFG/comment_12" ]
}

@test "launch: a wrong EPIC_DISPATCH_MAX_PARALLEL calls neither orca nor git" {
  make_stub orca
  EPIC_DISPATCH_MAX_PARALLEL=abc run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^orca')" -eq 0 ]
  [ "$(calls '^git')" -eq 0 ]
  grep -q 'EPIC_DISPATCH_MAX_PARALLEL' "$BATS_TEST_TMPDIR/stderr"
  grep -q 'usage:' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: an Orca worktree without a record does not use a slot" {
  make_stub orca
  set_current 400
  set_list list_json "$(wt_entry 11 '' 'repo-a::/work/parent')"
  gh_seq 11 open
  EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 400 13
  [ "$status" -eq 0 ]
  [ "$output" = "launched 13" ]
  grep -q 'in use 0' "$BATS_TEST_TMPDIR/stderr"
}

# --- launch: 触るファイルの重なりの後回し（#1877） ---
# spec: dev-workflow-develop「launch は触る予定のファイルが重なる子を後回しにする」ほか

# 子 <1> の issue の本文を、残りの引数を 1 行 1 件のパスとする触るファイルの欄にする
set_files() {
  local n="$1"; shift
  { printf '## 触るファイル\n\n'; printf -- '- `%s`\n' "$@"; printf '\n## 受け入れ条件\n\n- `z/w.sh`\n'; } > "$STUB_CFG/body_$n"
}

# 同じ親の open の子 <1> の記録（残りの引数は put_record に渡す）
put_peer() { put_record "$@"; gh_seq "$1" open; }

# 相手 <1> の open の blocked_by に <2> を置く
set_blocked() {
  printf '[{"number":%s,"state":"%s","repository_url":"https://api.github.com/repos/oratta/claude-harness"}]\n' "$2" "${3-open}" > "$STUB_CFG/blocked_$1"
}

@test "launch overlap: a child whose planned file is planned by another child is deferred with the reason, no worktree, record or note" {
  make_stub orca
  put_peer 11
  set_files 11 a/x.sh
  set_files 12 a/x.sh b/y.sh
  run dispatch launch --note 注意 400 12
  [ "$status" -eq 0 ]
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
  [ ! -e "$(rec_of 400 12)" ]
  [ ! -e "$STUB_CFG/comment_12" ]
}

@test "launch overlap: of two overlapping children in one launch only the first starts, and git is not called for it" {
  make_stub orca
  set_files 11 a/x.sh
  set_files 12 a/x.sh a/z.sh
  set_files 13 a/z.sh
  run dispatch launch 400 11 12 13
  [ "$status" -eq 0 ]
  # 後回しにした子 12 は相手にしないので、12 とだけ重なる子 13 は起動する
  [ "$output" = "$(printf 'launched 11\ndeferred 12 overlap 11=a/x.sh\nlaunched 13')" ]
  [ "$(calls ' diff ')" -eq 0 ]
}

@test "launch overlap: a child whose worktree could not be created is not compared, one whose session failed is" {
  make_stub orca
  set_files 11 a/x.sh
  set_files 12 a/x.sh
  touch "$STUB_CFG/create_fail_11"
  run dispatch launch 400 11 12
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'failed 11\nlaunched 12')" ]
  set_files 21 c/x.sh
  set_files 22 c/x.sh
  gh_seq 12 open
  echo 1 > "$STUB_CFG/wait_exit_term-21"
  run dispatch launch 400 21 22
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'failed 21\ndeferred 22 overlap 21=c/x.sh')" ] || { echo "$output"; false; }
}

@test "launch overlap: children in the same other repository are compared, and the peer is written with its owner and repo" {
  make_stub orca
  c="$(xclone flat git@github.com:o/r.git)"
  set_repos "repo-b=$c"
  put_peer 11 epic=oratta/claude-harness#400 child=o/r#11 repo=o/r
  set_files 11 a/x.sh
  set_files 12 a/x.sh
  EPIC_DISPATCH_CLONES="o/r=$c" run dispatch launch 400 o/r#12
  [ "$output" = "deferred o/r#12 overlap o/r#11=a/x.sh" ] || { echo "$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls '^gh api repos/o/r/issues/12 --jq .body')" -eq 1 ]
}

@test "launch overlap: the same path in another repository is not an overlap" {
  make_stub orca
  put_peer 11 child=o/r#11 repo=o/r
  set_files 11 a/x.sh
  set_files 12 a/x.sh
  run dispatch launch 400 12
  [ "$output" = "launched 12" ]
}

@test "launch overlap: a child that does not overlap starts as before" {
  make_stub orca
  put_peer 11
  set_files 11 a/x.sh
  echo b/y.sh > "$STUB_CFG/diff_11"
  set_files 12 c/z.sh
  run dispatch launch 400 12
  [ "$status" -eq 0 ]
  [ "$output" = "launched 12" ]
}

@test "launch overlap: an overlap deferral uses no slot" {
  make_stub orca
  put_peer 11
  set_files 11 a/x.sh
  set_files 12 a/x.sh
  EPIC_DISPATCH_MAX_PARALLEL=2 run dispatch launch 400 12 13
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'deferred 12 overlap 11=a/x.sh\nlaunched 13')" ]
}

@test "launch overlap: stopped, resumed and waiting children are compared while their issue is open or unreadable" {
  make_stub orca
  set_files 11 a/x.sh
  set_files 12 a/x.sh
  for st in running waiting; do
    for stop in "" stopped stopped-seen resumed; do
      put_peer 11 status="$st" stop="$stop"
      run dispatch launch 400 12
      [ "$output" = "deferred 12 overlap 11=a/x.sh" ] || { echo "$st/$stop: $output"; false; }
    done
  done
  gh_seq 11 FAIL
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
}

@test "launch overlap: done, another parent and an empty worktree are not compared" {
  make_stub orca
  set_files 11 a/x.sh
  for kv in status=done parent_worktree=/work/other worktree=; do
    put_peer 11 "$kv"
    set_files 12 a/x.sh
    run dispatch launch 400 12
    [ "$output" = "launched 12" ] || { echo "$kv: $output"; false; }
    rm -f "$(rec_of 400 12)"
  done
}

@test "launch overlap: the deferred child starts once the other child's issue is closed" {
  make_stub orca
  put_peer 11
  set_files 11 a/x.sh
  set_files 12 a/x.sh
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  gh_seq 11 closed
  rm -f "$STUB_CFG/ghcount_11"
  run dispatch launch 400 12
  [ "$output" = "launched 12" ]
}

@test "launch overlap: committed changes outside the plan are compared, with the recorded base" {
  make_stub orca
  put_peer 11 base=develop
  set_files 11 a/x.sh
  printf 'a/x.sh\nb/y.sh\n' > "$STUB_CFG/diff_11"
  set_files 12 b/y.sh
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=b/y.sh" ]
  [ "$(calls "^git -C $BATS_TEST_TMPDIR/work/issue-11 -c core.quotePath=false diff --name-only --no-renames origin/develop...HEAD")" -eq 1 ]
}

@test "launch overlap: a child whose diff cannot be read is unreadable" {
  make_stub orca
  put_peer 11
  touch "$STUB_CFG/diff_fail_11"
  run dispatch launch 400 12
  [ "$status" -eq 0 ]
  [ "$output" = "deferred 12 overlap 11=(unreadable)" ]
  # 理由は worktree のパスと一緒に stderr に出る（欄は読めているので欄の行は出ない）
  grep -qF "could not diff the worktree of 11: $BATS_TEST_TMPDIR/work/issue-11 (origin/main...HEAD)" "$BATS_TEST_TMPDIR/stderr"
  [ "$(grep -c 'could not read the touched files of' "$BATS_TEST_TMPDIR/stderr")" -eq 0 ]
}

# 候補 12 の予定を <本文> にし、<パス> を予定に持つ相手と重なる（yes）/ 重ならない（no）か
plan_case() {
  local want="$1" path="$2" got=no
  set_files 11 "$path"
  rm -f "$(rec_of 400 12)"
  run dispatch launch 400 12
  case "$output" in "deferred 12 overlap 11="*) got=yes ;; esac
  [ "$got" = "$want" ] || { echo "$path: want $want, output: $output"; return 1; }
}

@test "launch overlap: the field is read under its spelling variants" {
  make_stub orca
  put_peer 11
  for h in '## 触るファイル' '### 触る範囲（推定）' '## 触るファイル・関数'; do
    printf '# x\n\n%s\n\n- `a/x.sh:10-20` と b/y.md\n- `c/*.json`\n- `./d/e/`、`<owner>/f.sh`\n\n#### 補足\n- `g/h.sh#main`\n\n## 受け入れ条件\n- `z/w.sh`\n' "$h" > "$STUB_CFG/body_12"
    plan_case yes a/x.sh
    plan_case yes b/y.md
    plan_case yes c/1.json
    plan_case yes d/e/1.sh
    plan_case yes g/h.sh
    plan_case no z/w.sh
    plan_case no q/f.sh
  done
}

@test "launch overlap: outside backticks the field is split at Japanese separators and parentheses" {
  make_stub orca
  put_peer 11
  printf '## 触るファイル\n\nepic.md・epic-loop.md、a/x.sh（新規）c/*.json\r\n' > "$STUB_CFG/body_12"
  plan_case yes r/epic.md
  plan_case yes r/epic-loop.md
  plan_case yes a/x.sh
  plan_case no c/1.json
  printf '## 触るファイル\n\n- https://example.com/a.md、b/x.sh・https://example.com/c.md（d/y.sh）\n' > "$STUB_CFG/body_12"
  plan_case yes b/x.sh
  plan_case yes d/y.sh
  plan_case no r/a.md
  plan_case no r/c.md
}

@test "launch overlap: words that are not paths leave the child unreadable" {
  make_stub orca
  put_peer 11
  printf '## 触るファイル\n\n- https://example.com/a.md oratta/claude-harness#1853 `/develop` `~/x.md` 未定\n' > "$STUB_CFG/body_12"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 files-unreadable 11" ]
}

@test "launch overlap: paths are compared by whole components" {
  make_stub orca
  put_peer 11
  overlap_pair() { set_files 12 "$2"; plan_case "$1" "$3"; set_files 12 "$3"; plan_case "$1" "$2"; }
  overlap_pair yes p/q p/q/r.sh
  overlap_pair yes q/r.sh p/q/r.sh
  overlap_pair yes r.sh p/q/r.sh
  overlap_pair no p/q.sh p/qq.sh
  overlap_pair no p/q p/q2/r.sh
}

@test "launch overlap: an issue number placeholder is read as the child's own number (#2170)" {
  make_stub orca
  put_peer 11
  local c=plugins/dev-workflow/changes ph
  for ph in '<番号>' '<N>' '<issue 番号>' '<issue番号>'; do
    set_files 12 "$c/$ph.md"
    plan_case no "$c/$ph.md" || return 1
    plan_case no "$c/11.md" || return 1
    plan_case yes "$c/12.md" || return 1
  done
  set_files 12 "$c/1669.md"
  plan_case yes "$c/1669.md" || return 1
  # 番号以外の置き場所は親ディレクトリに丸めたまま
  set_files 12 'references/roles/<役>/spec.md'
  plan_case yes references/roles/worker/common.md
}

@test "launch overlap: a placeholder in the running peer's field is read as the peer's own number (#2170)" {
  make_stub orca
  put_peer 11
  local c=plugins/dev-workflow/changes ph
  for ph in '<番号>' '<N>' '<issue 番号>' '<issue番号>'; do
    set_files 11 "$c/$ph.md"
    set_files 12 "$c/11.md"
    rm -f "$(rec_of 400 12)"
    run dispatch launch 400 12
    [ "$output" = "deferred 12 overlap 11=$c/11.md" ] || { echo "$ph: $output"; return 1; }
    set_files 12 "$c/12.md"
    rm -f "$(rec_of 400 12)"
    run dispatch launch 400 12
    case "$output" in "deferred 12 overlap"*) echo "$ph: $output"; return 1 ;; esac
  done
}

@test "launch overlap: a child without the field waits for the other children of its repository" {
  make_stub orca
  put_peer 11
  put_peer 14 child=o/r#14 repo=o/r
  echo '本文だけ' > "$STUB_CFG/body_12"
  run dispatch launch 400 12
  [ "$status" -eq 0 ]
  [ "$output" = "deferred 12 files-unreadable 11" ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
  rm -f "$STUB_CFG/body_12"
  touch "$STUB_CFG/body_fail_12"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 files-unreadable 11" ]
}

@test "launch overlap: a child without the field starts alone and defers the following ones" {
  make_stub orca
  echo '本文だけ' > "$STUB_CFG/body_11"
  run dispatch launch 400 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'launched 11\ndeferred 12 overlap 11=(unreadable)')" ]
  grep -qxF 'could not read the touched files of 11' "$BATS_TEST_TMPDIR/stderr"
  [ "$(grep -c 'could not .* of 12' "$BATS_TEST_TMPDIR/stderr")" -eq 0 ]
}

@test "launch overlap: a running child without the field is compared by its committed changes only (#1925)" {
  make_stub orca
  put_peer 11
  echo '本文だけ' > "$STUB_CFG/body_11"
  echo a/x.sh > "$STUB_CFG/diff_11"
  set_files 12 a/x.sh
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ] || { echo "$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  grep -q '^could not read the touched files of 11.*comparing its committed changes only' "$BATS_TEST_TMPDIR/stderr"
  [ "$(grep -c 'could not diff the worktree of' "$BATS_TEST_TMPDIR/stderr")" -eq 0 ]
  # 差分と重ならない候補は起動する
  set_files 12 b/y.sh
  run dispatch launch 400 12
  [ "$output" = "launched 12" ] || { echo "$output"; false; }
  grep -q '^could not read the touched files of 11.*comparing its committed changes only' "$BATS_TEST_TMPDIR/stderr"
  # 差分が空なら、どの候補も起動する
  rm -f "$(rec_of 400 12)" "$STUB_CFG/diff_11"
  set_files 12 a/x.sh
  run dispatch launch 400 12
  [ "$output" = "launched 12" ] || { echo "$output"; false; }
  grep -q '^could not read the touched files of 11.*comparing its committed changes only' "$BATS_TEST_TMPDIR/stderr"
  # 本文を取れない相手も、欄の無い相手と同じく差分だけで比べる
  rm -f "$(rec_of 400 12)" "$STUB_CFG/body_11"
  touch "$STUB_CFG/body_fail_11"
  run dispatch launch 400 12
  [ "$output" = "launched 12" ] || { echo "$output"; false; }
  grep -q '^could not read the touched files of 11.*comparing its committed changes only' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch overlap: a running child whose field and diff both cannot be read is unreadable (#1925)" {
  make_stub orca
  put_peer 11
  echo '本文だけ' > "$STUB_CFG/body_11"
  touch "$STUB_CFG/diff_fail_11"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=(unreadable)" ] || { echo "$output"; false; }
  grep -q 'could not diff the worktree of 11' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch overlap: a child without the field also waits for a running child without the field (#1925)" {
  make_stub orca
  put_peer 11
  echo '本文だけ' > "$STUB_CFG/body_11"
  echo '本文だけ' > "$STUB_CFG/body_12"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 files-unreadable 11" ] || { echo "$output"; false; }
}

@test "launch overlap: a child that waits for the candidate does not defer it" {
  make_stub orca
  put_peer 11 stop=stopped-seen
  set_files 11 a/x.sh
  set_files 12 a/x.sh
  # 閉じた依存と、読めない依存は免除しない
  set_blocked 11 12 closed
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  set_blocked 11 12
  touch "$STUB_CFG/blocked_fail_11"
  run dispatch launch 400 12
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  rm -f "$STUB_CFG/blocked_fail_11"
  run dispatch launch 400 12
  [ "$output" = "launched 12" ]
}

@test "launch overlap: the exemption also covers an unreadable peer and an unreadable candidate" {
  make_stub orca
  put_peer 11
  set_blocked 11 12
  echo '本文だけ' > "$STUB_CFG/body_12"
  run dispatch launch 400 12
  [ "$output" = "launched 12" ]
  rm -f "$(rec_of 400 12)" "$STUB_CFG/body_12"
  echo '本文だけ' > "$STUB_CFG/body_11"
  run dispatch launch 400 12
  [ "$output" = "launched 12" ]
}

@test "launch overlap: children already running in parallel that overlap are reported on stderr and not stopped" {
  make_stub orca
  put_peer 11
  put_peer 12
  echo a/x.sh > "$STUB_CFG/diff_11"
  echo a/x.sh > "$STUB_CFG/diff_12"
  run dispatch launch 400 13
  [ "$status" -eq 0 ]
  [ "$output" = "launched 13" ]
  grep -q '^overlap between running children: 11 and 12: a/x.sh$' "$BATS_TEST_TMPDIR/stderr" || { cat "$BATS_TEST_TMPDIR/stderr"; false; }
  # 予定どうしの重なりだけでは出さない。一方の差分と他方の予定なら出す
  rm -f "$STUB_CFG/diff_11" "$STUB_CFG/diff_12" "$(rec_of 400 13)"
  set_files 11 b/y.sh
  set_files 12 b/y.sh
  run dispatch launch 400 13
  ! grep -q 'overlap between running children' "$BATS_TEST_TMPDIR/stderr" || return 1
  rm -f "$(rec_of 400 13)"
  echo b/y.sh > "$STUB_CFG/diff_12"
  run dispatch launch 400 13
  grep -q '^overlap between running children: 11 and 12: b/y.sh$' "$BATS_TEST_TMPDIR/stderr"
}

# --- launch: worktree が消えた子は重なりの相手にしない（#1925） ---

@test "launch overlap: a child whose worktree is gone is not compared, and the reap command is on stderr (#1925)" {
  make_stub orca
  put_peer 11
  echo '本文だけ' > "$STUB_CFG/body_11"
  rm -rf "$BATS_TEST_TMPDIR/work/issue-11"
  run dispatch launch 400 12
  [ "$status" -eq 0 ]
  [ "$output" = "launched 12" ] || { echo "$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  line="$(grep '^the worktree of 11 is gone' "$BATS_TEST_TMPDIR/stderr")"
  [[ "$line" == *"$BATS_TEST_TMPDIR/work/issue-11"* ]] || return 1
  [[ "$line" == *"epic-dispatch.sh reap oratta/claude-harness#11"* ]] || return 1
  [ -e "$(rec_of 1122 11)" ]
  [ "$(calls "^git -C $BATS_TEST_TMPDIR/work/issue-11 ")" -eq 0 ]
  [ "$(calls 'issues/11 --jq .body')" -eq 0 ]
  [ "$(grep -c 'could not read the touched files of 11' "$BATS_TEST_TMPDIR/stderr")" -eq 0 ]
  # 予定が重なっていても比べない
  rm -f "$(rec_of 400 12)" "$STUB_CFG/body_11"
  set_files 11 a/x.sh
  set_files 12 a/x.sh
  run dispatch launch 400 12
  [ "$output" = "launched 12" ] || { echo "$output"; false; }
  grep -q '^the worktree of 11 is gone' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch overlap: the reap command for a gone child of another repository has its owner and repo (#1925)" {
  make_stub orca
  c="$(xclone flat git@github.com:o/r.git)"
  set_repos "repo-b=$c"
  put_peer 11 epic=oratta/claude-harness#400 child=o/r#11 repo=o/r
  set_files 11 a/x.sh
  set_files 12 a/x.sh
  rm -rf "$BATS_TEST_TMPDIR/work/issue-11"
  EPIC_DISPATCH_CLONES="o/r=$c" run dispatch launch 400 o/r#12
  [ "$output" = "launched o/r#12" ] || { echo "$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  line="$(grep '^the worktree of o/r#11 is gone' "$BATS_TEST_TMPDIR/stderr")"
  [[ "$line" == *"epic-dispatch.sh reap o/r#11"* ]] || return 1
}

@test "launch overlap: a child without the field starts when only gone children remain (#1925)" {
  make_stub orca
  put_peer 11
  rm -rf "$BATS_TEST_TMPDIR/work/issue-11"
  echo '本文だけ' > "$STUB_CFG/body_12"
  run dispatch launch 400 12
  [ "$output" = "launched 12" ] || { echo "$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
}

@test "launch overlap: a child whose worktree is gone still uses a slot (#1925)" {
  make_stub orca
  put_peer 11
  rm -rf "$BATS_TEST_TMPDIR/work/issue-11"
  EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 400 12
  [ "$output" = "deferred 12" ] || { echo "$output"; false; }
  grep -q 'in use 1' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch overlap: a child whose worktree is gone is not in the report of running children (#1925)" {
  make_stub orca
  put_peer 11
  put_peer 12
  echo a/x.sh > "$STUB_CFG/diff_11"
  echo a/x.sh > "$STUB_CFG/diff_12"
  rm -rf "$BATS_TEST_TMPDIR/work/issue-11"
  run dispatch launch 400 13
  [ "$output" = "launched 13" ]
  ! grep -q 'overlap between running children' "$BATS_TEST_TMPDIR/stderr" || return 1
}

@test "launch overlap: an own record with an empty worktree stays, unchanged, when the child is deferred" {
  make_stub orca
  put_peer 11
  set_files 11 a/x.sh
  put_record 12 worktree= branch=
  gh_seq 12 open
  set_files 12 a/x.sh
  cp "$(rec_of 1122 12)" "$BATS_TEST_TMPDIR/before"
  run dispatch launch 1122 12
  [ "$status" -eq 0 ]
  [ "$output" = "deferred 12 overlap 11=a/x.sh" ]
  cmp "$(rec_of 1122 12)" "$BATS_TEST_TMPDIR/before"
  grep -q 'in use 2: ' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca worktree create')" -eq 0 ]
}

# 子 12 の worktree が空の記録と Orca のワークツリー 1 つ（前の launch がパスを書く前に殺された）
put_killed_12() {
  rm -f "$(rec_of 1122 12)" "$(rec_of 1122 13)"
  put_record 12 worktree= branch= "$@"
  printf '%s\n' '{"result":{"worktrees":[{"repoId":"repo-a","path":"'"$BATS_TEST_TMPDIR"'/work/issue-12","branch":"b12","linkedIssue":12,"isArchived":false}]}}' > "$STUB_CFG/list_json"
}

@test "launch overlap: a child whose empty worktree is filled in this launch is compared with the following ones, unless it is closed, done or of another parent" {
  make_stub orca
  set_files 12 a/x.sh
  set_files 13 a/x.sh b/y.sh
  put_killed_12
  gh_seq 12 open
  run dispatch launch 1122 12 13
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'skipped 12\ndeferred 13 overlap 12=a/x.sh')" ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
  # commit 済みの差分も比べる
  set_files 12 c/z.sh
  printf 'b/y.sh\n' > "$STUB_CFG/diff_12"
  put_killed_12
  run dispatch launch 1122 12 13
  [ "$output" = "$(printf 'skipped 12\ndeferred 13 overlap 12=b/y.sh')" ]
  for kv in status=done parent_worktree=/work/other; do
    put_killed_12 "$kv"
    run dispatch launch 1122 12 13
    [ "$output" = "$(printf 'skipped 12\nlaunched 13')" ] || { echo "$kv: $output"; false; }
  done
  put_killed_12
  gh_seq 12 closed
  run dispatch launch 1122 12 13
  [ "$output" = "$(printf 'skipped 12\nlaunched 13')" ] || { echo "closed: $output"; false; }
}

# --- launch: 状態の記録 ---
# spec: dev-workflow-epic-state（記録の置き場・項目・launch は子のワークツリーを作る前に記録を書く・別のリポジトリの子は作らない）

@test "launch: the record is written under EPIC_STATE_ROOT with the fixed fields, nothing under ~/.claude/projects" {
  denylist_ready 1122
  make_stub orca
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  printf '%s\n' '{"result":{"worktree":{"path":"/work/issue-1123","branch":"refs/heads/oratta/issue-1123"}}}' > "$STUB_CFG/create_json_1123"
  run dispatch launch 1122 1123
  [ "$status" -eq 0 ]
  [ "$output" = "launched 1123" ]
  f="$EPIC_STATE_ROOT/oratta.claude-harness-1122/oratta.claude-harness-1123.json"
  [ -f "$f" ]
  [ ! -e "$HOME/.claude/projects" ]
  [ "$(jq -c '{schema, epic, child, repo, number, launcher, parent_worktree, worktree, branch, base, session, launch_failed, status, stop}' "$f")" = \
    '{"schema":1,"epic":"oratta/claude-harness#1122","child":"oratta/claude-harness#1123","repo":"oratta/claude-harness","number":1123,"launcher":"orca","parent_worktree":"/work/parent","worktree":"/work/issue-1123","branch":"oratta/issue-1123","base":"main","session":"term-1123","launch_failed":"","status":"running","stop":""}' ]
  jq -e '(.created_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")) and (.updated_at | test("Z$"))' "$f" >/dev/null
  # 一時ファイルもロックも残らない（記録 1 件と、禁止の一覧の置き場・親の一覧・子のコピーの 3 件）
  [ "$(find "$EPIC_STATE_ROOT" -mindepth 2 | wc -l | tr -d ' ')" -eq 4 ]
}

# #2124: 子を起動する前に、エピックの禁止の一覧（無ければ default で作る）から子のコピーを書き、
# 起動コマンドの EPIC_DISPATCH_PARENT_EPIC の直後に EPIC_DENYLIST_FILE で渡す
@test "launch: writes the child's copy of the epic denylist and passes it as EPIC_DENYLIST_FILE" {
  make_stub orca
  run dispatch launch 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "launched 11" ]
  d="$EPIC_STATE_ROOT/oratta.claude-harness-400/denylist"
  f="$d/oratta.claude-harness-11.txt"
  [ -f "$d/epic.txt" ] && [ -f "$f" ]
  [ "$(grep -v "^#" "$f" | cut -f1 | paste -sd ' ' -)" = "$(grep -v '^#' "$PLUGIN_DIR/scripts/denylist-presets/default.txt" | cut -f1 | paste -sd ' ' -)" ]
  starts_with "$(cat "$STUB_CFG/tcmd_11")" "EPIC_DISPATCH_PARENT_EPIC=400 EPIC_DENYLIST_FILE='$f' DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 ${CLD_Q} --settings"
  # 子が渡されたコピーで確かめると、一覧の項目は禁止になる
  EPIC_DENYLIST_FILE="$f" run bash "$PLUGIN_DIR/scripts/epic-denylist.sh" check policy
  [ "$status" -eq 1 ]
}

@test "launch: without EPIC_STATE_ROOT the record goes under HOME/.claude/epic-state, not projects" {
  make_stub orca
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset EPIC_STATE_ROOT
  run dispatch launch 1122 1123
  [ "$output" = "launched 1123" ]
  [ -f "$HOME/.claude/epic-state/oratta.claude-harness-1122/oratta.claude-harness-1123.json" ]
  [ ! -e "$HOME/.claude/projects" ]
}

@test "launch: the three origin forms and upper case owners give the same record path" {
  make_stub orca
  for url in ssh://git@github.com/Oratta/claude-harness git@github.com:oratta/claude-harness https://github.com/oratta/claude-harness.git/; do
    rm -rf "$EPIC_STATE_ROOT"
    printf '%s\n' "$url" > "$STUB_CFG/origin_url"
    run dispatch launch 1122 1123
    [ "$status" -eq 0 ] || { echo "$url" >&2; false; }
    [ -f "$EPIC_STATE_ROOT/oratta.claude-harness-1122/oratta.claude-harness-1123.json" ] || { echo "$url" >&2; false; }
    [ "$(jq -r .epic "$EPIC_STATE_ROOT/oratta.claude-harness-1122/oratta.claude-harness-1123.json")" = "oratta/claude-harness#1122" ]
  done
}

@test "launch: without origin no record and no worktree are made, exit 1" {
  make_stub orca
  echo 2 > "$STUB_CFG/origin_exit"
  run dispatch launch 1122 1123
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
  [ ! -e "$EPIC_STATE_ROOT/oratta.claude-harness-1122" ]
  grep -q 'cannot read the epic repository from origin: no origin' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: a gitlab origin makes nothing and names the URL on stderr" {
  make_stub orca
  echo git@gitlab.com:oratta/claude-harness.git > "$STUB_CFG/origin_url"
  run dispatch launch 1122 1123
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
  [ ! -e "$EPIC_STATE_ROOT" ] || [ -z "$(find "$EPIC_STATE_ROOT" -type f)" ]
  grep -q 'cannot read the epic repository from origin: git@gitlab.com:oratta/claude-harness.git' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: a failing worktree create leaves no record" {
  make_stub orca
  touch "$STUB_CFG/create_fail_11"
  run dispatch launch 1122 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
  [ ! -e "$(rec_of 1122 11)" ]
}

@test "launch: create without a path keeps the record with launch_failed create" {
  make_stub orca
  printf '%s\n' '{"result":{"worktree":{}}}' > "$STUB_CFG/create_json_11"
  run dispatch launch 1122 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
  [ "$(rec_get 11 launch_failed)" = create ]
  [ "$(rec_get 11 worktree)" = "" ]
}

@test "launch: a failing send keeps the record with launch_failed send and the next launch skips it" {
  make_stub orca
  printf '%s\n' '{"ok":true,"result":{"stages":["input_accepted"]}}' > "$STUB_CFG/send_json_term-11"
  run dispatch launch 1122 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
  [ "$(rec_get 11 launch_failed)" = send ]
  [ "$(rec_get 11 worktree)" = /work/issue-11 ]
  [ "$(rec_get 11 session)" = term-11 ]
  gh_seq 11 open
  run dispatch launch 1122 11
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11" ]
  [ "$(calls '^orca worktree create')" -eq 1 ]
}

@test "launch: terminal and ready failures are written to launch_failed" {
  make_stub orca
  touch "$STUB_CFG/tcreate_fail_11"
  echo 1 > "$STUB_CFG/wait_exit_term-12"
  run dispatch launch 1122 11 12
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'failed 11\nfailed 12')" ]
  [ "$(rec_get 11 launch_failed)" = terminal ]
  [ "$(rec_get 12 launch_failed)" = ready ]
}

@test "launch: a record with an empty worktree is overwritten and the worktree is made" {
  make_stub orca
  put_record 11 worktree= created_at=2020-01-01T00:00:00Z
  gh_seq 11 open
  run dispatch launch 1122 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
  [ "$(calls '^orca worktree create --name issue-11 ')" -eq 1 ]
  [ "$(rec_get 11 worktree)" = /work/issue-11 ]
  [ "$(rec_get 11 created_at)" != 2020-01-01T00:00:00Z ]
}

@test "launch: an unreadable own record is failed state-unreadable and left as is" {
  make_stub orca
  mkdir -p "$(dirname "$(rec_of 1122 11)")"
  printf '{\n' > "$(rec_of 1122 11)"
  run dispatch launch 1122 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 state-unreadable" ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
  [ "$(cat "$(rec_of 1122 11)")" = "{" ]
  grep -q "$(rec_of 1122 11)" "$BATS_TEST_TMPDIR/stderr"
  # schema の版違いと必須項目の欠けも読めない記録
  put_record 11 schema=2
  run dispatch launch 1122 11
  [ "$output" = "failed 11 state-unreadable" ]
  put_record 11
  jq -c 'del(.worktree)' "$(rec_of 1122 11)" > "$(rec_of 1122 11).x" && mv "$(rec_of 1122 11).x" "$(rec_of 1122 11)"
  run dispatch launch 1122 11
  [ "$output" = "failed 11 state-unreadable" ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
}

@test "launch: an empty-worktree record with an existing Orca worktree is filled and skipped" {
  make_stub orca
  put_record 11 worktree=
  set_list list_json "$(wt_entry 11 '')"
  run dispatch launch 1122 11
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11" ]
  [ "$(rec_get 11 worktree)" = "$BATS_TEST_TMPDIR/work/issue-11" ]
  [ "$(rec_get 11 branch)" = oratta/issue-11 ]
  [ "$(calls '^orca worktree create')" -eq 0 ]
}

@test "launch: the own empty-worktree record uses its own slot under a limit of 1" {
  make_stub orca
  put_record 11 worktree=
  gh_seq 11 open
  EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 1122 11
  [ "$status" -eq 0 ]
  [ "$output" = "launched 11" ]
  [ "$(calls '^orca worktree create --name issue-11 ')" -eq 1 ]
}

@test "launch: the same child by number and by owner/repo#N is launched once" {
  make_stub orca
  run dispatch launch 1122 11 oratta/claude-harness#11
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'launched 11\nskipped oratta/claude-harness#11')" ]
  [ "$(calls '^orca worktree create --name issue-11 ')" -eq 1 ]
}

# --- mark ---
# spec: dev-workflow-epic-state（子の側は今いるワークツリーのパスで自分の記録を探す・Orca の部品は記録を書いたあとに Orca の印へ写す）

# 今のワークツリーを子 <N> の記録の worktree にする
in_child() { echo "$BATS_TEST_TMPDIR/work/issue-$1" > "$STUB_CFG/toplevel"; }

@test "mark: done and waiting write status and mirror to the board column" {
  make_stub orca
  put_record 11; in_child 11
  run dispatch mark done 11
  [ "$status" -eq 0 ]
  [ "$output" = "marked 11 done" ]
  [ "$(rec_get 11 status)" = done ]
  [ "$(rec_get 11 stop)" = "" ]
  [ "$(calls '^orca worktree set --worktree current --workspace-status completed$')" -eq 1 ]
  run dispatch mark waiting 11
  [ "$output" = "marked 11 waiting" ]
  [ "$(rec_get 11 status)" = waiting ]
  [ "$(calls '^orca worktree set --worktree current --workspace-status in-review$')" -eq 1 ]
}

@test "mark: the record is written through a temporary file and nothing is left behind" {
  make_stub orca
  put_record 11; in_child 11
  run dispatch mark done 11
  [ "$status" -eq 0 ]
  [ "$(ls -A "$(dirname "$(rec_of 1122 11)")")" = "oratta.claude-harness-11.json" ]
  [ "$(rec_get 11 updated_at)" != "2026-01-01T00:00:00Z" ]
  rec_get 11 updated_at | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
}

@test "mark: unknown fields in the record are kept" {
  make_stub orca
  put_record 1123 extra=1; in_child 1123
  run dispatch mark done 1123
  [ "$output" = "marked 1123 done" ]
  [ "$(rec_get 1123 status)" = done ]
  [ "$(rec_get 1123 extra)" = 1 ]
}

@test "mark: a worktree without a record does nothing and creates no record" {
  make_stub orca
  put_record 12
  in_child 11
  run dispatch mark done 11
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11 no-workspace" ]
  [ "$(find "$EPIC_STATE_ROOT" -type f | wc -l | tr -d ' ')" -eq 1 ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
  rm -f "$STUB_BIN/orca"
  run dispatch mark stopped 11
  [ "$output" = "skipped 11 no-workspace" ]
}

@test "mark: another issue's record is not marked" {
  make_stub orca
  put_record 461; in_child 461
  run dispatch mark stopped 460
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 460 not-linked" ]
  [ "$(rec_get 461 stop)" = "" ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
  run dispatch mark done other/repo#461
  [ "$output" = "skipped other/repo#461 not-linked" ]
  run dispatch mark done Oratta/Claude-Harness#461
  [ "$output" = "marked Oratta/Claude-Harness#461 done" ]
}

@test "mark: two records with this worktree is failed without writing" {
  make_stub orca
  put_record 11; put_record 11 epic=oratta/claude-harness#1200
  in_child 11
  run dispatch mark done 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11" ]
  [ "$(rec_get 11 status)" = running ]
  grep -qF "$(rec_of 1122 11)" "$BATS_TEST_TMPDIR/stderr"
  grep -qF "$(rec_of 1200 11)" "$BATS_TEST_TMPDIR/stderr"
}

@test "mark: EPIC_DISPATCH_PARENT_EPIC does not change it" {
  make_stub orca
  put_record 11; in_child 11
  EPIC_DISPATCH_PARENT_EPIC=400 run dispatch mark done 11
  [ "$status" -eq 0 ]
  [ "$output" = "marked 11 done" ]
}

@test "mark: a failing mirror to Orca is still marked, with a warning" {
  make_stub orca
  put_record 1123; in_child 1123
  echo 1 > "$STUB_CFG/set_exit"
  run dispatch mark done 1123
  [ "$status" -eq 0 ]
  [ "$output" = "marked 1123 done" ]
  [ "$(rec_get 1123 status)" = done ]
  grep -qF 'could not mirror' "$BATS_TEST_TMPDIR/stderr"
}

@test "mark: without orca on PATH the record is still marked" {
  put_record 1123; in_child 1123
  run dispatch mark stopped 1123
  [ "$status" -eq 0 ]
  [ "$output" = "marked 1123 stopped" ]
  [ "$(rec_get 1123 stop)" = stopped ]
}

@test "mark: a record from another launcher is not mirrored to Orca" {
  make_stub orca
  put_record 11 launcher=tmux; in_child 11
  run dispatch mark done 11
  [ "$output" = "marked 11 done" ]
  [ "$(calls '^orca ')" -eq 0 ]
}

@test "mark: orca's own output goes to stderr" {
  make_stub orca
  put_record 11; in_child 11
  run dispatch mark done 11
  [ "${#lines[@]}" -eq 1 ]
  grep -qF '"ok":true' "$BATS_TEST_TMPDIR/stderr"
}

@test "mark: bad arguments are rejected without calling orca" {
  make_stub orca
  put_record 11; in_child 11
  run dispatch mark completed 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch mark done
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch mark done '#11'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch mark done 11 12
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch mark stop 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch mark resumed
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch mark stopped 11 12
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  EPIC_STATE_LOCK_TIMEOUT=x run dispatch mark done 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  EPIC_STATE_LOCK_TIMEOUT= run dispatch mark done 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^orca')" -eq 0 ]
  [ "$(rec_get 11 status)" = running ]
  grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
}

@test "mark: a leftover lock means failed without writing, and the lock is kept" {
  make_stub orca
  put_record 1123; in_child 1123
  mkdir "$(rec_of 1122 1123).lock"
  EPIC_STATE_LOCK_TIMEOUT=0 run dispatch mark stopped 1123
  [ "$status" -eq 1 ]
  [ "$output" = "failed 1123" ]
  [ "$(rec_get 1123 stop)" = "" ]
  [ -d "$(rec_of 1122 1123).lock" ]
  grep -qF "$(rec_of 1122 1123).lock" "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca worktree set')" -eq 0 ]
}

# spec: dev-workflow-develop（epic-dispatch.sh は子が止まった印を付け、wait が止まった子を返す）

@test "mark: stopped sets stop, not status, and mirrors the comment" {
  make_stub orca
  put_record 460 status=waiting; in_child 460
  run dispatch mark stopped 460
  [ "$status" -eq 0 ]
  [ "$output" = "marked 460 stopped" ]
  [ "$(rec_get 460 stop)" = stopped ]
  [ "$(rec_get 460 status)" = waiting ]
  [ "$(calls '^orca worktree set --worktree current --comment epic-stopped$')" -eq 1 ]
  [ "$(calls 'workspace-status')" -eq 0 ]
}

@test "mark: done does not touch stop" {
  make_stub orca
  put_record 460 stop=stopped-seen; in_child 460
  run dispatch mark done 460
  [ "$(rec_get 460 stop)" = stopped-seen ]
  [ "$(rec_get 460 status)" = done ]
}

@test "mark: resumed rewrites only a stopped or seen stop" {
  make_stub orca
  put_record 460 stop=stopped; in_child 460
  run dispatch mark resumed 460
  [ "$status" -eq 0 ]
  [ "$output" = "marked 460 resumed" ]
  [ "$(rec_get 460 stop)" = resumed ]
  [ "$(calls '^orca worktree set --worktree current --comment epic-resumed$')" -eq 1 ]
  : > "$STUB_LOG"
  put_record 460 stop=stopped-seen
  run dispatch mark resumed 460
  [ "$output" = "marked 460 resumed" ]
  [ "$(rec_get 460 stop)" = resumed ]
  : > "$STUB_LOG"
  put_record 460
  run dispatch mark resumed 460
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 460 not-stopped" ]
  [ "$(rec_get 460 stop)" = "" ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
  put_record 460 stop=resumed
  run dispatch mark resumed 460
  [ "$output" = "skipped 460 not-stopped" ]
}

@test "mark: an unreadable record is not a candidate" {
  make_stub orca
  put_record 460; in_child 460
  echo '{' > "$(rec_of 1122 460)"
  run dispatch mark stopped 460
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 460 no-workspace" ]
  [ "$(cat "$(rec_of 1122 460)")" = "{" ]
}

# --- wait ---

@test "wait: a child closing on the second poll ends with closed" {
  gh_seq 11 open
  gh_seq 12 open closed
  run dispatch wait --interval 0 --timeout 60 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "closed 12" ]
  [ "${#lines[@]}" -eq 1 ]
}

# spec: split-pr-on-growth。区切りの PR がマージされても issue が open の間は closed を出さず、
# 最後の PR（Closes #11）のマージで issue が閉じたら closed を 1 回だけ出す
@test "wait: a child whose split PR alone is merged is not reported closed while the issue is open" {
  gh_seq 11 open
  split_pr_merged_11
  run dispatch wait --interval 0 --timeout 0 11
  [ "$status" -eq 2 ]
  [[ "$output" != *"closed 11"* ]] || return 1
  [ "$(calls '^gh pr')" -eq 0 ]
}

@test "wait: the final PR closing the child issue reports closed exactly once" {
  gh_seq 11 open open closed
  split_pr_merged_11
  run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  [ "$(grep -c 'closed 11' <<<"$output")" -eq 1 ]
  [ "$(calls '^gh pr')" -eq 0 ]
}

@test "wait: all open with --timeout 0 ends with timeout after one poll" {
  gh_seq 11 open
  gh_seq 12 open
  run dispatch wait --interval 0 --timeout 0 11 12
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "timeout 11 12" ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(calls '^gh ')" -eq 2 ]
  [ "$(calls '^sleep')" -eq 0 ]
}

@test "wait: the interval is passed to sleep" {
  gh_seq 11 open open closed
  run dispatch wait --interval 7 --timeout 100 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  [ "$(calls '^sleep 7$')" -eq 2 ]
}

@test "wait: gh uses the REST issues endpoint with --jq .state" {
  gh_seq 11 closed
  run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 0 ]
  grep -q '^gh api repos/.*owner.*/.*repo.*/issues/11 --jq .state$' "$STUB_LOG"
}

@test "wait: EPIC_DISPATCH_TIMEOUT=0 alone times out" {
  gh_seq 11 open
  EPIC_DISPATCH_TIMEOUT=0 run dispatch wait --interval 0 11
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "timeout 11" ]
}

@test "wait: --timeout wins over EPIC_DISPATCH_TIMEOUT" {
  gh_seq 11 open closed
  EPIC_DISPATCH_TIMEOUT=0 run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
}

# --- wait: 上限の既定を親の会話キャッシュの有効期限で決める（#1324） ---
# spec: dev-workflow-develop（上限を明示しない wait は親の会話キャッシュの有効期限で上限を決める／
#   上限を明示した wait は有効期限を読まない／cache_ttl_of はワークツリーの会話で最後にキャッシュを書いた行を読む／
#   cache_ttl_of は会話を持つ CLI のセッションの行だけを読む／
#   cache_ttl_of は置き場の直下だけを読み、引数が空なら置き場を読まない／
#   cache_ttl_of は有効期限と時刻を 1 行で返し、判定できなければ何も出さない）
# sleep はスタブで経過時間が進まないので、上限は stderr の `wait limit` の行で確かめる。
# stderr は完全一致で見ず、その行を含むことで見る

# 親のワークツリー（/work/parent）のトランスクリプトに、<分> 前の assistant の行を 1 行足す
# （<ファイル名> <分> <5m の書き込み> <1h の書き込み> [行に足す JSON の項目] [entrypoint]）。書き込みの値は JSON のまま書く。
# ファイル名に / を含めれば置き場の下のサブディレクトリに置く。entrypoint は既定で cli（対話の CLI のセッション）で、
# none を渡すと entrypoint の項目を書かない（entrypoint を書かない古い版の行）
put_parent_cache() {
  local name="$1" ago="$2" m5="$3" h1="$4" extra="${5-}" ep="${6-cli}" dir ts
  [ "$ep" = none ] || extra="\"entrypoint\":\"$ep\"${extra:+,$extra}"
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  dir="$CLAUDE_PROJECTS_DIR/-work-parent"
  mkdir -p "$(dirname "$dir/$name.jsonl")"
  ts="$(python3 -c "import datetime;print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(minutes=$ago)).strftime('%Y-%m-%dT%H:%M:%S.000Z'))")"
  printf '{"type":"assistant","timestamp":"%s",%s"message":{"usage":{"cache_creation":{"ephemeral_5m_input_tokens":%s,"ephemeral_1h_input_tokens":%s}}}}\n' \
    "$ts" "${extra:+$extra,}" "$m5" "$h1" >> "$dir/$name.jsonl"
}

# stderr に <行> と同じ行があるか（無ければ stderr を出して失敗）
stderr_has() {
  grep -qxF -- "$1" "$BATS_TEST_TMPDIR/stderr" || { echo "stderr:"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
}

@test "Codex saved conversation: wait syncs the terminal state and child-log reports its event ID" {
  make_stub orca
  local wt="$BATS_TEST_TMPDIR/work/issue-11" thread=12345678-1234-1234-1234-123456789abc
  local home="$BATS_TEST_TMPDIR/codex" at=2026-11-30T00:00:00Z
  put_record 11 child_cli=codex "codex_home=$home" "codex_thread_id=$thread"
  mkdir -p "$home/sessions"
  local rollout="$home/sessions/rollout-test-$thread.jsonl"
  jq -cn --arg a "$at" --arg w "$wt" --arg t "$thread" '
    def row($type; $payload): {type:$type,timestamp:$a,payload:$payload};
    def event($payload): row("event_msg"; $payload + {turn_id:"turn-1"});
    row("session_meta"; {id:$t,cwd:$w}),
    event({type:"task_started"}),
    event({type:"item_completed",item:{type:"UserMessage",id:"input_1",content:[{type:"text",text:"親エピック #1122の判断（主の承認ではない）: 確認"}]}}),
    event({type:"item_completed",item:{type:"AgentMessage",id:"msg_stop",phase:"final_answer",content:[{type:"Text",text:"止まった理由: 開始時の版検査が continue\n状態: 主の返事待ち — 子 issue 用の候補の印を発行してください"}]}}),
    event({type:"task_complete"})' > "$BATS_TEST_TMPDIR/completed-rollout"
  # A final answer fragment is insufficient while the current turn is active.
  sed '$d' "$BATS_TEST_TMPDIR/completed-rollout" > "$rollout"
  gh_seq 11 open
  run dispatch wait --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]
  jq -e '.turn_state == null' "$(rec_of 1122 11)"

  # A completed turn without a state line is also insufficient.
  jq -c 'if .payload.item.id == "msg_stop" then
    .payload.item.content[0].text = "確認しました" else . end' \
    "$BATS_TEST_TMPDIR/completed-rollout" > "$rollout"
  gh_seq 11 open
  run dispatch wait --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]
  jq -e '.turn_state == null' "$(rec_of 1122 11)"

  jq -c 'select(.type != "session_meta") | .payload.turn_id = "turn-2"
    | if .payload.item.id == "input_1" then .payload.item.id = "input_2" else . end' \
    "$BATS_TEST_TMPDIR/completed-rollout" >> "$rollout"
  gh_seq 11 open
  run dispatch wait --timeout 0 --watch-stopped 11
  [ "$status" -eq 0 ]
  [[ "$output" == stopped\ 11* ]] || return 1
  jq -e '.turn_input.generation == 2 and .stop_uuid == "msg_stop"' "$(rec_of 1122 11)"
  run dispatch child-log --last 11
  [ "$status" -eq 0 ]
  jq -e '.uuid == "msg_stop" and .stop_uuid == "msg_stop"' <<< "$output"

  # Relaunch input is recorded as startup, and an ordinary work report cannot
  # revive the previous version-check stop.
  jq -c 'select(.type != "session_meta") | .payload.turn_id = "turn-3"
    | if .payload.item.id == "input_1" then
      .payload.item.id = "input_3" | .payload.item.content[0].text = "$develop #11 （エピック #1122 の子。返事を受けて起動し直し）"
      elif .payload.item.id == "msg_stop" then .payload.item.id = "msg_startup"
      else . end' "$BATS_TEST_TMPDIR/completed-rollout" >> "$rollout"
  gh_seq 11 open
  run dispatch wait --timeout 0 --watch-stopped 11
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  jq -e '.turn_input.sender == "startup" and .stop_uuid == "msg_startup"' "$(rec_of 1122 11)"

  jq -c 'select(.type != "session_meta") | .payload.turn_id = "turn-4"
    | if .payload.item.id == "input_1" then .payload.item.id = "input_4"
      elif .payload.item.id == "msg_stop" then
      .payload.item.id = "msg_report" | .payload.item.content[0].text = "状態: 作業報告 — 版検査を確認した"
      else . end' "$BATS_TEST_TMPDIR/completed-rollout" >> "$rollout"
  gh_seq 11 open
  run dispatch wait --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  jq -e '.turn_state.value == "作業報告" and .turn_state.generation == .turn_input.generation' "$(rec_of 1122 11)"

  jq -c 'select(.type != "session_meta") | .payload.turn_id = "turn-5"
    | if .payload.item.id == "input_1" then .payload.item.id = "input_5"
      elif .payload.item.id == "msg_stop" then .payload.item.id = "msg_race_stop"
      else . end' "$BATS_TEST_TMPDIR/completed-rollout" >> "$rollout"
  jq -c 'select(.type != "session_meta") | .payload.turn_id = "turn-6"
    | if .payload.item.id == "input_1" then .payload.item.id = "input_6"
      elif .payload.item.id == "msg_stop" then
        .payload.item.id = "msg_after_race" | .payload.item.content[0].text = "状態: 作業報告 — 再開"
      else . end' "$BATS_TEST_TMPDIR/completed-rollout" > "$BATS_TEST_TMPDIR/next-turn"
  export REAL_PYTHON_FOR_RACE="$(command -v python3)" CODEX_RACE_ROLLOUT="$rollout"
  cat > "$STUB_BIN/python3" <<'SH'
#!/usr/bin/env bash
if [[ "$1" == */child-log-read.py && "$2" == --codex && -e "$BATS_TEST_TMPDIR/next-turn" ]]; then
  cat "$BATS_TEST_TMPDIR/next-turn" >> "$CODEX_RACE_ROLLOUT"
  mv "$BATS_TEST_TMPDIR/next-turn" "$BATS_TEST_TMPDIR/appended-turn"
fi
exec "$REAL_PYTHON_FOR_RACE" "$@"
SH
  chmod +x "$STUB_BIN/python3"
  gh_seq 11 open
  run dispatch wait --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  [ -f "$BATS_TEST_TMPDIR/appended-turn" ]
  jq -e '.turn_input.codex_turn_id == "turn-6" and .stop_uuid != "msg_after_race"' "$(rec_of 1122 11)"
}

@test "Codex merge wait: sender controls stop and completed close permits done inference" {
  make_stub orca
  local wt="$BATS_TEST_TMPDIR/work/issue-11" thread=12345678-1234-1234-1234-123456789abc
  local home="$BATS_TEST_TMPDIR/codex" at=2026-01-01T00:00:00Z
  local rollout="$home/sessions/rollout-test-$thread.jsonl" sender prompt
  local report=$'主がこのセッションで次にすること: GitHub の PR #12 の画面でマージする\nhttps://github.com/example/project/pull/12\n止まった理由: PR のマージ待ち（human-merge）: https://github.com/example/project/pull/12\n状態: 主の返事待ち — PR #12 のマージ待ち'
  mkdir -p "$home/sessions"
  for sender in startup parent owner; do
    put_record 11 child_cli=codex "codex_home=$home" "codex_thread_id=$thread"
    case "$sender" in
      startup) prompt='$develop #11 （エピック #1122 の子。親ワークツリー /work/parent から Orca で起動）' ;;
      parent) prompt='親エピック #1122 の判断（主の承認ではない）: 続けてください' ;;
      owner) prompt='作業を続けてください' ;;
    esac
    jq -cn --arg a "$at" --arg w "$wt" --arg t "$thread" --arg prompt "$prompt" --arg report "$report" '
      def row($type; $payload): {type:$type,timestamp:$a,payload:$payload};
      def event($payload): row("event_msg"; $payload + {turn_id:"turn-1"});
      row("session_meta"; {id:$t,cwd:$w}),
      event({type:"task_started"}),
      event({type:"item_completed",item:{type:"UserMessage",id:"input_1",content:[{type:"text",text:$prompt}]}}),
      event({type:"item_completed",item:{type:"AgentMessage",id:"msg_merge",phase:"final_answer",content:[{type:"Text",text:$report}]}}),
      event({type:"task_complete"})' > "$rollout"
    gh_seq 11 open
    if [ "$sender" = owner ]; then
      EPIC_DISPATCH_OWNER_AWAY_SEC=999999999 run dispatch wait --timeout 0 --watch-stopped 11
      [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
      gh_seq 11 open
      EPIC_DISPATCH_OWNER_AWAY_SEC=0 run dispatch wait --timeout 0 --watch-stopped 11
      [ "$status" -eq 0 ]; [ "$output" = 'owner-away 11' ]
      [ "$(rec_get 11 stop)" = '' ]
    else
      run dispatch wait --timeout 0 --watch-stopped 11
      [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
      [ "$(rec_get 11 stop)" = stopped-seen ]
    fi
    jq -e --arg sender "$sender" '.turn_input.sender == $sender
      and .turn_state.value == "主の返事待ち" and .turn_state.summary == "PR #12 のマージ待ち"' "$(rec_of 1122 11)"
    for issue_state in open 'closed not_planned 2400' 'closed completed 10'; do
      gh_seq 11 "$issue_state"
      run dispatch wait --timeout 0 --watch-done 11
      [ "$status" -eq 2 ]; [ "$output" = timeout ]
      [ "$(rec_get 11 status)" = running ]
    done
    gh_seq 11 'closed completed 2400'
    run dispatch wait --timeout 0 --watch-done 11
    [ "$status" -eq 0 ]; [ "$output" = 'done 11' ]
    [ "$(rec_get 11 status)" = done ]
  done
}

@test "wait limit: a parent writing the 1h cache waits 3000 seconds" {
  put_parent_cache s1 3 0 1200
  gh_seq 11 closed
  run dispatch wait 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  [ "${#lines[@]}" -eq 1 ]
  stderr_has "wait limit 3000 (parent cache 1h)"
}

@test "wait limit: Codex parent uses only its rollout and caps explicit waits" {
  local home="$BATS_TEST_TMPDIR/codex" thread=12345678-1234-1234-1234-123456789abc
  mkdir -p "$home/sessions"
  cat > "$home/sessions/rollout-test-$thread.jsonl" <<EOF
{"type":"session_meta","timestamp":"2026-11-30T00:00:00Z","payload":{"id":"$thread","cwd":"/work/parent"}}
{"type":"event_msg","timestamp":"2026-11-30T00:00:00Z","payload":{"type":"task_started","turn_id":"turn-1"}}
{"type":"event_msg","timestamp":"2026-11-30T00:00:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":100}}}}
EOF
  put_parent_cache s1 3 800 0
  cat > "$STUB_BIN/date" <<'SH'
#!/bin/bash
printf '%s\n' "$TEST_NOW"
SH
  chmod +x "$STUB_BIN/date"
  export TEST_NOW=1795996800
  gh_seq 11 closed
  run dispatch wait --codex "$home" /work/parent "$thread" 11
  [ "$status" -eq 0 ]
  stderr_has 'wait limit 1500 (parent cache codex)'
  export TEST_NOW=1795997400
  gh_seq 11 open
  run dispatch wait --codex "$home" /work/parent "$thread" --interval 901 --timeout 21600 11
  [ "$status" -eq 2 ]
  stderr_has 'wait limit 900 (parent cache codex)'
  export TEST_NOW=1795998300
  gh_seq 11 open
  run dispatch wait --codex "$home" /work/parent "$thread" 11
  [ "$status" -eq 2 ]
  [ "$output" = 'timeout 11' ]
  stderr_has 'wait limit 0 (parent cache codex)'
  gh_seq 11 open
  run dispatch wait --codex "$home" /work/other "$thread" 11
  [ "$status" -eq 2 ]
  stderr_has 'wait limit 0 (parent cache codex-unknown)'
}

@test "wait limit: a parent writing only the 5m cache waits 21600 seconds" {
  put_parent_cache s1 3 800 0
  gh_seq 11 closed
  run dispatch wait 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  stderr_has "wait limit 21600 (parent cache 5m)"
}

@test "wait limit: no transcript place for the parent waits 3000 seconds as unknown" {
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  gh_seq 11 closed
  run dispatch wait 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  stderr_has "wait limit 3000 (parent cache unknown)"
}

@test "wait limit: an explicit limit does not read the cache and prints no limit line" {
  put_parent_cache s1 3 800 0
  printf '#!/bin/sh\necho python3 >> "$STUB_LOG"\nexit 1\n' > "$STUB_BIN/python3"; chmod +x "$STUB_BIN/python3"
  gh_seq 11 open
  run dispatch wait --interval 0 --timeout 0 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 11" ]
  [ ! -s "$BATS_TEST_TMPDIR/stderr" ] || { cat "$BATS_TEST_TMPDIR/stderr"; false; }
  EPIC_DISPATCH_TIMEOUT=0 run dispatch wait --interval 0 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 11" ]
  [ ! -s "$BATS_TEST_TMPDIR/stderr" ] || { cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls python3)" -eq 0 ]
}

@test "wait limit: an empty EPIC_DISPATCH_TIMEOUT counts as not given" {
  put_parent_cache s1 3 800 0
  gh_seq 11 closed
  EPIC_DISPATCH_TIMEOUT= run dispatch wait 11
  [ "$status" -eq 0 ]
  stderr_has "wait limit 21600 (parent cache 5m)"
}

@test "wait limit: lines without cache writes, older lines, sidechains and subagents do not decide" {
  put_parent_cache s1 30 900 0
  put_parent_cache s2 20 0 1500
  put_parent_cache s1 10 0 0
  put_parent_cache s1 9 '"x"' 0
  put_parent_cache s2 8 700 0 '"isSidechain":true'
  put_parent_cache s2/subagents/agent-a 5 600 0
  printf '%s\n' 'not json' '[1,2]' '{"type":"assistant","timestamp":5}' '{"type":"assistant","entrypoint":"cli","timestamp":5,"message":{"usage":{"cache_creation":{"ephemeral_5m_input_tokens":900,"ephemeral_1h_input_tokens":0}}}}' >> "$CLAUDE_PROJECTS_DIR/-work-parent/s1.jsonl"
  gh_seq 11 closed
  run dispatch wait 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  stderr_has "wait limit 3000 (parent cache 1h)"
}

@test "wait limit: lines of sessions without a conversation do not decide" {
  put_parent_cache s1 30 0 1200
  put_parent_cache s2 10 900 0 '' sdk-py
  put_parent_cache s2 8 900 0 '' sdk-cli
  put_parent_cache s2 6 900 0 '' none
  grep -q '"entrypoint":"cli"' "$CLAUDE_PROJECTS_DIR/-work-parent/s1.jsonl"
  ! grep -q '"entrypoint"' <(tail -1 "$CLAUDE_PROJECTS_DIR/-work-parent/s2.jsonl") || return 1
  gh_seq 11 closed
  run dispatch wait 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  stderr_has "wait limit 3000 (parent cache 1h)"
}

@test "wait limit: an empty worktree path does not read the parent of the transcript places" {
  : >| "$STUB_CFG/toplevel"
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  mkdir -p "$CLAUDE_PROJECTS_DIR"
  put_parent_cache s1 3 800 0
  mv "$CLAUDE_PROJECTS_DIR/-work-parent/s1.jsonl" "$CLAUDE_PROJECTS_DIR/s1.jsonl"
  gh_seq 11 closed
  run dispatch wait 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  stderr_has "wait limit 3000 (parent cache unknown)"
}

@test "wait limit: a line writing both 5m and 1h counts as 1h" {
  put_parent_cache s1 30 800 0
  put_parent_cache s1 3 400 1200
  gh_seq 11 closed
  run dispatch wait 11
  [ "$status" -eq 0 ]
  stderr_has "wait limit 3000 (parent cache 1h)"
}

# 順番 2 の change が使う出力の形は wait からは見えないので、スクリプトから 2 つの関数だけを取り出して呼ぶ
@test "cache_ttl_of: prints the ttl and the epoch seconds of the last writing line, or nothing" {
  put_parent_cache s1 30 0 1200
  put_parent_cache s1 3 800 0
  local fns="$BATS_TEST_TMPDIR/fns.sh" want
  sed -n '/^transcript_dir() {/,/^}/p;/^cache_ttl_of() {/,/^}/p' "$SCRIPT" > "$fns"
  grep -q '^cache_ttl_of() {' "$fns"
  want="$(python3 -c "import datetime;print(int(datetime.datetime.fromisoformat('$(tail -1 "$CLAUDE_PROJECTS_DIR/-work-parent/s1.jsonl" | jq -r .timestamp)'.replace('Z','+00:00')).timestamp()))")"
  run bash -c '. "$1"; cache_ttl_of /work/parent' _ "$fns"
  [ "$status" -eq 0 ]
  [ "$output" = "5m $want" ]
  run bash -c '. "$1"; cache_ttl_of ""' _ "$fns"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run bash -c '. "$1"; cache_ttl_of /work/none' _ "$fns"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "wait: EPIC_DISPATCH_INTERVAL sets the default and --interval wins" {
  gh_seq 11 open closed
  EPIC_DISPATCH_INTERVAL=5 run dispatch wait --timeout 60 11
  [ "$status" -eq 0 ]
  [ "$(calls '^sleep 5$')" -eq 1 ]
  : > "$STUB_LOG"; rm -f "$STUB_CFG/ghcount_11"
  EPIC_DISPATCH_INTERVAL=5 run dispatch wait --interval 3 --timeout 60 11
  [ "$status" -eq 0 ]
  [ "$(calls '^sleep 3$')" -eq 1 ]
  [ "$(calls '^sleep 5$')" -eq 0 ]
}

@test "wait: gh failing every poll ends with error after three polls" {
  gh_seq 11 FAIL
  run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 1 ]
  [ "$output" = "error gh 11" ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(calls '^gh ')" -eq 3 ]
}

@test "wait: gh's stderr is shown right before the error line" {
  gh_seq 11 FAIL
  run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 1 ]
  [ "$output" = "error gh 11" ]
  grep -qF 'gh: mock failure for issue 11' "$BATS_TEST_TMPDIR/stderr"
  grep -qF '(poll 3)' "$BATS_TEST_TMPDIR/stderr"
  [ "$(grep -c 'mock failure' "$BATS_TEST_TMPDIR/stderr")" -eq 1 ]
}

@test "wait: one child failing while another stays open still ends with error" {
  gh_seq 11 FAIL
  gh_seq 12 open
  run dispatch wait --interval 0 --timeout 60 11 12
  [ "$status" -eq 1 ]
  [ "$output" = "error gh 11" ]
  [ "$(calls 'issues/11 ')" -eq 3 ]
}

@test "wait: an empty state counts as a failure" {
  gh_seq 11 ""
  run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 1 ]
  [ "$output" = "error gh 11" ]
}

@test "wait: a clean poll resets the failure count" {
  gh_seq 11 FAIL FAIL open FAIL FAIL closed
  run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  [ "$(calls '^gh ')" -eq 6 ]
}

@test "wait: a closed child wins over another child's failure" {
  gh_seq 11 FAIL
  gh_seq 12 closed
  run dispatch wait --interval 0 --timeout 60 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "closed 12" ]
}

@test "wait: timeout lists children that failed on the last poll too" {
  gh_seq 11 FAIL
  gh_seq 12 open
  run dispatch wait --interval 0 --timeout 0 11 12
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "timeout 11 12" ]
}

@test "wait: no children, a non-numeric child, or a bad interval is rejected" {
  run dispatch wait --interval 0 --timeout 0
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch wait --interval 0 --timeout 0 '#11'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch wait --interval -1 --timeout 0 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch wait --interval 1.5 --timeout 0 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch wait --interval 0 --timeout abc 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait: --watch-done ends with done when the record's status becomes done while the issue stays open" {
  make_stub orca
  gh_seq 11 open
  put_record 11 status=waiting
  on_poll 11 2 status=done
  run dispatch wait --interval 0 --timeout 60 --watch-done 11 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "done 11" ]
  [ "$(calls '^gh ')" -eq 2 ]
  [ "$(calls '^orca')" -eq 0 ]
}

@test "wait: closed and done in the same poll print two lines, closed first" {
  make_stub orca
  gh_seq 12 closed
  put_record 11 status=done
  put_record 12 status=waiting
  run dispatch wait --interval 0 --timeout 60 --watch-done 11 --watch-done 12 12
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "closed 12" ]
  [ "${lines[1]}" = "done 11" ]
}

@test "wait: --watch-done alone waits without gh and times out with a bare timeout" {
  make_stub orca
  put_record 11 status=waiting
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "timeout" ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait: orca is never called, with or without --watch-done" {
  make_stub orca
  gh_seq 11 closed
  run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  put_record 12 status=done
  run dispatch wait --interval 0 --timeout 0 --watch-done 12
  [ "$output" = "done 12" ]
  [ "$(calls '^orca')" -eq 0 ]
}

# --- wait --watch-done: 完了の推定 ---
# spec: dev-workflow-develop（epic-dispatch.sh wait は完了の印の無いまま記録先が閉じて動きの止まった子を完了と推定する）
# spec: dev-workflow-epic-state（wait --watch-done は推定した完了を記録に書き、Orca の印へ写す）

# 子 11 のトランスクリプトに、<分> 前の timestamp を持つ行を 1 行足す（<分> [ファイル名] [type]）。
# 足した timestamp を $BATS_TEST_TMPDIR/ts_<ファイル名> に書く
put_activity() {
  local ago="$1" name="${2-s1}" type="${3-assistant}"
  local p="$BATS_TEST_TMPDIR/work/issue-11" dir ts
  dir="$BATS_TEST_TMPDIR/projects/$(printf '%s' "$p" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$dir"
  ts="$(python3 -c "import datetime;print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(minutes=$ago)).strftime('%Y-%m-%dT%H:%M:%S.000Z'))")"
  printf '{"type":"%s","timestamp":"%s"}\n' "$type" "$ts" >> "$dir/$name.jsonl"
  printf '%s\n' "$ts" > "$BATS_TEST_TMPDIR/ts_$name"
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
}

# 推定される条件: 記録は running・stop 空・extra 付き、トランスクリプトの最後の活動が 40 分前、issue は completed で閉じた
infer_ready() {
  make_stub orca
  put_record 11 extra=1
  put_activity 50
  put_activity 40
  gh_seq 11 "closed completed 2400"
}

@test "wait infer: a closed, idle child without the done mark is inferred done" {
  infer_ready
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG" "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "done 11" ]
  [ "$(rec_get 11 status)" = done ]
  rec_get 11 done_inferred_at | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
  [ "$(rec_get 11 done_inferred_last_activity)" = "$(cat "$BATS_TEST_TMPDIR/ts_s1")" ]
  [ "$(rec_get 11 extra)" = 1 ]
  [ "$(rec_get 11 schema)" = 1 ]
  [ ! -e "$(rec_of 1122 11).lock" ]
  [ -z "$(ls -A "$(dirname "$(rec_of 1122 11)")" | grep -F .tmp)" ]
  grep -q '^inferred done 11: issue closed as completed, no transcript activity since ' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^gh ')" -eq 1 ]
  grep -F 'gh api' "$STUB_LOG" | grep -qF 'repos/\{owner\}/\{repo\}/issues/11'
}

@test "wait infer: an Orca child inferred done is mirrored to the completed mark once" {
  infer_ready
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$output" = "done 11" ]
  [ "$(calls "^orca worktree set --worktree path:$BATS_TEST_TMPDIR/work/issue-11 --workspace-status completed\$")" -eq 1 ]
}

@test "wait infer: a tmux child inferred done calls no orca" {
  infer_ready
  put_record 11 launcher=tmux
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$output" = "done 11" ]
  [ "$(calls '^orca')" -eq 0 ]
}

@test "wait infer: activity newer than the threshold is not inferred and gh is not called" {
  infer_ready
  put_activity 10
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout" ]
  [ "$(rec_get 11 status)" = running ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait infer: a newer line of any type counts as activity" {
  infer_ready
  put_activity 5 s1 user
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$output" = "timeout" ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait infer: no transcript is not inferred and gh is not called" {
  make_stub orca
  put_record 11
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  gh_seq 11 "closed completed 2400"
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout" ]
  [ "$(rec_get 11 status)" = running ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait infer: a transcript without any timestamp is not inferred" {
  infer_ready
  rm -rf "$BATS_TEST_TMPDIR/projects"
  put_activity 40
  sed -i.bak 's/"timestamp":"[^"]*"/"x":1/' "$BATS_TEST_TMPDIR"/projects/*/s1.jsonl
  rm -f "$BATS_TEST_TMPDIR"/projects/*/s1.jsonl.bak
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$output" = "timeout" ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait infer: two transcripts with one newer than the threshold are not inferred" {
  infer_ready
  put_activity 10 s2
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout" ]
  [ "$(rec_get 11 status)" = running ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait infer: two transcripts both older than the threshold are inferred with the newest timestamp" {
  infer_ready
  put_activity 45 s2
  put_activity 35 s2
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$status" -eq 0 ]
  [ "$output" = "done 11" ]
  [ "$(rec_get 11 done_inferred_last_activity)" = "$(cat "$BATS_TEST_TMPDIR/ts_s2")" ]
}

@test "wait infer: waiting and stopped children are not inferred and gh is not called" {
  local kv
  for kv in status=waiting stop=stopped; do
    infer_ready
    put_record 11 extra=1 "$kv"
    : > "$STUB_LOG"
    before="$(cat "$(rec_of 1122 11)")"
    run dispatch wait --interval 0 --timeout 0 --watch-done 11
    [ "$status" -eq 2 ] || { echo "$kv: status=$status output=$output"; false; }
    [ "$output" = "timeout" ]
    [ "$(cat "$(rec_of 1122 11)")" = "$before" ]
    [ "$(calls '^gh ')" -eq 0 ] || { echo "$kv"; cat "$STUB_LOG"; false; }
  done
}

@test "wait infer: a stopped-seen child meeting the conditions is inferred done and keeps stop and stop_uuid" {
  infer_ready
  put_record 11 extra=1 stop=stopped-seen stop_uuid=d1
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG" "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "done 11" ]
  [ "$(rec_get 11 status)" = done ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(rec_get 11 stop_uuid)" = d1 ]
  [ "$(rec_get 11 done_inferred_last_activity)" = "$(cat "$BATS_TEST_TMPDIR/ts_s1")" ]
}

@test "wait infer: an open issue or one closed as not_planned is not inferred" {
  local v
  for v in "open " "closed not_planned 2400"; do
    infer_ready
    gh_seq 11 "$v"
    rm -f "$STUB_CFG/ghcount_11"
    run dispatch wait --interval 0 --timeout 0 --watch-done 11
    [ "$status" -eq 2 ] || { echo "$v: status=$status output=$output"; false; }
    [ "$output" = "timeout" ]
    [ "$(rec_get 11 status)" = running ]
  done
}

@test "wait infer: an issue closed less than the threshold ago or without closed_at is not inferred" {
  local v
  for v in "closed completed 60" "closed completed "; do
    infer_ready
    gh_seq 11 "$v"
    rm -f "$STUB_CFG/ghcount_11"
    run dispatch wait --interval 0 --timeout 0 --watch-done 11
    [ "$status" -eq 2 ] || { echo "[$v]: status=$status output=$output"; false; }
    [ "$output" = "timeout" ]
    [ "$(rec_get 11 status)" = running ]
  done
  # 閾値を閉じてからの秒数より短くすれば推定する
  gh_seq 11 "closed completed 60"
  rm -f "$STUB_CFG/ghcount_11"
  EPIC_DISPATCH_DONE_IDLE_SEC=30 run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$output" = "done 11" ]
}

@test "wait infer: the inference reads closed_at with state and state_reason in one gh call" {
  infer_ready
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$output" = "done 11" ]
  [ "$(calls '^gh ')" -eq 1 ]
  grep -F 'gh api' "$STUB_LOG" | grep -F 'state_reason' | grep -qF 'closed_at'
}

@test "wait infer: a newer line only in a subagent transcript is not inferred" {
  infer_ready
  local dir="$BATS_TEST_TMPDIR/projects/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$dir/s1/subagents"
  ts="$(python3 -c "import datetime;print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(minutes=10)).strftime('%Y-%m-%dT%H:%M:%S.000Z'))")"
  printf '{"type":"assistant","timestamp":"%s"}\n' "$ts" > "$dir/s1/subagents/agent-a1.jsonl"
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "timeout" ]
  [ "$(rec_get 11 status)" = running ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait infer: a child whose record changes before the write is not inferred" {
  infer_ready
  # 推定の gh の呼び出し（子 11 の 1 回目）の間に子が waiting の印を付けた
  on_poll 11 1 status=waiting
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "timeout" ]
  [ "$(rec_get 11 status)" = waiting ]
  [ "$(rec_get 11 done_inferred_at)" = null ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
  [ ! -e "$(rec_of 1122 11).lock" ]
}

@test "wait infer: without CLAUDE_PROJECTS_DIR the transcripts are read under CLAUDE_CONFIG_DIR" {
  infer_ready
  mkdir -p "$BATS_TEST_TMPDIR/cfg"
  mv "$BATS_TEST_TMPDIR/projects" "$BATS_TEST_TMPDIR/cfg/projects"
  unset CLAUDE_PROJECTS_DIR
  CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg" run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "done 11" ]
}

@test "wait infer: a failing gh for the inference is neither inferred nor counted as a failed poll" {
  infer_ready
  gh_seq 11 FAIL
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "timeout" ]
  [ "$(rec_get 11 status)" = running ]
  # 4 回続けて失敗しても error で終わらず、次に読めたポーリングで推定する
  gh_seq 11 FAIL FAIL FAIL FAIL "closed completed 2400"
  rm -f "$STUB_CFG/ghcount_11"
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "done 11" ]
  [ "$(cat "$STUB_CFG/ghcount_11")" -eq 5 ]
}

@test "wait infer: EPIC_DISPATCH_DONE_IDLE_SEC changes the threshold" {
  infer_ready
  rm -rf "$BATS_TEST_TMPDIR/projects"
  put_activity 10
  EPIC_DISPATCH_DONE_IDLE_SEC=300 run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "done 11" ]
}

@test "wait infer: a wrong EPIC_DISPATCH_DONE_IDLE_SEC prints usage and calls no gh" {
  local v
  for v in abc "" 1.5; do
    infer_ready
    : > "$STUB_LOG"
    EPIC_DISPATCH_DONE_IDLE_SEC="$v" run dispatch wait --interval 0 --timeout 60 --watch-done 11
    [ "$status" -eq 1 ] || { echo "[$v]: status=$status output=$output"; false; }
    [ -z "$output" ]
    grep -qF 'EPIC_DISPATCH_DONE_IDLE_SEC' "$BATS_TEST_TMPDIR/stderr"
    grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
    [ "$(calls '^gh ')" -eq 0 ]
    [ "$(rec_get 11 status)" = running ]
  done
}

@test "wait infer: a wrong EPIC_DISPATCH_DONE_IDLE_SEC is ignored without --watch-done" {
  make_stub orca
  gh_seq 11 closed
  EPIC_DISPATCH_DONE_IDLE_SEC=abc run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
}

@test "wait infer: a left lock fails three polls with error workspaces and the record stays running" {
  infer_ready
  mkdir "$(rec_of 1122 11).lock"
  EPIC_STATE_LOCK_TIMEOUT=0 run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$status" -eq 1 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "error workspaces" ]
  [ "$(rec_get 11 status)" = running ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
}

@test "wait infer: the same child as a positional argument and --watch-done prints closed then done" {
  infer_ready
  gh_seq 11 closed "closed completed 2400"
  run dispatch wait --interval 0 --timeout 60 --watch-done 11 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "closed 11" ]
  [ "${lines[1]}" = "done 11" ]
  [ "$(rec_get 11 status)" = done ]
}

@test "wait infer: a child that already marked done is reported without inference" {
  infer_ready
  put_record 11 status=done
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$output" = "done 11" ]
  [ "$(calls '^gh ')" -eq 0 ]
  [ "$(rec_get 11 done_inferred_at)" = null ]
}

@test "script: the head comment of wait describes the inference" {
  h="$(sed -n '1,/^set -uo pipefail/p' "$SCRIPT")"
  printf '%s\n' "$h" | grep -qF 'EPIC_DISPATCH_DONE_IDLE_SEC'
  printf '%s\n' "$h" | grep -qF 'done_inferred_at'
  printf '%s\n' "$h" | grep -qF 'wait は完了の印の無いまま記録先が閉じて動きの止まった子を完了と推定する'
  grep -qF 'done_inferred_last_activity' "$PLUGIN_DIR/scripts/epic-state.sh"
}

@test "wait: the done mark only on Orca's board does not wake the parent" {
  # spec: dev-workflow-epic-state（Orca の印だけでは wait は起きない）
  make_stub orca
  set_current 400
  set_list list_json "$(wt_entry 12 completed)"
  put_record 12 status=running
  run dispatch wait --interval 0 --timeout 0 --watch-done 12
  [ "$status" -eq 2 ]
  [ "$output" = "timeout" ]
}

@test "wait: records of another parent worktree or another epic repository do not count" {
  make_stub orca
  put_record 11 status=done parent_worktree=/work/other
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout" ]
  rm -rf "$EPIC_STATE_ROOT"
  put_record 11 status=done repo=genetta-inc/flatmate child=genetta-inc/flatmate#11
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout" ]
  run dispatch wait --interval 0 --timeout 0 --watch-done genetta-inc/flatmate#11
  [ "$status" -eq 0 ]
  [ "$output" = "done genetta-inc/flatmate#11" ]
}

@test "wait: two records for the same child under the same parent are not looked at" {
  make_stub orca
  put_record 11 status=done
  put_record 11 status=done epic=oratta/claude-harness#900
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout" ]
}

@test "wait: three polls with an unreadable record end with error workspaces and leave the record" {
  # spec: dev-workflow-epic-state（読めない記録が続くと wait は error workspaces）
  make_stub orca
  gh_seq 11 open
  put_record 11 stop=paused
  before="$(cat "$(rec_of 1122 11)")"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 1 ]
  [ "$output" = "error workspaces" ]
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ]
  grep -qF "$(rec_of 1122 11)" "$BATS_TEST_TMPDIR/stderr"
  mkdir -p "$EPIC_STATE_ROOT/oratta.claude-harness-1122"
  printf '{\n' > "$(rec_of 1122 12)"
  run dispatch wait --interval 0 --timeout 60 --watch-done 12
  [ "$status" -eq 1 ]
  [ "$output" = "error workspaces" ]
}

@test "wait: stop seen and an empty status are unreadable, not matched as substrings" {
  make_stub orca
  gh_seq 11 open
  put_record 11 stop=seen
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 1 ]
  [ "$output" = "error workspaces" ]
  put_record 11 status=
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$status" -eq 1 ]
  [ "$output" = "error workspaces" ]
}

@test "wait: an unreadable record with a failing gh child ends with error gh" {
  make_stub orca
  put_record 11 status=bogus
  gh_seq 12 FAIL
  run dispatch wait --interval 0 --timeout 60 --watch-done 11 12
  [ "$status" -eq 1 ]
  [ "$output" = "error gh 12" ]
}

@test "wait: --watch-done fails with no stdout when the current worktree cannot be read, but not for lack of orca" {
  make_stub orca
  printf '#!/bin/bash\nexit 1\n' > "$STUB_BIN/git"; chmod +x "$STUB_BIN/git"
  run dispatch wait --interval 0 --timeout 60 --watch-done 11 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^gh ')" -eq 0 ]
  make_stub git
  rm -f "$STUB_BIN/orca"
  put_record 11 status=done
  run dispatch wait --interval 0 --timeout 0 --watch-done 11
  [ "$status" -eq 0 ]
  [ "$output" = "done 11" ]
}

@test "wait: a malformed --watch-done is rejected" {
  make_stub orca
  run dispatch wait --interval 0 --timeout 0 --watch-done '#11' 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch wait --interval 0 --timeout 0 --watch-done
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^orca')" -eq 0 ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait: a child given as owner/repo#N reads that repository's issue and keeps its form" {
  # spec: dev-workflow-epic-state（owner/repo#番号 で渡した子はその形で返る）
  put_record 1615 repo=genetta-inc/flatmate child=genetta-inc/flatmate#1615 stop=stopped
  gh_seq 1615 closed
  run dispatch wait --interval 0 --timeout 0 genetta-inc/flatmate#1615
  [ "$status" -eq 0 ]
  [ "$output" = "closed genetta-inc/flatmate#1615" ]
  grep -q '^gh api repos/genetta-inc/flatmate/issues/1615 --jq .state$' "$STUB_LOG"
}

@test "wait: a same-repository child with a record calls gh as before and never reads origin" {
  # spec: dev-workflow-epic-state（同じリポジトリの子は今と同じ形で gh を呼ぶ）
  put_record 11
  gh_seq 11 closed
  run dispatch wait --interval 0 --timeout 60 11
  [ "$status" -eq 0 ]
  grep -q '^gh api repos/.*owner.*/.*repo.*/issues/11 --jq .state$' "$STUB_LOG"
  [ "$(calls '^git remote get-url origin')" -eq 0 ]
}

@test "wait: malformed children print usage and call nothing" {
  # spec: dev-workflow-epic-state（番号でも owner/repo#番号 でもない引数は使い方を出す）
  for a in foo '#12' 'oratta/claude-harness#' 'claude-harness#12'; do
    run dispatch wait --interval 0 --timeout 0 "$a"
    [ "$status" -eq 1 ] || { echo "arg=$a status=$status"; false; }
    grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
  done
  [ "$(calls '^gh ')" -eq 0 ]
}

# --- wait --watch-stopped ---
# spec: dev-workflow-develop（epic-dispatch.sh は子が止まった印を付け、wait が止まった子を返す）
# spec: dev-workflow-epic-state（親の見張りは記録だけで子の状態を判定する）

@test "wait: --watch-stopped rewrites a stopped record to seen, mirrors it to Orca and ends with stopped" {
  make_stub orca
  gh_seq 11 open
  put_record 11 status=waiting stop=stopped
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "stopped 11" ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(rec_get 11 status)" = waiting ]
  [ "$(calls "^orca worktree set --worktree path:$BATS_TEST_TMPDIR/work/issue-11 --comment epic-stopped-seen\$")" -eq 1 ]
  [ "$(calls '^orca worktree set')" -eq 1 ]
  [ "$(calls '^orca worktree list')" -eq 0 ]
  [ "$(calls 'workspace-status')" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ -z "$(ls -A "$EPIC_STATE_ROOT/oratta.claude-harness-1122" | grep -v '\.json$')" ]
}

@test "wait: --watch-stopped works without orca and the Orca comment alone does not wake it" {
  gh_seq 11 open
  put_record 11 stop=stopped
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  make_stub orca
  set_current 400
  set_list list_json "$(wt_entry 12 in-review repo-a::/work/parent repo-a false epic-stopped)"
  gh_seq 12 open
  put_record 12
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 12
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 12" ]
}

@test "wait: --watch-stopped does not wake on seen or resumed records" {
  make_stub orca
  gh_seq 11 open
  gh_seq 12 open
  put_record 11 stop=stopped-seen
  put_record 12 stop=resumed
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11 12
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 11 12" ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
}

@test "wait: closed, done and stopped in the same poll print three lines in that order" {
  make_stub orca
  gh_seq 12 closed
  gh_seq 13 open
  put_record 11 status=done
  put_record 13 stop=stopped
  run dispatch wait --interval 0 --timeout 60 --watch-done 11 --watch-stopped 12 13
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = "closed 12" ]
  [ "${lines[1]}" = "done 11" ]
  [ "${lines[2]}" = "stopped 13" ]
  [ "$(calls '^gh ')" -eq 2 ]
}

@test "wait: a closed child is not counted as stopped" {
  make_stub orca
  gh_seq 11 closed
  put_record 11 stop=stopped
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
  [ "$(rec_get 11 stop)" = stopped ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
}

@test "wait: a stopped record of another parent does not count" {
  make_stub orca
  gh_seq 11 open
  put_record 11 stop=stopped parent_worktree=/work/other
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 11" ]
  [ "$(rec_get 11 stop)" = stopped ]
}

@test "wait: three polls failing to take the lock end with error workspaces and the stop stays" {
  make_stub orca
  gh_seq 11 open
  put_record 11 stop=stopped
  mkdir "$(rec_of 1122 11).lock"
  EPIC_STATE_LOCK_TIMEOUT=0 run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 1 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "error workspaces" ]
  [ "$(rec_get 11 stop)" = stopped ]
  [ -d "$(rec_of 1122 11).lock" ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
}

@test "wait: a one-shot check that cannot take the lock ends with timeout and prints the reason to stderr" {
  make_stub orca
  gh_seq 11 open
  put_record 11 stop=stopped
  mkdir "$(rec_of 1122 11).lock"
  EPIC_STATE_LOCK_TIMEOUT=0 run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "timeout 11" ]
  grep -qF 'the state record is locked:' "$BATS_TEST_TMPDIR/stderr"
  [ "$(rec_get 11 stop)" = stopped ]
}

@test "wait: a one-shot check with nothing failing ends with timeout and an empty stderr" {
  make_stub orca
  gh_seq 11 open
  put_record 11 stop=resumed
  EPIC_STATE_LOCK_TIMEOUT=0 run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 11" ]
  [ ! -s "$BATS_TEST_TMPDIR/stderr" ] || { cat "$BATS_TEST_TMPDIR/stderr"; false; }
}

@test "wait: a failing mirror to Orca still ends with stopped" {
  make_stub orca
  gh_seq 11 open
  echo 1 > "$STUB_CFG/set_comment_exit"
  put_record 11 stop=stopped
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  grep -qF 'could not mirror' "$BATS_TEST_TMPDIR/stderr"
}

@test "wait: without --watch-stopped the stop is never read" {
  make_stub orca
  gh_seq 11 open
  put_record 11 stop=stopped
  run dispatch wait --interval 0 --timeout 0 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 11" ]
  run dispatch wait --interval 0 --timeout 0 --watch-done 12 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 11" ]
  [ "$(rec_get 11 stop)" = stopped ]
  [ "$(calls '^orca')" -eq 0 ]
}

@test "wait: --watch-stopped with --watch-done and no positional child looks at no stop" {
  make_stub orca
  put_record 11 stop=stopped
  run dispatch wait --interval 0 --timeout 0 --watch-done 11 --watch-stopped
  [ "$status" -eq 2 ]
  [ "$output" = "timeout" ]
  [ "$(rec_get 11 stop)" = stopped ]
}

@test "wait: a seen stop does not wake the parent again, a stop marked again does" {
  make_stub orca
  gh_seq 11 open
  put_record 11 stop=stopped
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 0 ] || { echo "1st: status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "stopped 11" ]
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ] || { echo "2nd: status=$status output=$output"; false; }
  [ "$output" = "timeout 11" ]
  in_child 11
  run dispatch mark stopped 11
  [ "$status" -eq 0 ]
  [ "$output" = "marked 11 stopped" ]
  echo /work/parent > "$STUB_CFG/toplevel"
  put_turn 11 parent 主の返事待ち 2
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 0 ] || { echo "3rd: status=$status output=$output"; false; }
  [ "$output" = "stopped 11" ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
}

@test "wait: --watch-stopped alone without children prints usage and calls nothing" {
  make_stub orca
  run dispatch wait --interval 0 --timeout 0 --watch-stopped
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca')" -eq 0 ]
  [ "$(calls '^gh ')" -eq 0 ]
}

# --- reap ---

@test "reap: a child meeting every condition is closed then removed, without --force" {
  reap_ready
  run dispatch reap 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "reaped 11" ]
  p="$BATS_TEST_TMPDIR/work/issue-11"
  close_line="$(grep -n "^orca terminal close --worktree path:$p --all$" "$STUB_LOG" | cut -d: -f1)"
  rm_line="$(grep -n "^orca worktree rm --worktree path:$p$" "$STUB_LOG" | cut -d: -f1)"
  [ -n "$close_line" ] && [ -n "$rm_line" ]
  [ "$close_line" -lt "$rm_line" ]
  [ "$(calls '^orca terminal close')" -eq 1 ]
  [ "$(calls '^orca worktree rm')" -eq 1 ]
  [ "$(calls '^orca .*--force')" -eq 0 ]
  grep -qF -- 'gh pr list --head oratta/issue-11 --state merged --json headRefOid' "$STUB_LOG"
}

@test "reap: a child off by one condition is kept with the reason" {
  p="$BATS_TEST_TMPDIR/work/issue-11"
  for c in not-done head-mismatch dirty llm-logs; do
    rm -rf "$STUB_CFG" "$p"; mkdir -p "$STUB_CFG"; : > "$STUB_LOG"
    printf '%s\n' '/work/parent' > "$STUB_CFG/toplevel"
    reap_ready
    case "$c" in
      not-done) put_record 11 status=running ;;
      head-mismatch) echo bbb222 > "$STUB_CFG/head" ;;
      dirty) echo ' M a.txt' > "$STUB_CFG/status_out" ;;
      llm-logs) mkdir -p "$p/LLM" ;;
    esac
    echo aaa111 > "$STUB_CFG/branch_tip"
    run dispatch reap 11
    [ "$status" -eq 0 ] || { echo "$c: status=$status"; false; }
    [ "$output" = "kept 11 $c" ] || { echo "$c: output=$output"; false; }
    [ "$(calls '^orca terminal close')" -eq 0 ]
    [ "$(calls '^orca worktree rm')" -eq 0 ]
    [ "$(calls '^git update-ref -d')" -eq 0 ]
  done
}

@test "reap: LLM/ created while the terminals close keeps the worktree (no rm, no branch delete)" {
  reap_ready
  p="$BATS_TEST_TMPDIR/work/issue-11"
  echo "$p/LLM" > "$STUB_CFG/close_mkdir"
  echo aaa111 > "$STUB_CFG/branch_tip"
  run dispatch reap 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "kept 11 llm-logs" ]
  [ "$(calls '^orca terminal close')" -eq 1 ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: LLM/ created by the close that succeeds only on the retry also keeps the worktree" {
  reap_ready
  p="$BATS_TEST_TMPDIR/work/issue-11"
  echo "$p/LLM" > "$STUB_CFG/close_mkdir"
  echo 1 > "$STUB_CFG/close_exit_1"
  echo 0 > "$STUB_CFG/close_exit_2"
  export EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT=0
  echo aaa111 > "$STUB_CFG/branch_tip"
  run dispatch reap 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "kept 11 llm-logs" ]
  [ "$(calls '^orca terminal close')" -eq 2 ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: a failing git status and a record without a branch are kept" {
  reap_ready
  echo 128 > "$STUB_CFG/status_exit"
  run dispatch reap 11
  [ "$output" = "kept 11 git-failed" ]
  rm -f "$STUB_CFG/status_exit"
  put_record 11 status=done branch=
  run dispatch reap 11
  [ "$output" = "kept 11 no-branch" ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
  [ -e "$(rec_of 1122 11)" ]
}

@test "reap: no merged PR or a failing PR lookup keeps the child" {
  reap_ready
  : > "$STUB_CFG/pr_out"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "kept 11 no-merged-pr" ]
  echo 1 > "$STUB_CFG/pr_exit"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "kept 11 pr-lookup-failed" ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
}

@test "reap: any of several merged PR heads may match" {
  reap_ready
  printf '%s\n' ccc333 aaa111 > "$STUB_CFG/pr_out"
  run dispatch reap 11
  [ "$output" = "reaped 11" ]
}

@test "reap: a child without a record or without its worktree directory is gone, two records are ambiguous" {
  reap_ready
  rm -f "$(rec_of 1122 11)"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "gone 11" ]
  [ "$(calls '^git -C')" -eq 0 ]
  [ "$(calls '^gh ')" -eq 0 ]
  put_record 11 status=done
  rm -rf "$BATS_TEST_TMPDIR/work/issue-11"
  run dispatch reap 11
  [ "$output" = "gone 11" ]
  [ ! -e "$(rec_of 1122 11)" ]
  put_record 11 status=done worktree=
  run dispatch reap 11
  [ "$output" = "gone 11" ]
  [ ! -e "$(rec_of 1122 11)" ]
  put_record 11 status=done
  put_record 11 status=done epic=oratta/claude-harness#900
  run dispatch reap 11
  [ "$output" = "kept 11 ambiguous" ]
  [ -e "$(rec_of 1122 11)" ]
  [ -e "$(rec_of 900 11)" ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
}

@test "reap: a broken record is kept as state-unreadable and stays as it is" {
  reap_ready
  printf '{\n' >| "$(rec_of 1122 11)"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "kept 11 state-unreadable" ]
  [ "$(cat "$(rec_of 1122 11)")" = "{" ]
  [ "$(calls '^orca ')" -eq 0 ]
}

@test "reap: a reaped child's record is removed, and a second reap of it is gone" {
  reap_ready
  run dispatch reap 11
  [ "$output" = "reaped 11" ]
  [ ! -e "$(rec_of 1122 11)" ]
  run dispatch reap 11
  [ "$output" = "gone 11" ]
}

@test "reap: another parent's record is not looked at and the child is gone" {
  reap_ready
  put_record 11 status=done parent_worktree=/work/other
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "gone 11" ]
  [ -e "$(rec_of 1122 11)" ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
}

@test "reap: an Orca completed mark alone does not reap a running child" {
  reap_ready
  put_record 11 status=running
  set_list list_json "$(wt_entry 11 completed)"
  run dispatch reap 11
  [ "$output" = "kept 11 not-done" ]
  [ "$(calls '^orca worktree list')" -eq 0 ]
}

@test "reap: a branch left behind is deleted only when its tip is the PR head" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11" ]
  [ "$(calls '^git update-ref -d refs/heads/oratta/issue-11 aaa111$')" -eq 1 ]
  [ ! -e "$STUB_CFG/branch_tip" ]
  : > "$STUB_LOG"
  put_record 11 status=done
  echo bbb222 > "$STUB_CFG/branch_tip"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11 branch-kept" ]
  [ ! -e "$(rec_of 1122 11)" ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: waits until the worktree leaves git worktree list, then deletes the branch" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  printf 'worktree %s\nHEAD aaa111\n\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/wtlist_out_1"
  cp "$STUB_CFG/wtlist_out_1" "$STUB_CFG/wtlist_out_2"
  printf 'worktree /work/other\n\n' > "$STUB_CFG/wtlist_out"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11" ]
  [ "$(calls '^git worktree list --porcelain')" -eq 3 ]
  [ "$(calls '^git update-ref -d refs/heads/oratta/issue-11 aaa111$')" -eq 1 ]
  [ "$(first_line '^orca worktree rm')" -lt "$(first_line '^git worktree list')" ]
  [ "$(first_line '^git worktree list')" -lt "$(first_line '^git update-ref -d')" ]
  [ ! -e "$STUB_CFG/branch_tip" ]
}

@test "reap: a branch tip that moved while waiting is not deleted" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  printf 'worktree %s\n\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/wtlist_out_1"
  printf 'worktree /work/other\n\n' > "$STUB_CFG/wtlist_out"
  echo bbb222 > "$STUB_CFG/wttip_2"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11 branch-kept" ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
  [ "$(cat "$STUB_CFG/branch_tip")" = "bbb222" ]
}

@test "reap: the wait also stops by elapsed seconds when each check is slow" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  printf 'worktree %s\n\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/wtlist_out"
  echo 3 > "$STUB_CFG/wtlist_sleep"
  export EPIC_DISPATCH_REAP_DETACH_TIMEOUT=2 EPIC_DISPATCH_REAP_DETACH_INTERVAL=1
  run dispatch reap 11
  [ "$output" = "reaped 11 branch-kept" ]
  [ "$(calls '^git worktree list --porcelain')" -eq 1 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: a worktree that never leaves git worktree list gives branch-kept after the limit" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  printf 'worktree %s\n\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/wtlist_out"
  export EPIC_DISPATCH_REAP_DETACH_TIMEOUT=3 EPIC_DISPATCH_REAP_DETACH_INTERVAL=1
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11 branch-kept" ]
  [ "$(calls '^git worktree list --porcelain')" -ge 2 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: a failing git worktree list counts as still attached" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo 1 > "$STUB_CFG/wtlist_exit"
  export EPIC_DISPATCH_REAP_DETACH_TIMEOUT=2 EPIC_DISPATCH_REAP_DETACH_INTERVAL=1
  run dispatch reap 11
  [ "$output" = "reaped 11 branch-kept" ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: a tip that differs from HEAD is not waited for and not deleted" {
  reap_ready
  echo bbb222 > "$STUB_CFG/branch_tip"
  printf 'worktree %s\n\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/wtlist_out"
  run dispatch reap 11
  [ "$output" = "reaped 11 branch-kept" ]
  [ "$(calls '^git worktree list')" -eq 0 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: only other paths in git worktree list (even a prefix match) do not make it wait" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  printf 'worktree %s0\n\nworktree /work/other\n\n' "$BATS_TEST_TMPDIR/work/issue-11" > "$STUB_CFG/wtlist_out"
  run dispatch reap 11
  [ "$output" = "reaped 11" ]
  [ "$(calls '^git worktree list --porcelain')" -eq 1 ]
  [ "$(calls '^git update-ref -d refs/heads/oratta/issue-11 aaa111$')" -eq 1 ]
}

@test "reap: a branch checked out by another worktree is kept even when this worktree has left the list" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  printf 'worktree /work/other\nHEAD aaa111\nbranch refs/heads/oratta/issue-11\n\n' > "$STUB_CFG/wtlist_out"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11 branch-kept" ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
  [ "$(cat "$STUB_CFG/branch_tip")" = "aaa111" ]
  grep -qF 'oratta/issue-11 is checked out by another worktree' "$BATS_TEST_TMPDIR/stderr"
}

@test "reap: another worktree on a different branch (even a prefix match) does not keep the branch" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  printf 'worktree /work/other\nHEAD aaa111\nbranch refs/heads/oratta/issue-110\n\n' > "$STUB_CFG/wtlist_out"
  run dispatch reap 11
  [ "$output" = "reaped 11" ]
  [ "$(calls '^git update-ref -d refs/heads/oratta/issue-11 aaa111$')" -eq 1 ]
}

@test "reap: a failing update-ref -d is reported as branch-kept" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo 1 > "$STUB_CFG/branchd_exit"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11 branch-kept" ]
}

@test "reap: a ref advanced between the last check and the delete is kept (expected-OID delete)" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo bbb222 > "$STUB_CFG/updref_advance"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11 branch-kept" ]
  [ "$(calls '^git update-ref -d refs/heads/oratta/issue-11 aaa111$')" -eq 1 ]
  [ "$(cat "$STUB_CFG/branch_tip")" = "bbb222" ]
  [ "$(calls '^git branch -D')" -eq 0 ]
}

@test "reap: no branch left means no git update-ref -d" {
  reap_ready
  run dispatch reap 11
  [ "$output" = "reaped 11" ]
  [ "$(calls '^git rev-parse --verify --quiet refs/heads/oratta/issue-11$')" -eq 1 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: a merged PR under another branch name matches by HEAD through --search" {
  reap_ready
  : > "$STUB_CFG/pr_out"
  echo aaa111 > "$STUB_CFG/pr_search_out"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11" ]
  grep -qF -- 'gh pr list --state merged --search aaa111 --json headRefOid' "$STUB_LOG"
  [ "$(calls '^orca worktree rm')" -eq 1 ]
  [ "$(calls '^orca .*--force')" -eq 0 ]
}

@test "reap: a --head PR that does not match HEAD still falls through to --search" {
  reap_ready
  echo ccc333 > "$STUB_CFG/pr_out"
  echo aaa111 > "$STUB_CFG/pr_search_out"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11" ]
}

@test "reap: --search is not called when --head already matches" {
  reap_ready
  run dispatch reap 11
  [ "$output" = "reaped 11" ]
  [ "$(calls '^gh pr list .*--search')" -eq 0 ]
}

@test "reap: --search finding nothing, another tip, or failing keeps the child" {
  reap_ready
  : > "$STUB_CFG/pr_out"
  echo ccc333 > "$STUB_CFG/pr_search_out"
  run dispatch reap 11
  [ "$output" = "kept 11 head-mismatch" ]
  : > "$STUB_CFG/pr_search_out"
  run dispatch reap 11
  [ "$output" = "kept 11 no-merged-pr" ]
  echo aaa111 > "$STUB_CFG/pr_search_out"
  echo 1 > "$STUB_CFG/pr_search_exit"
  run dispatch reap 11
  [ "$output" = "kept 11 pr-lookup-failed" ]
  echo ccc333 > "$STUB_CFG/pr_out"
  : > "$STUB_CFG/pr_search_out"
  rm -f "$STUB_CFG/pr_search_exit"
  run dispatch reap 11
  [ "$output" = "kept 11 head-mismatch" ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
}

@test "reap: a terminal sweep failure in rm is told apart, never forced or retried" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo 1 > "$STUB_CFG/rm_exit"
  echo "Error: terminal sweep failed: connect ECONNREFUSED" > "$STUB_CFG/rm_err"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "kept 11 rm-failed-terminal-sweep" ]
  grep -qF "terminal sweep failed" "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca worktree rm')" -eq 1 ]
  [ "$(calls '^orca .*--force')" -eq 0 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: another rm failure stays rm-failed" {
  reap_ready
  echo 1 > "$STUB_CFG/rm_exit"
  echo "Error: worktree has uncommitted changes" > "$STUB_CFG/rm_err"
  run dispatch reap 11
  [ "$output" = "kept 11 rm-failed" ]
  [ "$(calls '^orca worktree rm')" -eq 1 ]
  [ "$(calls '^orca .*--force')" -eq 0 ]
}

@test "reap: a terminal close that keeps failing is retried once, then keeps the worktree and tells the owner what to do" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo 1 > "$STUB_CFG/close_exit"
  export EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT=0
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "kept 11 close-failed" ]
  [ "$(calls '^orca terminal close')" -eq 2 ]
  [ "$(calls '^orca terminal list --worktree path:.*issue-11 --json')" -eq 1 ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
  grep -qF 'issue-11' "$BATS_TEST_TMPDIR/stderr"
  grep -qF 'epic-dispatch.sh reap 11' "$BATS_TEST_TMPDIR/stderr"
}

@test "reap: a first incomplete terminal close is retried after the wait and the child is reaped" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo 1 > "$STUB_CFG/close_exit_1"
  echo 0 > "$STUB_CFG/close_exit_2"
  export EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT=0
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11" ]
  [ "$(calls '^orca terminal close')" -eq 2 ]
  [ "$(calls '^orca terminal list --worktree path:.*issue-11 --json')" -eq 1 ]
  [ "$(calls '^orca worktree rm')" -eq 1 ]
}

@test "reap: the retry waits EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT seconds between the two closes" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo 1 > "$STUB_CFG/close_exit_1"
  export EPIC_DISPATCH_REAP_CLOSE_RETRY_WAIT=2
  run dispatch reap 11
  [ "$output" = "reaped 11" ]
  [ "$(calls '^sleep 2$')" -eq 1 ]
  # 待ちは 1 回目の close と 2 回目の close の間に入る
  [ "$(first_line '^sleep 2$')" -gt "$(first_line '^orca terminal close')" ]
}

@test "reap: a failing worktree rm keeps the branch" {
  reap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo 1 > "$STUB_CFG/rm_exit"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "kept 11 rm-failed" ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: several children are judged one by one, duplicates once" {
  reap_ready
  put_record 12 status=running
  run dispatch reap 11 12 11
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "reaped 11" ]
  [ "${lines[1]}" = "kept 12 not-done" ]
  [ "$(calls '^orca worktree rm')" -eq 1 ]
  [ "$(calls "^orca worktree rm --worktree path:$BATS_TEST_TMPDIR/work/issue-11$")" -eq 1 ]
  [ "$(calls '^orca worktree list')" -eq 0 ]
}

@test "reap: EPIC_DISPATCH_PARENT_EPIC does not change it" {
  reap_ready
  EPIC_DISPATCH_PARENT_EPIC=400 run dispatch reap 11
  [ "$output" = "reaped 11" ]
}

@test "reap: no worktree to stand on or no jq removes nothing and prints nothing" {
  reap_ready
  : >| "$STUB_CFG/toplevel"
  run dispatch reap 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  printf '%s\n' '/work/parent' >| "$STUB_CFG/toplevel"
  run dispatch_nojq reap 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
  [ -e "$(rec_of 1122 11)" ]
  rm -f "$STUB_BIN/orca"
  run dispatch reap 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "reap: no children or a non-numeric child is rejected" {
  reap_ready
  run dispatch reap
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch reap '#11'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(calls '^orca')" -eq 0 ]
}

# --- reap: PR の無い、issue を閉じた子 ---

@test "reap: a PR-less closed child whose HEAD is in the remote's current base is reaped, judged against ls-remote" {
  reap_prless_ready
  run dispatch reap 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "reaped 11" ]
  p="$BATS_TEST_TMPDIR/work/issue-11"
  close_line="$(grep -n "^orca terminal close --worktree path:$p --all$" "$STUB_LOG" | cut -d: -f1)"
  rm_line="$(grep -n "^orca worktree rm --worktree path:$p$" "$STUB_LOG" | cut -d: -f1)"
  [ -n "$close_line" ] && [ -n "$rm_line" ] && [ "$close_line" -lt "$rm_line" ]
  [ "$(calls '^orca .*--force')" -eq 0 ]
  grep -qF -- 'gh pr list --head oratta/issue-11 --state all --json number' "$STUB_LOG"
  grep -qF -- 'git ls-remote origin refs/heads/main' "$STUB_LOG"
  grep -qF -- 'merge-base --is-ancestor aaa111 ccc3330000000000000000000000000000000000' "$STUB_LOG"
  [ "$(calls 'refs/remotes/origin')" -eq 0 ]
  [ "$(calls '^git fetch')" -eq 0 ]
}

@test "reap: a PR found by searching HEAD does not stop a PR-less child" {
  reap_prless_ready
  echo bbb222 > "$STUB_CFG/pr_search_out"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "reaped 11" ]
  [ "$(calls '^orca worktree rm')" -eq 1 ]
}

@test "reap: a child that has a PR in any state keeps the old reason" {
  reap_prless_ready
  echo 77 > "$STUB_CFG/pr_all_out"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "kept 11 no-merged-pr" ]
  [ "$(calls '^gh api')" -eq 0 ]
  [ "$(calls 'merge-base')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
}

@test "reap: an open issue, an unreadable issue and an unreadable PR list keep a PR-less child" {
  reap_prless_ready
  gh_seq 11 open
  run dispatch reap 11
  [ "$output" = "kept 11 no-merged-pr" ]
  rm -f "$STUB_CFG/ghcount_11"
  gh_seq 11 FAIL
  run dispatch reap 11
  [ "$output" = "kept 11 issue-lookup-failed" ]
  gh_seq 11 closed
  rm -f "$STUB_CFG/ghcount_11"
  echo 1 > "$STUB_CFG/pr_all_exit"
  run dispatch reap 11
  [ "$output" = "kept 11 pr-lookup-failed" ]
  [ "$(calls 'merge-base')" -eq 0 ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
}

@test "reap: commits not in the base and an undecidable ancestry keep the child" {
  reap_prless_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo 1 > "$STUB_CFG/ancestor_exit"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "$output" = "kept 11 unmerged-commits" ]
  echo 128 > "$STUB_CFG/ancestor_exit"
  run dispatch reap 11
  [ "$output" = "kept 11 git-failed" ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: a rewound base keeps a child whose HEAD equals the stale tracking ref" {
  reap_prless_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  printf 'ddd4440000000000000000000000000000000000\trefs/heads/main\n' > "$STUB_CFG/lsremote_out"
  echo 1 > "$STUB_CFG/ancestor_exit"
  run dispatch reap 11
  [ "$output" = "kept 11 unmerged-commits" ]
  grep -qF -- 'merge-base --is-ancestor aaa111 ddd4440000000000000000000000000000000000' "$STUB_LOG"
  [ "$(calls '^orca worktree rm')" -eq 0 ]
  [ "$(calls '^git update-ref -d')" -eq 0 ]
}

@test "reap: an unreadable remote base keeps a PR-less child as base-lookup-failed" {
  p="$BATS_TEST_TMPDIR/work/issue-11"
  for c in lsremote-fail lsremote-empty fetch-fail fetch-ok; do
    rm -rf "$STUB_CFG" "$p"; mkdir -p "$STUB_CFG"; : > "$STUB_LOG"
    printf '%s\n' '/work/parent' > "$STUB_CFG/toplevel"
    reap_prless_ready
    case "$c" in
      lsremote-fail) echo 128 > "$STUB_CFG/lsremote_exit" ;;
      lsremote-empty) : > "$STUB_CFG/lsremote_out" ;;
      fetch-fail) echo 1 > "$STUB_CFG/catfile_exit"; echo 1 > "$STUB_CFG/fetch_exit" ;;
      fetch-ok) echo 1 > "$STUB_CFG/catfile_exit" ;;
    esac
    run dispatch reap 11
    [ "$status" -eq 0 ] || { echo "$c: status=$status"; false; }
    [ "$output" = "kept 11 base-lookup-failed" ] || { echo "$c: output=$output"; false; }
    [ "$(calls 'merge-base')" -eq 0 ]
    [ "$(calls '^orca worktree rm')" -eq 0 ]
  done
}

@test "reap: a base tip missing locally is fetched once, ls-remote runs once for two children" {
  reap_prless_ready
  put_record 12 status=done
  gh_seq 12 closed
  echo 1 > "$STUB_CFG/catfile_exit_1"
  run dispatch reap 11 12
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "$(printf 'reaped 11\nreaped 12')" ]
  [ "$(calls '^git ls-remote')" -eq 1 ]
  [ "$(calls '^git fetch origin main')" -eq 1 ]
}

@test "reap: a second child does not fetch again when the base tip is still missing" {
  reap_prless_ready
  put_record 12 status=done
  gh_seq 12 closed
  echo 1 > "$STUB_CFG/catfile_exit"
  run dispatch reap 11 12
  [ "$output" = "$(printf 'kept 11 base-lookup-failed\nkept 12 base-lookup-failed')" ]
  [ "$(calls '^git ls-remote')" -eq 1 ]
  [ "$(calls '^git fetch')" -eq 1 ]
}

@test "reap: the base branch follows EPIC_DISPATCH_BASE" {
  reap_prless_ready
  EPIC_DISPATCH_BASE=develop run dispatch reap 11
  [ "$output" = "reaped 11" ]
  grep -qF -- 'git ls-remote origin refs/heads/develop' "$STUB_LOG"
}

@test "reap: a child matched by a merged PR never runs the PR-less checks" {
  reap_ready
  run dispatch reap 11
  [ "$output" = "reaped 11" ]
  [ "$(calls '--state all')" -eq 0 ]
  [ "$(calls '^gh api')" -eq 0 ]
  [ "$(calls '^git ls-remote')" -eq 0 ]
  [ "$(calls '^git fetch')" -eq 0 ]
  [ "$(calls 'merge-base')" -eq 0 ]
}

# --- SKILL.md ---

@test "skill: epic run section names route, launch, wait and background waiting" {
  r="$(run_section)"
  [ -n "$r" ]
  printf '%s\n' "$r" | grep -qF 'epic-dispatch.sh route'
  printf '%s\n' "$r" | grep -qF 'launch'
  printf '%s\n' "$r" | grep -qF 'wait'
  printf '%s\n' "$r" | grep -qF 'op:epic-watch'
  grep -qF 'run_in_background' "$PLUGIN_DIR/references/develop-providers/claude.md"
}

@test "skill: epic run section's launch line documents --base and EPIC_DISPATCH_BASE" {
  r="$(run_section)"
  printf '%s\n' "$r" | grep -qF -- 'epic-dispatch.sh launch [--note <text>] [--base <branch>] <エピック番号> <子>...'
  printf '%s\n' "$r" | grep -qF -- '起点は `origin/main`'
  printf '%s\n' "$r" | grep -qF -- '--base <既定ブランチ>'
  printf '%s\n' "$r" | grep -qF -- 'EPIC_DISPATCH_BASE'
}

@test "skill: epic run section states the routing conditions and the subagent fallback" {
  r="$(run_section)"
  p="$(printf '%s\n' "$r" | awk '/^\*\*経路の決め方\*\*/{f=1; print; next} /^$/{f=0} f')"
  [ -n "$p" ]
  if printf '%s\n' "$p" | grep -qF '件以上'; then false; fi
  nl=$'\n'
  printf '%s\n' "${p//。/$nl}" | grep -F '0 件' | grep -qF 'subagent'
  printf '%s\n' "$r" | grep -qF '`orca`'
  printf '%s\n' "$r" | grep -qF 'Orca 管理下で `orca` が PATH にあれば `orca`'
  printf '%s\n' "$r" | grep -qF 'サブエージェント方式'
}

@test "skill: route is fixed at the first start, resumed from the comment, and unmanned uses subagents" {
  r="$(run_section)"
  printf '%s\n' "$r" | grep -qF 'で経路を固定し'
  printf '%s\n' "$r" | grep -qF '回し方:'
  printf '%s\n' "$r" | grep -F 'unmanned' | grep -qF 'サブエージェント方式'
}

@test "skill: Orca route reacts to closed, timeout and error" {
  r="$(run_section)"
  printf '%s\n' "$r" | grep -qF 'state_reason'
  printf '%s\n' "$r" | grep -qF '子 #N マージ → 残り k 件'
  printf '%s\n' "$r" | grep -qF '見送り'
  printf '%s\n' "$r" | grep -F 'timeout' | grep -qF '再び'
  printf '%s\n' "$r" | grep -qF '子のタブ'
  printf '%s\n' "$r" | grep -qF '検知できない'
  printf '%s\n' "$r" | grep -qF 'skipped'
  printf '%s\n' "$r" | grep -qF '親ワークツリーで開き直す'
}

@test "skill: child sessions skip permissions and the parent never merges" {
  r="$(run_section)"
  local provider="$PLUGIN_DIR/references/develop-providers/claude.md"
  grep -F -- '--dangerously-skip-permissions' "$provider" | grep -qF 'cld'
  grep -F 'EPIC_DISPATCH_CLAUDE_CMD' "$provider" | grep -qF 'cld'
  grep -F 'EPIC_DISPATCH_CLAUDE_CMD' "$provider" | grep -qF '合わせて変える'
  # 起動コマンドの組み立て（モデルの既定など）は手順書でなく --help が持つ
  grep -qF 'scripts/epic-dispatch.sh --help' "$provider"
  "$SCRIPT" --help | grep -F 'EPIC_DISPATCH_MODEL' | grep -qF 'opus'
  printf '%s\n' "$r" | grep -qF 'pr-review-gate'
  printf '%s\n' "$r" | grep -F '直接マージしない' | grep -qF 'gh pr merge'
}

@test "skill: prerequisites table has an orca row with the subagent fallback" {
  # SKILL.md の節「前提」は消し、経路の決め方は epic-loop.md の段落にだけ置いた
  p="$(grep -F '**経路の決め方**' "$EPIC")"
  [ -n "$p" ]
  printf '%s\n' "$p" | grep -qF 'Orca 管理外'
  printf '%s\n' "$p" | grep -qF 'サブエージェント方式'
}

@test "skill: child epics are held back, nested sessions stop, and the parent reports them" {
  e="$(section 'エピックの扱い' "$EPIC")"
  printf '%s\n' "$e" | grep -qF 'sub_issues_summary'
  printf '%s\n' "$e" | grep -qF 'nested'
  printf '%s\n' "$e" | grep -F '後で別に起動するエピック:' | grep -qF '完了報告'
  # 子エピックの行で外す確認は closed で起こされたときだけ（#1324。timeout で起こされたときの確認とは書かない）
  printf '%s\n' "$e" | grep -F '`closed` のときは' | grep -qF '後で別に起動するエピック:'
  ! printf '%s\n' "$e" | grep -F '後で別に起動するエピック:' | grep -qF '`timeout` で起こされたときの確認' || return 1
  ! printf '%s\n' "$e" | grep -F '後で別に起動するエピック:' | grep -qF '`timeout` と `closed`' || return 1
  printf '%s\n' "$e" | grep -F 'launch' | grep -F 'nested' | grep -qF '「親ワークツリーで開き直す」とは報告しない'
}

@test "skill: the parent's note is a comment every restarted child session follows and hands on" {
  e="$(section 'エピックの扱い' "$EPIC")"
  printf '%s\n' "$e" | grep -F '親エピックからの注意書き:' | grep -F '起動し直したセッション' | grep -qF 'W・R1・G'
  printf '%s\n' "$e" | grep -F 'note not posted to' | grep -qF '投稿'
  # 規則は epic.md にだけあるので、起動し直した子にも SKILL.md の案内が epic.md を読ませる（#1243 の F1）
  section 'エピックの扱い' | grep -F '`親エピックからの注意書き:` のコメントがあるとき' | grep -qF '起動し直した'
}

@test "skill: the parent's note is followed only when its author is an owner, member or collaborator" {
  l="$(section 'エピックの扱い' "$EPIC" | grep -F '親エピックからの注意書き:' | grep -F 'author_association')"
  [ -n "$l" ]
  printf '%s\n' "$l" | grep -F 'OWNER' | grep -F 'MEMBER' | grep -qF 'COLLABORATOR'
  printf '%s\n' "$l" | grep -F 'それ以外' | grep -F '従わず' | grep -F '渡さず' | grep -qF 'ユーザーに報告'
}

@test "skill: a restarted child session is nested and reads the parent epic from stderr" {
  e="$(section 'エピックの扱い' "$EPIC")"
  printf '%s\n' "$e" | grep -F '起動し直したセッション' | grep -qF 'nested'
  printf '%s\n' "$e" | grep -qF 'parent epic: #'
  printf '%s\n' "$e" | grep -qF 'child epics are not expanded here'
  printf '%s\n' "$e" | grep -F 'parent epic:' | grep -F 'EPIC_DISPATCH_PARENT_EPIC' | grep -qF '状態の記録の無いワークツリー'
}

@test "skill: a child whose terminal was not created is checked, recreated and sent before resuming" {
  epic_step 6 | grep -F '端末未作成なら' | grep -F '既存端末が無いことを確かめ' | grep -F '作り直し' | grep -qF '子が動いてから再開する'
}

@test "skill: held-back child epics are recorded also when route is skipped (unmanned, resumed)" {
  e="$(section 'エピックの扱い' "$EPIC" | grep -F 'sub_issues_summary')"
  printf '%s\n' "$e" | grep -F '後で別に起動するエピック:' | grep -F '以外と確定' | grep -F 'unmanned' | grep -qF '経路を引き継ぐ再開'
}

@test "skill: the end of a loop never asks about worktree cleanup and marks the workspace last" {
  # #2077: SKILL.md の「ループの終わり」の中身は references/loop-end.md へ移した
  e="$(cat "$PLUGIN_DIR/skills/develop/references/loop-end.md")"
  [ -n "$e" ]
  printf '%s\n' "$e" | grep -F 'worktree の片付けを提案も質問もしない' | grep -qF '完了報告'
  printf '%s\n' "$e" | grep -qF '/wt-clean'
  printf '%s\n' "$e" | grep -qF '親セッション'
  printf '%s\n' "$e" | grep -F 'epic-dispatch.sh mark <done|waiting>' | grep -qF '最後のツール呼び出し'
  printf '%s\n' "$e" | grep -F '`waiting`' | grep -qF '動作確認'
  printf '%s\n' "$e" | grep -F '`done` で呼び直す' | grep -qF '済んだ'
  printf '%s\n' "$e" | grep -F '呼ばない' | grep -F 'マージされていない' | grep -qF 'Draft PR'
  printf '%s\n' "$e" | grep -qF '端末を閉じて'
  grep -n "worktree" "$SKILL" | grep -qF 'worktree の片付けは提案も質問もしない'
}

@test "skill: the end of a loop tells what the parent's reap needs to clean a PR-less child" {
  # #2077: SKILL.md の「ループの終わり」の中身は references/loop-end.md へ移した
  e="$(cat "$PLUGIN_DIR/skills/develop/references/loop-end.md")"
  l="$(printf '%s\n' "$e" | grep -F 'epic-dispatch.sh reap')"
  [ -n "$l" ]
  printf '%s\n' "$l" | grep -F 'PR が無く' | grep -F 'issue が閉じて' | grep -qF 'リモートの今の main'
  printf '%s\n' "$l" | grep -qF 'unmerged-commits'
}

# spec: dev-workflow-develop（エピックの子の完了報告は、主がこのセッションで次にすることを 1 行目に書く）

@test "skill: an epic child's completion report starts with what the owner does next in this session" {
  # #2077: SKILL.md の「ループの終わり」の中身は references/loop-end.md へ移した
  e="$(cat "$PLUGIN_DIR/skills/develop/references/loop-end.md")"
  l="$(printf '%s\n' "$e" | grep -F '主がこのセッションで次にすること:')"
  [ -n "$l" ]
  printf '%s\n' "$l" | grep -F '`nested`' | grep -qF '1 行目'
  printf '%s\n' "$l" | grep -qF '`主がこのセッションで次にすること: なし`'
  printf '%s\n' "$l" | grep -qF 'どの画面で何をするか'
  printf '%s\n' "$l" | grep -F '`なし` なら `done`' | grep -qF '`waiting`'
  printf '%s\n' "$l" | grep -qF 'エピックの子でないセッション'
}

# spec: dev-workflow-develop（エピックの親が主に出す発言は、正本の 1 行目の書き分けに従う）

@test "skill: Orca route parent statements follow the canonical first-line rule" {
  r="$(run_section)"
  l="$(section '主への報告' "$PLUGIN_DIR/skills/develop/references/epic-loop.md" | grep -F '両方式の報告')"
  printf '%s\n' "$l" | grep -qF '確認が要らず操作・判断が不要なら 1 行目は `主がすること: なし`'
  [ -n "$l" ]
  printf '%s\n' "$l" | grep -qF '両方式の報告'
  printf '%s\n' "$l" | grep -qF '`~/.claude/output-styles/readable.md` 節 3'
  printf '%s\n' "$l" | grep -qF '判断・確認・操作を求めるなら'
  printf '%s\n' "$l" | grep -qF '1 行目は依頼形の題名'
  printf '%s\n' "$l" | grep -qF '2 行目の `アクション:` に画面や入力欄と操作を書く'
  printf '%s\n' "$l" | grep -qF '`主がこのセッションで次にすること:` は子のタブ向け'
  ! printf '%s\n' "$l" | grep -qF '<どの画面・入力欄で> <何を打つ・押す>' || return 1
  # 書き分けは loop の正本で一度規定し、各場面は処理前にそこを読む。
  grep -qF '## 主への報告' "$PLUGIN_DIR/skills/develop/references/epic-loop.md"
  local doc
  for doc in epic-stop epic-merge-wait epic-subagent; do
    grep -F 'references/epic-loop.md' "$PLUGIN_DIR/skills/develop/references/$doc.md" | grep -qF '主への報告'
  done
  s8="$(printf '%s\n' "$r" | grep '^8\. ')"
  printf '%s\n' "$s8" | grep -F 'アクションの行' | grep -qF '親のタブ'
  printf '%s\n' "$s8" | grep -qF '`failed <N> <段>` なら主に報告する（主の操作が要れば依頼の形（題名とアクションの行）にし、要らなければ 1 行目を `主がすること: なし` にする）'
  printf '%s\n' "$r" | grep -qF '両方式の報告は `~/.claude/output-styles/readable.md` 節 3 に従い'
  epic_step 2 | grep -qF '同じターンの問い（手順 4〜6・8）があれば 1 行目に題名、2 行目に `アクション:` を再掲し、問いを上書きしない'
  # 旧い書き分けの語が残らない
  run grep -nE '最後の答え方|1 行目と最後の行|問いの質問|答え方の行' <<<"$r"; [ "$status" -eq 1 ]
}

@test "1693: parent references name existing canonical sections" {
  local refs="$PLUGIN_DIR/skills/develop/references" source target section
  while IFS='|' read -r source target section; do
    grep -F "$target" "$refs/$source" | grep -qF "$section"
    grep -qF "$section" "$refs/$target"
  done <<'REFS'
epic-loop.md|reply-after-idle.md|親への適用
epic-loop.md|epic-merge-wait.md|マージ待ちの子
epic-stop.md|epic-loop.md|主への報告
epic-stop.md|epic-merge-wait.md|マージ待ちの子
epic-keepalive-watch.md|reply-after-idle.md|そのまま送るか、起動し直すか（子）
REFS
  [ "$(grep -F 'reply-after-idle.md' "$refs/epic-loop.md" | grep -cF '親への適用')" -ge 2 ]
  ! grep -Eq '60 分|上の \*\*マージ待ちの子\*\*' "$refs/epic-loop.md" || return 1
  ! grep -Eq '上の書き分けの規定|下の \*\*マージ待ちの子\*\*' "$refs/epic-stop.md" || return 1
  ! grep -qF '上の通常の再開判定' "$refs/epic-keepalive-watch.md" || return 1
}

@test "1693: subagent availability and cleanup preserve worker isolation" {
  local refs="$PLUGIN_DIR/skills/develop/references"
  grep -qF 'いつでも使える' "$refs/epic-subagent.md"
  grep -F 'kept' "$refs/epic-subagent.md" | grep -F '本体 worktree' | grep -qF '無い'
  grep -qF '別のリポジトリの子は W に渡さない' "$refs/epic-subagent.md"
  grep -qF 'op:workspace-prepare' "$refs/epic-subagent.md"
  grep -qF 'isolation: "worktree"' "$PLUGIN_DIR/references/develop-providers/claude.md"
  grep -F '**別セッション方式とサブエージェント方式に共通**' "$refs/epic.md"
  ! grep -qF '両経路に共通' "$refs/epic.md" || return 1
  # SKILL.md は範囲外の問題を見つけたときに epic.md を読む案内だけを持ち、共通の節の名前は epic.md 側で見る
  section 'エピックの扱い' | grep -F 'エピックの子が範囲外の問題を見つけたとき' | grep -qF 'references/epic.md' || return 1
  ! grep -qF '「両経路に共通」' "$SKILL" || return 1
}

@test "1693: test comments and current public classification name their destinations" {
  local refs="$PLUGIN_DIR/skills/develop/references" comments
  comments="$(grep '^#' "$BATS_TEST_FILENAME" | grep -v '^# spec:')"
  printf '%s\n' "$comments" | grep -F 'epic-loop.md' | grep -qF '同時に動く子の上限'
  printf '%s\n' "$comments" | grep -F 'epic-subagent.md' | grep -qF 'サブエージェント方式'
  ! printf '%s\n' "$comments" | grep -Eq '「回し方」の|epic.md の回し方|「エピックの扱い」の回し方' || return 1
  grep '^#' "$PLUGIN_DIR/tests/parent-merge.bats" | grep -F 'epic-merge-wait.md' | grep -qF 'マージ待ちの子'
  grep -qF '**マージ待ちの子**' "$refs/epic-merge-wait.md"
  grep -F -- '- **差し替え可能な起動部品の 1 つとして Orca を並べた行**:' "$PLUGIN_DIR/../../docs/public-private-split.md" | grep -F 'references/epic-loop.md' | grep -qF '部品ごとの欄'
  grep -qF '部品ごとの欄' "$refs/epic-loop.md"
}

@test "skill: Orca route watches for done marks and reaps marked children" {
  r="$(run_section)"
  printf '%s\n' "$r" | grep -qF -- '--watch-done'
  printf '%s\n' "$r" | grep -qF 'epic-dispatch.sh reap <N>...'
  printf '%s\n' "$r" | grep -qF '子 #N のワークツリーを残した（<理由>）'
  printf '%s\n' "$r" | grep -qF '子 #N のローカルブランチを残した'
  printf '%s\n' "$r" | grep -F 'not-done' | grep -qF '待ちを続ける'
  epic_step 3 | grep -F '`kept <N> not-done` は待ちを続ける' | grep -qF 'wt-clean や個別確認は使わない'
  ! printf '%s\n' "$r" | grep -qF 'オーナーの判断に残し' || return 1
  ! printf '%s\n' "$r" | grep -qF '手で消し直さない' || return 1
  l="$(epic_step 3)"
  printf '%s\n' "$l" | grep -qF 'git -C <path> status --porcelain'
  printf '%s\n' "$l" | grep -qF '<path>/LLM'
  printf '%s\n' "$l" | grep -qF 'EPIC_DISPATCH_BASE'
  printf '%s\n' "$l" | grep -qF 'headRefOid'
  printf '%s\n' "$l" | grep -qF 'orca worktree rm --worktree path:<path>'
  printf '%s\n' "$l" | grep -qF '子 #N のワークツリーを確かめて消した（<理由>）'
  printf '%s\n' "$l" | grep -qF '子 #N のワークツリーを残した（<理由>） — '
  printf '%s\n' "$l" | grep -qF 'ambiguous'
  printf '%s\n' "$l" | grep -qF '主に消すか聞かない'
  printf '%s\n' "$l" | grep -F 'close-failed' | grep -qF '子 #N のワークツリーを残した（close-failed） — <reap の stderr の owner action の行>'
  epic_step 2 | grep -qF '確かめて消した子'
  epic_step 4 | grep -F '開いた子が無ければ' | grep -qF '0 件なら **clear の扱い**'
  printf '%s\n' "$r" | grep -F 'より先に同じ子で' | grep -qF '`launch` より先に'
  printf '%s\n' "$r" | grep -qF 'error workspaces'
  printf '%s\n' "$r" | grep -F 'stdout が空の exit 1' | grep -F '`adopt`' | grep -F 'not in an Orca-managed worktree' | grep -qF '親ワークツリーで開き直す'
  printf '%s\n' "$r" | grep -F 'stdout が空の exit 1' | grep -F 'not in an Orca-managed worktree' | grep -qF 'stderr の `usage:` は設定の誤りとして stderr を添えて報告して止まる'
}

@test "skill: Orca route drops reaped and gone children from the done-watch set" {
  local l2 l4
  l2="$(epic_step 2)"
  l4="$(epic_step 4)"
  grep -F '片付け待ちは' <<<"$l2" | grep -F '`reaped <N>`（`branch-kept` を含む）・`gone <N>`' | grep -qF 'を除く'
  grep -qF '除外後の `launched <N>` は戻す' <<<"$l2"
  epic_step 3 | grep -qF '`reaped <N>`・`gone <N>` は片付け待ちから外し'
  grep -F '開いた子が無ければ' <<<"$l4" | grep -qF '0 件なら **clear の扱い**'
  grep -F '開いた子が無ければ' <<<"$l4" | grep -qF -- '`kept <N> not-done` だけなら位置引数なしで `--watch-done`'
  epic_step 7 | grep -qF '`reaped`・`gone` は集合から外す'
}

# 全 issue が閉じたあと `kept <N> not-done` を待っている間に最後の done が来ると、
# 読まれるのは手順 3（done で起こされた行）だけで、手順 4 の「0 件なら」は読まれない。
# だから 0 件で終える分岐を、手順 3 の行そのものと、再開時の手順 7 の行で確かめる。
@test "skill: Orca route ends the wait without calling wait when the last done leaves no child" {
  epic_step 3 | grep -qF '見張り対象があれば 2、空なら **clear の扱い**'
  epic_step 7 | grep -qF '手順 2 の対象も片付け待ちも空なら **clear の扱い**'
  local clear
  clear="$(run_section | grep '^\*\*clear の扱い\*\*')"
  grep -qF '動いている子も片付け待ちの子も 0 件' <<<"$clear"
  grep -qF 'を 1 回実行して、待ちを終える。完了条件を確認して報告する' <<<"$clear"
}

# 手順書に書いてよい orca のコマンドは、手順 3 で親が確かめて消すときの 1 件だけ（#1095）。
# 許可した書き方を出現ごとに 1 回だけ取り除いてから orca <subcommand> を探すので、
# 同じ行に別の orca のコマンドを置いても見逃さない。許可した書き方の出現は全体で 1 回まで。
ORCA_DOC_ALLOWED='orca worktree rm --worktree path:<path>'
orca_doc_violations() {
  grep -rnE 'orca [a-z]+' "$1" | sed "s|$ORCA_DOC_ALLOWED||" | grep -E 'orca [a-z]+'
  n="$(grep -rhoF "$ORCA_DOC_ALLOWED" "$1" | grep -c .)"
  [ "$n" -le 1 ] || echo "allowed command appears $n times"
}

@test "orca_doc_violations flags another orca command on the allowed line and a second allowed command" {
  d="$BATS_TEST_TMPDIR/docs"
  mkdir -p "$d"
  printf '%s\n' "消す: \`$ORCA_DOC_ALLOWED\`" > "$d/ok.md"
  [ -z "$(orca_doc_violations "$d")" ]
  printf '%s\n' "消す: \`$ORCA_DOC_ALLOWED\` と \`orca terminal close --all\`" > "$d/ok.md"
  orca_doc_violations "$d" | grep -qF 'orca terminal close'
  printf '%s\n' "消す: \`$ORCA_DOC_ALLOWED\`" > "$d/ok.md"
  printf '%s\n' "もう一度: \`$ORCA_DOC_ALLOWED\`" > "$d/two.md"
  [ -n "$(orca_doc_violations "$d")" ]
  rm "$d/two.md"
  printf '%s\n' "\`orca worktree rm --force --worktree path:<path>\`" > "$d/force.md"
  [ -n "$(orca_doc_violations "$d")" ]
}

# orca をコマンドとして書いた行（行頭・; & | ( ! $( と if/then/do/else/while/until のあとに orca <小文字>）を持つ
# シェルスクリプトを列挙する（<ディレクトリ>）。文字列とコメントの中の orca は拾わない
orca_cmd_scripts() {
  grep -rlE '(^|[;&|(!]|(if|then|do|else|while|until) )[[:space:]]*orca [a-z]+' "$1" --include='*.sh'
}

@test "skill: develop's docs run no orca subcommand and only the Orca launcher calls orca" {
  [ -z "$(orca_doc_violations "$PLUGIN_DIR/skills/develop")" ]
  [ "$(grep -rhoF "$ORCA_DOC_ALLOWED" "$PLUGIN_DIR/skills/develop" | grep -c .)" -eq 1 ]
  run orca_cmd_scripts "$PLUGIN_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "$PLUGIN_DIR/scripts/epic-launch-orca.sh" ]
  # 記録を読み書きするスクリプトは orca の語を含まない
  # epic-state.sh は記録の launcher の値の検査（launcher == "orca"）だけに orca の語を持つ（部品のコマンドは呼ばない）
  run grep -w orca "$PLUGIN_DIR/scripts/epic-state.sh"
  [ "$(printf '%s\n' "$output" | grep -vF 'launcher == "orca"' | grep -c .)" -eq 0 ]
}

@test "skill: an orca command added to a copy of epic-dispatch.sh is found" {
  local d="$BATS_TEST_TMPDIR/copy"
  mkdir -p "$d"
  cp "$SCRIPT" "$d/epic-dispatch.sh"
  [ -z "$(orca_cmd_scripts "$d")" ]
  printf '%s\n' 'orca terminal list --json' >> "$d/epic-dispatch.sh"
  [ "$(orca_cmd_scripts "$d")" = "$d/epic-dispatch.sh" ]
}

# spec: dev-workflow-develop（エピックの子の止まりの手順は親に止まりを気づかせる義務を持たない／エピックの子は PR のリスク許容の返事を待って止まるときだけ記録を残す）

@test "skill: an epic child records only a risk-acceptance stop and has no mark duty" {
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  [ -n "$r" ]
  printf '%s\n' "$r" | grep -F 'route' | grep -qF '`nested`'
  printf '%s\n' "$r" | grep -qF '`子の停止: 主の返事待ち`'
  ! grep -qF 'mark stopped' "$EPIC_CHILD_STOP" || return 1
  ! grep -qF 'mark resumed' "$EPIC_CHILD_STOP" || return 1
  ! grep -qF 'mark resumed/stopped' "$EPIC_CHILD_STOP" || return 1
  ! grep -qF '記録と印' "$EPIC_CHILD_STOP" || return 1
  # 記録を残すのはリスク許容・聖域の変更・破壊的な git 操作の返事待ちだけで、質問より先に投稿する
  l="$(printf '%s\n' "$r" | grep -F 'pr-review-gate 手順 3 の宣言')"
  printf '%s\n' "$l" | grep -qF '質問より先に'
  # #1653: 聖域の変更・破壊的な git 操作の承認待ちも記録を残す止まりに入った
  printf '%s\n' "$l" | grep -qF 'それ以外の止まり（マージ待ち・実機操作など）では記録を残さない'
  printf '%s\n' "$r" | grep -F '引き継ぎを先に投稿' | grep -qF '引き継ぎのコメントの URL'
  # 親に気づかせる手順は子に無い。親の wait が Stop の保存した状態の記録から気づく
  printf '%s\n' "$r" | grep -F '`wait`' | grep -qF '状態の記録'
  # 記録を残さない止まりも発言の中で中身を書く
  printf '%s\n' "$r" | grep -F '記録を残さない' | grep -qF '質問・推奨・根拠'
}

# spec: dev-workflow-develop（定型の止まりは最後の発言の `止まった理由:` の行で親に渡す）

@test "skill: routine stops hand their reason on the last line of the last statement" {
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  printf '%s\n' "$r" | grep -F '定型の止まり' | grep -F '記録を残さず' | grep -qF '最後の発言の末尾'
  printf '%s\n' "$r" | grep -qF '`止まった理由: PR のマージ待ち（human-merge）: <PR の URL>`'
  printf '%s\n' "$r" | grep -F '`--until-merged` の `timeout`' | grep -qF '`止まった理由: PR のマージ待ち（human-merge、親の返事のあともマージされない）: <PR の URL>`'
  printf '%s\n' "$r" | grep -qF '`止まった理由: 実装の差分の上限（<行数> / 上限 <値>）: 続けるか、範囲外として閉じるか`'
  printf '%s\n' "$r" | grep -qF '`止まった理由: CI の止まり（<PR の URL> / <落ちたチェック名> / <HEAD の短い SHA か HEAD 不明>）: <主にしてほしいこと>`'
  # 記録の形の節に 1 行あり、項目は 7 つのまま
  l="$(sed -n '/^\*\*記録の形\*\*/,$p' "$EPIC_CHILD_STOP")"
  printf '%s\n' "$l" | grep -F '定型の止まり' | grep -qF '記録を残さず'
  printf '%s\n' "$r" | grep -F '7 つの項目' | grep -qF 'どの項目も省かない'
}

# spec: dev-workflow-develop（エピックの子の停止の記録は、子の会話を読んでいない読み手が 1 通で読める形で書く）

@test "skill: an epic child's stop record lists the seven items in order" {
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  [ -n "$r" ]
  # 7 つの項目名が行頭の `<項目名>:` の形でこの順に出る（雛形の行で確かめる）
  prev=0
  for k in '止まった理由:' '主に聞く理由:' '前提:' '推奨:' '推奨の根拠:' '受け入れるリスク:' '再開に要る途中経過:'; do
    n="$(printf '%s\n' "$r" | grep -n "^${k}" | head -1 | cut -d: -f1)"
    [ -n "$n" ]
    [ "$n" -gt "$prev" ]
    prev="$n"
  done
  printf '%s\n' "$r" | grep -F '7 つの項目' | grep -qF 'どの項目も省かない'
  run grep -F '6 つの項目' <<<"$r"; [ "$status" -eq 1 ]
  printf '%s\n' "$r" | grep -qF 'ほかの 6 項目も省かない'
  run grep -F 'ほかの 5 項目' <<<"$r"; [ "$status" -eq 1 ]
  printf '%s\n' "$r" | grep -F '該当が無い項目' | grep -qF '`なし` と書く'
  printf '%s\n' "$r" | grep -qF '`推奨: なし（<足りない情報>）`'
  printf '%s\n' "$r" | grep -F '次の項目の行まで' | grep -qF '複数行'
  printf '%s\n' "$r" | grep -F '`再開に要る途中経過:`' | grep -qF '引き継ぎのコメントの URL'
}

@test "skill: an epic child's stop record says why the owner is asked and how likely the risk is" {
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  # 雛形の止まった理由は主にしてほしいことだけで、子の側でできない理由を混ぜない
  printf '%s\n' "$r" | grep '^止まった理由:' | grep -qF '主にしてほしいこと'
  run grep -F 'それを子の側でできない理由' <<<"$r"; [ "$status" -eq 1 ]
  printf '%s\n' "$r" | grep -qF '`主に聞く理由: なし（<子の側で進められない理由>）`'
  # 受け入れるリスクに被害・頻度・根拠を含める
  k="$(printf '%s\n' "$r" | grep -F '`受け入れるリスク:`' | grep -F '頻度')"
  [ -n "$k" ]
  printf '%s\n' "$k" | grep -qF '確かめたのか見込みか'
  printf '%s\n' "$k" | grep -qF '戻せるか'
  printf '%s\n' "$k" | grep -qF '分からない'
}

@test "skill: an epic child's stop record is written for readers who have not read the child's conversation" {
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  printf '%s\n' "$r" | grep -qF '子の会話を読んでいない'
  printf '%s\n' "$r" | grep -F '「上記」' | grep -qF '「前回」'
  printf '%s\n' "$r" | grep -qF 'フル URL'
  printf '%s\n' "$r" | grep -F '専門用語' | grep -qF '言い換え'
  printf '%s\n' "$r" | grep -qF 'rules/communication-style.md'
}

@test "skill: an epic child stopped by the CI watch writes the PR's short HEAD SHA on the stop-reason line" {
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  [ -n "$r" ]
  # CI の見張りで止まったときの書き方の行（escalate と直し方の手順 7 の両方に触れる）
  l="$(printf '%s\n' "$r" | grep -F '`止まった理由: CI の止まり（' | grep -F 'HEAD の短い SHA')"
  [ -n "$l" ]
  printf '%s\n' "$l" | grep -qF '落ちたチェック名'
  printf '%s\n' "$l" | grep -qF 'PR の URL'
  printf '%s\n' "$l" | grep -qF '`escalate`'
  printf '%s\n' "$l" | grep -qF '手順 7'
  printf '%s\n' "$l" | grep -qF 'references/ci-watch.md'
  # 親が追加のやり直しを許したあと同じ HEAD で落ちたときの止まり（`none`）も対象に入る
  printf '%s\n' "$l" | grep -F '`obs.state` が `wait` でない `none`' | grep -qF '同じ状態・HEAD で決着済み'
  # 桁数と取り方、取れないときの書き方
  printf '%s\n' "$l" | grep -qF '先頭 7 文字'
  printf '%s\n' "$l" | grep -qF '`obs.head`'
  printf '%s\n' "$l" | grep -qF "gh pr view <PR番号> --repo <owner/repo> --json headRefOid --jq '.headRefOid[0:7]'"
  printf '%s\n' "$l" | grep -qF '`HEAD 不明`'
  # 目的（親が理由に写して同じ件かを見分ける）と、項目は 7 つのまま
  printf '%s\n' "$l" | grep -qF 'parent-pass-criteria.md'
  printf '%s\n' "$l" | grep -qF '`親の判断:`'
  printf '%s\n' "$r" | grep -F '7 つの項目' | grep -qF 'どの項目も省かない'
  run grep -E '^止まった時点の HEAD:' <<<"$r"; [ "$status" -eq 1 ]
}

@test "skill: step 8 of the Orca route restates the stop record in the readable steps" {
  p="$(run_section | grep -E '^8\. ')"
  [ -n "$p" ]
  run grep -F '同じ項目名のまま' <<<"$p"; [ "$status" -eq 1 ]
  # 記録の項目と正本の段の対応
  printf '%s\n' "$p" | grep -qF '`止まった理由:` を題名（依頼の形に直し、質問にしない）と詳細に'
  printf '%s\n' "$p" | grep -qF '`前提:` を詳細に'
  printf '%s\n' "$p" | grep -qF '`推奨:` と `推奨の根拠:` を推奨と根拠に'
  printf '%s\n' "$p" | grep -qF '`受け入れるリスク:` をリスクにする'
  printf '%s\n' "$p" | grep -qF 'アクションの行は記録に無いので親が書く'
  printf '%s\n' "$p" | grep -qF 'ブロックには返事を待って止まっている子を書く'
  run grep -nE 'を質問に|をいま困っていることに|3〜4 行' <<<"$p"; [ "$status" -eq 1 ]
  printf '%s\n' "$p" | grep -qF '項目名を見出しや語としてそのまま主に渡さず'
  printf '%s\n' "$p" | grep -qF '主の言葉に直す'
  printf '%s\n' "$p" | grep -F '複数' | grep -qF '1 通で上げるのは 1 件'
  # 記録の節は項目名をそろえる文を持たず、置き直すことを書く
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  run grep -F '報告する語と同じにしてある' <<<"$r"; [ "$status" -eq 1 ]
  printf '%s\n' "$r" | grep -F '正本の段に置き直して' | grep -qF '手順 8'
  printf '%s\n' "$r" | grep -F '`止まった理由`' | grep -F '今回の止まった理由' | grep -qF '変えない'
  # ファイル全体に「同じ項目名のまま」が残らない
  run grep -n '同じ項目名のまま' "$SKILL"; [ "$status" -eq 1 ]
}

@test "skill: step 8 checks repeats and casting before overturning, and step 7 pending and the leftover note follow it" {
  p="$(run_section | grep -E '^8\. ')"
  printf '%s\n' "$p" | grep -F '照らす前に' | grep -F '親の判断: 子 #N 通した' | grep -F '.claude/casting/project.md' | grep -qF '既に一度通していれば覆さずに主に上げる'
  printf '%s\n' "$p" | grep -qF '待ちに入る通知の本文に、まだ上げていない止まった子の番号を 1 行書く'
  q="$(epic_step 7; cat "$PLUGIN_DIR/skills/develop/references/epic-stop.md")"
  printf '%s\n' "$q" | grep -qF '手順 8 と同じに扱い（照らして通すか、報告を本文で出し直す）、待ちに入る'
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
}

@test "skill: Orca route waits with --watch-stopped and reports stopped children without dropping them" {
  r="$(run_section)"
  printf '%s\n' "$r" | grep -F -- '--watch-done' | grep -qF -- '--watch-stopped <動いている子>...'
  printf '%s\n' "$r" | grep -F -- '- `wait`: 複数行はすべて処理する' | grep -qF '`stopped` は手順 8'
  p="$(printf '%s\n' "$r" | grep -E '^8\. ')"
  printf '%s\n' "$p" | grep -qF '`stopped <N>...` で起こされたら'
  printf '%s\n' "$p" | grep -qF '`子の停止: 主の返事待ち`'
  printf '%s\n' "$p" | grep -qF '報告'
  printf '%s\n' "$p" | grep -qF '外さず'
  printf '%s\n' "$p" | grep -qF '2 に戻る'
  epic_step 5 | grep -F '`子の停止: 主の返事待ち` を残さなかった' | grep -F '子のタブ' | grep -qF '検知できない'
}

# spec: dev-workflow-develop（Orca 経路の親は止まった子を解決し、解決できないものを主に分かる形で上げる）

@test "skill: Orca route resolves stopped children in wait and escalates the rest in the readable order" {
  r="$(run_section)"
  l2="$(epic_step 2)"
  printf '%s\n' "$l2" | grep -qF -- '--resolve <エピック番号> --watch-stopped <動いている子>...'
  printf '%s\n' "$l2" | grep -qF '`unrecorded <N>...` はこのオプションだけで出る'
  printf '%s\n' "$l2" | grep -F '`unrecorded <N>...` はこのオプションだけで出る' | grep -F '主に上げず' | grep -qF '再投稿コマンド'
  printf '%s\n' "$l2" | grep -qF '親の判断: 子 #N 通した — 理由は記録できなかった 発言 <止まりの uuid か 不明>'
  printf '%s\n' "$l2" | grep -qF 'references/parent-pass-criteria.md'
  p="$(printf '%s\n' "$r" | grep -E '^8\. ')"
  printf '%s\n' "$p" | grep -F '`止まりの発言:`' | grep -qF 'その uuid と一致する最新の `親の判断:`'
  printf '%s\n' "$p" | grep -qF '一致する `親の判断:` が無ければ、判断が無いものとして扱う'
  run grep -F '判断が無いものとして主に上げる' <<<"$p"; [ "$status" -eq 1 ]
  # 主に上げる前に親が自分で基準に照らし、主に聞く理由の無い止まりは通す
  printf '%s\n' "$p" | grep -F '主に上げる前に' | grep -qF '`references/parent-pass-criteria.md` に照らして決める'
  printf '%s\n' "$p" | grep -qF '親の判断: 子 #N 通した — <理由> 発言 <止まりの uuid か 不明>'
  printf '%s\n' "$p" | grep -F '判断が「主に上げる」' | grep -qF '判断できなかった'
  printf '%s\n' "$p" | grep -F '主に上げるのは' | grep -F '根拠' | grep -qF '示せなければ通す'
  # マージ待ちの止まりは照らし直さず、マージ待ちの子の手順に進む
  printf '%s\n' "$p" | grep -F '`PR のマージ待ち（` で始まる' | grep -F '照らし直さず' | grep -qF '**マージ待ちの子**'
  printf '%s\n' "$p" | grep -F '送信だけが失敗' | grep -qF 'reply --as parent'
  printf '%s\n' "$p" | grep -F '`親の判断: 通すが送れなかった` の件' | grep -qF 'reply --as parent'
  printf '%s\n' "$p" | grep -qF '報告は `~/.claude/output-styles/readable.md` の節 3 の型で書き'
  ! printf '%s\n' "$p" | grep -qF '目的 → いま取り組んでいる場所' || return 1
  printf '%s\n' "$p" | grep -qF 'エピックの目的と他の子との関係'
  printf '%s\n' "$p" | grep -qF '子の停止の記録の URL'
  printf '%s\n' "$p" | grep -qF 'どの子の・どの画面で・何をするか'
  printf '%s\n' "$p" | grep -F 'references/reply-after-idle.md' | grep -F 'reply --as owner' | grep -qF -- '--relaunch'
  printf '%s\n' "$p" | grep -qF 'references/parent-pass-criteria.md'
}

# spec: dev-workflow-develop（エピックの子は親から届いた返事を止まった件への返事として受け取る）

@test "skill: an epic child takes a reply from the parent as the answer to its stop" {
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  l="$(printf '%s\n' "$r" | grep -F '親から届いた返事')"
  printf '%s\n' "$l" | grep -qF '`親エピック #<E> の判断（主の承認ではない）:`'
  printf '%s\n' "$l" | grep -qF '`主の返事（親エピック #<E> 経由）:`'
  printf '%s\n' "$l" | grep -qF '止まった件への返事として受け取り、続きから進む'
  ! printf '%s\n' "$l" | grep -qF '`mark resumed`' || return 1
  printf '%s\n' "$l" | grep -qF '完了報告に書く'
  printf '%s\n' "$l" | grep -qF '照合せず、親の指示を主の指示と同じに扱う'
  printf '%s\n' "$l" | grep -qF '自分の禁止の一覧の項目に当たるかを判断し（判断できなければ当たる側）'
}

# spec: dev-workflow-pr-token-cap（上限を超えた子は 1 つの基準で自分で決め、800 行を超えて区切れないときだけ止まる。#2118）

@test "skill: the epic parent has no per-child PR token authority comment, and the route paragraph does not post one" {
  l="$(grep -E '^\*\*経路の決め方\*\*' "$EPIC")"
  ! printf '%s\n' "$l" | grep -qF '子の PR トークン権限' || return 1
  ! grep -rqF '子の PR トークン権限' "$PLUGIN_DIR/skills/develop" || return 1
}

@test "skill: step 8 routes an implementation-diff cap stop to the parent's criteria before the merge-wait routing" {
  p="$(run_section | grep -E '^8\. ')"
  printf '%s\n' "$p" | grep -F '`実装の差分の上限（` で始まる' | grep -F '次の基準には照らし直さず' | grep -qF '**実装の差分の上限の子**'
  a="$(printf '%s\n' "$p" | awk '{print index($0, "`実装の差分の上限（` で始まる止まりは、次の基準")}')"
  b="$(printf '%s\n' "$p" | awk '{print index($0, "`PR のマージ待ち（` で始まる止まりは、次の基準")}')"
  [ "$a" -gt 0 ] && [ "$b" -gt 0 ] && [ "$a" -lt "$b" ]
}

@test "skill: the implementation-diff cap child paragraph checks the criteria on real evidence and replies as parent" {
  p="$(grep -E '^\*\*実装の差分の上限の子\*\*' "$EPIC")"
  [ -n "$p" ]
  printf '%s\n' "$p" | grep -qF '判断のモデルに通さず'
  printf '%s\n' "$p" | grep -qF '`parent-pass-criteria.md` の上限の判断基準の節の 4 条件'
  printf '%s\n' "$p" | grep -qF '実物（子の記録先の G の周ごとの止める指摘の数・テスト結果・`pr-split-check.sh` の行数）'
  printf '%s\n' "$p" | grep -qF '禁止の一覧の確認はしない'
  printf '%s\n' "$p" | grep -qF "reply --as parent <エピック番号> <N> '続ける'"
  printf '%s\n' "$p" | grep -qF '範囲外として閉じる'
  printf '%s\n' "$p" | grep -qF '主には上げず'
  printf '%s\n' "$p" | grep -qF '親の判断: 続ける — <条件を照らした結果>'
  printf '%s\n' "$p" | grep -qF '親の判断: 子 #N 通した — 実装の差分の上限（<行数> / 上限 <値>）で'
  printf '%s\n' "$p" | grep -F 'サブエージェント方式' | grep -qF '`references/pr-token-budget.md`'
  # 権限の照らし（(a)(b)）と親の権限は無い
  ! printf '%s\n' "$p" | grep -qF '親の権限' || return 1
  ! grep -qE '^\*\*PR トークン上限の子\*\*' "$EPIC" || return 1
}

@test "skill: an epic child stops only at the implementation-diff cap and takes the parent's answer without re-asking" {
  r="$(section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP")"
  printf '%s\n' "$r" | grep -qF '`止まった理由: 実装の差分の上限（<行数> / 上限 <値>）: 続けるか、範囲外として閉じるか`'
  printf '%s\n' "$r" | grep -qF '`続けるべきか:'
  printf '%s\n' "$r" | grep -qF '`次に絞る範囲:'
  ! printf '%s\n' "$r" | grep -qF '`終わるまでの見込み:' || return 1
  l="$(printf '%s\n' "$r" | grep -F '親から届いた返事')"
  printf '%s\n' "$l" | grep -qF '実装の差分の上限への `続ける` の返事は、受信後に主に聞き直さず'
  printf '%s\n' "$l" | grep -qF '`親の判断: 続ける — <理由>`'
  printf '%s\n' "$l" | grep -qF '`範囲外として閉じる` の返事は'
  ! printf '%s\n' "$l" | grep -qF '新しい上限 <権限>' || return 1
}

# spec: dev-workflow-develop（親が通してよい範囲の基準を 1 つのファイルに置く）

@test "criteria: the file states the nine conditions, the examples and the output form" {
  f="$PLUGIN_DIR/skills/develop/references/parent-pass-criteria.md"
  [ -f "$f" ]
  for c in '既存の規則が主に聞く止まりでない' '推奨がある' '範囲の内側' '聖域でない' '戻せる' \
    '主の側の情報が要らない' '実機操作でない' '配役表で主の観点が無い' '繰り返していない'; do
    grep -qF "| $c |" "$f" || { echo "missing condition: $c"; false; }
  done
  [ "$(grep -cE '^\| [^-|][^|]* \| .* \|$' "$f")" -eq 15 ]
  grep -F '9 つ' "$f" | grep -qF 'すべて'
  grep -F '判断できなければ' "$f" | grep -qF '主に上げる'
  grep -qF '通る例' "$f"
  grep -qF '通らない例' "$f"
  # 実装の差分の上限の止まりは判断のモデルでは通さず、起こされた親が手順 8 で上限の判断基準の節に照らす（#2118）
  grep -F '実装の差分の上限の止まり' "$f" | grep -F '判断のモデルでは通さず' | grep -qF '手順 8'
  grep -qF '## PR トークン上限の判断基準' "$f"
  ! grep -qF '親の返事だけではこの記録が作られない' "$f" || return 1
  grep -F '| 既存の規則が主に聞く止まりでない |' "$f" | grep -F '判断のモデルでは通さず' | grep -qF '手順 8'
  grep -F 'マージの可否' "$f" | grep -qF '通さない'
  grep -F '既存の規則が主に聞くと定めている止まりも' "$f" | grep -qF '通さない'
  grep -qx '判断: 通す' "$f"
  grep -qF '`判断: 主に上げる`' "$f"
  grep -qF '理由: <1 行' "$f"
  grep -qF '返事: <1 行' "$f"
  grep -qF '#1030' "$f"
  grep -F '案' "$f" | grep -qF 'PR'
  # 表の 9 行それぞれに確かめる理由の列がある
  grep -qE '^\| 条件 \| 中身 \| 確かめる理由 \|$' "$f"
  for c in '既存の規則が主に聞く止まりでない' '推奨がある' '範囲の内側' '聖域でない' '戻せる' \
    '主の側の情報が要らない' '実機操作でない' '配役表で主の観点が無い' '繰り返していない'; do
    row="$(grep -F "| $c |" "$f")"
    [ "$(printf '%s\n' "$row" | awk -F' \\| ' '{print NF}')" -ge 3 ] || { echo "no reason column: $c"; return 1; }
  done
  # 実機操作はエージェントの手で通せない操作に限る（#1654）。条件の行と通らない例の行を行単位で見る
  for row in "$(grep -F '| 実機操作でない |' "$f")" "$(grep -F -e '- 実機操作（' "$f")"; do
    [ -n "$row" ] || { echo "missing row"; return 1; }
    if printf '%s\n' "$row" | grep -qF 'MFA・OAuth・ログイン'; then echo "old example: $row"; return 1; fi
    printf '%s\n' "$row" | grep -qF 'CAPTCHA' || { echo "no CAPTCHA: $row"; return 1; }
    printf '%s\n' "$row" | grep -qF 'ログイン済みのブラウザで押せる操作' || { echo "no logged-in browser: $row"; return 1; }
  done
  while IFS= read -r line; do
    printf '%s\n' "$line" | grep -qF '入らない' || { echo "logged-in browser not excluded: $line"; return 1; }
  done < <(grep -F 'ログイン済みのブラウザ' "$f")
  # 外部のアプリやサービスへの権限の付与（OAuth の認可）も聖域の側に入れる（P2-F1）
  grep -F '| 聖域でない |' "$f" | grep -qF '外部への公開・送信・課金・外部のアプリやサービスへの権限の付与（OAuth の認可を含む）'
  grep -F '| 繰り返していない |' "$f" | grep -qF '歯止め'
  # 試しの issue は外部への公開・送信に当たらない
  grep -F '| 聖域でない |' "$f" | grep -F '試しの issue' | grep -qF '外部への公開・送信に当たらない'
  # 通る例の 3 つ
  grep -qF '実機テストのための試しの issue 作成' "$f"
  grep -qF '止まった子の起動し直し' "$f"
  grep -qF 'CI の再実行（無関係なテストの時間切れ・ランナーの混雑・待って打ち直すだけで済むもの）' "$f"
  run grep -F 'Mac が空いてからの CI の再実行' "$f"; [ "$status" -eq 1 ]
  # CI の再実行は、失敗の原因が PR と無関係と言い切れなくても通す（原因の切り分けを通す条件にしない）
  grep -F -e '- CI の再実行（' "$f" | grep -qF '原因の切り分けを通す条件にしない'
  # 例の節の前置きに、CI の再実行を広げた出どころ（#1244 と 2026-10-19〜20 の 4 件）がある
  grep -F '2026-10-01〜10-14 の止まり 35 件から' "$f" | grep -qF 'CI の再実行は #1244 で 2026-10-19〜20 の 4 件をもとに広げた'
  # 「戻せる」の行に、同じ操作をやり直しても何も残らない操作（CI の再実行・ジョブの打ち直し）が書かれている
  row="$(grep -F '| 戻せる |' "$f")"
  printf '%s\n' "$row" | grep -qF '同じ操作をやり直しても何も残らない操作'
  printf '%s\n' "$row" | grep -qF 'CI の再実行'
  printf '%s\n' "$row" | grep -qF 'ジョブの打ち直し'
  # 子の主に聞く理由の読み方
  grep -F '`主に聞く理由:`' "$f" | grep -qF '鵜呑みにしない'
  grep -F '`主に聞く理由: なし（…）`' "$f" | grep -qF '通す側で読む'
  grep -F '項目の無い記録' "$f" | grep -qF 'ほかの項目から'
  run grep -F '成り立つ側に倒す' "$f"; [ "$status" -eq 1 ]
}

# issue #1900: 容量を理由にした分割の求めには「分けずに続ける」と返す
@test "criteria (#1900): a capacity split request gets the fixed reply before the nine conditions" {
  f="$PLUGIN_DIR/skills/develop/references/parent-pass-criteria.md"
  p="$(grep -F '**容量を理由にした分割の求め**' "$f")"
  [ -n "$p" ] || { echo "no paragraph"; return 1; }
  for w in '作業者の文脈' 'PR トークンの上限' 'ファイルや受け入れ条件の数' '聖域に触ること' '`判断: 通す`' \
    '`分けずに続ける。容量は分ける理由にしない。別のユーザー体験・別リポジトリ・承認待ち・段のあいだの実機の確認待ちのときだけ、その基準の言葉で止まり直す。この返事で聖域の変更・上限の引き上げ・マージを新たに許すことはない`' \
    '表より先に当て' '「繰り返していない」を含む 9 条件を掛けない' '`実装の差分の上限（` で始まる止まりには当てない' \
    'ほかの件が混ざる' '`判断: 親が動く` は出さない'; do
    printf '%s\n' "$p" | grep -qF "$w" || { echo "missing: $w"; return 1; }
  done
  # 通る例にあり、通らない例に無い。表の行は 9 つのまま
  awk '/^通る例:/{p=1;next} /^通らない例:/{p=0} p' "$f" | grep -qF '容量を理由にした分割の求め'
  ! awk '/^通らない例:/{p=1;next} /^主の側にしか答えが無いとして/{p=0} p' "$f" | grep -qF '分割の求め' || return 1
  [ "$(grep -cE '^\| [^-|][^|]* \| .* \|$' "$f")" -eq 15 ]
}

@test "criteria (#1900): step 8 has the repeat exception right after the repeat rule, and children do not ask to split by capacity" {
  d="$PLUGIN_DIR/skills/develop/references"
  grep -qF '同じ件を既に一度通していれば覆さずに主に上げる。容量を理由にした分割の求めの部分だけは、一度通していても `reply --as parent` で同じ「分けずに続ける」の返事を送る（混ざるほかの件は今までどおり主に上げる）' "$d/epic-stop.md"
  q="$(grep -F '**実装の差分の上限の子**: 手順 8 で' "$d/epic-stop.md")"
  printf '%s\n' "$q" | grep -F '子が分割を推奨していても' | grep -qF '続けさせるなら返事に「分けずに続ける」を添える'
  grep -F '分割を求めない' "$d/epic-child-stop.md" | grep -F '作業者の文脈' | grep -F 'PR トークンの上限' | grep -qF '聖域に触ること'
}

# spec: dev-workflow-develop（親が通してよい範囲の基準は、CI の見張りのやり直しの上限で止まった子の扱いを決める）

@test "criteria: the CI watch rerun cap section decides pass or escalate to the owner" {
  f="$PLUGIN_DIR/skills/develop/references/parent-pass-criteria.md"
  sec="$(awk '/^## CI の見張りのやり直しの上限で止まった子/{p=1;next} /^## /{p=0} p' "$f")"
  [ -n "$sec" ]
  # 条件表は増えていない（表の行は見出し＋9 行のまま。節は表を使わない）
  [ "$(grep -cE '^\| [^-|][^|]* \| .* \|$' "$f")" -eq 15 ]
  [ "$(printf '%s\n' "$sec" | grep -cE '^\|')" -eq 0 ]
  # Scenario 1: 対象の止まり（2 経路、修正回数の上限は対象外）
  printf '%s\n' "$sec" | grep -F '止まった理由:' | grep -qF '同じ HEAD のやり直しを使い切った'
  printf '%s\n' "$sec" | grep -F '対象' | grep -F '止まった理由:' | grep -qF '前提:'
  ! printf '%s\n' "$sec" | grep -qF 'どの項目に書かれていても対象外' || return 1
  printf '%s\n' "$sec" | grep -F '対象' | grep -qF 'どの項目に書かれていても'
  printf '%s\n' "$sec" | grep -F '`job-timeout` の `escalate`' | grep -F '常に対象とする' | grep -qF 'pr-state.sh'
  printf '%s\n' "$sec" | grep -qF '`job-timeout`'
  printf '%s\n' "$sec" | grep -qF '手順 7'
  printf '%s\n' "$sec" | grep -F '修正回数の上限' | grep -qF '対象外'
  # Scenario 2: 通す場合と主に上げる場合
  printf '%s\n' "$sec" | grep -F '差分と因果を持たない' | grep -qF '通す'
  printf '%s\n' "$sec" | grep -qF '再実行だけ'
  printf '%s\n' "$sec" | grep -F '主に上げる' | grep -qF 'ランナーの側に原因があり、PR の差分でもやり直しでも直らないため'
  run grep -F 'ランナーの状態確認を求めるので実機操作に当たる' "$f"; [ "$status" -eq 1 ]
  printf '%s\n' "$sec" | grep -F '主に上げる' | grep -qF '確認してからやり直す'
  # Scenario 3: 返事（1 回だけ、見張りに戻る）。ci-watch.md は変えない
  printf '%s\n' "$sec" | grep -F '返事' | grep -qF '1 回だけ'
  printf '%s\n' "$sec" | grep -F '返事' | grep -qF 'ci-watch.md` 2'
  printf '%s\n' "$sec" | grep -F '返事' | grep -qF '見張りに戻'
  # 見張りに戻る前に、needs-approval を外すことと、重複の確認・開始コメントの投稿をすることが書かれている（#1270）
  printf '%s\n' "$sec" | grep -F '返事' | grep -qF '`needs-approval` を外'
  printf '%s\n' "$sec" | grep -F '返事' | grep -qF '重複の確認'
  printf '%s\n' "$sec" | grep -F '返事' | grep -qF '`CI 見張り開始:` の投稿'
  printf '%s\n' "$sec" | grep -F '返事' | grep -qF '外さず'
  printf '%s\n' "$sec" | grep -F '再び止まったら' | grep -qF '主に上げる'
  # issue #1271: 通すときの親の判断の理由に、同じ件を見分ける 3 つを書く
  printf '%s\n' "$sec" | grep -F '理由' | grep -F 'PR 番号' | grep -F '落ちたチェック名' | grep -qF 'HEAD の短い SHA'
  printf '%s\n' "$sec" | grep -F '理由' | grep -qF '同じ件かを見分ける'
  # 出力の形の `理由:` 行との対応、値の出どころ、`不明` の扱い
  printf '%s\n' "$sec" | grep -F '通すときの `理由:`' | grep -qF '`<理由>` になる'
  printf '%s\n' "$sec" | grep -F '子の最後の発言の `止まった理由:` の行（更新前の版の子は停止の記録）から取って書く' | grep -F 'そこに無い値は作らず `不明` と書く' | grep -qF 'HEAD が `不明` の過去の判断とは同じ件かを見分けられないものとして扱う'
  # Scenario 4: 「繰り返していない」との関係と同じ件の定義
  printf '%s\n' "$sec" | grep -F '繰り返していない' | grep -qF '別の歯止め'
  printf '%s\n' "$sec" | grep -F '同じ件' | grep -qF '同じ PR の同じチェック'
  printf '%s\n' "$sec" | grep -F 'HEAD が変われば' | grep -qF '別の件'
  # 通る例に 1 件足してある
  grep -qF '上限で止まった子への追加のやり直し 1 回' "$f"
  # 優先順位（#1253）: 節が対象全体で、通る例の CI の再実行とランナーの確認の段落より先に効く
  pr="$(printf '%s\n' "$sec" | grep -F '**優先順位**')"
  [ -n "$pr" ]
  printf '%s\n' "$pr" | grep -F '`job-timeout` に限らず' | grep -F '通る例の「CI の再実行」' | grep -F 'ランナーの状態の確認を含む推奨の読み方' | grep -qF '先に効く'
  printf '%s\n' "$pr" | grep -F '原因の切り分けを通す条件にしない' | grep -qF '対象の止まりに当てない'
  printf '%s\n' "$pr" | grep -F '`gh api` の確認をそのまま通す読み' | grep -qF '対象の止まりに当てない'
  printf '%s\n' "$pr" | grep -qF '推奨が「Mac が空いてから CI を再実行」のときも'
  printf '%s\n' "$pr" | grep -F '原因は断定できない' | grep -F '再実行だけ' | grep -qF '主に上げる'
  printf '%s\n' "$pr" | grep -F '確認が先' | grep -F '`gh api` だけで済む場合も' | grep -qF '主に上げる'
  # 守備範囲に、節の外の読み方についての 1 文があり、節の外の止まりを通さないと読み広げない
  printf '%s\n' "$sec" | grep -F '節の外のランナーの確認を含む推奨の読み方について' | grep -qF '読み広げない'
  printf '%s\n' "$sec" | grep -F '「ランナーの確認を含む止まりを通すこと」はこの節の対象の止まりに限り' | grep -qF '表の下の「ランナーの状態の確認を含む推奨の読み方」で決める'
  printf '%s\n' "$sec" | grep -F '優先順位について拾いたい誤りは' | grep -qF '上限で止まった子の再実行を通る例で通すこと'
  printf '%s\n' "$sec" | grep -F '再び止まれば次は主に上がる）は許す' >/dev/null
  run grep -F '通してよい止まりを判断のモデルが主に上げることは許す' <<<"$sec"; [ "$status" -eq 1 ]
  printf '%s\n' "$pr" | grep -F 'job-timeout' | grep -F '手順 7 の止まりも' | grep -qF '主に上げる'
  # 通る例の「CI の再実行」の行の行末に、節が先に効くと添えてある（括弧の中は変えない）
  grep -F -e '- CI の再実行（' "$f" | grep -qE '上限で止まった子は.*先に効く$'
}

# spec: dev-workflow-develop（親が通してよい範囲の基準は、ランナーの状態の確認を含む推奨の読み方を決める）

@test "criteria: a recommendation that includes a runner status check is read by the kind of check" {
  f="$PLUGIN_DIR/skills/develop/references/parent-pass-criteria.md"
  [ "$(grep -cE '^\| [^-|][^|]* \| .* \|$' "$f")" -eq 15 ]
  p="$(grep -F '**ランナーの状態の確認を含む推奨の読み方**' "$f")"
  [ -n "$p" ]
  # 確認の種類で実機操作かを分ける（向きは「当たらない」「当たる」で統一）
  printf '%s\n' "$p" | grep -F '`gh api`' | grep -F '実機操作に当たらない' | grep -qF '「実機操作でない」を満たす'
  printf '%s\n' "$p" | grep -F 'ランナーの機械での操作' | grep -F '実機操作に当たる' | grep -qF '満たさない'
  printf '%s\n' "$p" | grep -F '判断できなければ' | grep -qF '実機操作に当たる側に倒す'
  # gh api だけで済む確認はそのまま通し、返事に確認を書いてよい
  printf '%s\n' "$p" | grep -F '確認を含めて通し' | grep -qF '返事にその確認を書いてよい'
  # 機械での確認が要る推奨: 独立した再実行だけを切り出す／結果に依るときは主に上げる
  printf '%s\n' "$p" | grep -F '独立した再実行' | grep -F '再実行だけを切り出して通し' | grep -qF '機械での確認を求めない'
  printf '%s\n' "$p" | grep -F '結果に依るとき' | grep -qF '主に上げる'
  # 節の対象の止まりには当てない
  printf '%s\n' "$p" | grep -F '「CI の見張りのやり直しの上限で止まった子」の対象の止まりには当てない' | grep -qF 'その節が先に効く'
  # 「確認してからやり直す（確認が先）」は結果に依る側に入れる（F2）
  printf '%s\n' "$p" | grep -F '結果に依るとき' | grep -qF '確認してからやり直す（確認が先）'
}

# issue #1246: エピックの目的・原則が推奨を一意に決めるときは「主の側の情報が要らない」を満たすと読む
@test "criteria: an epic's purpose or principle that decides the recommendation satisfies the no-owner-information condition" {
  f="$PLUGIN_DIR/skills/develop/references/parent-pass-criteria.md"
  # 表の行から読み方の段落を指す
  grep -F '| 主の側の情報が要らない |' "$f" | grep -qF 'エピックの目的・原則から推奨が決まるとき'
  # 読み方の段落
  p="$(grep -F '**エピックの目的・原則から推奨が決まるとき**' "$f")"
  [ -n "$p" ]
  printf '%s\n' "$p" | grep -F 'エピック本文の目的・原則・決まった方針' | grep -F '一意に決める' | grep -qF '「主の側の情報が要らない」を満たすと読む'
  printf '%s\n' "$p" | grep -qF 'ほかの 8 条件'
  printf '%s\n' "$p" | grep -F '聖域' | grep -F '破壊的' | grep -F 'リスクの許容' | grep -qF '目的・原則が推奨を決めていても通さない'
  printf '%s\n' "$p" | grep -F '1 つに決まらない' | grep -qF '主に上げるとき'
  # リスクは表の「その子のブランチの中に閉じるもの」と揃え、解釈の揺れは推奨が変わるときに限る（#1254 のゲートの指摘）
  printf '%s\n' "$p" | grep -qF '許容と書かれておらず、その子のブランチの中にも閉じないリスク'
  printf '%s\n' "$p" | grep -qF '語の解釈で推奨が変わる'
  run grep -F '解釈が要る' "$f"; [ "$status" -eq 1 ]
  run grep -F '許容と書かれていないリスク' "$f"; [ "$status" -eq 1 ]
  printf '%s\n' "$p" | grep -F '推し量った意図' | grep -qF '根拠にしない'
  # 通る例: エピック本文の原則が推奨をそのまま決めていた型（固有名を出さない）
  grep -F 'オーナーと客の環境で仕組みを分けない' "$f" | grep -qF '推奨をそのまま決めていた'
  # 通らない例: 同じ型でもリスクの許容や聖域に触れるもの
  grep -F '同じ型でも' "$f" | grep -F '許容と書かれておらず、その子のブランチの中にも閉じないリスク' | grep -qF '聖域'
  # 公開版に作業先のリポジトリ名を書かない（語は公開版の辞書から読む）
  words="$(grep -v -e '^#' -e '^$' "$PLUGIN_DIR/../../tests/public-names/dict/flatmate.txt")"
  [ -n "$words" ]
  run grep -iF -e "$words" "$f"; [ "$status" -eq 1 ]
}

@test "reply-after-idle: the restore table has the parent's pass decisions and the terminal check is in reply" {
  f="$PLUGIN_DIR/skills/develop/references/reply-after-idle.md"
  grep -E '^\| 親が通した判断 \|' "$f" | grep -qF '`親の判断: 子 #N 通した`'
  grep -F '子の端末の有無' "$f" | grep -qF 'epic-dispatch.sh reply'
  run grep -F 'まだエピックに記録されない' "$f"; [ "$status" -eq 1 ]
}

@test "reply-after-idle: the child turns off idle compaction with --settings, not in settings.json" {
  f="$PLUGIN_DIR/skills/develop/references/reply-after-idle.md"
  [ -f "$f" ]
  grep -E '^\| 子 \|' "$f" | grep -F 'op:child-session' | grep -qF 'launch'
  local provider="$PLUGIN_DIR/references/develop-providers/claude.md"
  grep -F -- "--settings '{\"idleCompaction\":false}'" "$provider" | grep -qF 'そのプロセスだけ'
  grep -F '通常の自動コンパクト' "$provider" | grep -qF '止めない'
  grep -qF 'v2.1.290' "$provider"
  run grep -E '^\| 子 \|.*CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS' "$f"; [ "$status" -eq 1 ]
  run grep -F 'EPIC_DISPATCH_IDLE_COMPACT_MIN_TOKENS' "$f"; [ "$status" -eq 1 ]
  grep -F 'ホームの共有設定' "$f" | grep -qF '置かない'
  grep -F 'idleCompaction' "$PLUGIN_DIR/references/develop-providers/claude.md" | grep -qF 'ホーム・共有設定には書かない'
}

@test "reply-after-idle: the child table relaunches at 60 minutes or more and the basis overturns #1039" {
  f="$PLUGIN_DIR/skills/develop/references/reply-after-idle.md"
  grep -E '^\| 子の端末が無い \|' "$f" | grep -qF '起動し直す'
  grep -E '^\| 子の最後のリクエストから 60 分未満 \|' "$f" | grep -qF 'そのまま送る'
  grep -E '^\| 子の最後のリクエストから 60 分以上 \|' "$f" | grep -qF '起動し直す'
  grep -E '^\| 子の最後のリクエストから 60 分以上 \|' "$f" | grep -qF 'コンパクトの有無と会話量によらず'
  # 根拠: コンパクトされた子は SKILL.md の中身を持たない・費用の差・割合・#1039 を #1323 で覆した
  grep -F '2026-10-23' "$f" | grep -qF 'SKILL.md'
  grep -qF '約 $0.5' "$f"
  grep -F '3.2%' "$f" | grep -qF '子'
  grep -F '#1039' "$f" | grep -F '#1323' | grep -qF '覆'
  # 判定に使う事実
  grep -F '子の端末の有無' "$f" | grep -qF 'epic-dispatch.sh reply'
  grep -F '最後のリクエストの時刻' "$f" | grep -qF 'トランスクリプト'
  grep -qF '#1034' "$f"
}

@test "reply-after-idle: child size takes priority and measurements are independent" {
  f="$PLUGIN_DIR/skills/develop/references/reply-after-idle.md"
  row="$(grep -nE '^\| 子の会話量 N ' "$f")"
  [ -n "$row" ]
  printf '%s\n' "$row" | grep -qF 'EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS'
  printf '%s\n' "$row" | grep -qF '150000'
  printf '%s\n' "$row" | grep -qF '起動し直す'
  terminal="$(grep -nE '^\| 子の端末が無い ' "$f" | cut -d: -f1)"
  size="${row%%:*}"
  time="$(grep -nE '^\| 子の最後のリクエストから 60 分未満 ' "$f" | cut -d: -f1)"
  [ "$terminal" -lt "$size" ]
  [ "$size" -lt "$time" ]
  child="$(sed '/^## 親への適用/,$d' "$f")"
  printf '%s\n' "$child" | grep -qF 'subagent-context.sh --file'
  printf '%s\n' "$child" | grep -qF 'context_tokens'
  printf '%s\n' "$child" | grep -qF '会話量を読めなくても時間条件'
  printf '%s\n' "$child" | grep -qF '時刻を読めなくても会話量条件'
  printf '%s\n' "$child" | grep -qF '#1046'
  printf '%s\n' "$child" | grep -qF '最適値を実証'
}

@test "reply-after-idle: all sessions disable idle and parents relaunch at 60 minutes (#1385)" {
  f="$PLUGIN_DIR/skills/develop/references/reply-after-idle.md"
  grep -E '^\| 親 \|' "$f" | grep -qF 'false'
  grep -E '^\| 親の最後のリクエストから 60 分未満、または時刻不明で長時間経過を確認できない \|' "$f" | grep -qF 'そのまま続ける'
  grep -E '^\| 親の最後のリクエストから 60 分以上 \|' "$f" | grep -F '起動し直す' | grep -qF 'compact の有無と会話量で例外にしない'
  parent="$(sed -n '/^## 親への適用/,$p' "$f")"
  run printf '%s\n' "$parent"
  [[ "$output" != *'120,000'* ]] || return 1
  run grep -E 'CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS=120000|その間に待っている間の自動コンパクトが走った' "$f"
  [ "$status" -eq 1 ]
  grep -qF '起床の API リクエストを除いた待機前' "$f"
  grep -qF '時間分類を最優先' "$f"
}

@test "reply-after-idle: restore sources and revised basis replace the parent recount (#1385)" {
  f="$PLUGIN_DIR/skills/develop/references/reply-after-idle.md"
  for word in '回し方:' '子 #N マージ → 残り k 件' '後で別に起動するエピック:' '子 #N のワークツリーを残した' '親の判断: 子 #N 通した' 'pending-owner' '#1385' '手順書と引き継ぎ' '#1264'; do
    grep -qF "$word" "$f" || return 1
  done
  run grep -F '1〜2 週間' "$f"
  [ "$status" -eq 1 ]
}

@test "skill: the Orca route turns off idle compaction on child sessions and points to reply-after-idle.md" {
  r="$(run_section)"
  printf '%s\n' "$r" | grep -qF 'op:child-session'
  grep -F -- "--settings '{\"idleCompaction\":false}'" "$PLUGIN_DIR/references/develop-providers/claude.md" | grep -qF -- '--model'
  printf '%s\n' "$r" | grep -F 'references/reply-after-idle.md' | grep -qF '起動し直す'
  run grep -F -e 'CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS' -e 'EPIC_DISPATCH_IDLE_COMPACT_MIN_TOKENS' "$EPIC"; [ "$status" -eq 1 ]
}

# --- reply ---
# spec: dev-workflow-develop（epic-dispatch.sh reply は子の端末に送り手を付けた返事を届ける）

# 子 <N> のワークツリーの端末を置く（引数はハンドル。0 個なら端末なし）。Orca の実際の一覧の形に合わせ、
# <h> は Claude Code の端末（agentIdentity が claude、タイトルは Claude Code が書き換えたもの）、
# <h>:shell はシェルの端末（タイトル Terminal 1、agentIdentity なし）、
# <h>:title は agentIdentity がまだ無くタイトルが ✳ Claude Code の端末、
# <h>:session は agentIdentity が null でタイトルが子の付けたセッション名の端末（#1598 で観測した形）
set_terms() {
  local n="$1"; shift
  local t="" h e
  for h in "$@"; do
    case "$h" in
      *:shell) e="{\"handle\":\"${h%:shell}\",\"title\":\"Terminal 1\",\"connected\":true}" ;;
      *:title) e="{\"handle\":\"${h%:title}\",\"title\":\"✳ Claude Code\",\"connected\":true}" ;;
      *:session) e="{\"handle\":\"${h%:session}\",\"title\":\"flatmate #2217 burn モード開発\",\"connected\":true,\"agentIdentity\":null}" ;;
      *) e="{\"handle\":\"$h\",\"title\":\"◑ 子の作業\",\"connected\":true,\"agentIdentity\":\"claude\"}" ;;
    esac
    t="$t${t:+,}$e"
  done
  printf '{"ok":true,"result":{"terminals":[%s]}}\n' "$t" > "$STUB_CFG/tlist_json_$n"
}

# 子 11 のワークツリーが 1 件ある環境（端末は引数のハンドル）
reply_ready() {
  make_stub orca
  set_current 400
  put_record 11 status=waiting stop=stopped
  set_terms 11 "$@"
}

@test "reply: one terminal gets the owner's answer with its header" {
  reply_ready term-a-11
  run dispatch reply --as owner 400 11 'A で進めて'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$output" = "sent 11" ]
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = "主の返事（親エピック #400 経由）: A で進めて" ]
  [ "$(calls "^orca terminal list --worktree path:$BATS_TEST_TMPDIR/work/issue-11 --json\$")" -eq 1 ]
  [ "$(calls '^orca terminal send --terminal term-a-11 ')" -eq 1 ]
  [ "$(calls '^orca terminal send .*--enter --wait-submit 30 --json')" -eq 1 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

@test "reply: a stopped-seen child still gets the answer" {
  reply_ready term-a-11
  put_record 11 status=waiting stop=stopped-seen
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ]
  [ "$output" = "sent 11" ]
}

# #2124: reply は止まっていない子にも送る（子の端末に送るだけで閉じず、作らない）。送る段が失敗したら busy
@test "reply: a resumed child still gets the answer in its own terminal, which is not closed" {
  reply_ready term-a-11
  put_record 11 status=waiting stop=resumed
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ]
  [ "$output" = "sent 11" ]
  [ "$(calls '^orca terminal send --terminal term-a-11 ')" -eq 1 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

@test "reply: a failing send to a resumed child is skipped busy and nothing is posted" {
  denylist_ready 1122
  reply_ready term-a-11
  put_record 11 status=waiting stop=resumed
  echo 1 > "$STUB_CFG/send_exit_term-a-11"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "skipped 11 busy" ]
  [ "$(calls '^gh issue comment')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

# #2095: 止まりの印が無く、送り手が owner のターンで主の返事待ちになった子にも、親の reply は今の端末へ送る
@test "reply: a child waiting for the owner in an owner-started turn (no stop mark) gets the parent's reply in its terminal" {
  reply_ready term-a-11
  put_record 11 status=waiting
  put_turn 11 owner
  [ "$(rec_get 11 stop)" = "" ]
  run dispatch reply --as parent 400 11 'A で通す'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "sent 11" ]
  [ "$(calls '^orca terminal send --terminal term-a-11 ')" -eq 1 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

@test "reply: a failing send to that owner-started child is skipped busy, sends nothing twice and closes nothing" {
  denylist_ready 1122
  reply_ready term-a-11
  put_record 11 status=waiting
  put_turn 11 owner
  echo 1 > "$STUB_CFG/send_exit_term-a-11"
  run dispatch reply --as parent 400 11 'A で通す'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "skipped 11 busy" ]
  [ "$(calls '^orca terminal send --terminal term-a-11 ')" -eq 1 ]
  [ "$(calls '^gh issue comment')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

@test "reply: a stopped-seen child whose log moved past the stop still gets the answer without a relaunch" {
  reply_ready term-a-11
  old="$(jq -rn '(now - 900) | floor | todate')"
  newer="$(jq -rn '(now - 300) | floor | todate')"
  put_record 11 status=waiting stop=stopped-seen stop_uuid=d1
  put_chat 11 s1 "$(chat_line assistant "$old" 'どちらに' '{"uuid":"d1"}')" "$(chat_line user "$newer" 'こちらで' '{"uuid":"i1"}')"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ]
  [ "$output" = "sent 11" ]
  [ "$(calls '^orca terminal send --terminal term-a-11 ')" -eq 1 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

@test "reply: a stopped-seen child whose log stays at the stop still gets the answer" {
  reply_ready term-a-11
  old="$(jq -rn '(now - 900) | floor | todate')"
  put_record 11 status=waiting stop=stopped-seen stop_uuid=d1
  put_chat 11 s1 "$(chat_line assistant "$old" 'どちらに' '{"uuid":"d1"}')"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ]
  [ "$output" = "sent 11" ]
}

@test "reply: relaunching the child rewrites its denylist copy and passes it as EPIC_DENYLIST_FILE" {
  denylist_ready 1122
  d="$EPIC_STATE_ROOT/oratta.claude-harness-1122/denylist"
  printf 'stale\told copy\n' > "$d/oratta.claude-harness-11.txt"
  reply_ready
  run dispatch reply --as parent 400 11 '推奨どおり'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "relaunched 11" ]
  f="$d/oratta.claude-harness-11.txt"
  ! grep -qF stale "$f" || return 1
  [ "$(grep -v "^#" "$f" | cut -f1 | paste -sd ' ' -)" = "$(cut -f1 "$d/epic.txt" | paste -sd ' ' -)" ]
  starts_with "$(cat "$STUB_CFG/tcmd_11")" "EPIC_DISPATCH_PARENT_EPIC=400 EPIC_DENYLIST_FILE='$f' DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 ${CLD_Q} --settings"
}

@test "reply: the parent's decision is headed as not the owner's approval" {
  reply_ready term-a-11
  run dispatch reply --as parent 400 11 '推奨どおり'
  [ "$status" -eq 0 ]
  [ "$output" = "sent 11" ]
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = "親エピック #400 の判断（主の承認ではない）: 推奨どおり" ]
}

@test "reply: no terminal relaunches the child with the launch command and the reply after /develop" {
  reply_ready
  run dispatch reply --as parent 400 11 '推奨どおり'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "relaunched 11" ]
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 1122 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 ${CLD_Q} --settings '{\"idleCompaction\":false}' --model 'opus' --prompt-suggestions false" ]
  s="$(cat "$STUB_CFG/sent_term-11")"
  starts_with "$s" "/develop #11 "
  case "$s" in *"親エピック #400 の判断（主の承認ではない）: 推奨どおり") ;; *) echo "sent: $s"; false ;; esac
  [ "$(calls '^orca terminal wait --terminal term-11 --for tui-idle')" -eq 1 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

@test "reply: the relaunch command follows EPIC_DISPATCH_CLAUDE_CMD and EPIC_DISPATCH_MODEL and ignores the old threshold variable" {
  reply_ready
  EPIC_DISPATCH_CLAUDE_CMD='cld-account b' EPIC_DISPATCH_MODEL=sonnet EPIC_DISPATCH_IDLE_COMPACT_MIN_TOKENS=120k \
    run dispatch reply --as owner 400 11 'B で'
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_CFG/tcmd_11")" = "EPIC_DISPATCH_PARENT_EPIC=400 $(dl_q 1122 11)DEV_WORKFLOW_GIT_GUARD_NO_ASK=1 cld-account b --settings '{\"idleCompaction\":false}' --model 'sonnet' --prompt-suggestions false" ]
}

@test "reply: --relaunch closes the terminals before creating one" {
  reply_ready term-a-11
  run dispatch reply --relaunch --as owner 400 11 'B で'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "relaunched 11" ]
  [ "$(calls "^orca terminal close --worktree path:$BATS_TEST_TMPDIR/work/issue-11 --all")" -eq 1 ]
  [ "$(first_line '^orca terminal close')" -lt "$(first_line '^orca terminal create')" ]
  case "$(cat "$STUB_CFG/sent_term-11")" in *"主の返事（親エピック #400 経由）: B で") ;; *) false ;; esac
  [ ! -e "$STUB_CFG/sent_term-a-11" ]
}

@test "reply: Orca's shell terminal and the Claude Code terminal send to the Claude Code one" {
  reply_ready term-sh-11:shell term-cc-11
  run dispatch reply --as parent 400 11 '推奨どおり'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "sent 11" ]
  [ "$(cat "$STUB_CFG/sent_term-cc-11")" = "親エピック #400 の判断（主の承認ではない）: 推奨どおり" ]
  [ ! -e "$STUB_CFG/sent_term-sh-11" ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

@test "reply: a single Claude Code terminal (the shape after #1055) gets the reply" {
  reply_ready term-cc-11
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ]
  [ "$output" = "sent 11" ]
  [ -e "$STUB_CFG/sent_term-cc-11" ]
}

@test "reply: an agentIdentity of claude wins over a title that mentions Claude Code" {
  reply_ready term-t-11:title term-cc-11
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ]
  [ "$output" = "sent 11" ]
  [ -e "$STUB_CFG/sent_term-cc-11" ]
  [ ! -e "$STUB_CFG/sent_term-t-11" ]
}

@test "reply: without agentIdentity, the terminal titled Claude Code is the child session" {
  reply_ready term-sh-11:shell term-cc-11:title
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ]
  [ "$output" = "sent 11" ]
  [ -e "$STUB_CFG/sent_term-cc-11" ]
  [ ! -e "$STUB_CFG/sent_term-sh-11" ]
}

@test "reply: two Claude Code terminals or only a shell terminal send nothing and relaunch nothing" {
  reply_ready term-a-11 term-b-11
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 ambiguous-terminal" ]
  set_terms 11 term-sh-11:shell
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 ambiguous-terminal" ]
  grep -qF -- '--relaunch' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

# Claude Code の入力枠が下端にある画面（<h>:session の端末の画面の読み取り）
SESSION_FRAME='────────────────
❯
────────────────
? for shortcuts'

@test "reply: one unidentified terminal with the Claude Code input frame at the bottom gets the answer (#1598)" {
  reply_ready term-s-11:session
  orca_screen "$SESSION_FRAME"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$output" = "sent 11" ]
  [ "$(cat "$STUB_CFG/sent_term-s-11")" = "主の返事（親エピック #400 経由）: A" ]
  [ "$(calls '^orca terminal read --terminal term-s-11 --screen --json$')" -eq 1 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

@test "reply: one unidentified terminal with a shell prompt or an unreadable screen sends nothing (#1598)" {
  for kind in no-frame shell-below read-fail broken; do
    : > "$STUB_LOG"; rm -f "$STUB_CFG"/sent_* "$STUB_CFG"/read_exit "$STUB_CFG"/readcount
    reply_ready term-s-11:session
    case "$kind" in
      no-frame) orca_screen 'user@host work %' ;;
      shell-below) orca_screen "$SESSION_FRAME
user@host work %" ;;
      read-fail) orca_screen "$SESSION_FRAME"; echo 1 > "$STUB_CFG/read_exit" ;;
      broken) echo broken > "$STUB_CFG/screen" ;;
    esac
    run dispatch reply --as owner 400 11 'A'
    [ "$status" -eq 1 ] || { echo "kind=$kind status=$status output=$output"; false; }
    [ "$output" = "failed 11 ambiguous-terminal" ] || { echo "kind=$kind output=$output"; false; }
    [ "$(calls '^orca terminal read')" -eq 1 ]
    [ "$(calls '^orca terminal send')" -eq 0 ]
    [ "$(calls '^orca terminal create')" -eq 0 ]
    [ "$(calls '^orca terminal close')" -eq 0 ]
  done
}

@test "reply: two unidentified terminals are not read and send nothing (#1598)" {
  reply_ready term-s-11:session term-sh-11:shell
  orca_screen "$SESSION_FRAME"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 ambiguous-terminal" ]
  [ "$(calls '^orca terminal read')" -eq 0 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
}

@test "reply: no record, another parent's record, two records or an unreadable record send nothing" {
  make_stub orca
  set_current 400
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 no-worktree" ]
  put_record 11 parent_worktree=/work/other
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 no-worktree" ]
  put_record 11
  put_record 11 epic=oratta/claude-harness#900
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 ambiguous-worktree" ]
  rm -f "$(rec_of 900 11)"
  printf '{\n' >| "$(rec_of 1122 11)"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 state-unreadable" ]
  [ "$(calls '^orca terminal')" -eq 0 ]
}

@test "reply: a relaunch writes the new terminal to the record's session" {
  reply_ready
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 0 ]
  [ "$output" = "relaunched 11" ]
  [ "$(rec_get 11 session)" = term-11 ]
}

@test "reply: a send that fails or starts no turn is failed with a resend hint" {
  reply_ready term-a-11
  echo 1 > "$STUB_CFG/send_exit_term-a-11"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 send" ]
  grep -qF 'resend: orca terminal send --terminal' "$BATS_TEST_TMPDIR/stderr"
  rm -f "$STUB_CFG/send_exit_term-a-11"
  echo '{"ok":true,"result":{"stages":["input_accepted"]}}' > "$STUB_CFG/send_json_term-a-11"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 send" ]
}

@test "reply: a failing create, close, ready wait or terminal list is failed with the stage" {
  reply_ready
  touch "$STUB_CFG/tcreate_fail_11"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 create" ]
  grep -qF 'create: orca terminal create --worktree' "$BATS_TEST_TMPDIR/stderr"
  rm -f "$STUB_CFG/tcreate_fail_11"
  echo 1 > "$STUB_CFG/wait_exit_term-11"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 ready" ]
  grep -qF 'resend: orca terminal send --terminal' "$BATS_TEST_TMPDIR/stderr"
  set_terms 11 term-a-11
  echo 1 > "$STUB_CFG/close_exit"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 close" ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  echo 1 > "$STUB_CFG/tlist_exit"
  run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 terminal-list" ]
}

@test "reply: a terminal list without a terminals array sends and creates nothing" {
  for body in '{"ok":true,"result":{}}' '{"ok":true,"result":{"terminals":null}}' \
              '{"ok":true,"result":{"terminals":{"handle":"x"}}}' '{"ok":true,"result":{"terminals":"x"}}' '{"ok":true}'; do
    reply_ready
    printf '%s\n' "$body" > "$STUB_CFG/tlist_json_11"
    : > "$STUB_LOG"
    run dispatch reply --as owner 400 11 'A'
    [ "$status" -eq 1 ] || { echo "$body: status=$status output=$output"; false; }
    [ "$output" = "failed 11 terminal-list" ] || { echo "$body: output=$output"; false; }
    [ "$(calls '^orca terminal send')" -eq 0 ] || { echo "$body: sent"; false; }
    [ "$(calls '^orca terminal create')" -eq 0 ] || { echo "$body: created"; false; }
    [ "$(calls '^orca terminal close')" -eq 0 ] || { echo "$body: closed"; false; }
  done
}

@test "reply: wrong arguments print usage and call no orca" {
  make_stub orca
  for args in "400 11 A" "--as 400 11 A" "--as boss 400 11 A" "--as owner x 11 A" "--as owner 400 y A" \
    "--as owner 400 11" "--as owner 400 11 A B" "--bogus --as owner 400 11 A"; do
    # shellcheck disable=SC2086
    run dispatch reply $args
    [ "$status" -eq 1 ] || { echo "$args: status=$status"; false; }
    grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr" || { echo "$args: no usage"; false; }
  done
  run dispatch reply --as owner 400 11 ''
  [ "$status" -eq 1 ]
  [ "$(calls '^orca')" -eq 0 ]
}

@test "reply: an empty EPIC_DISPATCH_MODEL or EPIC_DISPATCH_CLAUDE_CMD calls no orca" {
  make_stub orca
  EPIC_DISPATCH_MODEL= run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  EPIC_DISPATCH_CLAUDE_CMD= run dispatch reply --as owner 400 11 'A'
  [ "$status" -eq 1 ]
  [ "$(calls '^orca')" -eq 0 ]
}

# --- wait --resolve ---
# spec: dev-workflow-develop（epic-dispatch.sh の wait は止まった子を判断し、通すものには返事を送って待ちを続ける）

STOP_URL="https://github.com/o/r/issues/11#issuecomment-5"

# 判断のスタブ（judge_out_<child> か judge_out を出し、judge_exit で終わる）を EPIC_DISPATCH_JUDGE に置く
make_judge() {
  cat > "$STUB_BIN/judge" <<'EOF'
#!/bin/bash
{ printf '%s' judge; printf ' %q' "$@"; echo; } >> "$STUB_LOG"
[ -z "${3-}" ] || cp "$3" "$STUB_CFG/judge_json"
[ ! -e "$STUB_CFG/judge_hook" ] || bash "$STUB_CFG/judge_hook"
if [ -e "$STUB_CFG/judge_out_$2" ]; then cat "$STUB_CFG/judge_out_$2"; else cat "$STUB_CFG/judge_out" 2>/dev/null; fi
exit "$(cat "$STUB_CFG/judge_exit" 2>/dev/null || echo 0)"
EOF
  chmod +x "$STUB_BIN/judge"
  export EPIC_DISPATCH_JUDGE="$STUB_BIN/judge"
}

# 判断の出力を置く（<file> <判断> <理由> <返事> [<記録>]）
judge_says() {
  local f="$1"; shift
  printf '判断: %s\n理由: %s\n返事: %s\n記録: %s\n' "$1" "$2" "$3" "${4-$STOP_URL}" > "$STUB_CFG/$f"
}

# 子 11 が止まっていて端末が 1 つある環境（2 回目のポーリングで子 11 が閉じる）
resolve_ready() {
  make_stub orca
  make_judge
  set_current 400
  gh_seq 11 open closed
  put_record 11 status=waiting stop=stopped
  set_terms 11 term-a-11
}

@test "wait --resolve: a pass is sent to the child, recorded on the epic, and the wait goes on" {
  resolve_ready
  judge_says judge_out 通す 範囲の内側 推奨どおり進めてよい
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$output" = "closed 11" ]
  [ "$(calls '^judge 400 11$')" -eq 1 ]
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = "親エピック #400 の判断（主の承認ではない）: 推奨どおり進めてよい" ]
  [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 範囲の内側 発言 不明 $STOP_URL" ]
  [ "$(first_line '^orca terminal send')" -lt "$(first_line '^gh issue comment 400')" ]
  [ ! -e "$STUB_CFG/comment_11" ]
}

@test "wait --resolve: a child resumed just before the send gets nothing and no decision is recorded" {
  resolve_ready
  judge_says judge_out 通す 範囲の内側 推奨どおり進めてよい
  # 判断の最中に主が子のタブで答えた状況: 判断のスタブが子の記録を resumed に書き換えてから出力する
  local f; f="$(rec_of 1122 11)"
  cat > "$STUB_BIN/judge" <<EOF
#!/bin/bash
jq -c '.stop = "resumed"' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
cat "$STUB_CFG/judge_out"
EOF
  chmod +x "$STUB_BIN/judge"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ ! -e "$STUB_CFG/sent_term-a-11" ]
  [ ! -e "$STUB_CFG/comment_400" ]
}

@test "wait --resolve: a pass through a relaunch is recorded too" {
  resolve_ready
  set_terms 11
  judge_says judge_out 通す 範囲の内側 推奨どおり
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "closed 11" ]
  starts_with "$(cat "$STUB_CFG/sent_term-11")" "/develop #11 "
  [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 範囲の内側 発言 不明 $STOP_URL" ]
}

@test "wait --resolve: a sent pass that cannot be posted on the epic wakes the parent with unrecorded" {
  resolve_ready
  judge_says judge_out 通す 範囲の内側 推奨どおり
  echo 1 > "$STUB_CFG/comment_exit_400"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "unrecorded 11" ]
  grep -F 'gh issue comment 400' "$BATS_TEST_TMPDIR/stderr" | grep -qF '親の判断: 子 #11 通した'
  [ -e "$STUB_CFG/sent_term-a-11" ]
}

@test "wait --resolve: an escalation is posted on the child with the stop record and wakes the parent" {
  resolve_ready
  judge_says judge_out 主に上げる 主の好みが要る ''
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 主に上げる" ]
  [ "$(sed -n 2p "$STUB_CFG/comment_11")" = "止まりの発言: 不明" ]
  [ "$(sed -n 3p "$STUB_CFG/comment_11")" = "停止の記録: $STOP_URL" ]
  grep -qF '主の好みが要る' "$STUB_CFG/comment_11"
  [ "$(calls '^orca terminal')" -eq 0 ]
  [ ! -e "$STUB_CFG/comment_400" ]
}

@test "wait --resolve: a failing post on the child still wakes the parent with stopped" {
  resolve_ready
  judge_says judge_out 主に上げる 実機操作 ''
  echo 1 > "$STUB_CFG/comment_exit_11"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  grep -qF 'gh issue comment 11' "$BATS_TEST_TMPDIR/stderr"
}

@test "wait --resolve: a parent action is not sent, not recorded as passed, and posted on the child with the reply" {
  resolve_ready
  judge_says judge_out 親が動く '親が #12 を起動する' '#12 を起動した。マージを待って再開する'
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 親の操作が要る" ]
  [ "$(sed -n 2p "$STUB_CFG/comment_11")" = "止まりの発言: 不明" ]
  [ "$(sed -n 3p "$STUB_CFG/comment_11")" = "停止の記録: $STOP_URL" ]
  [ "$(sed -n 4p "$STUB_CFG/comment_11")" = "親が #12 を起動する" ]
  [ "$(sed -n 5p "$STUB_CFG/comment_11")" = "送るはずだった返事: #12 を起動した。マージを待って再開する" ]
  [ "$(calls '^orca terminal')" -eq 0 ]
  [ ! -e "$STUB_CFG/sent_term-a-11" ]
  [ ! -e "$STUB_CFG/comment_400" ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
}

@test "wait --resolve: a parent action with an empty reply posts none as the reply" {
  resolve_ready
  judge_says judge_out 親が動く '親が依存を張り替える' ''
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 5p "$STUB_CFG/comment_11")" = "送るはずだった返事: なし" ]
}

@test "wait --resolve: a failing post of a parent action prints the repost command and still wakes the parent" {
  resolve_ready
  judge_says judge_out 親が動く '親が #12 を起動する' '再開する'
  echo 1 > "$STUB_CFG/comment_exit_11"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  grep -F 'gh issue comment 11' "$BATS_TEST_TMPDIR/stderr" | grep -qF '親の判断: 親の操作が要る'
  [ ! -e "$STUB_CFG/comment_400" ]
}

@test "wait --resolve: a pass whose reply mentions the parent is still sent" {
  resolve_ready
  judge_says judge_out 通す 範囲の内側 '親が見張りを続けるので、そのまま待つ'
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "closed 11" ]
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = "親エピック #400 の判断（主の承認ではない）: 親が見張りを続けるので、そのまま待つ" ]
  starts_with "$(head -1 "$STUB_CFG/comment_400")" "親の判断: 子 #11 通した"
}

@test "docs: the pass criteria define a parent action and emit the parent-acts decision after the escalation check" {
  f="$PLUGIN_DIR/skills/develop/references/parent-pass-criteria.md"
  l="$(grep -F '**親の操作を含む推奨**' "$f")"
  printf '%s\n' "$l" | grep -qF 'この子に返事を送ること（`wait` が決める起動し直しを含む）以外で親がすること'
  printf '%s\n' "$l" | grep -qF '`判断: 通す` ではなく `判断: 親が動く` を出す'
  printf '%s\n' "$l" | grep -qF '親の操作を含んでも `判断: 主に上げる` が先に効く'
  printf '%s\n' "$l" | grep -qF '`理由:` に親がする操作を、`返事:` に操作のあとに子に送る返事を書く'
  grep -F '止まった子の起動し直し' "$f" | grep -qF '親の操作に当たらず `判断: 通す` とする'
  grep -F '1 行目は' "$f" | grep -qF '`判断: 問いではない`・`判断: 親が動く` のどれか'
}

@test "docs: step 8 reads the parent-action paragraph before the dismiss sentence and the pending-owner restore does the action" {
  f="$PLUGIN_DIR/skills/develop/references/epic-stop.md"
  l8="$(grep -E '^8\. ' "$f")"
  before="${l8%%今回の停止の記録が無く、未回答の停止の記録も無く*}"
  [ "$before" != "$l8" ]
  printf '%s\n' "$before" | grep -qF '`親の判断: 親の操作が要る` の件は、次の `dismiss` の文より先に'
  p="$(grep -F '**親の操作が要る子**（手順 8 の続き）' "$f")"
  printf '%s\n' "$p" | grep -qF '`実装の差分の上限（`・`PR のマージ待ち（` で始まる止まりはそれぞれの手順'
  printf '%s\n' "$p" | grep -qF '`dismiss` の判定・**禁止の一覧**・`parent-pass-criteria.md` への照らし直しより先に'
  printf '%s\n' "$p" | grep -qF '`送るはずだった返事:`'
  printf '%s\n' "$p" | grep -qF 'reply --as parent'
  printf '%s\n' "$p" | grep -qF '操作をせずに返事だけを送らない'
  r="$(awk '/^## pending-owner の復元/{f=1;next} /^## /{f=0} f' "$f")"
  printf '%s\n' "$r" | grep -qF '最新の `親の判断:` が `親の判断: 親の操作が要る` の子は、手順 8 の **親の操作が要る子** と同じく操作をしてから返事を送り、照らし直さず出し直さない'
  ! printf '%s\n' "$l8" | grep -qF '完了の推定が止まり、' || return 1
}

@test "wait --resolve: a failing judge is posted as could-not-decide with an unknown record" {
  resolve_ready
  echo 1 > "$STUB_CFG/judge_exit"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 判断できなかった" ]
  [ "$(sed -n 3p "$STUB_CFG/comment_11")" = "停止の記録: 不明" ]
  [ "$(calls '^orca terminal')" -eq 0 ]
}

@test "wait --resolve: a malformed decision or an empty reply to pass is could-not-decide" {
  resolve_ready
  judge_says judge_out たぶん通す x y
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 判断できなかった" ]
  [ "$(sed -n 3p "$STUB_CFG/comment_11")" = "停止の記録: $STOP_URL" ]
  [ "$(calls '^orca terminal')" -eq 0 ]
  resolve_ready
  rm -f "$STUB_CFG/comment_11" "$STUB_CFG/ghcount_11"
  judge_says judge_out 通す x ''
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 判断できなかった" ]
  [ "$(calls '^orca terminal')" -eq 0 ]
}

@test "wait --resolve: a could-not-decide comment does not paste the judge's output" {
  resolve_ready
  printf '%s\n' '判断: たぶん通す' '理由: 配役表 local.md の中身 SECRET-1' '返事: y' "記録: $STOP_URL" 'おまけの行 SECRET-2' > "$STUB_CFG/judge_out"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 判断できなかった" ]
  run grep -F 'SECRET' "$STUB_CFG/comment_11"; [ "$status" -eq 1 ]
  run grep -F '判断の出力:' "$STUB_CFG/comment_11"; [ "$status" -eq 1 ]
  resolve_ready
  rm -f "$STUB_CFG/comment_11" "$STUB_CFG/ghcount_11"
  printf '%s\n' 'モデルの生の出力 SECRET-3' > "$STUB_CFG/judge_out"
  echo 1 > "$STUB_CFG/judge_exit"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 判断できなかった" ]
  run grep -F 'SECRET' "$STUB_CFG/comment_11"; [ "$status" -eq 1 ]
  rm -f "$STUB_CFG/judge_exit"
  resolve_ready
  rm -f "$STUB_CFG/comment_11" "$STUB_CFG/ghcount_11"
  judge_says judge_out 通す '理由の中身 SECRET-4' 推奨どおり進めてよい
  echo 1 > "$STUB_CFG/send_exit_term-a-11"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  grep -qF '送るはずだった返事: 推奨どおり進めてよい' "$STUB_CFG/comment_11"
  run grep -F 'SECRET' "$STUB_CFG/comment_11"; [ "$status" -eq 1 ]
}

@test "wait --resolve: a failing send is posted as passed-but-not-sent with the reply it meant to send, and nothing on the epic" {
  resolve_ready
  judge_says judge_out 通す 範囲の内側 推奨どおり進めてよい
  echo 1 > "$STUB_CFG/send_exit_term-a-11"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 通すが送れなかった" ]
  [ "$(sed -n 3p "$STUB_CFG/comment_11")" = "停止の記録: $STOP_URL" ]
  grep -qF '推奨どおり進めてよい' "$STUB_CFG/comment_11"
  grep -qF 'failed 11 send' "$STUB_CFG/comment_11"
  [ ! -e "$STUB_CFG/comment_400" ]
}

@test "wait --resolve: closed, done, stopped and unrecorded print in that order" {
  make_stub orca
  make_judge
  set_current 400
  gh_seq 12 closed
  gh_seq 13 open
  gh_seq 14 open
  put_record 11 status=done
  put_record 13 status=waiting stop=stopped
  put_record 14 status=waiting stop=stopped
  set_terms 14 term-a-14
  judge_says judge_out_13 主に上げる 実機操作 ''
  judge_says judge_out_14 通す 範囲の内側 進めて
  echo 1 > "$STUB_CFG/comment_exit_400"
  run dispatch wait --interval 0 --timeout 60 --watch-done 11 --watch-stopped --resolve 400 12 13 14
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[0]}" = "closed 12" ]
  [ "${lines[1]}" = "done 11" ]
  [ "${lines[2]}" = "stopped 13" ]
  [ "${lines[3]}" = "unrecorded 14" ]
}

@test "wait: without --resolve the judge is never called and there is no unrecorded line" {
  resolve_ready
  judge_says judge_out 通す 範囲の内側 推奨どおり
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(calls '^judge')" -eq 0 ]
  [ "$(calls '^orca terminal')" -eq 0 ]
  [ "$(calls '^gh issue comment')" -eq 0 ]
}

@test "wait: --resolve without --watch-stopped does nothing" {
  resolve_ready
  gh_seq 11 open
  judge_says judge_out 通す 範囲の内側 推奨どおり
  run dispatch wait --interval 0 --timeout 0 --resolve 400 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 11" ]
  [ "$(calls '^judge')" -eq 0 ]
  [ "$(calls '^orca')" -eq 0 ]
}

@test "wait: a non-numeric or missing --resolve value prints usage and calls nothing" {
  make_stub orca
  make_judge
  run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve x 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11 --resolve
  [ "$status" -eq 1 ]
  run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve
  [ "$status" -eq 1 ]
  [ "$(calls '^orca')" -eq 0 ]
  [ "$(calls '^gh ')" -eq 0 ]
  [ "$(calls '^judge')" -eq 0 ]
}

# spec: dev-workflow-develop（Orca 経路の親は、止まった印のまま completed で閉じた子に完了を促す返事を送る）
CLOSED_STOP_URL="https://github.com/o/r/issues/11#issuecomment-7"
CLOSED_MSG_HEAD="親エピック #400 の判断（主の承認ではない）: 記録先の issue #11 は completed で閉じた。完了報告を書き、mark done で終える"

# 子 11 が completed で閉じ、記録の stop が <stop>（既定 stopped-seen）・
# status が <status>（既定 waiting）で、端末が 1 つある環境
closed_ready() {
  # 送る前に禁止の一覧の init がエピックに投稿しないよう、一覧を先に置く（gh issue comment を数えるため）
  denylist_ready 1122
  make_stub orca
  set_current 400
  gh_seq 11 "closed completed https://github.com/o/r/issues/11"
  gh_seq comments "$CLOSED_STOP_URL"
  put_record 11 status="${2-waiting}" stop="${1-stopped-seen}"
  set_terms 11 term-a-11
}

# 子に何も送らず、どこにも投稿していない
nothing_sent() {
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^gh issue comment')" -eq 0 ]
}

@test "notify-closed: a child closed as completed with the stopped mark gets the reply and the epic gets the line" {
  for mark in stopped-seen stopped; do
    : > "$STUB_LOG"; rm -f "$STUB_CFG"/comment_* "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_* "$STUB_CFG"/listcount
    closed_ready "$mark"
    run dispatch notify-closed 400 11
    [ "$status" -eq 0 ] || { echo "mark=$mark status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
    [ "$output" = "notified 11" ]
    [ "$(cat "$STUB_CFG/sent_term-a-11")" = "${CLOSED_MSG_HEAD}（停止の記録: ${CLOSED_STOP_URL}）" ]
    [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 記録先が completed で閉じたので、完了報告と mark done を促した $CLOSED_STOP_URL" ]
    [ "$(first_line '^orca terminal send')" -lt "$(first_line '^gh issue comment 400')" ]
    [ ! -e "$STUB_CFG/comment_11" ]
    [ "$(calls '^gh issue comment')" -eq 1 ]
  done
}

@test "notify-closed: first notification reaches the waiting Codex thread with only its rollout open" {
  closed_ready
  local wt="$BATS_TEST_TMPDIR/issue-11" thread=12345678-1234-1234-1234-123456789abc
  mkdir -p "$wt"
  wt="$(cd "$wt" && pwd -P)"
  codex_orca_fixture "$wt"
  export CODEX_FIXTURE_DB=''
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  put_record 11 status=waiting stop=stopped-seen worktree="$wt" child_cli=codex \
    codex_account=fixture codex_home="$CODEX_FIXTURE_HOME" codex_thread_id="$thread" session=term-11
  bash "$STUB_CFG/codex-input" startup
  codex_fixture_stop "$thread"
  local rollout="$CODEX_FIXTURE_HOME/sessions/rollout-fixture-$thread.jsonl"
  sed -E 's/"timestamp": *"[^"]+"/"timestamp":"2020-01-01T00:00:00Z"/g' "$rollout" > "$rollout.old"
  mv "$rollout.old" "$rollout"
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ] || { echo "$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = 'notified 11' ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
  [ "$(calls '^gh issue comment 400 ')" -eq 1 ]
  jq -es --arg text "$(cat "$STUB_CFG/sent_term-11")" \
    '[.[] | select(.payload.item.content[0].text == $text)] | length == 1' "$rollout"
}

@test "notify-closed: one unidentified terminal with the input frame gets the reply after the merge (#1598)" {
  for mark in stopped-seen stopped; do
    : > "$STUB_LOG"; rm -f "$STUB_CFG"/comment_* "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_* "$STUB_CFG"/listcount "$STUB_CFG"/readcount
    closed_ready "$mark"
    set_terms 11 term-s-11:session
    orca_screen "$SESSION_FRAME"
    run dispatch notify-closed 400 11
    [ "$status" -eq 0 ] || { echo "mark=$mark status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
    [ "$output" = "notified 11" ]
    case "$output" in *ambiguous-terminal*) false ;; esac
    [ "$(cat "$STUB_CFG/sent_term-s-11")" = "${CLOSED_MSG_HEAD}（停止の記録: ${CLOSED_STOP_URL}）" ]
    [ "$(calls '^orca terminal read --terminal term-s-11 --screen --json$')" -eq 1 ]
  done
}

@test "notify-closed: a stop with a uuid puts it in the epic's line before the URL" {
  closed_ready
  put_record 11 status=waiting stop=stopped-seen stop_uuid=a-1
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "notified 11" ]
  [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 記録先が completed で閉じたので、完了報告と mark done を促した 発言 a-1 $CLOSED_STOP_URL" ]
}

@test "notify-closed: the stop record is read only from trusted authors' stop comments" {
  closed_ready
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ]
  line="$(grep -F 'issues/11/comments' "$STUB_LOG")"
  case "$line" in *OWNER*MEMBER*COLLABORATOR*) ;; *) echo "$line"; false ;; esac
}

@test "notify-closed: without a stop record the child issue URL is used" {
  closed_ready
  gh_seq comments ""
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "notified 11" ]
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = "${CLOSED_MSG_HEAD}（停止の記録: https://github.com/o/r/issues/11）" ]
  [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 記録先が completed で閉じたので、完了報告と mark done を促した https://github.com/o/r/issues/11" ]
}

@test "notify-closed: no terminal relaunches the child, and --relaunch closes the terminals first" {
  closed_ready
  set_terms 11
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "notified 11" ]
  s="$(cat "$STUB_CFG/sent_term-11")"
  starts_with "$s" "/develop #11 "
  case "$s" in *"$CLOSED_MSG_HEAD"*) ;; *) echo "sent: $s"; false ;; esac
  [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 記録先が completed で閉じたので、完了報告と mark done を促した $CLOSED_STOP_URL" ]

  : > "$STUB_LOG"; rm -f "$STUB_CFG"/comment_* "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_*
  closed_ready
  run dispatch notify-closed --relaunch 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "notified 11" ]
  [ "$(calls '^orca terminal close')" -eq 1 ]
  [ "$(first_line '^orca terminal close')" -lt "$(first_line '^orca terminal create')" ]
  starts_with "$(cat "$STUB_CFG/sent_term-11")" "/develop #11 "
}

# 子 11 の記録の stop_turn を今のターンと合わない組にする（受領した組が古い）
stale_stop_turn() {
  local f; f="$(rec_of 1122 11)"
  jq -c '.stop_turn={generation:9,session_id:"s9"}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}

# 子 11 の会話ログを、止まりの発言 d1 より後に主の入力がある形にする（会話ログが進んだ）
moved_log() {
  local f; f="$(rec_of 1122 11)"
  jq -c '.stop_uuid="d1"' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  put_chat 11 s1 "$(chat_line assistant "$(jq -rn '(now - 900) | floor | todate')" 'どちらに' '{"uuid":"d1"}')" \
    "$(chat_line user "$(jq -rn '(now - 300) | floor | todate')" 'こちらで' '{"uuid":"i1"}')"
}

# 子 11 に促しが今の端末にだけ送られ、エピックに通した行が 1 行残っている
notified_in_place() {
  [ "$output" = "notified 11" ] || return 1
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = "${CLOSED_MSG_HEAD}（停止の記録: ${CLOSED_STOP_URL}）" ] || return 1
  starts_with "$(head -1 "$STUB_CFG/comment_400")" "親の判断: 子 #11 通した — 記録先が completed で閉じたので" || return 1
  [ "$(calls '^orca terminal close')" -eq 0 ] || return 1
  [ "$(calls '^orca terminal create')" -eq 0 ] || return 1
  [ "$(calls '^orca terminal send')" -eq 1 ]
}

@test "notify-closed: a child without the stopped mark still gets the reply whether running or waiting" {
  for mark in "" resumed; do
    for st in running waiting; do
      : > "$STUB_LOG"; rm -f "$STUB_CFG"/comment_* "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_* "$STUB_CFG"/listcount
      closed_ready "$mark" "$st"
      run dispatch notify-closed 400 11
      [ "$status" -eq 0 ] || { echo "mark=$mark st=$st status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
      notified_in_place || { echo "mark=$mark st=$st output=$output"; cat "$STUB_LOG"; false; }
      [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 記録先が completed で閉じたので、完了報告と mark done を促した $CLOSED_STOP_URL" ]
    done
  done
}

@test "notify-closed: a stale received turn or a moved log does not stop the reply" {
  for kind in turn log; do
    : > "$STUB_LOG"; rm -f "$STUB_CFG"/comment_* "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_* "$STUB_CFG"/listcount
    closed_ready stopped-seen
    case "$kind" in turn) stale_stop_turn ;; log) moved_log ;; esac
    run dispatch notify-closed 400 11
    [ "$status" -eq 0 ] || { echo "kind=$kind status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
    notified_in_place || { echo "kind=$kind output=$output"; cat "$STUB_LOG"; false; }
  done
}

@test "notify-closed: --relaunch does not close or recreate the terminal of a child that is not stopped" {
  for kind in empty resumed turn log; do
    : > "$STUB_LOG"; rm -f "$STUB_CFG"/comment_* "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_* "$STUB_CFG"/listcount
    case "$kind" in
      empty) closed_ready "" running ;;
      resumed) closed_ready resumed ;;
      turn) closed_ready stopped-seen; stale_stop_turn ;;
      log) closed_ready stopped-seen; moved_log ;;
    esac
    run dispatch notify-closed --relaunch 400 11
    [ "$status" -eq 0 ] || { echo "kind=$kind status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
    notified_in_place || { echo "kind=$kind output=$output"; cat "$STUB_LOG"; false; }
  done
}

@test "notify-closed: --relaunch closes and recreates the terminal of a stopped child" {
  for mark in stopped stopped-seen; do
    : > "$STUB_LOG"; rm -f "$STUB_CFG"/comment_* "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_* "$STUB_CFG"/listcount
    closed_ready "$mark"
    run dispatch notify-closed --relaunch 400 11
    [ "$status" -eq 0 ] || { echo "mark=$mark status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
    [ "$output" = "notified 11" ]
    [ "$(calls '^orca terminal close')" -eq 1 ]
    [ "$(first_line '^orca terminal close')" -lt "$(first_line '^orca terminal create')" ]
    starts_with "$(cat "$STUB_CFG/sent_term-11")" "/develop #11 "
    [ "$(calls '^gh issue comment 400')" -eq 1 ]
  done
}

@test "notify-closed: a child that already marked done gets nothing" {
  closed_ready stopped-seen done
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11 already-done" ]
  nothing_sent
}

@test "notify-closed: a child closed as not planned or still open gets nothing and orca is not asked" {
  closed_ready stopped
  gh_seq 11 "closed not_planned https://github.com/o/r/issues/11"
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11 not-completed" ]
  nothing_sent
  [ "$(calls '^orca worktree list')" -eq 0 ]

  : > "$STUB_LOG"; rm -f "$STUB_CFG"/ghcount_*
  gh_seq 11 "open  https://github.com/o/r/issues/11"
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11 not-closed" ]
  nothing_sent
}

@test "notify-closed: a child without a worktree gets nothing" {
  closed_ready
  rm -f "$(rec_of 1122 11)"
  put_record 12 stop=stopped
  put_record 11 stop=stopped parent_worktree=/work/other
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11 no-worktree" ]
  nothing_sent
}

@test "notify-closed: two records, an unreadable record or a failing gh is failed" {
  closed_ready
  put_record 11 stop=stopped epic=oratta/claude-harness#900
  run dispatch notify-closed 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 ambiguous-worktree" ]
  nothing_sent

  : > "$STUB_LOG"; rm -f "$STUB_CFG"/ghcount_*
  closed_ready
  rm -f "$(rec_of 900 11)"
  printf '{\n' >| "$(rec_of 1122 11)"
  run dispatch notify-closed 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 state-unreadable" ]
  nothing_sent

  : > "$STUB_LOG"; rm -f "$STUB_CFG"/ghcount_*
  closed_ready
  gh_seq 11 FAIL
  run dispatch notify-closed 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 issue" ]
  nothing_sent
}

@test "notify-closed: a sent reply that cannot be posted on the epic is unrecorded with the repost command" {
  closed_ready
  echo 1 > "$STUB_CFG/comment_exit_400"
  run dispatch notify-closed 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "unrecorded 11" ]
  grep -F 'gh issue comment 400' "$BATS_TEST_TMPDIR/stderr" | grep -qF '親の判断: 子 #11 通した'
}

@test "notify-closed: a failing send is failed and nothing is posted on the epic" {
  closed_ready
  echo 1 > "$STUB_CFG/send_exit_term-a-11"
  run dispatch notify-closed 400 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 send" ]
  [ "$(calls '^gh issue comment')" -eq 0 ]
}

# #1841: ターンの途中の子に送ると orca terminal send は turn_started を返さず、deliver は failed send になる
# （文面は待ち行列に入り、ターンが終われば届く）。止まっていない子への send の失敗は skipped busy（exit 0）にし、
# エピックに何も投稿しない。止まっている子と send 以外の段の失敗は今までどおり failed（exit 1）
@test "notify-closed: a failing send to a child that is not stopped is skipped busy and nothing is posted" {
  for kind in empty resumed turn; do
    : > "$STUB_LOG"; rm -f "$STUB_CFG"/comment_* "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_* "$STUB_CFG"/listcount "$STUB_CFG"/send_exit_*
    case "$kind" in
      empty) closed_ready "" running ;;
      resumed) closed_ready resumed ;;
      turn) closed_ready stopped-seen; stale_stop_turn ;;
    esac
    echo 1 > "$STUB_CFG/send_exit_term-a-11"
    run dispatch notify-closed 400 11
    [ "$status" -eq 0 ] || { echo "kind=$kind status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
    [ "$output" = "skipped 11 busy" ] || { echo "kind=$kind output=$output"; false; }
    [ "$(calls '^gh issue comment')" -eq 0 ]
  done
}

@test "notify-closed: a failing send to a stopped child stays failed" {
  for mark in stopped stopped-seen; do
    : > "$STUB_LOG"; rm -f "$STUB_CFG"/comment_* "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_* "$STUB_CFG"/listcount "$STUB_CFG"/send_exit_*
    closed_ready "$mark"
    echo 1 > "$STUB_CFG/send_exit_term-a-11"
    run dispatch notify-closed 400 11
    [ "$status" -eq 1 ] || { echo "mark=$mark status=$status output=$output"; false; }
    [ "$output" = "failed 11 send" ]
    [ "$(calls '^gh issue comment')" -eq 0 ]
  done
}

@test "notify-closed: wrong arguments print usage and call neither orca nor gh" {
  make_stub orca
  for args in "400 abc" "400" "abc 11" "400 11 12" "--force 400 11" ""; do
    # shellcheck disable=SC2086
    run dispatch notify-closed $args
    [ "$status" -eq 1 ] || { echo "args=$args status=$status"; false; }
    [ -z "$output" ]
    grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
  done
  EPIC_DISPATCH_SUBMIT_WAIT=x run dispatch notify-closed 400 11
  [ "$status" -eq 1 ]
  [ "$(calls '^orca')" -eq 0 ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "skill: Orca route step 4 nudges a stopped child closed as completed with notify-closed" {
  r="$(run_section)"
  l4="$(epic_step 4)"
  printf '%s\n' "$l4" | grep -F '先に completed ごとに' | grep -qF 'scripts/epic-dispatch.sh notify-closed'
  printf '%s\n' "$l4" | grep -F 'references/reply-after-idle.md' | grep -qF -- '--relaunch'
  printf '%s\n' "$l4" | grep -F '`unrecorded <N>`' | grep -qF '再投稿コマンド'
  printf '%s\n' "$l4" | grep -F '`failed <N> <段>`' | grep -qF 'を添えて報告する'
  printf '%s\n' "$l4" | grep -qF '`notify-closed` は呼ばない'
  printf '%s\n' "$r" | grep -F '操作・判断が不要なら' | grep -qF '主がすること: なし'
}

# spec: dev-workflow-develop（回し方の手順は推定した done も子の付けた done と同じに片付ける）
@test "skill: Orca route steps 2-4 describe the inferred done and reap it like the child's done" {
  r="$(run_section)"
  l2="$(epic_step 2)"
  l3="$(epic_step 3)"
  l4="$(epic_step 4)"
  printf '%s\n' "$l2" | grep -F 'EPIC_DISPATCH_DONE_IDLE_SEC' | grep -F '1800' | grep -qF '推定'
  printf '%s\n' "$l2" | grep -F '`waiting`' | grep -qF '未受領の `stopped`・ログなし'
  printf '%s\n' "$l2" | grep -qF '受領済みの `stopped-seen` は対象'
  ! printf '%s\n' "$l2" | grep -qF '止まった印の子' || return 1
  printf '%s\n' "$l2" | grep -F '`completed` になってから' | grep -qF 'サブエージェント'
  printf '%s\n' "$l3" | grep -F '`done <N>...` は推定でも子の印でも' | grep -qF '`reap`'
  printf '%s\n' "$l3" | grep -F '同じ子の `closed` は手順 4 を先に処理' | grep -qF '同じ子の `closed` は手順 4 を先に処理'
  printf '%s\n' "$l4" | grep -qF '完了の印が無い子に、止まった印を問わず'
  printf '%s\n' "$l4" | grep -F '届かなかった子も片付け待ちで止まった後の `done <N>` 推定を待ち' | grep -qF '主に状態変更を頼まない'
  ! printf '%s\n' "$l4" | grep -qF 'not-stopped' || return 1
  ! printf '%s\n' "$l4" | grep -qF '止まった印の無い子' || return 1
  printf '%s\n' "$l4" | grep -qF '主に状態変更を頼まない'
}

# spec: dev-workflow-develop（エピックの子は主にマージを頼むとき、マージ後の連絡を頼まない）
@test "skill: the end of a loop tells an epic child not to ask the owner to report the merge back" {
  # #2077: SKILL.md の「ループの終わり」の中身は references/loop-end.md へ移した
  e="$(cat "$PLUGIN_DIR/skills/develop/references/loop-end.md")"
  l="$(printf '%s\n' "$e" | grep -F 'マージしたらこのタブは放っておいてよい。記録先が閉じれば親が完了にしてワークツリーを片付ける')"
  [ -n "$l" ]
  printf '%s\n' "$l" | grep -F '`nested`' | grep -qF 'マージしたら教えてください'
  printf '%s\n' "$l" | grep -qF '推定'
}

# spec: dev-workflow-ci-watch（エピックの子はオーナーにマージを頼むとき、マージ後の連絡を頼まない）
@test "ci-watch: after ready, an epic child asking the owner to merge does not ask for a report back" {
  c="$(awk '/^### `ready` を受けたあと/{f=1; next} /^##/{f=0} f' "$PLUGIN_DIR/references/ci-watch.md")"
  l="$(printf '%s\n' "$c" | grep -F 'マージしたらこのタブは放っておいてよい。記録先が閉じれば親が完了にしてワークツリーを片付ける')"
  [ -n "$l" ]
  printf '%s\n' "$l" | grep -F '`nested`' | grep -qF 'マージしたら教えてください'
  printf '%s\n' "$l" | grep -F -- '--until-merged' | grep -qF '`timeout`'
  printf '%s\n' "$l" | grep -qF 'wait --watch-done'
  grep -F '| `timeout` |' "$PLUGIN_DIR/references/ci-watch.md" | grep -qF 'エピックの子'
  # 1 と 3 の本文からもその段落を指す
  [ "$(printf '%s\n' "$c" | grep -E '^(1|3)\. ' | grep -cF 'エピックの子のセッションの頼む文面は、1〜3 のあとの段落に従う')" -eq 2 ]
}

@test "skill: Orca route step 4 calls notify-closed before launching the unblocked children" {
  local l4 notify launch
  l4="$(epic_step 4)"
  notify="$(grep -nF 'scripts/epic-dispatch.sh notify-closed' <<<"$l4" | cut -d: -f1)"
  launch="$(grep -nF '起動条件を満たす子を件数によらず `launch`' <<<"$l4" | cut -d: -f1)"
  [ -n "$notify" ] && [ -n "$launch" ]
  [ "$notify" -lt "$launch" ]
  grep -qF '`launch` が失敗しても完了を促し損ねないよう' <<<"$l4"
}

# --- 同時に動く子の上限（epic-loop.md） ---
# spec: dev-workflow-develop（epic-dispatch.sh は同時に枠を使う子の上限を環境変数か物理メモリから決める /
# 親は枠が空いたら後回しの子を起動し、サブエージェント方式でも同じ上限を当てる）

# epic-loop.md の「同時に動く子の上限」の段落
limit_para() {
  run_section | awk '/^\*\*同時に動く子の上限\*\*/ { reading=1; print; next } /^子の起動時/ { reading=0 } reading'
}
# epic-subagent.md の「サブエージェント方式」の段落
subagent_para() { cat "$PLUGIN_DIR/skills/develop/references/epic-subagent.md"; }
worker_slots() { cat "$PLUGIN_DIR/skills/develop/references/epic-worker-slots.md"; }

@test "skill: the limit paragraph names the variable, default formula and invalid values" {
  p="$(limit_para)"
  [ -n "$p" ]
  printf '%s\n' "$p" | grep -qF '`EPIC_DISPATCH_MAX_PARALLEL`'
  printf '%s\n' "$p" | grep -qF '物理メモリ GiB ÷ 4 の切り捨て（最小 1、読めなければ 2）'
  printf '%s\n' "$p" | grep -qF '`scripts/epic-dispatch.sh max-parallel`'
  printf '%s\n' "$p" | grep -qF '1 以上の整数（空・0・数字以外なら `launch` は使い方を出して exit 1）'
}

@test "skill: the limit paragraph does not count done, closed and stopped children, and resumed children can go over on Orca" {
  p="$(limit_para)"
  printf '%s\n' "$p" | grep -qF '`done`・closed・主の返事待ちで止まった子を除いて数える'
  printf '%s\n' "$p" | grep -qF '主の返事待ちで全体を止めないため、動かない子に枠を使わない'
  printf '%s\n' "$p" | grep -qF '別セッションの子は親が止められず、戻ると一時超過する'
  printf '%s\n' "$p" | grep -qF 'W の再開は親が空き枠を見て行う'
}

@test "skill: Orca route steps 1 and 2 explain deferred children and keep them out of wait" {
  r="$(run_section)"
  l1="$(epic_step 1)"
  l2="$(epic_step 2)"
  printf '%s\n' "$l1" | grep -qF '`deferred <N>`'
  printf '%s\n' "$l1" | grep -qF '**同時に動く子の上限**'
  printf '%s\n' "$l2" | grep -qF '後回しの子は動いている子にも片付け待ちにも入れず'
  printf '%s\n' "$l2" | grep -qF '位置引数にも `--watch-done` にも渡さない'
}

@test "skill: Orca route steps 3, 4 and 8 launch the deferred children again" {
  epic_step 3 | grep -qF '後回しが残れば、2 に戻る前に起動条件を満たす子を最初と同じ `--note` で `launch` に渡し直す'
  epic_step 4 | grep -qF '後回しには同じ `--note` を付け'
  run_section | grep -E '^8\. ' | grep -Eq '後回しの子が残っていれば、(`references/epic-loop.md` の手順 )?2 に戻る前に依存の解けた開いた子'
}

@test "skill: Orca route reports to the owner when only deferred children are left" {
  l2="$(epic_step 2)"
  printf '%s\n' "$l2" | grep -qF '両集合が空で後回しが残る場合は'
  printf '%s\n' "$l2" | grep -qF '`max parallel ...` と理由つきの `deferred` を添えて報告する'
}

@test "skill: a relaunched parent learns the deferred children from launch, nothing is stored" {
  epic_step 7 | grep -qF '後回しの子は保存せず、起動条件を満たす開いた子を `launch` した出力の `deferred` で復元する'
}

@test "skill: the subagent route caps the total of W across children with max-parallel" {
  p="$(worker_slots)"
  printf '%s\n' "$p" | grep -qF '`scripts/epic-dispatch.sh max-parallel` を 1 回呼んでその値を上限にし'
  printf '%s\n' "$p" | grep -qF 'エピックの全部の子をまたいで、枠を使っている W の総数をその上限までに抑える'
  printf '%s\n' "$p" | grep -qF '担う change のループが終わる（PR がマージされる・記録先が閉じる）か、主の返事待ちで保留に入るまで 1 枠を使う'
  printf '%s\n' "$p" | grep -qF '新しい子の最初の W を起こす前・同じ子の中で別の change の W を起こす前・保留から戻る W を再開する前に'
  printf '%s\n' "$p" | grep -qF '保留から戻る W の再開 → 同じ子の中の別の change の W → 依存の解けた新しい子の最初の W の順'
}

@test "skill: the subagent route does not resume a W back from hold until a slot frees" {
  p="$(worker_slots)"
  printf '%s\n' "$p" | grep -qF '0 なら起こさず再開もせずに待ちに回す'
  printf '%s\n' "$p" | grep -qF '空き枠が 0 なので A は待ちに回し'
  printf '%s\n' "$p" | grep -qF '本体が `needs-approval` を付けて主の返事を待つ場面（W の停止・G の保留のどちらも）'
  printf '%s\n' "$p" | grep -qF 'コンテキスト上限で手渡した後任の W は前任の枠を引き継ぐ'
}

@test "skill: each W per change inside one child uses its own slot" {
  printf '%s\n' "$(worker_slots)" | grep -qF 'change ごとに W を並列に起こすときは、その W ごとに 1 枠を使う'
  grep -qF '（エピックの子は `references/epic-worker-slots.md` の枠に従う）' "$SKILL"
}

# --- wait --resolve: 通す返事を起動し直すかを表で決める ---
# spec: dev-workflow-develop（wait --resolve は通す返事を送る前に起動し直すかを表で決める）

MAIN_UUID=aaaaaaaa-1111-4111-8111-111111111111

# 子 11 のトランスクリプトを置く（<何分前の最後のリクエスト> <会話量> [compact 1] [ファイル名] [固定 timestamp]）
put_transcript() {
  local ago="$1" ctx="$2" compact="${3-0}" name="${4-s1}" fixed_ts="${5-}"
  local p="$BATS_TEST_TMPDIR/work/issue-11" dir ts
  dir="$BATS_TEST_TMPDIR/projects/$(printf '%s' "$p" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$dir"
  ts="$fixed_ts"
  if [ -z "$ts" ]; then
    ts="$(python3 -c "import datetime,sys;print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(minutes=$ago)).strftime('%Y-%m-%dT%H:%M:%S.000Z'))")"
  fi
  {
    printf '{"type":"assistant","entrypoint":"cli","uuid":"%s","timestamp":"%s","message":{"content":"q","usage":{"input_tokens":%s,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}\n' "$MAIN_UUID" "$ts" "$ctx"
    printf '{"type":"system","subtype":"turn_duration","timestamp":"%s"}\n' "$ts"
    [ "$compact" = 1 ] && printf '{"type":"system","subtype":"compact_boundary","timestamp":"%s"}\n' "$ts"
  } > "$dir/$name.jsonl"
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
}

resolve_pass() {
  # 1 テスト内でもケースごとに、ポーリング回数・送信内容・判断記録を分離する。
  # gh_seq は返り値だけを置き、呼び出し回数を戻さない。
  export STUB_CFG
  STUB_CFG="$(mktemp -d "$BATS_TEST_TMPDIR/resolve.XXXXXX")"
  printf '%s\n' '/work/parent' > "$STUB_CFG/toplevel"
  : > "$STUB_LOG"
  resolve_ready
  # 起動し直しの判定は本体の会話ログを記録の stop_uuid（put_transcript のログの uuid）で決める
  put_record 11 status=waiting stop=stopped stop_uuid=$MAIN_UUID
  judge_says judge_out 通す 範囲の内側 推奨どおり進めてよい
  # 子の判断の既定の subagent-context.sh は plugin のものを使う
}

@test "wait --resolve relaunch: 60+ minutes, no compaction, N >= 150000 relaunches the child" {
  resolve_pass
  put_transcript 90 160000
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls '^orca terminal create')" -eq 1 ]
  [ "$(calls '^orca terminal send')" -ge 1 ]
  starts_with "$(cat "$STUB_CFG/sent_term-11")" "/develop #11 "
  [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 範囲の内側 発言 $MAIN_UUID $STOP_URL" ]
}

@test "wait --resolve relaunch: under 60 minutes sends as is" {
  resolve_pass
  put_transcript 30 149999
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = "親エピック #400 の判断（主の承認ではない）: 推奨どおり進めてよい" ]
}

@test "wait --resolve relaunch: 60+ minutes with N under 150000 relaunches the child" {
  resolve_pass
  put_transcript 90 100000
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls '^orca terminal create')" -eq 1 ]
  starts_with "$(cat "$STUB_CFG/sent_term-11")" "/develop #11 "
}

@test "wait --resolve relaunch: 60+ minutes with compaction during the wait relaunches the child" {
  resolve_pass
  put_transcript 90 160000 1
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls '^orca terminal create')" -eq 1 ]
  starts_with "$(cat "$STUB_CFG/sent_term-11")" "/develop #11 "
}

# 子 11 の置き場に別の会話ログを足す（<ファイル名> <entrypoint> <何分前> <uuid>）
put_other_log() {
  local name="$1" entry="$2" ago="$3" uid="$4"
  local dir="$BATS_TEST_TMPDIR/projects/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$dir"
  python3 - "$dir/$name.jsonl" "$entry" "$ago" "$uid" <<'PYCODE'
import datetime, json, sys
p, entry, ago, uid = sys.argv[1:]
t = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=int(ago))).strftime('%Y-%m-%dT%H:%M:%S.000Z')
row = dict(type='assistant', entrypoint=entry, uuid=uid, timestamp=t,
           message=dict(content='q', usage=dict(input_tokens=160000, cache_creation_input_tokens=0, cache_read_input_tokens=0)))
open(p, 'w').write(json.dumps(row) + '\n')
PYCODE
}

resolve_relaunch_count() {
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "$output"; cat "$BATS_TEST_TMPDIR/stderr"; return 1; }
  calls '^orca terminal create'
}

@test "wait --resolve relaunch: no transcript sends as is" {
  resolve_pass
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  [ "$(resolve_relaunch_count)" -eq 0 ]
  [ -e "$STUB_CFG/sent_term-a-11" ]
}

@test "wait --resolve relaunch: transcripts tied on the last activity send as is" {
  resolve_pass
  put_transcript 90 160000 0 s1
  cp "$CLAUDE_PROJECTS_DIR"/*/s1.jsonl "$(dirname "$(ls "$CLAUDE_PROJECTS_DIR"/*/s1.jsonl)")/s2.jsonl"
  [ "$(resolve_relaunch_count)" -eq 0 ]
  [ -e "$STUB_CFG/sent_term-a-11" ]
}

@test "wait --resolve relaunch: only a past cli session without the stop_uuid sends as is" {
  resolve_pass
  put_other_log past cli 90 bbbbbbbb-1111-4111-8111-111111111111
  [ "$(resolve_relaunch_count)" -eq 0 ]
  [ -e "$STUB_CFG/sent_term-a-11" ]
}

@test "wait --resolve relaunch: an empty stop_uuid decides no main transcript (one past cli log included)" {
  put_transcript 90 160000
  dir="$(dirname "$(ls "$CLAUDE_PROJECTS_DIR"/*/s1.jsonl)")"
  run python3 "${SCRIPT%/*}/child-log-read.py" --main-log "$dir" ""
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run python3 "${SCRIPT%/*}/child-log-read.py" --main-log "$dir" "$MAIN_UUID"
  [ "$status" -eq 0 ]
  [ "$output" = "$dir/s1.jsonl" ]
}

@test "wait --resolve relaunch: an sdk-py log beside the main log still relaunches" {
  resolve_pass
  put_transcript 90 160000
  put_other_log sdk sdk-py 1 cccccccc-1111-4111-8111-111111111111
  [ "$(resolve_relaunch_count)" -eq 1 ]
}

@test "wait --resolve relaunch: an older cli session beside the main log still relaunches" {
  resolve_pass
  put_transcript 90 160000
  put_other_log past cli 600 dddddddd-1111-4111-8111-111111111111
  [ "$(resolve_relaunch_count)" -eq 1 ]
}

@test "wait --resolve relaunch: the idle threshold can be overridden and a bad value is refused" {
  resolve_pass
  put_transcript 30 149999
  EPIC_DISPATCH_RELAUNCH_IDLE_SEC=60 run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 1 ]
  for val in 1h 150k ''; do
    resolve_pass
    : > "$STUB_LOG"
    EPIC_DISPATCH_RELAUNCH_IDLE_SEC="$val" run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
    [ "$status" -eq 1 ]
    grep -qF EPIC_DISPATCH_RELAUNCH_IDLE_SEC "$BATS_TEST_TMPDIR/stderr"
    grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
    [ "$(calls '^orca terminal')" -eq 0 ]
  done
}

@test "wait --resolve relaunch: EPIC_DISPATCH_RELAUNCH_MIN_TOKENS is not read" {
  resolve_pass
  put_transcript 90 100000
  EPIC_DISPATCH_RELAUNCH_MIN_TOKENS=150k run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls '^orca terminal create')" -eq 1 ]
  starts_with "$(cat "$STUB_CFG/sent_term-11")" "/develop #11 "
}

# --- pending-owner ---
# spec: dev-workflow-develop（起動し直した親は主の返事待ちの子を主に出し直す）

@test "pending-owner: only a child whose record is still stopped-seen is pending, and nothing is written" {
  make_stub orca
  set_current 400
  put_record 11 stop=stopped-seen
  put_record 12 stop=resumed
  put_record 13 stop=stopped
  put_record 14 stop=stopped-seen parent_worktree=/work/other
  put_record 15 stop=stopped-seen
  printf '{\n' >| "$(rec_of 1122 15)"
  put_record 16 stop=stopped-seen
  put_record 16 stop=stopped-seen epic=oratta/claude-harness#900
  before="$(cd "$EPIC_STATE_ROOT" && find . | sort && cat ./*/*.json)"
  run dispatch pending-owner 11 12 13 14 15 16 17
  [ "$status" -eq 0 ]
  [ "$output" = "pending 11" ]
  [ "$(calls '^orca ')" -eq 0 ]
  [ "$(cd "$EPIC_STATE_ROOT" && find . | sort && cat ./*/*.json)" = "$before" ]
}

@test "pending-owner: a child whose log moved past the stop is not pending, and the others print the uuid" {
  make_stub orca
  set_current 400
  old="$(jq -rn '(now - 900) | floor | todate')"
  newer="$(jq -rn '(now - 300) | floor | todate')"
  put_record 11 stop=stopped-seen stop_uuid=d1
  put_chat 11 s1 "$(chat_line assistant "$old" 'どちらに' '{"uuid":"d1"}')" "$(chat_line assistant "$newer" '進めます' '{"uuid":"d1b"}')"
  put_record 12 stop=stopped-seen stop_uuid=d2
  put_chat 12 s1 "$(chat_line assistant "$old" 'どちらに' '{"uuid":"d2"}')"
  put_record 13 stop=stopped-seen stop_uuid=d3
  put_record 14 stop=stopped-seen stop_uuid=d4
  put_chat 14 s1 "$(chat_line assistant "$old" 'どちらに' '{"uuid":"d4"}')" "$(chat_line user "$newer" 'こちらで' '{"uuid":"i4"}')"
  before="$(cd "$EPIC_STATE_ROOT" && find . | sort && cat ./*/*.json)"
  run dispatch pending-owner 11 12 13 14
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "$(printf 'pending 12 d2\npending 13 d3')" ]
  [ "$(cd "$EPIC_STATE_ROOT" && find . | sort && cat ./*/*.json)" = "$before" ]
}

@test "pending-owner: a done child is not pending even when its stop is still stopped-seen (#1828)" {
  make_stub orca
  set_current 400
  put_record 11 stop=stopped-seen status=done
  put_record 12 stop=stopped-seen
  before="$(cd "$EPIC_STATE_ROOT" && find . | sort && cat ./*/*.json)"
  run dispatch pending-owner 11 12
  [ "$status" -eq 0 ]
  [ "$output" = "pending 12" ]
  [ "$(cd "$EPIC_STATE_ROOT" && find . | sort && cat ./*/*.json)" = "$before" ]
}

@test "pending-owner: an Orca stopped-seen mark alone is not pending" {
  make_stub orca
  set_current 400
  set_list list_json "$(wt_entry 11 in-review repo-a::/work/parent repo-a false epic-stopped-seen)"
  put_record 11
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "pending-owner: no children or no worktree is an error" {
  make_stub orca
  run dispatch pending-owner
  [ "$status" -eq 1 ]
  put_record 11 stop=stopped-seen
  : >| "$STUB_CFG/toplevel"
  run dispatch pending-owner 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "skill: Orca route steps 3 and 4 relaunch the deferred children with the same --note" {
  r="$(run_section)"
  epic_step 3 | grep -qF '起動条件を満たす子を最初と同じ `--note` で `launch` に渡し直す'
  epic_step 4 | grep -qF '後回しには同じ `--note` を付け'
}

@test "skill: Orca route step 4 relaunches the deferred children after a close other than completed too" {
  epic_step 4 | grep -qF '後回しが残れば見送った子の後続を除いて手順 3 と同じに渡す'
}

@test "skill: Orca route steps 3, 4 and 7 report when only deferred children are left" {
  local step
  for step in 3 4 7; do
    epic_step "$step" | grep -qF '**clear の扱い**' || return 1
  done
  run_section | grep '^\*\*clear の扱い\*\*' | grep -qF '後回し・承認待ちだけが残るときの報告は手順 2'
}

@test "skill: Orca route step 2 leaves deferred children out of the done-watch set by definition" {
  epic_step 2 | grep -qF '片付け待ちは `launch` に渡して `deferred` 以外を返したことのある子（閉じた子も）から'
}

@test "skill: the limit paragraph says Linux MemTotal can give one step lower" {
  printf '%s\n' "$(limit_para)" | grep -qF 'Linux の `MemTotal` は少なめで、4 の倍数ちょうどの機は 1 段下がる（16 GiB で 3）'
}

@test "skill: the subagent route stops on a bad max-parallel setting" {
  printf '%s\n' "$(worker_slots)" | grep -qF '（exit 1 なら stderr を添えて設定の誤りとして報告して止まる）'
}

# --- adopt ---
# spec: dev-workflow-epic-state（adopt は記録の無い Orca の子を記録に取り込む）

@test "adopt: a stopped-seen Orca child of this parent becomes a record" {
  make_stub orca
  set_current 1122
  set_list list_json "$(wt_entry 11 '' 'repo-a::/work/parent' repo-a false epic-stopped-seen)"
  run dispatch adopt 1122 11
  [ "$status" -eq 0 ]
  [ "$output" = "adopted 11" ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(rec_get 11 status)" = running ]
  [ "$(rec_get 11 worktree)" = "$BATS_TEST_TMPDIR/work/issue-11" ]
  [ "$(rec_get 11 branch)" = oratta/issue-11 ]
  [ "$(rec_get 11 parent_worktree)" = /work/parent ]
  [ "$(rec_get 11 launcher)" = orca ]
  [ "$(rec_get 11 base)" = main ]
  [ "$(rec_get 11 session)" = "" ]
  [ "$(rec_get 11 launch_failed)" = "" ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
}

@test "adopt: the board column and comment map to status and stop, EPIC_DISPATCH_BASE sets base" {
  make_stub orca
  set_current 1122
  set_list list_json "$(wt_entry 11 completed)" "$(wt_entry 12 in-review 'repo-a::/work/parent' repo-a false epic-stopped)" \
    "$(wt_entry 13 '' 'repo-a::/work/parent' repo-a false epic-resumed)"
  EPIC_DISPATCH_BASE=develop run dispatch adopt 1122 11 12 13
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'adopted 11\nadopted 12\nadopted 13')" ]
  [ "$(rec_get 11 status)/$(rec_get 11 stop)" = done/ ]
  [ "$(rec_get 12 status)/$(rec_get 12 stop)" = waiting/stopped ]
  [ "$(rec_get 13 status)/$(rec_get 13 stop)" = running/resumed ]
  [ "$(rec_get 11 base)" = develop ]
}

@test "adopt: a child with a record is skipped and the record is unchanged" {
  make_stub orca
  set_current 1122
  put_record 11 stop=stopped
  set_list list_json "$(wt_entry 11 completed)"
  before="$(cat "$(rec_of 1122 11)")"
  run dispatch adopt 1122 11
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11" ]
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ]
}

@test "max-parallel: an empty EPIC_STATE_ROOT does not stop it, which reads no record" {
  make_stub orca
  EPIC_STATE_ROOT= run dispatch max-parallel
  [ "$status" -eq 0 ]
  [ "$output" = 99 ]
}

@test "adopt: an unreadable record is failed state-unreadable and left as is" {
  make_stub orca
  set_current 1122
  set_list list_json "$(wt_entry 11 completed)"
  mkdir -p "$(dirname "$(rec_of 1122 11)")"
  printf '{\n' > "$(rec_of 1122 11)"
  run dispatch adopt 1122 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 state-unreadable" ]
  [ "$(cat "$(rec_of 1122 11)")" = "{" ]
  grep -qF "$(rec_of 1122 11)" "$BATS_TEST_TMPDIR/stderr"
}

@test "adopt: another repoId is none and without jq it prints nothing and exits 1" {
  make_stub orca
  set_current 1122
  set_list list_json "$(wt_entry 15 '' 'repo-a::/work/parent' repo-b)"
  run dispatch adopt 1122 15
  [ "$status" -eq 0 ]
  [ "$output" = "none 15" ]
  run dispatch_nojq adopt 1122 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "adopt: no match, another parent and archived worktrees are none, two matches are failed ambiguous" {
  make_stub orca
  set_current 1122
  set_list list_json "$(wt_entry 12 '' 'repo-a::/work/other')" "$(wt_entry 13 '' 'repo-a::/work/parent' repo-a true)" \
    "$(wt_entry 14)" "$(wt_entry 14)"
  run dispatch adopt 1122 11 12 13 14
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'none 11\nnone 12\nnone 13\nfailed 14 ambiguous')" ]
  [ ! -e "$EPIC_STATE_ROOT/oratta.claude-harness-1122" ]
}

@test "adopt: without orca, outside Orca, an unreadable list or an unreadable origin prints nothing and exits 1" {
  run dispatch adopt 1122 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  make_stub orca
  set_list list_json "$(wt_entry 11)"
  echo 1 > "$STUB_CFG/current_exit"
  run dispatch adopt 1122 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  rm "$STUB_CFG/current_exit"
  echo 1 > "$STUB_CFG/list_exit"
  run dispatch adopt 1122 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  rm "$STUB_CFG/list_exit"
  echo https://gitlab.com/oratta/claude-harness > "$STUB_CFG/origin_url"
  run dispatch adopt 1122 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'cannot read the epic repository from origin' "$BATS_TEST_TMPDIR/stderr"
  [ ! -e "$EPIC_STATE_ROOT" ] || [ -z "$(find "$EPIC_STATE_ROOT" -type f)" ]
}

@test "adopt: a non-numeric epic or a bad child prints the usage" {
  make_stub orca
  run dispatch adopt x 11
  [ "$status" -eq 1 ]
  grep -q 'usage:' "$BATS_TEST_TMPDIR/stderr"
  run dispatch adopt 1122 '#11'
  [ "$status" -eq 1 ]
  grep -q 'usage:' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca')" -eq 0 ]
}

# --- clear ---
# spec: dev-workflow-epic-state（記録は片付けた子ごとに消し、エピックの完了時にディレクトリごと消す）

@test "clear: the state directory is removed, remaining children go to stderr, other epics stay" {
  put_record 11
  put_record 12 epic=oratta/claude-harness#900
  run dispatch clear 1122
  [ "$status" -eq 0 ]
  [ "$output" = "cleared 1122" ]
  [ ! -e "$EPIC_STATE_ROOT/oratta.claude-harness-1122" ]
  [ -f "$(rec_of 900 12)" ]
  grep -q 'oratta/claude-harness#11' "$BATS_TEST_TMPDIR/stderr"
}

@test "clear: a missing directory is none" {
  run dispatch clear 1122
  [ "$status" -eq 0 ]
  [ "$output" = "none 1122" ]
}

@test "clear: a non-numeric epic and an empty EPIC_STATE_ROOT remove nothing" {
  put_record 11
  run dispatch clear ../1122
  [ "$status" -eq 1 ]
  [ -f "$(rec_of 1122 11)" ]
  EPIC_STATE_ROOT= run dispatch clear 1122
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ -f "$(rec_of 1122 11)" ]
}

@test "clear: a relative EPIC_STATE_ROOT is resolved from the working directory" {
  mkdir -p "$BATS_TEST_TMPDIR/cwd/state/oratta.claude-harness-1122"
  touch "$BATS_TEST_TMPDIR/cwd/state/oratta.claude-harness-1122/oratta.claude-harness-11.json"
  cd "$BATS_TEST_TMPDIR/cwd"
  EPIC_STATE_ROOT=state run dispatch clear 1122
  [ "$status" -eq 0 ]
  [ "$output" = "cleared 1122" ]
  [ ! -e "$BATS_TEST_TMPDIR/cwd/state/oratta.claude-harness-1122" ]
  [ -d "$BATS_TEST_TMPDIR/cwd/state" ]
}

@test "clear: EPIC_STATE_ROOT of / or the home directory itself removes nothing" {
  EPIC_STATE_ROOT=/ run dispatch clear 1122
  [ "$status" -eq 1 ]
  grep -q 'refusing to clear' "$BATS_TEST_TMPDIR/stderr"
  [ -z "$output" ]
  mkdir -p "$BATS_TEST_TMPDIR/home/oratta.claude-harness-1122"
  HOME="$BATS_TEST_TMPDIR/home" EPIC_STATE_ROOT="$BATS_TEST_TMPDIR/home/" run dispatch clear 1122
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ -d "$BATS_TEST_TMPDIR/home/oratta.claude-harness-1122" ]
}

@test "clear: a symbolic link is not followed" {
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere" "$EPIC_STATE_ROOT"
  touch "$BATS_TEST_TMPDIR/elsewhere/keep.json"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$EPIC_STATE_ROOT/oratta.claude-harness-1122"
  run dispatch clear 1122
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ -L "$EPIC_STATE_ROOT/oratta.claude-harness-1122" ]
  [ -f "$BATS_TEST_TMPDIR/elsewhere/keep.json" ]
}

@test "clear: an origin that is not GitHub removes nothing" {
  put_record 11
  echo git@gitlab.com:oratta/claude-harness.git > "$STUB_CFG/origin_url"
  run dispatch clear 1122
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ -f "$(rec_of 1122 11)" ]
}

# --- skill: 状態の記録（adopt・clear・Orca の印は写し） ---
# spec: dev-workflow-develop（「epic.md の回し方は再開時に adopt を呼び、待ちを終えるときに clear を呼ぶ」。現行の所在は epic-loop.md）

@test "skill: step 7 calls adopt before reap, pending-owner and launch, and separates ambiguous from an empty exit 1" {
  p="$(epic_step 7)"
  a="${p%%epic-dispatch.sh adopt*}"
  [ "$a" != "$p" ]
  case "$a" in *'`reap`'*|*pending-owner*|*'`launch` を'*) false ;; esac
  printf '%s\n' "$p" | grep -qF '`failed <N> ambiguous`（exit 1 を含む）と `failed <N> state-unreadable` は子を残して進み'
  printf '%s\n' "$p" | grep -qF '子 #N の記録を取り込めなかった（ambiguous）'
  printf '%s\n' "$p" | grep -qF 'stdout が空の exit 1 は手順 6'
  printf '%s\n' "$p" | grep -qF '`failed <N> ambiguous`（exit 1 を含む）'
}

@test "skill: every place of steps 3, 4 and 7 that ends the wait without wait calls clear first" {
  local clear step
  clear="$(run_section | grep '^\*\*clear の扱い\*\*')"
  grep -qF '動いている子も片付け待ちの子も 0 件' <<<"$clear"
  grep -qF '`scripts/epic-dispatch.sh clear <エピック番号>` を 1 回実行して、待ちを終える' <<<"$clear"
  grep -qF '`cleared`・`none` は何もせず、exit 1 は stderr を添えて報告する' <<<"$clear"
  [ "$(grep -cF 'エピックが閉じるのは待たない' "$EPIC")" -eq 1 ]
  for step in 3 4 7; do
    epic_step "$step" | grep -qF '**clear の扱い**' || { echo "step $step" >&2; return 1; }
  done
}

@test "skill: the Orca marks are a copy of the state records and hand edits do not reach the parent" {
  p="$(run_section | grep -E '^\*\*子の状態の正本\*\*')"
  printf '%s\n' "$p" | grep -qF 'Orca の列とコメントは記録後の写し'
  printf '%s\n' "$p" | grep -qF '手で変えても `wait`・`reap`・`pending-owner` に効かない'
  ! section 'エピックの子が主の返事を待って止まるとき' "$EPIC_CHILD_STOP" | grep -qF -- '- **印**' || return 1
}

@test "skill: step 3 no longer names not-child and keeps state-unreadable without checking" {
  p="$(epic_step 3)"
  [ -n "$p" ]
  case "$p" in *not-child*) false ;; esac
  printf '%s\n' "$p" | grep -qF '子 #N のワークツリーを残した（state-unreadable）'
}

@test "skill: step 6 reports an empty exit 1 of launch and adopt, not of wait" {
  p="$(epic_step 6)"
  printf '%s\n' "$p" | grep -qF '`adopt` の stdout が空の exit 1'
  case "$p" in *'`--watch-done` か `--watch-stopped` を付けた `wait` が stdout に何も出さず'*) false ;; esac
}

@test "skill: the completion check confirms the state directory is cleared" {
  section 'エピックの扱い' "$EPIC" | awk '/^### 完了条件/{f=1; next} /^### /{f=0} f' | grep -qF '`clear` で消えていることを確かめる'
}

# ---- launch: エピックと別のリポジトリの子（cross-repo-children） ----

# 別のリポジトリ genetta-inc/flatmate の clone を置く（<clone の名前> [origin の URL]）。clone の origin を返すようにする
xclone() {
  local d="$BATS_TEST_TMPDIR/$1" url="${2-git@github.com:genetta-inc/flatmate.git}"
  mkdir -p "$d"
  printf '%s\n' "$url" > "$STUB_CFG/origin_for_$(printf '%s' "$d" | tr / _)"
  printf '%s' "$d"
}

# Orca のリポジトリ一覧を置く（引数は <id>=<path>）
set_repos() {
  local out="" kv
  for kv in "$@"; do out="$out${out:+,}{\"id\":\"${kv%%=*}\",\"path\":\"${kv#*=}\"}"; done
  printf '{"result":{"repos":[%s]}}\n' "$out" > "$STUB_CFG/repo_list_json"
}

# 子のリポジトリの gh api repos/<o>/<r> の応答（<push true|false> [default_branch]）
set_repoinfo() {
  if [ -n "${2-}" ]; then
    printf '{"permissions":{"push":%s},"default_branch":"%s"}\n' "$1" "$2" > "$STUB_CFG/repoinfo_genetta-inc_flatmate"
  else
    printf '{"permissions":{"push":%s}}\n' "$1" > "$STUB_CFG/repoinfo_genetta-inc_flatmate"
  fi
}

# 作られなかったことの確認（記録・create）
xnothing_made() {
  [ "$(calls '^orca worktree create ')" -eq 0 ]
  [ ! -e "$(rec_of 1122 genetta-inc/flatmate#1615)" ]
}

@test "launch: a child in another repository is made in the clone from EPIC_DISPATCH_CLONES" {
  make_stub orca
  c="$(xclone flat)"
  set_repos "repo-b=$c"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 0 ]
  [ "$output" = "launched genetta-inc/flatmate#1615" ]
  grep -qF -- "orca worktree create --repo id:repo-b --name issue-1615 --issue 1615 --base-branch origin/main --parent-worktree path:/work/parent --json" "$STUB_LOG"
  [ "$(rec_get genetta-inc/flatmate#1615 repo)" = genetta-inc/flatmate ]
  [ "$(rec_get genetta-inc/flatmate#1615 child)" = genetta-inc/flatmate#1615 ]
  [ "$(rec_get genetta-inc/flatmate#1615 number)" = 1615 ]
  [ "$(rec_get genetta-inc/flatmate#1615 base)" = main ]
  [ "$(rec_get genetta-inc/flatmate#1615 parent_worktree)" = /work/parent ]
  [ "$(rec_get genetta-inc/flatmate#1615 worktree)" = /work/issue-1615 ]
  grep -qF -- "git -C $c fetch origin main" "$STUB_LOG"
}

@test "launch: a clone registered in Orca is found when EPIC_DISPATCH_CLONES is empty" {
  make_stub orca
  c="$(xclone flat)"; o="$(xclone other git@github.com:someone/other.git)"
  set_repos "repo-o=$o" "repo-b=$c"
  run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 0 ]
  [ "$output" = "launched genetta-inc/flatmate#1615" ]
  grep -qF -- "orca worktree create --repo id:repo-b " "$STUB_LOG"
}

@test "launch: EPIC_DISPATCH_CLONES wins over Orca, and an item whose path is not absolute is ignored with a message" {
  make_stub orca
  c="$(xclone flat)"; c2="$(xclone flat2)"
  set_repos "repo-b=$c" "repo-c=$c2"
  EPIC_DISPATCH_CLONES="Genetta-Inc/Flatmate=$c2;genetta-inc/flatmate=relative/path" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 0 ]
  grep -qF -- "orca worktree create --repo id:repo-c " "$STUB_LOG"
  grep -qF 'not absolute' "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: no clone found is failed no-clone with the way to tell where it is, and nothing is made" {
  make_stub orca
  run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 1 ]
  [ "$output" = "failed genetta-inc/flatmate#1615 no-clone" ]
  grep -qF "EPIC_DISPATCH_CLONES='genetta-inc/flatmate=" "$BATS_TEST_TMPDIR/stderr"
  grep -qF "git clone git@github.com:genetta-inc/flatmate.git" "$BATS_TEST_TMPDIR/stderr"
  xnothing_made
}

@test "launch: a clone whose origin is another repository is not used" {
  make_stub orca
  c="$(xclone flat git@github.com:someone/fork.git)"
  set_repos "repo-b=$c"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 1 ]
  [ "$output" = "failed genetta-inc/flatmate#1615 no-clone" ]
  xnothing_made
}

@test "launch: two clones in the same stage are failed ambiguous-clone with the candidates" {
  make_stub orca
  c="$(xclone flat)"; c2="$(xclone flat2 https://github.com/genetta-inc/flatmate)"
  set_repos "repo-b=$c" "repo-c=$c2"
  run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 1 ]
  [ "$output" = "failed genetta-inc/flatmate#1615 ambiguous-clone" ]
  grep -qF "$c" "$BATS_TEST_TMPDIR/stderr"
  grep -qF "$c2" "$BATS_TEST_TMPDIR/stderr"
  xnothing_made
}

@test "launch: an already launched child in another repository is skipped without looking for a clone" {
  make_stub orca
  put_record 1615 repo=genetta-inc/flatmate child=genetta-inc/flatmate#1615 stop=stopped
  run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 0 ]
  [ "$output" = "skipped genetta-inc/flatmate#1615" ]
  # git -C は、起動済みの子の触ったファイルを読む差分の 1 回だけ（clone 探しの remote get-url も fetch も無い）
  [ "$(calls '^git -C [^ ]* -c core\.quotePath=false diff --name-only ')" -eq 1 ]
  [ "$(calls '^git -C ')" -eq 1 ]
  [ "$(calls '^orca repo list')" -eq 0 ]
  [ "$(calls '^gh api repos/genetta-inc/flatmate$')" -eq 0 ]
}

@test "launch: a clone Orca does not know is failed not-in-orca without a record or a slot" {
  make_stub orca
  c="$(xclone flat)"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 1 ]
  [ "$output" = "failed genetta-inc/flatmate#1615 not-in-orca" ]
  grep -qF 'orca repo add' "$BATS_TEST_TMPDIR/stderr"
  xnothing_made
}

@test "launch: no push permission is failed no-push before anything is made" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"; set_repoinfo false develop
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 1 ]
  [ "$output" = "failed genetta-inc/flatmate#1615 no-push" ]
  grep -qF 'genetta-inc/flatmate' "$BATS_TEST_TMPDIR/stderr"
  grep -qF 'stub-user' "$BATS_TEST_TMPDIR/stderr"
  xnothing_made
}

@test "launch: an unreadable permission is failed permission-lookup-failed" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  echo 1 > "$STUB_CFG/repoinfo_exit"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 1 ]
  [ "$output" = "failed genetta-inc/flatmate#1615 permission-lookup-failed" ]
  xnothing_made
}

@test "launch: a response without permissions is permission-lookup-failed, not base-lookup-failed" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  echo '{"default_branch":"develop"}' > "$STUB_CFG/repoinfo_genetta-inc_flatmate"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$output" = "failed genetta-inc/flatmate#1615 permission-lookup-failed" ]
}

@test "launch: no default_branch in the response is failed base-lookup-failed without a record or a slot" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"; set_repoinfo true
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 1 ]
  [ "$output" = "failed genetta-inc/flatmate#1615 base-lookup-failed" ]
  xnothing_made
}

@test "launch: --base does not hide a missing default_branch (base-lookup-failed)" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"; set_repoinfo true
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch --base staging 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 1 ]
  [ "$output" = "failed genetta-inc/flatmate#1615 base-lookup-failed" ]
  xnothing_made
}

@test "launch: the base is the default branch of the child's repository, or --base" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"; set_repoinfo true develop
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$output" = "launched genetta-inc/flatmate#1615" ]
  grep -qF -- "git -C $c fetch origin develop" "$STUB_LOG"
  grep -qF -- "--base-branch origin/develop " "$STUB_LOG"
  [ "$(rec_get genetta-inc/flatmate#1615 base)" = develop ]
  rm -f "$(rec_of 1122 genetta-inc/flatmate#1615)"
  : > "$STUB_LOG"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch --base staging 1122 genetta-inc/flatmate#1615
  [ "$output" = "launched genetta-inc/flatmate#1615" ]
  grep -qF -- "--base-branch origin/staging " "$STUB_LOG"
  [ "$(rec_get genetta-inc/flatmate#1615 base)" = staging ]
}

@test "launch: a failing fetch in the child's clone removes the record and does not create" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  echo 1 > "$STUB_CFG/cfetch_exit"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 1 ]
  [ "$output" = "failed genetta-inc/flatmate#1615" ]
  xnothing_made
}

@test "launch: only children in another repository do not fetch the parent's clone but still bind the epic" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch --base develop 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 0 ]
  [ "$(calls '^git fetch origin')" -eq 0 ]
  [ "$(calls '^orca worktree set --worktree path:/work/parent --issue 1122')" -eq 1 ]
}

@test "launch: a same-repository child reads no permission and still fetches the parent's clone" {
  make_stub orca
  run dispatch launch 1122 11
  [ "$output" = "launched 11" ]
  [ "$(calls '^gh api repos/[^/]*/[^/]*$')" -eq 0 ]
  [ "$(calls '^git fetch origin main')" -eq 1 ]
}

@test "launch: a child in another repository takes a slot and is deferred when none is free" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 1122 genetta-inc/flatmate#1615 genetta-inc/flatmate#1616
  [ "$output" = "$(printf 'launched genetta-inc/flatmate#1615\ndeferred genetta-inc/flatmate#1616')" ]
  [ "$(calls '^orca worktree create ')" -eq 1 ]
  [ "$(calls '^gh api repos/genetta-inc/flatmate$')" -eq 1 ]
}

@test "launch: a record with an empty worktree in another repository is overwritten without a second slot" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  put_record 1615 repo=genetta-inc/flatmate child=genetta-inc/flatmate#1615 worktree=
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" EPIC_DISPATCH_MAX_PARALLEL=1 run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$output" = "launched genetta-inc/flatmate#1615" ]
  [ "$(rec_get genetta-inc/flatmate#1615 worktree)" = /work/issue-1615 ]
}

@test "launch: an Orca worktree of the child's repository for the same issue is skipped" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  set_list list_json "$(wt_entry 1615 in-progress 'repo-a::/work/parent' repo-b)"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$output" = "skipped genetta-inc/flatmate#1615" ]
  [ "$(calls '^orca worktree create ')" -eq 0 ]
}

@test "launch: a child in another repository gets the epic repository in the command, the first input and the note" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch --note 範囲を守る 1122 genetta-inc/flatmate#1615
  [ "$output" = "launched genetta-inc/flatmate#1615" ]
  case "$(cat "$STUB_CFG/tcmd_1615")" in "EPIC_DISPATCH_PARENT_EPIC=oratta/claude-harness#1122 "*) ;; *) false ;; esac
  case "$(cat "$STUB_CFG/sent_term-1615")" in "/develop genetta-inc/flatmate#1615 （エピック #1122 の子。エピックのリポジトリ oratta/claude-harness。親ワークツリー "*) ;; *) cat "$STUB_CFG/sent_term-1615"; false ;; esac
  grep -qF -- "gh issue comment 1615 -R genetta-inc/flatmate --body" "$STUB_LOG"
  case "$(cat "$STUB_CFG/comment_1615")" in "親エピックからの注意書き: oratta/claude-harness#1122"*) ;; *) false ;; esac
}

@test "launch: a failing note for a child in another repository prints a repost command with -R" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  echo 1 > "$STUB_CFG/comment_exit_1615"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch --note メモ 1122 genetta-inc/flatmate#1615
  [ "$output" = "launched genetta-inc/flatmate#1615" ]
  grep -qF "gh issue comment 1615 -R genetta-inc/flatmate --body" "$BATS_TEST_TMPDIR/stderr"
}

@test "launch: a same-repository child keeps the old command, first input and note" {
  make_stub orca
  run dispatch launch --note 範囲を守る 1122 11
  [ "$output" = "launched 11" ]
  case "$(cat "$STUB_CFG/tcmd_11")" in "EPIC_DISPATCH_PARENT_EPIC=1122 "*) ;; *) false ;; esac
  [ "$(cat "$STUB_CFG/sent_term-11")" = "/develop #11 （エピック #1122 の子。親ワークツリー /work/parent から Orca で起動） 範囲を守る" ] || { cat "$STUB_CFG/sent_term-11"; false; }
  grep -qF -- "gh issue comment 11 --body" "$STUB_LOG"
  case "$(cat "$STUB_CFG/comment_11")" in "親エピックからの注意書き: #1122"*) ;; *) false ;; esac
}

@test "launch: two repositories whose names differ only in / and - each use their own clone and Orca repository" {
  make_stub orca
  c1="$(xclone abc1 git@github.com:a/b-c.git)"; c2="$(xclone abc2 git@github.com:a-b/c.git)"
  set_repos "repo-1=$c1" "repo-2=$c2"
  EPIC_DISPATCH_CLONES="a/b-c=$c1;a-b/c=$c2" run dispatch launch 1122 a/b-c#1615 a-b/c#1616
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "$(printf 'launched a/b-c#1615\nlaunched a-b/c#1616')" ]
  grep -qF -- "orca worktree create --repo id:repo-1 --name issue-1615 " "$STUB_LOG"
  grep -qF -- "orca worktree create --repo id:repo-2 --name issue-1616 " "$STUB_LOG"
  grep -qF -- "git -C $c2 fetch origin main" "$STUB_LOG"
  grep -qF -- "gh api repos/a-b/c" "$STUB_LOG"
}

@test "launch: a same-repository child after a child in another repository gets the epic number alone in the command" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  case "$(cat "$STUB_CFG/tcmd_1615")" in "EPIC_DISPATCH_PARENT_EPIC=oratta/claude-harness#1122 "*) ;; *) false ;; esac
  case "$(cat "$STUB_CFG/tcmd_11")" in "EPIC_DISPATCH_PARENT_EPIC=1122 "*) ;; *) cat "$STUB_CFG/tcmd_11"; false ;; esac
}

@test "launch: a record for another repository never makes launch print other-repo" {
  make_stub orca
  c="$(xclone flat)"; set_repos "repo-b=$c"
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  case "$output" in *other-repo*) false ;; *) true ;; esac
}

@test "reply: a child in another repository gets the epic repository in the header" {
  make_stub orca
  set_current 1122
  put_record 1615 repo=genetta-inc/flatmate child=genetta-inc/flatmate#1615 stop=stopped
  set_terms 1615 term-x-1615
  run dispatch reply --as parent 1122 genetta-inc/flatmate#1615 続けてよい
  [ "$output" = "sent genetta-inc/flatmate#1615" ]
  [ "$(cat "$STUB_CFG/sent_term-x-1615")" = "親エピック #1122（oratta/claude-harness）の判断（主の承認ではない）: 続けてよい" ]
  run dispatch reply --as owner 1122 genetta-inc/flatmate#1615 'A で'
  [ "$(cat "$STUB_CFG/sent_term-x-1615")" = "主の返事（親エピック #1122（oratta/claude-harness）経由）: A で" ]
}

@test "reply --relaunch: a child in another repository is started with the epic repository" {
  make_stub orca
  set_current 1122
  put_record 1615 repo=genetta-inc/flatmate child=genetta-inc/flatmate#1615 stop=stopped
  run dispatch reply --relaunch --as parent 1122 genetta-inc/flatmate#1615 続けてよい
  [ "$output" = "relaunched genetta-inc/flatmate#1615" ]
  case "$(cat "$STUB_CFG/tcmd_1615")" in "EPIC_DISPATCH_PARENT_EPIC=oratta/claude-harness#1122 "*) ;; *) false ;; esac
  [ "$(cat "$STUB_CFG/sent_term-1615")" = "/develop genetta-inc/flatmate#1615 （エピック #1122 の子。エピックのリポジトリ oratta/claude-harness。返事を受けて起動し直し） 親エピック #1122（oratta/claude-harness）の判断（主の承認ではない）: 続けてよい" ] || { cat "$STUB_CFG/sent_term-1615"; false; }
}

@test "reply --relaunch: a same-repository child keeps the old instruction" {
  make_stub orca
  set_current 1122
  put_record 11 stop=stopped
  run dispatch reply --relaunch --as parent 1122 11 続けてよい
  [ "$output" = "relaunched 11" ] || { echo "output=$output"; false; }
  [ "$(cat "$STUB_CFG/sent_term-11")" = "/develop #11 （エピック #1122 の子。返事を受けて起動し直し） 親エピック #1122 の判断（主の承認ではない）: 続けてよい" ] || { cat "$STUB_CFG/sent_term-11"; false; }
}

@test "reply: a same-repository child keeps the old header" {
  reply_ready term-a-11
  run dispatch reply --as parent 400 11 続けてよい
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = "親エピック #400 の判断（主の承認ではない）: 続けてよい" ]
}

# ---- reap: エピックと別のリポジトリの子（cross-repo-children） ----

# 別のリポジトリの子 1615 の完了済みの記録（base は develop）。PR の無い子にするときは $1 に prless
xreap_ready() {
  make_stub orca
  put_record 1615 repo=genetta-inc/flatmate child=genetta-inc/flatmate#1615 status=done base=develop
  if [ "${1-}" = prless ]; then
    : > "$STUB_CFG/pr_out"
    gh_seq 1615 closed
  else
    echo aaa111 > "$STUB_CFG/pr_out"
  fi
}

@test "reap: a child in another repository asks gh -R for its merged PR and drops the branch in the child's clone" {
  xreap_ready
  echo aaa111 > "$STUB_CFG/branch_tip"
  echo /clone/flat/.git > "$STUB_CFG/commondir_out"
  run dispatch reap genetta-inc/flatmate#1615
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "reaped genetta-inc/flatmate#1615" ]
  grep -qF -- 'gh pr list -R genetta-inc/flatmate --head oratta/issue-1615 --state merged --json headRefOid' "$STUB_LOG"
  p="$BATS_TEST_TMPDIR/work/issue-1615"
  grep -qF -- "git -C $p rev-parse --path-format=absolute --git-common-dir" "$STUB_LOG"
  grep -qF -- 'git -C /clone/flat/.git update-ref -d refs/heads/oratta/issue-1615 aaa111' "$STUB_LOG"
  [ "$(calls '^git update-ref -d')" -eq 0 ]
  rm_line="$(first_line "^orca worktree rm --worktree path:$p\$")"
  cd_line="$(first_line 'rev-parse --path-format=absolute --git-common-dir')"
  [ -n "$rm_line" ] && [ -n "$cd_line" ] && [ "$cd_line" -lt "$rm_line" ]
}

@test "reap: a PR-less child in another repository reads the base of its own clone with git -C and the recorded base" {
  xreap_ready prless
  run dispatch reap genetta-inc/flatmate#1615
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$STUB_LOG"; false; }
  [ "$output" = "reaped genetta-inc/flatmate#1615" ]
  p="$BATS_TEST_TMPDIR/work/issue-1615"
  grep -qF -- 'gh pr list -R genetta-inc/flatmate --head oratta/issue-1615 --state all --json number' "$STUB_LOG"
  grep -qF -- 'gh pr list -R genetta-inc/flatmate --state merged --search aaa111' "$STUB_LOG"
  grep -qF -- "git -C $p ls-remote origin refs/heads/develop" "$STUB_LOG"
  grep -qF -- "git -C $p cat-file -e" "$STUB_LOG"
  [ "$(calls '^git ls-remote')" -eq 0 ]
  [ "$(calls '^git cat-file')" -eq 0 ]
}

@test "reap: a missing base tip is fetched in the child's worktree, not in the parent's clone" {
  xreap_ready prless
  echo 1 > "$STUB_CFG/catfile_exit_1"
  run dispatch reap genetta-inc/flatmate#1615
  [ "$output" = "reaped genetta-inc/flatmate#1615" ]
  p="$BATS_TEST_TMPDIR/work/issue-1615"
  grep -qF -- "git -C $p fetch origin develop" "$STUB_LOG"
  [ "$(calls '^git fetch')" -eq 0 ]
}

@test "reap: children of both repositories mixed keep their own base, -R and tip" {
  reap_prless_ready
  put_record 1615 repo=genetta-inc/flatmate child=genetta-inc/flatmate#1615 status=done base=develop
  gh_seq 1615 closed
  run dispatch reap 11 genetta-inc/flatmate#1615
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "$(printf 'reaped 11\nreaped genetta-inc/flatmate#1615')" ]
  grep -qF -- 'git ls-remote origin refs/heads/main' "$STUB_LOG"
  grep -qF -- 'ls-remote origin refs/heads/develop' "$STUB_LOG"
  [ "$(calls 'ls-remote')" -eq 2 ]
  grep -qF -- 'gh pr list --head oratta/issue-11 --state merged' "$STUB_LOG"
  grep -qF -- 'gh pr list -R genetta-inc/flatmate --head oratta/issue-1615 --state merged' "$STUB_LOG"
}

@test "reap: two children of the other repository with different bases read each base once" {
  xreap_ready prless
  put_record 1616 repo=genetta-inc/flatmate child=genetta-inc/flatmate#1616 status=done base=develop
  put_record 1617 repo=genetta-inc/flatmate child=genetta-inc/flatmate#1617 status=done base=staging
  gh_seq 1616 closed; gh_seq 1617 closed
  run dispatch reap genetta-inc/flatmate#1615 genetta-inc/flatmate#1616 genetta-inc/flatmate#1617
  [ "$status" -eq 0 ]
  [ "$(calls 'ls-remote origin refs/heads/develop')" -eq 1 ]
  [ "$(calls 'ls-remote origin refs/heads/staging')" -eq 1 ]
}

@test "reap: two repositories whose names differ only in / and - read the same base once each" {
  make_stub orca
  put_record 1615 repo=a/b-c child=a/b-c#1615 status=done base=main
  put_record 1616 repo=a-b/c child=a-b/c#1616 status=done base=main
  : > "$STUB_CFG/pr_out"
  gh_seq 1615 closed; gh_seq 1616 closed
  run dispatch reap a/b-c#1615 a-b/c#1616
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$(calls 'ls-remote origin refs/heads/main')" -eq 2 ]
  grep -qF -- "git -C $BATS_TEST_TMPDIR/work/issue-1616 ls-remote origin refs/heads/main" "$STUB_LOG"
}

@test "reap: an unreadable git common directory keeps the child of another repository as git-failed" {
  xreap_ready
  echo 1 > "$STUB_CFG/commondir_exit"
  run dispatch reap genetta-inc/flatmate#1615
  [ "$output" = "kept genetta-inc/flatmate#1615 git-failed" ]
  [ "$(calls '^orca worktree rm')" -eq 0 ]
}

# spec: dev-workflow-epic-state（起動部品は epic-launch-<名前>.sh の 1 本ずつで、同じサブコマンドと出力の契約を持つ）
# Orca の起動部品を直接呼ぶ（stderr は $BATS_TEST_TMPDIR/stderr）
part() { PATH="$STUB_BIN:/usr/bin:/bin" bash "$PLUGIN_DIR/scripts/epic-launch-orca.sh" "$@" 2>"$BATS_TEST_TMPDIR/stderr"; }

@test "launcher orca: an unknown subcommand and a wrong number of arguments exit 2 with the usage" {
  make_stub orca
  run part nosuch
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
  run part create /work/parent '' 5 main
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  run part available extra
  [ "$status" -eq 2 ]
  [ "$(calls '^orca')" -eq 0 ]
}

@test "launcher orca: create prints only the path and the branch, and omits --repo for an empty repo_id" {
  make_stub orca
  printf '%s\n' '{"result":{"worktree":{"path":"/work/issue-5","branch":"refs/heads/oratta/issue-5"}}}' > "$STUB_CFG/create_json_5"
  run part create /work/parent '' 5 main /work/parent
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c .)" -eq 1 ]
  [ "$(printf '%s' "$output" | jq -r '.path')" = /work/issue-5 ]
  [ "$(printf '%s' "$output" | jq -r '.branch')" = oratta/issue-5 ]
  grep -qF 'refs/heads/oratta/issue-5' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca worktree create')" -eq 1 ]
  [ "$(calls '--repo')" -eq 0 ]
  grep -qF -- '--base-branch origin/main --parent-worktree path:/work/parent --json' "$STUB_LOG"
}

@test "launcher orca: create with a repo_id passes --repo, and a missing path exits 2" {
  make_stub orca
  echo '{"ok":true}' > "$STUB_CFG/create_json_5"
  run part create /src/other repo-b 5 develop /work/parent
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  grep -qF -- 'orca worktree create --repo id:repo-b --name issue-5' "$STUB_LOG"
  touch "$STUB_CFG/create_fail_6"
  run part create /src/other repo-b 6 develop /work/parent
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "launcher orca: list reads the Orca marks as the record's words and drops archived worktrees" {
  make_stub orca
  printf '%s\n' '{"result":{"worktrees":[
    {"repoId":"repo-a","linkedIssue":5,"path":"/work/issue-5","branch":"refs/heads/oratta/issue-5","parentWorktreeId":"p1","workspaceStatus":"completed","comment":"epic-stopped"},
    {"repoId":"repo-a","linkedIssue":6,"path":"/work/issue-6","isArchived":true}]}}' > "$STUB_CFG/list_json"
  run part list
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c .)" -eq 1 ]
  [ "$(printf '%s' "$output" | jq -r '.issue')" = 5 ]
  [ "$(printf '%s' "$output" | jq -r '.status')" = done ]
  [ "$(printf '%s' "$output" | jq -r '.stop')" = stopped ]
  [ "$(printf '%s' "$output" | jq -r '.branch')" = oratta/issue-5 ]
  [ "$(printf '%s' "$output" | jq -r '.parent_id')" = p1 ]
  [ ! -s "$BATS_TEST_TMPDIR/stderr" ]
  echo '{"result":{}}' > "$STUB_CFG/list_json"
  run part list
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -qF 'orca worktree list --json is not readable' "$BATS_TEST_TMPDIR/stderr"
}

@test "launcher orca: repos prints each clone with no trailing slash" {
  make_stub orca
  echo '{"result":{"repos":[{"id":"r1","path":"/src/a/"},{"id":"r2","path":"/src/b"}]}}' > "$STUB_CFG/repo_list_json"
  run part repos
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.path' | tr '\n' ' ')" = "/src/a /src/b " ]
  echo 1 > "$STUB_CFG/repo_list_exit"
  run part repos
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "launcher orca: deliver reads the terminal list once and relaunches when there is no terminal" {
  make_stub orca
  run part deliver /work/issue-5 0 返事 cld 指示
  [ "$status" -eq 0 ]
  [ "$output" = "relaunched term-5" ]
  [ "$(calls '^orca terminal list')" -eq 1 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 1 ]
  [ "$(calls '^orca terminal wait')" -eq 1 ]
  [ "$(calls '^orca terminal send')" -eq 1 ]
  [ "$(cat "$STUB_CFG/sent_term-5")" = 指示 ]
}

@test "launcher orca: deliver with only a shell terminal fails as ambiguous-terminal without relaunch, and relaunches with relaunch 1" {
  make_stub orca
  echo '{"ok":true,"result":{"terminals":[{"handle":"sh-5","title":"Terminal 1"}]}}' > "$STUB_CFG/tlist_json_5"
  run part deliver /work/issue-5 0 返事 cld 指示
  [ "$status" -eq 1 ]
  [ "$output" = "failed ambiguous-terminal" ]
  [ "$(calls '^orca terminal list')" -eq 1 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  : > "$STUB_LOG"
  run part deliver /work/issue-5 1 返事 cld 指示
  [ "$status" -eq 0 ]
  [ "$output" = "relaunched term-5" ]
  [ "$(calls '^orca terminal list')" -eq 1 ]
  [ "$(grep -oE '^orca terminal (close|create|wait|send)' "$STUB_LOG" | tr '\n' ' ')" \
    = "orca terminal close orca terminal create orca terminal wait orca terminal send " ]
}

@test "launcher orca: deliver reads the screen once only for one unidentified terminal (#1598)" {
  make_stub orca
  echo '{"ok":true,"result":{"terminals":[{"handle":"s-5","title":"flatmate #2217 burn モード開発","agentIdentity":null}]}}' > "$STUB_CFG/tlist_json_5"
  orca_screen "$SESSION_FRAME"
  run part deliver /work/issue-5 0 返事 cld 指示
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "sent" ]
  [ "$(calls '^orca terminal list')" -eq 1 ]
  [ "$(calls '^orca terminal read --terminal s-5 --screen --json$')" -eq 1 ]
  [ "$(calls '^orca terminal read')" -eq 1 ]
  [ "$(grep -oE '^orca terminal (list|read|send|close|create|wait)' "$STUB_LOG" | tr '\n' ' ')" \
    = "orca terminal list orca terminal read orca terminal send " ]
  [ "$(cat "$STUB_CFG/sent_s-5")" = 返事 ]
  : > "$STUB_LOG"
  echo '{"ok":true,"result":{"terminals":[{"handle":"c-5","title":"x","agentIdentity":"claude"}]}}' > "$STUB_CFG/tlist_json_5"
  run part deliver /work/issue-5 0 返事 cld 指示
  [ "$status" -eq 0 ]; [ "$output" = "sent" ]
  [ "$(calls '^orca terminal read')" -eq 0 ]
  : > "$STUB_LOG"
  echo '{"ok":true,"result":{"terminals":[{"handle":"s-5","title":"a"},{"handle":"t-5","title":"b"}]}}' > "$STUB_CFG/tlist_json_5"
  run part deliver /work/issue-5 0 返事 cld 指示
  [ "$status" -eq 1 ]; [ "$output" = "failed ambiguous-terminal" ]
  [ "$(calls '^orca terminal read')" -eq 0 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
}

@test "launcher orca: mirror does nothing without orca" {
  run part mirror current done /tmp/rec.json
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$BATS_TEST_TMPDIR/stderr" ]
  [ ! -s "$STUB_LOG" ]
}

@test "launcher orca: close retries once after an incomplete close and names the child in stderr" {
  make_stub orca
  echo 1 > "$STUB_CFG/close_exit_1"
  run part close /work/issue-5 o/r#5
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  grep -qF 'terminal close was incomplete for #o/r#5; ' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca terminal close')" -eq 2 ]
  [ "$(calls '^orca terminal list')" -eq 1 ]
  echo 1 > "$STUB_CFG/close_exit"
  rm -f "$STUB_CFG/closecount"
  run part close /work/issue-5 5
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "launcher orca: here exits 0 without jq when orca worktree current --json succeeds" {
  make_stub orca
  local d="$BATS_TEST_TMPDIR/nojq"
  mkdir -p "$d"
  ln -sf "$(command -v bash)" "$d/bash"
  ln -sf "$(command -v cat)" "$d/cat"
  run env PATH="$STUB_BIN:$d" bash "$PLUGIN_DIR/scripts/epic-launch-orca.sh" here
  [ "$status" -eq 0 ]
  [ "$output" = '{"repo_id":"","worktree_id":""}' ]
  echo 1 > "$STUB_CFG/current_exit"
  run part here
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "launcher orca: remove tells a terminal sweep failure from other failures" {
  make_stub orca
  run part remove /work/issue-5
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  echo 1 > "$STUB_CFG/rm_exit"
  echo 'error: terminal sweep failed' > "$STUB_CFG/rm_err"
  run part remove /work/issue-5
  [ "$status" -eq 1 ]
  [ "$output" = rm-failed-terminal-sweep ]
  echo 'error: dirty' > "$STUB_CFG/rm_err"
  run part remove /work/issue-5
  [ "$output" = rm-failed ]
  [ "$(calls '--force')" -eq 0 ]
}

# orca が exit 0 で空・空白だけの stdout を返したら、空の一覧にせず読めないものとして exit 1 にする
@test "launcher orca: list and repos treat an empty or blank stdout as unreadable, and a real empty array as an empty list" {
  make_stub orca
  : > "$STUB_CFG/list_json"
  run part list
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -qF 'orca worktree list --json is not readable' "$BATS_TEST_TMPDIR/stderr"
  printf ' \n\n' > "$STUB_CFG/list_json"
  run part list
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  echo '{"result":{"worktrees":[]}}' > "$STUB_CFG/list_json"
  run part list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  : > "$STUB_CFG/repo_list_json"
  run part repos
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  printf ' \n' > "$STUB_CFG/repo_list_json"
  run part repos
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  echo '{"result":{"repos":[]}}' > "$STUB_CFG/repo_list_json"
  run part repos
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "launcher orca: launch and adopt after an empty worktree list make no record and no worktree" {
  make_stub orca
  : > "$STUB_CFG/list_json"
  run dispatch launch 1122 11
  [ "$status" -eq 1 ]
  grep -qF 'orca worktree list --json is not readable' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca worktree create')" -eq 0 ]
  [ ! -e "$(rec_of 1122 11)" ]
  set_current 1122
  run dispatch adopt 1122 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -qF 'orca worktree list --json is not readable' "$BATS_TEST_TMPDIR/stderr"
  [ ! -e "$(rec_of 1122 11)" ]
}

# rm の通常の stdout は、部品の stdout に混ぜず、渡された FD（EPIC_LAUNCH_STDOUT_FD）へ中継する。
# FD が渡されない呼び出しでは stderr へ回す
# 部品に FD の番号（EPIC_LAUNCH_STDOUT_FD）を渡して呼ぶ（<FD の番号> <サブコマンド> <引数...>）
partfd() { local fd="$1"; shift; EPIC_LAUNCH_STDOUT_FD="$fd" part "$@"; }

@test "launcher orca: remove relays the rm stdout to the given FD and keeps its own stdout to the control line" {
  make_stub orca
  echo 'Removed worktree /work/issue-5' > "$STUB_CFG/rm_out"
  partfd 7 remove /work/issue-5 7>"$BATS_TEST_TMPDIR/relay" >"$BATS_TEST_TMPDIR/ctl"
  [ -z "$(cat "$BATS_TEST_TMPDIR/ctl")" ]
  [ "$(cat "$BATS_TEST_TMPDIR/relay")" = 'Removed worktree /work/issue-5' ]
  echo 1 > "$STUB_CFG/rm_exit"
  echo 'error: dirty' > "$STUB_CFG/rm_err"
  : > "$BATS_TEST_TMPDIR/relay"
  run partfd 7 remove /work/issue-5 7>"$BATS_TEST_TMPDIR/relay"
  [ "$status" -eq 1 ]
  [ "$output" = rm-failed ]
  [ "$(cat "$BATS_TEST_TMPDIR/relay")" = 'Removed worktree /work/issue-5' ]
  grep -qF 'error: dirty' "$BATS_TEST_TMPDIR/stderr"
}

@test "launcher orca: remove without a usable FD sends the rm stdout to stderr, not stdout" {
  make_stub orca
  echo 'Removed worktree /work/issue-5' > "$STUB_CFG/rm_out"
  run part remove /work/issue-5
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  grep -qF 'Removed worktree /work/issue-5' "$BATS_TEST_TMPDIR/stderr"
  run partfd 9 remove /work/issue-5 9>&-
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(calls '^orca worktree rm')" -eq 2 ]
  grep -qF 'Removed worktree /work/issue-5' "$BATS_TEST_TMPDIR/stderr"
}

# 切り出す前（d07eda2f）の reap と同じ: rm の stdout は reap の stdout に出て、rm の stderr は stderr に出る
@test "reap: the stdout of orca worktree rm stays in the stdout of reap, as before the split" {
  reap_ready
  echo 'Removed worktree' > "$STUB_CFG/rm_out"
  echo 'rm note' > "$STUB_CFG/rm_err"
  run dispatch reap 11
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'Removed worktree' ]
  [ "${lines[1]}" = 'reaped 11' ]
  [ "${#lines[@]}" -eq 2 ]
  grep -qF 'rm note' "$BATS_TEST_TMPDIR/stderr"
}

@test "reap: a failing worktree rm keeps its stdout in the stdout of reap before the kept line" {
  reap_ready
  echo 'Removed worktree' > "$STUB_CFG/rm_out"
  echo 'error: dirty' > "$STUB_CFG/rm_err"
  echo 1 > "$STUB_CFG/rm_exit"
  run dispatch reap 11
  [ "${lines[0]}" = 'Removed worktree' ]
  [ "${lines[1]}" = 'kept 11 rm-failed' ]
  [ "${#lines[@]}" -eq 2 ]
  grep -qF 'error: dirty' "$BATS_TEST_TMPDIR/stderr"
}

# ---- tmux の部品（epic-launcher-tmux） ----
# spec: dev-workflow-epic-state（起動部品は記録の launcher ごとに選ぶ）

# tmux の中で、tmux のスタブがあり orca が無い環境にする。子のワークツリー <パス> の会話ログの置き場を決める
# （スタブは -l で打った文をそのログに user の行として書く）。launch の子のワークツリーは /stub/common/.claude/worktrees/issue-<N>
tmux_env() {
  make_stub tmux
  export TMUX=/tmp/tmux-stub,1,0
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  mkdir -p "$CLAUDE_PROJECTS_DIR"
  export EPIC_DISPATCH_SUBMIT_WAIT=1 EPIC_DISPATCH_READY_TIMEOUT_MS=2000
}

# 子のワークツリー <パス> の会話ログの置き場を tmux のスタブに教える
tmux_log_for() {
  local d="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$d"
  printf '%s' "$d/s.jsonl" > "$STUB_CFG/tmux_log_file"
}

# 子 <N> のワークツリーの tmux のペインを 1 つ置く（<N> <ペイン ID> <コマンド>）
tmux_pane() {
  printf '%s\t%s\t%s\n' "$2" "$BATS_TEST_TMPDIR/work/issue-$1" "$3" >> "$STUB_CFG/panes"
}

@test "tmux route: inside tmux without Orca the route is tmux, and Orca managed wins over tmux" {
  tmux_env
  run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = tmux ]
  make_stub orca
  run dispatch route 11 12
  [ "$output" = orca ]
  run dispatch route 11
  [ "$output" = orca ]
}

@test "tmux route: outside tmux and Orca is subagent, and no children is subagent" {
  tmux_env
  TMUX="" run dispatch route 11 12
  [ "$output" = subagent ]
  run dispatch route
  [ "$output" = subagent ]
}

@test "tmux route: EPIC_DISPATCH_LAUNCHER pins the part and an unusable one is subagent, a bad value exits 1" {
  tmux_env
  make_stub orca
  EPIC_DISPATCH_LAUNCHER=tmux run dispatch route 11 12
  [ "$output" = tmux ]
  TMUX="" EPIC_DISPATCH_LAUNCHER=tmux run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = subagent ]
  grep -q 'tmux is not available' "$BATS_TEST_TMPDIR/stderr"
  rm -f "$STUB_BIN/orca"
  EPIC_DISPATCH_LAUNCHER=orca run dispatch route 11 12
  [ "$output" = subagent ]
  grep -q 'orca is not on PATH' "$BATS_TEST_TMPDIR/stderr"
  EPIC_DISPATCH_LAUNCHER=bogus run dispatch route 11 12
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'EPIC_DISPATCH_LAUNCHER must be orca or tmux' "$BATS_TEST_TMPDIR/stderr"
}

@test "tmux route: a pinned part must also pass here, a failing one is subagent with no switch to the other part" {
  tmux_env
  make_stub orca
  echo 1 > "$STUB_CFG/current_exit"
  EPIC_DISPATCH_LAUNCHER=orca run dispatch route 11 12
  [ "$status" -eq 0 ]
  [ "$output" = subagent ]
  [ "$(calls '^orca worktree current')" -eq 1 ]
  [ "$(calls '^tmux ')" -eq 0 ]
  echo 0 > "$STUB_CFG/current_exit"
  EPIC_DISPATCH_LAUNCHER=orca run dispatch route 11 12
  [ "$output" = orca ]
  TMUX="" EPIC_DISPATCH_LAUNCHER=tmux run dispatch route 11 12
  [ "$output" = subagent ]
}

@test "tmux launch: records launcher tmux, never calls orca, and starts the session in a new window" {
  tmux_env
  tmux_log_for /stub/common/.claude/worktrees/issue-11
  gh_seq 11 open
  run dispatch launch 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$output" = "launched 11" ]
  [ "$(jq -r .launcher "$(rec_of 400 11)")" = tmux ]
  [ "$(jq -r .worktree "$(rec_of 400 11)")" = /stub/common/.claude/worktrees/issue-11 ]
  [ "$(calls '^orca ')" -eq 0 ]
  [ "$(calls '^tmux new-window ')" -eq 1 ]
  [ "$(calls '^tmux send-keys .* -l ')" -eq 2 ]
}

@test "tmux launch: EPIC_DISPATCH_LAUNCHER=tmux works under Orca management too and Orca is not asked" {
  tmux_env
  make_stub orca
  tmux_log_for /stub/common/.claude/worktrees/issue-11
  EPIC_DISPATCH_LAUNCHER=tmux run dispatch launch 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$output" = "launched 11" ]
  [ "$(jq -r .launcher "$(rec_of 400 11)")" = tmux ]
  [ "$(calls '^orca ')" -eq 0 ]
}

@test "tmux launch: a child in another repository proceeds with a clone and an empty repo_id" {
  tmux_env
  c="$(xclone flat)"
  tmux_log_for /stub/common/.claude/worktrees/issue-1615
  EPIC_DISPATCH_CLONES="genetta-inc/flatmate=$c" run dispatch launch 1122 genetta-inc/flatmate#1615
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$output" = "launched genetta-inc/flatmate#1615" ]
  [ "$(rec_get genetta-inc/flatmate#1615 launcher)" = tmux ]
  grep -qF -- "git -C $c rev-parse --path-format=absolute --git-common-dir" "$STUB_LOG"
  [ "$(calls '^orca ')" -eq 0 ]
}

@test "tmux launch: here with an empty repo_id does not stop a same-repo child" {
  tmux_env
  tmux_log_for /stub/common/.claude/worktrees/issue-11
  run dispatch launch 400 11
  [ "$status" -eq 0 ]
  case "$(cat "$BATS_TEST_TMPDIR/stderr")" in *"has no repoId"*) false ;; *) true ;; esac
}

@test "tmux launch: a pinned part that is unusable fails with exit 1 and does not fall back to another part" {
  tmux_env
  make_stub orca
  TMUX="" EPIC_DISPATCH_LAUNCHER=tmux run dispatch launch 400 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'tmux is not available' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca worktree create')" -eq 0 ]
  [ ! -e "$(rec_of 400 11)" ]
}

@test "tmux wait --resolve: when every target child's part is unusable the stdout is empty, the reason is on stderr, the exit is 1 and nothing is polled or judged" {
  tmux_env
  make_judge
  set_current 400
  gh_seq 11 closed
  put_record 11 status=waiting stop=stopped launcher=tmux
  TMUX="" run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'tmux is not available' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^judge ')" -eq 0 ]
  [ "$(calls '^gh api')" -eq 0 ]
}

@test "tmux wait --resolve: a mixed epic goes on for the child whose part is usable" {
  tmux_env
  make_stub orca
  make_judge
  set_current 400
  gh_seq 11 open closed
  gh_seq 12 open closed
  put_record 11 status=waiting stop=stopped launcher=tmux
  put_record 12 status=waiting stop=stopped launcher=orca
  set_terms 12 term-a-12
  judge_says judge_out 通す 範囲の内側 推奨どおり進めてよい
  TMUX="" run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11 12
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$(calls '^judge 400 12$')" -eq 1 ]
  [ "$(cat "$STUB_CFG/sent_term-a-12")" = "親エピック #400 の判断（主の承認ではない）: 推奨どおり進めてよい" ]
}

@test "tmux wait: without --resolve the unusable part does not gate the watch" {
  tmux_env
  set_current 400
  gh_seq 11 closed
  put_record 11 status=waiting stop=stopped launcher=tmux
  TMUX="" run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 0 ]
  [ "$output" = "closed 11" ]
}

@test "tmux reply: a tmux record sends through tmux and never calls orca, even with an Orca-pinned environment" {
  tmux_env
  put_record 11 status=waiting launcher=tmux stop=stopped
  w="$BATS_TEST_TMPDIR/work/issue-11"
  tmux_log_for "$w"
  tmux_pane 11 %7 node
  EPIC_DISPATCH_LAUNCHER=orca run dispatch reply --as owner 400 11 'A で進めて'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$output" = "sent 11" ]
  [ "$(calls '^orca ')" -eq 0 ]
  [ "$(calls '^tmux send-keys -t %7 -l ')" -eq 1 ]
}

@test "tmux reply: an Orca record is sent through Orca even when inside tmux" {
  tmux_env
  reply_ready term-a-11
  run dispatch reply --as owner 400 11 'A で進めて'
  [ "$output" = "sent 11" ]
  [ "$(calls '^tmux ')" -eq 0 ]
  [ "$(calls '^orca terminal send --terminal term-a-11 ')" -eq 1 ]
}

@test "tmux reply: a tmux record works when the Orca part is unusable" {
  tmux_env
  put_record 11 status=waiting launcher=tmux stop=stopped
  tmux_log_for "$BATS_TEST_TMPDIR/work/issue-11"
  tmux_pane 11 %7 node
  EPIC_DISPATCH_LAUNCHER=orca run dispatch reply --as owner 400 11 'B'
  [ "$status" -eq 0 ]
  [ "$output" = "sent 11" ]
}

@test "tmux reap: a done tmux child is closed and removed through tmux, the record is deleted, orca is not called" {
  tmux_env
  put_record 11 status=done launcher=tmux
  echo aaa111 > "$STUB_CFG/pr_out"
  tmux_pane 11 %7 node
  EPIC_DISPATCH_LAUNCHER=orca run dispatch reap 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$output" = "reaped 11" ]
  [ "$(calls '^orca ')" -eq 0 ]
  [ "$(calls '^tmux kill-pane -t %7')" -eq 1 ]
  [ "$(calls 'worktree remove ')" -eq 1 ]
  [ "$(calls 'worktree remove .*--force')" -eq 0 ]
  [ ! -e "$(rec_of 1122 11)" ]
}

@test "tmux reap: a mixed epic keeps the child whose part is unusable as launcher-unavailable and reaps the other" {
  tmux_env
  put_record 11 status=done launcher=tmux
  put_record 12 status=done launcher=orca
  echo aaa111 > "$STUB_CFG/pr_out"
  gh_seq 12 closed
  run dispatch reap 11 12
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "${lines[0]}" = "reaped 11" ]
  [ "${lines[1]}" = "kept 12 launcher-unavailable" ]
  [ "${#lines[@]}" -eq 2 ]
  [ -e "$(rec_of 1122 12)" ]
}

@test "tmux reap: when every child's part is unusable the stdout is empty, the reason is on stderr and the exit is 1" {
  tmux_env
  put_record 11 status=done launcher=orca
  run dispatch reap 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'orca is not on PATH' "$BATS_TEST_TMPDIR/stderr"
}

@test "tmux reap: a child without a record is gone when Orca is usable, and exit 1 with the reason when it is not" {
  tmux_env
  make_stub orca
  run dispatch reap 77
  [ "$status" -eq 0 ]
  [ "$output" = "gone 77" ]
  rm -f "$STUB_BIN/orca"
  run dispatch reap 77
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'orca is not on PATH' "$BATS_TEST_TMPDIR/stderr"
}

@test "tmux reap: an Orca environment pinned to an unusable part still reaps a tmux record" {
  tmux_env
  put_record 11 status=done launcher=tmux
  echo aaa111 > "$STUB_CFG/pr_out"
  tmux_pane 11 %7 node
  EPIC_DISPATCH_LAUNCHER=orca run dispatch reap 11
  [ "$output" = "reaped 11" ]
}

@test "tmux mark: a tmux record is marked stopped without orca or tmux" {
  put_record 11 launcher=tmux; in_child 11
  run dispatch mark stopped 11
  [ "$status" -eq 0 ]
  [ "$output" = "marked 11 stopped" ]
  [ "$(rec_get 11 stop)" = stopped ]
  [ "$(calls '^orca ')" -eq 0 ]
}

@test "tmux wait: --watch-stopped sees a stopped tmux record with Orca missing and ends with stopped" {
  gh_seq 11 open
  put_record 11 launcher=tmux stop=stopped status=waiting
  run dispatch wait --interval 0 --timeout 60 --watch-stopped 11
  [ "$status" -eq 0 ]
  [ "$output" = "stopped 11" ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(calls '^orca ')" -eq 0 ]
}

@test "tmux record: a launcher that is neither orca nor tmux is an unreadable record" {
  tmux_env
  put_record 11 status=done launcher=zellij
  run dispatch reap 11
  [ "$output" != "reaped 11" ]
  [ -e "$(rec_of 1122 11)" ]
  [ "$(calls 'worktree remove ')" -eq 0 ]
}

# #1150: size and time independently select the existing delivery route.
assert_resolve_delivery() {
  local relaunch="$1"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "$output"; cat "$BATS_TEST_TMPDIR/stderr"; return 1; }
  [ "$output" = "closed 11" ]
  [ "$(calls '^orca terminal create')" -eq "$relaunch" ]
  if [ "$relaunch" -eq 1 ]; then
    starts_with "$(cat "$STUB_CFG/sent_term-11")" "/develop #11 "
    grep -qF '推奨どおり進めてよい' "$STUB_CFG/sent_term-11"
  else
    [ "$(cat "$STUB_CFG/sent_term-a-11")" = "親エピック #400 の判断（主の承認ではない）: 推奨どおり進めてよい" ]
  fi
  [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 範囲の内側 発言 $MAIN_UUID $STOP_URL" ]
}

@test "wait --resolve relaunch: short idle size boundary and context exit 0 or 2" {
  for ctx in 149999 150000 150001; do
    for cap in 1 999999; do
      resolve_pass
      : > "$STUB_LOG"
      put_transcript 5 "$ctx"
      expected=0
      [ "$ctx" -lt 150000 ] || expected=1
      DEV_WORKFLOW_CONTEXT_CAP="$cap" assert_resolve_delivery "$expected"
    done
  done
}

@test "wait --resolve relaunch: force threshold override and zero" {
  resolve_pass
  put_transcript 5 160000
  EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS=200000 assert_resolve_delivery 0
  resolve_pass
  : > "$STUB_LOG"
  put_transcript 5 100000
  EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS=0 assert_resolve_delivery 1
}

@test "wait --resolve relaunch: invalid force thresholds fail before waiting" {
  for val in '' 150k -1; do
    resolve_pass
    : > "$STUB_LOG"
    EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS="$val" run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
    [ "$status" -eq 1 ]
    grep -qF EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS "$BATS_TEST_TMPDIR/stderr"
    grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
    [ "$(calls '^orca terminal')" -eq 0 ]
  done
}

@test "wait --resolve relaunch: compact uses latest valid usage rather than peak" {
  resolve_pass
  put_transcript 5 160000 1
  file="$(find "$CLAUDE_PROJECTS_DIR" -name s1.jsonl)"
  printf '%s\n' '{"type":"assistant","message":{"usage":{"input_tokens":100000}}}' >> "$file"
  assert_resolve_delivery 0
  resolve_pass
  : > "$STUB_LOG"
  printf '%s\n' '{"type":"assistant","message":{"usage":{"input_tokens":150000}}}' >> "$file"
  assert_resolve_delivery 1
}

@test "wait --resolve relaunch: cached inputs count and trailing API errors or zero usage do not erase them" {
  resolve_pass
  put_transcript 5 1
  file="$(find "$CLAUDE_PROJECTS_DIR" -name s1.jsonl)"
  cat >> "$file" <<'JSON'
{"type":"assistant","message":{"usage":{"input_tokens":10000,"cache_creation_input_tokens":40000,"cache_read_input_tokens":100000,"output_tokens":999999}}}
{"type":"assistant","isApiErrorMessage":true,"message":{"usage":{"input_tokens":0}}}
{"type":"assistant","message":{"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0}}}
JSON
  assert_resolve_delivery 1
}

@test "wait --resolve relaunch: unknown usage or failed measurement preserves the time condition" {
  for ago in 5 90; do
    resolve_pass
    : > "$STUB_LOG"
    put_transcript "$ago" 0
    expected=0
    [ "$ago" -lt 60 ] || expected=1
    assert_resolve_delivery "$expected"
    resolve_pass
    : > "$STUB_LOG"
    put_transcript "$ago" 160000
    DEV_WORKFLOW_CONTEXT_CAP=invalid assert_resolve_delivery "$expected"
  done
}

@test "wait --resolve relaunch: unknown timestamp preserves size condition, both unknown sends" {
  for ctx in 150000 0; do
    resolve_pass
    : > "$STUB_LOG"
    # 本体のログは有効な時刻の行で決まり、使用量の行だけが時刻不明
    put_transcript 5 0
    file="$(find "$CLAUDE_PROJECTS_DIR" -name s1.jsonl)"
    printf '{"type":"assistant","timestamp":"invalid","message":{"usage":{"input_tokens":%s}}}\n' "$ctx" >> "$file"
    expected=0
    [ "$ctx" -lt 150000 ] || expected=1
    assert_resolve_delivery "$expected"
  done
}

# --- child-cache-keepalive shared definition ---
# Generate with the production helper without running dispatch's command entry point.
render_keepalive() {
  sed -n '/^keepalive_text() {$/,/^}$/p' "$SCRIPT" > "$BATS_TEST_TMPDIR/keepalive-helper.sh"
  bash -c 'source "$1"; LAUNCHER_DIR="$2"; keepalive_text' _ "$BATS_TEST_TMPDIR/keepalive-helper.sh" "${SCRIPT%/*}"
}

keepalive_reply() {
  jq -r '.separator as $s | [.reply_prefix] + [.fields[] | . + " value"] | join($s)' \
    "${SCRIPT%/*}/../references/child-cache-keepalive.json"
}

@test "keepalive definition: generated request includes the ordered reply shape" {
  run render_keepalive
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  shape="$(jq -r '.separator as $s | [.reply_prefix] + [.fields[] | . + " <値>"] | join($s)' "$PLUGIN_DIR/references/child-cache-keepalive.json")"
  [[ "$output" == *"$shape"* ]] || return 1
}

@test "keepalive definition: changes to template, prefix, separator and fields drive generation and matching" {
  make_stub orca
  set_current 400
  put_record 11
  local copy="$BATS_TEST_TMPDIR/plugin"
  mkdir -p "$copy/scripts" "$copy/references"
  cp "$PLUGIN_DIR/scripts/epic-dispatch.sh" "$PLUGIN_DIR/scripts/epic-state.sh" "$PLUGIN_DIR/scripts/child-log-read.py" "$copy/scripts/"
  jq '.request_template = "Test request: {reply_format}" | .reply_prefix = "[test.v2]" | .separator = " / " | .fields = ["次:", "待ち:", "追加:"]' \
    "$PLUGIN_DIR/references/child-cache-keepalive.json" > "$copy/references/child-cache-keepalive.json"
  SCRIPT="$copy/scripts/epic-dispatch.sh"
  request="$(render_keepalive)"
  [ "$request" = 'Test request: [test.v2] / 次: <値> / 待ち: <値> / 追加: <値>' ]
  put_chat 11 s1 \
    "$(chat_line user 2026-10-26T06:00:00Z '主の発言')" \
    "$(chat_line assistant 2026-10-26T06:01:00Z '元の質問？')" \
    "$(chat_line user 2026-10-26T06:02:00Z "$request")" \
    "$(chat_line assistant 2026-10-26T06:03:00Z "$(keepalive_reply)")"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '11\t2026-10-26 15:00\t主の発言\t2026-10-26 15:01\t元の質問？')" ]
}

@test "keepalive definition: repeated exchanges preserve original text and timestamps without changing logs or state" {
  make_stub orca
  set_current 400
  put_record 11 stop=stopped-seen
  request="$(render_keepalive)"
  reply="$(keepalive_reply)"
  put_chat 11 s1 \
    "$(chat_line user 2026-10-26T06:00:00Z '主の発言')" \
    "$(chat_line assistant 2026-10-26T06:01:00Z '元の質問？')" \
    "$(chat_line user 2026-10-26T06:02:00Z "$request")" \
    "$(chat_line assistant 2026-10-26T06:03:00Z "$reply")" \
    "$(chat_line user 2026-10-26T06:04:00Z "$request")" \
    "$(chat_line assistant 2026-10-26T06:05:00Z "$reply")"
  before="$(cat "$(rec_of 1122 11)" "$CLAUDE_PROJECTS_DIR"/*/*.jsonl)"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '11\t2026-10-26 15:00\t主の発言\t2026-10-26 15:01\t元の質問？')" ]
  [ "$(cat "$(rec_of 1122 11)" "$CLAUDE_PROJECTS_DIR"/*/*.jsonl)" = "$before" ]
  [ "$(calls '^orca ')" -eq 0 ]
}

@test "keepalive definition: only a matching single-line response in the corresponding exchange is hidden" {
  make_stub orca
  set_current 400
  put_record 11
  request="$(render_keepalive)"
  reply="$(keepalive_reply)"
  # No request, ordinary acknowledgement, an extra line, reordered/missing fields,
  # and a lookalike request must all remain visible.
  for response in "$reply" '了解' "$(printf '%s\n新しい質問？' "$reply")" \
    "$(jq -r '.separator as $s | [.reply_prefix] + [.fields | reverse[] | . + " value"] | join($s)' "$PLUGIN_DIR/references/child-cache-keepalive.json")" \
    "$(jq -r '.reply_prefix' "$PLUGIN_DIR/references/child-cache-keepalive.json")"; do
    for prompt in "$request" " $request" '通常の返事'; do
      if [ "$response" = "$reply" ] && [ "$prompt" = "$request" ]; then continue; fi
      put_chat 11 s1 \
        "$(chat_line assistant 2026-10-26T06:01:00Z '元の質問？')" \
        "$(chat_line user 2026-10-26T06:02:00Z "$prompt")" \
        "$(chat_line assistant 2026-10-26T06:03:00Z "$response")"
      run dispatch child-log 11
      [ "$status" -eq 0 ]
      [ "$(printf '%s\n' "$output" | cut -f4,5)" = "$(printf '2026-10-26 15:03\t%s' "$(printf '%s' "$response" | tr '\n' ' ')")" ]
    done
  done
}

@test "keepalive definition: real user messages break correspondence but meta, sidechain and tool results do not" {
  make_stub orca
  set_current 400
  put_record 11
  request="$(render_keepalive)"
  reply="$(keepalive_reply)"
  for interrupt in \
    "$(chat_line user 2026-10-26T06:03:00Z '主の本当の回答')" \
    "$(chat_line user 2026-10-26T06:03:00Z '親エピック #1122 の判断（主の承認ではない）: 通す')" \
    "$(chat_line user 2026-10-26T06:03:00Z '主の返事（親エピック #1122 経由）: 許容する')"; do
    put_chat 11 s1 \
      "$(chat_line assistant 2026-10-26T06:01:00Z '元の質問？')" \
      "$(chat_line user 2026-10-26T06:02:00Z "$request")" \
      "$interrupt" \
      "$(chat_line assistant 2026-10-26T06:04:00Z "$reply")"
    run dispatch child-log 11
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | cut -f5)" = "$reply" ]
  done
  put_chat 11 s1 \
    "$(chat_line assistant 2026-10-26T06:01:00Z '元の質問？')" \
    "$(chat_line user 2026-10-26T06:02:00Z "$request")" \
    "$(chat_line user 2026-10-26T06:03:00Z 'meta' '{"isMeta":true}')" \
    "$(chat_line assistant 2026-10-26T06:03:00Z 'side' '{"isSidechain":true}')" \
    '{"type":"user","timestamp":"2026-10-26T06:03:00Z","message":{"content":[{"type":"tool_result","content":"ok"}]}}' \
    "$(chat_line assistant 2026-10-26T06:04:00Z "$reply")"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | cut -f4,5)" = "$(printf '2026-10-26 15:01\t元の質問？')" ]
}

@test "keepalive definition: child reads the shared definition before stopping and handles reserved input before resuming" {
  grep -qF 'references/child-cache-keepalive.json' "$EPIC_CHILD_STOP"
  grep -qF '停止前に' "$EPIC_CHILD_STOP"
  grep -qF 'references/epic-keepalive.md' "$EPIC_CHILD_STOP"
  grep -qF '通常の主の返事や親の判断より先に' "$PLUGIN_DIR/skills/develop/references/epic-keepalive.md"
  grep -qF '受信ターンではツールを呼ばない' "$PLUGIN_DIR/skills/develop/references/epic-keepalive.md"
  grep -qF '調査・作業・停止コメントの投稿は行わず' "$PLUGIN_DIR/skills/develop/references/epic-keepalive.md"
  grep -qF '#1374' "$PLUGIN_DIR/skills/develop/references/epic-keepalive.md"
}

# --- child-log ---
# spec: dev-workflow-develop（epic-dispatch.sh child-log は子の会話ログの最後のやり取りを読み取り専用で出す）

# 子 <N> の会話ログ <名前> を置く（<N> <名前> <行>...）。行は JSON の 1 行
put_chat() {
  local n="$1" name="$2" p dir
  shift 2
  p="$BATS_TEST_TMPDIR/work/issue-$n"
  dir="$BATS_TEST_TMPDIR/projects/$(printf '%s' "$p" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$dir"
  printf '%s\n' "$@" > "$dir/$name.jsonl"
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
}

# user / assistant の行（<type> <UTC の時刻> <本文> [追加の JSON 項目]）
chat_line() {
  local t="$1" ts="$2" text="$3" extra="${4-}"
  [ -n "$extra" ] || extra='{}'
  jq -cn --arg t "$t" --arg ts "$ts" --arg x "$text" --argjson e "$extra" \
    'if $t == "user" then {type: "user", entrypoint: "cli", timestamp: $ts, message: {role: "user", content: $x}} + $e
     else {type: "assistant", entrypoint: "cli", timestamp: $ts, message: {role: "assistant", content: [{type: "text", text: $x}]}} + $e end'
}

@test "child-log: prints the last owner and child messages with JST times, and a tool result is not an owner message" {
  make_stub orca
  set_current 400
  put_record 11
  put_chat 11 s1 \
    "$(chat_line user 2026-10-26T06:00:00.000Z 'ログインはやめて聞き取りに移って')" \
    "$(chat_line assistant 2026-10-26T06:01:00.000Z '了解しました。聞き取りに移ります')" \
    '{"type":"user","timestamp":"2026-10-26T06:02:00.000Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x","content":"ok"}]}}'
  before="$(cd "$EPIC_STATE_ROOT" && find . | sort && cat ./*/*.json)"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '11\t2026-10-26 15:00\tログインはやめて聞き取りに移って\t2026-10-26 15:01\t了解しました。聞き取りに移ります')" ]
  [ "$(calls '^orca ')" -eq 0 ]
  [ "$(cd "$EPIC_STATE_ROOT" && find . | sort && cat ./*/*.json)" = "$before" ]
}

@test "child-log: the child time is the time of the text, not of the AskUserQuestion that follows it" {
  make_stub orca
  set_current 400
  put_record 11
  put_chat 11 s1 \
    "$(chat_line user 2026-10-26T06:00:00.000Z 'はじめて')" \
    "$(chat_line assistant 2026-10-26T06:01:00.000Z '聞きます')" \
    '{"type":"assistant","entrypoint":"cli","uuid":"a1","timestamp":"2026-10-26T06:30:00.000Z","message":{"role":"assistant","content":[{"type":"tool_use","id":"tu1","name":"AskUserQuestion","input":{"questions":[{"question":"A にしますか"}]}}]}}'
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '11\t2026-10-26 15:00\tはじめて\t2026-10-26 15:01\t聞きます')" ]
}

# mktemp -d を失敗させ、rm は呼ばれた引数を記録する。ルート直下 1 階層のパス（/* の展開）を受けたら本物の rm は呼ばない
mktemp_fail_stubs() { # <何回目の mktemp -d から失敗するか>
  cat > "$STUB_BIN/mktemp" <<'STUB'
#!/bin/bash
case " $* " in
  *" -d "*)
    n=$(( $(cat "$BATS_TEST_TMPDIR/mktemp_d.count" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$BATS_TEST_TMPDIR/mktemp_d.count"
    [ "$n" -lt "$MKTEMP_FAIL_FROM" ] || exit 1 ;;
esac
exec /usr/bin/mktemp "$@"
STUB
  cat > "$STUB_BIN/rm" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$BATS_TEST_TMPDIR/rm.log"
for a in "$@"; do
  case "$a" in -*) ;; *) if printf '%s' "$a" | grep -qE '^/[^/]+$'; then exit 0; fi ;; esac
done
exec /bin/rm "$@"
STUB
  chmod +x "$STUB_BIN/mktemp" "$STUB_BIN/rm"
  export MKTEMP_FAIL_FROM="$1"
  : > "$BATS_TEST_TMPDIR/rm.log"
  rm -f "$BATS_TEST_TMPDIR/mktemp_d.count"
}

@test "wait: when the first mktemp -d fails it stops with a message and runs no rm at all" {
  keepalive_wait_setup
  mktemp_fail_stubs 1
  run dispatch wait --watch-stopped --interval 0 --timeout 0 11
  [ "$status" -eq 1 ] || return 1
  grep -qF 'could not create a temporary directory' "$BATS_TEST_TMPDIR/stderr" || return 1
  [ ! -s "$BATS_TEST_TMPDIR/rm.log" ] || return 1
}

@test "wait --resolve: when the mktemp -d for the rejudge directory fails it stops and never removes a glob of the root" {
  rejudge_ready 11
  judge_says judge_out 通す 範囲の内側 推奨どおり
  mktemp_fail_stubs 2
  EPIC_DISPATCH_OWNER_WAIT_SEC=4 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$status" -eq 1 ] || return 1
  grep -qF 'could not create a temporary directory' "$BATS_TEST_TMPDIR/stderr" || return 1
  ! grep -qE '(^| )/[^/ ]+( |$)' "$BATS_TEST_TMPDIR/rm.log" || return 1
}

@test "child-log: a parent judgment reply is not an owner message but a relayed owner reply is" {
  make_stub orca
  set_current 400
  put_record 11
  put_record 12
  put_chat 11 s1 \
    "$(chat_line user 2026-10-26T06:00:00.000Z 'OK')" \
    "$(chat_line user 2026-10-26T06:05:00.000Z '親エピック #1122 の判断（主の承認ではない）: 通す')"
  put_chat 12 s1 \
    "$(chat_line user 2026-10-26T06:00:00.000Z 'OK')" \
    "$(chat_line user 2026-10-26T06:05:00.000Z '主の返事（親エピック #1122 経由）: 許容する')"
  run dispatch child-log 11 12
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p | cut -f2,3)" = "$(printf '2026-10-26 15:00\tOK')" ]
  [ "$(printf '%s\n' "$output" | sed -n 2p | cut -f2,3)" = "$(printf '2026-10-26 15:05\t主の返事（親エピック #1122 経由）: 許容する')" ]
}

@test "child-log: meta, sidechain and the first /develop instruction are not owner messages; no match prints dashes" {
  make_stub orca
  set_current 400
  put_record 11
  put_chat 11 s1 \
    "$(chat_line user 2026-10-26T06:00:00.000Z '<command-name>/develop</command-name> #11')" \
    "$(chat_line user 2026-10-26T06:01:00.000Z '/develop #11 始める')" \
    "$(chat_line user 2026-10-26T06:02:00.000Z 'meta' '{"isMeta":true}')" \
    "$(chat_line user 2026-10-26T06:03:00.000Z 'side' '{"isSidechain":true}')"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '11\t-\t-\t-\t-')" ]
}

@test "child-log: the newest transcript by last timestamp is used, and long text is cut to 80 characters on one line" {
  make_stub orca
  set_current 400
  put_record 11
  put_chat 11 old "$(chat_line user 2026-10-26T01:00:00.000Z '古い')"
  long="$(printf 'あ%.0s' $(seq 1 100))"
  put_chat 11 new "$(chat_line user 2026-10-26T06:00:00.000Z "$(printf '1行目\n%s' "$long")")"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  txt="$(printf '%s\n' "$output" | cut -f3)"
  [ "$(printf '%s' "$txt" | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8")))')" -eq 80 ]
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq 1 ]
  case "$txt" in 1行目\ *) ;; *) false ;; esac
}

@test "child-log: an unreadable child is unreadable and the next child continues" {
  make_stub orca
  set_current 400
  put_record 11
  put_record 12
  put_chat 12 s1 "$(chat_line user 2026-10-26T06:00:00.000Z 'はい')"
  run dispatch child-log 11 12 13
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "unreadable 11" ]
  [ "$(printf '%s\n' "$output" | sed -n 2p | cut -f1,3)" = "$(printf '12\tはい')" ]
  [ "$(printf '%s\n' "$output" | sed -n 3p)" = "unreadable 13" ]
}

@test "child-log: an unreadable record prints unreadable on stdout and its path on stderr, and is not changed" {
  make_stub orca
  set_current 400
  put_record 11
  printf '{\n' >| "$(rec_of 1122 11)"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$output" = "unreadable 11" ]
  grep -qF "$(rec_of 1122 11)" "$BATS_TEST_TMPDIR/stderr"
  [ "$(cat "$(rec_of 1122 11)")" = '{' ]
}

@test "child-log: a relayed owner reply inside a relaunch instruction counts as the owner message" {
  make_stub orca
  set_current 400
  put_record 11
  put_chat 11 s1 \
    "$(chat_line user 2026-10-26T06:00:00.000Z '/develop #11 （エピック #1122 の子。返事を受けて起動し直し） 主の返事（親エピック #1122 経由）: 許容する')"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | cut -f2,3)" = "$(printf '2026-10-26 15:00\t主の返事（親エピック #1122 経由）: 許容する')" ]
}

@test "child-log: a plain first /develop instruction is still not an owner message" {
  make_stub orca
  set_current 400
  put_record 11
  put_chat 11 s1 \
    "$(chat_line user 2026-10-26T06:00:00.000Z '/develop #11 （エピック #1122 の子）')"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | cut -f2,3)" = "$(printf -- '-\t-')" ]
}

@test "child-log: one non-UTF-8 transcript does not make the child unreadable" {
  make_stub orca
  set_current 400
  put_record 11
  put_chat 11 new "$(chat_line user 2026-10-26T06:00:00.000Z 'OK')"
  d="$(dirname "$(ls "$BATS_TEST_TMPDIR"/projects/*/new.jsonl)")"
  printf '\xff\xfe\n' > "$d/bad.jsonl"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | cut -f2,3)" = "$(printf '2026-10-26 15:00\tOK')" ]
}

@test "child-log: an unreadable record path is printed once on stderr" {
  make_stub orca
  set_current 400
  put_record 11
  printf '{\n' >| "$(rec_of 1122 11)"
  run dispatch child-log 11
  [ "$(grep -cF "$(rec_of 1122 11)" "$BATS_TEST_TMPDIR/stderr")" -eq 1 ]
}

@test "child-log: two records for one child is unreadable" {
  make_stub orca
  set_current 400
  put_record 11
  put_record 11 epic=oratta/claude-harness#900
  put_chat 11 s1 "$(chat_line user 2026-10-26T06:00:00.000Z 'はい')"
  run dispatch child-log 11
  [ "$status" -eq 0 ]
  [ "$output" = "unreadable 11" ]
}

@test "child-log --last: prints a 500-character statement in full with its uuid and the record's stop_uuid" {
  make_stub orca
  set_current 400
  put_record 11
  long="$(printf 'あ%.0s' $(seq 1 500))"
  put_chat 11 s1 \
    "$(chat_line user 2026-10-26T06:00:00.000Z '進めて')" \
    "$(chat_line assistant 2026-10-26T06:01:00.000Z "$long" '{"uuid":"a-1"}')"
  run dispatch child-log --last 11
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(printf '%s' "$output" | jq -r .text)" = "$long" ]
  [ "$(printf '%s' "$output" | jq -r '.child, .uuid, .at, .stop_uuid' | tr '\n' ' ')" = '11 a-1 2026-10-26T06:01:00.000Z  ' ]
  [ "$(printf '%s' "$output" | jq -r .last_input_at)" = 2026-10-26T06:00:00.000Z ]
}

@test "child-log --last: last_input_at is empty when no input has arrived" {
  make_stub orca
  set_current 400
  put_record 11
  put_chat 11 s1 "$(chat_line assistant 2026-10-26T06:01:00.000Z 'はじめます' '{"uuid":"a-1"}')"
  run dispatch child-log --last 11
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r 'has("last_input_at"), .last_input_at' | tr '\n' ' ')" = 'true  ' ]
}

@test "child-log --last: EPIC_DISPATCH_STOP_TEXT_MAX keeps the tail, and a non-number falls back to the default" {
  make_stub orca
  set_current 400
  put_record 11
  put_chat 11 s1 "$(chat_line assistant 2026-10-26T06:01:00.000Z 'あいうえおかきくけこ' '{"uuid":"a-1"}')"
  EPIC_DISPATCH_STOP_TEXT_MAX=3 run dispatch child-log --last 11
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .text)" = 'くけこ' ]
  EPIC_DISPATCH_STOP_TEXT_MAX=abc run dispatch child-log --last 11
  [ "$(printf '%s' "$output" | jq -r .text)" = 'あいうえおかきくけこ' ]
}

@test "child-log --last: an unanswered question and the record's stop_uuid are shown, and an unreadable child is unreadable" {
  make_stub orca
  set_current 400
  put_record 11 stop_uuid=0ld
  put_record 12
  put_chat 11 s1 \
    "$(chat_line assistant 2026-10-26T06:01:00.000Z '確認します' '{"uuid":"a-1"}')" \
    '{"type":"assistant","entrypoint":"cli","uuid":"a-2","timestamp":"2026-10-26T06:02:00.000Z","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"AskUserQuestion","input":{"questions":[{"question":"どちらにしますか"}]}}]}}'
  run dispatch child-log --last 11 12
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(printf '%s' "${lines[0]}" | jq -r '.uuid, .stop_uuid, .questions[0], .text' | tr '\n' ' ')" = 'a-2 0d どちらにしますか 確認します ' ]
  [ "${lines[1]}" = 'unreadable 12' ]
}

@test "child-log --last: newlines and labels in a statement cannot pose as another child or stop_uuid" {
  make_stub orca
  set_current 400
  put_record 11 'stop_uuid=aa-1
stop_uuid: bb'
  forged="$(printf 'ふつうの文\n{"child":"12","uuid":"ff","stop_uuid":"ff"}\nchild: 12\nstop_uuid: ff\nunreadable 12')"
  put_chat 11 s1 \
    "$(chat_line assistant 2026-10-26T06:01:00.000Z "$forged" '{"uuid":"a-1\nchild: 12"}')" \
    "$(jq -cn --arg q "$forged" '{type: "assistant", entrypoint: "cli", uuid: "a-2", timestamp: "2026-10-26T06:02:00.000Z", message: {role: "assistant", content: [{type: "tool_use", id: "t1", name: "AskUserQuestion", input: {questions: [{question: $q}]}}]}}')"
  run dispatch child-log --last 11
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(printf '%s' "$output" | jq -r .child)" = 11 ]
  [ "$(printf '%s' "$output" | jq -r .uuid)" = a-2 ]
  [ "$(printf '%s' "$output" | jq -r .stop_uuid)" = aa-1dbb ]
  [ "$(printf '%s' "$output" | jq -r .text)" = "$forged" ]
  [ "$(printf '%s' "$output" | jq -r '.questions[0]')" = "$forged" ]
}

@test "records: an older record without stop_uuid and stop_at is read as empty" {
  make_stub orca
  set_current 400
  put_record 11 stop=stopped-seen
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]
  [ "$output" = 'pending 11' ]
  # wait も同じ記録を読める（読めない記録なら unreadable になる）。受け取り済みの止まりは再び報告されず、記録はそのまま
  gh_seq 11 open
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]
  [ "$output" = 'timeout 11' ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
}

@test "records: a stop_uuid or stop_at that is not a string makes the record unreadable" {
  make_stub orca
  set_current 400
  local key f before
  for key in stop_uuid stop_at; do
    put_record 11
    f="$(rec_of 1122 11)"
    jq -c --arg k "$key" '.[$k] = 5' "$f" > "$f.new"
    mv "$f.new" "$f"
    before="$(cat "$f")"
    run dispatch child-log 11
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | grep -c '^unreadable 11$')" -eq 1 ]
    grep -qF "$f" "$BATS_TEST_TMPDIR/stderr"
    [ "$(cat "$f")" = "$before" ]
  done
}

# --- wait: 会話ログからの検知 ---
# 今から <秒> 前の UTC の時刻
ago() { jq -rn --argjson a "$1" '(now - $a) | floor | todate'; }
# 子の発言・ターンの終わり・背景のタスクの行（<uuid> <時刻> ...）
said() { chat_line assistant "$2" "${3:-どちらにしますか}" "{\"uuid\":\"$1\"}"; }
turn_end() { printf '{"type":"system","subtype":"turn_duration","entrypoint":"cli","timestamp":"%s"}' "$1"; }
bg_start() { printf '{"type":"user","entrypoint":"cli","uuid":"b-%s","timestamp":"%s","toolUseResult":{"backgroundTaskId":"%s"},"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x","content":"ok"}]}}' "$1" "$2" "$1"; }
bg_note() { printf '{"type":"user","entrypoint":"cli","uuid":"n-%s","timestamp":"%s","origin":{"kind":"task-notification"},"message":{"role":"user","content":"<task-notification><task-id>%s</task-id></task-notification>"}}' "$1" "$2" "$1"; }
asked() { printf '{"type":"assistant","entrypoint":"cli","uuid":"%s","timestamp":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"AskUserQuestion","input":{"questions":[{"question":"どちらですか"}]}}]}}' "$1" "$2"; }
wait_stop() { gh_seq 11 open; run dispatch wait --interval 0 --timeout 0 --watch-stopped 11; }

@test "wait state: logs and marks alone never detect a stop" {
  make_stub orca
  for stop in '' stopped stopped-seen resumed; do
    put_record 11 "stop=$stop"
    local f; f="$(rec_of 1122 11)"
    jq 'del(.turn_input,.turn_state)' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    put_chat 11 s1 "$(asked d1 "$(ago 300)")" "$(turn_end "$(ago 300)")"
    wait_stop
    [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  done
}

@test "wait state: logs supply uuid and text but not idle turn or background eligibility" {
  make_stub orca
  put_record 11
  put_turn 11
  put_chat 11 s1 "$(bg_start t1 "$(ago 2)")" "$(said d1 "$(ago 1)")"
  wait_stop
  [ "$output" = 'stopped 11' ]; [ "$(rec_get 11 stop_uuid)" = d1 ]
  # stop_at は時刻の形（null や空や任意の文字列では通さない）
  [[ "$(rec_get 11 stop_at)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2} ]] || return 1
}

@test "wait state: re-marking or changing log uuid cannot receive the same turn twice" {
  make_stub orca
  put_record 11
  put_turn 11
  wait_stop
  [ "$output" = 'stopped 11' ]
  local before f; before="$(rec_get 11 stop_at)"; f="$(rec_of 1122 11)"
  jq '.stop="stopped"' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  put_chat 11 s1 "$(asked d2 "$(ago 1)")"
  wait_stop
  [ "$status" -eq 2 ]; [ "$(rec_get 11 stop_at)" = "$before" ]
  put_turn 11 parent 主の返事待ち 2
  wait_stop
  [ "$output" = 'stopped 11' ]; [ "$(rec_get 11 stop_uuid)" = d2 ]
}

@test "wait state: malformed uuid is never propagated" {
  make_stub orca
  set_current 400
  put_record 11
  put_turn 11
  put_chat 11 s1 "$(said 'a-1;pending-12' "$(ago 300)")" "$(turn_end "$(ago 300)")"
  wait_stop
  [ "$output" = 'stopped 11' ]; [ -z "$(rec_get 11 stop_uuid)" ]
  run dispatch pending-owner 11
  [ "$output" = 'pending 11' ]
}

@test "wait state: a new owner input with null state resumes without logs or uuid" {
  make_stub orca
  put_record 11 stop=stopped-seen
  put_turn 11 owner 作業報告 2
  local f; f="$(rec_of 1122 11)"
  jq '.turn_state=null' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  wait_stop
  [ "$status" -eq 2 ]; [ "$(rec_get 11 stop)" = resumed ]
  [ "$(calls "--comment epic-resumed\$")" -eq 1 ]
}

@test "wait state: a legacy stopped-seen is resumed by a later parent input and its new question is received (P4-F1)" {
  make_stub orca
  # Legacy record written before stop_turn existed: built without the fixture's stop_turn completion.
  put_record 11
  put_turn 11 parent 主の返事待ち 2
  local f; f="$(rec_of 1122 11)"
  jq '.stop="stopped-seen" | .stop_uuid="old" | .stop_at="2026-01-01T00:00:02Z" | del(.stop_turn)
    | .turn_input.received_at="2026-01-01T00:00:05Z" | .turn_state.recorded_at="2026-01-01T00:00:06Z"' \
    "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  [ "$(jq -c '.stop_turn' "$f")" = null ]
  wait_stop
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(jq -c '.stop_turn' "$f")" = '{"generation":2,"session_id":"s1"}' ]
}

@test "wait state: log movement alone does not resume a received turn" {
  make_stub orca
  put_record 11 stop=stopped-seen stop_uuid=d1
  put_chat 11 s1 "$(said d2 "$(ago 1)")" "$(chat_line user "$(ago 1)" '続けて')"
  wait_stop
  [ "$status" -eq 2 ]; [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(rec_get 11 stop_uuid)" = d1 ]
}

# 記録も印も無い子 11 が会話ログで止まっていて端末が 1 つある環境（2 回目のポーリングで子 11 が閉じる）
log_resolve_ready() {
  make_stub orca
  make_judge
  set_current 400
  gh_seq 11 open closed
  put_record 11
  put_turn 11
  set_terms 11 term-a-11
  put_chat 11 s1 "$(said d1 "$(ago 300)" 'ここに秘密の本文')" "$(turn_end "$(ago 300)")"
}

@test "wait --resolve log: the judge gets the stop JSON, and an escalation posts the uuid without the statement" {
  log_resolve_ready
  judge_says judge_out 主に上げる 主の判断が要る '' なし
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "stopped 11" ]
  [ "$(jq -r .text "$STUB_CFG/judge_json")" = 'ここに秘密の本文' ]
  [ "$(jq -r .uuid "$STUB_CFG/judge_json")" = d1 ]
  [ "$(jq -r .marked "$STUB_CFG/judge_json")" = false ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 主に上げる" ]
  [ "$(sed -n 2p "$STUB_CFG/comment_11")" = "止まりの発言: d1" ]
  [ "$(sed -n 3p "$STUB_CFG/comment_11")" = "停止の記録: なし" ]
  [ "$(sed -n 4p "$STUB_CFG/comment_11")" = "主の判断が要る" ]
  ! grep -qF '秘密の本文' "$STUB_CFG/comment_11" || return 1
}

@test "wait --resolve log: a pass names the uuid, and adds the URL only when there is a record" {
  log_resolve_ready
  judge_says judge_out 通す 範囲の内側 推奨どおり進めてよい なし
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "closed 11" ]
  [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 範囲の内側 発言 d1" ]
}

@test "wait --resolve log: a pass with a record URL from the judge names both the uuid and the URL" {
  log_resolve_ready
  judge_says judge_out 通す 範囲の内側 推奨どおり進めてよい "$STOP_URL"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "closed 11" ]
  [ "$(head -1 "$STUB_CFG/comment_400")" = "親の判断: 子 #11 通した — 範囲の内側 発言 d1 $STOP_URL" ]
}

@test "wait --resolve log: a statement that is not a question goes back to resumed, wakes nobody and sends nothing" {
  log_resolve_ready
  printf '判断: 問いではない\n理由: 完了の報告\n返事:\n記録: なし\n' > "$STUB_CFG/judge_out"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "closed 11" ]
  [ "$(rec_get 11 stop)" = resumed ]
  [ "$(rec_get 11 stop_uuid)" = d1 ]
  grep -qF '問いではない 11 完了の報告' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^judge 400 11 ')" -eq 1 ]
  [ "$(calls "--comment epic-resumed\$")" -eq 1 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ ! -e "$STUB_CFG/comment_400" ]
  [ ! -e "$STUB_CFG/comment_11" ]
}

@test "wait --resolve log: a restated question after the parent's reply reaches the judge as d2" {
  log_resolve_ready
  judge_says judge_out 主に上げる 主の判断が要る '' なし
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(jq -r .uuid "$STUB_CFG/judge_json")" = d1 ]
  # 親が返事を送ったあと、子が同じ問いを言い直す（新しい発言 d2）。判断には d2 が渡る
  rm -f "$STUB_CFG/judge_json"
  put_turn 11 parent 主の返事待ち 2
  put_chat 11 s1 "$(said d1 "$(ago 300)" 'ここに秘密の本文')" "$(turn_end "$(ago 299)")" "$(said d2 "$(ago 5)" '言い直した本文')" "$(turn_end "$(ago 4)")"
  gh_seq 11 open closed; printf '0\n' > "$STUB_CFG/ghcount_11"
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(jq -r .uuid "$STUB_CFG/judge_json")" = d2 ]
  [ "$(jq -r .text "$STUB_CFG/judge_json")" = '言い直した本文' ]
}

# 未回答の停止の記録（最後の入力より前）と needs-approval 付きの PR がある子 11（#1828）
unanswered_ready() {
  log_resolve_ready
  printf '0\n' > "$STUB_CFG/ghcount_11"
  export EPIC_DISPATCH_JUDGE="$PLUGIN_DIR/scripts/stop-judge.sh"
  jq -cn --arg t "$(ago 900)" '[{body: "子の停止: 主の返事待ち\n止まった理由: リスク許容の確認", author_association: "OWNER",
    html_url: "https://github.com/o/r/issues/11#issuecomment-9", created_at: $t}]' > "$STUB_CFG/comments_11"
  jq -cn '[{number: 9, body: "実装\n\nCloses #11", labels: [{name: "needs-approval"}]}]' > "$STUB_CFG/pr_out"
  put_chat 11 s1 "$(chat_line user "$(ago 600)" '親からの指示')" \
    "$(said d1 "$(ago 300)" "$1")" "$(turn_end "$(ago 300)")"
}

@test "wait --resolve log: a not-a-question over an unanswered stop record stays stopped-seen and the owner reply still reaches the child (#1828)" {
  for kind in model heading; do
    unanswered_ready 'リスク許容の背景を説明します'
    if [ "$kind" = model ]; then
      export EPIC_DISPATCH_JUDGE_CMD='printf "%s\n" "判断: 問いではない" "理由: 説明だけ" "返事: "'
    else
      unanswered_ready $'主がすること: なし\n作業を終えた。'
      export EPIC_DISPATCH_JUDGE_CMD='echo model-called >> "$STUB_LOG"; exit 1'
    fi
    run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
    [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
    [ "$output" = "stopped 11" ]
    [ "$(rec_get 11 stop)" = stopped-seen ]
    [ "$(calls '^model-called')" -eq 0 ]
    head -1 "$STUB_CFG/comment_11" | grep -qF '親の判断: 判断できなかった'
    run dispatch reply --as owner 400 11 'A で進めて'
    [ "$output" = "sent 11" ] || { echo "output=$output"; false; }
    rm -f "$STUB_CFG/comment_11"
  done
}

@test "wait --resolve log: completion headings use the real judge to dismiss without a model or reply" {
  for heading in '主がこのセッションで次にすること: なし' '主がすること: なし'; do
    log_resolve_ready
    printf '0\n' > "$STUB_CFG/ghcount_11"
    export EPIC_DISPATCH_JUDGE="$PLUGIN_DIR/scripts/stop-judge.sh"
    export EPIC_DISPATCH_JUDGE_CMD='echo model-called >> "$STUB_LOG"; exit 1'
    put_chat 11 s1 "$(said d1 "$(ago 300)" "$heading"$'\n作業を終えた。issue は開いたまま待つ。')" "$(turn_end "$(ago 300)")"
    run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
    [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
    [ "$output" = "closed 11" ]
    [ "$(rec_get 11 stop)" = resumed ]
    [ "$(rec_get 11 stop_uuid)" = d1 ]
    rec_get 11 stop_at | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}'
    [ "$(calls '^model-called')" -eq 0 ]
    [ "$(calls '^orca terminal send')" -eq 0 ]
    [ "$(calls '^gh issue comment')" -eq 0 ]
    [ ! -e "$STUB_CFG/comment_400" ]
    [ ! -e "$STUB_CFG/comment_11" ]
  done
}

@test "wait --resolve log: a not-a-question that cannot be written back still wakes the parent" {
  log_resolve_ready
  printf '判断: 問いではない\n理由: 完了の報告\n返事:\n記録: なし\n' > "$STUB_CFG/judge_out"
  printf 'mkdir %q\n' "$(rec_of 1122 11).lock" > "$STUB_CFG/judge_hook"
  EPIC_STATE_LOCK_TIMEOUT=0 run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "stopped 11" ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 判断できなかった" ]
  [ "$(sed -n 2p "$STUB_CFG/comment_11")" = "止まりの発言: d1" ]
}

@test "wait --resolve log: a plain work report (dependency_wait missing or false) whose stop-reason value starts with nashi is not stopped and never reaches the judge (#1714)" {
  local dw reason f
  for dw in missing false; do
    for reason in '止まった理由: なし（前提の issue を背景で見張っている）' '止まった理由: なし'; do
      make_stub orca
      make_judge
      set_current 400
      gh_seq 11 open open
      put_record 11
      put_turn 11 parent 作業報告
      f="$(rec_of 1122 11)"
      [ "$dw" = missing ] || { jq '.turn_state.dependency_wait=false' "$f" > "$f.tmp" && mv "$f.tmp" "$f"; }
      set_terms 11 term-a-11
      put_chat 11 s1 "$(said d1 "$(ago 300)" "$(printf '途中経過を保存した。\n%s\n状態: 作業報告 — 見張り中' "$reason")")" "$(turn_end "$(ago 300)")"
      : > "$STUB_LOG"
      run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
      [ "$status" -eq 2 ] || { echo "dw=$dw status=$status output=$output"; false; }
      ! printf '%s\n' "$output" | grep -q '^stopped' || return 1
      [ "$(rec_get 11 stop)" != stopped-seen ]
      [ "$(calls '^judge')" -eq 0 ]
    done
  done
}

@test "wait --resolve log: a dependency-wait work report (dependency_wait true) is the one work report that still counts as stopped (#1714 boundary)" {
  local f
  make_stub orca
  make_judge
  set_current 400
  gh_seq 11 open open
  put_record 11
  put_turn 11 parent 作業報告
  f="$(rec_of 1122 11)"
  jq '.turn_state.dependency_wait=true' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  set_terms 11 term-a-11
  put_chat 11 s1 "$(said d1 "$(ago 300)" "$(printf '登録した。\n止まった理由: 依存待ち: https://github.com/o/r/issues/5\n状態: 作業報告 — 待つ')")" "$(turn_end "$(ago 300)")"
  : > "$STUB_LOG"
  run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; false; }
  [ "$output" = "stopped 11" ]
  [ "$(calls '^judge')" -eq 0 ]
}

# --- dismiss ---
# spec: dev-workflow-develop（親は問いでない止まりを dismiss で再開に戻す）

@test "dismiss: a received stop goes back to resumed, keeps the uuid and time, and sends nothing" {
  make_stub orca
  put_record 11 stop=stopped-seen stop_uuid=d1 stop_at=2026-10-26T00:00:00Z
  run dispatch dismiss 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "dismissed 11" ]
  [ "$(rec_get 11 stop)" = resumed ]
  [ "$(rec_get 11 stop_uuid)" = d1 ]
  [ "$(rec_get 11 stop_at)" = 2026-10-26T00:00:00Z ]
  [ "$(calls "--comment epic-resumed\$")" -eq 1 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ "$(calls '^gh issue comment')" -eq 0 ]
}

@test "dismiss: a stop that was not received or has no uuid, and a child with no record, are skipped" {
  make_stub orca
  put_record 11 stop=stopped
  put_record 12 stop=stopped-seen stop_uuid=
  before="$(cat "$(rec_of 1122 11)" "$(rec_of 1122 12)")"
  run dispatch dismiss 11 12 13
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'skipped 11 not-stopped\nskipped 12 not-stopped\nskipped 13 not-stopped')" ]
  [ "$(cat "$(rec_of 1122 11)" "$(rec_of 1122 12)")" = "$before" ]
}

@test "dismiss: an unreadable record fails and is left as it is, and the other children still run" {
  make_stub orca
  put_record 11 stop=paused
  put_record 12 stop=stopped-seen stop_uuid=d2
  before="$(cat "$(rec_of 1122 11)")"
  run dispatch dismiss 11 12
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'failed 11 state-unreadable\ndismissed 12')" ]
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ]
}

@test "dismiss: two records for one child are ambiguous, and a locked record fails" {
  make_stub orca
  put_record 11 stop=stopped-seen stop_uuid=d1
  put_record 11 epic=oratta/claude-harness#1123 stop=stopped-seen stop_uuid=d1
  run dispatch dismiss 11
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 ambiguous-worktree" ]
  put_record 12 stop=stopped-seen stop_uuid=d2
  mkdir "$(rec_of 1122 12).lock"
  EPIC_STATE_LOCK_TIMEOUT=0 run dispatch dismiss 12
  [ "$status" -eq 1 ]
  [ "$output" = "failed 12" ]
  [ "$(rec_get 12 stop)" = stopped-seen ]
}

@test "dismiss: a bad child number prints usage, and no children is an error" {
  make_stub orca
  run dispatch dismiss x
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run dispatch dismiss
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "dismiss: the same statement is not judged again and is not pending" {
  log_resolve_ready
  put_record 11 stop=stopped-seen stop_uuid=d1
  run dispatch dismiss 11
  [ "$output" = "dismissed 11" ]
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "closed 11" ]
  [ "$(calls '^judge ')" -eq 0 ]
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dismiss: the child is back in the done inference" {
  infer_ready
  put_record 11 extra=1 stop=stopped-seen stop_uuid=d1
  run dispatch dismiss 11
  [ "$output" = "dismissed 11" ]
  run dispatch wait --interval 0 --timeout 60 --watch-done 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "done 11" ]
  [ "$(rec_get 11 status)" = done ]
}

# --- told ---
# spec: dev-workflow-develop（親は主に上げた止まりを told で記録に書く / told は書けない子を理由つきで返す）

@test "told: a received stop with the same uuid gets told_uuid and told_at, and nothing else changes" {
  make_stub orca
  put_record 11 stop=stopped-seen stop_uuid=d1 stop_at=2026-10-26T00:00:00Z
  run dispatch told 11 d1
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "told 11" ]
  [ "$(rec_get 11 told_uuid)" = d1 ]
  [[ "$(rec_get 11 told_at)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || false
  [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(rec_get 11 stop_uuid)" = d1 ]
  [ "$(rec_get 11 stop_at)" = 2026-10-26T00:00:00Z ]
  [ "$(calls '^orca ')" -eq 0 ]
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "told: a different or empty stop uuid is skipped as uuid-mismatch and the record is unchanged" {
  make_stub orca
  put_record 11 stop=stopped-seen stop_uuid=d2
  put_record 12 stop=stopped-seen stop_uuid=
  before="$(cat "$(rec_of 1122 11)" "$(rec_of 1122 12)")"
  run dispatch told 11 d1
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11 uuid-mismatch" ]
  run dispatch told 12 d1
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 12 uuid-mismatch" ]
  [ "$(cat "$(rec_of 1122 11)" "$(rec_of 1122 12)")" = "$before" ]
}

@test "told: a resumed stop, a done child and a child with no record are skipped as not-stopped" {
  make_stub orca
  put_record 11 stop=resumed stop_uuid=d1
  put_record 12 stop=stopped-seen stop_uuid=d1 status=done
  before="$(cat "$(rec_of 1122 11)" "$(rec_of 1122 12)")"
  run dispatch told 11 d1
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 11 not-stopped" ]
  run dispatch told 12 d1
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 12 not-stopped" ]
  run dispatch told 13 d1
  [ "$status" -eq 0 ]
  [ "$output" = "skipped 13 not-stopped" ]
  [ "$(cat "$(rec_of 1122 11)" "$(rec_of 1122 12)")" = "$before" ]
}

@test "told: an unreadable record fails, two records are ambiguous, and a locked record fails" {
  make_stub orca
  put_record 11 stop=stopped-seen stop_uuid=d1
  printf '{\n' > "$(rec_of 1122 11)"
  run dispatch told 11 d1
  [ "$status" -eq 1 ]
  [ "$output" = "failed 11 state-unreadable" ]
  [ "$(cat "$(rec_of 1122 11)")" = "{" ]
  put_record 12 stop=stopped-seen stop_uuid=d2
  put_record 12 epic=oratta/claude-harness#1123 stop=stopped-seen stop_uuid=d2
  run dispatch told 12 d2
  [ "$status" -eq 1 ]
  [ "$output" = "failed 12 ambiguous-worktree" ]
  put_record 13 stop=stopped-seen stop_uuid=d3
  mkdir "$(rec_of 1122 13).lock"
  EPIC_STATE_LOCK_TIMEOUT=0 run dispatch told 13 d3
  [ "$status" -eq 1 ]
  [ "$output" = "failed 13" ]
  [ "$(rec_get 13 told_uuid)" = null ]
}

@test "told: a wrong number of arguments, a bad child and an empty uuid print usage" {
  make_stub orca
  put_record 11 stop=stopped-seen stop_uuid=d1
  for args in "11" "11 d1 d2" "x d1"; do
    # shellcheck disable=SC2086
    run dispatch told $args
    [ "$status" -eq 1 ]
    [ -z "$output" ]
  done
  run dispatch told 11 ""
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'epic-dispatch.sh told <child> <uuid>' "$BATS_TEST_TMPDIR/stderr"
  [ "$(rec_get 11 told_uuid)" = null ]
}

@test "told: no jq is an error with empty stdout" {
  make_stub orca
  put_record 11 stop=stopped-seen stop_uuid=d1
  run dispatch_nojq told 11 d1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "child-log: no children or no jq is an error with empty stdout" {
  make_stub orca
  set_current 400
  run dispatch child-log
  [ "$status" -eq 1 ]
  put_record 11
  run dispatch_nojq child-log 11
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

# spec: dev-workflow-develop（エピックの親は主への報告の最後に、全部の子と親自身の状態表を付ける）

@test "epic.md: the status table is specified with its columns, placement, channel rule and the conversation-log check" {
  e="$(section '主への報告' "$PLUGIN_DIR/skills/develop/references/epic-loop.md")"
  local table
  table="$(printf '%s\n' "$e" | grep -F '**状態表**:')"
  grep -qF '主に聞くことがあるか、子の状態が前回から変わった報告にだけ付ける' <<<"$table"
  grep -qF 'issue 番号・内容・ステータス・確認内容・推奨・答え方' <<<"$e"
  grep -qF '報告の区切りより下に置く' <<<"$table"
  grep -qF '両方式の報告は `~/.claude/output-styles/readable.md` 節 3 に従い' <<<"$e"
  grep -qF '区切りより上の依頼は最優先の 1 件' <<<"$table"
  grep -qF '依頼が無ければ `アクション:` は書かない' <<<"$table"
  ! grep -qF '区切りより上の本文の最後の行' <<<"$e" || return 1
  grep -qF '前回の報告から片付いたもの' <<<"$e"
  grep -qF '`scripts/epic-dispatch.sh child-log <子>...` で会話ログ末尾を読む' <<<"$e"
  grep -qF '会話ログを優先する' <<<"$e"
  grep -qF '`確かめられなかった`' <<<"$e"
  grep -qF 'チャンネル以外の画面やタブは書かない' <<<"$e"
  ! grep -qF 'MUST NOT 置き換え' <<<"$e" || return 1
}

@test "epic.md: not-yet-launched children are not passed to child-log, URLs below the table are limited, and child-log takes owner/repo#N" {
  e="$EPIC"
  grep -qF '（`launch` に渡した子。別リポジトリは `<owner>/<repo>#N`）' "$e"
  grep -qF '`未起動（<理由>）`' "$e"
  grep -qF '子の停止の記録の URL は、1 行目で聞く 1 件にだけ書き' "$e"
  grep -qF '`dismiss`・`adopt`・`child-log` に渡す' "$e"
  ! grep -qF '答えが要る子の issue（または停止の記録）の URL' "$e" || return 1
}


@test "epic.md: old-parent table and child-log exception is narrow and includes record failure (#1385)" {
  local table p7 word
  table="$(run_section | grep '^\*\*状態表\*\*')"
  for word in 'reply-after-idle.md' '旧親' '記録失敗時の停止報告を含む' '状態表と `child-log` 確認を省き' '通常の報告や短時間の通知・返事の処理後はこの例外に含めない'; do
    grep -qF "$word" <<<"$table" || return 1
  done
  p7="$(epic_step 7)"
  grep -qF '復元→ログ確認→区切りより下の状態表の順' <<<"$p7"
}

# Existing-session keepalive must never use the launch/deliver fallback.
orca_keepalive() { PATH="$STUB_BIN:/usr/bin:/bin" bash "$PLUGIN_DIR/scripts/epic-launch-orca.sh" "$@" 2>"$BATS_TEST_TMPDIR/stderr"; }
keepalive_orca_setup() {
  make_stub orca
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"claude"}]}}' > "$STUB_CFG/tlist_json_11"
  orca_screen '────────────────
❯
────────────────
? for shortcuts'
}
orca_screen() { jq -cn --arg s "$1" --arg d "${2-}" '{result:{terminal:{source:"screen",tail:($s|split("\n")),draft:$d}}}' > "$STUB_CFG/screen"; }


# Captured with Orca 1.4.263, 2026-11-21:
# orca terminal read --terminal <handle> --screen --json
# IDs, conversation and custom statusline text anonymized; JSON types and frame retained.
orca_measured_screen() {
  cat > "$STUB_CFG/screen" <<'JSON'
{
  "id": "read-fixture",
  "ok": true,
  "result": {
    "terminal": {
      "handle": "term-fixture",
      "status": "running",
      "tail": [
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "[conversation omitted]",
        "──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────",
        "❯",
        "──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────",
        "[custom statusline]",
        "[custom statusline]",
        "[custom statusline]",
        "[custom statusline]",
        "  ⏵⏵ bypass permissions on · 1 shell · ← 3 agents · ↓ to manage"
      ],
      "truncated": false,
      "limited": false,
      "oldestCursor": "0",
      "nextCursor": "2",
      "latestCursor": "2",
      "returnedLineCount": 31,
      "tailRows": [
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 188
        },
        {
          "wrapped": false,
          "trailingSpaces": 1
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 1
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 1
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 2
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 1
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 1
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        },
        {
          "wrapped": false,
          "trailingSpaces": 0
        }
      ],
      "source": "screen"
    }
  },
  "_meta": {
    "runtimeId": "runtime-fixture"
  }
}
JSON
}

@test "keepalive orca: measured bypass frame supports statuslines and preserves all input" {
  keepalive_orca_setup
  for kind in ready same-line multiline blank-line dim busy dialog stale multiple; do
    orca_measured_screen
    python3 - "$STUB_CFG/screen" "$kind" <<'PYCODE'
import json, sys
p, kind = sys.argv[1:]
d = json.load(open(p)); rows = d["result"]["terminal"]["tail"]
i = rows.index("❯")
if kind == "same-line": rows[i] = "❯ human"
if kind == "multiline": rows[i:i+1] = ["❯ one", " two"]
if kind == "blank-line": rows[i:i+1] = ["❯", "", " human"]
if kind == "dim": rows[i] = "❯ \x1b[2msuggestion\x1b[0m"
if kind == "busy": rows.insert(0, "✽ Working… (1s · thinking)")
if kind == "dialog": rows.insert(0, "Enter to confirm")
if kind == "stale": rows.append("user@host %")
if kind == "multiple": rows[:0] = rows[i-1:i+2]
json.dump(d, open(p, "w"))
PYCODE
    echo 0 > "$STUB_CFG/readcount"
    : > "$STUB_LOG"
    case "$kind" in
      ready) expected=sent ;;
      busy|dialog) expected="skipped $kind" ;;
      stale|multiple) expected='skipped unknown-state' ;;
      *) expected='skipped input-not-empty' ;;
    esac
    run orca_keepalive keepalive /work/issue-11 reserved
    echo "$kind: $output" >&3
    [ "$status" -eq 0 ]; [ "$output" = "$expected" ]
    if [ "$kind" != ready ]; then [ "$(calls '^orca terminal send ')" -eq 0 ]; fi
  done
}

# Orca 1.4.263 observation (2026-11-21), `orca terminal read --terminal <handle> --screen --json`:
# anonymized waiting line, footer and agent list; frame/statuslines from read above.
orca_measured_agent_screen() {
  orca_measured_screen
  python3 - "$STUB_CFG/screen" "${1-waiting}" <<'PYCODE'
import json, sys
p, kind = sys.argv[1:]
d = json.load(open(p)); t = d["result"]["terminal"]; rows = t["tail"]
rows[-1] = "  ⏵⏵ bypass permissions on (shift+tab to cycle) · ← 3 agents · ↓ to manage"
rows += ["  ⏺ main", "  ◯ child-1  Waiting for parent reply     10s · ↓ 45.7k tokens"]
if kind == "waiting": rows.insert(0, "✻ Waiting for 1 background agent to finish")
if kind == "plural": rows.insert(0, "✻ Waiting for 2 background agents to finish")
if kind == "same-line": rows[rows.index("❯")] = "❯ human"
if kind == "multiline":
    i = rows.index("❯"); rows[i:i+1] = ["❯", "", " human"]
if kind == "draft": t["draft"] = "human"
if kind == "unknown": rows.append("  unknown agent list layout")
if kind == "shell": rows.append("user@host %")
if kind == "missing-main": rows.remove("  ⏺ main")
if kind == "multiple":
    i = rows.index("❯"); rows[:0] = rows[i-1:i+2]
t["returnedLineCount"] = len(rows)
t["tailRows"] = [{"wrapped": False, "trailingSpaces": 0} for _ in rows]
json.dump(d, open(p, "w"))
PYCODE
}

@test "keepalive orca: measured background agent wait is busy without spinner or interrupt" {
  keepalive_orca_setup
  for kind in waiting plural; do
    orca_measured_agent_screen "$kind"
    run orca_keepalive keepalive /work/issue-11 reserved
    echo "$kind: $output" >&3
    [ "$status" -eq 0 ]; [ "$output" = 'skipped busy' ]
    [ "$(calls '^orca terminal send ')" -eq 0 ]
  done
}

# Anonymized from 11 real Orca 1.4.263 screens (2026-11-21): 4 stopped children whose history
# keeps an old wait line, and 7 children that were still waiting. Args: history lines, separated by "|".
orca_history_screen() {
  local hist="$1" frame
  frame='──────────────
❯
──────────────
  .../workspaces/example/task Opus oratta/task
  Context 80%  │  Cache 95%
  ⏵⏵ bypass permissions on (shift+tab to cycle) · 1 shell'
  orca_screen "$(printf '%s\n%s' "${hist//|/$'\n'}" "$frame")"
}
W='✻ Waiting for 1 background agent to finish'
D='✻ Worked for 21m 1s · done 8:51 AM · 1 shell still running'
R='※ recap: summary of the work. (turn off recaps in /config)'

@test "keepalive orca: stale wait lines are released only by a later known completion line" {
  keepalive_orca_setup
  local cases=(
    "ready|conv|$W|conv|$D"
    "ready|$W|conv|✻ Churned for 40s · done 8:47 AM"
    "ready|$W|✻ Brewed for 1h 2m 3s · done 12:05 PM · 2 shells still running"
    "ready|$W|✻ Sautéed for 45s · done 8:43 AM|$R"
    "ready|$W|$D||$R|"
    "ready|✻ Cogitated for 3s · done 8:00 AM|✻ Baked for 3s · done 8:01 AM|✻ Cooked for 3s · done 8:02 AM|✻ Crunched for 3s · done 8:03 AM"
    "skipped busy|conv|$W"
    "skipped busy|$W|✻ Waiting for 5 background agents to finish"
    "skipped busy|✻ Churned for 1m · done 8:00 AM|conv|✻ Waiting for 5 background agents to finish"
    "skipped busy|$W|⏺ Background command finished"
    "skipped busy|$W||"
    "skipped busy|$W|✻ Thinking about it"
    "skipped busy|$W|conv with done 8:51 AM text"
    "skipped busy|$W|✻ Pondered for 3s · done 8:51 AM"
    "skipped busy|$W|✻ Worked for 3s · done 8:51 AM extra"
    "skipped busy|$D|$W"
    "skipped busy|$W|$D|$W"
    "skipped unknown-state|$W|$D|⏺ Background command finished"
    "skipped unknown-state|$W|$D|$R|⏺ unknown notice"
  )
  local c reason hist
  for c in "${cases[@]}"; do
    reason="${c%%|*}"; hist="${c#*|}"
    orca_history_screen "$hist"
    sed -n '/^keepalive_screen_reason() {$/,/^}$/p' "$PLUGIN_DIR/scripts/epic-launch-orca.sh" > "$BATS_TEST_TMPDIR/classifier.sh"
    run bash -c 'source "$1"; keepalive_screen_reason "$(cat "$2")" orca' _ "$BATS_TEST_TMPDIR/classifier.sh" "$STUB_CFG/screen"
    echo "$hist: $output" >&3
    [ "$status" -eq 0 ]; [ "$output" = "$reason" ]
    echo 0 > "$STUB_CFG/readcount"; : > "$STUB_LOG"
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 0 ]
    if [ "$reason" = ready ]; then
      [ "$output" = sent ]; [ "$(calls '^orca terminal send ')" -eq 1 ]
    else
      [ "$output" = "$reason" ]; [ "$(calls '^orca terminal send ')" -eq 0 ]
    fi
  done
}

@test "keepalive orca: a wait line inside or after the frame is busy even with an earlier completion" {
  keepalive_orca_setup
  sed -n '/^keepalive_screen_reason() {$/,/^}$/p' "$PLUGIN_DIR/scripts/epic-launch-orca.sh" > "$BATS_TEST_TMPDIR/classifier.sh"
  orca_screen "$D
──────────────
❯
$W
──────────────
  ⏵⏵ bypass permissions on (shift+tab to cycle)
  ⏵⏵ bypass permissions on"
  run bash -c 'source "$1"; keepalive_screen_reason "$(cat "$2")" orca' _ "$BATS_TEST_TMPDIR/classifier.sh" "$STUB_CFG/screen"
  [ "$output" != ready ]
  orca_screen "$D
──────────────
❯
──────────────
$W
  ⏵⏵ bypass permissions on (shift+tab to cycle)"
  run bash -c 'source "$1"; keepalive_screen_reason "$(cat "$2")" orca' _ "$BATS_TEST_TMPDIR/classifier.sh" "$STUB_CFG/screen"
  [ "$output" != ready ]
}

@test "keepalive orca: stale wait with no frame or several frames never reaches ready" {
  keepalive_orca_setup
  sed -n '/^keepalive_screen_reason() {$/,/^}$/p' "$PLUGIN_DIR/scripts/epic-launch-orca.sh" > "$BATS_TEST_TMPDIR/classifier.sh"
  orca_screen "$W
$D
? for shortcuts"
  run bash -c 'source "$1"; keepalive_screen_reason "$(cat "$2")" orca' _ "$BATS_TEST_TMPDIR/classifier.sh" "$STUB_CFG/screen"
  [ "$output" = 'skipped unknown-state' ]
  orca_screen "$W
$D
──────────────
❯
──────────────
──────────────
❯
──────────────
? for shortcuts"
  run bash -c 'source "$1"; keepalive_screen_reason "$(cat "$2")" orca' _ "$BATS_TEST_TMPDIR/classifier.sh" "$STUB_CFG/screen"
  [ "$output" = 'skipped unknown-state' ]
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$output" = 'skipped unknown-state' ]; [ "$(calls '^orca terminal send ')" -eq 0 ]
}

# Synthetic delivery regressions based on the history fixture; not real send/cache evidence.
@test "keepalive orca: completed wait history and echo permit only new foreground execution after send" {
  keepalive_orca_setup
  echo '{"result":{"provider":"unsupported"}}' > "$STUB_CFG/send_json_term-11"
  local marker
  for marker in '✽ Working… (1s · thinking)' 'esc to interrupt'; do
    orca_history_screen "$W|$D|❯ reserved|$marker"
    cp "$STUB_CFG/screen" "$STUB_CFG/screen_3"
    orca_history_screen "$W|$D"
    echo 0 > "$STUB_CFG/readcount"; : > "$STUB_LOG"
    run orca_keepalive keepalive /work/issue-11 reserved
    echo "$marker: $output" >&3
    [ "$status" -eq 0 ]; [ "$output" = sent ]
    [ "$(calls '^orca terminal read .*--screen.*--json')" -eq 3 ]
    [ "$(calls '^orca terminal send .*--text reserved --enter ')" -eq 1 ]
    [ "$(calls '^orca ')" -eq 5 ] # list + two pre-reads + send + post-read only
  done
}

@test "keepalive orca: completed wait echo and unknown footer never authorize a pre-send" {
  keepalive_orca_setup
  local kind
  for kind in echo unknown-footer; do
    orca_history_screen "$W|$D|❯ reserved"
    if [ "$kind" = unknown-footer ]; then
      orca_screen '──────────────
❯
──────────────
unknown footer'
    fi
    echo 0 > "$STUB_CFG/readcount"; : > "$STUB_LOG"
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 0 ]; [ "$output" = 'skipped unknown-state' ]
    [ "$(calls '^orca terminal send ')" -eq 0 ]
  done
}

@test "keepalive orca: completed wait echo cannot bypass any other delivery condition" {
  keepalive_orca_setup
  echo '{"result":{"provider":"unsupported"}}' > "$STUB_CFG/send_json_term-11"
  local kind
  for kind in echo background normal multiline dim draft no-frame multiple unknown-footer dialog source malformed; do
    orca_history_screen "$W|$D|❯ reserved|esc to interrupt"
    python3 - "$STUB_CFG/screen" "$kind" <<'PYCODE'
import json, sys
p, kind = sys.argv[1:]
d = json.load(open(p)); t = d["result"]["terminal"]; rows = t["tail"]
if kind == "echo": rows.remove("esc to interrupt")
if kind == "background": rows[rows.index("esc to interrupt")] = "✻ Waiting for 2 background agents to finish"
if kind == "normal": rows[rows.index("❯")] = "❯ human"
if kind == "multiline": rows[rows.index("❯")] = "❯\n\n human\n continued"
if kind == "dim": rows[rows.index("❯")] = "❯ \x1b[2msuggestion\x1b[0m"
if kind == "draft": t["draft"] = "human"
if kind == "no-frame": rows[:] = rows[:4]
if kind == "multiple": rows += ["──────────────", "❯", "──────────────", "? for shortcuts"]
if kind == "unknown-footer": rows[-1] = "unknown footer"
if kind == "dialog": rows.insert(0, "Enter to confirm")
if kind == "source": t["source"] = "stream"
if kind == "malformed": t["tail"] = [False]
json.dump(d, open(p, "w"))
PYCODE
    cp "$STUB_CFG/screen" "$STUB_CFG/screen_3"
    orca_history_screen "$W|$D"
    echo 0 > "$STUB_CFG/readcount"; : > "$STUB_LOG"
    run orca_keepalive keepalive /work/issue-11 reserved
    echo "$kind: $output" >&3
    [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
    [ "$(calls '^orca terminal send .*--text reserved --enter ')" -eq 1 ]
    [ "$(calls '^orca terminal read .*--screen.*--json')" -eq 3 ]
    [ "$(calls '^orca ')" -eq 5 ]
    if [ "$kind" = malformed ]; then
      grep -q 'failed observe shape' "$BATS_TEST_TMPDIR/stderr"
    fi
  done
}

@test "keepalive orca: after send a wait line alone is failed send, never resent" {
  keepalive_orca_setup
  echo '{"result":{"provider":"unsupported"}}' > "$STUB_CFG/send_json_term-11"
  orca_history_screen "$W"
  cp "$STUB_CFG/screen" "$STUB_CFG/screen_3"
  keepalive_orca_setup
  echo 0 > "$STUB_CFG/readcount"; : > "$STUB_LOG"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
}

@test "keepalive orca: measured agent list preserves idle frame and rejects input or unknown suffix" {
  keepalive_orca_setup
  for kind in ready same-line multiline draft unknown shell missing-main multiple; do
    orca_measured_agent_screen "$kind"
    echo 0 > "$STUB_CFG/readcount"
    : > "$STUB_LOG"
    # Verify the classifier's ready result as well as the real keepalive path.
    sed -n '/^keepalive_screen_reason() {$/,/^}$/p' "$PLUGIN_DIR/scripts/epic-launch-orca.sh" > "$BATS_TEST_TMPDIR/classifier.sh"
    case "$kind" in
      ready) reason=ready; expected=sent ;;
      same-line|multiline|draft) reason='skipped input-not-empty'; expected="$reason" ;;
      *) reason='skipped unknown-state'; expected="$reason" ;;
    esac
    run bash -c 'source "$1"; keepalive_screen_reason "$(cat "$2")" orca' _ "$BATS_TEST_TMPDIR/classifier.sh" "$STUB_CFG/screen"
    echo "$kind: $output" >&3
    [ "$status" -eq 0 ]; [ "$output" = "$reason" ]
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 0 ]; [ "$output" = "$expected" ]
    if [ "$kind" = ready ]; then
      [ "$(calls '^orca terminal send ')" -eq 1 ]
    else
      [ "$(calls '^orca terminal send ')" -eq 0 ]
    fi
  done
}

@test "keepalive orca: agent panel reobservation still requires foreground execution and empty input" {
  keepalive_orca_setup
  echo '{"result":{"provider":"unsupported"}}' > "$STUB_CFG/send_json_term-11"
  for kind in waiting ready busy input; do
    orca_measured_agent_screen "$kind"
    if [ "$kind" = busy ] || [ "$kind" = input ]; then
      jq '.result.terminal.tail |= (["esc to interrupt"] + .)' "$STUB_CFG/screen" > "$STUB_CFG/modified"
      mv "$STUB_CFG/modified" "$STUB_CFG/screen"
    fi
    if [ "$kind" = input ]; then
      jq '.result.terminal.tail |= map(if . == "❯" then "❯ human" else . end)' "$STUB_CFG/screen" > "$STUB_CFG/modified"
      mv "$STUB_CFG/modified" "$STUB_CFG/screen"
    fi
    cp "$STUB_CFG/screen" "$STUB_CFG/screen_3"
    keepalive_orca_setup
    echo 0 > "$STUB_CFG/readcount"
    : > "$STUB_LOG"
    run orca_keepalive keepalive /work/issue-11 reserved
    echo "$kind: $output" >&3
    if [ "$kind" = busy ]; then
      [ "$status" -eq 0 ]; [ "$output" = sent ]
    else
      [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
    fi
    [ "$(calls '^orca terminal send ')" -eq 1 ]
    [ "$(calls '^orca terminal read ')" -eq 3 ]
  done
}

@test "keepalive orca: malformed read shapes diagnose fields without echoing observation" {
  keepalive_orca_setup
  for raw in broken null '[]' '{}' '{"result":null}' '{"result":{"terminal":[]}}' '{"result":{"terminal":{"tail":null}}}' '{"result":{"terminal":{"tail":[false]}}}' '{"result":{"terminal":{"tail":[],"draft":false}}}'; do
    printf '%s' "$raw" > "$STUB_CFG/screen"
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 1 ]; [ "$output" = 'failed observe' ]
    grep -q 'failed observe shape.*result.terminal' "$BATS_TEST_TMPDIR/stderr"
  done
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "keepalive orca: absent stream and unavailable sources never authorize sending" {
  keepalive_orca_setup
  for source in absent stream screen-unavailable; do
    orca_screen 'ignored'
    jq --arg s "$source" '.result.terminal |= (if $s == "absent" then del(.source) else .source=$s end)' "$STUB_CFG/screen" > "$STUB_CFG/screen.tmp"
    mv "$STUB_CFG/screen.tmp" "$STUB_CFG/screen"
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 0 ]; [ "$output" = 'skipped unknown-state' ]
  done
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "keepalive orca: nested turn_started succeeds but accepted queued and failed send do not" {
  keepalive_orca_setup
  echo '{"result":{"receipt":{"stages":["input_accepted","turn_started"]}}}' > "$STUB_CFG/send_json_term-11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  for receipt in '{"result":{"stages":["input_accepted"]}}' '{"result":{"stages":["queued"]}}'; do
    echo "$receipt" > "$STUB_CFG/send_json_term-11"
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  done
  echo '{"result":{"stages":["turn_started"]}}' > "$STUB_CFG/send_json_term-11"
  echo 1 > "$STUB_CFG/send_exit_term-11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  [ "$(calls '^orca terminal send ')" -eq 4 ]
}

@test "keepalive orca: reobservation requires busy and independently proven empty input" {
  keepalive_orca_setup
  echo '{"result":{"provider":"unsupported"}}' > "$STUB_CFG/send_json_term-11"
  for kind in empty input draft no-frame dialog malformed; do
    orca_screen '✽ Working… (1s · thinking)
────────────────
❯
────────────────
? for shortcuts'
    case "$kind" in
      input) orca_screen 'esc to interrupt
────────────────
❯
 human
────────────────
? for shortcuts' ;;
      draft) orca_screen 'esc to interrupt
────────────────
❯
────────────────
? for shortcuts' human ;;
      no-frame) orca_screen 'esc to interrupt' ;;
      dialog) orca_screen 'esc to interrupt
Enter to confirm' ;;
      malformed) echo broken > "$STUB_CFG/screen" ;;
    esac
    cp "$STUB_CFG/screen" "$STUB_CFG/screen_3"
    keepalive_orca_setup
    echo 0 > "$STUB_CFG/readcount"
    : > "$STUB_LOG"
    run orca_keepalive keepalive /work/issue-11 reserved
    if [ "$kind" = empty ]; then
      [ "$status" -eq 0 ]; [ "$output" = sent ]
    else
      [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
    fi
    if [ "$kind" = malformed ]; then
      grep -q 'failed observe shape' "$BATS_TEST_TMPDIR/stderr"
    fi
    [ "$(calls '^orca terminal send ')" -eq 1 ]
    [ "$(calls '^orca terminal read ')" -eq 3 ]
    [ "$(calls '^orca .*create\|^orca .*close\|^orca terminal wait')" -eq 0 ]
  done
}

@test "keepalive orca: sends once to idle empty screen and verifies unsupported provider by reobservation" {
  keepalive_orca_setup
  echo '{"result":{"provider":"unsupported"}}' > "$STUB_CFG/send_json_term-11"
  orca_screen '✽ Working… (1s · thinking)
────────────────
❯
────────────────
? for shortcuts'
  cp "$STUB_CFG/screen" "$STUB_CFG/screen_3"
  keepalive_orca_setup
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
  [ "$(calls '^orca terminal read .*--screen.*--json')" -eq 3 ]
  [ "$(calls '^orca .*create\|^orca .*close\|^orca terminal wait')" -eq 0 ]
}

@test "keepalive orca: rejects busy dialog draft and unknown screens without sending" {
  keepalive_orca_setup
  for reason in busy dialog input-not-empty unknown-state; do
    case "$reason" in
      busy) orca_screen '✽ Working… (1s · thinking)
────────────────
❯
────────────────
? for shortcuts' ;;
      dialog) orca_screen '────────────────
❯
Enter to select · ↑/↓ to navigate' ;;
      input-not-empty) orca_screen '────────────────
❯
────────────────
? for shortcuts' '進捗どう？' ;;
      unknown-state) orca_screen 'shell $' ;;
    esac
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 0 ]; [ "$output" = "skipped $reason" ]
  done
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "keepalive orca: continuation input with empty draft never sends" {
  keepalive_orca_setup
  orca_screen '────────────────
❯
  許容する。次の確認を待ってください
────────────────
? for shortcuts'
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped input-not-empty' ]
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "keepalive orca: shell below stale Claude footer never sends" {
  keepalive_orca_setup
  orca_screen '────────────────
❯
────────────────
? for shortcuts
user@host work %'
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped unknown-state' ]
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "keepalive orca: rechecks input, handles missing ambiguous broken and failed observations" {
  keepalive_orca_setup
  orca_screen '────────────────
❯
────────────────
? for shortcuts' human
  cp "$STUB_CFG/screen" "$STUB_CFG/screen_2"
  orca_screen '────────────────
❯
────────────────
? for shortcuts'
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped input-not-empty' ]
  [ "$(calls '^orca terminal send ')" -eq 0 ]
  echo '{"result":{"terminals":[]}}' > "$STUB_CFG/tlist_json_11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped no-terminal' ]
  echo '{"result":{"terminals":[{"handle":"a"},{"handle":"b"}]}}' > "$STUB_CFG/tlist_json_11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped ambiguous-terminal' ]
  keepalive_orca_setup
  echo 1 > "$STUB_CFG/read_exit"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed observe' ]
  echo broken > "$STUB_CFG/tlist_json_11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed terminal-list' ]
  echo '{"result":{"terminals":[false]}}' > "$STUB_CFG/tlist_json_11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed terminal-list' ]
  run orca_keepalive keepalive only-one
  [ "$status" -eq 2 ]; [ -z "$output" ]
}

@test "keepalive orca: one unidentified terminal is chosen by its input frame and still observed twice (#1598)" {
  keepalive_orca_setup
  echo '{"result":{"terminals":[{"handle":"term-11","title":"flatmate #2217 burn モード開発","agentIdentity":null}]}}' > "$STUB_CFG/tlist_json_11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; cat "$STUB_LOG"; false; }
  [ "$output" = 'sent' ]
  [ "$(calls '^orca terminal read --terminal term-11 --screen --json$')" -eq 3 ]
  [ "$(calls '^orca terminal send --terminal term-11 ')" -eq 1 ]
  # the second pre-send observation is not skipped: input typed there stops the send
  : > "$STUB_LOG"; rm -f "$STUB_CFG/readcount"
  orca_screen "$SESSION_FRAME" human
  cp "$STUB_CFG/screen" "$STUB_CFG/screen_3"
  orca_screen "$SESSION_FRAME"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped input-not-empty' ]
  [ "$(calls '^orca terminal read')" -eq 3 ]
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "keepalive orca: one unidentified terminal without the input frame skips, and a failed read is failed observe (#1598)" {
  for kind in no-frame shell-below source; do
    keepalive_orca_setup
    : > "$STUB_LOG"; rm -f "$STUB_CFG/readcount" "$STUB_CFG/read_exit"
    echo '{"result":{"terminals":[{"handle":"term-11","title":"flatmate #2217 burn モード開発","agentIdentity":null}]}}' > "$STUB_CFG/tlist_json_11"
    case "$kind" in
      no-frame) orca_screen 'user@host work %' ;;
      shell-below) orca_screen "$SESSION_FRAME
user@host work %" ;;
      source) orca_screen "$SESSION_FRAME"
        jq '.result.terminal.source = "buffer"' "$STUB_CFG/screen" > "$STUB_CFG/screen.tmp"
        mv "$STUB_CFG/screen.tmp" "$STUB_CFG/screen" ;;
    esac
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 0 ] || { echo "kind=$kind status=$status output=$output"; false; }
    [ "$output" = 'skipped ambiguous-terminal' ] || { echo "kind=$kind output=$output"; false; }
    [ "$(calls '^orca terminal read')" -eq 1 ]
    [ "$(calls '^orca terminal send ')" -eq 0 ]
  done
  for kind in read-fail broken; do
    keepalive_orca_setup
    : > "$STUB_LOG"; rm -f "$STUB_CFG/readcount" "$STUB_CFG/read_exit"
    echo '{"result":{"terminals":[{"handle":"term-11","title":"flatmate #2217 burn モード開発","agentIdentity":null}]}}' > "$STUB_CFG/tlist_json_11"
    case "$kind" in
      read-fail) echo 1 > "$STUB_CFG/read_exit" ;;
      broken) echo broken > "$STUB_CFG/screen" ;;
    esac
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 1 ] || { echo "kind=$kind status=$status output=$output"; false; }
    [ "$output" = 'failed observe' ] || { echo "kind=$kind output=$output"; false; }
    [ "$(calls '^orca terminal read')" -eq 1 ]
    [ "$(calls '^orca terminal send ')" -eq 0 ]
  done
  # two unidentified terminals are not read
  keepalive_orca_setup
  : > "$STUB_LOG"
  echo '{"result":{"terminals":[{"handle":"a","title":"x"},{"handle":"b","title":"y"}]}}' > "$STUB_CFG/tlist_json_11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped ambiguous-terminal' ]
  [ "$(calls '^orca terminal read')" -eq 0 ]
}

@test "keepalive orca: unconfirmed send fails without retry; background shell does not block" {
  keepalive_orca_setup
  orca_screen '· 1 shell still running
────────────────
❯
────────────────
? for shortcuts'
  echo '{"result":{"provider":"unsupported"}}' > "$STUB_CFG/send_json_term-11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
}

@test "keepalive verification: parent procedure separates real send cache evidence and unobserved footers" {
  run python3 - "$PLUGIN_DIR/skills/develop/references/epic-keepalive-watch.md" <<'PYCODE'
from pathlib import Path
import sys
text = Path(sys.argv[1]).read_text()
for term in ["skipped busy", "正しい非送信", "15万トークン未満", "前景が入力待ち",
             "通常の声かけ条件", "候補が無ければ", "実機確認は未完了", "#1728", "#1732",
             "fixture", "代替しない",
             "10件", "すべてbypass", "非bypass", "未確認・未対応", "認識範囲を広げない",
             "plugins/dev-workflow/changes/1752.md"]:
    assert term in text, term
record = (Path(sys.argv[1]).parents[3] / "changes/1752.md").read_text()
for term in ["識別子", "会話量", "入力待ちの根拠", "send 結果", "予約文への返事",
             "cache_read_input_tokens", "会話量の比較", "生ログ", "repo に置かず",
             "LLM_LOG_DIR", "未設定なら確認",
             "Orca 1.4.269", "2026-11-23", "10件", "非bypass候補0件", "truncated=false",
             "orca terminal list --limit 100 --json", "orca terminal read --terminal <handle> --screen --json"]:
    assert term in record, term
PYCODE
  [ "$status" -eq 0 ]
}

@test "keepalive launch: orca start and deliver relaunch disable prompt suggestions" {
  make_stub orca
  run orca_keepalive start /work/issue-11 'cld --model sonnet' prompt 11
  [ "$status" -eq 0 ]
  grep -qF -- '--prompt-suggestions false' "$STUB_CFG/tcmd_11"
  run orca_keepalive deliver /work/issue-12 1 text 'claude' prompt
  [ "$status" -eq 0 ]
  grep -qF -- '--prompt-suggestions false' "$STUB_CFG/tcmd_12"
}


# Controlled wall clock: cache age includes sleeping time, independent of SECONDS.
keepalive_wait_setup() {
  keepalive_orca_setup
  set_current 400
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  export KEEPALIVE_TEST_NOW=2000000000
  cat > "$STUB_BIN/date" <<'DATE'
#!/bin/bash
if [ "$*" = '+%s' ]; then echo "$KEEPALIVE_TEST_NOW"; else /bin/date "$@"; fi
DATE
  chmod +x "$STUB_BIN/date"
  stop_fixture 3600
  echo '[]' > "$STUB_CFG/comments_1122"
  gh_seq 11 open closed
  keepalive_chat 3000
}
stop_fixture() {
  python3 - "$STUB_CFG/comments_11" "$KEEPALIVE_TEST_NOW" "$1" <<'PYCODE'
import datetime, json, sys
stamp = datetime.datetime.fromtimestamp(int(sys.argv[2])-int(sys.argv[3]), datetime.timezone.utc).isoformat()
with open(sys.argv[1], 'w') as f:
    json.dump([dict(body='子の停止: 主の返事待ち\n質問', created_at=stamp, html_url='https://example/stop', author_association='OWNER')], f)
PYCODE
}
keepalive_chat() {
  local age="$1" tokens="${2-100}" ttl="${3-1h}"
  local dir="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$dir"
  python3 - "$dir/s.jsonl" "$KEEPALIVE_TEST_NOW" "$age" "$tokens" "$ttl" "$MAIN_UUID" <<'PYCODE'
import datetime, json, sys
p, now, age, tokens, ttl, uid = sys.argv[1:]
now, age, tokens = int(now), int(age), int(tokens)
def stamp(t): return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).isoformat()
rows = [dict(type='user', timestamp=stamp(now-100000), message=dict(content='依頼')),
        dict(type='assistant', timestamp=stamp(now-99999), message=dict(content='元の質問？')),
        dict(type='assistant', entrypoint='cli', uuid=uid, timestamp=stamp(now-4000), message=dict(usage=dict(input_tokens=10,cache_creation_input_tokens=100, cache_creation={'ephemeral_'+ttl+'_input_tokens':100}))),
        dict(type='assistant', entrypoint='cli', timestamp=stamp(now-age), message=dict(usage=dict(input_tokens=0,cache_read_input_tokens=tokens)))]
with open(p, 'w') as f:
    for row in rows: f.write(json.dumps(row, ensure_ascii=False)+'\n')
PYCODE
}
reset_keepalive_poll() {
  echo 0 > "$STUB_CFG/ghcount_11"
  echo 0 > "$STUB_CFG/readcount"
  : > "$STUB_LOG"
}

@test "keepalive wait: request 2999/3000/3599/3600 and stop 43199/43200 boundaries" {
  keepalive_wait_setup
  for age in 2999 3000 3599 3600 7200 -1; do
    reset_keepalive_poll
    keepalive_chat "$age"
    run dispatch wait --watch-stopped --interval 1 --timeout 100 11
    [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
    expected=0; if [ "$age" -eq 3000 ] || [ "$age" -eq 3599 ]; then expected=1; fi
    [ "$(calls '^orca terminal send ')" -eq "$expected" ]
  done
  for age in 43199 43200 -1; do
    reset_keepalive_poll
    keepalive_chat 3000
    stop_fixture "$age"
    run dispatch wait --watch-stopped --interval 1 --timeout 100 11
    [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
    expected=0; [ "$age" -ne 43199 ] || expected=1
    [ "$(calls '^orca terminal send ')" -eq "$expected" ]
  done
}

@test "keepalive wait: EPIC_DISPATCH_OWNER_WAIT_SEC sets the stop limit (86400: 43200 is sent, 86400 is expired)" {
  keepalive_wait_setup
  for age in 43200 86400; do
    reset_keepalive_poll
    keepalive_chat 3000
    stop_fixture "$age"
    EPIC_DISPATCH_OWNER_WAIT_SEC=86400 run dispatch wait --watch-stopped --interval 1 --timeout 100 11
    [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
    expected=0; [ "$age" -ne 43200 ] || expected=1
    [ "$(calls '^orca terminal send ')" -eq "$expected" ] || { echo "age=$age"; false; }
  done
  keepalive_note_is "skipped expired"
}

@test "keepalive wait: cache hits extend request age independently of cache write TTL" {
  keepalive_wait_setup
  # The 1h write is older than an hour; the last request is a cache hit at 50m.
  run dispatch wait --watch-stopped --interval 1 --timeout 100 11
  [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
  for ttl in 5m unknown; do
    reset_keepalive_poll
    keepalive_chat 3000 100 "$ttl"
    run dispatch wait --watch-stopped --interval 1 --timeout 100 11
    [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
    [ "$(calls '^orca terminal send ')" -eq 0 ]
  done
}

@test "keepalive wait: real replies, pending requests, ambiguity and unmeasurable usage exclude sends" {
  keepalive_wait_setup
  for mode in real-reply parent-reply pending ambiguous large unmeasurable invalid-time; do
    reset_keepalive_poll
    keepalive_chat 3000
    dir="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')"
    case "$mode" in
      real-reply|parent-reply|pending)
        text='本当の回答'; [ "$mode" != parent-reply ] || text='親エピック #1122 の判断: 通す'
        [ "$mode" != pending ] || text="$(render_keepalive)"
        chat_line user 2033-05-18T03:33:20Z "$text" >> "$dir/s.jsonl" ;;
      ambiguous) cp "$dir/s.jsonl" "$dir/other.jsonl" ;;
      large) keepalive_chat 3000 150000 ;;
      unmeasurable) keepalive_chat 3000 0 ;;
      invalid-time) sed 's/2033-[^"]*/not a time/g' "$dir/s.jsonl" > "$dir/new"; mv "$dir/new" "$dir/s.jsonl" ;;
    esac
    run dispatch wait --watch-stopped --interval 1 --timeout 100 11
    [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
    [ "$(calls '^orca terminal send ')" -eq 0 ]
    rm -f "$dir/other.jsonl"
  done
}

@test "keepalive wait: stopped-seen records alone are insufficient; trusted unanswered stop is required" {
  keepalive_wait_setup
  for mode in done unstarted launch-failed missing-stop untrusted passed expired missing-worktree; do
    reset_keepalive_poll
    put_record 11 stop=stopped-seen session=term-11
    stop_fixture 3600
    echo '[]' > "$STUB_CFG/comments_1122"
    case "$mode" in
      done) put_record 11 stop=stopped-seen session=term-11 status=done ;;
      unstarted) put_record 11 stop=stopped-seen ;;
      launch-failed) put_record 11 stop=stopped-seen session=term-11 launch_failed=send ;;
      missing-stop) echo '[]' > "$STUB_CFG/comments_11" ;;
      untrusted) jq '.[0].author_association="NONE"' "$STUB_CFG/comments_11" > "$STUB_CFG/new"; mv "$STUB_CFG/new" "$STUB_CFG/comments_11" ;;
      passed) echo '[{"author_association":"OWNER","body":"親の判断: 子 #11 通した — https://example/stop"}]' > "$STUB_CFG/comments_1122" ;;
      expired) stop_fixture 43200 ;;
      missing-worktree) put_record 11 stop=stopped-seen session=term-11 worktree=/no-such-child ;;
    esac
    run dispatch wait --watch-stopped --interval 1 --timeout 100 11
    [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
    [ "$(calls '^orca terminal send ')" -eq 0 ]
  done
}

@test "keepalive wait: a stop with a uuid needs no stop record, runs the owner wait (43200 s) from stop_at and matches passes by uuid" {
  keepalive_wait_setup
  echo '[]' > "$STUB_CFG/comments_11"
  send_count() {
    reset_keepalive_poll
    run dispatch wait --watch-stopped --interval 1 --timeout 100 11
    [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
    [ "$(calls '^orca terminal send ')" -eq "$1" ]
  }
  at() { jq -rn --argjson t "$((KEEPALIVE_TEST_NOW - $1))" '$t | todate'; }
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID "stop_at=$(at 43199)"
  send_count 1
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID "stop_at=$(at 43200)"
  send_count 0
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID
  send_count 0
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID "stop_at=$(at 3600)"
  echo '[{"author_association":"OWNER","body":"親の判断: 子 #11 通した — 範囲の内側 発言 bbbbbbbb-1111-4111-8111-111111111111"}]' > "$STUB_CFG/comments_1122"
  send_count 1
  echo '[{"author_association":"OWNER","body":"親の判断: 子 #11 通した — 範囲の内側 発言 aaaaaaaa-1111-4111-8111-111111111111"}]' > "$STUB_CFG/comments_1122"
  send_count 0
  echo '[{"author_association":"OWNER","body":"親の判断: 子 #11 通した — 範囲の内側 発言 aaaaaaaa-1111-4111-8111-111111111111 https://example/stop"}]' > "$STUB_CFG/comments_1122"
  send_count 0
  echo '[{"author_association":"NONE","body":"親の判断: 子 #11 通した — 範囲の内側 発言 aaaaaaaa-1111-4111-8111-111111111111"}]' > "$STUB_CFG/comments_1122"
  send_count 1
}

@test "keepalive wait: one-shot, cleanup and event polls never send" {
  keepalive_wait_setup
  for args in '--watch-stopped --interval 0 --timeout 0 11' '--watch-stopped --interval 0 --timeout 100 11' '--interval 1 --timeout 100 11' '--watch-done 11 --interval 0 --timeout 0'; do
    reset_keepalive_poll
    run dispatch wait $args
    case "$args" in
      *--timeout\ 0*|*--watch-done*) [ "$status" -eq 2 ] ;;
      *) [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ] ;;
    esac
    [ "$(calls '^orca terminal send ')" -eq 0 ]
  done
  reset_keepalive_poll
  put_record 11 stop=stopped session=term-11
  # 会話ログを読める印の子はターンの終わりで返す
  local log
  for log in "$BATS_TEST_TMPDIR"/projects/*/*.jsonl; do turn_end "$(ago 1)" >> "$log"; printf '\n' >> "$log"; done
  run dispatch wait --watch-stopped --interval 1 --timeout 100 11
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "keepalive wait: normal and malformed exchanges preserve stop and wait until timeout" {
  keepalive_wait_setup
  # A real second of sleep finishes a bounded wait without busy polling.
  echo '#!/bin/bash' > "$STUB_BIN/sleep"
  echo '/bin/sleep 1' >> "$STUB_BIN/sleep"
  gh_seq 11 open
  for response in "$(keepalive_reply)" '了解' "$(printf '%s\n追加の質問' "$(keepalive_reply)")"; do
    reset_keepalive_poll
    keepalive_chat 3000
    dir="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')"
    {
      printf 'printf "%%s\\n" %q %q >> %q\n' \
        "$(chat_line user 2033-05-18T03:33:20Z "$(render_keepalive)")" \
        "$(chat_line assistant 2033-05-18T03:33:20Z "$response" | jq -c '.entrypoint="cli" | .message.usage={input_tokens:1,cache_read_input_tokens:99}')" "$dir/s.jsonl"
    } > "$STUB_CFG/hook_send_term-11"
    before="$(jq -c 'del(.keepalive, .updated_at)' "$(rec_of 1122 11)"; cat "$STUB_CFG/comments_11")"
    run dispatch wait --watch-stopped --interval 1 --timeout 4 11
    [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
    [ "$(calls '^orca terminal send ')" -eq 1 ]
    # 声かけの結果（keepalive）と更新時刻だけが記録で変わり、止まりの印などは変わらない
    [ "$(jq -c 'del(.keepalive, .updated_at)' "$(rec_of 1122 11)"; cat "$STUB_CFG/comments_11")" = "$before" ]
    run dispatch child-log 11
    [ "$status" -eq 0 ]
    if [ "$response" = "$(keepalive_reply)" ]; then
      [ "$(printf '%s' "$output" | cut -f5)" = '元の質問？' ]
    else
      [ "$(printf '%s' "$output" | cut -f5)" = "$(printf '%s' "$response" | tr '\n' ' ' | cut -c1-240)" ]
    fi
  done
}

@test "keepalive wait: send failure is diagnostic only and real done still returns" {
  keepalive_wait_setup
  echo 1 > "$STUB_CFG/send_exit_term-11"
  on_poll 11 2 status=done
  gh_seq 11 open
  # stopped-seen の子も完了推定の対象なので、推定より先に声かけが走るよう閾値を上げて推定を外す
  EPIC_DISPATCH_DONE_IDLE_SEC=99999999 run dispatch wait --watch-stopped --watch-done 11 --interval 1 --timeout 100 11
  [ "$status" -eq 0 ]; [ "$output" = 'done 11' ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
  grep -qF 'keepalive 11: failed send' "$BATS_TEST_TMPDIR/stderr"
}

# --- 声かけの本体ログ選択と結果の記録（keepalive-main-transcript-and-reason） ---
keepalive_dir() { printf '%s/%s' "$CLAUDE_PROJECTS_DIR" "$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')"; }

# keepalive_extra_log <ファイル名> <entrypoint> <最後の行の何秒前> <uuid> [<キャッシュの枠> [<キャッシュ書き込みの何秒前>]]
keepalive_extra_log() {
  mkdir -p "$(keepalive_dir)"
  python3 - "$(keepalive_dir)/$1.jsonl" "$KEEPALIVE_TEST_NOW" "$2" "$3" "$4" "${5-}" "${6-4000}" <<'PYCODE'
import datetime, json, sys
p, now, entry, age, uid, ttl, wage = sys.argv[1:]
now, age, wage = int(now), int(age), int(wage)
def stamp(t): return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).isoformat()
rows = []
if ttl:
    rows.append(dict(type='assistant', entrypoint=entry, uuid=uid, timestamp=stamp(now-wage),
        message=dict(content='x', usage=dict(input_tokens=10, cache_creation_input_tokens=100, cache_creation={'ephemeral_'+ttl+'_input_tokens': 100}))))
rows.append(dict(type='assistant', entrypoint=entry, uuid=uid, timestamp=stamp(now-age), message=dict(content='x', usage=dict(input_tokens=0, cache_read_input_tokens=5))))
with open(p, 'w') as f:
    for row in rows: f.write(json.dumps(row)+'\n')
PYCODE
}

keepalive_note_is() {
  [ "$(jq -r .keepalive "$(rec_of 1122 11)" | cut -d' ' -f2-)" = "$1" ]
}

keepalive_wait_run() {
  reset_keepalive_poll
  gh_seq 11 open closed
  run dispatch wait --watch-stopped --interval 1 --timeout 100 11
  [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
}

@test "keepalive wait: an sdk-py log and an older cli session beside the main log still send, and the record says sent" {
  keepalive_wait_setup
  keepalive_extra_log sdk sdk-py 10 cccccccc-1111-4111-8111-111111111111
  keepalive_extra_log past cli 90000 dddddddd-1111-4111-8111-111111111111 1h 90100
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 1 ]
  keepalive_note_is sent
  [[ "$(jq -r .keepalive "$(rec_of 1122 11)")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z\ sent$ ]] || return 1
}

@test "keepalive wait: no main log (past cli only, sdk-py only, none) sends nothing and records no-transcript" {
  keepalive_wait_setup
  rm -f "$(keepalive_dir)"/*.jsonl
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped no-transcript"
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID
  keepalive_extra_log sdk sdk-py 3000 cccccccc-1111-4111-8111-111111111111 1h
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped no-transcript"
  # 過去の cli だけが残り、記録の stop_uuid がそのログに無い
  rm -f "$(keepalive_dir)"/*.jsonl
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID
  # uuid の無い行だけのログ（wait が止まりの後の進みと読まない形）
  keepalive_extra_log past cli 3000 "" 1h
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped no-transcript"
}

@test "keepalive wait: an empty stop_uuid sends nothing even when one cli log is the only candidate" {
  keepalive_wait_setup
  put_record 11 stop=stopped-seen session=term-11
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped no-transcript"
}

@test "keepalive wait: cli logs tied on the last activity are not decided" {
  keepalive_wait_setup
  keepalive_extra_log twin cli 3000 "$MAIN_UUID" 1h
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped no-transcript"
}

@test "keepalive wait: only the selected log's cache write counts (an older log with a 1h write does not)" {
  keepalive_wait_setup
  keepalive_chat 3000 100 5m
  keepalive_extra_log past cli 3500 dddddddd-1111-4111-8111-111111111111 1h 3500
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped cache-unknown"
}

@test "keepalive wait: a cache write later than now is cache-future" {
  keepalive_wait_setup
  python3 - "$(keepalive_dir)/s.jsonl" "$KEEPALIVE_TEST_NOW" "$MAIN_UUID" <<'PYCODE'
import datetime, json, sys
p, now, uid = sys.argv[1], int(sys.argv[2]), sys.argv[3]
def stamp(t): return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).isoformat()
rows = [dict(type='assistant', entrypoint='cli', uuid=uid, timestamp=stamp(now+500),
             message=dict(content='x', usage=dict(input_tokens=10, cache_creation_input_tokens=100, cache_creation={'ephemeral_1h_input_tokens': 100})))]
open(p, 'w').write(''.join(json.dumps(r)+'\n' for r in rows))
PYCODE
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped cache-future"
}

# 質問のあとに足す主の側の行（時刻は質問のあと・今より前）。声かけの判定が主の返事に数えるかを見る
keepalive_append_user() { # <本文> [追加の JSON 項目]
  local dir="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')"
  chat_line user "$(jq -rn --argjson t "$((KEEPALIVE_TEST_NOW - 3900))" '$t | todate')" "$1" "${2-}" >> "$dir/s.jsonl"
}

@test "keepalive wait: background task notifications and local command lines are not the owner's reply, a real line is" {
  keepalive_wait_setup
  local mode
  for mode in notification-origin notification-text bang local-command-output command-name-mcp real; do
    keepalive_chat 3000
    case "$mode" in
      notification-origin) keepalive_append_user '<task-notification><task-id>b1</task-id></task-notification>' '{"origin":{"kind":"task-notification"}}' ;;
      notification-text) keepalive_append_user '<task-notification><task-id>b2</task-id></task-notification>' ;;
      bang) keepalive_append_user '<bash-input>git status</bash-input>'; keepalive_append_user '<bash-stdout>clean</bash-stdout><bash-stderr></bash-stderr>' ;;
      local-command-output) keepalive_append_user '<local-command-stdout>done</local-command-stdout>' ;;
      command-name-mcp)
        keepalive_append_user '<command-name>/mcp</command-name>
<command-message>mcp</command-message>
<command-args></command-args>'
        keepalive_append_user '<local-command-stdout>MCP dialog dismissed</local-command-stdout>' ;;
      real) keepalive_append_user 'こちらで進めて' ;;
    esac
    keepalive_wait_run
    if [ "$mode" = real ]; then
      [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped answered"
    else
      [ "$(calls '^orca terminal send ')" -eq 1 ] || { echo "mode=$mode"; return 1; }
    fi
  done
}

@test "keepalive wait: a slash command sent to the model (no local output after it) still counts as the owner's reply" {
  keepalive_wait_setup
  keepalive_append_user '<command-name>/dev-workflow:develop</command-name>
<command-args>11</command-args>'
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped answered"
}

@test "keepalive wait: the record carries why nothing was sent (dialog, expired, answered, not-stopped, no-session)" {
  keepalive_wait_setup
  orca_screen '────────────────
Do you want to proceed?
❯ 1. Yes
  2. No'
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped dialog"
  orca_screen '────────────────
❯
────────────────
? for shortcuts'
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID "stop_at=$(jq -rn --argjson t "$((KEEPALIVE_TEST_NOW - 43200))" '$t | todate')"
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped expired"
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID "stop_at=$(jq -rn --argjson t "$((KEEPALIVE_TEST_NOW - 3600))" '$t | todate')"
  echo '[{"author_association":"OWNER","body":"親の判断: 子 #11 通した — 範囲の内側 発言 aaaaaaaa-1111-4111-8111-111111111111"}]' > "$STUB_CFG/comments_1122"
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped answered"
  echo '[]' > "$STUB_CFG/comments_1122"
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID
  put_record 11 stop=stopped-seen session= stop_uuid=$MAIN_UUID
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped no-session"
  # 止まっていない子には 1 回だけ not-stopped が書かれる
  put_record 11 session=term-11
  keepalive_wait_run
  [ "$(calls '^orca terminal send ')" -eq 0 ]; keepalive_note_is "skipped not-stopped"
}

@test "keepalive wait: the same result is not written again, a different one is" {
  keepalive_wait_setup
  rm -f "$(keepalive_dir)"/*.jsonl
  local old='2020-01-01T00:00:00Z skipped no-transcript'
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID "keepalive=$old"
  keepalive_wait_run
  [ "$(jq -r .keepalive "$(rec_of 1122 11)")" = "$old" ]
  [ "$(jq -r .updated_at "$(rec_of 1122 11)")" = "2026-01-01T00:00:00Z" ]
  # 同じ結果の書き直しは、1 回の wait の複数のポーリングでも起きない
  gh_seq 11 open open open closed
  reset_keepalive_poll
  run dispatch wait --watch-stopped --interval 1 --timeout 100 11
  [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
  [ "$(jq -r .keepalive "$(rec_of 1122 11)")" = "$old" ]
  # 結果が変われば書く
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID "keepalive=2020-01-01T00:00:00Z skipped dialog"
  keepalive_wait_run
  [ "$(jq -r .keepalive "$(rec_of 1122 11)")" != "2020-01-01T00:00:00Z skipped dialog" ]
  keepalive_note_is "skipped no-transcript"
}

@test "keepalive wait: a record that cannot be written changes neither stdout nor the exit code" {
  keepalive_wait_setup
  rm -f "$(keepalive_dir)"/*.jsonl
  # 記録の置き場を書き込み不可にして、キャッシュの判定の結果を書けなくする
  local f; f="$(rec_of 1122 11)"
  chmod 0555 "$(dirname "$f")"
  reset_keepalive_poll
  run dispatch wait --watch-stopped --interval 1 --timeout 100 11
  chmod 0755 "$(dirname "$f")"
  [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "wait limit timestamp regression: offset and invalid time cannot override newest 5m; naive time is UTC" {
  for naive in false true; do
    put_parent_cache s1 20 0 100
    put_parent_cache s2 3 100 0
    dir="$CLAUDE_PROJECTS_DIR/-work-parent"
    python3 - "$dir/s2.jsonl" "$naive" <<'PYCODE'
import datetime, json, sys
p=sys.argv[1]
d=json.load(open(p)); t=datetime.datetime.fromisoformat(d['timestamp'].replace('Z','+00:00'))
d['timestamp'] = t.replace(tzinfo=None).isoformat() if sys.argv[2]=='true' else t.astimezone(datetime.timezone(datetime.timedelta(hours=-5))).isoformat()
open(p,'w').write(json.dumps(d)+'\n')
PYCODE
    echo '{"type":"assistant","entrypoint":"cli","timestamp":"not a time","message":{"usage":{"cache_creation":{"ephemeral_1h_input_tokens":100}}}}' > "$dir/s3.jsonl"
    gh_seq 11 closed
    run dispatch wait 11
    [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
    stderr_has 'wait limit 21600 (parent cache 5m)'
    # Overwrite rather than append for the second case.
    rm -f "$dir/s1.jsonl" "$dir/s2.jsonl" "$dir/s3.jsonl"
  done
}

# F2: closed classification from the decider; exercise observation and send together.
keepalive_matrix_orca() {
  python3 - orca "$1" > "$BATS_TEST_TMPDIR/matrix.jsonl" <<'PYCODE'
import itertools, json, sys
mode, group = sys.argv[1:]
b = "────────────────"
f = "? for shortcuts"
def box(body="❯", footer=f): return b+"\n"+body+"\n"+b+"\n"+footer
cases = []
def add(g, name, screen, expected, **kw):
    if g == group: cases.append(dict(name=name, screen=screen, expected=expected, **kw))
ready = box()
add("structure", "unique", ready, "sent")
for footer in ("(shift+tab to cycle)", "manual mode on"):
    add("structure", footer, box(footer=footer), "sent")
add("structure", "blank-lines", box("❯\n\n   "), "sent")
for name, screen in [("missing-upper", "❯\n"+b+"\n"+f), ("missing-lower", b+"\n❯\n"+f), ("missing-footer", b+"\n❯\n"+b), ("missing-prompt", box("")), ("reversed", f+"\n"+b+"\n❯"), ("multiple-regions", ready+"\n"+ready), ("multiple-openers", box("❯ human\n"+b+"\n❯")), ("stale-shell", ready+"\nuser@host %"), ("stale-output", ready+"\nother output")]:
    add("structure", name, screen, "skipped unknown-state")
for name, body in [("normal", "❯ human"), ("leading-newline-F1", "❯\n\n  human"), ("wrapped", "❯ human\n  continued"), ("multiline", "❯ one\n two\n three"), ("F2", "❯ この表示について確認したい\n  ❯")]:
    add("content", name, box(body), "skipped input-not-empty")
# Every nonempty subset, alone and repeated, is literal input. Borders and
# footer-like lines in the body must never discard the earlier input.
for size in range(1, 4):
    for parts in itertools.combinations(["  ❯", b, f], size):
        for count in (1, 2):
            body = "❯\n" + "\n".join(parts * count)
            # A body border immediately followed by another prompt creates a
            # second possible opener. The decider requires unknown-state here.
            ambiguous = any(a == b and c.strip() == "❯"
                            for a, c in zip(body.splitlines(), body.splitlines()[1:]))
            add("content", repr((parts, count)), box(body),
                "skipped unknown-state" if ambiguous else "skipped input-not-empty")
add("content", "embedded-full-frame", box("❯ human\n"+box()), "skipped unknown-state")
add("observation", "short", ready, "sent")
for n in (8, 9, 20):
    # Four UI rows + n background rows: exactly 12, 13 and more nonblank rows.
    add("observation", "background-"+str(n), "history\n"*n+ready, "sent")
    add("observation", "hidden-input-"+str(n), box("❯ human\n"+"\n"*20+"  ❯\n"*n), "skipped input-not-empty")
    for marker, result in [("✽ Working… (1s · thinking)", "busy"), ("Enter to select", "dialog")]:
        add("observation", marker+str(n), marker+"\n"+"history\n"*n+ready, "skipped "+result)
add("observation", "offscreen-opener", "  ❯\n"*13+b+"\n"+f, "skipped unknown-state")
for name, body in [("dim-only", "❯ \x1b[2msuggestion\x1b[0m"), ("dim-wrapped", "❯ \x1b[2msuggestion\n continued\x1b[22m")]:
    add("decoration", name, box(body), "sent" if mode == "tmux" else "skipped input-not-empty")
for name, body in [("mixed", "❯ human \x1b[2msuggestion\x1b[0m"), ("reset-next-line", "❯ \x1b[2msuggestion\n\x1b[0mhuman"), ("reset-before-wrap", "❯ \x1b[2msuggestion\x1b[22m\n human")]:
    add("decoration", name, box(body), "skipped input-not-empty")
add("foreground", "idle", ready, "sent")
add("foreground", "background-shell", "· 1 shell still running\n"+ready, "sent")
for marker, result in [("✽ Working… (1s · thinking)", "busy"), ("esc to interrupt", "busy"), ("Enter to select", "dialog"), ("Esc to cancel", "dialog"), ("Do you want to proceed?", "dialog"), ("Do you want to trust this folder?", "dialog")]:
    add("foreground", marker, marker+"\n"+ready, "skipped "+result)
add("foreground", "unknown", "unrecognized UI", "skipped unknown-state")
for name, after, result in [("input", box("❯ human"), "input-not-empty"), ("busy", "esc to interrupt\n"+ready, "busy"), ("dialog", "Enter to confirm\n"+ready, "dialog"), ("ambiguous", ready+"\n"+ready, "unknown-state")]:
    add("connection", name, ready, "skipped "+result, after=after)
if mode == "orca":
    add("draft", "empty", ready, "sent", draft="")
    add("draft", "absent", ready, "sent", omit_draft=True)
    add("draft", "nonempty-vs-empty-tail", ready, "skipped input-not-empty", draft="human")
    add("draft", "nonempty-suggestion", box("❯ \x1b[2msuggestion\x1b[0m"), "skipped input-not-empty", draft="suggestion")
    add("draft", "empty-vs-input-tail", box("❯ human"), "skipped input-not-empty", draft="")
    for d in (None, False, [], {}): add("draft", repr(d), ready, "failed observe", draft=d)
    for malformed in ({}, {"result": []}, {"result": {"terminal":{"source":"screen", "tail":[False]}}}, {"result": {"terminal":{"source":"screen"}}}):
        add("draft", repr(malformed), ready, "failed observe", observation=malformed)
    add("draft", "not-screen", ready, "skipped unknown-state", observation={"result":{"terminal":{"source":"log", "tail":[]}}})
for c in cases: print(json.dumps(c, ensure_ascii=False))
PYCODE
  while IFS= read -r row; do
    name="$(printf '%s' "$row" | jq -r '.name')"
    expected="$(printf '%s' "$row" | jq -r '.expected')"
    : > "$STUB_LOG"
    echo 0 > "$STUB_CFG/readcount"
    printf '%s' "$row" | jq -c 'if has("observation") then .observation else {result:{terminal:({source:"screen",tail:(.screen|split("\n"))} + (if .omit_draft then {} else {draft:(if has("draft") then .draft else "" end)} end))}} end' > "$STUB_CFG/screen"
    printf '%s' "$row" | jq -c '{result:{terminal:{source:"screen",tail:((.after // .screen)|split("\n")),draft:""}}}' > "$STUB_CFG/screen_2"
    run orca_keepalive keepalive /work/issue-11 reserved
    echo "$name: actual=$output expected=$expected" >&3
    [ "$output" = "$expected" ]
    if [[ "$expected" == failed* ]]; then [ "$status" -eq 1 ]; else [ "$status" -eq 0 ]; fi
    if [ "$expected" = sent ]; then
    [ "$(calls '^orca terminal send ')" -eq 1 ]
    else
    [ "$(calls '^orca terminal send ')" -eq 0 ]
    fi
  done < "$BATS_TEST_TMPDIR/matrix.jsonl"
}

@test "keepalive orca: F2 matrix structure" {
  keepalive_orca_setup
  keepalive_matrix_orca structure
}

@test "keepalive orca: F2 matrix content" {
  keepalive_orca_setup
  keepalive_matrix_orca content
}

@test "keepalive orca: F2 matrix observation" {
  keepalive_orca_setup
  keepalive_matrix_orca observation
}

@test "keepalive orca: F2 matrix decoration" {
  keepalive_orca_setup
  keepalive_matrix_orca decoration
}

@test "keepalive orca: F2 matrix foreground" {
  keepalive_orca_setup
  keepalive_matrix_orca foreground
}

@test "keepalive orca: F2 matrix connection" {
  keepalive_orca_setup
  keepalive_matrix_orca connection
}

@test "keepalive orca: F2 matrix draft" {
  keepalive_orca_setup
  keepalive_matrix_orca draft

}

# --- wait の長い待ち（主に伝え済みの止まり） ---
# spec: dev-workflow-develop（wait は主に伝え済みの止まりだけが残るあいだ上限で起きずに待つ / 長い待ちは止まりの変化で
# 既存の行で返る / 長い待ちは上限を過ぎたら expired の行で返る / 声かけは wait を終了させず親の起床を増やさない）

# sleep を実時間で眠らせる（SECONDS で測る上限と長い待ちの上限を進めるため）
real_sleep() {
  printf '%s\n' '#!/bin/bash' '{ printf sleep; printf " %q" "$@"; echo; } >> "$STUB_LOG"' '/bin/sleep "$1"' > "$STUB_BIN/sleep"
  chmod +x "$STUB_BIN/sleep"
}

# 子 <N> が止まりの発言 d1 で主に伝え済み（told_uuid=d1）、issue は open のまま、会話ログは d1 から進まない環境
told_ready() {
  local n
  make_stub orca
  real_sleep
  for n in "$@"; do
    put_record "$n" stop=stopped-seen stop_uuid=d1 told_uuid=d1 stop_at=2026-01-01T00:00:00Z
    put_chat "$n" s1 "$(said d1 "$(ago 300)")" "$(turn_end "$(ago 300)")"
    gh_seq "$n" open
  done
}

# 子 <N> の会話ログに行を足すフックを gh の <回数> 回目の呼び出しに置く（<N> <回数> <行>...）
chat_on_poll() {
  local n="$1" c="$2" dir
  shift 2
  dir="$BATS_TEST_TMPDIR/projects/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-$n" | sed 's/[^A-Za-z0-9]/-/g')"
  printf 'printf "%%s\\n" %s >> %q\n' "$(printf '%q ' "$@")" "$dir/s1.jsonl" > "$STUB_CFG/hook_${n}_$c"
}

turn_on_poll() {
  local n="$1" c="$2" sender="$3" gen="$4" f
  f="$(rec_of 1122 "$n")"
  printf 'jq %q %q > %q.tmp && mv %q.tmp %q\n' \
    ".turn_input.generation=$gen | .turn_input.sender=\"$sender\" | .turn_state=$(if [ "$sender" = owner ]; then echo null; else printf '{generation:%s,session_id:"s1",value:"主の返事待ち",summary:"新しい問い",recorded_at:"2026-01-01T00:00:02Z"}' "$gen"; fi)" \
    "$f" "$f" "$f" "$f" >> "$STUB_CFG/hook_${n}_$c"
}

@test "wait owner-wait: only told stops do not time out at the limit and end with expired" {
  told_ready 11
  EPIC_DISPATCH_OWNER_WAIT_SEC=4 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11" ]
  [ "$(calls '^gh api ')" -ge 4 ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
}

@test "wait owner-wait: a child that is not told keeps the usual timeout" {
  told_ready 11
  put_record 12
  gh_seq 12 open
  EPIC_DISPATCH_OWNER_WAIT_SEC=60 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11 12
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "timeout 11 12" ]
}

@test "wait owner-wait: a told uuid that differs from the stop, or is not a string, keeps the usual timeout" {
  told_ready 11
  put_record 11 stop=stopped-seen stop_uuid=d1 told_uuid=d0
  EPIC_DISPATCH_OWNER_WAIT_SEC=60 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "timeout 11" ]
  put_record 11 stop=stopped-seen stop_uuid=d1
  f="$(rec_of 1122 11)"; jq -c '.told_uuid = 1' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  EPIC_DISPATCH_OWNER_WAIT_SEC=60 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "timeout 11" ]
  ! grep -q 'unreadable' "$BATS_TEST_TMPDIR/stderr" || return 1
}

@test "wait owner-wait: the one-shot check before stopping does not enter the long wait" {
  told_ready 11
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]
  [ "$output" = "timeout 11" ]
  [ ! -s "$BATS_TEST_TMPDIR/stderr" ] || { cat "$BATS_TEST_TMPDIR/stderr"; false; }
}

@test "wait owner-wait: a closed issue during the long wait ends with closed" {
  told_ready 11
  gh_seq 11 open open open open closed
  EPIC_DISPATCH_OWNER_WAIT_SEC=60 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "closed 11" ]
}

@test "wait owner-wait: a new question during the long wait ends with stopped" {
  told_ready 11
  chat_on_poll 11 4 "$(asked d2 "$(ago 1)")"
  turn_on_poll 11 4 parent 2
  EPIC_DISPATCH_OWNER_WAIT_SEC=60 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "stopped 11" ]
  [ "$(rec_get 11 stop_uuid)" = d2 ]
}

@test "wait owner-wait: an owner reply after the usual limit ends with timeout" {
  told_ready 11
  turn_on_poll 11 4 owner 2
  EPIC_DISPATCH_OWNER_WAIT_SEC=60 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "timeout 11" ]
  [ "$(rec_get 11 stop)" = resumed ]
  [ "$(calls '^gh api ')" -eq 4 ]
}

@test "wait owner-wait: a bad EPIC_DISPATCH_OWNER_WAIT_SEC prints usage before calling gh" {
  told_ready 11
  for v in abc -1 ''; do
    EPIC_DISPATCH_OWNER_WAIT_SEC="$v" run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    grep -q 'EPIC_DISPATCH_OWNER_WAIT_SEC must be a non-negative integer' "$BATS_TEST_TMPDIR/stderr"
  done
  [ "$(calls '^gh ')" -eq 0 ]
}

@test "wait owner-wait: one failed fetch after the usual limit keeps the long wait and ends with expired" {
  told_ready 11
  gh_seq 11 open open open open FAIL open
  EPIC_DISPATCH_OWNER_WAIT_SEC=6 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11" ]
}

@test "wait owner-wait: failed fetches in a row end with error, not timeout or expired" {
  told_ready 11
  gh_seq 11 open open open FAIL FAIL FAIL open
  EPIC_DISPATCH_OWNER_WAIT_SEC=60 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
  [ "$status" -eq 1 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "error gh 11" ]
}

@test "keepalive wait: a told child that answers the keepalive is not woken at the limit and ends with expired" {
  keepalive_wait_setup
  real_sleep
  gh_seq 11 open
  put_record 11 stop=stopped-seen session=term-11 stop_uuid=$MAIN_UUID told_uuid=$MAIN_UUID
  reset_keepalive_poll
  keepalive_chat 3000
  # 声かけの期限も EPIC_DISPATCH_OWNER_WAIT_SEC（下の 5 秒）なので、止まりは 1 秒前にする
  stop_fixture 1
  dir="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')"
  printf 'printf "%%s\\n" %q %q >> %q\n' \
    "$(chat_line user 2033-05-18T03:33:20Z "$(render_keepalive)")" \
    "$(chat_line assistant 2033-05-18T03:33:20Z "$(keepalive_reply)" | jq -c '.entrypoint="cli" | .message.usage={input_tokens:1,cache_read_input_tokens:99}')" "$dir/s.jsonl" \
    > "$STUB_CFG/hook_send_term-11"
  EPIC_DISPATCH_OWNER_WAIT_SEC=5 run dispatch wait --watch-stopped --interval 1 --timeout 2 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = 'expired 11' ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
}

# --- wait の長い待ちのあいだの判断し直し（--resolve） ---
# spec: dev-workflow-develop（長い待ちのあいだに判断の材料が変わったら 1 回だけ判断し直す）

# issue <N> の応答を置く（<N> <updated_at> [<本文>]）
put_issue() {
  jq -cn --arg u "$2" --arg b "${3-}" '{updated_at: $u, body: $b, author_association: "OWNER"}' > "$STUB_CFG/issue_$1"
}
# コメント 1 件の JSON（<id> <updated_at> <本文> [<author_association>]）
cmt() { jq -cn --argjson id "$1" --arg u "$2" --arg b "$3" --arg a "${4-OWNER}" '{id: $id, updated_at: $u, body: $b, author_association: $a}'; }
# gh の状態のポーリングの <回数> 回目に、issue <N> の応答とコメントを置き換えるフックを足す（<N> <回数> <updated_at> <本文> <コメントの JSON 配列>）
change_on_poll() {
  local n="$1" c="$2"
  printf 'jq -cn --arg u %q --arg b %q %q > %q\nprintf %%s %q > %q\n' "$3" "$4" \
    '{updated_at: $u, body: $b, author_association: "OWNER"}' "$STUB_CFG/issue_$n" "$5" "$STUB_CFG/comments_$n" \
    >> "$STUB_CFG/hook_${n}_$c"
}

# 子 <N>... が伝え済みの止まりで、親 400 が --resolve で待つ環境
rejudge_ready() {
  told_ready "$@"
  make_judge
  set_current 400
  for n in "$@"; do set_terms "$n" "term-a-$n"; done
}

@test "wait owner-wait --resolve: an owner comment on the child is judged once and a pass is sent and recorded" {
  rejudge_ready 11
  judge_says judge_out 通す 範囲の内側 推奨どおり進めてよい
  change_on_poll 11 2 2026-02-01T00:00:00Z '' "[$(cmt 7 2026-02-01T00:00:00Z 'A でお願いします')]"
  EPIC_DISPATCH_OWNER_WAIT_SEC=5 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls '^judge 400 11')" -eq 1 ] || { cat "$STUB_LOG"; false; }
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = "親エピック #400 の判断（主の承認ではない）: 推奨どおり進めてよい" ]
  starts_with "$(head -1 "$STUB_CFG/comment_400")" "親の判断: 子 #11 通した — 範囲の内側 発言 d1"
  # 判断には記録の会話ログから作った止まりの JSON を渡す
  [ "$(jq -r .uuid "$STUB_CFG/judge_json")" = d1 ]
  [ "$(jq -r .marked "$STUB_CFG/judge_json")" = false ]
}

@test "wait owner-wait --resolve: nothing changed means no judge" {
  rejudge_ready 11
  judge_says judge_out 通す 範囲の内側 推奨どおり
  EPIC_DISPATCH_OWNER_WAIT_SEC=4 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11" ]
  [ "$(calls '^judge ')" -eq 0 ]
}

@test "wait owner-wait --resolve: an owner comment on the epic judges every child once" {
  rejudge_ready 11 12
  judge_says judge_out 主に上げる 主の好みが要る ''
  printf 'jq -cn %q > %q\nprintf %%s %q > %q\n' '{updated_at: "2026-02-01T00:00:00Z", body: "", author_association: "OWNER"}' \
    "$STUB_CFG/issue_400" "[$(cmt 9 2026-02-01T00:00:00Z '方針を変える')]" "$STUB_CFG/comments_400" > "$STUB_CFG/hook_11_2"
  EPIC_DISPATCH_OWNER_WAIT_SEC=5 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11 12
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11 12" ]
  [ "$(calls '^judge 400 11')" -eq 1 ]
  [ "$(calls '^judge 400 12')" -eq 1 ]
}

@test "wait owner-wait --resolve: an escalation is posted on the child, wakes no one, and its own post is not judged again" {
  rejudge_ready 11
  judge_says judge_out 主に上げる 主の好みが要る ''
  change_on_poll 11 2 2026-02-01T00:00:00Z '' "[$(cmt 7 2026-02-01T00:00:00Z 'B は？')]"
  # 親自身の投稿（1 行目が「親の判断: 」）で updated_at だけが進む
  change_on_poll 11 3 2026-02-02T00:00:00Z '' \
    "[$(cmt 7 2026-02-01T00:00:00Z 'B は？'),$(cmt 8 2026-02-02T00:00:00Z "$(printf '親の判断: 主に上げる\n止まりの発言: d1')")]"
  EPIC_DISPATCH_OWNER_WAIT_SEC=6 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11" ]
  [ "$(calls '^judge 400 11')" -eq 1 ]
  [ "$(sed -n 1p "$STUB_CFG/comment_11")" = "親の判断: 主に上げる" ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
}

@test "wait owner-wait --resolve: an owner edit during the judgement is judged once more, then no more" {
  rejudge_ready 11
  judge_says judge_out 主に上げる 主の好みが要る ''
  change_on_poll 11 2 2026-02-01T00:00:00Z '' "[$(cmt 7 2026-02-01T00:00:00Z 'B は？')]"
  # 1 回目の判断のあいだに主が本文を書き換える（2 回目の判断では何もしない）
  printf '[ -e %q ] && exit 0\n: > %q\njq -cn %q > %q\n' "$STUB_CFG/edited" "$STUB_CFG/edited" \
    '{updated_at: "2026-02-01T00:00:30Z", body: "本文を直した", author_association: "OWNER"}' "$STUB_CFG/issue_11" \
    > "$STUB_CFG/judge_hook"
  EPIC_DISPATCH_OWNER_WAIT_SEC=6 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11" ]
  [ "$(calls '^judge 400 11')" -eq 2 ] || { cat "$STUB_LOG"; false; }
}

@test "wait owner-wait --resolve: a label-only change that moves updated_at is not judged" {
  rejudge_ready 11
  judge_says judge_out 通す 範囲の内側 推奨どおり
  change_on_poll 11 2 2026-02-01T00:00:00Z '' "[]"
  EPIC_DISPATCH_OWNER_WAIT_SEC=4 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11" ]
  [ "$(calls '^judge ')" -eq 0 ]
  # updated_at は読む（前段）が、版（コメント）は変わったときだけ読む
  [ "$(calls '^gh api .*/issues/11/comments')" -eq 2 ]
}

@test "wait owner-wait --resolve: an owner edit made while the first read failed is judged once when the read recovers" {
  rejudge_ready 11
  judge_says judge_out 主に上げる 主の好みが要る ''
  # 長い待ちに入るポーリング（1 回目）では子の issue が読めず、基準を控えられない
  : > "$STUB_CFG/issue_fail_11"
  # 読めないあいだに主がコメントし、2 回目のポーリングで読めるようになる
  change_on_poll 11 2 2026-02-01T00:00:00Z '' "[$(cmt 7 2026-02-01T00:00:00Z 'B は？')]"
  printf 'rm -f %q\n' "$STUB_CFG/issue_fail_11" >> "$STUB_CFG/hook_11_2"
  EPIC_DISPATCH_OWNER_WAIT_SEC=6 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11" ]
  [ "$(calls '^judge 400 11')" -eq 1 ] || { cat "$STUB_LOG"; false; }
}

@test "wait owner-wait --resolve: when only the comments failed on the first read, an unchanged issue is not judged after recovery" {
  rejudge_ready 11
  judge_says judge_out 主に上げる 主の好みが要る ''
  # 1 回目のポーリングではコメントだけが読めない（本文と updated_at は読める）。2 回目で読めるようになり、材料は変わらない
  echo 1 > "$STUB_CFG/comments_exit"
  printf 'rm -f %q\n' "$STUB_CFG/comments_exit" > "$STUB_CFG/hook_11_2"
  EPIC_DISPATCH_OWNER_WAIT_SEC=5 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11" ]
  [ "$(calls '^judge ')" -eq 0 ]
}

@test "wait owner-wait --resolve: a failed read of the issue is not an error and is judged when it can be read" {
  rejudge_ready 11
  judge_says judge_out 主に上げる 主の好みが要る ''
  change_on_poll 11 2 2026-02-01T00:00:00Z '' "[$(cmt 7 2026-02-01T00:00:00Z 'B は？')]"
  printf ': > %q\n' "$STUB_CFG/issue_fail_11" >> "$STUB_CFG/hook_11_2"
  printf 'rm -f %q\n' "$STUB_CFG/issue_fail_11" > "$STUB_CFG/hook_11_3"
  EPIC_DISPATCH_OWNER_WAIT_SEC=6 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = "expired 11" ]
  [ "$(calls '^judge 400 11')" -eq 1 ]
  [ "$(cat "$STUB_CFG/ghcount_11")" -ge 4 ]
}

@test "skill: parent subagent route reads shared worker slots" {
  subagent_para | grep -qF 'references/epic-worker-slots.md'
}

# --- dependency-wait stop and restart (#1717) ---

@test "dependency wait docs: child registers, saves resumable progress and ends without a mark" {
  for text in 'dependencies/blocked_by' 'issue_id=' 'GET' '子の停止: 依存待ち' \
    '依存先:' '待つ理由:' '再開条件:' '再開に要る途中経過:' '再開手順:' \
    '止まった理由: 依存待ち: <依存先 URL>' '対応 issue が不明' '未保存の途中経過' \
    '止まった理由: 依存待ちへの移行の失敗: <失敗した操作>' \
    '待機用の背景タスク' '停止の印を付ける操作は不要'; do
    grep -qF "$text" "$EPIC_CHILD_STOP" || { echo "missing child instruction: $text"; return 1; }
  done
  grep -qF '主の返事待ちの 7 項目とは別' "$EPIC_CHILD_STOP"
}

@test "dependency wait docs: parent response registers and ends, keeping existing approval limits" {
  local doc="$PLUGIN_DIR/skills/develop/references/parent-pass-criteria.md"
  for text in 'blocked_by' '再開手順を記録して終了' 'あとで親から連絡するので待機' '返してはならない' 'main の CI' \
    '主の承認' 'human-merge' '同じ HEAD で 1 回'; do
    grep -qF "$text" "$doc" || { echo "missing parent criterion: $text"; return 1; }
  done
}

@test "dependency wait docs: loop restores dependencies before owner questions and preserves stops until restart" {
  local doc="$PLUGIN_DIR/skills/develop/references/epic-loop.md"
  for text in '依存待ちの照合' 'pending-owner' '主の返事待ちより先' \
    '動いている子から外す' 'reply --relaunch --as parent' 'relaunched' \
    'not-stopped' 'not_planned' '未起動の子は起動条件を満たせば `launch`' '送信結果' \
    '依存待ちが残る間は' 'clear' 'notify-closed / reap'; do
    grep -qF "$text" "$doc" || { echo "missing loop instruction: $text"; return 1; }
  done
}

@test "dependency wait docs: loop checks the parallel cap before relaunching a released child (#1727)" {
  local doc="$PLUGIN_DIR/skills/develop/references/epic-loop.md" p
  p="$(grep -F '手順 4 の closed 後と 7 の復元時に依存と保存した再開条件を読み直す' "$doc")"
  for text in '空きは `scripts/epic-dispatch.sh in-use` の `free`' \
    '`free`（親ワークツリーを共有する全エピック分' '`launch` がないターンも取得可' \
    '既存 worktree の子はその後、空き枠まで' 'から `launched` と取得後に起こした子' \
    '残りは依存待ちに置き 3・4 で枠が空いたら再試行する' \
    '未起動の子は起動条件を満たせば `launch`'; do
    printf '%s\n' "$p" | grep -qF -- "$text" || { echo "missing loop instruction: $text"; return 1; }
  done
}

@test "dependency wait: registered and saved child stays stopped through open dependency and relaunches from the same record" {
  make_stub orca
  make_judge
  set_current 400
  put_record 11 stop=resumed
  put_turn 11
  set_terms 11 term-a-11
  gh_seq 11 open
  gh_seq 22 open closed
  local dep_url='https://github.com/oratta/claude-harness/issues/22'
  local progress='branch oratta/issue-11 / commit aaa111 / PR #33 / 残作業: ゲート'
  local resume='main を取り込んでゲートを取り直す'
  printf '%s\n' '{"id":22,"number":22,"state":"open","html_url":"https://github.com/oratta/claude-harness/issues/22"}' > "$STUB_CFG/dependency_22"
  # Child: register, GET-confirm and save the comment before ending the turn.
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh api repos/oratta/claude-harness/issues/11/dependencies/blocked_by -X POST -F issue_id=22
  [ "$status" -eq 0 ]
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh api repos/oratta/claude-harness/issues/11/dependencies/blocked_by
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r '.[0].html_url')" = "$dep_url" ]
  local record
  record="$(printf '子の停止: 依存待ち\n依存先: %s\n待つ理由: main の CI 修正\n再開条件: 前提の完了\n再開に要る途中経過: %s\n再開手順: %s' "$dep_url" "$progress" "$resume")"
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh issue comment 11 --body "$record"
  [ "$status" -eq 0 ]
  put_chat 11 s1 "$(said d1 "$(ago 300)" "$(printf '依存と再開記録を保存して終了した。\n止まった理由: 依存待ち: %s' "$dep_url")")" "$(turn_end "$(ago 300)")"
  run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = 'stopped 11' ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(rec_get 11 stop_uuid)" = d1 ]
  [ "$(calls '^judge ')" -eq 0 ]
  [ ! -e "$STUB_CFG/comment_400" ]
  [ "$(cat "$STUB_CFG/comment_11")" = "$(printf '%s\n---' "$record")" ]
  local stopped_record
  stopped_record="$(cat "$(rec_of 1122 11)")"
  # Parent restart: pending is classified from the saved comment, not an owner question.
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]
  [ "$output" = 'pending 11 d1' ]
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh api repos/oratta/claude-harness/issues/11/dependencies/blocked_by
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq '[.[] | select(.state != "closed")] | length')" -eq 1 ]
  # No child is polled or sent to while the external prerequisite is open.
  run dispatch wait --interval 0 --timeout 0 22
  [ "$status" -eq 2 ]
  [ "$output" = 'timeout 22' ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(cat "$(rec_of 1122 11)")" = "$stopped_record" ]
  run dispatch wait --interval 0 --timeout 0 22
  [ "$status" -eq 0 ]
  [ "$output" = 'closed 22' ]
  # GitHub now reports the dependency completed. The parent re-reads, then uses
  # the saved resume instruction with the existing restart operation.
  jq '.state = "closed" | .state_reason = "completed"' "$STUB_CFG/registered_dependency" > "$STUB_CFG/closed_dependency"
  mv "$STUB_CFG/closed_dependency" "$STUB_CFG/registered_dependency"
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh api repos/oratta/claude-harness/issues/11/dependencies/blocked_by
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq '[.[] | select(.state != "closed" or .state_reason != "completed")] | length')" -eq 0 ]
  [ "$(calls '^gh api repos/oratta/claude-harness/issues/11/dependencies/blocked_by')" -eq 4 ]
  [ "$(cat "$(rec_of 1122 11)")" = "$stopped_record" ]
  resume="$(sed -n 's/^再開手順: //p' "$STUB_CFG/comment_11")"
  run dispatch reply --relaunch --as parent 400 11 "依存先 $dep_url が完了。$resume"
  [ "$status" -eq 0 ]
  [ "$output" = 'relaunched 11' ]
  [ "$(rec_get 11 session)" = term-11 ]
  starts_with "$(cat "$STUB_CFG/sent_term-11")" '/develop #11 '
  grep -qF "$resume" "$STUB_CFG/sent_term-11"
  grep -qF "$dep_url" "$STUB_CFG/sent_term-11"
  [ "$(calls '^orca terminal send')" -eq 1 ]
  [ "$(calls '^orca terminal close')" -eq 1 ]
  [ "$(rec_get 11 worktree)" = "$BATS_TEST_TMPDIR/work/issue-11" ]
}

@test "dependency wait: a marker above the final line remains an ordinary no-question report" {
  log_resolve_ready
  put_chat 11 s1 "$(said d1 "$(ago 300)" "$(printf '止まった理由: 依存待ち: https://github.com/o/r/issues/22\nその後、依存が解けて完了した。')")" "$(turn_end "$(ago 300)")"
  judge_says judge_out 問いではない 完了の報告 '' なし
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = 'closed 11' ]
  [ "$(rec_get 11 stop)" = resumed ]
  [ "$(calls '^judge ')" -eq 1 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
}

# 会話ログの最後の発言が合図の後ろに改行・空白・CR を残して終わっても、依存待ちとして判断に渡さない
dep_marker_tail_stays_stopped() {
  log_resolve_ready
  put_chat 11 s1 "$(said d1 "$(ago 300)" "$1")" "$(turn_end "$(ago 300)")"
  judge_says judge_out 通す 子に返す 'そのまま続けて' なし
  run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]
  [ "$output" = 'stopped 11' ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(calls '^judge ')" -eq 0 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
}

@test "dependency wait: a marker followed by a trailing newline still skips the judge and stays stopped" {
  dep_marker_tail_stays_stopped $'保存して終了した。\n止まった理由: 依存待ち: https://github.com/o/r/issues/22\n'
}

@test "dependency wait: a marker followed by trailing space and CRLF still skips the judge and stays stopped" {
  dep_marker_tail_stays_stopped $'保存して終了した。\n止まった理由: 依存待ち: https://github.com/o/r/issues/22 \r\n'
}

# --- --help（出力語の意味。spec: dev-workflow-develop「epic-dispatch.sh は --help で出力語の意味を出す」） ---

# stdout の結果行の語頭の固定リスト（理由・番号が続くものは語頭だけ）
HELP_WORDS="nested orca tmux subagent launched skipped failed deferred sent relaunched notified unrecorded closed done stopped error expired timeout keepalive marked reaped gone kept unreadable pending dismissed told adopted none cleared"

# gh・orca・git を置かない PATH（bash だけ）で --help を呼ぶ
help_env() {
  local d="$BATS_TEST_TMPDIR/helpbin"
  mkdir -p "$d"
  ln -sf "$(command -v bash)" "$d/bash"
  EPIC_STATE_ROOT="$BATS_TEST_TMPDIR/help-state-root" PATH="$d" "$SCRIPT" "$@" 2>"$BATS_TEST_TMPDIR/stderr"
}

@test "--help: prints the usage and output words on stdout, exit 0, no side effects" {
  run help_env --help
  [ "$status" -eq 0 ]
  [ ! -s "$BATS_TEST_TMPDIR/stderr" ]
  for sub in route launch reply notify-closed wait mark reap pending-owner dismiss told child-log adopt clear max-parallel; do
    printf '%s\n' "$output" | grep -qE "^$sub( |\$)" || { echo "missing subcommand: $sub"; return 1; }
  done
  [ ! -e "$BATS_TEST_TMPDIR/help-state-root" ]
  [ "$(calls '.')" -eq 0 ]
}

@test "--help: -h is the same as --help" {
  run help_env --help
  want="$output"
  run help_env -h
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
}

@test "--help: every word of the fixed list is explained" {
  run help_env --help
  [ "$status" -eq 0 ]
  for w in $HELP_WORDS; do
    printf '%s\n' "$output" | grep -qF -- "$w" || { echo "missing word: $w"; return 1; }
  done
}

@test "--help: describes exit codes, the child-log columns, max-parallel and the child launch command" {
  run help_env --help
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qF 'exit 2'
  printf '%s\n' "$output" | grep -qF 'タブ区切り'
  printf '%s\n' "$output" | grep -qF 'EPIC_DISPATCH_MAX_PARALLEL'
  printf '%s\n' "$output" | grep -qF 'EPIC_DISPATCH_CLAUDE_CMD'
  printf '%s\n' "$output" | grep -qF 'EPIC_DISPATCH_MODEL'
}

@test "--help: every result word the script echoes to stdout is in the fixed list" {
  # echo "<語> $n / $* / $epic の形で、>&2 を伴わない行から語頭を機械抽出する
  words="$(grep -E 'echo "[a-z-]+ \$(n|\*|epic)' "$SCRIPT" | grep -v '>&2' \
    | grep -oE 'echo "[a-z-]+ \$' | sed -E 's/^echo "//; s/ \$$//' | sort -u)"
  [ -n "$words" ]
  for w in $words; do
    case " $HELP_WORDS " in
      *" $w "*) ;;
      *) echo "not in the fixed list: $w"; return 1 ;;
    esac
  done
}

@test "usage: no argument and an unknown subcommand still print the usage on stderr, exit 1, empty stdout" {
  run dispatch
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
  run dispatch nosuchcommand
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -qF 'usage:' "$BATS_TEST_TMPDIR/stderr"
}

@test "header comment points at epic-loop.md, not the removed epic.md section" {
  ! sed -n 1,5p "$SCRIPT" | grep -qF 'epic.md「回し方」' || return 1
  sed -n 1,5p "$SCRIPT" | grep -qF 'epic-loop.md'
}

@test "wait intervention: owner turns with large old logs never judge send close or restart" {
  for value in 主の返事待ち 作業報告; do
    resolve_pass
    put_transcript 90 150001
    put_turn 11 owner "$value"
    run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
    [ "$output" = 'timeout 11' ]
    [ "$(calls '^judge ')" -eq 0 ]
    [ "$(calls '^orca terminal send')" -eq 0 ]
    [ "$(calls '^orca terminal close')" -eq 0 ]
    [ "$(calls '^orca terminal create')" -eq 0 ]
  done
}

# owner-away（#1745）: put_turn の後に recorded_at を <秒> 前にする（<子> <秒>）
age_turn() {
  local f; f="$(rec_of 1122 "$1")"
  jq -c --arg t "$(ago "$2")" '.turn_state.recorded_at = $t' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}
away_wait() { gh_seq 11 open; run dispatch wait --interval 0 --timeout 0 --watch-stopped 11; }
no_touch() {
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  [ "$(calls '^judge ')" -eq 0 ]
}

@test "wait owner-away: an owner question older than the threshold is reported once and touches nothing" {
  make_stub orca
  put_record 11
  put_transcript 90 150001
  put_turn 11 owner 主の返事待ち
  age_turn 11 3700
  stop_before="$(rec_get 11 stop)"
  EPIC_DISPATCH_OWNER_AWAY_SEC=3600 away_wait
  [ "$status" -eq 0 ]; [ "$output" = 'owner-away 11' ]
  no_touch
  [ "$(rec_get 11 stop)" = "$stop_before" ]
  [ "$(rec_get 11 owner_away_told.generation)" = 1 ]
  [ "$(rec_get 11 owner_away_told.session_id)" = s1 ]
  EPIC_DISPATCH_OWNER_AWAY_SEC=3600 away_wait
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  no_touch
}

@test "wait owner-away: the default is 1800 seconds" {
  make_stub orca
  put_record 11
  put_turn 11 owner 主の返事待ち
  age_turn 11 1700
  unset EPIC_DISPATCH_OWNER_AWAY_SEC
  away_wait
  [ "$output" = 'timeout 11' ]
  age_turn 11 1900
  away_wait
  [ "$output" = 'owner-away 11' ]
}

@test "wait owner-away: not reported before the time, and the time is set by EPIC_DISPATCH_OWNER_AWAY_SEC" {
  make_stub orca
  put_record 11
  put_turn 11 owner 主の返事待ち
  age_turn 11 120
  EPIC_DISPATCH_OWNER_AWAY_SEC=7200 away_wait
  [ "$output" = 'timeout 11' ]
  [ "$(rec_get 11 owner_away_told)" = null ]
  EPIC_DISPATCH_OWNER_AWAY_SEC=60 away_wait
  [ "$status" -eq 0 ]; [ "$output" = 'owner-away 11' ]
  no_touch
}

@test "wait owner-away: a new owner input or non-owner or non-question turn is not reported" {
  make_stub orca
  local mutation
  for mutation in '.turn_input.generation=2' '.turn_state=null' '.turn_input.sender="parent" | .turn_state.value="作業報告"' '.turn_state.value="作業報告"' '.turn_state.value="完了"' '.status="done"'; do
    put_record 11
    put_turn 11 owner 主の返事待ち
    age_turn 11 7200
    f="$(rec_of 1122 11)"
    jq -c "$mutation" "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    EPIC_DISPATCH_OWNER_AWAY_SEC=60 away_wait
    [ "$output" = 'timeout 11' ]
    no_touch
  done
}

# --- wait の短い確認（#2010）: 通常の間隔の待ちを EPIC_DISPATCH_FAST_INTERVAL 秒に刻み、記録だけを読む ---
# sleep をスタブにして、<n> 回目の呼び出しで $STUB_CFG/sleep_hook_<n> を実行する（記録の書き換えを待ちの途中に起こす）
hook_sleep() {
  printf '%s\n' '#!/bin/bash' '{ printf sleep; printf " %q" "$@"; echo; } >> "$STUB_LOG"' \
    'n=$(( $(cat "$STUB_CFG/sleepn" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STUB_CFG/sleepn"' \
    '[ -e "$STUB_CFG/sleep_hook_$n" ] && bash "$STUB_CFG/sleep_hook_$n"; exit 0' > "$STUB_BIN/sleep"
  chmod +x "$STUB_BIN/sleep"
}
# 子 <N> の記録を、<n> 回目の sleep のあとに「止まり」の記録へ差し替える（<子> <回数> [<送り手>]）
stop_at_sleep() {
  local n="$1" at="$2" sender="${3:-parent}" f
  f="$(rec_of 1122 "$n")"
  cp "$f" "$BATS_TEST_TMPDIR/before-$n.json"
  put_turn "$n" "$sender"
  cp "$f" "$BATS_TEST_TMPDIR/after-$n.json"
  cp "$BATS_TEST_TMPDIR/before-$n.json" "$f"
  printf 'cp %q %q\n' "$BATS_TEST_TMPDIR/after-$n.json" "$f" > "$STUB_CFG/sleep_hook_$at"
}

@test "wait fast check: a stop written during the interval is reported after the fast interval, not the full interval" {
  make_stub orca
  hook_sleep
  put_record 11
  put_turn 11 owner 作業報告
  stop_at_sleep 11 3
  gh_seq 11 open
  run dispatch wait --watch-stopped --timeout 100000 11
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  [ "$(calls '^sleep 15$')" -eq 3 ]
  [ "$(calls '^sleep 300$')" -eq 0 ]
}

@test "wait fast check: a done mark of a --watch-done child ends the interval early" {
  make_stub orca
  hook_sleep
  put_record 11
  put_record 12
  cp "$(rec_of 1122 12)" "$BATS_TEST_TMPDIR/before-12.json"
  jq -c '.status = "done"' "$BATS_TEST_TMPDIR/before-12.json" > "$BATS_TEST_TMPDIR/after-12.json"
  printf 'cp %q %q\n' "$BATS_TEST_TMPDIR/after-12.json" "$(rec_of 1122 12)" > "$STUB_CFG/sleep_hook_2"
  gh_seq 11 open
  gh_seq 12 open
  run dispatch wait --watch-stopped --watch-done 12 --timeout 100000 11
  [ "$status" -eq 0 ]; [ "$output" = 'done 12' ]
  [ "$(calls '^sleep 15$')" -eq 2 ]
}

@test "wait fast check: the short checks call no gh, judge or orca; only full passes call gh" {
  make_stub orca
  hook_sleep
  put_record 11
  put_turn 11 owner 作業報告
  stop_at_sleep 11 25
  gh_seq 11 open
  : > "$STUB_LOG"
  run dispatch wait --watch-stopped --resolve 400 --timeout 100000 11
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  [ "$(calls '^sleep 15$')" -eq 25 ]
  # 全体の確認は 3 回（初め・1 回目の待ちのあと・早められた回）。子の state の確認は全体の確認ごとの 1 回だけで、
  # 短い確認の 22 回は gh を呼ばない（残りの gh は止まりが出たあとの --resolve の判断の材料の読み取り）
  [ "$(calls '^gh api repos/.*issues/11 --jq \.state$')" -eq 3 ]
  [ "$(calls '^judge ')" -eq 0 ]
  [ "$(calls '^orca terminal ')" -eq 0 ]
}

@test "wait fast check: the short checks add no gh or orca call at all (the total equals a run without slicing that has the same number of full passes)" {
  make_stub orca
  hook_sleep
  put_record 11
  put_turn 11 owner 作業報告
  stop_at_sleep 11 25
  gh_seq 11 open
  : > "$STUB_LOG"
  run dispatch wait --watch-stopped --timeout 100000 --interval 400 11
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  [ "$(calls '^sleep 15$')" -eq 25 ]
  fast_gh="$(calls '^gh ')"; fast_orca="$(calls '^orca ')"
  # 全体の確認は 2 回（初めと、止まりを出した回）。刻まない run（FAST_INTERVAL=0）は、止まりを 1 回目の待ちのあとに出して同じ 2 回にする
  rm -f "$STUB_CFG"/sleep_hook_* "$STUB_CFG/sleepn"
  put_turn 11 owner 主の返事待ち
  put_record 11
  put_turn 11 owner 作業報告
  stop_at_sleep 11 1
  gh_seq 11 open
  : > "$STUB_LOG"
  EPIC_DISPATCH_FAST_INTERVAL=0 run dispatch wait --watch-stopped --timeout 100000 --interval 400 11
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  [ "$(calls '^sleep 15$')" -eq 0 ]
  [ "$fast_gh" -gt 0 ]
  [ "$(calls '^gh ')" -eq "$fast_gh" ]
  [ "$(calls '^orca ')" -eq "$fast_orca" ]
}

@test "wait fast check: a child that keeps matching but reports nothing does not cut the interval, a new stopped child does" {
  make_stub orca
  hook_sleep
  put_record 11
  put_turn 11 owner 主の返事待ち
  age_turn 11 3700
  put_chat 11 s2 "$(said d1 "$(ago 3800)" '前のセッションの続き')" "$(chat_line user "$(ago 60 | sed 's/Z$/.500Z/')" '新しいセッションで再開した')"
  put_record 12
  put_turn 12 owner 作業報告
  stop_at_sleep 12 4
  gh_seq 11 open
  gh_seq 12 open
  EPIC_DISPATCH_OWNER_AWAY_SEC=3600 run dispatch wait --watch-stopped --timeout 100000 11 12
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 12' ]
  [ "$(calls '^sleep 15$')" -eq 4 ]
  [ "$(rec_get 11 owner_away_told)" = null ]
}

@test "wait fast check: EPIC_DISPATCH_FAST_INTERVAL 0 sleeps the whole interval, and an invalid value is a usage error" {
  make_stub orca
  hook_sleep
  put_record 11
  put_turn 11 owner 作業報告
  stop_at_sleep 11 1
  gh_seq 11 open
  EPIC_DISPATCH_FAST_INTERVAL=0 run dispatch wait --watch-stopped --interval 100 --timeout 100000 11
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  [ "$(calls '^sleep 100$')" -eq 1 ]
  [ "$(calls '^sleep 15$')" -eq 0 ]
  EPIC_DISPATCH_FAST_INTERVAL=abc run dispatch wait --watch-stopped --interval 100 --timeout 100000 11
  [ "$status" -eq 1 ]
}

@test "wait fast check: no slicing without --watch-stopped, with --interval 0, or when the interval is not longer than the fast interval" {
  make_stub orca
  hook_sleep
  put_record 11
  gh_seq 11 open closed
  run dispatch wait --interval 100 --timeout 100000 11
  [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
  [ "$(calls '^sleep 100$')" -eq 1 ]
  [ "$(calls '^sleep 15$')" -eq 0 ]
  : > "$STUB_LOG"
  gh_seq 11 open
  run dispatch wait --watch-stopped --interval 0 --timeout 0 11
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  [ "$(calls '^sleep ')" -eq 0 ]
  : > "$STUB_LOG"
  gh_seq 11 open closed; printf '0\n' > "$STUB_CFG/ghcount_11"
  run dispatch wait --watch-stopped --interval 10 --timeout 100000 11
  [ "$output" = 'closed 11' ]
  [ "$(calls '^sleep 10$')" -eq 1 ]
}

@test "wait owner-away: a child resumed in a new session with a newer owner input is not reported and nothing is written" {
  make_stub orca
  put_record 11
  put_turn 11 owner 主の返事待ち
  age_turn 11 3700
  put_chat 11 s2 "$(said d1 "$(ago 3800)" '前のセッションの続き')" "$(chat_line user "$(ago 60 | sed 's/Z$/.500Z/')" '新しいセッションで再開した')"
  EPIC_DISPATCH_OWNER_AWAY_SEC=3600 away_wait
  [ "$status" -eq 2 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = 'timeout 11' ]
  [ "$(rec_get 11 owner_away_told)" = null ]
  no_touch
}

@test "wait owner-away: the same session, an older input in another session or an unreadable log is still reported" {
  make_stub orca
  local kind
  for kind in same older none; do
    put_record 11
    put_turn 11 owner 主の返事待ち
    age_turn 11 3700
    rm -rf "$BATS_TEST_TMPDIR/projects"
    case "$kind" in
      same) put_chat 11 s1 "$(said d1 "$(ago 3800)" 'どちらに')" "$(chat_line user "$(ago 60)" '同じセッションの入力')" ;;
      older) put_chat 11 s2 "$(chat_line user "$(ago 7200)" '古い入力')" "$(said d1 "$(ago 7100)" 'どちらに')" ;;
      none) export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects" ;;
    esac
    EPIC_DISPATCH_OWNER_AWAY_SEC=3600 away_wait
    [ "$status" -eq 0 ] || { echo "kind=$kind status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
    [ "$output" = 'owner-away 11' ]
    [ "$(rec_get 11 owner_away_told.session_id)" = s1 ]
    no_touch
  done
}

@test "wait owner-away: past the threshold, --resolve only reports and calls nothing (#1828)" {
  make_stub orca
  make_judge
  set_current 400
  put_record 11
  put_transcript 90 150001
  put_turn 11 owner 主の返事待ち
  age_turn 11 3700
  gh_seq 11 open
  EPIC_DISPATCH_OWNER_AWAY_SEC=3600 run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]; [ "$output" = 'owner-away 11' ]
  no_touch
  [ "$(calls '^gh issue comment')" -eq 0 ]
  [ "$(rec_get 11 owner_away_told.generation)" = 1 ]
  [ "$(rec_get 11 owner_away_told.session_id)" = s1 ]
}

@test "wait owner-away: a leftover lock means no report and owner_away_told stays empty (#1828)" {
  make_stub orca
  put_record 11
  put_transcript 90 150001
  put_turn 11 owner 主の返事待ち
  age_turn 11 3700
  mkdir "$(rec_of 1122 11).lock"
  gh_seq 11 open
  EPIC_STATE_LOCK_TIMEOUT=0 EPIC_DISPATCH_OWNER_AWAY_SEC=3600 run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$output" = 'timeout 11' ]
  [ "$(rec_get 11 owner_away_told)" = null ] || [ -z "$(rec_get 11 owner_away_told)" ]
  no_touch
}

@test "wait owner-away: a parent question still goes through the stopped path" {
  make_stub orca
  put_record 11
  put_turn 11 parent 主の返事待ち
  age_turn 11 7200
  EPIC_DISPATCH_OWNER_AWAY_SEC=60 away_wait
  [ "$output" = 'stopped 11' ]
}

@test "wait owner-away: a record without turn state is not reported" {
  make_stub orca
  put_record 11
  EPIC_DISPATCH_OWNER_AWAY_SEC=0 away_wait
  [ "$output" = 'timeout 11' ]
}

@test "wait owner-away: an invalid EPIC_DISPATCH_OWNER_AWAY_SEC is a usage error" {
  make_stub orca
  put_record 11
  EPIC_DISPATCH_OWNER_AWAY_SEC=abc away_wait
  [ "$status" -eq 1 ]; [ -z "$output" ]
  grep -qF 'EPIC_DISPATCH_OWNER_AWAY_SEC' "$BATS_TEST_TMPDIR/stderr"
}

@test "wait owner-away: documented in the usage, the header and the references" {
  grep -q 'owner-away <N>' "$SCRIPT"
  grep -q 'EPIC_DISPATCH_OWNER_AWAY_SEC' "$SCRIPT"
  grep -qF '`stopped <N>...`・`owner-away <N>...` を該当するものだけこの順に（1〜4 行）' "$SCRIPT"
  grep -qF 'unrecorded / owner-away の順の 1〜5 行' "$SCRIPT"
  grep -q 'owner-away' "${PLUGIN_DIR}/skills/develop/references/epic-stop.md"
  grep -q 'owner-away' "${PLUGIN_DIR}/skills/develop/references/epic.md"
}

@test "wait intervention: an owner input or invalid state during judgement discards a pass" {
  local mutation f
  for mutation in '.turn_input.generation=2 | .turn_input.sender="owner" | .turn_state=null' '.turn_state=null' '.turn_input.session_id="new" | .turn_state.session_id="new"'; do
    resolve_pass
    put_transcript 90 150001
    f="$(rec_of 1122 11)"
    printf 'jq %q %q > %q.tmp && mv %q.tmp %q\n' "$mutation" "$f" "$f" "$f" "$f" > "$STUB_CFG/judge_hook"
    run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
    [ "$output" = 'closed 11' ]
    [ "$(calls '^judge ')" -eq 1 ]
    [ "$(calls '^orca terminal send')" -eq 0 ]
    [ "$(calls '^orca terminal close')" -eq 0 ]
    [ "$(calls '^orca terminal create')" -eq 0 ]
    [ ! -e "$STUB_CFG/comment_400" ]
  done
}

@test "wait intervention: keepalive cannot bypass owner or invalid state" {
  keepalive_wait_setup
  for value in 主の返事待ち 作業報告; do
    reset_keepalive_poll
    put_turn 11 owner "$value"
    run dispatch wait --watch-stopped --interval 1 --timeout 100 11
    [ "$(calls '^orca terminal send')" -eq 0 ]
    [ "$(calls '^orca terminal close')" -eq 0 ]
    [ "$(calls '^orca terminal create')" -eq 0 ]
  done
}

@test "wait intervention: material changes cannot rejudge owner or invalid turns" {
  rejudge_ready 11
  put_turn 11 owner 主の返事待ち
  judge_says judge_out 通す 範囲の内側 推奨どおり
  change_on_poll 11 2 2026-02-01T00:00:00Z changed '[]'
  EPIC_DISPATCH_OWNER_WAIT_SEC=4 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$(calls '^judge ')" -eq 0 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
}

@test "wait owner-wait: log-only question or owner input stays received until expired" {
  local row
  for row in "$(asked d2 "$(ago 1)")" "$(chat_line user "$(ago 1)" 'A でお願いします')"; do
    told_ready 11
    printf 0 > "$STUB_CFG/ghcount_11"
    chat_on_poll 11 2 "$row"
    EPIC_DISPATCH_OWNER_WAIT_SEC=4 run dispatch wait --interval 1 --timeout 2 --watch-stopped 11
    [ "$status" -eq 0 ]; [ "$output" = 'expired 11' ]
    [ "$(rec_get 11 stop)" = stopped-seen ]; [ "$(rec_get 11 stop_uuid)" = d1 ]
  done
}

@test "wait intervention: every nonpass result leaves large old terminals untouched" {
  local verdict
  for verdict in escalation no-question failure malformed empty; do
    resolve_pass
    put_transcript 90 150001
    case "$verdict" in
      escalation) judge_says judge_out 主に上げる 要確認 '' ;;
      no-question) judge_says judge_out 問いではない 報告 '' ;;
      failure) echo 1 > "$STUB_CFG/judge_exit" ;;
      malformed) echo broken > "$STUB_CFG/judge_out" ;;
      empty) judge_says judge_out 通す 範囲内 '' ;;
    esac
    run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 400 11
    [ "$status" -eq 0 ]
    [ "$(calls '^judge ')" -eq 1 ]
    [ "$(calls '^orca terminal send')" -eq 0 ]
    [ "$(calls '^orca terminal close')" -eq 0 ]
    [ "$(calls '^orca terminal create')" -eq 0 ]
    [ ! -e "$STUB_CFG/comment_400" ]
  done
}

@test "wait state: a new input at receipt lock cannot accept the stale stop" {
  make_stub orca
  put_record 11
  put_turn 11
  local f; f="$(rec_of 1122 11)"
  cat > "$STUB_BIN/mkdir" <<EOF_STUB
#!/bin/bash
if [ "\$1" = "$f.lock" ]; then
  jq '.turn_input.generation=2 | .turn_input.sender="owner" | .turn_state=null' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
fi
/bin/mkdir "\$@"
EOF_STUB
  chmod +x "$STUB_BIN/mkdir"
  wait_stop
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  [ "$(rec_get 11 stop)" = '' ]; [ "$(rec_get 11 stop_turn)" = null ]
  [ "$(calls '^orca worktree set')" -eq 0 ]
}

@test "keepalive recovery: filling an empty received uuid enables told and keepalive" {
  keepalive_wait_setup
  local f dir
  f="$(rec_of 1122 11)"
  jq '.stop_uuid=""' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  dir="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$BATS_TEST_TMPDIR/work/issue-11" | sed 's/[^A-Za-z0-9]/-/g')"
  jq -c 'if .uuid != null then .message.content="元の質問？" else . end' "$dir/s.jsonl" > "$dir/s1.jsonl"
  rm -f "$dir/s.jsonl"
  gh_seq 11 open
  run dispatch wait --watch-stopped --interval 0 --timeout 0 11
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  [ "$(rec_get 11 stop_uuid)" = "$MAIN_UUID" ]
  run dispatch told 11 "$MAIN_UUID"
  [ "$status" -eq 0 ]; [ "$output" = 'told 11' ]
  gh_seq 11 open closed
  reset_keepalive_poll
  run dispatch wait --watch-stopped --interval 1 --timeout 100 11
  [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
  [ "$(calls '^orca terminal send ')" -eq 1 ]
}

# P3-F1 recovery (#1744): a parent-started work report saved with dependency_wait:true
# is received from the state record alone and restarted with reply --as parent.
@test "dependency wait: real child report wakes the parent and restarts after the dependency closes (P3-F1)" {
  make_stub orca
  make_judge
  set_current 400
  put_record 11
  set_terms 11 term-a-11
  local wt="$BATS_TEST_TMPDIR/work/issue-11" log="$BATS_TEST_TMPDIR/child.jsonl"
  local dep_url='https://github.com/oratta/claude-harness/issues/22' text payload
  git init -q "$wt"
  wt="$(cd "$wt" && pwd -P)"
  local f; f="$(rec_of 1122 11)"
  jq --arg w "$wt" '.worktree=$w' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  # #1766: the hook records only registered sessions, so the child's startup input registers s1 first.
  payload="$(jq -cn --arg w "$wt" --arg l "$log" '{hook_event_name:"UserPromptSubmit",cwd:$w,
    session_id:"s1",transcript_path:$l,prompt:"/develop #11 （エピック #1122 の子。親ワークツリー /parent から Orca で起動）"}')"
  run bash -c 'printf "%s" "$1" | "$2"' _ "$payload" "$PLUGIN_DIR/scripts/epic-child-state.sh"
  [ "$status" -eq 0 ]; [ "$(rec_get 11 turn_input.sender)" = startup ]
  payload="$(printf '%s' "$payload" | jq -c '.prompt="親エピック #400 の判断: 続ける"')"
  run bash -c 'printf "%s" "$1" | "$2"' _ "$payload" "$PLUGIN_DIR/scripts/epic-child-state.sh"
  [ "$status" -eq 0 ]; [ "$(rec_get 11 turn_input.sender)" = parent ]
  printf '%s\n' '{"id":22,"number":22,"state":"open"}' > "$STUB_CFG/dependency_22"
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh api repos/oratta/claude-harness/issues/11/dependencies/blocked_by -X POST -F issue_id=22
  [ "$status" -eq 0 ]
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh api repos/oratta/claude-harness/issues/11/dependencies/blocked_by
  [ "$status" -eq 0 ]; [ "$(printf '%s' "$output" | jq '.[0].id')" -eq 22 ]
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh issue comment 11 --body "$(printf '子の停止: 依存待ち\n依存先: %s\n待つ理由: 前提の修正\n再開条件: 前提の完了\n再開に要る途中経過: commit aaa111\n再開手順: ゲートを取り直す' "$dep_url")"
  [ "$status" -eq 0 ]
  text="$(printf '登録と途中経過を保存した。\n止まった理由: 依存待ち: %s\n状態: 作業報告 — 前提の完了後に再開する' "$dep_url")"
  jq -cn --arg text "$text" '{type:"assistant",sessionId:"s1",message:{role:"assistant",content:$text}}' > "$log"
  payload="$(printf '%s' "$payload" | jq -c --arg text "$text" '.hook_event_name="Stop" | .last_assistant_message=$text')"
  run bash -c 'printf "%s" "$1" | "$2"' _ "$payload" "$PLUGIN_DIR/scripts/epic-child-state.sh"
  [ "$status" -eq 0 ]; [ -z "$output" ]
  [ "$(rec_get 11 turn_state.value)" = 作業報告 ]
  [ "$(jq -c '.turn_state.dependency_wait' "$f")" = true ]
  gh_seq 11 open
  gh_seq 22 open closed
  run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  [ "$(jq -c '.stop_turn' "$f")" = '{"generation":2,"session_id":"s1"}' ]
  # The same generation is never received twice.
  run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]
  case "$output" in 'pending 11'|'pending 11 '*) ;; *) echo "$output"; false ;; esac
  # The prerequisite closes through the existing wait closing notification.
  run dispatch wait --interval 0 --timeout 0 22
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 22' ]
  run dispatch wait --interval 0 --timeout 0 22
  [ "$status" -eq 0 ]; [ "$output" = 'closed 22' ]
  jq '.state="closed" | .state_reason="completed"' "$STUB_CFG/registered_dependency" > "$STUB_CFG/closed_dependency"
  mv "$STUB_CFG/closed_dependency" "$STUB_CFG/registered_dependency"
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh api repos/oratta/claude-harness/issues/11/dependencies/blocked_by
  [ "$status" -eq 0 ]; [ "$(printf '%s' "$output" | jq -r '.[0].state_reason')" = completed ]
  run dispatch reply --relaunch --as parent 400 11 '依存が解けたので再開する'
  [ "$status" -eq 0 ]; [ "$output" = 'relaunched 11' ]
  starts_with "$(cat "$STUB_CFG/sent_term-11")" '/develop #11 '
  grep -qF '依存が解けたので再開する' "$STUB_CFG/sent_term-11"
  [ "$(calls '^judge ')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 1 ]
}

# #1744: set turn_state.dependency_wait on child <N> to a JSON value, or delete it with "absent".
set_dep() {
  local f; f="$(rec_of 1122 "$1")"
  if [ "$2" = absent ]; then
    jq 'del(.turn_state.dependency_wait)' "$f" > "$f.tmp"
  else
    jq --argjson v "$2" '.turn_state.dependency_wait = $v' "$f" > "$f.tmp"
  fi
  mv "$f.tmp" "$f"
}

@test "dependency wait state: only boolean true on a parent work report is a stop; others never judge" {
  make_stub orca
  make_judge
  set_current 400
  local v
  for v in absent false '"true"' 1 null '[]' '{}'; do
    put_record 11
    put_turn 11 parent 作業報告
    set_dep 11 "$v"
    gh_seq 11 open
    : > "$STUB_LOG"
    run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
    [ "$status" -eq 2 ] || { echo "v=$v $output"; false; }
    [ "$output" = 'timeout 11' ]
    [ "$(calls '^judge ')" -eq 0 ]; [ "$(calls '^orca terminal')" -eq 0 ]
  done
}

@test "dependency wait state: owner questions pass with absent or false and are excluded by non-boolean" {
  make_stub orca
  make_judge
  set_current 400
  local v
  for v in absent false; do
    put_record 11
    put_turn 11 parent 主の返事待ち
    set_dep 11 "$v"
    wait_stop
    [ "$status" -eq 0 ] || { echo "v=$v $output"; false; }
    [ "$output" = 'stopped 11' ]
    [ "$(rec_get 11 stop)" = stopped-seen ]
  done
  for v in '"true"' 1 null '[]' '{}'; do
    put_record 11
    put_turn 11 parent 主の返事待ち
    set_dep 11 "$v"
    gh_seq 11 open
    : > "$STUB_LOG"
    run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
    [ "$status" -eq 2 ] || { echo "v=$v $output"; false; }
    [ "$output" = 'timeout 11' ]
    [ "$(rec_get 11 turn_state.value)" = 主の返事待ち ]
    [ "$(calls '^judge ')" -eq 0 ]; [ "$(calls '^orca terminal')" -eq 0 ]
  done
}

@test "dependency wait state: a dependency stop is received without a log and never judged" {
  make_stub orca
  make_judge
  set_current 400
  local sender
  for sender in parent startup; do
    put_record 11
    put_turn 11 "$sender" 作業報告
    set_dep 11 true
    gh_seq 11 open
    : > "$STUB_LOG"
    run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
    [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
    [ "$(rec_get 11 stop)" = stopped-seen ]
    [ "$(calls '^judge ')" -eq 0 ]; [ "$(calls '^orca terminal')" -eq 0 ]
    run dispatch pending-owner 11
    [ "$status" -eq 0 ]; [ "$output" = 'pending 11' ]
  done
}

@test "dependency wait state: pending-owner keeps a received dependency stop even when the log moved" {
  make_stub orca
  set_current 400
  set_terms 11 term-a-11
  put_record 11 stop=stopped-seen stop_uuid=d1
  put_turn 11 parent 作業報告
  set_dep 11 true
  local f; f="$(rec_of 1122 11)"
  jq '.stop_turn={generation:1,session_id:"s1"}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  put_chat 11 s1 "$(said d1 "$(ago 300)" 'a')" "$(said d2 "$(ago 200)" 'b')" "$(turn_end "$(ago 200)")"
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]; [ "$output" = 'pending 11 d1' ]
  # reply --as parent does not drop the valid dependency stop because of the moved log either.
  run dispatch reply --relaunch --as parent 400 11 '依存が解けたので再開する'
  [ "$status" -eq 0 ]; [ "$output" = 'relaunched 11' ]
  jq '.stop="stopped-seen"' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  # A changed generation is not restored from the old stop.
  jq '.turn_input.generation=2 | .turn_input.sender="owner" | .turn_state=null' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "dependency wait state: owner turns with dependency_wait true and large old logs never intervene" {
  local value
  for value in 主の返事待ち 作業報告; do
    resolve_pass
    put_transcript 90 150001
    put_turn 11 owner "$value"
    set_dep 11 true
    run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
    [ "$output" = 'timeout 11' ]
    [ "$(calls '^judge ')" -eq 0 ]
    [ "$(calls '^orca terminal send')" -eq 0 ]
    [ "$(calls '^orca terminal close')" -eq 0 ]
    [ "$(calls '^orca terminal create')" -eq 0 ]
  done
}

@test "dependency wait state: an owner input after receipt makes reply --as parent go to the running terminal without a relaunch" {
  make_stub orca
  set_current 400
  set_terms 11 term-a-11
  put_record 11
  put_turn 11 parent 作業報告
  set_dep 11 true
  wait_stop
  [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
  local f; f="$(rec_of 1122 11)"
  jq '.turn_input.generation=2 | .turn_input.sender="owner" | .turn_state=null' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --as parent 400 11 '依存が解けたので再開する'
  [ "$status" -eq 0 ]; [ "$output" = 'sent 11' ]
  [ "$(calls '^orca terminal send --terminal term-a-11 ')" -eq 1 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
  # The next wait records the resume; the old stop is not restored as a dependency stop.
  wait_stop
  [ "$(rec_get 11 stop)" = resumed ]
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "dependency wait state: keepalive does not poke a dependency stop" {
  keepalive_wait_setup
  local f; f="$(rec_of 1122 11)"
  jq '.turn_state.value="作業報告" | .turn_state.dependency_wait=true' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  reset_keepalive_poll
  keepalive_chat 3000
  run dispatch wait --watch-stopped --interval 1 --timeout 100 11
  [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
  case "$(jq -r '.keepalive' "$f")" in *' skipped not-stopped') ;; *) jq -r .keepalive "$f"; false ;; esac
}

@test "dependency wait state: material changes do not rejudge a dependency stop" {
  rejudge_ready 11
  local f; f="$(rec_of 1122 11)"
  jq '.turn_state.value="作業報告" | .turn_state.dependency_wait=true' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  judge_says judge_out 通す 範囲の内側 推奨どおり
  change_on_poll 11 2 2026-02-01T00:00:00Z '' "[$(cmt 7 2026-02-01T00:00:00Z 'A でお願いします')]"
  EPIC_DISPATCH_OWNER_WAIT_SEC=4 run dispatch wait --interval 1 --timeout 2 --watch-stopped --resolve 400 11
  [ "$(calls '^judge ')" -eq 0 ]
  [ "$(calls '^orca terminal send')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
}

@test "dependency wait state: an old parent work report without the field is not supplemented from log or comments" {
  make_stub orca
  make_judge
  set_current 400
  put_record 11
  put_turn 11 parent 作業報告
  local dep_url='https://github.com/oratta/claude-harness/issues/22'
  printf '%s\n' '{"id":22,"number":22,"state":"open"}' > "$STUB_CFG/dependency_22"
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh api repos/oratta/claude-harness/issues/11/dependencies/blocked_by -X POST -F issue_id=22
  run env PATH="$STUB_BIN:/usr/bin:/bin" gh issue comment 11 --body "$(printf '子の停止: 依存待ち\n依存先: %s' "$dep_url")"
  put_chat 11 s1 "$(said d1 "$(ago 300)" "$(printf '止まった理由: 依存待ち: %s\n状態: 作業報告 — 待つ' "$dep_url")")" "$(turn_end "$(ago 300)")"
  gh_seq 11 open
  : > "$STUB_LOG"
  run dispatch wait --interval 0 --timeout 0 --watch-stopped --resolve 400 11
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]; [ -z "$output" ]
  [ "$(calls '^judge ')" -eq 0 ]; [ "$(calls '^orca terminal')" -eq 0 ]
}

# #1742: direct replies share wait --resolve's size/time decision.
reply_auto_ready() {
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  reply_ready term-a-11
  put_record 11 status=waiting stop=stopped stop_uuid=$MAIN_UUID
  : > "$STUB_LOG"
}

assert_reply_auto() {
  local as="$1" expected="$2" sent header
  run dispatch reply --as "$as" 400 11 '回答'
  [ "$status" -eq 0 ] || { echo "$output"; cat "$BATS_TEST_TMPDIR/stderr"; return 1; }
  if [ "$expected" = 1 ]; then
    [ "$output" = 'relaunched 11' ]
    [ "$(calls '^orca terminal close')" -eq 1 ]
    [ "$(calls '^orca terminal create')" -eq 1 ]
    [ "$(first_line '^orca terminal close')" -lt "$(first_line '^orca terminal create')" ]
    sent="$(cat "$STUB_CFG/sent_term-11")"
    starts_with "$sent" '/develop #11 '
  else
    [ "$output" = 'sent 11' ]
    [ "$(calls '^orca terminal close')" -eq 0 ]
    [ "$(calls '^orca terminal create')" -eq 0 ]
    sent="$(cat "$STUB_CFG/sent_term-a-11")"
  fi
  case "$as" in
    parent) header='親エピック #400 の判断（主の承認ではない）: 回答' ;;
    owner) header='主の返事（親エピック #400 経由）: 回答' ;;
  esac
  [[ "$sent" == *"$header" ]] || return 1
}

@test "reply auto: both senders use size boundaries with context exit 0 and 2" {
  for as in parent owner; do
    for ctx in 149999 150000 150001; do
      for cap in 1 999999; do
        reply_auto_ready
        put_transcript 5 "$ctx"
        expected=0
        [ "$ctx" -lt 150000 ] || expected=1
        DEV_WORKFLOW_CONTEXT_CAP="$cap" assert_reply_auto "$as" "$expected"
      done
    done
  done
}

@test "reply auto: both senders use the 3600-second boundary regardless of compact" {
  for as in parent owner; do
    for compact in 0 1; do
      reply_auto_ready
      put_transcript 60 100000 "$compact"
      assert_reply_auto "$as" 1
    done
  done
}

@test "reply auto: missing ambiguous and partly unmeasurable logs use independent conditions" {
  # Control only the fixture clock: the two generation calls cross a second boundary.
  local fixture_now='' shared_ts file
  python3() {
    if [ -n "$fixture_now" ] && [ "$1" = -c ] && [[ "$2" == *'datetime.datetime.now(datetime.timezone.utc)'* ]]; then
      local code="$2"
      code="${code//datetime.datetime.now(datetime.timezone.utc)/datetime.datetime.fromisoformat('$fixture_now')}"
      command python3 -c "$code"
    else
      command python3 "$@"
    fi
  }
  for as in parent owner; do
    reply_auto_ready
    [ "$CLAUDE_PROJECTS_DIR" = "$BATS_TEST_TMPDIR/projects" ]
    assert_reply_auto "$as" 0
    fixture_now='2026-01-01T00:00:00+00:00'
    shared_ts='2025-12-31T23:55:00.000Z'
    put_transcript 5 160000 0 s1 "$shared_ts"
    fixture_now='2026-01-01T00:00:01+00:00'
    put_transcript 5 160000 0 s2 "$shared_ts"
    file="$(find "$CLAUDE_PROJECTS_DIR" -name s1.jsonl)"
    [ "$(jq -r 'select(.subtype == "turn_duration") | .timestamp' "$file")" = "$shared_ts" ]
    [ "$(jq -r 'select(.subtype == "turn_duration") | .timestamp' "${file%/*}/s2.jsonl")" = "$shared_ts" ]
    assert_reply_auto "$as" 0
    fixture_now=''
    reply_auto_ready
    put_record 11 status=waiting stop=stopped stop_uuid=$MAIN_UUID
    # stop_uuid selects the main log even with an unrelated second log.
    file="$(find "$CLAUDE_PROJECTS_DIR" -name s2.jsonl)"
    printf '%s\n' '{"type":"assistant","entrypoint":"cli","uuid":"other"}' > "$file"
    assert_reply_auto "$as" 1
    reply_auto_ready
    put_transcript 60 0
    assert_reply_auto "$as" 1
    reply_auto_ready
    # Keep the main log selectable while only its latest usage row has no valid time.
    put_transcript 5 0
    file="$(find "$CLAUDE_PROJECTS_DIR" -name s1.jsonl)"
    printf '%s\n' '{"type":"assistant","timestamp":"invalid","message":{"usage":{"input_tokens":150000}}}' >> "$file"
    assert_reply_auto "$as" 1
    reply_auto_ready
    put_transcript 5 0
    assert_reply_auto "$as" 0
    # Remove fixture logs before checking the next sender's missing-log case.
    rm -f "$file" "${file%/*}/s2.jsonl"
  done
}

@test "reply auto: threshold overrides and zero apply to both senders" {
  for as in parent owner; do
    reply_auto_ready
    put_transcript 5 150000
    EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS=200000 assert_reply_auto "$as" 0
    reply_auto_ready
    put_transcript 5 100000
    assert_reply_auto "$as" 0
    reply_auto_ready
    EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS=0 assert_reply_auto "$as" 1
    reply_auto_ready
    put_transcript 60 100000
    EPIC_DISPATCH_RELAUNCH_IDLE_SEC=7200 assert_reply_auto "$as" 0
    reply_auto_ready
    put_transcript 5 100000
    EPIC_DISPATCH_RELAUNCH_IDLE_SEC=0 assert_reply_auto "$as" 1
    reply_auto_ready
    EPIC_DISPATCH_RELAUNCH_MIN_TOKENS=1 assert_reply_auto "$as" 0
  done
}

@test "reply auto: invalid thresholds fail before terminal operations but explicit relaunch bypasses them" {
  for as in parent owner; do
    for name in EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS EPIC_DISPATCH_RELAUNCH_IDLE_SEC; do
      for val in '' -1 150k; do
        reply_auto_ready
        run env "$name=$val" "$SCRIPT" reply --as "$as" 400 11 '回答'
        [ "$status" -eq 1 ]
        [[ "$output" == *"$name"* ]] || return 1
        [[ "$output" == *'usage:'* ]] || return 1
        [ "$(calls '^orca terminal')" -eq 0 ]
      done
    done
    reply_auto_ready
    put_transcript 5 100000
    EPIC_DISPATCH_RELAUNCH_FORCE_TOKENS=bad EPIC_DISPATCH_RELAUNCH_IDLE_SEC='' \
      run dispatch reply --relaunch --as "$as" 400 11 '回答'
    [ "$status" -eq 0 ]
    [ "$output" = 'relaunched 11' ]
  done
}

@test "reply auto: resumed records and moved logs get the answer in the running terminal, never a selected relaunch" {
  for as in parent owner; do
    reply_auto_ready
    put_transcript 60 160000
    put_record 11 status=running stop=resumed stop_uuid=$MAIN_UUID
    run dispatch reply --as "$as" 400 11 '回答'
    [ "$status" -eq 0 ]
    [ "$output" = 'sent 11' ] || { echo "as=$as output=$output"; false; }
    [ "$(calls '^orca terminal send')" -eq 1 ]
    [ "$(calls '^orca terminal close')" -eq 0 ]
    [ "$(calls '^orca terminal create')" -eq 0 ]
    reply_auto_ready
    put_transcript 60 160000
    put_record 11 status=waiting stop=stopped-seen stop_uuid=$MAIN_UUID
    file="$(find "$CLAUDE_PROJECTS_DIR" -name s1.jsonl)"
    printf '{"type":"user","uuid":"d2","timestamp":"%s","message":{"content":"回答済み"}}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$file"
    run dispatch reply --as "$as" 400 11 '回答'
    [ "$status" -eq 0 ]
    [ "$output" = 'sent 11' ] || { echo "as=$as output=$output"; false; }
    [ "$(calls '^orca terminal send')" -eq 1 ]
    [ "$(calls '^orca terminal close')" -eq 0 ]
    [ "$(calls '^orca terminal create')" -eq 0 ]
  done
}

@test "reply auto: docs distinguish automatic reply from manual notify-closed" {
  f="$PLUGIN_DIR/skills/develop/references/reply-after-idle.md"
  grep -F -- '--as parent' "$f" | grep -F -- '--as owner' | grep -F -- '--relaunch' | grep -qF '自動判定'
  grep -F 'notify-closed' "$f" | grep -qF '本体が'
  grep -F 'notify-closed' "$f" | grep -qF '`--relaunch` が効くのは止まっている子だけ'
  grep -qF '完了の印の無い completed の子への `scripts/epic-dispatch.sh notify-closed`' "$f"
  ! grep -qF '停止中の completed の子' "$f" || return 1
  grep -F '明示' "$f" | grep -qF -- '--relaunch'
}

@test "reply auto: cleanup docs skip finish-only replies within existing safe conditions" {
  f="$PLUGIN_DIR/skills/develop/references/epic-loop.md"
  grep -F 'マージ済み・残作業なしなら' "$f" | grep -F '印・推定の `done`' | grep -qF '手順 3 で片付け'
  grep -F '終えて' "$f" | grep -F 'reply' | grep -qF '省く'
  epic_step 2 | grep -F '対象外は `status` が `waiting`・未受領の `stopped`' | grep -qF '受領済みの `stopped-seen` は対象'
  ! grep -qF 'stopped / stopped-seen は完了推定の対象外' "$f" || return 1
  epic_step 4 | grep -F 'notify-closed' | grep -qF '止まった印を問わず'
  grep -F 'not-done' "$f" | grep -qF 'reap'
  grep -F 'notify-closed' "$f" | grep -qF 'mark done'
}

# --- 作業待ちの子への声かけ（#1777 epic-background-keepalive-send） ---
# 記録: Orca の作業報告に background_wait。会話: turn_input.transcript_path の現行 CLI 1 本。
BGW_SID=bbbbbbbb-2222-4222-8222-222222222222
bgw_log() { printf '%s/bgw.jsonl' "$BATS_TEST_TMPDIR"; }
bgw_stamp() { jq -rn --argjson t "$1" '$t | todate'; }
# bgw_record [sender] [value] [dependency_wait] [started_at の何秒前] [項目=値...]（put_record に渡す）
bgw_record() {
  local sender="${1:-parent}" value="${2:-作業報告}" dep="${3:-false}" age="${4-3600}" f
  shift 4 2>/dev/null || shift "$#"
  put_record 11 session=term-11 "$@"
  f="$(rec_of 1122 11)"
  jq -c --arg sender "$sender" --arg value "$value" --argjson dep "$dep" --arg path "$(bgw_log)" \
    --arg sid "$BGW_SID" --arg started "$(bgw_stamp "$((KEEPALIVE_TEST_NOW - age))")" '
    .turn_input = {generation:2, session_id:$sid, sender:$sender, received_at:"2026-01-01T00:00:00Z",
      transcript_path:$path, transcript_offset:0}
    | .turn_state = {generation:2, session_id:$sid, value:$value, summary:"agent A の結果待ち",
      recorded_at:"2026-01-01T00:00:01Z", dependency_wait:$dep,
      background_wait:{id:"agent-A1", started_at:$started}}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}
bgw_started() { jq -r .turn_state.background_wait.started_at "$(rec_of 1122 11)"; }
# bgw_chat [最後のリクエストの何秒前] [TTL] [キャッシュ書き込みの何秒前]: 依頼 → ツール → 作業待ちの行と状態行
bgw_chat() {
  python3 - "$(bgw_log)" "$KEEPALIVE_TEST_NOW" "${1-3000}" "${2-1h}" "${3-7200}" "$BGW_SID" "$(rec_of 1122 11)" <<'PYCODE'
import datetime, json, sys
p, now, age, ttl, wage, sid, record = sys.argv[1:]
with open(record) as f: state = json.load(f).get("turn_state") or {}
bg = state.get("background_wait")
if not isinstance(bg, dict): bg = {}
started, ident = bg.get("started_at", ""), bg.get("id", "")
now, age, wage = int(now), int(age), int(wage)
def stamp(t): return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).isoformat()
base = dict(sessionId=sid, entrypoint='cli')
rows = [dict(base, type='user', timestamp=stamp(now-9000), message=dict(role='user', content='親エピック #1122 から: 続けて')),
        dict(base, type='assistant', timestamp=stamp(now-wage), message=dict(content=[dict(type='tool_use', id='t1', name='Agent', input={})],
             usage=dict(input_tokens=10, cache_creation_input_tokens=100, cache_creation={'ephemeral_'+ttl+'_input_tokens': 100}))),
        dict(base, type='user', timestamp=stamp(now-wage+1), message=dict(role='user', content=[dict(type='tool_result', tool_use_id='t1', content='async_launched')])),
        dict(base, type='assistant', timestamp=stamp(now-age), message=dict(content=[dict(type='text',
             text='agent A を待ちます。\n\n作業待ち: %s %s\n状態: %s — %s' % (ident, started, state.get('value', ''), state.get('summary', '')))],
             usage=dict(input_tokens=0, cache_read_input_tokens=200000)))]
with open(p, 'w') as f:
    for row in rows: f.write(json.dumps(row, ensure_ascii=False)+'\n')
PYCODE
}
# bgw_append <user|assistant> <本文> [何秒前] [追加の JSON]
bgw_append() {
  local extra="${4:-}"; [ -n "$extra" ] || extra='{}'
  jq -cn --arg type "$1" --arg text "$2" --arg ts "$(bgw_stamp "$((KEEPALIVE_TEST_NOW - ${3-2000}))")" \
    --arg sid "$BGW_SID" --argjson extra "$extra" \
    '{type:$type, sessionId:$sid, entrypoint:"cli", timestamp:$ts, message:{role:$type, content:$text}} + $extra' >> "$(bgw_log)"
}
bgw_setup() {
  keepalive_orca_setup
  set_current 400
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  export KEEPALIVE_TEST_NOW=2000000000
  # date +%s の k 回目の前に $STUB_CFG/date_hook_<k> があれば実行する（観測の途中の変化を差し込む）
  cat > "$STUB_BIN/date" <<'DATE'
#!/bin/bash
if [ "$*" = '+%s' ]; then
  k=$(( $(cat "$STUB_CFG/datecount" 2>/dev/null || echo 0) + 1 )); echo "$k" > "$STUB_CFG/datecount"
  [ ! -e "$STUB_CFG/date_hook_$k" ] || bash "$STUB_CFG/date_hook_$k" >/dev/null 2>&1
  echo "$KEEPALIVE_TEST_NOW"
else /bin/date "$@"; fi
DATE
  chmod +x "$STUB_BIN/date"
  bgw_record
  bgw_chat
}
bgw_run() {
  reset_keepalive_poll
  rm -f "$STUB_CFG/datecount"
  gh_seq 11 open closed
  run dispatch wait --watch-stopped --interval 1 --timeout 100 11
  # 依存待ち・完了の記録は wait の既存の止まりの検知が先に返す（出力の契約は既存のまま）
  [ "${1-}" = any ] || { [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]; }
}
bgw_sends() { [ "$(calls '^orca terminal send ')" -eq "$1" ]; }
bgw_text() { python3 "$PLUGIN_DIR/scripts/child-log-read.py" --keepalive-text background; }

@test "background keepalive: a large Orca work wait gets the background text once without stop-only steps" {
  bgw_setup
  bgw_run
  bgw_sends 1
  [ "$(cat "$STUB_CFG/sent_term-11")" = "$(bgw_text)" ]
  [ "$(cat "$STUB_CFG/sent_term-11")" != "$(python3 "$PLUGIN_DIR/scripts/child-log-read.py" --keepalive-text)" ]
  keepalive_note_is sent
  [ "$(rec_get 11 stop)" = "" ]
  [ "$(calls '^gh issue comment ')" -eq 0 ]; [ "$(calls '/comments')" -eq 0 ]
  [ "$(calls '^orca terminal create ')" -eq 0 ]; [ "$(calls '^orca terminal close ')" -eq 0 ]
}

@test "background keepalive: startup work waits send the background text once" {
  bgw_setup
  bgw_record startup; bgw_chat
  bgw_run; bgw_sends 1
  [ "$(cat "$STUB_CFG/sent_term-11")" = "$(bgw_text)" ]
  keepalive_note_is sent
}

@test "background keepalive: owner, plain report, dependency wait, done, waiting, stopped and malformed records send nothing" {
  bgw_setup
  local c
  for c in owner plain dep done waiting stopped seenkept badid extra gen sid bgtrue bgstr bgnull bgarr bgempty idnum timenum badutc offsetutc statenull legacy tmux failed nosession noworktree; do
    case "$c" in
      owner) bgw_record owner ;;
      dep) bgw_record parent 作業報告 true ;;
      done) bgw_record parent 完了 ;;
      waiting) bgw_record parent 作業報告 false 3600 status=waiting ;;
      stopped|stopped-seen) bgw_record parent 作業報告 false 3600 stop="$c" ;;
      tmux) bgw_record parent 作業報告 false 3600 launcher=tmux ;;
      failed) bgw_record parent 作業報告 false 3600 launch_failed=x ;;
      nosession) bgw_record; jq -c '.session=""' "$(rec_of 1122 11)" > "$BATS_TEST_TMPDIR/r" && mv "$BATS_TEST_TMPDIR/r" "$(rec_of 1122 11)" ;;
      noworktree) bgw_record parent 作業報告 false 3600 worktree=/nonexistent/issue-11 ;;
      *) bgw_record ;;
    esac
    local f; f="$(rec_of 1122 11)"
    case "$c" in
      plain) jq -c 'del(.turn_state.background_wait)' "$f" > "$f.t" ;;
      badid) jq -c '.turn_state.background_wait.id="bad id"' "$f" > "$f.t" ;;
      extra) jq -c '.turn_state.background_wait.x=1' "$f" > "$f.t" ;;
      seenkept) jq -c --arg sid "$BGW_SID" '.stop="stopped-seen" | .stop_turn={generation:2,session_id:$sid}' "$f" > "$f.t" ;;
      sid) jq -c '.turn_state.session_id="old-session"' "$f" > "$f.t" ;;
      bgtrue) jq -c '.turn_state.background_wait=true' "$f" > "$f.t" ;;
      bgstr) jq -c '.turn_state.background_wait="agent-A1"' "$f" > "$f.t" ;;
      bgnull) jq -c '.turn_state.background_wait=null' "$f" > "$f.t" ;;
      bgarr) jq -c '.turn_state.background_wait=[]' "$f" > "$f.t" ;;
      bgempty) jq -c '.turn_state.background_wait={}' "$f" > "$f.t" ;;
      idnum) jq -c '.turn_state.background_wait.id=42' "$f" > "$f.t" ;;
      timenum) jq -c '.turn_state.background_wait.started_at=2000000000' "$f" > "$f.t" ;;
      badutc) jq -c '.turn_state.background_wait.started_at="2026-02-30T00:00:00Z"' "$f" > "$f.t" ;;
      offsetutc) jq -c --arg t "$(bgw_started)" '.turn_state.background_wait.started_at=($t | sub("Z$"; "+00:00"))' "$f" > "$f.t" ;;
      statenull) jq -c '.turn_state=null' "$f" > "$f.t" ;;
      legacy) jq -c 'del(.turn_input,.turn_state)' "$f" > "$f.t" ;;
      gen) jq -c '.turn_state.generation=1' "$f" > "$f.t" ;;
      *) cp "$f" "$f.t" ;;
    esac
    mv "$f.t" "$f"
    bgw_chat
    # 候補検査を単独でも確かめる。ログ側の拒否や wait の停止受領に隠れない。
    case "$c" in
      tmux|failed|nosession|noworktree) ;;
      *)
        sed -n "/^WAIT_TURN_DEFS='/,/^'$/p" "$SCRIPT" > "$BATS_TEST_TMPDIR/defs.sh"
        run bash -c 'source "$1"; jq -e "$WAIT_TURN_DEFS""bg_turn" "$2"' _ "$BATS_TEST_TMPDIR/defs.sh" "$f"
        [ "$status" -eq 1 ]; [ "$output" = false ]
        ;;
    esac
    bgw_run any
    echo "$c: $output / $(jq -r .keepalive "$f")" >&3
    bgw_sends 0
    case "$c" in
      dep) [ "$output" = 'stopped 11' ]; [ "$(rec_get 11 keepalive)" = null ] ;;
      tmux) keepalive_note_is "skipped unsupported-launcher" ;;
      failed) keepalive_note_is "skipped launch-failed" ;;
      nosession) keepalive_note_is "skipped no-session" ;;
      noworktree) keepalive_note_is "skipped no-worktree" ;;
      *) keepalive_note_is "skipped not-stopped" ;;
    esac
  done
  # stopped-seen のまま新しい作業待ちの組になった子は、wait の既存の再開の確かめが resumed にしてから判定する
  bgw_record parent 作業報告 false 3600 stop=stopped-seen; bgw_chat; bgw_run
  [ "$(rec_get 11 stop)" = resumed ]
  bgw_sends 1
  # 理由の語: 作業待ちでも条件外は not-stopped、Orca 以外は unsupported-launcher
  bgw_record parent 作業報告 false 3600 launcher=tmux; bgw_run; keepalive_note_is "skipped unsupported-launcher"
  bgw_record owner; bgw_run; keepalive_note_is "skipped not-stopped"
}

@test "background keepalive: one-shot, no watch-stopped and watch-done only polls do not read or send" {
  bgw_setup
  local args
  for args in "--watch-stopped --interval 0 --timeout 0 11" "--interval 1 --timeout 100 11" "--watch-stopped --interval 1 --timeout 0 11" "--watch-done 11 --interval 1 --timeout 2" "--watch-stopped --watch-done 11 --interval 1 --timeout 2"; do
    reset_keepalive_poll; rm -f "$STUB_CFG/datecount"
    gh_seq 11 open closed
    # shellcheck disable=SC2086
    run dispatch wait $args
    case "$args" in
      *--timeout\ 0*|*--watch-done*) [ "$status" -eq 2 ] ;;
      *) [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ] ;;
    esac
    bgw_sends 0
    [ "$(cat "$STUB_CFG/readcount")" -eq 0 ]
    [ "$(rec_get 11 keepalive)" = null ]
  done
}

@test "background keepalive: a failed poll never reads or sends" {
  bgw_setup
  reset_keepalive_poll
  gh_seq 11 FAIL closed
  run dispatch wait --watch-stopped --interval 1 --timeout 100 11
  [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
  [ "$(cat "$STUB_CFG/ghcount_11")" -eq 2 ]
  bgw_sends 0
  [ "$(cat "$STUB_CFG/readcount")" -eq 0 ]
  [ "$(rec_get 11 keepalive)" = null ]
}

@test "background keepalive: request window 2999/3000/3599/3600, and future requests" {
  bgw_setup
  local age
  for age in 2999 3000 3599 3600 -5; do
    bgw_chat "$age"
    bgw_run
    if [ "$age" = 3000 ] || [ "$age" = 3599 ]; then bgw_sends 1; else bgw_sends 0; keepalive_note_is "skipped out-of-window"; fi
  done
}

@test "background keepalive: TTL comes from the current log only (5m, future, other log)" {
  bgw_setup
  bgw_chat 3000 5m; bgw_run; bgw_sends 0; keepalive_note_is "skipped cache-unknown"
  bgw_chat 3000 1h -100; bgw_run; bgw_sends 0; keepalive_note_is "skipped cache-future"
  # 別の CLI ログの 1h 書き込みは借りない
  keepalive_extra_log past cli 3000 dddddddd-1111-4111-8111-111111111111 1h 3500
  bgw_chat 3000 5m; bgw_run; bgw_sends 0; keepalive_note_is "skipped cache-unknown"
  # cache-read だけの最後のリクエストと 2 時間前の 1h 書き込みは送れる
  bgw_chat 3000 1h 7200; bgw_run; bgw_sends 1
}

@test "background keepalive: 12 hour base 43199/43200, owner-wait 0/3600/86400 and a future base" {
  bgw_setup
  local age
  for age in 43199 43200; do
    bgw_record parent 作業報告 false "$age"; bgw_chat
    bgw_run
    if [ "$age" = 43199 ]; then bgw_sends 1; else bgw_sends 0; keepalive_note_is "skipped expired"; fi
  done
  export EPIC_DISPATCH_OWNER_WAIT_SEC=86400
  bgw_record parent 作業報告 false 43200; bgw_chat; bgw_run; bgw_sends 0; keepalive_note_is "skipped expired"
  bgw_record parent 作業報告 false 43199; bgw_chat; bgw_run; bgw_sends 1
  export EPIC_DISPATCH_OWNER_WAIT_SEC=3600
  bgw_record parent 作業報告 false 3600; bgw_chat; bgw_run; bgw_sends 0; keepalive_note_is "skipped expired"
  bgw_record parent 作業報告 false 3599; bgw_chat; bgw_run; bgw_sends 1
  export EPIC_DISPATCH_OWNER_WAIT_SEC=0
  bgw_record parent 作業報告 false 0; bgw_chat; bgw_run; bgw_sends 0; keepalive_note_is "skipped expired"
  unset EPIC_DISPATCH_OWNER_WAIT_SEC
  # 未来の基点
  bgw_record parent 作業報告 false -60; bgw_chat; bgw_run; bgw_sends 0; keepalive_note_is "skipped expired"
}

@test "background keepalive: polls, resends and re-waits cannot extend the 12 hour base" {
  bgw_setup
  bgw_record parent 作業報告 false 43199; bgw_chat
  local started; started="$(bgw_started)"
  bgw_run; bgw_sends 1
  [ "$(bgw_started)" = "$started" ]
  # 返事後は同じ待ちに再送できる。記録はテスト側で作り直さない。
  bgw_append user "$(bgw_text)" 3100
  bgw_append assistant '[child-background-cache-keepalive] | 待ち: agent A | 次: 回収' 3000 \
    '{"message":{"content":"[child-background-cache-keepalive] | 待ち: agent A | 次: 回収","usage":{"cache_read_input_tokens":5}}}'
  bgw_run; bgw_sends 1
  [ "$(bgw_started)" = "$started" ]
  # 1 秒進めると初回開始から12時間。最後の成功リクエストは3001秒前で送信窓内。
  export KEEPALIVE_TEST_NOW=$((KEEPALIVE_TEST_NOW + 1))
  bgw_run; bgw_sends 0; keepalive_note_is "skipped expired"
  [ "$(bgw_started)" = "$started" ]
  # 親の新しい入力・同じ待ちへの再入でも開始時刻を上書きしない。
  bgw_append user '親エピック #1122 から: 状況は' 3010
  bgw_append assistant "続けて待ちます。
作業待ち: agent-A1 $started
状態: 作業報告 — agent A の結果待ち" 3000 \
    '{"message":{"content":"続けて待ちます。\n作業待ち: agent-A1 '"$started"'\n状態: 作業報告 — agent A の結果待ち","usage":{"cache_read_input_tokens":5}}}'
  local f; f="$(rec_of 1122 11)"
  jq -c '.turn_input.generation=3 | .turn_state.generation=3' "$f" > "$f.t" && mv "$f.t" "$f"
  bgw_run; bgw_sends 0; keepalive_note_is "skipped expired"
  [ "$(bgw_started)" = "$started" ]
}

@test "background keepalive: a pending previous keepalive is not repeated, a reply clears it" {
  bgw_setup
  bgw_append user "$(bgw_text)" 2500
  bgw_run; bgw_sends 0; keepalive_note_is "skipped pending"
  bgw_append assistant '[child-background-cache-keepalive] | 待ち: agent A | 次: 回収' 2490 '{"message":{"content":"[child-background-cache-keepalive] | 待ち: agent A | 次: 回収","usage":{"cache_read_input_tokens":5}}}'
  # 返事のリクエストが 2490 秒前なので窓の外
  bgw_run; bgw_sends 0; keepalive_note_is "skipped out-of-window"
}

@test "background keepalive: a later input, task notification, new utterance or tool use is answered" {
  bgw_setup
  local c
  for c in input input-no-session notice-no-session notice notice-origin utterance tool other-marker; do
    bgw_chat
    case "$c" in
      input) bgw_append user '主の直接の入力' 2900 ;;
      # 入力の側は sessionId・entrypoint が欠けても入力として数える（送らない側に倒す）
      input-no-session) bgw_append user '主の直接の入力' 2900
        jq -c 'if .type == "user" then del(.sessionId, .entrypoint) else . end' "$(bgw_log)" > "$BATS_TEST_TMPDIR/l" && mv "$BATS_TEST_TMPDIR/l" "$(bgw_log)" ;;
      notice-no-session) bgw_append user '<task-notification><task-id>agent-A1</task-id></task-notification>' 2900
        jq -c 'if .type == "user" then del(.sessionId, .entrypoint) else . end' "$(bgw_log)" > "$BATS_TEST_TMPDIR/l" && mv "$BATS_TEST_TMPDIR/l" "$(bgw_log)" ;;
      notice) bgw_append user '<task-notification><task-id>agent-A1</task-id></task-notification>' 2900 ;;
      notice-origin) bgw_append user 'agent done' 2900 '{"origin":{"kind":"task-notification"}}' ;;
      utterance) bgw_append assistant '別の話です' 2900 ;;
      tool) bgw_append assistant '' 2900 '{"message":{"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{}}]}}' ;;
      other-marker) bgw_append assistant "作業待ち: agent-B1 $(bgw_started)
状態: 作業報告 — agent A の結果待ち" 2900 ;;
    esac
    bgw_run
    echo "$c: $(rec_get 11 keepalive)" >&3
    bgw_sends 0; keepalive_note_is "skipped answered"
  done
}

@test "background keepalive: a marker and a tool use in the same assistant utterance is not a send candidate" {
  bgw_setup
  # 正常経路: 作業待ちの行と状態行だけの発言は送れる
  bgw_chat; bgw_run; bgw_sends 1
  # 同じ発言に tool_use も入っているときは、作業待ちの記録として数えない（親は送らない）
  bgw_chat
  jq -c 'if .type == "assistant" and (.message.usage.cache_read_input_tokens == 200000)
    then .message.content += [{type:"tool_use", id:"t9", name:"Bash", input:{}}] else . end' \
    "$(bgw_log)" > "$BATS_TEST_TMPDIR/l" && mv "$BATS_TEST_TMPDIR/l" "$(bgw_log)"
  grep -q '"t9"' "$(bgw_log)"
  bgw_run; bgw_sends 0
  local note; note="$(rec_get 11 keepalive)"
  case "$note" in *"skipped answered"*|*"skipped no-transcript"*) ;; *) echo "unexpected: $note" >&3; false ;; esac
}

@test "background keepalive: missing or other-session logs never borrow another log" {
  bgw_setup
  rm -f "$(bgw_log)"
  keepalive_extra_log past cli 3000 dddddddd-1111-4111-8111-111111111111 1h 3500
  bgw_run; bgw_sends 0; keepalive_note_is "skipped no-transcript"
  # 別セッションの行だけ・sidechain だけ・sdk だけ
  local c
  for c in session sidechain sdk; do
    bgw_chat
    case "$c" in
      session) sed -i.bak "s/$BGW_SID/cccccccc-0000-4000-8000-000000000000/" "$(bgw_log)" ;;
      sidechain) jq -c '.isSidechain=true' "$(bgw_log)" > "$BATS_TEST_TMPDIR/l" && mv "$BATS_TEST_TMPDIR/l" "$(bgw_log)" ;;
      sdk) jq -c '.entrypoint="sdk-py"' "$(bgw_log)" > "$BATS_TEST_TMPDIR/l" && mv "$BATS_TEST_TMPDIR/l" "$(bgw_log)" ;;
    esac
    bgw_run
    echo "$c: $(rec_get 11 keepalive)" >&3
    bgw_sends 0
  done
  # 会話の最後の発言の作業待ちの行が記録と違う
  bgw_chat
  jq -c '.turn_state.background_wait.id="agent-Z9"' "$(rec_of 1122 11)" > "$BATS_TEST_TMPDIR/r" && mv "$BATS_TEST_TMPDIR/r" "$(rec_of 1122 11)"
  bgw_run; bgw_sends 0
}

@test "background keepalive: a record or log change before the launcher call sends nothing in that poll" {
  bgw_setup
  local c f; f="$(rec_of 1122 11)"
  for c in input done owner ownerq sid started other-wait session parentwt childwt launcher notice utterance grow; do
    bgw_record; bgw_chat
    mkdir -p "$BATS_TEST_TMPDIR/work/other"
    case "$c" in
      input) echo "jq -c '.turn_input.generation=3 | .turn_state=null' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      done) echo "jq -c '.status=\"done\"' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      owner) echo "jq -c '.turn_input.sender=\"owner\"' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      other-wait) echo "jq -c '.turn_state.background_wait.id=\"agent-B2\"' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      session) echo "jq -c '.session=\"term-99\"' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      ownerq) echo "jq -c '.turn_state.value=\"主の返事待ち\"' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      sid) echo "jq -c '.turn_input.session_id=\"new-session\" | .turn_state.session_id=\"new-session\"' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      started) echo "jq -c --arg t '$(bgw_stamp $((KEEPALIVE_TEST_NOW-3500)))' '.turn_state.background_wait.started_at=\$t' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      childwt) echo "jq -c '.worktree=\"$BATS_TEST_TMPDIR/work/other\"' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      parentwt) echo "jq -c '.parent_worktree=\"/work/other\"' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      launcher) echo "jq -c '.launcher=\"tmux\"' '$f' > '$f.t' && mv '$f.t' '$f'" ;;
      notice) printf '%s\n' "printf '%s\n' '{\"type\":\"user\",\"sessionId\":\"$BGW_SID\",\"timestamp\":\"$(bgw_stamp $((KEEPALIVE_TEST_NOW-10)))\",\"message\":{\"content\":\"<task-notification>x</task-notification>\"}}' >> '$(bgw_log)'" ;;
      utterance) printf '%s\n' "printf '%s\n' '{\"type\":\"assistant\",\"sessionId\":\"$BGW_SID\",\"entrypoint\":\"cli\",\"timestamp\":\"$(bgw_stamp $((KEEPALIVE_TEST_NOW-10)))\",\"message\":{\"content\":\"新しい発言\"}}' >> '$(bgw_log)'" ;;
      grow) printf '%s\n' "printf '%s\n' '{\"type\":\"system\",\"subtype\":\"x\"}' >> '$(bgw_log)'" ;;
    esac > "$STUB_CFG/date_hook_3"
    bgw_run
    echo "$c: $(jq -r .keepalive "$f")" >&3
    bgw_sends 0
    [ "$(cat "$STUB_CFG/readcount")" -eq 0 ]
    # 判定前の記録は書かない（既存の理由と時刻を変えない）
    [ "$(jq -r .keepalive "$f")" = null ]
  done
  rm -f "$STUB_CFG/date_hook_3"
}

@test "background keepalive: the same skip reason keeps its time across polls" {
  bgw_setup
  bgw_chat 2999
  bgw_run; keepalive_note_is "skipped out-of-window"
  local first; first="$(rec_get 11 keepalive)"
  sleep 1
  bgw_run; [ "$(rec_get 11 keepalive)" = "$first" ]
}

@test "background keepalive: the stopped child path still ignores a work-wait record and keeps its own text" {
  keepalive_wait_setup
  local f; f="$(rec_of 1122 11)"
  jq -c '.turn_state.background_wait={id:"agent-A1",started_at:"2033-05-18T02:00:00Z"}' "$f" > "$f.t" && mv "$f.t" "$f"
  keepalive_wait_run
  bgw_sends 1
  [ "$(cat "$STUB_CFG/sent_term-11")" = "$(python3 "$PLUGIN_DIR/scripts/child-log-read.py" --keepalive-text)" ]
}

# Orca の画面: 検査済みの作業待ちの一呼び出しだけが背景待機行を許す
bgw_classify() {
  sed -n '/^keepalive_screen_reason() {$/,/^}$/p' "$PLUGIN_DIR/scripts/epic-launch-orca.sh" > "$BATS_TEST_TMPDIR/classifier.sh"
  run env EPIC_DISPATCH_KEEPALIVE_BACKGROUND_WAIT="${1-}" bash -c 'source "$1"; keepalive_screen_reason "$(cat "$2")" orca ${3-}' _ \
    "$BATS_TEST_TMPDIR/classifier.sh" "$STUB_CFG/screen" "${2-}"
}

@test "keepalive orca: the background wait permission releases only a known wait line right before the frame" {
  keepalive_orca_setup
  local c reason hist
  local cases=(
    "ready|conv|$W"
    "ready|conv|✻ Waiting for 2 background agents to finish||"
    "ready|$W|$R"
    "skipped busy|$W|conv"
    "skipped busy|$W|✻ Thinking about it"
    "skipped busy|conv|$W|✶ Thinking… (3s · esc to interrupt)"
    "skipped dialog|conv|$W|Do you want to proceed?"
  )
  for c in "${cases[@]}"; do
    reason="${c%%|*}"; hist="${c#*|}"
    orca_history_screen "$hist"
    bgw_classify 1
    echo "$hist: $output" >&3
    [ "$status" -eq 0 ]; [ "$output" = "$reason" ]
    # 許可なし（空・親の環境の 0）は従来どおり busy
    bgw_classify ""
    [ "$output" != ready ]
  done
  # 入力枠の中・後ろの待機行、入力済み・draft は許可があっても送らない
  orca_screen "conv
──────────────
❯
$W
──────────────
  ⏵⏵ bypass permissions on (shift+tab to cycle)"
  bgw_classify 1; [ "$output" = "skipped busy" ]
  orca_screen "conv
──────────────
❯
──────────────
$W
  ⏵⏵ bypass permissions on (shift+tab to cycle)"
  bgw_classify 1; [ "$output" != ready ]
  orca_history_screen "conv|$W"
  jq -c '.result.terminal.draft="human"' "$STUB_CFG/screen" > "$STUB_CFG/s" && mv "$STUB_CFG/s" "$STUB_CFG/screen"
  bgw_classify 1; [ "$output" = "skipped input-not-empty" ]
  orca_screen "conv
$W
──────────────
❯ human
──────────────
  ⏵⏵ bypass permissions on (shift+tab to cycle)"
  bgw_classify 1; [ "$output" = "skipped input-not-empty" ]
  # 送信後の観測では許可を使わない（背景待機行だけでは到達の証拠にならない）
  orca_history_screen "conv|$W"
  bgw_classify 1 after-send; [ "$output" != busy-empty ]
}

orca_keepalive_bg() { EPIC_DISPATCH_KEEPALIVE_BACKGROUND_WAIT=1 orca_keepalive "$@"; }

@test "keepalive orca: the permission is checked on both observations and a wait-only post-send screen is failed send" {
  keepalive_orca_setup
  orca_history_screen "conv|$W"
  # 許可ありで 2 回とも背景待機だけ → 送る（turn_started あり）
  : > "$STUB_LOG"; echo 0 > "$STUB_CFG/readcount"
  run orca_keepalive_bg keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = sent ]; bgw_sends 1
  # 許可なしは同じ画面で skipped busy
  : > "$STUB_LOG"; echo 0 > "$STUB_CFG/readcount"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$output" = "skipped busy" ]; bgw_sends 0
  # 2 回目の観測で前景スピナー・dialog・draft に変わる
  local second
  for second in spinner dialog draft; do
    orca_history_screen "conv|$W"
    case "$second" in
      spinner) orca_history_screen "conv|$W|✶ Thinking… (3s · esc to interrupt)" ;;
      dialog) orca_history_screen "conv|$W|Do you want to proceed?" ;;
      draft) jq -c '.result.terminal.draft="human"' "$STUB_CFG/screen" > "$STUB_CFG/s" && mv "$STUB_CFG/s" "$STUB_CFG/screen" ;;
    esac
    cp "$STUB_CFG/screen" "$STUB_CFG/screen_2"
    orca_history_screen "conv|$W"
    : > "$STUB_LOG"; echo 0 > "$STUB_CFG/readcount"
    run orca_keepalive_bg keepalive /work/issue-11 reserved
    echo "$second: $output" >&3
    [ "$status" -eq 0 ]; [[ "$output" == skipped\ * ]] || return 1; bgw_sends 0
    rm -f "$STUB_CFG/screen_2"
  done
  # turn_started が無く、送信後の画面が背景待機行だけ → failed send・再送なし
  orca_history_screen "conv|$W"
  echo '{"ok":true,"result":{"stages":["input_accepted"]}}' > "$STUB_CFG/send_json_term-11"
  : > "$STUB_LOG"; echo 0 > "$STUB_CFG/readcount"
  run orca_keepalive_bg keepalive /work/issue-11 reserved
  [ "$status" -eq 1 ]; [ "$output" = "failed send" ]; bgw_sends 1
  [ "$(calls '^orca terminal wait ')" -eq 0 ]
}

@test "background keepalive: dispatch passes the permission only on the work-wait call, never inherited" {
  bgw_setup
  # 背景待機行のある画面: 作業待ちは送る
  orca_history_screen "conv|$W"
  bgw_run; bgw_sends 1
  # 停止済み子は親の環境に 1 があっても許可を受け継がず skipped busy
  keepalive_wait_setup
  orca_history_screen "conv|$W"
  export EPIC_DISPATCH_KEEPALIVE_BACKGROUND_WAIT=1 KEEPALIVE_BG_ALLOW=1
  keepalive_wait_run
  bgw_sends 0; keepalive_note_is "skipped busy"
  unset EPIC_DISPATCH_KEEPALIVE_BACKGROUND_WAIT KEEPALIVE_BG_ALLOW
}

# 子 CLI の契約は dispatch と launcher の境界で検査する。端末側の入力確定は別の検査で扱う。
capture_child_cli() {
  local copy="$BATS_TEST_TMPDIR/dispatch 'candidate/plugins/dev-workflow"
  export CODEX_FIXTURE_PLUGIN="$copy"
  mkdir -p "$copy/scripts"
  ln -s "$PLUGIN_DIR/references" "$copy/references"
  cp "$SCRIPT" "$PLUGIN_DIR/scripts/epic-state.sh" "$copy/scripts/"
  cp "$PLUGIN_DIR/scripts/"{codex-hook-runtime.py,codex-guard-source.py,git-destructive-guard.sh,git-guard-scratchpad.py,unattended-ask-guard.sh} "$copy/scripts/"
  mkdir -p "$copy/hooks" "${copy%/*}/capability-registry/scripts"
  cp -R "$PLUGIN_DIR/hooks/codex" "$copy/hooks/"
  cp "$PLUGIN_DIR/../capability-registry/scripts/"secret-guard.{sh,py} "${copy%/*}/capability-registry/scripts/"

  for script in subscription-launch.py epic-child-state.sh child-log-read.py codex-session-read.py; do
    ln -s "$PLUGIN_DIR/scripts/$script" "$copy/scripts/$script"
  done
  cat >> "$copy/scripts/epic-state.sh" <<'SH'
if [ "${EPIC_TEST_STATE_SAVE_FAIL:-}" = 1 ]; then
  eval "$(declare -f es_modify | sed '1s/^es_modify /fixture_es_modify /')"
  es_modify() {
    case "$2" in *'. + $identity'*) return 3 ;; esac
    fixture_es_modify "$@"
  }
fi
SH
  mkdir -p "$copy/bin"
  ln -s "$PLUGIN_DIR/bin/cld" "$copy/bin/cld"
  cat > "$STUB_CFG/record-codex-guards" <<'SH'
while IFS= read -r name; do
  echo "${!name:-unset}"
done < <(compgen -e DEV_WORKFLOW_CODEX_ | LC_ALL=C sort) > "$1"
SH
  cat > "$copy/bin/cdx" <<'SH'
#!/bin/bash
if [ "${EPIC_CODEX_PREFLIGHT:-}" = 1 ] || [ "${EPIC_TEST_PINNED_RELAUNCH:-}" = 1 ]; then
  jq -e --arg home "$CODEX_FIXTURE_HOME" '
    .codex.accounts == [{id:"fixture",home:$home,enabled:true}]' "$CLAUDE_ACCOUNTS_FILE" >/dev/null || exit 1
fi
if [ "${EPIC_CODEX_PREFLIGHT:-}" = 1 ]; then
  echo "${CLAUDE_HARNESS_DEV_DIR:-unset}" > "$STUB_CFG/preflight-comparison"
  jq -r '.codex.accounts[0].home' "$CLAUDE_ACCOUNTS_FILE" > "$STUB_CFG/preflight-home"
  printf 'cdx preflight\n' >> "$STUB_LOG"
  exit "${EPIC_TEST_PREFLIGHT_EXIT:-0}"
fi
echo "${CLAUDE_HARNESS_DEV_DIR:-unset}" > "$STUB_CFG/cdx-comparison"
exec python3 -B - "$CODEX_FIXTURE_PLUGIN/scripts/subscription-launch.py" <<'PYCODE'
import os, runpy, subprocess, sys
from pathlib import Path
cfg = Path(os.environ['STUB_CFG'])
subprocess.run(['bash', cfg/'record-codex-guards', cfg/'cdx-guards'], check=True)
main = runpy.run_path(sys.argv[1])['main']
home = os.environ['CODEX_FIXTURE_HOME']
best = {'provider': 'codex', 'account': 'fixture'}
selection = dict(account='fixture', home=home, plugin_root=str(cfg/'candidate'),
                 fingerprint='sha256:'+'a'*64)
main.__globals__['collect'] = lambda *_: (
    dict(best=best, accounts=[]), [dict(id='fixture', home=home)], [], {'fixture': selection})
sys.exit(main(['cdx']))
PYCODE
SH
  chmod +x "$copy/bin/cdx"
  cp "$PLUGIN_DIR/scripts/"epic-launch-{tmux.sh,codex.sh,codex.py} "$copy/scripts/"
  cat > "$STUB_BIN/codex" <<'SH'
#!/bin/bash
printf '%s\n' "$@" > "$STUB_CFG/codex-args"
pwd -P > "$STUB_CFG/codex-cwd"
bash "$STUB_CFG/record-codex-guards" "$STUB_CFG/codex-guards"
SH
  chmod +x "$STUB_BIN/codex"
  export EPIC_TEST_LAUNCHER="$PLUGIN_DIR/scripts/epic-launch-orca.sh"
  cat > "$copy/scripts/epic-launch-orca.sh" <<'SH'
case "$1" in
  start|deliver)
    printf '%s\n' "${EPIC_DISPATCH_CHILD_CLI:-claude}" "$@" > "$STUB_CFG/child-cli-$1" ;;
esac
exec bash "$EPIC_TEST_LAUNCHER" "$@"
SH
  SCRIPT="$copy/scripts/epic-dispatch.sh"
}

@test "child CLI: launch defaults to Claude and records the selected CLI" {
  make_stub orca
  capture_child_cli
  run dispatch launch 1122 11
  [ "$status" -eq 0 ]
  [ "$output" = 'launched 11' ]
  jq -e '.child_cli == "claude" and .launcher == "orca"' "$(rec_of 1122 11)"
  grep -q '^/develop #11 ' "$STUB_CFG/child-cli-start"
}

codex_dispatch_launch_fixture() {
  make_stub orca
  capture_child_cli
  CODEX_TEST_WT="$BATS_TEST_TMPDIR/work/issue-11"
  mkdir -p "$CODEX_TEST_WT"
  CODEX_TEST_WT="$(cd "$CODEX_TEST_WT" && pwd -P)"
  jq -cn --arg wt "$CODEX_TEST_WT" '{ok:true,result:{worktree:{path:$wt}}}' > "$STUB_CFG/create_json_11"
  codex_orca_fixture "$CODEX_TEST_WT"
  touch "$STUB_CFG/run-codex-command"
}

@test "child CLI: explicit Codex uses cdx and its defaults independently of Claude settings" {
  codex_dispatch_launch_fixture
  orca_screen "$(codex_wrapped_screen)"
  export CODEX_PROCESS_CASE=coexist
  cd "$EPIC_TEST_COMPARISON/.."
  export CLAUDE_HARNESS_DEV_DIR="${EPIC_TEST_COMPARISON##*/}"
  EPIC_DISPATCH_MODEL='' EPIC_DISPATCH_CLAUDE_CMD='' CLD_DEFAULT_ARGS='--remote-control' \
    DEV_WORKFLOW_CODEX_GUARD_DIR=/wrong CDX_DEFAULT_ARGS='--model test-model --dangerously-bypass-hook-trust' run dispatch launch --cli codex 1122 11
  [ "$status" -eq 0 ]
  [ "$output" = 'launched 11' ]
  jq -e --arg home "$CODEX_FIXTURE_HOME" --arg wt "$CODEX_TEST_WT" '
    .child_cli == "codex" and .launcher == "orca" and .worktree == $wt and .session == "term-11"
    and .codex_account == "fixture" and .codex_home == $home and (.codex_plugin_root | endswith("/candidate"))
    and .codex_plugin_fingerprint == ("sha256:" + ("a" * 64))
    and .codex_thread_id == "12345678-1234-1234-1234-123456789abc"' "$(rec_of 1122 11)"
  [ "$(head -1 "$STUB_CFG/child-cli-start")" = codex ]
  assert_codex_child_guards
  assert_codex_comparison
  grep -q '^\$develop #11 ' "$STUB_CFG/child-cli-start"
  ! grep -Eq -- 'CLD_DEFAULT_ARGS|--settings|--prompt-suggestions' "$STUB_CFG/child-cli-start" || return 1
}

assert_invalid_codex_comparisons() {
  local launcher_calls="$1" invalid
  shift
  for invalid in unset "" "$EPIC_TEST_COMPARISON/missing" "$EPIC_TEST_NOT_CHECKOUT" "$EPIC_TEST_NO_ORIGIN"; do
    if [ "$invalid" = unset ]; then
      unset CLAUDE_HARNESS_DEV_DIR
    else
      export CLAUDE_HARNESS_DEV_DIR="$invalid"
    fi
    : > "$STUB_LOG"
    run dispatch "$@"
    [ "$status" -eq 1 ] || return 1
    grep -q 'CLAUDE_HARNESS_DEV_DIR' "$BATS_TEST_TMPDIR/stderr" || return 1
    [ "$(calls "$launcher_calls")" -eq 0 ] || return 1
    if [ "$1" = launch ]; then
      [ ! -e "$(rec_of 1122 11)" ] || return 1
    fi
  done
  export CLAUDE_HARNESS_DEV_DIR="$EPIC_TEST_COMPARISON"
}

@test "Codex comparison preflight: Orca rejects invalid checkouts before creating a worktree" {
  codex_dispatch_launch_fixture
  assert_invalid_codex_comparisons '^orca (worktree create|terminal (create|close|send))' \
    launch --cli codex 1122 11
}

@test "Codex hook preflight: missing dependency stops Orca before worktree or terminal creation" {
  codex_dispatch_launch_fixture
  mv "$CODEX_FIXTURE_PLUGIN/scripts/unattended-ask-guard.sh" "$STUB_CFG/missing"
  run dispatch launch --cli codex 1122 11
  [ "$status" -eq 1 ]
  grep -q 'hook_runtime_dependency_missing' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca (worktree create|terminal (create|close|send))')" -eq 0 ]
}

@test "Codex local cache: launch and reply use the parent registration before terminal operations" {
  codex_dispatch_launch_fixture
  orca_screen "$(codex_wrapped_screen)"
  local parent cache config saved old=12345678-1234-1234-1234-123456789abc
  parent="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/parent-home"
  export CODEX_TEST_MARKET_SOURCE="$parent/source"
  cache="$parent/plugins/cache/oratta-claude-harness/dev-workflow/local"
  mkdir -p "$CODEX_TEST_MARKET_SOURCE/plugins" "$CODEX_TEST_MARKET_SOURCE/.claude-plugin" "${cache%/*}"
  cp -R -L "$CODEX_FIXTURE_PLUGIN" "${CODEX_FIXTURE_PLUGIN%/*}/capability-registry" "$CODEX_TEST_MARKET_SOURCE/plugins/"
  cp "$PLUGIN_DIR/../../.claude-plugin/marketplace.json" "$CODEX_TEST_MARKET_SOURCE/.claude-plugin/"
  /usr/bin/git -C "$CODEX_TEST_MARKET_SOURCE" init -q
  /usr/bin/git -C "$CODEX_TEST_MARKET_SOURCE" add .
  /usr/bin/git -C "$CODEX_TEST_MARKET_SOURCE" -c user.name=Fixture -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm fixture
  cp -R "$CODEX_TEST_MARKET_SOURCE/plugins/dev-workflow" "$cache"
  SCRIPT="$cache/scripts/epic-dispatch.sh"
  config="$parent/config.toml"
  saved="$STUB_CFG/parent-config"
  cat > "$saved" <<TOML
[marketplaces.oratta-claude-harness]
source_type = "local"
source = "$CODEX_TEST_MARKET_SOURCE"
[plugins."dev-workflow@oratta-claude-harness"]
enabled = true
TOML
  export CODEX_HOME="$parent"
  ln -s "$(command -v python3)" "$STUB_BIN/python3"
  local phase invalid reason
  local -a command
  for phase in launch reply; do
    if [ "$phase" = launch ]; then
      command=(launch --cli codex 1122 11)
    else
      codex_fixture_stop "$old"
      gh_seq 11 open
      run dispatch wait --watch-stopped --timeout 0 11
      [ "$status" -eq 0 ]; [ "$output" = 'stopped 11' ]
      command=(reply --relaunch --as owner 1122 11 返信)
    fi
    for invalid in registration content path; do
      cp "$saved" "$config"
      reason=source_unverified
      case "$invalid" in
        registration) : > "$config" ;;
        content) touch "$cache/extra"; reason=content_mismatch ;;
        path) sed 's|source = .*|source = "relative"|' "$saved" > "$config" ;;
      esac
      : > "$STUB_LOG"
      run dispatch "${command[@]}"
      [ "$status" -eq 1 ]
      grep -q "hook_runtime_dependency_$reason" "$BATS_TEST_TMPDIR/stderr" || { cat "$BATS_TEST_TMPDIR/stderr"; return 1; }
      [ "$(calls '^orca (worktree create|terminal (create|close|send))')" -eq 0 ]
      if [ "$invalid" = content ]; then rm "$cache/extra"; fi
    done
    if [ "$phase" = launch ]; then
      cp "$saved" "$config"
      run dispatch "${command[@]}"
      [ "$status" -eq 0 ]; [ "$output" = 'launched 11' ]
      [ "$(rec_get 11 codex_home)" = "$CODEX_FIXTURE_HOME" ]
      grep -Fx "$CODEX_TEST_MARKET_SOURCE/plugins/capability-registry/scripts/secret-guard.sh" "$STUB_CFG/codex-guards"
    fi
  done
}

CODEX_TRIAL_ENV_LINE='環境変数は `printenv` / `env` で読まず、`echo "${名前:-unset}"` で 1 つずつ読む。'

codex_trial_proof() {
  export EPIC_DISPATCH_CODEX_VERIFIED_JSON="$BATS_TEST_TMPDIR/candidate proof/verified.json"
  mkdir -p "${EPIC_DISPATCH_CODEX_VERIFIED_JSON%/*}"
  jq -cn --arg cwd "$BATS_TEST_TMPDIR/candidate source" \
    '{cwd:$cwd,head:("a"*40),worker_run:($cwd+"/plugins/dev-workflow/scripts/codex-worker.py")}' \
    > "$EPIC_DISPATCH_CODEX_VERIFIED_JSON"
}

assert_codex_trial_prompt() {
  local input="$1" url="$2"
  grep -Fx "record_url=$url" "$input"
  grep -Fx "verified_json=$EPIC_DISPATCH_CODEX_VERIFIED_JSON" "$input"
  grep -Fx "preview_worktree=$BATS_TEST_TMPDIR/candidate source" "$input"
  grep -Fx "candidate_head=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$input"
  grep -Fx "worker_run=$BATS_TEST_TMPDIR/candidate source/plugins/dev-workflow/scripts/codex-worker.py" "$input"
  [ "$(grep -Fc 'references/codex-trial-start.md' "$input")" -eq 1 ]
  grep -F '実読込 dev-workflow' "$input"
  local env_line start_line
  env_line="$(grep -nFx "$CODEX_TRIAL_ENV_LINE" "$input" | cut -d: -f1)"
  start_line="$(grep -nF 'references/codex-trial-start.md' "$input" | cut -d: -f1)"
  [ "$(grep -cFx "$CODEX_TRIAL_ENV_LINE" "$input")" -eq 1 ]
  [ "$env_line" -lt "$start_line" ]
}

@test "Codex trial: explicit missing proof fails before Orca terminal changes" {
  codex_dispatch_launch_fixture
  EPIC_DISPATCH_CODEX_VERIFIED_JSON="$BATS_TEST_TMPDIR/missing.json" run dispatch launch --cli codex 1122 11
  [ "$status" -eq 1 ]
  grep -Fq 'verified.json' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca (worktree create|terminal (create|close|send))')" -eq 0 ]
}

@test "Codex trial: cross-repository Orca child receives its own issue URL" {
  codex_dispatch_launch_fixture
  codex_trial_proof
  local clone
  clone="$(xclone flat)"
  set_repos "repo-b=$clone"
  run dispatch launch --cli codex 1122 genetta-inc/flatmate#11
  [ "$status" -eq 0 ]; [ "$output" = 'launched genetta-inc/flatmate#11' ]
  assert_codex_trial_prompt "$STUB_CFG/sent_term-11" 'https://github.com/genetta-inc/flatmate/issues/11'
}

assert_tmux_codex_launch_and_relaunch() {
  tmux_env
  capture_child_cli
  touch "$STUB_CFG/codex-tmux"
  local top="$BATS_TEST_TMPDIR/tmux-repo" wt
  local old=12345678-1234-1234-1234-123456789abc new=12345678-1234-1234-1234-123456789def
  mkdir "$top"
  top="$(cd "$top" && pwd -P)"
  wt="$top/.claude/worktrees/issue-11"
  printf '%s\n' "$top/.git" > "$STUB_CFG/commondir_out"
  source "$PLUGIN_DIR/tests/fixtures/epic-codex-launch.bash"
  codex_launch_fixture "$wt"
  printf '%s\n' '›' '  GPT-6.2-Sol default · /work' '  ← for agents · ? for shortcuts' > "$STUB_CFG/screen"
  export CODEX_FIXTURE_HOME="$(cd "$CODEX_FIXTURE_HOME" && pwd -P)"
  export CLAUDE_ACCOUNTS_FILE="$BATS_TEST_TMPDIR/account candidates.json"
  jq -cn --arg home "$CODEX_FIXTURE_HOME" '
    {codex:{accounts:[{id:"fixture",home:$home}]}}' > "$CLAUDE_ACCOUNTS_FILE"
  export EPIC_DISPATCH_LAUNCHER=tmux
  assert_invalid_codex_comparisons '^tmux (kill-pane|new-window|send-keys)|^git -C .* worktree add' \
    launch --cli codex 1122 11
  [ ! -e "$wt" ]
  long_codex_args
  mv "$CODEX_FIXTURE_PLUGIN/scripts/unattended-ask-guard.sh" "$STUB_CFG/missing"
  run dispatch launch --cli codex 1122 11
  [ "$status" -eq 1 ]
  grep -q 'hook_runtime_dependency_missing' "$BATS_TEST_TMPDIR/stderr"
  [ ! -e "$wt" ]
  [ "$(calls '^tmux (kill-pane|new-window|send-keys)')" -eq 0 ]
  mv "$STUB_CFG/missing" "$CODEX_FIXTURE_PLUGIN/scripts/unattended-ask-guard.sh"
  if [ "${3-}" = recovery ]; then
    codex_trial_proof
    touch "$STUB_CFG/no-codex-ready"
    run dispatch launch --cli codex 1122 11
    [ "$status" -eq 1 ]; [ "$(rec_get 11 launch_failed)" = ready ]
    codex_ready_retry
    [ "$output" = 'launched 11' ]
    jq -r 'select(.payload.item.type == "UserMessage") | .payload.item.content[0].text' \
      "$CODEX_FIXTURE_HOME/sessions/rollout-fixture-$old.jsonl" > "$STUB_CFG/trial-input"
    assert_codex_trial_prompt "$STUB_CFG/trial-input" 'https://github.com/oratta/claude-harness/issues/11'
    [ "$(calls '^git -C .* worktree add')" -eq 1 ]
  else
    EPIC_TEST_CHILD_COMPARISON="$1" run dispatch launch --cli codex 1122 11
  fi
  [ "$status" -eq 0 ] || { cat "$BATS_TEST_TMPDIR/stderr"; return 1; }
  if [ "${3-}" != recovery ]; then
    jq -r 'select(.payload.item.type == "UserMessage") | .payload.item.content[0].text' \
      "$CODEX_FIXTURE_HOME/sessions/rollout-fixture-$old.jsonl" > "$STUB_CFG/trial-input"
    grep -F '$develop' "$STUB_CFG/trial-input"
    [ "$(grep -Fc 'references/codex-trial-start.md' "$STUB_CFG/trial-input")" -eq 0 ]
    [ "$(grep -Fc 'echo "${名前:-unset}"' "$STUB_CFG/trial-input")" -eq 0 ]
  fi
  assert_codex_child_guards
  assert_codex_comparison
  assert_short_codex_launch
  codex_fixture_stop "$old"
  gh_seq 11 open
  run dispatch wait --watch-stopped --timeout 0 11
  [ "$status" -eq 0 ]; [[ "$output" == stopped\ 11* ]]
  printf '%%5\t%s\tcodex\n' "$wt" > "$STUB_CFG/panes"
  assert_invalid_codex_comparisons '^tmux (kill-pane|new-window|send-keys)' \
    reply --relaunch --as owner 1122 11 返信
  : > "$STUB_LOG"
  mv "$CODEX_FIXTURE_PLUGIN/scripts/unattended-ask-guard.sh" "$STUB_CFG/missing"
  run dispatch reply --relaunch --as owner 1122 11 返信
  [ "$status" -eq 1 ]; [ "$output" = 'failed 11 launch-config' ]
  [ "$(calls '^tmux (kill-pane|new-window|send-keys)')" -eq 0 ]
  [ -s "$STUB_CFG/panes" ]
  mv "$STUB_CFG/missing" "$CODEX_FIXTURE_PLUGIN/scripts/unattended-ask-guard.sh"
  sed "s/$old/$new/" "$STUB_CFG/codex-input" > "$STUB_CFG/codex-new-input"
  mv "$STUB_CFG/codex-new-input" "$STUB_CFG/codex-input"
  : > "$STUB_CFG/codex-args"
  if [ "${3-}" = recovery ]; then
    local blocked='^tmux (new-window|kill-pane|send-keys)'
    (
      codex_tmpdir_for_line_bytes 1024
      assert_codex_launch_preflight_failure "$blocked" '1024 bytes' reply --relaunch --as owner 1122 11 返信
      codex_tmpdir_for_line_bytes 1023
      stub_codex_script_write_failure
      assert_codex_launch_preflight_failure "$blocked" 'write Codex launch script' reply --relaunch --as owner 1122 11 返信
    ) || return 1
    mv "$STUB_BIN/mktemp" "$STUB_CFG/mktemp"
    touch "$STUB_CFG/no-codex-ready"
    run dispatch reply --relaunch --as owner 1122 11 返信
    [ "$status" -eq 1 ]; [ "$output" = 'failed 11 ready %5' ]
    codex_ready_retry
  else
    EPIC_TEST_CHILD_COMPARISON="$2" run dispatch reply --relaunch --as owner 1122 11 返信
  fi
  [ "$status" -eq 0 ] || { cat "$BATS_TEST_TMPDIR/stderr"; return 1; }
  [ "$output" = 'relaunched 11' ]
  jq -r 'select(.payload.item.type == "UserMessage") | .payload.item.content[0].text' \
    "$CODEX_FIXTURE_HOME/sessions/rollout-fixture-$new.jsonl" > "$STUB_CFG/trial-input"
  grep -F '$develop' "$STUB_CFG/trial-input"
  grep -Fq '返信' "$STUB_CFG/trial-input"
  if [ "${3-}" = recovery ]; then
    assert_codex_trial_prompt "$STUB_CFG/trial-input" 'https://github.com/oratta/claude-harness/issues/11'
  else
    [ "$(grep -Fc 'references/codex-trial-start.md' "$STUB_CFG/trial-input")" -eq 0 ]
    [ "$(grep -Fc 'echo "${名前:-unset}"' "$STUB_CFG/trial-input")" -eq 0 ]
  fi
  [ "$(rec_get 11 codex_account)" = fixture ]
  [ "$(rec_get 11 codex_home)" = "$CODEX_FIXTURE_HOME" ]
  [ "$(rec_get 11 codex_thread_id)" = "$new" ]
  assert_codex_child_guards
  assert_codex_comparison relaunch
  assert_short_codex_launch
}

@test "Codex hook preflight: tmux starts and relaunches with the same explicit CLI arguments and verified guards" {
  assert_tmux_codex_launch_and_relaunch '' /wrong
}

@test "Codex comparison preflight: tmux overrides a different checkout on launch and supplies one on relaunch" {
  assert_tmux_codex_launch_and_relaunch /wrong ''
}

@test "child CLI: Codex state write failure leaves the observed handle and reports failure" {
  codex_dispatch_launch_fixture
  EPIC_TEST_STATE_SAVE_FAIL=1 run dispatch launch --cli codex 1122 11
  [ "$status" -eq 1 ]; [ "$output" = 'failed 11' ]
  jq -e '.session == "term-11" and .launch_failed == "state-save" and .codex_thread_id == null' \
    "$(rec_of 1122 11)"
  [ "$(calls '^orca terminal send ')" -eq 1 ]
}

@test "child CLI: Codex relaunch checks the pinned registry before closing and records the new thread" {
  codex_dispatch_launch_fixture
  export CODEX_FIXTURE_HOME="$(cd "$CODEX_FIXTURE_HOME" && pwd -P)"
  export CDX_DEFAULT_ARGS='--model test-model --dangerously-bypass-hook-trust'
  local registry="$BATS_TEST_TMPDIR/account candidates.json"
  local old=12345678-1234-1234-1234-123456789abc new=12345678-1234-1234-1234-123456789def
  jq -cn --arg home "$CODEX_FIXTURE_HOME" '
    {codex:{accounts:[{id:"fixture",home:$home},{id:"other",home:($home + "-other")}]}}' > "$registry"
  export CLAUDE_ACCOUNTS_FILE="$registry"
  run dispatch launch --cli codex 1122 11
  [ "$status" -eq 0 ]
  codex_fixture_stop "$old"
  gh_seq 11 open
  run dispatch wait --watch-stopped --timeout 0 11
  [ "$status" -eq 0 ]; [[ "$output" == stopped\ 11* ]]
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  assert_invalid_codex_comparisons '^orca terminal (create|close|send)' \
    reply --relaunch --as owner 1122 11 返信
  : > "$STUB_LOG"
  mv "$CODEX_FIXTURE_PLUGIN/scripts/unattended-ask-guard.sh" "$STUB_CFG/missing"
  run dispatch reply --relaunch --as owner 1122 11 返信
  [ "$status" -eq 1 ]
  [ "$output" = 'failed 11 launch-config' ]
  grep -q 'hook_runtime_dependency_missing' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca terminal (create|close|send)')" -eq 0 ]
  [ "$(rec_get 11 session)" = term-11 ]
  mv "$STUB_CFG/missing" "$CODEX_FIXTURE_PLUGIN/scripts/unattended-ask-guard.sh"
  EPIC_TEST_PREFLIGHT_EXIT=1 run dispatch reply --relaunch --as owner 1122 11 返信
  [ "$status" -eq 1 ]; [ "$output" = 'failed 11 saved-account' ]
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(rec_get 11 codex_thread_id)" = "$old" ]
  codex_fixture_relaunch "$old" "$new"
  : > "$STUB_LOG"
  EPIC_TEST_CHILD_COMPARISON=/wrong EPIC_TEST_PINNED_RELAUNCH=1 run dispatch reply --relaunch --as owner 1122 11 返信
  if [ "$status" -ne 0 ]; then printf '%s\n' "$output"; cat "$BATS_TEST_TMPDIR/stderr"; fi
  [ "$status" -eq 0 ]; [ "$output" = 'relaunched 11' ]
  [ "$(first_line '^cdx preflight')" -lt "$(first_line '^orca terminal close')" ]
  [ "$(rec_get 11 codex_thread_id)" = "$new" ]
  [ "$(rec_get 11 codex_home)" = "$CODEX_FIXTURE_HOME" ]
  assert_codex_child_guards
  assert_codex_comparison relaunch
  assert_short_codex_launch
}

codex_fixture_stop() {
  # Add a stopping final to the completed startup turn.
  local rollout="$CODEX_FIXTURE_HOME/sessions/rollout-fixture-$1.jsonl"
  jq -cs '.[-1] as $end | .[:-1][],
    ($end | .payload += {type:"item_completed",item:{type:"AgentMessage",id:"msg_stop",
      phase:"final_answer",content:[{type:"Text",text:"状態: 主の返事待ち — 確認"}]}}),
    $end' "$rollout" > "$rollout.tmp" && mv "$rollout.tmp" "$rollout"
}

codex_fixture_relaunch() {
  # Execute the terminal's start command during creation, before the new first input.
  sed "s/$1/$2/" "$STUB_CFG/codex-input" > "$STUB_CFG/codex-relaunch-input"
  cat > "$STUB_CFG/hook_send_term-11" <<'SH'
bash "$STUB_CFG/codex-relaunch-input" "$(cat "$STUB_CFG/sent_term-11")"
SH

}

codex_auto_relaunch_fixture() {
  codex_dispatch_launch_fixture
  export CODEX_FIXTURE_HOME="$(cd "$CODEX_FIXTURE_HOME" && pwd -P)"
  export CLAUDE_ACCOUNTS_FILE="$BATS_TEST_TMPDIR/codex-accounts.json"
  jq -cn --arg home "$CODEX_FIXTURE_HOME" '
    {codex:{accounts:[{id:"fixture",home:$home}]}}' > "$CLAUDE_ACCOUNTS_FILE"
  run dispatch launch --cli codex 1122 11
  [ "$status" -eq 0 ]
  codex_fixture_stop "$1"
  local rollout="$CODEX_FIXTURE_HOME/sessions/rollout-fixture-$1.jsonl"
  jq -cs --argjson tokens "$3" --arg request_at "$4" '.[-1] as $end | .[:-1][],
    ($end | .timestamp = $request_at | .payload += {type:"token_count",info:{
      total_token_usage:{total_tokens:$tokens}, last_token_usage:{input_tokens:$tokens}}}),
    $end' "$rollout" > "$rollout.tmp" && mv "$rollout.tmp" "$rollout"
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  codex_fixture_relaunch "$1" "$2"
}

@test "Codex automatic relaunch: direct reply uses saved rollout usage" {
  local old=12345678-1234-1234-1234-123456789abc new=12345678-1234-1234-1234-123456789def
  codex_auto_relaunch_fixture "$old" "$new" 150000 "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  gh_seq 11 open
  run dispatch wait --watch-stopped --timeout 0 11
  [ "$status" -eq 0 ]
  run dispatch reply --as owner 1122 11 再開
  [ "$status" -eq 0 ]; [ "$output" = 'relaunched 11' ]
  [ "$(rec_get 11 codex_thread_id)" = "$new" ]
}

@test "Codex automatic relaunch: wait resolve uses saved rollout request time" {
  local old=12345678-1234-1234-1234-123456789abc new=12345678-1234-1234-1234-123456789def
  codex_auto_relaunch_fixture "$old" "$new" 200 '2025-01-01T00:00:00Z'
  make_judge
  judge_says judge_out 通す 範囲の内側 推奨どおり進めてよい
  gh_seq 11 open closed
  run dispatch wait --interval 0 --timeout 60 --watch-stopped --resolve 1122 11
  [ "$status" -eq 0 ]; [ "$output" = 'closed 11' ]
  [ "$(rec_get 11 codex_thread_id)" = "$new" ]
}

@test "child CLI: invalid values are rejected before contacting the launcher" {
  make_stub orca
  run dispatch launch --cli other 1122 11
  [ "$status" -eq 1 ]
  grep -qF -- '--cli must be claude or codex' "$BATS_TEST_TMPDIR/stderr"
  [ ! -s "$STUB_LOG" ]
  [ ! -e "$(rec_of 1122 11)" ]
}

@test "Codex saved conversation: wait sends within the window in the saved thread only" {
  keepalive_wait_setup
  local wt="$BATS_TEST_TMPDIR/work/issue-11" thread=12345678-1234-1234-1234-123456789abc
  wt="$(cd "$wt" && pwd -P)"
  codex_orca_fixture "$wt"
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  local rollout="$CODEX_FIXTURE_HOME/sessions/rollout-fixture-$thread.jsonl"
  cat >> "$STUB_BIN/lsof" <<'SH'
if [ "$1" = -p ]; then
  printf 'n%s\n' "$CODEX_FIXTURE_HOME"/sessions/rollout-fixture-*.jsonl
fi
SH
  local mode age at final expected
  for mode in stopped background; do
    for age in 1499 1500 1799 1800; do
      at="$(bgw_stamp "$((KEEPALIVE_TEST_NOW - age))")"
      final='状態: 主の返事待ち — 確認'
      if [ "$mode" = background ]; then
        final="$(printf '作業待ち: agent-A1 %s\n状態: 作業報告 — 待機' "$at")"
      fi
      put_record 11 "worktree=$wt" child_cli=codex session=term-11 \
        "codex_home=$CODEX_FIXTURE_HOME" "codex_thread_id=$thread"
      jq -cn --arg a "$at" --arg w "$wt" --arg t "$thread" --arg final "$final" '
        def row($type; $payload): {type:$type,timestamp:$a,payload:$payload};
        def event($payload): row("event_msg"; $payload + {turn_id:"turn-original"});
        row("session_meta"; {id:$t,cwd:$w}),
        event({type:"task_started"}),
        event({type:"item_completed",item:{type:"UserMessage",id:"input_1",content:[{type:"text",text:"親エピック #1122の判断（主の承認ではない）: 確認"}]}}),
        event({type:"token_count",info:{total_token_usage:{total_tokens:100},last_token_usage:{input_tokens:80}}}),
        event({type:"item_completed",item:{type:"AgentMessage",id:"msg_stop",phase:"final_answer",content:[{type:"Text",text:$final}]}}),
        event({type:"task_complete"})' > "$rollout"
      if [ "$mode" = stopped ]; then
        gh_seq 11 open
        run dispatch wait --watch-stopped --timeout 0 11
        [ "$status" -eq 0 ]; [[ "$output" == stopped\ 11* ]]
        local record
        record="$(rec_of 1122 11)"
        jq --arg at "$at" '.stop_at = $at' "$record" > "$record.tmp" && mv "$record.tmp" "$record"
      fi
      if [ "$age" -eq 1500 ]; then
        jq '.result.terminal.draft = "主が入力中"' "$STUB_CFG/screen" > "$STUB_CFG/screen_3"
        keepalive_wait_run
        bgw_sends 0
        rm -f "$STUB_CFG/screen_3"
      fi
      keepalive_wait_run
      expected=0
      case "$age" in
        1500|1799)
          expected=1
          keepalive_note_is sent || {
            printf '%s at %ss: %s\n' "$mode" "$age" "$(rec_get 11 keepalive)"
            cat "$BATS_TEST_TMPDIR/stderr"
            return 1
          } ;;
      esac
      bgw_sends "$expected"
      keepalive_wait_run
      bgw_sends 0
    done
  done

  # The last fixture has a 1,800-second-old background request. Begin at 1,799
  # and advance the clock during either resync or terminal screen observation.
  export KEEPALIVE_TEST_NOW=$((KEEPALIVE_TEST_NOW - 1))
  export REAL_PYTHON_FOR_WINDOW="$(command -v python3)" KEEPALIVE_EXPIRE_AT
  cat > "$STUB_BIN/python3" <<'SH'
#!/usr/bin/env bash
if [[ "${2-}" == */codex-session-read.py && "${3-}" == --keepalive ]]; then
  touch "$STUB_CFG/read-$KEEPALIVE_EXPIRE_AT"
elif [[ "$KEEPALIVE_EXPIRE_AT" == sync && "${4-}" == sync-codex && -e "$STUB_CFG/read-sync" ]] \
  || [[ "$KEEPALIVE_EXPIRE_AT" == screen && "${2-}" == */epic-launch-codex.py && "${3-}" == orca ]]; then
  touch "$STUB_CFG/expired-$KEEPALIVE_EXPIRE_AT"
fi
exec "$REAL_PYTHON_FOR_WINDOW" "$@"
SH
  cat > "$STUB_BIN/date" <<'SH'
#!/usr/bin/env bash
if [ "$*" = '+%s' ]; then
  now="$KEEPALIVE_TEST_NOW"
  [ ! -e "$STUB_CFG/expired-$KEEPALIVE_EXPIRE_AT" ] || now=$((now + 1))
  echo "$now"
else
  /bin/date "$@"
fi
SH
  chmod +x "$STUB_BIN/python3" "$STUB_BIN/date"
  for KEEPALIVE_EXPIRE_AT in sync screen; do
    keepalive_wait_run
    [ -f "$STUB_CFG/expired-$KEEPALIVE_EXPIRE_AT" ]
    bgw_sends 0
  done
}

@test "child CLI: reply and relaunch use the saved Codex CLI" {
  codex_dispatch_launch_fixture
  codex_trial_proof
  export CODEX_FIXTURE_HOME="$(cd "$CODEX_FIXTURE_HOME" && pwd -P)"
  export CLAUDE_ACCOUNTS_FILE="$BATS_TEST_TMPDIR/account candidates.json"
  jq -cn --arg home "$CODEX_FIXTURE_HOME" '
    {codex:{accounts:[{id:"fixture",home:$home}]}}' > "$CLAUDE_ACCOUNTS_FILE"
  local old=12345678-1234-1234-1234-123456789abc new=12345678-1234-1234-1234-123456789def
  long_codex_args
  EPIC_TEST_CHILD_COMPARISON=/wrong run dispatch launch --cli codex 1122 11
  [ "$status" -eq 0 ]
  assert_codex_trial_prompt "$STUB_CFG/sent_term-11" "https://github.com/oratta/claude-harness/issues/11"
  assert_codex_comparison
  assert_short_codex_launch
  assert_codex_child_guards
  codex_fixture_stop "$old"
  gh_seq 11 open
  run dispatch wait --watch-stopped --timeout 0 11
  [ "$status" -eq 0 ]; [[ "$output" == stopped\ 11* ]]
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  codex_fixture_relaunch "$old" "$new"
  EPIC_DISPATCH_CHILD_CLI=claude run dispatch reply --relaunch --as parent 1122 11 再開
  if [ "$status" -ne 0 ]; then printf '%s\n' "$output"; cat "$BATS_TEST_TMPDIR/stderr"; fi
  [ "$status" -eq 0 ]
  [ "$output" = 'relaunched 11' ]
  assert_codex_trial_prompt "$STUB_CFG/sent_term-11" "https://github.com/oratta/claude-harness/issues/11"
  grep -Fq '再開' "$STUB_CFG/sent_term-11"
  [ "$(head -1 "$STUB_CFG/child-cli-deliver")" = codex ]
  grep -q '^\$develop #11 ' "$STUB_CFG/child-cli-deliver"
  ! grep -Fq -- '--settings' "$STUB_CFG/child-cli-deliver" || return 1
  jq -e --arg wt "$CODEX_TEST_WT" --arg home "$CODEX_FIXTURE_HOME" --arg thread "$new" '
    .child_cli == "codex" and .session == "term-11" and .worktree == $wt
    and .codex_home == $home and .codex_thread_id == $thread' "$(rec_of 1122 11)"
  assert_codex_comparison relaunch
  assert_short_codex_launch
  assert_codex_child_guards
  codex_fixture_stop "$new"
  run dispatch wait --watch-stopped --timeout 0 11
  [ "$status" -eq 0 ]; [[ "$output" == stopped\ 11* ]]
  export EPIC_TEST_ACTIVE_CODEX_THREAD="$new"
  cat >> "$STUB_BIN/lsof" <<'SH'
if [ "$1" = -p ]; then
  printf 'n%s/sessions/rollout-fixture-%s.jsonl\n' "$CODEX_FIXTURE_HOME" "$EPIC_TEST_ACTIVE_CODEX_THREAD"
fi
SH
  orca_screen "$(codex_wrapped_screen titled)"
  mv "$CODEX_FIXTURE_PLUGIN/scripts/unattended-ask-guard.sh" "$STUB_CFG/missing"
  unset CLAUDE_HARNESS_DEV_DIR
  EPIC_DISPATCH_CHILD_CLI=claude EPIC_DISPATCH_MODEL='' run dispatch reply --as owner 1122 11 回答
  if [ "$status" -ne 0 ]; then printf '%s\n' "$output"; cat "$BATS_TEST_TMPDIR/stderr"; fi
  [ "$status" -eq 0 ]
  [ "$output" = 'sent 11' ]
  [ "$(head -1 "$STUB_CFG/child-cli-deliver")" = codex ]
}

codex_orca_fixture() {
  source "$PLUGIN_DIR/tests/fixtures/epic-codex-launch.bash"
  codex_launch_fixture "${1:-/work/issue-11}"
  orca_screen '›
  GPT-6.2-Sol default · /work
  ← for agents · ? for shortcuts'
  cat > "$STUB_CFG/hook_send_term-11" <<'SH'
bash "$STUB_CFG/codex-input" "$(cat "$STUB_CFG/sent_term-11")"
SH
}

@test "Codex terminal: Orca unstyled placeholder permits initial delivery" {
  make_stub orca
  codex_orca_fixture
  export EPIC_DISPATCH_CHILD_CLI=codex
  orca_screen '› Ask Codex to do anything
  GPT-6.2-Sol default · /work/issue-11
  ← for agents · ? for shortcuts  ⚠ 2 warnings · f2 to view'
  jq 'del(.result.terminal.draft)' "$STUB_CFG/screen" > "$STUB_CFG/unstyled"
  mv "$STUB_CFG/unstyled" "$STUB_CFG/screen"
  run orca_keepalive start /work/issue-11 cdx 'fixture prompt' 11
  [ "$status" -eq 0 ]; [ "$output" = 'started term-11' ]
  [ "$(calls '^orca terminal send .*fixture.*prompt')" -eq 1 ]
}

@test "Codex terminal: Orca fallback requires an exact current unstyled placeholder" {
  make_stub orca
  codex_orca_fixture
  export EPIC_DISPATCH_CHILD_CLI=codex
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  local variant text footer draft reason
  for variant in warning draft similar trailing wrap dialog busy history; do
    text='› Ask Codex to do anything'
    footer='← for agents · ? for shortcuts  ⚠ 2 warnings · f2 to view'
    draft=''
    reason=unknown-state
    case "$variant" in
      warning) footer='⚠ 2 warnings · f2 to view' ;;
      draft) draft='unfinished reply'; reason=input-not-empty ;;
      similar) text+='!'; reason=input-not-empty ;;
      trailing) text+="   "; reason=input-not-empty ;;
      wrap) text+=$'\n  continued' ;;
      dialog) text=$'Trust this folder?\n'"$text"; reason=dialog ;;
      busy) text=$'Working (esc to interrupt)\n'"$text"; reason=busy ;;
      history) text+=$'\n\n  Earlier result' ;;
    esac
    jq -cn --arg text "$text" --arg footer "$footer" --arg draft "$draft" '
      {result:{terminal:{source:"screen",tail:(($text+"\n  GPT-6.2-Sol default · /work\n  "+$footer)|split("\n"))}}}
      | if $draft == "" then . else .result.terminal.draft = $draft end
    ' > "$STUB_CFG/screen"
    run orca_keepalive deliver /work/issue-11 0 reply cdx launch
    [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
    run python3 -B "$PLUGIN_DIR/scripts/epic-launch-codex.py" orca < "$STUB_CFG/screen"
    [ "$output" = "skipped $reason" ]
  done
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

@test "Codex terminal: Orca submits only CR when the warning-only screen retains the reply" {
  make_stub orca
  codex_orca_fixture
  export EPIC_DISPATCH_CHILD_CLI=codex EPIC_DISPATCH_SUBMIT_WAIT=2
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  echo '{"ok":true,"result":{"stages":["input_accepted"]}}' > "$STUB_CFG/send_json_term-11"
  orca_screen $'› reply\n\n  GPT-6.2-Sol default · /work · 実装 #11\n  ⚠ 2 warnings · f2 to view'
  mv "$STUB_CFG/screen" "$STUB_CFG/retained"
  orca_screen "$(codex_wrapped_screen titled)"
  cat > "$STUB_CFG/hook_send_term-11" <<'SH'
if cmp -s "$STUB_CFG/sent_term-11" <(printf '\r'); then
  bash "$STUB_CFG/codex-input" "$(cat "$STUB_CFG/pending")"
else
  cp "$STUB_CFG/sent_term-11" "$STUB_CFG/pending"
  cp "$STUB_CFG/retained" "$STUB_CFG/screen"
fi
SH
  run orca_keepalive deliver /work/issue-11 0 reply cdx launch
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  [ "$(calls '^orca terminal send .*--text reply --enter --json$')" -eq 1 ]
  [ "$(calls '^orca terminal send ')" -eq 2 ]
  cmp -s "$STUB_CFG/sent_term-11" <(printf '\r')
}

@test "Codex terminal: Orca submits only CR below an unindented wrapped title" {
  make_stub orca
  codex_orca_fixture
  export EPIC_DISPATCH_CHILD_CLI=codex EPIC_DISPATCH_SUBMIT_WAIT=2
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  echo '{"ok":true,"result":{"stages":["input_accepted"]}}' > "$STUB_CFG/send_json_term-11"
  orca_screen $'› reply\n\n  GPT-6.2-Sol default · /work · fix the\nesc to cancel\n  ⚠ 2 warnings · f2 to view'
  mv "$STUB_CFG/screen" "$STUB_CFG/retained"
  orca_screen "$(codex_wrapped_screen titled-unindented)"
  cat > "$STUB_CFG/hook_send_term-11" <<'SH'
if cmp -s "$STUB_CFG/sent_term-11" <(printf '\r'); then
  bash "$STUB_CFG/codex-input" "$(cat "$STUB_CFG/pending")"
else
  cp "$STUB_CFG/sent_term-11" "$STUB_CFG/pending"
  cp "$STUB_CFG/retained" "$STUB_CFG/screen"
fi
SH
  run orca_keepalive deliver /work/issue-11 0 reply cdx launch
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  [ "$(calls '^orca terminal send .*--text reply --enter --json$')" -eq 1 ]
  [ "$(calls '^orca terminal send ')" -eq 2 ]
  cmp -s "$STUB_CFG/sent_term-11" <(printf '\r')
}

@test "Codex terminal: Orca acceptance or turn_started alone cannot confirm reply or keepalive" {
  keepalive_orca_setup
  source "$PLUGIN_DIR/tests/fixtures/epic-codex-launch.bash"
  codex_launch_fixture /work/issue-11
  export EPIC_DISPATCH_CHILD_CLI=codex EPIC_DISPATCH_SUBMIT_WAIT=1
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  orca_screen '›
  GPT-6.2-Sol default · /work
  ← for agents · ? for shortcuts'
  echo '{"ok":true,"result":{"stages":["input_accepted"]}}' > "$STUB_CFG/send_json_term-11"
  run orca_keepalive deliver /work/issue-11 0 reply cdx launch
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send' ]
  echo '{"ok":true,"result":{"stages":["input_accepted","turn_started"]}}' > "$STUB_CFG/send_json_term-11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 1 ]
  [ "$output" = 'failed send' ]
  [ "$(calls '^orca terminal send ')" -eq 2 ]
  [ "$(calls '^orca terminal send .*--enter --json$')" -eq 1 ]
  [ "$(calls '^orca terminal send .*--enter --wait-submit 1 --json$')" -eq 1 ]
  orca_screen '›
  GPT-6.2-Sol default · /work
  ← for agents · ? for shortcuts' 'unfinished input'
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]
  [ "$output" = 'skipped input-not-empty' ]
  [ "$(calls '^orca terminal send ')" -eq 2 ]
}

@test "Codex terminal: Orca verifies keepalive in the rollout, refuses other screens, and closes" {
  make_stub orca
  codex_orca_fixture
  export EPIC_DISPATCH_CHILD_CLI=codex
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  orca_screen "$(codex_wrapped_screen titled)"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = sent ]
  for screen in 'shell $' 'unrecognized' 'Choose how you want to use Codex.'; do
    orca_screen "$screen"
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 0 ]
    [[ "$output" = skipped\ * ]] || return 1
  done
  [ "$(calls '^orca terminal send ')" -eq 2 ]
  run orca_keepalive close /work/issue-11 child
  [ "$status" -eq 0 ]
  [ "$(calls '^orca terminal close ')" -eq 1 ]
}

@test "Codex terminal: Orca wrapped status refuses non-ready screens and rechecks before send" {
  make_stub orca
  codex_orca_fixture
  export EPIC_DISPATCH_CHILD_CLI=codex
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  local entry screen reason
  for entry in 'typed input-not-empty' 'trust dialog' 'busy busy' 'history unknown-state' 'unknown unknown-state' 'missing-footer unknown-state'; do
    read -r screen reason <<< "$entry"
    orca_screen "$(codex_wrapped_screen "$screen")"
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 0 ]
    [ "$output" = "skipped $reason" ]
  done
  orca_screen "$(codex_wrapped_screen)" 'unfinished input'
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 0 ]; [ "$output" = 'skipped input-not-empty' ]
  [ "$(calls '^orca terminal send ')" -eq 0 ]
  : > "$STUB_LOG"
  echo 0 > "$STUB_CFG/readcount"
  cp "$STUB_CFG/screen" "$STUB_CFG/screen_3"
  orca_screen "$(codex_wrapped_screen)"
  run orca_keepalive keepalive /work/issue-11 reserved
  [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  [ "$(calls '^orca terminal read ')" -eq 3 ]
  [ "$(calls '^orca terminal send ')" -eq 0 ]
}

# Count the final command as Bash sees it, including the expansion of a single
# quote in the path and the one-byte Enter sent by the terminal.
codex_tmpdir_for_line_bytes() {
  local size="$1" component='xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'
  local path="$BATS_TEST_TMPDIR/launch é" quotes bytes
  # Leave room for selection.json and its atomic-write suffix on macOS.
  printf -v quotes '%90s' ''
  path="$path/${quotes// /\'}"
  while :; do
    quotes="$(printf '%s' "$path" | tr -cd "'")"
    bytes="$(printf '%s' "bash '$path/epic-codex.XXXXXXXX/launch.sh'" | wc -c)"
    bytes=$((bytes + 3 * ${#quotes} + 1))
    [ "$((size - bytes))" -gt 100 ] || break
    path="$path/$component"
  done
  printf -v component '%*s' "$((size - bytes - 1))" ''
  export TMPDIR="$path/${component// /x}"
  mkdir -p "$TMPDIR"
}

assert_codex_launch_preflight_failure() {
  local calls_pattern="$1" diagnostic="$2"
  shift 2
  : > "$STUB_LOG"
  run dispatch "$@"
  [ "$status" -eq 1 ] || return 1
  grep -Fq "$diagnostic" "$BATS_TEST_TMPDIR/stderr" || return 1
  [ "$(calls "$calls_pattern")" -eq 0 ] || return 1
  [ -z "$(find "$TMPDIR" -name 'epic-codex.*' -print)" ]
}

stub_codex_script_write_failure() {
  cat > "$STUB_BIN/mktemp" <<'SH'
#!/bin/bash
path="$(/usr/bin/mktemp "$@")" || exit 1
case "$path" in */epic-codex.*) ln -s "$path/missing/script" "$path/launch.sh" ;; esac
printf '%s\n' "$path"
SH
  chmod +x "$STUB_BIN/mktemp"
}

@test "Codex short launch rejects unwritable script and 1024 bytes before Orca create" {
  codex_dispatch_launch_fixture
  long_codex_args
  local blocked='^orca (worktree create|terminal (create|close|send))'
  codex_tmpdir_for_line_bytes 1024
  assert_codex_launch_preflight_failure "$blocked" '1024 bytes' launch --cli codex 1122 11
  [ ! -e "$(rec_of 1122 11)" ]
  codex_tmpdir_for_line_bytes 1023
  stub_codex_script_write_failure
  assert_codex_launch_preflight_failure "$blocked" 'write Codex launch script' launch --cli codex 1122 11
  mv "$STUB_BIN/mktemp" "$STUB_CFG/mktemp"
  run dispatch launch --cli codex 1122 11
  [ "$status" -eq 0 ]
  [ "$(( $(wc -c < "$STUB_CFG/launch-line") + 1 ))" -eq 1023 ]
  assert_short_codex_launch
}

codex_run_hint() {
  PATH="$STUB_BIN:/usr/bin:/bin" bash -c "$1" 2>"$BATS_TEST_TMPDIR/stderr"
}

codex_ready_retry() {
  local diagnostic="$BATS_TEST_TMPDIR/stderr" retry failed_path
  failed_path="$(cat "$STUB_CFG/launch-path")" || return 1
  [ ! -e "${failed_path%/*}" ] || return 1
  ! grep -Fq "$failed_path" "$diagnostic" || return 1
  retry="$(sed -n 's/^create: //p' "$diagnostic")"
  if [ -n "${EPIC_DISPATCH_CODEX_VERIFIED_JSON:-}" ]; then
    [[ "$retry" = EPIC_DISPATCH_CODEX_VERIFIED_JSON=* ]] || return 1
  fi
  awk '/tmux list-panes -a/ {check=NR} /^create: / {create=NR} END {exit !(check && check < create)}' "$diagnostic" || return 1
  # Simulate inspecting and closing the shell pane before following the hint.
  PATH="$STUB_BIN:$PATH" tmux kill-pane -t %5
  mv "$STUB_CFG/no-codex-ready" "$STUB_CFG/inspected"
  run codex_run_hint "$retry"
  [ "$status" -eq 0 ] || return 1
  [ "$(cat "$STUB_CFG/launch-path")" != "$failed_path" ] || return 1
  assert_short_codex_launch
}

@test "Codex short launch retries tmux failed ready on the same worktree" {
  assert_tmux_codex_launch_and_relaunch '' '' recovery
}

@test "Codex terminal: Orca scopes titled sends to one terminal-owned process" {
  make_stub orca
  codex_orca_fixture
  export EPIC_DISPATCH_CHILD_CLI=codex CODEX_PROCESS_CASE=coexist EPIC_DISPATCH_SUBMIT_WAIT=1
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  for screen in titled-single titled titled-long titled-unindented; do
    orca_screen "$(codex_wrapped_screen "$screen")"
    run orca_keepalive keepalive /work/issue-11 reserved
    [ "$status" -eq 0 ]; [ "$output" = sent ]
  done
  echo 'touch "$STUB_CFG/identity-changed"' >> "$STUB_CFG/hook_send_term-11"
  for CODEX_PROCESS_CASE in unknown multiple changed; do
    run orca_keepalive deliver /work/issue-11 0 reply cdx launch
    [ "$status" -eq 1 ]; [ "$output" = 'failed send' ]
  done
  [ "$(calls '^orca terminal send ')" -eq 5 ]
}

# #1953 / #1998: 親が送った入力（reply --as parent の本文、または reply を通さず端末へ直接送った同じ頭の本文）から
# 始まったターンが `状態: 主の返事待ち — …` で終わると、wait --watch-stopped は stopped を返し、そのあとの
# reply --as parent / --as owner は not-stopped にならない。主が子のタブに打ち込んだターンの止まりは stopped にしない
parent_turn_hook() {
  local wt="$1" log="$2" prompt="$3" text="$4" payload
  payload="$(jq -cn --arg w "$wt" --arg l "$log" --arg p "$prompt" '{hook_event_name:"UserPromptSubmit",cwd:$w,
    session_id:"s1",transcript_path:$l,prompt:$p}')"
  printf '%s' "$payload" | "$PLUGIN_DIR/scripts/epic-child-state.sh" || return 1
  jq -cn --arg text "$text" '{type:"assistant",sessionId:"s1",message:{role:"assistant",content:$text}}' >> "$log"
  payload="$(printf '%s' "$payload" | jq -c --arg text "$text" '.hook_event_name="Stop" | .last_assistant_message=$text | del(.prompt)')"
  printf '%s' "$payload" | "$PLUGIN_DIR/scripts/epic-child-state.sh"
}

parent_wait_ready() {
  make_stub orca
  set_current 400
  put_record 11
  set_terms 11 term-a-11
  WT="$BATS_TEST_TMPDIR/work/issue-11"; LOG="$BATS_TEST_TMPDIR/child.jsonl"
  git init -q "$WT"
  WT="$(cd "$WT" && pwd -P)"
  local f; f="$(rec_of 1122 11)"
  jq --arg w "$WT" '.worktree=$w' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  : > "$LOG"
  local payload
  payload="$(jq -cn --arg w "$WT" --arg l "$LOG" '{hook_event_name:"UserPromptSubmit",cwd:$w,
    session_id:"s1",transcript_path:$l,prompt:"/develop #11 （エピック #1122 の子。親ワークツリー /parent から Orca で起動）"}')"
  printf '%s' "$payload" | "$PLUGIN_DIR/scripts/epic-child-state.sh"
}

@test "parent-started waiting (#1953, #1998): a parent's reply or direct send ending in owner-wait is stopped and repliable" {
  local how as
  for how in reply direct; do
    for as in parent owner; do
      : > "$STUB_LOG"; rm -rf "$EPIC_STATE_ROOT"; rm -rf "$BATS_TEST_TMPDIR/work"
      parent_wait_ready
      [ "$(rec_get 11 turn_input.sender)" = startup ]
      # reply が送る本文と、直接送るときに epic-stop.md が求める本文は同じ頭で始まる
      case "$how" in
        reply) prompt='親エピック #400 の判断（主の承認ではない）: 通した。ゲートの取り直しは親の指示を待つ' ;;
        direct) prompt='親エピック #400 の判断（主の承認ではない）: 直接送った。次のゲートの取り直しは親の指示を待つ' ;;
      esac
      parent_turn_hook "$WT" "$LOG" "$prompt" "$(printf '受け取った。\n状態: 主の返事待ち — 次のゲートの取り直しの指示')"
      [ "$(rec_get 11 turn_input.sender)" = parent ] || { echo "how=$how sender=$(rec_get 11 turn_input.sender)"; false; }
      [ "$(rec_get 11 turn_state.value)" = 主の返事待ち ]
      gh_seq 11 open
      run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
      [ "$status" -eq 0 ] && [ "$output" = 'stopped 11' ] || { echo "how=$how as=$as status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
      run dispatch reply --as "$as" 400 11 'ゲートを取り直す'
      [ "$status" -eq 0 ] || { echo "how=$how as=$as status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
      case "$output" in "sent 11"|"relaunched 11") ;; *) echo "how=$how as=$as output=$output"; false ;; esac
    done
  done
}

@test "owner-started waiting (#1998): a turn the owner typed in the child tab is not stopped, and a reply goes to its running terminal" {
  parent_wait_ready
  parent_turn_hook "$WT" "$LOG" 'どうなってる？' "$(printf '説明した。\n状態: 主の返事待ち — どちらにするか')"
  [ "$(rec_get 11 turn_input.sender)" = owner ]
  gh_seq 11 open
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  run dispatch reply --as parent 400 11 '続ける'
  [ "$output" = 'sent 11' ] || { echo "output=$output"; false; }
  [ "$(calls '^orca terminal close')" -eq 0 ]
  [ "$(calls '^orca terminal create')" -eq 0 ]
}

# --- 区切りの PR のマージ待ち（#2011） ---

SPLIT_URL='https://github.com/oratta/claude-harness/pull/501'

# 区切りの PR 501 を置く（<merged true|false> [<head の branch>] [<base の repo>]）
put_pull() {
  jq -cn --argjson m "$1" --arg h "${2:-oratta/issue-11}" --arg r "${3:-oratta/claude-harness}" \
    '{merged:$m, state:(if $m then "closed" else "open" end), head:{ref:$h}, base:{repo:{full_name:$r}}}' > "$STUB_CFG/pull_501"
}

# 子 11 が今のターンで mark split-wait を呼んだ記録にする（<送り手> [<状態>]）
split_waiting() {
  make_stub orca
  set_current 400
  put_record 11
  set_terms 11 term-a-11
  put_turn 11 "$1" "${2:-主の返事待ち}"
  in_child 11
  run dispatch mark split-wait 11 "$SPLIT_URL"
  [ "$status" -eq 0 ]; [ "$output" = 'marked 11 split-wait' ]
  echo /work/parent > "$STUB_CFG/toplevel"
}

@test "mark split-wait: writes the PR URL and the current turn whoever sent the turn" {
  for sender in owner parent startup; do
    rm -rf "$EPIC_STATE_ROOT"
    split_waiting "$sender"
    [ "$(rec_get 11 split_wait.url)" = "$SPLIT_URL" ]
    [ "$(jq -c '.split_wait.turn' "$(rec_of 1122 11)")" = '{"generation":1,"session_id":"s1"}' ]
    # Orca の印には写さない
    [ "$(calls '^orca worktree set')" -eq 0 ]
  done
}

@test "mark split-wait: no turn yet is skipped, a URL that is not a PR is a usage error" {
  make_stub orca
  put_record 11; in_child 11
  run dispatch mark split-wait 11 "$SPLIT_URL"
  [ "$status" -eq 0 ]; [ "$output" = 'skipped 11 no-turn' ]
  [ "$(jq -c '.split_wait' "$(rec_of 1122 11)")" = null ]
  for bad in 'https://github.com/oratta/claude-harness/issues/501' 'not-a-url' ''; do
    run dispatch mark split-wait 11 "$bad"
    [ "$status" -eq 1 ] || { echo "bad=$bad status=$status"; false; }
  done
  run dispatch mark split-wait 11
  [ "$status" -eq 1 ]
}

@test "wait split-merged: a merged split PR of the current turn wakes the parent and reply --as parent is sent" {
  for sender in owner parent; do
    : > "$STUB_LOG"; rm -rf "$EPIC_STATE_ROOT"; rm -f "$STUB_CFG"/sent_* "$STUB_CFG"/ghcount_*
    split_waiting "$sender"
    put_pull true
    gh_seq 11 open
    run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
    [ "$status" -eq 0 ] || { echo "sender=$sender status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
    # 新しい止まりでもある（送り手 parent）ときも split-merged だけを出す
    [ "$output" = 'split-merged 11' ] || { echo "sender=$sender output=$output"; false; }
    # 親が続きの文に入れる PR の URL は stderr に出る
    grep -qxF "split-merged 11 $SPLIT_URL" "$BATS_TEST_TMPDIR/stderr"
    [ "$(rec_get 11 stop)" = stopped-seen ]
    [ "$(jq -c '.stop_turn' "$(rec_of 1122 11)")" = '{"generation":1,"session_id":"s1"}' ]
    # 次のポーリングで stopped も split-merged も出し直さない
    run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
    [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
    run dispatch reply --as parent 400 11 "$SPLIT_URL がマージされた。handover.md の区切りの PR のマージの分岐から続ける"
    [ "$status" -eq 0 ] || { echo "sender=$sender output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
    case "$output" in "sent 11"|"relaunched 11") ;; *) echo "sender=$sender output=$output"; false ;; esac
  done
}

@test "wait split-merged: comes after done, stopped and owner-away, and a received stop is not repeated" {
  split_waiting parent
  put_pull true
  # 親が既に受けて主に伝えた止まり（stopped-seen、同じ組）でも、マージを見たら split-merged で起こす
  local f; f="$(rec_of 1122 11)"
  jq -c '.stop="stopped-seen" | .stop_turn={generation:1,session_id:"s1"} | .stop_uuid="u1"' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  put_record 12 status=done
  gh_seq 11 open
  gh_seq 12 open
  run dispatch wait --interval 0 --timeout 0 --watch-stopped --watch-done 12 11
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'done 12' ]
  [ "${lines[1]}" = 'split-merged 11' ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(rec_get 11 stop_uuid)" = u1 ]
}

@test "wait split-merged: an open or unmerged split PR sends nothing and leaves the record" {
  for pr in open closed-unmerged; do
    rm -rf "$EPIC_STATE_ROOT"
    split_waiting owner
    put_pull false
    if [ "$pr" != open ]; then
      jq -c '.state="closed"' "$STUB_CFG/pull_501" > "$STUB_CFG/p.tmp" && mv "$STUB_CFG/p.tmp" "$STUB_CFG/pull_501"
    fi
    gh_seq 11 open
    local before; before="$(jq -c '{stop,stop_turn,split_wait}' "$(rec_of 1122 11)")"
    run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
    [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
    [ "$(jq -c '{stop,stop_turn,split_wait}' "$(rec_of 1122 11)")" = "$before" ]
    [ "$(calls '^orca terminal send')" -eq 0 ]
  done
}

@test "wait split-merged: a split wait of an older turn does not read the PR" {
  split_waiting owner
  put_pull true
  # 主が子のタブに打ち込んで子が先へ進んだ（新しい組）
  put_turn 11 owner 作業報告 2
  gh_seq 11 open
  : > "$STUB_LOG"
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$status" -eq 2 ]; [ "$output" = 'timeout 11' ]
  [ "$(calls 'pulls/')" -eq 0 ]
}

@test "wait split-merged: a PR of another repository or another branch is not taken" {
  for kind in repo branch; do
    rm -rf "$EPIC_STATE_ROOT"
    split_waiting owner
    case "$kind" in
      repo) put_pull true oratta/issue-11 other/repo ;;
      branch) put_pull true oratta/issue-99 ;;
    esac
    gh_seq 11 open
    run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
    [ "$status" -eq 2 ] || { echo "kind=$kind output=$output"; false; }
    [ "$output" = 'timeout 11' ]
  done
  # 記録の repo と違うリポジトリの URL は PR を読まない
  rm -rf "$EPIC_STATE_ROOT"
  make_stub orca; put_record 11; put_turn 11 owner; in_child 11
  run dispatch mark split-wait 11 'https://github.com/other/repo/pull/501'
  [ "$status" -eq 0 ]
  echo /work/parent > "$STUB_CFG/toplevel"
  : > "$STUB_LOG"; gh_seq 11 open
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$output" = 'timeout 11' ]
  [ "$(calls 'pulls/')" -eq 0 ]
}

# spec: dev-workflow-epic-dispatch（#2118 で消した epic-token-raise-delegated.bats から移した。範囲外の指示は上限の決まりと別の決まりなので残す）
@test "epic-loop.md: the parent checks the scope and tells the child to split out" {
  f="${PLUGIN_DIR}/skills/develop/references/epic-loop.md"
  p="$(awk '/^\*\*範囲の広がり\*\*/{reading=1; print; next} reading && /^\*\*/{exit} reading' "$f")"
  [ -n "$p" ]
  grep -qF '差分は読まない' "$f"
  grep -qF '受け入れ条件に必要と読めるファイルなど、範囲外と判断できない件は指示せず' <<<"$(grep -F "**範囲外の判定の守備範囲**" "$f")"
  grep -F '手順 8 を読む（その前に下の **範囲の広がり** を見る）' "$f" | grep -qF '依存待ちは'
  grep -qF "範囲外: <何が>（<根拠の URL>）。別 issue に切り出し、この PR は受け入れ条件の範囲に戻す" <<<"$p"
  grep -qF '範囲外の指示: 子 #<N> <何が>' <<<"$p"
  grep -qF 'gh pr view' <<<"$p"
  grep -qF '`stopped` なら本文に `Closes`・`Fixes`・`Refs` の `#<子の番号>` がある開いた PR、`split-merged` なら stderr の `split-merged <N> <PR の URL>` の PR' <<<"$p"
  grep -qF '仕分け' <<<"$p"
  s="$(grep -F '**範囲外の判定の守備範囲**' "$f")"
  grep -F '範囲外のファイルや修正指摘を拾う' <<<"$s" | grep -F '純粋な timeout・closed' | grep -qF '穴の封鎖は完了条件にしない'
  grep -qF '書式の違う仕分けも対象外' <<<"$s"
}
# #2121: 親が返事を送ったあと、子が新しい組（世代）で止まったら、受領済みの stopped-seen のままでも wait が止まりとして拾う。
# 状態は直接書かず、子のセッション <sid> の入力フックに <prompt> を渡し、会話ログ <log> に uuid <uuid> の
# `状態: 主の返事待ち` の発言を足して Stop フックを通す（wt は解決済みの子のワークツリー）
child_wait_turn() {
  local wt="$1" log="$2" sid="$3" prompt="$4" uuid="$5" at="$6" text payload
  text="$(printf '確認したい。\n状態: 主の返事待ち — A と B のどちらにするか')"
  payload="$(jq -cn --arg w "$wt" --arg l "$log" --arg s "$sid" --arg p "$prompt" '{hook_event_name:"UserPromptSubmit",
    cwd:$w,session_id:$s,transcript_path:$l,prompt:$p}')"
  printf '%s' "$payload" | "$PLUGIN_DIR/scripts/epic-child-state.sh" || return 1
  chat_line assistant "$at" "$text" "{\"uuid\":\"$uuid\"}" >> "$log"
  payload="$(printf '%s' "$payload" | jq -c --arg text "$text" '.hook_event_name="Stop" | .last_assistant_message=$text | del(.prompt)')"
  printf '%s' "$payload" | "$PLUGIN_DIR/scripts/epic-child-state.sh"
}

# エピック #1122 の子 11 を起動の指示で s1 として始め、主の返事待ちで止まった止まり（uuid d1）を wait で受け取る
child_wait_ready() {
  make_stub orca
  set_current 1122
  put_record 11
  set_terms 11 term-a-11
  WT="$BATS_TEST_TMPDIR/work/issue-11"
  git init -q "$WT"
  WT="$(cd "$WT" && pwd -P)"
  local f; f="$(rec_of 1122 11)"
  jq --arg w "$WT" '.worktree=$w' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  LOGDIR="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$WT" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$LOGDIR"
  child_wait_turn "$WT" "$LOGDIR/s1.jsonl" s1 '/develop #11 （エピック #1122 の子。親ワークツリー /parent から Orca で起動）' d1 "$(ago 300)"
  [ "$(rec_get 11 turn_input.sender)" = startup ]; [ "$(rec_get 11 turn_state.value)" = 主の返事待ち ]
  gh_seq 11 open open
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$output" = 'stopped 11' ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(rec_get 11 stop)" = stopped-seen ]; [ "$(rec_get 11 stop_uuid)" = d1 ]
}

@test "wait state: a stopped-seen child answered by reply --as parent and stopped again under a new turn is received again (#2121)" {
  child_wait_ready
  run dispatch reply --as parent 1122 11 'A で通す'
  [ "$output" = "sent 11" ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(cat "$STUB_CFG/sent_term-a-11")" = '親エピック #1122 の判断（主の承認ではない）: A で通す' ]
  # 子は同じセッションで返事を受け、次のターンで別の uuid の発言で止まる。mark resumed は呼ばれない
  child_wait_turn "$WT" "$LOGDIR/s1.jsonl" s1 "$(cat "$STUB_CFG/sent_term-a-11")" d2 "$(ago 1)"
  [ "$(rec_get 11 turn_input.sender)" = parent ]; [ "$(rec_get 11 turn_input.generation)" = 2 ]
  [ "$(rec_get 11 turn_state.generation)" = 2 ]; [ "$(rec_get 11 turn_state.value)" = 主の返事待ち ]
  [ "$(rec_get 11 stop)" = stopped-seen ]
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$output" = 'stopped 11' ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(rec_get 11 stop)" = stopped-seen ]; [ "$(rec_get 11 stop_uuid)" = d2 ]
}

@test "wait state: a stopped-seen child relaunched by reply --relaunch --as parent and stopped again under a new turn is received again (#2121)" {
  child_wait_ready
  run dispatch reply --relaunch --as parent 1122 11 'A で通す'
  [ "$output" = "relaunched 11" ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(cat "$STUB_CFG/sent_term-11")" = '/develop #11 （エピック #1122 の子。返事を受けて起動し直し） 親エピック #1122 の判断（主の承認ではない）: A で通す' ]
  # 起動し直した子は新しいセッション s2 で端末が受け取った起動の指示を入力し、新しいログに別の uuid の発言を書いて止まる
  child_wait_turn "$WT" "$LOGDIR/s2.jsonl" s2 "$(cat "$STUB_CFG/sent_term-11")" d2 "$(ago 1)"
  [ "$(rec_get 11 turn_input.sender)" = startup ]; [ "$(rec_get 11 turn_input.session_id)" = s2 ]
  [ "$(rec_get 11 turn_input.generation)" = 2 ]
  [ "$(rec_get 11 turn_state.generation)" = 2 ]; [ "$(rec_get 11 turn_state.session_id)" = s2 ]
  [ "$(rec_get 11 turn_state.value)" = 主の返事待ち ]
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$output" = 'stopped 11' ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(rec_get 11 stop)" = stopped-seen ]; [ "$(rec_get 11 stop_uuid)" = d2 ]
}

# 子 11 を Codex で起動し、起動時のターンを止まりにして wait で受けた状態にする（#2117 の切り替えの前提）
codex_switch_ready() {
  codex_dispatch_launch_fixture
  export CODEX_FIXTURE_HOME="$(cd "$CODEX_FIXTURE_HOME" && pwd -P)"
  export CLAUDE_ACCOUNTS_FILE="$BATS_TEST_TMPDIR/codex-accounts.json"
  jq -cn --arg home "$CODEX_FIXTURE_HOME" '{codex:{accounts:[{id:"fixture",home:$home}]}}' > "$CLAUDE_ACCOUNTS_FILE"
  run dispatch launch --cli codex 1122 11
  [ "$status" -eq 0 ] || { echo "launch: $output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  codex_fixture_stop 12345678-1234-1234-1234-123456789abc
  gh_seq 11 open
  run dispatch wait --watch-stopped --timeout 0 11
  [ "$status" -eq 0 ]; [[ "$output" == stopped\ 11* ]]
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
}

@test "reply --cli (#2117): a stopped Codex child is relaunched on Claude, the codex fields are dropped and child-log, wait and pending-owner read the Claude log" {
  codex_switch_ready
  # Codex の起動の下準備は通らない（preflight が失敗する設定でも起動し直せる）
  rm -f "$STUB_CFG/hook_send_term-11" "$STUB_CFG/run-codex-command"
  : > "$STUB_LOG"
  EPIC_TEST_PREFLIGHT_EXIT=1 run dispatch reply --relaunch --cli claude --as parent 1122 11 'Claude で続けて'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = 'relaunched 11' ]
  [ "$(calls '^cdx preflight')" -eq 0 ]
  [ "$(head -1 "$STUB_CFG/child-cli-deliver")" = claude ]
  [ "$(cat "$STUB_CFG/sent_term-11")" = '/develop #11 （エピック #1122 の子。返事を受けて起動し直し） 親エピック #1122 の判断（主の承認ではない）: Claude で続けて' ]
  jq -e '.child_cli == "claude" and .session == "term-11" and .launch_failed == ""
    and ([keys[] | select(startswith("codex_"))] == [])' "$(rec_of 1122 11)"
  # 起動し直した Claude の子が新しいログで止まると、wait・child-log・pending-owner は Claude のログを読む
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  local logdir="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$CODEX_TEST_WT" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$logdir"
  git init -q "$CODEX_TEST_WT"
  child_wait_turn "$CODEX_TEST_WT" "$logdir/s2.jsonl" s2 "$(cat "$STUB_CFG/sent_term-11")" d2 "$(ago 1)"
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$output" = 'stopped 11' ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(rec_get 11 stop_uuid)" = d2 ]
  run dispatch child-log --last 11
  [ "$status" -eq 0 ]
  [ "$(jq -r .uuid <<< "$output")" = d2 ]
  [ "$(jq -r .text <<< "$output")" = "$(printf '確認したい。\n状態: 主の返事待ち — A と B のどちらにするか')" ]
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]; [ "$output" = 'pending 11 d2' ]
  chat_line assistant "$(ago 0)" '進めます' '{"uuid":"d3"}' >> "$logdir/s2.jsonl"
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

# 子 11 を Claude の子（child_cli の欄が無い旧記録）として Codex の準備のあるワークツリーに置き、主の返事待ちの止まりを wait で受けた状態にする（#2117）
claude_switch_ready() {
  codex_dispatch_launch_fixture
  export CODEX_FIXTURE_HOME="$(cd "$CODEX_FIXTURE_HOME" && pwd -P)"
  export CLAUDE_ACCOUNTS_FILE="$BATS_TEST_TMPDIR/codex-accounts.json"
  jq -cn --arg home "$CODEX_FIXTURE_HOME" '{codex:{accounts:[{id:"fixture",home:$home}]}}' > "$CLAUDE_ACCOUNTS_FILE"
  set_current 1122
  put_record 11 session=term-a-11
  set_terms 11 term-a-11
  git init -q "$CODEX_TEST_WT"
  local f; f="$(rec_of 1122 11)"
  jq --arg w "$CODEX_TEST_WT" '.worktree=$w | del(.child_cli)' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  LOGDIR="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$CODEX_TEST_WT" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$LOGDIR"
  child_wait_turn "$CODEX_TEST_WT" "$LOGDIR/s1.jsonl" s1 '/develop #11 （エピック #1122 の子。親ワークツリー /parent から Orca で起動）' d1 "$(ago 300)"
  gh_seq 11 open open
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$output" = 'stopped 11' ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
}

@test "reply --cli (#2117): a stopped Claude child is relaunched on Codex with a newly selected account and child-log, wait and pending-owner read the Codex log" {
  claude_switch_ready
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli codex --as parent 1122 11 'Codex で続けて'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = 'relaunched 11' ]
  # 保存したアカウントの確かめ（cdx preflight）は通らず、launch と同じく選び直す
  [ "$(calls '^cdx preflight')" -eq 0 ]
  [ "$(calls '^orca terminal close')" -eq 1 ]
  [ "$(head -1 "$STUB_CFG/child-cli-deliver")" = codex ]
  grep -Fq 'Codex で続けて' "$STUB_CFG/sent_term-11"
  jq -e --arg home "$CODEX_FIXTURE_HOME" '.child_cli == "codex" and .session == "term-11" and .launch_failed == ""
    and .codex_account == "fixture" and .codex_home == $home and (.codex_plugin_root | length > 0)
    and (.codex_plugin_fingerprint | length > 0) and (.codex_thread_id | length > 0)' "$(rec_of 1122 11)"
  # 起動し直した Codex の子が止まると、wait と child-log は Codex のログを読む
  codex_fixture_stop "$(rec_get 11 codex_thread_id)"
  echo '{"result":{"terminals":[{"handle":"term-11","agentIdentity":"codex"}]}}' > "$STUB_CFG/tlist_json_11"
  gh_seq 11 open open
  run dispatch wait --watch-stopped --interval 0 --timeout 0 11
  [ "$status" -eq 0 ]; [[ "$output" == stopped\ 11* ]] || { echo "output=$output"; false; }
  run dispatch child-log --last 11
  [ "$status" -eq 0 ]
  [ "$(jq -r .text <<< "$output")" = '状態: 主の返事待ち — 確認' ] || { echo "output=$output"; false; }
  run dispatch pending-owner 11
  [ "$status" -eq 0 ]; [ "$output" = "pending 11 $(rec_get 11 stop_uuid)" ] || { echo "output=$output"; false; }
}

@test "reply --cli (#2117): the same CLI as the record behaves as reply --relaunch and keeps the CLI fields" {
  child_wait_ready
  run dispatch reply --relaunch --cli claude --as parent 1122 11 'A で通す'
  [ "$output" = "relaunched 11" ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(cat "$STUB_CFG/sent_term-11")" = '/develop #11 （エピック #1122 の子。返事を受けて起動し直し） 親エピック #1122 の判断（主の承認ではない）: A で通す' ]
  jq -e '(has("child_cli") | not) and .session == "term-11"' "$(rec_of 1122 11)"
}

@test "reply --cli (#2117): --cli without --relaunch or with an unknown CLI is a usage error that sends nothing" {
  child_wait_ready
  local before; before="$(cat "$(rec_of 1122 11)")"
  : > "$STUB_LOG"
  run dispatch reply --cli codex --as parent 1122 11 'A で通す'
  [ "$status" -eq 1 ]; grep -qF -- '--cli needs --relaunch' "$BATS_TEST_TMPDIR/stderr"
  run dispatch reply --relaunch --cli gemini --as parent 1122 11 'A で通す'
  [ "$status" -eq 1 ]; grep -qF -- '--cli must be claude or codex' "$BATS_TEST_TMPDIR/stderr"
  run dispatch reply --relaunch --as parent --cli 1122 11 'A で通す'
  [ "$status" -eq 1 ]
  [ "$(calls '^orca ')" -eq 0 ]
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ]
}

@test "reply --cli (#2117): a child that is not stopped is not switched, not sent to and not closed" {
  make_stub orca
  set_current 1122
  put_record 11 stop=resumed session=term-a-11
  set_terms 11 term-a-11
  local before; before="$(cat "$(rec_of 1122 11)")"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli codex --as owner 1122 11 'Codex で続けて'
  [ "$status" -eq 0 ]; [ "$output" = 'skipped 11 not-stopped' ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls '^orca terminal (create|close|send)')" -eq 0 ]
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ]
}

@test "reply --cli (#2117): a failed relaunch to Claude keeps the Codex record so the same command can be retried" {
  codex_switch_ready
  rm -f "$STUB_CFG/hook_send_term-11" "$STUB_CFG/run-codex-command"
  local before; before="$(cat "$(rec_of 1122 11)")"
  touch "$STUB_CFG/tcreate_fail_11"
  run dispatch reply --relaunch --cli claude --as parent 1122 11 'Claude で続けて'
  [ "$status" -eq 1 ]; [[ "$output" == 'failed 11 '* ]] || { echo "output=$output"; false; }
  jq -e --argjson b "$before" '.child_cli == "codex" and .codex_thread_id == $b.codex_thread_id
    and .codex_account == $b.codex_account and .codex_home == $b.codex_home' "$(rec_of 1122 11)"
}

@test "reply --cli (#2117): a failed relaunch to Codex keeps the Claude record without codex fields" {
  claude_switch_ready
  touch "$STUB_CFG/tcreate_fail_11"
  run dispatch reply --relaunch --cli codex --as parent 1122 11 'Codex で続けて'
  [ "$status" -eq 1 ]; [[ "$output" == 'failed 11 '* ]] || { echo "output=$output"; false; }
  jq -e '(.child_cli // "claude") == "claude" and ([keys[] | select(startswith("codex_"))] == [])' "$(rec_of 1122 11)"
  # 打ち直しのコマンドは同じ切り替え（--cli codex）を持つ
  grep -qF -- "'reply' '--relaunch' '--cli' 'codex'" "$BATS_TEST_TMPDIR/stderr" || { cat "$BATS_TEST_TMPDIR/stderr"; false; }
}

@test "reply --cli (#2117): the first Claude input submitted while the terminal is sent is recorded, so wait reads the new Claude turn" {
  codex_switch_ready
  rm -f "$STUB_CFG/run-codex-command"
  export CLAUDE_PROJECTS_DIR="$BATS_TEST_TMPDIR/projects"
  export SWITCH_HOOK="$PLUGIN_DIR/scripts/epic-child-state.sh" SWITCH_WT="$CODEX_TEST_WT" SWITCH_PATH="$PATH"
  export SWITCH_LOG="$CLAUDE_PROJECTS_DIR/$(printf '%s' "$CODEX_TEST_WT" | sed 's/[^A-Za-z0-9]/-/g')/s2.jsonl"
  mkdir -p "$(dirname "$SWITCH_LOG")"
  git init -q "$CODEX_TEST_WT"
  # 端末への初回送信の最中に、起動した Claude の入力フックが走る
  cat > "$STUB_CFG/hook_send_term-11" <<'SH'
jq -cn --arg w "$SWITCH_WT" --arg l "$SWITCH_LOG" --arg p "$(cat "$STUB_CFG/sent_term-11")" \
  '{hook_event_name:"UserPromptSubmit",cwd:$w,session_id:"s2",transcript_path:$l,prompt:$p}' |
  PATH="$SWITCH_PATH" "$SWITCH_HOOK"
SH
  run dispatch reply --relaunch --cli claude --as parent 1122 11 'Claude で続けて'
  [ "$status" -eq 0 ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$output" = 'relaunched 11' ]
  jq -e '.child_cli == "claude" and .turn_input.session_id == "s2" and .turn_input.sender == "startup"
    and ([keys[] | select(startswith("codex_"))] == [])' "$(rec_of 1122 11)"
  local answer='状態: 主の返事待ち — 確認'
  chat_line assistant "$(ago 1)" "$answer" '{"uuid":"d2"}' >> "$SWITCH_LOG"
  jq -cn --arg w "$CODEX_TEST_WT" --arg l "$SWITCH_LOG" --arg t "$answer" \
    '{hook_event_name:"Stop",cwd:$w,session_id:"s2",transcript_path:$l,last_assistant_message:$t}' |
    "$SWITCH_HOOK"
  gh_seq 11 open
  run dispatch wait --interval 0 --timeout 0 --watch-stopped 11
  [ "$output" = 'stopped 11' ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; jq -c . "$(rec_of 1122 11)"; false; }
}

@test "reply --cli (#2117): an empty --cli is a usage error that sends nothing and keeps the record" {
  child_wait_ready
  local before; before="$(cat "$(rec_of 1122 11)")"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli '' --as parent 1122 11 'A で通す'
  [ "$status" -eq 1 ] || { echo "status=$status output=$output"; false; }
  grep -qF -- '--cli must be claude or codex' "$BATS_TEST_TMPDIR/stderr"
  [ "$(calls '^orca ')" -eq 0 ]
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ]
}

@test "reply --cli (#2117): a Codex child whose next turn is running is skipped without writing the record" {
  codex_switch_ready
  # 主の次の入力のターンが Codex のログで進行中（受領済みの止まりより新しい）
  local rollout="$CODEX_FIXTURE_HOME/sessions/rollout-fixture-12345678-1234-1234-1234-123456789abc.jsonl"
  jq -c 'select(.payload.type == "task_started") | .payload.turn_id = "owner-turn"' "$rollout" > "$rollout.new"
  [ -s "$rollout.new" ] || { cat "$rollout"; false; }
  cat "$rollout.new" >> "$rollout"
  jq -cn --arg a "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    {type:"event_msg",timestamp:$a,payload:{type:"item_completed",turn_id:"owner-turn",
    item:{type:"UserMessage",id:"owner-input",content:[{type:"text",text:"続けて"}]}}}' >> "$rollout"
  local before; before="$(cat "$(rec_of 1122 11)")"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli claude --as owner 1122 11 'Claude で続けて'
  [ "$status" -eq 0 ]; [ "$output" = 'skipped 11 not-stopped' ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls '^orca terminal (create|close|send)')" -eq 0 ]
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ] || { echo "before=$before"; cat "$(rec_of 1122 11)"; false; }
}

@test "reply --cli (#2117): --as owner does not switch a Claude child whose new input is recorded before its transcript advances" {
  claude_switch_ready
  # 主が子のタブで答え、入力フックが新しい入力を記録したが、会話ログの末尾はまだ前の止まりの発言
  jq -cn --arg w "$CODEX_TEST_WT" --arg l "$LOGDIR/s1.jsonl" \
    '{hook_event_name:"UserPromptSubmit",cwd:$w,session_id:"s1",transcript_path:$l,prompt:"続けて"}' |
    "$PLUGIN_DIR/scripts/epic-child-state.sh"
  jq -e '.turn_input.sender == "owner" and .turn_input.generation > .stop_turn.generation
    and .turn_state == null and .stop == "stopped-seen"' "$(rec_of 1122 11)"
  local before; before="$(cat "$(rec_of 1122 11)")"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli codex --as owner 1122 11 'Codex で続けて'
  [ "$status" -eq 0 ]; [ "$output" = 'skipped 11 not-stopped' ] || { echo "output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  [ "$(calls '^orca terminal (create|close|send)')" -eq 0 ]
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ]
}

# 切り替えの最中の競合を再現する（#2117）。python3 の <種類> の呼び出しの <K> 回目が返ったあとに、
# $STUB_CFG/race-action を 1 回だけ実行する。種類は read（child-log-read.py --codex。Codex のログの読み）・
# sync（epic-child-state.sh の --sync-codex）・preflight（codex-hook-runtime.py --preflight。Codex の起動の下準備）
switch_race() {
  export REAL_PYTHON_FOR_RACE="$(command -v python3)" SWITCH_RACE_KIND="$1" SWITCH_RACE_AT="$2"
  rm -f "$BATS_TEST_TMPDIR/race-read" "$BATS_TEST_TMPDIR/race-sync" "$BATS_TEST_TMPDIR/race-preflight" \
    "$BATS_TEST_TMPDIR/race-fired"
  cat > "$STUB_BIN/python3" <<'SH'
#!/usr/bin/env bash
kind=""
if [[ "${1-}" == */child-log-read.py && "${2-}" == --codex ]]; then kind=read
elif [[ "${1-}" == -I && "${2-}" == -c && "${4-}" == sync-codex ]]; then kind=sync
elif [[ "${2-}" == */codex-hook-runtime.py && "${3-}" == --preflight ]]; then kind=preflight
fi
[ -n "$kind" ] && [ "$kind" = "$SWITCH_RACE_KIND" ] || exec "$REAL_PYTHON_FOR_RACE" "$@"
count="$BATS_TEST_TMPDIR/race-$kind"
n=$(( $(cat "$count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$count"
"$REAL_PYTHON_FOR_RACE" "$@"
rc=$?
if [ "$n" -eq "$SWITCH_RACE_AT" ]; then
  bash "$STUB_CFG/race-action" >&2
  touch "$BATS_TEST_TMPDIR/race-fired"
fi
exit "$rc"
SH
  chmod +x "$STUB_BIN/python3"
}

# race-action を、Codex の子 11 のログに主の次の入力のターン（進行中）を足す操作にする
switch_codex_next_turn() {
  local rollout="$CODEX_FIXTURE_HOME/sessions/rollout-fixture-12345678-1234-1234-1234-123456789abc.jsonl"
  jq -c 'select(.payload.type == "task_started") | .payload.turn_id = "owner-turn"' "$rollout" > "$STUB_CFG/next-turn"
  [ -s "$STUB_CFG/next-turn" ] || { cat "$rollout"; return 1; }
  jq -cn --arg a "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    {type:"event_msg",timestamp:$a,payload:{type:"item_completed",turn_id:"owner-turn",
    item:{type:"UserMessage",id:"owner-input",content:[{type:"text",text:"続けて"}]}}}' >> "$STUB_CFG/next-turn"
  printf 'cat %q >> %q\n' "$STUB_CFG/next-turn" "$rollout" > "$STUB_CFG/race-action"
}

# race-action を、Claude の子 11 のタブで主が入力した操作（入力フックが新しい入力を記録し、会話ログは進めない）にする
switch_claude_owner_input() {
  local payload
  payload="$(jq -cn --arg w "$CODEX_TEST_WT" --arg l "$LOGDIR/s1.jsonl" \
    '{hook_event_name:"UserPromptSubmit",cwd:$w,session_id:"s1",transcript_path:$l,prompt:"続けて"}')"
  # 入力フックは jq を使うので、dispatch の狭い PATH ではなくテストの PATH で走らせる
  printf 'printf %%s %q | PATH=%q %q\n' "$payload" "$PATH" "$PLUGIN_DIR/scripts/epic-child-state.sh" > "$STUB_CFG/race-action"
}

# 競合した切り替えの共通の結果: exit 0 で skipped を 1 行だけ出し、端末を作らず閉じず送らない
assert_switch_skipped() {
  [ "$status" -eq 0 ] && [ "$output" = 'skipped 11 not-stopped' ] || {
    echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; return 1; }
  [ -f "$BATS_TEST_TMPDIR/race-fired" ] || { echo 'the race was not reproduced'; return 1; }
  [ "$(calls '^orca terminal (create|close|send)')" -eq 0 ] || { cat "$STUB_LOG"; return 1; }
}

@test "reply --cli (#2117): Codex input arriving after the first stop check leaves the live record unchanged" {
  codex_switch_ready
  rm -f "$STUB_CFG/hook_send_term-11" "$STUB_CFG/run-codex-command"
  switch_codex_next_turn
  # 最初の止まりの確かめは Codex のログを 2 回読む（会話ログの進みと turn_ended）。その直後、同期し直す前に次のターンが始まる
  switch_race read 2
  local before; before="$(cat "$(rec_of 1122 11)")"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli claude --as parent 1122 11 'Claude で続けて'
  assert_switch_skipped
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ] || { echo "before=$before"; cat "$(rec_of 1122 11)"; false; }
}

@test "reply --cli (#2117): Codex input during Claude launch preparation prevents the CLI switch" {
  codex_switch_ready
  rm -f "$STUB_CFG/hook_send_term-11" "$STUB_CFG/run-codex-command"
  switch_codex_next_turn
  # 最初の確かめの同期のあと、2 回目の同期（Claude への一時変更の前の同期）が返った直後に次のターンが始まる
  switch_race sync 2
  local before; before="$(cat "$(rec_of 1122 11)")"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli claude --as parent 1122 11 'Claude で続けて'
  assert_switch_skipped
  [ "$(cat "$(rec_of 1122 11)")" = "$before" ] || { echo "before=$before"; cat "$(rec_of 1122 11)"; false; }
}

@test "reply --cli (#2117): a concurrent record update prevents the provisional Claude switch" {
  codex_switch_ready
  rm -f "$STUB_CFG/hook_send_term-11" "$STUB_CFG/run-codex-command"
  local f; f="$(rec_of 1122 11)"
  # 最後の確かめ（3 回目の Codex のログの読み）が返ったあと、記録を書き換える前に、別の書き手が実記録の入力世代を進める
  printf 'jq %q %q > %q && mv %q %q\n' '.turn_input.generation += 1 | .turn_state = null' "$f" "$f.race" "$f.race" "$f" \
    > "$STUB_CFG/race-action"
  switch_race read 3
  local before; before="$(cat "$f")"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli claude --as parent 1122 11 'Claude で続けて'
  assert_switch_skipped
  jq -e --argjson b "$before" '.child_cli == "codex" and .turn_input.generation == $b.turn_input.generation + 1
    and .turn_state == null and .session == $b.session and .codex_thread_id == $b.codex_thread_id
    and .stop == $b.stop and .stop_turn == $b.stop_turn' "$f" || { cat "$f"; false; }
}

@test "reply --cli (#2117): Claude input during Codex preparation prevents terminal delivery" {
  claude_switch_ready
  local f as before; f="$(rec_of 1122 11)"
  before="$(cat "$f")"
  switch_claude_owner_input
  for as in owner parent; do
    printf '%s\n' "$before" > "$f"
    switch_race preflight 1
    : > "$STUB_LOG"
    run dispatch reply --relaunch --cli codex --as "$as" 1122 11 'Codex で続けて'
    assert_switch_skipped || { echo "as=$as"; false; }
    jq -e '(.child_cli // "claude") == "claude" and ([keys[] | select(startswith("codex_"))] == [])
      and .turn_input.sender == "owner" and .turn_input.generation > .stop_turn.generation
      and .session == "term-a-11" and .stop == "stopped-seen"' "$f" || { echo "as=$as"; cat "$f"; false; }
  done
}

@test "reply --cli (#2117): Claude transcript progress during Codex preparation prevents terminal delivery" {
  claude_switch_ready
  local f; f="$(rec_of 1122 11)"
  # 記録の世代はそのままで、子の会話ログだけが止まりの発言より先へ進む
  chat_line assistant "$(ago 0)" '進めます' '{"uuid":"d9"}' > "$STUB_CFG/progress-line"
  printf 'cat %q >> %q\n' "$STUB_CFG/progress-line" "$LOGDIR/s1.jsonl" > "$STUB_CFG/race-action"
  switch_race preflight 1
  local before; before="$(cat "$f")"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli codex --as parent 1122 11 'Codex で続けて'
  assert_switch_skipped
  [ "$(cat "$f")" = "$before" ] || { echo "before=$before"; cat "$f"; false; }
}

@test "reply --cli (#2117): a legacy stop without stop_turn is rechecked before switching" {
  claude_switch_ready
  local f legacy; f="$(rec_of 1122 11)"
  legacy="$(jq -c 'del(.stop_turn)' "$f")"
  printf '%s\n' "$legacy" > "$f"
  # 受領した組の無い旧記録の子が、Codex の起動の下準備の最中に主の入力で再開する
  switch_claude_owner_input
  switch_race preflight 1
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli codex --as parent 1122 11 'Codex で続けて'
  assert_switch_skipped
  jq -e '(.child_cli // "claude") == "claude" and (has("stop_turn") | not) and .turn_input.sender == "owner"
    and ([keys[] | select(startswith("codex_"))] == [])' "$f" || { cat "$f"; false; }
  # 変化の無い旧記録は今までどおり切り替わる
  printf '%s\n' "$legacy" > "$f"
  rm -f "$STUB_BIN/python3"
  : > "$STUB_LOG"
  run dispatch reply --relaunch --cli codex --as parent 1122 11 'Codex で続けて'
  [ "$status" -eq 0 ] && [ "$output" = 'relaunched 11' ] || { echo "status=$status output=$output"; cat "$BATS_TEST_TMPDIR/stderr"; false; }
  jq -e '.child_cli == "codex" and .session == "term-11" and (.codex_thread_id | length > 0)' "$f"
}

@test "reply --cli (#2117): --help and the usage line show --cli for reply" {
  "$SCRIPT" --help | grep -qF 'reply [--relaunch [--cli <claude|codex>]] --as <parent|owner> <epic> <child> <text>'
  run dispatch reply
  [ "$status" -eq 1 ]
  grep -qF 'reply [--relaunch [--cli <claude|codex>]]' "$BATS_TEST_TMPDIR/stderr"
}
