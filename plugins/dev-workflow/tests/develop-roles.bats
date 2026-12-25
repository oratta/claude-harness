#!/usr/bin/env bats
#
# develop スキルの役割別指示書（W / R1 / G）の構造検証（issue #203）
#
#   references/roles/worker/*.md      W: 仕様化判断の記録・Draft PR 記録先の作成順序・TDD（索引は references/roles/worker.md、#556）
#   references/pre-classification.md  事前分類表（#556 で worker.md から移した）
#   references/roles/spec-reviewer.md R1: 6 観点（守備範囲を含む）・読み取り専用・2 周キャップ・結果書式・判断記録の契約
#   references/roles/gate-runner.md   G: pr-review-gate 手順 1〜5・Codex の呼び方・needs-reviewer・failed の原因分類
#
# spec: dev-workflow-develop, dev-workflow-spec-review

load lib/gate-docs

setup() {
  export LC_ALL=C.UTF-8
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  DECLARATIONS="${PLUGIN_DIR}/skills/pr-review-gate/declarations.md"
  PREPARE="${PLUGIN_DIR}/skills/pr-review-gate/stages/prepare.md"
  REVIEW_RUN="${PLUGIN_DIR}/skills/pr-review-gate/stages/review-run.md"
  REVIEWER_BRIEF="${PLUGIN_DIR}/skills/pr-review-gate/stages/reviewer-brief.md"
  TRIAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/triage.md"
  PASS_STAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md"
  HOLD="${PLUGIN_DIR}/skills/pr-review-gate/stages/hold.md"
  ROLES="${PLUGIN_DIR}/skills/develop/references/roles"
  WORKER="${ROLES}/worker.md"
  W_COMMON="${ROLES}/worker/common.md"
  W_SPEC="${ROLES}/worker/spec.md"
  W_IMPL="${ROLES}/worker/implement.md"
  W_FINISH="${ROLES}/worker/finish.md"
  PRE="${PLUGIN_DIR}/skills/develop/references/pre-classification.md"
  REVIEWER="${ROLES}/spec-reviewer.md"
  GATE="${ROLES}/gate-runner.md"
  gate_test_docs
}

# G の否定の検査（その文言が G の読むどこにも無いこと）は gate-runner.md と段のファイル全部で見る
gate_all() { cat "$ALL_GATE_DOCS"; }

# W の否定の検査（その文言が W の指示書のどこにも無いこと）は索引・worker/ の 4 本・pre-classification.md の全部で見る（#556）
worker_all() { cat "$WORKER" "$W_COMMON" "$W_SPEC" "$W_IMPL" "$W_FINISH" "$PRE"; }
load lib/develop-docs
section() { awk -v h="## $2" 'index($0, h)==1 && $0 !~ /^### /{f=1; print; next} /^## /{f=0} f' "$1"; }

@test "worker: records the spec decision with the exact first-line regex via gh, and does not proceed before" {
  grep -qF '^仕様化判断: (する|しない)$' "$W_SPEC"
  grep -qE 'gh (issue|pr) comment' "$W_SPEC"
  grep -qE '記録(する|して)(前|まで)|記録せずに.*進(ま|んでは)' "$W_SPEC"
}

@test "worker: PR body carries acceptance criteria and no Closes/Fixes/Refs when the PR is the record target" {
  grep -qE '受け入れ条件.*PR 本文|PR 本文.*受け入れ条件' "$W_SPEC"
  grep -qE '(Closes|Fixes|Refs).*(書かない|書いてはならない)' "$W_SPEC"
}

@test "worker: openspec CLI degraded path returns to main for the same spec review" {
  s="$(section "$W_SPEC" '仕様化する場合（(1) の終わり）')"
  grep -qF '1 行目が `仕様シナリオ`' <<<"$s"
  grep -F '投稿したら本体に return し' <<<"$s" | grep -q '仕様レビュー'
  if grep -qF 'openspec CLI' "$W_SPEC"; then echo "worker/spec.md still has the openspec CLI path"; return 1; fi
}

@test "worker: spec path returns after openspec new change and does not apply before R1 APPROVE" {
  grep -qF '1 行目が `仕様シナリオ`' "$W_SPEC"
  grep -qF '投稿したら本体に return し' "$W_SPEC"
  grep -qE 'APPROVE.*(まで|前).*(apply|実装).*(進まない|進んではならない|入らない)|(apply|実装).*APPROVE.*(まで|前)' "$W_SPEC"
}

@test "reviewer: default two rounds, fix-check continuation, needs-approval / AskUserQuestion / unmanned cycle end" {
  grep -qE '2 ?周' "$REVIEWER"
  ! grep -qE '3 ?周目.*(例外|設けない)' "$REVIEWER" || return 1
  grep -qF '直し方の判定' "$REVIEWER"
  grep -q 'needs-approval' "$REVIEWER"
  grep -qF 'op:owner-ask' "$REVIEWER"
  grep -qE 'unmanned.*(サイクル|終了)' "$REVIEWER"
}

@test "reviewer: result comment format and posting steps" {
  grep -qF '^仕様レビュー: (APPROVE|REQUEST_CHANGES)$' "$REVIEWER"
  grep -qE 'gh (issue|pr) comment' "$REVIEWER"
  grep -qE '周回|周目' "$REVIEWER"
}

@test "reviewer: decision-record contract (latest one wins, Closes/Fixes/Refs, PR comments fallback)" {
  section "$REVIEWER" '判断記録の契約' | grep -q '最新'
  section "$REVIEWER" '判断記録の契約' | grep -qE 'Closes.*Fixes.*Refs|Refs.*Closes'
  section "$REVIEWER" '判断記録の契約' | grep -q 'PR 自身のコメント'
  section "$REVIEWER" '判断記録の契約' | grep -qF '^仕様化判断: (する|しない)$'
}

@test "gate-runner (#354): row-5 findings return as on-hold for split-off confirmation, not proposing a third round" {
  grep -q '切り出しの確認' "$GATE"
  grep -q '3周目を提案しない' "${HOLD}"
  ! gate_scope | grep -qF '2周目キャップ' || return 1
}

@test "gate-runner (#281): no high-severity-only third round permission remains" {
  ! gate_scope | grep -qF '新規の高深刻度 blocking のみ' || return 1
}

@test "gate-runner (#354): resume covers the owner's answer to the split-off confirmation" {
  line="$(grep -E '保留の解除' "${HOLD}")"
  grep -qF '切り出しの確認' <<<"$line"
  grep -qF '切り出す' <<<"$line"
  grep -qF 'この PR で直す' <<<"$line"
}

@test "gate-runner (#354): resuming with the reviewer's summary branches by triage row, not by round" {
  line="$(grep -F 'レビュアーの要約受領' "$GATE" | grep -v '「レビュアーの要約受領」')"
  [ -n "$line" ] || { echo "no reviewer-summary resume line"; return 1; }
  grep -qF '周の数に関係なく' <<<"$line"
  grep -qF '仕分け表' <<<"$line"
  grep -qF '順 2〜4 は `agent-review:failed`' <<<"$line"
  grep -qF '順 5 は保留' <<<"$line"
  grep -qF '順 6 は `needs-decider`' <<<"$line"
  run sh -c "grep -F 'レビュアーの要約受領' '$GATE' | grep -E '1周目は|2周目と'"
  [ "$status" -ne 0 ]
}

@test "context cap: worker.md tells the handoff target to look at uncommitted changes first" {
  grep -q '未コミット差分' "$W_COMMON"
  grep -q 'git status' "$W_COMMON"
}

# ---------- 窓を閉じる（強制停止中の Bash 全件拒否）後の後片付けは本体が担う（#261, PR #269 2 回目の決定） ----------
#
# 強制停止中は Bash がコマンド内容によらず全件拒否されるため、止まったサブエージェント
# 自身は commit できない。手渡し先が拾うのは「次に起こされた」サブエージェントの
# git status / git diff だけなので、手渡しが発生しない経路や後継が G の場合は
# 本体自身が未コミット差分を引き取らないと作業が失われたまま残る（R1-261 の BLOCKER B2/B3）。

@test "SKILL.md: main takes over uncommitted work left by a hard-stopped subagent" {
  grep -q '本体が commit する\|本体が.*commit' "${PLUGIN_DIR}/skills/develop/SKILL.md"
  grep -q 'git -C .*status --porcelain' "${PLUGIN_DIR}/skills/develop/SKILL.md"
  # 発火条件が 工程中断: の受領だけに縛られていない（手渡し・spawn・サイクル終了・worktree 撤去も含む）
  grep -q '手渡し' "${PLUGIN_DIR}/skills/develop/SKILL.md"
  grep -q 'spawn' "${PLUGIN_DIR}/skills/develop/SKILL.md"
  grep -q 'worktree の撤去' "${PLUGIN_DIR}/skills/develop/SKILL.md"
}

@test "gate-runner.md: commit is also main's job, not G's" {
  grep -qE 'commit.*本体が行う|本体が.*commit' "${ROLES}/gate-runner.md"
}

@test "gate-runner (#352): needs-reviewer does not tell G to continue with step 3 unconditionally" {
  ! gate_scope | grep -q '手順 3 以降を続ける' || return 1
  n="$(section "${PREPARE}" 'needs-reviewer')"
  grep -qF '「レビュアーの要約受領」' <<<"$n"
}

@test "gate-runner (#985): non-stopping findings go through the triage table, and the session that gets a condition answer re-sorts" {
  line="$(grep -F 'レビュアーの要約受領' "$GATE" | grep -v '「レビュアーの要約受領」')"
  grep -qF '止めない指摘の振り分け表' <<<"$line"
  grep -qF '段 A' <<<"$line"
  ! grep -qF '順 1 だけなら follow-up issue に切って' <<<"$line" || return 1
  sec="$(awk '/^## 段ごとの起動と入力/{f=1;next} /^## /{f=0} f' "$GATE")"
  ans="$(echo "$sec" | grep -F '条件の答えを受け取ったとき')"
  [ -n "$ans" ] || { echo "no condition-answer duty in gate-runner.md"; return 1; }
  for t in '`## 条件の答え`' '`条件の確認待ち`' '段 B の表から当て直す' 'マージ済みでも' 'G を起こさない'; do
    grep -qF -- "$t" <<<"$ans" || { echo "missing: $t"; return 1; }
  done
  # 照合と振り分けの G は、止める指摘が無ければ振り分け表に通してから 次の段へ
  inp="$(awk '/^### この段で起こされたときの入力/{f=1;next} /^##/{f=0} f' "$TRIAGE")"
  echo "$inp" | grep -F '止める指摘が残らなかったとき' | grep -qF '止めない指摘の振り分け表'
}

@test "gate-runner (#349): the reviewer-summary resume branches through the all-round verdict" {
  line="$(grep -F 'レビュアーの要約受領' "$GATE" | grep -v '「レビュアーの要約受領」')"
  [ -n "$line" ] || { echo "no reviewer-summary resume line"; return 1; }
  grep -qF '全周共通の判定' <<<"$line"
  grep -qF '止める指摘' <<<"$line"
  grep -qF 'follow-up issue' <<<"$line"
  grep -q 'failed' <<<"$line"
  grep -q '仕分け' <<<"$line"
  run sh -c "grep -F 'レビュアーの要約受領' '$GATE' | grep -F '一般則'"
  [ "$status" -ne 0 ]
}

# ===== 指摘の仕分け表（issue #354）=====

@test "gate-runner (#354): on-hold split-off confirmation carries the four points of row 5" {
  hold="$(awk '/^### 保留のとき/{f=1;next} /^### /{f=0} f' "${HOLD}")"
  line="$(echo "$hold" | grep -F '切り出しの確認')"
  [ -n "$line" ] || { echo "no split-off line in on-hold section"; return 1; }
  for token in 'マージ後に何を起こすか' '見積もり' '固定費' '推奨'; do
    grep -qF "$token" <<<"$line" || { echo "missing: $token"; return 1; }
  done
  ! gate_scope | grep -qF '続けるか、範囲外として閉じるか' || return 1
}

@test "gate-runner (#354): Status has needs-decider and a section says what the main session receives" {
  grep -E '^- Status: ' "$GATE" | grep -qF 'needs-decider'
  grep -E '^- Status: ' "$GATE" | grep -qF 'needs-fix-check'
  nd="$(awk '/^### needs-decider のとき/{f=1;next} /^### |^```$/{f=0} f' "${TRIAGE}")"
  [ -n "$nd" ] || { echo "no needs-decider section"; return 1; }
  grep -qF '同じ型の指摘' <<<"$nd"
  grep -qF '前の周の指摘' <<<"$nd"
  grep -qF '対象ファイルのパス' <<<"$nd"
  grep -qF '照合と振り分けの G を新しく起こして渡す' <<<"$nd"
}

@test "gate-runner (#354): resume has a line for the decider ruling that records it and counts from PR comments" {
  line="$(grep -F '決める役の裁定受領' "${TRIAGE}")"
  [ -n "$line" ] || { echo "no decider-ruling resume line"; return 1; }
  grep -qF '決める役の裁定:' <<<"$line"
  grep -qF 'PR コメント' <<<"$line"
  grep -qF '全部列挙してから直す' <<<"$line"
  grep -qF '切り出す' <<<"$line"
  grep -E 'W の修正後の再レビュー' "${TRIAGE}" | grep -qF '直し方の判定・主の回答・決める役の裁定のどれか'
}

@test "gate-runner (#355): first-pass tables are mechanically checked before triage" {
  first="$(section "$GATE" '一周目の三表を機械照合する')"
  [ -n "$first" ] || { echo 'no first-pass reconciliation section'; return 1; }
  for token in '受け入れ条件' '変更点 ID' 'review-hit-set.py' '全ヒット集合' '固定した PR diff' '全ハンク' '指摘の仕分け前'; do
    grep -qF "$token" <<<"$first" || { echo "missing: $token"; return 1; }
  done
}

@test "gate-runner (#355): a no-findings summary cannot reach passing steps without all three tables" {
  line="$(grep -F '**レビュアーの要約受領**' "$GATE")"
  for token in '変更点の一覧' '照合表' 'ハンク被覆' '最初に' '照合が完了したあと' '不足' 'needs-reviewer' 'review-incomplete'; do
    grep -qF "$token" <<<"$line" || { echo "missing: $token"; return 1; }
  done
  grep -qF '指摘が無ければ手順 3 以降' <<<"$line"
}

@test "gate-runner (#355): one supplemental pass is payload state and residual is terminal" {
  n="$(section "$PREPARE" 'needs-reviewer')"
  for token in '固定 HEAD' '元の三表' '残差' '補足済み回数: 0' '不足した項目だけ' 'reviewer-brief.md` の手順 2-1'; do
    grep -qF "$token" <<<"$n" || { echo "missing: $token"; return 1; }
  done
  common="$(awk '/^## Gate Result/{f=1} f&&/^### /{exit} f' "$GATE")"
  grep -qF 'review-incomplete' <<<"$common"
  residual="$(section "$GATE" '補足レビュー結果の受領')"
  grep -qF '補足済み回数: 1' <<<"$residual"
  grep -qF 'review-incomplete' <<<"$residual"
  grep -qF '2 回目の `needs-reviewer` を返さない' <<<"$residual"
}

@test "develop SKILL.md (#355): review-incomplete stops without a fresh reviewer and supplement payload is conditional" {
  sk="${PLUGIN_DIR}/skills/develop/SKILL.md"
  step4="$(develop_procedures)"
  grep -qF 'review-incomplete' <<<"$step4"
  grep -qF 'reviewer を再起動しない' <<<"$step4"
  grep -qF 'agent-review:pending' <<<"$step4"
  grep -qF '通常の初回レビュー依頼' <<<"$step4"
  grep -qF '一周目照合の補足要求である場合に限り' <<<"$step4"
  for token in '固定 HEAD' '元の三表' '残差' '補足済み回数'; do
    grep -qF "$token" <<<"$step4" || { echo "missing: $token"; return 1; }
  done
}

@test "gate-runner (#359): on-hold lists unprocessed row 6, and needs-decider also covers the return after the owner's answer" {
  hold="$(awk '/^### 保留のとき/{f=1;next} /^### /{f=0} f' "${HOLD}")"
  grep -qF '順 6・未裁定' <<<"$hold"
  nd="$(awk '/^### needs-decider のとき/{f=1;next} /^### |^```$/{f=0} f' "${TRIAGE}")"
  grep -qF '主の回答のあとに未処理の順 6' <<<"$nd"
}

@test "gate-runner (#359): owner-answer and decider-ruling resumes refer to the mixed paragraph and do not go to failed early" {
  for key in '保留の解除' '決める役の裁定受領'; do
    line="$(grep -F -- "**$key**" "$HOLD" "$TRIAGE" | cut -d: -f2-)"
    [ -n "$line" ] || { echo "no line: $key"; return 1; }
    grep -qE 'pr-review-gate 手順 2-1 の混在の段落|`(stages/)?triage-convergence\.md` の混在の段落' <<<"$line" || { echo "$key lacks mixed ref"; return 1; }
    grep -qF 'failed に進まない' <<<"$line" || { echo "$key lacks guard"; return 1; }
  done
  grep -F '**決める役の裁定受領**' "$TRIAGE" | grep -qF '裁定なし（入力不足）'
}

@test "gate-runner (#357): the post-fix re-review matches row 3 in two stages, pre-fix SHA and HEAD" {
  line="$(grep -F '**W の修正後の再レビュー**' "${TRIAGE}")"
  grep -qF '修正前 SHA と HEAD の 2 段' <<<"$line"
  grep -qF 'pr-review-gate 手順 2-1 の仕分け表の順 3' <<<"$line"
}

@test "gate-runner (#359): the reviewer-summary resume returns only the hold when row 5 mixes with rows 2-4 or row 6" {
  line="$(grep -F '**レビュアーの要約受領**' "$GATE")"
  grep -qF '順 5 と順 2〜4、または順 5 と順 6 が混ざれば保留だけを先に返す' <<<"$line"
  grep -qF '保留と `needs-decider` を同じ return で指示しない' <<<"$line"
}

@test "gate-runner (#377): the row-3 second stage runs review-hit-set.py with --head and the fetched 40-digit HEAD" {
  line="$(grep -F '**W の修正後の再レビュー**' "${TRIAGE}")"
  grep -qF 'review-hit-set.py' <<<"$line"
  grep -qF -- '--head <HEAD の 40 桁 SHA>' <<<"$line"
  grep -qF 'git fetch' <<<"$line"
  grep -qF 'pr-review-gate 手順 2-1 の仕分け表の順 3' <<<"$line"
}

@test "gate-runner (#441): when HEAD moves on an accepted PR, try pr-review-gate step 3-c before asking the owner" {
  line="$(awk '/^### この段で起こされたときの入力/{f=1;next} /^##/{f=0} f' "$HOLD" | grep -F '許容済みの PR で HEAD が動いた')"
  grep -qF '主に聞く前に' <<<"$line"
  grep -qF 'pr-review-gate 手順 3-c' <<<"$line"
}

@test "gate-runner (#554): the Status-to-next-stage table routes a row-3-only failed back to triage" {
  row="$(grep -E '^\| failed \|' "$GATE")"
  [ -n "$row" ] || { echo "no failed row"; return 1; }
  grep -qF '順 3 だけなら `照合と振り分け`' <<<"$row"
  grep -qF '`前提確認と重さ判定`' <<<"$row"
  grep -E '^\| `次の段へ` \|' "$GATE" | grep -qF '`合格処理`'
  grep -E '^\| 保留 \|' "$GATE" | grep -qF '`保留の解除`'
  grep -E '^\| passed / review-incomplete / 重複で降りた \|' "$GATE" | grep -qF '`なし`'
  grep -E '^\| needs-reviewer / needs-decider / needs-fix-check \|' "$GATE" | grep -qF '`照合と振り分け`'
}

@test "gate-runner (#1016): the hold-release row also reads triage.md when the owner answers split off" {
  row="$(grep -E '^\| 保留の解除（' "$GATE")"
  [ -n "$row" ] || { echo "no hold-release row"; return 1; }
  grep -qF '`stages/hold.md`' <<<"$row"
  grep -qF '切り出しの確認に「切り出す」と答えられたときは加えて' <<<"$row"
  grep -qF '`stages/triage-nonblocking.md` の置き場所の段落・候補探し' <<<"$row"
  grep -qF '`stages/triage-epic.md` の段 C の節' <<<"$row"
}

@test "gate-runner (#554): each stage's develop section describes the input for a fresh G of that stage" {
  for f in "$TRIAGE" "$HOLD" "$PASS_STAGE" "$PREPARE"; do
    grep -qE '^### この段で起こされたときの入力' "$f" || { echo "no input subsection in $f"; return 1; }
    if grep -qE '^### 再開' "$f"; then echo "resume subsection remains in $f"; return 1; fi
    if grep -qF 'SendMessage で G に' "$f"; then echo "SendMessage to G in $f"; return 1; fi
  done
  # 再レビューの前提確認と重さ判定の G は収束ルールの節を読み、前の周の指摘を仕分けコメントから取る
  inp="$(awk '/^### この段で起こされたときの入力/{f=1;next} /^##/{f=0} f' "$PREPARE")"
  grep -qF '収束ルール' <<<"$inp"
  grep -qF '仕分けコメント' <<<"$inp"
  # 合格処理の G は保留の解除のあと手順 5 の真正性確認から入る
  inp="$(awk '/^### この段で起こされたときの入力/{f=1;next} /^##/{f=0} f' "$PASS_STAGE")"
  grep -qF '段: 保留の解除' <<<"$inp"
  grep -qF '真正性確認' <<<"$inp"
  grep -qF '3-c' <<<"$inp"
  # 保留の解除の G は別の段の作業をせず 次の段へ で返す
  inp="$(awk '/^### この段で起こされたときの入力/{f=1;next} /^##/{f=0} f' "$HOLD")"
  grep -qF '`次の段へ`' <<<"$inp"
  grep -qF '`次の段: 前提確認と重さ判定`' <<<"$inp"
  grep -qF '`次の段: 合格処理`' <<<"$inp"
  # 照合と振り分けの G は止める指摘が無ければ止めない指摘の振り分け表に通してから 次の段へ（#985）
  inp="$(awk '/^### この段で起こされたときの入力/{f=1;next} /^##/{f=0} f' "$TRIAGE")"
  grep -qF '止めない指摘の振り分け表に通す' <<<"$inp"
  grep -qF '`次の段: 合格処理`' <<<"$inp"
}

@test "gate-runner (#582): after the hold release, pass enters step 5 only when a risk declaration for the current HEAD exists" {
  inp="$(awk '/^### この段で起こされたときの入力/{f=1;next} /^##/{f=0} f' "$PASS_STAGE")"
  # 照合と振り分けのあとは段で見分け、保留の解除が返す `次の段: 合格処理` と重ならない
  grep -qF '前の Gate Result が `段: 照合と振り分け`' <<<"$inp"
  if grep -qF '前の Gate Result が `次の段: 合格処理`' <<<"$inp"; then echo "overlapping entry"; return 1; fi
  rel="$(echo "$inp" | grep -F '段: 保留の解除')"
  grep -qF '`## リスク宣言`' <<<"$rel"
  grep -qF '真正性確認' <<<"$rel"
  grep -qF '`declarations.md` の手順 3' <<<"$rel"
}

@test "role types and screen checker are wired through develop" {
  skill="${PLUGIN_DIR}/skills/develop/SKILL.md"
  codex="${PLUGIN_DIR}/references/develop-providers/claude.md"
  screen="${ROLES}/screen-checker.md"
  grep -E '^\| 作業者 ' "$skill" | grep -qF 'dev-workflow:worker'
  grep -E '^\| ゲート実行者 ' "$skill" | grep -qF 'dev-workflow:gate-runner'
  grep -E '^\| 画面確認' "$skill" | grep -qF '**V**'
  section "$skill" '1 ループ' | grep -qF '担当種別 `dev-workflow:worker`'
  section "$skill" '1 ループ' | grep -qF '担当種別 `dev-workflow:gate-runner`'
  grep -m1 '担当種別 `dev-workflow:worker`' "$W_COMMON"
  grep -m1 '担当種別 `dev-workflow:gate-runner`' "$GATE"
  ! worker_all | grep -q 'W が `/wt-setup`' || return 1
  section "$skill" 'worktree の用意' | grep -qF 'op:workspace-prepare'
  grep -qF '/wt-setup' "${PLUGIN_DIR}/references/develop-providers/claude.md"
  for f in "$W_SPEC" "$W_IMPL" "$W_FINISH"; do
    if grep -qE 'openspec (new change|validate <|archive <|--version)' "$f"; then echo "worker still runs the openspec CLI: $f"; return 1; fi
  done
  if section "$W_IMPL" '(3a) 実装＋verify' | grep -qF '/opsx:'; then return 1; fi
  if section "$W_FINISH" '(3b) archive＋PR＋仕様宣言' | grep -qF '/opsx:'; then return 1; fi
  if worker_all | grep '/opsx:' | grep -v -e 本体 -e 主; then return 1; fi
  ! worker_all | grep -qF 'ls .claude/commands/opsx/' || return 1
  loop="$(section "$skill" '1 ループ')"
  if grep -qE '/opsx:(ff|apply|verify|archive)' <<<"$loop"; then return 1; fi
  if grep -qE 'openspec (new change|validate|archive)' <<<"$loop"; then return 1; fi
  grep -qF '仕様シナリオ' <<<"$loop"
  codex_procedures | grep -qF 'dev-workflow:worker'
  codex_procedures | grep -qF 'dev-workflow:gate-runner'
  if grep -qE '^\| \*\*openspec' "$skill"; then return 1; fi
  if grep -E '^\| (仕様レビュアー|R1|G が要求するレビュアー)' "$skill" | grep -qE 'dev-workflow:(worker|gate-runner)'; then return 1; fi
  if grep -qE '(`worker` role|`gate` role|W の phase|G の phase)[^、。]*general-purpose' "$codex"; then return 1; fi
  section "$W_IMPL" '(3a) 実装＋verify' | grep -qF '画面確認:'
  [ -f "$screen" ]
  grep -qF '画面確認結果: (合格|不合格|実行不能)' "$screen"
  grep -qE '編集.*commit.*投稿|編集.*投稿.*commit' "$screen"
  grep -qF 'dev-workflow:worker' "$codex"
  grep -qF 'dev-workflow:gate-runner' "$codex"
  grep -qF 'dev-workflow:decider' "$codex"
  grep -qF 'dev-workflow:worker' "${PLUGIN_DIR}/README.md"
  grep -qF 'dev-workflow:gate-runner' "${PLUGIN_DIR}/README.md"
}

@test "gate-runner (#722): the reviewer-summary branch sends end-of-round leftovers to the fix-check and never pairs it with needs-decider" {
  line="$(grep -F 'レビュアーの要約受領' "$GATE" | grep -v '「レビュアーの要約受領」')"
  [ -n "$line" ] || { echo "no reviewer-summary resume line"; return 1; }
  grep -qF '判定に回す条件に当たれば `needs-fix-check`' <<<"$line"
  grep -qF '`needs-fix-check` と `needs-decider` を同じ return で指示しない' <<<"$line"
  grep -qF '順 2〜4 をそのまま使わない' <<<"$line"
  # 段ごとの入力の文に直し方の判定の受領がある
  grep -F '段ごとの入力のうち' "$GATE" | grep -qF '直し方の判定の受領'
}

# ===== 許容の引き継ぎの判定役（issue #1238）=====

@test "gate-runner (#1238): Status list and next-stage table carry needs-carryover-judge routed to the pass stage" {
  common="$(awk '/^## Gate Result/{f=1} f&&/^```$/{exit} f' "$GATE")"
  echo "$common" | grep -E '^- Status: ' | grep -qF 'needs-carryover-judge'
  grep -qxF '| needs-carryover-judge | `合格処理` |' "$GATE"
  grep -F 'Status ごとの欄の書式は' "$GATE" | grep -qF '`needs-carryover-judge` は `stages/hold.md`'
}

# ===== 論点なしの確認（issue #1653）=====

@test "gate-runner (#1653): Status list and next-stage table carry needs-no-point-check routed to the pass stage" {
  common="$(awk '/^## Gate Result/{f=1} f&&/^```$/{exit} f' "$GATE")"
  echo "$common" | grep -E '^- Status: ' | grep -qF 'needs-no-point-check'
  grep -qxF '| needs-no-point-check | `合格処理` |' "$GATE"
  grep -F 'Status ごとの欄の書式は' "$GATE" | grep -qF '`needs-no-point-check` は `stages/hold.md`'
}

@test "gate-runner (#1653): the pass rows take the no-point check record" {
  row="$(grep -E '^\| 合格処理 \|' "$GATE")"
  grep -qF '論点なしの確認を受け取ったとき' <<<"$row"
  grep -qF '論点なしの確認の記録の URL' <<<"$row"
  grep -qF '`needs-no-point-check`' <<<"$row"
  rf="$(grep -E '^\| 合格処理（手順 3' "$GATE")"
  grep -qF '`needs-no-point-check` を返すとき' <<<"$rf"
}

# W と G が return に書く宣言は return-declaration.md に置き、閾値の環境変数名と移す前のファイルの中を指す句を持たない（#1683）
@test "return-declaration.md carries the declaration without env names or in-file references to decision-criteria (#1683)" {
  RD="${PLUGIN_DIR}/skills/develop/references/return-declaration.md"
  [ -f "$RD" ] || return 1
  grep -qF '  - `工程完了: <工程名>`（例: `工程完了: 仕様化まで`、`工程完了: 実装＋verify`）' "$RD" || return 1
  grep -qF '  - `工程中断: <理由>`（例: `工程中断: テスト完了待ち`）' "$RD" || return 1
  grep -qF '成果一覧を書いていても、そのバックグラウンドコマンドが完了していなければ `工程完了:` を宣言してはならない' "$RD" || return 1
  grep -qF '**強制停止で止まった場合は、成果を書いていても `工程中断:`**' "$RD" || return 1
  if grep -qF 'DEV_WORKFLOW_' "$RD"; then echo "環境変数名がある" >&2; return 1; fi
  if grep -qF '上の表' "$RD"; then echo "「上の表」がある" >&2; return 1; fi
  if grep -qF '上の「手渡しの許可」' "$RD"; then echo "「上の「手渡しの許可」」がある" >&2; return 1; fi
  # 本体向けの節は decision-criteria.md に残り、冒頭で return-declaration.md を指す
  DC="${PLUGIN_DIR}/skills/develop/references/decision-criteria.md"
  section "$DC" 'コンテキスト上限（サブエージェントの手渡し）' | grep -qF 'references/return-declaration.md' || return 1
  if grep -qF '**W / G 側の宣言義務**' "$DC"; then echo "宣言義務が decision-criteria.md に残っている" >&2; return 1; fi
}

@test "gate-runner (#166): the pass stage row and the Status-field index both name the 4-2 failed" {
  g="$(cat "$GATE")"
  grep -E '^\| 合格処理 \|' "$GATE" | grep -qF 'failed（確かめ方の非 0、手順 4-2 の食い違い、または'
  grep -F 'Status ごとの欄の書式は各段の' "$GATE" | grep -qF '`failed`（手順 4-2 の説明の食い違い）が `stages/pass.md`'
}

# spec: split-pr-on-growth（区切りの PR は Refs で issue を閉じず、archive しない）
@test "worker/finish.md branches on the split PR line: no archive, Refs body, split-PR declaration" {
  F="${ROLES}/worker/finish.md"
  grep -qF '本体の再開指示に `区切りの PR: <k> 本目` の行がある' "$F" || return 1
  grep -qF 'PR は作業ブランチから今の HEAD（区切りの commit）で作る' "$F" || return 1
  grep -qF '最初の参照を `Refs #<issue>`、`Closes`・`Fixes` を書かない' "$F" || return 1
  grep -qF '仕様宣言は区切りでない PR と同じシナリオの形' "$F" || return 1
  if grep -qF '未 archive' "$F"; then echo "finish.md still has the unarchived form" >&2; return 1; fi
}

# spec: dev-workflow-pr-split「作業役は項目を単独でマージできる順に進め、項目ごとに commit を区切る」Scenario「手順書に書いてある」（#1958）
@test "pr split (#1958): implement.md orders items, cuts commits per item, measures and returns two lines" {
  for k in '単独でマージできる順' '`区切り: 項目 <番号>`' '項目の途中の変更を混ぜない' \
           'pr-split-check.sh' '`区切り: <HEAD の 40 桁>`' '`区切りのきっかけ: <triggers の語を読点で>`' \
           '測れなかった' '`区切りのきっかけ: 待ち`' '変えずに返せる場合だけ' \
           'PR を自分で分けない' '区切りの PR が開いているあいだに W が起こされるのはその PR の直しのときだけ'; do
    grep -qF -- "$k" "$W_IMPL" || { echo "missing in implement.md: $k"; return 1; }
  done
}
