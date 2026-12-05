# RUNTIME-52 问题追踪表（TASK-06）

规则：每个整改任务必须回溯到上一轮的具体证据或本轮明确的新需求；`reviewer_verdict` 只填独立 Reviewer 的结论，`final_status` 只允许 PASS / FAIL / INSUFFICIENT_EVIDENCE / NOT_APPLICABLE。

| issue_id | source_round | source_evidence | failure_description | root_cause | correction_task | regression_case | reviewer_verdict | final_status |
|---|---|---|---|---|---|---|---|---|
| R51-L2-01 | RUNTIME-51 | `F:\DSH\review\r51-final\RUNTIME-51_FINAL_v2_独立对抗复核报告.md`（25154 B，SHA256 `3D7E5EB672696B94C30B36968C1D643B45648D655425664E305BBB2450351282`）§L-2 | 7 条心跳改写成同一微秒级时间戳、`heartbeatCount=7`，verify 与 recheck 均 PASS；liveness 退化为单次心跳 | 时间线单调性判据写成"非递减"（`-lt` 才失败），且没有配置周期的数量级约束、没有与 Main 启动/终止时刻的交叉校验 | TASK-01 | L2-01 / L2-02 / L2-03 / L2-04 / L2-05 / L2-06 / L2-07 / L2-08 | 二轮复核 TASK-01 = PASS（含残留 X2b/X2c-noperiod） | 结构层 PASS / claim INSUFFICIENT_EVIDENCE |
| R52-L2-02 | RUNTIME-52 | `04_VERIFICATION/negative-tests.json` 中 L2-07；`05_ISSUES/blockers.md` | 心跳由 Main 自己写入同一账户可写文件；即使时间戳严格递增且节奏正确，也无法证明心跳真实发生 | 缺少独立观察者/独立时钟/跨主体证据通道；本轮无账户与 ACL 授权 | TASK-01（能力边界声明） | L2-07（不给周期）与 `l2_clock_independence` | 见 independent-review | INSUFFICIENT_EVIDENCE |
| R51-L3-01 | RUNTIME-51 | 同上报告 §L-3；`negative-postfix.json`（17524 B，SHA256 `1BEEFDF2A0865808A41D31953EC60D2611BF45764F07E8C5FBE373B392315593`） | 成员集 5→3 并同步改写 `accountingBefore.activeProcesses`、`strictListBefore`、3 个采样、`mainJobMembership` 后 verify 与 recheck 均 PASS；再删除 external 中的成员记录仍双 PASS | accounting 与 strictList 只在采集时是内核真实值，判定时与被检验成员集同处可被主体改写的 `watchdog-verdict.json`；没有独立通道，也没有"后代未记账"判据 | TASK-02 | L3-A / L3-B / L3-A3 / L3-A4（修复后均不再 PASS；L3-A 已被"后代未记账"结构拒绝） | 见 independent-review | INSUFFICIENT_EVIDENCE（结构性攻击已拒，防伪造层缺失，见 R52-L3-02） |
| R52-L3-02 | RUNTIME-52 | `runtime-001/07_identity/RUNTIME-52_L3_独立证据通道设计.md`（57360 B，SHA256 `24DD11776AD38F6372E0373527976CFB50E912D336075A8C95CBDFF239B0C89E`）§5、§7 | 同账户同目录下多份 JSON 复制不能构成独立通道；主体仍可同步改写全部内部字段（L3-B / L3-A4 结构层可通过） | 缺少账户池、Job 对象 DACL 授权、受保护目录、独立观察者进程；A1 未批准 | TASK-02（设计与接口，不实施） | L3-B / L3-A4 / L3-F | 见 independent-review | INSUFFICIENT_EVIDENCE |
| R51-L4-39 | RUNTIME-51 | 同上报告 §L-4（第 39 个反例） | 只改 watchdog JSON、不改 Main 记录时 verify=INSUFFICIENT_EVIDENCE / recheck=PASS | recheck 的 `J_main_saw_worker_in_job` 只检查 `workerInJob=true`，不比对 PID 集合 | TASK-03 | L4-39（现为双 FAIL 且零分歧）、L4-40、L4-41 | 见 independent-review | PASS（分歧已消除；见下方统计） |
| R51-E1 | RUNTIME-51 | `RUNTIME-51_执行报告.md` §8.3（改前 SHA256 `F05992C5…`/`A3CF96C0…`） | 负向证据 SHA256 引用错误；§1 代码哈希表记录的是 R51 早期迭代值（如 recheck 21451 B，实际 35980 B） | 报告在冻结前后多次迭代，未以 git 对象为准重算 | TASK-04 E1 | 交付包内重算（见 `05_ISSUES/r51-doc-corrections.md`） | 见 independent-review | PASS（文档勘误，不涉及运行） |
| R51-E2 | RUNTIME-51 | `RUNTIME-51_执行报告.md` §6.2/§8.1 | 引用了不存在的 `RUNTIME-51_最终独立复核报告.md`，并把未发生的复核计入"新增 3 份文档" | 把计划中的交付物写成已完成 | TASK-04 E2 | 同上 | 见 independent-review | PASS |
| R51-E3 | RUNTIME-51 | `RUNTIME-51_执行报告.md` §2.2 | 称"内部成员集与外部血缘双向覆盖"，代码实为单向 `jobPids ⊆ externalPids` 加尺寸比较 | 文档表述超出代码判据 | TASK-04 E3 | 同上 | 见 independent-review | PASS |
| R51-E4 | RUNTIME-51 | `RUNTIME-51_执行报告.md` §8.4 | 把 L-2/L-3/L-4 标为 PASS，与本轮反例冲突 | 以局部测试通过替代对抗复核结论 | TASK-04 E4 | 同上 | 见 independent-review | PASS |
| R51-E5 | RUNTIME-51 | `RUNTIME-51_执行报告.md` §2.3/§8.4 | 用"38 例零分歧"推断判定器语义等价 | 把"未观察到分歧"当作"不存在分歧" | TASK-04 E5 | L4-39 已证伪该推论 | 见 independent-review | PASS |
| R51-E6 | RUNTIME-51 | `FREEZE.json` `worktreeNote`（改前 `7643C838…`，改后 `2EDEFF49…`） | 称"R51 改动未提交于 2c02089 之上"，实际已提交为 `4d2c6ca` | 冻结时未回读 git 状态 | TASK-04 E6 | `FREEZE.json` 保留 `worktreeNoteOriginal` | 见 independent-review | PASS |
| R51-E7 | RUNTIME-51 | `MANIFEST.json`（改后 `3B374410…`，含 `void=true`） | 旧 MANIFEST 记录 R50 时代代码与 18 例口径，与 FREEZE 的 7 文件哈希冲突且未标注作废 | 归档时未声明版本适用范围 | TASK-04 E7 | 文件内 `void/voidReason/voidedBy` | 见 independent-review | PASS |
| R51-E8 | RUNTIME-51 | `RUNTIME-51_执行报告.md` §8.4 与 `RUNTIME-51_最终复核状态说明.md` | 执行报告四项全 PASS 与状态说明"L-2~L-5 未复核"互相矛盾 | 两份文档分别写、未统一口径 | TASK-04 E8 | 两文件 §8.4/§7 统一为同一套 6 条结论 | 见 independent-review | PASS |
| R52-ENV-01 | RUNTIME-52 | `02_EXECUTION/fresh-wd02-run/`（20261204T172902Z） | 真实重跑 WD-02 时，worker 的后代里出现了 WPS 助手进程（`wpscloudsvr.exe` → `wps.exe` → `promecefpluginhost.exe`），reclaim 后 4 个仍存活，两个判定器均判 FAIL | 外部血缘扫描按父进程树收集，WPS 助手由 worker 的 shell 启动后独立存活；不是本轮代码变更引入 | 记录为环境性失败，下一轮在隔离环境复跑 | 不作为回归用例（环境不确定） | 见 independent-review | FAIL（已观测到存活后代；本用例不可作为 PASS 基线） |
| R52-DEP-01 | RUNTIME-52 | `04_VERIFICATION/negative-tests.json` baseline 段 | 未篡改的 R49 基线证据在新判定器下由"PASS"变为"结构 PASS / 主张 INSUFFICIENT_EVIDENCE" | 新增独立性门：同主体证据不能证明主张 | TASK-01/02 | baseline（62 例套件每次运行先跑） | 二轮复核确认 B0 = PASS/IE | INSUFFICIENT_EVIDENCE（设计结果） |
| R52-R1 | RUNTIME-52 首轮复核 | `04_VERIFICATION/independent-review-round1.md` R1 | 改写 `mainTriple.owner` 并补齐独立性块后，两判定器 claim 双 PASS | 主体身份取自可写 JSON | a9e746f | L3-G | 二轮复核 X1 = 双 INSUFFICIENT | PASS（已修） |
| R52-R2 | RUNTIME-52 首轮复核 | 同上 R2 | 证据 `heartbeatPeriodMs=50` 压过调用方 300，30 ms 间隔通过 | 周期来源优先级错误 | a9e746f | L2-08 | 二轮复核 X2 = 双 FAIL | PASS（已修）；残留 X2b 容差与无调用方周期时回退 |
| R52-R3 | RUNTIME-52 首轮复核 | 同上 R3 | `$acctEnd` 引用未赋值变量，窗口上界失效；两判定器分歧 | 变量使用早于赋值 | a9e746f | L4-42 | 二轮复核 X9 = 双 INSUFFICIENT | PASS（已修） |
| R52-R4 | RUNTIME-52 首轮复核 | 同上 R4 | recheck 对 normalClose 豁免外部谱系 | 旧分支未同步 R50 修复 | a9e746f | L4-43 | 二轮复核 X3b/c/d 一致 | PASS（已修） |
| R52-R5 | RUNTIME-52 首轮复核 | 同上 R5 | 未记账后代改名 `conhost.exe` 即被豁免 | 豁免依据可写 `name` | 未整改（启发式） | — | 二轮 X4 结构 PASS / claim IE | INSUFFICIENT_EVIDENCE（未关闭） |
| R52-R6 | RUNTIME-52 首轮复核 | 同上 R6 | `startUtc` 改到 2000 年即逃出时间窗 | 窗口依据可写 `startUtc` | 未整改（启发式） | — | 二轮 X5 结构 PASS / claim IE | INSUFFICIENT_EVIDENCE（未关闭） |
| R52-R7 | RUNTIME-52 首轮复核 | 同上 R7 | 删两个叶子成员并同步全部派生记录，结构层双 PASS | 尺寸锚与成员集同源 | 部分（claim 层） | — | 二轮 X6 结构 PASS / claim IE | INSUFFICIENT_EVIDENCE（部分） |
| R52-R8 | RUNTIME-52 首轮复核 | 同上 R8 | "claim 双 PASS=0" 在单账户下先验恒真 | 口径设计 | 记录为口径限制 | — | 二轮确认 | NOT_APPLICABLE（口径声明） |
| R52-X1b | RUNTIME-52 二轮复核 | `04_VERIFICATION/independent-review.md` §2.6 | 外来属主或 ACL 不可读时独立性门放行（fail-open） | "非我即独立"的错误推论 | c40a952 | L3-H | 正面对照（+anchor）仍可达 PASS | PASS（已修） |
| R52-R14 | RUNTIME-52 二轮复核 | 同上 §5.1 | 翻 `normalClose` 并保留 kill-proof → claim 双 PASS（无需 anchor） | normalClose 路径无独立性要求；分支仅凭主体标志 | 83fbe53 | L4-45 | 复跑 = 双 FAIL | PASS（已修） |
| R52-R13 | RUNTIME-52 二轮复核 | 同上 §5.2 | `aclIsolated` 纯声明；字符串 `"true"` 也过；目录实测可写 | 未实测 ACL；布尔不严格 | 83fbe53 | L3-I | 复跑 = 双 INSUFFICIENT | PASS（已修） |
| R52-R11p | RUNTIME-52 二轮复核 | 同上 §2.5 | `opened`/`capturedWhileAlive` 为字符串 `"true"` 时两判定器分歧 | 类型契约不对称 | 83fbe53 | L4-46 / L4-47 | 复跑 = 双 INSUFFICIENT | PASS（已修） |

## 统计口径（每次套件运行自动输出，当前 HEAD `83fbe53`）

- verify / recheck 结果：逐例记录在 `02_EXECUTION/negative-tests-{postfix,prefix}.json` 的 `results[]`。
- 分歧数量：`structuralDivergenceCount` / `claimDivergenceCount` = 0 / 0（修复前 7 / 7）。
- 双 PASS 已知攻击：`claimDoublePassCount` = 0（修复前 13）。**注意**：单账户下该值先验为 0，不构成判据有效性证据（R8）。
- 双 FAIL 或双 INSUFFICIENT 一致拒绝：`doubleFailOrInsufficientAgreed` = 58。
- 结构双 PASS 但 claim INSUFFICIENT：L3-F / L3-G / L3-H / L3-I（伪造独立性声明）。
- 已知限制：N34。

## 与上一轮的对应关系

- TASK-01 ← R51-L2-01；TASK-02 ← R51-L3-01；TASK-03 ← R51-L4-39。
- TASK-04 ← R51-E1…E8（8 条逐项）。
- TASK-05、TASK-06 是负责人本轮新增的明确需求（交付闭环与追踪机制），不对应上一轮缺陷。
- 没有"优化稳定性""加强安全性"这类无证据任务。
