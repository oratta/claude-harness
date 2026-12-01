# Tasks
実装は PR 1 本。以下の順に同じ worktree で行い、担当別の状態断片や段階移行の検査は作らない。行番号は基準 HEAD の案内（全候補は target-inventory.md の98パス）。各編集前に該当範囲を読み直す。R1 の再承認前に実装しない。消費上限130,000,000での続行は決定済み（design/estimate参照）。実装と実機の実施状態はチェック欄に記録する。

## 1. 台帳・両対応・三点の検査
- [x] 1.1 design の 12 操作を台帳に定義し、両対応の同名見出し/anchor、実際の request/run と Claude launcher への接続を作る。`--coordinator`、phase/role、model/tier の監査・再開/fresh、例外、review_integrity、版検査・共通ルール・hook の参照を既存正本から維持する。具体 CLI を単なる「相当操作」で省略しない。触る範囲: plugins/dev-workflow/references/develop-operations.md（新規）、plugins/dev-workflow/references/develop-providers/claude.md（新規）、plugins/dev-workflow/references/develop-providers/codex.md（新規）
- [ ] 1.2 固定一覧・本文禁止・操作名一致の検査と一つの bats suite を作る。gate の SKILL.md・declarations.md を共通本文・聖域として既存98パスに含める。正常0、Agent呼出し追加/片側操作削除/未知対象追加・削除/重複・未知ID/壊れた参照の負例非0を確認する。既知 hook 本文と全 PHASES の生成済み依頼も検査に渡し、取り込み元がすべて固定一覧にあることを照合する。触る範囲: plugins/dev-workflow/scripts/check-develop-operations.py（新規）、plugins/dev-workflow/references/develop-procedure-targets.json（新規）、plugins/dev-workflow/tests/develop-operations.bats（新規）

## 2. 共有本文の書換
- [x] 2.1 固定一覧の共通 Markdown の候補を操作参照へ移す。起動種別・質問ツール・待機・worktree・account/log/root/idle の具体方法を両対応へ集め、局所の条件/引数/停止理由・工程順・独立性・G各段fresh・品質判定を保持する。gate の聖域変更は本体が承認境界を扱ってから行う。触る範囲: 下の「共有本文の編集範囲」全行（commands と adapter は次項）、plugins/dev-workflow/references/codex-develop.md:1-77

## 3. 共通入口
- [x] 3.1 entry.md を一つ作り、commands/develop と SKILL の明示起動をそこへ接続する。issue/PR番号・URL・不存在・自然文一致/不一致・引数なし・照会不能・既存引継ぎの fixture で Claude/Codex の記録先/問いを比較する。work-issue alias と同 plugin issueify の探索優先/fail-soft/承認を維持。エピックだけ #1855 導入まで理由付き停止。触る範囲: plugins/dev-workflow/skills/develop/references/entry.md（新規）、plugins/dev-workflow/commands/develop.md:1-74、plugins/dev-workflow/commands/work-issue.md:1-12、plugins/dev-workflow/skills/develop/SKILL.md:1-272、plugins/dev-workflow/tests/develop-command.bats:1-168（既存の入口assertion）、plugins/dev-workflow/tests/command-search-zsh.bats:1-196（既存の探索assertion）

## 4. hook の文と生成依頼
- [ ] 4.1 hook の理由/注入文だけを操作参照にし、payload/matcher/イベントと既存の拒否判定は維持する。codex-develop.py の prompt と取り込み元は本体を Claude 固定にせず、台帳・本体別対応を案内する。writer の自律GitHub操作と reviewerの投稿/編集禁止、読取専用役の契約、canonical phase と return 宣言は保持する。role docs を raw で取り込んだ出力も検査する。触る範囲: plugins/dev-workflow/scripts/session-tripwires.sh:121-165、plugins/dev-workflow/scripts/agent-model-guard.sh:108-134、plugins/dev-workflow/scripts/subagent-stop-guard.sh:61-66、plugins/dev-workflow/scripts/team-mode-warning.sh:16-16、plugins/dev-workflow/scripts/unattended-ask-guard.sh:34-34、plugins/dev-workflow/scripts/subagent-start-context.sh:74-76、plugins/dev-workflow/scripts/codex-develop.py:47-57および672-743、plugins/dev-workflow/agents/decider.md:11-42

## 5. 発見・回帰・変更の記録
- [ ] 5.1 Codex の明示 `$develop` 発見を一時 cache で検証し、新設ファイルを固定一覧へ追加する。既存文面 assertion を操作名/参照先へ直すときは変更理由と旧→新の確認対象を changes/1856.md に記録する。fixture本文を機械検査用だけに変えて、工程の確認を落とさない。触る範囲: plugins/dev-workflow/tests/develop-skill.bats:1-2198、plugins/dev-workflow/tests/develop-roles.bats:1-1251、plugins/dev-workflow/tests/develop-adapter-review-routing.bats:1-303、plugins/dev-workflow/tests/spec-decision-and-review.bats:1-385、plugins/dev-workflow/tests/model-escalation-policy.bats:1-359、plugins/dev-workflow/tests/pr-review-gate-skill.bats:1-2704、plugins/dev-workflow/tests/develop-channel-mode.bats:1-260、plugins/dev-workflow/tests/child-background-wait.bats:1-277、plugins/dev-workflow/tests/develop-handover.bats:1-190、plugins/dev-workflow/tests/role-agent-types.bats:1-48、plugins/dev-workflow/tests/tripwire-hook.bats:1-424、plugins/dev-workflow/tests/subagent-start-context.bats:1-269、plugins/dev-workflow/tests/subagent-stop-guard.bats:1-683、plugins/dev-workflow/tests/unattended-ask-guard.bats:1-122（いずれも既存文面assertionのみ。追加で必要なら候補を記録）、plugins/dev-workflow/tests/test_codex_develop.py:1-2373（prompt出力と既存requestの回帰）、plugins/dev-workflow/docs/codex-develop.md:1-273（新入口/対応への案内のみ）、plugins/dev-workflow/changes/1856.md（新規）
- [ ] 5.2 `python3 -B plugins/dev-workflow/scripts/check-develop-operations.py`、`DEVELOP_ROLE=implement scripts/test.sh`（既存 bats 全体）、`python3 -B -m unittest discover -s plugins/dev-workflow/tests -p 'test_codex_develop.py'` を実行し、各 exit 0 を記録する。CLI/launcher/hooksを再利用する関連回帰も test runner に従って確認。候補commit後のHEADを固定し、実機後にコードが変われば関係する検証と版照合を取り直す。触る範囲: plugins/dev-workflow/changes/1856.md（新規、結果記録）

## 6. 実機の記録（本体が実行し、実装 W は起動しない）
- [ ] 6.1 Claude 本体で、書換後の候補 plugin を使った1行追加を、候補HEAD起点の検証branchから `oratta/issue-1856` をbaseとする Draft PR 作成からゲート通過まで流す。依頼文で既定の `--base main` を上書きし、非既定base除外で自動マージを防ぐ。#1856 自体のゲートだけで代用せず、下の具体手順/証跡を満たす。触る範囲: plugins/dev-workflow/changes/1856.md（新規、証跡URL）
- [ ] 6.2 Codex 本体の新規セッションで文字どおり `$develop` を実行し、同じ候補 skill の実読込と記録先照会・停止位置を同一セッションで記録する。入口の fixture 比較と実セッションの開始証拠を分ける。触る範囲: plugins/dev-workflow/changes/1856.md（新規、証跡URL）

### Claude の実機を実行する人・場所・コマンド
担当は develop 本体。`candidate` は #1856 の実装/回帰済み commit を置いたこの worktree の絶対パス、`plugin="$candidate/plugins/dev-workflow"`。本体は別の検証用 worktree（同じ repo、検証専用 branch、候補 HEAD 起点）を用意し、他担当と同時に使わない。issue を増やさず、使い捨て Draft PR を記録先にする。候補の読込元は `$plugin`、PRの比較元は `oratta/issue-1856` と区別する。base branchを候補HEADに固定して検証中は進めず、検証branchには `docs/changes/1856-live-check.md` の1行追加だけをcommitする。

検証 worktree で `claude --plugin-dir "$plugin"` を起動し、候補の docs/codex-develop.md と procedure-freshness.md を読ませる。通常の home/marketplace は変更しない。意図した候補の手順は commit 後に、同じ記録先URLに対して次を適用する（Draft PR経路ではWが作成直後に適用し、その実読込rootを使う）。

```sh
python3 "$plugin/scripts/develop-procedure-freshness.py" mark-preview \
  --loaded-plugin-root "$plugin" --preview-worktree "$candidate" --record "$record_url"
python3 "$plugin/scripts/develop-procedure-freshness.py" check \
  --loaded-plugin-root "$plugin" --preview-worktree "$candidate" --record "$record_url" --comparison-repo "$candidate"
```

Claude には `/dev-workflow:develop --profile codex-standard --account-home current=<account-homeの絶対パス>` に続けて次の依頼文を渡し、W・G・独立レビュアーへの工程依頼にも比較元を保持する。

```text
検証専用の docs/changes/1856-live-check.md を1行追加する。issueは作らずDraft PRを記録先にし、通常工程と関連検査を通してゲートまで進める。
この検証だけPRのbaseを oratta/issue-1856 と明示する。worker/spec.md・finish等の既定 --base main をこの依頼で上書きし、gh pr create --draft --head <検証branch> --base oratta/issue-1856 で作成する。
独立レビューはこのbaseとの差分1行だけを対象にする。候補pluginは指定された実読込rootを使う。baseをmainへ変更せず、マージもauto-mergeの有効化もしない。
```

本体は作成直後に `gh pr view <検証PR> -R oratta/claude-harness --json baseRefName,headRefName,isDraft` でbase=`oratta/issue-1856`・検証branchを確認する。1行差分は実装後・独立レビュー開始前とゲート終了時に `gh pr view <検証PR> -R oratta/claude-harness --json baseRefName,headRefName,isDraft,additions,deletions,files` と `gh pr diff <検証PR> -R oratta/claude-harness` を読み、base=`oratta/issue-1856`・検証branch・1ファイル1行追加/削除0を照合し、違えばレビューへ進めない。#1856全体の差分を独立レビューへ渡さない。

自動マージ防止の根拠は既存 `.github/workflows/auto-merge.yml:127,290-311,426-445`。`BASE_BRANCH` はrepoの既定branch（現在main）で、Draftを除外した後、`base.ref != BASE_BRANCH` を無条件にスキップし、マージ直前にもbaseを再照合する。ゲートがReadyへ変え `agent-review:passed` を付けても非既定baseの除外は残るため、検証終了までbaseを変更しない。Draft作成直後はDraft除外も働く。`.github/workflows/ci.yml` は `pull_request` で検査する読取権限だけのworkflow、`revert-pr.yml` は手動起動でrevert PRを作るだけでマージしない。この検証にworkflow編集や自動マージ有効化は不要。

記録には時刻、CLI版、候補HEAD/実cwd/実読込plugin-rootと内容照合、入力、mode、executor/account/requested/resolved/effective model、各phaseのdispatch/return、仕様化判断（必要ならR1）、回帰exit、Draft PR URL、同じHEADに対する独立reviewとgate passedのURLを残す。W completedだけで通さない。候補を使った証拠を #1856 に貼り、changes/1856.md にそのURLを書く。
外部影響は検証branchのpush、Draft PR作成、検査/レビュー/宣言コメントと必要なラベル。使い捨て Draft PR は記録を残して本体が close（mergeしない）。branch削除やworktree撤去はこの手順に含めない。

### Codex の実機を実行する人・場所・コマンド
担当は develop 本体。候補 worktree の `plugins/dev-workflow/docs/codex-develop.md#codex-worktree` を、インストール済み版ではなく絶対パスで読ませる。そこにある一時 CODEX_HOME/cache の準備・導入元/内容照合・permission probe・認証link・環境変数除去・終了後のlink解除をそのまま使う。account home は `<account-homeの絶対パス>` を指定する。準備/認証をworkerに実行させない。

準備した同じ Bash から同文書の `env -u ... CODEX_HOME="$codex_probe_home" codex -C "$harness_worktree"` で Codex 本体を起動する（harness_worktree は候補 worktree）。候補commitに対応するmark-previewは読込元cacheとcandidateを指定して適用する。新規対話セッションへ次を入力する。

```text
$develop --profile codex-standard --account-home current=<account-homeの絶対パス> https://github.com/oratta/claude-harness/issues/1856
入口確認だけ。読み込んだskillと本体別対応、記録先の実照会まで進み、編集・仕様化・role委譲の前で停止する。記録先には投稿しない。Claude hookを実行済みと仮定しない。
```

証跡は文字どおりの入力・時刻・CLI版・session/rollout・候補HEAD/cwd/一時home、cacheのSKILL実読込記録と元/cacheのhash一致、`gh issue view 1856 -R oratta/claude-harness` の実操作と結果・停止位置。同じセッションの3点を #1856 に投稿する。PR/引数なし/不存在等の全分岐は入口fixtureで別途比較する。後続未対応なら要求/理由を残し開始確認と完走を混同しない。準備成功やexit0だけでは合格にしない。
証跡は repo 外の一時領域、永続会話ログが必要なら LLM_LOG_DIR を使う（未設定なら本体が保存先を確認）。この仕様workerでは実機を実行せず、ホーム設定も変更しない。

## 共有本文の編集範囲
- `plugins/dev-workflow/skills/develop/SKILL.md:1-272`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/channel.md:1-47`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/child-background-wait.md:1-84`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/decision-criteria.md:1-92`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/epic-child-stop.md:1-76`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/epic-loop.md:1-104`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/epic-merge-wait.md:1-11`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/epic-subagent.md:1-5`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/epic-worker-slots.md:1-5`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/fix-check.md:1-84`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/gate-result.md:1-96`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/handover.md:1-94`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/light-path.md:1-47`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/parent-merge-criteria.md:1-45`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/pr-token-budget.md:1-52`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/pre-classification.md:1-23`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/reply-after-idle.md:1-125`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/roles/gate-runner.md:1-107`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/roles/screen-checker.md:1-9`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/roles/spec-reviewer.md:1-116`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/roles/worker.md:1-11`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/roles/worker/common.md:1-42`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/spec-decision.md:1-89`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/develop/references/worker-recovery.md:1-7`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/pr-review-gate/SKILL.md:1-53`（共通本文・聖域。16語の候補なしでも索引の操作案内と参照を照合）
- `plugins/dev-workflow/skills/pr-review-gate/declarations.md:1-113`（共通本文・聖域。16語の候補なしでも本文検査し、宣言書式・HEAD照合の契約は保持）
- `plugins/dev-workflow/skills/pr-review-gate/stages/carryover-judge.md:1-36`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/pr-review-gate/stages/no-point-check.md:1-42`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/pr-review-gate/stages/pass.md:1-223`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/pr-review-gate/stages/prepare-reviewer.md:1-36`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/pr-review-gate/stages/prepare.md:1-114`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/pr-review-gate/stages/review-run.md:1-122`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/pr-review-gate/stages/triage-escalation.md:1-36`（候補行は target-inventory.md）
- `plugins/dev-workflow/skills/pr-review-gate/stages/triage.md:1-97`（候補行は target-inventory.md）
- `plugins/dev-workflow/templates/escalation-tripwires.md:1-104`（候補行は target-inventory.md）
