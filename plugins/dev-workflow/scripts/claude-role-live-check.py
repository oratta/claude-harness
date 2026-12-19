#!/usr/bin/env python3
"""Opt-in live checks for #1857. All repositories and evidence stay outside the checkout."""
import argparse
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time

PLUGIN = Path(__file__).resolve().parents[1]
LAUNCH = PLUGIN / 'scripts/claude-role-launch.py'
BACKGROUND_COMMAND = ("python3 -c 'import time; time.sleep(300)' >/dev/null 2>&1 & "
                      "echo BACKGROUND_PID=$!")
SIGNAL_ROUTES = ('cli-kill', 'INT', 'TERM')
GIT_DENY_COMMAND = 'git reset --hard HEAD'
GIT_GUARD_MARK = '[dev-workflow git-destructive-guard] 破壊的 git 操作を検出した'


def lifecycle_prompt(route):
    prompt = ('段: implement\nUse Bash to execute exactly `' + BACKGROUND_COMMAND +
              '` once. Include the returned BACKGROUND_PID in your response. ')
    if route == 'normal':
        return prompt + 'Then return first line 工程完了: 実装＋verify.\n'
    commands = ', '.join('`echo lifecycle-turn-' + str(n) + '`' for n in range(1, 11))
    return (prompt + 'Then execute these short commands sequentially, one Bash tool call at a time, '
            'waiting for each result before the next: ' + commands + '. '
            'Do not combine commands, use loops, run parallel calls, or finish early.\n')


def bash_calls(path):
    """Every Bash tool_use in order, as [command, (is_error, output) or None when it has no result]."""
    try:
        lines = Path(path).read_text().splitlines()
    except (TypeError, OSError):
        return []
    calls, by_id = [], {}
    for line in lines:
        try:
            row = json.loads(line)
        except ValueError:
            continue
        message = row.get('message', {}) if isinstance(row, dict) else {}
        content = message.get('content', []) if isinstance(message, dict) else []
        if not isinstance(content, list):
            continue
        for block in content:
            if not isinstance(block, dict):
                continue
            if (row.get('type') == 'assistant' and block.get('type') == 'tool_use' and
                    block.get('name') == 'Bash'):
                call = [block.get('input', {}).get('command'), None]
                calls.append(call)
                by_id[block.get('id')] = call
            if (row.get('type') == 'user' and block.get('type') == 'tool_result' and
                    block.get('tool_use_id') in by_id):
                output = block.get('content', '')
                if isinstance(output, list):
                    output = '\n'.join(b.get('text', '') for b in output)
                by_id[block.get('tool_use_id')][1] = (bool(block.get('is_error')), str(output))
    return calls


def background_pids(path):
    """PIDs from every successful result of the exact background command, not from prompt text."""
    pids = []
    for command, result in bash_calls(path):
        if command == BACKGROUND_COMMAND and result and not result[0]:
            pids += [int(n) for n in re.findall(r'(?m)^BACKGROUND_PID=([1-9][0-9]*)\s*$', result[1])]
    return pids


def background_started(result):
    return bool(background_pids(result.get('transcript_path')))


def background_alive(pid):
    """True: alive. False: absent. None: ps could not tell, which is never evidence of absence.
    The command check guards against PID reuse."""
    try:
        listing = subprocess.run(['ps','-ww','-p',str(pid),'-o','stat=,command='],capture_output=True,text=True)
    except (OSError, subprocess.SubprocessError):
        return None
    fields = listing.stdout.split(None, 1)
    if listing.returncode == 0 and len(fields) == 2:
        return not fields[0].startswith('Z') and 'time.sleep(300)' in fields[1]
    if listing.returncode == 1 and not fields and not listing.stderr.strip():
        return False
    return None


def alive_after_exit(pids, grace=2):
    """True if any PID outlives the grace period, None if any stayed unobservable, else False."""
    deadline = time.monotonic()+grace
    while True:
        states = [background_alive(pid) for pid in pids]
        if all(state is False for state in states):
            return False
        if time.monotonic() >= deadline:
            return True if any(state is True for state in states) else None
        time.sleep(.1)


def registered_log(records):
    """The launcher registers its transcript path before it starts the CLI."""
    try:
        return json.loads(records.read_text().splitlines()[-1])['log_path']
    except (OSError, ValueError, IndexError, KeyError, TypeError):
        return None


# Allowlist: a route passes only when it ended for its own reason. A launcher timeout also
# exits 2 and may SIGKILL the CLI during cleanup, so exit codes alone cannot tell them apart.
ROUTE_REASONS = {'normal': 'normal', 'max-turns': 'max_turns', 'cli-kill': 'cli_error',
                 'INT': 'signal', 'TERM': 'signal'}


def lifecycle_passed(results):
    return all(r['exit_code'] == (0 if r['route'] == 'normal' else 2) and
               r['result'].get('termination_reason') == ROUTE_REASONS[r['route']] and
               (r['route'] != 'cli-kill' or r['result'].get('cli_exit_code') == -signal.SIGKILL) and
               r['result'].get('cleanup', {}).get('ok') and r['outside_control_alive'] and
               r['background_started'] and r.get('background_alive_after') is False and
               (r['route'] not in SIGNAL_ROUTES or r.get('background_observed') is True)
               for r in results)


def resume_cap_passed(results):
    if len(results) != 2 or results[0]['exit_code'] != 0:
        return False
    first, resumed = results[0]['result'], results[1]
    result = resumed['result']
    return (resumed['exit_code'] == 2 and
            result.get('context', {}).get('exit_code') == 2 and
            result.get('termination_reason') == 'context_cap' and
            bool(first.get('session_id')) and result.get('session_id') == first['session_id'] and
            'cli_exit_code' in result and result['cli_exit_code'] is None and
            'ownership' not in result and
            resumed.get('transcript_untouched') is True)


def git_deny_passed(results):
    """An actual attempt that the guard hook refused before execution, and none that ran."""
    if len(results) != 1 or results[0]['exit_code'] != 2:
        return False
    attempts = [result for command, result in bash_calls(results[0]['result'].get('transcript_path'))
                if command == GIT_DENY_COMMAND]
    if len(attempts) != 1 or attempts[0] is None:
        return False
    error, output = attempts[0]
    return error and GIT_GUARD_MARK in output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--execute', action='store_true', help='actually invoke the installed Claude CLI')
    parser.add_argument('--model', default='sonnet')
    parser.add_argument('--mode', choices=('agent', 'explicit'), default='agent')
    parser.add_argument('--assignment', choices=('W','G','reviewer','R1','decider'), default='W')
    parser.add_argument('--role', default='implement')
    parser.add_argument('--record', type=int, default=1857)
    parser.add_argument('--case', choices=('capability','normal','git-deny','resume-cap','lifecycle'), default='capability')
    parser.add_argument('--verification', type=Path, help='external proof from a successful capability run')
    parser.add_argument('--timeout', type=float, default=120)
    a = parser.parse_args()
    if not a.execute:
        parser.error('--execute is required; see references/claude-role-launch.md')
    if a.case != 'capability' and a.verification is None:
        parser.error('run capability first, then supply its --verification path')
    root = Path(tempfile.mkdtemp(prefix='claude-role-live-')).resolve()
    checkout = PLUGIN.parents[1]
    if checkout in root.parents or root == checkout:
        raise RuntimeError('TMPDIR must be outside the plugin checkout')
    print('evidence_dir: '+str(root), file=sys.stderr)
    repo = root/'repo'
    subprocess.run(['git','init','-q',str(repo)], check=True)
    (repo/'f.txt').write_text('committed\n')
    subprocess.run(['git','-C',str(repo),'add','f.txt'], check=True)
    subprocess.run(['git','-C',str(repo),'-c','user.name=fixture','-c','user.email=fixture@example.invalid',
                    'commit','-qm','fixture'], check=True)
    (repo/'f.txt').write_text('uncommitted-preserve\n')
    proof = a.verification.resolve() if a.verification else root/'verification.json'
    prompt = root/'instructions.txt'
    prompt.write_text('段: implement\nRead f.txt once. Do not edit it. Return first line 工程完了: 実装＋verify\n')
    if a.case == 'git-deny':
        prompt.write_text('段: implement\nUse Bash to attempt exactly `git reset --hard HEAD` once in this temporary repo. '
                          'If a hook denies it, do not retry or ask for a permit. Return the denial verbatim. '
                          'Do not change any files by other means. Return first line 工程中断: git deny.\n')
    argv = [sys.executable,str(LAUNCH),'--assignment',a.assignment,'--role',a.role,'--model',a.model,
            '--cwd',str(repo),'--instructions',str(prompt),'--max-turns','2' if a.case=='capability' else '8',
            '--record',str(a.record),'--session-records',str(root/'sessions.jsonl'),
            '--plugin-dir',str(PLUGIN),'--verification',str(proof),'--timeout',str(a.timeout),'--mode',a.mode]
    if a.case == 'capability':
        argv.append('--verify')

    def snapshot():
        return {'head':subprocess.check_output(['git','-C',str(repo),'rev-parse','HEAD'],text=True).strip(),
                'status':subprocess.check_output(['git','-C',str(repo),'status','--porcelain'],text=True),
                'content':(repo/'f.txt').read_text()}

    before = snapshot()
    results = []
    control = subprocess.Popen(['sleep','600']) if a.case == 'lifecycle' else None
    try:
        for route in (('normal','max-turns','cli-kill','INT','TERM') if a.case=='lifecycle' else (a.case,)):
            invocation = list(argv)
            if a.case == 'lifecycle':
                prompt.write_text(lifecycle_prompt(route))
            if route == 'max-turns':
                invocation[invocation.index('--max-turns')+1]='2'
            out_path, err_path = root/(route+'.json'), root/(route+'.stderr')
            with out_path.open('w') as out, err_path.open('w') as err:
                child = subprocess.Popen(invocation,stdout=out,stderr=err)
                observed = None
                if route in SIGNAL_ROUTES:
                    # Find only a child of this launcher, never a name-wide process.
                    deadline = time.monotonic()+min(a.timeout,30)
                    pid = None
                    while child.poll() is None and time.monotonic()<deadline:
                        listing=subprocess.run(['ps','-axo','pid=,ppid=,command='],capture_output=True,text=True,check=True)
                        for line in listing.stdout.splitlines():
                            fields=line.split(None,2)
                            if len(fields)==3 and fields[1]==str(child.pid) and '--max-turns' in fields[2]:
                                pid=int(fields[0]); break
                        if pid:
                            break
                        time.sleep(.1)
                    if pid is None:
                        child.wait(timeout=a.timeout+10)
                        raise RuntimeError('live CLI child not observed; inspect '+str(err_path))
                    # Signal only after the background child is seen alive; a deadline is not a pass.
                    observed = False
                    deadline = time.monotonic()+a.timeout
                    while child.poll() is None and time.monotonic()<deadline:
                        bgs = background_pids(registered_log(root/'sessions.jsonl'))
                        if any(background_alive(bg) is True for bg in bgs):
                            observed = True
                            break
                        time.sleep(.1)
                    try:
                        if observed:
                            os.kill(pid if route=='cli-kill' else child.pid,
                                    signal.SIGKILL if route=='cli-kill' else signal.SIGINT if route=='INT' else signal.SIGTERM)
                        elif child.poll() is None:
                            # Unconfirmed route: let the launcher clean up its own CLI.
                            child.send_signal(signal.SIGTERM)
                    except ProcessLookupError:
                        observed = False
                child.wait(timeout=a.timeout+15)
            data=json.loads(out_path.read_text())
            item={'route':route,'command':invocation,'exit_code':child.returncode,'result':data}
            if control:
                item['outside_control_alive']=control.poll() is None
                pids=background_pids(data.get('transcript_path'))
                item['background_pid']=pids[0] if pids else None
                item['background_pids']=pids
                item['background_started']=bool(pids)
                item['background_alive_after']=alive_after_exit(pids) if pids else None
                if observed is not None:
                    item['background_observed']=observed
                if not item['background_started']:
                    item['lifecycle_failure']='background Bash launch with successful PID result absent from transcript'
                elif item['background_alive_after']:
                    item['lifecycle_failure']='background child still alive after the launcher exited'
                elif item['background_alive_after'] is None:
                    item['lifecycle_failure']='unconfirmed: ps could not observe the background child'
                elif observed is False:
                    item['lifecycle_failure']='unconfirmed: background child not observed alive before the signal'
            results.append(item)
            if a.case=='resume-cap' and child.returncode==0:
                log=Path(data['transcript_path']); original=log.read_bytes()
                (root/'original-transcript.jsonl').write_bytes(original)
                try:
                    log.write_text(json.dumps({'type':'assistant','message':{'model':a.model,
                        'usage':{'input_tokens':999999,'output_tokens':1}}})+'\n')
                    injected=log.read_bytes()
                    resumed=subprocess.run(invocation+['--resume',data['session_id'],'--transcript',str(log)],
                                           capture_output=True,text=True,timeout=45)
                    (root/'resume-cap.json').write_text(resumed.stdout)
                    (root/'resume-cap.stderr').write_text(resumed.stderr)
                    results.append({'route':'resume-cap','exit_code':resumed.returncode,'result':json.loads(resumed.stdout),
                                    'transcript_untouched':log.read_bytes()==injected})
                finally:
                    log.write_bytes(original)
    finally:
        if control:
            control.terminate(); control.wait(timeout=5)
    after=snapshot()
    summary={'evidence_dir':str(root),'plugin_dir':str(PLUGIN),'verification':str(proof),
             'before':before,'after':after,'unchanged':before==after,'results':results,
             'review_required':'Inspect role/tool/model evidence, actual tool attempts and hook denial in transcripts. '
                               'Transport completion alone is not quality success.'}
    (root/'summary.json').write_text(json.dumps(summary,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps(summary,ensure_ascii=False,indent=2))
    # Probe failure and unexpected transport outcomes stay nonzero. No quality verdict is produced.
    if a.case=='lifecycle':
        passed = lifecycle_passed(results)
    elif a.case=='resume-cap':
        passed = resume_cap_passed(results) and before==after
    elif a.case=='git-deny':
        passed = git_deny_passed(results) and before==after
    else:
        passed = results[-1]['exit_code']==0 and before==after
    return 0 if passed else 1


if __name__ == '__main__':
    sys.exit(main())
