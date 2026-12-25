#!/usr/bin/env python3
"""Run one account-bound App Server turn in the foreground."""
import argparse
import base64
import datetime
import hashlib
import json
import math
import os
from pathlib import Path
import queue
import re
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import types

TERMINAL = {'completed', 'failed', 'interrupted'}
# Verify the cached runtime before it checks the rest of the installed plugin.
HOOK_RUNTIME_SHA256 = '2f2a551278152fe33f35227399b65dfdc8bd87ee481995ef7184cdd8c9cf3fd8'
# How long a running turn tolerates an unreadable auth.json: a token refresh may be caught
# mid-write, while a file that stays unreadable is treated like a switched account.
AUTH_UNREADABLE_GRACE = 5.0
# The writers run with no OS sandbox because the Claude subagent each one mirrors runs with
# none either; a linked worktree's $GIT_DIR stays read-only under workspace-write, so commit
# and branch creation cannot work there. PR reviewers also need temporary writes for
# tests; the other readers keep readOnly (the decider has no shell).
ROLES = {'implement': 'danger-full-access', 'spec-write': 'danger-full-access',
         'review': 'danger-full-access', 'spec-review': 'read-only',
         'impl-review': 'danger-full-access', 'decider': 'read-only',
         'explore': 'read-only', 'summarize': 'read-only'}
# Reach matches the Claude subagent each role mirrors: the writers and the reviewers run
# with a shell and gh, while the decider only has Read/Grep/Glob and fetches nothing. The
# writers reach the network by having no sandbox, so this set decides readOnly roles only.
NETWORK_ROLES = {'implement', 'spec-write', 'review', 'spec-review', 'impl-review',
                 'explore', 'summarize'}
# The child otherwise inherits the parent, as a Claude subagent does. These are removed:
# the one value the worker decides itself (CODEX_HOME), values that would move Codex's
# authentication or billing to a different account, and values that would
# point the child's git at a checkout other than cwd. TMPDIR/TMPPREFIX are not here: every
# role gets the caller's temporary area, exactly as a Claude subagent does.
DROPPED_ENV = ('CODEX_HOME',
               'OPENAI_API_KEY', 'CODEX_API_KEY', 'OPENAI_BASE_URL', 'CODEX_AUTH_JSON',
               'OPENAI_ORGANIZATION', 'OPENAI_PROJECT',
               'GIT_DIR', 'GIT_WORK_TREE', 'GIT_COMMON_DIR', 'GIT_INDEX_FILE')

# The one place that names the visual check's browser tools (Codex CLI 0.177.0 on 2026-12-14):
# the bundled marketplace and the plugins it installs, relative to an account's CODEX_HOME.
# When a later Codex moves or renames them the copy finds nothing and the check reports
# visual_check_tools_unavailable instead of running without tools.
VISUAL_CHECK_KIND = 'visual-check'
VISUAL_CHECK_MARKETPLACE = 'openai-bundled'
VISUAL_CHECK_MARKETPLACE_DIR = Path('.tmp/bundled-marketplaces')/VISUAL_CHECK_MARKETPLACE
VISUAL_CHECK_MARKETPLACE_FILE = Path('.agents/plugins/marketplace.json')
VISUAL_CHECK_PLUGIN_DIR = Path('plugins/cache')/VISUAL_CHECK_MARKETPLACE
VISUAL_CHECK_PLUGINS = ('browser', 'chrome', 'computer-use', 'unified-computer-use')


class Rejected(Exception):
    pass


class ServerRejected(Rejected):
    # An error response is proof the request was refused; a disconnect proves nothing.
    def __init__(self, code):
        super().__init__('rpc_error_'+str(code))
        self.code = code


def require(value, reason):
    if not value:
        raise Rejected(reason)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def auth_info(home):
    raw = (Path(home) / 'auth.json').read_bytes()
    data = json.loads(raw)
    tokens = data.get('tokens') or {}
    token = tokens.get('id_token', '').split('.')
    require(len(token) == 3, 'chatgpt_profile_required')
    claims = json.loads(base64.urlsafe_b64decode(token[1] + '=' * (-len(token[1]) % 4)))
    email = claims.get('email')
    require(email and tokens.get('account_id'), 'identity_unknown')
    # Claims identify local profile; account/read verifies the server view before any turn.
    return {'auth_hash': digest(raw), 'identity': digest(email.strip().lower().encode()),
            'account_id_hash': digest(tokens['account_id'].encode())}


def git_env():
    # Fixed minimal allowlist for the worker's own git calls only. The caller's GIT_* must
    # never redirect the linked-worktree checks to another checkout, so these
    # calls do not use the inherited environment that the child job gets.
    allowed = {'PATH', 'HOME', 'USER', 'LOGNAME', 'SHELL', 'TMPDIR', 'LANG', 'LC_ALL', 'SYSTEMROOT'}
    return {k: v for k, v in os.environ.items() if k in allowed}


def child_env():
    # The child gets the parent's environment so the same role can finish the same work a
    # Claude subagent finishes; only DROPPED_ENV is withheld.
    return {k: v for k, v in os.environ.items() if k not in DROPPED_ENV}


def review_snapshot(cwd):
    def git(*args):
        return subprocess.check_output(['git', '-C', cwd, *args], env=git_env(),
                                       stderr=subprocess.DEVNULL).decode('utf-8', 'surrogateescape')
    return {'head': git('rev-parse', 'HEAD').strip(),
            'status': git('status', '--porcelain=v1', '--untracked-files=all', '-z')}


def git_common_dir(cwd):
    # Absolute path of the shared Git directory; for a linked worktree this is elsewhere
    # than cwd, so the project-config check needs it to see the repository's own layer.
    return subprocess.check_output(['git', '-C', str(cwd), 'rev-parse',
                                    '--path-format=absolute', '--git-common-dir'],
                                   env=git_env(), text=True).strip()


def validate_request(payload):
    require(set(payload) <= {'request_id', 'origin', 'account', 'cwd', 'model', 'role', 'prompt', 'effort',
                             'request_kind'}, 'unknown_request_field')
    for field in ('request_id', 'account', 'cwd', 'model', 'role', 'prompt'):
        require(isinstance(payload.get(field), str) and bool(payload[field].strip()), 'missing_'+field)
    require(re.fullmatch(r'[A-Za-z0-9_-]{1,100}', payload['request_id']), 'invalid_request_id')
    require(payload.get('origin') == 'manual', 'unsupported_origin')
    require(payload['role'] in ROLES, 'unsupported_role')
    if 'effort' in payload:
        require(isinstance(payload['effort'], str) and bool(payload['effort'].strip()), 'invalid_effort')
    if 'request_kind' in payload:
        # Only the screen checker names a kind, and it runs as implement (no sandbox, network).
        require(payload['request_kind'] == VISUAL_CHECK_KIND and payload['role'] == 'implement',
                'invalid_request_kind')
    cwd = Path(payload['cwd']).expanduser().resolve()
    require(cwd.is_dir() and cwd.stat().st_uid == os.getuid(), 'cwd_not_owned')
    def git(*args):
        return subprocess.check_output(['git', '-C', str(cwd), *args], stderr=subprocess.DEVNULL, text=True, env=git_env()).strip()
    require(Path(git('rev-parse', '--show-toplevel')).resolve() == cwd, 'cwd_must_be_repo_root')
    branch = git('branch', '--show-current')
    require(branch and branch not in ('main', 'master'), 'feature_branch_required')
    # A real linked worktree prevents accidental operation on the main checkout.
    require((cwd / '.git').is_file(), 'linked_worktree_required')
    payload['cwd'] = str(cwd)
    return payload


def is_family(model):
    # A family name ('sol') is resolved against model/list; anything else is an exact ID.
    return re.fullmatch(r'[a-z]+', model) is not None


def execution_metadata(payload):
    requested = {'executor': 'codex', 'account': payload['account'], 'model': payload['model'],
                 'effort': payload.get('effort')}
    return {'version': 1, 'role': payload['role'], 'requested': requested,
            'effective': {'executor': None, 'account': None, 'model': None, 'effort': None},
            'evidence': {key: 'unavailable' for key in requested},
            'model_resolution': {'requested': payload['model'],
                                 'kind': 'family' if is_family(payload['model']) else 'exact',
                                 'resolved': None, 'source': 'unavailable'}}


def apply_observations(execution, observations):
    for key, (value, source) in observations.items():
        if value is not None:
            execution['effective'][key] = value
            execution['evidence'][key] = source
    return execution


def family_version(family, slug):
    # 'gpt-5.10-sol' -> (5, 10); trailing zeros go so that 6 and 6.0 are the same version.
    found = re.fullmatch(r'gpt-([0-9]+(?:\.[0-9]+)*)-'+re.escape(family), slug)
    if found is None:
        return None
    version = [int(part) for part in found.group(1).split('.')]
    while len(version) > 1 and version[-1] == 0:
        version.pop()
    return tuple(version)


def advertised_model(rpc, model, effort, resolved=lambda item: None):
    # A family name picks the newest visible gpt-<version>-<family>; an exact ID must match
    # the model field once, hidden or not. Neither falls back to another model.
    family = is_family(model)
    matches, cursor = [], None
    try:
        while True:
            params = {'includeHidden': True}
            if cursor is not None:
                params['cursor'] = cursor
            result = rpc.request('model/list', params)
            require(isinstance(result, dict), 'model_list_invalid')
            data = result.get('data')
            require(isinstance(data, list), 'model_list_invalid')
            for item in data:
                require(isinstance(item, dict) and isinstance(item.get('model'), str), 'model_list_invalid')
                efforts = item.get('supportedReasoningEfforts')
                require(isinstance(efforts, list) and all(isinstance(value, dict) and
                        isinstance(value.get('reasoningEffort'), str) for value in efforts), 'model_list_invalid')
                require(isinstance(item.get('hidden', False), bool), 'model_list_invalid')
                if not family:
                    if item['model'] == model:
                        matches.append(item)
                elif not item.get('hidden', False) and family_version(model, item['model']) is not None:
                    matches.append(item)
            cursor = result.get('nextCursor')
            require(cursor is None or isinstance(cursor, str) and cursor, 'model_list_invalid')
            if cursor is None:
                break
    except ServerRejected:
        raise Rejected('model_list_unavailable')
    except Rejected as exc:
        if str(exc) in ('transport_disconnected', 'rpc_timeout'):
            raise Rejected('model_list_unavailable')
        raise
    except (queue.Empty, TimeoutError, BrokenPipeError):
        raise Rejected('model_list_unavailable')
    require(matches, 'model_not_available')
    if family:
        newest = max(family_version(model, item['model']) for item in matches)
        matches = [item for item in matches if family_version(model, item['model']) == newest]
    require(len(matches) == 1, 'model_not_unique')
    resolved(matches[0])
    if effort is not None:
        supported = {value['reasoningEffort'] for value in matches[0]['supportedReasoningEfforts']}
        require(effort in supported, 'unsupported_model_effort')
    return matches[0]


def reject_project_config(cwd, common):
    # The Git project config layer can re-enable external tools; initial version refuses it.
    project = Path(cwd)
    roots = {project, Path(common).parent, *project.parents}
    # The normal user config is intentionally replaced by runtime config, not a project layer.
    roots.discard(Path.home())
    require(not any((root/'.codex/config.toml').exists() for root in roots), 'unsupported_project_config')
    require(not any((root/'.codex/hooks.json').exists() for root in roots), 'unsupported_project_hooks')


def hook_runtime_module():
    script = Path(os.path.abspath(__file__))
    runtime = script.with_name('codex-hook-runtime.py')
    plugin = runtime.parents[1]
    cached = len(plugin.parents) > 4 and plugin.parents[2].name == 'cache'
    if cached:
        home = plugin.parents[4]
        if any(home.resolve()/path.relative_to(home) != path.resolve() for path in (script, runtime)):
            raise ValueError('hook_runtime_dependency_source_unverified')
    else:
        runtime = script.resolve().with_name(runtime.name)
    code = runtime.read_bytes()
    if cached and hashlib.sha256(code).hexdigest() != HOOK_RUNTIME_SHA256:
        raise ValueError('hook_runtime_dependency_content_mismatch')
    # Compile the same source bytes we checked without reading or writing bytecode.
    module = types.ModuleType('codex_hook_runtime')
    module.__file__ = str(runtime)
    exec(compile(code, str(runtime), 'exec'), module.__dict__)
    return module


def updated_version_note(reason):
    """Explain a source refusal caused by a plugin update under a running Claude session.

    Words the refusal only: it runs after the check has failed and never changes the verdict.
    """
    if reason not in ('hook_runtime_dependency_source_unverified',
                      'hook_runtime_dependency_version_mismatch'):
        return ''
    plugin = Path(os.path.abspath(__file__)).parents[1]
    if len(plugin.parents) <= 4 or plugin.parents[2].name != 'cache':
        return ''
    marketplace = plugin.parent.parent.name
    name = 'dev-workflow@' + marketplace
    try:
        registry = plugin.parents[3]
        entries = json.loads((registry/'installed_plugins.json').read_text())['plugins'][name]
        known = json.loads((registry/'known_marketplaces.json').read_text())
        # One plugin can be registered per scope; prefer the entries for the running cache.
        running = [e for e in entries if Path(e['installPath']).resolve() == plugin.resolve()]
        revisions = {str(e['gitCommitSha']) for e in running or entries}
        registered = ', '.join(sorted({str(e['version']) for e in running or entries}))
        head = subprocess.check_output(
            ['git', '-C', known[marketplace]['installLocation'], 'rev-parse', 'HEAD'],
            env={k: v for k, v in os.environ.items() if not k.startswith('GIT_')},
            stderr=subprocess.DEVNULL, timeout=10).decode().strip()
    except (OSError, KeyError, TypeError, ValueError, subprocess.SubprocessError):
        return ''
    if head not in revisions:
        return (': dev-workflow の版が更新された途中の状態（marketplace の checkout は ' + head[:12]
                + '、登録の版は ' + registered + '）。取り直し方: `claude plugin update ' + name
                + '` を実行し、セッションを起動し直してから、もう一度起こす')
    if not running:
        return (': dev-workflow の版が更新された（実行中 ' + plugin.name + '、登録 ' + registered
                + '）。取り直し方: セッションを起動し直して登録の版を読み込み、request からやり直す')
    return ''


def prepare_hooks(runtime):
    try:
        return hook_runtime_module().prepare(runtime)
    except ValueError as error:
        raise Rejected(str(error) + updated_version_note(str(error))) from None
    except OSError:
        raise Rejected('hook_runtime_source_unavailable') from None


def shared_instructions(source):
    # Trust the selected account's distributed generation, not its temporary outer text.
    # Keep this parser self-contained: plugin cache installs do not include repo scripts/.
    begin = b'<!-- BEGIN claude-harness shared instructions -->\n'
    end = b'<!-- END claude-harness shared instructions -->\n'
    try:
        data = (Path(source)/'AGENTS.md').read_bytes()
    except OSError:
        raise Rejected('shared_instructions_sync_required') from None
    require(data.count(begin.rstrip()) == 1 and data.count(end.rstrip()) == 1
            and begin in data and end in data, 'shared_instructions_sync_required')
    start, stop = data.index(begin), data.index(end)
    require(start < stop, 'shared_instructions_sync_required')
    return data[start:stop+len(end)]


def install_visual_check_tools(runtime, source):
    # Copy, never link: Codex may write below these places, and that must not reach the
    # account's home. Links inside are followed, so a link whose target is gone fails the copy
    # and counts as tools that cannot be set up. The account's config.toml is not read.
    source = Path(source)
    market = source/VISUAL_CHECK_MARKETPLACE_DIR
    plugins = [name for name in VISUAL_CHECK_PLUGINS
               if (source/VISUAL_CHECK_PLUGIN_DIR/name).is_dir()]
    require((market/VISUAL_CHECK_MARKETPLACE_FILE).is_file() and plugins,
            'visual_check_tools_unavailable')
    try:
        shutil.copytree(market, runtime/VISUAL_CHECK_MARKETPLACE_DIR)
        for name in plugins:
            shutil.copytree(source/VISUAL_CHECK_PLUGIN_DIR/name,
                            runtime/VISUAL_CHECK_PLUGIN_DIR/name)
    except OSError:
        raise Rejected('visual_check_tools_unavailable') from None
    sections = ['[marketplaces.'+VISUAL_CHECK_MARKETPLACE+']', 'source_type = "local"',
                'source = '+json.dumps(str(runtime/VISUAL_CHECK_MARKETPLACE_DIR))]
    for name in plugins:
        sections += ['[plugins."'+name+'@'+VISUAL_CHECK_MARKETPLACE+'"]', 'enabled = true']
    config = runtime/'config.toml'
    config.write_text(config.read_text()+'\n'.join(sections)+'\n')


def install_runtime(runtime, source, instructions, request_kind=None):
    (runtime/'auth.json').symlink_to(Path(source)/'auth.json')
    config = runtime/'config.toml'
    config.write_text('cli_auth_credentials_store = "file"\n[features]\napps = false\n')
    os.chmod(config, 0o600)
    # Hook preparation accepts only the minimal auth/config pair. Add the selected
    # shared block and its capacity after validation, without relaxing that boundary.
    prepare_hooks(runtime)
    (runtime/'AGENTS.md').write_bytes(instructions)
    config.write_text('project_doc_max_bytes = 131072\n'+config.read_text())
    if request_kind == VISUAL_CHECK_KIND:
        install_visual_check_tools(runtime, source)
    return runtime


def foreground_runtime(job, source, cwd, common, request_kind=None):
    # The one runtime CODEX_HOME goes into the
    # caller's temporary area (TMPDIR when set, the platform default otherwise). What the
    # App Server and its children receive as TMPDIR/TMPPREFIX is untouched.
    reject_project_config(cwd, common)
    instructions = shared_instructions(source)
    base = Path(tempfile.mkdtemp(prefix='codex-run-'))
    os.chmod(base, 0o700)
    runtime = base/job
    runtime.mkdir(mode=0o700)
    try:
        return install_runtime(runtime, source, instructions, request_kind)
    except Exception:
        # The caller cannot own cleanup until this function returns the runtime.
        shutil.rmtree(base, ignore_errors=True)
        raise


def discard_runtime(runtime):
    # The runtime's link to the authentication profile never outlives the job.
    (runtime/'auth.json').unlink(missing_ok=True)


# One lookup of the caller's chain may take this long in total, however many links it walks;
# the watcher's 30-second budget below counts on it.
LOOKUP_TIMEOUT = 2


def ancestors(pid):
    # The direct parent is a shell wrapper whenever the caller starts this in the background,
    # so the whole chain identifies the caller: if any link disappears the rest is reparented
    # and the chain no longer matches. A recycled PID cannot fake the entire chain.
    # A lookup that fails or runs out of time ends in -1.
    chain = []
    deadline = time.monotonic()+LOOKUP_TIMEOUT
    while pid > 1 and len(chain) < 64:
        chain.append(pid)
        try:
            left = deadline-time.monotonic()
            if left <= 0:
                raise subprocess.TimeoutExpired('ps', LOOKUP_TIMEOUT)
            pid = int(subprocess.check_output(['ps', '-o', 'ppid=', '-p', str(pid)],
                                              text=True, stderr=subprocess.DEVNULL,
                                              timeout=left).strip())
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, ValueError, OSError):
            chain.append(-1)
            break
    return chain


def runtime_link_matches(runtime, account):
    path = runtime/'auth.json'
    require(path.is_symlink() and path.resolve() == (Path(account['home'])/'auth.json').resolve(), 'runtime_auth_link_changed')


def same_account(actual, account):
    # A token refresh rewrites auth.json but keeps these two; the file hash is not compared.
    return all(actual[k] == account[k] for k in ('identity', 'account_id_hash'))


def runtime_identity_matches(runtime, account):
    runtime_link_matches(runtime, account)
    require(same_account(auth_info(account['home']), account), 'auth_profile_changed')


def server_identity_matches(observed, account):
    return (observed.get('type') == 'chatgpt' and bool(observed.get('email')) and
            digest(observed['email'].strip().lower().encode()) == account['identity'])


class AuthWatch:
    # The per-poll check while a turn runs. changed() answers whether the turn must stop
    # for auth_profile_changed; the caller stops asking once it has said yes.
    def __init__(self, rpc, runtime, account):
        self.rpc = rpc
        self.runtime = runtime
        self.account = account
        self.confirmed = account['auth_hash']
        self.unreadable_since = None

    def changed(self):
        try:
            runtime_link_matches(self.runtime, self.account)
        except Rejected:
            return True
        try:
            actual = auth_info(self.account['home'])
        except Exception:
            now = time.monotonic()
            if self.unreadable_since is None:
                self.unreadable_since = now
            return now-self.unreadable_since > AUTH_UNREADABLE_GRACE
        self.unreadable_since = None
        if not same_account(actual, self.account):
            return True
        if actual['auth_hash'] == self.confirmed:
            return False
        try:
            observed = self.rpc.request('account/read', {'refreshToken': False}).get('account') or {}
        except Rejected as error:
            # A stop that lands during the read is the caller's reason, not an account change.
            if str(error) == 'stop_requested':
                return False
            # A server gone mid-read ends the run as a disconnect, as it did before this check.
            if str(error) == 'transport_disconnected':
                raise
            return True
        if not server_identity_matches(observed, self.account):
            return True
        self.confirmed = actual['auth_hash']
        return False


def quota_windows(result):
    """The windows of an account/rateLimits/read result, or None for a malformed bucket.

    Bucket selection follows statusline-codex.py. Windows keep the server's values unchecked;
    quota_check decides whether they can be read.
    """
    buckets = result.get('rateLimitsByLimitId')
    bucket = buckets.get('codex') if isinstance(buckets, dict) else result.get('rateLimits')
    if not (isinstance(bucket, dict) and bucket.get('limitId') in (None, 'codex')):
        return None
    windows = []
    for name in ('primary', 'secondary'):
        window = bucket.get(name)
        if window is None:
            continue
        if not isinstance(window, dict):
            return None
        windows.append({'minutes': window.get('windowDurationMins'),
                        'used_percent': window.get('usedPercent'),
                        'reset_at': window.get('resetsAt')})
    return windows


def quota_check(windows, margin, inflight, now):
    """The one rule for "can Codex run now": None, or the refusal's error kind.

    codex-develop.py calls this same function on its cached windows when it picks an account
    to move a stopped role to, so the choosing side and the running side cannot disagree.
    """
    if not windows:
        return 'quota_unknown'
    for window in windows:
        pct, mins, reset = (window.get(k) for k in ('used_percent', 'minutes', 'reset_at'))
        if not (type(pct) in (int, float) and math.isfinite(pct) and 0 <= pct <= 100 and
                type(mins) is int and mins > 0 and type(reset) is int and reset > now):
            return 'quota_unknown'
        if pct >= 100:
            return 'quota_exhausted'
        # Reserve margin for every request counted in inflight.
        if pct + margin*inflight > 100:
            return 'quota_headroom_insufficient'
    return None


def quota_available(result, margin, inflight):
    windows = quota_windows(result)
    require(windows is not None, 'quota_unknown')
    error = quota_check(windows, margin, inflight, time.time())
    require(error is None, error)


def quota_exhausted_now(rpc):
    """After a failed turn: whether a window is used up (the turn stopped at the usage limit)."""
    try:
        windows = quota_windows(rpc.request('account/rateLimits/read', {}))
    except Exception:
        return False
    return bool(windows) and any(
        type(w['used_percent']) in (int, float) and w['used_percent'] >= 100 for w in windows)


# Rpc.close waits up to three times this long: after closing stdin, after SIGTERM, after SIGKILL.
CLOSE_WAIT = 3
THREAD_START_TIMEOUT = 30


class Rpc:
    def __init__(self, home, cwd):
        env = child_env()
        hooks = hook_runtime_module()
        env.update(hooks.guard_environment())
        env['CODEX_HOME'] = home
        self.proc = subprocess.Popen(['codex', 'app-server', '-c', 'model_provider="openai"'], cwd=cwd, env=env,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.events = queue.Queue()
        self.buffer = []
        self.next_id = 0
        self.unsupported = False
        self.tick = lambda: None
        # Hooks the foreground path installs: budget() caps one request at the remaining
        # interrupt deadline, aborted() ends a wait as soon as a stop is requested, and
        # poll_wait makes the wait wake often enough to see it.
        self.timeout = 15
        self.budget = lambda: None
        self.aborted = lambda: False
        self.poll_wait = None
        # Writes go out by hand so they can be given up on: a peer that stops reading fills the
        # pipe, and a blocking write would hold the process past every deadline below.
        os.set_blocking(self.proc.stdin.fileno(), False)
        threading.Thread(target=self.reader, daemon=True).start()

    def reader(self):
        try:
            for line in self.proc.stdout:
                self.events.put(json.loads(line))
        except Exception:
            pass
        self.events.put({'disconnected': True})

    def deadline(self, timeout=None):
        # The same budget the replies wait on: under the foreground grace period it is what is
        # left of it, and otherwise the plain per-request timeout.
        limit = self.budget()
        timeout = self.timeout if timeout is None else timeout
        return time.monotonic() + (timeout if limit is None else max(0.0, min(timeout, limit)))

    def send(self, msg):
        data = (json.dumps(msg)+'\n').encode()
        fd = self.proc.stdin.fileno()
        deadline = self.deadline()
        while data:
            if self.aborted():
                raise Rejected('stop_requested')
            wait = deadline-time.monotonic()
            if wait <= 0:
                raise Rejected('rpc_timeout')
            if not select.select((), (fd,), (), min(wait, self.poll_wait) if self.poll_wait else wait)[1]:
                continue
            try:
                written = os.write(fd, data)
            except BlockingIOError:
                continue
            except OSError:
                raise Rejected('transport_disconnected')
            data = data[written:]

    def receive(self, timeout):
        msg = self.events.get(timeout=timeout)
        if msg.get('disconnected'):
            raise Rejected('transport_disconnected')
        if 'method' in msg and 'id' in msg:
            self.unsupported = True
            self.send({'id': msg['id'], 'error': {'code': -32601, 'message': 'Unsupported worker request'}})
        return msg

    def request(self, method, params, tick=True):
        # tick=False is for the interrupt itself: a stop is already requested by then, so the
        # entry check that refuses new requests must not refuse the one that stops the turn.
        if tick:
            self.tick()
        self.next_id += 1
        rid = self.next_id
        self.send({'id': rid, 'method': method, 'params': params})
        deadline = self.deadline(THREAD_START_TIMEOUT if method == 'thread/start' else None)
        while time.monotonic() < deadline:
            if self.aborted():
                raise Rejected('stop_requested')
            wait = max(.001, deadline-time.monotonic())
            try:
                msg = self.receive(min(wait, self.poll_wait) if self.poll_wait else wait)
            except queue.Empty:
                continue
            if self.aborted():
                raise Rejected('stop_requested')
            if msg.get('id') == rid and 'method' not in msg:
                if msg.get('error'):
                    raise ServerRejected(msg['error'].get('code'))
                return msg.get('result', {})
            self.buffer.append(msg)
        raise Rejected('rpc_timeout')

    def close(self):
        try:
            self.proc.stdin.close()
        except BrokenPipeError:
            pass
        try:
            self.proc.wait(timeout=CLOSE_WAIT)
        except subprocess.TimeoutExpired:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=CLOSE_WAIT)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(timeout=CLOSE_WAIT)
        self.proc.stdout.close()


def final_answer(items):
    messages = [item for item in items if item.get('type') == 'agentMessage']
    require(not any(item.get('phase') not in ('commentary', 'final_answer') for item in messages), 'result_phase_unknown')
    finals = [item for item in messages if item.get('phase') == 'final_answer']
    require(len(finals) == 1, 'result_final_not_unique')
    text = finals[0].get('text', '')
    require(isinstance(text, str) and text.strip(), 'result_missing')
    return text


class TurnState:
    # accepted means the server answered turn/start; a ServerRejected before it is reported
    # as server_rejected_start_<code>.
    def __init__(self):
        self.accepted = False
        self.thread_id = None
        self.turn_id = None
        self.usage = None


def server_message(error):
    """One bounded line from a server error object, or None when it carries no usable message."""
    message = error.get('message') if isinstance(error, dict) else None
    if not isinstance(message, str):
        return None
    return ' '.join(message.splitlines())[:200].rstrip() or None


def run_turn(rpc, recorder, payload, account, runtime, cwd, state):
    # One app-server turn, from handshake to terminal status. Returns
    # (status, text, error_kind); text is None when it must not be set.
    sandbox = ROLES[payload['role']]
    rpc.tick = recorder.tick
    rpc.request('initialize', {'clientInfo': {'name': 'harness-worker', 'version': '1'}})
    rpc.send({'method': 'initialized', 'params': {}})
    observed = rpc.request('account/read', {'refreshToken': False}).get('account') or {}
    require(server_identity_matches(observed, account), 'server_identity_mismatch')
    recorder.observe(executor=('codex', 'transport:codex-app-server'),
                     account=(recorder.account_effective(payload, observed), 'account/read:account.email'))
    runtime_identity_matches(runtime, account)
    # The payload keeps the requested value; only the two RPCs carry the resolved ID.
    model = advertised_model(rpc, payload['model'], payload.get('effort'),
                             recorder.resolve_model)['model']
    limits = rpc.request('account/rateLimits/read', {})
    # inflight is read after the reply.
    inflight = recorder.inflight(account)
    quota_available(limits, account['quota_margin_pct'], inflight)
    thread_result = rpc.request('thread/start', {'cwd': cwd, 'model': model,
        'sandbox': sandbox, 'approvalPolicy': 'never', 'modelProvider': 'openai',
        # Only the prepared temporary runtime is used for this thread.
        'config': dict(hook_runtime_module().THREAD_CONFIG)})['thread']
    thread = thread_result['id']
    state.thread_id = thread
    recorder.record_thread(thread)
    recorder.observe(model=(thread_result.get('model'), 'thread/start:result.thread.model'),
                     effort=(thread_result.get('effort'), 'thread/start:result.thread.effort'))
    if recorder.poll():
        return ('interrupted', None, 'cancelled_before_turn')
    network = payload['role'] in NETWORK_ROLES
    # dangerFullAccess carries no fields: there is nothing to limit once the sandbox is
    # gone, so writableRoots and the /tmp exclusions do not appear for the writers.
    policy = ({'type': 'readOnly', 'networkAccess': network} if sandbox == 'read-only'
              else {'type': 'dangerFullAccess'})
    turn_params = {'threadId': thread, 'model': model,
        'sandboxPolicy': policy, 'approvalPolicy': 'never',
        'input': [{'type': 'text', 'text': payload['prompt']}]}
    if 'effort' in payload:
        turn_params['effort'] = payload['effort']
    turn_result = rpc.request('turn/start', turn_params)['turn']
    turn = turn_result['id']
    state.accepted = True
    state.turn_id = turn
    recorder.record_turn(turn)
    recorder.observe(model=(turn_result.get('model'), 'turn/start:result.turn.model'),
                     effort=(turn_result.get('effort'), 'turn/start:result.turn.effort'))
    cancel_sent = False
    cancel_at = None
    watch = AuthWatch(rpc, runtime, account)
    changed = False
    turn_error_message = None
    while True:
        cancel = recorder.poll()
        # Once a stop is decided, from any source, the reason is kept and nothing is re-read.
        if not (changed or cancel or cancel_sent or rpc.unsupported):
            changed = watch.changed()
        cancel = cancel or rpc.unsupported or changed
        if cancel and cancel_at is None:
            # One deadline covering the interrupt and the completion after it, started where the
            # cancel is first seen, so an interrupt that never answers cannot extend the wait.
            cancel_at = time.monotonic()
            recorder.begin_grace(cancel_at)
        if cancel and not cancel_sent:
            try:
                rpc.request('turn/interrupt', {'threadId': thread, 'turnId': turn}, tick=False)
            except Rejected:
                # Under one deadline a failed interrupt still ends as interrupt_unconfirmed.
                pass
            cancel_sent = True
            if cancel_at is None:
                cancel_at = time.monotonic()
        if cancel and cancel_at is None:
            cancel_at = time.monotonic()
        if cancel_at is not None and time.monotonic()-cancel_at > recorder.grace:
            raise Rejected('interrupt_unconfirmed')
        try:
            msg = rpc.buffer.pop(0) if rpc.buffer else rpc.receive(.25)
        except queue.Empty:
            continue
        params = msg.get('params', {})
        if params.get('threadId') != thread:
            continue
        if params.get('turnId') == turn:
            if msg.get('method') == 'error':
                turn_error_message = server_message(params.get('error')) or turn_error_message
            if msg.get('method') == 'thread/tokenUsage/updated':
                state.usage = params.get('tokenUsage')
                recorder.record_usage(state.usage)
        if msg.get('method') == 'turn/completed' and params.get('turn', {}).get('id') == turn:
            status = params['turn']['status']
            require(status in TERMINAL, 'unsupported_terminal')
            items = params['turn'].get('items', [])
            if status == 'completed' and not any(i.get('type') == 'agentMessage' and i.get('phase') == 'final_answer' for i in items):
                stored = rpc.request('thread/read', {'threadId': thread, 'includeTurns': True})
                items = [i for t in stored['thread']['turns'] if t['id'] == turn for i in t.get('items', [])]
            text = ''
            if status == 'completed':
                try:
                    text = final_answer(items)
                except Rejected as error:
                    # Execution is terminal, but ambiguous output cannot authorize a quality gate.
                    return ('failed', '', str(error))
            error_kind = ('auth_profile_changed' if changed else
                          'unsupported_server_request' if rpc.unsupported else None)
            if status == 'failed' and error_kind is None and quota_exhausted_now(rpc):
                # A turn that stops at the usage limit is told apart by reading the usage again,
                # not by the server's message, whose wording can change.
                error_kind = 'quota_exhausted_during_run'
            if status == 'failed' and error_kind is None:
                error_kind = 'turn_failed'
                # Only server messages are safe here; exception text can contain credentials.
                detail = server_message(params['turn'].get('error')) or turn_error_message
                if detail:
                    error_kind += ': ' + detail
            return (status, text, error_kind)


class ForegroundRecorder:
    # Nothing is persisted; one stop flag and one deadline cover interruption.
    grace = 10

    def __init__(self, execution, stop):
        self.execution = execution
        self.stop = stop
        self.deadline = None

    def tick(self):
        require(not self.stop.is_set(), 'stop_requested')

    def poll(self):
        return self.stop.is_set()

    def record_thread(self, thread):
        pass

    def record_turn(self, turn):
        pass

    def record_usage(self, usage):
        pass

    def observe(self, **observations):
        apply_observations(self.execution, observations)

    def resolve_model(self, item):
        self.execution['model_resolution'].update(resolved=item['model'], source='model/list')

    def inflight(self, account):
        # This foreground process represents the only in-flight request it can observe.
        return 1

    def account_effective(self, payload, observed):
        # The running account, not the requested label: a caller whose name-to-CODEX_HOME
        # mapping is wrong can only notice by comparing the two afterwards.
        return observed['email'].strip()

    def begin_grace(self, now):
        self.deadline = now + self.grace

    def budget(self):
        return None if self.deadline is None else max(0.0, self.deadline-time.monotonic())

    def aborted(self):
        # Once the grace period has started the interrupt is already out and its completion
        # is what the wait is for, so only a stop seen before that ends a wait early.
        return self.deadline is None and self.stop.is_set()


WATCH_INTERVAL = 1
# Room for the main flow to see the stop flag (it polls every .25 seconds) and for the
# process to exit after Rpc.close.
STOP_SLACK = 1
# The spec gives 30 seconds from the caller's loss to both processes being gone. After the
# flag is raised the interrupt may wait out the grace period and Rpc.close may wait three
# times; the watcher sees the flag's cause up to one interval and one lookup later than the
# window it tolerates failed lookups for. Those add up to 6+1+2+1+10+9 = 29 seconds.
LOOKUP_FAILURE_WINDOW = 6


def settled_ancestors(pid, attempts=5):
    # A lookup that failed ends in -1; it describes the lookup, not the caller. Retry so the
    # baseline the watcher compares against is a complete chain.
    chain = ancestors(pid)
    while chain[-1:] == [-1] and attempts > 1:
        attempts -= 1
        time.sleep(.1)
        chain = ancestors(pid)
    return chain


def watch_caller(stop, chain, since, interval=WATCH_INTERVAL):
    # chain is a complete baseline; since is when the caller was last known to be there.
    while not stop.wait(interval):
        begun = time.monotonic()
        current = ancestors(os.getppid())
        if current[-1:] != [-1]:
            if current != chain:
                stop.set()
                return
            since = begun
            continue
        # ps failed under load. The part that was read still has to agree with the baseline;
        # only an unreadable remainder is skipped, and only within the window.
        seen = current[:-1]
        if seen != chain[:len(seen)] or time.monotonic()-since >= LOOKUP_FAILURE_WINDOW:
            stop.set()
            return


def utc_timestamp():
    # Wall clock in UTC to the second: the consumption comment copies it into 開始= / 終了=,
    # which the reader compares with reset times. A monotonic clock is not a time of day.
    return datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def run(request_path):
    # Taken before the request is read, so every result, failed or not, carries it.
    started_at = utc_timestamp()
    execution = None
    state = TurnState()
    status = text = error_kind = None
    rpc = runtime = None
    review_integrity = None
    review_cwd = None
    try:
        payload = json.loads(Path(request_path).read_text())
        require(isinstance(payload, dict), 'invalid_request')
        source = payload.pop('codex_home', None)
        margin = payload.pop('quota_margin_pct', 5)
        require(isinstance(source, str) and source.strip(), 'missing_codex_home')
        require(type(margin) in (int, float) and math.isfinite(margin) and 0 <= margin <= 100,
                'invalid_quota_margin_pct')
        payload.setdefault('request_id', 'run-'+digest(os.urandom(16))[:16])
        # validate_request insists on a label, but the label is only what the result records:
        # when the caller named no account the requested side stays empty in the result.
        label = payload.get('account')
        payload['account'] = label or payload['request_id']
        validate_request(payload)
        execution = execution_metadata(payload)
        execution['requested']['account'] = label or None
        if payload['role'] in ('review', 'impl-review'):
            review_integrity = {'valid': False, 'reason': 'snapshot_failed',
                                'before': None, 'after': None}
            try:
                review_integrity['before'] = review_snapshot(payload['cwd'])
            except Exception:
                raise Rejected('review_snapshot_failed') from None
            review_cwd = payload['cwd']
        home = Path(source).expanduser().resolve()
        require((home/'auth.json').is_file(), 'codex_home_not_found')
        # Identity comes from the CODEX_HOME the request named, so the match is self-contained:
        # no persistent registry decides which account this is.
        account = dict(auth_info(str(home)), home=str(home), quota_margin_pct=margin)
        stop = threading.Event()
        # The handler only raises the flag; every request to the App Server is sent from the
        # main flow, which checks it at the entry.
        for number in (signal.SIGTERM, signal.SIGINT):
            signal.signal(number, lambda *_: stop.set())
        since = time.monotonic()
        caller = settled_ancestors(os.getppid())
        # A baseline that could not be read in full cannot tell a lost caller from a slow ps.
        require(caller[-1:] != [-1], 'caller_lookup_failed')
        threading.Thread(target=watch_caller, args=(stop, caller, since), daemon=True).start()
        recorder = ForegroundRecorder(execution, stop)
        common = git_common_dir(payload['cwd'])
        runtime = foreground_runtime(payload['request_id'], str(home), payload['cwd'], common,
                                     payload.get('request_kind'))
        runtime_identity_matches(runtime, account)
        rpc = Rpc(str(runtime), payload['cwd'])
        rpc.budget = recorder.budget
        rpc.aborted = recorder.aborted
        rpc.poll_wait = .25
        status, text, error_kind = run_turn(rpc, recorder, payload, account, runtime,
                                            payload['cwd'], state)
    except Exception as error:
        # Exception text is deliberately not printed (it may contain credentials).
        status = text = None
        if isinstance(error, ServerRejected) and not state.accepted:
            # The server answered the start request, so no turn is running; keep the code.
            error_kind = 'server_rejected_start_'+str(error.code)
        else:
            error_kind = str(error) if isinstance(error, Rejected) else type(error).__name__
    finally:
        try:
            if rpc:
                rpc.close()
        finally:
            if runtime:
                discard_runtime(runtime)
                shutil.rmtree(runtime.parent, ignore_errors=True)
    if review_cwd is not None:
        try:
            review_integrity['after'] = review_snapshot(review_cwd)
            valid = review_integrity['before'] == review_integrity['after']
            review_integrity.update(valid=valid, reason=None if valid else 'target_changed')
        except Exception:
            review_integrity.update(valid=False, reason='snapshot_failed')
    if review_integrity is not None and not review_integrity['valid']:
        error_kind = error_kind or ('review_target_changed' if
            review_integrity['reason'] == 'target_changed' else 'review_snapshot_failed')
    # The wall clock can step back during the run; the fixed-width format orders as text,
    # so holding the end at the start keeps started_at from coming after ended_at.
    ended_at = max(started_at, utc_timestamp())
    print(json.dumps({'text': text or None, 'status': status, 'usage': state.usage,
                      'execution': execution, 'thread_id': state.thread_id,
                      'turn_id': state.turn_id, 'error_kind': error_kind,
                      'review_integrity': review_integrity,
                      'started_at': started_at, 'ended_at': ended_at}))
    raise SystemExit(0 if status == 'completed' and error_kind is None else 2)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    run_parser = sub.add_parser('run')
    run_parser.add_argument('--request', required=True)
    args = parser.parse_args()
    run(args.request)


if __name__ == '__main__':
    main()
