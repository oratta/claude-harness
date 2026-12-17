# codex-worker Specification

## Purpose
Codex の job を Claude Code のサブエージェントと同じ担い手として走らせるための実行基盤を定める。1 件の依頼につき専用の runtime CODEX_HOME を作り、role（implement / spec-write / review / spec-review / impl-review / decider）ごとに砂場と取得経路を決め、認証帰属の照合を行い、1 回の前景実行の結果を標準出力の 1 行 JSON で返す。永続的な台帳・所有権・受領は持たない。

権限の範囲は「Claude のサブエージェントが自分で完了できる作業を、worker の中の担当者も自分で完了できる」ことを基準に決める。書く役は砂場なし（danger-full-access）で動き、Claude のサブエージェントと同じく親の環境で commit・push・GitHub 操作を自分で完了する。PR レビュー役は砂場なしで関連テストを再実行するが、対象を編集しない。他の読む役は書き込み許可を持たず、取得経路だけを Claude 側の同じ役に揃える。砂場なしにした根拠と、揃えられなかった項目は実測の証跡とともに記録する。ここで扱うのは実行と隔離であって品質承認ではなく、job の完了は develop 側の仕様承認・テスト証拠・レビューゲートを代替しない。

## Requirements

### Requirement: 一時領域は親の環境をそのまま引き継ぐ
worker は依頼のために子プロセス用の一時ディレクトリを新規作成してはならない（MUST NOT）。ただし 1 回の前景実行につき 1 つ作る runtime CODEX_HOME（認証情報への link、隔離設定と容量設定を持つ `config.toml`、選択済み account home からコピーした共通管理区画だけを持つ `AGENTS.md` と、既存 Codex 拒否判定の配布・信頼に必要な hook 設定を置く 0700 のディレクトリ）は、この禁止の対象外とする。App Server と子ツールの `TMPDIR` と `TMPPREFIX` は、role によらず worker を起動した親プロセスの値をそのまま引き継がなければならない（MUST）。親に値が無ければ子にも現れてはならず（MUST NOT）、worker が既定値を補ってはならない（MUST NOT）。runtime CODEX_HOME は、親に `TMPDIR` があればその配下に、無ければ実行環境の既定の一時領域に作らなければならない（MUST）。どちらの場合も、その置き場所を理由に子へ渡す `TMPDIR` / `TMPPREFIX` を作ったり書き換えたりしてはならない（MUST NOT）。同時に走る依頼の一時ファイルが同じ親の一時領域に混ざりうることと、依頼が残した一時ファイルの出どころを worker が記録しないことを明示しなければならない（MUST）。この追跡が必要になった場合は Codex 側だけに仕組みを戻してはならず（MUST NOT）、Claude のサブエージェント側にも同じ仕組みを入れて揃えなければならない（MUST）。

画面確認の依頼（`request_kind: "visual-check"`・role `implement`）のときだけ、worker は hook の用意を済ませたあとで、依頼の `codex_home`（選んだ account の home。以下「元の home」）から同梱の marketplace の dir `.tmp/bundled-marketplaces/openai-bundled` と、導入済みのプラグインの dir `plugins/cache/openai-bundled/<名前>`（`browser`・`chrome`・`computer-use`・`unified-computer-use` のうち元の home にあるもの）を、runtime CODEX_HOME の同じ相対位置へコピーし、`config.toml` に `[marketplaces.openai-bundled]`（`source_type = "local"`、`source` はコピー先の絶対パス）とコピーしたプラグインごとの `[plugins."<名前>@openai-bundled"]` `enabled = true` を足さなければならない（MUST）。コピーは link を張らず、元の dir の中の symlink は辿って中身を写さなければならない（MUST）。置き場と 4 つの名前は worker の定数 1 か所にまとめる。元の home の `config.toml` は読まず、`mcp_servers`・他の marketplace・4 つ以外のプラグイン・`browser/`・`computer-use/`・`chrome-native-hosts-v2.json` はコピーしてはならず（MUST NOT）、`cli_auth_credentials_store = "file"` と `[features] apps = false` は残す。元の home の中にファイルを作ったり、変えたり、消したりしてはならない（MUST NOT）。marketplace の `.agents/plugins/marketplace.json` が無い、4 つのプラグインの dir が 1 つも無い、またはコピーに失敗する（先の無い symlink を含む）ときは、App Server を起こさず exit 2・`error_kind: visual_check_tools_unavailable` で返し、runtime CODEX_HOME を残してはならない（MUST NOT）。画面確認以外の依頼の runtime CODEX_HOME には、元の home にこれらがあっても `marketplaces`・`plugins`・`mcp_servers` の節も `.tmp/bundled-marketplaces`・`plugins/` も置いてはならない（MUST NOT）。

入力検査の守備範囲（道具の有無の検査）: 入力元は元の home の中の同梱の marketplace の dir とその `marketplace.json`、4 つのプラグインの dir である。marketplace.json が無い・4 つの dir が 1 つも無い・コピーに失敗する場合に、道具の無い画面確認役を起こすことを拾う。4 つのうち 1 つでもあれば残りが欠けていても通し、dir があれば中身が空や壊れていても通す（道具が動かなければ画面確認役が `画面確認結果: 実行不能` を返す）。Codex の版が上がって置き場や名前が変わった場合は実行不能に倒れ、合格にはならない。プラグインの中身や版の正しさ（署名・版）は確かめない。この検査で道具が動くことまで保証することは完了条件にしない。

入力検査の守備範囲（共通区画の未配布・破損検査）: 入力元は既存の account 選択で決まった account home の `AGENTS.md` であり、worker は配布済みの管理区画を信頼する。AGENTS または管理区画の不在と、マーカーの欠落・逆順・重複を拾う。例えば、有効なマーカーを持つ区画内に意味的に矛盾するルールがあってもこの検査は通し、区画外に一時指示があっても通してコピー対象から除く。正本との鮮度比較や本文の意味検査はせず、コピー成功を Codex が読んで従った証拠としない。穴をすべて塞ぐことは完了条件にせず、未配布・破損時にターン開始前に止まり、有効な管理区画だけを継承できることを完了条件とする。

#### Scenario: 書く役の子が一時領域を見る
- **WHEN** implement の前景実行が開始され、子プロセスが `TMPDIR` と `TMPPREFIX` を読む
- **THEN** どちらも worker を起動した親プロセスの値と一致し、worker が作った子プロセス用の一時ディレクトリは存在しない（runtime CODEX_HOME は認証情報・隔離設定・容量設定・共通管理区画・hook 設定を置くためのものである）

#### Scenario: 親に一時領域の指定が無い
- **WHEN** 親環境に `TMPDIR` も `TMPPREFIX` も無く、選択済み account home に有効な共通管理区画がある状態で前景実行を開始する
- **THEN** 子の環境にもどちらも現れず、worker は一時領域の未指定を理由に開始を拒否せず、既定値を補って渡さない

#### Scenario: 親に一時領域の指定が無い状態で実行する
- **WHEN** 親環境に `TMPDIR` も `TMPPREFIX` も無い状態で前景実行を開始する
- **THEN** runtime CODEX_HOME は実行環境の既定の一時領域に作られ、子の環境には `TMPDIR` も `TMPPREFIX` も現れない

#### Scenario: 選択済み account home の共通区画だけを引き継ぐ
- **WHEN** 有効な管理区画と区画外の一時指示、および MCP 等の設定を持つ account home を選んで worker を起動する
- **THEN** fake app-server から観測する runtime の `AGENTS.md` はその管理区画だけと一致し、区画外の指示や親 config 全体は入らない
- **AND** `config.toml` は毎回 `project_doc_max_bytes = 131072` を生成し、認証リンクと既存の隔離設定を維持する

#### Scenario: 選択先に共通区画が未配布または破損している
- **WHEN** 選択済み account home の AGENTS が無い、管理区画が無い、またはマーカーが欠ける・逆順・重複している
- **THEN** worker は同期が必要だと分かるエラーを返し、ターン開始前に非0で止まり、共通ルール無しで依頼を開始しない

#### Scenario: 画面確認の依頼だけブラウザを操作する道具をコピーする
- **WHEN** 元の home に同梱の marketplace と 4 つのプラグイン（中に元の home の外を指す symlink を含む）、`mcp_servers` を持つ `config.toml`、他の marketplace とプラグインがある状態で、`request_kind: "visual-check"`・role `implement` の依頼を実行する
- **THEN** fake app-server から観測する runtime には marketplace と 4 つのプラグインが symlink を辿った中身で置かれ、`config.toml` には marketplace 1 つとプラグイン 4 つの節だけが足され、`mcp_servers` や他の marketplace・プラグインは入らない
- **AND** 元の home の `config.toml`・`hooks.json`・marketplace の dir・プラグインの dir と symlink の先は実行の前後で変わらず、runtime は実行の終わりに消える

#### Scenario: 画面確認以外の依頼には道具を入れない
- **WHEN** 元の home に同梱の marketplace と 4 つのプラグインがある状態で、`request_kind` の無い依頼をどの role で実行する
- **THEN** runtime の `config.toml` に `marketplaces`・`plugins`・`mcp_servers` の節は無く、`.tmp/bundled-marketplaces` と `plugins/` も作られない

#### Scenario: 画面確認の道具を用意できない
- **WHEN** 画面確認の依頼で、元の home の marketplace.json が無い、4 つのプラグインの dir が 1 つも無い、またはプラグインの dir の中に先の無い symlink がありコピーに失敗する
- **THEN** App Server を起こさず exit 2・`visual_check_tools_unavailable` で返し、runtime CODEX_HOME を残さず、元の home も変えない

#### Scenario: hook 設定を含む runtime を片付ける
- **WHEN** hook を配布した前景実行が成功・失敗・中断で終了する
- **THEN** runtime 内の hook 設定も既存の終了処理で除去され、指定された認証元の hooks/config/requirements と ~/.claude は変更されず、子の TMPDIR/TMPPREFIX の扱いも変わらない

### Requirement: 実 Codex のテスト完走と拒否の証拠を残す
実装は fake 回帰試験に加え、実 Codex implement role で scripts/test.sh 全件の成功件数・総件数・exit code と対象 HEAD を記録しなければならない（MUST）。加えて、worker の中から 127.0.0.1 の待ち受けへの HTTP 到達、git commit と feature branch への git push、Draft PR 作成と記録先へのコメント、ローカルサーバーを立てる外部リポのテストスクリプトの完走を実測し、それぞれのコマンド・出力・exit code を記録しなければならない（MUST）。子シェルの TMPDIR が worker を起動した親の TMPDIR と一致することと、素の mktemp -d を使う外部スクリプトが worker の中で完走することも、実環境で実測して記録しなければならない（MUST）。砂場なしにした role では cwd の外への書き込みが OS に止められないことを境界プローブで確かめ、その結果を記録しなければならない（MUST）。CODEX-WORKER.md に実際の範囲と制約を反映しなければならない（MUST）。

#### Scenario: 実環境の受け入れ結果を記録する
- **WHEN** 対象 HEAD の scripts/test.sh と境界プローブが完了する
- **THEN** 全件成功・exit 0、各操作のコマンド/出力/exit code、砂場なしの role で cwd の外への書き込みが通ることを記録する。件数は過去の1465件を固定せず対象 HEAD の実測値を使う

#### Scenario: 一時領域の引き継ぎを実環境で確かめる
- **WHEN** implement role の worker の中で子シェルが TMPDIR を出力し、mktemp -d を使う外部スクリプトを実行する
- **THEN** 出力された TMPDIR が worker を起動した親の TMPDIR と一致し、スクリプトが完走したこと（コマンド・出力・exit code）が記録される

#### Scenario: 代理実行なしの完走を記録する
- **WHEN** implement role の worker がループバックへの HTTP・git commit・git push・Draft PR 作成・記録先へのコメント・外部リポのテストスクリプトを自分で実行する
- **THEN** 各操作のコマンド・出力・exit code と対象 HEAD が記録され、本体が代理実行した操作は残っていない

### Requirement: 書く役は worker の中でネットワークと Git 操作を自分で完了できる
workspace-write role（implement / spec-write）は OS の砂場なしで実行しなければならない（MUST）: `thread/start` の sandbox は `danger-full-access`、turn の sandboxPolicy は `{'type':'dangerFullAccess'}` とする。approvalPolicy は never を維持しなければならない（MUST）。砂場なしの policy は書き込み範囲とネットワークの項目を持たないので、この role に writableRoots・excludeSlashTmp・excludeTmpdirEnvVar・networkAccess を渡してはならない（MUST NOT）。この role が Claude のサブエージェントと同じく親の環境で cwd の外へも書けることは、Claude 側に対応する隔離が無いことの帰結であり、指示と記録先の証拠で担保する。

一時領域も同じ理由で親の環境を引き継ぐ。詳細は Requirement「一時領域は親の環境をそのまま引き継ぐ」が定める。

#### Scenario: ループバックの待ち受けへ繋ぐ
- **WHEN** implement job の子プロセスが 127.0.0.1 の待ち受けポートへ HTTP する
- **THEN** 応答を受け取れ、砂場もネットワーク遮断も拒否しない

#### Scenario: linked worktree で commit する
- **WHEN** implement job が cwd（linked worktree）で git switch -c と git commit を実行する
- **THEN** `.git` ファイルが指す Git 共通ディレクトリ配下（`worktrees/<この worktree>/` の HEAD.lock / index.lock を含む）への書き込みが拒否されず、branch 作成と commit が成立する

### Requirement: 読む役は書き込みを増やさず取得経路だけ Claude 側の同じ役に揃える
read-only role（spec-review / decider / explore / summarize）は readOnly policy と approvalPolicy never を維持しなければならない（MUST）。read-only role に writableRoots を与えてはならない（MUST NOT）。networkAccess は Claude 側の対応する役が持つ取得手段に合わせなければならない（MUST）: spec-review / explore / summarize は true、読み取り専用ツールだけを持ちシェルを持たない decider は false とする。PR レビュー役 review / impl-review の権限は要件「PR レビュー役は砂場なしで関連テストを再実行する」に従わなければならない（MUST）。

#### Scenario: 独立レビューの役を実行する
- **WHEN** spec-review job が開始される
- **THEN** readOnly policy と approvalPolicy never を保ったまま networkAccess=true で動き、書き込み許可は得ない

#### Scenario: 決める役を実行する
- **WHEN** decider job が開始される
- **THEN** readOnly policy・networkAccess=false・approvalPolicy never で動き、書き込み許可も取得経路も得ない

#### Scenario: 補助の読む役を実行する
- **WHEN** explore / summarize job が開始される
- **THEN** readOnly policy・networkAccess=true・approvalPolicy never を維持し、writableRoots は付かない

### Requirement: 子へ渡す環境変数は親を引き継ぎ、渡してはならない変数だけ落とす
worker は依頼の子プロセスへ、worker を起動した親プロセスの環境変数を引き継がなければならない（MUST）。ただし worker が自分で決める `CODEX_HOME`、Codex 自身が認証に読み指定された CODEX_HOME 以外の課金経路へ移し得る値、および子の git 操作を cwd 以外の checkout へ向け得る `GIT_DIR`・`GIT_WORK_TREE`・`GIT_COMMON_DIR`・`GIT_INDEX_FILE` は落とさなければならない（MUST）。追加の例外として、`DEV_WORKFLOW_CODEX_GUARD_DIR`・`DEV_WORKFLOW_CODEX_GIT_GUARD`・`DEV_WORKFLOW_CODEX_SECRET_GUARD`・`DEV_WORKFLOW_CODEX_ASK_GUARD` は親の指定を引き継がず、配布 helper の実体から解決した repo の adapter ディレクトリと git/secret/ask の各依存 script の絶対パスへ固定しなければならない（MUST）。この4変数は親に無い場合も同じ固定値を設定しなければならない（MUST）。`DEV_WORKFLOW_UNATTENDED` と既存 off 設定はこの例外に含めず、親の値と意味を保持しなければならない（MUST）。TMPDIR と TMPPREFIX は落としてはならず（MUST NOT）、role によらず親の値のまま子へ渡さなければならない（MUST）。引き継ぎが Codex 側の環境変数ポリシーで絞られる場合は、依頼ごとの runtime 設定でその絞りを解かなければならない（MUST）。worker 自身の git 呼び出しは親の環境をそのまま使って行ってはならず（MUST NOT）、固定 allowlist の最小環境で行わなければならない（MUST）。

#### Scenario: worker の中で GitHub を操作する
- **WHEN** implement の子プロセスが gh コマンドで Draft PR を作り issue にコメントする
- **THEN** 認証が子に届いており、代理実行なしで完了する

#### Scenario: 親に別の認証変数がある
- **WHEN** 親環境に Codex 自身が認証に読む変数が設定された状態で依頼を開始する
- **THEN** その変数は子に現れず、実行中 account と指定された CODEX_HOME の identity 検査が通る

#### Scenario: どの役にも一時領域の指定が親の値のまま届く
- **WHEN** 親環境に TMPDIR / TMPPREFIX がある状態で workspace-write role と read-only role の依頼をそれぞれ開始する
- **THEN** どちらの子の環境にも両方が親と同じ値で現れる

#### Scenario: 親が Git のパスを指している
- **WHEN** 親環境に GIT_DIR / GIT_WORK_TREE / GIT_COMMON_DIR / GIT_INDEX_FILE が設定された状態で依頼を開始する
- **THEN** どれも子の環境に現れず、子の git 操作は cwd の linked worktree に向き、worker 自身の linked worktree 必須検査も曲げられない

#### Scenario: guard のパスだけを配布元へ固定する
- **WHEN** 親に4つの guard パス変数が無い場合と別の配置を指す値がある場合に、それぞれ書込役と読取役を起動する
- **THEN** 両方の子に `DEV_WORKFLOW_CODEX_GUARD_DIR` と git/secret/ask の3変数が配布元の絶対パスで設定され、親の指定先は使われず、無人の印・既存 off 設定・TMPDIR/TMPPREFIX とその他の継承対象は親のまま届く

### Requirement: 書く役を砂場なしにした根拠は実測の証跡とともに記録する
書く役を砂場なしにした根拠（第 1 段 = workspace-write ＋ `networkAccess: true` ＋ Git 共通ディレクトリで失敗したコマンド・出力・exit code と、それが砂場の拒否であることの確認）は、変更の記録先に残っていなければならない（MUST）。read-only role（spec-review / decider / explore / summarize）を砂場なしにしてはならない（MUST NOT）。role の砂場の水準を変える変更は、実測の証跡を伴わなければならない（MUST）。PR レビュー役については、実 Codex impl-review が `codex-worker.py run` 経由で bats のテスト 1 ファイルと mktemp を使うテスト 1 件を自分で完走したコマンド・出力・exit code・対象 HEAD を PR に記録しなければならない（MUST）。

#### Scenario: 証跡がないまま緩める
- **WHEN** 書く役の第 1 段の失敗の記録、または砂場の拒否であることの確認が無い状態で、その役に砂場なしの設定を入れようとする
- **THEN** その変更は受け入れられない

#### Scenario: 読む役を砂場なしにしようとする
- **WHEN** spec-review / decider / explore / summarize で完了できない操作を理由に、その role を砂場なしにしようとする
- **THEN** その変更は受け入れられない（これらの role は readOnly policy を維持する）

#### Scenario: PR レビュー役の砂場を外す
- **WHEN** review / impl-review を danger-full-access に変更する
- **THEN** fake 回帰だけでは受け入れず、実 Codex の worker 経由で bats 1 ファイルと mktemp テスト 1 件が exit 0 になった証拠と、cwd 外の一時領域への書き込みが通る実測を PR に残す

### Requirement: 揃えられなかった項目を項目ごとに記録する
Claude のサブエージェントと同じ作業を worker の中で完了できない項目が残った場合、項目ごとに「試したこと・失敗の出力・揃えられない理由」を変更の記録先と CODEX-WORKER.md に残さなければならない（MUST）。揃っていない項目を、揃ったものとして docs や references に書いてはならない（MUST NOT）。

#### Scenario: 一部の操作が揃わないまま終える
- **WHEN** 砂場なしでも完了できない操作が残る
- **THEN** その項目ごとに試したこと・失敗の出力・揃えられない理由が記録され、本体の代理実行が必要な操作としてその項目だけが docs に残る

### Requirement: effort を二段階で検証してから実行する
worker は依頼を受け取ったとき、optional effort の非空文字列、許可キー、定義済み role、`auth.json` を含む CODEX_HOME を静的に検証しなければならない（MUST）。許可キーには optional の `request_kind` を含め、その値は `visual-check` だけ、role は `implement` だけを許し、それ以外（`normal`・空文字・文字列でない値、または `visual-check` で role が `implement` 以外）は App Server を起こさず `invalid_request_kind` で拒否しなければならない（MUST）。モデル名と effort の対応は initialize 後かつ thread/start 前に、指定された CODEX_HOME で起動した account の model/list を使って検証しなければならない（MUST）。系統名を要求したときは、解決後のモデルの supportedReasoningEfforts に対して effort を検証しなければならない（MUST）。固定 enum で対応を推測してはならない（MUST NOT）。

#### Scenario: 静的に不正な request を渡す
- **WHEN** effort が空/非文字列、role が未定義、未知フィールドがある、または CODEX_HOME が利用できない
- **THEN** App Server に turn を送る前に拒否し、同じ形の失敗 JSON と非ゼロ終了コードを返す

#### Scenario: 依頼の種類が画面確認でない
- **WHEN** `request_kind` が `visual-check` 以外（`normal`・空文字・文字列でない値を含む）、または `visual-check` で role が `implement` 以外の依頼を渡す
- **THEN** App Server を起こさず exit 2・`invalid_request_kind` で返し、runtime CODEX_HOME を残さない

#### Scenario: モデル固有の effort が非対応である
- **WHEN** model/list が luna に ultra を広告していないのに luna/ultra を要求する
- **THEN** 非対応 effort を `error_kind` に入れ、thread/start と turn/start を一度も呼ばず、非ゼロで終了する

#### Scenario: 系統名の effort を解決後のモデルで検証する
- **WHEN** model/list が `gpt-5.6-sol` には high を広告し、`gpt-6-sol` には high を広告しない状態で sol/high を要求する
- **THEN** 解決後の `gpt-6-sol` に対して検証し、`unsupported_model_effort` で止まり、旧版の `gpt-5.6-sol` に倒さない

#### Scenario: 一覧に無いモデルまたは一覧取得失敗
- **WHEN** 完全なモデル ID または系統名を要求し、includeHidden=true の全ページに該当する一意なモデルがない（完全 ID は model フィールドの完全一致、系統名は解決規則による）、一覧が不正、または model/list の取得に失敗する
- **THEN** 開始前に原因を返し、既定モデルや別の実行先へ fallback しない。一覧の不正は `model_list_invalid`、取得失敗は `model_list_unavailable` で、系統名でも完全 ID と同じ理由になる

#### Scenario: 広告された新しい effort または hidden モデル
- **WHEN** 明示指定した完全なモデル ID が一覧にあり、その supportedReasoningEfforts の reasoningEffort に要求値が含まれる
- **THEN** 固定 enum や hidden 属性を理由に拒否せず、指定モデルと effort を使用する

### Requirement: effort は turn start のみに渡す
worker は model を thread/start と turn/start の双方へ渡し、明示された effort を turn/start の effort にのみ渡さなければならない（MUST）。系統名を要求したときに両 RPC へ渡す model は解決後のモデル ID とし、request の payload の model は書き換えてはならない（MUST NOT）。effort が省略された依頼では送信時も省略し、payload を補完してはならない（MUST NOT）。指定 CODEX_HOME の identity、role ごとの sandbox・networkAccess、read-only role の writableRoots を持たない readOnly policy を維持しなければならない（MUST）。explore / summarize は本体が汎用サブエージェントとして起こす read-only role なので、spec-review と同じく networkAccess=true としなければならない（MUST）。PR レビュー役には専用要件の dangerFullAccess を使わなければならない（MUST）。

#### Scenario: 明示 effort を送信する
- **WHEN** model=sol の request で sol/high の検証が成功し、sol が gpt-6-sol に解決される
- **THEN** 両 RPC の model は gpt-6-sol、turn/start.effort は high となり、thread/start の effort や config に effort を追加しない

#### Scenario: effort がない request
- **WHEN** model のみを指定した依頼を実行する
- **THEN** model/list で model を照合または解決し、turn/start に effort を載せず、要求値を補完しない

### Requirement: 要求設定と実効設定を ID と共に公開する
worker は execution.version=1 形式で role/requested/effective/evidence を payload と別に保持し、thread_id と turn_id に結び付けなければならない（MUST）。execution には model の解決結果 `model_resolution: {requested, kind, resolved, source}` も入れなければならない（MUST）。`kind` は `family`（系統名）か `exact`（完全なモデル ID）、`resolved` は model/list で選んだモデル ID、`source` は `model/list` とし、解決の前に失敗したときや解決できなかったときは `resolved` を null、`source` を `unavailable` としなければならない（MUST）。公開先は標準出力の 1 行 JSON だけとし、worker が結果をファイルや永続 store に保存してはならない（MUST NOT）。要求値、解決結果、model/list の default を実効値として補完してはならない（MUST NOT）。

#### Scenario: 実効設定を観測できる
- **WHEN** account 照合が成功し、RPC 応答または通知で model/effort を取得する
- **THEN** executor/account/model/effort の要求値と実効値、観測元を別々に JSON に入れ、turn 観測を thread 観測より優先する。worker は差異を理由に失敗扱い・自動再送をせず、差異の判定は JSON を受け取った本体が行う

#### Scenario: 系統名の要求値と解決後の ID を両方公開する
- **WHEN** model=sol の request が gpt-6-sol に解決されて実行される
- **THEN** `execution.requested.model` は `sol`、`execution.model_resolution` は `{requested: "sol", kind: "family", resolved: "gpt-6-sol", source: "model/list"}` となり、`execution.effective.model` は RPC 応答で観測した値だけを持つ

#### Scenario: 実効値または ID が取得できない
- **WHEN** API が effort を返さない、または thread/turn 作成前に失敗する
- **THEN** 不明な実効値/ID は null、観測元は unavailable とし、取得できた role/要求設定/ID だけを返す。解決の前に失敗した場合は `model_resolution.resolved` も null とする

#### Scenario: 前景経路で実効設定を公開する
- **WHEN** 前景実行が完走または失敗して結果を返す
- **THEN** role/requested/effective/evidence/model_resolution と取得できた ID が標準出力の JSON に入り、ファイルへ保存されない

### Requirement: 前景実行はアカウントを依頼された CODEX_HOME で固定する
前景実行は、依頼に載せられた CODEX_HOME を実行アカウントとして固定しなければならない（MUST）。account 名を CODEX_HOME へ解決するために永続 registry を読んではならない（MUST NOT）。依頼の account 名は結果の記録に使うラベルであり、照合の材料にしてはならない（MUST NOT）。照合は、app-server が返した実行中アカウントが、渡された CODEX_HOME の認証情報と一致することで行わなければならない（MUST）。前景実行は 1 件ごとに runtime CODEX_HOME を作り、認証情報への link が実行中に差し替えられていないことを確認し、終了時にその link を外して片付けなければならない（MUST）。runtime CODEX_HOME は、親に `TMPDIR` があればその配下、無ければ実行環境の既定の一時領域にある、所有者だけが読み書きできるディレクトリに置かなければならず（MUST）、app-server とその子に渡す `TMPDIR` / `TMPPREFIX` を変えてはならない（MUST NOT）。結果の `effective.account` には app-server が返した実行中アカウントを入れなければならず（MUST）、依頼の account 名をそのまま写してはならない（MUST NOT）。依頼の account 名は `requested.account` にだけ残さなければならない（MUST）。どの CODEX_HOME を使うかは呼び出し側の責任であることを仕様は明示しなければならない（MUST）。実行中の認証情報の照合は、渡された CODEX_HOME の認証情報から得る ID token の email と account_id が開始時と同じであることで行わなければならず（MUST）、認証情報ファイルの中身全体が同じであることを要求してはならない（MUST NOT）。email または account_id が開始時と違えば、ターンの中断を要求し、理由を `auth_profile_changed` として結果に残さなければならない（MUST）。ターンの待機中に、email と account_id が同じまま認証情報ファイルの中身が変わったときは、その変化ごとに app-server の実行中アカウントを取得し直し、その email が開始時と同じなら中断してはならず（MUST NOT）、違うか取得できなければ `auth_profile_changed` で中断を要求しなければならない（MUST）。ただし、取得の途中で app-server との接続が切れたときはアカウントの変化とみなしてはならず（MUST NOT）、中断を要求せずに理由を `transport_disconnected` として終わらなければならない（MUST）。ターンの待機中に認証情報ファイルが読めないときは、その時点で中断せず読み直さなければならず（MUST）、読めない状態が 5 秒を超えて続いたら `auth_profile_changed` で中断を要求しなければならない（MUST）。ターン開始前の照合は、app-server の実行中アカウントを取得した直後に email と account_id だけを比べ、読めなければ猶予を置かずにターンを開始せず終了しなければならない（MUST）。一度 `auth_profile_changed` で中断を決めたら、その後に認証情報が一致しても読めるようになっても、結果の `error_kind` を `auth_profile_changed` のまま保たなければならず（MUST）、中断を決めた後や停止の合図が出た後に app-server の実行中アカウントを取得し直してはならない（MUST NOT）。

守備範囲: 照合の入力は、依頼の CODEX_HOME の認証情報ファイルで、Codex CLI（app-server 自身や、同じ profile を使う別の codex プロセス）が token 更新で書き換えることがある。この照合が拾いたい誤りは、実行中に別アカウント（email か account_id が違う認証情報）へ置き換わることと、認証情報が読めない状態が続くことの 2 つである。通ることを許す入力は、email と account_id が同じで token の中身だけが違う認証情報（token の持ち主が違っても区別しない）、ChatGPT 側で同じ email のまま中身が差し替わった状態、5 秒以内に元に戻る一時的な読めない状態（壊れた JSON を挟んだ別アカウントへの一時的な切り替えを含む）である。ID token の署名検証や複数 workspace の完全識別はしない。新しく見つかった照合の穴を塞ぎ切ることを、この要件の完了条件にしない。

#### Scenario: 渡された認証情報と実行中アカウントが食い違う
- **WHEN** app-server が返した実行中アカウントが、依頼の CODEX_HOME の認証情報と一致しない
- **THEN** ターンを開始せず、理由を示して終了し、別のアカウントへ切り替えない

#### Scenario: 実行中に認証情報の link が差し替えられる
- **WHEN** ターンの待機中に runtime の認証情報への link が別の場所を指すようになる
- **THEN** ターンの中断を要求し、その理由を結果に残す

#### Scenario: 対応表が指す CODEX_HOME が要求名と食い違う
- **WHEN** 依頼の account 名が意図したものとは別の CODEX_HOME が依頼に載り、そのまま完走する
- **THEN** 結果の実効アカウントには app-server が返した実行中アカウントが入り、依頼の account 名は要求側にだけ残る

#### Scenario: 実行中に同じアカウントの token だけが更新される
- **WHEN** ターンの待機中に元の認証情報ファイルの token が書き換わり、ID token の email と account_id は開始時と同じで、取得し直した実行中アカウントの email も開始時と同じである
- **THEN** ターンを中断せずに続け、結果の `error_kind` を `auth_profile_changed` にしない

#### Scenario: 実行中に別のアカウントへ切り替わる
- **WHEN** ターンの待機中に元の認証情報ファイルが、email または account_id の違う認証情報に置き換わる
- **THEN** ターンの中断を要求し、結果の `error_kind` を `auth_profile_changed` にする

#### Scenario: 識別子は同じだが実行中アカウントが別の email を返す
- **WHEN** ターンの待機中に認証情報ファイルの中身が変わり、ID token の email と account_id は同じだが、取得し直した実行中アカウントの email が開始時と違う
- **THEN** ターンの中断を要求し、結果の `error_kind` を `auth_profile_changed` にする

#### Scenario: 書き換え途中の認証情報ファイルを読む
- **WHEN** ターンの待機中に認証情報ファイルが一時的に読めなくなり、5 秒以内に同じアカウントの内容で読めるようになる
- **THEN** ターンを中断せずに続ける

#### Scenario: 認証情報ファイルが読めない状態が続く
- **WHEN** ターンの待機中に認証情報ファイルが読めない状態が 5 秒を超えて続く
- **THEN** ターンの中断を要求し、結果の `error_kind` を `auth_profile_changed` にする

#### Scenario: 中断を決めた後に認証情報が元に戻る
- **WHEN** ターンの待機中に `auth_profile_changed` で中断を決め、その後の待機中に認証情報ファイルが開始時と同じアカウントの内容で読めるようになる
- **THEN** 結果の `error_kind` は `auth_profile_changed` のままで、中断を決めた後に実行中アカウントを取得し直さない

### Requirement: 前景実行は呼んだプロセスと一緒に終わる
前景実行は、起動時に控えた**祖先の連鎖のいずれか**が消えたことを検知しなければならない（MUST）。連鎖は起動時の親から辿れる祖先すべてを控え、一定間隔で辿り直して控えと突き合わせなければならない（MUST）。直接の親だけを見て判定してはならない（MUST NOT。呼び出し側と前景実行のあいだに shell の wrapper が挟まるため、直接の親は呼び出し元と一致しない）。検知したら実行中のターンの中断を要求し、app-server の子プロセスを含めて終了しなければならない（MUST）。親の消失から、コマンド自身と app-server の両方が終了するまでは 30 秒以内でなければならない（MUST）。app-server の子プロセスを、コマンドと別のセッションで起こしてはならない（MUST NOT）。中断の確認を待つ猶予は、中断要求そのものの応答待ちと検知と後始末の時間を足しても、この 30 秒に収まる長さでなければならない（MUST）。停止要求は、ターンの待機中だけでなく app-server へのすべての要求の直前に確認しなければならない（MUST）。

#### Scenario: 呼び出し元が終了する
- **WHEN** 前景実行と呼び出し元のあいだに shell の wrapper が 1 段ある状態で、その wrapper の親（呼び出し元に当たるプロセス）を、ターンの実行中に終了させる
- **THEN** wrapper が残っていても消失を検知し、コマンドと app-server の両方のプロセスが 30 秒以内に存在しなくなる

#### Scenario: 親が生きている間は走り続ける
- **WHEN** 親プロセスが生きたままターンが続いている
- **THEN** 前景実行は中断を要求せず、ターンの完了まで待つ

### Requirement: 前景実行は停止の合図でターンを中断してから終わる
前景実行は SIGTERM と SIGINT を受けたら、実行中のターンに中断を要求してから終了しなければならない（MUST）。app-server の子プロセスを残してはならない（MUST NOT）。シグナルを受け取った文脈から app-server へ直接要求を送ってはならず（MUST NOT）、停止の合図は親の消失・シグナル・サーバーからの想定外要求のいずれも同じ 1 つの停止要求として扱わなければならない（MUST）。猶予の中で中断の確認が返らない場合は、その旨を結果に残して終了しなければならない（MUST）。

#### Scenario: SIGTERM を受ける
- **WHEN** ターンの実行中の前景実行に SIGTERM を送る
- **THEN** app-server に `turn/interrupt` が届き、コマンドと app-server の両方のプロセスが残らない

#### Scenario: 中断の確認が返らない
- **WHEN** 中断を要求したあと、猶予の中で終了の通知が返らない
- **THEN** 中断未確認であることを結果に残し、app-server を段階的に終了させてコマンドを終える

### Requirement: 前景実行の結果は 1 行の JSON で返す
前景実行は結果を標準出力の 1 行の JSON で返さなければならない（MUST）。成功と失敗で形を変えてはならない（MUST NOT）。JSON は次のキーを含まなければならない（MUST）: 最終回答のテキスト `text`、ターンの終了状態 `status`、使用量 `usage`、要求設定と実効設定を収めた `execution`（既存の `execution.version=1` 形式の `role` / `requested` / `effective` / `evidence`。`requested` は executor / account / model / effort、`effective` と `evidence` は観測した account / model / effort とその観測元。`effective.account` は app-server が返した実行中アカウントであり、`requested.account` の写しであってはならない（MUST NOT））、thread の ID `thread_id`、turn の ID `turn_id`、失敗の理由 `error_kind`、PR レビューの対象比較 `review_integrity`。`review_integrity` は専用要件に従い、PR レビュー以外では null としなければならない（MUST）。取得できなかった項目は `null` とし、要求値や既定値で補完してはならない（MUST NOT）。失敗した実行は非ゼロの終了コードで終わらなければならない（MUST）。app-server がスレッドまたはターンの開始をエラー応答で拒否した場合は、そのサーバーのエラーコードを含む理由を `error_kind` に入れて非ゼロで終わらなければならず（MUST）、自動で再試行してはならず（MUST NOT）、別のアカウントへ振り替えてはならない（MUST NOT）。応答が得られないまま切断・タイムアウトした場合も、受理されたかどうかを判断できないことを示す理由を `error_kind` に入れて非ゼロで終わらなければならない（MUST）。前景経路は所有権の記録を持たないので、この場合に保持する所有は無い。最終回答が一意に定まらない場合は、実行が終端に達していても成功として返してはならない（MUST NOT）。

#### Scenario: ターンが完走する
- **WHEN** 前景実行のターンが完了し、他の失敗がなく、PR レビューなら対象比較も有効である
- **THEN** 標準出力の 1 行 JSON に最終回答・終了状態・使用量・要求設定・観測した model / effort と観測元・thread と turn の ID・review_integrity が入り、終了コードは 0 になる。ただし品質合格そのものは示さない

#### Scenario: ターン開始前に失敗する
- **WHEN** 利用枠の確認やアカウントの照合で失敗し、ターンが始まらない
- **THEN** 同じ形の 1 行 JSON に失敗の理由が入り、観測できなかった項目は `null` のままで、終了コードは非ゼロになる

#### Scenario: サーバーが開始をエラー応答で拒否する
- **WHEN** スレッドまたはターンの開始の要求に対して app-server がエラー応答を返す
- **THEN** そのエラーコードを含む理由が `error_kind` に入った同じ形の 1 行 JSON を出し、再試行も別アカウントへの振り替えもせずに非ゼロで終わる

### Requirement: 前景実行は同時実行の枠管理と作業ディレクトリの排他を持たない
前景実行は account ごとの同時実行上限を判定してはならず（MUST NOT）、作業ディレクトリの排他を取ってはならない（MUST NOT）。ターン開始前の利用枠の確認は行わなければならず（MUST）、同時に走っている件数は 1 として扱い、余裕率は依頼の指定（既定値あり）を使わなければならない（MUST）。この結果として失われる 2 つの性質を仕様は明示しなければならない（MUST）: 同じ account へ同時に投げられる件数を worker が制限しないこと、同じ作業ディレクトリへ同時に投げられることを worker が拒まないこと。この 2 つは呼び出し側が作業ディレクトリを 1 件ずつ割り当てることで担保し、Codex 側だけに仕組みを戻してはならない（MUST NOT）。必要になった場合は Claude のサブエージェント側にも同じ仕組みを入れて揃えなければならない（MUST）。

#### Scenario: 利用枠を使い切っている
- **WHEN** ターン開始前の利用枠の確認で、余裕率を足すと上限を超える
- **THEN** ターンを開始せず、理由を示して終了する

#### Scenario: 同じ作業ディレクトリへ 2 件投げる
- **WHEN** 同じ作業ディレクトリを指す前景実行を 2 件起動する
- **THEN** worker はどちらも拒まず、排他の判定を行わない

### Requirement: 前景実行だけを入口にする
worker は依頼ファイルを受け取って 1 回のターンを実行し終了する `run` だけを公開実行入口として持たなければならない（MUST）。この入口は app-server への接続、指定 CODEX_HOME によるアカウント固定、model と effort の検証、role ごとの砂場の決定、ターン開始前の利用枠確認、ターンの完走を 1 プロセス内で行わなければならない（MUST）。job や account の永続 store、ownership、run directory を作成・参照してはならず（MUST NOT）、それらのパスを指定する引数や lifecycle subcommand を受け取ってはならない（MUST NOT）。

#### Scenario: 永続状態を作らずに完走する
- **WHEN** 偽の app-server を使って `run` の依頼を完走させる
- **THEN** SQLite、run JSON、ownership、job directory のいずれも作られず、コマンドは 1 行 JSON を出して終了する

#### Scenario: 廃止済み lifecycle command を指定する
- **WHEN** `register`、`submit`、`status`、`result`、`cancel`、`ack`、`send`、`reap` のいずれかを指定する
- **THEN** 引数解析で拒否し、永続状態を作らず、`run` へ暗黙変換しない

### Requirement: 系統名は委譲の直前に model/list から最新版へ解決する
worker は request の model が正規表現 `^[a-z]+$` に一致するとき、それを系統名として扱い、initialize と account 照合の後かつ thread/start の前に、指定された CODEX_HOME で起動した account の model/list（`includeHidden: true`、全ページ）から実際のモデル ID に解決しなければならない（MUST）。候補は `hidden` が `true` でなく、`model` フィールドが `^gpt-<版>-<系統名>$`（`<版>` は `[0-9]+(\.[0-9]+)*`）に完全一致する entry とし、版を数値の並びとして末尾の 0 を除いて比べ、最も新しい 1 件を選ばなければならない（MUST）。候補が 0 件なら `model_not_available`、最も新しい版の entry が 2 件以上なら `model_not_unique` で止まり、thread/start と turn/start を一度も呼ばず、別モデル・別 account・別 provider に fallback してはならない（MUST NOT）。系統名の固定の列挙を持ってはならない（MUST NOT）。model が `^[a-z]+$` に一致しないときは完全なモデル ID として、従来どおり `model` フィールドの完全一致で照合しなければならない（MUST）。経路（系統名・完全 ID）を問わず、model/list の全ページに `hidden` が真偽値以外の entry が 1 件でもあれば、その entry が照合対象かどうかにかかわらず `model_list_invalid` で止まらなければならない（MUST）。`hidden` キーが無い entry は表示扱いとする。系統名の経路でも、候補 0 件・非一意以外の失敗（一覧が不正・一覧の取得に失敗）は完全 ID と同じ `model_list_invalid` / `model_list_unavailable` で止まらなければならない（MUST）。

守備範囲: `model` は、組み込み役割表・外部 profile-file・旧形式 `--model` のいずれかから resolver がそのまま写した値で、利用者自身が書く設定である（外部からの信頼できない入力ではない）。この要件が拾いたい誤りは、要求した系統に表示モデルが無いこと、最新版が 1 件に決まらないこと、一覧が不正または取得できないことの 3 つで、いずれも別モデルに倒さず止める。通ることを許す入力は、`sol` / `luna` / `astra`、列挙していない系統名（`terra` 等）、版を固定した完全 ID（`gpt-5.6-sol`）、hidden のモデルの完全 ID 指定（`gpt-reserve`）である。守らないものは次のとおり: 系統名の打ち間違いと提供されていない系統は区別せず、どちらも同じ `model_not_available` とする。OpenAI が `gpt-<版>-<系統名>` の形を変えた場合は、利用者が完全 ID を書くか規則を直して対処する。英小文字だけの完全 ID が将来現れた場合に系統名と誤分類されることは受け入れる。新しく見つかった照合の穴を塞ぎ切ることを、この要件の完了条件にしない。

#### Scenario: 現在の一覧で三つの系統名を解決する
- **WHEN** model/list が `gpt-6-astra`、`gpt-6-sol`、`gpt-6-luna`、`gpt-5.6-sol`、`gpt-5.6-terra`、`gpt-5.6-luna`、`gpt-5.5` を表示し、`gpt-reserve` と `codex-auto-review` を hidden で返すフィクスチャで、model=sol、luna、astra の request をそれぞれ実行する
- **THEN** それぞれ `gpt-6-sol`、`gpt-6-luna`、`gpt-6-astra` に解決され、thread/start と turn/start の model には解決後の ID が渡る

#### Scenario: 該当する系統のモデルが無い
- **WHEN** model/list に `gpt-<版>-sol` の形の表示モデルが 1 件も無い（hidden の `gpt-7-sol` だけがある場合を含む）状態で model=sol を要求する
- **THEN** `error_kind` を `model_not_available` とし、thread/start と turn/start を呼ばず、非ゼロで終了する

#### Scenario: 最新版が 1 件に決まらない
- **WHEN** model/list に `gpt-6-sol` が 2 件ある、または `gpt-6-sol` と `gpt-6.0-sol` が並存する状態で model=sol を要求する
- **THEN** `error_kind` を `model_not_unique` とし、thread/start と turn/start を呼ばず、非ゼロで終了する

#### Scenario: 版を数値として比べる
- **WHEN** model/list に `gpt-5.9-sol` と `gpt-5.10-sol` があり、`gpt-6-sol-mini` もある状態で model=sol を要求する
- **THEN** `gpt-5.10-sol` に解決し、後ろに語が続く `gpt-6-sol-mini` は候補にしない

#### Scenario: 完全なモデル ID は従来どおり照合する
- **WHEN** model=gpt-5.6-sol、または hidden の `gpt-reserve` を要求する
- **THEN** 系統名の解決を行わず、`model` フィールドの完全一致で 1 件を選び、hidden でも受理する

### Requirement: 前景実行の結果は実行の開始と終了の時刻を持つ
前景実行の結果の 1 行 JSON は、「前景実行の結果は 1 行の JSON で返す」のキーに加えて、実行の開始の時刻 `started_at` と終了の時刻 `ended_at` を含まなければならない（MUST）。値は UTC の ISO8601 で秒までの `YYYY-MM-DDTHH:MM:SSZ` とする。`started_at` は依頼を読む前に取り、`ended_at` は一時領域を片付けたあと結果を出す直前に取る。どちらも時計から必ず取れる値なので、成功・失敗・ターンが始まらなかった場合を問わず `null` にしてはならない（MUST NOT）。`started_at` は `ended_at` より後であってはならない（MUST NOT）。

#### Scenario: ターンが完走した結果に時刻が入る
- **WHEN** 前景実行のターンが完了する
- **THEN** 1 行 JSON の `started_at` と `ended_at` は `^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$` に一致し、`started_at` は `ended_at` 以前で、どちらも呼び出し側が worker を起動した前後の時刻の範囲に入る

#### Scenario: ターン開始前に失敗した結果にも時刻が入る
- **WHEN** 利用枠の確認やアカウントの照合で失敗し、ターンが始まらない
- **THEN** 同じ形の 1 行 JSON に `started_at` と `ended_at` が同じ書式で入り、`null` ではない

### Requirement: PR レビュー役は砂場なしで関連テストを再実行する
review / impl-review は Claude の PR レビュアーと同じく OS の砂場なしで動かなければならない（MUST）。thread/start の sandbox は danger-full-access、turn/start の sandboxPolicy は `{"type":"dangerFullAccess"}`、approvalPolicy は never としなければならない（MUST）。writableRoots・excludeSlashTmp・excludeTmpdirEnvVar・networkAccess を policy に足してはならない（MUST NOT）。対象の編集禁止は指示で伝え、関連テスト用の一時書き込みを許さなければならない（MUST）。

#### Scenario: 二つの PR レビュー role を起動する
- **WHEN** review または impl-review の依頼を worker で起動する
- **THEN** 両 role は同じ danger-full-access / dangerFullAccess / approvalPolicy never で動き、親の一時領域を使う bats や mktemp テストを自分で流せる

### Requirement: PR レビュー対象の前後比較を機械可読で返す
worker は review / impl-review の開始前と終了後に cwd の HEAD と全 untracked を含む porcelain v1 の git status を比較しなければならない（MUST）。結果 JSON の review_integrity に valid / reason / before / after を返し、差または取得失敗では valid=false・exit 2 にしなければならない（MUST）。前を取得できなければ起動してはならない（MUST NOT）。無効な結果を合格の根拠にしてはならない（MUST NOT）。

**守備範囲（対象の前後比較）**: ①入力元は、依頼の cwd を対象に Git 用最小環境で開始前と終了後に取得する `git rev-parse HEAD` と `git status --porcelain=v1 --untracked-files=all -z` の出力である。②拾う誤りは、HEAD の差、tracked の状態変化、untracked の追加・削除、前後いずれかの取得失敗を有効な比較として返すことである。③開始時から dirty でも前後が同一なら有効としてよい。対象外・ignored ファイル・status が同じままの内容変更・途中の変更と復元は検出せず通してよい。書き込み自体を防ぐ仕組みではなく、排他や自動復元は行わない。④これらの観測外の変更を含め、検出の穴をすべて塞ぎ切ることを、この要件の完了条件にしない。

#### Scenario: HEAD と status が一致する
- **WHEN** `git rev-parse HEAD` と `git status --porcelain=v1 --untracked-files=all -z` の前後の出力が両方取得でき、一致する
- **THEN** review_integrity は valid=true、reason=null、before/after は取得した head/status を持ち、ほかに失敗がなければ exit 0 となる。開始時から dirty でも前後が一致すれば比較は有効とする

#### Scenario: HEAD だけが変わる
- **WHEN** レビュー前後で status は一致するが HEAD が異なる
- **THEN** valid=false、reason=target_changed とし、両 snapshot を返して exit 2 になる。既存 error_kind がなければ review_target_changed を入れ、completed の本文があっても合格の根拠にしない

#### Scenario: git status が変わる
- **WHEN** HEAD は同じでも tracked の状態または untracked の追加・削除が status の前後差となる
- **THEN** valid=false、reason=target_changed、exit 2 とし、変更を自動で戻さず、比較の前後の出力を JSON に保持する

#### Scenario: snapshot を取得できない
- **WHEN** 開始前または終了後の HEAD/status の取得が失敗する
- **THEN** valid=false、reason=snapshot_failed、取得できない snapshot は null とし、既存 error_kind がなければ review_snapshot_failed を設定して exit 2 となる。開始前の失敗なら thread を起動しない

#### Scenario: ターンが失敗または中断する
- **WHEN** 開始 snapshot を取得した PR レビューのターンが失敗または中断する
- **THEN** app-server 終了後にも snapshot の取得を試し、比較結果と既存の error_kind・usage・ID を残す。比較が有効でも実行の失敗を成功に変えない

#### Scenario: 観測できる範囲の限界を記録する
- **WHEN** PR レビュー役の権限と比較の保証を説明する
- **THEN** 対象外・ignored ファイル・status が同じままの内容変更・途中の変更と復元は検出できず、書き込み自体を防ぐ仕組みではないと明記する。排他や自動復元は追加しない

### Requirement: thread/start の遅延を有限の期限で待つ
worker は thread/start の待ち時間を実測して上限と根拠を記録し、二十秒の応答を rpc_timeout にせず受け取れなければならない（MUST）。無応答では記録した有限上限で rpc_timeout として停止し、自動再送してはならない（MUST NOT）。既存の中断・終了・account 固定と他 RPC の期限を維持しなければならない（MUST）。

守備範囲: 入力元は thread/start の送信と応答の単調時刻、停止要求と既存の残り予算。遅い応答の早期打切りと無限待ちを防ぐ。上限内の遅延は通す。並行数を原因と断定せず、将来の全ての負荷を成功させることを完了条件にしない。

#### Scenario: 二十秒で応答する server
- **WHEN** fake app-server が thread/start へ二十秒後に応答し、後続の turn は正常終了する
- **THEN** worker は rpc_timeout を返さず完了し、要求と実効値・thread/turn と結果の既存契約を維持する

#### Scenario: 応答が無い server
- **WHEN** fake app-server が thread/start に応答しない
- **THEN** 記録した上限で rpc_timeout を返し、server を終了・回収する。同じ要求を自動で再送しない

#### Scenario: 待っている間に中断する
- **WHEN** thread/start の待機中に停止要求または呼出元の終了を受ける
- **THEN** 通常の停止猶予と残り時間を優先し、thread/start の延長を理由に process を残さない
