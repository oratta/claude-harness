#!/usr/bin/env bash
# spec-setup.sh — 目次 specs/index.md の無いリポジトリに、追跡されたファイルの構成から 2 段の目次を作る。
#
# 使い方:
#   spec-setup.sh [<リポジトリの根>]                目次が無ければ作る（あれば何もしない）
#   spec-setup.sh --name <入口のファイル> [<根>]     入口の分野の接頭辞と分野の行を出す
#                                                  （PREFIX=specs/<分野>- と AREA=- <分野> — <dir>/）
# 終了コード: 0 = 作った・何もしなかった・名前を出した / 1 = git の外・引数不足・入口がどの分野にも入らない
#
# 分野の切り方（追跡されたファイル git ls-files だけで決める）:
#   - 最上位のディレクトリのうち、直下の 2 つ以上のディレクトリが目印のファイル（下の MANIFESTS）を持つものがあれば
#     複数パッケージの形で、目印を持つディレクトリだけが分野。無ければソースのファイル（下の SOURCE_EXTS の拡張子）を持つ最上位のディレクトリが分野
#   - 目印付きのパッケージが 2 つ以上そろう最上位ディレクトリが無い形では、ソースの拡張子のファイル（テスト・文書などの除外ディレクトリの下のものは数えない）を 1 つも持たないディレクトリ（画像だけの public・md だけの作業メモなど）は分野にしない
#   - どちらの形でも、名前が . で始まるもの・テスト・文書・設定・外部や生成物（下の EXCLUDED。大文字小文字を区別しない）は除く
#   - 分野の名前はディレクトリの名前。重なったらパスの / を - にした名前。並びは名前のバイト順
# 仕様書の名前: --name は機能の名前を出さない。機能の名前は作業役が目次を読んで決める（worker/finish.md）
#
# 守備範囲:
#   - 想定する入力: develop を使うリポジトリの追跡されたファイルの一覧と、--name に W が渡す入口のファイルのパス
#   - 拾いたい誤り: テスト・文書・設定のディレクトリが分野になること、既存のファイルを書き換えること、
#     同じ状態から違う目次ができること
#   - 通ることを許す入力: ソースの拡張子の一覧に無い言語や拡張子なしのスクリプト（bin/deploy など）だけのディレクトリが分野から落ちること、目印の一覧に無い区切り（BUILD.bazel・project.json など）のパッケージ（最上位ディレクトリの形として切る）、
#     2 段より深い入れ子のパッケージ、除外の一覧に無い生成物のディレクトリ（分野になる）、最上位ディレクトリの形の
#     リポジトリに 2 つ目の目印付きパッケージが足されて振り分けが変わり、既存の分野の --name が終了コード 1 になること、
#     機能の名前を決めないので並列の PR が同じ機能に別の名前の紙を作ること（同じ入口の検査と R1・G が見る）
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
import os, sys
mode, root, entry = sys.argv[1], sys.argv[2], sys.argv[3]
MANIFESTS = [".claude-plugin/plugin.json", "package.json", "pyproject.toml", "setup.py", "Cargo.toml", "go.mod",
             "pom.xml", "build.gradle", "build.gradle.kts", "composer.json", "Gemfile", "mix.exs", "Package.swift", "deno.json"]
EXCLUDED = {"test", "tests", "__tests__", "spec", "specs", "e2e", "doc", "docs", "documentation", "openspec",
            "config", "configs", "conf", "node_modules", "vendor", "dist", "build", "target", "out", "coverage"}

SOURCE_EXTS = {".py", ".js", ".mjs", ".cjs", ".jsx", ".ts", ".mts", ".cts", ".tsx", ".vue", ".svelte", ".astro",
               ".sh", ".bash", ".zsh", ".go", ".rs", ".java", ".kt", ".kts", ".scala", ".swift", ".m", ".mm",
               ".c", ".cc", ".cpp", ".cxx", ".h", ".hpp", ".cs", ".rb", ".php", ".ex", ".exs", ".erl",
               ".hs", ".ml", ".clj", ".lua", ".pl", ".dart", ".r", ".jl", ".zig", ".sql"}

def has_source(top):
    return any(p.startswith(top + "/") and os.path.splitext(p)[1].lower() in SOURCE_EXTS
               and not any(excluded(e) for e in p.split("/")[1:-1]) for p in files)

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
    dirs = [t + "/" for t in tops if not excluded(t) and has_source(t)]
base = [d.rstrip("/").rsplit("/", 1)[-1] for d in dirs]
areas = sorted(((b if base.count(b) == 1 else d.rstrip("/").replace("/", "-")), d) for b, d in zip(base, dirs))
areas.sort(key=lambda a: a[0].encode("utf-8"))

if mode == "name":
    path = entry[2:] if entry.startswith("./") else entry
    for name, d in areas:
        if path.startswith(d):
            print("PREFIX=specs/%s-" % name)
            print("AREA=- %s — %s" % (name, d))
            sys.exit(0)
    sys.exit(1)

out = ["# 仕様の目次", "",
       "分野ごとに、その分野の仕様書を指す。仕様書には、その機能で壊してはいけない決まりと、それを確かめるテストだけを書く。"
       "分野はリポジトリの境目（パッケージ、無ければソースのある最上位のディレクトリ）から develop の `spec-setup.sh` が決め、"
       "仕様書の名前は、作業役が目次を読んで `specs/<分野>-<機能>.md` に決める（入口のファイルを持つ仕様書があればそれに足す）。", ""]
for name, d in areas:
    out += ["- %s — %s" % (name, d), "  - 仕様書はまだない"]
os.makedirs(os.path.join(root, "specs"), exist_ok=True)
with open(os.path.join(root, "specs", "index.md"), "w", encoding="utf-8") as f:
    f.write("\n".join(out).rstrip("\n") + "\n")
print("目次を作った: specs/index.md（分野 %d）" % len(areas))
' "$mode" "$root" "$entry"
