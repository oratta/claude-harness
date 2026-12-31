#!/usr/bin/env bats
# 3 つのプラグインの hooks/shell_words.py（コマンドを読む部品）が同じ中身であること（issue #2328）

@test "shell_words.py is identical in the three plugins" {
  cd "$(dirname "$BATS_TEST_FILENAME")/../plugins"
  cmp dev-workflow/hooks/shell_words.py worktree/hooks/shell_words.py
  cmp dev-workflow/hooks/shell_words.py infra/hooks/shell_words.py
}

@test "quoted text, heredoc bodies and comments are not commands; subshell cd stays inside" {
  cd "$(dirname "$BATS_TEST_FILENAME")/../plugins/dev-workflow/hooks"
  run python3 -I -B - "$PWD" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import shell_words as s
def names(t): return [c.name for c in s.parse(t) if c.name]
def check(got, want): assert got == want, (got, want)
check(names("echo 'a; kill 1' \"b && kill 2\" # it's; kill 3\nls"), ["echo", "ls"])
check(names("cat <<'EOF' > f\nkill 1\nEOF\nls 2>&1 | wc"), ["cat", "ls", "wc"])
check(names("cat <<-EOF\n\tkill 1\n\tEOF\npwd"), ["cat", "pwd"])
check(names("if true; then sudo -n A=1 kill 1; fi; { B=2 rm x; }"), ["true", "kill", "fi", "rm", "}"])
check(names("command -v kill; timeout 5 ls"), ["ls"])
check(names("echo $((1<<2)) \"$(kill 1)\" ${a#b}; ls"), ["echo", "ls"])
check(names("echo 'unclosed; kill 1"), [])
check(names("git commit -m \"$(cat <<'EOF'\n1) don't :( \"a; kill 1; b\"\nEOF\n)\"; ls"), ["git", "ls"])
check(names("while read p; do ls; done < <(ls)\nrm x"), ["read", "ls", "done", "rm"])
check([(c.name, c.piped) for c in s.parse("a |\n b\nc") if c.name], [("a", False), ("b", True), ("c", False)])
check([(c.name, d) for c, d in s.with_cwd(s.parse("(cd /a; ls); pwd; cd b && ls; cd $X; ls"), "/w") if c.name in ("ls", "pwd")],
      [("ls", "/a"), ("pwd", "/w"), ("ls", "/w/b"), ("ls", None)])
PY
  echo "$output"
  [ "$status" -eq 0 ]
}

# 本文のうち 1 行だけを変え、その行で本文が終わるかを、場合ごとに確かめる（PR #2367 のレビューの一覧）
@test "a heredoc ends only at a line that equals the tag, at top level and inside substitutions" {
  cd "$(dirname "$BATS_TEST_FILENAME")/../plugins/dev-workflow/hooks"
  run python3 -I -B - "$PWD" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import shell_words as s
places = {"top": "cat %s\n%s\n", "dollar": "git commit -m \"$(cat %s\n%s\n)\"\n", "bare": "git add $(cat %s\n%s\n)\n",
          "process": "diff <(cat %s\n%s\n) f\n", "nested": "echo $(echo $(cat %s\n%s\n))\n"}
tags = {"EOF": "EOF", "'EOF'": "EOF", '"EOF"': "EOF", "\\EOF": "EOF", "'E-1.x y'": "E-1.x y", "E-1.x": "E-1.x"}
lines = ["%s", "\t%s", "\t\t%s", " %s", "%s ", "%s\t", "\t%s ", "x%s", "%sx", "%s)", "%s )"]
bad = []
def check(label, text, want):
    got = [c.name for c in s.parse(text) if c.name]
    if got != want: bad.append((label, got, want))
for place, form in places.items():
    first = form.split()[0]
    for op in ("<<", "<< ", "<<-", "<<- "):
        for written, tag in tags.items():
            for line in lines:
                ends = line == "%s" or ("-" in op and line in ("\t%s", "\t\t%s"))
                like, label = line % tag, (place, op, written, line)
                if ends:  # この行で終わる。空の本文でも、引用符や括弧のある本文でも
                    for body in ("", "don't ) kill 1; $( \"\n"):
                        check(label, "a; " + form % (op + written, body + like) + "z", ["a", first, "z"])
                else:  # まだ本文。このあとの行もコマンドと読まない
                    check(label, "a; " + form % (op + written, like + "\ndon't ) kill 1\n; kill 2\n" + tag) + "z", ["a", first, "z"])
    check((place, "two"), "a; " + form % ("<<A; cat <<-'B'", "it's\nB\nA\nA\n) kill 1\n\tB") + "z",
          ["a", "cat", "cat", "z"] if place == "top" else ["a", first, "z"])
check("comment", "a $(ls # don't )\n); z", ["a", "z"])
check("shift", "a $((x<<y)) $(echo $((1 <<\n2)) ${b#c} ${d/#e/f}) $(cat <<<x\n); z", ["a", "z"])
# (( 式 )) のシフトと、語の途中の # は、ヒアドキュメントやコメントではない。( ( で始まる入れ子の丸括弧は、今までどおり読む
check("arith", "a $( (( x = 1<<y ))\necho \"$x\"\n); z", ["a", "z"])
check("arith2", "a $(for ((i=0; i < 1<<n; i++))\ndo b; done); z", ["a", "z"])
check("arith3", "(( x = 1<<y ))\nz\nfor ((i=0; i<1<<n; i++)); do b; done\nz", ["z", "for", "b", "done", "z"])
check("parens", "((a); b)\n$((a) | b); z", ["a", "b", "z"])
check("hash", "a $(ls x\\ #y b#c '#'# \"d\"#e); z", ["a", "z"])
check("comments", "a $(# don't )\nls;# it's )\nls &&  # isn't )\n ls); z", ["a", "z"])
check("after body", "a $(cat <<E\nx\nE\n# don't )\nls \\\n # it's )\n); z", ["a", "z"])
check("parens comment", "((a) # don't\n b); z", ["a", "b", "z"])
check("backtick", "a $(ls `b \\`c\\``) `d \\`e\\``; z", ["a", "z"])
for b in bad: print(b)
assert not bad
PY
  echo "$output"
  [ "$status" -eq 0 ]
}
