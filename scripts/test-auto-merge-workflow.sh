#!/bin/sh
# ─────────────────────────────────────────────────────────────
# test-auto-merge-workflow.sh — auto-merge workflow の安全不変条件を機械的に assert する
# （dev-workflow プラグイン templates/auto-merge/ から展開。CI で毎 PR 実行すること）
#
# auto-merge は「人間のマージ操作を機械に置き換える」仕組みなので、条件判定が壊れたことに
# 気付けないと main が黙って汚れる。ネットワークを使わずに検証できる不変条件をここで固定する:
#
#   (1) 聖域パス判定の**実物の正規表現**を workflow から抜き出し、聖域パス群に一致し、
#       それ以外のパスに一致しないことを実際に grep で確かめる（文字列の目視ではなく挙動）。
#       claude-harness では、全 plugins/*/hooks/hooks.json が呼ぶスクリプトが聖域に一致するかも確かめる
#   (2) ci.yml の全ジョブが、必須チェック（REQUIRED_CHECKS）か、必須チェックのジョブが
#       needs: で直接待つジョブである。確かめるのは次の 3 つ:
#         a. 必須チェック名それぞれが、ci.yml のちょうど 1 つのジョブの name: に一致する
#         b. ci.yml の全ジョブに name: がある
#         c. name: が必須チェックに無いジョブは、必須チェックのジョブの needs: に
#            ジョブ ID が直接挙がっている（推移的な依存は認めない）
#       （名前がズレると auto-merge が原因不明の停滞に見え、足したジョブを必須チェックにも
#       needs: にも入れ忘れると、そのジョブが落ちてもマージされる。どちらも CI で落とす。
#       見るのは ci.yml と REQUIRED_CHECKS だけで、main の branch protection の一覧は検査しない）
#       読む形は 1 つだけ: jobs: 直下のインデント 2 のキーがジョブ ID、インデント 4 の
#       name: / needs: がジョブ名と依存、needs: は 1 行（needs: a か needs: [a, b]）。
#       それ以外の形は読めないものとして失敗にする。name: の値は式を展開せず文字列のまま
#       比べ、必須チェックのジョブに付いた if: は見ない
#   (3) 5条件（agent-review:passed / 合格の HEAD 束縛 / CI green / 聖域 /
#       AUTOMERGE_PAUSED）と PAT 未設定時の fail-closed が workflow に存在する
#   (4) revert workflow は revert PR を作るだけでマージしない
#   (5) 運用ドキュメント（docs/auto-merge.md）に停止方法・PAT 発行・聖域一覧がある
#   (6) workflow に埋め込まれたシェルスクリプトが構文的に正しい（bash -n）
#
# 破壊的操作なし・ネットワーク不要。リポジトリ内のファイルを読むだけ。
# ─────────────────────────────────────────────────────────────
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# AUTOMERGE_TEST_ROOT で検査対象ツリーを差し替えられる（テンプレート自体の自己検証用。
# 展開先リポの CI では未設定のまま = scripts/ の親をリポルートとして検査する）
ROOT="${AUTOMERGE_TEST_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"

WF="$ROOT/.github/workflows/auto-merge.yml"
RV="$ROOT/.github/workflows/revert-pr.yml"
CI="$ROOT/.github/workflows/ci.yml"
DOC="$ROOT/docs/auto-merge.md"

PASS=0
FAIL=0
ok() { echo "PASS  $1"; PASS=$((PASS + 1)); }
ng() { echo "FAIL  $1"; FAIL=$((FAIL + 1)); }

has() { grep -qF -- "$2" "$1"; }

# workflow 内のマーカー（# >>> name … # <<< name）で囲まれた範囲を取り出す。
extract_block() {
  sed -n "/# >>> $2/,/# <<< $2/p" "$1"
}

# YAML ブロックスカラー（run: |）の埋め込みスクリプトを取り出して dedent する。
extract_script() {
  extract_block "$1" "$2" | sed 's/^          //'
}

echo "auto-merge ワークフローテスト（安全不変条件の assert）"
echo "----------------------------------------"

# ── (0) ファイル存在 ─────────────────────────────────────────
missing=0
for f in "$WF" "$RV" "$CI" "$DOC"; do
  [ -f "$f" ] || { ng "未存在: $f"; missing=1; }
done
if [ "$missing" -eq 1 ]; then
  echo "----------------------------------------"
  echo "$PASS passed, $FAIL failed"
  exit 1
fi
ok "auto-merge.yml / revert-pr.yml / ci.yml / docs/auto-merge.md が実在する"

TMPD=$(mktemp -d)
trap 'rm -rf "$TMPD"' EXIT INT TERM

# ── (1) 聖域パス判定: 実物の正規表現を挙動で検査 ──────────────
SACRED=$(extract_block "$WF" "sacred-paths" | grep "SACRED='" | sed "s/^ *SACRED='//; s/'\$//")
if [ -z "$SACRED" ]; then
  ng "聖域パスの正規表現を auto-merge.yml から抽出できない（# >>> sacred-paths マーカーを確認）"
else
  ok "聖域パスの正規表現を抽出できた"

  # 聖域に**必ず**一致しなければならないパス（エージェントの権限とマージの条件を決めるファイル）。
  # .github/workflows/ は「ディレクトリ丸ごと」であることを、まだ存在しないファイル名
  # （evil.yml / nested/）でも確かめる — 個別ファイル列挙に退行したら落ちる。
  # 【展開時】auto-merge.yml の SACRED にリポ固有の聖域を足したら、ここにも代表パスを足す。
  for p in \
    ".github/workflows/ci.yml" \
    ".github/workflows/auto-merge.yml" \
    ".github/workflows/revert-pr.yml" \
    ".github/workflows/evil.yml" \
    ".github/workflows/nested/deploy.yml" \
    ".claude/settings.json" \
    ".claude/settings.local.json" \
    ".claude/Settings.json" \
    ".Claude/hooks/x.sh" \
    ".claude/hooks/guard.sh" \
    "plugins/worktree/hooks/post-checkout.sh" \
    "plugins/dev-workflow/hooks/hooks.json" \
    "plugins/dev-workflow/skills/pr-review-gate/SKILL.md" \
    "plugins/dev-workflow/templates/auto-merge/.github/workflows/auto-merge.yml" \
    "plugins/dev-workflow/templates/auto-merge/scripts/test-auto-merge-workflow.sh" \
    "plugins/dev-workflow/scripts/git-destructive-guard.sh" \
    "plugins/dev-workflow/scripts/git-guard-scratchpad.py" \
    "plugins/capability-registry/scripts/secret-guard.py" \
    "plugins/worktree/scripts/wt-create-hook.sh" \
    "tests/injection-budget.txt" \
    "tests/injection-budget.bats"; do
    if printf '%s\n' "$p" | grep -qiE "$SACRED"; then
      ok "聖域と判定される: $p"
    else
      ng "聖域と判定されない（自動マージされてしまう）: $p"
    fi
  done

  # 聖域に一致してはならないパス（通常の実装・ドキュメント変更が止まらないこと）
  for p in \
    "scripts/lint.sh" \
    "scripts/test-auto-merge-workflow.sh" \
    "docs/auto-merge.md" \
    "docs/context-guard.md" \
    "README.md" \
    "notCLAUDE.md" \
    ".github/ISSUE_TEMPLATE/bug.md" \
    "CLAUDE.md" \
    "workspace/example/CLAUDE.md" \
    ".claude/skills/cron-triggers/SKILL.md" \
    ".claude/commands/opsx/apply.md" \
    "docs/agent-loop.md" \
    "docs/agent-loop-steps.md" \
    "docs/agent-loop/steps.md" \
    "rules/destructive-git-guard.md" \
    "openspec/specs/rate-guard/spec.md" \
    "plugins/dev-workflow/skills/develop/SKILL.md" \
    "plugins/dev-workflow/commands/develop.md" \
    "plugins/casting/README.md" \
    "plugins/worktree/skills/wt-clean/SKILL.md" \
    "plugins/dev-workflow/scripts/ci-watch.sh" \
    "plugins/dev-workflow/scripts/epic-dispatch.sh"; do
    if printf '%s\n' "$p" | grep -qiE "$SACRED"; then
      ng "聖域と誤判定される（人間マージに落ちてしまう）: $p"
    else
      ok "聖域ではないと判定される: $p"
    fi
  done
fi

# ── (1-a) マージ条件そのもののパス: 親の判断の印があっても外せない範囲 ──
# MERGE_CONDITION は SACRED の部分集合。ここに一致するパスに触れた PR は、親の判断の印
# （parent-merge-approved）があっても human-merge が外れず、主が手でマージする。
# 【展開時】auto-merge.yml の MERGE_CONDITION にリポ固有のパスを足したら、ここにも代表パスを足す。
MERGE_CONDITION=$(extract_block "$WF" "merge-condition-paths" | grep "MERGE_CONDITION='" | sed "s/^ *MERGE_CONDITION='//; s/'\$//")
if [ -z "$MERGE_CONDITION" ]; then
  ng "マージ条件そのもののパスの正規表現を auto-merge.yml から抽出できない（# >>> merge-condition-paths マーカーを確認）"
else
  ok "マージ条件そのもののパスの正規表現を抽出できた"

  # 一致しなければならないパス。SACRED にも一致すること（部分集合）を同時に確かめる
  for p in \
    ".github/workflows/ci.yml" \
    ".github/workflows/auto-merge.yml" \
    ".github/workflows/nested/deploy.yml" \
    "plugins/dev-workflow/skills/pr-review-gate/SKILL.md" \
    "plugins/dev-workflow/templates/auto-merge/README.md" \
    "plugins/dev-workflow/templates/auto-merge/.github/workflows/auto-merge.yml"; do
    if printf '%s\n' "$p" | grep -qiE "$MERGE_CONDITION"; then
      ok "マージ条件そのものと判定される: $p"
    else
      ng "マージ条件そのものと判定されない（親の判断でマージされてしまう）: $p"
    fi
    if [ -n "$SACRED" ] && printf '%s\n' "$p" | grep -qiE "$SACRED"; then
      ok "マージ条件のパスが聖域にも含まれる: $p"
    else
      ng "マージ条件のパスが聖域に含まれない（MERGE_CONDITION が SACRED の部分集合でない）: $p"
    fi
  done

  # 一致してはならないパス（聖域でも、親の判断で human-merge を外してよいもの）
  for p in \
    "rules/example.md" \
    "CLAUDE.md" \
    "workspace/example/CLAUDE.md" \
    ".claude/settings.json" \
    "docs/agent-loop.md" \
    "plugins/dev-workflow/hooks/hooks.json" \
    "plugins/worktree/hooks/post-checkout.sh" \
    "plugins/dev-workflow/scripts/git-destructive-guard.sh" \
    "tests/injection-budget.txt" \
    "scripts/test-auto-merge-workflow.sh" \
    "docs/auto-merge.md"; do
    if printf '%s\n' "$p" | grep -qiE "$MERGE_CONDITION"; then
      ng "マージ条件そのものと誤判定される（親の判断でも外れなくなる）: $p"
    else
      ok "マージ条件そのものではないと判定される: $p"
    fi
  done
fi

# ── (1-a2) 聖域とマージ条件の判定が大文字小文字を区別しない ──────────
# 大文字小文字を区別しないファイルシステムでは .Claude/Settings.json も .claude/settings.json として
# 読まれる。上の検査は grep -i で当てているので、workflow 側の grep が -i を落とすとすり抜ける。
# workflow の中で "$SACRED" / "$MERGE_CONDITION" を当てる grep がすべて -i を持つことを確かめる。
for v in SACRED MERGE_CONDITION; do
  grep -vE '^ *#' "$WF" | grep -E "grep [^|]*\"\\\$$v\"" > "$TMPD/case-$v.txt" || true
  if [ ! -s "$TMPD/case-$v.txt" ]; then
    ng "workflow の中に \$$v を当てる grep が見つからない"
  elif grep -vE "grep -[a-zA-Z]*i[a-zA-Z]* +\"\\\$$v\"" "$TMPD/case-$v.txt" | grep -q .; then
    ng "\$$v を大文字小文字を区別して当てる grep がある（-i を付ける）: $(grep -vE "grep -[a-zA-Z]*i[a-zA-Z]* +\"\\\$$v\"" "$TMPD/case-$v.txt" | head -1 | sed 's/^ *//')"
  else
    ok "\$$v の判定は大文字小文字を区別しない（grep -i）"
  fi
done

# ── (1-h) hooks.json が指すスクリプトがすべて聖域に一致する（claude-harness 固有）──
# SACRED は hook の本体（plugins/<name>/scripts/ のうち hooks.json が呼ぶもの）をファイル名
# ちょうどで列挙している。hook を足して SACRED に書き忘れると、その hook の本体だけを変えた
# PR が自動マージされる（#1163）。全 plugins/*/hooks/hooks.json の "command": の行から
# ${CLAUDE_PLUGIN_ROOT}/ に続く相対パスを取り出し、plugins/<name>/<相対パス> を SACRED に当てる。
# command は 1 行に 1 つ、"\"${CLAUDE_PLUGIN_ROOT}/<相対パス>\"" か "${CLAUDE_PLUGIN_ROOT}/<相対パス>" の形で
# 書く前提で、それ以外の形（行頭でない command を含む）は読めないものとして失敗にする。jq は使わない（jq の無い環境でも必ず走らせる）。
# 許可を判定する hook が読み込む補助ファイル（SACRED に手で足したもの）はこの検査では拾わない。
if [ -n "$SACRED" ]; then
  : > "$TMPD/hook-cmds.txt"
  : > "$TMPD/hook-ng.txt"
  for hj in "$ROOT"/plugins/*/hooks/hooks.json; do
    [ -f "$hj" ] || continue
    plugin=$(basename "$(dirname "$(dirname "$hj")")")
    # 行頭でない "command" キー（1 行に複数キーを書いた hook）は下の grep が拾わないので、
    # キーの総数と行頭のキーの数を比べ、食い違えば読めない形として失敗にする。
    total=$(grep -oE '"command"[[:space:]]*:' "$hj" | wc -l | tr -d ' ')
    lines=$(grep -cE '^[[:space:]]*"command"[[:space:]]*:' "$hj")
    [ "$total" -eq "$lines" ] \
      || printf '%s\n' "1 行に 1 つでない command がある（1 行 1 キーで書く）: plugins/$plugin/hooks/hooks.json" >> "$TMPD/hook-ng.txt"
    grep -E '^[[:space:]]*"command"[[:space:]]*:' "$hj" | while IFS= read -r line; do
      v=$(printf '%s\n' "$line" | sed 's/^[[:space:]]*"command"[[:space:]]*:[[:space:]]*"//; s/"[[:space:]]*,\{0,1\}[[:space:]]*$//')
      rel=$(printf '%s\n' "$v" | sed -n 's|^\(\\"\)\{0,1\}\${CLAUDE_PLUGIN_ROOT}/\([A-Za-z0-9._/-]*[A-Za-z0-9._-]\)\(\\"\)\{0,1\}$|\2|p')
      if [ -z "$rel" ]; then
        printf '%s\n' "読めない command（\${CLAUDE_PLUGIN_ROOT}/ で始まる 1 本のパスの形で書く）: plugins/$plugin/hooks/hooks.json: $v" >> "$TMPD/hook-ng.txt"
      else
        printf '%s\n' "plugins/$plugin/$rel" >> "$TMPD/hook-cmds.txt"
      fi
    done
  done
  sort -u "$TMPD/hook-cmds.txt" > "$TMPD/hook-paths.txt"
  while IFS= read -r p; do
    printf '%s\n' "$p" | grep -qiE "$SACRED" \
      || printf '%s\n' "hooks.json が呼ぶスクリプトが聖域に無い（SACRED に足す）: $p" >> "$TMPD/hook-ng.txt"
  done < "$TMPD/hook-paths.txt"
  HOOK_N=$(wc -l < "$TMPD/hook-paths.txt" | tr -d ' ')
  if [ "$HOOK_N" -eq 0 ] && [ ! -s "$TMPD/hook-ng.txt" ]; then
    ng "plugins/*/hooks/hooks.json から command を 1 件も拾えない（検査が空振りしている）"
  elif [ -s "$TMPD/hook-ng.txt" ]; then
    while IFS= read -r line; do
      ng "$line"
    done < "$TMPD/hook-ng.txt"
  else
    ok "hooks.json が呼ぶスクリプト ${HOOK_N} 本がすべて聖域に一致する"
  fi
fi

# ── (1-b) 攻撃再現: 聖域ファイルを非聖域パスへ rename して迂回する ───
# filename（変更後）だけを見ていると、.claude/settings.json → docs/innocuous.md の rename が
# 素通りする。workflow が実際に使う jq プログラムを抜き出し、rename の fixture に当てて
# 「rename 元パスが列挙される」→「聖域判定が発火する」ことを確かめる。
FILES_JQ=$(extract_block "$WF" "sacred-paths-jq" | grep "FILES_JQ='" | sed "s/^ *FILES_JQ='//; s/'\$//")
if [ -z "$FILES_JQ" ]; then
  ng "変更ファイル列挙の jq プログラムを抽出できない（# >>> sacred-paths-jq マーカーを確認）"
elif ! command -v jq >/dev/null 2>&1; then
  echo "SKIP  jq が無いため rename 迂回テストを省略"
else
  cat > "$TMPD/files.json" <<'JSON'
[
  {"filename": "docs/innocuous-notes.md", "previous_filename": ".claude/settings.json", "status": "renamed"},
  {"filename": "scripts/feature.sh", "status": "modified"},
  {"filename": ".github/workflows/ci.yml", "status": "removed"}
]
JSON
  jq -r "$FILES_JQ" "$TMPD/files.json" > "$TMPD/paths.txt" 2>/dev/null || true

  if grep -qxF ".claude/settings.json" "$TMPD/paths.txt"; then
    ok "rename 元パス（previous_filename）が判定対象に列挙される"
  else
    ng "rename 元パスが列挙されない（聖域ファイルを rename すれば迂回できてしまう）"
  fi

  # 攻撃そのものの再現: 変更後の名前だけでは聖域に当たらない（＝防御が要る証明）
  if printf '%s\n' "docs/innocuous-notes.md" | grep -qiE "$SACRED"; then
    ng "fixture の rename 先が偶然に聖域一致している（テストとして無効）"
  else
    ok "攻撃再現: rename 後の名前だけでは聖域に一致しない"
  fi

  if grep -iE "$SACRED" "$TMPD/paths.txt" >/dev/null; then
    ok "rename fixture 全体では聖域判定が発火する（迂回が塞がれている）"
  else
    ng "rename fixture で聖域判定が発火しない（迂回可能）"
  fi

  # rename の行だけで聖域判定が発火する（削除の行に頼らずに rename 迂回の防ぎを確かめる）
  jq '[.[] | select(.status == "renamed")]' "$TMPD/files.json" > "$TMPD/rename-only.json" 2>/dev/null || true
  jq -r "$FILES_JQ" "$TMPD/rename-only.json" > "$TMPD/rename-paths.txt" 2>/dev/null || true
  if grep -iE "$SACRED" "$TMPD/rename-paths.txt" >/dev/null; then
    ok "rename の行だけで聖域判定が発火する（rename 元が聖域）"
  else
    ng "rename の行だけでは聖域判定が発火しない（rename 迂回の防ぎを確かめられていない）"
  fi

  # 削除も聖域: .github/workflows/ci.yml を消す PR は human-merge に落ちる
  if printf '%s\n' ".github/workflows/ci.yml" | grep -qiE "$SACRED"; then
    ok "聖域ファイルの削除（status=removed）も聖域判定に当たる"
  else
    ng "聖域ファイルの削除が聖域判定に当たらない"
  fi
fi

# ── (1-c) 攻撃再現: head ブランチ側の改変版 workflow を自分で実行する ───
# GitHub Actions の**素の pull_request** イベントは PR の head 側の定義で実行されるため、
# auto-merge.yml を書き換えた PR が改変版の自分自身を動かせてしまう（自己参照防御の破れ）。
# 一方 **pull_request_target は常に base（main）側の定義**で実行される（GitHub 仕様）ため、
# この攻撃は成立しない（改変版はマージされるまで一度も実行されない）。よって assert は
# 旧「pull_request(_target) が無い」から次の2段に分ける（レビュー合格 → 即マージの即応経路
# として pull_request_target: [labeled] を意図的に使うため）:
#   ①素の pull_request が無いこと（これだけが head 側定義で動く危険トリガー）
#   ②pull_request_target は labeled のみ（イベント種の押し広げを検知する）
if grep -qE '^ *pull_request: *($|\[)' "$WF" || awk '/^on:/{f=1;next} /^[^ #]/{f=0} f' "$WF" | grep -qE '^ *pull_request:'; then
  ng "auto-merge.yml に素の pull_request トリガーがある（head 側の改変版が実行され自己参照防御が破れる）"
else
  ok "素の pull_request トリガーが無い（head 側の改変版は実行されない）"
fi

awk '/^on:/{f=1;next} /^[^ #]/{f=0} f' "$WF" > "$TMPD/on-block.txt"
for t in pull_request_target workflow_run schedule workflow_dispatch; do
  if grep -qE "^ *$t:" "$TMPD/on-block.txt"; then
    ok "トリガーに $t がある（既定ブランチ側の定義で実行される）"
  else
    ng "トリガーに $t が無い"
  fi
done

# pull_request_target のイベント種は labeled **のみ**。synchronize / opened 等を足しても
# base 側定義で動くこと自体は変わらないが、「合格ラベル付与の即応」という意図を超えた
# 押し広げ（push のたびに write トークン付きで走る等）はここで検知して人間に問う。
PT_TYPES=$(awk '/^  pull_request_target:/{f=1;next} /^  [a-z_]/{f=0} f' "$TMPD/on-block.txt" \
  | grep -E '^ *types:' | sed 's/^ *//')
if [ "$PT_TYPES" = "types: [labeled]" ]; then
  ok "pull_request_target は labeled のみ（イベント種が押し広げられていない）"
else
  ng "pull_request_target のイベント種が labeled のみでない（actual: ${PT_TYPES:-未検出}）"
fi

# **pull_request_target の安全性の根拠（この assert が破られたら target は危険になる）**:
# target イベントは fork PR に対しても write 権限の GITHUB_TOKEN とシークレット
# （AUTOMERGE_PAT 含む）を持って走る。そのリスクが実害になるのは「PR head のコードを
# checkout / 実行した場合」だけで、本 workflow は gh API の読み取り判定のみで完結する。
# つまり「checkout が存在しない」ことが target 採用の安全性を支える不変条件そのもの。
# checkout（や head の clone）を足す変更は、この assert を落として必ず人間の目を通す。
# コメント行（説明でこの不変条件に言及する行）は除外し、実行される定義行だけを見る
# （checkout は uses: ステップか run: 内のコマンドとして現れ、どちらも非コメント行）。
if grep -vE '^ *#' "$WF" | grep -qE 'actions/checkout|git +clone|gh pr checkout'; then
  ng "auto-merge.yml に checkout / clone がある（pull_request_target で PR head のコードが実行されうる。checkout を消すか pull_request_target を外すこと）"
else
  ok "checkout / clone が無い（pull_request_target でも PR head のコードは一切実行されない）"
fi

# labeled 即応はイベントの対象 PR **だけ**を判定する（全 PR 走査は workflow_run / schedule の
# 役割のまま）。分岐が「対象の絞り込み」であって「条件の緩和」でないことは、判定本体が
# TARGETS ループ内で共通なことにより担保される。番号は数値形式検査を通す（形式固定）。
LABELED_BLOCK=$(extract_block "$WF" "labeled-target")
if printf '%s' "$LABELED_BLOCK" | grep -qF 'TARGETS="$EVENT_PR"' \
   && printf '%s' "$LABELED_BLOCK" | grep -qF "*[!0-9]*" \
   && extract_script "$WF" "automerge-script" | grep -qF '"$EVENT_NAME" = "pull_request_target"'; then
  ok "labeled イベントは対象 PR だけを判定する（番号の数値検査つき。全 PR 走査は他イベントのまま）"
else
  ng "labeled イベントの対象 PR 限定分岐が無い／数値形式検査が無い（# >>> labeled-target マーカーを確認）"
fi

if has "$WF" 'head ブランチ'; then
  ok "ヘッダに素の pull_request を使わない理由（head 側定義で実行される仕様）が書かれている"
else
  ng "素の pull_request を使わない理由がコメントに無い（将来また足されてしまう）"
fi

if has "$WF" 'checkout しない' || has "$WF" 'checkout を一切行わず'; then
  ok "ヘッダに pull_request_target の安全条件（head を checkout しない不変条件）が書かれている"
else
  ng "pull_request_target の安全条件がコメントに無い（将来 checkout が足されてしまう）"
fi

# ── (1-d) 攻撃再現: 検証後に新コミットを push して未検証コードを混ぜる ───
# gh pr merge は「今の head」をマージするため、CI・聖域を検証してからマージするまでの
# 隙に push されたコミットを取り込む（TOCTOU）。REST の merge に検証済み SHA を渡す。
# コメント行での言及は無視し、実行されるコードだけを見る
extract_script "$WF" "automerge-script" | sed 's/#.*//' > "$TMPD/am-code.txt"
if grep -qF 'gh pr merge' "$TMPD/am-code.txt"; then
  ng "auto-merge.yml が gh pr merge を使っている（SHA ピンが効かず TOCTOU が残る）"
else
  ok "gh pr merge を使っていない（SHA ピン可能な REST に置き換え済み）"
fi

MERGE_CALL=$(grep -A 2 'gh api -X PUT "repos/\$REPO/pulls/\$N/merge"' "$WF" || true)
if printf '%s' "$MERGE_CALL" | grep -qF -- '-f sha="$HEAD_SHA"'; then
  ok "マージ呼び出しが検証済み HEAD SHA にピンされている（head が動けば 409 で失敗する）"
else
  ng "マージ呼び出しに sha パラメータが無い（検証後に push されたコミットがマージされうる）"
fi

if printf '%s' "$MERGE_CALL" | grep -qF -- '-f merge_method=squash'; then
  ok "マージ方式が squash に固定されている"
else
  ng "マージ方式が指定されていない"
fi

# ── (1-e) マージ直前の再確認（TOCTOU: ラベル・緊急停止）───────
if has "$WF" 'LABELS_NOW' && has "$WF" 'マージ直前に agent-review:passed が消えていた'; then
  ok "マージ直前にラベルを取り直している（合格取り消し・保留付与の直後に走らない）"
else
  ng "マージ直前のラベル再取得が無い"
fi

# ── (1-e2) 緊急停止は run 開始時評価に一本化（variables API 再取得の再導入禁止）───
# 経緯: GITHUB_TOKEN の permissions キーには variables 相当が存在せず、repo variables の
# REST 読み取りは workflow 内では設計上決して成功しない（2026-08-03 実測: actions: read を
# 付けても失敗）。旧実装①番兵方式はエラー JSON 混入で誤停止（run 30805787152）、
# 旧実装②fail-open フォールバックは失敗を隠して「直前中止が効いている」と誤認させ、
# 旧実装③fail-closed 化は全マージを恒久停止させた（run 30819256368）。
# どの形でも「動かない読み取り」を残す限り事故るため、再導入自体を assert で禁止する。
if grep -qF 'actions/variables' "$WF"; then
  ng "workflow が repo variables API を読んでいる（GITHUB_TOKEN では成功しない。緊急停止は run 開始時の vars 展開で評価する）"
else
  ok "workflow が repo variables API に依存していない（緊急停止は run 開始時の vars 展開に一本化）"
fi

if has "$WF" 'PAUSED_NOW'; then
  ng "マージ直前の PAUSED 再取得コードが残っている（動かない読み取りの残骸。再導入禁止）"
else
  ok "マージ直前の PAUSED 再取得コードが無い（設計どおり）"
fi

# actions: read は variables 再取得のためだけに付与されていた。再取得を撤去した今、
# 残す理由が無い（least privilege。check-runs は checks: read、コミット状態は statuses: read）
if awk '/^permissions:/{f=1;next} /^[^ #]/{f=0} f' "$WF" | grep -qE '^ *actions: read'; then
  ng "permissions に不要な actions: read が残っている（variables 再取得の撤去後は用途が無い）"
else
  ok "permissions に actions: read が無い（least privilege）"
fi

# 攻撃再現: 初回チェック通過後に base を別ブランチへ付け替える。
# SHA ピンは「何をマージするか」しか固定しないため、「どこへマージするか」＝ base は
# 直前に取り直さないと既定ブランチ以外へマージされうる（PAT は repo 全体 contents:write）。
extract_block "$WF" "pre-merge-recheck" > "$TMPD/recheck.txt"
if [ ! -s "$TMPD/recheck.txt" ]; then
  ng "マージ直前の再確認ブロックを抽出できない（# >>> pre-merge-recheck マーカーを確認）"
else
  if grep -qF 'BASE_REF_NOW' "$TMPD/recheck.txt" && grep -qF '"$BASE_REF_NOW" != "$BASE_BRANCH"' "$TMPD/recheck.txt"; then
    ok "マージ直前に base を取り直して既定ブランチと突き合わせている"
  else
    ng "マージ直前の base 再チェックが無い（初回通過後に base を付け替えると別ブランチへマージされうる）"
  fi

  if grep -qF 'DRAFT_NOW' "$TMPD/recheck.txt"; then
    ok "マージ直前に draft へ戻されていないか確認している"
  else
    ng "マージ直前の draft 再チェックが無い"
  fi

  if grep -qF 'MERGED_NOW' "$TMPD/recheck.txt"; then
    ok "マージ直前に既マージでないか確認している"
  else
    ng "マージ直前の merged 再チェックが無い"
  fi

  # 再確認がマージ呼び出しより前にあること（順序が逆なら意味が無い）
  RECHECK_END=$(grep -n '# <<< pre-merge-recheck' "$WF" | head -1 | cut -d: -f1)
  MERGE_LINE=$(grep -n 'gh api -X PUT "repos/\$REPO/pulls/\$N/merge"' "$WF" | head -1 | cut -d: -f1)
  if [ -n "$RECHECK_END" ] && [ -n "$MERGE_LINE" ] && [ "$RECHECK_END" -lt "$MERGE_LINE" ]; then
    ok "マージ直前の再確認がマージ呼び出しより前にある"
  else
    ng "再確認とマージ呼び出しの順序が不正（再確認が後ろにあると効かない）"
  fi
fi

# ── (1-f) 攻撃再現: 合格ラベル付与後に push して stale 合格のままマージさせる ───
# agent-review:passed は PR 番号にしか紐づかない。SHA ピン（1-d）が守るのは「判定〜マージ」の
# 隙だけで、「ラベル付与〜次の run」の間の push は素通りする。pr-review-gate 規約の
# 「対象 HEAD: <40桁フル SHA>」コメントを判定時の $HEAD_SHA と突き合わせる照合の存在と、
# 不一致が continue（マージ側へ落ちない）であることを固定する。
extract_block "$WF" "passed-head-binding" > "$TMPD/binding.txt"
if [ ! -s "$TMPD/binding.txt" ]; then
  ng "合格ラベルの HEAD 束縛ブロックを抽出できない（# >>> passed-head-binding マーカーを確認）"
else
  # (a) 照合が agent-review:passed チェックと同じ判定ループ（automerge-script）内にある
  if extract_script "$WF" "automerge-script" | grep -qF 'issues/$N/comments'; then
    ok "判定ループ内で PR コメントを取得して照合している"
  else
    ng "判定ループ内にコメント照合が無い（stale passed が素通りする）"
  fi

  # (b) 照合対象は判定時の $HEAD_SHA そのもの（別途取り直した SHA ではない）。
  #     マージの SHA ピン（-f sha="$HEAD_SHA"）と同一変数なので、照合した HEAD 以外は
  #     マージされない
  if grep -qF '対象 HEAD: $HEAD_SHA' "$TMPD/binding.txt"; then
    ok '照合対象が判定時の $HEAD_SHA に固定されている（マージの SHA ピンと同一変数）'
  else
    ng '照合が $HEAD_SHA を使っていない（別途取り直した SHA では隙間が再発する）'
  fi
  if grep -qF 'head.sha' "$TMPD/binding.txt"; then
    ng "束縛ブロック内で SHA を取り直している（判定時の \$HEAD_SHA と食い違いうる）"
  else
    ok "束縛ブロック内で SHA を取り直していない"
  fi

  # (c) 不一致の分岐は continue（マージ側へ落ちない fail-closed）
  if grep -qF 'continue' "$TMPD/binding.txt"; then
    ok "SHA 不一致の分岐が continue（マージへ落ちない）"
  else
    ng "SHA 不一致でも continue しない（未レビュー HEAD がマージされうる）"
  fi

  # コメント取得の失敗が fail-open にならない（|| true で空 → 照合失敗 → スキップ）
  if grep -qF '|| true' "$TMPD/binding.txt"; then
    ok "コメント取得の失敗はスキップ側に倒れる（fail-closed）"
  else
    ng "コメント取得失敗時の扱いが不明（fail-open になっていないか確認）"
  fi

  # 順序: ラベルチェックの後・マージ呼び出しの前に無いと効かない
  PASSED_LINE=$(grep -n 'agent-review:passed が無い' "$WF" | head -1 | cut -d: -f1)
  BIND_LINE=$(grep -n '# >>> passed-head-binding' "$WF" | head -1 | cut -d: -f1)
  MERGE_LINE_B=$(grep -n 'gh api -X PUT "repos/\$REPO/pulls/\$N/merge"' "$WF" | head -1 | cut -d: -f1)
  if [ -n "$PASSED_LINE" ] && [ -n "$BIND_LINE" ] && [ -n "$MERGE_LINE_B" ] \
     && [ "$PASSED_LINE" -lt "$BIND_LINE" ] && [ "$BIND_LINE" -lt "$MERGE_LINE_B" ]; then
    ok "HEAD 束縛の照合がラベルチェックの後・マージ呼び出しの前にある"
  else
    ng "HEAD 束縛の照合位置が不正（ラベルチェック後〜マージ前に無いと効かない）"
  fi
fi

# ── (1-g) 親の判断の印: human-merge を外す入口が条件どおりに狭いこと ───
# 挙動（印の真偽）は plugins/dev-workflow/tests/automerge-templates.bats がスタブの gh で
# 動かして確かめる。ここでは入口の形を静的に固定する。
if grep -qE "^ *if: .*github\.event\.label\.name == 'agent-review:passed'" "$WF" \
   && grep -qE "^ *if: .*github\.event\.label\.name == 'parent-merge-approved'" "$WF"; then
  ok "ジョブの if: が agent-review:passed と parent-merge-approved の付与で走る"
else
  ng "ジョブの if: が parent-merge-approved の付与で走らない（親の判断の印に即応できない）"
fi

extract_block "$WF" "parent-merge-judgment" | grep -vE '^ *#' > "$TMPD/parent-judgment.txt"
if [ ! -s "$TMPD/parent-judgment.txt" ]; then
  ng "親の判断の判定ブロックを抽出できない（# >>> parent-merge-judgment マーカーを確認）"
else
  if grep -qF '親のマージ判断: 可' "$TMPD/parent-judgment.txt" && grep -qF '親が見た HEAD: ' "$TMPD/parent-judgment.txt"; then
    ok "親の判断の印は 1 行目「親のマージ判断: 可」と「親が見た HEAD:」の行で判定する"
  else
    ng "親の判断の印の書式（親のマージ判断: 可 / 親が見た HEAD:）が判定ブロックに無い"
  fi
  # 親のコメントが合格の HEAD 束縛（grep -F "対象 HEAD: <SHA>"）を満たさないよう、キーに
  # 「対象 HEAD:」を使わない
  if grep -qF '対象 HEAD:' "$TMPD/parent-judgment.txt"; then
    ng "親の判断の判定が「対象 HEAD:」を使っている（親のコメントが合格の HEAD 束縛として数えられてしまう）"
  else
    ok "親の判断の判定は「対象 HEAD:」を使わない（合格の HEAD 束縛と混ざらない）"
  fi
  if grep -qF 'OWNER' "$TMPD/parent-judgment.txt" && grep -qF 'MEMBER' "$TMPD/parent-judgment.txt" && grep -qF 'COLLABORATOR' "$TMPD/parent-judgment.txt"; then
    ok "印のコメントの投稿者を OWNER・MEMBER・COLLABORATOR に絞っている"
  else
    ng "印のコメントの投稿者を author_association で絞っていない"
  fi
  if grep -qF 'MERGE_CONDITION' "$TMPD/parent-judgment.txt" && grep -qF 'SACRED' "$TMPD/parent-judgment.txt"; then
    ok "親の判断の判定が聖域接触とマージ条件のパスの両方を見ている"
  else
    ng "親の判断の判定が SACRED / MERGE_CONDITION を見ていない"
  fi
fi

if extract_block "$WF" "pre-merge-recheck" | grep -vE '^ *#' | grep -qF 'parent_merge_judgment'; then
  ok "マージ直前の取り直しでも親の判断を判定し直している"
else
  ng "マージ直前の取り直しで親の判断を判定し直していない（印が外された直後にマージされうる）"
fi

if has "$WF" 'gh label create "parent-merge-approved"'; then
  ok "parent-merge-approved ラベルを処理の側で作っている"
else
  ng "parent-merge-approved ラベルを作っていない"
fi

# ── (2) ci.yml の全ジョブが必須チェックか、必須チェックが待つジョブ ──
extract_block "$WF" "required-checks" \
  | grep -v '# >>>' | grep -v '# <<<' \
  | sed "s/^ *//; s/^REQUIRED_CHECKS='//; s/'\$//" \
  | grep -v '^$' | LC_ALL=C sort > "$TMPD/required.txt"

# ci.yml を 1 行 1 件のタブ区切りに読む（ubuntu の mawk でも動くよう [ \t] で書く）。
#   job <id> / name <id> <名前> / needs <id> <待つジョブの id> /
#   badneeds <id>（1 行の形でない needs:） / badkey <行>（ジョブ ID として読めないキー）
# トップレベルの `name: CI` やステップの name:（インデント 6 以上）は拾わない。
awk '
  /^jobs:[ \t]*$/ { j = 1; next }
  j && /^[^ \t#]/ { j = 0 }
  !j { next }
  /^  [A-Za-z_][A-Za-z0-9_-]*:[ \t]*$/ {
    id = $0; sub(/^  /, "", id); sub(/:[ \t]*$/, "", id)
    print "job\t" id
    next
  }
  /^  [^ \t#]/ { id = ""; print "badkey\t" $0; next }
  id == "" { next }
  /^    name: / { print "name\t" id "\t" substr($0, 11); next }
  /^    needs:/ {
    v = $0; sub(/^    needs:[ \t]*/, "", v); sub(/[ \t]+$/, "", v)
    if (v ~ /^[A-Za-z_][A-Za-z0-9_-]*$/) {
      print "needs\t" id "\t" v
    } else if (v ~ /^\[[ \t]*[A-Za-z_][A-Za-z0-9_-]*([ \t]*,[ \t]*[A-Za-z_][A-Za-z0-9_-]*)*[ \t]*\]$/) {
      sub(/^\[/, "", v); sub(/\]$/, "", v); gsub(/[ \t]/, "", v)
      n = split(v, a, ",")
      for (i = 1; i <= n; i++) print "needs\t" id "\t" a[i]
    } else {
      print "badneeds\t" id
    }
  }
' "$CI" > "$TMPD/ci-jobs.txt"

if [ ! -s "$TMPD/required.txt" ]; then
  ng "REQUIRED_CHECKS を auto-merge.yml から抽出できない（# >>> required-checks マーカーを確認）"
elif ! grep -q '^job	' "$TMPD/ci-jobs.txt"; then
  ng "ci.yml からジョブを抽出できない（jobs: 直下のインデント 2 のキーをジョブ ID として読む）"
else
  # 満たしていない条件を 1 行 1 件で出す（空なら 3 条件とも満たしている）
  awk -F '\t' -v req="$TMPD/required.txt" '
    FILENAME == req { if ($0 != "") { R[$0] = 1; rorder[++nr] = $0 }; next }
    $1 == "job" { ids[++nj] = $2; next }
    $1 == "name" { if (!($2 in name)) name[$2] = $3; next }
    $1 == "needs" { needs[$2 "\t" $3] = 1; next }
    $1 == "badneeds" {
      print "ci.yml のジョブ " $2 " の needs: を読めない（needs: a か needs: [a, b] の 1 行の形で書く）"
      next
    }
    $1 == "badkey" {
      print "ci.yml の jobs: 直下にジョブ ID として読めないキーがある: " $2
      next
    }
    END {
      for (i = 1; i <= nj; i++) {
        id = ids[i]
        if (!(id in name)) {
          print "ci.yml のジョブ " id " に name: が無い（必須チェックかどうかを判定できない）"
        } else if (name[id] in R) {
          cnt[name[id]]++
          reqjob[id] = 1
        }
      }
      for (i = 1; i <= nr; i++) {
        c = cnt[rorder[i]] + 0
        if (c == 0) {
          print "必須チェック名「" rorder[i] "」に一致する name: のジョブが ci.yml に無い（auto-merge が永久に green と判定しない）"
        } else if (c > 1) {
          print "必須チェック名「" rorder[i] "」を ci.yml の " c " 個のジョブが名乗っている（ちょうど 1 つにする）"
        }
      }
      for (i = 1; i <= nj; i++) {
        id = ids[i]
        if (id in reqjob) continue
        found = 0
        for (k = 1; k <= nj; k++) {
          if ((ids[k] in reqjob) && ((ids[k] "\t" id) in needs)) found = 1
        }
        if (!found) {
          print "ci.yml のジョブ " id " は必須チェックでも、必須チェックのジョブの needs: に直接挙がっているジョブでもない（落ちてもマージされる）"
        }
      }
    }
  ' "$TMPD/required.txt" "$TMPD/ci-jobs.txt" > "$TMPD/ci-jobs-ng.txt"

  if [ ! -s "$TMPD/ci-jobs-ng.txt" ]; then
    ok "ci.yml の全ジョブが必須チェックか、必須チェックのジョブが needs: で待つジョブである（必須チェック: $(tr '\n' '/' < "$TMPD/required.txt")）"
  else
    while IFS= read -r line; do
      ng "$line"
    done < "$TMPD/ci-jobs-ng.txt"
    echo "      REQUIRED_CHECKS: $(tr '\n' '/' < "$TMPD/required.txt")"
    echo "      ci.yml jobs:     $(grep '^job	' "$TMPD/ci-jobs.txt" | cut -f2 | tr '\n' '/')"
  fi
fi

# ── (3) 4条件と fail-closed ──────────────────────────────────
if has "$WF" 'agent-review:passed'; then
  ok "条件1: agent-review:passed を判定している"
else
  ng "条件1: agent-review:passed の判定が無い"
fi

if has "$WF" 'check-runs'; then
  ok "条件2: check-runs API で CI green を自前検証している"
else
  ng "条件2: CI green の判定が無い"
fi

if has "$WF" 'labels[]=human-merge'; then
  ok "条件3: 聖域接触 PR に human-merge を付与している"
else
  ng "条件3: 聖域接触時の human-merge 付与が無い"
fi

if has "$WF" 'AUTOMERGE_PAUSED' && extract_script "$WF" "automerge-script" | grep -q 'if \[ -n "\$AUTOMERGE_PAUSED" \]'; then
  ok "条件4: AUTOMERGE_PAUSED が空でなければ全停止する"
else
  ng "条件4: AUTOMERGE_PAUSED による緊急停止が無い"
fi

if extract_script "$WF" "automerge-script" | grep -q 'if \[ -z "\$MERGE_TOKEN" \]'; then
  ok "PAT 未設定時は何もマージしない（fail-closed）"
else
  ng "PAT 未設定時の fail-closed が無い"
fi

# マージ失敗のログが「認証・認可の失敗」と「それ以外」に分かれているか。
# 一本のメッセージに丸めると、PAT 失効（401）が 409 と同じ「次回イベントで再検証する」に
# 見え、実際には差し替えるまで永久に通らないことに誰も気付けない（#157）。
# 分岐の骨格（case の判定対象・分岐ラベル・gh の理由文の再表示）は、コメントを剥がした
# am-code.txt で見る。文字列の有無だけを見ると、case の判定対象を定数に書き換えて
# 401 を *) 側に落とす壊し方が素通りする。
# 一方でメッセージ本文は am-code.txt では見られない（`PR #$N` の `#` 以降が sed で切られる）ため、
# 剥がす前の本文に対して照合する。
AM_SCRIPT="$(extract_script "$WF" "automerge-script")"
if grep -qF 'case "$MERGE_HTTP" in' "$TMPD/am-code.txt" \
  && grep -qF '401|403)' "$TMPD/am-code.txt" \
  && grep -qF '"$MERGE_ERR" >&2' "$TMPD/am-code.txt" \
  && printf '%s\n' "$AM_SCRIPT" | grep -qF 'AUTOMERGE_PAT が失効' \
  && [ "$(printf '%s\n' "$AM_SCRIPT" | grep -cF '次回イベントで再検証する')" -eq 1 ]; then
  ok "マージ失敗のログが認証失敗（401/403）とそれ以外（409 等）で分かれ、gh の理由文も残る"
else
  ng "マージ失敗のログが一本化されている／判定対象がズレている／gh の理由文が捨てられている"
fi

if has "$WF" 'secrets.AUTOMERGE_PAT' && grep -qF 'GH_TOKEN="$MERGE_TOKEN" gh api -X PUT' "$TMPD/am-code.txt"; then
  ok "マージだけ secrets.AUTOMERGE_PAT を使う（後続 workflow を発火させるため）"
else
  ng "マージに AUTOMERGE_PAT を使っていない"
fi

# マージを見送るラベル。コメントでの言及ではなく BLOCKING_LABELS の**実体**を見る
# （needs-approval はレビューゲートスキルの保留印。agent-review:passed と同時に付く
#  事故に対する防波堤なので、抜けたら合格ラベルだけで素通りしてしまう）
sed -n "/BLOCKING_LABELS='/,/'\$/p" "$WF" \
  | sed "s/^ *//; s/^BLOCKING_LABELS='//; s/'\$//" \
  | grep -v '^$' > "$TMPD/blocking.txt"

for L in human-merge needs-human-merge human-only needs-approval; do
  if grep -qxF -- "$L" "$TMPD/blocking.txt"; then
    ok "$L が BLOCKING_LABELS に含まれる（マージを見送る）"
  else
    ng "$L が BLOCKING_LABELS に無い（この印が付いた PR がマージされてしまう）"
  fi
done

# ── (4) revert workflow: revert PR を作るだけ・マージはしない ──
if has "$RV" 'workflow_dispatch'; then
  ok "revert: workflow_dispatch で手動起動できる"
else
  ng "revert: workflow_dispatch が無い"
fi

if has "$RV" 'git revert' && has "$RV" 'gh pr create'; then
  ok "revert: git revert して revert PR を作る"
else
  ng "revert: git revert / gh pr create が無い"
fi

if grep -qF 'gh pr merge' "$RV"; then
  ng "revert: マージしてはいけない（gh pr merge が含まれている）"
else
  ok "revert: マージはしない（gh pr merge を含まない）"
fi

if has "$RV" 'labels[]=human-merge'; then
  ok "revert: 生成 PR に human-merge を付けて auto-merge の対象外にする"
else
  ng "revert: 生成 PR が auto-merge の対象外になっていない"
fi

if has "$RV" '-m 1'; then
  ok "revert: merge commit（親2つ以上）に -m 1 を使い分けている"
else
  ng "revert: merge commit の revert に対応していない"
fi

# ── (4-b) 事故再現: $BASE_BRANCH 以外へマージされた PR を revert 指定する ──
# revert-pr.yml が PR の merged / merge_commit_sha しか見ないと、feature ブランチ等
# $BASE_BRANCH 以外へマージされた PR を指定されたとき「$BASE_BRANCH に元々無かった変更の
# 逆パッチ」PR を生成してしまう（出典: oratta/marketing-harness#36 の Codex レビュー）。
# META に .base.ref を含め、$BASE_BRANCH 以外を拒否していることを実行コードで検査する。
extract_script "$RV" "revert-script" > "$TMPD/rv-script.sh"
sed 's/#.*//' "$TMPD/rv-script.sh" > "$TMPD/rv-code.txt"

if grep -qF '.base.ref' "$TMPD/rv-code.txt"; then
  ok "revert: META で PR の base ブランチ（.base.ref）を取得している"
else
  ng "revert: PR の base ブランチを取得していない（\$BASE_BRANCH 以外へのマージ PR を検出できない）"
fi

if grep -qF '"$PR_BASE" != "$BASE_BRANCH"' "$TMPD/rv-code.txt"; then
  ok "revert: base が \$BASE_BRANCH 以外なら拒否している"
else
  ng "revert: base 検証が無い（\$BASE_BRANCH 以外へマージされた PR の逆パッチ PR が生成されてしまう）"
fi

# ── (4-c) 事故再現: base の履歴に無いコミットを revert する ──
# merge_commit_sha が origin/$BASE_BRANCH の ancestor でなければ、その revert は
# 「$BASE_BRANCH に無かった変更の取り消し」という無意味な逆パッチになる。
# push 等の副作用より前に merge-base --is-ancestor で拒否していることと、その順序を検査する。
if grep -qF 'merge-base --is-ancestor' "$TMPD/rv-code.txt"; then
  ok "revert: merge-base --is-ancestor で ancestor 検証をしている"
else
  ng "revert: ancestor 検証が無い（base の履歴に無いコミットが revert されうる）"
fi

ANCESTOR_LINE=$(grep -n 'merge-base --is-ancestor' "$TMPD/rv-code.txt" | head -1 | cut -d: -f1)
REVERT_LINE=$(grep -n 'git revert' "$TMPD/rv-code.txt" | head -1 | cut -d: -f1)
RV_PUSH_LINE=$(grep -n 'git push origin' "$TMPD/rv-code.txt" | head -1 | cut -d: -f1)
if [ -n "$ANCESTOR_LINE" ] && [ -n "$REVERT_LINE" ] && [ -n "$RV_PUSH_LINE" ] \
   && [ "$ANCESTOR_LINE" -lt "$REVERT_LINE" ] && [ "$ANCESTOR_LINE" -lt "$RV_PUSH_LINE" ]; then
  ok "revert: ancestor 検証が revert / push より前にある"
else
  ng "revert: ancestor 検証が revert / push より前に無い（副作用の後で落ちても遅い）"
fi

# ── (4-d) 事故再現: push 後・PR 作成後の部分失敗を re-run する ──
# 失敗 run の re-run は RUN_ID が変わらない（run attempt だけ増える）ため、ブランチ名が
# RUN_ID 固定のままだと前回 attempt の残骸（push 済みブランチ・作成済み PR）に衝突して
# non-fast-forward / PR 重複で落ちる。既存状態を発見して残工程だけ続行することを検査する。
if grep -qF 'ls-remote' "$TMPD/rv-code.txt"; then
  ok "revert: 既存の revert ブランチを発見している（ls-remote）"
else
  ng "revert: 既存ブランチの発見が無い（re-run が non-fast-forward で落ちる）"
fi

if grep -qF 'gh pr list' "$TMPD/rv-code.txt"; then
  ok "revert: 既存の revert PR を発見している（gh pr list）"
else
  ng "revert: 既存 PR の発見が無い（re-run が PR 重複で落ちる）"
fi

RV_LSREMOTE_LINE=$(grep -n 'ls-remote' "$TMPD/rv-code.txt" | head -1 | cut -d: -f1)
RV_PRLIST_LINE=$(grep -n 'gh pr list' "$TMPD/rv-code.txt" | head -1 | cut -d: -f1)
RV_PRCREATE_LINE=$(grep -n 'gh pr create' "$TMPD/rv-code.txt" | head -1 | cut -d: -f1)
if [ -n "$RV_LSREMOTE_LINE" ] && [ -n "$RV_PUSH_LINE" ] && [ "$RV_LSREMOTE_LINE" -lt "$RV_PUSH_LINE" ] \
   && [ -n "$RV_PRLIST_LINE" ] && [ -n "$RV_PRCREATE_LINE" ] && [ "$RV_PRLIST_LINE" -lt "$RV_PRCREATE_LINE" ]; then
  ok "revert: 既存状態の発見が push / PR 作成より前にある"
else
  ng "revert: 発見と作成の順序が不正（作ってから見つけても衝突は防げない）"
fi

# ── (5) 運用ドキュメント ─────────────────────────────────────
for token in \
  'AUTOMERGE_PAUSED' \
  'AUTOMERGE_PAT' \
  'dry_run' \
  'revert-pr.yml' \
  '.github/workflows/' \
  '.claude/settings' \
  '.claude/hooks/' \
  'REQUIRED_CHECKS' \
  '対象 HEAD' \
  'parent-merge-approved' \
  '親が見た HEAD' \
  'MERGE_CONDITION' \
  'hooks.json' \
  'human-only'; do
  if has "$DOC" "$token"; then
    ok "docs/auto-merge.md が $token に言及している"
  else
    ng "docs/auto-merge.md に $token の記載が無い"
  fi
done

# ── (6) 埋め込みスクリプトの構文チェック ─────────────────────
if command -v bash >/dev/null 2>&1; then
  for pair in "$WF:automerge-script" "$RV:revert-script"; do
    f=${pair%:*}
    marker=${pair##*:}
    extract_script "$f" "$marker" > "$TMPD/embedded.sh"
    if [ ! -s "$TMPD/embedded.sh" ]; then
      ng "埋め込みスクリプトを抽出できない: $(basename "$f") ($marker)"
    elif bash -n "$TMPD/embedded.sh" 2>"$TMPD/err"; then
      ok "埋め込みスクリプトの構文が正しい: $(basename "$f")"
    else
      ng "埋め込みスクリプトの構文エラー: $(basename "$f") — $(head -3 "$TMPD/err")"
    fi
  done
else
  echo "SKIP  bash が無いため埋め込みスクリプトの構文チェックを省略"
fi

# actionlint があれば workflow 全体も検証する（無ければスキップ。CI の必須条件にはしない）
if command -v actionlint >/dev/null 2>&1; then
  if actionlint "$WF" "$RV" >"$TMPD/al" 2>&1; then
    ok "actionlint: 指摘なし"
  else
    ng "actionlint: 指摘あり — $(head -3 "$TMPD/al")"
  fi
else
  echo "SKIP  actionlint 未導入のため workflow 全体の検証を省略（brew install actionlint）"
fi

echo "----------------------------------------"
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
