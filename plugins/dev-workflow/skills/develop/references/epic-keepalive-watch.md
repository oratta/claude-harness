# 停止中の子への声かけ（親専用）

予約文・受信契約・child-log は `references/epic-keepalive.md`、固定文・返事の型はプラグイン直下 `references/child-cache-keepalive.json` を読む。

通常の `wait --watch-stopped` は、止まった発言の uuid（`stop_uuid`）か主の返事待ちの停止記録があり未回答、stop=stopped-seen で、[op:cache-keepalive](../../../references/develop-operations.md#op-cache-keepalive) の子 CLI 別の送信窓に入る子だけへ送る。止まった時刻（`stop_at`。空なら記録の作成時刻）から `EPIC_DISPATCH_OWNER_WAIT_SEC` 秒（既定 43200 秒。wait上限と同じ）未満。会話量による再起動対象・計測不能・複数セッション・前の声かけ未回答・実際の回答ありは除外。

既存の一意な前景入力待ち・空欄だけへ送り、起動し直さず、入力を消去しない。声かけや異常な返事で停止印・停止コメント・期限基点を延ばさない。期限を過ぎていれば送らず、実際の返事は `references/reply-after-idle.md`「そのまま送るか、起動し直すか（子）」へ。

失敗はstderrに残し次の通常ポーリングへ。子の発言を判定せず、声かけの返事で作業を進めない。一回確認（`--interval 0 --timeout 0`）と片付け待ちだけの wait では送らない。親timeout後の同じwaitの一回の掛け直しは `references/epic-loop.md` 手順５に従う。

### 作業待ちの子（#1777）

上の停止済み子の経路とは別に、記録に `turn_state.background_wait`（現世代の終了時に保存した `作業待ち: <id> <開始>` の行）がある作業報告の子へも送る。launcher=orca、入力の送り手が parent か startup、依存待ちでない子だけ。会話は [op:child-log-read](../../../references/develop-operations.md#op-child-log-read) で現世代の一本だけを読み、stop_uuid・停止印・会話量の除外・質問の判定は使わない。最後の通常発言が同じ作業待ちの行と状態行で、その後に入力・元作業の通知・発言が無く、子 CLI 別の送信窓で、前の声かけに返事があれば `background` の固定文を送る。期限の基点は初回開始（`started_at`）だけで、min(43200, `EPIC_DISPATCH_OWNER_WAIT_SEC`) 秒を過ぎたら維持だけをやめ、元作業の通知を待つ。部品を呼ぶ直前に記録と会話を読み直し、変わっていればそのポーリングでは送らない。

作業待ち画面の補助判定は [op:cache-keepalive](../../../references/develop-operations.md#op-cache-keepalive) に従う。限界: 古い作業待ちの記録と待機行が残る場合や、観測から送信までに子が再開した場合は、作業中の子に予約文が届きうる（頻度は未計測）。

### マージ後（停止済み子の実機確認）

背景待機の `skipped busy` は正しい非送信。別の会話15万トークン未満・前景が入力待ち・空欄で通常の声かけ条件を満たす子を選ぶ。候補が無ければ実機確認は未完了。

実機send・返事・cacheの証拠は #1728 / #1732 へ。fixture成功やsend exit 0で代替しない。記録・観測・生ログ保存は `plugins/dev-workflow/changes/1752.md` を確認する。非bypassは実画面未確認・未対応（10件すべてbypass）。認識範囲を広げない。

作業待ちの実測は別に、実エピックの60分超の待ちで、維持一回につき成功リクエスト一回・ツールなし一行応答・自己タイマーなしを実会話ログで照合する。送信試行数・実送信数・誤送信数/試行数を分母付きで #1777 に記録する。fixture や send exit 0 で代替しない。
