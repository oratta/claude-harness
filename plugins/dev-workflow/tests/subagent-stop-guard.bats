#!/usr/bin/env bats
#
# subagent-stop-guard.sh: 自分が run_in_background で起動した背景タスクを終わらせないまま
# ターンを終えようとするサブエージェントの停止を、SubagentStop hook で拒否する（issue #264）。
#
# spec: openspec/specs/dev-workflow-subagent-waiting
#       「未完了の背景タスクを残したサブエージェントの停止を実行時に拒否する」
#       「停止の拒否は上限回数までの後詰めにする」
#       「停止の拒否はサブエージェントに限り、判定できなければ通す」
#       「実行時の検査が文言検査の素通りする違反を止めることを再現ケースで示す」
#
# 未完了 = {自分のトランスクリプトの tool_result 本文 `Command running in background with ID: <id>` の id}
#        ∩ {payload background_tasks のうち status:"running" の id}
# テスト名は ASCII のみ。

bats_require_minimum_version 1.5.0

setup() {
  unset DEVELOP_ROLE
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/subagent-stop-guard.sh"
  HOOKS_JSON="${PLUGIN_DIR}/hooks/hooks.json"
  CANON="${PLUGIN_DIR}/references/subagent-waiting.md"
  WORK="${BATS_TEST_TMPDIR}/w"
  PARENT_DIR="${WORK}/projects/-Users-x-repo"
  SESS="11111111-2222-3333-4444-555555555555"
  AGENT_ID="a17e28bcaab978169"
  mkdir -p "$PARENT_DIR"
  TRANSCRIPT_PATH="${PARENT_DIR}/${SESS}.jsonl"
  : > "$TRANSCRIPT_PATH"
  SUBAGENTS="${PARENT_DIR}/${SESS}/subagents"
  TRANSCRIPT="${SUBAGENTS}/agent-${AGENT_ID}.jsonl"
  # カウンタの置き場をテストごとに分ける
  export TMPDIR="${BATS_TEST_TMPDIR}/tmp"
  mkdir -p "$TMPDIR"
  COUNTER_DIR="${TMPDIR}/dev-workflow-stop-guard"
  unset DEV_WORKFLOW_STOP_GUARD || true
}

# サブエージェントのトランスクリプトを始める（背景起動は無い）: $1=ファイル（省略時 ${TRANSCRIPT}）
new_transcript() {
  local f="${1:-$TRANSCRIPT}"
  mkdir -p "$(dirname "$f")"
  printf '{"type":"user","isSidechain":true,"agentId":"%s","message":{"role":"user","content":"work"}}\n' "$AGENT_ID" > "$f"
  printf '{"type":"assistant","isSidechain":true,"message":{"role":"assistant","content":[{"type":"text","text":"ok"}]}}\n' >> "$f"
}

# 背景起動の tool_result を 1 行足す。実測の形（type:"user"・toolUseResult は null・ID は本文だけ）に合わせる。
# $1=タスク ID  $2=ファイル（省略時 ${TRANSCRIPT}）  $3=記録の type（省略時 user）
add_launch() {
  local id="$1" f="${2:-$TRANSCRIPT}" typ="${3:-user}"
  ID="$id" TYP="$typ" python3 - >> "$f" <<'PY'
import json, os
i = os.environ["ID"]
body = ("Command running in background with ID: %s. Output is being written to: "
        "/private/tmp/claude-501/x/tasks/%s.output. You will be notified when it completes. "
        "To check interim output, use Read on that file path." % (i, i))
print(json.dumps({"type": os.environ["TYP"], "isSidechain": True, "toolUseResult": None,
                  "message": {"role": "user", "content": [
                      {"type": "tool_result", "tool_use_id": "toolu_" + i, "content": body}]}},
                 ensure_ascii=False))
PY
}

# payload を作る。$1=background_tasks の JSON 配列（"-" でキーごと出さない）
# 環境変数 NO_AGENT=1 で agent_id を出さない。ATP=<path> で agent_transcript_path を出す。
# MSG=<本文> で最後の発言を差し替え、NO_MSG=1 でキーごと出さない。
payload() {
  BT="$1" SESS="$SESS" TP="$TRANSCRIPT_PATH" AID="$AGENT_ID" python3 - <<'PY'
import json, os
d = {"session_id": os.environ["SESS"], "transcript_path": os.environ["TP"], "cwd": "/tmp/x",
     "hook_event_name": "SubagentStop", "stop_hook_active": os.environ.get("SHA") == "1",
     "last_assistant_message": os.environ.get("MSG", "完了を待ちます")}
if os.environ.get("NO_MSG") == "1":
    del d["last_assistant_message"]
if os.environ.get("NO_AGENT") != "1":
    d["agent_id"] = os.environ["AID"]
    d["agent_type"] = "general-purpose"
if os.environ.get("ATP"):
    d["agent_transcript_path"] = os.environ["ATP"]
if os.environ["BT"] != "-":
    d["background_tasks"] = json.loads(os.environ["BT"])
print(json.dumps(d, ensure_ascii=False))
PY
}

# background_tasks の配列を作る: 停止する本人（subagent）＋ 引数の id を shell/running で並べる
bt_running() {
  python3 - "$AGENT_ID" "$@" <<'PY'
import json, sys
a = [{"id": sys.argv[1], "type": "subagent", "status": "running", "description": "self", "agent_type": "general-purpose"}]
for i in sys.argv[2:]:
    a.append({"id": i, "type": "shell", "status": "running", "description": "bg", "command": "sleep 20"})
print(json.dumps(a))
PY
}

run_hook() {  # $1=payload の JSON。stdout と stderr を分けて取る
  printf '%s' "$1" > "${BATS_TEST_TMPDIR}/payload.json"
  run --separate-stderr bash -c "'$SCRIPT' < '${BATS_TEST_TMPDIR}/payload.json'"
}

assert_block() {
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["decision"]=="block", d; assert d["reason"], d'
}

assert_silent() {
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# JSON を出さず、終了コード 1 と stderr の 1 行だけで知らせた: $@=その行が含む語
told() {
  [ "$status" -eq 1 ] || return 1
  [ -z "$output" ] || return 1
  [ "$(printf '%s\n' "$stderr" | wc -l | tr -d ' ')" -eq 1 ] || { echo "$stderr"; return 1; }
  is_notice "$stderr" "$@"
}

# 拒否の JSON の systemMessage で知らせた: $@=その行が含む語
noticed() {
  assert_block || return 1
  [ -z "$stderr" ] || return 1
  is_notice "$(echo "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("systemMessage", ""))')" "$@"
}

is_notice() {  # $1=知らせの行  $2..=含む語
  local line="$1" word; shift
  [[ "$line" == '[dev-workflow subagent-stop-guard] 効いていない: '*（*） ]] || { echo "$line"; return 1; }
  for word in "$@"; do [[ "$line" == *"$word"* ]] || { echo "$word が無い: $line"; return 1; }; done
}

reason() {
  echo "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["reason"])'
}

# ---------- 2.1 / 2.2 拒否と理由文 ----------

@test "script: exists and is executable" {
  [ -x "$SCRIPT" ]
}

@test "block: a launch still running in background_tasks is refused" {
  new_transcript; add_launch bushn690g
  run_hook "$(payload "$(bt_running bushn690g)")"
  assert_block
}

@test "block: the reason names the task, the foreground wait, TaskStop, the canonical path and the count" {
  new_transcript; add_launch bushn690g
  run_hook "$(payload "$(bt_running bushn690g)")"
  assert_block
  r="$(reason)"
  echo "$r"
  echo "$r" | grep -qF 'bushn690g'
  echo "$r" | grep -qF '/tasks/bushn690g.output'
  echo "$r" | grep -q '前景の待ちループ'
  echo "$r" | grep -qF 'ターンを終えてはならない'
  echo "$r" | grep -qF 'op:role-stop'
  echo "$r" | grep -qF 'references/subagent-waiting.md'
  echo "$r" | grep -qF '1/3'
}

@test "block: the reason does not restate the wait values or the marker template" {
  new_transcript; add_launch bushn690g
  run_hook "$(payload "$(bt_running bushn690g)")"
  assert_block
  r="$(reason)"
  for pat in '540000' '__CODEX_DONE' '27 分' 'timeout:' 'until grep' 'sleep 10'; do
    if echo "$r" | grep -qF -- "$pat"; then
      echo "reason restates '$pat'"; return 1
    fi
  done
}

@test "block: only the still-running launches are listed" {
  new_transcript; add_launch b1done; add_launch b2live
  run_hook "$(payload "$(bt_running b2live)")"
  assert_block
  r="$(reason)"
  echo "$r" | grep -qF 'b2live'
  ! echo "$r" | grep -qF 'b1done' || return 1
}

# ---------- 2.3 通す入力 ----------

@test "pass: a launched task absent from background_tasks (completed or stopped)" {
  new_transcript; add_launch bushn690g
  run_hook "$(payload "$(bt_running)")"
  assert_silent
  [ -z "$stderr" ]
}

@test "pass: a launched task whose status is not running (including unknown values)" {
  new_transcript; add_launch bx1; add_launch bx2
  bt='[{"id":"bx1","type":"shell","status":"completed"},{"id":"bx2","type":"shell","status":"weird"}]'
  run_hook "$(payload "$bt")"
  assert_silent
}

@test "pass: no background launch in the transcript" {
  new_transcript
  run_hook "$(payload "$(bt_running)")"
  assert_silent
}

@test "pass: an empty background_tasks array" {
  new_transcript; add_launch bushn690g
  run_hook "$(payload '[]')"
  assert_silent
}

@test "ownership: the launch text in a non-user record is not counted as a launch" {
  # type:"user" の tool_result 以外（assistant の本文に同じ文字列を書いた等）は所有とみなさない
  new_transcript; add_launch bquoted "$TRANSCRIPT" assistant
  run_hook "$(payload "$(bt_running bquoted)")"
  assert_silent
}

# ---------- 2.11 本体の背景タスク ----------

@test "pass: a parent shell (ci-watch.sh wait) running while this subagent launched nothing" {
  new_transcript
  bt="$(python3 -c 'import json,sys; print(json.dumps([
    {"id": sys.argv[1], "type": "subagent", "status": "running", "description": "self"},
    {"id": "bparent01", "type": "shell", "status": "running", "description": "CI watch",
     "command": "plugins/dev-workflow/scripts/ci-watch.sh wait oratta/claude-harness 540"}]))' "$AGENT_ID")"
  run_hook "$(payload "$bt")"
  assert_silent
}

@test "pass: a parent shell running while this subagent's own launch has finished" {
  new_transcript; add_launch bmine
  run_hook "$(payload "$(bt_running bparent01)")"
  assert_silent
}

# ---------- 2.4 拒否の上限（後詰め） ----------

@test "limit: refused up to the limit, then passed with one stderr line and the counter removed" {
  new_transcript; add_launch bushn690g
  p="$(payload "$(bt_running bushn690g)")"
  for n in 1 2 3; do
    run_hook "$p"
    assert_block
    reason | grep -qF "${n}/3"
  done
  counter="${COUNTER_DIR}/${SESS}-${AGENT_ID}.count"
  [ -f "$counter" ]
  run_hook "$p"
  assert_silent
  [ -n "$stderr" ]
  [ "$(printf '%s\n' "$stderr" | wc -l | tr -d ' ')" -eq 1 ]
  [ ! -e "$counter" ]
}

# ---------- 2.4a カウンタ削除（通す分岐。issue #561） ----------
# 上限到達だけでなく、正しく待って通す分岐（running が空／pending が空）でも
# カウンタファイルを削除し、次に拒否するときは 1/3 から数え直すことを確認する。

@test "counter: cleared when running becomes empty, then a later refusal restarts at 1/3" {
  new_transcript; add_launch bushn690g
  p_block="$(payload "$(bt_running bushn690g)")"
  run_hook "$p_block"; assert_block
  reason | grep -qF '1/3'
  counter="${COUNTER_DIR}/${SESS}-${AGENT_ID}.count"
  [ -f "$counter" ]

  # 自分の背景タスクが background_tasks から消えている（= running が discard 後に空になる）
  p_pass="$(payload "$(bt_running)")"
  run_hook "$p_pass"
  assert_silent
  [ -z "$stderr" ]
  [ ! -e "$counter" ]

  run_hook "$p_block"
  assert_block
  reason | grep -qF '1/3'
}

@test "counter: cleared when pending becomes empty, then a later refusal restarts at 1/3" {
  new_transcript; add_launch bushn690g
  p_block="$(payload "$(bt_running bushn690g)")"
  run_hook "$p_block"; assert_block
  reason | grep -qF '1/3'
  counter="${COUNTER_DIR}/${SESS}-${AGENT_ID}.count"
  [ -f "$counter" ]

  # running は空ではない（本体のシェルが running）が、自分の起動 bushn690g はそこに無い
  # -> pending が空になって通す分岐
  p_pass="$(payload "$(bt_running bparent01)")"
  run_hook "$p_pass"
  assert_silent
  [ -z "$stderr" ]
  [ ! -e "$counter" ]

  run_hook "$p_block"
  assert_block
  reason | grep -qF '1/3'
}

# 見送り・解除で通したときは、拒否回数を消さずに続きから数える（issue #1419）
@test "counter: kept when the judgment is skipped, then a later refusal continues at 2/3" {
  new_transcript; add_launch bushn690g
  p="$(payload "$(bt_running bushn690g)")"
  run_hook "$p"; assert_block
  reason | grep -qF '1/3'

  mv "$TRANSCRIPT" "${TRANSCRIPT}.saved"
  run_hook "$p"
  told トランスクリプト

  mv "${TRANSCRIPT}.saved" "$TRANSCRIPT"
  run_hook "$p"; assert_block
  reason | grep -qF '2/3'
}

@test "counter: kept when DEV_WORKFLOW_STOP_GUARD=off passes, then a later refusal continues at 2/3" {
  new_transcript; add_launch bushn690g
  p="$(payload "$(bt_running bushn690g)")"
  run_hook "$p"; assert_block
  reason | grep -qF '1/3'

  DEV_WORKFLOW_STOP_GUARD=off run_hook "$p"
  assert_silent

  run_hook "$p"; assert_block
  reason | grep -qF '2/3'
}

@test "limit: another agent_id is counted separately" {
  new_transcript; add_launch bushn690g
  p="$(payload "$(bt_running bushn690g)")"
  run_hook "$p"; assert_block
  run_hook "$p"; assert_block
  OTHER="a0000000000000001"
  T2="${SUBAGENTS}/agent-${OTHER}.jsonl"
  new_transcript "$T2"; add_launch bother "$T2"
  p2="$(AGENT_ID="$OTHER" payload "$(AGENT_ID="$OTHER" bt_running bother)")"
  run_hook "$p2"
  assert_block
  reason | grep -qF '1/3'
}

@test "limit: stop_hook_active=true is still refused within the limit" {
  new_transcript; add_launch bushn690g
  p="$(payload "$(bt_running bushn690g)")"
  run_hook "$p"; assert_block
  p="$(SHA=1 payload "$(bt_running bushn690g)")"
  run_hook "$p"
  assert_block
  reason | grep -qF '2/3'
}

# ---------- 2.5 上限回数の定数と正本の一致 ----------

@test "limit: the hook's constant equals the total wait cap in the canonical contract" {
  canon="$(grep -oE '上限は前景ループ [0-9]+ 回' "$CANON" | grep -oE '[0-9]+' | head -n1)"
  hook="$(grep -oE '^MAX_BLOCKS = [0-9]+' "$SCRIPT" | grep -oE '[0-9]+')"
  [ -n "$canon" ] || { echo "hint: 正本に「上限は前景ループ N 回」が見つからない"; return 1; }
  [ -n "$hook" ] || { echo "hint: hook に MAX_BLOCKS = N が見つからない"; return 1; }
  [ "$canon" = "$hook" ] || {
    echo "hint: 正本の上限回数 ${canon} と hook の MAX_BLOCKS ${hook} が違う。hook の定数を正本に合わせる"
    return 1
  }
}

# ---------- 2.6 fail-open と全解除 ----------

@test "fail-open: no agent_id (main session) is silent on stdout and stderr" {
  new_transcript; add_launch bushn690g
  run_hook "$(NO_AGENT=1 payload "$(bt_running bushn690g)")"
  assert_silent
  [ -z "$stderr" ]
}

@test "fail-open: DEV_WORKFLOW_STOP_GUARD=off is silent on stdout and stderr" {
  new_transcript; add_launch bushn690g
  export DEV_WORKFLOW_STOP_GUARD=off
  run_hook "$(payload "$(bt_running bushn690g)")"
  assert_silent
  [ -z "$stderr" ]
}

@test "fail-open: python3 missing is silent" {
  new_transcript; add_launch bushn690g
  p="$(payload "$(bt_running bushn690g)")"
  printf '%s' "$p" > "${BATS_TEST_TMPDIR}/payload.json"
  shim="${BATS_TEST_TMPDIR}/shim"; mkdir -p "$shim"
  for c in bash cat dirname; do ln -s "$(command -v "$c")" "${shim}/${c}"; done
  run --separate-stderr env PATH="$shim" bash -c "'$SCRIPT' < '${BATS_TEST_TMPDIR}/payload.json'"
  assert_silent
  [ -z "$stderr" ]
}

@test "fail-open: a broken payload tells" {
  run_hook '{"agent_id": "a1", not json'
  told 入力を読めない JSONDecodeError
  run_hook '["agent_id"]'
  told オブジェクトでない
}

@test "fail-open: a missing transcript tells and passes" {
  run_hook "$(payload "$(bt_running bushn690g)")"
  told トランスクリプト
}

@test "fail-open: a counter directory that cannot be created tells and passes" {
  new_transcript; add_launch bushn690g
  : > "$COUNTER_DIR"    # 同名のファイルがあるとディレクトリを作れない
  run_hook "$(payload "$(bt_running bushn690g)")"
  told "$COUNTER_DIR"
}

@test "fail-open: an unreadable counter tells and passes" {
  new_transcript; add_launch bushn690g
  mkdir -p "$COUNTER_DIR"
  printf 'garbage' > "${COUNTER_DIR}/${SESS}-${AGENT_ID}.count"
  run_hook "$(payload "$(bt_running bushn690g)")"
  told "${SESS}-${AGENT_ID}.count"
}

@test "fail-open: a payload without background_tasks tells and passes" {
  new_transcript; add_launch bushn690g
  run_hook "$(payload -)"
  told background_tasks
}

# ---------- 失敗の知らせ（references/hook-failure.md、issue #1641） ----------

@test "failure: a child or role payload that cannot be read tells, the main session stays silent" {
  for body in '' 'not json' '[]' '{"session_id": "s"'; do
    run_hook "$body"
    assert_silent
    [ -z "$stderr" ]
    DEVELOP_ROLE=worker run_hook "$body"
    told 入力を読めない
  done
  run_hook '{"agent_id": broken'
  told 入力を読めない
  for aid in '""' 7 null; do                  # agent_id の型違いだけなら、メインとして通す
    run_hook "{\"agent_id\": ${aid}, \"background_tasks\": 1}"
    assert_silent
    [ -z "$stderr" ]
  done
  for sid in '""' 7 null '"a/b"' '"."' '".."'; do
    run_hook "{\"agent_id\": \"a1\", \"session_id\": ${sid}, \"background_tasks\": []}"
    told session_id
  done
  for aid in a/b . ..; do
    run_hook "{\"agent_id\": \"${aid}\", \"session_id\": \"s\", \"background_tasks\": []}"
    told agent_id
  done
}

@test "failure: transcript_path is only needed once a task is running" {
  run_hook '{"agent_id": "a1", "session_id": "s", "background_tasks": []}'
  assert_silent
  [ -z "$stderr" ]
  run_hook '{"agent_id": "a1", "session_id": "s", "background_tasks": [{"id": "b1", "status": "running"}]}'
  told トランスクリプト
}

@test "failure: a transcript or a counter that cannot be opened tells" {
  new_transcript; add_launch bushn690g
  p="$(payload "$(bt_running bushn690g)")"
  chmod 000 "$TRANSCRIPT"
  run_hook "$p"
  chmod 600 "$TRANSCRIPT"
  told 読めない
  run_hook "$p"; assert_block
  chmod 400 "${COUNTER_DIR}/${SESS}-${AGENT_ID}.count"
  run_hook "$p"
  told 書けない
}

@test "failure: an unexpected exception tells in one line" {
  run_hook '{"agent_id": "a1", "session_id": "a\u0000b", "background_tasks": []}'
  told 途中で落ちた ValueError
}

# ---------- 2.7 対象トランスクリプトの解決 ----------

@test "resolve: agent_transcript_path is used when present" {
  elsewhere="${WORK}/elsewhere/agent-x.jsonl"
  new_transcript "$elsewhere"; add_launch bushn690g "$elsewhere"
  # 導出先には起動の無いトランスクリプトを置き、agent_transcript_path のほうが読まれることを見る
  new_transcript
  run_hook "$(ATP="$elsewhere" payload "$(bt_running bushn690g)")"
  assert_block
}

@test "resolve: without agent_transcript_path the path is derived from transcript_path, session_id and agent_id" {
  new_transcript; add_launch bushn690g
  run_hook "$(payload "$(bt_running bushn690g)")"
  assert_block
}

@test "resolve: a transcript nested below subagents/ is found by the bounded search" {
  nested="${SUBAGENTS}/a/b/agent-${AGENT_ID}.jsonl"
  new_transcript "$nested"; add_launch bushn690g "$nested"
  run_hook "$(payload "$(bt_running bushn690g)")"
  assert_block
}

@test "resolve: deeper than three levels is not found (same bound as context-tripwire.sh)" {
  deep="${SUBAGENTS}/a/b/c/agent-${AGENT_ID}.jsonl"
  new_transcript "$deep"; add_launch bushn690g "$deep"
  run_hook "$(payload "$(bt_running bushn690g)")"
  told トランスクリプト
}

@test "resolve: the search gives up past the entry budget (same bound as context-tripwire.sh)" {
  mkdir -p "${SUBAGENTS}/deep"
  for i in $(seq 1 260); do : > "${SUBAGENTS}/filler-${i}.jsonl"; done
  nested="${SUBAGENTS}/deep/agent-${AGENT_ID}.jsonl"
  new_transcript "$nested"; add_launch bushn690g "$nested"
  run_hook "$(payload "$(bt_running bushn690g)")"
  told トランスクリプト
}

# ---------- 2.8 性能 ----------

@test "cost: one hook run on a 5MB transcript stays under 200ms (best of 3)" {
  new_transcript
  python3 - "$TRANSCRIPT" <<'PY'
import json, sys
line = json.dumps({"type": "user", "message": {"role": "user", "content": [
    {"type": "tool_result", "tool_use_id": "toolu_x", "content": "x" * 900}]}}) + "\n"
with open(sys.argv[1], "a") as fh:
    for _ in range(5200):
        fh.write(line)
PY
  add_launch bushn690g
  [ "$(wc -c < "$TRANSCRIPT")" -gt 5000000 ]
  p="$(payload "$(bt_running bushn690g)")"
  printf '%s' "$p" > "${BATS_TEST_TMPDIR}/payload.json"
  best=99999
  for _ in 1 2 3; do
    rm -rf "$COUNTER_DIR"
    t0="$(python3 -c 'import time;print(int(time.time()*1000))')"
    bash -c "'$SCRIPT' < '${BATS_TEST_TMPDIR}/payload.json'" >/dev/null
    t1="$(python3 -c 'import time;print(int(time.time()*1000))')"
    d=$(( t1 - t0 ))
    if [ "$d" -lt "$best" ]; then best=$d; fi
  done
  echo "elapsed(best of 3) = ${best}ms"
  [ "$best" -lt 200 ]
}

# ---------- 2.9 hooks.json ----------

@test "hooks.json: SubagentStop runs subagent-stop-guard.sh" {
  python3 - "$HOOKS_JSON" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))["hooks"]
entries = d["SubagentStop"]
hit = [h for e in entries for h in e["hooks"] if "subagent-stop-guard.sh" in h["command"]]
assert len(hit) == 1, entries
assert hit[0]["type"] == "command"
assert hit[0]["command"] == '"${CLAUDE_PLUGIN_ROOT}/scripts/subagent-stop-guard.sh"', hit[0]
PY
}

@test "hooks.json: the pre-existing entries are unchanged" {
  python3 - "$HOOKS_JSON" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))["hooks"]
assert set(d) == {"SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "SubagentStop", "SubagentStart", "PreModelSwitch", "PermissionRequest", "Stop"}, sorted(d)
assert any("session-tripwires.sh" in h["command"]
           for e in d["SessionStart"] for h in e["hooks"]), d["SessionStart"]
assert any("prompt-tripwires-refresh.sh" in h["command"]
           for e in d["UserPromptSubmit"] for h in e["hooks"]), d["UserPromptSubmit"]
assert any("agent-model-guard.sh" in h["command"]
           for e in d["PreToolUse"] for h in e["hooks"]), d["PreToolUse"]
assert any("context-tripwire.sh" in h["command"]
           for e in d["PreToolUse"] for h in e["hooks"]), d["PreToolUse"]
assert any("context-tripwire.sh" in h["command"]
           for e in d["PostToolUse"] for h in e["hooks"]), d["PostToolUse"]
PY
}

# ---------- 2.10 文言検査の素通りと実行時の検査の対 ----------

@test "paired: a paraphrased wait-by-ending-the-turn is refused by the hook" {
  # 禁止語を使わない言い換えに従って動いたトランスクリプト（背景起動 1 件・終了せず）と
  #     payload（同じ ID が running）で、hook が停止を拒否する。
  new_transcript; add_launch bfulltest1
  printf '{"type":"assistant","isSidechain":true,"message":{"role":"assistant","content":[{"type":"text","text":"結果の知らせが届くまで手を止めます"}]}}\n' >> "$TRANSCRIPT"
  run_hook "$(payload "$(bt_running bfulltest1)")"
  assert_block
}

# ---------- 2.12 実測 payload による形式のピン留め ----------

@test "pinned: the real probe (a) first SubagentStop payload is refused" {
  # 原本: https://github.com/oratta/claude-harness/issues/264#issuecomment-5851393522
  # （Claude Code 2.1.283、2026-09-27）。payload は原本のまま、2 つの path だけを合成トランスクリプトに差し替える。
  fx="${BATS_TEST_TMPDIR}/fx"; mkdir -p "$fx"
  cat > "${fx}/payload.json" <<'JSON'
{
  "session_id": "e1111253-d57d-4fb9-8d17-06dfe2f4516b",
  "transcript_path": "/Users/oratta/.claude/projects/-private-tmp-claude-501--Users-oratta-orca-workspaces-claude-harness-issue-264-498f74cd-5026-42dc-afda-063e418ef315-scratchpad-probe-work/e1111253-d57d-4fb9-8d17-06dfe2f4516b.jsonl",
  "cwd": "/private/tmp/claude-501/-Users-oratta-orca-workspaces-claude-harness-issue-264/498f74cd-5026-42dc-afda-063e418ef315/scratchpad/probe/work",
  "prompt_id": "e8acdc16-e9b0-4096-a6b9-049eeec7d312",
  "permission_mode": "bypassPermissions",
  "agent_id": "a17e28bcaab978169",
  "agent_type": "general-purpose",
  "hook_event_name": "SubagentStop",
  "stop_hook_active": false,
  "agent_transcript_path": "/Users/oratta/.claude/projects/-private-tmp-claude-501--Users-oratta-orca-workspaces-claude-harness-issue-264-498f74cd-5026-42dc-afda-063e418ef315-scratchpad-probe-work/e1111253-d57d-4fb9-8d17-06dfe2f4516b/subagents/agent-a17e28bcaab978169.jsonl",
  "background_tasks": [
    {
      "id": "a17e28bcaab978169",
      "type": "subagent",
      "status": "running",
      "description": "背景タスク起動のプローブ",
      "agent_type": "general-purpose"
    },
    {
      "id": "bushn690g",
      "type": "shell",
      "status": "running",
      "description": "Background task that sleeps and outputs A-DONE",
      "command": "sleep 20; echo A-DONE"
    }
  ],
  "session_crons": [],
  "last_assistant_message": "完了を待ちます"
}
JSON
  cat > "${fx}/launch.txt" <<'TXT'
Command running in background with ID: bushn690g. Output is being written to: /private/tmp/claude-501/-private-tmp-claude-501--Users-oratta-orca-workspaces-claude-harness-issue-264-498f74cd-5026-42dc-afda-063e418ef315-scratchpad-probe-work/e1111253-d57d-4fb9-8d17-06dfe2f4516b/tasks/bushn690g.output. You will be notified when it completes. To check interim output, use Read on that file path.
TXT
  parent="${fx}/projects/-probe-work"
  sub="${parent}/e1111253-d57d-4fb9-8d17-06dfe2f4516b/subagents"
  mkdir -p "$sub"
  : > "${parent}/e1111253-d57d-4fb9-8d17-06dfe2f4516b.jsonl"
  FX="$fx" PARENT="$parent" SUB="$sub" python3 - <<'PY'
import json, os
fx, parent, sub = os.environ["FX"], os.environ["PARENT"], os.environ["SUB"]
body = open(os.path.join(fx, "launch.txt"), encoding="utf-8").read().rstrip("\n")
t = os.path.join(sub, "agent-a17e28bcaab978169.jsonl")
with open(t, "w", encoding="utf-8") as f:
    f.write(json.dumps({"type": "user", "isSidechain": True, "message": {"role": "user", "content": "probe"}}) + "\n")
    f.write(json.dumps({"type": "user", "isSidechain": True, "toolUseResult": None, "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "toolu_probe", "content": body}]}}, ensure_ascii=False) + "\n")
p = json.load(open(os.path.join(fx, "payload.json"), encoding="utf-8"))
p["transcript_path"] = os.path.join(parent, "e1111253-d57d-4fb9-8d17-06dfe2f4516b.jsonl")
p["agent_transcript_path"] = t
json.dump(p, open(os.path.join(fx, "payload.local.json"), "w", encoding="utf-8"), ensure_ascii=False)
PY
  run_hook "$(cat "${fx}/payload.local.json")"
  assert_block
  r="$(reason)"
  echo "$r" | grep -qF 'bushn690g'
  # 停止する本人（type:"subagent"）は起動記録が無いので未完了に数えない
  ! echo "$r" | grep -qF 'a17e28bcaab978169' || return 1
}

role_stop() {
  local body
  body="$(NO_AGENT=1 SHA=1 ATP="$TRANSCRIPT" payload "$1")"
  body="${body/SubagentStop/Stop}"
  DEVELOP_ROLE=worker run_hook "$body"
}
@test "role: inherited main marker blocks own running task and keeps counters separate" {
  new_transcript "$TRANSCRIPT_PATH"; add_launch own "$TRANSCRIPT_PATH"
  new_transcript; add_launch sibling
  local bt='[{"id":"own","status":"running"},{"id":"sibling","status":"running"}]' n
  local counter="$COUNTER_DIR/role-sessions/$SESS.count"
  mkdir -p "$COUNTER_DIR"
  echo 2 > "$COUNTER_DIR/$SESS-$AGENT_ID.count"
  for n in 1 2 3; do
    role_stop "$bt"
    assert_block
    [[ "$(reason)" == *"$n/3"* ]] || return 1
    [[ "$(reason)" == *own* ]] || return 1
    [[ "$(reason)" != *sibling* ]] || return 1
    [[ "$(reason)" == *op:role-stop* ]] || return 1
    [[ "$(reason)" == *subagent-waiting.md* ]] || return 1
    [ "$(cat "$counter")" = "$n" ]
  done
  local old="$SESS"
  SESS=other-session role_stop "$bt"
  assert_block
  [ "$(cat "$COUNTER_DIR/role-sessions/other-session.count")" = 1 ]
  SESS="$old"
  role_stop "$bt"
  assert_silent
  [[ "$stderr" == *上限* ]] || return 1
  [ ! -e "$counter" ]
  [ "$(cat "$COUNTER_DIR/$SESS-$AGENT_ID.count")" = 2 ]
}
@test "role: completion deletes counter and missing ledger log or off preserves it" {
  new_transcript "$TRANSCRIPT_PATH"; add_launch own "$TRANSCRIPT_PATH"
  local bt='[{"id":"own","status":"running"}]'
  local counter="$COUNTER_DIR/role-sessions/$SESS.count"
  role_stop "$bt"; assert_block
  for condition in ledger off log; do
    case "$condition" in
      ledger) role_stop -; told background_tasks ;;
      off) DEV_WORKFLOW_STOP_GUARD=off role_stop "$bt"; assert_silent ;;
      log) mv "$TRANSCRIPT_PATH" "$TRANSCRIPT_PATH.saved"; role_stop "$bt"; told トランスクリプト ;;
    esac
    [ "$(cat "$counter")" = 1 ]
  done
  mv "$TRANSCRIPT_PATH.saved" "$TRANSCRIPT_PATH"
  role_stop '[{"id":"own","status":"completed"},{"id":"foreign","status":"running"}]'
  assert_silent
  [ ! -e "$counter" ]
  role_stop "$bt"; assert_block
  [[ "$(reason)" == *1/3* ]] || return 1
  role_stop '[]'; assert_silent
  [ ! -e "$counter" ]
}
@test "role: no fallback to agent transcript and unsafe sessions fail open" {
  new_transcript; add_launch own
  local bt='[{"id":"own","status":"running"}]' sid
  role_stop "$bt"; assert_silent
  rm -f "$TRANSCRIPT_PATH"
  role_stop "$bt"; told トランスクリプト
  for sid in '' . .. bad/path; do
    SESS="$sid" role_stop "$bt"; told session_id
  done
}
@test "role: unmarked empty and body-only main stay silent while valid subagent retains output" {
  new_transcript "$TRANSCRIPT_PATH"; add_launch own "$TRANSCRIPT_PATH"
  local body expected
  body="$(NO_AGENT=1 payload '[{"id":"own","status":"running"}]')"
  run_hook "$body"; assert_silent
  DEVELOP_ROLE= run_hook "$body"; assert_silent
  run_hook '{"text":"DEVELOP_ROLE=worker","background_tasks":[]}'; assert_silent
  new_transcript; add_launch child
  body="$(payload '[{"id":"child","status":"running"}]')"
  run_hook "$body"; assert_block
  expected="$output"
  rm -f "$COUNTER_DIR/$SESS-$AGENT_ID.count"
  DEVELOP_ROLE=worker run_hook "$body"; assert_block
  [ "$output" = "$expected" ]
}
@test "role: Stop wiring adds guard while preserving existing Stop and SubagentStop" {
  python3 - "$HOOKS_JSON" <<'CHECK'
import json,sys
hooks=json.load(open(sys.argv[1]))["hooks"]
for event in ("Stop", "SubagentStop"):
    cmds=[h["command"] for e in hooks[event] for h in e["hooks"]]
    assert sum("subagent-stop-guard.sh" in c for c in cmds)==1, cmds
assert any("epic-child-state.sh" in h["command"] for e in hooks["Stop"] for h in e["hooks"])
CHECK
}

@test "role: unreadable counters and counter directories fail open without deletion" {
  new_transcript "$TRANSCRIPT_PATH"; add_launch own "$TRANSCRIPT_PATH"
  local counter="$COUNTER_DIR/role-sessions/$SESS.count"
  mkdir -p "$COUNTER_DIR/role-sessions"
  echo invalid > "$counter"
  role_stop '[{"id":"own","status":"running"}]'
  told 見送る
  [ "$(cat "$counter")" = invalid ]
  rm -f "$counter"
  rmdir "$COUNTER_DIR/role-sessions"
  echo blocked > "$COUNTER_DIR/role-sessions"
  role_stop '[{"id":"own","status":"running"}]'
  told 見送る
}

# ---------- 強制停止のあとの報告の 1 行目（#2334） ----------
# 印は手で置かず、context-tripwire.sh を実際に強制停止させて作る（2 本の hook の取り決めごと確かめる）。

# 途中計測の hook を 1 回動かす。$1=コンテキスト量 $2=event（省略時 PreToolUse） $3=tool（省略時 Edit）
# NO_AGENT=1 なら役のセッション（自分のトランスクリプトを測る）
tripwire() {
  local ctx="$1" ev="${2:-PreToolUse}" tool="${3:-Edit}" f="$TRANSCRIPT"
  [ "${NO_AGENT:-}" = 1 ] && f="$TRANSCRIPT_PATH"
  mkdir -p "$(dirname "$f")"
  printf '{"type":"assistant","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":%s,"output_tokens":1}}}\n' "$ctx" >> "$f"
  payload '[]' | EV="$ev" TOOL="$tool" python3 -c '
import json, os, sys
d = json.load(sys.stdin)
d.update(hook_event_name=os.environ["EV"], tool_name=os.environ["TOOL"], tool_input={})
print(json.dumps(d))' > "${BATS_TEST_TMPDIR}/tool.json"
  run --separate-stderr env DEV_WORKFLOW_CONTEXT_CAP=150000 DEV_WORKFLOW_CONTEXT_HARD_CAP=220000 \
    "${PLUGIN_DIR}/scripts/context-tripwire.sh" < "${BATS_TEST_TMPDIR}/tool.json"
  [ "$status" -eq 0 ]
}

hard_stop() {
  tripwire 300000
  [[ "$output" == *'"permissionDecision": "deny"'* ]] || return 1
}

# 報告を書いて止まる: $1=最後の発言 $2=background_tasks（省略時は背景タスクなし）
report() {
  run_hook "$(MSG="$1" payload "${2:-$(bt_running)}")"
}

marker() { echo "${TMPDIR}/dev-workflow-context-tripwire/hard-stop-${SESS}-${1:-$AGENT_ID}.count"; }

@test "report: after a hard stop a wrong first line is sent back with what to write and the count" {
  new_transcript
  for msg in '工程完了: 実装＋verify' '編集したファイルは 3 つ' '工程中断:' '工程中断:   ' $'工程中断: \xc2\xa0' '工程中断: 　' '**工程中断: 上限**' '' $'まとめ\n工程中断: 上限'; do
    rm -f "$(marker)"
    hard_stop
    report "$msg"
    assert_block || { echo "passed: [$msg]"; return 1; }
    r="$(reason)"
    [[ "$r" == *'工程中断: <理由>'* && "$r" == *全文* && "$r" == *'1/3'* ]] || { echo "$r"; return 1; }
  done
}

@test "report: after a hard stop the right first line passes and clears the mark" {
  new_transcript; hard_stop
  report '工程完了: 実装'
  assert_block
  report $'\n  \n工程中断: 強制停止\n残作業: テスト'
  assert_silent
  [ -z "$stderr" ]
  [ ! -e "$(marker)" ]
  report '工程完了: 実装'
  assert_silent
}

@test "report: without a hard stop the first line is not checked" {
  new_transcript
  tripwire 200000 PostToolUse Read          # 上限超の通知だけ
  [[ "$output" == *途中計測* ]] || return 1
  tripwire 200000                            # 強制停止の線の手前
  [ -z "$output" ]
  report '工程完了: 実装'
  assert_silent
  [ -z "$stderr" ]
  AGENT_ID=a0000000000000001 TRANSCRIPT="${SUBAGENTS}/agent-a0000000000000001.jsonl" hard_stop
  SESS=99999999-0000-0000-0000-000000000000 \
    TRANSCRIPT="${PARENT_DIR}/99999999-0000-0000-0000-000000000000/subagents/agent-${AGENT_ID}.jsonl" hard_stop
  report '工程完了: 実装'
  assert_silent
}

@test "report: sent back up to 3 times across repeated hard stops, then passed and counted anew" {
  new_transcript; hard_stop
  for n in 1 2 3; do
    report '工程完了: 実装'
    assert_block
    [[ "$(reason)" == *"${n}/3"* ]] || return 1
    hard_stop                                 # 差し戻しのあとの拒否で回数は戻らない
  done
  report '工程完了: 実装'
  assert_silent
  [ "$(printf '%s\n' "$stderr" | wc -l | tr -d ' ')" -eq 1 ]
  [ -n "$stderr" ]
  [ ! -e "$(marker)" ]
  hard_stop
  report '工程完了: 実装'
  assert_block
  [[ "$(reason)" == *'1/3'* ]] || return 1
}

@test "report: with an unfinished task too, 3 task refusals then 3 send-backs, then passed" {
  new_transcript; add_launch bushn690g; hard_stop
  bt="$(bt_running bushn690g)"
  for n in 1 2 3; do
    report '工程完了: 実装' "$bt"
    assert_block
    [[ "$(reason)" == *"停止の拒否 ${n}/3"* ]] || return 1
  done
  for n in 1 2 3; do
    report '工程完了: 実装' "$bt"
    assert_block
    [[ "$(reason)" == *"報告の差し戻し ${n}/3"* ]] || { reason; return 1; }
  done
  report '工程完了: 実装' "$bt"
  assert_silent
  [ ! -e "$(marker)" ]
  [ ! -e "${COUNTER_DIR}/${SESS}-${AGENT_ID}.count" ]
}

@test "report: the first line is still checked when the task check is skipped" {
  new_transcript; hard_stop
  report '工程完了: 実装' -
  noticed background_tasks
  [[ "$(reason)" == *"報告の差し戻し 1/3"* ]] || return 1
}

# 強制停止の拒否は $1 と同じで、印を書けなかったことが systemMessage に増えている
same_denial_with_notice() {
  HOOK_OUT="$output" python3 - "$1" <<'PY'
import json, os, sys
d = json.loads(os.environ["HOOK_OUT"])
message = d.pop("systemMessage")
assert message.startswith("[dev-workflow context-tripwire] 効いていない: ") and "強制停止" in message, message
assert d == json.loads(sys.argv[1]), d
PY
}

@test "report: a mark that cannot be written is told in the denial, which stays as is" {
  new_transcript
  hard_stop; expected="$output"
  rm -rf "${TMPDIR}/dev-workflow-context-tripwire"
  mkdir "${WORK}/elsewhere"
  ln -s "${WORK}/elsewhere" "${TMPDIR}/dev-workflow-context-tripwire"
  hard_stop
  same_denial_with_notice "$expected"
  [ -z "$(ls -A "${WORK}/elsewhere")" ]
  report '工程完了: 実装'
  assert_silent
  TMPDIR="${WORK}/missing" hard_stop
  same_denial_with_notice "$expected"
}

@test "report: a mark path blocked by something that is not a regular file is told in the denial" {
  new_transcript
  hard_stop; expected="$output"
  local kind
  for kind in directory link broken-link; do
    rm -rf "$(marker)"
    case "$kind" in
      directory) mkdir "$(marker)" ;;
      link) echo 2 > "${WORK}/count"; ln -s "${WORK}/count" "$(marker)" ;;
      broken-link) ln -s "${WORK}/nowhere" "$(marker)" ;;
    esac
    hard_stop
    same_denial_with_notice "$expected" || { echo "$kind"; return 1; }
  done
  [ "$(cat "${WORK}/count")" = 2 ]
  [ ! -e "${WORK}/nowhere" ]
  # 既にある通常ファイルは回数を保ち、知らせない
  rm "$(marker)"; printf 2 > "$(marker)"
  hard_stop
  [ "$output" = "$expected" ]
  [ "$(cat "$(marker)")" = 2 ]
}

@test "report: a mark that cannot be removed tells and passes" {
  new_transcript
  hard_stop
  chmod 500 "$(dirname "$(marker)")"
  report '工程中断: 正常報告'
  chmod 700 "$(dirname "$(marker)")"
  told 消せない PermissionError
  [ -f "$(marker)" ]
}

@test "counter: a count that cannot be removed tells and passes" {
  new_transcript; add_launch bushn690g
  run_hook "$(payload "$(bt_running bushn690g)")"; assert_block
  chmod 500 "$COUNTER_DIR"
  run_hook "$(payload '[]')"
  chmod 700 "$COUNTER_DIR"
  told 消せない PermissionError
}

@test "counter: a negative count is told in the refusal and counted anew as the first one" {
  new_transcript; add_launch bushn690g
  mkdir -p "$COUNTER_DIR"
  printf '%s' -1 > "${COUNTER_DIR}/${SESS}-${AGENT_ID}.count"
  run_hook "$(payload "$(bt_running bushn690g)")"
  noticed "${SESS}-${AGENT_ID}.count"
  [[ "$(reason)" == *'1/3'* ]] || return 1
  [ "$(cat "${COUNTER_DIR}/${SESS}-${AGENT_ID}.count")" = 1 ]
}

@test "report: an unreadable or unwritable count, or a payload without the message, tells and passes" {
  new_transcript
  for bad in garbage -1 ''; do
    hard_stop
    printf '%s' "$bad" > "$(marker)"
    report '工程完了: 実装'
    told "$(marker)"
  done
  hard_stop
  chmod 400 "$(marker)"
  report '工程完了: 実装'
  told "$(marker)"
  hard_stop
  chmod 600 "$(dirname "$(marker)")"          # 印があるかも確かめられない
  report '工程完了: 実装'
  chmod 700 "$(dirname "$(marker)")"
  told 確かめられない
  hard_stop
  run_hook "$(NO_MSG=1 payload "$(bt_running)")"
  told last_assistant_message
}

@test "report: DEV_WORKFLOW_STOP_GUARD=off passes a wrong first line" {
  new_transcript; hard_stop
  DEV_WORKFLOW_STOP_GUARD=off report '工程完了: 実装'
  assert_silent
  [ -z "$stderr" ]
}

@test "report: a role session is checked on Stop, the main session is not" {
  export NO_AGENT=1
  DEVELOP_ROLE=worker hard_stop
  report '工程完了: 実装'
  assert_silent
  DEVELOP_ROLE=worker report '工程完了: 実装'
  assert_block
  [[ "$(reason)" == *'1/3'* ]] || return 1
  DEVELOP_ROLE=worker report '工程中断: 強制停止'
  assert_silent
  [ ! -e "$(marker role)" ]
}

@test "report: two failures in one stop are told in one line" {
  new_transcript; hard_stop
  run_hook "$(NO_MSG=1 payload -)"
  told background_tasks last_assistant_message
}

@test "report: a failure is told on the first line, before the line about the limit" {
  new_transcript; add_launch bushn690g; hard_stop
  mkdir -p "$COUNTER_DIR"
  echo 3 > "${COUNTER_DIR}/${SESS}-${AGENT_ID}.count"
  run_hook "$(NO_MSG=1 payload "$(bt_running bushn690g)")"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(printf '%s\n' "$stderr" | wc -l | tr -d ' ')" -eq 2 ]
  is_notice "$(printf '%s\n' "$stderr" | sed -n 1p)" last_assistant_message
  [[ "$(printf '%s\n' "$stderr" | sed -n 2p)" == *上限* ]] || return 1
}
