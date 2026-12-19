## MODIFIED Requirements

### Requirement: 明示した runtime へ既存の拒否判定を配布する

配布は既存 Codex hook 定義と adapter・git/秘密/無人質問の依存判定を解決し、明示した一時 CODEX_HOME に起動用設定を用意しなければならない（MUST）。通常 profile の設定を暗黙に複製・変更してはならない（MUST NOT）。worker は入口・必要な依存・実行系を検証してから App Server を起動し、配置不備なら非ゼロの既存形式の失敗 JSON を返さなければならない（MUST）。

checkout/marketplace/cache の配置を区別し、runtime helper と adapter は同じ確認済み配布元の secret guard と Python sibling を解決しなければならない（MUST）。cache では導入元・版・内容を照合し、任意の環境上書きや別版への探索を使ってはならない（MUST NOT）。未対応配置と対応する起動手順は CODEX-WORKER.md に明記する（MUST）。

Codex local marketplace の cache も対象とする。実読込 cache を所有する Codex home の導入情報から、実 cache と plugin ID を唯一の登録元へ結び付け、marketplace の定義と登録された checkout の commit を照合する（MUST）。cache の追跡ファイル相当の集合・内容と、同じ配布元の secret-guard.sh/.py の実体・内容を同一 commit で確認する（MUST）。`local` の名前、試験用の候補証跡、別 home や比較用 checkout の指定だけで出所を認めてはならない（MUST NOT）。既存の Claude cache と checkout/marketplace の出所確認を弱めてはならない（MUST NOT）。

#### Scenario: 依存を揃えて worker を起動する
- **WHEN** 全依存が存在する runtime で書込役と読取役を起動する
- **THEN** 起動時に hook が発見でき、入口と依存は配布元の絶対パスを指し、親の同名パス指定に左右されず、role の砂場・account 照合・無人の印と既存 off 設定の意味は保持される

#### Scenario: 入口または依存が欠ける
- **WHEN** adapter、既存判定、secret 判定の Python sibling、bash/python3 のいずれかが欠ける
- **THEN** 原因を秘密値なしで識別でき、worker は App Server/turn を開始せず失敗し、未検査の exit 0 を配布成功と扱わない

#### Scenario: 版ごとの cache から依存を解決する
- **WHEN** dev-workflow と capability-registry が版ごとの cache に配置され、導入元と読込版の内容を照合できる
- **THEN** helper と adapter が同一の確認済み secret-guard.sh/.py を使い、無害な対照とダミー秘密の拒否が検証できる

#### Scenario: 由来不明の cache を実行しない
- **WHEN** cache の登録元・版・依存が不明、候補が複数、または元ツリーと内容が一致しない
- **THEN** server を起動せず既存の失敗形式で停止し、別の最新 cache や親の任意の guard へ倒さない

#### Scenario: Codex 親の実読込 cache から Codex 子を起動する
- **WHEN** 親が Codex の local marketplace から導入した実読込 cache の dispatch で Codex 子を起動し、登録元・版・内容を照合できる
- **THEN** 端末操作前の preflight が確認済み guard の組を解決して起動へ進み、同じ plugin root の adapter も同じ組で既存判定を行う。子の選択 home を親 cache の出所にしない
- **AND** 登録なし・別 home の登録・矛盾する登録・別版・改変・欠落・範囲外へのリンクではこの preflight を通さない。Claude cache への付け替えや、未検査のままの起動を成功としない

### Requirement: 未取得と確認済みを一覧と変更記録で揃える

一覧と共用 `changes/1858.md` および周辺の codex-develop.md・CODEX-WORKER.md・archive 済み design の実機状態の説明は対象・操作ごとに実装/配布/信頼/実機確認を区別し、証跡または未取得理由・試したこと・主の再現手順を示さなければならない（MUST）。未取得セルを確認済みにし、AC の成功を宣言してはならない（MUST NOT）。実秘密・認証内容・会話ログを repo 内や公開コメントへ保存してはならない（MUST NOT）。

#### Scenario: 一部の証拠が取れない
- **WHEN** 子の起動不可、信頼未成立、hook 未到達、操作未試行などでセルの証拠を取得できない
- **THEN** 当該セルだけ未確認とし、版・試行結果・理由・主が隔離環境で再現できるコマンドと期待結果を #1863・一覧・1858.md に対応付け、未確認の質問経路や兄弟の成果を完了にしない

#### Scenario: 取得済みの worker 証拠へ説明を揃える
- **WHEN** #1863 の取得済み記録と周辺文書を照合する
- **THEN** worker の git 二種とダミー秘密表示は取得済みと一致し、残る操作種別・代表変形・native 対照は未取得のまま区別する。同義の古い再取得待ち説明と個人の固定パスは対象手順に残さない
