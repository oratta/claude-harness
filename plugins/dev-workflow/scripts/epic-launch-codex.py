#!/usr/bin/env python3
"""Recognize the Codex composer and confirm a submitted input in its rollout."""

import datetime
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys

reader_spec = importlib.util.spec_from_file_location(
    "codex_session_read", Path(__file__).with_name("codex-session-read.py")
)
reader = importlib.util.module_from_spec(reader_spec)
reader_spec.loader.exec_module(reader)

ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
FOOTER = "← for agents · ? for shortcuts"
PLACEHOLDER = "\x1b[2mAsk Codex to do anything\x1b[0m"


def screen_reason(mode, raw):
    draft = ""
    if mode == "orca":
        term = json.loads(raw)["result"]["terminal"]
        if term.get("source") != "screen":
            return "skipped unknown-state"
        draft = term.get("draft", "")
        if not isinstance(draft, str) or not isinstance(term["tail"], list):
            raise ValueError("invalid screen")
        raw = "\n".join(term["tail"])
    rows = [(row, ANSI.sub("", row).strip()) for row in raw.splitlines()]
    visible = [(row, plain) for row, plain in rows if plain]
    plain = "\n".join(line for _, line in visible)
    if re.search(r"Choose how you want to use Codex|enter to (?:select|confirm|continue)|esc to cancel",
                 plain, re.I):
        return "skipped dialog"
    if re.search(r"esc to interrupt|tab to queue message", plain, re.I):
        return "skipped busy"
    if draft:
        return "skipped input-not-empty"
    if len(visible) < 3 or visible[-1][1] != FOOTER or " · " not in visible[-2][1]:
        return "skipped unknown-state"
    row, composer = visible[-3]
    if composer == "›":
        return "ready"
    if composer == "› Ask Codex to do anything" and row.rstrip().endswith(" " + PLACEHOLDER):
        return "ready"
    return "skipped input-not-empty" if composer.startswith("› ") else "skipped unknown-state"


def lsof(*args):
    result = subprocess.run(["lsof", *args], capture_output=True, text=True, check=True)
    return result.stdout.splitlines()


def foreground(wt):
    # Read process cwd and open state DB paths. cdx sets CODEX_HOME in the
    # child process, so the caller's CODEX_HOME cannot identify its rollout.
    cwd = str(Path(wt).resolve())
    candidates = []
    pid = command = ""
    for line in lsof("-a", "-c", "codex", "-d", "cwd", "-Fpcn"):
        if line.startswith("p"):
            pid, command = line[1:], ""
        elif line.startswith("c"):
            command = line[1:]
        elif command == "codex" and line == "n" + cwd and pid.isdecimal():
            candidates.append(pid)
    if len(candidates) != 1:
        raise ValueError("expected exactly one Codex process in the worktree")
    pid = candidates[0]
    homes = {Path(line[1:]).parent for line in lsof("-p", pid, "-Fn")
             if re.fullmatch(r"n/.*?/state_\d+\.sqlite", line)}
    if len(homes) != 1:
        raise ValueError("expected exactly one Codex state directory")
    return pid, homes.pop(), cwd


def delivered(wt, since, text, expected_pid):
    pid, home, cwd = foreground(wt)
    if pid != expected_pid:
        return False
    starts = reader.timestamp(since)
    matches = []
    for path in (home / "sessions").rglob("rollout-*.jsonl"):
        if path.stat().st_mtime <= starts.timestamp():
            continue
        with path.open("rb") as handle:
            meta = json.loads(handle.readline())
        payload = meta["payload"]
        if meta["type"] == "session_meta" and payload.get("cwd") == cwd:
            matches.append(payload["id"])
    if len(matches) != 1:
        return False
    session = reader.read_session(str(home), cwd, matches[0])
    events = session["turns"][-1]["events"]
    return any(event["kind"] == "input" and reader.timestamp(event["at"]) > starts
               and event["text"] == text for event in events)


def main(args):
    try:
        mode, *values = args
        if mode in ("orca", "tmux"):
            print(screen_reason(mode, sys.stdin.read()))
        elif mode == "foreground":
            print(foreground(*values)[0])
        elif mode == "delivered":
            return 0 if delivered(*values) else 1
        else:
            return 2
    except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.SubprocessError):
        if mode in ("orca", "tmux"):
            print("failed observe")
        else:
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
