// ============================================================================
// LC-52 —— minimize 的独立 oracle（Python 暴力枚举小规模 pool）
//
// **本文件由脚本生成，不要手改。**
// 生成脚本（仓库外）：
//   D:\code\moonbit\audit\2026-11-29-round35\lincheck-oracle\oracle.py
// 复现（两步，第二步不能省：门禁含 `moon fmt --check`）：
//   python D:\code\moonbit\audit\2026-11-29-round35\lincheck-oracle\oracle.py
//   cd D:\code\moonbit\lincheck && moon fmt
//
// ## 语义怎么钉的
//
// oracle 用独立实现（枚举排列 + WGL 候选条件 + 状态缓存）重算：
//   witness_ok(S) <=> |S| >= MIN_WITNESS
//                   且 check(S) 违规
//                   且 explainable(S)（每个「单看违规」的 op 都有同伴使二元组线性一致）
// 对 pool <= 6 的用例**枚举全部子集**，因此「最小见证规模」在这些用例上是
// 可判定的，不是启发式。下面的 `逐子集判定` 两条用例把 oracle 的
// `linearizable` 与库里的 `check_with` 在**每一个子集**上逐一对拍：
// 两边只要有一处语义不同，这里先红。
//
// ## 覆盖边界（下一轮接着做）
//
// - 全子集枚举：pool <= 6（随机用例）+ 2 个定点池（6 / 4 条）；
// - 2 元见证：pool <= 201 的定点用例（201 选 2 = 20100 次判定），
//   该用例在 `lc53_minimize_cap_test.mbt`，共用本文件的 `lc52_*` 助手；
// - 3 元见证：pool <= 7 的定点用例（实现的三元枚举 cap 是 14）；
// - 更大 pool 的「全局最小」**没有** oracle：全子集枚举是指数级，
//   当前实现也不是穷尽搜索（见 minimize.mbt 的三步 + cap）。
// ============================================================================

///|
fn lc52_cfg() -> CheckConfig {
  CheckConfig::{
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
}

///|
fn lc52_op(
  id : Int32,
  process : Int32,
  kind : OpKind,
  result : OpResult,
  start : Int64,
  stop : Int64,
) -> Operation {
  Operation::{ id, process, kind, result, start, end: stop, }
}

///|
fn lc52_hist(ops : Array[Operation]) -> History {
  History::{ operations: ops, }
}

///|
fn lc52_reg() -> AnyModel {
  Register(register_model())
}

///|
fn lc52_set() -> AnyModel {
  Set(set_model())
}

///|
fn lc52_ids(ops : Array[Operation]) -> Array[Int32] {
  let out : Array[Int32] = []
  for o in ops {
    out.push(o.id)
  }
  out
}

///|
/// 两个 id 列表是否相同（忽略顺序；用例里 id 唯一）。
fn lc52_same_ids(a : Array[Int32], b : Array[Int32]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for x in a {
    let mut hit = false
    for y in b {
      if x == y {
        hit = true
      }
    }
    if !hit {
      return false
    }
  }
  true
}

///|
/// 结果必须是 oracle 最小见证集合里的**某一个**（平局不固定选择）。
fn lc52_expect_min(
  got : Array[Operation]?,
  want_size : Int32,
  want_sets : Array[Array[Int32]],
  label : String,
) -> Unit raise {
  if want_size < 0 {
    // oracle 穷尽所有子集后确认无见证
    match got {
      None => ()
      Some(w) =>
        fail(
          label + ": oracle 证明无见证，实际返回 \{w.length()} 条",
        )
    }
    return
  }
  match got {
    None => fail(label + ": oracle 有见证，实际返回 None")
    Some(w) => {
      if w.length() != want_size {
        fail(
          label + ": 规模 \{w.length()} != oracle 最小规模 \{want_size}",
        )
      }
      // 见证本身必须自洽（守卫的硬约束）
      assert_true(w.length() >= MIN_WITNESS)
      match check_with(lc52_hist(w), lc52_reg(), lc52_cfg()) {
        Violation(_) => ()
        _ => fail(label + ": 返回的见证已不违规")
      }
      assert_true(explainable(w, lc52_reg(), lc52_cfg(), Expl::new()))
      let ids = lc52_ids(w)
      let mut hit = false
      for s in want_sets {
        if lc52_same_ids(ids, s) {
          hit = true
        }
      }
      if !hit {
        fail(label + ": 返回的见证不在 oracle 最小见证集合里")
      }
    }
  }
}

///|
fn lc52_expect_none(got : Array[Operation]?, label : String) -> Unit raise {
  match got {
    None => ()
    Some(w) =>
      fail(label + ": oracle 证明无见证，实际返回 \{w.length()} 条")
  }
}

///|
test "LC-52 oracle: 逐子集线性化判定与 check 一致（register, pool=6）" {
  let pool = [
    lc52_op(0, 0, Write(1), Ok, 0L, 4L),
    lc52_op(1, 1, Read, Value(0), 2L, 6L),
    lc52_op(2, 2, Read, Value(1), 5L, 9L),
    lc52_op(3, 3, Write(2), Ok, 7L, 8L),
    lc52_op(4, 4, Read, Value(2), 9L, 12L),
    lc52_op(5, 4, Cas(2, 3), Bool(true), 10L, 14L),
  ]
  let want : Array[Bool] = [
    true, true, true, true, false, true, false, true, true, true, true, true, false,
    true, false, true, false, false, false, false, false, false, false, false, true,
    true, true, true, false, true, false, true, false, false, false, false, false,
    false, false, false, true, true, true, true, false, true, false, true, false,
    false, false, false, false, false, false, false, true, true, true, true, false,
    true, false, true,
  ]
  let n = 6
  let mut mask = 0
  while mask < 1 << n {
    let sub : Array[Operation] = []
    let mut i = 0
    while i < n {
      if ((mask >> i) & 1) == 1 {
        sub.push(pool[i])
      }
      i = i + 1
    }
    let got = match check_with(lc52_hist(sub), lc52_reg(), lc52_cfg()) {
      Linearizable => true
      _ => false
    }
    if got != want[mask] {
      fail(
        "子集判定不一致：register mask=\{mask} oracle=\{want[mask]} check=\{got}",
      )
    }
    mask = mask + 1
  }
}

///|
test "LC-52 oracle: 逐子集线性化判定与 check 一致（set, pool=4）" {
  let pool = [
    lc52_op(0, 0, Append(1), Ok, 0L, 2L),
    lc52_op(1, 1, Read, Value(1), 1L, 3L),
    lc52_op(2, 2, Pop, Bool(true), 4L, 6L),
    lc52_op(3, 3, Read, Value(1), 5L, 7L),
  ]
  let want : Array[Bool] = [
    true, true, false, true, false, true, false, true, false, true, false, true,
    false, true, false, true,
  ]
  let n = 4
  let mut mask = 0
  while mask < 1 << n {
    let sub : Array[Operation] = []
    let mut i = 0
    while i < n {
      if ((mask >> i) & 1) == 1 {
        sub.push(pool[i])
      }
      i = i + 1
    }
    let got = match check_with(lc52_hist(sub), lc52_set(), lc52_cfg()) {
      Linearizable => true
      _ => false
    }
    if got != want[mask] {
      fail(
        "子集判定不一致：set mask=\{mask} oracle=\{want[mask]} check=\{got}",
      )
    }
    mask = mask + 1
  }
}

///|
test "LC-52 oracle: pool<=6 随机用例的最小见证必须等于 oracle（全部子集枚举）" {
  let cases : Array[(Array[Operation], Int32, Array[Array[Int32]])] = [
    (
      [
        lc52_op(0, 0, Write(1), Ok, 0L, 4L),
        lc52_op(1, 1, Read, Value(0), 10L, 14L),
        lc52_op(2, 0, Read, Value(1), 109L, 111L),
        lc52_op(3, 0, Write(0), Ok, 109L, 111L),
      ],
      2,
      [[0, 1]],
    ),
    (
      [
        lc52_op(0, 0, Write(7), Ok, 0L, 4L),
        lc52_op(1, 1, Write(8), Ok, 6L, 10L),
        lc52_op(2, 2, Read, Value(7), 20L, 24L),
        lc52_op(3, 2, Write(2), Ok, 104L, 105L),
      ],
      3,
      [[0, 1, 2]],
    ),
    (
      [
        lc52_op(0, 0, Cas(1, 2), Bool(true), 0L, 4L),
        lc52_op(1, 2, Read, Value(2), 120L, 124L),
        lc52_op(2, 2, Read, Value(1), 119L, 120L),
      ],
      -1,
      [],
    ),
    (
      [
        lc52_op(0, 0, Write(1), Ok, 0L, 4L),
        lc52_op(1, 1, Read, Value(0), 10L, 14L),
        lc52_op(2, 2, Write(1), Ok, 115L, 119L),
      ],
      2,
      [[0, 1]],
    ),
    (
      [
        lc52_op(0, 0, Write(7), Ok, 0L, 4L),
        lc52_op(1, 1, Write(8), Ok, 6L, 10L),
        lc52_op(2, 2, Read, Value(7), 20L, 24L),
        lc52_op(3, 1, Read, Value(2), 100L, 104L),
        lc52_op(4, 2, Read, Value(0), 100L, 102L),
      ],
      2,
      [[0, 4], [1, 4]],
    ),
    (
      [
        lc52_op(0, 0, Cas(1, 2), Bool(true), 0L, 4L),
        lc52_op(1, 0, Read, Value(2), 111L, 115L),
        lc52_op(2, 0, Read, Value(2), 119L, 120L),
        lc52_op(3, 2, Write(0), Ok, 105L, 109L),
        lc52_op(4, 2, Write(0), Ok, 112L, 115L),
      ],
      -1,
      [],
    ),
    (
      [
        lc52_op(0, 0, Write(1), Ok, 0L, 4L),
        lc52_op(1, 1, Read, Value(0), 10L, 14L),
        lc52_op(2, 2, Write(1), Ok, 110L, 112L),
        lc52_op(3, 0, Write(1), Ok, 110L, 114L),
      ],
      2,
      [[0, 1]],
    ),
    (
      [
        lc52_op(0, 0, Write(7), Ok, 0L, 4L),
        lc52_op(1, 1, Write(8), Ok, 6L, 10L),
        lc52_op(2, 2, Read, Value(7), 20L, 24L),
      ],
      3,
      [[0, 1, 2]],
    ),
    (
      [
        lc52_op(0, 0, Cas(1, 2), Bool(true), 0L, 4L),
        lc52_op(1, 2, Write(1), Ok, 109L, 110L),
        lc52_op(2, 1, Read, Value(2), 106L, 107L),
      ],
      -1,
      [],
    ),
    (
      [
        lc52_op(0, 0, Write(1), Ok, 0L, 4L),
        lc52_op(1, 1, Read, Value(0), 10L, 14L),
        lc52_op(2, 1, Read, Value(2), 107L, 108L),
        lc52_op(3, 0, Write(1), Ok, 118L, 121L),
        lc52_op(4, 2, Read, Value(1), 115L, 119L),
      ],
      2,
      [[0, 1]],
    ),
  ]
  let mut ci = 0
  for c in cases {
    let (pool, want_size, want_sets) = c
    let label = "随机小池 #" + ci.to_string()
    ci = ci + 1
    match check_with(lc52_hist(pool), lc52_reg(), lc52_cfg()) {
      Violation(v) =>
        lc52_expect_min(
          minimal_witness(
            v.ops,
            pool,
            lc52_reg(),
            lc52_cfg(),
            MIN_WITNESS,
            Expl::new(),
          ),
          want_size,
          want_sets,
          label,
        )
      _ => fail("oracle 用例必须是违规历史")
    }
  }
}

///|
test "LC-52 oracle: 种子 ddmin 得 3 条时不得漏掉池里的 2 条见证" {
  let pool = [
    lc52_op(0, 0, Write(7), Ok, 100L, 110L),
    lc52_op(1, 1, Write(8), Ok, 112L, 120L),
    lc52_op(2, 2, Read, Value(7), 130L, 140L),
    lc52_op(3, 3, Write(1), Ok, 0L, 10L),
    lc52_op(4, 4, Read, Value(0), 20L, 30L),
  ]
  let seed = [
    lc52_op(0, 0, Write(7), Ok, 100L, 110L),
    lc52_op(1, 1, Write(8), Ok, 112L, 120L),
    lc52_op(2, 2, Read, Value(7), 130L, 140L),
  ]
  let got = minimal_witness(
    seed,
    pool,
    lc52_reg(),
    lc52_cfg(),
    MIN_WITNESS,
    Expl::new(),
  )
  // oracle：全子集枚举得到的最小规模 = 2，见证集合 = [[3, 4]]
  lc52_expect_min(got, 2, [[3, 4]], "order bug")
}

///|
test "LC-52 oracle: 种子 ddmin 得 4 条时不得漏掉池里的 3 条见证" {
  let pool = [
    lc52_op(0, 0, Write(1), Ok, 0L, 3L),
    lc52_op(1, 1, Write(2), Ok, 1L, 2L),
    lc52_op(2, 0, Read, Value(2), 7L, 11L),
    lc52_op(3, 0, Read, Value(1), 6L, 7L),
    lc52_op(5, 0, Write(1), Ok, 200L, 210L),
    lc52_op(6, 1, Write(2), Ok, 212L, 220L),
    lc52_op(7, 2, Read, Value(1), 230L, 240L),
  ]
  let seed = [
    lc52_op(0, 0, Write(1), Ok, 0L, 3L),
    lc52_op(1, 1, Write(2), Ok, 1L, 2L),
    lc52_op(2, 0, Read, Value(2), 7L, 11L),
    lc52_op(3, 0, Read, Value(1), 6L, 7L),
  ]
  let got = minimal_witness(
    seed,
    pool,
    lc52_reg(),
    lc52_cfg(),
    MIN_WITNESS,
    Expl::new(),
  )
  // oracle：全子集枚举得到的最小规模 = 3
  lc52_expect_min(got, 3, [[0, 6, 7], [5, 6, 7]], "triple bug")
}

///|
test "LC-52 oracle: 平局时返回的必须是 oracle 最小见证集合中的一员" {
  let pool = [
    lc52_op(0, 0, Write(1), Ok, 0L, 10L),
    lc52_op(1, 1, Write(2), Ok, 12L, 20L),
    lc52_op(2, 2, Read, Value(0), 30L, 40L),
  ]
  let seed = [
    lc52_op(0, 0, Write(1), Ok, 0L, 10L),
    lc52_op(1, 1, Write(2), Ok, 12L, 20L),
    lc52_op(2, 2, Read, Value(0), 30L, 40L),
  ]
  let got = minimal_witness(
    seed,
    pool,
    lc52_reg(),
    lc52_cfg(),
    MIN_WITNESS,
    Expl::new(),
  )
  // oracle 找到 2 个并列最小见证：[[0, 2], [1, 2]]
  assert_true([[0, 2], [1, 2]].length() > 1)
  lc52_expect_min(got, 2, [[0, 2], [1, 2]], "tie")
}

///|
test "LC-52 oracle: 穷尽所有子集都没有见证时必须返回 None" {
  let pool = [
    lc52_op(0, 0, Cas(1, 2), Bool(true), 2L, 5L),
    lc52_op(1, 1, Write(0), Ok, 10L, 12L),
  ]
  let seed = [
    lc52_op(0, 0, Cas(1, 2), Bool(true), 2L, 5L),
    lc52_op(1, 1, Write(0), Ok, 10L, 12L),
  ]
  // oracle 枚举了 size>=2 的全部子集，没有 witness_ok
  lc52_expect_none(
    minimal_witness(
      seed,
      pool,
      lc52_reg(),
      lc52_cfg(),
      MIN_WITNESS,
      Expl::new(),
    ),
    "no-witness",
  )
}
