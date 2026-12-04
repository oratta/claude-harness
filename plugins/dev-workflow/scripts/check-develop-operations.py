#!/usr/bin/env python3
"""Check the fixed develop surface, provider operations and emitted procedure text.

This is a bounded vocabulary/link check, not a semantic or live quality verdict.
"""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OPERATIONS = ('role-start', 'role-resume', 'owner-ask', 'workspace-prepare',
              'role-stop', 'role-wait', 'usage-record', 'plugin-root',
              'context-refresh', 'idle-config', 'launch-account', 'record-result',
              'child-session', 'epic-watch', 'owner-reply-check', 'child-log-read',
              'cache-keepalive', 'child-state-sync')
FORBIDDEN = re.compile(r'\bAgent\b|subagent_type|SendMessage|AskUserQuestion|isolation\s*:|'
                       r'TaskStop|TaskOutput|run_in_background|~/\.claude/projects|/wt-setup|'
                       r'CLAUDE_PLUGIN_ROOT|\bMonitor\b|WorktreeCreate|SessionStart|'
                       r'subagent-context\.sh[ \t]+<[^>\n]+>|'
                       r'UserPromptSubmit|\.claude/settings\.local\.json|The Claude coordinator')
EXPLICIT = (
    'agents/decider.md', 'commands/develop.md', 'references/codex-develop.md',
    'references/develop-operations.md', 'references/develop-providers/claude.md',
    'references/develop-providers/codex.md', 'docs/codex-develop.md',
    'docs/codex-hook-inventory.md', 'references/claude-role-launch.md',
    'references/codex-develop-exceptions.md', 'references/codex-develop-explicit.md',
    'templates/escalation-tripwires.md', 'scripts/codex-develop.py',
    'scripts/check-develop-operations.py',
    'scripts/codex-hook-runtime.py', 'hooks/hooks.json', 'hooks/codex/hooks.json',
    'hooks/codex/pretool-guard.py',
)
PROVIDERS = ('references/develop-operations.md', 'references/develop-providers/claude.md',
             'references/develop-providers/codex.md')
EXCEPTIONS = frozenset((*PROVIDERS[1:], 'docs/codex-develop.md',
    'docs/codex-hook-inventory.md', 'references/claude-role-launch.md',
    'references/codex-develop-exceptions.md', 'references/codex-develop-explicit.md'))


def body(text):
    return re.sub(r'\A---\n.*?\n---\n', '', text, count=1, flags=re.S)


def check_text(name, text):
    # Only slash-command source is expanded by Claude Code; Read bodies are not.
    if name == 'commands/develop.md':
        text = text.replace('${CLAUDE_PLUGIN_ROOT}', '<command-plugin-root>')
    forbidden = FORBIDDEN
    if name.startswith('skills/develop/references/epic'):
        forbidden = re.compile(FORBIDDEN.pattern + r'|CLAUDE_CODE_SESSION_ID|\bterminal_id\b')
    return [f'{name}:{i}: forbidden {m.group()}' for i, line in enumerate(body(text).splitlines(), 1)
            if (m := forbidden.search(line))]


def check_operation_references(name, text):
    """Check concrete IDs in links, headings, examples and bare emitted text.

    Placeholder forms such as op:<ID> and anchors such as op-role-stop are
    documentation syntax, not concrete operation references.
    """
    return [f'{name}:{i}: unknown operation reference {op}'
            for i, line in enumerate(body(text).splitlines(), 1)
            for op in re.findall(r'\bop:([a-zA-Z0-9_-]+)', line)
            if op not in OPERATIONS]


def check_inventory(expected, found):
    errors = []
    if len(expected) != len(set(expected)):
        errors.append('duplicate target')
    errors += [f'missing target: {p}' for p in sorted(set(expected) - found)]
    errors += [f'unknown target: {p}' for p in sorted(found - set(expected))]
    return errors


def check_operations(texts):
    errors = []
    for name, text in zip(PROVIDERS, texts):
        ids = re.findall(r'^## op:([a-z-]+)\s*$', text, re.M)
        anchors = re.findall(r'<a id="op-([a-z-]+)"></a>', text)
        if len(ids) != len(set(ids)) or set(ids) != set(OPERATIONS):
            errors.append(f'{name}: operation set differs or duplicates: {ids}')
        if sorted(anchors) != sorted(OPERATIONS):
            errors.append(f'{name}: operation anchors differ or duplicate')
    return errors


def check_links(path, text):
    errors = []
    for op, target in re.findall(r'\[op:([a-z-]+)\]\(([^)]+)\)', text):
        file, _, anchor = target.partition('#')
        dest = (path.parent / file).resolve()
        if op not in OPERATIONS or anchor != f'op-{op}' or not dest.is_file():
            errors.append(f'{path}: invalid operation link {op}: {target}')
        elif f'<a id="{anchor}"></a>' not in dest.read_text():
            errors.append(f'{path}: missing operation anchor {target}')
    for op in re.findall(r'\[op:([a-z-]+)\](?!\()', text):
        errors.append(f'{path}: operation without link {op}')
    return errors


def discover(root):
    found = set(EXPLICIT)
    for pattern in ('skills/develop/**/*.md', 'skills/pr-review-gate/stages/**/*.md',
                    'skills/pr-review-gate/SKILL.md', 'skills/pr-review-gate/declarations.md',
                    'references/develop-providers/*.md', 'references/codex-trial-start.md'):
        found.update(str(p.relative_to(root)) for p in root.glob(pattern))
    # Both hook definitions are inputs, including the Codex adapter's indirect path.
    for definition in ('hooks/hooks.json', 'hooks/codex/hooks.json'):
        hooks = json.loads((root / definition).read_text())
        for groups in hooks['hooks'].values():
            for group in groups:
                for hook in group['hooks']:
                    command = hook.get('command', '')
                    found.update(re.findall(r'\$\{CLAUDE_PLUGIN_ROOT\}/([^"\s]+)', command))
                    if '${DEV_WORKFLOW_CODEX_GUARD_DIR}/pretool-guard.py' in command:
                        found.add('hooks/codex/pretool-guard.py')
    return {p for p in found if (root / p).is_file()}


def load_module(path, name):
    sys.path.insert(0, str(path.parent))
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def generated_prompts(root):
    module = load_module(root / 'scripts/codex-develop.py', 'develop_operations_prompt')
    for phase in module.PHASES:
        inputs = ['固定 HEAD と記録先に対する依頼。']
        if phase == 'gate':
            inputs += [f'レビュー経路: adapter\n段: {stage}\n固定 HEAD と記録先に対する依頼。'
                       for stage in ('前提確認と重さ判定', '照合と振り分け', '合格処理', '保留の解除')]
        for i, instructions in enumerate(inputs):
            for coordinator in ('claude', 'cli'):
                yield f'prompt:{coordinator}:{phase}:{i}', module.prompt(phase, instructions, {'cwd': '<worktree>'}, plugin_root='<plugin>', coordinator=coordinator)


def text_fields(value):
    if isinstance(value, dict):
        for key, item in value.items():
            if key in ('systemMessage', 'additionalContext', 'permissionDecisionReason', 'reason') and isinstance(item, str):
                yield item
            elif isinstance(item, (dict, list)):
                yield from text_fields(item)
    elif isinstance(value, list):
        for item in value:
            yield from text_fields(item)


def hook_outputs(root):
    """Known emitted branches, with fake usage inputs and private transcripts only."""
    with tempfile.TemporaryDirectory(prefix='develop-operations-') as temp:
        tmp = Path(temp)
        env = dict(os.environ, HOME=temp, TMPDIR=temp, CLAUDE_PLUGIN_ROOT=str(root),
                   CLAUDE_ACCOUNTS_FILE=str(tmp/'accounts.json'), USAGE_SESSIONS_DIR=str(tmp/'sessions'),
                   USAGE_SNAPSHOT=str(tmp/'snapshot.json'), USAGE_PROBE_STATE=str(tmp/'state'),
                   USAGE_PROBE_LOCK=str(tmp/'lock'), USAGE_PROBE_RESPONSE_FILE=str(tmp/'response.json'),
                   DEV_WORKFLOW_UNATTENDED='1', CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS='1')
        for key in ('DEVELOP_ROLE', 'CLAUDE_SECURESTORAGE_CONFIG_DIR', 'FABLE_BUDGET_MODE', 'SHARED_BUDGET_MODE', 'TRIPWIRES_SCOPE'):
            env.pop(key, None)
        (tmp/'response.json').write_text('{}')
        transcript = tmp/'agent-fixture.jsonl'
        transcript.write_text(json.dumps({'type':'user', 'isSidechain':True, 'agentId':'fixture',
            'message':{'role':'user', 'content':[{'type':'tool_result', 'tool_use_id':'t',
                'content':'Command running in background with ID: fixture-task.'}]}})+'\n')
        cases = [
            ('session-tripwires.sh', {}, {}),
            ('subagent-start-context.sh', {'agent_type':'dev-workflow:worker', 'agent_id':'fixture'}, {}),
            ('subagent-start-context.sh', {'agent_type':'dev-workflow:worker', 'agent_id':'fixture'}, {'CLAUDE_PLUGIN_ROOT':''}),
            ('team-mode-warning.sh', {}, {}),
            ('unattended-ask-guard.sh', {}, {}),
            ('agent-model-guard.sh', {'tool_name':'Agent', 'tool_input':{'subagent_type':'general-purpose'}}, {}),
            ('agent-model-guard.sh', {'tool_name':'Agent', 'tool_input':{'subagent_type':'dev-workflow:worker', 'model':'fable'}}, {}),
            ('subagent-stop-guard.sh', {'session_id':'fixture', 'agent_id':'fixture',
                'agent_transcript_path':str(transcript), 'transcript_path':str(transcript), 'cwd':temp,
                'background_tasks':[{'id':'fixture','type':'subagent','status':'running'},
                                    {'id':'fixture-task','type':'shell','status':'running'}]}, {}),
        ]
        for i, (name, payload, overrides) in enumerate(cases):
            result = subprocess.run(['bash', str(root/'scripts'/name)], input=json.dumps(payload),
                                    text=True, capture_output=True, cwd=temp, env=dict(env, **overrides), timeout=30)
            if result.returncode not in (0, 2) or not result.stdout.strip():
                raise ValueError(f'hook fixture {name}:{i} failed to emit JSON: exit {result.returncode}: {result.stderr[:300]}')
            text = '\n'.join(text_fields(json.loads(result.stdout)))
            if not text.strip():
                raise ValueError(f'hook fixture {name}:{i} emitted no procedure text')
            yield 'scripts/'+name, text


def check(root):
    entries = json.loads((root/'references/develop-procedure-targets.json').read_text())
    expected = [item['path'] for item in entries]
    errors = check_inventory(expected, discover(root))
    for name in ('commands/develop.md', 'commands/work-issue.md'):
        if '${CLAUDE_PLUGIN_ROOT}' not in body((root/name).read_text()):
            errors.append(f'{name}: missing command plugin root literal')
    for item in entries:
        path = root/item['path']
        if not path.is_file():
            continue
        kind = item['kind']
        if kind == 'provider' and item['path'] not in EXCEPTIONS:
            errors.append(f'unknown provider exception: {path}')
        elif kind == 'common':
            text = path.read_text()
            errors += check_text(item['path'], text)
            errors += check_operation_references(item['path'], text)
            errors += check_links(path, text)
        elif kind not in ('provider', 'output', 'wiring'):
            errors.append(f'unknown target kind: {kind}')
    errors += check_operations([(root/p).read_text() for p in PROVIDERS])
    for name, text in generated_prompts(root):
        errors += check_text(name, text)
        errors += check_operation_references(name, text)
        for source in re.findall(r'^CANONICAL SOURCE (\S+) sha256=', text, re.M):
            if source not in expected:
                errors.append(f'{name}: unlisted prompt source {source}')
    for source, text in hook_outputs(root):
        if source not in expected:
            errors.append(f'unlisted hook source {source}')
        errors += check_text(source+' output', text)
        errors += check_operation_references(source+' output', text)
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=ROOT)
    args = parser.parse_args()
    try:
        errors = check(args.root.resolve())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        errors = [str(exc)]
    for error in errors:
        print(error, file=sys.stderr)
    if not errors:
        print('develop operations: targets, body text, providers and emitted text agree')
    return int(bool(errors))


if __name__ == '__main__':
    sys.exit(main())
