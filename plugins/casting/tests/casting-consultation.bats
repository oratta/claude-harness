#!/usr/bin/env bats
#
# casting-consultation-protocol: 論点相談・仲裁プロトコルの構造要件
# spec: openspec/changes/casting-consultation-arbitration/specs/casting-consultation-protocol/spec.md
#   Requirement: policy 文書テンプレートの人格ブロック形式 / 観点スペシャリスト subagent の定義 /
#                仲裁 subagent の入力契約 / 相談・仲裁の運用手順と事後報告フォーマット /
#                判例台帳への人格名帰属と実例
# spec: openspec/changes/casting-consultation-arbitration/specs/casting-catalog/spec.md
#   Requirement: 常時ロード層の返信前チェック rule（手順④の相談・仲裁分岐）
#
# 日本語語彙の照合は LC_ALL=C の grep -F のみを使う（awk のマルチバイト比較は禁止）。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REPO_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  POLICY_TMPL="${PLUGIN_DIR}/templates/policy.md"
  SPECIALIST="${PLUGIN_DIR}/agents/casting-specialist.md"
  ARBITER="${PLUGIN_DIR}/agents/casting-arbiter.md"
  PLUGIN_JSON="${PLUGIN_DIR}/.claude-plugin/plugin.json"
  SKILL="${PLUGIN_DIR}/skills/casting/SKILL.md"
  RULE="${REPO_ROOT}/rules/perspective-casting.md"
  PRECEDENTS_TMPL="${PLUGIN_DIR}/templates/precedents.md"
  REPO_PRECEDENTS="${REPO_ROOT}/.claude/casting/precedents.md"
}

# --- 受け入れ条件1: policy テンプレートに人格ブロックの形式が定義されている ---

@test "policy template: exists with perspective and catalog_version front matter" {
  [ -f "$POLICY_TMPL" ]
  head -5 "$POLICY_TMPL" | LC_ALL=C grep -q '^perspective:'
  head -5 "$POLICY_TMPL" | LC_ALL=C grep -qx 'catalog_version: 1'
}

@test "policy template: judgment criteria section is the source of truth, persona is a container" {
  LC_ALL=C grep -qF -- "## 判断基準" "$POLICY_TMPL"
  LC_ALL=C grep -qF -- "人格は判断基準の入れ物であって代替ではない" "$POLICY_TMPL"
}

# --- 受け入れ条件2: スペシャリスト・仲裁のサブエージェント定義 ---

@test "specialist: exists with mid-tier model and read-only tools" {
  [ -f "$SPECIALIST" ]
  LC_ALL=C grep -qx 'model: sonnet' "$SPECIALIST"
  LC_ALL=C grep -qx 'tools: Read, Grep, Glob, WebFetch' "$SPECIALIST"
}

@test "arbiter: exists with top-tier model" {
  [ -f "$ARBITER" ]
  LC_ALL=C grep -qx 'model: fable' "$ARBITER"
}

@test "arbiter: tools frontmatter grants Read only, nothing else" {
  LC_ALL=C grep -qx 'tools: Read' "$ARBITER"
  [ "$(LC_ALL=C grep -c '^tools:' "$ARBITER" | tr -d ' ')" -eq 1 ]
}

@test "arbiter: frontmatter omits CLAUDE.md" {
  [ "$(LC_ALL=C grep -c '^omitClaudeMd: true' "$ARBITER" | tr -d ' ')" -eq 1 ]
}

@test "plugin.json: registers both agents" {
  LC_ALL=C grep -qF -- '"./agents/casting-specialist.md"' "$PLUGIN_JSON"
  LC_ALL=C grep -qF -- '"./agents/casting-arbiter.md"' "$PLUGIN_JSON"
}

# --- 受け入れ条件3: 事後報告フォーマットの定義と実例1件 ---

@test "skill: consultation section defines the trigger and the report format" {
  LC_ALL=C grep -qF -- "論点相談・仲裁" "$SKILL"
  # 発火点＝主へのエスカレーション文面を書き始めた瞬間の宛先チェック
  LC_ALL=C grep -qF -- "書き始めた瞬間" "$SKILL"
  # 事後報告フォーマットの5要素
  for f in "論点" "主張" "裁定" "根拠" "判例リンク"; do
    LC_ALL=C grep -qF -- "$f" "$SKILL"
  done
}

@test "skill: consultation fans out to every agent-held perspective" {
  LC_ALL=C grep -qF -- "担い手がエージェントの観点すべて" "$SKILL"
  LC_ALL=C grep -qF -- "並行" "$SKILL"
}

@test "skill: a single dissent, including between specialists, triggers arbitration" {
  LC_ALL=C grep -qF -- "誰か1人でも" "$SKILL"
  LC_ALL=C grep -qF -- "スペシャリスト同士" "$SKILL"
}

@test "skill: out-of-scope or missing policy escalates to the owner" {
  LC_ALL=C grep -qF -- "判断基準の範囲外" "$SKILL"
  LC_ALL=C grep -qF -- "policy 不在" "$SKILL"
  LC_ALL=C grep -qF -- "読み取り不能" "$SKILL"
  LC_ALL=C grep -qF -- "主へ上げる" "$SKILL"
}

@test "specialist: missing or unreadable policy is reported, not improvised" {
  LC_ALL=C grep -qF -- "policy 不在" "$SPECIALIST"
  LC_ALL=C grep -qF -- "読み取り不能" "$SPECIALIST"
}

# 手順の中身は rules/perspective-casting.md から skills/casting/SKILL.md へ移した（issue #260）。
# rule は 5 手順の見出しと skill へのポインタだけを持つので、中身の照合先は SKILL.md。
@test "skill: step 4 escalates out-of-scope replies to the owner" {
  LC_ALL=C grep -qF -- "範囲外" "$SKILL"
  LC_ALL=C grep -qF -- "policy 不在" "$SKILL"
}

# --- 受け入れ条件4: 担い手が主の観点が絡む論点は相談・仲裁に入らず主へ ---

@test "rule: step 4 branches to specialist consultation and arbitration" {
  LC_ALL=C grep -qF -- "観点スペシャリスト" "$RULE"
  LC_ALL=C grep -qF -- "仲裁" "$RULE"
  LC_ALL=C grep -qF -- "事後報告" "$SKILL"
}

@test "skill: issues touching an owner-held perspective bypass consultation and go to the owner" {
  LC_ALL=C grep -qF -- "担い手が主の観点が1つでも" "$SKILL"
  LC_ALL=C grep -qF -- "相談・仲裁に入らない" "$SKILL"
}

# --- 受け入れ条件4: 担い手が主の観点が絡む論点は相談・仲裁に入らず主へ ---

@test "rule: stays within 30 lines after the rewrite" {
  [ "$(wc -l < "$RULE" | tr -d ' ')" -le 30 ]
}

@test "skill: owner-held branch is stated ahead of consultation" {
  LC_ALL=C grep -qF -- "担い手が主の観点が1つでも" "$SKILL"
}
