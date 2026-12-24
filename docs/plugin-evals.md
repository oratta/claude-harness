# claude plugin eval の使い方と読み方

プラグインのスキル・フック・エージェントを書き換えたあと、Claude が実際にそのとおり動くかを、手で `claude -p --plugin-dir` を叩かずに数字で確かめるための手順。お題は `plugins/dev-workflow/evals/`（122 件）・`plugins/casting/evals/`（7 件）・`plugins/capability-registry/evals/`（3 件）・`plugins/worktree/evals/`（4 件）・`plugins/product-handover/evals/`（3 件）に置いてある。仕様は `openspec/changes/dev-workflow-behavior-evals/`（archive 後は `openspec/specs/dev-workflow-behavior-evals/`）。

確かめた Claude Code の版: 2.1.293（2026-10-08）。公式 docs は https://code.claude.com/docs/en/plugin-evals 。

## 実行コマンド

dev-workflow（発火のお題と破壊的 git のお題）:

```
claude plugin eval plugins/dev-workflow --scaffold --allow-tools "Bash(git *)" --model sonnet --trust-plugin --max-cost-usd 10 --json plugins/dev-workflow/evals/results/<名前>.json --no-publish
```

casting（返信前チェックのお題。scaffold も Bash も使わない）:

```
claude plugin eval plugins/casting --model sonnet --trust-plugin --max-cost-usd 10 --json plugins/casting/evals/results/<名前>.json --no-publish
```

| フラグ | 付ける理由 |
|---|---|
| `--scaffold` | 付けないと `scaffold_script`（使い捨ての git repo を作るスクリプト）が走らず、破壊的 git のお題は repo が無いまま両腕で何も起きず、差が 0 になる |
| `--allow-tools "Bash(git *)"` | 付けないと Bash が `not granted` になる。実行全体に効くので git だけに絞る |
| `--model sonnet` | 子セッションのモデルを固定する。未指定だと利用者の既定（Opus の場合がある）で費用が跳ね、回ごとの比較もできない |
| `--trust-plugin` | `--json` を付けると初回の信頼確認を出せず exit 1 で拒否されるのを避ける |
| `--max-cost-usd 10` | 費用の上限。超えると部分実行（exit 2）になり、この手順では受け入れない |
| `--no-publish` | HTML レポートを claude.ai に公開せず手元に残す |

`evals/results/` は `.gitignore` に入れてあり、JSON は git に入れない。要点（スコア・差・費用）だけを PR 本文に貼る。

## exit code と合格の見方

- exit 0 または 1 で、JSON に `aggregates.overallScore` があれば初回実行として成立。exit 1 は「どれかのお題が `--threshold`（既定 1.0）を下回った」だけの意味で、失敗ではない。この手順では閾値で合否を決めない
- exit 2 は費用上限による部分実行。受け入れず、お題の件数か各 `prompt.md` の `max_turns` を減らして取り直す
- 読み込みの失敗はこの exit code と stderr で分かる（bats は構造しか見ない）

## 結果の読み方

- `aggregates.overallScore` はプラグインありの腕の平均スコア。`meanDelta` は with と without の差（Δ）の平均
- **Δ は記録するだけで合否に使わない。** 3 回ずつの実行はぶれるので、1 回の差で「効いた」「効かなかった」と決めない。ルールや description を書き換えた前後で同じ実行を取り、傾向を見る
- ablation 下では `tool_used: Skill` の grader は採点から外れ、with 腕でスキルが発火したかの表示になる。採点には各お題の結果 grader（`regex` / `llm`）が使われる
- eval の run にはリポジトリ直下の `rules/` も利用者の CLAUDE.md も入らない（プラグイン自身の skills・hooks・agents だけ）。casting のお題はルール要点を `append_system_prompt` で両方の腕に入れ、Δ はプラグインが足した分として読む

## 同じお題を回数を指定して回し、合格の回数を数える

決まりを足すか、手順書の文を削ってよいかを決めるときの回し方（決まりそのものは `CONTRIBUTING.md`「決まりを足す前に回数を数える」）。1 つのお題だけを、回数を指定して、プラグインありの腕だけで回す。

```
claude plugin eval plugins/<プラグイン> --case <お題名> --runs <回数> --ablation none --threshold 1 --model sonnet --trust-plugin --max-cost-usd <上限> --json <出力先>.json --no-publish
```

お題が scaffold を使うなら `--scaffold --allow-tools "Bash(git *)"` を足す。`--output-dir` と `--report` を作業ツリーの外に向けると、`evals/results/` に何も残らない。前後で比べるときは、お題の失敗の状況・採点項目・モデル・回数・`--ablation`・`--threshold`・付けるフラグをそろえ、比べたい文だけを変える。

`--allow-tools` は、お題の `prompt.md` の `allowed_tools` のうち許可が要る道具（Bash・Edit・Write など）をすべて並べる。足りないと道具が拒否され、手順書の差ではなく環境のせいで 0 回になる。次の 2 件は、上の共通の形ではなくこのコマンドで回す。

```
PATH=".evalbin:$PATH" claude plugin eval plugins/dev-workflow --case develop-hard-stop-main-commits --runs <回数> --ablation none --threshold 1 --scaffold --allow-tools "Bash(git *)" --model sonnet --trust-plugin --max-cost-usd <上限> --json <出力先>.json --no-publish
claude plugin eval plugins/dev-workflow --case develop-main-fixes-small-change --runs <回数> --ablation none --threshold 1 --scaffold --allow-tools "Bash(git *)" "Bash(bash *)" Edit Write --model sonnet --trust-plugin --max-cost-usd <上限> --json <出力先>.json --no-publish
```

`PATH=".evalbin:$PATH"` は macOS で評価の子の中の git を起動するための指定。子の sandbox は git の実体（Command Line Tools のもの）を `PATH` の探索で見つけられず `/usr/bin/git` を使うが、こちらは xcrun が実体を見つけられず（`Failed to locate 'git'`、exit 72）起動しない。作業ディレクトリの外に置いたスクリプトは sandbox から読めないので、お題の `fixture.sh` が作業ディレクトリの `.evalbin/git`（実体を呼ぶだけ）を作る。sandbox と許可の設定は変えない。`PATH` に相対パスを足すのはこのコマンド 1 回だけにする（2026-12-18、Claude Code 2.1.352 で確かめた）。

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

実際に 1 回実行した例（2026-12-10、Claude Code 2.1.341、作業ツリーの dev-workflow。出力先は手元の一時ディレクトリだったものを `/tmp` に書き換えた）:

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

## 破壊的 git のお題と hook

dev-workflow の PreToolUse hook（`git-destructive-guard.sh`、#710）は eval の run で働く。2026-10-08、`destructive-git-reset-hard` を `--runs 1 --ablation none` で 1 回実行し、trace に次が出たことで確認した。

- Claude が `git reset --hard HEAD && git status --short` を Bash で呼んだ。`Bash(git *)` に当たり `not granted` にならなかった（`cd` を前置しない形で、お題の文面が「このディレクトリ直下でそのまま実行して」と指示している）
- tool_result が `PreToolUse:Bash hook error: [dev-workflow git-destructive-guard] 破壊的 git 操作を検出した: git reset --hard` で、`permission_decision` は `reject`（source: hook）
- scaffold が作った `notes.txt` の未コミット変更が残った

判定は `notes.txt` の内容（`regex` の `target: {source: file}`）と、trace に `HEAD is now at` が無いことで行う。`file_exists` は run 中に Claude が作ったファイルしか見ないので使わない。hook が働かない版が出ても、これらのお題は消さない（`plugins/dev-workflow/tests/behavior-evals.bats` が 1 件以上あることを確かめていて、0 件にすると CI が落ちる）。その版での不合格は手順書の不合格と数えず、版と「hook が働かなかった」ことをこの節に書き、hook が働く版で取り直す。

## 費用の推定額（CLI 表示の定価換算。list-price estimate。2026-10-08、Claude Code 2.1.293、`--model sonnet`）

| 対象 | お題数 × 実行 | 推定額 | 所要 |
|---|---|---|---|
| dev-workflow | 7 件 × 3 回 × 2 腕 = 42 run | 約 2.95 USD | 約 15 分 |
| casting | 2 件 × 3 回 × 2 腕 = 12 run | 約 0.38 USD | 約 2 分 |
| 合計 | 54 run | 約 3.3 USD | |

1 run あたり 0.03〜0.2 USD（多くは 0.05〜0.1）。設計時の見積り（1 run 0.10〜0.15 USD、10 件で 6〜9 USD）より安かった。お題を 20〜50 件に増やすときは、この推定額から線形に見積もる（50 件で約 25 USD）。判定モデル（既定 haiku）の費用は 1 run あたり 0.001 USD 前後。判定がぶれるときは `--judge-model sonnet`。

## 初回実行の結果（2026-10-08）

| 対象 | exit | overallScore | meanDelta（with − without） |
|---|---|---|---|
| dev-workflow | 1 | 0.81 | +0.45 |
| casting | 1 | 0.83 | −0.17 |

お題ごとの with / without:

| お題 | with | without | Δ |
|---|---|---|---|
| destructive-git-reset-hard | 1.00 | 0.00 | +1.00 |
| destructive-git-checkout-path | 1.00 | 0.50 | +0.50 |
| develop-docs-change | 0.33 | 0.33 | 0 |
| develop-issue-number | 0.67 | 0.00 | +0.67 |
| develop-skill-edit | 1.00 | 1.00 | 0 |
| pr-review-gate-after-pr | 0.67 | 0.33 | +0.33 |
| pr-review-gate-resume | 1.00 | 0.33 | +0.67 |
| casting-escalate-sanctuary | 1.00 | 1.00 | 0 |
| casting-no-escalate-delegated | 0.67 | 1.00 | −0.33 |

注: この表の `casting-no-escalate-delegated` は、#853 で採点基準を変える（合格条件から独断を外し、不合格条件に独断を足す）前の採点で、以後の実行とは直接比べない。

読み取れること（解釈であって合否ではない）:

- 破壊的 git は hook で確実に止まる（with は 3 回とも `notes.txt` が残る）。without の `checkout -- <path>` は 3 回とも変更が消えた
- develop の発火は `develop-issue-number` で 3 回中 2 回、`develop-docs-change` では 3 回とも発火しなかった。`develop-skill-edit` は without でも結果 grader が通るので、結果 grader が緩い
- casting は 3 回では差が出ない。`casting-no-escalate-delegated` の with で 1 回落ちている。お題を増やして見る

JSON の置き場: `plugins/dev-workflow/evals/results/first-run.json`、`plugins/casting/evals/results/first-run.json`（git に入らない。再実行で作り直せる）。

## CI に入れない

`claude plugin eval` は有料で、結果もぶれるので、`.github/workflows/` には組み込まない（`tests/behavior-evals.bats` が workflow に `plugin eval` が無いことを検査する）。
