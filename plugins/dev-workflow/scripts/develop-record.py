#!/usr/bin/env python3
"""develop で回した作業の実績を、記録先に 1 行（`develop 実績: ` ＋ 1 行の JSON）で残す。

  develop-record.py write --repo <owner/repo> --record <記録先番号> --pr <最後の PR の URL>

呼ぶのは、記録先を閉じる PR（最初の参照が Closes / Fixes）のマージを見届けた develop の本体（ループの終わり。
記録先が Draft PR ならその PR 自身の番号と URL）と、completed で閉じた子を受けたエピックの親（epic-loop.md 手順 4）。
区切りの PR（最初の参照が Refs）のマージでは呼ばない。

出力と exit:
  written <コメントの URL>  exit 0 — 1 件投稿した
  skipped                   exit 0 — 記録先に `develop 実績: ` のコメントが既にある（何も投稿しない。書き直さない）
  （stderr に理由）         exit 1 — 引数の誤り・最後の PR がマージされていない・記録先のコメントを読めない・投稿に失敗

鍵（固定。足すときも v は上げない）: v repo record epic merged_at prs estimate_lines experiences impl_lines
total_lines pr_count tokens_main tokens_sub tokens_codex active_sec idle_sec idle_count spec_reviews pr_reviews splits
harness_sha owner_messages。
取れなかった値は 0 にせず文字列 "欠測" を書く。
harness_sha は書いた時点のハーネスの版（40 桁）。読み込まれたプラグインの根が <設定のフォルダ>/plugins/cache/<marketplace>/<plugin>/<短い SHA>
なら known_marketplaces.json の source（GitHub）で gh api repos/<repo>/commits/<短い SHA> を引き、そうでなく根が git の
作業ツリーの中なら HEAD。どちらでも 40 桁の 16 進が決まらなければ "欠測"。設定のフォルダは CLAUDE_CONFIG_DIR → ~/.claude。
owner_messages は合う行（tokens_main と同じ条件。gitBranch・cwd の無い行は同じファイルで前のいちばん近い両方を持つ行の値）の
うち主の発言の数（owner-reply-check.sh の [A]・[B] と同じ判定）。セッションのファイルごとに最初の人の入力が主の発言として
数えた行なら 1 を引く。合う行に origin.kind が channel の行があれば "欠測"。
作業ディレクトリは --repo の clone か worktree の中であることを前提にする。origin が --repo と違う、または
リポジトリの中でないときは、会話ログと pr-token-measure.sh 由来の値（tokens_*・active_sec・idle_sec・idle_count）を
全部 "欠測" にし、GitHub から取れる値は書く。
会話ログの場所は CLAUDE_PROJECTS_DIR → CLAUDE_CONFIG_DIR/projects → ~/.claude/projects の順（pr-token-budget.sh と同じ）。
DEVELOP_RECORD_MEASURE_CMD は pr-token-measure.sh の代わりに呼ぶコマンド（テスト用）。
正本: specs/dev-workflow-develop-record.md
"""
import argparse
import glob
import json
import os
import re
import subprocess
import sys
from datetime import datetime

sys.dont_write_bytecode = True

PREFIX = "develop 実績: "
MISSING = "欠測"
IDLE_GAP = 600
SPLIT_WORDS = ["待ち", "実装の差分", "main の変更", "PR トークン上限", "段の切れ目"]
HERE = os.path.dirname(os.path.abspath(__file__))
THRESHOLDS = os.path.join(HERE, "..", "references", "pr-split-thresholds.json")
NAME = r"(?!\.\.?/)[A-Za-z0-9_.-]+"
PR_URL = re.compile(rf"^https://github\.com/({NAME}/(?!\.\.?/)[A-Za-z0-9_.-]+)/pull/(\d+)/?$")
TRUSTED = ("OWNER", "MEMBER", "COLLABORATOR")


class GhError(Exception):
    pass


def gh(endpoint, paginate=False):
    cmd = ["gh", "api"] + (["--paginate", "--slurp"] if paginate else []) + [endpoint]
    try:
        p = subprocess.run(cmd, capture_output=True, text=True)
    except FileNotFoundError:
        raise GhError("gh not found")
    if p.returncode != 0:
        raise GhError(p.stderr.strip() or f"gh exited {p.returncode}")
    try:
        data = json.loads(p.stdout)
    except ValueError:
        raise GhError(f"cannot parse the output of {endpoint}")
    if paginate:
        return [x for page in data for x in (page if isinstance(page, list) else [page])]
    return data


def first_line(body):
    return (body or "").split("\n", 1)[0].rstrip("\r")


def comments(repo, number):
    return [c for c in gh(f"repos/{repo}/issues/{number}/comments?per_page=100", paginate=True) if isinstance(c, dict)]


def trusted(cs):
    """書き手が OWNER・MEMBER・COLLABORATOR のコメントだけ（公開 issue には誰でも書けるため）。"""
    return [c for c in cs if c.get("author_association") in TRUSTED]


def has_record(cs):
    return any(first_line(c.get("body")).startswith(PREFIX) for c in cs)


def origin_repo():
    """作業ディレクトリの origin の owner/repo（小文字）と git common dir。取れなければ (None, None)。"""
    try:
        url = subprocess.run(["git", "remote", "get-url", "origin"], capture_output=True, text=True, timeout=10)
        common = subprocess.run(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"],
                                capture_output=True, text=True, timeout=10)
    except Exception:
        return None, None
    if url.returncode != 0 or common.returncode != 0 or not common.stdout.strip():
        return None, None
    m = re.search(r"[:/]([^/:\s]+/[^/\s]+?)(?:\.git)?/?$", url.stdout.strip())
    if not m:
        return None, None
    return m.group(1).lower(), os.path.realpath(common.stdout.strip())


def config_dir():
    return os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")


def projects_dir():
    if os.environ.get("CLAUDE_PROJECTS_DIR"):
        return os.environ["CLAUDE_PROJECTS_DIR"]
    return os.path.join(config_dir(), "projects")


SHA40 = re.compile(r"[0-9a-f]{40}")  # fullmatch で使う


def harness_sha():
    """書いた時点のハーネスの版（40 桁）。決まらなければ欠測。"""
    root = os.path.realpath(os.path.join(HERE, ".."))
    cache = os.path.realpath(os.path.join(config_dir(), "plugins", "cache"))
    rel = os.path.relpath(root, cache)
    parts = rel.split(os.sep)
    if not rel.startswith("..") and len(parts) == 3 and re.fullmatch(r"[0-9a-fA-F]{4,40}", parts[2]):
        try:
            with open(os.path.join(config_dir(), "plugins", "known_marketplaces.json"), encoding="utf-8") as f:
                src = (json.load(f).get(parts[0]) or {}).get("source") or {}
            if src.get("source") != "github" or not re.fullmatch(rf"{NAME}/{NAME}", src.get("repo") or ""):
                return MISSING
            sha = gh(f"repos/{src['repo']}/commits/{parts[2]}").get("sha")
        except (OSError, ValueError, AttributeError, GhError):
            return MISSING
        return sha if isinstance(sha, str) and SHA40.fullmatch(sha) else MISSING
    try:
        p = subprocess.run(["git", "-C", root, "rev-parse", "HEAD"], capture_output=True, text=True, timeout=10)
    except Exception:
        return MISSING
    sha = p.stdout.strip()
    return sha if p.returncode == 0 and SHA40.fullmatch(sha) else MISSING


_repo_cache = {}


def repo_of(path):
    if path not in _repo_cache:
        rid = None
        if isinstance(path, str) and path and os.path.isdir(path):
            try:
                out = subprocess.run(["git", "-C", path, "rev-parse", "--path-format=absolute", "--git-common-dir"],
                                     capture_output=True, text=True, timeout=10)
                if out.returncode == 0 and out.stdout.strip():
                    rid = os.path.realpath(out.stdout.strip())
            except Exception:
                rid = None
        _repo_cache[path] = rid
    return _repo_cache[path]


def parse_ts(ts):
    try:
        return datetime.fromisoformat(ts.replace("Z", "+00:00")).timestamp()
    except Exception:
        return None


def usage_total(u):
    t = 0
    for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"):
        v = u.get(k)
        if isinstance(v, (int, float)) and not isinstance(v, bool):
            t += int(v)
    return t


# 主の発言の判定（owner-reply-check.sh の [A]・[B] と同じ。チャンネルの行は呼び出し側で欠測にする）
FORWARD_PREFIX = "Another Claude session sent a message"
OUTPUT_PREFIXES = ("<bash-stdout>", "<bash-stderr>", "<local-command-stdout>", "<local-command-stderr>")
RELAY_PREFIXES = ("主の返事（親エピック #", "親エピック #")
DISPATCH_ARGS = re.compile(r"<command-args>\s*(?:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#\d+\s*（エピック #\d+ の子。")


def body_ok(text):
    stripped = text.lstrip()
    if stripped.startswith(FORWARD_PREFIX) or "<teammate-message" in text:
        return False
    if stripped.startswith(OUTPUT_PREFIXES):
        return False
    if stripped.startswith(RELAY_PREFIXES) or DISPATCH_ARGS.search(text):
        return False
    return True


def queued_line(d):
    """[A] の行（途中に届いた主の queued_command）なら本文、そうでなければ None。"""
    if d.get("type") != "attachment" or d.get("isSidechain") is True or d.get("isMeta") is True:
        return None
    att = d.get("attachment")
    if not isinstance(att, dict) or att.get("type") != "queued_command" or att.get("commandMode") != "prompt":
        return None
    origin = att.get("origin")
    if not isinstance(origin, dict) or origin.get("kind") != "human":
        return None
    return att.get("prompt") if isinstance(att.get("prompt"), str) else None


def user_line(d):
    """type:"user" でサイドチェーン・isMeta・ツールの結果でなく、origin が無いか human の行か（本文の形は問わない）。"""
    if d.get("type") != "user" or d.get("isSidechain") is True or d.get("isMeta") is True:
        return False
    if "origin" in d and not (isinstance(d.get("origin"), dict) and d["origin"].get("kind") == "human"):
        return False
    content = (d.get("message") if isinstance(d.get("message"), dict) else {}).get("content")
    if isinstance(content, list) and any(isinstance(x, dict) and x.get("type") == "tool_result" for x in content):
        return False
    return True


def user_text(d):
    """user_line に当たり、本文が文字列かテキストだけの並びなら本文（他は None）。"""
    if not user_line(d):
        return None
    content = (d.get("message") if isinstance(d.get("message"), dict) else {}).get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list) and content and all(
            isinstance(x, dict) and x.get("type") == "text" and isinstance(x.get("text"), str) for x in content):
        return "\n".join(x["text"] for x in content)
    return None


def human_input(d):
    """セッションの最初の人の入力の候補か（転送・親の頭などの除外に当たってもよい。画像付きなど本文の形は問わない）。"""
    return queued_line(d) is not None or user_line(d)


def is_owner(d):
    q = queued_line(d)
    if q is not None:
        return body_ok(q)
    if d.get("isCompactSummary") is True:
        return False
    t = user_text(d)
    return t is not None and body_ok(t)


def is_channel(d):
    o = d.get("origin")
    if not isinstance(o, dict) and isinstance(d.get("attachment"), dict):
        o = d["attachment"].get("origin")
    return isinstance(o, dict) and o.get("kind") == "channel"


def from_transcripts(branches, repo_id):
    """(tokens_main, active_sec, idle_sec, idle_count, owner_messages)。応答が無ければ欠測。"""
    root = projects_dir()
    paths = glob.glob(os.path.join(root, "*", "*.jsonl")) + glob.glob(os.path.join(root, "*", "*", "subagents", "*.jsonl"))
    needles = [json.dumps(b) for b in branches]
    main = {}
    times = {}
    owner = 0
    channel = False
    for path in paths:
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            continue
        if not any(n in text for n in needles):
            continue
        ctx = None  # 直前の gitBranch と cwd の両方を持つ行の (gitBranch, cwd)
        first_seen = False
        # JSONL の行は \n だけで割る（splitlines は本文の U+2028 などでも割り、JSON を途中で切る）
        for line in text.split("\n"):
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if not isinstance(d, dict):
                continue
            if isinstance(d.get("gitBranch"), str) and isinstance(d.get("cwd"), str):
                ctx = (d["gitBranch"], d["cwd"])
            # 主の発言（サイドチェーンでない合う行）
            if d.get("type") in ("user", "attachment") and d.get("isSidechain") is not True:
                first = False
                if not first_seen and human_input(d):
                    first_seen = first = True
                here = (d["gitBranch"], d["cwd"]) if isinstance(d.get("gitBranch"), str) and isinstance(d.get("cwd"), str) else ctx
                if here is not None and here[0] in branches and repo_of(here[1]) == repo_id:
                    if is_channel(d):
                        channel = True
                    elif is_owner(d) and not first:
                        owner += 1
                continue
            if d.get("type") != "assistant" or d.get("gitBranch") not in branches:
                continue
            if repo_of(d.get("cwd")) != repo_id:
                continue
            msg = d.get("message") if isinstance(d.get("message"), dict) else {}
            key = d.get("requestId") or msg.get("id") or d.get("uuid") or line
            ts = parse_ts(d.get("timestamp") or "")
            if ts is not None:
                times.setdefault(key, ts)
            if not d.get("isSidechain") and isinstance(msg.get("usage"), dict):
                main[key] = usage_total(msg["usage"])
    tokens = sum(main.values()) if main else MISSING
    owner_messages = owner if main and not channel else MISSING
    if not times:
        return tokens, MISSING, MISSING, MISSING, owner_messages
    ordered = sorted(times.values())
    active = idle = count = 0
    for a, b in zip(ordered, ordered[1:]):
        gap = b - a
        if gap <= IDLE_GAP:
            active += gap
        else:
            idle += gap
            count += 1
    return tokens, int(round(active)), int(round(idle)), count, owner_messages


def measure(repo, record):
    """(tokens_sub, tokens_codex)。"""
    cmd = os.environ.get("DEVELOP_RECORD_MEASURE_CMD") or os.path.join(HERE, "pr-token-measure.sh")
    try:
        p = subprocess.run([cmd, "--repo", repo, str(record)], capture_output=True, text=True)
    except OSError:
        return MISSING, MISSING
    if p.returncode not in (0, 2):
        return MISSING, MISSING
    try:
        d = json.loads(p.stdout.strip().splitlines()[-1])
    except (ValueError, IndexError):
        return MISSING, MISSING

    def num(v):
        return v if isinstance(v, int) and not isinstance(v, bool) else MISSING
    sub = num(d.get("claude_tokens"))
    codex = num(d.get("codex_tokens"))
    if not (isinstance(d.get("unresolved"), int) and d["unresolved"] == 0) or d.get("unattributed", 0) != 0:
        sub = MISSING
    if not (isinstance(d.get("codex_unresolved"), int) and d["codex_unresolved"] == 0):
        codex = MISSING
    return sub, codex


def write(a):
    m = PR_URL.match(a.pr)
    if not m:
        print(f"develop-record: --pr is not a pull request URL: {a.pr}", file=sys.stderr)
        return 1
    if not re.match(rf"^{NAME}/(?!\.\.?$)[A-Za-z0-9_.-]+$", a.repo):
        print(f"develop-record: --repo needs <owner>/<repo>: {a.repo}", file=sys.stderr)
        return 1
    repo, record = a.repo, a.record
    try:
        cs = trusted(comments(repo, record))
    except GhError as e:
        print(f"develop-record: cannot read the comments of {repo}#{record}: {e}", file=sys.stderr)
        return 1
    if has_record(cs):
        print("skipped")
        return 0
    try:
        last = gh(f"repos/{m.group(1)}/pulls/{m.group(2)}")
    except GhError as e:
        print(f"develop-record: cannot read {a.pr}: {e}", file=sys.stderr)
        return 1
    if not last.get("merged_at"):
        print(f"develop-record: {a.pr} はマージされていない（何も投稿しない）", file=sys.stderr)
        return 1

    # 区切りの PR とそのきっかけ
    splits = {w: 0 for w in SPLIT_WORDS}
    split_urls = []
    for c in cs:
        body = c.get("body") or ""
        if not first_line(body).startswith("PR の区切り:"):
            continue
        for ln in body.split("\n")[1:]:
            ln = ln.strip()
            if ln.startswith("PR:"):
                split_urls.append(ln[3:].strip())
            elif ln.startswith("きっかけ:"):
                for w in re.split(r"[、,]", ln[len("きっかけ:"):]):
                    w = w.strip()
                    if w:
                        splits[w] = splits.get(w, 0) + 1

    prs_ok = True
    prs = []  # (url, repo, number, head)
    last_url = last.get("html_url") or a.pr.rstrip("/")
    for u in split_urls:
        sm = PR_URL.match(u)
        if not sm or u.rstrip("/") == last_url:
            continue
        if sm.group(1).lower() != repo.lower():
            print(f"develop-record: 別のリポジトリの区切りの PR を捨てた: {u}", file=sys.stderr)
            continue
        try:
            sp = gh(f"repos/{sm.group(1)}/pulls/{sm.group(2)}")
        except GhError:
            prs_ok = False
            continue
        if sp.get("merged_at") and all(p[0] != u.rstrip("/") for p in prs):
            prs.append((sp.get("html_url") or u.rstrip("/"), sm.group(1), sm.group(2), (sp.get("head") or {}).get("ref")))
    prs.append((last_url, m.group(1), m.group(2), (last.get("head") or {}).get("ref")))

    # 行数
    try:
        with open(THRESHOLDS, encoding="utf-8") as f:
            exclude = [re.compile(x) for x in json.load(f)["exclude"]]
    except Exception:
        exclude = None
    impl = total = 0
    lines_ok = prs_ok and exclude is not None
    for _, prepo, num, _ in prs:
        if not lines_ok:
            break
        try:
            files = gh(f"repos/{prepo}/pulls/{num}/files?per_page=100", paginate=True)
        except GhError:
            lines_ok = False
            break
        for fobj in files:
            n = int(fobj.get("additions") or 0) + int(fobj.get("deletions") or 0)
            total += n
            if not any(x.search(fobj.get("filename") or "") for x in exclude):
                impl += n

    # 記録先の本文と親
    epic = None
    try:
        epic = gh(f"repos/{repo}/issues/{record}/parent").get("number")
        if not isinstance(epic, int) or isinstance(epic, bool):
            epic = MISSING
    except GhError as e:
        epic = None if "404" in str(e) else MISSING
    estimate = experiences = MISSING
    try:
        body = gh(f"repos/{repo}/issues/{record}").get("body") or ""
        # 行頭の箇条書きの印・行全体を囲む backtick・全角コロンを許す
        sp = r"[^\S\r\n]"  # 改行以外の空白。値が空の行が次の行を読まないようにする
        head = rf"^{sp}*(?:[-*]{sp}+)?"
        em = re.search(head + rf"`?実装の見積もり[:：]{sp}*([0-9][0-9,]*){sp}*行", body, re.M)
        xm = re.search(head + rf"(`?)体験[:：]{sp}*(\S.*?)\1[^\S\n]*$", body, re.M)
        if em:
            estimate = int(em.group(1).replace(",", ""))
        if xm:
            experiences = len([x for x in xm.group(2).split("、") if x.strip()])
        elif epic is None:
            experiences = 1
    except GhError:
        pass

    spec_reviews = sum(1 for c in cs if first_line(c.get("body")).strip() in ("仕様レビュー: APPROVE", "仕様レビュー: REQUEST_CHANGES"))
    pr_reviews = 0 if prs_ok else MISSING
    for _, prepo, num, _ in prs:
        if pr_reviews == MISSING:
            break
        try:
            pr_reviews += sum(1 for c in comments(prepo, num) if first_line(c.get("body")).startswith("レビュー重量:"))
        except GhError:
            pr_reviews = MISSING

    # 会話ログと pr-token-measure.sh 由来の値
    tokens_main = tokens_sub = tokens_codex = active = idle = idle_count = owner_messages = MISSING
    origin, repo_id = origin_repo()
    if origin is not None and origin == repo.lower():
        tokens_sub, tokens_codex = measure(repo, record)
        branches = sorted({p[3] for p in prs if p[3]})
        if branches:
            tokens_main, active, idle, idle_count, owner_messages = from_transcripts(branches, repo_id)

    rec = {
        "v": 1, "repo": repo, "record": record, "epic": epic, "merged_at": last["merged_at"],
        "prs": [p[0] for p in prs],
        "estimate_lines": estimate, "experiences": experiences,
        "impl_lines": impl if lines_ok else MISSING, "total_lines": total if lines_ok else MISSING,
        "pr_count": len(prs) if prs_ok else MISSING,
        "tokens_main": tokens_main, "tokens_sub": tokens_sub, "tokens_codex": tokens_codex,
        "active_sec": active, "idle_sec": idle, "idle_count": idle_count,
        "spec_reviews": spec_reviews, "pr_reviews": pr_reviews, "splits": splits,
        "harness_sha": harness_sha(), "owner_messages": owner_messages,
    }
    line = PREFIX + json.dumps(rec, ensure_ascii=False, separators=(",", ":"))

    # 投稿の直前にもう一度確かめる（親と子が同時に書くのを防ぐ。短い競合は集計が早い 1 件だけを使う）
    try:
        if has_record(trusted(comments(repo, record))):
            print("skipped")
            return 0
    except GhError as e:
        print(f"develop-record: cannot read the comments of {repo}#{record}: {e}", file=sys.stderr)
        return 1
    try:
        p = subprocess.run(["gh", "api", "-X", "POST", f"repos/{repo}/issues/{record}/comments", "--input", "-"],
                           input=json.dumps({"body": line}, ensure_ascii=False), capture_output=True, text=True)
    except FileNotFoundError:
        print("develop-record: gh not found", file=sys.stderr)
        return 1
    if p.returncode != 0:
        print(f"develop-record: cannot post to {repo}#{record}: {p.stderr.strip()}", file=sys.stderr)
        return 1
    try:
        url = json.loads(p.stdout).get("html_url") or ""
    except ValueError:
        url = ""
    print(f"written {url}".rstrip())
    return 0


def main():
    ap = argparse.ArgumentParser(description="develop の実績の 1 行を記録先に残す")
    sub = ap.add_subparsers(dest="cmd", required=True)
    w = sub.add_parser("write")
    w.add_argument("--repo", required=True)
    w.add_argument("--record", required=True, type=int)
    w.add_argument("--pr", required=True)
    a = ap.parse_args()
    return write(a)


if __name__ == "__main__":
    sys.exit(main())
