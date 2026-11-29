# Tasks

## 1. 待ち表示と対応検証・変更記録

- [x] 1.1 design の配置で確認中・対象なしの確認完了・更新中・更新完了を stderr に追加する。開始行には配線があとであることと Ctrl-C を含め、CLI / jq / manifest 検査前や失敗後に不要な進捗・成功表示が出ないことを 1.2 / 1.3 のテストで確かめる。git pull・時間上限・シグナル処理・同期順序を変えない。触る範囲: scripts/sync.sh:42-45（利用コメント）、scripts/sync.sh:80-122（sync_codex）
- [x] 1.2 fake CLI に一時領域内の待機ゲートを設け、list と upgrade のそれぞれを返す前に開始通知・配線順序・Ctrl-C 案内が stderr へ出ていること、成功通知がまだ無いことを検証する。解放後は更新完了と配線を確認する。stdout / stderr を別ファイルへ出す非端末実行を使い、固定 sleep 依存を避け、失敗時も子プロセスとゲートを後片付けする。`bats tests/codex-sync.bats` が成功すること。触る範囲: tests/codex-sync.bats:3-68（fixture / fake CLI / 成功検証、新ケースもここへ追加）
- [x] 1.3 成功・対象なしの全出力空検査を stdout 空と経路ごとの通知検査に置き換え、繰返し時も確認→更新→完了が各1回であることを確認する。CLI 不在の全出力空検査は維持する。jq / manifest エラーは待ち表示なし、対象なし/local/他名の Git は確認だけで upgrade と更新表示なし、list / upgrade 非0・不正JSON・errors非空は既存警告と非0・配線続行・成功表示なしを検証する。`bats tests/codex-sync.bats` が成功すること。触る範囲: tests/codex-sync.bats:42-46（失敗検証）、tests/codex-sync.bats:56-135（成功・省略・異常ケース）、tests/rules-sync.bats（Codex を検出しない隔離 fixture と追加検査。既存の全出力空検査8件は維持）
- [x] 1.4 既存 changes/1865.md に通知の開始/完了・stderr・非端末・対象なし時の扱いと実際の検証結果を追記し、design と一致することを確認する。触る範囲: plugins/dev-workflow/changes/1865.md:1-11

## 2. 既存同期との結合確認

- [x] 2.1 `sh -n scripts/sync.sh`、`bats tests/codex-sync.bats tests/rules-sync.bats tests/marketplace-sync.bats`、`git diff --check` を実行し exit 0 を確認する。一時 HOME の実 CLI 2件も skip なしで成功し、キャッシュ更新・設定保持・既存配線が保たれることを確認する。実ホームは変更しない。触る範囲: scripts/sync.sh:80-122、tests/codex-sync.bats:1-210、tests/rules-sync.bats（隔離 fixture と追加検査・検証）、tests/marketplace-sync.bats（検証のみ）

## Workflow follow-up

- この spec 工程では上の実装・テスト・変更記録に着手せず、新 change の R1 を受ける。実装は記録先の APPROVE 確認と本体の再開指示後。
- 完了後の archive と PR/ゲート更新は本体の後続工程に従う。前 change の archive は編集しない。
