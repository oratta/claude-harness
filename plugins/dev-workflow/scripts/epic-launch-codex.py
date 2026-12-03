#!/usr/bin/env python3
"""Recognize the Codex composer and confirm a submitted input in its rollout."""

import datetime
import importlib.util
import json
import os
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
FOOTER = re.compile(r"← for agents · \? for shortcuts(?: +⚠\ufe0f? +[0-9]+ warnings? · f2 to view)?")
STATUS = re.compile(r"\S+(?: +\w+)? · (?:~(?:/|$)|/|…/).*")
# The observed second row is indented like the status row and contains
# the remainder of the pathname, including a directory separator.
PATH_CONTINUATION = re.compile(r"  [^\s/]*?/[^\s]+")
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
    rows = [(row, ANSI.sub("", row).rstrip()) for row in raw.splitlines()]
    visible = [(row, plain) for row, plain in rows if plain]
    plain = "\n".join(line for _, line in visible)
    if re.search(r"Choose how you want to use Codex|Trust this folder\?|"
                 r"enter to (?:select|confirm|continue)|esc to cancel",
                 plain, re.I):
        return "skipped dialog"
    if re.search(r"esc to interrupt|tab to queue message", plain, re.I):
        return "skipped busy"
    if draft:
        return "skipped input-not-empty"
    if len(visible) < 3 or not FOOTER.fullmatch(visible[-1][1].strip()):
        return "skipped unknown-state"
    status = len(visible) - 2
    if PATH_CONTINUATION.fullmatch(visible[status][1]):
        status -= 1
    if status < 1 or not STATUS.fullmatch(visible[status][1].strip()):
        return "skipped unknown-state"
    row, composer = visible[status - 1]
    composer = composer.strip()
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
    homes = {Path(line[1:]).parent.resolve() for line in lsof("-p", pid, "-Fn")
             if re.fullmatch(r"n/.*?/state_\d+\.sqlite", line)}
    if len(homes) != 1:
        raise ValueError("expected exactly one Codex state directory")
    return pid, homes.pop(), cwd


def input_delivered(session, starts, text):
    return any(event["kind"] == "input" and reader.timestamp(event["at"]) > starts
               and event["text"] == text for event in session["turns"][-1]["events"])


def delivered(wt, since, text, expected_pid, expected_home="", thread=""):
    pid, home, cwd = foreground(wt)
    if pid != expected_pid or (expected_home and home.resolve() != Path(expected_home).resolve()):
        return False
    starts = reader.timestamp(since)
    if thread:
        try:
            session = reader.read_session(str(home), cwd, thread)
        except (OSError, ValueError, KeyError, TypeError):
            return False
        return thread if input_delivered(session, starts, text) else False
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
    return matches[0] if input_delivered(session, starts, text) else False


def expected_identity():
    attempt = os.environ.get("EPIC_CODEX_ATTEMPT")
    if attempt:
        selection = json.loads((Path(attempt) / "selection.json").read_text())
        return selection["home"], "", Path(attempt)
    return os.environ.get("EPIC_CODEX_HOME", ""), os.environ.get("EPIC_CODEX_THREAD", ""), None


def main(args):
    try:
        mode, *values = args
        if mode in ("orca", "tmux"):
            print(screen_reason(mode, sys.stdin.read()))
        elif mode == "foreground":
            home, thread, _ = expected_identity()
            pid, observed, cwd = foreground(*values)
            if home and observed != Path(home).resolve():
                return 1
            if thread:
                session = reader.read_session(home, cwd, thread)
                active = {Path(line[1:]).resolve() for line in lsof("-p", pid, "-Fn")
                          if line.startswith("n/") and line.endswith(".jsonl")}
                if Path(session["path"]).resolve() not in active:
                    return 1
                expected_turn = os.environ.get("EPIC_CODEX_TURN")
                if expected_turn and expected_turn != session["turn_id"]:
                    return 1
            print(pid)
        elif mode == "delivered":
            home, thread, attempt = expected_identity()
            matched = delivered(*values, home, thread)
            if not matched:
                return 1
            if attempt:
                (attempt / "delivery.json").write_text(json.dumps(
                    dict(home=home, worktree=str(Path(values[0]).resolve()), thread=matched)))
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
