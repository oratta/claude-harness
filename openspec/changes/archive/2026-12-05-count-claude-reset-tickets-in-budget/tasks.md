# Tasks

パスは `plugins/dev-workflow/` からの相対。行番号は仕様づくりの時点の値で、前のタスクの編集でずれうる。編集の前に該当範囲を読む。

## 1. headroom: 容量の関数と margin（`dev-workflow-headroom`）

- [x] 1.1 `claude_capacity_pct(grants, now, reset_at)` を足す。`_claude_tickets` と `counted_tickets` で今週中に切れる券を数え、`100 + 100 × 枚数` を返す。`grants` が読めない・無い・`reset_at` が無いときは 100。ファイルも `HEADROOM_*` の設定も読まない。`tests/test_headroom.py` に、シナリオ「容量の関数は行と同じ数を返す」の 4 通り（100・200・300・100）と `HEADROOM_7D_CAP_PCT=abc` でも例外を出さないことを足して通す。触る範囲: scripts/headroom.py:77-120（`counted_tickets`・`_claude_tickets` の後ろに新関数）、tests/test_headroom.py:124-192（`ClaudeTickets`）
- [x] 1.2 `_row` の Claude の `capacity_pct`・`left_pct` を 1.1 と同じ数え方から出し、`margin` を `weekly_elapsed − used + (capacity_pct − 100)` にする（Codex の行は `capacity_pct` が 100 なので今の値のまま）。既存の margin の期待値（券なし）が変わらないこと、券 1 枚で 100 足されること（シナリオ「margin はリセット権の分を足す」）、Codex の行が券で変わらないこと（シナリオ「Codex の margin はリセット権で変わらない」）を `tests/test_headroom.py` で確かめる。`python3 -m unittest plugins/dev-workflow/tests/test_headroom.py` が通る。触る範囲: scripts/headroom.py:150-192（`_row`。margin は 191 行目）、scripts/headroom.py:205-232（`_claude_rows`）、tests/test_headroom.py:180-192・321-340・502-545（`Items`・`Codex`・`PublicRows`）

## 2. usage_view: 実効値の容量と共有枠モードの式（`dev-workflow-execution-strategy`・`dev-workflow-escalation-tripwires`）

- [x] 2.1 `build_view` で各スロットの実効値に `capacity_pct` を付ける。snapshot のそのスロットの `reset_grants` と実効値の `weekly_resets_epoch` を、関数の中で import した `headroom.claude_capacity_pct` に渡す。import や呼び出しが失敗したら付けない。`tests/test_usage_view.py` に、券ありで 200 が付くこと・券が週次リセットより後に切れると 100・headroom の import 失敗で欄が無いこと、を足して通す。`usage_view.py --json` の形を固定値と比べている既存テストがあれば合わせる。触る範囲: scripts/usage_view.py:240-280（`slot_view`）、scripts/usage_view.py:349-366（`build_view`）、tests/test_usage_view.py:30-335（`EffectiveValues`）
- [x] 2.2 `budget_mode_details` の ③④ を容量で判定する: `100 × weekly_all_pct ÷ capacity_pct > 90` → `depleted`、`weekly_all_pct − (capacity_pct − 100) > 週経過%` → `throttled`。`capacity_pct` が無い・数でない・100 未満なら 100 として読む。execution-strategy のシナリオ「今週中に切れるリセット権があれば容量に対して判定する」「リセット権があれば 90% を超えても容量に対しては depleted にならない」「週次リセットより後に切れるリセット権は数えない」「容量を数えられなければ今の判定になる」をテストにして通す。`BudgetModeDerivation` の既存テスト（券なし）は変わらず通る。触る範囲: scripts/usage_view.py:307-340（`budget_mode_details`。式は 329-339）、tests/test_usage_view.py（新しい class）、tests/test_codex_develop.py:1810-1920（`BudgetModeDerivation`）

## 3. 注入文の「全モデル週次」の行（`dev-workflow-escalation-tripwires`）

- [x] 3.1 `session-tripwires.sh` で実効値の `capacity_pct` を取り出し、100 を超えるときだけ `- 全モデル週次: 使用 N% / 容量 C%（今週中に切れるリセット券 K 枚を含む） / 残 R%`（R = C − N、K = (C − 100) ÷ 100）にする。券を数えないときは今の行のまま。閾値の比較は足さない。`tests/tripwire-hook.bats` に、シナリオ「リセット券を数えたときは容量と残りを容量に対して出す」（`SHARED_BUDGET_MODE: ok` と容量の行）と「リセット券を数えないときの行は変わらない」を足し、`bats plugins/dev-workflow/tests/tripwire-hook.bats plugins/dev-workflow/tests/subagent-start-context.bats` が通る。触る範囲: scripts/session-tripwires.sh:76-148（表示は 145-146）、tests/tripwire-hook.bats:198-250

## 4. 呼び手の確認（コードは変えない）

- [x] 4.1 `codex-develop.py` の構成選択が新しい margin を使うことを、シナリオ「Claude の margin はリセット権の分を含む」（使用 3%・週経過 1.2%・券 1 枚で Claude margin 98.2、Codex +5 で `claude-write-codex-review`。券なしなら −1.8 で `codex-standard`）のテストで確かめる。`python3 -m unittest plugins/dev-workflow/tests/test_codex_develop.py` が通る。触る範囲: tests/test_codex_develop.py:822-878（`test_margins_come_from_the_headroom_rows` の近く）、scripts/codex-develop.py:95-180（読むだけ）
- [x] 4.2 `agent-model-guard.sh` の fork 判定が、券ありのスロットで `throttled` にならず fork を通すことを確かめる（既存の guard のテストに 1 件足す。guard のコードは変えない）。触る範囲: scripts/agent-model-guard.sh:67-80（読むだけ）、tests/ の guard のテスト（`grep -l agent-model-guard plugins/dev-workflow/tests` で探す）
- [x] 4.3 `account-selector.bats` の券ありのテストを新しい margin に合わせて直し（b の margin は 110.00）、シナリオ「margin が大きくても余りの大きいスロットを選ぶ」（どちらも券なし。a は週次 0%・リセットまで 6 日、b は週次 50%・リセットまで 12 時間）のテストを足す。`bats plugins/dev-workflow/tests/account-selector.bats` が通る。触る範囲: tests/account-selector.bats:629-647

## 5. 文書と変更の記録

- [x] 5.1 古い式を書いた文書とコメントを、券の分を含む形に直す（券が無ければ今と同じ、と書く）。共有枠モードの `throttled` と `depleted` の導出は容量に対する形に、margin の言い換え（週経過率 − 週次使用率）は「今週中に切れるリセット券 1 枚ごとに 100 を足す」を含む形にする。`tests/test_codex_develop.py` の `DocumentationContracts` が通る。触る範囲: skills/develop/references/decision-criteria.md:14-17、references/develop-providers/claude.md:24、docs/codex-develop.md:30、scripts/codex-develop.py:22（コメント）、templates/escalation-tripwires.md:70
- [x] 5.2 Fable 週次を券が戻すかを手元の材料（`scripts/usage-probe.sh` が受け取る応答の形の記録・README・flatmate の `account_allocation.py`）で確かめる。戻すと分かる材料が見つかったら Fable の式を変えずに手を止めて本体に返す。触る範囲: scripts/usage-probe.sh（読むだけ）
- [x] 5.3 `changes/1960.md` を書く。何が変わったか（margin・共有枠モード・注入文）、margin の定義が issue の受け入れ条件の言い方（容量に対する割合）と食い違い例に合わせた理由、5.2 の結論と根拠。版は上げない。触る範囲: changes/1960.md（新規）

## 6. まとめての確認

- [x] 6.1 dev-workflow の全テスト（`python3 -m unittest discover -s plugins/dev-workflow/tests -p 'test_*.py'` と `bats plugins/dev-workflow/tests/`）と `bats tests/injection-budget.bats` が通り、`openspec validate count-claude-reset-tickets-in-budget --type change --strict` が valid
