# statusline

使用量が一目で分かる Claude Code のステータスライン。

```
.../workspaces/example/clone-origin-main-repo-sync  Opus 5 (1M context)  example/clone-origin-main-repo-sync
Context 91%  │  Cache 82%  │  API ¥1,446,038/mo  │  Session ¥1,240
5h       ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂    3%  ~4h 13m
7d All   ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂   25%/29%   Fable ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂    7%/29%  ~4d 22h
```

| 行 | 内容 |
|---|---|
| 1 | カレントディレクトリ / モデル / git ブランチ（未コミット変更は `✱`） |
| 2 | コンテキスト残量 / cost limit（新しいセッションに切り替えた方が安くなる残量の線） / プロンプトキャッシュのヒット率 / 直近30日の使用量を API 従量課金に換算した月額ペース / このセッションの API 換算コスト |
| 3 | 5時間ウィンドウのレートリミット消化率（サーバーが5時間枠を返さないときは行が出ない） |
| 4 | 7日ウィンドウのレートリミット消化率（全体 + Fable） |

`Cache` は、メイン会話のセッション累計のプロンプトキャッシュのヒット率（Claude Code が渡す `prompt_cache.hit_ratio` を四捨五入した百分率。サブエージェントの分は含まない）。値によって色は変えない。直近にキャッシュのミスがあれば、そのうしろに `miss:<原因>` が付く。これは直近のミスの原因で、次のミスが起きるまで出続ける。短い名前は `tools`（`tools_changed`）・`system`（`system_prompt_changed`）・`ttl5m`（`ttl_expired_5m`）・`server`（`likely_server_side`）で、これ以外の原因名は 16 文字までそのまま出し、原因が複数あれば先頭だけを出して `+1` のように残りの件数を添える。`prompt_cache` を渡さない版と、最初の API 応答の前は区画を出さない。原因は Claude Code 2.1.260 以降でだけ出る。`caching_observed` は見ないので、キャッシュのトークン数を報告しないプロバイダやゲートウェイでは `Cache 0%` と出る。消したいときは `STATUSLINE_PROMPT_CACHE=0`。

`Context N%` の隣の `（cost limit M%）` は、「引き継いで新しいセッションを立ち上げ直す方が安くなる」文脈の大きさを、`Context` と同じ残量 % で示す線。残量が M% を下回ったら黄色になり、それまでは暗い色で出る。往復数は数えにくいので % にしている。 cost limit は、残量がここを下回ったら区切りのよいところで新しいセッションに切り替えた方が安い、という目安。

- **M の出し方**: 線をトークン数 L で決め、毎回 M = 100 − (100 − R) × L / C で % に直す。R は Claude Code が渡す `context_window.remaining_percentage`（自動圧縮の位置までの残量）、C は stdin の `transcript_path` が指す会話ログの最後の assistant（サイドチェーン `isSidechain: true` は除く）の入力側トークン合計（`input_tokens + cache_read_input_tokens + cache_creation_input_tokens`＝今の文脈）。自動圧縮の位置が環境で違うので、% は固定値にせず今の文脈と残量から計算する。M は 0〜100 に丸める。R は Claude Code 側で整数に丸められていて（使用分 = round(C / 自動圧縮の窓 × 100)）、渡される `context_window` には、丸めの影響を受けない自動圧縮の窓の大きさが無い（`total_input_tokens` は C と同じ値、`context_window_size` は自動圧縮の窓とは限らない）。使用分の丸め誤差 ±0.5 は線に ±0.5 × L / C ポイント出るので、L / C が 10 を超える間（C が L の 10 分の 1 未満。誤差が ±5 ポイントを超える）と R = 100 のときは線を出さない
- **2 本の線**: キャッシュが続いているときは L = 20 万トークン、最後の assistant の `timestamp` から 1 時間以上あいた（キャッシュが切れた直後）ときは L = 10 万トークン。`timestamp` が読めないときは続いている扱い。判定は会話ログの時刻と現在時刻の差で行い、`prompt_cache` は見ない（`prompt_cache` は有効期限を渡さないため）
- **20 万トークンの根拠（実測）**: 作業者の手渡し 17 組（Opus 5.5、[#1799 のコメント](https://github.com/oratta/claude-harness/issues/1799#issuecomment-7120074012)）で、手渡しが元を取れる残り往復数は、前任の文脈 10 万で 55、15 万で 25、22 万で 14。この 3 点は「損益分岐の往復数 = 230 万 ÷（今の文脈 − 5.8 万）」にほぼ乗る（5.8 万は後任が作業に戻れた文脈の中央値）。残りを「次の依頼 1 回分 = 約 16 往復」に決め打ちすると、線は約 20 万トークンになる
- **10 万トークンの根拠（見積もり）**: 実測ではない。キャッシュが切れると今の文脈を全部、入力の 2 倍の単価で書き直すので、後任の大きさ 5.8 万をはっきり上回れば再起動が安い、という考えで余裕を持たせて置いた値
- **限界**: 16 往復は依頼の重さでぶれる。実測は Opus 5.5 のサブエージェントのもので、Fable のメイン会話では未測定。引き継ぎの取りこぼしの費用は入っていない。キャッシュが続いているときの得は小さい（手渡し全部で総費用の約 1%）ので、黄色になっても急いで再起動する必要はない。残量 0%（自動圧縮が走る位置）は賢さが落ちやすい線で、この線はコストの線。2 本は別のものとして読む
- **出ないとき**: 会話ログが無い・読めない・assistant の usage が無い、`remaining_percentage` が渡されないときは線だけを出さず、`Context N%` はこれまでどおり出る。旧表示の「N往復以上続くなら再起動が得」（式 N = 20B / (C − B)）は、再起動後の読み直し（実測で中央値 11 往復・0.46 ドル）を数えておらず、実測より 3〜4 倍早く出すぎるので廃止した
- **設定**: 消したいときは `STATUSLINE_RESTART_BREAKEVEN=0`。線のトークン数は `STATUSLINE_RESTART_LINE_TOKENS`（既定 200000）と `STATUSLINE_RESTART_LINE_EXPIRED_TOKENS`（既定 100000）で上書きできる

`Session` は、このセッションのメイン会話と、このセッションが立ち上げたサブエージェントを合算した API 換算コスト。Claude Code がステータスラインに渡す `cost.total_cost_usd`（セッション内のすべての API 呼び出しを定価で見積もった値）をそのまま円に換算している。`/clear` で 0 に戻る。30日の数字は ccusage がログから計算したものなので、料金表の違いで両者は多少ずれることがある。為替は30日コストの背景更新が保存したレートを読むだけで、まだ無ければ USD（`Session $1.23`）で出す。

## バーの読み方

普通の使用量バーは「どれだけ使ったか」しか分からない。25% 使っていても、それが週の初日なのか最終日なのかで意味が正反対になる。このバーは**クォータの消化率と、その窓の時間の経過率を同じ1本に重ねる**。

```
▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂
■■■■□□□□□□□□□□□□   ← セルの背景色 = クォータ消化率（バー本体）
▔▔▔▔▔░░░░░░░░░░░   ← セル下端 1/8 の細線 = 日程消化率（今どこまで来たか）
        25%/29%    ← 分子 = クォータ消化率、分母 = 日程消化率（＝細線の先端）
```

- **細線がバーより先に伸びている** → 日程が先行している。まだ余裕がある
- **バーが細線を追い越している** → リセット前に枯れるペース

色もこの比で決まるので、見た目と意味が食い違わない:

| バーの色 | 条件 | 意味 |
|---|---|---|
| 緑 | 消化率 ÷ 日程消化率 < 85% | 日程どおりかそれより余裕がある |
| 黄 | 85% 以上 | 日程に対して少し先行して使っている |
| 赤 | 100% 以上 | リセットまで持たないペース |

日程が取れない 5h 窓（セッション頭で一気に使うのが普通なので、経過率と比べても意味がない）だけは、残量の絶対値（50% / 80%）で色を決め、分母も出さない。

## 導入

```
/statusline:setup
```

`scripts/statusline.sh` と `scripts/statusline-codex.py` を `~/.claude/` にコピーし、`~/.claude/settings.json` の `statusLine` をそこに向ける。既存の `statusLine` があれば置き換え前に確認し、`settings.json` はバックアップを取る。

- `/statusline:setup --dry-run` — 何が変わるかだけ表示する
- `/statusline:setup --uninstall` — `settings.json` から `statusLine` を外す

プラグイン本体を直接指さずコピーを配るのは、marketplace dir がプラグイン自動更新で再 clone されるため。そこを settings.json から指すと、更新のたびに色や幅の調整が消える。

プラグインを更新したあとのコピーの扱いは、手を入れたかどうかで分かれる。`/statusline:setup` はコピーした内容のハッシュを `~/.claude/.statusline-installed` に記録し、セッション開始時（statusline プラグインの SessionStart フック）にコピーをこの記録とプラグインの本体と比べる。

- 手を入れていない（記録どおり）コピーは、黙って新しい版に置き換わる
- 手を入れたコピーは上書きしない。プラグインが新しい版になっていれば（配った版から本体が変わっていれば）、代わりにステータスラインの 1 行目の末尾に `更新あり /statusline:setup` が出る。手を入れただけでプラグインがまだ更新されていなければ何も出ない。`/statusline:setup` を打ち直すと新しい版になり（元のコピーは `.bak-<timestamp>` に残る）、表示もすぐ消える
- この仕組みより前に入れたコピーは記録が無いので、手を入れたものとして扱う。印を読めない古いコピーではステータスラインに出せないので、セッション開始時に同じ案内が出る。一度 `/statusline:setup` を打ち直せば、以後は自動で揃う

自動の置き換えは、いまインストールされている版のプラグインから起動したセッションでだけ行う。`claude --plugin-dir` で開発中の版を読み込んだセッションと、プラグイン更新より前から開いている古い版のセッションでは何もしない（古い版のセッションで新しいコピーを巻き戻さないため）。

### 本体のセッションコストの記録

描画のたびに、Claude Code 本体が渡すセッションコスト（`cost.total_cost_usd`）を
`${CLAUDE_CONFIG_DIR:-~/.claude}/.session-cost/<セッション ID>` に書き残す（1 セッション 1 ファイル・1 行で、最初の観測と最後に値が変わった観測の時刻と値を持つ）。値が前回と同じ描画では書かない。表示は変わらず、`STATUSLINE_SESSION_COST=0` で表示を消していても記録は書く。400 日より古い記録は、新しい記録ファイルを作る描画で消す。

この記録は cost-ledger プラグインが読み、自前の単価表で計算した額と比べて、単価表のずれを `/cost` の出力で知らせるのに使う。記録はコピー先のスクリプトが書くので、コピーが新しい版になってから記録が始まる（手を入れていないコピーはセッション開始時に自動で揃う。手を入れたコピーと記録の無い古いコピーは `/statusline:setup` の打ち直しが要る）。

### 前提

| | 必須 | 無い場合 |
|---|---|---|
| `jq` | ○ | 動かない |
| Pro / Max プラン | | レートリミットの行（3〜4行目）が出ない。Claude Code が入力 JSON に値を渡さないため |
| `bunx` または `npx` | | 2行目の API 換算コストが出ない |
| `dev-workflow` プラグイン | | `Fable` セグメントと複数アカウント表示が出ない（後述） |

### Fable セグメントについて

Fable の週次消化率は Claude Code がステータスラインに渡してくれないので、`~/.claude/.usage-snapshot` から読む。このファイルを書いているのは同じ marketplace の **`dev-workflow` プラグイン**（`scripts/usage-probe.sh` を SessionStart フックで実行し、OAuth の usage API を叩く）。

`dev-workflow` を入れていない、あるいは snapshot が6時間以上古い場合は Fable セグメントを黙って省く。

逆方向に、このステータスラインは、値が前回書いたものから変わった描画で、受け取った 5 時間枠と全体の週次を、起動アカウント別の記録 `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.usage-sessions/<アカウント鍵>.json`（`USAGE_SESSIONS_DIR` で上書き可）に書き出す。アカウント鍵は `CLAUDE_SECURESTORAGE_CONFIG_DIR`（下記）が未設定なら `default`、設定されていれば Keychain のサービス名の末尾と同じ 8 桁で、レジストリや snapshot の `active` からは決めない（別アカウントの値を取り違えないため）。`dev-workflow` の残量モードの判定・アカウント選択・複数アカウント表示の非 active 行はこの記録を主な情報源にし、usage API の snapshot は Fable 週次と記録の無いアカウントの補助に使う。記録の `observed_at` は値を新しく受け取った時刻で、セッションごとに前回書いた値を記録ディレクトリ内の `.sessions/`（session_id を JSON 文字列として引用符付きのまま sha256 した先頭 16 桁のファイル、7 日より古いものは書き込みのついでに消す）に覚え、前回と同じ値の描き直しでは書かない（止まっているセッションの古い値が、別セッションの新しい値を新しい時刻で潰さないため）。書けなかったときは黙って諦め、表示は変えない。サーバーが 5 時間枠を返さない描画でも週次の値があれば記録を書き、`five_hour_pct` と `five_hour_resets_epoch` は `null` にする（0 にはしない）。

あわせて、5h か 7d の使用率と空でない `session_id` がある既定アカウントの描画では、`${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.rate-limit-snapshot` に rate snapshot を書く。`CLAUDE_SECURESTORAGE_CONFIG_DIR` が非空のセッションでは書かない。JSON は `ts`、`observed_at`、`written_at`、`obs_sig`、`host`、`storage_binding`、`session_id`、`five_hour_pct`、`five_hour_resets_at`、`seven_day_pct`、`seven_day_resets_at` を持つ。`ts` と `observed_at` は同じ観測時刻で、枠値・`storage_binding`・`session_id` が変わらない再表示では進まない。`written_at` は書込時刻。そのセッションが受け取った値が前回と変わらない描き直しは、ほかのセッションが書いた中身（値・観測時刻・出所）を残し、`written_at` だけを進める（止まっているセッションの古い値が、新しい値を戻さないため。共有ファイルも同じ本文になる）。前回値は上の `.sessions/` の記憶を使うので、7 日を超えて待機したセッションには効かないことがある。ファイルが無い・壊れている・`storage_binding` か `account_id` が違うときは、自分の値を書く。`session_id` は入力値をそのまま保存し、`host` は `hostname -s` の英数字・`.`・`_`・`-` 以外を文字ごとに `_` に置き換える。`$HOME/.claude.json` の `oauthAccount.accountUuid` が有効な場合だけ `account_id` も含む。欠けた任意の枠値は `null` とし、キーは省かない。`five_hour_pct` の `null` は、その観測に 5 時間枠が無かった（欠測）ことを表し、使用率 0 ではない。これは読み手との契約で、読み手は `null` を判定にも表示にも 0 として使わず、同じ snapshot の週次の値は読む。書込は同じディレクトリの一時ファイルから原子的に置き換える。

共有先を設定すると `<共有先>/<host>.json` にローカルと同じ JSON を書く。共有先は次の順で最初に定まったものを使う。(1) `CLAUDE_RATE_SHARE_DIR` が定義されていればその値（前後の空白は除く。空文字や空白だけなら共有を無効にする）、(2) 旧名の `FLATMATE_RATE_SHARE_DIR`（互換。主は `CLAUDE_RATE_SHARE_DIR`。同じく空文字や空白だけなら無効）、(3) `CLAUDE_RATE_SHARE_CONF`（既定 `$HOME/.claude/rate-share`）の先頭の非コメント・非空行、(4) 旧名の `FLATMATE_RATE_SHARE_CONF`（互換。主は `CLAUDE_RATE_SHARE_CONF`。既定 `$HOME/.claude/flatmate-rate-share`）の先頭の非コメント・非空行。(3) の設定ファイルが無いか有効な行が無いときだけ (4) を読む。環境変数・設定ファイル由来のパスは前後空白を除き、先頭の `~` を HOME に展開する。共有先に書けなくてもローカルの保存と表示は続く。

writer の `CLAUDE_CONFIG_DIR` を非既定にして保存先を変える場合、reader 側の `RATE_GUARD_SNAPSHOT` を同じファイルに合わせる必要がある。

共有先の名前を旧名から新名へ移すときの注意: 連携先の reader が旧名だけを読む間に新名（`CLAUDE_RATE_SHARE_DIR` か `CLAUDE_RATE_SHARE_CONF`）だけに移すと、reader が追従できない。新旧を同じ共有先に揃える（旧名を残すか、新旧に同じパスを書く）。連携先が新名に対応してから旧名を消す。

## 複数アカウントを並べて表示する

`CLAUDE_SECURESTORAGE_CONFIG_DIR` を設定すると、`CLAUDE_CONFIG_DIR`（設定・履歴・プラグイン）を共有したまま Keychain の認証情報だけを別枠にできる。この仕組みで複数の Claude アカウントを使い分けている場合、アカウントごとにレートリミットを 2 行ずつ並べられる。

```
▸ Claude A  5h      ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂   55%          ~4h 12m
▸ Claude A  7d All  ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂   82%/74%   Fable ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂   94%   ~2d 3h
  Claude B  5h      ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂    3%
  Claude B  7d All  ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂    1%/0%    Fable ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂    0%   2h前
```

行頭の `▸` が**いま使っているアカウント**。その行の label は他の行より明るく描く。

**Codex 表示が無効なら、アカウントレジストリを作らないかぎり、Claude の表示も挙動も変わらない。** レジストリが無ければ既定アカウント 1 つとして扱われ、出力は 1 バイトも変わらない（左端のラベル列も出ない）。

### レジストリの作り方

登録先は `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/accounts.json`（`CLAUDE_ACCOUNTS_FILE` で上書き可）。`dev-workflow` の `accounts.sh` で操作する:

既定アカウントを使っているなら、先に `CLAUDE_SECURESTORAGE_CONFIG_DIR` を設定していないシェルで登録する。`add` を先に実行すると登録簿の順が `b`、`a` になる。既定アカウントを登録しないままだと、その使用量は `b` のものとして扱われる:

```bash
SCRIPTS=~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/dev-workflow/scripts

# 既定アカウントのシェル（CLAUDE_SECURESTORAGE_CONFIG_DIR 未設定）で、b を足す前に
env -u CLAUDE_SECURESTORAGE_CONFIG_DIR "$SCRIPTS/accounts-init.sh" --id a --label A

# 新しいアカウントを足す（認証情報の置き場所 ~/.claude-accounts/b を作って登録し、ログインするコマンドを 1 行出す）
$SCRIPTS/accounts.sh add b --label B
# 出力された CLAUDE_SECURESTORAGE_CONFIG_DIR=... claude をそのまま実行し、起動後に /login する

$SCRIPTS/accounts.sh list     # 登録の一覧
```

置き場所の基点は `CLAUDE_ACCOUNTS_HOME`（絶対パス）で変えられる。`securestorage` には `CLAUDE_SECURESTORAGE_CONFIG_DIR` の**実値をそのまま**書き出す必要がある。末尾スラッシュや `~` 展開が 1 文字でも違うと、Claude Code 本体にとっては別の Keychain 項目になり、そのアカウントの残量が取れなくなる。`add` は作ったディレクトリの絶対パスをそのまま書くので、パスを書き写す必要は無い。

すでに別の場所で使っているアカウントを登録するときは、**そのアカウントのシェルで** `accounts-init.sh` を実行する。居るシェルの実値をそのまま書き出す。上で登録した `a` と重ならない id を使う:

```bash
# 既存のアカウントのシェルで（CLAUDE_SECURESTORAGE_CONFIG_DIR はそのアカウントの値のまま）
SCRIPTS=~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/dev-workflow/scripts
"$SCRIPTS/accounts-init.sh" --id c --label C
```

登録簿は次の形になる（参照用）:

```json
{
  "schema": 1,
  "accounts": [
    { "id": "a", "label": "A", "securestorage": null },
    { "id": "b", "label": "B", "securestorage": "/Users/example/.claude-accounts/b" }
  ]
}
```

| フィールド | 規則 |
|---|---|
| `id` | 英数字とハイフン、1〜32 文字。全スロットで一意。snapshot のキーになる |
| `label` | 左端に `Claude <label>` と出す短いラベル。省略すると `id` を使う。`<label>` の部分が表示幅 8 桁（全角 4 文字）を超えると切り詰める（`Claude ` は切らない）。全角でも列は揃う |
| `securestorage` | そのアカウントの `CLAUDE_SECURESTORAGE_CONFIG_DIR` の値。`null` / 空文字は既定アカウント |
| `enabled` | 省略可。`false` と書いたアカウントは「オフ」になる（下の「使っていないアカウントをオフにする」）。省略・`true` はオン。`"false"` や `0` のような `false` 以外の値もオンとして読む |

トップレベルは必ずオブジェクト（裸の配列は不正）。`id` を欠くスロット・重複した `id`・9 個目以降のスロット・`label` や `securestorage` に制御文字（タブや改行）を含むスロットは黙って捨てる。ファイル全体が壊れていれば既定アカウント 1 つに縮退するだけで、ステータスラインは止まらない。

### 使っていないアカウントをオフにする

解約したアカウントなど、当面使わないアカウントは、登録を消さずに `accounts.sh off <id>` でオフにする:

```bash
~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/dev-workflow/scripts/accounts.sh off b
```

オフのアカウントも登録簿のスロットであり続けるので、登録できる 8 個の上限には数えられる（枠を空けるには `accounts.json` の要素を手で消す）。オフのアカウントは、ステータスラインから消え、`dev-workflow` の起動時の自動選択（`cld`）の候補から外れ、使用量の取得もされない。

表示するアカウントが 1 つだけになると、左端の名前と `▸` も出ない 1 アカウントの表示に戻る。

```
5h      ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂   55%          ~4h 12m
7d All  ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂   82%/74%   Fable ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂   94%   ~2d 3h
```

戻すときは `accounts.sh on <id>` を実行する。認証情報と、それまでに記録された使用量は残っているので、登録をやり直す必要は無い（書き換える前の登録簿は `accounts.json.bak` に 1 世代だけ残る。`accounts-init.sh` で同じ id を登録し直しても `enabled` は消えない）。オフのアカウントがいま使っているアカウントになっているセッション（`CLAUDE_SECURESTORAGE_CONFIG_DIR` を手で設定して起動した場合のほか、オフにした既定アカウントへ `cld` の自動選択が縮退して起動した場合、起動したあとでそのアカウントをオフにした場合）では、そのアカウントは消さずにライブ値で描く（他のアカウントがオンなら複数アカウントの表示になる）。

### 表示の読み方（複数アカウント時）

サーバーが 5 時間枠を返さないアカウントは `5h` の行を出さず、`7d All` の行だけを描く。経過時間やリセット権の区画もその行に付く。5 時間も週次も無い active の行だけが `取得待ち` になる。5 時間枠がまた返るようになれば、そのまま元の 2 行に戻る。

- **いま使っているアカウント**は行頭に `▸` が付き、label が通常の明るさになる。値は Claude Code から渡るライブ値で描き、Fable セグメントには従来どおり 6 時間の鮮度ゲートが効く
  - 記号と明るさの両方で示すのは、片方が落ちる環境があるため。スクリーンショットやログに貼ると色（明るさ）が失われ、フォントに `▸` が無い端末では記号が豆腐になる。どちらか一方でも残れば、どちらのアカウントの数字を見ているかは分かる
  - 記号を差し替えるなら East Asian Width が Neutral のものにすること（`▹` U+25B9 / `›` U+203A など）。`▶` `●` `◆` `·` はいずれも Ambiguous で、曖昧幅を全角にする設定の端末では `▸` の行だけ 1 桁右にずれ、その差が label 以降のすべての列に伝播する
- **それ以外のアカウント**は行頭が半角スペース 2 つになり、そのアカウントのセッション記録（上記の `.usage-sessions/`）と snapshot の値のうち、同じ窓なら取得時刻の新しい方（等しい・片方無しなら大きい方）・窓が違えばリセット時刻が後の方で描き（全体の週次はリセット時刻が 1 時間を超えてずれたら、記録のリセット時刻がまだ来ていない限り記録の方）、行末に採った値の取得時刻からの経過時間（`2h前`）を添える。リセット時刻を過ぎた値も 0% に読み替えず、そのまま描く。こちらには鮮度ゲートを効かせない。使っていないアカウントは OAuth トークンが期限切れで更新できないのが普通で、ゲートを効かせると 6 時間後に行が消えてしまうため
- 値がまだ一度も取れていないアカウントは行を出さない
- オフのアカウント（`"enabled": false`）は、値があっても無くても行を出さない。名前列の幅や複数アカウント表示の判定にも数えない（いま使っているアカウントを除く）
- リセット時刻を過ぎた窓は、日程分母（`82%/74%` の右側）と残り時間を出さない

いま使っているアカウントの判定は、`CLAUDE_SECURESTORAGE_CONFIG_DIR` から導出した Keychain のサービス名と一致するスロットを探し、見つからなければ snapshot が記録している値、それも無ければ最初のスロット、の順に決める。環境変数が未設定のときは「既定アカウント」を指しているものとして扱うので、`securestorage` が `null` のスロットがあればそこに一致する。ステータスラインのサブプロセスに環境変数が渡るかは Claude Code 側の実装に依存するため、snapshot へのフォールバックを併せ持っている。

## カスタマイズ

`~/.claude/statusline.sh` を直接編集してよい（手を入れたコピーはプラグイン更新で自動では上書きされず、プラグインが新しい版になると 1 行目の末尾に `更新あり /statusline:setup` が出る。`/statusline:setup` を再実行すると上書きされ、`.bak-<timestamp>` が残る）。環境変数でも変えられる:

| 変数 | 既定 | 効果 |
|---|---|---|
| `STATUSLINE_BAR_WIDTH` | `16` | バーのセル数 |
| `STATUSLINE_BAR_GLYPH` | `▂` | 日程線の太さ。細い順に `▁` `▂` `▃` `▄` |
| `STATUSLINE_PROMPT_CACHE` | `1` | `0` でプロンプトキャッシュのヒット率表示を止める |
| `STATUSLINE_RESTART_BREAKEVEN` | `1` | `0` で `Context N%` の隣の `（cost limit M%）` の線を止める |
| `STATUSLINE_RESTART_LINE_TOKENS` | `200000` | キャッシュが続いているときの線のトークン数 |
| `STATUSLINE_RESTART_LINE_EXPIRED_TOKENS` | `100000` | キャッシュが切れた直後（最後の応答から 1 時間以上）の線のトークン数 |
| `STATUSLINE_API_PACE` | `1` | `0` で API 換算コスト表示を止める |
| `STATUSLINE_SESSION_COST` | `1` | `0` でセッションコスト表示を止める |
| `STATUSLINE_CURRENCY` | `JPY` | API 換算コスト（30日・セッションとも）の通貨。`USD` なら為替変換なし |
| `CLAUDE_CONFIG_DIR` | `~/.claude` | 設定ディレクトリ |

色を変えたい場合はスクリプト先頭付近の `C_EMPTY_N`（未消化部分）・`C_TRACK_N`（日程線）と `usage_color_num()` の返す色番号（256色パレット）を書き換える。

## 動作環境

macOS と Linux。`stat` / `date` は BSD 系と GNU 系の両方にフォールバックする。表示には 256 色と Unicode ブロック文字（`▂`）を出せるターミナルが要る。

## テスト

```bash
bats plugins/statusline/tests/
python3 -m pytest plugins/statusline/tests/
```

`statusline.bats` は 1 スロット時の退行ガード、`statusline-multi-account.bats` は複数スロットの描画と `origin/main` 版との出力バイト一致の検証。`statusline-rate-snapshot.bats` と `test_rate_snapshot_writer.py` は writer の保存契約を検証する。`statusline-session-cost-record.bats` は本体のセッションコストの記録（書く条件・書かない条件・表示を変えないこと）を検証する。`statusline-copy-update.bats` はコピーの自動更新（`install.sh` の記録、SessionStart フックの置き換え・上書きしない条件・動く場所、1 行目の `更新あり`）を検証する。

## Codex の利用上限

Codex CLI に ChatGPT アカウントでログイン済みなら、Claude アカウントの下に `Codex A` を1行追加する。名前の `A` は、`accounts.json` のトップレベルに `"codex": {"label": "X"}` と書くと `Codex X` に変わる（空でない文字列で、表示幅 8 桁まで。書かない・不正な値なら `A`）。`CODEX_HOME`（既定 `~/.codex`）の `auth.json` を使う CLI アカウントが対象。別のアカウントでログインしているアプリや、Keychain のみの認証・API キーだけの認証は対象外。

```text
▸ Claude A  5h       …
▸ Claude A  7d All   …
  Claude B  5h       …
  Claude B  7d All   …
  Codex A   7d All   ▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂▂  45%/60%  ~2d 19h  0m前
```

表示例の値はダミー。バー・色・日程線は Claude と共通で、通常 Codex 枠の返却された期間だけを表示する。週間枠しか無ければ5時間枠は作らない。複数の期間があれば同じ行に並べる。Spark の別枠は含めない。

Python 3 helper が [Codex App Server](https://learn.chatgpt.com/docs/app-server) の `account/rateLimits/read` で取得する。描画は `${CLAUDE_CONFIG_DIR:-~/.claude}/.statusline-codex` のキャッシュを読み、180秒経過後の描画でバックグラウンド更新を開始する。失敗後は60秒待って再試行する。取得できない間は前回値に取得時刻からの経過時間を添え、初回は `取得待ち`。認証ファイルが変わると旧アカウントのキャッシュを無効化する。認証情報や生の応答はキャッシュへ保存しない。

- `STATUSLINE_CODEX=0`: Codex 行・取得を無効化（`codex.enabled` のオフの設定より優先する）
- `STATUSLINE_CODEX_BIN`: Codex CLI の実行ファイルを指定（既定 `codex`）
- `CODEX_HOME`: 表示する CLI の設定・認証ディレクトリ

`accounts.json`（`CLAUDE_ACCOUNTS_FILE`、未設定なら `${CLAUDE_CONFIG_DIR:-~/.claude}/accounts.json`）のトップレベルに `"codex": {"enabled": false}` を書くと Codex がオフになり、Codex 行は出なくなり、名前列の幅にも数えない。オフのあいだは Codex CLI を起動せず、キャッシュも読み書きしない（Codex にログインしていなくても同じ）。オフになるのは値が JSON の `false` のときだけ。戻すときは `codex` のキーを消すか `enabled` を `true` にする。develop とレビューでの扱いは `plugins/dev-workflow/README.md`。

起動直後に Claude のライブ値がまだ無い場合も、複数アカウントなら使用中のアカウントを `▸ Claude A  取得待ち` のように示す。snapshot の値でライブ値を補完しない。

### リセット権の有効期限

Codex 行と Claude のアカウントの行の末尾に `リセット3回・最短あと3日21h` のように、リセット権の残数と取得できた権利の最短有効期限を表示する。期限まで3日以内は黄色、24時間以内は赤色。期限が取れないときは `期限不明`、期限を過ぎているときは `期限経過（更新待ち）` と表示し、欠測を0回として扱わない。通常の利用枠のリセット時刻とは別の情報。

- Codex: 失敗時は前回取得時刻を維持する。権利の使用は行わず、`account/rateLimits/read` の `rateLimitResetCredits` を同じキャッシュに保存して表示する。キャッシュには権利IDを保存しない。
- Claude: `usage-probe.sh` が書く snapshot（`.usage-snapshot`）の `accounts.<id>.reset_grants` から読み、そのアカウントの最後の行（7d の行、無ければ 5h の行）に出す。一時停止中（`paused` が `true`）の権利と残数0の権利は数えない。値の出どころは非公開の呼び方（`cedar_ember=1` を付けた使用量の取得）で、予告なく変わりうる。取得に失敗しているあいだは `reset_grants` が snapshot から消えるため、区画も消える（古い値を出し続けない）。
