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
# 対象の参照: Markdown のインラインリンク `[…](<行き先> "タイトル")` の行き先のうち、スキーム付き
# （https: 等）と空の行き先を除いたもの。読み方は CommonMark 0.31.2 の 6.3 Links に合わせる。
#   - 文書を段落（見出しの行と表の 1 行はそれぞれ 1 つ）に分け、行番号を保ったまま段落ごとに読む。
#     リンクは複数行にまたがってよく、報告する行はリンクの開きの `[` の行
#   - リンク本文は対応する `[` と `]` で区切り、閉じ `]` の直後に `(` が要る。孤立した `](`、
#     エスケープした `\[`、内側のリンクが成り立って無効になった外側のリンクは拾わない
#   - 行き先は `<…>`（空白や丸括弧を含められる）と裸の形（対応の取れた丸括弧だけ）を分け、
#     どちらも改行を含まない。バックスラッシュのエスケープと文字参照を解いてから照合する
#   - タイトルは "…" '…' (…) を読む。`(` の後・行き先とタイトルの間・閉じ `)` の前には、空白と
#     改行 1 回までを置ける。行き先とタイトルの間には区切りが要る。空行を越えてはつながない
#   - 段落・見出し・引用・リスト・表の中のリンクを拾う。コードスパン（複数行でも）、フェンス
#     （引用・リストの中でも開閉を対応させる）、インデントのコードブロック、HTML のコメントの
#     中は拾わない
# 抽出した行き先の確かめ方:
#   - パスのあるリンクは、リンク元のファイルのあるディレクトリから解決して実在すること
#     （`#op-` 以外の断片が付いていても、パスは確かめる）
#   - `#op-<名前>` が付いたリンクは、解決先のファイルに `<a id="op-<名前>"></a>` があること
#   - パスが無く `#op-<名前>` だけのリンクは、リンク元のファイルの中にその見出しがあること
#   - `#op-` 以外のアンカーは確かめない（パスが無くそれだけのリンクは対象外）
#
# 守備範囲: 拾うのは上の対象の文書のインラインリンクのパスと #op- のアンカーの参照切れだけ。
# 次は対象外で、参照切れがあっても通る。
#   - 参照形式のリンク（`[…][名前]`・`[名前][]`・`[名前]` とその定義 `[名前]: …`）
#   - 画像自身の行き先（`![…](画像)`）。画像を本文にしたリンク `[![説明](画像)](手順書.md)` の
#     外側の `手順書.md` は対象
#   - 自動リンク（`<https://…>`）と裸の URL、HTML の属性（`href`・`src`）
#   - バッククォートで書いたパス（解決の起点が決まらない）、#op- 以外のアンカー、対象外の文書
#     （docs/・specs/・openspec/・変更の記録）
# それらまで塞ぎ切ることは、このテストの完了条件にしない。HTML のブロック（コメント以外）の中の
# 表記は、CommonMark と違って Markdown として読む（拾う側に倒す）。
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  COPY="$BATS_TEST_TMPDIR/copy"
}

# 追跡下の全ファイルの写しをテストの数だけ溜めると、bats の終了時の片付けが長くなる（#2268）
teardown() {
  rm -rf "$COPY"
}

# check_doc_refs <根> — 根の下の手順書の参照先を確かめる。参照切れは 1 件 1 行で
# 「<リンク元のパス>: <リンクの中身>（理由）」を出し、1 件でもあれば exit 1。
# 根が git の作業ツリーなら git ls-files で文書を選び、そうでなければ（一時コピー）
# 根の下を歩いて選ぶ。
check_doc_refs() {
  python3 -B - "$1" <<'PY'
import bisect, html, os, re, subprocess, sys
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
PUNCT = set('!"#$%&\'()*+,-./:;<=>?@[\\]^_`{|}~')
BQ = re.compile(r' {0,3}> ?')
FENCE_OPEN = re.compile(r'(`{3,}|~{3,})(.*)$')
LIST_START = re.compile(r'([-+*]|[0-9]{1,9}[.)])( +|$)')
ATX = re.compile(r'#{1,6}(?:[ \t]|$)')
RULE = re.compile(r'(?:=+|-+|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,}|(?:-[ \t]*){3,})[ \t]*$')
TABLE_DELIM = re.compile(r'\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$')
ENTITY = re.compile(r'&(?:#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z][A-Za-z0-9]{1,31});')
AUTOLINK = re.compile(r'<[A-Za-z][A-Za-z0-9+.-]{1,31}:[^\s<>]*>'
                      r'|<[A-Za-z0-9.!#$%&\'*+/=?^_`{|}~-]+@[A-Za-z0-9.-]+>')
RAW_HTML = re.compile(r'<!-->|<!--->|<!--.*?-->'
                      r'|</?[A-Za-z][A-Za-z0-9-]*(?:\s+[A-Za-z_:][A-Za-z0-9_.:-]*'
                      r'(?:\s*=\s*(?:[^\s"\'=<>`]+|\'[^\']*\'|"[^"]*"))?)*\s*/?>', re.S)

def fence_open(s):
    # 字下げを除いた行が開きのフェンスなら (文字, 本数)。` のフェンスの情報文字列に ` は置けない
    m = FENCE_OPEN.match(s)
    if not m or (m.group(1)[0] == '`' and '`' in m.group(2)):
        return None
    return m.group(1)[0], len(m.group(1))

def split_quote(line):
    depth = 0
    while True:
        m = BQ.match(line)
        if not m:
            return depth, line
        line, depth = line[m.end():], depth + 1

def indent_of(s):
    return len(s) - len(s.lstrip(' '))

def paragraphs(lines):
    # 段落（見出しの行と表の 1 行もそれぞれ 1 つの段落）ごとに [(行番号, 字下げと引用の印を除いた本文), ...] を返す。
    # フェンス・インデントのコードブロック・HTML のコメントのブロックは返さない。
    # 引用の深さと、リストの項目の本文の字下げ（stack）を覚えて、入れ物の中のフェンスと
    # インデントのコードブロックを見分ける。
    out, para, stack = [], [], []
    depth_now, fence, comment, table = 0, None, False, False

    def flush():
        if para:
            out.append(list(para))
            para.clear()

    for no, raw in enumerate(lines, 1):
        raw = raw.expandtabs(4)
        depth, body = split_quote(raw)
        blank = body.strip() == ''
        if fence:
            ch, n, fdepth, fbase = fence
            if depth < fdepth or (not blank and indent_of(body) < fbase):
                fence = None  # 入れ物が終わったのでフェンスも終わる。この行は下で読む
            else:
                s = body[fbase:]
                if re.match(r' {0,3}' + re.escape(ch) + '{' + str(n) + r',}[ \t]*$', s):
                    fence = None
                continue
        if comment:
            if '-->' in raw:
                comment = False
            continue
        if blank:
            flush()
            table = False
            if depth != depth_now:
                depth_now, stack = depth, []
            continue
        ind = indent_of(body)
        s = body[ind:]
        kept = [c for c in stack if c <= ind] if depth == depth_now else []
        rel = ind - (kept[-1] if kept else 0)
        starter = depth > depth_now or (rel <= 3 and bool(
            fence_open(s) or ATX.match(s) or RULE.match(s) or s.startswith('<!--')
            or (LIST_START.match(s) and s.strip() not in ('-', '+', '*'))))
        if table and not starter and depth == depth_now:
            out.append([(no, s)])  # 表の行は 1 行ずつ読む（コードスパンは行をまたがない）
            continue
        table = False
        if para and not starter and len(para) == 1 and '|' in para[0][1] and TABLE_DELIM.match(s) and '|' in s:
            flush()
            table = True
            continue
        if para and not starter:
            para.append((no, s))  # 段落の続き（字下げが深くても、引用の印が無くても続く）
            continue
        flush()
        if depth != depth_now:
            depth_now, kept, rel = depth, [], ind
        stack = kept
        if rel >= 4:
            continue  # インデントのコードブロック
        fo = fence_open(s)
        if fo:
            fence = (fo[0], fo[1], depth, kept[-1] if kept else 0)
            continue
        if s.startswith('<!--'):
            comment = '-->' not in s[4:]
            continue
        if RULE.match(s):
            continue
        if ATX.match(s):
            out.append([(no, s)])
            continue
        m = LIST_START.match(s)
        if m:
            sp = len(m.group(2))
            width = len(m.group(1)) + (sp if 1 <= sp <= 4 else 1)
            stack = [c for c in stack if c <= ind] + [ind + width]
            s = s[m.end():].lstrip(' ')
            if s:
                para.append((no, s))
            continue
        para.append((no, s))
    flush()
    return out

def skip_space(text, j):
    # 空白・タブと、改行 1 回までを読み飛ばす
    seen_nl = False
    while j < len(text):
        if text[j] in ' \t':
            j += 1
        elif text[j] == '\n' and not seen_nl:
            seen_nl, j = True, j + 1
        else:
            break
    return j

def decode(s):
    # バックスラッシュのエスケープと文字参照を解いた行き先
    out, i = [], 0
    while i < len(s):
        if s[i] == '\\' and i + 1 < len(s) and s[i + 1] in PUNCT:
            out.append(s[i + 1]); i += 2; continue
        m = ENTITY.match(s, i)
        if m:
            out.append(html.unescape(m.group(0))); i = m.end(); continue
        out.append(s[i]); i += 1
    return ''.join(out)

def inline_destination(text, i):
    # text[i] は `](` の `(`。リンクとして読めたら (行き先, 閉じ括弧の次の位置)、読めなければ None
    n = len(text)
    j = skip_space(text, i + 1)
    if j < n and text[j] == ')':
        return '', j + 1
    if j < n and text[j] == '<':
        k = j + 1
        while k < n and text[k] not in '<>\n':
            k += 2 if text[k] == '\\' and k + 1 < n and text[k + 1] in PUNCT else 1
        if k >= n or text[k] != '>':
            return None
        dest, k = text[j + 1:k], k + 1
    else:
        depth, k = 0, j
        while k < n:
            ch = text[k]
            if ch == '\\' and k + 1 < n and text[k + 1] in PUNCT:
                k += 2; continue
            if ch in ' \t' or ord(ch) < 0x20 or ch == '\x7f':
                break
            if ch == '(':
                depth += 1
            elif ch == ')':
                if depth == 0:
                    break
                depth -= 1
            k += 1
        if k == j or depth != 0:
            return None
        dest = text[j:k]
    t = skip_space(text, k)
    if t < n and text[t] == ')':
        return decode(dest), t + 1
    close = {'"': '"', "'": "'", '(': ')'}.get(text[t]) if t < n else None
    if t == k or close is None:
        return None  # タイトルの前には区切りが要る
    t += 1
    while t < n and text[t] != close:
        if text[t] == '\\' and t + 1 < n and text[t + 1] in PUNCT:
            t += 2; continue
        if close == ')' and text[t] == '(':
            return None
        t += 1
    if t >= n:
        return None
    t = skip_space(text, t + 1)
    if t < n and text[t] == ')':
        return decode(dest), t + 1
    return None

def inline_links(text):
    # 段落の本文から、インラインリンク（画像を除く）の (開きの [ の位置, 行き先) を返す。
    # コードスパン・自動リンク・生の HTML（コメントを含む）はリンクより強く結びつくので先に飛ばす。
    # リンクの中にはリンクを置けないので、リンクが成り立ったら外側の [ を無効にする。
    found, openers, i, n = [], [], 0, len(text)
    while i < n:
        c = text[i]
        if c == '\\' and i + 1 < n and text[i + 1] in PUNCT:
            i += 2; continue
        if c == '`':
            k = len(text) - len(text[i:].lstrip('`')) - i
            j, end = i + k, None
            while True:
                j = text.find('`', j)
                if j < 0:
                    break
                r = len(text) - len(text[j:].lstrip('`')) - j
                if r == k:
                    end = j + r
                    break
                j += r
            i = end if end is not None else i + k
            continue
        if c == '<':
            m = AUTOLINK.match(text, i) or RAW_HTML.match(text, i)
            i = m.end() if m else i + 1
            continue
        if c == '!' and text.startswith('[', i + 1):
            openers.append([i + 1, True, True]); i += 2; continue
        if c == '[':
            openers.append([i, False, True]); i += 1; continue
        if c == ']' and openers:
            pos, image, active = openers.pop()
            got = inline_destination(text, i + 1) if active and text.startswith('(', i + 1) else None
            if not got:
                i += 1; continue
            if not image:
                found.append((pos, got[0]))
                for o in openers:
                    if not o[1]:
                        o[2] = False
            i = got[1]
            continue
        i += 1
    return found

def anchors_of(path, cache={}):
    if path not in cache:
        try:
            with open(path, encoding='utf-8') as fh:
                cache[path] = set(re.findall(r'<a id="(op-[^"]+)"></a>', fh.read()))
        except (OSError, UnicodeDecodeError):
            cache[path] = set()
    return cache[path]

def doc_links(lines):
    # 文書のインラインリンクを (行番号, 行き先) で返す
    for para in paragraphs(lines):
        text = '\n'.join(t for _, t in para)
        starts, off = [], 0
        for _, t in para:
            starts.append(off)
            off += len(t) + 1
        for pos, target in inline_links(text):
            yield para[bisect.bisect_right(starts, pos) - 1][0], target

bad = 0
for rel in sorted(listed_files()):
    if not in_scope(rel):
        continue
    src = os.path.join(root, rel)
    if not os.path.isfile(src):
        continue
    with open(src, encoding='utf-8') as fh:
        lines = fh.read().split('\n')
    for no, target in doc_links(lines):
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

# expect_reports <期待の一覧> — 一時コピーを検査し、検査用のリンク元について出た参照切れを
# 「<行>: <行き先>」に直して、期待の一覧（1 行 1 件）と集合で比べる。ほかのファイルの参照切れが
# 出たら失敗する。期待が空なら exit 0、空でなければ exit 1 を求める。
expect_reports() {
  run check_doc_refs "$COPY"
  echo "$output"
  printf '%s\n' "$1" | sed '/^$/d' | sort > "$BATS_TEST_TMPDIR/want"
  printf '%s\n' "$output" | sed '/^$/d' > "$BATS_TEST_TMPDIR/all"
  sed -n "s|^$SRC_FIX:\([0-9]*\): \(.*\)（.*|\1: \2|p" "$BATS_TEST_TMPDIR/all" | sort > "$BATS_TEST_TMPDIR/got"
  [ "$(wc -l < "$BATS_TEST_TMPDIR/all")" -eq "$(wc -l < "$BATS_TEST_TMPDIR/got")" ] || return 1
  diff "$BATS_TEST_TMPDIR/want" "$BATS_TEST_TMPDIR/got" || return 1
  if [ -s "$BATS_TEST_TMPDIR/want" ]; then [ "$status" -eq 1 ]; else [ "$status" -eq 0 ]; fi
}

# 以下の 5 件は、リンクとして読む境界（CommonMark 0.31.2 の 6.3 Links）を箇所ごとに列挙し、
# リンクとして成立する表記（行き先 m<番号>.md。存在しないので出るはず）と、リンクとして
# 拾うと誤りになる表記（行き先 w<番号>.md。出てはいけない）を並べる。

@test "link text: valid forms are read and look-alikes are not" {
  make_copy
  cat > "$COPY/$SRC_FIX" <<'MD'
[](m1.md)

[plain text](m2.md)

[two
lines](m3.md)

[*em* and **strong**](m4.md)

[`code`](m5.md)

[![alt](img-not-checked.png)](m6.md)

[a [nested] b](m7.md)

[a \] b](m8.md)

[`]`](m9.md)

text ](w1.md)

\[x](w2.md)

[outer [inner](m10.md) tail](w3.md)

[x] (w4.md)

[a ] b](w5.md)

![img](w6.png)
MD
  expect_reports '1: m1.md
3: m2.md
5: m3.md
8: m4.md
10: m5.md
12: m6.md
14: m7.md
16: m8.md
18: m9.md
24: m10.md'
}

@test "destination: bare, angle, escapes and entities are decoded and broken forms are not links" {
  make_copy
  printf '%s\n' 'exists' > "$COPY/$REF_DIR/exists.md"
  printf '%s\n' 'exists' > "$COPY/$REF_DIR/ex_ists.md"
  cat > "$COPY/$SRC_FIX" <<'MD'
[x]()

[x](<>)

[x](m11.md)

[x](<m 12.md>)

[x](<m(13).md>)

[x](m(14).md)

[x](m\(15.md)

[x](m&#49;6.md)

[x](exi&#115;ts.md)

[x](ex\_ists.md)

[x](w7 .md)

[x](<w8
.md>)

[x](w9(.md)

[x](<w10.md)
MD
  expect_reports '5: m11.md
7: m 12.md
9: m(13).md
11: m(14).md
13: m(15.md
15: m16.md'
}

@test "title and line breaks: one line break per gap and titles are read" {
  make_copy
  cat > "$COPY/$SRC_FIX" <<'MD'
[x](m17.md "t")

[x](m18.md 't')

[x](m19.md (t))

[x](m20.md
"title")

[x](
m21.md)

[x](m22.md
)

[x](m23.md "multi
line title")

[x](m24.md "esc \" q")

[x](m25.md "t"
)

[x](<w11.md>"t")

[x](

w12.md)

[x](w13.md

"t")

[x](w14.md "t" junk)

[x](w15.md "unterminated)

[x](w16.md 'mixed")
MD
  expect_reports '1: m17.md
3: m18.md
5: m19.md
7: m20.md
10: m21.md
13: m22.md
16: m23.md
19: m24.md
21: m25.md'
}

@test "where links appear: blocks are read and code, fences and comments are not" {
  make_copy
  cat > "$COPY/$SRC_FIX" <<'MD'
# heading [x](m26.md)

> quote [x](m27.md)

- item [x](m28.md)

1. item
   continued [x](m29.md)

> quote [x](m30.md
> "title")

- item [x](m31.md
  "title")

- item

  ```
  [x](w17.md)
  ```

  [x](m32.md)

`code [x](w18.md)`

`start
[x](w19.md) end`

> ```
> [x](w20.md)
> ```

para

    [x](w21.md)

<!-- [x](w22.md) -->

<!--
[x](w23.md)
-->

text <!-- [x](w24.md) --> more [x](m33.md)

<a href="w25.md">x</a> <https://example.com/w26.md>

> ~~~
> [x](w27.md)

[x](m34.md)

- item

      [x](w28.md)

1.  item

    [x](m35.md)

| a | b |
|---|---|
| `` | [x](m38.md) |
| `` | [x](m39.md) |
MD
  expect_reports '1: m26.md
3: m27.md
5: m28.md
8: m29.md
10: m30.md
13: m31.md
22: m32.md
43: m33.md
50: m34.md
58: m35.md
62: m38.md
63: m39.md'
}

@test "after extraction: paths, op anchors and other fragments are checked as specified" {
  make_copy
  printf '%s\n' '<a id="op-yes"></a>' > "$COPY/$REF_DIR/exists.md"
  cat > "$COPY/$SRC_FIX" <<'MD'
[x](m36.md#op-anything)

[x](exists.md#op-nope)

[x](#op-nope2)

[x](m37.md#other)

[x](exists.md#other)

[x](#plain)

[x](https://example.com/w29.md)

[x]()

[x](exists.md#op-yes)

[x](exists.md)
MD
  expect_reports '1: m36.md#op-anything
3: exists.md#op-nope
5: #op-nope2
7: m37.md#other'
}

@test "a missing path is reported whether the title is on the same line or the next" {
  make_copy
  printf '%s\n' 'see [x](missing.md "title")' > "$COPY/$SRC_FIX"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$SRC_FIX:1: missing.md"*) ;; *) return 1 ;; esac
  printf '%s\n' 'see [x](missing.md' '  "title")' > "$COPY/$SRC_FIX"
  run check_doc_refs "$COPY"
  echo "$output"
  [ "$status" -eq 1 ] || return 1
  case "$output" in *"$SRC_FIX:1: missing.md"*) ;; *) return 1 ;; esac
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
