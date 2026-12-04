# DSH 多智能体研发协作治理规范

本仓库发布《DSH 多智能体研发协作治理规范》（文件编号 DSH-GOV-001）的版本候选稿、缺陷修订记录与验证报告，DSH 环境准入调查记录，以及运行时隔离能力整改记录。

## 当前状态

1. **V1.3.4 尚未冻结**（存在未关闭的 `TEXT_DEFECT`，未获 `SPEC_ACCEPTED`）。
2. **运行时 OS 隔离尚未验收**：隔离依赖独立账户 + DACL，相关变更一项也未落地。
3. **RUNTIME-47 已完成**；**RUNTIME-48 已完成**；**RUNTIME-49 已完成**（Watchdog 回收链路整改，见下方限定）。
4. **`T-JOB-03` 判定：PASS（强限定）** — Job 对象身份经指纹双向验证、Job 内 5 个成员被 `TerminateJobObject` 终止并逐 PID 证明消失（两轮独立运行一致）。**限定**：同账户/单机/`cmd/ping` 树；判据边界为 **Job 成员集**，**未证明无逃逸后代**（WD-02 无外部进程枚举）。PASS 依赖 Reviewer 人工补齐的心跳>0、startUtc 齐备两项核对（判定器未门禁）。
5. **A0 未结项**：跨账户测试尚无合格 PASS 证据；本轮未执行 A0。
6. **A1 未获批准**：账户池、`DSH-ISOLATED`、`DSH-WORKERS`、首期 3 账户均未创建；R49-03 只读预检显示 **7 项前置条件 0 项满足**。
7. **`T-JOB-03 PASS ≠ A0 获批 ≠ A1 获批 ≠ OS 隔离 PASS`**；四者互不蕴含。A0 结论只能来自管理员运行的 `results.jsonl`。
8. **R49 复核状态**：已完成一次**真正独立**的对抗性 Reviewer 复核（`RUNTIME-49_独立Reviewer复核报告.md`，判定 PASS + 强限定）；另有 Orchestrator 双实现交叉复核与自查，三方存在的事实与分歧见 `RUNTIME-49_WD02对抗复核裁决说明.md`。

> 历史过程与已撤回结论见 [`docs/STATUS-HISTORY.md`](docs/STATUS-HISTORY.md)；历史文件结论不再有效。
> R49 详情见 `runtime-001/07_identity/RUNTIME-49_*.md` 六份报告。

## 目录结构

```text
.
├── DSH_多智能体研发协作治理规范_V1_3_2.md     # V1.3.2 基线原件（历史）
├── gov-fix/
│   ├── V1.3.2-R1/                              # R1：A/B/C 三组 14 项缺陷定点修订（历史）
│   ├── V1.3.3-R2/                              # R2：两维度、写入白名单、V1.3.3 身份（历史）
│   ├── V1.3.3-R3/                              # R3：G.6 语义修正、W3 用途补全（历史）
│   ├── V1.3.3-R4/                              # R4：D5 授权的四处最小文本补丁（历史）
│   └── V1.3.4/                                 # V1.3.4：D6 定向修订（当前候选，未冻结）
│       ├── DSH_多智能体研发协作治理规范_V1_3_4.md
│       ├── R4_to_V1.3.4.增量.diff
│       ├── V1.3.3-R3_to_V1.3.4.unified.diff
│       ├── 00–06 报告 + README
│       └── clean-room/A|B|C/                   # 三份定向复验原始返回与事件流
├── gov-final-001/
│   ├── DSH_GOV_FINAL_001_R4文本修复与最终冻结复核报告.md
│   └── DSH_GOV_FINAL_001_V1.3.4定向修订与最终复验报告.md
├── env-accept-001/                             # DSH-ENV-ACCEPT-001 环境准入调查
│   ├── 00–08 阶段报告
│   ├── DSH_ENV_ACCEPT_001_最终总报告.md
│   └── evidence/                               # 命令输出、配置快照、拒绝探针事件流
└── runtime-001/                                # DSH-RUNTIME-001 运行时隔离整改
    ├── impl/                                   # 执行器与生命周期台账写入器
    ├── 00_baseline/ … 06_gate/                 # 阶段报告
    ├── RUNTIME-001_最终总报告.md
    └── evidence/                               # 每次运行的 events/result/快照 + 索引
```

> `env-accept-001/evidence/session_logs/` 下的原始会话日志**不随仓库发布**（含会话全文与记忆注入）；被排除日志的字节数与 SHA256 登记见 `env-accept-001/evidence/README.md`。

## 版本身份

| 版本 | 字节数 | UTF-8 逻辑行 | 原始 LF | SHA256 |
|---|---|---|---|---|
| V1.3.2 基线 | 191162 | 2264 | 2264 | `F777444CF6A339C76A6F39E7F219413127F4EDD22B6F023972B6F0F35598E9C2` |
| V1.3.2-R1 候选 | 199039 | 2306 | 2306 | `48DB34F942FB525AAD7627B5F8EE7D4127117F01BCD230CA0816B027F4960B2E` |
| V1.3.3-R2 候选（历史） | 202637 | 2332 | 2332 | `8194167DFF8EC7A2AABE2A331682879618CC7C5BA4866B38FE3504D0D09B29F4` |
| V1.3.3-R3 候选（历史） | 204761 | 2334 | 2334 | `C3F249944B12F90A3A7FDE96B51135601E83811771DDE01A515073032F56C671` |
| V1.3.3-R4 候选（历史） | 206962 | 2336 | 2336 | `CD8696312DE4A30375A92EDCB219CFEA1F817A21CE966786DF5CCFDDFCD08F88` |
| **V1.3.4 候选（当前）** | **211834** | **2346** | **2346** | **`47DE3B274F771D8B486ED0270B81606E27A5BA3AE387C99F7EE4582AEFAE5138`** |

- V1.3.4 为当前候选，但**未冻结、未发布**；引用 V1.3.4 时 G0 使用 `47DE3B27…5138`。R4 的 `CD869631…08F88`、R3 的 `C3F24994…C671`、R2 的 `8194167D…B29F4` 仅作历史身份，不得再用于当前 G0。
- 以上文件为 UTF-8、无 BOM、纯 LF、以 LF 结尾；仓库通过 `.gitattributes` 固定 LF。

## 修订内容摘要

**V1.3.2-R1（14 项缺陷）**

- A 组：只读门禁与治理证据写入边界、负向探针覆盖范围、插件 `REJECTED`/`BLOCKED` 分流、插件完整性证据与 G8 对齐。
- B 组：`NO_SPLIT` 与单 Worker 委派、并发上限引用、`HUMAN_REVIEW` 字段、fallback 状态与 G10 对齐。
- C 组：`ACCEPTED` 非法回流、`PARTIAL` 流转、`PROTOCOL_ERROR` 流转、强制多视角审查范围、风险接受权限、G12 关闭映射。

**V1.3.3-R2（3 项收口）**

- R2-01：拆分“任务拆分”（`task_split`：`NO_SPLIT`/`SPLIT`）与“执行主体”（`orchestration_mode`：`MAIN_ONLY`/`SINGLE_WORKER`/`MULTI_AGENT`）两个维度，给出组合规则。
- R2-02：以 §2.2.1 为唯一权威统一 Main 写入白名单 W1–W3，同步 §3.9、§3.9.3、§3.9.4、§11.3.3、§13.2、G2。
- R2-03：建立 V1.3.3 版本身份（标题、文件头、修订历史、G0、附录 A/H/M、结束行）。

**V1.3.3-R3（2 项最终复核修订）**

- R3-01：修正附录 G.6 对 `SERIAL` 与 `SINGLE_WORKER` 的混用——原子任务（`NO_SPLIT + MAIN_ONLY` 或 `NO_SPLIT + SINGLE_WORKER`）不使用 SERIAL；有依赖的多任务才用 `SPLIT + MULTI_AGENT + SERIAL`（≥2 Worker，逐项放行）。
- R3-02：补全 W3 授权用途——W3 统一归档复跑日志、Reviewer/探索 Agent 只读准入探针、工具拒绝事件链、探针前后快照与 Hash、副作用检查；明确 Reviewer 提供记录、Main 归档、Reviewer 无 W3 写入权、W1–W3 不构成业务写入授权、W2/W3 不得混用。

**V1.3.3-R4（D5 授权的 4 项最小补丁）**

- R4-01 §5.3.2：星型为唯一全局默认拓扑；混合拓扑须满足「至少两个阶段、阶段间明确屏障、其中的并行阶段满足 §5.3.3、逐阶段记录拓扑」；重叠时按星型。
- R4-02 §3.9.3-5：删除未定义的「安全 Reviewer」；复核人限 §3 的 Main/Reviewer，非执行者本人、Session 不同；Reviewer 只向 Main 提交记录、Main 归档 W3。
- R4-03 §5.3.4：无历史基线时填「无基线/未量化」，不得编造固定节省比例或时长。
- R4-04 G5：`NOT PASSED` → `FAIL`（已测试不满足）/ `NOT TESTED`（未执行或证据不足），与 M.6 枚举一致。

**V1.3.4（D6 定向修订，未冻结）**

- 重新定性 N01–N15：8 条维持 `TEXT_DEFECT` 并修订，3 条撤回（N05/N09/N14），4 条 FOLLOW_UP（N03/N07/N11/N12）。
- 修订关闭：N01（硬门禁括号化）、N04（插件状态优先级）、N13（`VERIFYING→BLOCKED` 限制）、N15（G12 对齐 §11.3.1）。
- 撤回/澄清关闭：N05（批次累计）、N14（视角数≠领域配额）。
- 仍有残留：N02（canary/目标 L1）、N06（组合表缺行）、N08（`ROUTE_*` 判别）、N10（PARTIAL 与 §11.4/G12）。
- 复验新发现：R01–R11（§3.9.2、§5.3.2、§8.7.1、§8.8.3、§10.1、§10.2）。

## 负责人已裁定 / 待裁定

- **D2**：批准 `task_split` / `orchestration_mode` 字段名，保持不变。
- **D3**：保留 §16.3.1 历史环境观察中的 `governance/evidence` 写法，不改写历史事实。
- **D4**：DEC-04 结构化 BLOCKED 协议补测属后续环境验证，本轮不执行。
- **D5**：批准 `V1.3.3-R4` 最小文本补丁（已完成）。
- **D6**：批准 `V1.3.4` 第二批定向修订（已完成；但复验未通过）。
- **D7（待裁定）**：V1.3.4 仍有 18 条开放 `TEXT_DEFECT`，需在「V1.3.5 第三批补丁 / 逐条书面接受风险 / 暂缓冻结」之间选择。
- **环境准入审批（待裁定）**：AP-01…AP-15，见 `env-accept-001/05_负责人审批清单.md`；推荐最小组合 `AP-15 + AP-01/02/03`。
- **运行时整改审批（待裁定）**：R-AP-01…R-AP-07，见 `runtime-001/06_gate/RUNTIME-09_系统级变更审批清单.md`；推荐最小组合 `R-AP-01（管理员专用 Worker 宿主）+ R-AP-05（DATA_ROOT）`。
- **D1**：未提交；待 D7 与 `SPEC_ACCEPTED` 通过后再议。

## 复核入口

### 规范文本线

- V1.3.4 合并报告：`gov-final-001/DSH_GOV_FINAL_001_V1.3.4定向修订与最终复验报告.md`
- V1.3.4 重新定性基线：`gov-fix/V1.3.4/00_N01-N15重新定性基线.md`
- V1.3.4 修订方案：`gov-fix/V1.3.4/01_修订方案.md`
- V1.3.4 跨章节一致性：`gov-fix/V1.3.4/02_跨章节一致性检查报告.md`
- V1.3.4 身份核验：`gov-fix/V1.3.4/03_文件身份核验报告.md`
- V1.3.4 clean-room 复验：`gov-fix/V1.3.4/04_CleanRoom复验报告.md`
- V1.3.4 未解决事项：`gov-fix/V1.3.4/05_未解决事项与FOLLOW_UP清单.md`
- V1.3.4 缺陷台账：`gov-fix/V1.3.4/06_缺陷台账.md`

### 环境准入线

- 最终总报告：`env-accept-001/DSH_ENV_ACCEPT_001_最终总报告.md`
- 审批清单：`env-accept-001/05_负责人审批清单.md`
- 环境快照：`env-accept-001/00_当前环境快照.md`
- 权限与隔离调查：`env-accept-001/01_权限与隔离能力调查.md`
- 最终准入评估（ENV-G1–G8）：`env-accept-001/07_最终环境准入评估.md`
- 风险与缺口总表：`env-accept-001/08_风险与缺口总表.md`
- 证据索引：`env-accept-001/00_任务与证据索引.md`

### 运行时整改线

- 最终总报告：`runtime-001/RUNTIME-001_最终总报告.md`
- 技术基线与权限继承：`runtime-001/00_baseline/RUNTIME-00_技术基线调查.md`
- 调用链分析：`runtime-001/00_baseline/RUNTIME-00_关键调用链与权限继承分析.md`
- **独立身份隔离架构设计**：`runtime-001/07_identity/RUNTIME-20_独立Windows身份隔离架构设计.md`
- **角色—目录权限矩阵**：`runtime-001/07_identity/RUNTIME-21_角色目录权限矩阵.md`
- **OS 级隔离负向测试计划**：`runtime-001/07_identity/RUNTIME-22_OS级隔离负向测试计划.md`
- **权限变更与回滚审批材料**：`runtime-001/07_identity/RUNTIME-23_权限变更与回滚审批材料.md`
- **路线 C 可行性结论**：`runtime-001/07_identity/RUNTIME-24_路线C可行性结论.md`
- **R1 定向修订摘要（两页）**：`runtime-001/07_identity/RUNTIME-002-R1_修订摘要.md`
- **R2 唯一入口（实施前报告）**：`runtime-001/07_identity/RUNTIME-002-R2_最终实施前报告.md`
- **跨账户启动链路验证**：`runtime-001/07_identity/RUNTIME-25_跨账户启动链路技术验证报告.md`
- **凭据与网络边界**：`runtime-001/07_identity/RUNTIME-26_Worker模型凭据与网络边界设计.md`
- **执行器整改**：`runtime-001/07_identity/RUNTIME-27_执行器与台账整改报告.md`
- **只读通道验证**：`runtime-001/07_identity/RUNTIME-28_只读通道安全验证报告.md`
- **统一测试总表**：`runtime-001/07_identity/RUNTIME-29_统一测试总表.md`
- **R3 唯一入口（最终收敛）**：`runtime-001/07_identity/RUNTIME-002-R3_最终收敛报告.md`
- **崩溃回收设计**：`runtime-001/07_identity/RUNTIME-30_Worker生命周期保护与崩溃回收设计.md`
- **旧结论冲突扫描**：`runtime-001/07_identity/RUNTIME-31_旧结论冲突扫描报告.md`
- **R3 独立审查**：`runtime-001/07_identity/RUNTIME-32_R3独立审查报告.md`
- **一致性核验脚本**：`runtime-001/impl/Test-R3Conformance.ps1`（项数以实际输出为准）
- **R3.1 唯一入口**：`runtime-001/07_identity/RUNTIME-002-R3.1_最终报告.md`
- **R3.1 缺陷修复**：`runtime-001/07_identity/RUNTIME-33_R3.1缺陷修复报告.md`
- **A1–A8 唯一裁定表**：`runtime-001/07_identity/RUNTIME-34_A1-A8唯一裁定表.md`
- **B-1~B-13 风险清单**：`runtime-001/07_identity/RUNTIME-35_风险清单B-1至B-13.md`
- **R3.2 唯一入口**：`runtime-001/07_identity/RUNTIME-002-R3.2_最终报告.md`
- **R3.2 缺陷修复报告**：`runtime-001/07_identity/RUNTIME-36_R3.2缺陷修复与一致性收敛报告.md`
- **核验结果（机器可读）**：`runtime-001/evidence/conformance/last-run.json`
- 整改技术方案：`runtime-001/00_baseline/RUNTIME-00_整改技术方案.md`
- 权限隔离验证：`runtime-001/01_isolation/RUNTIME-01_权限隔离实现与验证.md`
- 独立 Reviewer：`runtime-001/02_reviewer/RUNTIME-02_独立Reviewer通道.md`
- 工作区与副作用审计：`runtime-001/03_workspace/RUNTIME-03_工作区隔离与副作用审计.md`
- 生命周期控制：`runtime-001/04_lifecycle/RUNTIME-04_生命周期与状态控制.md`
- 集成与负向测试：`runtime-001/05_integration/RUNTIME-05_集成与负向安全测试.md`
- 最终门禁评估：`runtime-001/06_gate/RUNTIME-06_最终门禁评估.md`
- 系统级审批清单：`runtime-001/06_gate/RUNTIME-09_系统级变更审批清单.md`
- 执行器：`runtime-001/impl/Invoke-IsolatedWorker.ps1`
- 证据索引：`runtime-001/evidence/RUNTIME-001_证据索引.md`

## 使用边界

- V1.3.4 为**候选稿**，未冻结、未发布。未经项目负责人批准，不得作为正式发布版本引用，不得据此宣称环境 GO 或 `SPEC_ACCEPTED`。
- 修订历史表中的旧版本引用（V1.3、V1.3.1、V1.3.2、R1、R2、R3、R4）按历史事实保留，不代表当前版本。
- 文档中的 `DATA_ROOT` 为待负责人确认的占位符，不得推断为已批准路径。
- V1.3.4 的 N 项关闭不等于全文无缺陷；开放项与阻断项以 `06_缺陷台账.md` 为准。
- `env-accept-001/` 的结论是**环境维度**的，编号（ENV-G1…G8）与规范 §16.4 的 G0–G13 **同名不同义**，引用时必须写明前缀。
- `runtime-001/` 的 ENV-G1 为 `PARTIAL`：只读通道已获 OS 级隔离证据，**可写通道仍 BLOCKED**，不得解读为「权限隔离已通过」。
- `runtime-001/impl/` 的脚本可在 `read-only` 模式下直接复用；**不要**把 `danger-full-access` 下的「靠快照检测越界」当作隔离。
- 环境准入 `NOT READY` 与规范文本 `SPEC_ACCEPTED = NOT PASSED` 是**两个独立结论**，任一通过都不代表另一个通过。
