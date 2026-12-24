#!/usr/bin/env bats
#
# W の指示書の索引（roles/worker.md）の段の表が、実在する段のファイルを 1 つずつ指すこと（#556）

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  INDEX="${PLUGIN_DIR}/skills/develop/references/roles/worker.md"
  WDIR="${PLUGIN_DIR}/skills/develop/references/roles/worker"
}

# 索引の「## 段の表」節の表の本文行（見出し行と区切り行を除く）
stage_rows() {
  awk '/^## 段の表/{f=1; next} /^## /{f=0} f' "$INDEX" | grep '^| ' | grep -v '^| 段 |' | grep -v '^|---'
}

@test "index: spec / implement / finish rows each point to exactly one existing stage file" {
  rows="$(stage_rows)"
  for stage in spec implement finish; do
    row="$(printf '%s\n' "$rows" | grep -F "| \`${stage}\` |")"
    [ "$(printf '%s\n' "$row" | grep -c .)" -eq 1 ] || { echo "row missing or duplicated: $stage"; return 1; }
    files="$(printf '%s' "$row" | grep -oE 'worker/(spec|implement|finish)\.md' | sort -u)"
    [ "$files" = "worker/${stage}.md" ] || { echo "row does not point to exactly worker/${stage}.md: $row"; return 1; }
    [ -f "${WDIR}/${stage}.md" ]
  done
}
