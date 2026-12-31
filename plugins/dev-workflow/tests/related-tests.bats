#!/usr/bin/env bats
#
# related-tests.sh（issue #1978）— 変えたファイルの一覧から関係する bats を選び、引けなければ全件に倒す。

bats_require_minimum_version 1.5.0

load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config # scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REPO_ROOT="$(cd "$PLUGIN_DIR/../.." && pwd)"
  SCRIPT="$PLUGIN_DIR/scripts/related-tests.sh"
  REPO="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$REPO/scripts" "$REPO/t" "$REPO/_longruns/x" "$REPO/plugins/p/changes" "$REPO/.github/workflows"
  cd "$REPO"
  git init -q -b main .
  git config user.email t@example.com
  git config user.name t
  echo 'run foo.sh' > t/a.bats
  echo 'run bar.sh' > t/b.bats
  echo 'nothing' > t/c.bats
  echo 'run foo.sh' > _longruns/x/old.bats
  echo x > scripts/foo.sh
  echo x > scripts/bar.sh
  echo x > scripts/orphan.sh
  echo x > scripts/test.sh
  echo x > plugins/p/changes/1.md
  git add -A
  git commit -q -m init
}

all_bats() { printf 't/a.bats\nt/b.bats\nt/c.bats\n'; }

@test "a changed file named in a bats selects that bats" {
  run --separate-stderr sh "$SCRIPT" scripts/foo.sh
  [ "$status" -eq 0 ]
  [ "$output" = "t/a.bats" ]
}

@test "several changed files give the sorted union" {
  run --separate-stderr sh "$SCRIPT" scripts/bar.sh scripts/foo.sh
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 't/a.bats\nt/b.bats')" ]
}

@test "a changed bats that no other bats names is selected without falling back to all" {
  run --separate-stderr sh "$SCRIPT" t/c.bats
  [ "$status" -eq 0 ]
  [ "$output" = "t/c.bats" ]
}

@test "a deleted bats is not printed and falls back to all bats" {
  git rm -q t/c.bats
  run --separate-stderr sh "$SCRIPT" t/c.bats
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 't/a.bats\nt/b.bats')" ]
  [[ "$stderr" == *'全件'* ]] || return 1
}

@test "a bats deleted only from the working tree is left out of all bats" {
  rm t/c.bats
  run --separate-stderr sh "$SCRIPT" t/c.bats
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 't/a.bats\nt/b.bats')" ]
}

@test "a changed bats joins the union with a named file" {
  run --separate-stderr sh "$SCRIPT" t/c.bats scripts/foo.sh
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 't/a.bats\nt/c.bats')" ]
}

@test "a file named by no bats falls back to all bats and says why on stderr" {
  run --separate-stderr sh "$SCRIPT" scripts/orphan.sh
  [ "$status" -eq 0 ]
  [ "$output" = "$(all_bats)" ]
  [[ "$stderr" == *'全件'* && "$stderr" == *'orphan.sh'* ]] || return 1
}

@test "one unresolved file makes it all even with a changed bats in the list" {
  run --separate-stderr sh "$SCRIPT" t/a.bats scripts/orphan.sh
  [ "$output" = "$(all_bats)" ]
}

@test "all bats exclude _longruns" {
  run --separate-stderr sh "$SCRIPT" scripts/orphan.sh
  [[ "$output" != *_longruns* ]] || return 1
}

@test "a common file falls back to all even when a bats names it" {
  echo 'uses scripts/test.sh' >> t/b.bats
  git add -A
  run --separate-stderr env -u TEST_SHARD sh "$SCRIPT" scripts/test.sh
  [ "$output" = "$(all_bats)" ]
}

@test "a CI config falls back to all even when a bats names it" {
  # .github/* をファイルシステムで展開させない回帰テスト（PR #1995 の F1）。
  # ci.yml を本文に持つ bats を置き、名前の検索では c.bats だけに絞れる状態にする
  echo 'reads ci.yml' >> t/c.bats
  echo y > .github/workflows/ci.yml
  git add -A
  run --separate-stderr sh "$SCRIPT" .github/workflows/ci.yml
  [ "$status" -eq 0 ]
  [ "$output" = "$(all_bats)" ]
  [[ "$stderr" == *'共通の補助か CI の設定'* ]] || return 1
}

@test "an empty list prints nothing and exits 0" {
  run --separate-stderr sh "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "only a change record prints nothing and exits 0" {
  run --separate-stderr sh "$SCRIPT" plugins/p/changes/1.md
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a change record does not cancel the selection of other files" {
  run --separate-stderr sh "$SCRIPT" plugins/p/changes/1.md scripts/foo.sh
  [ "$output" = "t/a.bats" ]
}

@test "outside a git repository it exits 1" {
  cd "$BATS_TEST_TMPDIR"
  run sh "$SCRIPT" scripts/foo.sh
  [ "$status" -eq 1 ]
}

# 同名のファイルが複数ある名前（issue #1840）
dup_setup() {
  mkdir -p plugins/p/skills/a plugins/p/tests plugins/q/skills/a plugins/q/tests rules
  echo x > plugins/p/skills/a/SKILL.md
  echo x > plugins/q/skills/a/SKILL.md
  echo x > plugins/p/README.md
  echo x > README.md
  echo x > rules/README.md
  echo 'mentions SKILL.md and README.md only in rules/README.md' > t/name-only.bats
  echo 'cat plugins/p/skills/a/SKILL.md' > t/full.bats
  echo 'cat "$PLUGIN_DIR/skills/a/SKILL.md"' > plugins/p/tests/rel.bats
  echo 'cat "$PLUGIN_DIR/skills/a/SKILL.md"' > plugins/q/tests/rel.bats
  echo 'cat "${PLUGIN_DIR}/README.md"' > plugins/p/tests/readme.bats
  echo 'cat "$REPO_ROOT/README.md"' > t/root-readme.bats
  git add -A
}

@test "a duplicated name selects by path, not by the file name" {
  dup_setup
  run --separate-stderr sh "$SCRIPT" plugins/p/skills/a/SKILL.md
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'plugins/p/tests/rel.bats\nt/full.bats')" ]
}

@test "a wildcard path to a duplicated name is selected" {
  dup_setup
  echo 'for f in plugins/*/skills/*/SKI''LL.md; do :; done' > t/glob.bats
  git add -A
  run --separate-stderr sh "$SCRIPT" plugins/p/skills/a/SKILL.md
  [ "$output" = "$(printf 'plugins/p/tests/rel.bats\nt/full.bats\nt/glob.bats')" ]
}

@test "a duplicated name at the plugin root is selected through the plugin dir variable" {
  dup_setup
  run --separate-stderr sh "$SCRIPT" plugins/p/README.md
  [ "$output" = "plugins/p/tests/readme.bats" ]
}

@test "a duplicated name at the repository root ignores the same name in other directories" {
  dup_setup
  echo 'echo y > README.txt; cat rules/README.md' > t/other-readme.bats
  echo 'nothing' > t/name-only.bats
  git add -A
  echo 'ls plugins/*/READ''ME.md' > t/glob-readme.bats
  git add -A
  run --separate-stderr sh "$SCRIPT" README.md
  [ "$output" = "t/root-readme.bats" ]
}

@test "a duplicated name that no bats names by path falls back to all bats" {
  dup_setup
  git rm -qf plugins/q/tests/rel.bats
  run --separate-stderr sh "$SCRIPT" plugins/q/skills/a/SKILL.md
  [ "$status" -eq 0 ]
  [[ "$stderr" == *'全件'* && "$stderr" == *'plugins/q/skills/a/SKILL.md'* ]] || return 1
  [[ "$output" == *'t/name-only.bats'* ]] || return 1
}

@test "a deleted file whose name another file still has is selected by path" {
  dup_setup
  git rm -qf plugins/p/skills/a/SKILL.md
  run --separate-stderr sh "$SCRIPT" plugins/p/skills/a/SKILL.md
  [ "$output" = "$(printf 'plugins/p/tests/rel.bats\nt/full.bats')" ]
}

@test "every common-path pattern matches a tracked file in this repository" {
  cd "$REPO_ROOT"
  while IFS= read -r pat; do
    n=0
    while IFS= read -r f; do
      if [[ "$f" == $pat ]]; then n=$((n + 1)); fi
    done < <(git ls-files)
    [ "$n" -gt 0 ] || { echo "no tracked file matches: $pat"; return 1; }
  done < <(sh "$SCRIPT" --common-paths)
}
