#!/bin/sh
# ─────────────────────────────────────────────────────────────
# sync.sh — harness の配線と、登録済み Codex Git marketplace/cache の更新
#
# なぜ存在するか（flatmate#362）:
#   rules/ と output-styles/ はプラグインではないため、plugin install/update の
#   配布機構に乗らない。従来の配布は「clone を手で pull ＋ ~/.claude/rules/ へ
#   手で symlink」の手作業2点セットで、実行されなかった PC には正本が一切届かず、
#   古びても誰も気づかなかった（2026-08-17 実測: Air は rules/ ディレクトリ誕生前の
#   clone のまま約30 PR 遅れ、~/.claude/rules 自体が存在しなかった）。
#   本スクリプトはその2点セットを冪等な1コマンドにする。定期実行は
#   利用者の環境が担い（cron など）、鮮度のPC横断可視化も利用者の環境の見張りに任せる。
#
# 使い方:
#   scripts/sync.sh            # git pull（ff-only）→ Codex 更新 → symlink 張り直し
#   scripts/sync.sh --no-pull  # clone の pull を省略。Codex 更新は行う（ネットワークを使いうる）
#   scripts/sync.sh --codex    # 上に加え、共通指示を Codex ホームの AGENTS.md へ配り config.toml の容量値を更新
#   scripts/sync.sh --codex --account-home NAME=PATH   # 配布先を足す（反復可。PATH は実在する絶対パス）
#   scripts/sync.sh --codex --account-home-file PATH   # 配布先を平坦な JSON で渡す（PATH が空でなければ --account-home と併用不可。空文字はファイル指定なし扱い）
#   引数の誤り（--codex なしの --account-home* を含む）と、--codex の事前検査（登録先・各ホームの
#   AGENTS/config/override の検査）の失敗では、pull も Codex 更新も配線もせず非0で終わる。
#   詳細と復旧: docs/codex-shared-instructions.md（自動の退避は無い）
#
# 挙動:
#   - pull は ff-only。tracked ファイルが dirty ならスキップする（作業を壊さない。
#     定期実行の repo-sync と同じ思想）。pull 失敗・dirty スキップでも symlink 配線は続行
#   - rules/*.md → ~/.claude/rules/claude-harness/（出どころごとのサブディレクトリ。#1130）、
#     output-styles/*.md → ~/.claude/output-styles/ に symlink。旧位置（~/.claude/rules/ 直下）の
#     この harness を指す symlink は、新位置に張ったあとで消す
#   - overlay（この harness に重ねる別の harness）: 利用者が許可ファイル ~/.claude/harness-overlays
#     （1 行に 1 つ、~/.claude/plugins/marketplaces/ 直下のディレクトリ名。空行と # 行は無視）に
#     書いた marketplace だけ。許可に無いものは .harness-overlay があっても張らず pull もしない。
#     許可した marketplace の直下の .harness-overlay の 1 行目がサブディレクトリ名（[a-z0-9][a-z0-9-]*）。
#     その rules/*.md は ~/.claude/rules/claude-harness/<名前>/ に、output-styles/*.md は
#     ~/.claude/output-styles/ 直下（同名は公開側優先で、重なる側を警告）に symlink する。
#     許可したのにディレクトリ・印が無い、名前が不正・重複、同名の実ファイルとぶつかる overlay は警告して飛ばす。
#     許可ファイルが無い（または空行とコメントだけ）なら何も出さない
#   - 同名の「実ファイル」が既にある場合: 内容が同一なら symlink に置き換え（正本の一本化）、
#     異なるなら触らず警告して非0（ローカル版を勝手に潰さない）
#   - 壊れた symlink のうち、行き先がこの harness か ~/.claude/plugins/marketplaces/ の下のものは
#     削除する（rename/削除されたファイルや外した overlay の掃除。ローカル実ファイルと
#     他所を指す symlink には触らない）
#   - 許可ファイルから外した overlay の symlink（行き先が、今回張られた overlay でもこの harness
#     でもない marketplace の下のもの）は、リンク先が残っていても消す。許可ファイルが無くても同じ。
#     何も出さず終了コードにも影響しない
#   - Output Style の有効化（settings の outputStyle）は書き換えない。ファイルを届けるまでが
#     本スクリプトの仕事で、どのスタイルを使うかは PC ごとの主の設定に残す
#   - Codex CLI があれば、実行元 manifest と同名の登録済み Git marketplace だけを upgrade する。
#     snapshot・導入済み cache・移行 command skill の再生成は CLI に任せ、登録元/ref/有効無効は保持する。
#     CLI 不在・対象なし/local 登録のみは省略。jq 不在・JSON 不正・更新失敗は警告し配線を続ける
#     list / upgrade の待ち前と結果確定時に stderr へ通知する（非端末でも表示）。
#     配線は Codex 更新後。手動実行を止めるには Ctrl-C。
#   - テスト用に HOME / CODEX_HOME / CLAUDE_CONFIG_DIR で実ホームから隔離可能
#   - 置き場が marketplaces/<名前>（CLAUDE_DIR か ~/.claude の下）でも固定版の複製でもないときは、
#     HARNESS_SYNC_ALLOW_OUTSIDE=1 が無ければ何もせず非0で終わる
#
# 終了コード: 0=同期完了 / 非0=引数の誤り・事前検査の失敗（何もしない）、
#   または pull・Codex 更新・共通指示の書込みの失敗、実ファイル衝突など（配線は可能な範囲で完了）
# ─────────────────────────────────────────────────────────────
set -u

HARNESS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
MP_DIR="$CLAUDE_DIR/plugins/marketplaces"
PUB_DST="$CLAUDE_DIR/rules/claude-harness"
rc=0

# Parse in a function to retain the original argv for the Codex helper.
NO_PULL=0
CODEX=0
ACCOUNT_HOME_GIVEN=0
parse_options() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --no-pull) NO_PULL=1 ;;
      --codex) CODEX=1 ;;
      --account-home|--account-home-file)
        ACCOUNT_HOME_GIVEN=1
        [ "$#" -ge 2 ] || { echo "[harness-sync] $1 requires a value" >&2; return 1; }
        shift ;;
      *) echo "[harness-sync] unknown option: $1" >&2; return 1 ;;
    esac
    shift
  done
  if [ "$ACCOUNT_HOME_GIVEN" = 1 ] && [ "$CODEX" != 1 ]; then
    echo "[harness-sync] --account-home/--account-home-file require --codex for shared instruction distribution" >&2
    return 1
  fi
}
parse_options "$@" || exit 1

# この sync.sh がインストール先にあるかを確かめる。作業ツリーや開発用 clone のものが誤って走ると、
# ~/.claude の配線がマージ前の中身を向くため（#2312）。正規の置き場は、下の 3 つの直下だけ。
# 直下に限るのは、marketplace の clone の中に切った作業ツリーを通さないため。
physical_dir() { (CDPATH='' cd "$1" 2>/dev/null && pwd -P); } # CDPATH があると cd の出力が混ざる
installed_location() {
  here="$(physical_dir "$HARNESS_DIR")" || return 1
  parent="$(dirname "$here")"
  for root in "$MP_DIR" "$HOME/.claude/plugins/marketplaces" "$HOME/.claude/flatmate-harness/pinned"; do
    real="$(physical_dir "$root")" || continue
    [ "$parent" = "$real" ] && return 0
  done
  return 1
}
if [ "${HARNESS_SYNC_ALLOW_OUTSIDE:-}" != 1 ] && ! installed_location; then
  {
    echo "[harness-sync] インストール先でない場所の sync.sh なので、何もせず終わります: $HARNESS_DIR"
    echo "[harness-sync] 配線するなら ${MP_DIR}/<marketplace 名>/scripts/sync.sh を実行してください"
    if [ "$MP_DIR" != "$HOME/.claude/plugins/marketplaces" ]; then
      echo "[harness-sync] そこに無ければ ${HOME}/.claude/plugins/marketplaces/<marketplace 名>/scripts/sync.sh です"
    fi
    echo "[harness-sync] ここの中身を配線すると分かって実行するときは HARNESS_SYNC_ALLOW_OUTSIDE=1 を付けます（手順: docs/worktree-recovery.md）"
  } >&2
  exit 1
fi
if [ "$CODEX" = 1 ]; then
  python3 -B "$HARNESS_DIR/scripts/codex-shared-instructions.py" validate-sync "$@" || exit 1
fi

# dirty 判定は「追跡ファイルの変更のみ」（--untracked-files=no。repo-sync.sh と同じ理由:
# marketplace dir には untracked の実行時ファイルが常駐しうるため、untracked を dirty 扱いすると
# pull が恒久スキップされる）。untracked が pull で上書きされる心配は不要 — merge/checkout は
# 未追跡（非 ignored）ファイルを上書きせず "Aborting" で止まる（2026-08-17 実測済み）。
# git コマンド自体の失敗（clone 破損等）は dirty と区別して非0で知らせる。
pull_repo() {
  if dirty="$(git -C "$1" status --porcelain --untracked-files=no 2>/dev/null)"; then
    if [ -n "$dirty" ]; then
      echo "[harness-sync] tracked ファイルが dirty のため pull をスキップしました（作業保護。symlink 配線は続行）: $1" >&2
    elif ! git -C "$1" pull --ff-only >/dev/null; then
      echo "[harness-sync] pull（ff-only）に失敗しました。clone が origin と分岐しているかネットワーク断です（symlink 配線は続行）: $1" >&2
      rc=1
    fi
  else
    echo "[harness-sync] git 状態を取得できません（clone 破損の可能性）。pull をスキップします（symlink 配線は続行）: $1" >&2
    rc=1
  fi
}

if [ "$NO_PULL" != 1 ]; then
  pull_repo "$HARNESS_DIR"
fi

# Codex の別 snapshot は呼出元の pull 状態に依らず更新する。
# CLI の選択と変換規則を使い、手動コピーや plugin add による設定変更は行わない。
sync_codex() {
  command -v codex >/dev/null 2>&1 || return 0
  if ! command -v jq >/dev/null 2>&1; then
    echo "[harness-sync] Codex 更新には jq が必要です（配線は続行）" >&2
    return 1
  fi
  if ! codex_name="$(jq -er '.name | select(type == "string" and length > 0)' \
    "$HARNESS_DIR/.claude-plugin/marketplace.json" 2>/dev/null)"; then
    echo "[harness-sync] Codex marketplace 名を manifest から取得できません（配線は続行）" >&2
    return 1
  fi
  echo "[harness-sync] Codex marketplace の更新対象を確認中です（配線はこのあと。止めるには Ctrl-C）" >&2
  if ! codex_list="$(codex plugin marketplace list --json)"; then
    echo "[harness-sync] Codex marketplace list に失敗しました（配線は続行）" >&2
    return 1
  fi
  if ! printf '%s\n' "$codex_list" | jq -e --arg name "$codex_name" '
    type == "object" and (.marketplaces | type == "array") and
    all(.marketplaces[];
      (.name | type == "string" and length > 0) and
      (if .name == $name then
        (.marketplaceSource.sourceType | type == "string" and length > 0)
       else true end))
    ' >/dev/null 2>&1; then
    echo "[harness-sync] Codex marketplace list の JSON 形式が不正です（配線は続行）" >&2
    return 1
  fi
  if ! printf '%s\n' "$codex_list" | jq -e --arg name "$codex_name" '
    any(.marketplaces[] | select(.name == $name); .marketplaceSource.sourceType == "git")
    ' >/dev/null; then
    echo "[harness-sync] Codex marketplace の確認が完了しました（更新対象なし。配線へ進みます）" >&2
    return 0
  fi
  echo "[harness-sync] Codex marketplace を更新中です: ${codex_name}（配線はこのあと。止めるには Ctrl-C）" >&2
  if ! codex_upgrade="$(codex plugin marketplace upgrade "$codex_name" --json)"; then
    echo "[harness-sync] Codex marketplace upgrade に失敗しました: ${codex_name}（配線は続行）" >&2
    return 1
  fi
  if ! printf '%s\n' "$codex_upgrade" | jq -e '
    type == "object" and (.errors | type == "array" and length == 0)
    ' >/dev/null 2>&1; then
    echo "[harness-sync] Codex marketplace upgrade の JSON が不正か errors が非空です: ${codex_name}（配線は続行）" >&2
    return 1
  fi
  echo "[harness-sync] Codex marketplace の更新が完了しました: ${codex_name}（配線へ進みます）" >&2
}
sync_codex || rc=1

# 行き先がこの harness か marketplace の下の壊れた symlink を消す。$1=ディレクトリ
# 消したら PRUNED=1。overlay を外すと印のファイルも消えるので、所有元は行き先の文字列で決める
prune_dangling() {
  PRUNED=0
  for l in "$1"/*.md; do
    [ -L "$l" ] || continue
    [ -e "$l" ] && continue
    case "$(readlink "$l")" in
      "$HARNESS_DIR"/*|"$MP_DIR"/*) rm -f "$l" && PRUNED=1 || rc=1 ;;
    esac
  done
}

# 許可から外した overlay の symlink を、リンク先が存在していても消す。$1=ディレクトリ
# 行き先が marketplace の下で、その marketplace が今回張られた overlay（KEEP）でも
# この harness 自身でもないものが対象。marketplace の外を指す symlink と実ファイルには触らない。
# 消したら PRUNED=1。何も出力せず、終了コードにも影響させない（意図した取り消しのため）
prune_revoked() {
  PRUNED=0
  for l in "$1"/*.md; do
    [ -L "$l" ] || continue
    cur="$(readlink "$l")"
    case "$cur" in
      "$MP_DIR"/*/*) ;;
      *) continue ;;
    esac
    rest="${cur#"$MP_DIR"/}"
    mpname="${rest%%/*}"
    case "$KEEP" in *" $mpname "*) continue ;; esac
    [ "$mpname" = "$(basename "$HARNESS_DIR")" ] && continue
    rm -f "$l" && PRUNED=1 || rc=1
  done
}

link_dir() {
  # $1=正本ディレクトリ $2=配線先ディレクトリ $3=この正本の根（旧パスの張り替え対象）
  # $4=1 のとき、行き先が marketplace の下（別の harness）の symlink も張り替える（公開側の優先）
  src="$1"; dst="$2"; own="$3"; displace="${4:-0}"
  [ -d "$src" ] || return 0
  if ! mkdir -p "$dst" 2>/dev/null; then
    echo "[harness-sync] 配線先を作成できません: $dst" >&2
    rc=1
    return 0
  fi

  for f in "$src"/*.md; do
    [ -f "$f" ] || continue
    base="$(basename "$f")"
    [ "$base" = "README.md" ] && continue
    t="$dst/$base"
    if [ -L "$t" ]; then
      cur="$(readlink "$t")"
      if [ "$cur" != "$f" ]; then
        replace=0
        case "$cur" in
          "$own"/*) replace=1 ;;
          "$MP_DIR"/*) [ "$displace" = 1 ] && replace=1 ;;
        esac
        if [ "$replace" = 1 ]; then
          ln -sfn "$f" "$t" || { echo "[harness-sync] symlink を更新できません: $t" >&2; rc=1; }
        else
          # harness と無関係な symlink には触らない（README の約束）。重なる側の同名もここ
          echo "[harness-sync] $t は ${cur} を指す別の symlink のため触りません（同名の重なりか手動の symlink。手動で統合してください）" >&2
          rc=1
        fi
      fi
    elif [ -e "$t" ]; then
      if cmp -s "$f" "$t"; then
        # 内容同一の実ファイルは symlink 化する（コピー運用から正本一本化への移行）
        ln -sfn "$f" "$t" || { echo "[harness-sync] symlink 化に失敗しました: $t" >&2; rc=1; }
      else
        echo "[harness-sync] $t は harness と内容の異なる実ファイルのため触りません（手動で統合してください）" >&2
        rc=1
      fi
    else
      ln -s "$f" "$t" || { echo "[harness-sync] symlink を作成できません: $t" >&2; rc=1; }
    fi
  done
}

# 公開側（rules は出どころごとのサブディレクトリ、output style は直下）
link_dir "$HARNESS_DIR/rules" "$PUB_DST" "$HARNESS_DIR" 1
link_dir "$HARNESS_DIR/output-styles" "$CLAUDE_DIR/output-styles" "$HARNESS_DIR" 1

# 旧位置（rules 直下）の、この harness の rules を指す symlink を、新位置に張ったあとで消す。
# 新位置の同名 symlink が同じ行き先を指すと確かめられたものだけ消す（移行先を作れなかった・
# 実ファイルとぶつかったときは旧リンクを残し、それまで読めていたルールを読めなくしない）
for f in "$HARNESS_DIR"/rules/*.md; do
  [ -f "$f" ] || continue
  base="$(basename "$f")"
  t="$CLAUDE_DIR/rules/$base"
  n="$PUB_DST/$base"
  if [ -L "$t" ] && [ "$(readlink "$t")" = "$f" ] \
    && [ -L "$n" ] && [ "$(readlink "$n")" = "$f" ]; then
    rm -f "$t" || rc=1
  fi
done

# overlay を重ねる。重ねてよいのは利用者が許可ファイルに書いた marketplace だけ
# （入れただけの第三者の marketplace が .harness-overlay を置くだけで常時効く指示を張れないようにする）。
# 許可ファイルは CLAUDE_DIR の下に置く（端末・住人・Claude のセッションのどこから呼ばれても同じに読める）
ALLOW_FILE="$CLAUDE_DIR/harness-overlays"
seen=" "
KEEP=" "
if [ -f "$ALLOW_FILE" ]; then
  # 1 周目: 行を正規化・検証して、通った marketplace 名を集める
  allowed=""
  while IFS= read -r line || [ -n "$line" ]; do
    line="$(printf '%s' "$line" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    case "$line" in ""|"#"*) continue ;; esac
    case "$line" in
      */*|.*)
        echo "[harness-sync] 許可ファイルの行が不正のため飛ばします（ディレクトリ名に / を含まず . で始まらないこと）: $line" >&2
        rc=1
        continue ;;
    esac
    allowed="$allowed$line
"
  done < "$ALLOW_FILE"
  # 2 周目: marketplace 名の辞書順で重ねる（同名 overlay は辞書順で先のものを採り、許可ファイルの
  # 行順には依らない）。here-document で読み、rc・seen・KEEP をサブシェルに閉じ込めない
  allowed="$(printf '%s' "$allowed" | LC_ALL=C sort)"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    d="$MP_DIR/$line"
    if [ ! -d "$d" ]; then
      echo "[harness-sync] 許可した overlay のディレクトリがありません。飛ばします: $line" >&2
      rc=1
      continue
    fi
    if [ ! -f "$d/.harness-overlay" ]; then
      echo "[harness-sync] 許可した $line の直下に .harness-overlay がありません。飛ばします" >&2
      rc=1
      continue
    fi
    oname="$(head -n 1 "$d/.harness-overlay" 2>/dev/null | tr -d '\r')"
    if ! printf '%s\n' "$oname" | grep -Eq '^[a-z0-9][a-z0-9-]*$'; then
      echo "[harness-sync] overlay の名前が空か不正のため飛ばします（$d/.harness-overlay の 1 行目は [a-z0-9][a-z0-9-]*）" >&2
      rc=1
      continue
    fi
    case "$seen" in
      *" $oname "*)
        echo "[harness-sync] overlay の名前 $oname が重複しているため飛ばします: $d" >&2
        rc=1
        continue ;;
    esac
    seen="$seen$oname "
    if [ -e "$PUB_DST/$oname" ] && { [ -L "$PUB_DST/$oname" ] || [ ! -d "$PUB_DST/$oname" ]; }; then
      echo "[harness-sync] $PUB_DST/$oname が実ファイルか symlink のため overlay を飛ばします: $d" >&2
      rc=1
      continue
    fi
    if [ "$NO_PULL" != 1 ]; then
      pull_repo "$d"
    fi
    KEEP="$KEEP$line "
    link_dir "$d/rules" "$PUB_DST/$oname" "$d" 0
    link_dir "$d/output-styles" "$CLAUDE_DIR/output-styles" "$d" 0
  done <<ALLOWED
$allowed
ALLOWED
fi

# 掃除（外した overlay の壊れた symlink と、空になったサブディレクトリ）
prune_dangling "$CLAUDE_DIR/rules"
prune_dangling "$PUB_DST"
for sub in "$PUB_DST"/*/; do
  sub="${sub%/}"
  [ -d "$sub" ] && [ ! -L "$sub" ] || continue
  prune_dangling "$sub"
  [ "$PRUNED" = 1 ] && rmdir "$sub" 2>/dev/null
done
prune_dangling "$CLAUDE_DIR/output-styles"

# 許可の取り消しの掃除（許可ファイルが無くても行う。以前許可した overlay の跡を消す）
for sub in "$PUB_DST"/*/; do
  sub="${sub%/}"
  [ -d "$sub" ] && [ ! -L "$sub" ] || continue
  prune_revoked "$sub"
  [ "$PRUNED" = 1 ] && rmdir "$sub" 2>/dev/null
done
prune_revoked "$CLAUDE_DIR/output-styles"

if [ "$CODEX" = 1 ]; then
  python3 -B "$HARNESS_DIR/scripts/codex-shared-instructions.py" sync "$@" || rc=1
fi
exit "$rc"
