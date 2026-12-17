## MODIFIED Requirements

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
- **AND** 開始入力そのもの（単発の初回入力、エピックの子の初回と reply 再起動の入力）に、環境変数を `printenv` や `env` で読まず `echo "${名前:-unset}"` で 1 つずつ読む指示を、共通手順を読む指示より前に書く。本体は共通手順を読む前の最初の tool 実行からこの読み方に従う
- **AND** 共通手順に従い、必要な非秘密の環境変数だけを `echo "${名前:-unset}"` で個別に読み、まとめて出力するコマンドや `printenv`、`env` で値を取得しない。本体は自分の thread ID を `echo "${CODEX_THREAD_ID:-unset}"` で得て登録・計測し、`unset` は欠測として扱う。子は一時 home を `echo "${CODEX_HOME:-unset}"` で確認する。共通手順や照合に必要な値が得られなければ開始・委譲を止める

#### Scenario: エピックの Codex 子が候補版で開始する
- **WHEN** 群 6.3 または 6.4 で、当該子の issue に対して候補の印を発行し、Codex 子を初回起動または reply で再起動する
- **THEN** 親は実読込 cache（`verified.json` の `installed_path`）の `scripts/epic-dispatch.sh` で子を起動し、候補 worktree の dispatch に切り替えない。状態記録と現行 thread の最初の入力で候補情報と子の URL を照合する。子は実際に選ばれた一時 home と実読込 cache で固定の候補照合を行い、その子の URL と `--preview-worktree` 付きの開始時検査で `preview` または `same` を確認して進む。欠落・不一致や開始時の `continue` で進まず、候補を補う親の追加入力を要した試行は未達とする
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

### Requirement: Orca の Codex 親の完走を操作者の介入なしで確かめる

群 6.4 の Codex 親の試験では、実読込 cache からの Codex 子の起動と、同一ターンでの見張りの回収を既存の完了条件まで実機で照合しなければならない（MUST）。

#### Scenario: 主が所定の子タブへの返事と PR マージを行う
- **WHEN** Codex 親の試験エピックを再試行し、主が所定の子タブへの返事と PR マージを行う
- **THEN** 実読込 cache からの Codex 子の起動、同じ親ターンでの見張り結果の回収、各子の `completed` による close と親の完了条件確認の証拠を残す。起動元切替や親の見張りを再開させる操作者入力が必要なら未達とする
- **AND** 子とその役は、試験で意図した `.env` の拒否のほかに secret guard の拒否で止まらず、Draft PR とゲートまで進む。環境変数の読み取りなどで拒否されて止まり、子への返事や役の再起動を要した試行は未達とし、拒否されたコマンドの全文を記録する

## ADDED Requirements

### Requirement: develop の作業役に環境変数の読み方と拒否の報告を先に渡す
develop の作業役（W）の共通指示は、環境変数を `printenv` や `env` で読まず、必要な非秘密の変数だけを `echo "${名前:-unset}"` で 1 つずつ読むよう指示しなければならない（MUST）。hook にコマンドを拒否されたときは、打ったコマンドの全文と拒否の理由として受け取った文を return に書くよう指示しなければならない（MUST）。破壊的 git 操作を拒否されたら打ち直さず止まる既存の規則は変えない。secret guard の拒否の規則は変えない（MUST NOT）。

**守備範囲**。入力は作業役の共通指示と、作業役が実際に打つコマンドである。拾いたい誤りは、作業役が名前を付けた `printenv` などで secret guard に拒否されて止まり、Codex の作業役では一時 home が消えて何を打ったか分からなくなることである。指示に従わないコマンドを機械的に防ぐことと、Claude で動く作業役と Codex で動く作業役の違いを検査することは完了条件にしない。

#### Scenario: 作業役が比較用 checkout の場所を確かめる
- **WHEN** 作業役が `CLAUDE_HARNESS_DEV_DIR` などの環境変数の値を知る必要がある
- **THEN** 共通指示に従って `echo "${CLAUDE_HARNESS_DEV_DIR:-unset}"` で読み、`printenv` / `env` は使わない

#### Scenario: 作業役が hook に拒否される
- **WHEN** 作業役のコマンドが hook に拒否される
- **THEN** 作業役は return に打ったコマンドの全文と受け取った拒否の文を書く。環境変数の読み取りが拒否されたなら、共通指示の読み方で読み直して進めてよい
