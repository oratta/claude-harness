#!/bin/sh
# test-growth-guard.sh — 手順書の文を確かめるテストと、大きすぎるテスト用データが増えるのを止める（issue #2307）
#
#   scripts/test-growth-guard.sh <base> [<head>]   PR の差分を調べる。head の既定は HEAD
#   scripts/test-growth-guard.sh --all             追跡中の全テストの該当行を出すだけ（落とさない。CI では使わない）
#
# 止めるもの（見るのは <base> と <head> の分岐点から <head> までに足された分だけ）:
#   1. テスト（*.bats・test_*.py・tests/ の下の .py）に足した、手順書（.md）の文を確かめる行。
#      .md を grep する行と、.md の中身を [[ … == *文* ]]・=~・Python の in / assertIn などで比べる行。
#      同じ中身の行が消えていれば動かしたとみなして数えない（字下げの違いは無視する）。
#   2. tests/ の下のコード以外のファイルを、LIMIT_BYTES を超える大きさで足すか、超えるまで（超えていれば
#      さらに）大きくすること。同じ中身のまま動かすのは数えない。
# 通し方: 1 は行末か直前の行に「# 文言テストではない: <理由>」。2 は tests/large-test-data.txt に行を足す。
#
# 拾うのはよくある書き方だけで、別の補助関数に隠した比較・awk や sed の終了コード・理由の当否は見ない
# （PR のレビューが見る）。シェルの行は、引用符・パイプ・$(…) を区切ったうえで、変数に .md のパスか中身が
# 入っているかを上から順に追って決める。一時フォルダと fixtures の .md、スクリプトの出力は対象にしない。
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

python3 -I -W ignore - "$LIMIT_BYTES" "$1" "${2-HEAD}" <<'PY'
import ast
import collections
import re
import subprocess
import sys
import textwrap

LIST = "tests/large-test-data.txt"
MARK = re.compile(r"#\s*文言テストではない\s*[:：]?\s*(.*?)\s*$")
CODE = re.compile(r"\.(bats|sh|bash|zsh|py|js|mjs|cjs|ts)$")

# 値の種類: MD = 手順書のパス / TEXT = 手順書の中身 / TMP = 一時フォルダか fixtures の下 / None = そのほか
MD, TEXT, TMP = "md", "text", "tmp"
SCRATCH = re.compile(r"BATS_\w*TMPDIR|\$\{?TMP|(?:^|/)tmp/|fixtures?\b", re.I)


class Fail(Exception):
    """調べられない（終了コード 2）"""


def strongest(kinds):
    kinds = list(kinds)
    return next((k for k in (TEXT, TMP, MD) if k in kinds), None)


# ── シェルの読み取り ─────────────────────────────────────────

ASSIGN = re.compile(r"([A-Za-z_]\w*)(?:\[[^\]]*\])?\+?=")
VAR = re.compile(r"\$\{?([A-Za-z_]\w*|[0-9@*])")
PLAIN = re.compile(r"[^\s\\'\"$`|&;()<>#]+")
HEREDOC = re.compile(r"<<(-?)[ \t]*(['\"]?)([\w.-]+)\2")
REDIRECT = re.compile(r"&>>?|<<<|<>|[<>]&[0-9-]*|>>|>\||[<>]")
QUOTED = re.compile(r"'[^']*'|\"(?:[^\"\\]|\\.)*\"|\\.", re.S)


class Word:
    def __init__(self, line):
        self.line = line
        self.raw = ""  # 引用符を残した文字列。$(…) の中は subs に分ける
        self.subs = []

    @property
    def text(self):
        return re.sub(r"['\"]", "", self.raw)


class Stage:
    """パイプでつながる 1 つのコマンド"""

    def __init__(self):
        self.words = []
        self.inputs = []  # (演算子, 語)
        self.heredoc = None  # (本文, 始まりの行)


class Shell:
    """シェルの文字列を、パイプラインの並びにする。壊れた入力でも例外を出さない"""

    def __init__(self, src, line=1):
        self.src, self.pos, self.line = src, 0, line
        self.pending = []

    def take(self, n):
        chunk = self.src[self.pos:self.pos + n]
        self.pos += n
        self.line += chunk.count("\n")
        return chunk

    def substitution(self, word, opener, closer):
        self.take(len(opener))
        word.subs.append(self.parse(closer))

    def double_quoted(self, word):
        word.raw += self.take(1)
        while self.pos < len(self.src):
            c = self.src[self.pos]
            if c == "\\":
                word.raw += self.take(2)
            elif c == '"':
                word.raw += self.take(1)
                return
            elif self.src.startswith("$(", self.pos) and not self.src.startswith("$((", self.pos):
                self.substitution(word, "$(", ")")
            elif c == "`":
                self.substitution(word, "`", "`")
            else:
                word.raw += self.take(1)

    def heredoc_bodies(self):
        for stage, dash, delim in self.pending:
            start, body = self.line, []
            while self.pos < len(self.src):
                end = self.src.find("\n", self.pos)
                row = self.take((end if end >= 0 else len(self.src)) - self.pos + 1).rstrip("\n")
                if (row.lstrip("\t") if dash else row) == delim:
                    break
                body.append(row)
            stage.heredoc = ("\n".join(body), start)
        self.pending = []

    def parse(self, closer=""):
        pipelines, stages, stage, word, redirect = [], [], Stage(), None, None

        def end_word():
            nonlocal word, redirect
            if word is not None:
                if redirect is None:
                    stage.words.append(word)
                elif redirect in ("<", "<<<"):
                    stage.inputs.append((redirect, word))
                word = redirect = None

        def end_stage(last):
            nonlocal stage, stages
            end_word()
            if stage.words or stage.inputs:
                stages.append(stage)
            stage = Stage()
            if last and stages:
                pipelines.append(stages)
                stages = []

        src = self.src
        while self.pos < len(src):
            c = src[self.pos]
            if c == closer:
                self.take(1)
                break
            if c == "\n":
                # 行末のパイプの続きは次の行にある
                end_stage(bool(word or stage.words or not stages))
                self.take(1)
                self.heredoc_bodies()
                continue
            if c in " \t\r":
                end_word()
                self.take(1)
                continue
            if src.startswith("\\\n", self.pos):
                self.take(2)
                continue
            if c == "#" and word is None:
                end = src.find("\n", self.pos)
                self.take((end if end >= 0 else len(src)) - self.pos)
                continue
            if c == ";" or c == "&" and not src.startswith("&>", self.pos) or src.startswith("||", self.pos):
                end_stage(True)
                self.take(2 if src[self.pos:self.pos + 2] in ("&&", "||", ";;") else 1)
                continue
            if c == "|":
                end_stage(False)
                self.take(2 if src.startswith("|&", self.pos) else 1)
                continue
            if c == ")" or c == "(" and word is None:
                end_stage(True)
                self.take(1)
                continue
            if c in "<>&" and not re.match(r"[<>]\(", src[self.pos:self.pos + 2]):
                if word is not None and word.raw.isdigit():
                    word = None
                end_word()
                here = HEREDOC.match(src, self.pos)
                if here and not src.startswith("<<<", self.pos):
                    self.pending.append((stage, here[1], here[3]))
                    self.take(len(here[0]))
                    continue
                op = self.take(len(REDIRECT.match(src, self.pos)[0]))
                redirect = None if re.search(r"&[0-9-]+$", op) else op
                continue
            if word is None:
                word = Word(self.line)
            if c == "\\":
                word.raw += self.take(2)
            elif c == "'":
                end = src.find("'", self.pos + 1)
                word.raw += self.take((end if end >= 0 else len(src)) - self.pos + 1)
            elif c == '"':
                self.double_quoted(word)
            elif src.startswith("$((", self.pos):
                end = src.find("))", self.pos)
                self.take((end + 2 if end >= 0 else len(src)) - self.pos)
            elif c == "$" and src.startswith("$(", self.pos):
                self.substitution(word, "$(", ")")
            elif c in "<>":
                self.substitution(word, c + "(", ")")
            elif c == "`":
                self.substitution(word, "`", "`")
            elif c == "(":
                if ASSIGN.fullmatch(word.raw):  # 配列。中の語は値の種類だけを見る
                    self.take(1)
                    for pipeline in self.parse(")"):
                        for inner in pipeline:
                            for item in inner.words:
                                word.raw += " " + item.raw
                                word.subs += item.subs
                else:
                    word.raw += self.take(1)
                    if self.pos < len(src) and src[self.pos] == ")":
                        word.raw += self.take(1)
            else:
                plain = PLAIN.match(src, self.pos)
                word.raw += self.take(len(plain[0]) if plain else 1)
        end_stage(True)
        return pipelines


KEYWORDS = {"if", "elif", "then", "else", "do", "while", "until", "!", "{", "time", "command", "builtin"}
DECLARE = {"local", "export", "readonly", "declare", "typeset"}
READERS = {"cat", "sed", "awk", "gawk", "head", "tail", "tr", "cut", "sort", "uniq", "tac", "nl", "fold", "paste", "rev", "perl"}
GREPS = {"grep", "egrep", "fgrep", "ggrep", "rg"}
EXECUTES = re.compile(r"(?:^|[\s;(])(?:eval|bash|sh|zsh|source)\s([^\n]*)")
WRITTEN = re.compile(r"\$\{?(\w+)[^\n|]*[^<>\n]>\s*\"?\$")


class ShellBlock:
    """関数かテスト 1 つ分の、変数の種類と該当行"""

    def __init__(self, env, functions, src=""):
        self.env, self.functions = env, functions
        self.spans = set()
        self.executed = set(WRITTEN.findall(src))
        for rest in EXECUTES.findall(src):
            self.executed.update(VAR.findall(rest))

    def literal(self, text):
        kinds = [self.env.get(name) for name in VAR.findall(text)]
        if TEXT in kinds:
            return TEXT
        if TMP in kinds or SCRATCH.search(text):
            return TMP
        if re.search(r"\.md(?![\w-])", text):
            bare = not re.match(r"['\"]*[$/]", text)
            return TMP if bare and self.env.get("PWD") == TMP else MD
        return strongest(kinds)

    def kind(self, word):
        return strongest([self.literal(word.raw)] + [self.run(sub) for sub in word.subs])

    def run(self, pipelines):
        """並びを上から順に読み、標準出力の種類を返す"""
        out = []
        for stages in pipelines:
            flow = None
            for stage in stages:
                flow = self.stage(stage, flow)
            out.append(flow)
        return strongest(out)

    def assign(self, word):
        name = ASSIGN.match(word.raw)
        if not name:
            return
        before = set(self.spans)
        self.env[name[1]] = self.kind(word)
        if name[1] in self.executed:  # 手順書から抜き出して実行するコマンド
            self.spans = before

    def stage(self, stage, flow):
        words = list(stage.words)
        for op, word in stage.inputs:
            kind = self.kind(word)
            if kind == TEXT or op == "<" and kind == MD:
                flow = TEXT
        while words and (words[0].raw in KEYWORDS or ASSIGN.match(words[0].raw)):
            self.assign(words.pop(0))
        if not words:
            return None
        if words[0].raw in DECLARE:
            for word in words[1:]:
                self.assign(word)
            return None
        ran = words[0].raw == "run"
        if ran:
            words.pop(0)
            while words and re.match(r"!$|-", words[0].raw):
                words.pop(0)
            if not words:
                return None
        out = self.command(words, stage, flow)
        if ran:
            self.env["output"] = self.env["lines"] = out
        return out

    def command(self, words, stage, flow):
        name = words[0].text.rsplit("/", 1)[-1]
        texts = [word.text for word in words]
        kinds = [self.kind(word) for word in words]
        if name == "for" and len(words) > 2:
            self.env[texts[1]] = strongest(kinds[3:])
            return None
        for i in range(1, len(words) - 1):
            globbed = "*" in QUOTED.sub("", words[i + 1].raw)
            if kinds[i - 1] == TEXT and (texts[i] == "=~" or texts[i] in ("=", "==", "!=") and globbed):
                self.spans.add((words[i - 1].line,) * 2)
        if name == "git" and "grep" in texts:
            at = texts.index("grep")
            return self.grep(words[at:], kinds[at:], flow)
        if name in GREPS:
            return self.grep(words, kinds, flow)
        if name in ("find", "ls") or name == "git" and "ls-files" in texts:
            return TMP if TMP in kinds else MD if MD in kinds else None
        if name == "cd":
            self.env["PWD"] = strongest(kinds[1:])
            return self.env["PWD"] if self.env["PWD"] == TMP else None
        if name == "pwd":
            return TMP if self.env.get("PWD") == TMP else None
        if name == "mktemp":
            return TMP
        if name in ("read", "mapfile", "readarray"):
            self.env[texts[-1]] = flow
            return None
        if name in ("bash", "sh", "zsh") and len(words) > 2 and re.match(r"-\w*c$", texts[1]):
            script = words[2].raw
            if script[:1] in "'\"":
                script = script[1:-1].replace('\\"', '"')
            return self.run(Shell(script, words[2].line).parse())
        if re.match(r"python3?$", name):
            self.python(words, kinds, stage)
            return None
        if name in self.functions:
            closed, by_path, by_text = self.functions[name]
            if closed or by_path and MD in kinds[1:] or by_text and (TEXT in kinds[1:] or flow == TEXT):
                return TEXT
            return None
        if name in READERS and not (name.endswith("awk") and "-f" in texts):  # awk -f は検査のスクリプト
            files = [k for k, word in zip(kinds[1:], words[1:]) if not word.raw.startswith("'")]
            return TEXT if flow == TEXT or MD in files or TEXT in files else None
        if name in ("echo", "printf"):
            return TEXT if TEXT in kinds[1:] else None
        return None

    def grep(self, words, kinds, flow):
        files, patterned, skip, options, include, quiet = [], False, False, True, False, False
        for word, kind in zip(words[1:], kinds[1:]):
            text = word.text
            if skip:
                skip = False
            elif options and text == "--":
                options = False
            elif options and re.match(r"-.", text):
                quiet = quiet or bool(re.match(r"-\w*q|--quiet$|--silent$", text))
                include = include or bool(re.match(r"--include=.*\.md$", text))
                short = re.match(r"-\w*?([efmABC])(.*)$", text) if not text.startswith("--") else None
                if short:
                    skip = not short[2] and not word.subs
                    patterned = patterned or short[1] in "ef"
            elif not patterned:
                patterned = True
            else:
                files.append(kind)
        if flow == TEXT or MD in files or include and TMP not in files:
            self.spans.add((words[0].line,) * 2)
            return None if quiet else TEXT
        return None

    def python(self, words, kinds, stage):
        """bats の中に書いた Python（ヒアドキュメントか -c）も同じ基準で見る"""
        texts = [word.text for word in words]
        if stage.heredoc and "-" in texts:
            at, (body, line) = texts.index("-"), stage.heredoc
        elif "-c" in texts[:-1]:
            at = texts.index("-c") + 1
            body, line = words[at].raw[1:-1], words[at].line
        else:
            return
        for start, end in python_spans(body, [None] + kinds[at + 1:], self.literal):
            self.spans.add((start + line - 1, end + line - 1))


HEADER = re.compile(r"(?m)^(?:@test\s.*\{[ \t]*$|(?:function[ \t]+)?([\w-]+)[ \t]*\(\)[ \t]*\{?.*$)")


def shell_spans(src):
    """bats のソースから、手順書の文を確かめる行（始まり, 終わり）を返す"""
    headers = list(HEADER.finditer(src))
    top, blocks = [src[:headers[0].start()] if headers else src], []
    for i, header in enumerate(headers):
        end = headers[i + 1].start() if i + 1 < len(headers) else len(src)
        one_line = re.search(r"\}[ \t]*$", header[0])
        closes = [m.end() for m in re.finditer(r"(?m)^\}[ \t]*$", src[header.end():end])]
        stop = header.end() if one_line or not closes else header.end() + closes[-1]
        if not one_line and not closes:
            stop = end
        start = header.start() if header[1] and one_line else header.end()
        body = src[start:stop]
        if header[1] and one_line:
            body = body[body.index("{") + 1:]
            start = stop - len(body)
        body = re.sub(r"\}[ \t]*$", "", body)
        blocks.append((header[1], body, src.count("\n", 0, start) + 1))
        top.append("\n" * (src.count("\n", 0, stop) - sum(t.count("\n") for t in top)) + src[stop:end])
    env, functions, spans = {}, {}, set()

    def evaluate(body, line, scope):
        block = ShellBlock(scope, functions, body)
        out = block.run(Shell(body, line).parse())
        return out, block.spans

    spans |= evaluate("".join(top), 1, env)[1]
    for _ in range(2):  # 2 周目は、関数が別の関数を呼ぶときの分
        for name, body, line in blocks:
            if name in ("setup_file", "setup"):
                evaluate(body, line, env)
        for name, body, line in blocks:
            if name and name not in ("setup_file", "setup", "teardown", "teardown_file"):
                functions[name] = [
                    evaluate(body, line, dict(env, **{p: given for p in "123456789@*"}))[0] == TEXT
                    for given in (None, MD, TEXT)
                ]
    for name, body, line in blocks:
        spans |= evaluate(body, line, dict(env))[1]
    return spans


# ── Python の読み取り ────────────────────────────────────────

PASS_THROUGH = {"Path", "PurePath", "join", "joinpath", "str", "open", "abspath", "realpath", "resolve", "absolute",
                "dedent", "sorted", "list", "sub", "search", "match", "fullmatch", "findall", "split", "normalize"}


class PythonScope:
    def __init__(self, argv, shell_literal):
        self.argv, self.shell_literal = argv, shell_literal
        self.functions, self.spans = {}, set()

    def kind(self, node, env):
        def of(items):
            return strongest(self.kind(item, env) for item in items)

        if isinstance(node, ast.Constant):
            text = node.value
            if not isinstance(text, str) or re.search(r"\s", text):
                return None
            if self.shell_literal:
                return self.shell_literal(text)
            return TMP if SCRATCH.search(text) else MD if re.search(r"\.md(?![\w-])", text) else None
        if isinstance(node, ast.Name):
            return env[node.id] if node.id in env else TMP if re.match(r"_?te?mp", node.id) else None
        if isinstance(node, ast.Attribute):
            if isinstance(node.value, ast.Name) and "self." + node.attr in env:
                return env["self." + node.attr]
            if re.match(r"_?te?mp", node.attr) or self.kind(node.value, env) == TMP:
                return TMP
            return None
        if isinstance(node, ast.BinOp):
            return of([node.left, node.right])
        if isinstance(node, (ast.List, ast.Tuple, ast.Set)):
            return of(node.elts)
        if isinstance(node, ast.JoinedStr):
            return of(v.value if isinstance(v, ast.FormattedValue) else v for v in node.values)
        if isinstance(node, ast.IfExp):
            return of([node.body, node.orelse])
        if isinstance(node, ast.Starred):
            return self.kind(node.value, env)
        if isinstance(node, (ast.ListComp, ast.GeneratorExp, ast.SetComp)):
            inner = dict(env)
            for gen in node.generators:
                self.bind(gen.target, self.kind(gen.iter, inner), inner)
            return self.kind(node.elt, inner)
        if isinstance(node, ast.Subscript):
            base = ast.dump(node.value)
            if "'argv'" in base:
                index = node.slice
                if isinstance(index, ast.Constant) and isinstance(index.value, int):
                    return self.argv[index.value] if index.value < len(self.argv) else None
                return strongest(self.argv)
            if "'environ'" in base and self.shell_literal and isinstance(node.slice, ast.Constant):
                return self.shell_literal("$%s" % node.slice.value)
            return self.kind(node.value, env)
        if isinstance(node, ast.Call):
            return self.call(node, env)
        return None

    def call(self, node, env):
        args = strongest(self.kind(arg, env) for arg in node.args)
        if isinstance(node.func, ast.Name):
            name, base = node.func.id, None
        elif isinstance(node.func, ast.Attribute):
            name, base = node.func.attr, self.kind(node.func.value, env)
        else:
            return None
        if name in self.functions:
            closed, by_path, by_text = self.functions[name]
            return TEXT if closed or by_path and args == MD or by_text and args == TEXT else None
        if "mkdtemp" in name or "emporary" in name:
            return TMP
        if name in ("read_text", "read", "read_bytes", "readlines"):
            return TEXT if base in (MD, TEXT) else base
        if name in ("glob", "rglob"):
            return TMP if base == TMP else args
        if name in PASS_THROUGH:
            return strongest([base, args])
        return base if base in (TEXT, TMP) else None

    def bind(self, target, kind, env):
        if isinstance(target, ast.Name):
            env[target.id] = kind
        elif isinstance(target, ast.Attribute):
            env["self." + target.attr] = kind
        elif isinstance(target, (ast.Tuple, ast.List)):
            for item in target.elts:
                self.bind(item, kind, env)

    def check(self, node, env):
        """式の中の、手順書の中身との比較を拾う"""
        for item in ast.walk(node):
            hit = False
            if isinstance(item, (ast.ListComp, ast.GeneratorExp, ast.SetComp)):
                env = dict(env)
                for gen in item.generators:
                    self.bind(gen.target, self.kind(gen.iter, env), env)
            elif isinstance(item, ast.Compare):
                hit = any(isinstance(op, (ast.In, ast.NotIn)) and self.kind(right, env) == TEXT
                          for op, right in zip(item.ops, item.comparators))
            elif isinstance(item, ast.Call) and isinstance(item.func, ast.Attribute) and len(item.args) > 1:
                at = {"assertIn": 1, "assertNotIn": 1, "assertRegex": 0, "assertNotRegex": 0}.get(item.func.attr)
                hit = at is not None and self.kind(item.args[at], env) == TEXT
            if hit:
                self.spans.add((item.lineno, item.end_lineno))

    def body(self, statements, env):
        """文を上から順に読み、return する値の種類を集める"""
        returned = []
        for node in statements:
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                continue
            for field, value in ast.iter_fields(node):
                for item in value if isinstance(value, list) else [value]:
                    if isinstance(item, ast.expr):
                        self.check(item, env)
            if isinstance(node, ast.Assign):
                for target in node.targets:
                    self.bind(target, self.kind(node.value, env), env)
            elif isinstance(node, ast.AnnAssign) and node.value:
                self.bind(node.target, self.kind(node.value, env), env)
            elif isinstance(node, (ast.For, ast.AsyncFor)):
                self.bind(node.target, self.kind(node.iter, env), env)
            elif isinstance(node, (ast.With, ast.AsyncWith)):
                for item in node.items:
                    self.check(item.context_expr, env)
                    if item.optional_vars:
                        self.bind(item.optional_vars, self.kind(item.context_expr, env), env)
            elif isinstance(node, ast.Return) and node.value:
                returned.append(self.kind(node.value, env))
            elif isinstance(node, ast.Expr) and isinstance(node.value, ast.Call):
                func = node.value.func
                if isinstance(func, ast.Attribute) and func.attr.startswith("write_"):
                    self.bind(func.value, TMP, env)  # テストが自分で書いた .md
            for inner in ("body", "orelse", "finalbody"):
                returned += self.body(getattr(node, inner, None) or [], env)
            for handler in getattr(node, "handlers", []):
                returned += self.body(handler.body, env)
        return returned

    def module(self, tree):
        env = {}
        self.body(tree.body, env)
        functions = [n for n in ast.walk(tree) if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))]

        def scope(function, given):
            args = function.args
            names = [a.arg for a in args.posonlyargs + args.args + args.kwonlyargs if a.arg not in ("self", "cls")]
            return dict(env, **{n: given for n in names if given or not re.match(r"_?te?mp", n)})

        for _ in range(2):
            for function in functions:
                if function.name in ("setUp", "setUpClass", "setUpModule"):
                    self.body(function.body, env)
            for cls in (n for n in ast.walk(tree) if isinstance(n, ast.ClassDef)):
                inner = dict(env)
                self.body(cls.body, inner)
                env.update({"self." + k: v for k, v in inner.items() if k not in env})
            for function in functions:
                if not function.name.startswith(("test", "setUp")):
                    kept = set(self.spans)
                    self.functions[function.name] = [
                        TEXT in self.body(function.body, scope(function, given)) for given in (None, MD, TEXT)
                    ]
                    self.spans = kept
        for function in functions:
            self.body(function.body, scope(function, None))


def python_spans(src, argv=(), shell_literal=None):
    try:
        tree = ast.parse(textwrap.dedent(src))
    except (SyntaxError, ValueError):
        return set()  # この版の Python で読めないファイルは、テスト自身が落ちる
    scope = PythonScope(list(argv), shell_literal)
    scope.module(tree)
    return scope.spans


# ── 差分と判定 ───────────────────────────────────────────────

def git(*args, data=None):
    done = subprocess.run(["git", *args], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if done.returncode:
        raise Fail("git %s が失敗した: %s" % (args[0], done.stderr.decode("utf-8", "replace").strip()))
    return done.stdout


def decode(data):
    return data.decode("utf-8", "surrogateescape")


def in_tests(path):
    return "tests" in path.split("/")[:-1] and not archived(path)


def archived(path):
    return path.startswith("_longruns/")  # 過去の実行の保管庫。scripts/lint.sh と同じく外す


def is_test(path):
    name = path.rsplit("/", 1)[-1]
    return not archived(path) and (name.endswith(".bats") or name.endswith(".py") and (name.startswith("test_") or in_tests(path)))


def spans_of(path, src):
    return sorted(shell_spans(src) if path.endswith(".bats") else python_spans(src))


class Lines:
    """1 ファイルの行。動かした行を見分けるため、直前の行の印も中身に含めて比べる"""

    def __init__(self, src):
        self.rows = [row.strip() for row in src.split("\n")]

    def mark_above(self, start):
        above = self.rows[start - 2] if start > 1 else ""
        return above if above.startswith("#") and MARK.match(above) else ""

    def key(self, start, end):
        return (self.mark_above(start), *self.rows[start - 1:end])

    def reason(self, start, end):
        """印の理由。印が無ければ None"""
        found = [MARK.search(row) for row in self.rows[start - 1:end]] + [MARK.match(self.mark_above(start))]
        reasons = [m[1] for m in found if m]
        return max(reasons, key=len) if reasons else None

    def keys(self, length):
        return (self.key(i, i + length - 1) for i in range(1, len(self.rows) - length + 2))


def blobs(oids):
    """blob の中身をまとめて読む"""
    oids = list(dict.fromkeys(oids))
    data, pos, found = git("cat-file", "--batch", data="".join(o + "\n" for o in oids).encode()), 0, {}
    for oid in oids:
        end = data.index(b"\n", pos)
        size = int(data[pos:end].split()[2])
        found[oid] = data[end + 1:end + 1 + size]
        pos = end + size + 2
    return found


def added_lines(old, new, lines):
    """足した行の番号。足した印のすぐ下の行も含める"""
    if old is None:
        return range(1, len(lines.rows) + 1)
    added = set()
    for row in decode(git("diff", "--no-ext-diff", "--no-textconv", "--no-color", "--text", "-U0", old, new)).split("\n"):
        hunk = re.match(r"@@ -\S+ \+(\d+)(?:,(\d+))? @@", row)
        if hunk:
            added.update(range(int(hunk[1]), int(hunk[1]) + int(hunk[2] or 1)))
    return added | {n + 1 for n in added if n <= len(lines.rows) and lines.mark_above(n + 1)}


def phrase_hits(changes, contents):
    """足した該当行を (パス, 行, 中身, 印の理由) で返す"""
    old, new, found = [], [], []
    for path, before, after in changes:
        if not (is_test(path) or in_tests(path) and CODE.search(path)):
            continue
        if before:
            old.append(Lines(decode(contents[before])))
        if after:
            src = decode(contents[after])
            lines = Lines(src)
            new.append(lines)
            spans = spans_of(path, src) if is_test(path) else []
            added = added_lines(before, after, lines) if spans else ()
            found += [(path, lines, s, e) for s, e in spans if any(n in added for n in range(s, e + 1))]
    hits, left = [], {}
    grown = {}
    for path, lines, start, end in found:
        length, key = end - start + 1, lines.key(start, end)
        if length not in grown:
            grown[length] = collections.Counter(k for f in new for k in f.keys(length))
            grown[length].subtract(k for f in old for k in f.keys(length))
        if left.setdefault(key, grown[length][key]) > 0:
            left[key] -= 1
            hits.append((path, start, " ".join(lines.rows[start - 1:end]), lines.reason(start, end)))
    return hits


def allowed_data(src):
    """大きなデータの一覧を {パス: (許す大きさ, 理由)} で返す"""
    allowed = {}
    for number, row in enumerate(src.split("\n"), 1):
        if not row.strip() or row.lstrip().startswith("#"):
            continue
        fields = row.split(None, 2)
        if len(fields) < 2 or not re.fullmatch(r"[0-9]+", fields[1]) or fields[0] in allowed:
            raise Fail("%s:%d を読めない（<パス> <許す大きさ（バイト）> <理由> を 1 行に 1 件）: %s" % (LIST, number, row))
        allowed[fields[0]] = (int(fields[1]), fields[2].strip() if len(fields) > 2 else "")
    return allowed


def data_hits(changes, contents, limit, allowed):
    """目安を超えて足したか増やしたデータを (パス, 前, 後, 通した理由, 落ちた訳) で返す"""
    def is_data(path, oid):
        return in_tests(path) and not CODE.search(path) and not contents[oid].startswith(b"#!")

    moved = collections.Counter(b for path, b, a in changes if b and not a and is_data(path, b))
    hits = []
    for path, before, after in changes:
        if not after or not is_data(path, after):
            continue
        was, size = len(contents[before]) if before else 0, len(contents[after])
        if size <= limit or size <= was:
            continue
        if not before and moved[after] > 0:
            moved[after] -= 1
            continue
        most, reason = allowed.get(path, (0, ""))
        why = "" if path not in allowed else "許す大きさ %d を超えている" % most if size > most else "" if reason else "理由が空"
        hits.append((path, was, size, reason if size <= most else "", why))
    return hits


def resolve(ref):
    try:
        return git("rev-parse", "--verify", "--quiet", "--end-of-options", ref + "^{commit}").decode().strip()
    except Fail:
        raise Fail("コミットを解決できない: %s（浅い checkout なら fetch-depth を増やす）" % ref)


def compare(limit, base, head):
    base, head = resolve(base), resolve(head)
    fork = git("merge-base", base, head).decode().split()[0]
    fields = decode(git("diff-tree", "-r", "-z", "--raw", "--no-abbrev", "--no-renames", fork, head)).split("\0")
    changes = []
    for meta, path in zip(fields[::2], fields[1::2]):
        old_mode, new_mode, old, new, _ = meta.lstrip(":").split()
        # ふつうのファイル以外（リンク・サブモジュール）は中身が無いものとして扱う
        changes.append((path, old if old_mode.startswith("100") else None, new if new_mode.startswith("100") else None))
    listed = git("ls-tree", head, "--", ":(top)" + LIST).decode().split()
    wanted = [o for path, *pair in changes for o in pair if o and (in_tests(path) or is_test(path))]
    contents = blobs(wanted + listed[2:3])
    allowed = allowed_data(decode(contents[listed[2]])) if listed else {}

    phrases = phrase_hits(changes, contents)
    data = data_hits(changes, contents, limit, allowed)
    passed = [(p, n, row, why) for p, n, row, why in phrases if why]
    failed = [(p, n, row, why) for p, n, row, why in phrases if not why]
    if passed or any(hit[3] for hit in data):
        print("test-growth-guard: 理由を書いて通したもの（理由が合っているかはレビューで見る）:")
        for path, number, row, why in passed:
            print("%s:%d: %s\n    理由: %s" % (path, number, row, why))
        for path, was, size, reason, _ in data:
            if reason:
                print("%s: %d → %d バイト（目安 %d）\n    理由: %s" % (path, was, size, limit, reason))
    if failed:
        print("test-growth-guard: 手順書の文があるかを確かめる行を足している（文を固定するだけで、守りたい動きは確かめない）:")
        for path, number, row, why in failed:
            print("%s:%d: %s%s" % (path, number, row, "" if why is None else "\n    印はあるが理由が空"))
        print("代わりに、次のどれかにする。\n"
              "  - 同じことを確かめている元のテストを探して直す。守るものが無くなったテストは消す\n"
              "  - hook やスクリプトを実行して、結果を確かめる\n"
              "  - 手順書のコマンドを抜き出して実行する（例: plugins/dev-workflow/tests/doc-command-templates.bats）\n"
              "  - 挙動のお題（plugins/<プラグイン>/evals/）にする\n"
              "文を確かめる行ではないのに拾われたなら、行末か直前の行に次の印を書く: # 文言テストではない: <理由>")
    over = [hit for hit in data if not hit[3]]
    if over:
        print("test-growth-guard: テスト用データが 1 ファイルの大きさの目安（%d バイト）を超えて増えている:" % limit)
        for path, was, size, _, why in over:
            print("%s: %d → %d バイト（目安 %d）%s" % (path, was, size, limit, "\n    %s の行: %s" % (LIST, why) if why else ""))
        print("代わりに、判定が読む分だけに縮める。縮められないなら %s に次の行を足す: <パス> <許す大きさ（バイト）> <理由>" % LIST)
    if failed or over:
        return 1
    print("test-growth-guard: 手順書の文を確かめる行と、目安を超えるテスト用データの追加なし")
    return 0


def show_all():
    top = decode(git("rev-parse", "--show-toplevel")).rstrip("\n")
    count = 0
    for path in decode(git("-C", top, "ls-files", "-z")).split("\0"):
        if not is_test(path):
            continue
        try:
            with open(top + "/" + path, "rb") as f:
                src = decode(f.read())
        except FileNotFoundError:
            continue  # 消したがまだ commit していない
        lines = Lines(src)
        for start, end in spans_of(path, src):
            count += 1
            why = lines.reason(start, end)
            print("%s:%d: %s%s" % (path, start, " ".join(lines.rows[start - 1:end]), "" if why is None else "  [印あり]"))
    print("test-growth-guard: %d 件" % count)
    return 0


def main():
    sys.stdout.reconfigure(encoding="utf-8", errors="surrogateescape")
    sys.stderr.reconfigure(encoding="utf-8", errors="surrogateescape")
    limit, base, head = sys.argv[1:]
    try:
        return show_all() if base == "--all" else compare(int(limit), base, head)
    except Fail as error:
        print("test-growth-guard: %s" % error, file=sys.stderr)
    except Exception as error:  # 途中で止まったのに「該当あり」の 1 にしない
        print("test-growth-guard: 調べる途中で止まった: %s: %s" % (type(error).__name__, error), file=sys.stderr)
    return 2


sys.exit(main())
PY
