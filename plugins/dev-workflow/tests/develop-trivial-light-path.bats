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

# #1589: passed 後の CI 修正は、最新判断に応じて W の入口を選ぶ。
ci_reentry() {
  light_section | sed -n '/^\*\*CI 見張りの fix からの戻し方\*\*/,/^\*\*守備範囲/p'
}

# #1596: 起動指示、先行確認、無関係時の早期 return を同じ復帰分岐で照合する。
light_ci_worker() {
  ci_reentry | sed -n '/^- 最新の仕様化判断に/,/^- 通常経路の既存 W/{ /^- 通常経路の既存 W/d; p; }'
}

# #1597: エージェントの実起動ではなく、CI fix の担当引き継ぎの文書契約。
ci_handover() {
  LC_ALL=C awk '/^## CI 見張りの修正担当の引き継ぎ/{f=1} f' "$PLUGIN_DIR/skills/develop/references/handover.md"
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

@test "ci fix: unrelated light failure returns without decision artifacts push or label changes" {
  unrelated="$(light_ci_worker | grep '差分と無関係と判断できた場合')"
  for phrase in '5. `--unrelated` を渡す基準' '仕様化判断を投稿し直さず' 'artifact 作成・修正・push をせず' 'チェック名と根拠を本体へ返す' '最新の `通し方: 軽い` の判断を保持' '手順 3 の passed 解除・Draft 化・pending 付与にも進まない' '同じ PR・同じ状態ファイル' 'next --unrelated <チェック名> --after-fix' '1 回だけ'; do
    printf '%s\n' "$unrelated" | grep -qF "$phrase"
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

# prepare-light.md にあるコードブロックをそのまま実行する。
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

@test "CI handover: gate failure after ready invalidates permission before review fixes" {
  ci_handover | grep -q 'CI 用引き継ぎが最新の可である間に W を起動・再開するとき（CI fix とゲート failed の直しを含む）'
  ci_handover | grep '^2\.' | grep -q '手渡し: 不可（W を起動／再開するため、今回の工程完了または停止確認待ち）'
  ci_handover | grep '^2\.' | grep -q '投稿成功を確認してから起動／再開を指示'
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
