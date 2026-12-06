## Why

Codex を本体（指揮役）にした develop は、ゲート合格のあと CI の見張りを飛ばしてマージ待ちの案内に直行する（#1917 の比較で、Claude 本体の 2 件には出る `CI 見張り開始:` / `CI 見張り終了:` が Codex 本体の 2 件には出ない）。試験の一時 home に残った Codex 本体の会話ログを追うと、原因は待ち方より前にあった。

1. 合格のあとの文が見張りを飛ばす。`references/develop-providers/codex.md` の nested の子の通常ターンと `skills/develop/references/epic-child-stop.md` は「マージを頼む直前に（最終発言の直前に）マージ待ちの案内をたどる」とだけ書き、先に見張りを済ませることを書いていない。本体はこの文から `epic-child-stop.md` のマージ待ちの行だけを読み、`止まった理由: PR のマージ待ち` で止まった（試験 PR #41・#62。#18・#20・#24・#30・#40 は合格のあと ci-watch に一度も触れていない）。
2. 参照のパスが解決できない。`skills/develop/references/` と `skills/pr-review-gate/stages/` の文書は共有の手順を `references/ci-watch.md` と書くが、その文書の場所から読むと存在しないパスになる。本体は #41・#46・#62・#63 でこのパスを開いて「No such file」になり、#41 と #62 は見張りを飛ばした。
3. 待ち方が Claude の Bash ツールの `run_in_background` だけで書かれている。正しく進んだ唯一の例（#51）は、本体が `ci-watch.sh wait` を前景の `exec_command` で実行して結果を回収した。Codex 本体の待ち方を書いておかないと、同じ回収を毎回の判断に任せることになる。

あわせて、#1917 の残りの受け入れ条件のうち主の手が要らない 2 つ（README の指揮役のモデルと推論の強さの既定、自動コンパクトを起こす実機試行の準備）を同じ PR で片付ける。

## What Changes

- ゲート合格のあとは、どの本体でも先に `references/ci-watch.md` の手順で見張りを始め、`ready` を受けてからマージ待ち・マージ依頼に進む、と `codex.md` の nested の子の通常ターンと `epic-child-stop.md` のマージ依頼の文に書く。見張りが要らない形（CI の workflow が無いリポジトリなど）も `ci-watch.sh wait` の決着（`settled` → `next` → `ready`）で判断し、本体が文面だけで飛ばさない
- `skills/` 配下の文書が共有の `ci-watch.md` を指すときは、その文書の場所から解決できる相対リンクで書く（既存のリポジトリ相対の表記は変えない）。対象は `epic-child-stop.md`・`parent-pass-criteria.md`・`epic-merge-wait.md`・`pr-review-gate/stages/pass.md` の該当箇所
- `ci-watch.md` の「3. 待ち方」を本体の種類に依らない書き方にし、Claude 本体（`run_in_background` と完了通知）と Codex 本体（前景で起動し、実行 handle で同じターンに回収）の待ち方を分けて書く。Codex 側の詳しい回収の仕方は `codex.md` に置き、`op:epic-watch` と同じ書き方にそろえる
- 回帰検査を足す: `skills/` 配下の文書にある `ci-watch.md` への参照がその場所から解決できること、`codex.md` に CI の見張りの待ち方とゲート合格後の順序が書かれていること
- `plugins/dev-workflow/README.md` の「実機で確認後に #1917 に記録する」を、指揮役の Codex の既定（`gpt-6.2-sol`、推論の強さは既定）と根拠に置き換える。根拠の消費の表は #1917 の記録先コメントにしか無いので、`changes/1917.md` に節として写し、README はその節を指す
- `plugins/dev-workflow/docs/codex-develop.md` の試験の準備に、一時 home の `config.toml` で自動コンパクトの閾値（`model_auto_compact_token_limit`）を小さくして、コンパクトのあと手順書を読み直して続けられるかを確かめる手順を 1 段落足す
- `plugins/dev-workflow/changes/1917.md` に 4 本目の分を足す

## Capabilities

### New Capabilities

なし

### Modified Capabilities

- `dev-workflow-ci-watch`: 待ち方を本体の種類ごとに書く。ゲート合格のあと見張りを済ませてからマージ待ちへ進む順序と、`skills/` 配下からの参照が解決できることを要件にする
- `develop-provider-operations`: Codex 本体が CI の見張りの `wait` を実行 handle で同じターンに回収する要件を足す

## Impact

- 文書: `plugins/dev-workflow/references/ci-watch.md`、`plugins/dev-workflow/references/develop-providers/codex.md`、`plugins/dev-workflow/skills/develop/references/epic-child-stop.md`・`parent-pass-criteria.md`・`epic-merge-wait.md`、`plugins/dev-workflow/skills/pr-review-gate/stages/pass.md`、`plugins/dev-workflow/README.md`、`plugins/dev-workflow/docs/codex-develop.md`、`plugins/dev-workflow/changes/1917.md`
- 検査: 既存の bats（`plugins/dev-workflow/tests/` か `tests/`）に回帰を足す。文面を照合している既存の検査（`develop-skill.bats`・`develop-operations.bats`・`child-background-wait.bats` など）が変えた文を見ていれば合わせる
- スクリプト（`ci-watch.sh`）と状態ファイルの形は変えない
- 範囲外: 主の実 Codex アカウント 2 つでの `cdx` の実機、自動コンパクトの実機試行そのもの（本体が実装後に行う）
