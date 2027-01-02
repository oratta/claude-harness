#!/usr/bin/env python3
"""Read the Codex item_completed and task lifecycle events of one rollout."""
import datetime
from functools import cache
import json
from pathlib import Path
import re
import runpy
import sys

THREAD_ID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")
EVENT_ID = re.compile(r"[A-Za-z0-9_-]+")
NOTIFICATION = ("<task-notification", "<local-command-", "<bash-input>", "<bash-stdout>",
                "<bash-stderr>", "Another Claude session sent a message", "<teammate-message",
                "<channel")
PARENT = ("親エピック #", "主の返事（親エピック #")
STARTUP = ("/develop", "$develop", "<command-name>")


@cache
def keepalive_prompts():
    shared = runpy.run_path(str(Path(__file__).with_name("child-log-read.py")))
    definition = shared["load_keepalive"]()
    return {shared["keepalive_request"](kind) for kind in shared["keepalive_kinds"](definition)}


def timestamp(value):
    when = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
    if when.tzinfo is None:
        raise ValueError("rollout timestamp has no offset")
    return when


def input_kind(text):
    if text in keepalive_prompts():
        return "keepalive"
    text = text.lstrip()
    if text.startswith(NOTIFICATION):
        return "notification"
    if text.startswith(STARTUP):
        return "startup"
    if text.startswith(PARENT):
        return "parent"
    return "owner"


def unquoted_blocks(text):
    lines = []
    fence = None
    for line in text.splitlines(keepends=True):
        marker = re.match(r" {0,3}(`{3,}|~{3,})(.*)", line)
        if marker:
            run = marker[1]
            if fence is None:
                fence = run
            elif run[0] == fence[0] and len(run) >= len(fence) and not marker[2].strip():
                fence = None
        elif (fence is None and not line.lstrip().startswith(">")
              and len(line.expandtabs(4)) - len(line.expandtabs(4).lstrip(" ")) < 4):
            lines.append(line)
            continue
        if lines:
            yield "".join(lines)
            lines.clear()
    if lines:
        yield "".join(lines)


INLINE_QUOTE = re.compile(
    r'「[^」]*」|『[^』]*』|“[^”]*”|"(?:\\.|[^"\\])*"'
    r'|(?<!`)(?P<ticks>`+)(?!`).*?(?<!`)(?P=ticks)(?!`)',
    re.DOTALL,
)


def unquoted(text):
    """Yield contiguous ranges eligible for matching an excerpt."""
    for block in unquoted_blocks(text):
        start = 0
        for quote in INLINE_QUOTE.finditer(block):
            yield block[start:quote.start()]
            start = quote.end()
        yield block[start:]


def message(item, at, turn_id, offset):
    kind = item.get("type")
    if kind == "UserMessage":
        event_kind = "input"
    elif kind == "AgentMessage" and item.get("phase") in ("commentary", "final_answer"):
        event_kind = "final" if item["phase"] == "final_answer" else "commentary"
    else:
        return None
    ident = item["id"]
    if not EVENT_ID.fullmatch(ident):
        raise ValueError("invalid rollout item id")
    parts = item["content"]
    if not isinstance(parts, list) or any(not isinstance(part, dict) for part in parts):
        raise ValueError("invalid rollout message content")
    text = "\n".join(part["text"] for part in parts if part.get("type") in ("Text", "text"))
    # Image-only inputs still start a real user turn.
    return dict(id=ident, kind=event_kind,
                text=text, at=at, turn_id=turn_id, offset=offset)


def read_session(home, cwd, thread, expected_turn=None):
    if not Path(home).is_absolute() or not Path(cwd).is_absolute() or not THREAD_ID.fullmatch(thread):
        raise ValueError("explicit absolute home/cwd and thread ID required")
    sessions = (Path(home) / "sessions").resolve()
    candidates = list(sessions.rglob(f"rollout-*-{thread}.jsonl"))
    if len(candidates) != 1 or not candidates[0].resolve().is_relative_to(sessions):
        raise ValueError("expected exactly one rollout for the thread under the account home")
    path = candidates[0]
    turns = []
    ids = set()
    tokens = 0
    legacy_messages = False
    with path.open("rb") as handle:
        meta = json.loads(handle.readline())
        payload = meta["payload"]
        if meta["type"] != "session_meta" or payload["id"] != thread or payload["cwd"] != cwd:
            raise ValueError("rollout metadata does not match the saved thread/cwd")
        last = meta["timestamp"]
        timestamp(last)
        while raw := handle.readline():
            offset = handle.tell() - len(raw)
            row = json.loads(raw)
            payload = row["payload"]
            kind = row["type"]
            at = row["timestamp"]
            timestamp(at)
            last = at
            if kind == "turn_context":
                if payload.get("cwd") != cwd:
                    raise ValueError("rollout turn cwd does not match")
                continue
            if kind != "event_msg":
                continue
            event = payload["type"]
            if event in ("user_message", "agent_message"):
                legacy_messages = True
            if event == "item_completed":
                # Tool and subagent events can arrive after the originating turn ends.
                item = message(payload["item"], at, payload["turn_id"], offset)
                if item is None:
                    continue
            if event == "task_started":
                turn_id = payload["turn_id"]
                if not isinstance(turn_id, str) or not turn_id or turn_id in ids:
                    raise ValueError("invalid or repeated rollout turn")
                ids.add(turn_id)
                turns.append(dict(id=turn_id, status="running", events=[], at=at))
            elif event == "token_count" and turns and turns[-1]["status"] == "running":
                # A repeated cumulative count (for example a limits refresh) is
                # not evidence of a new model request.
                info = payload.get("info")
                usage = info.get("total_token_usage") if isinstance(info, dict) else None
                total = usage.get("total_tokens") if isinstance(usage, dict) else None
                if type(total) is int and total > tokens:
                    tokens = total
                    turns[-1]["request_at"] = at
                    latest = info.get("last_token_usage")
                    turns[-1]["request_input_tokens"] = latest.get("input_tokens") if isinstance(latest, dict) else None
            elif event in ("item_completed", "task_complete", "turn_aborted"):
                if payload.get("thread_id", thread) != thread or not turns or payload["turn_id"] != turns[-1]["id"]:
                    raise ValueError("event does not match the rollout thread/current turn")
                turn = turns[-1]
                if turn["status"] != "running":
                    raise ValueError("event after terminal rollout event")
                if event == "item_completed":
                    turn["events"].append(item)
                else:
                    turn.update(status=("completed" if event == "task_complete" and not payload.get("error")
                                        else "aborted"), ended_at=at)

    if legacy_messages and not any(turn["events"] for turn in turns):
        raise ValueError("unsupported rollout conversation events")
    if not turns or (expected_turn is not None and turns[-1]["id"] != expected_turn):
        raise ValueError("could not verify the current rollout turn")
    return dict(path=str(path), thread_id=thread, turn_id=turns[-1]["id"], turns=turns,
                last_activity_at=last)


def last_request(session):
    requests = []
    for turn in session["turns"]:
        kinds = {input_kind(event["text"]) for event in turn["events"] if event["kind"] == "input"}
        if "keepalive" in kinds and kinds <= {"keepalive", "notification"}:
            continue
        if turn.get("request_at"):
            requests.append(turn)
    return max(requests, key=lambda turn: timestamp(turn["request_at"]), default=None)


def last_request_epoch(session):
    request = last_request(session)
    if request is None:
        raise ValueError("model request time unavailable")
    return int(timestamp(request["request_at"]).timestamp())


def owner_records(session):
    for turn in session["turns"]:
        for event in turn["events"]:
            text = event["text"]
            if event["kind"] == "input":
                # A typed /develop is the owner's own input; child launch prompts are
                # rejected by owner-reply-check.sh.
                if input_kind(text) not in ("owner", "startup"):
                    continue
                kind = "user"
            else:
                kind = "assistant"
            yield dict(type=kind, uuid=event["id"], timestamp=event["at"],
                       message=dict(content=text))


def keepalive(record, mode, now, owner_wait, force, prompt, stop_deadline=None):
    background = mode == "background"
    state = record["turn_state"]
    if background:
        wait = state["background_wait"]
        try:
            started = timestamp(wait["started_at"]).timestamp()
        except (ValueError, TypeError, AttributeError):
            return "expired"
        if not 0 <= now - started < min(43200, owner_wait):
            return "expired"
        wait_deadline = int(started) + min(43200, owner_wait)
    thread = record["codex_thread_id"]
    inp = record["turn_input"]
    if inp["session_id"] != thread:
        return "no-transcript"
    session = read_session(record["codex_home"], record["worktree"], thread)
    turns = session["turns"]
    index = next((i for i, turn in enumerate(turns) if turn["id"] == inp["codex_turn_id"]), None)
    if index is None or turns[index]["status"] != "completed":
        return "no-transcript"
    anchor = turns[index]
    sent = False
    pending = False
    for turn in turns[index + 1:]:
        inputs = [event["text"] for event in turn["events"] if event["kind"] == "input"]
        if any(input_kind(text) != "keepalive" for text in inputs):
            return "answered"
        if len(inputs) != 1:
            return "no-transcript"
        sent |= inputs[0] == prompt
        pending |= (turn["status"] != "completed"
                    or not any(event["kind"] == "final" for event in turn["events"]))
    finals = [event for event in anchor["events"] if event["kind"] == "final"]
    if background:
        tail = [line for line in finals[-1]["text"].rstrip().splitlines() if line.strip()] if finals else []
        if tail[-2:] != [f"作業待ち: {wait['id']} {wait['started_at']}",
                         f"状態: {state['value']} — {state['summary']}"]:
            return "no-transcript"
    else:
        uuid = record["stop_uuid"]
        if not uuid or not finals or finals[-1]["id"] != uuid or sum(
            event["id"] == uuid for turn in turns for event in turn["events"] if event["kind"] == "final"
        ) != 1:
            return "no-transcript"
    if pending:
        return "pending"
    if sent:
        return "out-of-window"
    try:
        request_epoch = last_request_epoch(session)
    except ValueError:
        return "out-of-window"
    if not 1500 <= now - request_epoch < 1800:
        return "out-of-window"
    if not background:
        size = next((turn["request_input_tokens"] for turn in reversed(turns[:index + 1])
                     if "request_at" in turn), None)
        if type(size) is not int or size <= 0:
            return "no-transcript"
        if size >= force:
            return "too-large"
    deadline = wait_deadline if background else stop_deadline
    if deadline is None or now >= deadline:
        return "expired"
    return f"ok {session['turn_id']} {min(request_epoch + 1800, deadline)}"


if __name__ == "__main__":
    try:
        if sys.argv[1:2] == ["--last-request"]:
            print(last_request_epoch(read_session(*sys.argv[2:])))
        elif sys.argv[1:2] == ["--keepalive"]:
            path, mode, now, limit, force, prompt, *deadline = sys.argv[2:]
            result = keepalive(json.loads(Path(path).read_text()), mode, int(now), int(limit), int(force), prompt,
                               int(deadline[0]) if deadline else None)
            print(result)
            sys.exit(0 if result.startswith("ok ") else 1)
        else:
            print(json.dumps(read_session(*sys.argv[1:])))
    except (OSError, ValueError, TypeError, KeyError, AttributeError) as error:
        print(f"codex-session-read: unreadable rollout ({type(error).__name__})", file=sys.stderr)
        sys.exit(2)
