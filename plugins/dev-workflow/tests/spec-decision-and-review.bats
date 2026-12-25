#!/usr/bin/env bats
#
# 仕様化判断の記録と、書いた仕様の実装前レビュー（issue #191 → #203 で develop 構造に移行）
#
# develop スキルでは、W（references/roles/worker/spec.md）が仕様化判断を固定書式で記録先に記録し、
# 本体の 1 ループ（SKILL.md）が W の openspec new change と W の再開（apply）の間に R1
# （references/roles/spec-reviewer.md）の仕様レビューを挟むことを検証する。
# 既存文（事前分類節・残量モード行）で偽合格しないよう、節を切り出してから grep する。
#
# spec: dev-workflow-spec-review, dev-workflow-develop

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  PLUGIN_ROOT="$(cd "${PLUGIN_DIR}/../.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/develop/SKILL.md"
  WORKER="${PLUGIN_DIR}/skills/develop/references/roles/worker/spec.md"
  REF="${PLUGIN_DIR}/skills/develop/references/roles/spec-reviewer.md"
  FIX_CHECK="${PLUGIN_DIR}/skills/develop/references/fix-check.md"
  CRITERIA="${PLUGIN_DIR}/skills/develop/references/spec-decision.md"
  BUDGET_DC="${PLUGIN_DIR}/skills/develop/references/decision-criteria.md"
  MANIFEST="${PLUGIN_DIR}/.claude-plugin/plugin.json"
  MARKETPLACE="${PLUGIN_ROOT}/.claude-plugin/marketplace.json"
}

section() { awk -v h="## $2" 'index($0, h)==1 && $0 !~ /^### /{f=1; print; next} /^## /{f=0} f' "$1"; }

# worker/spec.md の仕様化判断節
decision_sec() { section "$WORKER" '仕様化判断'; }

# SKILL.md の 1 ループ節
loop_sec() { section "$SKILL" '1 ループ'; }

# SKILL.md の実行モード節
mode_sec() { section "$SKILL" '実行モード'; }

# spec-reviewer.md の条件の段の節（#1121）
cond_sec() { section "$REF" '指摘の条件を決める段'; }

# fix-check.md の条件の確かめの節（#1121）
fix_cond_sec() { section "$FIX_CHECK" '残った指摘の条件を確かめる'; }

# SKILL.md の 1 ループの (2)
step2_sec() { loop_sec | awk '/^\(2\) /{f=1} /^\(3\) /{f=0} f'; }

# --- Requirement: 仕様化要否の判定結果を固定書式で issue に記録する ---

# --- Requirement: 書いた仕様は実装前に別コンテキストがレビューする ---

@test "worker: forbids proceeding before the record" {
  decision_sec | grep -qE '記録(する|して)(前|まで)|記録せずに.*進(ま|んでは)'
}

@test "references: latest-one rule and PR->issue resolution rule with PR-comment fallback" {
  [ -f "$REF" ]
  grep -q '最新' "$REF"
  grep -qE 'Closes.*Fixes.*Refs|Refs.*Closes' "$REF"
  grep -q 'PR 自身のコメント' "$REF"
}

@test "loop: R1 review sits between W's openspec new change and W's apply" {
  loop_sec | grep -q '仕様シナリオを投稿'
  if loop_sec | grep -qF 'openspec new change'; then echo "loop still runs openspec new change"; return 1; fi
  ff="$(loop_sec | grep -n '仕様シナリオを投稿' | head -1 | cut -d: -f1)"
  rev="$(loop_sec | grep -n '仕様レビュー' | head -1 | cut -d: -f1)"
  # #2077: (3a) の `段: implement` が実装の入口（apply の語は使わなくなった）
  apply="$(loop_sec | grep -n '`段: implement`' | head -1 | cut -d: -f1)"
  [ -n "$ff" ] && [ -n "$rev" ] && [ -n "$apply" ]
  [ "$ff" -lt "$rev" ] && [ "$rev" -lt "$apply" ]
}

@test "loop: references spec-reviewer.md and blocks apply until APPROVE is recorded" {
  loop_sec | grep -q 'references/roles/spec-reviewer.md'
  loop_sec | grep -q 'APPROVE'
  loop_sec | grep -qE 'まで.*(apply|実装).*(進まない|進めない|進んではならない|入らない|再開しない)'
}

@test "loop: recovery paths re-apply the pre-class before waiting for R1" {
  D="${PLUGIN_DIR}/skills"
  check() {
    local f="$1" marker="$2" line
    line=$(grep -F -- "$marker" "$f")
    [ -n "$line" ] || { echo "no line with '$marker' in $f"; return 1; }
    printf '%s\n' "$line" | grep -qF '事前分類' || { echo "no 事前分類 in $f"; return 1; }
    [ "${3:-}" = "no-skip" ] && return 0
    printf '%s\n' "$line" | grep -qF '仕様レビュー: 省略' || { echo "no skip in $f"; return 1; }
  }
  check "$D/pr-review-gate/stages/prepare-scenario.md" '本体は W を `段: spec` で再開して `変えるテスト:` の行を足した'
  check "$D/develop/references/roles/gate-runner.md" '本体は W を `段: spec` で再開して `変えるテスト:` の行を足した'
  # #2077: 本文の (4) は 1 行に縮め、省略の中身は gate-runner.md（上で検査）にだけ残した
  check "$SKILL" '`原因: 変えるテストの記録漏れ` は W を `段: spec` で再開' no-skip
  check "$WORKER" 'ゲートが `原因: 変えるテストの記録漏れ` で戻したときは'
  check "$D/develop/references/light-path.md" '関係がある、または無関係と判断できない場合は'
}

@test "loop: a yes-decision change outside the pre-classes skips R1 and records the skip with a reason" {
  yes_line="$(loop_sec | grep -F '「する」なら')"
  printf '%s' "$yes_line" | grep -qF '事前分類'
  # #2077: 「当たれば R1 を起こし、外れれば省略」に言い換えた
  printf '%s' "$yes_line" | grep -qF '事前分類に当たれば R1 を起こし'
  printf '%s' "$yes_line" | grep -qF '外れれば `仕様レビュー: 省略`'
  printf '%s' "$yes_line" | grep -qF '`理由:`'
  loop_sec | grep -E 'まで.*実装.*進めない' | grep -qF '理由つきの省略'
}

# --- Requirement: 仕様レビューは 2 周で確定し結果を issue に記録する ---

@test "review cap: default 2 rounds, needs-approval only when the approach must be re-chosen" {
  { loop_sec; cat "$REF"; } | grep -qE '2 ?周'
  { loop_sec; cat "$REF"; } | grep -q 'needs-approval'
  { loop_sec; cat "$REF"; } | grep -q 'op:owner-ask'
  { loop_sec; cat "$REF"; } | grep -qE 'unmanned.*(サイクル|終了)'
  # 3 周目の禁止は直し方の判定を通す続行に置き換わった（#722）
  run grep -qE '3 ?周目.*(例外|設けない)' "$REF"
  [ "$status" -ne 0 ]
}

@test "review cap (#722): spec-reviewer.md and SKILL.md (2) continue without asking when the fix is settled" {
  # SKILL.md の 1 ループの (2)（列 0 の "(2) " から列 0 の "(3) " の手前まで）
  step2="$(loop_sec | awk '/^\(2\) /{f=1} /^\(3\) /{f=0} f')"
  [ -n "$step2" ] || { echo "no step (2)"; return 1; }
  for token in '直し方が決まっている' '主に聞かず次の周を回す' '方針の選び直し' 'エピックの外の子が実装の差分の上限を超えて区切れないとき'; do
    grep -qF "$token" "$REF" || { echo "spec-reviewer.md lacks: $token"; return 1; }
  done
  # #2077: (2) は fix-check.md を Read する案内に縮め、続ける条件の中身は fix-check.md に移した
  echo "$step2" | grep -qF '`references/fix-check.md` を Read して続けるかを決める' || { echo "SKILL.md (2) lacks the fix-check pointer"; return 1; }
  for token in '直し方が決まっている' '主に聞かず次の周を回' '方針の選び直し' 'エピックの外の子が実装の差分の上限を超えて区切れないとき'; do
    grep -qF "$token" "$FIX_CHECK" || { echo "fix-check.md lacks: $token"; return 1; }
  done
  # 判定と書式の正本は develop の references/fix-check.md の節（#1222 で SKILL.md から移した）で、spec-reviewer.md は書式を再掲しない
  grep -F 'レビューの周を主に聞かずに続ける（直し方の判定）' "$REF" | grep -qF 'references/fix-check.md'
  run grep -qF '^直し方の判定:' "$REF"
  [ "$status" -ne 0 ]
  run grep -qF '^主に聞かずに回した周:' "$REF"
  [ "$status" -ne 0 ]
}

# --- Requirement: 仕様レビューの BLOCKER は指摘の条件がいつ成り立つかを決めてから残す（#1121） ---

@test "condition stage (#1121): spec-reviewer.md has the five-row table and points at triage stage B" {
  s="$(cond_sec)"
  [ -n "$s" ] || { echo "no section"; return 1; }
  echo "$s" | grep -qF '条件がいつ成り立つか'
  echo "$s" | grep -qF '`stages/triage-nonblocking.md` の段 B'
  for row in \
    '| 条件を書けない | 捨てる。理由を 1 行残す |' \
    '| いまのエピック（無ければ記録先）の範囲で成り立つ | BLOCKER に残す |' \
    '| 後で成り立つ | NOTE に条件を書く |' \
    '| 成り立つ予定が無い | 捨てる。条件と理由を 1 行残す |' \
    '| R1 が決められない | BLOCKER に残し `条件の問い:` を添える |'; do
    echo "$s" | grep -qF -- "$row" || { echo "lacks row: $row"; return 1; }
  done
}

@test "condition stage (#1121): evidence is limited and artifact assumptions are not evidence" {
  s="$(cond_sec)"
  echo "$s" | grep -qF 'エピックと記録先の本文、受け入れ条件、コード、本文の節 `## 条件の答え` の行に限る'
  echo "$s" | grep -qF '仕様シナリオに書かれた想定は主の答えではないので、根拠にしない'
  if echo "$s" | grep -qF 'artifact'; then echo "condition stage still names artifact"; return 1; fi
  echo "$s" | grep -qF '問いを付け直さず「いまの範囲で成り立つ」に当てる'
  # 節はエピックの子どうしで共有するので、別の条件の行があるだけでは問いを止めない
  echo "$s" | grep -qF '節にその条件への答えの行があるのに条件が決まらないときは'
}

@test "condition stage (#1121): the question asks only about the condition and R1 stays read-only" {
  s="$(cond_sec)"
  echo "$s" | grep -qF '同じ枠を別アカウントで使い回すことは、今回あるか。今回は無くても後であるか'
  echo "$s" | grep -qF '指摘を直すか・捨ててよいかを問わない'
  echo "$s" | grep -qF '問いを主に聞かず、`## 条件の答え` を書かず、issue を作らない'
}

@test "delegated R1 rechecks the same round against the child issue before another fix round" {
  p="$(grep -F '**委任中の子の仕様レビュー**' "$FIX_CHECK")"
  grep -F '2 周目以降' <<<"$p" | grep -F '子 issue 本文' | grep -qF '直し方の判定より先'
  grep -F '同じ周' <<<"$p" | grep -F '代理投稿' | grep -F '仕様レビュー: APPROVE' | grep -qF 'W を再開しない'
  grep -F '最新の `REQUEST_CHANGES`' <<<"$p" | grep -qF '残った BLOCKER だけ'
}
