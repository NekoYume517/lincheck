// ============================================================================
// LC-53 —— 「没搜完」与「不存在」必须在类型与输出上分开
//
// **本文件由脚本生成，不要手改。**
// 生成脚本（仓库外）：
//   D:\code\moonbit\audit\2026-11-29-round35\lincheck-oracle\oracle.py
// 复现：python 上述脚本，然后 `cd D:\code\moonbit\lincheck && moon fmt`
//
// 历史 201 条：前 200 条串行且线性一致，最后一条 Read->5 永远不可能是 5。
// oracle 用「201 选 2」的穷举证明池里存在一对合法见证（下标 0 与 2）：
//   W=1 [0,1] 与 R->0 [4,5]（写先完成却读到旧值；R->0 单看是合法读）。
// 但当前搜索的三层都被 cap 跳过（201 > 48 / 14 / 200），于是返回 None。
// 旧实现据此报 NoWitness —— 声称「不存在合格见证」，与上面的存在性矛盾；
// 正确结语是 Inconclusive（API.md §4：探针耗尽/未穷尽不得报 NoWitness）。
//
// 另一条对照把 `NoWitness` 的**可声明边界**钉住：4 条池没有见证，但实现只枚举
// 2/3 元、4 元层没覆盖 → Inconclusive；2 条池的 2 元枚举就是全部候选 → NoWitness。
// 边界（provable none）只在 pool < min_witness，或 min_witness ∈ {2,3} 且
// pool <= 3 时成立（minimize.mbt 的 witness_search_exhaustive）。
//
// 依赖 `lc52_minimize_oracle_test.mbt` 里的 lc52_* 助手（同包白盒）。
// ============================================================================

///|
test "LC-53 oracle: 全量历史报「没找到」时，剪掉一条就出见证（搜索未穷尽 != 不存在）" {
  let ops : Array[Operation] = [
    lc52_op(0, 0, Write(1), Ok, 0L, 1L),
    lc52_op(1, 1, Write(0), Ok, 2L, 3L),
    lc52_op(2, 2, Read, Value(0), 4L, 5L),
    lc52_op(3, 0, Write(1), Ok, 6L, 7L),
    lc52_op(4, 1, Read, Value(1), 8L, 9L),
    lc52_op(5, 2, Write(2), Ok, 10L, 11L),
    lc52_op(6, 0, Read, Value(2), 12L, 13L),
    lc52_op(7, 1, Write(1), Ok, 14L, 15L),
    lc52_op(8, 2, Read, Value(1), 16L, 17L),
    lc52_op(9, 0, Write(2), Ok, 18L, 19L),
    lc52_op(10, 1, Read, Value(2), 20L, 21L),
    lc52_op(11, 2, Write(1), Ok, 22L, 23L),
    lc52_op(12, 0, Read, Value(1), 24L, 25L),
    lc52_op(13, 1, Write(2), Ok, 26L, 27L),
    lc52_op(14, 2, Read, Value(2), 28L, 29L),
    lc52_op(15, 0, Write(1), Ok, 30L, 31L),
    lc52_op(16, 1, Read, Value(1), 32L, 33L),
    lc52_op(17, 2, Write(2), Ok, 34L, 35L),
    lc52_op(18, 0, Read, Value(2), 36L, 37L),
    lc52_op(19, 1, Write(1), Ok, 38L, 39L),
    lc52_op(20, 2, Read, Value(1), 40L, 41L),
    lc52_op(21, 0, Write(2), Ok, 42L, 43L),
    lc52_op(22, 1, Read, Value(2), 44L, 45L),
    lc52_op(23, 2, Write(1), Ok, 46L, 47L),
    lc52_op(24, 0, Read, Value(1), 48L, 49L),
    lc52_op(25, 1, Write(2), Ok, 50L, 51L),
    lc52_op(26, 2, Read, Value(2), 52L, 53L),
    lc52_op(27, 0, Write(1), Ok, 54L, 55L),
    lc52_op(28, 1, Read, Value(1), 56L, 57L),
    lc52_op(29, 2, Write(2), Ok, 58L, 59L),
    lc52_op(30, 0, Read, Value(2), 60L, 61L),
    lc52_op(31, 1, Write(1), Ok, 62L, 63L),
    lc52_op(32, 2, Read, Value(1), 64L, 65L),
    lc52_op(33, 0, Write(2), Ok, 66L, 67L),
    lc52_op(34, 1, Read, Value(2), 68L, 69L),
    lc52_op(35, 2, Write(1), Ok, 70L, 71L),
    lc52_op(36, 0, Read, Value(1), 72L, 73L),
    lc52_op(37, 1, Write(2), Ok, 74L, 75L),
    lc52_op(38, 2, Read, Value(2), 76L, 77L),
    lc52_op(39, 0, Write(1), Ok, 78L, 79L),
    lc52_op(40, 1, Read, Value(1), 80L, 81L),
    lc52_op(41, 2, Write(2), Ok, 82L, 83L),
    lc52_op(42, 0, Read, Value(2), 84L, 85L),
    lc52_op(43, 1, Write(1), Ok, 86L, 87L),
    lc52_op(44, 2, Read, Value(1), 88L, 89L),
    lc52_op(45, 0, Write(2), Ok, 90L, 91L),
    lc52_op(46, 1, Read, Value(2), 92L, 93L),
    lc52_op(47, 2, Write(1), Ok, 94L, 95L),
    lc52_op(48, 0, Read, Value(1), 96L, 97L),
    lc52_op(49, 1, Write(2), Ok, 98L, 99L),
    lc52_op(50, 2, Read, Value(2), 100L, 101L),
    lc52_op(51, 0, Write(1), Ok, 102L, 103L),
    lc52_op(52, 1, Read, Value(1), 104L, 105L),
    lc52_op(53, 2, Write(2), Ok, 106L, 107L),
    lc52_op(54, 0, Read, Value(2), 108L, 109L),
    lc52_op(55, 1, Write(1), Ok, 110L, 111L),
    lc52_op(56, 2, Read, Value(1), 112L, 113L),
    lc52_op(57, 0, Write(2), Ok, 114L, 115L),
    lc52_op(58, 1, Read, Value(2), 116L, 117L),
    lc52_op(59, 2, Write(1), Ok, 118L, 119L),
    lc52_op(60, 0, Read, Value(1), 120L, 121L),
    lc52_op(61, 1, Write(2), Ok, 122L, 123L),
    lc52_op(62, 2, Read, Value(2), 124L, 125L),
    lc52_op(63, 0, Write(1), Ok, 126L, 127L),
    lc52_op(64, 1, Read, Value(1), 128L, 129L),
    lc52_op(65, 2, Write(2), Ok, 130L, 131L),
    lc52_op(66, 0, Read, Value(2), 132L, 133L),
    lc52_op(67, 1, Write(1), Ok, 134L, 135L),
    lc52_op(68, 2, Read, Value(1), 136L, 137L),
    lc52_op(69, 0, Write(2), Ok, 138L, 139L),
    lc52_op(70, 1, Read, Value(2), 140L, 141L),
    lc52_op(71, 2, Write(1), Ok, 142L, 143L),
    lc52_op(72, 0, Read, Value(1), 144L, 145L),
    lc52_op(73, 1, Write(2), Ok, 146L, 147L),
    lc52_op(74, 2, Read, Value(2), 148L, 149L),
    lc52_op(75, 0, Write(1), Ok, 150L, 151L),
    lc52_op(76, 1, Read, Value(1), 152L, 153L),
    lc52_op(77, 2, Write(2), Ok, 154L, 155L),
    lc52_op(78, 0, Read, Value(2), 156L, 157L),
    lc52_op(79, 1, Write(1), Ok, 158L, 159L),
    lc52_op(80, 2, Read, Value(1), 160L, 161L),
    lc52_op(81, 0, Write(2), Ok, 162L, 163L),
    lc52_op(82, 1, Read, Value(2), 164L, 165L),
    lc52_op(83, 2, Write(1), Ok, 166L, 167L),
    lc52_op(84, 0, Read, Value(1), 168L, 169L),
    lc52_op(85, 1, Write(2), Ok, 170L, 171L),
    lc52_op(86, 2, Read, Value(2), 172L, 173L),
    lc52_op(87, 0, Write(1), Ok, 174L, 175L),
    lc52_op(88, 1, Read, Value(1), 176L, 177L),
    lc52_op(89, 2, Write(2), Ok, 178L, 179L),
    lc52_op(90, 0, Read, Value(2), 180L, 181L),
    lc52_op(91, 1, Write(1), Ok, 182L, 183L),
    lc52_op(92, 2, Read, Value(1), 184L, 185L),
    lc52_op(93, 0, Write(2), Ok, 186L, 187L),
    lc52_op(94, 1, Read, Value(2), 188L, 189L),
    lc52_op(95, 2, Write(1), Ok, 190L, 191L),
    lc52_op(96, 0, Read, Value(1), 192L, 193L),
    lc52_op(97, 1, Write(2), Ok, 194L, 195L),
    lc52_op(98, 2, Read, Value(2), 196L, 197L),
    lc52_op(99, 0, Write(1), Ok, 198L, 199L),
    lc52_op(100, 1, Read, Value(1), 200L, 201L),
    lc52_op(101, 2, Write(2), Ok, 202L, 203L),
    lc52_op(102, 0, Read, Value(2), 204L, 205L),
    lc52_op(103, 1, Write(1), Ok, 206L, 207L),
    lc52_op(104, 2, Read, Value(1), 208L, 209L),
    lc52_op(105, 0, Write(2), Ok, 210L, 211L),
    lc52_op(106, 1, Read, Value(2), 212L, 213L),
    lc52_op(107, 2, Write(1), Ok, 214L, 215L),
    lc52_op(108, 0, Read, Value(1), 216L, 217L),
    lc52_op(109, 1, Write(2), Ok, 218L, 219L),
    lc52_op(110, 2, Read, Value(2), 220L, 221L),
    lc52_op(111, 0, Write(1), Ok, 222L, 223L),
    lc52_op(112, 1, Read, Value(1), 224L, 225L),
    lc52_op(113, 2, Write(2), Ok, 226L, 227L),
    lc52_op(114, 0, Read, Value(2), 228L, 229L),
    lc52_op(115, 1, Write(1), Ok, 230L, 231L),
    lc52_op(116, 2, Read, Value(1), 232L, 233L),
    lc52_op(117, 0, Write(2), Ok, 234L, 235L),
    lc52_op(118, 1, Read, Value(2), 236L, 237L),
    lc52_op(119, 2, Write(1), Ok, 238L, 239L),
    lc52_op(120, 0, Read, Value(1), 240L, 241L),
    lc52_op(121, 1, Write(2), Ok, 242L, 243L),
    lc52_op(122, 2, Read, Value(2), 244L, 245L),
    lc52_op(123, 0, Write(1), Ok, 246L, 247L),
    lc52_op(124, 1, Read, Value(1), 248L, 249L),
    lc52_op(125, 2, Write(2), Ok, 250L, 251L),
    lc52_op(126, 0, Read, Value(2), 252L, 253L),
    lc52_op(127, 1, Write(1), Ok, 254L, 255L),
    lc52_op(128, 2, Read, Value(1), 256L, 257L),
    lc52_op(129, 0, Write(2), Ok, 258L, 259L),
    lc52_op(130, 1, Read, Value(2), 260L, 261L),
    lc52_op(131, 2, Write(1), Ok, 262L, 263L),
    lc52_op(132, 0, Read, Value(1), 264L, 265L),
    lc52_op(133, 1, Write(2), Ok, 266L, 267L),
    lc52_op(134, 2, Read, Value(2), 268L, 269L),
    lc52_op(135, 0, Write(1), Ok, 270L, 271L),
    lc52_op(136, 1, Read, Value(1), 272L, 273L),
    lc52_op(137, 2, Write(2), Ok, 274L, 275L),
    lc52_op(138, 0, Read, Value(2), 276L, 277L),
    lc52_op(139, 1, Write(1), Ok, 278L, 279L),
    lc52_op(140, 2, Read, Value(1), 280L, 281L),
    lc52_op(141, 0, Write(2), Ok, 282L, 283L),
    lc52_op(142, 1, Read, Value(2), 284L, 285L),
    lc52_op(143, 2, Write(1), Ok, 286L, 287L),
    lc52_op(144, 0, Read, Value(1), 288L, 289L),
    lc52_op(145, 1, Write(2), Ok, 290L, 291L),
    lc52_op(146, 2, Read, Value(2), 292L, 293L),
    lc52_op(147, 0, Write(1), Ok, 294L, 295L),
    lc52_op(148, 1, Read, Value(1), 296L, 297L),
    lc52_op(149, 2, Write(2), Ok, 298L, 299L),
    lc52_op(150, 0, Read, Value(2), 300L, 301L),
    lc52_op(151, 1, Write(1), Ok, 302L, 303L),
    lc52_op(152, 2, Read, Value(1), 304L, 305L),
    lc52_op(153, 0, Write(2), Ok, 306L, 307L),
    lc52_op(154, 1, Read, Value(2), 308L, 309L),
    lc52_op(155, 2, Write(1), Ok, 310L, 311L),
    lc52_op(156, 0, Read, Value(1), 312L, 313L),
    lc52_op(157, 1, Write(2), Ok, 314L, 315L),
    lc52_op(158, 2, Read, Value(2), 316L, 317L),
    lc52_op(159, 0, Write(1), Ok, 318L, 319L),
    lc52_op(160, 1, Read, Value(1), 320L, 321L),
    lc52_op(161, 2, Write(2), Ok, 322L, 323L),
    lc52_op(162, 0, Read, Value(2), 324L, 325L),
    lc52_op(163, 1, Write(1), Ok, 326L, 327L),
    lc52_op(164, 2, Read, Value(1), 328L, 329L),
    lc52_op(165, 0, Write(2), Ok, 330L, 331L),
    lc52_op(166, 1, Read, Value(2), 332L, 333L),
    lc52_op(167, 2, Write(1), Ok, 334L, 335L),
    lc52_op(168, 0, Read, Value(1), 336L, 337L),
    lc52_op(169, 1, Write(2), Ok, 338L, 339L),
    lc52_op(170, 2, Read, Value(2), 340L, 341L),
    lc52_op(171, 0, Write(1), Ok, 342L, 343L),
    lc52_op(172, 1, Read, Value(1), 344L, 345L),
    lc52_op(173, 2, Write(2), Ok, 346L, 347L),
    lc52_op(174, 0, Read, Value(2), 348L, 349L),
    lc52_op(175, 1, Write(1), Ok, 350L, 351L),
    lc52_op(176, 2, Read, Value(1), 352L, 353L),
    lc52_op(177, 0, Write(2), Ok, 354L, 355L),
    lc52_op(178, 1, Read, Value(2), 356L, 357L),
    lc52_op(179, 2, Write(1), Ok, 358L, 359L),
    lc52_op(180, 0, Read, Value(1), 360L, 361L),
    lc52_op(181, 1, Write(2), Ok, 362L, 363L),
    lc52_op(182, 2, Read, Value(2), 364L, 365L),
    lc52_op(183, 0, Write(1), Ok, 366L, 367L),
    lc52_op(184, 1, Read, Value(1), 368L, 369L),
    lc52_op(185, 2, Write(2), Ok, 370L, 371L),
    lc52_op(186, 0, Read, Value(2), 372L, 373L),
    lc52_op(187, 1, Write(1), Ok, 374L, 375L),
    lc52_op(188, 2, Read, Value(1), 376L, 377L),
    lc52_op(189, 0, Write(2), Ok, 378L, 379L),
    lc52_op(190, 1, Read, Value(2), 380L, 381L),
    lc52_op(191, 2, Write(1), Ok, 382L, 383L),
    lc52_op(192, 0, Read, Value(1), 384L, 385L),
    lc52_op(193, 1, Write(2), Ok, 386L, 387L),
    lc52_op(194, 2, Read, Value(2), 388L, 389L),
    lc52_op(195, 0, Write(1), Ok, 390L, 391L),
    lc52_op(196, 1, Read, Value(1), 392L, 393L),
    lc52_op(197, 2, Write(2), Ok, 394L, 395L),
    lc52_op(198, 0, Read, Value(2), 396L, 397L),
    lc52_op(199, 1, Write(1), Ok, 398L, 399L),
    lc52_op(200, 0, Read, Value(5), 1000L, 1001L),
  ]
  let h = lc52_hist(ops)
  // 前提 1：整份历史确实违规
  assert_true(check_with(h, lc52_reg(), lc52_cfg()) is Violation(_))
  // 前提 2（oracle）：池里存在一对合法见证 —— 第 0 条与第 2 条
  let pair = [ops[0], ops[2]]
  assert_true(
    check_with(lc52_hist(pair), lc52_reg(), lc52_cfg()) is Violation(_),
  )
  assert_true(explainable(pair, lc52_reg(), lc52_cfg(), Expl::new()))
  // 正对照：同一份历史去掉第 1 条（W=0，正是它把 R->0 解释成合法）后，
  // 最小化能找到这对 2 条见证 —— 全量历史的「没找到」只可能是搜索受限。
  let reduced : Array[Operation] = []
  for op in ops {
    if op.id != 1 {
      reduced.push(op)
    }
  }
  match minimize_outcome(lc52_hist(reduced), lc52_reg(), lc52_cfg()) {
    MinViolation(v) => assert_eq(v.ops.length(), 2)
    _ => fail("剪掉 W=0 后必须能找到 2 条见证（正对照）")
  }
  // 全量历史：2 元枚举被 pool>48 跳过、3 元被 pool>14 跳过、整池 ddmin 被 pool>200 跳过 →
  // 只能给 Inconclusive；报 NoWitness 就是在声称「不存在合格见证」。
  match minimize_outcome(h, lc52_reg(), lc52_cfg()) {
    Inconclusive(reason) => assert_true(reason.length() > 0)
    _ => fail("搜索未穷尽时不得给出 NoWitness/MinViolation")
  }
}

///|
test "LC-53 oracle: NoWitness 只在穷尽规模上成立（4 条池未穷尽 vs 2 条池可穷尽）" {
  // 4 条：初始 0 上一条不可能成功的 Cas + 三条合法操作。oracle 枚举全部
  // 子集，没有 witness_ok；但实现只枚举 2/3 元，4 元子集没覆盖。
  let four = [
    lc52_op(0, 0, Cas(1, 2), Bool(true), 0L, 4L),
    lc52_op(1, 0, Write(0), Ok, 10L, 12L),
    lc52_op(2, 0, Read, Value(0), 20L, 22L),
    lc52_op(3, 0, Read, Value(0), 30L, 32L),
  ]
  assert_true(
    check_with(lc52_hist(four), lc52_reg(), lc52_cfg()) is Violation(_),
  )
  match minimize_outcome(lc52_hist(four), lc52_reg(), lc52_cfg()) {
    Inconclusive(_) => ()
    _ => fail("4 条池没穷尽 4 元层，不得报 NoWitness")
  }
  // 2 条：同样没有见证，但 2 元枚举就是全部候选 → 可以证明不存在。
  let two = [
    lc52_op(0, 0, Cas(1, 2), Bool(true), 0L, 4L),
    lc52_op(1, 0, Write(0), Ok, 10L, 12L),
  ]
  match minimize_outcome(lc52_hist(two), lc52_reg(), lc52_cfg()) {
    NoWitness => ()
    _ => fail("2 条池已穷尽，必须是 NoWitness")
  }
}
