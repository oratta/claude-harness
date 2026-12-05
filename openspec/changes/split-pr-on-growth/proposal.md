# Proposal

## Why

今は、走っている途中で作業が膨らんでも同じ PR で続け、PR トークン上限に当たったら上限を上げて続ける（`skills/develop/references/epic-granularity.md`「計画の記録と増分」）。大きい子ほど止まって待つ回数が増え、全部終わるまで何も main に入らない。マージ済みの子 289 本の実測（https://github.com/oratta/claude-harness/issues/1959#issuecomment-7428155548 ）では、実装 200 行を超えると時間の延びのほぼ全部が止まって待つ時間で、10 分を超える停止が 1〜2 回から 4〜5 回に増えていた。同じ issue のまま PR を複数出せるようにし、止まって待つことになったときなどに、終わった分を先に main に入れる（https://github.com/oratta/claude-harness/issues/1958 ）。

## What Changes

- 作業役（W）は、子の中の項目を単独でマージできる順に進め、項目ごとに commit を区切る。項目の区切りごとに、区切りのきっかけを測るコマンドを走らせ、きっかけに当たったら (3a) をそこで終えて本体に返す
- 区切りのきっかけを 4 つにする: 主の返事・承認・実機の確認を待って止まることになった／実際の実装の差分（追加＋削除。テスト・`openspec/` の下・変更の記録を除く）が設定ファイルの上限を超えた／自分が触っているファイルを分岐のあとに main の側でも変えた commit が入った／PR トークン上限の確認が入った
- 実装の差分ときっかけ 2・3 を測るコマンド `scripts/pr-split-check.sh` と、上限の値を出典つきで持つ設定ファイル `references/pr-split-thresholds.json` を足す。手順の本文には上限の数値を書かない
- きっかけに当たったら、本体は終わった項目までを PR（区切りの PR）にしてゲートに通し、残りを同じ issue の次の PR にする。区切りの PR の本文は `Refs #<issue>` で issue を閉じず、最後の PR だけが `Closes #<issue>` で閉じる
- 区切りの PR のゲートは、本文の「この PR で満たす受け入れ条件」の節に写した条件だけで判定する。仕様宣言には区切りの PR 用の形（未 archive）を足す
- 区切りの PR は作業ブランチそのものから出す。区切りの PR がマージされるか閉じられるまで W を残りの項目へ再開せず、passed のあとも CI の見張り・マージ待ち・親のマージ判断の今の流れを通す。マージを見届けたら `origin/main` を作業ブランチにマージしてから残りの項目へ続ける（rebase と force-push はしない）
- 区切りの PR のマージを主に頼んで止まるときは、引き継ぎを書き、「マージしたら、このタブで『続けて』と打つ」と頼む（エピックの子がマージ後の連絡を頼まない決まりの、区切りの PR に限った例外）
- 記録先に書かれた段の切れ目は、W が `tasks.md` の節の見出しに `（段の切れ目）` の印を付けて写し、その節を終えたら返す。文言合わせの通し方と軽い通し方では区切らない
- PR トークン上限で止まったときは、上限を上げる前に切れる区切りがあるかを見る。区切りで PR を出したら、次の PR の計測の基準をその時点の合計に移す（幅は変えない）。上限を上げるのは切れる区切りが無いときだけ
- 区切りごとに、きっかけと何本目かを記録先にコメントで残す（集計は #1964 が読む）
- 親の進捗は issue 単位で 1 回だけ数える。`epic-status.sh` は、マージ済みの区切りの PR（`Refs`）だけの子を完了と出さない。`epic-dispatch.sh` は issue の状態で数えるので変えず、2 本に分かれる子の例でテストを足す
- 作業役の手順・昇格トリップワイヤーの「容量では止めず同じ PR で続け」を「同じ issue で続け、PR の区切りは本体が決める」に直す

## Capabilities

### New Capabilities

- `dev-workflow-pr-split`: 走っている子の作業を、同じ issue のまま区切りの PR に分けて先に main に入れる仕組み（作業の順と commit の区切り・きっかけの測り方と設定・区切りの PR の出し方とゲート・同じブランチでの続け方・PR トークン上限の基準の移し方・区切りの記録）

### Modified Capabilities

- `epic-granularity`: 基準の表の「理由にしないもの」の行を、issue を分ける理由の話に限り、同じ issue の中の PR の区切りは別の節に従うと書く
- `dev-workflow-pr-token-budget`: 上限で止まったときに、主に問う前に切れる区切りがあるかを見て、あれば区切りの PR を出す
- `dev-workflow-escalation-tripwires`: 規模超過のトリップワイヤーの「同じ PR の中で続け」を「同じ issue の中で続け、区切りのきっかけに当たったら本体に返す」にする
- `dev-workflow-epic-status`: マージ済みの区切りの PR（本文の最初の参照が `Refs`）だけの子を完了と出さない
- `dev-workflow-develop`: ループの終わりの印（`epic-dispatch.sh mark`）を付けるのは、記録先を閉じる PR がマージ済みのときだけにする。エピックの子がマージ後の連絡を頼まない決まりを、区切りの PR には当てない

## Impact

- 手順書: `plugins/dev-workflow/skills/develop/SKILL.md`、`skills/develop/references/epic-granularity.md`・`pr-token-budget.md`・`epic-loop.md`・`roles/worker/common.md`・`roles/worker/spec.md`・`gate-result.md`・`handover.md`・`epic-stop.md`・`epic-merge-wait.md`・`plugins/dev-workflow/references/ci-watch.md`・`roles/worker/implement.md`・`roles/worker/finish.md`、`plugins/dev-workflow/templates/escalation-tripwires.md`、`plugins/dev-workflow/references/pr-body-format.md`、`plugins/dev-workflow/skills/pr-review-gate/stages/prepare.md`・`stages/pass.md`・`declarations.md`
- スクリプト: `plugins/dev-workflow/scripts/pr-split-check.sh`（新規）、`plugins/dev-workflow/scripts/epic-status.sh`
- 設定: `plugins/dev-workflow/references/pr-split-thresholds.json`（新規）
- テスト: `plugins/dev-workflow/tests/pr-split-check.bats`（新規）、`tests/epic-status.bats`、`tests/epic-dispatch.bats`、手順書の文言を確かめる bats
- 対象外: マージのたびの実績の記録と集計（#1964）、作る時の上限とまとめ方（#1939）、止まらずに走り続ける子の本体セッションの文脈の計測、体験ごとに必ず PR を切る運用中サービス向けの設定
