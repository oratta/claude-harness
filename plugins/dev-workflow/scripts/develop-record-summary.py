#!/usr/bin/env python3
"""develop の実績の 1 行（`develop 実績: ` ＋ 1 行の JSON）を集計して 5 つの表を出す。

  develop-record-summary.py --repo <owner/repo> [--repo …] [--since YYYY-MM-DD] [--until YYYY-MM-DD]
                            [--harness-from <rev>] [--harness-to <rev>] [--harness-git <path>]
  develop-record-summary.py --records <file> [--repo …] [--since …] [--until …] [--harness-…]

入力は記録先のコメントの 1 行目が `develop 実績: ` のものだけ（`gh api --paginate --slurp
repos/<repo>/issues/comments` で読む）。--records を渡すと GitHub を読まず、ファイルの 1 行 1 記録を読み、
--repo は JSON の repo が一致する記録に絞る（--repo が無ければ全部）。会話ログは読まない。
期間は merged_at の UTC の日付で、--since・--until の両端を含む。
同じ (repo, record) が 2 件以上あれば、作成時刻のいちばん早い 1 件（--records ではファイルで先の 1 件）だけを使う。

表（この順）: 1. 実装の行数の帯ごとの本数と中央値 / 2. まとめた子の見込みとの差 / 3. 実装の倍率の分布 /
4. 今の 2 つの数字（epic-granularity-coefficients.json の merge_line_limit と pr-split-thresholds.json の
impl_lines_limit）と近くの帯の本数 / 5. 結果（帯ごとの仕様レビュー・PR レビュー・主の発言の中央値とマージ後の直しの合計）。
設定ファイルは読むだけで書き換えない。
中央値・25%・75% は昇順に並べた 0 始まりの位置 floor(件数 × p) の値（偶数件の中央値は上側）。0 件は `-`。

版の範囲: --harness-from / --harness-to（SHA かタグ。片方だけでもよい。to の既定は HEAD、from が無ければ to から辿れる
すべて。from 自身は含む）を渡すと、harness_sha がその範囲にある記録だけで表を出し、表の前に `版の範囲: <from>..<to>` を出す。
rev は --harness-git の作業ツリー（無ければこのスクリプトのある作業ツリー）で解き、解けなければ exit 1。範囲の外の記録は
黙って外し、harness_sha が無いか "欠測" の記録は `読み飛ばした: 版が分からない <件数> 件` に数える。範囲を渡さなければ
新しい鍵（harness_sha・owner_messages）の無い記録もそのまま使う。
マージ後の直し: --repo で読むとき、記録先と prs の各 PR の timeline の cross-referenced のうち、同じリポジトリの issue・PR で
作成が merged_at より後かつ 14 日以内のもの（記録先・prs・epic の番号を除く）を番号で重複なく数える。14 日たっていない・
timeline を読めない・--records で読んだ記録は "欠測"。「今」は DEVELOP_RECORD_SUMMARY_NOW（ISO 8601）で差し替えられる。

読み飛ばす行（理由ごとの件数を stderr に出す。終了コードは変えない）: JSON として読めない・v が 1 でない・
固定の鍵が欠けている・数であるべき値が数でも "欠測" でもない（harness_sha は 40 桁の 16 進か "欠測"）。
書き手と値の真偽は確かめない。
exit: 0 = 出した / 1 = 引数の誤り・GitHub を読めない・設定ファイルを読めない・版の範囲を解けない。
正本: specs/dev-workflow-develop-record.md
"""
import argparse
import json
import math
import os
import re
import subprocess
import sys
from datetime import datetime, timedelta, timezone

sys.dont_write_bytecode = True

PREFIX = "develop 実績: "
MISSING = "欠測"
NUMERIC = ["estimate_lines", "experiences", "impl_lines", "total_lines", "pr_count", "tokens_main",
           "tokens_sub", "tokens_codex", "active_sec", "idle_sec", "idle_count", "spec_reviews", "pr_reviews"]
FIXED = ["v", "repo", "record", "epic", "merged_at", "prs", "splits"] + NUMERIC
SHA40 = re.compile(r"[0-9a-fA-F]{40}")  # fullmatch で使う（$ は末尾の改行を通すため）
FIX_DAYS = 14
UNKNOWN_VERSION = "版が分からない"
BANDS = [0, 20, 50, 100, 200, 400, 800, 1600]
FEW = 20
HERE = os.path.dirname(os.path.abspath(__file__))
REF = os.path.join(HERE, "..", "references")


def is_num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def fmt(v):
    if v is None:
        return "-"
    if isinstance(v, str):
        return v
    return f"{int(round(v)):,}"


def band_index(lines):
    idx = 0
    for i, low in enumerate(BANDS):
        if lines >= low:
            idx = i
    return idx


def band_name(i):
    if i == 0:
        return f"{BANDS[1]} 未満"
    if i == len(BANDS) - 1:
        return f"{BANDS[i]:,} 以上"
    return f"{BANDS[i]:,}〜{BANDS[i + 1]:,}"


def quantile(values, p):
    if not values:
        return None
    s = sorted(values)
    return s[int(math.floor(len(s) * p))]


def total_tokens(r):
    parts = [r["tokens_main"], r["tokens_sub"], r["tokens_codex"]]
    return sum(parts) if all(is_num(x) for x in parts) else None


def check(rec):
    """記録として使えるなら None、使えなければ読み飛ばす理由を返す。"""
    if not isinstance(rec, dict):
        return "JSON として読めない"
    if rec.get("v") != 1 or isinstance(rec.get("v"), bool):
        return "v が 1 でない"
    if any(k not in rec for k in FIXED):
        return "鍵が欠けている"
    if not isinstance(rec["repo"], str) or not is_num(rec["record"]):
        return "数でも欠測でもない値"
    if not isinstance(rec["merged_at"], str) or len(rec["merged_at"]) < 10:
        return "数でも欠測でもない値"
    for k in NUMERIC:
        if not (is_num(rec[k]) or rec[k] == MISSING):
            return "数でも欠測でもない値"
    # 任意の鍵（issue #2073）。あれば形を確かめる
    if "harness_sha" in rec and not (rec["harness_sha"] == MISSING or
                                     (isinstance(rec["harness_sha"], str) and SHA40.fullmatch(rec["harness_sha"]))):
        return "数でも欠測でもない値"
    if "owner_messages" in rec and not (is_num(rec["owner_messages"]) or rec["owner_messages"] == MISSING):
        return "数でも欠測でもない値"
    return None


def parse_line(text):
    first = text.split("\n", 1)[0]
    if not first.startswith(PREFIX):
        return None, None
    try:
        rec = json.loads(first[len(PREFIX):])
    except ValueError:
        return None, "JSON として読めない"
    return rec, check(rec)


def load_file(path):
    out = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if line.strip():
                out.append((line, ""))
    return out


def load_github(repo, since):
    endpoint = f"repos/{repo}/issues/comments?per_page=100"
    if since:
        endpoint += f"&since={since}T00:00:00Z"
    try:
        p = subprocess.run(["gh", "api", "--paginate", "--slurp", endpoint], capture_output=True, text=True)
    except FileNotFoundError:
        raise SystemExit("develop-record-summary: gh not found")
    if p.returncode != 0:
        raise SystemExit(f"develop-record-summary: cannot read comments of {repo}: {p.stderr.strip()}")
    try:
        pages = json.loads(p.stdout)
    except ValueError:
        raise SystemExit(f"develop-record-summary: cannot parse comments of {repo}")
    items = [c for page in pages for c in (page if isinstance(page, list) else [page]) if isinstance(c, dict)]
    items.sort(key=lambda c: c.get("created_at") or "")
    return [(c.get("body") or "", c.get("created_at") or "") for c in items]


def collect(lines, wanted_repos, since, until, skipped, force_repo=None, versions=None):
    seen = set()
    out = []
    for text, _created in lines:
        rec, reason = parse_line(text)
        if rec is None and reason is None:
            continue
        if reason:
            skipped[reason] = skipped.get(reason, 0) + 1
            continue
        repo = force_repo or rec["repo"]
        if wanted_repos and repo not in wanted_repos:
            continue
        key = (repo, rec["record"])
        if key in seen:
            continue
        seen.add(key)
        day = utc_day(rec["merged_at"])
        if since and day < since:
            continue
        if until and day > until:
            continue
        if versions is not None:
            sha = rec.get("harness_sha")
            if not isinstance(sha, str) or not SHA40.fullmatch(sha):
                skipped[UNKNOWN_VERSION] = skipped.get(UNKNOWN_VERSION, 0) + 1
                continue
            if sha.lower() not in versions:
                continue
        rec = dict(rec)
        rec["_repo"] = repo
        out.append(rec)
    return out


def utc_day(merged_at):
    """merged_at の UTC の日付（YYYY-MM-DD）。時差の無い時刻は UTC とみなし、読めなければ先頭 10 字。"""
    try:
        t = datetime.fromisoformat(merged_at.replace("Z", "+00:00"))
    except (ValueError, AttributeError):
        return merged_at[:10]
    if t.tzinfo is None:
        t = t.replace(tzinfo=timezone.utc)
    return t.astimezone(timezone.utc).date().isoformat()


def with_missing(value, missing):
    s = fmt(value)
    return f"{s}（欠測 {missing}）" if missing else s


def table1(recs):
    print("### 1. 実装の行数の帯ごと")
    print("| 帯 | 本数 | 総トークンの中央値 | 止まっていた時間の中央値（秒） | 停止の回数の中央値 |")
    print("|---|---|---|---|---|")
    counts = [0] * len(BANDS)
    out_of_band = 0
    groups = [[] for _ in BANDS]
    for r in recs:
        if not is_num(r["impl_lines"]):
            out_of_band += 1
            continue
        i = band_index(r["impl_lines"])
        counts[i] += 1
        groups[i].append(r)
    for i, g in enumerate(groups):
        cols = []
        for getter in (total_tokens, lambda r: r["idle_sec"] if is_num(r["idle_sec"]) else None,
                       lambda r: r["idle_count"] if is_num(r["idle_count"]) else None):
            vals = [getter(r) for r in g]
            have = [v for v in vals if v is not None]
            cols.append(with_missing(quantile(have, 0.5), len(vals) - len(have)))
        print(f"| {band_name(i)} | {len(g)} | {cols[0]} | {cols[1]} | {cols[2]} |")
    print()
    print(f"実装の行数が欠測で外した記録: {out_of_band} 本")
    print()
    return counts


def table2(recs):
    print("### 2. まとめた子の見込みとの差（見込み = 実装の行数を体験の数で等分した帯の、体験 1 つの総トークンの中央値 × 体験の数）")
    print("| 記録先 | 体験 | 実装の行数 | 実際の総トークン | 見込み | 差 |")
    print("|---|---|---|---|---|---|")
    base = [[] for _ in BANDS]
    for r in recs:
        t = total_tokens(r)
        if r["experiences"] == 1 and is_num(r["impl_lines"]) and t is not None:
            base[band_index(r["impl_lines"])].append(t)
    sums = [0, 0, 0]
    added = left_out = 0
    for r in recs:
        if not (is_num(r["experiences"]) and r["experiences"] >= 2):
            continue
        actual = total_tokens(r)
        expected = None
        if is_num(r["impl_lines"]):
            m = quantile(base[band_index(r["impl_lines"] / r["experiences"])], 0.5)
            if m is not None:
                expected = m * r["experiences"]
        diff = actual - expected if actual is not None and expected is not None else None
        if diff is None:
            left_out += 1
        else:
            added += 1
            sums[0] += actual
            sums[1] += expected
            sums[2] += diff
        print(f"| {r['_repo']}#{r['record']} | {fmt(r['experiences'])} | {fmt(r['impl_lines'])} | "
              f"{fmt(actual if actual is not None else MISSING)} | "
              f"{fmt(expected if expected is not None else MISSING)} | {fmt(diff if diff is not None else MISSING)} |")
    # 1 本も足していない合計は 0 ではなく -（「測って差 0」と読ませない）
    total = [fmt(v) if added else "-" for v in sums]
    print("| 合計 |  |  | " + " | ".join(total) + " |")
    print()
    print(f"合計に足したまとめた子: {added} 本・外した子: {left_out} 本")
    print()


def table3(recs):
    print("### 3. 実装の倍率（実装の行数 ÷ 見積もり）")
    print("| 本数 | 最小 | 25% | 中央値 | 75% | 最大 |")
    print("|---|---|---|---|---|---|")
    ratios = []
    no_estimate = no_impl = 0
    for r in recs:
        if not (is_num(r["estimate_lines"]) and r["estimate_lines"] > 0):
            no_estimate += 1
        elif not is_num(r["impl_lines"]):
            no_impl += 1
        else:
            ratios.append(r["impl_lines"] / r["estimate_lines"])

    def f2(v):
        return "-" if v is None else f"{v:.2f}"
    cells = [f2(min(ratios) if ratios else None), f2(quantile(ratios, 0.25)), f2(quantile(ratios, 0.5)),
             f2(quantile(ratios, 0.75)), f2(max(ratios) if ratios else None)]
    print(f"| {len(ratios)} | " + " | ".join(cells) + " |")
    print()
    print(f"見積もりが欠測か 0 で外した記録: {no_estimate} 本")
    print(f"見積もりはあるが実装の行数が欠測で外した記録: {no_impl} 本")
    print()


def table4(counts, limits):
    print("### 4. 今の 2 つの数字と近くの帯の本数")
    print("| 数字 | 値 | 前の帯 | 入る帯 | 次の帯 |")
    print("|---|---|---|---|---|")

    def cell(i):
        if i < 0 or i >= len(BANDS):
            return "-"
        few = "（少ない）" if counts[i] < FEW else ""
        return f"{band_name(i)}: {counts[i]} 本{few}"
    for label, value in limits:
        if not is_num(value):
            print(f"| {label} | {fmt(value) if value is not None else '-'} | - | - | - |")
            continue
        i = band_index(value)
        print(f"| {label} | {fmt(value)} | {cell(i - 1)} | {cell(i)} | {cell(i + 1)} |")
    print()
    print("表 4 は見積もりの上限を実際の実装の行数の帯に当てはめているので、表 3 の倍率と合わせて読む。")
    print()


def table5(recs):
    print("### 5. 結果（実装の行数の帯ごと）")
    print("| 帯 | 本数 | 仕様レビューの中央値 | PR レビューの中央値 | 主の発言の中央値 | マージ後の直しの合計 |")
    print("|---|---|---|---|---|---|")
    groups = [[] for _ in BANDS]
    for r in recs:
        if is_num(r["impl_lines"]):
            groups[band_index(r["impl_lines"])].append(r)

    def values(g, key):
        vals = [r.get(key, MISSING) for r in g]
        have = [v for v in vals if is_num(v)]
        return have, len(vals) - len(have)
    for i, g in enumerate(groups):
        cols = []
        for key in ("spec_reviews", "pr_reviews", "owner_messages"):
            have, missing = values(g, key)
            cols.append(with_missing(quantile(have, 0.5), missing))
        have, missing = values(g, "_fixes")
        cols.append(with_missing(sum(have) if have else None, missing))
        print(f"| {band_name(i)} | {len(g)} | " + " | ".join(cols) + " |")
    print()


def report(title, recs, limits):
    print(f"## {title}")
    print()
    counts = table1(recs)
    table2(recs)
    table3(recs)
    table4(counts, limits)
    table5(recs)


def parse_time(value):
    try:
        t = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except (ValueError, AttributeError):
        return None
    return t if t.tzinfo is not None else t.replace(tzinfo=timezone.utc)


def now():
    env = os.environ.get("DEVELOP_RECORD_SUMMARY_NOW")
    t = parse_time(env) if env else None
    return t or datetime.now(timezone.utc)


def timeline(repo, number):
    """issue・PR の timeline の出来事の一覧。読めなければ None。"""
    try:
        p = subprocess.run(["gh", "api", "--paginate", "--slurp", f"repos/{repo}/issues/{number}/timeline?per_page=100"],
                           capture_output=True, text=True)
        if p.returncode != 0:
            return None
        pages = json.loads(p.stdout)
    except (OSError, ValueError):
        return None
    if not isinstance(pages, list):
        return None
    return [e for page in pages for e in (page if isinstance(page, list) else [page]) if isinstance(e, dict)]


def fixes_after_merge(rec, repo, at):
    """マージ後 14 日以内に作られ、記録先か prs に触れた同じリポジトリの issue・PR の数。決まらなければ欠測。"""
    merged = parse_time(rec["merged_at"])
    if merged is None or at < merged + timedelta(days=FIX_DAYS):
        return MISSING
    own = [int(rec["record"])]
    for u in rec["prs"] if isinstance(rec["prs"], list) else []:
        m = re.match(r"^https://github\.com/([^/]+/[^/]+)/pull/(\d+)/?$", u if isinstance(u, str) else "")
        if m and m.group(1).lower() == repo.lower():
            own.append(int(m.group(2)))
    excluded = set(own) | ({rec["epic"]} if is_num(rec["epic"]) else set())
    found = set()
    for n in dict.fromkeys(own):
        events = timeline(repo, n)
        if events is None:
            return MISSING
        for e in events:
            if e.get("event") != "cross-referenced":
                continue
            issue = (e.get("source") or {}).get("issue") if isinstance(e.get("source"), dict) else None
            if not isinstance(issue, dict) or not is_num(issue.get("number")):
                continue
            full = (issue.get("repository") or {}).get("full_name") if isinstance(issue.get("repository"), dict) else None
            if not isinstance(full, str) or full.lower() != repo.lower():
                continue
            created = parse_time(issue.get("created_at") or "")
            if created is None or not (merged < created <= merged + timedelta(days=FIX_DAYS)):
                continue
            if issue["number"] not in excluded:
                found.add(issue["number"])
    return len(found)


def solve_versions(git_dir, rev_from, rev_to):
    """範囲の commit の 40 桁の集合。解けなければ SystemExit（exit 1）。"""
    if git_dir is None:
        git_dir = HERE
    try:
        top = subprocess.run(["git", "-C", git_dir, "rev-parse", "--is-inside-work-tree"], capture_output=True, text=True)
    except OSError as e:
        raise SystemExit(f"develop-record-summary: cannot run git: {e}")
    if top.returncode != 0 or top.stdout.strip() != "true":
        raise SystemExit(f"develop-record-summary: not a git work tree: {git_dir}")

    def solve(rev):
        if not rev:
            raise SystemExit(f"develop-record-summary: cannot solve an empty rev in {git_dir}")
        p = subprocess.run(["git", "-C", git_dir, "rev-parse", "--verify", "--quiet", f"{rev}^{{commit}}"],
                           capture_output=True, text=True)
        if p.returncode != 0 or not SHA40.fullmatch(p.stdout.strip()):
            raise SystemExit(f"develop-record-summary: cannot solve the rev in {git_dir}: {rev}")
        return p.stdout.strip()
    to = solve(rev_to)
    args = [to]
    frm = None
    if rev_from is not None:
        frm = solve(rev_from)
        args.append(f"^{frm}")
    p = subprocess.run(["git", "-C", git_dir, "rev-list"] + args, capture_output=True, text=True)
    if p.returncode != 0:
        raise SystemExit(f"develop-record-summary: cannot list the commits in {git_dir}: {p.stderr.strip()}")
    versions = set(p.stdout.split())
    if frm is not None:
        versions.add(frm)
    return versions


def read_limit(path, key):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f).get(key)
    except (OSError, ValueError) as e:
        raise SystemExit(f"develop-record-summary: cannot read {path}: {e}")


def main():
    ap = argparse.ArgumentParser(description="develop の実績の 1 行を集計する（数字は書き換えない）")
    ap.add_argument("--repo", action="append", default=[])
    ap.add_argument("--since")
    ap.add_argument("--until")
    ap.add_argument("--records")
    ap.add_argument("--harness-from")
    ap.add_argument("--harness-to")
    ap.add_argument("--harness-git")
    ap.add_argument("--coefficients", default=os.path.join(REF, "epic-granularity-coefficients.json"))
    ap.add_argument("--thresholds", default=os.path.join(REF, "pr-split-thresholds.json"))
    a = ap.parse_args()
    for d in (a.since, a.until):
        if d is not None and not (len(d) == 10 and d[4] == "-" and d[7] == "-" and d.replace("-", "").isdigit()):
            ap.error("--since / --until need YYYY-MM-DD")
    if not a.records and not a.repo:
        ap.error("--repo or --records is required")
    limits = [("まとめる上限 merge_line_limit", read_limit(a.coefficients, "merge_line_limit")),
              ("区切る上限 impl_lines_limit", read_limit(a.thresholds, "impl_lines_limit"))]

    versions = None
    ranged = a.harness_from is not None or a.harness_to is not None
    if ranged:
        harness_to = "HEAD" if a.harness_to is None else a.harness_to
        versions = solve_versions(a.harness_git, a.harness_from, harness_to)

    skipped = {}
    per_repo = []
    if a.records:
        try:
            lines = load_file(a.records)
        except OSError as e:
            raise SystemExit(f"develop-record-summary: cannot read {a.records}: {e}")
        recs = collect(lines, set(a.repo), a.since, a.until, skipped, versions=versions)
        for x in recs:
            x["_fixes"] = MISSING
        if len(a.repo) >= 2:
            per_repo = [(r, [x for x in recs if x["_repo"] == r]) for r in a.repo]
        else:
            repos = a.repo or sorted({x["_repo"] for x in recs})
            if len(repos) <= 1:
                per_repo = [(repos[0] if repos else "記録なし", recs)]
            else:
                per_repo = [(r, [x for x in recs if x["_repo"] == r]) for r in repos]
    else:
        at = now()
        for r in a.repo:
            recs = collect(load_github(r, a.since), set(), a.since, a.until, skipped, force_repo=r, versions=versions)
            for x in recs:
                x["_fixes"] = fixes_after_merge(x, r, at)
            per_repo.append((r, recs))

    if ranged:
        print(f"版の範囲: {a.harness_from or ''}..{harness_to}")
        print()
    for name, recs in per_repo:
        report(f"{name}（記録 {len(recs)} 件）", recs, limits)
    if len(per_repo) >= 2:
        allrecs = [x for _, recs in per_repo for x in recs]
        names = ", ".join(n for n, _ in per_repo)
        report(f"全部（{names}。記録 {len(allrecs)} 件）", allrecs, limits)
    for reason in ["JSON として読めない", "v が 1 でない", "鍵が欠けている", "数でも欠測でもない値", UNKNOWN_VERSION]:
        if skipped.get(reason):
            print(f"読み飛ばした: {reason} {skipped[reason]} 件", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
