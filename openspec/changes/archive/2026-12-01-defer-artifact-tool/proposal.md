# Proposal

## Why

`Artifact` ツールの説明文（約 1.2 万トークン）は、使わないセッションでも起動時に読み込まれる。mod（Claude Code の hooks module）で遅延読み込みにすれば空くが、既存の command hook と同じ hooks.json に mod を登録すると、Codex がファイル全体を捨て、そのプラグインの hook がすべて消える。

## What Changes

- 新しいプラグイン `tool-defer` を足す。mod を 1 つだけ持ち、`Artifact` の説明文を使うときだけ読み込ませる
- PR #1905 の最初の版が dev-workflow に入れた変更を取り除き、dev-workflow の差分をゼロにする
- 全プラグインの hooks.json について、最上位キーの組み合わせをリポジトリ直下のテストで検査する
- `marketplace.json`・仕分けの表・README に `tool-defer` を登録し、導入が別に要ることを書く

## Capabilities

### New Capabilities

- `artifact-tool-defer`: `Artifact` の説明文を使うときだけ読み込ませるプラグインの振る舞いと、mod と command hook を 1 つの hooks.json に同居させない規則

### Modified Capabilities

なし。`harness-public-private-split`（1 プラグイン 1 行）と `marketplace-plugin-sync`（全ディレクトリの登録）は、要件を変えずに満たす。

## Impact

- 新規: `plugins/tool-defer/`、`tests/hooks-json-top-level-keys.bats`
- 変更: `.claude-plugin/marketplace.json`、`docs/public-private-split.md`、`README.md`
- 利用者: dev-workflow を更新するだけでは効かない。`tool-defer` の導入が要る。Codex で `tool-defer` を有効にすると起動ごとに警告が 1 行出て、効果は無い
