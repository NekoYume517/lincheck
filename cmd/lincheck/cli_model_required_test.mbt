// cli_model_required_test.mbt — LC-56（2026-11-30 第 37 轮）
//
// ## 缺陷
//
// `default_cli` 把 `model` 的默认值写成 `"register"`，而 `require_model` 只
// 对**拼错的模型名**报用法错误（exit 2），对**完全没写 `--model`** 的情形
// 静默沿用 `register`。于是：
//
// ```text
// lincheck check --history queue.jsonl            # 忘写 --model
// → ✗ NON-LINEARIZABLE（模型 register），exit 1
//   「判定：这是数据不一致，不是并发竞态。搜索在 depth 0 就卡住……请先检查
//    历史的初值假设或采样结果本身」
// lincheck check --history queue.jsonl --model queue
// → ✓ LINEARIZABLE，exit 0
// ```
//
// 同一份历史，只因少写一个参数，就从「合法」翻成「违规」，并且给出**一整套
// 言之凿凿的错误诊断**（指控用户的采样结果坏了）。这是最坏的一类误导：
// 用户会照着错误诊断去查一个根本不存在的 bug。
//
// 对照 `--history`：`load_history` 在路径为空时 `raise Failure("缺少 --history")`
// → exit 2。`--model` 是同一级别的必填参数，却没有这条守卫 —— 两个必填参数
// 口径不一致本身就是缺陷证据。
//
// ## 修法
//
// 在 `run()` 里，`validate_flags` 之后、进入各子命令之前，要求命令行上**出现过**
// `--model`（`cli.used` 记录实际出现过的参数名）。没出现过 → `用法错误: 缺少
// --model` + exit 2。`default_cli` 的 `"register"` 保留（作为结构化默认值），
// 但不再能被「未指定」走到。
//
// ## 判据
//
// 下面前两条断言「缺 --model → exit 2 且诊断点名 --model」；后三条是正向对照
// （给了 --model 仍然正常），防止把「所有调用都拒掉」当成修好。

///|
test "LC-56: 缺 --model 的 check 必须 exit 2（不得静默沿用 register）" {
  let dir = "_build/lincheck_lc56"
  let path = dir + "/queue_two.jsonl"
  // 一份 queue 历史：Append(1) → Pop = Value(1)。
  // 用 register 模型看是「Append 在寄存器上不可能」→ 误判违规（旧行为 exit 1）。
  let text = "{\"id\":0,\"process\":0,\"kind\":{\"tag\":\"Append\",\"value\":1},\"result\":{\"tag\":\"Ok\"},\"start\":0,\"end\":2}\n" +
    "{\"id\":1,\"process\":0,\"kind\":{\"tag\":\"Pop\"},\"result\":{\"tag\":\"Value\",\"value\":1},\"start\":3,\"end\":5}\n"
  let ok = try {
    if !@fs.path_exists(dir) {
      @fs.create_dir(dir)
    }
    @fs.write_string_to_file(path, text)
    true
  } catch {
    _ => false
  }
  if !ok {
    fail("夹具写入失败")
  }
  // 缺 --model：必须判为用法错误。
  inspect(run(["lincheck", "check", "--history", path]), content="2")
  // 正向对照：显式给 --model queue 是合法历史 → exit 0。
  inspect(
    run(["lincheck", "check", "--history", path, "--model", "queue"]),
    content="0",
  )
}

///|
test "LC-56: 缺 --model 的 minimize / visualize / gen / selfcheck 一律 exit 2" {
  let dir = "_build/lincheck_lc56"
  let path = dir + "/reg_bad.jsonl"
  let text = "{\"id\":0,\"process\":0,\"kind\":{\"tag\":\"Write\",\"value\":1},\"result\":{\"tag\":\"Ok\"},\"start\":0,\"end\":10}\n" +
    "{\"id\":1,\"process\":1,\"kind\":{\"tag\":\"Write\",\"value\":2},\"result\":{\"tag\":\"Ok\"},\"start\":12,\"end\":20}\n" +
    "{\"id\":2,\"process\":2,\"kind\":{\"tag\":\"Read\"},\"result\":{\"tag\":\"Value\",\"value\":1},\"start\":30,\"end\":40}\n"
  let ok = try {
    if !@fs.path_exists(dir) {
      @fs.create_dir(dir)
    }
    @fs.write_string_to_file(path, text)
    true
  } catch {
    _ => false
  }
  if !ok {
    fail("夹具写入失败")
  }
  // 四个接受 --model 的子命令，缺 --model 全部是用法错误。
  inspect(run(["lincheck", "minimize", "--history", path]), content="2")
  inspect(run(["lincheck", "visualize", "--history", path]), content="2")
  inspect(
    run(["lincheck", "gen", "--processes", "2", "--ops", "3"]),
    content="2",
  )
  inspect(run(["lincheck", "selfcheck", "--seeds", "3"]), content="2")
}

///|
test "LC-56: 逐个子命令的 required 参数判定（纯函数，锁文案与集合）" {
  // 缺 --model，缺什么都要点名 --model。
  inspect(missing_required_flag("check", []), content="--model")
  inspect(missing_required_flag("check", ["--history"]), content="--model")
  inspect(missing_required_flag("check", ["--history", "--model"]), content="")
  // check/minimize/visualize 额外要求 --history。
  inspect(missing_required_flag("check", ["--model"]), content="--history")
  inspect(missing_required_flag("minimize", ["--model"]), content="--history")
  inspect(missing_required_flag("visualize", ["--model"]), content="--history")
  // gen / selfcheck 只要求 --model。
  inspect(missing_required_flag("gen", ["--model"]), content="")
  inspect(missing_required_flag("selfcheck", ["--model"]), content="")
  // 全给了 → 不缺点名的参数。
  inspect(
    missing_required_flag("check", ["--history", "--model", "--json"]),
    content="",
  )
}
