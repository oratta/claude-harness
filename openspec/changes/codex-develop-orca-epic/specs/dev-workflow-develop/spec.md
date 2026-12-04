## MODIFIED Requirements

### Requirement: 親は主に上げた止まりで told を呼び、expired で見張りを終える

`references/epic-loop.md` の手順 7 と `references/epic-stop.md` の手順 8 は、止まった子を主に上げる報告を出したら手順 2 に戻る前に上げた子ごとに `told <子> <止まりの uuid>` を呼ぶことを書かなければならない（MUST）。

別セッション方式の親は、子タブでの返事や GitHub でのマージを求める報告を出した後も、主待ち・マージ待ちの開いた子を close の見張り対象に残さなければならない（MUST）。子が全員この状態でも、報告の書式とターン終了の可否を分け、報告後に `op:epic-watch` で待ちへ戻る（MUST）。未回収の wait があれば元の実行を回収し、終端を処理した後に対象が残り、既存の停止条件に当たらなければ次の wait を起動する。同じ親の手順への自動復帰が確認できる場合だけ背景の見張りを残してターンを終えてよい。復帰経路を確認できなければ同一ターンで待つ。復帰も回収も不能な場合は共通の `op:epic-watch` の記録と中断に従う（MUST）。

`expired` で起こされたらエピックに 60 分以上の再開と同じ項目の再開の記録を残し、主に 1 通だけ「見張りを止めた。子のタブで答えたら `/develop <エピック番号>` で親を再開する」と伝えて `wait` を掛けずに終える（MUST）。「待ちをやめてよい条件」にこの場合を含める（MUST）。

#### Scenario: 手順の文言がある
- **WHEN** `references/epic-loop.md` を読む
- **THEN** `told <子> <止まりの uuid>` と、主待ちの子を見張りに残す手順が書かれている。`expired <N>...` の場合は待ちをやめてよい条件に含め、`wait` を掛けず、`/develop <エピック番号>` で親を再開するよう案内する

#### Scenario: 子全員が主待ちになってから主がマージする
- **WHEN** 別セッション方式の子全員が主の返事待ちかマージ待ちとなり、既存の待機期限内に主が子タブでの返事と GitHub でのマージを行う
- **THEN** 親は待ちを継続し、`closed` を回収して子 issue の `state_reason` を確認する。`completed` の子には既存の `notify-closed` と片付けを行い、エピックの完了条件確認まで親への追加入力なしに進む

#### Scenario: Claude 親が背景の見張りから復帰する
- **WHEN** 同じ手順への自動復帰を確認した Claude 親が報告後に背景の見張りを残してターンを終える
- **THEN** 元タスクの ID を保持し、完了通知から親の手順に戻って元タスクの stdout 全行・stderr・exit を回収し、通常の結果処理に進む。通知復帰が使えない Claude 親は同一ターンで結果を回収する

### Requirement: 本体は adapter 経路の needs-reviewer で phase review の投げ先を選び直して記録する
SKILL.md の (4) の Status 表から必読にした `skills/develop/references/gate-result.md` は、adapter 経路で G から `needs-reviewer` を受けた本体の手順として、次の順序を書かなければならない（MUST）: `codex-develop.py request --phase review` で投げ先を選び直す（実行先オプションはその develop の開始時と同じ）→ 返った選択（構成・reason・Claude と最良 Codex の margin・各 `fetched_at`。欠測は `missing`）と解決した executor / model を記録先の dispatch 記録に投稿する → 投稿に成功してから、選ばれた投げ先でレビュアーを起動する → レビュー要約と、選ばれた executor / model・dispatch 記録のコメント URL を G に渡す。

初回・補足とも review phase の executor が `codex` のときは、本体は同じ worker の結果 JSON の `execution.model_resolution.requested`、`execution.model_resolution.resolved`、`execution.effective.model`、`execution.evidence.model` も G に渡さなければならない（MUST）。各欠測はそのまま渡し、要求値・解決値・dispatch の model・レビュー本文の自己申告などで埋めてはならない（MUST NOT）。

レビュー結果は新しい G の起動指示に渡さなければならない（MUST）。Claude の G は照合と振り分けの新しい G に前の Gate Result とともに渡し、Codex の G は新しい phase `gate` の入力に渡す。従来経路（`レビュー経路: 従来` または行が無い G）のレビュー起動手順は従来の `gate-runner.md` に従う。

Codex 本体は G の正式な Gate Result を受け取ってから Status を処理し、補足要求でも本体が phase `review` の選択・記録・fresh reviewer の起動を行う（MUST）。対象の PR と固定 HEAD、元の三表、一周目の区画・ID、残差、補足済み回数を既存契約どおり引き継ぎ、残差だけを補わせる。補足の結果を `op:role-wait` で同じターン内に回収し、前の Gate Result と結果・実行証拠を fresh G に渡す（MUST）。G にレビュアーの待機や結果の中継を任せてはならない（MUST NOT）。補足の上限と `review-incomplete` の終端は既存契約に従う。この待機を理由に親エピックの返事を要求してはならない（MUST NOT）。

`pr-review-gate/stages/triage.md` と `pr-review-gate/stages/review-run.md` は同じ adapter 経路の記録形式を示さなければならない（MUST）。`レビュー実行者: <executor>/<model>（adapter 経路・<light|full>・dispatch 記録: <URL>）` の `<light|full>` は手順 2-0 の判定。executor が `codex` なら `<model>` は `<requested>→<resolved>` とし、同じコメントに `実効モデル: <実効値>（観測元: <観測元>）` を添える。欠測欄（null、観測元の `unavailable` を含む）は「未観測」と記録する。executor が `claude` なら従来の model 値を使う。

#### Scenario: claude-default が選ばれる
- **WHEN** adapter 経路（自動選択）で G が `needs-reviewer` を返し、`request --phase review` が構成 `claude-default`・executor `claude`・model `opus` を返す
- **THEN** 本体は構成・reason・両 provider の margin と `fetched_at` を記録先に投稿してから、本体に対応する `op:role-start` で解決済みの `opus` のレビュアーを起動する。Claude 本体は Agent ツールを、Codex 本体は既存の Claude launcher を使う。要約とともに `claude/opus` と dispatch 記録の URL を G に渡す

#### Scenario: Codex が選ばれる
- **WHEN** adapter 経路で `request --phase review` が executor `codex` を返し、worker JSON に要求値・解決値・実効値・観測元が揃う
- **THEN** 本体は選択を記録先に投稿してから reviewer を起動し、レビュー要約・dispatch 記録 URL とともに 4 項目を fresh G に渡す。G の executor が Claude、Codex のいずれでも同じ 4 項目が渡る

#### Scenario: G がレビュー実行者を記録する
- **WHEN** adapter 経路の G が本体から Codex レビュー要約、requested=`sol`、resolved=`gpt-6-sol`、effective=`gpt-6.2-sol`、観測元=`thread/start`、dispatch 記録の URL を受け取る
- **THEN** G は `レビュー実行者: codex/sol→gpt-6-sol（adapter 経路・<light|full>・dispatch 記録: <URL>）` と `実効モデル: gpt-6.2-sol（観測元: thread/start）` を同じ PR コメントに記録し、その埋め方は `pr-review-gate/stages/review-run.md` にも説明される

#### Scenario: 実効モデルの観測が無い
- **WHEN** Codex レビューの解決値が既知で、実効モデルと観測元が未観測である
- **THEN** G は解決値を記録し、実効値と観測元には「未観測」を記録する。逆に実効値が既知で解決値が欠測なら、解決値だけを「未観測」とし、実効値の観測を記録する

#### Scenario: 回帰テスト
- **WHEN** `bash scripts/test.sh` を実行する
- **THEN** `gate-runner.md`・`SKILL.md` とその必読先・`codex-develop.md`・`pr-review-gate/stages/triage.md`・`pr-review-gate/stages/review-run.md` の上記文言を照合する bats を含めて exit 0 になる

#### Scenario: Codex 本体が補足要求を処理する
- **WHEN** 照合と振り分けの G が、固定 HEAD の一周目の三表の残差を添えて正式な `needs-reviewer` を返す
- **THEN** 本体が dispatch を記録し、同じレビューの不足分だけを補う fresh reviewer を起こす。本体が同じターン内に結果を回収して検査し、前の Gate Result と補足結果を fresh G に渡す。残差が残る `review-incomplete` なら pending のまま止め、再補足も合格処理も行わない

### Requirement: 子への声かけ文と返事の形は一か所の定義を共有する

声かけの受信契約と child-log の除外・保証の正本は `references/epic-keepalive.md` とし、子は停止前にそこから予約文の受信契約と共通定義 `references/child-cache-keepalive.json` を読む（MUST）。作業待ちの子の本体も、専用手順で待ちを開始または延長する前に受信正本と共通定義の `background` を読み、固定文と応答形式を保持しなければならない（MUST）。`child-background-wait.md` はこの事前読み込みと受信分岐へ接続し、固定文全文と生成規則は複写してはならない（MUST NOT）。親の送信判定一式（対象・TTL・期限・除外・端末状態・失敗時の扱い）の正本は `references/epic-keepalive-watch.md` とし、loop・stop・reply-after-idle は該当場面で読むよう案内する（MUST）。受信契約と送信条件を複写せず、子から watch を読ませてはならない（MUST NOT）。一回確認と片付け待ちだけの wait では送らないこと、入力を消去しないこと、timeout 後の一回の掛け直しは loop 手順５に従うことも watch に置く（MUST）。

キャッシュ維持の声かけは、固定文・返事専用の接頭辞・順序付き欄名と区切りを一つの機械可読定義で持ち、送信・子の受信手順・発言の除外が共有しなければならない（MUST）。初期の欄名は #1374 の案の `待ち:`・`次:` とし、欄の意味の確定や調査による失敗検出を追加してはならない（MUST NOT）。返事は専用の接頭辞と各欄の短い値を持つ一行で、値に改行・区切り文字を含めない（SHALL）。

停止済み子向けとは別に、作業待ちの子向けの固定文と専用の一行応答形式を同じ定義に持たなければならない（MUST）。両者の固定文と返事専用の接頭辞は区別でき、既存の停止済み子向け固定文・接頭辞・欄名・区切りと既存の生成結果を変えてはならない（MUST NOT）。作業待ち向け定義の追加だけで親の送信対象を広げてはならない（MUST NOT）。

#### 判定要件に共通の守備範囲

この節は、送信対象・期限・TTL・端末状態・受信文・wait の起床・child-log の主/子の発言除外を判定する各要件に適用する。入力元は、同じプラグインの dispatch の引数、既存 epic-state の子の記録、GitHub の停止コメントと返事、子のトップレベル CLI 会話ログ、共通定義、Orca/tmux の一覧・画面の CLI 出力である。子 CLI が Claude または未指定の場合は Claude 形式の user/assistant/usage/timestamp を用い、明示 Codex の場合は保存情報と現行 turn を照合した rollout の正規化したイベントを用いる。作業待ちの受信では、保持した元作業・自己タイマーの ID と初回設置時刻、届いた元作業・自己タイマーの通知も入力元とする。拾いたい誤りは、別の親・完了・片付け済み・回答済みの子への送信、期限切れや不正時刻を送信可とすること、Claude または CLI 未指定の子の TTL 不明や明示 Codex の子の最後の確認済み本体リクエスト時刻の不明を送信可とすること、曖昧な端末や実行中・入力済み・選択画面への送信、通常の主の回答や新しい質問の隠蔽、声かけだけで停止解除・親の起床・期限延長が起きることである。作業待ちではさらに、予約文を通常入力や作業完了・自己通知成功と取り違え、元作業や自己タイマーを取消・再設置したり、基点を更新したりする誤りを拾う。

通してよい入力の例は、dispatch が検査済みの worktree/待ち時間、tool_result/meta が間にある正常な往復、型の各欄の任意の短い値（意味や真偽を検証しない）、予約文と完全一致する主の入力である。最後の例は送信元を識別せず声かけとして扱い、対応する型どおりの返事も除外する限界を受け入れる。識別用の仕組みは作らない。複数行・型違いの返事は通して表示し、受け入れ条件 3 の質問保持は正常な一行の往復に限る。この逸脱だけでは stop=stopped-seen を変えず、親を起こさず、停止期間の基点を延ばさない。確認できない状態は送信しないが、CLI 観測と送信の間の主の入力競合、予約文の衝突、画面・JSON・ログのあらゆる崩れ方まで穴を塞ぎ切ることは完了条件にしない。

#### Scenario: 欄を追加しても照合が同じ定義に従う
- **WHEN** 共通定義の順序付き欄名を追加・変更して声かけを生成する
- **THEN** 生成した固定文に返事の型が含まれ、その型に従った返事を発言の除外が認識する。別のファイルに同じ固定文や欄名の一覧を持たない

#### Scenario: 新旧の定義を一か所で区別できる
- **WHEN** 停止済み子向けと作業待ちの子向けの固定文・返事の型を共通定義から生成する
- **THEN** 固定文と応答接頭辞は種類ごとに異なり、各型はその種類の定義に従う。停止済み子向けの生成結果は変更前と同じで、親の既存の送信対象も変わらない

#### Scenario: 作業待ち前に受信契約を読む
- **WHEN** nested の子の本体が `child-background-wait.md` に従って作業待ちを開始または延長する
- **THEN** 子は待ちに入る前に `epic-keepalive.md` と共通 JSON の `background` を読み、そこから生成した固定文と応答形式を保持する。受信時に定義を読み直さず、親の送信判定の正本を読む必要もない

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

### Requirement: 子の声かけには最後のリクエストと停止期間の期限を適用する

判定の守備範囲は要件「子への声かけ文と返事の形は一か所の定義を共有する」の「判定要件に共通の守備範囲」に従う。

子 CLI が Claude または未指定の場合、停止済み子向けの声かけは子の最後の成功した CLI リクエストからの経過が 3000 秒以上かつ 3600 秒未満のときだけ送らなければならない（MUST）。停止済み子向けの声かけは、記録の `stop_at`（空なら同じ停止の記録の作成時刻）から `EPIC_DISPATCH_OWNER_WAIT_SEC`（0 以上の整数。既定 43200）秒未満のときだけ送らなければならない（MUST）。この値は要件「wait は主に伝え済みの止まりだけが残るあいだ上限で起きずに待つ」の長い待ちの上限と同じ値である。声かけや wait 掛け直しで停止の基点を延ばしてはならない（MUST NOT）。この要件の会話量除外と stop_at 基点は停止済み子だけに適用し、作業待ちは「作業待ちの声かけは同じ待ちの初回開始から最大12時間に限る」に従う（MUST）。起動し直しの会話量条件に該当する停止済みの子、時刻・会話量・現行セッションを判定できない子、前の声かけの返事が未着の子には送らない（MUST NOT）。

子 CLI が明示 Codex の場合は、Claude の TTL とリクエストの時間条件に代えて、保存 account home/cwd/thread と現行 turn を照合した rollout 一本の最後の確認済み本体リクエストを基点とし、1500 秒以上かつ 1800 秒未満に限り、同じ停止では同じリクエストを基点に一度だけ送らなければならない（MUST）。予約文の往復で基点を延ばしてはならない（MUST NOT）。基点が不明または未来、経過秒が範囲外、前の声かけの返事が未着の場合は送らない（MUST NOT）。停止期間の上限、実質的な返事が届いた場合の除外、会話量による除外は引き続き適用する（MUST）。

#### Scenario: 最後のキャッシュ読み出しをリクエストとして扱う
- **WHEN** Claude または CLI 未指定の子の 1h のキャッシュ書き込みは 2 時間前だが、現在の一意の CLI セッションの最後の有効な assistant usage は cache-read のみで 3000 秒前であり、他の条件も満たす
- **THEN** 固定文を送る。書き込みの時刻をリクエストの時刻として使わない

#### Scenario: 境界とスリープ復帰
- **WHEN** 他の条件を満たす Claude または CLI 未指定の子について最後のリクエストから 2999 秒・3000 秒・3599 秒・3600 秒、またはスリープ等で 1 時間を超える経過をそれぞれ用意する
- **THEN** 3000 秒・3599 秒の場合だけ送る。3600 秒以上では起動も声かけもせず、実際の返事時に #1323 の規則へ渡す

#### Scenario: 同じ停止の 24 時間を超えない
- **WHEN** Claude または CLI 未指定の子について、`EPIC_DISPATCH_OWNER_WAIT_SEC=86400` で、記録の `stop_at`（空なら最新の停止記録の作成時刻）が 86400 秒以上前で、直前の声かけの返事と wait の掛け直しは 3000 秒前である
- **THEN** 固定文を送らず、停止の印を保ち、記録の `keepalive` は `skipped expired` で終わる。同じ値で停止から 86399 秒（43200 秒を過ぎていても）で他の条件を満たす場合は送る

#### Scenario: 同じ停止の既定の上限を超えない
- **WHEN** Claude または CLI 未指定の子について、`EPIC_DISPATCH_OWNER_WAIT_SEC` を設定せず、記録の `stop_at`（空なら最新の停止記録の作成時刻）が 43200 秒以上前で、直前の声かけの返事と wait の掛け直しは 3000 秒前である
- **THEN** 固定文を送らず、停止の印を保つ。停止から 43199 秒で他の条件を満たす場合は送る

#### Scenario: 多重送信と起動し直しを避ける
- **WHEN** 前の固定文にまだ返事が無い、または会話量が既存の起動し直し閾値以上である
- **THEN** 固定文を送らず、そのために新しいセッションを起動しない

#### Scenario: Codex の停止済み子は同じリクエストを基点に一度だけ送る
- **WHEN** Claude 形式のキャッシュ書き込みが観測できず、他の条件を満たす明示 Codex の停止済み子について、保存 rollout の最後の確認済み本体リクエストから 1499・1500・1799・1800 秒、または基点が未来・不明の場合をそれぞれ用意する
- **THEN** 1500 秒と 1799 秒の場合だけ固定文を送る。固定文が届いたあとに返事が未着の場合も、正しい一行の返事が届いて同じ停止のままの場合も、同じ基点では二度目を送らない

### Requirement: 作業待ちの声かけは同じ待ちの初回開始から最大12時間に限る

作業待ちは background_wait.started_at から min(43200, EPIC_DISPATCH_OWNER_WAIT_SEC の有効値。既定43200) 秒未満に限り維持しなければならない（MUST）。会話量による再起動除外は適用せず、同じ待ちの声かけ・入力後の待ち直し・延長・親再開・wait 掛け直しで基点を延ばしてはならない（MUST NOT）。

子 CLI が Claude または未指定の場合は、TTL は現行 CLI 一本の最後の有効な書込で1h、最後の成功リクエスト開始（cache-read を含む）から3000秒以上3600秒未満を要求する（MUST）。不明・未来・失効・5m・前回未応答には送らない（MUST NOT）。

子 CLI が明示 Codex の場合は、Claude の TTL とリクエストの時間条件に代えて、保存 account home/cwd/thread と現行 turn を照合した rollout 一本の最後の確認済み本体リクエストを基点とし、1500 秒以上かつ 1800 秒未満に限り、同じ作業待ちでは同じリクエストを基点に一度だけ送らなければならない（MUST）。予約文の往復で基点を延ばしてはならない（MUST NOT）。基点が不明または未来、経過秒が範囲外、前の声かけの返事が未着の場合は送らない（MUST NOT）。同じ作業待ちの初回開始とその上限、実質的な入力が届いた場合の除外、会話量による再起動除外を適用しない規定は引き続き有効とする（MUST）。

#### Scenario: 最後の書込とリクエスト開始を分ける
- **WHEN** Claude または CLI 未指定の子について、現行会話の最後の有効な書込は1hで2時間前、最後の成功 CLI リクエストは cache-read のみで3000秒前、待ちの初回開始は12時間未満である
- **THEN** 他の条件を満たせば送る。別ログの1hや応答終了時刻を根拠にしない

#### Scenario: リクエストの送信窓を守る
- **WHEN** 他の条件を満たす Claude または CLI 未指定の子の同じ作業待ちについて最後の成功リクエストから2999・3000・3599・3600秒、未来・不明を用意する
- **THEN** 3000・3599秒だけ送る。5m/unknown の TTL はいずれも送らず、五分ごとの声かけをしない

#### Scenario: 12時間の境界と設定の上限
- **WHEN** Claude または CLI 未指定の子について、同じ待ちの開始から43199秒と43200秒で、EPIC_DISPATCH_OWNER_WAIT_SEC が未設定または86400、最後の声かけと wait 掛け直しが3000秒前である
- **THEN** 43199秒は他の条件を満たせば送れ、43200秒は skipped expired。設定が0なら開始時から送らず、3600なら3600秒で打ち切る。基点が不明・不正・未来でも送らない

#### Scenario: 返事が未着なら反復しない
- **WHEN** 前の作業待ち用固定文が現行ログにあるが子の返事がまだ無い
- **THEN** skipped pending として送らず、親に追加の判断を求めず通常ポーリングを続ける

#### Scenario: Codex の作業待ちは同じリクエストを基点に一度だけ送る
- **WHEN** Claude 形式のキャッシュ書き込みが観測できず、他の条件を満たす明示 Codex の作業待ちについて、保存 rollout の最後の確認済み本体リクエストから 1499・1500・1799・1800 秒、または基点が未来・不明の場合をそれぞれ用意する
- **THEN** 1500 秒と 1799 秒の場合だけ作業待ち用固定文を送る。固定文が届いたあとに返事が未着の場合も、正しい一行の返事が届いて同じ作業待ちのままの場合も、同じ基点では二度目を送らない

### Requirement: 子のキャッシュ TTL が五分か不明なら声かけを送らない

判定の守備範囲は要件「子への声かけ文と返事の形は一か所の定義を共有する」の「判定要件に共通の守備範囲」に従う。

子 CLI が Claude または未指定の場合、子への声かけは、既存の `cache_ttl_of` が子の最後のキャッシュ書き込みを 1h と判定した場合だけ送らなければならない（MUST）。5m または不明なら送らない（MUST NOT）。規則には、overage 等で 5m に縮むと 50 分の声かけは効かず、書き込みを観測するまでは切替を検知できないことを明記する（SHALL）。五分ごとの声かけを追加しない（MUST NOT）。

子 CLI が明示 Codex の場合、送信判定に `cache_ttl_of` の結果や Claude 形式のキャッシュ書き込みを要求してはならない（MUST NOT）。停止済み子は要件「子の声かけには最後のリクエストと停止期間の期限を適用する」、作業待ちの子は要件「作業待ちの声かけは同じ待ちの初回開始から最大12時間に限る」に従う（MUST）。両方とも保存 rollout の最後の確認済み本体リクエストから 1500 秒以上 1800 秒未満の送信条件を適用する。

#### Scenario: 子の TTL を親から独立して判断する
- **WHEN** 子 CLI が Claude または未指定である。親の TTL が 5m で子が 1h の場合と、親が 1h で子が 5m/unknown の場合を用意する
- **THEN** 親の既存の wait 上限は維持され、子が 1h で他の条件を満たす場合だけ声かけが送られる

#### Scenario: timestamp は時刻として比較する
- **WHEN** 親 CLI が Claude または未指定で、20 分前の Z 付き cli/1h、3 分前を -05:00 で表した cli/5m、timestamp が `not a time` の cli/1h の行を親のトランスクリプトに置き、子 11 が closed の環境で上限未指定の `dispatch wait 11` を実行する
- **THEN** stderr に `wait limit 21600 (parent cache 5m)` が出る。時差なしを UTC として同じ時刻関係にした場合も、新しい行を時刻として選び、不正な行を飛ばす
