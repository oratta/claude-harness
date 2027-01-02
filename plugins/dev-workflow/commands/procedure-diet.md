---
name: procedure-diet
description: 手順書の見直しを計画する（procedure-diet スキルを起動する）
allowed-tools: Read, Bash, Grep, Glob, Agent, SendMessage
---

`procedure-diet` スキルの薄いラッパー。手順の正本は `skills/procedure-diet/SKILL.md`。引数 `$ARGUMENTS` は見直しの対象。この command はユーザーがすでに起動した slash command なので、Skill tool を重ねて呼ばず、SKILL.md を Read して frontmatter（`allowed-tools`）の範囲でそのまま実行する。

## ファイル特定

```bash
plugin_root="${CLAUDE_PLUGIN_ROOT}"
DW_NG=; if [ -n "${ZSH_VERSION:-}" ] && command -v setopt >/dev/null 2>&1 && [[ ! -o nullglob ]]; then setopt nullglob; DW_NG=1; fi
for dir in \
  "${plugin_root:+$plugin_root/skills/procedure-diet}" \
  ~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/dev-workflow/skills/procedure-diet \
  ~/.claude/plugins/marketplaces/*/plugins/dev-workflow/skills/procedure-diet \
  ~/.claude/plugins/installed/*/dev-workflow/skills/procedure-diet; do
  [ -n "$dir" ] && [ -f "$dir/SKILL.md" ] && echo "$dir/SKILL.md" && break
done
if [ -n "$DW_NG" ]; then unsetopt nullglob; fi
unset DW_NG
```

見つかった SKILL.md を読み、手順 1 から始める。
