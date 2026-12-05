# RUNTIME-52 定点整改与多 Agent 交付闭环实施任务书（转录）

- 版本：V1.0
- 任务级别：P1 / 安全证明链整改
- 前置基线：RUNTIME-51 本地提交 `4d2c6ca`
- 项目：DSH 多 Agent 编排系统
- 执行方式：新开根会话，由 Main Orchestrator 统一编排
- 转录说明：本文件由 RUNTIME-52 的 Main Orchestrator 按负责人下发的任务书逐条转录，保留全部任务编号、整改要求与验收口径；措辞做了排版归并，未增删验收条件。

## 一、任务目标

依据 RUNTIME-51-FINAL 独立对抗复核报告，对已被实际攻击证实的 L-2、L-3、L-4 三项缺陷定点整改，同时纠正 R51 交付材料 E1～E8。

本轮还必须建立标准化的每轮开发交付机制，使负责人即使不推送 GitHub 也能通过本地交付包独立核验：

1. 本轮到底修改了哪些代码；
2. 代码是否真正提交；
3. 功能是否真实执行；
4. Main、Worker、Reviewer 如何协作；
5. 执行中遇到哪些问题；
6. 哪些任务成功、失败、超时或未完成；
7. 下一轮应依据哪些失败证据调整。

最终目标不是让报告显示 PASS，而是让 DSH 的代码、实际行为和证据能够相互验证。

## 二、事实基线与开工要求

### 2.1 开工前核验

进入 `F:\DSH\test_demo\draft\gh-sync`，执行 `git status --short`、`git log -3 --oneline`、`git rev-parse HEAD`、`git diff --stat`。

必须核对：`4d2c6ca` 是否存在于本地历史；工作区是否干净；是否存在未提交改动；当前 HEAD 与 R51 冻结版本的对应关系；是否存在尚未推送的本地提交。

不得假定远程与本地一致。工作区若出现非本任务改动，先保护并登记，不得覆盖、清理或重置。

### 2.2 写入权管理

- Main 负责拆分与协调。
- 每个文件同一时间只允许一个写者。
- Worker 只能访问 Main 明确授权的任务工作区。
- Reviewer 只能读取本轮明确授权的交付物；不得读取现有 `F:\DSH` 项目、代码、治理材料和历史证据。
- 不得把 Worker COMPLETE 直接认定为 Main ACCEPTED；不得把 Main ACCEPTED 直接认定为 Integration MERGED。

## 三、本轮实施任务

### TASK-01 修复 L-2 心跳时间线判据

问题依据：7 条心跳使用相同时间戳，`heartbeatCount=7`，verify 与 recheck 均 PASS。

整改要求：

1. 心跳时间线必须严格递增，不允许相同时间戳。
2. 增加相邻心跳间隔合理性检查，最小间隔依据实际配置的心跳周期确定，不得随意硬编码。
3. 增加时间线首尾、数量、最后心跳与 Main 被终止时间之间的交叉校验。
4. 区分墙上时钟与单调时钟，评估系统时间回拨、时钟跳变对判定的影响。
5. 不得把"JSON 时间戳严格递增"描述成"真实心跳已被证明"。

必须新增攻击测试：7 条心跳同一时间戳；7 条心跳递减；递增但极短间隔；数量正确但最后心跳被提前；时间戳与实际事件顺序冲突；同时修改 `heartbeatCount`、timeline、`lastHeartbeatUtc`。

验收：上述攻击不能得到 PASS；缺乏独立时间来源时必须输出 INSUFFICIENT_EVIDENCE，而不是虚构证明能力。

### TASK-02 重新设计 L-3 Job 成员集证据链

问题依据：成员集 5→3、accounting、strictList、Main 记录同步伪造后两个判定器仍 PASS。本任务是核心阻断项。

必须先区分两种能力：

A. 真实内核读取能力：`QueryInformationJobObject` 真实读取、`JobObjectBasicAccountingInformation`、`JobObjectBasicProcessIdList`、`ERROR_MORE_DATA` 扩容、空集合/零句柄/截断处理。

B. 证据独立性与防篡改能力：证据是否来自独立通道；被判定主体能否修改；Main 与 Reviewer 是否读同一份可改写数据；成员身份是否有独立于 JSON 字段的验证依据。

不得将 A 的通过等同于 B 的通过。

具体实施：

1. 盘点现有 Watchdog、Main、Job handle、证据写入与判定流程。
2. 设计由独立观察者获取 Job accounting 与 PID 列表的方案。
3. 设计证据完整性保护方案，明确写入者、读取者、权限主体与生命周期。
4. 明确区分运行期间实时内核查询与运行结束后的离线 JSON 审计。
5. 将 external 中符合 Main 后代关系、且在 Job 运行时段被观测到、却不在 `jobPidsBefore` 中的 PID 作为明确异常处理。
6. 对 PID 身份、进程启动时间与 PID 重用风险交叉核验。

本轮权限限制：不创建 Windows 账户或组；不修改 ACL；不创建 `F:\DSH\DSH-DATA`；不执行 A0/A1；不启动真实跨账户 Worker。因此若真正的独立证据通道必须依赖尚未批准的账户或 ACL 隔离，本轮只允许完成设计、接口、离线测试和能力边界声明。

不得以同一账户、同一目录、同一份 JSON 的多次复制冒充独立通道；不得把"防止 JSON 内部字段不一致"描述为"证据不可伪造"。

验收要求：反例 A、B、A3、A4 必须纳入回归（成员集 5→3 并同步改 accounting/strictList/Main；再删除 external 成员记录；替换全部 PID 为不存在的 PID；同步修改所有内部 JSON 字段）。只要攻击仍能得到 PASS，就不能宣称 L-3 已关闭。缺少 OS 级证据隔离条件时，L-3 应保持 INSUFFICIENT_EVIDENCE 并列出缺失前置条件。

### TASK-03 修复 L-4 双判定器语义分歧

问题依据：第 39 个反例 `verify = INSUFFICIENT_EVIDENCE` / `recheck = PASS`。

整改要求：

1. 将 `main_membership_anchor` 的 PID 集合比对补入 recheck。
2. 对 `jobPidsBefore`、`mainJobMembership`、`external` 中的相关 PID 建立明确的集合关系判据。
3. 双判定器必须对相同输入给出相同的四态结论。
4. 不允许只检查 `workerInJob=true` 而忽略实际 PID 集合。
5. 不得复制 verify 的实现代码使两个判定器表面一致、实际失去独立性。
6. 对共同错误 PASS 增加攻击测试。

必须加入第 39 个反例及 TASK-01、TASK-02 的攻击用例。验收分别统计：verify 结果、recheck 结果、两者分歧数量、双 PASS 已知攻击数量、双 FAIL 或双 INSUFFICIENT 的正确拒绝数量。38 项零分歧不再作为语义等价的充分证据。

### TASK-04 修正 RUNTIME-51 交付材料 E1～E8

| 编号 | 整改要求 |
|---|---|
| E1 | 修正负向证据 SHA256，逐项从实际文件重新计算 |
| E2 | 删除不存在的报告引用及虚假新增文件记录 |
| E3 | 修正"双向覆盖"表述，使文档与实际判据一致 |
| E4 | L-2/L-3/L-4 不得再标记 PASS |
| E5 | 38 例零分歧不得用于证明语义等价 |
| E6 | 修正 FREEZE 的 worktreeNote |
| E7 | 将旧 MANIFEST 明确作废或重新生成，消除 R50/R51 混淆 |
| E8 | 统一执行报告和最终状态说明中的结论 |

文档必须明确：L-5 PASS；38 项负向测试 PASS 但覆盖范围有限；WD-02 内核读取真实性 PASS；L-2/L-3/L-4 以本轮修复及独立复核结果为准；T-JOB-03 不得因局部项目 PASS 自动升级；无逃逸后代仍未证明。

### TASK-05 建立每轮标准交付包

每轮必须建立独立目录（建议 `runtime-001/rounds/RUNTIME-52/`）：

```text
00_TASK/taskbook.md
01_CODE/{CODE_MANIFEST.json,git-status.txt,git-log.txt,git-diff-stat.txt,commit-list.txt,patches/}
02_EXECUTION/{execution-report.md,command-results.jsonl,raw-logs/}
03_ORCHESTRATION/{main-orchestrator.jsonl,worker-events.jsonl,reviewer-results.jsonl,lifecycle-report.json}
04_VERIFICATION/{test-results.json,negative-tests.json,independent-review.md,SHA256SUMS.txt}
05_ISSUES/{failures.md,blockers.md,lessons-learned.md}
06_FINAL/FINAL-REPORT.md
```

没有发生的事项标记 NOT_APPLICABLE；无法取得证据的事项标记 INSUFFICIENT_EVIDENCE；不得为填满目录制造空洞日志或伪造执行记录。

必须保留：原始测试输出；命令、参数、退出码；执行开始与结束时间；对应代码 HEAD SHA；每份证据的生成时间；文件 SHA256；Worker 与 Reviewer 的实际生命周期状态。

代码有未提交修改时必须额外交付完整 diff 和未跟踪文件清单；代码未推送时必须交付本地补丁或 Git Bundle。不得把 GitHub push 作为默认动作。

### TASK-06 上一轮问题到下一轮任务的追踪机制

新增问题追踪表，字段：`issue_id`、`source_round`、`source_evidence`、`failure_description`、`root_cause`、`correction_task`、`regression_case`、`reviewer_verdict`、`final_status`。

每个新任务必须能追溯到上一轮的问题或明确的新需求；禁止只写"优化稳定性""加强安全性""完善日志"等没有证据与验收标准的任务。

## 四、Main Orchestrator 编排要求

由 Main 统一拆分 TASK-01～TASK-06，不得要求负责人逐个派发 Worker。建议拆分 Worker-A（TASK-01）、Worker-B（TASK-02）、Worker-C（TASK-03）、Worker-D（TASK-04/05/06），但必须先检查文件写入冲突；同一文件多任务涉及时必须串行，不得并行写入。

Main 负责：任务拆分、授权工作区、文件所有权、Worker 调度、超时与失败处理、结果集成、交付包完整性检查。

Reviewer 必须由独立新根会话承担，不能以 Worker 自我验收替代；只读取本轮授权交付物，不读取开发方结论作为盲审依据；先盲审代码、攻击样本和原始证据，再读执行报告交叉核验。

## 五、反例与独立验收要求

1. 每个新判据至少提供一个真实坏数据反例。
2. 修复前能复现原缺陷。
3. 修复后能拒绝相同攻击。
4. 不允许只检查 JSON 字段之间的一致性就声称数据来源真实。
5. 不允许将两个判定器共同 PASS 解释成独立证明。
6. 记录每次攻击的原始输入、输出、退出码和 SHA256。
7. Reviewer 必须至少独立构造一个开发方未提供的攻击样本。

验收结果只允许：PASS / FAIL / INSUFFICIENT_EVIDENCE / NOT_APPLICABLE。观察不到不能判 FAIL；实际观察到违规才能判 FAIL。

## 六、权限与禁止事项

本轮不授权：创建账户或组；修改 ACL 或 SACL；创建 DATA_ROOT；写入真实凭据；安装服务或插件；启动真实跨账户 Worker；执行 A0 或 A1；修改全局安全配置；推送 GitHub；修改任务授权范围以外的文件。

如实施中发现必须执行以上操作，Main 必须先停止相关任务，提交具体操作、影响范围、回滚方法和审批理由，等待负责人单独批准。

## 七、最终验收门禁

G1 代码门禁：修改文件与任务范围一致；Git 状态、提交 SHA、补丁完整；无未登记改动；不存在同一文件多写者冲突。

G2 功能门禁：L-2 攻击用例；L-3 攻击用例；L-4 第 39 例及扩展攻击；L-5 回归；既有 38 项负向测试回归；其他相关测试结果。

G3 编排门禁：Main 调度记录完整；Worker 生命周期完整；Reviewer 独立；超时、重试、失败、回收记录完整；交付包与原始日志 SHA 对应。

三道门分别判定，不得以一份汇总报告代替。T-JOB-03 只有在所有必要证据成立后才能重新裁定，不得因为 RUNTIME-52 完成了代码修改就自动升级为 PASS。

## 八、最终交付和停止条件

必须提交：RUNTIME-52 执行报告；六项任务逐项交付表；修改文件清单与 Git 提交 SHA；完整补丁或 Git Bundle；标准交付包；原始运行日志与测试结果；独立 Reviewer 报告；失败问题及下一轮建议；A0/A1 是否仍被阻断的明确说明。

只在上述材料完成后停止。未完成项必须明确标记，不得使用"基本完成""整体通过"等模糊表述。

最终原则：本轮要证明的是 DSH 能够诚实识别自己的能力边界，并且每一轮工作都能被外部独立复核，而不是追求更多 PASS 数字。
