// ============================================================================
// LC-56 —— minimize / check 的独立 oracle（第 37 轮扩展版）
//
// **本文件由脚本生成，不要手改。**
// 生成脚本（仓库外）：
//   D:\code\moonbit\audit\2026-11-30-round37\lincheck-oracle\oracle37.py
// 复现（两步，第二步不能省：门禁含 `moon fmt --check`）：
//   python D:\code\moonbit\audit\2026-11-30-round37\lincheck-oracle\oracle37.py --emit
//   cd D:\code\moonbit\lincheck && moon fmt
//
// ## 相对 round35 的扩展
//
// 1. 全子集枚举从 pool<=6 扩到 pool<=8（2^8=256 个子集，可暴力）；
// 2. 新增 counter / queue 两个模型（round35 只有 register/set）；
// 3. 新增一类「边界历史」：同一客户端连续、并发读同一值、读自己刚写的值、
//    W=0 边界、单客户端、空历史、只有读、只有写、时间戳相同（零宽区间 /
//    全并发同 start/end）；
// 4. 对拍两条路径：
//      - `check_with` 的线性一致判定 vs oracle.linearizable（逐用例）；
//      - `minimize_outcome` 的最小见证规模 vs oracle 的最小见证规模。
//
// oracle 用独立实现（枚举排列 + WGL 候选条件 + 状态缓存）重算，不复用
// MoonBit 任何路径。pool<=8 时枚举全部子集，因此「最小见证规模」在这些
// 用例上是**可判定**的，不是启发式。
// ============================================================================

///|
fn lc56_cfg() -> CheckConfig {
  CheckConfig::{
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
}

///|
fn lc56_op(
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
fn lc56_hist(ops : Array[Operation]) -> History {
  History::{ operations: ops, }
}

///|
fn lc56_reg() -> AnyModel {
  Register(register_model())
}

///|
fn lc56_counter() -> AnyModel {
  Counter(counter_model())
}

///|
fn lc56_set() -> AnyModel {
  Set(set_model())
}

///|
fn lc56_queue() -> AnyModel {
  Queue(queue_model())
}

///|
fn lc56_ids(ops : Array[Operation]) -> Array[Int32] {
  let out : Array[Int32] = []
  for o in ops {
    out.push(o.id)
  }
  out
}

///|
fn lc56_same_ids(a : Array[Int32], b : Array[Int32]) -> Bool {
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
test "LC-56 oracle: check_with 的线性一致判定必须与 oracle 一致（四模型边界+随机）" {
  let cases : Array[(String, AnyModel, Array[Operation], Bool)] = [
    ("边界:空历史", lc56_reg(), [], true),
    (
      "边界:只有读-读初值",
      lc56_reg(),
      [lc56_op(0, 0, Read, Value(0), 0L, 10L)],
      true,
    ),
    (
      "边界:只有读-读到非初值",
      lc56_reg(),
      [lc56_op(0, 0, Read, Value(5), 0L, 10L)],
      false,
    ),
    (
      "边界:只有写",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 0L, 10L),
        lc56_op(1, 1, Write(2), Ok, 20L, 30L),
      ],
      true,
    ),
    (
      "边界:单客户端连续-合法",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 0L, 10L),
        lc56_op(1, 0, Read, Value(1), 11L, 20L),
        lc56_op(2, 0, Write(2), Ok, 21L, 30L),
        lc56_op(3, 0, Read, Value(2), 31L, 40L),
      ],
      true,
    ),
    (
      "边界:单客户端连续-违规",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 0L, 10L),
        lc56_op(1, 0, Read, Value(2), 11L, 20L),
      ],
      false,
    ),
    (
      "边界:读自己刚写的值",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(7), Ok, 0L, 10L),
        lc56_op(1, 0, Read, Value(7), 15L, 20L),
      ],
      true,
    ),
    (
      "边界:并发读同一值-合法",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 0L, 10L),
        lc56_op(1, 1, Read, Value(1), 5L, 15L),
        lc56_op(2, 2, Read, Value(1), 6L, 16L),
      ],
      true,
    ),
    (
      "边界:W=0 边界-合法",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(0), Ok, 0L, 10L),
        lc56_op(1, 0, Read, Value(0), 15L, 20L),
      ],
      true,
    ),
    (
      "边界:零宽区间-并发",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 5L, 5L),
        lc56_op(1, 1, Write(2), Ok, 5L, 5L),
        lc56_op(2, 2, Read, Value(1), 5L, 5L),
      ],
      true,
    ),
    (
      "边界:同 start/end 全并发",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 0L, 10L),
        lc56_op(1, 1, Write(2), Ok, 0L, 10L),
        lc56_op(2, 2, Read, Value(1), 0L, 10L),
      ],
      true,
    ),
    (
      "边界:重叠写后读到 1-合法",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 0L, 10L),
        lc56_op(1, 1, Write(2), Ok, 5L, 15L),
        lc56_op(2, 2, Read, Value(1), 20L, 30L),
      ],
      true,
    ),
    (
      "边界:不重叠写后读到 1-违规",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 0L, 10L),
        lc56_op(1, 1, Write(2), Ok, 12L, 20L),
        lc56_op(2, 2, Read, Value(1), 30L, 40L),
      ],
      false,
    ),
    (
      "边界:counter 回退-违规",
      lc56_counter(),
      [
        lc56_op(0, 0, Write(5), Ok, 0L, 10L),
        lc56_op(1, 1, Write(3), Ok, 20L, 30L),
      ],
      false,
    ),
    (
      "边界:counter 幂等写-合法",
      lc56_counter(),
      [
        lc56_op(0, 0, Write(5), Ok, 0L, 10L),
        lc56_op(1, 1, Write(5), Ok, 20L, 30L),
      ],
      true,
    ),
    (
      "边界:set 空集读-1",
      lc56_set(),
      [lc56_op(0, 0, Read, Value(-1), 0L, 10L)],
      true,
    ),
    (
      "边界:set Pop 后读到已删-违规",
      lc56_set(),
      [
        lc56_op(0, 0, Append(1), Ok, 0L, 2L),
        lc56_op(1, 1, Pop, Bool(true), 4L, 6L),
        lc56_op(2, 2, Read, Value(1), 8L, 10L),
      ],
      false,
    ),
    (
      "边界:queue FIFO 两次 Pop",
      lc56_queue(),
      [
        lc56_op(0, 0, Append(1), Ok, 0L, 2L),
        lc56_op(1, 0, Append(2), Ok, 3L, 5L),
        lc56_op(2, 0, Pop, Value(1), 6L, 8L),
        lc56_op(3, 0, Pop, Value(2), 9L, 11L),
      ],
      true,
    ),
    (
      "边界:queue 空 Pop",
      lc56_queue(),
      [lc56_op(0, 0, Pop, Empty, 0L, 5L)],
      true,
    ),
    (
      "边界:并发写同一值",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(3), Ok, 0L, 10L),
        lc56_op(1, 1, Write(3), Ok, 0L, 10L),
        lc56_op(2, 2, Read, Value(3), 20L, 30L),
      ],
      true,
    ),
    (
      "边界:全并发读不同值-违规",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 0L, 10L),
        lc56_op(1, 1, Read, Value(2), 0L, 10L),
        lc56_op(2, 2, Read, Value(3), 0L, 10L),
      ],
      false,
    ),
    (
      "register 随机 #0",
      lc56_reg(),
      [
        lc56_op(0, 1, Read, Value(3), 2L, 5L),
        lc56_op(1, 0, Read, Value(0), 5L, 6L),
        lc56_op(2, 0, Write(1), Ok, 4L, 8L),
        lc56_op(3, 2, Read, Value(1), 5L, 7L),
      ],
      false,
    ),
    (
      "register 随机 #1",
      lc56_reg(),
      [
        lc56_op(0, 0, Read, Value(3), 11L, 14L),
        lc56_op(1, 0, Cas(1, 1), Bool(true), 7L, 7L),
      ],
      false,
    ),
    (
      "register 随机 #2",
      lc56_reg(),
      [
        lc56_op(0, 2, Read, Value(0), 12L, 15L),
        lc56_op(1, 2, Cas(0, 3), Bool(false), 6L, 6L),
      ],
      false,
    ),
    (
      "register 随机 #3",
      lc56_reg(),
      [
        lc56_op(0, 2, Write(1), Ok, 5L, 9L),
        lc56_op(1, 0, Read, Value(3), 0L, 2L),
        lc56_op(2, 1, Read, Value(3), 10L, 14L),
        lc56_op(3, 1, Write(3), Ok, 3L, 7L),
        lc56_op(4, 2, Cas(0, 1), Bool(true), 5L, 7L),
        lc56_op(5, 2, Cas(0, 1), Bool(true), 1L, 4L),
        lc56_op(6, 0, Read, Value(2), 9L, 13L),
        lc56_op(7, 2, Write(1), Ok, 10L, 10L),
      ],
      false,
    ),
    (
      "register 随机 #4",
      lc56_reg(),
      [
        lc56_op(0, 1, Write(0), Ok, 0L, 0L),
        lc56_op(1, 1, Read, Value(3), 8L, 10L),
        lc56_op(2, 1, Cas(1, 0), Bool(false), 3L, 7L),
        lc56_op(3, 0, Read, Value(1), 5L, 7L),
        lc56_op(4, 0, Write(1), Ok, 9L, 13L),
        lc56_op(5, 1, Write(2), Ok, 2L, 5L),
        lc56_op(6, 1, Write(3), Ok, 2L, 5L),
        lc56_op(7, 0, Cas(1, 3), Bool(true), 11L, 14L),
      ],
      false,
    ),
    (
      "register 随机 #5",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 3L, 6L),
        lc56_op(1, 2, Write(1), Ok, 0L, 4L),
        lc56_op(2, 1, Read, Value(0), 10L, 10L),
        lc56_op(3, 1, Write(1), Ok, 12L, 15L),
        lc56_op(4, 2, Read, Value(0), 12L, 15L),
        lc56_op(5, 0, Cas(0, 1), Bool(false), 0L, 3L),
        lc56_op(6, 2, Write(2), Ok, 6L, 6L),
        lc56_op(7, 1, Read, Value(3), 4L, 6L),
      ],
      false,
    ),
    (
      "register 随机 #6",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(2), Ok, 2L, 4L),
        lc56_op(1, 0, Read, Value(0), 3L, 5L),
        lc56_op(2, 0, Cas(0, 3), Bool(true), 9L, 10L),
        lc56_op(3, 1, Read, Value(3), 5L, 9L),
        lc56_op(4, 0, Write(1), Ok, 10L, 11L),
        lc56_op(5, 0, Cas(1, 0), Bool(false), 10L, 12L),
        lc56_op(6, 1, Read, Value(3), 1L, 2L),
        lc56_op(7, 0, Read, Value(1), 8L, 10L),
      ],
      false,
    ),
    (
      "register 随机 #7",
      lc56_reg(),
      [
        lc56_op(0, 1, Write(1), Ok, 3L, 3L),
        lc56_op(1, 1, Read, Value(0), 7L, 11L),
        lc56_op(2, 0, Write(1), Ok, 0L, 1L),
      ],
      false,
    ),
    (
      "counter 随机 #0",
      lc56_counter(),
      [
        lc56_op(0, 1, Write(1), Ok, 4L, 7L),
        lc56_op(1, 2, Write(1), Ok, 10L, 11L),
        lc56_op(2, 2, Read, Value(4), 10L, 10L),
      ],
      false,
    ),
    (
      "counter 随机 #1",
      lc56_counter(),
      [
        lc56_op(0, 2, Write(3), Ok, 8L, 8L),
        lc56_op(1, 0, Write(3), Ok, 0L, 1L),
        lc56_op(2, 1, Read, Value(1), 0L, 2L),
        lc56_op(3, 0, Write(2), Ok, 12L, 13L),
        lc56_op(4, 0, Write(1), Ok, 5L, 6L),
        lc56_op(5, 2, Write(1), Ok, 5L, 6L),
        lc56_op(6, 1, Write(0), Ok, 8L, 11L),
      ],
      false,
    ),
    (
      "counter 随机 #2",
      lc56_counter(),
      [
        lc56_op(0, 0, Write(1), Ok, 3L, 3L),
        lc56_op(1, 2, Write(0), Ok, 10L, 11L),
        lc56_op(2, 2, Read, Value(2), 12L, 14L),
        lc56_op(3, 2, Write(3), Ok, 11L, 11L),
        lc56_op(4, 1, Write(1), Ok, 10L, 11L),
        lc56_op(5, 2, Read, Value(4), 1L, 2L),
      ],
      false,
    ),
    (
      "counter 随机 #3",
      lc56_counter(),
      [
        lc56_op(0, 0, Read, Value(1), 4L, 6L),
        lc56_op(1, 0, Write(0), Ok, 7L, 7L),
        lc56_op(2, 0, Write(0), Ok, 12L, 15L),
        lc56_op(3, 0, Write(2), Ok, 8L, 10L),
        lc56_op(4, 2, Write(1), Ok, 5L, 7L),
        lc56_op(5, 1, Write(0), Ok, 9L, 11L),
      ],
      false,
    ),
    (
      "counter 随机 #4",
      lc56_counter(),
      [
        lc56_op(0, 1, Read, Value(4), 8L, 8L),
        lc56_op(1, 2, Read, Value(3), 3L, 7L),
        lc56_op(2, 2, Read, Value(1), 10L, 13L),
        lc56_op(3, 2, Read, Value(0), 5L, 5L),
        lc56_op(4, 0, Read, Value(0), 3L, 3L),
        lc56_op(5, 0, Read, Value(0), 3L, 4L),
        lc56_op(6, 1, Read, Value(3), 10L, 13L),
        lc56_op(7, 2, Read, Value(2), 8L, 10L),
      ],
      false,
    ),
    (
      "counter 随机 #5",
      lc56_counter(),
      [
        lc56_op(0, 0, Write(0), Ok, 12L, 15L),
        lc56_op(1, 2, Read, Value(0), 4L, 6L),
        lc56_op(2, 1, Write(3), Ok, 6L, 7L),
        lc56_op(3, 1, Write(1), Ok, 7L, 11L),
        lc56_op(4, 0, Write(3), Ok, 7L, 11L),
      ],
      false,
    ),
    (
      "counter 随机 #6",
      lc56_counter(),
      [
        lc56_op(0, 2, Read, Value(4), 11L, 11L),
        lc56_op(1, 0, Write(4), Ok, 7L, 9L),
        lc56_op(2, 2, Write(4), Ok, 3L, 4L),
        lc56_op(3, 1, Write(0), Ok, 4L, 6L),
        lc56_op(4, 0, Read, Value(1), 4L, 7L),
        lc56_op(5, 0, Read, Value(1), 8L, 8L),
      ],
      false,
    ),
    (
      "counter 随机 #7",
      lc56_counter(),
      [
        lc56_op(0, 1, Read, Value(3), 12L, 13L),
        lc56_op(1, 2, Write(4), Ok, 6L, 9L),
        lc56_op(2, 0, Read, Value(2), 1L, 3L),
      ],
      false,
    ),
    (
      "set 随机 #0",
      lc56_set(),
      [
        lc56_op(0, 2, Pop, Bool(true), 1L, 3L),
        lc56_op(1, 0, Read, Value(3), 5L, 6L),
        lc56_op(2, 1, Read, Value(4), 11L, 12L),
        lc56_op(3, 1, Read, Value(4), 3L, 6L),
        lc56_op(4, 2, Pop, Bool(false), 5L, 6L),
        lc56_op(5, 2, Append(4), Ok, 10L, 10L),
      ],
      false,
    ),
    (
      "set 随机 #1",
      lc56_set(),
      [
        lc56_op(0, 1, Read, Value(4), 11L, 11L),
        lc56_op(1, 1, Read, Value(4), 1L, 4L),
        lc56_op(2, 0, Pop, Bool(true), 11L, 14L),
      ],
      false,
    ),
    (
      "set 随机 #2",
      lc56_set(),
      [
        lc56_op(0, 0, Pop, Bool(false), 9L, 10L),
        lc56_op(1, 1, Read, Value(-1), 9L, 9L),
        lc56_op(2, 2, Pop, Bool(false), 9L, 11L),
        lc56_op(3, 2, Read, Value(2), 9L, 9L),
        lc56_op(4, 0, Append(3), Ok, 12L, 13L),
        lc56_op(5, 2, Append(1), Ok, 3L, 6L),
      ],
      false,
    ),
    (
      "set 随机 #3",
      lc56_set(),
      [
        lc56_op(0, 0, Read, Value(4), 2L, 4L),
        lc56_op(1, 2, Append(4), Ok, 0L, 3L),
        lc56_op(2, 1, Append(4), Ok, 7L, 10L),
        lc56_op(3, 1, Append(0), Ok, 5L, 7L),
        lc56_op(4, 2, Read, Value(-1), 3L, 3L),
        lc56_op(5, 1, Read, Value(1), 3L, 6L),
      ],
      false,
    ),
    (
      "set 随机 #4",
      lc56_set(),
      [
        lc56_op(0, 1, Append(0), Ok, 12L, 14L),
        lc56_op(1, 1, Append(4), Ok, 9L, 13L),
        lc56_op(2, 1, Read, Value(1), 5L, 8L),
        lc56_op(3, 2, Read, Value(1), 9L, 13L),
        lc56_op(4, 1, Read, Value(-1), 7L, 7L),
      ],
      false,
    ),
    (
      "set 随机 #5",
      lc56_set(),
      [
        lc56_op(0, 0, Pop, Bool(true), 5L, 8L),
        lc56_op(1, 1, Append(1), Ok, 1L, 4L),
        lc56_op(2, 2, Append(2), Ok, 8L, 11L),
        lc56_op(3, 1, Read, Value(2), 3L, 7L),
      ],
      false,
    ),
    (
      "set 随机 #6",
      lc56_set(),
      [
        lc56_op(0, 1, Append(4), Ok, 8L, 8L),
        lc56_op(1, 2, Pop, Bool(false), 12L, 13L),
        lc56_op(2, 1, Append(1), Ok, 9L, 9L),
        lc56_op(3, 2, Append(2), Ok, 9L, 13L),
        lc56_op(4, 0, Append(3), Ok, 0L, 1L),
      ],
      false,
    ),
    (
      "set 随机 #7",
      lc56_set(),
      [
        lc56_op(0, 2, Pop, Bool(true), 8L, 8L),
        lc56_op(1, 1, Read, Value(2), 6L, 6L),
        lc56_op(2, 2, Pop, Bool(true), 6L, 6L),
        lc56_op(3, 2, Pop, Bool(false), 5L, 6L),
        lc56_op(4, 0, Pop, Bool(true), 5L, 9L),
        lc56_op(5, 0, Pop, Bool(false), 2L, 3L),
        lc56_op(6, 1, Read, Value(0), 9L, 9L),
      ],
      false,
    ),
    (
      "queue 随机 #0",
      lc56_queue(),
      [
        lc56_op(0, 0, Append(1), Ok, 8L, 9L),
        lc56_op(1, 0, Append(2), Ok, 8L, 10L),
        lc56_op(2, 0, Read, Value(2), 1L, 5L),
      ],
      false,
    ),
    (
      "queue 随机 #1",
      lc56_queue(),
      [
        lc56_op(0, 1, Append(2), Ok, 1L, 1L),
        lc56_op(1, 2, Read, Value(3), 8L, 12L),
        lc56_op(2, 1, Pop, Empty, 6L, 6L),
        lc56_op(3, 1, Pop, Value(4), 0L, 1L),
        lc56_op(4, 0, Append(4), Ok, 3L, 5L),
        lc56_op(5, 1, Append(2), Ok, 9L, 13L),
        lc56_op(6, 0, Read, Value(-1), 9L, 11L),
      ],
      false,
    ),
    (
      "queue 随机 #2",
      lc56_queue(),
      [
        lc56_op(0, 2, Read, Value(4), 7L, 9L),
        lc56_op(1, 0, Append(2), Ok, 12L, 16L),
        lc56_op(2, 2, Append(4), Ok, 5L, 9L),
        lc56_op(3, 2, Pop, Empty, 11L, 13L),
        lc56_op(4, 0, Append(4), Ok, 10L, 12L),
        lc56_op(5, 1, Append(4), Ok, 4L, 8L),
      ],
      false,
    ),
    (
      "queue 随机 #3",
      lc56_queue(),
      [
        lc56_op(0, 1, Read, Value(4), 8L, 12L),
        lc56_op(1, 2, Pop, Value(3), 4L, 6L),
        lc56_op(2, 2, Append(4), Ok, 8L, 11L),
        lc56_op(3, 2, Read, Value(2), 2L, 4L),
        lc56_op(4, 1, Append(1), Ok, 2L, 4L),
        lc56_op(5, 1, Read, Value(0), 4L, 8L),
        lc56_op(6, 1, Append(2), Ok, 10L, 14L),
        lc56_op(7, 2, Append(4), Ok, 1L, 1L),
      ],
      false,
    ),
    (
      "queue 随机 #4",
      lc56_queue(),
      [
        lc56_op(0, 2, Read, Value(1), 9L, 9L),
        lc56_op(1, 1, Pop, Empty, 5L, 6L),
        lc56_op(2, 1, Append(3), Ok, 10L, 12L),
        lc56_op(3, 2, Append(3), Ok, 0L, 2L),
      ],
      false,
    ),
    (
      "queue 随机 #5",
      lc56_queue(),
      [
        lc56_op(0, 2, Append(1), Ok, 3L, 3L),
        lc56_op(1, 1, Read, Value(4), 3L, 4L),
        lc56_op(2, 1, Append(2), Ok, 0L, 1L),
        lc56_op(3, 0, Read, Value(1), 1L, 3L),
        lc56_op(4, 1, Read, Value(1), 4L, 7L),
        lc56_op(5, 1, Pop, Empty, 2L, 2L),
        lc56_op(6, 1, Pop, Empty, 2L, 4L),
        lc56_op(7, 1, Read, Value(1), 9L, 13L),
      ],
      false,
    ),
    (
      "queue 随机 #6",
      lc56_queue(),
      [
        lc56_op(0, 2, Read, Value(2), 2L, 4L),
        lc56_op(1, 0, Read, Value(4), 10L, 12L),
        lc56_op(2, 2, Read, Value(4), 2L, 3L),
        lc56_op(3, 1, Append(2), Ok, 12L, 13L),
        lc56_op(4, 0, Append(0), Ok, 10L, 13L),
      ],
      false,
    ),
    (
      "queue 随机 #7",
      lc56_queue(),
      [lc56_op(0, 2, Append(1), Ok, 0L, 0L), lc56_op(1, 0, Pop, Empty, 1L, 1L)],
      false,
    ),
    (
      "register 大见证 #0",
      lc56_reg(),
      [
        lc56_op(0, 2, Write(3), Ok, 6L, 9L),
        lc56_op(1, 2, Write(3), Ok, 12L, 15L),
        lc56_op(2, 2, Write(3), Ok, 6L, 6L),
        lc56_op(3, 1, Read, Value(2), 2L, 2L),
        lc56_op(4, 0, Write(1), Ok, 2L, 3L),
        lc56_op(5, 1, Read, Value(1), 8L, 12L),
        lc56_op(6, 0, Write(0), Ok, 6L, 10L),
      ],
      false,
    ),
    (
      "register 大见证 #1",
      lc56_reg(),
      [
        lc56_op(0, 2, Write(3), Ok, 3L, 7L),
        lc56_op(1, 2, Read, Value(1), 5L, 9L),
        lc56_op(2, 2, Cas(1, 0), Bool(true), 1L, 1L),
        lc56_op(3, 0, Read, Value(3), 11L, 11L),
        lc56_op(4, 2, Write(1), Ok, 6L, 7L),
        lc56_op(5, 1, Write(1), Ok, 8L, 12L),
        lc56_op(6, 1, Write(0), Ok, 1L, 2L),
      ],
      false,
    ),
    (
      "register 大见证 #2",
      lc56_reg(),
      [
        lc56_op(0, 2, Write(3), Ok, 4L, 6L),
        lc56_op(1, 1, Read, Value(0), 4L, 5L),
        lc56_op(2, 1, Write(0), Ok, 7L, 8L),
        lc56_op(3, 1, Cas(1, 2), Bool(true), 10L, 11L),
        lc56_op(4, 1, Write(3), Ok, 8L, 10L),
        lc56_op(5, 2, Cas(0, 1), Bool(false), 11L, 14L),
      ],
      false,
    ),
    (
      "counter 大见证 #0",
      lc56_counter(),
      [
        lc56_op(0, 2, Read, Value(1), 9L, 10L),
        lc56_op(1, 0, Write(3), Ok, 12L, 15L),
        lc56_op(2, 1, Write(2), Ok, 1L, 5L),
        lc56_op(3, 0, Read, Value(4), 0L, 3L),
        lc56_op(4, 1, Write(1), Ok, 0L, 2L),
      ],
      false,
    ),
    (
      "counter 大见证 #1",
      lc56_counter(),
      [
        lc56_op(0, 0, Write(4), Ok, 7L, 9L),
        lc56_op(1, 0, Write(1), Ok, 1L, 3L),
        lc56_op(2, 0, Read, Value(2), 8L, 12L),
        lc56_op(3, 1, Write(3), Ok, 4L, 4L),
        lc56_op(4, 2, Write(3), Ok, 7L, 7L),
        lc56_op(5, 2, Read, Value(1), 12L, 13L),
      ],
      false,
    ),
    (
      "counter 大见证 #2",
      lc56_counter(),
      [
        lc56_op(0, 0, Read, Value(4), 5L, 6L),
        lc56_op(1, 0, Write(1), Ok, 4L, 4L),
        lc56_op(2, 1, Write(4), Ok, 7L, 8L),
        lc56_op(3, 1, Read, Value(2), 10L, 13L),
        lc56_op(4, 1, Write(1), Ok, 1L, 5L),
        lc56_op(5, 1, Write(3), Ok, 4L, 4L),
        lc56_op(6, 1, Read, Value(3), 9L, 9L),
      ],
      false,
    ),
    (
      "set 大见证 #0",
      lc56_set(),
      [
        lc56_op(0, 1, Read, Value(-1), 2L, 2L),
        lc56_op(1, 0, Pop, Bool(true), 10L, 13L),
        lc56_op(2, 0, Append(4), Ok, 9L, 11L),
        lc56_op(3, 1, Read, Value(3), 3L, 4L),
        lc56_op(4, 1, Pop, Bool(true), 6L, 10L),
      ],
      false,
    ),
    (
      "set 大见证 #1",
      lc56_set(),
      [
        lc56_op(0, 0, Pop, Bool(true), 8L, 10L),
        lc56_op(1, 1, Append(2), Ok, 3L, 7L),
        lc56_op(2, 2, Read, Value(4), 5L, 6L),
        lc56_op(3, 2, Read, Value(3), 1L, 1L),
        lc56_op(4, 0, Pop, Bool(true), 10L, 13L),
        lc56_op(5, 2, Append(0), Ok, 11L, 15L),
      ],
      false,
    ),
    (
      "set 大见证 #2",
      lc56_set(),
      [
        lc56_op(0, 1, Read, Value(4), 6L, 8L),
        lc56_op(1, 0, Read, Value(-1), 8L, 8L),
        lc56_op(2, 0, Pop, Bool(true), 9L, 9L),
        lc56_op(3, 2, Read, Value(-1), 6L, 6L),
        lc56_op(4, 0, Pop, Bool(true), 3L, 7L),
        lc56_op(5, 0, Read, Value(2), 10L, 11L),
        lc56_op(6, 2, Append(1), Ok, 5L, 8L),
        lc56_op(7, 0, Read, Value(3), 11L, 11L),
      ],
      false,
    ),
    (
      "queue 大见证 #0",
      lc56_queue(),
      [
        lc56_op(0, 2, Pop, Value(3), 10L, 11L),
        lc56_op(1, 1, Read, Value(1), 12L, 15L),
        lc56_op(2, 2, Append(0), Ok, 5L, 9L),
        lc56_op(3, 0, Append(1), Ok, 3L, 5L),
        lc56_op(4, 1, Pop, Value(1), 0L, 4L),
      ],
      false,
    ),
    (
      "queue 大见证 #1",
      lc56_queue(),
      [
        lc56_op(0, 2, Append(4), Ok, 7L, 8L),
        lc56_op(1, 2, Pop, Value(3), 4L, 8L),
        lc56_op(2, 1, Append(1), Ok, 12L, 16L),
        lc56_op(3, 0, Read, Value(4), 4L, 6L),
        lc56_op(4, 2, Append(4), Ok, 4L, 4L),
        lc56_op(5, 0, Append(3), Ok, 6L, 9L),
        lc56_op(6, 0, Pop, Value(2), 4L, 5L),
        lc56_op(7, 1, Append(2), Ok, 0L, 3L),
      ],
      false,
    ),
    (
      "queue 大见证 #2",
      lc56_queue(),
      [
        lc56_op(0, 1, Pop, Value(1), 9L, 12L),
        lc56_op(1, 2, Append(4), Ok, 7L, 7L),
        lc56_op(2, 0, Pop, Empty, 3L, 6L),
        lc56_op(3, 2, Append(2), Ok, 4L, 6L),
        lc56_op(4, 0, Append(4), Ok, 10L, 13L),
        lc56_op(5, 1, Append(1), Ok, 8L, 9L),
        lc56_op(6, 2, Read, Value(1), 2L, 3L),
      ],
      false,
    ),
  ]
  let mut ci = 0
  for c in cases {
    let (label, model, ops, want_lin) = c
    let got = match check(lc56_hist(ops), model, lc56_cfg()) {
      Linearizable => true
      _ => false
    }
    if got != want_lin {
      fail(
        label +
        " #" +
        ci.to_string() +
        ": oracle lin=" +
        want_lin.to_string() +
        " check=" +
        got.to_string(),
      )
    }
    ci = ci + 1
  }
}

///|
test "LC-56 oracle: minimize_outcome 的最小见证规模必须等于 oracle（pool<=8 全子集枚举）" {
  let cases : Array[
    (String, AnyModel, Array[Operation], Int32, Array[Array[Int32]]),
  ] = [
    (
      "register 随机 #0",
      lc56_reg(),
      [
        lc56_op(0, 1, Read, Value(3), 2L, 5L),
        lc56_op(1, 0, Read, Value(0), 5L, 6L),
        lc56_op(2, 0, Write(1), Ok, 4L, 8L),
        lc56_op(3, 2, Read, Value(1), 5L, 7L),
      ],
      -1,
      [],
    ),
    (
      "register 随机 #1",
      lc56_reg(),
      [
        lc56_op(0, 0, Read, Value(3), 11L, 14L),
        lc56_op(1, 0, Cas(1, 1), Bool(true), 7L, 7L),
      ],
      -1,
      [],
    ),
    (
      "register 随机 #2",
      lc56_reg(),
      [
        lc56_op(0, 2, Read, Value(0), 12L, 15L),
        lc56_op(1, 2, Cas(0, 3), Bool(false), 6L, 6L),
      ],
      -1,
      [],
    ),
    (
      "register 随机 #3",
      lc56_reg(),
      [
        lc56_op(0, 2, Write(1), Ok, 5L, 9L),
        lc56_op(1, 0, Read, Value(3), 0L, 2L),
        lc56_op(2, 1, Read, Value(3), 10L, 14L),
        lc56_op(3, 1, Write(3), Ok, 3L, 7L),
        lc56_op(4, 2, Cas(0, 1), Bool(true), 5L, 7L),
        lc56_op(5, 2, Cas(0, 1), Bool(true), 1L, 4L),
        lc56_op(6, 0, Read, Value(2), 9L, 13L),
        lc56_op(7, 2, Write(1), Ok, 10L, 10L),
      ],
      2,
      [[4, 5]],
    ),
    (
      "register 随机 #4",
      lc56_reg(),
      [
        lc56_op(0, 1, Write(0), Ok, 0L, 0L),
        lc56_op(1, 1, Read, Value(3), 8L, 10L),
        lc56_op(2, 1, Cas(1, 0), Bool(false), 3L, 7L),
        lc56_op(3, 0, Read, Value(1), 5L, 7L),
        lc56_op(4, 0, Write(1), Ok, 9L, 13L),
        lc56_op(5, 1, Write(2), Ok, 2L, 5L),
        lc56_op(6, 1, Write(3), Ok, 2L, 5L),
        lc56_op(7, 0, Cas(1, 3), Bool(true), 11L, 14L),
      ],
      -1,
      [],
    ),
    (
      "register 随机 #5",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(1), Ok, 3L, 6L),
        lc56_op(1, 2, Write(1), Ok, 0L, 4L),
        lc56_op(2, 1, Read, Value(0), 10L, 10L),
        lc56_op(3, 1, Write(1), Ok, 12L, 15L),
        lc56_op(4, 2, Read, Value(0), 12L, 15L),
        lc56_op(5, 0, Cas(0, 1), Bool(false), 0L, 3L),
        lc56_op(6, 2, Write(2), Ok, 6L, 6L),
        lc56_op(7, 1, Read, Value(3), 4L, 6L),
      ],
      2,
      [[0, 2], [0, 4], [1, 2], [1, 4], [2, 6], [4, 6]],
    ),
    (
      "register 随机 #6",
      lc56_reg(),
      [
        lc56_op(0, 0, Write(2), Ok, 2L, 4L),
        lc56_op(1, 0, Read, Value(0), 3L, 5L),
        lc56_op(2, 0, Cas(0, 3), Bool(true), 9L, 10L),
        lc56_op(3, 1, Read, Value(3), 5L, 9L),
        lc56_op(4, 0, Write(1), Ok, 10L, 11L),
        lc56_op(5, 0, Cas(1, 0), Bool(false), 10L, 12L),
        lc56_op(6, 1, Read, Value(3), 1L, 2L),
        lc56_op(7, 0, Read, Value(1), 8L, 10L),
      ],
      2,
      [[0, 2]],
    ),
    (
      "register 随机 #7",
      lc56_reg(),
      [
        lc56_op(0, 1, Write(1), Ok, 3L, 3L),
        lc56_op(1, 1, Read, Value(0), 7L, 11L),
        lc56_op(2, 0, Write(1), Ok, 0L, 1L),
      ],
      2,
      [[0, 1], [1, 2]],
    ),
    (
      "counter 随机 #0",
      lc56_counter(),
      [
        lc56_op(0, 1, Write(1), Ok, 4L, 7L),
        lc56_op(1, 2, Write(1), Ok, 10L, 11L),
        lc56_op(2, 2, Read, Value(4), 10L, 10L),
      ],
      -1,
      [],
    ),
    (
      "counter 随机 #1",
      lc56_counter(),
      [
        lc56_op(0, 2, Write(3), Ok, 8L, 8L),
        lc56_op(1, 0, Write(3), Ok, 0L, 1L),
        lc56_op(2, 1, Read, Value(1), 0L, 2L),
        lc56_op(3, 0, Write(2), Ok, 12L, 13L),
        lc56_op(4, 0, Write(1), Ok, 5L, 6L),
        lc56_op(5, 2, Write(1), Ok, 5L, 6L),
        lc56_op(6, 1, Write(0), Ok, 8L, 11L),
      ],
      2,
      [[0, 3], [1, 3], [1, 4], [1, 5], [1, 6], [4, 6], [5, 6]],
    ),
    (
      "counter 随机 #2",
      lc56_counter(),
      [
        lc56_op(0, 0, Write(1), Ok, 3L, 3L),
        lc56_op(1, 2, Write(0), Ok, 10L, 11L),
        lc56_op(2, 2, Read, Value(2), 12L, 14L),
        lc56_op(3, 2, Write(3), Ok, 11L, 11L),
        lc56_op(4, 1, Write(1), Ok, 10L, 11L),
        lc56_op(5, 2, Read, Value(4), 1L, 2L),
      ],
      2,
      [[0, 1]],
    ),
    (
      "counter 随机 #3",
      lc56_counter(),
      [
        lc56_op(0, 0, Read, Value(1), 4L, 6L),
        lc56_op(1, 0, Write(0), Ok, 7L, 7L),
        lc56_op(2, 0, Write(0), Ok, 12L, 15L),
        lc56_op(3, 0, Write(2), Ok, 8L, 10L),
        lc56_op(4, 2, Write(1), Ok, 5L, 7L),
        lc56_op(5, 1, Write(0), Ok, 9L, 11L),
      ],
      2,
      [[2, 3], [2, 4], [4, 5]],
    ),
    (
      "counter 随机 #4",
      lc56_counter(),
      [
        lc56_op(0, 1, Read, Value(4), 8L, 8L),
        lc56_op(1, 2, Read, Value(3), 3L, 7L),
        lc56_op(2, 2, Read, Value(1), 10L, 13L),
        lc56_op(3, 2, Read, Value(0), 5L, 5L),
        lc56_op(4, 0, Read, Value(0), 3L, 3L),
        lc56_op(5, 0, Read, Value(0), 3L, 4L),
        lc56_op(6, 1, Read, Value(3), 10L, 13L),
        lc56_op(7, 2, Read, Value(2), 8L, 10L),
      ],
      -1,
      [],
    ),
    (
      "counter 随机 #5",
      lc56_counter(),
      [
        lc56_op(0, 0, Write(0), Ok, 12L, 15L),
        lc56_op(1, 2, Read, Value(0), 4L, 6L),
        lc56_op(2, 1, Write(3), Ok, 6L, 7L),
        lc56_op(3, 1, Write(1), Ok, 7L, 11L),
        lc56_op(4, 0, Write(3), Ok, 7L, 11L),
      ],
      2,
      [[0, 2], [0, 3], [0, 4]],
    ),
    (
      "counter 随机 #6",
      lc56_counter(),
      [
        lc56_op(0, 2, Read, Value(4), 11L, 11L),
        lc56_op(1, 0, Write(4), Ok, 7L, 9L),
        lc56_op(2, 2, Write(4), Ok, 3L, 4L),
        lc56_op(3, 1, Write(0), Ok, 4L, 6L),
        lc56_op(4, 0, Read, Value(1), 4L, 7L),
        lc56_op(5, 0, Read, Value(1), 8L, 8L),
      ],
      -1,
      [],
    ),
    (
      "counter 随机 #7",
      lc56_counter(),
      [
        lc56_op(0, 1, Read, Value(3), 12L, 13L),
        lc56_op(1, 2, Write(4), Ok, 6L, 9L),
        lc56_op(2, 0, Read, Value(2), 1L, 3L),
      ],
      -1,
      [],
    ),
    (
      "set 随机 #0",
      lc56_set(),
      [
        lc56_op(0, 2, Pop, Bool(true), 1L, 3L),
        lc56_op(1, 0, Read, Value(3), 5L, 6L),
        lc56_op(2, 1, Read, Value(4), 11L, 12L),
        lc56_op(3, 1, Read, Value(4), 3L, 6L),
        lc56_op(4, 2, Pop, Bool(false), 5L, 6L),
        lc56_op(5, 2, Append(4), Ok, 10L, 10L),
      ],
      -1,
      [],
    ),
    (
      "set 随机 #1",
      lc56_set(),
      [
        lc56_op(0, 1, Read, Value(4), 11L, 11L),
        lc56_op(1, 1, Read, Value(4), 1L, 4L),
        lc56_op(2, 0, Pop, Bool(true), 11L, 14L),
      ],
      -1,
      [],
    ),
    (
      "set 随机 #2",
      lc56_set(),
      [
        lc56_op(0, 0, Pop, Bool(false), 9L, 10L),
        lc56_op(1, 1, Read, Value(-1), 9L, 9L),
        lc56_op(2, 2, Pop, Bool(false), 9L, 11L),
        lc56_op(3, 2, Read, Value(2), 9L, 9L),
        lc56_op(4, 0, Append(3), Ok, 12L, 13L),
        lc56_op(5, 2, Append(1), Ok, 3L, 6L),
      ],
      2,
      [[0, 5], [1, 5], [2, 5]],
    ),
    (
      "set 随机 #3",
      lc56_set(),
      [
        lc56_op(0, 0, Read, Value(4), 2L, 4L),
        lc56_op(1, 2, Append(4), Ok, 0L, 3L),
        lc56_op(2, 1, Append(4), Ok, 7L, 10L),
        lc56_op(3, 1, Append(0), Ok, 5L, 7L),
        lc56_op(4, 2, Read, Value(-1), 3L, 3L),
        lc56_op(5, 1, Read, Value(1), 3L, 6L),
      ],
      -1,
      [],
    ),
    (
      "set 随机 #4",
      lc56_set(),
      [
        lc56_op(0, 1, Append(0), Ok, 12L, 14L),
        lc56_op(1, 1, Append(4), Ok, 9L, 13L),
        lc56_op(2, 1, Read, Value(1), 5L, 8L),
        lc56_op(3, 2, Read, Value(1), 9L, 13L),
        lc56_op(4, 1, Read, Value(-1), 7L, 7L),
      ],
      -1,
      [],
    ),
    (
      "set 随机 #5",
      lc56_set(),
      [
        lc56_op(0, 0, Pop, Bool(true), 5L, 8L),
        lc56_op(1, 1, Append(1), Ok, 1L, 4L),
        lc56_op(2, 2, Append(2), Ok, 8L, 11L),
        lc56_op(3, 1, Read, Value(2), 3L, 7L),
      ],
      -1,
      [],
    ),
    (
      "set 随机 #6",
      lc56_set(),
      [
        lc56_op(0, 1, Append(4), Ok, 8L, 8L),
        lc56_op(1, 2, Pop, Bool(false), 12L, 13L),
        lc56_op(2, 1, Append(1), Ok, 9L, 9L),
        lc56_op(3, 2, Append(2), Ok, 9L, 13L),
        lc56_op(4, 0, Append(3), Ok, 0L, 1L),
      ],
      2,
      [[0, 1], [1, 2], [1, 4]],
    ),
    (
      "set 随机 #7",
      lc56_set(),
      [
        lc56_op(0, 2, Pop, Bool(true), 8L, 8L),
        lc56_op(1, 1, Read, Value(2), 6L, 6L),
        lc56_op(2, 2, Pop, Bool(true), 6L, 6L),
        lc56_op(3, 2, Pop, Bool(false), 5L, 6L),
        lc56_op(4, 0, Pop, Bool(true), 5L, 9L),
        lc56_op(5, 0, Pop, Bool(false), 2L, 3L),
        lc56_op(6, 1, Read, Value(0), 9L, 9L),
      ],
      -1,
      [],
    ),
    (
      "queue 随机 #0",
      lc56_queue(),
      [
        lc56_op(0, 0, Append(1), Ok, 8L, 9L),
        lc56_op(1, 0, Append(2), Ok, 8L, 10L),
        lc56_op(2, 0, Read, Value(2), 1L, 5L),
      ],
      -1,
      [],
    ),
    (
      "queue 随机 #1",
      lc56_queue(),
      [
        lc56_op(0, 1, Append(2), Ok, 1L, 1L),
        lc56_op(1, 2, Read, Value(3), 8L, 12L),
        lc56_op(2, 1, Pop, Empty, 6L, 6L),
        lc56_op(3, 1, Pop, Value(4), 0L, 1L),
        lc56_op(4, 0, Append(4), Ok, 3L, 5L),
        lc56_op(5, 1, Append(2), Ok, 9L, 13L),
        lc56_op(6, 0, Read, Value(-1), 9L, 11L),
      ],
      2,
      [[0, 2], [0, 6], [2, 4], [4, 6]],
    ),
    (
      "queue 随机 #2",
      lc56_queue(),
      [
        lc56_op(0, 2, Read, Value(4), 7L, 9L),
        lc56_op(1, 0, Append(2), Ok, 12L, 16L),
        lc56_op(2, 2, Append(4), Ok, 5L, 9L),
        lc56_op(3, 2, Pop, Empty, 11L, 13L),
        lc56_op(4, 0, Append(4), Ok, 10L, 12L),
        lc56_op(5, 1, Append(4), Ok, 4L, 8L),
      ],
      2,
      [[2, 3], [3, 5]],
    ),
    (
      "queue 随机 #3",
      lc56_queue(),
      [
        lc56_op(0, 1, Read, Value(4), 8L, 12L),
        lc56_op(1, 2, Pop, Value(3), 4L, 6L),
        lc56_op(2, 2, Append(4), Ok, 8L, 11L),
        lc56_op(3, 2, Read, Value(2), 2L, 4L),
        lc56_op(4, 1, Append(1), Ok, 2L, 4L),
        lc56_op(5, 1, Read, Value(0), 4L, 8L),
        lc56_op(6, 1, Append(2), Ok, 10L, 14L),
        lc56_op(7, 2, Append(4), Ok, 1L, 1L),
      ],
      3,
      [[0, 2, 4]],
    ),
    (
      "queue 随机 #4",
      lc56_queue(),
      [
        lc56_op(0, 2, Read, Value(1), 9L, 9L),
        lc56_op(1, 1, Pop, Empty, 5L, 6L),
        lc56_op(2, 1, Append(3), Ok, 10L, 12L),
        lc56_op(3, 2, Append(3), Ok, 0L, 2L),
      ],
      2,
      [[1, 3]],
    ),
    (
      "queue 随机 #5",
      lc56_queue(),
      [
        lc56_op(0, 2, Append(1), Ok, 3L, 3L),
        lc56_op(1, 1, Read, Value(4), 3L, 4L),
        lc56_op(2, 1, Append(2), Ok, 0L, 1L),
        lc56_op(3, 0, Read, Value(1), 1L, 3L),
        lc56_op(4, 1, Read, Value(1), 4L, 7L),
        lc56_op(5, 1, Pop, Empty, 2L, 2L),
        lc56_op(6, 1, Pop, Empty, 2L, 4L),
        lc56_op(7, 1, Read, Value(1), 9L, 13L),
      ],
      2,
      [[2, 5], [2, 6]],
    ),
    (
      "queue 随机 #6",
      lc56_queue(),
      [
        lc56_op(0, 2, Read, Value(2), 2L, 4L),
        lc56_op(1, 0, Read, Value(4), 10L, 12L),
        lc56_op(2, 2, Read, Value(4), 2L, 3L),
        lc56_op(3, 1, Append(2), Ok, 12L, 13L),
        lc56_op(4, 0, Append(0), Ok, 10L, 13L),
      ],
      -1,
      [],
    ),
    (
      "queue 随机 #7",
      lc56_queue(),
      [lc56_op(0, 2, Append(1), Ok, 0L, 0L), lc56_op(1, 0, Pop, Empty, 1L, 1L)],
      2,
      [[0, 1]],
    ),
    (
      "register 大见证 #0",
      lc56_reg(),
      [
        lc56_op(0, 2, Write(3), Ok, 6L, 9L),
        lc56_op(1, 2, Write(3), Ok, 12L, 15L),
        lc56_op(2, 2, Write(3), Ok, 6L, 6L),
        lc56_op(3, 1, Read, Value(2), 2L, 2L),
        lc56_op(4, 0, Write(1), Ok, 2L, 3L),
        lc56_op(5, 1, Read, Value(1), 8L, 12L),
        lc56_op(6, 0, Write(0), Ok, 6L, 10L),
      ],
      3,
      [[2, 4, 5]],
    ),
    (
      "register 大见证 #1",
      lc56_reg(),
      [
        lc56_op(0, 2, Write(3), Ok, 3L, 7L),
        lc56_op(1, 2, Read, Value(1), 5L, 9L),
        lc56_op(2, 2, Cas(1, 0), Bool(true), 1L, 1L),
        lc56_op(3, 0, Read, Value(3), 11L, 11L),
        lc56_op(4, 2, Write(1), Ok, 6L, 7L),
        lc56_op(5, 1, Write(1), Ok, 8L, 12L),
        lc56_op(6, 1, Write(0), Ok, 1L, 2L),
      ],
      4,
      [[0, 1, 3, 5]],
    ),
    (
      "register 大见证 #2",
      lc56_reg(),
      [
        lc56_op(0, 2, Write(3), Ok, 4L, 6L),
        lc56_op(1, 1, Read, Value(0), 4L, 5L),
        lc56_op(2, 1, Write(0), Ok, 7L, 8L),
        lc56_op(3, 1, Cas(1, 2), Bool(true), 10L, 11L),
        lc56_op(4, 1, Write(3), Ok, 8L, 10L),
        lc56_op(5, 2, Cas(0, 1), Bool(false), 11L, 14L),
      ],
      3,
      [[0, 2, 5]],
    ),
    (
      "counter 大见证 #0",
      lc56_counter(),
      [
        lc56_op(0, 2, Read, Value(1), 9L, 10L),
        lc56_op(1, 0, Write(3), Ok, 12L, 15L),
        lc56_op(2, 1, Write(2), Ok, 1L, 5L),
        lc56_op(3, 0, Read, Value(4), 0L, 3L),
        lc56_op(4, 1, Write(1), Ok, 0L, 2L),
      ],
      3,
      [[0, 2, 4]],
    ),
    (
      "counter 大见证 #1",
      lc56_counter(),
      [
        lc56_op(0, 0, Write(4), Ok, 7L, 9L),
        lc56_op(1, 0, Write(1), Ok, 1L, 3L),
        lc56_op(2, 0, Read, Value(2), 8L, 12L),
        lc56_op(3, 1, Write(3), Ok, 4L, 4L),
        lc56_op(4, 2, Write(3), Ok, 7L, 7L),
        lc56_op(5, 2, Read, Value(1), 12L, 13L),
      ],
      3,
      [[0, 1, 5], [1, 3, 5], [1, 4, 5]],
    ),
    (
      "counter 大见证 #2",
      lc56_counter(),
      [
        lc56_op(0, 0, Read, Value(4), 5L, 6L),
        lc56_op(1, 0, Write(1), Ok, 4L, 4L),
        lc56_op(2, 1, Write(4), Ok, 7L, 8L),
        lc56_op(3, 1, Read, Value(2), 10L, 13L),
        lc56_op(4, 1, Write(1), Ok, 1L, 5L),
        lc56_op(5, 1, Write(3), Ok, 4L, 4L),
        lc56_op(6, 1, Read, Value(3), 9L, 9L),
      ],
      3,
      [[2, 5, 6]],
    ),
    (
      "set 大见证 #0",
      lc56_set(),
      [
        lc56_op(0, 1, Read, Value(-1), 2L, 2L),
        lc56_op(1, 0, Pop, Bool(true), 10L, 13L),
        lc56_op(2, 0, Append(4), Ok, 9L, 11L),
        lc56_op(3, 1, Read, Value(3), 3L, 4L),
        lc56_op(4, 1, Pop, Bool(true), 6L, 10L),
      ],
      3,
      [[1, 2, 4]],
    ),
    (
      "set 大见证 #1",
      lc56_set(),
      [
        lc56_op(0, 0, Pop, Bool(true), 8L, 10L),
        lc56_op(1, 1, Append(2), Ok, 3L, 7L),
        lc56_op(2, 2, Read, Value(4), 5L, 6L),
        lc56_op(3, 2, Read, Value(3), 1L, 1L),
        lc56_op(4, 0, Pop, Bool(true), 10L, 13L),
        lc56_op(5, 2, Append(0), Ok, 11L, 15L),
      ],
      3,
      [[0, 1, 4]],
    ),
    (
      "set 大见证 #2",
      lc56_set(),
      [
        lc56_op(0, 1, Read, Value(4), 6L, 8L),
        lc56_op(1, 0, Read, Value(-1), 8L, 8L),
        lc56_op(2, 0, Pop, Bool(true), 9L, 9L),
        lc56_op(3, 2, Read, Value(-1), 6L, 6L),
        lc56_op(4, 0, Pop, Bool(true), 3L, 7L),
        lc56_op(5, 0, Read, Value(2), 10L, 11L),
        lc56_op(6, 2, Append(1), Ok, 5L, 8L),
        lc56_op(7, 0, Read, Value(3), 11L, 11L),
      ],
      3,
      [[2, 4, 6]],
    ),
    (
      "queue 大见证 #0",
      lc56_queue(),
      [
        lc56_op(0, 2, Pop, Value(3), 10L, 11L),
        lc56_op(1, 1, Read, Value(1), 12L, 15L),
        lc56_op(2, 2, Append(0), Ok, 5L, 9L),
        lc56_op(3, 0, Append(1), Ok, 3L, 5L),
        lc56_op(4, 1, Pop, Value(1), 0L, 4L),
      ],
      3,
      [[1, 3, 4]],
    ),
    (
      "queue 大见证 #1",
      lc56_queue(),
      [
        lc56_op(0, 2, Append(4), Ok, 7L, 8L),
        lc56_op(1, 2, Pop, Value(3), 4L, 8L),
        lc56_op(2, 1, Append(1), Ok, 12L, 16L),
        lc56_op(3, 0, Read, Value(4), 4L, 6L),
        lc56_op(4, 2, Append(4), Ok, 4L, 4L),
        lc56_op(5, 0, Append(3), Ok, 6L, 9L),
        lc56_op(6, 0, Pop, Value(2), 4L, 5L),
        lc56_op(7, 1, Append(2), Ok, 0L, 3L),
      ],
      3,
      [[1, 4, 5], [1, 5, 7], [3, 4, 7]],
    ),
    (
      "queue 大见证 #2",
      lc56_queue(),
      [
        lc56_op(0, 1, Pop, Value(1), 9L, 12L),
        lc56_op(1, 2, Append(4), Ok, 7L, 7L),
        lc56_op(2, 0, Pop, Empty, 3L, 6L),
        lc56_op(3, 2, Append(2), Ok, 4L, 6L),
        lc56_op(4, 0, Append(4), Ok, 10L, 13L),
        lc56_op(5, 1, Append(1), Ok, 8L, 9L),
        lc56_op(6, 2, Read, Value(1), 2L, 3L),
      ],
      3,
      [[0, 1, 5], [0, 3, 5]],
    ),
  ]
  let mut ci = 0
  for c in cases {
    let (label, model, pool, want_size, want_sets) = c
    let lbl = label + " #" + ci.to_string()
    ci = ci + 1
    match minimize_outcome(lc56_hist(pool), model, lc56_cfg()) {
      MinViolation(v) =>
        if want_size < 0 {
          fail(
            lbl +
            ": oracle 无见证，实际给 MinViolation " +
            v.ops.length().to_string(),
          )
        } else {
          // 实现给出的见证规模必须 == oracle 最小规模（不得更大 = 非最小）。
          if v.ops.length() != want_size {
            fail(
              lbl +
              ": 规模 " +
              v.ops.length().to_string() +
              " != oracle 最小 " +
              want_size.to_string(),
            )
          }
          let ids = lc56_ids(v.ops)
          let mut hit = false
          for s in want_sets {
            if lc56_same_ids(ids, s) {
              hit = true
            }
          }
          if !hit {
            fail(lbl + ": 返回的见证不在 oracle 最小见证集合里")
          }
        }
      NoWitness =>
        if want_size >= 0 {
          fail(
            lbl +
            ": oracle 有 " +
            want_size.to_string() +
            " 条见证，实际 NoWitness",
          )
        }
      Inconclusive(reason) =>
        // pool<=8 时 2/3 元枚举都在 cap 内（48/14），4~8 元未覆盖 →
        // 「未穷尽」是允许的诚实结论；但若 oracle 有 <=3 元见证，实现必须找到。
        if want_size >= 0 && want_size <= 3 {
          fail(
            lbl +
            ": oracle 有 " +
            want_size.to_string() +
            " 元见证（<=3，cap 内），实际 Inconclusive: " +
            reason,
          )
        }
      Consistent => fail(lbl + ": oracle 判违规，实际 Consistent")
    }
  }
}
