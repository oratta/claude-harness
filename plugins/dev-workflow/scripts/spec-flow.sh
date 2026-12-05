#!/usr/bin/env bash
# spec-flow.sh — 記録先のコメントとリポジトリの地図から、仕様化の流れ（scenario / openspec）を決める。
#
# 使い方: spec-flow.sh <owner/repo> <記録先番号>
# 出力: FLOW=scenario|openspec と REASON=<既存の判断|地図なし|判断なし|シナリオの判断>
# 終了コード: 0 = 決まった / 1 = 引数不足・コメントの取得失敗
#
# 決め方（上から順に当てる）:
#   1. 1 行目が ^仕様化判断: する$ のコメントのうち、2 行目以降に ^通し方: シナリオ$ の行を持たないものが
#      1 件でもあれば openspec（既存の判断。進行中の変更はいままでの流れで最後まで通す）
#   2. リポジトリの根に specs/index.md（地図）が無ければ openspec（地図なし）
#   3. それ以外は scenario（判断なし / シナリオの判断）
#
# FLOW は W が仕様化判断を投稿する前に流れを決めるための値。「する」の判断が無い記録先
# （「しない」や軽い通し方だけ）でも、地図があれば scenario を返す。
# ゲートの変えるテストの確認と合格判定は、FLOW ではなく最新の仕様化判断の「通し方: シナリオ」の行で決める
# （pr-review-gate の stages/prepare-scenario.md と stages/pass.md の SCN）。
#
# 環境変数（テスト用）:
#   SPEC_FLOW_COMMENTS_FILE  gh api --paginate --slurp と同じ形の JSON。あれば gh を呼ばずにそれを読む
#   SPEC_FLOW_ROOT           リポジトリの根。無ければ git rev-parse --show-toplevel
#
# 守備範囲:
#   - 想定する入力: 記録先のコメント（W と本体が書く）と、作業ツリーの根に地図があるかどうか
#   - 拾いたい誤り: 進行中の変更が途中で流れを変えること、地図の無いリポジトリが新しい流れに入ること
#   - 通ることを許す入力: OWNER など以外が書いた判断のコメント（投稿者で絞らない）、
#     地図の無い古い base から切った worktree（地図なしとして、いままでの流れになる）
#   - 穴が見つかるたびに塞ぎ切ることを完了条件にしない（塞ぎ切ることを完了条件にしない）
set -euo pipefail

if [ $# -lt 2 ]; then
  echo "usage: $0 <owner/repo> <記録先番号>" >&2
  exit 1
fi
repo="$1"; rec="$2"

if [ -n "${SPEC_FLOW_COMMENTS_FILE:-}" ]; then
  json="$(cat "$SPEC_FLOW_COMMENTS_FILE" 2>/dev/null)" || { echo "failed to read $SPEC_FLOW_COMMENTS_FILE" >&2; exit 1; }
else
  json="$(gh api --paginate --slurp "repos/$repo/issues/$rec/comments" 2>/dev/null)" || { echo "failed to fetch comments: $repo#$rec" >&2; exit 1; }
fi

# 出力: 「openspec 側の する」の件数 と 「シナリオの する」の件数（空白区切り）
counts="$(printf '%s' "$json" | python3 -c '
import json, re, sys
pages = json.load(sys.stdin)
plain = scen = 0
for page in pages:
    for c in page:
        lines = (c.get("body") or "").replace("\r\n", "\n").split("\n")
        if lines[0] != "仕様化判断: する":
            continue
        if "通し方: シナリオ" in lines[1:]:
            scen += 1
        else:
            plain += 1
print(plain, scen)
' 2>/dev/null)" || { echo "failed to parse comments: $repo#$rec" >&2; exit 1; }
plain="${counts% *}"; scen="${counts#* }"

if [ "$plain" -gt 0 ]; then
  echo "FLOW=openspec"; echo "REASON=既存の判断"; exit 0
fi

root="${SPEC_FLOW_ROOT:-}"
if [ -z "$root" ]; then
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not in a git repository" >&2; exit 1; }
fi
if [ ! -f "$root/specs/index.md" ]; then
  echo "FLOW=openspec"; echo "REASON=地図なし"; exit 0
fi

echo "FLOW=scenario"
if [ "$scen" -gt 0 ]; then echo "REASON=シナリオの判断"; else echo "REASON=判断なし"; fi
