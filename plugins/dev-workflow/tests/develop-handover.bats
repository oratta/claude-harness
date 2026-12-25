#!/usr/bin/env bats
#
# 保留で止まるときの引き継ぎと、新しいセッションでの再開（issue #515）
#
#   skills/develop/references/handover.md      引き継ぎの書式・投稿順・手渡し可否・再開手順・守備範囲（#1220 で SKILL.md から移した）
#   skills/develop/SKILL.md                     移設先を Read する案内と、他の節から移設先への参照
#   commands/develop.md                         引き継ぎのある記録先の入口
#   skills/pr-review-gate/stages/hold.md        手順 6 の依頼文の案内（項目一覧は持たない）
#
# spec: dev-workflow-develop, dev-workflow-pr-review-gate

load lib/develop-docs
load lib/gate-docs

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/develop/SKILL.md"
  HANDOVER="${PLUGIN_DIR}/skills/develop/references/handover.md"
  COMMAND="${PLUGIN_DIR}/skills/develop/references/entry.md"
  HOLD="${PLUGIN_DIR}/skills/pr-review-gate/stages/hold.md"
  gate_test_docs
}

# 引き継ぎの節（見出し「## 保留で止まるときの引き継ぎ」から次の ## まで）
handover_section() { awk 'index($0,"## 保留で止まるときの引き継ぎ")==1{f=1; print; next} /^## /{f=0} f' "$HANDOVER"; }

@test "handover: previous W handover-ability is decided before writing" {
  s="$(handover_section)"
  for k in '手渡し: 可' '手渡し: 不可' '手渡し: 不要' '停止確認' 'decision-criteria.md'; do
    printf '%s' "$s" | grep -qF "$k"
  done
}

@test "resume: six steps with label target and W start conditions" {
  s="$(handover_section)"
  printf '%s' "$s" | grep -qF '新しいセッションでの再開'
  printf '%s' "$s" | grep -qF 'ラベルの付け先'
  printf '%s' "$s" | grep -qF '初回の W'
  printf '%s' "$s" | grep -qF 'develop 開始コメント'
  printf '%s' "$s" | grep -qF 'dispatch 記録'
  printf '%s' "$s" | grep -qF '最新の `PR トークン上限:`'
  printf '%s' "$s" | grep -qF '[op:role-resume](../../../references/develop-operations.md#op-role-resume) しない'
}

@test "loop: the hold row and the implementation-diff cap stop point to the handover section" {
  body="$(develop_procedures)"
  grep -n '保留 → needs-approval' <<<"$body" | grep -qF 'references/handover.md'
  body="$(develop_procedures)"
  awk '/\*\*exit 2（上限超）\*\*/{f=1} /^決めたあとの動き:/{f=0} f' <<<"$body" | grep -F '`triggers` に `impl_lines` があり' | grep -qF 'references/handover.md'
}

@test "command: an existing handover comment routes to the resume steps regardless of the label" {
  grep -qF '引き継ぎ: 主の返事待ち' "$COMMAND"
  grep -qF '再開' "$COMMAND"
  grep -qF 'ラベルの有無によらず' "$COMMAND"
  grep -qF '引数の記録先より後ろ' "$COMMAND"
}

@test "loop: the implementation-diff cap stop puts the label where the handover's label target says (PR if any, else the record), and a criteria-failing child closes without the label" {
  body="$(develop_procedures)"
  sec="$(awk '/\*\*exit 2（上限超）\*\*/{f=1} /^決めたあとの動き:/{f=0} f' <<<"$body")"
  grep -F '`triggers` に `impl_lines` があり' <<<"$sec" | grep -qF 'PR があれば PR、無ければ記録先に `needs-approval` を付け'
  grep -F '満たさない（範囲外として閉じる）' <<<"$body" | grep -qF '親か主の返事を待たない'
}

# #1958: 区切りの PR のマージを待つ引き継ぎと、PR の state で分ける再開
@test "handover (#1958): split PR merge is a wait reason with no label" {
  s="$(handover_section)"
  printf '%s' "$s" | grep -F '| 待ち理由 |' | grep -qF '`区切りの PR のマージ`'
  printf '%s' "$s" | grep -F '| ラベルの付け先 |' | grep -qF '待ち理由が `区切りの PR のマージ` なら `なし`'
  printf '%s' "$s" | grep -F '投稿の順序' | grep -qF '`なし（親のマージ判断待ち）` と区切りの PR の URL'
  l="$(printf '%s' "$s" | grep -F '主への案内')"
  printf '%s' "$l" | grep -qF 'アクションの行を「マージしたら、このタブで『続けて』と打つ」にする'
  printf '%s' "$l" | grep -qF 'エピックの子は、止まる前に `scripts/epic-dispatch.sh mark split-wait <記録先の番号> <区切りの PR の URL>` を呼び、アクションの行を「マージしたら子のタブは放っておいてよい。親がマージを見て子に続きを送る」にする'
}

@test "handover (#1958): resume from a new session goes on to the rest after merge" {
  grep -F '1. 記録先の最新の引き継ぎのコメントを読む。' "$HANDOVER" | grep -qF '待ち理由が `区切りの PR のマージ` なら手順 2・3 を飛ばし'
  b="$(awk '/^\*\*区切りの PR のマージの分岐\*\*/{f=1} /^\*\*守備範囲\*\*/{f=0} f' "$HANDOVER")"
  [ -n "$b" ]
  printf '%s' "$b" | grep -qF 'gh pr view <P> --json state,mergeCommit'
  printf '%s' "$b" | grep -qF '同じセッションで主が「続けて」と打ったときもこの分岐を通す'
  printf '%s' "$b" | grep -F -e '- MERGED:' | grep -qF 'git merge origin/main'
  printf '%s' "$b" | grep -F -e '- MERGED:' | grep -qF '`段: implement` で残りの項目へ起こし'
  printf '%s' "$b" | grep -F -e '- CLOSED:' | grep -qF '経緯'
}

@test "handover (#1958): not merged yet shows the request again and does not wake W" {
  b="$(awk '/^\*\*区切りの PR のマージの分岐\*\*/{f=1} /^\*\*守備範囲\*\*/{f=0} f' "$HANDOVER")"
  l="$(printf '%s' "$b" | grep -F -e '- OPEN:')"
  printf '%s' "$l" | grep -qF 'W を起こさず'
  printf '%s' "$l" | grep -qF '「主への依頼」を主に見せ直す'
  printf '%s' "$l" | grep -qF '`なし（親のマージ判断待ち）` なら、区切りの PR の URL と、親の判断か主のマージを待っていることを主に報告する'
}
