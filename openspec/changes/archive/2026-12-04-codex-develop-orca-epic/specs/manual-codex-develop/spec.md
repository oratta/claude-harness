## MODIFIED Requirements

### Requirement: provider指定で品質ワークフローを分岐させない
仕様要否・レビュー・検証・工程順序は既存 develop の正本に一元化しなければならない（MUST）。adapter は解決済み executor に応じた起動・停止・結果の受け取りだけを担当し、独自の仕様必須条件、品質 gate、永続 transport state を設けてはならない（MUST NOT）。phase は役割指示選択ラベルであり工程順序の強制ではない。単発とエピックの親子に同じ共通工程を適用し、子の起動・見張りと背景待ち・主の返事の照合・会話読取・声かけとキャッシュ維持は、同じ操作台帳と Claude/Codex の操作対応に置かなければならない（MUST）。Codex 本体だけを理由にエピック開始を停止してはならない（MUST NOT）。

共通本文の混入検査は `develop-provider-operations` の要件「対象一覧と禁止表現を検査する」に集約し、同要件の守備範囲を適用する。ここに別の検査基準を置かない。

本体別の `op:idle-config` は、実効値の on/off がともに不明なとき、`reply-after-idle.md` の「開始時の設定」に従って開始コメントに「未確認」と一度記録して続行しなければならない（MUST）。on 判明、設定の検査・適用失敗、および本体と役の設定対象は同正本に従う。

Codex の子が Claude 役を起こす際の手順は、通常起動に一致する起動検証が無ければ、同じ実 CLI・plugin・担当・role・model・mode で既存 launcher の上限付き `--verify` を実行し、成功後に役を起こすよう指示する（MUST）。`references/claude-role-launch.md` と Codex 本体の役起動の説明でこの分岐を明示する。候補試験では実読込 cache の共通開始手順からその分岐へ進み、固定照合した候補の launcher と `--plugin-dir` を使う。

#### Scenario: 仕様不要の通常判断
- **WHEN** W が既存 develop に従い仕様化判断をしないと理由付きで返す
- **THEN** 本体はその記録を使って既存 develop の実装工程へ進み、adapter は仕様 artifact や R1 承認を追加要求しない

#### Scenario: 仕様が必要な通常判断
- **WHEN** W が既存 develop に従い仕様化すると判断する
- **THEN** 本体は正本の仕様作成・R1 レビュー・承認条件を適用し、adapter は指示された役割を解決済み executor へ委譲する

#### Scenario: 既存の検証で失敗する
- **WHEN** 正本が要求する検証で失敗する
- **THEN** 本体と担当役割は既存 develop の差戻し規則に従い、adapter に別の検証手順や承認 store を作らない

#### Scenario: Codex の親がエピックを開始する
- **WHEN** Orca の Codex 本体が子を二本以上持つエピックを develop する
- **THEN** Claude の親と同じ依存・停止・承認・ゲート・マージ待ちの条件を使い、子の CLI を明示して起動し、実際のホストの操作から結果を回収できる。Claude 固有ツールや hook が動いたとは推定しない

#### Scenario: Codex 本体がアイドル時の設定の実効値を観測できない
- **WHEN** Codex 本体が `op:idle-config` で設定の検査と必要な適用に成功し、実効値の on/off の証拠がともに無く、過去に on と判明した後の再確認でもない
- **THEN** 開始コメントに「未確認」を一度記録し、続行する。Claude の設定を Codex 本体へ書かず、実効値 off を推定しない

#### Scenario: Codex 本体でアイドル時の設定の検査または適用が失敗する
- **WHEN** Codex 本体が `op:idle-config` を行い、設定の検査または必要な適用が失敗する
- **THEN** 実効値を観測できない場合も、対象と失敗理由を記録して開始を止める

#### Scenario: Codex 子の Claude 役の検証証跡が無いか一致しない
- **WHEN** Codex 子に Claude の役が解決され、通常起動を許す証跡が無い、または証跡が現在の候補などの組に一致しない
- **THEN** 子は一致する組で `--verify` を実行し、exit 0 と `verification_approved: true` を確認してから外部に生成した証跡で同じ役の通常起動へ進む。一致する既存証跡は再利用する
- **AND** 作り直しに失敗した場合は原因と再開条件を報告し、その役を起こさない。上限解除や別 provider・account・model による代行は行わない。役の実読込元と工程の品質は既存の証拠で確認する

### Requirement: worktree の版を Codex 本体で隔離検証する手順を持つ
Codex 向け文書は、明示指定した worktree とログイン済み account home を使い、新しい一時 CODEX_HOME へ local marketplace と dev-workflow を導入する手順を提供しなければならない（MUST）。実ホームの設定・キャッシュを変えず、認証の中身を表示・複製・記録せず、インストール結果と読込元の一致を照合しなければならない（MUST）。端末固有の絶対パスを公開例に固定してはならない（MUST NOT）。共通の worktree 文書から案内し、既存の品質正本を参照する。

守備範囲: 入力は利用者の明示パスと一時 home の導入結果(JSON/exit)・登録元・installedPath・元/cache の SKILL 実体。導入失敗、登録元/home/cache の取り違えと古い SKILL を拾う。例えば、これらが一致し references は未照合の cache も開始確認へ進めてよい。プラグイン全体の同一性・hook 有効性・モデル動作は保証せず、照合外の穴をすべて塞ぐことを完了条件にしない。

起動例は TUI/exec とも CODEX_ACCESS_TOKEN を除去し、個人の絶対パスを固定せず明示した account home を使用しなければならない（MUST）。入口確認用の読取権限と、承認を経た完走試験の書込権限を混同してはならない（MUST NOT）。

完走試験の文書は、同じ候補を別作業フォルダの子へ届ける初回と reply 再起動の手順を示さなければならない（MUST）。候補、試験 home、比較用 checkout、各子の記録先と実際の読込元の対応を確認できるようにする。

承認済みの一時 home で使う初回と reply 再起動の手順は、`CDX_DEFAULT_ARGS` に `--dangerously-bypass-hook-trust` が引数として無いときだけ追加しなければならない（MUST）。既に含まれる場合は既定引数をそのまま渡す（MUST）。

単発の初回入力とエピックの Codex 子の初回・reply 再起動の入力は、実読込 dev-workflow plugin root の `references/codex-trial-start.md` にある共通手順を参照しなければならない（MUST）。共通の開始指示と固定照合コマンドはそこに置く。入力は、その手順を読み、環境確認から候補照合、開始時の版検査、委譲へ順に進むよう指示する。単発は明示の記録先と account-home を使い、子は自身の issue URL と選択された一時 home を使う。Claude なしの単発用の PATH 検査は単発のその試行に限る。

準備ブロックが作る一時 CODEX_HOME の config.toml は、トップレベルに `check_for_update_on_startup = false` を含まなければならない（MUST）。

#### Scenario: 別アカウントの利用者が試す
- **WHEN** 利用者が自分の worktree root と account home を明示して文書に従う
- **THEN** marketplace add と plugin add は専用の一時 CODEX_HOME を使い、通常の設定・キャッシュを更新せず、ハードコードされた個人パスや既定アカウントへの fallback を必要としない
- **AND** 一時 config の起動時更新確認は boolean false で、入口確認用の読取権限設定を保持する

#### Scenario: 読み込む版を照合する
- **WHEN** 一時 home への dev-workflow 導入が成功する
- **THEN** local 登録元と installedPath を確認し、cache と元 worktree の develop SKILL のハッシュを照合する。不一致または導入失敗なら開始確認へ進まない

#### Scenario: 認証を使うモデル実測を行う
- **WHEN** 本体が指定 account の認証を一時 home から使う
- **THEN** 既存 worker と同様のリンクを使い、内容をコピー/表示せず、更新が必要なら停止する。終了後は所有する実行の終了を確認してリンクを外す

#### Scenario: 一時 home の試験起動で信頼フラグを準備する
- **WHEN** 試験用の初回または reply 再起動の手順を、信頼フラグが一つ入った既定引数、フラグを含まない既定引数、または未設定の既定引数で実行する
- **THEN** 子の起動コマンドに信頼フラグが一つ届き、ほかの既定引数も元の順序で届く

#### Scenario: 環境のトークンを持ち込まない
- **WHEN** CODEX_ACCESS_TOKEN をダミー値として持つシェルから文書の TUI/exec の起動例を評価する
- **THEN** 起動 CLI へこの変数を渡さず、worker の共有認証除去定義との一致または差を説明する。実ホームの設定・認証を変更、表示、複製せず、実課金アカウントの優先順位を確認済みとは扱わない

## ADDED Requirements

### Requirement: Codex 本体の単発とエピックの実機証拠を区別して残す
Codex 本体の完走は、単発の Draft PR とゲート、Orca/tmux の Codex 子の起動・入力・状態・終了、Orca の Codex/Claude 親のエピックの結果で検証しなければならない（MUST）。工程・コメント種別、指揮役の token・週次使用率・compact と再読、未達を記録しなければならない（MUST）。

Orca/tmux と Orca の両親 CLI の下の Codex 子で、初回入力と親 reply が手動 Enter なしで到達し、初回・再起動の開始入力から候補照合と子自身の開始時の版検査に進み、Draft PR からゲート合格まで介入なしで進んだ証拠を残す（MUST）。

完走試験の開始には、開始入力が指定する共通手順を読み、そこにある固定コマンドでの候補照合に成功し、開始時の `check` が `preview` または `same` を返すことが必要である（MUST）。共通ルールの管理区画の欠落・重複・逆順も開始前に検出する。途中の `check` は通常の版検査の正本に従う（MUST）。

#### Scenario: Codex 子のゲートを途中から手で進めた
- **WHEN** Codex 子が Draft PR を作った後、手動 Enter やゲートを再開するための親の入力を受けてからゲートを通過する
- **THEN** PR とゲートの結果を記録し、介入なしの実機完走は未達とする

#### Scenario: Codex 子が介入なしでゲートを通る
- **WHEN** Codex 子が Draft PR から手動 Enter や親・操作者からのゲート再開入力を挟まず同じ PR/HEAD の Ready と `agent-review:passed` に進む
- **THEN** ゲートの記録と子のターンを照合し、補足が生じた場合は同一ターンでの回収と fresh G への受け渡しを確かめる。題材所定の親 reply と別途の主の返事・マージは既存要件に従う

#### Scenario: 候補版で完走試験を準備する
- **WHEN** マージ前の候補を使って完走試験を準備する
- **THEN** 準備手順で共通ルールの管理区画とトップレベルの `project_doc_max_bytes = 131072` を専用一時 CODEX_HOME に配布し、その home を Codex の委譲に指定する。認証リンクの成功後、同じ一時 home で `codex plugin list --json` を一度実行する。一覧取得が成功してから試行の記録先・実 cache・元 worktree に対する印を発行し、発行成功後に試験用登録簿で `cdx --version` を実行して一時アカウントの選択を確認する。いずれかが失敗したら結果を記録して開始しない

#### Scenario: Codex 本体が候補版で試験を開始する
- **WHEN** 試験の記録先に対して候補の印を発行し、単発の Codex 本体またはエピックの Codex 子が初回起動または reply 再起動で試験を開始する
- **THEN** 本体は開始入力が指定する共通手順 `references/codex-trial-start.md` を実読込 dev-workflow plugin root から読み、入力の `verified.json` の絶対パスを使って、共通手順の固定コマンドで実読込 cache、候補 worktree、候補 HEAD、手順・委譲 helper、候補の hook 依存を照合する。照合に失敗したら開始・委譲を止め、別の起動元で代行しない
- **AND** 開始時の版検査には候補元を `--preview-worktree` として、実読込 cache と試験の記録先を渡す。照合が成功し、開始時の検査が exit 0 かつ `preview`（main と同じ指紋なら `same`）なら、照合対象外の README に差があっても進む。開始時の `continue` では進まない
- **AND** 共通手順に従い、必要な非秘密の環境変数だけを `echo "${名前:-unset}"` で個別に読み、まとめて出力するコマンドや `printenv`、`env` で値を取得しない。本体は自分の thread ID を `echo "${CODEX_THREAD_ID:-unset}"` で得て登録・計測し、`unset` は欠測として扱う。子は一時 home を `echo "${CODEX_HOME:-unset}"` で確認する。共通手順や照合に必要な値が得られなければ開始・委譲を止める

#### Scenario: エピックの Codex 子が候補版で開始する
- **WHEN** 群 6.3 または 6.4 で、当該子の issue に対して候補の印を発行し、Codex 子を初回起動または reply で再起動する
- **THEN** 状態記録と現行 thread の最初の入力で候補情報と子の URL を照合する。子は実際に選ばれた一時 home と実読込 cache で固定の候補照合を行い、その子の URL と `--preview-worktree` 付きの開始時検査で `preview` または `same` を確認して進む。欠落・不一致や開始時の `continue` で進まず、候補を補う親の追加入力を要した試行は未達とする
- **AND** 群 6.3・6.4 では main と異なる手順の指紋を持つ候補で、共通手順への指示が初回と再起動で届いたことと、子自身による `--preview-worktree` 付きの開始時検査が exit 0・`preview` を返したことを実機記録で照合する
- **AND** 群 6.3・6.4 では同じ候補で二件以上の Codex 子を続けて起動する。先の子の開始時検査より前に後の子の印を発行し、各子自身の記録先で exit 0・`preview` が成立した証拠を残す
- **AND** Orca の入力待ち、初回入力と親 reply の現行 thread への到達、および操作者の Enter が無いことを、端末観測・状態記録・入力イベントで照合する。再起動は新しい thread と保存 account/home を照合する

#### Scenario: 試験開始後の版検査が continue を返す
- **WHEN** Draft PR 作成直後などの途中検査が exit 0 と `continue` を返す
- **THEN** 本体は通常の版検査の記録規則に従って結果を扱い、`continue` を理由に試験を止めない

#### Scenario: Codex 本体が混在構成で役を起こす
- **WHEN** 役の executor が解決し、最初の委譲を行う
- **THEN** Codex で動く役は実読込 cache の `request` と、hook 依存を照合済みの候補 worktree の `worker_run` を使う。Claude で動く役は照合済みの候補 worktree の既存 Claude launcher を使い、同じ候補の plugin root とそれに結び付く probe を渡す。役の指示にはその root の手順を読むよう明示し、実読込元を記録する。probe 不一致では起動せず、実読込元が別の版または未確認の場合は候補版だけの完走を未達とする

#### Scenario: Claude を使わない単発をゲートまで通す
- **WHEN** Orca で claude の無い PATH と明示 codex-standard を使い ready な一件を流す
- **THEN** 本体の起動に専用 PATH と非ログインシェルの設定を適用する。本体の最初の tool shell で `command -v claude` が exit 1、`command -v codex`、`command -v git`、`command -v gh` がそれぞれ exit 0 であることを記録してから進める。確認に失敗したら未達を記録して試行を止める
- **AND** 専用 PATH の外に `claude` がインストールされていても、本体の最初の tool shell で `claude` が名前で解決できず、`codex`、`git`、`gh` が名前で解決できれば、PATH の検査は合格とする。この検査の完了条件は上記 4 件の終了コードの確認までとし、実行可能ファイルの所在をすべて調べる必要はない
- **AND** 対象 worktree の開始〜終了に該当する Claude 会話セッションが 0 件と集計でき、Draft PR・独立レビュー・ゲートの証拠がある。欠測は 0 と扱わない

#### Scenario: 混在単発と親の退行を確認する
- **WHEN** Claude の役を含む構成の単発と、Codex/Claude の親でそれぞれエピックを流す
- **THEN** 単発の claude -p の起動/回収、両親での二本以上の子・停止・主の子タブの返事・主が許可した子のマージ・親の完了確認を記録し、同じ工程とコメント種別で比較できる
- **AND** 群 6.4 では両親の下で Codex 子がゲート合格後に主へマージを頼むとき、同じ PR/HEAD の現行 thread の最終発言に、対象 PR の画面と操作が分かる `主がこのセッションで次にすること:` の先頭行と、`状態: 主の返事待ち — <対象 PR のマージ待ち>` の最終非空行があることを照合する。親が停止をどう受け、記録先の close 後にどう完了を扱ったかも記録する

#### Scenario: 観測した違いを追跡する
- **WHEN** #1850 の進め方で停止・差異・歯止め不足を観測する
- **THEN** 代表 #1917 の専用コメントの一覧に実操作と観測、修正 issue/PR URL または直さない理由、再試験証拠を残し、元 issue は閉じない

### Requirement: 開始時の版検査で停止した Codex 子を親が検知できる

候補版の完走試験で、別セッションの Codex 子が開始時の版検査で止まり再開に操作が必要な場合、子は停止記録と現行ターンの有効な状態行を残さなければならない（MUST）。初回・reply 再起動の共通開始手順は、開始時の版検査で止まる箇所からこの手順を案内する（MUST）。

#### Scenario: 開始時の版検査で再開に操作が必要になる
- **WHEN** 初回または reply 再起動の `nested` の Codex 子が開始時の版検査で停止し、開始を許可する結果を得るための操作が残っている（例: 印の tuple 不一致で exit 0・`continue`）
- **THEN** 子は開始・委譲を止め、子 issue に版検査の結果・停止理由・再開に必要な操作と確認条件を記録し、現行ターンの発言末尾に `止まった理由:` と最終非空行の `状態: 主の返事待ち — …` を出す。診断投稿だけを停止の記録とせず、承認の停止記録と混同しない。停止記録の投稿に失敗した場合は理由を明示する
- **AND** 起動入力または親入力から始まった子の現行ターンを親の `wait --watch-stopped` が `stopped <子番号>` として拾う。主の直接入力には既存の `owner-away` 条件を適用する

### Requirement: Orca の Codex 親の完走を操作者の介入なしで確かめる

群 6.4 の Codex 親の試験では、実読込 cache からの Codex 子の起動と、同一ターンでの見張りの回収を既存の完了条件まで実機で照合しなければならない（MUST）。

#### Scenario: 主が所定の子タブへの返事と PR マージを行う
- **WHEN** Codex 親の試験エピックを再試行し、主が所定の子タブへの返事と PR マージを行う
- **THEN** 実読込 cache からの Codex 子の起動、同じ親ターンでの見張り結果の回収、各子の `completed` による close と親の完了条件確認の証拠を残す。起動元切替や親の見張りを再開させる操作者入力が必要なら未達とする
