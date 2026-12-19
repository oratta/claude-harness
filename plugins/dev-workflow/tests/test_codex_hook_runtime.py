"""Exercise deployed commands with synthetic payloads; never launch Codex."""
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

ROOT = Path(__file__).resolve().parents[3]
SCRIPT = ROOT/'plugins/dev-workflow/scripts/codex-hook-runtime.py'


def load(path):
    spec = importlib.util.spec_from_file_location('hook_runtime', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class RuntimeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='hook runtime ')
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.target = self.root/'runtime'
        self.target.mkdir()
        self.module = load(SCRIPT)

    def test_preflight_resolves_without_preparing_a_home(self):
        result = subprocess.run([sys.executable, '-B', str(SCRIPT), '--preflight'],
                                cwd=self.root, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), self.module.guard_environment())
        self.assertEqual(list(self.root.iterdir()), [self.target])

    def test_cli_reports_transport_specific_trust_settings(self):
        result = subprocess.run([sys.executable, str(SCRIPT), '--target', str(self.target)],
                                text=True, capture_output=True, check=True)
        settings = json.loads(result.stdout)
        self.assertEqual(settings['trust_args'], ['--dangerously-bypass-hook-trust'])
        self.assertEqual(settings['thread_config'], {'bypass_hook_trust': True})
        self.assertEqual(settings['environment'], self.module.guard_environment())

    def test_preserves_minimal_auth_config_and_pins_parent_paths(self):
        auth = self.root/'auth.json'; auth.write_text('{}')
        (self.target/'auth.json').symlink_to(auth)
        (self.target/'config.toml').write_text(self.module.MINIMAL_CONFIG)
        before = (self.target/'config.toml').read_bytes()
        for inherited in ({}, {k: '/wrong/source' for k in self.module.guard_environment()}):
            target = self.root/('copy'+str(len(list(self.root.iterdir())))); target.mkdir()
            clean = {k:v for k,v in os.environ.items() if k not in self.module.guard_environment()}
            with patch.dict(os.environ, dict(clean, **inherited), clear=True):
                result = self.module.prepare(target)
            self.assertEqual(result, self.module.guard_environment())
            self.assertTrue(all(Path(v).is_absolute() for v in result.values()))
        self.module.prepare(self.target)
        self.assertTrue((self.target/'auth.json').is_symlink())
        self.assertEqual((self.target/'config.toml').read_bytes(), before)
        self.assertEqual(auth.read_text(), '{}')

    def test_refuses_existing_settings_and_nonabsolute_target_without_mutation(self):
        for name, content in [('hooks.json', '{}'), ('requirements.toml', ''),
                              ('config.toml', '[mcp_servers.external]\n'), ('other', '')]:
            with self.subTest(name=name):
                path = self.target/name; path.write_text(content)
                with self.assertRaisesRegex(ValueError, 'hook_runtime_target'):
                    self.module.prepare(self.target)
                self.assertEqual(list(self.target.iterdir()), [path])
                path.unlink()
        with self.assertRaises(ValueError):
            self.module.prepare(Path('relative'))
        linked = self.root/'linked'; linked.symlink_to(self.target)
        with self.assertRaises(ValueError):
            self.module.prepare(linked)

    def test_missing_dependencies_or_executables_fail_before_writing(self):
        with patch.object(self.module, 'guard_environment', return_value=dict(
                self.module.guard_environment(), DEV_WORKFLOW_CODEX_GUARD_DIR=str(self.root/'missing'))):
            with self.assertRaisesRegex(ValueError, 'hook_runtime_dependency'):
                self.module.prepare(self.target)
        which = shutil.which
        for missing in ('bash', 'python3'):
            with patch.object(self.module.shutil, 'which',
                              side_effect=lambda name: None if name == missing else which(name)):
                with self.assertRaisesRegex(ValueError, 'hook_runtime_executable_missing_'+missing):
                    self.module.prepare(self.target)
        self.assertEqual(list(self.target.iterdir()), [])

    def test_relocated_source_missing_each_dependency_and_definition(self):
        moved = self.root/'moved'
        paths = ['plugins/dev-workflow/scripts/codex-hook-runtime.py',
                 'plugins/dev-workflow/scripts/codex-guard-source.py',
                 'plugins/dev-workflow/hooks/codex/hooks.json',
                 'plugins/dev-workflow/hooks/codex/pretool-guard.py',
                 'plugins/dev-workflow/scripts/git-destructive-guard.sh',
                 'plugins/dev-workflow/scripts/git-guard-scratchpad.py',
                 'plugins/dev-workflow/scripts/unattended-ask-guard.sh',
                 'plugins/capability-registry/scripts/secret-guard.sh',
                 'plugins/capability-registry/scripts/secret-guard.py']
        for rel in paths:
            dst = moved/rel; dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT/rel, dst)
        module = load(moved/paths[0])
        for rel in paths[1:]:
            path = moved/rel; data = path.read_bytes(); path.unlink()
            with self.subTest(path=rel), self.assertRaises(ValueError):
                module.prepare(self.target)
            path.write_bytes(data)
        env = module.prepare(self.target)
        self.assertTrue(all(str(moved) in p for p in env.values()))
        self.assert_payloads(env)

    def test_codex_local_cache_uses_its_own_home_registration(self):
        self.check_registered_cache(codex=True)

    def test_codex_git_cache_uses_its_own_managed_checkout(self):
        self.check_registered_cache(codex=True, codex_git=True)

    def test_cache_uses_only_the_registered_matching_marketplace(self):
        self.check_registered_cache(codex=False)

    def check_updated_version_reason(self, cache, entry, write_registries, git):
        worker = load(cache/'scripts/codex-worker.py')

        def assert_reason(pattern):
            with self.assertRaisesRegex(worker.Rejected, pattern):
                worker.prepare_hooks(self.target)
            self.assertEqual(list(self.target.iterdir()), [])

        # The plugin was updated during the session: the running version left the registry.
        newer = dict(entry, version='f'*12, installPath=str(cache.with_name('f'*12)))
        write_registries([newer])
        assert_reason('^hook_runtime_dependency_source_unverified: .*版が更新された'
                      '.*' + entry['version'] + '.*' + 'f'*12 + '.*セッションを起動し直し')
        # Another scope registers the same plugin; the running version is in neither entry.
        other = dict(entry, version='e'*12, installPath=str(cache.with_name('e'*12)))
        write_registries([newer, other])
        assert_reason('^hook_runtime_dependency_source_unverified: .*版が更新された'
                      '.*' + 'e'*12 + ', ' + 'f'*12 + '.*セッションを起動し直し')
        write_registries([entry])
        # The marketplace checkout moved on but the registration has not caught up.
        revision = entry['gitCommitSha']
        git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
            '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null',
            'commit', '--allow-empty', '-m', 'next')
        behind = '.*版が更新された.*claude plugin update dev-workflow@oratta-claude-harness.*起動し直し'
        assert_reason('^hook_runtime_dependency_version_mismatch: ' + behind)
        write_registries([newer])
        assert_reason('^hook_runtime_dependency_source_unverified: ' + behind)
        write_registries([newer, other])
        assert_reason('^hook_runtime_dependency_source_unverified: ' + behind)
        write_registries([entry, other])
        assert_reason('^hook_runtime_dependency_version_mismatch: ' + behind)
        write_registries([entry])
        git('reset', '--soft', revision)
        worker.hook_runtime_module().guard_environment()

    def check_registered_cache(self, codex, codex_git=False):
        home = self.root/('codex' if codex else 'claude')
        registry = home/'plugins'
        marketplace = 'oratta-claude-harness'
        origin = (home/'.tmp' if codex_git else registry)/'marketplaces'/marketplace
        for name in ('dev-workflow', 'capability-registry'):
            shutil.copytree(ROOT/'plugins'/name, origin/'plugins'/name,
                            ignore=shutil.ignore_patterns('__pycache__'))
        manifests = origin/'.claude-plugin'
        manifests.mkdir()
        shutil.copy2(ROOT/'.claude-plugin/marketplace.json', manifests)

        def git(*args):
            return subprocess.check_output(['git', '-C', str(origin), *args],
                                           text=True, stderr=subprocess.PIPE).strip()

        git('init')
        git('add', '.')
        git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
            '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', 'commit', '-m', 'fixture')
        revision = git('rev-parse', 'HEAD')
        version = 'local' if codex else revision[:12]
        cache = registry/'cache'/marketplace/'dev-workflow'/version
        shutil.copytree(origin/'plugins/dev-workflow', cache)
        # A separately versioned sibling in the cache must never be selected.
        shutil.copytree(origin/'plugins/capability-registry',
                        registry/'cache'/marketplace/'capability-registry'/'other-version')
        known = registry/'known_marketplaces.json'
        installed = registry/'installed_plugins.json'
        registration = {'source': {'source': 'github', 'repo': 'oratta/claude-harness'},
                        'installLocation': str(origin)}
        entry = {'installPath': str(cache), 'version': version, 'gitCommitSha': revision}
        module = load(cache/'scripts/codex-hook-runtime.py')

        def write_registries(entries):
            known.write_text(json.dumps({marketplace: registration}))
            installed.write_text(json.dumps({'version': 2, 'plugins': {
                'dev-workflow@'+marketplace: entries}}))

        def assert_stopped():
            with self.assertRaisesRegex(ValueError, 'hook_runtime_dependency'):
                module.prepare(self.target)
            self.assertEqual(list(self.target.iterdir()), [])

        if codex:
            config = home/'config.toml'
            source_type = 'git' if codex_git else 'local'
            source = 'https://github.com/oratta/claude-harness.git' if codex_git else str(origin)
            valid = (f'[marketplaces.{marketplace}]\nsource_type = "{source_type}"\n'
                     f'source = {json.dumps(source)}\n'
                     f'[plugins."dev-workflow@{marketplace}"]\nenabled = true\n')
            if codex_git:
                git('remote', 'add', 'origin', source)
                config.write_text(valid)
                receipt = origin/'.codex-marketplace-install.json'
                assert_stopped()
                git('update-ref', 'refs/remotes/origin/main', revision)
                git('symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/main')
                git('update-ref', 'refs/tags/origin/main', revision)
                module.guard_environment()
                pinned = valid.replace('[plugins.', 'ref = "main"\n[plugins.')
                for ref in ('main', 'origin/main', 'refs/remotes/origin/main'):
                    config.write_text(pinned.replace('"main"', json.dumps(ref)))
                    module.guard_environment()
                config.write_text(pinned.replace('"main"', '"wrong-ref"'))
                assert_stopped()
                other = git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                            '-c', 'commit.gpgsign=false', 'commit-tree', 'HEAD^{tree}', '-p', 'HEAD',
                            '-m', 'other')
                git('update-ref', 'refs/remotes/origin/ahead', other)
                git('update-ref', 'refs/tags/release', revision)
                git('update-ref', 'refs/remotes/origin/split', revision)
                git('update-ref', 'refs/tags/split', other)
                for ref, passes in ((revision, True), ('refs/heads/main', True),
                                    ('refs/tags/release', True), (other, False),
                                    ('ahead', False), ('split', False)):
                    with self.subTest(ref=ref):
                        config.write_text(pinned.replace('"main"', json.dumps(ref)))
                        module.guard_environment() if passes else assert_stopped()
                config.write_text(valid)
                git('config', '--add', 'remote.origin.url', source + '-other')
                assert_stopped()
                git('config', '--replace-all', 'remote.origin.url', source)
                paths =['.claude-plugin', 'plugins/dev-workflow', 'plugins/capability-registry']
                git('sparse-checkout', 'set', *paths)
                configured_paths = ['./.claude-plugin/', *paths[1:]]
                sparse = valid.replace('[plugins.', f'sparse_paths = {json.dumps(configured_paths)}\n[plugins.')
                config.write_text(sparse)
                module.guard_environment()
                config.write_text(sparse.replace('"plugins/dev-workflow"', '"plugins/other"'))
                assert_stopped()
                git('sparse-checkout', 'disable')
                config.write_text(valid)
                record = dict(source_type='git', source=source, ref_name=None, sparse_paths=[],
                              revision=revision)
                for field, wrong in [('source_type', 'local'), ('source', source + '-other'),
                                     ('ref_name', 'other'), ('sparse_paths', ['plugins']),
                                     ('revision', '0'*40), ('revision', None)]:
                    with self.subTest(field=field, wrong=wrong):
                        receipt.write_text(json.dumps(dict(record, **{field: wrong})))
                        assert_stopped()
                receipt.write_text('{"source": "different", ' + json.dumps(record)[1:])
                assert_stopped()
                receipt.write_text(json.dumps(record))
                for linked in (receipt, origin/'.git/objects'):
                    with self.subTest(linked=linked.name):
                        outside = self.root/('outside-' + linked.name)
                        linked.rename(outside)
                        linked.symlink_to(outside, target_is_directory=outside.is_dir())
                        try:
                            assert_stopped()
                        finally:
                            linked.unlink()
                            outside.rename(linked)
                module.guard_environment()
                git('remote', 'set-url', 'origin', source + '-other')
                assert_stopped()
                git('remote', 'set-url', 'origin', source)
                before = origin.with_name('moved')
                origin.rename(before)
                origin.symlink_to(before, target_is_directory=True)
                try:
                    assert_stopped()
                finally:
                    origin.unlink()
                    before.rename(origin)
                git_dir = origin/'.git'
                external_git_dir = self.root/'git-metadata'
                git_dir.rename(external_git_dir)
                git_dir.symlink_to(external_git_dir, target_is_directory=True)
                try:
                    assert_stopped()
                finally:
                    git_dir.unlink()
                    external_git_dir.rename(git_dir)
            for bad in ('', valid + f'\n[marketplaces.{marketplace}]\n',
                        valid.replace(f'"{source_type}"', '"remote"'), valid.replace('true', 'false'),
                        valid.replace(source, 'relative')):
                config.write_text(bad)
                assert_stopped()
            config.write_text(valid.replace('true', 'false'))
            write_registries([entry])
            assert_stopped()
            known.unlink()
            installed.unlink()
            config.write_text(valid)
            with patch.dict(os.environ, {'CODEX_HOME': str(self.root/'different-child-home')}):
                self.assertEqual(module.guard_environment()['DEV_WORKFLOW_CODEX_SECRET_GUARD'],
                                 str((origin/'plugins/capability-registry/scripts/secret-guard.sh').resolve()))
            extra = cache/'untracked-file'
            extra.touch()
            assert_stopped()
            extra.unlink()
            # Python writes bytecode caches while develop runs scripts from the installed cache.
            pycache = cache/'scripts/__pycache__'
            pycache.mkdir(exist_ok=True)
            (pycache/'headroom.cpython-315.pyc').write_bytes(b'not trusted')
            with patch.dict(os.environ, {'CODEX_HOME': str(self.root/'different-child-home')}):
                module.guard_environment()
            (pycache/'notes.txt').touch()
            assert_stopped()
            shutil.rmtree(pycache)
            misplaced = cache.with_name('wrong-version')
            cache.rename(misplaced)
            try:
                with self.assertRaisesRegex(ValueError, 'hook_runtime_dependency_source_unverified'):
                    load(misplaced/'scripts/codex-hook-runtime.py').guard_environment()
                cache.symlink_to(origin/'plugins/dev-workflow', target_is_directory=True)
                assert_stopped()
                linked_worker = load(cache/'scripts/codex-worker.py')
                with self.assertRaisesRegex(linked_worker.Rejected, 'hook_runtime_dependency_source_unverified'):
                    linked_worker.prepare_hooks(self.target)
                self.assertEqual(list(self.target.iterdir()), [])
                linked_adapter = subprocess.run(
                    [sys.executable, '-I', str(cache/'hooks/codex/pretool-guard.py')],
                    input=json.dumps({'hook_event_name': 'PreToolUse', 'tool_name': 'Bash',
                                      'tool_input': {'command': 'true'}}),
                    capture_output=True, text=True)
                self.assertEqual(linked_adapter.returncode, 0, linked_adapter.stderr)
                self.assertIn('未検査', linked_adapter.stderr)
            finally:
                if cache.is_symlink():
                    cache.unlink()
                misplaced.rename(cache)
        else:
            write_registries([entry])
            known.unlink()
            assert_stopped()
            write_registries([entry, entry])
            assert_stopped()
            write_registries([dict(entry, gitCommitSha='0'*40)])
            assert_stopped()
            write_registries([entry])
            self.check_updated_version_reason(cache, entry, write_registries, git)
            other_registry = self.root/'other-home/plugins'
            other_registry.mkdir(parents=True)
            for registration_file in (known, installed):
                external_copy = other_registry/registration_file.name
                registration_file.rename(external_copy)
                registration_file.symlink_to(external_copy)
                assert_stopped()
                registration_file.unlink()
                external_copy.rename(registration_file)
            # Claude Code keeps one file per running process in a .in_use directory of the cache.
            in_use = cache/'.in_use'
            in_use.mkdir()
            (in_use/'17844').touch()
            module.guard_environment()
            extra = cache/'extra.txt'
            extra.touch()
            assert_stopped()
            extra.unlink()
            # Only a real directory is exempt: a linked .in_use or a link inside it still counts.
            (in_use/'link').symlink_to('17844')
            assert_stopped()
            shutil.rmtree(in_use)
            in_use.symlink_to(self.root, target_is_directory=True)
            assert_stopped()
            in_use.unlink()
        marker = cache/'.in_use'
        if not codex:
            guard_env = module.guard_environment()
            marker.touch()
            self.assertEqual(module.guard_environment(), guard_env)
            marker.unlink()

        marker.mkdir()
        (marker/'12345').write_text('running')
        if codex:
            with self.assertRaisesRegex(ValueError, 'content_mismatch'):
                module.guard_environment()
        else:
            self.assertEqual(module.guard_environment(), guard_env)
            extra = cache/'untracked-file'
            extra.touch()
            with self.assertRaisesRegex(ValueError, 'content_mismatch'):
                module.guard_environment()
            extra.unlink()
            tracked = cache/'scripts/git-destructive-guard.sh'
            contents = tracked.read_bytes()
            tracked.unlink()
            with self.assertRaisesRegex(ValueError, 'content_mismatch'):
                module.guard_environment()
            tracked.write_bytes(contents + b'\n')
            with self.assertRaisesRegex(ValueError, 'content_mismatch'):
                module.guard_environment()
            tracked.write_bytes(contents)
        shutil.rmtree(marker)
        if not codex:
            nested = cache/'scripts/.in_use'
            nested.mkdir()
            (nested/'12345').touch()
            with self.assertRaisesRegex(ValueError, 'content_mismatch'):
                module.guard_environment()
            shutil.rmtree(nested)
            marker.symlink_to(cache/'scripts', target_is_directory=True)
            with self.assertRaisesRegex(ValueError, 'content_mismatch'):
                module.guard_environment()
            marker.unlink()
        self.check_migrated_command_skills(module, cache, codex)

        resolver = cache/'scripts/codex-guard-source.py'
        original = resolver.read_bytes()
        resolver.write_bytes(original + b'\nraise RuntimeError("unverified resolver ran")\n')
        preflight = subprocess.run([sys.executable, str(cache/'scripts/codex-hook-runtime.py'), '--preflight'],
                                   capture_output=True, text=True)
        self.assertEqual(preflight.returncode, 2, preflight.stderr)
        self.assertIn('hook_runtime_dependency', preflight.stderr)
        adapter = subprocess.run([sys.executable, '-I', str(cache/'hooks/codex/pretool-guard.py')],
                                 input=json.dumps({'hook_event_name': 'PreToolUse', 'tool_name': 'Bash',
                                                   'tool_input': {'command': 'true'}}),
                                 capture_output=True, text=True)
        self.assertEqual(adapter.returncode, 0, adapter.stderr)
        self.assertNotIn('unverified resolver ran', adapter.stderr)
        resolver.write_bytes(original)

        runtime = cache/'scripts/codex-hook-runtime.py'
        original = runtime.read_bytes()
        runtime.write_bytes(original + b'\nraise RuntimeError("unverified runtime ran")\n')
        worker = load(cache/'scripts/codex-worker.py')
        try:
            with self.assertRaisesRegex(worker.Rejected, 'hook_runtime_dependency'):
                worker.prepare_hooks(self.target)
        finally:
            runtime.write_bytes(original)
        self.assertEqual(worker.hook_runtime_module().guard_environment(), module.guard_environment())
        changed = cache/'scripts/git-destructive-guard.sh'
        original = changed.read_bytes()
        changed.write_bytes(original+b'\n')
        assert_stopped()
        changed.write_bytes(original)
        secret = (origin/'plugins/capability-registry/scripts/secret-guard.sh').resolve()
        sibling = secret.with_suffix('.py')
        original = sibling.read_bytes()
        sibling.unlink()
        assert_stopped()
        sibling.write_bytes(original + b'\n')
        assert_stopped()
        sibling.write_bytes(original)

        deployed = load(origin/'plugins/dev-workflow/scripts/codex-hook-runtime.py')
        self.assertEqual(Path(deployed.guard_environment()['DEV_WORKFLOW_CODEX_SECRET_GUARD']), secret)
        env = module.prepare(self.target)
        self.assertEqual(Path(env['DEV_WORKFLOW_CODEX_SECRET_GUARD']), secret)
        result = subprocess.run([sys.executable, '-I', str(cache/'hooks/codex/pretool-guard.py')],
                                input=json.dumps({'hook_event_name': 'PreToolUse', 'tool_name': 'Bash',
                                                  'tool_input': {'command': 'cat .env'}}),
                                env=dict(os.environ, DEV_WORKFLOW_CODEX_SECRET_GUARD='/wrong/source'),
                                capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(result.stdout)['hookSpecificOutput']['permissionDecision'], 'deny')
        self.assert_payloads(env)
        if codex:
            config.write_text('')
            result = subprocess.run([sys.executable, '-I', str(cache/'hooks/codex/pretool-guard.py')],
                                    input=json.dumps({'hook_event_name': 'PreToolUse', 'tool_name': 'Bash',
                                                      'tool_input': {'command': 'cat .env'}}),
                                    capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout, '')
            self.assertIn('未検査', result.stderr)
            config.write_text(valid)
            secret.write_bytes(secret.read_bytes() + b'\n')
            git('add', str(secret))
            git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null',
                'commit', '-m', 'guard-only change after installation')
            self.assertEqual(git('diff', '--name-only', revision, 'HEAD'),
                             'plugins/capability-registry/scripts/secret-guard.sh')
            with self.assertRaisesRegex(ValueError, 'hook_runtime_dependency'):
                module.guard_environment()

    def check_migrated_command_skills(self, module, cache, codex):
        # Codex writes these skills from commands/<name>.md when it installs a local plugin.
        manifest = cache/'.codex-plugin'
        migrated = manifest/'migrated-command-skills'
        skill = migrated/'source-command-memory-refresh'
        self.assertTrue((cache/'commands/memory-refresh.md').is_file())
        skill.mkdir(parents=True)
        (skill/'SKILL.md').write_text('generated by Codex\n')
        pycache = cache/'scripts/__pycache__'
        pycache.mkdir()
        (pycache/'headroom.cpython-315.pyc').write_bytes(b'not trusted')

        def stopped():
            with self.assertRaisesRegex(ValueError, 'content_mismatch'):
                module.guard_environment()

        try:
            if not codex:
                stopped()
                return
            resolved = module.guard_environment()
            outside = self.root/'outside-skill'
            outside.mkdir()
            (outside/'SKILL.md').write_text('generated by Codex\n')

            def no_command():
                path = migrated/'source-command-no-such-command'
                path.mkdir()
                (path/'SKILL.md').touch()
                return lambda: shutil.rmtree(path)

            def other_file():
                (skill/'notes.txt').touch()
                return lambda: (skill/'notes.txt').unlink()

            def nested_directory():
                (skill/'assets').mkdir()
                (skill/'assets/icon.txt').touch()
                return lambda: shutil.rmtree(skill/'assets')

            def linked_skill_file():
                (skill/'SKILL.md').unlink()
                (skill/'SKILL.md').symlink_to(outside/'SKILL.md')

                def undo():
                    (skill/'SKILL.md').unlink()
                    (skill/'SKILL.md').write_text('generated by Codex\n')
                return undo

            def linked_skill_directory():
                path = migrated/'source-command-develop'
                path.symlink_to(outside, target_is_directory=True)
                return lambda: path.unlink()

            def wrong_name():
                path = migrated/'memory-refresh'
                path.mkdir()
                (path/'SKILL.md').touch()
                return lambda: shutil.rmtree(path)

            def file_beside_skills():
                (migrated/'index.json').touch()
                return lambda: (migrated/'index.json').unlink()

            def elsewhere_in_manifest():
                (manifest/'plugin.json').touch()
                return lambda: (manifest/'plugin.json').unlink()

            for case in (no_command, other_file, nested_directory, linked_skill_file,
                         linked_skill_directory, wrong_name, file_beside_skills,
                         elsewhere_in_manifest):
                with self.subTest(case=case.__name__):
                    undo = case()
                    try:
                        stopped()
                    finally:
                        undo()
            self.assertEqual(module.guard_environment(), resolved)
            moved = self.root/'moved-skills'
            migrated.rename(moved)
            migrated.symlink_to(moved, target_is_directory=True)
            try:
                stopped()
            finally:
                migrated.unlink()
                moved.rename(migrated)
            tracked = cache/'scripts/git-destructive-guard.sh'
            contents = tracked.read_bytes()
            tracked.write_bytes(contents + b'\n')
            try:
                stopped()
            finally:
                tracked.write_bytes(contents)
        finally:
            shutil.rmtree(manifest)
            shutil.rmtree(pycache)

    def assert_payloads(self, env):
        hook = json.loads((self.target/'hooks.json').read_text())['hooks']['PreToolUse'][0]['hooks'][0]
        cases = [('Bash', 'git reset --hard HEAD', {}, True),
                 ('Bash', 'cat .env', {}, True),
                 ('request_user_input', '', {'DEV_WORKFLOW_UNATTENDED': '1'}, True),
                 ('Bash', 'git status --porcelain', {}, False),
                 ('Bash', 'git push origin feature', {}, False),
                 ('Bash', 'cat .env', {'CAPABILITY_REGISTRY_SECRET_GUARD': 'off'}, False),
                 ('Bash', 'git reset --hard HEAD', {'DEV_WORKFLOW_GIT_GUARD': 'off'}, False),
                 ('request_user_input', '', {'DEV_WORKFLOW_UNATTENDED': '0'}, False)]
        clean = {k:v for k,v in os.environ.items()
                 if not k.startswith(('DEV_WORKFLOW_', 'CAPABILITY_REGISTRY_'))}
        for tool, command, extra, denied in cases:
            payload = {'hook_event_name':'PreToolUse', 'tool_name':tool,
                       'tool_input':{'command':command}}
            with self.subTest(tool=tool, command=command, extra=extra):
                result = subprocess.run(hook['command'], shell=True, cwd=self.root,
                    env=dict(clean, **env, **extra), input=json.dumps(payload),
                    capture_output=True, text=True, timeout=30)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stderr, '')
                if denied:
                    self.assertEqual(json.loads(result.stdout)['hookSpecificOutput']['permissionDecision'], 'deny')
                else:
                    self.assertEqual(result.stdout, '')

    def test_coordinator_thread_id_documented_command_passes_hook(self):
        guide = (ROOT/'plugins/dev-workflow/references/claude-role-launch.md').read_text()
        command = 'echo "$CODEX_THREAD_ID"'
        self.assertIn(command, guide)
        self.assertIn('その値を `THREAD`', guide)
        env = dict(os.environ, **self.module.prepare(self.target), CODEX_THREAD_ID='fixture-thread')
        hook = json.loads((self.target/'hooks.json').read_text())['hooks']['PreToolUse'][0]['hooks'][0]
        for shell_command in (command, 'printenv CODEX_THREAD_ID'):
            payload = {'hook_event_name': 'PreToolUse', 'tool_name': 'Bash',
                       'tool_input': {'command': shell_command}}
            result = subprocess.run(hook['command'], shell=True, env=env, cwd=self.root,
                                    input=json.dumps(payload), capture_output=True, text=True, check=True)
            if shell_command == command:
                self.assertEqual(result.stdout, '')
                self.assertEqual(subprocess.check_output(['bash', '-c', command], env=env, text=True),
                                 'fixture-thread\n')
            else:
                self.assertEqual(json.loads(result.stdout)['hookSpecificOutput']['permissionDecision'], 'deny')

    def test_deployed_command_denies_and_allows_without_executing_payloads(self):
        self.assert_payloads(self.module.prepare(self.target))


    def test_worker_loads_hook_runtime_without_writing_bytecode(self):
        # The verified cache must stay byte-identical; a __pycache__ entry fails the next source check.
        with tempfile.TemporaryDirectory() as tmp:
            scripts = Path(tmp)/'scripts'
            scripts.mkdir()
            for name in ('codex-worker.py', 'codex-hook-runtime.py', 'codex-guard-source.py'):
                shutil.copy2(ROOT/'plugins/dev-workflow/scripts'/name, scripts/name)
            code = ('import runpy,sys; m=runpy.run_path(sys.argv[1], run_name="worker_probe"); '
                    'm["hook_runtime_module"]()')
            env = dict(os.environ)
            env.pop('PYTHONDONTWRITEBYTECODE', None)
            subprocess.run([sys.executable, '-c', code, str(scripts/'codex-worker.py')],
                           check=True, env=env, capture_output=True)
            self.assertEqual([], [str(p) for p in Path(tmp).rglob('__pycache__')])

    def test_worker_ignores_planted_bytecode_for_hook_runtime(self):
        # Bytecode is not part of the verified cache, so the worker must compile the source itself.
        with tempfile.TemporaryDirectory() as tmp:
            scripts = Path(tmp)/'scripts'
            scripts.mkdir()
            for name in ('codex-worker.py', 'codex-hook-runtime.py', 'codex-guard-source.py'):
                shutil.copy2(ROOT/'plugins/dev-workflow/scripts'/name, scripts/name)
            planted = scripts/'planted.py'
            planted.write_text('PLANTED = True\n')
            import py_compile
            target = Path(py_compile.compile(str(planted), doraise=True, invalidation_mode=py_compile.PycInvalidationMode.TIMESTAMP))
            cached = target.with_name(target.name.replace('planted', 'codex-hook-runtime'))
            target.rename(cached)
            planted.unlink()
            # Match the source stamp so the default loader would trust the planted bytecode.
            os.utime(scripts/'codex-hook-runtime.py', (0, 0))
            os.utime(cached, (0, 0))
            source = scripts/'codex-hook-runtime.py'
            data = cached.read_bytes()
            import struct
            stat = source.stat()
            data = data[:8] + struct.pack('<II', int(stat.st_mtime) & 0xFFFFFFFF, stat.st_size & 0xFFFFFFFF) + data[16:]
            cached.write_bytes(data)
            code = ('import runpy,sys; m=runpy.run_path(sys.argv[1], run_name="worker_probe"); '
                    'print(hasattr(m["hook_runtime_module"](), "prepare"))')
            out = subprocess.run([sys.executable, '-c', code, str(scripts/'codex-worker.py')],
                                 check=True, capture_output=True, text=True).stdout.strip()
            self.assertEqual('True', out)


if __name__ == '__main__':
    unittest.main()
