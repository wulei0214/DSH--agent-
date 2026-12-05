# RUNTIME-52 独立复核汇总

本文件由 Main Orchestrator 汇编，**不是**独立 Reviewer 所写。两份独立报告原文见同目录：
- `independent-review-round1.md`：首轮盲审（59,171 B，2026-12-05 01:33–01:43）
- `independent-review.md`：第二轮复核（47,850 B，2026-12-05 02:08–02:30，针对提交 `c40a952`）

两轮 Reviewer 均为独立子会话，只读取 `F:\Claude\temp\r52-review*` 下的授权副本，未读取 `F:\DSH`；攻击样本、命令、退出码与文件 SHA256 见各自报告与 `reviewer-attacks/`。

## 1. 两轮结论与整改对照

| 轮次 | 编号 | 严重度 | 缺陷 | 整改提交 | 回归用例 | 状态（提交 `83fbe53`） |
|---|---|---|---|---|---|---|
| 1 | R1 | critical | 独立性判据可被 JSON `mainTriple.owner` 翻转 | `a9e746f` | L3-G | 已修（改读 NTFS 属主） |
| 1 | R2 | high | 节奏周期取自主体可写字段且压过调用方参数 | `a9e746f` | L2-08 | 已修（调用方优先，冲突 FAIL） |
| 1 | R3 | high | `$acctEnd` 引用未赋值变量；pre-kill 快照可含未来进程 | `a9e746f` | L4-42 | 已修 |
| 1 | R4 | high | recheck 对 normalClose 豁免外部谱系 | `a9e746f` | L4-43 | 已修 |
| 1 | R5 | high | 后代记账的 conhost 豁免由可写 `name` 决定 | — | — | **未修**（启发式，PASS 文案已标注） |
| 1 | R6 | high | 后代记账时间窗由可写 `startUtc` 决定 | — | — | **未修**（同上） |
| 1 | R7 | critical | 删叶子成员+同步派生记录在结构层双 PASS | — | — | **部分**（claim 层已拒，结构层仍可过） |
| 1 | R8 | medium | "claim 双 PASS=0" 在单账户下先验恒真 | — | — | 口径限制，已写入报告 |
| 1 | R9 | medium | 复核材料缺 `r46-judge.ps1`；结果未绑定代码 SHA | `83fbe53`(文档) | — | 交付包已补；套件结果仍按路径 |
| 1 | R10 | medium | 报告把有限样本写成性质成立 | 本报告 | — | 已改为分层表述 |
| 1 | R11 | low | 两判定器 jobIdentity 四态不对称 | `a9e746f` | X8 | 首轮已修一半 |
| 1 | R12 | low | 新字段未在"通过"的真实运行中验证 | — | — | **未完成**（见 §4） |
| 2 | X1b | high | 外来属主被当成独立通道（fail-open） | `c40a952` | L3-H | 已修（`-TrustedObserverSid` 信任锚，fail-closed） |
| 2 | X7 | low | owner 无 `\` 时两判定器分歧 | `c40a952` | L4-44 | 已修 |
| 2 | **R14** | **critical** | 翻 `normalClose` 保留 kill-proof → claim 双 PASS | `83fbe53` | **L4-45** | **已修**（双 FAIL） |
| 2 | **R13** | high | `aclIsolated` 纯声明；字符串 `"true"` 也过 | `83fbe53` | L3-I | **已修**（严格布尔 + 写探针实测） |
| 2 | R11′ | high | `opened` / `capturedWhileAlive` 字符串 `"true"` 导致分歧 | `83fbe53` | L4-46 / L4-47 | **已修**（双 INSUFFICIENT 一致） |

## 2. 整改后的独立攻击复跑（提交 `83fbe53`）

Reviewer 的 15 个攻击样本原样复跑（`-HeartbeatPeriodMs 300`）：

| 攻击 | 首轮结果 | 二轮结果（c40a952） | 当前（83fbe53） |
|---|---|---|---|
| X1 伪造 owner+独立性块 | claim 双 PASS | 双 INSUFFICIENT | 双 INSUFFICIENT |
| X2 伪造节奏 | 双 PASS | 双 FAIL | 双 FAIL |
| X3 normalClose 洗白 | — | **claim 双 PASS** | **双 FAIL** |
| X3b normalClose 删谱系 | verify IE / recheck PASS | 双 IE | 双 FAIL |
| X4 conhost 洗白 | 双 PASS | 结构双 PASS / claim IE | 结构双 PASS / claim IE（R5 未修） |
| X5 时间窗逃逸 | 双 PASS | 结构双 PASS / claim IE | 结构双 PASS / claim IE（R6 未修） |
| X6 叶子成员同步删除 | 双 PASS | 结构双 PASS / claim IE | 结构双 PASS / claim IE（R7 部分） |
| X7 owner 无 `\` | 分歧 | 双 IE | 双 IE |
| X8 opened=false | — | 双 FAIL | 双 FAIL |
| X9 未来进程 | 分歧 | 双 IE | 双 IE |
| X11 opened="true" | — | verify PASS / recheck FAIL | 双 INSUFFICIENT |
| X13 aclIsolated="true" | — | 双 PASS（需 anchor） | 双 INSUFFICIENT |
| X14 capturedWhileAlive="true" | — | verify PASS / recheck IE | 双 INSUFFICIENT |
| B0 诚实基线 | PASS/IE | PASS/IE | PASS/IE（未过拒） |

## 3. 套件统计

| 构建 | 用例 | 结构性拒绝 | claim 双 PASS | 分歧 | 结构双 PASS |
|---|---|---|---|---|---|
| 修复前 `4d2c6ca` | 62（同套） | 见 `02_EXECUTION/negative-tests-prefix.json` | **≥10** | 4 | — |
| `83fbe53` | 62 | 62 / 62 | 0 | 0 | 4（L3-F/G/H/I，均 claim INSUFFICIENT） |

真实 WD-01 normal-close 重跑（`20261205T034218Z`）：结构 PASS、claim INSUFFICIENT（无独立观察者）。未过拒。

## 4. 仍未关闭（如实列出）

1. **R5 / R6 / R7**：后代记账判据是启发式，`name`/`startUtc`/external 快照均可被主体改写，结构层仍可通过；只有 claim 层拦住。需 OS 级不可写证据（A1）。
2. **R8**：单账户下 claim PASS 不可达，故 "claim 双 PASS=0" 不是判据有效性的证据；有效信号是结构性拒绝 + 逐例四态 + Reviewer 独立攻击。
3. **R12**：`heartbeatPeriodMs`/`monoMs` 已在真实 WD-02/WD-01 运行中确认写入并被读取，但尚无一次"真实运行 → claim PASS"的端到端证据（需要可信观察者账户）。
4. **R9 残留**：`negative-tests-*.json` 记录脚本路径而非 SHA256；代码与结果的绑定依赖 `CODE_MANIFEST.json` 的 HEAD。
5. **X2b / X2c-noperiod**：调用方不传周期时回退到证据自报；20% 冲突容差与 0.5× 间隔下限是设计取舍，已在报告中说明。

## 5. 对 TASK 的最终四态（综合两轮）

| 任务 | 结论 | 说明 |
|---|---|---|
| TASK-01 L-2 | 结构层 PASS / claim INSUFFICIENT_EVIDENCE | 攻击全部拒绝；真实心跳未证明 |
| TASK-02 L-3 | INSUFFICIENT_EVIDENCE | 结构加固完成；防伪造缺 OS 隔离 |
| TASK-03 L-4 | PASS（口径：62 例 + Reviewer 15 例零分歧） | 不等于语义等价 |
| TASK-04 | PASS | E1–E8 落盘（Reviewer 无权核验，Main 已逐项复核哈希） |
| TASK-05 | PASS | 交付包含补丁、命令记录、SHA 清单 |
| TASK-06 | PASS | 追踪表已更新至含 R13/R14 |

T-JOB-03 **不**由本轮升级。
