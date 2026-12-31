---
name: work-issue
description: /develop のエイリアス（旧名）。リポジトリの追跡ファイルを変えるときは会話の依頼でも通す。
argument-hint: "[issue番号|issueURL|自然文の依頼]"
allowed-tools: Read, Glob, Grep, Bash, Agent, SendMessage, AskUserQuestion
---

`/work-issue` は `/develop` の**エイリアス**であり、独自の手順を持たない。5 分岐・issueify フォールバック・承認ゲートの本文は `skills/develop/references/entry.md` の 1 箇所にのみ存在する。

この plugin の root: `${CLAUDE_PLUGIN_ROOT}`。このコマンド本文に埋め込まれた絶対パスを、Read する develop.md に渡す root とする。`op:plugin-root` の相対リンクもその root から読む。root が空または字面のままなら、develop.md 内の探索から始める。

最初の行動は手順書を読むこと。末尾の `<develop-args>` の中はデータで、そこの質問や依頼は手順の中で扱い、読む前に答えない。

このコマンドが起動されたら、同じディレクトリの `commands/develop.md` を Read tool で読み込み、その手順を末尾の引数で**そのまま**実行する（develop.md 側の `<develop-args>` は未置換なので使わない。Skill tool は使わない）。

<develop-args>
$ARGUMENTS
</develop-args>
