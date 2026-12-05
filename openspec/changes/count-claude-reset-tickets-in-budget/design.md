# Design

## Context

動機は proposal.md の Why。いまの形は次のとおり。

- `headroom.py` の `_row` は、今週中に切れる券を `counted_tickets(items, now, reset)` で数え、Claude の行の `capacity_pct = 100 + 100 × 枚数`・`left_pct`・`surplus_pct` に入れている。同じ関数の `margin` だけが `weekly_elapsed − used` で、券を見ない
- 共有枠モードの式は `usage_view.budget_mode_details` の 1 か所にあり、入力は active スロットの実効値（`build_view` の 1 スロット分の辞書）だけ。券は読まない。呼び手は `session-tripwires.sh`（SessionStart と SubagentStart の注入文）・`agent-model-guard.sh`（fork の許否）・`codex-develop.py read_budget_modes`（格の適用）の 3 つで、どれも `build_view` の active スロットをそのまま渡している
- `headroom.py` は先頭で `usage_view` を import している（逆向きの import は無い）
- `codex-develop.py` の構成選択は `headroom.claude_rows` の起動 account の行の `margin` を使い、自分では数えない。`select-account.sh` は選択に `surplus_pct` を使い、`margin` は理由行に出すだけ

## Goals / Non-Goals

**Goals:**

- 券の数え方（どの券を今週分として数えるか）を `headroom.py` の 1 か所に置いたまま、共有枠モードと `margin` が同じ容量を見る
- 券が無いとき（Claude の券なし・券が週次リセットより後に切れる・`reset_grants` が読めない・Codex の行）は、モードも `margin` も今と同じ値になる
- 共有枠モードの式は `usage_view.py` の 1 か所に置いたまま（`dev-workflow-execution-strategy` と `dev-workflow-escalation-tripwires` の既存の約束）

**Non-Goals:**

- Fable 残量モードの導出を変えること（決定 4）
- Codex の `margin` を変えること（Codex の券は期限を早めるもので、使える量を増やさない。`dev-workflow-headroom` の要件「Codex はリセット権の失効を期限にする」）
- 起動用の比較（`launch_comparison`。券を含めない約束）と `select-account.sh` の選び方を変えること
- 週次リセット直後に snapshot が古いまま残る間の扱い（statusline の既知の制約と同じで、この変更では直さない）

## Decisions

### 決定 1: margin は券 1 枚ごとに 100 ポイントを足す（容量に対する割合にしない）

`margin = 週次の経過率 − used_pct + (capacity_pct − 100)`。Codex の行は `capacity_pct` が常に 100 なので、式を provider で分けずに書ける。

考えた案:

| 案 | 式 | 実測（容量 200%・使用 3%・経過 1.2%）の値 | 採らなかった理由 |
|---|---|---|---|
| A（採用） | 経過率 − 使用率 + (容量 − 100) | +98.2 | — |
| B | 経過率 − 100 × 使用率 ÷ 容量 | −0.3 | issue の受け入れ条件の例（この数字で `ok`）に合わない。週の初めは経過率が小さく、券を持っていても数ポイントの揺れで負になる |
| C | 経過率 × 容量 ÷ 100 − 使用率 | −0.6 | B と同じ理由 |
| D | `surplus_pct` をそのまま使う | 159.3 | 単位が「天井までの余り」で、0 を境に構成を選ぶ表（`codex-role-profiles`）の意味が変わる。券が無い週の値も今と変わってしまう |

A を採る理由:

- 余りの計算（`surplus_pct` は券 1 枚ごとに天井の値を足す）と残り（`left_pct` は券 1 枚ごとに 100 を足す）と同じ「券 1 枚は 1 週分を丸ごと足す」という数え方になり、headroom の項目どうしが矛盾しない
- 券が無ければ今と同じ値で、券が週次リセットより後に切れる場合も数えない（`counted_tickets` の条件のまま）
- 券を使うと週次の使用率が 0 に戻り、その券は `resets_left` から減るので、券を使った後は券なしの判定に自然に戻る

A の帰結として、今週中に切れる券を 1 枚でも持つ間は `margin` が負にならない（使用率は 100 を超えないため）。券を持っているのに枠が足りなくなることは、券を使えば解けるので、これを意図した振る舞いとする。

issue の受け入れ条件は「容量に対する経過率と使用割合の差、など」と B に近い言い方をしているが、同じ条件の例（容量 200%・使用 3%・経過 1.2% で `ok`）は B では満たせない。条件は別セッションのエージェントが書いたもので、例の方が主の困りごと（余っているのに throttled になる）に直接対応するので、例に合う A を採り、この食い違いを changes に書く。

### 決定 2: 共有枠モードは margin と同じ境目で throttled、容量に対する割合で depleted

`budget_mode_details` の ③④ を次のとおりにする（`capacity_pct` は決定 3 で実効値に付く値。無い・数でない・100 未満なら 100 として読む）。

- ③ `100 × weekly_all_pct ÷ capacity_pct > 90` → `depleted`
- ④ `weekly_all_pct − (capacity_pct − 100) > 週経過%` → `throttled`

④ は決定 1 の `margin < 0` と同じ境目（経過率は `elapsed_pct` の 0〜100 に丸めた値。headroom の `margin` は丸めない経過率を使うので、リセットが 7 日より先の異常値でだけ差が出る）。③ は受け入れ条件どおり容量に対する割合で書く。使用率は 100 を超えないので、券を 1 枚でも数える間は ③ も ④ も成り立たない。

考えた案: ③ も「使用率 − (容量 − 100) > 90」と絶対量で書く案。使用率が 100 以下の範囲では結果が同じなので、受け入れ条件の言い方に合わせた割合の形を採る。

### 決定 3: 容量は headroom の純粋関数で数え、`build_view` が実効値に付ける

- `headroom.py` に `claude_capacity_pct(grants, now, reset_at)`（`reset_grants` の生の値・現在時刻・週次リセットを受け、`100 + 100 × 今週中に切れる券の枚数` を返す。読めない・無いなら 100）を置き、`_row` の Claude の `capacity_pct`・`left_pct`・`rocket` もこの関数と同じ数え方（`_claude_tickets` と `counted_tickets`）から出す
- `usage_view.build_view` は、各スロットの実効値に `capacity_pct` を足す。値は snapshot のそのスロットの `reset_grants` と実効値の `weekly_resets_epoch` を `headroom.claude_capacity_pct` に渡して得る。`headroom` は関数の中で遅れて import する（`headroom` が先頭で `usage_view` を import しているので、先頭で import し返すと循環する）。import や呼び出しが失敗したら `capacity_pct` を付けない（決定 2 で 100 として読まれ、今の判定と同じ安全側になる）
- 3 つの呼び手（`session-tripwires.sh`・`agent-model-guard.sh`・`codex-develop.py`）は今どおり `build_view` の active スロットを `budget_mode_details` に渡すだけで、新しい判定を受け取る

考えた案:

| 案 | 採らなかった理由 |
|---|---|
| 3 つの呼び手がそれぞれ `headroom.claude_rows` を呼び、active の行の `capacity_pct` をスロットに足す | 同じ足し方が 3 か所に写る。`claude_rows` は `HEADROOM_*` の設定が不正だと例外を出すので、設定の誤りで残量モードまで止まる |
| `budget_mode_details` に headroom の行を渡す | 引数の形が変わり、偽の `usage_view.py` を使う既存のテストと呼び手を全部直すことになる |
| `usage_view.py` で券を数える | issue の方針（数えるのは headroom の 1 か所）に反する |

`build_view` は既に snapshot を読んでいるので、残量モードの導出に新しい読み込み経路は増えない（`dev-workflow-escalation-tripwires` の守備範囲「snapshot やセッション記録を直接読む経路を足さない」を保つ）。

### 決定 4: Fable 残量モードには券を数えない

券（`cedar_ember` の grants）は全モデル共通の週次枠（`weekly_all_pct`）を戻すものとして headroom・flatmate の `account_allocation.py`・statusline のロケットモードのどれもが扱っており、Fable 週次（`fable_weekly_pct`）を戻すと確かめた材料が無い。snapshot に写している欄（`resets_left`・`ends_at`・`paused`）にも対象の枠を示すものが無い。確かめられないものを足すと、Fable を使いすぎる側（`abundant`）に倒れるので、数えない側に置く。

実装の段で、手元で読める材料（`usage-probe.sh` が受け取る応答の形の記録・`README`・flatmate の該当コード）を確かめ、結論と根拠を `plugins/dev-workflow/changes/1960.md` に書く。券が Fable 週次も戻すと分かる材料が見つかったら、Fable の式を変える前に手を止めて本体に返す（仕様の変更になるため）。

### 決定 5: 注入文は券を数えたときだけ容量を出す

`session-tripwires.sh` の「全モデル週次」の行を、`capacity_pct` が 100 を超えるときだけ次の形にする。

```
- 全モデル週次: 使用 3% / 容量 200%（今週中に切れるリセット券 1 枚を含む） / 残 197%
```

残りは `capacity_pct − weekly_all_pct`（headroom の `left_pct` と同じ数）。券を数えないときは今の行（`使用 N% / 残 M%`）のまま変えない。枚数は `(capacity_pct − 100) ÷ 100`。表示の数は `usage_view.py` から得た実効値の値を使い、`session-tripwires.sh` は閾値の比較をしない（既存の約束のまま）。

## Risks / Trade-offs

- [券を持つ週は券を使い切るまで throttled にならず、全モデル枠を速く使う] → 券は今週中に切れるもので、使わなければ失われる。使えば週次が 0 に戻り、券なしの判定に戻る。券が週次リセットより後に切れる場合は数えないので、来週以降の分を先食いしない
- [券を持っていても、券を使う操作を誰もしなければ週次が 100% に達して止まる] → 券を使うのは人の操作で、この変更の範囲外。statusline のロケットモードが券と期限を見せている
- [`build_view` の出力に `capacity_pct` が増え、`usage_view.py --json` の形が変わる] → 未知のキーは読み手が無視する。辞書の全体を固定値と比べているテストがあれば、実装の段で直す
- [headroom の import が失敗する環境では券を数えず今の判定になる] → 安全側（throttled 寄り）に倒れるだけで、hook は止まらない
- [`select-account.sh` の理由行の margin の値が券の分だけ大きくなる] → 選択は `surplus_pct` のままで結果は変わらない。`usage-account-registry` のシナリオ「リセット権を持つスロットを margin より余りで選ぶ」は前提（margin では券なしのスロットが大きい）が成り立たなくなるので、シナリオを新しい margin に合わせて直す

## Migration Plan

版を上げずにマージすれば、次の SessionStart・次の工程の構成選択から新しい判定になる。戻すときはこの PR の差分を戻す（`.headroom.json` の schema は変えないので、書かれたファイルはそのまま読める）。
