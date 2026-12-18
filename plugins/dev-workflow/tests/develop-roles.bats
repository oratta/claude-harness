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

@test "roles: all three role files exist" {
  [ -f "$WORKER" ]
  [ -f "$W_COMMON" ] && [ -f "$W_SPEC" ] && [ -f "$W_IMPL" ] && [ -f "$W_FINISH" ]
  [ -f "$REVIEWER" ]
  [ -f "$GATE" ]
}

# ===== worker.md =====

@test "worker: does not re-run openspec new change when artifacts exist" {
  # change を作らない: 手順に openspec new change が無く、openspec/changes/ にファイルを作らない
  if grep -qF 'openspec new change' "$W_SPEC"; then echo "worker/spec.md still runs openspec new change"; return 1; fi
  grep -qF '`openspec/changes/` にファイルを作らない' "$W_SPEC"
}


@test "worker: records the spec decision with the exact first-line regex via gh, and does not proceed before" {
  grep -qF '^仕様化判断: (する|しない)$' "$W_SPEC"
  grep -qE 'gh (issue|pr) comment' "$W_SPEC"
  grep -qE '記録(する|して)(前|まで)|記録せずに.*進(ま|んでは)' "$W_SPEC"
}

@test "worker: also carries the spec review result format for the record target" {
  grep -qF '^仕様レビュー: (APPROVE|REQUEST_CHANGES)$' "$W_COMMON"
}

@test "worker: Draft PR record target is created (empty commit -> push -> draft) before the spec decision" {
  grep -q 'git commit --allow-empty' "$W_SPEC"
  grep -q 'git push' "$W_SPEC"
  grep -q 'gh pr create --draft' "$W_SPEC"
  draft="$(grep -n 'gh pr create --draft' "$W_SPEC" | head -1 | cut -d: -f1)"
  decision="$(grep -nF '^仕様化判断: (する|しない)$' "$W_SPEC" | head -1 | cut -d: -f1)"
  [ "$draft" -lt "$decision" ]
}

@test "worker: PR body carries acceptance criteria and no Closes/Fixes/Refs when the PR is the record target" {
  grep -qE '受け入れ条件.*PR 本文|PR 本文.*受け入れ条件' "$W_SPEC"
  grep -qE '(Closes|Fixes|Refs).*(書かない|書いてはならない)' "$W_SPEC"
}

@test "worker: never creates a worktree itself (main prepares it)" {
  grep -qE 'worktree.*(切らない|作らない)' "$W_COMMON"
  ! worker_all | grep -q 'git worktree add' || return 1
}

@test "worker: pre-classification table names all 4 categories and is the single source" {
  grep -qF '重要実装の事前分類' "$PRE"
  grep -qF '聖域パス' "$PRE"
  grep -qF 'マージ権限' "$PRE"
  grep -qF '層間契約' "$PRE"
  grep -qF '課金/法務' "$PRE"
  grep -q '正本' "$PRE"
}

@test "worker: fable from the first round, AGENT_MODEL unchanged, budget modes cap escalation" {
  grep -qF '`model: fable`' "$PRE"
  grep -q '最初から' "$PRE"
  grep -qF 'AGENT_MODEL' "$PRE"
  # 残量モードの上限は言い換えず decision-criteria.md の優先順位の表を指す（#1683）
  grep -qF '優先順位の表は `skills/develop/references/decision-criteria.md`' "$PRE"
}

@test "worker: fallback record format points back to pr-review-gate" {
  grep -qF 'pr-review-gate' "$PRE"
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

@test "worker: TDD with evidence-backed completion, no execution-strategy branches" {
  grep -q 'Red' "$W_IMPL"
  grep -q 'Green' "$W_IMPL"
  grep -q 'exit code' "$W_IMPL"
  ! worker_all | grep -q 'delegate+verify' || return 1
  ! worker_all | grep -q 'workflow 型' || return 1
  ! worker_all | grep -q 'solo' || return 1
}

# (3) は (3a) 実装＋verify と (3b) archive＋PR＋仕様宣言 の 2 回の return に分かれる（#262）。
@test "worker: (3a) and (3b) are separate sections that each list their return contents" {
  a="$(section "$W_IMPL" '(3a) 実装＋verify')"
  b="$(section "$W_FINISH" '(3b) archive＋PR＋仕様宣言')"
  [ -n "$a" ] || { echo "no (3a) section in worker/implement.md"; return 1; }
  [ -n "$b" ] || { echo "no (3b) section in worker/finish.md"; return 1; }
  # (3a): 実装と verify まで。archive には進まない
  grep -qF '工程完了: 実装＋verify' <<<"$a"
  grep -q '検査コマンド' <<<"$a"
  grep -q 'exit code' <<<"$a"
  grep -qF 'changed-tests-check.py' <<<"$a"
  if grep -qF 'openspec validate <' <<<"$a"; then echo "(3a) still runs openspec validate" >&2; return 1; fi
  # 否定は `!` で書かない。bats（set -e）は `!` 付きコマンドの失敗を最終行以外で無視するため、
  # `! ... | grep -q ...` は退行を検出できない（bats 1.13 で実測）。
  if echo "$a" | grep -F 'openspec archive' | grep -vF '(3b)' | grep -q .; then
    echo "(3a) の節に openspec archive の実行指示がある" >&2
    return 1
  fi
  # (3b): archive 以降。PR 番号と仕様宣言のコメント URL を return に載せる
  grep -qF '工程完了: archive＋PR＋仕様宣言' <<<"$b"
  grep -qF 'archive はしない（変更フォルダを作らず移さない）' <<<"$b"
  if grep -qF 'openspec archive <' <<<"$b"; then echo "(3b) still runs openspec archive" >&2; return 1; fi
  grep -q 'PR #' <<<"$b"
  grep -q '仕様宣言のコメント URL' <<<"$b"
}

# ゲート合格まで PR を Draft のまま進める（#304）。W は Ready にせず、G が pr-review-gate 手順 5 で行う。
@test "worker: (3b) keeps the PR as Draft (gh pr create --draft) and leaves Ready to G" {
  b="$(section "$W_FINISH" '(3b) archive＋PR＋仕様宣言')"
  [ -n "$b" ] || { echo "no (3b) section in worker/finish.md"; return 1; }
  grep -q 'Draft のまま' <<<"$b"
  grep -qF 'gh pr create --draft' <<<"$b"
  echo "$b" | grep -F 'Ready 化' | grep -qF '手順 5'
  if grep -qE 'gh pr ready|Ready for Review.*切り替え' <<<"$b"; then
    echo "(3b) の節に W が Ready に切り替える記述がある（Ready 化は G の手順 5）" >&2
    return 1
  fi
}

# opsx スラッシュコマンドが無く openspec CLI だけある経路も、(3a)/(3b) の区切りは同じでなければ
# ならない（#262 のゲート指摘。この段落だけ旧来の「実装 → archive」一括のまま残っていた）。
@test "worker: CLI path stops at verify in (3a) and archives in (3b)" {
  s="$(section "$W_SPEC" '仕様化する場合（(1) の終わり）')"
  [ -n "$s" ] || { echo "no spec-writing section in worker/spec.md"; return 1; }
  section "$W_IMPL" '(3a) 実装＋verify' | grep -qF 'changed-tests-check.py'
  section "$W_FINISH" '(3b) archive＋PR＋仕様宣言' | grep -qF '紙に決まりを足す'
  section "$W_FINISH" '(3b) archive＋PR＋仕様宣言' | grep -qF 'spec-sheets-lint.sh'

}

@test "worker: the context cap section names the three stages and forbids finer splits" {
  s="$(section "$W_COMMON" 'コンテキスト上限と手渡し')"
  [ -n "$s" ] || { echo "no context cap section in worker/common.md"; return 1; }
  grep -qF '(1) 仕様化まで' <<<"$s"
  grep -qF '(3a) 実装＋verify' <<<"$s"
  grep -qF '(3b) archive＋PR＋仕様宣言' <<<"$s"
  # 「(3) をこれより細かく切らない」の箇条は本体向けの理由なので develop の SKILL.md の (3) に移した（#556）
  if grep -qF 'これより細かく' <<<"$s"; then echo "common.md に (3) を細かく切らない箇条が残っている" >&2; return 1; fi
  step3="$(awk '/^\(3\) W を .*op:role-resume.*で再開/{f=1} f&&/^\(4\) /{exit} f' "${PLUGIN_DIR}/skills/develop/SKILL.md")"
  grep -qF 'これより細かく' <<<"$step3"
  grep -q '固定分' <<<"$step3"
  grep -qF '実装の途中で交代すると設計意図を再発明する' <<<"$step3"
  if grep -qF '理由の正本は references/roles/worker.md' <<<"$step3"; then echo "SKILL.md の (3) が worker.md を理由の正本として指している" >&2; return 1; fi
}

# W の return に「読んだコードの要点」を載せ、後任は読む場所の案内として使う（#555）
@test "worker: the context cap section defines the read-code pointers field (W only, file:line, 20 lines) and tells the successor to re-read before editing" {
  s="$(section "$W_COMMON" 'コンテキスト上限と手渡し')"
  [ -n "$s" ] || { echo "no context cap section in worker/common.md"; return 1; }
  grep -qF '読んだコードの要点' <<<"$s"
  grep -qF 'W の場合のみ必須' <<<"$s"
  grep -qF '20 行' <<<"$s"
  grep -qF '<リポジトリ相対パス>:<開始行>-<終了行> — <分かったこと>' <<<"$s"
  # 手渡しで起こされたときの箇条に、要点は案内で編集前に自分で読んで確かめる旨がある
  echo "$s" | grep -F '手渡しで起こされたら' | grep -qF '案内'
  echo "$s" | grep -F '手渡しで起こされたら' | grep -qF '編集する前に該当範囲を自分で読んで確かめる'
}

# 途中で締める W は次に直す箇所を `パス:行` で渡し、手渡された後任は手順書の該当の節だけを読む（#2241）
@test "worker: a W closing mid-process names the next fix as path:line, and the handed-over W reads only the relevant sections" {
  s="$(section "$W_COMMON" 'コンテキスト上限と手渡し')"
  [ -n "$s" ] || { echo "no context cap section in worker/common.md"; return 1; }
  # 欄の見出しと 1 行の形（パス:行）
  grep -qF '`次に直す箇所:`' <<<"$s" || { echo "次に直す箇所の欄が無い" >&2; return 1; }
  grep -qF '<リポジトリ相対パス>:<行> — ' <<<"$s" || { echo "次に直す箇所の書式（パス:行）が無い" >&2; return 1; }
  # 途中で締める return（工程中断・通知で締めた・トリップワイヤー）に書くこと
  echo "$s" | grep -F '次に直す箇所' | grep -qF '工程中断:' || { echo "途中で締める return に書く旨が無い" >&2; return 1; }
  # 手渡しで起こされたときの箇条に、手順書は該当の節だけを読む旨がある
  echo "$s" | grep -F '手渡しで起こされたら' | grep -qF '該当の節だけを読む' || { echo "該当の節だけを読む旨が無い" >&2; return 1; }
  # return-declaration.md の通知で締めるときの成果一覧にも欄が入る
  grep -F '**通知を受けたら**' "${PLUGIN_DIR}/skills/develop/references/return-declaration.md" | grep -qF '次に直す箇所' \
    || { echo "return-declaration.md の通知で締める成果一覧に次に直す箇所が無い" >&2; return 1; }
}

@test "worker: (3a) return and the escalation tripwire list include the read-code pointers" {
  a="$(section "$W_IMPL" '(3a) 実装＋verify')"
  t="$(section "$W_COMMON" '昇格トリップワイヤー（W が return で報告する）')"
  [ -n "$a" ] || { echo "no (3a) section in worker/implement.md"; return 1; }
  [ -n "$t" ] || { echo "no tripwire section in worker/common.md"; return 1; }
  grep -qF '読んだコードの要点' <<<"$a"
  grep -qF '読んだコードの要点' <<<"$t"
}

@test "worker: tasks.md and the no-spec return carry the touch range (file:line) that may drift" {
  s="$(section "$W_SPEC" '仕様化する場合（(1) の終わり）')"
  [ -n "$s" ] || { echo "no spec-writing section in worker/spec.md"; return 1; }
  grep -qF '触る範囲: <パス>:<開始行>-<終了行>' <<<"$s"
  grep -qF 'ずれうる' <<<"$s"
  grep -qF '編集前に該当範囲を読む' <<<"$s"
  grep -qF 'return に書く' <<<"$s"
  if grep -qF 'tasks.md' "$W_SPEC"; then echo "worker/spec.md still writes tasks.md"; return 1; fi
  section "$W_SPEC" '仕様化判断（opsx / openspec の要否）と記録' \
    | grep -F '仕様化しないと判定した場合は' | grep -qF '触る範囲:'
}

@test "worker: split judgement is based on the issue text, and unmanned splits into child issues with blocked_by" {
  grep -q 'dependencies/blocked_by' "$W_SPEC"
  grep -q 'references/spec-decision.md' "$W_SPEC"
}

# ===== spec-reviewer.md =====

@test "reviewer: six review criteria are listed with spec path + requirement name on conflict" {
  s="$(section "$REVIEWER" 'レビュー観点')"
  grep -qF '1. **受け入れ条件の一意性**' <<<"$s"
  grep -qF '2. **固有値の直書き**' <<<"$s"
  grep -qE 'config|引数' <<<"$s"
  grep -qF '3. **前提の明記**' <<<"$s"
  grep -qF '4. **守備範囲の明記**' <<<"$s"
  grep -qF '5. **変えるテストの要否**' <<<"$s"
  if grep -qE 'proposal.*specs.*design.*tasks|既存.*openspec/specs' "$REVIEWER"; then echo "spec-reviewer.md still reviews openspec artifacts"; return 1; fi
}

@test "reviewer (#287): coverage criterion is in the review criteria section, limited to input-checking requirements, missing one is REQUEST_CHANGES" {
  s="$(section "$REVIEWER" 'レビュー観点')"
  [ -n "$s" ] || { echo "no review criteria section in spec-reviewer.md"; return 1; }
  grep -qF '## レビュー観点（5 つ' <<<"$s"
  grep -q '守備範囲' <<<"$s"
  grep -qF '入力を検査・判定する要件' <<<"$s"
  # 段落に改行が入っても節内の共起として検査できるよう、節を 1 行に潰してから grep する（#389）
  flat="$(echo "$s" | tr '\n' ' ')"
  grep -qE '守備範囲.*REQUEST_CHANGES|REQUEST_CHANGES.*守備範囲' <<<"$flat"
  # ①②か③の欠落は BLOCKER、④だけの欠落は SHOULD_FIX（#389）
  grep -qE '（①②）.*（③）.*BLOCKER.*④だけが無いとき.*SHOULD_FIX' <<<"$flat"
}

@test "reviewer (#287): coverage criterion is not applied retroactively to existing specs" {
  section "$REVIEWER" 'レビュー観点' | grep -qF '遡及しない'
}

@test "reviewer: read-only and grep-first" {
  grep -qE '読み取り専用|変更しない' "$REVIEWER"
  grep -q 'grep' "$REVIEWER"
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

@test "reviewer: spawned with explicit model, default opus, fable via pre-classification.md" {
  grep -q 'model' "$REVIEWER"
  grep -q '`model: opus`' "$REVIEWER"
  grep -qE '事前分類.*fable|fable.*事前分類' "$REVIEWER"
  grep -q 'pre-classification.md' "$REVIEWER"
}

@test "reviewer: budget modes point at the priority table in decision-criteria.md" {
  # 値ごとの上限は decision-criteria.md の優先順位の表が正本で、R1 の指示書はそこを 1 行で指す（#1683）
  grep -qF '適用は `codex-develop.py request` が行う' "$REVIEWER"
  grep -qF '優先順位の表は `skills/develop/references/decision-criteria.md`' "$REVIEWER"
  # 表の行（reserve の interactive の扱いなど）を言い換えて書かない
  run grep -cE 'interactive の `reserve`' "$REVIEWER"
  [ "$output" = "0" ]
}

@test "reviewer: return format has Spec Review Result with BLOCKER / SHOULD_FIX / NOTE" {
  grep -q 'Spec Review Result' "$REVIEWER"
  grep -q 'BLOCKER' "$REVIEWER"
  grep -q 'SHOULD_FIX' "$REVIEWER"
}

# ===== gate-runner.md =====

@test "gate-runner (#576): skips the pr-review-gate index and never instructs G to read SKILL.md" {
  grep -qF '索引 `skills/pr-review-gate/SKILL.md` は読まない' "$GATE"
  # パスと Markdown の閉じバッククォートを許容し、「読んでから」「も読む」「開く」も拾う。
  # 「読まない」「読まず」を含む行（否定の明示）と索引の所在説明は拾わない。
  local hits
  hits=$(gate_scope | grep -E 'SKILL\.md`?[[:space:]]*(を|も)[[:space:]]*(Read|読|開)' | grep -vE '読ま(ない|ず)' || true)
  if [ -n "$hits" ]; then
    echo "G の指示書に SKILL.md を読む肯定の指示がある: $hits" >&2
    return 1
  fi
}

@test "worker (#576): spec declaration points to declarations.md as the source of truth" {
  worker_all | grep -qF 'skills/pr-review-gate/declarations.md'
  grep -F '仕様宣言' "$W_FINISH" | grep -F '正本' | grep -qF 'skills/pr-review-gate/declarations.md'
}

@test "gate-runner: reads pr-review-gate and runs steps 1-5" {
  grep -q 'pr-review-gate' "$GATE"
  grep -qE '手順 ?1 ?〜 ?5|1〜5' "$GATE"
}

@test "gate-runner: Codex is invoked from Bash (codex exec with flags or codex-companion.mjs), not via slash/subagent" {
  grep -qF 'codex exec -c approval_policy=never -c model_reasoning_effort=medium' "${REVIEW_RUN}"
  grep -qF 'codex-companion.mjs' "$GATE"
  grep -q '/codex:adversarial-review' "${REVIEW_RUN}"
  grep -q 'codex:codex-rescue' "${REVIEW_RUN}"
  grep -qE '(使えない|使わない|呼べない)' "$GATE"
}

@test "gate-runner: needs-reviewer return payload (light/full + reason, PR + HEAD SHA, model + reason, acceptance criteria location)" {
  n="$(section "${PREPARE}" 'needs-reviewer')"
  grep -q 'light' <<<"$n"
  grep -q 'full' <<<"$n"
  grep -q '根拠' <<<"$n"
  grep -q 'HEAD SHA' <<<"$n"
  grep -q 'PR 番号' <<<"$n"
  grep -q '推奨モデル' <<<"$n"
  grep -q '受け入れ条件の所在' <<<"$n"
}

@test "gate-runner: spawned by name per stage, and the triage G posts the reviewer line (#554)" {
  grep -q '名前付き' "$GATE"
  grep -qF '段ごとに新しい G を起こす' "$GATE"
  grep -qF 'レビュー実行者:' "$GATE"
  grep -qE 'レビュー実行者:.*G が|G が.*レビュー実行者:' "${TRIAGE}"
}

@test "gate-runner: failed return carries the step 2-2 cause classification" {
  grep -q '実装品質起因' "${TRIAGE}"
  grep -q '仕様が曖昧' "${TRIAGE}"
  grep -q '誤検出' "${TRIAGE}"
}

@test "gate-runner: step 5 summary includes Ready (only when Draft) and the passed return has a Ready result field" {
  todo="$(section "$GATE" 'やること')"
  [ -n "$todo" ] || { echo "no やること section in gate-runner.md"; return 1; }
  echo "$todo" | grep -F 'agent-review:passed' | grep -qF 'Draft なら Ready'
  grep -qF 'Ready 化: 実施した | 対象外（元から非 Draft）' "${PASS_STAGE}"
}

@test "gate-runner (#281): round-2 return sorts findings by quote or follow-up issue URL" {
  grep -q '仕分け' "$GATE"
  grep -q '引用' "${REVIEWER_BRIEF}"
  grep -q 'follow-up issue' "$GATE"
}

@test "gate-runner (#354): row-5 findings return as on-hold for split-off confirmation, not proposing a third round" {
  grep -q '切り出しの確認' "$GATE"
  grep -q '3周目を提案しない' "${HOLD}"
  ! gate_scope | grep -qF '2周目キャップ' || return 1
}

@test "gate-runner (#281): round field covers round 3+ after owner go-ahead and full review line counts" {
  grep -qE '周回: .*3以降（直し方の判定・主の回答・決める役の裁定のどれかあり）' "$GATE"
  grep -q '全体レビュー' "$GATE"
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

@test "gate-runner (#281): the round-2 sorting field sits above the Status-specific sections" {
  common="$(awk '/^## Gate Result/{f=1} f&&/^### /{exit} f' "$GATE")"
  [ -n "$common" ] || { echo "no Gate Result block in gate-runner.md"; return 1; }
  grep -q '仕分け' <<<"$common"
  grep -q 'follow-up issue' <<<"$common"
  run sh -c "awk '/^### failed のとき/{f=1;next} /^### /{f=0} f' '$GATE' | grep -F '2周目の終わりにやること'"
  [ "$status" -ne 0 ]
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

@test "gate-runner: return formats cover passed / failed / on-hold" {
  grep -q 'passed' "$GATE"
  grep -q 'failed' "$GATE"
  grep -q '保留' "$GATE"
}

@test "gate-runner: G itself defaults to sonnet; the reviewer is opus or the decider type for merge conditions / cross-layer contracts" {
  real_gate="${ROLES}/gate-runner.md"
  grep -qF '正本は develop/SKILL.md「モデル」' "$real_gate"
  grep -qF 'G 自身は選び直さない' "$real_gate"
  grep -F '| G（`dev-workflow:gate-runner`）' "${PLUGIN_DIR}/skills/develop/SKILL.md" | grep -qF '中位（`sonnet`）'
  grep -F '| G が要求するレビュアー' "${PLUGIN_DIR}/skills/develop/SKILL.md" | grep -qF '上位（`opus`）'
  grep -F '| G が要求するレビュアー' "${PLUGIN_DIR}/skills/develop/SKILL.md" | grep -qF '`--pre-class` で `dev-workflow:decider`'
  ! gate_scope | grep -q 'マージ条件・聖域・層間契約' || return 1
  ! gate_scope | grep -q '聖域・層間契約による' || return 1
  ! gate_scope | grep -qE '実装品質起因なら.*`model: fable`' || return 1
  # 旧ラダー（実行役を 1 段ずつ上げる）は残さず、決める役の種別で上げる
  ! gate_scope | grep -q '1 段上' || return 1
  grep -F '| R1（' "${PLUGIN_DIR}/skills/develop/SKILL.md" | grep -qF '担当種別 `dev-workflow:decider`'
  grep -qF '一方だけ' "${TRIAGE}"
  grep -qF '実行役を最上位の格に上げない' "${TRIAGE}"
  grep -qF '`general-purpose` に `model: fable` は付けない' "${PREPARE}"
  grep -F '| R1（' "${PLUGIN_DIR}/skills/develop/SKILL.md" | grep -qF 'マージ条件・層間契約'
  grep -F '| R1（' "${PLUGIN_DIR}/skills/develop/SKILL.md" | grep -qF '聖域パスだけでは上げない'
}

# 上のテストは新文言の存在と一部の旧文言の不在しか見ておらず、同じ文書の別の段落
# （needs-reviewer 節のレビュアー説明・モデル節の優先順位）に「fable に触れれば model: fable」
# という旧案内が残っていても緑になっていた（PR #252 の agent-review:failed の指摘）。
# 文書全体を行単位で走査し、Fable に触れる行が決める役の種別を伴うことを要求する。
@test "gate-runner: every line that mentions Fable also names the decider type" {
  offenders="$(grep -in 'fable' "$GATE" | grep -iv 'decider' || true)"
  if [ -n "$offenders" ]; then
    echo "決める役の種別を伴わない Fable の言及が残っている:"
    echo "$offenders"
    false
  fi
}

# ---------- コンテキスト上限の規則は decision-criteria.md 1 箇所に置く（#261） ----------
#
# spec: dev-workflow-develop「コンテキスト上限の規則の本文は decision-criteria.md 1 箇所に置く」
# 同じ規則を複数の面に言い換えて置くと、次に閾値が変わったときどれかが必ず取り残される
# （#253 で 3 周続けて言い換え漏れが出た）。数値と環境変数名の在処をテストで固定する。

# 節の範囲だけを見るための切り出し。`## コンテキスト上限（サブエージェントの手渡し）` の行から
# 次の `## ` 見出し（`### ` 小見出しは含む）の直前までを取り出す。全文 grep だと、節の外へ
# 内容が移っても素通りしてしまう（G のレビュー指摘、#269 で対応）。
extract_context_cap_section() {
  awk '
    /^## コンテキスト上限（サブエージェントの手渡し）$/ { flag=1 }
    flag && /^## / && !/^## コンテキスト上限（サブエージェントの手渡し）$/ { exit }
    flag
  ' "$1"
}

@test "context cap: the canonical section holds the thresholds, the routes and the return prefixes" {
  dc="${PLUGIN_DIR}/skills/develop/references/decision-criteria.md"
  rd="${PLUGIN_DIR}/skills/develop/references/return-declaration.md"
  section="$(extract_context_cap_section "$dc")"
  [ -n "$section" ] || { echo "section not found in decision-criteria.md"; return 1; }
  # 節の冒頭で W と G の宣言の置き場所（return-declaration.md）を指す（#1683）
  grep -qF 'references/return-declaration.md' <<<"$section" || { echo "no pointer to return-declaration.md"; return 1; }
  # 正本は節（本体向け）と return-declaration.md（W と G の宣言）の 2 か所（#1683）
  section="${section}
$(cat "$rd")"
  # 3 つの環境変数と 2 つの既定値
  for token in DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP DEV_WORKFLOW_CONTEXT_TRIPWIRE 150000 220000; do
    grep -q -- "$token" <<<"$section" || { echo "missing in the context cap section: $token"; return 1; }
  done
  # 2 経路・通知時と強制停止時の振る舞い・return の 1 行目の書き分け
  grep -q '再開前チェック' <<<"$section"
  grep -q '途中計測' <<<"$section"
  grep -q '工程完了:' <<<"$section"
  grep -q '工程中断:' <<<"$section"
  grep -q 'pr-review-gate の手順 1〜5 を 1 グループ' <<<"$section"
}

@test "context cap: the other five faces point at the canonical section and restate nothing" {
  faces=(
    "${PLUGIN_DIR}/skills/develop/SKILL.md"
    "${PLUGIN_DIR}/skills/develop/references/roles/worker/common.md"
    "${PLUGIN_DIR}/skills/develop/references/roles/gate-runner.md"
    "${PLUGIN_DIR}/templates/escalation-tripwires.md"
    "${PLUGIN_DIR}/README.md"
  )
  for f in "${faces[@]}"; do
    [ -f "$f" ] || { echo "missing face: $f"; return 1; }
    # 正本への参照があること
    # decision-criteria.md「コンテキスト上限」か return-declaration.md を指す（#1683）
    if ! grep -q 'return-declaration.md' "$f"; then
      grep -q 'decision-criteria.md' "$f" || { echo "no pointer to decision-criteria.md or return-declaration.md: $f"; return 1; }
      grep -q 'コンテキスト上限' "$f" || { echo "no reference to the context cap section: $f"; return 1; }
    fi
    # 閾値の数値・環境変数名の再掲が無いこと
    for token in DEV_WORKFLOW_CONTEXT_CAP DEV_WORKFLOW_CONTEXT_HARD_CAP DEV_WORKFLOW_CONTEXT_TRIPWIRE 150000 220000 150K; do
      if grep -q -- "$token" "$f"; then
        echo "restated in ${f}: ${token}（正本は decision-criteria.md「コンテキスト上限」）"
        return 1
      fi
    done
  done
}

@test "context cap: worker.md tells the handoff target to look at uncommitted changes first" {
  grep -q '未コミット差分' "$W_COMMON"
  grep -q 'git status' "$W_COMMON"
}

@test "context cap: gate-runner returns the review body when the hard stop denies gh" {
  grep -q '工程中断:' "${ROLES}/gate-runner.md"
  grep -q 'gh pr comment' "${ROLES}/gate-runner.md"
  grep -q '代理投稿' "${ROLES}/gate-runner.md"
  # 本体側にも代理投稿する側の手順がある
  grep -q '代理投稿' "${PLUGIN_DIR}/skills/develop/SKILL.md"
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

@test "SKILL.md forbids isolation: remote for W / G" {
  grep -qF 'op:workspace-prepare' "${PLUGIN_DIR}/skills/develop/SKILL.md"
  grep -qF 'isolation: "remote" は禁止' "${PLUGIN_DIR}/references/develop-providers/claude.md"
  grep -qF 'remote 分離はしない' "${PLUGIN_DIR}/skills/develop/SKILL.md"
}

@test "gate-runner.md: commit is also main's job, not G's" {
  grep -qE 'commit.*本体が行う|本体が.*commit' "${ROLES}/gate-runner.md"
}

@test "gate-runner: legacy fallback is measured and App Server mode stays separate" {
  local doc token
  doc="$(awk '/^### レビューの実行者/{f=1;print;next} /^##/{f=0} f' "$REVIEW_RUN")"
  for token in '従来モード' '実測したバイナリ無し・認証切れ・タイムアウト' 'companion / slash command が無ければ' 'exec を試す' 'companion 導入は任意' 'command -v codex' 'auth.json' '未試行' '引数誤り・権限拒否・通信障害' '暗黙にフォールバックしない'; do
    grep -qF "$token" <<<"$doc"
  done
  grep -q '新 Codex モード.*App Server 固定.*適用しない' <<<"$doc"
  ! grep -q 'サブスク切れ' <<<"$doc" || return 1
}

@test "gate-runner: full needs-reviewer carries evidence also used in PR comment" {
  local doc token
  doc="$(section "${PREPARE}" 'needs-reviewer')"
  for token in '選んだ経路:' '実行コマンド:' '終了コード:' '出力の要点:' '実待ち時間:' '完了未確認'; do
    grep -qF "$token" <<<"$doc"
  done
  # 「レビュー実行者:」コメントの段落は照合と振り分けの段にある（#554）
  for token in '架空の終了コード' 'light 判定のため' 'full・実測した Codex 不可' '同じ証拠'; do
    grep -qF "$token" "${TRIAGE}" || { echo "missing in triage.md: $token"; return 1; }
  done
}

# ===== gate-runner.md: 指摘の固定書式と要約受領の分岐（issue #349・#352） =====

@test "gate-runner (#349): needs-reviewer payload names the step 2-1 reviewer block as the reviewer instruction" {
  n="$(section "$PREPARE" 'needs-reviewer')"
  line="$(echo "$n" | grep -F 'レビュアーに渡す指示:')"
  [ -n "$line" ] || { echo "no reviewer-instruction line in needs-reviewer"; return 1; }
  grep -qF 'stages/reviewer-brief.md` の手順 2-1' <<<"$line"
  grep -qF 'レビュアー向け指示ブロック' <<<"$line"
  for f in "$GATE" "$PREPARE"; do
    run grep -E '^\| `(blocking|should|nit)` \||`plausible`' "$f"
    [ "$status" -ne 0 ]
  done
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

@test "gate-runner (#349): the sorting field and on-hold section speak of stopping findings, not quotable ones" {
  common="$(awk '/^### return の書式（failed/{f=1;next} f&&/^### failed のとき/{exit} f' "$TRIAGE")"
  grep -qF '全周共通の判定で止める指摘が残' <<<"$common"
  hold="$(awk '/^### 保留のとき/{f=1;next} /^### /{f=0} f' "$HOLD")"
  grep -qF '全周共通の判定で止める指摘が残' <<<"$hold"
  for f in "$GATE" "$TRIAGE" "$HOLD"; do
    run grep -F '引用できる指摘が残' "$f"
    [ "$status" -ne 0 ]
  done
}

@test "gate-runner (#349 gate round 1): the sorting field and the round-2 cap record which of the three exceptions applies" {
  common="$(awk '/^### return の書式（failed/{f=1;next} f&&/^### failed のとき/{exit} f' "$TRIAGE")"
  echo "$common" | grep -F '仕分け' | grep -qF '例外 3 種のどれか'
  hold="$(awk '/^### 保留のとき/{f=1;next} /^### /{f=0} f' "$HOLD")"
  echo "$hold" | grep -F '切り出しの確認' | grep -qF '例外 3 種のどれか'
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

@test "gate-runner (#354): the sorting field covers every round and records row 3, row 4 and decider rulings" {
  common="$(awk '/^### return の書式（failed/{f=1;next} f&&/^### failed のとき/{exit} f' "$TRIAGE")"
  line="$(echo "$common" | grep -F '仕分け（')"
  grep -qF '指摘を受け取ったすべての周' <<<"$line"
  grep -qF '仕分け表' <<<"$line"
  grep -qF '受け入れ条件の外・その場で直した・直し方 N 行' <<<"$line"
  grep -qF '閉じた PR コメント URL' <<<"$line"
  grep -qF '決める役の裁定:' <<<"$line"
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

@test "worker (#354): W posts the row-3 table with the search command before pushing, and records row-4 fixes" {
  [ "$(grep -c '検索コマンド' "$W_IMPL")" -ge 1 ]
  grep -qF '投稿してから push' "$W_IMPL"
  grep -qF '`stages/triage-row3.md` の順 3' "$W_IMPL"
  ret="$(awk '/^\*\*\(3a\) の return に書くこと\*\*/{f=1} f&&/^## /{exit} f' "$W_IMPL")"
  grep -qF '受け入れ条件の外・その場で直した・直し方 N 行' <<<"$ret"
}

@test "develop SKILL.md (#354): step (4) handles needs-decider with the verdict-and-reasons contract" {
  sk="${PLUGIN_DIR}/skills/develop/SKILL.md"
  step4="$(develop_procedures)"
  [ -n "$step4" ] || { echo "no step (4) block"; return 1; }
  grep -qF 'passed / failed / 保留 / needs-reviewer / needs-decider' <<<"$step4"
  nd="$(develop_status needs-decider)"
  [ -n "$nd" ] || { echo "no needs-decider line in step (4)"; return 1; }
  for token in 'dev-workflow:decider' 'マージ可否と同じ可否と根拠の形で問う' '同じ型の指摘' '前の周の指摘' '対象ファイルのパス' '仕分け欄' '全部列挙してから直す' '切り出す' '照合と振り分けの G を新しく起こして渡す' '代理投稿しない'; do
    grep -qF "$token" <<<"$nd" || { echo "missing: $token"; return 1; }
  done
}

@test "develop SKILL.md (#354): the proxy-posting rule for decider returns names the row-6 exception" {
  sk="${PLUGIN_DIR}/skills/develop/SKILL.md"
  line="$(grep -F '本体がやること:' "$sk")"
  grep -qF '代理投稿する' <<<"$line"
  grep -qF '順 6' <<<"$line"
}

# ===== 一周目レビューの機械照合と補足上限（issue #355） =====

@test "gate-runner (#1457): a summary table goes through the same check and is not a missing table" {
  step="$(section "$GATE" '一周目の三表を機械照合する' | grep -F 'review-hit-set.py --repo <repo> <table-file>')"
  for token in '`全ヒット要約:` の行を持つ表も同じコマンドに渡す' '全行の本文が無いことを表の欠落として扱わない' '`summary:` / `extra:`' \
    '`contract:`（標準エラー出力）も残差にし' '10 行以下の語は全行の表で出し直す'; do
    grep -qF -- "$token" <<<"$step" || { echo "missing: $token"; return 1; }
  done
}

@test "gate-runner (#355): first-pass tables are mechanically checked before triage" {
  first="$(section "$GATE" '一周目の三表を機械照合する')"
  [ -n "$first" ] || { echo 'no first-pass reconciliation section'; return 1; }
  for token in '受け入れ条件' '変更点 ID' 'review-hit-set.py' '全ヒット集合' '固定した PR diff' '全ハンク' '指摘の仕分け前'; do
    grep -qF "$token" <<<"$first" || { echo "missing: $token"; return 1; }
  done
}

@test "gate-runner (#514): partitioned first pass reconciles union and routes residuals" {
  first="$(section "$GATE" '一周目の三表を機械照合する')"
  for token in 'レビュー重量:' '区画の数' '和集合' 'review-hit-set.py' 'P<k>-' '区画 1' '補足済み回数' 'レビュー三表:' '一周目の区画:' '区画に分けなかった'; do
    grep -qF "$token" <<<"$first" || { echo "missing: $token"; return 1; }
  done
  for token in '足りない区画' 'ハンク' '照合表' '受け入れ条件'; do
    grep -qF "$token" <<<"$first" || { echo "missing: $token"; return 1; }
  done
  supplement="$(section "$GATE" '補足レビュー結果の受領')"
  grep -qF '一周目の区画:' <<<"$supplement"
  grep -qF '和集合' <<<"$supplement"
  grep -qF '計算し直さない' <<<"$supplement"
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

@test "gate-runner (#355): later-round findings carry exactly one measurement category without changing routing" {
  common="$(awk '/^### return の書式（failed/{f=1;next} f&&/^### failed のとき/{exit} f' "$TRIAGE")"
  for token in '同じ文が複数か所' '場合分けの漏れ' '直したつもりで直っていない' '直しで新しく入った' 'いずれか 1 つ'; do
    grep -qF "$token" <<<"$common" || { echo "missing: $token"; return 1; }
  done
  grep -qF '停止判定と仕分け順を変えない' <<<"$common"
  grep -qF '仕分けの PR コメントにも記録' <<<"$common"
  grep -qF 'PR コメント URL' <<<"$common"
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

# ===== 仕分け表の追補（issue #357 #358 #359）=====

@test "develop SKILL.md (#358): needs-decider passes the record body, related comments and W's last return, and branches on the first line" {
  sk="${PLUGIN_DIR}/skills/develop/SKILL.md"
  step4="$(develop_procedures)"
  nd="$(develop_status needs-decider)"
  [ -n "$nd" ] || { echo "no needs-decider line in step (4)"; return 1; }
  for token in '記録先の本文' '関連コメント' 'W の直近の return' '`裁定: 可`' '`裁定: 否`' '`不足: <足りないもの>`' \
    '1 行目で分岐' '裁定として扱わず' '1 回だけ依頼し直す' '裁定なし（入力不足）' '3 形のどれにも一致しなければ'; do
    grep -qF -- "$token" <<<"$nd" || { echo "missing: $token"; return 1; }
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

@test "worker (#357): the row-3 list paragraph records the pre-fix SHA and does not restate the columns" {
  para="$(grep -F '**G から一覧を求められた指摘' "$W_IMPL")"
  grep -qF '修正前 SHA' <<<"$para"
  grep -qF '修正に着手する直前の HEAD' <<<"$para"
  grep -qF '`stages/triage-row3.md` の順 3' <<<"$para"
  run sh -c "cat \"$WORKER\" \"$W_COMMON\" \"$W_SPEC\" \"$W_IMPL\" \"$W_FINISH\" \"$PRE\" | grep -F '| ファイル | 行（修正前 SHA） |'"
  [ "$status" -ne 0 ]
}

@test "worker (#377): the row-3 list paragraph puts rewritten not-applicable rows in the rewritten-rows table without restating its columns" {
  para="$(grep -F '**G から一覧を求められた指摘' "$W_IMPL")"
  grep -qF '`### 書き換えた該当しない行`' <<<"$para"
  grep -qF '主表の本文は修正前のまま' <<<"$para"
  grep -qF '修正後の本文' <<<"$para"
  run sh -c "cat \"$WORKER\" \"$W_COMMON\" \"$W_SPEC\" \"$W_IMPL\" \"$W_FINISH\" \"$PRE\" | grep -F '| 修正後の本文 |'"
  [ "$status" -ne 0 ]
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

# ===== 段ごとに新しい G を起こす（#554） =====

# SKILL.md の (4)（「(4) G を」で始まる行から、そのコードブロックの閉じ ``` の行まで）
step4_554() { awk '/^\(4\) G を/{f=1} f{print} f && /^```$/{exit}' "${PLUGIN_DIR}/skills/develop/SKILL.md"; }

@test "gate-runner (#554): SKILL.md (4) and gate-runner.md spawn a fresh G per stage with a 段: line" {
  s="$(step4_554)"
  [ -n "$s" ] || { echo "no step (4) block"; return 1; }
  grep -qF '段ごとに新しい G を起こす' <<<"$s"
  grep -qF '`段: <段の名前>`' <<<"$s"
  grep -qF '段ごとに新しい G を起こす' "$GATE"
  grep -qF '`段: <段の名前>`' "$GATE"
  for st in '前提確認と重さ判定' '照合と振り分け' '合格処理' '保留の解除'; do
    section "$GATE" '段ごとの起動と入力' | grep -qF "$st" || { echo "missing stage: $st"; return 1; }
  done
}

@test "gate-runner (#554): neither SKILL.md (4) nor gate-runner.md resumes G via SendMessage" {
  s="$(step4_554)"
  [ -n "$s" ] || { echo "no step (4) block"; return 1; }
  for w in 'SendMessage' 'G を再開'; do
    if grep -qF "$w" <<<"$s"; then echo "(4) has: $w"; return 1; fi
    if grep -qF "$w" "$GATE"; then echo "gate-runner.md has: $w"; return 1; fi
  done
}

@test "gate-runner (#554): Gate Result carries the stage and next-stage lines and the Status next-stage" {  # Gate Result に `段:`・`次の段:`・Status `次の段へ`
  common="$(awk '/^## Gate Result/{f=1} f&&/^```$/{exit} f' "$GATE")"
  echo "$common" | grep -E '^- Status: ' | grep -qF '次の段へ'
  echo "$common" | grep -E '^- 段: ' | grep -qF '一括（従来経路）'
  for st in '前提確認と重さ判定' '照合と振り分け' '合格処理' '保留の解除'; do
    echo "$common" | grep -E '^- 段: ' | grep -qF "$st" || { echo "段: lacks $st"; return 1; }
  done
  echo "$common" | grep -E '^- 次の段: ' | grep -qF 'なし'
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

@test "gate-runner (#554): G name and description name the stage and keep the G: prefix" {
  s="$(step4_554)"
  for f in "$GATE"; do
    grep -qF 'G-<PR>-<prepare|triage|pass|hold>-<n>' "$f"
    grep -qF 'G: <段> for PR #N (#issue)' "$f"
  done
  grep -qF 'G-<PR>-<prepare|triage|pass|hold>-<n>' <<<"$s"
  grep -qF 'G: <段> for PR #N (#issue)' <<<"$s"
}

@test "gate-runner (#554): neither gate-runner.md nor SKILL.md (4) measures G with subagent-context.sh" {
  ! grep -qF 'subagent-context.sh' "$GATE" || return 1
  ! step4_554 | grep -qF 'subagent-context.sh' || return 1
}

@test "gate-runner (#554): the handoff between stages goes through PR comments" {
  s="$(section "$GATE" '段ごとの起動と入力')"
  grep -qF '固定 HEAD: <SHA>' <<<"$s"
  grep -qF 'レビュー三表:' <<<"$s"
  grep -qF '補足済み回数:' <<<"$s"
  grep -qF 'PR コメントを正とする' <<<"$s"
  grep -qF '`## Gate Result` ブロックを要約し直さずそのまま' <<<"$s"
  grep -qF '`固定 HEAD: <SHA>`' "$PREPARE"
  grep -qF '`レビュー三表:`' "$TRIAGE"
  # 固定した HEAD の行は auto-merge が照合する `対象 HEAD:` と別の文字列にする
  ! grep -F '固定 HEAD: <SHA>' "$PREPARE" | grep -qF '対象 HEAD: <SHA>' || return 1
}

@test "gate-runner (#554): the reviewer-line paragraph lives only in stages/triage.md" {
  grep -qF 'レビュー実行者: Task サブエージェント（light 判定のため）' "$TRIAGE"
  ! grep -qF 'レビュー実行者:' "$PREPARE" || return 1
}

@test "gate-runner (#554): no adapter-route sticky rule remains in gate-runner.md, SKILL.md or codex-develop.md" {
  cd_md="${PLUGIN_DIR}/references/develop-providers/claude.md"
  sk="${PLUGIN_DIR}/skills/develop/SKILL.md"
  for f in "$GATE" "$sk" "$cd_md"; do
    if grep -qF 'adapter 経路を保持する' "$f"; then echo "sticky rule in $f"; return 1; fi
    if grep -qF '起動済みの同一 G' "$f"; then echo "same-G rule in $f"; return 1; fi
  done
  # 常に `レビュー経路: adapter` を書く規則は残す
  grep -qF '常に `レビュー経路: adapter`' "$sk"
  # codex-develop.md には義務の本文を書き戻さず、正本への参照だけを残す（#1307）
  ! grep -qF '常に `レビュー経路: adapter`' "$cd_md" || return 1
  grep -qF 'SKILL.md` の「Role profile の選択」節が' "$cd_md"
  grep -qF 'gate-runner.md`「レビュー経路の判別」が正本' "$cd_md"
}

@test "gate-runner (#554): the legacy route runs steps 1-5 in one G and says so in the stage lines" {  # 従来経路は `段: 一括（従来経路）` と `次の段: なし`
  grep -qF '`段: 一括（従来経路）`' "$GATE"
  grep -qF '`次の段: なし`' "$GATE"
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
  sp="${PLUGIN_DIR}/../../openspec/specs/dev-workflow-develop/spec.md"
  req="$(grep -F '保留の解除のあとで起こされた合格処理の G' "$sp")"
  grep -qF '`## リスク宣言`' <<<"$req"
  grep -qF '手順 3' <<<"$req"
}

@test "gate-runner (#583): after a row-3-only fix, the triage G fixes the new HEAD via prepare.md step 1 and posts it" {
  grep -E '^\| 照合と振り分け' "$GATE" | grep -qF '`stages/prepare.md` の手順 1'
  rr="$(grep -F '**W の修正後の再レビュー**' "$TRIAGE")"
  grep -qF '`stages/prepare.md` の手順 1' <<<"$rr"
  grep -qF '`固定 HEAD: <新しい HEAD>`' <<<"$rr"
  sp="${PLUGIN_DIR}/../../openspec/specs/dev-workflow-develop/spec.md"
  grep -F '固定 HEAD: <新しい HEAD>' "$sp" | grep -qF 'stages/prepare.md'
}

@test "gate-runner (#584): the review-tables comment posted before the supplemental needs-reviewer records the count as 1" {
  s="$(section "$GATE" '一周目の三表を機械照合する')"
  echo "$s" | grep -F 'レビュー三表:' | grep -qF '`補足済み回数: 1`'
  line="$(grep -F '**レビュアーの要約受領**' "$TRIAGE")"
  grep -qF '`補足済み回数: 1`' <<<"$line"
  if grep -qF '`補足済み回数: 0` の行を持つ' <<<"$line"; then echo "posts 0"; return 1; fi
  if grep -qF '記録も同じ形で投稿する' <<<"$line"; then echo "second post remains"; return 1; fi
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

@test "codex-develop: Claude W and G agent types follow the actual phases" {
  codex="${PLUGIN_DIR}/references/develop-providers/claude.md"
  grep -qF 'phase `spec`／`implement`／`finish` は `dev-workflow:worker`' "$codex"
  grep -qF 'phase `gate` は `dev-workflow:gate-runner`' "$codex"
}

@test "codex-develop: explore and summarize keep the general-purpose agent type" {
  codex="${PLUGIN_DIR}/references/develop-providers/claude.md"
  grep -qF '`explore`・`summarize` role は `general-purpose`' "$codex"
}

@test "reviewer spawn: every reviewer spawn instruction names dev-workflow:reviewer, not general-purpose (#650)" {
  review_run="${PLUGIN_DIR}/skills/pr-review-gate/stages/review-run.md"
  skill="${PLUGIN_DIR}/skills/develop/SKILL.md"
  codex="${PLUGIN_DIR}/references/develop-providers/claude.md"
  # prepare.md: needs-reviewer の段落と推奨モデルの行
  para="$(grep -F '本体はこれを読んでレビュアー' "$PREPARE")"
  [ -n "$para" ]
  grep -qF '担当種別 `dev-workflow:reviewer`' <<<"$para"
  if grep -qF 'subagent_type: general-purpose' <<<"$para"; then return 1; fi
  grep -qF '`general-purpose` に `model: fable` は付けない' <<<"$para"
  rec="$(grep -E '^- 推奨モデル:' "$PREPARE")"
  grep -qF 'dev-workflow:reviewer' <<<"$rec"
  grep -qF 'dev-workflow:decider' <<<"$rec"
  # review-run.md 2-1 のフォールバック行
  fb="$(grep -E '^\| フォールバック \|' "$review_run")"
  [ -n "$fb" ]
  grep -qF 'dev-workflow:reviewer' <<<"$fb"
  if grep -qF 'Agent ツール（`general-purpose`）' <<<"$fb"; then return 1; fi
  if grep -qF 'Agent ツール（`general-purpose`）' "$review_run"; then return 1; fi
  # develop SKILL.md: Agent ツールの行・(4) の ③・モデル表のレビュアー行
  codex_procedures | grep -qF 'dev-workflow:reviewer'
  codex_procedures | grep -qF 'レビュアーは `dev-workflow:reviewer`'
  row="$(grep -E '^\| G が要求するレビュアー' "$skill")"
  grep -qF 'dev-workflow:reviewer' <<<"$row"
  if grep -qF 'subagent_type: general-purpose' <<<"$row"; then return 1; fi
  # codex-develop.md: レビュアーと R1 を分ける
  grep -qF 'レビュアーは `dev-workflow:reviewer`' "$codex"
  grep -qF 'R1 は `general-purpose`' "$codex"
  if grep -qF 'R1 とレビュアーは `general-purpose`' "$codex"; then return 1; fi
  grep -qF 'dev-workflow:reviewer' "${PLUGIN_DIR}/README.md"
}

@test "spec-reviewer: change creation describes the openspec CLI and existing changes" {
  grep -qF 'W が記録先に投稿した最新の `仕様シナリオ` のコメント' "$REVIEWER"
  if grep -qF 'openspec new change' "$REVIEWER"; then echo "spec-reviewer.md still names openspec new change"; return 1; fi
}

# ===== 直し方の判定（issue #722）=====

@test "gate-runner (#722): needs-fix-check routes to triage and the triage row of the stage table takes the fix-check" {
  grep -E '^\| needs-reviewer / needs-decider / needs-fix-check \|' "$GATE" | grep -qF '`照合と振り分け`'
  row="$(grep -E '^\| 照合と振り分け \|' "$GATE")"
  [ -n "$row" ] || { echo "no triage row in the stage table"; return 1; }
  grep -qF '直し方の判定を受け取ったとき' <<<"$row"
  grep -qF '直し方の判定と判定の記録の URL' <<<"$row"
  grep -qF '`needs-fix-check`' <<<"$row"
  grep -F 'Status ごとの欄の書式は' "$GATE" | grep -qF '`needs-fix-check`'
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

@test "gate-runner (#1238): the pass row of the stage table takes the carryover judgment" {
  row="$(grep -E '^\| 合格処理 \|' "$GATE")"
  [ -n "$row" ] || { echo "no pass row in the stage table"; return 1; }
  grep -qF '引き継ぎの判定を受け取ったとき' <<<"$row"
  grep -qF '引き継ぎの判定と判定の記録の URL' <<<"$row"
  grep -qF '`needs-carryover-judge`' <<<"$row"
  # 時点ごとに読むファイルの合格処理の行
  rf="$(grep -E '^\| 合格処理（手順 3' "$GATE")"
  [ -n "$rf" ] || { echo "no pass row in the read-files table"; return 1; }
  grep -qF '`needs-carryover-judge` を返すとき' <<<"$rf"
  grep -qF '`stages/hold.md`' <<<"$rf"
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

# TTY の無い Bash ツールでは `openspec archive <change>` が確認プロンプトで exit 1 になる（#596）。
# develop 配下で change 名を伴う archive の実行指示は、すべて --yes を付ける。
@test "develop: every openspec archive <change> instruction carries --yes (#596)" {
  # 出現単位で見る（同じ行に付き・無しが並んでもすり抜けない）
  # archive しない流れになったので、openspec archive の実行指示が 1 件も無い
  hits="$(grep -rhoE 'openspec archive <[^>]+>( --yes)?' "${PLUGIN_DIR}/skills/develop" || true)"
  [ -z "$hits" ] || { echo "openspec archive の実行指示が残っている: $hits" >&2; return 1; }
}

# --yes は未完了タスクの確認も飛ばす（openspec 1.2.0 実測）。finish.md の手順で補う。
@test "worker/finish.md guards archive: no archive with open tasks, verify the move (#596)" {
  F="${ROLES}/worker/finish.md"
  grep -qF 'archive はしない（変更フォルダを作らず移さない）' "$F" || return 1
  if grep -qE 'openspec/changes|tasks\.md|--yes' "$F"; then echo "finish.md still guards an archive" >&2; return 1; fi
}

# W の指示書に旧規則の「2 周キャップ」を残さない。周回は develop の references/fix-check.md の節が正本（#752。#1222 で SKILL.md から移した）。
@test "worker/spec.md points to the fix-check round rule, not a 2-round cap (#752, #1222)" {
  if grep -qF '2 周キャップ' "$W_SPEC"; then return 1; fi
  grep -F 'レビューの周を主に聞かずに続ける（直し方の判定）' "$W_SPEC" | grep -qF 'references/fix-check.md' || return 1
  grep -qxF '## レビューの周を主に聞かずに続ける（直し方の判定）' "${PLUGIN_DIR}/skills/develop/references/fix-check.md"
}

# 順 3 と順 2・4 が混ざった failed のあと、要約受領の分岐で順 3 の一覧表を三表より先に照合する（#586）。
@test "gate-runner summary-receipt branch checks the order-3 list table before the three tables (#586)" {
  L=$(grep -F -- '- **レビュアーの要約受領**: `stages/triage.md`' "${PLUGIN_DIR}/skills/pr-review-gate/stages/gate-triage.md")
  [ -n "$L" ] || return 1
  grep -qF '三表の照合より先に、その一覧表のコメント（`## 一覧（順 3）`）を `stages/triage-row3.md` の順 3 の 2 段で照合する' <<<"$L" || return 1
}

# 文言の検査を「develop 配下の手順書のどこかにあること」で確かめる共通の関数（#1683）
@test "develop_docs: finds a sentence in the develop docs and not a sentence that does not exist (#1683)" {
  develop_docs | grep -qF '**事前判定は仮決めにすぎない**' || return 1
  if develop_docs | grep -qF 'この文は develop 配下のどの手順書にも無い（#1683 の検査用）'; then return 1; fi
}

# W と G が return に書く宣言は return-declaration.md に置き、閾値の環境変数名と移す前のファイルの中を指す句を持たない（#1683）
@test "return-declaration.md carries the declaration without env names or in-file references to decision-criteria (#1683)" {
  RD="${PLUGIN_DIR}/skills/develop/references/return-declaration.md"
  [ -f "$RD" ] || return 1
  grep -qF '  - `工程完了: <工程名>`（例: `工程完了: 仕様化まで`、`工程完了: 実装＋verify`）' "$RD" || return 1
  grep -qF '  - `工程中断: <理由>`（例: `工程中断: テスト完了待ち`）' "$RD" || return 1
  grep -qF '成果一覧を書いていても、そのバックグラウンドコマンドが完了していなければ `工程完了:` を宣言してはならない' "$RD" || return 1
  grep -qF '**強制停止で止まった場合は、成果を書いていても必ず `工程中断:`**' "$RD" || return 1
  if grep -qF 'DEV_WORKFLOW_' "$RD"; then echo "環境変数名がある" >&2; return 1; fi
  if grep -qF '上の表' "$RD"; then echo "「上の表」がある" >&2; return 1; fi
  if grep -qF '上の「手渡しの許可」' "$RD"; then echo "「上の「手渡しの許可」」がある" >&2; return 1; fi
  # 本体向けの節は decision-criteria.md に残り、冒頭で return-declaration.md を指す
  DC="${PLUGIN_DIR}/skills/develop/references/decision-criteria.md"
  section "$DC" 'コンテキスト上限（サブエージェントの手渡し）' | grep -qF 'references/return-declaration.md' || return 1
  if grep -qF '**W / G 側の宣言義務**' "$DC"; then echo "宣言義務が decision-criteria.md に残っている" >&2; return 1; fi
}

# W と G は decision-criteria.md を読まない。return を書く前に読むのは return-declaration.md（#1683）
@test "W and G instructions do not tell to read decision-criteria.md and point to return-declaration.md (#1683)" {
  for f in "$WORKER" "$W_COMMON" "$W_SPEC" "$W_IMPL" "$W_FINISH" "${PLUGIN_DIR}/agents/worker.md" "$GATE" "${PLUGIN_DIR}/agents/gate-runner.md"; do
    if grep -F 'decision-criteria.md' "$f" | grep -qF '読'; then
      echo "decision-criteria.md を読ませる文がある: $f" >&2; return 1
    fi
  done
  grep -F 'return-declaration.md' "$W_COMMON" | grep -qF '読' || return 1
  grep -F 'return-declaration.md' "$GATE" | grep -qF '読' || return 1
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

# spec: dev-workflow-pr-split「作業役は段の切れ目の印のある項目を終えたら返す」Scenario「段の切れ目の印のある節を終えたら返す」（#1958）
@test "pr split (#1958): an item marked as a stage break ends (3a) regardless of pr-split-check" {
  grep -qF '見出しの末尾が `（段の切れ目）`' "$W_IMPL"
  grep -qF '`pr-split-check.sh` の結果によらず' "$W_IMPL"
  grep -qF '`区切りのきっかけ: 段の切れ目`' "$W_IMPL"
  grep -qF '残りの項目が無ければ、印があっても今までどおり (3a) を終える' "$W_IMPL"
}

# spec: dev-workflow-pr-split「段の切れ目は作業役が項目に印を付けて見分ける」（#1958）
@test "pr split (#1958): spec.md marks stage breaks from the record target and nothing otherwise" {
  grep -qF '見出しの末尾に `（段の切れ目）`' "$W_SPEC"
  grep -qF '切れ目で終わる項目の末尾に同じ印' "$W_SPEC"
  grep -qF '記録先に段の切れ目が無ければ印を付けない' "$W_SPEC"
}

# spec: dev-workflow-escalation-tripwires「昇格トリップワイヤー3本の定義」の規模超過（#1958）
@test "pr split (#1958): size tripwire continues in the same issue and leaves PR splits to the main agent" {
  for f in "$W_COMMON" "${PLUGIN_DIR}/templates/escalation-tripwires.md"; do
    grep -qF '同じ issue で続け、PR の区切りは本体が決める' "$f" || { echo "missing in $f"; return 1; }
    if grep -qF '同じ PR で続け' "$f"; then echo "old wording in $f"; return 1; fi
  done
}
