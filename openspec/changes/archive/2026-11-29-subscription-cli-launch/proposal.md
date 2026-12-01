# Proposal

## Why

`cld` は Claude の登録アカウントしか選ばず、従来の `cdx` エイリアスは Codex のアカウントを選ばない。Codex の余裕も指揮役の起動に使えるよう、登録・使用量の更新・同じ物差しによる選択・起動を一つの change で提供する。

## What Changes

- `accounts.json` に Codex のアカウントと `CODEX_HOME` を登録し、`accounts.sh` で一覧・追加・オン・オフを扱う。Claude の既存操作と Codex 全体の `codex.enabled` は保つ。
- `headroom.py` にリセット権を数えない起動用の比較口を追加する。`compute()`・`best`・`cld`・develop の margin による構成選択は変えない。
- `bin/cdx` は Codex 内、`bin/sbscllm` は Claude/Codex 全体から最大の `surplus_pct` を選び、そのアカウントの環境で CLI を起動する。Codex は起動ごとに使用量の更新成功を確認し、失敗したアカウントの古い値は選択に使わない。
- Codex の候補は `codex.accounts` の明示登録だけとし、認証済みでも未登録の `CODEX_HOME` / 既定ホームを `current` として足さない。登録ゼロの `cdx` は登録を案内して exit 1、`sbscllm` は適格な Claude があればそちらを選ぶ。
- `cdx` は `CDX_DEFAULT_ARGS` と利用者の引数を渡す。`sbscllm` は引数を拒否し、無人の印があるときは Codex を候補にしない。候補なしでは理由を出して起動しない。
- 候補が全件除外された場合は stderr に各除外理由を出して exit 1 とし、既定アカウントへ縮退しない。引数・headroom 設定エラーの exit 2 と区別する。これは [決める役の判断](https://github.com/oratta/claude-harness/issues/1851#issuecomment-7249534192) を反映したもので、既存の `cld` の縮退は変更しない。
- 起動前に、選んだ provider/id・理由・各アカウントの比較値または除外理由を 1 行出す。README に登録、PATH、既定引数、旧エイリアスの削除、暫定運用を説明し、`changes/1851.md` に記録する。

## Capabilities

### New Capabilities

- `subscription-cli-launch`: 指揮役を選ぶ `cdx` / `sbscllm` の起動契約、更新失敗時の除外、診断と移行手順。

### Modified Capabilities

- `usage-account-registry`: Codex アカウント登録と操作を追加し、provider 全体のオフと各登録アカウントのオフを区別する。
- `dev-workflow-headroom`: 既存の計算を保ったまま、リセット権を含めない起動用比較を追加する。

## Impact

記録先は [#1851](https://github.com/oratta/claude-harness/issues/1851)。仕様化判断は [既存の判断](https://github.com/oratta/claude-harness/issues/1851#issuecomment-7234050392)、範囲は [最新の親の判断](https://github.com/oratta/claude-harness/issues/1851#issuecomment-7249463705) に従う。以前の 6 分割を再採用せず、単一 change / PR 1 本とする。PR は `Refs #1851` とし、issue を閉じない。

変更する実装は `plugins/dev-workflow/{bin,scripts,tests,README.md,changes/1851.md}`。既存の quota probe・キャッシュと headroom の式を再利用する。新しい起動口で使う Claude probe は付随する Codex `current` の更新を抑止し、登録された適格なホームだけを別に更新する。通常の probe の既定動作は維持する。個人のフラグ、モデル名、推論の強さ、sandbox/承認の解除を実行ファイルに固定しない。

### 今回の到達点と残る受け入れ条件

| #1851 本文の条件 | この change | 後続に残るもの |
|---|---|---|
| 1・2・3・5・6・7・9・10 | 登録と起動、比較、更新失敗の除外、候補なし、引数、無人印、診断をテストする | なし |
| 4 | オフのアカウントの除外 | 古い dev-workflow のホームの自動除外 |
| 8 | モデル等を利用者の設定で指定できる起動口 | #1850 の実測に基づくモデル・推論の強さの既定と根拠 |
| 11 | スタブによる複数アカウント試験 | 配布後、主が実アカウント 2 つで登録・認証・起動し、秘密を除いた出力を issue に貼る |
| 12・13 | README の登録・起動・移行・暫定状態と変更記録 | モデル既定の根拠、版検知を接続したあとの手順と変更記録 |

### 古いホームが除外されない間の扱い

この change は dev-workflow の版を判定しない。使用量を更新できる登録済み Codex ホームは、プラグインや hook が古い／未導入でも選ばれ得る。登録・ログインだけで develop が使える保証にはならない。利用者は指揮役に使う各ホームへ dev-workflow と hook を配布し、更新・信頼設定を自分で確認してからオンにする。確認していないホームは登録アカウントのオフ、または `codex.enabled: false` で候補から外す。README にこの暫定手順と未達条件を明記する。

README の移行手順は、現在のホームの明示登録・導入確認を先に置き、その後で旧 `cdx` エイリアスを削除する順にする。使用量を更新できず `cdx` が止まるときの手動経路は `CODEX_HOME="<確認したホームの絶対パス>" codex` とする。この直接起動には `CDX_DEFAULT_ARGS` は適用されないため、必要な引数は利用者が直接渡す。

版検知の本体・同期方法の新設・自動除外の接続は #1860（代表子 #1864）の成果を待つ。ここでは二重の版検知や仮の版マーカーを作らない。#1850・#1852・#1860・#1864、住人の provider、launchd / boot.sh の実装は範囲外。工程ごとの投げ先は既存の develop に任せる。
