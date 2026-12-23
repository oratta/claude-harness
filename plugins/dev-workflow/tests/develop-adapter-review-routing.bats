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

@test "review (#1649): temp-writing tests use the shared exception contract" {
  for file in "$CODEX_DEVELOP" "$REVIEWER_BRIEF"; do
    grep -qF 'references/codex-develop-exceptions.md' "$file"
    grep -qF '必ず' "$file"
  done
  contract="$PLUGIN_DIR/references/codex-develop-exceptions.md"
  for token in 'bats' '`mktemp`' 'bash' 'TMPDIR' 'BATS_TMPDIR' 'pytest' '--request-kind temp-write-review'; do
    grep -qF -- "$token" "$contract"
  done
}

@test "review (#1895): temp-writing tests use normal review and validate integrity" {
  contract="$PLUGIN_DIR/references/codex-develop-exceptions.md"
  for token in '通常レビューへの復帰' '同じ固定 HEAD' '主の再実行は求めない' 'review_integrity.valid=true' 'exit 0' 'completed' 'error_kind=null' '自己再実行' 'fresh G'; do
    grep -qF "$token" "$contract"
  done
  grep -qF '親の一時領域' "$REVIEWER_BRIEF"
}

# #1891: 例外契約の検査は、対応する文・段落・節だけを取り出して読む。別の文に同じ語があっても通さない
exceptions_line() { grep -F -- "$1" "$PLUGIN_DIR/references/codex-develop-exceptions.md"; }

@test "review (#1891): the launch-allowed and launch-refused rules are checked on their own sentence" {
  line="$(exceptions_line '残る 3 例外は V の')"
  [ "$(wc -l <<<"$line")" -eq 1 ] && [ -n "$line" ] || { echo "three-exception sentence missing or duplicated"; return 1; }
  # 起動不可: request が blocked / launchable: false（exit 2）なら起こさず、dispatch に記録する
  refuse="${line#*開始時の指定を保持して request を通し、}"
  refuse="${refuse%%。*}"
  for token in '`status: blocked`' '`launchable: false`' 'exit 2' '起こさず' 'dispatch に phase・request_kind・role・理由（error）・selection と構成/hash を記録する'; do
    grep -qF -- "$token" <<<"$refuse" || { echo "refuse sentence lacks: $token"; return 1; }
  done
  # 起動許可: Claude 不使用の構成は Codex、Claude を使う構成は Claude。起動不可の文には入れない
  allow="${line#*記録する。}"
  allow="${allow%%。*}"
  grep -qF 'Claude 不使用の構成では、V はその構成の implement の entry の Codex' <<<"$allow"
  grep -qF '判定役の 2 つは decider の entry の Codex' <<<"$allow"
  grep -qF 'Claude を使う構成では Claude で起こす' <<<"$allow"
  ! grep -qF '起こさず' <<<"$allow" || return 1
  ! grep -qF 'Claude を使う構成では Claude で起こす' <<<"$refuse" || return 1
  grep -qF '未実行を合格にしない' <<<"$line"
}

@test "review (#1891): V's non-launch contract is checked in the V paragraph" {
  para="$(exceptions_line 'V が起動不可（')"
  [ "$(wc -l <<<"$para")" -eq 1 ] && [ -n "$para" ] || { echo "V non-launch paragraph missing or duplicated"; return 1; }
  for token in 'claude が使えない Claude の構成' '上限で止まった V の回し直し先が無いとき' '「実行不能」と request の error を (3b) の W に渡す' '画面証拠を作らず既存の動作確認の保留へ進む'; do
    grep -qF -- "$token" <<<"$para" || { echo "V paragraph lacks: $token"; return 1; }
  done
}

@test "review (#1891): the judge non-launch section keeps both verdict forms and the depleted separation" {
  s="$(section "$PLUGIN_DIR/references/codex-develop-exceptions.md" '判定役の非起動')"
  [ -n "$s" ] || { echo "no 判定役の非起動 section"; return 1; }
  grep -qF '`引き継ぎ判定: 判断できない` と `理由:` に error を' <<<"$s"
  grep -qF '`論点なしの確認: 判断できない` と `根拠:` に error を' <<<"$s"
  grep -qF 'fresh G（合格処理）に渡す' <<<"$s"
  grep -qF 'request の拒否を共有枠 depleted の理由に置き換えない' <<<"$s"
}

@test "docs (#405): model example and explanation accept families and exact IDs" {
  grep -qF '<sol|luna|astra などの系統名、または完全なCodexモデルID>' "$USER_DOC"
  grep -qF '系統名（worker が呼ぶ直前に model/list の最新版へ解決する）か完全なモデル ID' "$USER_DOC"
}

@test "archive (#405): completed tasks reflect both docs and the intentional exact-ID example" {
  grep -qF 'docs は `plugins/dev-workflow/references/codex-develop.md` と `plugins/dev-workflow/docs/codex-develop.md` の旧形式の説明を直す' "$ARCHIVE_TASKS"
  grep -qF '`openspec/specs/codex-role-profiles/spec.md` の `gpt-6-astra` は旧形式で完全 ID を書く例としてだけ残る' "$ARCHIVE_TASKS"
}

@test "review (#405): Codex result model resolution is passed to G without inferring missing resolved values" {
  s="$(step4)"
  grep -qF 'execution.model_resolution.requested' <<<"$s"
  grep -qF 'execution.model_resolution.resolved' <<<"$s"
  grep -qF 'G に渡す' <<<"$s"
  grep -qF '補完しない' <<<"$s"
}

@test "review (#405): both G instructions record requested to resolved in the existing reviewer line" {
  for file in "$TRIAGE" "$REVIEW_RUN"; do
    grep -qF 'レビュー実行者: <executor>/<model>（adapter 経路・<light|full>・dispatch 記録: <URL>）' "$file"
    grep -qF 'execution.model_resolution.requested' "$file"
    grep -qF 'execution.model_resolution.resolved' "$file"
    grep -qF '<requested>→<resolved>' "$file"
    grep -qF '補完しない' "$file"
  done
}

# ===== gate-runner.md: 経路の判別（1.1） =====

@test "gate-runner (#390): input contract includes the route and adapter resume dispatch details" {
  intro="$(sed -n '1,3p' "$GATE")"
  grep -qF '`レビュー経路:` の 1 行' <<<"$intro"
  grep -qF '選ばれた executor / model' <<<"$intro"
  grep -qF 'dispatch 記録のコメント URL' <<<"$intro"
}

@test "gate-runner (#385): has a route-detection section that names both values and treats a missing line as the legacy route" {
  s="$(section "$GATE" 'レビュー経路の判別')"
  [ -n "$s" ] || { echo "no レビュー経路の判別 section"; return 1; }
  grep -qF '`レビュー経路: adapter`' <<<"$s"
  grep -qF '`レビュー経路: 従来`' <<<"$s"
  grep -qF 'この行だけで' <<<"$s"
  grep -qF '環境変数・記録先のコメント・自分の起動方法から推測しない' <<<"$s"
  grep -qE '行が無い.*従来経路' <<<"$s"
}

@test "gate-runner (#554): every stage G decides the route from its own launch line, with no same-G sticky rule" {
  s="$(section "$GATE" 'レビュー経路の判別')"
  grep -qF 'どの段の G も自分の起動指示の行だけで判別する' <<<"$s"
  ! grep -qF '起動済みの同一 G' <<<"$s" || return 1
}

@test "gate-runner (#391): a missing route selects legacy only when starting a new G, including a handoff successor" {
  s="$(section "$GATE" 'レビュー経路の判別')"
  grep -qF '新しい G の起動指示（手渡しで起こされた後任 G を含む）' <<<"$s"
  grep -qF '行が無い場合だけ従来経路' <<<"$s"
}

@test "gate-runner (#385): route-detection section comes before the reviewer table" {
  # 表は段のファイルへ移ったので、経路の判別の節が表の置き場（review-run.md）を指すことで順序を見る
  grep -q '^## レビュー経路の判別' "$GATE"
  grep -q '^### レビューの実行者' "$REVIEW_RUN"
  generated="$(section "$GATE" 'レビュー経路の判別')"
  grep -qF 'stages/review-run.md' <<<"$generated"
}

@test "gate-runner (#385): adapter route covers every adapter configuration and the legacy table applies only to the legacy value or no line" {
  s="$(section "$GATE" 'レビュー経路の判別')"
  grep -qF '新 Codex モードを含む adapter 解決の全構成' <<<"$s"
  grep -qF '`claude-default`' <<<"$s"
  grep -qE '従来モードのレビュー実行者の表.*は.*`レビュー経路: 従来`.*行が無い.*ときだけ' <<<"$s"
}

@test "gate-runner (#385): adapter route never calls Codex/companion/reviewer itself, even for full, and returns needs-reviewer" {
  s="$(section "$GATE" 'レビュー経路の判別')"
  grep -qF 'full でも' <<<"$s"
  grep -qF '`codex exec`' <<<"$s"
  grep -qF '`codex-companion.mjs`' <<<"$s"
  grep -qF 'レビュアーを自分で呼ばず' <<<"$s"
  grep -qF '`needs-reviewer`' <<<"$s"
  grep -qF 'Codex 不可の実測' <<<"$s"
}

@test "gate-runner (#396): adapter route checks for another G on the same PR and HEAD before needs-reviewer" {
  s="$(section "$GATE" 'レビュー経路の判別')"
  line="$(echo "$s" | grep -F '| `レビュー経路: adapter` |')"
  grep -qF '手順 1 と手順 2-0 まで済ませ' <<<"$line"
  grep -qF '同一 PR/HEAD で他の G が着手済みでないことを確認してから' <<<"$line"
  grep -qF '`needs-reviewer`' <<<"$line"
}

@test "gate-runner (#385): the adapter rule is limited to G and excluded for the phase review reviewer" {
  s="$(section "$GATE" 'レビュー経路の判別')"
  grep -qF 'phase `gate`' <<<"$s"
  grep -qE 'phase `review` のレビュアー.*適用しない' <<<"$s"
}

@test "gate-runner (#385): needs-reviewer payload has the adapter full verdict and the adapter not-run value for every evidence field" {
  n="$(section "${PREPARE}" 'needs-reviewer')"
  grep -qF -- '- 判定: light | full（Codex 不可） | full（Codex オフ） | full（adapter 経路）' <<<"$n"
  for field in '選んだ経路:' '実行コマンド:' '終了コード:' '出力の要点:' '実待ち時間:'; do
    echo "$n" | grep -F -- "- ${field}" | grep -qF '未実行（adapter 経路）' || { echo "missing adapter value in ${field}"; return 1; }
  done
}

@test "gate-runner (#1019): needs-reviewer payload has the Codex off reason and evidence values" {
  n="$(section "${PREPARE}" 'needs-reviewer')"
  echo "$n" | grep -F -- '- 根拠:' | grep -qF 'Codex オフ（設定）'
  for field in '選んだ経路:' '終了コード:' '実待ち時間:'; do
    echo "$n" | grep -F -- "- ${field}" | grep -qF '未実行（Codex オフ）' || { echo "missing off value in ${field}"; return 1; }
  done
  echo "$n" | grep -F -- '- 実行コマンド:' | grep -qF 'usage_view.py --codex-enabled → off'
  echo "$n" | grep -F -- '- 出力の要点:' | grep -qF 'Codex オフの設定により Codex を試していない'
  # 通常の初回レビュー依頼の対象にオフも入る
  grep -F '基本 payload を使う' "${PREPARE}" | grep -qF 'Codex オフ'
}

# ===== gate-runner.md: 従来経路の full を保つ（1.2） =====

@test "gate-runner (#385): legacy full row still calls Codex directly from G's Bash" {
  row="$(grep -F '| **full**（既定） | Codex CLI |' "${REVIEW_RUN}")"
  [ -n "$row" ] || { echo "legacy full row missing"; return 1; }
  grep -qF 'G の **Bash から直接**呼ぶ' <<<"$row"
}

# ===== develop SKILL.md（1.3） =====

@test "develop (#392): reviewer model source differs between legacy and adapter routes" {
  row="$(grep -F '| G が要求するレビュアー |' "$DEVELOP")"
  [ -n "$row" ] || { echo "reviewer model row missing"; return 1; }
  grep -qF '従来経路では G の `needs-reviewer` の推奨モデルに従い' <<<"$row"
  grep -qF 'adapter 経路では `request` が返した `model` を使う' <<<"$row"
  grep -qF '推奨モデルは参考値' <<<"$row"
}

@test "develop (#395): defect discovery names the adapter reviewer and legacy Codex" {
  # #2077: G の行の理由に縮めた。従来経路で G が Codex を呼ぶことは gate-runner.md の表が持つ
  grep -F '| G（`dev-workflow:gate-runner`） |' "$DEVELOP" | grep -qF '欠陥探索はレビュアーが担う'
  grep -F '| `レビュー経路: adapter` |' "${PLUGIN_DIR}/skills/develop/references/roles/gate-runner.md" | grep -qF '`codex exec`'
}

@test "develop (#385): Role profile section always writes the adapter route line and never writes the legacy value" {
  s="$(section "$DEVELOP" 'Role profile の選択')"
  grep -qF '起動形を問わず常に `レビュー経路: adapter`' <<<"$s"
  grep -qF 'request の instructions' <<<"$s"
  grep -qF '`レビュー経路: 従来` を書かない' <<<"$s"
}

@test "develop (#554): Role profile section writes the route line on every stage G and treats a missing line as legacy" {
  s="$(section "$DEVELOP" 'Role profile の選択')"
  grep -qF '段ごとに新しく起こす G と、手渡しで起こす後任 G のすべて' <<<"$s"
  # #2077: 「行が無い G は従来経路として動くので、どの段でも省略しない」の 1 文に言い換えた
  grep -qF '行が無い G は従来経路' <<<"$s"
  grep -qF 'どの段でも省略しない' <<<"$s"
  ! grep -qF '起動済みの同一 G' <<<"$s" || return 1
}

@test "develop (#385): step (4) always writes the adapter route line and never writes the legacy value" {
  s="$(startup_step4)"
  [ -n "$s" ] || { echo "no (4) block"; return 1; }
  grep -qF '常に `レビュー経路: adapter`' <<<"$s"
  # #2077: 従来の値を書かないことは「Role profile の選択」節の 1 か所にまとめた（上のテストが読む）
  ! grep -qF '`レビュー経路: 従来` を書く' <<<"$s" || return 1
}

@test "develop (#385): step (4) re-selects phase review, records dispatch before starting the reviewer, and hands results to G" {
  s="$(step4)"
  grep -qF 'phase `review` の投げ先を選び直す' <<<"$s"
  generated="$(codex_procedures)"
  grep -qF '両 margin / fetched_at' <<<"$generated"
  grep -qF 'dispatch 記録' <<<"$s"
  grep -qF '投稿に成功するまでレビュアーを起動しない' <<<"$s"
  grep -qF 'executor / model・dispatch 記録のコメント URL を G に渡す' <<<"$s"
  grep -qF 'Claude の G は照合と振り分けの G を新しく起こし' <<<"$s"
  grep -qF 'Codex の G は新しい phase gate' <<<"$s"
  # 順序だけは該当 Status の手順内で検査する。
  ordered="$(develop_status needs-reviewer)"
  [ -n "$ordered" ]
  a="$(awk 'index($0, "①") && index($0, "phase `review` の投げ先を選び直す") && !n {n=NR} END {if(n) print n}' <<<"$ordered")"
  b="$(awk 'index($0, "②") && index($0, "投稿に成功するまでレビュアーを起動しない") && !n {n=NR} END {if(n) print n}' <<<"$ordered")"
  c="$(awk 'index($0, "③") && index($0, "同正本の provider 操作でレビュアーを起動する") && !n {n=NR} END {if(n) print n}' <<<"$ordered")"
  d="$(awk 'index($0, "④") && index($0, "dispatch 記録のコメント URL を G に渡す") && !n {n=NR} END {if(n) print n}' <<<"$ordered")"
  [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ -n "$d" ]
  [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ]
}

@test "develop (#514): review dispatch preserves first-pass partition layout for supplement" {
  s="$(step4)"
  for token in 'executor が claude' '区画ごとに' '並列' 'Reviewer: 区画 <k>/<n> for PR #<N> (#<issue>)' 'executor が codex' '差分全体' '全区画の要約' '各要約の先頭に `区画 <k>/<n>` の見出し' 'G を 1 体' '残差のある区画だけ' '一周目の区画:' '計算し直さず' 'Reviewer: 補足 区画 <k>/<n> for PR #<N> (#<issue>)' '1 つの request' '接頭辞の無い ID' '元の三表を置き換えず' '補足済み回数'; do
    grep -qF "$token" <<<"$s" || { echo "missing: $token"; return 1; }
  done
}

@test "reviewer-brief (#514): partitioned first pass hands all results to G under partition headings" {
  line="$(grep -F '全区画の結果を照合と振り分けの G' "$REVIEWER_BRIEF")"
  [ -n "$line" ] || { echo "hand-off sentence missing"; return 1; }
  grep -qF '各結果の先頭に `区画 <k>/<n>` の見出し' <<<"$line"
}

# ===== codex-develop.md（1.4） =====

@test "codex-develop (#385): the G rule mentions the explicit adapter route line" {
  s="$(section "$CODEX_DEVELOP" '品質と transport 差分')"
  line="$(echo "$s" | grep -F 'needs-reviewer')"
  grep -qF '`レビュー経路: adapter`' <<<"$line"
}

@test "codex-develop (#554): the G rule spawns every stage G fresh and defaults a G without a route line to legacy" {
  s="$(section "$CODEX_DEVELOP" '品質と transport 差分')"
  line="$(echo "$s" | grep -F 'needs-reviewer')"
  grep -qF 'G を段ごとに新しく起こし（Claude の G も再開しない）' <<<"$line"
  grep -qF '起動指示に行が無い G は従来経路' <<<"$line"
  ! grep -qF '起動済みの同一 G' <<<"$line" || return 1
}

@test "codex-develop (#394): missing-route legacy behavior distinguishes Claude G from Codex G" {
  s="$(section "$CODEX_DEVELOP" '品質と transport 差分')"
  line="$(echo "$s" | grep -F '起動指示に行が無い G は従来経路')"
  old='行が無ければ従来経路として Codex を直接''呼ぶ'
  grep -qF 'Claude の G は Codex を直接呼ぶ' <<<"$line"
  grep -qF 'Codex の G は prompt の禁止により呼ばない' <<<"$line"
  ! grep -qF "$old" <<<"$line" || return 1
}

# ===== レビュー実行者: の adapter 経路の形（1.5） =====

@test "triage and review-run (#385): both carry the adapter form of the reviewer line" {
  form='（adapter 経路・<light|full>・dispatch 記録:'
  grep -qF "$form" "${TRIAGE}"
  # review-run は書き分けの段落と PR コメント雛形の両方に持つ
  [ "$(grep -cF "$form" "${REVIEW_RUN}")" -ge 2 ]
}

@test "pr-review-gate (#393): all five evidence fields allow the adapter not-run value" {
  block="$(awk '/^対象 HEAD: <40 桁フル SHA>/{f=1} f{print} f && /^```$/{exit}' "${REVIEW_RUN}")"
  [ -n "$block" ] || { echo "review evidence template missing"; return 1; }
  for field in '選んだ経路:' '実行コマンド:' '終了コード:' '出力の要点:' '実待ち時間:'; do
    echo "$block" | grep -F -- "$field" | grep -qF '未実行（adapter 経路）' || { echo "missing adapter value in ${field}"; return 1; }
  done
  [ "$(echo "$block" | grep -cF '未実行（adapter 経路）')" -eq 5 ]
}

@test "develop (#385): prerequisites table Codex CLI row separates the adapter route from the legacy route" {
  # #2077: 前提の表を消した。adapter 経路は (4) の行、従来経路は gate-runner.md の表が持つ
  startup_step4 | grep -qE '`?needs-reviewer`? では本体が phase `review` で投げ先を選び直'
  grep -F '| `レビュー経路: 従来`' "${PLUGIN_DIR}/skills/develop/references/roles/gate-runner.md" | grep -qF 'G の Bash から Codex を直接呼ぶ'
}

@test "Codex reviewer observations travel independently to either fresh gate" {
  local handoff
  handoff="$(step4)"
  for field in execution.model_resolution.requested execution.model_resolution.resolved execution.effective.model execution.evidence.model; do
    grep -qF "$field" <<<"$handoff"
    grep -qF "$field" "$TRIAGE"
    grep -qF "$field" "$REVIEW_RUN"
  done
  grep -qF 'Claude の G は照合と振り分けの G を新しく起こし' <<<"$handoff"
  grep -qF 'Codex の G は新しい phase gate の入力に渡す' <<<"$handoff"
  grep -qF '通常の初回レビュー依頼も補足要求も同じ ①〜④' <<<"$handoff"
  for file in "$TRIAGE" "$REVIEW_RUN"; do
    grep -qF '実効モデル: <実効値>（観測元: <観測元>）' "$file"
    grep -qF '観測元の `unavailable`' "$file"
    grep -qF '各欄を独立に' "$file"
  done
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
