# usage-account-registry Delta

## MODIFIED Requirements

### Requirement: アカウントレジストリの所在と形状
使用量観測の対象となる Claude アカウントは、レジストリファイル `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/accounts.json`（環境変数 `CLAUDE_ACCOUNTS_FILE` で上書き可能）に定義されなければならない（SHALL）。`CLAUDE_SECURESTORAGE_CONFIG_DIR` を使う運用の前提が「`CLAUDE_CONFIG_DIR` は共有する」ことであるため、レジストリは `CLAUDE_CONFIG_DIR` 配下に置く。

レジストリのトップレベルは**オブジェクト**でなければならず（SHALL）、次の形状に固定する。トップレベルが裸の配列であってはならない（MUST NOT）:

```json
{
  "schema": 1,
  "accounts": [
    { "id": "a", "label": "A", "securestorage": null },
    { "id": "b", "label": "B", "securestorage": "/Users/example/.claude-b" }
  ],
  "codex": { "enabled": false, "accounts": [{ "id": "work", "label": "Work", "home": "/tmp/codex-work" }] }
}
```

- `schema`: 整数。省略時は `1` とみなす
- `accounts`: スロットの配列（必須）
- `codex`: Codex の設定のオブジェクト（任意）。`codex.enabled` が JSON の `false` のとき Codex は「オフ」で、意味は要件「Codex を codex.enabled でオフにできる」に従う。`accounts` のスロットとは独立で、スロットの配列には何も加えない。このキーを足しても `schema` は `1` のまま変えない
- `codex.accounts`: Codex の登録アカウントの配列（任意）。形状と起動時の読み方は要件「Codex の起動アカウントを登録する」に従う。Claude の `accounts` 配列とは別に扱い、`schema` は `1` を保つ
- スロットの `id`: snapshot のキーになる識別子。`^[A-Za-z0-9-]{1,32}$` に一致しなければならない（SHALL）
- スロットの `label`: statusline に表示する短いラベル。省略時は `id` を用いる。**端末上の表示幅**（East Asian Width が W / F の文字を 2 桁と数える）が 8 を超える場合は 8 桁に切り詰める（SHALL）。全角 4 文字ぶんにあたる。文字数ではなく表示幅で扱うのは、日本語のラベル（`仕事` など）でも列が揃うようにするため。切り詰めはスロットを捨てる扱いにはしない（長すぎる label は表示上の行き過ぎであって、そのアカウントの行を消すほどの問題ではない）
- スロットの `securestorage`: そのアカウントの `CLAUDE_SECURESTORAGE_CONFIG_DIR` の値。`null` または空文字は既定アカウント（`CLAUDE_SECURESTORAGE_CONFIG_DIR` 未設定の状態）を意味する
- スロットの `enabled`: 真偽値。省略時は `true` とみなす。`false` のスロットは「オフ」で、意味は要件「スロットを enabled でオフにできる」に従う。このフィールドを足しても `schema` は `1` のまま変えない（省略時の意味が従来と同じで、古い読み手は未知のキーとして読み飛ばすため）

`codex` の読み取りが扱う入力の守備範囲は、要件「Codex を codex.enabled でオフにできる」に従う。

`accounts` を読む処理は、`codex` を含む未知のトップレベルのキーを無視しなければならない（SHALL）。`accounts-init.sh` は文書を読んで書き戻すとき、`codex` を含むトップレベルのキーを消してはならない（MUST NOT）。

スロットの順序は宣言順を保たなければならない（SHALL）。リポジトリはレジストリの雛形または生成手段（コマンドか README の手順）を提供しなければならない（SHALL）。実ファイル自体はリポジトリに含めない。

#### Scenario: 複数スロットを読む
- **WHEN** `{"schema":1,"accounts":[{"id":"a","label":"A","securestorage":null},{"id":"b","label":"B","securestorage":"/tmp/cb"}]}` を与えて読み取り処理を実行する
- **THEN** 宣言順に 2 つのスロットが得られ、それぞれ `id` / `label` / `securestorage` を保つ

#### Scenario: 環境変数でレジストリの場所を上書きする
- **WHEN** `CLAUDE_ACCOUNTS_FILE` に別のパスを設定して読み取り処理を実行する
- **THEN** `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/accounts.json` ではなく、指定されたパスのレジストリが読まれる

#### Scenario: CLAUDE_CONFIG_DIR に追随する
- **WHEN** `CLAUDE_CONFIG_DIR` を一時ディレクトリに設定し、`CLAUDE_ACCOUNTS_FILE` を設定せずに読み取り処理を実行する
- **THEN** レジストリは `$CLAUDE_CONFIG_DIR/accounts.json` から読まれ、`$HOME/.claude/accounts.json` は読まれない

#### Scenario: トップレベルが配列なら不正として扱う
- **WHEN** トップレベルが裸の配列 `[{"id":"a"}]` のレジストリを与えて読み取り処理を実行する
- **THEN** 不正なレジストリとして扱われ、既定アカウントを指すスロットが 1 つだけ得られる

#### Scenario: enabled を書いたスロットを読む
- **WHEN** `{"schema":1,"accounts":[{"id":"a","label":"A","securestorage":null},{"id":"b","label":"B","securestorage":"/tmp/cb","enabled":false}]}` を与えて読み取り処理を実行する
- **THEN** 宣言順に 2 つのスロットが得られ、`a` はオン、`b` はオフとして読まれる

#### Scenario: codex を書いたレジストリのスロットは変わらずに読まれる
- **WHEN** `{"schema":1,"accounts":[{"id":"a","label":"A","securestorage":null}],"codex":{"enabled":false}}` を与えて読み取り処理を実行する
- **THEN** スロットは `a` の 1 つだけが得られ、`codex` はスロットとして数えられない

#### Scenario: accounts-init.sh は codex を消さない
- **WHEN** `"codex": {"enabled": false}` を持つレジストリに対して `accounts-init.sh --id a --label A2` を実行する
- **THEN** `a` の `label` は `A2` に変わり、トップレベルの `codex` は `{"enabled": false}` のまま残る

### Requirement: Codex を codex.enabled でオフにできる
レジストリのトップレベルの `codex.enabled` が JSON の `false` であるとき、Codex は「オフ」として扱わなければならない（SHALL）。`codex` が無い、オブジェクトでない、`enabled` が無い、`true`、真偽値でない値（文字列の `"false"`、数値の `0`、`null` など）のときはオンとする。レジストリが無い・読めない・トップレベルが配列のときもオンとする。オフにするのは利用者が明示したときだけにし、書き損じで Codex が黙って止まらないようにするため。オフになる条件は `false` との一致 1 つのままにし、`false` 以外の書き損じを検出して報告することはこの要件の範囲外とする。

**守備範囲（`codex` の読み取りが扱う入力）。** 入力の出どころは、手で編集した `accounts.json`、`accounts-init.sh` と `accounts.sh` の出力に限る。拾いたい誤りは「止めるつもりで書いたのに Codex が止まらない」ことではなく、「止めるつもりが無いのに Codex が黙って止まる」ことである（後者は無言でレビューや投げ先が外れ、気づきにくい）。そのため、オフになる条件は `false` との一致 1 つだけにする。通ることを許す入力（オンと読む）の例は、`"codex"` の欠落、`"codex": false`、`"enabled": "false"`、`"enabled": 0`、`"enabled": null`、壊れた JSON、トップレベルが配列のレジストリ。これらを検出して報告したり、オフと解釈したりしない。書き損じの形が新しく見つかるたびに判定を増やして防ぎ切ることは、この変更の完了条件にしない。書き損じた場合も、Codex が利用可能なら通常の行が残る。

`codex.enabled` は Codex の提供元全体に対する設定である。起動コマンド用の登録アカウントには別に `codex.accounts[].enabled` を持てるが、個別のオンで提供元全体のオフを覆してはならない（MUST NOT）。オフの意味は次のとおり（SHALL）:

- `cdx` / `sbscllm` は Codex の全登録アカウントを候補から外し、その起動用の使用量取得を行わない（`subscription-cli-launch` capability）
- develop の投げ先の自動選択は Codex を候補にしない（`dev-workflow-develop` capability）
- pr-review-gate の従来モードは、full でも Codex を試さない（`dev-workflow-pr-review-gate` capability）
- ステータスラインは Codex の行を出さず、使用量を取得しない（`statusline-multi-account-usage` capability）

読み取りは次の 2 つの実装が行い、どちらも同じ意味で `codex.enabled` を読まなければならない（SHALL）。`plugins/dev-workflow/scripts/usage_view.py` の `read_codex_enabled`（`codex-develop.py` と、CLI の `--codex-enabled`、すなわち pr-review-gate の G が使う）と、`plugins/statusline/scripts/statusline-codex.py`（他プラグインのスクリプトを実行時に読まないため、自分で実装する）。登録簿の場所は要件「アカウントレジストリの所在と形状」に従う。

`usage_view.py --codex-enabled` は、`on` か `off` のどちらか 1 行だけを標準出力に出し、常に exit 0 で終わらなければならない（SHALL）。

#### Scenario: false だけがオフになる
- **WHEN** `codex.enabled` が `false`、`true`、省略、文字列 `"false"`、数値 `0`、`null` の 6 つのレジストリと、`codex` がオブジェクトでないレジストリ（`"codex": false`）を順に与えて読み取り処理を実行する
- **THEN** `codex.enabled` が `false` のレジストリだけがオフと読まれ、残りの 6 つはオンと読まれる

#### Scenario: 設定が無い環境はオン
- **WHEN** レジストリのファイルが無い環境、壊れた JSON、トップレベルが裸の配列のレジストリのそれぞれで読み取り処理を実行する
- **THEN** どれもオンと読まれる

#### Scenario: CLI は on か off を 1 行出す
- **WHEN** `codex.enabled` が `false` のレジストリと、`codex` の無いレジストリのそれぞれで `usage_view.py --codex-enabled` を実行する
- **THEN** 前者は標準出力が `off` の 1 行、後者は `on` の 1 行で、どちらも exit 0 になる

#### Scenario: statusline の読み取りも同じ意味になる
- **WHEN** 上の 6 つの `codex.enabled` の値を `statusline-codex.py` に順に与える
- **THEN** `false` のときだけオフと読まれる

## ADDED Requirements

### Requirement: Codex の起動アカウントを登録する
起動コマンド用の Codex アカウントは `accounts.json` の `codex.accounts` に宣言順の配列として登録しなければならない（SHALL）。各要素は provider 内で一意の `id`、`CODEX_HOME` に使う絶対パス `home`、任意の `label`・`enabled` を持つ（SHALL）。id・label の文字の条件は Claude の登録操作と同じとする。認証情報を登録簿に書いてはならない（MUST NOT）。既存の `codex.label` と未知のキーを保つ（SHALL）。

#### Scenario: Claude と Codex は同じ id でも区別できる
- **WHEN** Claude の `accounts` と `codex.accounts` に、それぞれ id `a` を登録する
- **THEN** `claude:a` と `codex:a` は別のアカウントとして読まれ、Claude のスロット数・順序・active 判定は変わらない

#### Scenario: Codex の二つのホームを登録する
- **WHEN** `codex.accounts` に `work` と `personal` の別の絶対パスの home を登録する
- **THEN** 起動候補には宣言順に両方が現れ、それぞれ自分の home と対応する

### Requirement: Codex の登録アカウントだけを起動候補にする
`cdx` / `sbscllm` は `codex.accounts` の有効な要素だけを Codex の起動候補としなければならない（SHALL）。未登録の `current` を暗黙に追加してはならない（MUST NOT）。不正な id・home、重複 id の後の要素は除き、理由を診断できるようにする（SHALL）。配列不在・不正・空なら候補なしとする（SHALL）。既存の `headroom.compute`、develop、statusline の `current` の列挙は変えない（MUST NOT）。

**守備範囲（登録候補の検査）。** 入力元は手編集または `accounts.sh` で作られた `accounts.json` の `codex.accounts` である。防ぐ誤りは、不正な id、相対パスや改行を含む home、重複 id の後の要素、未登録の `current` を起動候補に混ぜることである。未知のキーを含む正常な登録や、空白を含む絶対パスの home は通す。登録から home の導入版・プラグインの信頼状態まで保証せず、新たな不正入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

#### Scenario: 登録が無ければ Codex の起動候補は無い
- **WHEN** Codex 全体はオンで `CODEX_HOME` はあるが、`codex.accounts` が無い
- **THEN** 新しい二つの起動コマンドはその home を暗黙の候補にせず、従来の `compute` は従来どおり `current` を扱う

#### Scenario: オフにしたホームは current として復活しない
- **WHEN** `CODEX_HOME` または既定ホームが個別オフの登録 home と一致する
- **THEN** 新しい二つの起動コマンドはその home を別の `current` として候補に足さない

#### Scenario: 手編集で読めない登録を混ぜる
- **WHEN** 配列に正常な要素と、id が無い・相対パスの home・改行を含む home・重複 id の要素を入れる
- **THEN** 正常な要素と重複 id の最初の有効な要素だけが候補になり、除外を診断できる

### Requirement: Codex の登録を一覧・追加・オン・オフできる
`accounts.sh` は Codex の登録についても一覧・追加・オン・オフの操作を提供しなければならない（SHALL）。Claude の既存の呼び方と結果は変えない（MUST NOT）。Codex の追加は id・home と任意の label を受け、ログイン用の `CODEX_HOME` を指定したコマンドを出すが、ログインやプラグイン配布を実行してはならない（MUST NOT）。オン・オフは対象要素の `enabled` だけを変え、認証情報・他の登録・provider 全体の設定は保つ（SHALL）。

**守備範囲（登録操作の入力）。** 入力元は利用者が `accounts.sh` に渡す操作・id・home・label と、変更対象の `accounts.json` である。防ぐ誤りは、重複 id の追加、未知の id のオン・オフ、相対 home の追加、壊れた JSON への書き込み、および拒否時に登録簿・控え・ホームを変更することである。空白を含む絶対パスの home は通し、登録簿の未知のキーは保持する。追加を通しても認証やプラグイン導入を保証せず、新たな入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

#### Scenario: Codex を追加する
- **WHEN** 空の Codex 登録に id `work` と空白を含む絶対パスの home を指定して追加する
- **THEN** 配列末尾に登録され、出力されたログイン用コマンドをシェルで解釈したときの `CODEX_HOME` は登録値と一致する。認証処理は呼ばれない

#### Scenario: 一覧とオン・オフ
- **WHEN** Codex の `work` をオフにして一覧を表示し、その後オンに戻す
- **THEN** 一覧で id・label・on/off・home を確認でき、対象の `enabled` 以外と Claude の既存操作結果は変わらない

#### Scenario: 変更前の控えと入力エラー
- **WHEN** 正常な登録簿へ Codex の変更操作を行い、その後、重複 id の追加・未知の id のオン・相対 home の追加・壊れた JSON への変更を試す
- **THEN** 正常な変更は既存の `.bak` と原子的置換の方式を使う。引数エラーは exit 2、壊れた登録簿は exit 1 で拒否し、拒否した操作は登録簿・控え・ホームを変えない

### Requirement: Codex の個別オフは起動時の取得と選択を止める
`codex.accounts[].enabled` が JSON の `false` のとき、そのアカウントを新しい起動コマンドの候補から外し、起動用の使用量も取得してはならない（MUST NOT）。省略・`true`・真偽値以外は既存の enabled と同じくオンとして読む（SHALL）。`codex.enabled: false` は個別設定より優先する（SHALL）。オフは home や認証・キャッシュを削除せず、起動済みのセッションも変更しない（MUST NOT）。

**守備範囲（個別オフの判定）。** 入力元は手編集または `accounts.sh` で作られた登録簿の `codex.accounts[].enabled` と `codex.enabled` である。防ぐ誤りは、明示的な個別オフを取得・選択で無視すること、個別オンで provider 全体のオフを覆すこと、真偽値以外を誤ってオフと読むことである。個別 enabled の文字列 `"false"`、`0`、`null`、省略はオンとして通す。これらの書き損じをすべて検出・報告することや、新たな入力の穴を塞ぎ切ることをこの変更の完了条件にしない。

#### Scenario: 最大のアカウントでも個別オフを尊重する
- **WHEN** Codex `work` は余裕最大だが個別オフで、`personal` はオンで使用量が取れる
- **THEN** `work` の取得と選択は行われず、Codex 内の選択は `personal` になる

#### Scenario: provider 全体がオフ
- **WHEN** `codex.enabled` は `false`、登録アカウントの `enabled` は `true`
- **THEN** Codex の起動用取得は行われず、いずれの登録アカウントも新しい起動コマンドで選ばれない

#### Scenario: false 以外は個別オンとして読む
- **WHEN** 登録の `enabled` が省略、`true`、文字列 `"false"`、`0`、`null` のそれぞれである
- **THEN** どれも個別オンとして読み、provider 全体のオフがあればそちらを優先する
