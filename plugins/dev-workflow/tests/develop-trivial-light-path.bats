#!/usr/bin/env bats
# #1584: 本体が通す軽い修正の契約と、文書中の照合コマンドの実測。
# #1683: 軽い通し方の正本は decision-criteria.md から light-path.md へ移った。
load lib/develop-docs
load lib/gate-docs

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  CRITERIA="$PLUGIN_DIR/skills/develop/references/light-path.md"
  HANDOVER="$PLUGIN_DIR/skills/develop/references/handover.md"
  REVIEWER="$PLUGIN_DIR/skills/develop/references/roles/spec-reviewer.md"
  SKILL="$PLUGIN_DIR/skills/develop/SKILL.md"
  GATE="$PLUGIN_DIR/skills/develop/references/roles/gate-runner.md"
  PREPARE="$PLUGIN_DIR/skills/pr-review-gate/stages/prepare.md"
  PASS="$PLUGIN_DIR/skills/pr-review-gate/stages/pass.md"
  gate_test_docs
}
light_section() {
  LC_ALL=C awk '/^#{2,3} /{f=0} index($0,"## 仕様化しないが軽く通す（軽い通し方）")==1{f=1} f' "$CRITERIA"
}
@test "criteria: six kinds distinguish unchanged behavior from an unambiguous bug fix" {
  light_section | grep -q '既存のテストかチェック'
  light_section | grep -q 'どれか 1 つ'
  for kind in typo lint コメント フォーマット 設定値; do
    light_section | grep "$kind" | grep -q '挙動を変えない'
  done
  light_section | grep 'ワンライナー fix' | grep -q '直し方に選択肢がない'
  light_section | grep 'ワンライナー fix' | grep -q '挙動が変わることを条件外の理由にしない'
}
@test "criteria: main agent preserves the record and gate in seven steps" {
  [ "$(light_section | grep -cE '^[1-7]\. ')" -eq 7 ]
  light_section | grep -q '新しいテストと W の起動'
  light_section | grep -q '記録先・判断の記録・pr-review-gate'
  light_section | grep -q '整理 → 判定 → Draft PR → 判断の記録'
  light_section | grep -q '当てないなら Draft PR を作らず'
  light_section | grep -q 'unmanned.*agent-review:pending'
  light_section | grep -q '迷ったら当てず.*主に聞かない'
}
@test "criteria: fallbacks start a new spec worker and recheck gate prerequisites" {
  light_section | grep -q '途中.*commit.*段: spec'
  light_section | grep -q '原因: 軽い通し方の条件外'
  light_section | grep -q '通常のレビュー.*failed'
  light_section | grep -q '通し方:.*投稿し直さない'
  light_section | grep -q '前提確認と重さ判定'
  develop_docs | grep 'テスト作成は全経路で必須' | grep -q '軽い通し方だけ'
  develop_docs | grep 'テスト作成は全経路で必須' | grep -q 'W が起こされる経路'
}
@test "decision contract: main posts the three exact lines and prepare reads the latest decision" {
  row="$(grep '^| 軽い通し方の行' "$REVIEWER")"
  printf '%s\n' "$row" | grep -qF '^通し方: 軽い$'
  printf '%s\n' "$row" | grep -qF '^種類: (typo|lint|コメント|フォーマット|ワンライナー fix|設定値)$'
  printf '%s\n' "$row" | grep -qF '^確かめ方: .+'
  for phrase in 本体 最新の仕様化判断 前提確認 'R1 は起こされない'; do
    printf '%s\n' "$row" | grep -q "$phrase"
  done
}
@test "loop: main decides on workers by the 3 criteria and light path bypasses workers" {
  grep -q 'W を起こすかは 3 基準.*で本体が決める' "$SKILL"
  line="$(grep '^     軽い通し方なら' "$SKILL")"
  printf '%s\n' "$line" | grep -q 'W を起こさず本体が直して G の工程'
  printf '%s\n' "$line" | grep -q 'light-path.md'
  grep '入口 0 の例外' "$SKILL" | grep -q '整理 → 判定 → Draft PR → 判断の記録'
}
@test "loop: light failures dispatch a fresh spec worker before gate prepare" {
  body="$(develop_procedures)"
  grep '軽い通し方の failed' <<<"$body" | grep -q '段: spec'
  body="$(develop_procedures)"
  grep '軽い通し方の failed' <<<"$body" | grep -q 'light-path.md'
  # 条件外／通常の failed の詳細は正本に一本化し、SKILL から辿れること。
  light_section | grep '原因: 軽い通し方の条件外' | grep -q 'モデルを上げず'
  light_section | grep '通常のレビュー' | grep -q 'Gate Result.*仕分けコメントの URL'
  grep '^| 前提確認と重さ判定 |' "$GATE" | grep -q 'failed.*次の段: 前提確認と重さ判定'
}
# #1589: passed 後の CI 修正は、最新判断に応じて W の入口を選ぶ。
ci_reentry() {
  light_section | sed -n '/^\*\*CI 見張りの fix からの戻し方\*\*/,/^\*\*守備範囲/p'
}
@test "ci fix: ci-fail and conflict on the light path dispatch a fresh spec worker" {
  section="$(ci_reentry)"
  [ -n "$section" ]
  for state in ci-fail conflict; do
    printf '%s\n' "$section" | grep "$state" | grep -q '同じ分岐'
  done
  light="$(printf '%s\n' "$section" | grep '^- 最新の仕様化判断に')"
  ! printf '%s\n' "$light" | grep -qF '段: implement' || return 1
  for phrase in '最新の仕様化判断' '通し方: 軽い' '同じ worktree' '新しい W' '段: spec' 'PR・記録先' '失敗したチェック・run' '本体は直接直さず' '存在しない W を再開しない'; do
    printf '%s\n' "$light" | grep -qF "$phrase"
  done
}
# #1596: 起動指示、先行確認、無関係時の早期 return を同じ復帰分岐で照合する。
light_ci_worker() {
  ci_reentry | sed -n '/^- 最新の仕様化判断に/,/^- 通常経路の既存 W/{ /^- 通常経路の既存 W/d; p; }'
}
@test "ci fix: dispatch orders ci-fail relation check before decision repost" {
  light="$(light_ci_worker)"
  printf '%s\n' "$light" | grep '起動指示' | grep -q 'ci-fail.*関係確認を仕様化判断の再投稿より先'
  printf '%s\n' "$light" | grep -q 'W は.*仕様化判断の手順に入る前に.*7. 直し方.*手順 2.*ログと PR 差分の関係'
  printf '%s\n' "$light" | grep -q '関係がある.*無関係と判断できない場合.*確認のあと.*実装前に同じ記録先.*投稿し直す'
  printf '%s\n' "$light" | grep -q 'conflict.*無関係返却の対象.*従来どおり.*投稿し直す'
}
@test "ci fix: unrelated light failure returns without decision artifacts push or label changes" {
  unrelated="$(light_ci_worker | grep '差分と無関係と判断できた場合')"
  for phrase in '5. `--unrelated` を渡す基準' '仕様化判断を投稿し直さず' 'artifact 作成・修正・push をせず' 'チェック名と根拠を本体へ返す' '最新の `通し方: 軽い` の判断を保持' '手順 3 の passed 解除・Draft 化・pending 付与にも進まない' '同じ PR・同じ状態ファイル' 'next --unrelated <チェック名> --after-fix' '1 回だけ'; do
    printf '%s\n' "$unrelated" | grep -qF "$phrase"
  done
}
# #1602: 複数のチェックが同時に落ちたときの返し方。全件無関係と、関係ありとの混在。
@test "ci fix: all real failures unrelated returns every check name" {
  unrelated="$(light_ci_worker | grep '差分と無関係と判断できた場合')"
  for phrase in '`cause` が `real` の落ちたチェックのすべてが' '2 条件を満たし' '判断できた場合だけ' '該当するすべてのチェック名と根拠を本体へ返す' '返されたチェック名ごとに `--unrelated` を並べ'; do
    printf '%s\n' "$unrelated" | grep -qF "$phrase"
  done
  step="$(sed -n '/^## 7\. 直し方/,/^## 8\./p' "$PLUGIN_DIR/references/ci-watch.md" | grep '^2\.')"
  for phrase in '`cause` が `real` の落ちたチェックのすべてを' '判断したときだけ' '該当するチェック名をすべて呼び出し側へ返し' '返されたチェック名ごとに `--unrelated` を並べ'; do
    printf '%s\n' "$step" | grep -qF "$phrase"
  done
}
@test "ci fix: one related or undecidable failure among unrelated ones takes the normal return" {
  normal="$(light_ci_worker | grep '実装前に同じ記録先')"
  for phrase in '関係がある、または無関係と判断できない' 'チェックが 1 つでもあれば' 'ほかのチェックが無関係でも無関係返却をせず' '仕様化判断を投稿し直す'; do
    printf '%s\n' "$normal" | grep -qF "$phrase"
  done
  step="$(sed -n '/^## 7\. 直し方/,/^## 8\./p' "$PLUGIN_DIR/references/ci-watch.md" | grep '^2\.')"
  for phrase in 'チェックが 1 つでもあれば' 'ほかのチェックが無関係でも返さずに修正へ進む'; do
    printf '%s\n' "$step" | grep -qF "$phrase"
  done
}
@test "ci fix: main specs and callers state the all-checks condition" {
  for f in openspec/specs/dev-workflow-develop/spec.md openspec/specs/dev-workflow-ci-watch/spec.md plugins/dev-workflow/commands/ci-watch.md plugins/dev-workflow/skills/develop/references/roles/worker/spec.md; do
    grep -qF '`cause` が `real` の落ちたチェックの' "$BATS_TEST_DIRNAME/../../../$f"
  done
  grep -qF '0 件のとき' "$PLUGIN_DIR/references/ci-watch.md"
}
@test "ci fix: spec entry exits unrelated branch before general decision recording" {
  spec="$PLUGIN_DIR/skills/develop/references/roles/worker/spec.md"
  entry="$(sed '/^## 仕様化判断（opsx /,$d' "$spec")"
  printf '%s\n' "$entry" | grep -q '軽い通し方.*ci-fail.*新しい W'
  printf '%s\n' "$entry" | grep -qF 'light-path.md'
  printf '%s\n' "$entry" | grep -qF 'CI 見張りの fix からの戻し方'
  printf '%s\n' "$entry" | grep -q '仕様化判断の再投稿より先.*関係確認'
  printf '%s\n' "$entry" | grep -q '無関係なら.*判断記録の一般手順へ進まず.*本体へ返す'
}
@test "ci fix: shared log step connects early decision check and preserves unrelated criteria" {
  watch="$PLUGIN_DIR/references/ci-watch.md"
  step="$(sed -n '/^## 7\. 直し方/,/^## 8\./p' "$watch" | grep '^2\.')"
  printf '%s\n' "$step" | grep -q '軽い通し方.*新しい W.*仕様化判断の再投稿より先.*関係確認'
  printf '%s\n' "$step" | grep -qF 'light-path.md'
  printf '%s\n' "$step" | grep -qF 'CI 見張りの fix からの戻し方'
  printf '%s\n' "$step" | grep -qF '5. `--unrelated` を渡す基準'
  printf '%s\n' "$step" | grep -qF 'gh run view <run> --log-failed'
  printf '%s\n' "$step" | grep -q '実装者がログを読んで.*直さず push もせず.*呼び出し側へ返し'
  printf '%s\n' "$step" | grep -qF 'next --unrelated <チェック名> --after-fix'
}
@test "ci fix: new worker records a normal decision before implementation and always writes tests" {
  section="$(ci_reentry)"
  if printf '%s\n' "$section" | grep -qF 'artifact 一式'; then echo "ci fix still names artifact 一式"; return 1; fi
  for phrase in '実装前に同じ記録先' '通し方:` の行の無い仕様化判断' 'する」か「しない」かは W' '仕様シナリオ' 'R1 の APPROVE' 'どちらの判断でもテスト' '同じ PR' '以後は通常の通し方' '通し方: 軽い` を投稿し直さない'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
}
@test "ci fix: normal and returned paths resume implement without a new spec decision" {
  section="$(ci_reentry | grep '^- 通常経路の既存 W')"
  for phrase in '通常経路の既存 W' '段: implement' 'コンテキスト上限（サブエージェントの手渡し）' '許可条件' 'fix` だけを理由に' '仕様化判断を投稿し直さない' '通常へ戻った後の再 fix もこの分岐'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
}

@test "ci fix: develop entry points share dispatch rules and preserve the watch continuation" {
  body="$(develop_procedures)"
  grep 'fix' <<<"$body" | grep 'light-path.md' | grep -q 'CI 見張りの fix からの戻し方'
  for file in "$PLUGIN_DIR/references/ci-watch.md"; do
    grep 'fix\|develop では W' "$file" | grep 'light-path.md' | grep -q 'CI 見張りの fix からの戻し方'
  done
  grep '同じ worktree に新しい W' <<<"$body" | grep -q '段: spec'
  grep '通常経路の既存 W' <<<"$body" | grep -q '段: implement'
  section="$(ci_reentry)"
  for phrase in '同じ PR・同じ状態ファイル' 'wait` → `next' 'ready` 後に前提確認と重さ判定の G を新しく' '開始記録や修正回数はリセットしない'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
  grep 'push したら' "$PLUGIN_DIR/references/ci-watch.md" | grep -q '`agent-review:passed` を外したまま同じ状態ファイル'
  grep 'ready` 後に前提確認と重さ判定の G を新しく' <<<"$body"
  watch="$PLUGIN_DIR/references/ci-watch.md"
  for phrase in 'メインセッションが実装者のサブエージェント' 'next --unrelated <チェック名> --after-fix' 'gh pr ready --undo' 'agent-review:pending' '合格するまで `agent-review:passed` を付け直さない'; do
    grep -qF "$phrase" "$watch"
  done
}

@test "ci fix: fresh worker receives push safeguards and watch waits for finish return" {
  light="$(ci_reentry | grep '^- 最新の仕様化判断に')"
  printf '%s\n' "$light" | grep -q '起動指示.*ci-watch.md.*7.*最初の push.*3'
  body="$(develop_procedures)"
  grep -q '仕様化途中の push.*見張りに戻らず.*(3b).*return.*wait` → `next' <<<"$body"
}
@test "ci fix: published and archived specs require safeguards before push and finish before watch" {
  local root="$PLUGIN_DIR/../../openspec" prefix
  for prefix in "$root/specs" "$root/changes/archive/2026-11-07-develop-light-ci-fix-reentry/specs"; do
    spec="$prefix/dev-workflow-develop/spec.md"
    grep -q '起動指示.*ci-watch.md.*7.*最初の push.*3' "$spec"
    grep -q '仕様化途中の push.*見張りに戻らず.*(3b).*return.*wait` → `next' "$spec"
  done
}

# #1597: エージェントの実起動ではなく、CI fix の担当引き継ぎの文書契約。
ci_handover() {
  LC_ALL=C awk '/^## CI 見張りの修正担当の引き継ぎ/{f=1} f' "$PLUGIN_DIR/skills/develop/references/handover.md"
}
@test "ci handover: watch entry and repaired continuation record all required inputs" {
  section="$(ci_handover)"
  for phrase in '引き継ぎ: CI 見張りの修正担当' '見張りを始める前' '修正後の待ちへ戻る前' 'PR コメント' 'return 全文' '全文を読める' '成果・残作業・読んだコードの要点' '編集ファイル・commit SHA' 'W の名前は書かない'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
  for key in 記録先 対象 '前任 W' 実行モード 実行先 周回 'PR トークン上限'; do
    printf '%s\n' "$section" | grep -qF "| $key |"
  done
  grep '見張りを始める前' "$PLUGIN_DIR/references/ci-watch.md" | grep -qF 'references/handover.md'
}
@test "ci handover: unknown normal worker uses latest decision and an implement handoff" {
  section="$(ci_reentry)"
  printf '%s\n' "$section" | grep 'W を把握しない' | grep -qF 'handover.md'
  section="$(ci_handover)"
  for phrase in '全ページ' '最新の 1 件' '最新の仕様化判断' 'R1 APPROVE' '段: implement' '前任 return' '失敗したチェック・run' 'ci-watch.md 7' '直接修正' '存在しない W'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
}
@test "ci handover: missing unreadable interrupted denied or mismatched inputs stop dispatch" {
  section="$(ci_handover)"
  for phrase in '引き継ぎ無し' '必要項目不足' 'return 参照不能' '工程中断で停止確認無し' '手渡し不可' '対象不一致' '未コミット差分' 'W を起こさず' 'push もせず' '差分を戻して'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
  for field in 'PR 番号' 'HEAD の 40 桁 SHA' ブランチ worktree 'git status' 'git diff'; do
    printf '%s\n' "$section" | grep -qF "$field"
  done
}
@test "ci handover: stopping uses shared escalation and epic child reporting" {
  section="$(ci_handover)"
  for phrase in 'needs-approval' '不足情報・PR/HEAD・fix の観測' 'CI 見張り終了:' 'escalate' 'オーナー' 'epic-child-stop.md' '経過時間' '続行指示' '代わりにしない'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
}
@test "ci handover: both existing resume and new handoff invalidate before dispatch" {
  section="$(ci_handover)"
  for phrase in 'CI 用引き継ぎが最新の可である間に W を起動・再開するとき（CI fix とゲート failed の直しを含む）' '許可条件を確認' '依頼入力として保持' '必要項目を継承' '手渡し: 不可（W を起動／再開するため、今回の工程完了または停止確認待ち）' '投稿成功を確認してから起動／再開を指示' '投稿失敗なら起動／再開せず'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
  ci_reentry | grep '起動／再開前' | grep -qF 'handover.md'
}
@test "ci handover: unchanged HEAD after either dispatch cannot authorize a second worker" {
  section="$(ci_handover)"
  for phrase in '既存 W の再開後も新しい W の起動後も' 'HEAD 一致・差分なし' '最新の不可' '古い可へ遡らない' '以前の完了／停止確認' '二人目の W を起こさない' '中断済み fix'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
}
@test "ci handover: only current completion or confirmed stop renews permission" {
  section="$(ci_handover)"
  for phrase in '今回起動／再開した W' '工程完了: <工程名>' '停止指示に対する停止確認' '編集・投稿内容' '新しい手渡し可' '本体が commit してから記録' '以前の完了／停止確認や push・idle' '不可のまま' '同じ PR・状態ファイル' '修正回数をリセットしない'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
}
@test "ci handover: section 2 interrupted fix and section 9 restart share dispatch rules" {
  watch="$PLUGIN_DIR/references/ci-watch.md"
  for heading in '## 2.' '## 9.'; do
    section="$(awk -v h="$heading" 'index($0,h)==1{f=1;print;next} /^## /{f=0} f' "$watch")"
    printf '%s\n' "$section" | grep 'light-path.md' | grep -qF 'CI 見張りの fix からの戻し方'
  done
}
# #1683: handover.md と重なる 2 段落は light-path.md に写さず、handover.md の小節名を指す。
@test "light path: overlapping handover paragraphs live only in handover.md" {
  ! grep -qF '最新の対象・必要情報・許可根拠を確認し、揃う場合だけ新しい W へ' "$CRITERIA" || return 1
  ! grep -qF '最新の可を不可として投稿し、投稿成功後だけ指示する' "$CRITERIA" || return 1
  grep -qx '### W を把握しない本体の読取りと停止先' "$HANDOVER"
  grep -qx '### 起動／再開前の無効化と再許可' "$HANDOVER"
  ci_reentry | grep 'W を把握しない' | grep -qF '「CI 見張りの修正担当の引き継ぎ」の「W を把握しない本体の読取りと停止先」'
  ci_reentry | grep '起動／再開' | grep -qF '「CI 見張りの修正担当の引き継ぎ」の「起動／再開前の無効化と再許可」'
  ci_handover | grep -q '軽い経路なら light-path.md「CI 見張りの fix からの戻し方」'
}
@test "ci handover: scope names sources errors and an accepted false report" {
  section="$(ci_handover)"
  for phrase in '守備範囲' 'GitHub' 'ローカルの作業ツリー' 'fix の観測' '無効化漏れ' '編集ファイルや成果の説明が事実と違う入力' '通ることを許す' '真正性' '読解ミス' '見張り重複判定' '穴を全て塞ぐことは完了条件にしない'; do
    printf '%s\n' "$section" | grep -qF "$phrase"
  done
}

@test "startup: skill remains within its unchanged byte budget" {
  budget="$(awk '$1=="skills/develop/SKILL.md"{print $2}' "$PLUGIN_DIR/../../tests/develop-startup-budget.txt")"
  [ "$(wc -c < "$SKILL")" -le "$budget" ]
}

# prepare の手順 1 の 6 にあるコードブロックをそのまま実行する。
measure_commands() {
  LC_ALL=C awk '/^[[:space:]]*DEC=/{f=1} f && /^[[:space:]]*```/{exit} f{sub(/^   /, ""); print}' "$PREPARE"
}
measure() {
  local dec="$1" files="$2" cmds
  cmds="$(measure_commands)"
  [ -n "$cmds" ]
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  jq -n --arg dec "$dec" '[[{author_association:"OWNER",body:"仕様化判断: しない\n通し方: 軽い\n種類: typo\n確かめ方: true"},{author_association:"OWNER",body:"雑談\n通し方: 軽い"}],[{author_association:"OWNER",body:$dec}]]' > "$BATS_TEST_TMPDIR/pages.json"
  printf '%s\n' "$files" > "$BATS_TEST_TMPDIR/files.txt"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *comments*) cat "$BATS_TEST_TMPDIR/pages.json" ;;
  *files*) cat "$BATS_TEST_TMPDIR/files.txt" ;;
  *) exit 99 ;;
esac
GH
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" R=o/r REC=7 N=8 bash -c "$cmds
printf 'LIGHT=%s\n' \"\$LIGHT\""
  [ "$status" -eq 0 ]
}
DEC_FIX=$'仕様化判断: しない\n通し方: 軽い\n種類: ワンライナー fix\n確かめ方: bash check.sh'
@test "prepare: checks after HEAD freeze, records verdict, rejects before reviewers" {
  check="$(grep -n '6\. \*\*軽い通し方' "$PREPARE" | cut -d: -f1)"
  head="$(grep -n '^   HEAD_SHA=' "$PREPARE" | cut -d: -f1)"
  [ -n "$check" ] && [ "$check" -gt "$head" ]
  for phrase in '^軽い通し方の確認: (条件内|条件外)$' '対象 HEAD: <40 桁フル SHA>' '原因: 軽い通し方の条件外' 'agent-review:failed' 'コメントも投稿しない'; do
    grep -qF "$phrase" "$PREPARE"
  done
  grep 'ワンライナー fix は' "$PREPARE" | grep -q '挙動が変わることを条件外の理由にしない'
  grep -q 'gh pr diff' "$PREPARE"
  grep -q '穴を塞ぎ切ることは完了条件にしない' "$PREPARE"
}
@test "prepare commands: indented list block can be extracted and executed" {
  local original="$PREPARE"
  PREPARE="$BATS_TEST_TMPDIR/indented-prepare.md"
  # 元の字下げに関係なく、リスト内のコードを 3 字下げにする。
  LC_ALL=C awk '
    /^[[:space:]]*DEC=/{f=1}
    f && /^[[:space:]]*```/{f=0}
    f {sub(/^   /, ""); $0="   " $0}
    {print}
  ' "$original" > "$PREPARE"
  local cmds
  cmds="$(measure_commands)"
  [[ "$cmds" == DEC=* ]] || return 1
  [[ "$cmds" == *$'\nfi' ]] || return 1
  measure "$DEC_FIX" '1 1 a.sh'
  printf '%s\n' "$output" | grep -qx 'MACHINE_RESULT=条件内'
}
@test "prepare commands: two files exceed the one-liner limit" {
  measure "$DEC_FIX" $'1 1 a.sh\n1 1 b.sh'
  printf '%s\n' "$output" | grep -qx '2 2 2'
  printf '%s\n' "$output" | grep -qx 'LIGHT=1'
}
@test "prepare commands: openspec changes are counted" {
  measure "$DEC_FIX" '1 1 openspec/specs/demo/spec.md'
  [ "$(printf '%s\n' "$output" | sed -n '4p')" = 1 ]
}
@test "prepare commands: missing check is zero" {
  measure $'仕様化判断: しない\n通し方: 軽い\n種類: typo' '1 1 a.md'
  [ "$(printf '%s\n' "$output" | sed -n '3p')" = 0 ]
}
@test "prepare commands: latest decision without light line ignores older decisions and chatter" {
  measure $'仕様化判断: しない\n理由: 通常' '1 1 a.md'
  printf '%s\n' "$output" | grep -qx 'LIGHT=0'
}
@test "prepare commands: one-line bug fix excludes only numeric change records" {
  measure "$DEC_FIX" $'1 1 a.sh\n50 0 plugins/x/changes/1.md\n20 0 changes/1584.md'
  printf '%s\n' "$output" | grep -qx '1 1 1'
  [ "$(printf '%s\n' "$output" | sed -n '4p')" = 0 ]
  measure "$DEC_FIX" $'1 1 a.sh\n1 1 plugins/x/changes/name.md'
  printf '%s\n' "$output" | grep -qx '2 2 2'
}
@test "pass: gate executes recorded checks at PR HEAD and delegates whole suites to CI" {
  section="$(LC_ALL=C awk '/^### 4\./{f=1} /^### 5\./{f=0} f' "$PASS")"
  printf '%s\n' "$section" | grep '軽い通し方' | grep -q '確かめ方:'
  printf '%s\n' "$section" | grep '軽い通し方' | grep -q 'G が PR の HEAD の作業ツリーで'
  printf '%s\n' "$section" | grep '軽い通し方' | grep -q '表の 1 行'
  printf '%s\n' "$section" | grep '軽い通し方' | grep -q '終了コードと出力の要点'
  printf '%s\n' "$section" | grep '軽い通し方' | grep -q '全体のテスト.*CI の結果'
}

@test "prepare commands: NONE cannot replace a trusted decision" {
  measure "$DEC_FIX" '1 1 a.sh'
  jq '.[1] += [{author_association:"NONE",body:"仕様化判断: しない\n理由: untrusted"}]' "$BATS_TEST_TMPDIR/pages.json" > "$BATS_TEST_TMPDIR/untrusted.json"
  cp "$BATS_TEST_TMPDIR/untrusted.json" "$BATS_TEST_TMPDIR/pages.json"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" R=o/r REC=7 N=8 bash -c "$(measure_commands)
printf 'SELECTED=%s\n' \"\$DEC\""
  [ "$status" -eq 0 ]
  [[ "$output" == *'ワンライナー fix'* ]] || return 1
  [[ "$output" != *untrusted* ]] || return 1
  grep '軽い通し方の PR' "$PASS" | grep -q '手順 1 の 6 と同じ.*絞り込み'
}

@test "criteria: main and fallback workers share the dedicated worktree" {
  light_section | grep -q '直す前に対象専用の worktree'
  light_section | grep -q '戻り経路.*同じ worktree'
  develop_docs | grep -qx -- '- 挙動を変えない設定値の変更'
}
@test "criteria: unmanned ends without starting gate" {
  light_section | grep '^5\.' | grep -q 'unmanned.*agent-review:pending'
  light_section | grep '^7\.' | grep -q 'unmanned.*G を起こさず'
}
@test "fallback: pre-review rejection restarts a first whole review" {
  for file in "$CRITERIA" "$PREPARE" "$GATE"; do
    grep -q '前の Gate Result を.*ゲートの開始' "$file"
    grep -q '周回: 1.*全体レビュー' "$file"
  done
}
@test "pass: nonzero recorded check rejects and restarts spec worker" {
  grep '終了コードが 0 でなければ' "$PASS" | grep -q 'passed を付けず.*failed.*次の段: 前提確認と重さ判定.*段: spec'
}
@test "prepare commands: duplicate kinds return failed" {
  measure "$DEC_FIX"$'\n種類: typo' '1 1 a.sh'
  printf '%s\n' "$output" | grep -qx '軽い通し方の確認: 条件外'
  printf '%s\n' "$output" | grep -qx 'Status: failed'
}
@test "prepare commands: duplicate or empty checks return failed" {
  for extra in '確かめ方: true' '確かめ方: '; do
    measure "$DEC_FIX"$'\n'"$extra" '1 1 a.sh'
    printf '%s\n' "$output" | grep -qx '軽い通し方の確認: 条件外'
    printf '%s\n' "$output" | grep -qx 'Status: failed'
  done
}
@test "prepare commands: two-file one-liner returns failed before review (AC6)" {
  measure "$DEC_FIX" $'1 1 a.sh\n1 1 b.sh'
  printf '%s\n' "$output" | grep -qx '軽い通し方の確認: 条件外'
  printf '%s\n' "$output" | grep -qx 'Status: failed'
  printf '%s\n' "$output" | grep -qx '次の段: 前提確認と重さ判定'
  printf '%s\n' "$output" | grep -qx '原因: 軽い通し方の条件外'
}
@test "prepare commands: valid one-liner passes mechanical checks" {
  measure "$DEC_FIX" '1 1 a.sh'
  printf '%s\n' "$output" | grep -qx 'MACHINE_RESULT=条件内'
  ! printf '%s\n' "$output" | grep -q 'Status: failed' || return 1
}
@test "specs: published and archived requirements keep the repaired contracts" {
  local root="$PLUGIN_DIR/../../openspec" prefix
  for prefix in "$root/specs" "$root/changes/archive/2026-11-07-develop-trivial-light-path/specs"; do
    grep -q '周回: 1.*全体レビュー' "$prefix/dev-workflow-develop/spec.md"
    grep -q '同じ worktree' "$prefix/dev-workflow-develop/spec.md"
    grep -q 'unmanned では G を起こさず' "$prefix/dev-workflow-spec-review/spec.md"
    grep -q '終了コードが 0 でなければ.*passed を付けず.*failed' "$prefix/dev-workflow-pr-review-gate/spec.md"
    grep -q '種類:.*1 行ちょうど' "$prefix/dev-workflow-pr-review-gate/spec.md"
    ! grep -q '1 行以上あること' "$prefix/dev-workflow-pr-review-gate/spec.md" || return 1
  done
}

@test "CI handover: gate failure after ready invalidates permission before review fixes" {
  local root="$PLUGIN_DIR/../../openspec" spec
  ci_handover | grep -q 'CI 用引き継ぎが最新の可である間に W を起動・再開するとき（CI fix とゲート failed の直しを含む）'
  ci_handover | grep '^2\.' | grep -q '手渡し: 不可（W を起動／再開するため、今回の工程完了または停止確認待ち）'
  ci_handover | grep '^2\.' | grep -q '投稿成功を確認してから起動／再開を指示'
  for spec in "$root/specs/dev-workflow-develop/spec.md" "$root/changes/archive/2026-11-07-develop-ci-fix-worker-handover/specs/dev-workflow-develop/spec.md"; do
    grep -q 'CI 用引き継ぎが最新の可である間に W を起動／再開するたびに（CI fix とゲート failed の直しを含む）' "$spec"
    local scenario
    scenario="$(LC_ALL=C awk '/^#### Scenario: CI fix 後のゲート failed で W を再開する/{f=1;next} /^#### Scenario:|^### Requirement:/{f=0} f' "$spec")"
    printf '%s\n' "$scenario" | grep -q '可.*ready.*ゲート.*failed.*W.*再開.*HEAD.*作業ツリー.*本体が交代'
    printf '%s\n' "$scenario" | grep -q '再開前.*不可.*投稿成功'
    printf '%s\n' "$scenario" | grep -q '二人目の W を起こさず'
    printf '%s\n' "$scenario" | grep -q '今回の工程完了または停止確認.*新しい可'
  done
}

# #1604: 正本に記述が残っていても、各入口の接続漏れを検出する。
@test "ci handover entry: watch startup links to section 7 handover" {
  section="$(LC_ALL=C awk '/^## 2\./{f=1;next} /^## /{f=0} f' "$PLUGIN_DIR/references/ci-watch.md")"
  printf '%s\n' "$section" | grep '通常経路' | grep '7 冒頭' | grep -qF 'CI 用引き継ぎ'
}

@test "ci handover entry: failed dispatch and read occasions invalidate before instructions" {
  local failed occasions section
  failed="$(LC_ALL=C awk '/^## failed$/{f=1;next} /^## /{f=0} f' "$PLUGIN_DIR/skills/develop/references/gate-result.md")"
  # SKILL.md の節「保留で止まるときの引き継ぎ」は handover.md へ移し、この場面は SKILL.md の「場面 → 読む」の表の行で読む（#2077）
  occasions="$(grep -F '最新 CI 用引き継ぎが可' "$SKILL")"
  for section in "$failed" "$occasions"; do
    printf '%s\n' "$section" |
      grep -F '最新 CI 用引き継ぎが可' |
      grep -F '起動／再開前' |
      grep -F 'handover.md' |
      grep -q '起動／再開前の無効化と再許可.*不可を投稿.*投稿成功後だけ指示'
  done
}

@test "ci handover entry: unrelated completion renews permission before next without push" {
  section="$(ci_handover | LC_ALL=C awk '/^### /{exit} {print}')"
  printf '%s\n' "$section" | grep '修正後の待ちへ戻る前' | grep '今回の W' | grep '無関係' | grep 'push せず工程完了' | grep -qF 'next --unrelated'
  printf '%s\n' "$section" | grep 'next --unrelated' | grep -qF 'next の前に今回の工程完了を根拠とする新しい手渡し可'
}

@test "loop: a change outside the 3 criteria without a record gets a Draft PR from main and never resumes a missing W" {
  grep -qF '3 基準に当たらない変更で当てないなら' "$CRITERIA"
  grep -qF '存在しない W を再開しない' "$CRITERIA"
  grep '入口 0 の例外' "$SKILL" | grep -qF '3 基準に当たらない'
  if grep -qF '作業を自分ではせず' "$SKILL"; then echo "SKILL.md still says the main session does no work itself"; return 1; fi
}
