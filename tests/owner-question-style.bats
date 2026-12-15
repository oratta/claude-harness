#!/usr/bin/env bats
#
# 主に問いを返す文章の書き方の正本（output-styles/readable.md の節 3）と、短い版
# （rules/communication-style.md の 3 番目）と、正本を参照する各所の文面の検査（issue #1176）。
#
# spec: owner-question-style
#
# 守備範囲: 正本と短い版が決まりの語を持つこと、参照先に旧い型の写しと自前の 1 行目の形が
# 残っていないこと、正本を指すパスの形。個々の発言が型を守っているか、文の良し悪しは見ない。
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない。既存スイートと同じ制約）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  READABLE="${REPO_ROOT}/output-styles/readable.md"
  SHORT="${REPO_ROOT}/rules/communication-style.md"
}

# 正本の節 3（`## 3. ` から次の `## ` の手前まで）
section3() {
  awk '/^## 3\. /{f=1; print; next} /^## /{f=0} f' "$READABLE"
}

# 短い版の 3 番目（`3. ` で始まる行）
short3() {
  grep -E '^3\. ' "$SHORT"
}

# 正本を参照する各所（spec の要件「主に問いを返す各所は正本を参照し、固有の事柄だけを残す」の一覧）
referrers() {
  printf '%s\n' \
    plugins/dev-workflow/skills/develop/SKILL.md \
    plugins/dev-workflow/skills/develop/references/handover.md \
    plugins/dev-workflow/skills/develop/references/channel.md \
    plugins/dev-workflow/skills/develop/references/epic-loop.md \
    plugins/dev-workflow/skills/develop/references/epic-stop.md \
    plugins/dev-workflow/skills/develop/references/epic-merge-wait.md \
    plugins/dev-workflow/skills/develop/references/epic-subagent.md \
    plugins/dev-workflow/skills/develop/references/epic-child-stop.md \
    plugins/dev-workflow/skills/pr-review-gate/stages/hold.md \
    plugins/dev-workflow/skills/pr-review-gate/stages/pass.md \
    plugins/dev-workflow/references/ci-watch.md \
    rules/one-off-no-script.md \
    plugins/dev-workflow/references/one-off-operations.md \
    plugins/casting/skills/casting/SKILL.md \
    rules/perspective-casting.md
}

@test "canonical: section 3 defines the items in four groups and the table of places" {
  local s t
  s="$(section3)"
  [ -n "$s" ]
  for t in 'してほしいこと' 'アクションを取るための情報' 'エネルギーを使うかを決める情報' 'どこで答えるか' \
    '題名' 'アクション' '目的' '詳細' '論点' '推奨と根拠' 'リスク' '緊急度' 'ブロック' 'アクションに付けるリンク'; do
    printf '%s\n' "$s" | grep -E '^\| ' | grep -qF -- "$t" || { echo "group table lacks: $t"; return 1; }
  done
  for t in '対話のセッション' 'チャットで 1 件ずつ出す依頼' 'チャットで何件かまとめて出す一覧' \
    '依頼を並べる画面' '画面の詳細' '頼んだエージェント' '待っている日数' \
    '空の項目は書かない' '6 行まで' '60 字まで' '40 字まで' '120 字まで'; do
    printf '%s\n' "$s" | grep -E '^\| ' | grep -qF -- "$t" || { echo "place table lacks: $t"; return 1; }
  done
  printf '%s\n' "$s" | grep -qF '書けない項目は「—」'
  printf '%s\n' "$s" | grep -qF '全部の項目が読める場所へのリンク'
  printf '%s\n' "$s" | grep -qF '論点の有無より優先'
  printf '%s\n' "$s" | grep -qF '`<項目名>: <中身>`'
}

@test "canonical: risk has three elements" {
  local s; s="$(section3)"
  printf '%s\n' "$s" | grep -qF '何が起きるか'
  printf '%s\n' "$s" | grep -qF 'どれくらい起きるか'
  printf '%s\n' "$s" | grep -qF '何を調べれば分かるか'
}

@test "canonical: one question per message, no number as subject, details below" {
  local s; s="$(section3)"
  printf '%s\n' "$s" | grep -qF '1 通で聞くのは 1 件'
  printf '%s\n' "$s" | grep -qF '番号で物を指さず'
  printf '%s\n' "$s" | grep -qF '区切って下に置く'
  printf '%s\n' "$s" | grep -qF '確かめ済み'
  printf '%s\n' "$s" | grep -qF '一覧の中では答えを求めない'
}

@test "canonical: first line rule, answers excluded, examples are fenced" {
  local s; s="$(section3)"
  printf '%s\n' "$s" | grep -qF '1 行目を題名にし'
  printf '%s\n' "$s" | grep -qF '2 行目を `アクション:` で始まる'
  ! printf '%s\n' "$s" | grep -qF '1 行目を質問にし' || return 1
  printf '%s\n' "$s" | grep -qF '`主がすること: なし`'
  printf '%s\n' "$s" | grep -qF '主の質問に答える発言'
  [ $(( $(printf '%s\n' "$s" | grep -c '^```') % 2 )) -eq 0 ]
}

@test "canonical: owner terms are paraphrased" {
  section3 | grep -qF '主（'
}

@test "canonical and short: the old five-step and six-step forms are gone" {
  local f t
  for f in "$READABLE" "$SHORT"; do
    for t in '目的 → いま取り組んでいる場所' 'これを飲めるならAで進める' '質問 → 主に聞く理由' \
      'OK すると何が起きるか' 'いま困っていること' 'Discord' '住人'; do
      if grep -qF -- "$t" "$f"; then echo "$f keeps: $t"; return 1; fi
    done
  done
  ! grep -qF '判断依頼は背景から' "$READABLE" || return 1
  ! grep -qF '判断依頼は質問から' "$READABLE" || return 1
}

@test "short: item 3 keeps the item names" {
  local s t; s="$(short3)"
  [ -n "$s" ]
  for t in '題名' 'アクション' '目的' '詳細' '論点' '推奨と根拠' 'リスク' '緊急度' 'ブロック' '`アクション:`'; do
    printf '%s\n' "$s" | grep -qF -- "$t" || { echo "short lacks: $t"; return 1; }
  done
  printf '%s\n' "$s" | grep -qF '`主がすること: なし`'
}

# 実ファイルと一時コピーの変異を同じ参照検査に通す。
check_style_reference() {
  local f=$1
  # epic-stop は一般の文章規則への参照だけでは足りない。
  # エピック固有の報告規則を先に読む経路を必須にする（#1699 P1-F2）。
  case "$f" in
    */epic-stop.md|epic-stop.md)
      grep -qE 'references/epic-loop\.md`( の)?「主への報告」を先に読む' "$f" || { echo "no reference: $f"; return 1; }
      return 0
      ;;
  esac
  grep -qE 'readable\.md|communication-style|references/epic-loop\.md`( の)?(「[^」]*」と)*「主への報告」[^。]*を(先に)?読む' "$f" || { echo "no reference: $f"; return 1; }
}

@test "referrers: no copy of the old form and each points at the canonical style" {
  local f
  while IFS= read -r f; do
    if grep -qF '目的 → いま取り組んでいる場所' "${REPO_ROOT}/$f"; then echo "old order: $f"; return 1; fi
    if grep -qF '決めてほしいこと・推奨・受け入れるリスク' "${REPO_ROOT}/$f"; then echo "old items: $f"; return 1; fi
    if grep -qF '「飲めるか」を 1 問だけ' "${REPO_ROOT}/$f"; then echo "old ask: $f"; return 1; fi
    check_style_reference "${REPO_ROOT}/$f" || return 1
  done < <(referrers)
}

@test "regress: removing only epic-stop report reading instruction fails" {
  local original="${REPO_ROOT}/plugins/dev-workflow/skills/develop/references/epic-stop.md"
  local f="$BATS_TEST_TMPDIR/epic-stop.md"
  cp "$original" "$f"
  run check_style_reference "$f"
  [ "$status" -eq 0 ]
  sed 's/主への発言は `references\/epic-loop.md`「主への報告」を先に読む。//' "$original" > "$f"
  # 一般の文章規則への参照と、他の epic-loop 参照は残した変異。
  grep -qE 'readable\.md|communication-style' "$f"
  grep -qF 'references/epic-loop.md' "$f"
  run check_style_reference "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *'no reference:'* ]] || return 1
}

@test "referrers: readable.md is named by the home path" {
  local f
  while IFS= read -r f; do
    if sed 's|~/\.claude/output-styles/readable\.md||g' "${REPO_ROOT}/$f" | grep -qF 'output-styles/readable.md'; then
      echo "repo-relative path: $f"; return 1
    fi
  done < <(referrers)
}

@test "referrers: the list matches the bullets of the spec requirement as a set" {
  local spec="${REPO_ROOT}/openspec/specs/owner-question-style/spec.md"
  local listed expected
  # 要件の見出しから次の見出し（### か ####）の手前までの `- ` 行から、バッククォートで囲まれたファイルのパス（拡張子つき）を取り出す
  listed="$(awk '
    /^### Requirement: 主に問いを返す各所は/ {f=1; next}
    /^#{3,4} / {f=0}
    f && /^- / {print}
  ' "$spec" | grep -oE '`[^`]+\.[A-Za-z0-9]+`' | tr -d '`' | sort)"
  expected="$(referrers | sort)"
  [ -n "$listed" ] || { echo "no paths found in the spec bullets"; return 1; }
  [ "$listed" = "$expected" ] || {
    echo "spec bullets and referrers() differ (< spec, > referrers):"
    diff <(printf '%s\n' "$listed") <(printf '%s\n' "$expected") || true
    return 1
  }
}

@test "no document keeps its own first-line form for the owner" {
  local hits
  hits="$(cd "$REPO_ROOT" && git grep -n -F \
    -e '主がすること: このチャンネルで' -e '主がすること: PR #' -e '主がすること: 親のタブで' \
    -e '主がすること: 子のタブで' -e '主がすること: <どの画面' \
    -- plugins rules ':!plugins/*/changes/*' ':!plugins/*/tests/*' || true)"
  [ -z "$hits" ] || { echo "$hits"; return 1; }
  if grep -qF '`主がすること:` の規定' "${REPO_ROOT}/plugins/dev-workflow/skills/develop/SKILL.md"; then return 1; fi
}

# --- issue #1209: 論点の有無で書き分ける ---------------------------------------

# 正本の節 3 と短い版の 3 番目の両方が持つ語（書き分け・4 つの決まり）
issue1209_terms() {
  printf '%s\n' \
    '論点あり' \
    '題名は依頼の形にし、質問にしない' \
    '作業の言葉で書かない' \
    '番号で物を指さず' \
    '末尾の URL にだけ置く' \
    '推奨を選ぶことで新たに生じるもの'
}

@test "issue1209: canonical and short both keep the point to discuss and the writing rules" {
  local t
  while IFS= read -r t; do
    section3 | grep -qF -- "$t" || { echo "canonical lacks: $t"; return 1; }
    short3 | grep -qF -- "$t" || { echo "short lacks: $t"; return 1; }
  done < <(issue1209_terms)
}

@test "issue1209: perspective-casting step 2 says the view needed for the decision" {
  grep -qE '^2\. \*\*判断に必要な観点を特定する\*\*' "${REPO_ROOT}/rules/perspective-casting.md"
  ! grep -qF '論点に必要な観点' "${REPO_ROOT}/rules/perspective-casting.md" || return 1
}

@test "issue1209: the risk declaration does not demand a made-up risk" {
  local f="${REPO_ROOT}/plugins/dev-workflow/skills/pr-review-gate/declarations.md"
  ! grep -qF 'この形式以外で主にリスク承認を求めない' "$f" || return 1
  ! grep -qF 'というリスクが生まれる' "$f" || return 1
  grep -qF '論点なし' "$f"
  grep -qF '~/.claude/output-styles/readable.md' "$f"
  # 照合される行頭と行は変えない
  grep -qF 'リスクなし — この変更で' "$f"
  grep -qxF '主のリスク許容が必要。' "$f"
  grep -qF '対象 HEAD: <$HEAD_SHA 40桁フル>' "$f"
}

@test "issue1209: an epic child's stop record says whether there is a point to discuss" {
  local f="${REPO_ROOT}/plugins/dev-workflow/skills/develop/references/epic-child-stop.md"
  grep -E '^主に聞く理由:' "$f" | grep -qF '論点'
  grep -E '^受け入れるリスク:' "$f" | grep -qF '新たに生じる'
}

@test "issue1209: the parent's step 8 and the merge-wait example follow the canonical form" {
  local e="${REPO_ROOT}/plugins/dev-workflow/skills/develop/references/epic-stop.md"
  local c="${REPO_ROOT}/plugins/dev-workflow/references/ci-watch.md"
  ! grep -qF '親経由のリスク許容の依頼' "${REPO_ROOT}/plugins/dev-workflow/skills/develop/references/"epic*.md || return 1
  grep -E '^8\. ' "$e" | grep -qF '論点'
  grep -F 'マージで新たに生じるリスク:' "$c" | grep -qF '新たに生じるもの'
}

