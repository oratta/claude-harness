#!/usr/bin/env bats
#
# context-tripwire.sh: サブエージェントが 1 回の起動の中でコンテキストを膨らませ続けるのを
# 途中で止める hook。PostToolUse で上限超を通知し、さらに越えたら PreToolUse で編集系を拒否する。
#
# spec: openspec/specs/dev-workflow-execution-strategy「起動の途中でコンテキストを測る hook」
#       同「上限超は PostToolUse の additionalContext で締めを通知する」
#       同「強制停止の閾値を超えたら PreToolUse が編集を拒否する」
#       同「worktree 隔離のサブエージェントでも途中計測が効く」

setup() {
  unset DEVELOP_ROLE
  bats_require_minimum_version 1.5.0
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/context-tripwire.sh"
  HOOKS_JSON="${PLUGIN_DIR}/hooks/hooks.json"
  WORK="$(mktemp -d)"
  PROJECTS="${WORK}/projects"
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP DEV_WORKFLOW_PR_TOKEN_CAP
  unset AGENT_MODEL ANTHROPIC_MODEL
  SLUG="-Users-x-repo"
  SESS="11111111-2222-3333-4444-555555555555"
  AGENT_ID="ab9e20b3cde9ae07"
  PARENT_DIR="${PROJECTS}/${SLUG}"
  mkdir -p "$PARENT_DIR"
  TRANSCRIPT_PATH="${PARENT_DIR}/${SESS}.jsonl"
  : > "$TRANSCRIPT_PATH"
  SUBAGENTS="${PARENT_DIR}/${SESS}/subagents"
  # 既定の閾値では実データが要るので、テストは常に閾値を明示して振る舞いを固定する
  export DEV_WORKFLOW_CONTEXT_CAP=150000
  export DEV_WORKFLOW_CONTEXT_HARD_CAP=220000
  unset DEV_WORKFLOW_CONTEXT_TRIPWIRE || true
}

teardown() {
  rm -rf "$WORK"
}

# トランスクリプトを 1 本置く: $1=置き場のディレクトリ $2=ファイル名 $3..=各 assistant の (input,cache_create,cache_read)
make_transcript() {
  local dir="$1" fname="$2"; shift 2
  mkdir -p "$dir"
  local f="${dir}/${fname}"
  printf '{"type":"user","isSidechain":true,"cwd":"/tmp/x","message":{"role":"user","content":"hi"}}\n' > "$f"
  local triple i c r
  for triple in "$@"; do
    IFS=, read -r i c r <<<"$triple"
    printf '{"type":"assistant","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":10}}}\n' "$i" "$c" "$r" >> "$f"
  done
  echo "$f"
}

# hook の payload を作る: $1=event $2=agent_id（空ならフィールドごと出さない） $3=tool_name $4=command（Bash のとき）
# agent_id が空のときに文字列 "agent_id" が payload に一切現れないことが、bash 側の早期脱出の前提。
# ensure_ascii=False は実機（ハーネスの Node の JSON.stringify）に寄せるため。既定の True だと
# mktemp -d のパスに非 ASCII があるだけで transcript_path が Unicode エスケープの並びを含み、
# 「早期 exit で python3 を起動しない」テストが環境依存で落ちる。
payload() {
  EV="$1" AID="$2" TOOL="$3" CMD="${4-}" SESS="$SESS" TP="$TRANSCRIPT_PATH" python3 - <<'PY'
import json, os
d = {"hook_event_name": os.environ["EV"], "session_id": os.environ["SESS"],
     "transcript_path": os.environ["TP"], "cwd": "/tmp/x", "tool_name": os.environ["TOOL"]}
if os.environ["AID"]:
    d["agent_id"] = os.environ["AID"]
if os.environ["TOOL"] == "Bash":
    d["tool_input"] = {"command": os.environ["CMD"]}
elif os.environ["TOOL"]:
    d["tool_input"] = {"file_path": "/tmp/x/a.txt"}
print(json.dumps(d, ensure_ascii=False))
PY
}

# payload() が書いた JSON の "agent_id" キーを Unicode エスケープ表記 "\u0061gent_id" に
# 書き換える。$1=入力ファイル。json.loads すると同じ agent_id になるが、生文字列 "agent_id" は消える。
# 4 桁 16 進のエスケープはシェルに直に書くと実文字に潰れるので chr(92) から組み立てる。
escape_agent_id_key() {
  python3 - "$1" <<'PY'
import io, sys
src = io.open(sys.argv[1], encoding="utf-8").read()
sys.stdout.write(src.replace('"agent_id"', '"' + chr(92) + 'u0061gent_id"'))
PY
}

# 早期 exit の判定に使う 4 文字の並び（バックスラッシュ + u00）を実文字で得る
escape_prefix() {
  python3 -c 'print(chr(92) + "u00", end="")'
}

# 効いていないことの知らせ（references/hook-failure.md）。JSON を出さず、終了コード 1 と stderr の 1 行目: $@=その行が含む語
# 失敗ではない診断（表に無いモデル・再検証）は、今の行のままうしろに残ってよい。
told() {
  [ "$status" -eq 1 ] || { echo "status=$status"; return 1; }
  [ -z "$output" ] || { echo "output=$output"; return 1; }
  [ "$(grep -c '効いていない' <<<"$stderr")" -eq 1 ] || { echo "$stderr"; return 1; }
  is_notice "$(sed -n 1p <<<"$stderr")" "$@"
}

# JSON も出すときは、終了コード 0 と同じ JSON の systemMessage: $@=その行が含む語
noticed() {
  [ "$status" -eq 0 ] || { echo "status=$status"; return 1; }
  [[ "$stderr" != *効いていない* ]] || { echo "$stderr"; return 1; }
  is_notice "$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("systemMessage", ""))' <<<"$output")" "$@"
}

is_notice() {  # $1=知らせの行  $2..=含む語
  local line="$1" word; shift
  [[ "$line" == '[dev-workflow context-tripwire] 効いていない: '*（*） ]] || { echo "$line"; return 1; }
  for word in "$@"; do [[ "$line" == *"$word"* ]] || { echo "$word が無い: $line"; return 1; }; done
}

# ---------- 1. 計測ロジック ----------

@test "script: exists and is executable" {
  [ -x "$SCRIPT" ]
}

@test "measure: sums input + cache_creation + cache_read of the LAST assistant record" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "1000,2000,3000" "500,0,200000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  # 合算は 500+0+200000 = 200500（最後のレコードだけ）。cap 150000 超なので通知が出る
  echo "$output" | python3 -c "import json,sys; d=json.load(sys.stdin); assert '200500' in d['hookSpecificOutput']['additionalContext'], d"
}

@test "measure: broken lines in the middle are skipped, last valid usage wins" {
  f="$(make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "1,1,1")"
  printf 'not json at all\n' >> "$f"
  printf 'null\n' >> "$f"
  printf '{"type":"assistant","message":{"usage":{"input_tokens":100,"cache_creation_input_tokens":400,"cache_read_input_tokens":199500,"output_tokens":1}}}\n' >> "$f"
  printf '{"type":"user","message":{"role":"user","content":"x"}}\n' >> "$f"
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c "import json,sys; d=json.load(sys.stdin); assert '200000' in d['hookSpecificOutput']['additionalContext'], d"
}

@test "measure: transcript without any usage is silent (fail-open)" {
  mkdir -p "$SUBAGENTS"
  printf '{"type":"user","message":{"role":"user","content":"hi"}}\n' > "${SUBAGENTS}/agent-${AGENT_ID}.jsonl"
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "measure: missing transcript tells and passes" {
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  told 会話記録が見つからない
}

@test "measure: subagent-context.sh --file and the hook report the same value" {
  # 末尾 256KB に最後の assistant usage が含まれる短いトランスクリプトで比較する。
  # 末尾 256KB の外にある場合は hook 側が fail-open で無音になり、一致しないのが正しい挙動。
  f="$(make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "1000,2000,3000" "7000,3000,90000")"
  run --separate-stderr "${PLUGIN_DIR}/scripts/subagent-context.sh" --file "$f" --cap 150000
  [ "$status" -eq 0 ]
  from_script="$(echo "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["context_tokens"])')"
  # hook は上限内だと無音なので、cap を小さくして additionalContext 中の計測値を読む
  run --separate-stderr bash -c "DEV_WORKFLOW_CONTEXT_CAP=1000 '$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  from_hook="$(echo "$output" | python3 -c 'import json,re,sys; print(re.search(r"(\d+) tokens", json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"]).group(1))')"
  [ "$from_script" = "$from_hook" ]
  [ "$from_script" = "100000" ]
}

# ---------- 2. 早期脱出と fail-open ----------

@test "early exit: a payload without agent_id does not start python3" {
  # メインスレッド（agent_id 無し）は install 先の全ユーザーの全ツール呼び出しの大多数なので、
  # そこに python3 の起動コストを課さない。PATH に置いた偽 python3 が呼ばれないことで検査する。
  shim="${WORK}/shim"; mkdir -p "$shim"
  printf '#!/bin/sh\ntouch "%s/python3-was-called"\nexit 0\n' "$WORK" > "${shim}/python3"
  chmod +x "${shim}/python3"
  p="$(payload PostToolUse "" Read)"
  # proposal の約束「その並びを含まないメインスレッド payload では python3 が起動しない」を機械で固定する。
  # 否定の assert は set -e が ! を無視するので run --separate-stderr + status で書く。
  printf '%s' "$p" > "${WORK}/mainthread-payload.json"
  run --separate-stderr grep -qF -- "$(escape_prefix)" "${WORK}/mainthread-payload.json"
  [ "$status" -ne 0 ]
  run --separate-stderr bash -c "PATH=\"${shim}:\$PATH\" '$SCRIPT' <<< '$p'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -f "${WORK}/python3-was-called" ]
  # 逆方向（サブエージェントなのに素通り）は起きない: agent_id は JSON キーとして必ず入る。
  # 文字列 "agent_id" を含む Bash コマンドをメインスレッドで打つと python3 は起動するが、
  # その先で agent_id フィールドが無いと判定されて fail-open するだけなので無害。
}

@test "early exit: mainthread payload mentioning agent_id in a command stays silent" {
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "" Bash "grep agent_id foo.json")'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "early exit: a Unicode-escaped agent_id key is not skipped (regression, #278)" {
  # JSON 意味論では agent_id を持つが、生文字列 "agent_id" は含まない payload。
  # 早期 exit が生表記だけを見ていると、強制停止の閾値を超えていても無音で素通りする。
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  payload PreToolUse "$AGENT_ID" Bash "git status" > "${WORK}/escaped-key-278-raw.json"
  escape_agent_id_key "${WORK}/escaped-key-278-raw.json" > "${WORK}/escaped-key-278.json"
  # 生表記は消えている（早期 exit の従来の判定には当たらない）
  run --separate-stderr grep -qF -- '"agent_id"' "${WORK}/escaped-key-278.json"
  [ "$status" -ne 0 ]
  # それでも JSON としては同じ agent_id を持つ
  python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["agent_id"] == sys.argv[2]' \
    "${WORK}/escaped-key-278.json" "$AGENT_ID"
  # 期待は生表記の payload と同じ deny
  run --separate-stderr bash -c "'$SCRIPT' < '${WORK}/escaped-key-278.json'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": *"deny"'
}

@test "early exit: a mainthread payload carrying only the escape prefix stays silent" {
  # 早期 exit を緩めた結果、agent_id を持たない payload でも python3 が起動しうる
  # （PostToolUse の tool_response にソースの Unicode エスケープ表記や制御文字が入った形）。
  # 起動してよいが、agent_id フィールドが無いので何も出力せず exit 0 でなければならない（fail-open）。
  esc="$(python3 -c 'print(chr(92) + "u0061gent_id", end="")')"
  payload PostToolUse "" Bash "grep -F ${esc} foo.json" > "${WORK}/escape-only-278.json"
  grep -qF -- "$(escape_prefix)" "${WORK}/escape-only-278.json"
  run --separate-stderr grep -qF -- '"agent_id"' "${WORK}/escape-only-278.json"
  [ "$status" -ne 0 ]
  # python3 には渡る（早期 exit しない）ことを、PATH に置いた偽 python3 で確かめる
  shim="${WORK}/shim-escape"; mkdir -p "$shim"
  printf '#!/bin/sh\ntouch "%s/python3-escape-called"\nexit 0\n' "$WORK" > "${shim}/python3"
  chmod +x "${shim}/python3"
  run --separate-stderr bash -c "PATH=\"${shim}:\$PATH\" '$SCRIPT' < '${WORK}/escape-only-278.json'"
  [ "$status" -eq 0 ]
  [ -f "${WORK}/python3-escape-called" ]
  # 実物の python3 に渡しても無音のまま終わる
  run --separate-stderr bash -c "'$SCRIPT' < '${WORK}/escape-only-278.json'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "fail-open: DEV_WORKFLOW_CONTEXT_TRIPWIRE=off silences everything" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,900000" >/dev/null
  run --separate-stderr bash -c "DEV_WORKFLOW_CONTEXT_TRIPWIRE=off '$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "fail-open: a non-integer cap tells" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,900000" >/dev/null
  run --separate-stderr bash -c "DEV_WORKFLOW_CONTEXT_CAP=abc '$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  told DEV_WORKFLOW_CONTEXT_CAP
}

@test "fail-open: unparsable stdin tells" {
  run --separate-stderr bash -c "printf '{\"agent_id\": broken' | '$SCRIPT'"
  told 入力を読めない
}

@test "silent: under the cap nothing is emitted" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "1000,1000,1000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ---------- 2.4 入れ子のサブエージェント ----------

@test "nested: a transcript two levels below subagents/ is found" {
  make_transcript "${SUBAGENTS}/agent-parent" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q additionalContext
}

@test "nested: a transcript three levels below subagents/ is found" {
  make_transcript "${SUBAGENTS}/a/b" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q additionalContext
}

@test "nested: deeper than three levels is not found (fail-open)" {
  make_transcript "${SUBAGENTS}/a/b/c" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  told 会話記録が見つからない
}

@test "nested: the scan gives up past the entry budget" {
  mkdir -p "${SUBAGENTS}/deep"
  for i in $(seq 1 260); do : > "${SUBAGENTS}/filler-${i}.jsonl"; done
  make_transcript "${SUBAGENTS}/deep" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  told 会話記録が見つからない
}

# ---------- 2.6 PostToolUse の通知 ----------

@test "notify: over the cap emits hookSpecificOutput.additionalContext and exits 0" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  python3 - "$output" <<'PY'
import json, sys
h = json.loads(sys.argv[1])["hookSpecificOutput"]
assert h["hookEventName"] == "PostToolUse", h
ac = h["additionalContext"]
assert "300000" in ac, ac                      # 計測値
assert "150000" in ac, ac                      # DEV_WORKFLOW_CONTEXT_CAP の値
assert "DEV_WORKFLOW_CONTEXT_CAP" in ac, ac
assert "return" in ac, ac                      # 締めて return せよ
assert "工程完了:" in ac and "工程中断:" in ac, ac   # return の 1 行目の書き分け
assert "pr-review-gate" in ac, ac              # tasks.md が無い受け手のための一意化
assert len(ac.splitlines()) <= 6, ac           # 出力は数行に抑える
assert "DEV_WORKFLOW_CONTEXT_HARD_CAP=220000" in ac, ac   # hard の値（#2078）
assert "残り 0 tokens" in ac, ac               # hard を超えたら残りは 0
assert "拒否される" in ac, ac                  # hard > cap かつ計測値 > hard のときだけの拒否の予告
PY
}

@test "notify: the notification does not vary by role" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  p1="$(payload PostToolUse "$AGENT_ID" Read)"
  a="$(bash -c "'$SCRIPT' <<< '$p1'")"
  p2="$(echo "$p1" | python3 -c 'import json,sys; d=json.load(sys.stdin); d["agent_type"]="dev-workflow:decider"; print(json.dumps(d))')"
  b="$(bash -c "'$SCRIPT' <<< '$p2'")"
  [ "$a" = "$b" ]
}

@test "notify: PostToolUse never denies" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,900000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Write)'"
  [ "$status" -eq 0 ]
  ! echo "$output" | grep -q permissionDecision || return 1
}

# ---------- 2.7 PreToolUse の強制停止 ----------

@test "hard stop: Edit is denied above the hard cap" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" Edit)'"
  [ "$status" -eq 0 ]
  python3 - "$output" <<'PY'
import json, sys
h = json.loads(sys.argv[1])["hookSpecificOutput"]
assert h["hookEventName"] == "PreToolUse", h
assert h["permissionDecision"] == "deny", h
r = h["permissionDecisionReason"]
assert "300000" in r and "220000" in r, r
assert "DEV_WORKFLOW_CONTEXT_HARD_CAP" in r, r
assert "commit" in r and "return" in r, r
assert "工程中断:" in r, r
PY
}

@test "hard stop: Write and NotebookEdit are denied too" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  for tool in Write NotebookEdit; do
    run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" "$tool")'"
    [ "$status" -eq 0 ]
    echo "$output" | grep -q '"permissionDecision": *"deny"'
  done
}

@test "hard stop: read-only tools are never denied" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,900000" >/dev/null
  for tool in Read Grep Glob; do
    run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" "$tool")'"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "hard stop: between cap and hard cap edits still pass" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,180000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" Edit)'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "hard stop: an inverted pair of thresholds is fail-open" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,900000" >/dev/null
  run --separate-stderr bash -c "DEV_WORKFLOW_CONTEXT_CAP=220000 DEV_WORKFLOW_CONTEXT_HARD_CAP=150000 '$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" Edit)'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ---------- 2.8 Bash は強制停止中コマンド内容によらず全件拒否 ----------
#
# #269 で 2 周連続、実機で迂回が再現された。1 周目: 許可した git 5 種のうち `-c` の値を
# 読み飛ばし `git -c 'diff.external=sh -c "…"' diff` で git 自身に任意コマンドを起動させた。
# 2 周目: それを塞いだ「受理する文法への正の列挙」方式でも、判定側の shlex（POSIX 文法）と
# 実行するシェル（zsh）のトークン化がずれ、`git push $'--receive-pack=/tmp/x' origin main`
# （zsh の ANSI-C クォート）が判定側には「`-` で始まらない 1 オペランド」に見えて通った。
# 受理する経路が 1 つでも残る限り、検査側と実行側のトークン化のずれで迂回が再発するため、
# 窓そのものを閉じた（決定の正本: PR #269 の決定・2 回目、issue #261）。強制停止の閾値を
# 超えたら Bash はコマンド内容を一切見ず常に deny する。後片付け（commit / push）はサブ
# エージェントではなく本体が行う。

@test "bash deny: every Bash command is denied regardless of content (former allow list included)" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  for cmd in \
    "git status" "git status --porcelain -b" \
    "git -C /path/to/wt commit -m x" "git push -u origin br" "git add -A" \
    "git -c user.name=a commit -m y" \
    "git status && rm -rf build" "git status | head" "git status; rm x" \
    "npm test" "gh pr comment 1 --body x" \
    "git reset --hard" "git clean -f" "git -C /wt checkout -- ."; do
    run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" Bash "$cmd")'"
    [ "$status" -eq 0 ]
    echo "$output" | grep -q '"permissionDecision": *"deny"'
  done
}

@test "bash deny: the reported diff.external bypass is rejected (regression, round 1)" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  # 単一引用符を含む実値なので、外側の '$(...)' 埋め込みを避けてファイル経由で渡す
  cmd='git -c '\''diff.external=sh -c "touch /tmp/pr269-bypass"'\'' diff HEAD^ HEAD'
  payload PreToolUse "$AGENT_ID" Bash "$cmd" > "$WORK/bypass-payload.json"
  run --separate-stderr bash -c "'$SCRIPT' < '$WORK/bypass-payload.json'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": *"deny"'
}

@test "bash deny: the reported ANSI-C quoting bypass is rejected (regression, round 2)" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  # zsh の $'...' を含む実値。'$(...)' 埋め込みを避けファイル経由で渡す（1 周目と同じ理由）
  cmd='git push $'\''--receive-pack=/tmp/pr269-bypass2'\'' origin main'
  payload PreToolUse "$AGENT_ID" Bash "$cmd" > "$WORK/bypass2-payload.json"
  run --separate-stderr bash -c "'$SCRIPT' < '$WORK/bypass2-payload.json'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": *"deny"'
}

@test "bash deny: a brace-expansion variant without \$ is rejected too" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  # $ を一切使わない変種（ゲートの「$ を拒否する」案がこの時点で既に破れていた根拠）
  cmd='git push {--receive-pack=/tmp/x,origin} main'
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" Bash "$cmd")'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": *"deny"'
}

@test "bash deny: an empty command string is denied (fail-closed)" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" Bash "")'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": *"deny"'
}

@test "bash deny: a missing or non-string command key is denied (fail-closed)" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  # command キー自体が無い tool_input
  p_missing="$(AID="$AGENT_ID" SESS="$SESS" TP="$TRANSCRIPT_PATH" python3 - <<'PY'
import json, os
d = {"hook_event_name": "PreToolUse", "session_id": os.environ["SESS"],
     "transcript_path": os.environ["TP"], "cwd": "/tmp/x", "tool_name": "Bash",
     "agent_id": os.environ["AID"], "tool_input": {}}
print(json.dumps(d, ensure_ascii=False))
PY
)"
  run --separate-stderr bash -c "'$SCRIPT' <<< '$p_missing'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": *"deny"'

  # command が文字列でない tool_input
  p_nonstr="$(AID="$AGENT_ID" SESS="$SESS" TP="$TRANSCRIPT_PATH" python3 - <<'PY'
import json, os
d = {"hook_event_name": "PreToolUse", "session_id": os.environ["SESS"],
     "transcript_path": os.environ["TP"], "cwd": "/tmp/x", "tool_name": "Bash",
     "agent_id": os.environ["AID"], "tool_input": {"command": None}}
print(json.dumps(d, ensure_ascii=False))
PY
)"
  run --separate-stderr bash -c "'$SCRIPT' <<< '$p_nonstr'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": *"deny"'
}

@test "hard stop: between cap and hard cap Bash still passes" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,180000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" Bash "git status")'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "bash deny: reason carries cwd, ctx/hard, the no-Bash notice, and the edited-files instruction, and omits -C/-c wording" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  p="$(payload PreToolUse "$AGENT_ID" Bash 'git status')"
  run --separate-stderr bash -c "'$SCRIPT' <<< '$p'"
  [ "$status" -eq 0 ]
  python3 - "$output" <<'PY'
import json, sys
h = json.loads(sys.argv[1])["hookSpecificOutput"]
assert h["permissionDecision"] == "deny", h
r = h["permissionDecisionReason"]
assert "300000" in r and "220000" in r, r
assert "/tmp/x" in r, r                      # payload() が常に載せる cwd
assert "Bash" in r and "一切通らない" in r, r
assert "編集済みファイル" in r and "return" in r, r
assert "commit は本体が行う" in r, r
assert "工程中断:" in r, r
assert "-C" not in r and "-c" not in r and "1 行ずつ" not in r, r
PY
}

@test "implementation: shlex import and GIT_* constants are gone (window fully closed)" {
  ! grep -q 'import shlex\|, shlex' "$SCRIPT" || return 1
  ! grep -qE '^GIT_[A-Z_]* *=' "$SCRIPT" || return 1
  ! grep -q 'bash_allowed\|scan_command' "$SCRIPT" || return 1
}

# ---------- 2.9 実行コスト ----------

@test "cost: one hook run on a 5MB transcript stays under 100ms" {
  mkdir -p "$SUBAGENTS"
  f="${SUBAGENTS}/agent-${AGENT_ID}.jsonl"
  python3 - "$f" <<'PY'
import sys
line = '{"type":"assistant","message":{"usage":{"input_tokens":10,"cache_creation_input_tokens":0,"cache_read_input_tokens":10,"output_tokens":1,"pad":"%s"}}}\n' % ("x" * 900)
with open(sys.argv[1], "w") as fh:
    for _ in range(5200):
        fh.write(line)
    fh.write('{"type":"assistant","message":{"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":300000,"output_tokens":1}}}\n')
PY
  [ "$(wc -c < "$f")" -gt 5000000 ]
  p="$(payload PostToolUse "$AGENT_ID" Read)"
  # 比較用: 同じ hook を 1 行だけの小さなトランスクリプトで走らせる（起動コストだけの基準）。
  SMALL_ID="ab9e20b3cde9ae08"
  tail -n 1 "$f" > "${SUBAGENTS}/agent-${SMALL_ID}.jsonl"
  ps_="$(payload PostToolUse "$SMALL_ID" Read)"
  # 計時は 1 つの python3 の中で perf_counter を使い、hook の起動から終了までだけを測る。
  # 以前は `python3 -c time.time()` を hook の前後で起動していたため、計時用 python3 の起動
  # と `bash -c` の起動が計測値に混ざり、CPU が混んでいると 100ms を超えていた
  # （#641: 論理 CPU 数の 2 倍の busy loop を並走させると旧方式の best of 3 は 105〜142ms、
  # この方式の最小値は 54ms）。
  # 閾値 100ms は spec の MUST なので動かさない。負荷は遅くする向きにしか働かないので、
  # 大小 2 つのトランスクリプトを交互に最大 10 回ずつ走らせ、それぞれの最小値で判定する
  # （大が 100ms を切った時点で打ち切る）。
  #   1. 大の最小値 < 100ms なら合格（通常の判定。spec のとおり）
  #   2. 超えた場合でも、hook と無関係な基準（`python3 -c pass` の起動、平常 20ms 前後）の
  #      最小値が 40ms 以上なら、マシンが混みすぎて絶対値では判定できない。
  #      このときだけ「大 <= 小 x 2」かつ「小 <= 基準 x 3」で判定する。前者は末尾でなく全行を
  #      JSON パースする回帰（大が小の数倍）を、後者は hook 全体が一様に遅くなる回帰（基準は
  #      hook に依存しないので、小だけが基準から離れる）を落とす。
  run --separate-stderr python3 - "$SCRIPT" "$p" "$ps_" <<'PY'
import subprocess, sys, time
script, big, small = sys.argv[1], sys.argv[2].encode(), sys.argv[3].encode()
best = {"big": None, "small": None, "ref": None}
def run(kind, payload):
    t0 = time.perf_counter()
    if kind == "ref":
        r = subprocess.run(["python3", "-c", "pass"], stdout=subprocess.DEVNULL, check=False)
    else:
        r = subprocess.run([script], input=payload, stdout=subprocess.DEVNULL, check=False)
    d = (time.perf_counter() - t0) * 1000
    if r.returncode != 0:
        print("hook exited with %d (%s)" % (r.returncode, kind))
        sys.exit(2)
    best[kind] = d if best[kind] is None else min(best[kind], d)
for i in range(10):
    run("big", big)
    run("small", small)
    run("ref", b"")
    if best["big"] < 100:
        break
b, s, ref = best["big"], best["small"], best["ref"]
print("rounds=%d big=%.1fms small=%.1fms ref=%.1fms" % (i + 1, b, s, ref))
if b < 100:
    sys.exit(0)
if ref >= 40 and b <= s * 2 and s <= ref * 3:
    print("overloaded host: absolute 100ms not judgeable, relative check passed")
    sys.exit(0)
sys.exit(1)
PY
  echo "$output"
  [ "$status" -eq 0 ]
}

# ---------- 3. hooks.json の登録 ----------

@test "hooks.json: PostToolUse runs context-tripwire.sh for every tool" {
  python3 - "$HOOKS_JSON" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
entries = d["hooks"]["PostToolUse"]
hit = [e for e in entries if any("context-tripwire.sh" in h["command"] for h in e["hooks"])]
assert len(hit) == 1, entries
e = hit[0]
# 全ツール = matcher を書かないか空文字。特定ツールに絞られていないことを見る
assert e.get("matcher", "") in ("", "*"), e.get("matcher")
cmd = e["hooks"][0]["command"]
assert e["hooks"][0]["type"] == "command"
assert "${CLAUDE_PLUGIN_ROOT}" in cmd, cmd
PY
}

@test "hooks.json: PreToolUse matcher is limited to editing tools and Bash" {
  python3 - "$HOOKS_JSON" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
entries = d["hooks"]["PreToolUse"]
hit = [e for e in entries if any("context-tripwire.sh" in h["command"] for h in e["hooks"])]
assert len(hit) == 1, entries
# matcher が編集系 + Bash に限られていることが「読み取り系（Read / Grep / Glob）を
# 拒否しない」を構造的に保証する。スクリプト側の判定を待たずに hook が呼ばれない。
assert hit[0]["matcher"] == "Edit|Write|NotebookEdit|Bash", hit[0].get("matcher")
assert "${CLAUDE_PLUGIN_ROOT}" in hit[0]["hooks"][0]["command"]
PY
}

@test "hooks.json: the pre-existing entries are untouched" {
  python3 - "$HOOKS_JSON" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))["hooks"]
assert any("session-tripwires.sh" in h["command"]
           for e in d["SessionStart"] for h in e["hooks"]), d["SessionStart"]
assert any("prompt-tripwires-refresh.sh" in h["command"]
           for e in d["UserPromptSubmit"] for h in e["hooks"]), d["UserPromptSubmit"]
guard = [e for e in d["PreToolUse"] if any("agent-model-guard.sh" in h["command"] for h in e["hooks"])]
assert len(guard) == 1 and guard[0]["matcher"] == "Agent|Workflow", d["PreToolUse"]
PY
}

# ---------- 4.1 worktree 隔離 ----------

@test "worktree isolation: a filename without the agent name is still measured" {
  # isolation: "worktree" のサブエージェントは agent-a<16 桁 hex>.jsonl に置かれ、
  # ファイル名に名前が入らない（#243 の直接原因）。hook は名前ではなく agent_id で引く。
  AGENT_ID="a1b2c3d4e5f60718"
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q additionalContext
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" Edit)'"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '"permissionDecision": *"deny"'
}

# 配布先を模したコピー。元の表・共通処理・手順は編集しない。
threshold_plugin() {
  local dest="$WORK/cache-installed"
  mkdir -p "$dest/scripts" "$dest/references" "$dest/skills/develop/references"
  cp "$PLUGIN_DIR/scripts/"{subagent-context.sh,context-tripwire.sh,token_thresholds.py} "$dest/scripts/"
  cp "$PLUGIN_DIR/references/token-thresholds.json" "$dest/references/"
  cp "$PLUGIN_DIR/skills/develop/references/token-thresholds.md" "$dest/skills/develop/references/"
  SCRIPT="$dest/scripts/$(basename "$SCRIPT")"
  TABLE="$dest/references/token-thresholds.json"
  GUIDE="$dest/skills/develop/references/token-thresholds.md"
  python3 - "$TABLE" <<'PYFIX'
import json, sys
from pathlib import Path
p = Path(sys.argv[1]); d = json.loads(p.read_text())
for row, cap, hard in [(d['models']['claude-opus-5-5'], 100, 200),
                       (d['models']['claude-sonnet-5-5'], 300, 400),
                       (d['fallback'], 500, 600)]:
    row['context_cap']['value'] = cap
    row['context_hard_cap']['value'] = hard
p.write_text(json.dumps(d))
PYFIX
  cd "$WORK"
}

# $2 は JSON のモデル値。missing は model フィールドなし。$4=append なら追記。
threshold_record() {
  mkdir -p "$(dirname "$1")"
  python3 - "$@" <<'PYFIX'
import json, sys
p, model, ctx = sys.argv[1:4]
m = {'usage': {'input_tokens': int(ctx), 'output_tokens': 1}}
if model != 'missing':
    m['model'] = json.loads(model)
with open(p, 'a' if len(sys.argv) > 4 else 'w') as f:
    f.write(json.dumps({'type': 'assistant', 'message': m}) + '\n')
PYFIX
}

assert_context_diagnostics() {
  [[ "$stderr" == *unknown_model* ]] || return 1
  [[ "$stderr" == *revalidation_required* ]] || return 1
  [[ "$stderr" == *context_cap* ]] || return 1
  [[ "$stderr" == *"$GUIDE"* ]] || return 1
  [[ "$stderr" != *pr_token_cap* ]] || return 1
  [[ "$stderr" != *epic_child_token_cap* ]] || return 1
  [ -f "$GUIDE" ]
  [ -z "$(find "$WORK/cache-installed" -name '*.pyc' -o -name __pycache__)" ]
}

# hook の stdout を JSON として解析して検査する。$1=event $2=kind（notice=診断だけ / notify=締め通知＋追記 / deny=拒否＋追加）
assert_hook_json() {
  HOOK_OUT="$output" python3 - "$1" "$2" <<'PYCHK'
import json, os, sys
ev, kind = sys.argv[1:3]
d = json.loads(os.environ["HOOK_OUT"])
assert list(d) == ["hookSpecificOutput"], d
h = d["hookSpecificOutput"]
assert h["hookEventName"] == ev, h
ac = h.get("additionalContext", "")
assert "根拠モデルと異なるため、案内した手順でしきい値を再検証する必要がある" in ac, ac
assert "次の return に、再検証が要る旨" in ac and "要求モデル" in ac and "対象指標" in ac, ac
assert "token-thresholds.md" in ac and "cache-installed" in ac, ac
for key in ("decision", "continue", "systemMessage"):
    assert key not in d and key not in h, d
if kind == "notice":
    assert "permissionDecision" not in h and "permissionDecisionReason" not in h, h
    assert set(h) == {"hookEventName", "additionalContext"}, h
    for bad in ("締め", "commit", "return せよ", "return の 1 行目"):
        assert bad not in ac, (bad, ac)
elif kind == "notify":
    assert "permissionDecision" not in h, h
    assert ac.startswith("[dev-workflow 途中計測]") and "return の 1 行目" in ac, ac
    assert "\n\n[dev-workflow 再検証通知]" in ac, ac
elif kind == "deny":
    assert h["permissionDecision"] == "deny", h
    assert h["permissionDecisionReason"].startswith("[dev-workflow 強制停止]"), h
    assert "再検証" not in h["permissionDecisionReason"], h
PYCHK
}

threshold_hook() {
  payload "$1" "$AGENT_ID" "${2:-Edit}" > "$WORK/payload.json"
  "$SCRIPT" < "$WORK/payload.json"
}

@test "thresholds: last usage selects bundled model row and exact boundaries" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  local f="$SUBAGENTS/agent-${AGENT_ID}.jsonl" ctx
  for ctx in 100 101 200 201; do
    threshold_record "$f" '"claude-sonnet-5-5"' 350
    threshold_record "$f" '"claude-opus-5-5"' "$ctx" append
    run --separate-stderr threshold_hook PostToolUse
    [ "$status" -eq 0 ]
    [ -z "$stderr" ]
    if [ "$ctx" -gt 100 ]; then [[ "$output" == *additionalContext* ]] || return 1; else [ -z "$output" ]; fi
    run --separate-stderr threshold_hook PreToolUse
    [ "$status" -eq 0 ]
    if [ "$ctx" -gt 200 ]; then [[ "$output" == *'"deny"'* ]] || return 1; else [ -z "$output" ]; fi
  done
  threshold_record "$f" '"claude-sonnet-5-5"' 201
  run --separate-stderr threshold_hook PostToolUse
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "thresholds: missing and unknown models never borrow another record or environment" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  export AGENT_MODEL=claude-opus-5-5 ANTHROPIC_MODEL=claude-opus-5-5
  local f="$SUBAGENTS/agent-${AGENT_ID}.jsonl" model
  printf '{"type":"assistant","message":{"model":"claude-opus-5-5"}}\n' > "$TRANSCRIPT_PATH"
  for model in missing null 42 '[]' '""' '"   "' '"new-model"' '"opus"' '"sonnet"' '" claude-opus-5-5 "'; do
    threshold_record "$f" '"claude-opus-5-5"' 201
    threshold_record "$f" "$model" 499 append
    run --separate-stderr threshold_hook PostToolUse
    [ "$status" -eq 0 ]
    assert_hook_json PostToolUse notice
    assert_context_diagnostics
    [[ "$stderr" == *context_hard_cap* ]] || return 1
  done
}

@test "thresholds: unknown model warns on every call within cap, notify and deny with overrides" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  local ctx event repeat
  for ctx in 499 501 601; do
    threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' "$ctx"
    for event in PostToolUse PreToolUse; do
      for repeat in 1 2; do
        run --separate-stderr threshold_hook "$event"
        [ "$status" -eq 0 ]
        assert_context_diagnostics
        if [ "$event" = PostToolUse ] && [ "$ctx" -gt 500 ]; then
          assert_hook_json PostToolUse notify
        elif [ "$event" = PreToolUse ] && [ "$ctx" -gt 600 ]; then
          assert_hook_json PreToolUse deny
        else
          assert_hook_json "$event" notice
        fi
      done
    done
  done
  export DEV_WORKFLOW_CONTEXT_CAP=700 DEV_WORKFLOW_CONTEXT_HARD_CAP=800
  run --separate-stderr threshold_hook PostToolUse
  assert_hook_json PostToolUse notice
  assert_context_diagnostics
  [ -z "$(find "$WORK" -name '*state*' -o -name '*notified*')" ]
}

@test "thresholds: hook whitespace overrides unrelated env and reversed ordering" {
  threshold_plugin
  local value event
  export DEV_WORKFLOW_PR_TOKEN_CAP=bad
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"claude-opus-5-5"' 201
  for value in '' '  ' ' 100 '; do
    export DEV_WORKFLOW_CONTEXT_CAP="$value" DEV_WORKFLOW_CONTEXT_HARD_CAP=' 200 '
    run --separate-stderr threshold_hook PreToolUse
    [[ "$output" == *'"deny"'* ]] || return 1
    [ -z "$stderr" ]
  done
  for value in 99 100; do
    export DEV_WORKFLOW_CONTEXT_CAP=100 DEV_WORKFLOW_CONTEXT_HARD_CAP="$value"
    run --separate-stderr threshold_hook PreToolUse
    [ -z "$output" ]
    run --separate-stderr threshold_hook PostToolUse
    [[ "$output" == *additionalContext* ]] || return 1
  done
}

@test "thresholds: zero or invalid hook overrides fail open with a reason for both events" {
  threshold_plugin
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"claude-opus-5-5"' 999
  local pair event value
  for pair in '0 200' '100 0' '0 0'; do
    read -r DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP <<< "$pair"
    export DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
    for event in PostToolUse PreToolUse; do
      run --separate-stderr threshold_hook "$event"
      told invalid_hook_threshold
    done
  done
  for value in abc -1 1.5 １２; do
    for pair in cap hard; do
      export DEV_WORKFLOW_CONTEXT_CAP=100 DEV_WORKFLOW_CONTEXT_HARD_CAP=200
      if [ "$pair" = cap ]; then export DEV_WORKFLOW_CONTEXT_CAP="$value"; else export DEV_WORKFLOW_CONTEXT_HARD_CAP="$value"; fi
      for event in PostToolUse PreToolUse; do
        run --separate-stderr threshold_hook "$event"
        told invalid_override
      done
    done
  done
}

@test "thresholds: known model evidence mismatch warns only about used metrics" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  python3 - "$TABLE" <<'PYFIX'
import json,sys
p=sys.argv[1]; d=json.load(open(p))
for record in d['models']['claude-opus-5-5'].values(): record['decided_models']=['other-model']
with open(p,'w') as f: json.dump(d,f)
PYFIX
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"claude-opus-5-5"' 100
  run --separate-stderr threshold_hook PostToolUse
  [ "$status" -eq 0 ]
  assert_hook_json PostToolUse notice
  [[ "$output" == *other-model*context_cap* ]] || return 1
  [[ "$stderr" == *revalidation_required*other-model*context_cap*"$GUIDE"* ]] || return 1
  [[ "$stderr" == *context_hard_cap* ]] || return 1
  [[ "$stderr" != *unknown_model* ]] || return 1
  [[ "$stderr" != *pr_token_cap* ]] || return 1
}

@test "thresholds: broken table or missing resolver fails open even with both overrides" {
  threshold_plugin
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"claude-opus-5-5"' 999999
  cp "$TABLE" "$WORK/table-backup.json"
  local kind event
  for kind in malformed schema missing resolver; do
    cp "$WORK/table-backup.json" "$TABLE"
    case "$kind" in
      malformed) printf '{' > "$TABLE" ;;
      schema) printf '{}' > "$TABLE" ;;
      missing) rm "$TABLE" ;;
      resolver) rm "$WORK/cache-installed/scripts/token_thresholds.py" ;;
    esac
    for event in PostToolUse PreToolUse; do
      run --separate-stderr threshold_hook "$event"
      if [ "$kind" = resolver ]; then told resolver_unavailable; else told invalid_table; fi
    done
  done
}

@test "thresholds: hook keeps its tail usage rule for API errors and uses real script location" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  local f="$SUBAGENTS/agent-${AGENT_ID}.jsonl"
  threshold_record "$f" '"claude-opus-5-5"' 201
  printf '%s\n' '{"type":"assistant","isApiErrorMessage":true,"message":{"model":"new-model","usage":{"input_tokens":0}}}' >> "$f"
  ln -s "$SCRIPT" "$WORK/hook-link"
  SCRIPT="$WORK/hook-link"
  run --separate-stderr threshold_hook PostToolUse
  [ "$status" -eq 0 ]
  assert_hook_json PostToolUse notice
  assert_context_diagnostics
}

@test "notice: a known model within the evidence stays silent on both streams for both events" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"claude-opus-5-5"' 50
  local event
  for event in PostToolUse PreToolUse; do
    run --separate-stderr threshold_hook "$event"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ -z "$stderr" ]
  done
}

@test "notice: unknown and evidence-mismatch models get a notice-only JSON within the cap for both events" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  local f="$SUBAGENTS/agent-${AGENT_ID}.jsonl" event kind
  for kind in unknown mismatch; do
    if [ "$kind" = unknown ]; then
      threshold_record "$f" '"new-model"' 50
    else
      python3 - "$TABLE" <<'PYFIX'
import json,sys
p=sys.argv[1]; d=json.load(open(p))
for record in d['models']['claude-opus-5-5'].values(): record['decided_models']=['other-model']
with open(p,'w') as f: json.dump(d,f)
PYFIX
      threshold_record "$f" '"claude-opus-5-5"' 50
    fi
    for event in PostToolUse PreToolUse; do
      run --separate-stderr threshold_hook "$event" Read
      [ "$status" -eq 0 ]
      assert_hook_json "$event" notice
      [[ "$stderr" == *revalidation_required* ]] || return 1
    done
  done
}

@test "notice: the notice tells the recipient what to do and what not to do" {
  threshold_plugin
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 50
  run --separate-stderr threshold_hook PostToolUse
  local ac
  ac="$(echo "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])')"
  [[ "$ac" == *"この通知だけを理由に今の作業を止めない"* ]] || return 1
  [[ "$ac" == *"自分で再検証も始めない"* ]] || return 1
  [[ "$ac" == *"次の return に、再検証が要る旨（要求モデル・根拠モデル・対象指標）を書く"* ]] || return 1
  [[ "$ac" == *"new-model"* ]] || return 1
}

@test "notice: over the cap the existing notification is kept and the notice is a separate paragraph" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 501
  run --separate-stderr threshold_hook PostToolUse
  assert_hook_json PostToolUse notify
  local plain
  plain="$(echo "$output" | python3 -c '
import json,sys
ac=json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"]
print(ac.split("\n\n[dev-workflow 再検証通知]")[0])')"
  [[ "$plain" == *"501 tokens"*"DEV_WORKFLOW_CONTEXT_CAP=500"*"今の工程を締め"* ]] || return 1
  [[ "$plain" != *再検証* ]] || return 1
}

@test "notice: over the hard cap the deny reason is unchanged and additionalContext is added to the same output" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  local tool
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 601
  for tool in Edit Bash; do
    run --separate-stderr threshold_hook PreToolUse "$tool"
    [ "$status" -eq 0 ]
    assert_hook_json PreToolUse deny
  done
  # 再検証通知の無い既知モデルでは理由が同じで additionalContext が無い
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"claude-opus-5-5"' 601
  run --separate-stderr threshold_hook PreToolUse Edit
  [[ "$output" == *'"deny"'* ]] || return 1
  [[ "$output" != *additionalContext* ]] || return 1
}

@test "notice: read-only tools and cap-to-hard edits are not denied, and hard <= cap only carries the notice" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  local tool
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 601
  for tool in Read Grep Glob; do
    run --separate-stderr threshold_hook PreToolUse "$tool"
    assert_hook_json PreToolUse notice
  done
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 550
  for tool in Edit Bash; do
    run --separate-stderr threshold_hook PreToolUse "$tool"
    assert_hook_json PreToolUse notice
  done
  export DEV_WORKFLOW_CONTEXT_CAP=100 DEV_WORKFLOW_CONTEXT_HARD_CAP=100
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 9999
  for tool in Edit Bash Write; do
    run --separate-stderr threshold_hook PreToolUse "$tool"
    assert_hook_json PreToolUse notice
  done
  run --separate-stderr threshold_hook PostToolUse Read
  assert_hook_json PostToolUse notify
}

@test "notice: the override does not remove the notice and repeated calls repeat it" {
  threshold_plugin
  export DEV_WORKFLOW_CONTEXT_CAP=900 DEV_WORKFLOW_CONTEXT_HARD_CAP=950
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 50
  local n
  for n in 1 2 3; do
    run --separate-stderr threshold_hook PostToolUse
    assert_hook_json PostToolUse notice
  done
}

@test "notice: silent paths stay silent on stdout (off, no transcript, invalid thresholds, main thread)" {
  threshold_plugin
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 50
  run --separate-stderr env DEV_WORKFLOW_CONTEXT_TRIPWIRE=off "$SCRIPT" < <(payload PostToolUse "$AGENT_ID" Read)
  [ -z "$output" ]
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "" Read)'"
  [ -z "$output" ]
  rm "$SUBAGENTS/agent-${AGENT_ID}.jsonl"
  run --separate-stderr threshold_hook PostToolUse
  [ -z "$output" ]
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 50
  export DEV_WORKFLOW_CONTEXT_CAP=0
  run --separate-stderr threshold_hook PostToolUse
  [ -z "$output" ]
  [[ "$stderr" == *invalid_hook_threshold* ]] || return 1
  [[ "$stderr" == *revalidation_required* ]] || return 1
}

# ロード可能な一時の共通処理モジュール。$1 に応じて API を壊す。
broken_resolver() {
  local kind="$1" dest="$WORK/cache-installed/scripts/token_thresholds.py"
  case "$kind" in
    missing_function) printf 'GUIDE = "x"\n' > "$dest" ;;
    not_callable) printf 'resolve_thresholds = 42\n' > "$dest" ;;
    raises) printf 'def resolve_thresholds(model, env):\n    raise RuntimeError("boom-cause")\n' > "$dest" ;;
    missing_key) printf 'def resolve_thresholds(model, env):\n    return {"diagnostics": [{"code": "unknown_model", "message": "unknown_model: LEAK"}], "thresholds": {"context_cap": {"value": 1}}}\n' > "$dest" ;;
  esac
}

@test "resolver API: missing, non-callable, raising or key-less resolvers fail open for both events" {
  threshold_plugin
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"claude-opus-5-5"' 999999
  local kind event
  for kind in missing_function not_callable raises missing_key; do
    broken_resolver "$kind"
    for event in PostToolUse PreToolUse; do
      run --separate-stderr threshold_hook "$event"
      told resolver_unavailable
      [[ "$stderr" != *Traceback* ]] || return 1
      [[ "$stderr" != *LEAK* ]] || return 1
      [[ "$stderr" != *revalidation_required* ]] || return 1
      [ "$(printf '%s\n' "$stderr" | wc -l)" -eq 1 ]
    done
  done
  broken_resolver raises
  run --separate-stderr threshold_hook PostToolUse
  [[ "$stderr" == *boom-cause* ]] || return 1
}

# Independent role sessions use precisely their own log, with the shared measurement and thresholds.
role_context() {
  make_transcript "$PARENT_DIR" "${SESS}.jsonl" "$@" >/dev/null
}
role_run() {
  local body
  body="$(payload "$1" "" "$2" "${3-}")"
  run --separate-stderr env DEVELOP_ROLE=worker "$SCRIPT" <<<"$body"
}
role_hook() {
  role_run "$@"
  [ "$status" -eq 0 ]
}
@test "role: inherited main marker selects own latest usage, never a sibling" {
  role_context "999999,0,0" "500,100000,100000"
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "1,0,0" >/dev/null
  local body
  body="$(payload PostToolUse '' Read | python3 -c 'import json,sys; d=json.load(sys.stdin); d["agent_transcript_path"]=sys.argv[1]; print(json.dumps(d))' "$SUBAGENTS/agent-${AGENT_ID}.jsonl")"
  run --separate-stderr env DEVELOP_ROLE=worker "$SCRIPT" <<<"$body"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); h=d["hookSpecificOutput"]; assert h["hookEventName"]=="PostToolUse"; assert "200500 tokens" in h["additionalContext"]; assert "工程中断:" in h["additionalContext"]; assert "agent_id" not in d'
}
@test "role: cap and hard equality and strict overflow reuse both stages" {
  role_context "150000,0,0"
  role_hook PostToolUse Read
  [ -z "$output" ]
  role_context "150001,0,0"
  role_hook PostToolUse Read
  [[ "$output" == *途中計測* ]] || return 1
  role_context "220000,0,0"
  role_hook PreToolUse Edit
  [ -z "$output" ]
  role_context "220001,0,0"
  for tool in Edit Write NotebookEdit Bash; do
    role_hook PreToolUse "$tool" 'echo harmless'
    echo "$output" | python3 -c 'import json,sys; h=json.load(sys.stdin)["hookSpecificOutput"]; assert h["permissionDecision"]=="deny"; r=h["permissionDecisionReason"]; assert "/tmp/x" in r and "commit は本体" in r and "工程中断:" in r'
  done
  for cmd in 'git status' 'true' 'git add .'; do
    role_hook PreToolUse Bash "$cmd"
    [[ "$output" == *強制停止* ]] || return 1
  done
  for tool in Read Grep Glob; do
    role_hook PreToolUse "$tool"
    [ -z "$output" ]
  done
}
@test "role: missing own usage never falls back to subagent log" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "999999,0,0" >/dev/null
  role_hook PostToolUse Read
  [ -z "$output" ]
  rm -f "$TRANSCRIPT_PATH"
  role_run PostToolUse Read
  told 会話記録が見つからない
}
@test "role: off and invalid thresholds retain fail-open behavior" {
  role_context "999999,0,0"
  for mode in off invalid equal reversed; do
    case "$mode" in
      off) export DEV_WORKFLOW_CONTEXT_TRIPWIRE=off ;;
      invalid) unset DEV_WORKFLOW_CONTEXT_TRIPWIRE; export DEV_WORKFLOW_CONTEXT_CAP=bad ;;
      equal) export DEV_WORKFLOW_CONTEXT_CAP=220000 ;;
      reversed) export DEV_WORKFLOW_CONTEXT_CAP=220001 ;;
    esac
    role_run PreToolUse Bash true
    if [ "$mode" = invalid ]; then told invalid_override; continue; fi
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  run --separate-stderr env DEVELOP_ROLE=worker "$SCRIPT" <<<'broken'
  told 入力を読めない
}
@test "role: absent empty and payload-only markers leave main untouched" {
  role_context "999999,0,0"
  local body
  body="$(payload PreToolUse '' Bash 'DEVELOP_ROLE=worker true')"
  for mark in absent empty; do
    if [ "$mark" = absent ]; then unset DEVELOP_ROLE; else export DEVELOP_ROLE=; fi
    run --separate-stderr "$SCRIPT" <<<"$body"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}
@test "role: valid and Unicode-key subagents keep their log and identical output" {
  role_context "999999,0,0"
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "200000,0,0" >/dev/null
  payload PostToolUse "$AGENT_ID" Read > "$WORK/payload.json"
  local body expected
  body="$(escape_agent_id_key "$WORK/payload.json")"
  run --separate-stderr "$SCRIPT" <<<"$body"
  expected="$output"
  run --separate-stderr env DEVELOP_ROLE=anything "$SCRIPT" <<<"$body"
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
  [[ "$output" == *'200000 tokens'* ]] || return 1
}

@test "role: own model chooses shared thresholds and unknown model diagnostics" {
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  threshold_record "$TRANSCRIPT_PATH" '"claude-opus-5-5"' 201
  role_hook PreToolUse Edit
  [[ "$output" == *'"deny"'* ]] || return 1
  threshold_record "$TRANSCRIPT_PATH" '"claude-sonnet-5-5"' 201
  role_hook PostToolUse Read
  [ -z "$output" ]
  threshold_record "$TRANSCRIPT_PATH" '"new-model"' 601
  role_hook PreToolUse Edit
  assert_hook_json PreToolUse deny
  assert_context_diagnostics
}

# ---------- 上限超の通知が残りを見せる（#2078） ----------

# 上限超の通知の additionalContext を取り出す（PostToolUse は拒否しない）
notify_text() {
  echo "$output" | python3 -c 'import json,sys; h=json.load(sys.stdin)["hookSpecificOutput"]; assert "permissionDecision" not in h, h; print(h["additionalContext"])'
}

@test "remaining: between cap and hard the notification shows usage, cap, hard and the remaining tokens" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,160000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  local ac
  ac="$(notify_text)"
  [[ "$ac" == *"160000 tokens"* ]] || return 1
  [[ "$ac" == *"DEV_WORKFLOW_CONTEXT_CAP=150000"* ]] || return 1
  [[ "$ac" == *"DEV_WORKFLOW_CONTEXT_HARD_CAP=220000"* ]] || return 1
  [[ "$ac" == *"残り 60000 tokens"* ]] || return 1
  [[ "$ac" == *"今の工程を終えられるかを判断"* ]] || return 1
  [[ "$ac" == *"今の工程を締め"* ]] || return 1
  [[ "$ac" == *"工程完了:"*"工程中断:"*"pr-review-gate"* ]] || return 1
  [[ "$ac" != *拒否* ]] || return 1
  [ "$(printf '%s\n' "$ac" | wc -l)" -le 6 ]
}

@test "remaining: at exactly the hard cap the remaining is 0, no denial is announced and edits still pass" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,220000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  local ac
  ac="$(notify_text)"
  [[ "$ac" == *"残り 0 tokens"* ]] || return 1
  [[ "$ac" != *拒否* ]] || return 1
  for tool in Edit Bash; do
    run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" "$tool" "git status")'"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "remaining: above the hard cap the notification announces denial and PreToolUse still denies" {
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,220001" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  local ac
  ac="$(notify_text)"
  [[ "$ac" == *"残り 0 tokens"* ]] || return 1
  [[ "$ac" == *"拒否される"* ]] || return 1
  for tool in Edit Write NotebookEdit Bash; do
    run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" "$tool" "git status")'"
    [ "$status" -eq 0 ]
    echo "$output" | python3 -c 'import json,sys; h=json.load(sys.stdin)["hookSpecificOutput"]; assert h["permissionDecision"]=="deny"; r=h["permissionDecisionReason"]; assert r.startswith("[dev-workflow 強制停止]") and "220001 tokens" in r and "commit は本体" in r and "工程中断:" in r'
  done
}

@test "remaining: with hard <= cap the notification says the hard stop is off and shows no remaining or denial" {
  export DEV_WORKFLOW_CONTEXT_CAP=220000 DEV_WORKFLOW_CONTEXT_HARD_CAP=150000
  make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000" >/dev/null
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PostToolUse "$AGENT_ID" Read)'"
  [ "$status" -eq 0 ]
  local ac
  ac="$(notify_text)"
  [[ "$ac" == *"300000 tokens"* ]] || return 1
  [[ "$ac" == *"強制停止は働かない"* ]] || return 1
  [[ "$ac" != *"残り "[0-9]* ]] || return 1   # 残りのトークン数を出さない
  [[ "$ac" != *拒否* ]] || return 1
  [[ "$ac" == *"今の工程を締め"*"工程完了:"* ]] || return 1
  run --separate-stderr bash -c "'$SCRIPT' <<< '$(payload PreToolUse "$AGENT_ID" Edit)'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}


# ---------- 経過時間の通知（#2078） ----------
# 開始時刻はトランスクリプトの先頭のレコードの timestamp で差し替える（今の時刻を変える環境変数は足さない）。
# 区切りの記録は TMPDIR の下に置くので、テストごとに自分の一時ディレクトリへ向ける。

# 先頭に timestamp 付きの user レコードを置いたトランスクリプトを作る。
# $1=置き場 $2=ファイル名 $3=何秒前に起動したか（"none" なら timestamp なし、"bad" なら解釈できない値）
# $4..=各 assistant の (input,cache_create,cache_read)。省略すると usage の無いトランスクリプトになる
make_timed_transcript() {
  local dir="$1" fname="$2" ago="$3"; shift 3
  mkdir -p "$dir"
  local f="${dir}/${fname}"
  AGO="$ago" python3 - "$f" <<'PYT'
import datetime, json, os, sys
ago = os.environ["AGO"]
rec = {"type": "user", "isSidechain": True, "cwd": "/tmp/x", "message": {"role": "user", "content": "hi"}}
if ago == "bad":
    rec["timestamp"] = "not-a-time"
elif ago != "none":
    t = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(seconds=int(ago))
    rec["timestamp"] = t.strftime("%Y-%m-%dT%H:%M:%S.") + "%03dZ" % (t.microsecond // 1000)
with open(sys.argv[1], "w") as fh:
    fh.write(json.dumps(rec) + "\n")
PYT
  local triple i c r
  for triple in "$@"; do
    IFS=, read -r i c r <<<"$triple"
    printf '{"type":"assistant","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":10}}}\n' "$i" "$c" "$r" >> "$f"
  done
  echo "$f"
}

# 区切りの記録のパス（セッションと agent ごと）
elapsed_state() {
  echo "$TMPDIR/dev-workflow-context-tripwire/elapsed-${SESS}-${1:-$AGENT_ID}.json"
}

elapsed_run() {
  payload "$1" "$AGENT_ID" "${2:-Read}" "${3-}" > "$WORK/payload.json"
  run --separate-stderr "$SCRIPT" < "$WORK/payload.json"
}
elapsed_hook() {
  elapsed_run "$@"
  [ "$status" -eq 0 ]
}

# stdout が経過時間の通知だけを持つ単一 JSON であることを確かめ、分数を $1 と照合する。
# $2=systemMessage の知らせが含む語（省略時は、知らせが無いことを確かめる）
assert_elapsed_only() {
  HOOK_OUT="$output" python3 - "$1" <<'PYC'
import json, os, sys
d = json.loads(os.environ["HOOK_OUT"])
d.pop("systemMessage", None)                 # 知らせは下の noticed が見る
assert list(d) == ["hookSpecificOutput"], d
h = d["hookSpecificOutput"]
assert set(h) == {"hookEventName", "additionalContext"}, h
assert h["hookEventName"] == "PostToolUse", h
ac = h["additionalContext"]
assert ac.startswith("[dev-workflow 経過時間]"), ac
assert "最初の起動" in ac and "UTC" in ac, ac
assert f"から {sys.argv[1]} 分" in ac, ac
assert "残りの作業をこの進み方で終えられるかを見て進め方を決める。この通知だけを理由に今の作業を止めない" in ac, ac
assert len(ac.splitlines()) <= 2, ac
for bad in ("途中計測", "再検証", "拒否", "return"):
    assert bad not in ac, (bad, ac)
PYC
  if [ -n "${2-}" ]; then noticed "$2"; else [[ "$output" != *systemMessage* ]] || return 1; fi
}

setup_elapsed() {
  export TMPDIR="$WORK/tmp"
  mkdir -p "$TMPDIR"
}

@test "elapsed: the first PostToolUse after 10 minutes shows the elapsed minutes once and records the slot" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  [ ! -e "$(elapsed_state)" ]
  elapsed_hook PostToolUse
  assert_elapsed_only 25
  [ -f "$(elapsed_state)" ]
  # 同じ区切りの中では黙る（上限以内・再検証なしなので stdout は空）
  elapsed_hook PostToolUse
  [ -z "$output" ]
}

@test "elapsed: crossing the next slot shows it again, and several slots at once show only the current minutes" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  elapsed_hook PostToolUse
  assert_elapsed_only 25
  # 同じ起動のまま時間が進んだことを、記録の区切りを 1 に戻して表す（25 分は区切り 2）
  python3 - "$(elapsed_state)" <<'PYS'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["slot"] = 1; json.dump(d, open(p, "w"))
PYS
  elapsed_hook PostToolUse
  assert_elapsed_only 25
  elapsed_hook PostToolUse
  [ -z "$output" ]
  # 45 分（区切り 4）で記録が区切り 2 なら、2 つの区切りをまたいでも 1 回だけ出す
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 2730 "1000,0,0" >/dev/null
  python3 - "$(elapsed_state)" "$SUBAGENTS/agent-${AGENT_ID}.jsonl" <<'PYS'
import json, sys
p, t = sys.argv[1:3]
start = json.loads(open(t).readline())["timestamp"]
json.dump({"start": start, "slot": 2}, open(p, "w"))
PYS
  elapsed_hook PostToolUse
  assert_elapsed_only 45
  elapsed_hook PostToolUse
  [ -z "$output" ]
}

@test "elapsed: under 10 minutes nothing is shown" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 570 "1000,0,0" >/dev/null
  elapsed_hook PostToolUse
  [ -z "$output" ]
  [ ! -e "$(elapsed_state)" ]
}

@test "elapsed: the elapsed notice never denies and is not shown on PreToolUse" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  elapsed_hook PreToolUse Edit
  [ -z "$output" ]
  elapsed_hook PreToolUse Bash "git status"
  [ -z "$output" ]
  [ ! -e "$(elapsed_state)" ]
  elapsed_hook PostToolUse Write
  assert_elapsed_only 25
  [[ "$output" != *permissionDecision* ]] || return 1
}

@test "elapsed: shown even when the transcript has no usage" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 >/dev/null
  elapsed_hook PostToolUse
  assert_elapsed_only 25
}

@test "elapsed: shown even when the thresholds cannot be resolved, with the reason in systemMessage" {
  setup_elapsed
  local mode
  for mode in bad zero; do
    rm -rf "$TMPDIR/dev-workflow-context-tripwire"
    case "$mode" in
      bad) export DEV_WORKFLOW_CONTEXT_CAP=bad ;;
      zero) export DEV_WORKFLOW_CONTEXT_CAP=0 ;;
    esac
    make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "0,0,300000" >/dev/null
    elapsed_hook PostToolUse
    assert_elapsed_only 25 コンテキストの上限の判定
  done
}

@test "elapsed: shown even when the resolver cannot be loaded" {
  setup_elapsed
  threshold_plugin
  rm -f "$WORK/cache-installed/scripts/token_thresholds.py"
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "0,0,300000" >/dev/null
  elapsed_hook PostToolUse
  assert_elapsed_only 25 resolver_unavailable
}

@test "elapsed: shown even when measuring the usage raises, with the reason in systemMessage" {
  setup_elapsed
  local usage f
  for usage in 1e400 NaN; do
    rm -rf "$TMPDIR/dev-workflow-context-tripwire"
    f="$(make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530)"
    printf '{"type":"assistant","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":%s}}}\n' "$usage" >> "$f"
    elapsed_hook PostToolUse
    assert_elapsed_only 25 途中で落ちた
  done
}

@test "elapsed: an existing slot record that cannot be read or parsed suppresses the notice and is not overwritten" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  mkdir -p "$(dirname "$(elapsed_state)")"
  printf 'garbage' > "$(elapsed_state)"
  elapsed_run PostToolUse
  told 経過時間の通知
  [ "$(cat "$(elapsed_state)")" = garbage ]
  rm -f "$(elapsed_state)"
  mkdir -p "$(elapsed_state)"          # 読めない（ディレクトリ）
  elapsed_run PostToolUse
  told 経過時間の通知
}

@test "elapsed: a slot record that cannot be written suppresses the notice" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  printf 'x' > "$TMPDIR/dev-workflow-context-tripwire"   # 置き場がファイルで塞がれている
  elapsed_run PostToolUse
  told 経過時間の通知
}

@test "elapsed: missing, unparsable or future timestamps show nothing and keep the other judgments" {
  setup_elapsed
  local ago
  for ago in none bad -600; do
    make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "$ago" "1000,0,0" >/dev/null
    elapsed_hook PostToolUse
    [ -z "$output" ]
    make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "$ago" "0,0,300000" >/dev/null
    elapsed_hook PostToolUse
    local ac
    ac="$(notify_text)"
    [[ "$ac" == "[dev-workflow 途中計測]"* ]] || return 1
    [[ "$ac" != *経過時間* ]] || return 1
    elapsed_hook PreToolUse Edit
    [[ "$output" == *'"deny"'* ]] || return 1
  done
  [ ! -e "$(elapsed_state)" ]
}

@test "elapsed: with the cap notice and the revalidation notice the paragraphs are ordered cap, elapsed, revalidation" {
  setup_elapsed
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  local f="$SUBAGENTS/agent-${AGENT_ID}.jsonl"
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 >/dev/null
  threshold_record "$f" '"new-model"' 501 append
  elapsed_hook PostToolUse
  local without
  python3 - "$output" <<'PYO'
import json, sys
ac = json.loads(sys.argv[1])["hookSpecificOutput"]["additionalContext"]
parts = ac.split("\n\n")
assert parts[0].startswith("[dev-workflow 途中計測]"), parts
assert parts[1].startswith("[dev-workflow 経過時間]") and "から 25 分" in parts[1], parts
assert parts[2].startswith("[dev-workflow 再検証通知]"), parts
PYO
  # 経過時間の通知が無い場合と、上限超の通知・再検証通知の本文が同じ
  without="$(python3 -c 'import json,sys; ac=json.loads(sys.argv[1])["hookSpecificOutput"]["additionalContext"]; p=ac.split("\n\n"); print(p[0]+"\n\n"+"\n\n".join(p[2:]))' "$output")"
  threshold_record "$f" '"new-model"' 501
  elapsed_hook PostToolUse
  local plain
  plain="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["hookSpecificOutput"]["additionalContext"])' "$output")"
  [ "$without" = "$plain" ]
}

@test "elapsed: a role session (DEVELOP_ROLE) gets the notice from its own transcript" {
  setup_elapsed
  make_timed_transcript "$PARENT_DIR" "${SESS}.jsonl" 1530 "1000,0,0" >/dev/null
  local body
  body="$(payload PostToolUse '' Read)"
  run --separate-stderr env DEVELOP_ROLE=worker "$SCRIPT" <<<"$body"
  [ "$status" -eq 0 ]
  assert_elapsed_only 25
  [ -f "$(elapsed_state role)" ]
}

@test "elapsed: the main thread gets nothing even with a timestamped transcript" {
  setup_elapsed
  make_timed_transcript "$PARENT_DIR" "${SESS}.jsonl" 1530 "1000,0,0" >/dev/null
  run --separate-stderr "$SCRIPT" <<<"$(payload PostToolUse '' Read)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$TMPDIR/dev-workflow-context-tripwire" ]
}

# ---------- 経過時間の通知の直し（#2078 ゲート 1 周目の F2〜F6） ----------

# 先頭のレコードを任意の timestamp と本文の長さで置く: $1=timestamp $2=本文のバイト数 $3..=assistant の (input,cache_create,cache_read)
make_raw_timed_transcript() {
  local ts="$1" pad="$2"; shift 2
  mkdir -p "$SUBAGENTS"
  local f="$SUBAGENTS/agent-${AGENT_ID}.jsonl"
  TS="$ts" PAD="$pad" python3 - "$f" <<'PYR'
import json, os, sys
rec = {"timestamp": os.environ["TS"], "type": "user", "isSidechain": True, "cwd": "/tmp/x",
       "message": {"role": "user", "content": "x" * int(os.environ["PAD"])}}
with open(sys.argv[1], "w") as fh:
    fh.write(json.dumps(rec) + "\n")
PYR
  local triple i c r
  for triple in "$@"; do
    IFS=, read -r i c r <<<"$triple"
    printf '{"type":"assistant","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":10}}}\n' "$i" "$c" "$r" >> "$f"
  done
}

ago_ts() {
  python3 -c 'import datetime,sys; t=datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(seconds=int(sys.argv[1])); print(t.strftime("%Y-%m-%dT%H:%M:%S.000Z"))' "$1"
}

@test "elapsed fix: two PostToolUse calls racing on the same slot show the notice only once" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  # 記録の置き換え（os.replace）の直前で 1.5 秒止まる python3 を PATH の先に置き、2 つの呼び出しの読みと書きを重ねる
  mkdir -p "$WORK/shim"
  local real_py; real_py="$(command -v python3)"
  cat > "$WORK/shim/python3" <<SHIM
#!/usr/bin/env bash
if [ "\$1" = "-I" ] && [ "\$2" = "-c" ]; then
  src="\$3"; shift 3
  exec "$real_py" -I -c "import sys, time
def _slow(ev, args):
    if ev == 'os.rename':
        time.sleep(1.5)
sys.addaudithook(_slow)
\$src" "\$@"
fi
exec "$real_py" "\$@"
SHIM
  chmod +x "$WORK/shim/python3"
  payload PostToolUse "$AGENT_ID" Read > "$WORK/payload.json"
  PATH="$WORK/shim:$PATH" "$SCRIPT" < "$WORK/payload.json" > "$WORK/out1" 2>/dev/null &
  local p1=$!
  PATH="$WORK/shim:$PATH" "$SCRIPT" < "$WORK/payload.json" > "$WORK/out2" 2>/dev/null &
  local p2=$!
  wait "$p1"; wait "$p2"
  local shown=0 o
  for o in "$WORK/out1" "$WORK/out2"; do
    grep -q '経過時間' "$o" && shown=$((shown + 1))
  done
  [ "$shown" -eq 1 ]
}

@test "elapsed fix: a slot record without a valid start or a positive integer slot suppresses the notice and is kept" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  mkdir -p "$(dirname "$(elapsed_state)")"
  local rec
  for rec in '{}' '{"slot": 1}' '{"start": 123, "slot": 1}' '{"start": "not-a-time", "slot": 1}' \
             '{"start": "2026-01-01T00:00:00Z"}' '{"start": "2026-01-01T00:00:00Z", "slot": 0}' \
             '{"start": "2026-01-01T00:00:00Z", "slot": true}' '{"start": "2026-01-01T00:00:00Z", "slot": "1"}'; do
    printf '%s' "$rec" > "$(elapsed_state)"
    elapsed_run PostToolUse
    told 経過時間の通知 || { echo "$rec"; return 1; }
    [ "$(cat "$(elapsed_state)")" = "$rec" ] || { echo "overwritten: $rec"; return 1; }
  done
}

@test "elapsed fix: a start time that cannot be converted to UTC drops only the elapsed notice" {
  setup_elapsed
  make_raw_timed_transcript "0001-01-01T00:00:00+01:00" 2 "0,0,160000"
  elapsed_hook PostToolUse
  local ac
  ac="$(notify_text)"
  [[ "$ac" == "[dev-workflow 途中計測]"* ]] || return 1
  [[ "$ac" != *経過時間* ]] || return 1
  [ ! -e "$(elapsed_state)" ]
}

@test "elapsed fix: a first record larger than 1 MiB still gives its timestamp" {
  setup_elapsed
  make_raw_timed_transcript "$(ago_ts 1530)" $((1024 * 1024 + 4096)) "1000,0,0"
  elapsed_hook PostToolUse
  assert_elapsed_only 25
}

@test "elapsed fix: an unusable TMPDIR skips the notice instead of falling back to another temp dir" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  mkdir -p "$WORK/temp"
  payload PostToolUse "$AGENT_ID" Read > "$WORK/payload.json"
  run --separate-stderr env TMPDIR="$WORK/missing" TEMP="$WORK/temp" TMP="$WORK/temp" "$SCRIPT" < "$WORK/payload.json"
  told 経過時間の通知
  [ ! -e "$WORK/missing" ]
  [ -z "$(ls -A "$WORK/temp")" ]
}

@test "elapsed fix: a held lock skips only the elapsed notice without waiting, and other judgments stay" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "0,0,300000" >/dev/null
  mkdir -p "$(dirname "$(elapsed_state)")"
  # 別のプロセスがロックを握ったまま 30 秒止まる
  python3 - "$(elapsed_state).lock" "$WORK/locked" <<'PYL' &
import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT, 0o600)
fcntl.flock(fd, fcntl.LOCK_EX)
open(sys.argv[2], "w").close()
time.sleep(30)
PYL
  local holder=$!
  local i=0
  while [ ! -e "$WORK/locked" ] && [ $i -lt 100 ]; do sleep 0.05; i=$((i + 1)); done
  local t0=$SECONDS
  elapsed_hook PostToolUse
  [[ "$output$stderr" != *効いていない* ]] || { kill "$holder"; return 1; }   # 並んだ呼び出しは正常な動き
  local ac
  ac="$(notify_text)"
  [[ "$ac" == "[dev-workflow 途中計測]"* ]] || { kill "$holder"; return 1; }
  [[ "$ac" != *経過時間* ]] || { kill "$holder"; return 1; }
  elapsed_hook PreToolUse Edit
  [[ "$output" == *'"deny"'* ]] || { kill "$holder"; return 1; }
  [ $((SECONDS - t0)) -lt 10 ] || { kill "$holder"; return 1; }
  [ ! -e "$(elapsed_state)" ] || { kill "$holder"; return 1; }
  kill "$holder"; wait "$holder" 2>/dev/null || true
}

@test "elapsed fix: a symlinked lock file or state directory skips the notice and touches nothing behind it" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  mkdir -p "$(dirname "$(elapsed_state)")"
  : > "$WORK/victim"
  ln -s "$WORK/victim" "$(elapsed_state).lock"
  elapsed_run PostToolUse
  told 経過時間の通知
  [ ! -e "$(elapsed_state)" ]
  rm -rf "$TMPDIR/dev-workflow-context-tripwire"
  mkdir -p "$WORK/elsewhere"
  ln -s "$WORK/elsewhere" "$TMPDIR/dev-workflow-context-tripwire"
  elapsed_run PostToolUse
  told 経過時間の通知
  [ -z "$(ls -A "$WORK/elsewhere")" ]
}

@test "elapsed fix: a slot record that is not a regular file is not a first time and is kept" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  mkdir -p "$(dirname "$(elapsed_state)")"
  printf '{"start": "2026-01-01T00:00:00Z", "slot": 1}' > "$WORK/record"
  local to
  # 切れたリンクと、中身を読めるリンク
  for to in "$WORK/nowhere" "$WORK/record"; do
    ln -s "$to" "$(elapsed_state)"
    elapsed_run PostToolUse
    told 経過時間の通知 || { echo "$to"; return 1; }
    [ "$(readlink "$(elapsed_state)")" = "$to" ]
    rm "$(elapsed_state)"
  done
  [ ! -e "$WORK/nowhere" ]
  mkfifo "$(elapsed_state)"               # 開くと書き手を待ち続ける
  elapsed_run PostToolUse
  told 経過時間の通知
  [ -p "$(elapsed_state)" ]
}

@test "elapsed fix: the state directory is created private to the owner" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "1000,0,0" >/dev/null
  elapsed_hook PostToolUse
  assert_elapsed_only 25
  [ "$(python3 -c 'import os,stat,sys; print(oct(stat.S_IMODE(os.lstat(sys.argv[1]).st_mode)))' "$TMPDIR/dev-workflow-context-tripwire")" = 0o700 ]
}

# ---------- 経過時間の通知の直し（#2078 ゲート 2 周目の F1・F3・F6。場合分けの全域） ----------

@test "elapsed axis F1: every PostToolUse condition carries the elapsed notice, PreToolUse and off never do" {
  setup_elapsed
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  local f="$SUBAGENTS/agent-${AGENT_ID}.jsonl" ac
  # 再検証通知のある閾値以内: 経過時間 → 再検証の順
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 >/dev/null
  threshold_record "$f" '"new-model"' 100 append
  elapsed_hook PostToolUse
  ac="$(notify_text)"
  python3 - "$ac" <<'PYO'
import sys
p = sys.argv[1].split("\n\n")
assert len(p) == 2, p
assert p[0].startswith("[dev-workflow 経過時間]") and "から 25 分" in p[0], p
assert p[1].startswith("[dev-workflow 再検証通知]"), p
PYO
  # 上限超だけ（再検証なし）: 上限超 → 経過時間
  rm -rf "$TMPDIR/dev-workflow-context-tripwire"
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 >/dev/null
  threshold_record "$f" '"claude-sonnet-5-5"' 350 append
  elapsed_hook PostToolUse
  ac="$(notify_text)"
  python3 - "$ac" <<'PYO'
import sys
p = sys.argv[1].split("\n\n")
assert len(p) == 2, p
assert p[0].startswith("[dev-workflow 途中計測]") and p[1].startswith("[dev-workflow 経過時間]"), p
PYO
  # 解決の失敗（壊れた表）・hard だけ 0: 経過時間の通知だけ
  local mode
  for mode in table hardzero; do
    rm -rf "$TMPDIR/dev-workflow-context-tripwire"
    cp "$TABLE" "$WORK/table.bak"
    case "$mode" in
      table) printf '{' > "$TABLE" ;;
      hardzero) export DEV_WORKFLOW_CONTEXT_HARD_CAP=0 ;;
    esac
    make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 >/dev/null
    threshold_record "$f" '"claude-sonnet-5-5"' 9999 append
    elapsed_hook PostToolUse
    assert_elapsed_only 25 コンテキストの上限の判定
    # PreToolUse は例外にしない（同じ条件で stdout 空）
    rm -rf "$TMPDIR/dev-workflow-context-tripwire"
    elapsed_run PreToolUse Edit
    told コンテキストの上限の判定 || { echo "$mode"; return 1; }
    cp "$WORK/table.bak" "$TABLE"
    unset DEV_WORKFLOW_CONTEXT_HARD_CAP
  done
  # usage が無いときの PreToolUse も空
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 >/dev/null
  elapsed_hook PreToolUse Edit
  [ -z "$output" ]
  # 全解除は例外にしない
  rm -rf "$TMPDIR/dev-workflow-context-tripwire"
  payload PostToolUse "$AGENT_ID" Read > "$WORK/payload.json"
  run --separate-stderr env DEV_WORKFLOW_CONTEXT_TRIPWIRE=off "$SCRIPT" < "$WORK/payload.json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$TMPDIR/dev-workflow-context-tripwire" ]
}

@test "elapsed axis F3: only a missing slot record is a first time; every other read result is checked and never overwritten" {
  setup_elapsed
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "0,0,160000" >/dev/null
  mkdir -p "$(dirname "$(elapsed_state)")"
  local rec ac
  # 読めた JSON の全型（オブジェクト以外）と、オブジェクトの start・slot の欠落・不正
  for rec in 'null' 'true' 'false' '0' '1' '1.5' '"x"' '[]' '[1]' \
             '{"start": null, "slot": 1}' '{"start": "2026-01-01T00:00:00", "slot": 1}' \
             '{"start": "2026-01-01T00:00:00Z", "slot": null}' '{"start": "2026-01-01T00:00:00Z", "slot": 1.5}' \
             '{"start": "2026-01-01T00:00:00Z", "slot": -1}' '{"start": "2026-01-01T00:00:00Z", "slot": [1]}'; do
    printf '%s' "$rec" > "$(elapsed_state)"
    elapsed_hook PostToolUse
    ac="$(notify_text)"
    [[ "$ac" == "[dev-workflow 途中計測]"* ]] || { echo "cap notice lost for $rec"; return 1; }
    [[ "$ac" != *経過時間* ]] || { echo "notice shown for $rec: $ac"; return 1; }
    noticed 経過時間の通知 || { echo "$rec"; return 1; }
    [ "$(cat "$(elapsed_state)")" = "$rec" ] || { echo "overwritten: $rec"; return 1; }
  done
  # 読取失敗（権限なし）
  printf '{"start": "2026-01-01T00:00:00Z", "slot": 1}' > "$(elapsed_state)"
  chmod 000 "$(elapsed_state)"
  elapsed_hook PostToolUse
  ac="$(notify_text)"
  chmod 600 "$(elapsed_state)"
  [[ "$ac" != *経過時間* ]] || return 1
  noticed 経過時間の通知 PermissionError
  [ "$(cat "$(elapsed_state)")" = '{"start": "2026-01-01T00:00:00Z", "slot": 1}' ]
  # 正常なオブジェクト（開始時刻が違う）: 比較に進み、初回として見せて記録を置き換える
  elapsed_hook PostToolUse
  ac="$(notify_text)"
  [[ "$ac" == *"[dev-workflow 経過時間]"* ]] || return 1
  python3 - "$(elapsed_state)" <<'PYS'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["slot"] == 2 and d["start"] != "2026-01-01T00:00:00Z", d
PYS
  # 正常なオブジェクト（同じ開始時刻・同じ区切り）: 黙る
  elapsed_hook PostToolUse
  ac="$(notify_text)"
  [[ "$ac" != *経過時間* ]] || return 1
  # ファイル欠損: 初回
  rm -f "$(elapsed_state)"
  elapsed_hook PostToolUse
  ac="$(notify_text)"
  [[ "$ac" == *"[dev-workflow 経過時間]"* ]] || return 1
}

@test "elapsed axis F6: only an unset TMPDIR picks the default temp dir; every unusable TMPDIR skips only the elapsed notice" {
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 "0,0,160000" >/dev/null
  mkdir -p "$WORK/temp" "$WORK/ro"
  : > "$WORK/plainfile"
  chmod 500 "$WORK/ro"
  payload PostToolUse "$AGENT_ID" Read > "$WORK/payload.json"
  local v ac
  for v in "" "$WORK/missing" "$WORK/plainfile" "$WORK/ro"; do
    run --separate-stderr env TMPDIR="$v" TEMP="$WORK/temp" TMP="$WORK/temp" "$SCRIPT" < "$WORK/payload.json"
    [ "$status" -eq 0 ]
    ac="$(notify_text)"
    [[ "$ac" == "[dev-workflow 途中計測]"* ]] || { echo "cap notice lost for TMPDIR='$v'"; return 1; }
    [[ "$ac" != *経過時間* ]] || { echo "notice shown for TMPDIR='$v'"; return 1; }
    noticed 経過時間の通知 || { echo "TMPDIR='$v'"; return 1; }
    [ -z "$(ls -A "$WORK/temp")" ] || { echo "fell back to TEMP for TMPDIR='$v'"; return 1; }
  done
  chmod 700 "$WORK/ro"
  [ -z "$(ls -A "$WORK/ro")" ]
  [ ! -e "$WORK/missing" ]
  # 書けるディレクトリ: そこに作る
  mkdir -p "$WORK/ok"
  run --separate-stderr env TMPDIR="$WORK/ok" TEMP="$WORK/temp" TMP="$WORK/temp" "$SCRIPT" < "$WORK/payload.json"
  ac="$(notify_text)"
  [[ "$ac" == *"[dev-workflow 経過時間]"* ]] || return 1
  [ -d "$WORK/ok/dev-workflow-context-tripwire" ]
  [ -z "$(ls -A "$WORK/temp")" ]
  # 未設定: 既定の一時領域（ここでは TEMP）を選ぶ
  run --separate-stderr env -u TMPDIR TEMP="$WORK/temp" TMP="$WORK/temp" "$SCRIPT" < "$WORK/payload.json"
  ac="$(notify_text)"
  [[ "$ac" == *"[dev-workflow 経過時間]"* ]] || return 1
  [ -d "$WORK/temp/dev-workflow-context-tripwire" ]
}

# ---------- 失敗の知らせ（references/hook-failure.md、issue #1641） ----------

# 任意の入力で 1 回動かす: $1=stdin
raw_hook() {
  printf '%s' "$1" > "$WORK/raw.json"
  run --separate-stderr "$SCRIPT" < "$WORK/raw.json"
}
quiet() { [ "$status" -eq 0 ] && [ -z "$output" ] && [ -z "$stderr" ]; }

@test "failure: a child or role payload that cannot be read tells, the main session stays silent" {
  local body v
  for body in '' 'not json' '[]' '{"session_id": "s"'; do
    raw_hook "$body"
    quiet
    DEVELOP_ROLE=worker raw_hook "$body"
    told 入力を読めない
  done
  raw_hook '["agent_id"]'
  told オブジェクトでない
  for v in '""' 7 null; do                    # agent_id の型違いだけなら、メインとして通す
    raw_hook "{\"agent_id\": ${v}, \"hook_event_name\": \"PostToolUse\"}"
    quiet
  done
  for v in '""' 7 null '"a/b"' '"."' '".."'; do
    raw_hook "{\"agent_id\": \"a1\", \"hook_event_name\": \"PreToolUse\", \"session_id\": ${v}, \"transcript_path\": \"/x/y.jsonl\"}"
    told session_id
  done
  for v in a/b . ..; do
    raw_hook "{\"agent_id\": \"${v}\", \"hook_event_name\": \"PreToolUse\", \"session_id\": \"s\", \"transcript_path\": \"/x/y.jsonl\"}"
    told agent_id
  done
  for v in '""' 7 null; do
    raw_hook "{\"agent_id\": \"a1\", \"hook_event_name\": \"PreToolUse\", \"session_id\": \"s\", \"transcript_path\": ${v}}"
    told transcript_path
  done
}

@test "failure: another event is out of scope even when the other fields are broken" {
  raw_hook '{"agent_id": "a1", "hook_event_name": "Stop", "session_id": 7}'
  quiet
  DEVELOP_ROLE=worker raw_hook '{"session_id": 7}'
  quiet
}

@test "failure: a transcript that cannot be opened tells for both events" {
  local f event
  f="$(make_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" "0,0,300000")"
  chmod 000 "$f"
  for event in PostToolUse PreToolUse; do
    elapsed_run "$event" Edit
    told 会話記録を開けない PermissionError
  done
  chmod 600 "$f"
}

@test "failure: an unexpected exception tells in one line" {
  raw_hook '{"agent_id": "a1", "hook_event_name": "PreToolUse", "session_id": "s", "transcript_path": "/x/y.jsonl", "cwd": 1'
  told 入力を読めない
  # 表のある場所を求める行より前の、部品に当たらない所で落とす（usage の無限大は整数にできない）
  mkdir -p "$SUBAGENTS"
  printf '{"type":"assistant","message":{"model":"m","usage":{"input_tokens":Infinity}}}\n' > "${SUBAGENTS}/agent-${AGENT_ID}.jsonl"
  elapsed_run PreToolUse Edit
  told 途中で落ちた OverflowError
  [ "$(wc -l <<<"$stderr" | tr -d ' ')" -eq 1 ]
}

@test "failure: a broken slot record is told together with whatever the call outputs" {
  setup_elapsed
  threshold_plugin
  unset DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP
  local f="$SUBAGENTS/agent-${AGENT_ID}.jsonl"
  mkdir -p "$(dirname "$(elapsed_state)")"
  printf 'garbage' > "$(elapsed_state)"
  # usage がまだ無い: しきい値の部品は確かめに行かないので、壊れていても知らせに入らない
  make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" 1530 >/dev/null
  mv "$TABLE" "$TABLE.saved"
  elapsed_run PostToolUse
  told 経過時間の通知
  [[ "$stderr" != *上限の判定* ]] || return 1
  # 使用量があれば、2 つの失敗を 1 行にまとめる
  threshold_record "$f" '"new-model"' 100 append
  elapsed_run PostToolUse
  told 経過時間の通知 コンテキストの上限の判定 invalid_table
  # 再検証の通知だけが出る
  mv "$TABLE.saved" "$TABLE"
  elapsed_run PostToolUse
  noticed 経過時間の通知
  [[ "$(notify_text)" == '[dev-workflow 再検証通知]'* ]] || return 1
}

@test "failure: the notice is the first stderr line and the model diagnostics stay behind it" {
  threshold_plugin
  threshold_record "$SUBAGENTS/agent-${AGENT_ID}.jsonl" '"new-model"' 50
  export DEV_WORKFLOW_CONTEXT_CAP=0
  run --separate-stderr threshold_hook PostToolUse
  told invalid_hook_threshold
  [[ "$stderr" == *$'\n''context-tripwire: unknown_model'* ]] || return 1
}

@test "failure: normal calls never carry the notice (no usage yet, no start time, unknown model)" {
  setup_elapsed
  threshold_plugin
  local f="$SUBAGENTS/agent-${AGENT_ID}.jsonl" event
  for event in PostToolUse PreToolUse; do
    mkdir -p "$SUBAGENTS"; : > "$f"
    elapsed_hook "$event" Edit
    [[ "$output$stderr" != *効いていない* ]] || return 1
    make_timed_transcript "$SUBAGENTS" "agent-${AGENT_ID}.jsonl" none "1,1,1" >/dev/null
    elapsed_hook "$event" Edit
    [[ "$output$stderr" != *効いていない* ]] || return 1
    threshold_record "$f" '"new-model"' 50
    elapsed_hook "$event" Edit
    [[ "$output$stderr" != *効いていない* ]] || return 1
  done
}
