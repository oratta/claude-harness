#!/usr/bin/env bats
#
# Tests for issue #87 — unattended cron execution.
#
# Three changes:
#   1. --unattended : report Pass 2 targets instead of asking
#   2. --repo <path>: operate on a repository other than cwd
#   3. harmless dirty (lockfile-only) counts as clean for classification
#
# Background: 86 worktrees / 39GB had accumulated because the resident agents
# have no structural path to discard a worktree, and wt-clean could not run
# unattended.

load "$(dirname "$BATS_TEST_FILENAME")/helper.bash"
load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config # scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
  wt_setup_paths
}

# --- option surface ---

@test "skill: frontmatter advertises --unattended and --repo" {
  local fm
  fm="$(wt_frontmatter "$WT_CLEAN_SKILL")"
  [[ "$fm" == *"--unattended"* ]] || return 1
  [[ "$fm" == *"--repo"* ]] || return 1
}

# --- change 2: --repo ---

@test "skill: every executable git call is routed through git -C" {
  # SKILL.md のコード行（bash フェンス内・行頭 git、または $( 内の git）に
  # -C の付かない git が残っていないこと。1 箇所でも漏れると別リポを掃除しに行く。
  local leaks
  leaks=$(awk '
    /^```bash$/ {inblock=1; next}
    /^```$/     {inblock=0; next}
    !inblock    {next}
    /^[[:space:]]*#/ {next}                 # コメント行は対象外
    /^[[:space:]]*echo /{next}              # 利用者向けメッセージ内の "git status" 等は対象外
    /^[[:space:]]*git /       {print; next} # コマンドとしての git
    /\$\(git /                {print; next} # コマンド置換の中の git
  ' "$WT_CLEAN_SKILL" \
    | grep -v 'git -C' \
    | grep -v 'git worktree add' \
    || true)
  if [ -n "$leaks" ]; then
    echo "bare git calls found:" >&2
    echo "$leaks" >&2
  fi
  [ -z "$leaks" ]
}

# --- change 2 behaviour: two real repos, one cwd ---

# パスに空白があっても切れないこと（#2410）。コードは SKILL.md から取り出して実行する。
wt_load_path_snippets() {
  local dir="$BATS_TEST_TMPDIR"
  grep '^MAIN_REPO=\$(' "$WT_CLEAN_SKILL" >"$dir/main.sh"
  grep '^OTHER_CHECKOUT=\$(' "$WT_CLEAN_SKILL" >"$dir/other.sh"
  awk '/^abs_path\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >"$dir/resolve.sh"
  awk '/^resolve_token\(\) \{/,/^}$/' "$WT_CLEAN_SKILL" >>"$dir/resolve.sh"
  awk '/^git -C "\$MAIN_REPO" worktree list --porcelain \| awk /,/^done$/' "$WT_CLEAN_SKILL" >"$dir/list.sh"
  [ -s "$dir/main.sh" ] && [ -s "$dir/other.sh" ] && [ -s "$dir/list.sh" ] &&
    grep -q '^resolve_token' "$dir/resolve.sh"
}

@test "repo resolution: lists worktrees of a repo other than cwd" {
  wt_load_path_snippets
  local repo_a repo_b wt out
  repo_a="$(wt_make_repo repoA)"
  repo_b="$(cd "$(wt_make_repo 'repo B')" && pwd -P)"
  wt="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/wt b"
  git -C "$repo_b" worktree add -q -b feat-b "$wt" >/dev/null 2>&1

  out=$(cd "$repo_a" && MAIN_REPO="$repo_b" bash "$BATS_TEST_TMPDIR/list.sh")
  [[ "$out" == "  $wt  (feat-b, "* ]] || return 1
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" -eq 1 ]
}

@test "repo resolution: a worktree path resolves back to its main repo" {
  wt_load_path_snippets
  local repo wt out
  repo="$(cd "$(wt_make_repo 'main repo')" && pwd -P)"
  wt="${BATS_TEST_TMPDIR}/wt main"
  git -C "$repo" worktree add -q -b feat-m "$wt" >/dev/null 2>&1

  out=$(REPO_ARG="$wt" bash -c '. "$1"; printf %s "$MAIN_REPO"' _ "$BATS_TEST_TMPDIR/main.sh")
  [ "$out" = "$repo" ]
}

@test "paths with spaces: path, branch name and main-in-use lookups keep the whole path" {
  wt_load_path_snippets
  local repo wt out
  repo="$(cd "$(wt_make_repo 'main repo')" && pwd -P)"
  git -C "$repo" branch -M main
  git -C "$repo" checkout -q -b side
  wt="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/wt 2"
  git -C "$repo" worktree add -q "$wt" main >/dev/null 2>&1

  for token in "$wt" main; do
    out=$(MAIN_REPO="$repo" bash -c '. "$1"; resolve_token "$2"' _ "$BATS_TEST_TMPDIR/resolve.sh" "$token")
    [ "$out" = "$wt" ] || return 1
  done

  out=$(MAIN_REPO="$repo" MAIN_BRANCH=main bash -c '. "$1"; printf %s "$OTHER_CHECKOUT"' _ "$BATS_TEST_TMPDIR/other.sh")
  [ "$out" = "$wt" ]
}

# --- change 3 behaviour: run classify_dirty against real porcelain output ---

wt_load_classify_dirty() {
  local snippet="${BATS_TEST_TMPDIR}/classify.sh"
  {
    grep '^HARMLESS_DIRTY_FILES=' "$WT_CLEAN_SKILL"
    awk '/^classify_dirty\(\) \{/,/^}$/' "$WT_CLEAN_SKILL"
  } >"$snippet"
  [ -s "$snippet" ]
  echo "$snippet"
}

@test "classify_dirty: is valid under bash and zsh" {
  local snippet
  snippet="$(wt_load_classify_dirty)"
  bash -n "$snippet"
  # `command -v zsh && zsh -n` を最終文にすると zsh が無い CI（ubuntu）で
  # テスト自体が落ちる。if で包んで「無ければ bash だけ検査」にする。
  if command -v zsh >/dev/null 2>&1; then
    zsh -n "$snippet"
  fi
}

@test "classify_dirty: lockfile-only porcelain yields no offenders" {
  local snippet out
  snippet="$(wt_load_classify_dirty)"
  out=$(bash -c ". '$snippet'; classify_dirty ' M package-lock.json'")
  [ -z "$out" ]

  out=$(bash -c ". '$snippet'; classify_dirty ' M package-lock.json
 M yarn.lock
 M sub/dir/pnpm-lock.yaml'")
  [ -z "$out" ]
}

@test "classify_dirty: a single source file makes the whole set dirty" {
  local snippet out
  snippet="$(wt_load_classify_dirty)"
  out=$(bash -c ". '$snippet'; classify_dirty ' M package-lock.json
 M src/foo.ts'")
  [ "$out" = "src/foo.ts" ]
}

@test "classify_dirty: an untracked directory is never harmless" {
  local snippet out
  snippet="$(wt_load_classify_dirty)"
  # "?? dir/" は中身が分からないので無害と見なさない
  out=$(bash -c ". '$snippet'; classify_dirty '?? node_stuff/'")
  [ "$out" = "node_stuff/" ]
}

@test "classify_dirty: a rename is judged by its new path" {
  local snippet out
  snippet="$(wt_load_classify_dirty)"
  out=$(bash -c ". '$snippet'; classify_dirty 'R  old.txt -> src/new.ts'")
  [ "$out" = "src/new.ts" ]
}

@test "classify_dirty: behaves identically under bash and zsh" {
  command -v zsh >/dev/null 2>&1 || skip "zsh unavailable"
  local snippet input out_bash out_zsh
  snippet="$(wt_load_classify_dirty)"
  input=' M package-lock.json
 M src/foo.ts
?? build/'
  out_bash=$(bash -c ". '$snippet'; classify_dirty '$input'")
  out_zsh=$(zsh -c ". '$snippet'; classify_dirty '$input'")
  [ "$out_bash" = "$out_zsh" ]
  [ "$(printf '%s\n' "$out_bash" | wc -l | tr -d ' ')" -eq 2 ]
}

@test "classify_dirty: matches real git status --porcelain output" {
  local snippet repo out porcelain
  snippet="$(wt_load_classify_dirty)"
  repo="$(wt_make_repo dirtyrepo)"
  printf '{}\n' >"$repo/package-lock.json"
  git -C "$repo" add -A >/dev/null 2>&1
  git -C "$repo" commit -qm lock >/dev/null 2>&1
  printf '{"x":1}\n' >"$repo/package-lock.json"

  porcelain=$(git -C "$repo" status --porcelain)
  [ -n "$porcelain" ]
  out=$(bash -c ". '$snippet'; classify_dirty \"\$1\"" _ "$porcelain")
  [ -z "$out" ]

  # 成果物を 1 つ足すと dirty 扱いに戻ること
  printf 'export const x = 1\n' >"$repo/app.ts"
  porcelain=$(git -C "$repo" status --porcelain)
  out=$(bash -c ". '$snippet'; classify_dirty \"\$1\"" _ "$porcelain")
  [[ "$out" == *"app.ts"* ]] || return 1
}
