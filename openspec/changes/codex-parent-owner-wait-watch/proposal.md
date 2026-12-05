## Why

子全員が主の返事かマージを待つ実機試験で、Codex 親は依頼を最終発言にしてターンを終え、元の見張りを回収しなかった。Claude のインストール済みキャッシュでは、使用中のプロセスを記録する `.in_use` がディレクトリになり、Codex 役の起動前照合が失敗した。

## What Changes

- 別セッション方式の親が主への依頼を出した後、元の見張りを回収し、開いている子の close を追って完了条件の確認まで進む手順を明記する。
- Claude の版別キャッシュのルート直下にある `.in_use` ディレクトリを、その配下ごと内容照合から除く。照合対象のファイルと依存の検証は維持する。
- Codex local キャッシュでは、Codex が導入時に command から作る `.codex-plugin/migrated-command-skills/source-command-<名前>/SKILL.md` を、対応する command があり中身が SKILL.md だけのときに限り内容照合から除く。
- 両 CLI の親で全員主待ちからの完走を観測する。開始時の版検査が `continue` の負例と、主の二つの実アカウントでの Codex 子起動も実機で確認する。

## Capabilities

### New Capabilities

なし。

### Modified Capabilities

- `dev-workflow-develop`: 主への依頼後の見張りの継続、close の処理、完了条件確認。
- `develop-provider-operations`: Codex 親が全員主待ちでも元の wait を同一ターンで回収する手順。
- `codex-hook-runtime`: Claude のキャッシュが管理する `.in_use` と、Codex local キャッシュの command 由来の skill の内容照合範囲。

## Impact

dev-workflow のエピック親手順、provider 操作対応、キャッシュ照合の実装と回帰検査。開始時の版検査と実アカウントによる選択は既存の運用で実機確認する。
