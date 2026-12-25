"""Temporary homes only; no private instruction bodies are fixtures."""
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT/'scripts/codex-shared-instructions.py'


class Shared(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.env = dict(os.environ, HOME=str(self.root), CODEX_HOME=str(self.root/'current'),
                        CLAUDE_CONFIG_DIR=str(self.root/'.claude'),
                        # sync.sh of this checkout is outside any installed location.
                        HARNESS_SYNC_ALLOW_OUTSIDE='1')
        # sync.sh also checks marketplace updates. Keep that independent path
        # deterministic and never call the host Codex from temporary-home tests.
        binary = self.root/'bin'; binary.mkdir()
        codex = binary/'codex'
        codex.write_text("#!/bin/sh\n"
                         "if [ \"$*\" = 'plugin marketplace list --json' ]; then\n"
                         "  printf '%s\\n' '{\"marketplaces\":[]}'\n"
                         "else\n  exit 99\nfi\n")
        codex.chmod(0o755)
        self.env['PATH'] = str(binary)+os.pathsep+self.env['PATH']
        spec = importlib.util.spec_from_file_location('shared', SCRIPT)
        self.m = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.m)

    def cli(self, *args, ok=True, script=SCRIPT):
        p = subprocess.run([sys.executable, '-B', str(script), *map(str, args)],
                           env=self.env, capture_output=True, text=True)
        self.assertEqual(p.returncode == 0, ok, p.stdout+p.stderr)
        return p

    def sync(self, *args, ok=True):
        p = subprocess.run(['sh', str(ROOT/'scripts/sync.sh'), '--no-pull', *map(str,args)],
                           env=self.env, capture_output=True, text=True)
        self.assertEqual(p.returncode == 0, ok, p.stdout+p.stderr)
        return p

    def test_generation(self):
        self.cli('check')
        data = self.m.generate(ROOT)
        rules = sorted((ROOT/'rules').glob('*.md'))
        positions = []
        for rule in rules:
            if rule.name == 'README.md':
                continue
            self.assertIn(rule.read_bytes(), data)
            positions.append(data.index(('## rules/'+rule.name+'\n').encode()))
        self.assertEqual(positions, sorted(positions))
        self.assertNotIn(b'## rules/README.md', data)
        self.assertIn((ROOT/'AGENTS.md').read_bytes(), data)
        self.assertIn('harness 配布元リポジトリを変更するときだけ'.encode(), data)
        copy = self.root/'repo'
        for sub in ('rules','generated','scripts'):
            shutil.copytree(ROOT/sub, copy/sub)
        shutil.copy(ROOT/'AGENTS.md', copy/'AGENTS.md')
        with (copy/'rules/communication-style.md').open('a') as f:
            f.write('\n鮮度の検査\n')
        tool = copy/'scripts/codex-shared-instructions.py'
        self.cli('check', script=tool, ok=False)
        self.cli('generate', script=tool)
        self.cli('check', script=tool)

    def test_sync(self):
        home = self.root/'.codex'; home.mkdir()
        old = '既存の指示\r\n二行\n三行\n四行\n五行\n六行\n七行'.encode()
        (home/'AGENTS.md').write_bytes(old)
        config = '# keep comment\nmodel="fixture"\nproject_doc_max_bytes=262144\n[profiles.small]\nproject_doc_max_bytes=4\n[mcp_servers.external]\ncommand="keep"\n'
        (home/'config.toml').write_text(config)
        self.sync()
        self.assertEqual((home/'AGENTS.md').read_bytes(), old)
        other = self.root/'registered'; other.mkdir()
        alias = self.root/'alias'; alias.symlink_to(other, target_is_directory=True)
        args = ('--codex','--account-home',f'a={other}','--account-home',f'b={alias}')
        self.sync(*args)
        snapshots = {}
        for h in (home, self.root/'current', other):
            data = (h/'AGENTS.md').read_bytes()
            self.assertTrue(data.startswith(self.m.BEGIN))
            snapshots[h] = (data, (h/'config.toml').read_bytes())
        self.assertTrue(snapshots[home][0].endswith(old))
        parsed = tomllib.loads((home/'config.toml').read_text())
        self.assertEqual(parsed['project_doc_max_bytes'],262144)
        self.assertEqual(parsed['profiles']['small']['project_doc_max_bytes'],131072)
        self.assertEqual(parsed['mcp_servers']['external']['command'],'keep')
        self.assertIn('# keep comment', (home/'config.toml').read_text())
        self.sync(*args)
        for h, expected in snapshots.items():
            self.assertEqual(((h/'AGENTS.md').read_bytes(),(h/'config.toml').read_bytes()),expected)
        table = self.root/'table.json';table.write_text(json.dumps({'a':str(other)}))
        self.sync('--codex','--account-home-file',table)

    def test_accounts(self):
        home = self.root/'registered';home.mkdir()
        table = self.root/'table.json'
        table.write_text(json.dumps({'a':str(home)}))
        invalid = [('--account-home','no-equals'),('--account-home','a=relative'),
                   ('--account-home',f'a={self.root}/absent'),
                   ('--account-home',f'a={home}','--account-home',f'a={home}'),
                   ('--account-home',f'a={home}','--account-home-file',table)]
        for args in invalid:
            self.sync('--codex',*args,ok=False)
        for raw in ('[]','{"a":{}}','{"a":0}','{"": "x"}',
                    '{"a":"'+str(home)+'","a":"'+str(home)+'"}'):
            table.write_text(raw)
            self.sync('--codex','--account-home-file',table,ok=False)

    def test_account_home_with_empty_file(self):
        # An empty --account-home-file value means no file, so it is not a combined-use error.
        home = self.root/'registered';home.mkdir()
        self.sync('--codex','--account-home',f'a={home}','--account-home-file','')
        self.assertTrue((home/'AGENTS.md').is_file())
        table = self.root/'table.json';table.write_text(json.dumps({'b':str(home)}))
        self.sync('--codex','--account-home',f'a={home}','--account-home-file',table,ok=False)

    def test_unsafe(self):
        home = self.root/'.codex';home.mkdir()
        begin,end = self.m.BEGIN,self.m.END
        for data in (begin, end, end+begin, begin+begin+end, begin+end+end):
            (home/'AGENTS.md').write_bytes(data)
            self.sync('--codex',ok=False)
            self.assertEqual((home/'AGENTS.md').read_bytes(),data)
            self.assertFalse((home/'config.toml').exists())
        (home/'AGENTS.md').write_bytes(b'old')
        (home/'AGENTS.override.md').write_text('override')
        self.sync('--codex',ok=False)
        self.assertEqual((home/'AGENTS.md').read_bytes(),b'old')
        (home/'AGENTS.override.md').unlink()
        target = self.root/'target';target.write_bytes(b'outside')
        for name in ('AGENTS.md','config.toml'):
            (home/name).unlink(missing_ok=True)
            (home/name).symlink_to(target)
            self.sync('--codex',ok=False)
            self.assertEqual(target.read_bytes(),b'outside')
            (home/name).unlink()
        (home/'config.toml').write_text('invalid toml')
        self.sync('--codex',ok=False)
        self.assertFalse((home/'AGENTS.md').exists())

    def test_overlays(self):
        claude = self.root/'.claude';claude.mkdir()
        for name in ('a','b','forbidden'):
            d = claude/'plugins/marketplaces'/name
            (d/'rules').mkdir(parents=True)
            (d/'.harness-overlay').write_text(name+'\n')
            (d/'rules/private.md').write_text('PRIVATE-'+name)
            (d/'rules/README.md').write_text('README-SECRET')
        memory = claude/'projects/fixture/memory';memory.mkdir(parents=True)
        (memory/'MEMORY.md').write_text('AUTO-MEMORY-SECRET')
        allow = claude/'harness-overlays';allow.write_text('b\na\n')
        self.sync('--codex')
        home = self.root/'.codex/AGENTS.md'
        before = home.read_bytes()
        for forbidden in (b'PRIVATE-forbidden',b'README-SECRET',b'AUTO-MEMORY-SECRET'):
            self.assertNotIn(forbidden,before)
        self.assertLess(before.index(b'PRIVATE-a'),before.index(b'PRIVATE-b'))
        allow.write_text('a\nb\n');self.sync('--codex')
        self.assertEqual(home.read_bytes(),before)
        allow.write_text('b\n');self.sync('--codex')
        self.assertNotIn(b'PRIVATE-a',home.read_bytes())
        self.assertNotIn(b'PRIVATE-',(ROOT/'generated/codex/AGENTS.md').read_bytes())

    def test_capacity(self):
        self.cli('capacity','--fixture')
        manifest = json.loads((ROOT/'tests/fixtures/codex-shared-instructions/manifest.json').read_text())
        for entry in manifest['inputs']:
            data = self.m.dummy(entry)
            self.assertEqual(len(data),entry['bytes'])
            self.assertEqual(data,self.m.dummy(entry))
            self.assertIn(b'END-FIXTURE',data)
            data.decode('utf-8')
        self.cli('capacity','--cwd',self.root/'missing','--home',self.root,ok=False)
        self.sync('--codex')
        repo = self.root/'repo';repo.mkdir()
        (repo/'.git').mkdir()
        (repo/'AGENTS.md').write_text('日本語')
        (repo/'CLAUDE.md').write_text('DO-NOT-COUNT'*100)
        child = repo/'ponta';child.mkdir()
        (child/'AGENTS.override.md').write_text('末尾')
        (child/'AGENTS.md').write_text('DO-NOT-COUNT')
        home = self.root/'.codex'
        selected = self.m.discover(repo,child)
        self.assertEqual(selected,[repo/'AGENTS.md',child/'AGENTS.override.md'])
        total = len((home/'AGENTS.md').read_bytes())+len('日本語末尾'.encode())
        self.cli('capacity','--cwd',child,'--home',home,'--limit',total)
        self.cli('capacity','--cwd',child,'--home',home,'--limit',total-1,ok=False)

    def capacity_home(self):
        home = self.root/'.codex'; home.mkdir()
        (home/'AGENTS.md').write_bytes(b'home\n')
        (home/'config.toml').write_text('project_doc_max_bytes=131072\n')
        (home/'small.config.toml').write_text('project_doc_max_bytes=4096\n')
        repo = self.root/'repo'; repo.mkdir()
        (repo/'AGENTS.md').write_bytes(b'x'*9000)
        return home, repo

    def test_profile_rejected(self):
        home, repo = self.capacity_home()
        base = ('capacity', '--cwd', repo, '--home', home)
        self.assertEqual(json.loads(self.cli(*base).stdout)['bytes'], 9005)
        for profile in ('small', 'nosuch', ''):
            for extra in ((), ('--limit', '131072'), ('--fixture',)):
                with self.subTest(profile=profile, extra=extra):
                    result = self.cli(*base, '--profile', profile, *extra, ok=False)
                    self.assertIn('--profile', result.stderr)
                    self.assertIn('unsupported', result.stderr)
        (home/'config.toml').write_text('project_doc_max_bytes=9005\n')
        self.cli(*base)
        (home/'config.toml').write_text('project_doc_max_bytes=9004\n')
        self.cli(*base, ok=False)

    def test_capacity_documented_default_home(self):
        home, repo = self.capacity_home()
        (home/'config.toml').write_text('project_doc_max_bytes=4096\n')
        # Selecting cwd as the home would incorrectly pass under the default limit.
        for value in (None, ''):
            with self.subTest(codex_home=value):
                if value is None:
                    self.env.pop('CODEX_HOME', None)
                else:
                    self.env['CODEX_HOME'] = value
                command = ('exec "$1" -B "$2" capacity --cwd "$3" '
                           '--home "${CODEX_HOME:-$HOME/.codex}"')
                p = subprocess.run(['sh', '-c', command, 'capacity', sys.executable,
                                    str(SCRIPT), str(repo)], cwd=repo, env=self.env,
                                   capture_output=True, text=True)
                self.assertNotEqual(p.returncode, 0, p.stdout+p.stderr)
                result = json.loads(p.stdout)
                self.assertEqual((result['bytes'], result['limit']), (9005, 4096))
                self.assertIn('capacity exceeded', p.stderr)
        self.assertIn('--home "${CODEX_HOME:-$HOME/.codex}"',
                      (ROOT/'docs/codex-shared-instructions.md').read_text())

    def test_empty_claude_config_dir(self):
        claude = self.root/'.claude'
        overlay = claude/'plugins/marketplaces/personal'
        (overlay/'rules').mkdir(parents=True)
        (overlay/'.harness-overlay').write_text('personal\n')
        (overlay/'rules/private.md').write_text('ALLOWED-PERSONAL-RULE')
        (claude/'harness-overlays').write_text('personal\n')
        self.env.pop('CLAUDE_CONFIG_DIR')
        self.cli('sync', '--codex')
        expected = (self.root/'.codex/AGENTS.md').read_bytes()
        self.assertIn(b'ALLOWED-PERSONAL-RULE', expected)
        self.env['CLAUDE_CONFIG_DIR'] = ''
        self.cli('sync', '--codex')
        self.assertEqual((self.root/'.codex/AGENTS.md').read_bytes(), expected)

    def test_generated_markers_rejected(self):
        copy = self.root/'copy'
        for sub in ('rules', 'scripts'):
            shutil.copytree(ROOT/sub, copy/sub)
        shutil.copy(ROOT/'AGENTS.md', copy/'AGENTS.md')
        tool = copy/'scripts/codex-shared-instructions.py'
        claude = self.root/'.claude'
        overlay = claude/'plugins/marketplaces/personal'
        (overlay/'rules').mkdir(parents=True)
        (overlay/'.harness-overlay').write_text('personal\n')
        (claude/'harness-overlays').write_text('personal\n')
        for source in (copy/'rules/injected.md', overlay/'rules/injected.md'):
            for marker in (self.m.BEGIN, self.m.END):
                for existing in (False, True):
                    with self.subTest(source=source, marker=marker, existing=existing):
                        home = self.root/'.codex'
                        targets = (home, self.root/'current')
                        for target in targets:
                            if target.exists():
                                shutil.rmtree(target)
                        home.mkdir()
                        if existing:
                            self.cli('sync', '--codex', script=tool)
                        before = {p: p.read_bytes() for target in targets
                                  if target.exists() for p in target.iterdir()}
                        source.write_bytes(b'rule\n'+marker)
                        result = self.cli('sync', '--codex', script=tool, ok=False)
                        self.assertIn('markers', result.stderr)
                        self.assertEqual({p: p.read_bytes() for target in targets
                                          if target.exists() for p in target.iterdir()}, before)
                        source.unlink()

    def test_atomic_sync_failures(self):
        home = self.root/'.codex'; home.mkdir()
        real_fdopen, real_replace = os.fdopen, os.replace
        for target in ('AGENTS.md', 'config.toml'):
            for failure in ('write', 'replace', None):
                with self.subTest(target=target, failure=failure):
                    for name, data, mode in (('AGENTS.md', b'outside instructions', 0o640),
                                             ('config.toml', b'model="keep"\n', 0o600)):
                        (home/name).write_bytes(data)
                        (home/name).chmod(mode)
                    before = {p.name: (p.read_bytes(), p.stat().st_mode & 0o777)
                              for p in home.iterdir()}
                    count = 0
                    def fdopen(*a, **kw):
                        nonlocal count
                        stream = real_fdopen(*a, **kw)
                        count += 1
                        if failure == 'write' and count == (1 if target == 'AGENTS.md' else 2):
                            real_write = stream.write
                            def fail(data):
                                real_write(data[:3])
                                raise OSError('injected partial write')
                            stream.write = fail
                        return stream
                    def replace(src, dst):
                        if failure == 'replace' and Path(dst).name == target:
                            raise OSError('injected replace failure')
                        return real_replace(src, dst)
                    with mock.patch.dict(os.environ, self.env, clear=True), \
                            mock.patch.object(self.m.os, 'fdopen', side_effect=fdopen), \
                            mock.patch.object(self.m.os, 'replace', side_effect=replace), \
                            mock.patch.object(sys, 'argv', [str(SCRIPT), 'sync', '--codex']), \
                            mock.patch('sys.stderr', new_callable=io.StringIO) as stderr, \
                            mock.patch('sys.stdout', new_callable=io.StringIO):
                        self.assertEqual(self.m.main(), 1 if failure else 0)
                        if failure:
                            self.assertIn('injected', stderr.getvalue())
                    self.assertEqual(sorted(p.name for p in home.iterdir()), sorted(before))
                    if failure:
                        self.assertEqual((home/target).read_bytes(), before[target][0])
                    for name in before:
                        self.assertEqual((home/name).stat().st_mode & 0o777, before[name][1])

    def test_account_options_require_codex(self):
        home = self.root/'registered'; home.mkdir()
        table = self.root/'homes.json'; table.write_text(json.dumps({'a': str(home)}))
        calls = self.root/'calls'
        codex_script = (self.root/'bin/codex').read_text()
        for name in ('git', 'codex'):
            binary = self.root/'bin'/name
            binary.write_text('#!/bin/sh\necho called >> "'+str(calls)+'"\nexit 99\n')
            binary.chmod(0o755)
        for option, value in (('--account-home', f'a={home}'), ('--account-home-file', table)):
            # No --no-pull: even git must not be called before rejecting options.
            result = subprocess.run(['sh', str(ROOT/'scripts/sync.sh'), option, str(value)],
                                    env=self.env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('--codex', result.stderr)
            self.assertFalse(calls.exists())
            self.assertFalse((self.root/'.claude').exists())
            self.assertEqual(list(home.iterdir()), [])
        (self.root/'bin/codex').write_text(codex_script)
        (self.root/'bin/git').unlink()
        for option, value in (('--account-home', f'a={home}'), ('--account-home-file', table)):
            self.sync(option, value, '--codex')
            self.assertTrue((home/'AGENTS.md').read_bytes().startswith(self.m.BEGIN))

    # --- regression guards added for #1889 (tests only; no behaviour change) ---

    def test_fixed_capacity_breakdown_and_resident_inputs(self):
        manifest = json.loads((ROOT/'tests/fixtures/codex-shared-instructions/manifest.json').read_text())
        inputs = manifest['inputs']
        self.assertEqual({(e['source'], e['path']) for e in inputs},
                         {('personal-rules', 'rules/harness-dev.md'), ('personal-rules', 'rules/machines.md'),
                          ('home', 'AGENTS.md'), ('flatmate', 'CLAUDE.md'),
                          ('flatmate', 'workspace/ponta/CLAUDE.md')})
        expected = len(self.m.generate(ROOT))
        for e in inputs:
            expected += e['bytes']
            if e['source'] == 'personal-rules':
                expected += len(f"## overlay/claude-harness-oratta/{e['path']}\n\n".encode()) + 2
        p = self.cli('capacity', '--fixture')
        result = json.loads(p.stdout)
        self.assertEqual(result['bytes'], expected)
        self.assertEqual(result['limit'], self.m.MINIMUM)
        self.assertLessEqual(expected, self.m.MINIMUM)
        self.cli('capacity', '--fixture', '--limit', expected)
        self.cli('capacity', '--fixture', '--limit', expected-1, ok=False)

    def local_capacity(self, config):
        home, repo = self.capacity_home()
        (home/'config.toml').write_text(config)
        (repo/'AGENTS.md').write_bytes(b'y'*10)
        return home, repo

    def test_local_capacity_config_fallback_and_missing(self):
        home, repo = self.local_capacity('project_doc_max_bytes=15\n')
        result = json.loads(self.cli('capacity', '--cwd', repo, '--home', home).stdout)
        self.assertEqual((result['bytes'], result['limit']), (15, 15))
        self.assertIn('not session reading evidence', result['kind'])
        self.assertEqual(result['files'], [str(repo/'AGENTS.md')])
        (home/'config.toml').write_text('project_doc_max_bytes=14\n')
        self.cli('capacity', '--cwd', repo, '--home', home, ok=False)
        self.cli('capacity', '--cwd', repo, '--home', home, '--limit', 15)
        # With no limit in the config the Codex default (32768) applies.
        (home/'config.toml').write_text('model="x"\n')
        self.assertEqual(json.loads(self.cli('capacity', '--cwd', repo, '--home', home).stdout)['limit'], 32768)
        # fallback filenames are honoured and must be simple names.
        (home/'config.toml').write_text('project_doc_fallback_filenames=["CLAUDE.md"]\n')
        (repo/'AGENTS.md').unlink()
        (repo/'CLAUDE.md').write_bytes(b'f'*7)
        result = json.loads(self.cli('capacity', '--cwd', repo, '--home', home).stdout)
        self.assertEqual(result['files'], [str(repo/'CLAUDE.md')])
        (self.root/'x.md').write_bytes(b'z')  # a real file the bad name points at
        (home/'config.toml').write_text('project_doc_fallback_filenames=["../x.md"]\n')
        result = self.cli('capacity', '--cwd', repo, '--home', home, ok=False)
        self.assertIn('simple filenames', result.stderr)
        # Missing real inputs are refused, not measured as zero.
        (home/'config.toml').write_text('')
        (repo/'CLAUDE.md').unlink()
        result = self.cli('capacity', '--cwd', repo, '--home', home, ok=False)
        self.assertIn('実物不在', result.stderr)
        (repo/'AGENTS.md').write_bytes(b'y'*10)
        (home/'AGENTS.md').unlink()
        result = self.cli('capacity', '--cwd', repo, '--home', home, ok=False)
        self.assertIn('実物不在', result.stderr)

    def test_capacity_config_values_preserved_and_unsafe_rejected(self):
        edit = self.m.capacity_config
        minimum = self.m.MINIMUM
        fresh = edit(b'').decode()
        self.assertEqual(tomllib.loads(fresh)['project_doc_max_bytes'], minimum)
        self.assertEqual(tomllib.loads(edit(b'model="x"\n').decode())['project_doc_max_bytes'], minimum)
        small = edit(b'# keep\nproject_doc_max_bytes = 4096 # note\n[profiles.p]\nproject_doc_max_bytes=1\n').decode()
        parsed = tomllib.loads(small)
        self.assertEqual((parsed['project_doc_max_bytes'], parsed['profiles']['p']['project_doc_max_bytes']),
                         (minimum, minimum))
        self.assertIn('# keep', small)
        for same in (b'project_doc_max_bytes=%d\n' % minimum, b'project_doc_max_bytes=262144\n'):
            self.assertEqual(edit(same), same)
        for unsafe in (b'project_doc_max_bytes = "big"\n', b'project_doc_max_bytes = 1.5e5\n',
                       b'project_doc_max_bytes = true\n',
                       b'profiles = {p = {project_doc_max_bytes = 4}}\n', b'not = toml = at all\n',
                       b's = """\nproject_doc_max_bytes = 5\n"""\n'):
            with self.subTest(unsafe=unsafe):
                with self.assertRaises(ValueError):
                    edit(unsafe)

    def test_home_refusal_names_target_and_leaves_other_homes_untouched(self):
        good = self.root/'good'; good.mkdir()
        bad = self.root/'bad'; bad.mkdir()
        (bad/'AGENTS.override.md').write_text('override')
        result = self.sync('--codex', '--account-home', f'a={good}', '--account-home', f'b={bad}', ok=False)
        self.assertIn(str(bad.resolve()), result.stderr)
        self.assertIn('override', result.stderr)
        for home in (good, bad, self.root/'.codex', self.root/'current'):
            self.assertFalse((home/'AGENTS.md').exists(), home)
            self.assertFalse((home/'config.toml').exists(), home)

    def test_distribution_dedups_real_homes_and_precheck_precedes_pull(self):
        other = self.root/'registered'; other.mkdir()
        alias = self.root/'alias'; alias.symlink_to(other, target_is_directory=True)
        (self.root/'.codex').symlink_to(self.root/'current', target_is_directory=True)
        (self.root/'current').mkdir()
        for order in (('--codex', '--no-pull'), ('--no-pull', '--codex')):
            result = subprocess.run(['sh', str(ROOT/'scripts/sync.sh'), *order,
                                     '--account-home', f'a={other}', '--account-home', f'b={alias}'],
                                    env=self.env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            lines = [l for l in result.stdout.splitlines() if l.startswith('[codex-sync]')]
            self.assertEqual(sorted(lines), sorted({f'[codex-sync] {self.root/"current"}',
                                                    f'[codex-sync] {other}'}))
        # Without --no-pull, a failing pre-check must stop before git or codex is ever called.
        calls = self.root/'calls'
        for name in ('git', 'codex'):
            stub = self.root/'bin'/name
            stub.write_text('#!/bin/sh\necho called >> "'+str(calls)+'"\nexit 99\n'); stub.chmod(0o755)
        result = subprocess.run(['sh', str(ROOT/'scripts/sync.sh'), '--codex', '--account-home', 'a=relative'],
                                env=self.env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(calls.exists())

    def test_overlay_marker_name_allowlist_and_destination_checks(self):
        claude = self.root/'.claude'
        def make(name, label, rule=True):
            d = claude/'plugins/marketplaces'/name
            (d/'rules').mkdir(parents=True)
            if label is not None:
                (d/'.harness-overlay').write_text(label)
            if rule:
                (d/'rules/r.md').write_text(name)
        make('ok', 'ok-label\n')
        make('dup', 'ok-label\n')          # names are sorted, so 'dup' wins and 'ok' (same label) is skipped
        make('nomark', None)
        make('badlabel', 'Bad Label\n')
        make('emptymark', '')
        make('a/slash', 'slash-label\n')  # a real nested directory
        make('collide-link', 'link-label\n')
        make('collide-file', 'file-label\n')
        make('not-listed', 'unlisted\n')
        make('.hidden', 'hidden\n')
        (claude/'plugins/marketplaces/plain').mkdir()   # directory without a mark
        dest = claude/'rules/claude-harness'; dest.mkdir(parents=True)
        (dest/'link-label').symlink_to(self.root)
        (dest/'file-label').write_text('file')
        (claude/'harness-overlays').write_text('# comment\n\nok\ndup\nnomark\nbadlabel\nemptymark\n'
                                               'a/slash\ncollide-link\ncollide-file\n.hidden\nplain\nabsent\n')
        got = self.m.overlays(claude)
        self.assertEqual([name for name, _ in got], ['overlay/dup/rules'])
        self.assertEqual(got[0][1], claude/'plugins/marketplaces/dup/rules')
        (claude/'harness-overlays').unlink()
        self.assertEqual(self.m.overlays(claude), [])


if __name__ == '__main__':
    unittest.main()
