#!/usr/bin/env bats

setup() {
  unset DEVELOP_ROLE
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  export PLUGIN_DIR
}

@test "operations: command root wiring is required and only the exact literal is exempt" {
  run python3 -B - <<'PY'
import importlib.util, os, shutil, tempfile
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
s = importlib.util.spec_from_file_location('check', root/'scripts/check-develop-operations.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
literal = '${CLAUDE_PLUGIN_ROOT}'
for name in ('commands/develop.md', 'commands/work-issue.md'):
    assert literal in m.body((root/name).read_text()), name
with tempfile.TemporaryDirectory() as tmp:
    copy = Path(tmp)/'plugin'; shutil.copytree(root, copy)
    for name in ('commands/develop.md', 'commands/work-issue.md'):
        path = copy/name; original = path.read_text()
        path.write_text(original.replace(literal, '<missing>'))
        errors = m.check(copy)
        assert any(name in e and 'missing command plugin root' in e for e in errors), errors
        path.write_text(original)
assert not m.check_text('commands/develop.md', literal)
for token in ('Agent', 'CLAUDE_PLUGIN_ROOT', '${CLAUDE_PLUGIN_ROOT:-}', '${CLAUDE_PLUGIN_ROOT:+x}'):
    assert m.check_text('commands/develop.md', literal + '\n' + token), token
assert m.check_text('skills/develop/references/entry.md', literal)
with tempfile.TemporaryDirectory() as tmp:
    copy = Path(tmp)/'plugin'; shutil.copytree(root, copy)
    path = copy/'commands/develop.md'; path.write_text(path.read_text() + '\nAgent\n')
    assert any('commands/develop.md' in e and 'forbidden Agent' in e for e in m.check(copy))
PY
  [ "$status" -eq 0 ]
}

@test "operations: shared Codex trial start is required and checked" {
  run python3 -B - <<'PY'
import importlib.util, os, shutil, tempfile
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
spec = importlib.util.spec_from_file_location('check', root/'scripts/check-develop-operations.py')
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)
name = 'references/codex-trial-start.md'
with tempfile.TemporaryDirectory() as tmp:
    copy = Path(tmp)/'plugin'
    shutil.copytree(root, copy)
    start = copy/name
    start.write_text(start.read_text() + '\nAskUserQuestion\n')
    assert any(name in error and 'forbidden AskUserQuestion' in error for error in checker.check(copy))
    start.unlink()
    assert 'missing target: ' + name in checker.check(copy)
PY
  [ "$status" -eq 0 ]
}

@test "operations: shared text rejects direct named context measurement" {
  run python3 -B - <<'PY'
import importlib.util, os
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
s = importlib.util.spec_from_file_location('check', root/'scripts/check-develop-operations.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
for name in ('名前', 'W の名前', 'agent-name', 'name'):
    assert m.check_text('fixture', f'再開前に `scripts/subagent-context.sh <{name}>` で測る。'), name
assert not m.check_text('fixture', '容量取得には subagent-context.sh を使う。')
# Provider mappings remain exempt from the shared-body vocabulary restriction.
for name in m.PROVIDERS[1:]:
    assert name in m.EXCEPTIONS
PY
  [ "$status" -eq 0 ]
}

@test "operations: Read entry receives caller arguments without substitution placeholders" {
  run python3 -B - <<'PY'
import os
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
for folder in ('skills/develop', 'references/develop-providers'):
    for path in (root/folder).rglob('*.md'):
        assert '$ARGUMENTS' not in path.read_text(), str(path)
assert '呼び出し元（command または Codex のスキル入口）が渡した引数' in (root/'skills/develop/references/entry.md').read_text()
PY
  [ "$status" -eq 0 ]
}

@test "operations: decoded hook commands discover every registered target" {
  run python3 -B - <<'PY'
import importlib.util, json, os, shutil, subprocess, tempfile
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
s = importlib.util.spec_from_file_location('check', root/'scripts/check-develop-operations.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
commands = [h['command'] for groups in json.loads((root/'hooks/hooks.json').read_text())['hooks'].values() for group in groups for h in group['hooks']]
registered = {c.split('${CLAUDE_PLUGIN_ROOT}/')[1].split('"')[0] for c in commands}
assert len(registered) == 16
assert registered <= m.discover(root)
with tempfile.TemporaryDirectory() as tmp:
    copy = Path(tmp)/'plugin'; shutil.copytree(root, copy)
    # Indirect Codex registration must be discovered, not supplied by EXPLICIT.
    m.EXPLICIT = tuple(p for p in m.EXPLICIT if p != 'hooks/codex/pretool-guard.py')
    assert 'hooks/codex/pretool-guard.py' in m.discover(copy)
    hooks = copy/'hooks/hooks.json'; data = json.loads(hooks.read_text())
    data['hooks']['Stop'][0]['hooks'].append({'type':'command', 'command':'"${CLAUDE_PLUGIN_ROOT}/scripts/unlisted-fixture.sh"'})
    hooks.write_text(json.dumps(data)); (copy/'scripts/unlisted-fixture.sh').write_text('exit 0\n')
    result = subprocess.run(['python3', '-B', str(root/'scripts/check-develop-operations.py'), '--root', str(copy)], capture_output=True, text=True)
    assert result.returncode != 0, result.stdout
    assert 'unknown target: scripts/unlisted-fixture.sh' in result.stderr, result.stderr
PY
  [ "$status" -eq 0 ]
}

@test "operations: eight hook fixtures extract nonempty text and reject missing text" {
  run python3 -B - <<'PY'
import importlib.util, os, shutil, tempfile
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
s = importlib.util.spec_from_file_location('check', root/'scripts/check-develop-operations.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
outputs = list(m.hook_outputs(root))
assert len(outputs) == 8
assert all(text.strip() for _, text in outputs), outputs
assert len([name for name, _ in outputs if name.endswith('agent-model-guard.sh')]) == 2
with tempfile.TemporaryDirectory() as tmp:
    copy = Path(tmp)/'plugin'; shutil.copytree(root, copy)
    for output in ('{}', ''):
        (copy/'scripts/session-tripwires.sh').write_text("printf '%s' '" + output + "'\n")
        try:
            list(m.hook_outputs(copy))
        except ValueError:
            pass
        else:
            raise AssertionError('missing hook text accepted: ' + repr(output))
PY
  [ "$status" -eq 0 ]
}

@test "operations: real CLI accepts baseline and rejects separate file mutations" {
  run python3 -B - <<'PY'
import os, shutil, subprocess, tempfile
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
with tempfile.TemporaryDirectory() as tmp:
    copy = Path(tmp)/'plugin'; shutil.copytree(root, copy)
    def check():
        return subprocess.run(['python3', '-B', str(root/'scripts/check-develop-operations.py'), '--root', str(copy)], capture_output=True, text=True)
    result = check(); assert result.returncode == 0, result.stderr
    body = copy/'skills/develop/references/entry.md'; original = body.read_text()
    body.write_text(original + '\nAgent(subagent_type: dev-workflow:worker)\n')
    result = check(); assert result.returncode != 0 and 'forbidden Agent' in result.stderr, result.stderr
    body.write_text(original)
    body.write_text(original + '\n再開前に scripts/subagent-context.sh <W の名前> で測る。\n')
    result = check(); assert result.returncode != 0 and 'forbidden subagent-context.sh' in result.stderr, result.stderr
    body.write_text(original)
    hook = copy/'scripts/session-tripwires.sh'; hook_original = hook.read_text()
    assert 'op:context-refresh' in hook_original
    hook.write_text(hook_original.replace('op:context-refresh', 'scripts/subagent-context.sh <名前>'))
    result = check(); assert result.returncode != 0 and 'scripts/session-tripwires.sh output' in result.stderr and 'forbidden subagent-context.sh' in result.stderr, result.stderr
    hook.write_text(hook_original)
    provider = copy/'references/develop-providers/codex.md'
    provider.write_text(provider.read_text().replace('## op:role-start', '## removed').replace('<a id="op-role-start"></a>', ''))
    result = check(); assert result.returncode != 0 and 'operation set differs' in result.stderr and 'operation anchors differ' in result.stderr, result.stderr
PY
  [ "$status" -eq 0 ]
}

@test "operations: normal text accepts wiring only outside the body" {
  run python3 -B - <<'PY'
import importlib.util, os
from pathlib import Path
p = Path(os.environ['PLUGIN_DIR']) / 'scripts/check-develop-operations.py'
s = importlib.util.spec_from_file_location('check', p); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
assert not m.check_text('fixture', '---\nallowed-tools: Agent\n---\n条件を保って [op:role-start](ledger.md#op-role-start) を実行する。')
PY
  [ "$status" -eq 0 ]
}

@test "operations: registered references and documentation examples remain valid" {
  run python3 -B - <<'PY'
import importlib.util, os
from pathlib import Path
s = importlib.util.spec_from_file_location('check', Path(os.environ['PLUGIN_DIR'])/'scripts/check-develop-operations.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
text = '''[op:role-stop](ledger.md#op-role-stop)
## op:role-stop
<a id="op-role-stop"></a>
例: `op:role-stop`、`op:<ID>`、`op:...`、anchor `op-x`。
'''
assert not m.check_operation_references('fixture', text)
assert m.check_operation_references('fixture', 'op:role-stpo を実行する。')
assert m.check_operation_references('fixture', '[op:role-stpo](ledger.md#op-role-stpo)')
PY
  [ "$status" -eq 0 ]
}

@test "operations: real CLI rejects unregistered bare references in body prompts and hook output" {
  run python3 -B - <<'PY'
import os, shutil, subprocess, tempfile
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
with tempfile.TemporaryDirectory() as tmp:
    copy = Path(tmp)/'plugin'; shutil.copytree(root, copy)
    mutations = (
        ('skills/develop/references/entry.md', None, '\nop:role-stpo を実行する。\n', 'skills/develop/references/entry.md'),
        ('scripts/codex-develop.py', 'Codex delegated develop phase:', 'op:role-stpo Codex delegated develop phase:', 'prompt:'),
        ('scripts/subagent-stop-guard.sh', 'op:role-stop（', 'op:role-stpo（', 'scripts/subagent-stop-guard.sh output'),
    )
    for name, before, after, source in mutations:
        path = copy/name; original = path.read_text()
        if before is not None:
            assert before in original, name
        path.write_text(original + after if before is None else original.replace(before, after, 1))
        result = subprocess.run(['python3', '-B', str(root/'scripts/check-develop-operations.py'), '--root', str(copy)], capture_output=True, text=True)
        assert result.returncode != 0, (name, result.stdout)
        assert source in result.stderr and 'unknown operation reference role-stpo' in result.stderr, result.stderr
        path.write_text(original)
PY
  [ "$status" -eq 0 ]
}

@test "operations: Claude mapping retains concrete tool settings and event contracts" {
  local provider="$PLUGIN_DIR/references/develop-providers/claude.md"
  local token
  for token in 'Agent ツール' 'SendMessage' 'AskUserQuestion' 'isolation: "worktree"' \
    'isolation: "remote" は禁止' 'WorktreeCreate / SessionStart' '/wt-setup' \
    'TaskStop' 'run_in_background' 'Monitor' 'CLAUDE_PLUGIN_ROOT' \
    'UserPromptSubmit' 'SubagentStart' 'dev-workflow:worker' 'dev-workflow:gate-runner' \
    'dev-workflow:reviewer' 'dev-workflow:decider' 'general-purpose' \
    '[消費記録 アカウント=claude:<登録名>]'; do
    grep -qF -- "$token" "$provider" || { echo "missing Claude contract: $token"; return 1; }
  done
  # The idle-config instructions moved up one directory from develop/references.
  grep -qF 'この対応ファイルのあるディレクトリから `../..`' "$provider"
  [ -f "$(dirname "$provider")/../../scripts/develop-idle-compaction.py" ]
}

@test "operations: channel and nested question exceptions disable only the interactive question UI" {
  run python3 -B - <<'PY'
import os, re
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
for name in ('SKILL.md', 'references/channel.md', 'references/entry.md', 'references/epic-child-stop.md'):
    text = (root/'skills/develop'/name).read_text()
    # owner-ask includes channel delivery; forbidding the whole operation would also
    # forbid the channel question that the original procedure explicitly requires.
    assert not re.search(r'\[op:owner-ask\]\([^)]+\)[）]? (?:は使わない|を呼ばない|を呼ばず)', text), name
    # SKILL.md の実行モードの表は「チャンネルで聞く」に縮め、例外の中身は channel.md に任せた。
    if name != 'SKILL.md':
        assert 'interactive 用の質問画面' in text, name
PY
  [ "$status" -eq 0 ]
}

@test "operations: an added Agent invocation fails" {
  run python3 -B - <<'PY'
import importlib.util, os
from pathlib import Path
s = importlib.util.spec_from_file_location('check', Path(os.environ['PLUGIN_DIR']) / 'scripts/check-develop-operations.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
assert m.check_text('fixture', '条件を保つ。\nAgent(subagent_type: dev-workflow:worker)')
PY
  [ "$status" -eq 0 ]
}

@test "operations: one-sided deletion duplicate and unknown IDs fail" {
  run python3 -B - <<'PY'
import importlib.util, os
from pathlib import Path
s = importlib.util.spec_from_file_location('check', Path(os.environ['PLUGIN_DIR']) / 'scripts/check-develop-operations.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
text = ''.join(f'<a id="op-{op}"></a>\n## op:{op}\n' for op in m.OPERATIONS)
assert not m.check_operations([text, text, text])
assert m.check_operations([text, text.replace('## op:role-start', '## removed'), text])
assert m.check_operations([text, text + '## op:role-start\n', text])
assert m.check_operations([text + '## op:unknown\n', text, text])
PY
  [ "$status" -eq 0 ]
}

@test "operations: unknown target addition deletion and duplicate paths fail" {
  run python3 -B - <<'PY'
import importlib.util, os
from pathlib import Path
s = importlib.util.spec_from_file_location('check', Path(os.environ['PLUGIN_DIR']) / 'scripts/check-develop-operations.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
assert not m.check_inventory(['a', 'b'], {'a', 'b'})
assert m.check_inventory(['a', 'b'], {'a', 'b', 'new'})
assert m.check_inventory(['a', 'b'], {'a'})
assert m.check_inventory(['a', 'a', 'b'], {'a', 'b'})
assert m.check_inventory(['a'], {'a', 'b'})
PY
  [ "$status" -eq 0 ]
}

@test "operations: broken and unknown operation references fail" {
  run python3 -B - <<'PY'
import importlib.util, os, tempfile
from pathlib import Path
s = importlib.util.spec_from_file_location('check', Path(os.environ['PLUGIN_DIR']) / 'scripts/check-develop-operations.py'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp) / 'body.md'
    ledger = Path(tmp) / 'ledger.md'; ledger.write_text('<a id="op-role-start"></a>\n## op:role-start\n')
    assert not m.check_links(p, '[op:role-start](ledger.md#op-role-start)')
    assert m.check_links(p, '[op:unknown](ledger.md#op-unknown)')
    assert m.check_links(p, '[op:role-start](missing.md#op-role-start)')
    assert m.check_links(p, '[op:role-start](ledger.md#wrong)')
PY
  [ "$status" -eq 0 ]
}

@test "operations: epic targets and both provider mappings share the epic contracts" {
  run python3 -B - <<'PY'
import importlib.util, json, os, shutil, tempfile
from pathlib import Path
root = Path(os.environ['PLUGIN_DIR'])
spec = importlib.util.spec_from_file_location('check', root/'scripts/check-develop-operations.py')
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)
operations = {'child-session', 'epic-watch', 'owner-reply-check', 'child-log-read',
              'cache-keepalive', 'child-state-sync'}
assert operations <= set(check.OPERATIONS)
with tempfile.TemporaryDirectory() as tmp:
    copy = Path(tmp)/'plugin'
    shutil.copytree(root, copy)
    paths = sorted(copy.glob('skills/develop/references/epic*.md'))
    inventory = copy/'references/develop-procedure-targets.json'
    original = inventory.read_text()
    entries = json.loads(original)
    baseline = [path.read_text() for path in paths]
    for path, body in zip(paths, baseline):
        name = str(path.relative_to(copy))
        assert {'path': name, 'kind': 'common'} in entries
        path.write_text(body + '\nTaskStop\n')
    errors = check.check(copy)
    for path, body in zip(paths, baseline):
        name = str(path.relative_to(copy))
        assert any(name in error and 'forbidden TaskStop' in error for error in errors)
        path.write_text(body)
    inventory.write_text(json.dumps([entry for entry in entries if copy/entry['path'] not in paths]))
    errors = check.check(copy)
    for path in paths:
        assert f'unknown target: {path.relative_to(copy)}' in errors
    inventory.write_text(original)
    provider = copy/check.PROVIDERS[2]
    body = provider.read_text()
    provider.write_text(body.replace('## op:epic-watch', '## removed', 1))
    assert any('operation set differs' in error for error in check.check(copy))
    # Correct headings and anchors alone cannot guarantee the mapping's meaning.
    provider.write_text(body + '\n見張りの実行結果が届く前に成功と扱う。\n')
    assert not check.check(copy)
PY
  [ "$status" -eq 0 ]
}

@test "operations: epic workflow uses the provider contracts at its call sites" {
  local refs="$PLUGIN_DIR/skills/develop/references"
  grep -qF '[op:epic-watch]' "$refs/epic-loop.md"
  grep -qF '[op:child-session]' "$refs/epic-loop.md"
  grep -qF '[op:child-state-sync]' "$refs/epic-child-stop.md"
  grep -qF '[op:owner-reply-check]' "$refs/epic-stop.md"
  grep -qF '[op:owner-reply-check]' "$refs/epic-child-stop.md"
  grep -qF '[op:cache-keepalive]' "$refs/epic-keepalive-watch.md"
  grep -qF '[op:child-log-read]' "$refs/epic-keepalive.md"
  grep -qF '[op:child-session]' "$refs/epic-merge-wait.md"
  grep -qF '[op:cache-keepalive]' "$refs/reply-after-idle.md"
  ! grep -qF '#1855' "$refs/entry.md" || return 1
  ! grep -qF '#1855' "$PLUGIN_DIR/docs/codex-develop.md" || return 1
}

@test "operations: idle setting errors and known on stop independently of unknown live state" {
  local codex claude
  codex="$(sed -n '/^## op:idle-config$/,/^## op:launch-account$/p' "$PLUGIN_DIR/references/develop-providers/codex.md")"
  claude="$(sed -n '/^## op:idle-config$/,/^## op:launch-account$/p' "$PLUGIN_DIR/references/develop-providers/claude.md")"
  grep -qE '検査・適用.*失敗.*対象.*理由.*開始を止める' <<<"$codex"
  grep -qE 'on/off.*不明.*「未確認」.*一度.*続行' <<<"$codex"
  grep -qE 'on と判明.*再確認.*off.*開始を止める' <<<"$codex"
  ! grep -qF '確認できなければ、その条件を未適用として理由付き停止' <<<"$codex" || return 1
  grep -qE 'apply 失敗.*対象パス.*原因.*開始を止める' <<<"$claude"
  grep -qE 'on の証拠も無い.*止まらずに進む.*「未確認」' <<<"$claude"
  grep -qE 'on と判明.*再起動.*off.*開始を止めて報告する' <<<"$claude"
}

@test "operations: Codex waits for the original role's formal return within the same turn" {
  local wait
  wait="$(sed -n '/^## op:role-wait$/,/^## op:usage-record$/p' "$PLUGIN_DIR/references/develop-providers/codex.md")"
  for required in '前景コマンドの session ID' '名前付き役の元の役 ID' '同じターン' '正式な return' \
    '別の役の終端' '個々の待機のタイムアウト' '総待ち上限' '未回収の役 ID と理由' '工程中断'; do
    grep -qF "$required" <<<"$wait"
  done
}

@test "operations: Codex epic watch keeps the original wait through owner updates" {
  local loop="$PLUGIN_DIR/skills/develop/references/epic-loop.md"
  local link='develop-providers/codex.md#op-epic-watch'
  sed -n '/^## 主への報告$/,/^## 起床の入口$/p' "$loop" | grep -qF "$link"
  sed -n '/^2\. .*launched/p' "$loop" | grep -qF "$link"
  sed -n '/^\*\*待ちをやめてよい条件\*\*/p' "$loop" | grep -qF "$link"
  local codex claude
  codex="$(sed -n '/^## op:epic-watch$/,/^## op:owner-reply-check$/p' "$PLUGIN_DIR/references/develop-providers/codex.md")"
  claude="$(sed -n '/^## op:epic-watch$/,/^## op:owner-reply-check$/p' "$PLUGIN_DIR/references/develop-providers/claude.md")"
  for required in '途中報告' '同じターン' 'stdout 全行・stderr' '終端の exit' '未回収の ID' '継続中'; do
    grep -qF "$required" <<<"$codex"
  done
  grep -qF '完了通知で復帰' <<<"$claude"
  grep -qF '元タスクの最終 stdout 全行・stderr・exit' <<<"$claude"
}

@test "operations: epic owner reports return to the original watch before another wait" {
  local refs="$PLUGIN_DIR/skills/develop/references"
  local report watch claude
  report="$(sed -n '/^## 主への報告$/,/^## 起床の入口$/p' "$refs/epic-loop.md")"
  watch="$(sed -n '/^## op:epic-watch$/,/^## op:owner-reply-check$/p' "$PLUGIN_DIR/references/develop-operations.md")"
  claude="$(sed -n '/^## op:epic-watch$/,/^## op:owner-reply-check$/p' "$PLUGIN_DIR/references/develop-providers/claude.md")"

  grep -qE '報告直後.*同じ実行 ID.*回収' <<<"$watch" || return 1
  grep -qE 'stdout 全行・stderr・exit.*全行.*処理' <<<"$watch" || return 1
  grep -qE '停止条件.*次の wait.*起動しない' <<<"$watch" || return 1
  grep -qE '両方不能.*対象.*未回収の元実行 ID.*理由.*記録.*中断' <<<"$watch" || return 1
  grep -qE '同じ親の手順.*完了通知で復帰.*元タスク.*回収' <<<"$claude" || return 1
  grep -qE '復帰が使えない.*同一ターン' <<<"$claude" || return 1
  grep -qE '書き直す.*ターンを終える条件' <<<"$report" || return 1
  grep -qE '^2\. .*主の返事待ち・マージ待ち.*位置引数' "$refs/epic-loop.md" || return 1
  grep -qE '^7\. .*報告後.*op:epic-watch' "$refs/epic-loop.md" || return 1
  grep -qE 'stopped.*told.*op:epic-watch.*全行.*手順 2' "$refs/epic-stop.md" || return 1
  grep -qE '報告後.*op:epic-watch' "$refs/epic-merge-wait.md" || return 1
  grep -qE '^9\. .*expired.*wait.*掛けない' "$refs/epic-loop.md"
}
