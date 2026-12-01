# Tasks

行番号は仕様づくりの時点の値。編集前に該当範囲を読み直す。

## 1. 計算器

- [x] 1.1 テストを先に書く: schema 2・experience・minor_of の入力検査、group 間の循環、体験と境界の group、見込み回数の境界（C=120,000/120,001、S=24,000,000/24,000,001、枠 0 以下、計画用上限 0）、split_comparison、exit 2 と消したフィールドが無いこと。旧い容量・境界・関係・並列のテストを置き換える。触る範囲: plugins/dev-workflow/tests/test_epic_granularity.py:17-35、plugins/dev-workflow/tests/test_epic_granularity.py:70-265
- [x] 1.2 validate に schema_version 2・experience・minor_of・minor_reason を足す。触る範囲: plugins/dev-workflow/scripts/epic-granularity.py:48-140（acyclic・validate）
- [x] 1.3 group 作り・見込み回数・split_comparison・出力と終了コードを書き換え、使わなくなった関数を消す。触る範囲: plugins/dev-workflow/scripts/epic-granularity.py:147-355（Planner・main）

## 2. 固定データ

- [x] 2.1 実例を匿名化した入力と期待 JSON を作り、6 group・E・派生 2 つ（i04 を承認待ち／別 repo）・非公開の語が無いことをテストする。元は scratchpad の in.json（原文を repo に置かない）。機械の検査は 2 語と元の URL で、ほかの原文が残っていないことは作るときに見比べて確かめる。触る範囲: plugins/dev-workflow/tests/fixtures/epic-granularity/split-by-capacity.json（新規）、plugins/dev-workflow/tests/fixtures/epic-granularity/split-by-capacity.expected.json（新規）、plugins/dev-workflow/tests/test_epic_granularity.py:307-340
- [x] 2.2 #1701・#1732 に experience を足して期待 JSON を作り直し（3 group・24 group）、sanctuary 一致と margin が 0 以上の検査を外す。#1732 は 21 体験で、#1777 の承認待ち 4 項目が 4 group になるので 24（#1264 の承認待ちは 1 項目で 1 group、repo は 1 つ）。触る範囲: plugins/dev-workflow/tests/fixtures/epic-granularity/epic-1701.json:1-末尾、plugins/dev-workflow/tests/fixtures/epic-granularity/epic-1701.expected.json:1-末尾、plugins/dev-workflow/tests/fixtures/epic-granularity/epic-1732.json:1-末尾、plugins/dev-workflow/tests/fixtures/epic-granularity/epic-1732.expected.json:1-末尾、plugins/dev-workflow/tests/test_epic_granularity.py:307-345（test_historical_fixtures）
- [x] 2.3 比較記録を新しい結果と仮定に書き換え、#1732 の 21 と 24 の差の内訳（上の 2.2）を書く。触る範囲: plugins/dev-workflow/docs/epic-granularity-validation.md:1-124

## 3. 基準と分割の文書

- [ ] 3.1 文書の検査を先に書く: 表の目印が 1 か所、4 文書の参照、固定例 4 つの行き先、トリップワイヤーの文言、容量の分割の求め、pr-token-budget の選択肢、epic.md と epic-granularity.md に approval_wait=true の子へ起票のとき needs-approval を付け、親（本体）が主の承認を受けたときに外す文があること。旧い容量超過・不明の検査を更新する。触る範囲: plugins/dev-workflow/tests/epic-granularity-workflow.bats:7-115、plugins/dev-workflow/tests/develop-skill.bats:530-560、plugins/dev-workflow/tests/develop-skill.bats:685-696、plugins/dev-workflow/tests/develop-roles.bats:200-215
- [ ] 3.2 epic-granularity.md に基準の表と固定例 4 つを置き、承認待ちの子に needs-approval を付ける 1 文を足し、入力例・結果の読み方・記録と増分を書き換え、「A だけを容量で割った」を直す。触る範囲: plugins/dev-workflow/skills/develop/references/epic-granularity.md:1-72
- [ ] 3.3 epic.md の条件・作り方（approval_wait=true の子に起票のとき needs-approval を付け、親（本体）が主の承認を受けたときに外す 1 文を含む）と、途中で足された子・承認の 2 項目を直す。触る範囲: plugins/dev-workflow/skills/develop/references/epic.md:7-20、plugins/dev-workflow/skills/develop/references/epic.md:50-58（「別セッション方式とサブエージェント方式に共通」）
- [ ] 3.4 spec-decision.md Step C を直す。触る範囲: plugins/dev-workflow/skills/develop/references/spec-decision.md:71-80
- [ ] 3.5 トリップワイヤー 1 をテンプレート・W の共通・SKILL.md で揃え、worker/spec.md の分割判定を直す（テンプレートは長さを増やさない）。触る範囲: plugins/dev-workflow/templates/escalation-tripwires.md:20-38、plugins/dev-workflow/skills/develop/references/roles/worker/common.md:29、plugins/dev-workflow/skills/develop/references/roles/worker/spec.md:65-70、plugins/dev-workflow/skills/develop/SKILL.md:225

## 4. 合流と上限の文書

- [ ] 4.1 段 C の検査を更新し、合流の 4 手順・候補の取り方（needs-approval を除く・起動を聞いている子は残す・親のリポジトリから取る）・理由の 1 行、候補探しの失敗でも合流を当てること、候補の本文を読む例外の検査を足す。SKILL.md「範囲外の問題の起票」に合流の 4 手順・参照 2 つ・候補探しの失敗の 1 文があることの検査を develop-skill.bats に足す。触る範囲: plugins/dev-workflow/tests/develop-skill.bats:1136-1162、plugins/dev-workflow/tests/pr-review-gate-skill.bats:823-915、plugins/dev-workflow/tests/pr-review-gate-skill.bats:2310-2320
- [ ] 4.2 triage-epic.md の表・合流の 4 手順・作業中の確かめを直す。触る範囲: plugins/dev-workflow/skills/pr-review-gate/stages/triage-epic.md:5-18
- [ ] 4.3 triage-nonblocking.md の候補探しの段落を直す（42 行目: 合流の候補の子の本文を読む例外。43 行目: 打ち切りの再実行の理由。45 行目: 失敗しても合流は当て、止めるのは段 C の外の issue の 2 行と段 D）。触る範囲: plugins/dev-workflow/skills/pr-review-gate/stages/triage-nonblocking.md:38-45
- [ ] 4.4 SKILL.md「範囲外の問題の起票」に短い 4 手順と参照、候補探しが失敗しても合流は当てる 1 文を足す（`候補探し:` の既存の文は残す。1145 行目の検査が固定している）。触る範囲: plugins/dev-workflow/skills/develop/SKILL.md:76-86
- [ ] 4.5 検査を先に書き（parent-pass-criteria.md は、決まった文の返事・9 条件より先・PR トークン上限の止まりを除く・親が動くを出さない・通る例にあり通らない例に無い。epic-stop.md の手順 8 は、「同じ件を既に一度通していれば」の文を残した直後に、容量の分割の求めの部分だけの例外がある）、epic-stop.md・epic-child-stop.md・pr-token-budget.md・parent-pass-criteria.md に容量の分割の求めの規則を足す。表の行は 9 つのまま。触る範囲: plugins/dev-workflow/tests/epic-dispatch.bats:4125-4140、plugins/dev-workflow/tests/epic-dispatch.bats:4255-4447、plugins/dev-workflow/skills/develop/references/epic-stop.md:7（手順 8）、plugins/dev-workflow/skills/develop/references/parent-pass-criteria.md:37-43、plugins/dev-workflow/skills/develop/references/parent-pass-criteria.md:67-76、plugins/dev-workflow/skills/develop/references/epic-stop.md:9-22、plugins/dev-workflow/skills/develop/references/epic-child-stop.md:45-55、plugins/dev-workflow/skills/develop/references/pr-token-budget.md:29-40

## 5. 仕上げ

- [ ] 5.1 変更の記録を書く。触る範囲: plugins/dev-workflow/changes/1900.md（新規）
- [ ] 5.2 読込量の予算を確かめ、超えたら文を削り、それでも超える分だけ値を動かす（理由を PR 本文用に return に書く）。触る範囲: tests/develop-orchestrator-reference-budget.txt:1-末尾、tests/develop-epic-scene-budget.txt:1-11、tests/develop-worker-stage-budget.txt:1-末尾、tests/gate-reading-budget.txt:1-末尾
- [ ] 5.3 `./scripts/test.sh` と `./scripts/lint.sh` が exit 0。触る範囲: なし（実行だけ）
