#!/usr/bin/env bats
# plugin-eval-pass-count.bats — docs/plugin-evals.md に載せた「合格の回数を数えるコマンド」が、
# CONTRIBUTING.md と共通の決まりどおりに数えるかを、合成の --json 出力で確かめる（issue #2075）。
#
# 文の有無ではなく、docs に書かれたコマンドそのものを取り出して動かす。決まり:
#   - 数えるのは cases[] のうちそのお題の arms.with[] の各回
#   - 1 回の合格は passed が true かつ error が null かつ skippedPaidGraders が false
#   - partial が false で、arms.with[] の件数が指定した回数と同じときだけ判定する。
#     部分実行・回数の不足・error のある回・有料の採点を飛ばした回があれば判定せず exit 2
#   - partial・各回の error・skippedPaidGraders が欠けているか型が違う（null や 0、error の
#     false など）ときも、合格を数えずに判定せず exit 2
#
# コマンドは docs の `<!-- pass-count:begin -->` と `<!-- pass-count:end -->` のあいだの
# コードフェンスの中身。テスト名は ASCII のみ。

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  DOC="$REPO_ROOT/docs/plugin-evals.md"
  CMD="$BATS_TEST_TMPDIR/count.sh"
  awk '/<!-- pass-count:begin -->/{on=1; next} /<!-- pass-count:end -->/{on=0} on && !/^```/' "$DOC" > "$CMD"
}

# fixture <出力先> <partial> <各回の指定...> — 各回は passed:error:skipped（例 1:0:0）
fixture() {
  python3 -B - "$@" <<'PY'
import json, sys
out, partial, runs = sys.argv[1], sys.argv[2] == '1', sys.argv[3:]
arm = []
for spec in runs:
    p, e, s = spec.split(':')
    arm.append({'score': 1 if p == '1' else 0, 'passed': p == '1',
                'error': 'boom' if e == '1' else None, 'skippedPaidGraders': s == '1'})
d = {'schemaVersion': 1, 'costUsd': 0.5, 'partial': partial,
     'cases': [{'name': 'other-case', 'arms': {'with': [{'passed': False, 'error': None, 'skippedPaidGraders': False}]}},
               {'name': 'the-case', 'arms': {'with': arm}}]}
json.dump(d, open(out, 'w'))
PY
}

# mutate <ファイル> <Python の文> — 合成の出力 d を読み、文を実行して書き戻す（欄の欠損や型違いを作る）
mutate() {
  python3 -B - "$1" "$2" <<'PY'
import json, sys
p, stmt = sys.argv[1], sys.argv[2]
d = json.load(open(p))
exec(stmt, {'d': d})
json.dump(d, open(p, 'w'))
PY
}

# not_judged_after <Python の文> — 5 回中 4 回合格の正常な出力を文で壊すと、判定せず exit 2 になる
not_judged_after() {
  fixture "$BATS_TEST_TMPDIR/r.json" 0 1:0:0 1:0:0 0:0:0 1:0:0 1:0:0
  mutate "$BATS_TEST_TMPDIR/r.json" "$1"
  run bash "$CMD" "$BATS_TEST_TMPDIR/r.json" the-case 5
  echo "$output"
  [ "$status" -eq 2 ] || return 1
  case "$output" in *"判定しない"*) ;; *) return 1 ;; esac
}

@test "the docs carry a pass-count command between the markers" {
  [ -s "$CMD" ] || return 1
}

@test "a complete run counts passes of the named case only" {
  fixture "$BATS_TEST_TMPDIR/r.json" 0 1:0:0 1:0:0 0:0:0 1:0:0 1:0:0
  run bash "$CMD" "$BATS_TEST_TMPDIR/r.json" the-case 5
  echo "$output"
  [ "$status" -eq 0 ] || return 1
  case "$output" in *"5 回中 4 回合格"*) ;; *) return 1 ;; esac
}

@test "a partial run is not judged" {
  fixture "$BATS_TEST_TMPDIR/r.json" 1 1:0:0 1:0:0 1:0:0 1:0:0 1:0:0
  run bash "$CMD" "$BATS_TEST_TMPDIR/r.json" the-case 5
  echo "$output"
  [ "$status" -eq 2 ] || return 1
  case "$output" in *"判定しない"*) ;; *) return 1 ;; esac
}

@test "fewer runs than requested are not judged" {
  fixture "$BATS_TEST_TMPDIR/r.json" 0 1:0:0 1:0:0 1:0:0 1:0:0
  run bash "$CMD" "$BATS_TEST_TMPDIR/r.json" the-case 5
  echo "$output"
  [ "$status" -eq 2 ] || return 1
}

@test "a run with an error is not judged" {
  fixture "$BATS_TEST_TMPDIR/r.json" 0 1:0:0 1:0:0 1:1:0 1:0:0 1:0:0
  run bash "$CMD" "$BATS_TEST_TMPDIR/r.json" the-case 5
  echo "$output"
  [ "$status" -eq 2 ] || return 1
}

@test "a run that skipped paid graders is not judged" {
  fixture "$BATS_TEST_TMPDIR/r.json" 0 1:0:0 1:0:0 1:0:1 1:0:0 1:0:0
  run bash "$CMD" "$BATS_TEST_TMPDIR/r.json" the-case 5
  echo "$output"
  [ "$status" -eq 2 ] || return 1
}

@test "a missing case is not judged" {
  fixture "$BATS_TEST_TMPDIR/r.json" 0 1:0:0
  run bash "$CMD" "$BATS_TEST_TMPDIR/r.json" no-such-case 1
  echo "$output"
  [ "$status" -eq 2 ] || return 1
}

@test "a missing partial is not judged" {
  not_judged_after "del d['partial']"
}

@test "a missing error field is not judged" {
  not_judged_after "del d['cases'][1]['arms']['with'][0]['error']"
}

@test "a missing skippedPaidGraders field is not judged" {
  not_judged_after "del d['cases'][1]['arms']['with'][0]['skippedPaidGraders']"
}

@test "a null or zero partial is not judged" {
  not_judged_after "d['partial'] = None" || return 1
  not_judged_after "d['partial'] = 0"
}

@test "a null or zero skippedPaidGraders is not judged" {
  not_judged_after "d['cases'][1]['arms']['with'][0]['skippedPaidGraders'] = None" || return 1
  not_judged_after "d['cases'][1]['arms']['with'][0]['skippedPaidGraders'] = 0"
}

@test "an error of false is not judged" {
  not_judged_after "d['cases'][1]['arms']['with'][0]['error'] = False"
}

# calls_eval <ファイル...> — 行継続を解き、空白と改行を 1 つにまとめてから呼び出しを探す
calls_eval() { cat "$@" | sed 's/\\$//' | tr -s '[:space:]' ' ' | grep -q 'plugin eval'; }

@test "no eval case is kept in the repository and no CI workflow runs plugin eval" {
  run git -C "$REPO_ROOT" ls-files -- ':(glob)plugins/*/evals/**'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # 見つけられる書き方であることを先に確かめる（空白 1 つ・空白 2 つ・行継続）
  printf 'run: claude plugin eval plugins/demo\n' > "$BATS_TEST_TMPDIR/one.yml"
  printf 'run: claude plugin  eval plugins/demo\n' > "$BATS_TEST_TMPDIR/two.yml"
  printf 'run: |\n  claude plugin \\\n    eval plugins/demo\n' > "$BATS_TEST_TMPDIR/cont.yml"
  for f in one two cont; do calls_eval "$BATS_TEST_TMPDIR/$f.yml"; done
  run calls_eval "$REPO_ROOT"/.github/workflows/*
  [ "$status" -eq 1 ]
}
