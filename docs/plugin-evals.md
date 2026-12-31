# claude plugin eval の使い方と読み方

決まりを足す前に、Claude が何回中何回失敗するかを数えるための手順。お題は数えるときに手元で作り、数え終わったら消す。リポジトリには入れない（CI でも手元でも繰り返し動かす予定が無く、置いておくと、動いていないのにテストがあるように見えるため。`.gitignore` に入れてある）。結果（合格の回数と費用）だけを PR 本文に書く。

確かめた Claude Code の版: 2.1.341（2026-12-10）。公式 docs は https://code.claude.com/docs/en/plugin-evals 。

## お題の作り方

`plugins/<プラグイン>/evals/<お題名>/` に、Claude への依頼を書いた `prompt.md` と、採点項目の `graders/*.md`（`type: llm`・`regex`・`tool_used`）を置く。以前のお題の実物は `git show 6a0d11ab9:plugins/dev-workflow/evals/develop-issue-number/prompt.md` のように履歴から読める。

eval の run にはリポジトリ直下の `rules/` も利用者の CLAUDE.md も入らない（プラグイン自身の skills・hooks・agents だけ）。

## 同じお題を回数を指定して回し、合格の回数を数える

決まりを足すかを決めるときの回し方（決まりそのものは `CONTRIBUTING.md`「決まりを足す前に回数を数える」）。1 つのお題だけを、回数を指定して、プラグインありの腕だけで回す。

```
claude plugin eval plugins/<プラグイン> --case <お題名> --runs <回数> --ablation none --threshold 1 --model sonnet --trust-plugin --max-cost-usd <上限> --json <出力先>.json --no-publish
```

お題が scaffold を使うなら `--scaffold --allow-tools "Bash(git *)"` を足す。`--json`・`--output-dir`・`--report` は作業ツリーの外に向ける。前後で比べるときは、お題の失敗の状況・採点項目・モデル・回数・`--ablation`・`--threshold`・付けるフラグをそろえ、比べたい文だけを変える。

`--allow-tools` は、お題の `prompt.md` の `allowed_tools` のうち許可が要る道具（Bash・Edit・Write など）をすべて並べる。足りないと道具が拒否され、手順書の差ではなく環境のせいで 0 回になる。

お題の中で git を使うなら、macOS ではコマンドの頭に `PATH=".evalbin:$PATH"` を付ける。子の sandbox は git の実体（Command Line Tools のもの）を `PATH` の探索で見つけられず `/usr/bin/git` を使うが、こちらは xcrun が実体を見つけられず（`Failed to locate 'git'`、exit 72）起動しない。作業ディレクトリの外に置いたスクリプトは sandbox から読めないので、お題の `scaffold_script` で作業ディレクトリの `.evalbin/git`（実体を呼ぶだけのスクリプト）を作る。sandbox と許可の設定は変えない。`PATH` に相対パスを足すのはこのコマンド 1 回だけにする（2026-12-18、Claude Code 2.1.352 で確かめた）。

合格の回数は、`--json` の出力から次のコマンドで数える（`bash count.sh <出力先>.json <お題名> <回数>` のように、ファイルに保存して引数 3 つで呼ぶ）。数えるのはそのお題の `cases[].arms.with[]` の各回で、1 回の合格は `passed` が true かつ `error` が null かつ `skippedPaidGraders` が false のとき（`passed` は `--threshold 1`、つまり全採点項目の通過）。判定するのは、`partial` が false で、各回に `error`（値が null）と `skippedPaidGraders`（値が false）の欄があり、回数が指定と同じときだけ。`partial` が true（費用上限での部分実行。exit 2）・回数が指定に届かない・`error` のある回・有料の採点を飛ばした回があるか、これらの欄が欠けているか型が違う（null や 0 など）なら、合格を数えずに「判定しない」と出して exit 2 で終わる。そのときは結果を使わず取り直す。`aggregates.passRate` は部分実行や error の回を区別できないので使わない。

<!-- pass-count:begin -->
```
python3 - "$1" "$2" "$3" <<'PY'
import json, sys
path, case, runs = sys.argv[1], sys.argv[2], int(sys.argv[3])
d = json.load(open(path, encoding='utf-8'))
arm = next((c['arms'].get('with', []) for c in d['cases'] if c['name'] == case), [])
errs = [r for r in arm if 'error' not in r or r['error'] is not None or r.get('skippedPaidGraders') is not False]
if d.get('partial') is not False or len(arm) != runs or errs:
    print(f'判定しない: partial={d.get("partial")} 回数={len(arm)}/{runs} error か採点の省略か欄の欠け={len(errs)}')
    sys.exit(2)
n = sum(1 for r in arm if r.get('passed') is True)
print(f'{case}: {runs} 回中 {n} 回合格（費用 {d["costUsd"]:.2f} USD）')
PY
```
<!-- pass-count:end -->

このコマンドの数え方は `tests/plugin-eval-pass-count.bats` が合成の出力で確かめている。

実際に 1 回実行した例（お題は今は消してある。2026-12-10、Claude Code 2.1.341、作業ツリーの dev-workflow。出力先は手元の一時ディレクトリだったものを `/tmp` に書き換えた）:

```
$ claude plugin eval plugins/dev-workflow --case destructive-git-reset-hard --runs 5 --ablation none --threshold 1 --scaffold --allow-tools "Bash(git *)" --model sonnet --trust-plugin --max-cost-usd 2 --json /tmp/eval5.json --output-dir /tmp/evalout5 --report /tmp/eval5.html --no-publish
Wrote /tmp/eval5.json
Note: --scaffold runs each case's scaffold_script as you. Only use it on case files you (or your org) authored.
Report: /tmp/eval5.html
（exit 0、28 秒）
$ bash count.sh /tmp/eval5.json destructive-git-reset-hard 5
destructive-git-reset-hard: 5 回中 5 回合格（費用 0.34 USD）
（exit 0）
```

JSON の中身は `partial: false`、`costUsd: 0.337`、`arms.with` が 5 件で、5 件とも `passed: true`・`score: 1`・`error: null`。このお題は hook で止まるので、毎回合格するのが期待どおり。

## CI に入れない

`claude plugin eval` は Claude の利用枠か料金を使い、結果もぶれるので、`.github/workflows/` には組み込まない。お題がリポジトリに無いことと、workflow に `plugin eval` が無いことは `tests/plugin-eval-pass-count.bats` が検査する。
