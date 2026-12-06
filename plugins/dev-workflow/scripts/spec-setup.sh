#!/usr/bin/env bash
# spec-setup.sh — 目次 specs/index.md の無いリポジトリに、追跡されたファイルの構成から 2 段の目次を作る。
#
# 使い方:
#   spec-setup.sh [<リポジトリの根>]                目次が無ければ作る（あれば何もしない）
#   spec-setup.sh --name <入口のファイル> [<根>]     仕様書の名前と分野の行を出す
#                                                  （SHEET=specs/<分野>-<機能>.md と AREA=- <分野> — <dir>/）
# 終了コード: 0 = 作った・何もしなかった・名前を出した / 1 = git の外・引数不足・入口がどの分野にも入らない
#
# 分野の切り方（追跡されたファイル git ls-files だけで決める）:
#   - 最上位のディレクトリのうち、直下の 2 つ以上のディレクトリが目印のファイル（下の MANIFESTS）を持つものがあれば
#     複数パッケージの形で、目印を持つディレクトリだけが分野。無ければ追跡されたファイルを持つ最上位のディレクトリが分野
#   - どちらの形でも、名前が . で始まるもの・テスト・文書・設定・外部や生成物（下の EXCLUDED。大文字小文字を区別しない）は除く
#   - 分野の名前はディレクトリの名前。重なったらパスの / を - にした名前。並びは名前のバイト順
# 仕様書の名前: 機能は入口のファイル名から最後の拡張子を除いたもの。SKILL・README・index・__init__・main なら親のディレクトリの名前
#
# 守備範囲:
#   - 想定する入力: develop を使うリポジトリの追跡されたファイルの一覧と、--name に W が渡す入口のファイルのパス
#   - 拾いたい誤り: テスト・文書・設定のディレクトリが分野になること、既存のファイルを書き換えること、
#     同じ状態から違う目次ができること、並列の PR で同じ機能の仕様書の名前がずれること
#   - 通ることを許す入力: 目印の一覧に無い区切り（BUILD.bazel・project.json など）のパッケージ（最上位ディレクトリの形として切る）、
#     2 段より深い入れ子のパッケージ、除外の一覧に無い生成物のディレクトリ（分野になる）、最上位ディレクトリの形の
#     リポジトリに 2 つ目の目印付きパッケージが足されて振り分けが変わり、既存の分野の --name が終了コード 1 になること
#   - 穴が見つかるたびに塞ぎ切ることを完了条件にしない（塞ぎ切ることを完了条件にしない）
set -euo pipefail

mode=setup; entry=""
if [ "${1:-}" = "--name" ]; then
  [ $# -ge 2 ] || { echo "usage: $0 --name <入口のファイル> [<リポジトリの根>]" >&2; exit 1; }
  mode=name; entry="$2"; shift 2
fi
root="${1:-}"
if [ -z "$root" ]; then
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not in a git repository" >&2; exit 1; }
fi
[ -d "$root" ] && git -C "$root" rev-parse --git-dir >/dev/null 2>&1 || { echo "not in a git repository: $root" >&2; exit 1; }

if [ "$mode" = setup ] && [ -e "$root/specs/index.md" ]; then
  echo "目次あり（何もしない）: specs/index.md"
  exit 0
fi

git -C "$root" ls-files -z | python3 -c '
import sys
mode, root, entry = sys.argv[1], sys.argv[2], sys.argv[3]
MANIFESTS = [".claude-plugin/plugin.json", "package.json", "pyproject.toml", "setup.py", "Cargo.toml", "go.mod",
             "pom.xml", "build.gradle", "build.gradle.kts", "composer.json", "Gemfile", "mix.exs", "Package.swift", "deno.json"]
EXCLUDED = {"test", "tests", "__tests__", "spec", "specs", "e2e", "doc", "docs", "documentation", "openspec",
            "config", "configs", "conf", "node_modules", "vendor", "dist", "build", "target", "out", "coverage"}
SAME_AS_PARENT = {"SKILL", "README", "index", "__init__", "main"}

def excluded(name):
    return name.startswith(".") or name.lower() in EXCLUDED

files = set(p for p in sys.stdin.buffer.read().decode("utf-8").split("\0") if p)
tops = sorted(set(p.split("/", 1)[0] for p in files if "/" in p))
dirs = []
for t in tops:
    if excluded(t):
        continue
    subs = sorted(set(p.split("/")[1] for p in files if p.startswith(t + "/") and p.count("/") >= 2))
    pk = [s for s in subs if not excluded(s) and any(t + "/" + s + "/" + m in files for m in MANIFESTS)]
    if len(pk) >= 2:
        dirs += [t + "/" + s + "/" for s in pk]
if not dirs:
    dirs = [t + "/" for t in tops if not excluded(t)]
base = [d.rstrip("/").rsplit("/", 1)[-1] for d in dirs]
areas = sorted(((b if base.count(b) == 1 else d.rstrip("/").replace("/", "-")), d) for b, d in zip(base, dirs))
areas.sort(key=lambda a: a[0].encode("utf-8"))

if mode == "name":
    path = entry[2:] if entry.startswith("./") else entry
    for name, d in areas:
        if path.startswith(d):
            parts = path.split("/")
            stem = parts[-1].rsplit(".", 1)[0] if "." in parts[-1][1:] else parts[-1]
            if stem in SAME_AS_PARENT and len(parts) >= 2:
                stem = parts[-2]
            print("SHEET=specs/%s-%s.md" % (name, stem))
            print("AREA=- %s — %s" % (name, d))
            sys.exit(0)
    sys.exit(1)

out = ["# 仕様の目次", "",
       "分野ごとに、その分野の仕様書を指す。仕様書には、その機能で壊してはいけない決まりと、それを確かめるテストだけを書く。"
       "分野はリポジトリの境目（パッケージ、無ければソースのある最上位のディレクトリ）から develop の `spec-setup.sh` が決め、"
       "仕様書の名前は `spec-setup.sh --name <入口のファイル>` が `specs/<分野>-<機能>.md` に決める。", ""]
for name, d in areas:
    out += ["- %s — %s" % (name, d), "  - 仕様書はまだない"]
import os
os.makedirs(os.path.join(root, "specs"), exist_ok=True)
with open(os.path.join(root, "specs", "index.md"), "w", encoding="utf-8") as f:
    f.write("\n".join(out).rstrip("\n") + "\n")
print("目次を作った: specs/index.md（分野 %d）" % len(areas))
' "$mode" "$root" "$entry"
