#!/usr/bin/env bats
setup() {
  PLUGIN="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REF="$PLUGIN/skills/develop/references"
}

@test "Step C: CLI then record then representative children; counts are not split gates" {
  run python3 - "$REF/spec-decision.md" <<'PY'
from pathlib import Path
import sys
s = Path(sys.argv[1]).read_text().split('## Step C:', 1)[1].split('## 判定に使わない', 1)[0]
assert s.index('epic-granularity.py') < s.index('入力・出力') < s.index('代表子')
assert 'epic-granularity.md' in s
assert '1〜5個程度' not in s and '独立した capability ごとに change 候補' not in s
assert '強制分割' in s and '逸脱' in s
assert 'expected_handoffs' in s and '容量の見込みを分割の理由にしない' in s
assert '聖域に触る／触らない' not in s and '配置不能' not in s and '容量超過も分割' not in s
PY
  [ "$status" -eq 0 ]
}

@test "entry points share the planner contract and preserve dispatch identity" {
  grep -q 'epic-granularity.md' "$REF/epic.md"
  grep -q 'epic-granularity.md' "$REF/roles/worker/spec.md"
  grep -q '精算' "$REF/epic.md"
  grep -q '精算' "$REF/epic-loop.md"
  grep -q 'route/launch/wait/adopt' "$REF/epic-granularity.md"
}

@test "size tripwire stops only for another experience, repo, approval wait or device-check wait, never for capacity or counts" {
  run python3 - "$PLUGIN" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
for file in ['templates/escalation-tripwires.md', 'skills/develop/references/roles/worker/common.md', 'skills/develop/SKILL.md']:
    text = (p/file).read_text()
    assert 'epic-granularity.md' in text
    line = text.split('規模超過', 1)[1][:400] if file != 'skills/develop/SKILL.md' else text.split('規模超過を W が return したら', 1)[1][:400]
    for term in ['別のユーザー体験', '別リポジトリ', '承認待ち', '段のあいだの実機の確認待ち', '容量', '量の不明']:
        assert term in line, (file, term)
    for old in ['配置不能', '容量超過／', '編集対象ファイルが5個を超えた', '編集対象ファイルが 5 個を超えた',
                '編集対象5ファイル超', '作業項目が2回増えた']:
        assert old not in text, (file, old)
text = (p/'skills/develop/references/epic-granularity.md').read_text()
assert '6 ファイル' in text and '2 回' in text and '上限を広げない' in text
assert '初期値であり運用調整前提' in (p/'templates/escalation-tripwires.md').read_text()
PY
  [ "$status" -eq 0 ]
}

@test "unit criteria: one table, four documents point to it" {
  run python3 - "$PLUGIN" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
ref = (p/'skills/develop/references/epic-granularity.md').read_text()
assert ref.count('<!-- unit-criteria -->') == 1
table = ref.split('<!-- unit-criteria -->', 1)[1].split('\n\n', 1)[0]
rows = [l for l in table.splitlines() if l.startswith('|')][2:]
assert len(rows) == 6, rows
for row, terms in zip(rows, [['単独で取り消せて', 'ユーザー体験の変更 1 つ', '別リポジトリ', '承認待ち'],
                             ['単独で取り消す見込みが薄い', 'まとめる'],
                             ['| 段 |', '実機の確認待ち', '同じファイルを触っても別の子', 'エージェントが自分で実機で確かめられる関係は当たらない'],
                             ['| まとめ |', '同じファイルを触る子', '実装の見積もりの合計が上限以下', 'merge_line_limit', '途中の合流も同じ上限'],
                             ['実装役を交代', 'PR は増やさない'],
                             ['文脈の量', 'PR トークンの上限', 'ファイルや受け入れ条件の数', '聖域', '理由にしない',
                              'まとめるのを止めるときだけ効き、分ける理由にはならない']]):
    for t in terms:
        assert t in row, (t, row)
for file in ['skills/develop/references/epic.md', 'skills/develop/references/spec-decision.md',
             'skills/pr-review-gate/stages/triage-epic.md', 'skills/develop/SKILL.md']:
    text = (p/file).read_text()
    assert '<!-- unit-criteria -->' not in text, file
    assert 'epic-granularity.md' in text, file
PY
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "device-check wait: item creation, regroup recheck and mid-run return name it (#2273)" {
  run python3 - "$REF" <<'PY'
from pathlib import Path
import sys
r = Path(sys.argv[1])
wait = '段のあいだの実機の確認待ち'
def line(file, head):
    found = [l for l in (r/file).read_text().splitlines() if head in l]
    assert len(found) == 1, (file, head, len(found))
    return found[0]
entry = line('spec-decision.md', '- 分けるのは')
assert wait in entry and 'device_check_after' in entry, entry
for file, head, phrase in [
    ('spec-decision.md', '- 逸脱するなら', '別リポジトリ・承認待ち・' + wait + 'の境界と非循環'),
    ('epic-granularity.md', '異なる所属にするなら', '別リポジトリ・承認待ち・' + wait + 'の境界と DAG'),
    ('epic-granularity.md', '実行中に作業が増えたら', '別リポジトリ・承認待ち・' + wait + 'に当たるか'),
]:
    assert phrase in line(file, head), (file, head)
PY
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "merge fixtures: exactly six cases with fixed destinations" {
  run python3 - "$REF/epic-granularity.md" "$PLUGIN/references/epic-granularity-coefficients.json" <<'PY'
import json
from pathlib import Path
import sys
s = Path(sys.argv[1]).read_text()
limit = json.loads(Path(sys.argv[2]).read_text())['merge_line_limit']
assert s.count('<!-- merge-fixtures -->') == 1
cases = json.loads(s.split('<!-- merge-fixtures -->\n```json\n', 1)[1].split('```', 1)[0])
assert {c['case']: c['destination'] for c in cases} == {
    'same_experience_unlaunched': 'merge', 'same_experience_unlaunched_added_midway': 'merge',
    'same_experience_in_progress': 'new_child', 'different_experience': 'new_child',
    'same_experience_unlaunched_over_limit': 'new_child', 'merged_child_second_experience': 'merge'}
assert len(cases) == 6
for c in cases:
    assert isinstance(c['child']['experiences'], list) and 'experience' not in c['child']
    same = c['problem_experience'] in c['child']['experiences']
    within = c['child']['estimated_lines'] + c['problem_lines'] <= limit
    assert (c['destination'] == 'merge') == (same and within and not c['child']['in_progress'])
over = next(c for c in cases if c['case'] == 'same_experience_unlaunched_over_limit')
assert over['child']['estimated_lines'] + over['problem_lines'] > limit
second = next(c for c in cases if c['case'] == 'merged_child_second_experience')
assert len(second['child']['experiences']) == 2 and second['problem_experience'] == second['child']['experiences'][1]
assert [c['child']['added_midway'] for c in cases].count(True) == 1
PY
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "stages, combining and child body lines have explicit instructions" {
  run python3 - "$REF/epic-granularity.md" <<'PY'
from pathlib import Path
import sys
s = Path(sys.argv[1]).read_text()
for term in ['`device_check_after`', '依存の辺にも数える', '同じ repo で同じ実効の体験',
             '循環を避けるために違う体験をまとめることはしない', 'L の合計が最も小さい組',
             '昇順に並べた列', '読むだけの共有ではまとめない', '`merged_from`', '`shared_files`', 'device_check_wait',
             '`体験: <体験>`', '`実装の見積もり: <group の L> 行`', '`実機の確認待ち: <前の段の子の URL>',
             '子を作る本体（親）が前の段の体験から書く', '`体験:` の行に並べた体験すべて',
             '`実装の見積もり:` の値を合計に直す', '`実装の見積もり:` の行が無い子は今までどおり体験だけで決める',
             '指摘を直す差分の追加＋削除を見積もって出し', '申告のまま通す', 'この検査の完了条件ではない']:
    assert term in s, term
for old in ['計算器は違う体験を併合して循環を避けない', 'group は repo と実効 experience（minor_of があればその値）の組ごとに 1 つ。']:
    assert old not in s, old
PY
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "approval_wait children get needs-approval at creation, removed by the parent after the owner's approval" {
  for f in "$REF/epic.md" "$REF/epic-granularity.md"; do
    grep 'approval_wait=true' "$f" | grep '起票' | grep '`needs-approval` を付け' | grep -qF '親（本体）が、主の承認を受けたときに外す' || { echo "$f"; return 1; }
  done
}

@test "pr token cap: the 800-line stop asks only continue-or-close, and a criteria decision has no split option" {
  grep -F '`triggers` に `impl_lines` があり' "$REF/pr-token-budget.md" | grep -qF '続けるか、範囲外として閉じるか'
  ! grep -qF '分割する選択肢' "$REF/pr-token-budget.md" || return 1
  grep -F '分割を求めない' "$REF/epic-child-stop.md" | grep -qF '作業者の文脈'
}

@test "aggregation procedure forbids nested originals, active sessions and unsafe reattachment" {
  run python3 - "$REF/epic-granularity.md" <<'PY'
from pathlib import Path
import sys
s = Path(sys.argv[1]).read_text()
for required in ['全項目が単一 group', '他 group が参照しない', '多対多', '直接の子',
                 'nested', '外部依存', '未マージ PR', '付替え', '確認するまで起動しない',
                 'completed', 'not_planned', 'idempotent', '実機確認']:
    assert required in s, required
PY
  [ "$status" -eq 0 ]
}

@test "procedure fixtures: A/B to C and A to C/D launch only representatives and count once" {
  run python3 - "$REF/epic-granularity.md" <<'PY'
import json
from pathlib import Path
import sys
s = Path(sys.argv[1]).read_text()
examples = json.loads(s.split('<!-- procedure-fixtures -->\n```json\n',1)[1].split('```',1)[0])
for case in examples:
    reps = set(case['mapping'])
    originals = {o for sources in case['mapping'].values() for o in sources}
    assert set(case['direct_children']) == reps
    assert set(case['launch']) == reps
    assert not reps & originals
    assert case['nested_originals'] == []
    assert case['launch_if_active'] == [] and case['launch_if_reattach_failed'] == []
    counted, done = set(), set()
    for step in case['events']:
        done.update(step['done'])
        counted.update(step['done'])
        assert counted <= reps
        for source in originals:
            covering = {r for r, sources in case['mapping'].items() if source in sources}
            assert (source in step['eligible_to_settle']) == (covering <= done)
        assert step['progress'] == len(counted)
    assert len(counted) == len(reps)
    assert case['closes'] == {r: [r] for r in reps}
assert examples[0]['mapping'] == {'C': ['A', 'B']}
assert examples[1]['mapping'] == {'C': ['A'], 'D': ['A']}
assert examples[1]['events'][0]['eligible_to_settle'] == []
assert examples[1]['events'][-1]['progress'] == 2
PY
  [ "$status" -eq 0 ]
}

@test "planner unit acceptance tests run in the Bats CI discovery path" {
  # 実行は tests/python-suites.bats が git 追跡下の全 test_*.py を回す。ここでは発見の対象に入っていることだけを見る
  run git -C "$PLUGIN" ls-files --error-unmatch tests/test_epic_granularity.py
  [ "$status" -eq 0 ]
}

@test "planned reads, declared experiences and capacity estimates have explicit instructions" {
  run python3 - "$REF/epic-granularity.md" <<'PYTEST'
from pathlib import Path
import sys
s = Path(sys.argv[1]).read_text()
for term in ['read_id', 'read_scope', '(repo, path, read_id)', '矛盾',
             '部分的に重なる', '再取得', '0.77', '0.65', '出力文字数',
             '二重計上', '切詰め', '検証済み予測精度', 'experience', 'minor_of', 'minor_reason',
             'expected_handoffs', 'expected_cap_checks', 'split_comparison']:
    assert term in s, term
assert '最大全文' not in s and '追加のファイル全文' not in s
for old in ['unplaced', 'merge_reasons', 'parallel_comparison', 'exit 2', '三境界', 'A だけを容量で割った']:
    assert old not in s, old
PYTEST
  [ "$status" -eq 0 ]
}

@test "pr split while running (#1958): table row, plan section and four triggers" {
  run python3 - "$REF/epic-granularity.md" <<'PY'
from pathlib import Path
import sys
t = Path(sys.argv[1]).read_text()
assert 'PR の区切り' in t.splitlines()[0]
row = [l for l in t.splitlines() if l.startswith('| 理由にしないもの |')][0]
assert 'issue を分ける理由にしない' in row and '「計画の記録と増分」に従う' in row
plan = t.split('## 計画の記録と増分', 1)[1].split('## 既存 issue を代表子へ集約する', 1)[0]
assert '同じ PR で続け' not in plan
assert '同じ issue で続け、PR の区切りは本体が決める' in plan
assert '上限を上げるのは切れる区切りが無いときだけ' in plan
sec = plan.split('### 動いている時の PR の区切り', 1)[1]
for k in ['1. 待ち', '2. 実装の差分', '3. main の変更', '4. PR トークン上限',
          'pr-split-check.sh', '`head_is_boundary` が true', '`impl_lines` が 0 より大きい', '残りの項目がある',
          '`段の切れ目` があれば、ほかのきっかけが無くても必ず出す',
          'pr-split-thresholds.json', '`画面確認: 要る` だけでは区切らない',
          '`区切りの PR: <k> 本目`', '`PR の区切り: <k> 本目`', '最後の PR には書かない',
          'W を残りの項目へ再開しない', 'git merge origin/main', 'rebase・reset・force-push',
          '待ち理由 `区切りの PR のマージ`', 'エピックの子でないセッションは「マージしたら、このタブで『続けて』と打つ」',
           '`scripts/epic-dispatch.sh mark split-wait <記録先の番号> <区切りの PR の URL>`',
           'アクションの行に「マージしたら子のタブは放っておいてよい。親がマージを見て子に続きを送る」と書く',
          '同じセッションで「続けて」と打たれたときも']:
    assert k in sec, k
rule = [l for l in sec.splitlines() if l.startswith('**区切らない記録先**')][0]
assert '文言合わせ' not in rule
for k in ['軽い通し方', '記録先が Draft PR', 'きっかけが `待ち` なら今までどおり主に問い',
          'それ以外なら W を残りの項目へ進める']:
    assert k in rule, k
PY
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "pr split while running (#1958): after a wait split, the owner question is still asked" {
  run python3 - "$REF/epic-granularity.md" "$BATS_TEST_DIRNAME/../../../openspec/specs/dev-workflow-pr-split/spec.md" <<'PY2'
from pathlib import Path
import sys
t = Path(sys.argv[1]).read_text()
sec = t.split('### 動いている時の PR の区切り', 1)[1].split('## 既存 issue を代表子へ集約する', 1)[0]
out = sec.split('**出し方**', 1)[1]
for k in ['きっかけが `待ち` なら、区切りの PR をゲートに通したあと、W の return の問いを今までどおり主に問う',
          '引き継ぎはその問いの場面で 1 件だけ書き、区切りの PR の URL を添える',
          '残りの項目への再開は、マージと主の答えの両方がそろってから行う']:
    assert k in out, k
spec = Path(sys.argv[2]).read_text()
req = spec.split('#### Scenario: 待つ前に終えた分を出す', 1)[1].split('#### Scenario', 1)[0]
assert '- **AND** きっかけが `待ち` のときは、区切りの PR をゲートに通したあと、W の return の問いを今までどおり主に問い' in req
PY2
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "wording (#2004): exceptions, stage boundary and spec evidence match the calculator" {
  grep -qF '依存（段の確認待ちと、まとめると循環する組を除く）' "$REF/epic-granularity.md"
  grep -qF '段のあいだの実機の確認待ち' "$REF/epic.md"
  run grep -F '出力の子は `device_check_after`' "$PLUGIN/../../specs/dev-workflow-epic-granularity.md"
  [ "$status" -eq 0 ]
  [[ "$output" == *test_historical_fixtures* ]] || return 1
  [[ "$output" != *test_exit_code_and_output_contract* ]] || return 1
}

@test "approval_wait is true only for the three reasons to ask the owner (#2084)" {
  para="$(grep '^approval_wait の true は' "$REF/epic-granularity.md")"
  for term in '主に聞く理由' 'casting' '論点' '禁止事項' '主の手の操作' 'がある子だけ' \
              '戻せる変更' 'マージ時に届くだけ' 'false'; do
    grep -qF -- "$term" <<<"$para" || { echo "$term"; return 1; }
  done
}
