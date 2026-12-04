#!/usr/bin/env bash
# Codex から Claude のレビュー役への切り替えの記録と準備を 1 回で行う。
#
#   切り替える: review-switch-claude.sh --repo <o/r> --target <番号> --kind issue|pr \
#                 --from <変更前の profile 名> [--base-file <パス>] [--auto] [--codex-account <名前>] \
#                 --approval "<主の承認の発言の引用>" [--tmp-base <置き場>]
#   準備だけ:   review-switch-claude.sh --prepare-only [--tmp-base <置き場>]
#
# 順序: 短い一時ディレクトリ → その中に profile-file → 記録先へ `profile 変更:` を投稿。
# 標準出力（展開済みの絶対パス。起動文には $VAR でなくこの値を埋める）:
#   TMPDIR=<symlink 解決後のパス>   切り替えるときは続けて PROFILE=<名前> と PROFILE_FILE=<パス>
# 変更後の指定: 変更前の構成のうち review / impl-review だけ executor: claude（account=current）にした profile
#   <from>-claude-review。--auto のときだけ Codex の役の account を --codex-account（既定 current）にする（明示指定の --from / --base-file では他の役の account を変えない）。
# --auto: 無指定（自動選択）で始めたとき。記録の変更前を「無指定（直前の構成 <from>）」と書く。
# 置き場の既定は /tmp（--tmp-base か REVIEW_SWITCH_TMP_BASE で変える）。解決後のパスが 40 文字を超えたら失敗。
# exit code: 0 = 成功 / 1 = 引数エラー・承認なし・パス超過・投稿失敗（投稿失敗では作ったディレクトリを消す）
# 前提: gh（記録先へのコメント権限）・mktemp・jq
set -uo pipefail

repo="" target="" kind="" from="" base_file="" auto=0 codex_account="current"
approval="" have_approval=0 prepare_only=0 tmp_base="${REVIEW_SWITCH_TMP_BASE:-/tmp}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
max_len=40

fail() { echo "review-switch-claude: $1" >&2; exit 1; }
need() { [ -n "${2-}" ] || fail "$1 needs a value"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --repo) need "$1" "${2-}"; repo="$2"; shift 2 ;;
    --target) need "$1" "${2-}"; target="$2"; shift 2 ;;
    --kind) need "$1" "${2-}"; kind="$2"; shift 2 ;;
    --from) need "$1" "${2-}"; from="$2"; shift 2 ;;
    --base-file) need "$1" "${2-}"; base_file="$2"; shift 2 ;;
    --codex-account) need "$1" "${2-}"; codex_account="$2"; shift 2 ;;
    --approval) [ $# -ge 2 ] || fail "--approval needs a value"; approval="$2"; have_approval=1; shift 2 ;;
    --tmp-base) need "$1" "${2-}"; tmp_base="$2"; shift 2 ;;
    --auto) auto=1; shift ;;
    --prepare-only) prepare_only=1; shift ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) fail "unknown arg: $1" ;;
  esac
done

if [ "$prepare_only" -eq 0 ]; then
  [ -n "$repo" ] && [ -n "$target" ] || fail "--repo and --target are required"
  case "$kind" in issue|pr) ;; *) fail "--kind must be issue or pr" ;; esac
  [ -n "$from" ] || fail "--from is required"
  [ "$have_approval" -eq 1 ] && [ -n "$approval" ] || fail "--approval (owner's quoted approval) is required"
  command -v gh >/dev/null 2>&1 || fail "gh is required"
  command -v jq >/dev/null 2>&1 || fail "jq is required"
fi

# 置き場を symlink 解決し、解決後のパスで長さを判定する（rv-XXXXXX は 9 文字）
base_real="$(cd -P "$tmp_base" 2>/dev/null && pwd -P)" || fail "tmp base not found: $tmp_base"
if [ $(( ${#base_real} + 10 )) -gt "$max_len" ]; then
  fail "temp path would exceed ${max_len} chars: ${base_real}/rv-XXXXXX"
fi

# 変更前の profile を読む（作る前に検査する）
if [ "$prepare_only" -eq 0 ]; then
  src="${base_file:-${here}/../references/codex-role-profiles.json}"
  jq -e --arg n "$from" '.profiles[$n].roles' "$src" >/dev/null 2>&1 || fail "profile '$from' not found in $src"
fi

dir="$(mktemp -d "${base_real}/rv-XXXXXX")" || fail "mktemp failed"
dir="$(cd -P "$dir" && pwd -P)"

name="${from}-claude-review"
file="${dir}/profile.json"
if [ "$prepare_only" -eq 0 ]; then
  if ! jq --arg from "$from" --arg name "$name" --arg acct "$codex_account" --argjson auto "$auto" '
      .profiles[$from].roles as $r
      | {version: 2, profiles: {($name): {roles:
          ($r | with_entries(
            if .key == "review" or .key == "impl-review"
              then .value |= (.executor = "claude" | .account = "current")
            elif $auto == 1 and .value.executor == "codex" then .value.account = $acct
            else . end))}}}' "$src" > "$file"; then
    rm -rf "$dir"; fail "could not build the profile-file"
  fi
  if [ "$auto" -eq 1 ]; then before="無指定（直前の構成 ${from}）"; else before="$from"; fi
  body="$(printf 'profile 変更: %s → %s\n--profile %s --profile-file %s\n主の承認: %s' "$before" "$name" "$name" "$file" "$approval")"
  if ! gh "$kind" comment "$target" -R "$repo" --body "$body" >/dev/null; then
    rm -rf "$dir"; fail "could not post the record"
  fi
fi

echo "TMPDIR=${dir}"
if [ "$prepare_only" -eq 0 ]; then
  echo "PROFILE=${name}"
  echo "PROFILE_FILE=${file}"
fi
