// ============================================================================
// LC-61 —— 穷举差分：独立暴力 oracle vs `check`
//
// ## 为什么要有第二套 oracle
//
// `checker.mbt` 的搜索依赖两处**优化**：WGL 候选条件（`op.start <= min_end`）
// 与 Lowe 状态缓存。任何一处写错都会让「存在合法全序」被误判成「不存在」
// ——假 `Violation`；反过来，缓存键漏掉一个状态分量会让「不存在」被误判成
// 「存在」——假 `Linearizable`，这是最坏的一类，产品直接失守。
//
// 本文件的 `lc61_brute` 用**全排列枚举**判定，与 `checker.mbt` 不共享搜索
// 代码：不调用 `dfs`、不查缓存、不做候选剪枝。n <= 4 时它对枚举空间里的
// 每一条历史都是可判定的 ground truth，因此任何一处剪枝/缓存写错都会在这里
// 现形。模型语义（`apply` / `accepts`）是**规范**而非被测对象，两套判定
// 共用它是刻意的 —— 被测的是搜索，不是模型。
//
// ## 判定口径（与 docs/algorithm.md 逐条对齐）
//
// 一个全序 `p` 是合法线性化，当且仅当：
//   1. 实时约束：对任意 i < j，不允许 `ops[p[j]].end < ops[p[i]].start`
//      （`end == start` 视为并发 —— 与 `happens_before` 的严格不等号同口径）
//   2. 语义约束：从 `model.init()` 出发逐个 `apply`，模型必须接受**该步前置
//      状态**下历史记录的结果
//
// 存在同时满足两条的全序 → Linearizable；否则 → Violation。
//
// ## 枚举空间
//
// 每个位置独立取「(操作种类, 记录结果) × 时间区间」的一个模板：
//   · 操作种类/结果取自各模型的高碰撞字母表（同值重复写、读未写过的键、
//     矛盾 CAS、空队列出队、读空集）；
//   · 区间形状 A(0,0) B(0,10) C(10,10) D(20,20) 覆盖：零宽区间、
//     全重叠、`end == start` 的相接（并发边界）、严格先后。
//
// 时间轴关系刻意包含 `B.end == C.start`（10 == 10）—— 这一格正是
// `happens_before` 用严格 `<` 的地方，也是最容易写成 `<=` 的边界。
//
// ## 两个方向
//
//   · 假 Linearizable（oracle 说违规、check 说合法）—— 最坏，先报；
//   · 假 Violation（oracle 说合法、check 说违规）—— 次之；
//   · Unknown（无预算上限却拿不到结论）—— 也算失配。
// ============================================================================

///|
/// 区间形状：`(start, end)`。
///
/// A/C 是零宽区间（`start == end`），B/D 是宽区间。
/// `B.end == C.start == 10` 让「相接」成为并发；`A.end < C.start` 让
/// 「零宽在前」成为强制先后。
fn lc61_shapes() -> Array[(Int64, Int64)] {
  [(0L, 0L), (0L, 10L), (10L, 10L), (20L, 20L)]
}

///|
fn lc61_register_alpha() -> Array[(OpKind, OpResult)] {
  [
    (Write(1), Ok),
    (Write(2), Ok),
    (Read, Value(0)),
    (Read, Value(1)),
    (Cas(0, 1), Bool(true)),
    (Cas(1, 2), Bool(false)),
  ]
}

///|
fn lc61_counter_alpha() -> Array[(OpKind, OpResult)] {
  [
    (Write(1), Ok),
    (Write(2), Ok),
    (Write(0), Ok),
    (Read, Value(0)),
    (Read, Value(1)),
    (Read, Value(2)),
  ]
}

///|
fn lc61_set_alpha() -> Array[(OpKind, OpResult)] {
  [
    (Append(0), Ok),
    (Append(1), Ok),
    (Pop, Bool(true)),
    (Pop, Bool(false)),
    (Read, Value(0)),
    (Read, Value(-1)),
  ]
}

///|
fn lc61_queue_alpha() -> Array[(OpKind, OpResult)] {
  [
    (Append(0), Ok),
    (Append(1), Ok),
    (Pop, Value(0)),
    (Pop, Empty),
    (Read, Value(0)),
    (Read, Value(-1)),
  ]
}

// ============================================================
// 独立暴力 oracle
// ============================================================

///|
/// 全排列枚举。返回 true = 存在合法线性化。
///
/// `perm[k]` 是第 k 步选中的操作下标，`used` 标记已用，`state` 是前 k 步
/// 依次 `apply` 后的状态。前缀已合法，因此只需把新候选与**全部**已选操作
/// 比较实时约束（n <= 4，成本可忽略，且显然正确）。
fn[M : Model] lc61_brute_go(
  model : M,
  ops : Array[Operation],
  perm : Array[Int32],
  used : Array[Bool],
  state : State,
  depth : Int32,
) -> Bool {
  let n = ops.length()
  if depth == n {
    return true
  }
  let mut i = 0
  while i < n {
    if !used[i] {
      let op = ops[i]
      let mut legal = true
      let mut k = 0
      while k < depth {
        // `prev` 已排在 `op` 之前；非法当且仅当 `op` 在 `prev` 之前完成。
        if op.end < ops[perm[k]].start {
          legal = false
        }
        k = k + 1
      }
      if legal {
        match model.apply(state, op.kind) {
          Some((next, expected)) =>
            if model.accepts(state, op.kind, expected, op.result) {
              used[i] = true
              perm[depth] = i
              if lc61_brute_go(model, ops, perm, used, next, depth + 1) {
                return true
              }
              used[i] = false
            }
          None => ()
        }
      }
    }
    i = i + 1
  }
  false
}

///|
/// 暴力判定的入口：true = 线性一致。
fn[M : Model] lc61_brute(model : M, ops : Array[Operation]) -> Bool {
  let n = ops.length()
  let perm : Array[Int32] = []
  let used : Array[Bool] = []
  let mut i = 0
  while i < n {
    perm.push(0)
    used.push(false)
    i = i + 1
  }
  lc61_brute_go(model, ops, perm, used, model.init(), 0)
}

// ============================================================
// 差分记账
// ============================================================

///|
let lc61_cases : Ref[Int32] = { val: 0, }

///|
let lc61_false_linearizable : Ref[Int32] = { val: 0, }

///|
let lc61_false_violation : Ref[Int32] = { val: 0, }

///|
let lc61_unknown : Ref[Int32] = { val: 0, }

///|
let lc61_first : Ref[String] = { val: "", }

///|
fn lc61_render(ops : Array[Operation]) -> String {
  let sb = StringBuilder()
  for op in ops {
    sb.write_string("\n    ")
    sb.write_string(format_op(op))
  }
  sb.to_string()
}

///|
fn lc61_cfg() -> CheckConfig {
  { time_budget_ms: 0, max_states: 200_000, allow_unknown_results: false, }
}

///|
fn lc61_reset() -> Unit {
  lc61_cases.val = 0
  lc61_false_linearizable.val = 0
  lc61_false_violation.val = 0
  lc61_unknown.val = 0
  lc61_first.val = ""
}

///|
fn lc61_report() -> Unit raise {
  let bad = lc61_false_linearizable.val +
    lc61_false_violation.val +
    lc61_unknown.val
  if bad > 0 {
    println(
      "LC-61 差分条数=" +
      lc61_cases.val.to_string() +
      " 假Linearizable=" +
      lc61_false_linearizable.val.to_string() +
      " 假Violation=" +
      lc61_false_violation.val.to_string() +
      " Unknown=" +
      lc61_unknown.val.to_string(),
    )
    println("LC-61 FIRST: " + lc61_first.val)
  }
  assert_eq(bad, 0)
}

///|
/// 单个用例：oracle 与 `check` 必须同结论。
fn[M : Model] lc61_compare(
  model : M,
  tag : String,
  ops : Array[Operation],
) -> Unit {
  lc61_cases.val = lc61_cases.val + 1
  let truth = lc61_brute(model, ops)
  let outcome = check_with({ operations: ops, }, model, lc61_cfg())
  let agreed = match outcome {
    Linearizable => truth
    Violation(_) => !truth
    Unknown(_) => false
  }
  if agreed {
    return
  }
  let got = match outcome {
    Linearizable => "LINEARIZABLE"
    Violation(_) => "VIOLATION"
    Unknown(_) => "UNKNOWN"
  }
  match outcome {
    Unknown(_) => lc61_unknown.val = lc61_unknown.val + 1
    Linearizable => lc61_false_violation.val = lc61_false_violation.val + 1
    Violation(_) =>
      lc61_false_linearizable.val = lc61_false_linearizable.val + 1
  }
  if lc61_first.val.length() == 0 {
    lc61_first.val = tag +
      " oracle=" +
      (if truth { "LINEARIZABLE" } else { "VIOLATION" }) +
      " check=" +
      got +
      lc61_render(ops)
  }
}

///|
/// 把混合进制计数器 `code` 拆成 `n` 个模板下标并构造历史。
fn lc61_build(
  alpha : Array[(OpKind, OpResult)],
  shapes : Array[(Int64, Int64)],
  n : Int32,
  code : Int32,
) -> Array[Operation] {
  let t = alpha.length() * shapes.length()
  let ops : Array[Operation] = []
  let mut rest = code
  let mut i = 0
  while i < n {
    let slot = rest % t
    rest = rest / t
    let (kind, result) = alpha[slot % alpha.length()]
    let (start, stop) = shapes[slot / alpha.length()]
    ops.push(Operation::{ id: i, process: 0, kind, result, start, end: stop, })
    i = i + 1
  }
  ops
}

///|
/// 穷举 `n` 个位置的全部模板组合。
fn[M : Model] lc61_enum(
  model : M,
  tag : String,
  alpha : Array[(OpKind, OpResult)],
  shapes : Array[(Int64, Int64)],
  n : Int32,
) -> Unit {
  let t = alpha.length() * shapes.length()
  let mut total = 1
  let mut i = 0
  while i < n {
    total = total * t
    i = i + 1
  }
  let mut code = 0
  while code < total {
    lc61_compare(model, tag, lc61_build(alpha, shapes, n, code))
    code = code + 1
  }
}

// ============================================================
// 用例
// ============================================================

///|
test "LC-61: 穷举差分 n<=3（四模型 × 零宽/相接/重叠区间）" {
  lc61_reset()
  let shapes = lc61_shapes()
  let models : Array[(String, AnyModel, Array[(OpKind, OpResult)])] = [
    ("register", Register(register_model()), lc61_register_alpha()),
    ("counter", Counter(counter_model()), lc61_counter_alpha()),
    ("set", Set(set_model()), lc61_set_alpha()),
    ("queue", Queue(queue_model()), lc61_queue_alpha()),
  ]
  for entry in models {
    let (tag, model, alpha) = entry
    let mut n = 1
    while n <= 3 {
      lc61_enum(model, tag, alpha, shapes, n)
      n = n + 1
    }
  }
  // 证据：条数写进断言，防止「枚举被悄悄清空」这类退化。
  assert_true(lc61_cases.val > 50_000)
  lc61_report()
}

///|
/// n = 4 时组合数爆炸（24^4），改用**收窄字母表**换取更深一层的覆盖。
///
/// 收窄方式是「只留最容易互相矛盾的两三个操作 + 两种区间」：
/// 深层反例几乎都需要「读到的值来自更早的写」，两个写 + 一个读就够了。
fn lc61_narrow(
  alpha : Array[(OpKind, OpResult)],
  keep : Array[Int32],
) -> Array[(OpKind, OpResult)] {
  let out : Array[(OpKind, OpResult)] = []
  for k in keep {
    out.push(alpha[k])
  }
  out
}

///|
test "LC-61: 穷举差分 n=4（收窄字母表，更深一层的读写交错）" {
  lc61_reset()
  let shapes : Array[(Int64, Int64)] = [(0L, 10L), (10L, 10L)]
  let cases : Array[(String, AnyModel, Array[(OpKind, OpResult)])] = [
    (
      "register",
      Register(register_model()),
      lc61_narrow(lc61_register_alpha(), [0, 1, 3]),
    ),
    (
      "counter",
      Counter(counter_model()),
      lc61_narrow(lc61_counter_alpha(), [0, 1, 4]),
    ),
    ("set", Set(set_model()), lc61_narrow(lc61_set_alpha(), [0, 1, 5])),
    ("queue", Queue(queue_model()), lc61_narrow(lc61_queue_alpha(), [0, 1, 4])),
  ]
  for entry in cases {
    let (tag, model, alpha) = entry
    lc61_enum(model, tag, alpha, shapes, 4)
  }
  assert_true(lc61_cases.val > 2_000)
  lc61_report()
}

///|
/// 缓存开关必须不改变语义：同一条历史，`max_states` 打开与关闭的结论相同。
///
/// `max_states <= 0` 在实现里是**完全关闭**（早退 + 永不写入），因此这是
/// 「缓存键是否漏了状态分量」的正面判据：漏了就会有一条历史在开启缓存时
/// 被错误命中、判成失败，从而翻成假 `Violation`。
test "LC-61: 缓存开启与关闭的结论逐条相同（穷举 n<=3）" {
  let shapes = lc61_shapes()
  let models : Array[(String, AnyModel, Array[(OpKind, OpResult)])] = [
    ("register", Register(register_model()), lc61_register_alpha()),
    ("counter", Counter(counter_model()), lc61_counter_alpha()),
    ("set", Set(set_model()), lc61_set_alpha()),
    ("queue", Queue(queue_model()), lc61_queue_alpha()),
  ]
  let on : CheckConfig = {
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let off : CheckConfig = {
    time_budget_ms: 0,
    max_states: 0,
    allow_unknown_results: false,
  }
  let mut checked = 0
  let mut bad = 0
  let mut first = ""
  for entry in models {
    let (tag, model, alpha) = entry
    let t = alpha.length() * shapes.length()
    let mut n = 1
    while n <= 3 {
      let mut total = 1
      let mut i = 0
      while i < n {
        total = total * t
        i = i + 1
      }
      let mut code = 0
      while code < total {
        let ops = lc61_build(alpha, shapes, n, code)
        let h : History = { operations: ops, }
        let a = check(h, model, on)
        let b = check(h, model, off)
        checked = checked + 1
        let same = match (a, b) {
          (Linearizable, Linearizable) => true
          (Violation(_), Violation(_)) => true
          (Unknown(_), Unknown(_)) => true
          _ => false
        }
        if !same {
          bad = bad + 1
          if first.length() == 0 {
            first = tag + " n=" + n.to_string() + lc61_render(ops)
          }
        }
        code = code + 1
      }
      n = n + 1
    }
  }
  assert_true(checked > 50_000)
  if bad > 0 {
    println(
      "LC-61 缓存开关失配 " + bad.to_string() + " 条，首条：" + first,
    )
  }
  assert_eq(bad, 0)
}

///|
/// 关闭缓存时缓存条目数必须真的是 0 —— 否则上一条判据是空的
/// （「开关」其实没关上，两边跑的是同一条路径）。
test "LC-61: max_states<=0 真的关掉了缓存" {
  let ops : Array[Operation] = [
    Operation::{
      id: 0,
      process: 0,
      kind: Write(1),
      result: Ok,
      start: 0L,
      end: 10L,
    },
    Operation::{
      id: 1,
      process: 1,
      kind: Read,
      result: Value(0),
      start: 0L,
      end: 10L,
    },
    Operation::{
      id: 2,
      process: 2,
      kind: Write(2),
      result: Ok,
      start: 20L,
      end: 30L,
    },
  ]
  let h : History = { operations: ops, }
  let off : CheckConfig = {
    time_budget_ms: 0,
    max_states: 0,
    allow_unknown_results: false,
  }
  let on : CheckConfig = {
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let (_, stats_off) = check_with_stats(h, register_model(), off)
  assert_eq(stats_off.cache_size, 0)
  let (_, stats_on) = check_with_stats(h, register_model(), on)
  assert_true(stats_on.cache_size > 0)
}

// ============================================================
// 入口一致性与测试钩子隔离
// ============================================================

///|
/// `check_with` 与 `check_with_stats` 共用同一套 `dfs`，因此对**同一条历史**
/// 必须给出同一结论。旧实现的差异只可能来自「多带计数」，而计数不该改变
/// 判定 —— 这条断言把「两个入口悄悄分叉」锁成可达失败。
test "LC-61: check_with 与 check_with_stats 逐条同结论（穷举 n<=3）" {
  let shapes = lc61_shapes()
  let models : Array[(String, AnyModel, Array[(OpKind, OpResult)])] = [
    ("register", Register(register_model()), lc61_register_alpha()),
    ("counter", Counter(counter_model()), lc61_counter_alpha()),
    ("set", Set(set_model()), lc61_set_alpha()),
    ("queue", Queue(queue_model()), lc61_queue_alpha()),
  ]
  let cfg = lc61_cfg()
  let mut checked = 0
  let mut bad = 0
  let mut first = ""
  for entry in models {
    let (tag, model, alpha) = entry
    let t = alpha.length() * shapes.length()
    let mut n = 1
    while n <= 3 {
      let mut total = 1
      let mut i = 0
      while i < n {
        total = total * t
        i = i + 1
      }
      let mut code = 0
      while code < total {
        let ops = lc61_build(alpha, shapes, n, code)
        let h : History = { operations: ops, }
        let a = check(h, model, cfg)
        let (b, stats) = check_with_stats(h, model, cfg)
        checked = checked + 1
        let same = match (a, b) {
          (Linearizable, Linearizable) => true
          (Violation(_), Violation(_)) => true
          (Unknown(_), Unknown(_)) => true
          _ => false
        }
        // 无预算上限 ⇒ 不得报超时
        if !same || stats.timed_out {
          bad = bad + 1
          if first.length() == 0 {
            first = tag + " n=" + n.to_string() + lc61_render(ops)
          }
        }
        code = code + 1
      }
      n = n + 1
    }
  }
  assert_true(checked > 50_000)
  if bad > 0 {
    println(
      "LC-61 双入口失配 " + bad.to_string() + " 条，首条：" + first,
    )
  }
  assert_eq(bad, 0)
}

///|
/// `forced_timeout_node` 是白盒测试钩子（第 N 个搜索节点确定地看到截止）。
/// 它一旦泄漏，**之后所有**检查都会静默变成 `Unknown` —— 那是最难定位的
/// 一类失败：单看每个用例都「没崩」，只是结论全没了。
///
/// 这里锁两件事：
///   1. 置位后确实生效（否则钩子本身失效，前面的用例是空转）；
///   2. 清零后结论立刻恢复（泄漏会在这里现形）。
test "LC-61: forced_timeout_node 不跨用例泄漏" {
  let h : History = {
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
  let cfg = lc61_cfg()
  // 基线：钩子关闭时必须是 Linearizable
  forced_timeout_node.val = 0
  match check_with(h, register_model(), cfg) {
    Linearizable => ()
    _ => abort("LC-61: 钩子关闭时单操作合法历史不是 Linearizable")
  }
  // 置位：第 1 个节点就超时 ⇒ 必然 Unknown（真的没搜完）
  forced_timeout_node.val = 1
  let hit = check_with(h, register_model(), cfg)
  forced_timeout_node.val = 0
  match hit {
    Unknown(_) => ()
    _ => abort("LC-61: forced_timeout_node=1 没有生效（钩子失效）")
  }
  // 清零后必须恢复 —— 泄漏会在这里被抓到
  match check_with(h, register_model(), cfg) {
    Linearizable => ()
    Unknown(_) =>
      abort("LC-61: forced_timeout_node 泄漏（清零后仍报 Unknown）")
    Violation(_) => abort("LC-61: 清零后合法历史被判成违规")
  }
  // 再跑一遍穷举差分，确认钩子没有污染后续用例
  lc61_reset()
  lc61_enum(
    Register(register_model()),
    "register",
    lc61_register_alpha(),
    lc61_shapes(),
    2,
  )
  lc61_report()
}
