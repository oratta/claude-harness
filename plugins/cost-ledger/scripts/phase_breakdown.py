#!/usr/bin/env python3
"""会話ログから issue ごと・工程ごとの消費と時間を CSV に出し、2 組を中央値で比べる（読み取りのみ）。

  phase_breakdown.py collect <開始日 YYYY-MM-DD> <出力先 CSV>
      [--projects-dir DIR] [--ledger FILE] [--project-glob GLOB]
  phase_breakdown.py compare --before CSV [--before-issues 1,2] --after CSV [--after-issues 3,4] [--csv OUT]

spec: openspec/specs/cost-ledger-phase-breakdown（change cost-ledger-phase-breakdown）
"""
import argparse
import collections
import csv
import datetime
import glob
import json
import os
import re
import sys
import time

WEIGHTS = dict(input_tokens=1, cache_creation_input_tokens=1.25,
               cache_read_input_tokens=0.1, output_tokens=5)
PHASE = re.compile(r'\[消費記録 工程=([^\s\]]+)')
RUN = re.compile(r'\bbats\b|pytest')
ISSUE_IN_PATH = re.compile(r'issue-(\d+)')
NON_NUMERIC = ('issue', '開始', '終了')


def ts(s):
    try:
        return datetime.datetime.fromisoformat(s.replace('Z', '+00:00')).timestamp()
    except Exception:
        return None


def median(values):
    """昇順に並べた len // 2 番目（偶数件なら上側）。基準値のスクリプトと同じ定義。"""
    v = sorted(values)
    return v[len(v) // 2] if v else 0


def load_ledger(path):
    sess = {}
    if not path or not os.path.exists(path):
        return sess
    with open(path, errors='replace') as fh:
        for line in fh:
            try:
                d = json.loads(line)
            except Exception:
                continue
            if d.get('issues') and d.get('session_id'):
                sess.setdefault(d['session_id'], collections.Counter())[str(d['issues'][0])] += 1
    return sess


def collect(args):
    cfg = os.environ.get('CLAUDE_CONFIG_DIR') or os.path.expanduser('~/.claude')
    root = args.projects_dir or os.path.join(cfg, 'projects')
    ledger = args.ledger or os.environ.get('COST_LEDGER_PATH') or \
        os.path.expanduser('~/.claude/cost-ledger/ledger.jsonl')
    since = time.mktime(time.strptime(args.since, '%Y-%m-%d'))
    sess_issue = load_ledger(ledger)
    R = collections.defaultdict(collections.Counter)
    span = {}
    for f in glob.glob(os.path.join(root, args.project_glob, '**', '*.jsonl'), recursive=True):
        if os.path.getmtime(f) < since:
            continue
        sub = '/subagents/' in f
        sid = f.split('/subagents/')[0].split('/')[-1] if sub else os.path.basename(f)[:-6]
        c = sess_issue.get(sid)
        iss = c.most_common(1)[0][0] if c else None
        if not iss:
            m = ISSUE_IN_PATH.search(f)
            iss = m.group(1) if m else None
        if not iss:
            continue
        at = 'main'
        if sub:
            try:
                with open(f[:-6] + '.meta.json') as mf:
                    at = json.load(mf).get('agentType', 'sub').split(':')[-1]
            except Exception:
                at = 'sub'
        cur = '-'
        first = True
        rev = False
        msgs = {}
        pend = {}
        prev = None
        key = 'main'
        with open(f, errors='replace') as fh:
            for line in fh:
                try:
                    d = json.loads(line)
                except Exception:
                    continue
                t = ts(d.get('timestamp', ''))
                m = d.get('message') or {}
                c = m.get('content')
                if t:
                    a, b = span.get(iss, (t, t))
                    span[iss] = (min(a, t), max(b, t))
                    if prev and sub:
                        R[iss]['秒/' + key] += min(t - prev, 600)
                    prev = t
                if d.get('type') == 'user':
                    txt = c if isinstance(c, str) else ' '.join(
                        b.get('text', '') for b in c or []
                        if isinstance(b, dict) and b.get('type') == 'text')
                    if first and sub:
                        rev = 'spec-reviewer.md' in txt[:3000]
                        first = False
                    mm = PHASE.search(txt[:400])
                    if mm and sub:
                        cur = mm.group(1)
                    if isinstance(c, list) and t:
                        for b in c:
                            if isinstance(b, dict) and b.get('type') == 'tool_result' \
                                    and b.get('tool_use_id') in pend:
                                dt = t - pend.pop(b['tool_use_id'])
                                if dt < 3600:
                                    R[iss]['テスト実行秒'] += dt
                key = 'main' if not sub else (
                    'spec-review' if rev else at + ('/' + cur if at == 'worker' else ''))
                if d.get('type') == 'assistant' and m.get('id'):
                    u = m.get('usage') or {}
                    osp = False
                    tr = False
                    for b in c or []:
                        if isinstance(b, dict) and b.get('type') == 'tool_use':
                            s = json.dumps(b.get('input') or {}, ensure_ascii=False)
                            if 'openspec' in s:
                                osp = True
                            if b.get('name') == 'Bash' and RUN.search(
                                    (b.get('input') or {}).get('command', '')):
                                tr = True
                                R[iss]['テスト実行回数'] += 1
                                if t:
                                    pend[b['id']] = t
                    p = msgs.get(m['id'])
                    if p is None or u.get('output_tokens', 0) >= p[1].get('output_tokens', 0):
                        msgs[m['id']] = (key, u, osp or (p[2] if p else False),
                                         tr or (p[3] if p else False))
        for k, u, osp, tr in msgs.values():
            w = sum(u.get(a, 0) * x for a, x in WEIGHTS.items())
            R[iss]['消費/' + k] += w
            R[iss]['消費/合計'] += w
            R[iss]['出力tok'] += u.get('output_tokens', 0)
            if osp:
                R[iss]['消費/openspecに触れた応答'] += w
            if tr:
                R[iss]['消費/テスト実行の応答'] += w
    cols = sorted({k for r in R.values() for k in r})
    fmt = lambda x: datetime.datetime.fromtimestamp(x).strftime('%Y-%m-%d %H:%M')
    with open(args.out, 'w', newline='') as o:
        w = csv.writer(o, lineterminator='\n')
        w.writerow(['issue', '開始', '終了'] + cols)
        for iss, r in sorted(R.items(), key=lambda kv: -kv[1]['消費/合計']):
            a, b = span.get(iss, (0, 0))
            w.writerow([iss, fmt(a), fmt(b)] + [round(r[k]) for k in cols])
    tot = sorted(r['消費/合計'] for r in R.values())
    print('issue 数', len(R), '合計', round(sum(tot) / 1e6, 1), 'M',
          '1 件の中央値', round(median(tot) / 1e6, 2), 'M')
    return 0


def read_group(path, issues_arg, label):
    with open(path, newline='', errors='replace') as fh:
        rows = list(csv.DictReader(fh))
    if issues_arg:
        want = [x.strip() for x in issues_arg.split(',') if x.strip()]
        have = {r['issue'] for r in rows}
        for n in want:
            if n not in have:
                print('警告: %s の CSV に issue %s が無い（件数に数えない）' % (label, n),
                      file=sys.stderr)
        rows = [r for r in rows if r['issue'] in set(want)]
    return rows


def num(x):
    try:
        return float(x)
    except Exception:
        return 0.0


def fmt_num(x):
    return str(int(x)) if float(x).is_integer() else '%.2f' % x


def compare(args):
    before = read_group(args.before, args.before_issues, 'before')
    after = read_group(args.after, args.after_issues, 'after')
    cols = []
    for r in before + after:
        for k in r:
            if k not in NON_NUMERIC and k not in cols:
                cols.append(k)
    table = []
    for k in sorted(cols):
        mb = median([num(r.get(k)) for r in before])
        ma = median([num(r.get(k)) for r in after])
        rate = '' if mb == 0 else '%.1f%%' % ((ma - mb) / mb * 100)
        table.append((k, mb, ma, ma - mb, rate))
    head = ['項目', '前の中央値', '後の中央値', '差', '増減率']
    print('前: %d 件 / 後: %d 件' % (len(before), len(after)))
    print('\t'.join(head))
    for k, mb, ma, df, rate in table:
        print('\t'.join([k, fmt_num(mb), fmt_num(ma), fmt_num(df), rate]))
    if args.csv:
        with open(args.csv, 'w', newline='') as o:
            w = csv.writer(o, lineterminator='\n')
            w.writerow(head)
            for k, mb, ma, df, rate in table:
                w.writerow([k, fmt_num(mb), fmt_num(ma), fmt_num(df), rate])
    return 0


def valid_date(s):
    try:
        time.strptime(s, '%Y-%m-%d')
    except ValueError:
        raise argparse.ArgumentTypeError('開始日は YYYY-MM-DD で渡す: %r' % s)
    return s


def main(argv=None):
    ap = argparse.ArgumentParser(prog='phase_breakdown.py')
    sp = ap.add_subparsers(dest='cmd', required=True)
    c = sp.add_parser('collect')
    c.add_argument('since', type=valid_date)
    c.add_argument('out')
    c.add_argument('--projects-dir')
    c.add_argument('--ledger')
    c.add_argument('--project-glob', default='*claude-harness*')
    c.set_defaults(fn=collect)
    p = sp.add_parser('compare')
    p.add_argument('--before', required=True)
    p.add_argument('--before-issues')
    p.add_argument('--after', required=True)
    p.add_argument('--after-issues')
    p.add_argument('--csv')
    p.set_defaults(fn=compare)
    args = ap.parse_args(argv)
    return args.fn(args)


if __name__ == '__main__':
    sys.exit(main())
