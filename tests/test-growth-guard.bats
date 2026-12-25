#!/usr/bin/env bats
# test-growth-guard.bats — PR が手順書（.md）の文を確かめるテストか、大きすぎるテスト用データを足したら
# 落ちることを確かめる（issue #2307）
#
# 判定は scripts/test-growth-guard.sh。一時リポジトリに main と pr のブランチを作って走らせる。
# 落ちるはずの行は引用符に入れた文字列として一時リポジトリへ書くので、このファイル自身は拾われない。
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない。既存スイートと同じ制約）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  GUARD="$REPO_ROOT/scripts/test-growth-guard.sh"
  LIMIT="$(sed -n 's/^LIMIT_BYTES=\([0-9][0-9]*\)$/\1/p' "$GUARD")"
  [ -n "$LIMIT" ]
  REPO="$BATS_TEST_TMPDIR/repo"
  T=plugins/x/tests/a.bats
  P=plugins/x/tests/test_a.py
  D=plugins/x/tests/fixtures/data.json
  L=tests/large-test-data.txt
  git init -q -b main "$REPO"
  cd "$REPO"
  git config user.name t
  git config user.email t@example.invalid
  git config commit.gpgsign false
  git config core.hooksPath /dev/null
  suite "$T" 'grep -qF "old phrase" "$DOC"'
  put README.md
  save base
  git checkout -q -b pr
}

put() { # <path> [中身]
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "${2:-$1}" > "$1"
}

# suite <path> <本文の行>...: DOC に手順書のパスを入れた setup と、渡した行だけのテスト 1 件を書く
suite() {
  local path="$1"
  shift
  mkdir -p "$(dirname "$path")"
  {
    printf '%s\n' 'setup() {' '  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"' \
      '  DOC="$ROOT/skills/x/SKILL.md"' '}' '' '@test "t" {'
    printf '  %s\n' "$@"
    printf '%s\n' '}'
  } > "$path"
}

size() { # <path> <バイト数>
  mkdir -p "$(dirname "$1")"
  head -c "$2" /dev/zero | tr '\0' x > "$1"
}

save() { git add -A && git commit -q -m "$1"; }

fails_with() { # <出力にある語>...
  run "$GUARD" main pr
  [ "$status" -eq 1 ] || { echo "status=$status: $output"; return 1; }
  local want
  for want in "$@"; do
    [[ "$output" == *"$want"* ]] || { echo "無い: $want / $output"; return 1; }
  done
}

passes() {
  run "$GUARD" main pr
  [ "$status" -eq 0 ] || { echo "status=$status: $output"; return 1; }
}

# each_line <fails|passes> <行の並び>...: 1 つずつ新しいファイルに入れて判定する。改行は \n で書く
each_line() {
  local expect="$1" body bad=0
  shift
  for body in "$@"; do
    suite tests/new.bats "$(printf '%b' "$body")"
    git add -A
    git commit -q --allow-empty -m case
    run "$GUARD" main pr
    case "$expect:$status" in
      fails:1 | passes:0) ;;
      *) bad=1; printf '%s のはずが %s: %s\n%s\n' "$expect" "$status" "$body" "$output" ;;
    esac
  done
  [ "$bad" -eq 0 ]
}

@test "an added grep of a doc fails and shows the line, what to do instead and how to mark it" {
  suite tests/new.bats 'true' 'grep -qF "new phrase" "$DOC"'
  save add
  fails_with 'tests/new.bats:8: grep -qF "new phrase" "$DOC"' \
    '元のテスト' '実行' '抜き出し' 'フックなど止める仕組み' '# 文言テストではない: <理由>'
}

@test "the usual shell ways to look for a phrase in a doc fail" {
  each_line fails \
    'run grep -c "x" "$DOC"' \
    'run ! grep -qE -- "x" "$DOC"' \
    'grep -q "x" "$ROOT/skills/x/references/a.md"' \
    'grep -rq "x" "$ROOT/skills" --include="*.md"' \
    'cat "$DOC" | tr -d " " | grep -q "x"' \
    'awk "/a/{on=1; next} on" "$DOC" | grep -q "x"' \
    '[ "$(grep -c "x" "$DOC")" -eq 1 ]' \
    'if ! grep -q "x" "$DOC"; then return 1; fi' \
    'for f in "$ROOT/a.md" "$ROOT/b.md"; do\n grep -q "x" "$f"\ndone' \
    'body="$(cat "$DOC")"\n[[ "$body" == *"x"* ]]' \
    'body="$(cat "$DOC")"\n[[ "$body" != *"x"* ]] || return 1' \
    'body="$(sed -n "/a/,/b/p" "$DOC")"\nflat="$(printf "%s" "$body" | tr -d " ")"\n[[ "$flat" =~ x ]]' \
    'body="$(cat "$DOC")"\nprintf "%s" "$body" | grep -q "x"' \
    'body="$(cat "$DOC")"\ngrep -q "x" <<<"$body"' \
    'run cat "$DOC"\n[[ "$output" == *"x"* ]]' \
    'n="$(grep -n "x" "$DOC" | cut -d: -f1)"\n[ "$n" -lt 3 ]'
}

@test "lines that check behavior pass" {
  each_line passes \
    'run bash "$ROOT/scripts/a.sh" "$DOC"\n[[ "$output" == *"x.md"* ]]' \
    'out="$(bash "$ROOT/scripts/a.sh" "$DOC")"\n[[ "$out" == *"x"* ]]\nprintf "%s" "$out" | grep -q "a.md"' \
    'bash "$ROOT/scripts/a.sh" "$DOC" | grep -q "x"' \
    'grep -q "a.md" "$ROOT/scripts/a.sh"' \
    'printf "x" > "$BATS_TEST_TMPDIR/a.md"\ngrep -q "x" "$BATS_TEST_TMPDIR/a.md"' \
    'W="$(mktemp -d)"\nOUT="$W/a.md"\ngrep -q "x" "$OUT"\n[[ "$(cat "$OUT")" == *"x"* ]]' \
    'cd "$BATS_TEST_TMPDIR"\ngrep -q "x" a.md' \
    'run awk -f "$ROOT/tests/lib/lint.awk" "$DOC"\n[[ "$output" == *"x"* ]]' \
    'grep -q "x" "$ROOT/tests/fixtures/a.md"' \
    'cmd="$(awk "/a/,/b/" "$DOC")"\n[ -n "$cmd" ]\nrun bash -c "$cmd"\n[[ "$output" == *"x"* ]]' \
    'cmd="$(grep -o "gh pr .*" "$DOC")"\nrun bash -c "$cmd"\n[ "$status" -eq 0 ]' \
    '[ "$(wc -c < "$DOC")" -le 5000 ]' \
    '# grep -q "x" "$DOC"'
}

@test "Python tests that look for a phrase in a doc fail, and ones on temp files or script output pass" {
  put "$P" 'import pathlib, subprocess, tempfile, unittest
ROOT = pathlib.Path(__file__).parents[1]
DOC = ROOT / "skills" / "x" / "SKILL.md"
class A(unittest.TestCase):
    def setUp(self):
        self.text = DOC.read_text(encoding="utf-8")
    def test_a(self):
        self.assertIn("one", self.text)
        self.assertNotIn("two", self.text)
        body = open(ROOT / "README.md").read()
        assert "three" in body.lower()'
  save add
  fails_with "$P:8:" "$P:9:" "$P:11:"
  put "$P" 'import pathlib, subprocess, tempfile, unittest
class A(unittest.TestCase):
    def test_a(self):
        tmp = pathlib.Path(tempfile.mkdtemp())
        doc = tmp / "a.md"
        doc.write_text("one")
        self.assertIn("one", doc.read_text())
        out = subprocess.run(["a.sh", "a.md"], capture_output=True, text=True).stdout
        self.assertIn("a.md", out)
        assert "x" in {"x": 1}'
  save edit
  passes
}

@test "a mark with a reason passes and is listed, and a mark without one fails" {
  # 理由にスクリプトの名前があっても、行が一覧から消えない
  suite tests/new.bats 'grep -q "x" "$DOC"  # 文言テストではない: foo.sh の定数と照合' \
    '# 文言テストではない: 値の一致' 'grep -q "y" "$DOC"'
  save add
  passes
  [[ "$output" == *'tests/new.bats:7: '*'理由: foo.sh の定数と照合'* ]] || return 1
  [[ "$output" == *'tests/new.bats:9: '*'値の一致'* ]] || return 1
  suite tests/new.bats 'grep -q "x" "$DOC"  # 文言テストではない:'
  save empty
  fails_with 'tests/new.bats:7:' '理由'
  suite tests/new.bats '# 文言テストではない:  ' 'grep -q "x" "$DOC"'
  save empty-above
  fails_with 'tests/new.bats:8:' '理由'
}

@test "moving a line, with or without its file or a new indent, and deleting one pass" {
  git config diff.renames true
  git mv "$T" plugins/x/tests/b.bats
  save rename
  passes
  suite "$T" 'true'
  suite tests/other.bats 'if true; then' '  grep -qF "old phrase" "$DOC"' 'fi'
  git rm -q --cached plugins/x/tests/b.bats
  rm plugins/x/tests/b.bats
  save move
  passes
  suite tests/other.bats 'true'
  save delete
  passes
}

@test "one moved line does not cover two added copies" {
  suite "$T" 'true'
  suite tests/other.bats 'grep -qF "old phrase" "$DOC"' 'grep -qF "old phrase" "$DOC"'
  save copy
  fails_with 'old phrase'
  [ "$(printf '%s\n' "$output" | grep -cF 'tests/other.bats:')" -eq 1 ]
}

@test "an addition only on the base side passes, before and after the branch takes it in" {
  put work.txt
  save work
  git checkout -q main
  suite tests/from-main.bats 'grep -q "x" "$DOC"'
  size "$D" "$((LIMIT + 1))"
  save main-adds
  git checkout -q pr
  passes
  git merge -q --no-edit main
  [ -f tests/from-main.bats ]
  passes
}

@test "test data over the limit fails when added or grown past it, and shows sizes and what to do" {
  size "$D" "$((LIMIT + 1))"
  save add
  fails_with "$D" "$((LIMIT + 1))" "$LIMIT" '判定が読む分だけ' "$L"
  git checkout -q main
  size "$D" "$LIMIT"
  save main-adds
  git checkout -q -b grow
  size "$D" "$((LIMIT + 2))"
  save grow
  run "$GUARD" main grow
  [ "$status" -eq 1 ]
  [[ "$output" == *"$LIMIT"*"$((LIMIT + 2))"* ]] || return 1
}

@test "data already over the limit fails only when it grows" {
  git checkout -q main
  size "$D" "$((LIMIT + 10))"
  save main-big
  git checkout -q -b big
  put work.txt
  save untouched
  run "$GUARD" main big
  [ "$status" -eq 0 ]
  mkdir -p tests
  git mv "$D" tests/moved.json
  save move
  run "$GUARD" main big
  [ "$status" -eq 0 ]
  size tests/second.json "$((LIMIT + 10))"
  save copy
  run "$GUARD" main big
  [ "$status" -eq 1 ]
  git rm -q tests/second.json tests/moved.json
  size "$D" "$((LIMIT + 9))"
  save shrink
  run "$GUARD" main big
  [ "$status" -eq 0 ]
  size "$D" "$((LIMIT + 11))"
  save grow
  run "$GUARD" main big
  [ "$status" -eq 1 ]
  git rm -q "$D"
  save delete
  run "$GUARD" main big
  [ "$status" -eq 0 ]
}

@test "data at the limit, big test code and big files outside tests pass" {
  size "$D" "$LIMIT"
  size tests/big.bats "$((LIMIT + 1))"
  size docs/big.json "$((LIMIT + 1))"
  save add
  passes
}

@test "listed data passes up to its own size with a reason, and fails without one or beyond it" {
  size "$D" "$((LIMIT + 5))"
  put "$L" "# 説明

$D $((LIMIT + 5)) 実物の応答の全体を読む"
  save listed
  passes
  [[ "$output" == *"$D"*'実物の応答の全体を読む'* ]] || return 1
  put "$L" "$D $((LIMIT + 4)) 実物の応答の全体を読む"
  save too-small
  fails_with "$D"
  put "$L" "$D $((LIMIT + 5))"
  save no-reason
  fails_with "$D" '理由'
  # 空白を含むパスはタブで区切って書く
  git rm -q "$D"
  D='plugins/x/tests/fixtures/my data.json'
  size "$D" "$((LIMIT + 5))"
  put "$L" "$(printf '%s\t%s\t%s' "$D" "$((LIMIT + 5))" '実物の 応答を読む')"
  save spaced
  passes
  [[ "$output" == *"$D"*'理由: 実物の 応答を読む'* ]] || return 1
  put "$L" "$(printf '%s\t%s\t%s' "$D" "$((LIMIT + 4))" '実物の 応答を読む')"
  save spaced-too-small
  fails_with "$D" "許す大きさ $((LIMIT + 4))"
}

@test "commits or a list that cannot be read exit 2 instead of passing" {
  run "$GUARD"
  [ "$status" -eq 2 ]
  run "$GUARD" no-such-ref pr
  [ "$status" -eq 2 ]
  run "$GUARD" main no-such-ref
  [ "$status" -eq 2 ]
  run "$GUARD" main ''
  [ "$status" -eq 2 ]
  put "$L" "$D many 理由"
  save bad-list
  run "$GUARD" main pr
  [ "$status" -eq 2 ]
  [[ "$output" == *"$L:1"* ]] || return 1
}

# CI の checkout と同じ形（取り込み先と PR を合わせたマージコミットを浅く取る）を file:// の clone で作る。
@test "on a shallow checkout of the PR merge commit, depth 2 judges and depth 1 exits 2" {
  suite tests/new.bats 'grep -q "x" "$DOC"'
  save add
  git checkout -q main
  suite tests/from-main.bats 'grep -q "y" "$DOC"'
  save main-adds
  git checkout -q -b merge-ref
  git merge -q --no-ff --no-edit pr
  git clone -q --depth 2 --branch merge-ref "file://$REPO" "$BATS_TEST_TMPDIR/d2"
  git clone -q --depth 1 --branch merge-ref "file://$REPO" "$BATS_TEST_TMPDIR/d1"
  cd "$BATS_TEST_TMPDIR/d2"
  run "$GUARD" HEAD^1 HEAD
  [ "$status" -eq 1 ]
  [[ "$output" == *"tests/new.bats:7:"* ]] || return 1
  [[ "$output" != *"from-main"* ]] || return 1
  cd "$BATS_TEST_TMPDIR/d1"
  run "$GUARD" HEAD^1 HEAD
  [ "$status" -eq 2 ]
}

@test "--all lists every matching line in the tracked tests without failing" {
  suite tests/new.bats 'grep -q "x" "$DOC"  # 文言テストではない: 表の形を読む'
  save add
  run "$GUARD" --all
  [ "$status" -eq 0 ]
  [[ "$output" == *"$T:7: "*'old phrase'* ]] || return 1
  [[ "$output" == *'tests/new.bats:7: '* ]] || return 1
}

@test "ci.yml runs the guard on pull requests in the required shellcheck job with the parents fetched" {
  local job
  job="$(awk '/^  lint:/{on=1; print; next} on && /^  [^ #]/{exit} on' "$REPO_ROOT/.github/workflows/ci.yml")"
  [[ "$job" == *"name: shellcheck"* ]] || return 1
  [[ "$job" == *"fetch-depth: 2"* ]] || return 1
  printf '%s\n' "$job" | grep -A1 -F "if: github.event_name == 'pull_request'" \
    | grep -qF 'run: scripts/test-growth-guard.sh HEAD^1 HEAD'
}
