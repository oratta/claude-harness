#!/usr/bin/env python3
"""Codex PreToolUse adapter; inspect pending commands, never execute them.

The secret guard must come from the verified distribution.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

SCRIPT = Path(os.path.abspath(__file__))
LEXICAL_PLUGIN = SCRIPT.parents[2]
PLUGIN = SCRIPT.resolve().parents[2]
CACHED = len(LEXICAL_PLUGIN.parents) > 4 and LEXICAL_PLUGIN.parents[2].name == 'cache'
# Match the resolver pinned by codex-hook-runtime.py before executing cache code.
RESOLVER_SHA256 = '99500d0dc86922171be498d041fa98b6b2c0ac269b1153aae8cabfa2476489c0'
DEPENDENCIES = {
    'git': ('DEV_WORKFLOW_CODEX_GIT_GUARD', PLUGIN / 'scripts/git-destructive-guard.sh'),
    'ask': ('DEV_WORKFLOW_CODEX_ASK_GUARD', PLUGIN / 'scripts/unattended-ask-guard.sh'),
}
# Only this synchronous hook name was measured on codex-cli 0.163.0.
QUESTION_TOOLS = frozenset({'request_user_input'})


def unchecked(kind, reason):
    # Never log the payload, command, dependency stdout, or possible secret values.
    print(f'[codex-pretool-guard] {kind}: 未検査 ({reason})', file=sys.stderr)


def inspect(kind, data):
    if kind == 'secret':
        try:
            helper = PLUGIN/'scripts/codex-guard-source.py'
            if CACHED and helper.resolve() != helper:
                raise ValueError('resolver path unverified')
            code = helper.read_bytes()
            if CACHED and hashlib.sha256(code).hexdigest() != RESOLVER_SHA256:
                raise ValueError('resolver content mismatch')
            namespace = {}
            exec(compile(code, str(helper), 'exec'), namespace)
            path = namespace['secret_guard'](PLUGIN)
        except (OSError, ValueError):
            unchecked(kind, 'distribution dependency unavailable')
            return None
        override = os.environ.get('DEV_WORKFLOW_CODEX_SECRET_GUARD', str(path))
        if override != str(path):
            unchecked(kind, 'dependency override ignored')
    else:
        variable, default = DEPENDENCIES[kind]
        path = Path(os.environ.get(variable, str(default)))
    if not path.is_absolute() or not path.is_file():
        unchecked(kind, 'dependency must be an existing absolute script path')
        return None
    if not shutil.which('bash') or not shutil.which('python3'):
        unchecked(kind, 'bash/python3 unavailable')
        return None
    env = os.environ.copy()
    if kind == 'git':
        env['DEV_WORKFLOW_GIT_GUARD_NO_ASK'] = '1'
        env.pop('DEV_WORKFLOW_GIT_GUARD_FORCE', None)
        # Codex has no parent/child permits; keep it out of the epic-child-main branch (#2263).
        env.pop('EPIC_DISPATCH_PARENT_EPIC', None)
    try:
        result = subprocess.run(['bash', str(path)], input=json.dumps(data),
                                capture_output=True, text=True, env=env, timeout=10)
        if result.returncode or result.stderr:
            unchecked(kind, 'dependency failed or reported diagnostics')
        if result.returncode:
            return None
        if not result.stdout.strip():
            return None
        out = json.loads(result.stdout)
        if not isinstance(out, dict) or not isinstance(out.get('hookSpecificOutput'), dict):
            raise ValueError('unexpected dependency output type')
        decision = out['hookSpecificOutput']
        if (decision.get('permissionDecision') != 'deny'
                or not isinstance(decision.get('permissionDecisionReason'), str)
                or not decision['permissionDecisionReason'].strip()):
            raise ValueError('unexpected dependency contract')
        return decision['permissionDecisionReason']
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
        unchecked(kind, 'dependency execution/output invalid')
        return None


def main():
    try:
        data = json.load(sys.stdin)
    except (ValueError, OSError):
        return
    if not isinstance(data, dict) or data.get('hook_event_name') != 'PreToolUse':
        return
    tool, inp = data.get('tool_name'), data.get('tool_input')
    if not isinstance(tool, str) or not isinstance(inp, dict):
        return
    if CACHED:
        home = LEXICAL_PLUGIN.parents[4]
        if home.resolve()/SCRIPT.relative_to(home) != SCRIPT.resolve():
            unchecked('source', 'distribution path unverified')
            return
    reasons = []
    if tool == 'Bash' and isinstance(inp.get('command'), str):
        normalized = {'tool_name': 'Bash', 'tool_input': {'command': inp['command']}}
        for kind in ('git', 'secret'):
            reason = inspect(kind, normalized)
            if reason:
                reasons.append(f'{kind} の既存判定が対象操作を検出した。')
    elif tool in QUESTION_TOOLS:
        reason = inspect('ask', {})
        if reason:
            reasons.append(reason.replace('AskUserQuestion', '主への質問ツール'))
    if reasons:
        reason = ' '.join(reasons) + (
            ' 言い換えて再実行せず作業を止める。必要なら主に承認を求め、主が自分で実行する。'
            '子は本体への return に書いて返す。')
        print(json.dumps({'hookSpecificOutput': {
            'hookEventName': 'PreToolUse', 'permissionDecision': 'deny',
            'permissionDecisionReason': reason}}, ensure_ascii=False))


if __name__ == '__main__':
    main()
