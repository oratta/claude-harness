"""Subscription launch tests: all state belongs to temporary homes; CLIs are stubs."""
import contextlib
import io
import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
PLUGIN = Path(__file__).resolve().parents[1]
SCRIPTS = PLUGIN / 'scripts'
sys.path.insert(0, str(SCRIPTS))
import usage_view


class Registry(unittest.TestCase):
    def test_explicit_accounts_only_and_order(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'accounts.json'
            for entries in (None, [], {}, 'bad'):
                path.write_text(json.dumps({'codex': {'accounts': entries}}))
                self.assertEqual(usage_view.read_codex_accounts(path), [])
            entries = [None, {'id': 'bad', 'home': 'relative'},
                       {'id': 'a', 'home': temp + '/with space', 'enabled': False},
                       {'id': 'a', 'home': temp + '/duplicate'},
                       {'id': 'b', 'home': temp, 'enabled': 'false'},
                       {'id': 'c', 'home': '/bad\npath'}]
            path.write_text(json.dumps({'codex': {'accounts': entries}}))
            with patch.dict(os.environ, {'CODEX_HOME': temp + '/with space'}):
                rows = usage_view.read_codex_accounts(path)
            self.assertEqual([(r['id'], r['home'], r['enabled']) for r in rows],
                             [('a', temp + '/with space', False), ('b', temp, True)])
            path.write_text(json.dumps({'codex': {'enabled': False, 'accounts': entries}}))
            self.assertTrue(all(not r['enabled'] for r in usage_view.read_codex_accounts(path)))

    def test_exclusion_reasons_identify_entry_and_cause(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'registry'
            entries = [None, {'id': 'bad id', 'home': temp},
                       {'id': 'a', 'home': 'relative'},
                       {'id': 'a', 'home': temp},
                       {'id': 'a', 'home': temp + '/duplicate'},
                       {'id': 'b', 'home': '/bad\npath'}]
            path.write_text(json.dumps({'codex': {'accounts': entries}}))
            errors = io.StringIO()
            with contextlib.redirect_stderr(errors):
                rows = usage_view.read_codex_accounts(path)
            self.assertEqual([r['id'] for r in rows], ['a'])
            for index, reason in ((1, 'invalid id'), (2, 'invalid id'),
                                  (3, 'invalid home'), (5, 'duplicate id'),
                                  (6, 'invalid home')):
                self.assertIn(f'entry {index}: {reason}', errors.getvalue())

    def test_readme_codex_registration_is_under_claude_startup_selection(self):
        readme = (PLUGIN / 'README.md').read_text()
        section = readme.split('## Claude アカウントの起動時選択\n', 1)[1].split('\n## ', 1)[0]
        self.assertIn('### Codex の登録と起動への移行', section)

    def test_missing_broken_and_enabled_values(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'registry'
            self.assertEqual(usage_view.read_codex_accounts(path), [])
            path.write_text('broken')
            self.assertEqual(usage_view.read_codex_accounts(path), [])
            for enabled in (None, 0, 'false', True):
                path.write_text(json.dumps({'codex': {'accounts': [
                    {'id': 'a', 'home': temp, 'enabled': enabled}]}}))
                self.assertTrue(usage_view.read_codex_accounts(path)[0]['enabled'])


class Launch(unittest.TestCase):
    def setUp(self):
        import subprocess
        import time
        self.subprocess = subprocess
        self.now = int(time.time())
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.config = self.root / 'config'
        self.config.mkdir()
        self.calls = self.root / 'calls'
        self.registry = self.config / 'accounts.json'
        self.doc = {'schema': 1, 'accounts': [], 'codex': {'accounts': []}}
        self.env = {'HOME': str(self.root), 'PATH': str(self.bin) + os.pathsep + os.environ['PATH'],
                    'CLAUDE_CONFIG_DIR': str(self.config), 'CLAUDE_ACCOUNTS_FILE': str(self.registry),
                    'USAGE_SNAPSHOT': str(self.config / '.usage-snapshot'),
                    'USAGE_SESSIONS_DIR': str(self.config / 'sessions'),
                    'USAGE_PROBE_STATE': str(self.root / 'state'),
                    'USAGE_PROBE_LOCK': str(self.root / 'lock'),
                    'USAGE_PROBE_RESPONSE_FILE': str(self.root / 'absent-response'),
                    'USAGE_PROBE_USER_AGENT': 'test-agent',
                    'USAGE_PROBE_HEADROOM': '1',
                    'CALLS': str(self.calls), 'PYTHONDONTWRITEBYTECODE': '1',
                    'HEADROOM_NORMAL_RATE_PCT_PER_DAY': '0',
                    'CODEX_HOME': str(self.root / 'unregistered'),
                    'CLAUDE_SECURESTORAGE_CONFIG_DIR': '/parent/secure',
                    'CDX_DEFAULT_ARGS': '--codex-default', 'CLD_DEFAULT_ARGS': '--claude-default'}
        stub = '''import json, os, sys
from pathlib import Path
cli = Path(sys.argv[0]).name
args = sys.argv[1:]
kind = 'quota' if args[:1] == ['app-server'] else ('version' if args == ['--version'] else 'launch')
with open(os.environ['CALLS'], 'a') as out:
    out.write(json.dumps({'kind': kind, 'cli': cli, 'argv': args,
        'home': os.environ.get('CODEX_HOME'), 'secure': os.environ.get('CLAUDE_SECURESTORAGE_CONFIG_DIR'),
        'config': os.environ.get('CLAUDE_CONFIG_DIR')}) + '\\n')
if kind == 'quota':
    value = json.loads((Path(os.environ['CODEX_HOME']) / 'quota.json').read_text())
    for line in sys.stdin:
        request = json.loads(line)
        if 'id' not in request:
            continue
        method = request['method']
        if value.get('failure') == 'rpc':
            answer = {'error': {'message': 'SECRET raw response'}}
        elif method == 'account/read':
            answer = {'result': {'account': {'type': 'chatgpt', 'email': value.get('email', 'stub@example.invalid')}}}
        elif method == 'account/rateLimits/read':
            answer = {'result': {'rateLimits': {'secondary': {'windowDurationMins': 10080,
                'usedPercent': value.get('used'), 'resetsAt': value['reset']},
                'primary': {'windowDurationMins': 300, 'usedPercent': value.get('five'),
                            'resetsAt': value['reset']}}}}
        else:
            answer = {'result': {}}
        print(json.dumps({'id': request['id'], **answer}), flush=True)
else:
    sys.exit(int(os.environ.get('CLI_STATUS', '0')))
'''
        for cli in ('codex', 'claude'):
            path = self.bin / cli
            path.write_text('#!' + sys.executable + '\n' + stub)
            path.chmod(0o755)

    def codex(self, sid='work', used=40, five=10, enabled=True, **extra):
        import base64
        home = self.root / (sid + ' home')
        home.mkdir(exist_ok=True)
        token = base64.urlsafe_b64encode(json.dumps({'email': 'stub@example.invalid'}).encode()).decode().rstrip('=')
        (home / 'auth.json').write_text(json.dumps({'tokens': {'id_token': 'x.' + token + '.x', 'account_id': 'fake'}}))
        (home / 'quota.json').write_text(json.dumps({'used': used, 'five': five, 'reset': self.now + 86400, **extra}))
        self.doc['codex']['accounts'].append({'id': sid, 'home': str(home), 'enabled': enabled})
        return home

    def claude(self, used=40, secure=None, five=10, grants=None):
        self.doc['accounts'] = [{'id': 'a', 'securestorage': secure}]
        entry = {'fetched_at': self.now, 'weekly_all_pct': used,
                 'weekly_resets_epoch': self.now + 86400, 'five_hour_pct': five,
                 'five_hour_resets_epoch': self.now + 86400}
        if grants is not None:
            entry['reset_grants'] = grants
        Path(self.env['USAGE_SNAPSHOT']).write_text(json.dumps({'schema': 2, 'active': 'a', 'accounts': {'a': entry}}))

    def run_cli(self, mode='cdx', *args, executable=None):
        self.registry.write_text(json.dumps(self.doc))
        result = self.subprocess.run([str(executable or PLUGIN / 'bin' / mode), *args],
                                     env=self.env, text=True, capture_output=True, timeout=15)
        return result

    def recorded(self, kind):
        return [row for row in (json.loads(line) for line in self.calls.read_text().splitlines())
                if row['kind'] == kind] if self.calls.exists() else []

    def reset_calls(self):
        self.calls.unlink(missing_ok=True)

    def test_cdx_maximum_argv_env_diagnostics_and_exit_status(self):
        self.codex('work', used=60)
        chosen = self.codex('personal', used=40)
        self.env.update(CDX_DEFAULT_ARGS='--foo\t--bar\n* "quoted" $(touch${IFS}bad)', CLI_STATUS='7')
        result = self.run_cli('cdx', '--resume', 'two words', '')
        self.assertEqual(result.returncode, 7, result.stderr)
        launch, = self.recorded('launch')
        self.assertEqual(launch['home'], str(chosen))
        self.assertEqual(launch['argv'], ['--foo', '--bar', '*', '"quoted"', '$(touch${IFS}bad)', '--resume', 'two words', ''])
        self.assertEqual(launch['config'], str(self.config))
        self.assertEqual(len(self.recorded('quota')), 2)
        self.assertEqual(len(result.stderr.splitlines()), 1)
        for expected in ('codex:personal', 'max-surplus', 'codex:work=30.00', 'codex:personal=50.00'):
            self.assertIn(expected, result.stderr)
        self.assertEqual(result.stdout, '')
        self.assertNotIn('stub@example.invalid', result.stderr)
        self.assertNotIn('SECRET', result.stderr)
        self.assertFalse((self.root / 'bad').exists())

    def test_zero_registration_never_probes_authenticated_current(self):
        home = self.codex()
        self.env['CODEX_HOME'] = str(home)
        self.doc['codex']['accounts'] = []
        result = self.run_cli()
        self.assertEqual(result.returncode, 1)
        self.assertIn('register', result.stderr)
        self.assertEqual(self.recorded('quota'), [])
        self.assertEqual(self.recorded('launch'), [])

    def test_explicit_default_home_and_symlink(self):
        home = self.codex('personal')
        default = self.root / '.codex'
        home.rename(default)
        self.doc['codex']['accounts'][0]['home'] = str(default)
        link = self.root / 'linked-cdx'
        link.symlink_to(os.path.relpath(PLUGIN / 'bin/cdx', self.root))
        result = self.run_cli(executable=link)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.recorded('launch')[0]['home'], str(default))

    def test_off_unregistered_and_global_off_do_not_fetch(self):
        off = self.codex('off', enabled=False)
        self.env['CODEX_HOME'] = str(off)
        self.codex('on')
        result = self.run_cli()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([r['home'] for r in self.recorded('quota')], [str(self.root / 'on home')])
        self.reset_calls()
        self.doc['codex']['enabled'] = False
        result = self.run_cli()
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.recorded('quota'), [])
        self.assertEqual(self.recorded('launch'), [])

    def test_all_exclusion_classes_and_mixture_stop_without_launch(self):
        cases = [({'enabled': False}, 'off'), ({'failure': 'rpc'}, 'refresh-failed'),
                 ({'email': 'mismatch@example.invalid'}, 'refresh-failed'),
                 ({'used': None}, 'missing'), ({'five': 90}, 'five-hour-limit')]
        for kwargs, reason in cases:
            with self.subTest(reason=reason):
                self.doc['codex']['accounts'] = []
                self.reset_calls()
                self.codex(**kwargs)
                result = self.run_cli()
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(reason, result.stderr)
                self.assertEqual(self.recorded('launch'), [])
        self.doc['codex']['accounts'] = []
        self.reset_calls()
        for i, (kwargs, _) in enumerate(cases):
            self.codex('case' + str(i), **kwargs)
        result = self.run_cli()
        self.assertEqual(result.returncode, 1)
        for _, reason in cases:
            self.assertIn(reason, result.stderr)
        self.assertEqual(self.recorded('launch'), [])
        self.assertNotIn('SECRET', result.stderr)

    def test_invalid_only_registry_keeps_causes_alongside_register_required(self):
        self.doc['codex']['accounts'] = [{'id': 'x', 'home': 'relative'}, {}]
        result = self.run_cli()
        self.assertEqual(result.returncode, 1, result.stderr)
        for message in ('entry 1: invalid home', 'entry 2: invalid id', 'register-required'):
            self.assertIn(message, result.stderr)
        self.assertEqual(self.recorded('launch'), [])
        self.assertEqual(self.recorded('quota'), [])

    def test_stale_cache_cannot_select_on_refresh_failure_or_override_success(self):
        home = self.codex(failure='rpc')
        spec = importlib.util.spec_from_file_location('cache_test', SCRIPTS / 'codex-develop.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        cache = module._cache_path(self.config, home)
        cache.parent.mkdir()
        cache.write_text(json.dumps({'version': 2, 'identity': module._auth_identity(home),
                                    'fetched_at': self.now, 'windows': [{'minutes': 10080,
                                    'used_percent': 0, 'reset_at': self.now - 1}]}))
        result = self.run_cli()
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.recorded('launch'), [])
        (home / 'quota.json').write_text(json.dumps({'used': 85, 'reset': self.now + 86400}))
        result = self.run_cli()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('codex:work=5.00', result.stderr)

    def test_provider_maximum_ties_tickets_and_securestorage(self):
        from datetime import datetime, timezone
        codex_home = self.codex(used=40)
        for used, secure, cli in ((20, None, 'claude'), (60, '/explicit/secure', 'codex'),
                                  (40, '/explicit/secure', 'claude')):
            with self.subTest(used=used):
                self.reset_calls()
                expiry = datetime.fromtimestamp(self.now + 3600, timezone.utc).isoformat()
                self.claude(used=used, secure=secure, grants=[{'resets_left': 1, 'ends_at': expiry, 'paused': False}])
                result = self.run_cli('sbscllm')
                self.assertEqual(result.returncode, 0, result.stderr)
                launch, = self.recorded('launch')
                self.assertEqual(launch['cli'], cli)
                self.assertEqual(launch['argv'], ['--' + cli + '-default'])
                if cli == 'claude':
                    self.assertEqual(launch['secure'], secure)
                else:
                    self.assertEqual(launch['home'], str(codex_home))
                self.assertEqual(len(self.recorded('quota')), 1)

    def test_claude_remains_when_codex_absent_or_fails(self):
        self.claude()
        for registered in (False, True):
            self.reset_calls()
            if registered:
                self.codex(failure='rpc')
            result = self.run_cli('sbscllm')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.recorded('launch')[0]['cli'], 'claude')

    def test_unattended_table_no_codex_fetch_and_no_fallback(self):
        self.codex(used=0)
        self.claude(used=80)
        for value in (None, '', '  ', '0', ' 0 ', '1', ' true ', 'false'):
            self.reset_calls()
            if value is None:
                self.env.pop('DEV_WORKFLOW_UNATTENDED', None)
            else:
                self.env['DEV_WORKFLOW_UNATTENDED'] = value
            result = self.run_cli('sbscllm')
            unattended = value is not None and value.strip() not in ('', '0')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.recorded('launch')[0]['cli'], 'claude' if unattended else 'codex')
            self.assertEqual(len(self.recorded('quota')), 0 if unattended else 1)
        self.reset_calls()
        Path(self.env['USAGE_SNAPSHOT']).unlink()
        result = self.run_cli('sbscllm')
        self.assertEqual(result.returncode, 1)
        self.assertIn('unattended', result.stderr)
        self.assertEqual(self.recorded('quota'), [])
        self.assertEqual(self.recorded('launch'), [])

    def test_sbscllm_rejects_every_argument_before_probe(self):
        # A state file would be created by the probe if rejection happened too late.
        for arg in ('--resume', '--help', ''):
            result = self.run_cli('sbscllm', arg)
            self.assertEqual(result.returncode, 2)
            self.assertIn('cld', result.stderr)
            self.assertIn('cdx', result.stderr)
            self.assertFalse(Path(self.env['USAGE_PROBE_STATE']).exists())
        self.assertEqual(self.recorded('quota'), [])
        self.assertEqual(self.recorded('launch'), [])

    def test_settings_error_exits_two(self):
        self.codex()
        self.env['HEADROOM_7D_CAP_PCT'] = 'bad'
        result = self.run_cli()
        self.assertEqual(result.returncode, 2)
        self.assertIn('HEADROOM_7D_CAP_PCT', result.stderr)
        self.assertEqual(self.recorded('launch'), [])

    def test_scripts_override_and_direct_codex_ignores_default_args(self):
        scripts = self.root / 'override'
        scripts.mkdir()
        (scripts / 'subscription-launch.py').write_text('import sys\nprint(sys.argv[1:])\n')
        self.env['CLAUDE_HARNESS_SCRIPTS'] = str(scripts)
        result = self.run_cli('cdx', 'two words')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("['cdx', 'two words']", result.stdout)
        # README fallback, evaluated in an isolated shell with the CLI stub.
        self.env['CODEX_HOME'] = str(self.root / 'verified home')
        result = self.subprocess.run(['bash', '-c', 'CODEX_HOME="$CODEX_HOME" codex --resume "two words"'],
                                     env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        launch, = self.recorded('launch')
        self.assertEqual(launch['home'], self.env['CODEX_HOME'])
        self.assertEqual(launch['argv'], ['--resume', 'two words'])

    def test_readme_registration_path_migration_and_cld_compatibility(self):
        home = self.codex()
        # Register via the documented command rather than the fixture's registry helper.
        self.doc['codex']['accounts'] = []
        self.registry.write_text(json.dumps(self.doc))
        result = self.subprocess.run([str(SCRIPTS / 'accounts.sh'), 'codex', 'add',
                                     'work', '--home', str(home), '--label', 'Work'],
                                    env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.recorded('launch'), [])
        self.doc = json.loads(self.registry.read_text())
        self.env['PATH'] = str(PLUGIN / 'bin') + os.pathsep + self.env['PATH']
        result = self.subprocess.run(['bash', '-c', 'alias cdx=false; unalias cdx; cdx --resume "two words"'],
                                    env=self.env, text=True, capture_output=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.recorded('launch')[0]['home'], str(home))
        self.assertEqual(self.recorded('launch')[0]['argv'], ['--codex-default', '--resume', 'two words'])
        self.reset_calls()
        self.doc['codex']['accounts'][0]['enabled'] = False
        self.doc['accounts'] = [{'id': 'a', 'securestorage': None, 'enabled': False}]
        result = self.run_cli('sbscllm')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(self.recorded('launch'), [])
        result = self.run_cli('cld')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.recorded('launch')[0]['cli'], 'claude')
        self.assertIsNone(self.recorded('launch')[0]['secure'])
