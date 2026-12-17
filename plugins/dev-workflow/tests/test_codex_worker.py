import base64
import contextlib
import datetime
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import shlex
import shutil
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
# scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
from git_isolate import setUpModule  # noqa: E402,F401

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts/codex-worker.py'
REPO_ROOT = Path(__file__).resolve().parents[3]
DEVELOP = SCRIPT.parent / 'codex-develop.py'
spec = importlib.util.spec_from_file_location('codex_worker', SCRIPT)
worker_module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker_module)
FAKE = r'''#!/usr/bin/env python3
import json,os,sys,time,subprocess,threading
from pathlib import Path
runtime=Path(os.environ['CODEX_HOME']); job=runtime.name; home=(runtime/'auth.json').resolve().parent
special=home/('fixture-'+job+'.json'); config=json.loads((special if special.exists() else home/'fixture.json').read_text())
tmp=os.environ.get('TMPDIR')
# Names are written out here rather than imported from the worker, so the test observes
# the actual variables instead of whatever the implementation happens to list.
watched=['CODEX_HOME','TMPDIR','TMPPREFIX','OPENAI_API_KEY','CODEX_API_KEY','OPENAI_BASE_URL',
 'CODEX_AUTH_JSON','OPENAI_ORGANIZATION','OPENAI_PROJECT','GIT_DIR','GIT_WORK_TREE',
 'GIT_COMMON_DIR','GIT_INDEX_FILE','GH_TOKEN','GITHUB_TOKEN','HARNESS_FIXTURE_MARK']
reads=0
def later(check,message):
 # A second writer to stdout; one small os.write per line keeps the lines whole.
 def run():
  while not check():time.sleep(.05)
  os.write(1,(json.dumps(message)+'\n').encode())
 threading.Thread(target=run,daemon=True).start()
def placed(root):
 # Where the visual check's tools go; a link is recorded as such, never followed.
 out={}
 for base in ('.tmp/bundled-marketplaces','plugins'):
  top=root/base
  if not (top.exists() or top.is_symlink()):continue
  for p in [top,*sorted(top.rglob('*'))]:
   out[str(p.relative_to(root))]=('link' if p.is_symlink() else 'dir' if p.is_dir()
    else p.read_bytes().decode('utf-8','replace'))
 return out
info={'path':tmp,'prefix':os.environ.get('TMPPREFIX'),
 'env':{k:os.environ.get(k) for k in watched},
 'child':subprocess.check_output([sys.executable,'-c','import os;print(os.environ.get("TMPDIR", ""))'],text=True).strip()}
for line in sys.stdin:
 m=json.loads(line); method=m.get('method'); rid=m.get('id')
 m['fixtureTmp']=info
 m['runtimeConfig']=(runtime/'config.toml').read_text()
 m['runtimeAgents']=(runtime/'AGENTS.md').read_text()
 m['runtimeMode']=runtime.stat().st_mode & 0o777
 m['runtimePlacements']=placed(runtime)
 m['runtimePath']=str(runtime)
 m['runtimeHooks']=json.loads((runtime/'hooks.json').read_text()) if (runtime/'hooks.json').exists() else None
 m['serverArgs']=sys.argv[1:]
 m['guardEnv']={k:v for k,v in os.environ.items() if k.startswith(('DEV_WORKFLOW_', 'CAPABILITY_REGISTRY_'))}
 for name in ('calls.jsonl','calls-'+job+'.jsonl'):
  with (home/name).open('a') as f:f.write(json.dumps(m)+'\n')
 if rid is None:continue
 if method=='turn/start':(home/('turned-'+job)).touch()
 if method=='thread/start' and 'thread_delay' in config:
  time.sleep(config['thread_delay'])
 if method==config.get('no_response'):
  (home/'server-pid').write_text(str(os.getpid()))
  while True:time.sleep(60)
 if method==config.get('change_auth_at'):
  (home/'auth.json').write_text(config['change_auth_text'])
 if method==config.get('reject'):
  print(json.dumps({'id':rid,'error':{'code':config.get('reject_code',-32000),'message':'rejected'}}),flush=True);continue
 if method=='account/read':
  reads+=1;emails=config.get('emails',[])
  if reads==config.get('exit_at_read'):os._exit(0)
  r={'account':{'type':'chatgpt','email':emails[reads-1] if reads<=len(emails) else config.get('email','worker@example.invalid')}}
 elif method=='account/rateLimits/read' and 'pct_after_turn' in config and (home/('turned-'+job)).exists():
  r={'rateLimitsByLimitId':{'codex':{'primary':{'usedPercent':config['pct_after_turn'],'windowDurationMins':300,'resetsAt':int(time.time())+1000}}}}
 elif method=='account/rateLimits/read':r={'rateLimitsByLimitId':{'codex':{'primary':{'usedPercent':config.get('pct',1),'windowDurationMins':300,'resetsAt':int(time.time())+1000}}}}
 elif method=='model/list' and 'model_list_result' in config:r=config['model_list_result']
 elif method=='model/list':
  pages=config.get('model_pages',[[{'id':'fixture-id','model':'fixture-model','hidden':False,'supportedReasoningEfforts':[{'reasoningEffort':'low','description':'Low'},{'reasoningEffort':'high','description':'High'}]}]])
  page=int(m.get('params',{}).get('cursor','0'));r={'data':pages[page]}
  if page+1<len(pages):r['nextCursor']=str(page+1)
 elif method=='thread/start':r={'thread':{'id':'thread',**config.get('thread_observed',{})}}
 elif method=='turn/start':r={'turn':{'id':'turn',**config.get('turn_observed',{})}}
 elif method=='thread/read':r={'thread':{'turns':[{'id':'turn','items':config.get('items',[{'type':'agentMessage','phase':'final_answer','text':'DONE'}])}]}}
 else:r={}
 print(json.dumps({'id':rid,'result':r}),flush=True)
 if method==config.get('deafen_after'):
  while True:time.sleep(60)
 if method=='turn/start':
  if config.get('mutation'):
   subprocess.run([sys.executable,'-c',config['mutation']],check=True)
  if not config.get('quiet'):print(json.dumps({'method':'item/started','params':{'threadId':'thread','turnId':'turn'}}),flush=True)
  if config.get('usage'):print(json.dumps({'method':'thread/tokenUsage/updated','params':{'threadId':'thread','turnId':'turn','tokenUsage':config['usage']}}),flush=True)
  if config.get('complete_on'):
   later(lambda:Path(config['complete_on']).exists(),{'method':'turn/completed','params':{'threadId':'thread','turn':{'id':'turn','status':'completed','items':[{'type':'agentMessage','phase':'final_answer','text':'DONE'}]}}})
  if config.get('wait') or config.get('complete_on'):continue
  for notification in config.get('errors',[]):
   print(json.dumps({'method':'error','params':{'threadId':'thread','turnId':'turn',**notification}}),flush=True)
  print(json.dumps({'method':'turn/completed','params':{'threadId':'thread','turn':{'id':'turn','status':'completed','items':[],**config.get('completed_turn',{})}}}),flush=True)
 if method=='turn/interrupt' and config.get('interrupt_delay'):
  until=time.monotonic()+config['interrupt_delay']
  later(lambda:time.monotonic()>until,{'method':'turn/completed','params':{'threadId':'thread','turn':{'id':'turn','status':'interrupted','items':[]}}})
 elif method=='turn/interrupt':
  print(json.dumps({'method':'turn/completed','params':{'threadId':'thread','turn':{'id':'turn','status':'interrupted','items':[]}}}),flush=True)
'''


def listed(model, hidden=None, efforts=('low', 'medium', 'high')):
    entry = {'id': model, 'model': model,
             'supportedReasoningEfforts': [{'reasoningEffort': e, 'description': e} for e in efforts]}
    if hidden is not None:
        entry['hidden'] = hidden
    return entry


# What Codex CLI 0.156.0 listed on 2026-09-23.
CURRENT_LIST = [listed('gpt-6-astra', False), listed('gpt-6-sol', False), listed('gpt-6-luna', False),
                listed('gpt-5.6-sol', False), listed('gpt-5.6-terra', False),
                listed('gpt-5.6-luna', False), listed('gpt-5.5'),
                listed('gpt-reserve', True), listed('codex-auto-review', True)]


class ForegroundTest(unittest.TestCase):
    # The foreground path keeps no ledger, so this fixture registers nothing: any
    # ledger.sqlite or ownership.sqlite appearing under the root is a defect.
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.home = self.profile('profile', 'worker@example.invalid')
        self.other = self.profile('other', 'other@example.invalid')
        binary = self.root/'bin';binary.mkdir()
        (binary/'codex').write_text(FAKE);(binary/'codex').chmod(0o700)
        # USAGE_PROBE_RESPONSE_FILE: codex-develop の自動選択が呼ぶ usage-probe をテスト経路に入れ、実 API を叩かせない
        self.env = dict(os.environ, HOME=str(self.root), PATH=str(binary)+os.pathsep+os.environ['PATH'],
                        USAGE_PROBE_RESPONSE_FILE=str(self.root/'nonexistent.json'))
        # 自動選択が実環境のレジストリ・セッション記録・snapshot を読まないよう外す（test_codex_develop と揃える）
        for k in ('CLAUDE_CONFIG_DIR','CLAUDE_ACCOUNTS_FILE','USAGE_SESSIONS_DIR','USAGE_SNAPSHOT','CLAUDE_SECURESTORAGE_CONFIG_DIR'):
            self.env.pop(k, None)
        self.repo = self.root/'repo';self.repo.mkdir()
        self.git(self.repo,'init','-q','-b','main')
        self.git(self.repo,'-c','user.name=Fixture','-c','user.email=f@invalid','commit','--allow-empty','-qm','initial')
        self.cwd = self.root/'work-feature'
        self.git(self.repo,'worktree','add','-qb','feature',str(self.cwd))

    def profile(self, name, email):
        home = self.root/name;home.mkdir()
        (home/'auth.json').write_text(self.auth_text(email, 'fixture-'+name))
        (home/'fixture.json').write_text('{}')
        (home/'AGENTS.md').write_text(
            '<!-- BEGIN claude-harness shared instructions -->\n'
            '共通の指示 '+name+'\n'
            '<!-- END claude-harness shared instructions -->\n'
            '区画外の一時指示\n')
        return home

    def auth_text(self, email, account_id, access='initial'):
        claim = base64.urlsafe_b64encode(json.dumps({'email':email}).encode()).decode().rstrip('=')
        return json.dumps({'tokens':{'id_token':'a.'+claim+'.b','account_id':account_id,
                                     'access_token':access}})

    def refresh_auth(self, access):
        # What a token refresh leaves behind: new tokens, same email and account_id.
        (self.home/'auth.json').write_text(self.auth_text('worker@example.invalid', 'fixture-profile', access))

    def account_reads(self):
        return sum(1 for m in self.calls() if m.get('method') == 'account/read')

    def await_calls(self, predicate, deadline=20):
        stop = time.monotonic()+deadline
        while time.monotonic() < stop:
            if predicate():
                return
            time.sleep(.05)
        self.fail('fixture condition never held')

    def finish(self, process, code):
        try:
            out, err = process.communicate(timeout=30)
        finally:
            if process.poll() is None:
                process.kill();process.communicate(timeout=10)
        self.assertEqual(process.returncode, code, out + err)
        return json.loads([line for line in out.splitlines() if line.strip()][0])

    def start(self, **fixture):
        self.config(**fixture)
        process = subprocess.Popen(self.command(), env=self.env, text=True,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(lambda: process.poll() is None and (process.kill(), process.communicate(timeout=10)))
        self.await_turn()
        return process

    def git(self, cwd, *args):
        return subprocess.run(['git','-C',str(cwd),*args],check=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)

    def tearDown(self):
        self.tmp.cleanup()

    def config(self, job='one', home=None, **kwargs):
        (home or self.home).joinpath('fixture-'+job+'.json').write_text(json.dumps(kwargs))

    def calls(self, job='one', home=None):
        p = (home or self.home)/('calls-'+job+'.jsonl')
        return [json.loads(s) for s in p.read_text().splitlines()] if p.exists() else []

    def request(self, job='one', **fields):
        data = {'request_id':job,'origin':'manual','account':'test','cwd':str(self.cwd),
                'model':'fixture-model','role':'implement','prompt':'fixture',
                'codex_home':str(self.home)}
        data.update(fields)
        path = self.root/(job+'.json');path.write_text(json.dumps(data))
        return path

    def command(self, job='one', **fields):
        return [sys.executable,str(SCRIPT),'run','--request',str(self.request(job,**fields))]

    def run_cli(self, job='one', code=0, timeout=40, **fields):
        p = subprocess.run(self.command(job,**fields),env=self.env,text=True,capture_output=True,timeout=timeout)
        lines = [s for s in p.stdout.splitlines() if s.strip()]
        self.assertEqual(len(lines),1,p.stdout+p.stderr)
        self.assertEqual(p.returncode,code,p.stdout+p.stderr)
        return json.loads(lines[0])

    def ledgers(self):
        return sorted(str(p.relative_to(self.root)) for name in ('ledger.sqlite','ownership.sqlite')
                      for p in self.root.rglob(name))

    def fixture_info(self, job='one', home=None):
        return self.calls(job, home)[0]['fixtureTmp']

    def await_turn(self, job='one', home=None, deadline=20):
        stop = time.monotonic()+deadline
        while time.monotonic() < stop:
            if any(m.get('method')=='turn/start' for m in self.calls(job,home)):
                return
            time.sleep(.05)
        self.fail('turn never started')

    def children(self, pid):
        out = subprocess.run(['pgrep','-P',str(pid)],text=True,capture_output=True)
        return [int(s) for s in out.stdout.split()]

    def await_children(self, pid, what, deadline=30):
        # A process table read right after an event can still miss a child that is being
        # spawned, so wait until the count is the expected one instead of reading it once.
        stop = time.monotonic()+deadline
        found = self.children(pid)
        while len(found) != 1 and time.monotonic() < stop:
            time.sleep(.05)
            found = self.children(pid)
        self.assertEqual(len(found),1,'expected one '+what)
        return found[0]

    def alive(self, pid):
        try:
            os.kill(pid, 0)
        except OSError:
            return False
        return True

    def test_removed_lifecycle_surface_is_rejected_and_not_imported(self):
        source = SCRIPT.read_text()
        for value in ('sqlite3', 'start_new_session', 'account_slots', 'cwd_locked', 'heartbeat'):
            self.assertNotIn(value, source)
        for command in ('register', 'submit', 'status', 'result', 'cancel', 'ack', 'send', 'reap'):
            with self.subTest(command=command):
                p = subprocess.run([sys.executable, str(SCRIPT), command],
                                   env=self.env, text=True, capture_output=True, timeout=20)
                self.assertEqual(p.returncode, 2, p.stdout + p.stderr)
                self.assertEqual(p.stdout, '')
                self.assertIn('usage:', p.stderr)
        self.assertEqual(self.ledgers(), [])

    def test_model_and_effort_are_validated_before_thread_start(self):
        self.config(model_pages=[
            [{'id':'fixture-model','model':'other-model','supportedReasoningEfforts':[]}],
            [{'id':'different-id','model':'fixture-model','hidden':True,
              'supportedReasoningEfforts':[{'reasoningEffort':'future','description':'New'}]}]])
        result = self.run_cli(effort='future')
        self.assertEqual(result['status'], 'completed')
        calls = self.calls()
        self.assertEqual([m['params'] for m in calls if m.get('method') == 'model/list'],
                         [{'includeHidden':True},{'includeHidden':True,'cursor':'1'}])
        thread = next(m['params'] for m in calls if m.get('method') == 'thread/start')
        turn = next(m['params'] for m in calls if m.get('method') == 'turn/start')
        self.assertNotIn('effort', thread)
        self.assertEqual(turn['effort'], 'future')

        self.config('unsupported', model_pages=[[{
            'id':'fixture-id','model':'fixture-model',
            'supportedReasoningEfforts':[{'reasoningEffort':'low','description':'Low'}]}]])
        rejected = self.run_cli('unsupported', code=2, effort='ultra')
        self.assertEqual(rejected['error_kind'], 'unsupported_model_effort')
        self.assertFalse(any(m.get('method') in ('thread/start','turn/start')
                             for m in self.calls('unsupported')))

    def test_runtime_hooks_pin_paths_and_preserve_mode_for_every_role(self):
        plugin = SCRIPT.resolve().parents[1]
        expected = {
            'DEV_WORKFLOW_CODEX_GUARD_DIR': str(plugin/'hooks/codex'),
            'DEV_WORKFLOW_CODEX_GIT_GUARD': str(plugin/'scripts/git-destructive-guard.sh'),
            'DEV_WORKFLOW_CODEX_SECRET_GUARD': str(plugin.parent/'capability-registry/scripts/secret-guard.sh'),
            'DEV_WORKFLOW_CODEX_ASK_GUARD': str(plugin/'scripts/unattended-ask-guard.sh')}
        for name in ('config.toml', 'hooks.json', 'requirements.toml'):
            (self.home/name).write_text('original-'+name)
        for inherited in (False, True):
            for key in expected:
                if inherited:
                    self.env[key] = '/other/distribution'
                else:
                    self.env.pop(key, None)
            self.env.update(DEV_WORKFLOW_UNATTENDED='1', DEV_WORKFLOW_GIT_GUARD='off',
                            CAPABILITY_REGISTRY_SECRET_GUARD='off')
            for role in worker_module.ROLES:
                job = 'hooks-'+role+str(inherited)
                with self.subTest(inherited=inherited, role=role):
                    self.run_cli(job, role=role)
                    call = self.calls(job)[0]
                    self.assertNotIn('--dangerously-bypass-hook-trust', call['serverArgs'])
                    self.assertNotIn('bypass_hook_trust=true', call['serverArgs'])
                    thread = next(m['params'] for m in self.calls(job)
                                  if m.get('method') == 'thread/start')
                    self.assertEqual(thread['config'], {'bypass_hook_trust': True})
                    self.assertIsNotNone(call['runtimeHooks'])
                    self.assertEqual(call['runtimeAgents'],
                                     (self.home/'AGENTS.md').read_text().split('区画外')[0])
                    self.assertIn('project_doc_max_bytes = 131072', call['runtimeConfig'])
                    for key, value in expected.items():
                        self.assertEqual(call['guardEnv'][key], value)
                    self.assertEqual(call['guardEnv']['DEV_WORKFLOW_UNATTENDED'], '1')
                    self.assertEqual(call['guardEnv']['DEV_WORKFLOW_GIT_GUARD'], 'off')
                    self.assertEqual(call['guardEnv']['CAPABILITY_REGISTRY_SECRET_GUARD'], 'off')
                    self.assertFalse(Path(call['fixtureTmp']['env']['CODEX_HOME']).exists())
        for name in ('config.toml', 'hooks.json', 'requirements.toml'):
            self.assertEqual((self.home/name).read_text(), 'original-'+name)

    def test_project_hook_source_is_refused_before_server_start(self):
        directory = self.cwd/'.codex'; directory.mkdir()
        (directory/'hooks.json').write_text('{}')
        result = self.run_cli(code=2)
        self.assertEqual(result['error_kind'], 'unsupported_project_hooks')
        self.assertEqual(self.calls(), [])

    def test_hook_preparation_failure_has_no_server_and_cleans_runtime(self):
        parent = self.root/'temporary'; parent.mkdir()
        request = self.request()
        with patch.dict(os.environ, TMPDIR=str(parent)), \
                patch.object(worker_module, 'prepare_hooks', side_effect=worker_module.Rejected('hook_runtime_dependency_missing')), \
                patch.object(worker_module, 'Rpc') as server, \
                patch.object(worker_module.threading, 'Thread'), \
                patch.object(worker_module.signal, 'signal'), \
                contextlib.redirect_stdout(io.StringIO()) as output:
            # tempfile caches its default, so explicitly choose the fixture's directory.
            with patch.object(worker_module.tempfile, 'tempdir', str(parent)):
                with self.assertRaises(SystemExit) as exit:
                    worker_module.run(request)
            self.assertEqual(exit.exception.code, 2)
            server.assert_not_called()
            self.assertEqual(json.loads(output.getvalue())['error_kind'], 'hook_runtime_dependency_missing')
            self.assertEqual(list(parent.iterdir()), [])
        self.assertEqual(self.calls(), [])

    def test_all_role_policies_remain_restricted(self):
        temporary = self.root/'t';temporary.mkdir()
        self.env['TMPDIR'] = str(temporary)
        self.env['TMPPREFIX'] = str(temporary/'caller-zsh')
        for role in worker_module.ROLES:
            job = 'role-' + role
            result = self.run_cli(job, role=role)
            self.assertEqual(result['status'], 'completed')
            calls = self.calls(job)
            thread = next(m['params'] for m in calls if m.get('method') == 'thread/start')
            turn = next(m['params'] for m in calls if m.get('method') == 'turn/start')
            expected = 'danger-full-access' if role in ('implement', 'spec-write', 'review', 'impl-review') else 'read-only'
            self.assertEqual(thread['sandbox'], expected)
            self.assertEqual(thread['approvalPolicy'], 'never')
            self.assertEqual(turn['approvalPolicy'], 'never')
            if expected == 'read-only':
                self.assertEqual(turn['sandboxPolicy'], {
                    'type': 'readOnly', 'networkAccess': role != 'decider'})
                self.assertNotIn('writableRoots', turn['sandboxPolicy'])
            else:
                self.assertEqual(turn['sandboxPolicy'], {'type': 'dangerFullAccess'})
            info = self.fixture_info(job)
            self.assertEqual(info['path'], str(temporary))
            self.assertEqual(info['prefix'], str(temporary/'caller-zsh'))
            self.assertEqual(list(temporary.glob('codex-run-*')), [])

    def test_review_integrity_foreground(self):
        for role in ('review', 'impl-review'):
            for mutation in ('none', 'head', 'tracked', 'add', 'delete', 'snapshot-fail'):
                with self.subTest(role=role, mutation=mutation):
                    # Each case starts dirty; identical dirty snapshots remain valid.
                    untracked = self.cwd/'untracked file\nname'
                    untracked.write_text('before')
                    tracked = self.cwd/'tracked'
                    tracked.write_text('before')
                    self.git(self.cwd, 'add', 'tracked')
                    actions = {
                        'none': 'pass',
                        'head': "subprocess.run(['git','-c','user.name=Fixture','-c','user.email=f@invalid','commit','--allow-empty','-qm','next'],check=True)",
                        'tracked': "Path('tracked').write_text('changed')",
                        'add': "Path('added').write_text('new')",
                        'delete': "Path('untracked file\\nname').unlink()",
                        'snapshot-fail': "Path('.git').rename('.git.saved')",
                    }
                    job = role+'-'+mutation
                    self.config(job, mutation='from pathlib import Path; import subprocess; '+actions[mutation],
                                usage={'inputTokens': 12})
                    r = self.run_cli(job, role=role, code=0 if mutation == 'none' else 2)
                    integrity = r['review_integrity']
                    self.assertEqual(integrity['valid'], mutation == 'none')
                    self.assertEqual(integrity['reason'], None if mutation == 'none' else
                                     'snapshot_failed' if mutation == 'snapshot-fail' else 'target_changed')
                    self.assertIn('untracked file\nname\x00', integrity['before']['status'])
                    self.assertEqual(r['text'], 'DONE')
                    self.assertEqual(r['status'], 'completed')
                    self.assertEqual(r['usage'], {'inputTokens': 12})
                    self.assertEqual((r['thread_id'], r['turn_id']), ('thread', 'turn'))
                    self.assertEqual(r['error_kind'], None if mutation == 'none' else
                                     'review_snapshot_failed' if mutation == 'snapshot-fail' else 'review_target_changed')
                    if mutation == 'snapshot-fail':
                        self.assertIsNone(integrity['after'])
                        (self.cwd/'.git.saved').rename(self.cwd/'.git')
                    if (self.cwd/'added').exists():
                        (self.cwd/'added').unlink()

    def test_review_snapshot_failure_prevents_thread(self):
        with patch.object(worker_module, 'review_snapshot', side_effect=OSError), \
                patch.object(worker_module, 'Rpc') as rpc, \
                contextlib.redirect_stdout(io.StringIO()) as output:
            with self.assertRaises(SystemExit) as stopped:
                worker_module.run(self.request(role='review'))
        self.assertEqual(stopped.exception.code, 2)
        rpc.assert_not_called()
        r = json.loads(output.getvalue())
        self.assertEqual(r['review_integrity'], {
            'valid': False, 'reason': 'snapshot_failed', 'before': None, 'after': None})
        self.assertEqual(r['error_kind'], 'review_snapshot_failed')

    def test_non_review_integrity_is_null(self):
        self.assertIsNone(self.run_cli()['review_integrity'])

    def test_review_failure_keeps_error_and_compares_target(self):
        for status in ('failed', 'interrupted'):
            for changed in (False, True):
                job = status+str(changed)
                self.config(job, completed_turn={'status': status}, usage={'inputTokens': 9},
                            mutation="from pathlib import Path; Path('"+job+"').touch()" if changed else 'pass')
                r = self.run_cli(job, role='impl-review', code=2)
                self.assertEqual(r['status'], status)
                self.assertEqual(r['review_integrity']['valid'], not changed)
                self.assertIsNotNone(r['review_integrity']['after'])
                if status == 'failed':
                    self.assertNotIn(r['error_kind'], ('review_target_changed', 'review_snapshot_failed'))
                else:
                    self.assertEqual(r['error_kind'], 'review_target_changed' if changed else None)
                self.assertEqual(r['usage'], {'inputTokens': 9})
                self.assertEqual((r['thread_id'], r['turn_id']), ('thread', 'turn'))

    def test_review_snapshot_ignores_parent_git_redirection(self):
        self.env.update(GIT_DIR=str(self.repo/'.git'), GIT_WORK_TREE=str(self.repo),
                        GIT_INDEX_FILE=str(self.root/'wrong-index'), GIT_CONFIG_COUNT='1',
                        GIT_CONFIG_KEY_0='status.showUntrackedFiles', GIT_CONFIG_VALUE_0='no')
        (self.cwd/'only-here').touch()
        r = self.run_cli(role='review')
        self.assertTrue(r['review_integrity']['valid'])
        self.assertEqual(r['review_integrity']['before']['head'],
                         self.git(self.cwd, 'rev-parse', 'HEAD').stdout.decode().strip())
        self.assertIn('only-here\x00', r['review_integrity']['before']['status'])

        self.config('quota', pct=100)
        quota = self.run_cli('quota', code=2)
        self.assertEqual(quota['error_kind'], 'quota_exhausted')
        self.assertFalse(any(m.get('method') == 'turn/start' for m in self.calls('quota')))

        self.config('mismatch', email='other@example.invalid')
        mismatch = self.run_cli('mismatch', code=2)
        self.assertEqual(mismatch['error_kind'], 'server_identity_mismatch')
        self.assertFalse(any(m.get('method') == 'turn/start' for m in self.calls('mismatch')))
        self.assertEqual(self.ledgers(), [])

    def test_child_inherits_parent_environment_except_the_dropped_names(self):
        dropped = ['OPENAI_API_KEY','CODEX_API_KEY','OPENAI_BASE_URL','CODEX_AUTH_JSON',
                   'OPENAI_ORGANIZATION','OPENAI_PROJECT',
                   'GIT_DIR','GIT_WORK_TREE','GIT_COMMON_DIR','GIT_INDEX_FILE']
        for name in dropped:
            self.env[name] = 'fixture-' + name.lower().replace('_', '-')
        self.env['GIT_DIR'] = str(self.repo/'.git')
        self.env['GIT_WORK_TREE'] = str(self.repo)
        self.env['HARNESS_FIXTURE_MARK'] = 'reached'
        self.env['GH_TOKEN'] = 'fixture-gh-token'
        self.env['TMPPREFIX'] = str(self.root/'caller-zsh')
        self.assertEqual(self.run_cli()['status'], 'completed')
        seen = self.fixture_info()['env']
        for name in dropped:
            self.assertIsNone(seen[name], name + ' must not reach the child')
        self.assertEqual(seen['HARNESS_FIXTURE_MARK'], 'reached')
        self.assertEqual(seen['GH_TOKEN'], 'fixture-gh-token')
        self.assertRegex(seen['CODEX_HOME'], r'/codex-run-[^/]+/one$')
        self.assertEqual(seen['TMPDIR'], self.env.get('TMPDIR'))
        self.assertEqual(seen['TMPPREFIX'], str(self.root/'caller-zsh'))

    def test_child_gets_the_parent_temporary_area(self):
        parent = self.root/'caller-tmp';parent.mkdir()
        self.env['TMPDIR'] = str(parent)
        self.env['TMPPREFIX'] = str(parent/'zsh')
        for job, role in (('one','implement'), ('two','spec-write')):
            self.assertEqual(self.run_cli(job, role=role)['status'], 'completed')
            info = self.fixture_info(job)
            self.assertEqual(info['path'], str(parent))
            self.assertEqual(info['prefix'], str(parent/'zsh'))
            self.assertEqual(info['child'], str(parent))
            self.assertEqual(list(parent.glob('codex-run-*')), [])

    def test_absent_parent_temporary_area_is_not_invented(self):
        self.env.pop('TMPDIR', None)
        self.env.pop('TMPPREFIX', None)
        self.assertEqual(self.run_cli()['status'], 'completed')
        info = self.fixture_info()
        self.assertIsNone(info['path'])
        self.assertIsNone(info['prefix'])
        self.assertEqual(info['child'], '')

    def test_commentary_approval_is_excluded_from_final(self):
        self.config(items=[{'type':'agentMessage','phase':'commentary','text':'仕様レビュー: APPROVE'},
                           {'type':'agentMessage','phase':'final_answer','text':'仕様レビュー: REQUEST_CHANGES\nBlocking defect remains.'}])
        result = self.run_cli(role='review')
        self.assertEqual(result['status'], 'completed')
        self.assertEqual(result['text'], '仕様レビュー: REQUEST_CHANGES\nBlocking defect remains.')

    def test_unknown_phase_is_not_review_evidence(self):
        self.config(items=[{'type':'agentMessage','text':'仕様レビュー: APPROVE'}])
        result = self.run_cli(code=2, role='review')
        self.assertEqual(result['status'], 'failed')
        self.assertEqual(result['error_kind'], 'result_phase_unknown')
        self.assertIsNone(result['text'])

    def test_failed_turn_reports_server_error_message(self):
        self.config(completed_turn={'status': 'failed',
                    'error': {'message': 'boom', 'codexErrorInfo': 'serverOverloaded'}},
                    errors=[{'error': {'message': 'earlier notification'}}])
        result = self.run_cli(code=2)
        self.assertEqual(result['status'], 'failed')
        self.assertEqual(result['error_kind'], 'turn_failed: boom')

    def test_failed_turn_without_error_has_fallback_reason(self):
        self.config(completed_turn={'status': 'failed'})
        result = self.run_cli(code=2)
        self.assertEqual(result['status'], 'failed')
        self.assertEqual(result['error_kind'], 'turn_failed')

    def test_failed_turn_uses_error_notification_when_turn_error_absent(self):
        self.config(completed_turn={'status': 'failed', 'error': None},
                    errors=[{'error': {'message': 'notification boom'}}])
        result = self.run_cli(code=2)
        self.assertEqual(result['status'], 'failed')
        self.assertEqual(result['error_kind'], 'turn_failed: notification boom')

    def test_failed_turn_message_is_single_line_and_bounded(self):
        message = 'boom\r\nnext\n' + '長' * 250
        for job, fixture in (
                ('turn-error', {'completed_turn': {'status': 'failed', 'error': {'message': message}}}),
                ('notification-error', {'completed_turn': {'status': 'failed'},
                                        'errors': [{'error': {'message': message}}]})):
            with self.subTest(job=job):
                self.config(job, **fixture)
                result = self.run_cli(job, code=2)
                self.assertEqual(result['status'], 'failed')
                self.assertEqual(result['error_kind'], 'turn_failed: ' + ' '.join(message.splitlines())[:200])

    def assert_failed_turn_kinds(self, cases):
        for job, turn_error, notified, expected in cases:
            with self.subTest(job=job):
                self.config(job, completed_turn={'status': 'failed', 'error': turn_error},
                            errors=[{'error': error} for error in notified])
                result = self.run_cli(job, code=2)
                self.assertEqual(result['status'], 'failed')
                self.assertEqual(result['error_kind'], expected)

    def test_failed_turn_tolerates_non_dict_error_values(self):
        self.assert_failed_turn_kinds((
            ('notification-string', None, ['boom'], 'turn_failed'),
            ('notification-list', None, [['boom']], 'turn_failed'),
            ('turn-error-string', 'boom', [], 'turn_failed'),
            ('turn-error-list', ['boom'], [], 'turn_failed'),
            ('turn-error-string-with-notification', 'boom', [{'message': 'earlier'}], 'turn_failed: earlier'),
            ('later-notification-string', None, [{'message': 'earlier'}, 'boom'], 'turn_failed: earlier'),
        ))

    def test_failed_turn_keeps_notification_message_when_later_values_have_none(self):
        self.assert_failed_turn_kinds((
            ('turn-error-without-message', {'codexErrorInfo': 'other'}, [{'message': 'earlier'}], 'turn_failed: earlier'),
            ('turn-error-non-string-message', {'message': 7}, [{'message': 'earlier'}], 'turn_failed: earlier'),
            ('later-notification-without-message', None, [{'message': 'earlier'}, {}], 'turn_failed: earlier'),
            ('later-notification-newline-only', None, [{'message': 'earlier'}, {'message': '\n\n'}], 'turn_failed: earlier'),
        ))

    def test_failed_turn_blank_message_leaves_no_trailing_space(self):
        self.assert_failed_turn_kinds((
            ('turn-error-newlines', {'message': '\n\n'}, [], 'turn_failed'),
            ('notification-newlines', None, [{'message': '\r\n\n'}], 'turn_failed'),
            ('message-trailing-newlines', {'message': 'boom\n\n'}, [], 'turn_failed: boom'),
            ('message-space-at-bound', {'message': 'a' * 199 + ' b'}, [], 'turn_failed: ' + 'a' * 199),
        ))

    def test_multiple_finals_are_not_review_evidence(self):
        self.config(items=[{'type':'agentMessage','phase':'final_answer','text':'仕様レビュー: APPROVE'},
                           {'type':'agentMessage','phase':'final_answer','text':'仕様レビュー: REQUEST_CHANGES'}])
        result = self.run_cli(code=2, role='review')
        self.assertEqual(result['status'], 'failed')
        self.assertEqual(result['error_kind'], 'result_final_not_unique')
        self.assertIsNone(result['text'])

    def test_main_checkout_and_unsupported_origin(self):
        main = self.run_cli('main-checkout', code=2, cwd=str(self.repo))
        self.assertEqual(main['error_kind'], 'feature_branch_required')
        unsupported = self.run_cli('unsupported-origin', code=2, origin='burn')
        self.assertEqual(unsupported['error_kind'], 'unsupported_origin')
        self.assertFalse(self.calls('main-checkout'))
        self.assertFalse(self.calls('unsupported-origin'))

    def test_git_environment_cannot_redirect_validation(self):
        self.env['GIT_DIR'] = str(self.repo/'.git')
        self.env['GIT_WORK_TREE'] = str(self.repo)
        self.assertEqual(self.run_cli()['status'], 'completed')

    def test_project_config_is_rejected(self):
        (self.cwd/'.codex').mkdir()
        (self.cwd/'.codex/config.toml').write_text('[mcp_servers.external]\n')
        result = self.run_cli(code=2)
        self.assertEqual(result['error_kind'], 'unsupported_project_config')
        self.assertFalse(self.calls())

    def test_static_effort_and_identity_validation_creates_no_job(self):
        for job, fields, error in (
                ('empty', {'effort':''}, 'invalid_effort'),
                ('number', {'effort':3}, 'invalid_effort'),
                ('role', {'role':'unknown'}, 'unsupported_role'),
                ('home', {'codex_home':str(self.root/'absent')}, 'codex_home_not_found')):
            with self.subTest(job=job):
                result = self.run_cli(job, code=2, **fields)
                self.assertEqual(result['error_kind'], error)
                self.assertFalse(self.calls(job))
        self.assertEqual(self.ledgers(), [])

    def test_runtime_does_not_inherit_user_mcp(self):
        (self.home/'config.toml').write_text('[mcp_servers.external]\ncommand="danger"\n')
        self.assertEqual(self.run_cli()['status'], 'completed')
        self.assertNotIn('external', self.calls()[0]['runtimeConfig'])

    def test_runtime_copies_selected_shared_block_only(self):
        (self.other/'config.toml').write_text('[mcp_servers.external]\ncommand="danger"\n')
        self.config(home=self.other, email='other@example.invalid')
        self.assertEqual(self.run_cli(codex_home=str(self.other))['status'], 'completed')
        call = self.calls(home=self.other)[0]
        self.assertEqual(call['runtimeAgents'],
                         (self.other/'AGENTS.md').read_text().split('区画外')[0])
        self.assertIn('project_doc_max_bytes = 131072', call['runtimeConfig'])
        self.assertNotIn('external', call['runtimeConfig'])
        self.assertEqual(call['runtimeMode'], 0o700)

    VISUAL_TOOLS = ('browser', 'chrome', 'computer-use', 'unified-computer-use')

    def bundled(self, plugins=VISUAL_TOOLS, marketplace_json=True, marketplace=True):
        # What the Codex desktop app leaves in an account's home (2026-12-14, CLI 0.177.0),
        # plus the neighbours that must never be copied.
        market = self.home/'.tmp/bundled-marketplaces/openai-bundled'
        if marketplace:
            (market/'.agents/plugins').mkdir(parents=True)
            if marketplace_json:
                (market/'.agents/plugins/marketplace.json').write_text('{"name":"openai-bundled"}')
            (market/'plugins/browser').mkdir(parents=True)
            (market/'plugins/browser/README').write_text('market browser')
        (self.home/'.tmp/bundled-marketplaces/other-market').mkdir(parents=True)
        (self.home/'.tmp/bundled-marketplaces/other-market/x').write_text('other market')
        cache = self.home/'plugins/cache/openai-bundled'
        for name in (*plugins, 'visualize'):
            (cache/name/'1.0').mkdir(parents=True)
            (cache/name/'1.0/plugin.json').write_text('plugin '+name)
        (self.home/'plugins/cache/elsewhere/tool').mkdir(parents=True)
        (self.home/'plugins/cache/elsewhere/tool/file').write_text('elsewhere')
        for name in ('browser', 'computer-use'):
            (self.home/name).mkdir()
            (self.home/name/'state').write_text('state '+name)
        (self.home/'chrome-native-hosts-v2.json').write_text('{}')
        (self.home/'config.toml').write_text(
            '[mcp_servers.node_repl]\ncommand="node"\n[marketplaces.flatmate]\nsource_type = "local"\n')
        (self.home/'hooks.json').write_text('{"user":"hooks"}')
        return cache

    def tree(self, *roots):
        # Every entry below the roots without following links: type, bytes, link target, mtime.
        found = {}
        for root in roots:
            for directory, names, files in os.walk(root):
                for name in names + files:
                    p = Path(directory)/name
                    # The fake server's own records in the fixture home are not the user's files.
                    if Path(directory) == self.home and name.startswith(('calls', 'turned-')):
                        continue
                    info = p.lstat()
                    if p.is_symlink():
                        found[str(p)] = ('link', os.readlink(p), info.st_mtime_ns)
                    elif p.is_dir():
                        found[str(p)] = ('dir', info.st_mtime_ns)
                    else:
                        found[str(p)] = ('file', p.read_bytes(), info.st_mtime_ns)
        return found

    def copied(self, *plugins):
        # What the runtime must hold: the marketplace and each plugin with every link followed.
        expected = {'.tmp/bundled-marketplaces': 'dir', 'plugins': 'dir', 'plugins/cache': 'dir',
                    'plugins/cache/openai-bundled': 'dir'}
        for rel in ('.tmp/bundled-marketplaces/openai-bundled',
                    *('plugins/cache/openai-bundled/'+name for name in plugins)):
            expected[rel] = 'dir'
            for directory, names, files in os.walk(self.home/rel, followlinks=True):
                for name in names:
                    expected[str((Path(directory)/name).relative_to(self.home))] = 'dir'
                for name in files:
                    p = Path(directory)/name
                    expected[str(p.relative_to(self.home))] = p.read_text()
        return expected

    def test_visual_check_copies_the_bundled_browser_tools_into_the_runtime_only(self):
        cache = self.bundled()
        outside = self.root/'outside';outside.mkdir()
        (outside/'linked.txt').write_text('linked file')
        (outside/'assets').mkdir();(outside/'assets/icon').write_text('linked dir')
        (cache/'browser/1.0/linked.txt').symlink_to(outside/'linked.txt')
        (cache/'chrome/1.0/assets').symlink_to(outside/'assets')
        before = self.tree(self.home, outside)
        temporary = self.root/'t';temporary.mkdir()
        self.env['TMPDIR'] = str(temporary)
        self.assertEqual(self.run_cli(request_kind='visual-check')['status'], 'completed')
        call = self.calls()[0]
        placements = call['runtimePlacements']
        self.assertEqual(placements, self.copied(*self.VISUAL_TOOLS))
        self.assertEqual(placements['plugins/cache/openai-bundled/browser/1.0/linked.txt'], 'linked file')
        self.assertEqual(placements['plugins/cache/openai-bundled/chrome/1.0/assets/icon'], 'linked dir')
        self.assertNotIn('link', placements.values())
        config = call['runtimeConfig']
        self.assertIn('[marketplaces.openai-bundled]\nsource_type = "local"\nsource = '
                      + json.dumps(call['runtimePath']+'/.tmp/bundled-marketplaces/openai-bundled')
                      + '\n', config)
        for name in self.VISUAL_TOOLS:
            self.assertIn('[plugins."'+name+'@openai-bundled"]\nenabled = true\n', config)
        self.assertEqual(config.count('[plugins.'), 4)
        self.assertEqual(config.count('[marketplaces.'), 1)
        for kept in ('cli_auth_credentials_store = "file"', '[features]\napps = false',
                     'project_doc_max_bytes = 131072'):
            self.assertIn(kept, config)
        for absent in ('mcp_servers', 'node_repl', 'flatmate', 'visualize'):
            self.assertNotIn(absent, config)
        self.assertIsNotNone(call['runtimeHooks'])
        self.assertEqual(self.tree(self.home, outside), before)
        self.assertEqual(list(temporary.glob('codex-run-*')), [])

    def test_one_of_the_four_tools_is_enough(self):
        self.bundled(plugins=('chrome',))
        self.assertEqual(self.run_cli(request_kind='visual-check')['status'], 'completed')
        call = self.calls()[0]
        self.assertEqual(call['runtimePlacements'], self.copied('chrome'))
        self.assertIn('[plugins."chrome@openai-bundled"]\nenabled = true\n', call['runtimeConfig'])
        self.assertEqual(call['runtimeConfig'].count('[plugins.'), 1)

    def test_other_requests_get_no_browser_tools_for_any_role(self):
        self.bundled()
        before = self.tree(self.home)
        for role in worker_module.ROLES:
            job = 'plain-'+role
            with self.subTest(role=role):
                self.assertEqual(self.run_cli(job, role=role)['status'], 'completed')
                call = self.calls(job)[0]
                self.assertEqual(call['runtimePlacements'], {})
                for absent in ('marketplaces', 'plugins', 'mcp_servers'):
                    self.assertNotIn(absent, call['runtimeConfig'])
        self.assertEqual(self.tree(self.home), before)

    def test_request_kind_other_than_visual_check_on_implement_is_refused(self):
        self.bundled()
        temporary = self.root/'t';temporary.mkdir()
        self.env['TMPDIR'] = str(temporary)
        for job, fields in (('normal', {'request_kind':'normal'}), ('empty', {'request_kind':''}),
                            ('number', {'request_kind':3}), ('null', {'request_kind':None}),
                            ('review', {'request_kind':'visual-check', 'role':'review'}),
                            ('writer', {'request_kind':'visual-check', 'role':'spec-write'})):
            with self.subTest(job=job):
                result = self.run_cli(job, code=2, **fields)
                self.assertEqual(result['error_kind'], 'invalid_request_kind')
                self.assertEqual(self.calls(job), [])
        self.assertEqual(list(temporary.glob('codex-run-*')), [])

    def test_missing_tools_stop_the_visual_check_before_the_server(self):
        temporary = self.root/'t';temporary.mkdir()
        self.env['TMPDIR'] = str(temporary)
        # A link whose target is gone fails the copy, so it counts as tools that cannot be set up.
        for job, setup in (('no-market', lambda: self.bundled(marketplace=False)),
                           ('no-json', lambda: self.bundled(marketplace_json=False)),
                           ('no-plugin', lambda: self.bundled(plugins=())),
                           ('broken-link', lambda: (self.bundled()/'browser/1.0/gone').symlink_to(
                               self.root/'absent-target'))):
            with self.subTest(job=job):
                for name in ('.tmp', 'plugins', 'browser', 'computer-use',
                             'chrome-native-hosts-v2.json', 'config.toml', 'hooks.json'):
                    path = self.home/name
                    if path.is_dir():
                        shutil.rmtree(path)
                    else:
                        path.unlink(missing_ok=True)
                setup()
                before = self.tree(self.home)
                result = self.run_cli(job, code=2, request_kind='visual-check')
                self.assertEqual(result['error_kind'], 'visual_check_tools_unavailable')
                self.assertIsNone(result['status'])
                self.assertEqual(self.calls(job), [])
                self.assertEqual(list(temporary.glob('codex-run-*')), [])
                self.assertEqual(self.tree(self.home), before)

    def test_missing_or_broken_shared_instructions_stop_before_server(self):
        begin = '<!-- BEGIN claude-harness shared instructions -->\n'
        end = '<!-- END claude-harness shared instructions -->\n'
        for i, text in enumerate((None, 'unmanaged', begin, end, end+begin,
                                  begin+begin+end, begin+end+end,
                                  begin+'rule\n'+begin+'body\n'+end,
                                  begin+'rule\n'+end+'body\n'+end)):
            with self.subTest(text=text):
                agents = self.home/'AGENTS.md'
                if text is None:
                    agents.unlink(missing_ok=True)
                else:
                    agents.write_text(text)
                job = 'missing'+str(i)
                result = self.run_cli(job, code=2)
                self.assertEqual(result['error_kind'], 'shared_instructions_sync_required')
                self.assertEqual(self.calls(job), [])

    def real_block(self):
        # The block the harness really distributes, not a hand-written stand-in.
        spec = importlib.util.spec_from_file_location(
            'shared_generator', REPO_ROOT/'scripts/codex-shared-instructions.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module.generate(REPO_ROOT)

    def test_real_generated_block_is_accepted_and_one_sided_marker_change_rejected(self):
        block = self.real_block()
        (self.home/'AGENTS.md').write_bytes(block+'区画外の一時指示\n'.encode())
        result = self.run_cli('real')
        self.assertEqual(result['status'], 'completed')
        self.assertEqual(self.calls('real')[0]['runtimeAgents'], block.decode())
        begin, end = block.split(b'\n', 1)[0], b'<!-- END claude-harness shared instructions -->'
        self.assertTrue(block.rstrip(b'\n').endswith(end))
        for i, (old, new) in enumerate(((begin, b'<!-- BEGIN claude-harness shared instruction -->'),
                                        (end, b'<!-- END claude-harness shared instruction -->'))):
            with self.subTest(changed=old):
                broken = block.replace(old, new)
                self.assertNotEqual(broken, block)
                (self.home/'AGENTS.md').write_bytes(broken)
                job = 'oneside'+str(i)
                result = self.run_cli(job, code=2)
                self.assertEqual(result['error_kind'], 'shared_instructions_sync_required')
                self.assertEqual(self.calls(job), [])

    def test_changed_auth_never_starts_server(self):
        self.config(change_auth_at='account/read',
                    change_auth_text=(self.other/'auth.json').read_text())
        result = self.run_cli(code=2)
        self.assertEqual(result['error_kind'], 'auth_profile_changed')
        self.assertFalse(any(call.get('method') in ('model/list', 'thread/start', 'turn/start')
                             for call in self.calls()))

    def test_source_auth_change_interrupts_the_running_turn(self):
        self.config(wait=True)
        process = subprocess.Popen(self.command(), env=self.env, text=True,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            self.await_turn()
            (self.home/'auth.json').write_text((self.other/'auth.json').read_text())
            out, err = process.communicate(timeout=30)
        finally:
            if process.poll() is None:
                process.kill();process.communicate(timeout=10)
        self.assertEqual(process.returncode, 2, out + err)
        result = json.loads([line for line in out.splitlines() if line.strip()][0])
        self.assertEqual(result['status'], 'interrupted')
        self.assertEqual(result['error_kind'], 'auth_profile_changed')

    def test_same_account_token_refresh_keeps_the_turn_running(self):
        done = self.root/'done'
        process = self.start(complete_on=str(done))
        self.refresh_auth('refreshed')
        self.await_calls(lambda: self.account_reads() == 2)
        time.sleep(.6)
        done.touch()
        result = self.finish(process, 0)
        self.assertEqual(result['status'], 'completed')
        self.assertIsNone(result['error_kind'])
        self.assertEqual(self.account_reads(), 2)

    def test_same_account_id_with_another_email_is_a_switch(self):
        other = self.auth_text('other@example.invalid', 'fixture-profile')
        process = self.start(wait=True)
        (self.home/'auth.json').write_text(other)
        result = self.finish(process, 2)
        self.assertEqual((result['status'], result['error_kind']), ('interrupted', 'auth_profile_changed'))

    def test_same_email_with_another_account_id_is_a_switch(self):
        other = self.auth_text('worker@example.invalid', 'other-profile')
        process = self.start(wait=True)
        (self.home/'auth.json').write_text(other)
        result = self.finish(process, 2)
        self.assertEqual((result['status'], result['error_kind']), ('interrupted', 'auth_profile_changed'))

    def test_server_exit_during_the_account_check_is_a_disconnect(self):
        process = self.start(wait=True, exit_at_read=2)
        started = time.monotonic()
        self.refresh_auth('refreshed')
        result = self.finish(process, 2)
        self.assertLess(time.monotonic()-started, 5)
        self.assertEqual((result['status'], result['error_kind']), (None, 'transport_disconnected'))

    def test_a_briefly_unreadable_auth_file_is_read_again(self):
        done = self.root/'done'
        process = self.start(complete_on=str(done))
        (self.home/'auth.json').write_text('{"tokens": {"id_to')
        time.sleep(1.5)
        self.refresh_auth('refreshed')
        self.await_calls(lambda: self.account_reads() == 2)
        done.touch()
        result = self.finish(process, 0)
        self.assertEqual((result['status'], result['error_kind']), ('completed', None))

    def test_an_auth_file_unreadable_past_the_grace_interrupts(self):
        process = self.start(wait=True)
        started = time.monotonic()
        (self.home/'auth.json').write_text('{"tokens": {"id_to')
        result = self.finish(process, 2)
        self.assertGreaterEqual(time.monotonic()-started, worker_module.AUTH_UNREADABLE_GRACE)
        self.assertEqual((result['status'], result['error_kind']), ('interrupted', 'auth_profile_changed'))

    def test_server_reporting_another_email_after_a_refresh_interrupts(self):
        process = self.start(wait=True, emails=['worker@example.invalid', 'other@example.invalid'])
        self.refresh_auth('refreshed')
        result = self.finish(process, 2)
        self.assertEqual((result['status'], result['error_kind']), ('interrupted', 'auth_profile_changed'))

    def test_the_interrupt_reason_holds_after_the_file_recovers(self):
        process = self.start(wait=True, interrupt_delay=2)
        (self.home/'auth.json').write_text('{"tokens": {"id_to')
        self.await_calls(lambda: any(m.get('method') == 'turn/interrupt' for m in self.calls()), 30)
        self.refresh_auth('recovered')
        result = self.finish(process, 2)
        self.assertEqual((result['status'], result['error_kind']), ('interrupted', 'auth_profile_changed'))
        self.assertEqual(self.account_reads(), 1)

    def test_the_interrupt_reason_holds_after_the_server_agrees_again(self):
        process = self.start(wait=True, interrupt_delay=2,
                             emails=['worker@example.invalid', 'other@example.invalid'])
        self.refresh_auth('first')
        self.await_calls(lambda: any(m.get('method') == 'turn/interrupt' for m in self.calls()))
        self.refresh_auth('second')
        result = self.finish(process, 2)
        self.assertEqual((result['status'], result['error_kind']), ('interrupted', 'auth_profile_changed'))
        self.assertEqual(self.account_reads(), 2)

    def test_no_account_read_after_a_stop_signal(self):
        process = self.start(wait=True, interrupt_delay=2)
        process.terminate()
        self.await_calls(lambda: any(m.get('method') == 'turn/interrupt' for m in self.calls()))
        self.refresh_auth('refreshed')
        result = self.finish(process, 2)
        self.assertEqual(result['status'], 'interrupted')
        self.assertNotEqual(result['error_kind'], 'auth_profile_changed')
        self.assertEqual(self.account_reads(), 1)

    def test_runtime_auth_link_switch_interrupts(self):
        temporary = self.root/'auth-tmp';temporary.mkdir()
        self.env['TMPDIR'] = str(temporary)
        self.config(wait=True)
        process = subprocess.Popen(self.command(), env=self.env, text=True,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            self.await_turn()
            auth = next(temporary.glob('codex-run-*/one/auth.json'))
            other = self.root/'other-auth.json';other.write_text((self.home/'auth.json').read_text())
            auth.unlink();auth.symlink_to(other)
            out, err = process.communicate(timeout=30)
        finally:
            if process.poll() is None:
                process.kill();process.communicate(timeout=10)
        self.assertEqual(process.returncode, 2, out + err)
        result = json.loads([line for line in out.splitlines() if line.strip()][0])
        self.assertEqual(result['status'], 'interrupted')
        self.assertEqual(result['error_kind'], 'auth_profile_changed')
        self.assertEqual(list(temporary.glob('codex-run-*')), [])

    def test_unknown_quota_is_not_permission(self):
        self.config(pct=None)
        result = self.run_cli(code=2)
        self.assertEqual(result['error_kind'], 'quota_unknown')
        self.assertFalse(any(m.get('method') == 'turn/start' for m in self.calls()))

    def test_quota_headroom_blocks_when_margin_does_not_fit(self):
        self.config(pct=70)
        result = self.run_cli(code=2, quota_margin_pct=40)
        self.assertEqual(result['error_kind'], 'quota_headroom_insufficient')
        self.assertFalse(any(m.get('method') == 'turn/start' for m in self.calls()))

    def test_reproduction_weekly_96_is_refused_before_thread(self):
        # 2026-12-10: Codex weekly use 96% (about 4% left) with the default margin 5.
        self.config(pct=96)
        result = self.run_cli(code=2)
        self.assertEqual(result['error_kind'], 'quota_headroom_insufficient')
        self.assertIsNone(result['thread_id'])
        methods = [m.get('method') for m in self.calls()]
        self.assertNotIn('thread/start', methods)
        self.assertNotIn('turn/start', methods)

    def test_failed_turn_with_exhausted_quota_reports_quota_exhausted_during_run(self):
        self.config(pct=50, pct_after_turn=100, completed_turn={'status': 'failed',
                    'error': {'message': 'usage limit'}})
        result = self.run_cli(code=2)
        self.assertEqual(result['status'], 'failed')
        self.assertEqual(result['error_kind'], 'quota_exhausted_during_run')
        self.assertEqual(result['thread_id'], 'thread')

    def test_failed_turn_below_the_limit_stays_turn_failed(self):
        self.config(pct=50, pct_after_turn=99, completed_turn={'status': 'failed',
                    'error': {'message': 'boom'}})
        result = self.run_cli(code=2)
        self.assertEqual(result['error_kind'], 'turn_failed: boom')

    def test_failed_turn_with_unreadable_quota_stays_turn_failed(self):
        self.config(pct=50, pct_after_turn=None, completed_turn={'status': 'failed',
                    'error': {'message': 'boom'}})
        result = self.run_cli(code=2)
        self.assertEqual(result['error_kind'], 'turn_failed: boom')

    def test_quota_check_is_one_function_over_normalized_windows(self):
        now = 1000
        window = lambda pct, reset=2000: {'minutes': 300, 'used_percent': pct, 'reset_at': reset}
        check = worker_module.quota_check
        self.assertIsNone(check([window(95)], 5, 1, now))
        self.assertEqual(check([window(96)], 5, 1, now), 'quota_headroom_insufficient')
        self.assertEqual(check([window(100)], 5, 1, now), 'quota_exhausted')
        self.assertEqual(check([], 5, 1, now), 'quota_unknown')
        self.assertEqual(check([window(None)], 5, 1, now), 'quota_unknown')
        self.assertEqual(check([window(10, reset=500)], 5, 1, now), 'quota_unknown')
        self.assertEqual(check([window(10), window(97)], 5, 1, now), 'quota_headroom_insufficient')

    def test_model_validation_rejections_leave_failed_job_before_thread(self):
        cases = (
            ('missing', {'model_pages':[[]]}, {}, 'model_not_available'),
            ('duplicate', {'model_pages':[[
                {'id':'a','model':'fixture-model','supportedReasoningEfforts':[]},
                {'id':'b','model':'fixture-model','supportedReasoningEfforts':[]}]]}, {}, 'model_not_unique'),
            ('malformed', {'model_pages':[[
                {'id':'a','model':'fixture-model','supportedReasoningEfforts':['high']}]]},
             {'effort':'high'}, 'model_list_invalid'),
            ('failure', {'reject':'model/list'}, {}, 'model_list_unavailable'))
        for job, config, fields, error in cases:
            with self.subTest(job=job):
                self.config(job, **config)
                result = self.run_cli(job, code=2, **fields)
                self.assertEqual(result['error_kind'], error)
                self.assertIsNone(result['thread_id'])
                self.assertIsNone(result['turn_id'])
                self.assertFalse(any(m.get('method') in ('thread/start','turn/start')
                                     for m in self.calls(job)))

    def sent_models(self, job):
        calls = self.calls(job)
        return [next(m['params']['model'] for m in calls if m.get('method') == method)
                for method in ('thread/start', 'turn/start')]

    def test_family_names_resolve_to_the_newest_listed_model(self):
        for family, resolved in (('sol','gpt-6-sol'), ('luna','gpt-6-luna'), ('astra','gpt-6-astra')):
            with self.subTest(family=family):
                self.config(family, model_pages=[CURRENT_LIST[:4], CURRENT_LIST[4:]])
                result = self.run_cli(family, model=family, effort='high')
                self.assertEqual(result['status'], 'completed')
                self.assertEqual(self.sent_models(family), [resolved, resolved])
                execution = result['execution']
                self.assertEqual(execution['requested']['model'], family)
                self.assertEqual(execution['model_resolution'],
                                 {'requested':family,'kind':'family','resolved':resolved,'source':'model/list'})
                # Nothing observed the model over RPC, so the resolution does not fill it in.
                self.assertIsNone(execution['effective']['model'])
                self.assertEqual(execution['evidence']['model'], 'unavailable')

    def test_family_without_one_newest_model_stops_before_thread(self):
        cases = (
            ('absent', [listed('gpt-6-luna', False), listed('gpt-5.5')], 'model_not_available'),
            ('hidden', [listed('gpt-7-sol', True), listed('gpt-6-luna')], 'model_not_available'),
            ('twice', [listed('gpt-6-sol'), listed('gpt-6-sol', False), listed('gpt-5.6-sol')],
             'model_not_unique'),
            ('zero', [listed('gpt-6-sol'), listed('gpt-6.0-sol'), listed('gpt-5.6-sol')],
             'model_not_unique'))
        for job, page, error in cases:
            with self.subTest(job=job):
                self.config(job, model_pages=[page])
                result = self.run_cli(job, code=2, model='sol')
                self.assertEqual(result['error_kind'], error)
                self.assertIsNone(result['thread_id'])
                self.assertFalse(any(m.get('method') in ('thread/start','turn/start')
                                     for m in self.calls(job)))
                self.assertEqual(result['execution']['model_resolution'],
                                 {'requested':'sol','kind':'family','resolved':None,'source':'unavailable'})

    def test_family_versions_compare_as_numbers_and_ignore_suffixed_names(self):
        self.config(model_pages=[[listed('gpt-5.9-sol'), listed('gpt-5.10-sol'),
                                  listed('gpt-6-sol-mini'), listed('gpt-6-solar'), listed('sol')]])
        result = self.run_cli(model='sol')
        self.assertEqual(result['status'], 'completed')
        self.assertEqual(self.sent_models('one'), ['gpt-5.10-sol', 'gpt-5.10-sol'])
        self.assertEqual(result['execution']['model_resolution']['resolved'], 'gpt-5.10-sol')

    def test_a_malformed_hidden_flag_invalidates_the_list_on_either_path(self):
        page = [listed('gpt-6-sol', False), listed('fixture-model'), listed('gpt-4-other', 'yes')]
        for job, model in (('family','sol'), ('exact','fixture-model')):
            with self.subTest(job=job):
                self.config(job, model_pages=[page])
                result = self.run_cli(job, code=2, model=model)
                self.assertEqual(result['error_kind'], 'model_list_invalid')
                self.assertFalse(any(m.get('method') == 'thread/start' for m in self.calls(job)))

    def test_a_non_object_list_result_is_invalid_on_either_path(self):
        for shape, result in (('null', None), ('array', [])):
            for job, model in (('family','sol'), ('exact','fixture-model')):
                with self.subTest(shape=shape, job=job):
                    self.config(job+shape, model_list_result=result)
                    outcome = self.run_cli(job+shape, code=2, model=model)
                    self.assertEqual(outcome['error_kind'], 'model_list_invalid')
                    self.assertFalse(any(m.get('method') == 'thread/start' for m in self.calls(job+shape)))

    def test_family_list_failures_use_the_exact_id_reasons(self):
        self.config('failure', reject='model/list')
        self.assertEqual(self.run_cli('failure', code=2, model='sol')['error_kind'],
                         'model_list_unavailable')
        self.config('malformed', model_pages=[[{'id':'x','model':'gpt-6-sol'}]])
        self.assertEqual(self.run_cli('malformed', code=2, model='sol')['error_kind'],
                         'model_list_invalid')

    def test_family_effort_is_checked_against_the_resolved_model(self):
        self.config(model_pages=[[listed('gpt-6-sol', efforts=('low',)),
                                  listed('gpt-5.6-sol', efforts=('low', 'high'))]])
        result = self.run_cli(code=2, model='sol', effort='high')
        self.assertEqual(result['error_kind'], 'unsupported_model_effort')
        self.assertFalse(any(m.get('method') in ('thread/start','turn/start') for m in self.calls()))
        # The family did resolve; it is the resolved model that lacks the effort.
        self.assertEqual(result['execution']['model_resolution']['resolved'], 'gpt-6-sol')

    def test_exact_ids_are_matched_as_before_and_recorded(self):
        for job, model in (('pinned','gpt-5.6-sol'), ('hidden','gpt-reserve')):
            with self.subTest(job=job):
                self.config(job, model_pages=[CURRENT_LIST])
                result = self.run_cli(job, model=model)
                self.assertEqual(result['status'], 'completed')
                self.assertEqual(self.sent_models(job), [model, model])
                self.assertEqual(result['execution']['model_resolution'],
                                 {'requested':model,'kind':'exact','resolved':model,'source':'model/list'})

    def test_failure_before_resolution_leaves_it_unresolved(self):
        self.config(email='someone@example.invalid')
        result = self.run_cli(code=2, model='sol')
        self.assertEqual(result['error_kind'], 'server_identity_mismatch')
        self.assertEqual(result['execution']['requested']['model'], 'sol')
        self.assertEqual(result['execution']['model_resolution'],
                         {'requested':'sol','kind':'family','resolved':None,'source':'unavailable'})

    def test_foreground_run_completes_without_a_ledger(self):
        self.config(usage={'inputTokens':12,'outputTokens':3},
                    thread_observed={'model':'thread-model','effort':'high'},
                    turn_observed={'model':'turn-model','effort':'low'})
        r = self.run_cli(effort='low')
        self.assertEqual(self.ledgers(), [])
        self.assertEqual(r['text'],'DONE')
        self.assertEqual(r['status'],'completed')
        self.assertEqual(r['usage'],{'inputTokens':12,'outputTokens':3})
        self.assertEqual(r['thread_id'],'thread')
        self.assertEqual(r['turn_id'],'turn')
        self.assertIsNone(r['error_kind'])
        execution = r['execution']
        self.assertEqual(execution['version'],1)
        self.assertEqual(execution['role'],'implement')
        self.assertEqual(execution['requested'],
                         {'executor':'codex','account':'test','model':'fixture-model','effort':'low'})
        # The turn observation wins over the thread observation, and each value names its source.
        self.assertEqual(execution['effective']['model'],'turn-model')
        self.assertEqual(execution['effective']['effort'],'low')
        self.assertEqual(execution['evidence']['model'],'turn/start:result.turn.model')
        self.assertEqual(execution['evidence']['effort'],'turn/start:result.turn.effort')
        self.assertEqual(execution['evidence']['executor'],'transport:codex-app-server')

    TIMESTAMP = r'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'

    @staticmethod
    def utc_now():
        # Seconds precision, truncated, matching the worker's own format.
        return datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

    def test_foreground_result_carries_the_start_and_end_of_the_run(self):
        # #1321: the consumption comment copies these into 開始= / 終了=, so a completed run
        # must carry both, in UTC, and within the time the caller spent waiting for it.
        self.config(usage={'inputTokens':12,'outputTokens':3})
        before = self.utc_now()
        r = self.run_cli()
        after = self.utc_now()
        self.assertEqual(r['status'],'completed')
        for key in ('started_at','ended_at'):
            self.assertRegex(r[key], self.TIMESTAMP, key)
        self.assertLessEqual(before, r['started_at'])
        self.assertLessEqual(r['started_at'], r['ended_at'])
        self.assertLessEqual(r['ended_at'], after)

    def test_end_is_not_before_the_start_when_the_clock_steps_back(self):
        # #1321 F1: the spec forbids started_at after ended_at. The wall clock can step back
        # (NTP) between the two readings, so the end must be held at the start.
        readings = iter(['2026-11-12T10:00:05Z', '2026-11-12T10:00:00Z'])
        original = worker_module.utc_timestamp
        worker_module.utc_timestamp = lambda: next(readings)
        out = io.StringIO()
        try:
            with contextlib.redirect_stdout(out), self.assertRaises(SystemExit) as stopped:
                worker_module.run(str(self.root/'missing-request.json'))
        finally:
            worker_module.utc_timestamp = original
        self.assertEqual(stopped.exception.code, 2)
        r = json.loads(out.getvalue().splitlines()[-1])
        self.assertEqual(r['started_at'], '2026-11-12T10:00:05Z')
        self.assertEqual(r['ended_at'], '2026-11-12T10:00:05Z')

    def develop(self, *args, code=0):
        p = subprocess.run([sys.executable,str(DEVELOP),*args],env=self.env,text=True,capture_output=True,timeout=60)
        self.assertEqual(p.returncode,code,p.stdout+p.stderr)
        return json.loads(p.stdout.splitlines()[-1])

    def test_request_built_by_the_adapter_runs_exactly_as_written(self):
        # #614: a version 2 profile has no model, so the adapter takes it from the tier map
        # (implement is 中位, which is sol on Codex) and the worker resolves that family.
        (self.home/'fixture.json').write_text(json.dumps({'model_pages':[CURRENT_LIST]}))
        roles = {role:{'executor':'codex','account':'personal','effort':'low'}
                 for role in worker_module.ROLES}
        profile = self.root/'profiles.json'
        profile.write_text(json.dumps({'version':2,'profiles':{'custom':{'roles':roles}}}))
        instructions = self.root/'input.txt';instructions.write_text('Do only this phase.')
        out = self.root/'request.json'
        built = self.develop('request','--phase','implement','--input',str(instructions),
                             '--cwd',str(self.cwd),'--profile','custom','--profile-file',str(profile),
                             '--account-home','personal='+str(self.home),'--out',str(out))
        self.assertEqual(built['codex_home'],str(self.home.resolve()))
        request = json.loads(out.read_text())
        self.assertEqual([request['role'],request['model'],request['effort'],request['codex_home']],
                         ['implement','sol','low',str(self.home.resolve())])
        p = subprocess.run([sys.executable,str(SCRIPT),'run','--request',str(out)],
                           env=self.env,text=True,capture_output=True,timeout=40)
        self.assertEqual(p.returncode,0,p.stdout+p.stderr)
        result = json.loads([s for s in p.stdout.splitlines() if s.strip()][-1])
        self.assertEqual(self.ledgers(),[])
        self.assertEqual(result['status'],'completed')
        self.assertEqual(result['text'],'DONE')
        self.assertEqual(result['execution']['role'],'implement')
        self.assertEqual(result['execution']['requested'],
                         {'executor':'codex','account':'personal','model':'sol','effort':'low'})
        self.assertEqual(result['execution']['model_resolution']['resolved'],'gpt-6-sol')
        # The fixture advertises no thread/turn observation, so the effective side stays
        # unobserved instead of being filled in from the request.
        self.assertIsNone(result['execution']['effective']['model'])

    def test_foreground_result_carries_the_running_account_not_the_requested_name(self):
        # The caller's mapping pointed the name 'test' at another account's CODEX_HOME.
        self.config(home=self.other, email='other@example.invalid')
        r = self.run_cli(codex_home=str(self.other))
        self.assertEqual(r['status'],'completed')
        self.assertEqual(r['execution']['requested']['account'],'test')
        self.assertEqual(r['execution']['effective']['account'],'other@example.invalid')
        self.assertEqual(r['execution']['evidence']['account'],'account/read:account.email')
        self.assertEqual(self.ledgers(), [])

    def test_foreground_rejects_a_state_directory_argument(self):
        for args in (['run','--request',str(self.request()),'--state-dir',str(self.root)],
                     ['--state-dir',str(self.root),'run','--request',str(self.request())]):
            p = subprocess.run([sys.executable,str(SCRIPT),*args],env=self.env,text=True,
                               capture_output=True,timeout=20)
            # argparse must refuse the arguments; nothing may run and no result may appear.
            self.assertEqual(p.returncode,2,p.stdout+p.stderr)
            self.assertEqual(p.stdout,'')
            self.assertIn('usage:',p.stderr)
        self.assertEqual(self.calls(), [])

    def test_failures_before_the_turn_keep_the_same_shape(self):
        for job, config, kind in (
                ('mismatch',{'email':'someone@example.invalid'},'server_identity_mismatch'),
                ('quota',{'pct':100},'quota_exhausted'),
                ('thread',{'reject':'thread/start','reject_code':-32001},'server_rejected_start_-32001'),
                ('turn',{'reject':'turn/start','reject_code':-32002},'server_rejected_start_-32002')):
            self.config(job,**config)
            r = self.run_cli(job,code=2)
            self.assertEqual(r['error_kind'],kind,job)
            self.assertEqual(set(r),{'text','status','usage','execution','thread_id','turn_id','error_kind',
                                     'started_at','ended_at','review_integrity'})
            for key in ('started_at','ended_at'):
                self.assertRegex(r[key], self.TIMESTAMP, (job,key))
            self.assertLessEqual(r['started_at'], r['ended_at'], job)
            self.assertIsNone(r['status'],job)
            self.assertIsNone(r['text'],job)
            self.assertIsNone(r['usage'],job)
            self.assertEqual(r['execution']['requested']['model'],'fixture-model')
            started = any(m.get('method')=='turn/start' for m in self.calls(job))
            # Only the rejected turn/start reaches the server; the other three stop earlier.
            self.assertEqual(started, job=='turn', job)
        self.assertEqual(self.ledgers(), [])

    def test_losing_the_caller_ends_the_command_and_the_server(self):
        self.config(wait=True)
        # The real launch path puts a shell wrapper between the caller and the command, so the
        # test reproduces it: this process -> go-between -> sh -c -> run.
        script = ' '.join(shlex.quote(part) for part in self.command())+' ; exit 0'
        source = ('import subprocess,sys,time\n'
                  'subprocess.Popen(["sh","-c",sys.argv[1]])\n'
                  'time.sleep(600)\n')
        between = subprocess.Popen([sys.executable,'-c',source,script],env=self.env,
                                   stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        try:
            self.await_turn()
            shell_pid = self.await_children(between.pid,'shell wrapper')
            run_pid = self.await_children(shell_pid,'foreground command')
            server_pid = self.await_children(run_pid,'app-server child')
            between.kill();between.wait(timeout=10)
            start = time.monotonic()
            # The spec allows 30 seconds from the loss to both processes being gone (MUST), and
            # the worker's own worst case (stop_budget) has to fit inside it.
            self.assertLess(self.stop_budget(),30)
            limit = 30
            while time.monotonic()-start < limit and (self.alive(run_pid) or self.alive(server_pid)):
                time.sleep(.1)
            self.assertFalse(self.alive(run_pid),'foreground command outlived its caller')
            self.assertFalse(self.alive(server_pid),'app-server outlived its caller')
        finally:
            if between.poll() is None:
                between.kill();between.wait(timeout=10)

    def stop_budget(self):
        # Everything that may pass between the caller's loss and both processes being gone:
        # failed lookups are tolerated for the window, the lookup that crosses it comes up to
        # one interval and one lookup timeout later, the main flow notices the flag, the
        # interrupt waits out the grace period and Rpc.close waits three times.
        w = worker_module
        return (w.LOOKUP_FAILURE_WINDOW+w.WATCH_INTERVAL+w.LOOKUP_TIMEOUT+w.STOP_SLACK
                +w.ForegroundRecorder.grace+3*w.CLOSE_WAIT)

    def test_the_stop_after_a_lost_caller_fits_the_30_seconds_of_the_spec(self):
        self.assertGreater(worker_module.LOOKUP_FAILURE_WINDOW,0)
        self.assertLess(self.stop_budget(),30)

    def watch(self, chain, answers, cost=0):
        # Runs the watcher against scripted lookups on a fake clock: every tick advances it by
        # one watch interval and every lookup by cost. Returns (stopped, ticks, clock).
        import threading,types
        stop = threading.Event()
        queue = list(answers)
        ticks = []
        clock = [0.0]
        def lookup(pid):
            ticks.append(pid)
            clock[0] += worker_module.WATCH_INTERVAL+cost
            if not queue:
                # The script ran out: end the watcher without counting it as a stop.
                stop.set()
                return chain
            return queue.pop(0)
        original,real_time = worker_module.ancestors,worker_module.time
        worker_module.ancestors = lookup
        worker_module.time = types.SimpleNamespace(monotonic=lambda: clock[0],sleep=lambda s: None)
        try:
            worker_module.watch_caller(stop,chain,0.0,interval=.001)
        finally:
            worker_module.ancestors,worker_module.time = original,real_time
        return stop.is_set() and len(ticks) <= len(answers), len(ticks), clock[0]

    def test_watch_caller_stops_when_the_chain_changes(self):
        self.assertEqual(self.watch([10,20],[[]])[:2],(True,1))
        self.assertEqual(self.watch([10,20],[[10,20],[11,20]])[:2],(True,2))

    def test_watch_caller_ignores_a_failed_lookup_that_agrees_with_the_baseline(self):
        stopped,ticks,_ = self.watch([10,20],[[10,-1],[10,-1],[10,20]])
        self.assertFalse(stopped)
        self.assertEqual(ticks,4)

    def test_watch_caller_stops_on_a_failed_lookup_that_disagrees(self):
        self.assertEqual(self.watch([10,20],[[10,-1],[11,-1]])[:2],(True,2))
        # Reading past the end of the baseline means the chain is not the one recorded.
        self.assertEqual(self.watch([10,20],[[10,20,30,-1]])[:2],(True,1))

    def test_watch_caller_stops_within_the_window_when_lookups_keep_failing(self):
        window = worker_module.LOOKUP_FAILURE_WINDOW
        latest = window+worker_module.WATCH_INTERVAL+worker_module.LOOKUP_TIMEOUT
        # Fast failures and failures that each use the whole lookup timeout both stop once
        # the window since the last good lookup has passed, and no later than one more tick.
        for cost in (0,worker_module.LOOKUP_TIMEOUT):
            with self.subTest(cost=cost):
                stopped,ticks,clock = self.watch([10,20],[[10,-1]]*100,cost=cost)
                self.assertTrue(stopped)
                self.assertGreaterEqual(clock,window)
                self.assertLess(clock,latest)

    def test_watch_caller_counts_the_window_from_the_last_good_lookup(self):
        # Each tick takes one interval on the fake clock and the window restarts where the good
        # lookup began, so n failures on either side stay inside it while 2n+1 ticks do not.
        ticks_per_window = worker_module.LOOKUP_FAILURE_WINDOW/worker_module.WATCH_INTERVAL
        n = int(ticks_per_window)-2
        self.assertGreater(n,0)
        self.assertGreater(2*n+1,ticks_per_window)
        stopped,_,_ = self.watch([10,20],[[10,-1]]*n+[[10,20]]+[[10,-1]]*n)
        self.assertFalse(stopped)

    def fake_ps(self, body):
        directory = self.root/'fake-ps';directory.mkdir(exist_ok=True)
        (directory/'ps').write_text('#!/bin/sh\n'+body+'\n');(directory/'ps').chmod(0o700)
        return str(directory)

    def lookup_with(self, directory):
        original = os.environ['PATH']
        os.environ['PATH'] = directory+os.pathsep+original
        try:
            start = time.monotonic()
            chain = worker_module.ancestors(4242)
            return chain, time.monotonic()-start
        finally:
            os.environ['PATH'] = original

    def test_ancestors_gives_up_on_a_ps_that_hangs(self):
        chain,took = self.lookup_with(self.fake_ps('sleep 30'))
        self.assertEqual(chain,[4242,-1])
        self.assertLess(took,worker_module.LOOKUP_TIMEOUT+1)

    def test_ancestors_bounds_the_whole_lookup_not_each_ps(self):
        # Every ps answers, slowly, with a parent that has a parent: 64 links at 0.6 s each
        # would take far longer than the lookup timeout.
        chain,took = self.lookup_with(self.fake_ps('sleep .6; echo $(($4+1))'))
        self.assertEqual(chain[-1],-1)
        self.assertGreater(len(chain),2)
        self.assertLess(took,worker_module.LOOKUP_TIMEOUT+1)

    def test_a_caller_that_cannot_be_read_at_start_ends_before_the_server(self):
        self.env['PATH'] = self.fake_ps('exit 1')+os.pathsep+self.env['PATH']
        r = self.run_cli(code=2)
        self.assertEqual(r['error_kind'],'caller_lookup_failed')
        self.assertIsNone(r['status'])
        self.assertEqual(self.calls(),[])

    def test_settled_ancestors_retries_a_failed_lookup(self):
        answers = iter([[10,-1],[10,-1],[10,20]])
        original,sleep = worker_module.ancestors,worker_module.time.sleep
        worker_module.ancestors = lambda pid: next(answers)
        worker_module.time.sleep = lambda s: None
        try:
            self.assertEqual(worker_module.settled_ancestors(5),[10,20])
        finally:
            worker_module.ancestors,worker_module.time.sleep = original,sleep

    def test_sigterm_interrupts_the_turn_and_leaves_no_server(self):
        self.config(wait=True)
        process = subprocess.Popen(self.command(),env=self.env,text=True,
                                   stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        try:
            self.await_turn()
            servers = [self.await_children(process.pid,'app-server child')]
            process.terminate()
            out,err = process.communicate(timeout=30)
        finally:
            if process.poll() is None:
                process.kill();process.communicate(timeout=10)
        self.assertTrue(any(m.get('method')=='turn/interrupt' for m in self.calls()),
                        'no interrupt reached the app-server')
        deadline = time.monotonic()+10
        while self.alive(servers[0]) and time.monotonic() < deadline:
            time.sleep(.05)
        self.assertFalse(self.alive(servers[0]),'app-server outlived the command')
        lines = [s for s in out.splitlines() if s.strip()]
        self.assertEqual(len(lines),1,out+err)
        self.assertEqual(json.loads(lines[0])['status'],'interrupted')
        self.assertEqual(self.ledgers(), [])

    def test_thread_start_accepts_a_twenty_second_response(self):
        self.config(thread_delay=20)
        result = self.run_cli()
        self.assertEqual(result['status'], 'completed')
        self.assertEqual(result['thread_id'], 'thread')
        self.assertEqual(result['turn_id'], 'turn')

    def test_thread_start_observes_stop_with_pending_notifications(self):
        rpc = worker_module.Rpc.__new__(worker_module.Rpc)
        rpc.tick = lambda: None
        rpc.next_id = 0
        rpc.send = lambda message: None
        rpc.budget = lambda: None
        rpc.poll_wait = None
        rpc.buffer = []
        notifications = iter([{'method': 'notice'}, {'id': 1, 'result': {}}])
        rpc.receive = lambda timeout: next(notifications)
        rpc.aborted = lambda: bool(rpc.buffer)
        with self.assertRaisesRegex(worker_module.Rejected, 'stop_requested'):
            rpc.request('thread/start', {})

    def test_thread_start_timeout_reaps_server_without_retry(self):
        self.config(no_response='thread/start')
        started = time.monotonic()
        result = self.run_cli(code=2, timeout=65)
        elapsed = time.monotonic() - started
        self.assertEqual(result['error_kind'], 'rpc_timeout')
        self.assertGreaterEqual(elapsed, worker_module.THREAD_START_TIMEOUT)
        self.assertFalse(self.alive(int((self.home/'server-pid').read_text())))
        self.assertEqual([m['method'] for m in self.calls()
                          if m.get('method') in ('thread/start', 'turn/start')], ['thread/start'])

    def test_sigterm_during_thread_start_reaps_server(self):
        self.config(no_response='thread/start')
        process = subprocess.Popen(self.command(), env=self.env, text=True,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(lambda: process.poll() is None and (process.kill(), process.communicate()))
        pid_file = self.home/'server-pid'
        self.await_calls(lambda: pid_file.exists() and pid_file.stat().st_size)
        started = time.monotonic()
        process.terminate()
        out, err = process.communicate(timeout=12)
        self.assertLess(time.monotonic() - started, 12)
        self.assertEqual(json.loads(out)['error_kind'], 'stop_requested', err)
        self.assertFalse(self.alive(int(pid_file.read_text())))
        self.assertFalse(any(m.get('method') == 'turn/start' for m in self.calls()))

    def test_a_stalled_send_still_stops_on_sigterm(self):
        # The server answers thread/start and then stops reading, so the next write fills the
        # pipe and never finishes. A write that cannot be given up on outlives every deadline.
        self.config(deafen_after='thread/start')
        process = subprocess.Popen(self.command(prompt='x'*(1<<20)),env=self.env,text=True,
                                   stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        try:
            limit = time.monotonic()+20
            while time.monotonic() < limit and not any(m.get('method')=='thread/start' for m in self.calls()):
                time.sleep(.05)
            self.assertTrue(any(m.get('method')=='thread/start' for m in self.calls()),
                            'thread/start never reached the app-server')
            servers = self.children(process.pid)
            self.assertEqual(len(servers),1,'expected one app-server child')
            time.sleep(1)
            start = time.monotonic()
            process.terminate()
            out,err = process.communicate(timeout=40)
            elapsed = time.monotonic()-start
        finally:
            if process.poll() is None:
                process.kill();process.communicate(timeout=10)
        self.assertLess(elapsed,20,'the command outlived the stop deadline')
        while self.alive(servers[0]) and time.monotonic()-start < 20:
            time.sleep(.05)
        self.assertFalse(self.alive(servers[0]),'app-server outlived the command')
        lines = [s for s in out.splitlines() if s.strip()]
        self.assertEqual(len(lines),1,out+err)
        self.assertEqual(json.loads(lines[0])['error_kind'],'stop_requested')
        self.assertEqual(self.ledgers(), [])

    def test_sigterm_interrupts_a_turn_that_has_said_nothing(self):
        # No item/started ever arrives, so nothing proves the turn is producing output. The
        # stop still has to reach the server as turn/interrupt.
        self.config(wait=True,quiet=True)
        process = subprocess.Popen(self.command(),env=self.env,text=True,
                                   stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        try:
            self.await_turn()
            servers = self.children(process.pid)
            self.assertEqual(len(servers),1,'expected one app-server child')
            process.terminate()
            out,err = process.communicate(timeout=30)
        finally:
            if process.poll() is None:
                process.kill();process.communicate(timeout=10)
        self.assertTrue(any(m.get('method')=='turn/interrupt' for m in self.calls()),
                        'no interrupt reached the app-server')
        deadline = time.monotonic()+10
        while self.alive(servers[0]) and time.monotonic() < deadline:
            time.sleep(.05)
        self.assertFalse(self.alive(servers[0]),'app-server outlived the command')
        lines = [s for s in out.splitlines() if s.strip()]
        self.assertEqual(len(lines),1,out+err)
        self.assertEqual(json.loads(lines[0])['status'],'interrupted')
        self.assertEqual(self.ledgers(), [])

    def test_request_accepts_the_legacy_account_and_model_pair(self):
        # The skill and the command both say either form may be used, so the older pair has to
        # produce the same request file, minus the per-role effort a profile would carry.
        instructions = self.root/'legacy-input.txt';instructions.write_text('Do only this phase.')
        out = self.root/'legacy-request.json'
        built = self.develop('request','--phase','implement','--input',str(instructions),
                             '--cwd',str(self.cwd),'--account','personal','--model','fixture-model',
                             '--account-home','personal='+str(self.home),'--out',str(out))
        self.assertEqual([built['account'],built['model'],built['effort'],built['role']],
                         ['personal','fixture-model',None,'implement'])
        request = json.loads(out.read_text())
        self.assertEqual([request['account'],request['model'],request['codex_home']],
                         ['personal','fixture-model',str(self.home.resolve())])
        self.assertNotIn('effort',request)

    def test_request_refuses_a_missing_half_or_doubled_explicit_execution_form(self):
        instructions = self.root/'form-input.txt';instructions.write_text('Do only this phase.')
        out = self.root/'form-request.json'
        base = ['request','--phase','implement','--input',str(instructions),'--cwd',str(self.cwd),
                '--account-home','personal='+str(self.home),'--out',str(out)]
        for extra in (['--account','personal'], ['--model','fixture-model'],
                      ['--profile','codex-standard','--account','personal','--model','fixture-model'],
                      ['--profile-file',str(self.root/'profiles.json')]):
            r = self.develop(*base,*extra,code=2)
            self.assertEqual(r['status'],'blocked',extra)
            self.assertFalse(out.exists(),extra)

    def test_request_refuses_an_account_the_table_does_not_map(self):
        instructions = self.root/'unmapped-input.txt';instructions.write_text('Do only this phase.')
        out = self.root/'unmapped-request.json'
        r = self.develop('request','--phase','implement','--input',str(instructions),
                         '--cwd',str(self.cwd),'--account','absent','--model','fixture-model',
                         '--account-home','personal='+str(self.home),'--out',str(out),code=2)
        self.assertEqual(r['status'],'blocked')
        self.assertFalse(out.exists())

if __name__=='__main__':unittest.main()
