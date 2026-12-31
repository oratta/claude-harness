#!/usr/bin/env python3
"""secret-guard — シークレットが transcript に出る形のコマンドを実行前に止める PreToolUse hook。

背景:
  PostToolUse では出力を書き換えられない（値はもう transcript に載っている）ので、
  防げる場所は「実行前」しかない。

方針:
  値が **画面に出る形** だけを止める。トークンを使うこと自体は止めない。
    NG: echo "$GH_TOKEN" / printenv / cat .env / op read op://... （素で実行）
    OK: GH_TOKEN="$(<値を返すコマンド>)" gh api ...  （コマンド置換で変数に入れる）
    OK: echo "${GH_TOKEN:+SET}"                      （存在確認だけで値は出ない）

  壊れたときは例外で落ち、secret-guard.sh がそれを知らせて素通りさせる（fail-open）。ガードのバグで全作業が止まるほうが害が大きい。

無効化: hook プロセスの環境変数 CAPABILITY_REGISTRY_SECRET_GUARD=off（判定は secret-guard.sh）。
壊してはいけない決まりと守備範囲の正本: specs/capability-registry-secret-guard.md。
"""
from __future__ import annotations  # macOS 同梱の python3 は 3.9 系。`str | None` を動かすため

import json
import os
import re
import sys

# ── シークレットらしい環境変数名 ───────────────────────────────────────────
SECRET_VAR = re.compile(
    r"^[A-Z0-9_]*(TOKEN|SECRET|PASSWORD|PASSWD|API_?KEY|CREDENTIAL|PRIVATE_KEY|_PATS?(?![A-Z])|_KEY)[A-Z0-9_]*$"
)  # _PAT のあとに英字が続く名前（READY_PATTERN・SOME_PATH）は個人用アクセストークンではない

# ── シークレットらしいファイル（Read はファイル名だけに当てる。Bash はトークン全体） ──
SECRET_FILE = re.compile(
    r"(\.token\b|\.env\b|\.env\.[a-z]+|credentials?\b|\.pem\b|id_rsa\b|id_ed25519\b"
    r"|\.netrc\b|\.npmrc\b|\.pgpass\b|service[-_]account[^\s]*\.json)",
    re.IGNORECASE,
)
# 中身がダミーのテンプレート類は対象外
SAFE_FILE = re.compile(r"\.(example|sample|template|dist)\b|\.env\.example", re.IGNORECASE)

# 引数や変数を標準出力に吐くコマンド（チェック1: シークレット変数の露出）
DUMPERS = {
    "echo", "print", "printf", "say", "cat", "head", "tail", "less", "more",
    "bat", "xxd", "od", "strings", "base64", "open", "pbcopy", "tee",
}

# ファイルを読んで中身を出すコマンド（チェック3: 機密ファイルの表示）。
# echo / printf をここに入れると `echo "--- .env:"` のようなラベル出力を誤検出するため分けている。
FILE_READERS = {
    "cat", "head", "tail", "less", "more", "bat", "xxd", "od", "strings",
    "base64", "open", "pbcopy",
}

# 引数をそのまま表示するコマンド（$( ) の中の出力も画面に出る）
ECHOERS = {"echo", "print", "printf", "say"}

# 実行コマンド名の前に来るシェルのキーワードと、後ろのコマンドを実行するラッパー（値は、値を取る短いオプション）
KEYWORDS = {"if", "then", "elif", "else", "while", "until", "do", "!"}
WRAPPERS = {
    "command": "", "builtin": "", "exec": "a", "nohup": "", "time": "", "nice": "n",
    "timeout": "ks", "stdbuf": "ioe", "sudo": "ugCDhpRrTtU", "env": "uCP",
}
LONG_WITH_VALUE = {
    "--unset", "--chdir", "--user", "--group", "--signal", "--kill-after", "--adjustment",
    "--account", "--config", "--encoding", "--format", "--session",
}
ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\+?=")
OPERATOR = re.compile(r"\|\||&&|[;\n]|(?<!>)\||(?<![<>&])&(?![>&])")
QUOTED = re.compile(r"\\.|\"(?:\\.|[^\"\\])*\"|'[^']*'")
REDIRECT = re.compile(r"\d*(?:&>>?|>>|>\||>&|<<<|<<-?|<&|<>|[<>])")
# 本文を引数で受け取る gh の投稿コマンド
GH_POST = re.compile(r"(?:^|\s)gh\s+(?:issue|pr)\s+(?:comment|create|edit|review|close)\s")

HINT = (
    "値を画面に出さずに使うこと:\n"
    '  VAR="$(<値を返すコマンド>)" cmd ...   # コマンド置換で変数へ\n'
    '  echo "${VAR:+SET}"                    # 存在確認だけなら :+ を使う'
)


def deny(reason: str) -> None:
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": f"[secret-guard] {reason}\n\n{HINT}",
        }
    }))
    sys.exit(0)


def mask_gh_text(cmd: str):
    """(gh の投稿コマンドの本文の引用符の中にある区切り文字を空白にしたコマンド, 投稿に埋め込まれる $( ) と ` ` の中身)。
    本文の語をコマンドと読まないため。"" の中の $( ) と ` ` は実行されるので残す。
    引用符を追えない形（$'…'・ヒアドキュメント以降・閉じ忘れ）は元のまま返す。"""
    if "$'" in cmd:
        return cmd, []
    # stack: (開いている記号, gh の本文か, 外側のコマンドの始まり, gh の投稿に埋め込まれるか)
    out, stack, start, i, posted = list(cmd), [], 0, 0, []
    while i < len(cmd):
        c = cmd[i]
        top, text, _, post = stack[-1] if stack else ("", False, 0, False)
        if c == "\\" and top != "'":
            i += 1
        elif top and c == {"(": ")"}.get(top, top):
            if post and top in "(`":
                posted.append(cmd[start:i])
            start = stack.pop()[2]
        elif top != "'" and (c == "`" or cmd.startswith("$(", i) or (c == "(" and top != '"')):
            post = c != "(" and (post if top == '"' else bool(GH_POST.search(cmd[start:i])))
            stack.append(("`" if c == "`" else "(", False, start, post))
            i += c == "$"
            start = i + 1
        elif top in ("'", '"'):
            if text and c in ";|&\n":
                out[i] = " "
        elif c in "'\"":
            post = bool(GH_POST.search(cmd[start:i]))
            stack.append((c, post, start, post))
        elif c in ";|&\n":
            start = i + 1
        elif c == "#" and (i == 0 or cmd[i - 1] in " \t\n;|&("):
            i = (cmd.find("\n", i) + 1 or len(cmd)) - 1
            start = i + 1
        elif cmd.startswith("<<", i):
            if cmd[i + 2:i + 3] != "<":
                break
            i += 2
        i += 1
    return cmd if any(s[0] in "'\"" for s in stack) else "".join(out), posted


def split_segments(cmd: str):
    """パイプ・リスト演算子・改行でざっくり分割し、(位置, 本文, 直後の区切り) を返す。gh の本文以外のクォートは
    厳密に見ない（誤って分割しても、先頭トークンが既知の危険コマンドでなければ何も起きない）。"""
    pos, out = 0, []
    for m in [*OPERATOR.finditer(cmd), None]:
        end = m.start() if m else len(cmd)
        text = cmd[pos:end]
        if text.strip():
            out.append((pos + len(text) - len(text.lstrip()), text.strip(), m.group() if m else ""))
        pos = m.end() if m else end
    return out


def unquote(word: str) -> str:
    """"cat" や \\cat を cat にする。閉じていない引用符の語（引用文の切れ端）はそのまま返す。"""
    if word.count('"') % 2 or word.count("'") % 2:
        return word
    return re.sub(r"[\"'\\]", "", word)


def split_words(segment: str, quoted: bool = False):
    """(語のリスト, 入力リダイレクトのパス, 標準出力がファイルに行くか)。リダイレクトは語から外す。
    quoted（引用文の途中から始まる切れ端）では、語の引用符を外さない。"""
    words, inputs, to_file, redirect, shown = [], [], False, "", False
    spans = [m.span() for m in QUOTED.finditer(segment)]
    for m in re.finditer(REDIRECT.pattern + r"|[^\s<>&]+|&", segment):
        tok = m.group()
        if REDIRECT.fullmatch(tok):
            redirect = tok
            shown = any(a <= m.start() < b for a, b in spans)   # "a -> b" の > は文字で、行き先ではない
            continue
        word = tok if quoted else unquote(tok)
        if not redirect:
            words.append(word)
        elif redirect.lstrip("0123456789") in ("<", "<>"):
            inputs.append(word)
        elif not shown and re.match(r"1?>|&>", redirect) and not (redirect.endswith(">&") and word == "1"):
            # 標準出力の行き先は最後の指定で決まる。`>&2` は画面、`>&file` と `&> file` はファイル
            to_file = not re.match(r"/dev/(stdout|stderr|tty|fd/)", word) and not (
                redirect.endswith(">&") and re.fullmatch(r"[\d-]+", word))
        redirect = ""
    return words, inputs, to_file


def skip_options(words, i: int, with_value: str) -> int:
    """i から並ぶオプション（値を取るものは値も）を飛ばした位置。"""
    while i < len(words) and words[i].startswith("-"):
        opt = words[i]
        i += 1
        if opt == "--":
            break
        takes = re.match(rf"-[^-{with_value}]*[{with_value}]$", opt) if with_value else None
        if takes or opt in LONG_WITH_VALUE:
            i += 1
    return min(i, len(words))


def resolve(segment: str, quoted: bool = False):
    """(実行コマンド名, 引数, 入力リダイレクトのパス, 標準出力がファイルに行くか)。VAR=value の前置き・$( の残骸・シェルのキーワード・
    ラッパーは読み飛ばす。env は後ろにコマンドが無いときだけ env と返す。"""
    words, inputs, to_file = split_words(segment, quoted)
    i = 0
    while i < len(words):
        word = words[i].lstrip("$({`")
        i += 1
        if not word or word in KEYWORDS or ASSIGN.match(word):
            continue
        name = word.rsplit("/", 1)[-1]
        if name not in WRAPPERS:
            return name, words[i:], inputs, to_file
        j = skip_options(words, i, WRAPPERS[name])
        if name == "command" and any(re.match(r"-[pvV]*[vV]", w) for w in words[i:j]):
            return name, words[j:], inputs, to_file   # command -v は名前を調べるだけ
        if name == "timeout":
            j += 1
        while name == "env" and j < len(words) and "=" in words[j]:
            j += 1
        if j >= len(words):
            return name, [], inputs, to_file
        i = j
    return "", [], inputs, to_file


def is_secret_path(path: str) -> bool:
    """機密ファイルのパスか。テンプレート類の除外は、機密らしい名前の要素ごとに見る
    （パスのどこかに .example や .template があるだけでは外さない）。"""
    if not SECRET_FILE.search(path):
        return False
    hits = [p for p in os.path.normpath(path).split("/") if SECRET_FILE.search(p)]
    return any(not SAFE_FILE.search(p) for p in hits or [path])


def is_safe_env_name(name: str) -> bool:
    return bool(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name)) and not SECRET_VAR.match(name.upper())


def secret_refs_exposed(segment: str) -> str | None:
    """セグメント内でシークレット変数が「値が出る形」で参照されていれば、その名前を返す。"""
    # ${VAR...} 形式
    for m in re.finditer(r"\$\{([^}]*)\}", segment):
        body = m.group(1)
        if body.startswith("#"):          # ${#VAR} = 長さ。値は出ない
            continue
        name = re.split(r"[:\-+?#%/\[]", body)[0]
        if not SECRET_VAR.match(name):
            continue
        if re.match(rf"^{re.escape(name)}:\+", body):   # ${VAR:+SET} = 値は出ない
            continue
        return name
    # $VAR 形式（波括弧なし）は常に値が出る
    for m in re.finditer(r"\$([A-Za-z_][A-Za-z0-9_]*)", segment):
        if SECRET_VAR.match(m.group(1)):
            return m.group(1)
    return None


def inside_substitution(cmd: str, pos: int) -> bool:
    """pos が $( ... ) の内側か（＝出力が変数に取り込まれ、画面には出ない）。"""
    before = cmd[:pos]
    return before.count("$(") > before.count(")") or before.count("`") % 2 == 1


def check_segment(seg: str, captured: bool, quoted: bool = False) -> None:
    """1 つのコマンドを検査する。captured は出力が $( ) に取り込まれて画面に出ないか、
    quoted は引用文の途中から始まる切れ端か（検索式の `|env)|` を (env) の終わりと読まないため）。"""
    name, args, inputs, to_file = resolve(seg if captured or quoted else seg.rstrip(")` \t"), quoted)

    # 1) 値を出すコマンドにシークレット変数を渡している
    if name in DUMPERS:
        var = secret_refs_exposed(seg)
        if var:
            deny(f"${var} の値が画面（transcript）に出ます: {seg[:80]}")

    # 2) 環境変数の表示。秘密らしくない名前だけを指定した printenv は通す
    if name == "printenv":
        names = [a.strip("\"'`)") for a in args if not a.startswith("-")]
        if not names or not all(is_safe_env_name(n) for n in names):
            deny("printenv は環境変数の値を画面に出します。秘密でない変数は printenv 名前 の形なら読めます。")
    if name == "env" and not to_file:
        deny("env の裸実行は環境変数の値を画面に出します。")

    # 3) 機密ファイルの表示。リダイレクト先（`> file`）は書き込みなので対象外
    if name in FILE_READERS:
        for arg in args + inputs:
            if is_secret_path(arg):
                deny(f"機密ファイルの中身を画面に出そうとしています: {arg}")

    # 4) Keychain から値を取り出す（コマンド名を引用符で囲んだ形など。そのままの形は check_bash の正規表現で見る）
    if name == "security" and re.match(r"find-(generic|internet)-password$", (args or [""])[0]):
        if any(re.match(r"-[A-Za-z]*[wg]", a) for a in args[1:]):
            deny("security の -w / -g は Keychain の値を画面に出します。")

    # 5) 1Password の値取得が、コマンド置換の外にある（$( ) の中なら出力は変数に入るので安全）
    #    実行コマンド名で判定する（`ls .../op` を実行と誤読しないため）。
    #    ssh 越しのリモート実行までは追わない（コマンド名が ssh になり検査対象外）。
    if name == "op" and not captured:
        sub = args[skip_options(args, 0, ""):]
        if sub[:1] == ["read"]:
            deny("op read の出力がそのまま画面に出ます。")
        if sub[:2] == ["item", "get"] and ("--fields" in seg or "--reveal" in seg):
            deny("op item get --fields / --reveal の出力がそのまま画面に出ます。")


def check_captured(inner: str) -> None:
    """取り込んだ出力がそのまま出る $( ) の中身を検査する。変数に入れた名前の printenv は秘密か分からないので通す。"""
    for _, seg, _ in split_segments(inner):
        if not re.match(r"printenv\s+\W*\$", seg):
            check_segment(seg, False)


def check_bash(cmd: str) -> None:
    cmd, posted = mask_gh_text(cmd.replace("\\\n", "  "))
    for inner in posted:   # gh の投稿に埋め込んだ出力は GitHub に載る
        check_captured(inner)
    for pos, seg, sep in split_segments(cmd):
        captured = inside_substitution(cmd, pos)
        quoted = bool(cmd.count('"', 0, pos) % 2 or cmd.count("'", 0, pos) % 2)
        check_segment(seg, captured, quoted)
        # echo "$(cat .env)" のように、取り込んだ出力をそのまま表示する形。パイプやファイルに渡すなら画面に出ない
        name, _, _, to_file = resolve(seg)
        if name in ECHOERS and not captured and not to_file and sep != "|":
            for m in re.finditer(r"\$\(([^()]*)\)|`([^`]*)`", seg):
                check_captured(m.group(1) or m.group(2) or "")

    # 4) Keychain から値を取り出す
    if re.search(r"security\s+find-(generic|internet)-password[^|;&]*\s-[wg]", cmd):
        deny("security の -w / -g は Keychain の値を画面に出します。")


def check_read(path: str) -> None:
    # 判定はファイル名（最後の要素）だけで行う。親ディレクトリ名では止めない。
    # Read は `.env/`・`.env/.`・`.env/foo/..` のようなパスでもファイルを読むので、
    # 字句として正規化（末尾の `/`・`.`・`..` を解く）してから取り出す。
    name = os.path.basename(os.path.normpath(path)) if path else ""
    if name in ("", ".", ".."):
        return
    if SECRET_FILE.search(name) and not SAFE_FILE.search(name):
        deny(
            f"機密ファイルを Read すると中身が transcript に載ります: {path}\n"
            "値を含まないファイルの誤検知なら、利用者に hook の環境変数 CAPABILITY_REGISTRY_SECRET_GUARD=off を相談する。"
        )


def main() -> None:
    data = json.load(sys.stdin)
    if not isinstance(data, dict):
        raise ValueError("入力が JSON のオブジェクトでない")
    tool, ti = data.get("tool_name"), data.get("tool_input")
    if tool not in ("Bash", "Read", "NotebookRead"):
        return
    key = "command" if tool == "Bash" else "file_path"
    value = ti.get(key) if isinstance(ti, dict) else None
    if isinstance(value, str):
        check_bash(value) if tool == "Bash" else check_read(value)
    elif tool != "NotebookRead":
        raise ValueError(f"{tool} の {key} が文字列でない")


if __name__ == "__main__":
    main()
