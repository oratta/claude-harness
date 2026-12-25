#!/usr/bin/env bats
#
# adapter 経路の PR レビュー投げ先を本体が選び直す（issue #385）
#
#   gate-runner.md          G: `レビュー経路:` の 1 行で経路を判別し、adapter 経路では needs-reviewer を返す
#   develop SKILL.md        本体: G の起動指示に常に `レビュー経路: adapter` を書き、phase review を選び直して記録する
#   codex-develop.md        G の規則が `レビュー経路: adapter` の明示に触れる
#   pr-review-gate stages/triage.md・stages/review-run.md 「レビュー実行者:」の adapter 経路の形
#
# spec: dev-workflow-develop

load lib/develop-docs
load lib/gate-docs

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  DECLARATIONS="${PLUGIN_DIR}/skills/pr-review-gate/declarations.md"
  PREPARE="${PLUGIN_DIR}/skills/pr-review-gate/stages/prepare.md"
  REVIEW_RUN="${PLUGIN_DIR}/skills/pr-review-gate/stages/review-run.md"
  REVIEWER_BRIEF="${PLUGIN_DIR}/skills/pr-review-gate/stages/reviewer-brief.md"
  TRIAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/triage.md"
  PASS_STAGE="${PLUGIN_DIR}/skills/pr-review-gate/stages/pass.md"
  HOLD="${PLUGIN_DIR}/skills/pr-review-gate/stages/hold.md"
  GATE="${PLUGIN_DIR}/skills/develop/references/roles/gate-runner.md"
  DEVELOP="${PLUGIN_DIR}/skills/develop/SKILL.md"
  CODEX_DEVELOP="${PLUGIN_DIR}/references/develop-providers/claude.md"
  PRGATE="${PLUGIN_DIR}/skills/pr-review-gate/SKILL.md"
  USER_DOC="${PLUGIN_DIR}/docs/codex-develop.md"
  ARCHIVE_TASKS="${PLUGIN_DIR}/../../openspec/changes/archive/2026-09-23-codex-model-family-resolution/tasks.md"
  gate_test_docs
}

section() { awk -v h="## $2" 'index($0, h)==1 && $0 !~ /^### /{f=1; print; next} /^## /{f=0} f' "$1"; }

# develop SKILL.md の (4) ブロック（「(4) G を」からコードブロックの終わりまで）
step4() { develop_procedures; }
startup_step4() { awk '/^\(4\) G を/{f=1} f && /^```/{exit} f' "$DEVELOP"; }

@test "review (#1895): temp-writing tests use normal review and validate integrity" {
  contract="$PLUGIN_DIR/references/codex-develop-exceptions.md"
  for token in '通常レビューへの復帰' '同じ固定 HEAD' '主の再実行は求めない' 'review_integrity.valid=true' 'exit 0' 'completed' 'error_kind=null' '自己再実行' 'fresh G'; do
    grep -qF "$token" "$contract"
  done
  grep -qF '親の一時領域' "$REVIEWER_BRIEF"
}

# #1891: 例外契約の検査は、対応する文・段落・節だけを取り出して読む。別の文に同じ語があっても通さない
exceptions_line() { grep -F -- "$1" "$PLUGIN_DIR/references/codex-develop-exceptions.md"; }

# 文は「。」区切りの何番目かで取り出して全文を比べる（語の有無だけでは否定・条件の反転が通る）
nth_sentence() { awk -F'。' -v n="$1" '{print $n}' <<<"$2"; }
same_sentence() {
  [ "$(nth_sentence "$1" "$2")" = "$3" ] || { echo "sentence $1 differs: $(nth_sentence "$1" "$2")"; return 1; }
}

@test "review (#1891): the launch-allowed and launch-refused rules are checked on their own sentence" {
  line="$(exceptions_line '残る 3 例外は V の')"
  [ "$(wc -l <<<"$line")" -eq 1 ] && [ -n "$line" ] || { echo "three-exception sentence missing or duplicated"; return 1; }
  # 起動不可の文
  same_sentence 2 "$line" '開始時の指定を保持して request を通し、`status: blocked` / `launchable: false`（exit 2）なら起こさず、dispatch に phase・request_kind・role・理由（error）・selection と構成/hash を記録する'
  # 起動許可の文
  same_sentence 3 "$line" 'Claude 不使用の構成では、V はその構成の implement の entry の Codex で、判定役の 2 つは decider の entry の Codex（読み取り専用の判定役）で起こす（Claude を使う構成では Claude で起こす）'
  same_sentence 4 "$line" '未実行を合格にしない'
}

@test "review (#1891): V's non-launch contract is checked in the V paragraph" {
  para="$(exceptions_line 'V が起動不可（')"
  [ "$(wc -l <<<"$para")" -eq 1 ] && [ -n "$para" ] || { echo "V non-launch paragraph missing or duplicated"; return 1; }
  same_sentence 1 "$para" 'V が起動不可（claude が使えない Claude の構成、上限で止まった V の回し直し先が無いとき）なら本体は「実行不能」と request の error を (3b) の W に渡す'
  same_sentence 2 "$para" '画面証拠を作らず既存の動作確認の保留へ進む'
}

@test "review (#1891): the judge non-launch section keeps both verdict forms and the depleted separation" {
  s="$(section "$PLUGIN_DIR/references/codex-develop-exceptions.md" '判定役の非起動')"
  [ -n "$s" ] || { echo "no 判定役の非起動 section"; return 1; }
  grep -qF '`引き継ぎ判定: 判断できない` と `理由:` に error を' <<<"$s"
  grep -qF '`論点なしの確認: 判断できない` と `根拠:` に error を' <<<"$s"
  grep -qF 'fresh G（合格処理）に渡す' <<<"$s"
  grep -qF 'request の拒否を共有枠 depleted の理由に置き換えない' <<<"$s"
}

@test "Codex child owns the whole supplemental reviewer handoff within its turn" {
  local contract="$PLUGIN_DIR/skills/develop/references/gate-result.md" supplement wait
  supplement="$(section "$contract" needs-reviewer)"
  wait="$(section "$PLUGIN_DIR/references/develop-providers/codex.md" op:role-wait)"
  for required in 'phase `review`' 'dispatch 記録' '固定 HEAD' '元の三表' '残差' '補足済み回数' 'op:role-wait'; do
    grep -qF "$required" <<<"$supplement"
  done
  for required in '子の Codex 本体' '新しい独立レビュアー' '同じターン' 'gate-result.md' \
    '前の Gate Result と補足結果・実行証拠' 'fresh G' '親エピックの返事を要求しない'; do
    grep -qF "$required" <<<"$wait"
  done
  grep -qF '未回収のまま fresh G を起こさない' <<<"$wait"
  grep -qF 'reviewer を再起動しない' <<<"$(section "$contract" review-incomplete)"
  grep -qF '残差を報告して工程を止め' <<<"$(section "$contract" review-incomplete)"
}
