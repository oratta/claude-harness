#!/usr/bin/env python3
"""Synthetic Codex 0.172 rollout tests. No account configuration is read."""
import json
import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
THREAD = "10000000-0000-0000-0000-000000000001"
OTHER = "10000000-0000-0000-0000-000000000002"
URL = "https://github.com/a/b/issues/2#issuecomment-123"


class RolloutTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.cwd = self.home / "project"
        self.sessions = self.home / "sessions" / "2026" / "11" / "30"
        self.sessions.mkdir(parents=True)
        self.path = self.sessions / f"rollout-fixture-{THREAD}.jsonl"
        self.rows = []
        self.turn = 0
        self.add("session_meta", id=THREAD, cwd=str(self.cwd))

    def add(self, kind, **payload):
        at = f"2026-11-30T00:00:{len(self.rows):02d}Z"
        self.rows.append(dict(type=kind, timestamp=at, payload=payload))
        return at

    def event(self, kind, **payload):
        return self.add("event_msg", type=kind, turn_id=str(self.turn), **payload)

    def start(self, text):
        self.turn += 1
        self.event("task_started")
        return self.item("UserMessage", text)

    def item(self, kind, text, **extra):
        ident = (f"20000000-0000-0000-0000-{len(self.rows):012d}" if kind == "UserMessage"
                 else f"msg_{len(self.rows):04x}")
        at = self.event("item_completed", thread_id=THREAD,
                        item=dict(type=kind, id=ident, content=[
                            dict(type="text" if kind == "UserMessage" else "Text", text=text)
                        ], **extra))
        return ident, at

    def finish(self, text):
        ident, at = self.item("AgentMessage", text, phase="final_answer")
        self.event("task_complete")
        return ident, at

    def write(self):
        self.path.write_text("".join(json.dumps(row) + "\n" for row in self.rows))

    def command(self, script, *args, **kwargs):
        return subprocess.run([str(SCRIPTS / script), *map(str, args)], text=True,
                              capture_output=True, **kwargs)

    def child(self, *args):
        return self.command("child-log-read.py", "--codex", self.home, self.cwd, THREAD, *args)

    def owner(self, *args):
        return self.command("owner-reply-check.sh", "--codex", self.home, self.cwd, *args)

    def test_screen_operation_words_are_scoped_to_operation_rows(self):
        spec = importlib.util.spec_from_file_location("launch", SCRIPTS / "epic-launch-codex.py")
        launch = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(launch)
        for mode in ("orca", "tmux"):
            def reason(rows, expected=None):
                raw = "\n".join(rows)
                if mode == "orca":
                    raw = json.dumps(dict(result=dict(terminal=dict(source="screen", tail=rows))))
                return launch.screen_reason(mode, raw, expected)

            status = "  GPT-6.2-Sol default · /work · Trust this folder?"
            footer = "  ← for agents · ? for shortcuts"
            self.assertEqual(reason(["›", status, footer]), "ready")
            for title in ("Trust this folder?", "esc to interrupt"):
                self.assertEqual(reason(["›", status, "  " + title, footer]), "ready")
            message = "Explain esc to interrupt and enter to confirm"
            self.assertEqual(reason(["› " + message, status, footer], message), "retained")
            self.assertEqual(reason(["Trust this folder?", "›", status, footer]), "skipped dialog")
            self.assertEqual(reason(["›", status, "", "Trust this folder?", footer]), "skipped dialog")
            self.assertEqual(reason(["›", status, "  • Working (2s • esc to interrupt)", footer]),
                             "skipped busy")

    def test_unindented_wrapped_title_is_not_read_as_a_dialog(self):
        spec = importlib.util.spec_from_file_location("launch", SCRIPTS / "epic-launch-codex.py")
        launch = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(launch)
        status = "  GPT-6.2-Sol default · /work · fix the"
        footer = "  ← for agents · ? for shortcuts"
        for mode in ("orca", "tmux"):
            def reason(rows, expected=None):
                raw = "\n".join(rows)
                if mode == "orca":
                    term = dict(source="screen", tail=rows)
                    if expected:
                        term["draft"] = expected
                    raw = json.dumps(dict(result=dict(terminal=term)))
                return launch.screen_reason(mode, raw, expected)

            for title in (["esc to cancel"], ["Trust this folder?"], ["press enter to confirm"],
                          ["esc to interrupt"], ["折り返した題名の", "esc to cancel"]):
                with self.subTest(mode=mode, title=title):
                    self.assertEqual(reason(["›", status, *title, footer]), "ready")
                    self.assertEqual(reason(["› reply", "", status, *title, footer], "reply"), "retained")
            # A dialog separated from the status block is still a dialog.
            self.assertEqual(reason(["›", status, "", "esc to cancel", footer]), "skipped dialog")

    def test_delivery_is_bound_to_selected_home_and_saved_thread(self):
        spec = importlib.util.spec_from_file_location("launch", SCRIPTS / "epic-launch-codex.py")
        launch = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(launch)
        _, at = self.start("exact prompt")
        self.write()
        since = self.rows[0]["timestamp"]
        args = (str(self.cwd), "tmux", "%5", since, "exact prompt", "fixture-terminal-process")
        foreground = ("fixture-terminal-process", self.home.resolve(), str(self.cwd))
        with patch.object(launch, "foreground", return_value=(*foreground, {self.path.resolve()})):
            self.assertEqual(launch.delivered(*args, str(self.home), THREAD), THREAD)
            self.assertFalse(launch.delivered(*args, str(self.home), OTHER))
            self.assertFalse(launch.delivered(*args, str(self.home / "other"), THREAD))
        with patch.object(launch, "foreground", return_value=(*foreground, set())):
            self.assertFalse(launch.delivered(*args, str(self.home), THREAD))

    def test_delivery_counts_exactly_one_new_input_across_turns(self):
        spec = importlib.util.spec_from_file_location("launch", SCRIPTS / "epic-launch-codex.py")
        launch = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(launch)
        self.start("exact prompt")
        self.finish("以前の返事")
        since = self.rows[-1]["timestamp"]
        self.start("exact prompt")
        self.finish("了解")
        self.start("<task-notification>完了</task-notification>")
        self.write()
        args = (str(self.cwd), "tmux", "%5", since, "exact prompt", "fixture-process")
        foreground = ("fixture-process", self.home.resolve(), str(self.cwd), {self.path.resolve()})
        with patch.object(launch, "foreground", return_value=foreground):
            self.assertEqual(launch.delivered(*args, str(self.home), THREAD), THREAD)
            self.item("UserMessage", "exact prompt")
            self.write()
            self.assertFalse(launch.delivered(*args, str(self.home), THREAD))

    def test_keepalive_windows_and_deduplication(self):
        for background in (False, True):
            with self.subTest(background=background):
                self.rows = self.rows[:1]
                self.turn = 0
                self.start("進めてください")
                at = self.event("token_count", info={
                    "total_token_usage": {"total_tokens": 100},
                    "last_token_usage": {"input_tokens": 80}})
                started = self.rows[0]["timestamp"]
                final, _ = self.finish(
                    f"作業待ち: job {started}\n状態: 作業報告 — 待機"
                    if background else "状態: 主の返事待ち — 確認")
                record = self.home / "record.json"
                data = dict(codex_home=str(self.home), worktree=str(self.cwd),
                            codex_thread_id=THREAD, stop_uuid=final,
                            turn_input=dict(codex_turn_id="1", session_id=THREAD),
                            turn_state=dict(value="作業報告", summary="待機",
                                            background_wait=dict(id="job", started_at=started)))
                record.write_text(json.dumps(data))
                self.write()
                args = ("background",) if background else ()
                prompt = self.command("child-log-read.py", "--keepalive-text", *args).stdout.rstrip("\n")
                def check(age, stop_deadline=1796001123):
                    return subprocess.run(
                        [sys.executable, "-B", str(SCRIPTS / "codex-session-read.py"),
                         "--keepalive", str(record), "background" if background else "stopped",
                         str(1795996800 + int(at[17:19]) + age), "43200", "150000", prompt,
                         *([] if background else [str(stop_deadline)])],
                        text=True, capture_output=True)
                for age, status in ((1499, 1), (1500, 0), (1799, 0), (1800, 1)):
                    result = check(age)
                    self.assertEqual(result.returncode, status, (age, result.stdout, result.stderr))
                self.assertEqual(check(1500).stdout.strip(), f"ok 1 {1795996800 + int(at[17:19]) + 1800}")
                if not background:
                    self.assertEqual(check(1500, 1795998400).stdout.strip(), "ok 1 1795998400")
                    record.write_text(json.dumps(dict(data, stop_uuid="wrong")))
                    self.assertEqual(check(1500).stdout.strip(), "no-transcript")
                    record.write_text(json.dumps(data))
                self.start(prompt)
                self.write()
                self.assertEqual(check(1500).stdout.strip(), "pending")
                prefix = "child-background-cache-keepalive" if background else "child-cache-keepalive"
                self.finish(f"[{prefix}] | 待ち: 確認 | 次: 待機")
                self.write()
                self.assertEqual(check(1799).stdout.strip(), "out-of-window")

    def test_child_log_preserves_real_stop_across_both_keepalives(self):
        _, input_at = self.start("進めてください")
        ident, _ = self.finish("状態: 作業報告 — 確認中")
        for extra, prefix in [((), "child-cache-keepalive"),
                              (("background",), "child-background-cache-keepalive")]:
            prompt = self.command("child-log-read.py", "--keepalive-text", *extra).stdout.rstrip("\n")
            self.start(prompt)
            self.finish(f"[{prefix}] | 待ち: 確認 | 次: 待機")
        self.write()
        other = self.sessions / f"rollout-other-{OTHER}.jsonl"
        other.write_text("broken unrelated rollout\n")
        run = self.child(str(self.turn))
        self.assertEqual(run.returncode, 0, run.stderr)
        result = json.loads(run.stdout)
        self.assertEqual(result["uuid"], ident)
        self.assertEqual(result["last_input_at"], input_at)
        self.assertTrue(result["turn_ended"])
        self.assertEqual(self.child("1").returncode, 1)
        self.assertEqual(self.child(str(self.turn), ident).stdout.strip(), str(self.path.resolve()))
        self.assertEqual(self.child(str(self.turn), "msg_wrong").returncode, 1)

    def test_last_request_excludes_reserved_turn_and_repeated_counts(self):
        self.start("進めてください")
        request_at = self.event("token_count", info={"total_token_usage": {"total_tokens": 100}})
        self.event("token_count", info={"total_token_usage": {"total_tokens": 100}})
        self.finish("作業中")
        prompt = self.command("child-log-read.py", "--keepalive-text").stdout.rstrip("\n")
        self.start(prompt)
        self.event("token_count", info={"total_token_usage": {"total_tokens": 200}})
        self.finish("待っています")
        self.write()
        run = subprocess.run(
            [sys.executable, str(SCRIPTS / "codex-session-read.py"), "--last-request",
             str(self.home), str(self.cwd), THREAD], text=True, capture_output=True
        )
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertEqual(run.stdout.strip(), str(1795996800 + int(request_at[17:19])))

    def test_only_full_reserved_prompts_are_excluded_from_owner_input(self):
        for args in ((), ("background",)):
            prompt = self.command("child-log-read.py", "--keepalive-text", *args).stdout.rstrip("\n")
            self.start(prompt)
            self.finish("待っています")
            self.write()
            self.assertEqual(self.owner(THREAD, "声かけです").returncode, 1)
            ident, _ = self.start(prompt + "追記")
            self.finish("了解")
            self.write()
            matches = self.owner("--locate", THREAD, "追記")
            self.assertEqual(matches.returncode, 0, matches.stderr)
            self.assertIn(ident, matches.stdout)
            self.assertIn("MATCHES=1", matches.stdout)
            self.rows = self.rows[:1]
            self.turn = 0

    def test_real_interrupt_breaks_keepalive_correspondence(self):
        self.start("作業して")
        self.finish("報告")
        prompt = self.command("child-log-read.py", "--keepalive-text").stdout.rstrip("\n")
        self.start(prompt)
        _, at = self.item("UserMessage", "続けて")
        ident, _ = self.finish("[child-cache-keepalive] | 待ち: 確認 | 次: 待機")
        self.write()
        result = json.loads(self.child(str(self.turn)).stdout)
        self.assertEqual(result["uuid"], ident)
        self.assertEqual(result["owner"], dict(at=at, text="続けて"))

    def test_late_tool_event_does_not_invalidate_current_conversation(self):
        self.start("進めてください")
        self.finish("作業報告")
        self.start("続けて")
        ident, _ = self.finish("作業完了")
        self.add("event_msg", type="item_completed", turn_id="1", thread_id=THREAD,
                 item=dict(type="McpToolCall", id="call_1", result="許容します"))
        self.write()
        run = self.child("2")
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertEqual(json.loads(run.stdout)["uuid"], ident)
        self.assertEqual(self.owner(THREAD, "許容します").returncode, 1)

    def test_owner_child_session_does_not_count_owner_input(self):
        # issue #1848: 子を起動する入力がある rollout では、本人入力も主の発言と数えない
        for launch in ("/develop #2 （エピック #1 の子。親ワークツリー /p から tmux で起動）",
                       "$develop oratta/repo#2 （エピック #1 の子。返事を受けて起動し直し）"):
            with self.subTest(launch=launch):
                self.rows = self.rows[:1]
                self.turn = 0
                self.start(launch)
                self.finish("了解")
                self.start("許容の前提で進めてください")
                self.finish("了解")
                self.write()
                run = self.owner(THREAD, "許容の前提")
                self.assertEqual(run.returncode, 2, run.stdout)
                self.assertIn("MATCHES=0", run.stdout)
                self.assertNotIn("MATCH:", run.stdout)
                self.assertEqual(self.owner("--locate", THREAD, "許容の前提").returncode, 2)

    def test_owner_quoted_launch_does_not_mark_child_session(self):
        # issue #1848: 起動の形を引用しただけの入力では子にしない（判定は入力の先頭の生の起動形式だけ）
        self.start("> /develop #2 （エピック #1 の子。親ワークツリー /p から tmux で起動） と送られてきた")
        self.finish("了解")
        self.start("許容の前提で進めてください")
        self.finish("了解")
        self.write()
        run = self.owner(THREAD, "許容の前提")
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertIn("MATCHES=1", run.stdout)

    def test_owner_locate_relay_and_excludes_non_owner_input(self):
        self.start("/develop #2 許容します")
        self.finish(URL)
        ident, at = self.start("今回の変更を\n許容します")
        self.finish("了解")
        for prompt in ("> 許容します", '「許容します」と引用しました',
                       "<task-notification>許容します</task-notification>",
                       "主の返事（親エピック #1）許容します"):
            self.start(prompt)
            self.finish("許容します")
        self.write()
        match = self.owner("--locate", THREAD, "変更を 許容します")
        self.assertEqual(match.returncode, 0, match.stderr)
        self.assertEqual(match.stdout, f"MATCH: {at} {ident} 今回の変更を 許容します\nMATCHES=1\n")
        # The owner's own /develop input counts, as it does in the Claude log.
        self.assertEqual(self.owner(THREAD, "許容します").stdout.count("MATCH:"), 2)
        self.assertEqual(self.owner(THREAD, "一致なし").returncode, 1)
        self.start("もう一度許容します")
        self.write()
        self.assertIn("MATCHES=3", self.owner(THREAD, "許容します").stdout)

    def test_owner_develop_input_between_quoted_inputs_counts(self):
        for command in ("/develop", "$develop", "<command-name>/develop</command-name>\n<command-args>"):
            with self.subTest(command=command):
                self.rows = self.rows[:1]
                self.turn = 0
                self.start("> マージしてよい")
                self.finish("了解")
                ident, at = self.start(f"{command} 2 変更を許容します")
                self.finish("マージしてよい")
                self.start("「マージしてよい」")
                self.finish("了解")
                self.write()
                match = self.owner("--locate", THREAD, "変更を許容します")
                self.assertEqual(match.returncode, 0, match.stdout + match.stderr)
                self.assertIn(f"MATCH: {at} {ident} ", match.stdout)
                self.assertIn("MATCHES=1", match.stdout)
                # A reply the owner never typed is still not an approval.
                check = self.owner(THREAD, "マージしてよい")
                self.assertEqual(check.returncode, 1, check.stdout)

    def test_missing_duplicate_wrong_cwd_and_damaged_rollout(self):
        self.start("許容します")
        self.finish("了解")
        self.write()
        self.assertEqual(self.owner(OTHER, "許容します").returncode, 2)
        self.assertEqual(self.command("owner-reply-check.sh", "--codex", self.home,
                                      self.cwd / "wrong", THREAD, "許容します").returncode, 2)
        duplicate = self.sessions / f"rollout-copy-{THREAD}.jsonl"
        duplicate.write_bytes(self.path.read_bytes())
        self.assertEqual(self.owner(THREAD, "許容します").returncode, 2)
        duplicate.unlink()
        with self.path.open("a") as handle:
            handle.write("{broken\n")
        self.assertEqual(self.owner(THREAD, "許容します").returncode, 2)

    def test_owner_excerpt_must_be_contiguous_and_outside_quotes(self):
        for text in ("引用した文は `許容します` です", "許容「別の発言」します",
                     "変更を\n> 許容します\n進めます"):
            self.start(text)
            self.finish("了解")
        self.write()
        for excerpt in ("許容します", "変更を 進めます"):
            check = self.owner(THREAD, excerpt)
            self.assertEqual(check.returncode, 1, check.stdout + check.stderr)
        ident, _ = self.start("「前の発言」を読みました。\n今回の変更を\n許容します")
        self.finish("了解")
        self.write()
        check = self.owner("--locate", THREAD, "変更を 許容します")
        self.assertEqual(check.returncode, 0, check.stderr)
        self.assertIn(f"{ident} 「前の発言」を読みました。 今回の変更を 許容します", check.stdout)

    def test_code_blocks_do_not_authorize_approval(self):
        for text in ("例:\n\n    マージしてよい",
                     "例:\n\n\tマージしてよい",
                     "```text\n```python\nマージしてよい\n````` "):
            self.start(text)
            self.finish("了解")
        self.write()
        for args in ((), ("--locate",)):
            check = self.owner(*args, THREAD, "マージしてよい")
            self.assertEqual(check.returncode, 1, check.stdout + check.stderr)

    def test_child_reads_final_answer_after_visible_commentary(self):
        self.start("作業を始めて")
        self.item("AgentMessage", URL, phase="commentary")
        final_id, _ = self.finish("状態: 主の返事待ち — 確認")
        self.write()
        child = self.child("1")
        self.assertEqual(child.returncode, 0, child.stderr)
        self.assertEqual(json.loads(child.stdout)["uuid"], final_id)

    def test_epic_denylist_finds_codex_owner_words_with_codex_option(self):
        self.start("作業を始めて")
        self.finish(URL)
        ident, _ = self.start("今後のエピックでも子を足すのは任せる")
        self.finish("了解")
        self.write()
        presets = self.home / "presets"
        env = dict(os.environ, DEV_WORKFLOW_DENYLIST_PRESET_DIR=str(presets))
        env.pop("EPIC_DENYLIST_FILE", None)
        args = ("allow", "add-child", "--standing", "--said", "子を足すのは任せる", "--session", THREAD)
        without = self.command("epic-denylist.sh", *args, env=env)
        self.assertEqual(without.returncode, 2, without.stderr)
        self.assertFalse((presets / "default.txt").exists())
        done = self.command("epic-denylist.sh", *args, "--codex", self.home, self.cwd, env=env)
        self.assertEqual(done.returncode, 0, done.stderr)
        text = (presets / "default.txt").read_text()
        self.assertIn(f"主の発言: セッション {THREAD} / uuid {ident} — 子を足すのは任せる", text)
        self.assertNotIn("\nadd-child\t", "\n" + text)

    def test_located_codex_event_id_is_the_input_item_id(self):
        self.start("作業を始めて")
        self.finish(URL)
        self.start("許容します")
        ident = "msg_actual_input-01"
        self.rows[-1]["payload"]["item"]["id"] = ident
        self.finish("了解")
        self.write()
        located = self.owner("--locate", THREAD, "許容します")
        self.assertEqual(located.returncode, 0, located.stderr)
        located_id = located.stdout.split()[2]
        self.assertEqual(located_id, ident)

    def test_unsupported_conversation_events_are_unreadable(self):
        self.turn = 1
        self.event("task_started")
        self.add("event_msg", type="user_message", message="許容します")
        self.event("task_complete")
        self.write()
        self.assertEqual(self.owner(THREAD, "許容します").returncode, 2)
        self.assertEqual(self.child("1").returncode, 1)

    def test_state_sync_tracks_input_terminal_and_ignores_old_turn(self):
        record = self.home / "child.json"
        record.write_text(json.dumps(dict(schema=1, epic="a/b#1", repo="a/b", number=2,
                                          child="a/b#2", status="running", stop="", launcher="tmux",
                                          parent_worktree=str(self.home), worktree=str(self.cwd),
                                          child_cli="codex", codex_home=str(self.home),
                                          codex_thread_id=THREAD)))
        def sync(turn):
            run = self.command("epic-child-state.sh", "--sync-codex", record, turn,
                               env={**os.environ, "EPIC_STATE_LOCK_TIMEOUT": "0"})
            self.assertEqual(run.returncode, 0, run.stderr)
            return json.loads(record.read_text())

        self.start("/develop #2 （エピック #1 の子。着手）")
        self.finish("状態: 作業報告 — 開始")
        self.write()
        first = sync("1")
        self.assertEqual(first["turn_input"]["sender"], "startup")
        self.assertEqual(first, sync("1"))
        self.start("<task-notification>完了</task-notification>")
        self.finish("状態: 主の返事待ち — 確認")
        self.write()
        second = sync("2")
        self.assertEqual(second["turn_input"]["sender"], "startup")
        self.assertEqual(second["turn_state"]["generation"], 2)
        self.assertEqual(second, sync("1"))
        self.start("/develop の手順どおり進めて")
        self.finish("状態: 作業報告 — 進行")
        self.start("<task-notification>親の同期前に完了</task-notification>")
        self.finish("状態: 主の返事待ち — 確認")
        self.write()
        missed_owner = sync("4")
        self.assertEqual(missed_owner["turn_input"]["sender"], "owner")
        self.start("/develop の手順どおり進めて")
        self.item("AgentMessage", "状態: 完了 — 確認", phase="final_answer")
        self.write()
        third = sync("5")
        self.assertEqual(third["turn_input"]["sender"], "owner")
        self.assertIsNone(third["turn_state"])
        self.event("task_complete")
        self.write()
        completed = sync("5")
        self.assertEqual(completed["turn_state"]["value"], "完了")
        self.assertEqual(completed, sync("5"))

        self.start("続けて")
        self.finish("状態: 完了 — 別 worker")
        self.rows[-2]["payload"]["thread_id"] = OTHER
        self.write()
        run = self.command("epic-child-state.sh", "--sync-codex", record, "6")
        self.assertEqual(run.returncode, 2, run.stderr)
        self.assertEqual(json.loads(record.read_text()), completed)


if __name__ == "__main__":
    unittest.main()
