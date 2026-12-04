## MODIFIED Requirements

### Requirement: owner-reply-check.sh は会話ログに主の発言が実在するかを終了コードで返す

次の既定の二引数と Claude projects 配下だけを読む規定、および本 capability の Claude 固有の行形式は、provider 未指定または Claude の場合の契約として維持する。Codex は provider と account home/cwd/thread を明示した場合だけ別の読取経路を使い、共用読取口で一致する rollout 一本の実入力を照合しなければならない（MUST）。Claude のログを探索して補完したり、thread を省略して最新の会話を選んだりしてはならない（MUST NOT）。

Codex の既定照合・locate・relayed は同じ正規化した実入力/発言 ID/時刻を使い、空白正規化・部分一致・MATCH/MATCHES・exit 0/1/2 の既存契約を保たなければならない（MUST）。本人入力だけを本人の承認とし、assistant、引用された承認文、tool 出力、通知、compact 要約、起動指示、予約文、親経由の文は本人の承認にしてはならない（MUST NOT）。親経由は既存の停止 URL・対象発言 ID・時刻・権限の照合を別途通す。Codex の発言 ID はその実イベント ID と thread/turn の対応を保持し、Claude の UUID 行を仮造しない。不明形式・壊れたログ・account/cwd/thread の不一致や複数候補は「確かめられない」exit 2 とし、別 provider/account へ倒さない。

Codex 分岐の守備範囲: 入力元は本体/G/親が指定した会話と原文、保存 account の実 rollout。別会話の返事・引用・通知・親経由の文を本人の承認として通す誤りを防ぐ。改行だけ違う原文、原文の部分一致、同じ原文の複数の本人入力は従来どおり通す。本人が文中で他人の承認を引用しただけのものは承認にしないが、文意の全自動判定・ローカルログ改変の検知・将来の全イベント形式の網羅を完了条件にしない（MUST NOT）。一致全文で意思を読む既存の呼出側の責務を維持する。

`plugins/dev-workflow/scripts/owner-reply-check.sh` は、既定の使い方（1 つ目の引数が `--locate` でも `--relayed` でも `--delegated` でもないとき）では `<セッション ID> <原文>` の 2 引数を受け取り、`${OWNER_REPLY_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}/*/<セッション ID>.jsonl` に当たる会話ログだけを読まなければならない（SHALL）。`<セッション ID>/subagents/` の下の会話ログは読んではならない（MUST NOT）。原文と各発言の本文は、連続する空白（改行を含む）を 1 個の空白にまとめ前後の空白を落としてから部分一致で比べなければならない（SHALL）。主の発言のうち原文を含むものが 1 件以上あれば、一致した発言ごとに `MATCH: <その行の timestamp> <空白をまとめた本文の全文>` を出し、最後に `MATCHES=<件数>` を出して exit 0 で終わらなければならない（SHALL）。1 件も無ければ `MATCHES=0` を出して exit 1 で終わらなければならない（SHALL）。既定の使い方で引数の数が 2 でない、セッション ID が UUID の形でない、原文が空白を除いて空（空白のまとめ方で空になる原文を含む。U+0085 だけの原文など）、会話ログが 1 つも見つからない、見つけた会話ログを読めない（権限が無い・探索のあとで消えたなど）、`python3` が無い、のどれかなら exit 2 で終わらなければならない（SHALL）。exit 2 は「確かめられない」であり、呼び出し側は exit 1 と同じく通さない側に倒す。1 つ目の引数が `--locate` か `--relayed` のときの引数の数・出力・終了コードは、要件「owner-reply-check.sh は主の発言の場所を引き、親経由の返事を場所で確かめる」に従わなければならない（SHALL）。1 つ目の引数が `--delegated` のときは、要件「owner-reply-check.sh --delegated は主の委任の確認を親の会話ログの場所で確かめる」に従わなければならない（SHALL）。

守備範囲: ①入力の出どころは、pr-review-gate の G が宣言コメントの `会話で受領` の記録から写したセッション ID と原文、およびゲートが動いている PC の `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects` の下にある Claude Code の会話ログである。G は協力的だが、記録の写し間違い・別セッションの ID の取り違え・原文の切り詰めをする前提で扱う ②拾いたい誤りは、記録したセッションの会話ログに原文を含む主の発言が無いこと、記録したセッションの会話ログをこの PC で読めないのに通すこと、引数の不備を「一致なし」と区別せずに扱うこと ③通ることを許す入力は、改行や字下げだけが違う原文、発言の一部だけを写した原文（「許容しない」の一部の「許容」も一致として返す。許容の意思は呼び出し側が全文で読む）、同じ原文を含む発言が複数あるセッション（すべて `MATCH:` で返す）、Orca の親セッションが決まった頭（`主の返事（親エピック #` / `親エピック #`）を付けずに子のターミナルに打ち込んだ許容の文は `origin.kind: "human"` で残るので主の発言として通りうる（一致した発言の全文を読んでも主が打った文と区別できない限界であり、親が頭の無い文を打ち込まないことは保証されていない。決まった頭を付けた文と子を起動する指示は、要件「主の発言として数える行と数えない行」の⑨で数えない）。ローカルの会話ログ（`.jsonl`）の改変・追記は検知しない ④ここに挙げた以外の偽造の経路を見つけるたびに検査を足し、穴を塞ぎ切ることをこの要件の完了条件にしない（MUST NOT）。

守備範囲①の補足（呼び出し元）: 入力を作ってこのスクリプトを回すのは pr-review-gate の G だけではない。develop の本体も、会話で受けたリスク許容を G に渡す前に、自分のセッション ID（`$CLAUDE_CODE_SESSION_ID`）と会話で受けた発言から写した原文で先に回し、`MATCH:` 行の timestamp を G に渡す日時として使う。真正性確認そのものは、本体から渡された値（セッション ID・日時・原文）で G が宣言コメントに記録を追記し、その記録で回して行う（pr-review-gate 手順 5 の「会話で受領」）。本体が作る入力も、G が作る入力と同じ前提（協力的だが、記録の写し間違い・別セッションの ID の取り違え・原文の切り詰めをする）で、この守備範囲に入る。Orca 経路のエピックでは、親は Orca 経路の手順 8 で `--locate` を回して主の答えの発言の uuid を引き、子の本体と保留の解除の G は `--relayed` で親経由の返事を確かめる（入力の前提は同じ。使い方ごとの規定は要件「owner-reply-check.sh は主の発言の場所を引き、親経由の返事を場所で確かめる」）。スクリプトの振る舞いは呼び出し元で変わらず、この段落は本体に手順を課さない（本体の手順の正本は develop の SKILL.md と、そこから Read させる references/handover.md の「会話で受けた返事の日時の取り方」）。

#### Scenario: 主の発言に一致する

- **WHEN** テスト用の会話ログに主の発言「許容する。進めて」があり、原文「許容する」で呼ぶ
- **THEN** exit 0 で、`MATCH: <timestamp> 許容する。進めて` と `MATCHES=1` を出す

#### Scenario: 改行や字下げの違いは無視する

- **WHEN** 主の発言が改行を含み、原文はその改行を空白 1 個に置き換えたもの
- **THEN** exit 0 を返す

#### Scenario: 一致が無い

- **WHEN** 会話ログに原文を含む主の発言が無い
- **THEN** `MATCHES=0` を出して exit 1 を返す

#### Scenario: 会話ログが無い

- **WHEN** 形は正しいが、どのプロジェクトの下にもそのセッション ID の会話ログが無い（別の PC で回答を受けた場合を含む）
- **THEN** exit 2 を返す

#### Scenario: 引数の不備

- **WHEN** 引数が 1 個、セッション ID が UUID の形でない、または原文が空白だけ
- **THEN** exit 2 を返す

#### Scenario: 空白のまとめ方で空になる原文

- **WHEN** 原文が U+0085 だけで、会話ログに主の発言がある
- **THEN** exit 2 を返し、`MATCH:` を出さない

#### Scenario: 会話ログを読めない

- **WHEN** 会話ログは見つかったが、権限が無いなどで読めない
- **THEN** exit 1 ではなく exit 2 を返す

#### Scenario: スイート名で回せる

- **WHEN** `scripts/test.sh owner-reply-check` を実行する
- **THEN** `plugins/dev-workflow/tests/owner-reply-check.bats` が回り、exit 0 で終わる

#### Scenario: 明示した Codex 会話の本人入力を照合する
- **WHEN** 指定 account/cwd/thread の実入力に原文があり、対象 turn と発言 ID/時刻を照合できる
- **THEN** 同じ MATCH/MATCHES と exit 0 を返し、locate と relayed もその実発言を指す。Claude の既定二引数の探索先と結果は変わらない

#### Scenario: Codex の引用や通知を本人の返事にしない
- **WHEN** 原文が assistant、引用、tool 出力、通知、compact 要約、親経由の文、起動指示、予約文だけにあり、本人の通常入力には無い
- **THEN** 本人照合は MATCHES=0/exit 1 となる。親経由は本人照合を迂回せず、既存の relayed 照合へ渡す

#### Scenario: Codex の会話の対応を確かめられない
- **WHEN** account/cwd/thread が違う、複数の対応候補、壊れた rollout または未知形式しか無い
- **THEN** exit 2 で通さず、Claude projects や別 home の同じ文を探して補わない
