## Context

切り替えの許可はすでに「開始時の指定を途中で変えるには主の承認と `profile 変更:` の記録」という規則に含まれる。足りないのは、どの条件で切り替えるかの表と、記録と準備を 1 回で済ます手段である。

## Decisions

- **変更後の指定はスクリプトが作る**: develop 全体の profile を組み込み名に替えると実装役まで変わる。そこで、変更前の構成の `review` / `impl-review` だけ `executor: claude`（account=current）にした形式版 2 の profile を 1 つ書いた profile-file を、スクリプトが一時ディレクトリに作る。profile-file は profile 名の指定とセットで使う（`codex-develop.py` の既存の制約）ので、名前は `<変更前の名前>-claude-review`。変更前が組み込み名なら `references/codex-role-profiles.json` から、外部ファイルなら `--base-file` から読む。本体が作る案は、毎回書き方を考えることになり止まる原因を残すので採らない
- **無指定で始めたとき**: 直前の request が返した `execution_config.profile` を `--from` に使い、`--auto` で記録の変更前を `無指定（直前の構成 <名前>）` と書く。account は `--codex-account`（既定 current）、`codex_home` は以後の `--account-home` に使う。切り替えると明示指定になり phase ごとの選び直しが止まるが、無指定→明示は既存の `profile 変更:` の規則の内側なので、承認依頼にその旨を書く。両方対象外にすると既定の始め方で毎回止まり、受け入れ条件の 1 コマンドを満たさない
- **旧形式は対象外**: `execution_config` を持たず、直すには範囲外の `codex-develop.py` が要る。表に「主に聞く」行を置く
- **順序と失敗時**: 一時ディレクトリ → profile-file → 投稿の順。投稿が失敗したら一時ディレクトリを消して非ゼロ。投稿されない切り替えを残さないため、投稿を最後にする
- **返すパスは解決後**: `cd -P` で symlink を解決した値（`/private/tmp/rv-XXXXXX`）を返し、40 文字の判定もそれで行う。実際に bats やソケットが見るのは解決後のパスだから
- **既存規則に乗る**: 新しい許可の仕組みは作らず、`profile 変更: A → B` の行と主の承認の引用を投稿するだけにする。temp-write-review を `request` で Claude に強制切替しない既存の要件は変えない
- **長い一時パスは切り替えの理由にしない**: 原因は置き場の長さなので、切り替えず短い一時ディレクトリで同じ Codex に再実行させる（`--prepare-only`）。他の案（常に切り替える）は Claude 枠を消費するので採らない
- **一時ディレクトリの置き場**: 既定は `/tmp`（macOS の `$TMPDIR` は `/var/folders/...` で長い）。環境変数 `REVIEW_SWITCH_TMP_BASE` か `--tmp-base` で変えられる（テストで差し替える）。名前は `rv-XXXXXX`。絶対パスが 40 文字を超えたら失敗にする（bats やソケットのパス長の上限より十分短い）
- **展開済みのパスを返す**: 標準出力に `TMPDIR=<絶対パス>` の行を返し、呼び出し側が起動文へ展開済みの値として埋める
- **スクリプト名**: issue の予定どおり `review-switch-claude.sh`
- **記録先への投稿**: `gh issue comment` / `gh pr comment` は `--kind issue|pr` で選ぶ

## 前提

スクリプトは `gh`（記録先へのコメント権限）・`mktemp`・`jq` を使う。

## Risks

- 承認の引用が本当に主の発言かは検証しない（文書の規則どおり）
