# develop 操作台帳

工程順・品質判定・承認・停止条件の正本は skills/develop と skills/pr-review-gate。操作方法は、本体に応じて [Claude](develop-providers/claude.md) または [Codex](develop-providers/codex.md) を読む。役の executor と本体を区別する。

<a id="op-role-start"></a>
## op:role-start

入力は担当/phase・固定 HEAD・記録先・実行モード・名前・解決済み tuple。要求値/適用値/reason と結果を分けて記録する。独立した役を本体が起動し、W/G は孫を起動しない。起動不能は理由付き停止。

既存正本: [codex-develop-explicit.md](codex-develop-explicit.md)。方法: [Claude](develop-providers/claude.md#op-role-start) / [Codex](develop-providers/codex.md#op-role-start)。

<a id="op-role-resume"></a>
## op:role-resume

同じ phase・今回の格入力・同じ実行先指定で再解決し tier/model だけを比較する。tier 低下または model 相違、担当境界、独立レビューは工程完了/停止確認後 fresh。G は各段 fresh。同じ model で tier 低下のない W だけ再開できる。

既存正本: [../skills/develop/references/decision-criteria.md](../skills/develop/references/decision-criteria.md)。方法: [Claude](develop-providers/claude.md#op-role-resume) / [Codex](develop-providers/codex.md#op-role-resume)。

<a id="op-owner-ask"></a>
## op:owner-ask

interactive/channel/unmanned の実際の返事を用いる。channel は同じチャンネルへ送りターンを終える。無人時は所定の連絡先、不明なら記録先へ質問と needs-approval。役は本体へ return する。承認前に進まない。

既存正本: [../skills/develop/references/channel.md](../skills/develop/references/channel.md)。方法: [Claude](develop-providers/claude.md#op-owner-ask) / [Codex](develop-providers/codex.md#op-owner-ask)。

<a id="op-workspace-prepare"></a>
## op:workspace-prepare

本体が対象専用 worktree とセットアップを用意し、準備済み cwd を役へ渡す。W は worktree を作らない。同じ cwd へ同時に二つの作業を投げない。未実行の自動処理を実行済みとしない。remote 作業へ差分を隠さない。

既存正本: [../docs/codex-hook-inventory.md](../docs/codex-hook-inventory.md)。方法: [Claude](develop-providers/claude.md#op-workspace-prepare) / [Codex](develop-providers/codex.md#op-workspace-prepare)。

<a id="op-role-stop"></a>
## op:role-stop

所有する元作業 ID を停止し、生存確認を行う。停止通知と実作業を区別する。前任の停止が不明なら後任を起動しない。

既存正本: [subagent-waiting.md](subagent-waiting.md)。方法: [Claude](develop-providers/claude.md#op-role-stop) / [Codex](develop-providers/codex.md#op-role-stop)。

<a id="op-role-wait"></a>
## op:role-wait

元作業 ID と通知種別を保持し結果を回収する。名前付き役は自分の作業の完了を同一ターン内の前景で待つ。輸送完了を品質合格としない。待ち時間上限は既存正本を維持する。

既存正本: [subagent-waiting.md](subagent-waiting.md)。方法: [Claude](develop-providers/claude.md#op-role-wait) / [Codex](develop-providers/codex.md#op-role-wait)。

<a id="op-usage-record"></a>
## op:usage-record

実測ログ、登録 account、消費の印と上限を既存正本で扱う。不明量を 0 としない。開始/dispatch 前と再開前の計測を省略しない。

既存正本: [../skills/develop/references/pr-token-budget.md](../skills/develop/references/pr-token-budget.md)。方法: [Claude](develop-providers/claude.md#op-usage-record) / [Codex](develop-providers/codex.md#op-usage-record)。

<a id="op-plugin-root"></a>
## op:plugin-root

実際に読んだ同じ plugin の root から正本を読む。cwd や開発 clone で代用しない。版検査は記録先確定直後・編集前に一度、W の Draft PR 作成直後にも行い、候補 commit 後は mark-preview/check を同じ記録先へ適用する。

既存正本: [../skills/develop/references/procedure-freshness.md](../skills/develop/references/procedure-freshness.md)。方法: [Claude](develop-providers/claude.md#op-plugin-root) / [Codex](develop-providers/codex.md#op-plugin-root)。

<a id="op-context-refresh"></a>
## op:context-refresh

起動・各 prompt/再開・compact 後の計測/再読込を行う。欠測と上限超の停止条件を維持する。上限超なら継続禁止、停止通知は可。交代条件と return 宣言は既存正本を読む。

既存正本: [../skills/develop/references/return-declaration.md](../skills/develop/references/return-declaration.md)。方法: [Claude](develop-providers/claude.md#op-context-refresh) / [Codex](develop-providers/codex.md#op-context-refresh)。

<a id="op-idle-config"></a>
## op:idle-config

本体と子の設定対象を区別し、起動前の設定と適用証拠を確認する。未適用を成功としない。

既存正本: [../skills/develop/references/reply-after-idle.md](../skills/develop/references/reply-after-idle.md)。方法: [Claude](develop-providers/claude.md#op-idle-config) / [Codex](develop-providers/codex.md#op-idle-config)。

<a id="op-launch-account"></a>
## op:launch-account

起動 account と役 executor を区別する。固定 account-home と要求 tuple を保持する。実行不能を別 provider/account/model で代行しない。

既存正本: [codex-develop-explicit.md](codex-develop-explicit.md)。方法: [Claude](develop-providers/claude.md#op-launch-account) / [Codex](develop-providers/codex.md#op-launch-account)。

<a id="op-record-result"></a>
## op:record-result

writer は GitHub 操作・commit/push を自分で行う。読取専用役/reviewer の結果は本体が同じ書式で代理投稿し、成功後に進む。決める役の順6裁定は G に返して G が記録する。

既存正本: [../skills/develop/references/roles/worker/common.md](../skills/develop/references/roles/worker/common.md)。方法: [Claude](develop-providers/claude.md#op-record-result) / [Codex](develop-providers/codex.md#op-record-result)。


<a id="op-child-session"></a>
## op:child-session

親子の記録先、起動部品、子 CLI と実読込 plugin を固定し、子の起動・返事・再起動・完了通知・終了を行う。保存値を引き継ぎ、既存 dispatch の stdout/stderr/exit を返す。送信の到達や終了が確認できなければ成功にしない。

方法は [Claude](develop-providers/claude.md#op-child-session) と [Codex](develop-providers/codex.md#op-child-session)。

<a id="op-epic-watch"></a>
## op:epic-watch

元の wait 引数、元作業 ID、使う場合は自己通知 ID を保持する。元の実行から stdout 全行・stderr・exit と生存/停止を回収する。親が待機中にターンを終えるには、結果で復帰できることが必要。復帰できなければ同じターンで待ち、両方できなければ理由を記録して停止する。

方法は [Claude](develop-providers/claude.md#op-epic-watch) と [Codex](develop-providers/codex.md#op-epic-watch)。

<a id="op-owner-reply-check"></a>
## op:owner-reply-check

停止または委任の URL、時刻、発言 ID、本人または親経由の経路を照合する。既存の照合モードと MATCH/MATCHES、exit 0/1/2 を維持する。実入力と対象の対応を確かめられなければ承認にしない。

方法は [Claude](develop-providers/claude.md#op-owner-reply-check) と [Codex](develop-providers/codex.md#op-owner-reply-check)。

<a id="op-child-log-read"></a>
## op:child-log-read

保存した子 CLI/account/thread と読取目的から本体の会話一本を選び、既存 child-log の出力へ揃える。対応不明は unreadable。予約文と規定の返事は子の通常発言と本人入力から除外する。

方法は [Claude](develop-providers/claude.md#op-child-log-read) と [Codex](develop-providers/codex.md#op-child-log-read)。

<a id="op-cache-keepalive"></a>
## op:cache-keepalive

親の待機上限と子への声かけを、各対象の実活動・状態・期限から判定する。予約文の送信または skipped/failed と観測証拠を返す。送信には一意の既存端末、前景の入力待ち、空欄、確認画面なし、到達の観測が要る。

方法は [Claude](develop-providers/claude.md#op-cache-keepalive) と [Codex](develop-providers/codex.md#op-cache-keepalive)。

<a id="op-child-state-sync"></a>
## op:child-state-sync

対象の現行入力と終端を照合し、子のターン終了時と親が wait/reply/keepalive を判断する直前に現世代の状態を確認する。重複イベントを新世代にせず、別の実行や通知を主の入力・子の終了にしない。

方法は [Claude](develop-providers/claude.md#op-child-state-sync) と [Codex](develop-providers/codex.md#op-child-state-sync)。
