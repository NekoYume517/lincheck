///|
test "order_facts exact duplicate records have zero strict time constraints" {
  let op : Operation = {
    id: 7,
    process: 0,
    kind: Write(1),
    result: Ok,
    start: 0L,
    end: 1L,
  }
  let ops : Array[Operation] = []
  for _ in 0..<143 {
    ops.push(op)
  }
  let output = order_facts(ops)
  assert_true(output.contains("该子集实际共有 0 条时间约束"))
}
