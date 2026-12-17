#!/usr/bin/env bats
# issue #1917: W の共通指示が、環境変数の読み方と hook に拒否されたときの報告を先に渡していることを固定する。
# 守備範囲: 入力は worker/common.md の「環境変数の読み方と hook の拒否」の節の文言。指示に従わないコマンドを
# 機械的に防ぐことや、Claude と Codex の作業役の違いはここでは見ない。
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  COMMON="$REPO_ROOT/plugins/dev-workflow/skills/develop/references/roles/worker/common.md"
  AGENT="$REPO_ROOT/plugins/dev-workflow/agents/worker.md"
}

# has <文字列> — 節にその文字列があること（[[ ]] は bash 3.2 で errexit が効かないので grep で判定する）。
has() {
  printf '%s\n' "$section" | grep -Fq -- "$1" || { echo "missing: $1" >&2; return 1; }
}

env_section() {
  awk '/^## 環境変数の読み方と hook の拒否/ {p=1; next} /^## / {p=0} p' "$COMMON"
}

@test "worker common reads env vars one by one with echo and not printenv or env" {
  local section
  section="$(env_section)"
  [ -n "$section" ]
  has '`printenv`'
  has '`env`'
  has 'echo "${名前:-unset}"'
  has '1 つずつ'
  has '非秘密'
}

@test "worker common reports the full rejected command and the rejection text" {
  local section
  section="$(env_section)"
  has 'コマンドの全文'
  has '拒否の文'
  has 'return'
  has '読み直して進めてよい'
}

@test "destructive git rejection rule stays unchanged and is not overridden" {
  local section
  section="$(env_section)"
  has '破壊的 git 操作'
  has '変えない'
  grep -F '破壊的 git 操作を hook に拒否されたら、打ち直さず作業を止め' "$AGENT"
}
