#!/usr/bin/env bats
# openspec-changes-guard.bats — PR が openspec/changes/ の下にファイルを新しく足すか、openspec/specs/ の下の
# ファイルを足すか書き換えたら落ちることを確かめる（issue #2296）
#
# 判定は scripts/openspec-changes-guard.sh。一時リポジトリに main と pr のブランチを作って走らせる。
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない。既存スイートと同じ制約）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  GUARD="$REPO_ROOT/scripts/openspec-changes-guard.sh"
  REPO="$BATS_TEST_TMPDIR/repo"
  git init -q -b main "$REPO"
  cd "$REPO"
  git config user.name t
  git config user.email t@example.invalid
  git config commit.gpgsign false
  git config core.hooksPath /dev/null
  put openspec/changes/old/proposal.md
  put openspec/changes/archive/2026-01-01-done/proposal.md
  put openspec/specs/old/spec.md
  put README.md
  save base
  git checkout -q -b pr
}

put() { # <path> [中身]
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "${2:-$1}" > "$1"
}

save() { git add -A && git commit -q -m "$1"; }

@test "a new file in a change folder fails and shows the path and where to write instead" {
  put openspec/changes/new-one/proposal.md
  put openspec/changes/new-one/specs/x/spec.md
  save add
  run "$GUARD" main pr
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/changes/new-one/proposal.md"* ]] || return 1
  [[ "$output" == *"openspec/changes/new-one/specs/x/spec.md"* ]] || return 1
  [[ "$output" == *"specs/index.md"* ]] || return 1
  [[ "$output" == *"テスト"* ]] || return 1
}

@test "a new file directly under openspec/changes fails" {
  put openspec/changes/note.md
  save add
  run "$GUARD" main pr
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/changes/note.md"* ]] || return 1
}

@test "a new file under archive fails, including a non-ASCII name" {
  put "openspec/changes/archive/2026-12-24-x/メモ.md"
  save add
  run "$GUARD" main pr
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/changes/archive/2026-12-24-x/メモ.md"* ]] || return 1
}

@test "moving an existing change into archive fails even when git is set to detect renames" {
  git config diff.renames true
  mkdir -p openspec/changes/archive/2026-12-24-old
  git mv openspec/changes/old/proposal.md openspec/changes/archive/2026-12-24-old/proposal.md
  save archive
  run "$GUARD" main pr
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/changes/archive/2026-12-24-old/proposal.md"* ]] || return 1
}

@test "an addition only on the base side passes, before and after the branch takes it in" {
  put work.txt
  save work
  git checkout -q main
  put openspec/changes/archive/2026-12-23-from-main/proposal.md
  save main-adds
  git checkout -q pr
  run "$GUARD" main pr
  [ "$status" -eq 0 ]
  git merge -q --no-edit main
  [ -f openspec/changes/archive/2026-12-23-from-main/proposal.md ]
  run "$GUARD" main pr
  [ "$status" -eq 0 ]
}

@test "adding a file under openspec/specs fails and shows the path and where to write instead" {
  put openspec/specs/new-one/spec.md
  save add
  run "$GUARD" main pr
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/specs/new-one/spec.md"* ]] || return 1
  [[ "$output" == *"specs/index.md"* ]] || return 1
  [[ "$output" == *"テスト"* ]] || return 1
}

@test "rewriting an existing file under openspec/specs fails and shows the path and where to write instead" {
  put openspec/specs/old/spec.md rewritten
  save edit
  run "$GUARD" main pr
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/specs/old/spec.md"* ]] || return 1
  [[ "$output" == *"specs/index.md"* ]] || return 1
  [[ "$output" == *"テスト"* ]] || return 1
}

@test "moving a spec inside openspec/specs fails with the new path even when git is set to detect renames" {
  git config diff.renames true
  mkdir -p openspec/specs/renamed
  git mv openspec/specs/old/spec.md openspec/specs/renamed/spec.md
  save move
  run "$GUARD" main pr
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/specs/renamed/spec.md"* ]] || return 1
  [[ "$output" != *"openspec/specs/old/spec.md"* ]] || return 1
}

@test "a PR that touches both folders gets both paths" {
  put openspec/changes/new-one/proposal.md
  put openspec/specs/old/spec.md rewritten
  save both
  run "$GUARD" main pr
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/changes/new-one/proposal.md"* ]] || return 1
  [[ "$output" == *"openspec/specs/old/spec.md"* ]] || return 1
}

@test "a spec change only on the base side passes, before and after the branch takes it in" {
  put work.txt
  save work
  git checkout -q main
  put openspec/specs/old/spec.md rewritten-on-main
  put openspec/specs/from-main/spec.md
  save main-edits
  git checkout -q pr
  run "$GUARD" main pr
  [ "$status" -eq 0 ]
  git merge -q --no-edit main
  [ "$(cat openspec/specs/old/spec.md)" = rewritten-on-main ]
  run "$GUARD" main pr
  [ "$status" -eq 0 ]
}

@test "deleting a spec or moving it out of openspec/specs passes" {
  mkdir -p specs
  git mv openspec/specs/old/spec.md specs/old.md
  save move-out
  run "$GUARD" main pr
  [ "$status" -eq 0 ]
  git rm -q specs/old.md
  save delete
  run "$GUARD" main pr
  [ "$status" -eq 0 ]
}

@test "deleting or rewriting existing files under openspec/changes passes" {
  git rm -q openspec/changes/old/proposal.md
  put openspec/changes/archive/2026-01-01-done/proposal.md rewritten
  save edit
  run "$GUARD" main pr
  [ "$status" -eq 0 ]
}

@test "a new file outside the two folders passes" {
  put openspec/schemas/x.yaml
  put specs/x.md
  save add
  run "$GUARD" main pr
  [ "$status" -eq 0 ]
}

@test "a missing or unresolvable commit exits 2 instead of passing" {
  run "$GUARD"
  [ "$status" -eq 2 ]
  run "$GUARD" no-such-ref pr
  [ "$status" -eq 2 ]
  run "$GUARD" main no-such-ref
  [ "$status" -eq 2 ]
}

@test "an omitted head means HEAD, and an empty string for either commit exits 2" {
  put openspec/specs/old/spec.md rewritten
  save edit
  run "$GUARD" main
  [ "$status" -eq 1 ]
  run "$GUARD" main ''
  [ "$status" -eq 2 ]
  [ -n "$output" ]
  run "$GUARD" '' pr
  [ "$status" -eq 2 ]
}

@test "the paths are shown when the PATH has nothing but git" {
  put openspec/changes/new-one/proposal.md
  put openspec/specs/old/spec.md rewritten
  save both
  mkdir "$BATS_TEST_TMPDIR/bin"
  ln -s "$(command -v git)" "$BATS_TEST_TMPDIR/bin/git"
  run env PATH="$BATS_TEST_TMPDIR/bin" "$GUARD" main pr
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/changes/new-one/proposal.md"* ]] || return 1
  [[ "$output" == *"openspec/specs/old/spec.md"* ]] || return 1
  [[ "$output" != *"not found"* ]] || return 1
}

# CI の checkout と同じ形（取り込み先と PR を合わせたマージコミットを浅く取る）を file:// の clone で作る。
@test "on a shallow checkout of the PR merge commit, depth 2 judges and depth 1 exits 2" {
  put openspec/changes/new-one/proposal.md
  save add
  git checkout -q main
  put openspec/changes/archive/2026-12-23-from-main/proposal.md
  save main-adds
  git checkout -q -b merge-ref
  git merge -q --no-ff --no-edit pr
  git clone -q --depth 2 --branch merge-ref "file://$REPO" "$BATS_TEST_TMPDIR/d2"
  git clone -q --depth 1 --branch merge-ref "file://$REPO" "$BATS_TEST_TMPDIR/d1"
  cd "$BATS_TEST_TMPDIR/d2"
  run "$GUARD" HEAD^1 HEAD
  [ "$status" -eq 1 ]
  [[ "$output" == *"openspec/changes/new-one/proposal.md"* ]] || return 1
  [[ "$output" != *"from-main"* ]] || return 1
  cd "$BATS_TEST_TMPDIR/d1"
  run "$GUARD" HEAD^1 HEAD
  [ "$status" -eq 2 ]
}

@test "ci.yml runs the guard on pull requests in the required shellcheck job with the parents fetched" {
  local job
  job="$(awk '/^  lint:/{on=1; print; next} on && /^  [^ #]/{exit} on' "$REPO_ROOT/.github/workflows/ci.yml")"
  [[ "$job" == *"name: shellcheck"* ]] || return 1
  [[ "$job" == *"fetch-depth: 2"* ]] || return 1
  printf '%s\n' "$job" | grep -A1 -F "if: github.event_name == 'pull_request'" \
    | grep -qF 'run: scripts/openspec-changes-guard.sh HEAD^1 HEAD'
}
