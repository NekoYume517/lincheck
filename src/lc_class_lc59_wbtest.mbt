// ============================================================================
// lc_class_lc59_wbtest.mbt —— LC-59 的**类**：预算恰好耗尽在完成节点上
//
// ## 缺陷形态
//
// `dfs` 的节点入口旧顺序是「记账 → 看预算 → 超时就 `return false` → 再看是否
// 走完」。于是截止时刻恰好落在 `depth == total` 那个节点上时，函数在**已经能
// 给出结论**的情况下返回失败，`check_with` 再按 `timed_out` 把结论改写成
// `Unknown`。
//
// 危害不是「慢」而是**结论随机器速度抖动**：同一份历史，快机器给
// `Linearizable`、慢一点给 `Unknown`。
//
// ## 为什么必须参数化整个范围
//
// 原用例（`lc59_budget_completion_wbtest.mbt`）只测 `k = 2` —— 一份**单操作**
// 历史的完成节点。而「完成节点」出现在**每一层**：
//
// - 直线历史（唯一全序、候选恒为 1）有 n+1 个节点，完成节点是最后一个；
// - 分支历史里 `depth == total` 可能出现在**任意**节点位置（先试错的候选
//   之后才走通）。
//
// 只测 k=2 等于只测「n=1 的历史」。缺陷的判据（「已证明优先于预算到点」）
// 与 n 无关，所以类级判据必须让 k 走遍**全范围**。
//
// ## oracle（与被测实现无共享逻辑）
//
// 「第 k 个节点是完成节点」的独立判据：**不强制超时时**，搜索在 k 个节点内
// 就结束了（`base_stats.explored <= k`）⇒ 第 k 个节点必然已经拿到答案。
// 此时强制第 k 个节点超时**必须**给出同一个结论 —— 不许降级成 `Unknown`。
// ============================================================================

///|
/// **LC-59 类级判据**：对每个超时节点 k ∈ [1, 基线节点总数]，
/// 若 k 已覆盖答案（`base_stats.explored <= k`），强制第 k 个节点超时后
/// 结论必须与基线相同。
///
/// 规模：4 模型 × 2 份历史（直线 + 分支）× 每个历史的全部节点位置。
test "LC-59 类: 完成节点上的超时不得把已证明的结论降级（超时节点覆盖全范围）" {
  let models : Array[AnyModel] = [
    Register(register_model()),
    Counter(counter_model()),
    Set(set_model()),
    Queue(queue_model()),
  ]
  let cfg : CheckConfig = {
    time_budget_ms: 100000,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let mut completion_cells = 0
  for m in models {
    // 直线（唯一全序，候选恒为 1）与分支（多个候选，depth==total 可能在任意位置）
    let straight = generate_consistent(m, GenConfig::new(1, 4, 3, 0.0))
    let branchy = generate_consistent(m, GenConfig::new(3, 2, 5, 1.0))
    for h in [straight, branchy] {
      let n = h.length()
      assert_true(n >= 2)
      forced_timeout_node.val = 0
      let (base, base_stats) = check_with_stats(h, m, cfg)
      let total_nodes = base_stats.explored
      assert_true(total_nodes >= n)
      let mut k = 1
      while k <= total_nodes {
        forced_timeout_node.val = k
        let (forced, stats) = check_with_stats(h, m, cfg)
        forced_timeout_node.val = 0
        // 判据零：恰好停在 k 个节点（`poll_deadline` 是节点入口第一件事）
        if stats.explored != k {
          abort(
            "LC-59 类: model=\{m.name()} n=\{n} k=\{k} explored=\{stats.explored}（应恰好停在 k）",
          )
        }
        // 关键格：k 已覆盖答案
        if base_stats.explored <= k {
          completion_cells = completion_cells + 1
          match (base, forced) {
            (Linearizable, Linearizable) => ()
            (Violation(_), Violation(_)) => ()
            (Linearizable, Unknown(_)) =>
              abort(
                "LC-59 类: model=\{m.name()} n=\{n} k=\{k} —— 不强制时 \{base_stats.explored} 个节点就得出 Linearizable，强制第 k 个节点超时却降级成 Unknown（预算检查排在终止检查之前）",
              )
            (Violation(_), Unknown(_)) =>
              abort(
                "LC-59 类: model=\{m.name()} n=\{n} k=\{k} —— 已证明违规却降级成 Unknown",
              )
            _ =>
              abort(
                "LC-59 类: 强制超时给出了与基线不同的结论（同一格不该有两种答案）",
              )
          }
        }
        k = k + 1
      }
    }
  }
  // 哨兵：确实踩到了「完成节点」这一格，否则上面的判据是空转。
  assert_true(completion_cells > 0)
}

///|
/// **LC-59 类的反向判据**：`timed_out` 与「有没有结论」是两件事。
///
/// 完成节点根本不看时钟（终止检查在前），所以那一格 `timed_out == false`。
/// 旧实现里这一格是 `timed_out = true` + 结论 `Unknown`：明明已经证明了，
/// 却同时报告「超时」与「不知道」。
///
/// 这条与上一条互补：上一条锁「结论不许降级」，这条锁「记账不许撒谎」。
test "LC-59 类: 完成节点上不报超时（timed_out 与结论自洽）" {
  let cfg : CheckConfig = {
    time_budget_ms: 100000,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let m : AnyModel = Register(register_model())
  let h = generate_consistent(m, GenConfig::new(1, 5, 9, 0.0))
  let n = h.length()
  forced_timeout_node.val = 0
  let (base, base_stats) = check_with_stats(h, m, cfg)
  assert_true(base is Linearizable)
  let total_nodes = base_stats.explored
  // 完成节点 = 最后一个节点（直线历史里 depth == total 只在那里出现）
  forced_timeout_node.val = total_nodes
  let (forced, stats) = check_with_stats(h, m, cfg)
  forced_timeout_node.val = 0
  assert_true(forced is Linearizable)
  assert_true(!stats.timed_out)
  assert_eq(stats.explored, total_nodes)
  ignore(n)
}
