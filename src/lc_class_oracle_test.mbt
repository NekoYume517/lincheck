// ============================================================================
// lc_class_oracle_test.mbt —— 暴力排列 oracle：线性一致性的**定义**级实现
//
// 本仓的既有回归用例大多是「一份手写输入 → 一个断言」。那是**例子**，不是
// **判据**：它只证明「这一份输入上修好了」，不证明「这一族输入上都修好了」。
// 缺陷之所以是缺陷，恰恰因为它在一族输入上成立。
//
// 这个文件提供**独立 oracle**：不含任何 WGL 剪枝、不含缓存、不含候选条件，
// 只是「枚举全部尊重 happens-before 的全序，看有没有一个能让模型接受全部
// 声明结果」。它与 `check` 的实现没有共享代码，因此可以当独立判据用。
//
// 只适用于 n ≤ 8（8! = 40320 个排列）。
// ============================================================================

///|
/// 暴力 oracle：`ops` 是否存在一个合法线性化？
fn lc_oracle_linearizable(ops : Array[Operation], model : AnyModel) -> Bool {
  let n = ops.length()
  if n > 8 {
    abort("lc_oracle: n=\{n} 太大，暴力 oracle 只用于 n <= 8")
  }
  let order : Array[Int32] = []
  let used : Array[Bool] = []
  for _ in 0..<n {
    used.push(false)
  }
  lc_oracle_search(ops, model, model.init(), order, used, 0)
}

///|
/// 递归枚举下一个可线性化的操作。
///
/// 只加**一条**约束：`a.end < b.start` 时不许先选 `b`（happens-before）。
/// 其余顺序全部尝试 —— 这就是线性一致性的定义。
fn lc_oracle_search(
  ops : Array[Operation],
  model : AnyModel,
  state : State,
  order : Array[Int32],
  used : Array[Bool],
  depth : Int32,
) -> Bool {
  let n = ops.length()
  if depth == n {
    return true
  }
  let mut i = 0
  while i < n {
    if !used[i] {
      // 有未用过的 a 严格先于 i 完成 ⇒ i 现在不能选
      let mut blocked = false
      let mut j = 0
      while j < n {
        if !used[j] && j != i && ops[j].end < ops[i].start {
          blocked = true
        }
        j = j + 1
      }
      if !blocked {
        match model.apply(state, ops[i].kind) {
          Some((next, expected)) =>
            if model.accepts(state, ops[i].kind, expected, ops[i].result) {
              used[i] = true
              order.push(i)
              if lc_oracle_search(ops, model, next, order, used, depth + 1) {
                return true
              }
              ignore(order.pop())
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
/// oracle 与 `check` 必须一致（三态口径）。
fn lc_oracle_agrees(
  ops : Array[Operation],
  model : AnyModel,
  label : String,
) -> Unit {
  let cfg : CheckConfig = {
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let brute = lc_oracle_linearizable(ops, model)
  match check({ operations: ops.copy(), }, model, cfg) {
    Linearizable =>
      if !brute {
        abort(
          "\{label}: check 说线性一致，暴力 oracle 说不存在合法全序",
        )
      }
    Violation(_) =>
      if brute {
        abort(
          "\{label}: check 说违规，暴力 oracle 找到了合法全序（漏报）",
        )
      }
    Unknown(reason) =>
      abort("\{label}: 无预算上限却给出 Unknown：\{reason}")
  }
}

///|
/// **交叉判据**：`check` 的判定 == 线性一致性的定义。
///
/// 这条不是某个 LC 的回归，它是**所有 LC 的前提**：一旦 WGL 的候选条件
/// （`op.start <= min_end`，`min_end` 取自**全部**未线性化操作）写错，
/// 其余类级判据都可能以「实现自洽但全错」的方式通过。
///
/// 覆盖：4 模型 × 4 seed × 3 并发度 × 3 种历史（合法 / 注入 / 随机），
/// 每个 n ≤ 8。
test "类: check 的判定与暴力排列 oracle 在全部小历史上一致" {
  let models : Array[AnyModel] = [
    Register(register_model()),
    Counter(counter_model()),
    Set(set_model()),
    Queue(queue_model()),
  ]
  let mut cells = 0
  for m in models {
    for seed in [1, 2, 3, 4] {
      for conc in [0.0, 0.5, 1.0] {
        let good = generate_consistent(m, GenConfig::new(2, 3, seed, conc))
        if good.length() <= 8 {
          lc_oracle_agrees(
            good.operations,
            m,
            "合法 model=\{m.name()} seed=\{seed} conc=\{conc}",
          )
          cells = cells + 1
        }
        let bad = inject_violation(good, m, seed)
        if bad.length() <= 8 {
          lc_oracle_agrees(
            bad.operations,
            m,
            "注入 model=\{m.name()} seed=\{seed} conc=\{conc}",
          )
          cells = cells + 1
        }
        let rnd = generate_random(m, GenConfig::new(2, 3, seed, conc))
        if rnd.length() <= 8 {
          lc_oracle_agrees(
            rnd.operations,
            m,
            "随机 model=\{m.name()} seed=\{seed} conc=\{conc}",
          )
          cells = cells + 1
        }
      }
    }
  }
  assert_true(cells > 50)
}

// ============================================================
// LC-52 类：minimize 的全局最小性 × 小 pool 全部子集
// ============================================================

///|
/// **LC-52 的类级判据**：`minimize` 返回的见证必须是**全局最小**（在满足下界
/// 与可解释性的前提下条数最少），而不只是「从种子出发 ddmin 收敛到的那个」。
///
/// ## 为什么需要独立 oracle
///
/// 原用例锁的是「种子 ddmin 停在 3 条、池里另有一对 2 条见证」这一个具体历史。
/// 而判据是**全局最小性**，它的 oracle 是「枚举全部更小的子集，若存在合格者
/// 则实现错了」—— 与 `minimal_witness` 的实现完全独立。
///
/// 做法：对每个小历史（n ≤ 8），先 `minimize`，把见证条数记作 k；再枚举全部
/// `k-1` 元子集，若任何一个满足「够大 + 仍违规 + 可解释」，就说明返回的不是
/// 全局最小。
///
/// 覆盖：4 模型 × 6 seed × 每个历史的全部 `k-1` 元子集（≤ C(8,2) = 28）。
test "LC-52 类: minimize 的结果必须是全局最小（枚举全部更小的子集）" {
  let cfg : CheckConfig = {
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let models : Array[AnyModel] = [
    Register(register_model()),
    Counter(counter_model()),
    Set(set_model()),
    Queue(queue_model()),
  ]
  let mut checked = 0
  for m in models {
    for seed in [1, 2, 3, 4, 5, 6] {
      let h = inject_violation(
        generate_consistent(m, GenConfig::new(2, 3, seed, 0.6)),
        m,
        seed,
      )
      if h.length() > 8 {
        continue
      }
      if !(check(h, m, cfg) is Violation(_)) {
        continue
      }
      let witness = match minimize_outcome(h, m, cfg) {
        MinViolation(v) => v.ops
        Consistent =>
          abort("LC-52 类: 违规历史被 minimize 判成 Consistent")
        NoWitness => continue
        // Inconclusive 是**正确**结论：池太小/太大时搜索没穷尽，如实说
        // 「未下结论」正是 LC-53 要求的。这里不适用「全局最小性」判据
        // —— 判据只对**给出见证**的那些格成立。
        Inconclusive(_) => continue
      }
      let k = witness.length()
      let smaller = k - 1
      if smaller < MIN_WITNESS {
        checked = checked + 1
        continue
      }
      // oracle：枚举全部 smaller 元子集
      let pool = h.operations
      let n = pool.length()
      let idx : Array[Int32] = []
      let mut i = 0
      while i < smaller {
        idx.push(i)
        i = i + 1
      }
      let mut scanning = true
      while scanning {
        let cand : Array[Operation] = []
        for c in idx {
          cand.push(pool[c])
        }
        if probe_ops(cand, m, cfg) is Violation(_) &&
          explainable(cand, m, cfg, Expl::new()) {
          abort(
            "LC-52 类: minimize 返回 \{k} 条见证，但存在 \{smaller} 条的合格子集（非全局最小）",
          )
        }
        let mut slot = smaller - 1
        let mut advanced = false
        while slot >= 0 && !advanced {
          if idx[slot] < n - smaller + slot {
            idx[slot] = idx[slot] + 1
            let mut rest = slot + 1
            while rest < smaller {
              idx[rest] = idx[rest - 1] + 1
              rest = rest + 1
            }
            advanced = true
          }
          slot = slot - 1
        }
        if !advanced {
          scanning = false
        }
      }
      checked = checked + 1
    }
  }
  assert_true(checked > 0)
}

// ============================================================
// LC-58 类：非法区间 × 全部操作位置 × 全部模型
// ============================================================

///|
/// **LC-58 的类级判据**：任何 `start > end` 的操作出现在历史的**任何位置**、
/// 对**任何模型**，`check` 都必须返回 `Unknown`（而不是 `Violation` /
/// `Linearizable`）。
///
/// ## 为什么是类
///
/// 原用例锁的是 `order_facts` 在非法区间上把操作数成「先于自己」—— 那是**一条
/// 路径**。非法区间的判据是 `validate_intervals`，它必须对：
/// - 每一个操作位置（第一个 / 中间 / 最后一个）；
/// - 每一个模型（四个模型的 `init` / `apply` 都不同，但区间校验在模型之前）；
/// - 每一种非法形状（最小越界 `start = end + 1`、`start` 极大、`end` 极小）
///   都成立。
///
/// 覆盖：4 模型 × 3 位置 × 3 形状 = 36 格。
test "LC-58 类: 任意位置的非法区间对任意模型都必须是 Unknown 而不是 Violation" {
  let cfg : CheckConfig = {
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let models : Array[AnyModel] = [
    Register(register_model()),
    Counter(counter_model()),
    Set(set_model()),
    Queue(queue_model()),
  ]
  let shapes : Array[(Int64, Int64)] = [
    (5L, 4L),
    (9223372036854775807L, 0L),
    (1L, -9223372036854775807L),
  ]
  let mut cells = 0
  for m in models {
    for pos in [0, 1, 2] {
      for shape in shapes {
        let (s, e) = shape
        let ops : Array[Operation] = []
        let mut i = 0
        while i < 3 {
          if i == pos {
            ops.push(Operation::{
              id: 99,
              process: 0,
              kind: Write(1),
              result: Ok,
              start: s,
              end: e,
            })
          }
          ops.push(Operation::{
            id: i,
            process: 0,
            kind: Write(i + 1),
            result: Ok,
            start: i.to_int64() * 3L,
            end: i.to_int64() * 3L + 2L,
          })
          i = i + 1
        }
        match check({ operations: ops, }, m, cfg) {
          Unknown(_) => ()
          Violation(_) =>
            abort(
              "LC-58 类: model=\{m.name()} pos=\{pos} 非法区间 (\{s}, \{e}) 被判成 Violation",
            )
          Linearizable =>
            abort(
              "LC-58 类: model=\{m.name()} pos=\{pos} 非法区间 (\{s}, \{e}) 被判成 Linearizable",
            )
        }
        cells = cells + 1
      }
    }
  }
  assert_eq(cells, 36)
}
