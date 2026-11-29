# Design

## Context

動機は proposal.md を参照。`scripts/sync.sh:82-122` は CLI / jq / manifest 検査後、list → 対象選択 → upgrade → 結果検証を同期的に行う。CLI の stdout は JSON として変数へ取り込み、stderr は利用者へ流れる。失敗は警告と非0にし、後続の配線を続ける。

## Goals / Non-Goals

- Goals: 実際に CLI を呼ぶ直前と結果確定時に、現在の段階を短い行で知らせる。
- Non-Goals: git pull、時間上限、CLI / 配線の順序、選択条件、終了コード、中断時のシグナル処理を変更しない。スピナー、定期通知、追加依存も導入しない。

## Decisions

1. **出す先は stderr。** 既存警告と同じ診断先であり、stdout を利用する呼出元や CLI の JSON 取り込みへ進捗を混ぜないため。stdout 案は採らない。
2. **非端末でも同じ行を出す。** cron 等のログにも待ちの段階を残し、TTY 判定で原因が消えることを避けるため。端末限定表示は採らない。Ctrl-C は手動実行時の操作案内であり、非端末での中断機構は追加しない。
3. **list と upgrade の表示を分ける。** 対象登録は list 後にしか分からず list 自体も待ちうるため、list 前から「更新中」と断定する案や、upgrade 前まで無表示にする案は採らない。
4. **空出力検査を経路別に変える。** 成功・対象なしは意図して stderr が増えるため `tests/codex-sync.bats:62,94` の全出力空検査を stdout 空＋必要通知＋不要通知なしへ置き換える。CLI 不在の75行目は全出力空を維持し、jq / manifest エラーでは待ち表示なしを追加検証する。

表示内容（以下と同義の文でよい。すべて `[harness-sync]` で始まる）:

| 位置 | 表示 |
| --- | --- |
| CLI / jq / manifest 検査成功後、list 呼出直前 | Codex marketplace の更新対象を確認中です（配線はこのあと。止めるには Ctrl-C） |
| list 検証と選択後、対象なしで return する直前 | Codex marketplace の確認が完了しました（更新対象なし。配線へ進みます） |
| 対象あり、upgrade 呼出直前 | Codex marketplace を更新中です: `<name>`（配線はこのあと。止めるには Ctrl-C） |
| upgrade の終了コードと JSON / errors 検証成功後 | Codex marketplace の更新が完了しました: `<name>`（配線へ進みます） |
| list / upgrade / JSON 検証の失敗 | 既存警告をそのまま使用。成功表示は出さない |

開始行は CLI のコマンド置換の外へ直接出す。これにより CLI が返らなくても利用者に届く。対象なしでも確認開始・終了の2行は必要な list 待ち通知であり、upgrade の不要な開始・成功表示は出さない。CLI 不在、jq 不在、manifest 不正は list に到達しないので待ち表示を出さない。

## Risks / Trade-offs

- 非端末のログ量が成功時3行、対象なし2行増える → 一度ずつの通知に限定し、反復表示や TTY 制御文字は使わない。
- 確認中に Ctrl-C で止めると完了表示は無い → 未完了を成功と見せず、既存の中断動作を保つ。終了通知の対象は結果を返した成功・失敗である。
- 最終出力だけのテストでは「待ち前」を証明できない → 一時領域内のゲートで fake CLI を list / upgrade の各入口に留め、解放前の stderr と未配線を確認する。固定 sleep の速さで順序を判定せず、テスト失敗時もプロセスとゲートを後片付けする。

## Migration Plan

R1 後に実装・一時 HOME のテスト・既存変更記録の追記を行う。配布時のデータ移行は不要。戻す場合は表示と対応テストの変更を revert する。前 change の archive は編集しない。
