# Workflow に直接書かれた Fable の指定を止める hook

## 目的

Workflow の実行役に Fable を指定する誤りを、実行前に防ぐ。

守備範囲: Claude Code の Workflow 呼び出しの `script` または `scriptPath` が指すファイルの本文。

## 壊してはいけない決まり

- Workflow を PreToolUse で検査し、本文の `model` に `fable` または `claude-fable-…` が文字のまま指定されていれば拒否する。引用符・大文字小文字・空白・キーの引用の有無によらない。実行役には `sonnet` または `opus`、決める役には `model` を省いて `agentType: 'dev-workflow:decider'` を指定するよう案内する。決める役を併記しても、本文に Fable の指定があれば拒否する。 テスト: plugins/dev-workflow/tests/agent-model-guard.bats「workflow: a literal fable model in the script is denied」 テスト: plugins/dev-workflow/tests/agent-model-guard.bats「workflow: registered in hooks.json」
- Fable の指定が無ければ何も出さず通す。別モデル、決める役の種別だけの指定、Fable という語だけを含む文章も通す。 テスト: plugins/dev-workflow/tests/agent-model-guard.bats「workflow: other models, the decider type and prose about Fable pass」
- `scriptPath` のファイルが読めなければ、標準エラーに効いていない旨を 1 行出し、終了コード 1 で操作は通す。`DEV_WORKFLOW_MODEL_GUARD=off` では調べず通す。 テスト: plugins/dev-workflow/tests/agent-model-guard.bats「workflow: scriptPath is read; an unreadable one passes with a notice」

## 守らないもの

- 変数・式を経由した Fable の指定と、名前だけで呼ぶ保存済み Workflow の本文
- 本文中のコード例と実際の指定の区別。プロンプトやコメントの `model: "fable"` も誤って止まる。 テスト: plugins/dev-workflow/tests/agent-model-guard.bats「workflow: a literal fable model in the script is denied」

## 入口

- plugins/dev-workflow/scripts/agent-model-guard.sh
