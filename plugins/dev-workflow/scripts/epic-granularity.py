#!/usr/bin/env python3
"""Deterministic, offline epic grouping by declared user experience. All limits are supplied by the caller."""
import argparse
from decimal import Decimal, ROUND_CEILING, ROUND_FLOOR
import json
from pathlib import Path
import re
import sys

DEFAULT_CONFIG = Path(__file__).resolve().parents[1] / 'references/epic-granularity-coefficients.json'


class Invalid(ValueError):
    pass


def require(condition, field, message):
    if not condition:
        raise Invalid(f'{field}: {message}')


def obj(value, field):
    require(isinstance(value, dict), field, 'expected object')
    return value


def field(value, key, prefix):
    obj(value, prefix)
    require(key in value, f'{prefix}.{key}', 'required')
    return value[key]


def string(value, name):
    require(isinstance(value, str) and bool(value.strip()), name, 'expected nonempty string')
    return value


def integer(value, name, positive=False):
    require(type(value) is int and value >= int(positive), name, 'expected integer in range')
    return value


def strings(value, name, nonempty=False):
    require(isinstance(value, list) and (value or not nonempty), name, 'expected string array')
    return sorted(set(string(v, name) for v in value))


def find_cycle(edges):
    """Return the nodes on one dependency cycle, or an empty list."""
    path, done = [], set()

    def visit(n):
        if n in path:
            return path[path.index(n):]
        if n in done:
            return []
        path.append(n)
        for dep in sorted(edges[n]):
            cycle = visit(dep)
            if cycle:
                return cycle
        path.pop()
        done.add(n)
        return []
    for n in sorted(edges):
        cycle = visit(n)
        if cycle:
            return cycle
    return []


def validate(data, config):
    require(type(field(data, 'schema_version', 'input')) is int and data['schema_version'] == 2,
            'schema_version', 'expected 2')
    for section, keys in [('limits', ['context_cap', 'record_cap']),
                          ('context', ['startup_tokens', 'reserve_tokens'])]:
        target = field(data, section, 'input')
        for key in keys:
            integer(field(target, key, section), f'{section}.{key}', section == 'limits')
            string(field(target, key + '_source', section), f'{section}.{key}_source')
    slots = field(data, 'worker_slots', 'input')
    integer(field(slots, 'max_parallel', 'worker_slots'), 'worker_slots.max_parallel', True)
    integer(field(slots, 'occupied', 'worker_slots'), 'worker_slots.occupied')
    require(slots['occupied'] <= slots['max_parallel'], 'worker_slots', 'occupied > max_parallel')
    string(field(slots, 'source', 'worker_slots'), 'worker_slots.source')
    items = field(data, 'items', 'input')
    require(isinstance(items, list) and bool(items), 'items', 'expected nonempty array')
    normalized, reads = {}, {}
    for i in items:
        name = string(field(i, 'id', 'items'), 'items.id')
        require(name not in normalized, 'items.id', f'duplicate {name}')
        prefix = f'items[{name}]'
        repo = string(field(i, 'repo', prefix), prefix + '.repo')
        require(re.fullmatch(r'[A-Za-z0-9_-][A-Za-z0-9_.-]*/[A-Za-z0-9_-][A-Za-z0-9_.-]*', repo),
                prefix + '.repo', 'expected owner/repo')
        n = dict(i)
        string(field(i, 'experience', prefix), prefix + '.experience')
        if 'minor_of' in i:
            string(i['minor_of'], prefix + '.minor_of')
            string(field(i, 'minor_reason', prefix), prefix + '.minor_reason')
        else:
            require('minor_reason' not in i, prefix + '.minor_reason', 'requires minor_of')
        n['capabilities'] = strings(field(i, 'capabilities', prefix), prefix + '.capabilities', True)
        n['depends_on'] = strings(field(i, 'depends_on', prefix), prefix + '.depends_on')
        n['device_check_after'] = strings(i.get('device_check_after', []), prefix + '.device_check_after')
        for key in ['sanctuary', 'approval_wait']:
            require(type(field(i, key, prefix)) is bool, prefix + '.' + key, 'expected bool')
        for key in ['estimated_changed_lines', 'context_extra_tokens']:
            integer(field(i, key, prefix), prefix + '.' + key)
        string(field(i, 'estimate_source', prefix), prefix + '.estimate_source')
        n['source_issues'] = strings(i.get('source_issues', []), prefix + '.source_issues')
        for url in n['source_issues']:
            require(re.fullmatch(r'https://github\.com/[^/]+/[^/]+/issues/[1-9][0-9]*', url),
                    prefix + '.source_issues', 'expected issue URL')
        files = field(i, 'files', prefix)
        require(isinstance(files, list), prefix + '.files', 'expected array')
        n['files'] = []
        for f in files:
            path = string(field(f, 'path', prefix + '.files'), prefix + '.files.path')
            require(not path.startswith('/') and '\\' not in path and
                    all(p not in ('', '.', '..') for p in path.split('/')),
                    prefix + '.files.path', 'expected normalized repo-relative path')
            access = field(f, 'access', prefix + '.files')
            require(access in ('read', 'edit'), prefix + '.files.access', 'expected read/edit')
            integer(field(f, 'tokens', prefix + '.files'), prefix + '.files.tokens')
            string(field(f, 'source', prefix + '.files'), prefix + '.files.source')
            for key in ['read_id', 'read_scope']:
                string(field(f, key, prefix + '.files'), prefix + '.files.' + key)
            key = (repo, path, f['read_id'])
            output = (f['read_scope'], f['tokens'])
            require(key not in reads or reads[key] == output,
                    prefix + '.files', f'conflicting read {key}: read_scope/tokens must agree')
            reads[key] = output
            n['files'].append(dict(path=path, access=access, tokens=f['tokens'], source=f['source'],
                                   read_id=f['read_id'], read_scope=f['read_scope']))
        n['files'].sort(key=lambda f: (f['path'], f['read_id'], f['read_scope'], f['access'], f['tokens'], f['source']))
        normalized[name] = n
    def effective(i):
        return i.get('minor_of', i['experience'])
    for name, i in normalized.items():
        prefix = f'items[{name}].device_check_after'
        for dep in i['device_check_after']:
            require(dep in normalized, prefix, f'unknown item {dep}')
            require(dep != name, prefix, 'must not point to the item itself')
            other = normalized[dep]
            require(other['repo'] != i['repo'] or effective(other) != effective(i), prefix,
                    f'{dep} has the same experience {effective(i)!r} in {i["repo"]}; '
                    'give each stage its own experience')
        i['depends_on'] = sorted(set(i['depends_on']) | set(i['device_check_after']))
    for name, i in normalized.items():
        for dep in i['depends_on']:
            require(dep in normalized and dep != name, f'items[{name}].depends_on', f'invalid dependency {dep}')
    cycle = find_cycle({name: i['depends_on'] for name, i in normalized.items()})
    require(not cycle, 'depends_on', f'cycle involving {", ".join(sorted(cycle))}')
    homes = {(i['repo'], i['experience']) for i in normalized.values()
             if 'minor_of' not in i and not i['approval_wait']}
    for name, i in normalized.items():
        if 'minor_of' in i:
            prefix = f'items[{name}].minor_of'
            require(not i['approval_wait'], prefix, 'not allowed on an approval_wait item')
            require(i['minor_of'] != i['experience'], prefix, 'must differ from its own experience')
            require((i['repo'], i['minor_of']) in homes, prefix,
                    f'no item of {i["minor_of"]} in {i["repo"]} without minor_of and approval_wait')
    for key in ['version', 'source', 'guard_basis', 'planning_basis', 'uncertainty']:
        string(field(config, key, 'config'), 'config.' + key)
    require(config['source'].startswith('https://'), 'config.source', 'expected source URL')
    numbers = {}
    for key in ['total_intercept', 'total_per_token', 'record_intercept', 'record_per_line',
                'guard_multiplier', 'planning_fraction']:
        value = field(config, key, 'config')
        require(type(value) in (int, float), 'config.' + key, 'expected finite positive number')
        number = Decimal(str(value))
        require(number.is_finite() and number > 0, 'config.' + key, 'expected finite positive number')
        numbers[key] = number
    require(numbers['planning_fraction'] < 1, 'config.planning_fraction', 'expected 0 < fraction < 1')
    integer(field(config, 'merge_line_limit', 'config'), 'config.merge_line_limit', True)
    for key in ['merge_line_limit_source', 'merge_line_limit_basis']:
        string(field(config, key, 'config'), 'config.' + key)
    require(config['merge_line_limit_source'].startswith('https://'), 'config.merge_line_limit_source',
            'expected source URL')
    return normalized, numbers


def ceil(value):
    return int(value.to_integral_value(rounding=ROUND_CEILING))


def expected_extra(amount, capacity):
    """How many times a planning capacity runs out; None when there is no capacity."""
    return max(0, -(-amount // capacity) - 1) if capacity > 0 else None


class Planner:
    def __init__(self, data, config):
        self.items, self.n = validate(data, config)
        self.data, self.config = data, config
        self.c_cap = int((self.n['planning_fraction'] * data['limits']['context_cap']).to_integral_value(rounding=ROUND_FLOOR))
        self.s_cap = int((self.n['planning_fraction'] * data['limits']['record_cap']).to_integral_value(rounding=ROUND_FLOOR))
        self.frame = self.c_cap - data['context']['startup_tokens'] - data['context']['reserve_tokens']

    def reads(self, group):
        files = {}
        for name in group:
            i = self.items[name]
            for f in i['files']:
                key = (i['repo'], f['path'], f['read_id'])
                files[key] = dict(repo=i['repo'], path=f['path'], read_id=f['read_id'],
                                  read_scope=f['read_scope'], tokens=f['tokens'])
        return [files[key] for key in sorted(files)]

    def estimate(self, group):
        f = sum(r['tokens'] for r in self.reads(group))
        l = sum(self.items[i]['estimated_changed_lines'] for i in group)
        t = ceil(self.n['total_intercept'] + self.n['total_per_token'] * f)
        e = ceil(self.n['record_intercept'] + self.n['record_per_line'] * l)
        s = ceil(self.n['guard_multiplier'] * e)
        load = f + sum(self.items[i]['context_extra_tokens'] for i in group)
        c = self.data['context']['startup_tokens'] + self.data['context']['reserve_tokens'] + load
        return dict(F=f, L=l, T=t, E=e, S=s, C=c,
                    context_margin=self.c_cap-c, record_margin=self.s_cap-s,
                    expected_handoffs=expected_extra(load, self.frame),
                    expected_cap_checks=expected_extra(s, self.s_cap))

    def experience(self, name):
        return self.items[name].get('minor_of', self.items[name]['experience'])

    def groups(self):
        groups = {}
        for name, i in self.items.items():
            key = (i['repo'], self.experience(name), name if i['approval_wait'] else None)
            groups.setdefault(key, set()).add(name)
        return sorted(groups.values(), key=lambda g: tuple(sorted(g)))

    def links(self, groups):
        owners = {i: n for n, g in enumerate(groups) for i in g}
        return {n: {owners[d] for i in g for d in self.items[i]['depends_on'] if owners[d] != n}
                for n, g in enumerate(groups)}

    def edges(self, groups):
        owners = {i: n for n, g in enumerate(groups) for i in g}
        edges = self.links(groups)
        cycle = set(find_cycle(edges))
        involved = {name for i in self.items for d in self.items[i]['depends_on']
                    if owners[i] != owners[d] and {owners[i], owners[d]} <= cycle for name in (i, d)}
        require(not cycle, 'experience', f'cycle between groups involving {", ".join(sorted(involved))}; '
                'assign experience again so that groups do not depend on each other')
        return edges

    def edited(self, group):
        return {f['path'] for i in group for f in self.items[i]['files'] if f['access'] == 'edit'}

    def combinable(self, parts, a, b):
        """Whether the groups a and b (lists of experience groups) may become one child."""
        x, y = set().union(*parts[a]), set().union(*parts[b])
        first = [self.items[min(x)], self.items[min(y)]]
        if first[0]['repo'] != first[1]['repo'] or any(self.items[i]['approval_wait'] for i in x | y):
            return False
        if not self.edited(x) & self.edited(y):
            return False
        if any(d in y for i in x for d in self.items[i]['device_check_after']) or \
                any(d in x for i in y for d in self.items[i]['device_check_after']):
            return False
        rest = [set().union(*p) for n, p in enumerate(parts) if n not in (a, b)]
        return not find_cycle(self.links(rest + [x | y]))

    def combine(self, groups):
        """Combine the pair with the smallest line total while it stays within the limit, until none is left."""
        limit = self.config['merge_line_limit']
        parts = [[g] for g in groups]
        lines = lambda p: sum(self.items[i]['estimated_changed_lines'] for g in p for i in g)
        while True:
            pairs = sorted((lines(parts[a]) + lines(parts[b]),
                            tuple(sorted(i for g in parts[a] + parts[b] for i in g)), a, b)
                           for a in range(len(parts)) for b in range(a + 1, len(parts))
                           if lines(parts[a]) + lines(parts[b]) <= limit)
            pair = next(((a, b) for _, _, a, b in pairs if self.combinable(parts, a, b)), None)
            if pair is None:
                return sorted(parts, key=lambda p: tuple(sorted(i for g in p for i in g)))
            a, b = pair
            parts = [p for n, p in enumerate(parts) if n not in pair] + [parts[a] + parts[b]]

    def plan(self):
        initial = self.groups()
        self.edges(initial)
        parts = self.combine(initial)
        groups = [set().union(*p) for p in parts]
        edges = self.edges(groups)
        owners = {i: n for n, g in enumerate(groups) for i in g}
        output = []
        for n, g in enumerate(groups):
            items = [self.items[i] for i in sorted(g)]
            merged = sorted((dict(experience=self.experience(min(p)), item_ids=sorted(p)) for p in parts[n]),
                            key=lambda m: m['experience']) if len(parts[n]) > 1 else []
            edits = [self.edited(p) for p in parts[n]]
            shared = sorted({path for e in edits for path in e if sum(path in o for o in edits) > 1})
            output.append(dict(id=f'G{n+1:03d}', item_ids=sorted(g), experience=self.experience(items[0]['id']),
                               minor_items=[dict(item_id=i['id'], experience=i['experience'], minor_reason=i['minor_reason'])
                                            for i in items if 'minor_of' in i],
                               repo=items[0]['repo'], sanctuary=any(i['sanctuary'] for i in items),
                               approval_wait=items[0]['approval_wait'],
                               source_issues=sorted({url for i in items for url in i['source_issues']}),
                               depends_on=[f'G{d+1:03d}' for d in sorted(edges[n])],
                               device_check_after=sorted({f'G{owners[d]+1:03d}' for i in items
                                                          for d in i['device_check_after']}),
                               merged_from=merged, shared_files=shared,
                               **self.estimate(g)))
        single = self.estimate(self.items)['E']
        total = sum(g['E'] for g in output)
        warnings = ['Declared quantities, experiences and source authority are not verified.']
        if self.frame <= 0:
            warnings.append('expected_handoffs is null: startup and reserve tokens leave no room under the planning context cap.')
        if self.s_cap <= 0:
            warnings.append('expected_cap_checks is null: the planning record cap is 0.')
        return dict(schema_version=2, status='planned', groups=output,
                    split_comparison=dict(single_E=single, groups_E_total=total, difference=total-single),
                    coefficient_version=self.config['version'],
                    coefficient_source=self.config['source'], coefficients=self.config,
                    limits=dict(self.data['limits'], context_planning_cap=self.c_cap, record_planning_cap=self.s_cap),
                    context=self.data['context'],
                    worker_slots=dict(self.data['worker_slots'],
                                      available=self.data['worker_slots']['max_parallel'] - self.data['worker_slots']['occupied'],
                                      launch_authorized=False,
                                      note='snapshot only; recheck epic-worker-slots.md before launch'),
                    boundaries=['different_experience', 'different_repo', 'approval_wait_singleton',
                                'device_check_wait'],
                    merge_line_limit=dict(value=self.config['merge_line_limit'],
                                          source=self.config['merge_line_limit_source'],
                                          basis=self.config['merge_line_limit_basis']),
                    measurement_targets=dict(T='本体＋Claudeサブエージェント', E_S='本体を除くClaudeサブエージェント＋Codex', C='W保持文脈'),
                    uncertainty=self.config['uncertainty'], warnings=warnings)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--input', required=True, type=Path)
    parser.add_argument('--config', type=Path, default=DEFAULT_CONFIG)
    args = parser.parse_args()
    try:
        data = json.loads(args.input.read_text(encoding='utf-8'))
        config = json.loads(args.config.read_text(encoding='utf-8'))
        planner = Planner(data, config)
        result = planner.plan()
    except (OSError, ValueError, TypeError, OverflowError, RecursionError) as exc:
        print(f'epic-granularity: {exc}', file=sys.stderr)
        print(json.dumps(dict(schema_version=2, status='invalid', error=str(exc)), ensure_ascii=False))
        return 1
    print(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True, allow_nan=False))
    return 0


if __name__ == '__main__':
    sys.exit(main())
