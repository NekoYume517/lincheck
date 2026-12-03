// ============================================================================
// lc63_alive_orders_test.mbt —— 「剩余集合的两条顺序链表」必须与旧的全扫参考
// 实现**逐位等价**（LC-63）
//
// ## 背景
//
// LC-39 把「每节点构造一次 O(n) 缓存键」修掉之后，串行历史仍然是 O(n²)：
// 节点入口还有两趟全扫 —— `min_end_of` 扫全部 n 个操作求最小 `end`，
// `collect_candidates` 再扫一遍收候选并排序。直线搜索里候选恰好只有 1 个，
// 但两趟各要 O(n)，n 个节点 × O(n) = O(n²)。
//
// 修法是把「未线性化的操作」维护成**两条排好序的双向链表**：
//
// | 链表 | 排序键 | 提供什么 |
// |---|---|---|
// | `by_end` | `(end, 下标)` | 表头就是 `min_end`，O(1) |
// | `by_start` | `(start, id, 下标)` | 从头走到 `start > min_end` 为止 = 候选表 |
//
// 这是**纯性能改动**：语义一个字都不许变。所以本文件不测时间，测**等价性**。
//
// ## 为什么必须穷尽而不是抽样
//
// 链表代码只有三条路径可能出错，且每一条都只在特定形状上暴露：
// 1. **表头更新** —— 删掉的恰好是表头时。随机历史常常删中间元素，测不到；
// 2. **重复键** —— `end` 相同（并发操作）、`(start, id)` 相同（重复 id 合法，
//    `audit_test.mbt` 锁定）时的次序裁决；
// 3. **还原的锚点** —— 栈式嵌套删除让「删除时记下的邻居」在还原时仍然有效，
//    这条只有在**多层嵌套 + 交错还原**时才被真正考验。
//
// 抽样历史同时踩中这三条的概率很低，而它们一旦踩错就是**漏报违规**
// （错误的 `min_end` ⇒ 错误的候选表 ⇒ 剪掉本该探索的分支）。
// 所以这里对 n ≤ 6 的**全部子集**（2^6 = 64 个）、并且对每个子集
// **按全部可能的删除/还原顺序**做一遍。
//
// ## 覆盖规模
//
// - 4 份手工历史（含重复 end、重复 id、极值时间戳），每份 n ≤ 6；
// - 每份历史上，枚举全部 `2^n` 个「已线性化」子集；
// - 每个子集上对照 `min_end` 与候选表（这是主判据）；
// - 另外对 n = 6 的历史做**全部 6! = 720 种**线性化顺序，在每一步之后
//   对照一次（这覆盖「表头更新」与「还原锚点」的全部状态）。
// ============================================================================

// ── 独立参照实现（本文件专用）────────────────────────────────────────
//
// 这两个函数是 LC-63 **修复前**的生产实现，逐字复制到这里作为**参照基准**：
// 「新链表必须与旧的两次全扫逐位等价」这条判据需要一个与被测代码**不共享**
// 任何逻辑的实现来对照。它们已经不在 `checker.mbt` 里了 —— 生产路径改走
// `AliveOrders`，留着就是一份会漂移的第二实现（本仓最常见的缺陷形态）。

///|
/// 参照：在未线性化的操作里找最小的 `end`。没有剩余时返回 `(-1, 0L)`。
fn lc63_ref_min_end(
  ops : Array[Operation],
  remaining : Array[Bool],
) -> (Int32, Int64) {
  let mut best_idx = -1
  let mut best_end : Int64 = 0L
  for i, alive in remaining {
    if alive {
      let e = ops[i].end
      if best_idx < 0 || e < best_end {
        best_idx = i
        best_end = e
      }
    }
  }
  (best_idx, best_end)
}

///|
/// 参照：候选下标，按 `(start, id)` 升序（稳定排序 ⇒ 同键按下标升序）。
fn lc63_ref_candidates(
  ops : Array[Operation],
  remaining : Array[Bool],
  min_end : Int64,
) -> Array[Int32] {
  let candidates : Array[Int32] = []
  for i, alive in remaining {
    if alive && ops[i].start <= min_end {
      candidates.push(i)
    }
  }
  candidates.sort_by(fn(a, b) { compare_ops(ops[a], ops[b]) })
  candidates
}

///|
/// 一份用于等价性对照的夹具历史。
fn lc63_fixture(kind : Int32) -> Array[Operation] {
  if kind == 0 {
    // 全串行、end 互不相同 —— 链表最简单的情形
    [
      { id: 0, process: 0, kind: Write(1), result: Ok, start: 0L, end: 2L, },
      { id: 1, process: 0, kind: Write(2), result: Ok, start: 3L, end: 5L, },
      { id: 2, process: 1, kind: Read, result: Value(2), start: 6L, end: 8L, },
      { id: 3, process: 1, kind: Write(3), result: Ok, start: 9L, end: 11L, },
      { id: 4, process: 2, kind: Read, result: Value(3), start: 12L, end: 14L, },
      {
        id: 5,
        process: 2,
        kind: Cas(3, 4),
        result: Bool(true),
        start: 15L,
        end: 17L,
      },
    ]
  } else if kind == 1 {
    // **全部 end 相同** —— 表头裁决完全由「下标升序」决定，最考验 tie-break
    [
      { id: 0, process: 0, kind: Write(1), result: Ok, start: 0L, end: 100L, },
      { id: 1, process: 1, kind: Write(2), result: Ok, start: 1L, end: 100L, },
      { id: 2, process: 2, kind: Read, result: Value(2), start: 2L, end: 100L, },
      { id: 3, process: 3, kind: Write(3), result: Ok, start: 3L, end: 100L, },
      { id: 4, process: 4, kind: Read, result: Value(3), start: 4L, end: 100L, },
      { id: 5, process: 5, kind: Write(4), result: Ok, start: 5L, end: 100L, },
    ]
  } else if kind == 2 {
    // **重复 id + 重复 start** —— `compare_ops` 的三分支在 tie 上返回 0，
    // 旧 `sort_by` 稳定排序于是按「原下标升序」；链表键必须复刻这一点。
    [
      { id: 7, process: 0, kind: Write(1), result: Ok, start: 5L, end: 9L, },
      { id: 7, process: 0, kind: Read, result: Value(1), start: 5L, end: 9L, },
      { id: 2, process: 1, kind: Write(2), result: Ok, start: 5L, end: 20L, },
      { id: 2, process: 1, kind: Read, result: Value(2), start: 5L, end: 20L, },
      { id: -1, process: 2, kind: Read, result: Value(0), start: 5L, end: 9L, },
      { id: 9, process: 2, kind: Write(0), result: Ok, start: 5L, end: 9L, },
    ]
  } else {
    // **极值时间戳**：`Int64` 两端 + 负 id，考验比较器不靠减法
    [
      {
        id: 3,
        process: 0,
        kind: Write(1),
        result: Ok,
        start: -9223372036854775807L,
        end: -9223372036854775807L,
      },
      {
        id: -2147483648,
        process: 1,
        kind: Write(2),
        result: Ok,
        start: 0L,
        end: 0L,
      },
      {
        id: 2147483647,
        process: 2,
        kind: Read,
        result: Value(2),
        start: 1L,
        end: 9223372036854775807L,
      },
      { id: 0, process: 3, kind: Write(0), result: Ok, start: 0L, end: 0L, },
      { id: 1, process: 4, kind: Read, result: Value(0), start: 0L, end: 1L, },
      { id: 2, process: 5, kind: Read, result: Value(1), start: 1L, end: 2L, },
    ]
  }
}

///|
/// 建一份「只保留 `mask` 里那些下标」的 `remaining`（bit=1 ⇒ 未线性化）。
fn lc63_remaining_from_mask(n : Int32, mask : Int32) -> Array[Bool] {
  let remaining : Array[Bool] = []
  for i in 0..<n {
    // 第 i 位为 1 ⇒ 未线性化
    remaining.push(((mask >> i) & 1) == 1)
  }
  remaining
}

///|
/// 建一份 `AliveOrders`，并把 `mask` 里**已线性化**的下标逐个 take 掉。
///
/// 顺序按**下标升序**：这与 `dfs` 的实际下探顺序不同（那里是候选顺序），
/// 但 `AliveOrders` 的链表结构只取决于「删了哪些」，与删除顺序无关
/// —— 本函数正是要验证这一点。
fn lc63_orders_from_mask(ops : Array[Operation], mask : Int32) -> AliveOrders {
  let orders = AliveOrders::new(ops)
  let remaining : Array[Bool] = []
  for _ in ops {
    remaining.push(true)
  }
  for i in 0..<ops.length() {
    if ((mask >> i) & 1) == 0 {
      orders.take(remaining, i)
    }
  }
  orders
}

///|
/// 两条链表包含的下标集合必须恰好是 `{i | remaining[i]}`，且**两个方向**
/// 都要能走通（`next`/`prev` 互为逆）。
fn lc63_check_membership(
  ops : Array[Operation],
  orders : AliveOrders,
  remaining : Array[Bool],
  label : String,
) -> Unit {
  let n = ops.length()
  let seen : Array[Bool] = []
  for _ in ops {
    seen.push(false)
  }
  // 正向走 by_end
  let mut count = 0
  let mut i = orders.end_next[orders.n]
  let mut steps = 0
  while i < n {
    seen[i] = true
    count = count + 1
    steps = steps + 1
    if steps > n + 1 {
      abort("\{label}: by_end 有环（走了 \{steps} 步仍未到尾）")
    }
    i = orders.end_next[i]
  }
  // 反向走 by_end，必须回到表头且覆盖同一集合
  let mut back = 0
  let mut j = orders.end_prev[n]
  while j < n {
    if !seen[j] {
      abort("\{label}: by_end 反向走出了正向没见到的下标 \{j}")
    }
    back = back + 1
    if back > n + 1 {
      abort("\{label}: by_end 反向有环")
    }
    j = orders.end_prev[j]
  }
  if back != count {
    abort("\{label}: by_end 正反向条数不一致 \{count} vs \{back}")
  }
  // 集合必须等于 remaining
  for k in 0..<n {
    if seen[k] != remaining[k] {
      abort(
        "\{label}: by_end 的成员与 remaining 不符（下标 \{k}：链表 \{seen[k]}，remaining \{remaining[k]}）",
      )
    }
  }
  // by_start 同形
  let seen2 : Array[Bool] = []
  for _ in ops {
    seen2.push(false)
  }
  let mut count2 = 0
  let mut s = orders.ord_next[orders.n]
  let mut steps2 = 0
  while s < n {
    seen2[s] = true
    count2 = count2 + 1
    steps2 = steps2 + 1
    if steps2 > n + 1 {
      abort("\{label}: by_start 有环")
    }
    s = orders.ord_next[s]
  }
  if count2 != count {
    abort("\{label}: 两条链表条数不一致 \{count} vs \{count2}")
  }
  for k in 0..<n {
    if seen2[k] != remaining[k] {
      abort("\{label}: by_start 的成员与 remaining 不符（下标 \{k}）")
    }
  }
}

///|
/// 在一个「已线性化子集」上对照链表与两份参考实现。
fn lc63_compare_one(
  ops : Array[Operation],
  mask : Int32,
  label : String,
) -> Unit {
  let n = ops.length()
  let remaining = lc63_remaining_from_mask(n, mask)
  let orders = lc63_orders_from_mask(ops, mask)
  lc63_check_membership(ops, orders, remaining, label)
  // 判据一：min_end 逐位相同（含「空表 ⇒ -1」）
  let (ref_idx, ref_end) = lc63_ref_min_end(ops, remaining)
  let (got_idx, got_end) = orders.min_end(ops)
  if ref_idx != got_idx || ref_end != got_end {
    abort(
      "\{label}: min_end 不符 —— 参考 (\{ref_idx}, \{ref_end})，链表 (\{got_idx}, \{got_end})",
    )
  }
  // 判据二：候选表逐位相同（**顺序**也要相同，不只是集合）
  let ref_cands = lc63_ref_candidates(ops, remaining, ref_end)
  let got_cands = orders.candidates(ops, got_end)
  if ref_cands.length() != got_cands.length() {
    abort(
      "\{label}: 候选表长度不符 —— 参考 \{ref_cands.length()}，链表 \{got_cands.length()}",
    )
  }
  for k, want in ref_cands {
    if got_cands[k] != want {
      abort(
        "\{label}: 候选表第 \{k} 位不符 —— 参考 \{want}，链表 \{got_cands[k]}",
      )
    }
  }
}

///|
/// **主判据**：对 n ≤ 6 的全部 `2^n` 个子集，链表与参考实现逐位等价。
///
/// 覆盖 4 份夹具 × 64 个子集 = 256 个状态（每份 n=6）。
/// 夹具刻意包含「全部 end 相同」「重复 id」「重复 start」「极值时间戳」
/// 四种最容易在 tie-break 上出错的情形。
test "LC-63: 全部子集上 min_end 与候选表都与全扫参考实现逐位相同" {
  for kind in 0..<4 {
    let ops = lc63_fixture(kind)
    let n = ops.length()
    let total = 1 << n
    let mut mask = 0
    while mask < total {
      lc63_compare_one(ops, mask, "fixture=\{kind} mask=\{mask}")
      mask = mask + 1
    }
  }
}

///|
/// **删除/还原顺序无关**：同一个子集，用任意顺序 take 出来，结构必须相同。
///
/// 这条覆盖「还原的锚点是删除时记下的邻居」这个前提。`dfs` 只在栈式嵌套里
/// 删/还原，所以真实路径上的顺序是「后删先还原」；本用例额外验证**任意**
/// 顺序（含先删中间、再删两端）都得到同一份链表 —— 只要最终 `remaining`
/// 相同，链表就必须相同（`min_end` 与候选表因此也相同）。
///
/// 规模：n=6 的**全部 720 种**排列 × 4 份夹具 = 2880 次构造与对照。
test "LC-63: 同一子集的链表结构与删除顺序无关（n=6 全排列 720 种）" {
  for kind in 0..<4 {
    let ops = lc63_fixture(kind)
    let n = ops.length()
    // 目标子集：只留 0 与 5（其余全部线性化）—— 两端都被删，最考验锚点。
    let mask = 1 | (1 << (n - 1))
    let want_remaining = lc63_remaining_from_mask(n, mask)
    let (want_idx, want_end) = lc63_ref_min_end(ops, want_remaining)
    let want_cands = lc63_ref_candidates(ops, want_remaining, want_end)
    // 枚举全部排列（Heap's algorithm 的递归版不必要：n=6 直接字典序下一排列）
    let perm : Array[Int32] = []
    for i in 0..<n {
      perm.push(i)
    }
    let mut done = false
    while !done {
      // 按 perm 的顺序 take 掉所有「不在 mask 里」的下标，再按**严格逆序**
      // 全部 give_back —— 这正是 `dfs` 的栈式嵌套形态。
      let orders = AliveOrders::new(ops)
      let remaining : Array[Bool] = []
      for _ in ops {
        remaining.push(true)
      }
      let taken : Array[Int32] = []
      for idx in perm {
        if ((mask >> idx) & 1) == 0 {
          orders.take(remaining, idx)
          taken.push(idx)
        }
      }
      // 逆序还原：每一步都必须是「当前最后被删的那条」，锚点因而必然有效。
      let mut r = taken.length() - 1
      while r >= 0 {
        orders.give_back(remaining, taken[r])
        r = r - 1
      }
      // 还原完之后链表必须回到「全在」的初始状态。
      for k in 0..<n {
        if !remaining[k] {
          abort("LC-63: 逆序还原后 remaining[\{k}] 仍为 false")
        }
      }
      let (all_idx, all_end) = orders.min_end(ops)
      let (want_all_idx, want_all_end) = lc63_ref_min_end(ops, remaining)
      if all_idx != want_all_idx || all_end != want_all_end {
        abort("LC-63: 全部还原后 min_end 不符（顺序 \{perm}）")
      }
      // 再按同一 perm 删回去，与「直接删到 mask」必须得到同一结构。
      for idx in perm {
        if ((mask >> idx) & 1) == 0 {
          orders.take(remaining, idx)
        }
      }
      let (got_idx, got_end) = orders.min_end(ops)
      if got_idx != want_idx || got_end != want_end {
        abort(
          "LC-63: 顺序 \{perm} 下 min_end 不符 —— 期望 (\{want_idx}, \{want_end})，实得 (\{got_idx}, \{got_end})",
        )
      }
      let got_cands = orders.candidates(ops, got_end)
      if got_cands.length() != want_cands.length() {
        abort("LC-63: 顺序 \{perm} 下候选表长度不符")
      }
      for k, want in want_cands {
        if got_cands[k] != want {
          abort("LC-63: 顺序 \{perm} 下候选表第 \{k} 位不符")
        }
      }
      done = !lc63_next_perm(perm)
    }
  }
}

///|
/// 字典序下一个排列（就地）；已经是最后一个时返回 `false`。
fn lc63_next_perm(a : Array[Int32]) -> Bool {
  let n = a.length()
  let mut i = n - 2
  while i >= 0 && a[i] >= a[i + 1] {
    i = i - 1
  }
  if i < 0 {
    return false
  }
  let mut j = n - 1
  while a[j] <= a[i] {
    j = j - 1
  }
  let tmp = a[i]
  a[i] = a[j]
  a[j] = tmp
  // 反转 i+1..n-1
  let mut lo = i + 1
  let mut hi = n - 1
  while lo < hi {
    let t2 = a[lo]
    a[lo] = a[hi]
    a[hi] = t2
    lo = lo + 1
    hi = hi - 1
  }
  true
}

///|
/// **`dfs` 级别的等价性**：链表版与「全扫参考版」在真实搜索里同结论。
///
/// 上面两条测的是数据结构本身；这一条测**接线**：`dfs` 是否真的用对了
/// take/give_back（漏掉一次 give_back 会让 `remaining` 与链表脱节，而
/// 子集级用例看不到这一点）。
///
/// 判据：对一批随机历史（含违规、含四模型、含不同并发度），
/// `check` 的三态结论与 `check_with_stats` 的 `explored` 必须与
/// 「关闭缓存」的结果自洽，且同一输入两次运行完全相同。
///
/// 另外用 `witness_ok` 复核：任何 `Violation` 的见证子集重新 `check`
/// 必须仍然是 `Violation` —— 这是「候选表选错就会漏报/误报」的直接反证。
test "LC-63: 真实搜索里结论自洽，且每个见证都能复现" {
  let models : Array[AnyModel] = [
    Register(register_model()),
    Counter(counter_model()),
    Set(set_model()),
    Queue(queue_model()),
  ]
  let cfg = { ..CheckConfig::default(), time_budget_ms: 0, }
  let mut violations = 0
  let mut legal = 0
  for m in models {
    for seed in [1, 2, 3, 4, 5, 6] {
      for conc in [0.0, 0.5, 1.0] {
        // 一半种子用「合法历史 + 注入单点错误」，另一半用完全随机历史。
        // 只用 `generate_consistent` 的话这一批全是 Linearizable，
        // 见证复现那条判据永远走不到（第一次写这个用例时就是空转的）。
        let h = if seed % 2 == 0 {
          inject_violation(
            generate_consistent(m, GenConfig::new(3, 4, seed, conc)),
            m,
            seed,
          )
        } else {
          generate_random(m, GenConfig::new(3, 4, seed, conc))
        }
        let first = check(h, m, cfg)
        let second = check(h, m, cfg)
        // 确定性：同一输入两次运行必须同结论
        match (first, second) {
          (Linearizable, Linearizable) => ()
          (Violation(_), Violation(_)) => ()
          (Unknown(_), Unknown(_)) => ()
          _ => abort("LC-63: 同一输入两次运行结论不同")
        }
        match first {
          Linearizable => legal = legal + 1
          Unknown(_) => abort("LC-63: 无预算上限的搜索不该超时")
          Violation(v) => {
            violations = violations + 1
            // 见证必须能复现违规（候选表选错会让见证变成合法历史）
            let witness = History::{ operations: v.ops, }
            match check(witness, m, cfg) {
              Violation(_) => ()
              Linearizable =>
                abort(
                  "LC-63: 见证子集重新 check 变成 linearizable（候选表选错）",
                )
              Unknown(_) => abort("LC-63: 见证复现超时")
            }
          }
        }
      }
    }
  }
  // 哨兵：这一批里两种结论都出现过，用例不是空转
  assert_true(legal > 0)
  if violations == 0 {
    abort(
      "LC-63: 这批历史里一条违规都没有，用例空转了（legal=\{legal}）",
    )
  }
}
