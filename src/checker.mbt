/// # 线性一致性检查器（checker.mbt）
///
/// 实现 **Wing-Gong-Lowe** 搜索算法 + **Lowe 2017** 的状态缓存。
///
/// ## 要解决的问题
///
/// 给定一段并发历史（每个操作有 `start`/`end` 区间，以及它声明的返回值），
/// 判断是否存在一个**全序**，使得：
///
/// 1. 全序尊重所有 happens-before 关系（`a.end < b.start` ⇒ a 排在 b 之前）
/// 2. 按全序逐个把操作应用到模型上时，模型给出的期望结果与历史记录完全一致
///
/// 暴力枚举 n! 种排列不可行，回溯搜索配上剪枝才是可行做法。
///
/// ## 候选条件（WGL 的核心剪枝）
///
/// 设 `remaining` 为所有尚未线性化的操作，`min_end = min(op.end for op in remaining)`。
///
/// > 操作 `op` 可以被**下一个**线性化，当且仅当 `op.start <= min_end`。
///
/// **为什么**：设 `q` 是 `end` 最小的那个操作。若 `op.start > q.end`，
/// 则 `q.end < op.start`，即 `q` happens-before `op`，`q` 必须排在 `op` 前面；
/// 而 `q` 尚未线性化，所以 `op` 不可能插到最前面。
/// 反之若 `op.start <= min_end`，则没有任何未线性化操作确定在 `op` 之前完成，
/// 把 `op` 提到最前不会违反任何 happens-before 约束。
///
/// 注意 `min_end` 取自**全部**未线性化操作，而不是候选自己的 end——这是最容易写错的一点。
///
/// ## 确定性
///
/// 候选按 `(start, id)` 升序尝试。排序保证同一输入永远产生同一搜索树，
/// 从而同一份历史两次运行得到完全相同的结论与解释（bug 可复现）。
///
/// ## Lowe 状态缓存
///
/// 搜索树中同一个 `(当前状态, 剩余操作集合)` 会被不同路径反复到达。
/// 一旦某次探索证明它**确定失败**，就记下来，下次直接返回。
/// 无缓存时复杂度是阶乘级；有缓存后上百个操作的真实历史通常毫秒级完成。
///
/// 键必须**精确编码** `(状态, 剩余集合)`，不能只用哈希值——哈希碰撞会让
/// 搜索错误地相信某个子问题已失败，直接导致漏报违规。这里把状态拼成
/// `[1,2]` 形式的字符串、把剩余集合拼成 `"1011"` 位串，二者拼接作为键。
///
/// 只缓存"确定失败"：成功会立即沿调用栈返回 `true`，无需缓存。
///
/// ## 未知是合法结论
///
/// 超出时间预算时返回 `Unknown`，既不挂死也不猜。生产历史可能几十万操作，
/// 硬撑只会让工具不可用。

///|
/// 检查结果。
#derive(Debug)
pub(all) enum CheckOutcome {
  /// 线性一致：存在合法全序
  Linearizable
  /// 发现反例
  Violation(Violation)
  /// 证据不完整、区间非法或超时，结论未知
  Unknown(String)
}

///|
/// 反例描述。
#derive(Debug)
pub(all) struct Violation {
  /// 反例涉及的操作子集（按 id 升序）。
  ///
  /// 这里是"最长一致前缀 + 卡住的那个操作"，是判断所需的最小证据；
  /// 真正的 delta-debugging 最小化由 `minimize.mbt` 在其之上继续做。
  ops : Array[Operation]
  /// 搜索过程中最后一致的前缀长度
  depth : Int32
  /// 人类可读的解释
  explanation : String
}

///|
/// 检查配置。
#derive(Debug)
pub(all) struct CheckConfig {
  /// 时间预算（毫秒）。`<= 0` 表示不设上限。超时返回 `Unknown`。
  time_budget_ms : Int32
  /// 缓存条目上限。`<= 0` 表示完全关闭缓存（用于验证缓存不改变语义）。
  max_states : Int32
  /// 是否把历史里的 `Nil` 结果视为"可以是任意值"（宽松模式）。
  /// 默认 false：含未知响应的历史返回 Unknown，不进入搜索。
  /// true 是显式的乐观结果假设，不实现 pending 操作的可选完成语义。
  allow_unknown_results : Bool
}

///|
/// 默认配置：5 秒预算、20 万条缓存、严格匹配结果。
pub fn CheckConfig::default() -> CheckConfig {
  { time_budget_ms: 5000, max_states: 200_000, allow_unknown_results: false, }
}

///|
/// 违规解释里「最长一致前缀」最多逐条列多少个操作。
///
/// **为什么需要这个上界**（LC-37）：前缀长度就是搜索的最长一致前缀 `depth`，
/// 而它可以等于历史操作数。逐条打印会让 `explanation` 的字节数与输入规模线性
/// 增长 —— 实测 80/160/320 条操作分别产出 6820/14009/… 字节，正是 2 倍关系。
/// 这一段同时经两个出口到达用户：`check` 的文本输出、`check --json` 的
/// `explanation` 字段，两个都会被撑爆。
///
/// 取值与 `WITNESS_LIST_MAX_LINES`（见证清单 200 行）同量级但更小：前缀清单是
/// 「搜索过程叙述」，读者关心的是**从哪一步开始走不通**；具体每一步的字段由
/// `check --json` 的 `witness` 数组承载，那里不受本上界约束。
pub const EXPL_PREFIX_MAX_LINES : Int32 = 64

// ============================================================
// 搜索上下文
// ============================================================
//
// 这个结构体刻意**不带泛型参数**：MoonBit 的结构体不支持 `struct S[M : Model]` 这种
// 带 trait 约束的声明。泛型只出现在函数上（`fn[M : Model] dfs(...)`），
// 模型实例作为普通参数传递。这样既享受编译期单态化，又不必为上下文发明泛型包装。

///|
/// 搜索状态（内部实现细节，不出现在任何公开签名里，故 `priv`）
priv struct SearchState {
  /// 缓存：`状态编码|剩余位串` → true 表示该子问题已确定失败
  cache : Map[String, Bool]
  // ── 剩余集合的两条「顺序链表」（LC-63）────────────────────────────────
  //
  // 见 `AliveOrders` 的文档：候选表与 `min_end` 必须从 O(操作数) 全扫
  // 降成 O(1)，否则节点数 × 每节点全扫 = O(n²)。
  alive : AliveOrders
  /// 访问的搜索节点数（每次 dfs 进入记 1）
  mut explored : Int32
  /// 缓存命中次数
  mut cache_hits : Int32
  /// 超时截止时刻（毫秒时间戳）；`no_deadline` 为 true 时忽略
  deadline : UInt64
  /// 是否不设时间上限
  no_deadline : Bool
  /// 是否已超时（一旦置位整个搜索作废）
  mut timed_out : Bool
  /// 缓存是否已满（满了就不再写入，搜索继续）
  mut cache_full : Bool
  /// 是否已经记录过任何进度（用于允许深度 0 的首次记录）
  mut recorded : Bool
  /// 已记录的最长一致前缀深度
  mut best_depth : Int32
  /// 该前缀的操作下标（按线性化顺序）
  mut best_prefix : Array[Int32]
  /// 该前缀结束时的模型状态
  mut best_state : State
  /// 在前缀末尾"能通过候选条件但结果不匹配"的操作下标；-1 表示没有
  mut best_fail : Int32
  /// 该操作被模型期望的结果（用于解释文本）
  mut best_fail_expected : OpResult
}

// ============================================================
// 小工具
// ============================================================

///|
/// 结果匹配规则。
///
/// 严格模式要求 `OpResult` 完全相等；宽松模式额外允许历史记录为 `Nil`
/// （结果未知）的操作匹配任意期望值——模拟"这次采样没拿到返回值"。
fn[M : Model] result_matches(
  model : M,
  state : State,
  kind : OpKind,
  expected : OpResult,
  actual : OpResult,
  allow_unknown : Bool,
) -> Bool {
  if actual is Nil {
    allow_unknown
  } else {
    model.accepts(state, kind, expected, actual)
  }
}

///|
/// 缓存键：状态编码 + 剩余操作位串。
///
/// 位串 `"1011"` 表示下标 0/2/3 已线性化、下标 1 尚未。
/// 两个分量都是**精确编码**，不依赖哈希，因此不存在碰撞导致的错误命中。
fn cache_key(state : State, remaining : Array[Bool]) -> String {
  cache_key_calls.val = cache_key_calls.val + 1
  let sb = StringBuilder()
  sb.write_string(state_to_string(state))
  sb.write_string("|")
  let bits = bits_full(remaining)
  sb.write_string(bits)
  sb.to_string()
}

///|
/// 缓存键的构造次数。**只为审计测试的存在**（LC-39）：`cache_key` 是
/// O(操作数) 的函数，节点入口若无条件调用它，总开销就是 O(n²)。这个计数器
/// 让「调用次数不随 n 平方增长」成为一条可断言的、零噪声的判据；
/// 生产路径上它只是一个自增，不改变任何语义。
let cache_key_calls : Ref[Int32] = { val: 0, }

///|
/// 命中折叠深度的**全局上界**（LC-44 引理的可观测口）。
///
/// 每次折行时累积 `top - closest_hit` 的最大值。按 LC-44 的引理，「缓存键在
/// 祖先链上互不相同」⇒ 任何命中都只能折到节点自己 ⇒ 该上界恒为 0。
/// 一旦有人引入"祖先与后代共享同一 `remaining`"的搜索形态，这里会先变大，
/// 折叠的语义假设就要重新论证。
///
/// 与 `cache_key_calls` 同样：生产路径上只是两次整数比较，不改变语义。
let max_fold_depth_val : Ref[Int32] = { val: 0, }

///|
/// 读当前观测到的最大折叠深度（测试用）。
pub fn max_fold_depth() -> Int32 {
  max_fold_depth_val.val
}

///|
/// 清零折叠深度上界（测试用）。
pub fn max_fold_depth_reset() -> Unit {
  max_fold_depth_val.val = 0
}

///|
/// 位串的**紧凑展开**编码（LC-39）。
///
/// ## 为什么要换编码
///
/// 旧实现把整条位串原样拼进缓存键（每位 1 个字符，长度恒为 `操作数`）。
/// `dfs` 的节点入口又无条件调用它，于是「n 个节点 × 每键 n 字符」= **O(n²)**。
/// 一份严格串行的历史只有唯一合法全序、候选表恒为 1，本该是线性时间：
///
///     N       每操作搜索成本
///     2000    26.3 µs
///     4000    73.3 µs
///     8000   135.0 µs
///     16000  335.0 µs
///     32000  732.6 µs      ← 随 n 线性上升 = 总开销 O(n²)
///
/// 而 `cache_key` 的字符产出量在 n=1000 与 n=4000 之间差了 **15 倍**
/// （平方量级是 16 倍），是这条曲线的直接来源。
///
/// ## 新编码为什么仍然**单射**（LC-36 的判据不能破）
///
/// 编码 = `"#<未线性化条数>."` + 只含 `0`/`1` 的位串。分隔符 `.` 不可能是
/// `0`/`1`，所以「条数 + 位串」两段可以无歧义切分，而位串本身是定长精确
/// 编码。于是：
///
/// - 任意两条不同的 `remaining`，只要长度或内容不同，产出就不同；
/// - 与 `state_to_string` 之间还有 `|` 分隔（`|` 不在 `[0-9]` 里也不会是
///   位串的一部分）。
///
/// 编码长度**仍与操作数同阶**（必须如此：不同的剩余集合有 2^n 种，键必须能
/// 区分它们）。真正的 O(n²) 修复在节点入口：**只在缓存真的要用这个键时才
/// 算它**（见 `dfs` 里的 `key` 惰性化）。这里先把「重复拼同一份位串」的
/// 分配收成一次，并让键可以只按「剩余条数 + 位串」比较。
fn bits_full(remaining : Array[Bool]) -> String {
  let sb = StringBuilder()
  let mut count = 0
  for r in remaining {
    if !r {
      count = count + 1
    }
  }
  sb.write_char('#')
  sb.write_string(count.to_string())
  sb.write_char('.')
  for r in remaining {
    if r {
      sb.write_char('1')
    } else {
      sb.write_char('0')
    }
  }
  sb.to_string()
}

// ============================================================
// 剩余集合的两条顺序链表（LC-63）
// ============================================================
//
// ## 现象
//
// LC-39 把「每节点构造一次 O(n) 缓存键」修掉之后，**串行**历史（唯一合法全序、
// 候选表恒为 1）仍然是 O(n²)：
//
//     N       每操作搜索成本
//      2000     6.0 µs
//      4000     9.5 µs
//      8000    19.8 µs
//     16000    36.8 µs
//     32000   127.5 µs      ← 每操作成本随 n 线性上升 = 总开销 O(n²)
//
// 直线搜索树上没有分支、没有缓存命中，节点数恰好是 n+1，每一步只 `apply` 一次。
// 剩下唯一的超线性来源就是**节点入口的两趟全扫**：
//
// - `min_end_of(ops, remaining)` 扫全部 n 个操作求最小 `end`；
// - `collect_candidates(ops, remaining, min_end)` 再扫一遍，把 `start <= min_end`
//   的**全部**下标收进数组再排序。
//
// 直线搜索里候选恰好只有 1 个，但这两趟各要 O(n)：n 个节点 × O(n) = O(n²)。
//
// ## 修法
//
// 维护**两条按不同键排好序的链表**，它们始终恰好包含「未线性化」的操作：
//
// | 链表 | 排序键 | 提供什么 |
// |---|---|---|
// | `by_end` | `(end, 下标)` | 表头就是 `min_end`，O(1) |
// | `by_start` | `(start, id, 下标)` | 从头走到 `start > min_end` 为止，恰好就是候选表 |
//
// 两个操作都是 O(1)：删/还原只要改相邻指针（`prev`/`next` 数组，哨兵 = n）。
// 于是单节点成本从 O(n) 降到 O(候选数)，串行历史（候选恒为 1）变成 O(1)，
// 总开销 O(n)。
//
// ## 为什么「还原」能用陈旧的 `prev`/`next`
//
// 删/还原是**严格嵌套**的：`dfs` 只在「下探」时删一个操作，只在「弹出该帧」
// 时还原它，而帧是栈。所以还原 x 的那一刻，x 之后被删的所有节点都已经还原完，
// x 的 `prev[x]` / `next[x]`（删除时记下的锚点）必然仍在链表里。这是「栈式
// 嵌套删除 + 双向链表」的标准用法，不是巧合。
//
// ## 为什么 `by_start` 的走法**等价**于旧实现
//
// 旧实现的候选顺序是 `candidates.sort_by(compare_ops)`，即 `(start, id)` 升序；
// MoonBit 的 `sort_by` 稳定，所以 `(start, id)` 相同的条目保持**下标升序**。
// `by_start` 的键取 `(start, id, 下标)` —— 它是旧顺序的严格细化，逐位相同。
//
// 旧实现**只收 `start <= min_end`** 的候选。`by_start` 里这些操作恰好是一个
// **前缀**（按 `start` 升序），所以走到第一个 `start > min_end` 就可以停 ——
// 这不是剪枝，是「后面全都不满足」。
//
// 不变量（由 `lc63_alive_orders_test.mbt` 穷尽锁定）：
// 1. 两条链表包含的下标集合恒等于 `{i | remaining[i]}`；
// 2. `by_end` 的表头就是旧 `min_end_of` 的返回值；
// 3. 按 `by_start` 走出的候选表与旧 `collect_candidates` 逐位相同。

///|
priv struct AliveOrders {
  n : Int32
  /// `by_end` 的 `next` / `prev`（下标数组，哨兵 = `n`）
  end_next : Array[Int32]
  end_prev : Array[Int32]
  /// `by_start` 的 `next` / `prev`
  ord_next : Array[Int32]
  ord_prev : Array[Int32]
}

///|
/// 建两条链表。`ops` 的顺序不影响结果：两个键都带下标做最终裁决。
fn AliveOrders::new(ops : Array[Operation]) -> AliveOrders {
  let n = ops.length()
  let end_next : Array[Int32] = []
  let end_prev : Array[Int32] = []
  let ord_next : Array[Int32] = []
  let ord_prev : Array[Int32] = []
  for _ in 0..<(n + 1) {
    end_next.push(n)
    end_prev.push(n)
    ord_next.push(n)
    ord_prev.push(n)
  }
  let idx_by_end : Array[Int32] = []
  let idx_by_start : Array[Int32] = []
  for i in 0..<n {
    idx_by_end.push(i)
    idx_by_start.push(i)
  }
  idx_by_end.sort_by(fn(a, b) {
    let ea = ops[a].end
    let eb = ops[b].end
    if ea < eb {
      -1
    } else if ea > eb {
      1
    } else if a < b {
      -1
    } else if a > b {
      1
    } else {
      0
    }
  })
  idx_by_start.sort_by(fn(a, b) {
    let c = compare_ops(ops[a], ops[b])
    if c != 0 {
      c
    } else if a < b {
      -1
    } else if a > b {
      1
    } else {
      0
    }
  })
  let mut prev = n
  for i in idx_by_end {
    end_prev[i] = prev
    end_next[prev] = i
    prev = i
  }
  end_next[prev] = n
  end_prev[n] = prev
  prev = n
  for i in idx_by_start {
    ord_prev[i] = prev
    ord_next[prev] = i
    prev = i
  }
  ord_next[prev] = n
  ord_prev[n] = prev
  { n, end_next, end_prev, ord_next, ord_prev, }
}

///|
/// 最小 `end`：空表返回 `(-1, 0L)`，否则是表头那条的 `end`。
fn AliveOrders::min_end(
  self : AliveOrders,
  ops : Array[Operation],
) -> (Int32, Int64) {
  // 表头 = 哨兵的后继。**不要缓存它**：删除/还原可以从任意位置发生，
  // 缓存下来的「当前表头」在乱序还原时会变成陈旧值（见类型文档）。
  let head = self.end_next[self.n]
  if head >= self.n {
    (-1, 0L)
  } else {
    (head, ops[head].end)
  }
}

///|
/// 候选下标，**按 `(start, id)` 升序**，只含 `start <= min_end` 的未线性化操作。
fn AliveOrders::candidates(
  self : AliveOrders,
  ops : Array[Operation],
  min_end : Int64,
) -> Array[Int32] {
  let out : Array[Int32] = []
  let mut i = self.ord_next[self.n]
  while i < self.n && ops[i].start <= min_end {
    out.push(i)
    i = self.ord_next[i]
  }
  out
}

///|
/// 把 `idx` 从两条链表里摘掉（= 线性化它），并清 `remaining[idx]`。
fn AliveOrders::take(
  self : AliveOrders,
  remaining : Array[Bool],
  idx : Int32,
) -> Unit {
  remaining[idx] = false
  let ep = self.end_prev[idx]
  let en = self.end_next[idx]
  self.end_next[ep] = en
  self.end_prev[en] = ep
  let op = self.ord_prev[idx]
  let on = self.ord_next[idx]
  self.ord_next[op] = on
  self.ord_prev[on] = op
}

///|
/// 把 `idx` 放回两条链表（= 回溯撤销线性化），并置 `remaining[idx]`。
fn AliveOrders::give_back(
  self : AliveOrders,
  remaining : Array[Bool],
  idx : Int32,
) -> Unit {
  remaining[idx] = true
  let ep = self.end_prev[idx]
  let en = self.end_next[idx]
  self.end_next[ep] = idx
  self.end_prev[en] = idx
  let op = self.ord_prev[idx]
  let on = self.ord_next[idx]
  self.ord_next[op] = idx
  self.ord_prev[on] = idx
}

///|
/// 密集轮询的上界：前这么多个搜索节点**每个**都看一次时钟。
const DENSE_POLL_NODES : Int32 = 64

///|
/// 中档轮询的上界：`DENSE_POLL_NODES` 之后到这么多个节点之间每 `MID_POLL_STRIDE` 个看一次。
const MID_POLL_NODES : Int32 = 1024

///|
/// 中档轮询的间隔。
const MID_POLL_STRIDE : Int32 = 16

///|
/// 稀疏轮询的间隔：与旧实现同档，`explored % 256 == 0`。
const COARSE_POLL_STRIDE : Int32 = 256

///|
/// 第 `explored` 个节点这一轮要不要看时钟。
///
/// **三档**，全部是 256 的倍数的**超集**，所以稀疏档的检查点一个都没丢
/// （`explored = 256, 512, 768 …` 一定被保留）：
///
/// | 区间 | 间隔 | 为什么要这么密 |
/// |---|---|---|
/// | `1..64` | 每 1 个 | 小预算唯一的救火档 |
/// | `65..1024` | 每 16 个 | 中等预算，把超出压到 15 个节点以内 |
/// | `>1024` | 每 256 个 | 沿用旧口径，大搜索的 `now()` 调用次数与旧实现完全相同 |
///
/// 为什么不是「全部每 1 个」：单个节点在小历史上只有 **1.8 µs**（实测
/// 13 个全并发操作、135181 个节点、208 ms），而 `@env.now()` 实测
/// **0.12 µs**——逐节点看时钟会给这类搜索加 6.6%。前两档的总代价是
/// `63 + 60 = 123` 次时钟读取 ≈ **15 µs 绝对值**，且**与历史规模无关**，
/// 因此在 208 ms 那个最坏用例上是 0.007%，在大历史上远低于噪声。
///
/// 为什么不只保留「前 64 个节点」一档：实测 24000 操作历史单节点约
/// 0.53 ms，64 个节点只覆盖到 34 ms 的预算；`--budget-ms 50/200` 仍会
/// 停在旧口径的第 256/512 个节点。中档把 1024 个节点（≈ 540 ms）以内的
/// 预算全部压到 15 个节点以内，而它在 `explored > 1024` 之后完全不生效，
/// 所以「大搜索的检查点集合」与旧实现**逐个相同**。
///
/// 两个模数都直接写 `const`（`% 16` / `% 256`），不先算出 stride 再取模：
/// 后者是**运行期除数**，wasm 上要真做整数除法，实测会让 135181 节点的
/// 廉价节点搜索慢 3–4%（`% 256` 是掩码，一条指令）。这是这条热路径上
/// 唯一值得在意的成本。
fn poll_due(explored : Int32) -> Bool {
  if explored <= DENSE_POLL_NODES {
    true
  } else if explored <= MID_POLL_NODES {
    explored % MID_POLL_STRIDE == 0
  } else {
    explored % COARSE_POLL_STRIDE == 0
  }
}

///|
/// 测试用的**强制超时节点**：第 N 个搜索节点**确定地**看到「截止已到」。
/// `0` = 关闭（生产路径恒为 0）。
///
/// 为什么需要它（LC-59）：`poll_deadline` 的唯一判据是 `@env.now() >= deadline`，
/// 而「超时恰好落在**完成节点**上」这个状态在真实时钟下不可控 —— 要稳定复现
/// 只能靠「造一份刚好跑 1 ms 的历史」，那等于把机器速度写进断言（LC-13 的
/// 教训：`explored <= 64` 在更快的机器上必红）。
///
/// 这个钩子把「第几个节点超时」变成**纯输入**：与时钟、与机器快慢都无关，
/// 于是「完成节点上的超时」可以逐节点精确构造（单操作历史的节点 2 就是
/// `depth == total`）。生产路径上它只是一次整数比较，不改变任何语义 ——
/// 与 `cache_key_calls` / `max_fold_depth_val` 同口径。
///
/// 白盒用例直接写 `forced_timeout_node.val = n`（同包可见），因此这里不需要
/// 一个只被测试调用的 `pub fn` —— 那种函数在非测试构建里会报
/// `unused_value`，而把它 `pub` 出去等于给已发布的库加一个「让检查超时」的
/// 入口，收益远小于代价。
let forced_timeout_node : Ref[Int32] = { val: 0, }

///|
/// 超时轮询：按 `poll_due` 的三档粒度看时钟。
///
/// ## 缺陷形态（2026-11-12 第七节遗留第 1 条 / 本轮 L-1）
///
/// 旧实现只有一档 `explored % 256 == 0`，于是**任何**预算的第一次截止检查
/// 都发生在第 256 个节点。实测 24000 操作历史：`--budget-ms 1` 的搜索段
/// 耗 133 ms（预算的 133 倍）、`--budget-ms 10` 耗 161 ms、`--budget-ms 50`
/// 耗 192 ms —— 三个不同预算在可观测输出上完全一样（都是
/// `已探索 256 个搜索节点`），「按你给的预算跑」这条承诺在小预算下不成立。
///
/// 密集档把地板压到**一个节点**：预算为 1 ms 时第 2 个节点就能看到时钟
/// 已经过期。这是理论下限——一个节点内部的 `apply`/候选排序/缓存键不可
/// 中断，所以「超出不超过一个节点的耗时」已经是这条路径能做到的最好结果。
fn poll_deadline(ctx : SearchState) -> Unit {
  // 测试钩子（见 `forced_timeout_node`）：把「第几个节点超时」变成纯输入。
  // 生产路径上 `forced_timeout_node.val == 0`，这里只多一次整数比较。
  let forced = forced_timeout_node.val
  if forced > 0 && ctx.explored >= forced {
    ctx.timed_out = true
  }
  if !ctx.no_deadline && !ctx.timed_out && poll_due(ctx.explored) {
    if @env.now() >= ctx.deadline {
      ctx.timed_out = true
    }
  }
}

///|
/// 原子地记录"最深一致前缀 + 该处的失败点"。
///
/// **必须原子**：前缀和失败点来自同一条搜索路径，分开记录会让解释文本
/// 出现"前缀来自分支 A、失败原因来自分支 B"的错配。
///
/// 只在严格更深时覆盖（首次记录除外），因此记录下来的永远是搜索到的最深处。
fn record_progress(
  ctx : SearchState,
  depth : Int32,
  prefix : Array[Int32],
  state : State,
  fail_idx : Int32,
  fail_expected : OpResult,
) -> Unit {
  if !ctx.recorded || depth > ctx.best_depth {
    ctx.recorded = true
    ctx.best_depth = depth
    ctx.best_prefix = prefix.copy()
    ctx.best_state = state.copy()
    ctx.best_fail = fail_idx
    ctx.best_fail_expected = fail_expected
  }
}

// ============================================================
// 核心回溯搜索
// ============================================================

///|
/// `dfs` 的显式栈帧。
///
/// 递归版里这些量活在被调用者自己的栈帧上；改成迭代后必须显式持有，否则
/// 语义会漂：`tried` 对应递归版的循环变量 `i`，`first_*` 对应两个证据槽，
/// `key` 对应节点入口算出的缓存键（回溯时还要用它写缓存，所以必须存下来）。
priv struct DfsFrame {
  depth : Int32
  /// 由哪个操作下标下探到本帧；根帧为 -1。回溯时用它恢复 `remaining`。
  via : Int32
  /// 候选表。空数组 = 候选尚未计算（本帧还没做节点入口工作）。
  candidates : Array[Int32]
  /// 下一个待尝试的候选下标。
  tried : Int32
  node_state : State
  key : String
  first_value_fail : Int32
  first_value_fail_expected : OpResult
  first_illegal : Int32
  /// 节点入口工作（记账/超时/终止/缓存/候选）是否已完成。
  expanded : Bool
}

///|
/// 深度优先搜索一个合法线性化顺序（**显式栈迭代实现**）。
///
/// 参数：
/// - `remaining[i] == true` 表示 `ops[i]` 还没被线性化
/// - `state`：已线性化的操作依次应用到模型后的状态
/// - `depth`：已线性化的操作个数
/// - `path`：已线性化的操作下标（按线性化顺序）
///
/// 返回 `true` = 找到合法全序；`false` = 确定失败**或**超时（由 `ctx.timed_out` 区分）。
///
/// ## 为什么必须是迭代而不是递归
///
/// 递归深度 = 已线性化操作数。**合法历史必须走到 `depth == total`**，
/// 所以递归深度等于历史操作总数。每个递归帧还携带 `State`（数组拷贝）
/// 与候选表，原生栈（默认 1MB）在约 2500 个操作处打穿，进程以
/// `STATUS_STACK_OVERFLOW`(`0xC00000FD`) 死掉 —— 那既不是 `Unknown` 也不是
/// 任何五个已声明退出码，属于契约外的第六态。
///
/// 实测（2026-11-04，register/counter/set/queue 四个模型全部）：
/// 1000 操作正常，2500 操作必崩；`--budget-ms 100` 侥幸存活只因先超时返回，
/// 默认 5000ms 直接崩 —— 即"默认配置下大历史永远拿不到结论"。
///
/// 迭代版把每帧放在堆上，栈深度与历史规模无关，因此大历史能走到超时、
/// 如实返回 `Unknown`，或干脆给出结论。
///
/// ## 与递归版逐点对齐
///
/// - 节点入口一次：`explored += 1`、每 256 节点轮询时钟、`depth == total`
///   终止、缓存命中即失败、算候选
/// - 候选顺序：`collect_candidates` 已按 `(start, id)` 升序，逐个尝试
/// - 失败证据：`first_value_fail`（模型期望≠历史，带期望值）优先于
///   `first_illegal`（模型拒绝该转换）；两者都只记首个
/// - 全部候选失败才 `record_progress` + 写缓存（顺序不变）
/// - 成功即 `return true`：深层已记录过最长前缀，上层 `record_progress`
///   在 `depth > best_depth` 判定下本来就是 no-op，跳过等价
fn[M : Model] dfs(
  ctx : SearchState,
  model : M,
  ops : Array[Operation],
  remaining : Array[Bool],
  state : State,
  depth : Int32,
  path : Array[Int32],
  config : CheckConfig,
) -> Bool {
  let total = ops.length()
  let stack : Array[DfsFrame] = [
    {
      depth,
      via: -1,
      candidates: [],
      tried: 0,
      node_state: state.copy(),
      key: "",
      first_value_fail: -1,
      first_value_fail_expected: Nil,
      first_illegal: -1,
      expanded: false,
    },
  ]
  while stack.length() > 0 {
    let top = stack.length() - 1
    let frame = stack[top]

    // ---- 0. 节点入口：记账 + 终止 + 超时 + 缓存 + 候选 ----
    if not(frame.expanded) {
      ctx.explored = ctx.explored + 1
      // **终止检查必须在预算检查之前**（LC-59）。旧顺序是「看预算 → 超时就
      // `return false` → 再看是否走完」，于是截止时刻恰好落在 `depth == total`
      // 那个节点上时，函数在**已经能给出结论**的情况下返回失败，`check_with`
      // 再按 `timed_out` 把结论改写成 `Unknown`。
      //
      // 这不是「超时了所以不知道」：合法全序已经找到，答案不在预算里。危害是
      // **结论随机器速度抖动** —— 同一份历史，快机器给 `Linearizable`、慢一点
      // 给 `Unknown`。产品的判定不该由机器快慢决定，所以「已经证明」优先于
      // 「预算到点」。
      if frame.depth == total {
        // 找到合法全序。深层已记录最长前缀，上层记录是 no-op，可直接返回。
        record_progress(ctx, frame.depth, path, frame.node_state, -1, Nil)
        return true
      }
      poll_deadline(ctx)
      if ctx.timed_out {
        return false
      }
      // **缓存键惰性化**（LC-39）：旧实现在每个节点入口无条件构造键
      //（长度 O(操作数)），而键只在两处真的被用到——查缓存、以及「全部候选
      // 失败后写缓存」。直线搜索（唯一合法全序、候选恒为 1）永远走不到
      // 「全部候选失败」，于是**每一次键构造都被立即丢弃**，纯属白做，
      // 而节点数就是 n，两者相乘即是 O(n²) 的来源。
      //
      // 现在只在 `cache` 非空（说明这台机器上曾经写过失败记录，命中才有可能
      // 发生）时才算键：一次命中省下的子树远多于一次键的构造；缓存为空时
      // 跳过键构造与整张表的探测，语义完全不变（空表不可能命中）。
      let mut key = ""
      if ctx.cache.length() > 0 {
        key = cache_key(frame.node_state, remaining)
        match ctx.cache.get(key) {
          Some(_) => {
            ctx.cache_hits = ctx.cache_hits + 1
            // 命中即失败：不记录进度、不写缓存。
            //
            // `(状态, 剩余集合)` 相同就是同一个子问题，缓存里记着"已判死"，
            // 于是**从最近那个已判死的祖先到栈顶的这一整条链**都无解。旧实现
            // 只弹掉命中节点自己，父节点于是再查一次缓存、再命中、再弹一层：
            // 理顺下来是 O(命中次数 × 深度) —— 实测 n=10 的缓存密集历史
            // 命中 3628799 次、访问 9864101 个节点，命中省下的不是整棵子树，
            // 只是自己那一个节点（LC-42 其二）。
            //
            // 但不能就地 `return false`：命中的节点往往自己**还没试完候选**，
            // 把它一并算成"整棵子树失败"就会漏掉兄弟分支（第一版正是这么写，
            // `lc41` 的 seed=15 立刻从 Linearizable 变成 Violation）。正确做法
            // 是把归纳结论折回**最近一个「已展开且键在缓存里」的祖先**，弹掉
            // 那条链；它的兄弟是上层节点的候选，不在链上。
            //
            // 命中仍发生在「记账 → 超时 → 终止检查」之后，时间预算照旧能截住
            // 缓存密集阶段（`audit_cache_budget_test.mbt` 的两条实测继续管用）。
            let mut closest_hit = -1
            let mut scan = top
            while scan >= 0 {
              let f = stack[scan]
              if f.expanded && f.key.length() > 0 && ctx.cache.contains(f.key) {
                closest_hit = scan
                break
              }
              if !f.expanded {
                break
              }
              scan = scan - 1
            }
            if closest_hit < 0 {
              closest_hit = top
            }
            if top - closest_hit > max_fold_depth_val.val {
              max_fold_depth_val.val = top - closest_hit
            }
            while stack.length() > closest_hit {
              let f = stack.pop().unwrap()
              if f.via >= 0 {
                ctx.alive.give_back(remaining, f.via)
                ignore(path.pop())
              }
            }
            continue
          }
          None => ()
        }
      }
      let (min_idx, min_end) = ctx.alive.min_end(ops)
      if min_idx < 0 {
        // 防御性分支：depth < total 时必有剩余，正常不会走到
        stack.pop() |> ignore
        if frame.via >= 0 {
          ctx.alive.give_back(remaining, frame.via)
          ignore(path.pop())
        }
        continue
      }
      let cands = ctx.alive.candidates(ops, min_end)
      stack[top] = {
        depth: frame.depth,
        via: frame.via,
        candidates: cands,
        tried: 0,
        node_state: frame.node_state,
        key,
        first_value_fail: -1,
        first_value_fail_expected: Nil,
        first_illegal: -1,
        expanded: true,
      }
      continue
    }

    // ---- 4. 按确定顺序逐个尝试候选 ----
    if frame.tried >= frame.candidates.length() {
      // ---- 5. 全部候选失败：记录进度（值失败优先）+ 写缓存 + 回溯 ----
      if frame.first_value_fail >= 0 {
        record_progress(
          ctx,
          frame.depth,
          path,
          frame.node_state,
          frame.first_value_fail,
          frame.first_value_fail_expected,
        )
      } else {
        record_progress(
          ctx,
          frame.depth,
          path,
          frame.node_state,
          frame.first_illegal,
          Nil,
        )
      }
      // **`max_states <= 0` = 完全关闭缓存**（LC-42a）。契约措辞是「`<= 0` 完全关闭
      // （用于验证缓存不改变语义）」，本早退让代码与这句话在实现层一致。
      //
      // ⚠️ **这条改动不可观测，勿当作行为修复引用**（第二十一轮实测）：`max_states
      // <= 0` 与 `max_states == 1` 在可观测输出上**无法区分** ——
      // `n ∈ {3,4,5}` × `ms ∈ {0,1,200000}` 的缓存密集历史，新旧两种写法
      // `cache_size` / `cache_hits` / 键构造次数 / 判定四项**逐字节相同**：
      //
      //   旧写法  `if !ctx.cache_full {`              →  ms=0: size=0 hits=0
      //   新写法  `if !ctx.cache_full && ms > 0 {`    →  ms=0: size=0 hits=0
      //
      // 原因：`max_states = 0` 时旧写法 `cache.length() < 0` 也是恒假，走 `else`
      // 置 `cache_full = true`；但 `cache` 长度始终为 0，于是查询侧（只看表是否
      // 非空）一次键都不构造 —— 「零命中、零条目、零键构造」本来就成立。
      // 真正让「上限 1」看起来关掉的不是 `0 < 0`，而是 `1 < 1`：上限 1 时第一条
      // 写不进、立即 `cache_full`，size 恒 0（见 `lc43_cache_off_property_test.mbt`
      // 的判据二）。上一轮曾把这条记成 P2 行为缺陷，评级已在报告里更正为
      // P4（口径澄清，无可观测差异）。
      //
      // 保留早退的理由只有一条：多一次整数比较换取"关闭 ⇒ 不进写缓存分支"的
      // 结构性直白，代价为零。
      if !ctx.cache_full && config.max_states > 0 {
        if ctx.cache.length() < config.max_states {
          // 键可能是惰性化后留下的空串（入口时缓存为空、且从未写过失败记录），
          // 这时才第一次需要它——在这里补算，语义与旧实现逐个节点算键等价：
          // 该节点确实探索完毕且确定失败，键描述的正是当下的 (状态, 剩余集合)。
          let write_key = if frame.key.length() > 0 {
            frame.key
          } else {
            cache_key(frame.node_state, remaining)
          }
          ctx.cache[write_key] = true
        } else {
          ctx.cache_full = true
        }
      }
      stack.pop() |> ignore
      if frame.via >= 0 {
        ctx.alive.give_back(remaining, frame.via)
        ignore(path.pop())
      }
      continue
    }

    let idx = frame.candidates[frame.tried]
    let op = ops[idx]
    let mut next_fvf = frame.first_value_fail
    let mut next_fvf_expected = frame.first_value_fail_expected
    let mut next_fil = frame.first_illegal
    let mut descend : State? = None
    match model.apply(frame.node_state, op.kind) {
      Some((next_state, expected)) =>
        if result_matches(
            model,
            frame.node_state,
            op.kind,
            expected,
            op.result,
            config.allow_unknown_results,
          ) {
          // 这一步合法 → 深入一层
          descend = Some(next_state)
        } else if next_fvf < 0 {
          // 状态可执行，但模型期望的返回值与历史不符 → 剪枝并留证据
          next_fvf = idx
          next_fvf_expected = expected
        }
      None =>
        // 模型说此状态下该操作物理不可能 → 剪枝并留证据
        if next_fil < 0 {
          next_fil = idx
        }
    }
    stack[top] = {
      depth: frame.depth,
      via: frame.via,
      candidates: frame.candidates,
      tried: frame.tried + 1,
      node_state: frame.node_state,
      key: frame.key,
      first_value_fail: next_fvf,
      first_value_fail_expected: next_fvf_expected,
      first_illegal: next_fil,
      expanded: true,
    }
    match descend {
      Some(next_state) => {
        ctx.alive.take(remaining, idx)
        path.push(idx)
        stack.push({
          depth: frame.depth + 1,
          via: idx,
          candidates: [],
          tried: 0,
          node_state: next_state.copy(),
          key: "",
          first_value_fail: -1,
          first_value_fail_expected: Nil,
          first_illegal: -1,
          expanded: false,
        })
      }
      None => ()
    }
  }
  false
}

// ============================================================
// 反例解释文本
// ============================================================

///|
/// 生成人类可读的违规解释。
///
/// 四段结构：
/// 1. 一句话结论（最长一致前缀多长）
/// 2. 已线性化的部分（按线性化顺序，说明这一段为什么能解释得通）
/// 3. 卡住的地方：哪个操作无法解释、模型期望什么、历史记录了什么
/// 4. happens-before 证据：谁在它之前就完成了，因而不可能排在它后面
fn build_explanation(
  ops : Array[Operation],
  depth : Int32,
  prefix : Array[Int32],
  state : State,
  fail_idx : Int32,
  fail_expected : OpResult,
  model_name : String,
  explored : Int32,
) -> String {
  let sb = StringBuilder()
  sb.write_string("非线性一致（模型 ")
  sb.write_string(model_name)
  sb.write_string("）：最多可线性化 ")
  sb.write_string(depth.to_string())
  sb.write_string(" / ")
  sb.write_string(ops.length().to_string())
  sb.write_string(" 个操作，之后无路可走。\n")

  if prefix.length() > 0 {
    sb.write_string(
      "\n最长一致前缀（可以按这个顺序解释）：\n",
    )
    // **必须有上界**（LC-37）：`prefix` 的长度就是 `depth`，而 `depth` 可以等于
    // 历史操作数 —— 逐条打印会让解释文本随输入规模线性增长。实测
    // 80/160/320 条操作的解释分别是 6820/14009/… 字节，正是 2 倍的关系。
    //
    // 与 `render_witness_ops` / `order_facts` 同一个口径：固定行数上界 + 如实
    // 记账。**JSON 出口也有自己的上界**（`WITNESS_MAX_ENTRIES`，LC-37 续修）：
    // 这里曾经写过「完整数据由 `check --json` 的 witness 数组承载，那里不受此限」，
    // 而实测 `check --json` 的 witness 条数严格等于历史操作数、输出随输入线性
    // 增长 —— 那句话等于用一行注释把「输出随输入线性增长」合法化了。现在两个
    // 出口各自有界，读者要以 `witness_total` 判断自己看到的是不是全部。
    let shown = if prefix.length() > EXPL_PREFIX_MAX_LINES {
      EXPL_PREFIX_MAX_LINES
    } else {
      prefix.length()
    }
    let mut k = 0
    while k < shown {
      let step = k
      let idx = prefix[k]
      sb.write_string("  ")
      sb.write_string((step + 1).to_string())
      sb.write_string(". ")
      sb.write_string(format_op(ops[idx]))
      sb.write_string("\n")
      k = k + 1
    }
    if prefix.length() > shown {
      sb.write_string(
        "  …（已截断：最长一致前缀共 \{prefix.length()} 个操作，只列出前 \{shown} 个；其余 \{prefix.length() - shown} 个见 `lincheck check --json` 的 witness 数组，该数组自身以 `witness_total` 标明真实条数、可能同样只给前 \{WITNESS_MAX_ENTRIES} 条）\n",
      )
    }
    sb.write_string("  此后模型状态 = ")
    sb.write_string(state_to_string(state))
    sb.write_string("\n")
  }

  if fail_idx >= 0 {
    let bad = ops[fail_idx]
    sb.write_string("\n无法解释的操作：\n  ")
    sb.write_string(format_op(bad))
    sb.write_string("\n")
    if fail_expected is Nil {
      // fail_expected == Nil：模型在此状态下拒绝执行该操作（返回 None）
      // —— 转换物理不可能，而不是返回值不匹配。
      sb.write_string(
        "  模型在该状态下拒绝执行此操作：该转换在语义上不可能（例如单调计数器的回退、对空队列的出队）。\n",
      )
    } else {
      sb.write_string("  模型在该状态下期望 ")
      sb.write_string(format_op_result(fail_expected))
      sb.write_string("，而历史记录为 ")
      sb.write_string(format_op_result(bad.result))
      sb.write_string("。\n")
    }

    let before : Array[Operation] = []
    for op in ops {
      // 按对象相等排除 bad 自身，而不是按 id：id 只是报告用标签，不保证
      // 唯一（audit_test 已锁定重复 id 合法）。按 id 过滤会把另一个
      // 同 id、但真正 happens-before 的操作从证据里误删。
      if op != bad && happens_before(op, bad) {
        before.push(op)
      }
    }
    if before.length() > 0 {
      sb.write_string(
        "\n被迫先于它完成的操作（end < start，二者不并发）：\n",
      )
      // 与上面的前缀清单同口径（LC-37）：`before` 是「整份历史里 happens-before
      // 该失败操作的全部操作」，规模上界就是历史操作数。逐条打印同样会让解释
      // 文本随输入线性增长。这里独立给上界并如实记账。
      let before_shown = if before.length() > EXPL_PREFIX_MAX_LINES {
        EXPL_PREFIX_MAX_LINES
      } else {
        before.length()
      }
      let mut b = 0
      while b < before_shown {
        sb.write_string("  ")
        sb.write_string(format_op(before[b]))
        sb.write_string("\n")
        b = b + 1
      }
      if before.length() > before_shown {
        sb.write_string(
          "  …（已截断：被迫先于它完成的操作共 \{before.length()} 个，只列出前 \{before_shown} 个；其余 \{before.length() - before_shown} 个见 `lincheck check --json` 的 witness 数组，该数组自身以 `witness_total` 标明真实条数、可能同样只给前 \{WITNESS_MAX_ENTRIES} 条）\n",
        )
      }
    }
  } else {
    sb.write_string(
      "\n该前缀之后没有任何操作能同时满足候选条件与模型语义。\n",
    )
  }

  // LC-2：depth 0 的单操作见证 = 历史数据自相矛盾，不是并发竞态。
  //
  // 搜索在 depth 0 就卡住意味着：**没有任何操作**能相对初始状态合法执行，
  // 而 witness 里那条操作正是被初始状态否掉的那一条。此时把结论说成
  // 「并发违规」会把人引向错误方向——没有并发交错能解释它，要查的是
  // 历史/初值本身（例如初值 0 上记录了 CAS 返回 true 的采样）。
  //
  // 只在「depth == 0 且前缀为空且确实记录了失败点」时加这段：
  // 有前缀的见证走的是正常竞态路径，不需要这种提示。
  if depth == 0 && prefix.length() == 0 && fail_idx >= 0 {
    sb.write_string(
      "\n判定：这是数据不一致，不是并发竞态。\n  搜索在 depth 0 就卡住——上面这条操作相对初始状态就不可能成立，\n  没有任何并发交错能解释它。请先检查历史的初值假设或采样结果本身，\n  而不是去查数据结构里的竞态。\n",
    )
  }

  sb.write_string("\n搜索节点数：")
  sb.write_string(explored.to_string())
  sb.write_string("\n")
  sb.to_string()
}

// ============================================================
// 内部公共流程
// ============================================================

///|
/// 构造搜索上下文。
fn make_search_state(
  ops : Array[Operation],
  model_init : State,
  config : CheckConfig,
) -> SearchState {
  let no_deadline = config.time_budget_ms <= 0
  let deadline = if no_deadline {
    0UL
  } else {
    @env.now() + config.time_budget_ms.to_uint64()
  }
  {
    cache: Map([]),
    alive: AliveOrders::new(ops),
    explored: 0,
    cache_hits: 0,
    deadline,
    no_deadline,
    timed_out: false,
    cache_full: false,
    recorded: false,
    best_depth: 0,
    best_prefix: [],
    best_state: model_init,
    best_fail: -1,
    best_fail_expected: Nil,
  }
}

///|
/// 检查区间合法性；非法时返回错误描述。
fn validate_intervals(ops : Array[Operation]) -> String? {
  for op in ops {
    if op.start > op.end {
      return Some(
        "操作 " +
        op.id.to_string() +
        " 的时间区间非法：start=" +
        op.start.to_string() +
        " > end=" +
        op.end.to_string(),
      )
    }
  }
  None
}

///|
/// 两个检查入口共用证据预检，避免将缺失响应误判成模型不匹配。
fn validate_check_input(
  ops : Array[Operation],
  config : CheckConfig,
) -> String? {
  match validate_intervals(ops) {
    Some(reason) => return Some(reason)
    None => ()
  }
  if !config.allow_unknown_results {
    let mut unknown_count = 0
    for op in ops {
      if op.result is Nil {
        unknown_count = unknown_count + 1
      }
    }
    if unknown_count > 0 {
      return Some(
        "历史包含 \{unknown_count} 个未知结果（Nil），响应证据不完整，无法判定线性一致性；allow_unknown_results=true 可显式假设这些响应匹配模型，但不代表完整的 pending 操作语义。",
      )
    }
  }
  None
}

///|
/// 从搜索上下文组装 `Violation`。
fn build_violation(
  ctx : SearchState,
  ops : Array[Operation],
  model_name : String,
) -> Violation {
  // 相关操作 = 最长一致前缀 + 卡住的那个。
  //
  // **按 ops 下标收集，不按 id 去重**：项目自身测试（audit_test.mbt）已
  // 锁定「重复 id 合法」，而同一 id 完全可以属于两条不同内容的操作
  // （例如 dup-id 反例里的 `W=2` 与 `R->1` 都是 id=1）。旧的「按 id 去重 +
  // 再按 id 反查挑操作」会让重复 id 只保留首个匹配项，见证里丢掉真正
  // 卡住的那条操作 —— 挑出来的子集线性一致，`shrink` 因此判定
  // 「种子本身不违规」而 abort，minimize 在 CLI 上表现为运行时崩溃。
  let subset : Array[Operation] = []
  for idx in ctx.best_prefix {
    subset.push(ops[idx])
  }
  if ctx.best_fail >= 0 {
    subset.push(ops[ctx.best_fail])
  }

  // 按 **id 升序** 组装（API.md 承诺 witness 按 id 升序）。旧实现按文件
  // 行序遍历 ops，行序被打乱的历史会输出 2,0,1 这样的乱序见证，而
  // minimize 走 sort_ops_by_id 是升序 —— 两条路径输出不一致。
  //
  // MoonBit 的 Array::sort_by 是稳定排序，所以同 id 的条目保持
  // best_prefix 里的原始相对顺序，输出可复现。
  //
  // 比较器用 compare_ops_by_id（显式三分支），不用 `a.id - b.id`：
  // id 允许完整 Int32 范围，减法在极值处回绕会破坏升序。
  subset.sort_by(compare_ops_by_id)

  // 兜底：连一步都没走通（例如第一个操作就不合法）时报告全部操作，
  // 否则上游拿不到任何证据。
  let final_ops = if subset.length() == 0 { ops.copy() } else { subset }

  Violation::{
    ops: final_ops,
    depth: ctx.best_depth,
    explanation: build_explanation(
      ops,
      ctx.best_depth,
      ctx.best_prefix,
      ctx.best_state,
      ctx.best_fail,
      ctx.best_fail_expected,
      model_name,
      ctx.explored,
    ),
  }
}

///|
/// 违规的**可编程分类**（CLI `--json` 的 `reason` 字段用同一口径）。
///
/// - `"data-inconsistency"`：见证只有一条操作、且搜索在 depth 0 就卡住——
///   这条操作相对**初始状态**就不可能成立（例如初值 0 上记录了
///   `Cas(1->2) -> Bool(true)`）。这是历史数据自相矛盾，不是并发竞态：
///   没有任何交错能解释它，该去查历史/初值，而不是查数据结构的竞态。
/// - `"concurrency-race"`：其余情况——需要并发交错才能解释的反例。
///
/// 退出码不因此改变：两种都是「历史确实非线性一致」（`1`），只是**同一结论
/// 的两种性质**。这不借用 `4`（读不到/解析不了）或 `3`（无法判定）——
/// 那两个表示「没有结论」，而这里结论是有的（见 `docs/exit-codes.md`）。
pub fn violation_reason(v : Violation) -> String {
  if v.depth == 0 && v.ops.length() == 1 {
    "data-inconsistency"
  } else {
    "concurrency-race"
  }
}

// ============================================================
// 对外入口
// ============================================================

///|
/// 检查一段历史是否线性一致（泛型版，编译期单态化）。
///
/// - `Linearizable`：存在合法全序
/// - `Violation(v)`：不存在，`v` 带最长一致前缀与解释
/// - `Unknown(reason)`：时间预算耗尽或输入区间非法
pub fn[M : Model] check_with(
  history : History,
  model : M,
  config : CheckConfig,
) -> CheckOutcome {
  let ops = history.operations

  // 空历史平凡线性一致
  if ops.length() == 0 {
    return Linearizable
  }

  // 区间必须合理（start <= end），否则语义无从谈起
  match validate_check_input(ops, config) {
    Some(reason) => return Unknown(reason)
    None => ()
  }

  let ctx = make_search_state(ops, model.init(), config)
  let remaining : Array[Bool] = []
  for _ in ops {
    remaining.push(true)
  }
  let path : Array[Int32] = []
  let ok = dfs(ctx, model, ops, remaining, model.init(), 0, path, config)

  // **已找到的证明优先于预算**（LC-59）。
  //
  // 今天 `dfs` 的节点入口顺序保证 `ok == true ⇒ ctx.timed_out == false`
  //（完成节点在预算检查**之前**就返回了），所以这一支是**防御性**的：它把
  //「证明优先」这条不变量落在**决策处**，而不是依赖 `dfs` 的内部顺序 ——
  // 顺序一旦被人改回去，这里仍然不会把已证明的结论降级成 `Unknown`。
  // 反过来 `ok == false && timed_out == false` 才是「确定失败」，仍走 `Violation`。
  if ok {
    return Linearizable
  }
  if ctx.timed_out {
    return Unknown(
      "超过时间预算 " +
      config.time_budget_ms.to_string() +
      "ms（已探索 " +
      ctx.explored.to_string() +
      " 个搜索节点）",
    )
  }
  Violation(build_violation(ctx, ops, model.name()))
}

///|
/// 用 `AnyModel` 做运行期分发的检查入口（CLI 用这个）。
///
/// 内部拆包后走泛型版本，避免为每种模型重写一遍搜索。
pub fn check(
  history : History,
  model : AnyModel,
  config : CheckConfig,
) -> CheckOutcome {
  match model {
    Register(m) => check_with(history, m, config)
    Counter(m) => check_with(history, m, config)
    Set(m) => check_with(history, m, config)
    Queue(m) => check_with(history, m, config)
  }
}

///|
/// `check` 的同义入口（契约里出现过两种命名，都保留）。
pub fn check_any(
  history : History,
  model : AnyModel,
  config : CheckConfig,
) -> CheckOutcome {
  check(history, model, config)
}

///|
/// 用默认配置检查。
pub fn check_default(history : History, model : AnyModel) -> CheckOutcome {
  check(history, model, CheckConfig::default())
}

// ============================================================
// 诊断：搜索统计
// ============================================================

///|
/// 搜索统计，用于回答"访问了多少状态"、验证缓存是否真的省了工作。
#derive(Debug)
pub(all) struct CheckStats {
  /// 访问的搜索节点数
  explored : Int32
  /// 缓存命中次数
  cache_hits : Int32
  /// 缓存最终条目数
  cache_size : Int32
  /// 是否超时
  timed_out : Bool
}

///|
/// 跑一次检查并同时返回统计信息。
///
/// 判定逻辑与 `check_with` 完全共用同一套 `dfs`，只是多带计数。
pub fn[M : Model] check_with_stats(
  history : History,
  model : M,
  config : CheckConfig,
) -> (CheckOutcome, CheckStats) {
  let ops = history.operations
  let empty_stats = CheckStats::{
    explored: 0,
    cache_hits: 0,
    cache_size: 0,
    timed_out: false,
  }
  if ops.length() == 0 {
    return (Linearizable, empty_stats)
  }
  match validate_check_input(ops, config) {
    Some(reason) => return (Unknown(reason), empty_stats)
    None => ()
  }

  let ctx = make_search_state(ops, model.init(), config)
  let remaining : Array[Bool] = []
  for _ in ops {
    remaining.push(true)
  }
  let path : Array[Int32] = []
  let ok = dfs(ctx, model, ops, remaining, model.init(), 0, path, config)

  let stats = CheckStats::{
    explored: ctx.explored,
    cache_hits: ctx.cache_hits,
    cache_size: ctx.cache.length(),
    timed_out: ctx.timed_out,
  }

  if ok {
    // 与 `check_with` 同序（LC-59），理由见那处注释：今天是防御性顺序。
    // `stats.timed_out` 不因结论好看而被改写 —— 它报的是「截止时刻到过没有」，
    // 与「有没有结论」是两件事。
    return (Linearizable, stats)
  }
  if ctx.timed_out {
    // 与 check_with 的文案保持一致（LC-A5，2026-11-10 审计）：两个入口
    // 对同一现象应给出同样的可诊断信息，节点数是调预算的依据。
    return (
      Unknown(
        "超过时间预算 " +
        config.time_budget_ms.to_string() +
        "ms（已探索 " +
        ctx.explored.to_string() +
        " 个搜索节点）",
      ),
      stats,
    )
  }
  (Violation(build_violation(ctx, ops, model.name())), stats)
}
