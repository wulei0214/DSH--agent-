# RUNTIME-56 执行报告（EXECUTION-REPORT）

**执行性质**：正式开发任务 · 真实项目受控开发闭环 V1.0
**执行入口**：R56 Main Orchestrator 根会话
**执行基线**：`wulei0214/DSH--agent-` `main` @ `5e4d222`（开工时实际读取）

---

## 〇、先回答负责人的六个问题

### 1. DSH 是否已经能够由 Main 自主拆分并派发开发任务？

**是，在受限范围内成立。**

本轮 Main 自主完成了：读仓库/文档/HEAD/工作区状态 → 自主选定任务 → 静态划分文件所有权 →
并行派发两个真实 Worker → 收集结果 → 独立验收 → 编排真实端到端。
派发**不是**由用户逐个启动，而是 Main 通过 `Invoke-R56Main.ps1` 自动完成。

限定：真实并发双 Worker **同时成功**的现场本轮未取得（两次并行均遇 429），
并行调度正确性由集成测试 I-01/I-03 覆盖，但缺真实并发成功案例。

### 2. Worker 是否真正修改了代码？

**是。** 两组真实证据：
- Worker A 写出 `impl/workspace/R56.Workspace.psm1`（18,932 B）+ `tests/Test-R56Workspace.ps1`；
- Worker B 写出 `impl/retry/R56.Retry.psm1`（28,269 B）+ `tests/Test-R56Retry.ps1`；
- T-07 的真实 Worker 写出 `impl/Test-R56SelfCheck.ps1`（17,738 B），`changedFiles` 精确命中。

Worktree 内有真实 `git status` 变更，非模拟。

### 3. Main 是否真正完成了集成和独立验收？

**是。** Main 没有复制 Worker 的 PASS：
- 独立复跑 Worker A 的测试：14/14；Worker B：35/35（并追加 3 条回归断言）；
- 对 T-07 的 Worker 产出**独立执行**，发现 4 处语法错误 + 缺 BOM，判不合格；
- Main 修复后复跑 17/17——但这是**事后手工验证（T-07b）**，**不是**编排器契约验收通过：
  编排器那次运行的终态是 `TIMED_OUT / INSUFFICIENT_EVIDENCE / NOT_MERGED`，
  且未产出任何 `main-acceptance.json`。两者不得混为一谈（详见任务台账 §3.0）。

这条路径是"独立验收"的实证：如果不独立执行，那个跑不起来的脚本会被当成交付。

### 4. Reviewer 是否独立发现了问题，Main 是否处理？

**是，且 Reviewer 行使了否决权。**

- 第一轮（独立 headless 进程）：3 次尝试全部被上游 429 打断，**未产出判定**（如实记录）。
- 第二轮（DSH 原生子代理，只读、独立上下文）：判 **`FAIL` + `veto=true`**，提出 13 条发现。
- Main 逐条核实，**13 条中 12 条确认成立**（1 条部分成立），全部接受并修复；
  未辩称通过。详见 `RUNTIME-56-REVIEW-REPORT.md`。
- **修复后未再请同一 Reviewer 复审**（时间与配额所限），因此本轮
  **未取得 Reviewer PASS**——这一点不得含糊。

### 5. 最终代码是否可以由负责人审查？

**是。** 变更已提交到本地 `feature/runtime-56` @ `f14968c`（168 个文件），
主工作区 `main` 未被改动，未推送、未合并。
负责人可 `git -C F:\DSH\tmp\r56-wt diff 5e4d222..HEAD` 审查。
证据索引见 `RUNTIME-56-EVIDENCE-INDEX.md`（61 条，哈希自校验 0 不符）。

### 6. 本轮还有哪些能力不能证明？

见本文第八节。最重要的是：**Worker 自主运行测试不可能**（`workspace-write` 下 `pwsh` 被确定性阻断），
以及**无 OS 级隔离**。

---

## 一、任务选择依据（TASK-01）

### 1.1 自主发现过程

Main 实际读取：
- `README.md`（183 行）→ 当前状态与"使用边界"；
- `runtime-001/rounds/RUNTIME-55/review-package/RUNTIME-55_最终执行报告.md`（122 行）；
- `RUNTIME-55/impl/Invoke-R55Worker.ps1`（473 行）→ **发现硬编码 read-only**；
- `RUNTIME-55/impl/Invoke-R55Main.ps1`（483 行）→ **发现重试计数与聚合判定缺陷**；
- 基线测试实跑：`12+48+40+44+47=191` 全绿；
- Git 状态：`main` @ `5e4d222`，仅 `tasks/` 未跟踪。

### 1.2 为什么选这个任务

R55 最终报告 §八第 1 条自己写着「**无 OS 级隔离**：全部同账户子进程执行；
`read-only` 只拒写、不做读隔离」，而 `Invoke-R55Worker.ps1` 第 52/60-62 行把权限模式
硬编码为 `read-only` 并 `throw` 掉其它值。这意味着：

> **R55 的编排链路在代码层面无法派发任何有写权限的 Worker。**

这正是任务书 TASK-03「真实代码修改与本地集成」的**直接阻塞点**。选它满足三点：
真实（代码里有硬约束）、明确（可验证）、本轮可完成（已实测 workspace-write 可行）。

### 1.3 没有重复 R54/R55 已完成的成果

R56 的增量是 **可写派发 + 两个编排缺陷修复**，两者在 R55 中都不存在
（R55 明确"只读"，且其重试/聚合缺陷在本轮被实测复现）。

## 二、真实开发过程（TASK-02 / TASK-03）

### 2.1 关键前置实测（决定架构）

| 假设 | 实测结果 | 影响 |
|---|---|---|
| headless Worker 能否写文件 | **能**（`workspace-write` 下 `write` 成功） | 任务可行 |
| 沙箱边界是否等于 cwd | **是**（cwd 内可写、cwd 外被拒，错误含 `path outside workspace`） | 用 Worktree 作 cwd 即可形成开发边界 |
| 文件系统类工具是否都可用 | `write/read/edit/glob/grep` 全可用 | Worker 能真实改代码 |
| 能否运行 shell | **不能**（`pwsh` 恒 FAIL） | 测试必须由 Main 执行 |

### 2.2 并行派发

- 两个 Worker 的 `writeScope` **静态不重叠**（workspace 模块 vs retry 模块）；
- Main 通过单写者租约（`New-R56Lease`）强制"同一作用域同时只有一个写者"；
- 派发器是**唯一入口**，权限硬编码为 `workspace-write`，不接受 `danger-full-access`。

### 2.3 集成的真实难度

Main 不是把两份代码拼起来就算完成，而是在集成时发现了 **12 个真实缺陷**（见任务台账 §4），
其中 D-01（重试上限失效）与 D-02（未完成任务不计入判定）就是本轮要修的两个目标缺陷，
而且它们是**在集成测试实际跑失败之后**才被确认修好的。

## 三、Main 修复的缺陷（要点）

| 编号 | 缺陷 | 证据 |
|---|---|---|
| D-01 | 重试计数被循环重置 → 实测派发 25 次（上限 2） | 集成测试 I04 首轮失败输出；注：专用复现台 `repro-summary.json` 因脚本自身 bug 记为 0，**该文件不作为证据** |
| D-02 | `SKIPPED`/`DISPATCH_FAILED` 不计入判定 → `TASK_DISPATCH_FAILED` 与 `MAIN_INTEGRATION MERGED` 并存 | `evidence/repro/round/evidence/main-runs/repro-d01/main-events.jsonl`（同帧并存） |
| D-08 | 首次派发被"重试分类"误拒（`NOT_TRANSIENT`） | `R56_DISPATCH_REFUSED attempts=0/3` |
| D-09 | 双写者重复登记台账 → 上限 2 的任务第二次即被拒 | `attempts=1/2 reason=NOT_TRANSIENT` |
| D-10 | `MaxDependencyRounds` 被当成总轮数 → Worker 第 25 秒被丢弃 | 诊断输出 `running=1 resultsSet=0` 连续 50 轮 |
| D-11 | `ArrayList.Remove` 静默失败 → 主循环不退出 | 收割段未生效 |
| D-12 | 陈旧租约永久占住作用域 | 崩溃后 `R56: 写作用域租约冲突` |

全部修复都补了**回归断言**，不是改完就算。

## 四、测试结果（TASK-05）

| 套件 | 用例 | 失败 |
|---|---|---|
| Workspace | 14 | 0 |
| Retry | 35 | 0 |
| Integration | 13 | 0 |
| SelfCheck | 17 | 0 |
| **合计** | **79** | **0** |

详见 `RUNTIME-56-TEST-REPORT.md`。

## 五、独立审查（TASK-04）

Reviewer 为独立新根会话、`read-only`、只读冻结交付物、有否决权。
结论与发现见 `RUNTIME-56-REVIEW-REPORT.md`。

## 六、状态分离（TASK-05）

| 状态 | 含义 | 本轮实例 |
|---|---|---|
| `Worker COMPLETE` | Worker 自报完成 | T-07 Worker 写了文件但无 final 帧 → 实际 `TIMED_OUT` |
| `Main ACCEPTED` | Main 独立验收通过 | **T-07a 未取得**（无 `main-acceptance.json`，终态 `INSUFFICIENT_EVIDENCE`）；T-07b 是事后手工验证 17/17，口径不同 |
| `Integration MERGED` | 已并入交付分支 | 代码与文档已提交 `003870e`（提交 ≠ 契约验收通过） |

硬约束由 `New-R56TerminalRecord` 强制：`REJECTED` 必须有原因；非 `ACCEPTED` 不得 `MERGED`。

## 七、最终交付

| 交付物 | 路径 |
|---|---|
| 执行报告 | `deliverables/RUNTIME-56-EXECUTION-REPORT.md`（本文） |
| 任务台账 | `deliverables/RUNTIME-56-TASK-LEDGER.md` |
| 测试报告 | `deliverables/RUNTIME-56-TEST-REPORT.md` |
| 审查报告 | `deliverables/RUNTIME-56-REVIEW-REPORT.md` |
| 证据索引 | `deliverables/RUNTIME-56-EVIDENCE-INDEX.md` |
| 环境约束 | `deliverables/R56-ENVIRONMENT-CONSTRAINTS.md` |
| 代码变更 | `impl/`、`tests/`（见提交） |
| 本地提交 | `feature/runtime-56` @ `f14968c`（168 文件） |

## 八、本轮**不能**证明的能力（如实列出）

1. **Worker 自主运行测试**——`workspace-write` 下 `pwsh` 工具必然失败，原因是 DSH 宿主侧
   Windows ACL 物化缺陷（Win32Error 5）。已尝试修复 worktree 与 TEMP 的 ACL（两次均有备份），
   错误只是前移到临时子目录，按诊断技能要求停止重试。**未解决**。
2. **真实并发双 Worker 同时成功**——两次并行派发都因免费通道 429 未能产出；
   并行调度逻辑有确定性覆盖，但缺真实并发成功现场。
3. **OS 级隔离**——全程同账户、同令牌。Worktree 与分支是**开发协作边界**，不是安全隔离。
   `read-only` 只拒写、不做读隔离（R55 结论未被推翻）。
4. **长时间稳定性/配额浸泡**——未做。
5. **Worker 越界写入的绝对阻断**——沙箱能阻止 cwd 外写入（已实测），但这是路径沙箱，
   不等于"任何越权都拦得住"。
6. **A1 账户池/跨账户执行**——未授权、未执行。

## 九、遗留风险

| 风险 | 影响 | 现状 |
|---|---|---|
| `workspace-write` 下无法跑 shell | 真实开发闭环缺"Worker 自测"环 | 已披露，靠 Main 承担 |
| 免费模型 429 | 真实运行不稳定 | 有界重试，失败如实记录 |
| 契约 `inputRoot` 用整个 worktree | 契约哈希随仓库变动而变 | 已知限制，未在本轮重构 |
| 证据目录在 worktree 外 | 若被清理则证据链断 | 已登记路径与哈希 |
| 租约回收依赖 PID 存活判断 | PID 复用理论上可绕过 | 已用启动时间三元组校验 |

## 十、当前仓库状态

| 项 | 值 |
|---|---|
| 主工作区 | `F:\DSH\test_demo\draft\gh-sync`，`main` @ `5e4d222`，工作区仅 `tasks/` 未跟踪（**未改动**） |
| 开发 Worktree | `F:\DSH\tmp\r56-wt`，分支 `feature/runtime-56` |
| 远程推送 | **未执行** |
| 合并 main | **未执行** |

最终提交：`f14968c`（`feature/runtime-56`），168 个文件；工作区干净（`git status` 无输出）。**未推送远程、未合并 main**。