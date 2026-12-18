"""Subscription launch tests: all state belongs to temporary homes; CLIs are stubs."""
import contextlib
import io
from hashlib import sha256
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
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
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM='1',
                        GIT_ALLOW_PROTOCOL='file', GIT_TERMINAL_PROMPT='0')
        self.repo = self.root / 'comparison'
        self.git('init', '-q', '-b', 'main', str(self.repo), cwd=self.root)
        self.git('remote', 'add', 'origin', str(self.repo))
        self.procedures = self.repo / 'plugins/dev-workflow'
        self.skill = Path('skills/develop/SKILL.md')
        (self.procedures / self.skill).parent.mkdir(parents=True)
        (self.procedures / self.skill).write_text('old procedure')
        self.commit_procedures()
        (self.procedures / self.skill).write_text('main procedure')
        self.commit_procedures()
        self.env['CLAUDE_HARNESS_DEV_DIR'] = str(self.repo)
        stub = '''import json, os, sys
from pathlib import Path
cli = Path(sys.argv[0]).name
args = sys.argv[1:]
kind = ('quota' if args[:1] == ['app-server'] else 'version' if args == ['--version']
        else 'inventory' if args == ['plugin', 'list', '--json'] else 'launch')
with open(os.environ['CALLS'], 'a') as out:
    out.write(json.dumps({'kind': kind, 'cli': cli, 'argv': args,
        'home': os.environ.get('CODEX_HOME'), 'secure': os.environ.get('CLAUDE_SECURESTORAGE_CONFIG_DIR'),
        'config': os.environ.get('CLAUDE_CONFIG_DIR')}) + '\\n')
if kind == 'inventory':
    slow = Path(os.environ['CODEX_HOME']) / 'slow-inventory'
    if slow.exists() and int(slow.read_text()) > 0:
        slow.write_text(str(int(slow.read_text()) - 1))
        import time
        time.sleep(30)
    print((Path(os.environ['CODEX_HOME']) / 'plugin-list.json').read_text())
elif kind == 'quota':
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

    def git(self, *args, cwd=None):
        return subprocess.check_output(['git', *args], cwd=cwd or self.repo, env=self.env,
                                       text=True, stderr=subprocess.PIPE).strip()

    def commit_procedures(self, cwd=None):
        self.git('add', 'plugins', cwd=cwd)
        self.git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                 'commit', '-qm', 'fixture', cwd=cwd)

    def cache(self, home):
        return home / 'plugins/cache/oratta-claude-harness/dev-workflow/local'

    def install(self, home, source):
        cache = self.cache(home)
        shutil.copytree(source / 'plugins/dev-workflow', cache, dirs_exist_ok=True)
        (home / 'plugin-list.json').write_text(json.dumps({'installed': [{
            'pluginId': 'dev-workflow@oratta-claude-harness', 'version': 'local',
            'installed': True, 'enabled': True,
            'marketplaceSource': {'sourceType': 'local', 'source': str(source)},
        }]}))
        return cache

    def preview(self, home):
        worktree = self.root / 'preview-worktree'
        self.git('worktree', 'add', '-q', '--detach', str(worktree))
        (worktree / 'plugins/dev-workflow' / self.skill).write_text('preview procedure')
        self.commit_procedures(worktree)
        cache = self.install(home, worktree)
        subprocess.run([sys.executable, '-B', str(SCRIPTS / 'develop-procedure-freshness.py'),
                        'mark-preview', '--loaded-plugin-root', str(cache),
                        '--preview-worktree', str(worktree),
                        '--record', 'https://github.com/example/harness/issues/1'],
                       env=self.env, capture_output=True, check=True)
        directory = Path(self.git('rev-parse', '--absolute-git-dir', cwd=worktree))
        key = sha256(b'https://github.com/example/harness/issues/1').hexdigest()
        return worktree, directory / 'develop-procedure-previews' / f'{key}.json'

    def codex(self, sid='work', used=40, five=10, enabled=True, **extra):
        import base64
        home = self.root / (sid + ' home')
        home.mkdir(exist_ok=True)
        token = base64.urlsafe_b64encode(json.dumps({'email': 'stub@example.invalid'}).encode()).decode().rstrip('=')
        (home / 'auth.json').write_text(json.dumps({'tokens': {'id_token': 'x.' + token + '.x', 'account_id': 'fake'}}))
        (home / 'quota.json').write_text(json.dumps({'used': used, 'five': five, 'reset': self.now + 86400, **extra}))
        self.doc['codex']['accounts'].append({'id': sid, 'home': str(home), 'enabled': enabled})
        self.install(home, self.repo)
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

    def run_with_short_probe_timeout(self):
        """Run cdx in-process so that the 90 second probe timeout can be shortened."""
        spec = importlib.util.spec_from_file_location('subscription_launch',
                                                      SCRIPTS / 'subscription-launch.py')
        launcher = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(launcher)
        codex_module = launcher.headroom._codex_module()
        codex_module.USAGE_PROBE_TIMEOUT = 3
        self.registry.write_text(json.dumps(self.doc))
        stderr = io.StringIO()
        env = dict(self.env, EPIC_CODEX_PREFLIGHT='1')
        with patch.dict(os.environ, env, clear=True), contextlib.redirect_stderr(stderr), \
                patch.object(launcher.headroom, '_codex_module', return_value=codex_module):
            status = launcher.main(['cdx'])
        return status, stderr.getvalue()

    def test_plugin_list_timeout_is_retried_once(self):
        home = self.codex()
        (home / 'slow-inventory').write_text('1')
        status, stderr = self.run_with_short_probe_timeout()
        self.assertEqual(status, 0, stderr)
        self.assertIn('selected=codex:work', stderr)
        self.assertEqual(len(self.recorded('inventory')), 2)

    def test_repeated_plugin_list_timeout_has_its_own_reason(self):
        home = self.codex()
        (home / 'slow-inventory').write_text('2')
        status, stderr = self.run_with_short_probe_timeout()
        self.assertEqual(status, 1, stderr)
        self.assertIn('codex:work=procedure-list-timeout', stderr)
        self.assertNotIn('procedure-unavailable', stderr)
        self.assertEqual(len(self.recorded('inventory')), 2)

    def test_epic_selection_records_the_checked_cache_before_exec(self):
        home = self.codex()
        output = self.root / 'selection.json'
        self.env['EPIC_CODEX_SELECTION'] = str(output)
        result = self.run_cli()
        self.assertEqual(result.returncode, 0, result.stderr)
        selected = json.loads(output.read_text())
        self.assertEqual(selected['account'], 'work')
        self.assertEqual(selected['home'], str(home))
        self.assertEqual(selected['plugin_root'], str(self.cache(home)))
        self.assertRegex(selected['fingerprint'], r'^sha256:[0-9a-f]{64}$')
        self.assertEqual(self.recorded('launch')[0]['home'], str(home))

    def test_epic_selection_write_failure_stops_launch(self):
        self.codex()
        self.env['EPIC_CODEX_SELECTION'] = str(self.root / 'absent' / 'selection.json')
        result = self.run_cli()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.recorded('launch'), [])

    def test_epic_relaunch_registry_pins_home_and_preserves_off(self):
        saved = self.codex('saved', used=70)
        better = self.codex('better', used=1)
        restricted = self.root / 'registered-child.json'
        for enabled in (True, False):
            self.doc['codex']['enabled'] = enabled
            self.registry.write_text(json.dumps(self.doc))
            create = subprocess.run(
                [sys.executable, '-B', str(SCRIPTS / 'subscription-launch.py'),
                 'epic-registry', 'saved', str(saved), str(restricted)],
                env=self.env, text=True, capture_output=True)
            self.assertEqual(create.returncode, 0, create.stderr)
            self.reset_calls()
            env = dict(self.env, CLAUDE_ACCOUNTS_FILE=str(restricted), EPIC_CODEX_PREFLIGHT='1')
            verify = subprocess.run([str(PLUGIN / 'bin/cdx')], env=env, capture_output=True)
            self.assertEqual(verify.returncode, 0 if enabled else 1, verify.stderr)
            self.assertEqual(self.recorded('launch'), [])
            result = subprocess.run([str(PLUGIN / 'bin/cdx')], env=dict(env, EPIC_CODEX_PREFLIGHT=''),
                                    capture_output=True)
            self.assertEqual(result.returncode, 0 if enabled else 1, result.stderr)
            self.assertEqual([entry['home'] for entry in self.recorded('launch')],
                             [str(saved)] if enabled else [])
            self.assertNotIn(str(better), [entry['home'] for entry in self.recorded('quota')])

    def test_old_or_unknown_maximum_is_excluded_for_both_modes(self):
        old = self.codex('old', used=1)
        unknown = self.codex('unknown', used=2)
        main = self.codex('main', used=50)
        (self.cache(old) / self.skill).write_text('old procedure')
        (self.cache(unknown) / self.skill).write_text('unknown procedure')
        for mode in ('cdx', 'sbscllm'):
            with self.subTest(mode=mode):
                self.reset_calls()
                result = self.run_cli(mode)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('codex:old=procedure-old', result.stderr)
                self.assertIn('codex:unknown=procedure-unknown', result.stderr)
                self.assertEqual(self.recorded('launch')[0]['home'], str(main))

    def assert_no_candidate(self, reason):
        self.reset_calls()
        result = self.run_cli()
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn(reason, result.stderr)
        self.assertEqual(self.recorded('launch'), [])

    def test_valid_preview_selects_only_the_registered_temporary_home(self):
        ordinary = self.codex('ordinary', used=0)
        preview = self.codex('preview', used=25)
        self.env['CODEX_HOME'] = str(ordinary)
        self.doc['codex']['accounts'].pop(0)
        self.preview(preview)
        for mode in ('cdx', 'sbscllm'):
            with self.subTest(mode=mode):
                self.reset_calls()
                result = self.run_cli(mode)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.recorded('launch')[0]['home'], str(preview))
                self.assertEqual([r['home'] for r in self.recorded('inventory')], [str(preview)])

    def test_preview_discovery_isolates_broken_marks_and_checks_key(self):
        home = self.codex()
        _, mark = self.preview(home)
        legacy = mark.parent.parent / 'develop-procedure-preview.json'
        original = mark.read_text()
        legacy.write_text(original)
        mark.write_text('{broken')
        wrong_key = mark.with_name('0' * 64 + '.json')
        wrong_key.write_text(original)
        self.assert_no_candidate('procedure-unknown')
        mark.unlink()
        self.assertEqual(self.run_cli().returncode, 0)
        legacy.unlink()
        valid = json.loads(original)
        valid['record_url'] = 'https://github.com/example/harness/issues/2'
        second = mark.with_name(sha256(valid['record_url'].encode()).hexdigest() + '.json')
        second.write_text(json.dumps(valid))
        mark.write_text('{broken')
        self.assertEqual(self.run_cli().returncode, 0)

    def test_broken_preview_rejected_but_fetched_main_still_passes(self):
        home = self.codex()
        worktree, mark = self.preview(home)
        original = json.loads(mark.read_text())
        for field in original:
            with self.subTest(field=field):
                mark.write_text(json.dumps({**original, field: 'broken'}))
                self.assert_no_candidate('procedure-unknown')
        mark.write_text(json.dumps(original))
        (self.cache(home) / self.skill).write_text('changed cache')
        self.assert_no_candidate('procedure-unknown')
        self.install(home, worktree)
        other = self.codex('other')
        self.doc['codex']['accounts'].pop(0)
        self.install(other, worktree)
        self.assert_no_candidate('procedure-unknown')
        self.doc['codex']['accounts'][0]['home'] = str(home)
        self.git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                 'commit', '-qm', 'new HEAD', '--allow-empty', cwd=worktree)
        self.assert_no_candidate('procedure-unknown')
        shutil.copyfile(self.procedures / self.skill, self.cache(home) / self.skill)
        result = self.run_cli()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_fetch_failure_and_shallow_history_do_not_launch(self):
        home = self.codex()
        self.preview(home)
        self.git('remote', 'set-url', 'origin', str(self.root / 'missing'))
        self.assert_no_candidate('procedure-comparison-unavailable')
        shallow = self.root / 'shallow'
        self.git('clone', '-q', '--depth', '1', self.repo.as_uri(), str(shallow))
        self.env['CLAUDE_HARNESS_DEV_DIR'] = str(shallow)
        (self.cache(home) / self.skill).write_text('old procedure')
        self.assert_no_candidate('procedure-history-incomplete')

    def test_uninstalled_and_unusable_cache_are_excluded(self):
        home = self.codex()
        (home / 'plugin-list.json').write_text('{"installed":[]}')
        self.assert_no_candidate('procedure-unavailable')
        self.install(home, self.repo)
        (self.cache(home) / self.skill).unlink()
        self.assert_no_candidate('procedure-unavailable')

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


if __name__ == '__main__':
    unittest.main()
