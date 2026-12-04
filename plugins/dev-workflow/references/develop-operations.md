# develop 操作台帳

工程・品質・承認・停止の正本は skills/develop と skills/pr-review-gate。本体は [Claude](develop-providers/claude.md) または [Codex](develop-providers/codex.md) の同名アンカーを読む。役の executor と本体を区別する。

<a id="op-role-start"></a>
## op:role-start

入力は担当/phase・固定 HEAD・記録先・実行モード・名前・解決済み tuple。要求値/適用値/reason と結果を分けて記録する。独立した役を本体が起動し、W/G は孫を起動しない。起動不能は理由付き停止。

[役の解決](codex-develop-explicit.md)。

<a id="op-role-resume"></a>
## op:role-resume

同じ phase・今回の格入力・同じ実行先指定で再解決し tier/model だけを比較する。tier 低下または model 相違、担当境界、独立レビューは工程完了/停止確認後 fresh。G は各段 fresh。同じ model で tier 低下のない W だけ再開できる。

[再開の判断](../skills/develop/references/decision-criteria.md)。

<a id="op-owner-ask"></a>
## op:owner-ask

interactive/channel/unmanned の実際の返事を用いる。channel は同じチャンネルへ送りターンを終える。無人時は所定の連絡先、不明なら記録先へ質問と needs-approval。役は本体へ return する。承認前に進まない。

[質問の経路](../skills/develop/references/channel.md)。

<a id="op-workspace-prepare"></a>
## op:workspace-prepare

本体が対象専用 worktree とセットアップを用意し、準備済み cwd を役へ渡す。W は worktree を作らない。同じ cwd へ同時に二つの作業を投げない。未実行の自動処理を実行済みとしない。remote 作業へ差分を隠さない。

[準備と hooks](../docs/codex-hook-inventory.md)。

<a id="op-role-stop"></a>
## op:role-stop

所有する元作業 ID を停止し、生存確認を行う。停止通知と実作業を区別する。前任の停止が不明なら後任を起動しない。

[停止と生存確認](subagent-waiting.md)。

<a id="op-role-wait"></a>
## op:role-wait

元作業 ID と通知種別を保持し結果を回収する。名前付き役は自分の作業の完了を同一ターン内の前景で待つ。輸送完了を品質合格としない。待ち時間上限は既存正本を維持する。

[待機上限](subagent-waiting.md)。

<a id="op-usage-record"></a>
## op:usage-record

実測ログ、登録 account、消費の印と上限を既存正本で扱う。不明量を 0 としない。開始/dispatch 前と再開前の計測を省略しない。

[消費の記録](../skills/develop/references/pr-token-budget.md)。

<a id="op-plugin-root"></a>
## op:plugin-root

実際に読んだ同じ plugin の root から正本を読む。cwd や開発 clone で代用しない。版検査は記録先確定直後・編集前に一度、W の Draft PR 作成直後にも行い、候補 commit 後は mark-preview/check を同じ記録先へ適用する。

[手順書の鮮度](../skills/develop/references/procedure-freshness.md)。

<a id="op-context-refresh"></a>
## op:context-refresh

起動・各 prompt/再開・compact 後の計測/再読込を行う。欠測と上限超の停止条件を維持する。上限超なら継続禁止、停止通知は可。交代条件と return 宣言は既存正本を読む。

[上限と手渡し](../skills/develop/references/return-declaration.md)。

<a id="op-idle-config"></a>
## op:idle-config

本体と子の設定対象を区別し、起動前の設定と適用証拠を確認する。未適用を成功としない。

[待機時の設定](../skills/develop/references/reply-after-idle.md)。

<a id="op-launch-account"></a>
## op:launch-account

起動 account と役 executor を区別する。固定 account-home と要求 tuple を保持する。実行不能を別 provider/account/model で代行しない。

[アカウントの対応](codex-develop-explicit.md)。

<a id="op-record-result"></a>
## op:record-result

writer は GitHub 操作・commit/push を自分で行う。読取専用役/reviewer の結果は本体が同じ書式で代理投稿し、成功後に進む。決める役の順6裁定は G に返して G が記録する。

[作業者の記録](../skills/develop/references/roles/worker/common.md)。


<a id="op-child-session"></a>
## op:child-session

親子の記録先・起動部品・子 CLI・実読込 plugin を固定。起動・返事・再起動・完了通知・終了は保存値で行い、到達と終了を確認して dispatch の stdout/stderr/exit を返す。

<a id="op-epic-watch"></a>
## op:epic-watch

wait 引数・元作業 ID・自己通知 ID（あれば）を保持する。見張り中の報告直後は、継続中の wait があれば同じ実行 ID の回収へ戻る。終端の stdout 全行・stderr・exit・生存/停止を回収し、全行を通常の手順で処理する。既存の停止条件（`expired` など）に当たれば次の wait を起動しない。対象が残り停止条件に当たらなければ手順 2 で待ち直す。

同じ親の手順に通知で復帰できると確認した場合はターンを終えてよい。復帰が不能なら同一ターンで待つ。両方不能なら見張り対象・未回収の元実行 ID・理由を親の記録先に残して中断する。復帰条件は [Codex](develop-providers/codex.md#op-epic-watch) または [Claude](develop-providers/claude.md#op-epic-watch) で確認する。

<a id="op-owner-reply-check"></a>
## op:owner-reply-check

停止・委任の URL/時刻と実入力の ID を本人・親経由別に照合。既存モードと MATCH/MATCHES・exit 0/1/2 を維持し、一致した入力だけを承認に使う。

親経由・委任・再照合では元の CLI を使う。Codex の印があれば [親会話の引き継ぎ](develop-providers/codex.md#owner-reply-source) に従い、ローカル参照先と元の thread・発言 ID を子から G にも渡す。

<a id="op-child-log-read"></a>
## op:child-log-read

保存した子 CLI/account/thread と読取目的から会話を一本選び、既存 child-log へ揃える。対応不明は unreadable。予約文と規定の返事は除外する。

<a id="op-cache-keepalive"></a>
## op:cache-keepalive

実活動・状態・期限から親の待機上限と子への声かけを決める。一意の既存端末で前景の入力待ち・空欄・確認画面なし・到達を確認し、送信/skipped/failed と観測を返す。

<a id="op-child-state-sync"></a>
## op:child-state-sync

ターン終了時と wait/reply/keepalive の直前に現行入力・終端・世代を照合する。重複は新世代にせず、別実行や通知は本人入力・子の終端にしない。
