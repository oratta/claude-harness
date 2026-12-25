#!/usr/bin/env bats
setup() {
  PLUGIN="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  REF="$PLUGIN/skills/develop/references"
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

@test "pr token cap: the 800-line stop asks only continue-or-close, and a criteria decision has no split option" {
  grep -F '`triggers` に `impl_lines` があり' "$REF/pr-token-budget.md" | grep -qF '続けるか、範囲外として閉じるか'
  ! grep -qF '分割する選択肢' "$REF/pr-token-budget.md" || return 1
  grep -F '分割を求めない' "$REF/epic-child-stop.md" | grep -qF '作業者の文脈'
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
