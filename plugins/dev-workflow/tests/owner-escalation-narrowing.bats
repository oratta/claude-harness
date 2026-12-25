#!/usr/bin/env bats
# owner-escalation-narrowing.bats — 主に上げる止まりを、主に聞く理由を根拠つきで示せたものに絞る（issue #1653）。
#
# 親が通す基準（parent-pass-criteria.md）、Orca 経路の手順 8（epic.md）、マージに回す基準
# （parent-merge-criteria.md）、子の止まりの手順（epic-child-stop.md）の文を確かめる。
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない。既存スイートと同じ制約）。

load lib/gate-docs

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REF="$PLUGIN_DIR/skills/develop/references"
  PASS="$REF/parent-pass-criteria.md"
  MERGE="$REF/parent-merge-criteria.md"
  # Paragraph wording is checked across the epic references; reading boundaries have their own tests.
  EPIC="$BATS_TEST_TMPDIR/epic-all.md"
  cat "${REF}/epic.md" > "$EPIC"
  for doc in loop stop delegation merge-wait multirepo subagent keepalive; do
    if [ -f "${REF}/epic-$doc.md" ]; then cat "${REF}/epic-$doc.md" >> "$EPIC"; fi
  done
  CHILD="$REF/epic-child-stop.md"
  gate_test_docs
}

# 見出し（`**<名前>**:` で始まる段落）を 1 段落だけ出す
para() { grep -F -- "**$1**" "$2"; }

# Orca 経路の手順 8 の段落
step8() { grep -E '^8\. `stopped <N>\.\.\.` で起こされたら' "$EPIC"; }

# --- グループ 3: 親が通す基準と子の止まり ---

@test "pass criteria (#1653): no lean-to-escalate wording remains" {
  run grep -n '成り立つ側に倒す' "$PASS"
  [ "$status" -eq 1 ]
  run grep -nE '迷うときは主に上げる|迷えば主に上げる|迷ったら主に上げる' "$PASS"
  [ "$status" -eq 1 ]
  run grep -F '通してよい止まりを判断のモデルが主に上げること' "$PASS"
  [ "$status" -eq 1 ]
  run grep -F '**迷ったとき**' "$PASS"
  [ "$status" -eq 1 ]
}

@test "pass criteria (#1653): escalating needs evidence in the reason line" {
  p="$(para '主に上げるとき' "$PASS")"
  [ -n "$p" ]
  printf '%s\n' "$p" | grep -qF '示せなければ通す'
  printf '%s\n' "$p" | grep -qF '判断できないことだけを理由に主に上げない'
  # 出力の形の `理由:` の説明が根拠を求める
  grep -E '^理由: ' "$PASS" | grep -qF '根拠'
}

@test "pass criteria (#1653): stops judged by this criteria keep the three safety conditions on the unsafe side, whatever the denylist" {
  p="$(para '主に上げるとき' "$PASS")"
  printf '%s\n' "$p" | grep -F 'この基準で決める止まりでは（禁止の一覧によらず）' | grep -F '「聖域でない」「戻せる」「実機操作でない」' | grep -qF '満たさない側に読む'
}

@test "pass criteria (#1653): the denylist check runs first and this criteria never passes sanctuary, destructive git or merge" {
  p="$(para '禁止の一覧との関係' "$PASS")"
  [ -n "$p" ]
  printf '%s\n' "$p" | grep -F '子の禁止の一覧で先に確かめ' | grep -qF '禁止なら主に上げる'
  printf '%s\n' "$p" | grep -F '聖域の変更・破壊的な git 操作・マージ' | grep -qF 'この基準で通さない'
}

@test "merge criteria (#1653): owner-info condition accepts the no-point check of the current HEAD" {
  row="$(grep -F '| 主の側の情報が要らない |' "$MERGE")"
  printf '%s\n' "$row" | grep -F '`論点なし — `' | grep -qF '`論点なしの確認: 通す`'
  printf '%s\n' "$row" | grep -qF '主の回答: 許容 — 禁止の一覧'
}

@test "merge criteria (#1653): marking checks the child's pr-merge and sanctuary in the denylist and leaves merging to the workflow" {
  p="$(para '禁止の一覧の確認' "$MERGE")"
  [ -n "$p" ]
  for token in 'check pr-merge --epic <E> --child <N>' 'exit 1 なら決める役を起こさず主に上げる' 'check sanctuary --epic <E> --child <N>' '`--target` を付けない' '`--denylist-check`' '`聖域の範囲: 受け入れ条件の内側`' '`--target` の許し' '印に効かない' '承認もマージもさせず' 'マージの完了を待たせる' '`MERGE_CONDITION`'; do
    printf '%s\n' "$p" | grep -qF -- "$token" || { echo "missing: $token"; return 1; }
  done
}

@test "merge criteria (#1653): keeps escalate-when-unsure but no longer claims to match the pass criteria" {
  grep -qF '**迷ったとき**' "$MERGE"
  run grep -F '「迷ったら主に上げる」は、止まった子を通す基準 `parent-pass-criteria.md` とそろえてある' "$MERGE"
  [ "$status" -eq 1 ]
  grep -F '迷ったら主に上げる' "$MERGE" | grep -qF 'この基準にだけ置く'
}

# --- グループ 4: 委任の範囲・判例・報告 ---

# 箇条（`- **<名前>**` で始まる行）を 1 行だけ出す
item() { grep -F -- "- **$1**" "$2"; }

@test "child stop (#1653): sanctuary and destructive git approvals leave a stop record with fixed heads" {
  r="$(item '記録を残す止まり' "$CHILD")"
  printf '%s\n' "$r" | grep -qF '聖域の変更の承認・破壊的な git 操作の承認を待って止まるとき'
  printf '%s\n' "$r" | grep -qF '`止まった理由:` を `聖域の変更の承認: <変更するファイルと中身>` で'
  printf '%s\n' "$r" | grep -qF '`止まった理由:` を `破壊的な git 操作の承認: <コマンドの全文>` で始め'
  printf '%s\n' "$r" | grep -qF '`禁止の一覧: <項目>（<操作>）` で始める'
}

@test "pass criteria (#1653): denylist-allowed stops still never pass sanctuary, destructive git or merge by this criteria" {
  p="$(para '禁止の一覧との関係' "$PASS")"
  printf '%s\n' "$p" | grep -F '一覧で許された止まりにも当てる' | grep -F '聖域の変更・破壊的な git 操作・マージ' | grep -qF '通さない'
}

@test "merge criteria (#1653): the no-point check record counts only when posted by OWNER, MEMBER or COLLABORATOR" {
  row="$(grep -F '| 主の側の情報が要らない |' "$MERGE")"
  printf '%s\n' "$row" | grep -F '`論点なしの確認: 通す`' | grep -F '`author_association`' | grep -qF '`OWNER`・`MEMBER`・`COLLABORATOR`'
}

@test "epic merge wait (#1653): parent checks the child's pr-merge before supplying the denylist check" {
  p="$(para 'マージ待ちの子' "$EPIC")"
  [ -n "$p" ]
  printf '%s\n' "$p" | grep -qF '**禁止の一覧の確認**'
  printf '%s\n' "$p" | grep -qF -- '--denylist-check <行>'
  run grep -F -- '--delegation-place' <<<"$p"; [ "$status" -eq 1 ]
}
