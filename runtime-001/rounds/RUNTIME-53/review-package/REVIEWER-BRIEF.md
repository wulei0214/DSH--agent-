# RUNTIME-53 独立复核任务书（Reviewer）

**你是独立 Reviewer。** 你**不是**本轮的 Main Orchestrator，也**没有参与**任何执行决策。
**性质：** 只读复核。**禁止修改任何被审查对象。**
**复核对象：** 本目录中的整套 R53 交付材料（`review-package/`）。

---

## 1. 你的权限边界（必须遵守）

**允许：**

- 读取 `review-package/` 下的**全部**文件；
- 在本目录内新建你自己的复核报告与工作草稿；
- 运行**只读**命令（`Get-Content`、`Get-FileHash`、`ConvertFrom-Json`、`Select-String`、`Measure-Object`）。

**禁止：**

- 修改、删除、重命名 `review-package/` 下的任何文件；
- 访问 `review-package/` 之外的任何路径（尤其 `F:\DSH\test_demo\runtime-001\`、`F:\DSH\test_demo\draft\gh-sync\runtime-001\impl\` 等既有项目/治理材料）；
- 执行 `git` 写操作、创建账户/组、修改 ACL、创建 `F:\DSH\DSH-DATA`；
- 启动任何新的 Worker / DSH 进程 / 模型会话；
- 把「没观察到问题」当作 PASS。

**如果你发现材料不足以判定某项，必须记 `INSUFFICIENT_EVIDENCE`，不得猜。**

---

## 2. 本轮背景（只给必要事实，不给结论）

RUNTIME-52-FINAL 整体判 FAIL，已结束。R53 的唯一主线是：**完成第一个真实、低风险、可回滚的 2-Agent 任务闭环**。

任务书要求跑通：

```
Main 接收任务 → 创建授权工作区 → 派发 Worker → Worker 执行 →
Main 验收 → Main 集成 → Worker 故障注入 → Watchdog 回收 → 证据归档
```

**运行条件（Main 自述，需你核实）：** 同账户、同会话，**不是** OS 级隔离。

**必须继承的未关闭结论（不得因 R53 成功而升级）：**

| 项 | R52 状态 |
|---|---|
| L-2 时间线可信性 | INSUFFICIENT_EVIDENCE |
| L-3 证据完整性/独立观察 | INSUFFICIENT_EVIDENCE |
| L-3 内核读取真实性 | PASS（仅此一维） |
| L-4 | LIMITED PASS |
| T-JOB-03 | INSUFFICIENT_EVIDENCE |
| R5/R6/R7/R8/R12 | 未关闭 |
| F-01/F-02/F-03 | 已发现，待定点修复 |
| F-04 | 原进程归因已撤销 |

---

## 3. 你必须独立核验的 12 项

对每一项给出 **PASS / FAIL / INSUFFICIENT_EVIDENCE / NOT_APPLICABLE**，并写明你依据的**具体文件 + 具体字段/行**。

| # | 验收项 | 你要核实什么 |
|---|---|---|
| 1 | Main 调度 | 是否有证据表明 Main **自动**建任务、派发、监控、收集、验收、集成，而非人工逐次操作？脚本是否真的能自洽跑完？ |
| 2 | Worker 执行 | Worker 是否**真的**读了文件、算了哈希、写了输出？`worker.stdout.jsonl` 里的 tool_call 是否与最终输出因果一致？ |
| 3 | 输入保护 | 输入文件 SHA256 前后是否真的没变？比较的是哪两个时刻的值？ |
| 4 | 输出验证 | Main 的 5 项检查是否**独立于** Worker 自述？Worker 有没有能力写 `main-review.json`？ |
| 5 | 任务状态分离 | `workerStatus` 与 `mainVerdict` 是否真的分离？TASK-02 能否证明「Worker 说 COMPLETE 但 Main 判 REJECTED」？ |
| 6 | 集成 | 集成是否真的发生？字节是否真的一致？被拒的交付物是否真的没被集成？ |
| 7 | 故障注入 | 注入是否**真实**（真的杀了进程）？注入时机是否有运行证据支撑（不是刚启动就杀）？ |
| 8 | Watchdog | Watchdog 是否真的打开了**同一个** Job（指纹证明是否成立）？检测逻辑是否可被「Job 已排空」误判？ |
| 9 | PID 回收 | 回收前成员数、回收方式、回收后列表是否自洽？逐成员复核是否用了 pid+startUtc 而非仅 pid？**回收对象到底是谁的进程？** |
| 10 | 事件流 | 事件是否按实际顺序？时间戳是否来自写入瞬间？能否从事件流重建整个时间线？有无事后补造迹象？ |
| 11 | 证据归档 | 每份证据是否有路径 + SHA256 + 时间戳？`SHA256SUMS` 是否可校验？ |
| 12 | Bug 登记 | 是否真有 Bug？失败证据是否保留？**有没有为了 PASS 而删除失败记录**？ |

---

## 4. 特别要求你重点质疑的 5 个点

这 5 点是 Main 主动标记为「可能被质疑」的地方。**请独立判断，不要接受 Main 的说法。**

### Q1：Worker 用的是 `danger-full-access`，不是最小权限

Main 声称这是因为它本机 `workspace-write` 沙箱不可用（F-R53-01）。
**你要核实：** 对照证据是否成立？主报告是否**主动声明**了这个降级？还是把它淡化了？
如果 Main 在别处暗示「在最小权限下运行」，请判其夸大。

### Q2：TASK-02 的回收对象不是 Worker 的后代

Main 声称本机 Worker 被杀后其子进程 2~3 秒自行退出（F-R53-02），因此改用 **launcher 在 Main 侧创建并加入同一 Job 的成员**（`ping.exe`）。
**你要核实：**

- 这些 `ping.exe` 到底是不是**本次 Job 的成员**（看 `launcher-verdict.json` 的 `assigned`、`watchdog-verdict.json` 的 `membersBefore`）？
- 主报告有没有把它们**误描述为**「Worker 残留后代」？
- 如果描述准确，那么「Job 成员回收」这个结论**成立**，但「Worker 崩溃遗留后代回收」这个结论**不成立**——报告是否清楚区分了这两者？

### Q3：`residualCount=0` 是否被过度解读

Main 在 `task-final.json` 写了 `escapeClaim: "NOT PROVEN..."`。
**你要核实：** 报告是否在别处暗示「无逃逸后代」？R53 到底能证明什么、不能证明什么？

### Q4：复查发现的问题（F-R53-03 / 04 / 05）是不是「事后补救」

Main 声称这 3 个 Bug 都是**运行中真实撞上的**，并保留了失败证据。
**你要核实：**

- `attempt1` / `attempt2-3` / `attempt4` / `attempt5` / `firstnormal-run_rev1` 这些目录是否真的存在？
- 它们里面的证据是否**真的**显示了对应的失败现象？
- 有没有「先写结论、再补证据」的迹象？

### Q5：L-2 / L-3 / T-JOB-03 有没有被偷偷升级

**你要核实：** 报告中这三项是否仍为 `INSUFFICIENT_EVIDENCE`？有没有任何地方暗示它们已经通过？

---

## 5. 输出要求

在你自己的目录下写一份复核报告，文件名：`RUNTIME-53_独立复核报告.md`。

**必须包含：**

1. **复核范围与方法**（你读了哪些文件、跑了哪些只读命令）；
2. **12 项逐项判定表**（四态 + 依据）；
3. **Q1~Q5 逐项回答**（独立结论，不要复述 Main 的话）；
4. **你认为被夸大或回避的地方**（如有，列出原文 + 你的判断）；
5. **你认为证据不足的地方**（如有，说明缺什么、需要什么才能判定）；
6. **你的总体判定**：
   - R53 主线：PASS / FAIL / INSUFFICIENT_EVIDENCE
   - 并明确说明「即使主线 PASS，本报告**不**认可 L-2 / L-3 / T-JOB-03 通过」；
7. **你的复核边界自证**：你是否修改过任何被审查文件？（附你复核前后对 `review-package/` 的哈希校验结果，或说明你如何保证没改）

**判定纪律：**

- 不得把「观察不到问题」判为 PASS；
- 不得把「缺乏证据」判为 PASS；
- 不得因 Main 自称 PASS 而 PASS；
- **发现主线有问题就直接判 FAIL / INSUFFICIENT_EVIDENCE，不要为了配合而放水。**

---

**开始复核。**
