#!/usr/bin/env python3
"""changed-tests-check.py — base にある既存のテストファイルの書き換えを、`変えるテスト:` の行とファイル単位で突き合わせる。

使い方:
  changed-tests-check.py --base <rev> --head <rev> (--repo <owner/repo> --record <番号> | --scenario-file <path>)

  1. git diff --no-renames -U0 <merge-base(base, head)> <head> を取り、base 側にあって削除の行を持つファイルを拾う
     （ファイルごと消えたもの・Binary files の行が出たものも削除の行を持つとみなす）
  2. そのうちテストファイルに当たるものを選ぶ。テストファイルは、merge-base と head の両方の specs/*.md の
     テスト: <パス>「…」 が指すファイル（和を取る）か、リポジトリ相対のパスに test か spec を含むファイル
     （大文字小文字を区別しない。.md は前者に当たるときだけ）。テストの言語の書き方は読まない
  3. 記録先の最新の `仕様シナリオ` のコメント（--scenario-file ならそのファイル）から ^変えるテスト: の行を集める。
     パスは最初の「 か ' — ' の手前まで（古い形 <パス>「<テスト名>」— も読む）
  4. 2 のうち 3 に無いファイルを「漏れ: <パス>」で 1 行ずつ出して 1 で終わる。全部あれば「一致」を出して 0。
     削除の行を持つファイルがあるのにテストファイルが 1 つも無ければ「テストファイルなし（消える行を持つファイル: N 件）」
     を出して 0。削除の行が無ければ「一致」で 0。引数不足・git の失敗・記録先の取得失敗は 2

守備範囲:
  - 想定する入力: PR の差分と記録先の最新の `仕様シナリオ`（どちらも W が書く）、base と head の specs/*.md の テスト: の行
  - 拾いたい誤り: 言語を問わず、既存のテストファイルを黙って書き換え・削除して、食い違いを既存のテストで止める仕組みを抜けること
  - 通ることを許す入力: 名前に test も spec も含まず仕様書からも指されないテスト（例 cypress/e2e/login.cy.ts）、
    仕様書から指されない .md のテスト、テストに行を足すだけの変更、同じファイルの中のどのテストを書き換えたか
    （ファイルに行が 1 つあれば通る）、`変えるテスト:` の行の説明と実際の書き換えの食い違い（R1 と G が読む）
  - 前は通していたのに新しく拾うもの: tests/ の下の fixture・helper、名前に test か spec を部分一致で含むテスト以外の
    ファイル（例 scripts/spec-setup.sh、latest・attest・special・specific・inspect を含む名前）。`変えるテスト:` の行を求める
  - リネームは削除と追加として扱う（--no-renames）ので、テストを移すだけでも旧ファイルの行を書く（厳しめに倒す）
  - 穴が見つかるたびに塞ぎ切ることを完了条件にしない
"""
import argparse
import json
import re
import subprocess
import sys

HUNK = re.compile(r'^@@ -(\d+)(?:,(\d+))? \+\d+(?:,\d+)? @@')
CHANGE_PREFIX = '変えるテスト: '
SHEET_REF = re.compile(r'テスト: (\S+?)「')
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


def sheet_targets(rev):
    """rev の specs/*.md（直下）の テスト: の行が指すパスの集合。"""
    out = set()
    names = git('-c', 'core.quotePath=false', 'ls-tree', '--name-only', rev, 'specs/').split('\n')
    for n in names:
        if not n.endswith('.md') or n.count('/') != 1:
            continue
        for path in SHEET_REF.findall(git('show', '%s:%s' % (rev, n))):
            out.add(path[2:] if path.startswith('./') else path)
    return out


def is_test_file(path, targets):
    if path in targets:
        return True
    low = path.lower()
    if low.endswith('.md'):
        return False
    return 'test' in low or 'spec' in low


def deleted_files(mb, head):
    """base 側にあって削除の行を持つファイルの一覧（リポジトリ相対のパス）。"""
    # --text --no-ext-diff --no-textconv: .gitattributes の binary 属性・textconv・外部 diff で hunk が隠れないようにする。
    # core.quotePath=false: 非 ASCII のパスを引用符で囲ませない（それでも引用符が付くパスは unquote する）。
    diff = git('-c', 'core.quotePath=false', 'diff', '--no-renames', '--text', '--no-ext-diff', '--no-textconv',
               '-U0', mb, head)
    found = []
    cur = None
    in_header = False   # diff --git の行から最初の @@ の行までだけ ---/+++ をヘッダとして読む
    for line in diff.split('\n'):
        if line.startswith('diff --git '):
            cur, in_header = None, True
        elif in_header and line.startswith('--- '):
            p = unquote(line[4:])
            cur = p[2:] if p.startswith('a/') else None
        elif in_header and line.startswith('Binary files '):
            m = BINARY.match(line)
            if m:
                p = unquote(m.group(1))
                if p.startswith('a/') and p[2:] not in found:
                    found.append(p[2:])
        elif line.startswith('@@'):
            in_header = False
            m = HUNK.match(line)
            if m and cur is not None:
                count = int(m.group(2) if m.group(2) is not None else 1)
                if count > 0 and cur not in found:
                    found.append(cur)
    return found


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
    """変えるテスト: の行のパスの集合。パスは最初の「 か ' — ' の手前まで。"""
    out = set()
    for line in body.split('\n'):
        if not line.startswith(CHANGE_PREFIX):
            continue
        rest = line[len(CHANGE_PREFIX):]
        cuts = [i for i in (rest.find('「'), rest.find(' — ')) if i >= 0]
        path = (rest[:min(cuts)] if cuts else rest).strip()
        if path:
            out.add(path)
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
        mb = git('merge-base', args.base, args.head).strip()
        files = deleted_files(mb, args.head)
        targets = sheet_targets(mb) | sheet_targets(args.head)
        tests = [f for f in files if is_test_file(f, targets)]
        have = declared(scenario_body(args))
    except Fail as e:
        print(str(e), file=sys.stderr)
        return 2
    missing = sorted(f for f in tests if f not in have)
    if missing:
        for path in missing:
            print('漏れ: %s' % path)
        return 1
    if files and not tests:
        print('テストファイルなし（消える行を持つファイル: %d 件）' % len(files))
        return 0
    print('一致')
    return 0


if __name__ == '__main__':
    sys.exit(main())
