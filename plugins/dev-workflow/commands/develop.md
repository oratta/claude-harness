---
name: develop
description: 標準開発ワークフロー（develop スキル）を起動する。issue があればそれを記録先に、無ければ Draft PR を記録先にして進める（issue を切るのは追跡・キュー・議論が要るときだけ）。リポジトリの追跡ファイルを変えるときは会話の依頼でも必ず通す。
argument-hint: "[(--profile NAME [--profile-file PATH] | --account NAME --model MODEL) (--account-home NAME=PATH… | --account-home-file PATH) [--executor codex]] [issue URL | request]"
allowed-tools: Read, Glob, Grep, Bash, Agent, SendMessage, AskUserQuestion
---

# develop

実行先オプションの有無を問わず [op:plugin-root](../references/develop-operations.md#op-plugin-root) のClaude対応で同じpluginの `skills/develop/SKILL.md` を特定し、Read toolで本文をインライン実行する。Skill tool は使わない。

引数 `$ARGUMENTS` は [共通入口](../skills/develop/references/entry.md) へそのまま渡す。5分岐・PR照会・issueifyフォールバック・承認は共通入口だけに置く。`references/codex-develop.md` と、明示指定時だけ `references/codex-develop-explicit.md` も読む。実行モードの既定はinteractiveで、判定は共通入口とSKILLに従う。本体は編集せず、Wが作業する。

引数 (`$ARGUMENTS`) の内容: $ARGUMENTS
