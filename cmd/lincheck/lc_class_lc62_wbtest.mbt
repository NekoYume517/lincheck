// ============================================================================
// LC-62 的**类**：见证截断 × 每个尺寸 × 每个失败点位置
//
// ## 缺陷形态
//
// `@lib.Violation.ops` 是「最长一致前缀 + 卡住的那条操作」，按 **id 升序**组装。
// `@lib.check --json` 的 `witness` 数组序列化时取 `v.ops` 的**前 200 条**
// （`WITNESS_MAX_ENTRIES`）。于是当见证超过 200 条、而**卡住那条**的 id
// 恰好排在前 200 名之后时，序列化出去的子集只包含前缀的一部分，**不包含**
// 让历史不成立的那条操作。
//
// 那条前缀本身是**线性一致**的 —— 下游把 `witness` 拿去重放会得到
// `linearizable`，与同一条 JSON 里的 `"verdict":"non-linearizable"` 直接矛盾。
//
// ## 为什么必须参数化两个维度
//
// 原用例只测 `n = 301` 且 `fail_rank ∈ {0, 300}`（头、尾两格）。缺陷的触发
// 条件是 `fail_rank >= WITNESS_MAX_ENTRIES` —— 那是**一整条带**，不是两个点。
// 而「截断尺寸」也不止 200：`witness_shown` 可以是任何值（换位、不截断、
// 退回不截断三条分支）。
//
// ## oracle
//
// 把 `json_violation` 的输出当成真正的输入再跑一次 `@lib.check`。这与下游脚本做的
// 事完全相同，且与序列化实现没有共享逻辑。
// ============================================================================

///|
/// 造一份「见证 n 条、失败点（读到不存在的值）的 id 排在第 `fail_rank` 位」的历史。
///
/// `n - 1` 条严格串行的写（值 1..n-1），外加一条读到 999 的读。读在全部写之后
/// 开始 ⇒ 最长一致前缀 = 全部写，失败点 = 那条读。
///
/// `fail_rank` 决定读的 **id**：`v.ops` 按 id 升序，所以失败点在 `v.ops` 里的
/// 下标就是 `fail_rank`。
fn lc_class_witness_fixture(n : Int32, fail_rank : Int32) -> @lib.History {
  let ops : Array[@lib.Operation] = []
  let mut i = 0
  let mut id = 0
  while i < n - 1 {
    if id == fail_rank {
      id = id + 1
    }
    ops.push(@lib.Operation::{
      id,
      process: 0,
      kind: @lib.Write(i + 1),
      result: @lib.Ok,
      start: i.to_int64() * 2L,
      end: i.to_int64() * 2L + 1L,
    })
    id = id + 1
    i = i + 1
  }
  ops.push(@lib.Operation::{
    id: fail_rank,
    process: 1,
    kind: @lib.Read,
    result: @lib.Value(999),
    start: (n * 2).to_int64(),
    end: (n * 2 + 1).to_int64(),
  })
  { operations: ops, }
}

///|
/// 从 `json_violation` 的 `witness` 数组里把操作解析回来（把出口当输入）。
fn lc_class_parse_witness(json : String) -> Array[@lib.Operation] raise {
  let ops : Array[@lib.Operation] = []
  let open = match json.find("\"witness\":[") {
    Some(i) => i + 11
    None => abort("lc62 类: 输出里没有 witness 数组")
  }
  let body = json.substring(start=open)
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
  // 按 `"}{"` 切**记录**是不可靠的：`witness` 每条记录内部就有 `}`（例如
  // `"op":"Value(999)"` 之后的 `,"start":…`），只要一条记录的字段里出现
  // `}` 就会切错。改为按 `"id":` 的出现位置切 —— 每条记录恰有一个 `id` 键，
  // 且它是记录的第一个字段（`json_violation` 的字段顺序固定）。
  let marks : Array[Int32] = []
  let mut from = 0
  while from < inner.length() {
    match inner.substring(start=from).find("\"id\":") {
      Some(off) => {
        marks.push(from + off)
        from = from + off + 5
      }
      None => from = inner.length()
    }
  }
  let records : Array[String] = []
  for k, at in marks {
    // 记录从 at 之前最近的 `{` 开始
    let mut start = at
    while start > 0 && inner[start] != '{' {
      start = start - 1
    }
    let stop = if k + 1 < marks.length() {
      // 下一条记录的 `{` 之前
      let mut e = marks[k + 1]
      while e > start && inner[e] != '{' {
        e = e - 1
      }
      e
    } else {
      inner.length()
    }
    records.push(inner.substring(start~, end=stop))
  }
  for rec in records {
    let mut r = rec.trim().to_owned()
    if r.has_prefix("{") {
      r = r.substring(start=1)
    }
    if r.has_suffix("}") {
      r = r.substring(start=0, end=r.length() - 1)
    }
    if r.has_suffix(",") {
      r = r.substring(start=0, end=r.length() - 1)
    }
    let label = lc_class_str_field(r, "\"op\":\"")
    let rlabel = lc_class_str_field(r, "\"result\":\"")
    let kind = if label == "R" {
      @lib.Read
    } else if label.has_prefix("W=") {
      @lib.Write(lc_class_int(label.substring(start=2)))
    } else {
      abort("lc62 类: 未知 op 标签 " + label)
    }
    let result = if rlabel == "Ok" {
      @lib.Ok
    } else if rlabel.has_prefix("Value(") {
      @lib.Value(
        lc_class_int(rlabel.substring(start=6, end=rlabel.length() - 1)),
      )
    } else {
      abort("lc62 类: 未知 result 标签 " + rlabel)
    }
    ops.push(@lib.Operation::{
      id: lc_class_int_field(r, "\"id\":"),
      process: lc_class_int_field(r, "\"process\":"),
      kind,
      result,
      start: lc_class_int_field(r, "\"start\":").to_int64(),
      end: lc_class_int_field(r, "\"end\":").to_int64(),
    })
  }
  ops
}

///|
fn lc_class_int_field(rec : String, key : String) -> Int32 {
  let at = match rec.find(key) {
    Some(i) => i + key.length()
    None => abort("lc62 类: 字段 " + key + " 缺失")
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
    abort("lc62 类: 字段 " + key + " 不是整数")
  }
  if neg {
    -v
  } else {
    v
  }
}

///|
fn lc_class_str_field(rec : String, key : String) -> String raise {
  let at = match rec.find(key) {
    Some(i) => i + key.length()
    None => abort("lc62 类: 字段 " + key + " 缺失")
  }
  let after = rec.substring(start=at)
  match after.find("\"") {
    Some(c) => after.substring(start=0, end=c)
    None => abort("lc62 类: 字段 " + key + " 未闭合")
  }
}

///|
fn lc_class_int(text : String) -> Int32 {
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
/// **LC-62 类级判据**：对**每一个见证规模** n 与**每一个失败点位置**
/// `fail_rank`，`json_violation` 输出的 `witness` 子集重放都必须仍违规。
///
/// 覆盖：
/// - `n ∈ {2, 3, 199, 200, 201, 250, 301}` —— 「远小于上界」「恰好等于」
///   「刚过」「远超」四档；
/// - `fail_rank ∈ 0..n-1` **全部取值** —— 失败点在 `v.ops` 的每一个位置。
///
/// 规模：Σn = 1256 个格子，每格一次 `@lib.check` + 一次重放。
test "LC-62 类: 每一个见证规模 × 每一个失败点位置，截断后的 witness 重放仍违规" {
  let cfg : @lib.CheckConfig = {
    time_budget_ms: 0,
    max_states: 200_000,
    allow_unknown_results: false,
  }
  let model : @lib.AnyModel = @lib.Register(@lib.register_model())
  let mut cells = 0
  for n in [2, 3, 199, 200, 201, 250, 301] {
    let mut fail_rank = 0
    while fail_rank < n {
      let history = lc_class_witness_fixture(n, fail_rank)
      let violation = match @lib.check(history, model, cfg) {
        @lib.Violation(v) => v
        _ =>
          abort(
            "LC-62 类: n=\{n} fail_rank=\{fail_rank} 的历史应当被判违规",
          )
      }
      assert_eq(violation.ops.length(), n)
      let json = json_violation(violation, history, "non-linearizable", model)
      let emitted = lc_class_parse_witness(json)
      assert_true(emitted.length() > 0)
      match @lib.check({ operations: emitted, }, model, cfg) {
        @lib.Violation(_) => ()
        @lib.Linearizable =>
          abort(
            "LC-62 类: n=\{n} fail_rank=\{fail_rank} 的截断 witness 重放是 linearizable —— 出口把「卡住的那条」切掉了（输出 \{emitted.length()} 条）",
          )
        @lib.Unknown(reason) =>
          abort(
            "LC-62 类: n=\{n} fail_rank=\{fail_rank} 重放无结论：\{reason}",
          )
      }
      cells = cells + 1
      fail_rank = fail_rank + 1
    }
  }
  // 哨兵：规模必须恰是 Σn = 2+3+199+200+201+250+301 = 1156。
  //
  // 写死这个数（而不是随便一个大数）是为了让「有人悄悄删掉一个 n」立刻变红：
  // 覆盖带少一档，类级判据就重新变成抽样。
  assert_eq(cells, 1156)
}
