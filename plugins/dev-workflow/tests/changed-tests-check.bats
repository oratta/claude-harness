#!/usr/bin/env bats
#
# changed-tests-check.py（issue #1977）— base にある既存のテストの書き換えを、記録先の最新の `仕様シナリオ` の
# `変えるテスト:` の行と突き合わせる。
# spec: dev-workflow-scenario-flow「既存のテストの書き換えを変えるテストの行と突き合わせる」

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/changed-tests-check.py"
  REPO="$BATS_TEST_TMPDIR/repo"
  SCEN="$BATS_TEST_TMPDIR/scenario.md"
  mkdir -p "$REPO/t"
  cd "$REPO"
  git init -q -b main .
  git config user.email t@example.com
  git config user.name t
  cat > t/a.bats <<'B'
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
  sed -i.bak 's/^TEST /@test /' t/a.bats && rm t/a.bats.bak
  cat > t/test_x.py <<'P'
import os


def helper():
    return 1


def test_a():
    assert helper() == 1


def test_b():
    x = 2
    assert x == 2
P
  git add -A
  git commit -qm base
  BASE=$(git rev-parse HEAD)
  git checkout -q -b feature
  printf '仕様シナリオ\n\n### s\n- WHEN x\n- THEN y\n' > "$SCEN"
}

commit_head() { git add -A; git commit -qm head; HEAD_SHA=$(git rev-parse HEAD); }

@test "changed-tests-check: rewriting a bats test without the line reports it and exits 1" {
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' t/a.bats && rm t/a.bats.bak
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「a」'
}

@test "changed-tests-check: the same rewrite with the line passes" {
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' t/a.bats && rm t/a.bats.bak
  commit_head
  printf '変えるテスト: t/a.bats「a」— X が 2 になる\n' >> "$SCEN"
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '一致'
}

@test "changed-tests-check: adding a test only passes" {
  printf '\n%s "c" {\n  true\n}\n' '@test' >> t/a.bats
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 0 ]
}

@test "changed-tests-check: a line outside any test is reported as the common part" {
  sed -i.bak '/^  X=1$/d' t/a.bats && rm t/a.bats.bak
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「共通部分」'
}

@test "changed-tests-check: a python test function is named by its def" {
  sed -i.bak 's/    x = 2/    x = 3/' t/test_x.py && rm t/test_x.py.bak
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: t/test_x.py「test_b」'
  ! printf '%s\n' "$output" | grep -q 'test_a' || return 1
}

@test "changed-tests-check: a python helper outside tests is the common part" {
  sed -i.bak 's/    return 1/    return 2/' t/test_x.py && rm t/test_x.py.bak
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: t/test_x.py「共通部分」'
}

@test "changed-tests-check: deleting a test file reports all its tests" {
  git rm -q t/a.bats
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「a」'
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「b」'
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「共通部分」'
}

@test "changed-tests-check: renaming a test file reports all tests of the old file" {
  git mv t/a.bats t/renamed.bats
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「a」'
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「b」'
}

@test "changed-tests-check: non-test files are not checked" {
  printf 'x\n' > t/fixture.txt
  commit_head
  printf 'y\n' > t/fixture.txt
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 0 ]
}

@test "changed-tests-check: a deleted line starting with '-- ' is not read as a file header" {
  # 1 つ目のテストの中に「-- foo」の行を置いた base を作り直し、その行を消して 2 つ目のテストも変える
  awk 'NR==6{print "-- foo"} {print}' t/a.bats > t/a.tmp && mv t/a.tmp t/a.bats
  git add -A; git commit -qm base2; BASE=$(git rev-parse HEAD)
  sed -i.bak '/^-- foo$/d; s/^  true$/  false/' t/a.bats && rm t/a.bats.bak
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「a」'
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「b」'
}

@test "changed-tests-check: a binary attribute does not hide the rewrite" {
  printf '*.bats binary\n' > .gitattributes
  git add -A; git commit -qm attrs; BASE=$(git rev-parse HEAD)
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' t/a.bats && rm t/a.bats.bak
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「a」'
}

@test "changed-tests-check: a textconv driver does not hide the rewrite" {
  printf '*.bats diff=empty\n' > .gitattributes
  git config diff.empty.textconv true
  git add -A; git commit -qm attrs; BASE=$(git rev-parse HEAD)
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' t/a.bats && rm t/a.bats.bak
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: t/a.bats「a」'
}

@test "changed-tests-check: a path with non-ASCII characters is read" {
  mkdir -p 'u'; cp t/a.bats 'u/テスト.bats'
  git add -A; git commit -qm u; BASE=$(git rev-parse HEAD)
  sed -i.bak 's/\[ "\$X" -eq 1 \]/[ "$X" -eq 2 ]/' 'u/テスト.bats' && rm 'u/テスト.bats.bak'
  commit_head
  run python3 "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --scenario-file "$SCEN"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qx '漏れ: u/テスト.bats「a」'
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
