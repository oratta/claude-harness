#!/usr/bin/env bats
#
# pr-token-budget.sh: 記録先番号（#N）に紐付くサブエージェントの全リクエストの usage と、
# 記録先に残した Codex 消費を合計し、上限超なら exit 2 を返す（develop の本体が spawn /
# SendMessage / Codex 委譲の前に呼ぶ）。
#
# spec: openspec/changes/add-pr-token-budget（dev-workflow-pr-token-budget）

load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config # scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
  unset DEVELOP_ROLE
  bats_require_minimum_version 1.5.0
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd -P)"
  SCRIPT="${PLUGIN_DIR}/scripts/pr-token-budget.sh"
  WORK="$(cd "$(mktemp -d)" && pwd -P)"
  PROJECTS="${WORK}/projects"
  REPO="${WORK}/repo"
  WT="${WORK}/wt"
  OTHER="${WORK}/other"
  GONE="${WORK}/gone"
  HOME1="${WORK}/codex1"
  HOME2="${WORK}/codex2"
  export CODEX_HOME="${WORK}/codex-default"
  unset DEV_WORKFLOW_PR_TOKEN_CAP

  git init -q "$REPO"
  git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  git -C "$REPO" worktree add -q "$WT" -b side
  git init -q "$OTHER"
}

teardown() {
  rm -rf "$WORK"
}

# サブエージェント 1 体: $1=id $2=meta JSON（cwd 等を埋めたもの） $3=cwd（トランスクリプトの cwd）
# 以降の行は stdin からトランスクリプト本文として追記する
make_agent() {
  local id="$1" meta="$2" cwd="$3"
  local dir="${PROJECTS}/proj/sess1/subagents"
  mkdir -p "$dir"
  printf '%s\n' "$meta" > "${dir}/agent-${id}.meta.json"
  printf '{"type":"user","isSidechain":true,"cwd":"%s","message":{"role":"user","content":"hi"}}\n' "$cwd" > "${dir}/agent-${id}.jsonl"
  cat >> "${dir}/agent-${id}.jsonl"
}

# assistant 行: $1=requestId（空なら省略） $2=message.id（空なら省略） $3=uuid $4..$7=input,cache_create,cache_read,output
# $8=message.model の JSON 値（省略時は表に無い "claude-sonnet-5"、missing ならフィールドなし）
arec() {
  local rid="" mid="" model='"model":"claude-sonnet-5",'
  [ -n "$1" ] && rid="\"requestId\":\"$1\","
  [ -n "$2" ] && mid="\"id\":\"$2\","
  if [ "${8-}" = missing ]; then model=""; elif [ -n "${8-}" ]; then model="\"model\":$8,"; fi
  printf '{"type":"assistant",%s"uuid":"%s","message":{%s%s"usage":{"input_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":%s}}}\n' \
    "$rid" "$3" "$mid" "$model" "$4" "$5" "$6" "$7"
}

# 固定入力。#288 に紐付くのは R1（346）・W（6664）・G（100）の 3 体で Claude 分 7110
fixture_agents() {
  # 名前なしの R1（346 = 116 + 230）
  { arec rA mA u1 1 10 100 5; arec rB mB u2 2 20 200 8; } |
    make_agent a1 '{"agentType":"dev-workflow:decider","description":"R1: spec review for #288","model":"fable"}' "$REPO"
  # worktree 隔離の W（6664 = 1100 + 5560 + 4）: 同じ requestId の重複行・壊れた行・usage が文字列の行・再開分
  {
    arec r1 m1 u3 1000 0 0 100
    arec r1 m1 u4 1000 0 0 100
    echo '{"type":"assistant","message":{"usage":'
    echo '{"type":"assistant","requestId":"rX","uuid":"u5","message":{"usage":"oops"}}'
    arec r2 m2 u6 10 500 5000 50
    arec "" m3 u7 1 1 1 1
  } | make_agent a2 "{\"agentType\":\"general-purpose\",\"worktreePath\":\"${WT}\",\"spawnedWithWorktree\":true,\"description\":\"W: spec phase for #288\",\"name\":\"W-288\",\"model\":\"opus\"}" "$WT"
  # 桁の多い番号（数えない）
  arec r3 m4 u8 999999 0 0 0 |
    make_agent a3 '{"description":"W: impl for #2880","name":"W-2880","model":"sonnet"}' "$REPO"
  # 別リポジトリの #288（数えない）
  arec r4 m5 u9 777777 0 0 0 |
    make_agent a4 '{"description":"W: impl for #288","name":"W-other","model":"sonnet"}' "$OTHER"
  # 作業ディレクトリが消えた #288（unresolved）
  arec r5 m6 u10 555 0 0 0 |
    make_agent a5 '{"description":"W: old for #288","model":"sonnet"}' "$GONE"
  # G（#400 と #288 の両方を含む。100）
  arec r6 m7 u11 50 0 0 50 |
    make_agent a6 '{"description":"G: gate for PR #400 (#288)","name":"G-288","model":"sonnet"}' "$REPO"
}

# rollout: $1=CODEX_HOME $2=thread_id、stdin の各行を total_tokens として token_count 行にする（"null" は info null）
make_rollout() {
  local dir="$1/sessions/2026/09/23"
  mkdir -p "$dir"
  local f="${dir}/rollout-2026-09-23T10-00-00-$2.jsonl"
  printf '{"type":"session_meta","payload":{"id":"%s","cwd":"/tmp"}}\n' "$2" > "$f"
  while read -r v; do
    if [ "$v" = "null" ]; then
      echo '{"type":"event_msg","payload":{"type":"token_count","info":null}}' >> "$f"
    else
      printf '{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":%s,"output_tokens":0,"total_tokens":%s}}}}\n' "$v" "$v" >> "$f"
    fi
  done
  echo '{"type":"response_item","payload":{"type":"message"}}' >> "$f"
}

# Codex 側の固定入力: tc1 1000（重複行あり）・tc3 は HOME1 の rollout で 250・tc5 は HOME2 にだけあり 300・
# tc9 はどこにも無い・書式違反 2 行。Codex 分 1550、codex_threads 3、codex_unresolved 1、skipped 2
fixture_codex() {
  RECORDS="${WORK}/records.txt"
  printf 'tc1 1000\ntc1 1000\ntc3 -\ntc5 -\ntc9 -\ntc4 abc\nlonely\n' > "$RECORDS"
  printf '100\n250\n250\nnull\n' | make_rollout "$HOME1" tc3
  printf '300\n' | make_rollout "$HOME2" tc5
}

# 出力 JSON に対してテスト内に固定で書いた式を評価する（式はこのファイルの定数だけで、外部入力は渡さない）
j() { python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(eval(sys.argv[2], {"d": d}))' "$output" "$1"; }

@test "script: is executable and exits 1 without a record number" {
  [ -x "$SCRIPT" ]
  cd "$REPO"
  run --separate-stderr "$SCRIPT" --projects "$PROJECTS"
  [ "$status" -eq 1 ]
}

@test "fixed input: claude/codex/total tokens, counts, unresolved and skipped lines match hand-computed values" {
  fixture_agents; fixture_codex
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "$RECORDS" --codex-home "$HOME1" --codex-home "$HOME2"
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(j 'd["claude_tokens"]')" = 7110 ]
  [ "$(j 'd["codex_tokens"]')" = 1550 ]
  [ "$(j 'd["total_tokens"]')" = 8660 ]
  [ "$(j 'd["agent_count"]')" = 3 ]
  [ "$(j 'd["codex_threads"]')" = 3 ]
  [ "$(j 'd["unresolved"]')" = 1 ]
  [ "$(j 'd["codex_unresolved"]')" = 1 ]
  [ "$(j 'd["skipped_lines"]')" = 4 ]
  [ "$(j 'd["records"]')" = "[288]" ]
  [ "$(j 'd["cap"]')" = 30000000 ]
  [ "$(j 'd["over_cap"]')" = False ]
  [ "$(j 'sorted(a["tokens"] for a in d["agents"])')" = "[100, 346, 6664]" ]
  [ "$(j 'sorted((c["thread_id"], c["tokens"], c["source"]) for c in d["codex"])')" = "[('tc1', 1000, 'record'), ('tc3', 250, 'rollout'), ('tc5', 300, 'rollout')]" ]
}

@test "linking: unnamed R1 and worktree-isolated W are counted; W counts every request incl. resume, once per requestId" {
  fixture_agents
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j '[a["tokens"] for a in d["agents"] if a["description"].startswith("R1")][0]')" = 346 ]
  [ "$(j '[(a["name"], a["tokens"], a["requests"]) for a in d["agents"] if a["description"].startswith("W:")][0]')" = "('W-288', 6664, 3)" ]
  [ "$(j 'd["skipped_lines"]')" = 2 ]
}

@test "linking: #2880 does not match #288" {
  arec r3 m4 u8 999999 0 0 0 |
    make_agent a3 '{"description":"W: impl for #2880","name":"W-2880","model":"sonnet"}' "$REPO"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["agent_count"]')" = 0 ]
  [ "$(j 'd["total_tokens"]')" = 0 ]
}

@test "linking: passing 288 and 400 counts the G matching both only once" {
  fixture_agents
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 400 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["agent_count"]')" = 3 ]
  [ "$(j 'd["claude_tokens"]')" = 7110 ]
  [ "$(j 'd["records"]')" = "[288, 400]" ]
}

@test "repo: another repository's #288 is excluded, missing workdir goes to unresolved" {
  fixture_agents
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$(j '[a for a in d["agents"] if a["name"] == "W-other"]')" = "[]" ]
  [ "$(j 'd["unresolved"]')" = 1 ]
}

@test "repo: running from the side worktree counts the same agents" {
  fixture_agents
  cd "$WT"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["claude_tokens"]')" = 7110 ]
}

@test "cap: over the --cap exits 2 with over_cap true" {
  fixture_agents
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --cap 7000
  [ "$status" -eq 2 ]
  [ "$(j 'd["over_cap"]')" = True ]
}

@test "cap: codex tokens push the total over the cap (exit 2)" {
  fixture_agents; fixture_codex
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --cap 8000 --codex-records "$RECORDS" --codex-home "$HOME1" --codex-home "$HOME2"
  [ "$status" -eq 2 ]
  [ "$(j 'd["claude_tokens"] <= d["cap"] < d["total_tokens"]')" = True ]
}

@test "cap: no agents and no codex records exits 0 with zeros" {
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 999 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j '(d["total_tokens"], d["agent_count"], d["codex_threads"])')" = "(0, 0, 0)" ]
}

@test "cap: DEV_WORKFLOW_PR_TOKEN_CAP is used, and --cap overrides it" {
  fixture_agents
  cd "$REPO"
  DEV_WORKFLOW_PR_TOKEN_CAP=7000 run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 2 ]
  [ "$(j 'd["cap"]')" = 7000 ]
  DEV_WORKFLOW_PR_TOKEN_CAP=7000 run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --cap 9000
  [ "$status" -eq 0 ]
  [ "$(j 'd["cap"]')" = 9000 ]
}

@test "cap: a non-numeric --cap or env cap exits 1" {
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --cap abc
  [ "$status" -eq 1 ]
  DEV_WORKFLOW_PR_TOKEN_CAP=x run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 1 ]
  [[ "$(j 'd["error"]')" == invalid_override:*DEV_WORKFLOW_PR_TOKEN_CAP* ]] || false
  [[ "$stderr" == *invalid_override* ]] || false
}

@test "errors: outside a git repository exits 1" {
  mkdir -p "${WORK}/plain"
  cd "${WORK}/plain"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 1 ]
}

@test "codex: recorded tokens are summed" {
  printf 't1 1000\nt2 500\n' > "${WORK}/r.txt"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "${WORK}/r.txt" --codex-home "$HOME1"
  [ "$status" -eq 0 ]
  [ "$(j '(d["codex_tokens"], d["codex_threads"], d["total_tokens"])')" = "(1500, 2, 1500)" ]
}

@test "codex: the same thread is counted once (max of recorded values)" {
  printf 't1 1000\nt1 1000\nt1 900\n' > "${WORK}/r.txt"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "${WORK}/r.txt" --codex-home "$HOME1"
  [ "$(j '(d["codex_tokens"], d["codex_threads"])')" = "(1000, 1)" ]
}

@test "codex: '-' reads the max cumulative total from the rollout, ignoring repeats and null info" {
  printf 't3 -\n' > "${WORK}/r.txt"
  printf '100\n250\n250\nnull\n' | make_rollout "$HOME1" t3
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "${WORK}/r.txt" --codex-home "$HOME1"
  [ "$(j '(d["codex_tokens"], d["codex"][0]["source"])')" = "(250, 'rollout')" ]
}

@test "codex: the rollout is also searched in the second --codex-home" {
  printf 't5 -\n' > "${WORK}/r.txt"
  printf '300\n' | make_rollout "$HOME2" t5
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "${WORK}/r.txt" --codex-home "$HOME1" --codex-home "$HOME2"
  [ "$(j 'd["codex_tokens"]')" = 300 ]
}

@test "codex: without --codex-home, \${CODEX_HOME} is searched" {
  printf 't6 -\n' > "${WORK}/r.txt"
  printf '42\n' | make_rollout "$CODEX_HOME" t6
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "${WORK}/r.txt"
  [ "$(j 'd["codex_tokens"]')" = 42 ]
}

@test "codex: a '-' thread with no rollout anywhere goes to codex_unresolved, exit decided by total vs cap" {
  printf 't9 -\n' > "${WORK}/r.txt"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "${WORK}/r.txt" --codex-home "$HOME1" --cap 0
  [ "$status" -eq 0 ]
  [ "$(j '(d["codex_tokens"], d["codex_threads"], d["codex_unresolved"])')" = "(0, 0, 1)" ]
}

@test "codex: an empty records file means codex_threads 0 and no error" {
  : > "${WORK}/r.txt"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "${WORK}/r.txt"
  [ "$status" -eq 0 ]
  [ "$(j '(d["codex_tokens"], d["codex_threads"], d["skipped_lines"])')" = "(0, 0, 0)" ]
}

@test "codex: malformed record lines are skipped and counted in skipped_lines" {
  printf 't4 abc\nlonely\nt1 10\n' > "${WORK}/r.txt"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "${WORK}/r.txt"
  [ "$status" -eq 0 ]
  [ "$(j '(d["codex_tokens"], d["skipped_lines"])')" = "(10, 2)" ]
}

@test "codex: a missing --codex-records file exits 1" {
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --codex-records "${WORK}/nope.txt"
  [ "$status" -eq 1 ]
}

# 探索先の決まり方（#1231）。実行者の環境に左右されないよう、HOME を一時ディレクトリにして環境変数を外して起動する
@test "search root: without CLAUDE_PROJECTS_DIR the usage under CLAUDE_CONFIG_DIR is counted" {
  PROJECTS="${WORK}/cfg/projects"
  arec r1 m1 u1 100 20 3 4 | make_agent a1 '{"description":"W for #288","name":"W-288","model":"sonnet"}' "$REPO"
  mkdir -p "${WORK}/home"
  cd "$REPO"
  run --separate-stderr env -u CLAUDE_PROJECTS_DIR HOME="${WORK}/home" CLAUDE_CONFIG_DIR="${WORK}/cfg" "$SCRIPT" 288
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(j 'd["claude_tokens"]')" = 127 ]
  [ "$(j 'd["agent_count"]')" = 1 ]
}

@test "search root: CLAUDE_PROJECTS_DIR wins over CLAUDE_CONFIG_DIR" {
  PROJECTS="${WORK}/cfg/projects"
  arec r1 m1 u1 1 0 0 0 | make_agent a1 '{"description":"W for #288","name":"W-288","model":"sonnet"}' "$REPO"
  PROJECTS="${WORK}/explicit"
  arec r2 m2 u2 2 0 0 0 | make_agent a2 '{"description":"W for #288","name":"W-288","model":"sonnet"}' "$REPO"
  mkdir -p "${WORK}/home"
  cd "$REPO"
  run --separate-stderr env HOME="${WORK}/home" CLAUDE_CONFIG_DIR="${WORK}/cfg" CLAUDE_PROJECTS_DIR="$PROJECTS" "$SCRIPT" 288
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(j 'd["claude_tokens"]')" = 2 ]
}

@test "search root: with neither variable set, \$HOME/.claude/projects is counted" {
  PROJECTS="${WORK}/home/.claude/projects"
  arec r1 m1 u1 5 0 0 0 | make_agent a1 '{"description":"W for #288","name":"W-288","model":"sonnet"}' "$REPO"
  cd "$REPO"
  run --separate-stderr env -u CLAUDE_PROJECTS_DIR -u CLAUDE_CONFIG_DIR HOME="${WORK}/home" "$SCRIPT" 288
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(j 'd["claude_tokens"]')" = 5 ]
}

@test "search root: an empty CLAUDE_CONFIG_DIR falls back to \$HOME/.claude/projects" {
  PROJECTS="${WORK}/home/.claude/projects"
  arec r1 m1 u1 7 0 0 0 | make_agent a1 '{"description":"W for #288","name":"W-288","model":"sonnet"}' "$REPO"
  cd "$REPO"
  run --separate-stderr env -u CLAUDE_PROJECTS_DIR HOME="${WORK}/home" CLAUDE_CONFIG_DIR= "$SCRIPT" 288
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(j 'd["claude_tokens"]')" = 7 ]
}

# ---- モデル別の上限（共通の解決処理 token_thresholds.py への接続。change wire-pr-token-cap-thresholds）----

KEYS='["agent_count","agents","cap","claude_sessions","claude_tokens","codex","codex_threads","codex_tokens","codex_unresolved","over_cap","records","session_errors","session_unresolved","skipped_lines","total_tokens","unresolved"]'

# 配布先を模したコピー。元の表・共通処理・手順は編集しない。$1 があれば表を差し替える python の式（d が表）
budget_plugin() {
  local dest="$WORK/cache-installed"
  mkdir -p "$dest/scripts" "$dest/references" "$dest/skills/develop/references"
  cp "$PLUGIN_DIR/scripts/"{pr-token-budget.sh,token_thresholds.py} "$dest/scripts/"
  cp "$PLUGIN_DIR/references/token-thresholds.json" "$dest/references/"
  cp "$PLUGIN_DIR/skills/develop/references/token-thresholds.md" "$dest/skills/develop/references/"
  SCRIPT="$dest/scripts/pr-token-budget.sh"
  TABLE="$dest/references/token-thresholds.json"
  GUIDE="$dest/skills/develop/references/token-thresholds.md"
}

# 2 体: $1 / $2 は各体のリクエストの message.model（arec の $8 と同じ書き方）
two_models() {
  arec r1 m1 u1 100 0 0 0 "$1" | make_agent b1 '{"description":"W for #288","name":"W-288","model":"sonnet"}' "$REPO"
  arec r2 m2 u2 200 0 0 0 "$2" | make_agent b2 '{"description":"R1 for #288","model":"opus"}' "$REPO"
}

@test "thresholds: registered models only use the table value without diagnostics" {
  two_models '"claude-opus-5-5"' '"claude-sonnet-5-5"'
  # 紐付かない体（別番号・別リポジトリ・作業ディレクトリ消失）のモデルは集合に入らない
  arec r3 m3 u3 1 0 0 0 '"claude-x"' | make_agent b3 '{"description":"W for #2880"}' "$REPO"
  arec r4 m4 u4 1 0 0 0 '"claude-x"' | make_agent b4 '{"description":"W for #288"}' "$OTHER"
  arec r5 m5 u5 1 0 0 0 '"claude-x"' | make_agent b5 '{"description":"W for #288"}' "$GONE"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["cap"]')" = 30000000 ]
  [ -z "$stderr" ]
  [ "$(python3 -c 'import json,sys; print(json.dumps(sorted(json.loads(sys.argv[1])), separators=(",", ":")))' "$output")" = "$KEYS" ]
}

@test "thresholds: an unknown model falls back and asks for revalidation of pr_token_cap once" {
  two_models '"claude-opus-5-5"' '"claude-sonnet-5"'
  arec r3 m3 u3 1 0 0 0 '"claude-sonnet-5"' | make_agent b3 '{"description":"G for #288"}' "$REPO"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["cap"]')" = 30000000 ]
  [[ "$stderr" == *"pr-token-budget: unknown_model: claude-sonnet-5"* ]] || false
  [[ "$stderr" == *"pr-token-budget: revalidation_required: claude-sonnet-5"*"対象=pr_token_cap"*"${PLUGIN_DIR}/skills/develop/references/token-thresholds.md"* ]] || false
  [[ "$stderr" != *context_cap* ]] || false
  [ "$(printf '%s\n' "$stderr" | grep -c 'unknown_model')" -eq 1 ]
  [ "$(printf '%s\n' "$stderr" | grep -c 'revalidation_required')" -eq 1 ]
  [[ "$stderr" != *claude-opus-5-5\;* ]] || false
}

@test "thresholds: a missing or blank message.model is unknown and the meta alias is not used" {
  two_models missing '"  "'
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"pr-token-budget: unknown_model: 不明"* ]] || false
  [[ "$stderr" == *"revalidation_required: 不明"* ]] || false
  [[ "$stderr" != *"unknown_model: sonnet"* && "$stderr" != *"unknown_model: opus"* ]] || false
  [ "$(printf '%s\n' "$stderr" | grep -c 'unknown_model')" -eq 1 ]
}

# API エラーの合成レコード: $1=requestId $2=uuid $3=エラーの印のフィールド（末尾カンマ付き JSON）
synthetic_rec() {
  printf '{"type":"assistant",%s"requestId":"%s","uuid":"%s","message":{"model":"<synthetic>","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0}}}\n' \
    "$3" "$1" "$2"
}

@test "thresholds: API error records (isApiErrorMessage or error) add no model and no request" {
  {
    arec r1 m1 u1 100 0 0 0 '"claude-opus-5-5"'
    synthetic_rec r2 u2 '"isApiErrorMessage":true,"error":"rate_limit",'
    synthetic_rec r3 u3 '"isApiErrorMessage":true,'
    synthetic_rec r4 u4 '"error":"rate_limit",'
  } | make_agent b1 '{"description":"W for #288"}' "$REPO"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(j 'd["claude_tokens"]')" = 100 ]
  [ "$(j 'd["agents"][0]["requests"]')" = 1 ]
}

@test "thresholds: an API error record sharing a requestId keeps the real request's tokens and model" {
  {
    arec r1 m1 u1 100 10 1000 5 '"claude-sonnet-5"'
    synthetic_rec r1 u2 '"isApiErrorMessage":true,"error":"rate_limit",'
  } | make_agent b1 '{"description":"W for #288"}' "$REPO"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["claude_tokens"]')" = 1115 ]
  [ "$(j 'd["agents"][0]["requests"]')" = 1 ]
  [[ "$stderr" == *"pr-token-budget: unknown_model: claude-sonnet-5"* ]] || false
  [[ "$stderr" != *"<synthetic>"* ]] || false
}

@test "thresholds: a registered model outside decided_models asks for revalidation without unknown_model" {
  budget_plugin
  python3 - "$TABLE" <<'PYFIX'
import json, sys
from pathlib import Path
p = Path(sys.argv[1]); d = json.loads(p.read_text())
d['models']['claude-opus-5-5']['pr_token_cap']['decided_models'] = ['claude-sonnet-5-5']
p.write_text(json.dumps(d))
PYFIX
  arec r1 m1 u1 100 0 0 0 '"claude-opus-5-5"' | make_agent b1 '{"description":"W for #288"}' "$REPO"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"revalidation_required: claude-opus-5-5"*"対象=pr_token_cap"* ]] || false
  [[ "$stderr" != *unknown_model* ]] || false
}

@test "thresholds: no counted request uses the fallback value without diagnostics" {
  # fallback を登録行と違う値にして、0 件のとき登録行を引く実装と区別する
  budget_plugin
  python3 - "$TABLE" <<'PYFIX'
import json, sys
from pathlib import Path
p = Path(sys.argv[1]); d = json.loads(p.read_text())
d['fallback']['pr_token_cap']['value'] = 10000000
p.write_text(json.dumps(d))
PYFIX
  fixture_codex
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 999 --projects "$PROJECTS" --codex-records "$RECORDS" --codex-home "$HOME1" --codex-home "$HOME2"
  [ "$status" -eq 0 ]
  [ "$(j 'd["cap"]')" = 10000000 ]
  [ "$(j 'd["codex_tokens"]')" = 1550 ]
  [ -z "$stderr" ]
}

@test "thresholds: env with surrounding spaces is valid, blank env is unset" {
  fixture_agents
  cd "$REPO"
  DEV_WORKFLOW_PR_TOKEN_CAP=" 7000 " run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 2 ]
  [ "$(j 'd["cap"]')" = 7000 ]
  DEV_WORKFLOW_PR_TOKEN_CAP="  " run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["cap"]')" = 30000000 ]
  DEV_WORKFLOW_PR_TOKEN_CAP=0 run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 2 ]
  [ "$(j 'd["cap"]')" = 0 ]
}

@test "thresholds: an invalid env exits 1 with invalid_override, a valid --cap shields it" {
  fixture_agents
  cd "$REPO"
  DEV_WORKFLOW_PR_TOKEN_CAP=-1 run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 1 ]
  [[ "$(j 'd["error"]')" == invalid_override:*DEV_WORKFLOW_PR_TOKEN_CAP* ]] || false
  [[ "$stderr" == *invalid_override* ]] || false
  DEV_WORKFLOW_PR_TOKEN_CAP=abc run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --cap 9000
  [ "$status" -eq 0 ]
  [ "$(j 'd["cap"]')" = 9000 ]
  # 累計計測は文脈系の env を読まないので、それらが不正でも落ちない
  DEV_WORKFLOW_CONTEXT_CAP=abc DEV_WORKFLOW_CONTEXT_HARD_CAP=abc run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["cap"]')" = 30000000 ]
  [[ "$stderr" != *invalid_override* ]] || false
}

@test "thresholds: --cap still prints the diagnostics and keeps the JSON keys" {
  fixture_agents
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --cap 9000
  [ "$status" -eq 0 ]
  [ "$(j 'd["cap"]')" = 9000 ]
  [[ "$stderr" == *"pr-token-budget: unknown_model: claude-sonnet-5"* ]] || false
  # grep -c は行数なので、同じ行の中の二重出力も見えるよう出現回数で数える
  [ "$(printf '%s\n' "$stderr" | grep -oF 'pr-token-budget: unknown_model:' | grep -c .)" -eq 1 ]
  [ "$(printf '%s\n' "$stderr" | grep -oF 'pr-token-budget: revalidation_required:' | grep -c .)" -eq 1 ]
  local reval_line
  reval_line="$(printf '%s\n' "$stderr" | grep '^pr-token-budget: revalidation_required:')"
  [[ "$reval_line" == *"対象=pr_token_cap; 手順=${PLUGIN_DIR}/skills/develop/references/token-thresholds.md"* ]] || false
  [ "$(python3 -c 'import json,sys; print(json.dumps(sorted(json.loads(sys.argv[1])), separators=(",", ":")))' "$output")" = "$KEYS" ]
}

@test "thresholds: the copied distribution points at its own guide and takes the minimum" {
  budget_plugin
  python3 - "$TABLE" <<'PYFIX'
import json, sys
from pathlib import Path
p = Path(sys.argv[1]); d = json.loads(p.read_text())
d['models']['claude-opus-5-5']['pr_token_cap']['value'] = 20000000
d['models']['claude-sonnet-5-5']['pr_token_cap']['value'] = 40000000
d['fallback']['pr_token_cap']['value'] = 10000000
p.write_text(json.dumps(d))
PYFIX
  two_models '"claude-opus-5-5"' '"claude-sonnet-5-5"'
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["cap"]')" = 20000000 ]
  [ -z "$stderr" ]
  two_models '"claude-opus-5-5"' '"claude-x"'
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$(j 'd["cap"]')" = 10000000 ]
  [[ "$stderr" == *"手順=${GUIDE}"* ]] || false
  [ -f "$GUIDE" ]
  [ -z "$(find "$WORK/cache-installed" -name '*.pyc' -o -name __pycache__)" ]
}

@test "thresholds: a missing resolver is resolver_unavailable (exit 1), not a constant cap" {
  budget_plugin
  rm -f "$WORK/cache-installed/scripts/token_thresholds.py"
  fixture_agents
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS"
  [ "$status" -eq 1 ]
  [[ "$(j 'd["error"]')" == resolver_unavailable:* ]] || false
  [[ "$stderr" == *resolver_unavailable* ]] || false
  [ "$(j '"cap" in d')" = False ]
}

@test "thresholds: a broken table is invalid_table (exit 1), also with no agents" {
  budget_plugin
  printf '{broken' > "$TABLE"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 999 --projects "$PROJECTS"
  [ "$status" -eq 1 ]
  [[ "$(j 'd["error"]')" == invalid_table:* ]] || false
  [[ "$stderr" == *invalid_table* ]] || false
}

# G002: explicit sessions, including an active coordinator, are additional inputs.
explicit_records() {
  SESSIONS="$WORK/sessions.jsonl"
  LOG="$WORK/role.jsonl"
  arec explicit m u 1 10 100 5 > "$LOG"
  printf '200\n' | make_rollout "$HOME1" active
  ROLLOUT="$HOME1/sessions/2026/09/23/rollout-2026-09-23T10-00-00-active.jsonl"
  python3 - "$REPO" "$SESSIONS" "$LOG" "$ROLLOUT" "$HOME1" <<'PY'
import json,sys,os
repo,out,log,rollout,home=sys.argv[1:]
base=dict(schema_version=1,records=[288,400],repo_common_dir=os.path.realpath(repo+'/.git'),cwd=repo)
rows=[dict(base,provider='claude',kind='role',session_id='role-session',log_path=log,role='implement',model='sonnet'),
      dict(base,provider='codex',kind='coordinator',thread_id='active',log_path=rollout,codex_home=home)]
with open(out,'w') as f:
 for row in rows+rows: f.write(json.dumps(row)+'\n')
PY
}

@test "explicit sessions: four Claude usage fields + active coordinator, dedup and live growth" {
  explicit_records
  printf 'active 50\n' > "$WORK/comments"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 400 --projects "$PROJECTS" --session-records "$SESSIONS" --codex-records "$WORK/comments" --cap 1000
  [ "$status" -eq 0 ]
  [ "$(j 'd["total_tokens"]')" = 316 ]
  [ "$(j 'd["session_unresolved"]')" = 0 ]
  [ "$(j 'd["agent_count"]')" = 0 ]
  [ "$(j 'd["claude_sessions"][0]["session_id"]')" = role-session ]
  [ "$(j 'd["claude_sessions"][0]["log_path"]')" = "$LOG" ]
  [ "$(j 'd["claude_sessions"][0]["tokens"]')" = 116 ]
  [ "$(j 'd["claude_sessions"][0]["requests"]')" = 1 ]
  printf '{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":350}}}}\n' >> "$ROLLOUT"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --session-records "$SESSIONS" --codex-records "$WORK/comments" --cap 1000
  [ "$status" -eq 0 ]
  [ "$(j 'd["total_tokens"]')" = 466 ]
}

@test "explicit sessions: missing usage is unresolved, known over-cap takes precedence" {
  explicit_records
  : > "$ROLLOUT"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --session-records "$SESSIONS" --projects "$PROJECTS" --cap 1000
  [ "$status" -eq 1 ]
  [ "$(j 'd["session_unresolved"] > 0')" = True ]
  run --separate-stderr "$SCRIPT" 288 --session-records "$SESSIONS" --projects "$PROJECTS" --cap 100
  [ "$status" -eq 2 ]
  : > "$SESSIONS"
  run --separate-stderr "$SCRIPT" 288 --session-records "$SESSIONS" --projects "$PROJECTS"
  [ "$status" -eq 1 ]
}

@test "explicit sessions: existing meta transcript is counted only once" {
  explicit_records
  arec explicit m u 1 10 100 5 | make_agent same '{"description":"W #288"}' "$REPO"
  python3 - "$SESSIONS" "$PROJECTS/proj/sess1/subagents/agent-same.jsonl" <<'PY'
import json,sys
p=sys.argv[1]; rows=[json.loads(s) for s in open(p)]
for r in rows:
 if r['provider']=='claude': r['log_path']=sys.argv[2]
with open(p,'w') as f:
 for r in rows: f.write(json.dumps(r)+'\n')
PY
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --session-records "$SESSIONS" --projects "$PROJECTS" --cap 1000
  [ "$status" -eq 0 ]
  [ "$(j 'd["total_tokens"]')" = 316 ]
  [ "$(j 'd["agent_count"]')" = 1 ]
  [ "$(j 'len(d["claude_sessions"])')" = 1 ]
}

@test "explicit sessions: other repo and record excluded; missing coordinator diagnosed" {
  explicit_records
  python3 - "$SESSIONS" "$OTHER" <<'PY'
import json,sys
p=sys.argv[1]; rows=[json.loads(s) for s in open(p)]
for r in rows:
 if r['provider']=='codex': r['repo_common_dir']=sys.argv[2]+'/.git'; r['cwd']=sys.argv[2]
with open(p,'w') as f:
 for r in rows: f.write(json.dumps(r)+'\n')
PY
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --session-records "$SESSIONS" --projects "$PROJECTS" --cap 1000
  [ "$status" -eq 1 ]
  [ "$(j 'd["total_tokens"]')" = 116 ]
  run --separate-stderr "$SCRIPT" 999 --session-records "$SESSIONS" --projects "$PROJECTS" --cap 1000
  [ "$status" -eq 1 ]
  [ "$(j 'd["total_tokens"]')" = 0 ]
}

@test "explicit sessions: three paths share one cap through the real measure wrapper" {
  explicit_records
  arec legacy m u 100 0 0 0 | make_agent legacy '{"description":"W #288"}' "$REPO"
  # The only stub is the network fetch: actual measure and budget code run.
  mkdir -p "$WORK/integration/scripts" "$WORK/integration/references"
  cp "$PLUGIN_DIR/scripts/"{pr-token-measure.sh,pr-token-budget.sh,token_thresholds.py} "$WORK/integration/scripts/"
  cp "$PLUGIN_DIR/references/token-thresholds.json" "$WORK/integration/references/"
  cat > "$WORK/integration/scripts/codex-records.sh" <<'SH'
#!/usr/bin/env bash
while [ "$#" -gt 0 ]; do
  if [ "$1" = --out ]; then printf 'active 50\n' > "$2"; exit 0; fi
  shift
done
exit 1
SH
  chmod +x "$WORK/integration/scripts/codex-records.sh"
  export CLAUDE_PROJECTS_DIR="$PROJECTS"
  cd "$REPO"
  run --separate-stderr "$WORK/integration/scripts/pr-token-measure.sh" --repo o/r --session-records "$SESSIONS" --cap 400 288
  [ "$status" -eq 2 ]
  [ "$(j 'd["claude_tokens"]')" = 216 ]
  [ "$(j 'd["codex_tokens"]')" = 200 ]
  [ "$(j 'd["total_tokens"]')" = 416 ]
  [ "$(j 'd["agent_count"]')" = 1 ]
  run --separate-stderr "$WORK/integration/scripts/pr-token-measure.sh" --repo o/r --session-records "$SESSIONS" --cap 500 288
  [ "$status" -eq 0 ]
  : > "$ROLLOUT"
  run --separate-stderr "$WORK/integration/scripts/pr-token-measure.sh" --repo o/r --session-records "$SESSIONS" --cap 500 288
  [ "$status" -eq 1 ]
  [ "$(j 'd["session_unresolved"]')" = 1 ]
}

@test "explicit sessions: missing Claude history and invalid identity are diagnosed" {
  explicit_records
  cd "$REPO"
  for content in missing empty no-usage wrong-session; do
    case "$content" in
      missing) rm -f "$LOG" ;;
      empty) : > "$LOG" ;;
      no-usage) printf '{"type":"user"}\n' > "$LOG" ;;
      wrong-session) printf '{"sessionId":"different"}\n' > "$LOG" ;;
    esac
    run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --session-records "$SESSIONS" --cap 1000
    [ "$status" -eq 1 ]
    [ "$(j 'd["session_unresolved"]')" = 1 ]
    [ "$(j 'd["session_errors"][0]["reason"]')" = claude_unresolved ]
    [ -n "$stderr" ]
  done
  printf 'not-json\n' >> "$SESSIONS"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --session-records "$SESSIONS" --cap 100
  [ "$status" -eq 2 ]
  [ "$(j 'd["session_unresolved"]')" = 2 ]
}

@test "explicit sessions: removed worktree preserves Claude and coordinator totals and cap" {
  explicit_records
  python3 - "$SESSIONS" "$LOG" "$WT" <<'PYTHON'
import json,sys
records,log,cwd=sys.argv[1:]
rows=[json.loads(s) for s in open(records)]
for row in rows: row['cwd']=cwd
with open(records,'w') as f:
 for row in rows: f.write(json.dumps(row)+'\n')
with open(log,'a') as f: f.write(json.dumps({'type':'user','cwd':cwd})+'\n')
PYTHON
  cd "$REPO"
  for state in present removed; do
    if [ "$state" = removed ]; then
      git -C "$REPO" worktree remove "$WT"
    fi
    run --separate-stderr "$SCRIPT" 288 --session-records "$SESSIONS" --projects "$PROJECTS" --cap 1000
    [ "$status" -eq 0 ]
    [ "$(j '(d["claude_tokens"], d["codex_tokens"], d["total_tokens"], d["session_unresolved"])')" = "(116, 200, 316, 0)" ]
    run --separate-stderr "$SCRIPT" 288 --session-records "$SESSIONS" --projects "$PROJECTS" --cap 300
    [ "$status" -eq 2 ]
    [ "$(j 'd["total_tokens"]')" = 316 ]
  done
}

@test "explicit sessions: API error records add no model, and one sharing a requestId keeps the real request (#2191)" {
  explicit_records
  {
    arec r1 m1 u1 100 0 0 0 '"claude-opus-5-5"'
    synthetic_rec r1 u2 '"isApiErrorMessage":true,"error":"rate_limit",'
    synthetic_rec r2 u3 '"isApiErrorMessage":true,'
    synthetic_rec r3 u4 '"error":"rate_limit",'
  } > "$LOG"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --session-records "$SESSIONS" --cap 1000
  [ "$status" -eq 0 ]
  [ "$(j '(d["claude_sessions"][0]["tokens"], d["claude_sessions"][0]["requests"], d["claude_tokens"])')" = "(100, 1, 100)" ]
  [ "$(j 'd["session_unresolved"]')" = 0 ]
  [[ "$stderr" != *unknown_model* ]] || false
  [[ "$stderr" != *revalidation_required* ]] || false
  [[ "$stderr" != *"<synthetic>"* ]] || false
}

@test "explicit sessions: a record holding only API error records is unresolved as usage unavailable (#2191)" {
  explicit_records
  {
    synthetic_rec r1 u1 '"isApiErrorMessage":true,"error":"rate_limit",'
    synthetic_rec r2 u2 '"error":"rate_limit",'
  } > "$LOG"
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --projects "$PROJECTS" --session-records "$SESSIONS" --cap 1000
  [ "$status" -eq 1 ]
  [ "$(j 'd["session_unresolved"]')" = 1 ]
  [ "$(j 'd["session_errors"][0]["reason"]')" = claude_unresolved ]
  [ "$(j 'd["session_errors"][0]["detail"]')" = "usage unavailable" ]
  [ "$(j 'd["claude_sessions"]')" = "[]" ]
  [[ "$stderr" != *unknown_model* ]] || false
}

# --- 起動・再開の前に hook が測る（#2076。pr-token-guard.sh と入力ファイル） ---

# 合計 416（Claude 216・Codex 200）の固定入力を、本物の計測処理と hook で測る場を作る。
# スタブは Codex 消費コメントの取得（codex-records.sh）と、上限のコメントを返す gh だけ。
# $1 = gh が #288 に返す、投稿者 OWNER の `PR トークン上限:` の値（空なら上限のコメントなし）。
# $WORK/comments288.json があれば、#288 のコメントとしてその中身をそのまま返す
guard_setup() {
  explicit_records
  arec legacy m u 100 0 0 0 | make_agent legacy '{"description":"W #288"}' "$REPO"
  G="$WORK/guard"
  mkdir -p "$G/scripts" "$G/references" "$WORK/bin"
  cp "$PLUGIN_DIR/scripts/"{pr-token-guard.sh,pr-token-inputs.sh,pr-token-measure.sh,pr-token-budget.sh,token_thresholds.py} "$G/scripts/"
  cp "$PLUGIN_DIR/references/token-thresholds.json" "$G/references/"
  cat > "$G/scripts/codex-records.sh" <<'SH'
#!/usr/bin/env bash
while [ "$#" -gt 0 ]; do
  if [ "$1" = --out ]; then printf 'active 50\n' > "$2"; exit 0; fi
  shift
done
exit 1
SH
  chmod +x "$G/scripts/codex-records.sh"
  printf '%s' "${1-}" > "$WORK/cap"
  cat > "$WORK/bin/gh" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$WORK/gh.log"
case "\$*" in
  "repo view"*) echo o/r ;;
  *"issues/288/comments"*) if [ -f "$WORK/comments288.json" ]; then cat "$WORK/comments288.json"; exit 0; fi
    c=\$(cat "$WORK/cap"); if [ -n "\$c" ]; then printf '[[{"author_association":"OWNER","body":"PR トークン上限: %s\\\\n決めた人: 主"}]]\n' "\$c"; else echo '[[]]'; fi ;;
  *) echo '[[]]' ;;
esac
SH
  chmod +x "$WORK/bin/gh"
  export PATH="$WORK/bin:$PATH" CLAUDE_PROJECTS_DIR="$PROJECTS"
}

# $1 = tool_name、$2 = tool_input の JSON
guard_run() {
  printf '{"tool_name":"%s","tool_input":%s,"cwd":"%s","transcript_path":"%s"}' "$1" "$2" "$REPO" "$WORK/main.jsonl" > "$WORK/payload.json"
  run --separate-stderr bash "$G/scripts/pr-token-guard.sh" < "$WORK/payload.json"
}

@test "pr-token guard: hooks.json runs it before Agent and SendMessage and it is a SACRED path" {
  python3 - "$PLUGIN_DIR/hooks/hooks.json" <<'PY'
import json, sys
pre = json.load(open(sys.argv[1]))["hooks"]["PreToolUse"]
hit = [h for e in pre if e.get("matcher") == "Agent|SendMessage" for h in e["hooks"] if "pr-token-guard.sh" in h["command"]]
assert len(hit) == 1, pre
PY
  grep "SACRED='" "$PLUGIN_DIR/../../.github/workflows/auto-merge.yml" | grep -qF 'pr-token-guard\.sh'
}

@test "pr-token guard: with the input file, a total over the record's cap stops the spawn with exit 2" {
  guard_setup 400
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 288 --session-records "$SESSIONS" ) >/dev/null
  [ -f "$REPO/.git/dev-workflow/pr-token-inputs/288.json" ]
  guard_run Agent '{"description":"W: impl for #288","prompt":"x"}'
  [ "$status" -eq 2 ]
  grep -qF '"total_tokens": 416' <<<"$stderr" || grep -qF '"total_tokens":416' <<<"$stderr"
}

@test "pr-token guard: inside the cap passes with exit 0 and no context" {
  guard_setup 500
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 288 --session-records "$SESSIONS" ) >/dev/null
  guard_run Agent '{"description":"W: impl for #288","prompt":"x"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "pr-token guard: SendMessage takes the number from the last Agent call with the same name" {
  guard_setup 400
  ( cd "$WT" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 288 --number 400 --session-records "$SESSIONS" ) >/dev/null
  python3 -c 'import json,sys; print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"name":"W-1","description":"W: finish for PR #400 (#288)"}}]}}))' > "$WORK/main.jsonl"
  guard_run SendMessage '{"to":"W-1","message":"続けて"}'
  [ "$status" -eq 2 ]
  grep -q 'issues/288/comments' "$WORK/gh.log"
  ! grep -q 'issues/400/comments' "$WORK/gh.log" || return 1
}

@test "pr-token guard: no #N in the description passes without measuring" {
  guard_setup 400
  guard_run Agent '{"description":"explore the code","prompt":"x"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$WORK/gh.log" ]
}

@test "pr-token guard: without the input file, the cap comes from the (#N) number and repo from gh repo view" {
  guard_setup 400
  guard_run Agent '{"description":"G: gate for PR #400 (#288)","prompt":"x"}'
  grep -q '^repo view' "$WORK/gh.log"
  grep -q 'issues/288/comments' "$WORK/gh.log"
  ! grep -q 'issues/400/comments' "$WORK/gh.log" || return 1
  # 入力ファイルが無いので外部の session-records は渡らず、合計は上限の内側
  [ "$status" -eq 0 ]
}

@test "pr-token guard: when it cannot measure, it passes and adds the reason to the context" {
  guard_setup 400
  printf '#!/usr/bin/env bash\nexit 1\n' > "$G/scripts/codex-records.sh"
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 288 ) >/dev/null
  guard_run Agent '{"description":"W: impl for #288","prompt":"x"}'
  [ "$status" -eq 0 ]
  grep -qF 'PR トークンを測れなかった' <<<"$output"
  grep -qF 'additionalContext' <<<"$output"
}

@test "pr-token guard: a cap comment whose author is not OWNER, MEMBER or COLLABORATOR is ignored" {
  guard_setup
  cat > "$WORK/comments288.json" <<'JSON'
[[{"author_association":"OWNER","body":"PR トークン上限: 500"},{"author_association":"NONE","body":"PR トークン上限: 400"},{"author_association":"CONTRIBUTOR","body":"PR トークン上限: 400"}]]
JSON
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 288 --session-records "$SESSIONS" ) >/dev/null
  guard_run Agent '{"description":"W: impl for #288","prompt":"x"}'
  # 合計 416。OWNER の 500 が効けば通り、外部の 400 が効けば止まる
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "pr-token guard: an input file whose record differs from its file name is not used" {
  guard_setup 400
  # 別の記録先の入力ファイル（999.json。numbers に 288 を持たない）
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 999 --session-records "$SESSIONS" ) >/dev/null
  # 名前は 288.json でも中の record が 288 でなければ読まない
  cp "$REPO/.git/dev-workflow/pr-token-inputs/999.json" "$REPO/.git/dev-workflow/pr-token-inputs/288.json"
  guard_run Agent '{"description":"W: impl for #288","prompt":"x"}'
  ! grep -q 'issues/999/comments' "$WORK/gh.log" || return 1
  grep -q 'issues/288/comments' "$WORK/gh.log"
  # 入力ファイルを使わないので外部の session-records は渡らず、合計は上限の内側
  [ "$status" -eq 0 ]
}

@test "pr-token guard: a PR number registered in the record's input file is measured against the record" {
  guard_setup 400
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 288 --number 400 --session-records "$SESSIONS" ) >/dev/null
  guard_run Agent '{"description":"G: gate for PR #400","prompt":"x"}'
  # 400.json は無いが、288.json の numbers に 400 があるので記録先 #288 の上限 400 で測り、合計 416 で止まる
  [ "$status" -eq 2 ]
  grep -q 'issues/288/comments' "$WORK/gh.log"
}

@test "pr-token guard: a number registered under two records is treated as unmeasurable" {
  guard_setup 400
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 288 --number 400 --session-records "$SESSIONS" ) >/dev/null
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 999 --number 400 --session-records "$SESSIONS" ) >/dev/null
  guard_run Agent '{"description":"G: gate for PR #400","prompt":"x"}'
  [ "$status" -eq 0 ]
  grep -qF 'PR トークンを測れなかった' <<<"$output"
  grep -qF '288' <<<"$output"
  grep -qF '999' <<<"$output"
}

@test "pr-token guard: without gh on PATH, it passes and adds the reason to the context" {
  guard_setup 400
  mkdir -p "$WORK/nogh"
  for t in git python3 bash; do
    printf '#!/bin/sh\nexec %s "$@"\n' "$(command -v "$t")" > "$WORK/nogh/$t"
    chmod +x "$WORK/nogh/$t"
  done
  ! PATH="$WORK/nogh" command -v gh >/dev/null || return 1
  printf '{"tool_name":"Agent","tool_input":{"description":"W: impl for #288","prompt":"x"},"cwd":"%s","transcript_path":"%s"}' "$REPO" "$WORK/main.jsonl" > "$WORK/payload.json"
  run --separate-stderr env PATH="$WORK/nogh" bash "$G/scripts/pr-token-guard.sh" < "$WORK/payload.json"
  [ "$status" -eq 0 ]
  grep -qF 'PR トークンを測れなかった' <<<"$output"
  grep -qF 'additionalContext' <<<"$output"
}

@test "pr-token guard: SendMessage with an unreadable transcript passes and adds the reason to the context" {
  guard_setup 400
  [ ! -e "$WORK/main.jsonl" ]
  guard_run SendMessage '{"to":"W-1","message":"続けて"}'
  [ "$status" -eq 0 ]
  grep -qF 'PR トークンを測れなかった' <<<"$output"
  grep -qF 'W-1' <<<"$output"
}

@test "pr-token guard: SendMessage to a name with no Agent call in a readable transcript passes without context" {
  guard_setup 400
  echo '{"type":"user"}' > "$WORK/main.jsonl"
  guard_run SendMessage '{"to":"W-1","message":"続けて"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "pr-token guard: an input file whose repo differs from gh repo view is treated as unmeasurable" {
  guard_setup 400
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo x/y --record 288 --session-records "$SESSIONS" ) >/dev/null
  guard_run Agent '{"description":"W: impl for #288","prompt":"x"}'
  [ "$status" -eq 0 ]
  grep -qF 'PR トークンを測れなかった' <<<"$output"
  grep -qF 'x/y' <<<"$output"
  ! grep -q 'issues/288/comments' "$WORK/gh.log" || return 1
}

@test "pr-token guard: an input file whose numbers lack the record still measures the record" {
  guard_setup 400
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 288 --session-records "$SESSIONS" ) >/dev/null
  f="$REPO/.git/dev-workflow/pr-token-inputs/288.json"
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["numbers"]=[400]; json.dump(d, open(sys.argv[1], "w"))' "$f"
  guard_run Agent '{"description":"W: impl for #288","prompt":"x"}'
  # 記録先 #288 の消費（合計 416）を数え落とさず、上限 400 で止まる
  [ "$status" -eq 2 ]
}

@test "pr-token guard: a repo that is not owner/name is treated as unmeasurable" {
  guard_setup 400
  # gh repo view が失敗して入力ファイルの repo を照合できない場合
  sed -i.bak 's|"repo view"\*) echo o/r ;;|"repo view"*) exit 1 ;;|' "$WORK/bin/gh"
  grep -qF '"repo view"*) exit 1 ;;' "$WORK/bin/gh"
  ( cd "$REPO" && bash "$G/scripts/pr-token-inputs.sh" --repo 'o/r/../../x' --record 288 --session-records "$SESSIONS" ) >/dev/null
  guard_run Agent '{"description":"W: impl for #288","prompt":"x"}'
  [ "$status" -eq 0 ]
  grep -qF 'PR トークンを測れなかった' <<<"$output"
  ! grep -q '/issues/' "$WORK/gh.log" || return 1
}

@test "pr-token inputs: writes repo, record, numbers, codex_homes and session_records to the common dir" {
  cd "$WT"
  run bash "$PLUGIN_DIR/scripts/pr-token-inputs.sh" --repo o/r --record 288 --number 400 --number 288 --codex-home /h1 --session-records /s.jsonl
  [ "$status" -eq 0 ]
  f="$REPO/.git/dev-workflow/pr-token-inputs/288.json"
  [ "$output" = "$(cd "$REPO/.git" && pwd -P)/dev-workflow/pr-token-inputs/288.json" ] || [ "$output" = "$f" ]
  python3 - "$f" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d == {"repo": "o/r", "record": 288, "numbers": [288, 400], "codex_homes": ["/h1"], "session_records": "/s.jsonl"}, d
PY
  run bash "$PLUGIN_DIR/scripts/pr-token-inputs.sh" --record 288
  [ "$status" -eq 1 ]
}

# --- 対象リポジトリの外から起こした役（#2211） ---
# 対象は o/r。FAR は別のリポジトリ（remote は x/y）で、中央の住人の作業場所に当たる

far_setup() {
  guard_setup "${1-}"
  FAR="$WORK/far"
  git init -q "$FAR"
  git -C "$FAR" remote add origin git@github.com:x/y.git
  git -C "$REPO" remote add origin https://github.com/O/r.git
}

# $1=id $2=description $3=作業ディレクトリ $4=起動の指示 $5=トークン
far_agent() {
  arec "far-$1" "m-$1" "u-$1" "$5" 0 0 0 | make_agent "$1" "{\"description\":\"$2\"}" "$3"
  python3 - "${PROJECTS}/proj/sess1/subagents/agent-$1.jsonl" "$4" <<'PY'
import json, sys
rows = open(sys.argv[1]).read().splitlines()
first = json.loads(rows[0]); first["message"]["content"] = sys.argv[2]
open(sys.argv[1], "w").write("\n".join([json.dumps(first)] + rows[1:]) + "\n")
PY
}

# $1=作業ディレクトリ $2=description
far_guard() {
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Agent","tool_input":{"description":sys.argv[2],"prompt":"x"},"cwd":sys.argv[1]}))' "$1" "$2" > "$WORK/payload.json"
  run --separate-stderr bash "$G/scripts/pr-token-guard.sh" < "$WORK/payload.json"
}

@test "pr-token guard: a description naming the target repo is measured there from another repository or outside git" {
  far_setup 400
  far_agent named 'W: impl for o/r#288' "$FAR" hi 400
  mkdir "$WORK/nogit"
  for desc in 'W: impl for o/r#288' 'W: https://github.com/o/r/issues/288#issuecomment-1' 'G: gate for PR #400 (o/r#288)' 'G: PR #400 (https://github.com/o/r/pull/288)'; do
    for dir in "$FAR" "$WORK/nogit"; do
      far_guard "$dir" "$desc"
      # REPO の legacy 100 + FAR の 400 + Codex 50 = 550 > 400
      [ "$status" -eq 2 ] || { echo "desc=$desc dir=$dir status=$status $output $stderr"; return 1; }
      grep -qF '"total_tokens": 550' <<<"$stderr"
    done
  done
  grep -q 'repos/o/r/issues/288/comments' "$WORK/gh.log"
  ! grep -q '^repo view' "$WORK/gh.log" || return 1
  ! grep -q 'issues/400/comments' "$WORK/gh.log" || return 1
  echo 600 > "$WORK/cap"
  far_guard "$FAR" 'W: impl for o/r#288'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "pr-token guard: with a named repo, only an input file of that repo is used" {
  far_setup 300
  # x/y の 288 の入力ファイルは使わない（使えば session-records の 266 が足されて止まる）
  ( cd "$FAR" && bash "$G/scripts/pr-token-inputs.sh" --repo x/y --record 288 --session-records "$SESSIONS" ) >/dev/null
  far_guard "$FAR" 'W: impl for o/r#288'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # o/r の入力ファイルは、作業ディレクトリが x/y でも使う
  ( cd "$FAR" && bash "$G/scripts/pr-token-inputs.sh" --repo o/r --record 288 --session-records "$SESSIONS" ) >/dev/null
  far_guard "$FAR" 'W: impl for o/r#288'
  [ "$status" -eq 2 ]
  grep -qF '"total_tokens": 416' <<<"$stderr"
}

@test "pr-token guard: a description naming two repositories passes and adds the reason to the context" {
  far_setup 100
  far_guard "$FAR" 'W: o/r#288 and x/y#5'
  [ "$status" -eq 0 ]
  grep -qF 'PR トークンを測れなかった' <<<"$output"
  [ ! -e "$WORK/gh.log" ]
}

@test "pr-token guard: a missing part in the measurement passes and adds the reason to the context" {
  far_setup 900
  far_agent vague 'W: impl for #288' "$FAR" 'see o/r#7' 30
  far_guard "$FAR" 'W: impl for o/r#288'
  [ "$status" -eq 0 ]
  grep -qF 'PR トークンを測れなかった' <<<"$output"
  grep -qF 'unattributed' <<<"$output"
}

@test "repo: with --repo, agents started from another repository are counted when the target is named" {
  far_setup
  far_agent d1 'W: impl for o/r#288' "$FAR" hi 1000
  far_agent d2 'W: impl for #288' "$FAR" 'record: https://github.com/o/r/issues/288' 2000
  far_agent d3 'W: impl for #288' "$FAR" 'my own work' 40000
  far_agent d4 'W: impl for x/y#288' "$REPO" hi 50000
  for dir in "$REPO" "$FAR" "$WORK"; do
    cd "$dir"
    run --separate-stderr "$SCRIPT" 288 --repo o/r --projects "$PROJECTS"
    # 対象の作業ツリーの legacy 100 + 1000 + 2000
    [ "$status" -eq 0 ] || { echo "dir=$dir $output $stderr"; return 1; }
    [ "$(j 'd["claude_tokens"]')" = 3100 ]
    [ "$(j 'd["unattributed"]')" = 0 ]
  done
}

@test "repo: an agent that may belong to the target is reported as unattributed with exit 1, and over the cap stays exit 2" {
  far_setup
  far_agent v1 'W: impl for #288' "$FAR" 'record: o/r#2880' 1000
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --repo o/r --projects "$PROJECTS"
  [ "$status" -eq 1 ]
  [ "$(j 'd["claude_tokens"]')" = 100 ]
  [ "$(j 'd["unattributed"]')" = 1 ]
  grep -qF 'unattributed' <<<"$stderr"
  run --separate-stderr "$SCRIPT" 288 --repo o/r --cap 50 --projects "$PROJECTS"
  [ "$status" -eq 2 ]
  # 作業ディレクトリが消えた役は、名指しが無ければ今までどおり unresolved
  rm -f "${PROJECTS}/proj/sess1/subagents/agent-v1".*
  far_agent v2 'W: impl for #288' "$GONE" 'record: o/r#2880' 1000
  run --separate-stderr "$SCRIPT" 288 --repo o/r --projects "$PROJECTS"
  [ "$status" -eq 0 ]
  [ "$(j 'd["unresolved"]')" = 1 ]
}

@test "pr-token guard: outside git, an input file next to the hook process is not picked up" {
  far_setup 50
  mkdir -p "$WORK/nogit" "$WORK/stray/dev-workflow/pr-token-inputs"
  # hook のプロセスの作業ディレクトリに、余分な番号を持つ入力ファイルがある（読むと numbers が変わる）
  echo '{"repo":"o/r","record":288,"numbers":[288,999]}' > "$WORK/stray/dev-workflow/pr-token-inputs/288.json"
  cp "$WORK/stray/dev-workflow/pr-token-inputs/288.json" "$WORK/stray/288.json"
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Agent","tool_input":{"description":"W: o/r#288"},"cwd":sys.argv[1]}))' "$WORK/nogit" > "$WORK/payload.json"
  cd "$WORK/stray"
  run --separate-stderr bash "$G/scripts/pr-token-guard.sh" < "$WORK/payload.json"
  [ "$status" -eq 2 ]
  grep -qF '"records": [288]' <<<"$stderr"
}

# far_setup のあと、o/r の #288 を REPO から測る。$1=期待する exit $2=claude_tokens $3=unattributed $4=unresolved
far_measure() {
  cd "$REPO"
  run --separate-stderr "$SCRIPT" 288 --repo o/r --projects "$PROJECTS"
  [ "$status $(j 'd["claude_tokens"]') $(j 'd["unattributed"]') $(j 'd["unresolved"]')" = "$1 $2 $3 $4" ] || { echo "$status $output"; return 1; }
}

@test "repo: a broken line before the first prompt does not hide the named target" {
  far_setup
  far_agent b1 'W: impl for #288' "$FAR" 'record: https://github.com/o/r/issues/288' 1000
  f="${PROJECTS}/proj/sess1/subagents/agent-b1.jsonl"
  # 壊れた行・オブジェクトでない行と、本文が空になる利用者行（空文字列・空の配列・文字列の text が無い配列）
  { echo '{"type":'; echo '[]'
    for c in '""' '[]' '[{"type":"text","text":null},{"type":"tool_result","content":"x"}]'; do
      printf '{"type":"user","message":{"role":"user","content":%s}}\n' "$c"
    done
    cat "$f"; } > "$f.new"
  mv "$f.new" "$f"
  far_measure 0 1100 0 0
}

@test "repo: only GitHub remotes identify the target, including ssh host aliases" {
  far_setup
  far_agent h1 'W: impl for #288' "$FAR" hi 1000
  for url in https://github.example.test/o/r.git git@github.example.test:o/r.git https://gitlab.com/o/r.git; do
    git -C "$FAR" remote set-url origin "$url"
    far_measure 0 100 0 0 || { echo "url=$url"; return 1; }
  done
  for url in https://github.com/o/r https://user@github.com/o/r.git git@github.com:o/r.git ssh://git@github.com/o/r.git git@github.com-work:o/r.git github-work:o/r.git; do
    git -C "$FAR" remote set-url origin "$url"
    far_measure 0 1100 0 0 || { echo "url=$url"; return 1; }
  done
}

@test "repo: an agent in a remaining non-git directory that mentions the target is unattributed" {
  far_setup
  mkdir "$WORK/nogit"
  far_agent n1 'W: impl for #288' "$WORK/nogit" 'see o/r#7' 1000
  far_measure 1 100 1 0
}

@test "repo: a number named for another repository is not counted through its bare repetition" {
  far_setup
  far_agent t1 'W: x/y#288 and o/r#5 (#288)' "$REPO" hi 1000
  far_measure 0 100 0 0
}

@test "repo: a longer repository name does not count as a mention of the target" {
  far_setup
  far_agent l1 'W: impl for #288' "$FAR" 'record: https://github.com/o/r.extra/issues/288 and o/r-2 and o/r.github' 1000
  far_measure 0 100 0 0
  far_agent l2 'W: impl for #288' "$FAR" 'clone https://github.com/o/r.git' 1000
  far_measure 1 100 1 0
}
