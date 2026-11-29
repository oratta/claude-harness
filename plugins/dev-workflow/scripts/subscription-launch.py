#!/usr/bin/env python3
"""Launch a CLI with the greatest ticket-free weekly surplus (subscription-cli-launch).

Only explicitly registered Codex homes enter this path; compute/current and cld
keep their existing semantics. Quota failures are local to an account and never
fall back to an older Codex cache. No authentication or installation is performed.
"""
import os
from pathlib import Path
import re
import subprocess
import sys
import time

SCRIPTS = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPTS))
import headroom  # noqa: E402
import usage_view  # noqa: E402


def collect(mode, now):
    paths = usage_view.default_paths()
    rows = []
    if mode == 'sbscllm':
        env = os.environ.copy()
        env['USAGE_PROBE_SKIP_CODEX_REFRESH'] = '1'
        try:
            subprocess.run([str(SCRIPTS / 'usage-probe.sh')], env=env,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                           timeout=headroom._codex_module().USAGE_PROBE_TIMEOUT, check=False)
        except (OSError, subprocess.TimeoutExpired):
            pass  # Claude's existing effective values can still be valid.
        rows.extend(headroom.claude_rows(now))
    accounts = usage_view.read_codex_accounts(paths['accounts_file'])
    unattended = (mode == 'sbscllm' and
                  os.environ.get('DEV_WORKFLOW_UNATTENDED', '').strip() not in ('', '0'))
    mapping = {a['id']: a['home'] for a in accounts if a['enabled'] and not unattended}
    values = (headroom._codex_module().read_codex_usages(
        mapping, usage_view.config_dir(), now, require_fresh=True) if mapping else {})
    for account in accounts:
        sid = account['id']
        if not account['enabled']:
            row = headroom._blank('codex', sid, sid, 'off')
        elif unattended:
            row = headroom._blank('codex', sid, sid, 'unattended')
        elif values.get(sid) is None:
            row = headroom._blank('codex', sid, sid, 'refresh-failed')
        else:
            row = headroom.codex_row(sid, values[sid], now)
        rows.append(row)
    notes = [] if accounts else ['codex:register-required']
    if unattended and not accounts:
        notes.append('codex:unattended')
    return headroom.launch_comparison(rows, now), accounts, notes


def diagnostic(row):
    name = f"{row['provider']}:{row['account']}"
    if row['status'] != 'ok':
        return name + '=' + row['status']
    if row['five_hour_pct'] is not None and row['five_hour_pct'] >= headroom.FIVE_HOUR_LIMIT:
        return name + '=five-hour-limit'
    if not usage_view.finite_number(row['surplus_pct']):
        return name + '=missing'
    return f"{name}={row['surplus_pct']:.2f}"


def main(argv):
    if not argv or argv[0] not in ('cdx', 'sbscllm'):
        sys.stderr.write('usage: subscription-launch.py cdx [args...] | sbscllm\n')
        return 2
    mode, args = argv[0], argv[1:]
    if mode == 'sbscllm' and args:
        sys.stderr.write('sbscllm accepts no arguments: CLI argument meanings differ; use cld or cdx\n')
        return 2
    try:
        headroom.settings()  # Reject configuration errors before any update or launch.
        result, accounts, notes = collect(mode, int(time.time()))
    except headroom.ConfigError as exc:
        sys.stderr.write(f'{mode}: {exc}\n')
        return 2
    best = result['best']
    detail = ' '.join([diagnostic(row) for row in result['accounts']] + notes)
    if best is None:
        sys.stderr.write(f'{mode}: no-candidate {detail}\n')
        return 1
    provider, sid = best['provider'], best['account']
    sys.stderr.write(f'{mode}: selected={provider}:{sid} reason=max-surplus {detail}\n')
    env = os.environ.copy()
    if provider == 'codex':
        env['CODEX_HOME'] = next(a['home'] for a in accounts if a['id'] == sid)
        defaults = env.get('CDX_DEFAULT_ARGS', '')
    else:
        secure = next(secure for account, secure, _ in usage_view.read_slots(
            usage_view.default_paths()['accounts_file']) if account == sid)
        if secure:
            env['CLAUDE_SECURESTORAGE_CONFIG_DIR'] = secure
        else:
            env.pop('CLAUDE_SECURESTORAGE_CONFIG_DIR', None)
        defaults = env.get('CLD_DEFAULT_ARGS', '')
    words = [word for word in re.split(r'[ \t\n]+', defaults) if word]
    cli = 'codex' if provider == 'codex' else 'claude'
    try:
        os.execvpe(cli, [cli, *words, *args], env)
    except OSError:
        sys.stderr.write(f'{mode}: cannot execute {cli}\n')
        return 127


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1:]))
