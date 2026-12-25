# 判断の値の列挙と notify-closed の優先の段落を今の実装に揃える（#1842）

## Why

判断の 1 行目の値を 3 つに限って列挙する 2 つの要件が、`判断: 親が動く` を足した要件と食い違う。spec を元に書く後続の作業が、この値を形の崩れと読むおそれがある。`notify-closed` の優先の段落は、受領した停止を確かめ直す要件との関係を書いていない。

## What Changes

- 2 つの列挙を `stop-judge.sh` と `parent-pass-criteria.md` の 4 つの値に揃える
- 3 つに限る規定が無くなるので、「親が動く」の要件から、その規定に優先すると書いた文を消す
- `notify-closed` の要件に、受領した組が確かめられない子にも `skipped <N> not-stopped` を出さず `--relaunch` なしで送ると書く。確かめ直しの要件にあった `skipped` を出す規定は #2124 で無くなっているので、上書きではなく同じ扱いとして書く

振る舞いとコードは変えない。

## Capabilities

### Modified Capabilities

- `dev-workflow-develop`: 上の 4 要件の文
