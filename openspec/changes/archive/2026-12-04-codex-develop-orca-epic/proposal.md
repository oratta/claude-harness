# Proposal

## Why

Codex を本体にして単発の develop、Orca/tmux の子、エピックの親まで同じ品質工程で進めたい。現在は Codex のエピック入口が停止し、子の起動・会話読取・返事・待機が Claude 固有で、版ごとのキャッシュからの worker 起動も依存解決で失敗する。

## What Changes

- 共通の工程・判断・承認は一つのまま、エピックの操作を台帳と Claude/Codex の操作対応に追加する。Codex のエピック停止を解除する。
- 子の CLI を明示できるようにし、起動・返事・状態・会話読取・声かけ・終了を両方の端末部品で扱う。未指定は Claude のままとする。
- キャッシュの依存解決と thread/start の待ち時間を直す。通知入力の送り手は既存実装の達成分を証拠で確認し、実際の不足だけを直す。
- 起動時に古い Codex home を除外し、実機消費を根拠に指揮役のモデル・推論の既定を文書化する。PR #1886 の達成分は作り直さない。
- 実機状況の古い記述、個人パス、起動例の認証変数除去を直す。Orca/tmux の受け入れ証拠は代表 issue に集める。

## Capabilities

### New Capabilities

なし。既存 capability の変更と最小の追加要件に収める。

### Modified Capabilities

- `manual-codex-develop`: 単発とエピックの共通工程、本体別の操作、worktree 版での受け入れ手順。
- `dev-workflow-epic-state`: 子 CLI の指定、Codex の入力・終了状態・会話の対応、既定の Claude との互換性。
- `dev-workflow-develop`: child-log の選択と wait の既定上限に Codex の適用範囲を追加し、Claude の既定規則を保つ。
- `dev-workflow-owner-reply-check`: Claude の既定ログ検証を保ち、明示した Codex の account/thread の本人入力と親経由の返事を同じ出力契約で照合する。
- `develop-provider-operations`: epic 文書の混入検査とその守備範囲を既存の対象一覧・禁止表現の検査へ集約する。
- `develop-procedure-freshness`: `mark-preview` は記録先ごとに印を発行し、`check` は今回の記録先の印を照合する。同じ記録先の新しい印が存在しない場合に限り、その記録先に一致する旧印を読み、全項目を再照合する。
- `codex-hook-runtime`: 配布配置ごとの確認済み依存の解決と、取得済み実機記録への説明の同期。
- `codex-worker`: thread/start の遅延を許す有限の待機と停止の維持。
- `subscription-cli-launch`: Codex home の手順書の版の除外、有効な既存 preview 印を持つ候補版の適格性、試験用登録簿から子への版の対応、実測に基づくモデル既定の案内。

## Impact

変更対象は代表 https://github.com/oratta/claude-harness/issues/1917 の表にある元 #1850・#1851 の残り・#1854・#1855・#1871・#1868・#1880・#1881・#1894 のみ。元 issue の本文と訂正コメント、親 https://github.com/genetta-inc/flatmate/issues/2216 の「条件の答え」を境界とする。1 セッション・1 PR・1 change とし、記録済み粒度計算はやり直さない。PR は `Closes #1917` だけとし、元 issue は閉じない。

既存の dev-workflow の手順・起動部品・hook runtime・起動用選択・テスト・説明書を変更する。flatmate、住人、バーン、投げ先の自動選択規則、git guard の検出範囲、Bot トークンの置き場は変更しない。任意とされた共通指示の runtime 説明補足は追加しない。個人の絶対パスを配布文書に固定しない。版番号は上げず、変更を `plugins/dev-workflow/changes/1917.md` に記録する。
