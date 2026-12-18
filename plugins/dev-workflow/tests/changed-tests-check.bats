#!/usr/bin/env bats
#
# changed-tests-check.py（issue #1977・#2041）— base にある既存のテストファイルの書き換えを、記録先の最新の
# `仕様シナリオ` の `変えるテスト:` の行とファイル単位で突き合わせる。テストの言語を読まない。

load ../../../tests/lib/git-isolate

setup() {
  git_isolate_config # scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/changed-tests-check.py"
  REPO="$BATS_TEST_TMPDIR/repo"
  SCEN="$BATS_TEST_TMPDIR/scenario.md"
  mkdir -p "$REPO/tests" "$REPO/web" "$REPO/pkg" "$REPO/docs"
  cd "$REPO"
  git init -q -b main .
  git config user.email t@example.com
  git config user.name t
  cat > tests/a.bats <<'B'
setup() {
  X=1
}

TEST "a" {
  [ "$X" -eq 1 ]
}

TEST "b" {
  true
}
B
  # bats は本文の @test の行を書き換えるので、ヒアドキュメントでは TEST と書いて置き換える
  sed -i.bak 's/^TEST /@test /' tests/a.bats && rm tests/a.bats.bak
  cat > web/login.test.ts <<'T'
import { it, expect } from 'vitest';

it('logs in', () => {
  expect(1).toBe(1);
});
T
  cat > pkg/x_test.go <<'G'
package pkg

import "testing"

func TestX(t *testing.T) {
	if 1 != 1 {
		t.Fatal("x")
	}
}
G
  printf 'guide\n' > docs/guide.txt
  git add -A
  git commit -qm base
  BASE=$(git rev-parse HEAD)
  git checkout -q -b feature
  printf '仕様シナリオ\n\n### s\n- WHEN x\n- THEN y\n' > "$SCEN"
}

commit_head() { git add -A; git commit -qm head; HEAD_SHA=$(git rev-parse HEAD); }

check() { run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"; }

# 出力の 漏れ: の行の数
missing_count() { printf '%s\n' "$output" | grep -c '^漏れ: ' || true; }

@test "changed-tests-check: rewriting a bats test without the line reports it and exits 1" {
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' tests/a.bats && rm tests/a.bats.bak
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/a.bats'
}

@test "changed-tests-check: the same rewrite with the line passes" {
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' tests/a.bats && rm tests/a.bats.bak
  commit_head
  printf '変えるテスト: tests/a.bats — X が 2 になる\n' >> "$SCEN"
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '一致'
}

@test "changed-tests-check: a line in the old form with a test name is read by its path" {
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' tests/a.bats && rm tests/a.bats.bak
  commit_head
  printf '変えるテスト: tests/a.bats「a」— X が 2 になる\n' >> "$SCEN"
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '一致'
}

@test "changed-tests-check: a line with a test name and a spaced dash is read by its path" {
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' tests/a.bats && rm tests/a.bats.bak
  commit_head
  printf '変えるテスト: tests/a.bats「a」 — X が 2 になる\n' >> "$SCEN"
  check
  [ "$status" -eq 0 ]
}

@test "changed-tests-check: adding a test only passes" {
  printf '\n%s "c" {\n  true\n}\n' '@test' >> tests/a.bats
  commit_head
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '一致'
}

@test "changed-tests-check: a line outside any test is reported as the file" {
  sed -i.bak '/^  X=1$/d' tests/a.bats && rm tests/a.bats.bak
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/a.bats'
  [ "$(missing_count)" -eq 1 ]
}

@test "changed-tests-check: a TypeScript test rewrite without the line reports the file and exits 1" {
  sed -i.bak 's/toBe(1)/toBe(2)/' web/login.test.ts && rm web/login.test.ts.bak
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: web/login.test.ts'
}

@test "changed-tests-check: a TypeScript test rewrite with the line passes" {
  sed -i.bak 's/toBe(1)/toBe(2)/' web/login.test.ts && rm web/login.test.ts.bak
  commit_head
  printf '変えるテスト: web/login.test.ts — 期待する値が 2 になる\n' >> "$SCEN"
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '一致'
}

@test "changed-tests-check: a Go test deletion without the line reports the file and exits 1" {
  sed -i.bak '/t.Fatal/d' pkg/x_test.go && rm pkg/x_test.go.bak
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: pkg/x_test.go'
}

@test "changed-tests-check: a Go test deletion with the line passes" {
  sed -i.bak '/t.Fatal/d' pkg/x_test.go && rm pkg/x_test.go.bak
  commit_head
  printf '変えるテスト: pkg/x_test.go — 失敗の呼び出しを消す\n' >> "$SCEN"
  check
  [ "$status" -eq 0 ]
}

@test "changed-tests-check: adding TypeScript and Go tests only passes" {
  printf "\nit('logs out', () => {\n  expect(2).toBe(2);\n});\n" >> web/login.test.ts
  printf '\nfunc TestY(t *testing.T) {\n}\n' >> pkg/x_test.go
  commit_head
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '一致'
}

@test "changed-tests-check: a file pointed to by a sheet's test line is a test file without test or spec in its name" {
  mkdir -p specs checks
  printf 'export const ok = () => true;\n' > checks/login.ts
  printf -- '- 決まり。テスト: checks/login.ts「ok」\n' > specs/area-x.md
  git add -A; git commit -qm sheet; BASE=$(git rev-parse HEAD)
  sed -i.bak 's/true/false/' checks/login.ts && rm checks/login.ts.bak
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: checks/login.ts'
}

@test "changed-tests-check: a sheet's test line removed in the same change still makes a test file" {
  mkdir -p specs checks
  printf 'export const ok = () => true;\n' > checks/login.ts
  printf -- '- 決まり。テスト: checks/login.ts「ok」\n' > specs/area-x.md
  git add -A; git commit -qm sheet; BASE=$(git rev-parse HEAD)
  printf -- '- 別の決まり。テスト: tests/a.bats「a」\n' > specs/area-x.md
  sed -i.bak 's/true/false/' checks/login.ts && rm checks/login.ts.bak
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: checks/login.ts'
}

@test "changed-tests-check: a markdown file pointed to by a sheet is a test file" {
  mkdir -p specs
  printf 'rule a\n' > docs/cases.md
  printf -- '- 決まり。テスト: docs/cases.md「rule a」\n' > specs/area-x.md
  git add -A; git commit -qm sheet; BASE=$(git rev-parse HEAD)
  printf 'rule b\n' > docs/cases.md
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: docs/cases.md'
}

@test "changed-tests-check: a markdown file with spec in its name is not a test file by its name" {
  printf 'x\n' > docs/spec.md
  git add -A; git commit -qm md; BASE=$(git rev-parse HEAD)
  printf 'y\n' > docs/spec.md
  commit_head
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'テストファイルなし（消える行を持つファイル: 1 件）'
}

@test "changed-tests-check: a fixture under tests and a non-test file with spec in its name are picked up" {
  mkdir -p tests/lib scripts
  printf 'x\n' > tests/lib/helper.sh
  printf 'x\n' > scripts/spec-setup.sh
  printf 'x\n' > scripts/latest.sh
  git add -A; git commit -qm more; BASE=$(git rev-parse HEAD)
  printf 'y\n' > tests/lib/helper.sh
  printf 'y\n' > scripts/spec-setup.sh
  printf 'y\n' > scripts/latest.sh
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/lib/helper.sh'
  printf '%s\n' "$output" | grep -qx '漏れ: scripts/spec-setup.sh'
  printf '%s\n' "$output" | grep -qx '漏れ: scripts/latest.sh'
}

@test "changed-tests-check: the name is judged on the repository-relative path, case-insensitively" {
  mkdir -p Src
  printf 'x\n' > Src/Widget.Spec.js
  git add -A; git commit -qm more; BASE=$(git rev-parse HEAD)
  printf 'y\n' > Src/Widget.Spec.js
  printf 'changed\n' > docs/guide.txt
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: Src/Widget.Spec.js'
  ! printf '%s\n' "$output" | grep -q 'docs/guide.txt' || return 1
}

@test "changed-tests-check: deleting a test file reports all its tests" {
  git rm -q tests/a.bats
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/a.bats'
  [ "$(missing_count)" -eq 1 ]
}

@test "changed-tests-check: renaming a test file reports all tests of the old file" {
  git mv tests/a.bats tests/renamed.bats
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/a.bats'
  [ "$(missing_count)" -eq 1 ]
}

@test "changed-tests-check: non-test files are not checked" {
  printf 'changed\n' > docs/guide.txt
  commit_head
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'テストファイルなし（消える行を持つファイル: 1 件）'
  ! printf '%s\n' "$output" | grep -qx '一致' || return 1
}

@test "changed-tests-check: a non-test deletion with test additions only is still no test file" {
  printf 'changed\n' > docs/guide.txt
  printf '\n%s "c" {\n  true\n}\n' '@test' >> tests/a.bats
  commit_head
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'テストファイルなし（消える行を持つファイル: 1 件）'
}

@test "changed-tests-check: a non-test deletion with a recorded test rewrite is a match" {
  printf 'changed\n' > docs/guide.txt
  sed -i.bak 's/toBe(1)/toBe(2)/' web/login.test.ts && rm web/login.test.ts.bak
  commit_head
  printf '変えるテスト: web/login.test.ts — 期待する値が 2 になる\n' >> "$SCEN"
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '一致'
}

@test "changed-tests-check: no deleted line anywhere is a match" {
  printf 'more\n' >> docs/guide.txt
  commit_head
  check
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '一致'
}

@test "changed-tests-check: it does not read the bats or Python test syntax" {
  ! grep -qF '@test' "$SCRIPT" || return 1
  ! grep -qF 'def test_' "$SCRIPT" || return 1
  ! grep -qF '共通部分' "$SCRIPT" || return 1
}

@test "changed-tests-check: a deleted line starting with '-- ' is not read as a file header" {
  # 1 つ目のテストの中に「-- foo」の行を置いた base を作り直し、その行を消して 2 つ目のテストも変える
  awk 'NR==6{print "-- foo"} {print}' tests/a.bats > tests/a.tmp && mv tests/a.tmp tests/a.bats
  git add -A; git commit -qm base2; BASE=$(git rev-parse HEAD)
  sed -i.bak '/^-- foo$/d; s/^  true$/  false/' tests/a.bats && rm tests/a.bats.bak
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/a.bats'
}

@test "changed-tests-check: a binary attribute does not hide the rewrite" {
  printf '*.bats binary\n' > .gitattributes
  git add -A; git commit -qm attrs; BASE=$(git rev-parse HEAD)
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' tests/a.bats && rm tests/a.bats.bak
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/a.bats'
}

@test "changed-tests-check: a textconv driver does not hide the rewrite" {
  printf '*.bats diff=empty\n' > .gitattributes
  git config diff.empty.textconv true
  git add -A; git commit -qm attrs; BASE=$(git rev-parse HEAD)
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' tests/a.bats && rm tests/a.bats.bak
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/a.bats'
}

@test "changed-tests-check: a path with non-ASCII characters is read" {
  cp tests/a.bats 'tests/テスト.bats'
  git add -A; git commit -qm u; BASE=$(git rev-parse HEAD)
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' 'tests/テスト.bats' && rm 'tests/テスト.bats.bak'
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/テスト.bats'
}

@test "changed-tests-check: missing arguments exit 2" {
  run python3 "$SCRIPT" --base "$BASE"
  [ "$status" -eq 2 ]
}

@test "changed-tests-check: an unknown revision exits 2" {
  run python3 "$SCRIPT" --base "$BASE" --head deadbeefdeadbeef --scenario-file "$SCEN"
  [ "$status" -eq 2 ]
}

@test "changed-tests-check: the header comment states the scope" {
  head -40 "$SCRIPT" > "$BATS_TEST_TMPDIR/head"
  grep -q '入力' "$BATS_TEST_TMPDIR/head"
  grep -q '拾いたい誤り' "$BATS_TEST_TMPDIR/head"
  grep -q '通ることを許す' "$BATS_TEST_TMPDIR/head"
}

# --- #1987: バイナリ・非 ASCII のパス・想定外の例外・既存テストへの行の追加 ---

@test "changed-tests-check: adding a PNG does not fail the run" {
  printf '\211PNG\r\n\032\n\000\377' > web/shot.png
  commit_head
  check
  [ "$status" -eq 0 ]
}

@test "changed-tests-check: changing a binary under a test path is reported, not crashed" {
  printf '\211PNG\000\377' > tests/shot.png
  git add -A; git commit -qm png; BASE=$(git rev-parse HEAD)
  printf '\211PNG\000\376\n' > tests/shot.png
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/shot.png'
}

@test "changed-tests-check: a quoted path with non-ASCII, quote, backslash and tab is read" {
  name=$'tests/\xe8\xa9\xa6"q\\b\tt.txt'
  printf 'one\n' > "$name"
  git add -A; git commit -qm odd; BASE=$(git rev-parse HEAD)
  printf 'two\n' > "$name"
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qxF "漏れ: $name"
}

@test "changed-tests-check: an unexpected exception exits 2, not 1" {
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' tests/a.bats && rm tests/a.bats.bak
  commit_head
  printf '\377\376' > "$SCEN"
  check
  [ "$status" -eq 2 ]
  [ "$(missing_count)" -eq 0 ]
}

@test "changed-tests-check: adding a skip line inside an existing test is a rewrite" {
  awk '{ print } /"a" \{$/ { print "  skip" }' tests/a.bats > t && mv t tests/a.bats
  commit_head
  check
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: tests/a.bats'
  printf '変えるテスト: tests/a.bats — skip\n' >> "$SCEN"
  check
  [ "$status" -eq 0 ]
}

@test "changed-tests-check: adding return 0 inside a TypeScript test is a rewrite" {
  awk '{ print } /^it\(/ { print "  return 0;" }' web/login.test.ts > t && mv t web/login.test.ts
  commit_head
  check
  [ "$status" -eq 1 ]
}

@test "changed-tests-check: adding a nested test block passes" {
  printf "describe('d', () => {\n  it('a', () => {\n    ok();\n  });\n  it('c', () => {\n    ok();\n  });\n});\n" > web/d.test.ts
  git add -A; git commit -qm d; BASE=$(git rev-parse HEAD)
  awk "/it\\('c'/ { print \"  it('b', () => {\"; print \"    ok();\"; print \"  });\" } { print }" web/d.test.ts > t && mv t web/d.test.ts
  commit_head
  check
  [ "$status" -eq 0 ]
}

@test "changed-tests-check: diff settings (noprefix, interHunkContext, color, relative, algorithm, indentHeuristic, submodule) do not change the result" {
  git config diff.noprefix true
  git config diff.mnemonicPrefix true
  git config diff.interHunkContext 50
  git config color.ui always
  git config diff.relative true
  git config diff.algorithm patience
  git config diff.indentHeuristic false
  git config diff.submodule log
  git config diff.ignoreSubmodules all
  export GIT_DIFF_OPTS=--unified=3
  { printf '@test "z" {\n  true\n}\n\n'; cat tests/a.bats; printf '\n@test "c" {\n  true\n}\n'; } > t && mv t tests/a.bats
  commit_head
  check
  [ "$status" -eq 0 ]
  awk '{ print } /"a" \{$/ { print "  skip" }' tests/a.bats > t && mv t tests/a.bats
  commit_head
  check
  [ "$status" -eq 1 ]
}

@test "changed-tests-check: a path ending in a tab matches its declared line" {
  name=$'tests/x\t'
  printf 'one\n' > "$name"
  git add -A; git commit -qm tab; BASE=$(git rev-parse HEAD)
  printf 'two\n' > "$name"
  commit_head
  printf '変えるテスト: %s\n' "$name" >> "$SCEN"
  check
  [ "$status" -eq 0 ]
}
