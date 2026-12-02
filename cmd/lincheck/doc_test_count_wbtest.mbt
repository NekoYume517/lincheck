// 文档里引用的测试条数必须等于源码树里真实的 `test` 块数。
//
// 为什么补这条：其余四仓都有（bitnum 第 19 轮、ltcode LT39、recall RC-22-5、
// copybook CB-25），只有 lincheck 没有，于是 `docs/DEMO.md` 一直写着 347，
// 而实数是 363 —— 漂了 16 条，没有任何测试会红。买方/复审照着 DEMO 对数会
// 以为少了 16 条。
//
// 为什么放在 `cmd/lincheck` 而不是 `src/`：本仓的测试**全部**在 `src/`，
// 而 `src` 的 `moon.pkg` 不 import `moonbitlang/x/fs`（库刻意不依赖它，测试
// 也一条都不读文件）。为了锁一个文档数字给**已发布的库**加一个依赖，是不
// 划算的交易；`cmd` 包已经 import 了 fs，且 CWD 是仓库根，放这里不动任何
// 依赖面。
//
// 判据与 copybook / bitnum 同形：数 `test "…" {` 块，两种书写形态
// （`Total tests: N` 与 `# N 个测试`）都要认。

///|
/// 数一个目录下 `.mbt` 里第 0 列开头的 `test "` 块。
fn lc_dir_test_block_count(dir : String) -> Int32 raise {
  let mut total = 0
  for name in @fs.read_dir(dir) {
    if name.has_suffix(".mbt") {
      let text = @fs.read_file_to_string("\{dir}/\{name}")
      for line in text.split("\n") {
        if line.has_prefix("test \"") {
          total = total + 1
        }
      }
    }
  }
  total
}

///|
/// 测试分布在**两个包**里：`src/`（286 条）与 `cmd/lincheck/`（78 条）。
/// 第一版只数了 `src`，于是锁自己报「DEMO 写 363，树里 286」—— 它先抓到的
/// 是它自己的盲区。
fn lc_test_block_count() -> Int32 raise {
  lc_dir_test_block_count("src") + lc_dir_test_block_count("cmd/lincheck")
}

///|
/// 从 `from` 起读一段连续数字；没有数字返回 -1。
fn lc_leading_number(from : String) -> Int32 {
  let mut n = 0
  let mut any = false
  for ch in from.to_array() {
    if ch >= '0' && ch <= '9' {
      n = n * 10 + (ch.to_int() - '0'.to_int())
      any = true
    } else {
      break
    }
  }
  if any {
    n
  } else {
    -1
  }
}

///|
/// 从 `s` 尾部向前读一段连续数字（跳过尾随空白）；没有数字返回 -1。
fn lc_trailing_number(s : String) -> Int32 {
  let chars = s.to_array()
  let mut i = chars.length() - 1
  while i >= 0 && (chars[i] == ' ' || chars[i] == '\t') {
    i = i - 1
  }
  let end = i
  while i >= 0 && chars[i] >= '0' && chars[i] <= '9' {
    i = i - 1
  }
  if end <= i {
    return -1
  }
  let mut n = 0
  for k = i + 1; k <= end; k = k + 1 {
    n = n * 10 + (chars[k].to_int() - '0'.to_int())
  }
  n
}

///|
/// 文档里出现的每一处测试条数声明：`Total tests: N, …` 与 `# N 个测试`。
fn lc_quoted_totals(doc : String) -> Array[Int32] raise {
  let text = @fs.read_file_to_string(doc)
  let out : Array[Int32] = []
  for line in text.split("\n") {
    // `Total tests: N` 可能被行内前缀挡住（`docs/DEMO.md` §一 的
    // `预期：\`Total tests: 381, …\`` 就是这样）。旧实现只看行首，于是这一处
    // 从 381 起一直漂着却没有任何测试会红（LC-57）：锁必须在**任意位置**
    // 认出这一声明，否则「文档里的测试条数必须等于真实条数」就是空转。
    let line_text = line.to_owned()
    match line_text.find("Total tests:") {
      Some(idx) => {
        let after = line_text.substring(start=idx + 12).trim_start().to_owned()
        let n = lc_leading_number(after)
        if n >= 0 {
          out.push(n)
        }
      }
      None => ()
    }
    // 只认「紧邻」的当前态写法，不做关键词猜：
    //   1. `<任意前缀> # N 个测试`  —— `#`、数字、标记三者紧挨；
    //   2. `<数字> 测试全绿`         —— 数字紧挨标记；
    //   3. `<数字> 个全绿`           —— 数字 + 量词 + 标记（LC-54 补的第三种）。
    // 历史叙述（PLAN.md「截至 2026-11-10 是 217 个测试…」）三条都不满足。
    // 第一版按关键词猜（行里出现 `moon test` 就算），而那一行后半句恰好提到
    // 了 `moon test`，于是 217 又被当成当前值 —— 锁自己报了错。
    // 第二版漏了第 3 种：PLAN.md 的「当前 347 个全绿」从第 21 轮起就漂着，
    // 锁一直绿（LC-54）。
    let mut seen = 0
    let mut before = ""
    for part in line.split("个测试") {
      if seen == 0 {
        before = part.to_owned()
      }
      seen = seen + 1
    }
    if seen > 1 {
      let trimmed_before = before.trim_end()
      if trimmed_before.contains("#") {
        let n = lc_trailing_number(trimmed_before.to_owned())
        if n >= 0 {
          out.push(n)
        }
      }
    }
    let mut seen2 = 0
    let mut before2 = ""
    for part in line.split("测试全绿") {
      if seen2 == 0 {
        before2 = part.to_owned()
      }
      seen2 = seen2 + 1
    }
    if seen2 > 1 {
      let n2 = lc_trailing_number(before2.trim_end().to_owned())
      if n2 >= 0 {
        out.push(n2)
      }
    }
    let mut seen3 = 0
    let mut before3 = ""
    for part in line.split("个全绿") {
      if seen3 == 0 {
        before3 = part.to_owned()
      }
      seen3 = seen3 + 1
    }
    if seen3 > 1 {
      let n3 = lc_trailing_number(before3.trim_end().to_owned())
      if n3 >= 0 {
        out.push(n3)
      }
    }
    // 第四种写法（DOC-3）：`<数字> 个用例` —— `README.md` 的环境说明就是这句
    // （「本仓在 `moonc v1.0.0-rc1` 上 384 个用例在 wasm/wasm-gc/js 三个后端
    // 全过」）。旧实现只认前三种，于是**README 的计数从头到尾在锁外**：
    // 它漂到任何数字都不会有测试变红，而 README 恰恰是评审第一眼看的文件。
    let mut seen4 = 0
    let mut before4 = ""
    for part in line.split("个用例") {
      if seen4 == 0 {
        before4 = part.to_owned()
      }
      seen4 = seen4 + 1
    }
    if seen4 > 1 {
      let n4 = lc_trailing_number(before4.trim_end().to_owned())
      if n4 >= 0 {
        out.push(n4)
      }
    }
  }
  out
}

///|
/// **当前态**文档清单：其中每一处测试条数都必须等于源码树的真实条数。
///
/// 为什么是这三份、不是「所有提到数字的 .md」：`REPORT.md` 是逐轮审计日志，
/// 里面的数字是**当时**的快照（例如第 21 轮的「347 个全绿」），改它会篡改历史
/// 记录。`API.md` / `CONTRACT-FIX.md` / `MOONBIT-GUIDE.md` / `docs/algorithm.md`
/// / `docs/exit-codes.md` 不谈测试条数。
///
/// 清单本身要由下面的守护用例盯着：漏一份（README 就漏过一整年）与写错一个
/// 数字是同一件事 —— 评审照着它对数会以为少了 N 条。
///
/// 写成函数而不是 `const`：`const` 只允许不可变基本类型，`Array[String]`
/// 会报 `[4143] Array[String] is not a valid constant type`。
fn doc_count_files() -> Array[String] {
  ["docs/DEMO.md", "PLAN.md", "README.md"]
}

///|
test "docs: 每一份当前态文档里每一处测试条数都等于源码树真实条数" {
  let actual = lc_test_block_count() catch { _ => -1 }
  // 哨兵：树里确实有几百条测试，坏掉的读取器不能以 `0 == 0` 混过。
  assert_true(actual > 150)
  let mut checked = 0
  for doc in doc_count_files() {
    let quoted : Array[Int32] = lc_quoted_totals(doc) catch { _ => [] }
    for n in quoted {
      checked = checked + 1
      if n != actual {
        fail("\{doc} quotes \{n} tests, the tree has \{actual}")
      }
    }
  }
  // 至少抽到一处，否则上面是空转（两个文件都没写过计数也得红）。
  assert_true(checked > 0)
}

///|
/// 清单守护（DOC-3）：当前态文档必须**每一份都在扫描表里**，且**每一份都能
/// 抽出至少一处计数**。
///
/// 两个失败面各是一类真实事故：
/// 1. **漏一份** —— `README.md` 从头到尾不在表里，它的计数怎么写都没人管；
/// 2. **抽出 0 处** —— 措辞一改（例如把「384 个用例」改成「三百多条用例」），
///    锁对该文件就静默空转，仍然全绿。第 2 条与 LC-54 记的「第三种写法漏认」
///    是同一族：能从锁里「走出去」的措辞，必须让锁自己红。
test "docs: 当前态文档清单完整，且每一份都真的能抽出计数（DOC-3）" {
  for doc in ["README.md", "PLAN.md", "docs/DEMO.md"] {
    assert_true(doc_count_files().contains(doc))
  }
  for doc in doc_count_files() {
    let quoted : Array[Int32] = lc_quoted_totals(doc) catch { _ => [] }
    assert_true(quoted.length() > 0)
  }
}

///|
test "docs: 计数器的两个包都真的被数到" {
  // 反向自检：把 `lc_test_block_count` 少算一个包，总数会变小，与「两个包
  // 各自非零且相加等于总数」矛盾。第一版只数 `src` 时，这条本来就会红。
  let src_only = lc_dir_test_block_count("src") catch { _ => -1 }
  let cmd_only = lc_dir_test_block_count("cmd/lincheck") catch { _ => -1 }
  let total = lc_test_block_count() catch { _ => -1 }
  assert_true(src_only > 0)
  assert_true(cmd_only > 0)
  assert_eq(total, src_only + cmd_only)
}
