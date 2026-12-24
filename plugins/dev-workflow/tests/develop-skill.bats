#!/usr/bin/env bats
#
# develop スキル（本体＝オーケストレータ）の機械で読める部分の検証（issue #203）
#
# frontmatter の形・スクリプトのソース・予算ファイルとの一致・参照先の実在だけを見る。
# 手順の文が書いてあるかは確かめない（#2307）。
#
# spec: dev-workflow-develop

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SKILL="${PLUGIN_DIR}/skills/develop/SKILL.md"
}

frontmatter() { awk 'NR==1 && /^---$/{f=1; next} f && /^---$/{exit} f' "$SKILL"; }

@test "skill: develop SKILL.md exists and the old issue-only skill dir is gone" {
  [ -f "$SKILL" ]
  [ ! -e "${PLUGIN_DIR}/skills/github-""issue" ]
}

@test "frontmatter: name is develop and version is at least 2.0.0" {
  frontmatter | grep -q '^name: develop$'
  v="$(frontmatter | awk -F': ' '/^version:/{print $2; exit}')"
  [ -n "$v" ]
  printf '2.0.0\n%s\n' "$v" | sort -V -C
}

@test "token budget: measurement is not placed in the Codex adapter reference" {
  run grep -F 'pr-token-budget' "${PLUGIN_DIR}/scripts/codex-worker.py"
  [ "$status" -eq 1 ]
}

@test "startup reads: the 3 files named in SKILL.md match the startup budget file (#1902)" {
  budget="${PLUGIN_DIR}/../../tests/develop-startup-budget.txt"
  core="$(sed '/<!-- startup-core-end -->/,$d' "$SKILL")"
  while read -r path _; do
    printf '%s\n' "$core" | grep -qF "\`$path\`"
  done < "$budget"
  [ "$(wc -l < "$budget" | tr -d ' ')" -eq 3 ]
}

@test "ci-watch.md references under skills resolve from the document location (#1917)" {
  run python3 -B - "$PLUGIN_DIR" <<'PY'
import re, sys
from pathlib import Path
plugin = Path(sys.argv[1]).resolve()
root = plugin.parent.parent
pat = re.compile(r'(?:\]\(|`)([^`()\s]*/ci-watch\.md)(?:#[^`)\s]*)?(?:\)|`)')
bad = []
for doc in sorted((plugin / 'skills').rglob('*.md')):
    for n, line in enumerate(doc.read_text().splitlines(), 1):
        for ref in pat.findall(line):
            if not (doc.parent / ref).is_file():
                bad.append(f'{doc.relative_to(root)}:{n}: {ref}')
print('\n'.join(bad))
sys.exit(1 if bad else 0)
PY
  echo "$output"
  [ "$status" -eq 0 ]
}
