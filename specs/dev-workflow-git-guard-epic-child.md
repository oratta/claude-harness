# dev-workflow のエピックの子のメインの git ガード

## 目的

epic-dispatch.sh が起こした Claude の子のメイン（別セッションの主の呼び出し）が破壊的 git 操作で止まったとき、確認画面で黙って止まらず、親が見張りで拾って許可を書けるようにするための決まり。エピックの子のメインは、agent_id が空・`DEV_WORKFLOW_GIT_GUARD_NO_ASK` の印がある・`EPIC_DISPATCH_PARENT_EPIC` が空でない・マーカー付き役でない、の 4 つがそろった呼び出し。

## 壊してはいけない決まり

- エピックの子のメインの破壊的 git 操作は ask でなく deny で、理由はコマンドの全文・止まった理由・拒否の記録のパスを書いて承認を求め、最終行に `状態: 主の返事待ち — <理由>` を書いてターンを終えるよう案内する。回数は数えず continue: false も返さない。拒否の記録は agent_id を空にした key で `<base>/denied/` に書き、エピックの子のメインの印と親エピックを入れる。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「epic main: deny instead of ask, asks for approval with the state line, writes an empty-agent record, never counts」
- NO_ASK の印だけの主・親エピックの変数だけの主・マーカー付き役は、今までどおりの判定で、記録を書かず許可も見ない。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「epic main: NO_ASK only, the parent epic only, or a marker role keep the previous behavior」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「epic main: mains that are not epic children do not look at the permit」
- 親が許可を書くスクリプトに専用オプション `--epic-child-main` とエピックの子のメインの拒否の記録を渡し、行き先がすべてそのセッションの scratchpad の中なら、許可（15 分・1 回限り）を書き、同じ session_id・cwd・コマンドの打ち直しに 1 回だけ allow が返る。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「epic main: the parent's permit with the option lets the same command through exactly once」
- 子の手順書は、親が `--epic-child-main` で許可を書いたと返したときだけ、同じセッション・同じ cwd で同じコマンドを 1 回だけ打ち直す例外を持ち、許可の無い hook の拒否（owner-only）は今までどおり打ち直さず親に返す。テスト: plugins/dev-workflow/tests/epic-delegation-denylist.bats「hook-stopped (#2263): owner-only stays denied without a permit; the child re-runs once only on the parent's --epic-child-main reply」
- 行き先が scratchpad の外を含む記録には許可を書かず、使う時点の判定に落ちた許可は捨てて deny する。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「epic main: no permit for targets outside the scratchpad; a permit failing the use-time check is dropped」
- 専用オプションの有無と記録の種類（agent_id の空・エピックの子のメインの印）が合わない記録には許可を書かない。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「epic main: the permit script refuses records whose kind does not match the option」
- エピックの子のメインが許可を書くスクリプトを専用オプション付きで呼ぶコマンドは permit-self として deny し、専用オプションなし（自分のサブエージェントへの許可）は止めない。許可の置き場所の名前を両方含むコマンドは deny する。テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「epic main: calling the permit script with the option is permit-self; without it the call is not stopped」 テスト: plugins/dev-workflow/tests/git-destructive-guard.bats「epic main: naming the permit store is denied without a record; NO_ASK-only mains are not stopped for it」
- エピックの子のメインの Write / Edit / NotebookEdit で許可の置き場所の中に書くこと（symlink 経由を含む）は deny し、NO_ASK の印だけ・親エピックの変数だけの主は止めない。テスト: plugins/dev-workflow/tests/git-guard-base-write-guard.bats「epic main: writes into the base are denied, including symlinked paths, and the reason asks for approval」 テスト: plugins/dev-workflow/tests/git-guard-base-write-guard.bats「epic main: NO_ASK only or the parent epic only is a plain main and is not stopped」
- Codex の入口は git ガードに `EPIC_DISPATCH_PARENT_EPIC` を渡さない。親エピックの変数がある Codex のセッションの拒否の理由は変数が無いときと同じで、拒否の記録も許可も書かない（Codex には親子の許可が無い）。テスト: plugins/dev-workflow/tests/test_codex_pretool_guards.py「test_parent_epic_env_is_not_epic_child_main」

## 守らないもの

- スクリプト名か専用オプションを変数・置換・引用符で割って組み立てたコマンド、python などからスクリプトを起動するもの、スクリプトファイル経由の呼び出し、Bash から置き場所のパスを組み立てて書くもの、MCP の書き込み（hook はコマンド文字列とパスしか見ず、子・hook・親は同じ uid で動く）
- これらの穴を塞ぎ切ること。この hook はセキュリティの境界ではなく、分かりやすい書き方を止めて親に返すためのもの

## 入口

- plugins/dev-workflow/scripts/git-guard-permit.sh
- plugins/dev-workflow/scripts/git-guard-base-write-guard.sh
- plugins/dev-workflow/hooks/codex/pretool-guard.py
- plugins/dev-workflow/skills/develop/references/epic-git-guard-stop.md
