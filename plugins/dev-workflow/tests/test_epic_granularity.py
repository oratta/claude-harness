"""Offline acceptance tests for the planner's JSON contract."""
import copy
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'scripts/epic-granularity.py'
CONFIG = ROOT / 'references/epic-granularity-coefficients.json'


def item(name='A', **kwargs):
    value = dict(id=name, repo='owner/repo', experience='X', capabilities=['feature'], depends_on=[],
                 sanctuary=False, approval_wait=False,
                 files=[dict(path=f'{name}.py', access='edit', tokens=1000, read_id='planned', read_scope='rev:1-20', source='fixture')],
                 estimated_changed_lines=50, context_extra_tokens=100, estimate_source='fixture')
    value.update(kwargs)
    return value


def payload(*items):
    return dict(schema_version=2,
                limits=dict(context_cap=150000, record_cap=30000000,
                            context_cap_source='existing effective cap', record_cap_source='existing cap'),
                context=dict(startup_tokens=40000, reserve_tokens=10000,
                             startup_tokens_source='fixture estimate', reserve_tokens_source='fixture estimate'),
                worker_slots=dict(max_parallel=2, occupied=1, source='fixed snapshot'),
                items=list(items or [item()]))


class PlannerTests(unittest.TestCase):
    def run_cli(self, data, config=None):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'input.json'
            path.write_text(json.dumps(data))
            cmd = [sys.executable, str(SCRIPT), '--input', str(path)]
            if config is not None:
                cfg = Path(tmp) / 'config.json'
                cfg.write_text(json.dumps(config))
                cmd += ['--config', str(cfg)]
            proc = subprocess.run(cmd, capture_output=True, text=True)
        result = json.loads(proc.stdout) if proc.stdout else {}
        return proc.returncode, result, proc.stderr

    def plan(self, data, config=None, code=0):
        actual, result, err = self.run_cli(data, config)
        self.assertEqual(actual, code, err)
        return result

    def test_formula_and_deduplication(self):
        a, b = item(), item('B')
        b['files'] = copy.deepcopy(a['files'])
        result = self.plan(payload(a, b))
        g, = result['groups']
        for key, value in dict(F=1000, L=100, T=9949900, E=10065000, S=16104000, C=51200).items():
            self.assertEqual(g[key], value, key)
        b['files'][0].update(tokens=2000, read_id='other', read_scope='rev:10-40')
        self.assertEqual(self.plan(payload(a, b))['groups'][0]['F'], 3000)
        b['repo'] = 'other/repo'
        self.assertEqual(sum(g['F'] for g in self.plan(payload(a, b))['groups']), 3000)
        self.assertIn('Codex', json.dumps(result, ensure_ascii=False))
        self.assertIn('uncertainty', result)
        self.assertTrue(result['coefficient_source'].startswith('https://'))

    def test_missing_invalid_fields(self):
        base = payload()
        cases = []
        for group, key in [('limits', 'context_cap'), ('limits', 'record_cap_source'),
                           ('context', 'startup_tokens'), ('context', 'reserve_tokens_source'),
                           ('worker_slots', 'source')]:
            d = copy.deepcopy(base)
            del d[group][key]
            cases.append((d, key))
        for key in item():
            d = copy.deepcopy(base)
            del d['items'][0][key]
            cases.append((d, key))
        for key, value in [('repo', '/repo'), ('capabilities', []), ('sanctuary', 1),
                           ('estimated_changed_lines', -1), ('context_extra_tokens', True),
                           ('experience', ''), ('experience', ' '), ('experience', 1)]:
            d = copy.deepcopy(base)
            d['items'][0][key] = value
            cases.append((d, key))
        for key, value in [('tokens', True), ('tokens', float('inf')), ('tokens', -1),
                           ('path', '/abs'), ('path', '../x'), ('path', 'a/../b'),
                           ('path', './a'), ('access', 'write'), ('source', '')]:
            d = copy.deepcopy(base)
            d['items'][0]['files'][0][key] = value
            cases.append((d, key))
        for slots in [dict(max_parallel=1, occupied=2, source='x'),
                      dict(max_parallel=True, occupied=0, source='x'),
                      dict(max_parallel=0, occupied=0, source='x')]:
            d = copy.deepcopy(base)
            d['worker_slots'] = slots
            cases.append((d, 'worker_slots'))
        old = payload(item(source_issues=['https://github.com/owner/repo/issues/1']))
        old['schema_version'] = 1
        cases.append((old, 'schema_version'))
        for d, field in cases:
            with self.subTest(field=field, data=d):
                code, result, err = self.run_cli(d)
                self.assertEqual(code, 1)
                self.assertIn(field, err)
                self.assertEqual((result['schema_version'], result['status']), (2, 'invalid'))

    def test_read_contract_and_conflicts(self):
        for key in ['read_id', 'read_scope']:
            for value in [None, '', ' ', False]:
                data = payload()
                if value is None:
                    del data['items'][0]['files'][0][key]
                else:
                    data['items'][0]['files'][0][key] = value
                with self.subTest(key=key, value=value):
                    code, _, err = self.run_cli(data)
                    self.assertEqual(code, 1)
                    self.assertIn(key, err)
        for key, value in [('tokens', 1001), ('read_scope', 'rev:2-30')]:
            a, b = item(), item('B', experience='Y')
            b['files'] = copy.deepcopy(a['files'])
            b['files'][0][key] = value
            code, _, err = self.run_cli(payload(a, b))
            self.assertEqual(code, 1)
            self.assertIn('A.py', err)
            self.assertIn('planned', err)

    def test_distinct_overlapping_and_repeated_outputs(self):
        a = item()
        for scope in ['rev:10-30', 'rev:1-20']:
            b = item('B', files=[dict(a['files'][0], read_id='again',
                                      read_scope=scope, tokens=2000)])
            self.assertEqual(self.plan(payload(a, b))['groups'][0]['F'], 3000)
        a['files'].append(dict(a['files'][0], access='read', source='other citation'))
        self.assertEqual(self.plan(payload(a))['groups'][0]['F'], 1000)

    def test_large_whole_file_partial_read(self):
        a = item(context_extra_tokens=0)
        a['files'][0].update(read_scope='fixed-rev:100-120',
                             source='whole file 200000 tokens; planned excerpt 1000 tokens')
        self.assertEqual(self.plan(payload(a))['groups'][0]['C'], 51000)

    def test_required_output_itself_exceeds_capacity(self):
        a = item(context_extra_tokens=0)
        a['files'][0]['tokens'] = 200001
        g, = self.plan(payload(a))['groups']
        self.assertEqual((g['F'], g['C']), (200001, 250001))
        # 70,000 tokens per worker: ceil(200001 / 70000) - 1
        self.assertEqual((g['expected_handoffs'], g['context_margin']), (2, -130001))

    def test_dependency_errors(self):
        for items, term in [([item(), item()], 'duplicate'),
                            ([item(depends_on=['missing'])], 'missing'),
                            ([item(depends_on=['A'])], 'A'),
                            ([item(depends_on=['B']), item('B', depends_on=['A'])], 'A')]:
            code, _, err = self.run_cli(payload(*items))
            self.assertEqual(code, 1)
            self.assertIn(term, err)

    def test_order_invariance(self):
        a, b, c = item(), item('B', depends_on=['A']), item('C', depends_on=['A', 'B'])
        a['files'] += [dict(a['files'][0], read_id='second', read_scope='rev:15-40', tokens=2000)]
        a['files'] += [dict(path='z.py', access='read', tokens=30, read_id='extra', read_scope='rev:1-3', source='x')]
        data = payload(a, b, c)
        expected = self.plan(data)
        data['items'].reverse()
        for i in data['items']:
            i['files'].reverse()
            i['depends_on'].reverse()
            i['capabilities'].reverse()
        self.assertEqual(expected, self.plan(data))

    def test_context_handoff_boundary(self):
        a = item(context_extra_tokens=69000)
        for extra, handoffs in [(69000, 0), (69001, 1), (139000, 1), (139001, 2)]:
            a['context_extra_tokens'] = extra
            g, = self.plan(payload(a))['groups']
            self.assertEqual(g['C'], 51000 + extra)
            self.assertEqual(g['context_margin'], 69000 - extra)
            self.assertEqual(g['expected_handoffs'], handoffs)
        # The estimate is per group: two items that only overflow together stay together.
        g, = self.plan(payload(item(context_extra_tokens=40000), item('B', context_extra_tokens=40000)))['groups']
        self.assertEqual((g['item_ids'], g['expected_handoffs']), (['A', 'B'], 1))
        # Explicit C example from the specification.
        a['files'][0]['tokens'] = 30000
        a['context_extra_tokens'] = 15000
        self.assertEqual(self.plan(payload(a))['groups'][0]['C'], 95000)
        # Nothing to read and nothing kept is not a negative number of handoffs.
        g, = self.plan(payload(item(files=[], context_extra_tokens=0)))['groups']
        self.assertEqual(g['expected_handoffs'], 0)

    def test_no_room_for_an_estimate(self):
        for startup in [110000, 110001]:
            d = payload()
            d['context']['startup_tokens'] = startup
            r = self.plan(d)
            self.assertIsNone(r['groups'][0]['expected_handoffs'])
            self.assertTrue(any('expected_handoffs' in w for w in r['warnings']))
        d = payload()
        d['limits']['record_cap'] = 1
        r = self.plan(d)
        self.assertEqual(r['limits']['record_planning_cap'], 0)
        self.assertIsNone(r['groups'][0]['expected_cap_checks'])
        self.assertTrue(any('expected_cap_checks' in w for w in r['warnings']))
        self.assertFalse(any('expected_' in w for w in self.plan(payload())['warnings']))

    def test_record_boundary_config_and_validation(self):
        cfg = json.loads(CONFIG.read_text())
        cfg['record_intercept'] = 15000000
        cfg['record_per_line'] = 1
        d = payload(item(estimated_changed_lines=0))
        g, = self.plan(d, cfg)['groups']
        self.assertEqual((g['S'], g['record_margin'], g['expected_cap_checks']), (24000000, 0, 0))
        cfg['guard_multiplier'] = 1
        for intercept, checks in [(24000001, 1), (48000000, 1), (48000001, 2)]:
            cfg['record_intercept'] = intercept
            g, = self.plan(d, cfg)['groups']
            self.assertEqual((g['record_margin'], g['expected_cap_checks']), (24000000 - intercept, checks))
        for key, value in [('source', ''), ('planning_fraction', 0), ('planning_fraction', 1),
                           ('total_per_token', -1), ('guard_multiplier', float('nan'))]:
            bad = json.loads(CONFIG.read_text())
            bad[key] = value
            code, _, err = self.run_cli(d, bad)
            self.assertEqual(code, 1)
            self.assertIn(key, err)
        d['limits']['record_cap'] = 60000000
        self.assertEqual(self.plan(d)['limits']['record_planning_cap'], 48000000)

    def test_exit_code_and_output_contract(self):
        a = item(context_extra_tokens=500000, estimated_changed_lines=5000)
        r = self.plan(payload(a, item('B', experience='Y')))
        self.assertEqual([g['item_ids'] for g in r['groups']], [['A'], ['B']])
        self.assertLess(r['groups'][0]['context_margin'], 0)
        self.assertLess(r['groups'][0]['record_margin'], 0)
        self.assertEqual((r['schema_version'], r['status']), (2, 'planned'))
        self.assertEqual(r['boundaries'], ['different_experience', 'different_repo', 'approval_wait_singleton',
                                           'device_check_wait'])
        for key in ['unplaced', 'merge_reasons', 'parallel_comparison']:
            self.assertNotIn(key, r)
        for g in r['groups']:
            self.assertNotIn('unplaced_dependencies', g)
        self.assertNotIn('makespan', json.dumps(r))

    def test_different_experiences_stay_apart(self):
        # Dependency, capability and edited file are shared: within the limit they are combined.
        b = item('B', experience='Y', depends_on=['A'])
        b['files'] = copy.deepcopy(item()['files'])
        r = self.plan(payload(item(), b))
        g, = r['groups']
        self.assertEqual((g['item_ids'], g['experience'], g['depends_on']), (['A', 'B'], 'X', []))
        self.assertEqual(g['merged_from'], [dict(experience='X', item_ids=['A']), dict(experience='Y', item_ids=['B'])])
        self.assertEqual(g['shared_files'], ['A.py'])
        # Over the limit they stay apart, and a single experience over the limit is not split.
        b['estimated_changed_lines'] = 451
        r = self.plan(payload(item(), b, item('B2', experience='Y', estimated_changed_lines=0)))
        self.assertEqual([(g['item_ids'], g['experience'], g['depends_on'], g['merged_from']) for g in r['groups']],
                         [(['A'], 'X', [], []), (['B', 'B2'], 'Y', ['G001'], [])])
        b['estimated_changed_lines'] = 450
        self.assertEqual([g['item_ids'] for g in self.plan(payload(item(), b))['groups']], [['A', 'B']])
        g, = self.plan(payload(item(estimated_changed_lines=900)))['groups']
        self.assertEqual(g['L'], 900)

    def test_minor_items_join_the_related_experience(self):
        c = item('C', experience='Z', minor_of='X', minor_reason='20-line wording fix')
        r = self.plan(payload(item(), c, item('D', experience='Z')))
        self.assertEqual([g['item_ids'] for g in r['groups']], [['A', 'C'], ['D']])
        self.assertEqual(r['groups'][0]['experience'], 'X')
        self.assertEqual(r['groups'][0]['minor_items'],
                         [dict(item_id='C', experience='Z', minor_reason='20-line wording fix')])
        self.assertEqual(r['groups'][1]['minor_items'], [])

    def test_minor_errors(self):
        minor = dict(minor_of='X', minor_reason='small')
        z = dict(experience='Z', **minor)
        cases = [
            ((item(), item('C', experience='Z', minor_of='unknown', minor_reason='small')), 'minor_of'),
            ((item(), item('C', **minor)), 'minor_of'),
            ((item(approval_wait=True), item('C', **z)), 'minor_of'),
            ((item(), item('C', repo='other/repo', **z)), 'minor_of'),
            ((item(), item('C', approval_wait=True, **z)), 'minor_of'),
            ((item(), item('C', experience='Z', minor_of='X')), 'minor_reason'),
            ((item(), item('C', experience='Z', minor_of='X', minor_reason=' ')), 'minor_reason'),
            ((item(), item('C', experience='Z', minor_of=None, minor_reason='small')), 'minor_of'),
            ((item(), item('C', experience='Z', minor_reason='small')), 'minor_reason'),
            ((item('C', experience='X', minor_of='Y', minor_reason='small'),
              item('B', experience='Y', minor_of='X', minor_reason='small')), 'minor_of'),
        ]
        for items, name in cases:
            with self.subTest(items=items):
                code, _, err = self.run_cli(payload(*items))
                self.assertEqual(code, 1)
                self.assertIn('items[', err)
                self.assertIn(name, err)
                if len(items) == 2 and items[0]['id'] == 'A':
                    self.assertIn('items[C]', err)

    def test_group_cycle(self):
        code, _, err = self.run_cli(payload(
            item('lead', experience='L', depends_on=['A2']), item('A1'),
            item('A2', depends_on=['B']), item('B', experience='Y', depends_on=['A1']),
            item('A3')))
        self.assertEqual(code, 1)
        self.assertIn('A1, A2, B', err)
        self.assertIn('experience', err)
        self.assertNotIn('lead', err)
        self.assertNotIn('A3', err)

    def test_group_order_is_not_a_cycle(self):
        r = self.plan(payload(item(), item('B', experience='Y', depends_on=['A']),
                              item('C', depends_on=['A']), item('D', experience='W', depends_on=['B', 'C'])))
        self.assertEqual([(g['item_ids'], g['depends_on']) for g in r['groups']],
                         [(['A', 'C'], []), (['B'], ['G001']), (['D'], ['G001', 'G002'])])

    def test_boundaries(self):
        g, = self.plan(payload(item(), item('B', sanctuary=True)))['groups']
        self.assertTrue(g['sanctuary'])
        g, = self.plan(payload(item(), item('B')))['groups']
        self.assertFalse(g['sanctuary'])
        r = self.plan(payload(item(), item('B', repo='other/repo'),
                              item('C', approval_wait=True), item('D', approval_wait=True)))
        self.assertEqual([(g['item_ids'], g['approval_wait']) for g in r['groups']],
                         [(['A'], False), (['B'], False), (['C'], True), (['D'], True)])

    def test_count_and_slots_do_not_split(self):
        data = payload(*(item(str(i), capabilities=[str(i)]) for i in range(6)))
        expected = None
        for occupied in [2, 1, 0]:
            data['worker_slots']['occupied'] = occupied
            r = self.plan(data)
            self.assertEqual(len(r['groups']), 1)
            self.assertEqual(r['worker_slots']['available'], 2 - occupied)
            self.assertFalse(r['worker_slots']['launch_authorized'])
            expected = expected or r['groups']
            self.assertEqual(r['groups'], expected)

    def test_split_comparison(self):
        a, b = item(estimated_changed_lines=100), item('B', estimated_changed_lines=200, experience='Y')
        self.assertEqual(self.plan(payload(a, b))['split_comparison'],
                         dict(single_E=13795000, groups_E_total=21995000, difference=8200000))
        b['experience'] = 'X'
        self.assertEqual(self.plan(payload(a, b))['split_comparison'],
                         dict(single_E=13795000, groups_E_total=13795000, difference=0))

    def test_reference_example(self):
        doc = (ROOT / 'skills/develop/references/epic-granularity.md').read_text()
        example = json.loads(doc.split('## 入力を作って実行する', 1)[1].split('```json\n', 1)[1].split('```', 1)[0])
        g, = self.plan(example)['groups']
        self.assertEqual((g['F'], g['L'], g['T'], g['E'], g['S'], g['C']),
                         (1000, 100, 9949900, 10065000, 16104000, 51000))

    def test_historical_sources_are_complete_and_recountable(self):
        directory = ROOT / 'tests/fixtures/epic-granularity'
        sources = json.loads((directory / 'sources.json').read_text())
        outputs = json.loads((directory / 'outputs.json').read_text())
        for epic, count in [('1701', 3), ('1732', 21)]:
            data = json.loads((directory / f'epic-{epic}.json').read_text())
            self.assertEqual(len(sources['epics'][epic]['children']), count)
            self.assertEqual({url.rsplit('/', 1)[-1] for i in data['items']
                              for url in i['source_issues']},
                             set(map(str, sources['epics'][epic]['children'])))
            self.assertEqual(data['worker_slots']['max_parallel'], 2)
            self.assertEqual(data['worker_slots']['occupied'], 1)
            for i in data['items']:
                changes = 0
                for f in i['files']:
                    evidence = sources['outputs'][f['read_id']]
                    output = outputs[f['read_id']]
                    self.assertTrue(output)
                    self.assertEqual(len(output), evidence['characters'])
                    self.assertEqual(f['tokens'], (len(output) * 65 + 99) // 100)
                    self.assertEqual(f['read_scope'], evidence['scope'])
                    if f['access'] == 'edit':
                        changes += evidence['additions'] + evidence['deletions']
                self.assertEqual(i['estimated_changed_lines'], changes)
        for pr in sources['prs'].values():
            pr_outputs = [o for o in sources['outputs'].values() if o.get('pr') == pr['number']]
            self.assertEqual({o['path'] for o in pr_outputs}, {f['filename'] for f in pr['files']})
            for f in pr['files']:
                pieces = [o for o in pr_outputs if o['path'] == f['filename']]
                self.assertEqual(sum(o['additions'] for o in pieces), f['additions'])
                self.assertEqual(sum(o['deletions'] for o in pieces), f['deletions'])
                for rid, o in sources['outputs'].items():
                    if o in pieces:
                        lines = outputs[rid].splitlines()
                        self.assertTrue(lines[0].startswith('diff --git '))
                        self.assertEqual(sum(line.startswith('+') and not line.startswith('+++')
                                             for line in lines), o['additions'])
                        self.assertEqual(sum(line.startswith('-') and not line.startswith('---')
                                             for line in lines), o['deletions'])

    def fixture(self, name):
        directory = ROOT / 'tests/fixtures/epic-granularity'
        return [json.loads((directory / (name + suffix)).read_text()) for suffix in ['.json', '.expected.json']]

    def test_split_by_capacity_fixture(self):
        data, expected = self.fixture('split-by-capacity')
        r = self.plan(data)
        self.assertEqual(r, expected)
        self.assertEqual([g['item_ids'] for g in r['groups']],
                         [['i01'], ['i02', 'i03', 'i04'], ['i05', 'i06', 'i07'], ['i08'],
                          ['i09', 'i10'], ['i11', 'i12', 'i13', 'i14']])
        self.assertEqual([m['item_id'] for m in r['groups'][-1]['minor_items']], ['i12'])
        self.assertEqual((r['split_comparison']['single_E'], r['split_comparison']['groups_E_total']),
                         (49603000, 90603000))
        for change in [dict(approval_wait=True), dict(repo='example/other')]:
            variant = copy.deepcopy(data)
            variant['items'][3].update(change)
            groups = [g['item_ids'] for g in self.plan(variant)['groups']]
            self.assertEqual(len(groups), 7)
            self.assertIn(['i04'], groups)
            self.assertIn(['i02', 'i03'], groups)

    def test_split_by_capacity_fixture_is_anonymous(self):
        for value in self.fixture('split-by-capacity'):
            text = json.dumps(value, ensure_ascii=False).lower()
            for word in ['genetta', 'flatmate']:
                self.assertNotIn(word, text)
            urls = {u for i in value.get('items', value.get('groups')) for u in i['source_issues']}
            self.assertTrue(urls)
            for url in urls:
                self.assertTrue(url.startswith('https://github.com/example/app/issues/'), url)

    def test_historical_fixtures(self):
        for epic, count in [(1701, 3), (1732, 20)]:
            with self.subTest(epic=epic):
                data, expected = self.fixture(f'epic-{epic}')
                r = self.plan(data)
                self.assertEqual(r, expected)
                self.assertEqual(len(r['groups']), count)
                ids = [i for g in r['groups'] for i in g['item_ids']]
                self.assertCountEqual(ids, [i['id'] for i in data['items']])
                self.assertEqual(len(ids), len(set(ids)))
                lookup = {i['id']: i for i in data['items']}
                edges = {g['id']: g['depends_on'] for g in r['groups']}
                owner = {i: g['id'] for g in r['groups'] for i in g['item_ids']}
                for i in data['items']:
                    url, = i['source_issues']
                    self.assertEqual(i['experience'], 'issue-' + url.rsplit('/', 1)[-1])
                    for dep in i['depends_on']:
                        if owner[i['id']] != owner[dep]:
                            self.assertIn(owner[dep], edges[owner[i['id']]])
                def visit(n, path):
                    self.assertNotIn(n, path)
                    for dep in edges[n]:
                        visit(dep, path | {n})
                for g in r['groups']:
                    visit(g['id'], set())
                    members = [lookup[i] for i in g['item_ids']]
                    parts = [p['item_ids'] for p in g['merged_from']] or [g['item_ids']]
                    self.assertEqual(sorted(i for p in parts for i in p), g['item_ids'])
                    for part in parts:
                        self.assertEqual(len({(lookup[i]['repo'], lookup[i]['experience']) for i in part}), 1)
                    if g['merged_from']:
                        self.assertLessEqual(g['L'], 500)
                    if any(i['approval_wait'] for i in members):
                        self.assertEqual(len(members), 1)
                    self.assertGreaterEqual(g['expected_handoffs'], 0)
                    self.assertGreaterEqual(g['expected_cap_checks'], 0)


    def shared(self, name, experience, lines=100, **kwargs):
        value = item(name, experience=experience, estimated_changed_lines=lines, **kwargs)
        value['files'] = copy.deepcopy(item()['files'])
        return value

    def test_device_check_after_separates_stages(self):
        b = self.shared('B', 'Y', device_check_after=['A'])
        r = self.plan(payload(item(), b))
        self.assertEqual([(g['item_ids'], g['depends_on'], g['device_check_after']) for g in r['groups']],
                         [(['A'], [], []), (['B'], ['G001'], ['G001'])])
        # Without the relation the same input is combined.
        del b['device_check_after']
        self.assertEqual([g['item_ids'] for g in self.plan(payload(item(), b))['groups']], [['A', 'B']])

    def test_device_check_after_errors(self):
        z = dict(experience='Z', minor_of='X', minor_reason='small')
        cases = [
            (item('B', experience='Y', device_check_after='A'), 'device_check_after'),
            (item('B', experience='Y', device_check_after=['missing']), 'missing'),
            (item('B', experience='Y', device_check_after=['B']), 'device_check_after'),
            (item('B', device_check_after=['A']), 'experience'),
            (item('B', device_check_after=['A'], **z), 'experience'),
        ]
        for b, term in cases:
            with self.subTest(b=b):
                code, result, err = self.run_cli(payload(item(), b))
                self.assertEqual(code, 1)
                self.assertIn('items[B].device_check_after', err)
                self.assertIn(term, err)
                self.assertEqual(result['status'], 'invalid')
        # Another repo may share the experience name.
        r = self.plan(payload(item(), item('B', repo='other/repo', device_check_after=['A'])))
        self.assertEqual([g['device_check_after'] for g in r['groups']], [[], ['G001']])

    def test_merge_order_and_tie_break(self):
        items = [self.shared('A', 'X', 200), self.shared('B', 'Y', 200), self.shared('C', 'Z', 200)]
        data = payload(*items)
        r = self.plan(data)
        self.assertEqual([g['item_ids'] for g in r['groups']], [['A', 'B'], ['C']])
        data['items'].reverse()
        self.assertEqual(self.plan(data), r)
        # The smallest total goes first even if its ids sort later.
        items = [self.shared('A', 'X', 300), self.shared('B', 'Y', 150), self.shared('C', 'Z', 100)]
        self.assertEqual([g['item_ids'] for g in self.plan(payload(*items))['groups']], [['A'], ['B', 'C']])
        # Repeated until nothing can be combined.
        items = [self.shared(n, n.lower(), 100) for n in 'ABCDEF']
        self.assertEqual([g['item_ids'] for g in self.plan(payload(*items))['groups']],
                         [['A', 'B', 'C', 'D'], ['E', 'F']])

    def test_what_is_not_combined(self):
        a = item()
        read_only = item('B', experience='Y', files=[dict(a['files'][0], access='read')])
        cases = [self.shared('B', 'Y', approval_wait=True), self.shared('B', 'Y', repo='other/repo'),
                 read_only, item('B', experience='Y'), self.shared('B', 'Y', 451)]
        for b in cases:
            with self.subTest(b=b):
                r = self.plan(payload(a, b))
                self.assertEqual(len(r['groups']), 2)
                for g in r['groups']:
                    self.assertEqual((g['merged_from'], g['shared_files'], g['device_check_after']), ([], [], []))
        # Combining A and C would make a cycle through B.
        b = item('B', experience='Y', depends_on=['A'])
        c = self.shared('C', 'Z', depends_on=['B'])
        self.assertEqual([g['item_ids'] for g in self.plan(payload(a, b, c))['groups']], [['A'], ['B'], ['C']])

    def test_merge_line_limit_config(self):
        r = self.plan(payload())
        cfg = json.loads(CONFIG.read_text())
        self.assertEqual(cfg['merge_line_limit'], 500)
        self.assertEqual(r['merge_line_limit'], dict(value=500, source=cfg['merge_line_limit_source'],
                                                     basis=cfg['merge_line_limit_basis']))
        self.assertTrue(cfg['merge_line_limit_source'].startswith('https://'))
        cfg['merge_line_limit'] = 100
        b = self.shared('B', 'Y', 50)
        self.assertEqual(len(self.plan(payload(item(), b), cfg)['groups']), 1)
        b['estimated_changed_lines'] = 51
        self.assertEqual(len(self.plan(payload(item(), b), cfg)['groups']), 2)
        for key, value in [('merge_line_limit', None), ('merge_line_limit', 0), ('merge_line_limit', 1.5),
                           ('merge_line_limit', True), ('merge_line_limit_source', None),
                           ('merge_line_limit_source', 'http://x'), ('merge_line_limit_basis', None),
                           ('merge_line_limit_basis', ' ')]:
            bad = json.loads(CONFIG.read_text())
            if value is None:
                del bad[key]
            else:
                bad[key] = value
            with self.subTest(key=key, value=value):
                code, _, err = self.run_cli(payload(), bad)
                self.assertEqual(code, 1)
                self.assertIn('config.' + key, err)

    def test_four_stage_fixture(self):
        data = json.loads((ROOT / 'tests/fixtures/epic-granularity/stages-1917.json').read_text())
        r = self.plan(data)
        self.assertEqual([(g['item_ids'], g['depends_on']) for g in r['groups']],
                         [(['stage1'], []), (['stage2'], ['G001']), (['stage3'], ['G002']), (['stage4'], ['G003'])])
        self.assertLessEqual(sum(g['L'] for g in r['groups']), 500)
        for i in data['items']:
            i.pop('device_check_after', None)
        g, = self.plan(data)['groups']
        self.assertEqual(len(g['merged_from']), 4)

    def test_epic_2476_fixture(self):
        path = ROOT / 'tests/fixtures/epic-granularity/epic-2476-anonymous.json'
        text = path.read_text()
        for word in ['genetta', 'flatmate']:
            self.assertNotIn(word, text.lower())
        data = json.loads(text)
        self.assertEqual(len(data['items']), 26)
        r = self.plan(data)
        over = [g for g in r['groups'] if g['L'] > 500]
        self.assertEqual([(len(g['item_ids']), g['L'], g['merged_from']) for g in over], [(1, 600, [])])
        self.assertTrue(any(g['merged_from'] for g in r['groups']))
        for g in r['groups']:
            if g['merged_from']:
                self.assertLessEqual(g['L'], 500)
        data['items'].reverse()
        self.assertEqual(self.plan(data), r)

    def test_shared_edit_alone_combines_independent_capabilities(self):
        # A and B share nothing but the file: capability, experience, read_id and read_scope all differ,
        # and there is no dependency or minor_of that could put them together.
        def child(name, experience, access):
            return item(name, experience=experience, capabilities=[name.lower()],
                        files=[dict(path='shared.py', access=access, tokens=1000, read_id=name,
                                    read_scope=f'rev:{name}', source='fixture')])
        for a, b in [('edit', 'read'), ('read', 'edit'), ('read', 'read')]:
            with self.subTest(a=a, b=b):
                r = self.plan(payload(child('A', 'X', a), child('B', 'Y', b)))
                self.assertEqual([(g['item_ids'], g['merged_from'], g['shared_files']) for g in r['groups']],
                                 [(['A'], [], []), (['B'], [], [])])
        g, = self.plan(payload(child('A', 'X', 'edit'), child('B', 'Y', 'edit')))['groups']
        self.assertEqual(g['item_ids'], ['A', 'B'])
        self.assertEqual(g['merged_from'], [dict(experience='X', item_ids=['A']),
                                            dict(experience='Y', item_ids=['B'])])
        self.assertEqual(g['shared_files'], ['shared.py'])

    def test_read_key_is_scoped_by_repo(self):
        for key, value in [('tokens', 2000), ('read_scope', 'rev:2-30')]:
            with self.subTest(key=key):
                a, b = item(), item('B', repo='other/repo')
                b['files'] = copy.deepcopy(a['files'])
                b['files'][0][key] = value
                r = self.plan(payload(a, b))
                self.assertEqual([(g['repo'], g['item_ids'], g['F']) for g in r['groups']],
                                 [('owner/repo', ['A'], 1000),
                                  ('other/repo', ['B'], 2000 if key == 'tokens' else 1000)])
                b['repo'] = a['repo']
                code, result, err = self.run_cli(payload(a, b))
                self.assertEqual(code, 1)
                self.assertEqual(result['status'], 'invalid')
                self.assertIn("conflicting read ('owner/repo', 'A.py', 'planned')", err)
        # The same output in another repo is not deduplicated against the first one.
        a, b = item(), item('B', repo='other/repo')
        b['files'] = copy.deepcopy(a['files'])
        self.assertEqual([g['F'] for g in self.plan(payload(a, b))['groups']], [1000, 1000])

    def test_source_issues_invalid_urls(self):
        base = 'https://github.com/example/app/issues/'
        for value in [[base], [base + '0'], [base + '01'], [base + 'x'], [base + '1/'], [base + '1#c'],
                      ['http://github.com/example/app/issues/1'], ['https://example.com/example/app/issues/1'],
                      ['https://github.com/example/app/pull/1'], ['https://github.com/app/issues/1'],
                      [base + '1', 'bad'], [''], [1], base + '1']:
            with self.subTest(value=value):
                code, result, err = self.run_cli(payload(item(source_issues=value)))
                self.assertEqual(code, 1)
                self.assertEqual(result['status'], 'invalid')
                self.assertIn('items[A].source_issues', err)

    def test_source_issues_in_several_items(self):
        one, two, three = [f'https://github.com/example/app/issues/{n}' for n in (1, 2, 3)]
        # Within one group the URLs are a sorted union without duplicates.
        g, = self.plan(payload(item(source_issues=[two, one, two]),
                               item('B', source_issues=[three, one])))['groups']
        self.assertEqual(g['source_issues'], [one, two, three])
        # An issue spread over two groups is reported by each of them.
        r = self.plan(payload(item(source_issues=[one]), item('B', experience='Y', source_issues=[one, two])))
        self.assertEqual([(g['item_ids'], g['source_issues']) for g in r['groups']],
                         [(['A'], [one]), (['B'], [one, two])])

    def test_split_comparison_recounts_the_fixed_part_per_child(self):
        items = [item(estimated_changed_lines=100), item('B', experience='Y', estimated_changed_lines=200),
                 item('C', experience='Z', estimated_changed_lines=300)]
        data = payload(*items)
        for max_parallel, occupied, available in [(2, 0, 2), (3, 0, 3)]:
            with self.subTest(available=available):
                data['worker_slots'].update(max_parallel=max_parallel, occupied=occupied)
                r = self.plan(data)
                self.assertEqual(r['worker_slots']['available'], available)
                self.assertEqual([g['E'] for g in r['groups']], [10065000, 11930000, 13795000])
                self.assertEqual(r['split_comparison'],
                                 dict(single_E=19390000, groups_E_total=35790000, difference=16400000))
                self.assertNotIn('reason', r)
                self.assertNotIn('reason', r['split_comparison'])
        # The difference is the fixed part (record_intercept), paid again by each child after the first.
        cfg = json.loads(CONFIG.read_text())
        self.assertEqual(r['split_comparison']['difference'], 2 * cfg['record_intercept'])

if __name__ == '__main__':
    unittest.main()
