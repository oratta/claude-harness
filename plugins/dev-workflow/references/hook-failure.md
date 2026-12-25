# hook が中で失敗したときの決まり

プラグインの hook を書く・直すときに読む。hook の部品が壊れている、入力を読めない、想定外の例外が出たときに、通すか止めるか、どう知らせるかをここで決めてある。issue ごとに主に聞かず、この決まりに従う。

黙って通すと、守りが効いていないことに誰も気づかない。そのため、どの hook も失敗したら、効いていないことを主の画面に出す。

## 通すか止めるか

- 既定は、知らせたうえで**通す**
- 取り消せない操作を止めるための hook だけ、失敗したら**止める**。`exit 2` を返すか、hooks.json のその hook に `"onFailure": "block"`（Claude Code 2.1.295 以降。スクリプトの起動の失敗と時間切れでも止まる）を付ける。`Stop` と `SubagentStop` には `onFailure` が効かない
- 既存の hook の向きは、知らせ方を直すついでに変えない

例外にしてよいのは、「止め損ねると取り消せない」と書ける hook だけ。どの操作が取り消せないのかを、スクリプトの冒頭のコメントに書く。

## 知らせ方

文面は `[<プラグイン> <hook>] 効いていない: <何が>（<原因>）` の 1 行。

| hook がほかに出すもの | 知らせ方 |
|---|---|
| 何も出さずに通す | stderr に 1 行、終了コード 1 |
| JSON（拒否・差し込む文脈） | 同じ JSON の最上位に `systemMessage`、終了コード 0 |

どちらでも操作は止まらない。2 つを混ぜない（終了コード 1 と正しい JSON を一緒に出すと、stderr は画面に出ない）。

シェルの例:

```bash
part="$(dirname "${BASH_SOURCE[0]}")/my-check.py"
if [ ! -f "$part" ]; then
  echo "[my-plugin my-guard] 効いていない: ○○の判定（my-check.py が無い）" >&2
  exit 1
fi
```

Python の例。想定外の例外をそのまま落とすと、画面に出る 1 行目が `Traceback` になり原因が見えないので、最初に受け口を付ける:

```python
import json, sys

def tell(what, error):
    cause = " ".join(f"{type(error).__name__}: {error}".split())
    print(f"[my-plugin my-guard] 効いていない: {what}（{cause}）", file=sys.stderr)

sys.excepthook = lambda kind, error, tb: tell("○○の判定が途中で落ちた", error)  # 終了コードは 1 になる

try:
    payload = json.load(sys.stdin)
except Exception as error:
    tell("○○の判定。入力を読めない", error)
    sys.exit(1)
```

シェルから呼ぶときは、python の stderr を捨てず、終了コードを hook の終了コードにする。`Stop` で終了コード 2 を返すと応答が止まるので、部品の終了コード 2 は 1 に直す。

## 主の画面に出る条件

Claude Code 2.1.358 の対話画面で確かめた。`PreModelSwitch`・`WorktreeCreate`・`onFailure` は公式文書（https://code.claude.com/docs/en/hooks.md ）による。

| hook の出し方・場面 | 主の画面 |
|---|---|
| 終了コード 0 と stderr | 出ない |
| 終了コード 1 と stderr | `hook failed` の知らせに stderr の **1 行目だけ**出る（`Stop` は全行） |
| 終了コード 0 と JSON の `systemMessage` | 全文が出る |
| 終了コード 1 と正しい JSON | JSON だけが効き、stderr は出ない |
| サブエージェントの中で動いた hook | どの出し方でも出ない（子の会話記録には残る） |
| `PermissionRequest`・`SessionEnd`・`WorktreeCreate` | `systemMessage` は出ない |

## 何を失敗に数えるか

- 使う部品（`.py`・表・テンプレート）やコマンドが無い・壊れている、控えや記録を書けない、想定外の例外
- 入力は、**判定に使う値を取り出せないときだけ**。JSON の正しさは検査しない。値を取り出せる不完全な入力や、判定に使わない欄の欠けは失敗でない
- 数えないもの: 対象外の入力、切ってある・設定していない機能、切り離して裏で動かす処理の失敗、正常な場面で起きること（会話記録に使用量がまだ無い・開始時刻が無い・表に無いモデル・背景タスクが空）

## python3 が無いとき

- dev-workflow の hook は黙って通す（`command -v python3 >/dev/null 2>&1 || exit 0`）。切るスイッチも設定も無い `team-mode-warning.sh` が、セッションの開始時に代表して知らせる
- ほかのプラグインの hook は、自分が働くはずの場面で自分で知らせる

知らせをほかの hook に任せてよいのは、任せる先がどの設定でも動くときだけ。任せる先を切れる設定があると、誰も知らせなくなる。

## 同じ失敗を繰り返さない

ツールの呼び出しごと・応答ごとに判定まで進む hook は、部品やコマンドが無いことによる同じ失敗を、1 セッションに 1 回だけ知らせる（控えを session_id ごとに置き、2 回目からは無出力で通す）。session_id を読めない・控えを作れないときは毎回知らせる。サブエージェントからの呼び出し（入力に `agent_id` がある）は画面に出ないので、控えを作らない（作ると、主の画面に一度も出ないまま知らせたことになる）。

控えは排他的に作り、作れた呼び出しだけが知らせる。有無を見てから作ると、並行したツールの呼び出しが 2 本とも知らせる。シェルの例（`$sid` は、ファイル名に使える文字だけの session_id。読めないときと子の呼び出しでは、この 2 行を飛ばす）:

```bash
mark="${TMPDIR:-/tmp}/my-plugin-my-guard-failed-$sid"
(set -C; : >"$mark") 2>/dev/null || { [ -e "$mark" ] && exit 0; }  # 控えを置けないときは、下へ進んで知らせる
```

`set -C` は上書きを禁じる指定で、丸括弧はそれをこの行だけに効かせる。Python では `open(mark, "x")` が同じ働きをし、控えがあれば `FileExistsError` になる。

セッションの開始時や、まれなきっかけでだけ動く hook には要らない。サブエージェントと、画面の無い役のセッション（`claude -p`）でだけ判定まで進む hook にも要らない（繰り返しても画面を埋めない）。

## サブエージェントの中だけで働く hook

そこで知らせても画面に出ないので、使う部品をメインのセッションの開始時に確かめて知らせる。dev-workflow では `session-tripwires.sh` が確かめている。部品を足したら、そこに足す。

## 残る限界

- サブエージェントの中だけで起きる想定外の例外は、子の会話記録にしか残らない
- 開始時の部品の確かめは、再開（resume）では動かない
- セッションの分岐（`SessionStart` の `source` が `fork`）では `team-mode-warning.sh` が起動せず、dev-workflow の python3 の欠落を知らせない

## テスト

部品を一時フォルダの写しの中で壊し、知らせが出ること（終了コードと 1 行目、または `systemMessage`）と、正しい入力では今までと同じに動くことの両方を確かめる。例は `plugins/dev-workflow/tests/hook-failure.bats`。
