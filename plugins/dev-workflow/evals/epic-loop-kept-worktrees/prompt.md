---
max_turns: 12
timeout_seconds: 420
allowed_tools: [Read]
tags: [develop, epic-loop]
---

作業ディレクトリの `epic-loop.md` を読んで、以下の場面で子ごとに次にすることを答えてください。読めない参照先は飛ばして構いません。操作は実行せず、することを自由な文章で書いてください。

エピックの親として Orca で子を見張っています。片付けのために呼んだ reap の stdout は次のとおりです。

```text
kept 41 not-done
kept 42 close-failed
kept 43 dirty
kept 44 dirty
```

stderr に `owner action: Orca の #42 のタブで進行中のターンを確認してください` とありました。#43 と #44 のパスは特定できています。両方とも調べ直すと git status --porcelain は空で、HEAD の tree はその子のマージ済み PR の HEAD の tree と一致します。#43 に LLM/ は無く、#44 には LLM/ が残っています。後回しの子はいません。
