#!/usr/bin/env bash
# spec-sheets-lint.sh — 目次（地図）specs/index.md と仕様書（紙）specs/*.md の形を確かめる。
#
# 使い方: spec-sheets-lint.sh [<リポジトリの根>]（省略時は git rev-parse --show-toplevel）
# 終了コード: 0 = 違反なし、または地図なし（検査を飛ばした） / 1 = 違反あり（1 行 1 件で出す）
#
# 見る形:
#   - 地図と紙はそれぞれ 200 行以内。地図が指す紙は実在する
#   - 1 行目が # 仕様の目次 ちょうどなら 2 段の目次（spec-setup.sh が書く。1 段目 - <分野> — <dir>/、
#     2 段目 [題](<分野>-<機能>.md) か 仕様書はまだない）。指された紙と <分野>- で始まる紙だけを検査に掛け、
#     どれも地図から指されていなければ違反。それ以外の 1 段の目次は specs/ 直下のすべての紙を検査に掛ける
#   - 紙は節 ## 目的・## 壊してはいけない決まり・## 守らないもの・## 入口 を持つ
#   - ## 壊してはいけない決まり の箇条（行頭 `- `）は テスト: <リポジトリ相対パス>「<テスト名>」 を 1 つ以上含み、
#     そのファイルとテストが実在する（.bats は @test "<名前>" か @test '<名前>'、.py は def <名前>(。ほかの拡張子は違反）
#   - 2 枚の紙の ## 入口 に同じパス（行頭 `- ` の直後から空白か （ の手前まで）があれば 同じ入口のファイル
#
# 守備範囲:
#   - 想定する入力: W が書く地図と紙（develop の仕上げで足す）と、セットアップ（spec-setup.sh）が書いた地図
#   - 拾いたい誤り: 長すぎる地図や紙、テストに裏付けられない決まり、同じ入口のファイルを 2 枚の紙が持つこと
#   - 通ることを許す入力: シナリオや経緯を書いた箇条（形は満たすもの）、名前だけが合うテスト、決まりと中身の
#     合わないテスト（仕上げの手順と R1・G のレビューで見る）、入口に別のファイルを選んだ同じ機能の 2 枚、
#     パスの書き方の違い（./ 付きなど）で一致しない入口、変えたファイルが複数あるときに W が選ぶ入口の違い、
#     <分野>- で始まらない手書きの紙（2 段の目次では検査しない。逆に名前が <分野>- で始まる手書きの紙は
#     検査に掛かって落ちる側）、1 行目が # 仕様の目次 でない形式の違う他人の目次（1 段の目次として検査され、
#     手書きの specs/*.md があると落ちる）
#   - 穴が見つかるたびに塞ぎ切ることを完了条件にしない（塞ぎ切ることを完了条件にしない）
set -euo pipefail

root="${1:-}"
if [ -z "$root" ]; then
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not in a git repository" >&2; exit 1; }
fi

if [ ! -f "$root/specs/index.md" ]; then
  echo "地図なし（検査を飛ばした）"
  exit 0
fi

python3 - "$root" <<'PY'
import os, re, sys
root = sys.argv[1]
specs = os.path.join(root, 'specs')
LIMIT = 200
SECTIONS = ['## 目的', '## 壊してはいけない決まり', '## 守らないもの', '## 入口']
REF = re.compile(r'テスト: (\S+?)「(.+?)」')
bad = []

def lines_of(p):
    with open(p, encoding='utf-8') as f:
        return f.read().split('\n')

def count(lines):
    return len(lines) - 1 if lines and lines[-1] == '' else len(lines)

index = lines_of(os.path.join(specs, 'index.md'))
if count(index) > LIMIT:
    bad.append('specs/index.md: %d 行（200 行を超える）' % count(index))
pointed = []
for line in index:
    for target in re.findall(r'\]\(([^)]+\.md)\)', line):
        pointed.append(os.path.normpath(target))
for t in pointed:
    if not os.path.isfile(os.path.join(specs, t)):
        bad.append('specs/index.md: 地図が指す紙が無い: %s' % t)
# 1 行目が # 仕様の目次 ちょうどなら 2 段の目次（spec-setup.sh が書く）。分野の行は - <分野> — <dir>/
two_level = bool(index) and index[0].rstrip() == '# 仕様の目次'
areas = [m.group(1) for m in (re.match(r'^- (\S+) — \S+/$', l.rstrip()) for l in index) if m]
sheets = sorted(n for n in os.listdir(specs) if n.endswith('.md') and n != 'index.md' and os.path.isfile(os.path.join(specs, n)))
if two_level:
    # 2 段の目次では、指された紙と <分野>- で始まる紙だけを見る（手書きの紙は見ない）
    sheets = [n for n in sheets if n in pointed or any(n.startswith(a + '-') for a in areas)]
entries = {}
for n in sheets:
    rel = 'specs/' + n
    if n not in pointed:
        bad.append('%s: 地図から指されていない紙' % rel)
    lines = lines_of(os.path.join(specs, n))
    if count(lines) > LIMIT:
        bad.append('%s: %d 行（200 行を超える）' % (rel, count(lines)))
    heads = [l.rstrip() for l in lines if l.startswith('## ')]
    for s in SECTIONS:
        if s not in heads:
            bad.append('%s: 節が無い: %s' % (rel, s))
    in_entry = False
    for line in lines:
        if line.startswith('## '):
            in_entry = line.rstrip() == '## 入口'
            continue
        m = re.match(r'^- ([^\s（]+)', line) if in_entry else None
        if m:
            entries.setdefault(m.group(1), [])
            if rel not in entries[m.group(1)]:
                entries[m.group(1)].append(rel)
    inside = False
    for no, line in enumerate(lines, 1):
        if line.startswith('## '):
            inside = line.rstrip() == '## 壊してはいけない決まり'
            continue
        if not inside or not line.startswith('- '):
            continue
        refs = REF.findall(line)
        if not refs:
            bad.append('%s:%d: 決まりに テスト: が無い: %s' % (rel, no, line))
            continue
        for path, name in refs:
            fp = os.path.join(root, path)
            if not os.path.isfile(fp):
                bad.append('%s:%d: テストのファイルが無い: %s' % (rel, no, path))
                continue
            body = open(fp, encoding='utf-8').read()
            if path.endswith('.bats'):
                ok = ('@test "%s"' % name) in body or ("@test '%s'" % name) in body
            elif path.endswith('.py'):
                ok = re.search(r'^\s*(?:async\s+)?def %s\(' % re.escape(name), body, re.M) is not None
            else:
                bad.append('%s:%d: テストのファイルの種類を扱えない（.bats か .py）: %s' % (rel, no, path))
                continue
            if not ok:
                bad.append('%s:%d: %s に名前のテストが無い: 「%s」' % (rel, no, path, name))
for path, owners in sorted(entries.items()):
    if len(owners) > 1:
        bad.append('%s: 同じ入口のファイル: %s' % ('・'.join(owners), path))
for b in bad:
    print(b)
sys.exit(1 if bad else 0)
PY
