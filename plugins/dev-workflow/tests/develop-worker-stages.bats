#!/usr/bin/env bats
#
# W の指示書の索引と段ごとのファイル（issue #556）
# roles/worker.md が手順の本文を持たない索引であること、段の表が実在する段の
# ファイルを指すこと、どの段でも要る規則が common.md にあること、同じ節の見出しが
# 2 か所に無いこと、事前分類表が pre-classification.md にだけあることを検証する。
# 段ごとの読み込み字数（common.md＋段のファイル）は fd 3 に出すだけで、大きさでは落とさない。
# 見出しを変えて同じ節を書いたもの・本文で規則を言い換えて再掲したもの・移すときの
# 文言の変更・段のファイル以外を読む分はこの検査を通るので、PR レビューで見る。
# spec: dev-workflow-develop

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  DEVELOP_DIR="${PLUGIN_DIR}/skills/develop"
  INDEX="${DEVELOP_DIR}/references/roles/worker.md"
  WDIR="${DEVELOP_DIR}/references/roles/worker"
  PRE="${DEVELOP_DIR}/references/pre-classification.md"
  SKILL="${DEVELOP_DIR}/SKILL.md"
  AGENT="${PLUGIN_DIR}/agents/worker.md"
}

# 索引の「## 段の表」節の表の本文行（見出し行と区切り行を除く）
stage_rows() {
  awk '/^## 段の表/{f=1; next} /^## /{f=0} f' "$INDEX" | grep '^| ' | grep -v '^| 段 |' | grep -v '^|---'
}

nchars() {
  python3 -c 'import sys; print(len(open(sys.argv[1], encoding="utf-8").read()))' "$1"
}

# --- Requirement: W の指示書は索引・共通・段のファイルに分かれている ---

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

@test "common: the implement stage's read set carries the pre-implementation gate (spec decision and R1 APPROVE)" {
  s="$(cat "${WDIR}/common.md" "${WDIR}/implement.md")"
  printf '%s' "$s" | grep -qF '記録先に記録される前に実装へ進まない'
  printf '%s' "$s" | grep -qF 'R1 の APPROVE が記録先に記録されるまで実装に進まない'
  printf '%s' "$s" | grep -qF 'W はそのコメントを確認してから実装に入る'
  printf '%s' "$s" | grep -qF '理由つきの `仕様レビュー: 省略` を除く'
  grep -qF '## 実装に入る前の確認' "${WDIR}/common.md"
  ! grep -qF '記録されるまで実装に進まない' "${WDIR}/spec.md" || return 1
  grep -qF '`worker/common.md`「実装に入る前の確認」' "${WDIR}/spec.md"
}
