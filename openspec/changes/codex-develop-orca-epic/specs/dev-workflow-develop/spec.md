## MODIFIED Requirements

### Requirement: child-log は最新の会話ログと子の発言を決まった規則で選ぶ

判定の守備範囲は要件「子への声かけ文と返事の形は一か所の定義を共有する」の「判定要件に共通の守備範囲」に従う。

次の Claude 形式のログ選択・行の規定は、保存した子 CLI が Claude または欄の無い旧記録の場合に適用する。Codex 明示時は保存 account home/cwd/thread と現行 turn を照合した rollout 一本を共用読取口で読み、入力・assistant 本文・発言 ID・時刻・終端を同じ child-log 出力へ対応させなければならない（MUST）。Codex に Claude の entrypoint 条件を要求したり、別 home/最新の別 thread へ倒したりしてはならない（MUST NOT）。対応を確定できなければ既存の unreadable とする。固定文と応答の除外、本当の割込み、主の発言の数え方は正規化したイベントにも同じ意味で適用し、通知・引用・ツール出力・起動指示・予約文を主本人の入力にしてはならない（MUST NOT）。親経由の返事は表示上の主の発言として数えても、本人の承認の真正性は owner-reply-check の別照合を必要とする。

最新の会話ログは、置き場の直下の `*.jsonl`（サブエージェントのものを除く）のうち、`entrypoint` が `cli` の行を持つもの（hook が起動したセッションのログを除く）で、最後の timestamp が最も新しい 1 本でなければならない（MUST）。子の発言は、type が assistant のテキスト（`isSidechain` でも `isApiErrorMessage` でもないもの）である。ただし共通定義の停止済み子向けまたは作業待ち向けの固定文に対応し、その固定文と同じ種類の定義の返事の型に一致する一行の声かけの返事は除く（MUST NOT）。本当の user の割込みや型に合わない assistant で対応を終了し、一般の「了解」や対応しない返事は除外しない（SHALL）。

#### Scenario: 新しい会話ログを選ぶ
- **WHEN** 置き場に最後の timestamp が違う 2 本の `*.jsonl` がある
- **THEN** 最後の timestamp が新しい 1 本のやり取りが出る

#### Scenario: hook が起動したセッションのログを選ばない
- **WHEN** 置き場に `entrypoint` が `cli` の 1 本と、最後の timestamp がより新しい `entrypoint` が別の値の 1 本がある
- **THEN** `entrypoint` が `cli` の 1 本のやり取りが出る

#### Scenario: 質問を声かけの返事で上書きしない
- **WHEN** 子の質問と固定文・正しい一行の返事があり、その往復が繰り返される
- **THEN** 最後の子の発言と timestamp は声かけ前の質問のままである

#### Scenario: 複数行の返事は表示する
- **WHEN** 固定文のあと、型どおりの一行に追加の行を付けた返事が届く
- **THEN** 返事全体を除外せず、従来どおり最後の子の発言に選ぶ。追加の行が新しい質問でも隠さず、正常な往復の質問保持を適用しない

#### Scenario: 本当の発言は隠さない
- **WHEN** 固定文なしの「了解」、固定文と型に合わない新しい質問、固定文のあと主の本当の返事が割り込んだあとの子の発言、がそれぞれ存在する
- **THEN** いずれも従来どおり子の発言として扱い、声かけを理由に隠さない

#### Scenario: 作業待ちの声かけで作業報告を上書きしない
- **WHEN** 子の作業報告のあとに作業待ち向け固定文と対応する正しい一行応答の往復が繰り返される
- **THEN** 最後の子の発言・uuid・発言時刻は元の作業報告のままである。途中の tool_result・meta・ローカルコマンドだけでは固定文と応答の対応を切らない

#### Scenario: 別の種類の応答や対応のない応答は隠さない
- **WHEN** 作業待ち向け固定文のあとに停止済み子向けの型で返す、停止済み子向け固定文のあとに作業待ち向けの型で返す、または固定文なしで作業待ち向けの型を返す
- **THEN** その応答は通常の子の発言として表示する。型違い・複数行の応答や途中の本当の user 入力で対応が終わる既存規則も両方の種類に適用する


#### Scenario: Codex の保存 thread の会話だけを表示する
- **WHEN** Codex 子の保存 account/cwd/thread に一致する rollout と、別 thread のより新しい rollout がある
- **THEN** 保存 thread の実入力と最後の子の発言を同じ出力にし、声かけの往復は両種類とも除外する。別 thread を選ばず、一致を確かめられなければ unreadable となる

### Requirement: 上限を明示しない wait は親の会話キャッシュの有効期限で上限を決める

次の cache_ttl_of と 21600/3000 秒の規定は、親 CLI が Claude または未指定の場合の既定契約である。親 CLI が明示 Codex の場合は Claude の cache_ttl_of を呼ばず、明示 account/cwd/thread の rollout で確認した最後の本体リクエスト時刻を基準に、上限を `min(1500, max(0, 最後の本体リクエストの epoch 秒 + 1500 - 現在の epoch 秒))` としなければならない（MUST）。時刻・会話の対応が不明なら上限0とし、Claude の unknown=3000 秒を適用してはならない（MUST NOT）。最初のポーリング前に stderr へ `wait limit <秒> (parent cache codex)`（不明なら `codex-unknown`）を一行出す（SHALL）。上限0で対象の変化が無ければ既存の timeout/exit 2 で戻り、本体は読取不能の理由を記録して待機を停止する。声かけの往復を本体リクエストの新たな期限根拠にはしない。

Codex の1500秒は文書上の30分より5分前に親へ戻す政策値であり、70分強の手元計測を保証値としない。明示 timeout の既存の優先順位・stdout/exit 契約は維持するが、Codex の共通手順の呼出箇所は、キャッシュ維持が必要な明示待機にもこの残り時間以下を渡す。これらは親の期限の規定であり、子への声かけで読取不能のログや未知の画面を許容するものではない。

`plugins/dev-workflow/scripts/epic-dispatch.sh wait` は、`--timeout` が無く `EPIC_DISPATCH_TIMEOUT` も無いか空のとき、最初のポーリングの前に `cache_ttl_of "$(git rev-parse --show-toplevel)"` を 1 回呼び、`5m` なら上限を 21600 秒、`1h` か exit 1 なら 3000 秒にしなければならない（MUST）。このとき最初のポーリングの前に stderr へ `wait limit <秒> (parent cache <5m|1h|unknown>)` の 1 行を出す（SHALL。`unknown` は exit 1 のとき）。

守備範囲: ①入力は親のワークツリーのトランスクリプト。②拾いたいのは、1 時間で書いている親が 6 時間眠ってキャッシュを切らすことと、5 分で書いている親が 45 分ごとに起きて書き直しを払い続けること。③判定できないときに短い上限になることは通してよい。

Codex 分岐の守備範囲: 入力元は明示した親 CLI/account/cwd/thread と実 rollout の本体リクエスト時刻。別 thread の時刻、Claude の usage、古い70分計測から長い待ちを選ぶ誤りを防ぐ。正常な Codex 入力で Claude の cache_creation が無いことと、対応不明で上限0となることは通す。キャッシュが必ず hit することや将来の全ログ形式への対応を完了条件にしない。

#### Scenario: 1 時間で書いている親は短い上限で待つ
- **WHEN** 親のワークツリーの置き場に、最後にキャッシュを書いた assistant の行が `ephemeral_1h_input_tokens` 正・`ephemeral_5m_input_tokens` 0 のトランスクリプトを置き、子 11 が `closed` を返すスタブ環境で、`--timeout` も `EPIC_DISPATCH_TIMEOUT` も無しに `epic-dispatch.sh wait 11` を実行する
- **THEN** stderr に `wait limit 3000 (parent cache 1h)` の 1 行が出て、stdout は `closed 11` の 1 行で exit 0

#### Scenario: 5 分だけで書いている親は長い上限で待つ
- **WHEN** 最後にキャッシュを書いた assistant の行が `ephemeral_5m_input_tokens` 正・`ephemeral_1h_input_tokens` 0 のトランスクリプトを置いて、同じく `epic-dispatch.sh wait 11` を実行する
- **THEN** stderr に `wait limit 21600 (parent cache 5m)` の 1 行が出る

#### Scenario: 判定できなければ短い上限で待つ
- **WHEN** 親のワークツリーの置き場が無い環境で `epic-dispatch.sh wait 11` を実行する
- **THEN** stderr に `wait limit 3000 (parent cache unknown)` の 1 行が出る

#### Scenario: Codex の親は最後の本体リクエストから25分以内に戻る
- **WHEN** Codex 親の一致する rollout に10分前の本体リクエストがあり、別の Claude ログには5分枠の usage がある
- **THEN** 上限は900秒、stderr は `wait limit 900 (parent cache codex)` であり、Claude ログを読まない。新しい本体リクエスト直後でも上限1500秒を超えない

#### Scenario: Codex の期限根拠を確認できない
- **WHEN** 親が明示 Codex だが一致する rollout または本体リクエスト時刻が無い、または25分以上経過している
- **THEN** 上限0で対象の変化が無ければ timeout/exit 2 となる。不明なら読取不能の理由を記録して停止する。経過済みなら新しい本体リクエスト時刻を観測してから待機を再開する。3000秒や21600秒へ倒さず、残り時間0の同じ待ちを即時に掛け直し続けない
