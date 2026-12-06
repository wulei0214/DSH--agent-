# RUNTIME-55 真实任务试运行报告（TASK-06）

> 三个场景均由**真实 DSH headless 进程**完成，不是模拟 Worker。
> 所有运行使用 `amazee/deepseek/deepseek-v4.1-flash:free`，真实模型调用次数见末表。
> 每次运行的 main-run 目录在 `evidence/main-runs/` 下，含 main-events / summary / worker 证据。

## 场景 A：项目代码调查（单 Worker，串行真实）

**目标**：Main 自动派发一个只读 Worker 调查 `R55.Acceptance.psm1` 模块的入口/调用关系/核心逻辑/风险/测试覆盖。
**输入**：`evidence/scenario-a/input/`（module + tests + NOTES.md 冻结快照）。
**契约**：7 项检查——entryPoints≥1、callChain、coreLogic、risks（含 severity/file，≥1）、relatedTests、evidenceCount≥1、evidenceInside（证据路径必须落在授权输入内）。

**运行轨迹（真实迭代，如实记录）：**

| 运行 | 现象 | 处置/说明 |
|---|---|---|
| run1 | STALLED（180s 无进展） | 单次长模型生成超阈值；Main 正确收敛 INSUFFICIENT_EVIDENCE，无无限等待 |
| run2 | 真实 429 RATE_LIMIT | 分类为瞬时（可重试），非业务失败 |
| run3 | COMPLETED 但 INSUFFICIENT_EVIDENCE | Worker 把 JSON 包在 ```json 围栏里，交付不可解析（真实模型常见行为） |
| **run4** | **COMPLETED / ACCEPTED / MERGED** | 加入围栏剥离后成功 |

**run4 结果**：`exit 0`，耗时 416s。Worker 产出的调查结论被 Main 按契约验收通过（ACCEPTED）。
证据：`evidence/main-runs/scenario-a-run4/`（main-events.jsonl、main-run-summary.json、
workers/A-investigate/attempt-1/{dispatch-result.json,worker.stdout.jsonl,collected/delivery.json}）。

> 附：run3 的 Worker 输出经人工核对，质量很高——它甚至独立发现了 R55 验收模块自身的 7 个真实风险
> （INSUFFICIENT_EVIDENCE 分支不可达、requiredOutputFields 未被校验、Get-R55WorkerStatus 忽略 ExitCode 等）。
> 这说明 Worker 在真实只读调查中产出了有价值内容。

## 场景 B：项目文档一致性核查（两 Worker 并行真实）

**目标**：两个独立 Worker 分别核查「文档一致性」与「交付覆盖度」，Main 汇总。
**输入**：`evidence/scenario-b/input-A/`（设计说明 vs 实际实现，**植入 4 处不一致**）、
`input-B/`（要求清单 6 份 vs 已交付清单 5 份，**植入 1 处缺失**）。
**派发**：`MaxParallel=2`，两 Worker 同时运行（星型并行）。

**运行轨迹：**

| 运行 | 现象 | 处置 |
|---|---|---|
| run1 | 两 Worker 都 ACCEPTED/REJECTED 不一致 | 首次输入文档本身一致、契约却要求 inconsistencies≥1（Main 的契约设计缺陷，非 Worker 问题） |
| run2 | B-coverage 出现 `Count` 异常 | 单元素数组解包 bug（真实运行发现，已修复 + 补回归断言） |
| **run3** | **两 Worker 均 COMPLETED / ACCEPTED / MERGED，exit 0** | 干净成功，耗时 87.9s |

**run3 结果（真实发现）：**
- `B-doc-consistency` 找出全部 **4 处**植入不一致（Worker 权限、验收方式、测试规模 150→154、事件时间 mtime→UTC），severity 2 high / 2 medium。
- `B-coverage` 找出缺失的 `唯一派发入口实现报告.md`。
- 两个 Worker 均 ACCEPTED / MERGED。

证据：`evidence/main-runs/scenario-b-run3/`（两 Worker 各自 attempt-1 完整证据 + main-events + summary）。

## 场景 C：独立代码审查（独立新根会话 Reviewer）

**目标**：启动**独立新根会话**的真实 Reviewer（非 Main 子代理），read-only 只读冻结包，输出 findings/严重度/文件位置/证据/建议。
**冻结包**：`review-package/`（14 条目，含 impl 4 + tests 6 + evidence-samples 4；PACKAGE-MANIFEST.json + 包外锚）。
**Reviewer 运行器**：`impl/Invoke-R55Reviewer.ps1`——独立 PID/独立 session/read-only/有界 1200s。
**证据目录**：`evidence/scenario-c/run1/`。

结果详见 `RUNTIME-55_独立Reviewer复核报告.md`。

## 真实模型调用统计（如实记录，未为凑数重复调用）

| 场景 | 运行 | 模型调用 | 结果 |
|---|---|---|---|
| 权限负向测试 | perm-1（初版）/ perm-final | 2 | 4 次结构化拒绝、磁盘真值不变 |
| A | run1/run2/run3/run4 | 4 | run1 STALLED、run2 429、run3 解析失败、run4 成功 |
| B | run1/run2/run3 | 3×2=6（每轮 2 Worker） | run3 两 Worker 成功 |
| C | run1 | 1 | 见独立复核报告 |
| 冒烟测试 | smoke/smoke2/smoke3 | 3 | 验证派发器修复 |

**总真实模型调用约 16 次**（含失败重试与冒烟）。失败调用均如实保留，不隐藏、不重跑到"好看为止"。

## 结论

- 三类真实只读任务均完成：代码调查（A，成功）、文档一致性 + 覆盖度（B，并行成功）、独立代码审查（C，见复核报告）。
- Main 全程自动拆分、派发、监控、验收、汇总；用户未逐个启动 Worker。
- 真实运行暴露出 3 个真实缺陷（输出未实时刷盘、final 帧代码围栏、单元素数组解包），均已修复并补回归断言——这些正是"真实任务"相对"测试"的价值。