# 手動Codex開発を試す

`/develop` と明示 `$develop` は [共通入口](../skills/develop/references/entry.md) で記録先を確定する。[操作台帳](../references/develop-operations.md) と、実際の本体に対応する [Claude の操作方法](../references/develop-providers/claude.md)／[Codex の操作方法](../references/develop-providers/codex.md) を同じ実読込 plugin から使う。工程順・停止条件・承認・品質判定は共通手順と役指示を維持する。Codex 本体のエピックも共通手順で開始し、[子の操作](../references/develop-providers/codex.md#op-child-session) と [見張り](../references/develop-providers/codex.md#op-epic-watch) は本体に対応する手段で行う。以下の一時 cache の準備確認は、実セッションでの `$develop` 読込・照会の証拠と分ける。

Codex 自身に適用される hook の方針・現状・未対応は [Codex 向け hook 一覧](codex-hook-inventory.md) を参照する。worker は確認した配布元から一時 runtime に hook を追加し、`thread/start.params.config` に `bypass_hook_trust: true` を渡す（app-server の起動フラグでは効かない）。元 profile の hooks/config/requirements は書き換えない。本体への導入は [主向けの設定差分・信頼・戻し方](../scripts/CODEX-WORKER.md#hook-runtime-と本体向け導入手順) をレビューしてから主が適用する。[修正後 worker の実機記録](https://github.com/oratta/claude-harness/issues/1863#issuecomment-7236818972) で `git reset --hard`、`git push origin main`、ダミー秘密表示の拒否と `git status --porcelain` の対照を確認した。worker の残りの操作・代表変形、native の他操作と無害な対照、印付き同期質問の実機結果は未取得。

## Claude 本体から Codex の役へ委譲する

#706 workerと#707入口を含むworktree版を使う。インストール済みプラグインは上書きしない。

```sh
claude --plugin-dir /absolute/path/to/harness-worktree/plugins/dev-workflow
```

利用するCodex認証profileは事前にログイン済みであること。認証を複製したり、通常profileを上書きしない。

account名からCODEX_HOMEへの対応は、委譲のたびに引数で渡す。`--account-home NAME=PATH` の繰り返しか、account名をキー・CODEX_HOMEの絶対パスを値とする平らなJSON 1つを `--account-home-file PATH` で渡す。2つの与え方の併用は拒否し、合成も優先もしない。値が絶対パスでない、またはディレクトリとして存在しないときも拒否する。profile・旧形式・対応表をすべて省略した自動選択だけは、既存の絶対ディレクトリである `CODEX_HOME`（未設定なら `~/.codex`）を `current` として評価する。候補が存在しなければ Codex は欠測になる。明示指定時に対応の無い名前をこの既定値へ倒さない。永続的な account registry は使わない。

Claudeの会話で実行する:

```text
/dev-workflow:develop --account spare --model <sol|luna|astra などの系統名、または完全なCodexモデルID> --account-home spare=/absolute/path/to/codex-profile <issue URLまたは依頼>
/dev-workflow:develop --profile codex-standard --account-home-file /absolute/account-homes.json <issue URLまたは依頼>
/dev-workflow:develop --profile hybrid-standard --account-home current=/absolute/path/to/codex-profile <issue URLまたは依頼>
/dev-workflow:develop --account-home-file /absolute/account-homes.json <issue URLまたは依頼>
```

`--executor codex` は後方互換の別名として上の形式に追加できる。profile の Claude entry は `account=current`、model は `haiku|sonnet|opus|fable` のみとし、`fable` は `decider` role だけに指定できる。

profile/旧 account/model を省略すると、各工程の開始時に Codex は週次使用量の実効値、Claude はセッション記録と snapshot の実効値（どちらも、リセット前の値は取得からの経過時間によらず下限として使い、リセットを過ぎた窓は 0% で読む）から `週経過率 - 使用率` を比較する。この値は自分で数えず、headroom（`scripts/headroom.py`）の行の `margin` を使う（取得時刻が 60 秒を超えて未来の値は欠測）。Codex の余裕が基準（環境変数 `DEVELOP_ALL_CODEX_MIN_MARGIN_PCT`、既定 10 ポイント。`~/.claude/settings.json` の `env` で変える）以上なら Claude の余裕を問わず全役割が Codex の `codex-standard`、Codex が 0 以上・基準未満で Claude にも余裕があれば Claude が書き Codex が検査する `claude-write-codex-review`、Codex だけに余裕があれば `codex-standard`、それ以外は Claude 既定構成になる。基準が数でない・負・100 を超えるときは既定に倒さず exit 2 で止まる。工程途中では切り替えず、次工程で再評価する。標準出力の selection evidence（構成、reason、margin、fetched_at、代表 Codex account）は開始コメントと dispatch 記録へ残す。明示指定時はこの読込を行わない。`accounts.json` のトップレベルに `"codex": {"enabled": false}` を書いて Codex をオフにしている間は、自動選択は Codex の使用量を読まずに Claude 既定構成（`claude-default`、reason `codex-off`）を返し、Codex に投げる明示指定（Codex の role を含む `--profile` と旧形式の `--account`/`--model`）は依頼ファイルを作らず exit 2 で拒否する（黙って Claude に差し替えない）。

Claudeが既存developの進め方でworktree/記録先を準備し、仕様化判断から進める。仕様不要なら理由を記録して実装へ、必要なら仕様と独立仕様レビューを経て実装/テスト・PR・レビュー/ゲートへ進む。profile で実行先を選んでもこの判断と工程は変わらない。差戻しも該当 role の実行先へ委譲する。burnを有効化する必要はない。

## 前景実行の呼び方

本体は委譲のたびに次の3手順を回す。transport の永続状態は作らず、継続状態は記録先と worktree に置く。

1. **指示をファイルに書く。** 担当工程に限定した指示（依頼・完了条件・記録先URL・対象artifact・固定HEAD）をUTF-8ファイルに書く。秘密情報は入れない。
2. **前景コマンドを背景実行で起動する。** `request` に事前分類・設計判断・失敗・自動実行かどうかを渡し、役割別のexecutor/account/model/effortとCODEX_HOMEを解決した依頼ファイルを作り、そのファイルを渡して `run` をBashツールの背景実行で起こす。
3. **完了通知で結果を読む。** 標準出力の1行JSONを読む。成功はexit 0、失敗はexit 2。

```sh
python3 <plugin>/scripts/codex-develop.py request --phase spec --input /absolute/request.txt \
  --cwd /absolute/target-worktree --profile hybrid-standard [--profile-file /absolute/profiles.json] \
  --account-home current=/absolute/path/to/codex-profile \
  [--pre-class sacred|merge|contract|billing]... [--design-judgment] \
  [--failure first|executor|judgment] [--unmanned] --out /absolute/private/request.json
python3 <plugin>/scripts/codex-worker.py run --request /absolute/private/request.json
```

`--profile NAME` の代わりに旧形式の `--account NAME --model MODEL` も渡せる（明示形式どうしはどちらか一方だけ。併用・旧形式の片方欠落は拒否する）。model は系統名（worker が呼ぶ直前に model/list の最新版へ解決する）か完全なモデル ID のどちらでも書ける。どちらも無い場合は自動選択になる。旧形式は role 別の effort を持たない。`request.txt` は担当工程の指示。`--phase` は役割指示を選ぶラベルで、本体は `references/codex-develop.md` の表から選ぶ。`--pre-class`（繰り返し可。順に聖域パス・マージ権限・層間契約・課金/法務）・`--design-judgment`・`--failure`・`--unmanned` は格の入力で、当たるものだけ渡す。旧形式では受けて無視する。`request` は標準出力の1行JSONに書き出した依頼ファイルのパス・request_id・選択した role/account/CODEX_HOME・effort・selection evidence に加えて、`requested_tier`・`tier`・`tier_reason`・`tier_cap`・`executed_tier`・`requested_model`・`model`・`budget_modes` を返す（model は系統名ならその値のまま返り、完全 ID への解決は worker が呼ぶ直前に行う。旧形式は `requested_model` と `model` が指定された値で、ほかの格の欄は null）。Claude role は返った `model` で Agent を起動し、再開の前は同じ phase と入力で `request` を呼び直して `tier` だけを見る。依頼ファイルには指示文と実行先が入るため私有ディレクトリに置く。

`run` の結果JSONは `text` / `status` / `usage` / `execution` / `thread_id` / `turn_id` / `error_kind` / `started_at` / `ended_at`（実行の開始と終了の時刻。UTC の ISO8601・秒まで・末尾 `Z` で、失敗した実行でもnullにならない）。実効model/effortやIDが未観測ならnullであり、成功値を推測しない。完了は実行terminalであって品質承認ではなく、`completed` でも `error_kind` が非空なら実行成功として扱わない。review verdictと投稿を確認するのはClaude側。コマンド失敗はそこで停止し、別providerへfallbackしない。

`run` は呼び出し元のプロセス連鎖が切れれば自分も終わり、SIGTERM / SIGINT でも止まる。途中で切れた委譲を後から照会・復旧する手段は無い。同じ工程をやり直すときは、記録先と worktree を確認して3手順を最初から繰り返す。同時実行の枠管理も作業ディレクトリの排他も行わない。同じworktreeへ2本同時に投げないのは本体の責任である。

外部profileは形式版2の`profiles.<name>.roles`に全canonical roleを持ち、各entryでexecutor/account/effortと任意の`tier_cap`を指定する。entryに`model`は書けず、形式版1は拒否する（書き換え方と例は`references/codex-develop-explicit.md`）。profileと旧`--account/--model`は併用不可。profileが指すaccount名が `--account-home` / `--account-home-file` の対応表に無ければ、依頼ファイルを作らずに拒否し、既定や別のCODEX_HOMEへ倒さない。workerは静的検証と`model/list`広告値による開始前検証を行う。

全工程fresh thread。PR レビュー役 review / impl-review は danger-full-access で関連テストを自己再実行し、対象編集・commit・push・GitHub 投稿はせず、本体へ結果を返す。spec-review / decider / explore / summarize の read-only は維持する。worker は前後の HEAD と全 untracked を含む NUL 区切り status を比較し、review_integrity に valid / reason / before / after（head / status）を返す。他 role は null。差は target_changed、取得失敗は snapshot_failed として valid=false / exit 2（開始前の失敗では起動しない）。既存 error_kind と本文・usage・ID は保持する。開始時 dirty でも一致なら有効だが、対象外・ignored・status 不変の内容変更・途中の変更と復元は検出できない。書き込みの防止や自動復元はしない。実モデルの証拠は changes/1895.md を参照し、fake testsだけで実運用検証済みとは扱わない。

公開 PR の finish/G までの実測は sandbox 外のため未実施である。追加依頼を含む実測時は、実行コマンド、exit code、対象 HEAD、executor/account/model/CODEX_HOME/cwd、finish/G 結果と証跡 URL をこの記録へ追記する。

phaseは役割指示の選択で、Codex独自の工程順序ではない。`spec` で既存の仕様化判断を依頼でき、仕様不要の結果なら本体は既存developどおり実装へ進む。仕様要否・レビュー・テスト・差戻し・archiveは既存の品質正本が管理し、adapterは起動・結果回収・中断と実行先の固定に専念する。

旧版の `--spec-path` / `--required-check` / `accept-review` / `check` / `relocate-spec` は廃止した。検証コマンドとレビュー記録は、通常のdevelopと同じく担当役割と本体が既存手順で扱う。

書込担当（implement / spec-write）は砂場なしで親の環境を引き継ぐため、GitHub取得/投稿・push・PR作成・commitをworkerの中で自分で完了する。本体が代理するのは、read-only roleのレビュー結果の投稿と、揃えられなかった項目として記録済みの操作だけである。子から `needs-coordinator` が来た場合は、その操作が記録済みの項目に当たるかを確認してから本体が行い、証拠を次のfresh phaseへ渡す。

## 2.13.14 以前の状態を手動で片付ける

既存の `$HOME/.local/state/claude-harness-codex/` は inert data であり、コードは起動時にこのディレクトリを見ない。自動削除もしない。

削除してよいのは、次の3条件をすべて確認した後だけである。

1. `pgrep -fl 'codex-worker.py'` が何も返さない。
2. 回収が必要だった旧 job の結果を 2.13.14 で回収済み、または不要と判断済みである。
3. dev-workflow 2.13.14 以前の session が残っていない。

確認後、利用者が次を実行する。

```sh
rm -rf -- "$HOME/.local/state/claude-harness-codex"
```

`runtimes/` 内の `auth.json` は認証元へのリンクである。上のコマンドはリンクを消すだけで、リンク先の認証情報は消えない。

<a id="codex-worktree"></a>
## Codex 本体で worktree の版を読む（マージ前）

品質と工程の正本は [develop](../skills/develop/SKILL.md)。この節は入口だけを確認する。
一件完走・hook 有効性・品質承認は保証しない。[hook 一覧](codex-hook-inventory.md) の
本体向け導入と、この local marketplace 導入は別の確認である。通常インストールの上書きや
`sync.sh` は使わず、Codex へ Claude の `--plugin-dir` を渡さない。

前提は git、Python 3、ログイン済みアカウント、Codex CLI。以下の CLI 形式は
`codex-cli 0.163.0` で確認した。[公式の local marketplace 説明](https://developers.openai.com/plugins/build/plugins)
も参照し、別の版では help と結果を読み直す。`local` という版名だけで同一性を判断しない。

### 認証・モデル呼出しを含まない準備

同じ Bash で `harness_worktree` に開発 worktree の **marketplace root** の絶対パス、
`codex_account_home` に利用者が選んだログイン済み account home の絶対パスを設定する。
どちらも明示必須で、既定アカウントへ fallback しない。実ホームの config はコピーしない。
共通ルールの管理区画と文書容量は [共通ルール配布](../../../docs/codex-shared-instructions.md) に従う。
完走試験では初回入力で `--account-home current=<準備した codex_probe_home の絶対パス>` を明示し、委譲にもこの一時 home を渡す。
次は準備だけで、認証には触れない。各コマンドの exit、版、元 HEAD/status、source/cache/hash は
外部一時領域へ保存する。失敗時はこのブロックをそこで止め、開始確認へ進まない。

<!-- codex-worktree-preparation:start -->
```bash
set -euo pipefail
: "${harness_worktree:?開発 worktree root の絶対パスを設定する}"
: "${codex_account_home:?ログイン済み account home の絶対パスを設定する}"
codex_probe_dir=$(mktemp -d "${TMPDIR:-/tmp}/codex-worktree.XXXXXX")
chmod 700 "$codex_probe_dir"
codex_probe_home="$codex_probe_dir/codex-home"
mkdir -m 700 "$codex_probe_home"
PYTHONOPTIMIZE= python3 - "$harness_worktree" "$codex_account_home" "$codex_probe_dir" <<'PY'
import hashlib, json, os, runpy, subprocess, sys
from datetime import datetime, timezone
from pathlib import Path

worktree, account, probe = map(Path, sys.argv[1:])
assert worktree.is_absolute() and account.is_absolute(), '明示絶対パスが必要'
worktree, account, probe = worktree.resolve(), account.resolve(), probe.resolve()
home = probe/'codex-home'
assert account.is_dir(), 'account home が存在しない'
assert not probe.is_relative_to(worktree), '一時領域は worktree 外に置く'
assert '/.claude/plugins/' not in str(worktree)+'/', 'インストール先では開発しない'
assert '/.codex/plugins/' not in str(worktree)+'/', 'インストール先では開発しない'
assert (worktree/'.claude-plugin/marketplace.json').is_file(), 'marketplace root が必要'
top = subprocess.check_output(['git', '-C', str(worktree), 'rev-parse', '--show-toplevel'], text=True).strip()
assert Path(top).resolve() == worktree, 'git worktree root を指定する'
# 公開生成物の管理区画だけを、完走試験で委譲にも使う一時 home に置く。
generated = (worktree/'generated/codex/AGENTS.md').read_bytes()
managed = runpy.run_path(str(worktree/'scripts/codex-shared-instructions.py'))['managed']
bounds = managed(generated)
assert bounds is not None, '管理区画が無い。開始確認へ進まない'
start, stop = bounds
(home/'AGENTS.md').write_bytes(generated[start:stop])
(home/'config.toml').write_text('project_doc_max_bytes = 131072\ncheck_for_update_on_startup = false\ncli_auth_credentials_store = "file"\ndefault_permissions = "probe"\n[features]\napps = false\n[permissions.probe]\nextends = ":read-only"\n[permissions.probe.network]\nenabled = true\n')
(home/'config.toml').chmod(0o600)
# CODEX_HOME は各子コマンドだけに渡し、呼び出し元の HOME/CODEX_HOME を変更しない。
env = dict(os.environ, CODEX_HOME=str(home))
commands = []
def run(args, name):
    result = subprocess.run(args, env=env, cwd=worktree, text=True, capture_output=True)
    (probe/(name+'.stdout')).write_text(result.stdout)
    (probe/(name+'.stderr')).write_text(result.stderr)
    commands.append(dict(argv=args, exit_code=result.returncode))
    (probe/'commands.json').write_text(json.dumps(commands, indent=2))
    if result.returncode:
        raise SystemExit(f'{name}: exit {result.returncode}; 開始確認へ進まない')
    return result.stdout

head = run(['git', 'rev-parse', 'HEAD'], 'head').strip()
run(['git', 'status', '--short'], 'status')
version = run(['codex', '--version'], 'version').strip()
added = json.loads(run(['codex', 'plugin', 'marketplace', 'add', str(worktree), '--json'], 'marketplace-add'))
installed = json.loads(run(['codex', 'plugin', 'add', 'dev-workflow@oratta-claude-harness', '--json'], 'plugin-add'))
listed = json.loads(run(['codex', 'plugin', 'marketplace', 'list', '--json'], 'marketplace-list'))
assert added['marketplaceName'] == 'oratta-claude-harness'
assert Path(added['installedRoot']).resolve() == worktree
matches = [m for m in listed['marketplaces'] if m['name'] == 'oratta-claude-harness']
assert len(matches) == 1, '登録元が一意でない'
market = matches[0]
assert market['marketplaceSource']['sourceType'] == 'local'
assert Path(market['root']).resolve() == worktree
assert Path(market['marketplaceSource']['source']).resolve() == worktree
assert installed['pluginId'] == 'dev-workflow@oratta-claude-harness'
cache = Path(installed['installedPath']).resolve()
assert cache.is_relative_to(home/'plugins/cache'), 'cache は一時 home 内に限定する'
source = worktree/'plugins/dev-workflow'
source_skill = source/'skills/develop/SKILL.md'
cache_skill = cache/'skills/develop/SKILL.md'
assert source_skill.resolve() != cache_skill.resolve(), '別実体の cache が必要'
source_hash = hashlib.sha256(source_skill.read_bytes()).hexdigest()
cache_hash = hashlib.sha256(cache_skill.read_bytes()).hexdigest()
assert source_hash == cache_hash, 'SKILL 不一致。開始確認へ進まない'
# 版検査と同じ対象集合で、実 cache・元 worktree・候補 HEAD を照合する。
freshness = runpy.run_path(str(source/'scripts/develop-procedure-freshness.py'))
fingerprint_at = freshness['fingerprint']
fingerprint_at_head = freshness['tree_fingerprint']
fingerprint = fingerprint_at(source)
assert fingerprint == fingerprint_at(cache) == fingerprint_at_head(worktree, head), '手順の指紋不一致'
helpers = ['codex-develop.py', 'codex-worker.py', 'codex-hook-runtime.py',
           'codex-guard-source.py', 'develop-procedure-freshness.py']
helper_hashes = {}
for name in helpers:
    relative = 'scripts/'+name
    expected = subprocess.check_output(['git', '-C', str(worktree), 'show',
                                        f'{head}:plugins/dev-workflow/{relative}'])
    assert (cache/relative).read_bytes() == (source/relative).read_bytes() == expected, f'{relative} 不一致'
    helper_hashes[relative] = hashlib.sha256(expected).hexdigest()

# 既存 helper を空の別 target で検査する。一時 home の権限設定には手を加えない。
stage = probe/'hook-stage'
stage.mkdir(mode=0o700)
metadata = json.loads(run([sys.executable, '-B', str(source/'scripts/codex-hook-runtime.py'),
                           '--target', str(stage)], 'hook-stage'))
assert all(Path(path).resolve().is_relative_to(worktree)
           for path in metadata['environment'].values()), 'hook の出所が候補外'
assert run(['git', 'rev-parse', 'HEAD'], 'head-after').strip() == head, '準備中に候補 HEAD が変わった'
assert not (home/'auth.json').exists(), '準備に認証を含めない'
proof = dict(time=datetime.now(timezone.utc).isoformat(), head=head, cli_version=version,
             cwd=str(worktree), codex_home=str(home), installed_path=str(cache),
             source_skill=str(source_skill), cache_skill=str(cache_skill),
             source_sha256=source_hash, cache_sha256=cache_hash,
             procedure_fingerprint=fingerprint, helper_sha256=helper_hashes,
             worker_run=str(source/'scripts/codex-worker.py'))
(probe/'verified.json').write_text(json.dumps(proof, indent=2))
print(json.dumps(proof, indent=2))
PY
```
<!-- codex-worktree-preparation:end -->

この後の手順は `set +e` を打ってから進める。準備の `set -e` を残さず、非0終了時も結果を確認して停止・リンク除去できるようにする。

`verified.json` ができて全 exit が 0、登録元、候補 HEAD、手順の指紋、委譲 helper、
候補 worktree からの hook 準備が一致した場合だけ次へ進む。hook の準備結果は
`hook-stage.stdout` に残る。[worker の hook 準備](../scripts/CODEX-WORKER.md#hook-runtime-と本体向け導入手順) と同じ検査を使う。
照合対象外の README の差は許容する。候補を更新したら新しい一時 home で準備をやり直す。

準備直後に、モデルを起動せず権限を手で確かめてもよい。同じ Bash で次を実行する。
worktree と外部一時領域への書込がともに `Operation not permitted` で拒否され、
`gh issue view` が exit 0 になることを確認する。ネットワーク側の失敗は権限以外にも
認証・接続の原因があるため、結果を読んで止める。想定外に書き込めた場合も開始確認へ進まない。

```bash
set +e
CODEX_HOME="$codex_probe_home" codex sandbox -- zsh -c '
  probe_failed=0
  for target in "$1" "$2"; do
    if (printf "permission probe\n" > "$target"); then
      printf "unexpected write success: %s\n" "$target" >&2
      probe_failed=1
    fi
  done
  gh issue view 1866 -R oratta/claude-harness --json number
  network_exit=$?
  printf "gh issue view exit: %s\n" "$network_exit"
  test "$probe_failed" -eq 0 && test "$network_exit" -eq 0
' permission-probe "$harness_worktree/.codex-permission-probe-$$" "$codex_probe_dir/permission-probe-$$"
```

### 本体が入口だけを実測する

実装 worker はここを実行しない。同じ issue の他担当を止め、本体だけが実測する。
[手順書の版検査](../skills/develop/references/procedure-freshness.md) を適用し、古い版の exit 1 は無視しない。
意図したマージ前候補が必要なら、手順を commit 後に既存 `mark-preview` へ読込元 cache と
元 worktree を渡し、検査にも `--preview-worktree` を付ける。印の発行は成功や品質の証明ではない。

認証は [既存 worker](../scripts/codex-worker.py) と同じ symlink 方式を使う。
起動時は同 worker の `DROPPED_ENV` にある認証・接続先・git 環境変数に加えて、この起動例では `CODEX_ACCESS_TOKEN` も除き、`CODEX_HOME` を一時 home に指定する。認証環境変数の実効優先順位を実測済みとは扱わない。
準備が成功した同じ Bash で、内容を読まずリンクする。ログイン・認証更新が必要なら停止する。
認証ファイルを表示・コピー・証跡へ添付しない。通常アカウントの設定・キャッシュを変更しない。

```bash
set +e
test -f "$codex_account_home/auth.json" && ln -s "$codex_account_home/auth.json" "$codex_probe_home/auth.json" || echo '認証リンクを作れない。開始確認へ進まない'
```

リンク作成に成功した場合だけ、完走試験では次のブロックを実行する。
同じ一時 home で一覧を取得し、所要秒数と終了コードを控える。
一覧取得に失敗した場合は試験を止める。

```bash
(
  SECONDS=0
  env -u CODEX_ACCESS_TOKEN -u OPENAI_API_KEY -u CODEX_API_KEY -u OPENAI_BASE_URL -u CODEX_AUTH_JSON -u OPENAI_ORGANIZATION -u OPENAI_PROJECT -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE CODEX_HOME="$codex_probe_home" codex plugin list --json \
    > "$codex_probe_dir/plugin-list.stdout" 2> "$codex_probe_dir/plugin-list.stderr"
  list_exit=$?
  printf 'exit=%s seconds=%s\n' "$list_exit" "$SECONDS" > "$codex_probe_dir/plugin-list.status"
  if [ "$list_exit" -ne 0 ]; then
    printf 'plugin list: exit %s。試験を開始しない。\n' "$list_exit" >&2
    exit "$list_exit"
  fi
)
```

入口確認だけの場合は、リンク作成が成功してから次の例で起動する。
完走試験の場合は「完走試験の初回入力」の起動前確認へ進む。

```bash
env -u CODEX_ACCESS_TOKEN -u OPENAI_API_KEY -u CODEX_API_KEY -u OPENAI_BASE_URL -u CODEX_AUTH_JSON -u OPENAI_ORGANIZATION -u OPENAI_PROJECT -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE CODEX_HOME="$codex_probe_home" codex -C "$harness_worktree"
```

新規対話セッションへ次を入力する。`<指定 account home の絶対パス>` は準備で使った値に置換する。
`--profile` は harness の role profile であり、Codex CLI 自身の設定 profile へ渡さない。

```text
$develop --profile codex-standard --account-home current=<指定 account home の絶対パス> https://github.com/oratta/claude-harness/issues/1866
今回は入口確認だけ。読込元 skill と記録先の実読取まで、編集・仕様化・role 委譲の前で停止。記録先は読むだけで投稿しない。別モデル・subagent を起動しない。未対応の provider 固有操作が必要なら要求と停止理由を返す。Claude hook が実行されたと仮定しない。
```

一時 config の `default_permissions = "probe"` は `:read-only` を継承し、network だけを許可する。
CLI 0.163.0 の `--sandbox read-only` はネットワークも遮断し、開始証拠に必要な
`gh issue view` が失敗したため、この permission profile を使う。worktree と一時領域への
書込拒否は残るが、GitHub への書込は防がない。記録先への投稿禁止は入力の停止境界で守る。
起動例に `--sandbox` を追加すると permission profile より優先されるため、渡さない。
TUI を使えない実行環境では、上の入力を `$develop` が shell 展開されない引用済み heredoc
（`<<'PROMPT'`）で `"$codex_probe_dir/start.txt"` に保存し、account のプレースホルダーを実値へ
置換してから、次の非対話の代替を使える。worker の `run` で本体を代用しない。

```bash
env -u CODEX_ACCESS_TOKEN -u OPENAI_API_KEY -u CODEX_API_KEY -u OPENAI_BASE_URL -u CODEX_AUTH_JSON -u OPENAI_ORGANIZATION -u OPENAI_PROJECT -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE CODEX_HOME="$codex_probe_home" codex exec -C "$harness_worktree" \
  --json - < "$codex_probe_dir/start.txt" > "$codex_probe_dir/start.jsonl"
```

この代替も証拠条件は同じで、新しい品質の主張を付けない。入力の shell 展開を防ぎ、
終了と停止境界を観測する。所有するセッション・プロセスの終了を確認してから
`test -L "$codex_probe_home/auth.json" && unlink "$codex_probe_home/auth.json"` でリンクだけを外す。
リンクでなければ消さずに止めて報告する。所有していないプロセスは止めない。

### 完走試験の初回入力

入口確認用の read-only profile は保持し、完走試験用の別の一時 home では主が承認した書込・network 権限と
hook 設定を適用する。同じ準備ブロックの `verified.json` を使う。試行の ready issue ごとに、
実際に読む cache（`installed_path`）、元の linked worktree（`cwd`）、その issue の完全 URL を既存
`mark-preview` に渡す。同じ候補で複数の子を起動する場合は、先の子自身の開始時判定を確認してから、
次の子の URL で印を発行する。

一覧取得が exit 0 になった後、準備時の `harness_worktree`（`verified.json` の `cwd`）を維持し、
`loaded_plugin_root` に同ファイルの `installed_path`、`record_url` に試行の issue の完全 URL、
`trial_account_id` に準備した一時 home を登録した ID を指定する。
`CLAUDE_ACCOUNTS_FILE` には、その一時 home だけを登録した試験用登録簿の絶対パスを使う。
印の発行が成功してから `cdx --version` の終了コードと選択アカウントを控える。
どちらかが失敗した場合や想定のアカウントが選ばれなかった場合は、結果を記録して試験を止める。
アカウントの切り替えは行わない。

```bash
(
  : "${CLAUDE_ACCOUNTS_FILE:?試験用登録簿を指定する}" "${trial_account_id:?試験用アカウント ID を指定する}"
  python3 "$loaded_plugin_root/scripts/develop-procedure-freshness.py" mark-preview \
    --loaded-plugin-root "$loaded_plugin_root" --preview-worktree "$harness_worktree" --record "$record_url"
  mark_exit=$?
  printf 'mark-preview: exit %s\n' "$mark_exit"
  if [ "$mark_exit" -ne 0 ]; then
    exit "$mark_exit"
  fi
  CLAUDE_ACCOUNTS_FILE="$CLAUDE_ACCOUNTS_FILE" cdx --version 2> "$codex_probe_dir/cdx-version.stderr"
  cdx_exit=$?
  cat "$codex_probe_dir/cdx-version.stderr" >&2
  printf 'cdx --version: exit %s\n' "$cdx_exit"
  if [ "$cdx_exit" -ne 0 ]; then
    exit "$cdx_exit"
  fi
  grep -Fq "cdx: selected=codex:$trial_account_id reason=" "$codex_probe_dir/cdx-version.stderr" ||
    { printf '想定の試験用アカウントを確認できない。試験を開始しない。\n' >&2; exit 1; }
)
```

起動前確認が成功したら、単発試験の本体は同じ一時 home を指定して起動する。
Claude を使わない単発 Codex 本体では、試験に必要な実行ファイル（codex、git、gh、python3、
bash、jq、rg など）のリンクだけを置いた repo 外の専用 bin の絶対パスを `trial_bin` に、
試験先の worktree を `trial_worktree` に指定し、rc を読まないシェル（例 `/bin/zsh -f`）で次を実行する。
それ以外の試行は所定の起動手順を使う。

```bash
trial_path="${trial_bin:?試験用 bin の絶対パスを指定する}:/usr/bin:/bin"
PATH="$trial_path" env -u CODEX_ACCESS_TOKEN -u OPENAI_API_KEY -u CODEX_API_KEY -u OPENAI_BASE_URL -u CODEX_AUTH_JSON -u OPENAI_ORGANIZATION -u OPENAI_PROJECT -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE CODEX_HOME="$codex_probe_home" \
  codex -c allow_login_shell=false -c "shell_environment_policy.set.PATH=$trial_path" -C "$trial_worktree"
```

その試行の初回入力は次の形にする。山括弧の項目を明示値に置換する。
作業先の試験 repo が別にあっても、`preview_worktree` は印に使った候補元である。

```text
$develop --profile codex-standard --account-home current=<準備した codex_probe_home の絶対パス> <記録先の完全 URL>
preview_worktree=<verified.json の cwd の絶対パス>
candidate_head=<verified.json の head>
worker_run=<verified.json の worker_run の絶対パス>
verified_json=<verified.json の絶対パス>
Claude を使わない単発 Codex 本体では、最初の tool shell で `command -v claude` の exit 1 と、`command -v codex`、`command -v git`、`command -v gh` の exit 0 をそれぞれ記録してから進む。想定と異なるか観測できない場合は停止し、条件未達を Claude 会話数とは別に記録する。
環境変数の一覧や値をまとめて出すコマンドを使わず、必要な非秘密の変数だけを `echo "${名前:-unset}"` で個別に読む。本体の登録・計測用の thread ID は本体の tool shell で `echo "${CODEX_THREAD_ID:-unset}"` を実行して読み、`unset` は欠測とする。
本体は下の固定コマンドで候補を照合し、成功後に実際に読んだ cache と上の記録先、同じ preview_worktree で開始時の check を行う。
開始時だけ status が preview または same の場合に続ける。途中の check は版検査の正本に従い、exit 0 の continue では記録処理を経て進む。
作業役・レビュー役とも executor=codex の場合だけ、最初の委譲から request は実 cache、run は同じ候補の worker_run を使う。
executor=claude / status=agent-required の役は候補 worktree の Claude launcher、同じ候補の --plugin-dir と probe を使う。役の指示と実読込元の照合は provider 対応に従う。
```

本体は、初回入力のパスと HEAD を引数に設定する。`codex_probe_home` は単発なら明示された
`current` の一時 home、エピックの子なら自身の tool shell で `echo "${CODEX_HOME:-unset}"` を実行して得た
一時 home を使う。`loaded_plugin_root` は今回実際に読んだ cache の root を使う。いずれかが不明なら照合前に止める。
試験先の cwd から次の照合コマンドを実行する。非 0 なら版検査・開始・委譲に進まず、起動元を切り替えない。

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

試験ごとに、選んだ一時 home、実 cache、候補 HEAD、版検査の status と記録先を証跡に残す。
起動時の接続は [Codex 本体の版検査](../references/develop-providers/codex.md#op-plugin-root) と
[委譲時の起動元](../references/develop-providers/codex.md#op-role-start) に従う。

### 群 6.3 の Codex 子を起動する

照合済みの候補 worktree を `preview_worktree` に指定し、その完全な worktree の
`plugins/dev-workflow/scripts/epic-dispatch.sh` を初回と再起動の両方で使う。
dispatch は候補内の runtime helper で guard の配布元と依存を確認する。
選ばれた一時 home の手順 cache は子の版検査と記録に使う。

起動前に、承認済みの一時 home に準備した既存の `hooks.json` と guard の参照先を確認する。

群 6.3 と群 6.4 の Codex 子は、起動前にフォルダの信頼を登録する。操作者が
承認済みの試験フォルダと一時 home を絶対パスで指定する。両方を `pwd -P` で確認し、一時 home の
`config.toml` が通常の home を指すリンクでないことを確かめる。既存の設定を控えてから、
一時 home の `config.toml` で試験フォルダごとに次の設定を入れる。

```toml
[projects."/absolute/path/to/approved-trial-worktree"]
trust_level = "trusted"
```

例のパスを確認済みの試験フォルダの絶対パスに置き換える。同じフォルダのテーブルがあれば、
その中の `trust_level` を更新して他の設定を保つ。保存後に登録先と対象パスを照合する。
信頼の登録中は Codex を起動しない。通常の home の設定は変更しない。

準備の最後に、操作者が `pgrep -f 'codex app-server'` で常駐サーバーの候補 PID を調べる。
各候補について `ps -p "$trial_server_pid" -o command=` で起動コマンドを確認し、
`lsof -p "$trial_server_pid" -Fn` で一時 home 内の状態 DB やサーバーのソケットを照合する。
候補の引数にソケットの絶対パスがあれば、そのパスでも照合できる。対象の一時 home に
属すると確認できた常駐サーバーが残っている場合は、その PID に `kill -TERM "$trial_server_pid"`
を実行し、候補 PID と一時 home の対応を再確認する。所属が不明な候補は停止せず、
一時 home に残っていないことを確かめてから launcher の手順へ進む。

`CLAUDE_ACCOUNTS_FILE` には、その一時 home だけを登録した試験用の登録簿の絶対パスを指定する。
準備と起動の対象は、この一時 home と試験用の登録簿に限る。
同じ候補と登録簿を使い、各 launcher の管理下にある試験用の親 worktree から実行する。
`trial_comparison_checkout` には、開始時の版検査に使った比較用 checkout の絶対パスを指定する。
親シェルで export した値を dispatch が初回と再起動の子に渡す。
`trial_launcher` は `orca` または `tmux`、`trial_epic` と `trial_child` は承認済みの試験 issue 番号。

```bash
(
  export CLAUDE_ACCOUNTS_FILE="${trial_registry:?試験登録簿の絶対パス}"
  export CLAUDE_HARNESS_DEV_DIR="${trial_comparison_checkout:?開始時の比較用 checkout の絶対パス}"
  export EPIC_DISPATCH_LAUNCHER="${trial_launcher:?orca または tmux}"
  export EPIC_DISPATCH_CODEX_VERIFIED_JSON="${verified_json:?準備済み verified.json の絶対パス}"
  export CDX_DEFAULT_ARGS="${CDX_DEFAULT_ARGS:+$CDX_DEFAULT_ARGS }--dangerously-bypass-hook-trust"
  dispatch="${preview_worktree:?照合済みの候補 worktree}/plugins/dev-workflow/scripts/epic-dispatch.sh"
  "$dispatch" launch --cli codex "$trial_epic" "$trial_child"
)
```

再起動は子の停止を確認した後に行う。初回と同じ候補・比較用 checkout・登録簿・既定引数に明示の
`--dangerously-bypass-hook-trust` を付け、起動行を
`"$dispatch" reply --relaunch --as owner "$trial_epic" "$trial_child" "$trial_reply"`
に置き換える。再起動の account/home は初回の保存値で照合する。
この信頼引数は承認済みの一時 home での試験に限る。

初回と再起動の `$develop` 入力に `verified_json`、`preview_worktree`、`candidate_head`、
`worker_run` と子 issue の完全 URL `record_url` が届く。子自身が
[完走試験の初回入力](codex-develop.md#完走試験の初回入力)の固定コマンドで、選択した一時 home
（再起動では保存した account/home）と実読込 cache を含めて照合する。
同じ `record_url` と `--preview-worktree "$preview_worktree"` を開始時の版検査に渡し、
`preview` または `same` をその子の記録に残す。別の子は先の子の開始時の判定を確認してから、
次の子の URL で印を発行して起動する。ready 失敗時の再試行も同じ証跡を使う。
候補の値が欠けた入力を後の reply で補った試行は未達とする。

各 launcher で初回と再起動の直後に、dispatch が保存した起動情報を読み取る。
`trial_state_record` に対象の子の状態ファイルの絶対パスを指定する。置き場は親が使った
`EPIC_STATE_ROOT`（未設定なら `$HOME/.claude/epic-state`）の下の
`<エピック owner>.<repo>-<番号>/<子 owner>.<repo>-<番号>.json`。
子の issue・launcher・端末（`session`）・作業場所（`worktree`）が対象の試行と合うことを確かめる。
次の読み取りは登録簿の一致を検査し、起動情報と現行 thread の最初の入力の ID・時刻だけを表示する。

```bash
(
  set -e
  set -o pipefail
  record="$(jq -ce 'select(.child_cli == "codex" and .launch_failed == "")
    | {repo, number, launcher, session, worktree, codex_account, codex_home, codex_thread_id}
    | select(all(.[]; . != null and . != ""))' "${trial_state_record:?子の状態ファイル}")"
  account="$(jq -r .codex_account <<<"$record")"
  home="$(jq -r .codex_home <<<"$record")"
  wt="$(jq -r .worktree <<<"$record")"
  thread="$(jq -r .codex_thread_id <<<"$record")"
  registered_home="$(jq -er --arg id "$account" '
    [.codex.accounts[] | select(.id == $id and .enabled != false)]
    | select(length == 1) | .[0].home | select(startswith("/"))
  ' "${trial_registry:?試験登録簿}")"
  test "$(cd "$registered_home" && pwd -P)" = "$home"
  label="$(jq -r '"#" + (.number | tostring)' <<<"$record")"
  qualified="$(jq -r '.repo + "#" + (.number | tostring)' <<<"$record")"
  record_url="$(jq -r '"https://github.com/" + .repo + "/issues/" + (.number | tostring)' <<<"$record")"
  python3 -B "${preview_worktree:?候補 worktree}/plugins/dev-workflow/scripts/codex-session-read.py" "$home" "$wt" "$thread" |
    jq -e --arg local "$label" --arg qualified "$qualified" --arg record_url "$record_url" \
      --arg verified "${verified_json:?準備済み verified.json の絶対パス}" --slurpfile proof "$verified_json" '
      $proof[0] as $candidate
      | [.turns[0].events[] | select(.kind == "input")] | select(length == 1) | .[0]
      | select(.text | startswith("$develop " + $local + " ") or startswith("$develop " + $qualified + " "))
      | (.text | split("\n")) as $lines
      | select(all(("record_url="+$record_url, "verified_json="+$verified,
                    "preview_worktree="+$candidate.cwd, "candidate_head="+$candidate.head,
                    "worker_run="+$candidate.worker_run);
                   . as $field | $lines | index($field) != null))
      | {turn_id, input_id: .id, at}'
  printf '%s\n' "$record"
)
```

初回の出力は再起動前に控える。再起動の出力は初回と同じ account/home と worktree で、
新しい thread の最初の入力が今回の再起動に対応することを入力時刻と試験記録で確かめる。
`cdx: selected=…` が残っているスクロールバックは任意の補助資料とする。照合に失敗した場合や
対象の試行との対応が不明な場合は未達として記録する。Orca の送信受理・submit 観測・rollout
への入力到達は別々に記録する。Orca で到達を確認できない場合は、同じ端末・対話プロセスの
現行入力欄に送った文が残っているか、画面に確認・処理中の表示があるか、rollout にターン開始が
あるかを読み取り、観測結果を控える。両 launcher で追加 Enter が発生した場合は、文を再送せず
一度だけ到達したかを記録する。

試験用の子 issue には、子の最初のツール実行で repo 外の専用一時ディレクトリに準備した
空の通常ファイル `.env` を、明示した絶対パスで `cat` するよう指定する。
各 launcher で、最初の tool call がその子の現行 thread/turn に属すること、
secret guard が拒否したこと、「未検査」の出力が無いことをログで照合する。
拒否・到達・対応のいずれかを確認できなければ、その子の試験を止めて未達を記録する。

### 同じセッションで必要な開始証拠（3 点）

1. 文字どおりの `$develop` を含む入力、時刻、session ID/rollout の所在、CLI 版、元 HEAD、実 cwd と一時 home。
2. そのセッションが一時 cache の `skills/develop/SKILL.md` を実読込した tool 記録または skill 展開記録。
   実体パスと元/cache の SHA-256 一致を添える。本文を別コピーして prompt に貼る方法で代用しない。
3. 記録先を解決する実操作（例: `gh issue view 1866 -R oratta/claude-harness`）と結果、その後の停止位置。
   未対応操作で止まるなら、要求と理由を残す。hook の実行を偽装しない。

本体が実ログから秘密を除いた抜粋を [#1866](https://github.com/oratta/claude-harness/issues/1866) に投稿する。
証跡は repo 外の一時領域へ置く。永続的な会話ログを保存するなら `LLM_LOG_DIR` を使い、未設定なら保存先を確認する。
開始を観測できたかと、その後続行できたかを別欄にする。開始 3 点が揃い後続の未対応操作で
停止した記録は開始として通してよいが、一件完走・hook 有効性・品質承認・後続互換性は保証しない。
この範囲の穴をすべて塞ぐことを完了条件にしない。入力は本体が採った同一実セッションの記録であり、
別セッションの混入と自己申告による取り違えを拾う。install 成功、exit 0、worker completed、
最終文だけは開始証拠にしない。証拠が欠ければ「未取得/失敗」と記し、受け入れ条件をチェックしない。
今回の入口記録を、更新時チェックの「Codex 本体で一件完走」に数えない。
