# RUNTIME-54 变异测试记录（回应独立复核意见）

## 一、这份文件解决什么问题

独立复核报告（`RUNTIME-54_独立复核报告.md`，SHA256 `753249B8…78D4`）第 5 节第 2 条指出：

> **Lifecycle/Reviewer 两套测试的红基线偏弱。** 两套 `red-test-output.txt` 均只有 1 条
> `FAIL MODULE-LOAD :: module missing`。这只能证明「实现不存在时测试会失败」，
> 不能证明「BUG-R53-001/002 的原始缺陷行为会被这些用例捕获」。

这个批评是成立的。模块缺失型 RED 是构造出来的（把 `-ModulePath` 指向 `__absent__`），
只验证了「测试能加载模块」，没有验证「断言能钉住行为」。

本文件用**变异测试**补上这个缺口：把实现改坏、保持模块可加载，看测试是否变红。

## 二、方法

对每个关键不变量，构造一个「模块仍可加载、但语义被破坏」的变异体，
用同一套测试跑它，记录是否被捕获：

- 若测试变红 → 该不变量确实有回归防护力；
- 若测试仍全绿 → 防护力缺口，必须补断言（本轮就补了一处）。

变异体保存在 `evidence/rc-lifecycle/mutation/` 与 `evidence/rc-reviewer/mutation/`，
测试输出同目录 `*-result.txt`，可原样复现。

## 三、结果

### 3.1 Lifecycle：心跳冒充进展

| 项目 | 内容 |
|---|---|
| 变异 | `'heartbeat' { $t.HeartbeatUtc = $NowUtc }` → 追加 `$t.LastProgressUtc = $NowUtc; $t.ProgressEvents++` |
| 破坏的语义 | 心跳被当成进展（正是 BUG-R53-001 里「父侧看不出子侧是否还活着」的等价退化） |
| 结果 | **被捕获** |
| 失败断言 | `FAIL HEARTBEAT-heartbeat-not-progress :: status=TIMED_OUT noProgress=2s` |
| 输出 | `R54-LIFECYCLE-SUMMARY failures=1 total=27`，exit 1 |
| 证据 | `evidence/rc-lifecycle/mutation/mut1-result.txt` |

### 3.2 Lifecycle：无界上限校验被移除（防护力缺口 → 已补）

| 项目 | 内容 |
|---|---|
| 变异 | 删掉 `if ($TotalDeadlineSeconds -le 0) { throw … }` 的拒绝逻辑 |
| 破坏的语义 | 允许把 deadline 设成 0/负值，等价于「无界等待」——**正是 BUG-R53-001 的根因形态** |
| 首轮结果 | **未被捕获**：`failures=0 total=27`，exit 0 |
| 诊断 | 原 27 项断言只观察「运行期是否 TIMED_OUT」，从未断言「构造器是否拒绝非法值」。校验被移除后，正常路径依然工作，测试全绿 |
| 修正 | 在 `Test-R54Lifecycle.ps1` 的 RC-3 组补 4 条构造期断言：拒绝 `TotalDeadlineSeconds` 为 0 / 负值、`NoProgressSeconds` 为 0、`MaxRetries` 负值 |
| 重测结果 | **被捕获**：`FAIL RC-3-rejects-zero-deadline`、`FAIL RC-3-rejects-negative-deadline`，`failures=2 total=31`，exit 1 |
| 证据 | `evidence/rc-lifecycle/mutation/mut2-result.txt` |

这一条是本轮变异测试的**实际收益**：它证明复核的批评不是空泛的，
并直接导致测试从 27 项扩到 31 项、补齐了针对 R53 根因的回归防护。

### 3.3 Reviewer：降级切换上限被移除

| 项目 | 内容 |
|---|---|
| 变异 | 删掉 `if ($MaxSwitches -lt 0 -or $MaxSwitches -gt 1) { throw … }` |
| 破坏的语义 | 允许 `MaxSwitches=2`，即**降级不再有界**（用户明确要求「自动降级必须有边界」） |
| 结果 | **被捕获** |
| 失败断言 | `FAIL POLICY-maxswitches-gt1-rejected :: MaxSwitches=2 must be rejected this round` |
| 输出 | `R54-REVIEWER-SUMMARY failures=1 total=56`，exit 1 |
| 证据 | `evidence/rc-reviewer/mutation/mut1-unbounded-switches-result.txt` |

### 3.4 Reviewer：原子写退化为普通复制

| 项目 | 内容 |
|---|---|
| 变异 | `Move-Item -LiteralPath $tmp -Destination $Path -Force` → `Copy-Item … -Force` |
| 破坏的语义 | checkpoint 不再原子替换，临时文件残留、崩溃时可能读到半写文件（RC-6 断点恢复的前提被破坏） |
| 结果 | **被捕获** |
| 失败断言 | `FAIL CHECKPOINT-no-temp-left :: leftover tmp files=3` |
| 输出 | `R54-REVIEWER-SUMMARY failures=1 total=56`，exit 1 |
| 证据 | `evidence/rc-reviewer/mutation/mut2-nonatomic-write-result.txt` |

## 四、汇总

| 变异 | 目标不变量 | 首轮 | 补断言后 |
|---|---|---|---|
| 心跳计入进展 | 心跳 != 进展 | 捕获 | 捕获 |
| deadline 校验移除 | 上限必须为正有限值 | **漏检** | **捕获**（新增 4 条断言） |
| MaxSwitches 上限移除 | 降级有界 | 捕获 | 捕获 |
| 原子写退化 | checkpoint 原子性 | 捕获 | 捕获 |

覆盖情况：4 个变异体，3 个首轮即捕获，1 个暴露真实缺口并已补齐。

## 五、仍需说明的局限

1. 变异测试只覆盖了 4 个关键不变量，**不是**穷尽式的（未对 error 分类映射、finding 去重、
   路径映射多跳、包清单漏列检测等逐项做变异）。
2. 变异体是手工构造的单点修改，不能代表现实中的复合退化。
3. 未做变异得分统计（如 killed/total 比例），因为样本量太小，比例没有统计意义。
4. 复核报告第 5 节的其余 4 条意见（占位文件同名、期望值可覆写、原子性仅文件级、两套测试未独立复跑）
   已在最终报告中逐条回应，其中「占位文件同名」已通过用真实复核报告替换交付文件解决。

## 六、结论

复核意见「红基线偏弱」**成立且已部分修复**：

- 用 4 个可加载的行为级变异体替代「模块缺失」作为强度证据；
- 其中 1 个暴露出真实缺口，已补断言并验证可捕获；
- 剩下的覆盖不足已在第五节如实列出，不以部分覆盖冒充全覆盖。
