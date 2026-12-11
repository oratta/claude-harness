---
name: develop
description: 標準開発ワークフロー（develop スキル）を起動する。issue があればそれを記録先に、無ければ Draft PR を記録先にして進める（issue を切るのは追跡・キュー・議論が要るときだけ）。リポジトリの追跡ファイルを変えるときは会話の依頼でも必ず通す。
argument-hint: "[(--profile NAME [--profile-file PATH] | --account NAME --model MODEL) (--account-home NAME=PATH… | --account-home-file PATH) [--executor codex]] [issue URL | request]"
allowed-tools: Read, Glob, Grep, Bash, Agent, SendMessage, AskUserQuestion
---

# develop

この plugin の root: `${CLAUDE_PLUGIN_ROOT}`（コマンド本文に埋め込まれた絶対パス）。`/work-issue` から Read された場合は work-issue 側に埋め込まれた root を引き継ぐ。この root から `references/develop-operations.md` を読み、下の [op:plugin-root](../references/develop-operations.md#op-plugin-root) の相対リンクも同じ root 内で解決する。

root が空または字面のままで未置換なら、対応ファイルを読む前に下の探索を実行できる。既に呼び出し元の絶対パスがある場合はそれを使い、再探索しない。発見した `skills/develop/SKILL.md` の実体の3階層上を root とし、そこから `references/develop-providers/claude.md` を読む。

```bash
plugin_root="${CLAUDE_PLUGIN_ROOT}"
case "$plugin_root" in /*) ;; *) plugin_root= ;; esac
DW_NG=; if [ -n "${ZSH_VERSION:-}" ] && command -v setopt >/dev/null 2>&1 && [[ ! -o nullglob ]]; then setopt nullglob; DW_NG=1; fi
for dir in \
  "${plugin_root:+$plugin_root/skills/develop}" \
  ~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/dev-workflow/skills/develop \
  ~/.claude/plugins/marketplaces/*/plugins/dev-workflow/skills/develop \
  ~/.claude/plugins/installed/*/dev-workflow/skills/develop; do
  [ -n "$dir" ] && [ -f "$dir/SKILL.md" ] && echo "$dir/SKILL.md" && break
done
if [ -n "$DW_NG" ]; then unsetopt nullglob; fi
unset DW_NG
```

実行先オプションの有無を問わず [op:plugin-root](../references/develop-operations.md#op-plugin-root) のClaude対応で同じpluginの `skills/develop/SKILL.md` を特定し、Read toolで本文をインライン実行する。Skill tool は使わない。

引数 `$ARGUMENTS` は [共通入口](../skills/develop/references/entry.md) へそのまま渡す。5分岐・PR照会・issueifyフォールバック・承認は共通入口だけに置く。`references/codex-develop.md` と、明示指定時だけ `references/codex-develop-explicit.md` も読む。実行モードの既定はinteractiveで、判定は共通入口とSKILLに従う。Wを起こすかはSKILLの3基準で。

引数 (`$ARGUMENTS`) の内容: $ARGUMENTS
