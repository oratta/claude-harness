"""#1685: startup skeleton size, reference targets and byte budgets of /develop.

Input is the plugin tree (or a disposable copy), never archives/docs. The wording
of the procedures and equal-size paragraph swaps are outside the contract.
"""
import re
import sys
from pathlib import Path

# 参照元 / 参照元に書かれた形 / 実在を見るパス
REFS = [
    ('skills/develop/SKILL.md', 'references/worker-recovery.md', 'skills/develop/references/worker-recovery.md'),
    ('skills/develop/SKILL.md', 'references/codex-develop.md', 'references/codex-develop.md'),
    ('commands/develop.md', 'references/codex-develop.md', 'references/codex-develop.md'),
    ('references/codex-develop.md', 'develop-providers/claude.md', 'references/develop-providers/claude.md'),
    ('references/codex-develop.md', 'develop-providers/codex.md', 'references/develop-providers/codex.md'),
]


def check(root, mode, budget=None):
    if mode == 'structure':
        skill = (root / 'skills/develop/SKILL.md').read_text()
        prefix, end, _ = skill.partition('<!-- startup-core-end -->')
        assert end, 'startup skeleton end'
        assert len((prefix + end).encode()) <= 5000, 'startup skeleton exceeds 5000 byte/token'
        for source, name, dest in REFS:
            # 文言テストではない: 参照元が参照先のファイルを指し、参照先が実在するか
            assert name in (root / source).read_text(), f'{source} does not point to {name}'
            assert (root / dest).is_file(), dest
        # Status 表の行と結果ごとの節は 1 対 1（どちらかだけに足す・消すと落ちる）
        rows = re.findall(r'^\| ([^|`]+) \| `references/gate-result\.md#([^`]+)` \|', skill, re.M)
        gate = (root / 'skills/develop/references/gate-result.md').read_text()
        assert rows and all(status == anchor for status, anchor in rows), rows
        assert sorted(a for _, a in rows) == sorted(re.findall(r'^## (.+)$', gate, re.M)), 'status rows != sections'
    elif mode == 'budget':
        rows = Path(budget).read_text().splitlines()
        expected = {f'skills/develop/references/{s}.md' for s in
                    ['pr-token-budget', 'gate-result', 'worker-recovery']}
        assert len(rows) == 3
        assert {r.split(' ')[0] for r in rows} == expected
        for row in rows:
            assert re.fullmatch(r'[^ ]+ [1-9][0-9]*', row), row
            name, cap = row.split(' ')
            actual = len((root / name).read_bytes())
            assert actual <= int(cap), f'over budget: {name}'
            assert int(cap) * 10 <= actual * 11, f'slack budget: {name}'
    else:
        raise ValueError(mode)


if __name__ == '__main__':
    check(Path(sys.argv[1]), *sys.argv[2:])
