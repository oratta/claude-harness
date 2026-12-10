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
# 対象の参照: コードフェンスとインラインコードの外の Markdown のインラインリンク
# `[…](<参照先> "タイトル")` の行き先のうち、スキーム付き（https: 等）を除いたもの。
# 行き先は `<…>` で囲んだ形、バックスラッシュのエスケープ、対応の取れた丸括弧、任意の
# タイトルを読み分けて取り出す。コードフェンスは開いたときの文字（` か ~）と本数を覚え、
# 同じ文字で開き以上の本数だけの行で閉じる。参照リンク（`[…][…]` と定義）は見ない。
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

SCHEME = re.compile(r'^[A-Za-z][A-Za-z0-9+.-]*:')
FENCE_OPEN = re.compile(r'^ {0,3}(`{3,}|~{3,})(.*)$')
PUNCT = set('!"#$%&\'()*+,-./:;<=>?@[\\]^_`{|}~')

def fence_open(line):
    # 開きのフェンスなら (文字, 本数)、そうでなければ None。` のフェンスの情報文字列に ` は置けない
    m = FENCE_OPEN.match(line)
    if not m:
        return None
    run, rest = m.group(1), m.group(2)
    if run[0] == '`' and '`' in rest:
        return None
    return run[0], len(run)

def fence_closes(line, fence):
    ch, n = fence
    m = re.match(r'^ {0,3}(' + re.escape(ch) + r'{' + str(n) + r',})[ \t]*$', line)
    return m is not None

def backtick_run(line, i):
    j = i
    while j < len(line) and line[j] == '`':
        j += 1
    return j - i

def parse_destination(line, i):
    # line[i] は `](` の `(` の次。リンクとして読めたら (行き先, 閉じ括弧の次の位置)、読めなければ None
    n = len(line)
    while i < n and line[i] in ' \t':
        i += 1
    dest = []
    if i < n and line[i] == '<':
        i += 1
        while i < n and line[i] != '>':
            c = line[i]
            if c == '<':
                return None
            if c == '\\' and i + 1 < n and line[i + 1] in PUNCT:
                dest.append(line[i + 1]); i += 2; continue
            dest.append(c); i += 1
        if i >= n:
            return None
        i += 1
    else:
        depth = 0
        while i < n:
            c = line[i]
            if c == '\\' and i + 1 < n and line[i + 1] in PUNCT:
                dest.append(line[i + 1]); i += 2; continue
            if c in ' \t' or ord(c) < 0x20:
                break
            if c == '(':
                depth += 1
            elif c == ')':
                if depth == 0:
                    break
                depth -= 1
            dest.append(c); i += 1
        if depth != 0:
            return None
    j = i
    while j < n and line[j] in ' \t':
        j += 1
    if j < n and line[j] != ')' and j > i:
        close = {'"': '"', "'": "'", '(': ')'}.get(line[j])
        if close is None:
            return None
        j += 1
        while j < n and line[j] != close:
            j += 2 if line[j] == '\\' else 1
        if j >= n:
            return None
        j += 1
        while j < n and line[j] in ' \t':
            j += 1
    if j >= n or line[j] != ')':
        return None
    return ''.join(dest), j + 1

def link_targets(line):
    # インラインコードの外にある `](` から始まるインラインリンクの行き先を順に返す
    i, n = 0, len(line)
    while i < n:
        c = line[i]
        if c == '\\':
            i += 2; continue
        if c == '`':
            k = backtick_run(line, i)
            j = i + k
            end = None
            while j < n:
                if line[j] == '`':
                    k2 = backtick_run(line, j)
                    if k2 == k:
                        end = j + k2
                        break
                    j += k2
                else:
                    j += 1
            i = end if end is not None else i + k
            continue
        if c == ']' and line.startswith('](', i):
            got = parse_destination(line, i + 2)
            if got:
                yield got[0]
                i = got[1]
                continue
            i += 2
            continue
        i += 1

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
    fence = None
    with open(src, encoding='utf-8') as fh:
        lines = fh.read().split('\n')
    for no, line in enumerate(lines, 1):
        if fence:
            if fence_closes(line, fence):
                fence = None
            continue
        opened = fence_open(line)
        if opened:
            fence = opened
            continue
        for target in link_targets(line):
            if not target or SCHEME.match(target):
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

# 検査用のリンク元とリンク先。既存の手順書の文に頼らず、一時コピーの中に作る。
REF_DIR="plugins/dev-workflow/references"
SRC_FIX="$REF_DIR/zz-doc-ref-src.md"
DST_FIX="$REF_DIR/zz-doc-ref-dst.md"
SAME_FIX="$REF_DIR/develop-providers/claude.md"

# make_cross_fixture — 別のファイルを指す正常なリンクを一時コピーに作り、通ることを確かめる
make_cross_fixture() {
  make_copy
  printf '%s\n' '# dst' '<a id="op-doc-ref-fixture"></a>' > "$COPY/$DST_FIX"
  printf '%s\n' '# src' 'see [fixture](zz-doc-ref-dst.md#op-doc-ref-fixture).' > "$COPY/$SRC_FIX"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 0 ]
}

# make_same_fixture — 同じファイルの中を指す正常なリンクと見出しを Claude 対応表のコピーに足し、通ることを確かめる
make_same_fixture() {
  make_copy
  printf '\n%s\n%s\n' '<a id="op-doc-ref-fixture"></a>' 'see [fixture](#op-doc-ref-fixture).' >> "$COPY/$SAME_FIX"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "a link to a missing path fails with the file and the link" {
  make_cross_fixture || return 1
  replace_in "$COPY/$SRC_FIX" '](zz-doc-ref-dst.md#' '](zz-doc-ref-no-such.md#'
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$SRC_FIX:"*"zz-doc-ref-no-such.md#op-doc-ref-fixture"*) ;; *) return 1 ;; esac
}

@test "a link to a missing op anchor in another file fails" {
  make_cross_fixture || return 1
  replace_in "$COPY/$SRC_FIX" '#op-doc-ref-fixture)' '#op-doc-ref-fixtur)'
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$SRC_FIX:"*"zz-doc-ref-dst.md#op-doc-ref-fixtur"*) ;; *) return 1 ;; esac
}

@test "a same-file op anchor link without its anchor fails" {
  make_same_fixture || return 1
  replace_in "$COPY/$SAME_FIX" '<a id="op-doc-ref-fixture"></a>' ''
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$SAME_FIX:"*"#op-doc-ref-fixture"*) ;; *) return 1 ;; esac
}

@test "a same-file op anchor link to a misspelled name fails" {
  make_same_fixture || return 1
  replace_in "$COPY/$SAME_FIX" '](#op-doc-ref-fixture)' '](#op-doc-ref-fixtur)'
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$SAME_FIX:"*"#op-doc-ref-fixtur"*) ;; *) return 1 ;; esac
}

@test "a link with a title is resolved by its destination" {
  make_copy
  printf '%s\n' '[x](missing.md "title")' > "$COPY/$SRC_FIX"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$SRC_FIX:1: missing.md"*) ;; *) return 1 ;; esac
}

@test "an angle-bracket destination and links in inline code are read correctly" {
  make_copy
  printf '%s\n' 'exists' > "$COPY/$REF_DIR/exists.md"
  printf '%s\n' '[x](<exists.md>)' '`[x](missing.md)`' '`` a ` [x](missing.md) ``' > "$COPY/$SRC_FIX"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 0 ] || return 1
}

@test "a longer fence is not closed by a shorter fence inside it" {
  make_copy
  printf '%s\n' '````' '```' '[x](missing-in-fence.md)' '```' '````' > "$COPY/$SRC_FIX"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 0 ] || return 1
}

@test "a backtick fence is not closed by a tilde line and links after it are checked" {
  make_copy
  printf '%s\n' '```' '~~~' '[x](missing-in-fence.md)' '```' '[y](missing-after-fence.md)' > "$COPY/$SRC_FIX"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$SRC_FIX:5: missing-after-fence.md"*) ;; *) return 1 ;; esac
  case "$output" in *"missing-in-fence.md"*) return 1 ;; esac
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
