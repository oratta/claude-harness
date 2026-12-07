#!/usr/bin/env bash
# owner-standing-delegation.sh — 主が「今後も親がやって」と言った止まりの種類を、主の環境の一覧に積む・当てる・表示する・消す（#2020）。
#
# 使い方:
#   owner-standing-delegation.sh add --kind <種類> --said <主の発言の全文> --where "セッション <ID> / uuid <uuid>" --source <エピックの URL>
#       1 件追記し、"id <id>" を出す。<種類> に止まった理由の全文を渡しても、先頭から最初の「（」か「: 」の前までを種類にする。
#   owner-standing-delegation.sh match <種類か止まった理由の全文>
#       種類（同じ切り出し）が一覧の kind と完全一致する行があれば、その行（JSON）を出して exit 0。無ければ exit 1。
#   owner-standing-delegation.sh list
#       1 件 1 行で「id<TAB>記録日時<TAB>種類<TAB>出典<TAB>確認の場所<TAB>主の発言（改行・タブは空白）」を出す。
#   owner-standing-delegation.sh remove <id>
#       その行を消す。無い id は exit 1。
#
# 置き場: 環境変数 DEV_WORKFLOW_STANDING_DELEGATION_FILE が指すファイル（JSON Lines。欄は id・at・kind・said・where・source）。
#   パスを決め打ちせず、未設定か空なら add・list・remove は exit 3 で何も作らない（親は主に置き場を聞く）。match は exit 1（外れ）。
#   add は、書き込み先の存在するいちばん近い親ディレクトリが git の作業ツリーの中なら exit 3 で書かない
#   （カレントディレクトリでは判定しない。リポジトリの中に一覧を作らないため）。
# 断る種類（add が exit 2）: 主の回答の記録か主の承認が要る種類と、決まった返事の形や別の手順で扱う種類。
#   PR のリスク許容・聖域の変更の承認・破壊的な git 操作の承認・PR のマージ待ち・PR トークン上限
# 終了コード: 0 成功・当たり／1 外れ・無い id／2 引数の誤り・断る種類／3 置き場が未設定かリポジトリの中
set -euo pipefail

VAR=DEV_WORKFLOW_STANDING_DELEGATION_FILE
FILE="${DEV_WORKFLOW_STANDING_DELEGATION_FILE:-}"

usage() { sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

# 止まった理由の先頭から最初の「（」か「: 」の前まで（前後の空白を落とす）
kind_of() {
  local s="$1"
  s="${s%%（*}"
  s="${s%%: *}"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

need_file() {
  if [ -z "$FILE" ]; then
    echo "置き場が未設定: ${VAR}（主に一覧の置き場を聞く。パスを決めて書き込まない）" >&2
    exit 3
  fi
}

cmd="${1:-}"
[ -n "$cmd" ] || usage
shift

case "$cmd" in
  add)
    kind="" said="" where="" source=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --kind) [ "$#" -ge 2 ] || usage; kind="$2"; shift 2 ;;
        --said) [ "$#" -ge 2 ] || usage; said="$2"; shift 2 ;;
        --where) [ "$#" -ge 2 ] || usage; where="$2"; shift 2 ;;
        --source) [ "$#" -ge 2 ] || usage; source="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    need_file
    kind="$(kind_of "$kind")"
    for v in "$kind" "$said" "$where" "$source"; do
      if [ -z "${v//[[:space:]]/}" ]; then
        echo "空の引数がある: --kind・--said・--where・--source はどれも要る" >&2
        exit 2
      fi
    done
    case "$kind" in
      'PR のリスク許容'|'聖域の変更の承認'|'破壊的な git 操作の承認'|'PR のマージ待ち'|'PR トークン上限')
        echo "積めない種類: ${kind}（主の回答の記録か主の承認、または決まった返事の形や別の手順で扱う）" >&2
        exit 2 ;;
    esac
    # 書き込み先の、存在するいちばん近い親ディレクトリで作業ツリーの中かを判定する
    dir="$(dirname "$FILE")"
    while [ ! -d "$dir" ]; do dir="$(dirname "$dir")"; done
    if [ "$(git -C "$dir" rev-parse --is-inside-work-tree 2>/dev/null || true)" = "true" ]; then
      echo "置き場が git の作業ツリーの中: ${FILE}（リポジトリの中に一覧を作らない。主に外の置き場を聞く）" >&2
      exit 3
    fi
    mkdir -p "$(dirname "$FILE")"
    max=0
    if [ -s "$FILE" ]; then max="$(jq -s '[.[].id] | max // 0' "$FILE")"; fi
    id=$((max + 1))
    at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    jq -cn --argjson id "$id" --arg at "$at" --arg kind "$kind" --arg said "$said" \
      --arg where "$where" --arg source "$source" \
      '{id: $id, at: $at, kind: $kind, said: $said, where: $where, source: $source}' >>"$FILE"
    echo "id $id"
    ;;
  match)
    [ "$#" -eq 1 ] || usage
    [ -n "$FILE" ] && [ -s "$FILE" ] || exit 1
    k="$(kind_of "$1")"
    [ -n "$k" ] || exit 1
    out="$(jq -c --arg k "$k" 'select(.kind == $k)' "$FILE")"
    [ -n "$out" ] || exit 1
    printf '%s\n' "$out"
    ;;
  list)
    [ "$#" -eq 0 ] || usage
    need_file
    [ -s "$FILE" ] || exit 0
    jq -r '[(.id|tostring), .at, .kind, .source, .where, (.said | gsub("[\\n\\r\\t]"; " "))] | join("\t")' "$FILE"
    ;;
  remove)
    [ "$#" -eq 1 ] || usage
    case "$1" in ''|*[!0-9]*) usage ;; esac
    need_file
    [ -s "$FILE" ] || exit 1
    if ! jq -e -s --argjson id "$1" 'any(.[]; .id == $id)' "$FILE" >/dev/null; then exit 1; fi
    tmp="$(mktemp "$FILE.XXXXXX")"
    jq -c --argjson id "$1" 'select(.id != $id)' "$FILE" >"$tmp"
    mv "$tmp" "$FILE"
    ;;
  *) usage ;;
esac
