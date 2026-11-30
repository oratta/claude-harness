# Design

## Context

動機と PR 1 本の範囲は proposal.md に示す。設計の基準は dispatch HEAD `39adaccff8e578f452dce8ad92727004aaf42605`。以前の分割判定の HEAD `93543270` の行番号は使わず、現行ソースを読み直した。

- `bin/cld:13-40` は symlink を解決し、probe、selector、既定引数の語分割、exec を行う。
- `scripts/headroom.py:150-231,263-341` は実効値から行を作る。Claude の余裕にリセット権を加え、Codex の期限は権利の失効で早める。既存 compute の Codex は current だけである。
- `scripts/codex-develop.py:269-341` は home ごとの取得・主体照合・ロック・正規化キャッシュを持つ。ただし取得失敗時に以前のキャッシュを返すため、戻り値があるだけでは今回の成功を証明できない。
- `scripts/usage-probe.sh:673-680` は Claude snapshot 書き込み後に `headroom.py write --refresh-codex` を呼ぶ。そのまま新しい起動口で使うと、登録外・個別オフの current や無人時の Codex を付随取得し得る。
- `scripts/usage_view.py:63-122` は Claude 登録と Codex 全体のオン/オフを読む。Codex 登録用の読み手はここへ追加し、既存 read_slots と read_codex_enabled の意味を保つ。

## Goals / Non-Goals

**Goals:** 登録境界、今回の更新成功、リセット権抜きの比較、CLI 環境の引き渡しを分離し、同じ共通処理を cdx と sbscllm から使う。既存の計算とキャッシュ書式を再利用し、テスト用のホームと CLI スタブだけで受け入れ条件を確認できる形にする。

**Non-Goals:** モデル・推論の強さの固定、版検知・配布・同期・信頼設定の自動化、develop の工程選択の変更、無人常設ループの起動方式変更、認証の自動実行は行わない。#1850・#1852・#1860・#1864 の実装には踏み込まない。実アカウント二つの確認はこの PR の完了条件に混ぜず、親へ未達として返す。

## Decisions

### 1. 明示登録の Codex だけを新しい起動口へ渡す

[決める役の判断](https://github.com/oratta/claude-harness/issues/1851#issuecomment-7249534192) を採用する。`accounts.json` の `codex.accounts` は id / home / label / enabled を持つ配列で、provider 内の id をキーとする。Claude の accounts、Codex 全体の enabled / label、未知のキーを保存する。登録簿の場所と schema 1 は既存どおり。

`usage_view.py` に登録 home を読む関数を追加する。正常な要素を宣言順に返し、不正な要素と重複 id の後の要素は診断して除く。home は制御文字のない絶対パスで、空白は保持する。未登録の CODEX_HOME / 既定 home を足さない。全体の false を個別の true より先に適用する。既存 compute / develop / statusline の current は変更しない。

登録操作は `accounts.sh codex list`、`accounts.sh codex add <id> --home <absolute-path> [--label <label>]`、`accounts.sh codex on|off <id>` とする。Claude の従来構文と出力は維持する。新しい Codex 操作は既存 home のパスを登録し、認証ファイルや home の中身を作成・変更しない。add は末尾へ足し、`CODEX_HOME=<shell-quoted-home> codex` の手動ログイン用コマンドを表示するだけとする。既存の `.bak` と原子的置換を再利用し、入力拒否時は書き込まない。

代案の暗黙 current は、未登録 home の混入と個別オフの回避につながるので採用しない。新しい別の登録簿も、既存のオン/オフ管理を二重化するため作らない。

### 2. 比較の式は headroom に追加し、既存の行を変更しない

headroom の起動用比較の入口は、既存と同じ形式の行と now を受ける。Claude 行は claude_rows、今回の更新が成功した Codex 行は codex_row から得る。起動用のコピーにだけ次の surplus_pct を計算し、共通の best 選択を使う。

```text
hours_left = (weekly_reset_at - now) / 3600
rate_per_hour = HEADROOM_NORMAL_RATE_PCT_PER_DAY / 24    # 設定がある場合
              または used_pct / max(168 - hours_left, 24)
launch_surplus_pct = max(0, cap - used_pct - rate_per_hour * hours_left)
```

cap は headroom 内で解決する既存設定。権利があっても両 provider とも週次リセットまでで計算する。既存 surplus から単に「枚数 × 90」を引く案では、権利の失効で短くなった期限が残るため採らない。margin やアカウントごとの絶対容量への換算も使用しない。

既存の適格条件（off / missing / stale の除外、5 時間枠 >=90 の除外、未知の 5 時間枠は許容）、同点順序（Claude 優先、provider 内は宣言順）、丸め前の値による比較を再利用する。設定エラーは既存と同じ exit 2。compute、既存の行関数、.headroom.json の schema / best、select-account.sh は変更しない。

### 3. 取得は新しい起動口が管理し、旧キャッシュへの縮退と区別する

共通の `scripts/subscription-launch.py` が対象を確定し、取得と選択を行う。cdx は Codex だけ、sbscllm は Claude と Codex を対象にする。sbscllm は引数拒否と無人の印の判定を先に済ませる。

Claude の更新は既存 usage-probe と usage_view の実効値を使う。新しい起動口からの probe 呼び出しだけ `USAGE_PROBE_SKIP_CODEX_REFRESH=1` を渡し、snapshot 後の headroom write は保ったまま `--refresh-codex` を省く。通常の probe と他の読み手は既定の動作を保つ。既存 current の列挙を登録簿へ置き換える案や、親の CODEX_HOME を偽の home に差し替える案は採らない。

Codex は全体オフ・個別オフ・無人時の対象外を除いてから各登録 home を更新する。codex-develop.py の取得・主体照合・home 別キャッシュ・ロックを再利用し、新しい呼び出しでは「今回の取得が失敗したら以前の値を返さない」経路を追加する。既存呼び出しの既定は以前の値を返すままとする。成功/失敗を戻り値で伝え、タイムスタンプやキャッシュファイルの存在だけで成功を推測しない。前回キャッシュの保存方針も変えない。

認証の主体不一致、RPC エラー、タイムアウト、読める週次値が無い場合はその home を候補から外す。Codex の一件の失敗で他の home や Claude を止めない。無人の印は既存の `DEV_WORKFLOW_UNATTENDED` の trim 後、空または 0 以外という判定を使い、新しい mode を発明しない。

### 4. 二つの薄い実行ファイルで引数と環境を渡す

bin/cdx と bin/sbscllm は cld と同じ配置・symlink 解決・CLAUDE_HARNESS_SCRIPTS の差し替えを使い、共通スクリプトへ渡す。比較・候補なしの規則は共通処理へ一度だけ置く。

- cdx は CDX_DEFAULT_ARGS の語を利用者の引数の前へ置く。sbscllm は選ばれた provider の CDX_DEFAULT_ARGS / CLD_DEFAULT_ARGS を使う。
- 既定引数の分割は cld と同じ空白区切りで、eval / glob / シェルの構文解釈を行わない。cdx の利用者引数は要素の境界を保つ。
- Claude は securestorage を設定または unset、Codex は選択した home を CODEX_HOME に設定する。その他の共有設定と環境を保持して exec し、起動後の終了状態は CLI のものになる。
- 個人のフラグやモデル既定、sandbox / 承認の解除を組み込まない。これらは利用者の環境と Codex 側の設定に任せる。

sbscllm に引数があれば、更新前に理由と cld / cdx への案内を stderr に出して exit 2。Codex に都合のよい共通フラグだけを受ける案は、provider が変わると意味も変わるため採らない。

### 5. 候補なしは fail closed、診断は一行にまとめる

候補なしの exit 1 と暗黙縮退なしは決める役の確定事項。登録ゼロの cdx は登録を案内する。同じ状態の sbscllm は適格な Claude があれば起動できる。既存 cld の縮退には触れない。

起動前の stderr 一行に selected の provider/id、max-surplus の理由、各アカウントの比較用 surplus_pct（小数点以下 2 桁）または除外理由を入れる。provider/id で同じ id の衝突を避ける。候補なしのときも各理由を出し、認証データ・メール・生 RPC 応答は出さない。CLI の stdout に診断を混ぜない。

代案の「取得失敗なら既定アカウントで起動」は、オフや更新失敗の除外を起動時に破るので採らない。取得サービスの障害で cdx が止まる不利益は README の手動起動経路で扱う。

## Risks / Trade-offs

- [古い / 未導入 home も選ばれる] → 版検知の二重実装を避け、README で各 home の配布・更新・信頼の手動確認と、未確認 home の個別オフまたは Codex 全体のオフを案内する。登録は導入保証ではない。
- [全 home の取得待ちとサービス障害] → 既存の RPC タイムアウトと home 別の失敗処理を使い、失敗した home だけ除く。旧キャッシュの 0% 化で選ぶ案は採らない。
- [割合の重さがアカウント間で異なる] → 今回は補正しない。#1850 の実測と後続の判断を待ち、モデルと推論の強さも固定しない。
- [使用量取得の Codex 呼び出しを指揮役起動と誤認する] → テストの記録は app-server / claude --version と指揮役 CLI を別種として数える。候補ゼロでも取得用 RPC があったことだけでは失敗にしない。
- [実ホームをテストが変更する] → HOME・CLAUDE_CONFIG_DIR・CLAUDE_ACCOUNTS_FILE・CODEX_HOME・snapshot・probe state/lock・session 記録をすべてリポジトリ外の一時領域に隔離し、認証と quota はスタブを使う。実 CLI / Keychain / ネットワークへは接続しない。

## Migration Plan

実装段で README の「Claude アカウントの起動時選択」に次の順で追記し、同じグループのスタブ試験で例の構文と挙動を確かめる。spec 段では README 本体を変更しない。

1. 現在使っている CODEX_HOME または既定ホームを `accounts.sh codex add <id> --home <absolute-path>` で明示登録する。空白を含む home は引用する。未確認なら直後に `accounts.sh codex off <id>` で候補から外す。
2. その home の認証と dev-workflow / hook の導入・更新・信頼を利用者が確認し、確認後に `accounts.sh codex on <id>` で戻す。別 home ごとに確認が要る。自動配布の新スクリプトは作らない。全体を止めるなら codex.enabled: false を使う。
3. .zshrc に既存と同じ bin の PATH 行を置き、必要なら `export CDX_DEFAULT_ARGS="<空白区切りの既定引数>"` を置く。通常の Codex 設定でもモデル等を指定できる。固定モデルの推奨根拠は今回は載せない。
4. 登録と導入確認の後に旧 cdx エイリアスを .zshrc から削除し、現シェルでも `unalias cdx` を行う。新しいシェルで cdx / sbscllm を使う。cld の設定は引き続き使える。
5. cdx が使用量を取得できず止まる場合の手動経路は `CODEX_HOME="<確認済みホームの絶対パス>" codex`。この直接起動には CDX_DEFAULT_ARGS は適用されず、必要な引数は直接渡す。
6. 古い home の自動除外は #1860 / #1864 待ち、モデル既定と根拠は #1850 待ち、無人の Codex 制限を外すのは Codex の歯止めが整った後、と説明する。実機二つの出力は配布後に主が issue に残す。

切り戻しは実行ファイルの使用を止め、従来の明示的な CODEX_HOME で codex を起動する。登録変更は一世代の accounts.json.bak から必要に応じて利用者が戻せる。認証や home の内容を削除しない。PR は `Refs #1851` とし、残った受け入れ条件を親へ返す。マージや auto-merge はこの作業者の担当に含めない。
