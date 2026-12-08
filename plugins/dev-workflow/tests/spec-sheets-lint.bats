#!/usr/bin/env bats
#
# spec-sheets-lint.sh（issue #1977）— 地図 specs/index.md と領域ごとの紙 specs/<領域>.md の形を確かめる。
# spec: dev-workflow-scenario-flow「地図と紙の形を lint で確かめる」「地図と紙の lint の守備範囲」

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REPO_ROOT="$(cd "$PLUGIN_DIR/../.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/spec-sheets-lint.sh"
  ROOT="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$ROOT/specs" "$ROOT/t"
  # bats は本文の @test の行を書き換えるので、printf の引数で書く
  printf '%s "a rule holds" {\n  true\n}\n' '@test' > "$ROOT/t/a.bats"
  printf 'def test_py_rule():\n    assert True\n' > "$ROOT/t/test_a.py"
  printf '# 地図\n\n- [領域](area.md) — plugins/x/SKILL.md\n' > "$ROOT/specs/index.md"
}

sheet() {
  {
    printf '# 領域\n\n## 目的\n\nx\n\n## 壊してはいけない決まり\n\n'
    printf '%s\n' "$@"
    printf '\n## 守らないもの\n\n- なし\n\n## 入口\n\n- plugins/x/SKILL.md\n'
  } > "$ROOT/specs/area.md"
}

@test "spec-sheets-lint: a well-formed map and sheet pass" {
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」' '- 決まり 2。テスト: t/test_a.py「test_py_rule」'
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
}

@test "spec-sheets-lint: a sheet over 200 lines fails" {
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」'
  for _ in $(seq 1 200); do printf 'x\n' >> "$ROOT/specs/area.md"; done
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'specs/area.md'
  printf '%s\n' "$output" | grep -q '200 行'
}

@test "spec-sheets-lint: a map over 200 lines fails" {
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」'
  for _ in $(seq 1 200); do printf '\n' >> "$ROOT/specs/index.md"; done
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'specs/index.md'
}

@test "spec-sheets-lint: a rule pointing at a missing test name fails" {
  sheet '- 決まり 1。テスト: t/a.bats「no such test」'
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'no such test'
}

@test "spec-sheets-lint: a rule pointing at a missing file fails" {
  sheet '- 決まり 1。テスト: t/none.bats「a rule holds」'
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 't/none.bats'
}

@test "spec-sheets-lint: a rule pointing at any file type fails when the name is not in the file" {
  printf 'x\n' > "$ROOT/t/a.txt"
  sheet '- 決まり 1。テスト: t/a.txt「no such name」'
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'no such name'
}

@test "spec-sheets-lint: TypeScript and Go tests pass when the name is in the file" {
  printf "it('logs in', () => {\n  expect(1).toBe(1);\n});\n" > "$ROOT/t/login.test.ts"
  printf 'package t\n\nfunc TestX(t *testing.T) {\n}\n' > "$ROOT/t/x_test.go"
  sheet '- 決まり 1。テスト: t/login.test.ts「logs in」 テスト: t/x_test.go「TestX」'
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
}

@test "spec-sheets-lint: TypeScript and Go tests fail when the name is not in the file" {
  printf "it('logs in', () => {\n  expect(1).toBe(1);\n});\n" > "$ROOT/t/login.test.ts"
  printf 'package t\n\nfunc TestX(t *testing.T) {\n}\n' > "$ROOT/t/x_test.go"
  sheet '- 決まり 1。テスト: t/login.test.ts「logs out」' '- 決まり 2。テスト: t/x_test.go「TestY」'
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'logs out'
  printf '%s\n' "$output" | grep -q 'TestY'
}

@test "spec-sheets-lint: a rule without a test reference fails" {
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」' '- テストの無い決まり'
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'テストの無い決まり'
}

@test "spec-sheets-lint: a sheet the map does not point to fails" {
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」'
  cp "$ROOT/specs/area.md" "$ROOT/specs/other.md"
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'specs/other.md'
}

@test "spec-sheets-lint: a sheet the map points to but missing fails" {
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」'
  printf -- '- [別](gone.md) — x\n' >> "$ROOT/specs/index.md"
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'gone.md'
}

@test "spec-sheets-lint: a sheet missing one of the four sections fails" {
  printf '# 領域\n\n## 目的\n\n## 壊してはいけない決まり\n\n- 決まり。テスト: t/a.bats「a rule holds」\n\n## 入口\n' > "$ROOT/specs/area.md"
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q '守らないもの'
}

@test "spec-sheets-lint: a repository without the map is skipped" {
  rm "$ROOT/specs/index.md"
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -q '地図なし（検査を飛ばした）'
}

@test "spec-sheets-lint: lint.sh runs it without a filter and reflects its failure" {
  grep -q 'spec-sheets-lint.sh' "$REPO_ROOT/scripts/lint.sh"
  grep -q 'src=' "$REPO_ROOT/scripts/lint.sh"
  grep -qE '\[ "\$src" -eq 0 \]' "$REPO_ROOT/scripts/lint.sh"
}

@test "spec-sheets-lint: the header comment states the scope in four points" {
  head -30 "$SCRIPT" > "$BATS_TEST_TMPDIR/head"
  grep -q '入力' "$BATS_TEST_TMPDIR/head"
  grep -q '拾いたい誤り' "$BATS_TEST_TMPDIR/head"
  grep -q '通ることを許す' "$BATS_TEST_TMPDIR/head"
  grep -q '塞ぎ切ることを完了条件にしない' "$BATS_TEST_TMPDIR/head"
}

# --- 2 段の目次（issue #2000）---

# 2 段の目次: 1 行目が # 仕様の目次 ちょうど
index2() { printf '# 仕様の目次\n\n説明。\n\n' > "$ROOT/specs/index.md"; printf '%s\n' "$@" >> "$ROOT/specs/index.md"; }

@test "spec-sheets-lint: a two-level index with sheets and a no-sheet line passes" {
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」'
  mv "$ROOT/specs/area.md" "$ROOT/specs/x-area.md"
  index2 '- x — plugins/x/' '  - [領域](x-area.md)' '- y — plugins/y/' '  - 仕様書はまだない'
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
}

@test "spec-sheets-lint: a two-level index ignores hand-written sheets not named after an area" {
  index2 '- x — plugins/x/' '  - 仕様書はまだない'
  printf '# 手書き\n' > "$ROOT/specs/notes.md"
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
}

@test "spec-sheets-lint: a two-level index without areas passes with hand-written sheets" {
  index2
  printf '# 手書き\n' > "$ROOT/specs/api.md"
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
}

@test "spec-sheets-lint: a two-level index still checks unpointed sheets named after an area" {
  index2 '- x — plugins/x/' '  - 仕様書はまだない'
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」'
  mv "$ROOT/specs/area.md" "$ROOT/specs/x-area.md"
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'specs/x-area.md'
}

@test "spec-sheets-lint: two sheets with the same entry file fail" {
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」'
  cp "$ROOT/specs/area.md" "$ROOT/specs/other.md"
  printf -- '- [別](other.md) — plugins/x/SKILL.md\n' >> "$ROOT/specs/index.md"
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -F 'plugins/x/SKILL.md' | grep -F 'specs/area.md' | grep -qF 'specs/other.md'
}

@test "spec-sheets-lint: an entry line is compared by its path before a note" {
  sheet '- 決まり 1。テスト: t/a.bats「a rule holds」'
  sed 's|^- plugins/x/SKILL.md$|- plugins/x/SKILL.md（Step B）|' "$ROOT/specs/area.md" > "$ROOT/specs/other.md"
  printf -- '- [別](other.md) — plugins/x/SKILL.md\n' >> "$ROOT/specs/index.md"
  run bash "$SCRIPT" "$ROOT"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -qF '同じ入口のファイル'
}

@test "spec-sheets-lint: the harness index is two-level and CLAUDE.md and AGENTS.md point to it" {
  head -1 "$REPO_ROOT/specs/index.md" | grep -qx '# 仕様の目次'
  run bash "$SCRIPT" "$REPO_ROOT"
  [ "$status" -eq 0 ]
  local line='仕様（壊してはいけない決まりとそれを確かめるテスト）は `specs/index.md`（目次）からたどる。'
  grep -qxF "$line" "$REPO_ROOT/CLAUDE.md"
  grep -qxF "$line" "$REPO_ROOT/AGENTS.md"
}
