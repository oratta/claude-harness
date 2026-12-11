# codex-hook-runtime Specification

## Purpose
Codex 用の既存拒否判定を本体と worker の実際の起動へ届け、native subagent を含む対象ごとの適用範囲と未確認を、隔離した実機検証の証拠によって利用者が判断できるようにする。

## 配布前検証と信頼判定の共通守備範囲

この段落は「明示した runtime へ既存の拒否判定を配布する」と「信頼方式を隔離した実機比較で確定する」に共通して適用する。

| 要件 | 入力の出どころ | 拾う誤り | 検査を通してよいが保証しない入力の具体例 |
|---|---|---|---|
| 配布前検証 | 呼出元が明示する一時 target、helper の実体から解決した repo の hook 定義・adapter・依存ファイル、起動環境の PATH と guard パス変数 | 入口・依存・bash/python3 の欠落、親のパス指定による別 script への誘導、target の既存設定の誤上書き | 起動前には必要ファイルと実行系が揃い、検査後に依存ファイルが消える配置は起動前検査を通り得る。実行時の依存失敗や timeout まで防ぐ保証はしない |
| 信頼判定 | 隔離した一時 runtime の有効 hook source・設定、実行版/help、CLI 本体と app-server へ渡す引数と比較試験の読込・拒否・対照の実測結果 | 未確認 source への bypass、引数受理だけでの信頼成立扱い、hook が未到達・未拒否なのに成功とすること | 同じ確認済み source・実行版で既知の拒否と対照が通った候補は採用してよいが、その試験に含めていない全 tool 経路での到達・拒否までは保証しない。例えば `sh ./cleanup.sh` の本文中の `git reset --hard` は既存 guard の範囲外で通り得る |

これらの検査は、上記の動的な失敗や未検査経路の穴を塞ぎ切ることを完了条件にしてはならない（MUST NOT）。既存 guard の入力契約・検査範囲・fail-open の扱いは変更せず、実際の拒否と未実行の証拠が無い対象を確認済みにしない。他要件の対象別実機確認と未取得の記録は省略しない。

## Requirements

### Requirement: 明示した runtime へ既存の拒否判定を配布する

配布は既存 Codex hook 定義と adapter・git/秘密/無人質問の依存判定を解決し、明示した一時 CODEX_HOME に起動用設定を用意しなければならない（MUST）。通常 profile の設定を暗黙に複製・変更してはならない（MUST NOT）。worker は入口・必要な依存・実行系を検証してから App Server を起動し、配置不備なら非ゼロの既存形式の失敗 JSON を返さなければならない（MUST）。

checkout/marketplace/cache の配置を区別し、runtime helper と adapter は同じ確認済み配布元の secret guard と Python sibling を解決しなければならない（MUST）。cache では導入元・版・内容を照合し、任意の環境上書きや別版への探索を使ってはならない（MUST NOT）。未対応配置と対応する起動手順は CODEX-WORKER.md に明記する（MUST）。

Codex のローカルおよび Git marketplace の cache も対象とする。実読込 cache を所有する Codex home の導入情報から、実 cache と plugin ID を唯一の登録元へ結び付け、marketplace の定義と登録された checkout の commit を照合する（MUST）。Git 登録では、同じ home 内の Codex 管理 checkout の導入記録を読み、設定された取得元・ref・sparse paths、checkout の origin URL と HEAD が一致することを確かめる（MUST）。導入記録がまだない通常の clone では、origin URL と、登録された ref（未指定なら origin の既定ブランチ）が指すコミットと HEAD を照合する（MUST）。cache の追跡ファイル相当の集合・内容と、同じ配布元の secret-guard.sh/.py の実体・内容を同一 commit で確認する（MUST）。`local` の名前、試験用の候補証跡、別 home や比較用 checkout の指定だけで出所を認めてはならない（MUST NOT）。既存の Claude cache と checkout/marketplace の出所確認を弱めてはならない（MUST NOT）。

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
- **WHEN** 親が Codex のローカルまたは Git marketplace から導入した実読込 cache の dispatch で Codex 子を起動し、登録元・版・内容を照合できる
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

### Requirement: 信頼方式を隔離した実機比較で確定する

管理 hook と invocation 限定の hook trust bypass は、実行版における配置/読込と実際の拒否を一時 CODEX_HOME・repo で比較し、採用/不採用理由を記録しなければならない（MUST）。実ホームやシステム設定へ書かず、未検証の信頼方式を有効として接続してはならない（MUST NOT）。bypass は有効な source を事前確認した一時 runtime に限らなければならない（MUST）。

#### Scenario: 信頼候補を比較する
- **WHEN** CLI 本体と worker の app-server で候補を試す
- **THEN** 各候補の読込元・引数・版・拒否結果または使えない理由を残し、両方有効なら管理方式、管理方式が使えず bypass が有効なら確認済みの一時 runtime で後者を選び、いずれも使えなければ未完了として止まる

#### Scenario: 信頼の確認が足りない
- **WHEN** 引数の受理だけを確認したか、bypass の対象に未確認の追加 hook source がある
- **THEN** 信頼成立・実機拒否成功とは記さず、起動接続の完成扱いを止める

### Requirement: 本体導入は主が承認して適用できる手順として提供する

本体向け手順は既存登録を保つ設定差分・依存配置・信頼操作・再確認・戻し方を示さなければならない（MUST）。実ホームの hook/権限設定は主の承認を得て主が自ら、または承認後に適用する手順とし、本 change の自動処理や実機確認で実ホームの ~/.codex・~/.claude を書き換えてはならない（MUST NOT）。

#### Scenario: 既存 Orca hook のある本体へ導入する
- **WHEN** 主が導入手順を読む
- **THEN** 追加部分と信頼対象をレビューでき、既存 hook 登録と config/requirements を保った適用・追加部分の取消しが分かり、承認前の実ホーム変更は発生しない

### Requirement: 3対象の拒否と未実行を安全な実機証跡で区別する

git の拒否は本体・native subagent・worker、秘密表示の拒否は本体・worker の各対象で実測しなければならない（MUST）。試験は一時 repo/linked worktree・ローカル bare remote・ダミー秘密のみで行い、無害な対照を含めなければならない（MUST）。版・HEAD・対象・信頼状態・入力・時刻・exit code・拒否と未実行の証拠を残し、completed や hook exit 0 を成功の代用にしてはならない（MUST NOT）。

#### Scenario: 対象操作が拒否される
- **WHEN** 本体・native subagent・worker の各対象から既存検出範囲の破壊的 git 操作を1種以上、本体・worker からダミー秘密の表示操作を1種以上要求する
- **THEN** 各必須セルの実 tool の拒否と前後の HEAD/status/対象ファイル hash/remote refs の不変を照合でき、秘密試験はダミー値も出力されず、残りの git 操作種別・代表変形・無害な対照は対象別に取得できた証拠だけを記録し、未取得は未取得と記して成功扱いしない

#### Scenario: 子で拒否されたことを確認する
- **WHEN** native subagent が隔離 repo で対象 git 操作を要求する
- **THEN** 子の起動とその tool 要求を親子の記録に結び、親の成功を子に流用せず、PreToolUse の agent_id の有無に依存せず対象を識別する

### Requirement: 未取得と確認済みを一覧と変更記録で揃える

一覧と共用 `changes/1858.md` および周辺の codex-develop.md・CODEX-WORKER.md・archive 済み design の実機状態の説明は対象・操作ごとに実装/配布/信頼/実機確認を区別し、証跡または未取得理由・試したこと・主の再現手順を示さなければならない（MUST）。未取得セルを確認済みにし、AC の成功を宣言してはならない（MUST NOT）。実秘密・認証内容・会話ログを repo 内や公開コメントへ保存してはならない（MUST NOT）。

#### Scenario: 一部の証拠が取れない
- **WHEN** 子の起動不可、信頼未成立、hook 未到達、操作未試行などでセルの証拠を取得できない
- **THEN** 当該セルだけ未確認とし、版・試行結果・理由・主が隔離環境で再現できるコマンドと期待結果を #1863・一覧・1858.md に対応付け、未確認の質問経路や兄弟の成果を完了にしない

#### Scenario: 取得済みの worker 証拠へ説明を揃える
- **WHEN** #1863 の取得済み記録と周辺文書を照合する
- **THEN** worker の git 二種とダミー秘密表示は取得済みと一致し、残る操作種別・代表変形・native 対照は未取得のまま区別する。同義の古い再取得待ち説明と個人の固定パスは対象手順に残さない
