// LC-58：`count_order_facts` 把非法区间（`end < start`）的操作算成了
// **它自己的一条时间约束**。
//
// ## 判据的定义
//
// 「a 先于 b」= `a.end < b.start`，且 a、b 必须是**两个不同位置**的操作。
// 对一条合法操作（`end >= start`），`end < start` 恒假，所以「自己数到自己」
// 不可能发生 —— 这也正是 `count_order_facts` 里的注释所依赖的事实：
//
//     /// `end < start` 的非法区间在 `check` 入口就被拦掉了；这里仍按定义减掉操作
//     /// 自身，免得它把自己算成一条事实（…但这是一条纯函数，不该依赖调用方的保证）。
//
// 注释写了「按定义减掉操作自身」，代码里**没有减**：
//
//     for op in ops { total = total + count_ends_before(ends, op.start).to_int64() }
//
// 于是对 `start=10 / end=5` 这样的操作，`count_ends_before(ends, 10)` 把
// 它自己的 `end=5` 数了进去。
//
// ## 为什么这是真缺陷而不是「非法输入不保证」
//
// `order_facts` 是 **`pub` 纯函数**，它的输入来自任何调用方（不只是
// `render_violation`）。`check` 入口确实会拦非法区间，但纯函数的注释**自己
// 承诺**了「不依赖调用方的保证」。承诺没兑现的直接后果是同一次输出里
// 两个数字自相矛盾：截断摘要先按「去重有序对」扫出 `found`（正确），再用
// `count_order_facts` 报「该子集实际共有 N 条」（多算了一条）—— 读者拿
// 这两个数互相校验会得出「扫描漏了一条」的错误结论。
//
// 独立算数（`count_order_facts` 之外的定义）：把每条非法操作自己那条
// 假事实减掉即可；合法操作不受影响（`end < start` 为假，减 0）。

///|
fn lc58_op(
  id : Int32,
  process : Int32,
  kind : OpKind,
  result : OpResult,
  start : Int64,
  end : Int64,
) -> Operation {
  { id, process, kind, result, start, end, }
}

///|
/// 按**定义**（不同位置 + `a.end < b.start`）独立数一遍，不经过
/// `count_order_facts`。
fn lc58_expected(ops : Array[Operation]) -> Int64 {
  let mut total = 0L
  for i, a in ops {
    for j, b in ops {
      if i != j && a.end < b.start {
        total = total + 1L
      }
    }
  }
  total
}

///|
test "LC-58: 单条非法区间不得把自己数成一条时间约束" {
  let illegal = lc58_op(0, 0, Write(1), Ok, 10L, 5L)
  // 一条操作没有「一对」：真值恒为 0。
  assert_eq(lc58_expected([illegal]), 0L)
  assert_eq(count_order_facts([illegal]), 0L)
}

///|
test "LC-58: 非法区间只保留与其他操作的**真实**先后，不额外多一条" {
  let illegal = lc58_op(0, 0, Write(1), Ok, 10L, 5L)
  let legal = lc58_op(1, 1, Read, Value(1), 100L, 110L)
  let ops = [illegal, legal]
  // 真实事实只有一条：非法那条 end=5 < 合法那条 start=100。
  assert_eq(lc58_expected(ops), 1L)
  assert_eq(count_order_facts(ops), 1L)
}

///|
/// 端到端：`order_facts` 的截断摘要里「该子集实际共有 N 条时间约束」
/// 必须与同一句里按去重有序对扫出来的命中数一致。
///
/// 7 条串行合法操作（`[3k, 3k+2]`）产出 21 条事实（> `fact_limit = 20`，
/// 因此会走截断分支、把 `actual` 打出来）；再加一条非法操作
/// （`start=1000 / end=-1`）后真值是 35 条，多算一条会报成 36。
test "LC-58: order_facts 摘要里的「实际共有」不得多算非法操作自己" {
  let ops : Array[Operation] = []
  let mut k = 0
  while k < 7 {
    let t = (k * 3).to_int64()
    ops.push(lc58_op(k, k, Write(k), Ok, t, t + 2L))
    k = k + 1
  }
  ops.push(lc58_op(7, 7, Read, Value(0), 1000L, -1L))
  let expected = lc58_expected(ops)
  assert_eq(expected, 35L)
  let text = order_facts(ops)
  // 摘要必须写出真值；写 36 就说明它把非法那条操作自己算进去了。
  // （`found = 35 > fact_limit = 20` 走的是「扫描完整、只截断列出」那一支，
  //   措辞是「该子集共 N 条时间约束」。）
  assert_true(text.contains("该子集共 35 条时间约束"))
  assert_true(!text.contains("该子集共 36 条时间约束"))
}
