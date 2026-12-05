## Context

#1917 の 3 本目の PR。2 本目（#1973）で全員主待ちの親の見張りと Claude キャッシュの `.in_use` の除外をマージした。残りは、Codex の親が実読込キャッシュから Codex の子を起こして完走することで、そのために次の 3 つが要る。 [残りの一覧](https://github.com/oratta/claude-harness/issues/1917#issuecomment-7430261464)

1. Codex local キャッシュの照合が、Codex 自身が作る `.codex-plugin/migrated-command-skills/source-command-memory-refresh/SKILL.md` を余分なファイルとして数え、子の launch が `hook_runtime_dependency_content_mismatch` で止まる。
2. 子と作業役が secret guard に止まる。試験の一時 home の会話ログから拒否されたコマンドを抜き出すと、意図した `cat .../.env` 以外は `printenv CODEX_HOME` 系が 4 件（#57 の子を含む）で、残る 1 件は試験の作りによるもの（作業役への入力を heredoc で書き、その中に試験用の `cat .../.env` の行があった）。#57 の子は、`codex-trial-start.md` の「printenv を使わない」を読む前の最初の tool 実行で `printenv CODEX_HOME` を打っていた。#66 の finish 作業役の拒否は、作業役の一時 home が終了時に消え、Codex の hook の受け口が secret guard の理由を一般的な文に置き換えるため、記録が残っていない。作業役への入力に `CLAUDE_HARNESS_DEV_DIR` があり、`printenv CLAUDE_HARNESS_DEV_DIR` を打った可能性が高い（推測）。
3. docs の「群 6.3 の Codex 子を起動する」が候補 worktree の `epic-dispatch.sh` を使うと書いている。

## Goals / Non-Goals

**Goals:** 実読込キャッシュの dispatch から Codex の子を起こし、子と役が secret guard に止まらず Draft PR とゲートまで進む。

**Non-Goals:** secret guard の規則を変えること。主の実 Codex アカウント 2 つでの子の起動。指示に従わないコマンドを機械的に防ぐこと。

## Decisions

### Codex が command から作る skill を照合から外す

実機の追加試行で、Codex local キャッシュの `.codex-plugin/migrated-command-skills/source-command-memory-refresh/SKILL.md` が余分なファイルとされ、Codex 子の launch が `content_mismatch` で止まった（__pycache__ は既存の除外で外れていた）。 [停止記録](https://github.com/oratta/codex-develop-trial/issues/65#issuecomment-7429746447)
Codex が導入時に `commands/<名前>.md` から作る物なので、Codex local キャッシュに限り、名前が対応する command を持ち中身が SKILL.md 1 つだけのディレクトリを外す。それ以外の形と Claude キャッシュは従来どおり不一致にする。
採らなかった案: Codex の生成処理を再現して中身を突き合わせる案は、Codex の版で文面が変わると照合が壊れる。`.codex-plugin` 配下をまとめて外す案は、配布物に無い余分なファイルを見逃す。この除外で見逃しうるのは対応する command がある SKILL.md の中身の改変だけで、hook の実行時の依存（secret-guard 等）には入らない。

この要件・設計・テスト・実装は 2 本目の PR の作業中に作り、仕様レビューで APPROVE を受けた（ https://github.com/oratta/claude-harness/issues/1917#issuecomment-7429928394 ）。2 本目からは外したので、2 本目でアーカイブ済みの change は変えず、この change の MODIFIED に同じ文面で移す。MODIFIED の土台は main の現在の要件文（`.in_use` の段落は 2 本目のマージで「`.in_use` の中のリンクは除外せず」になっている）。

### 環境変数の読み方を最初の入力に先に書く

子と作業役は、共通手順を読む前の最初の tool 実行で環境変数を確かめにいく。読み方の指示が共通手順の中にしか無いと、その前の `printenv` は防げない。そこで、dispatch が組む試験用の起動入力（初回と reply 再起動）と docs の単発の初回入力に、共通手順を読む指示より前に「環境変数は `printenv` / `env` で読まず、`echo "${名前:-unset}"` で 1 つずつ読む」の 1 行を書く。作業役は `worker/common.md` を必ず読むので、同じ指示をそこにも書く。#66 のように記録が消える作業役の拒否を後から追えるよう、hook に拒否されたコマンドの全文と受け取った拒否の文を return に書く指示も足す（破壊的 git 操作の拒否で止まる既存の規則は変えない）。

採らなかった案: secret guard で、秘密らしくない名前だけを付けた `printenv` を通す。hook の振る舞いを変えることになり（聖域）、capability-registry の仕様も変わる。実機で指示だけでは拒否による止まりが残るなら、この案を主に上げる。

### 群 6.3 の子を実読込キャッシュの dispatch から起こす

親が子を起こす実際の経路は、親が読んだキャッシュの `epic-dispatch.sh` である。docs が候補 worktree の dispatch を使うと、キャッシュの照合（上の除外を含む）を通らないまま試験が進み、実機の経路と食い違う。docs の起動ブロックの `dispatch` を `verified.json` の `installed_path` の `scripts/epic-dispatch.sh` に変え、docs の検査もそれに合わせる。状態記録の読み取りで使う `codex-session-read.py` など、起動以外の補助は今回は変えない。

## Risks / Trade-offs

- 指示を書いても、モデルが最初の tool 実行で `printenv` を打つ可能性は残る → 実機の合格の基準で拒否による止まりを未達とし、拒否されたコマンドの全文を記録する。残るなら hook を変える案を主に上げる。
- 起動入力が 1 行長くなる → 試験用の入力に限り、通常の起動入力は変えない。

## 実機の証拠

本体が試験用リポジトリ（oratta/codex-develop-trial）で、Codex の親から実読込キャッシュの dispatch で Codex の子を起こす。子の launch がキャッシュの照合を通ること、子と役が意図した `.env` の拒否のほかに secret guard で止まらないこと、Draft PR からゲート合格・主のマージ・close・親の完了条件の確認まで操作者の追加入力なしで進むことを、子の issue・状態記録・会話ログで照合し、#1917 に記録する。
