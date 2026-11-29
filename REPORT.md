# lincheck 缺陷审计报告（2026-11-21）

> 历史轮次见 `git log` 与 `audit/2026-11-19`、`audit/2026-11-20`、`audit/2026-11-21`；
> 本文件按轮追加：下面是 2026-11-21 轮；**2026-11-29 的 minimize oracle 轮见文末**。

## 结论

- 基线 `da342b1` 全绿（native / JS 各 **285/285**），终态 **302/302**；工作树干净，未 push。
- 批准的攻击面 12 条：**修 5 条**（LC-23 ~ LC-27），另有 **2 件杂活**（文档计数、`priv` 清扫）。
- **4 条只记录不修**：ddmin 超线性、`visualize` 输出无上界、`--budget-ms 0` 的 1200 操作代价、`gen --inject` 的 n=0 空历史（其余 456 组合零静默）。
- 新增 **17 条确定性回归/守护测试**；没有依赖机器速度或长时间忙等的测试。
- 每条修复都有红灯（或 CLI 前后对比）+ 绿灯日志，落在仓库外证据目录。
- 四门（pinned `0.1.20261102`）与 CI 工具链 `0.1.20261117` 各自重跑：check 0 errors / fmt 干净 / 302 / wasm 绿。
- 下轮三件事：ddmin 探针复用、`visualize` 输出上界（需新契约）、`unconfirmed-witness` 的整条 JSON 夹具。

## 提交

| 提交 | 级别 | 摘要 |
| --- | --- | --- |
| `4ea18cc` | P3 | `--concurrency` 上界按十进制原文判（Double 在 1.0 附近回绕不得放行） |
| `1eb5a54` | **P2** | 按进程分组一次遍历（O(操作数×进程数) → O(操作数 + 进程数·log)） |
| `53dc086` | **P2** | `selfcheck` 的「结论未知」改报 3，不再折进 FAIL=1（+ 三处文档同步） |
| `8aaa9c4` | P3 | NoWitness 的成因在文本与 JSON 出口共用同一份复检结论 |
| `d6eff49` | P3 | 值位分类统一成一条判据（六个带值参数）+ LC-26 断言补强 |
| `afed05d` | 文档 | 测试计数 281 → 实测 302（DEMO §一、PLAN 状态行） |
| `2765ca1` | 杂活 | 两个内部结构标 `priv`，清掉 missing_priv 警告（31 → 29） |
| 本提交 | 文档 | 本报告落盘（`REPORT.md` 换成本轮记录） |

## 修复详情

### 1. `--concurrency 1.000000000000000001` 与 `1` 同输出、exit 0

**位置**：`cmd/lincheck/main.mbt` 的 `parse_double_arg` / `concurrency_in_domain`。

域判据只拿 Double 判 `value <= 1.0`，而解析器在 1.0 附近四舍五入（`1 + 1e-18`
就是 `1.0`，ulp(1.0) ≈ 2.2e-16）。原文严格大于 1 的一条带被静默当 1.0 接受 ——
与 LC-5（`2.5` 静默钳制）同一类「替用户改写意图」。

**修法**：`--concurrency` 的原文存进 `Cli.concurrency_text`，新增
`decimal_is_above_one(text)` 按十进制原文判上界；下界与不可表示面仍交给
Double 判据（`-0` → `-0.0`，`>= 0.0` 为真，放行）。`NaN` / `Infinity` / 指数
记法不在该解析器语法里。`1` / `1.0` / 30 个 0 / 30 个 9 / `0` / `-0` /
`0.000…01` 全部仍 exit 0（10 条守护断言）。

**证据**：`01-concurrency-domain-RED.log`（`1 != 2`）、`-GREEN.log`、`-cli.log`。

### 2. 分组是 O(操作数 × 进程数)：100k 进程历史 45 秒

**位置**：`src/visualize.mbt` 的 `render_ops` / `process_ids`、
`src/minimize.mbt` 的 `minimize_by_process_opt_with_config`。

三处都是 `for p in procs { for op in ops { … } }`（`render_ops` 里还写了两遍）。
`--budget-ms` 压不住这一段（它只压搜索）。`gen --processes 100000 --ops 1` 是
合法参数，于是 1e10 次比较。

**修法**：`src/history.mbt` 新增私有 `group_by_process`（`Map[Int32, Int]` 一次
装桶 + 按键升序换位）；`minimize_by_process` 里「逐个进程整块砍掉」的循环保留
逐次扫描（它砍的是正在收缩的 `current`，语义不同）。

**实测**：100000 操作 / 100000 进程 **45.2 s → 5.2 s**；20000 / 20000
1.9 s → 0.75 s；24000 / 3 与 20000 / 1 无变化。改前/改后两个二进制对 10 个输入
（合法 / 违规 / 空 / 多进程 / 多模型 + `minimize` 200 与 900 操作）输出与退出码
全部 `identical=True`；100k 的 100004 行除判定行的「已探索 N 个搜索节点」
（搜索侧墙钟噪声）外逐行相同。

**证据**：`02-render-timing.log`、`02-render-before-after.log`、
`bin-before.exe` / `bin-after.exe`。

### 3. `selfcheck` 把「结论未知」折进 FAIL = exit 1

**位置**：`cmd/lincheck/main.mbt` 的 `cmd_selfcheck`。

摘要里「结论未知」单独成行，退出码却与「误判违规 / 漏检注入」同为 1。
`docs/exit-codes.md` 把 1 定义为有效结论、3 定义为没有结论，并写明「3 不能被
四舍五入到任何邻居」；CI 拿同一个 1 分不清「检查器判错了」和「这台机器上没跑完」。

**修法**：抽 `selfcheck_verdict`：确定性错误（误判 / 漏检 / 注入档没跑满）→ 1；
有 Unknown → 3；全绿 → 0。结果行分 `PASS` / `UNKNOWN` / `FAIL`。

**红**：`selfcheck` 不接受 `--budget-ms`，唯一能造出 Unknown 的路径是 > 5 s 的
病态生成历史（会把机器速度写进断言）。按仓库既有做法锁决策表；反向验证把
`unknowns` 分支改回 `EXIT_VIOLATION` 立刻 `1 != 3` 变红。

**文档同步**：`docs/exit-codes.md` 新增 `## selfcheck`，`README.md` 退出码块、
`docs/DEMO.md` §六 各自补同口径说明。

**证据**：`04-selfcheck-verdict-REVERSE.log`；`selfcheck --seeds 300` 输出与
DEMO 逐行一致、exit 0。

### 4. NoWitness 的成因在两个出口上各写一套

**位置**：`cmd/lincheck/main.mbt` 的 `cmd_minimize` NoWitness 分支。

文本出口复检一次再按成因分流；JSON 出口写死
`reason:no-explainable-witness`，既无法表达成因、又少一次搜索。低预算抖动时
两种输出格式对同一条命令各说一套。

**修法**：`no_witness_report(original_n, outcome) -> (cause, text)` 一次产出，
JSON 取 `cause`、文本取 `text`。成因放**新增**的 `cause` 键（`data-inconsistency`
/ `concurrency-race` / `unknown`），`reason` 保持形状 token 不变：`unknown` 若写进
`verdict":"non-linearizable"` 的 `reason` 槽，会让只按 reason 分支的脚本把已确认
的违规读成「没有结论」。`depth` 仍然缺席（LC-18 判据不变）；API.md §4 / §7.1 同步。

**实测**：2-op stale read → `cause:concurrency-race` + 文本「属于并发竞态」；
单操作 `Cas(1->2)->true` → `cause:data-inconsistency` + 文本「历史数据自相矛盾」；
两者 exit 1 不变。断言用 `cause_of_text` 反向映射做往返一致 + 三支互斥。

**证据**：`05-no-witness-json-before-after.log`。

### 5. 值位分类六个入口各写一套

**位置**：`cmd/lincheck/main.mbt` 的 `parse_from` 值位分类。

上一轮只修了 `--history`；`--model -h` 报「未知模型 -h（可选 register, …）」，
而 `--history -h` / `--seed -h` 报「参数错误（缺值）」。退出码同为 2，属诊断
指向错误（用户会去查模型列表）。

**修法**：`value_is_option(flag, value)` 一条判据管六个带值参数 —— 值位以 `-`
开头时，只有该值位语法能接受它才算值。`--seed -1`、`--budget-ms -0`、
`--concurrency -0.0` 三条合法负值改前后都 exit 0（守护断言）；
`--ops -2147483648`、`--processes -0005` 仍走各自的负数/溢出路径。

**证据**：`07-value-position-before-after.log`（6 条前后对照，只有 `--model -h`
的文案变了）。

## 只记录、不修

- **ddmin 超线性**：100 / 200 / 400 操作见证 = 2.8 / 36.1 / 388.3 s（每翻倍
  ≈ ×11，≈ 二次到三次）。同一份 100 操作见证换预算（1 / 100 / 5000 ms =
  0.38 / 5.25 / 3.73 s）说明成本在主搜索而不在预算溢出。属 HANDOVER §22.5 已裁定
  的 LC-12 延伸，本轮只把曲线补成可复现实测表（`06-minimize-scaling.log`、
  `06-minimize-budget-probe.log`）。
- **`visualize` 输出无上界**：100000 进程 → 100004 行 / 7.1 MB。加截断等于新契约
  （会动 DEMO §三 的逐字断言），需先定口径。
- **`--budget-ms 0`**：1200 操作见证 + 无限预算在 120 s 上限下被 kill；`0/负值 =
  不设上限` 是已文档化语义，不改（`10-minimize-budget0.*`）。
- **`gen --inject` 的静默不注入**：456 组合（4 模型 × 进程 1..3 × ops 1..6 ×
  并发 0/0.5/1）零静默；仅 `--ops 0` 是合法空历史（`12-inject-scan.log`）。

## 复核（验过没问题）

- 三态全路径：`check` / `minimize` 大历史 `-b 1` → exit 3（文本与 `--json` 同一条
  reason）；非法区间 → 3（文件读得动）；`Nil` 结果 → 3；`gen --ops 0` 回喂
  `check` → 0 + `(0 个操作)`；`visualize` 非法区间 → 3 + 「时间轴不成立，已省略」
  （`08-three-state-verified.log`）。
- 合法值不被守卫误伤：`--processes 0` 钳制 1、`--ops 0` 空历史、`--seeds 0` →
  total = 1、1 ms / 100 ms 小预算；整数形态 `+5` / `0x10` / `" 5"` / `"5 "` 一律
  exit 2，`00007` = 7，`-2147483648`（任意前导零）= Int32 最小；互斥模式
  `--consistent --random` / `--inject --consistent` exit 2 并点名两者，同模式重复
  仍接受；跨命令白名单 `check --random` / `check --seeds` / `visualize --json` /
  `selfcheck --budget-ms` 全部 exit 2。
- `order_facts` 的 O(k²) 上界：只扫前 20000 对，截断分支用 `count_order_facts`
  复核总数，`n(n-1)` 用 Int64 不溢出；`i != j` 口径与「减去自身」一致（未改，
  靠 11-20 的测试）。
- 警告：`moon check` 29 warnings / 0 errors；缺 `priv` 的两处已清，其余
  （`unused_value: self`、`unreachable_code`、`result_error_return`、
  `unused_error_type`）属既有形态，不在清扫范围混改。

## 下轮三件事

1. **ddmin 探针结果复用**：同一 `remove_chunk` 结果在多轮里被反复重检；再加
   「大见证先做一次删除复验」的短路。预算已不是主成本。
2. **`visualize` 输出上界**：定「超过 N 个进程只画前 M 行 + 一行省略说明」或
   「行宽硬上限」的新契约，同步 DEMO §三。
3. **`unconfirmed-witness` 的整条 JSON 夹具**：这个已文档化的 token 至今没有
   稳定可触发的夹具；用人造 `CheckConfig` 白盒锁整条输出。

## 证据目录（仓库外）

`D:\code\moonbit\audit\2026-11-21\lincheck`：`REPORT.md`（本轮完整版）、
`evidence/`（红/绿日志、CLI 前后对比、计时表、`bin-before.exe` / `bin-after.exe`、
`fixtures/`）。
---

## 2026-11-29 · LC-52 ~ LC-55：minimize 的独立 oracle

上一轮（`HANDOVER.md` §34.3 第 1 条）把 LC-46 的真修法卡在「没有 oracle」上：
无法证明补全段找到的见证确实最小，硬写「必须最小」的判据就是假契约。本轮
**只做 oracle**，不动 minimize 的策略；结论如下，下一轮可直接接着做。

### oracle 是什么

仓库外的独立 Python 参考
（`D:\code\moonbit\audit\2026-11-29-round35\lincheck-oracle\oracle.py`）：

- 线性一致性**独立实现**：枚举排列 + WGL 候选条件（`start <= 剩余 end 最小值`）
  + 状态 fold；不调用 MoonBit 代码；
- 按本仓对「见证」的定义判定：`|S| >= MIN_WITNESS`、`check(S)` 违规、
  `explainable(S)`（每个「单看违规」的 op 都有同伴使二元组线性一致）；
- 对 pool <= 6 **枚举全部子集**，返回真最小规模与**该规模下所有见证**（平局是
  集合，不是单个）；
- 生成两个 MoonBit 回归测试，数据与期望全部来自 oracle：
  `src/lc52_minimize_oracle_test.mbt`（7 条）、`src/lc53_minimize_cap_test.mbt`（2 条）。
  另有 2 条非 oracle 生成的文档判据：`src/readme_overlap_claim_test.mbt`（LC-55）。
- 复现：`python oracle.py`，然后 `cd lincheck && moon fmt`（生成器不保证格式，
  门禁含 `moon fmt --check`）。

### 覆盖规模（可判定的边界）

| 口径 | 规模 | 用例 |
| --- | --- | --- |
| 全子集枚举 | pool <= 6 | 10 个随机池（最小 2 / 最小 3 / 无见证各若干） |
| 逐子集与 `check_with` 对拍 | 6 条 register / 4 条 set | 64 + 16 = 80 个子集，全部逐一比对 |
| 2 元见证 | pool = 201 | 定点池，「201 选 2」= 20100 次判定 |
| 3 元见证 | pool = 7 | 定点池（实现的三元枚举 cap 是 14） |

平局语义：oracle 返回同一规模的全部见证；测试只要求实现返回**其中之一**，
并用一个「两对都最小」的定点用例钉住（先断言并列集合长度 > 1，防退化成单解）。

**为什么停在 pool = 6**：全子集是 2^n，再大就不能在测试里穷尽；pool 更大时只做
按规模扫描（2 元到 201、3 元到 7）。更大 pool 的「全局最小」本轮**没有** oracle，
因此也不写判据、不做声称。

### oracle 直接抓到的两条真错（均已修，每条都有改前会红的测试）

1. **非最小（LC-52）**：`minimal_witness` 第 1 步 ddmin 成功就 `return`，
   文档写的「按规模从小到大」从未执行。反例：种子 ddmin 停在 3 条，池里另有
   一对 2 条见证 → 旧实现返回 3 条；4/3 条同理。修法：`from_seed` 合格且
   长度 > 2 时先枚举 2 元（> 3 时再枚举 3 元），再接受种子结果。
   红：`规模 3 != oracle 最小规模 2`；绿：order / triple / 随机池全过。
2. **假 `NoWitness`（LC-53）**：201 条池里确有一对合格见证（下标 0 与 2），
   但 2 元枚举（pool > 48）、3 元枚举（pool > 14）、整池 ddmin（pool > 200）
   全被 cap 跳过，`None` → `NoWitness`，等于声称「不存在」。`API.md` §4 明确
   禁止在探针未穷尽时报 `NoWitness`。修法不只是「cap 跳过时写 unknown」：
   `NoWitness` 的语义收紧为**已穷尽证明不存在**，只在
   `pool < min_witness` 或 `min_witness ∈ {2,3} 且 pool <= 3` 时成立
   （`witness_search_exhaustive`）；其余情况（含 4 元及以上未覆盖）一律
   `Inconclusive`，CLI 文案改成「不等于不存在合格见证」。测试两条：
   ① 201 条全量 → `Inconclusive`，同一历史剪掉 `W=0` → `MinViolation` 2 条
   （正对照，证明「没找到」是搜索受限）；② 4 条池未穷尽 → `Inconclusive`，
   2 条池可穷尽 → `NoWitness`。红：`搜索未穷尽时不得给出 NoWitness`；
   绿：`Inconclusive`。

### 顺带查到的两条（不是 oracle 抓的）

3. **计数锁漏第三种写法（LC-54）**：`PLAN.md` 的「当前 347 个全绿」从第 21 轮
   起就漂着（真实 365），锁只认「`# N 个测试`」与「`N 测试全绿`」。补上
   「`N 个全绿`」后锁先红（`PLAN.md quotes 347 tests, the tree has 365`），
   再把数字改到本轮终态 376 转绿。
4. **README 的重叠写断言自相矛盾（LC-55）**：开头用 `[0,10] / [5,15] / [20,30]`
   的重叠写举例，说读到 1「不可能」；算法一节又写「重叠时读到 1 完全合法」。
   代码实测这份历史 `linearizable`（全序 B 写 -> A 写 -> 读），旧文案是错的。
   改成「重叠时合法；写不重叠（10 < 12）时读到 1 才违例」，并加
   `src/readme_overlap_claim_test.mbt` 两条判据锁住两种区间。

### 环境事实（本地限制，不是产品缺陷）

- `moon test --target js` 在默认 Node 堆下**首跑可能因内存不足假红**；外部复审
  把堆调到 4 GB 后 365 项全过。本机本轮默认堆跑 376 项也是绿的，但下一轮若在
  CI/低内存机器上看到 js 门禁红，先用
  `NODE_OPTIONS=--max-old-space-size=4096` 重跑，不要当成产品缺陷。
  建议 CI 显式设置该变量。

### 刻意没做（重要）

- **没有改 minimize 的策略**：仍是「带守卫 ddmin（种子）+ 2/3 元枚举 + 整池
  ddmin」，`minimal_witness(seed=[], pool=508)` 仍返回 `None`。区别是它现在被
  如实解释为「未穷尽」，四态入口给 `Inconclusive`，不再是假 `NoWitness`；
  `NoWitness` 现在只在 pool <= 3（或下界本身就排除）时出现。
- **没有扩大 48 / 14 / 200 三个 cap**：2 元 201 条已是 20100 次判定，再大就会把
  minimize 从毫秒级拖到秒级；要支持更大 pool 的全局最小，需要新的剪枝或下界，
  不是继续加 cap。
- **没有给已发布的库加依赖**：oracle 脚本在仓库外，两个测试文件只含常量；
  `src/moon.pkg` 仍未 import `x/fs`。

### 下一步

1. 用这个 oracle 评估 `§34.3` 提的「先无守卫 ddmin 缩到极小，再向上补全」：
   在 pool <= 6 的随机池上比较最小规模与判定次数，再决定要不要换策略；
2. 若要声称 4 元及更大的最小性，先给出「不存在更小见证」的可判定判据；
   在那之前，文档只承诺 2/3 元两层覆盖规模内的最小。

---

## 2026-11-30 · LC-56：`--model` 缺省静默沿用 register

### 缺陷（已修）

`default_cli` 给 `model` 的默认值是 `"register"`，而 `require_model` 只对
**拼错的模型名**报用法错误（exit 2），对**完全没写 `--model`** 的情形静默沿用
`register`。同一份 queue 历史：

```text
$ lincheck check --history queue.jsonl            # 忘写 --model
✗ NON-LINEARIZABLE
  「判定：这是数据不一致，不是并发竞态。搜索在 depth 0 就卡住……请先检查
   历史的初值假设或采样结果本身」                   exit 1

$ lincheck check --history queue.jsonl --model queue
✓ LINEARIZABLE                                    exit 0
```

少写一个参数，就从「合法」翻成「违规」，并且给出一整套**言之凿凿的错误诊断**
—— 指控用户的采样结果坏了。用户会照着它去查一个根本不存在的 bug。这是最坏
的一类误导：不是「没帮上忙」，是「指着错的方向让人白干」。

对照证据：`--history` 是同一级别的必填参数，`load_history` 在路径为空时
`raise Failure("缺少 --history")` → exit 2。两个必填参数口径不一致，本身就是
缺陷的自证。

### 修法

`run()` 里 `validate_flags` 之后加一道 `missing_required_flag(cmd, used)`：
靠 `cli.used`（命令行上**实际出现过**的参数名）判定，不看字段值—— 这正是
`used` 存在的理由。`check`/`minimize`/`visualize` 要求 `--model` 与 `--history`；
`gen`/`selfcheck` 只要求 `--model`。缺 → `用法错误: 缺少 --model` + exit 2。
`default_cli` 的 `"register"` 保留（作结构化默认值），但不再能被「未指定」走到。

### 判据（改前会红）

`cmd/lincheck/cli_model_required_test.mbt`（3 条）：

- `"LC-56: 缺 --model 的 check 必须 exit 2（不得静默沿用 register）"` ——
  改前实测 `expected 2, got 1`（就是上面那段假违规），改后 2，且正向对照
  `--model queue` 仍 exit 0；
- `"LC-56: 缺 --model 的 minimize / visualize / gen / selfcheck 一律 exit 2"` ——
  四个子命令一起锁，防止只修了 check；
- `"LC-56: 逐个子命令的 required 参数判定（纯函数，锁文案与集合）"` ——
  锁 `missing_required_flag` 的返回集合与点名顺序。

顺带修了一条**既有测试的模式错误**：`cli_exit_code_test.mbt` 的 LC-3
（`visualize` 非法区间 → exit 3）原本没传 `--model`，它一直是靠「静默默认
register」才拿到 3 的。补上 `--model register`，测试意图（非法区间优先于模型
校验）不变，但不再依赖那个缺陷。

### §36.7-1 评估结论：**不采纳**（已用 oracle 判定）

提案是「先无守卫 ddmin 缩到极小、再从那里向上找可解释的补全」。用同一个 oracle
在 pool <= 8 的随机池 + 定向大见证用例上实测（`audit/2026-11-30-round37/
lincheck-oracle/eval_ddmin.py`，28 条有见证用例，种子已去随机化、两次运行逐字节
相同）：

| 策略 | 等于 oracle 真最小 | 找不到见证 | 给出更大见证 |
| --- | --- | --- | --- |
| 当前（ddmin + 2/3 元枚举 + 整池 ddmin） | **28 / 28** | 0 | 0 |
| 提案（无守卫 ddmin + 向上补全） | 14 / 28 | 12 | 2 |

在 oracle 最小 <= 3 的 14 条上，提案漏掉或给出更大见证——而当前策略的 2/3 元
枚举**按定义**完整覆盖 <= 3 元（pool <= cap 时枚举全部该规模子集），提案在这里
结构性打不过它。

再看 size >= 4（枚举覆盖不到的地方，提案理论上该有优势）：15 条 min=4 用例，
当前策略 ddmin 全部拿到 4/4；提案 10 条拿到 4、5 条补全失败。原因是
无守卫 ddmin 会缩到**单条孤立非法操作**（size 1），从那里贪心加回操作既可能
破坏违规、也可能跳过正确结构。

结论：提案在可判定范围内**严格被当前策略支配**，且引入了不完整性。**不采纳**。
采纳判据（本轮未找到，留给下一轮）：需要一个当前策略给 `Inconclusive` /
`NoWitness`、但存在更小合法见证、且只有「无守卫 ddmin + 补全」能找到的用例。
oracle 搜索在本轮 65 条用例上**一条都没有**。

### 本轮 oracle 扩展（相对 LC-52 那轮）

- 全子集枚举从 pool <= 6 扩到 **pool <= 8**（2^8 = 256 个子集，可暴力）；
- 新增 **counter / queue** 两个模型（上轮只有 register/set）；
- 新增一类**边界历史**：同一客户端连续、并发读同一值、读自己刚写的值、W=0、
  单客户端、空历史、只有读、只有写、时间戳相同（零宽区间 `start == end`、
  多操作同 `start`/`end`）；
- 生成物 `src/lc56_oracle37_test.mbt` 由 `oracle37.py --emit` 产出，**种子已
  去随机化**（原来用 `hash(模型名)`，python 每进程随机，导致数据不可复现），
  现在「重生成 + `moon fmt`」对已提交文件是幂等的。

实测：`check` 的线性一致判定与 `minimize_outcome` 的最小见证规模/集合，
在 **65 条**用例（21 条边界 + 32 条随机 + 12 条定向大见证）上**全部与 oracle
一致**；最小规模分布 `-1: 16, 2: 15, 3: 12, 4: 1`（`-1` = oracle 穷尽后无见证）。

### 规模与退出码矩阵（本轮复核）

- **10^5 操作**（50 进程 × 2000）：`gen` 2.4 s；`check --budget-ms 5000` →
  `? UNKNOWN（已探索 17152 个节点）` exit 3，不谎报；`minimize` → exit 3，
  如实说「未穷尽」。**没有挂死，没有谎报**。
- 极端计数（`--ops 2147483647`、`--processes 2147483647`、`10^5 × 10^5` 溢出、
  `--seeds -3`、`--concurrency 1.5`）一律 exit 2。
- 退出码矩阵 24 格实测与 `docs/exit-codes.md` 一致，修好 LC-56 后
  `usage-missing-model` 一行由 1 变 2。
- `selfcheck` 四模型 × 200 seeds：误判违规 0、结论未知 0、注入违规 200/200。

### 本轮刻意没做

- **没改 minimize 策略**（见上 §36.7-1 评估）：提案被支配，不改。
- **没扩 48 / 14 / 200 三个 cap**：理由同上轮，加 cap 不是正解。
- **没给库加依赖**：oracle 脚本仍在仓库外，仓库里只多了常量型测试文件。
