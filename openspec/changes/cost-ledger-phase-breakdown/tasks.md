## 1. 集計スクリプト

- [ ] 1.1 `collect`: 会話ログと台帳を読み、issue ごと・工程ごとの CSV を出す（重み・役割分け・稼働秒・テスト実行・帰属・列の和集合）。触る範囲: `plugins/cost-ledger/scripts/phase_breakdown.py`（新規）
- [ ] 1.2 `compare`: 2 組の CSV と issue 番号の一覧から、項目ごとの中央値・差・増減率を出す。基準値 CSV を入力にできる。触る範囲: `plugins/cost-ledger/scripts/phase_breakdown.py`（新規）

## 2. テスト

- [ ] 2.1 見本の会話ログ・台帳を作り、`collect` の列と値・帰属・重複応答・古いログの除外を確かめる bats。触る範囲: `plugins/cost-ledger/tests/phase-breakdown.bats`（新規）、`plugins/cost-ledger/tests/fixtures/`（新規の見本）
- [ ] 2.2 `compare` の 2 組・基準値形式の CSV・片方にしか無い列・CSV に無い番号を確かめる bats。触る範囲: `plugins/cost-ledger/tests/phase-breakdown.bats`（新規）

## 3. 手順書

- [ ] 3.1 使い方（基準値 CSV を #1980 のコメントの `<details>` 内の csv ブロックから `gh issue view 1980 --json comments` で切り出して `compare --before` に渡す手順も書く。いつ・どのコマンドで測るか、20 件まで判断しない、差分の行数を並べて大きさを確かめる）を書く。触る範囲: `plugins/cost-ledger/docs/phase-breakdown.md`（新規）、`plugins/cost-ledger/README.md`（コマンドの節の近くにリンクを足す）
- [ ] 3.2 変更の記録を書く。触る範囲: `plugins/cost-ledger/changes/1976.md`（新規）

## 4. 確認

- [ ] 4.1 `bash scripts/test.sh` が exit 0
