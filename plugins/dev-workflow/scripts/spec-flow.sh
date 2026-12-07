#!/usr/bin/env bash
# spec-flow.sh — 記録先のコメントと目次 specs/index.md の有無から、仕様化の流れとセットアップの要否を決める。
#
# 使い方: spec-flow.sh <owner/repo> <記録先番号>
# 出力: FLOW=scenario|openspec、REASON=<既存の判断|判断なし|シナリオの判断>、
#       FLOW=scenario のときだけ SETUP=要る|不要（要るなら W は spec-setup.sh で目次を作る）
# 終了コード: 0 = 決まった / 1 = 引数不足・コメントの取得失敗
#
# 決め方: 1 行目が ^仕様化判断: する$ で 2 行目以降に ^通し方: シナリオ$ の行を持たないコメントが
# 1 件でもあれば openspec（既存の判断。更新前から進んでいる変更はいままでの流れで最後まで通す）。
# それ以外は scenario で、根に specs/index.md が無ければ SETUP=要る、あれば SETUP=不要。
#
# FLOW は W が仕様化判断を投稿する前に流れを決めるための値。「する」の判断が無い記録先
# （「しない」や軽い通し方だけ）でも scenario を返す。
# ゲートの変えるテストの確認と合格判定は、FLOW ではなく最新の仕様化判断の「通し方: シナリオ」の行で決める
# （pr-review-gate の stages/prepare-scenario.md と stages/pass.md の SCN）。
#
# 環境変数（テスト用）: SPEC_FLOW_COMMENTS_FILE（gh api --paginate --slurp と同じ形の JSON。あれば gh を
# 呼ばずに読む）、SPEC_FLOW_ROOT（リポジトリの根。無ければ git rev-parse --show-toplevel）
#
# 守備範囲:
#   - 想定する入力: 記録先のコメント（W と本体が書く）と、作業ツリーの根に目次 specs/index.md があるかどうか
#   - 拾いたい誤り: 更新前から進んでいる変更が途中で新しい流れに変わること、
#     目次の無いリポジトリでセットアップを飛ばして新しい流れに入ること
#   - 通ることを許す入力: OWNER など以外が書いた判断のコメント（投稿者で絞らない）、目次の無い古い base から
#     切った worktree（SETUP=要る になり、セットアップした目次が main の目次とマージ時に競合しうる。競合は表に出るので許す）
#   - 穴が見つかるたびに塞ぎ切ることを完了条件にしない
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
echo "FLOW=scenario"
if [ "$scen" -gt 0 ]; then echo "REASON=シナリオの判断"; else echo "REASON=判断なし"; fi
if [ -f "$root/specs/index.md" ]; then echo "SETUP=不要"; else echo "SETUP=要る"; fi
