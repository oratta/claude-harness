## MODIFIED Requirements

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

### Requirement: effort は turn start のみに渡す
worker は model を thread/start と turn/start の双方へ渡し、明示された effort を turn/start の effort にのみ渡さなければならない（MUST）。系統名を要求したときに両 RPC へ渡す model は解決後のモデル ID とし、request の payload の model は書き換えてはならない（MUST NOT）。effort が省略された依頼では送信時も省略し、payload を補完してはならない（MUST NOT）。指定 CODEX_HOME の identity、role ごとの sandbox・networkAccess、read-only role の writableRoots を持たない readOnly policy を維持しなければならない（MUST）。explore / summarize は本体が汎用サブエージェントとして起こす read-only role なので、spec-review と同じく networkAccess=true としなければならない（MUST）。PR レビュー役には専用要件の dangerFullAccess を使わなければならない（MUST）。

#### Scenario: 明示 effort を送信する
- **WHEN** model=sol の request で sol/high の検証が成功し、sol が gpt-6-sol に解決される
- **THEN** 両 RPC の model は gpt-6-sol、turn/start.effort は high となり、thread/start の effort や config に effort を追加しない

#### Scenario: effort がない request
- **WHEN** model のみを指定した依頼を実行する
- **THEN** model/list で model を照合または解決し、turn/start に effort を載せず、要求値を補完しない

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

## ADDED Requirements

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
