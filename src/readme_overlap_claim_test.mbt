// README 开头那个例子的真相（LC-55）。
//
// 旧 README 说「两次写重叠（[0,10] 与 [5,15]）之后读到 1 不可能」，但它自己
// 在算法一节又写着「重叠时读到 1 完全合法」—— 同一份文档两处相反。
// 代码的行为是：重叠写可以交换线性化点，读到 1 合法；写不重叠（10 < 12）时
// B 必然在 A 之后，读到 1 才是违例。这两条把文档钉回代码的行为。

///|
fn readme_claim_op(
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
test "README: 重叠写之后的读值 1 是合法的（旧文案说「不可能」）" {
  let h = History::{
    operations: [
      readme_claim_op(0, 0, Write(1), Ok, 0L, 10L),
      readme_claim_op(1, 1, Write(2), Ok, 5L, 15L),
      readme_claim_op(2, 0, Read, Value(1), 20L, 30L),
    ],
  }
  // 合法全序：B 的写 -> A 的写 -> 读；两次写重叠，交换线性化点即可。
  assert_true(
    check_with(h, register_model(), CheckConfig::default()) is Linearizable,
  )
}

///|
test "README: 写不重叠时读值 1 才是违例" {
  let h = History::{
    operations: [
      readme_claim_op(0, 0, Write(1), Ok, 0L, 10L),
      readme_claim_op(1, 1, Write(2), Ok, 12L, 20L),
      readme_claim_op(2, 0, Read, Value(1), 30L, 40L),
    ],
  }
  // 10 < 12：B 必然在 A 之后；读在两者之后，必须看到 2。
  assert_true(
    check_with(h, register_model(), CheckConfig::default()) is Violation(_),
  )
}
