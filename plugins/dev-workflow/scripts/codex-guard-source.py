"""Resolve the secret guard from the same distribution as dev-workflow."""
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import subprocess


# The unversioned Codex install contains this resolver. Bind its installed
# bytes to the guard pair so a guard-only commit cannot change its dependencies.
LOCAL_GUARD_SHA256 = {
    'secret-guard.sh': 'c3701c9036811c08217a40804bffc4b72857a718544aa517a625581525a54f3c',
    'secret-guard.py': 'de7d64e181cf472fdf1013c062895fcc319dc7e231fd497ac41c3bfa78aa4d09',
}


class SourceError(ValueError):
    pass


def bytecode_cache(path):
    # Python writes these while scripts run from the installed cache. Verified code is always
    # compiled from source (runpy, python3 -I, or the worker's own loader), so they are never read.
    return (path.parent.name == '__pycache__' and path.suffix == '.pyc'
            and not path.is_symlink() and path.is_file())


def migrated_command_skill(directory, tracked, workflow):
    # Codex writes source-command-<name>/SKILL.md from commands/<name>.md when it installs a
    # plugin. Its wording follows the Codex version and no hook depends on it.
    match = re.fullmatch(r'source-command-(.+)', directory.name)
    skill = directory/'SKILL.md'
    return (match is not None and not directory.is_symlink()
            and workflow/'commands'/(match[1] + '.md') in tracked
            and os.listdir(directory) == ['SKILL.md']
            and not skill.is_symlink() and skill.is_file())



def migrated_entry(plugin, path, tracked, workflow):
    # Only files inside a qualifying source-command-<name> directory under the real
    # .codex-plugin/migrated-command-skills of the cache root are exempt.
    parts = path.relative_to(plugin).parts
    parent = plugin/'.codex-plugin'
    return (len(parts) >= 4 and parts[:2] == ('.codex-plugin', 'migrated-command-skills')
            and not parent.is_symlink() and not (parent/parts[1]).is_symlink()
            and migrated_command_skill(plugin.joinpath(*parts[:3]), tracked, workflow))

def fail(reason):
    raise SourceError('hook_runtime_dependency_' + reason)


def unique_json_keys(pairs):
    record = {}
    for key, value in pairs:
        if key in record:
            fail('source_unverified')
        record[key] = value
    return record


def git(root, *args):
    env = {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}
    env['GIT_OPTIONAL_LOCKS'] = '0'
    try:
        return subprocess.check_output(['git', '-C', str(root), *args], env=env,
                                       stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.SubprocessError):
        fail('source_unavailable')


def claude_registration(plugin, registry, marketplace):
    installed = json.loads(regular_bytes(registry/'installed_plugins.json'))
    known = json.loads(regular_bytes(registry/'known_marketplaces.json'))
    entries = installed['plugins']['dev-workflow@' + marketplace]
    matches = [entry for entry in entries if Path(entry['installPath']).is_absolute()
               and Path(entry['installPath']).resolve() == plugin]
    registration = known[marketplace]
    if (installed['version'] != 2 or len(matches) != 1
            or not isinstance(registration['source']['source'], str)):
        fail('source_unverified')
    if matches[0]['version'] != plugin.name:
        fail('version_mismatch')
    return Path(registration['installLocation']), matches[0]['gitCommitSha']


def codex_registration(plugin, registry, marketplace):
    if plugin.name != 'local':
        fail('source_unverified')
    try:
        import tomllib
    except ImportError:
        fail('python_version_unsupported')
    # The running cache belongs to the enclosing home, even when the caller is
    # preparing another account. A malformed or duplicate TOML entry is rejected.
    config_path = registry.parent/'config.toml'
    if config_path.resolve() != config_path:
        fail('source_unverified')
    config = tomllib.loads(config_path.read_text())
    registration = config['marketplaces'][marketplace]
    if config['plugins']['dev-workflow@' + marketplace]['enabled'] is not True:
        fail('source_unverified')
    if registration['source_type'] == 'local':
        return Path(registration['source']), None
    if registration['source_type'] != 'git':
        fail('source_unverified')

    # Use the checkout managed by this Codex home. Never fetch or search for another checkout.
    origin = registry.parent/'.tmp/marketplaces'/marketplace
    git_dir = origin/'.git'
    if any(path.resolve() != path or not path.is_dir() for path in (git_dir, git_dir/'objects')):
        fail('source_unverified')
    git_dirs = git(origin, 'rev-parse', '--path-format=absolute', '--git-dir', '--git-common-dir')
    if os.fsdecode(git_dirs).splitlines() != [str(git_dir), str(git_dir)]:
        fail('source_unverified')
    urls = git(origin, 'config', '--local', '--null', '--get-all', 'remote.origin.url')
    if urls != os.fsencode(registration['source']) + b'\0':
        fail('source_unverified')
    receipt = origin/'.codex-marketplace-install.json'
    if not os.path.lexists(receipt):
        return origin, git_clone_revision(origin, registration)
    record = json.loads(regular_bytes(receipt), object_pairs_hook=unique_json_keys)
    if (record['source_type'] != 'git'
            or record['source'] != registration['source']
            or record['ref_name'] != registration.get('ref')
            or record['sparse_paths'] != registration.get('sparse_paths', [])
            or not isinstance(record['revision'], str)
            or not re.fullmatch(r'[0-9a-f]{40}', record['revision'])):
        fail('source_unverified')
    return origin, record['revision']


def git_clone_revision(origin, registration):
    # A fresh clone can have Git refs but no install record before marketplace upgrade.
    sparse_paths = registration.get('sparse_paths', [])
    if sparse_paths:
        paths = os.fsdecode(git(origin, 'sparse-checkout', 'list')).splitlines()
        if {PurePosixPath(path) for path in paths} != {PurePosixPath(path) for path in sparse_paths}:
            fail('source_unverified')
    ref = registration.get('ref')
    if ref is None:
        candidates = {'refs/remotes/origin/HEAD'}
    elif re.fullmatch(r'[0-9a-f]{40}', ref):
        return ref
    elif ref.startswith('refs/heads/'):
        candidates = {'refs/remotes/origin/' + ref.removeprefix('refs/heads/')}
    elif ref.startswith(('refs/tags/', 'refs/remotes/origin/')):
        candidates = {ref}
    elif ref.startswith('origin/'):
        candidates = {'refs/remotes/' + ref, 'refs/tags/' + ref}
    else:
        candidates = {'refs/remotes/origin/' + ref, 'refs/tags/' + ref}
    refs = git(origin, 'for-each-ref', '--format=%(refname)', '--', *sorted(candidates))
    matches = candidates.intersection(os.fsdecode(refs).splitlines())
    revisions = {git(origin, 'rev-parse', '--verify', match + '^{commit}').strip().decode()
                 for match in matches}
    if len(revisions) != 1:
        fail('source_unverified')
    return revisions.pop()


def in_use_entry(plugin, path):
    # Claude Code marks a running cache version with .in_use (a file, or a directory of per-process files).
    # Only the real entry and regular files directly under a real directory are exempt; links still count.
    marker = plugin/'.in_use'
    if path.is_symlink() or marker.is_symlink():
        return False
    return path == marker or (marker.is_dir() and path.parent == marker)


def cache_source(plugin):
    marketplace = plugin.parent.parent.name
    registry = plugin.parents[3]
    claude = any(os.path.lexists(registry/name)
                 for name in ('installed_plugins.json', 'known_marketplaces.json'))
    if claude and os.path.lexists(registry.parent/'config.toml'):
        fail('source_unverified')
    try:
        if claude:
            origin, registered_revision = claude_registration(plugin, registry, marketplace)
        else:
            origin, registered_revision = codex_registration(plugin, registry, marketplace)
        if not origin.is_absolute():
            fail('source_unverified')
        origin = origin.resolve()
        if Path(os.fsdecode(git(origin, 'rev-parse', '--show-toplevel').rstrip(b'\n'))).resolve() != origin:
            fail('source_unverified')
        revision = git(origin, 'rev-parse', 'HEAD').strip().decode()
        if (not re.fullmatch(r'[0-9a-f]{40}', revision)
                or ((claude or registered_revision is not None) and registered_revision != revision)):
            fail('version_mismatch')
        manifest_path = Path('.claude-plugin/marketplace.json')
        manifest = json.loads((origin/manifest_path).read_text())
        sources = [(item['name'], item['source']) for item in manifest['plugins']
                   if item['name'] in ('dev-workflow', 'capability-registry')]
        if manifest['name'] != marketplace or sorted(sources) != [
                ('capability-registry', './plugins/capability-registry'),
                ('dev-workflow', './plugins/dev-workflow')]:
            fail('source_unverified')
    except SourceError:
        raise
    except (OSError, KeyError, TypeError, AttributeError, IndexError, RuntimeError, ValueError):
        fail('source_unverified')

    workflow = Path('plugins/dev-workflow')
    guards = Path('plugins/capability-registry/scripts')
    required = [guards/'secret-guard.sh', guards/'secret-guard.py']
    paths = [workflow, *required, manifest_path]
    if git(origin, 'status', '--porcelain', '--untracked-files=all', '--', *paths):
        fail('content_mismatch')
    tracked = {}
    tree = git(origin, 'ls-tree', '-rz', revision, '--', *paths)
    for entry in filter(None, tree.split(b'\0')):
        header, name = entry.split(b'\t', 1)
        mode, kind, oid = header.split()
        if kind != b'blob' or mode not in (b'100644', b'100755'):
            fail('content_mismatch')
        tracked[Path(os.fsdecode(name))] = oid
    if not {*required, manifest_path}.issubset(tracked):
        fail('missing')
    expected = {path.relative_to(workflow) for path in tracked if path.is_relative_to(workflow)}
    actual = {path.relative_to(plugin) for path in plugin.rglob('*')
              if (path.is_symlink() or not path.is_dir())
              and not (claude and in_use_entry(plugin, path))
              and not (not claude and migrated_entry(plugin, path, tracked, workflow))
              and not bytecode_cache(path)}
    if not expected or actual != expected:
        fail('content_mismatch')
    for relative, oid in tracked.items():
        source = origin/relative
        data = regular_bytes(source)
        # Check against the commit even for index flags that hide working tree edits.
        header = f'blob {len(data)}\0'.encode()
        if hashlib.sha1(header + data).hexdigest().encode() != oid:
            fail('content_mismatch')
        if not claude and relative in required:
            if hashlib.sha256(data).hexdigest() != LOCAL_GUARD_SHA256[relative.name]:
                fail('version_mismatch')
        if relative.is_relative_to(workflow):
            if regular_bytes(plugin/relative.relative_to(workflow)) != data:
                fail('content_mismatch')
    if git(origin, 'rev-parse', 'HEAD').strip().decode() != revision:
        fail('version_mismatch')
    return origin/'plugins'


def regular_bytes(path):
    if path.resolve() != path or not path.is_file():
        fail('content_mismatch')
    return path.read_bytes()


def secret_guard(plugin):
    plugin = Path(plugin).resolve()
    if plugin.name == 'dev-workflow' and plugin.parent.name == 'plugins':
        source = plugin.parent
    elif (len(plugin.parents) > 4 and plugin.parent.name == 'dev-workflow'
          and plugin.parents[2].name == 'cache' and plugin.parents[3].name == 'plugins'):
        source = cache_source(plugin)
    else:
        fail('source_unverified')
    guard = source/'capability-registry/scripts/secret-guard.sh'
    for path in (guard, guard.with_suffix('.py')):
        if path.resolve() != path or not path.is_file() or not os.access(path, os.R_OK):
            fail('missing')
    return guard
