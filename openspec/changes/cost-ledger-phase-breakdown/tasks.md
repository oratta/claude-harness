## 1. 集計スクリプト

- [x] 1.1 `collect`: 会話ログと台帳を読み、issue ごと・工程ごとの CSV を出す（重み・役割分け・稼働秒・テスト実行・帰属・列の和集合）。触る範囲: `plugins/cost-ledger/scripts/phase_breakdown.py`（新規）
- [x] 1.2 `compare`: 2 組の CSV と issue 番号の一覧から、項目ごとの中央値・差・増減率を出す。基準値 CSV を入力にできる。触る範囲: `plugins/cost-ledger/scripts/phase_breakdown.py`（新規）

## 2. テスト

- [x] 2.1 見本の会話ログ・台帳を bats の中で合成し、`collect` を確かめる。項目: 工程別の内訳（本体・worker の工程・仕様レビュー・gate）・テスト実行と openspec の応答・列名と開始終了・開始日より古いログ・同数の重複は後の行・出力トークンが大きい行・稼働秒の 600 秒上限・台帳の帰属が優先・台帳が無いときのパス帰属・帰属できないセッション・`--project-glob`・開始日の書式エラー・`bats` 語の過大計上。触る範囲: `plugins/cost-ledger/tests/phase-breakdown.bats`（新規）
- [x] 2.2 `compare` を確かめる。項目: 呼び出し形と `--csv`・偶数件は上側の中央値・前が 0 のときの増減率が空・片方にしか無い列・CSV に無い番号・collect の出力を入力にできる。触る範囲: `plugins/cost-ledger/tests/phase-breakdown.bats`（新規）

## 3. 手順書

- [x] 3.1 使い方（基準値 CSV を #1980 のコメントの `<details>` 内の csv ブロックから `gh issue view 1980 --json comments` で切り出して `compare --before` に渡す手順も書く。いつ・どのコマンドで測るか、20 件まで判断しない、差分の行数を並べて大きさを確かめる）を書く。触る範囲: `plugins/cost-ledger/docs/phase-breakdown.md`（新規）、`plugins/cost-ledger/README.md`（コマンドの節の近くにリンクを足す）
- [x] 3.2 変更の記録を書く。触る範囲: `plugins/cost-ledger/changes/1976.md`（新規）

## 4. 確認

- [x] 4.1 `bash scripts/test.sh` が exit 0
