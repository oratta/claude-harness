#!/usr/bin/env bash
# エピックごとの禁止の一覧を作り、書き換え、確かめる。親も子も G も「自分の一覧に当たる操作だけ止まって上に聞く」ための 1 本。
#
#   epic-denylist.sh init   --epic <E> [--repo <o>/<r>] [--preset <名> --said <原文> --session <ID>]（default 以外は --said・--session が要る）
#   epic-denylist.sh preset <名> --epic <E> [--repo <o>/<r>] --said <主の発言の原文> --session <親のセッション ID>
#   epic-denylist.sh allow  <項目> --epic <E> [--repo <o>/<r>] [--child <N>|<o>/<r>#<N>] [--target <対象>] --said <原文> --session <ID>
#   epic-denylist.sh allow  <項目> --standing [--preset <名>] --said <原文> --session <ID>
#     （preset・allow は --codex <Codex のホーム> <cwd> を足せる。Codex の親は自分のスレッド ID を --session に渡す）
#   epic-denylist.sh deny   <項目> --epic <E> [--repo <o>/<r>] [--child <N>|<o>/<r>#<N>]
#   epic-denylist.sh show   [--epic <E> [--repo <o>/<r>] [--child <N>|<o>/<r>#<N>]]（引数なしは子と G。EPIC_DENYLIST_FILE を読む）
#   epic-denylist.sh check  <項目> [--target <対象>] [--epic <E> [--repo <o>/<r>] [--child <N>|<o>/<r>#<N>]]
#   epic-denylist.sh post   --epic <E> [--repo <o>/<r>]
#   epic-denylist.sh notice --epic <E> [--repo <o>/<r>]（親が初回の主への報告の前に呼ぶ。前の委任を引き継いでいない知らせを 1 回だけ出す）
#   epic-denylist.sh copy   --epic <E> [--repo <o>/<r>] --child <N>|<o>/<r>#<N>   （epic-dispatch.sh が子の起動の前に呼ぶ）
#
# 置き場: ${EPIC_STATE_ROOT:-~/.claude/epic-state}/<o>.<r>-<E>/denylist/。リポジトリの中には作らない。
#   epic.txt          親の一覧（1 行 1 項目で <項目 ID>。# で始まる行は読まない）
#   epic.allow        親の一覧の対象を限った許し（<項目><TAB><対象>）
#   <o>.<r>-<N>.allow 子ごとの許し（<項目><TAB><対象>。対象が空なら項目ごと）
#   <o>.<r>-<N>.deny  子の保留（1 行 1 項目）。deny --child が書き、--target の無い allow --child だけが消す。
#                     保留した項目には、エピック全体の許し（項目ごと・対象を限ったもの）が効かない
#   <o>.<r>-<N>.txt   子のコピー（子は起動時の EPIC_DENYLIST_FILE で読む）。親の一覧からその子の項目ごとの許しを除き、
#                     対象を限った許しを `+<項目><TAB><対象>` の行で持つ
#   notice-pending    init が default で一覧を作ったが、知らせをまだ確かめていない印（notice が消す）
#   ../<o>.<r>-<E>.notice-done  notice が確かめ終えた記録。状態ディレクトリの外に置くので epic-dispatch.sh clear で消えない
#   preset / comment-url  今のプリセットの名前と、最後に投稿した `禁止の一覧` のコメントの URL（引数なしの show はコピーと同じ
#                     置き場の comment-url を読む）
# --repo を省くと、エピックのリポジトリは今の作業ツリーの origin から読む。子の番号だけならエピックと同じリポジトリ。
#
# プリセットは default と delegate。DEV_WORKFLOW_DENYLIST_PRESET_DIR の <名>.txt（主の環境の上書き）を、同梱の
# denylist-presets/<名>.txt より先に読む。allow --standing はその上書きのファイル（無ければ同梱を写して作る）から項目を消す。
# 書き換え（init・preset・allow・deny）のたびに、状態ディレクトリにある子の記録すべてのコピーを書き直し、エピックに 1 行目が
# `禁止の一覧` のコメントを新しく 1 件足す。
#
# exit: check は 0 = 許可（一覧に無い・対象を限った許しに当たる）/ 1 = 禁止（一覧にある・一覧のファイルが無い・読めない・
#       EPIC_DENYLIST_FILE が未設定）/ 2 = 知らない項目 ID・プリセット名・使い方の誤り。引数なしの show は EPIC_DENYLIST_FILE が
#       無い・読めなければ 1。
#       ほかは 0 = 完了 / 1 = 読み書きの失敗 / 2 = 使い方の誤り（allow sanctuary に --child が無い・--standing で消せない項目を含む）
#       / 3 = --standing の置き場が未設定か空か git の作業ツリーの中（書かない）/ 4 = ファイルは書いたがコメントの投稿に失敗
#       （親は post で投稿し直す）。
# 緩める側（allow・preset・default 以外の init --preset。--standing を含む）は、--said の原文を owner-reply-check.sh [--codex <home> <cwd>] --locate <--session> <--said> で
# 親のセッションの会話ログに探し、MATCHES=0（見つからない・確かめられない）なら exit 2 で断る。見つかった発言のうち
# timestamp がいちばん新しいものの uuid を、コメントと --standing の行の「主の発言: セッション <ID> / uuid <uuid>」に書く。
# 子（EPIC_DENYLIST_FILE が設定されている）からは check・show だけを受け、ほかは exit 2 で断る（子は自分の一覧を書き換えない）。
# 正本: specs/dev-workflow-epic-denylist.md。
set -uo pipefail

here="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"
# shellcheck source=epic-state.sh
. "$here/epic-state.sh"

PRESETS="default delegate"
STANDING_FIXED="production money external irreversible owner-only sanctuary grant pr-risk pr-merge"

die() { echo "epic-denylist: $1" >&2; exit "${2:-1}"; }
usage_err() { die "$1" 2; }

[ $# -ge 1 ] || usage_err "usage: epic-denylist.sh <init|preset|allow|deny|show|check|post|copy|notice> ..."
cmd="$1"; shift
item=""
case "$cmd" in
  preset|allow|deny|check) [ $# -ge 1 ] && [ "${1#--}" = "$1" ] || usage_err "$cmd needs an argument"; item="$1"; shift ;;
  init|show|post|copy|notice) ;;
  *) usage_err "unknown command: $cmd" ;;
esac

epic=""; repo=""; child=""; target=""; said=""; session=""; where=""; preset_opt=""; standing=""; codex=()
while [ $# -gt 0 ]; do
  case "$1" in
    --standing) standing=1; shift; continue ;;
    --codex) [ $# -ge 3 ] || usage_err "--codex needs <codex-home> <cwd>"; codex=(--codex "$2" "$3"); shift 3; continue ;;
    --epic|--repo|--child|--target|--said|--session|--preset)
      [ $# -ge 2 ] || usage_err "$1 needs a value" ;;
    *) usage_err "unknown argument: $1" ;;
  esac
  case "$1" in
    --epic) epic="$2" ;; --repo) repo="$2" ;; --child) child="$2" ;; --target) target="$2" ;;
    --said) said="$2" ;; --session) session="$2" ;; --preset) preset_opt="$2" ;;
  esac
  shift 2
done

# 同梱のプリセットの項目 ID（default が全部を持つ）
# ファイルの一覧の行（# と + で始まる行を除く）に項目 ID があるか
has_item() { awk -F'\t' -v k="$2" '!/^[#+]/ && $1 == k { f = 1 } END { exit !f }' "$1"; }
is_known() { has_item "$here/denylist-presets/default.txt" "$1"; }
is_preset() { case " $PRESETS " in *" $1 "*) return 0 ;; esac; return 1; }
desc_of() { grep -v '^#' "$here/denylist-presets/default.txt" | awk -F'\t' -v k="$1" '$1 == k { print; exit }'; }

preset_file() {
  local d="${DEV_WORKFLOW_DENYLIST_PRESET_DIR:-}"
  if [ -n "$d" ] && [ -f "$d/$1.txt" ]; then printf '%s' "$d/$1.txt"; else printf '%s' "$here/denylist-presets/$1.txt"; fi
}

# 子は自分の一覧を読む（check・show）だけ。書き換え・投稿・コピーの書き直しは親がする
if [ -n "${EPIC_DENYLIST_FILE:-}" ]; then
  case "$cmd" in check|show) ;; *) usage_err "$cmd is refused in a child (EPIC_DENYLIST_FILE is set). only the parent rewrites the denylist" ;; esac
fi

# 緩める側の主の発言を、親のセッションの会話ログで見つける（見つからなければ exit 2）。見つけた発言の場所を where に入れる
need_said() {
  local out uuid
  [ -n "$said" ] && [ -n "$session" ] || usage_err "$cmd needs --said <the owner's words> and --session <the parent's session id>"
  out="$(bash "$here/owner-reply-check.sh" ${codex[@]+"${codex[@]}"} --locate "$session" "$said" 2>/dev/null)"
  uuid="$(printf '%s\n' "$out" | awk '/^MATCH: / { print $2 "\t" $3 }' | sort | tail -n 1 | cut -f2)"
  if ! printf '%s\n' "$out" | grep -qE '^MATCHES=[1-9]' || [ -z "$uuid" ]; then
    usage_err "$cmd: the owner's words were not found in session $session by owner-reply-check.sh --locate (MATCHES=0). nothing written"
  fi
  where="セッション $session / uuid $uuid"
}

case "$cmd" in preset) is_preset "$item" || usage_err "unknown preset: $item" ;;
  allow|deny|check) is_known "$item" || usage_err "unknown item: $item" ;; esac
[ -z "$preset_opt" ] || is_preset "$preset_opt" || usage_err "unknown preset: $preset_opt"

# 一覧のファイル（1 つ）を読んで、check の判定を返す
check_file() {
  local f="$1" it="$2" tg="$3"
  [ -n "$f" ] && [ -f "$f" ] && [ -r "$f" ] || return 1
  has_item "$f" "$it" || { [ $? -eq 1 ]; return; }  # 1 は項目なし（許可）。読み取りの失敗は禁止
  [ -n "$tg" ] || return 1
  awk -F'\t' -v k="+$it" -v t="$tg" '$1 == k && $2 == t { f = 1 } END { exit !f }' "$f"
}

# --standing: 主の環境のプリセットの上書きから項目を消す
if [ "$cmd" = allow ] && [ -n "$standing" ]; then
  [ -z "$epic$child$target$repo" ] || usage_err "--standing does not take --epic, --repo, --child or --target"
  case " $STANDING_FIXED " in *" $item "*) usage_err "$item は --standing で消せない（禁止事項の 7 項目と pr-risk・pr-merge）" ;; esac
  d="${DEV_WORKFLOW_DENYLIST_PRESET_DIR:-}"
  [ -n "$d" ] || die "DEV_WORKFLOW_DENYLIST_PRESET_DIR is not set" 3
  anc="$d"; while [ ! -d "$anc" ]; do anc="$(dirname "$anc")"; done
  if git -C "$anc" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    die "DEV_WORKFLOW_DENYLIST_PRESET_DIR is inside a git work tree: $d" 3
  fi
  need_said
  name="${preset_opt:-default}"
  mkdir -p "$d" || die "cannot create $d"
  f="$d/$name.txt"
  [ -f "$f" ] || cp "$here/denylist-presets/$name.txt" "$f" || die "cannot write $f"
  tmp="$f.tmp.$$"
  { awk -F'\t' -v k="$item" '/^#/ || $1 != k' "$f"
    printf '# %s allow %s — 主の発言: %s — %s\n' "$(es_now)" "$item" "$where" "$(printf '%s' "$said" | tr '\n' ' ')"
  } > "$tmp" && mv "$tmp" "$f" || die "cannot write $f"
  echo "standing $name $item"
  exit 0
fi

# check と show を EPIC_DENYLIST_FILE で（子と子のサブエージェントと G）。show は同じ置き場の comment-url を出す
if { [ "$cmd" = check ] || [ "$cmd" = show ]; } && [ -z "$epic" ]; then
  [ -z "$child" ] || usage_err "--child needs --epic"
  if [ "$cmd" = check ]; then check_file "${EPIC_DENYLIST_FILE:-}" "$item" "$target"; exit $?; fi
  f="${EPIC_DENYLIST_FILE:-}"
  [ -n "$f" ] && [ -f "$f" ] && [ -r "$f" ] || exit 1
  cat "$f" || exit 1
  printf 'comment: %s\n' "$(cat "$(dirname "$f")/comment-url" 2>/dev/null || echo なし)"
  exit 0
fi

[[ "$epic" =~ ^[0-9]+$ ]] || usage_err "--epic <number> is required"
es_root_init || exit 1
if [ -z "$repo" ]; then repo="$(es_epic_repo)" || exit 1; fi
repo="$(es_lower "$repo")"
[[ "$repo" =~ ^[a-z0-9-]+/[a-z0-9._-]+$ ]] || usage_err "--repo must be <owner>/<repo>"
EDIR="$ES_ROOT/$(es_name "$repo" "$epic")"
DL="$EDIR/denylist"
# 読めない保留を「保留なし」と扱わない。何も書き換える前に止める（check は exit 1 = 禁止）
# 保留はここで全部読み切り、以後は写し（SNAP）だけを読む。読めなければ何も書き換えていないうちに止まる
SNAP="$(mktemp -d)" || die "cannot create a temporary directory"
trap 'rm -rf "$SNAP"' EXIT
for h in "$DL"/*.deny; do
  [ -e "$h" ] || continue
  { [ -f "$h" ] && cat "$h" > "$SNAP/${h##*/}"; } || die "cannot read the hold file $h"
done

child_name=""; child_label=""
if [ -n "$child" ]; then
  es_valid_arg "$child" || usage_err "--child must be <N> or <owner>/<repo>#<N>"
  es_parse_arg "$child"
  child_name="$(es_name "${ES_ARG_REPO:-$repo}" "$ES_ARG_NUM")"
  if [ -z "$ES_ARG_REPO" ] || [ "$ES_ARG_REPO" = "$repo" ]; then child_label="#$ES_ARG_NUM"; else child_label="$ES_ARG_REPO#$ES_ARG_NUM"; fi
fi

wfile() { local t="$1.tmp.$$"; cat > "$t" && mv "$t" "$1" || die "cannot write $1"; }

# 子のコピーの中身（親の一覧 − 子の項目ごとの許し、対象を限った許しは + の行）
render_child() {
  local name="$1" a="$DL/$1.allow" whole="" held="" i
  [ -f "$a" ] && whole="$(awk -F'\t' '$2 == "" { printf "%s ", $1 }' "$a")"
  # 読み取りに失敗したら中身を出さずに失敗を返す（呼び出し側は元のコピーを残す）
  if [ -e "$SNAP/$name.deny" ]; then held="$(cat "$SNAP/$name.deny")" || return 1; held="${held//$'\n'/ }"; fi
  printf '# エピック %s#%s の禁止の一覧の子 %s のコピー（epic-denylist.sh が書く。手で書き換えない）\n' "$repo" "$epic" "$name"
  awk -F'\t' -v w="$whole" 'BEGIN { n = split(w, a, " "); for (i = 1; i <= n; i++) s[a[i]] = 1 } !/^#/ && !($1 in s)' "$DL/epic.txt" || return 1
  # 保留した項目は、エピック全体で許してあってもこの子には残す
  for i in $held; do has_item "$DL/epic.txt" "$i" || desc_of "$i" || return 1; done
  [ -f "$DL/epic.allow" ] && { awk -F'\t' -v h="$held" 'BEGIN { n = split(h, a, " "); for (i = 1; i <= n; i++) s[a[i]] = 1 } !($1 in s) { print "+" $1 "\t" $2 }' "$DL/epic.allow" || return 1; }
  [ ! -f "$a" ] || awk -F'\t' '$2 != "" { print "+" $1 "\t" $2 }' "$a" || return 1
  return 0
}

# 状態ディレクトリにある子の記録（*.json）と、許しかコピーのある子すべて
children() {
  { for f in "$EDIR"/*.json "$DL"/*.allow "$DL"/*.deny "$DL"/*.txt; do
      [ -e "$f" ] || continue
      b="${f##*/}"; b="${b%.*}"
      [ "$b" = epic ] || printf '%s\n' "$b"
    done; } | sort -u
}

# 作りきれたときだけ置き換える
write_child() {
  local t="$DL/$1.txt.tmp.$$"
  render_child "$1" > "$t" || { rm -f "$t"; die "cannot make the copy of $1"; }
  mv "$t" "$DL/$1.txt" || die "cannot write $DL/$1.txt"
}
copy_all() { local c; for c in $(children); do write_child "$c"; done; }

# 区切りの「、」は awk でつなぐ（paste -d は C ロケールや GNU paste で区切りを 1 バイトずつ使い、「、」が割れる）
parent_ids() { grep -v '^#' "$DL/epic.txt" | cut -f1 | awk 'NR > 1 { printf "、" } { printf "%s", $0 } END { print "" }'; }

comment_body() {
  local op="$1" c lines=""
  printf '禁止の一覧\n'
  printf 'プリセット: %s\n' "$(cat "$DL/preset" 2>/dev/null || echo default)"
  printf '変更: %s\n' "$op"
  if [ -n "$said" ]; then printf '主の発言: %s — %s\n' "$where" "$said"; else printf '主の発言: なし\n'; fi
  printf '親の一覧: %s\n' "$(parent_ids)"
  [ ! -s "$DL/epic.allow" ] || { printf 'エピック全体の対象を限った許し:\n'; awk -F'\t' '{ print "- " $1 " " $2 }' "$DL/epic.allow"; }
  for c in $(children); do
    [ -f "$DL/$c.allow" ] || continue
    read -r crepo cnum <<<"$(es_split_name "$c")"
    if [ "$crepo" = "$repo" ]; then lbl="#$cnum"; else lbl="$crepo#$cnum"; fi
    lines="$lines${lines:+$'\n'}$(awk -F'\t' -v l="$lbl" '{ if ($2 == "") print "- 子 " l ": " $1; else print "- 子 " l ": " $1 " " $2 }' "$DL/$c.allow")"
  done
  if [ -n "$lines" ]; then printf '子ごとの許し:\n%s\n' "$lines"; else printf '子ごとの許し: なし\n'; fi
  local holds=""
  for c in $(children); do
    [ -s "$SNAP/$c.deny" ] || continue
    read -r crepo cnum <<<"$(es_split_name "$c")"
    if [ "$crepo" = "$repo" ]; then lbl="#$cnum"; else lbl="$crepo#$cnum"; fi
    holds="$holds${holds:+$'\n'}$(awk -v l="$lbl" '{ print "- 子 " l ": " $0 }' "$SNAP/$c.deny")"
  done
  [ -z "$holds" ] || printf '子ごとの保留:\n%s\n' "$holds"
}

post() {
  local url
  url="$(gh issue comment "$epic" -R "$repo" --body "$(comment_body "$1")" 2>/dev/null)" && [ -n "$url" ] || {
    echo "epic-denylist: cannot post the 禁止の一覧 comment on #${epic}. retry: epic-denylist.sh post --epic ${epic} --repo ${repo}" >&2
    exit 4; }
  printf '%s\n' "$url" | wfile "$DL/comment-url" || exit 1
  echo "posted $url"
}

need_list() { [ -f "$DL/epic.txt" ] || die "no denylist for epic #$epic (run init first)"; }
set_preset() { grep -v '^#' "$(preset_file "$1")" | wfile "$DL/epic.txt" || exit 1; printf '%s\n' "$1" | wfile "$DL/preset" || exit 1; }

case "$cmd" in
  init)
    # default 以外から始めるのは一覧を緩めることなので、主の発言が要る（見つからなければ何も作らない）
    [ "${preset_opt:-default}" = default ] || need_said
    mkdir -p "$DL" || die "cannot create $DL"
    if [ -f "$DL/epic.txt" ]; then echo "exists $DL/epic.txt"; copy_all; exit 0; fi
    set_preset "${preset_opt:-default}"
    # 一覧を作ったこのときだけ印を置く。最初の init は epic-dispatch.sh が呼び出力を捨てるので、知らせは notice で出す
    [ "${preset_opt:-default}" != default ] || [ -f "$EDIR.notice-done" ] || : > "$DL/notice-pending" || die "cannot write $DL/notice-pending"
    copy_all
    post "init ${preset_opt:-default}"
    ;;
  preset)
    need_said; need_list
    set_preset "$item"; copy_all; post "preset $item"
    ;;
  allow)
    need_said; need_list
    [ "$item" != sanctuary ] || [ -n "$child" ] || usage_err "allow sanctuary needs --child (聖域はエピック全体では許さない)"
    if [ -n "$child" ]; then
      a="$DL/$child_name.allow"
      { [ -f "$a" ] && awk -F'\t' -v k="$item" -v t="$target" '!($1 == k && $2 == t)' "$a"; printf '%s\t%s\n' "$item" "$target"; } | wfile "$a.new" || exit 1
      mv "$a.new" "$a" || die "cannot write $a"
      # 子を名指しした項目ごとの許しだけが保留を解く
      h="$DL/$child_name.deny"; sn="$SNAP/$child_name.deny"
      if [ -z "$target" ] && [ -e "$sn" ]; then
        left="$(awk -v k="$item" '$0 != k' "$sn")" || die "cannot read the hold file $h"
        { [ -z "$left" ] || printf '%s\n' "$left"; } | wfile "$sn" || exit 1
        wfile "$h" < "$sn"
      fi
    elif [ -n "$target" ]; then
      a="$DL/epic.allow"
      { [ -f "$a" ] && awk -F'\t' -v k="$item" -v t="$target" '!($1 == k && $2 == t)' "$a"; printf '%s\t%s\n' "$item" "$target"; } | wfile "$a.new" || exit 1
      mv "$a.new" "$a" || die "cannot write $a"
    else
      awk -F'\t' -v k="$item" '$1 != k' "$DL/epic.txt" | wfile "$DL/epic.txt" || exit 1
    fi
    copy_all
    post "allow $item${child:+ --child $child_label}${target:+ --target $target}"
    ;;
  deny)
    need_list
    [ -z "$target" ] || usage_err "deny does not take --target"
    if [ -n "$child" ]; then
      # 子ごとの deny は子の許しを戻し、保留を残す（後のエピック全体の許しもこの子には効かない）
      h="$DL/$child_name.deny"; sn="$SNAP/$child_name.deny"
      left=""
      if [ -e "$sn" ]; then left="$(awk -v k="$item" '$0 != k' "$sn")" || die "cannot read the hold file $h"; fi
      { [ -z "$left" ] || printf '%s\n' "$left"; printf '%s\n' "$item"; } | wfile "$sn" || exit 1
      wfile "$h" < "$sn"
      a="$DL/$child_name.allow"
      [ ! -f "$a" ] || awk -F'\t' -v k="$item" '$1 != k' "$a" | wfile "$a" || exit 1
    else
      if ! has_item "$DL/epic.txt" "$item"; then
        desc_of "$item" >> "$DL/epic.txt" || die "cannot write $DL/epic.txt"
      fi
      for a in "$DL"/*.allow; do
        [ -e "$a" ] || continue
        awk -F'\t' -v k="$item" '$1 != k' "$a" | wfile "$a" || exit 1
      done
    fi
    copy_all
    post "deny $item${child:+ --child $child_label}"
    ;;
  notice)
    # 開いているエピックに前の仕組みの `主の委任:` のコメントがあれば、引き継いでいないことを 1 回だけ出す（一覧は変えない）
    need_list
    [ -f "$DL/notice-pending" ] || exit 0
    if [ "$(cat "$DL/preset" 2>/dev/null)" = default ]; then
      last="$(gh issue view "$epic" -R "$repo" --json state,comments --jq '
        if .state == "OPEN" then
          [.comments[] | select(.authorAssociation | . == "OWNER" or . == "MEMBER" or . == "COLLABORATOR")
            | .body | select(startswith("主の委任:")) | split("\n")[0]] | last // ""
        else "" end' 2>/dev/null)" || die "cannot read the comments of #$epic. retry: epic-denylist.sh notice --epic $epic --repo $repo"
      case "$last" in
        ""|"主の委任: 取り消し"*) ;;
        *) echo "前の委任は引き継いでいない。任せるなら「このエピックは任せる」と打つ" ;;
      esac
    fi
    : > "$EDIR.notice-done" || die "cannot write $EDIR.notice-done"
    rm -f "$DL/notice-pending"
    ;;
  copy)
    [ -n "$child" ] || usage_err "copy needs --child"
    need_list
    write_child "$child_name"
    printf '%s\n' "$DL/$child_name.txt"
    ;;
  show)
    need_list
    if [ -n "$child" ]; then render_child "$child_name" || die "cannot make the copy of $child_name"; else cat "$DL/epic.txt"; [ ! -f "$DL/epic.allow" ] || awk -F'\t' '{ print "+" $1 "\t" $2 }' "$DL/epic.allow"; fi
    printf 'comment: %s\n' "$(cat "$DL/comment-url" 2>/dev/null || echo なし)"
    ;;
  post)
    need_list
    post "post"
    ;;
  check)
    [ -f "$DL/epic.txt" ] || exit 1
    tmp="$(mktemp)" || exit 1
    if [ -n "$child" ]; then render_child "$child_name" > "$tmp" || { rm -f "$tmp"; exit 1; }
    else { cat "$DL/epic.txt"; [ ! -f "$DL/epic.allow" ] || awk -F'\t' '{ print "+" $1 "\t" $2 }' "$DL/epic.allow"; } > "$tmp"; fi
    check_file "$tmp" "$item" "$target"; rc=$?
    rm -f "$tmp"
    exit "$rc"
    ;;
esac
