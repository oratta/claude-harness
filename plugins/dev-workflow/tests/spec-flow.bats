#!/usr/bin/env bats
#
# spec-flow.sh（issue #1977・#2000）— 記録先のコメントと目次の有無から、仕様化の流れ（scenario / openspec）とセットアップの要否を決める。
# spec: dev-workflow-scenario-flow「流れは記録先とリポジトリの状態から決める」「流れの決め方の守備範囲」

setup() {
  PLUGIN_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="${PLUGIN_DIR}/scripts/spec-flow.sh"
  ROOT="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$ROOT"
  export SPEC_FLOW_ROOT="$ROOT"
  export SPEC_FLOW_COMMENTS_FILE="$BATS_TEST_TMPDIR/comments.json"
}

# 引数はコメントの本文。gh api --paginate --slurp と同じ形（ページの配列）で書く。2 ページに分ける。
comments() {
  python3 - "$SPEC_FLOW_COMMENTS_FILE" "$@" <<'PY'
import json, sys
out, bodies = sys.argv[1], sys.argv[2:]
items = [{"body": b} for b in bodies]
pages = [items[:1], items[1:]] if items else [[]]
json.dump(pages, open(out, "w"), ensure_ascii=False)
PY
}

map() { mkdir -p "$ROOT/specs"; printf '# 地図\n' > "$ROOT/specs/index.md"; }

@test "spec-flow: script exists and is executable" {
  [ -x "$SCRIPT" ]
}

@test "spec-flow: an existing plain 'yes' decision keeps the openspec flow" {
  map
  comments $'仕様化判断: する\n理由: x' $'仕様化判断: する\n通し方: シナリオ'
  run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'FLOW=openspec'
  printf '%s\n' "$output" | grep -qx 'REASON=既存の判断'
}

@test "spec-flow: a repository without the index goes to the scenario flow after the setup" {
  comments 'ほかのコメント'
  run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'FLOW=scenario'
  printf '%s\n' "$output" | grep -qx 'SETUP=要る'
}

@test "spec-flow: a repository with the index needs no setup" {
  map
  comments 'ほかのコメント'
  run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'FLOW=scenario'
  printf '%s\n' "$output" | grep -qx 'SETUP=不要'
}

@test "spec-flow: an existing plain 'yes' decision keeps the openspec flow without the index" {
  comments $'仕様化判断: する\n理由: x'
  run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'FLOW=openspec'
  printf '%s\n' "$output" | grep -qx 'REASON=既存の判断'
  [ -z "$(printf '%s\n' "$output" | grep '^SETUP=' || true)" ]
}

# <根> <パス>...: git リポジトリにファイルを作って追跡に足す
track() {
  local root="$1"; shift
  local f
  for f in "$@"; do
    mkdir -p "$(dirname "$root/$f")"
    printf 'x %s\n' "$f" > "$root/$f"
    git -C "$root" add -- "$f"
  done
}

@test "spec-flow: openspec-only, hand-written-only and empty repositories give the same results" {
  comments 'ほかのコメント'
  for kind in openspec handwritten empty; do
    r="$BATS_TEST_TMPDIR/$kind"
    mkdir -p "$r"; git -C "$r" init -q
    case "$kind" in
      openspec) track "$r" openspec/specs/foo/spec.md src/a.py ;;
      handwritten) track "$r" specs/api.md src/a.py ;;
      empty) track "$r" README.md ;;
    esac
    SPEC_FLOW_ROOT="$r" run "$SCRIPT" owner/repo 1
    [ "$status" -eq 0 ]
    printf '%s\n' "$output" | grep -qx 'FLOW=scenario'
    printf '%s\n' "$output" | grep -qx 'SETUP=要る'
    run "$PLUGIN_DIR/scripts/spec-setup.sh" "$r"
    [ "$status" -eq 0 ]
    SPEC_FLOW_ROOT="$r" run "$SCRIPT" owner/repo 1
    [ "$status" -eq 0 ]
    printf '%s\n' "$output" | grep -qx 'FLOW=scenario'
    printf '%s\n' "$output" | grep -qx 'SETUP=不要'
    run bash "$PLUGIN_DIR/scripts/spec-sheets-lint.sh" "$r"
    [ "$status" -eq 0 ]
  done
}

@test "spec-flow: no decision and a map gives the scenario flow" {
  map
  comments 'ほかのコメント' $'仕様化判断: しない\n通し方: 軽い'
  run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'FLOW=scenario'
  printf '%s\n' "$output" | grep -qx 'REASON=判断なし'
}

@test "spec-flow: only scenario decisions give the scenario flow" {
  map
  comments $'仕様化判断: する\n通し方: シナリオ' '仕様シナリオ' $'仕様化判断: する\n理由: y\n通し方: シナリオ'
  run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'FLOW=scenario'
  printf '%s\n' "$output" | grep -qx 'REASON=シナリオの判断'
}

@test "spec-flow: the scenario line must match the whole line" {
  map
  comments $'仕様化判断: する\n通し方: シナリオ（仮）'
  run "$SCRIPT" owner/repo 1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'FLOW=openspec'
  printf '%s\n' "$output" | grep -qx 'REASON=既存の判断'
}

@test "spec-flow: missing arguments exit 1" {
  run "$SCRIPT" owner/repo
  [ "$status" -eq 1 ]
}

@test "spec-flow: unreadable comments exit 1" {
  printf 'not json' > "$SPEC_FLOW_COMMENTS_FILE"
  run "$SCRIPT" owner/repo 1
  [ "$status" -eq 1 ]
}

@test "spec-flow: the header comment states the scope in four points" {
  head -30 "$SCRIPT" > "$BATS_TEST_TMPDIR/head"
  grep -q '入力' "$BATS_TEST_TMPDIR/head"
  grep -q '拾いたい誤り' "$BATS_TEST_TMPDIR/head"
  grep -q '通ることを許す' "$BATS_TEST_TMPDIR/head"
  grep -q '塞ぎ切ることを完了条件にしない' "$BATS_TEST_TMPDIR/head"
}

@test "spec-flow: the header says FLOW is for W's next decision and the gate keys on the scenario line" {
  # しない＋軽い の記録先でも地図があれば FLOW=scenario になる（上の「no decision and a map」）。
  # それをゲートの確認の条件にしないことを、スクリプトの説明に書いておく
  grep -qF 'FLOW は W が仕様化判断を投稿する前に流れを決めるための値' "$SCRIPT"
  grep -qF 'ゲートの変えるテストの確認と合格判定は、FLOW ではなく最新の仕様化判断の「通し方: シナリオ」の行で決める' "$SCRIPT"
}
