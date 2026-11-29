# Proposal

## Why

#1866 の受け入れ条件を満たす Codex 本体のマージ前検証手順が無く、既存の案内は Claude の `--plugin-dir` を使っている。worktree の版を安全に読み、実際に `$develop` の入口を実行した証拠を、インストール成功や worker の完了と区別して残せるようにする。

## What Changes

- `plugins/dev-workflow/docs/codex-develop.md` に Codex 本体向けの一時 `CODEX_HOME` 手順を加え、`docs/worktree-recovery.md` のマージ前確認からリンクする。
- `provider-compat-update.md` に Codex 本体で一件流す項目と、現在の `claude -p --max-turns` の実効性を確かめる項目を加える。
- 準備手順と安全条件の回帰テスト、`plugins/dev-workflow/changes/1860.md` を追加する。実セッションによる入口の証跡は #1866 に残す。

## Capabilities

### New Capabilities

なし。

### Modified Capabilities

- `manual-codex-develop`: worktree の版を本体へ隔離導入する手順と、開始証拠・provider 更新時の確認契約を追加する。

## Impact

文書・検査・変更記録が対象。CLI、role adapter、hook 実装、profile、常時注入文は変更しない。#1856 の provider 別入口を先取りせず、現 main 由来の `$develop` の開始を測る。#1865 の同期処理も変更しない。plugin manifest に version は追加しない。

記録先は #1866、変更記録のファイル名だけは受け入れ条件どおり `1860.md` とする。PR は #1866 のみを Closes にする。粒度計算と単一 change への容量例外は #1866 のコメント 7255338746 に入力・出力全文を記録済み。
