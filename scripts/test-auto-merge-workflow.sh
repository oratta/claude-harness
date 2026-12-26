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
#       needs: で直接待つジョブである。確かめるのは次の 4 つ:
#         a. 必須チェック名それぞれが、ci.yml のちょうど 1 つのジョブの name: に一致する
#         b. ci.yml の全ジョブに name: がある
#         c. name: が必須チェックに無いジョブは、必須チェックのジョブの needs: に
#            ジョブ ID が直接挙がっている（推移的な依存は認めない）
#         d. needs: と if: を持つ必須チェックは、if: always() で必ず走り、全依存の結果を読み、
#            空や success 以外を失敗にする
#       （名前がズレると auto-merge が原因不明の停滞に見え、足したジョブを必須チェックにも
#       needs: にも入れ忘れると、そのジョブが落ちてもマージされる。どちらも CI で落とす。
#       見るのは ci.yml と REQUIRED_CHECKS だけで、main の branch protection の一覧は検査しない）
#       読む形は 1 つだけ: jobs: 直下のインデント 2 のキーがジョブ ID、インデント 4 の
#       name: / needs: がジョブ名と依存、needs: は 1 行（needs: a か needs: [a, b]）。
#       それ以外の形は読めないものとして失敗にする。name: の値は式を展開せず文字列のまま
#       比べる。依存の結果判定は test-result と同じ env と run の形を読む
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
    ".claude-plugin/marketplace.json" \
    "plugins/dev-workflow/.claude-plugin/plugin.json" \
    ".mcp.json" \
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
    ".claude/commands/deploy.md" \
    "examples/.claude-plugin/marketplace.json" \
    "examples/plugins/dev-workflow/.claude-plugin/plugin.json" \
    "plugins/team/dev-workflow/.claude-plugin/plugin.json" \
    "examples/.mcp.json" \
    "plugins/dev-workflow/.claude-plugin/plugin.json.bak" \
    ".mcp.json.example" \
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

# >>> behavior-tests（自リポ配備分とテンプレートで同じ内容にする。plugins/dev-workflow/tests/automerge-templates.bats が比べる）
# ── (1-f) 判定の振る舞い: gh を偽物に差し替えて automerge-script を実行する ───
# 文字列があるかではなく、「マージの呼び出しに到達したか」「PR に何を書いたか」「終了コード」を見る。
# AUTOMERGE_TEST_ONLY に見出しの一部を入れると、その名前を含む場面だけを動かす（未設定なら全部）。
#
# 偽物の gh は、$SC の下の JSON を返す。<キー>.json が 1 ページ目、<キー>.p2.json が 2 ページ目。
# <キー>.v2.json があれば、そのキーの 2 回目以降の取得で代わりに返す（マージ直前の取り直しの再現）。
# fail-<キー> に「<何回目から> <何回目まで> [partial]」と書くと、その回の取得が失敗する
# （partial は 1 ページ目を出力してから失敗する）。定義していない宛先は失敗にする。
mkdir -p "$TMPD/fake-bin"
cat > "$TMPD/fake-bin/gh" <<'GH'
#!/usr/bin/env bash
F="$GH_FAKE_DIR"
ARGS="$*"
fails() { # $1=キー。呼び出し回数を数え、失敗させる回なら 0 を返す
  local n=0 from to
  [ -f "$F/n-$1" ] && n=$(<"$F/n-$1")
  CALL_N=$((n + 1)); PARTIAL=""
  printf '%s' "$CALL_N" > "$F/n-$1"
  [ -f "$F/fail-$1" ] || return 1
  read -r from to PARTIAL < "$F/fail-$1"
  [ "$CALL_N" -ge "$from" ] && [ "$CALL_N" -le "$to" ]
}
refuse() { echo "gh: 偽物の失敗: $ARGS (HTTP 500)" >&2; exit 1; }

case "$1" in
  label) echo "$2 $3" >> "$F/repo-labels"; exit 0 ;;
  pr)
    [ "$2" = comment ] || refuse
    n="$3"; body=""
    while [ $# -gt 0 ]; do [ "$1" = --body ] && body="$2"; shift; done
    fails "comment-$n" && refuse
    echo "comment $n" >> "$F/writes"; echo "comment $n" >> "$F/calls"
    printf '%s\n' "$body" >> "$F/posted-$n"
    exit 0 ;;
  api) shift ;;
  *) refuse ;;
esac

method=""; jqx=""; slurp=0; paginate=0; ep=""; fields=""
while [ $# -gt 0 ]; do
  case "$1" in
    -X|--method) method="$2"; shift 2 ;;
    --jq|-q) jqx="$2"; shift 2 ;;
    --slurp) slurp=1; shift ;;
    --paginate) paginate=1; shift ;;
    -f|-F) fields="$fields $2"; shift 2 ;;
    *) ep="$1"; shift ;;
  esac
done
[ -n "$method" ] || { if [ -n "$fields" ]; then method=POST; else method=GET; fi; }
path="${ep%%\?*}"; query="${ep#"$path"}"; path="${path#repos/o/r/}"

if [ "$method" != GET ]; then
  n="${path#*/}"; n="${n%%/*}"
  case "$method $path" in
    "PUT pulls/$n/merge")
      echo "merge $n" >> "$F/calls"
      [ "$GH_TOKEN" = pat ] || refuse
      sha=$(jq -r .head.sha "$F/pr-$n.json")
      case "$fields" in *"sha=$sha"*) ;; *) echo "gh: Head branch was modified (HTTP 409)" >&2; exit 1 ;; esac
      echo "merge $n" >> "$F/writes"; : > "$F/merged-$n" ;;
    "POST issues/$n/labels")
      fails "addlabel-$n" && refuse
      echo "label $n $fields" >> "$F/writes"; echo "label $n" >> "$F/calls" ;;
    "DELETE issues/$n/labels/human-merge")
      fails "dellabel-$n" && refuse
      echo "unlabel $n human-merge" >> "$F/writes"; echo "unlabel $n" >> "$F/calls" ;;
    *) refuse ;;
  esac
  exit 0
fi

case "$path" in
  pulls) key=pulls ;;
  pulls/*/files) key="${path#pulls/}"; key="files-${key%/files}" ;;
  pulls/*) key="pr-${path#pulls/}" ;;
  issues/*/labels) key="${path#issues/}"; key="labels-${key%/labels}" ;;
  issues/*/comments) key="${path#issues/}"; key="comments-${key%/comments}" ;;
  issues/*/events) key="${path#issues/}"; key="events-${key%/events}" ;;
  compare/main...*) key="compare-${path#compare/main...}" ;;
  commits/*/check-suites) key="${path#commits/}"; key="suites-${key%/check-suites}" ;;
  commits/*/check-runs) key="${path#commits/}"; key="runs-${key%/check-runs}"
    case "$query" in *filter=all*) key="all$key" ;; esac ;;
  *) refuse ;;
esac
echo "$key" >> "$F/calls"
fails "$key"; failed=$?
# 途中のページの失敗は、次のページを読む取得でだけ起きる
[ "$PARTIAL" = partial ] && [ "$paginate" -eq 0 ] && failed=1
[ "$failed" -eq 0 ] && [ "$PARTIAL" != partial ] && refuse
base="$F/$key"
[ "$CALL_N" -ge 2 ] && [ -f "$base.v2.json" ] && base="$base.v2"
[ -f "$base.json" ] || refuse
out=$(<"$base.json")
if [ "$paginate" -eq 1 ] && [ "$failed" -ne 0 ] && [ -f "$base.p2.json" ]; then
  if [ "$slurp" -eq 1 ]; then out="$out,$(<"$base.p2.json")"; else out="$out
$(<"$base.p2.json")"; fi
fi
[ "$slurp" -eq 1 ] && out="[$out]"
if [ -n "$jqx" ]; then printf '%s' "$out" | jq -r "$jqx"; else printf '%s' "$out"; fi
[ "$failed" -eq 0 ] && refuse
exit 0
GH
printf '#!/bin/sh\nexit 0\n' > "$TMPD/fake-bin/sleep"
chmod +x "$TMPD/fake-bin/gh" "$TMPD/fake-bin/sleep"

extract_script "$WF" "automerge-script" > "$TMPD/am.sh"
extract_block "$WF" "required-checks" | grep -vE '# (>>>|<<<)' \
  | sed "s/^ *//; s/^REQUIRED_CHECKS='//; s/'\$//" | grep -v '^$' > "$TMPD/sc-required.txt"
LAST_REQUIRED=$(tail -1 "$TMPD/sc-required.txt")
T1=2026-01-01T00:00:00Z
T2=2026-01-02T00:00:00Z
T3=2026-01-03T00:00:00Z

# 場面を始める。AUTOMERGE_TEST_ONLY に合わなければ 1 を返す（その場面を飛ばす）
SC_COUNT=0
sc() {
  case "$1" in *"${AUTOMERGE_TEST_ONLY:-}"*) ;; *) return 1 ;; esac
  SC_NAME="$1"; SC_COUNT=$((SC_COUNT + 1)); SC="$TMPD/sc-$SC_COUNT"; SC_LIST=""; SC_MISS=""
  mkdir -p "$SC"
}
sc_head() { printf '%040d' "$1"; }                       # PR 番号から作る 40 桁の HEAD
sc_run_json() { # $1=id $2=名前 $3=status $4=conclusion（空なら null） $5=started_at $6=suite
  if [ -n "$4" ]; then c="\"$4\""; else c=null; fi
  printf '{"id":%s,"name":"%s","status":"%s","conclusion":%s,"started_at":"%s","check_suite":{"id":%s}}' "$1" "$2" "$3" "$c" "$5" "$6"
}
sc_required_runs() { # $1=id の始まり $2=conclusion $3=started_at $4=suite。必須チェックを全部並べる
  i=$1; sep=""
  while IFS= read -r c_name; do
    printf '%s' "$sep"; sc_run_json "$i" "$c_name" completed "$2" "$3" "$4"
    i=$((i + 1)); sep=","
  done < "$TMPD/sc-required.txt"
}
sc_runs() { # $1=ファイル名 $2=total_count（auto なら件数） $3=check_runs の中身
  t=$2; [ "$t" = auto ] && t=$(printf '[%s]' "$3" | jq length)
  printf '{"total_count":%s,"check_runs":[%s]}' "$t" "$3" > "$SC/$1.json"
}
sc_suites() { # $1=ファイル名 $2=total_count（auto なら件数） $3=「id:app:status」を空白区切り
  j=""; k=0
  for s in $3; do
    a=${s#*:}; j="$j${j:+,}{\"id\":${s%%:*},\"app\":{\"slug\":\"${a%%:*}\"},\"status\":\"${a#*:}\"}"; k=$((k + 1))
  done
  t=$2; [ "$t" = auto ] && t=$k
  printf '{"total_count":%s,"check_suites":[%s]}' "$t" "$j" > "$SC/$1.json"
}
sc_labels() { # $1=ファイル名 $2=ラベル（空白区切り）
  j=""; for l in $2; do j="$j${j:+,}{\"name\":\"$l\"}"; done
  printf '[%s]' "$j" > "$SC/$1.json"
}
# $1=投稿者 $2=created_at $3=本文（JSON の文字列の中身） $4=author_association（missing なら欄ごと無し。
# 省略時は、ロボットが NONE、それ以外が OWNER）
sc_comment() {
  case "${4:-$1}" in
    missing) assoc="" ;;
    'github-actions[bot]') assoc='"author_association":"NONE",' ;;
    *) assoc="\"author_association\":\"${4:-OWNER}\"," ;;
  esac
  printf '{"user":{"login":"%s"},%s"html_url":"https://example.test/c","created_at":"%s","body":"%s"}' "$1" "$assoc" "$2" "$3"
}
# 合格の 4 つの記録。$1=HEAD $2=author_association
sc_declared() { sc_comment owner "$T1" "## リスク宣言\\n対象 HEAD: $1\\nリスクなし — 中身" "${2:-}"; }
sc_spec() { sc_comment owner "$T1" "## 仕様宣言\\n対象 HEAD: $1\\n中身" "${2:-}"; }
sc_evidence() { sc_comment owner "$T1" "## 動作確認\\n対象 HEAD: $1\\n中身" "${2:-}"; }
sc_docs() { sc_comment owner "$T1" "## ドキュメント文字列の整合確認\\n対象 HEAD: $1\\n中身" "${2:-}"; }
sc_rest() { printf '%s,%s,%s' "$(sc_spec "$1")" "$(sc_evidence "$1")" "$(sc_docs "$1")"; } # リスク宣言のほかの 3 つ
sc_passed() { printf '%s,%s' "$(sc_declared "$1")" "$(sc_rest "$1")"; }
sc_mark() { sc_comment owner "$T1" "親のマージ判断: 可\\n親が見た HEAD: $1\\n理由: 検査"; }
# 渡した順が作成順。n 件目の URL は $C_URL<n> で、created_at も n 秒ずつ後ろにずらす
C_URL='https://example.test/c#issuecomment-'
sc_comments() {
  printf '[%s]' "$2" | jq -c --arg url "$C_URL" 'to_entries | map((.key + 1) as $n | .value
    | .html_url = $url + ($n | tostring) | .created_at |= (fromdate + $n | todate))' > "$SC/$1.json"
}
sc_files() { # $1=ファイル名 $2=パス（空白区切り）。compare の形
  j=""; for p in $2; do j="$j${j:+,}{\"filename\":\"$p\"}"; done
  printf '{"files":[%s]}' "$j" > "$SC/$1.json"
}
sc_list() { # $1=ファイル名 $2=PR 番号（空白区切り）。どれも合格ラベル付き
  j=""; for q in $2; do j="$j${j:+,}{\"number\":$q,\"labels\":[{\"name\":\"agent-review:passed\"}]}"; done
  printf '[%s]' "$j" > "$SC/$1.json"
}
# 全条件を満たす PR を 1 件置く。$1=番号 $2=ラベル（省略時は合格だけ）
sc_pr() {
  h=$(sc_head "$1")
  printf '{"number":%s,"draft":false,"merged":false,"head":{"sha":"%s"},"base":{"ref":"main"}}' "$1" "$h" > "$SC/pr-$1.json"
  sc_labels "labels-$1" "${2:-agent-review:passed}"
  sc_comments "comments-$1" "$(sc_passed "$h")"
  printf '[]' > "$SC/events-$1.json"
  sc_files "compare-$h" "src/app.js"
  printf '[{"filename":"src/app.js"}]' > "$SC/files-$1.json"
  sc_runs "runs-$h" auto "$(sc_required_runs 100 success "$T1" 1)"
  sc_suites "suites-$h" auto "1:github-actions:completed"
  SC_LIST="$SC_LIST $1"
  sc_list pulls "$SC_LIST"
}
# 実行する。$1=イベント名 $2=ラベルが付いた PR $3=手動実行の pr 入力 $4=dry_run
sc_go() {
  GH_FAKE_DIR="$SC" PATH="$SC/bin:$TMPD/fake-bin:$PATH" GH_TOKEN=t MERGE_TOKEN=pat REPO=o/r BASE_BRANCH=main \
    AUTOMERGE_PAUSED='' DRY_RUN="${4:-}" ONLY_PR="${3:-}" EVENT_NAME="${1:-schedule}" EVENT_PR="${2:-}" \
    RUN_URL=https://example.test/run bash -e "$TMPD/am.sh" > "$SC/out" 2>&1 < /dev/null
  SC_RC=$?
}
# 語 $1 を渡した grep を、$2 回目から $3 回目まで終了コード 2 で失敗させる（ほかの grep は本物を動かす）
REAL_GREP=$(command -v grep)
grep_fails() {
  mkdir -p "$SC/bin"; printf '%s' "$1" > "$SC/grep-word"
  cat > "$SC/bin/grep" <<EOF
#!/usr/bin/env bash
word=\$(<"$SC/grep-word")
for a in "\$@"; do
  [ "\$a" = "\$word" ] || continue
  n=0; [ -f "$SC/n-grep" ] && n=\$(<"$SC/n-grep")
  n=\$((n + 1)); printf '%s' "\$n" > "$SC/n-grep"
  if [ "\$n" -ge $2 ] && [ "\$n" -le $3 ]; then exit 2; fi
done
exec "$REAL_GREP" "\$@"
EOF
  chmod +x "$SC/bin/grep"
}
# 期待。外れたら理由を SC_MISS にためる
want_merged() { for q in "$@"; do [ -f "$SC/merged-$q" ] || SC_MISS="$SC_MISS PR #$q がマージされない;"; done; }
want_unmerged() {
  for q in "$@"; do
    if grep -qx "merge $q" "$SC/calls" 2>/dev/null; then SC_MISS="$SC_MISS PR #$q のマージの呼び出しに到達した;"; fi
  done
}
want_out() { grep -qF -- "$1" "$SC/out" || SC_MISS="$SC_MISS ログに「$1」が無い;"; }
want_no_writes() { [ ! -e "$SC/writes" ] || SC_MISS="$SC_MISS 書き込みがある: $(tr '\n' ',' < "$SC/writes");"; }
# 合格の記録で止まった理由が 1 つだけで、それが $1 で始まる
want_only_reason() {
  [ "$(grep -c '^合格の記録が通らない: ' "$SC/out")" -eq 1 ] || SC_MISS="$SC_MISS 止めた理由が 1 つでない;"
  want_out "合格の記録が通らない: $1"
}
want_write() { grep -qxF -- "$1" "$SC/writes" 2>/dev/null || SC_MISS="$SC_MISS 書き込み「$1」が無い;"; }
want_no_write() { if grep -qF -- "$1" "$SC/writes" 2>/dev/null; then SC_MISS="$SC_MISS 書き込み「$1」がある;"; fi; }
want_rc0() { [ "$SC_RC" -eq 0 ] || SC_MISS="$SC_MISS 終了コードが ${SC_RC}（0 のはず）;"; }
want_failed() { [ "$SC_RC" -ne 0 ] || SC_MISS="$SC_MISS 実行が成功で終わった;"; }
want_error_for() { grep -qE "^::error::.*PR #$1( |の|は|$)" "$SC/out" || SC_MISS="$SC_MISS PR #$1 の ::error:: が無い;"; }
sc_end() {
  if [ -z "$SC_MISS" ]; then
    ok "$SC_NAME"
  else
    ng "$SC_NAME —$SC_MISS"
    tail -5 "$SC/out" | sed 's/^/      | /'
  fi
}
SELF_JOB=$(extract_block "$WF" "self-job-name" | sed -n "s/^ *SELF_JOB_NAME='\(.*\)'\$/\1/p")
H7=$(sc_head 7)
H8=$(sc_head 8)
OLD=$(sc_head 99)

if ! command -v jq >/dev/null 2>&1 || ! command -v bash >/dev/null 2>&1; then
  ng "判定の振る舞いの検査に jq と bash が要る"
else
  # --- CI ---
  if [ -n "$SELF_JOB" ] && [ "$SELF_JOB" = "$(sed -n 's/^    name: //p' "$WF")" ]; then
    ok "自分のジョブ名の定数が自動マージのジョブの name: と一致する"
  else
    ng "自分のジョブ名の定数（SELF_JOB_NAME）が自動マージのジョブの name: と一致しない"
  fi

  sc "CI: 全条件を満たす PR はマージする" && {
    sc_pr 7; sc_go; want_merged 7; want_rc0; want_write "comment 7"; sc_end; }

  sc "CI: 自分のジョブの未完了と、check-run が 0 件の未完了の suite は数えない" && {
    sc_pr 7
    sc_runs "runs-$H7" auto "$(sc_required_runs 100 success "$T1" 1),$(sc_run_json 200 "$SELF_JOB" in_progress "" "$T2" 2)"
    sc_suites "suites-$H7" auto "1:github-actions:completed 2:github-actions:in_progress 3:github-actions:queued 4:vercel:queued"
    sc_go; want_merged 7; want_rc0; sc_end; }

  # 閉じて開き直した直後の形（検証用 PR #2340 で観測）: 前の suite の成功と、新しい suite の成功済み・未完了が並ぶ
  sc "CI: 前回の成功が残っていても、未完了の check-run があればマージしない" && {
    sc_pr 7
    sc_runs "runs-$H7" auto "$(sc_required_runs 100 success "$T1" 1),$(sc_run_json 199 "$(head -1 "$TMPD/sc-required.txt")" completed success "$T2" 2),$(sc_run_json 200 "shard 2/4" in_progress "" "$T2" 2)"
    sc_suites "suites-$H7" auto "1:github-actions:completed 2:vercel:in_progress"
    sc_go; want_unmerged 7; want_out "shard 2/4"; want_rc0; sc_end; }

  sc "CI: 未完了の check-run が 2 ページ目にあってもマージしない" && {
    sc_pr 7
    n=$(($(wc -l < "$TMPD/sc-required.txt") + 1))
    sc_runs "runs-$H7" "$n" "$(sc_required_runs 100 success "$T1" 1)"
    sc_runs "runs-$H7.p2" "$n" "$(sc_run_json 200 "shard 2/4" queued "" "$T2" 2)"
    sc_go; want_unmerged 7; want_out "shard 2/4"; sc_end; }

  sc "CI: 全ジョブの再実行の直後（check-run が 0 件）は、前の回の成功を拾わない" && {
    sc_pr 7
    sc_runs "allruns-$H7" auto "$(sc_required_runs 100 success "$T1" 1)"
    sc_runs "runs-$H7" auto ""
    sc_go; want_unmerged 7; want_out "必須チェックが green でない"; want_rc0; sc_end; }

  sc "CI: check-run が全部終わっていても、suite が未完了ならマージしない" && {
    sc_pr 7
    sc_runs "runs-$H7" auto "$(sc_required_runs 100 success "$T1" 1),$(sc_run_json 200 "shard 1/4" completed success "$T2" 2)"
    sc_suites "suites-$H7" auto "1:github-actions:completed 2:github-actions:in_progress"
    sc_go; want_unmerged 7; want_out "check-suite"; want_rc0; sc_end; }

  sc "CI: 必須チェックの最新の結果が success でなければマージしない" && {
    sc_pr 7
    sc_runs "runs-$H7" auto "$(sc_required_runs 100 success "$T1" 1),$(sc_run_json 200 "$LAST_REQUIRED" completed failure "$T2" 1)"
    sc_go; want_unmerged 7; want_out "必須チェックが green でない: $LAST_REQUIRED"; want_rc0; sc_end; }

  # $1=名前 $2・$3=同じ時刻に始まった同名の必須チェックの結果（返る順）
  same_start() {
    sc "CI: 同じ時刻に始まった同名の必須チェックが${1}の順に並んでもマージしない" && {
      sc_pr 7
      sc_runs "runs-$H7" auto "$(sc_required_runs 100 success "$T1" 1),$(sc_run_json 200 "$LAST_REQUIRED" completed "$2" "$T2" 1),$(sc_run_json 201 "$LAST_REQUIRED" completed "$3" "$T2" 1)"
      sc_go; want_unmerged 7; want_out "必須チェックが green でない: $LAST_REQUIRED"; want_rc0; sc_end; }
  }
  same_start "失敗・成功" failure success
  same_start "成功・失敗" success failure

  sc "CI: check-runs の件数が total_count より少なければマージしない" && {
    sc_pr 7; sc_runs "runs-$H7" 50 "$(sc_required_runs 100 success "$T1" 1)"
    sc_go; want_unmerged 7; want_out "total_count"; sc_end; }

  sc "CI: check-suites の件数が total_count より少なければマージしない" && {
    sc_pr 7; sc_suites "suites-$H7" 50 "1:github-actions:completed"
    sc_go; want_unmerged 7; want_out "total_count"; sc_end; }

  for api in runs suites; do
    sc "CI: check-$api の途中のページで失敗したら、出力済みのページを使わない" && {
      sc_pr 7; echo "1 999 partial" > "$SC/fail-$api-$H7"
      sc_go; want_unmerged 7; want_failed; want_error_for 7; sc_end; }
    sc "CI: マージ直前の check-$api の取得に失敗したらマージしない" && {
      sc_pr 7; echo "2 999" > "$SC/fail-$api-$H7"
      sc_go; want_unmerged 7; want_failed; want_error_for 7; sc_end; }
  done

  sc "CI: 最初の判定のあとに CI のやり直しが始まったらマージしない" && {
    sc_pr 7
    sc_runs "runs-$H7.v2" auto "$(sc_required_runs 100 success "$T1" 1),$(sc_run_json 200 "shard 2/4" queued "" "$T2" 2)"
    sc_go; want_unmerged 7; want_out "shard 2/4"; want_rc0; sc_end; }

  sc "CI: 直前の見直しは、PR の状態とラベルの再確認のあと、マージの呼び出しの直前に行う" && {
    sc_pr 7; sc_go
    got=$(grep -B 4 -x 'merge 7' "$SC/calls" | tr '\n' ' ')
    case "$got" in
      "pr-7 labels-7 suites-$H7 runs-$H7 merge 7 "|"pr-7 labels-7 runs-$H7 suites-$H7 merge 7 ") ;;
      *) SC_MISS=" 呼び出しの順: $got" ;;
    esac
    sc_end; }

  # --- 合格の照合 ---
  # 判定の部分で止まり、理由が $3 の 1 つだけで、PR に何も書かないこと。$1=名前 $2=コメントの中身
  records_block() {
    sc "照合: $1 ではマージしない" && {
      sc_pr 7; sc_comments comments-7 "$2"
      sc_go; want_unmerged 7; want_only_reason "$3"; want_no_writes; want_rc0; sc_end; }
  }
  records_pass() {
    sc "照合: $1 はマージする" && {
      sc_pr 7; sc_comments comments-7 "$2"; sc_go; want_merged 7; want_rc0; sc_end; }
  }
  # $3=足りない見出し
  binding_blocks() { records_block "$1" "$2" "足りない記録: 「${3}」。"; }
  D7=$(sc_declared "$H7"); S7=$(sc_spec "$H7"); E7=$(sc_evidence "$H7"); G7=$(sc_docs "$H7"); R7=$(sc_rest "$H7")
  H_RISK='## リスク宣言'; H_SPEC='## 仕様宣言'; H_EVID='## 動作確認'; H_DOCS='## ドキュメント文字列の整合確認'

  binding_blocks "リスク宣言だけ無い PR" "$R7" "$H_RISK"
  binding_blocks "仕様宣言だけ無い PR" "$D7,$E7,$G7" "$H_SPEC"
  binding_blocks "動作確認の証拠だけ無い PR" "$D7,$S7,$G7" "$H_EVID"
  binding_blocks "文書の整合の記録だけ無い PR" "$D7,$S7,$E7" "$H_DOCS"

  # 4 つのうち 1 つだけを、古い HEAD・HEAD が 2 行目に無い・関係者でない投稿者、に置き換える
  # $1=呼び名 $2=見出し $3=その記録を作る関数 $4・$5=前と後ろに並べるほかの記録（コンマ付き）
  one_missing() {
    binding_blocks "${1}が古い HEAD の PR" "$4$("$3" "$OLD")$5" "$2"
    binding_blocks "HEAD が 2 行目に無い宣言や証拠（${1}）の PR" "$4$(sc_comment owner "$T1" "$2\\n\\n対象 HEAD: $H7\\nリスクなし — 中身")$5" "$2"
    # 関係者（OWNER・MEMBER・COLLABORATOR）でない投稿者の分は、書式と HEAD が正しくても数えない
    for assoc_out in CONTRIBUTOR NONE missing; do
      binding_blocks "${1}だけ投稿者が関係者でない（${assoc_out}）PR" "$4$("$3" "$H7" "$assoc_out")$5" "$2"
    done
  }
  one_missing "リスク宣言" "$H_RISK" sc_declared "" ",$S7,$E7,$G7"
  one_missing "仕様宣言" "$H_SPEC" sc_spec "$D7," ",$E7,$G7"
  one_missing "動作確認の証拠" "$H_EVID" sc_evidence "$D7,$S7," ",$G7"
  one_missing "文書の整合の記録" "$H_DOCS" sc_docs "$D7,$S7,$E7," ""
  binding_blocks "1 つのコメントに両方の見出しがある PR" "$(sc_comment owner "$T1" "$H_RISK\\n対象 HEAD: $H7\\nリスクなし — 中身\\n$H_EVID\\n対象 HEAD: $H7"),$S7,$G7" "$H_EVID"
  binding_blocks "動作確認を主に依頼したコメントしか無い PR" "$D7,$S7,$(sc_comment owner "$T1" "$H_EVID: 主に依頼\\n対象 HEAD: $H7"),$G7" "$H_EVID"
  binding_blocks "宣言も証拠も投稿者が関係者でない PR" "$(sc_declared "$H7" NONE),$S7,$(sc_evidence "$H7" NONE),$G7" "${H_RISK}」「${H_EVID}"

  for assoc_in in OWNER MEMBER COLLABORATOR; do
    records_pass "投稿者が ${assoc_in} の宣言と証拠は数えるので、4 つの記録がそろった PR" "$(sc_declared "$H7" "$assoc_in"),$(sc_spec "$H7" "$assoc_in"),$(sc_evidence "$H7" "$assoc_in"),$(sc_docs "$H7" "$assoc_in")"
  done
  sc "照合: 関係者の宣言と証拠がそろっていれば、関係者でない投稿者の同じ書式のコメントが混じってもマージする" && {
    sc_pr 7; sc_comments comments-7 "$(sc_declared "$H7" NONE),$D7,$R7,$(sc_evidence "$H7" CONTRIBUTOR)"
    sc_go; want_merged 7; want_rc0; sc_end; }

  # --- リスク宣言の種類と、許容の記録 ---
  # 今の HEAD のリスク宣言を作る。引数は 3 行目からの行
  risk() { b="$H_RISK\\n対象 HEAD: $H7"; for l in "$@"; do b="$b\\n$l"; done; sc_comment owner "$T1" "$b" "${RISK_ASSOC:-}"; }
  # 論点なしの確認。$1=結果 $2=宣言が何件目のコメントか $3=HEAD $4=author_association
  no_point() { sc_comment owner "$T1" "論点なしの確認: $1\\n対象 HEAD: ${3:-$H7}\\n宣言: $C_URL${2:-1}" "${4:-}"; }
  # $1=名前 $2=リスク宣言から始まるコメントの列 $3=止める宣言が何件目か（省略時は 1）
  allow_blocks() { records_block "$1" "$2,$R7" "主のリスク許容が要る宣言に、成立する許容の記録が無い: $C_URL${3:-1} "; }
  refused_blocks() { records_block "$1" "$2,$R7" "主の最後の回答が許容でない: ${C_URL}1 "; }
  allow_passes() { records_pass "$1" "$2,$R7"; }
  NEED='主のリスク許容が必要。'
  ALLOW='主の回答: 許容 — https://example.test/reply'
  REFUSE='主の回答: 許容しない — https://example.test/no'
  AUTH='真正性確認: 済 — 確認者 G / 2026-01-01'
  CARRY='主の回答: 許容（引き継ぎ） — https://example.test/reply'
  CARRY_FROM='引き継ぎ元: 前の HEAD の宣言'
  CARRY_WHY='引き継ぎの根拠: 根拠ファイルの差分なし'
  LIST_URL='https://example.test/o/r/issues/1#issuecomment-9'
  DENY="主の回答: 許容 — 禁止の一覧（pr-risk が子 #12 の一覧に無い。${LIST_URL}）"
  ISSUE_OK='issue で承認済み — issue #1 の目的'
  ISSUE_PROOF='承認の証拠: https://example.test/start'
  ISSUE_AGAIN='確かめ直し: 済 — 確認者 G / 2026-01-01'
  NOPOINT='論点なし — 新たに生じるリスクは無い'

  # 種類を読めない宣言
  for bad in '中身' '' '主のリスク許容は不要' 'リスクなし'; do
    records_block "リスク宣言の 3 行目が「${bad}」の PR" "$(risk "$bad"),$R7" "リスク宣言の種類を読めない: ${C_URL}1 "
  done
  records_block "読める宣言のあとに読めない宣言が続く PR" "$D7,$(risk 不明),$R7" "リスク宣言の種類を読めない: ${C_URL}2 "
  sc "照合: 種類を読めない宣言で止めたログに、3 行目に書く 2 つの形を出す" && {
    sc_pr 7; sc_comments comments-7 "$(risk 不明),$R7"
    sc_go; want_unmerged 7; want_out "「リスクなし — …」"; want_out "「主のリスク許容が必要。」"; sc_end; }
  allow_passes "読めない宣言のあとに「リスクなし」を投稿し直した PR" "$(risk 不明),$D7"
  allow_passes "読めない宣言のあとに許容のある宣言を投稿し直した PR" "$(risk 不明),$(risk "$NEED" "$ALLOW" "$AUTH")"
  allow_passes "許容のある宣言・読めない宣言・「リスクなし」の順の PR" "$(risk "$NEED" "$ALLOW" "$AUTH"),$(risk 不明),$D7"
  allow_blocks "読めない宣言のあとに許容の無い宣言が続く PR" "$(risk 不明),$(risk "$NEED")" 2
  allow_blocks "許容の無い宣言・読めない宣言・「リスクなし」の順の PR" "$(risk "$NEED"),$(risk 不明),$D7"

  # 成立する形
  allow_passes "主から直接の許容と真正性確認がある PR" "$(risk "$NEED" "" "論点あり — 中身" "$ALLOW" "$AUTH")"
  allow_passes "主から直接の許容が会話で受領で、行が箇条書きの PR" "$(risk "$NEED" "- 主の回答: 許容 — 会話で受領" "- $AUTH")"
  allow_passes "許容の記録が CRLF の PR" "$(risk "$NEED\\r" "$ALLOW\\r" "$AUTH\\r")"
  allow_passes "前の HEAD から引き継いだ許容の 4 行がある PR" "$(risk "$NEED" "$CARRY" "$CARRY_FROM" "$CARRY_WHY" "$AUTH")"
  allow_passes "禁止の一覧の許容がある PR" "$(risk "$NEED" "$DENY")"
  allow_passes "禁止の一覧の許容で、番号と URL の間に説明の文がある PR" "$(risk "$NEED" "主の回答: 許容 — 禁止の一覧（pr-risk が子 #12 の一覧に無い。説明の文。 ${LIST_URL}）")"
  allow_passes "issue で承認済みの 4 行がある PR" "$(risk "$NEED" "$ISSUE_OK" "$ISSUE_PROOF" "$AUTH" "$ISSUE_AGAIN")"
  allow_passes "論点なしの確認が通すの PR" "$(risk "$NEED" "" "$NOPOINT"),$(no_point 通す)"

  # 成立する形が無い
  allow_blocks "許容が要るのに許容の記録が無い PR" "$(risk "$NEED" "" "論点あり — 中身")"
  sc "照合: 許容の記録が無くて止めたログに、することを出す" && {
    sc_pr 7; sc_comments comments-7 "$(risk "$NEED"),$R7"
    sc_go; want_unmerged 7; want_out "主の許容を得て宣言に記録する"; want_out "agent-review:passed を外して保留にする"; sc_end; }
  allow_blocks "前の HEAD の宣言にだけ許容がある PR" "$(risk "$NEED"),$(risk "$NEED" "$ALLOW" "$AUTH" | sed "s/$H7/$OLD/")"
  allow_blocks "許容の行を持つ宣言の投稿者が関係者でない PR" "$(risk "$NEED"),$(RISK_ASSOC=NONE; risk "$NEED" "$ALLOW" "$AUTH")"
  allow_blocks "主から直接の許容に真正性確認が無い PR" "$(risk "$NEED" "$ALLOW")"
  allow_blocks "主から直接の許容の真正性確認が回答より前にしか無い PR" "$(risk "$NEED" "$AUTH" "$ALLOW")"
  allow_blocks "引き継ぎ元の行が無い PR" "$(risk "$NEED" "$CARRY" "引き継ぎ元: " "$CARRY_WHY" "$AUTH")"
  allow_blocks "引き継ぎの根拠の行が無い PR" "$(risk "$NEED" "$CARRY" "$CARRY_FROM" "$AUTH")"
  allow_blocks "引き継ぎの根拠の中身が無い PR" "$(risk "$NEED" "$CARRY" "$CARRY_FROM" "引き継ぎの根拠: " "$AUTH")"
  allow_blocks "引き継ぎ元が回答より前にしか無い PR" "$(risk "$NEED" "$CARRY_FROM" "$CARRY" "$CARRY_WHY" "$AUTH")"
  allow_blocks "引き継ぎの根拠が回答より前にしか無い PR" "$(risk "$NEED" "$CARRY_WHY" "$CARRY" "$CARRY_FROM" "$AUTH")"
  allow_blocks "引き継ぎの真正性確認の行が無い PR" "$(risk "$NEED" "$CARRY" "$CARRY_FROM" "$CARRY_WHY")"
  allow_blocks "禁止の一覧の許容が書きかけの PR" "$(risk "$NEED" "主の回答: 許容 — 禁止の一覧（" "$AUTH")"
  allow_blocks "禁止の一覧の許容に子の番号が無い PR" "$(risk "$NEED" "主の回答: 許容 — 禁止の一覧（pr-risk が子の一覧に無い。${LIST_URL}）" "$AUTH")"
  allow_blocks "禁止の一覧の許容にコメントの URL が無い PR" "$(risk "$NEED" "主の回答: 許容 — 禁止の一覧（pr-risk が子 #12 の一覧に無い。https://example.test/o/r/issues/1）" "$AUTH")"
  allow_blocks "issue で承認済みの見出しの行が無い PR" "$(risk "$NEED" "$ISSUE_PROOF" "$AUTH" "$ISSUE_AGAIN")"
  allow_blocks "issue で承認済みの見出しの中身が無い PR" "$(risk "$NEED" "issue で承認済み — " "$ISSUE_PROOF" "$AUTH" "$ISSUE_AGAIN")"
  allow_blocks "issue で承認済みの証拠の行が無い PR" "$(risk "$NEED" "$ISSUE_OK" "承認の証拠: " "$AUTH" "$ISSUE_AGAIN")"
  allow_blocks "issue で承認済みの真正性確認の行が無い PR" "$(risk "$NEED" "$ISSUE_OK" "$ISSUE_PROOF" "$ISSUE_AGAIN")"
  allow_blocks "issue で承認済みの確かめ直しの行が無い PR" "$(risk "$NEED" "$ISSUE_OK" "$ISSUE_PROOF" "$AUTH")"
  allow_blocks "論点なしの行が無い宣言に確認だけがある PR" "$(risk "$NEED"),$(no_point 通す)"
  allow_blocks "論点なしの確認が無い PR" "$(risk "$NEED" "$NOPOINT")"
  allow_blocks "論点なしの確認が別の宣言の URL の PR" "$(risk "$NEED" "$NOPOINT"),$(no_point 通す 9)"
  allow_blocks "論点なしの確認が古い HEAD の PR" "$(risk "$NEED" "$NOPOINT"),$(no_point 通す 1 "$OLD")"
  allow_blocks "論点なしの確認の投稿者が関係者でない PR" "$(risk "$NEED" "$NOPOINT"),$(no_point 通す 1 "" NONE)"
  allow_blocks "最新の論点なしの確認が論点ありの PR" "$(risk "$NEED" "$NOPOINT"),$(no_point 通す),$(no_point 論点あり)"
  allow_blocks "最新の論点なしの確認が判断できないの PR" "$(risk "$NEED" "$NOPOINT"),$(no_point 通す),$(no_point 判断できない)"

  # 書きかけや関係ない確認が残っていても、成立する形がある
  allow_passes "issue で承認済みが書きかけで、主から直接の許容がある PR" "$(risk "$NEED" "$ISSUE_OK" "$ISSUE_PROOF" "$AUTH" "$ALLOW" "$AUTH")"
  allow_passes "論点なしの確認が論点ありで、主から直接の許容がある PR" "$(risk "$NEED" "$NOPOINT" "$ALLOW" "$AUTH"),$(no_point 論点あり)"
  allow_passes "論点なしの確認の通すのあとに、別の宣言への論点ありがある PR" "$(risk "$NEED" "$NOPOINT"),$(no_point 通す),$(no_point 論点あり 9)"
  allow_passes "論点なしの確認の通すのあとに、古い HEAD の論点ありがある PR" "$(risk "$NEED" "$NOPOINT"),$(no_point 通す),$(no_point 論点あり 1 "$OLD")"
  allow_passes "論点なしの確認の通すのあとに、関係者でない投稿者の論点ありがある PR" "$(risk "$NEED" "$NOPOINT"),$(no_point 通す),$(no_point 論点あり 1 "" NONE)"

  # 不許容
  refused_blocks "許容のあとに不許容が続く PR" "$(risk "$NEED" "$ALLOW" "$AUTH" "$REFUSE")"
  refused_blocks "不許容のあとに真正性確認だけがある PR" "$(risk "$NEED" "$REFUSE" "$AUTH")"
  refused_blocks "最後の回答に中身が無い PR" "$(risk "$NEED" "主の回答: 許容 — " "$AUTH")"
  refused_blocks "issue で承認済みの 4 行があっても最後の回答が不許容の PR" "$(risk "$NEED" "$ISSUE_OK" "$ISSUE_PROOF" "$AUTH" "$ISSUE_AGAIN" "$REFUSE")"
  refused_blocks "論点なしの確認が通すでも最後の回答が不許容の PR" "$(risk "$NEED" "$NOPOINT" "$REFUSE"),$(no_point 通す)"
  allow_blocks "不許容のあとの許容に新しい真正性確認が無い PR" "$(risk "$NEED" "$ALLOW" "$AUTH" "$REFUSE" "$ALLOW")"
  allow_passes "不許容のあとの許容に新しい真正性確認がある PR" "$(risk "$NEED" "$ALLOW" "$AUTH" "$REFUSE" "$ALLOW" "$AUTH")"

  # 宣言が 2 つ以上
  allow_blocks "許容の無い宣言のあとに「リスクなし」を投稿した PR" "$(risk "$NEED"),$D7"
  allow_blocks "句点の無い「許容が必要」のあとに「リスクなし」を投稿した PR" "$(risk "${NEED%。}"),$D7"
  allow_passes "許容が要る宣言が 2 つあり、最後の 1 つに許容がある PR" "$(risk "$NEED"),$(risk "$NEED" "$ALLOW" "$AUTH")"
  allow_blocks "許容が要る宣言が 2 つあり、前の 1 つにだけ許容がある PR" "$(risk "$NEED" "$ALLOW" "$AUTH"),$(risk "$NEED")" 2
  allow_passes "関係者でない投稿者が「許容が必要」の宣言を足した PR" "$D7,$(RISK_ASSOC=NONE; risk "$NEED")"

  sc "照合: A で合格したあと B を push したらマージしない" && {
    sc_pr 7
    sed "s/$H7/$H8/" "$SC/pr-7.json" > "$SC/pr-7.new" && mv "$SC/pr-7.new" "$SC/pr-7.json"
    for k in runs suites compare; do cp "$SC/$k-$H7.json" "$SC/$k-$H8.json"; done
    sc_go; want_unmerged 7; want_out "対象 HEAD"; want_rc0
    # 対照: B に記録を出し直せばマージする
    sc_comments comments-7 "$(sc_passed "$H8")"
    sc_go; want_merged 7; sc_end; }

  sc "照合: コメントの取得に失敗したらマージしない" && {
    sc_pr 7; echo "1 999 partial" > "$SC/fail-comments-7"; sc_go; want_unmerged 7; sc_end; }

  sc "照合: 一致するコメントのうしろに 64KB を超えるコメントが続いてもマージする" && {
    sc_pr 7
    big=$(awk 'BEGIN { for (i = 0; i < 1500; i++) printf "%s", "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\\n" }')
    sc_comments comments-7 "$(sc_passed "$H7"),$(sc_comment owner "$T2" "$big"),$(sc_comment owner "$T2" "$big")"
    [ "$(wc -c < "$SC/comments-7.json")" -gt 131072 ] || SC_MISS=" 例が 64KB を超えていない;"
    sc_go; want_merged 7; want_rc0; sc_end; }

  # --- 待ち行列と全 PR の見直し ---
  # concurrency の group の式を jq の式に読み替えて評価する（and / or の優先順位は同じ）
  GROUP=$(extract_block "$WF" "concurrency-group" | grep -v '^ *#' | tr '\n' ' ' | tr -s ' ')
  COND=$(printf '%s\n' "$GROUP" | sed -n "s/^.*group: >- \${{ (\(.*\)) && 'auto-merge' || format('auto-merge-{0}', github\.run_id) }} cancel-in-progress: false \$/\1/p")
  if [ -z "$COND" ]; then
    ng "待ち行列: concurrency の group を読めない（# >>> concurrency-group の間を、共有か実行ごとかを選ぶ式で書く）"
  else
    printf '%s\n' "$COND" | sed "s/&&/and/g; s/||/or/g; s/'/\"/g; s/github\.event/.github.event/g; s/inputs\./.inputs./g" > "$TMPD/group.jq"
    group_is() { # $1=shared か own $2=名前 $3=文脈の JSON
      got=$(printf '%s' "$3" | jq -r -f "$TMPD/group.jq" 2>&1)
      case "$1:$got" in
        shared:true|own:false) ok "待ち行列: $2" ;;
        *) ng "待ち行列: $2 —（共有の group に入るか: ${got}）" ;;
      esac
    }
    label_event() { printf '{"github":{"event_name":"pull_request_target","event":{"label":{"name":"%s"}}},"inputs":{}}' "$1"; }
    group_is own "判定に関係ないラベルの実行は共有の group に入らない" "$(label_event agent-review:pending)"
    group_is own "見送りラベルの実行は共有の group に入らない" "$(label_event human-merge)"
    group_is shared "合格ラベルの実行は共有の group に入る" "$(label_event agent-review:passed)"
    group_is shared "親の判断の印の実行は共有の group に入る" "$(label_event parent-merge-approved)"
    group_is shared "CI 完了の実行は共有の group に入る" '{"github":{"event_name":"workflow_run"},"inputs":{}}'
    group_is shared "定期実行は共有の group に入る" '{"github":{"event_name":"schedule"},"inputs":{}}'
    group_is shared "入力の無い手動実行は共有の group に入る" '{"github":{"event_name":"workflow_dispatch"},"inputs":{"dry_run":false,"pr":""}}'
    group_is own "dry_run の手動実行は共有の group に入らない" '{"github":{"event_name":"workflow_dispatch"},"inputs":{"dry_run":true,"pr":""}}'
    group_is own "pr 指定の手動実行は共有の group に入らない" '{"github":{"event_name":"workflow_dispatch"},"inputs":{"dry_run":false,"pr":"7"}}'
  fi

  sc "見直し: ラベルの実行は、その PR を先に見て、合格済みの全 open PR も 1 回ずつ見る" && {
    sc_pr 7; sc_pr 8; sc_go pull_request_target 8; want_merged 7 8; want_rc0
    [ "$(grep '^merge ' "$SC/writes" | tr '\n' ' ')" = "merge 8 merge 7 " ] || SC_MISS="$SC_MISS 順か回数が違う: $(grep '^merge ' "$SC/writes" | tr '\n' ' ');"
    [ "$(grep -c -- '^--- PR #8 ---' "$SC/out")" -eq 1 ] || SC_MISS="$SC_MISS PR #8 を 2 回見ている;"
    sc_end; }

  # PR 7 のラベルの実行が、後から来た PR 8 のラベルの実行に置き換わった形
  sc "見直し: 置き換えられた実行の PR が一覧の 2 ページ目にあってもマージする" && {
    sc_pr 7; sc_pr 8; sc_list pulls 8; sc_list pulls.p2 7
    sc_go pull_request_target 8; want_merged 7 8; want_rc0; sc_end; }

  sc "見直し: 合格ラベルの無い PR は一覧で除く" && {
    sc_pr 7; sc_pr 8
    printf '[{"number":8,"labels":[{"name":"agent-review:pending"}]},{"number":7,"labels":[{"name":"agent-review:passed"}]}]' > "$SC/pulls.json"
    sc_go; want_merged 7; want_unmerged 8
    if grep -qx 'pr-8' "$SC/calls"; then SC_MISS="$SC_MISS 合格ラベルの無い PR を取りに行っている;"; fi
    sc_end; }

  sc "見直し: pr 指定の手動実行はその PR だけを見る" && {
    sc_pr 7; sc_pr 8; sc_go workflow_dispatch "" 7; want_merged 7; want_unmerged 8; want_rc0; sc_end; }

  sc "見直し: open PR の一覧が途中のページで失敗したら、途中までを使わず失敗で終える" && {
    sc_pr 7; echo "1 999 partial" > "$SC/fail-pulls"
    sc_go; want_unmerged 7; want_failed; want_out "::error::"; sc_end; }

  sc "見直し: 一覧に失敗しても、ラベルの実行はその PR だけを判定してから失敗で終える" && {
    sc_pr 7; sc_pr 8; echo "1 999 partial" > "$SC/fail-pulls"
    sc_go pull_request_target 7; want_merged 7; want_unmerged 8; want_failed; want_out "::error::"; sc_end; }

  # --- 1 つの PR の処理の失敗 ---
  # PR 7 の $2 を $3 の回に失敗させ、後続の PR 8 がマージされることを見る。$4 があれば準備として評価する
  one_fails() {
    sc "失敗の切り離し: 先頭の PR の${1}が失敗しても後続を判定する" && {
      sc_pr 7; sc_pr 8; [ -z "${4:-}" ] || "$4"
      echo "$3" > "$SC/fail-$2"
      sc_go; want_unmerged 7; want_merged 8; want_failed; want_error_for 7; sc_end; }
  }
  touch_sacred() { sc_files "compare-$H7" ".claude/settings.json"; }
  robot_hold() { # 実差分を取れずにロボットが付けた human-merge が残っている PR 7
    sc_labels labels-7 "agent-review:passed human-merge"; sc_labels labels-7.v2 "agent-review:passed"
    printf '[%s]' "$(hm_event 'github-actions[bot]' "$T2")" > "$SC/events-7.json"
    sc_comments comments-7 "$(sc_passed "$H7"),$(sc_comment 'github-actions[bot]' "$T2" "$UNKNOWN_DIFF")"
  }
  hm_event() { printf '{"event":"labeled","label":{"name":"human-merge"},"actor":{"login":"%s"},"created_at":"%s"}' "$1" "$2"; }
  UNKNOWN_LINE='🔒 **auto-merge 対象外（差分を確かめられない）**'
  UNKNOWN_DIFF="$UNKNOWN_LINE\\n理由"
  one_fails "情報の取得" pr-7 "1 999"
  one_fails "ラベルの取得" labels-7 "1 999"
  one_fails "check-runs の取得" "runs-$H7" "1 999"
  one_fails "check-suites の取得" "suites-$H7" "1 999"
  one_fails "直前の状態の取り直し" pr-7 "2 999"
  one_fails "直前のラベルの取り直し" labels-7 "2 999"
  one_fails "ラベルの付与" addlabel-7 "1 999" touch_sacred
  one_fails "ラベルの取り外し" dellabel-7 "1 999" robot_hold
  one_fails "見送りの理由のコメント" comment-7 "1 999" touch_sacred

  one_fails "ラベルの 2 ページ目の取得" labels-7 "1 1 partial"
  one_fails "直前のラベルの 2 ページ目の取り直し" labels-7 "2 2 partial"

  # --- 見送りラベルとマージ条件の照合 ---
  sc "見送りラベル: 一覧の 2 ページ目にあってもマージしない" && {
    sc_pr 7; sc_labels labels-7.p2 "needs-approval"; sc_labels labels-7.v2 "agent-review:passed"
    sc_go; want_unmerged 7; want_out "needs-approval"; want_rc0; sc_end; }

  sc "見送りラベル: マージ直前に付いた分が一覧の 2 ページ目にあってもマージしない" && {
    sc_pr 7; sc_labels labels-7.v2 "agent-review:passed"; sc_labels labels-7.v2.p2 "needs-approval"
    sc_go; want_unmerged 7; want_out "needs-approval"; want_rc0; sc_end; }

  # $1=場所 $2=準備 $3=照合の語 $4・$5=失敗させる回（最初から最後）
  match_fails() {
    sc "照合の失敗: ${1}の grep が終了コード 2 なら、一致なしと見なさず失敗で終える" && {
      sc_pr 7; sc_pr 8; sc_labels labels-8 "agent-review:pending"; "$2"; grep_fails "$3" "$4" "$5"
      sc_go; want_unmerged 7; want_failed; want_error_for 7; want_out "--- PR #8 ---"; sc_end; }
  }
  held_first() { sc_labels labels-7 "agent-review:passed needs-approval"; sc_labels labels-7.v2 "agent-review:passed"; }
  held_later() { sc_labels labels-7.v2 "agent-review:passed needs-approval"; }
  marked() { # $1=足すラベル $2=変更ファイル
    sc_labels labels-7 "agent-review:passed human-merge parent-merge-approved $1"; sc_files "compare-$H7" "$2"
    sc_comments comments-7 "$(sc_passed "$H7"),$(sc_mark "$H7")"
  }
  marked_held() { marked needs-approval ".claude/settings.json"; }
  marked_condition() { marked "" ".claude/settings.json .github/workflows/ci.yml"; }
  CONDITION=$(extract_block "$WF" "merge-condition-paths" | sed -n "s/^ *MERGE_CONDITION='\(.*\)'\$/\1/p")
  match_fails "最初の見送りラベル" held_first needs-approval 1 1
  match_fails "マージ直前の見送りラベル" held_later needs-approval 2 2
  match_fails "親の判断の中の見送りラベル" marked_held needs-approval 1 1
  match_fails "親の判断の中のマージ条件" marked_condition "$CONDITION" 2 3

  # 個別に扱っていないコマンドの失敗。扱いの漏れがあると、後ろの行へ進んでマージに届く
  sc "失敗の切り離し: 個別に扱っていないコマンドが失敗したら後ろの行へ進まない" && {
    sc_pr 7; sc_pr 8
    awk '{ print } /# >>> pre-merge-recheck/ { print "[ \"$N\" != 7 ] || false" }' "$TMPD/am.sh" > "$SC/am.sh"
    keep="$TMPD/am.sh"; cp "$keep" "$SC/am.keep"; cp "$SC/am.sh" "$keep"
    sc_go; cp "$SC/am.keep" "$keep"
    want_unmerged 7; want_merged 8; want_failed; want_error_for 7; sc_end; }

  # マージ前の失敗とは分けて見る: マージは済んでいるので、済んだことがログから分かること
  sc "失敗の切り離し: マージしたあとの報告コメントの失敗は、マージ済みとして知らせる" && {
    sc_pr 7; sc_pr 8; echo "1 999" > "$SC/fail-comment-7"
    sc_go; want_merged 7 8; want_failed; want_error_for 7; want_out "PR #7 はマージ済み"; sc_end; }

  # --- 聖域と実差分 ---
  sc "実差分: main から取り込んだ聖域のファイルが pulls の一覧にだけあるなら human-merge を付けない" && {
    sc_pr 7; printf '[{"filename":".claude/settings.json"},{"filename":"src/app.js"}]' > "$SC/files-7.json"
    sc_go; want_merged 7; want_no_write "label 7"; want_rc0; sc_end; }

  sc "実差分: 聖域に触れる PR には human-merge を付けて見送る" && {
    sc_pr 7; touch_sacred; sc_go; want_unmerged 7; want_write "label 7  labels[]=human-merge"; want_write "comment 7"; want_rc0; sc_end; }

  sc "実差分: 聖域のファイルを別名に移す PR も見送る" && {
    sc_pr 7; printf '{"files":[{"filename":"docs/x.md","previous_filename":".claude/settings.json"}]}' > "$SC/compare-$H7.json"
    sc_go; want_unmerged 7; want_write "label 7  labels[]=human-merge"; sc_end; }

  PARENT_LABELS="agent-review:passed human-merge parent-merge-approved"
  with_mark() { sc_comments comments-7 "$(sc_passed "$H7"),$(sc_mark "$H7")"; }
  sc "実差分: 通常の聖域だけなら、有効な親の印でマージする" && {
    sc_pr 7 "$PARENT_LABELS"; with_mark; touch_sacred; sc_go; want_merged 7; want_rc0; sc_end; }

  sc "実差分: 親の印があっても CI が未完了ならマージしない" && {
    sc_pr 7 "$PARENT_LABELS"; with_mark; touch_sacred
    sc_runs "runs-$H7" auto "$(sc_required_runs 100 success "$T1" 1),$(sc_run_json 200 "shard 2/4" queued "" "$T2" 2)"
    sc_go; want_unmerged 7; want_out "shard 2/4"; sc_end; }

  sc "実差分: マージ条件そのものに触れるなら、親の印があってもマージしない" && {
    sc_pr 7 "$PARENT_LABELS"; with_mark; sc_files "compare-$H7" ".claude/settings.json .github/workflows/ci.yml"
    sc_go; want_unmerged 7; want_rc0; sc_end; }

  sc "実差分: マージ条件そのものに触れ、human-merge が無ければ付ける" && {
    sc_pr 7 "agent-review:passed parent-merge-approved needs-approval"; with_mark; sc_files "compare-$H7" ".github/workflows/ci.yml"
    sc_go; want_unmerged 7; want_write "label 7  labels[]=human-merge"; sc_end; }

  sc "実差分: マージ条件のパスが長い一覧の先頭にあっても見落とさない" && {
    sc_pr 7 "$PARENT_LABELS"; with_mark
    awk 'BEGIN { p = sprintf("%240s", ""); gsub(/ /, "d", p)
      printf "{\"files\":[{\"filename\":\".github/workflows/ci.yml\"}"
      for (i = 0; i < 298; i++) printf ",{\"filename\":\"src/%s%d.js\",\"previous_filename\":\"old/%s%d.js\"}", p, i, p, i
      printf "]}" }' > "$SC/compare-$H7.json"
    sc_go; want_unmerged 7; want_no_write "merge 7"; want_rc0; sc_end; }

  unknown_diff_holds() { # $1=名前 $2=compare の JSON（空なら取得の失敗）
    sc "実差分: ${1}ら、human-merge と理由のコメントを付けて見送る" && {
      sc_pr 7; if [ -n "$2" ]; then printf '%s' "$2" > "$SC/compare-$H7.json"; else echo "1 3" > "$SC/fail-compare-$H7"; fi
      sc_go; want_unmerged 7; want_rc0
      [ "$(tr '\n' ',' < "$SC/writes")" = "label 7  labels[]=human-merge,comment 7," ] || SC_MISS="$SC_MISS 書き込みの順: $(tr '\n' ',' < "$SC/writes");"
      [ "$(head -1 "$SC/posted-7")" = "$UNKNOWN_LINE" ] || SC_MISS="$SC_MISS コメントの 1 行目が違う;"
      sc_end; }
    sc "実差分: ${1}ら、親の印があっても見送り、ラベルもコメントも足さない" && {
      sc_pr 7 "$PARENT_LABELS"; with_mark
      if [ -n "$2" ]; then printf '%s' "$2" > "$SC/compare-$H7.json"; else echo "1 3" > "$SC/fail-compare-$H7"; fi
      sc_go; want_unmerged 7; want_rc0; [ ! -e "$SC/writes" ] || SC_MISS="$SC_MISS 書き込みがある;"; sc_end; }
  }
  unknown_diff_holds "compare が 3 回続けて失敗した" ""
  unknown_diff_holds "compare に files が無かった" '{"status":"ahead"}'
  awk 'BEGIN { printf "{\"files\":["; for (i = 0; i < 300; i++) printf "%s{\"filename\":\"src/%d.js\"}", (i ? "," : ""), i; printf "]}" }' > "$TMPD/files300.json"
  unknown_diff_holds "compare の files が 300 件あった" "$(cat "$TMPD/files300.json")"

  sc "実差分: compare が 2 回失敗しても 3 回目で取れれば進む" && {
    sc_pr 7; echo "1 2" > "$SC/fail-compare-$H7"; sc_go; want_merged 7; want_rc0; sc_end; }

  # --- 実差分を取れずに付けた human-merge を外す ---
  sc "取り外し: 実差分を取れずにロボットが付けた human-merge を外してマージする" && {
    sc_pr 7; robot_hold; sc_go; want_write "unlabel 7 human-merge"; want_merged 7; want_rc0; sc_end; }

  sc "取り外し: ほかの見送りラベルは外さず見送る" && {
    sc_pr 7; robot_hold; sc_labels labels-7 "agent-review:passed human-merge needs-approval"; sc_labels labels-7.v2 "agent-review:passed needs-approval"
    sc_go; want_write "unlabel 7 human-merge"; want_unmerged 7; want_out "needs-approval"; want_rc0; sc_end; }

  # $1=名前 $2=ラベルの履歴 $3=足すコメント
  hold_stays() {
    sc "取り外し: ${1}は外さず見送る" && {
      sc_pr 7; robot_hold; printf '[%s]' "$2" > "$SC/events-7.json"
      sc_comments comments-7 "$(sc_passed "$H7")${3:+,$3}"
      sc_go; want_no_write "unlabel"; want_unmerged 7; want_out "human-merge"; want_rc0; sc_end; }
  }
  BOT='github-actions[bot]'
  BOT_NOTE=$(sc_comment "$BOT" "$T2" "$UNKNOWN_DIFF")
  hold_stays "人が付けた human-merge" "$(hm_event owner "$T1")" "$BOT_NOTE"
  hold_stays "ロボットのあと人が付け直した human-merge" "$(hm_event "$BOT" "$T1"),$(hm_event owner "$T2")" "$BOT_NOTE"
  hold_stays "revert PR の作成時に付いた human-merge" "$(hm_event "$BOT" "$T1")" ""
  hold_stays "聖域接触の理由で付いた human-merge" "$(hm_event "$BOT" "$T1")" "$(sc_comment "$BOT" "$T2" "🔒 **auto-merge 対象外（聖域パス接触）**: 理由")"
  hold_stays "付ける前のコメントしか無い human-merge" "$(hm_event "$BOT" "$T3")" "$BOT_NOTE"
  hold_stays "同じ文面を人が書いただけの human-merge" "$(hm_event "$BOT" "$T1")" "$(sc_comment owner "$T2" "$UNKNOWN_DIFF")"

  sc "取り外し: ラベルの履歴を取れなければ外さず見送る" && {
    sc_pr 7; robot_hold; echo "1 999 partial" > "$SC/fail-events-7"
    sc_go; want_no_write "unlabel"; want_unmerged 7; sc_end; }

  sc "取り外し: 理由のコメントを取れなければ外さず見送る" && {
    sc_pr 7; robot_hold; echo "1 999 partial" > "$SC/fail-comments-7"
    sc_go; want_no_write "unlabel"; want_unmerged 7; sc_end; }

  sc "取り外し: 実差分が聖域に触れていれば外さない" && {
    sc_pr 7; robot_hold; touch_sacred; sc_go; want_no_write "unlabel"; want_unmerged 7; want_rc0; sc_end; }

  # --- dry_run ---
  dry_writes_nothing() { # $1=名前 $2=準備 $3=ログに出る文
    sc "dry_run: ${1}でも PR に何も書かず、することをログに出す" && {
      sc_pr 7; "$2"; sc_go workflow_dispatch "" "" true
      [ ! -e "$SC/writes" ] || SC_MISS="$SC_MISS 書き込みがある: $(tr '\n' ',' < "$SC/writes");"
      [ ! -e "$SC/repo-labels" ] || SC_MISS="$SC_MISS リポジトリのラベルを作っている;"
      want_unmerged 7; want_out "$3"; want_rc0; sc_end; }
  }
  no_diff() { printf '{}' > "$SC/compare-$H7.json"; }
  sc "dry_run でない実行は、human-merge と親の判断の印のラベルをリポジトリに用意する" && {
    sc_pr 7; sc_go
    [ "$(tr '\n' ',' < "$SC/repo-labels")" = "create human-merge,create parent-merge-approved," ] || SC_MISS=" ラベルの作成が違う;"
    sc_end; }
  dry_writes_nothing "全条件を満たす PR" : "全条件を満たしています"
  dry_writes_nothing "聖域接触" touch_sacred "[dry-run] 聖域接触"
  dry_writes_nothing "実差分の取得失敗" no_diff "[dry-run] 差分を確かめられない"
  dry_writes_nothing "human-merge を外す条件" robot_hold "[dry-run] human-merge を外す"
  dry_writes_nothing "human-merge を外す条件（残りの判定）" robot_hold "全条件を満たしています"

  if [ "$SC_COUNT" -eq 0 ] && [ -n "${AUTOMERGE_TEST_ONLY:-}" ]; then
    ng "AUTOMERGE_TEST_ONLY=$AUTOMERGE_TEST_ONLY に合う場面が無い"
  fi
fi
# <<< behavior-tests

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

# 現行のインデントと裸のキーで、必須チェックの識別・依存・判定に必要な階層を読む。
# 読めない構造や対象キーの重複は行番号を付けて後段へ渡す。判定に使わない値の中身は読まない。
# step-error は結果判定を要求するジョブ、required-error は必須ジョブに対して照合する。
awk '
  function diagnostic(kind, message) {
    print kind "\t" id "\t" "ci.yml:" NR ": " (id != "" ? "ジョブ " id " の " : "") message
  }
  # 現行のマッピングキーを読む。値との区切りには空白か行末が必要。
  function key(line) {
    if (!match(line, /^[A-Za-z_][A-Za-z0-9_-]*:([ \t]|$)/)) return ""
    return substr(line, 1, index(line, ":") - 1)
  }
  # ステップの env と run を組で読む。任意のシェルや GitHub 式は解釈しない。
  function finish_step() {
    if (!guard_disabled && env_line && run_body == guard_body) print "guard\t" id
    step = env_line = in_run = in_env = guard_disabled = env_seen = 0
    for (k in step_keys) delete step_keys[k]
    run_body = ""
  }
  function finish_job() {
    finish_step()
    for (k in job_keys) delete job_keys[k]
    id = ""
    in_steps = in_name = 0
  }
  function step_field(line, field) {
    in_run = in_env = 0
    field = key(line)
    if (field == "") {
      diagnostic("step-error", "ステップのキーを読めない")
      guard_disabled = 1
    } else if (field ~ /^(if|continue-on-error|env|run)$/ && step_keys[field]++) {
      diagnostic("step-error", "ステップの " field ": が重複している")
      guard_disabled = 1
    } else if (field == "if" || field == "continue-on-error") {
      guard_disabled = 1
    } else if (field == "env") {
      in_env = line ~ /^env:[ \t]*$/
    } else if (field == "run") {
      in_run = line == "run: |"
    }
  }
  BEGIN {
    guard_body = "          if [ -z \"$NEEDS_RESULTS\" ]; then\n" \
                 "            exit 1\n          fi\n" \
                 "          for r in $NEEDS_RESULTS; do\n" \
                 "            if [ \"$r\" != \"success\" ]; then\n" \
                 "              exit 1\n            fi\n          done\n"
  }
  /^[[:space:]]*#/ { next }
  /^[^ \t]/ {
    finish_job()
    j = 0
    field = key($0)
    if (field == "") diagnostic("error", "トップレベルのキーを読めない")
    if (field == "jobs") {
      if (jobs_seen++) diagnostic("error", "jobs: が重複している")
      j = $0 ~ /^jobs:[ \t]*$/
      if (!j) diagnostic("error", "jobs: のブロックを読めない")
    }
    next
  }
  !j { next }
  /^  [^ \t]/ {
    finish_job()
    if ($0 !~ /^  [A-Za-z_][A-Za-z0-9_-]*:[ \t]*$/) {
      diagnostic("error", "jobs: 直下にジョブ ID として読めないキーがある")
      next
    }
    id = key(substr($0, 3))
    if (job_ids[id]++) diagnostic("error", "ジョブ ID が重複している")
    print "job\t" id "\t" NR
    next
  }
  id == "" { next }
  /^    [^ \t]/ {
    finish_step()
    in_steps = in_name = 0
    field = key(substr($0, 5))
    if (field == "") {
      diagnostic("error", "ジョブ直下のキーを読めない")
      next
    }
    if (field ~ /^(name|needs|if|continue-on-error|steps)$/ && job_keys[field]++) {
      diagnostic(field == "steps" || field == "continue-on-error" || field == "if" ? "required-error" : "error",
                 field ": が重複している")
    }
    if (field == "steps") {
      in_steps = $0 ~ /^    steps:[ \t]*$/
      if (!in_steps) diagnostic("required-error", "steps: のブロックを読めない")
    }
    if (field == "if") {
      print "if\t" id
      if ($0 !~ /^    if:[ \t]+always\(\)[ \t]*$/) print "if-not-always\t" id
    }
    if (field == "continue-on-error") diagnostic("required-error", "continue-on-error: がある（ジョブの失敗を伝える）")
    if (field == "name") {
      in_name = 1
      v = $0; sub(/^    name:[ \t]*/, "", v); sub(/[ \t]+$/, "", v)
      if (v !~ /^[A-Za-z0-9_]/ || v ~ /[\t#]/) diagnostic("error", "name: の名前を読めない")
      else print "name\t" id "\t" v
    }
    if (field != "needs") next
    v = $0; sub(/^    needs:[ \t]*/, "", v); sub(/[ \t]+$/, "", v)
    if (v ~ /^[A-Za-z_][A-Za-z0-9_-]*$/) {
      print "needs\t" id "\t" v
    } else if (v ~ /^\[[ \t]*[A-Za-z_][A-Za-z0-9_-]*([ \t]*,[ \t]*[A-Za-z_][A-Za-z0-9_-]*)*[ \t]*\]$/) {
      sub(/^\[/, "", v); sub(/\]$/, "", v); gsub(/[ \t]/, "", v)
      n = split(v, a, ",")
      for (i = 1; i <= n; i++) print "needs\t" id "\t" a[i]
    } else {
      diagnostic("error", "needs: を読めない（needs: a か needs: [a, b] の 1 行の形で書く）")
    }
    next
  }
  in_name && /^     +[^ \t]/ { diagnostic("error", "name: の続きの行を読めない"); next }
  !in_steps { next }
  /^      [^ \t]/ {
    finish_step()
    if ($0 !~ /^      - /) {
      diagnostic("step-error", "steps: 直下のステップを読めない")
      next
    }
    step = 1
    step_field(substr($0, 9))
    next
  }
  step && /^        [^ \t]/ { step_field(substr($0, 9)); next }
  in_env && /^          [^ \t]/ {
    field = key(substr($0, 11))
    if (field == "" || (field == "NEEDS_RESULTS" && env_seen++)) {
      diagnostic("step-error", "env: のキーを読めないか NEEDS_RESULTS: が重複している")
      guard_disabled = 1
    }
    if (field == "NEEDS_RESULTS") env_line = $0 == "          NEEDS_RESULTS: ${{ join(needs.*.result, \047 \047) }}"
    next
  }
  in_run && /^          / {
    # 診断の echo は判定に含めない。制御と exit は実際の行を読む。
    if ($0 !~ /^ +echo "[^"\\]*"$/) run_body = run_body $0 "\n"
  }
  END { finish_step() }
' "$CI" > "$TMPD/ci-jobs.txt"

if [ ! -s "$TMPD/required.txt" ]; then
  ng "REQUIRED_CHECKS を auto-merge.yml から抽出できない（# >>> required-checks マーカーを確認）"
else
  # 満たしていない条件を 1 行 1 件で出す（空なら全条件を満たしている）
  awk -F '\t' -v req="$TMPD/required.txt" '
    FILENAME == req { if ($0 != "") { R[$0] = 1; rorder[++nr] = $0 }; next }
    $1 == "job" { ids[++nj] = $2; job_line[$2] = $3; next }
    $1 == "name" { if (!($2 in name)) name[$2] = $3; next }
    $1 == "needs" { needs[$2 "\t" $3] = has_needs[$2] = 1; next }
    $1 == "if" { conditional[$2] = 1; next }
    $1 == "if-not-always" { not_always[$2] = 1; next }
    $1 == "guard" { guard[$2] = 1; next }
    $1 == "error" { print $3; next }
    $1 == "required-error" || $1 == "step-error" { kind[++nd] = $1; job[nd] = $2; message[nd] = $3; next }
    END {
      if (!nj) print "ci.yml からジョブを抽出できない（jobs: 直下のインデント 2 のキーをジョブ ID として読む）"
      for (i = 1; i <= nj; i++) {
        id = ids[i]
        if (!(id in name)) {
          print "ci.yml:" job_line[id] ": ジョブ " id " に name: が無い（必須チェックかどうかを判定できない）"
        } else if (name[id] in R) {
          cnt[name[id]]++
          reqjob[id] = 1
          if (has_needs[id] && conditional[id] && !guard[id]) {
            print "ci.yml:" job_line[id] ": 必須ジョブ " id " に needs.*.result の全結果判定が無い（判定ステップに if: や continue-on-error: を付けず、空か success 以外なら失敗にする）"
          }
          if (has_needs[id] && not_always[id]) {
            print "ci.yml:" job_line[id] ": 必須ジョブ " id " の if: は if: always() と書く（ほかの条件では依存の失敗でジョブごと飛ばされ、必須チェックを満たした扱いになる）"
          }
        }
      }
      for (i = 1; i <= nd; i++) {
        id = job[i]
        if (reqjob[id] && (kind[i] == "required-error" || (has_needs[id] && conditional[id]))) print message[i]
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
