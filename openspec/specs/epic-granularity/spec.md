# epic-granularity Specification

## Purpose
エピックの作業項目を、単独で取り消せるユーザー体験の変更と、別リポジトリ・承認待ちの境界で子にまとめる。容量は子を分ける理由にせず、作業者を手渡す見込みと上限の確認が入る見込み、1 本にした場合との消費の差を読める、再現可能な計画を提供する。

## Requirements

### Requirement: 計算スクリプトは作業項目と実効上限を JSON で受け取る

計算スクリプトは schema_version=2 の入力として、各項目の id、repo、experience（項目が属するユーザー体験の変更の名前。空でない文字列）、capabilities、depends_on、sanctuary、approval_wait、読む／直すファイルの予定読取出力量と出典、変更行数、追加保持 tokens・出典を受け取らなければならない（MUST）。files[] の各要素は path、access（read/edit）、read_id、read_scope、tokens、source を必須とする（SHALL）。起動 tokens、文脈の余裕、実効文脈／累計上限と出典、W 上限と使用枠数も必須とし、既存 issue URL は任意とする（SHALL）。例外の申告は、合流先の experience を書く minor_of（任意）と、その理由を書く minor_reason（minor_of を付けたら必須の空でない文字列。minor_of が無いときは付けてはならない）で受け取る（SHALL）。小ささを測る閾値を計算器に置いてはならない（MUST NOT）。上限の既定値を計算器に内蔵してはならない（MUST NOT）。path・access は入力に保持し、計算器は編集競合を判定しない（SHALL）。

#### Scenario: 読む予定の出力を特定して申告する
- **WHEN** files[] の一つの読取出力を入力する
- **THEN** read_id は複数項目で共有する予定の一つの読取出力を識別する空でない文字列、read_scope は固定 revision の行範囲、diff の対象 revision と hunk、検索条件など、読む出力を特定する空でない文字列である。tokens はその出力の非負整数の量であり、全文を読む場合だけ全文量となる

#### Scenario: 既存 issue を項目に展開して入力する
- **WHEN** 1 件の既存 issue から得た 2 項目に、同じ source_issues URL と別々の読む／直すファイル、capability、依存、変更行数を与える
- **THEN** 計算器はその 2 項目を個別に扱い、元 issue 1 本を必ず子 1 本に固定する制約を加えない

#### Scenario: 未知の量を省略しない
- **WHEN** files[] の read_id、read_scope、tokens、または変更行数、起動 tokens、余裕、実効上限のいずれかを欠いた入力を渡す
- **THEN** 計算器は不足フィールドを示して exit 1 になり、0 や内蔵の上限で置き換えない

#### Scenario: 旧形式の入力を渡す
- **WHEN** schema_version=1 の入力、または experience を欠いた項目・空文字列の項目を渡す
- **THEN** 計算器は該当するフィールドを示して exit 1 になり、experience を id や source_issues から補わない

### Requirement: 計算スクリプトは不正な入力を計画にしない

計算器は欠落、重複 id、未知／自己／循環依存、不正 repo／path、空 capability、不正な量・枠数、空の read_id／read_scope、不正な例外の申告、および入力内の同一読取キー (repo, path, read_id) の read_scope または tokens の矛盾を診断して exit 1 にしなければならない（MUST）。非有限値、負数、整数欄の bool、occupied > max_parallel を許してはならない（MUST NOT）。不正な例外の申告とは、minor_of が未知の experience である、自分の experience である、同じ repo にその experience を持ち minor_of も approval_wait も付かない項目が無い、approval_wait=true の項目に付いている、minor_of だけがあり minor_reason が無い・空である、minor_reason だけがある、のどれかである（MUST）。group にまとめた結果、group 間の依存が循環するときも exit 1 とし、循環に含まれる項目の id を診断して experience の付け直しを求めなければならない（MUST）。循環を避けるために experience の違う group を計算器が併合してはならない（MUST NOT）。正常入力では並び順によらず同じ計画を返す（SHALL）。

**守備範囲（入力検査）**: 入力の出どころは、本体／LLM が issue の作業を洗い出し、予定読取出力量・変更行数・上限・枠数と出典を申告した JSON である。どの項目が同じユーザー体験の変更か、例外に当たるほど小さいかも申告である。拾う誤りは、この要件に列挙した形式・値・入力内の参照関係や同一読取キーの不整合である。形式と参照関係が正しく、申告 tokens が実物と違う入力、experience の付け方や minor_of の理由の中身が基準に合わない入力は通してよい。CLI は範囲の意味や実物を照合せず、repo ファイルや会話ログを読み直して申告の真偽を検証しない。作業の列挙漏れや出典の内容まで突き合わせ、すり抜ける入力の穴を塞ぎ切ることは、この入力検査の完了条件にしない。

#### Scenario: 同一読取キーの申告が矛盾する
- **WHEN** 同じ (repo, path, read_id) に対して read_scope または tokens が異なる入力を渡す
- **THEN** exit 1 になり、矛盾したキーとフィールドを診断する。最大値でまとめたり、別の子に配置して続行したりしない

#### Scenario: 循環依存を渡す
- **WHEN** A が B、B が A に依存する入力を渡す
- **THEN** exit 1 になり、循環に含まれる id を診断する

#### Scenario: 不正値を渡す
- **WHEN** tokens=true、負の変更行数、未知の依存 id、絶対パスまたは `..`、occupied が max_parallel 超の入力をそれぞれ渡す
- **THEN** それぞれ exit 1 になり、不正フィールドを診断する

#### Scenario: 入力順を変える
- **WHEN** 同じ項目、files、依存配列の順番だけを変えて実行する
- **THEN** group id、所属、依存、数値を含む JSON 出力が同一になる

#### Scenario: 例外の申告が不正である
- **WHEN** minor_of が、未知の experience・自分の experience・合流先が承認待ちの項目だけの experience・別の repo にしか無い experience である入力、承認待ちの項目に付いた入力、minor_reason の無い入力、minor_reason だけの入力をそれぞれ渡す
- **THEN** それぞれ exit 1 になり、項目の id と不正なフィールドを診断する

#### Scenario: 例外の項目どうしが互いを合流先にする
- **WHEN** 項目 A が experience=X・minor_of=Y、項目 B が experience=Y・minor_of=X で、ほかに X・Y の項目が無い入力を渡す
- **THEN** minor_of の付かない合流先が無いので exit 1 になる

#### Scenario: group の間で依存が循環する
- **WHEN** A1 と A2 が体験 X、B が体験 Y で、B が A1 に、A2 が B に依存する入力を渡す
- **THEN** 項目の依存は循環していなくても exit 1 になり、A1・A2・B を含む循環を診断して experience の付け直しを求める

### Requirement: 計算スクリプトは総消費と累計計測対象を区別する

計算器は #1799 の確定コメントを出典に、総消費 T=ceil(9,900,000+49.9×F)、累計 E=ceil(8,200,000+18,650×L)、計画用累計 S=ceil(1.6×E) を別々に出さなければならない（MUST）。F は子内の (repo, path, read_id) ごとに重複排除した予定読取出力 tokens の和、L は追加＋削除行数の和とする（SHALL）。同じファイルの別範囲・部分的に重なる別出力も加算し、同じ出力を再取得する予定は別 read_id で計上する（SHALL）。T を累計上限と比較したり、対数回帰の未記載係数や総消費用 1.37 を累計へ使ってはならない（MUST NOT）。

#### Scenario: 同じ読取出力を共有する項目をまとめる
- **WHEN** 2 項目が同一 (repo, path, read_id) と同じ read_scope の 1,000 tokens の読取出力を共有し、変更行数が合計 100、係数は既定設定である
- **THEN** F=1,000、T=9,949,900、E=10,065,000、S=16,104,000 を返し、その読取出力を 2 回加算しない

#### Scenario: 同じファイルの異なる読取出力を使う
- **WHEN** 同じ repo/path に異なる read_id の 1,000 tokens と 2,000 tokens の読取出力を与える
- **THEN** 別範囲や部分的に重なる範囲でも F=3,000 になり、同じ出力の再取得を別 read_id で申告した場合も加算する

#### Scenario: 計測対象を表示する
- **WHEN** 計算結果を読む
- **THEN** T は本体＋Claude サブエージェント、E/S は本体を除く Claude サブエージェント＋Codex と識別でき、回帰の外挿と不確かさが明記される。読取量と共有は計画上の仮定であり、過去の実測量や #1799 と同じ予測精度が検証済みとは表示しない

### Requirement: 計算スクリプトは W の保持文脈を見積もる

計算器は C=起動 tokens＋余裕 tokens＋F＋項目の追加保持 tokens の和を出さなければならない（MUST）。ファイル数ではなく予定読取出力量を使い、同一読取キーだけを子内で 1 回数える（SHALL）。文字数から入力を準備する手順には Read 0.77、Bash 0.65 tokens/文字を切上げ換算し、revision、範囲、出力文字数、換算方法を source に残す例を用意する（SHALL）。生成した本文などの保持出力は F と追加保持量で二重計上してはならない（MUST NOT）。

#### Scenario: 起動分と出力分も含める
- **WHEN** 起動 40,000、余裕 10,000、F=30,000、項目の追加保持量の和が 15,000 である
- **THEN** C=95,000 を返し、予定読取出力量 30,000 だけを文脈見積もりとして使わない

### Requirement: 計算スクリプトは出典付き設定から容量の見込みを出す

係数は出典 URL・版付きの設定から読み、上限の値は入力だけから読まなければならない（MUST）。既定の計画用上限は実効上限の 0.8 倍を切り捨てた値とする（SHALL）。group ごとに、W を手渡す見込み回数 expected_handoffs と、上限の確認が入る見込み回数 expected_cap_checks を出さなければならない（MUST）。C や S が計画用上限を超えることを、group を分ける理由・項目を配置しない理由・終了コードを変える理由にしてはならない（MUST NOT）。0.8 は政策値、1.6 は停止例の中央値に基づく計画係数であり、精度保証と表示してはならない（MUST NOT）。

- expected_handoffs: 1 体あたりの枠＝計画用文脈上限 −（起動 tokens＋余裕 tokens）として、`max(0, ceil((F＋追加保持量の和) / 枠) − 1)`。枠が 0 以下なら null とし、warnings に理由を書く
- expected_cap_checks: `max(0, ceil(S / 計画用累計上限) − 1)`。計画用累計上限が 0 なら null とし、warnings に理由を書く

**守備範囲（設定検査と容量の見込み）**: 入力の出どころは、検査済み JSON の申告量・実効上限・出典と、版・出典付きの係数設定である。拾う誤りは、設定の出典欠落・不正な係数や余裕率、C/S と各計画用上限からの見込み回数の計算違い、超過を理由に分割・配置不能・exit 2 にすることである。たとえば形式が正しい申告 tokens が実物より小さく、見込み回数が実際の手渡しより少なく出る入力は通してよい。出典 URL の内容や申告上限の権限の真偽は本体が確認し、CLI は取得・照合しない。実際の消費や手渡しの回数が見込みと合うことは、この設定検査・見込みの完了条件にしない。

#### Scenario: 文脈だけが余裕を超える
- **WHEN** context_cap=150,000、起動 40,000、余裕 10,000 で、同じ体験の項目の C が 120,001 になる
- **THEN** exit 0 で 1 group を返し、expected_handoffs=1、context_margin=-1 を示す。C=120,000 なら expected_handoffs=0 になる

#### Scenario: 累計だけが余裕を超える
- **WHEN** record_cap=30,000,000 で、同じ体験の項目の S が 24,000,001 になる
- **THEN** exit 0 で 1 group を返し、expected_cap_checks=1、record_margin=-1 を示す。S=24,000,000 なら expected_cap_checks=0 になる

#### Scenario: 単独の項目が計画用上限を何倍も超える
- **WHEN** 必要な読取出力だけで計画用文脈上限を超える 1 項目を渡す
- **THEN** exit 0 でその項目の group を返し、読取量を切り詰めず、expected_handoffs を 1 以上にする

#### Scenario: 見込みを計算できる枠が無い
- **WHEN** 起動 tokens と余裕 tokens の和が計画用文脈上限以上である
- **THEN** exit 0 で、expected_handoffs は null、warnings に枠が無いことを示す

#### Scenario: 上限と係数を独立して変更する
- **WHEN** 出典付きの別の実効上限を入力する、または係数設定を差し替える
- **THEN** 指定された値で再計算し、出力にその出典と係数版を示す。既存上限の設定元は書き換えない

#### Scenario: 出典のない設定は使わない
- **WHEN** 設定に source URL がない、余裕率が 0/1 以上、係数が負／非有限である
- **THEN** exit 1 になり、内蔵の係数で続行しない

### Requirement: 計算スクリプトの過去エピックへの適用を再現できる

細かく分割された過去のエピック 2 件以上について、GitHub の実データから構成した、読取計画の仮定付き再計画の入力・出力と比較記録を残さなければならない（MUST）。当時の実読取量・最大文脈の復元や、当時の消費・上限遵守の実証とは表示してはならない（MUST NOT）。比較は元と計算後の子数、項目対応・依存・W 枠、全子の T/E/S/C、手渡しと上限確認の見込み回数、1 本にした場合の E、実効／計画用上限と余裕（負もありうる）、減らない場合の理由、再実行コマンドと exit code を含む（SHALL）。子数の減少自体は必須にしない（SHALL）。両 fixture の experience は、元の子 issue 1 件を 1 つのユーザー体験の変更とみなした仮定（`issue-<元の子番号>`）で付け、仮定であることを比較記録に書かなければならない（MUST）。#1799 の会話ログを再測定せず、固定した fixture だけで再実行できなければならない（MUST）。

#### Scenario: 元の全子と根拠を固定する
- **WHEN** #1701 と #1732 から再計画入力を準備する
- **THEN** #1701 の元 3 子と #1732 本文の元 21 子を対応表にすべて残し、#1799 の測定 PR だけに縮めない。子本文・結論、対応するすべてのマージ PR、base/head SHA、変更ファイル、追加・削除行数を固定する。PR のない調査・実機検証・不要判定の子も作業と根拠を対応表に残し、必要情報・保持出力を申告する

#### Scenario: diff と必要な周辺読取から出力量を固定する
- **WHEN** 対応する PR から読取範囲と F/L を準備する
- **THEN** 初期案は各 PR のファイル別 diff 出力とし、必要な関数・仕様節・共通手順の周辺読取を別途加える。全文読取は一律要求しない。追加・削除・コンテキスト・ヘッダーを含む固定出力文字列を Bash 0.65 で切上げ換算し、L には追加＋削除だけを用いる。ファイル数・変更行数から F を求める係数を新設しない

#### Scenario: API の patch が欠落または打ち切られる
- **WHEN** API の patch が欠落・打切りになり、完全な diff または必要範囲を取得できない
- **THEN** 空文字や 0 に置換せず、入力作成は未完了とする

#### Scenario: 比較用の仮定と上限の出典を揃える
- **WHEN** 両 fixture の起動・余裕・保持量・W 枠・実効上限を準備する
- **THEN** 起動 40,000 と reserve 10,000 は現行 reference 由来の比較用仮定として共通使用できるが、#1799 の実測値とは表示しない。追加保持量 0 は reserve が扱う内容を説明できる場合だけ使用する。W 枠は両方とも max_parallel=2, occupied=1 に固定し、文脈上限は対象の実効値と出典を用いる。累計上限は既存の権限記録を確認できる場合だけ 60M を使用し、見込み回数を減らすために付与しない

#### Scenario: 二つのエピックをオフラインで再実行する
- **WHEN** 固定した #1701 と #1732 の作業項目入力を同じ設定・W 枠で計算する
- **THEN** exit 0 で比較記録および期待 JSON と同じ子数・所属・見積もりが出て、元 3 子／21 子との対応、全項目保存、experience と境界どおりの所属、依存の保存と非循環、全子の見込み回数を確認できる。#1701 は 3 group、#1732 は 24 group になる。計画用上限を超える子があっても成果完了とし、超過を見込み回数として記録する

### Requirement: 計算スクリプトはユーザー体験の変更と境界で group を作る

計算器は、repo と実効 experience（minor_of があればその値、無ければ experience）の組が同じ項目を 1 つの group にしなければならない（MUST）。approval_wait=true の項目は 1 項目ずつ単独の group にする（MUST）。これ以外の理由（文脈 C・累計 S・項目やファイルや受け入れ条件や capability の数・sanctuary・依存の有無・W の空き枠）で、同じ組の項目を分けたり、違う組の項目をまとめたりしてはならない（MUST NOT）。group の sanctuary は、1 項目でも true なら true とする（SHALL）。全項目をちょうど 1 回ずつ配置し、group 間の依存は項目の依存を縮約して求める（SHALL）。

#### Scenario: 容量に余裕があっても体験が別なら分ける
- **WHEN** 同じ repo で量の小さい項目 A（体験 X）と B（体験 Y）があり、依存・共通の capability・同じ edit ファイルがある
- **THEN** A と B は別の group になる

#### Scenario: 例外の印のある項目は関連する体験に入る
- **WHEN** 項目 C が experience=Z、minor_of=X、minor_reason を持ち、同じ repo に minor_of の無い体験 X の項目がある
- **THEN** C は体験 X の group に入り、その group の出力に C の id と minor_reason がある

#### Scenario: 聖域の有無だけでは分けない
- **WHEN** 同じ repo・同じ体験の項目のうち 1 つだけが sanctuary=true である
- **THEN** 1 group になり、その group の sanctuary は true になる

#### Scenario: 別リポジトリと承認待ちは分ける
- **WHEN** 同じ体験の 4 項目のうち、1 つが別の repo で、2 つが approval_wait=true である
- **THEN** 別 repo の項目、承認待ちの各項目はそれぞれ単独の group になり、残りの項目と合わせて 4 group になる

#### Scenario: 個数と空き枠では分けない
- **WHEN** 同じ repo・同じ体験の 6 項目が 6 ファイル・複数 capability にまたがり、互いに依存がなく、空き W 枠が 2 以上ある
- **THEN** 1 group になり、並列化を理由に分けない

### Requirement: 計算スクリプトの終了コードは計画を出せたかだけを表す

計算器は、計画を出せたら exit 0、入力・設定・group 間の依存が不正なら exit 1 で終わらなければならない（MUST）。計画の結果として exit 2 を出してはならず、出力に unplaced・unplaced_dependencies・merge_reasons・parallel_comparison を含めてはならない（MUST NOT）。引数の誤り（`--input` の欠落など）で argparse が返す 2 は計画の結果ではなく、この要件の対象外とする。exit 0 の JSON は schema_version=2 とし、group ごとの所属・実効 experience・例外として入った項目とその理由・repo・sanctuary・approval_wait・外部依存・各見積もり・見込み回数・計画用上限との差、適用する境界（different_experience、different_repo、approval_wait_singleton）、W 枠の snapshot、係数版、不確かさを含める（SHALL）。申告量を切り詰めたり、上限を緩和したりしてはならない（MUST NOT）。

#### Scenario: 容量を超える計画
- **WHEN** C と S の両方が計画用上限を超える、形式の正しい入力を渡す
- **THEN** exit 0 になり、全項目が groups にあり、unplaced が出力に無い

#### Scenario: W の空き枠が無い
- **WHEN** occupied=max_parallel の入力を渡す
- **THEN** exit 0 で group は空き枠があるときと同じになり、worker_slots の available は 0、launch_authorized は false になる

### Requirement: 計算スクリプトは 1 本にした場合と group に分けた場合の E を並べる

計算器は split_comparison に、全項目の変更行数を 1 本にした場合の single_E、group ごとの E の合計 groups_E_total、その差 difference（groups_E_total − single_E）を出さなければならない（MUST）。この比較を分割・併合・終了コードの判定に使ってはならない（MUST NOT）。

#### Scenario: 二つの体験の固定費が見える
- **WHEN** 既定の係数で、体験の違う 2 項目の変更行数が 100 と 200 である
- **THEN** single_E=13,795,000、groups_E_total=21,995,000、difference=8,200,000 になる

#### Scenario: 一つの体験
- **WHEN** 全項目が同じ group に入る
- **THEN** single_E と groups_E_total が等しく、difference は 0 になる

### Requirement: 容量で割られた実際の計画を固定データで再計算できる

容量を理由に 11 group に割られた実際の入力（flatmate#2361 の 14 項目）に、体験の単位を書き足した固定データと期待する出力を置き、オフラインで再計算できなければならない（MUST）。元の入力は非公開リポジトリのものなので、固定データは id・repo・パス・read_id・範囲・出典・issue URL・capability の名前を総称に置き換え、原文を含めてはならない（MUST NOT）。項目の並び順、tokens、変更行数、依存、sanctuary、approval_wait、同じ値どうしの異同は保存する（MUST）。機械で検査するのは 2 語（`genetta`・`flatmate`）と元の issue の URL が無いことだけで、ほかの原文が残っていないことは固定データを作るときに人（作業者）が元の入力と見比べて確かめる。

#### Scenario: 体験の単位どおりの group になる
- **WHEN** 固定データ（i01〜i14。体験は i01=A、i02〜i04=B、i05〜i07=C、i08=F、i09・i10=D、i11・i13・i14=E、i12 は別の体験で minor_of=E）を計算する
- **THEN** exit 0 で {i01}・{i02,i03,i04}・{i05,i06,i07}・{i08}・{i09,i10}・{i11,i12,i13,i14} の 6 group になり、single_E=49,603,000、groups_E_total=90,603,000 になる

#### Scenario: 境界を加えた派生
- **WHEN** 固定データの i04 だけを承認待ちに変えた入力と、i04 だけを別の repo に変えた入力をそれぞれ計算する
- **THEN** どちらも i04 が単独の group になり、i02 と i03 は同じ group のままで、合計 7 group になる

#### Scenario: 非公開の語を含まない
- **WHEN** 固定データと期待する出力を検索する
- **THEN** `genetta`、`flatmate` の語も、元の issue の URL も含まれない

### Requirement: 分割と合流の基準は単独で取り消せるユーザー体験の変更とする

`references/epic-granularity.md` は、次の 4 行の基準の表を持たなければならない（MUST）。(1) issue・PR は、単独で取り消せて残りが壊れないユーザー体験の変更 1 つ。別リポジトリ・承認待ちは別にする。(2) 例外として、小さく単独で取り消す見込みが薄いものは、関連する変更にまとめる。(3) 1 つの PR の中で文脈が作業の邪魔になったら実装役を交代し、PR は増やさない。(4) 作業者の文脈の量、PR トークンの上限、ファイルや受け入れ条件の数、聖域に触るかどうかは issue を分ける理由にしない。同じ issue の中で、走っている途中に PR を区切るきっかけは、同じ文書の「計画の記録と増分」の節が指す区切りの手順に従う（MUST。表には区切りのきっかけを書かない）。作成時の分割と途中の合流の両方がこの表を使う（MUST）。

#### Scenario: 片方だけでは体験が成立しない
- **WHEN** 画面の変更とその API の変更があり、片方だけを取り消すと残りが壊れる
- **THEN** 表の補足に従い、大きくても 1 つの issue にする

#### Scenario: どちらも成立し別々に取り消したい
- **WHEN** 別々に成立する小さな変更が 2 つあり、単独で取り消す見込みがある
- **THEN** 表の補足に従い、小さくても別の issue にする。小さく単独で取り消す見込みが薄いものだけを関連する変更にまとめる

#### Scenario: 聖域と混ざる
- **WHEN** 同じ体験の変更に聖域のファイルが含まれる
- **THEN** 分けずに 1 つの PR にし、PR 全体が人のマージか親の判断の経路になることが表の補足に書かれている

#### Scenario: 上限は issue を分ける理由にならないが、区切りのきっかけにはなる
- **WHEN** 走っている子で PR トークン上限の確認が入り、終えた項目の区切りがある
- **THEN** issue は分けず、同じ issue のまま終えた項目までを区切りの PR にする（表の (4) と矛盾しない）

### Requirement: 基準の表は 1 か所だけに置き、ほかの文書は指す

基準の表は `references/epic-granularity.md` に目印のコメントつきで 1 つだけ置き、`references/epic.md`・`references/spec-decision.md`・`skills/pr-review-gate/stages/triage-epic.md`・SKILL.md はこの文書を指し、表や表の行を写してはならない（MUST NOT）。合流の固定の例 4 つも同じ文書に機械可読の JSON で置く（MUST）。

**守備範囲（文書の検査）**: 入力は 5 つの文書の本文である。拾う誤りは、目印が epic-granularity.md に 1 つでない、ほかの 4 文書にある、4 文書から参照が消える、例の行き先が変わることである。目印なしで同じ意味を言い換えた文書は通してよい。言い換えの重複をすべて見つけることは完了条件にしない。

#### Scenario: 表は 1 か所だけにある
- **WHEN** 5 つの文書を検査する
- **THEN** 基準の表の目印は epic-granularity.md にちょうど 1 つあり、ほかの 4 文書には無く、4 文書とも `epic-granularity.md` を指す

#### Scenario: 固定の例の行き先
- **WHEN** epic-granularity.md にある合流の固定の例（機械可読の JSON）を読む
- **THEN** 例はちょうど 4 つで、行き先は、同じ体験の未起動の子がある例と途中で足した未起動の子がある例が合流、同じ体験の子が作業中の例と体験が別の例が新しい子である
