// ============================================================================
// LC-62 —— 见证截断把「卡住的那条操作」切掉（证据链不成立）
//
// ## 缺陷形态
//
// `Violation.ops` 是「最长一致前缀 + 卡住的那条操作」，按 **id 升序** 组装
// （`build_violation` → `sort_by(compare_ops_by_id)`）。而 `check --json` /
// `minimize --json` 的 `witness` 数组序列化时取的是 `v.ops` 的 **前 200 条**
// （`WITNESS_MAX_ENTRIES`）。
//
// 于是当见证超过 200 条、而**卡住那条操作的 id 恰好排在前 200 名之后**时，
// 序列化出去的子集只包含前缀的一部分，**不包含**让历史不成立的那条操作。
//
// 那条前缀本身是**线性一致**的（它就是「最长一致前缀」）。所以下游把
// `witness` 拿去重放会得到 `linearizable` —— 与同一条 JSON 里的
// `"verdict":"non-linearizable"` 直接矛盾。README 把「证据链完整性」列为
// 硬约束、`audit_witness_replay_test.mbt` 也把「见证子集重放必须仍违规」
// 锁成可达断言，但那条断言用的是**内存里的** `v.ops`（完整），
// 于是序列化截断这一步一直在锁外。
//
// `witness_total` / `witness_truncated` 能让下游**知道**自己被截断了，
// 但不能让它知道**缺的是哪一条** —— 缺的那条恰恰是唯一不可替代的证据。
//
// ## 修法（最小改动，不改语义）
//
// 截断时**必须保住卡住的那条操作**：`v.ops` 按 id 升序，卡住的那条在
// 下标 `v.depth`（前缀长 depth，随后就是失败点）。截断取「前 199 条 +
// 失败点」时，前缀会断一个缺口，重放仍不成立；因此正确做法是保住
// **`[0, depth]` 这段闭区间里的全部操作**，即截断后的集合仍然是
// 「某个一致前缀 + 卡住的那条」的形状。
//
// 判据（本文件锁的就是它）：**序列化出来的 witness 子集重放必须仍违规**。
// 这与内存里 `v.ops` 的判据同口径，只是把出口也纳进来。
// ============================================================================

///|
/// 造一份「见证 301 条、卡住那条 id 排在第 300 位」的历史。
///
/// 300 条严格串行的写（id 0..299，时间区间互不重叠）+ 一条读到 999 的读
/// （id 300）。读在全部写之后开始，任何全序都解释不了它 —— 最长一致前缀
/// 就是那 300 条写，失败点 id=300。
fn lc62_tail_fail() -> @lib.History {
  let ops : Array[@lib.Operation] = []
  let mut i = 0
  while i < 300 {
    ops.push(@lib.Operation::{
      id: i,
      process: 0,
      kind: @lib.Write(i),
      result: @lib.Ok,
      start: i.to_int64() * 2L,
      end: i.to_int64() * 2L + 1L,
    })
    i = i + 1
  }
  ops.push(@lib.Operation::{
    id: 300,
    process: 1,
    kind: @lib.Read,
    result: @lib.Value(999),
    start: 700L,
    end: 701L,
  })
  { operations: ops, }
}

///|
/// 同一份历史，但把**卡住那条**的 id 改成 5（排在最前）。
///
/// 两种排布只在「失败点在 `v.ops` 里的位置」上不同，缺陷的触发条件就是它。
fn lc62_head_fail() -> @lib.History {
  let ops : Array[@lib.Operation] = []
  ops.push(@lib.Operation::{
    id: 5,
    process: 1,
    kind: @lib.Read,
    result: @lib.Value(999),
    start: 700L,
    end: 701L,
  })
  let mut i = 0
  while i < 300 {
    ops.push(@lib.Operation::{
      id: 100 + i,
      process: 0,
      kind: @lib.Write(i),
      result: @lib.Ok,
      start: i.to_int64() * 2L,
      end: i.to_int64() * 2L + 1L,
    })
    i = i + 1
  }
  { operations: ops, }
}

///|
/// 从 `json_violation` 的输出里把 `witness` 数组抽回成操作数组。
///
/// 只认本文件会产生的两种 `op` 标签（`W=<n>` / `R`）与两种 `result` 标签
/// （`Ok` / `Value(<n>)`），足够把「序列化出口」真正当成输入再跑一遍 ——
/// 这正是下游脚本会做的事。
///
/// 实现上先切出 `"witness":[ ... ]` 这一段，再按 `},{` 切成一条条记录，
/// 每条记录内部独立找字段。不要跨记录搜索：`start` / `end` 在 `op` 之后，
/// 用「到 op 为止的前缀」去找它们必然找不到。
fn lc62_parse_witness(json : String) -> Array[@lib.Operation] raise {
  let ops : Array[@lib.Operation] = []
  let open = match json.find("\"witness\":[") {
    Some(i) => i + 11
    None => abort("lc62: 输出里没有 witness 数组")
  }
  let body = json.substring(start=open)
  // 数组到此结束：`]` 之后要么是 `,"depth":`，要么是 `,"witness_total":`
  let mut close = body.length()
  for tok in ["],\"depth\"", "],\"witness_total\""] {
    match body.find(tok) {
      Some(i) => if i < close { close = i }
      None => ()
    }
  }
  let inner = body.substring(start=0, end=close)
  if inner.trim().length() == 0 {
    return ops
  }
  for rec in inner.split("},{") {
    // 首条带前导 `{`，末条带尾随 `}`，统一剥掉
    let mut r = rec.trim().to_owned()
    if r.has_prefix("{") {
      r = r.substring(start=1)
    }
    if r.has_suffix("}") {
      r = r.substring(start=0, end=r.length() - 1)
    }
    let label = lc62_str_field(r, "\"op\":\"")
    let rlabel = lc62_str_field(r, "\"result\":\"")
    let kind = if label == "R" {
      @lib.Read
    } else if label.has_prefix("W=") {
      @lib.Write(lc62_int(label.substring(start=2)))
    } else {
      abort("lc62: 未知 op 标签 " + label)
    }
    let result = if rlabel == "Ok" {
      @lib.Ok
    } else if rlabel.has_prefix("Value(") {
      @lib.Value(lc62_int(rlabel.substring(start=6, end=rlabel.length() - 1)))
    } else {
      abort("lc62: 未知 result 标签 " + rlabel)
    }
    ops.push(@lib.Operation::{
      id: lc62_int_field(r, "\"id\":"),
      process: lc62_int_field(r, "\"process\":"),
      kind,
      result,
      start: lc62_int_field(r, "\"start\":").to_int64(),
      end: lc62_int_field(r, "\"end\":").to_int64(),
    })
  }
  ops
}

///|
/// 取记录里 `key` 之后的第一个整数（支持负号）。
fn lc62_int_field(rec : String, key : String) -> Int32 {
  let at = match rec.find(key) {
    Some(i) => i + key.length()
    None => abort("lc62: 字段 " + key + " 缺失")
  }
  let after = rec.substring(start=at)
  let mut i = 0
  let mut neg = false
  if i < after.length() && after[i] == '-' {
    neg = true
    i = 1
  }
  let mut v = 0
  let mut seen = false
  while i < after.length() && after[i] >= '0' && after[i] <= '9' {
    v = v * 10 + (after[i].to_int() - 48)
    seen = true
    i = i + 1
  }
  if !seen {
    abort("lc62: 字段 " + key + " 不是整数")
  }
  if neg {
    -v
  } else {
    v
  }
}

///|
/// 取记录里 `key` 之后到下一个引号为止的字符串。
fn lc62_str_field(rec : String, key : String) -> String raise {
  let at = match rec.find(key) {
    Some(i) => i + key.length()
    None => abort("lc62: 字段 " + key + " 缺失")
  }
  let after = rec.substring(start=at)
  match after.find("\"") {
    Some(c) => after.substring(start=0, end=c)
    None => abort("lc62: 字段 " + key + " 未闭合")
  }
}

///|
fn lc62_int(text : String) -> Int32 {
  let mut i = 0
  let mut neg = false
  if text.length() > 0 && text[0] == '-' {
    neg = true
    i = 1
  }
  let mut v = 0
  while i < text.length() {
    v = v * 10 + (text[i].to_int() - 48)
    i = i + 1
  }
  if neg {
    -v
  } else {
    v
  }
}

///|
/// 核心判据：**序列化出口**的 witness 子集重放必须仍违规。
///
/// 这条断言把 `json_violation` 的输出当成真正的输入再跑一次 `check`，
/// 因此它覆盖「内存里对、出口上错」这一类 —— 旧实现的
/// `audit_witness_replay_test.mbt` 只验内存里的 `v.ops`，正好漏掉这一格。
test "LC-62: 截断后的 JSON witness 重放必须仍违规（失败点 id 在末尾）" {
  let history = lc62_tail_fail()
  let cfg = @lib.CheckConfig::{
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let outcome = @lib.check(history, @lib.Register(@lib.register_model()), cfg)
  let violation = match outcome {
    @lib.Violation(v) => v
    _ => abort("LC-62: 301 操作历史应当被判违规")
  }
  // 前提：内存里的见证确实完整且违规（旧实现这一格是对的）
  assert_eq(violation.ops.length(), 301)
  // 出口：序列化后重放
  let json = json_violation(
    violation,
    history,
    "non-linearizable",
    @lib.Register(@lib.register_model()),
  )
  let emitted = lc62_parse_witness(json)
  assert_true(emitted.length() > 0)
  let replay = @lib.check(
    { operations: emitted, },
    @lib.Register(@lib.register_model()),
    cfg,
  )
  match replay {
    @lib.Violation(_) => ()
    @lib.Linearizable =>
      abort(
        "LC-62: 截断后的 witness 重放是 linearizable —— 序列化出口把「卡住的那条操作」切掉了，证据链不成立",
      )
    @lib.Unknown(reason) =>
      abort("LC-62: 截断后的 witness 重放没有结论：" + reason)
  }
}

///|
/// 对照：失败点 id 排在**最前**时，截断恰好保住了它，重放成立。
///
/// 两格只差一个 id，因此这条同时证明「缺陷的触发条件是失败点在
/// `v.ops` 里的位置」，而不是「截断本身必然坏」。
test "LC-62 对照: 失败点 id 在前时截断后的 witness 重放仍违规" {
  let history = lc62_head_fail()
  let cfg : @lib.CheckConfig = {
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let violation = match
    @lib.check(history, @lib.Register(@lib.register_model()), cfg) {
    @lib.Violation(v) => v
    _ => abort("LC-62: 301 操作历史应当被判违规")
  }
  let emitted = lc62_parse_witness(
    json_violation(
      violation,
      history,
      "non-linearizable",
      @lib.Register(@lib.register_model()),
    ),
  )
  let replay = @lib.check(
    { operations: emitted, },
    @lib.Register(@lib.register_model()),
    cfg,
  )
  match replay {
    @lib.Violation(_) => ()
    _ => abort("LC-62 对照: 失败点在前的历史重放不该失败")
  }
}
