// ============================================================================
// bench/main.mbt — 基准驱动程序
//
// 目的：给「热路径」一个**可重复、与机器速度脱钩的量纲**。
//
// 每个格子只测**一个** API 的墙钟时间，输入由 (model, processes, ops,
// concurrency, seed, kind) 完全决定 —— 同一份输入在任何机器上都是同一份历史，
// 于是「改前 / 改后」是同一输入上的两个数，不是两次不同负载的平均。
//
// **只计时被测 API**：结论（verdict）在计时之外单独算一次。旧版把
// `check` 塞进 visualize 的循环里，于是 100k 进程那一格测到的是 check 的
// 5.1 s，visualize 自己的成本被完全掩盖 —— 那不是「visualize 慢」，是量错了。
//
// 用法：
//   bench <mode> <model> <processes> <ops> <conc_x100> <seed> <reps> <kind>
//
//   mode  = check | minimize | minimize_process | visualize
//   kind  = consistent | random | inject
//
// 输出一行 CSV，字段顺序固定：
//   mode,model,processes,ops,conc,seed,kind,reps,hist_ops,total_ms,per_iter_ms,verdict,size
//
// `per_iter_ms` 是唯一跨格子可比的列；`size` 是被测 API 的产出规模
// （check/minimize = 见证条数，visualize = 渲染出的字节数）。
// ============================================================================

///|
fn bench_arg(argv : Array[String], i : Int32, fallback : String) -> String {
  if i < argv.length() {
    argv[i]
  } else {
    fallback
  }
}

///|
fn bench_int(argv : Array[String], i : Int32, fallback : Int32) -> Int32 {
  let s = bench_arg(argv, i, "")
  if s.length() == 0 {
    return fallback
  }
  let mut acc = 0
  let mut neg = false
  let mut k = 0
  if s[0] == '-' {
    neg = true
    k = 1
  }
  while k < s.length() {
    let c = s[k]
    if c < '0' || c > '9' {
      return fallback
    }
    acc = acc * 10 + (c.to_int() - '0'.to_int())
    k = k + 1
  }
  if neg {
    -acc
  } else {
    acc
  }
}

///|
fn bench_conc(x100 : Int32) -> Double {
  x100.to_double() / 100.0
}

///|
fn bench_verdict_text(outcome : @lib.CheckOutcome) -> String {
  match outcome {
    @lib.Linearizable => "linearizable"
    @lib.Violation(_) => "non-linearizable"
    @lib.Unknown(_) => "unknown"
  }
}

///|
fn bench_build_history(
  model : @lib.AnyModel,
  cfg : @lib.GenConfig,
  kind : String,
) -> @lib.History {
  if kind == "random" {
    @lib.generate_random(model, cfg)
  } else if kind == "inject" {
    @lib.inject_violation(@lib.generate_consistent(model, cfg), model, cfg.seed)
  } else if kind == "bad_serial" {
    // 确定性的 n 条见证：n-1 条串行 Write(k)，末尾一条读到初值 0。
    // 串行 ⇒ check 的最长一致前缀就是前 n-1 条，见证 = 整份历史（n 条）——
    // 这正是 ddmin 的最坏起点形状，也是 Lead 实测 100/200/400 条
    // → 2.8 / 36.1 / 388.3 s 的那一族输入。
    bench_bad_serial(cfg.ops_per_process * cfg.processes)
  } else if kind == "bad_isolated" {
    // **k² 最坏情形**：counter 模型下 n 条**递减**的 Write，每一条相对初始
    // 状态都孤立非法（单调计数器拒绝回退），于是 `explainable_trace` 的
    // 第二趟必须为**每一条**找同伴 → k 个操作 × k 个同伴 = k² 次 `pair_status`，
    // 每次是一次完整 check。这是 `minimize` 超线性的主来源。
    bench_bad_isolated(cfg.ops_per_process * cfg.processes)
  } else {
    @lib.generate_consistent(model, cfg)
  }
}

///|
/// n 条递减 Write（counter 上每条都孤立非法）+ 一条串行排布的初始 Read。
fn bench_bad_isolated(n : Int32) -> @lib.History {
  let history = @lib.History::new()
  let total = if n < 3 { 3 } else { n }
  let mut i = 0
  while i < total {
    history.add(@lib.Operation::{
      id: i,
      process: 0,
      kind: @lib.Write(total * 2 - i),
      result: @lib.Ok,
      start: (i * 3).to_int64(),
      end: (i * 3 + 2).to_int64(),
    })
    i = i + 1
  }
  history
}

///|
fn bench_bad_serial(n : Int32) -> @lib.History {
  let history = @lib.History::new()
  let total = if n < 2 { 2 } else { n }
  let mut i = 0
  while i < total - 1 {
    history.add(@lib.Operation::{
      id: i,
      process: 0,
      kind: @lib.Write(i + 1),
      result: @lib.Ok,
      start: (i * 3).to_int64(),
      end: (i * 3 + 2).to_int64(),
    })
    i = i + 1
  }
  let t = ((total - 1) * 3).to_int64()
  history.add(@lib.Operation::{
    id: total - 1,
    process: 0,
    kind: @lib.Read,
    result: @lib.Value(0),
    start: t,
    end: t + 2L,
  })
  history
}

///|
fn main {
  let argv = @env.args()
  // js 后端把解释器算进 argv（见 cmd/lincheck/main.mbt 的同名处理）
  let base = if argv.length() > 0 && argv[0].has_suffix(".js") { 1 } else { 0 }
  let mode = bench_arg(argv, base + 1, "check")
  let model_name = bench_arg(argv, base + 2, "register")
  let processes = bench_int(argv, base + 3, 3)
  let ops = bench_int(argv, base + 4, 10)
  let conc_x100 = bench_int(argv, base + 5, 50)
  let seed = bench_int(argv, base + 6, 42)
  let reps = bench_int(argv, base + 7, 1)
  let kind = bench_arg(argv, base + 8, "consistent")
  let model = match @lib.model_by_name(model_name) {
    Some(m) => m
    None => {
      println("bad model: \{model_name}")
      return
    }
  }
  let cfg : @lib.GenConfig = {
    processes,
    ops_per_process: ops,
    seed,
    concurrency: bench_conc(conc_x100),
  }
  let history = bench_build_history(model, cfg, kind)
  let hist_ops = history.length()
  let cc = @lib.CheckConfig::default()
  // 结论在计时之外单独算一次：它是**输入**的属性，不该混进被测 API 的时间里。
  let outcome = @lib.check(history, model, cc)
  // 预热：把首次分配的代价挪出计时窗口（不改变被测函数的语义）。
  let mut size = 0
  if mode == "minimize" {
    size = bench_one_minimize(history, model, cc)
  } else if mode == "minimize_process" {
    size = @lib.minimize_by_process(history, model).ops.length()
  } else if mode == "visualize" {
    size = @lib.render_timeline(history).length()
  } else {
    size = bench_one_check_size(history, model, cc)
  }
  let t0 = @env.now()
  let mut r = 0
  while r < reps {
    if mode == "minimize" || mode == "minimize_stats" {
      size = bench_one_minimize(history, model, cc)
    } else if mode == "minimize_process" {
      size = @lib.minimize_by_process(history, model).ops.length()
    } else if mode == "visualize" {
      size = @lib.render_timeline(history).length()
    } else {
      size = bench_one_check_size(history, model, cc)
    }
    r = r + 1
  }
  let total_ms = (@env.now() - t0).to_double()
  let per_iter = total_ms / reps.to_double()
  // 诊断列（只在 `minimize_stats` 模式下非零）：可解释性守卫与 ddmin 的判定次数。
  let mut probe_note = ""
  if mode == "minimize_stats" {
    @lib.reset_minimize_counters()
    size = bench_one_minimize(history, model, cc)
    let (illegal, pair) = @lib.explain_probe_counts()
    let cands = @lib.ddmin_candidate_count()
    probe_note = ",\{illegal},\{pair},\{cands}"
  }
  println(
    "\{mode},\{model_name},\{processes},\{ops},\{conc_x100},\{seed},\{kind},\{reps},\{hist_ops},\{total_ms},\{per_iter},\{bench_verdict_text(outcome)},\{size}\{probe_note}",
  )
}

///|
/// `check` 的产出规模：见证条数（合法历史为 0）。这一句本身也是被测成本的一部分。
fn bench_one_check_size(
  history : @lib.History,
  model : @lib.AnyModel,
  cc : @lib.CheckConfig,
) -> Int32 {
  match @lib.check(history, model, cc) {
    @lib.Violation(v) => v.ops.length()
    _ => 0
  }
}

///|
/// `minimize` 的产出规模：最小见证条数。
fn bench_one_minimize(
  history : @lib.History,
  model : @lib.AnyModel,
  cc : @lib.CheckConfig,
) -> Int32 {
  match @lib.minimize_outcome(history, model, cc) {
    @lib.MinViolation(v) => v.ops.length()
    _ => 0
  }
}
