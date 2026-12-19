#!/usr/bin/env bats
#
# spec-setup.sh（issue #2000）— 目次 specs/index.md の無いリポジトリに、追跡されたファイルの構成から 2 段の目次を作る。
# --name は入口のファイルから分野の接頭辞と分野の行を出す（機能の名前は作業役が目次を読んで決める）。

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/spec-setup.sh"
  LINT="${PLUGIN_DIR}/scripts/spec-sheets-lint.sh"
  REF="$PLUGIN_DIR/skills/develop/references"
  ROOT="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$ROOT"
  git -C "$ROOT" init -q
}

# <根> <パス>...: ファイルを作って追跡に足す（引数の順に足す）
track() {
  local root="$1"; shift
  local f
  for f in "$@"; do
    mkdir -p "$(dirname "$root/$f")"
    printf 'x %s\n' "$f" > "$root/$f"
    git -C "$root" add -- "$f"
  done
}

areas() { grep -E '^- ' "$ROOT/specs/index.md"; }

@test "spec-setup: script exists and is executable" {
  [ -x "$SCRIPT" ]
}

@test "spec-setup: a multi-package repository gets one area per package" {
  track "$ROOT" plugins/b/.claude-plugin/plugin.json plugins/a/package.json plugins/a/src/x.js \
    tests/x.bats docs/y.md .github/workflows/ci.yml
  run "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
  [ "$(areas)" = "$(printf -- '- a — plugins/a/\n- b — plugins/b/')" ]
  [ "$(grep -c '^  - 仕様書はまだない$' "$ROOT/specs/index.md")" -eq 2 ]
  [ "$(head -1 "$ROOT/specs/index.md")" = '# 仕様の目次' ]
}

@test "spec-setup: a repository without packages gets one area per top-level source directory" {
  track "$ROOT" src/x.py lib/y.sh test/t.bats tests/u.bats docs/d.md config/c.yml .github/w.yml README.md
  run "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
  [ "$(areas)" = "$(printf -- '- lib — lib/\n- src — src/')" ]
}

@test "spec-setup: test, doc and config directories never become areas (case-insensitive)" {
  track "$ROOT" Tests/a.bats Docs/b.md Config/c.yml e2e/d.js __tests__/e.js documentation/f.md openspec/g.md \
    conf/h node_modules/i vendor/j dist/k build/l target/m out/n coverage/o specs/p.md spec/q.rb app/main.go
  run "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
  [ "$(areas)" = '- app — app/' ]
}

@test "spec-setup: top-level directories without any source file are not areas (#2057)" {
  track "$ROOT" package.json src/a.ts public/logo.png public/favicon.ico _longruns/notes.md scripts/build.mjs
  run "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
  [ "$(areas)" = "$(printf -- '- scripts — scripts/\n- src — src/')" ]
}

@test "spec-setup: a source file in a nested directory makes the top-level directory an area (#2057)" {
  track "$ROOT" app/deep/er/x.py assets/a.svg
  "$SCRIPT" "$ROOT"
  [ "$(areas)" = '- app — app/' ]
}

@test "spec-setup: source files under nested test or doc directories do not make an area (#2057)" {
  track "$ROOT" notes/docs/examples/guide.py verification/tests/t.py src/a.py
  "$SCRIPT" "$ROOT"
  [ "$(areas)" = '- src — src/' ]
}

@test "spec-setup: existing files are left as they are and not pointed to" {
  track "$ROOT" openspec/specs/foo/spec.md specs/api.md docs/spec.md src/a.py
  ( cd "$ROOT" && shasum openspec/specs/foo/spec.md specs/api.md docs/spec.md src/a.py ) > "$BATS_TEST_TMPDIR/before"
  run "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
  ( cd "$ROOT" && shasum openspec/specs/foo/spec.md specs/api.md docs/spec.md src/a.py ) > "$BATS_TEST_TMPDIR/after"
  cmp "$BATS_TEST_TMPDIR/before" "$BATS_TEST_TMPDIR/after"
  ! grep -q 'api.md\|spec.md' "$ROOT/specs/index.md" || return 1
  [ "$(git -C "$ROOT" status --porcelain | grep -v '^A ')" = '?? specs/index.md' ]
}

@test "spec-setup: an existing index is not changed" {
  track "$ROOT" src/a.py
  mkdir -p "$ROOT/specs"; printf '# 手書きの目次\n' > "$ROOT/specs/index.md"
  run "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
  [ "$(cat "$ROOT/specs/index.md")" = '# 手書きの目次' ]
}

@test "spec-setup: the same files give the same index byte for byte" {
  ROOT2="$BATS_TEST_TMPDIR/repo2"; mkdir -p "$ROOT2"; git -C "$ROOT2" init -q
  track "$ROOT" packages/zeta/package.json packages/alpha/pyproject.toml packages/alpha/a.py tools/t.sh
  track "$ROOT2" tools/t.sh packages/alpha/a.py packages/alpha/pyproject.toml packages/zeta/package.json
  "$SCRIPT" "$ROOT"
  "$SCRIPT" "$ROOT2"
  cmp "$ROOT/specs/index.md" "$ROOT2/specs/index.md"
}

@test "spec-setup: untracked files do not change the areas" {
  track "$ROOT" src/a.py
  mkdir -p "$ROOT/extra"; printf 'x\n' > "$ROOT/extra/b.py"
  "$SCRIPT" "$ROOT"
  [ "$(areas)" = '- src — src/' ]
}

@test "spec-setup: packages with the same name are named by their path" {
  track "$ROOT" apps/web/package.json apps/api/package.json packages/web/package.json packages/ui/package.json
  "$SCRIPT" "$ROOT"
  [ "$(areas)" = "$(printf -- '- api — apps/api/\n- apps-web — apps/web/\n- packages-web — packages/web/\n- ui — packages/ui/')" ]
}

@test "spec-setup: outside a git repository it exits 1" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR/nogit"
  [ "$status" -eq 1 ]
}

@test "spec-setup: a repository with no area gets the heading only and the lint passes" {
  track "$ROOT" README.md specs/api.md
  run "$SCRIPT" "$ROOT"
  [ "$status" -eq 0 ]
  [ "$(head -1 "$ROOT/specs/index.md")" = '# 仕様の目次' ]
  ! grep -qE '^- ' "$ROOT/specs/index.md" || return 1
  run bash "$LINT" "$ROOT"
  [ "$status" -eq 0 ]
}

@test "spec-setup: --name gives the sheet and the area line, then the lint passes after adding them" {
  track "$ROOT" README.md specs/api.md
  "$SCRIPT" "$ROOT"
  track "$ROOT" src/a.py
  run "$SCRIPT" --name src/a.py "$ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'PREFIX=specs/src-\nAREA=- src — src/')" ]
  mkdir -p "$ROOT/t"
  printf '%s "a holds" {\n  true\n}\n' '@test' > "$ROOT/t/a.bats"
  printf -- '- src — src/\n  - [src の a](src-a.md)\n' >> "$ROOT/specs/index.md"
  printf '# a\n\n## 目的\n\nx\n\n## 壊してはいけない決まり\n\n- 決まり。テスト: t/a.bats「a holds」\n\n## 守らないもの\n\n- なし\n\n## 入口\n\n- src/a.py\n' > "$ROOT/specs/src-a.md"
  run bash "$LINT" "$ROOT"
  [ "$status" -eq 0 ]
}

@test "spec-setup: --name does not name the feature from the entry file name" {
  track "$ROOT" app/billing/page.tsx app/settings/page.tsx
  "$SCRIPT" "$ROOT"
  run "$SCRIPT" --name app/billing/page.tsx "$ROOT"
  [ "$status" -eq 0 ]
  billing="$output"
  run "$SCRIPT" --name ./app/settings/page.tsx "$ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "$billing" ]
  [ "$output" = "$(printf 'PREFIX=specs/app-\nAREA=- app — app/')" ]
  ! printf '%s\n' "$output" | grep -q 'page' || return 1
}

@test "spec-setup: --name outside every area prints nothing and exits 1" {
  track "$ROOT" src/a.py docs/d.md
  run "$SCRIPT" --name docs/d.md "$ROOT"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "spec-setup: the header comment states the scope in four points" {
  head -40 "$SCRIPT" > "$BATS_TEST_TMPDIR/head"
  grep -q '想定する入力' "$BATS_TEST_TMPDIR/head"
  grep -q '拾いたい誤り' "$BATS_TEST_TMPDIR/head"
  grep -q '通ることを許す' "$BATS_TEST_TMPDIR/head"
  grep -q '塞ぎ切ることを完了条件にしない' "$BATS_TEST_TMPDIR/head"
}

# --- 作業役の手順書 ---

@test "spec-setup: worker/spec.md runs the setup before posting when the setup is needed" {
  f="$REF/roles/worker/spec.md"
  grep -qF 'spec-setup.sh' "$f"
  grep -qF '目次 `specs/index.md` があれば何もしない' "$f"
  grep -qF '判断を投稿する前に' "$f"
}

@test "spec-setup: worker/finish.md names the sheet with --name and adds it under the area" {
  f="$REF/roles/worker/finish.md"
  grep -qF 'spec-setup.sh --name' "$f"
  grep -qF '仕様書はまだない' "$f"
  grep -qF 'git add' "$f"
  grep -qF 'バイト順' "$f"
  grep -qF '目次を読み' "$f"
  grep -qF '`PREFIX=`' "$f"
  grep -qF '機能の意味' "$f"
  ! grep -qF 'SHEET=' "$f" || return 1
}

@test "spec-setup: worker/spec.md points to finish.md for the sheet path of a rule to add" {
  t=$(awk '/^## 仕様化する場合/{f=1} f' "$REF/roles/worker/spec.md")
  printf '%s\n' "$t" | grep -qF '紙のパスは'
  printf '%s\n' "$t" | grep -qF '`worker/finish.md`'
}

@test "spec-setup: the index text says the worker names the sheet" {
  track "$ROOT" src/a.py
  "$SCRIPT" "$ROOT"
  ! grep -qF 'spec-setup.sh --name <入口のファイル>` が' "$ROOT/specs/index.md" || return 1
  grep -qF '作業役が目次を読んで' "$ROOT/specs/index.md"
  sed -n 3p "$PLUGIN_DIR/../../specs/index.md" | grep -qF '作業役が目次を読んで'
}

@test "spec-setup: spec-decision.md says a repository without the index is set up first" {
  f="$REF/spec-decision.md"
  grep -qF 'spec-setup.sh' "$f"
  grep -qF '目次（`specs/index.md`）' "$f"
  grep -qF '目次があれば何もしない' "$f"
}
