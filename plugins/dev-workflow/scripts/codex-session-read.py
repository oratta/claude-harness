#!/usr/bin/env python3
"""Read the Codex item_completed and task lifecycle events of one rollout."""
import datetime
import json
from pathlib import Path
import re
import sys

THREAD_ID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")
EVENT_ID = re.compile(r"[A-Za-z0-9_-]+")
NOTIFICATION = ("<task-notification", "<local-command-", "<bash-input>", "<bash-stdout>",
                "<bash-stderr>", "Another Claude session sent a message", "<teammate-message",
                "<channel")
PARENT = ("親エピック #", "主の返事（親エピック #")
STARTUP = ("/develop", "$develop", "<command-name>")
KEEPALIVE = ("キャッシュ維持のための声かけです。", "作業待ちのキャッシュ維持のための声かけです。")


def timestamp(value):
    when = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
    if when.tzinfo is None:
        raise ValueError("rollout timestamp has no offset")
    return when


def input_kind(text):
    text = text.lstrip()
    if text.startswith(NOTIFICATION):
        return "notification"
    if text.startswith(STARTUP):
        return "startup"
    if text.startswith(PARENT):
        return "parent"
    if text.startswith(KEEPALIVE):
        return "keepalive"
    return "owner"


def unquoted(text):
    """Text eligible for matching an excerpt, keeping the original for MATCH output."""
    lines = []
    fence = None
    for line in text.splitlines():
        marker = re.match(r"\s*(`{3,}|~{3,})", line)
        if marker:
            run = marker[1]
            if fence is None:
                fence = run
            elif run[0] == fence[0] and len(run) >= len(fence):
                fence = None
            continue
        if fence is None and not line.lstrip().startswith(">"):
            lines.append(re.sub(r'「[^」]*」|『[^』]*』|“[^”]*”|"[^"]*"', "", line))
    return "\n".join(lines)


def message(item, at, turn_id, offset):
    kind = item.get("type")
    if kind not in ("UserMessage", "AgentMessage"):
        return None
    if kind == "AgentMessage" and item.get("phase") != "final_answer":
        return None
    ident = item["id"]
    if not EVENT_ID.fullmatch(ident):
        raise ValueError("invalid rollout item id")
    parts = item["content"]
    if not isinstance(parts, list) or any(not isinstance(part, dict) for part in parts):
        raise ValueError("invalid rollout message content")
    text = "\n".join(part["text"] for part in parts if part.get("type") in ("Text", "text"))
    # Image-only inputs still start a real user turn.
    return dict(id=ident, kind="input" if kind == "UserMessage" else "final",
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


def last_request_epoch(session):
    requests = []
    for turn in session["turns"]:
        kinds = {input_kind(event["text"]) for event in turn["events"] if event["kind"] == "input"}
        if "keepalive" in kinds and kinds <= {"keepalive", "notification"}:
            continue
        if turn.get("request_at"):
            requests.append(int(timestamp(turn["request_at"]).timestamp()))
    if not requests:
        raise ValueError("model request time unavailable")
    return max(requests)


def owner_records(session):
    for turn in session["turns"]:
        for event in turn["events"]:
            text = event["text"]
            if event["kind"] == "input":
                if input_kind(text) != "owner" or not unquoted(text).strip():
                    continue
                kind = "user"
            else:
                kind = "assistant"
            yield dict(type=kind, uuid=event["id"], timestamp=event["at"],
                       message=dict(content=text))


if __name__ == "__main__":
    try:
        if sys.argv[1:2] == ["--last-request"]:
            print(last_request_epoch(read_session(*sys.argv[2:])))
        else:
            print(json.dumps(read_session(*sys.argv[1:])))
    except (OSError, ValueError, TypeError, KeyError, AttributeError) as error:
        print(f"codex-session-read: unreadable rollout ({type(error).__name__})", file=sys.stderr)
        sys.exit(2)
