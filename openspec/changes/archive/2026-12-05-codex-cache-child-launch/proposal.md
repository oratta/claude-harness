## Why

Codex の親が実読込キャッシュから Codex の子を起こすと、Codex が導入時に command から作る skill が余分なファイルとされ、子の launch が `content_mismatch` で止まった。 [停止記録](https://github.com/oratta/codex-develop-trial/issues/65#issuecomment-7429746447)
直した候補での再試験では、子と作業役が共通手順を読む前に `printenv CODEX_HOME` などを打って secret guard に拒否され、完走しなかった（#57・#66）。docs の群 6.3 の起動手順は候補 worktree の `epic-dispatch.sh` を使うと書いており、キャッシュからの起動の試験と食い違っている。

## What Changes

- Codex local キャッシュでは、Codex が導入時に command から作る `.codex-plugin/migrated-command-skills/source-command-<名前>/SKILL.md` を、対応する command があり中身が SKILL.md だけのときに限り内容照合から除く（仕様レビュー APPROVE 済みの追補を、2 本目でアーカイブ済みの change から移す）。
- docs の「群 6.3 の Codex 子を起動する」で、子の起動に実読込キャッシュ（`verified.json` の `installed_path`）の `scripts/epic-dispatch.sh` を使う。
- 環境変数を `printenv` / `env` で読まず `echo "${名前:-unset}"` で 1 つずつ読む指示を、試験の開始入力（dispatch が組む子の入力と docs の単発の初回入力）と作業役の共通指示に、共通手順より先に書く。作業役の共通指示には hook に拒否されたコマンドの全文を return に書くことも足す。secret guard の規則は変えない。
- Codex の親が実読込キャッシュから Codex の子を起こし、意図した拒否のほかに secret guard で止まらず Draft PR とゲートまで進んで完走することを実機で確かめる。主の実 Codex アカウント 2 つでの子の起動はこの change の外に置く。

## Capabilities

### New Capabilities

なし。

### Modified Capabilities

- `codex-hook-runtime`: Codex local キャッシュの command 由来の skill の内容照合範囲。
- `manual-codex-develop`: 群 6.3 の子の起動元、開始入力と作業役の共通指示に書く環境変数の読み方、実機の合格の基準。

## Impact

dev-workflow のキャッシュ照合（`codex-guard-source.py` とリゾルバの固定ハッシュ）、`epic-dispatch.sh` の試験用の起動入力、`docs/codex-develop.md`、`skills/develop/references/roles/worker/common.md`、それぞれの回帰検査。capability-registry の secret guard は変えない。
