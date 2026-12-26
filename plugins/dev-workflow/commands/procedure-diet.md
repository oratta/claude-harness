---
name: procedure-diet
description: 手順書の見直しを計画する（procedure-diet スキルを起動する）
allowed-tools: Read, Bash, Grep, Glob, Agent, SendMessage
---

`procedure-diet` スキルの薄いラッパー。手順の正本は **`skills/procedure-diet/SKILL.md` の 1 箇所にのみ存在する**。このコマンドはそれを Read tool で読み込み、その指示に従ってメインセッションでそのまま実行する。引数 `$ARGUMENTS` は見直しの対象（ディレクトリかファイルの並び）。引数なしなら対象は develop の手順書。

**Skill tool は使わないこと。** この command は既に「ユーザーが起動した slash command」なので、Read tool で SKILL.md を読み込み、この command の frontmatter（`allowed-tools`）の範囲でインライン実行する。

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

見つかった SKILL.md を Read で読み、手順 1 から始める。エピックと子 issue の作成は、手順 7 で主の OK を受けてからにする。
