# 固定対象と書換候補（spec 試行 6）
基準 HEAD: `b8a8bda8854737b87f33361f20e54805ece5a03c`。origin/main `6585e49c3c5d5f83bc9e95bafc2f11999b40ac50` を merge した木。行番号はこの HEAD の案内であり、実装時に読み直す。

`git ls-tree -r --name-only <HEAD>` から develop 配下の Markdown、gate の SKILL.md・declarations.md・stages、以下の個別パスを列挙した。hooks/hooks.json の登録 script 15 本も含める。新しい procedure-freshness.md、Codex hook の定義と adapter、runtime、既存の本体別手順 5 本を加え、98 パス。下表は省略のない固定一覧。実装で追加する台帳・対応 2 ファイル・共通入口は別途 manifest に追加する。

本文は frontmatter を除く Markdown（コード例込み）。hook と生成器は出力される理由文・注入文・依頼文が対象で、payload キー・matcher・イベント名・コメント・環境変数を読む実装は対象外。表の「出力」は既知の本文リテラルを調べた結果で、実装時は JSON の本文フィールドと生成済み依頼を検査する。動的 root の未展開 fallback も本文に含める。

分類: **共通**=本文禁止検査、**出力**=理由/注入/生成依頼の本文禁止検査、**配線**=登録 script の発見だけ、**本体別**=禁止検査の例外（具体的な道具・CLI を説明するため）。本体別も対象一覧からは外さない。
聖域は `.github/workflows/auto-merge.yml:181` の SACRED に一致するパス。変更が必要な聖域は実装前に本体が承認境界を扱う。仕様段階では変更していない。hook の配線と runtime は読取のみの予定。

| パス（plugins/dev-workflow/ 相対） | 分類 | 聖域 | 書換候補の行番号（同じ行は一度）・出現数 |
|---|---|---|---|
| `agents/decider.md` | 共通 | — | 11,42 / t1=1 t2=2 |
| `commands/develop.md` | 共通 | — | 10,19,32,39,42,55,68,70 / t4=5 t10=3 |
| `docs/codex-develop.md` | 本体別 | — | なし |
| `docs/codex-hook-inventory.md` | 本体別 | — | なし |
| `hooks/codex/hooks.json` | 配線 | はい | なし |
| `hooks/codex/pretool-guard.py` | 出力 | はい | なし |
| `hooks/hooks.json` | 配線 | はい | なし |
| `references/claude-role-launch.md` | 本体別 | — | なし |
| `references/codex-develop-exceptions.md` | 本体別 | — | なし |
| `references/codex-develop-explicit.md` | 本体別 | — | なし |
| `references/codex-develop.md` | 共通 | — | 13,15,29,31,33,67 / t1=6 t2=3 t3=7 |
| `scripts/agent-model-guard.sh` | 出力 | はい | 108,110,121,130,132 / t1=1 t2=4 |
| `scripts/codex-develop.py` | 出力 | — | 719,727 / t1=1 t3=1 t16=1 |
| `scripts/codex-hook-runtime.py` | 出力 | — | なし |
| `scripts/context-tripwire.sh` | 出力 | はい | なし |
| `scripts/develop-compact-reread.sh` | 出力 | はい | なし |
| `scripts/epic-child-state.sh` | 出力 | はい | なし |
| `scripts/git-destructive-guard.sh` | 出力 | はい | なし |
| `scripts/git-guard-base-write-guard.sh` | 出力 | はい | なし |
| `scripts/model-switch-recache-notice.sh` | 出力 | はい | なし |
| `scripts/prompt-tripwires-refresh.sh` | 出力 | はい | なし |
| `scripts/rm-permission-guard.sh` | 出力 | はい | なし |
| `scripts/session-tripwires.sh` | 出力 | はい | 121,122,157,158,160,162 / t2=2 t3=2 t10=2 |
| `scripts/subagent-start-context.sh` | 出力 | はい | 74 / t10=1 |
| `scripts/subagent-stop-guard.sh` | 出力 | はい | 61,66 / t6=1 t7=1 |
| `scripts/team-mode-warning.sh` | 出力 | はい | 16 / t2=2 |
| `scripts/unattended-ask-guard.sh` | 出力 | はい | 34 / t4=2 |
| `scripts/unclear-reply-rephrase.sh` | 出力 | はい | なし |
| `skills/develop/SKILL.md` | 共通 | — | 33,49,50,66,101,107,112,119,125,130,139,146,177,206,215,220,228,229,271 / t1=1 t2=7 t3=8 t4=2 t5=2 t9=1 t10=1 t11=1 t12=2 t13=2 |
| `skills/develop/references/channel.md` | 共通 | — | 7,12,14 / t4=5 |
| `skills/develop/references/child-background-wait.md` | 共通 | — | 3,18,29,48,71,81 / t6=2 t7=1 t11=5 |
| `skills/develop/references/decision-criteria.md` | 共通 | — | 18,19,20,36,54,55,62,66,71,75 / t2=3 t3=4 t5=1 t8=1 t13=2 |
| `skills/develop/references/epic-child-stop.md` | 共通 | — | 47 / t4=2 |
| `skills/develop/references/epic-delegation.md` | 共通 | — | なし |
| `skills/develop/references/epic-granularity.md` | 共通 | — | なし |
| `skills/develop/references/epic-keepalive-watch.md` | 共通 | — | なし |
| `skills/develop/references/epic-keepalive.md` | 共通 | — | なし |
| `skills/develop/references/epic-loop.md` | 共通 | — | 11,75,78 / t3=1 t7=2 |
| `skills/develop/references/epic-merge-wait.md` | 共通 | — | 5 / t2=1 |
| `skills/develop/references/epic-multirepo.md` | 共通 | — | なし |
| `skills/develop/references/epic-stop.md` | 共通 | — | なし |
| `skills/develop/references/epic-subagent.md` | 共通 | — | 5 / t5=1 |
| `skills/develop/references/epic-worker-slots.md` | 共通 | — | 5 / t3=1 |
| `skills/develop/references/epic.md` | 共通 | — | なし |
| `skills/develop/references/fix-check.md` | 共通 | — | 26,40,82 / t2=1 t4=2 |
| `skills/develop/references/gate-result.md` | 共通 | — | 72,82,88 / t2=3 |
| `skills/develop/references/handover.md` | 共通 | — | 31,33,52,57 / t3=4 |
| `skills/develop/references/idle-compaction-observation.md` | 共通 | — | なし |
| `skills/develop/references/light-path.md` | 共通 | — | 17 / t9=1 |
| `skills/develop/references/parent-merge-criteria.md` | 共通 | — | 3 / t2=1 |
| `skills/develop/references/parent-pass-criteria.md` | 共通 | — | なし |
| `skills/develop/references/pr-token-budget.md` | 共通 | — | 11,14,18,29 / t1=1 t3=3 |
| `skills/develop/references/pre-classification.md` | 共通 | — | 9,20 / t1=1 t2=1 |
| `skills/develop/references/procedure-freshness.md` | 共通 | — | なし |
| `skills/develop/references/reply-after-idle.md` | 共通 | — | 14,17,36,38,57 / t8=1 t15=4 |
| `skills/develop/references/return-declaration.md` | 共通 | — | なし |
| `skills/develop/references/roles/gate-runner.md` | 共通 | — | 3,107 / t2=1 t7=1 |
| `skills/develop/references/roles/screen-checker.md` | 共通 | — | 3 / t2=1 |
| `skills/develop/references/roles/spec-reviewer.md` | 共通 | — | 7,12,33,97,114 / t1=2 t2=4 t4=1 |
| `skills/develop/references/roles/worker.md` | 共通 | — | 3 / t3=1 |
| `skills/develop/references/roles/worker/common.md` | 共通 | — | 3,9,30,31 / t2=2 t3=1 t4=1 t5=1 t9=1 t12=1 t13=1 |
| `skills/develop/references/roles/worker/finish.md` | 共通 | — | なし |
| `skills/develop/references/roles/worker/implement.md` | 共通 | — | なし |
| `skills/develop/references/roles/worker/spec.md` | 共通 | — | なし |
| `skills/develop/references/spec-decision.md` | 共通 | — | 82 / t4=1 |
| `skills/develop/references/token-thresholds.md` | 共通 | — | なし |
| `skills/develop/references/worker-recovery.md` | 共通 | — | 5,7 / t3=4 t10=1 |
| `skills/pr-review-gate/SKILL.md` | 共通 | はい | なし |
| `skills/pr-review-gate/declarations.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/authenticity-conversation.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/authenticity-delegated.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/authenticity-relayed.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/authenticity.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/carryover-judge.md` | 共通 | はい | 10,11 / t1=1 t2=1 |
| `skills/pr-review-gate/stages/carryover.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/comment-parts.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/gate-triage-partitions.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/gate-triage.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/hold-categories.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/hold-resume.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/hold.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/issue-approved.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/no-point-check.md` | 共通 | はい | 7,14,16 / t1=1 t2=2 |
| `skills/pr-review-gate/stages/pass-wording.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/pass.md` | 共通 | はい | 188 / t7=1 |
| `skills/pr-review-gate/stages/prepare-light.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/prepare-partitions.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/prepare-reviewer.md` | 共通 | はい | 9 / t2=2 |
| `skills/pr-review-gate/stages/prepare.md` | 共通 | はい | 74,79 / t10=2 |
| `skills/pr-review-gate/stages/review-run.md` | 共通 | はい | 20,22,52,56,96,100,113 / t1=4 t2=3 t7=2 |
| `skills/pr-review-gate/stages/reviewer-brief.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/triage-convergence.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/triage-epic.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/triage-escalation.md` | 共通 | はい | 7,11,19,21,31,34 / t1=1 t2=4 t3=1 |
| `skills/pr-review-gate/stages/triage-nonblocking.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/triage-row3.md` | 共通 | はい | なし |
| `skills/pr-review-gate/stages/triage.md` | 共通 | はい | 64 / t2=1 t3=1 |
| `templates/escalation-tripwires.md` | 共通 | — | 5,12,13,14,60,62,82,88,89,91,93,94 / t2=1 t3=1 t4=2 t10=6 t13=2 t14=1 |

## 語ごとの出現数
raw は例外ファイル・配線・frontmatter も含む全文検索。本文は上の判定による。合計は 43 ファイル・195 出現・153 行。旧 87 パスの 193 出現と比較すると、共通 adapter に増えた Agent 1 件と、起動時注入の未展開 root fallback 1 件を含む。追加した gate の SKILL.md・declarations.md は16語すべて raw/本文とも0件なので、98パスへの更新でも語別件数・ヒットファイル数・出現数・行数は変わらない。

| 語 | regex | raw | 本文 |
|---|---|---:|---:|
| t1 | `\bAgent\b` | 37 | 21 |
| t2 | `subagent_type` | 59 | 52 |
| t3 | `SendMessage` | 43 | 40 |
| t4 | `AskUserQuestion` | 31 | 23 |
| t5 | `isolation\s*:` | 5 | 5 |
| t6 | `TaskStop` | 8 | 3 |
| t7 | `run_in_background` | 9 | 8 |
| t8 | `~/\.claude/projects` | 2 | 2 |
| t9 | `/wt-setup` | 3 | 3 |
| t10 | `CLAUDE_PLUGIN_ROOT` | 71 | 16 |
| t11 | `\bMonitor\b` | 6 | 6 |
| t12 | `WorktreeCreate` | 3 | 3 |
| t13 | `SessionStart` | 28 | 7 |
| t14 | `UserPromptSubmit` | 17 | 1 |
| t15 | `\.claude/settings\.local\.json` | 4 | 4 |
| t16 | `The Claude coordinator` | 1 | 1 |

## script の本文候補の範囲
session-tripwires.sh:121-124,157-165、agent-model-guard.sh:108-111,119-122,130-134、subagent-stop-guard.sh:61-66、team-mode-warning.sh:16（systemMessage/additionalContextだけ）、unattended-ask-guard.sh:34、subagent-start-context.sh:74-76（環境変数を読むキーを除き fallback 文字列だけ）、codex-develop.py:719-740。codex-develop.py の prompt() 全体、WRITER/READER/PR_REVIEW_TRANSPORT、および取り込み元も出力検査に含める。表の他の script は今回の語集合に本文ヒットなし。codex/pretool-guard.py の AskUserQuestion 置換元は実装上の文字列であり、出力は「主への質問ツール」。転送される理由文は出力検査へ渡す。

## 追加・除外の根拠
- skills/pr-review-gate/SKILL.md と declarations.md は prompt() の gate 依頼が取り込む共通本文で、いずれも聖域。全9 phaseと gate の adapter 4段の prompt() を生成して取り込み元17パスを照合し、98パスにすべて含まれることを確認した。両ファイルは16語の候補行がなくても発見・本文検査の対象から外さない。
- procedure-freshness.md は共有手順なので共通本文として追加。既存 spec worker の版検査呼出しも対象に残す。
- claude-role-launch.md、codex-develop-exceptions.md、codex-develop-explicit.md、docs/codex-develop.md、docs/codex-hook-inventory.md は本体別の具体的な手順書なので本文禁止検査の例外。操作対応から参照する。共通工程をここへ複製しない。
- hooks/codex/hooks.json は配線、pretool-guard.py は出力、scripts/codex-hook-runtime.py は出力/導入実装として一覧に追加。runtime に新しい動作は作らない。
- #1853 の docs/codex-shared-instructions.md・generated/codex/AGENTS.md・scripts/codex-shared-instructions.py は共通ルール配布の正本/成果物/生成器で、develop 手順ではないためこの禁止検査の外。対応表から正本を参照し、ローカルコピーや生成物を編集しない。
- scripts/claude-role-launch.py・codex-worker.py と scripts/CODEX-WORKER.md は既存 transport の実装/契約。新しい共通手順の本文ではなく読取依存。役への canonical 指示本文は表の roles と agents/decider.md で検査する。#1609 の CLI wrapper も変更しない。
- 実装で新設する references/develop-operations.md、references/develop-providers/claude.md、references/develop-providers/codex.md、skills/develop/references/entry.md は最終一覧へ固定する。対応 2 ファイルだけは具体的実行方法を許す。

新規ファイル検出は develop/**/*.md、gate の SKILL.md・declarations.md・stages/**/*.md、commands/develop.md、template、既知の生成器/取り込み正本と両 hook 定義から発見した出力元を、固定 manifest と照合する。未知の追加/削除は失敗する。本体別の例外は上記の固定パスだけで、references/ 全体や scripts/ 全体を除外しない。一般の運用 docs 全体を禁止検査へ拡張しない。
