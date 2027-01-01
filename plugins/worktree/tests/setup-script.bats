#!/usr/bin/env bats
#
# Tests for change-4 (worktree-command-dedup) — wt-setup.sh integrity.
# spec: worktree-setup-script-integrity (S12, S13, S14) + version sync.
#
# Verifies:
#   - the find -path glob behaviour is documented with an intent comment
#   - the settings.local.json symlink rationale is documented
#   - `bash -n` syntax check passes
#   - plugin.json parses

load "$(dirname "$BATS_TEST_FILENAME")/helper.bash"
load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config # scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
  wt_setup_paths
}

# --- S12: find -path glob behaviour is documented ---

@test "script: wt-setup.sh documents the find -path glob behaviour" {
  # A comment near the .worktreeinclude copy loop must explain that patterns are
  # treated as single-level path globs matching repo-root files (not subdirs).
  grep -q 'find -path' "$WT_SETUP_SH"
  grep -Eq 'グロブ|直下|1 ?階層|サブディレクトリ' "$WT_SETUP_SH"
}

# --- S13: settings.local.json symlink rationale is documented ---

@test "script: wt-setup.sh documents the settings.local.json symlink rationale" {
  grep -q 'settings.local.json' "$WT_SETUP_SH"
  # A rationale comment (same machine / same user shared permissions) must exist.
  grep -Eq '権限|同一マシン|同一ユーザー|permission' "$WT_SETUP_SH"
}

# --- S14: script syntax check passes ---

@test "script: bash -n wt-setup.sh passes" {
  run bash -n "$WT_SETUP_SH"
  [ "$status" -eq 0 ]
}

# --- issue #80: only gitignored files may be copied ---
#
# `.worktreeinclude` promises "gitignored files worth copying into the worktree",
# but its globs (`.env.*` by default) also match *tracked* files such as
# `.env.local.example`. When the main repo's checkout is stale, that stale copy
# overwrote the worktree's tracked file and produced a diff nobody made.

@test "script: wt-setup.sh checks gitignore status before copying" {
  grep -q 'check-ignore' "$WT_SETUP_SH"
  grep -q 'skipped (tracked)' "$WT_SETUP_SH"
}

# Build a main repo + worktree where the .worktreeinclude glob matches both a
# tracked file and an ignored one, then run the real script inside the worktree.
# Echoes the worktree path; the script output lands in $BATS_TEST_TMPDIR/out.txt.
wt_run_setup_with_include() {
  local main wt
  main="$(wt_make_repo main80)"
  (
    cd "$main" || exit 1
    printf '.env.local\n' >.gitignore
    printf 'PUBLIC=committed\n' >.env.local.example   # tracked, matches .env.*
    printf 'SECRET=s3cret\n' >.env.local              # ignored, matches .env.*
    printf '.env.*\n' >.worktreeinclude
    git add -A .gitignore .env.local.example .worktreeinclude
    git commit -qm "add env example"
    # Simulate a stale main checkout: the working copy loses a line that the
    # worktree's committed version still has.
    printf 'PUBLIC=stale\n' >.env.local.example
    git worktree add -q -b wt80 "$main-wt" HEAD
  ) >/dev/null 2>&1
  wt="$main-wt"
  ( cd "$wt" && bash "$WT_SETUP_SH" ) >"${BATS_TEST_TMPDIR}/out.txt" 2>&1
  echo "$wt"
}

@test "script: a tracked file matching the glob is skipped, not copied" {
  local wt out
  wt="$(wt_run_setup_with_include)"
  out="$(cat "${BATS_TEST_TMPDIR}/out.txt")"
  [[ "$out" == *"skipped (tracked): ./.env.local.example"* ]] || return 1
  # the worktree's tracked file still holds the committed content
  [ "$(cat "$wt/.env.local.example")" = "PUBLIC=committed" ]
}

@test "script: a gitignored file matching the same glob is still copied" {
  local wt out
  wt="$(wt_run_setup_with_include)"
  out="$(cat "${BATS_TEST_TMPDIR}/out.txt")"
  [[ "$out" == *"copied: ./.env.local"* ]] || return 1
  [ "$(cat "$wt/.env.local")" = "SECRET=s3cret" ]
}

@test "script: the copy summary reports both copied and skipped counts" {
  wt_run_setup_with_include >/dev/null
  grep -q 'total: 1 files copied, 1 skipped (tracked)' "${BATS_TEST_TMPDIR}/out.txt"
}

@test "script: skipping a tracked file leaves the worktree git-clean" {
  # The whole point of #80: no phantom diff appears just from running wt-setup.
  local wt
  wt="$(wt_run_setup_with_include)"
  run git -C "$wt" status --porcelain -- .env.local.example
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- issue #55: backup files, .vercel opt-in, production-value guard ---
#
# `.env.*` also matches backups such as `.env.local.bak-stripe-migration`, so a
# pre-rotation production secret got burned into every worktree (observed in
# Uranai). `.vercel/.env.production.local` distributes a whole production env.

# A main repo whose .worktreeinclude is the shipped default template, carrying
# a clean env file, two backups, a .vercel dir and two production-looking files.
# Echoes the worktree path; script output lands in $BATS_TEST_TMPDIR/out55.txt.
wt_run_setup_issue55() {
  local main wt jwt
  jwt="eyJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJvbGUiOiJzZXJ2aWNlX3JvbGUiLCJpYXQiOjE3MDAwMDAwMDB9.sig"
  main="$(wt_make_repo main55)"
  (
    cd "$main" || exit 1
    printf '.env*\n.vercel/\n' >.gitignore
    bash "$WT_SETUP_SH" --print-default-worktreeinclude >.worktreeinclude
    git add -A .gitignore .worktreeinclude
    git commit -qm "add default worktreeinclude"
    printf 'SECRET=dev-only\n' >.env.local
    printf 'STRIPE_SECRET_KEY=sk_live_ABCDEFGH12345678\n' >.env.local.bak-stripe-migration
    printf 'OLDER=1\n' >.env.local.old
    printf 'STRIPE_SECRET_KEY=sk_live_ZYXWVUTS87654321\n' >.env.stripe
    printf 'SUPA_KEY=%s\n' "$jwt" >.env.production
    mkdir -p .vercel
    printf 'PROD_DB=postgres://u:p@db.abcdefghijklmnopqrst.supabase.co:5432/postgres\n' \
      >.vercel/.env.production.local
    git worktree add -q -b wt55 "$main-wt" HEAD
  ) >/dev/null 2>&1
  wt="$main-wt"
  ( cd "$wt" && bash "$WT_SETUP_SH" ) >"${BATS_TEST_TMPDIR}/out55.txt" 2>&1
  echo "$wt"
}

@test "script: a .bak backup matching the glob is not distributed" {
  local wt out
  wt="$(wt_run_setup_issue55)"
  out="$(cat "${BATS_TEST_TMPDIR}/out55.txt")"
  [[ "$out" == *"skipped (excluded): ./.env.local.bak-stripe-migration"* ]] || return 1
  [ ! -e "$wt/.env.local.bak-stripe-migration" ]
  # editor/backup residue with other suffixes is excluded too
  [[ "$out" == *"skipped (excluded): ./.env.local.old"* ]] || return 1
  [ ! -e "$wt/.env.local.old" ]
}

@test "script: a legitimate env file is still copied alongside the excluded backups" {
  local wt
  wt="$(wt_run_setup_issue55)"
  [ "$(cat "$wt/.env.local")" = "SECRET=dev-only" ]
  grep -q 'skipped (excluded)' "${BATS_TEST_TMPDIR}/out55.txt"
}

@test "script: .vercel is not distributed by the default .worktreeinclude" {
  local wt
  wt="$(wt_run_setup_issue55)"
  [ ! -e "$wt/.vercel/.env.production.local" ]
}

@test "script: the default .worktreeinclude has no active .vercel pattern" {
  run bash "$WT_SETUP_SH" --print-default-worktreeinclude
  [ "$status" -eq 0 ]
  # every line mentioning .vercel must be a comment (opt-in, not a default)
  run bash -c "bash '$WT_SETUP_SH' --print-default-worktreeinclude | grep -v '^#' | grep -c '\\.vercel' || true"
  [ "$output" = "0" ]
}

@test "script: the default .worktreeinclude documents the .vercel opt-in" {
  run bash "$WT_SETUP_SH" --print-default-worktreeinclude
  [[ "$output" == *".vercel"* ]] || return 1
  [[ "$output" == *"オプトイン"* ]] || return 1
}

@test "script: production-looking values raise a warning" {
  wt_run_setup_issue55 >/dev/null
  local out
  out="$(cat "${BATS_TEST_TMPDIR}/out55.txt")"
  [[ "$out" == *"WARNING: 本番値の疑い: ./.env.stripe"* ]] || return 1
  [[ "$out" == *"Stripe"* ]] || return 1
  # a service_role JWT is detected from its base64 payload, not just the var name
  [[ "$out" == *"WARNING: 本番値の疑い: ./.env.production"* ]] || return 1
  [[ "$out" == *"service_role"* ]] || return 1
}

@test "script: the warning does not print the detected secret value" {
  wt_run_setup_issue55 >/dev/null
  local out
  out="$(cat "${BATS_TEST_TMPDIR}/out55.txt")"
  [[ "$out" != *"sk_live_ZYXWVUTS87654321"* ]] || return 1
  [[ "$out" != *"eyJpc3MiOiJzdXBhYmFzZSI"* ]] || return 1
}

@test "script: a warned file is still copied (warn and continue)" {
  local wt
  wt="$(wt_run_setup_issue55)"
  [ -e "$wt/.env.stripe" ]
  [ -e "$wt/.env.production" ]
}

@test "script: the summary counts excluded files and warnings" {
  wt_run_setup_issue55 >/dev/null
  # 3 copied (.env.local/.env.stripe/.env.production), 2 excluded (.bak-*/.old),
  # 2 warnings (Stripe key + service_role JWT). The counters must survive the
  # nested read loops.
  grep -Eq 'total: 3 files copied, [0-9]+ skipped \(tracked\), 2 skipped \(excluded\), 2 warnings' \
    "${BATS_TEST_TMPDIR}/out55.txt"
  grep -q 'NOTE: 本番値の疑いがあるファイルもコピー済み' "${BATS_TEST_TMPDIR}/out55.txt"
}

@test "script: a repo-specific ! line excludes a file from distribution" {
  local main wt
  main="$(wt_make_repo main55x)"
  (
    cd "$main" || exit 1
    printf '.env*\n' >.gitignore
    printf '.env.*\n!.env.production\n' >.worktreeinclude
    git add -A .gitignore .worktreeinclude
    git commit -qm "add worktreeinclude with exclude"
    printf 'SECRET=dev\n' >.env.local
    printf 'PROD=1\n' >.env.production
    git worktree add -q -b wt55x "$main-wt" HEAD
  ) >/dev/null 2>&1
  wt="$main-wt"
  ( cd "$wt" && bash "$WT_SETUP_SH" ) >"${BATS_TEST_TMPDIR}/out55x.txt" 2>&1
  [ -e "$wt/.env.local" ]
  [ ! -e "$wt/.env.production" ]
  grep -q 'skipped (excluded): ./.env.production' "${BATS_TEST_TMPDIR}/out55x.txt"
}

# --- plugin.json parses ---

@test "manifest: worktree plugin.json parses (jq)" {
  jq empty "$PLUGIN_JSON"
}

# --- flatmate#320: nested-worktree recursion / self-replication ---
#
# `find -path "./$pattern"` lets `*` match `/` too, so `*.local.json` recursed
# over the whole repo — including nested worktree debris under
# */.claude/worktrees/ and the worktree being created itself — timing out the
# WorktreeCreate hook and self-replicating copies. Patterns without `/` must
# match repo-root files only; patterns with `/` must prune nested worktrees
# and the destination worktree.

# Main repo with root-level env/local files, a subdir file no pattern reaches,
# a workspace file matched by a slash pattern, and nested worktree debris.
# The worktree is created at .claude/worktrees/wt320 like the real hook does.
wt_run_setup_issue320() {
  local main wt
  main="$(wt_make_repo main320)"
  (
    cd "$main" || exit 1
    printf '.env.*\n*.local.json\nworkspace/\n' >.gitignore
    printf '.env.*\n*.local.json\nworkspace/**/*.local.json\n' >.worktreeinclude
    git add -A .gitignore .worktreeinclude
    git commit -qm "add worktreeinclude"
    printf 'ROOT=1\n' >.env.local
    printf '{}\n' >app.local.json
    mkdir -p sub
    printf '{}\n' >sub/other.local.json
    mkdir -p workspace/gene
    printf '{}\n' >workspace/gene/data.local.json
    mkdir -p workspace/gene/.claude/worktrees/agent-old
    printf '{}\n' >workspace/gene/.claude/worktrees/agent-old/leftover.local.json
    git worktree add -q -b wt320 .claude/worktrees/wt320 HEAD
  ) >/dev/null 2>&1
  wt="$main/.claude/worktrees/wt320"
  ( cd "$wt" && bash "$WT_SETUP_SH" ) >"${BATS_TEST_TMPDIR}/out320.txt" 2>&1
  echo "$wt"
}

@test "script: repo-root files still copy with the default-style patterns" {
  local wt
  wt="$(wt_run_setup_issue320)"
  [ -e "$wt/.env.local" ]
  [ -e "$wt/app.local.json" ]
  grep -q 'copied: ./.env.local' "${BATS_TEST_TMPDIR}/out320.txt"
}

@test "script: a slash-less pattern no longer recurses into subdirectories" {
  local wt
  wt="$(wt_run_setup_issue320)"
  [ ! -e "$wt/sub/other.local.json" ]
}

@test "script: nested worktree debris under */.claude/worktrees is never copied" {
  local wt
  wt="$(wt_run_setup_issue320)"
  # the slash pattern still reaches legitimate workspace files...
  [ -e "$wt/workspace/gene/data.local.json" ]
  # ...but prunes nested worktrees at any depth
  [ ! -e "$wt/workspace/gene/.claude/worktrees" ]
}

@test "script: the created worktree does not contain a copy of itself" {
  local wt
  wt="$(wt_run_setup_issue320)"
  [ ! -e "$wt/.claude/worktrees" ]
}

@test "script: the destination worktree is pruned even outside .claude/worktrees" {
  local main wt
  main="$(wt_make_repo main320s)"
  (
    cd "$main" || exit 1
    printf '*.local.json\ninner-wt/\n' >.gitignore
    printf '**/*.local.json\n' >.worktreeinclude
    git add -A .gitignore .worktreeinclude
    git commit -qm "add worktreeinclude"
    mkdir -p sub
    printf '{}\n' >sub/deep.local.json
    git worktree add -q -b wt320s inner-wt HEAD
    # pre-seed a matching file inside the destination worktree: without the
    # self-prune this would be re-copied into $wt/inner-wt/ (self-replication)
    printf '{}\n' >inner-wt/seed.local.json
  ) >/dev/null 2>&1
  wt="$main/inner-wt"
  ( cd "$wt" && bash "$WT_SETUP_SH" ) >"${BATS_TEST_TMPDIR}/out320s.txt" 2>&1
  [ -e "$wt/sub/deep.local.json" ]
  [ ! -e "$wt/inner-wt" ]
}

@test "script: a sibling worktree inside the main repo is pruned too" {
  local main wt
  main="$(wt_make_repo main320sib)"
  (
    cd "$main" || exit 1
    printf '*.local.json\ndest-wt/\nsibling-wt/\n' >.gitignore
    printf '**/*.local.json\n' >.worktreeinclude
    git add -A .gitignore .worktreeinclude
    git commit -qm "add worktreeinclude"
    mkdir -p sub
    printf '{}\n' >sub/deep.local.json
    git worktree add -q -b wt320sib-a sibling-wt HEAD
    git worktree add -q -b wt320sib-b dest-wt HEAD
    # a gitignored match living inside the *sibling* worktree: pruning only
    # `.git` lets find descend into it and replicate another worktree's files
    printf '{}\n' >sibling-wt/leaked.local.json
  ) >/dev/null 2>&1
  wt="$main/dest-wt"
  ( cd "$wt" && bash "$WT_SETUP_SH" ) >"${BATS_TEST_TMPDIR}/out320sib.txt" 2>&1
  # legitimate main-repo matches still copy
  [ -e "$wt/sub/deep.local.json" ]
  # neither the sibling worktree nor the destination itself is reproduced
  [ ! -e "$wt/sibling-wt" ]
  [ ! -e "$wt/dest-wt" ]
}

# --- issue #2407: worktree が多いリポジトリ・空白を含むパス ---

# .env.local を持つメインリポジトリ（$1 がディレクトリ名）と、その worktree を作る。
wt_make_main_with_env() {
  local main
  main="$(wt_make_repo "$1")"
  (
    cd "$main" || exit 1
    printf '.env.local\n' >.gitignore
    printf '.env.local\n' >.worktreeinclude
    git add -A && git commit -qm include
    printf 'SECRET=s3cret\n' >.env.local
    git worktree add -q -b wt2407 "${BATS_TEST_TMPDIR}/wt2407" HEAD
  ) >/dev/null 2>&1
  echo "$main"
}

@test "script: a worktree list larger than the pipe buffer does not abort the setup" {
  wt_make_main_with_env main2407 >/dev/null
  local real_git bin="${BATS_TEST_TMPDIR}/bin"
  real_git="$(command -v git)"
  mkdir -p "$bin"
  # `worktree list` の出力だけを 64KB より大きくする git
  awk 'BEGIN { for (i = 0; i < 3000; i++) printf "worktree /nonexistent/wt-%d\nHEAD %040d\ndetached\n\n", i, 0 }' \
    >"$bin/extra"
  [ "$(wc -c <"$bin/extra")" -gt 65536 ]
  cat >"$bin/git" <<SH
#!/usr/bin/env bash
case " \$* " in
  *" worktree list "*) "$real_git" "\$@" && exec cat "$bin/extra" ;;
esac
exec "$real_git" "\$@"
SH
  chmod +x "$bin/git"
  cd "${BATS_TEST_TMPDIR}/wt2407"
  PATH="$bin:$PATH" run bash "$WT_SETUP_SH"
  [ "$status" -eq 0 ]
  [ "$(cat .env.local)" = "SECRET=s3cret" ]
}

@test "script: a main repo path containing a space is copied from" {
  wt_make_main_with_env "main repo 2407" >/dev/null
  cd "${BATS_TEST_TMPDIR}/wt2407"
  run bash "$WT_SETUP_SH"
  [ "$status" -eq 0 ]
  [ "$(cat .env.local)" = "SECRET=s3cret" ]
}

@test "script: running inside the main repo is an error with exit 1" {
  local main
  main="$(wt_make_main_with_env "main err 2407")"
  cd "$main"
  run bash "$WT_SETUP_SH"
  [ "$status" -eq 1 ]
  [[ "$output" == *"ERROR: メインリポジトリ内で実行されています"* ]] || return 1
}
