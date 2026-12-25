"""Bash のコマンド文字列を単純コマンドに分ける、hook の共通部品。

dev-workflow・worktree・infra の hooks/ に同じ中身で置く（プラグインは別々に入るので 1 つを共有できない。
同じであることは tests/hook-shell-words.bats が確かめる。直すときは 3 つとも直す）。

守備範囲: エージェントが打つ普通の書き方。引用符の中の文・ヒアドキュメントの本文・コメントは、コマンドと読まない。
bash -c / eval / スクリプトファイルの中は読まない。閉じていない引用符や括弧があれば、何も返さない（hook は通す）。
"""
import os
import re

KEYWORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "{", "time"}
WRAPPERS = {"sudo", "command", "env", "nohup", "exec", "builtin", "timeout"}


class Word(str):
    """引用符を外した語。raw は元の書き方、dyn は値を読み取れない（$ や ` を含む）、glob は引用符の外の * ? [。"""

    raw, dyn, glob = "", False, False


class Command:
    """name と args は、代入・予約語・sudo などの前置きを除いたもの。piped は、前のコマンドからパイプで受けること。"""

    def __init__(self, words, level, piped):
        self.words, self.level, self.piped = words, level, piped
        rest = list(words)
        while rest:
            if rest[0] in KEYWORDS or re.match(r"\w+=", rest[0].raw):
                rest.pop(0)
            elif os.path.basename(rest[0]) in WRAPPERS:
                wrapper = os.path.basename(rest.pop(0))
                while rest and rest[0].startswith("-"):
                    # command -v kill は名前を調べるだけ。値を取るオプションは読み分けない
                    if wrapper == "command" and rest[0] in ("-v", "-V"):
                        rest = []
                        break
                    rest.pop(0)
                if wrapper == "timeout" and rest:
                    rest.pop(0)
            else:
                break
        self.name = os.path.basename(rest[0]) if rest and not rest[0].dyn else ""
        self.args = rest[1:]


class Unreadable(Exception):
    pass


def _close(text, i, end, code=True):
    """text[i] から、対応する閉じ括弧 end（`)` か `}`）の次の位置。code は、中をコマンドとして読むこと。"""
    start, depth, docs = {")": "(", "}": "{"}[end], 1, []
    head = i  # ここが語の始まりになりうる位置（区切りの直後）
    while i < len(text):
        c = text[i]
        if c in " \t\n;&|(":
            head = i + 1
        if code and c == "#" and i == head:
            i = _eol(text, i) - 1
        elif code and c == "(" and (after := _arith(text, i)):
            i = after - 1
        elif code and text.startswith("<<<", i):
            i += 2
        elif code and text.startswith("<<", i):
            strip = text.startswith("-", i + 2)
            i = re.compile(r"[ \t]*").match(text, i + 2 + strip).end()
            i, tag = _word(text, i)
            docs.append((tag, strip))
            continue
        elif c == "\n" and docs:
            head = i = _bodies(text, i + 1, docs)
            docs = []
            continue
        elif c in "$`":
            i = _dollar(text, i) - 1
        elif c == "\\":
            i += 1
            if text.startswith("\n", i) and head == i - 1:  # 行の継続は、語の始まりを変えない
                head = i + 1
        elif c == "'":
            i = _find(text, "'", i + 1)
        elif c == '"':
            i = _dquote(text, i + 1)[0] - 1
        elif c == start:
            depth += 1
        elif c == end:
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    raise Unreadable


def _arith(text, i):
    """text[i] から (( 式 )) が始まっていれば、その次の位置。式の中の # や << は、コメントやヒアドキュメントではない。"""
    if text.startswith("((", i):
        try:
            end = _close(text, i + 2, ")", code=False)
        except Unreadable:  # 式ではなく、入れ子の丸括弧
            return None
        return end + 1 if text.startswith(")", end) else None
    return None


def _eol(text, i):
    at = text.find("\n", i)
    return len(text) if at < 0 else at


def _bodies(text, i, docs):
    """text[i] から始まる、ヒアドキュメント docs（終わりの語と、<<- か）の本文の、次の位置。"""
    for tag, strip in docs:
        while True:
            if i >= len(text):
                raise Unreadable
            stop = _eol(text, i)
            line, i = text[i:stop], stop + 1
            if (line.lstrip("\t") if strip else line) == tag:
                break
    return i


def _find(text, what, i):
    at = text.find(what, i)
    if at < 0:
        raise Unreadable
    return at


def _dollar(text, i):
    """text[i] の $ か ` で始まる展開の、次の位置。"""
    if text[i] == "`":
        body = re.compile(r"(?:[^`\\]|\\.)*`", re.S).match(text, i + 1)
        if not body:
            raise Unreadable
        return body.end()
    if text.startswith("(", i + 1):
        return _arith(text, i + 1) or _close(text, i + 2, ")")
    return _close(text, i + 2, "}", code=False) if text.startswith("{", i + 1) else i + 1


def _dquote(text, i):
    """二重引用符の中身を読み、(閉じた次の位置, 値, 展開を含むか) を返す。"""
    value, dyn = "", False
    while i < len(text):
        c = text[i]
        if c == '"':
            return i + 1, value, dyn
        if c == "\\" and i + 1 < len(text):
            value += {"\n": ""}.get(text[i + 1], text[i + 1] if text[i + 1] in '"\\$`' else text[i:i + 2])
            i += 2
        elif c in "$`":
            end = _dollar(text, i)
            value, dyn, i = value + text[i:end], True, end
        else:
            value, i = value + c, i + 1
    raise Unreadable


def _word(text, i):
    """text[i] から始まる 1 語を読み、(次の位置, Word) を返す。"""
    start, value, dyn, glob = i, "", False, False
    while i < len(text) and text[i] not in " \t\r\n;&|<>()":
        c = text[i]
        if c == "\\":
            value += "" if text.startswith("\n", i + 1) else text[i + 1:i + 2]
            i += 2
        elif c == "'":
            end = _find(text, "'", i + 1)
            value, i = value + text[i + 1:end], end + 1
        elif c == '"':
            i, inner, inner_dyn = _dquote(text, i + 1)
            value, dyn = value + inner, dyn or inner_dyn
        elif c in "$`":
            end = _dollar(text, i)
            value, dyn, i = value + text[i:end], True, end
        else:
            glob = glob or c in "*?["
            value, i = value + c, i + 1
    word = Word(value)
    word.raw, word.dyn, word.glob = text[start:i], dyn, glob
    return i, word


def parse(text):
    try:
        return _parse(text)
    except Unreadable:
        return []


def _parse(text):
    out, words, docs = [], [], []
    level, piped, target = 0, False, False
    i, n = 0, len(text)

    def end_command(next_piped=False):
        nonlocal words, piped
        out.append(Command(words, level, piped))
        words, piped = [], next_piped

    while i < n:
        c = text[i]
        if c in " \t\r":
            i += 1
        elif text.startswith("\\\n", i):
            i += 2
        elif c == "#":
            while i < n and text[i] != "\n":
                i += 1
        elif c == "\n":
            if words or not piped:  # `a |` のあとの改行では、受ける側がまだ来ていない
                end_command()
            i += 1
            i, docs = _bodies(text, i, docs), []
        elif c in "<>" or text.startswith("&>", i):
            op = re.compile(r"&>>?|<<<|<<-?|<>|>>|>\||[<>]&?").match(text, i).group()
            if c in "<>" and text.startswith("(", i + 1):  # プロセス置換。引数の 1 つだが中は読まない
                i, target = _close(text, i + 2, ")"), False
                continue
            i += len(op)
            if words and words[-1].isdigit() and text[i - len(op) - 1].isdigit():
                words.pop()  # 2>file の 2
            target = op
        elif c in ";&|":
            end_command(c == "|" and not text.startswith("||", i))
            i += 2 if text[i:i + 2] in ("&&", "||", ";;", "|&") else 1
        elif c == "(" and (after := _arith(text, i)):
            i = after
        elif c in "()":
            end_command()
            level = max(0, level + (1 if c == "(" else -1))
            end_command()
            i += 1
        else:
            i, word = _word(text, i)
            if target:
                if target in ("<<", "<<-"):
                    docs.append((str(word), target == "<<-"))
                target = False
            else:
                words.append(word)
    end_command()
    return out


def move(cwd, path):
    """cwd から path（Word）へ移った先。読み取れなければ None。"""
    if path.dyn or path.glob or path == "-":
        return None
    path = os.path.expanduser(path)
    return path if os.path.isabs(path) else cwd and os.path.join(cwd, path)


def with_cwd(commands, cwd):
    """(コマンド, その時点の作業ディレクトリ か None) を順に返す。丸括弧の中の cd は外に及ばない。"""
    stack = [cwd]
    for command in commands:
        while len(stack) > command.level + 1:
            stack.pop()
        while len(stack) < command.level + 1:
            stack.append(stack[-1])
        yield command, stack[-1]
        if command.name in ("cd", "pushd", "popd"):
            args = [a for a in command.args if a not in ("-P", "-L", "--")]
            stack[-1] = move(stack[-1], args[0]) if command.name != "popd" and args else None


def under(path, roots):
    return any(path == r or path.startswith(r.rstrip("/") + "/") for r in roots)


def is_temp(path):
    """一時領域の下か。GUARD_TMP_ROOTS（: 区切り）はテスト用の差し替え。"""
    roots = os.environ.get("GUARD_TMP_ROOTS")
    roots = roots.split(":") if roots else [os.environ.get("TMPDIR") or "/tmp", "/tmp", "/private/tmp", "/var/folders"]
    return under(os.path.realpath(path), [os.path.realpath(r) for r in roots])
