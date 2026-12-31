#!/usr/bin/env bats
#
# dev-workflow-tripwire-session-hook: SessionStart hook によるトリップワイヤー常駐注入
#
# spec: dev-workflow-escalation-tripwires（SessionStart hook 要件）

setup() {
  unset DEVELOP_ROLE
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  HOOKS_JSON="${PLUGIN_DIR}/hooks/hooks.json"
  SCRIPT="${PLUGIN_DIR}/scripts/session-tripwires.sh"
  TEMPLATE="${PLUGIN_DIR}/templates/escalation-tripwires.md"
  TMPDIR_EMPTY="$(mktemp -d)"
  # memory-tripwire.sh が開発者のメモリを読んで本物の gh を呼び、実ホームに控えを書かないように向け先を替える（#1661）
  export DEV_WORKFLOW_MEMORY_DIR="${TMPDIR_EMPTY}/no-memory"
  export DEV_WORKFLOW_MEMORY_PATCHES_CACHE="${TMPDIR_EMPTY}/patches-cache.tsv"
  # 導出は active スロットの実効値（レジストリ・セッション記録・snapshot）を読み、hook は probe も
  # 走らせるので、実環境の ~/.claude と実行中セッションのアカウントを読まないよう一時ディレクトリへ向ける
  export CLAUDE_ACCOUNTS_FILE="${TMPDIR_EMPTY}/accounts.json"
  export USAGE_SESSIONS_DIR="${TMPDIR_EMPTY}/.usage-sessions"
  export USAGE_PROBE_STATE="${TMPDIR_EMPTY}/.usage-probe-state"
  export USAGE_PROBE_LOCK="${TMPDIR_EMPTY}/.usage-probe.lock"
  # 個別に上書きしないテストでも実 API を叩かず、実環境の ~/.claude/.usage-snapshot を書かない
  export USAGE_SNAPSHOT="${TMPDIR_EMPTY}/nonexistent-snapshot.json"
  export USAGE_PROBE_RESPONSE_FILE="${TMPDIR_EMPTY}/nonexistent.json"
  unset CLAUDE_SECURESTORAGE_CONFIG_DIR
}

teardown() {
  rm -rf "$TMPDIR_EMPTY"
}

@test "hooks.json: exists and parses" {
  [ -f "$HOOKS_JSON" ]
  python3 -c "import json;json.load(open('$HOOKS_JSON'))"
}

@test "hooks.json: has SessionStart entry with matcher and CLAUDE_PLUGIN_ROOT command" {
  python3 - "$HOOKS_JSON" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
entries = d["hooks"]["SessionStart"]
e = entries[0]
assert e["matcher"] == "startup|clear|compact", e.get("matcher")
cmd = e["hooks"][0]["command"]
assert e["hooks"][0]["type"] == "command"
assert "${CLAUDE_PLUGIN_ROOT}" in cmd, cmd
assert "session-tripwires.sh" in cmd, cmd
PY
}

@test "script: is executable" {
  [ -x "$SCRIPT" ]
}

@test "script: outputs SessionStart hookSpecificOutput.additionalContext containing the tripwire section" {
  run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" "$SCRIPT"
  [ "$status" -eq 0 ]
  python3 - "$output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
# Claude Code はトップレベルの additionalContext を SessionStart の文脈に足さない（#1673）
assert "additionalContext" not in d, sorted(d)
h = d["hookSpecificOutput"]
assert h["hookEventName"] == "SessionStart", h.get("hookEventName")
ctx = h["additionalContext"]
for kw in ("昇格トリップワイヤー", "規模超過", "失敗ループ", "仕様の発明"):
    assert kw in ctx, kw
PY
  # 受け入れ条件と同じ判定（jq が無い環境では上の python の判定だけで見る）
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$output" | jq -e '.hookSpecificOutput.hookEventName=="SessionStart" and (.hookSpecificOutput.additionalContext|length>0)' >/dev/null
  fi
}

@test "script: a missing template does not block the session and is told on one stderr line" {
  run env CLAUDE_PLUGIN_ROOT="$TMPDIR_EMPTY" "$SCRIPT"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == "[dev-workflow session-tripwires] 効いていない: "* ]] || return 1
}

@test "script: a table row whose context limits the hook cannot use is told at session start, unless the tripwire is off" {
  local copy="${TMPDIR_EMPTY}/copy" row metric
  mkdir -p "$copy"
  cp -R "${PLUGIN_DIR}/scripts" "${PLUGIN_DIR}/references" "${PLUGIN_DIR}/templates" "$copy/"
  notice_of() { python3 -c 'import json, sys; print(json.loads(sys.argv[1]).get("systemMessage", ""))' "$1"; }
  for row in fallback $(python3 -c 'import json, sys; print(*json.load(open(sys.argv[1]))["models"])' "${PLUGIN_DIR}/references/token-thresholds.json"); do
    for metric in context_cap context_hard_cap; do
      python3 - "${PLUGIN_DIR}/references/token-thresholds.json" "${copy}/references/token-thresholds.json" "$row" "$metric" <<'PY'
import json, sys
src, dest, row, metric = sys.argv[1:]
d = json.load(open(src))
(d["fallback"] if row == "fallback" else d["models"][row])[metric]["value"] = 0
json.dump(d, open(dest, "w"))
PY
      # 環境変数の上書きは確かめに使わない（表の異常を隠さない）
      run env CLAUDE_PLUGIN_ROOT="$copy" DEV_WORKFLOW_CONTEXT_CAP=150000 DEV_WORKFLOW_CONTEXT_HARD_CAP=220000 "${copy}/scripts/session-tripwires.sh"
      [ "$status" -eq 0 ]
      [[ "$(notice_of "$output")" == *コンテキストの上限の判定*"$row"*"$metric"* ]] || { echo "$row $metric: $output"; return 1; }
    done
  done
  run env CLAUDE_PLUGIN_ROOT="$copy" DEV_WORKFLOW_CONTEXT_TRIPWIRE=off "${copy}/scripts/session-tripwires.sh"
  [ "$status" -eq 0 ]
  [ -z "$(notice_of "$output")" ]
}

# このスクリプトは毎セッション残量モードの「効果」文をコンテキストに注入するので、
# 旧方針（Fable を事前分類の fable 行 / verify・checkpoint で使う）が残っていると、
# ガード（scripts/agent-model-guard.sh）が deny する指示を全セッションに配り続けることになる。
# spec: dev-workflow-model-escalation-policy
@test "script: a missing or broken token_thresholds.py or its table is told at session start, unless the tripwire is off" {
  local copy="${TMPDIR_EMPTY}/copy" how
  start() { env "$@" CLAUDE_PLUGIN_ROOT="$copy" "${copy}/scripts/session-tripwires.sh"; }
  # $1=出力の JSON → systemMessage（無ければ空）。文脈が出ていることも確かめる
  told_at_start() { python3 -c '
import json, sys
d = json.loads(sys.argv[1])
assert "昇格トリップワイヤー" in d["hookSpecificOutput"]["additionalContext"], d
print(d.get("systemMessage", ""))' "$1"; }
  for how in intact part-missing part-broken part-empty table-missing table-broken; do
    rm -rf "$copy"; mkdir -p "$copy"
    cp -R "${PLUGIN_DIR}/scripts" "${PLUGIN_DIR}/references" "${PLUGIN_DIR}/templates" "$copy/"
    find "$copy" -name __pycache__ -prune -exec rm -rf {} +
    case "$how" in
      part-missing) rm "${copy}/scripts/token_thresholds.py" ;;
      part-broken) printf 'raise RuntimeError("broken")\n' > "${copy}/scripts/token_thresholds.py" ;;
      part-empty) : > "${copy}/scripts/token_thresholds.py" ;;
      table-missing) rm "${copy}/references/token-thresholds.json" ;;
      table-broken) printf '{' > "${copy}/references/token-thresholds.json" ;;
    esac
    run start
    [ "$status" -eq 0 ]
    if [ "$how" = intact ]; then
      [ -z "$(told_at_start "$output")" ]
      # 環境変数の不正は部品の故障ではないので、開始時には知らせない
      run start DEV_WORKFLOW_CONTEXT_CAP=bad
      [ -z "$(told_at_start "$output")" ]
      continue
    fi
    [[ "$(told_at_start "$output")" == "[dev-workflow session-tripwires] 効いていない: "*コンテキストの上限の判定*（*） ]] || { echo "$how: $output"; return 1; }
    run start DEV_WORKFLOW_CONTEXT_TRIPWIRE=off
    [ "$status" -eq 0 ]
    [ -z "$(told_at_start "$output")" ] || { echo "off $how"; return 1; }
  done
}

@test "injection: budget-mode effects route Fable through the decider type, not the retired fable row" {
  ctx_of() {  # $1=FABLE_BUDGET_MODE
    run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" FABLE_BUDGET_MODE="$1" \
        USAGE_SNAPSHOT="${TMPDIR_EMPTY}/nonexistent.json" \
        USAGE_PROBE_RESPONSE_FILE="${TMPDIR_EMPTY}/nonexistent.json" "$SCRIPT"
    [ "$status" -eq 0 ]
    python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output"
  }
  for mode in abundant conserve; do
    out="$(ctx_of "$mode")"
    echo "$out" | grep -qF 'dev-workflow:decider'
    # 旧方針の文言（決める役の種別を経由せず Fable を使わせるもの）は注入しない
    ! echo "$out" | grep -qF '事前分類の fable 行' || return 1
    ! echo "$out" | grep -qF 'Fable は verify / checkpoint のみ' || return 1
    ! echo "$out" | grep -qF 'solo=Opus' || return 1
  done
  # 実行役の上限が opus であることも conserve の効果文に残す
  echo "$(ctx_of conserve)" | grep -qF 'opus 止まり'
}

# 共有枠モードの効果の文は decision-criteria の優先順位の表の共有枠モードの行と model-tier-resolution の
# 「残量モードを格に適用する」に合わせる。最安の役（haiku）を上げる読み方をさせない（#1622）。
# spec: dev-workflow-escalation-tripwires / dev-workflow-execution-strategy
@test "injection: shared-mode effects follow the tier rule and never raise the cheapest roles" {
  effect_of() {  # $1=SHARED_BUDGET_MODE → その効果の行
    run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" SHARED_BUDGET_MODE="$1" "$SCRIPT"
    [ "$status" -eq 0 ] || return 1
    python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output" \
      | grep -F -- "- $1 の効果:"
  }
  line="$(effect_of depleted)"
  [ -n "$line" ] || return 1
  echo "$line" | grep -qF "最安の役（explore と summarize）はそのまま" || return 1
  echo "$line" | grep -qF "中位（sonnet）が上限" || return 1
  echo "$line" | grep -qF "昇格なし" || return 1
  ! echo "$line" | grep -qF "固定" || return 1
  line="$(effect_of throttled)"
  echo "$line" | grep -qF "中位（sonnet）に落とし" || return 1
  echo "$line" | grep -qF "上限は上位（opus）" || return 1
  echo "$line" | grep -qF "最安の役（explore と summarize）はそのまま" || return 1
  line="$(effect_of ok)"
  echo "$line" | grep -qF "制約なし" || return 1
  echo "$line" | grep -qF "W=sonnet、R1=opus、G=sonnet"
}

@test "injection: Fable-mode effects keep the role table defaults and the opus cap" {
  effect_of() {  # $1=FABLE_BUDGET_MODE → その効果の行
    run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" FABLE_BUDGET_MODE="$1" "$SCRIPT"
    [ "$status" -eq 0 ] || return 1
    python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output" \
      | grep -F -- "- $1 の効果:"
  }
  line="$(effect_of conserve)"
  echo "$line" | grep -qF "W=sonnet、R1=opus、G=sonnet" || return 1
  echo "$line" | grep -qF "事前分類" || return 1
  echo "$line" | grep -qF "opus 止まり" || return 1
  echo "$(effect_of reserve)" | grep -qF "上限は上位（opus）" || return 1
  line="$(effect_of exhausted)"
  echo "$line" | grep -qF "Fable を一切使わず" || return 1
  echo "$line" | grep -qF "上限は上位（opus）"
}

# ---- active スロットの実効値からの導出 ----
# spec: dev-workflow-escalation-tripwires（自動導出注入）/ usage-session-records（実効値の規則）

ctx_at() {  # $1=snapshot $2=now → additionalContext
  run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" USAGE_SNAPSHOT="$1" \
      USAGE_PROBE_RESPONSE_FILE="${TMPDIR_EMPTY}/nonexistent.json" \
      USAGE_PROBE_NOW="$2" "$SCRIPT"
  [ "$status" -eq 0 ] || return 1
  python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output"
}

@test "derivation: the active slot's values drive the mode, not the top-level mirror or other slots" {
  work="$(mktemp -d)"
  now=1000000000
  resets=$(( now + 2 * 86400 ))   # 週経過 ≈ 71%
  cat > "$CLAUDE_ACCOUNTS_FILE" <<JSON
{ "schema": 1, "accounts": [ { "id": "a", "label": "A", "securestorage": null },
                             { "id": "b", "label": "B", "securestorage": "/tmp/cb" } ] }
JSON
  # トップレベルのミラーと非 active スロットは別の値（95%）を持つ。導出に使えば exhausted になる
  cat > "${work}/snap.json" <<JSON
{ "schema": 2, "active": "a", "fetched_at": ${now},
  "fable_weekly_pct": 95, "fable_active": true,
  "weekly_all_pct": 95, "weekly_resets_at": "iso", "weekly_resets_epoch": ${resets},
  "accounts": {
    "a": { "label": "A", "securestorage": null, "fetched_at": ${now},
           "five_hour_pct": 55, "five_hour_resets_at": "iso", "five_hour_resets_epoch": ${now},
           "weekly_all_pct": 55, "weekly_resets_at": "iso", "weekly_resets_epoch": ${resets},
           "fable_weekly_pct": 30, "fable_active": true },
    "b": { "label": "B", "securestorage": "/tmp/cb", "fetched_at": ${now},
           "five_hour_pct": 3, "five_hour_resets_at": "iso", "five_hour_resets_epoch": ${now},
           "weekly_all_pct": 1, "weekly_resets_at": "iso", "weekly_resets_epoch": ${resets},
           "fable_weekly_pct": 95, "fable_active": false }
  } }
JSON
  out="$(ctx_at "${work}/snap.json" "$now")"
  # 30% <= 週経過 71% → abundant。トップレベルや非 active スロットの 95% に引きずられない
  echo "$out" | grep -q "FABLE_BUDGET_MODE: abundant" || return 1
  # 導出行だけを見る。テンプレ本文（reserve 説明）が語彙として "exhausted" を含むため、
  # additionalContext 全体への素朴な grep は常に真になり検査にならない
  ! echo "$out" | grep -q "現在の FABLE_BUDGET_MODE: exhausted" || return 1
  # Fable 残量% は 100 - 30 = 70
  echo "$out" | grep -qF "使用 30% / 残 70%" || return 1
  echo "$out" | grep -q "SHARED_BUDGET_MODE: ok（自動導出）"
  rm -rf "$work"
}

@test "derivation: a session record alone derives a depleted shared mode" {
  now=1000000000
  mkdir -p "$USAGE_SESSIONS_DIR"
  printf '{"schema":1,"key":"default","observed_at":%s,"five_hour_pct":10,"five_hour_resets_epoch":null,"weekly_all_pct":95,"weekly_resets_epoch":%s}\n' \
    "$((now - 60))" "$((now + 2 * 86400))" > "${USAGE_SESSIONS_DIR}/default.json"
  out="$(ctx_at "${TMPDIR_EMPTY}/missing.json" "$now")"
  echo "$out" | grep -q "SHARED_BUDGET_MODE: depleted（自動導出）" || return 1
  echo "$out" | grep -q "全モデル週次: 使用 95%"
}

@test "derivation: an old snapshot's Fable value past its reset reads as 0%" {
  now=1000000000
  cat > "${TMPDIR_EMPTY}/snap.json" <<JSON
{ "schema": 2, "accounts": { "default": { "fetched_at": $(( now - 2 * 86400 )),
  "weekly_all_pct": 50, "weekly_resets_epoch": $(( now - 3600 )),
  "fable_weekly_pct": 95, "fable_active": true } } }
JSON
  out="$(ctx_at "${TMPDIR_EMPTY}/snap.json" "$now")"
  # 導出行だけを見る。テンプレ本文（reserve 説明）が語彙として "exhausted" を含むため、
  # additionalContext 全体への素朴な grep は常に真になり検査にならない
  ! echo "$out" | grep -q "現在の FABLE_BUDGET_MODE: exhausted" || return 1
  echo "$out" | grep -q "FABLE_BUDGET_MODE: abundant（自動導出）" || return 1
  echo "$out" | grep -qF "使用 0% / 残 100%"
}

@test "derivation: shared budget mode comes from weekly_all_pct and is independent of the Fable mode" {
  work="$(mktemp -d)"
  now=1000000000
  resets=$(( now + 2 * 86400 ))   # 週経過 ≈ 71%
  mk() {  # $1=file $2=fable_pct $3=all_pct
    cat > "$1" <<JSON
{ "schema": 2, "accounts": { "default": { "fetched_at": ${now}, "fable_weekly_pct": $2,
  "fable_active": true, "weekly_all_pct": $3, "weekly_resets_at": "iso",
  "weekly_resets_epoch": ${resets} } } }
JSON
  }
  ctx_of() {
    run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" USAGE_SNAPSHOT="$1" \
        USAGE_PROBE_RESPONSE_FILE="${work}/nonexistent.json" \
        USAGE_PROBE_NOW="$now" "$SCRIPT"
    [ "$status" -eq 0 ]
    python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output"
  }
  # Fable は余っている（abundant）のに全モデル枠は週経過より速い → throttled が下限を決める
  mk "${work}/a.json" 30 80
  out="$(ctx_of "${work}/a.json")"
  echo "$out" | grep -q "FABLE_BUDGET_MODE: abundant"
  echo "$out" | grep -q "SHARED_BUDGET_MODE: throttled"
  echo "$out" | grep -q "全モデル週次: 使用 80%"
  # 全モデル枠 90% 超 → depleted
  mk "${work}/b.json" 30 95
  echo "$(ctx_of "${work}/b.json")" | grep -q "SHARED_BUDGET_MODE: depleted"
  # 週経過以下 → ok
  mk "${work}/c.json" 30 40
  echo "$(ctx_of "${work}/c.json")" | grep -q "SHARED_BUDGET_MODE: ok"
  # 明示 env が勝つ
  run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" USAGE_SNAPSHOT="${work}/c.json" SHARED_BUDGET_MODE=depleted \
      USAGE_PROBE_RESPONSE_FILE="${work}/nonexistent.json" USAGE_PROBE_NOW="$now" "$SCRIPT"
  echo "$output" | grep -q "depleted（明示 env）"
  # コンテキスト上限の案内が載る
  echo "$out" | grep -q "op:context-refresh"
  rm -rf "$work"
}

# ---- 式は usage_view.py の 1 か所（spec: dev-workflow-escalation-tripwires「SessionStart で残量モードを自動導出注入」） ----
# session-tripwires.sh を一時領域の scripts に写して走らせる。usage_view.py はスクリプト自身の
# ディレクトリから読むので、CLAUDE_PLUGIN_ROOT は実物のままでも写した側の usage_view.py が使われる。

copied_ctx() {  # $1=写した scripts ディレクトリ、残りは env の追加 → additionalContext
  local dir="$1"; shift
  run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" "$@" "${dir}/session-tripwires.sh"
  [ "$status" -eq 0 ] || return 1
  python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output"
}

@test "derivation: the modes come from usage_view.py next to the script, not a copy of the formula" {
  dir="${TMPDIR_EMPTY}/scripts"
  mkdir -p "$dir"
  cp "$SCRIPT" "$dir/"
  # 実効値は空（自前で導けば conserve / ok）なのに、偽物は reserve / throttled を返す
  cat > "${dir}/usage_view.py" <<'FAKE'
def build_view(**kwargs):
    return {"now": 0, "active": "default", "accounts": {"default": {}}}

def elapsed_pct(resets_epoch, now):
    return None

def budget_mode_details(slot, now, environ=None):
    return {"fable": {"mode": "reserve", "shown": "reserve", "source": "偽物"},
            "shared": {"mode": "throttled", "shown": "throttled", "source": "偽物"}}
FAKE
  out="$(copied_ctx "$dir")" || return 1
  echo "$out" | grep -qF "現在の FABLE_BUDGET_MODE: reserve（偽物）" || return 1
  echo "$out" | grep -qF "SHARED_BUDGET_MODE: throttled（偽物）"
}

@test "derivation: without a loadable usage_view.py the defaults show and the explicit env is not read" {
  dir="${TMPDIR_EMPTY}/scripts"
  mkdir -p "$dir"
  cp "$SCRIPT" "$dir/"
  for broken in missing raises; do
    rm -f "${dir}/usage_view.py"
    if [ "$broken" = raises ]; then
      printf 'raise RuntimeError("broken")\n' > "${dir}/usage_view.py"
    fi
    out="$(copied_ctx "$dir" FABLE_BUDGET_MODE=exhausted SHARED_BUDGET_MODE=depleted)" || return 1
    echo "$out" | grep -qF "現在の FABLE_BUDGET_MODE: conserve（既定（usage_view.py を読めない））" || return 1
    echo "$out" | grep -qF "SHARED_BUDGET_MODE: ok（既定（usage_view.py を読めない））" || return 1
    # 昇格トリップワイヤー節は従来どおり載る
    echo "$out" | grep -q "^## 昇格トリップワイヤー" || return 1
  done
}

@test "derivation: unknown explicit values are shown as written with the safe-side effect" {
  run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" FABLE_BUDGET_MODE=foo SHARED_BUDGET_MODE=bar "$SCRIPT"
  [ "$status" -eq 0 ]
  out="$(python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output")"
  echo "$out" | grep -qF "現在の FABLE_BUDGET_MODE: foo（明示 env）" || return 1
  echo "$out" | grep -qF "SHARED_BUDGET_MODE: bar（明示 env）" || return 1
  echo "$out" | grep -F -- "- foo の効果:" | grep -qF "conserve 相当" || return 1
  echo "$out" | grep -F -- "- bar の効果:" | grep -qF "throttled 相当"
}

# 注入文はエージェントがファイルを開かずに受け取る唯一の面なので、正本への参照だけでなく
# 「正本を読むまで手渡さない」のガード 1 行を持たなければならない
# （spec: dev-workflow-execution-strategy の MUST）。純粋なポインタにすると、失敗の形が
# 「古い規則を適用する」から「規則を知らないまま即興する」に変わる。2026-09 の二重 spawn
# 事故の直接原因は即興だった。条件・書式・手順そのものはここに再掲しない
# （正本: skills/develop/references/decision-criteria.md「コンテキスト上限（サブエージェントの手渡し）」）。
@test "injection: the resident rule text points at the single source and carries the read-first guard" {
  work="$(mktemp -d)"
  run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" USAGE_SNAPSHOT="${work}/missing.json" \
      USAGE_PROBE_RESPONSE_FILE="${work}/nonexistent.json" "$SCRIPT"
  [ "$status" -eq 0 ]
  out="$(python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output")"
  # additionalContext 全体ではなく注入行そのものを見る。全体で見ると、同じ文字列を持つ
  # トリップワイヤーテンプレートが連結されているため、注入行が旧文言のままでも緑になる
  line="$(echo "$out" | grep -F 'サブエージェントのコンテキスト上限:')"
  [ -n "$line" ]
  echo "$line" | grep -qF "decision-criteria.md"
  echo "$line" | grep -qF "コンテキスト上限（サブエージェントの手渡し）"
  echo "$line" | grep -qF "正本を読むまで手渡さない"
  rm -rf "$work"
}

@test "derivation: neither snapshot nor record → SHARED_BUDGET_MODE ok (fail-open) while the Fable mode stays conserve" {
  work="$(mktemp -d)"
  run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" USAGE_SNAPSHOT="${work}/missing.json" \
      USAGE_PROBE_RESPONSE_FILE="${work}/nonexistent.json" "$SCRIPT"
  [ "$status" -eq 0 ]
  out="$(python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output")"
  echo "$out" | grep -q "FABLE_BUDGET_MODE: conserve"
  echo "$out" | grep -q "SHARED_BUDGET_MODE: ok（既定（usage データなし））"
  rm -rf "$work"
}

@test "hooks.json: PreToolUse entry wires agent-model-guard.sh on the Agent and Workflow matcher" {
  python3 - "$HOOKS_JSON" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
e = d["hooks"]["PreToolUse"][0]
assert e["matcher"] == "Agent|Workflow", e.get("matcher")
cmd = e["hooks"][0]["command"]
assert e["hooks"][0]["type"] == "command"
assert "${CLAUDE_PLUGIN_ROOT}" in cmd and "agent-model-guard.sh" in cmd, cmd
PY
}

@test "role: SessionStart JSON contains exactly the explicit budget text for every role" {
  local root role scope expected
  local -a scope_env
  for root in "$PLUGIN_DIR" "$TMPDIR_EMPTY"; do
    run env CLAUDE_PLUGIN_ROOT="$root" FABLE_BUDGET_MODE=abundant SHARED_BUDGET_MODE=throttled TRIPWIRES_SCOPE=subagent-budget "$SCRIPT"
    [ "$status" -eq 0 ]
    expected="$output"
    [[ "$expected" == *'FABLE_BUDGET_MODE: abundant（明示 env）'* ]] || return 1
    [[ "$expected" == *'SHARED_BUDGET_MODE: throttled（明示 env）'* ]] || return 1
    for role in worker reviewer decider unknown; do
      for scope in absent unknown; do
        if [ "$scope" = absent ]; then
          scope_env=(-u TRIPWIRES_SCOPE)
        else
          scope_env=(TRIPWIRES_SCOPE=unknown)
        fi
        run env "${scope_env[@]}" CLAUDE_PLUGIN_ROOT="$root" DEVELOP_ROLE="$role" FABLE_BUDGET_MODE=abundant SHARED_BUDGET_MODE=throttled "$SCRIPT" <<<'{"session_id":"main","text":"DEVELOP_ROLE=worker"}'
        [ "$status" -eq 0 ]
        python3 - "$output" "$expected" <<'CHECK'
import json,sys
obj=json.loads(sys.argv[1])
assert list(obj)==["hookSpecificOutput"]
h=obj["hookSpecificOutput"]
assert h=={"hookEventName":"SessionStart", "additionalContext":sys.argv[2]}, h
for bad in ("昇格トリップワイヤー", "subagent-context.sh", "op:context-refresh", "メモリ索引"):
    assert bad not in h["additionalContext"]
CHECK
      done
      run env CLAUDE_PLUGIN_ROOT="$root" DEVELOP_ROLE="$role" FABLE_BUDGET_MODE=abundant SHARED_BUDGET_MODE=throttled TRIPWIRES_SCOPE=subagent-budget "$SCRIPT"
      [ "$status" -eq 0 ]
      [ "$output" = "$expected" ]
    done
  done
}
@test "role: inherited main marker skips probe and memory but absent empty and body-only markers do not" {
  local root="$TMPDIR_EMPTY/root" mark
  mkdir -p "$root/scripts" "$root/templates"
  cp "$TEMPLATE" "$root/templates/escalation-tripwires.md"
  printf '#!/bin/sh\ntouch "%s/probe"\n' "$TMPDIR_EMPTY" > "$root/scripts/usage-probe.sh"
  printf '#!/bin/sh\ntouch "%s/memory"\necho memory-notice\n' "$TMPDIR_EMPTY" > "$root/scripts/memory-tripwire.sh"
  chmod +x "$root/scripts/"*.sh
  run env CLAUDE_PLUGIN_ROOT="$root" DEVELOP_ROLE=worker "$SCRIPT" <<<'{"session_id":"main"}'
  [ "$status" -eq 0 ]
  [[ "$output" != *memory-notice* ]] || return 1
  [ ! -e "$TMPDIR_EMPTY/probe" ]
  [ ! -e "$TMPDIR_EMPTY/memory" ]
  for mark in absent empty; do
    rm -f "$TMPDIR_EMPTY/probe" "$TMPDIR_EMPTY/memory"
    if [ "$mark" = absent ]; then unset DEVELOP_ROLE; else export DEVELOP_ROLE=; fi
    run env CLAUDE_PLUGIN_ROOT="$root" "$SCRIPT" <<<'{"text":"DEVELOP_ROLE=worker"}'
    [ "$status" -eq 0 ]
    [[ "$output" == *memory-notice* ]] || return 1
    [[ "$output" == *昇格トリップワイヤー* ]] || return 1
    [ -e "$TMPDIR_EMPTY/probe" ]
    [ -e "$TMPDIR_EMPTY/memory" ]
    run env CLAUDE_PLUGIN_ROOT="$TMPDIR_EMPTY" "$SCRIPT"
    [ "$status" -eq 1 ]
    [[ "$output" != *additionalContext* ]] || return 1
  done
}

# 「あと少し」を乗り換えない理由にしない決まりが、注入される節に残る（#2105）
@test "injection: the tripwire section forbids finishing instead of switching because it is almost done" {
  run env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" "$SCRIPT"
  [ "$status" -eq 0 ]
  python3 -c "import json,sys;print(json.loads(sys.argv[1])['hookSpecificOutput']['additionalContext'])" "$output" \
    | grep -qF '「あと少しで終わるから」を乗り換えない理由にしない'
}
