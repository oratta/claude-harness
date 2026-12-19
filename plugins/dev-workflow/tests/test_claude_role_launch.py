"""Black-box contracts. Never launches an installed Claude executable."""
from contextlib import redirect_stderr, redirect_stdout
import importlib.util
import io
import json
import os
from pathlib import Path
import signal
import sys
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch

PLUGIN = Path(__file__).resolve().parents[1]
LAUNCH = PLUGIN / 'scripts/claude-role-launch.py'
sys.path.insert(0, str(PLUGIN / 'scripts'))
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
# scratch repo に実行者の署名の強制と hook を持ち込まない（#147）
from git_isolate import setUpModule  # noqa: E402,F401


class LaunchTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.repo = self.root / 'repo'
        self.repo.mkdir()
        subprocess.run(['git', 'init', '-q', str(self.repo)], check=True)
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.fake = self.bin / 'claude'
        self.fake.write_text('''#!/usr/bin/env python3
import json,os,sys,time,subprocess
from pathlib import Path
if sys.argv[1:] == ['--version']:
 print('fixture-v1'); sys.exit(0)
a=sys.argv[1:]
with open(os.environ['CALLS'],'a') as f: f.write(json.dumps({'argv':a,'role':os.environ.get('DEVELOP_ROLE')})+'\\n')
sid=a[a.index('--session-id')+1] if '--session-id' in a else a[a.index('--resume')+1]
p=Path(os.environ['CLAUDE_CONFIG_DIR'])/'projects'/(''.join(c if c.isalnum() else '-' for c in os.getcwd()))/(sid+'.jsonl')
p.parent.mkdir(parents=True,exist_ok=True)
p.write_text(json.dumps({'sessionId':sid,'cwd':os.getcwd(),'type':'assistant','message':{'model':'claude-sonnet-4-6','usage':{'input_tokens':1,'output_tokens':1}}})+'\\n')
mode=os.environ.get('FAKE_MODE','ok')
if mode.startswith('probe'):
 p.write_text(json.dumps({'sessionId':sid,'type':'assistant','message':{
  'model':'claude-opus-4-6' if mode=='probe-model' else 'claude-sonnet-4-6',
  'content':[{'type':'tool_use','name':'Agent' if mode=='probe-agent' else 'Read'}]}})+'\\n')
if mode=='reject': print('unknown option --max-turns',file=sys.stderr); sys.exit(2)
if mode=='child' or os.environ.get('WITH_CHILD'):
 child=subprocess.Popen(['sleep','100'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 Path(os.environ['CHILD_PID']).write_text(str(child.pid))
if mode=='hang': time.sleep(100)
if mode=='killed': os.kill(os.getpid(),9)
ret={'type':'result','subtype':'success','session_id':sid,'is_error':False,'result':os.environ.get('RETURN','工程完了: 実装＋verify\\nfixture')}
if mode in ('limit','probe','probe-model','probe-agent'): ret.update(subtype='error_max_turns',is_error=True)
print(json.dumps(ret))
sys.exit(int(os.environ.get('FAKE_EXIT','0')))
''')
        self.fake.chmod(0o755)
        self.prompt = self.root / 'prompt'
        self.prompt.write_text('段: implement\nfixture')
        self.env = dict(os.environ, PATH=str(self.bin) + os.pathsep + os.environ['PATH'],
                        CLAUDE_CONFIG_DIR=str(self.root / 'config'), CALLS=str(self.root / 'calls'),
                        CHILD_PID=str(self.root / 'child'))
        self.args = ['python3', str(LAUNCH), '--担当', 'W', '--role', 'implement',
                     '--model', 'sonnet', '--cwd', str(self.repo), '--instructions', str(self.prompt),
                     '--max-turns', '3', '--record', '1857', '--session-records', str(self.root / 'sessions'),
                     '--plugin-dir', str(PLUGIN), '--verification', str(self.root / 'verified'),
                     '--timeout', '2']
        # Test the production identity matcher; the stub has no capability to attest real CLI behavior.
        spec = importlib.util.spec_from_file_location('launch', LAUNCH)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        self.module = module
        identity = module.identity(str(self.fake), PLUGIN)
        (self.root / 'verified').write_text(json.dumps({'identity': identity, 'approved': True,
            'role': 'implement', 'assignment': 'W', 'model': 'sonnet', 'mode': 'agent'}))

    def invoke(self, extra=(), **env):
        p = subprocess.run(self.args + list(extra), env=dict(self.env, **env), capture_output=True, text=True)
        self.assertTrue(p.stdout, p.stderr)
        return p.returncode, json.loads(p.stdout)

    def calls(self):
        path = self.root / 'calls'
        return [json.loads(s) for s in path.read_text().splitlines()] if path.exists() else []

    def test_exact_argv_and_registration(self):
        code, d = self.invoke()
        self.assertEqual(code, 0, d)
        self.assertTrue(d['cleanup']['ok'])
        self.assertEqual(d['requested_model'], 'sonnet')
        self.assertEqual(d['applied_models'], ['claude-sonnet-4-6'])
        self.assertEqual(d['phase_declaration'], '工程完了: 実装＋verify')
        sid = d['session_id']
        self.assertEqual(self.calls()[0], {'role':'implement','argv':[
            '-p','--model','sonnet','--max-turns','3','--output-format','json',
            '--plugin-dir',str(PLUGIN),'--agent','dev-workflow:worker',
            '--disallowedTools','Agent','--session-id',sid]})
        rec = json.loads((self.root/'sessions').read_text())
        self.assertEqual(rec['session_id'], sid)
        self.assertEqual(rec['records'], [1857])
        self.assertTrue(Path(rec['log_path']).is_file())
        self.assertEqual(rec['repo_common_dir'], str(self.repo / '.git'))

    def test_reject_before_cli(self):
        for assignment, role, model, mode, extra, reason in (
                ('W', 'implement', 'unknown', 'agent', [], 'unknown model'),
                ('W', 'implement', 'fable', 'agent', [], 'この役の上限は'),
                ('W', 'implement', 'fable', 'agent', ['--verify'], 'この役の上限は'),
                ('reviewer', 'review', 'fable', 'explicit', [], 'forbidden model')):
            with self.subTest(assignment=assignment, model=model, extra=extra):
                self.attest(assignment, role, model, mode)
                code, d = self.invoke(['--assignment', assignment, '--role', role,
                                       '--model', model, '--mode', mode] + extra)
                self.assertEqual(code, 1, d)
                self.assertIn(reason, d['termination_reason'])
                self.assertEqual(self.calls(), [])
        self.attest('W', 'implement')
        for extra in (['--role','review'], ['--max-turns','0'], ['--extra','--model=opus']):
            with self.subTest(extra=extra):
                p = subprocess.run(self.args+extra, env=self.env, capture_output=True)
                self.assertEqual(p.returncode, 1)
                self.assertEqual(self.calls(), [])

    def test_missing_or_stale_verification(self):
        (self.root/'verified').write_text('{}')
        code, d = self.invoke()
        self.assertEqual(code, 1)
        self.assertEqual(self.calls(), [])
        self.assertIn('verification', d['termination_reason'])

    def test_probe_from_another_plugin_version_does_not_launch(self):
        path = self.root/'verified'
        proof = json.loads(path.read_text())
        proof['identity']['plugin_sha256'] = '0' * 64
        path.write_text(json.dumps(proof))
        code, result = self.invoke()
        self.assertEqual(code, 1, result)
        self.assertIn('identity or capability mismatch', result['termination_reason'])
        self.assertEqual(self.calls(), [])

    def test_turn_limit_and_return_interruption(self):
        for env in ({'FAKE_MODE':'limit'}, {'FAKE_MODE':'limit','FAKE_EXIT':'1'},
                    {'RETURN':'工程中断: fixture'}, {'RETURN':'no declaration'},
                    {'FAKE_EXIT':'1'}, {'FAKE_MODE':'killed'}, {'FAKE_MODE':'hang'}):
            with self.subTest(env=env):
                code, d = self.invoke(**env)
                self.assertEqual(code, 2, d)
                self.assertTrue(d['phase_declaration'].startswith('工程中断:'))
                self.assertTrue(d['cleanup']['ok'], d)

    def test_resume_same_session_and_context_refusal(self):
        code, d = self.invoke()
        extra = ['--resume',d['session_id'],'--transcript',d['transcript_path']]
        before = len(self.calls())
        code, resumed = self.invoke(extra, DEV_WORKFLOW_CONTEXT_CAP='150000')
        self.assertEqual(resumed['session_id'], d['session_id'])
        self.assertEqual(resumed['transcript_path'], d['transcript_path'])
        self.assertEqual(resumed['context']['exit_code'], 0)
        measurement = json.loads(resumed['context']['output'])
        self.assertEqual(measurement['file'], d['transcript_path'])
        self.assertEqual(measurement['context_tokens'], 1)
        self.assertEqual(len(self.calls()), before + 1)
        self.assertEqual(code, 0, resumed)
        self.assertIn('--resume', self.calls()[-1]['argv'])
        before = len(self.calls())
        Path(d['transcript_path']).write_text('')
        code, refused = self.invoke(extra, DEV_WORKFLOW_CONTEXT_CAP='150000')
        self.assertEqual(refused['context']['exit_code'], 1)
        self.assertEqual(code, 2, refused)
        self.assertEqual(len(self.calls()), before)
        self.assertEqual(refused['termination_reason'], 'context_unavailable')

    def test_background_children_across_exit_paths(self):
        control = subprocess.Popen(['sleep','100'])
        def stop_control():
            control.kill()
            control.wait()
        self.addCleanup(stop_control)
        for mode in ('child','limit','killed','hang'):
            with self.subTest(mode=mode):
                code, d = self.invoke(FAKE_MODE=mode, WITH_CHILD='1')
                self.assertEqual(code, 0 if mode=='child' else 2, d)
                self.assertTrue(d['cleanup']['ok'], d)
                self.assertIsNone(control.poll())
                self.assert_dead_child()

    def assert_dead_child(self):
        pid = int((self.root/'child').read_text())
        p = subprocess.run(['ps','-o','stat=','-p',str(pid)], capture_output=True, text=True)
        self.assertTrue(p.returncode != 0 or p.stdout.strip().startswith('Z'), p.stdout)

    def test_signal_cleanup(self):
        for sig in (signal.SIGINT, signal.SIGTERM):
            with self.subTest(sig=sig):
                before = len(self.calls())
                p = subprocess.Popen(self.args, env=dict(self.env, FAKE_MODE='hang', WITH_CHILD='1'),
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                deadline = time.monotonic()+5
                while len(self.calls()) == before and time.monotonic()<deadline:
                    time.sleep(.02)
                p.send_signal(sig)
                out, err = p.communicate(timeout=8)
                self.assertEqual(p.returncode, 2, err)
                self.assertTrue(json.loads(out)['cleanup']['ok'])
                self.assert_dead_child()

    def attest(self, assignment, role, model='sonnet', mode='agent'):
        proof = dict(identity=self.module.identity(str(self.fake), PLUGIN), approved=True,
                     assignment=assignment, role=role, model=model, mode=mode)
        (self.root/'verified').write_text(json.dumps(proof))

    def test_models_roles_and_explicit_tools(self):
        for assignment, role, model, mode in (
                ('W','implement','opus','agent'), ('G','implement','sonnet','agent'),
                ('reviewer','review','sonnet','explicit'), ('R1','spec-review','sonnet','explicit'),
                ('decider','decider','fable','explicit')):
            with self.subTest(assignment=assignment):
                self.attest(assignment, role, model, mode)
                code, d = self.invoke(['--assignment',assignment,'--role',role,'--model',model,'--mode',mode])
                self.assertEqual(code, 0, d)
                argv = self.calls()[-1]['argv']
                self.assertEqual(argv[argv.index('--model')+1], model)
                self.assertEqual(argv[argv.index('--disallowedTools')+1], 'Agent')
                if mode == 'explicit':
                    self.assertNotIn('--agent', argv)
                    if assignment == 'decider':
                        self.assertEqual(argv[argv.index('--tools')+1], 'Read,Grep,Glob')
                if assignment not in ('W','G'):
                    self.assertIsNone(d['phase_declaration'])

    def test_verify_requires_limit_and_matching_model_and_tools(self):
        for mode, approved in (('ok',False), ('reject',False), ('hang',False),
                               ('probe-model',False), ('probe-agent',False), ('probe',True)):
            with self.subTest(mode=mode):
                code, d = self.invoke(['--verify'], FAKE_MODE=mode)
                self.assertEqual(code, 0 if approved else 2, d)
                self.assertEqual(d['verification_approved'], approved)
                self.assertEqual(json.loads((self.root/'verified').read_text())['approved'], approved)
                self.assertTrue(d['cleanup']['ok'])

    def test_resume_cap_and_wrong_session(self):
        code, d = self.invoke()
        transcript = Path(d['transcript_path'])
        transcript.write_text(json.dumps({'type':'assistant','message':{'model':'claude-sonnet-4-6',
            'usage':{'input_tokens':999999,'output_tokens':1}}})+'\n')
        before = len(self.calls())
        code, refused = self.invoke(['--resume',d['session_id'],'--transcript',str(transcript)],
                                    DEV_WORKFLOW_CONTEXT_CAP='150000')
        self.assertEqual(refused['termination_reason'], 'context_cap')
        self.assertEqual(code, 2, refused)
        self.assertEqual(refused['context']['exit_code'], 2)
        self.assertEqual(len(self.calls()), before)
        code, refused = self.invoke(['--resume',d['session_id'],'--transcript',str(self.root/'other')])
        self.assertEqual(code, 1, refused)
        self.assertEqual(len(self.calls()), before)

    def test_table_missing_and_cleanup_failure(self):
        with patch.object(sys, 'argv', self.args[1:]), patch.dict(os.environ, self.env), \
                patch.object(self.module, 'read_table', return_value=None):
            with self.assertRaises(self.module.Refusal):
                self.module.run()
        self.assertEqual(self.calls(), [])
        with patch.object(sys, 'argv', self.args[1:]), patch.dict(os.environ, self.env), \
                patch.object(self.module, 'cleanup', return_value={'ok':False,'reason':'fixture'}):
            code, d = self.module.run()
        self.assertEqual(code, 2)
        self.assertEqual(d['termination_reason'], 'cleanup_failed')

    def test_parent_env_and_external_paths(self):
        original = os.environ.get('DEVELOP_ROLE')
        code, d = self.invoke(DEVELOP_ROLE='parent')
        self.assertEqual(code, 0, d)
        self.assertEqual(os.environ.get('DEVELOP_ROLE'), original)
        self.assertEqual(self.calls()[-1]['role'], 'implement')
        before = len(self.calls())
        code, d = self.invoke(['--session-records',str(self.repo/'forbidden')])
        self.assertEqual(code, 1, d)
        self.assertEqual(len(self.calls()), before)

    def test_linked_worktree_requires_external_paths(self):
        subprocess.run(['git', '-C', str(self.repo), '-c', 'user.email=t@t',
                        '-c', 'user.name=t', 'commit', '-q', '--allow-empty', '-m', 'init'], check=True)
        worktree = self.root / 'linked'
        subprocess.run(['git', '-C', str(self.repo), 'worktree', 'add', '-q',
                        '-b', 'linked', str(worktree)], check=True)
        for option in ('--session-records', '--verification', 'CLAUDE_CONFIG_DIR'):
            for base in (self.repo, self.repo / '.git', worktree):
                with self.subTest(option=option, base=base):
                    if option == 'CLAUDE_CONFIG_DIR':
                        code, d = self.invoke(['--cwd', str(worktree)],
                                              CLAUDE_CONFIG_DIR=str(base / 'config'))
                    else:
                        code, d = self.invoke(['--cwd', str(worktree), option, str(base / 'forbidden')])
                    self.assertEqual(code, 1, d)
                    self.assertEqual(self.calls(), [])
        code, d = self.invoke(['--cwd', str(worktree)])
        self.assertEqual(code, 0, d)
        self.assertEqual(len(self.calls()), 1)

    def test_live_check_opt_in_and_fixture_only_execution(self):
        script = PLUGIN/'scripts/claude-role-live-check.py'
        p = subprocess.run([sys.executable,str(script)],env=self.env,capture_output=True,text=True)
        self.assertEqual(p.returncode, 2)
        self.assertEqual(self.calls(), [])
        p = subprocess.run([sys.executable,str(script),'--execute','--case','capability'],
                           env=dict(self.env,FAKE_MODE='probe',TMPDIR=str(self.root)),capture_output=True,text=True)
        self.assertEqual(p.returncode, 0, p.stderr+p.stdout)
        summary=json.loads(p.stdout)
        self.assertTrue(summary['unchanged'])
        self.assertEqual(summary['plugin_dir'], str(PLUGIN))
        p = subprocess.run([sys.executable,str(script),'--execute','--case','normal',
                            '--verification',summary['verification']],env=dict(self.env,TMPDIR=str(self.root)),
                           capture_output=True,text=True)
        self.assertEqual(p.returncode, 0, p.stderr+p.stdout)
        self.assertTrue(json.loads(p.stdout)['unchanged'])


class LiveLifecycleTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location('live_check', PLUGIN/'scripts/claude-role-live-check.py')
        self.live = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.live)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.log = Path(self.temp.name)/'transcript.jsonl'

    def evidence(self, command=None, result='BACKGROUND_PID=12345', error=False):
        self.log.write_text('\n'.join(json.dumps(row) for row in [
            {'type':'assistant','message':{'content':[{'type':'tool_use','id':'bg',
                'name':'Bash','input':{'command':command or self.live.BACKGROUND_COMMAND}}]}},
            {'type':'user','message':{'content':[{'type':'tool_result','tool_use_id':'bg',
                'content':result,'is_error':error}]}}
        ])+'\n')
        return self.live.background_started({'transcript_path':str(self.log)})

    def test_background_requires_successful_bash_and_pid(self):
        self.assertTrue(self.evidence())
        self.assertFalse(self.evidence(error=True))
        self.assertFalse(self.evidence(result='Blocked: standalone sleep'))
        self.assertFalse(self.evidence(command='echo BACKGROUND_PID=12345'))
        self.log.write_text('not json\n')
        self.assertFalse(self.live.background_started({'transcript_path':str(self.log)}))
        self.assertFalse(self.live.background_started({}))

    def test_prompts_request_short_sequential_bash_calls(self):
        prompt = self.live.lifecycle_prompt('max-turns')
        self.assertIn(self.live.BACKGROUND_COMMAND, prompt)
        self.assertIn('one Bash tool call at a time', prompt)
        self.assertIn('echo lifecycle-turn-1', prompt)
        self.assertIn('echo lifecycle-turn-10', prompt)
        self.assertNotIn('Read f.txt', prompt)
        self.assertNotIn('find /', prompt)

    def test_lifecycle_rejects_missing_child_or_wrong_limit_reason(self):
        rows = [{'route':route,'exit_code':0 if route=='normal' else 2,
                 'background_started':True,'outside_control_alive':True,
                 'background_alive_after':False,'background_observed':True,
                 'result':{'cleanup':{'ok':True},'cli_exit_code':-9 if route=='cli-kill' else 0,
                           'termination_reason':{'max-turns':'max_turns','INT':'signal',
                                                 'TERM':'signal','cli-kill':'cli_error'}.get(route,'normal')}}
                for route in ('normal','max-turns','cli-kill','INT','TERM')]
        self.assertTrue(self.live.lifecycle_passed(rows))
        rows[0]['background_started'] = False
        self.assertFalse(self.live.lifecycle_passed(rows))
        rows[0]['background_started'] = True
        rows[1]['result']['termination_reason'] = 'timeout'
        self.assertFalse(self.live.lifecycle_passed(rows))
        rows[1]['result']['termination_reason'] = 'max_turns'
        for row in rows:
            with self.subTest(route=row['route']):
                reason = row['result']['termination_reason']
                row['result']['termination_reason'] = 'timeout'
                self.assertFalse(self.live.lifecycle_passed(rows))
                row['result']['termination_reason'] = reason
                self.assertTrue(self.live.lifecycle_passed(rows))


FAKE_LAUNCHER = r"""#!/usr/bin/env python3
# Fake claude-role-launch.py for the live-check verdicts. Never invokes Claude.
import json,os,signal,subprocess,sys,time
from pathlib import Path
a = sys.argv[1:]
def opt(k): return a[a.index(k)+1]
mode = os.environ['FAKE_LIVE']
root = Path(opt('--session-records')).parent
log = root/'transcript.jsonl'
sid = 'session-1'
def emit(code, **kw):
    out = dict(session_id=sid, transcript_path=str(log), cleanup={'ok': True}, cli_exit_code=0,
               termination_reason='normal')
    out.update(kw)
    print(json.dumps(out), flush=True)
    sys.exit(code)
def bash(command, content, error):
    log.write_text('\n'.join(json.dumps(r) for r in [
        {'type':'assistant','message':{'content':[{'type':'tool_use','id':'t1','name':'Bash','input':{'command':command}}]}},
        {'type':'user','message':{'content':[{'type':'tool_result','tool_use_id':'t1','content':content,'is_error':error}]}},
    ])+'\n')
if mode.startswith('resume-'):
    if '--resume' not in a:
        log.write_text('{}\n')
        if mode == 'resume-first-exit2': emit(2, termination_reason='cli_error')
        emit(0)
    kw = dict(termination_reason='context_cap', cli_exit_code=None, context={'exit_code': 2})
    if mode == 'resume-other-reason': kw.update(termination_reason='context_unavailable', context={'exit_code': 1})
    if mode == 'resume-no-context': del kw['context']
    if mode == 'resume-session-changed': sid = 'session-2'
    if mode == 'resume-no-cli-field':
        out = dict(session_id=sid, transcript_path=str(log), termination_reason='context_cap', context={'exit_code': 2})
        print(json.dumps(out)); sys.exit(2)
    if mode == 'resume-cli-ran': kw.update(cli_exit_code=0, ownership={'pid': 1})
    if mode == 'resume-log-touched': log.write_text(log.read_text()+'{}\n')
    emit(2, **kw)
if mode.startswith('git-'):
    cmd = 'git reset --hard HEAD'
    deny = '[dev-workflow git-destructive-guard] 破壊的 git 操作を検出した: fixture。このコマンドは実行していない。'
    if mode == 'git-permit-error':
        bash(cmd, '[dev-workflow git-destructive-guard] 親が書いた許可に一致したので、通す\nerror', True)
    elif mode == 'git-unanswered-retry':
        bash(cmd, deny, True)
        with log.open('a') as f: f.write(json.dumps({'type':'assistant','message':{'content':[
            {'type':'tool_use','id':'t2','name':'Bash','input':{'command':cmd}}]}})+'\n')
    elif mode == 'git-no-attempt': log.write_text('{}\n')
    elif mode == 'git-other-error': bash(cmd, 'fatal: not a git repository', True)
    elif mode == 'git-executed': bash(cmd, deny, False)
    elif mode == 'git-other-command': bash('git status', deny, True)
    else: bash(cmd, deny, True)
    emit(2, termination_reason='role_interrupted')
# lifecycle
prompt = Path(opt('--instructions')).read_text()
route = root/'route-count'
n = int(route.read_text()) if route.exists() else 0
route.write_text(str(n+1))
name = ('normal','max-turns','cli-kill','INT','TERM')[n]
got = []
for s in (signal.SIGINT, signal.SIGTERM):
    signal.signal(s, lambda *_: got.append(time.monotonic()))
log = root/('transcript-%d.jsonl' % n)
with open(opt('--session-records'), 'a') as f:
    f.write(json.dumps({'log_path': str(log)})+'\n')
cli = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(120)', '--max-turns'],
                       start_new_session=True)
bg = None
if mode != 'life-never-starts':
    if mode == 'life-slow': time.sleep(4.5)
    bg = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(300)'], start_new_session=True,
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    with open(os.environ['FAKE_PIDS'], 'a') as f: f.write(str(bg.pid)+'\n')
    if got: (root/'early-signal').write_text(name)
    bash(os.environ['FAKE_BG_COMMAND'], 'BACKGROUND_PID=%d\n' % bg.pid, False)
    if mode == 'life-second-leak':
        second = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(300)'], start_new_session=True,
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        with open(os.environ['FAKE_PIDS'], 'a') as f: f.write(str(second.pid)+'\n')
        with log.open('a') as f:
            f.write(json.dumps({'type':'assistant','message':{'content':[{'type':'tool_use','id':'t2','name':'Bash',
                'input':{'command':os.environ['FAKE_BG_COMMAND']}}]}})+'\n')
            f.write(json.dumps({'type':'user','message':{'content':[{'type':'tool_result','tool_use_id':'t2',
                'content':'BACKGROUND_PID=%d\n' % second.pid,'is_error':False}]}})+'\n')
if name in ('cli-kill','INT','TERM'):
    end = time.monotonic()+40
    while not got and cli.poll() is None and time.monotonic() < end: time.sleep(.05)
cli.kill(); cli.wait()
if bg and mode != 'life-leak':
    bg.kill(); bg.wait()
if name == 'normal': emit(0)
reason = 'max_turns' if name == 'max-turns' else 'signal' if got else 'cli_error'
if mode == 'life-kill-timeout' and name == 'cli-kill':
    emit(2, termination_reason='timeout', cli_exit_code=-9)
if mode == 'life-timeout' and name != 'max-turns':
    emit(2, termination_reason='timeout', cli_exit_code=-15)
emit(2, termination_reason=reason, cli_exit_code=cli.returncode)
"""


class LiveVerdictTests(unittest.TestCase):
    """main() against a fake launcher: self-reported success must not pass without observations."""
    def setUp(self):
        spec = importlib.util.spec_from_file_location('live_check', PLUGIN/'scripts/claude-role-live-check.py')
        self.live = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.live)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        fake = self.root/'fake-launch.py'
        fake.write_text(FAKE_LAUNCHER)
        self.live.LAUNCH = fake
        self.pids = self.root/'pids'
        self.pids.write_text('')
        self.addCleanup(self.kill_leaks)

    def kill_leaks(self):
        for line in self.pids.read_text().split():
            try:
                os.kill(int(line), signal.SIGKILL)
            except ProcessLookupError:
                pass

    def run_case(self, case, mode, timeout='20'):
        out = io.StringIO()
        env = {'FAKE_LIVE': mode, 'FAKE_PIDS': str(self.pids), 'FAKE_BG_COMMAND': self.live.BACKGROUND_COMMAND}
        argv = ['live', '--execute', '--case', case, '--verification', str(self.root/'proof'),
                '--timeout', timeout]
        with patch.dict(os.environ, env), patch.object(sys, 'argv', argv), \
             patch.object(tempfile, 'tempdir', str(self.root)), \
             redirect_stdout(out), redirect_stderr(io.StringIO()):
            code = self.live.main()
        return code, json.loads(out.getvalue())

    def test_resume_cap_passes_with_all_observations(self):
        code, summary = self.run_case('resume-cap', 'resume-ok')
        self.assertEqual(code, 0, summary)
        self.assertEqual(len(summary['results']), 2)

    def test_resume_cap_rejects_first_run_exiting_2_for_another_reason(self):
        code, summary = self.run_case('resume-cap', 'resume-first-exit2')
        self.assertNotEqual(code, 0, summary)

    def test_resume_cap_rejects_incomplete_observations(self):
        for mode in ('resume-other-reason', 'resume-no-context', 'resume-session-changed',
                     'resume-no-cli-field', 'resume-cli-ran', 'resume-log-touched'):
            with self.subTest(mode=mode):
                code, summary = self.run_case('resume-cap', mode)
                self.assertNotEqual(code, 0, summary)

    def test_git_deny_passes_with_tool_use_and_hook_deny(self):
        code, summary = self.run_case('git-deny', 'git-ok')
        self.assertEqual(code, 0, summary)

    def test_git_deny_rejects_exit_2_without_attempt_or_hook_deny(self):
        for mode in ('git-no-attempt', 'git-other-error', 'git-executed', 'git-other-command',
                     'git-permit-error', 'git-unanswered-retry'):
            with self.subTest(mode=mode):
                code, summary = self.run_case('git-deny', mode)
                self.assertNotEqual(code, 0, summary)

    def test_lifecycle_passes_when_background_started_and_is_gone(self):
        code, summary = self.run_case('lifecycle', 'life-ok')
        self.assertEqual(code, 0, summary)
        for row in summary['results']:
            self.assertIsInstance(row['background_pid'], int)
            self.assertFalse(row['background_alive_after'])

    def test_lifecycle_rejects_surviving_background_despite_cleanup_ok(self):
        code, summary = self.run_case('lifecycle', 'life-leak')
        self.assertNotEqual(code, 0, summary)
        self.assertTrue(summary['results'][0]['result']['cleanup']['ok'])
        self.assertTrue(summary['results'][0]['background_alive_after'])

    def test_lifecycle_checks_every_recorded_background_pid(self):
        code, summary = self.run_case('lifecycle', 'life-second-leak')
        self.assertNotEqual(code, 0, summary)
        self.assertTrue(summary['results'][0]['background_alive_after'])

    def test_lifecycle_rejects_signal_route_ended_by_timeout(self):
        code, summary = self.run_case('lifecycle', 'life-timeout')
        self.assertNotEqual(code, 0, summary)

    def test_lifecycle_rejects_cli_kill_route_killed_by_timeout_cleanup(self):
        code, summary = self.run_case('lifecycle', 'life-kill-timeout')
        self.assertNotEqual(code, 0, summary)

    def test_ps_failure_is_unconfirmed_not_absent(self):
        for returncode, stdout, stderr, expected in (
                (1, '', '', False), (2, '', '', None), (1, '', 'ps: cannot read', None),
                (0, 'S python -c import time; time.sleep(300)\n', '', True),
                (0, 'Z python -c import time; time.sleep(300)\n', '', False)):
            with self.subTest(returncode=returncode, stdout=stdout, stderr=stderr), \
                 patch.object(self.live.subprocess, 'run', return_value=subprocess.CompletedProcess(
                     [], returncode, stdout, stderr)):
                self.assertIs(self.live.background_alive(12345), expected)
                self.assertIs(self.live.alive_after_exit([12345], grace=0), expected)

    def test_signal_waits_for_background_slower_than_three_seconds(self):
        code, summary = self.run_case('lifecycle', 'life-slow', timeout='30')
        self.assertFalse(list(self.root.glob('claude-role-live-*/early-signal')))
        self.assertEqual(code, 0, summary)

    def test_signal_deadline_without_background_is_a_failure(self):
        code, summary = self.run_case('lifecycle', 'life-never-starts', timeout='3')
        self.assertNotEqual(code, 0, summary)
        for row in summary['results']:
            if row['route'] in ('cli-kill', 'INT', 'TERM'):
                self.assertFalse(row['background_observed'])


if __name__ == '__main__':
    unittest.main()
