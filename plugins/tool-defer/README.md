# tool-defer

Claude Code の `Artifact` ツールの説明文（約 1.2 万トークン）を起動時に読み込まず、使うときだけ読み込ませるプラグイン。mod（Claude Code の hooks module）を 1 つだけ持ち、`tool.describe` で `Artifact` に遅延の印を付ける。`Artifact` を使わないセッションでは、その分だけ起動直後の文脈が空く。

## 導入

```bash
/plugin install tool-defer@oratta-claude-harness
```

`dev-workflow` を更新しただけでは入らない。

## Artifact を使うとき

`ToolSearch` で `Artifact` を読み込んでから、今までどおり呼ぶ。読み込んだ時点で説明文の分の文脈を使う。

## 動く環境

- Claude Code 専用。Codex で有効にすると、起動ごとに hooks.json を読めない旨の警告が出るだけで、効果は無い（他のプラグインの hook は影響を受けない）
- `--bare` や mod に対応しない版など、mod が読み込まれないときは、従来どおり `Artifact` の説明文が起動時に入る

## 開発

mod と command hook を 1 つの `hooks.json` に置かない。Codex は最上位の `modules` を知らないキーとして拒否し、そのファイルの hook をすべて捨てる。リポジトリ直下の `tests/hooks-json-top-level-keys.bats` が検査する。
