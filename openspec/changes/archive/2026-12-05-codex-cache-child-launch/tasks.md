## 1. Codex local キャッシュの照合

- [x] 1.1 Codex local キャッシュ直下の実ディレクトリ `.codex-plugin/migrated-command-skills` の直下で、名前が `source-command-<名前>`・照合元の commit に `commands/<名前>.md` が追跡され・中身が通常ファイルの `SKILL.md` 1 つだけのディレクトリを既存の内容照合から除く（保存ブランチ oratta/issue-1917-part3-wip の 53cd5558 と 10d292ee を取り込む）。リゾルバの固定ハッシュが main の `codex-guard-source.py` に合っていることを確かめる。確認は `python3 -B plugins/dev-workflow/tests/test_codex_hook_runtime.py` が exit 0。fixture で、対応する command の skill と `__pycache__/*.pyc` があっても依存を解決できること、対応する command が無い・SKILL.md 以外のファイルがある・リンクである・名前の形が違う・`.codex-plugin` の他の場所に余分なファイルがある場合は `content_mismatch` になること、Claude の版別キャッシュには除外が広がらないことを検査する。触る範囲: plugins/dev-workflow/scripts/codex-guard-source.py:29-50,159-163（migrated_command_skill・migrated_entry・cache_source の actual）、リゾルバの固定ハッシュ（plugins/dev-workflow/scripts/codex-hook-runtime.py:17、plugins/dev-workflow/hooks/codex/pretool-guard.py:19、plugins/dev-workflow/scripts/codex-worker.py:25）、plugins/dev-workflow/tests/test_codex_hook_runtime.py:117-446

## 2. 群 6.3 の子の起動元

- [x] 2.1 docs の「群 6.3 の Codex 子を起動する」で、子の初回と再起動に実読込キャッシュ（`verified.json` の `installed_path`）の `scripts/epic-dispatch.sh` を使うよう、節の冒頭の説明と起動ブロックの `dispatch=` の行を書き直す（`installed_path` は `verified.json` から読む）。状態記録の読み取りの補助（`codex-session-read.py`）は変えない。docs の検査を新しい置き場に合わせる。確認は `python3 -B plugins/dev-workflow/tests/test_codex_worktree_docs.py` が exit 0。起動ブロックを実行した fixture で、`installed_path` の下の dispatch が呼ばれ、候補 worktree の dispatch が呼ばれないことを検査する。触る範囲: plugins/dev-workflow/docs/codex-develop.md:380-445（群 6.3 の Codex 子を起動する）、plugins/dev-workflow/tests/test_codex_worktree_docs.py:676-730,810-816

## 3. 環境変数の読み方と拒否の報告

- [x] 3.1 `epic-dispatch.sh` が組む試験用の起動入力（初回と reply 再起動）に、`references/codex-trial-start.md` を読む指示より前の行として「環境変数は `printenv` / `env` で読まず、`echo "${名前:-unset}"` で 1 つずつ読む」を足す。確認は `bats plugins/dev-workflow/tests/epic-dispatch.bats` が exit 0。`assert_codex_trial_prompt` で、その行があり、共通手順を読む行より前にあること、`verified.json` が無い起動ではその行も無いことを検査する。触る範囲: plugins/dev-workflow/scripts/epic-dispatch.sh:815-824（codex_launch_attempt の suffix）、plugins/dev-workflow/tests/epic-dispatch.bats:12399-12408,12470-12530
- [x] 3.2 docs の単発の完走試験の初回入力の例に、共通手順を読む行より前に同じ読み方の行を足す。確認は `python3 -B plugins/dev-workflow/tests/test_codex_worktree_docs.py` が exit 0。`assert_preview_handoff` で、初回入力の例にその行があり共通手順を読む行より前にあることを検査する。触る範囲: plugins/dev-workflow/docs/codex-develop.md:367-376（完走試験の初回入力）、plugins/dev-workflow/tests/test_codex_worktree_docs.py:505-530
- [x] 3.3 作業役の共通指示 `worker/common.md` に、環境変数を `printenv` / `env` で読まず必要な非秘密の変数だけを `echo "${名前:-unset}"` で 1 つずつ読むこと、hook に拒否されたら打ったコマンドの全文と受け取った拒否の文を return に書くこと（破壊的 git 操作の拒否で止まる既存の規則は変えない）を足す。確認は、文言を固定する既存の検査があればそれに足し、`bats plugins/dev-workflow/tests/` のうち worker の指示書を読む検査と `bats tests/injection-budget.bats` が exit 0。触る範囲: plugins/dev-workflow/skills/develop/references/roles/worker/common.md:7-11（W がしないこと）または新しい節

## 4. 記録

- [x] 4.1 `plugins/dev-workflow/changes/1917.md` に、Codex local キャッシュの command 由来の skill の除外（保存ブランチ d7ffaa1b の 1 行）、群 6.3 の起動元の書き直し、環境変数の読み方と拒否の報告の 3 行を足す。触る範囲: plugins/dev-workflow/changes/1917.md（末尾）

## 5. 実機の受け入れ（本体が行う）

- [x] 5.1 試験用リポジトリで、Orca の Codex 親から実読込キャッシュの dispatch で Codex の子を起こす。子の launch がキャッシュの照合を通ること、子とその役が意図した `.env` の拒否のほかに secret guard の拒否で止まらないこと、Draft PR からゲート合格・主のマージ・`completed` による close・親の完了条件の確認まで、子への追加の返事・役の再起動・起動元の切替なしで進むことを、子の issue・状態記録・会話ログで照合し、#1917 に記録する。拒否が起きた試行は拒否されたコマンドの全文を記録して未達とする。主の実 Codex アカウント 2 つでの子の起動は対象外。触る範囲: plugins/dev-workflow/changes/1917.md（末尾、参照）、openspec/specs/manual-codex-develop/spec.md:435-441（参照）
  - 結果: 合格（本体、候補 db7cad13。子の launch はキャッシュの dispatch で照合を通り、secret guard の拒否は意図した `.env` の 1 件だけ、Draft PR からマージ・close・親の完了条件の確認まで追加入力なし）。 https://github.com/oratta/claude-harness/issues/1917#issuecomment-7437193014
