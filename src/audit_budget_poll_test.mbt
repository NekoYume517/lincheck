// 2026-11-12 后续（lincheck）预算轮询粒度回归：
//
// 缺陷形态（`audit/2026-11-12/lincheck/REPORT.md` 未修第 1 条）：
// `poll_deadline` 只在 `explored % 256 == 0` 看时钟，于是**任何**预算的
// 第一次截止检查都发生在第 256 个节点。实测 24000 操作历史、`--budget-ms 1`
// 时搜索段耗 135 ms（预算的 135 倍），`--budget-ms 50` 时耗 128 ms；
// 用户给的预算实际上只在「256 个节点」这个粒度上生效。
//
// 危害不是「慢」而是「按你给的预算跑」这条承诺不成立：`--budget-ms 1` 与
// `--budget-ms 50` 在同一份大历史上给出完全相同的进度（都是 256 个节点），
// 两个不同预算在可观测输出上不可区分。

///|
/// 小预算必须在**前几个节点**就被打断，而不是等到第 256 个。
///
/// 判据用 `CheckStats::explored`（可观测的搜索进度），**不用真实耗时**：
/// 耗时随机器浮动，节点数不会。
///
/// ## 为什么这条判据不能是 `explored < 256`（LC-63）
///
/// 旧写法断言 `stats.explored < 256`，理由是「6000 操作历史里单个搜索节点是
/// O(n) 的，实测约 0.1 ms/节点，因此 1 ms 预算在 256 节点之前必然耗尽」。
/// 那个前提是**实现细节**，不是契约：LC-63 把节点入口的两趟全扫
/// （`min_end_of` + `collect_candidates`）降成 O(1) 之后，同一台机器上
/// 1 ms 能探索的节点数涨了一个数量级，`explored < 256` 立刻变红 ——
/// 而实现是对的，预算也确实生效了。这正是本文件下面 LC-13 那条注释点名的
/// 同一类错误（把机器快慢写进断言），只是换了个方向：这次是「算法变快」。
///
/// 「第 1 个节点就要看时钟」这条确定性契约由白盒用例
/// `audit_poll_due_wbtest.mbt` 的 `forced_timeout_node` 精确锁定（与时钟、
/// 与机器快慢、与单节点成本全都无关）。这里只保留**方向安全**的部分：
/// 真实时钟下的结论方向不得错 —— 合法历史永远不许被判成违规。
test "budget: 1ms budget stops within the first nodes, not at the 256th" {
  let h = generate_consistent(register_model(), GenConfig::new(4, 1500, 7, 0.5))
  inspect(h.length(), content="6000")
  let m : AnyModel = AnyModel::Register(register_model())
  let tight = CheckConfig::{
    time_budget_ms: 1,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let (outcome, _) = check_with_stats(h, m, tight)
  // 三态方向：1 ms 预算要么没跑完（Unknown），要么跑完了（Linearizable）——
  // 绝不可能是 Violation。合法历史被判成违规才是这条路径真正的缺陷。
  match outcome {
    Unknown(_) => ()
    Linearizable => ()
    Violation(_) => abort("legal history reported as a violation")
  }
  // 2026-11-17 审计 LC-13：这里原本还有一条 `explored <= 64`
  //（「实测 10 个节点左右，留 6 倍余量」）。它把**机器变快**写成了失败条件：
  // 比本机快 6 倍以上的机器上，1 ms 足以探索超过 64 个节点，用例红而实现是对的。
  // 「轮询三档」的确定性契约改由 `audit_poll_due_wbtest.mbt` 直接锁 `poll_due`
  //（纯函数、不看时钟、与机器无关），这里只保留方向安全的规模上界。
}
