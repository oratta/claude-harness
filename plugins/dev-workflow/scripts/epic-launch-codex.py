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
WARNING = r"⚠\ufe0f? +[0-9]+ warnings? · f2 to view"
FOOTER = re.compile(rf"← for agents · \? for shortcuts(?: +{WARNING})?")
STATUS = re.compile(r"\S+(?: +\w+)? · (?:~(?:/|$)|/|…/).*")
DIALOG = re.compile(r"Choose how you want to use Codex\.?|Trust this folder\?|"
                    r"(?:press )?enter to (?:select|confirm|continue)(?: · esc to cancel)?|"
                    r"esc to cancel", re.I)
BUSY_PROGRESS = re.compile(r"(?:[•✶] +)?(?:Working|Thinking)[^()]*\([^)]*esc to interrupt\)", re.I)
BUSY_HINT = re.compile(r"esc to interrupt(?: · tab to queue message)?|tab to queue message", re.I)
PLACEHOLDER_TEXT = "› Ask Codex to do anything"
PLACEHOLDER = "\x1b[2mAsk Codex to do anything\x1b[0m"


def screen_reason(mode, raw, expected=None):
    draft = ""
    unstyled_orca = False
    if mode == "orca":
        term = json.loads(raw)["result"]["terminal"]
        if term.get("source") != "screen":
            return "skipped unknown-state"
        draft = term.get("draft", "")
        if not isinstance(draft, str) or not isinstance(term["tail"], list):
            raise ValueError("invalid screen")
        raw = "\n".join(term["tail"])
        unstyled_orca = "draft" not in term and not ANSI.search(raw)
    rows = [(row, ANSI.sub("", row).rstrip()) for row in raw.splitlines()]
    visible = [(index, row, plain) for index, (row, plain) in enumerate(rows) if plain]
    # Find the current composer before interpreting status words. A foreground
    # panel can also occupy the rows directly above the composer (or replace it).
    composer_index = next((i for i in range(len(visible) - 1, -1, -1)
                           if re.match(r"^›(?: |$)", visible[i][2].lstrip())), None)
    start = visible[composer_index][0] if composer_index is not None else len(rows)
    while start > 0 and rows[start - 1][1]:
        start -= 1
    footer = visible[-1][2].strip() if visible else ""
    footer_ok = bool(FOOTER.fullmatch(footer) or
                     (expected is not None and re.fullmatch(WARNING, footer)))
    status_index = next((i for i in range(len(visible) - 2, composer_index or 0, -1)
                         if STATUS.fullmatch(visible[i][2].strip())), None)
    status_tail = []
    if composer_index is not None and status_index is not None and footer_ok:
        composer_row = visible[composer_index][0]
        controls = [line for _, line in rows[start:composer_row]]
        continuation_row = visible[status_index][0] + 1
        for row_index, _, line in visible[status_index + 1:-1]:
            # Every row contiguous with the status line is its wrap, whatever its
            # indent: a title may wrap into words that look like a dialog.
            if row_index == continuation_row:
                status_tail.append(line)
                continuation_row += 1
            else:
                controls.append(line)
    else:
        controls = [line for _, line in rows[start:]]
    if any(DIALOG.fullmatch(line.strip()) for line in controls):
        return "skipped dialog"
    if (any(BUSY_PROGRESS.fullmatch(line.strip()) for line in [*controls, *status_tail, footer])
            or any(BUSY_HINT.fullmatch(line.strip()) for line in [*controls, footer])):
        return "skipped busy"
    if draft and draft != expected:
        return "skipped input-not-empty"
    if not footer_ok or composer_index is None or status_index is None:
        return "skipped unknown-state"
    index = composer_index
    row_index, row, composer = visible[index]
    composer = composer.lstrip()
    placeholder = ((unstyled_orca and row == PLACEHOLDER_TEXT)
                   or (composer == PLACEHOLDER_TEXT and row.rstrip().endswith(" " + PLACEHOLDER)))
    if expected is not None:
        if not composer.startswith("› ") or placeholder:
            return "skipped unknown-state"
        wrapped = visible[index + 1:status_index]
        first = ANSI.sub("", row).lstrip()[2:]
        if not wrapped:
            return "retained" if first == expected else "skipped input-not-empty"
        # tmux joins terminal wraps on capture. Remaining row boundaries are
        # ambiguous in the composer; Orca can resolve them with an exact draft.
        if not draft:
            return "skipped unknown-state"
        # Continuation rows belong to the composer only when contiguous and
        # indented, with a blank line before the status block.
        if wrapped and (
            any(line_index != row_index + offset or not line.startswith("  ")
                for offset, (line_index, _, line) in enumerate(wrapped, 1))
            or visible[status_index][0] <= wrapped[-1][0] + 1
        ):
            return "skipped unknown-state"
        parts = [first, *(ANSI.sub("", raw_row)[2:] for _, raw_row, _ in wrapped)]
        pattern = r"[ \n]?".join(re.escape(part) for part in parts)
        return "retained" if expected and re.fullmatch(pattern, expected) else "skipped input-not-empty"
    if status_index != index + 1:
        return "skipped unknown-state"
    if composer == "›":
        return "ready"
    if placeholder:
        return "ready"
    return "skipped input-not-empty" if composer.startswith("› ") else "skipped unknown-state"


def lsof(*args):
    result = subprocess.run(["lsof", *args], capture_output=True, text=True, check=True)
    return result.stdout.splitlines()


def output(*args):
    return subprocess.run(args, capture_output=True, text=True, check=True).stdout


def terminal_identity(launcher, handle):
    if launcher == "tmux":
        pid, tty = output("tmux", "display-message", "-p", "-t", handle,
                          "#{pane_pid} #{pane_tty}").split()
        if not tty.startswith("/dev/"):
            raise ValueError("tmux pane has no tty")
        return pid, tty.removeprefix("/dev/"), [launcher, handle, pid, tty]
    if launcher != "orca":
        raise ValueError("unknown terminal launcher")

    terminal = json.loads(output("orca", "terminal", "show", "--terminal", handle,
                                 "--environment", "local", "--json"))["result"]["terminal"]
    pty, incarnation = terminal["ptyId"], terminal["incarnationId"]
    if (terminal["handle"] != handle or terminal["executionHostId"] != "local"
            or not pty or not incarnation):
        raise ValueError("Orca terminal has no local process identity")
    worktrees = json.loads(output("orca", "diagnostics", "memory", "--environment",
                                  "local", "--json"))["result"]["worktrees"]
    pids = [session["pid"] for wt in worktrees for session in wt["sessions"]
            if session["sessionId"] == pty]
    if len(pids) != 1 or type(pids[0]) is not int or pids[0] <= 1:
        raise ValueError("Orca terminal has no unique root process")
    # Diagnostics uses the terminal PTY ID as its session ID.
    pid = str(pids[0])
    return pid, None, [launcher, handle, pty, incarnation, pid]


def terminal_process_scope(launcher, handle):
    root, pane_tty, identity = terminal_identity(launcher, handle)
    processes = {}
    for line in output("ps", "-axww", "-o", "pid=,ppid=,tty=,args=").splitlines():
        pid, parent, tty, args = line.split(None, 3)
        processes[pid] = parent, tty, args
    _, tty, _ = processes[root]
    if tty in ("?", "??", "-") or (pane_tty and pane_tty != tty):
        raise ValueError("terminal root is not attached to the expected tty")

    def attached(pid):
        while pid in processes:
            parent, process_tty, args = processes[pid]
            if process_tty != tty or re.match(r"^(?:.*/)?codex\s+app-server(?:\s|$)", args):
                return False
            if pid == root:
                return True
            pid = parent
        return False

    return identity, attached


def foreground(wt, launcher, handle):
    # cdx sets CODEX_HOME in the child. Observe the terminal's process and its
    # open files so a saved home only serves as a check on the observed home.
    cwd = str(Path(wt).resolve())
    identity, attached = terminal_process_scope(launcher, handle)
    candidates = []
    pid = command = ""
    for line in lsof("-a", "-c", "codex", "-d", "cwd", "-Fpcn"):
        if line.startswith("p"):
            pid, command = line[1:], ""
        elif line.startswith("c"):
            command = line[1:]
        elif command == "codex" and line == "n" + cwd and pid.isdecimal() and attached(pid):
            candidates.append(pid)
    if len(candidates) != 1:
        raise ValueError("expected exactly one Codex process under the terminal")
    pid = candidates[0]
    paths = {Path(line[1:]).resolve() for line in lsof("-p", pid, "-Fn")
             if line.startswith("n/")}
    active = {path for path in paths if path.name.startswith("rollout-") and path.suffix == ".jsonl"}
    homes = {path.parent for path in paths if re.fullmatch(r".*_\d+\.sqlite", path.name)}
    for path in active:
        sessions = next((parent for parent in path.parents if parent.name == "sessions"), None)
        if sessions is not None:
            homes.add(sessions.parent)
    if len(homes) != 1:
        raise ValueError("expected exactly one Codex home from open files")
    return json.dumps([*identity, pid]), homes.pop(), cwd, active


def input_delivered(session, starts, text):
    return sum(event["kind"] == "input" and reader.timestamp(event["at"]) > starts
               and event["text"] == text for turn in session["turns"] for event in turn["events"]) == 1


def may_submit(wt, launcher, handle, since, text, expected_process, screen):
    if screen_reason(launcher, screen, text) != "retained":
        return False
    identity, home, cwd, active = foreground(wt, launcher, handle)
    expected_home, thread, _ = expected_identity()
    if identity != expected_process or (expected_home and home != Path(expected_home).resolve()):
        return False
    if not active:
        # Before its first turn a fresh Codex may have no open rollout.
        return not thread
    if len(active) != 1:
        return False
    path = next(iter(active))
    with path.open("rb") as log:
        meta = json.loads(log.readline())
    session = reader.read_session(str(home), cwd, thread or meta["payload"]["id"])
    return (Path(session["path"]).resolve() == path
            and session["turns"][-1]["status"] != "running"
            and all(reader.timestamp(turn["at"]) < reader.timestamp(since)
                    for turn in session["turns"]))


def delivered(wt, launcher, handle, since, text, expected_process, expected_home="", thread=""):
    identity, home, cwd, active = foreground(wt, launcher, handle)
    if identity != expected_process or (expected_home and home.resolve() != Path(expected_home).resolve()):
        return False
    starts = reader.timestamp(since)
    if thread:
        try:
            session = reader.read_session(str(home), cwd, thread)
        except (OSError, ValueError, KeyError, TypeError):
            return False
        return thread if Path(session["path"]).resolve() in active and input_delivered(session, starts, text) else False
    matches = []
    for path in active:
        if not path.is_relative_to(home / "sessions") or path.stat().st_mtime <= starts.timestamp():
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
            identity, observed, cwd, active = foreground(*values)
            if home and observed != Path(home).resolve():
                return 1
            if thread:
                session = reader.read_session(home, cwd, thread)
                if Path(session["path"]).resolve() not in active:
                    return 1
                expected_turn = os.environ.get("EPIC_CODEX_TURN")
                if expected_turn and expected_turn != session["turn_id"]:
                    return 1
            print(identity)
        elif mode == "delivered":
            home, thread, attempt = expected_identity()
            matched = delivered(*values, home, thread)
            if not matched:
                return 1
            if attempt:
                (attempt / "delivery.json").write_text(json.dumps(
                    dict(home=home, worktree=str(Path(values[0]).resolve()), thread=matched)))
        elif mode == "may-submit":
            return 0 if may_submit(*values, sys.stdin.read()) else 1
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
