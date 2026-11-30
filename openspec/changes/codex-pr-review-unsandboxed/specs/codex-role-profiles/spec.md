## MODIFIED Requirements

### Requirement: claude が無い環境では Codex のみを選ぶか起動前に止まる
Claude の役の実行に CLI が必要な本体では、resolver は PATH に実行可能な claude が無い状態を、Claude margin の欠測とは区別しなければならない（MUST）。自動選択ではこの専用分岐を既存の選択表より先に適用し、Codex が有効かつ最良 margin が 0 以上なら codex-standard と代表 account を返し、それ以外は status: blocked と理由を出して exit 2 で止まらなければならない（MUST）。停止時は役を起こせる依頼を作ってはならない（MUST NOT）。

**守備範囲（Claude の実行可否）**: ①入力元は、呼び出し元が示す本体の実行経路（Claude 本体の Agent／CLI が必要な本体）、起動プロセスの PATH、検証済み profile・旧指定、登録簿の Codex 有効状態と headroom が返す代表 margin である。margin の有効性は既存の headroom・snapshot の守備範囲に従う。②拾いたい誤りは、CLI 不在を余裕の欠測に置き換えて Claude 既定構成に倒れること、または実行不能な Claude の依頼を作ることである。③通してよい入力は、PATH に claude が無くても Agent を使える Claude 本体、CLI 不在で有効な Codex margin がちょうど 0 の入力、および PATH に実行可能な claude がある入力である。④実行可能ファイルの存在はログイン・ネットワーク・実起動の成功を保証せず、それらの失敗はこの判定では防がない。実行時の障害や本体種別の誤申告まで塞ぎ切ることを完了条件にしない。

#### Scenario: claude 不在で Codex に余裕がある
- **WHEN** Codex 本体で claude が PATH に無く、Codex が有効で代表 margin が 0、基準未満の正数、または基準以上である
- **THEN** Claude の記録上の margin によらず codex-standard と代表 Codex account を返し、選択の理由に claude が無いことを記録する。混在構成や Claude の役を選ばない

#### Scenario: claude 不在で Codex にも余裕が無い
- **WHEN** CLI が必要な本体で claude が PATH に無く、Codex が負の margin、欠測、登録 account 無し、または codex.enabled=false である
- **THEN** claude 不在と Codex を選べない理由を含む blocked を返し、exit 2 で停止する。Claude/Codex の役も実行可能な依頼も作らず、Claude 既定構成へ倒さない

#### Scenario: 明示指定を自動で変更しない
- **WHEN** CLI が必要な本体で claude が PATH に無く、Claude の役を必要とする明示 profile の依頼を受ける
- **THEN** 自動選択で構成を書き換えず、Claude の起動前に実行不能の理由で止まる。codex-standard の明示指定には余裕による自動選択を追加せず、残る例外 3 種（visual-check / carryover-judge / no-point-check）の非起動規則を適用する。temp-write-review は通常の Codex PR レビューへ解決する

#### Scenario: Claude 本体の選択結果を維持する
- **WHEN** Claude 本体で Agent を使える従来の呼び出しから、従来と同じ余裕・Codex オフ設定・明示指定の fixture を実行する
- **THEN** PATH の claude の有無によらず既存の構成・理由コードを返し、test_codex_develop.py が exit 0 になる

## ADDED Requirements

### Requirement: PR レビューの別名は同じ entry と権限で解決する
profile の review は impl-review と同じ entry でなければならない（MUST）。phase review は impl-review を使い、worker へ review を直接指定する場合も同じ PR レビューの権限と対象比較を適用しなければならない（MUST）。一時書き込みの有無で model・effort・account の解決規則を変えてはならない（MUST NOT）。

**守備範囲（PR レビューの別名解決）**: ①入力元は、開始時に指定した profile の review / impl-review entry、依頼の phase・role・request-kind と worker の role 別 policy である。②拾う誤りは、両 entry の不一致、一時書き込みの有無による解決先の変更、review の直接指定だけが専用の権限・比較を迂回することである。③両 entry が同一で、通常レビューと temp-write-review が同じ規則で解決する profile は、一時書き込みが必要なテストを含んでいても通してよい。比較の限界は `codex-worker` の要件「PR レビュー対象の前後比較を機械可読で返す」に従う。④テスト本文からの依頼種別の推測や実行中の誤動作まで含め、解決・比較の穴をすべて塞ぎ切ることを、この要件の完了条件にしない。

#### Scenario: 別名で PR レビューを起動する
- **WHEN** 同じ構成で review と impl-review を指定する
- **THEN** entry の一致検査を保ち、Codex worker の両 role は同じ danger-full-access と review_integrity の契約に従う。spec-review / decider / explore / summarize の権限は変えない
