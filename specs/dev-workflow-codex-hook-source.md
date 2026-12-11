# dev-workflow の Codex の hook が使う配布元の照合

## 目的

Codex の marketplace から入れた dev-workflow の cache から子を起動するとき、起動前検査が、出所と版を確かめられた配布元の secret guard だけを使うための決まり。入力は、実読込 cache を持つ Codex home の `config.toml`、同じ home の管理 checkout（`.tmp/marketplaces/<marketplace>`）とその導入記録（`.codex-marketplace-install.json`）、cache の中身。Codex と Git がこの端末に書いたものを読む。

守備範囲: 拾いたい誤りは、取得元・版の食い違い、導入の途中や手作業で崩れた checkout、cache の改変。

## 壊してはいけない決まり

- Git 登録の cache は、同じ home の管理 checkout の origin URL が登録の source ただ 1 つで、HEAD が導入記録の revision（記録がなければ手元の ref の指す commit）と一致し、cache と guard の内容がその commit と一致するときだけ起動前検査を通る。照合のためのネットワーク取得はしないので、取得元が先へ進んでいても手元がそろっていれば通る。テスト: plugins/dev-workflow/tests/test_codex_hook_runtime.py「test_codex_git_cache_uses_its_own_managed_checkout」
- 管理 checkout・`.git`・`.git/objects`・導入記録のどれかがリンクなら止まる。テスト: plugins/dev-workflow/tests/test_codex_hook_runtime.py「test_codex_git_cache_uses_its_own_managed_checkout」
- 導入記録があるときは、source_type・source・ref・sparse paths（並びと表記まで）が登録と一致し、キーの重複がないことを求める。食い違うときは、手元の ref の照合に切り替えずに止まる。テスト: plugins/dev-workflow/tests/test_codex_hook_runtime.py「test_codex_git_cache_uses_its_own_managed_checkout」
- 導入記録がないときは、登録の ref（未指定なら origin の既定ブランチ）を手元の origin の追跡ブランチとタグで 1 つの commit に決め、40 桁の commit 指定は HEAD と直接比べる。ref がない・ブランチとタグが違う commit を指す・sparse paths が違う（`./` と末尾の `/` の差は同じとみなす）ときは止まる。テスト: plugins/dev-workflow/tests/test_codex_hook_runtime.py「test_codex_git_cache_uses_its_own_managed_checkout」

## 守らないもの

- Codex home に書き込める者が、登録・導入記録・checkout をそろえて偽装すること
- これらの穴を塞ぎ切ること

## 入口

- plugins/dev-workflow/scripts/codex-guard-source.py
