#!/bin/sh
# test-growth-guard.sh — 手順書の文を確かめるテストと、大きすぎるテスト用データが増えるのを止める（issue #2307）
#
#   scripts/test-growth-guard.sh <base> [<head>]   PR の差分を調べる。head の既定は HEAD
#   scripts/test-growth-guard.sh --all             追跡中の全テストの該当行を出すだけ（落とさない。CI では使わない）
#
# 止めるもの（見るのは <base> と <head> の分岐点から <head> までに足された分だけ）:
#   1. テスト（*.bats・test_*.py・tests/ の下の .py）に足した、手順書（.md）の文を確かめる行。
#      同じ中身の行が消えていれば動かしたとみなして数えない（字下げの違いは無視する）。
#   2. tests/ の下のコード以外のファイルを、LIMIT_BYTES を超える大きさで足すか、超えるまで（超えていれば
#      さらに）大きくすること。同じ中身のまま動かすのは数えない。
# 通し方: 1 は行末か直前の行に「# 文言テストではない: <理由>」。2 は tests/large-test-data.txt に行を足す。
#
# 1 は 1 行ずつ正規表現で見て、よくある書き方だけを拾う。補助関数の中や複数行にまたがる比較は拾わない。
# 拾えない書き方が見つかっても塞ぎ切らず、PR のレビューに任せる。誤って拾った行は印で通す。
#
# 終了コード: 0 = 該当なし / 1 = 該当あり / 2 = 比べられない（調べていないのに合格にしない）
set -u

# テスト用データ 1 ファイルの大きさの目安（バイト）。変えるのはここだけ
LIMIT_BYTES=40000

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ] || { [ "$1" = --all ] && [ "$#" -ne 1 ]; }; then
  echo "usage: $0 <base> [<head>] | --all" >&2
  exit 2
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "test-growth-guard: python3 が無いので調べられない" >&2
  exit 2
fi

python3 -I - "$LIMIT_BYTES" "$1" "${2-HEAD}" <<'PY'
import collections
import re
import subprocess
import sys

LIST = "tests/large-test-data.txt"
MARK = re.compile(r"#\s*文言テストではない\s*[:：]?\s*(.*?)\s*$")
CODE = re.compile(r"\.(bats|sh|bash|zsh|py|js|mjs|cjs|ts)$")


# ── 該当行の判定 ─────────────────────────────────────────────
# 変数の種類: PATH = 手順書のパス / TEXT = 手順書の中身 / TMP = 一時フォルダか fixtures の下
PATH, TEXT, TMP = "path", "text", "tmp"
MD = re.compile(r"[\w$(){}\"'./*-]*\.md(?![\w-])")
SCRATCH = re.compile(r"BATS_\w*TMPDIR|\$\{?TMP|mktemp|mkdtemp|tempfile|Temporary|\btmp|\bfixtures?\b")
STRING = r"(?:'[^']*'|\"(?:\\.|[^\"\\])*\")"

SH_NAME = re.compile(r"\$\{?(\w+)")
SH_BLOCK = re.compile(r"(?:@test\b|(?:function\s+)?([\w-]+)\s*\(\))")
SH_ASSIGN = re.compile(r"(?:^|[\s;(])(\w+)\+?=(\S.*)|\bfor\s+(\w+)\s+in\s+(.*)")
# 最後の形は変数に入れたスクリプトの実行（行頭の字下げの直後にある変数）。代入の値には字下げが無いので当たらない
SH_SCRIPT = re.compile(r"\b(?:bash|sh|python3?|node)\s|\bawk\s+-f|\.(?:sh|py)\b|(?:^\s+|\brun\s+|\$\(\s*)\"?\$\{?\w")
SH_LISTS_PATHS = re.compile(r"\$\((?:dirname|basename|realpath|find|ls|cd|git\s+ls-files)\b")
SH_READER = re.compile(r"\s*run\s+(?:[!-]\S*\s+)*(?:cat|sed|awk|head|tail|tr|cut|[ef]?grep|rg)\s")
SH_EXECUTES = re.compile(r"\b(?:eval|source|(?:ba|z)?sh\s+-\w*c)\s|[^<>]>\s*\"?\$")
# grep とそのパターン。探す語の中の .md や変数を対象のファイルと取り違えないよう、先にパターンを外す
GREP = re.compile(r"(?<![\w./-])((?:[ef]?grep|rg)(?:\s+-[ABCm]\s*\d+|\s+-\S+)*)\s+(?:%s|\\.|[^\s'\"|;&()])+" % STRING)
COMPARE = re.compile(r"(.*?)\s(==?|!=|=~)\s+(.*)")

PY_NAME = re.compile(r"(?<![\w.])(?:self\.|cls\.)?([A-Za-z_]\w*)")
PY_BLOCK = re.compile(r"\s*(?:async\s+)?def\s+(\w+)")
PY_ASSIGN = re.compile(r"\s*(?:self\.|cls\.)?(\w+)\s*(?::[^=]+)?=\s*([^=].*)|\s*for\s+(\w+)\s+in\s+(.*)")
PY_SCRIPT = re.compile(r"\bsubprocess\b|\w*run\w*\(|\bcheck_output\(|\bPopen\(")
PY_READS = re.compile(r"\bread(?:_text|lines)?\(")
PY_ASSERT = re.compile(r"\bassert(?:(?:Not)?In\(\s*(?:%s\s*,)?|(?:Not)?Regex\()(.*)" % STRING)
PY_IN = re.compile(r"(\bfor\s+[\w, ()]+?\s+)?\bin\s+([^,:]+)")


def kind_of(text, env, names, script):
    """式が指すものの種類。スクリプトの出力は手順書の中身と扱わない"""
    kinds = {env.get(name) for name in names.findall(text)}
    if TMP in kinds or SCRATCH.search(text):
        return TMP
    if script.search(text):
        return None
    if TEXT in kinds:
        return TEXT
    literal = MD.search(text)
    if literal and env.get("PWD") == TMP and "$" not in literal[0]:
        literal = None  # 一時フォルダへ cd したあとの相対パス
    return PATH if literal or PATH in kinds else None


def shell_kind(text, env):
    kind = kind_of(text, env, SH_NAME, SH_SCRIPT)
    return TEXT if kind == PATH and "$(" in text and not SH_LISTS_PATHS.search(text) else kind


def shell_line(row, env, executed):
    """1 行を見て、該当するかを返す。代入は env に写す"""
    row, hit = GREP.sub(r"\1 @PATTERN@", row), False
    assigned = SH_ASSIGN.search(row)
    name = assigned and (assigned[1] or assigned[3])
    for part in re.split(r"&&|\|\||;", row):
        if "@PATTERN@" in part and name not in executed:
            hit |= shell_kind(part, env) in (PATH, TEXT)
        compared = COMPARE.match(part) if "[[" in row else None
        if compared and (compared[2] == "=~" or "*" in compared[3]):
            hit |= shell_kind(compared[1], env) == TEXT
    if assigned:
        env[name] = shell_kind(assigned[2] or assigned[4], env)
    if re.match(r"\s*run\s", row):
        env["output"] = env["lines"] = TEXT if SH_READER.match(row) and shell_kind(row, env) in (PATH, TEXT) else None
    moved = re.match(r"\s*(?:cd|pushd)\s+(.*)", row)
    if moved:
        env["PWD"] = shell_kind(moved[1], env)
    return hit


def python_kind(text, env):
    text = re.sub(STRING, lambda m: m[0] if re.fullmatch(r"\S*(?:\.md|tmp|fixtures?)\S*", m[0]) else '""', text)
    kind = kind_of(text, env, PY_NAME, PY_SCRIPT)
    return TEXT if kind == PATH and PY_READS.search(text) else kind


def python_line(row, env, _):
    asserted = PY_ASSERT.search(row)
    hit = bool(asserted) and python_kind(asserted[1], env) == TEXT
    bare = re.sub(STRING, lambda m: m[0] if MD.fullmatch(m[0]) else '""', row)
    hit |= any(not m[1] and python_kind(m[2], env) == TEXT for m in PY_IN.finditer(bare))
    assigned = PY_ASSIGN.match(re.sub(r"^(\s*)with\s+(.*)\s+as\s+(\w+)\s*:", r"\1\3 = \2", row))
    if assigned:
        env[assigned[1] or assigned[3]] = python_kind(assigned[2] or assigned[4], env)
    return hit


def phrase_lines(path, rows):
    """該当行の番号。変数は setup とファイルの直下の代入を先に集め、テストごとにその続きから追う"""
    rows = [MARK.sub("", row) for row in rows]  # 理由の文に出てくる .sh などで判定を変えない
    shell = path.endswith(".bats")
    judge, block = (shell_line, SH_BLOCK) if shell else (python_line, PY_BLOCK)
    executed = {n for row in rows if shell and SH_EXECUTES.search(row) for n in SH_NAME.findall(row)}
    shared, hits = {}, []
    for final in (False, True):
        env, depth = shared, None  # depth = 今いる関数の字下げ。None は関数の外
        for number, row in enumerate(rows, 1):
            if not row.strip() or row.lstrip().startswith(("#", "'")):
                continue  # コメントと、文字列だけの行（検査のテストが渡す入力など）
            indent, start = len(row) - len(row.lstrip()), block.match(row)
            if start:
                common = re.search(r"setup", start[1] or "", re.I)
                env, depth = shared if common else dict(shared), indent
            elif depth is not None and indent <= depth and not (shell and row[0] != "}"):
                env, depth = shared, None
            if not row.startswith("@test") and judge(row, env, executed) and final:
                hits.append(number)
    return hits


def reason(rows, number):
    """印の理由。印が無ければ None"""
    above = rows[number - 2].strip() if number > 1 else ""
    found = [m[1] for m in (MARK.search(rows[number - 1]), MARK.match(above)) if m]
    return max(found, key=len) if found else None


# ── 差分 ─────────────────────────────────────────────────────

def git(*args):
    done = subprocess.run(["git", *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if done.returncode:
        raise RuntimeError("git %s が失敗した: %s" % (" ".join(args), done.stderr.decode("utf-8", "replace").strip()))
    return done.stdout.decode("utf-8", "surrogateescape")


def in_tests(path):
    # _longruns/ は過去の実行の保管庫。scripts/lint.sh と同じく外す
    return "tests" in path.split("/")[:-1] and not path.startswith("_longruns/")


def is_test(path):
    named = re.search(r"\.bats$|(^|/)test_[^/]*\.py$", path) or path.endswith(".py") and in_tests(path)
    return bool(named) and not path.startswith("_longruns/")


def phrase_hits(changes, fork, head):
    """足した該当行を (パス, 行, 中身, 印の理由) で返す。同じ中身の消えた行と 1 本ずつ相殺する"""
    removed, added = collections.Counter(), []
    for path, _, after in changes:
        if not (is_test(path) or in_tests(path) and CODE.search(path)):
            continue
        numbers, number = set(), None  # number は次に来る「足した行」の番号。None はまだ見出しの中
        diff = git("diff", "--no-ext-diff", "--no-textconv", "--no-color", "--no-renames", "--text", "-U0",
                   fork, head, "--", ":(top,literal)" + path)
        for row in diff.split("\n"):
            hunk = re.match(r"@@ -\S+ \+(\d+)", row)
            if hunk:
                number = int(hunk[1])
            elif number is not None and row.startswith("+"):
                numbers.add(number)
                number += 1
            elif number is not None and row.startswith("-"):
                removed[row[1:].strip()] += 1
        if after and numbers and is_test(path):
            rows = git("cat-file", "blob", after).split("\n")
            added += [(path, n, rows[n - 1].strip(), reason(rows, n)) for n in phrase_lines(path, rows) if n in numbers]
    hits = []
    for hit in added:
        if removed[hit[2]] > 0:
            removed[hit[2]] -= 1
        else:
            hits.append(hit)
    return hits


def allowed_data(src):
    """大きなデータの一覧を {パス: (許す大きさ, 理由)} で返す"""
    allowed = {}
    for number, row in enumerate(src.split("\n"), 1):
        if not row.strip() or row.lstrip().startswith("#"):
            continue
        fields = [field.strip() for field in row.split("\t", 2)]
        if len(fields) < 2 or not re.fullmatch(r"[0-9]+", fields[1]):
            fields = row.split(None, 2)
        if len(fields) < 2 or not re.fullmatch(r"[0-9]+", fields[1]):
            raise RuntimeError("%s:%d を読めない（<パス> <許す大きさ（バイト）> <理由> を 1 行に 1 件。空白を含むパスはタブで区切る）: %s"
                               % (LIST, number, row))
        allowed[fields[0]] = (int(fields[1]), fields[2].strip() if len(fields) > 2 else "")
    return allowed


def data_hits(changes, limit, allowed):
    """目安を超えて足したか増やしたデータを (パス, 前, 後, 通した理由, 落ちた訳) で返す"""
    moved, hits = collections.Counter(before for _, before, after in changes if not after), []
    for path, before, after in changes:
        was, size = (int(git("cat-file", "-s", oid)) if oid and in_tests(path) else 0 for oid in (before, after))
        if size <= max(limit, was) or CODE.search(path) or git("cat-file", "blob", after).startswith("#!"):
            continue
        if not before and moved[after] > 0:
            moved[after] -= 1
            continue
        most, why = allowed.get(path, (None, ""))
        wrong = "" if most is None else "許す大きさ %d を超えている" % most if size > most else "" if why else "理由が空"
        hits.append((path, was, size, "" if wrong else why, wrong))
    return hits


def compare(limit, base, head):
    base, head = (git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").strip() for ref in (base, head))
    fork = git("merge-base", base, head).split()[0]
    fields = git("diff-tree", "-r", "-z", "--raw", "--no-abbrev", "--no-renames", fork, head).split("\0")
    # (パス, 前の blob, 後の blob)。ふつうのファイル以外（リンク・サブモジュール）は中身が無いものとして扱う
    changes = [(path, *(oid if mode.lstrip(":").startswith("100") else None for mode, oid in zip(meta.split()[:2], meta.split()[2:4])))
               for meta, path in zip(fields[::2], fields[1::2])]
    listed = git("ls-tree", head, "--", ":(top)" + LIST).split()
    allowed = allowed_data(git("cat-file", "blob", listed[2])) if listed else {}

    phrases, data = phrase_hits(changes, fork, head), data_hits(changes, limit, allowed)
    sizes = "%%s: %%d → %%d バイト（目安 %d）" % limit
    passed = ["%s:%d: %s\n    理由: %s" % hit for hit in phrases if hit[3]]
    passed += [(sizes + "\n    理由: %s") % hit[:4] for hit in data if hit[3]]
    failed = ["%s:%d: %s" % hit[:3] + ("" if hit[3] is None else "\n    印はあるが理由が空") for hit in phrases if not hit[3]]
    over = [sizes % hit[:3] + ("\n    %s の行: %s" % (LIST, hit[4]) if hit[4] else "") for hit in data if not hit[3]]
    if passed:
        print("test-growth-guard: 理由を書いて通したもの（理由が合っているかはレビューで見る）:", *passed, sep="\n")
    if failed:
        print("test-growth-guard: 手順書の文があるかを確かめる行を足している（文を固定するだけで、守りたい動きは確かめない）:", *failed, sep="\n")
        print("代わりに、次のどれかにする。\n"
              "  - 同じことを確かめている元のテストを探して直す。守るものが無くなったテストは消す\n"
              "  - hook やスクリプトを実行して、結果を確かめる\n"
              "  - 手順書のコマンドを抜き出して実行する（例: plugins/dev-workflow/tests/doc-command-templates.bats）\n"
              "  - 破られて困る決まりは、テストではなくフックなど止める仕組みで守る\n"
              "文を確かめる行ではないのに拾われたなら、行末か直前の行に次の印を書く: # 文言テストではない: <理由>")
    if over:
        print("test-growth-guard: テスト用データが 1 ファイルの大きさの目安（%d バイト）を超えて増えている:" % limit, *over, sep="\n")
        print("代わりに、判定が読む分だけに縮める。縮められないなら %s に次の行を足す: <パス> <許す大きさ（バイト）> <理由>（空白を含むパスはタブで区切る）" % LIST)
    if failed or over:
        return 1
    print("test-growth-guard: 手順書の文を確かめる行と、目安を超えるテスト用データの追加なし")
    return 0


def show_all():
    top, count = git("rev-parse", "--show-toplevel").rstrip("\n"), 0
    for path in filter(is_test, git("-C", top, "ls-files", "-z").split("\0")):
        try:
            with open(top + "/" + path, encoding="utf-8", errors="surrogateescape") as f:
                rows = f.read().split("\n")
        except FileNotFoundError:
            continue  # 消したがまだ commit していない
        for number in phrase_lines(path, rows):
            count += 1
            print("%s:%d: %s%s" % (path, number, rows[number - 1].strip(), "" if reason(rows, number) is None else "  [印あり]"))
    print("test-growth-guard: %d 件" % count)
    return 0


def main():
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="surrogateescape")
    limit, base, head = sys.argv[1:]
    try:
        return show_all() if base == "--all" else compare(int(limit), base, head)
    except Exception as error:  # 途中で止まったのに「該当あり」の 1 にしない
        print("test-growth-guard: 調べられない: %s: %s" % (type(error).__name__, error), file=sys.stderr)
    return 2


sys.exit(main())
PY
