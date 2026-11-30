///|
test "order_facts counts duplicate operation values as distinct positions" {
  let op : Operation = {
    id: 7,
    process: 0,
    kind: Write(1),
    result: Ok,
    start: 0L,
    end: 1L,
  }
  // Histories can contain exact duplicate records; order_facts must count by
  // positions rather than treating equal records as the same operation.
  let ops : Array[Operation] = []
  for _ in 0..<143 {
    ops.push(op)
  }
  let output = order_facts(ops)
  assert_true(
    output.contains("共 20306 对有向组合；已扫描 20000 对"),
  )
  assert_true(output.contains("该子集实际共有 0 条时间约束"))
}
