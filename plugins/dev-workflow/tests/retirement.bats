#!/usr/bin/env bats
#
# loops / longrun / lr の解散（issue #205, epic #208）の構造検証
#
# spec: loops-longrun-retirement
#
# 3 プラグインの不在・marketplace からの除去・解散 capability の spec 不在・
# 参照の掃除（許容リスト外 0 件）・CHANGELOG の uninstall 手順・README の解散記録を
# grep / jq / find だけで検査する。テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。
#
# 掃除 grep の許容リスト（spec の例外 (a)〜(e)）:
#   (a) plugins/dev-workflow/CHANGELOG.md（解散記録・新旧パス対応表）
#   (b) plugins/dev-workflow/skills/develop/references/roles/spec-reviewer.md（由来説明）
#   (c) plugins/product-handover/CHANGELOG.md（「loops の解散は #205」）
#   (d) ルートの過去実行アーカイブ _longruns/ に言及する 4 ファイル（scripts/test.sh, scripts/lint.sh,
#       plugins/product-handover/tests/plugin-structure.bats, plugins/worktree/tests/helper.bash）。
#       文字列一致ではなくパス列挙にして、本物の残存参照が同じ行に同居しても素通りしないようにする
#   (e) この掃除と解散を検査する bats 自身（plugins/dev-workflow/tests/*.bats, tests/marketplace-sync.bats）
#   (f) related-tests.sh（「テストの探索から除く」ディレクトリ名として _longruns/ を書く）

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REPO_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  MARKETPLACE="${REPO_ROOT}/.claude-plugin/marketplace.json"
  ALLOW_RE='^(plugins/dev-workflow/CHANGELOG\.md|plugins/dev-workflow/skills/develop/references/roles/spec-reviewer\.md|plugins/product-handover/CHANGELOG\.md|plugins/dev-workflow/tests/[^/]+\.bats|plugins/dev-workflow/tests/fixtures/epic-granularity/sources\.json|tests/marketplace-sync\.bats|scripts/(test|lint)\.sh|plugins/dev-workflow/scripts/related-tests\.sh|plugins/product-handover/tests/plugin-structure\.bats|plugins/worktree/tests/helper\.bash):'
}

# --- Requirement: 3 ディレクトリの git 追跡削除 ---

@test "retired plugin directories loops, longrun and lr are absent" {
  [ ! -e "${REPO_ROOT}/plugins/loops" ]
  [ ! -e "${REPO_ROOT}/plugins/longrun" ]
  [ ! -e "${REPO_ROOT}/plugins/lr" ]
}

# --- Requirement: marketplace.json から 3 プラグインを外す ---

@test "marketplace plugins[] has no loops, longrun or lr entry" {
  n="$(jq -r '[.plugins[].name] | map(select(. == "loops" or . == "longrun" or . == "lr")) | length' "$MARKETPLACE")"
  [ "$n" = "0" ]
}

@test "marketplace bundle all does not list loops, longrun or lr" {
  n="$(jq -r '[.bundles[] | select(.name=="all") | .plugins[]] | map(select(. == "loops" or . == "longrun" or . == "lr")) | length' "$MARKETPLACE")"
  [ "$n" = "0" ]
}

# --- Requirement: 解散した capability の spec を消す ---

@test "retired capability spec directories are absent" {
  # loops-longrun-retirement は本 change 自身の spec（解散を規定する側）なので対象外
  for d in "${REPO_ROOT}"/openspec/specs/loops-* "${REPO_ROOT}"/openspec/specs/longrun-*; do
    case "$d" in */loops-longrun-retirement) continue ;; esac
    [ ! -e "$d" ] || { echo "still present: $d"; return 1; }
  done
  for n in workflow-exec workflow-tool-reference workflow-run-control legacy-command-removal loop-dev-agent-tripwires; do
    [ ! -e "${REPO_ROOT}/openspec/specs/${n}" ] || { echo "still present: ${n}"; return 1; }
  done
}

# --- Requirement: 解散プラグインへの参照を掃除する ---

@test "no references to loops:, /lr: or longrun outside the allow list" {
  run bash -c "cd '${REPO_ROOT}' && grep -rn 'loops:\|/lr:\|longrun' plugins rules docs README.md .claude-plugin .github scripts 2>/dev/null | grep -vE '${ALLOW_RE}'"
  [ -z "$output" ] || { echo "$output"; return 1; }
}

@test "no references to the old loops/longrun references paths" {
  run bash -c "cd '${REPO_ROOT}' && grep -rn 'loops/references/\|longrun/references/' plugins rules docs README.md .github 2>/dev/null | grep -vE '^(plugins/dev-workflow/CHANGELOG\.md|plugins/dev-workflow/tests/[^/]+\.bats|tests/marketplace-sync\.bats):'"
  [ -z "$output" ] || { echo "$output"; return 1; }
}

# --- Requirement: アンインストール手順と契約の移設先を CHANGELOG に書く ---

# --- Requirement: 憲法の正本は flatmate 側と宣言する ---
