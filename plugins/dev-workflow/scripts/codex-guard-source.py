"""Resolve the secret guard from the same distribution as dev-workflow."""
import json
import os
from pathlib import Path
import re
import subprocess


def fail(reason):
    raise ValueError('hook_runtime_dependency_' + reason)


def git(root, *args):
    env = {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}
    env['GIT_OPTIONAL_LOCKS'] = '0'
    try:
        return subprocess.check_output(['git', '-C', str(root), *args], env=env,
                                       stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.SubprocessError):
        fail('source_unavailable')


def cache_source(plugin):
    marketplace, version = plugin.parent.parent.name, plugin.name
    registry = plugin.parents[3]
    try:
        installed = json.loads((registry/'installed_plugins.json').read_text())
        known = json.loads((registry/'known_marketplaces.json').read_text())
        entries = installed['plugins']['dev-workflow@' + marketplace]
        matches = [entry for entry in entries if Path(entry['installPath']).is_absolute()
                   and Path(entry['installPath']).resolve() == plugin]
        registration = known[marketplace]
        origin = Path(registration['installLocation'])
        manifest = json.loads((origin/'.claude-plugin/marketplace.json').read_text())
        sources = [(item['name'], item['source']) for item in manifest['plugins']
                   if item['name'] in ('dev-workflow', 'capability-registry')]
        if (installed['version'] != 2 or len(matches) != 1 or not origin.is_absolute()
                or not isinstance(registration['source']['source'], str)
                or manifest['name'] != marketplace or sorted(sources) != [
                    ('capability-registry', './plugins/capability-registry'),
                    ('dev-workflow', './plugins/dev-workflow')]):
            fail('source_unverified')
        revision = matches[0]['gitCommitSha']
        if (matches[0]['version'] != version or not re.fullmatch(r'[0-9a-f]{40}', revision)
                or git(origin, 'rev-parse', 'HEAD').strip().decode() != revision):
            fail('version_mismatch')
    except (OSError, KeyError, TypeError, AttributeError, IndexError, json.JSONDecodeError):
        fail('source_unverified')

    workflow = Path('plugins/dev-workflow')
    guards = Path('plugins/capability-registry/scripts')
    required = [guards/'secret-guard.sh', guards/'secret-guard.py']
    paths = [workflow, *required, Path('.claude-plugin/marketplace.json')]
    if git(origin, 'status', '--porcelain', '--untracked-files=all', '--', *paths):
        fail('content_mismatch')
    tracked = {Path(os.fsdecode(name)) for name in
               git(origin, 'ls-tree', '-rz', '--name-only', revision, '--', *paths).split(b'\0') if name}
    if not set(required).issubset(tracked):
        fail('missing')
    expected = {path.relative_to(workflow) for path in tracked if path.is_relative_to(workflow)}
    actual = {path.relative_to(plugin) for path in plugin.rglob('*')
              if (path.is_symlink() or not path.is_dir()) and path != plugin/'.in_use'}
    if not expected or actual != expected:
        fail('content_mismatch')
    for relative in expected:
        cached, source = plugin/relative, origin/workflow/relative
        if (cached.resolve() != cached or source.resolve() != origin.resolve()/workflow/relative
                or not cached.is_file() or cached.read_bytes() != source.read_bytes()):
            fail('content_mismatch')
    return origin.resolve()/'plugins'


def secret_guard(plugin):
    plugin = Path(plugin).resolve()
    if plugin.name == 'dev-workflow' and plugin.parent.name == 'plugins':
        source = plugin.parent
    elif plugin.parent.name == 'dev-workflow' and plugin.parents[2].name == 'cache':
        source = cache_source(plugin)
    else:
        fail('source_unverified')
    guard = source/'capability-registry/scripts/secret-guard.sh'
    for path in (guard, guard.with_suffix('.py')):
        if path.resolve() != path or not path.is_file() or not os.access(path, os.R_OK):
            fail('missing')
    return guard
