"""Execute the published preparation with a CLI double; never start a model."""
import ast
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import tomllib
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[3]
PLUGIN = ROOT/'plugins/dev-workflow'
PROVIDER = PLUGIN/'references/develop-providers/codex.md'
TRIAL_START = PLUGIN/'references/codex-trial-start.md'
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
                            '上限を外した再試行はしない', '3〜6', '4 または 5',
                            '入口確認専用', '別の一時 home', '事前に承認',
                            '権限設定が無ければ「未実施」',
                            '通った場合も結果の列に要求値・終了理由・上限後の観測・各 exit・回収結果']),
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
    if mode == 'helper-mismatch': (cache/'scripts/codex-worker.py').write_text('stale')
    if mode == 'reference-mismatch': (cache/'references/develop-providers/codex.md').write_text('stale')
    if mode == 'candidate-drift':
        relative = 'scripts/codex-worker.py'
        (cache/relative).write_text('different from HEAD')
        (base/'worktree/plugins/dev-workflow'/relative).write_text('different from HEAD')
    if mode == 'readme-difference': (cache/'README.md').write_text('different')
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
    def test_startup_examples_drop_extra_token_and_keep_arguments(self):
        guide = (ROOT / GUIDE).read_text()
        worker = ast.parse((ROOT / 'plugins/dev-workflow/scripts/codex-worker.py').read_text())
        dropped = next(ast.literal_eval(node.value) for node in worker.body
                       if isinstance(node, ast.Assign) and
                       any(isinstance(t, ast.Name) and t.id == 'DROPPED_ENV' for t in node.targets))
        self.assertNotIn('CODEX_ACCESS_TOKEN', dropped)
        blocks = re.findall(r'```bash\n(env -u .*?)(?=\n```)', guide, re.S)
        self.assertEqual(len(blocks), 2)
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            cli = base / 'codex'
            cli.write_text('#!' + os.sys.executable + '\nimport json, os, sys\n'
                           'print(json.dumps([sys.argv[1:], dict(os.environ), sys.stdin.read()]))\n')
            cli.chmod(0o700)
            (base / 'start.txt').write_text('$develop literal\n')
            names = set(dropped) | {'CODEX_ACCESS_TOKEN'}
            env = dict.fromkeys(names, 'dummy')
            env.update(PATH=f'{base}:/usr/bin:/bin', HOME=str(base), harness_worktree='work tree',
                       codex_probe_home='probe home', codex_probe_dir=str(base))
            for index, block in enumerate(blocks):
                result = subprocess.run(['bash', '-c', block], env=env, text=True,
                                        input='', capture_output=True, check=True)
                output = (base / 'start.jsonl').read_text() if index else result.stdout
                args, seen, stdin = json.loads(output)
                self.assertEqual(seen['CODEX_HOME'], 'probe home')
                self.assertFalse((names - {'CODEX_HOME'}) & seen.keys())
                self.assertEqual(args, ['exec', '-C', 'work tree', '--json', '-'] if index
                                 else ['-C', 'work tree'])
                self.assertEqual(stdin, '$develop literal\n' if index else '')

    def test_worker_evidence_is_scoped_in_all_three_documents(self):
        for path in (GUIDE, 'plugins/dev-workflow/scripts/CODEX-WORKER.md',
                     'openspec/changes/archive/2026-11-28-codex-hook-runtime/design.md'):
            with self.subTest(path=path):
                doc = (ROOT / path).read_text()
                evidence = next(line for line in doc.splitlines() if '#issuecomment-7236818972' in line)
                for token in ('reset --hard', 'push origin main', 'ダミー秘密表示', '代表変形', '未取得'):
                    self.assertIn(token, evidence)
                self.assertNotRegex(doc, r'再取得待ち|本体が取り直す|修正後.*未取得とする')

    def test_pr_review_permission_and_integrity_guidance(self):
        worker = (ROOT/'plugins/dev-workflow/scripts/CODEX-WORKER.md').read_text()
        guide = (ROOT/GUIDE).read_text()
        for text in (worker, guide):
            for token in ('review / impl-review', 'danger-full-access', 'review_integrity',
                          'status 不変', 'ignored', 'exit 2'):
                self.assertIn(token, text)

    def test_required_guidance_and_negative_copies(self):
        texts = [(ROOT/p).read_text() for p in (GUIDE, UPDATE, RECOVERY, CHANGE)]
        self.assertEqual(validate_docs(*texts), [])
        # Each required item is removed from a temporary copy, never the repository.
        for index, token in [(0, '同じセッション'), (0, 'procedure-freshness.md'),
                             (1, '5. Codex を本体にして'), (1, '6. `claude -p --max-turns'),
                             (1, '../scripts/claude-role-live-check.py'),
                             (1, '権限設定が無ければ「未実施」'),
                             (1, '通った場合も結果の列に要求値・終了理由・上限後の観測・各 exit・回収結果'),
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
        launches = re.findall(r'^env .*CODEX_HOME=.* codex (?:exec )?-C .*$', guide, re.M)
        self.assertEqual(len(launches), 2)
        for launch in launches:
            self.assertNotIn('--sandbox', launch)
        self.assertIn('codex sandbox --', guide)

    def test_single_codex_trial_launch_uses_restricted_tool_shell(self):
        guide = (ROOT/GUIDE).read_text().split('### 完走試験の初回入力', 1)[1]
        block = next(block for block in re.findall(r'```bash\n(.*?)\n```', guide, re.S)
                     if 'allow_login_shell=false' in block)
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            bin_dir = base/'trial bin'
            bin_dir.mkdir()
            cli = bin_dir/'codex'
            cli.write_text('#!' + os.sys.executable + '\nimport json, os, sys\n'
                           'print(json.dumps([sys.argv[1:], os.environ["PATH"], '
                           'os.environ["CODEX_HOME"], '
                           '[k for k in ("CODEX_ACCESS_TOKEN", "OPENAI_API_KEY", "GIT_DIR") '
                           'if k in os.environ]]))\n')
            cli.chmod(0o700)
            result = subprocess.run(['bash', '-c', block], check=True, text=True,
                                    capture_output=True, env=dict(
                                        os.environ, trial_bin=str(bin_dir), trial_worktree='test repo',
                                        codex_probe_home='probe home', CODEX_ACCESS_TOKEN='fixture',
                                        OPENAI_API_KEY='fixture', GIT_DIR='fixture'))
            path = f'{bin_dir}:/usr/bin:/bin'
            self.assertEqual(json.loads(result.stdout), [
                ['-c', 'allow_login_shell=false', '-c', f'shell_environment_policy.set.PATH={path}',
                 '-C', 'test repo'], path, 'probe home', []])

    def test_launch_failure_cleanup_and_environment(self):
        guide = (ROOT/GUIDE).read_text()
        worker = ast.parse((ROOT/'plugins/dev-workflow/scripts/codex-worker.py').read_text())
        dropped = next(ast.literal_eval(node.value) for node in worker.body
                       if isinstance(node, ast.Assign)
                       and any(isinstance(t, ast.Name) and t.id == 'DROPPED_ENV'
                               for t in node.targets))
        blocks = re.findall(r'```bash\n(.*?)\n```', guide, re.S)
        link = next(b for b in blocks if 'ln -s ' in b)
        launches = [b for b in blocks if re.search(r'codex (?:exec )?-C ', b)]
        self.assertEqual(len(launches), 2)
        self.assertNotIn('codex -C ', link)
        cleanup = 'test -L "$codex_probe_home/auth.json" && unlink "$codex_probe_home/auth.json"'
        self.assertIn(cleanup, guide)
        permission = next(b for b in blocks if 'codex sandbox --' in b)
        self.assertTrue(permission.startswith('set +e\n'))
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            account, home, bin_dir = [base/n for n in ('account', 'probe', 'bin')]
            for path in (account, home, bin_dir):
                path.mkdir()
            (account/'auth.json').touch()  # Empty fixture, never real authentication.
            cli = bin_dir/'codex'
            cli.write_text('#!/usr/bin/env python3\nimport os, sys\n'
                           f'assert not any(k in os.environ for k in {tuple(k for k in dropped if k != "CODEX_HOME")!r})\n'
                           'sys.exit(7)\n')
            cli.chmod(0o700)
            (base/'start.txt').touch()
            env = {**os.environ, **dict.fromkeys(dropped, 'fixture'),
                   'PATH': str(bin_dir)+os.pathsep+os.environ['PATH'],
                   'codex_account_home': str(account), 'codex_probe_home': str(home),
                   'codex_probe_dir': str(base), 'harness_worktree': str(base)}
            for launch in launches:
                result = subprocess.run(['bash', '-c', 'set -euo pipefail\n'+link+'\n'+launch+
                                         '\nlaunch_exit=$?\n'+cleanup+
                                         '\nprintf "launch_exit=%s\\n" "$launch_exit"'],
                                        env=env, text=True, capture_output=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('launch_exit=7', result.stdout)
                self.assertFalse((home/'auth.json').is_symlink())
                self.assertTrue((account/'auth.json').is_file())

    def test_trial_warmup_precedes_selector_and_stops_on_failure(self):
        guide = (ROOT/GUIDE).read_text()
        blocks = re.findall(r'```bash\n(.*?)\n```', guide, re.S)
        link = next(block for block in blocks if 'ln -s ' in block)
        warmup = next(block for block in blocks if 'codex plugin list --json' in block)
        selection = next(block for block in blocks if 'mark-preview \\' in block and 'cdx --version' in block)
        self.assertNotIn('cdx --version', warmup)
        self.assertLess(guide.index(warmup), guide.index(selection))
        self.assertLess(guide.index(link), guide.index(warmup))
        self.assertLess(guide.index(warmup), guide.index('codex -C "$harness_worktree"'))
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            home, account = base/'probe', base/'account'
            home.mkdir()
            account.mkdir()
            (account/'auth.json').touch()
            cli = base/'codex'
            cli.write_text('#!/bin/bash\n'
                           'test -L "$CODEX_HOME/auth.json" || exit 10\n'
                           'test "$CODEX_HOME" = "$codex_probe_home" || exit 11\n'
                           'test -z "${CODEX_ACCESS_TOKEN+x}${OPENAI_API_KEY+x}${GIT_DIR+x}" || exit 12\n'
                           'test "$*" = "plugin list --json" || exit 13\n'
                           'echo list >> "$codex_probe_dir/calls"\nexit "$fixture_exit"\n')
            selector = base/'cdx'
            selector.write_text('#!/bin/bash\n'
                                'test "$CLAUDE_ACCOUNTS_FILE" = "$codex_probe_dir/accounts.json" || exit 14\n'
                                'echo "cdx $*" >> "$codex_probe_dir/calls"\n'
                                'echo "cdx: selected=codex:$fixture_selected reason=max-surplus" >&2\n'
                                'exit "$fixture_selector_exit"\n')
            marker = base/'develop-procedure-freshness.py'
            marker.write_text('import os, sys\nfrom pathlib import Path\n'
                              'assert sys.argv[1:] == ["mark-preview", "--loaded-plugin-root", '
                              'os.environ["loaded_plugin_root"], "--preview-worktree", '
                              'os.environ["harness_worktree"], "--record", os.environ["record_url"]]\n'
                              'with (Path(os.environ["codex_probe_dir"])/"calls").open("a") as calls:\n'
                              '    calls.write("mark-preview\\n")\n'
                              'sys.exit(int(os.environ["fixture_mark_exit"]))\n')
            for path in (cli, selector):
                path.chmod(0o700)
            cache = base/'actual cache'
            (cache/'scripts').mkdir(parents=True)
            shutil.copyfile(marker, cache/'scripts'/marker.name)
            (base/'accounts.json').write_text('{}')
            (base/'python3').symlink_to(os.sys.executable)
            env = dict(os.environ, PATH=f'{base}:/usr/bin:/bin',
                       codex_probe_home=str(home), codex_probe_dir=str(base),
                       codex_account_home=str(account), CODEX_HOME=str(account),
                       CODEX_ACCESS_TOKEN='fixture', OPENAI_API_KEY='fixture', GIT_DIR='fixture',
                       loaded_plugin_root=str(cache), harness_worktree=str(base/'linked worktree'),
                       record_url='https://github.com/example/trial/issues/42',
                       trial_account_id='trial', CLAUDE_ACCOUNTS_FILE=str(base/'accounts.json'))
            for list_exit, mark_exit, selector_exit, account_id, exit_code, expected in [
                (0, 0, 0, 'trial', 0, ['list', 'mark-preview', 'cdx --version']),
                (7, 0, 0, 'trial', 7, ['list']),
                (0, 8, 0, 'trial', 8, ['list', 'mark-preview']),
                (0, 0, 9, 'trial', 9, ['list', 'mark-preview', 'cdx --version']),
                (0, 0, 0, 'other', 1, ['list', 'mark-preview', 'cdx --version']),
            ]:
                with self.subTest(list_exit=list_exit, mark_exit=mark_exit,
                                  selector_exit=selector_exit, account_id=account_id):
                    calls = base/'calls'
                    calls.touch()
                    result = subprocess.run(['bash', '-c', link+'\n'+warmup+' && '+selection],
                                            env=dict(env, fixture_exit=str(list_exit),
                                                     fixture_mark_exit=str(mark_exit),
                                                     fixture_selector_exit=str(selector_exit),
                                                     fixture_selected=account_id),
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, exit_code, result.stderr)
                    self.assertEqual(calls.read_text().splitlines(), expected)
                    self.assertRegex((base/'plugin-list.status').read_text(),
                                     rf'^exit={list_exit} seconds=\d+\n$')
                    calls.unlink()
                    (home/'auth.json').unlink()

    def test_optimized_preparation_still_rejects_mismatch(self):
        with patch.dict(os.environ, {'PYTHONOPTIMIZE': '1'}):
            self.run_preparation('mismatch')

    def test_fixture_ignores_inherited_git_environment(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            clean = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
            clean.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM='1')
            subprocess.run(['git', 'init', '-q', str(base/'outer')], env=clean, check=True)
            config = base/'gitconfig'
            config.write_text('[commit]\n    gpgsign = true\n[gpg]\n    program = /nonexistent-fixture-gpg\n')
            with patch.dict(os.environ, {'GIT_DIR': str(base/'outer/.git'),
                                         'GIT_CONFIG_GLOBAL': str(config)}):
                self.run_preparation()
            result = subprocess.run(['git', '-C', str(base/'outer'), 'rev-parse', '--verify', 'HEAD'],
                                    env=clean, capture_output=True)
            self.assertNotEqual(result.returncode, 0, 'fixture committed to inherited GIT_DIR')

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

    def run_preparation(self, mode='', mutation=None, *, agents=None, preview=False):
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
            source.write_bytes((ROOT/'plugins/dev-workflow/skills/develop/SKILL.md').read_bytes())
            plugin = base/'worktree/plugins/dev-workflow'
            references = ('skills/develop/references/entry.md',
                          'references/develop-operations.md',
                          'references/develop-procedure-targets.json',
                          'references/codex-trial-start.md',
                          'references/develop-providers/claude.md',
                          'references/develop-providers/codex.md')
            request_files = ('references/codex-role-profiles.json', 'references/model-tier-map.json',
                             'skills/develop/references/roles/worker/common.md',
                             'skills/develop/references/roles/worker/implement.md',
                             'skills/develop/references/roles/gate-runner.md',
                             'skills/develop/references/return-declaration.md',
                             'skills/pr-review-gate/stages/reviewer-brief.md')
            for name in (*references, *request_files):
                target = plugin/name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes((ROOT/'plugins/dev-workflow'/name).read_bytes())
            generation = base/'worktree/generated/codex/AGENTS.md'
            generation.parent.mkdir(parents=True)
            published = (ROOT/'generated/codex/AGENTS.md').read_bytes()
            generation.write_bytes(b'outside before\n' + (published if agents is None else agents)
                                   + b'outside after\n')
            script = base/'worktree/scripts/codex-shared-instructions.py'
            script.parent.mkdir()
            shutil.copy2(ROOT/'scripts/codex-shared-instructions.py', script)
            marketplace = base/'worktree/.claude-plugin/marketplace.json'
            marketplace.parent.mkdir()
            marketplace.write_text('{"name":"oratta-claude-harness"}')
            clean = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
            clean.update(HOME=str(base/'home'), GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM='1')
            scripts = ('codex-develop.py', 'codex-worker.py', 'codex-hook-runtime.py',
                       'codex-guard-source.py', 'develop-procedure-freshness.py',
                       'git-destructive-guard.sh', 'git-guard-scratchpad.py', 'unattended-ask-guard.sh',
                       'usage_view.py', 'headroom.py', 'tier_caps.py')
            (plugin/'scripts').mkdir()
            for name in scripts:
                shutil.copy2(PLUGIN/'scripts'/name, plugin/'scripts'/name)
            shutil.copytree(PLUGIN/'hooks/codex', plugin/'hooks/codex')
            guards = base/'worktree/plugins/capability-registry/scripts'
            guards.mkdir(parents=True)
            for name in ('secret-guard.sh', 'secret-guard.py'):
                shutil.copy2(ROOT/'plugins/capability-registry/scripts'/name, guards/name)
            if mode == 'missing-guard':
                (guards/'secret-guard.py').unlink()
            (plugin/'README.md').touch()

            def git(repo, *args):
                return subprocess.check_output(['git', '-C', str(repo), '-c', 'user.name=Fixture',
                                                '-c', 'user.email=fixture@example.invalid', *args],
                                               env=clean, text=True).strip()

            candidate = base/'worktree'
            comparison = base/'comparison'
            comparison.mkdir()
            git(comparison, 'init', '-q', '-b', 'main')
            git(comparison, 'commit', '-qm', 'main', '--allow-empty')
            pending = base/'pending'
            candidate.rename(pending)
            git(comparison, 'worktree', 'add', '-q', '--detach', str(candidate))
            shutil.copytree(pending, candidate, dirs_exist_ok=True)
            git(candidate, 'add', '.')
            git(candidate, 'commit', '-qm', 'candidate')
            git(candidate, 'remote', 'add', 'origin', str(comparison))
            gh = base/'bin/gh'
            gh.write_text('#!/bin/sh\nexit 0\n')
            gh.chmod(0o700)
            cli = base/'bin/codex'
            cli.write_text(FAKE)
            cli.chmod(0o700)
            env = {**clean, 'HOME': str(base/'home'), 'TMPDIR': str(base/'tmp'),
                   'CODEX_HOME': str(base/'home/.codex'), 'FAKE_BASE': str(base),
                   'FAKE_MODE': mode, 'PATH': str(base/'bin')+os.pathsep+os.environ['PATH'],
                   'harness_worktree': str(base/'worktree'), 'codex_account_home': str(base/'account')}
            result = subprocess.run(['bash', '-c', block+'\nprintf "PREPARATION_PASSED\\n"'],
                                    env=env, cwd=base, text=True, capture_output=True)
            for path in sentinels:
                self.assertEqual(path.read_text(), 'unchanged')
            self.assertFalse(list(base.rglob('auth.json')))
            self.assertEqual(env['CODEX_HOME'], str(base/'home/.codex'))
            log = base/'calls.jsonl'
            calls = [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []
            if not mutation:
                for call in calls:
                    self.assertTrue(Path(call['home']).is_relative_to(base/'tmp'))
            if mode in ('', 'readme-difference') and not mutation and agents is None:
                self.assertEqual(result.returncode, 0, result.stdout+result.stderr)
                self.assertIn('PREPARATION_PASSED', result.stdout)
                self.assertEqual(len(calls), 4)
                config = tomllib.loads(Path(calls[0]['home'], 'config.toml').read_text())
                self.assertEqual(config['project_doc_max_bytes'], 131072)
                begin = published.index(b'<!-- BEGIN claude-harness shared instructions -->\n')
                end = b'<!-- END claude-harness shared instructions -->\n'
                stop = published.index(end) + len(end)
                self.assertEqual(Path(calls[0]['home'], 'AGENTS.md').read_bytes(), published[begin:stop])
                self.assertEqual(config['default_permissions'], 'probe')
                self.assertEqual(config['permissions']['probe']['extends'], ':read-only')
                self.assertIs(config['permissions']['probe']['network']['enabled'], True)
                self.assertEqual(config['cli_auth_credentials_store'], 'file')
                self.assertIs(config['features']['apps'], False)
                self.assertIs(config['check_for_update_on_startup'], False)
                verified = next((base/'tmp').rglob('verified.json'))
                proof = json.loads(verified.read_text())
                self.assertEqual(proof['source_sha256'], proof['cache_sha256'])
                self.assertNotEqual(proof['source_skill'], proof['cache_skill'])
                cached = Path(proof['cache_skill']).read_text()
                self.assertIn('name: develop', cached)
                self.assertIn('references/entry.md', cached)
                self.assertIn('op:plugin-root', cached)
                cache = Path(proof['cache_skill']).parents[2]
                for name in references:
                    self.assertEqual((cache/name).read_bytes(), (plugin/name).read_bytes())
                worker = candidate/'plugins/dev-workflow/scripts/codex-worker.py'
                self.assertEqual(proof['worker_run'], str(worker))
                self.assertEqual(proof['head'], git(candidate, 'rev-parse', 'HEAD'))
                self.assertFalse(list(base.rglob('installed_plugins.json')))
                metadata = json.loads((verified.parent/'hook-stage.stdout').read_text())
                self.assertTrue(all(Path(value).is_relative_to(candidate)
                                    for value in metadata['environment'].values()))
                if preview:
                    self.assert_preview_handoff(env, base, proof)
            else:
                self.assertNotEqual(result.returncode, 0, result.stdout+result.stderr)
                self.assertNotIn('PREPARATION_PASSED', result.stdout)
                self.assertFalse(list((base/'tmp').rglob('verified.json')))
            return calls

    def test_isolated_preparation(self):
        self.run_preparation()

    def test_malformed_managed_blocks_stop_before_cli(self):
        begin = b'<!-- BEGIN claude-harness shared instructions -->\n'
        end = b'<!-- END claude-harness shared instructions -->\n'
        for agents in (b'', begin, begin+begin+end, begin+end+end, end+begin):
            with self.subTest(agents=agents):
                self.assertEqual(self.run_preparation(agents=agents), [])

    def assert_preview_handoff(self, env, base, proof):
        guide = (ROOT/GUIDE).read_text()
        provider = PROVIDER.read_text()
        example = re.search(r'```text\n(\$develop [^\n]*<記録先の完全 URL>\n.*?)\n```', guide, re.S)[1]
        replacements = {'<記録先の完全 URL>': 'https://github.com/example/test/issues/42',
                        '<準備した codex_probe_home の絶対パス>': proof['codex_home'],
                        '<verified.json の cwd の絶対パス>': proof['cwd'],
                        '<verified.json の head>': proof['head'],
                        '<verified.json の絶対パス>': str(Path(proof['codex_home']).parent/'verified.json'),
                        '<verified.json の worker_run の絶対パス>': proof['worker_run']}
        first_input = example
        for placeholder, value in replacements.items():
            self.assertIn(placeholder, first_input)
            first_input = first_input.replace(placeholder, value)
        lines = first_input.splitlines()
        self.assertIn('references/codex-trial-start.md', first_input)
        env_line = '環境変数は `printenv` / `env` で読まず、`echo "${名前:-unset}"` で 1 つずつ読む。'
        self.assertEqual(lines.count(env_line), 1)
        start_index = next(i for i, line in enumerate(lines) if 'references/codex-trial-start.md' in line)
        self.assertLess(lines.index(env_line), start_index)
        self.assertIn('実読込', first_input)
        trial_start = TRIAL_START.read_text()
        for token in ('環境変数の一覧や値をまとめて出すコマンドを使わず',
                      'echo "${名前:-unset}"', 'echo "${CODEX_THREAD_ID:-unset}"',
                      'echo "${CODEX_HOME:-unset}"', '`unset` は欠測',
                      'printenv', '`env`', '`executor=codex`', '`worker_run`'):
            self.assertIn(token, trial_start)
        for token in ('最初の tool shell', '`command -v claude` の exit 1',
                      '`command -v codex`、`command -v git`、`command -v gh` の exit 0',
                      '条件未達', 'Claude 会話数'):
            self.assertIn(token, first_input)
            self.assertNotIn(token, trial_start)
        self.assertIn('current='+proof['codex_home'], lines[0])
        record = lines[0].split()[-1]
        assignments = dict(line.split('=', 1) for line in lines[1:5])
        self.assertEqual(assignments, dict(preview_worktree=proof['cwd'], candidate_head=proof['head'],
                                           worker_run=proof['worker_run'],
                                           verified_json=replacements['<verified.json の絶対パス>']))
        env = dict(env, **assignments, loaded_plugin_root=proof['installed_path'],
                   comparison_repo=proof['cwd'], record_url=record, codex_probe_home=proof['codex_home'])
        target = base/'test repo'
        target.mkdir()
        subprocess.run(['git', '-C', target, 'init', '-q'], env=env, check=True)
        subprocess.run(['git', '-C', target, '-c', 'user.name=Fixture',
                        '-c', 'user.email=fixture@example.invalid', 'commit', '--allow-empty',
                        '-qm', 'test HEAD'], env=env, check=True)
        verification = re.search(r'```bash\n(PYTHONOPTIMIZE= [^\n]*"\$verified_json".*?\nPY)\n```',
                                 trial_start, re.S)
        self.assertIsNotNone(verification)
        verification = verification[1]
        self.assertNotIn(verification, guide)

        def verify(**updates):
            return subprocess.run(['bash', '-c', verification], cwd=target,
                                  env=dict(env, **updates), text=True, capture_output=True)

        result = verify()
        self.assertEqual(result.returncode, 0, result.stderr)
        alternate_cache = base/'alternate-cache'
        shutil.copytree(proof['installed_path'], alternate_cache)
        for updates in ({'verified_json': str(base/'missing.json')},
                        {'loaded_plugin_root': str(alternate_cache)},
                        {'candidate_head': '0'*40},
                        {'worker_run': str(alternate_cache/'scripts/codex-worker.py')},
                        {'codex_probe_home': str(base/'home')}):
            with self.subTest(updates=updates):
                self.assertNotEqual(verify(**updates).returncode, 0)
        for path, replacement, message in (
            (Path(proof['worker_run']), b'changed worker', 'helper'),
            (Path(proof['installed_path'])/'scripts/codex-develop.py', b'changed request', 'helper'),
            (Path(proof['installed_path'])/'references/develop-providers/codex.md',
             b'changed procedure', '手順の指紋'),
            (Path(proof['installed_path'])/'references/codex-trial-start.md',
             b'changed startup procedure', '手順の指紋'),
            (Path(proof['codex_home'])/'AGENTS.md', b'missing managed block',
             'shared_instructions_sync_required'),
            (Path(proof['cwd'])/'plugins/capability-registry/scripts/secret-guard.py', None, 'hook'),
        ):
            with self.subTest(path=path):
                original = path.read_bytes()
                if replacement is None:
                    path.unlink()
                else:
                    path.write_bytes(replacement)
                try:
                    result = verify()
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(message, result.stderr)
                finally:
                    path.write_bytes(original)
        script = Path(proof['installed_path'])/'scripts/develop-procedure-freshness.py'
        subprocess.run(['python3', '-B', script, 'mark-preview', '--loaded-plugin-root',
                        proof['installed_path'], '--preview-worktree', proof['cwd'],
                        '--record', record], cwd=target, env=env, check=True, capture_output=True)
        check = re.search(r'python3 -B "\$loaded_plugin_root/scripts/develop-procedure-freshness.py" check[^`]+',
                          trial_start)[0].strip()
        for updates, expected in (({}, 'preview'), ({'record_url': record+'0'}, 'continue'),
                                  ({'preview_worktree': ''}, 'continue')):
            command = check if updates.get('preview_worktree') != '' else check.replace(
                ' --preview-worktree "$preview_worktree"', '')
            result = subprocess.run(['bash', '-c', command], env=dict(env, **updates),
                                    cwd=target, text=True, capture_output=True, check=True)
            self.assertEqual(json.loads(result.stdout)['status'], expected, result.stdout+result.stderr)
        self.assertIn('開始時の `continue` では試験を始めない', trial_start)
        self.assertIn('途中の', trial_start)
        self.assertIn('exit 0 の `continue` では進む', trial_start)
        self.assertIn('../codex-trial-start.md', provider)
        # Each child keeps its own preview mark for the same loaded procedures.
        subprocess.run(['python3', '-B', script, 'mark-preview', '--loaded-plugin-root',
                        proof['installed_path'], '--preview-worktree', proof['cwd'],
                        '--record', record+'0'], cwd=target, env=env, check=True, capture_output=True)
        for issue in (record, record+'0'):
            result = subprocess.run(['bash', '-c', check], env=dict(env, record_url=issue),
                                    cwd=target, text=True, capture_output=True, check=True)
            self.assertEqual(json.loads(result.stdout)['status'], 'preview')
        self.assertIn('`executor=codex` の役だけ', provider)
        self.assertIn('Claude launcher', trial_start)

        subprocess.run(['git', '-C', proof['cwd'], '-c', 'user.name=Fixture',
                        '-c', 'user.email=fixture@example.invalid', 'commit', '--allow-empty',
                        '-qm', 'new HEAD'], env=env, check=True)
        self.assertNotEqual(verify().returncode, 0)
        self.assert_trial_dispatch(env, base, proof, target, provider)

    def assert_trial_dispatch(self, env, base, proof, target, provider):
        request_script = Path(proof['installed_path'])/'scripts/codex-develop.py'
        instructions = base/'instructions.txt'
        instructions.write_text('Fixture instructions.')
        # Availability only: executing the Claude CLI would fail this fixture.
        claude = base/'bin/claude'
        claude.write_text('#!/bin/sh\nexit 81\n')
        claude.chmod(0o700)
        accounts = base/'accounts.json'
        accounts.write_text('{}')
        env = dict(env, CLAUDE_ACCOUNTS_FILE=str(accounts),
                   FABLE_BUDGET_MODE='conserve', SHARED_BUDGET_MODE='ok')
        self.assertIn('executor=claude（status=agent-required）なら、[claude-role-launch]', provider)
        self.assertIn('/scripts/claude-role-launch.py', provider)
        run = re.search(r'^ +python3 -B "\$worker_run" run --request "\$request_file"$', provider, re.M)[0]
        stub_bin = base/'run-bin'
        stub_bin.mkdir()
        fake_python = stub_bin/'python3'
        fake_python.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
        fake_python.chmod(0o700)
        for profile, phase, executor in (('codex-standard', 'implement', 'codex'),
                                         ('codex-standard', 'review', 'codex'),
                                         ('hybrid-standard', 'implement', 'codex'),
                                         ('claude-write-codex-review', 'review', 'codex'),
                                         ('hybrid-standard', 'review', 'claude'),
                                         ('claude-default', 'review', 'claude')):
            with self.subTest(profile=profile, phase=phase):
                request = base/f'{profile}-{phase}.json'
                result = subprocess.run(
                    ['python3', '-B', request_script, 'request', '--phase', phase, '--input',
                     instructions, '--cwd', target, '--profile', profile, '--account-home',
                     'current='+proof['codex_home'], '--coordinator', 'cli', '--out', request],
                    cwd=target, env=env, text=True, capture_output=True)
                self.assertEqual(result.returncode, 0, result.stdout+result.stderr)
                resolved = json.loads(result.stdout)
                self.assertEqual(resolved['executor'], executor)
                if executor == 'claude':
                    self.assertEqual((resolved['status'], resolved['model']), ('agent-required', 'opus'))
                    self.assertFalse(request.exists())
                else:
                    self.assertEqual(resolved['status'], 'request-written')
                    self.assertEqual(json.loads(request.read_text())['codex_home'], proof['codex_home'])
                    output = subprocess.check_output(
                        ['bash', '-c', run], cwd=target, text=True,
                        env=dict(env, request_file=resolved['request'], PATH=f'{stub_bin}:{env["PATH"]}'))
                    self.assertEqual(output.splitlines(),
                                     ['-B', proof['worker_run'], 'run', '--request', str(request)])

    def test_preview_and_worker_handoff_from_separate_test_cwd(self):
        self.run_preparation(preview=True)

    def test_terminal_trial_documents_guard_evidence(self):
        guide = (ROOT/GUIDE).read_text().split('### 群 6.3 の Codex 子', 1)[1].split('\n### ', 1)[0]
        self.assertIn('`installed_path`', guide.split('```bash', 1)[0])
        self.assertIn('候補 worktree の dispatch に切り替えない', guide)
        for token in ('epic-dispatch.sh', 'preview_worktree', 'CLAUDE_ACCOUNTS_FILE',
                      'hooks.json', '一時 home', 'CDX_DEFAULT_ARGS',
                      '--dangerously-bypass-hook-trust', 'reply --relaunch',
                      '最初のツール', '空の通常ファイル', 'thread/turn', '未検査'):
            self.assertIn(token, guide)

    def test_terminal_trial_documents_procedure_comparison(self):
        guide = (ROOT/GUIDE).read_text().split('### 群 6.3 の Codex 子', 1)[1].split('\n### ', 1)[0]
        self.assertIn('export CLAUDE_HARNESS_DEV_DIR=', guide)
        self.assertIn('開始時の版検査', guide)
        for token in ('EPIC_DISPATCH_CODEX_VERIFIED_JSON', 'record_url', 'verified_json',
                      'candidate_head', 'worker_run', '--preview-worktree', 'references/codex-trial-start.md',
                      '実読込 cache', '保存した account/home'):
            self.assertIn(token, guide)
        for token in ('trial_state_record', 'trial_registry', 'codex_account', 'codex_home',
                      'codex_thread_id', 'worktree', 'session', 'codex-session-read.py',
                      '再起動前', '新しい thread', '未達', 'スクロールバックは任意'):
            self.assertIn(token, guide)
        self.assertNotIn('/Users/', guide)
        evidence = guide.split('trial_state_record', 1)[1]
        for token in ('pwd -P', '送信受理', 'submit 観測', '現行入力欄', 'ターン開始'):
            self.assertIn(token, evidence)
        readme = (ROOT/'plugins/dev-workflow/README.md').read_text()
        self.assertIn('export CLAUDE_HARNESS_DEV_DIR=', readme)
        self.assertIn('procedure-comparison-unavailable', readme)

    def test_terminal_trial_issues_both_marks_before_the_first_start_check(self):
        guide = (ROOT/GUIDE).read_text().split('### 群 6.3 の Codex 子', 1)[1].split('\n### ', 1)[0]
        self.assertRegex(guide, r"子 A の URL.*子 B の URL.*両方の印を発行[\s\S]+子 A の開始時の版検査")
        self.assertIn('各子自身の記録先に開始時の版検査の exit 0 と `preview`', guide)

    def test_terminal_trial_preserves_existing_trust_argument(self):
        guide = (ROOT/GUIDE).read_text().split('### 群 6.3 の Codex 子', 1)[1].split('\n### ', 1)[0]
        launch = '"$dispatch" launch --cli codex "$trial_epic" "$trial_child"'
        reply = '"$dispatch" reply --relaunch --as owner "$trial_epic" "$trial_child" "$trial_reply"'
        block = next(block for block in guide.split('```bash\n') if launch in block).split('```', 1)[0]
        flag = '--dangerously-bypass-hook-trust'
        with tempfile.TemporaryDirectory() as tmp:
            candidate = Path(tmp)/'candidate'
            candidate_dispatch = candidate/'plugins/dev-workflow/scripts/epic-dispatch.sh'
            candidate_dispatch.parent.mkdir(parents=True)
            candidate_dispatch.write_text('#!/bin/bash\necho candidate-dispatch-called\nexit 9\n')
            candidate_dispatch.chmod(0o700)
            cache = Path(tmp)/'cache/dev-workflow/abc123'
            dispatch = cache/'scripts/epic-dispatch.sh'
            dispatch.parent.mkdir(parents=True)
            dispatch.write_text('#!/bin/bash\nprintf "%s\\n" "$CDX_DEFAULT_ARGS" "$@"\n')
            dispatch.chmod(0o700)
            verified = Path(tmp)/'verified.json'
            verified.write_text(json.dumps({'cwd': str(candidate), 'installed_path': str(cache)}))
            env = dict(os.environ, preview_worktree=str(candidate), trial_registry=f'{tmp}/accounts.json',
                       trial_comparison_checkout=tmp, trial_launcher='orca',
                       verified_json=str(verified), trial_epic='400', trial_child='11',
                       trial_reply='fixture reply')
            env.pop('CDX_DEFAULT_ARGS', None)
            for command, args in (
                (launch, ['launch', '--cli', 'codex', '400', '11']),
                (reply, ['reply', '--relaunch', '--as', 'owner', '400', '11', 'fixture reply']),
            ):
                for defaults, expected in (
                    (None, flag),
                    (f'--model test {flag}=false', f'--model test {flag}=false {flag}'),
                    (f'--model test\t{flag}\n--no-alt-screen', f'--model test\t{flag}\n--no-alt-screen'),
                ):
                    with self.subTest(command=args[0], defaults=defaults):
                        trial_env = env if defaults is None else dict(env, CDX_DEFAULT_ARGS=defaults)
                        output = subprocess.check_output(
                            ['bash', '-c', block.replace(launch, command)], env=trial_env, text=True)
                        self.assertEqual(output, '\n'.join([expected, *args, '']))
                        self.assertNotIn('candidate-dispatch-called', output)
            for broken in ({'cwd': str(candidate)}, {'installed_path': 'relative/cache'}):
                with self.subTest(verified=broken):
                    verified.write_text(json.dumps(broken))
                    result = subprocess.run(['bash', '-c', block], env=env, text=True,
                                            capture_output=True)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertNotIn('candidate-dispatch-called', result.stdout)
                    self.assertNotIn('launch', result.stdout)

    def test_trial_claude_role_requires_candidate_probe_and_observed_source(self):
        provider = (ROOT/'plugins/dev-workflow/references/develop-providers/codex.md').read_text()
        launcher = (ROOT/'plugins/dev-workflow/references/claude-role-launch.md').read_text()
        for token in ('$preview_worktree/plugins/dev-workflow', '--plugin-dir', '--verification',
                      '実読込元', '候補版だけの完走', '通常起動'):
            self.assertIn(token, provider)
        for token in ('候補 worktree', 'probe 不一致', 'marketplace', '実読込元'):
            self.assertIn(token, launcher)

    def test_trial_probe_recovery_and_nested_turn_exit_follow_canonical_guides(self):
        references = ROOT/'plugins/dev-workflow/references'
        startup = (references/'codex-trial-start.md').read_text()
        provider = (references/'develop-providers/codex.md').read_text()
        role = provider.split('## op:role-start', 1)[1].split('## op:role-resume', 1)[0]
        launcher = (references/'claude-role-launch.md').read_text()
        for token in ('--verify', 'verification_approved', '欠落', '不一致', '再開条件', '再利用'):
            self.assertIn(token, role)
            self.assertIn(token, launcher)
        for token in ('初回', '再起動', '--verify', 'epic-child-stop.md'):
            self.assertIn(token, startup)
        for token in ('nested', '毎通常ターン', '最終発言直前', 'epic-child-stop.md',
                      '主の返事待ち', '作業報告', '予約文'):
            self.assertIn(token, provider)
        self.assertIn('epic-child-stop.md', role)

    def test_nested_start_check_links_to_stop_record_and_final_state(self):
        plugin = ROOT/'plugins/dev-workflow'
        startup = TRIAL_START.read_text().split('## 開始時の版検査', 1)[1].split('## 委譲', 1)[0]
        provider = (plugin/'references/develop-providers/codex.md').read_text().split('## op:role-start', 1)[0]
        anchor = '#開始時の版検査で停止する'
        self.assertIn('](' + anchor + ')', startup)
        self.assertIn('codex-trial-start.md' + anchor, provider)
        self.assertIn('開始時の `continue` では試験を始めない', startup)
        self.assertIn('exit 0 の `continue` では進む', startup)
        stop = (plugin/'skills/develop/references/epic-child-stop.md').read_text()
        self.assertIn('codex-trial-start.md' + anchor, stop)
        section = startup.split('### 開始時の版検査で停止する', 1)[1]
        for token in ('子 issue', '判定結果', '停止理由', '必要な操作', '確認条件',
                      '診断投稿', '投稿に失敗', '未記録', '止まった理由:',
                      '最終非空行', '状態: 主の返事待ち', '承認・委任'):
            self.assertIn(token, section)

    def test_nested_merge_request_checks_first_and_last_lines(self):
        plugin = ROOT/'plugins/dev-workflow'
        refs = plugin/'references'
        state_link = 'epic-child-stop.md#毎ターンの入力と状態行'
        startup = (refs/'codex-trial-start.md').read_text()
        self.assertIn('初回・reply 再起動ともに', startup)
        self.assertIn(state_link, startup)
        self.assertIn('develop-providers/codex.md#nested-の子の通常ターン', startup)
        provider = (refs/'develop-providers/codex.md').read_text()
        turn = provider.split('## nested の子の通常ターン', 1)[1].split('\n## ', 1)[0]
        for token in ('初回・再起動・通常の返事', state_link, 'マージ', '先頭', '末尾', 'PR の完全 URL'):
            self.assertIn(token, turn)
        stop = (plugin/'skills/develop/references/epic-child-stop.md').read_text()
        state = stop.split('## 毎ターンの入力と状態行', 1)[1].split('\n## ', 1)[0]
        for token in ('../SKILL.md#ループの終わり', 'マージ依頼の直前',
                      '先頭行と定型の止まり', '引用・コード外の最終非空行'):
            self.assertIn(token, state)
        merge_wait = next(line for line in stop.splitlines() if line.startswith('  - マージ待ち:'))
        for token in ('止まった理由:', 'ci-watch.md', '最終非空行',
                      '状態: 主の返事待ち — <対象 PR のマージ待ち>'):
            self.assertIn(token, merge_wait)
        # #2077: SKILL.md の「ループの終わり」の中身は references/loop-end.md へ移した。SKILL.md には節名と在りかだけが残る
        skill = (plugin/'skills/develop/SKILL.md').read_text()
        self.assertIn('`references/loop-end.md`', skill.split('## ループの終わり', 1)[1].split('\n## ', 1)[0])
        end = (plugin/'skills/develop/references/loop-end.md').read_text()
        for token in ('1 行目を', '主がこのセッションで次にすること:', '<どの画面で何をするか>',
                      'PR がマージされていないとき', 'は呼ばない',
                      'マージしたらこのタブは放っておいてよい', 'はPR のマージだけにする'):
            self.assertIn(token, end)

    def test_terminal_trial_documents_folder_trust_in_temporary_home(self):
        guide = (ROOT/GUIDE).read_text().split('### 群 6.3 の Codex 子', 1)[1].split('\n### ', 1)[0]
        preparation = guide.split('"$dispatch" launch', 1)[0]
        for token in ('群 6.4', '承認済みの試験フォルダ', 'config.toml', 'trust_level = "trusted"',
                      'projects.', 'codex app-server', 'lsof', 'kill -TERM', '再確認', '通常の home'):
            self.assertIn(token, preparation)
        self.assertNotIn('/Users/', preparation)

    def test_cache_comparison_scope_and_missing_hook_dependency(self):
        for mode in ('helper-mismatch', 'reference-mismatch', 'candidate-drift',
                     'missing-guard', 'readme-difference'):
            with self.subTest(mode=mode):
                self.assertEqual(len(self.run_preparation(mode)), 4)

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
