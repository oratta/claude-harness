#!/usr/bin/env python3
"""changed-tests-check.py — base にある既存のテストの書き換えを、`変えるテスト:` の行と突き合わせる。

使い方:
  changed-tests-check.py --base <rev> --head <rev> (--repo <owner/repo> --record <番号> | --scenario-file <path>)

  1. git diff --no-renames -U0 <merge-base(base, head)> <head> を取り、base 側にあるテストファイル
     （*.bats と、ファイル名が test_*.py か *_test.py のもの）のうち、削除の行を持つものを拾う
  2. 削除の行ごとに、base の本文でその行を含むテストの名前を決める。bats は @test の行から次の行頭 } の行まで、
     python は def test_… の行から、次の空でない行で字下げがその def 以下になる行の手前まで。
     どのテストにも入らない行は「共通部分」。ファイルごと消えたら base の全テスト（とテストの外の行があれば共通部分）
  3. 記録先の最新の `仕様シナリオ` のコメント（--scenario-file ならそのファイル）から
     ^変えるテスト: <パス>「<テスト名>」— の行を集める
  4. 2 の組のうち 3 に無いものを「漏れ: <パス>「<テスト名>」」で出して 1 で終わる。全部あれば「一致」を出して 0。
     追加の行だけなら何も拾わないので 0。引数不足・git の失敗・記録先の取得失敗は 2

守備範囲:
  - 想定する入力: PR の差分（W が書く）と記録先のコメント（W が書く）
  - 拾いたい誤り: 既存のテストを黙って書き換え・削除して、食い違いを既存のテストで止める仕組みを抜けること
  - 通ることを許す入力: テストファイル以外（fixture・テストの helper の lib/・テストが読む手順書）の書き換え、
    テストの中に行を足すだけの変更、*.bats と python の命名以外のテストファイル、
    `変えるテスト:` の行の説明が実際の書き換えと合っていないこと（R1 と G が読む）
  - リネームは削除と追加として扱う（--no-renames）ので、テストを移すだけでも旧ファイルの全テストを書く（厳しめに倒す）
  - 穴が見つかるたびに塞ぎ切ることを完了条件にしない
"""
import argparse
import json
import re
import subprocess
import sys

HUNK = re.compile(r'^@@ -(\d+)(?:,(\d+))? \+\d+(?:,\d+)? @@')
BATS_TEST = re.compile(r'''^\s*@test\s+(?:"((?:[^"\\]|\\.)*)"|'([^']*)')''')
PY_TEST = re.compile(r'^(\s*)(?:async\s+)?def\s+(test_\w*)\s*\(')
CHANGE_LINE = re.compile(r'^変えるテスト: (.+?)「(.+?)」— ')
COMMON = '共通部分'
BINARY = re.compile(r'^Binary files (.+?) and (?:.+) differ$')


def unquote(p):
    """git の ---/+++ の行のパスを読む。末尾のタブ（空白を含むパス）を落とし、C 形式の引用符を外す。"""
    p = p.rstrip('\t')
    if len(p) >= 2 and p[0] == '"' and p[-1] == '"':
        raw = p[1:-1].encode('latin-1', 'backslashreplace').decode('unicode_escape').encode('latin-1')
        p = raw.decode('utf-8', 'replace')
    return p


class Fail(Exception):
    pass


def git(*args):
    r = subprocess.run(['git', *args], capture_output=True, text=True)
    if r.returncode != 0:
        raise Fail('git %s: %s' % (' '.join(args), r.stderr.strip()))
    return r.stdout


def is_test_file(path):
    name = path.rsplit('/', 1)[-1]
    return path.endswith('.bats') or (name.endswith('.py') and (name.startswith('test_') or name.endswith('_test.py')))


def test_ranges(path, text):
    """(名前, 開始行, 終了行) の一覧。行番号は 1 始まり、終了行を含む。"""
    lines = text.split('\n')
    out = []
    if path.endswith('.bats'):
        i = 0
        while i < len(lines):
            m = BATS_TEST.match(lines[i])
            if m:
                name = m.group(1) if m.group(1) is not None else m.group(2)
                j = i + 1
                while j < len(lines) and not lines[j].startswith('}'):
                    j += 1
                out.append((name, i + 1, min(j, len(lines) - 1) + 1))
                i = j + 1
            else:
                i += 1
    else:
        for i, line in enumerate(lines):
            m = PY_TEST.match(line)
            if not m:
                continue
            indent = len(m.group(1).expandtabs())
            end = len(lines)
            for j in range(i + 1, len(lines)):
                s = lines[j]
                if s.strip() and len(s) - len(s.lstrip()) <= indent:
                    end = j
                    break
            # 末尾の空行は範囲に入れない
            while end > i + 1 and not lines[end - 1].strip():
                end -= 1
            out.append((m.group(2), i + 1, end))
    return out


def name_at(ranges, lineno):
    for name, start, end in ranges:
        if start <= lineno <= end:
            return name
    return COMMON


def touched_tests(base, head):
    mb = git('merge-base', base, head).strip()
    # --text --no-ext-diff --no-textconv: .gitattributes の binary 属性・textconv・外部 diff で hunk が隠れないようにする。
    # core.quotePath=false: 非 ASCII のパスを引用符で囲ませない（それでも引用符が付くパスは unquote する）。
    diff = git('-c', 'core.quotePath=false', 'diff', '--no-renames', '--text', '--no-ext-diff', '--no-textconv',
               '-U0', mb, head)
    deleted = {}   # path -> set(base の行番号)
    gone = set()   # ファイルごと消えたもの（Binary files の行が出たものも、閉じる側に倒してここに入れる）
    cur = None
    in_header = False   # diff --git の行から最初の @@ の行までだけ ---/+++ をヘッダとして読む
    for line in diff.split('\n'):
        if line.startswith('diff --git '):
            cur, in_header = None, True
        elif in_header and line.startswith('--- '):
            p = unquote(line[4:])
            cur = p[2:] if p.startswith('a/') else None
            if cur is not None and not is_test_file(cur):
                cur = None
        elif in_header and line.startswith('+++ '):
            if cur is not None and line[4:] == '/dev/null':
                gone.add(cur)
        elif in_header and line.startswith('Binary files '):
            m = BINARY.match(line)
            if m:
                p = unquote(m.group(1))
                if p.startswith('a/') and is_test_file(p[2:]):
                    gone.add(p[2:])
                    deleted.setdefault(p[2:], set()).add(0)
        elif line.startswith('@@'):
            in_header = False
            m = HUNK.match(line)
            if m and cur is not None:
                start, count = int(m.group(1)), int(m.group(2) if m.group(2) is not None else 1)
                deleted.setdefault(cur, set()).update(range(start, start + count))
    pairs = []
    for path in sorted(deleted):
        if not deleted[path]:
            continue
        text = git('show', '%s:%s' % (mb, path))
        ranges = test_ranges(path, text)
        if path in gone:
            names = [r[0] for r in ranges]
            covered = set()
            for _, s, e in ranges:
                covered.update(range(s, e + 1))
            lines = text.split('\n')
            if any(lines[k].strip() for k in range(len(lines)) if (k + 1) not in covered):
                names.append(COMMON)
        else:
            names = []
            for n in sorted(deleted[path]):
                name = name_at(ranges, n)
                if name not in names:
                    names.append(name)
        for name in names:
            if (path, name) not in pairs:
                pairs.append((path, name))
    return pairs


def scenario_body(args):
    if args.scenario_file:
        try:
            return open(args.scenario_file, encoding='utf-8').read()
        except OSError as e:
            raise Fail('cannot read %s: %s' % (args.scenario_file, e))
    r = subprocess.run(['gh', 'api', '--paginate', '--slurp', 'repos/%s/issues/%s/comments' % (args.repo, args.record)],
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise Fail('failed to fetch comments: %s#%s' % (args.repo, args.record))
    try:
        pages = json.loads(r.stdout)
    except ValueError:
        raise Fail('failed to parse comments: %s#%s' % (args.repo, args.record))
    latest = None
    for page in pages:
        for c in page:
            body = (c.get('body') or '').replace('\r\n', '\n')
            if body.split('\n', 1)[0] == '仕様シナリオ':
                latest = body
    if latest is None:
        print('記録先に 仕様シナリオ のコメントが無い（変えるテストの行は 0 件として扱う）', file=sys.stderr)
        return ''
    return latest


def declared(body):
    out = set()
    for line in body.split('\n'):
        m = CHANGE_LINE.match(line)
        if m:
            out.add((m.group(1).strip(), m.group(2).strip()))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--base', required=True)
    ap.add_argument('--head', required=True)
    ap.add_argument('--repo')
    ap.add_argument('--record')
    ap.add_argument('--scenario-file')
    args = ap.parse_args()   # 引数不足は argparse が 2 で終わる
    if not args.scenario_file and not (args.repo and args.record):
        ap.error('--scenario-file か、--repo と --record の両方が要る')
    try:
        pairs = touched_tests(args.base, args.head)
        have = declared(scenario_body(args))
    except Fail as e:
        print(str(e), file=sys.stderr)
        return 2
    missing = [p for p in pairs if p not in have]
    if missing:
        for path, name in missing:
            print('漏れ: %s「%s」' % (path, name))
        return 1
    print('一致')
    return 0


if __name__ == '__main__':
    sys.exit(main())
