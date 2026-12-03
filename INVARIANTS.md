# INVARIANTS.md — 代码依赖但从未写下的规则

本文件枚举本仓代码**实际依赖**、但没有任何一处文档/类型/断言**明说**的规则。
每条给出：为什么必须成立、怎么证明（穷举封闭域，或给出反例并落成失败用例）、
以及**锁住它的测试**。

选材标准只有一条：**去掉它，某个已声明的行为会静默出错**。纯风格约定、
「这样更快」之类不进本文件。

---

## INV-1 `Violation.ops` 按 id 升序，且最后一条就是「卡住的那条」

**陈述.** `build_violation` 返回的 `v.ops` 满足：`v.ops[0..v.depth]` 是某条一致
全序的前缀，`v.ops[v.depth]` 是失败点；且整条数组按 `op.id` **非降序**排列。

**为什么必须成立.** 下游有两处依赖它：

1. `cmd/lincheck` 的 JSON 出口按「前 `WITNESS_MAX_ENTRIES` 条」截断（LC-62）。
   截断要保住失败点，就必须知道失败点在数组里的**位置** —— 实现里写作
   `v.depth`。这个等式只在「数组按 id 升序」且「卡住那条的 id 恰好排在
   `depth` 位」时成立。
2. `minimize` 的 `sort_ops_by_id` 也按 id 升序输出。两条路径若不一致，
   同一份历史经 `check` 与经 `minimize` 得到的见证文本不同。

**为什么没说.** 代码里只有一句「按 id 升序组装」的注释在
`build_violation` 内部，`API.md` §7.1 只描述 JSON **形状**，没写这条序。

**证明.** 封闭域穷举：`lc_class_lc62_wbtest.mbt` 的类级判据对
`n ∈ {2,3,199,200,201,250,301}` × 全部 `fail_rank ∈ 0..n-1`（共 1156 格）
逐一构造「失败点 id 排在第 `fail_rank` 位」的历史，并断言
`violation.ops.length() == n`。任何一条序错位都会让某个格的截断丢证据，
从而「重放必须仍违规」变红。

**反例（已复现并变红）.** 把 `main.mbt` 里「保住失败点」那段短路
（`if false && witness_shown < v.ops.length()`），类测试立刻红在
`n=201 fail_rank=200`，输出 200 条。

**锁定测试.** `cmd/lincheck/lc_class_lc62_wbtest.mbt`
（"LC-62 类: 每一个见证规模 × 每一个失败点位置，截断后的 witness 重放仍违规"）。

---

## INV-2 `AliveOrders` 的两条链表成员集合恒等于 `{i | remaining[i]}`

**陈述.** 在 `dfs` 的任意时刻（含 `take` 之后、`give_back` 之后、缓存折叠
弹帧之后），`by_end` 与 `by_start` 两条链表包含的下标集合**都**恰好等于
`{ i | remaining[i] == true }`，且两者条数相等。

**为什么必须成立.** `min_end` 由 `by_end` 表头读，候选表由 `by_start` 走出。
两者若与 `remaining` 脱节：

- 链表多一条 ⇒ `min_end` 可能偏大 ⇒ 候选表**漏掉**本该合法的操作 ⇒
  **漏报**（把违规历史报成 `Linearizable`）；
- 链表少一条 ⇒ `min_end` 偏小 ⇒ 候选表多收 ⇒ 探索多余分支（慢），且
  写缓存时键描述的剩余集合与真实不符 ⇒ **缓存串味**。

**为什么没说.** 这是 LC-63 的两个链表与一个**旧**布尔数组之间的双写一致性。
类型上没有任何约束把 `remaining` 与 `AliveOrders` 绑在一起 —— `take` 和
`give_back` 是唯一同时改两者的地方，但没有任何东西**强制**调用方必须成对
使用它们（旧代码里另有 3 处直接写 `remaining[x] = true`，本次改动才全部
改道）。

**证明（穷举封闭域）.** `lc63_alive_orders_wbtest.mbt` 的第一条类测试对
4 份夹具 × 全部 `2^6 = 64` 个已线性化子集（共 256 格）逐一建链表，
然后**双向**遍历两条链，断言：无环、正反向条数一致、且成员逐位等于
`remaining`。

**反例（已复现并变红）.** 把 `min_end` 的表头从 `end_next[n]` 换成
`ord_next[n]`（= 拿 `by_start` 的表头当 `by_end` 用），类测试红在
「全部还原后 min_end 不符」。

**锁定测试.** `src/lc63_alive_orders_wbtest.mbt`
（"LC-63: 全部子集上 min_end 与候选表都与全扫参考实现逐位相同"）。

---

## INV-3 `AliveOrders::candidates` 与 `min_end_of`/`collect_candidates` 逐位等价

**陈述.** 对任意 `(ops, remaining)`，令 `(_, min_end) = min_end_of(ops, remaining)`，
则 `AliveOrders::candidates(ops, min_end)` 与 `collect_candidates(ops, remaining, min_end)`
**长度相同且逐位相同** —— 不只是集合相同，**顺序**也相同。

**为什么必须成立.** 候选表的**顺序**决定搜索树的形状，进而决定
`ctx.best_prefix` / `ctx.best_fail`（即见证内容）、`explored` 计数、
以及「同一输入两次运行同结论」这条确定性承诺。集合相同而顺序不同，
历史们会给出**不同的见证**（都合法，但不可复现）。

**为什么没说.** 旧的 `collect_candidates` 靠 `sort_by(compare_ops)` 的
**稳定性**拿到同键条目的下标升序 —— 「`sort_by` 稳定」这件事是语言实现
契约，不是本仓写下的规则。新链表把 tie-break 显式写进排序键
`(start, id, 下标)`，但两条实现之间「必须逐位相同」这层关系只在
代码注释里提过一句。

**证明（穷举封闭域 + 全排列）.** 两条类测试：

1. 4 份夹具 × 64 个子集 = 256 格，逐位对照（含**空表 ⇒ `(-1, 0L)`** 与
   「候选表为空」两端）；
2. 同一子集用**全部 720 种**删除顺序（`n=6` 全排列）× 4 份夹具构造，
   断言结构与顺序无关。

夹具刻意包含四类 tie-break 陷阱：全部 `end` 相同、重复 `id`、重复
`start`、`Int64` 极值时间戳 + 负 id。

**反例（已复现并变红）.** 把 `idx_by_start` 的排序键从
`(start, id, 下标)` 退化成**只按 `start`**（丢掉 tie-break），类测试红在
「候选表第 k 位不符」。这正是「集合相同、顺序不同」的反例。

**锁定测试.** 同上两条 + `src/lc63_alive_orders_wbtest.mbt`
（"LC-63: 同一子集的链表结构与删除顺序无关（n=6 全排列 720 种）"）。

---

## INV-4 `add` / `take` 是严格嵌套的（栈式），锚点因此始终有效

**陈述.** `AliveOrders::take(x)` 与 `give_back(x)` 的调用序列满足
**括号匹配**：任意 `take(x)` 之后、`give_back(x)` 之前，`x` 之后被 `take`
的所有节点必须已经 `give_back`。

**为什么必须成立.** `give_back` 用的是 `take` 那一刻记下的
`end_prev[x]` / `end_next[x]` 作为**锚点**。若嵌套被打乱（先删 a 再删 b、
然后先还 a），`a` 的锚点 `b` 此刻不在链表里，`end_next[a] = b` 就把链表
接到了一个**表外节点**上 —— 两条链表的成员集合随即崩掉（INV-2）。

**为什么没说.** 这条约束完全由 `dfs` 的**控制流**保证（帧是栈，只在
「下探」时删、只在「弹出该帧」时还），但代码里没有断言、没有类型、
也没有测试指明「乱序还原是非法的」。第一版类测试正是按**任意顺序**
还原的，于是自己撞出了这个边界。

**证明（引理 + 单调计数）.** 沿 `dfs` 的每条路径，`take` 与 `give_back`
各调用一次且交替顺序与栈的 `push`/`pop` 一致；`stack.length()` 单调
增/减 1，因此任意 `give_back(x)` 发生时，`x` 之后被删的节点数已归零。
这条是**结构性**的，不需要穷举。

**反例（已复现并证伪了我的第一版测试）.** 按任意顺序还原会让
`remaining` 与链表脱节；本文件的测试因此改成「take 全部 → 按**严格逆序**
give_back 全部 → 再 take 回去」的栈式形态。

**锁定测试.** `src/lc63_alive_orders_wbtest.mbt` 的第二条（逆序还原段）。

---

## INV-5 `timed_out` 与「已给出结论」互斥（结论优先于预算）

**陈述.** 若 `dfs` 在第 `k` 个节点上已经能给出结论（`depth == total`），
则 `stats.timed_out == false`，且 `check` 必须返回该结论 —— 即使第 `k` 个
节点恰好越过 `time_budget_ms`。

**为什么必须成立.** 否则「同一份历史，快机器给 `Linearizable`、慢一点给
`Unknown`」：产品判定由机器速度决定。`exit code 3`（`Unknown`）的语义是
「不能四舍五入到任何邻居」，而不是「跑慢了」。

**为什么没说.** `docs/exit-codes.md` 只说了三态各自的语义，没说
**优先级**；`CheckConfig` 的注释也只说预算是「搜索的上界」。

**证明（穷举封闭域，参数化整个范围）.** `lc_class_lc59_wbtest.mbt`：
对 4 个模型 × 2 份历史（直线 / 分支），把 `forced_timeout_node` 走过
**节点总数的每一个取值** `k ∈ [1, N]`，断言：

- 恰好停在 `k` 个节点（`explored == k`）；
- 若基线在 `k` 个节点内已给出答案（`base_stats.explored <= k`），
  结论必须与基线相同，**不许**降级成 `Unknown`。

这条比原用例（只测 `k = 2`）严格 `N` 倍。

**反例（已复现并变红）.** 把 `dfs` 的终止检查与预算检查换回旧顺序，
类测试红在 `model=register n=4 k=5`，消息逐字为
「不强制时 5 个节点就得出 Linearizable，强制第 k 个节点超时却降级成 Unknown」。
同时第二条（`timed_out` 自洽）也红。

**锁定测试.** `src/lc_class_lc59_wbtest.mbt` 两条。

---

## INV-6 缓存键完全决定子问题（单射），且键**只在真要用时**才算

**陈述.** `cache_key(state, remaining)` 对「状态 + 剩余集合」是**单射**；
且 `dfs` 的节点入口**不得无条件**构造它 —— 只在 `cache` 非空（查询）或
「全部候选失败」（写入）时构造。

**为什么必须成立.** 前一半若破：碰撞会让一条**不同的**子问题复用别人的
「已判死」记录 ⇒ **漏报**。后一半若破：键长 O(n)、节点数 n ⇒ **O(n²)**。
LC-36 与 LC-39 分别锁了这两半。

**为什么没说.** `API.md` 里没有「缓存键必须单射」这一条；`CheckConfig`
的 `max_states` 注释只讲容量，不讲键的性质。

**证明（引理 + 计数判据）.** 单射：键结构是
`state_to_string(state) + "|" + "#<count>.<bits>"`，三段由 `|`、`#`、`.`
分隔，而 `.` 与 `|` 都不可能是位串字符 ⇒ 可无歧义切分 ⇒ 单射
（`lc36_cache_key_injective_test.mbt` 直接对编码做性质测试）。
「只在要用时算」：`lc39_cache_key_linear_wbtest.mbt` 用**调用计数**而非
时钟，断言 `cache_key` 调用次数不随 n 平方增长。

**反例.** 键里去掉 `#<count>.` 段、只留位串：`[true]` 与 `[true, false]`
的位串前缀关系会让两支混淆（`lc36` 的对照用例）。

**锁定测试.** `src/lc36_cache_key_injective_test.mbt`、
`src/lc39_cache_key_linear_wbtest.mbt`。

---

## INV-7 四态结论是一个**划分**（每份合法输入恰有一种结论）

**陈述.** 对 `CheckConfig` 允许的任何输入，`minimize_outcome` 恰返回
`Consistent` / `MinViolation` / `NoWitness` / `Inconclusive(reason)` 之一；
且 `NoWitness`（「不存在合格见证」）与 `Inconclusive`（「没搜完」）**不可互换**。

**为什么必须成立.** 两者在 CLI 上是**不同退出码**（1 vs 3）。
把「没搜完」写成「不存在」等于编造结论；反之把「不存在」写成「没搜完」
则让用户以为放开预算就能拿到见证 —— 但无论怎么加预算都不会有。

**为什么没说.** `API.md` 只列了四态的类型，没写「互斥且完备」这条，
也没写「`Inconclusive` 绝不等于 `NoWitness`」。

**证明（穷举封闭域 + 交叉判据）.** `lc_class_oracle_test.mbt`：

- `LC-52 类` 对 4 模型 × 6 seed 的小历史（n ≤ 8）枚举**全部 `k-1` 元子集**，
  断言返回的见证是**全局最小**（若存在更小的合格子集则红）；
- `LC-53` 的既有用例单独锁「池超上限 ⇒ `Inconclusive` 而不是 `NoWitness`」。

**反例（本轮实测）.** 第一版 `LC-52 类` 把 `Inconclusive` 当失败，于是
在 `pool=6` 的历史上红 —— 实现是对的（池太小、搜索没穷尽），**判据错了**。
这反过来证明四态确实互斥：`Inconclusive` 的格不该按「全局最小性」判。

**锁定测试.** `src/lc_class_oracle_test.mbt`
（"LC-52 类: minimize 的结果必须是全局最小"）、`src/lc53_minimize_cap_test.mbt`。

---

## INV-8 `check` 的判定等于线性一致性的定义（暴力 oracle）

**陈述.** 对任意 `n ≤ 8` 的历史，`check` 返回 `Linearizable` ⟺
「存在一个尊重 `happens_before`、且让模型 `accepts` 全部声明结果的**全序**」。

**为什么必须成立.** 这是所有其它判据的**前提**：WGL 的候选条件
（`op.start <= min_end`，`min_end` 取自**全部**未线性化操作）一旦写错，
其余判据都可能以「实现自洽但全错」的方式通过 —— 例如把 `min_end` 取成
「候选的 `end` 最小」而不是「全部剩余的 `end` 最小」，剪掉的正是本该
探索的分支，而所有缓存/计数判据照旧自洽。

**为什么没说.** `API.md` §3 只说「用 Wing-Gong-Lowe 算法」，没说
「等价于定义」。而候选条件是算法里**唯一**可能写错而局部测试看不出的
一步。

**证明（独立 oracle，穷举全排列）.** `lc_class_oracle_test.mbt` 的
`lc_oracle_linearizable` 枚举 `n!`（`n ≤ 8` ⇒ 最大 40320）个全序，
只加 `happens_before` 一条约束 —— 与 `check` **不共享任何代码**。
交叉判据跑 4 模型 × 4 seed × 3 并发度 × 3 种历史（合法 / 注入 / 随机），
共 144 格。

**反例.** 见 INV-3 的重放（候选表 tie-break 错位即让 `check` 与 oracle 分家）。

**锁定测试.** `src/lc_class_oracle_test.mbt`
（"类: check 的判定与暴力排列 oracle 在全部小历史上一致"）。

---

## INV-9 空历史 + 无理由 ⇒ 不产出任何 verdict

**陈述.** `History::new()`（零操作）经 `check` 必须返回
`Linearizable`（空全序唯一合法）而**不是** `Unknown`；反过来，
任何 `Unknown(reason)` 的 `reason` 必须非空。

**为什么必须成立.** `Unknown` 在 CLI 上是 `exit 3`，按
`docs/exit-codes.md` 的措辞是「不能四舍五入到任何邻居」。空历史有唯一
合法全序，把它报成「不知道」会让 `--budget-ms` 的语义被误读成
「操作太少也算跑不完」。

**为什么没说.** `API.md` 没有空历史这一条；`CheckOutcome` 的类型也允许
`Unknown("")`。

**证明（穷举：唯一的封闭域就是 1 个点）.** 空历史只有一个，穷举即证明。
`checker_test.mbt` 已有 `check_default(History::new(), ...)` 断言
`Linearizable`；本轮的 LC-58 类测试在 4 个模型上都跑过「0 条 / 3 条」
两端。

**锁定测试.** `src/checker_test.mbt`（空历史 → `linearizable`）、
`src/lc_class_oracle_test.mbt` 的 LC-58 类（非法区间 ⇒ `Unknown` 且
`reason` 非空）。

---

## INV-10 「同一输入两次运行同结论」—— 确定性不依赖哈希顺序

**陈述.** 对同一 `(history, model, config)`，两次 `check` / `minimize_outcome`
必须给出**逐字节相同**的输出（含见证内容与顺序）。

**为什么必须成立.** 整个工具是「证据出口」：CI 拿它当闸门，
下游拿 `--json` 的 `witness` 重放。若同输入两次不同，闸门就成了掷骰子。

**为什么没说.** 这条从未写进 `API.md`，而实现依赖两个**隐式**事实：
(1) `Array::sort_by` 是稳定排序（INV-3）；(2) `Map` 的遍历顺序不影响
任何决策（`AliveOrders` 用**下标**而非 `Map` 做顺序，正是为此）。

**证明（穷举封闭域 + 结构论证）.** 结构性论证：搜索树的每个节点上，
候选表由 `by_start` 的**下标顺序**遍历（确定性），
`first_value_fail` / `first_illegal` 只记**首个**（顺序敏感但顺序确定），
缓存只存 Bool 不影响遍历。`lc_class_oracle_test.mbt` 的交叉判据对每份
历史跑**两遍** `check` 并断言同结论。

**反例.** 若候选表来自 `Map` 遍历，顺序随哈希种子变 ⇒ 见证内容变。
本次 LC-63 的实现刻意用下标链表而非 `Map`，就是为了不引入这一层。

**锁定测试.** `src/lc63_alive_orders_wbtest.mbt`
（"LC-63: 真实搜索里结论自洽，且每个见证都能复现" 的两遍断言）、
`src/checker_test.mbt` 的确定性用例。

---

## 未列入本文件的三类

- **纯风格约定**（命名、文件组织、注释格式）：不影响任何已声明行为。
- **「这样更快」**：性能不是契约；本轮实测数字在 `bench/baseline.csv`，
  不进 `INVARIANTS.md`。
- **`API.md` 已明写的**：`happens_before` 的真值表、退出码表、
  JSON 字段名 —— 已写下就不算「没人写下的规则」。