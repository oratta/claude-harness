#!/usr/bin/env bats
#
# Tests for change-4 (worktree-command-dedup) — SKILL.md safety preservation.
# spec: worktree-command-wrapper (S9, S10).
#
# The SKILL.md is the single source of truth. These tests guard that the
# safety-critical wording (squash detection A/B/C, "prefer the real tree diff",
# SQUASHED handling, and the AskUserQuestion separate-turn absolute prohibition)
# is preserved verbatim and not lost by this change.

load "$(dirname "$BATS_TEST_FILENAME")/helper.bash"

setup() {
  # 文面検査の正規表現（[^。]* など）は多バイトを 1 文字として数える UTF-8 ロケールが前提。
  # LANG 未設定（C ロケール）だと [^。] が日本語の文字を構成するバイトを除外して空振りする（#662）
  export LC_ALL=C.UTF-8
  wt_setup_paths
}

# --- S9: squash detection A/B/C stays in SKILL.md verbatim ---

# SKILL.md の先頭 frontmatter（最初の --- から次の --- まで）だけを出す
wt_setup_frontmatter() {
  awk 'NR==1 && $0=="---" {in_fm=1; next} in_fm && $0=="---" {exit} in_fm {print}' "$WT_SETUP_SKILL"
}

@test "skill: wt-clean SKILL.md keeps kensho B git cherry verification" {
  grep -q '検証B' "$WT_CLEAN_SKILL"
  grep -q 'git cherry' "$WT_CLEAN_SKILL"
}

# --- S10: AskUserQuestion separate-turn absolute prohibition stays in SKILL.md ---

@test "skill: wt-clean SKILL.md keeps AskUserQuestion same-turn parallel prohibition" {
  grep -q '同一ターンの並列ツール呼び出しに含めてはならない' "$WT_CLEAN_SKILL"
}

@test "skill: wt-clean SKILL.md keeps 'execute in a separate turn after answer'" {
  # 規範自体は SKILL.md に残っているが、文面が「回答を**受け取った後の別ターン**で」に
  # 書き換わって固定文字列 grep が空振りしていた。守りたいのは「回答を受け取ってから
  # 別ターンで実行する」の明記なので、装飾（** **）と読点の有無には依存させない。
  #
  # ただし回数指定や `?` を多バイト文字の直後に裸で置くと（`、?`）、LC_ALL=C の BSD grep は
  # 最後の 1 バイトにだけ掛けて空振りする（#202）。多バイト文字は ( ) で括ってから `?` を付け、
  # ロケールも C に固定して環境で結果が変わらないようにする。
  LC_ALL=C grep -Eq '回答を(\*|\*\*)?受け取った後の(、)?(\*|\*\*)?別(の)?(アシスタント)?ターン' "$WT_CLEAN_SKILL"
}

# --- issue #87: unattended mode must not enter the Pass 2 interactive branch ---

@test "skill: unattended mode never calls AskUserQuestion" {
  # 無人モードは cron から人間の目が入らずに走る。Pass 2 の対話分岐に入らないことが
  # 「進行中セッションの worktree を無人で消す経路を作らない」ための前提になる。
  grep -q '`--unattended` 実行中に \*\*`AskUserQuestion` を呼んではならない\*\*' "$WT_CLEAN_SKILL"
}

@test "skill: unattended mode does not run the Pass 2 destructive branches" {
  grep -q 'Pass 2 の破壊分岐（dirty 破棄・🔴 破棄削除・🔴 マージ）を\*\*実行してはならない\*\*' "$WT_CLEAN_SKILL"
}

@test "skill: unattended mode is a route around the prohibitions, not a relaxation" {
  # 禁則を緩めるのではなく、禁則対象の分岐に入らないルートを足す設計であること。
  grep -q '`--unattended` はこの区分を緩めない' "$WT_CLEAN_SKILL"
  grep -q '到達しないルート' "$WT_CLEAN_SKILL"
}

@test "skill: unattended mode still honours the active-session guard (#77)" {
  # #87 は #77 をブロッカーとして待っていた。無人モードでガードが緩むと意味がない。
  grep -q '禁則 3（稼働シグナル）のガードを\*\*無人だからといって緩めてはならない\*\*' "$WT_CLEAN_SKILL"
}

@test "skill: Pass 2 section routes unattended runs away from AskUserQuestion" {
  awk '/^#### Step B Pass 2/,/^### Step C/' "$WT_CLEAN_SKILL" \
    | grep -q '`--unattended` ならここで打ち切る'
}

@test "skill: wt-setup frontmatter specifies background when context is fork (#707)" {
  fm="$(wt_setup_frontmatter)"
  [ -n "$fm" ]
  if printf '%s\n' "$fm" | grep -q '^context: fork$'; then
    printf '%s\n' "$fm" | grep -Eq '^background: (true|false)$'
  fi
}

@test "skill: wt-setup frontmatter sets background false because callers wait for completion (#707)" {
  wt_setup_frontmatter | grep -q '^background: false$'
}

# --- dev-workflow の git-destructive-guard に git branch -D を拒否されたときの扱い（#710）

@test "skill: wt-clean holds the branch when the hook denies git branch -D (#710)" {
  grep -Eq 'git branch -D` が dev-workflow の hook に止められたら' "$WT_CLEAN_SKILL"
  grep -Eq '言い換えて再実行しない' "$WT_CLEAN_SKILL"
  grep -Eq 'HELD\+=\("\$BRANCH_NAME \(ブランチ削除は hook に拒否' "$WT_CLEAN_SKILL"
  grep -Fq 'git -C <メインリポ> branch -D <ブランチ>' "$WT_CLEAN_SKILL"
}

@test "skill: wt-clean cron section sets DEV_WORKFLOW_GIT_GUARD=off (#710)" {
  section="$(awk '/^### cron への載せ方/ {on=1; next} on && /^##/ {exit} on {print}' "$WT_CLEAN_SKILL")"
  printf '%s\n' "$section" | grep -Fq 'DEV_WORKFLOW_GIT_GUARD=off'
  printf '%s\n' "$section" | grep -Fq '唯一の歯止め'
}
