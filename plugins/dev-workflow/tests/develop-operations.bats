#!/usr/bin/env bats

setup() {
  unset DEVELOP_ROLE
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  export PLUGIN_DIR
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
