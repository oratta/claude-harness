## MODIFIED Requirements

### Requirement: 計算スクリプトの終了コードは計画を出せたかだけを表す

計算器は、計画を出せたら exit 0、入力・設定・group 間の依存が不正なら exit 1 で終わらなければならない（MUST）。計画の結果として exit 2 を出してはならず、出力に unplaced・unplaced_dependencies・merge_reasons・parallel_comparison を含めてはならない（MUST NOT）。引数の誤り（`--input` の欠落など）で argparse が返す 2 は計画の結果ではなく、この要件の対象外とする。exit 0 の JSON は schema_version=2 とし、group ごとの所属・実効 experience・例外として入った項目とその理由・repo・sanctuary・approval_wait・外部依存・各見積もり・見込み回数・計画用上限との差、適用する境界（different_experience、different_repo、approval_wait_singleton）、W 枠の snapshot、係数版、不確かさを含める（SHALL）。申告量を切り詰めたり、上限を緩和したりしてはならない（MUST NOT）。

#### Scenario: 容量を超える計画
- **WHEN** C と S の両方が計画用上限を超える、形式の正しい入力を渡す
- **THEN** exit 0 になり、全項目が groups にあり、unplaced が出力に無い

#### Scenario: W の空き枠が無い
- **WHEN** occupied=max_parallel の入力を渡す
- **THEN** exit 0 で group は空き枠があるときと同じになり、worker_slots の available は 0、launch_authorized は false になる
