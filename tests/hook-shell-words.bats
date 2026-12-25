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
