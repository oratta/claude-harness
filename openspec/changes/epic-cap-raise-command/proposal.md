## Why

エピックの子が PR トークン上限で止まったとき、親が権限（エピック 1 行目 `子の PR トークン権限: <値>`、既定 60000000）の内と判断して続けさせる手順は #1245 で入っている。足りないのは 2 点。(1) その権限が「親が主に聞かずに上げてよい天井」であり、主が前もって許す範囲の書き方はその権限コメントを広げることだ、という説明が pr-token-budget.md に無い。(2) 返事を受けたあとの「4 行の上限コメントの投稿・新しい上限での再計測・needs-approval 外し」を毎回手で組み立てている（会話ログで約 50 回）。

## What Changes

- `pr-token-budget.md` の「記録先がエピックの子のとき」に、権限が天井であること、主が前もって許す書き方（権限コメントを `主の発言:` つきで広げる）、天井を超える引き上げは今までどおり主に聞くことを数行で足す
- `scripts/epic-cap-raise.sh` を新設する。権限の読み取り・天井の検査（新上限は常に天井で、値を指定する引数は持たない）・4 行コメントの投稿・`--cap` 付きの再計測・`needs-approval` 外しを 1 コマンドで行う
- `tests/epic-cap-raise.bats` を足す
- 変えないもの: 既定の上限 30000000、権限コメントの書式、`epic-stop.md` の条件 (a)(b)、`pr-token-budget.sh` / `pr-token-measure.sh`

## Capabilities

### New Capabilities

なし

### Modified Capabilities

- `dev-workflow-pr-token-budget`: 親の権限の内で上限を上げて子を再開する 1 コマンドの要件を足す

## Impact

`plugins/dev-workflow/scripts/epic-cap-raise.sh`（新規）、`plugins/dev-workflow/tests/epic-cap-raise.bats`（新規）、`plugins/dev-workflow/skills/develop/references/pr-token-budget.md`、`plugins/dev-workflow/changes/1941.md`。常時注入の文は変えない。
