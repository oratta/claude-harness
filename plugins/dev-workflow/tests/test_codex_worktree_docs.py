"""Execute the published preparation with a CLI double; never start a model."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[3]
GUIDE = Path('plugins/dev-workflow/docs/codex-develop.md')
UPDATE = Path('plugins/dev-workflow/docs/provider-compat-update.md')
RECOVERY = Path('docs/worktree-recovery.md')
CHANGE = Path('plugins/dev-workflow/changes/1860.md')
MARKER = re.compile(r'<!-- codex-worktree-preparation:start -->\s*```bash\n(.*?)\n```\s*<!-- codex-worktree-preparation:end -->', re.S)


def preparation(text):
    match = MARKER.search(text)
    if not match:
        raise ValueError('missing executable preparation block')
    return match[1]


def validate_docs(guide, update, recovery, change):
    preparation(guide)
    required = {
        'guide': (guide, ['$develop --profile codex-standard --account-home',
                          'procedure-freshness.md', 'codex-hook-inventory.md',
                          '同じセッション', '未取得', 'mark-preview', '--preview-worktree',
                          'auth.json', 'symlink', '編集・仕様化・role 委譲の前で停止']),
        'update': (update, ['5. Codex を本体にして', '6. `claude -p --max-turns',
                            '../references/claude-role-launch.md',
                            '../scripts/claude-role-live-check.py', '1〜6', '未実施',
                            '上限を外した再試行はしない', '3〜6', '4 または 5']),
        'recovery': (recovery, ['../plugins/dev-workflow/docs/codex-develop.md#codex-worktree',
                                'claude --plugin-dir']),
        'change': (change, ['#1866', '未取得', '一件完走', 'hook', '品質']),
    }
    return [f'{name}: {token}' for name, (text, tokens) in required.items()
            for token in tokens if token not in text]


FAKE = r'''#!/usr/bin/env python3
import json, os, shutil, sys
from pathlib import Path
args = sys.argv[1:]
home = Path(os.environ['CODEX_HOME']).resolve()
base = Path(os.environ['FAKE_BASE'])
with (base/'calls.jsonl').open('a') as f:
    f.write(json.dumps(dict(args=args, home=str(home)))+'\n')
assert home.name == 'codex-home' and home.is_relative_to(base/'tmp')
assert not (home/'auth.json').exists()
mode = os.environ.get('FAKE_MODE', '')
if mode == 'fail-version' and args == ['--version']:
    sys.exit(7)
if args == ['--version']:
    print('codex-cli 0.163.0'); sys.exit()
if mode == 'fail-add' and args[:3] == ['plugin', 'marketplace', 'add']:
    sys.exit(8)
if args[:3] == ['plugin', 'marketplace', 'add']:
    root = Path(args[3]).resolve()
    assert root == base/'worktree' and args[4:] == ['--json']
    (home/'source').write_text(str(root))
    print(json.dumps(dict(marketplaceName='oratta-claude-harness', installedRoot=str(root))))
elif args == ['plugin', 'add', 'dev-workflow@oratta-claude-harness', '--json']:
    if mode == 'fail-plugin': sys.exit(9)
    cache = home/'plugins/cache/oratta-claude-harness/dev-workflow/local'
    shutil.copytree(Path((home/'source').read_text())/'plugins/dev-workflow', cache)
    if mode == 'mismatch': (cache/'skills/develop/SKILL.md').write_text('stale')
    if mode == 'outside-cache': cache = base/'worktree/plugins/dev-workflow'
    print(json.dumps(dict(pluginId='dev-workflow@oratta-claude-harness', installedPath=str(cache))))
elif args == ['plugin', 'marketplace', 'list', '--json']:
    if mode == 'fail-list': sys.exit(10)
    root = (home/'source').read_text()
    print(json.dumps(dict(marketplaces=[dict(name='oratta-claude-harness', root=root,
        marketplaceSource=dict(sourceType='git' if mode == 'wrong-source' else 'local',
                               source=root))])))
else:
    sys.exit('unexpected CLI invocation; model execution forbidden')
'''


class WorktreeDocsTests(unittest.TestCase):
    def test_required_guidance_and_negative_copies(self):
        texts = [(ROOT/p).read_text() for p in (GUIDE, UPDATE, RECOVERY, CHANGE)]
        self.assertEqual(validate_docs(*texts), [])
        # Each required item is removed from a temporary copy, never the repository.
        for index, token in [(0, '同じセッション'), (0, 'procedure-freshness.md'),
                             (1, '5. Codex を本体にして'), (1, '6. `claude -p --max-turns'),
                             (1, '../scripts/claude-role-live-check.py'),
                             (2, '../plugins/dev-workflow/docs/codex-develop.md#codex-worktree'),
                             (3, '未取得')]:
            with self.subTest(token=token), tempfile.TemporaryDirectory() as tmp:
                copies = texts.copy()
                path = Path(tmp)/'document.md'
                path.write_text(copies[index].replace(token, 'REMOVED'))
                copies[index] = path.read_text()
                self.assertTrue(validate_docs(*copies))
        with self.assertRaises(ValueError):
            preparation(texts[0].replace('codex-worktree-preparation:start', 'removed'))

    def test_launch_examples_preserve_permission_profile(self):
        guide = (ROOT/GUIDE).read_text()
        launches = re.findall(r'^CODEX_HOME=.* codex (?:exec )?-C .*$', guide, re.M)
        self.assertEqual(len(launches), 2)
        for launch in launches:
            self.assertNotIn('--sandbox', launch)
        self.assertIn('codex sandbox --', guide)

    def test_link_targets_and_unversioned_manifests(self):
        for relative in (GUIDE, UPDATE, RECOVERY):
            text = (ROOT/relative).read_text()
            for target in re.findall(r'\]\(([^)]+)\)', text):
                if '://' not in target:
                    self.assertTrue((ROOT/relative.parent/target.split('#')[0]).is_file(), target)
        plugin = json.loads((ROOT/'plugins/dev-workflow/.claude-plugin/plugin.json').read_text())
        market = json.loads((ROOT/'.claude-plugin/marketplace.json').read_text())
        self.assertNotIn('version', plugin)
        self.assertNotIn('version', market)
        for entry in market['plugins']:
            self.assertNotIn('version', entry)

    def run_preparation(self, mode='', mutation=None):
        block = preparation((ROOT/GUIDE).read_text())
        if mutation:
            block = mutation(block)
        with tempfile.TemporaryDirectory(prefix='codex-worktree-test-') as tmp:
            base = Path(tmp).resolve()
            for name in ('bin', 'home', 'account', 'tmp', 'worktree'):
                (base/name).mkdir()
            sentinels = [base/'home/.codex/config.toml', base/'home/.codex/plugins/cache/sentinel',
                         base/'home/.claude/plugins/cache/sentinel', base/'account/config.toml']
            for path in sentinels:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text('unchanged')
            source = base/'worktree/plugins/dev-workflow/skills/develop/SKILL.md'
            source.parent.mkdir(parents=True)
            source.write_text('fixture skill\n')
            marketplace = base/'worktree/.claude-plugin/marketplace.json'
            marketplace.parent.mkdir()
            marketplace.write_text('{"name":"oratta-claude-harness"}')
            subprocess.run(['git', 'init', '-q', str(base/'worktree')], check=True)
            subprocess.run(['git', '-C', str(base/'worktree'), '-c', 'user.name=Fixture',
                            '-c', 'user.email=fixture@example.invalid', 'commit', '-qm',
                            'fixture', '--allow-empty'], check=True)
            cli = base/'bin/codex'
            cli.write_text(FAKE)
            cli.chmod(0o700)
            env = {**os.environ, 'HOME': str(base/'home'), 'TMPDIR': str(base/'tmp'),
                   'CODEX_HOME': str(base/'home/.codex'), 'FAKE_BASE': str(base),
                   'FAKE_MODE': mode, 'PATH': str(base/'bin')+os.pathsep+os.environ['PATH'],
                   'harness_worktree': str(base/'worktree'), 'codex_account_home': str(base/'account')}
            result = subprocess.run(['bash', '-c', block+'\nprintf "PREPARATION_PASSED\\n"'],
                                    env=env, cwd=base, text=True, capture_output=True)
            for path in sentinels:
                self.assertEqual(path.read_text(), 'unchanged')
            self.assertFalse(list(base.rglob('auth.json')))
            self.assertEqual(env['CODEX_HOME'], str(base/'home/.codex'))
            calls = [json.loads(line) for line in (base/'calls.jsonl').read_text().splitlines()]
            if not mutation:
                for call in calls:
                    self.assertTrue(Path(call['home']).is_relative_to(base/'tmp'))
            if not mode and not mutation:
                self.assertEqual(result.returncode, 0, result.stdout+result.stderr)
                self.assertIn('PREPARATION_PASSED', result.stdout)
                self.assertEqual(len(calls), 4)
                config = tomllib.loads(Path(calls[0]['home'], 'config.toml').read_text())
                self.assertEqual(config['default_permissions'], 'probe')
                self.assertEqual(config['permissions']['probe']['extends'], ':read-only')
                self.assertIs(config['permissions']['probe']['network']['enabled'], True)
                self.assertEqual(config['cli_auth_credentials_store'], 'file')
                self.assertIs(config['features']['apps'], False)
                verified = next((base/'tmp').rglob('verified.json'))
                proof = json.loads(verified.read_text())
                self.assertEqual(proof['source_sha256'], proof['cache_sha256'])
                self.assertNotEqual(proof['source_skill'], proof['cache_skill'])
            else:
                self.assertNotEqual(result.returncode, 0, result.stdout+result.stderr)
                self.assertNotIn('PREPARATION_PASSED', result.stdout)
            return calls

    def test_isolated_preparation(self):
        self.run_preparation()

    def test_failed_commands_and_cache_mismatch_stop(self):
        for mode, count in [('fail-version', 1), ('fail-add', 2), ('fail-plugin', 3),
                            ('fail-list', 4), ('mismatch', 4), ('wrong-source', 4),
                            ('outside-cache', 4)]:
            with self.subTest(mode=mode):
                self.assertEqual(len(self.run_preparation(mode)), count)

    def test_wrong_home_and_selector_negative_copies(self):
        for old, new in [('CODEX_HOME=str(home)', 'CODEX_HOME=str(worktree)'),
                         ('dev-workflow@oratta-claude-harness', 'wrong@marketplace')]:
            with self.subTest(old=old):
                self.run_preparation(mutation=lambda block: block.replace(old, new))


if __name__ == '__main__':
    unittest.main()
