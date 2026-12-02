// LC-59：预算检查排在终止检查之前 —— 恰好落在「完成节点」上的超时会把一个
// **已经证明**的结论降级成 `Unknown`。
//
// ## 缺陷形态
//
// `dfs` 的节点入口做三件事：记账、看预算、看是否走完。旧顺序是
//
//     ctx.explored += 1
//     poll_deadline(ctx)
//     if ctx.timed_out { return false }      ← 先看预算
//     if frame.depth == total { return true } ← 后看是否走完
//
// 于是当截止时刻恰好落在 `depth == total` 那个节点上时，函数在**已经能给出
// 结论**的情况下返回失败，`check_with` 再按 `timed_out` 把结论改写成
// `Unknown`。
//
// 这不是「超时了所以不知道」：合法全序已经找到，答案不在预算里。真正的危害
// 是**结论随机器速度抖动** —— 同一份历史，快机器给 `Linearizable`、慢一点给
// `Unknown`，而两者都自称「按你给的预算跑」。产品的判定不该由机器快慢决定。
//
// ## 为什么复现不能靠真实耗时
//
// 「跑到刚好 1 ms」这种构造会把机器速度写进断言（LC-13 的教训：`explored <= 64`
// 在更快的机器上必红）。所以用 `force_timeout_at_node(k)`：让第 k 个搜索节点
// **确定地**看到「截止已到」，与时钟无关。
//
// 一条单操作历史的节点序列是固定的：
//
//     节点 1 → depth 0（≠ total）   ← 真的没搜完
//     节点 2 → depth 1（= total）   ← 完成节点
//
// 因此 `k = 2` 精确复现「超时落在完成节点上」，`k = 1` 是它的对照
// （真的没搜完，必须仍然是 `Unknown`）。

///|
fn lc59_history() -> History {
  {
    operations: [
      Operation::{
        id: 0,
        process: 0,
        kind: Write(1),
        result: Ok,
        start: 0L,
        end: 10L,
      },
    ],
  }
}

///|
fn lc59_cfg() -> CheckConfig {
  { time_budget_ms: 100000, max_states: 200_000, allow_unknown_results: false, }
}

///|
test "LC-59: 超时恰好落在完成节点上时，结论仍是 Linearizable" {
  let h = lc59_history()
  let m = register_model()
  // 对照：节点 1 超时 —— 真的没搜完。这条同时守住「修复不能把任何超时都
  // 变成 Linearizable」。
  forced_timeout_node.val = 1
  let early = check_with(h, m, lc59_cfg())
  forced_timeout_node.val = 0
  match early {
    Unknown(_) => ()
    Linearizable =>
      abort("LC-59: 第 1 个节点（depth 0）就超时却报 Linearizable")
    Violation(_) =>
      abort("LC-59: 第 1 个节点（depth 0）就超时却报 Violation")
  }
  // 正题：节点 2 就是 depth == total 的完成节点。
  forced_timeout_node.val = 2
  let done = check_with(h, m, lc59_cfg())
  forced_timeout_node.val = 0
  match done {
    Linearizable => ()
    Unknown(_) =>
      abort(
        "LC-59: 完成节点上的超时把已证明的结论降级成了 Unknown（预算检查排在终止检查之前）",
      )
    Violation(_) => abort("LC-59: 合法历史被判成违规")
  }
}

///|
/// `check_with_stats` 与 `check_with` 必须同结论（两条入口共用同一套 `dfs`）。
///
/// 同时锁定 `timed_out` 的口径：终止检查排在预算检查**之前**，所以完成节点
/// 根本不去看时钟 —— `timed_out` 保持 `false`，结论与统计两个字段都不撒谎。
/// （旧实现里这一格是 `timed_out = true` + 结论 `Unknown`：明明已经证明了，
/// 却同时报告「超时」与「不知道」。）
test "LC-59: check_with_stats 同结论，且完成节点不算超时" {
  let h = lc59_history()
  forced_timeout_node.val = 2
  let (outcome, stats) = check_with_stats(h, register_model(), lc59_cfg())
  forced_timeout_node.val = 0
  match outcome {
    Linearizable => ()
    Unknown(_) =>
      abort("LC-59: check_with_stats 在完成节点上给了 Unknown")
    Violation(_) => abort("LC-59: 合法历史被判成违规")
  }
  assert_true(!stats.timed_out)
  assert_eq(stats.explored, 2)
}

///|
/// 守护：强制钩子关掉之后，正常路径的节点数与结论都不受影响
/// （单操作历史恰好 2 个节点：depth 0 与 depth 1）。
test "LC-59 守护: 关掉强制钩子后单操作历史仍是 2 个节点" {
  forced_timeout_node.val = 0
  let (outcome, stats) = check_with_stats(
    lc59_history(),
    register_model(),
    lc59_cfg(),
  )
  match outcome {
    Linearizable => ()
    _ => abort("LC-59: 单操作合法历史不是 Linearizable")
  }
  assert_eq(stats.explored, 2)
  assert_true(!stats.timed_out)
}
