# Tasks

## 1. 合流の候補と作業中の確認（#1913）

- [ ] 1.1 `triage-epic.md` の「合流の候補」を、照らす子（記録先 issue 自身と `sub_issues_summary.total` が 1 以上の子を除く。`needs-approval` を問わない）と、足せる先（基準に合い、作業中でない `needs-approval` の子を除く）に分けて書く。作業中の確認の段落を「基準に合った子がすべて作業中なら足さず」にし、`prose.json` の同じ文も直す。検証: `bats plugins/dev-workflow/tests/pr-review-gate-skill.bats` と gate-contracts の検査が通る。触る範囲: plugins/dev-workflow/skills/pr-review-gate/stages/triage-epic.md:16-25、tests/fixtures/gate-contracts/prose.json:1625-1640
- [ ] 1.2 4 点（記録先自身・sub-issue を持つ子・作業中の `needs-approval` の子・「すべて作業中なら」）が手順書と spec の両方にあることの文書の検査を足し、変更前に落ち変更後に通ることを確かめる。触る範囲: plugins/dev-workflow/tests/pr-review-gate-skill.bats:922-950（「merge (#1900)」の並び）、:2341-2350
- [ ] 1.3 読込予算を測り、超えた行だけ実測に直す。検証: 読込予算の bats が通る。触る範囲: tests/gate-reading-budget.txt（triage-epic の 4 行）

## 2. 承認待ちの子の起動（#1914）

- [ ] 2.1 `epic.md` の approval_wait の行の末尾に「。外すまで、未起動のその子を `launch` に渡さず、サブエージェント方式でも起こさない（状態表は `未起動（主の判断待ち）`）」を足す（既存の語は変えない）。検証: `epic-granularity-workflow.bats` の approval_wait の検査が通る。触る範囲: plugins/dev-workflow/skills/develop/references/epic.md:18-18
- [ ] 2.2 `epic-loop.md` に「承認待ちの子を外す」の段落（未起動の定義・起動済みは外さない・承認でラベルを外して起動・残りが承認待ちだけなら報告して終える）を足し、手順 1・3・4・依存待ちの復元・状態表から指す。検証: 2.3 の検査。触る範囲: plugins/dev-workflow/skills/develop/references/epic-loop.md:9-9（次に段落を足す）、:40-40、:52-52、:73-76
- [ ] 2.3 文書の検査を足し、変更前に落ち変更後に通ることを確かめる。触る範囲: plugins/dev-workflow/tests/develop-skill.bats:566-578
- [ ] 2.4 場面別の読込予算を測り、超えた行だけ実測に直す。検証: `bats tests/develop-epic-scene-budget.bats`。触る範囲: tests/develop-epic-scene-budget.txt

## 3. 旧い文言

- [ ] 3.1 README の括弧を、単独で取り消せるユーザー体験の変更・別リポジトリ・承認待ちで分かれる依頼に直す。検証: `grep -c '独立してマージできる PR' README.md` が 0。触る範囲: README.md:69-69
- [ ] 3.2 issueify から容量を理由にした分割案を外し、`epic-granularity.md`「分割と合流の基準」を指す（`size:large` ラベルは残す）。検証: `分割案も添える` が無い検査。触る範囲: plugins/dev-workflow/skills/issueify/SKILL.md:36-37
- [ ] 3.3 develop/SKILL.md の注意書きの引用を「未起動の子への合流」に、229 行目に「（例外を除く）」、264 行目の括弧を「単独で取り消せるユーザー体験の変更・別リポジトリ・承認待ちで複数に分かれる依頼を、子 issue に分けて回すもの」に直し、引用を見ている既存の検査も直す。SKILL.md の予算 56577 バイト以内。検証: develop-skill.bats と tests/develop-startup-budget.bats。触る範囲: plugins/dev-workflow/skills/develop/SKILL.md:85-85、:229-229、:264-264、plugins/dev-workflow/tests/develop-skill.bats:1155-1175
- [ ] 3.4 `epic.md` 9 行目に「（例外を除く）」、`epic-granularity.md` の題名に途中の合流でも読むこと、76 行目を「CLI は編集競合を判定しない。起動時の重なりは `launch` が子 issue の「触るファイル」で見る」に直す（`exit 2` の文字列は書かない）。検証: epic-granularity-workflow.bats。触る範囲: plugins/dev-workflow/skills/develop/references/epic.md:9-9、plugins/dev-workflow/skills/develop/references/epic-granularity.md:1-1、:76-76
- [ ] 3.5 `workflow-execution.md` の入口からトリップワイヤー 1 の発火を外す。検証: `トリップワイヤー 1 が発火` が無いことを `shared-references.bats` に足して通す。触る範囲: plugins/dev-workflow/references/workflow-execution.md:3-3、:33-33、plugins/dev-workflow/tests/shared-references.bats:135-170
- [ ] 3.6 `escalation-tripwires.md` の容量の行に「同じ PR で続け（文脈が邪魔なら手渡し）」を足す。常時注入の予算に入らなければ戻し、PR 本文に書く。検証: `bats tests/injection-budget.bats`（予算ファイルは変えない）。触る範囲: plugins/dev-workflow/templates/escalation-tripwires.md:34-39
- [ ] 3.7 `changes/1900.md` の 7 行目（上限の問いは「続けるか、範囲外として閉じるか」の 2 つ）と 9 行目（容量で 11 group に割られ、今の基準では 6 group の実例）を直す。検証: 目視。触る範囲: plugins/dev-workflow/changes/1900.md:7-9
- [ ] 3.8 `changes/1912.md` を書く。検証: 変更の記録の検査が通る。触る範囲: plugins/dev-workflow/changes/1912.md（新規）

- [ ] 3.9 `openspec/specs/dev-workflow-escalation-tripwires/spec.md` の「#### Scenario: 再計算の量が不足している」を「#### Scenario: 量が不明でも止めない」に直接直す（中身は変えない。delta を作れない理由は design の決定 6）。検証: 旧い題名が無く、`openspec validate --specs` の結果が変更前と変わらない。触る範囲: openspec/specs/dev-workflow-escalation-tripwires/spec.md:44-44（Scenario の題名の行）

## 4. 全体の確認

- [ ] 4.1 `./scripts/test.sh` と `./scripts/lint.sh` が exit 0、`openspec validate unit-criteria-followup --type change --strict` が通る。触る範囲: なし（確認だけ）
