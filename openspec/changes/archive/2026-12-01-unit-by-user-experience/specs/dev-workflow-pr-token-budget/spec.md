## ADDED Requirements

### Requirement: 上限で止まったときの選択肢に分割を置かない

PR トークン上限の exit 2 で主に出す問いの選択肢は「続けるか、範囲外として閉じるか」の 2 つとし、容量を理由に issue や PR を分割する選択肢・推奨を置いてはならない（MUST NOT）。`skills/develop/references/pr-token-budget.md` にこの決まりを書く（MUST）。上限で止まる仕組みと上限の値は変えない（MUST NOT 変える）。

#### Scenario: 上限を超えた記録先で主に聞く
- **WHEN** 本体が exit 2 を受け、残工程が大きく残っている
- **THEN** 問いの選択肢は「続ける」「範囲外として閉じる」だけで、推奨もどちらかであり、分割を勧めない

#### Scenario: 残りが別の体験だと分かった
- **WHEN** 残作業に、単独で取り消したい別のユーザー体験の変更が混ざっていると分かった
- **THEN** 分けるかは容量でなく `references/epic-granularity.md` の基準で決め、上限の問いの選択肢には足さない
