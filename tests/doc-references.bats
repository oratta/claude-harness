#!/usr/bin/env bats
# doc-references.bats — 手順書に書かれた参照先が実在することを確かめる汎用のテスト（issue #2075）
#
# 手順書の文があることを grep で確かめるテストの代わりに、手順書どうしの参照が切れていない
# ことだけを機械的に確かめる。文の中身は固定しないので、文を削る PR はこのテストに止められない
# （参照先のファイルや #op- の見出しを消したときだけ落ちる）。
#
# 対象の文書: git が追う .md のうち
#   - plugins/<プラグイン>/ の下（changes/・CHANGELOG.md・evals/ の下を除く。過去の記録とお題）
#   - rules/*.md
#   - CLAUDE.md
# 対象の参照: コードフェンスの外の Markdown リンク `[…](<参照先>)` のうち、スキーム付き
# （https: 等）を除いたもの。
#   - パスのあるリンクは、リンク元のファイルのあるディレクトリから解決して実在すること
#   - `#op-<名前>` が付いたリンクは、解決先のファイルに `<a id="op-<名前>"></a>` があること
#   - パスが無く `#op-<名前>` だけのリンクは、リンク元のファイルの中にその見出しがあること
#   - `#op-` 以外のアンカーは確かめない（パスが無くそれだけのリンクは対象外）
#
# 守備範囲: 拾うのは上の対象の文書の Markdown リンクのパスと #op- のアンカーの参照切れだけ。
# バッククォートで書いたパス（解決の起点が決まらない）、#op- 以外のアンカー、対象外の文書
# （docs/・specs/・openspec/・変更の記録）の参照切れは通る。それらまで塞ぎ切ることは、
# このテストの完了条件にしない。
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  COPY="$BATS_TEST_TMPDIR/copy"
}

# check_doc_refs <根> — 根の下の手順書の参照先を確かめる。参照切れは 1 件 1 行で
# 「<リンク元のパス>: <リンクの中身>（理由）」を出し、1 件でもあれば exit 1。
# 根が git の作業ツリーなら git ls-files で文書を選び、そうでなければ（一時コピー）
# 根の下を歩いて選ぶ。
check_doc_refs() {
  python3 -B - "$1" <<'PY'
import os, re, subprocess, sys
from urllib.parse import unquote

root = os.path.abspath(sys.argv[1])

def listed_files():
    if os.path.exists(os.path.join(root, '.git')):
        out = subprocess.run(['git', '-C', root, 'ls-files', '-z', '--', '*.md'],
                             capture_output=True, check=True).stdout.decode('utf-8')
        return [p for p in out.split('\0') if p]
    found = []
    for d, dirs, files in os.walk(root):
        dirs[:] = [x for x in dirs if x != '.git']
        for f in files:
            if f.endswith('.md'):
                found.append(os.path.relpath(os.path.join(d, f), root))
    return found

def in_scope(rel):
    parts = rel.split('/')
    if rel == 'CLAUDE.md':
        return True
    if len(parts) == 2 and parts[0] == 'rules':
        return True
    if len(parts) >= 3 and parts[0] == 'plugins':
        if parts[2] in ('changes', 'evals') or parts[2] == 'CHANGELOG.md':
            return False
        return True
    return False

LINK = re.compile(r'\]\(([^)\s]+)\)')
SCHEME = re.compile(r'^[A-Za-z][A-Za-z0-9+.-]*:')
FENCE = re.compile(r'^\s*(```|~~~)')

def anchors_of(path, cache={}):
    if path not in cache:
        try:
            with open(path, encoding='utf-8') as fh:
                cache[path] = set(re.findall(r'<a id="(op-[^"]+)"></a>', fh.read()))
        except (OSError, UnicodeDecodeError):
            cache[path] = set()
    return cache[path]

bad = 0
for rel in sorted(listed_files()):
    if not in_scope(rel):
        continue
    src = os.path.join(root, rel)
    if not os.path.isfile(src):
        continue
    in_fence = False
    with open(src, encoding='utf-8') as fh:
        lines = fh.read().split('\n')
    for no, line in enumerate(lines, 1):
        if FENCE.match(line):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        for m in LINK.finditer(line):
            target = m.group(1)
            if SCHEME.match(target):
                continue
            path, _, anchor = target.partition('#')
            if path:
                resolved = os.path.normpath(os.path.join(os.path.dirname(src), unquote(path)))
                if not os.path.exists(resolved):
                    print(f'{rel}:{no}: {target}（参照先のパスが無い）')
                    bad += 1
                    continue
            else:
                if not anchor.startswith('op-'):
                    continue
                resolved = src
            if anchor.startswith('op-'):
                if not os.path.isfile(resolved) or anchor not in anchors_of(resolved):
                    print(f'{rel}:{no}: {target}（<a id="{anchor}"></a> が無い）')
                    bad += 1
sys.exit(1 if bad else 0)
PY
}

# make_copy — 作業ツリーの git が追うファイルを一時コピーに書き出す（作業ツリーは書き換えない）。
make_copy() {
  mkdir -p "$COPY"
  (cd "$REPO_ROOT" && git ls-files -z | tar --null -T - -cf -) | tar -xf - -C "$COPY"
}

# replace_in <ファイル> <前> <後> — 一時コピーの中の 1 か所目だけを書き換える。前が無ければ失敗する。
replace_in() {
  python3 -B - "$1" "$2" "$3" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p, encoding='utf-8').read()
if old not in s:
    sys.exit(f'not found in {p}: {old}')
open(p, 'w', encoding='utf-8').write(s.replace(old, new, 1))
PY
}

@test "every link path and op anchor in the procedure docs resolves" {
  run check_doc_refs "$REPO_ROOT"
  echo "$output"
  [ "$status" -eq 0 ] || return 1
  [ -z "$output" ] || return 1
}

@test "the check walks a plain directory copy and passes on an untouched copy" {
  make_copy
  [ ! -e "$COPY/.git" ] || return 1
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 0 ] || return 1
}

@test "a link to a missing path fails with the file and the link" {
  local f="plugins/dev-workflow/skills/develop/references/roles/worker/common.md"
  make_copy
  replace_in "$COPY/$f" '](../../../../../references/develop-operations.md#op-role-start)' \
    '](../../../../../references/no-such-file.md#op-role-start)'
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$f:"*"no-such-file.md#op-role-start"*) ;; *) return 1 ;; esac
}

@test "a link to a missing op anchor in another file fails" {
  local f="plugins/dev-workflow/skills/develop/references/roles/worker/common.md"
  make_copy
  replace_in "$COPY/$f" 'develop-operations.md#op-role-start)' 'develop-operations.md#op-role-start-missing)'
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$f:"*"#op-role-start-missing"*) ;; *) return 1 ;; esac
}

@test "a same-file op anchor link without its anchor fails" {
  local f="plugins/dev-workflow/references/develop-providers/claude.md"
  make_copy
  grep -q '](#op-context-refresh)' "$COPY/$f"
  replace_in "$COPY/$f" '<a id="op-context-refresh"></a>' ''
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$f:"*"#op-context-refresh"*) ;; *) return 1 ;; esac
}

@test "a same-file op anchor link to a misspelled name fails" {
  local f="plugins/dev-workflow/references/develop-providers/claude.md"
  make_copy
  replace_in "$COPY/$f" '](#op-context-refresh)' '](#op-context-refresh-missing)'
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$f:"*"#op-context-refresh-missing"*) ;; *) return 1 ;; esac
}

@test "stale links in change records and openspec changes do not fail" {
  make_copy
  mkdir -p "$COPY/plugins/dev-workflow/changes" "$COPY/openspec/changes/archive/x"
  printf '[old](../references/removed-long-ago.md)\n' > "$COPY/plugins/dev-workflow/changes/99999.md"
  printf '[old](../../removed-long-ago.md)\n' > "$COPY/openspec/changes/archive/x/note.md"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 0 ] || return 1
}

@test "links inside code fences, URLs and non-op anchors are not checked" {
  local f="plugins/dev-workflow/references/zz-doc-references-fixture.md"
  make_copy
  printf '%s\n' '```' '[x](missing-in-fence.md)' '```' \
    '[y](https://example.com/missing.md)' '[z](#some-heading)' > "$COPY/$f"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 0 ] || return 1
}
