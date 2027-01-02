#!/usr/bin/env bash
# エピックの子を開く直前に、プラグインを 1 回更新する（epic-launch-tmux.sh / epic-launch-orca.sh が呼ぶ）。
# 範囲は、このスクリプトを置いている dev-workflow と同じ marketplace と、そこから user スコープで入っている
# プラグインだけ。プラグインのキャッシュの外（開発中の置き場など）から読まれたときと、子が Codex のときは何もしない。
# 失敗しても時間切れでも exit 0（子の起動は続ける）。stdout には何も出さず、失敗は stderr に 1 行。
# 時間の上限（秒）は EPIC_PLUGIN_UPDATE_TIMEOUT（既定 60。排他の順番待ちを含む）。
[ "${EPIC_DISPATCH_CHILD_CLI:-claude}" != codex ] || exit 0
python3 - "${BASH_SOURCE[0]}" >&2 <<'PY' || echo "plugin update failed (the child is started anyway)" >&2
import fcntl, json, os, signal, subprocess, sys, tempfile, time
from pathlib import Path

config = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
try:
    market, plugin, _version = Path(sys.argv[1]).resolve().parents[1].relative_to(
        (config / "plugins/cache").resolve()).parts
except ValueError:
    sys.exit(0)


def give_up(why):
    print(f"plugin update failed (the child is started anyway): {why}")
    sys.exit(0)


try:
    deadline = time.monotonic() + float(os.environ.get("EPIC_PLUGIN_UPDATE_TIMEOUT") or 60)
    installed = json.loads((config / "plugins/installed_plugins.json").read_text())["plugins"]
    targets = [key for key, entries in installed.items()
               if key.endswith("@" + market) and any(e.get("scope") == "user" for e in entries)]
    # 排他はプロセスが終われば外れる flock。ファイルは消さない
    lock = open(config / "plugins/.epic-plugin-update.lock", "w")
    while True:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except BlockingIOError:
            if time.monotonic() >= deadline:
                give_up("timed out waiting for another update")
            time.sleep(0.2)

    commands = [["marketplace", "update", market]] + [["update", key, "--scope", "user"] for key in targets]
    for args in commands:
        what = "claude plugin " + " ".join(args)
        with tempfile.TemporaryFile("w+") as out:
            # 孫（git）まで止められるように別のプロセスグループで起こす
            proc = subprocess.Popen(["claude", "plugin", *args], stdin=subprocess.DEVNULL,
                                    stdout=out, stderr=out, start_new_session=True)
            try:
                code = proc.wait(timeout=max(0, deadline - time.monotonic()))
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
                give_up(f"{what} timed out")
            if code != 0:
                out.seek(0)
                lines = out.read().split("\n")
                last = next((l.strip() for l in reversed(lines) if l.strip()), "")
                # 1 つ失敗しても残りのプラグインは更新する
                print(f"plugin update failed (the child is started anyway): {what}: exit {code} {last}")
except (OSError, KeyError, ValueError) as error:
    give_up(error)
PY
exit 0
