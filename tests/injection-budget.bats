#!/usr/bin/env bats
# injection-budget.bats — 常時注入される「固定分」の合計サイズに予算を置くゲート（issue #258）
#
# 全セッション・全サブエージェントの起動直後に必ず載る固定分（rules / CLAUDE.md /
# output-styles / 各種 description）は、誰も見ていない間に増え続ける。実行時に切り捨てる
# 仕組みは作らず（どのルールが落ちたか誰も気づけない）、編集時にこのテストで止めて
# 「削るか、予算を動かすか」を PR の diff として主の前に出す。
#
# 予算値は tests/injection-budget.txt（数字だけの 1 行）。閾値をこのファイルに直書きしない。
# 判定は上下両方向のラチェット: 実測が予算を超えたら fail、予算が実測の 1.1 倍を超えても
# fail。削減 PR に予算の引き下げを強制し、削った分が次の増加の余地として残らないようにする。
#
# 測定単位はバイト（wc -c）。文字数（wc -m）はロケール依存で、CI（ubuntu-latest、LC_ALL 未設定）
# と手元（en_US.UTF-8）で同じ日本語ファイルが違う値になるため使わない。
#
# このゲートの目的は「測定合計だけを減らす抜け道を塞ぐ」ことなので、集計を迂回できる経路を
# 作らないことを最優先にする。
#
# frontmatter の書式検査（check_frontmatter_shape_z）は許可リスト方式（PR #268 / 子 issue #258
# の決める役の裁定）。「既知の悪い書き方を列挙する」形だと、既定の分岐が「通す」になるため
# 未知の構文が必ず素通りする（YAML anchor/alias による迂回が実際にこの形で 2 周レビューを
# すり抜けた）。反転して「このゲートが字面のまま読める 8 条件の形以外はすべて違反」にすると、
# 未知の構文は「どの形にも当たらない行」として自動的に落ちる。今後ここに穴が開くのは、誰かが
# 許可リストを明示的に広げたときだけで、それは diff として見える。
#
# 集計・判定については次の点にそれぞれ退行テストがある:
#   - description は frontmatter 内の**全件**を見る（重複キーは書式検査で拒否するが、
#     集計側の全件加算は二重の守りとして残す）
#   - 一覧の受け渡しは NUL 区切り（空白や改行を含むファイル名が単語分割で漏れない）
#   - カテゴリのルートを plugins/<プラグイン>/<カテゴリ> に固定する（入れ子で二重計上しない）
#   - 予算ファイルは数字だけの 1 行しか受理しない（変更が 1 行の diff として見える）
#
# テスト名は ASCII のみ（bats はマルチバイトのテスト名を扱えない。既存スイートと同じ制約）。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  BUDGET_FILE="$REPO_ROOT/tests/injection-budget.txt"
  TMPD="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMPD"
}

# ── 一覧の受け渡し規約 ────────────────────────────────────────
# ファイルの一覧は必ず NUL 区切りで渡す。改行区切りにして $(...) で展開すると、
# 空白を含むファイル名が単語分割で 2 つに割れ、どちらも実在しないパスになって
# 測定から丸ごと漏れる（測定合計を減らす抜け道になる）。正本の scripts/sync.sh も
# glob と "$f" の引用で同じ安全性を持っている。
# 表示・件数だけが要る場面は lines_of / count_z を通す。

# emit_z <file...> — 引数のパスを NUL 区切りで出力する。
emit_z() {
  local f
  for f in "$@"; do printf '%s\0' "$f"; done
}

# lines_of — NUL 区切りの一覧を改行区切りに直す（表示・grep 用）。
lines_of() { tr '\000' '\n'; }

# count_z — NUL 区切りの一覧の件数（改行を含むパスでも正しく数える）。
count_z() { tr -cd '\000' | wc -c | tr -d '[:space:]'; }

# ── 集計ヘルパ（すべて「ファイルの一覧を渡す」形。テストは実 repo の
#    ファイルを 1 バイトも書き換えず、渡す一覧を差し替えて異常系を作る）──────

# sum_files_z — stdin の NUL 区切り一覧について wc -c の合計（バイト）を返す。
sum_files_z() {
  local total=0 n f
  while IFS= read -r -d '' f; do
    [ -f "$f" ] || continue
    n=$(wc -c < "$f")
    total=$((total + n))
  done
  printf '%s\n' "$total"
}

# sum_files <file...> — 引数版（sum_files_z の薄いラッパ）。
sum_files() { emit_z "$@" | sum_files_z; }

# list_synced_md <dir> — <dir>/*.md から basename が README.md のものを除いた一覧（NUL 区切り）。
# 注入対象の正本は scripts/sync.sh の link_dir（sync.sh:76-79 と 108-109 の 2 呼び出し）。
# rules と output-styles はどちらも同じ 1 条件なので、テストは独自の除外リストを持たない。
list_synced_md() {
  local f b
  for f in "$1"/*.md; do
    if [ -f "$f" ]; then
      b=$(basename "$f")
      if [ "$b" != "README.md" ]; then
        printf '%s\0' "$f"
      fi
    fi
  done
}

# ── path スコープ（frontmatter の paths:）─────────────────────
# 配布（scripts/sync.sh の symlink）と常時注入は別の判定である。sync.sh は paths: の
# 有無にかかわらず symlink するので、配布対象＝list_synced_md のまま。常時注入対象は
# そこから paths: 保持ファイルを除いたもの（対象パスのファイルを読んだときだけ載るため）。
#
# 2026-09 時点の手元（Claude Code 2.1.268）では ~/.claude/rules/ に置いた paths: 付き
# ルールは一度も注入されない（issue #260 の実機確認）。いまの rules/*.md に paths: を
# 持つファイルは 1 本も無いので、この経路は将来 paths: が動くようになったときのための
# ものである。それでも先に入れてあるのは、paths: ["**"] のような全体一致の glob を付けて
# 「常時載ったまま合計からだけ消す」削減の偽装を、後から塞げなくなる前に塞ぐため。

# has_paths <file> — frontmatter にトップレベル `paths:` があれば 0。
has_paths() {
  [ -f "$1" ] || return 1
  awk 'NR == 1 { if ($0 != "---") exit; next }
       /^---[ \t]*$/ { exit }
       /^paths:/ { found = 1; exit }
       END { exit (found ? 0 : 1) }' "$1"
}

# frontmatter_paths_globs <file> — frontmatter の paths: が持つ glob を 1 行 1 件で出力する。
# 対応するのはスペースで字下げしたブロック配列と単一行フロー配列。
# 配列全体と frontmatter の終端を確認してから出力する。未対応の構文は glob 0 件にする。
frontmatter_paths_globs() {
  LC_ALL=C awk -v sq="'" -v paths_key="^(paths|\"paths\"|'paths')[[:blank:]]*:" '
       function trim_left(s) {
         sub(/^[ \t]+/, "", s)
         return s
       }

       function line_end(s) {
         return s ~ /^([ \t]*|[ \t]+#.*)$/
       }

       # read_item は先頭の文字列 1 個を消費し、未消費の文字を tail に残す。
       # 引用内は区切り文字や # もリテラル。エスケープは解釈しない。
       function read_item(s,   quote, closing, value, low) {
         s = trim_left(s)
         quote = substr(s, 1, 1)
         if (quote == "\"" || quote == sq) {
           closing = index(substr(s, 2), quote) + 1
           if (closing <= 2) return 0
           value = substr(s, 2, closing - 2)
           if (value ~ /[\\[:cntrl:]]/) return 0
           tail = substr(s, closing + 1)
         } else {
           if (!match(s, /^[A-Za-z0-9_.+\/-][A-Za-z0-9_.+\/?*-]*/)) return 0
           value = substr(s, 1, RLENGTH)
           tail = substr(s, RLENGTH + 1)

           # パスか識別子の形に限る。日付や数値の形は引用が必要。
           low = tolower(value)
           if (index(value, "/") == 0 &&
               (value !~ /^\.?[A-Za-z_]/ ||
                low ~ /^(null|true|false|yes|no|on|off|y|n|\.inf|\.nan)$/)) return 0
         }
         out[++count] = value
         return 1
       }

       function read_flow(s) {
         tail = trim_left(substr(s, 2))
         while (substr(tail, 1, 1) != "]") {
           if (!read_item(tail)) return 0
           tail = trim_left(tail)
           if (substr(tail, 1, 1) != ",") break
           tail = trim_left(substr(tail, 2))
         }
         return substr(tail, 1, 1) == "]" && line_end(substr(tail, 2))
       }

       NR == 1 { if ($0 != "---") exit; next }
       /^---[ \t]*$/ { closed = 1; exit }
       # 配列の後に別のキーを読んでも、終端までは paths の別表記を検出する。
       $0 ~ paths_key {
         if (seen++ || $0 !~ /^paths:/) { bad = 1; exit }
         rest = substr($0, 7)
         if (line_end(rest)) mode = "block"
         else if (rest ~ /^[ \t]+\[/ && read_flow(trim_left(rest))) mode = "flow"
         else { bad = 1; exit }
         next
       }
       mode == "" || /^[ \t]*(#.*)?$/ { next }
       /^[A-Za-z0-9_-]+:([ \t]|$)/ { mode = ""; next }
       mode == "block" && /^ +- / {
         match($0, /^ +/)
         if (!indent) indent = RLENGTH
         if (indent == RLENGTH && read_item(substr($0, indent + 2)) && line_end(tail)) next
       }
       { bad = 1; exit }
       END { if (closed && !bad) for (i = 1; i <= count; i++) print out[i] }
  ' "$1"
}

# glob_has_literal_segment <glob> — `/` で区切った要素のうち、ワイルドカード文字
# （* ? [ ] { }）を 1 つも含まず英数字を 1 文字以上含むものが 1 つ以上あれば 0。
# `**` `*` `**/*` `**/*.md` はこれを満たさない。満たさない glob を許すと、
# 実際には常時載っているルールを合計からだけ外せてしまう。
glob_has_literal_segment() {
  awk -v g="$1" 'BEGIN {
    wild = "*?[]{}"
    n = split(g, seg, "/")
    for (i = 1; i <= n; i++) {
      s = seg[i]; bad = 0
      for (j = 1; j <= length(s); j++) { if (index(wild, substr(s, j, 1)) > 0) { bad = 1; break } }
      if (bad) continue
      if (s ~ /[A-Za-z0-9]/) exit 0
    }
    exit 1
  }'
}

# check_paths_globs_z — stdin の NUL 区切り一覧について paths: の glob を検査する。
# 違反を「ファイル名<TAB>glob」で出力し、1 件でもあれば 1 を返す。
check_paths_globs_z() {
  local f g rc=0 found
  while IFS= read -r -d '' f; do
    [ -f "$f" ] || continue
    if ! has_paths "$f"; then continue; fi
    found=0
    while IFS= read -r g; do
      found=1
      if ! glob_has_literal_segment "$g"; then
        printf '%s\t%s\n' "$f" "$g"
        rc=1
      fi
    done < <(frontmatter_paths_globs "$f")
    if [ "$found" -eq 0 ]; then
      printf '%s\t%s\n' "$f" "(paths: に glob が 1 件も無い)"
      rc=1
    fi
  done
  return "$rc"
}

check_paths_globs() { emit_z "$@" | check_paths_globs_z; }

check_all_paths_globs() {
  { list_synced_md "$REPO_ROOT/rules"; list_synced_md "$REPO_ROOT/output-styles"; } | check_paths_globs_z
}

# has_valid_paths <file> — paths: が非空の glob リストとして読めれば 0。`paths: null` や
# 空のキーは Claude Code 側でスコープにならず常時注入のままなので、除外の根拠にしない。
has_valid_paths() {
  has_paths "$1" || return 1
  [ -n "$(frontmatter_paths_globs "$1")" ]
}

# list_always_on_md <dir> — 配布対象から有効な paths: 保持ファイルを除いた常時注入対象。
# **rules 専用**。output-styles には paths: フィールドが無く、選択中の本文は毎回載るので
# 呼ばない（output-styles は list_synced_md で数える）。
list_always_on_md() {
  local f
  while IFS= read -r -d '' f; do
    if ! has_valid_paths "$f"; then printf '%s\0' "$f"; fi
  done < <(list_synced_md "$1")
  return 0
}

# list_path_scoped_md <dir> — 配布対象のうち paths: 保持ファイルだけ。
list_path_scoped_md() {
  local f
  while IFS= read -r -d '' f; do
    if has_valid_paths "$f"; then printf '%s\0' "$f"; fi
  done < <(list_synced_md "$1")
  return 0
}

# path_scoped_notes [<dir>...] — 除外したファイルを示す注記行。引数なしなら rules だけを見る
# （output-styles に paths: は無い）。**TAB 文字を含めてはならない** — 内訳の合計は sum_breakdown が
# TAB 区切りの 2 列目を足して求めるので、TAB 付きで出すと除外したバイト数が合計に戻る。
path_scoped_notes() {
  local dirs dir f n
  if [ "$#" -gt 0 ]; then dirs=("$@"); else dirs=("$REPO_ROOT/rules"); fi
  for dir in "${dirs[@]}"; do
    [ -d "$dir" ] || continue
    while IFS= read -r -d '' f; do
      n=$(wc -c < "$f" | tr -d '[:space:]')
      printf '（除外）%s は paths: を持つため常時注入の合計に入らない（%s バイト。配布はされる）\n' \
        "${f#"$REPO_ROOT"/}" "$n"
    done < <(list_path_scoped_md "$dir")
  done
  return 0
}

# frontmatter_descriptions <file> — frontmatter（1 行目の `---` から次の `---` まで）に
# 現れる `description:` 行を**全件**、「行番号<TAB>値」で出力する。
#
# 1 本目だけを見る（grep -m1）と、`description:` を 2 回書いて 2 本目を折りたたみ記法に
# する経路（YAML の重複キー）が集計とガードの両方をすり抜ける。逆に本文中の
# `description:`（SKILL.md のテンプレート例など、実在する）は注入されないので対象にしない。
frontmatter_descriptions() {
  awk 'NR == 1 { if ($0 != "---") exit; next }
       /^---[ \t]*$/ { exit }
       /^description:/ { line = $0; sub(/^description:[ \t]*/, "", line); print NR "\t" line }' "$1"
}

# sum_descriptions_z — stdin の NUL 区切り一覧について、frontmatter の description の
# **値のみ**のバイト数を足す。末尾改行は数えない（printf '%s' で改行を付けずに wc -c へ流す）。
# 1 行ずつ改行込みで流すとファイル本数ぶん（現状 59 バイト）ずれるため、この定義を動かさない。
sum_descriptions_z() {
  local total=0 f v n
  while IFS= read -r -d '' f; do
    [ -f "$f" ] || continue
    while IFS= read -r v; do
      n=$(printf '%s' "$v" | wc -c)
      total=$((total + n))
    done < <(frontmatter_descriptions "$f" | cut -f2-)
  done
  printf '%s\n' "$total"
}

# sum_descriptions <file...> — 引数版（sum_descriptions_z の薄いラッパ）。
sum_descriptions() { emit_z "$@" | sum_descriptions_z; }

# list_dir_files <dir> <find の -name パターン> — <dir> 配下を任意の深さで走査した一覧。
# 1 階層深いディレクトリに置いて集計から逃げる経路を残さないため、glob ではなく find を使う。
list_dir_files() {
  [ -d "$1" ] || return 0
  find "$1" -type f -name "$2" -print0 | LC_ALL=C sort -z
}

# list_plugin_category <plugins ルート> <カテゴリ名> <find の -name パターン>
# カテゴリのルートを plugins/<プラグイン>/<カテゴリ> に固定したうえで、その下は任意の
# 深さで走査する。find の -path '*/skills/*' で書くと * が / にも一致するため、
# plugins/p/commands/x/skills/y/SKILL.md が skills と commands の両方に一致して二重計上される。
list_plugin_category() {
  local root="$1" category="$2" pattern="$3" d
  [ -d "$root" ] || return 0
  for d in "$root"/*/"$category"; do
    [ -d "$d" ] || continue
    find "$d" -type f -name "$pattern" -print0
  done | LC_ALL=C sort -z
}

list_plugin_skills()   { list_plugin_category "$REPO_ROOT/plugins" skills   'SKILL.md'; }
list_plugin_agents()   { list_plugin_category "$REPO_ROOT/plugins" agents   '*.md'; }
list_plugin_commands() { list_plugin_category "$REPO_ROOT/plugins" commands '*.md'; }
list_local_skills()    { list_dir_files "$REPO_ROOT/.claude/skills" 'SKILL.md'; }
list_local_commands()  { list_dir_files "$REPO_ROOT/.claude/commands" '*.md'; }

# すべての description 対象ファイル（折りたたみ記法ガードの対象でもある）。
list_all_description_files() {
  list_plugin_skills
  list_plugin_agents
  list_plugin_commands
  list_local_skills
  list_local_commands
}

# ── 内訳と合計 ──────────────────────────────────────────────
# 内訳は「表示名 <TAB> バイト数」を 8 行。AGENTS.md は CLAUDE.md の同期複製
# （tests/agents-md-sync.bats が同一性を強制）で、セッションに注入されるのは片方だけ
# なので測定対象に含めない（含めると同じ文が二重計上される）。
breakdown() {
  printf '%s\t%s\n' "rules/*.md"        "$(list_always_on_md "$REPO_ROOT/rules" | sum_files_z)"
  printf '%s\t%s\n' "CLAUDE.md"         "$(emit_z "$REPO_ROOT/CLAUDE.md" | sum_files_z)"
  printf '%s\t%s\n' "output-styles/*.md（メインセッションのみ。サブエージェントには載らない）" \
                                        "$(list_synced_md "$REPO_ROOT/output-styles" | sum_files_z)"
  printf '%s\t%s\n' "plugins SKILL.md description"   "$(list_plugin_skills | sum_descriptions_z)"
  printf '%s\t%s\n' "plugins agent description"      "$(list_plugin_agents | sum_descriptions_z)"
  printf '%s\t%s\n' "plugins command description"    "$(list_plugin_commands | sum_descriptions_z)"
  printf '%s\t%s\n' ".claude/skills SKILL.md description" "$(list_local_skills | sum_descriptions_z)"
  printf '%s\t%s\n' ".claude/commands description"   "$(list_local_commands | sum_descriptions_z)"
}

sum_breakdown() { # 内訳テキストを stdin から受け、バイト数の列を足す
  awk -F'\t' '{ s += $2 } END { print s + 0 }'
}

# read_budget_from <file> — 予算ファイルを検証して値を返す。数字 1 個以上に
# 末尾改行が 0 個か 1 個付いた形だけを受理し、それ以外は何も出力せず rc=1 を返す。
# 空白を落としてから数字として読む（tr -d '[:space:]'）と複数行の予算ファイルが
# 1 つの整数として通ってしまい、「予算の変更が 1 行の diff として見える」前提が崩れる。
read_budget_from() {
  local f="$1" content
  [ -f "$f" ] || return 1
  content=$(cat "$f"; printf 'X')   # 末尾の改行が $(...) に食われないようマーカーを付ける
  content=${content%X}
  case "$content" in
    *$'\n') content=${content%$'\n'} ;;   # 末尾改行 1 個だけを許す
  esac
  case "$content" in
    '' | *[!0-9]*) return 1 ;;
  esac
  printf '%s\n' "$content"
}

read_budget() { read_budget_from "$BUDGET_FILE"; }

# ── 判定（整数演算のみ。浮動小数点を使わない）────────────────────
# (a) total > budget            → 超過側 fail
# (b) budget * 10 > total * 11  → 下振れ側 fail（budget > 1.1 * total の整数等価）
# (c) それ以外                  → pass（budget == total は pass）
verdict() { # <budget> <total> → over | under | ok
  local budget="$1" total="$2"
  if [ "$total" -gt "$budget" ]; then printf 'over\n'; return 0; fi
  if [ $((budget * 10)) -gt $((total * 11)) ]; then printf 'under\n'; return 0; fi
  printf 'ok\n'
}

# 推奨予算 = 実測 + 約 5%（整数演算）。
recommended_budget() { printf '%s\n' "$(( $1 + $1 / 20 ))"; }

REVIEW_DOC='docs/injection-budget-review.md'

# ── 失敗時の出力（予算・実測・差分量／どちら側か／8 種の内訳／取るべき行動）──
report() { # <verdict> <budget> <total> <内訳テキスト>
  local v="$1" budget="$2" total="$3" lines="$4" name bytes
  if [ "$v" = "over" ]; then
    echo "注入予算オーバー（超過側 fail）: 予算 ${budget} バイト / 実測 ${total} バイト / 超過 $((total - budget)) バイト"
  else
    echo "注入予算の下振れ（下振れ側 fail）: 予算 ${budget} バイト / 実測 ${total} バイト / 下振れ $((budget - total)) バイト"
  fi
  echo "--- 内訳（測定対象 8 種）---"
  printf '%s\n' "$lines" | while IFS=$'\t' read -r name bytes; do
    printf '  %8s バイト  %s\n' "$bytes" "$name"
  done
  local notes
  notes=$(path_scoped_notes)
  if [ -n "$notes" ]; then
    printf '%s\n' "$notes" | while IFS= read -r note; do printf '  %s\n' "$note"; done
  fi
  echo "--- 取るべき行動 ---"
  if [ "$v" = "over" ]; then
    echo "  (1) 固定分を削る（内訳の大きい行から、常時注入をやめて必要時読み込みへ移す）"
    echo "  (2) tests/injection-budget.txt を上げて、PR 本文に理由を書く（何を削ろうとして、なぜ超えるままにするか）"
    echo "      予算ファイルは聖域なので、動かす PR は機械マージされず人間のマージになる"
  else
    echo "  tests/injection-budget.txt を推奨値 $(recommended_budget "$total")（実測 + 約 5%）に下げる"
    echo "  削った分を予算に残さないためのラチェット。引き下げも同じ diff に載せること"
  fi
  echo "  削れるものを探す診断の手順（公式の診断コマンド 3 つ）: $REVIEW_DOC"
}

# ── frontmatter 書式ガード（許可リスト方式）───────────────────
# 「このゲートが字面のまま読める形」（決める役の裁定、PR #268 / 子 issue #258）以外を
# すべて違反にする。ひとつでも当たらなければ違反、という既定「拒否」の検査:
#
#   0. ファイル全体が NUL バイト（0x00）を含まない。awk 実装で NUL の扱いが違う
#      （macOS awk は文字列終端、gawk は保持）ため、awk に渡す前にバイト数一致で落とす
#   1. 1 行目が厳密に `---`。終端も厳密に `---` の行（EOF まで見つからない／`...` 終端は違反）
#   2. frontmatter 内の各行は次の 5 形のいずれかのみ（それ以外は「読めない行」として違反）:
#      トップレベルキー `^key:( 値)?$` ／ 2 スペース字下げの入れ子キー（タブ字下げは違反）／
#      `  - ` か `    - ` で始まる並び項目 ／ 空行 ／ `#` で始まるコメント行
#   3. `&` と `<<` をどこにも含まない（アンカー定義の手段を断てばエイリアスは解決先を持たない。
#      フロー写像の中の位置解析が不要になる）
#   4. トップレベルの description: は 0 個か 1 個（2 個以上は違反。集計側の全件加算は残す）
#   5. description の値の先頭 1 バイトは ASCII 英数字 / `/` / `"` / `'` / 0x80 以上のバイトのみ
#      （`>` `|` `*` 等の YAML 指示子は許可リストに無いので自動的に落ちる）。
#      値が空（`description:` だけ・空白のみ）は先頭バイトが無いので違反
#   6. description の値が `"` か `'` で始まるなら、行の最終バイトが同じ引用符で、かつ
#      値にバックスラッシュを含まない
#   7. description: の次の行は、トップレベルキー行か終端の `---` のいずれかであること
#
# LC_ALL=C で awk を走らせ、判定はバイト単位（substr/length がマルチバイトを 1 文字として
# 数えない）で書く。ロケール既定のまま日本語を含む値へ文字クラスを当てると
# 「awk: towc: multibyte conversion failure」で落ちる環境があるため。
# 違反したファイル名を出力し、1 件でもあれば 1 を返す。
check_frontmatter_shape_z() { # stdin: NUL 区切りの一覧
  # 使う awk は差し替え可能にする（CI の gawk と手元の one true awk で判定が割れないことを
  # 検査するため）。既定は PATH の awk。
  local f rc=0 awkbin="${INJECTION_BUDGET_AWK:-awk}"
  while IFS= read -r -d '' f; do
    [ -f "$f" ] || continue
    # 条件 0: NUL を含むファイルは awk に渡す前に落とす。awk 実装ごとに NUL の扱いが違い
    # （macOS awk は文字列終端、gawk は保持）、awk の中では両実装で同じ答えにできない。
    [ "$(LC_ALL=C tr -d '\000' < "$f" | wc -c)" -eq "$(wc -c < "$f")" ] || { printf '%s\n' "$f"; rc=1; continue; }
    if ! LC_ALL=C "$awkbin" -v sq="'" '
      { lines[NR] = $0 }
      END {
        n = NR
        ok = 1
        if (n < 1 || lines[1] != "---") { ok = 0 }
        else {
          term = 0
          for (i = 2; i <= n; i++) {
            if (lines[i] == "---") { term = i; break }
          }
          if (term == 0) { ok = 0 }
          else {
            desc_count = 0
            for (i = 2; i < term; i++) {
              line = lines[i]
              if (index(line, "&") > 0)  { ok = 0 }
              if (index(line, "<<") > 0) { ok = 0 }

              is_top     = (line ~ /^[A-Za-z_][A-Za-z0-9_-]*:( .+)?$/)
              is_nested  = (line ~ /^  [A-Za-z_][A-Za-z0-9_-]*:( .+)?$/)
              is_list    = (line ~ /^  - /) || (line ~ /^    - /)
              is_blank   = (line == "")
              is_comment = (substr(line, 1, 1) == "#")

              if (!(is_top || is_nested || is_list || is_blank || is_comment)) {
                ok = 0
              }

              # 字下げした description:（frontmatter 全体を字下げした形を含む）は YAML では
              # トップレベルの description と読まれるが、集計は ^description: だけを数えるので
              # 0 バイトになる（issue #282）。入れ子の description はこのゲートの注入対象外
              # なので許可しておく理由がなく、一律で違反にする。
              if (line ~ /^  description:/) ok = 0

              if (is_top && line ~ /^description:/) {
                desc_count++
                val = line
                sub(/^description:[ \t]*/, "", val)
                # 空値（`description:` だけの行、値が空白のみの行）は先頭バイトが
                # 存在せず条件 5 を満たしようがないので違反にする。ここを
                # 「空なら検査を飛ばす」にすると、拒否すべきものを見落として通す
                # 向きの列挙漏れになる。
                if (val == "") { ok = 0 }
                else {
                  fb = substr(val, 1, 1)
                  # 許可集合を 1 個のブラケット式で書き、拒否リストは持たない。
                  # 仕様 5 が「この 5 種だけ許可」の肯定形なので実装も肯定形にする
                  # （拒否側を列挙する書き方は NUL・C0・DEL の取りこぼしを繰り返した）。
                  # `\200-\377` は POSIX awk の 8 進エスケープで、LC_ALL=C では
                  # バイト値 0x80-0xFF の範囲指定になる（GNU 拡張ではない）。
                  # スラッシュと単一引用符は正規表現リテラルに入れると扱いが面倒（awk の
                  # プログラム全体がシェルの単一引用符の中にある）なので等値比較で並べる。
                  fb_ok = (fb ~ /^[A-Za-z0-9"\200-\377]$/ || fb == "/" || fb == sq)
                  if (!fb_ok) ok = 0

                  if (fb == "\"" || fb == sq) {
                    lastb = substr(line, length(line), 1)
                    if (lastb != fb) ok = 0
                    if (index(val, "\\") > 0) ok = 0
                  }
                }
                nextline = (i + 1 <= n) ? lines[i + 1] : ""
                next_is_top  = (nextline ~ /^[A-Za-z_][A-Za-z0-9_-]*:( .+)?$/)
                next_is_term = (nextline == "---")
                if (!(next_is_top || next_is_term)) ok = 0
              }
            }
            if (desc_count > 1) ok = 0
          }
        }
        exit (ok ? 0 : 1)
      }
    ' "$f"; then
      printf '%s\n' "$f"
      rc=1
    fi
  done
  return "$rc"
}

check_frontmatter_shape() { emit_z "$@" | check_frontmatter_shape_z; }
check_all_frontmatter_shapes() { list_all_description_files | check_frontmatter_shape_z; }

# ── 思考の深さを文で指示する言い回しの検査（issue #712）──────────
# 「よく考えて」「Think deeply.」の類は、現行モデルでは効かないか余計な長考を招く
# （/doctor prompt-audit の指摘）。一度消した句が戻るのを止めるための検査である。
#
# 守備範囲: 違反が入る経路は、openspec CLI が .claude/・.agents/ 配下を再生成したときと、対象
# ファイルを手で編集したときの 2 つ。拾うのは下の 5 つの句が 1 行にそのまま現れた場合だけ。
# 言い換え（じっくり考えて・ultrathink 等）と改行またぎは通り、逆に think hard-coded の
# ような無関係な英文にも当たりうる。句や例外を足して塞ぎ切ることは目指さない（言い換えを
# 見つけるのは診断コマンドの役目。手順は docs/injection-budget-review.md）。
# 「必ず」「絶対」「MUST」「IMPORTANT」などの強調語は対象にしない（破壊的操作の防止に
# 理由つきで使われているものが大半で、一律に禁じると必要な制約まで落ちる）。
THINKING_PHRASE_RE='よく考え|think deeply|think hard|think carefully|think step by step'

# check_thinking_phrases_z — stdin: NUL 区切りの一覧。該当行を「ファイル:行番号:本文」で
# 出力し、1 件でもあれば 1 を返す。英語の句は大文字小文字を区別しない。
check_thinking_phrases_z() {
  local f hits bad=0
  while IFS= read -r -d '' f; do
    [ -f "$f" ] || continue
    hits=$(LC_ALL=C grep -HniE -- "$THINKING_PHRASE_RE" "$f") || continue
    printf '%s\n' "$hits"
    bad=1
  done
  return "$bad"
}
check_thinking_phrases() { emit_z "$@" | check_thinking_phrases_z; }

# 検査対象: 常時注入の文書（rules / CLAUDE.md / output-styles）と、プラグイン・.claude/・.agents/ の
# スキル・コマンド（本文を含む）。plugins/ 配下は SKILL.md だけで、references/ 等は対象外。
list_thinking_phrase_targets() {
  list_synced_md "$REPO_ROOT/rules"
  printf '%s\0' "$REPO_ROOT/CLAUDE.md"
  list_synced_md "$REPO_ROOT/output-styles"
  list_plugin_skills
  list_dir_files "$REPO_ROOT/.claude/commands" '*'
  list_dir_files "$REPO_ROOT/.claude/skills" '*'
  list_dir_files "$REPO_ROOT/.agents/skills" '*'
}

# ══ 1. 集計ヘルパ ══════════════════════════════════════════

@test "sum_files adds up the byte counts of the given list" {
  printf '12345' > "$TMPD/a.md"      # 5 bytes
  printf '1234567890' > "$TMPD/b.md" # 10 bytes
  run sum_files "$TMPD/a.md" "$TMPD/b.md"
  [ "$status" -eq 0 ]
  [ "$output" -eq 15 ]
}

@test "README.md is excluded from rules and output-styles listings" {
  printf '1234567890' > "$TMPD/README.md"
  printf '12345' > "$TMPD/kept.md"
  printf '12345' > "$TMPD/also-kept.md"
  [ "$(list_synced_md "$TMPD" | lines_of | grep -c 'README.md')" -eq 0 ]
  [ "$(list_synced_md "$TMPD" | sum_files_z)" -eq 10 ]
}

@test "a paths frontmatter leaves the always-on listing but stays in the synced listing" {
  cat > "$TMPD/scoped.md" <<'EOF'
---
paths:
  - "**/claude-harness/rules/**"
---

scoped body
EOF
  printf '%s' '1234567890' > "$TMPD/plain.md"
  local scoped plain
  scoped=$(wc -c < "$TMPD/scoped.md")
  plain=$(wc -c < "$TMPD/plain.md")
  # 配布対象（sync.sh が symlink する条件）は paths: の有無で変わらない
  [ "$(list_synced_md "$TMPD" | sum_files_z)" -eq $((scoped + plain)) ]
  # 常時注入対象はそこから paths: 保持ファイルを除いたもの
  [ "$(list_always_on_md "$TMPD" | sum_files_z)" -eq "$plain" ]
  [ "$(list_path_scoped_md "$TMPD" | sum_files_z)" -eq "$scoped" ]
}

@test "a paths list of whole-match globs is detected and its filename is printed" {
  cat > "$TMPD/bad.md" <<'EOF'
---
paths:
  - "**"
  - "**/*"
  - "*"
  - "**/*.md"
---
EOF
  run check_paths_globs "$TMPD/bad.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"bad.md"* ]] || return 1
  [ "$(printf '%s\n' "$output" | grep -c 'bad.md')" -eq 4 ]
}

@test "a paths glob carrying a literal path segment passes" {
  cat > "$TMPD/good.md" <<'EOF'
---
paths:
  - "**/claude-harness/rules/**"
  - "plugins/dev-workflow/**"
  - "rules/**"
  - "**/oratta-claude-harness/**"
---
EOF
  run check_paths_globs "$TMPD/good.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an inline flow list in paths is checked the same way" {
  cat > "$TMPD/flow.md" <<'EOF'
---
paths: ["**/*", "rules/**"]
---
EOF
  run check_paths_globs "$TMPD/flow.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"flow.md"* ]] || return 1
  [ "$(printf '%s\n' "$output" | grep -c 'flow.md')" -eq 1 ]
}

@test "an empty paths key is a violation" {
  cat > "$TMPD/empty.md" <<'EOF'
---
paths:
description: x
---
EOF
  run check_paths_globs "$TMPD/empty.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"empty.md"* ]] || return 1
}

@test "exclusion notes carry no tab so sum_breakdown does not add them back" {
  cat > "$TMPD/scoped.md" <<'EOF'
---
paths:
  - "**/claude-harness/rules/**"
---

scoped body
EOF
  printf '%s' '1234567890' > "$TMPD/plain.md"
  local notes base combined tab
  tab=$(printf '\t')
  notes=$(path_scoped_notes "$TMPD")
  [ -n "$notes" ]
  [ "$(printf '%s\n' "$notes" | grep -c "$tab")" -eq 0 ]
  base=$(breakdown | sum_breakdown)
  combined=$( { breakdown; printf '%s\n' "$notes"; } | sum_breakdown )
  [ "$base" -eq "$combined" ]
}

@test "with no path-scoped rules the rules line is the full total and no note is printed" {
  local rules_line all_bytes
  rules_line=$(breakdown | awk -F'\t' '$1 == "rules/*.md" { print $2 }')
  all_bytes=$(list_synced_md "$REPO_ROOT/rules" | sum_files_z)
  [ "$rules_line" -eq "$all_bytes" ]
  [ -z "$(path_scoped_notes)" ]
  run report over 50000 52000 "$(breakdown)"
  [ "$(printf '%s\n' "$output" | grep -c '（除外）')" -eq 0 ]
}

@test "every paths glob in the repo has a literal path segment" {
  run check_all_paths_globs
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "description totals do not count trailing newlines" {
  # 値が 12 バイト（"012345678901"）の description を 3 本。合計はちょうど 36。
  # 1 行ずつ改行込みで wc -c に流すと 39 になる（ファイル本数ぶんのずれ）。
  local i
  for i in 1 2 3; do
    printf -- '---\nname: f%s\ndescription: 012345678901\n---\nbody\n' "$i" > "$TMPD/f$i.md"
  done
  run sum_descriptions "$TMPD/f1.md" "$TMPD/f2.md" "$TMPD/f3.md"
  [ "$status" -eq 0 ]
  [ "$output" -eq 36 ]
}

@test "description listings walk directories at any depth" {
  mkdir -p "$TMPD/commands/a/b"
  printf -- '---\ndescription: 0123456789\n---\n' > "$TMPD/commands/top.md"
  printf -- '---\ndescription: 0123456789\n---\n' > "$TMPD/commands/a/b/deep.md"
  [ "$(list_dir_files "$TMPD/commands" '*.md' | lines_of | grep -c 'deep.md')" -eq 1 ]
  [ "$(list_dir_files "$TMPD/commands" '*.md' | sum_descriptions_z)" -eq 20 ]
}

@test "a file name containing spaces is still measured" {
  # 改行区切りの一覧を $(...) で展開すると単語分割で丸ごと漏れる（測定を回避できる）。
  printf '1234567890' > "$TMPD/with space.md"
  printf '12345' > "$TMPD/plain.md"
  [ "$(list_synced_md "$TMPD" | count_z)" -eq 2 ]
  [ "$(list_synced_md "$TMPD" | sum_files_z)" -eq 15 ]
  mkdir -p "$TMPD/cat"
  printf -- '---\ndescription: 0123456789\n---\n' > "$TMPD/cat/with space.md"
  [ "$(list_dir_files "$TMPD/cat" '*.md' | count_z)" -eq 1 ]
  [ "$(list_dir_files "$TMPD/cat" '*.md' | sum_descriptions_z)" -eq 10 ]
}

@test "a file name containing a newline is still measured" {
  local nl
  nl=$(printf 'line1\nline2')
  printf '1234567890' > "$TMPD/$nl.md"
  printf '12345' > "$TMPD/plain.md"
  [ "$(list_synced_md "$TMPD" | count_z)" -eq 2 ]
  [ "$(list_synced_md "$TMPD" | sum_files_z)" -eq 15 ]
  mkdir -p "$TMPD/cat"
  printf -- '---\ndescription: 0123456789\n---\n' > "$TMPD/cat/$nl.md"
  [ "$(list_dir_files "$TMPD/cat" '*.md' | count_z)" -eq 1 ]
  [ "$(list_dir_files "$TMPD/cat" '*.md' | sum_descriptions_z)" -eq 10 ]
}

@test "a skills directory nested under commands is not counted twice" {
  # find の -path '*/skills/*' は * が / にも一致するため、commands 配下の入れ子
  # （plugins/p/commands/x/skills/y/SKILL.md）が skills と commands の両方に一致する。
  mkdir -p "$TMPD/plugins/p/commands/x/skills/y"
  printf -- '---\ndescription: 0123456789\n---\n' > "$TMPD/plugins/p/commands/x/skills/y/SKILL.md"
  [ "$(list_plugin_category "$TMPD/plugins" skills 'SKILL.md' | count_z)" -eq 0 ]
  [ "$(list_plugin_category "$TMPD/plugins" commands '*.md' | count_z)" -eq 1 ]
  local skills commands
  skills=$(list_plugin_category "$TMPD/plugins" skills 'SKILL.md' | sum_descriptions_z)
  commands=$(list_plugin_category "$TMPD/plugins" commands '*.md' | sum_descriptions_z)
  [ "$((skills + commands))" -eq 10 ]
}

@test "a plugin category is still walked at any depth below its root" {
  mkdir -p "$TMPD/plugins/p/skills/a/b"
  printf -- '---\ndescription: 0123456789\n---\n' > "$TMPD/plugins/p/skills/a/b/SKILL.md"
  [ "$(list_plugin_category "$TMPD/plugins" skills 'SKILL.md' | count_z)" -eq 1 ]
  [ "$(list_plugin_category "$TMPD/plugins" skills 'SKILL.md' | sum_descriptions_z)" -eq 10 ]
}

@test "every description key in the frontmatter is counted, not just the first" {
  # YAML の重複キー。1 本目だけを見ると 2 本目のバイト数が測定から漏れる。
  printf -- '---\ndescription: 0123456789\ndescription: 0123456789\n---\nbody\n' > "$TMPD/dup.md"
  run sum_descriptions "$TMPD/dup.md"
  [ "$status" -eq 0 ]
  [ "$output" -eq 20 ]
}

@test "a description written in the body is measured neither in the total nor by the guard" {
  # 本文にテンプレートとして `description:` を書くファイルがありうる（過去に実在した）。
  # frontmatter の外は注入されないので対象外。
  printf -- '---\ndescription: 0123456789\n---\n\ntemplate:\n\ndescription: >\n  folded example\n' > "$TMPD/body.md"
  run sum_descriptions "$TMPD/body.md"
  [ "$output" -eq 10 ]
  run check_frontmatter_shape "$TMPD/body.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ══ 2. 予算ファイルと判定 ═══════════════════════════════════

@test "budget file holds a single integer" {
  [ -f "$BUDGET_FILE" ]
  run read_budget
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^[0-9]+$ ]] || return 1
  [ "$(wc -l < "$BUDGET_FILE" | tr -d '[:space:]')" -eq 1 ]
}

@test "a budget file that is not a single integer line is rejected" {
  # 空白を落としてから読むと、複数行でも 1 つの整数として通ってしまい、
  # 「予算の変更が 1 行の diff として見える」という前提が崩れる。
  printf '98765\n' > "$TMPD/ok.txt"
  run read_budget_from "$TMPD/ok.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "98765" ]

  printf '98765' > "$TMPD/no-newline.txt"
  run read_budget_from "$TMPD/no-newline.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "98765" ]

  printf '987\n65\n' > "$TMPD/two-lines.txt"
  run read_budget_from "$TMPD/two-lines.txt"
  [ "$status" -ne 0 ]
  [ -z "$output" ]

  printf '98765\n\n' > "$TMPD/trailing-blank.txt"
  run read_budget_from "$TMPD/trailing-blank.txt"
  [ "$status" -ne 0 ]

  printf '98765 \n' > "$TMPD/padded.txt"
  run read_budget_from "$TMPD/padded.txt"
  [ "$status" -ne 0 ]

  printf '# comment\n98765\n' > "$TMPD/commented.txt"
  run read_budget_from "$TMPD/commented.txt"
  [ "$status" -ne 0 ]
}

@test "this suite is picked up by the dynamic test discovery" {
  run git -C "$REPO_ROOT" ls-files -- '*.bats'
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c '^tests/injection-budget.bats$')" -eq 1 ]
}

@test "current total stays inside the budget (resident ratchet, both directions)" {
  local total budget v shape_violations
  # frontmatter が許可リストの書式から外れているファイルがあれば、合計を計算・報告する
  # 前にここで fail する（読めない frontmatter があるまま「予算内」と言わせない）。
  shape_violations=$(check_all_frontmatter_shapes || true)
  if [ -n "$shape_violations" ]; then
    echo "frontmatter が許可リストの書式から外れている（合計は計算していない）:" >&2
    printf '%s\n' "$shape_violations" >&2
    false
  fi
  total=$(breakdown | sum_breakdown)
  if ! budget=$(read_budget); then
    echo "tests/injection-budget.txt は数字だけの 1 行でなければならない（複数行・空白・コメントは不可）" >&2
    false
  fi
  v=$(verdict "$budget" "$total")
  if [ "$v" != "ok" ]; then
    report "$v" "$budget" "$total" "$(breakdown)" >&2
  fi
  [ "$v" = "ok" ]
}

@test "the budget keeps roughly 5 percent of headroom at introduction" {
  local total budget
  total=$(breakdown | sum_breakdown)
  budget=$(read_budget)
  [ "$budget" -ge "$total" ]
  [ $((budget * 10)) -le $((total * 11)) ]
}

@test "the threshold is read from the budget file, not hardcoded in the suite" {
  local budget
  budget=$(read_budget)
  run grep -c -- "$budget" "$BATS_TEST_FILENAME"
  [ "$output" -eq 0 ]
}

@test "budget equal to the total passes" {
  # 判定は純粋な整数演算なので、実測とは無関係の合成値で境界を固定する。
  run verdict 12345 12345
  [ "$output" = "ok" ]
}

@test "total one byte above the budget fails on the over side" {
  run verdict 12345 12346
  [ "$output" = "over" ]
}

@test "the smallest budget satisfying budget*10 > total*11 fails on the under side" {
  # 「実測 x 1.1 + 1」は実測が 10 の倍数でないと整数にならないので使わない。
  # budget * 10 > total * 11 を満たす最小の budget = floor(total * 11 / 10) + 1。
  local total=12345 smallest
  smallest=$(( total * 11 / 10 + 1 ))
  run verdict "$smallest" "$total"
  [ "$output" = "under" ]
  run verdict "$((smallest - 1))" "$total"
  [ "$output" = "ok" ]
}

@test "an over-budget failure is cleared by changing the budget value alone" {
  # 実 repo のファイルは書き換えず、集計ヘルパに渡す一覧に余分なファイルを足して超過を作る。
  local base extra total budget raised
  base=$(list_synced_md "$REPO_ROOT/rules" | sum_files_z)
  budget=$(read_budget)
  # 予算を確実に超える大きさの余分なファイルを 1 本足す
  head -c $((budget + 1)) /dev/zero | tr '\000' 'x' > "$TMPD/extra.md"
  total=$({ list_synced_md "$REPO_ROOT/rules"; emit_z "$TMPD/extra.md"; } | sum_files_z)
  [ "$total" -gt "$base" ]
  [ "$(verdict "$budget" "$total")" = "over" ]
  # 予算値だけを「超過量以上、かつ実測の 1.1 倍以下」に変える（このファイルは 1 文字も変えない）
  raised=$(recommended_budget "$total")
  [ "$(verdict "$raised" "$total")" = "ok" ]
}

# ══ 3. 失敗時の出力 ═════════════════════════════════════════

@test "the over-budget report shows budget, total and the overshoot" {
  run report over 50000 52000 "$(breakdown)"
  [ "$status" -eq 0 ]
  [[ "$output" == *"50000"* ]] || return 1
  [[ "$output" == *"52000"* ]] || return 1
  [[ "$output" == *"2000"* ]] || return 1
  [[ "$output" == *"超過側 fail"* ]] || return 1
}

@test "the over-budget report lists all eight categories" {
  run report over 50000 52000 "$(breakdown)"
  [[ "$output" == *"rules/*.md"* ]] || return 1
  [[ "$output" == *"CLAUDE.md"* ]] || return 1
  [[ "$output" == *"output-styles/*.md"* ]] || return 1
  [[ "$output" == *"plugins SKILL.md description"* ]] || return 1
  [[ "$output" == *"plugins agent description"* ]] || return 1
  [[ "$output" == *"plugins command description"* ]] || return 1
  [[ "$output" == *".claude/skills SKILL.md description"* ]] || return 1
  [[ "$output" == *".claude/commands description"* ]] || return 1
}

@test "AGENTS.md is not counted; CLAUDE.md appears exactly once" {
  # AGENTS.md は CLAUDE.md の同期複製（tests/agents-md-sync.bats が同一性を強制）で、
  # セッションに注入されるのは片方だけ。両方数えると同じ文が二重計上される。
  local lines
  lines=$(breakdown)
  [ "$(printf '%s\n' "$lines" | grep -c 'AGENTS.md')" -eq 0 ]
  # grep の BRE では '\t' はタブにならず（GNU grep ではリテラルの t として扱われる）、
  # CLAUDE.md の 1 行だけを取り出す判定に使うと Linux で 0 件になる。タブ区切りの列比較は
  # 既存の claude_bytes 抽出と同じく awk -F'\t' に揃える。
  [ "$(printf '%s\n' "$lines" | awk -F'\t' '$1 == "CLAUDE.md"' | wc -l | tr -d '[:space:]')" -eq 1 ]
  # 合計も CLAUDE.md 1 本ぶんしか増えていない（AGENTS.md のバイト数は含まれない）
  local claude_bytes
  claude_bytes=$(printf '%s\n' "$lines" | awk -F'\t' '$1 == "CLAUDE.md" { print $2 }')
  [ "$claude_bytes" -eq "$(sum_files "$REPO_ROOT/CLAUDE.md")" ]
}

@test "the output-styles line carries the main-session-only note" {
  run report over 50000 52000 "$(breakdown)"
  [[ "$output" == *"メインセッションのみ"* ]] || return 1
}

@test "the over-budget report offers both available actions" {
  run report over 50000 52000 "$(breakdown)"
  [[ "$output" == *"固定分を削る"* ]] || return 1
  [[ "$output" == *"tests/injection-budget.txt を上げて"* ]] || return 1
  [[ "$output" == *"PR 本文に理由を書く"* ]] || return 1
}

@test "the over-budget report points to the review procedure" {
  run report over 50000 52000 "$(breakdown)"
  [ "$status" -eq 0 ]
  [[ "$output" == *"docs/injection-budget-review.md"* ]] || return 1
}

@test "the under-budget report points to the review procedure" {
  [ "$(verdict 52000 40000)" = "under" ]
  run report under 52000 40000 "$(breakdown)"
  [ "$status" -eq 0 ]
  [[ "$output" == *"docs/injection-budget-review.md"* ]] || return 1
}

@test "the under-budget report names a concrete recommended value" {
  # 実測 40000・予算 52000 は下振れ側（52000 * 10 > 40000 * 11）。推奨値は 42000。
  [ "$(verdict 52000 40000)" = "under" ]
  run report under 52000 40000 "$(breakdown)"
  [ "$status" -eq 0 ]
  [[ "$output" == *"下振れ側 fail"* ]] || return 1
  [[ "$output" == *"12000"* ]] || return 1
  [[ "$output" == *"42000"* ]] || return 1
  [[ "$output" == *"tests/injection-budget.txt を推奨値"* ]] || return 1
  [[ "$output" == *"内訳（測定対象 8 種）"* ]] || return 1
}

@test "removing more than ten percent of the total fails on the under side" {
  # 集計ヘルパに渡す一覧から rules を丸ごと落とす（合計の 10% を超える削減）。
  local full reduced budget
  full=$(breakdown | sum_breakdown)
  reduced=$(( full - $(list_synced_md "$REPO_ROOT/rules" | sum_files_z) ))
  budget=$(read_budget)
  [ "$(verdict "$budget" "$reduced")" = "under" ]
}

# ══ 4. frontmatter 書式ガード（許可リスト方式）═══════════════

@test "every measured frontmatter in the repo is inside the allowed shape" {
  run check_all_frontmatter_shapes
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the guard covers all measured description files" {
  # 5 カテゴリすべてがガードの対象に入っていること（どれかが 0 件なら glob の書き間違い）。
  [ "$(list_plugin_skills | count_z)" -ge 1 ]
  [ "$(list_plugin_agents | count_z)" -ge 1 ]
  [ "$(list_plugin_commands | count_z)" -ge 1 ]
  [ "$(list_local_skills | count_z)" -ge 1 ]
  [ "$(list_local_commands | count_z)" -ge 1 ]
  # 合計は description を集計する対象と一致する。
  [ "$(list_all_description_files | count_z)" -eq "$(( $(list_plugin_skills | count_z) + $(list_plugin_agents | count_z) + $(list_plugin_commands | count_z) + $(list_local_skills | count_z) + $(list_local_commands | count_z) ))" ]
}

@test "a folded description is detected and its filename is printed" {
  printf -- '---\nname: evil\ndescription: >\n  first line of the folded value\n  second line hidden from the total\n---\nbody\n' > "$TMPD/evil.md"
  run check_frontmatter_shape "$TMPD/evil.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"evil.md"* ]] || return 1
}

@test "a literal block description is detected" {
  printf -- '---\nname: evil2\ndescription: |\n  hidden\n---\nbody\n' > "$TMPD/evil2.md"
  run check_frontmatter_shape "$TMPD/evil2.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"evil2.md"* ]] || return 1
}

@test "a continuation line without a folding marker is detected" {
  printf -- '---\nname: evil3\ndescription: visible part\n  hidden continuation\n---\nbody\n' > "$TMPD/evil3.md"
  run check_frontmatter_shape "$TMPD/evil3.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"evil3.md"* ]] || return 1
}

@test "a folded second description key is detected" {
  # 重複キー＋折りたたみ。1 本目は単一行なので、1 本目だけを見るガードはこれを見逃す。
  printf -- '---\nname: evil4\ndescription: short and innocent\ndescription: >\n  the real payload hidden on the second key\n---\nbody\n' > "$TMPD/evil4.md"
  run check_frontmatter_shape "$TMPD/evil4.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"evil4.md"* ]] || return 1
}

@test "two single-line top-level description keys are detected even without folding" {
  # 値が両方とも単一行でも、トップレベル description: が 2 本あれば違反（重複キーの経路）。
  printf -- '---\nname: dup\ndescription: first\ndescription: second\n---\nbody\n' > "$TMPD/dup-single.md"
  run check_frontmatter_shape "$TMPD/dup-single.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"dup-single.md"* ]] || return 1
}

@test "a single line description passes the guard" {
  printf -- '---\nname: fine\ndescription: all on one line\nversion: 1.0.0\n---\nbody\n' > "$TMPD/fine.md"
  run check_frontmatter_shape "$TMPD/fine.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an anchor paired with an alias in the description is detected" {
  # 今回の迂回そのもの。argument-hint に定義したアンカーの値を description のエイリアスで
  # 読ませる。& の存在でも、description の値先頭が * であることでも落ちる。
  printf -- '---\nargument-hint: &payload this description is forty-eight bytes of injected text\ndescription: *payload\n---\n' > "$TMPD/anchor-alias.md"
  run check_frontmatter_shape "$TMPD/anchor-alias.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"anchor-alias.md"* ]] || return 1
}

@test "a merge key is detected" {
  printf -- '---\nname: x\n<<: *base\ndescription: hello\n---\n' > "$TMPD/merge-key.md"
  run check_frontmatter_shape "$TMPD/merge-key.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"merge-key.md"* ]] || return 1
}

@test "a whole-document flow mapping is detected" {
  # `{name: a, description: <長文>}` は従来 ^description: に当たらず合計 0 バイトで素通りしていた。
  printf -- '---\n{name: a, description: this text used to be counted as zero bytes}\n---\n' > "$TMPD/flow-map.md"
  run check_frontmatter_shape "$TMPD/flow-map.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"flow-map.md"* ]] || return 1
}

@test "a quoted key is detected" {
  # `"description": <長文>` も従来 ^description: に当たらず合計 0 バイトで素通りしていた。
  printf -- '---\nname: x\n"description": this text used to be counted as zero bytes\n---\n' > "$TMPD/quoted-key.md"
  run check_frontmatter_shape "$TMPD/quoted-key.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"quoted-key.md"* ]] || return 1
}

@test "a first line that is blank before the opening --- is detected" {
  printf -- '\n---\nname: x\ndescription: hi\n---\n' > "$TMPD/blank-first.md"
  run check_frontmatter_shape "$TMPD/blank-first.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"blank-first.md"* ]] || return 1
}

@test "a UTF-8 BOM before the opening --- is detected" {
  printf '\xEF\xBB\xBF---\nname: x\ndescription: hi\n---\n' > "$TMPD/bom-first.md"
  run check_frontmatter_shape "$TMPD/bom-first.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"bom-first.md"* ]] || return 1
}

@test "a %YAML directive line before the opening --- is detected" {
  printf -- '%%YAML 1.2\n---\nname: x\ndescription: hi\n---\n' > "$TMPD/yaml-directive.md"
  run check_frontmatter_shape "$TMPD/yaml-directive.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"yaml-directive.md"* ]] || return 1
}

@test "a document-end terminator of ... instead of --- is detected" {
  printf -- '---\nname: x\ndescription: hi\n...\n' > "$TMPD/dots-terminator.md"
  run check_frontmatter_shape "$TMPD/dots-terminator.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"dots-terminator.md"* ]] || return 1
}

@test "a frontmatter with no closing --- before EOF is detected" {
  printf -- '---\nname: x\ndescription: hi\nno closing marker\n' > "$TMPD/no-terminator.md"
  run check_frontmatter_shape "$TMPD/no-terminator.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no-terminator.md"* ]] || return 1
}

@test "a tab-indented nested key is detected" {
  printf -- '---\nmetadata:\n\tversion: 1\ndescription: hi\n---\n' > "$TMPD/tab-indent.md"
  run check_frontmatter_shape "$TMPD/tab-indent.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"tab-indent.md"* ]] || return 1
}

@test "a fully indented frontmatter with description is detected" {
  # frontmatter 全体を 2 スペース字下げすると YAML としてはトップレベルの description になるが、
  # 集計（sum_descriptions）は ^description: だけを数えて 0 バイトになる（issue #282）。
  printf -- '---\n  description: %s\n---\nbody\n' "$(head -c 3000 /dev/zero | tr '\0' x)" > "$TMPD/indented.md"
  run check_frontmatter_shape "$TMPD/indented.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"indented.md"* ]] || return 1
}

@test "a fully indented frontmatter with name and description is detected" {
  printf -- '---\n  name: x\n  description: hi\n---\nbody\n' > "$TMPD/indented-both.md"
  run check_frontmatter_shape "$TMPD/indented-both.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"indented-both.md"* ]] || return 1
}

@test "a genuine nested key other than description is still accepted" {
  printf -- '---\nmetadata:\n  version: 1\ndescription: hi\n---\n' > "$TMPD/nested-ok.md"
  run check_frontmatter_shape "$TMPD/nested-ok.md"
  [ "$status" -eq 0 ]
}

@test "an anchor inside a flow sequence is detected" {
  printf -- '---\ntags: [&p this payload rides inside a flow sequence anchor]\ndescription: hi\n---\n' > "$TMPD/flow-anchor.md"
  run check_frontmatter_shape "$TMPD/flow-anchor.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"flow-anchor.md"* ]] || return 1
}

@test "a backslash inside a quoted description is detected" {
  # \L のような U+2028 エスケープは書いた字面より解決後の値が大きくなる。
  printf -- '---\ndescription: "backslash \\L\\L\\L payload"\n---\n' > "$TMPD/backslash-quote.md"
  run check_frontmatter_shape "$TMPD/backslash-quote.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"backslash-quote.md"* ]] || return 1
}

@test "a description starting with a C0 control byte (0x01) is detected" {
  # 受理条件は「先頭 1 バイトが ASCII 英数字 / スラッシュ / 引用符 / 0x80 以上」。
  # 「印字可能 ASCII でない」で判定すると C0 制御文字が許可集合をすり抜ける。
  printf -- '---\ndescription: \001payload smuggled behind a control byte\n---\n' > "$TMPD/ctl-01.md"
  run check_frontmatter_shape "$TMPD/ctl-01.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ctl-01.md"* ]] || return 1
}

@test "a description starting with a C0 control byte (0x07) is detected" {
  printf -- '---\ndescription: \007payload smuggled behind a control byte\n---\n' > "$TMPD/ctl-07.md"
  run check_frontmatter_shape "$TMPD/ctl-07.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ctl-07.md"* ]] || return 1
}

@test "a description starting with DEL (0x7F) is detected" {
  printf -- '---\ndescription: \177payload smuggled behind a control byte\n---\n' > "$TMPD/ctl-7f.md"
  run check_frontmatter_shape "$TMPD/ctl-7f.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ctl-7f.md"* ]] || return 1
}

# 先頭バイト判定の fixture 一覧。各行は「期待する verdict（1=通る / 0=落ちる） パス」。
# 落ちる/通るの両方を 1 か所に置き、既定 awk での個別検査と awk 実装間の一致検査の
# どちらもこの同じ一覧を回す（片方だけ更新されて食い違うのを防ぐ）。
# 0x09（タブ）は値の取り出しでストリップされるので対象外。
first_byte_fixtures() {
  local d="$TMPD/first-byte" oct
  mkdir -p "$d"
  # 落ちる先頭バイト: NUL・C0 制御文字・DEL・許可集合に無い ASCII 記号
  for oct in 000 001 037 177 076 174 055 052 046 041 045 100 140 133 173; do
    printf -- '---\ndescription: \'"$oct"'x\n---\n' > "$d/bad-$oct.md"
    printf '0 %s\n' "$d/bad-$oct.md"
  done
  # 通る先頭バイト: ASCII 英数字（a / Z / 0）・スラッシュ・0x80・0xFF
  for oct in 141 132 060 057 200 377; do
    printf -- '---\ndescription: \'"$oct"'x\n---\n' > "$d/good-$oct.md"
    printf '1 %s\n' "$d/good-$oct.md"
  done
  # 通る: 同じ引用符で終端する引用値と、0xE6 で始まるマルチバイト値
  printf -- '---\ndescription: "quoted value"\n---\n' > "$d/good-dq.md"
  printf '1 %s\n' "$d/good-dq.md"
  printf -- '---\ndescription: %s\n---\n' "'quoted value'" > "$d/good-sq.md"
  printf '1 %s\n' "$d/good-sq.md"
  printf -- '---\ndescription: 日本語の説明\n---\n' > "$d/good-ja.md"
  printf '1 %s\n' "$d/good-ja.md"
}

# 一覧を配列に読み込む（`while read` の中で run を呼ばないため先に展開する）。
read_first_byte_fixtures() {
  local line
  FIXTURES=()
  while IFS= read -r line; do FIXTURES+=("$line"); done < <(first_byte_fixtures)
}

@test "a file containing a NUL byte is rejected without relying on awk" {
  # awk 実装で NUL の扱いが違う（macOS awk は文字列終端、gawk は保持）ため、
  # NUL だけは awk に渡す前にバイト数一致で落とす。
  printf -- '---\ndescription: \000payload smuggled behind a NUL\n---\n' > "$TMPD/nul.md"
  run check_frontmatter_shape "$TMPD/nul.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"nul.md"* ]] || return 1
}

@test "a description key with no value at all is rejected" {
  # 条件 5 は「先頭 1 バイトが許可集合のいずれか」を無条件で要求する。値が空だと
  # 先頭バイトが存在せず条件を満たしようがないので、空値を例外扱いして検査を
  # 飛ばしてはならない（飛ばすと「拒否すべきものを見落として通す」列挙漏れになる）。
  printf -- '---\nname: x\ndescription:\n---\n' > "$TMPD/empty-desc.md"
  run check_frontmatter_shape "$TMPD/empty-desc.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"empty-desc.md"* ]] || return 1
}

@test "a description value made only of spaces is rejected" {
  # 値の取り出しで後続の空白がストリップされるため、空白のみの値も空値と同じ扱いになる。
  printf -- '---\nname: x\ndescription:  \n---\n' > "$TMPD/blank-desc.md"
  run check_frontmatter_shape "$TMPD/blank-desc.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"blank-desc.md"* ]] || return 1
}

@test "every first byte outside the allowed set is rejected" {
  local line expected path
  read_first_byte_fixtures
  [ "${#FIXTURES[@]}" -eq 24 ]
  for line in "${FIXTURES[@]}"; do
    expected=${line%% *}
    path=${line#* }
    [ "$expected" = "0" ] || continue
    run check_frontmatter_shape "$path"
    if [ "$status" -eq 0 ]; then
      echo "expected a violation but the guard passed: $path" >&2
      false
    fi
    [[ "$output" == *"$(basename "$path")"* ]] || return 1
  done
}

@test "every first byte inside the allowed set passes" {
  local line expected path
  read_first_byte_fixtures
  for line in "${FIXTURES[@]}"; do
    expected=${line%% *}
    path=${line#* }
    [ "$expected" = "1" ] || continue
    run check_frontmatter_shape "$path"
    if [ "$status" -ne 0 ]; then
      echo "expected the guard to pass but it flagged: $path ($output)" >&2
      false
    fi
    [ -z "$output" ]
  done
}

@test "every awk implementation on PATH agrees on the first-byte verdicts" {
  # CI（ubuntu-latest）は gawk、手元（macOS）は one true awk。判定が実装で割れると
  # 片方だけで素通りする経路ができるので、PATH にある全実装で verdict の並びを揃える。
  local line path a impl verdicts want=''
  local -a impls=()
  read_first_byte_fixtures
  for line in "${FIXTURES[@]}"; do want+="${line%% *}"; done
  for a in awk gawk mawk; do
    command -v "$a" >/dev/null 2>&1 && impls+=("$a")
  done
  # 既定の awk は必ず PATH にある（skip でこの検査を黙って無効化しない）。
  [ "${#impls[@]}" -ge 1 ]
  printf 'awk implementations under test: %s\n' "${impls[*]}" >&2
  for impl in "${impls[@]}"; do
    verdicts=''
    for line in "${FIXTURES[@]}"; do
      path=${line#* }
      if INJECTION_BUDGET_AWK="$impl" check_frontmatter_shape "$path" >/dev/null 2>&1; then
        verdicts+='1'
      else
        verdicts+='0'
      fi
    done
    if [ "$verdicts" != "$want" ]; then
      echo "awk=$impl verdicts=$verdicts want=$want" >&2
      false
    fi
  done
}

@test "a shape violation blocks the budget total instead of being silently summed" {
  # 常駐テスト「current total stays inside the budget」と同じ経路（先に書式検査、通らなければ
  # 合計を計算しない）を、実 repo を汚さずに検証する。
  printf -- '---\nargument-hint: &payload this description is forty-eight bytes of injected text\ndescription: *payload\n---\n' > "$TMPD/gate-check.md"
  local shape_violations
  shape_violations=$(check_frontmatter_shape "$TMPD/gate-check.md" || true)
  [ -n "$shape_violations" ]
  [[ "$shape_violations" == *"gate-check.md"* ]] || return 1
}

@test "a composite file using every allowed line form passes the guard" {
  # 5 形すべて（トップレベルキー／入れ子キー／並び項目／空行／コメント）と、値の途中に
  # * を含む行を 1 ファイルに詰め込んだ合成ファイル。今のリポジトリに実在する形の組み合わせ。
  printf -- '---\nname: x\n\n# comment line\ndescription: plain text\ntags: [a, b]\nmetadata:\n  version: 1\nallowed-tools:\n  - Bash(mkdir *)\n---\nbody\n' > "$TMPD/composite.md"
  run check_frontmatter_shape "$TMPD/composite.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a quoted description without a backslash passes the guard" {
  # .claude/commands/opsx/explore.md:3 に実在する形。
  printf -- '---\nname: x\ndescription: "Enter explore mode - think through ideas"\n---\n' > "$TMPD/quoted-ok.md"
  run check_frontmatter_shape "$TMPD/quoted-ok.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a description starting with a slash passes the guard" {
  # plugins/dev-workflow/commands/work-issue.md に実在する形。
  printf -- '---\nname: x\ndescription: /develop のエイリアス（旧名）\n---\n' > "$TMPD/slash-ok.md"
  run check_frontmatter_shape "$TMPD/slash-ok.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a frontmatter with no description key passes the guard" {
  # description を持たない frontmatter は 0 バイト計上が正直な結果なので違反にしない。
  printf -- '---\nname: x\nversion: 1.0.0\n---\n' > "$TMPD/no-desc.md"
  run check_frontmatter_shape "$TMPD/no-desc.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ══ 5-6. 聖域と変更手続き ════════════════════════════════════

@test "the budget file is matched by the SACRED regex of auto-merge.yml" {
  local sacred
  sacred=$(grep -m1 "SACRED='" "$REPO_ROOT/.github/workflows/auto-merge.yml" | sed "s/^ *SACRED='//; s/'\$//")
  [ -n "$sacred" ]
  run grep -qE "$sacred" <<< "tests/injection-budget.txt"
  [ "$status" -eq 0 ]
}

@test "the auto-merge invariants script lists the budget file as a must-match path" {
  run grep -c 'tests/injection-budget.txt' "$REPO_ROOT/scripts/test-auto-merge-workflow.sh"
  [ "$output" -ge 1 ]
}

@test "CLAUDE.md documents how to move the budget file" {
  run grep -c 'injection-budget' "$REPO_ROOT/CLAUDE.md"
  [ "$status" -eq 0 ]
  [ "$output" -ge 1 ]
  run grep -c '本文に理由' "$REPO_ROOT/CLAUDE.md"
  [ "$output" -ge 1 ]
}

@test "the budget convention is not placed under rules/" {
  # rules/*.md は全プロジェクトのセッションに注入される。このリポ固有の規約をそこに
  # 置くと、この change 自身が減らそうとしている固定分を増やすことになる。
  run grep -rn 'injection-budget' "$REPO_ROOT/rules/"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

# ── 予算を見直すときの診断手順（issue #712）─────────────────────
@test "the review procedure names the three diagnostic commands" {
  local doc="$REPO_ROOT/$REVIEW_DOC"
  [ -f "$doc" ]
  grep -qF '/doctor prompt-audit' "$doc"
  grep -qF '/skill-doctor' "$doc"
  grep -qF 'claude plugin details' "$doc"
}

@test "the review procedure records the Claude Code version it was checked on" {
  # 版の値は直書きしない（確かめ直して版を書き換えても落ちないよう、形だけを見る）。
  run grep -cE '[0-9]+\.[0-9]+\.[0-9]+' "$REPO_ROOT/$REVIEW_DOC"
  [ "$status" -eq 0 ]
  [ "$output" -ge 1 ]
}

@test "the review procedure is not written into CLAUDE.md or rules/" {
  # どちらも測定対象で、手順を書いた分だけ固定分が増える。
  run grep -rnE 'prompt-audit|skill-doctor' "$REPO_ROOT/CLAUDE.md" "$REPO_ROOT/rules/"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "a depth-of-thinking phrase is detected with its file and line" {
  printf 'first line\nEnter explore mode. Think deeply.\n' > "$TMPD/explore.md"
  printf 'じっくり読む。\nここはよく考えてから進める。\n' > "$TMPD/ja.md"
  run check_thinking_phrases "$TMPD/explore.md" "$TMPD/ja.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"explore.md:2:"* ]] || return 1
  [[ "$output" == *"ja.md:2:"* ]] || return 1
}

@test "emphasis words alone are not a depth-of-thinking violation" {
  printf '必ず確認する\nIMPORTANT: Do NOT guess\nYou MUST NEVER write code\n' > "$TMPD/emphasis.md"
  run check_thinking_phrases "$TMPD/emphasis.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "no depth-of-thinking phrase in rules, CLAUDE.md, output-styles, skills, .claude or .agents" {
  local hits
  if ! hits=$(list_thinking_phrase_targets | check_thinking_phrases_z); then
    echo "思考の深さを文で指示する言い回しが見つかった（該当の文を削る）:"
    printf '%s\n' "$hits"
    echo "openspec CLI の再生成で戻った場合も同じ文を削り直す。手順: $REVIEW_DOC"
    return 1
  fi
}

@test "the phrase check covers plugin skills and the generated .claude and .agents files" {
  run bash -c "$(declare -f list_thinking_phrase_targets list_synced_md list_plugin_skills list_plugin_category list_dir_files); REPO_ROOT='$REPO_ROOT'; list_thinking_phrase_targets | tr '\\000' '\\n'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"/rules/communication-style.md"* ]] || return 1
  [[ "$output" == *"/plugins/dev-workflow/skills/develop/SKILL.md"* ]] || return 1
  [[ "$output" == *"/.claude/commands/opsx/explore.md"* ]] || return 1
  [[ "$output" == *"/.claude/skills/openspec-explore/SKILL.md"* ]] || return 1
  [[ "$output" == *"/.agents/skills/openspec-explore/SKILL.md"* ]] || return 1
  [[ "$output" != *"/references/"* ]] || return 1
}

@test "rules carry no yoku-kangae phrase (issue 712 acceptance)" {
  run grep -rn 'よく考え' "$REPO_ROOT/rules/"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "a trailing YAML comment on a paths glob is stripped and still checked" {
  cat > "$TMPD/c.md" <<'EOF'
---
paths:
  - "**" # scope/rules
---
EOF
  run check_paths_globs "$TMPD/c.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"c.md"* ]] || return 1
  [ "$(frontmatter_paths_globs "$TMPD/c.md")" = "**" ]
}

@test "paths: null is a violation and does not leave the always-on listing" {
  printf -- '---\npaths: null\n---\nbody\n' > "$TMPD/n.md"
  run check_paths_globs "$TMPD/n.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"n.md"* ]] || return 1
  [ "$(list_always_on_md "$TMPD" | sum_files_z)" -eq "$(wc -c < "$TMPD/n.md")" ]
  [ "$(list_path_scoped_md "$TMPD" | sum_files_z)" -eq 0 ]
}

@test "paths: elements that are not non-empty strings reject the whole list" {
  # 数値・null・真偽値・空の要素・コメントだけの要素・入れ子・混在配列は、文字列の glob
  # として読まず、リスト全体を違反にして常時注入の除外にも使わない（部分抽出しない）
  local i=0 body
  for body in 'paths: [123]' 'paths: [null]' 'paths: [false]' 'paths: ["rules/x", 1]' \
              'paths: [["rules/x"]]' 'paths: [""]' \
              $'paths:\n  - null' $'paths:\n  - # scope/rules' $'paths:\n  -' \
              $'paths:\n  - "rules/x"\n  - ~'; do
    i=$((i + 1))
    printf -- '---\n%s\n---\nbody\n' "$body" > "$TMPD/t$i.md"
    [ -z "$(frontmatter_paths_globs "$TMPD/t$i.md")" ] || { echo "extracted: $body"; return 1; }
    run check_paths_globs "$TMPD/t$i.md"
    [ "$status" -ne 0 ] || { echo "not a violation: $body"; return 1; }
    if has_valid_paths "$TMPD/t$i.md"; then
      echo "treated as scoped: $body"
      return 1
    fi
  done
  [ "$(list_path_scoped_md "$TMPD" | sum_files_z)" -eq 0 ]
}

@test "paths: flow lists with trailing spaces and quoted scalars are read as strings" {
  printf -- '---\npaths: ["rules/**"]   \n---\nbody\n' > "$TMPD/f.md"
  [ "$(frontmatter_paths_globs "$TMPD/f.md")" = "rules/**" ]
  printf -- "---\npaths:\n  - '123'\n  - \"rules/a\"  # c\n---\nbody\n" > "$TMPD/q.md"
  [ "$(frontmatter_paths_globs "$TMPD/q.md")" = $'123\nrules/a' ]
  has_valid_paths "$TMPD/q.md"
}

@test "output-styles are counted in full even when a fixture carries paths" {
  mkdir -p "$TMPD/os"
  printf -- '---\npaths:\n  - "rules/**"\n---\nbody\n' > "$TMPD/os/s.md"
  [ "$(list_synced_md "$TMPD/os" | sum_files_z)" -eq "$(wc -c < "$TMPD/os/s.md")" ]
  # breakdown の output-styles 行は list_synced_md で数える（always_on 経由にしない）
  breakdown_def=$(declare -f breakdown)
  [[ "$breakdown_def" == *'list_synced_md "$REPO_ROOT/output-styles"'* ]] || return 1
  [[ "$breakdown_def" != *'list_always_on_md "$REPO_ROOT/output-styles"'* ]] || return 1
}

assert_invalid_paths_fixture() {
  local fixture="$TMPD/rule.md" body="$1" closing="${2----}"
  printf -- '---\n%s\n%s\n' "$body" "$closing" > "$fixture"
  [ -z "$(frontmatter_paths_globs "$fixture")" ] &&
    { run check_paths_globs "$fixture"; [ "$status" -eq 1 ]; } &&
    [ "$(list_always_on_md "$TMPD" | sum_files_z)" -eq "$(wc -c < "$fixture")" ] &&
    [ -z "$(list_path_scoped_md "$TMPD")" ] || {
    printf 'Invalid paths did not fail closed:\n%s\n' "$body"
    return 1
  }
}

@test "paths grammar rejects invalid block and flow elements without partial extraction" {
  local item failed=0
  for item in '""' "''" 'null' '~' 'false' 'ON' '123' '1:20' '2026-12-19' '+0x12' \
              '{rules/b: wrong}' 'rules/b: wrong' '["rules/b"]' '- rules/b' \
              '&anchor rules/b' '*anchor' '!!str rules/b' '|-' '"rules/b' '"rules/b"extra' \
              '"rules/\u0062"' "'rules/b''c'" '"rules/b"# comment'; do
    assert_invalid_paths_fixture "paths:"$'\n  - '"$item" || failed=1
    assert_invalid_paths_fixture "paths: [$item]" || failed=1
    assert_invalid_paths_fixture "paths:"$'\n  - "rules/a"\n  - '"$item" || failed=1
    assert_invalid_paths_fixture "paths: [\"rules/a\", $item]" || failed=1
  done
  assert_invalid_paths_fixture $'paths:\n  -' || failed=1
  assert_invalid_paths_fixture 'paths: [, "rules/a"]' || failed=1
  assert_invalid_paths_fixture 'paths: ["rules/a",,]' || failed=1
  assert_invalid_paths_fixture 'paths: ["rules/a", # comment]' || failed=1
  [ "$failed" -eq 0 ]
}

@test "paths grammar rejects invalid values and continuations" {
  local body failed=0
  for body in 'paths:' 'paths: # empty' 'paths: []' 'paths: scalar' 'paths: null' \
              'paths:[rules/a]' 'paths: [rules/a]# comment' \
              'paths: ["rules/a"' $'paths: ["rules/a",\n  "rules/b"]' \
              'paths: ["rules/a"] extra' $'paths: ["rules/a"]\n  extra' \
              $'paths:\n  - rules/a\n    extra' $'paths:\n  - rules/a\n    - rules/b' \
              $'paths:\n    - rules/a\n  - rules/b' $'paths:\n  - rules/a\n- rules/b' \
              $'paths:\n  - rules/a\n\t- rules/b' \
              $'paths: [rules/a]\nname: example\npaths: [rules/b]'; do
    assert_invalid_paths_fixture "$body" || failed=1
  done
  assert_invalid_paths_fixture 'paths: [rules/a]' '' || failed=1
  [ "$failed" -eq 0 ]
}

@test "paths grammar rejects duplicate keys with alternate spelling in either order" {
  local key list failed=0
  for key in 'paths : null' '"paths": null' "'paths':"; do
    for list in 'paths: ["rules/a"]' $'paths:\n  - "rules/a"'; do
      assert_invalid_paths_fixture "$list"$'\nname: example\n'"$key" || failed=1
      assert_invalid_paths_fixture "$list"$'\n'"$key" || failed=1
      assert_invalid_paths_fixture "$key"$'\nname: example\n'"$list" || failed=1
    done
  done
  [ "$failed" -eq 0 ]
}

@test "paths grammar preserves quoted punctuation and strips only outside comments" {
  local body fixture="$TMPD/rule.md"
  for body in \
    $'paths: # list\n  - rules/**  # glob\n  - "rules/a: b,c # d" # glob\n  - \'rules/e,f: g # h\'' \
    "paths: [rules/**, \"rules/a: b,c # d\", 'rules/e,f: g # h',]  # list"; do
    printf -- '---\n%s\nname: fixture\n---\nbody\n' "$body" > "$fixture"
    [ "$(frontmatter_paths_globs "$fixture")" = $'rules/**\nrules/a: b,c # d\nrules/e,f: g # h' ] || return 1
    run check_paths_globs "$fixture"
    [ "$status" -eq 0 ] || return 1
    [ "$(list_path_scoped_md "$TMPD" | sum_files_z)" -eq "$(wc -c < "$fixture")" ] || return 1
  done
}

@test "paths grammar leaves rules without the key in always-on accounting" {
  local fixture="$TMPD/rule.md"
  printf -- '---\nname: fixture\n---\npaths: [rules/a]\n' > "$fixture"
  [ -z "$(frontmatter_paths_globs "$fixture")" ] || return 1
  run check_paths_globs "$fixture"
  [ "$status" -eq 0 ] || return 1
  [ "$(list_always_on_md "$TMPD" | sum_files_z)" -eq "$(wc -c < "$fixture")" ] || return 1
  [ -z "$(list_path_scoped_md "$TMPD")" ]
}
