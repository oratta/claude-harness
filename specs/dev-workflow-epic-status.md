# dev-workflow のエピックの状態の表示

## 目的

エピックの親と主が、子の PR の CI を読み違えずに次の一手を決められるようにするための決まり。

## 壊してはいけない決まり

- 同じ workflow の同名のチェックが複数の run にあるときは、新しい run の行で CI を判定する（規則は `pr-state.sh`）。別の workflow の同名のチェックは置き換えない。テスト: plugins/dev-workflow/tests/epic-status.bats「same workflow same check: an old CANCELLED run is replaced by a newer SUCCESS」 テスト: plugins/dev-workflow/tests/epic-status.bats「same check name in different workflows is not replaced」
- run の一覧を取れず、同名のチェックが複数の run にあるときは、失敗とも通過とも決めない。テスト: plugins/dev-workflow/tests/epic-status.bats「run list failure with a check name on several runs decides neither failure nor success」

## 守らないもの

- run を照会するのは、全件で数えて CI が失敗になった PR だけ。古い run が成功のままで新しい run がまだチェックに現れていない PR が通過と出ることは許す

## 入口

- plugins/dev-workflow/scripts/epic-status.sh
