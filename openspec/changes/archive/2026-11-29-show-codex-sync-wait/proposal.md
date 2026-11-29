# Proposal

## Why

Codex marketplace list / upgrade が返るまで `sync.sh` の配線は始まらず、現在はその理由が画面に出ない。#1865 の追加受け入れ条件と主の返事に従い、待ちの理由・配線との順序・中断方法・終了を利用者へ伝える。

## What Changes

- list 前に更新対象の確認中、対象 Git 登録がある場合は upgrade 前に更新中と知らせ、配線はそのあとであることと Ctrl-C を案内する。
- 成功時は更新完了、対象なしは確認完了と更新省略を表示する。失敗時は既存警告で終了を伝える。
- stderr に非端末でも表示し、CLI 不在時や list を呼ぶ前の前提エラーでは待ち表示を出さない。
- 一時 HOME のテストで表示の順序と経路を検証し、変更記録へ追記する。

## Capabilities

### New Capabilities

なし。

### Modified Capabilities

- `codex-marketplace-sync`: list / upgrade の待ちと終了を通知する要件を ADDED で足す。

## Impact

`scripts/sync.sh`、`tests/codex-sync.bats`、`plugins/dev-workflow/changes/1865.md`。git pull の表示・待ち時間上限・同期と配線の順序・終了コードは変えない。archive 済みの change と実ホームには触れない。
