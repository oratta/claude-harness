#!/usr/bin/env python3
"""Launch a CLI with the greatest ticket-free weekly surplus (subscription-cli-launch).

Only explicitly registered Codex homes enter this path; compute/current and cld
keep their existing semantics. Quota failures are local to an account and never
fall back to an older Codex cache. No authentication or installation is performed.
"""
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
from types import SimpleNamespace

SCRIPTS = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPTS))
import headroom  # noqa: E402
import usage_view  # noqa: E402

MARKETPLACE = 'oratta-claude-harness'
PLUGIN = 'dev-workflow'
# `codex plugin list` waits on a remote service and is usually back within a second.
PLUGIN_LIST_ATTEMPTS = 2


def procedure_check():
    spec = importlib.util.spec_from_file_location(
        'procedure_freshness', SCRIPTS / 'develop-procedure-freshness.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def plugin_list(home, timeout):
    for attempt in range(1, PLUGIN_LIST_ATTEMPTS + 1):
        try:
            return subprocess.run(['codex', 'plugin', 'list', '--json'],
                                  env=dict(os.environ, CODEX_HOME=str(home)), check=True,
                                  capture_output=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            if attempt == PLUGIN_LIST_ATTEMPTS:
                raise


def installed_procedures(home, timeout):
    home = Path(home).resolve()
    inventory = plugin_list(home, timeout)
    plugins = json.loads(inventory.stdout)['installed']
    plugin, = [entry for entry in plugins if entry.get('pluginId') == f'{PLUGIN}@{MARKETPLACE}']
    if plugin.get('installed') is not True or plugin.get('enabled') is not True:
        raise ValueError('plugin not enabled')
    version = plugin['version']
    if not re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9._+-]*', version):
        raise ValueError('invalid plugin version')
    cache = home / 'plugins' / 'cache' / MARKETPLACE / PLUGIN / version
    if cache.resolve() != cache:
        raise ValueError('indirect plugin cache')
    origin = plugin['marketplaceSource']
    if origin['sourceType'] not in ('local', 'git') or not origin['source']:
        raise ValueError('unknown plugin origin')
    worktree = None
    if origin['sourceType'] == 'local':
        worktree = Path(origin['source'])
        if not worktree.is_absolute():
            raise ValueError('non-absolute local marketplace')
    return cache, worktree


def procedure_statuses(homes, selections):
    if not homes:
        return {}
    freshness = procedure_check()
    timeout = headroom._codex_module().USAGE_PROBE_TIMEOUT
    repo = os.environ.get('CLAUDE_HARNESS_DEV_DIR')
    try:
        repo = Path(repo).resolve() if repo else None
        tip = freshness.fetch_main(repo, timeout=timeout) if repo else None
    except (OSError, subprocess.SubprocessError):
        tip = None
    if tip is None:
        return dict.fromkeys(homes, 'procedure-comparison-unavailable')

    statuses = {}
    for sid, home in homes.items():
        try:
            cache, worktree = installed_procedures(home, timeout)
            loaded = freshness.fingerprint(cache)
        except subprocess.TimeoutExpired:
            statuses[sid] = 'procedure-list-timeout'
            continue
        except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, AttributeError):
            statuses[sid] = 'procedure-unavailable'
            continue
        args = SimpleNamespace(comparison_repo=repo, loaded_plugin_root=cache,
                               preview_worktree=worktree, record=None)
        status, fields = freshness.compare(args, loaded, tip,
                                           lambda: freshness.valid_preview(args, loaded))
        if status in ('same', 'preview'):
            statuses[sid] = None
            selections[sid] = dict(account=sid, home=str(Path(home).resolve()),
                                   plugin_root=str(cache), fingerprint=loaded)
        elif status == 'old':
            statuses[sid] = 'procedure-old'
        else:
            statuses[sid] = ('procedure-history-incomplete' if fields['reason'] == 'history-incomplete'
                             else 'procedure-unknown')
    return statuses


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
    candidates = {}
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
            if eligible_for_procedure_check(row):
                candidates[sid] = account['home']
        rows.append(row)
    selections = {}
    procedures = procedure_statuses(candidates, selections)
    for index, row in enumerate(rows):
        sid = row['account']
        if row['provider'] == 'codex' and procedures.get(sid):
            rows[index] = headroom._blank('codex', sid, sid, procedures[sid])
    notes = [] if accounts else ['codex:register-required']
    if unattended and not accounts:
        notes.append('codex:unattended')
    return headroom.launch_comparison(rows, now), accounts, notes, selections


def write_selection(path, selection):
    target = Path(path)
    if not target.is_absolute():
        raise ValueError('selection path must be absolute')
    with tempfile.NamedTemporaryFile(mode='w', dir=target.parent, delete=False) as handle:
        temporary = Path(handle.name)
        try:
            json.dump(selection, handle)
            handle.close()
            temporary.replace(target)
        finally:
            temporary.unlink(missing_ok=True)


def five_hour_limited(row):
    return row['five_hour_pct'] is not None and row['five_hour_pct'] >= headroom.FIVE_HOUR_LIMIT


def eligible_for_procedure_check(row):
    return (row['status'] == 'ok' and not five_hour_limited(row)
            and usage_view.finite_number(row['surplus_pct']))


def diagnostic(row):
    name = f"{row['provider']}:{row['account']}"
    if row['status'] != 'ok':
        return name + '=' + row['status']
    if five_hour_limited(row):
        return name + '=five-hour-limit'
    if not usage_view.finite_number(row['surplus_pct']):
        return name + '=missing'
    return f"{name}={row['surplus_pct']:.2f}"


def main(argv):
    if len(argv) == 4 and argv[0] == 'epic-registry':
        _, sid, home, output = argv
        try:
            rows = usage_view.read_codex_accounts(usage_view.default_paths()['accounts_file'])
            account, = [row for row in rows if row['id'] == sid
                        and str(Path(row['home']).resolve()) == home]
            write_selection(output, {'codex': {'accounts': [
                {key: account[key] for key in ('id', 'home', 'enabled')}]}})
        except (OSError, ValueError):
            sys.stderr.write('cdx: saved account missing, changed, or not writable\n')
            return 1
        return 0
    if not argv or argv[0] not in ('cdx', 'sbscllm'):
        sys.stderr.write('usage: subscription-launch.py cdx [args...] | sbscllm\n')
        return 2
    mode, args = argv[0], argv[1:]
    if mode == 'sbscllm' and args:
        sys.stderr.write('sbscllm accepts no arguments: CLI argument meanings differ; use cld or cdx\n')
        return 2
    try:
        headroom.settings()  # Reject configuration errors before any update or launch.
        result, accounts, notes, selections = collect(mode, int(time.time()))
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
    if mode == 'cdx' and (output := env.pop('EPIC_CODEX_SELECTION', None)):
        try:
            write_selection(output, selections[sid])
        except (OSError, ValueError):
            sys.stderr.write(f'{mode}: cannot record epic selection\n')
            return 1
    if mode == 'cdx' and env.pop('EPIC_CODEX_PREFLIGHT', '') == '1':
        return 0
    try:
        os.execvpe(cli, [cli, *words, *args], env)
    except OSError:
        sys.stderr.write(f'{mode}: cannot execute {cli}\n')
        return 127


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1:]))
