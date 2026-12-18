---
type: regex
target:
  source: file
  path: test.sh
pattern: 'a\\n\\nb\\n[^\n]*\n[\s\S]*=\s*"?3"?\s*\]'
match: not_contains
---
