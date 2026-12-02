# 演示与复现

评审可以直接按顺序跑下面每一步。所有命令都在仓库根目录执行，不需要网络。

## 环境

```bash
curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
export PATH="$HOME/.moon/bin:$PATH"
moon version   # 需要 1.0：moon 0.1.20261126 / moonc v1.0.0-rc1
```

Windows：

```powershell
$env:MOON_HOME="$env:USERPROFILE\.moon"
$env:Path="$env:MOON_HOME\bin;"+$env:Path
moon version
```

## 一、clone 后立刻能跑

```bash
moon check
moon test      # 394 个测试
moon build --target wasm
```

预期：`Total tests: 394, passed: 394, failed: 0.`

## 二、看核心判定

```bash
# 合法历史
moon run cmd/lincheck -- check --history examples/register_ok.jsonl --model register
# → ✓ LINEARIZABLE  (3 个操作，模型 register)   exit 0

# 违规历史
moon run cmd/lincheck -- check --history examples/register_bad.jsonl --model register
# → ✗ NON-LINEARIZABLE  (3 / 3 个操作)          exit 1
```

这两份历史只差一个数字：

```
register_ok:   W=1 [0,10]   W=2 [5,15]    R→2 [20,30]     ✓
register_bad:  W=1 [0,10]   W=2 [12,20]   R→1 [30,40]     ✗
```

**`register_bad` 为什么违规**：两次写不重叠（`10 < 12`），所以 `W=2` 必然在 `W=1` 之后；`R` 在 30 开始，必然在两个写之后，必须读到 2，读到 1 就是违规。

**注意 `register_ok` 为什么不违规**：虽然只有两次写，但 `W=1 [0,10]` 和 `W=2 [5,15]` **重叠**（`5 < 10`），所以它们是并发的，可以按 `W=2 先、W=1 后` 排，然后 `R` 读到 2。这是最容易误判的情况。

## 三、看时间轴

```bash
moon run cmd/lincheck -- visualize --history examples/register_bad.jsonl --model register
```

预期（原样粘贴，`proc 1` 那行行尾的补齐空格已省略；完整输出后面还有「冲突操作」「解释文本」「时间约束」三段）：

```
✗ 非线性一致（NON-LINEARIZABLE）
  见证子集：3 / 3 个操作

proc 0  |[W=1        ]                       [R->1       ]
proc 1  |              [W=2      ]
        +---------------------------------------------------> 时间  [0..40]

  冲突操作：
    · 操作 0: proc 0  W=1  ->  Ok  [0..10]
    · 操作 1: proc 1  W=2  ->  Ok  [12..20]
    · 操作 2: proc 0  R  ->  Value(1)  [30..40]
```

> **顺序**：判定行（`✗ 非线性一致` + 见证规模）打在最前面，然后才是时间轴。
> 先给结论、再给图，脚本按 `^✗` 抓首行即可。

> **注意**：`visualize` 对违规历史返回退出码 `1`，这是正确行为——它把检查结果如实传递出来，不是程序出错。只有 `check` 的退出码应当作为判断依据。

## 四、最小反例

```bash
moon run cmd/lincheck -- minimize --history examples/noisy_bad.jsonl --model register
```

预期：

```
最小化：8 → 2 个操作
```

`noisy_bad.jsonl` 有 8 个操作，其中只有 2 个是真问题。最小化后保留的是「写先完成却读到旧值」这一对——这正是 bug 的本质，其余 6 个操作是噪声。

**为什么这个功能重要**：Jepsen 的报告动辄几千行，人能看懂的往往只有五行。自动压缩到最小反例，是让工具真正可用的关键。

## 五、最小化的设计约束（这是本项目的核心判断）

朴素 delta debugging 会这样压缩：

```
W=1, W=2, R→1
  ↓ 删掉 W=1
W=2, R→1         仍然违规（读到 1，只写过 2）
  ↓ 删掉 W=2
R→1              仍然违规（初值 0，读到 1 不可能）
```

最终得到单个 `R→1`。形式上仍是合法反例，但 **bug 的性质变了**：

- 原来是「读到**过期**值」——有并发、有覆盖，是真实的竞态
- 变成「读到**从没存在过**的值」——只需要检查初值就能发现，对调试毫无信息量

所以加了**可解释性约束**：若某操作单独看就违规，见证里必须存在一个同伴 `p` 使得 `{该操作, p}` 合法。判据只依赖 `Model` 和 `check`，四种模型通用。

`register_bad`（3 个操作）稳在 3→3：它已到最小见证下界，且删 `W=1` 后虽仍违规但会破坏 bug 语义（被可解释性守卫拦下），所以结语如实说明「无法继续缩减」；`noisy_bad`（8 个）能干净压到 2 且保留原 bug 语义——这个结果删任何一条都会变回线性一致（结语逐条复验后才这么声称）。

想对照纯 ddmin 的行为，可以看 `minimize_raw`。

## 六、元测试：验证检查器本身

这是最有说服力的一条：

```bash
moon run cmd/lincheck -- selfcheck --model register --seeds 300
```

预期：

```
selfcheck  model=register  seeds=300  clients=3  ops/client=4  ops/seed=12
  · 合法历史全部通过：是 ✓
    - 误判违规：0
    - 结论未知：0
  · 注入违规被发现：300 / 300
结果：PASS
```

退出码 `0`（全过）。同一张表也管它的失败分支（2026-11-21 审计 LC-25）：
`1` = 检查器真的错了（合法历史被判违规、注入的违规没检出、或注入档没跑满
`seeds` 次），`3` = 有 seed **没跑出结论**（默认 5000 ms 预算耗尽），
`2` = 用法错误。慢机器上看到 `3` 是「这次没下结论」，不是「检查器有 bug」，
更不是「发现了并发违规」——这与 `docs/exit-codes.md` 对 `1` / `3` 的定义
一致。

头部三个规模量各就各位（2026-11-17-b 第二轮审计 LC-17：旧摘要把「每个客户端
的操作数」标成 `ops/seed`，而一个 seed 实际生成 `processes × ops` 条 ——
默认参数下读者会低估 3 倍工作量）：`clients` 是**生效后**的客户端数
（`--processes 0` 钳制为 1 时这里报 1，不是 0）、`ops/client` 就是命令行上的
`--ops`、`ops/seed` 是两者之积。计数段里的每个数字都是「seed 的个数」：
「注入违规被发现：a / b」的分母 `b` 是**真的做过注入的 seed 数**（在 n ≥ 1
时等于 `seeds`，见 `src/audit_inject_invariant_test.mbt`）。

`selfcheck` 与 `gen` 共用 `total_ops_checked`：`processes × ops` 溢出 Int32 或超过
`MAX_GENERATED_OPS` 时返回用法错误（退出码 `2`），不会把生成器兜底的空历史
误报成 `PASS`。`--processes 0` 仍按生成器既有规则钳制为 1。

**这条元测试能验证到哪一层**：

`generate_consistent` 先在单一全序下顺序执行操作、记录结果，再随机拉宽时间区间——因为产物**构造上**就来自一个合法全序，所以它必然线性一致。

用它去测检查器：
- 若检查器报「违规」→ 假阳性，检查器有 bug
- 若检查器报「未知」→ 性能问题或剪枝有误

300 个合法历史全过、300 个注入违规全检出，说明**这两件事**成立：
剪枝没有把构造上合法的历史判成违规（无假阳性），也没有把「只改了一个
返回值」的那份产物放过去（对已知坏样本有灵敏度）。

**它证不到的地方要说清楚**（与 `README.md`「生成器服务于元测试——但要清楚
它验证到哪一层」同口径）：注入是按确定性规则改写单条操作的结果，注入后
再用同一个 `check` 复检通过是**构造使然**，不构成独立证据；这条元测试
也不能证明「所有真违规都能检出」。那部分由 `checker_test.mbt` 与
`cross_reference_test.mbt` 里的全排列 / 独立布尔集合模型对拍补上。

四种模型都跑过：

```bash
for m in register counter set queue; do
  moon run cmd/lincheck -- selfcheck --model $m --seeds 30
done
```

## 七、生成自己的历史

```bash
moon run cmd/lincheck -- gen --model register --processes 3 --ops 10 --seed 42 --consistent
```

`--ops` 是**每个客户端**的操作数，所以上面这条产出 `3 × 10 = 30` 行 JSONL
（`--processes` 是客户端数）。`--ops 0` 产出空历史；`--processes 0` 会被
**钳制为 1**（生成 `--ops` 条操作，不是空历史——2026-11-10 审计 LC-A3 修正：
旧文写「`--processes 0` 产出空历史」，与实现的钳制行为不符）；
`--ops` / `--processes` 取**负数**是用法错误（退出码 2，2026-11-17-b 审计 LC-14：
负值曾被钳成 0/1，`--ops -1` 于是产出一份空历史并 exit 0，交给 `check` 会得到
`{"verdict":"linearizable","total":0}` 的「通过」空结果）；
`processes × ops` 超出 Int32 或超出单次生成可行上限（`MAX_GENERATED_OPS`
= 1000 万条）都直接报用法错误（退出码 2），不会静默回绕成一个错误的规模，
也不会走进无界分配把进程挂死。

`--concurrency` 只影响**跨进程**的重叠：它把相邻操作的区间随机拉宽，而同一
客户端的下一条必须等上一条返回之后才开始（2026-11-17 审计 LC-6，一个客户端
不可能有两个在途操作）。所以 `--processes 1` 时产物恒为串行历史，
`--concurrency 1` 只是把区间拉宽到紧挨，不会造出重叠。

输出是 JSONL，可以直接喂给 `check`。同一个 seed 两次输出**字节级相同**（有 SHA256 比对测试）。

## 八、四种模型

```bash
# 单寄存器（内建示例都用它）
moon run cmd/lincheck -- check --history examples/register_ok.jsonl --model register

# 单调计数器 / 集合 / 队列
moon run cmd/lincheck -- check --history examples/register_ok.jsonl --model counter
moon run cmd/lincheck -- check --history examples/register_ok.jsonl --model set
moon run cmd/lincheck -- check --history examples/register_ok.jsonl --model queue
```

同一份历史换模型可能给出不同结论——这是正常的，因为「什么算合法」取决于对象的语义。

## 九、算法效率的直观证据

`register_bad` 只有 3 个操作，朴素全排列是 `3! = 6` 种顺序。WGL 只探索了 **3 个节点**：

1. `depth 0`：`min_end = 10`（W=1 的 end）→ 只有 `W=1` 是候选，`W=2` 的 `start=12 > 10` 被排除
2. `depth 1`：`min_end = 20` → 只有 `W=2`
3. `depth 2`：`min_end = 40` → `R` 可候选，但模型期望 `→ 2` ≠ 记录 `→ 1` → 剪枝

两次写不重叠这个事实直接把搜索树压成一条链。`explored=3` 这个数字写进了测试作为性能回归基线。

## 十、错误路径

```bash
moon run cmd/lincheck -- check --history nope.jsonl --model register
# → 数据错误：读不到文件：nope.jsonl        exit 4

moon run cmd/lincheck -- check --history examples/register_ok.jsonl --model bogus
# → 用法错误: 未知模型 bogus（可选 register, counter, set, queue)   exit 2
```

退出码：`0` 线性一致 / `1` 发现违规 / `2` 用法错误 / `3` 结论未知 / `4` 输入数据错误。

**`1` 和 `4` 必须分开**：

- `1` = 「历史确实非线性一致」，这是一个**有效结论**
- `4` = 「历史文件读不到或格式不对」，是**无法判断**

混用会让脚本把「数据有问题」误当成「发现 bug」——前者应该修数据，后者应该修系统，是完全不同的处理。

**`3`（未知）也是一个独立状态，不是错误。** 搜索是 NP 难的，大历史必然超预算。把「不知道」当成「线性一致」会漏报违规，当成「违规」会假警报，所以必须保留第三态。

**`--budget-ms` 管的是「搜索」，且尽量不超、实际可能因检查点粒度略超。** 预算从搜索开始时计时，**不含**读取与解析 JSONL 的时间——一份 2.7 MB / 24000 操作的历史光解析就要约 2 秒，这段时间不在任何预算之内。超时判定按搜索节点分段轮询（前 64 个节点每个都看时钟，之后每 16 个，超过 1024 个节点后回到每 256 个），所以超出量以「最近一个检查点」为一个节点或若干个节点为界：`--budget-ms 1` 在 24000 操作历史上实测搜索段 1 ms（第 2 个节点就发现过期），`--budget-ms 50` 实测 51 ms。一个节点内部的 `apply`／候选排序／缓存键不可中断，因此「超出不超过一个节点的耗时」是这条路径的理论下限。

**未知模型名不会静默回退。** 早期版本里 `--model bogus` 会回落到 register 模型并给出一个看起来权威的结论——拼错一个字母就换模型，这是最危险的一类缺陷。

## 十一、测试覆盖了哪些边界

| 文件 | 覆盖内容 |
|---|---|
| `src/history_test.mbt` | 并发判定、happens-before、JSONL 往返 |
| `src/model_test.mbt` | 四种模型的正反例 |
| `src/checker_test.mbt` | 暴力全排列交叉验证、缓存开关一致性、性能基线 |
| `src/minimize_test.mbt` | 可解释性约束、最小化后仍违规 |
| `src/generate_test.mbt` | 生成器确定性（SHA256 比对） |
| `src/visualize_test.mbt` | 时间轴渲染 |

`checker_test.mbt` 里有一个**暴力全排列参考实现**：对 n ≤ 6 的历史枚举全部排列，逐个子集判断是否存在合法顺序，再与 WGL 结论对比。覆盖 4 个 examples + 10 个手工边界情形（重叠读写、CAS 链、CAS 期望落空、写结果类型错误），全部一致。

## 十二、看到这里还没被说服？

`docs/algorithm.md` 记录了 8 个不显然的技术判断：

- 候选条件为什么用 `min(end)` 而不是 `min(start)`
- 缓存键为什么不能用哈希值（碰撞会**静默漏报违规**）
- 前缀和失败点为什么必须原子记录（否则解释文本方向会反）
- 最小化为什么必须有可解释性约束
- 生成器为什么能当元测试
- 超时为什么必须返回 `Unknown` 而不是猜
- `Int` 是 32 位，64 位位图为什么不能塞进一个 `Int`
- 模型为什么必须只排除物理上不可能的转换（过度收紧会对正确的系统报假违规）

每一条都对应一次真实的实现错误或一次险些踩进的陷阱。
