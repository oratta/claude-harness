"""Reference check: each gate stage names its conditional details, and they exist.

Looks only at file names, never at sentences, so moving or rewording rules passes.
An unreachable rule inside a linked file also passes; that is left to PR review.
Run: python3 -B tests/gate_contracts.py links .
"""
import sys
from pathlib import Path

LINKS = {
    'prepare': ['prepare-light', 'prepare-partitions', 'prepare-reviewer', 'triage-convergence', 'carryover'],
    'triage': ['gate-triage', 'triage-row3', 'triage-nonblocking', 'triage-convergence', 'triage-escalation', 'comment-parts', 'carryover'],
    'gate-triage': ['gate-triage-partitions', 'prepare-reviewer', 'comment-parts'],
    'triage-nonblocking': ['triage-epic'],
    'pass': ['issue-approved', 'authenticity', 'carryover', 'hold'],
    'authenticity': ['authenticity-conversation'],
    'hold': ['carryover', 'no-point-check', 'hold-resume', 'hold-categories'],
    'carryover': ['carryover-judge', 'authenticity', 'no-point-check'],
    '../declarations': ['issue-approved', 'carryover', 'hold'],
}


def main(mode, root):
    assert mode == 'links', mode
    stages = root / 'plugins/dev-workflow/skills/pr-review-gate/stages'
    for name, targets in LINKS.items():
        text = (stages / (name + '.md')).read_text()
        for target in targets:
            assert target + '.md' in text, (name, target)
            assert (stages / (target + '.md')).is_file(), target


if __name__ == '__main__':
    main(sys.argv[1], Path(sys.argv[2]))
