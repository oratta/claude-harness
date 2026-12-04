# Codex 本体の完走試験の開始手順

単発の本体とエピックの Codex 子（初回起動・reply 再起動）は、実際に読んだ dev-workflow の
plugin root にあるこの手順を使う。環境確認、固定照合、開始時の版検査、委譲の順に進む。
手順書や照合に必要な値が欠けていれば、試験の開始・委譲を止める。

## 環境確認

環境変数の一覧や値をまとめて出すコマンドを使わず、必要な非秘密の変数だけを
`echo "${名前:-unset}"` で個別に読む。値の取得に `printenv` や `env` は使わない。
登録・計測用の thread ID は本体自身の tool shell で `echo "${CODEX_THREAD_ID:-unset}"` を
実行して取得し、`unset` は欠測として扱う。

- 単発では、開始入力の明示の issue URL を `record_url`、`--account-home` の一時 home を
  `codex_probe_home` に設定する。Claude を使わない単発に限り、[単発の初回入力](../docs/codex-develop.md#完走試験の初回入力)の PATH 検査を行う。
- エピックの子では、開始入力にある子自身の issue URL を `record_url` に使う。
  自身の tool shell で `echo "${CODEX_HOME:-unset}"` を実行し、実際に選ばれた一時 home を
  `codex_probe_home` に設定する。reply 再起動では保存された account/home と照合する。

## 候補の固定照合

開始入力から `preview_worktree`、`candidate_head`、`worker_run`、`verified_json` を設定する。
`loaded_plugin_root` には今回実際に読んだ cache の root、`comparison_repo` には試験準備で明示した
harness 比較用 checkout を使う。子の比較用 checkout は `echo "${CLAUDE_HARNESS_DEV_DIR:-unset}"` で確認する。
作業先の試験 repo の cwd で候補元や比較用 checkout を補わない。

試験先の cwd から次の固定コマンドを実行する。非 0 なら版検査・開始・委譲に進まず、起動元を切り替えない。

```bash
PYTHONOPTIMIZE= python3 -B - "$verified_json" "$preview_worktree" "$candidate_head" "$worker_run" "$codex_probe_home" "$loaded_plugin_root" <<'PY'
import hashlib
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

proof_path, worktree, head, worker, home, cache = sys.argv[1:]
for value in (proof_path, worktree, worker, home, cache):
    assert Path(value).is_absolute(), '明示絶対パスが必要'
proof = json.loads(Path(proof_path).read_text())
assert proof['head'] == head, '候補 HEAD が証跡と不一致'
for key, value in (('cwd', worktree), ('worker_run', worker),
                   ('codex_home', home), ('installed_path', cache)):
    assert Path(value).resolve() == Path(proof[key]), f'{key} が証跡と不一致'
worktree, worker, home, cache = (Path(value).resolve() for value in (worktree, worker, home, cache))
source = worktree/'plugins/dev-workflow'
assert worker == source/'scripts/codex-worker.py', 'worker_run が候補外'
assert cache.is_relative_to(home/'plugins/cache'), '実読込 cache が一時 home 外'
git = ['git', '-C', str(worktree)]
assert Path(subprocess.check_output(git+['rev-parse', '--show-toplevel'], text=True).strip()).resolve() == worktree
assert subprocess.check_output(git+['rev-parse', 'HEAD'], text=True).strip() == head, '現物 HEAD が不一致'

for name in ('codex-develop.py', 'codex-worker.py', 'codex-hook-runtime.py',
             'codex-guard-source.py', 'develop-procedure-freshness.py'):
    relative = 'scripts/'+name
    expected = subprocess.check_output(git+['show', f'{head}:plugins/dev-workflow/{relative}'])
    assert hashlib.sha256(expected).hexdigest() == proof['helper_sha256'][relative], f'helper 証跡不一致: {relative}'
    for root in (source, cache):
        path = root/relative
        assert path.resolve().is_relative_to(root), f'helper の出所が候補外: {path}'
        assert path.is_file() and path.read_bytes() == expected, f'helper 不一致: {path}'

# 委譲と同じ検査で、一時 home の管理区画の欠落・重複・逆順を検出する。
runpy.run_path(str(worker))['shared_instructions'](home)

freshness = runpy.run_path(str(source/'scripts/develop-procedure-freshness.py'))
fingerprint_at = freshness['fingerprint']
fingerprint_at_head = freshness['tree_fingerprint']
assert (proof['procedure_fingerprint'] == fingerprint_at(source)
        == fingerprint_at(cache) == fingerprint_at_head(worktree, head)), '手順の指紋不一致'
with tempfile.TemporaryDirectory(prefix='codex-hook-check-') as target:
    result = subprocess.check_output([sys.executable, '-B', str(source/'scripts/codex-hook-runtime.py'),
                                      '--target', str(Path(target).resolve())], text=True)
    metadata = json.loads(result)
    assert all(Path(path).resolve().is_relative_to(worktree)
               for path in metadata['environment'].values()), 'hook の出所が候補外'
assert subprocess.check_output(git+['rev-parse', 'HEAD'], text=True).strip() == head, '照合中に候補 HEAD が変わった'
PY
```

## エピックの子のターン

初回・reply 再起動ともに `route` が `nested` の子は、通常ターンの冒頭と最終発言直前に
[状態行の正本](../skills/develop/references/epic-child-stop.md#毎ターンの入力と状態行)を確認する。
以降のターンも[Codex 本体の通常ターンの手順](develop-providers/codex.md#nested-の子の通常ターン)に従う。

## 開始時の版検査

固定照合が成功してから、同じ実読込 cache・記録先・候補元を使う。

```sh
python3 -B "$loaded_plugin_root/scripts/develop-procedure-freshness.py" check \
  --loaded-plugin-root "$loaded_plugin_root" --record "$record_url" \
  --comparison-repo "$comparison_repo" --preview-worktree "$preview_worktree"
```

開始時の `check` だけは exit 0 かつ JSON の `status` が `preview` または `same` の場合に完走試験を進める。
開始時の `continue` では試験を始めない。Draft PR 作成直後など途中の `check` は正本に従い、記録処理を経て exit 0 の `continue` では進む。
exit 1 の停止、exit 2 の入力修正、記録失敗時の扱いは[版検査の正本](../skills/develop/references/procedure-freshness.md)に従う。
初回・reply 再起動の `nested` の子がここで止まり、開始を許す結果を得るために操作が必要なら、
委譲へ進む前に[開始時の版検査で停止する手順](#開始時の版検査で停止する)を使う。

試行ごとに、一時 home、実読込 cache、候補 HEAD、版検査の status、記録先を証跡に残す。

### 開始時の版検査で停止する

候補試験の `nested` の Codex 子は、初回・reply 再起動の開始時の `check` が exit 0・`preview` または `same` になるまで開始・委譲を止める。`continue` などから進むために操作が必要なら、子 issue に「開始時の版検査で停止」として、判定結果（exit と status）、停止理由、再開に必要な操作、再開の確認条件を投稿する。版検査の診断投稿とは別に記録する。承認・委任に使う `子の停止: 主の返事待ち` の印は付けない。この手順は候補試験の開始時に適用し、途中の版検査はその正本に従う。

投稿に失敗したら、投稿の失敗と記録できなかった理由を最終発言に書き、未記録の内容を示す。投稿の成否にかかわらず、現行ターンの発言末尾に `止まった理由: <版検査の停止理由>` を書き、引用・コード外の最終非空行に `状態: 主の返事待ち — <開始時に必要な操作>` を置く。親は既存の現行ターン同期を使う。起動入力・親入力では `stopped`、主の直接入力では既存の `owner-away` の条件を適用する。

## 委譲

`executor=codex` の役は、作業役・レビュー役とも最初の委譲から実読込 cache で
`request` を作り、照合済みの候補の `worker_run` で実行する。この起動元は完走試験に限る。
`executor=claude`（`status=agent-required`）の役は、照合済みの候補の Claude launcher に、
同じ候補の `--plugin-dir` と一致する probe 証跡を渡す。欠落・不一致なら
[Codex 本体の役起動](develop-providers/codex.md#op-role-start)から同じ組で `--verify` を実行し、
成功の確認後に通常起動する。失敗でターンを終えるときも[状態行の正本](../skills/develop/references/epic-child-stop.md#毎ターンの入力と状態行)に従う。
役の指示で読む root を明示し、返された実読込元を候補と照合する。
