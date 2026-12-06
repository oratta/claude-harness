## MODIFIED Requirements

### Requirement: 明示した runtime へ既存の拒否判定を配布する

配布は既存 Codex hook 定義と adapter・git/秘密/無人質問の依存判定を解決し、明示した一時 CODEX_HOME に起動用設定を用意しなければならない（MUST）。通常 profile の設定を暗黙に複製・変更してはならない（MUST NOT）。worker は入口・必要な依存・実行系を検証してから App Server を起動し、配置不備なら非ゼロの既存形式の失敗 JSON を返さなければならない（MUST）。

checkout/marketplace/cache の配置を区別し、runtime helper と adapter は同じ確認済み配布元の secret guard と Python sibling を解決しなければならない（MUST）。cache では導入元・版・内容を照合し、任意の環境上書きや別版への探索を使ってはならない（MUST NOT）。未対応配置と対応する起動手順は CODEX-WORKER.md に明記する（MUST）。

Codex local marketplace の cache も対象とする。実読込 cache を所有する Codex home の導入情報から、実 cache と plugin ID を唯一の登録元へ結び付け、marketplace の定義と登録された checkout の commit を照合する（MUST）。cache の追跡ファイル相当の集合・内容と、同じ配布元の secret-guard.sh/.py の実体・内容を同一 commit で確認する（MUST）。`local` の名前、試験用の候補証跡、別 home や比較用 checkout の指定だけで出所を認めてはならない（MUST NOT）。既存の Claude cache と checkout/marketplace の出所確認を弱めてはならない（MUST NOT）。

Claude の版別 dev-workflow cache では、Claude がルート直下に作る実ディレクトリ `.in_use` と、その直下にある通常ファイル（プロセスごとの記録）を、従来の通常ファイル形式と同様に、配布物との内容照合から除外しなければならない（MUST）。ルート直下の `.in_use` 自体がリンクの場合と、`.in_use` の中のリンクは除外せず、既存の照合に従う。配布元の確認、追跡ファイルの照合、および既存の除外対象外の余分なファイルの拒否は維持する（MUST）。

Codex local marketplace の cache では、Codex が導入時に command から作る skill を内容照合から除外しなければならない（MUST）。除外するのは、cache のルート直下の実ディレクトリ `.codex-plugin/migrated-command-skills` の直下にある実ディレクトリのうち、名前が `source-command-<名前>` の形で、照合元の同じ commit の追跡ファイルに dev-workflow の `commands/<名前>.md` があり、中身が通常ファイルの `SKILL.md` 1 つだけのものに限る。SKILL.md の中身は照合しない。対応する command が無い、別のファイルやディレクトリがある、途中のいずれかがリンクである、名前の形が違う、`.codex-plugin` の他の場所に余分なファイルがある場合は `content_mismatch` にしなければならない（MUST）。この除外を Claude の版別 cache に適用してはならない（MUST NOT）。

**守備範囲（Claude の版別 cache の内容照合）**。入力は、登録元の該当版の配布物と Claude の版別 cache である。照合対象のファイルの集合と内容を比較し、配布物の欠落・改変と余分なファイルを検出する。ルート直下の実ディレクトリ `.in_use` 内にあるプロセス番号のファイルは、内容が変わっても照合対象が一致すれば通す。既存の除外対象を含め、除外した内容を網羅的に検査することは完了条件にしない。

**守備範囲（Codex local cache の command 由来の skill）**。入力は、登録元の commit の配布物と Codex local の実読込 cache である。拾いたい誤りは、配布物の欠落・改変と、command に対応しない skill を含む余分なファイルである。対応する command がある `source-command-<名前>/SKILL.md` は、文面が Codex の版で変わっても、生成元と違う中身でも通す（hook の実行時の依存には入らないため）。Codex の生成処理を再現して突き合わせることや、除外した中身の改変を網羅的に検出することは完了条件にしない。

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

#### Scenario: Claude の版別 cache に使用中の記録がある
- **WHEN** Claude の版別 dev-workflow cache のルート直下に、実行中のプロセスを記録する通常ファイルまたは実ディレクトリ `.in_use` があり、照合対象の内容が登録元の版と一致する
- **THEN** 内容照合はその通常ファイル、またはそのディレクトリと直下の通常ファイルを使用中の記録として除外し、照合済みの依存を解決する。書込役とレビュー役は既存の起動条件に従って進める

#### Scenario: 使用中の記録以外にキャッシュの不一致がある
- **WHEN** Claude の版別 cache に `.in_use` ディレクトリがあっても、照合対象に余分なファイル、欠落、内容改変があるか、ルート直下の `.in_use` 自体またはその中にシンボリックリンクがある
- **THEN** 内容照合は `content_mismatch` で失敗し、役を起動しない。別の階層の `.in_use` や別の配置方式には、この除外を適用しない

#### Scenario: Codex local cache に command から作られた skill がある
- **WHEN** Codex local の実読込 cache のルート直下に `.codex-plugin/migrated-command-skills/source-command-<名前>/SKILL.md` の通常ファイルだけがあり、登録元の commit に dev-workflow の `commands/<名前>.md` が追跡され、他の照合対象の内容が一致する
- **THEN** 内容照合はそのディレクトリを除外し、照合済みの guard の組を解決する。SKILL.md の文面は照合しない

#### Scenario: command に対応しない Codex の生成物や他の余分なファイルがある
- **WHEN** Codex local cache の `.codex-plugin/migrated-command-skills` に、対応する command が無い `source-command-<名前>`、名前の形が違うディレクトリ、SKILL.md 以外のファイル、リンクのいずれかがあるか、`.codex-plugin` の他の場所に余分なファイルがある
- **THEN** 内容照合は `content_mismatch` で失敗し、役を起動しない。Claude の版別 cache に同じ配置があっても、この除外を適用しない
