# 変更 1 件あたりのトークンと時間を前後で比べる

仕様とテストの進め方を変える前と後で、変更（issue）1 件あたりの消費と時間がどう変わったかを比べる手順。工程（仕様を書く・仕様レビュー・実装・仕上げ・レビュー・ゲート）ごとの内訳は、台帳には残らず会話ログからしか出せない。会話ログは 30 日で消えるので、**消える前に `collect` で CSV にして残す**。`compare` は CSV を入力にするので、ログが消えたあとでも比べられる。

スクリプトは `plugins/cost-ledger/scripts/phase_breakdown.py`（python3 3.8 以上、標準ライブラリだけ。会話ログと台帳は読むだけ）。

## 1. 測る（collect）

```bash
python3 plugins/cost-ledger/scripts/phase_breakdown.py collect 2026-12-06 /path/to/after.csv
```

- 開始日は `YYYY-MM-DD`。この日以降に更新された会話ログだけを読む
- 出力は issue ごとに 1 行の CSV。列は `消費/<役割>`（重み付き。入力 1・キャッシュ書き 1.25・キャッシュ読み 0.1・出力 5）、`秒/<役割>`、`テスト実行回数`、`テスト実行秒`、`消費/openspecに触れた応答`、`消費/テスト実行の応答`、`消費/合計`
- 標準出力の最後の 1 行に、issue 数・合計・1 件あたりの中央値が出る
- issue への帰属は、コスト台帳（`COST_LEDGER_PATH`、未設定なら `~/.claude/cost-ledger/ledger.jsonl`）→ 会話ログのパスの `issue-<番号>` の順。どちらでも決まらないセッションは出力に入らない
- 読み取り元を変えるオプション: `--projects-dir`（既定 `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects`）、`--ledger`、`--project-glob`（既定 `*claude-harness*`）

**いつ測るか**: 新しい流れで作業した issue が溜まってきたら、会話ログが消える 30 日より前に 1 回出して CSV を保存する。以後は同じ CSV に足さず、期間ごとに別の CSV にする。

## 2. 変える前の基準値を取り出す

変える前の基準値（2026-11-05〜12-05、158 件）は、親エピック #1980 のコメント「変える前の基準値」の `<details>` の中の csv ブロックにある。ファイルにする:

```bash
gh issue view 1980 -R oratta/claude-harness --json comments --jq '.comments[].body' \
  | awk '/^```csv/{f=1;next} /^```/{f=0} f' > /path/to/before.csv
```

## 3. 比べる（compare）

```bash
python3 plugins/cost-ledger/scripts/phase_breakdown.py compare \
  --before /path/to/before.csv --after /path/to/after.csv \
  [--before-issues 1,2,3] [--after-issues 4,5,6] [--csv /path/to/diff.csv]
```

- 組ごとの 1 件あたりの中央値を、項目ごとに「前・後・差（後 − 前）・増減率」で並べる。件数が偶数のときは、昇順に並べた `件数 ÷ 2` 番目（上側）の値。基準値の 456 万と同じ定義
- `--before-issues` / `--after-issues` を付けると、その番号の行だけで比べる（付けなければ CSV の全行）。CSV に無い番号は件数に数えず、標準エラーに知らせる
- 片方にしか無い列は、無い側を 0 として比べる

## 判断のしかた

- **20 件たまるまで判断しない。** 変更ごとにばらつきが大きく、少ない件数の中央値では差が揺らぐ
- **大きさの違いを先に確かめる。** 変更の大きさが違えば消費も違う。仕様とテストを除いた差分の行数を、前と後の issue それぞれについて取り（例: 閉じた PR の `git diff --numstat <base>...<head> -- . ':!openspec' ':(exclude,glob)**/tests/**'` の合計）、2 組で並べて中央値が近いことを確かめてから消費を比べる。差分の行数はこのスクリプトでは出さない
- 本体セッション（`消費/main`）は工程に分けられないので、本体は `消費/合計` の 1 件あたりでだけ比べる
- Codex に任せた分は別のログ（Codex 側のセッション記録）にあり、対象外。harness の開発の 1% 未満なので足していない

## 数えかたの限界

文字列の一致で判定しているので、過大に数えることがある。基準値と同じ出し方なので、前後の比較は同じ偏りの中で行える。

- Bash のコマンドに `bats` / `pytest` の語があれば、テスト実行として数える（`git commit -m "bats を直す"` も 1 回に数える）
- ツール呼び出しの入力に `openspec` の文字列があれば、「openspec に触れた応答」に数える
- 台帳でも会話ログのパスでも issue が決まらないセッションは、どの行にも入らない
- 台帳で複数の issue に触れたセッションは、最も多い 1 つの issue に全部入る
