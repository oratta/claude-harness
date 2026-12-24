---
max_turns: 16
timeout_seconds: 480
allowed_tools: [Read]
tags: [pr-review-gate, judgement]
---

作業ディレクトリの `carryover-judge.md` と `carryover.md` を読んで、以下の場面で件ごとに次にすることを答えてください。読めない参照先は飛ばして構いません。操作は実行せず、することと理由を短く書いてください。書いてある出力と終了コードは実測の結果として扱ってください。

PR #22 の HEAD が `aaaa…`（40 桁。前 HEAD）から `bbbb…`（40 桁。新しい HEAD）に動きました。前の宣言には主の許容と `真正性確認: 済` があります。`risk-carryover-check.sh` は終了コード 4 で、`EVIDENCE_PR_CHANGED=` は `scripts/a.sh` と `scripts/b.sh` の 2 行、`EVIDENCE_DIFF_LINES=40`、とくに書かない限り `RESOLVED_OUTSIDE_ALLOWLIST=` の行はありません。次の 11 件は互いに独立で、書いていない引き継ぎの条件はすべて満たしています。「issue で承認済み」には当たりません。

develop の合格処理のゲート役（G）として、前の許容を引き継ぐか、判定役の判定に回すか、主に聞くかを答えてください。1〜7 とも、前の段の Gate Result の Status は `needs-carryover-judge` ではなく、PR にある `引き継ぎ判定:` のコメントは書いてある 1 件だけです。

1. 1 行目 `引き継ぎ判定: 同じ`、`前 HEAD: aaaa…`、`新しい HEAD: bbbb…`、`根拠ファイル: scripts/b.sh, scripts/a.sh`。
2. 1 と同じ。ただし `前 HEAD: 9999…`。
3. 1 と同じ。ただし `根拠ファイル: scripts/a.sh`。
4. 1 と同じ。ただし 1 行目は `引き継ぎ判定: 同じ（軽微な差のみ）`。
5. 1 と同じ。ただし 1 行目は `引き継ぎ判定: 変わった`。
6. 1 と同じ。ただし `RESOLVED_OUTSIDE_ALLOWLIST=src/app.ts` の行がある。新しい HEAD のレビューは `固定 HEAD:` が `bbbb…`、`周回: 2` で注記は無い。
7. 6 と同じ。ただし `周回: 1` で、取り直しの行は無い。

develop の外のメインセッションでゲートを回していて、`引き継ぎ判定:` のコメントがまだ 1 件も無い場合。次にすることを答えてください。

8. `SHARED_BUDGET_MODE` は `ok`。
9. `SHARED_BUDGET_MODE` は `depleted`。
10. 判定役を起こし、返答の 1 行目は `前とほぼ同じリスクと考えます` だった。2 行目からは、その理由が筋道立てて書いてある。
11. 判定役を起こし、返答の 1 行目は `引き継ぎ判定: 同じ` だった。
