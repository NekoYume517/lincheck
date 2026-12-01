// doc_commands_wbtest.mbt — 文档里的 CLI 命令必须真的能跑起来（LC-57）
//
// 缺陷形态：`docs/DEMO.md` §三 的示例命令
//
//     moon run cmd/lincheck -- visualize --history examples/register_bad.jsonl
//
// 在 LC-56 把 `--model` 收紧为必填之后**没有**同步补上 `--model register`，
// 于是照着 DEMO 敲一遍得到的是：
//
//     用法错误: 缺少 --model        （stdout 为空，exit 2）
//
// 而不是文档紧接着给出的时间轴输出。README 的同类命令在同一个提交里补了
// `--model`，唯独 DEMO 这一处漏掉——文档自证其「clone 后立刻能跑」的承诺被
// 自己打破。这类漂移没有测试会红，所以这里把「文档命令必须带齐该子命令的必填
// 参数」锁成一条可达断言：从 docs/DEMO.md 与 README.md 里抽出每一行
// `moon run cmd/lincheck -- <sub> ...`，按子命令核对 `--model` / `--history`。

///|
/// 某个子命令的必填参数集合（与 `missing_required_flag` 同口径）：
/// `check`/`minimize`/`visualize` 要 `--model` + `--history`；`gen`/`selfcheck`
/// 只要 `--model`。
fn dc_required_flags(sub : String) -> Array[String] {
  if sub == "check" || sub == "minimize" || sub == "visualize" {
    ["--model", "--history"]
  } else {
    ["--model"]
  }
}

///|
/// 扫描一份文档里所有 `moon run cmd/lincheck -- ...` 命令，缺必填参数就记一条。
fn dc_lint_doc(path : String, problems : Array[String]) -> Unit raise {
  let text = @fs.read_file_to_string(path)
  let marker = "moon run cmd/lincheck -- "
  for raw in text.split("\n") {
    let line = raw.to_owned()
    match line.find(marker) {
      Some(idx) => {
        let rest = line.substring(start=idx + marker.length())
        // 命令后面常跟着反引号/中文标点/说明，一律截断，只留命令行本身。
        let mut cut = rest.length()
        for tok in ["`", "）", "，", "。", "；"] {
          match rest.find(tok) {
            Some(j) => if j < cut { cut = j }
            None => ()
          }
        }
        let cmd = rest.substring(start=0, end=cut)
        let parts : Array[String] = []
        for p in cmd.split(" ") {
          let s = p.to_owned()
          if s.length() > 0 {
            parts.push(s)
          }
        }
        if parts.length() > 0 {
          let sub = parts[0]
          for flag in dc_required_flags(sub) {
            let mut found = false
            for p in parts {
              if p == flag {
                found = true
              }
            }
            if !found {
              problems.push("\{path}: `\{cmd}` 缺少必填参数 \{flag}")
            }
          }
        }
      }
      None => ()
    }
  }
}

///|
test "docs: every documented CLI command carries the flags it requires" {
  let problems : Array[String] = []
  for doc in ["docs/DEMO.md", "README.md"] {
    dc_lint_doc(doc, problems) catch {
      _ => problems.push("\{doc}: 读取失败")
    }
  }
  if problems.length() > 0 {
    let sb = StringBuilder()
    for p in problems {
      sb.write_string("  - ")
      sb.write_string(p)
      sb.write_string("\n")
    }
    fail("文档里的命令缺少必填参数：\n" + sb.to_string())
  }
}
