# Proposal

## Why

Claude のリセット券（ロケットモード。`.usage-snapshot` の `accounts.<id>.reset_grants`）を持つ週でも、共有枠モード `SHARED_BUDGET_MODE` と develop の構成選択に使う `margin` は使える量を 100% のまま数えている。券で今週使える量が倍になっていても「消費が週のペースより速い」と判定され、W / R1 / G の既定が sonnet に落ち、昇格の上限が opus になる（2026-12-05 の実測: 容量 200%・余り 159.3% なのに margin −1.8、`throttled`）。同じ `headroom.py` の余り（`surplus_pct`）と容量（`capacity_pct`）は券を数えており、読む側によって答えが食い違っている（issue #1960）。

## What Changes

- `headroom.py` の行の `margin` を `週次の経過率 − used_pct + (capacity_pct − 100)` にする。券が無い行（Claude の券なし・Codex の全行）は `capacity_pct` が 100 なので値は今と同じ
- 今週中に切れる Claude の券の数え方を、`headroom.py` の副作用の無い関数 1 つ（`claude_capacity_pct`）にまとめ、行の `capacity_pct` と `left_pct` もそれで数える
- `usage_view.build_view` が各スロットの実効値に `capacity_pct` を付ける（数えるのは上の関数で、`usage_view.py` は数え直さない）
- 共有枠モードの導出式（`usage_view.budget_mode_details`）を容量で判定する: `depleted` は `100 × weekly_all_pct ÷ capacity_pct > 90`、`throttled` は `weekly_all_pct − (capacity_pct − 100) > 週経過%`。券が無いときは今と同じ
- SessionStart と SubagentStart の注入文の「全モデル週次」の行に、券を数えたときだけ容量と券の枚数を出し、使用と残りを容量に対する数で書く
- Fable 残量モード `FABLE_BUDGET_MODE` の導出は変えない（券は全モデル共通の週次枠をリセットするもので、Fable 週次を増やすと確かめられる材料が無い。実装の段で材料を確かめ、結果を changes に書く）
- `codex-develop.py` の構成選択はもともと headroom の行の `margin` を使っているので、コードは変えずに新しい margin を使う

## Capabilities

### New Capabilities

（なし）

### Modified Capabilities

- `dev-workflow-headroom`: `margin` の定義に券の分を足す。券の数え方を残量モードの導出に渡す関数を持つ
- `dev-workflow-execution-strategy`: 共有枠モードの導出の ③ `depleted` と ④ `throttled` を容量で判定する。fork を止める guard の言い換えも合わせる
- `dev-workflow-escalation-tripwires`: 残量モードの導出の入力に、実効値に付いた `capacity_pct` を足す。注入文の「全モデル週次」の行の書き方を決める
- `codex-role-profiles`: margin の言い換え（「週の経過率 − 週次の使用率」）を新しい定義に合わせる

## Impact

- コード: `plugins/dev-workflow/scripts/headroom.py`・`usage_view.py`・`session-tripwires.sh`（表示の行）。`agent-model-guard.sh`・`codex-develop.py`・`subagent-start-context.sh` は呼び方を変えずに新しい判定を受け取る
- 文書: `plugins/dev-workflow/skills/develop/references/decision-criteria.md` の共有枠モードの行
- 読む側への効果: 今週中に切れる券を持つ Claude アカウントでは、共有枠モードは券を使い切るまで `throttled` / `depleted` にならず、構成選択の Claude margin は 100 ポイント（券 1 枚ごと）上がる
- `.headroom.json` の schema は変えない（`margin` の値の意味だけが変わる）。statusline は `margin` を読まない
