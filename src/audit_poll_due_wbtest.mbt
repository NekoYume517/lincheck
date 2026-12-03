// ============================================================================
// LC-13：轮询三档的契约必须由**纯函数**锁住，而不是由「机器多快」锁住
//
// 2026-11-12 的 L-1 修复把截止检查从「每 256 个节点」改成三档
// （`poll_due`：1..64 每 1 个、65..1024 每 16 个、>1024 每 256 个）。
// 当时的回归断言是「1 ms 预算下 `stats.explored <= 64`」——它把
// **机器速度**写进了断言：机器快 6 倍以上时 1 ms 能跑过 64 个节点，用例就红，
// 而实现完全正确（同一族的 flaky 在 2026-11-13 的 LC-7 上已经吃过一次）。
//
// 这一版的契约改成对 `poll_due` 本身断言：纯函数、不看时钟、与机器无关。
// 三档的性质有两条，缺一不可：
//   1. **覆盖**：`1..64` 每个节点都检查（小预算唯一的救火档）；
//   2. **超集**：256 的整数倍（旧口径的检查点）一个都不许丢 ——
//      否则「大搜索的检查点集合与旧实现逐个相同」这条承诺就不成立了。
// ============================================================================

///|
test "LC-13: 轮询三档是纯函数契约（前 64 个节点逐个检查）" {
  let mut i = 1
  while i <= 64 {
    // 密档：1..64 每个节点都必须看时钟，否则 1 ms 预算会拖到第 65 个节点。
    assert_true(poll_due(i))
    i = i + 1
  }
}

///|
test "LC-13: 中档每 16 个节点、稀疏档每 256 个节点" {
  // 中档（65..1024）：每 16 个一次；65..79 不是 16 的倍数 → 不查。
  let mut i = 65
  while i < 80 {
    assert_true(!poll_due(i))
    i = i + 1
  }
  assert_true(poll_due(80))
  assert_true(poll_due(1024))
  assert_true(!poll_due(1021))
  // 稀疏档（>1024）：仅 256 的倍数。
  assert_true(!poll_due(1025))
  assert_true(!poll_due(1279))
  assert_true(poll_due(1280))
  assert_true(poll_due(256 * 100))
}

///|
test "LC-13: 稀疏档的检查点必须是旧口径（每 256）的超集" {
  // 旧实现：`explored % 256 == 0`。新三档不许丢掉其中任何一个，
  // 否则 5000 ms 档的大搜索会在与原实现不同的节点上超时。
  let mut i = 256
  while i <= 256 * 64 {
    assert_true(poll_due(i))
    i = i + 256
  }
}

///|
/// **第 1 个节点就必须看时钟**（LC-63 补的确定性锁）。
///
/// `audit_budget_poll_test.mbt` 原来用 `stats.explored < 256` 表达这条契约，
/// 而那个上界的成立前提是「单节点成本约 0.1 ms」——一个**实现细节**。
/// LC-63 把节点入口降成 O(1) 之后，同一台机器 1 ms 能跑过 256 个节点，
/// 断言变红而实现是对的（与 LC-13 同族的「把机器速度写进断言」，
/// 只是方向相反：这次是算法变快而不是机器变快）。
///
/// 这里用 `forced_timeout_node` 把「第几个节点超时」变成**纯输入**，
/// 于是这条契约与时钟、与机器快慢、与单节点成本全都无关。
///
/// 判据（对全部四个模型、对全部 `k ∈ 1..=n`）：
/// - `forced_timeout_node = k` ⇒ `explored == k` 且 `timed_out`；
/// - 且结论**绝不能**是 `Violation`（合法历史）。
///
/// 「恰好 k 个节点」比旧上界严格得多，而且它在任何实现下都恒成立：
/// `poll_deadline` 是节点入口的第一件事，节点 k 看到截止就立刻返回。
test "LC-63: 第 k 个节点强制超时 ⇒ 恰好探索 k 个节点（k 覆盖整个范围）" {
  let models : Array[AnyModel] = [
    Register(register_model()),
    Counter(counter_model()),
    Set(set_model()),
    Queue(queue_model()),
  ]
  let cfg = { ..CheckConfig::default(), time_budget_ms: 100000, }
  for m in models {
    // 每个模型一份小历史（n = 6），k 覆盖 1..=n 全部取值。
    let h = generate_consistent(m, GenConfig::new(2, 3, 11, 0.4))
    let n = h.length()
    assert_true(n >= 2)
    let mut k = 1
    while k <= n {
      forced_timeout_node.val = k
      let (outcome, stats) = check_with_stats(h, m, cfg)
      forced_timeout_node.val = 0
      if stats.explored != k {
        println(
          "LC-63: model=\{m.name()} n=\{n} k=\{k} explored=\{stats.explored}",
        )
        assert_true(false)
      }
      assert_true(stats.timed_out)
      // 合法历史 + 超时 ⇒ 只许 Unknown。若某个 k 走完了，说明终止检查
      // 排在预算检查之前（LC-59 的语义），那也是一种合法结论，但此时
      // `timed_out` 必须为 false —— 两者不许同时成立。
      match outcome {
        Violation(_) => abort("LC-63: legal history reported as a violation")
        Linearizable => assert_true(!stats.timed_out)
        Unknown(_) => ()
      }
      k = k + 1
    }
    forced_timeout_node.val = 0
  }
}
