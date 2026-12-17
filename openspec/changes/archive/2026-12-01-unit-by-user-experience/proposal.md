# Proposal

## Why

粒度計算は、作業者 1 人の文脈と PR トークンの累計の見込みで子を割る。割っても仕事は減らず、子 1 本ごとの固定費（見積もり式で約 820 万トークン）が増える。flatmate#2361 では、1 本なら約 4,960 万の見積もりが、容量で割った 11 group では約 1 億 3,160 万（2.6 倍）になった。同じ計算が無関係な変更を空き容量に詰めるので、squash マージのあとで片方だけを取り消せない。さらに、途中で見つかった問題を子にする規則（段 C）は分割の基準と別で、細かい子が増え続ける。

## What Changes

- 子と PR の単位を「単独で取り消せて残りが壊れない、ユーザー体験の変更 1 つ」にする。別リポジトリと承認待ちは別にする。小さく、単独で取り消す見込みが薄いものは関連する変更にまとめる（例外）
- 基準の表と合流の固定例 4 つを `references/epic-granularity.md` の 1 か所に置き、`epic.md`・`spec-decision.md`・`triage-epic.md`・SKILL.md はそれを指す
- **BREAKING** `epic-granularity.py` の入力を schema_version 2 にし、項目に `experience` を必須で足す。例外は `minor_of` と `minor_reason` で申告する
- **BREAKING** 容量による配置判定・関係による併合・空き W 枠による並列分離・聖域の境界・exit 2 と `unplaced` を消す。文脈の超過は手渡しの見込み回数、累計の超過は上限確認の見込み回数として出す
- 1 本にした場合の E と、group に分けた場合の E の合計を並べて出す
- 途中で見つかった問題を子にする前に、同じエピックの未起動の子へ合流できるかを基準に照らす 4 手順を足す。承認済みの未起動の子に合流した分は承認を引き継ぐ
- 子が容量を理由に分割を求めたら、親は主に上げずに「分けずに続ける」と返す。PR トークン上限で止まったときの選択肢に分割を置かない
- 昇格トリップワイヤーの規模超過は、容量超過と量の不明では止めず、増えた作業が別の体験・別リポジトリ・承認待ちに当たるときだけ止める

## Capabilities

### New Capabilities

なし。

### Modified Capabilities

- `epic-granularity`: 分割の単位を容量からユーザー体験の変更に変え、容量は見込みとして出す。基準を 1 か所に置く
- `dev-workflow-develop`: エピックの条件、Step C、途中で足された子と承認の範囲を新しい単位に揃え、起票での合流と容量の分割の求めへの返事を足す
- `dev-workflow-pr-review-gate`: 段 C の子の行を、同じ場所でなく基準に照らした合流に変え、候補探しが失敗しても合流を当てる
- `dev-workflow-escalation-tripwires`: 規模超過の停止条件から容量超過と量の不明を外す
- `dev-workflow-pr-token-budget`: 上限で止まったときの選択肢に分割を置かない

## Impact

- コード: `plugins/dev-workflow/scripts/epic-granularity.py` とそのテスト・固定データ（入力形式が変わるので、旧形式の入力は exit 1 になる）
- 文書: develop の参照文書、W の指示書、`templates/escalation-tripwires.md`、`skills/pr-review-gate/stages/triage-epic.md`・`triage-nonblocking.md`（マージ条件のパスなので、この PR は主がマージする）
- 変えないもの: 既存の上限の値と解決方法、PR トークン上限で止まる仕組み、段 C（完了条件に効くものだけを子にする）、外の issue を子に取り込む規則、作業中の判定（`in-progress-issue-scope`）、W の枠と並列の扱い（後続の #1877）
