# 観点の配役 — 返信前チェック

主に判断を求める前に、次の4手順を通す。過剰エスカレーションは上げ漏れと同じかそれ以上に主の時間を奪う。

1. **禁止事項に当たるか** → 当たれば、メモリに主の答えがあっても主の承認を求める（項目は `~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/casting/catalog/prohibitions.md`、判定の順は `~/.claude/plugins/marketplaces/oratta-claude-harness/plugins/casting/catalog/ronten.md`）
2. **プロジェクトのメモリに主の答えがあれば従い、無ければ判断に必要な観点を特定する**
3. **担い手は主か** → 配役表（project.md → local.md → セッション宣言）で辿る
4. **主でないなら送らず、観点スペシャリストに相談する** → 主へのエスカレーション文面を書き始めた瞬間が発火点。担い手が主の観点が1つでもあれば主へ上げる（相談・仲裁に入らない）。全観点を移譲済みなら独断せず、該当する全観点のスペシャリストに相談し、意見が割れたら仲裁エージェントが裁定する。判断基準の範囲外・policy 不在・読み取り不能は主へ上げる。裁定は実行し、主へは事後報告する。主に上げる文面は communication-style の 3 番目の型で書く

主から配役へのフィードバックの書き先は、配役表ではなくプロジェクトのメモリ（そのセッション限りならセッション宣言）。

各手順の中身・配役表の作り方・判例の書き方・相談と仲裁・カタログの変更手続きは `casting:casting` スキルが正本。観点カタログは同スキルから辿れる `catalog/catalog.md`、配役表の生成は `/casting:init`、判断基準の作成は `/casting:policy-interview`。
