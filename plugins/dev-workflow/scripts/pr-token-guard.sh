#!/usr/bin/env bash
# PreToolUse hook（matcher: Agent|SendMessage）: サブエージェントを起こす・再開する前に、記録先の PR トークンを測る（#2076）。
#
# 本体が毎回手順書を読み直して pr-token-measure.sh を叩く代わりに、この hook が測る。
#   - description（SendMessage は会話記録の、宛先と同じ name の最後の Agent 呼び出しの description）に `#N` が無い → 通す
#   - 入力ファイルは <git common dir>/dev-workflow/pr-token-inputs/ から 2 段で探す。まず description の番号 N ごとに
#     <N>.json を見て、中の record が N と一致する最初のものを使う。無ければ同じディレクトリの <数字>.json のうち、
#     ファイル名と record が一致し、numbers に description のどれかの番号があるものを集め、記録先がちょうど 1 つなら
#     それを使い、2 つ以上なら測れない扱いにする。使う入力ファイルの numbers を集計に、record を上限の読み先に、
#     repo を取得先に、codex_homes・session_records を計測に使う。repo が `gh repo view` の値と違えば測れない扱いにする
#     （gh が失敗したら入力ファイルの値）
#   - 無ければ repo は `gh repo view --json nameWithOwner --jq .nameWithOwner`、集計は description の全番号、
#     上限は `(#N)` の N、番号が 1 つならその番号、括弧なしで 2 つ以上なら上限のコメントのある番号の最新値の最小
#   - 上限は読み先の記録先の、投稿者が OWNER・MEMBER・COLLABORATOR の最新の `PR トークン上限: <値>` を --cap で渡す
#     （epic-cap-raise.sh と同じ絞り方）。無ければ --cap を省く
#     （pr-token-budget.sh が DEV_WORKFLOW_PR_TOKEN_CAP → モデル別の既定の順で解決する）
#   - pr-token-measure.sh が exit 2 → この hook も exit 2（stderr の理由が本体に返り、起動・再開が止まる）
#   - 入力ファイルの numbers に record が無ければ record を足して測る。repo が owner/name の形でなければ測れない扱い
#   - exit 0 → exit 0。exit 1・repo を解決できない・上限のコメントを読めない・gh を起動できない・SendMessage の
#     会話記録を読めない → 止めずに exit 0 で、
#     測れなかった旨と理由を additionalContext に差し込む（本体は pr-token-budget.md の exit 1 の扱いで記録先にコメントする）
# 入力ファイルは本体が pr-token-inputs.sh で書く。書く時機・守備範囲の正本は skills/develop/references/pr-token-budget.md。
# python3 が無い・入力が読めないときは何もせず通す（fail-open）。
set -uo pipefail

command -v python3 >/dev/null 2>&1 || exit 0
here="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"

PY_SRC=""
IFS= read -r -d '' PY_SRC <<'PY' || true
import json, os, re, subprocess, sys

here = sys.argv[1]

def out_context(msg):
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": msg}},
                     ensure_ascii=False))
    sys.exit(0)

try:
    payload = json.load(sys.stdin)
except Exception:
    sys.exit(0)
if not isinstance(payload, dict):
    sys.exit(0)
tool = payload.get("tool_name")
inp = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
cwd = payload.get("cwd") if isinstance(payload.get("cwd"), str) and payload.get("cwd") else os.getcwd()

def agent_description(name, transcript):
    # 会話記録の、同じ name を持つ最後の Agent 呼び出しの description。読めたが無ければ ""、読めなければ None
    found = ""
    try:
        with open(transcript, encoding="utf-8") as f:
            for line in f:
                if '"Agent"' not in line:
                    continue
                try:
                    row = json.loads(line)
                except Exception:
                    continue
                content = ((row.get("message") or {}).get("content")) if isinstance(row, dict) else None
                if not isinstance(content, list):
                    continue
                for c in content:
                    if isinstance(c, dict) and c.get("type") == "tool_use" and c.get("name") == "Agent":
                        ci = c.get("input") or {}
                        if isinstance(ci, dict) and ci.get("name") == name and isinstance(ci.get("description"), str):
                            found = ci["description"]
    except Exception:
        return None
    return found

if tool == "Agent":
    desc = inp.get("description") if isinstance(inp.get("description"), str) else ""
elif tool == "SendMessage":
    to = inp.get("to") if isinstance(inp.get("to"), str) else ""
    tp = payload.get("transcript_path") if isinstance(payload.get("transcript_path"), str) else ""
    if not to:
        sys.exit(0)
    desc = agent_description(to, tp) if tp else None
    if desc is None:
        out_context(f"PR トークンを測れなかった（SendMessage の宛先 {to}）: 会話記録 {tp} を読めない。"
                    "pr-token-budget.md の exit 1 の扱いどおり記録先にコメントする")
else:
    sys.exit(0)

nums = []
for m in re.finditer(r"#(\d+)(?!\d)", desc):
    n = int(m.group(1))
    if n not in nums:
        nums.append(n)
if not nums:
    sys.exit(0)
paren = re.search(r"\(#(\d+)\)", desc)

def run(cmd):
    try:
        return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    except OSError as e:
        # gh・git が PATH に無いときも、既存の分岐（repo を解決できない・コメントを読めない）で理由を差し込む
        return subprocess.CompletedProcess(cmd, 127, "", f"{cmd[0]} を起動できない: {e}")

try:
    r = run(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"])
    common = r.stdout.strip() if r.returncode == 0 else ""
except Exception:
    common = ""
if not common:
    out_context(f"PR トークンを測れなかった（{desc}）: 作業ディレクトリ {cwd} が git リポジトリでない。"
                "pr-token-budget.md の exit 1 の扱いどおり記録先にコメントする")

inputs = None
d = os.path.join(common, "dev-workflow", "pr-token-inputs")
for n in nums:
    # description の番号の名前のファイルだけを読み、中の record がその番号と一致するものだけを使う
    try:
        with open(os.path.join(d, f"{n}.json"), encoding="utf-8") as f:
            cand = json.load(f)
    except Exception:
        continue
    if isinstance(cand, dict) and type(cand.get("record")) is int and cand["record"] == n \
            and isinstance(cand.get("numbers"), list):
        inputs = cand
        break

def fail(reason):
    out_context(f"PR トークンを測れなかった（{desc}）: {reason}。"
                "pr-token-budget.md の exit 1 の扱いどおり記録先にコメントする")

if inputs is None:
    # 2 段目: ファイル名と record が一致し、numbers に description の番号がある入力ファイルを探す（PR 番号から記録先を引く）
    found = {}
    try:
        names = os.listdir(d)
    except Exception:
        names = []
    for name in sorted(names):
        m = re.fullmatch(r"(\d+)\.json", name)
        if not m:
            continue
        try:
            with open(os.path.join(d, name), encoding="utf-8") as f:
                cand = json.load(f)
        except Exception:
            continue
        if not (isinstance(cand, dict) and type(cand.get("record")) is int and cand["record"] == int(m.group(1))
                and isinstance(cand.get("numbers"), list)):
            continue
        if any(type(x) is int and x in nums for x in cand["numbers"]):
            found[cand["record"]] = cand
    if len(found) == 1:
        inputs = next(iter(found.values()))
    elif len(found) >= 2:
        hit = [n for n in nums if sum(1 for c in found.values() if n in c["numbers"]) >= 2]
        n = hit[0] if hit else nums[0]
        fail(f"#{n} が複数の記録先（{sorted(found)}）の入力ファイルにある")

homes, session_records = [], ""
if inputs is not None:
    repo = inputs.get("repo") if isinstance(inputs.get("repo"), str) else ""
    measured = [n for n in inputs.get("numbers") if isinstance(n, int)]
    cap_from = [inputs["record"]] if isinstance(inputs.get("record"), int) else []
    homes = [h for h in (inputs.get("codex_homes") or []) if isinstance(h, str) and h]
    if isinstance(inputs.get("session_records"), str):
        session_records = inputs["session_records"]
    if not repo or not measured or not cap_from:
        fail("入力ファイルに repo・numbers・record が揃っていない")
    if inputs["record"] not in measured:
        # 手で書き換えた入力ファイルでも、記録先そのものの消費は数え落とさない
        measured.append(inputs["record"])
    r = run(["gh", "repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner"])
    actual = r.stdout.strip() if r.returncode == 0 else ""
    if actual and actual.lower() != repo.lower():
        fail(f"入力ファイルの repo（{repo}）が作業ディレクトリのリポジトリ（{actual}）と違う")
    pick_min = False
else:
    r = run(["gh", "repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner"])
    repo = r.stdout.strip() if r.returncode == 0 else ""
    if not repo:
        fail("repo を解決できない（gh repo view が失敗）")
    measured = nums
    if paren:
        cap_from, pick_min = [int(paren.group(1))], False
    else:
        cap_from, pick_min = nums, len(nums) >= 2

if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repo) or ".." in repo:
    fail(f"repo（{repo}）が owner/name の形でない")

caps = []
for n in cap_from:
    r = run(["gh", "api", "--paginate", "--slurp", f"repos/{repo}/issues/{n}/comments"])
    if r.returncode != 0:
        fail(f"#{n} のコメントを読めない")
    try:
        pages = json.loads(r.stdout or "[]")
        comments = [c for p in pages for c in (p if isinstance(p, list) else [p])]
    except Exception:
        fail(f"#{n} のコメントを読めない")
    latest = None
    for c in comments:
        if not isinstance(c, dict) or c.get("author_association") not in ("OWNER", "MEMBER", "COLLABORATOR"):
            continue
        body = c.get("body") or ""
        m = re.fullmatch(r"PR トークン上限: ([0-9]+)", body.split("\n", 1)[0].strip())
        if m:
            latest = int(m.group(1))
    if latest is not None:
        caps.append(latest)
cap = (min(caps) if caps else None) if pick_min else (caps[0] if caps else None)

cmd = ["bash", os.path.join(here, "pr-token-measure.sh"), "--repo", repo]
if cap is not None:
    cmd += ["--cap", str(cap)]
for h in homes:
    cmd += ["--codex-home", h]
if session_records:
    cmd += ["--session-records", session_records]
cmd += [str(n) for n in measured]
r = run(cmd)
if r.returncode == 2:
    sys.stderr.write(f"[dev-workflow pr-token-guard] PR トークン上限を超えた（{desc}）。起こさず止まり、"
                     f"pr-token-budget.md の exit 2 の扱いに従う。計測: {r.stdout.strip()}\n")
    sys.exit(2)
if r.returncode != 0:
    err = (r.stderr or "").strip().splitlines()
    fail("pr-token-measure.sh が exit " + str(r.returncode) + (": " + err[-1] if err else ""))
sys.exit(0)
PY

python3 -I -c "$PY_SRC" "$here"
exit $?
