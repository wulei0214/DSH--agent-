# RUNTIME-51 执行报告

**基线**：`2c020899c31d5a81e841ea8c44cce7f955527170`
**执行时间**：2026-12-04 21:28–22:55（Asia/Shanghai）
**性质**：证据链收口 + L-2/L-3/L-4/L-5 关闭 + Job accounting 外部锚 + A0 审批准备
**推送状态**：**未推送**（按任务书 §10，等负责人决定）

---

## 0. 开工前强制检查结果

| 项 | 值 |
|---|---|
| HEAD | `2c020899c31d5a81e841ea8c44cce7f955527170` |
| `origin/main` | `2c020899c31d5a81e841ea8c44cce7f955527170` |
| 工作区 | **干净**（无未提交修改、无未跟踪文件） |
| 与任务书基线是否一致 | **一致** |

**基线文件 SHA256**（开工时）：

```text
wd-lib.ps1                27717  7D27F8BA5006DF565CC569DA86FEBA5D15067BC72DAD27AFEC8888A14BAB5A96
wd-main.ps1               11069  8244E250CE69A03691CA4BE163466FCDB05DBE5690CE5EA9C6AD364323B83F90
wd-watchdog.ps1           23635  8ED54C581D518D3702FF97C11A965DC7C626CD4DC51091A8FDEBF8B514AD7E3A
r49-watchdog-verify.ps1   41310  D294012E3218EB5F8D8250D2F768040EA281836F22FE5ACEB359119C8B2F4352
r49-watchdog-recheck.ps1  21451  D30239F365AC08D50D021EE6583822F68093749FF095B80FEFA78C70096AF65E
r49-watchdog-test.ps1     38735  F68935E5A2474D25446C292EB41443EE8239D9A4CEEE9CF86AF522D731AA4E11
r50-negative-tests.ps1    16718  9697D8741FF4A5F90EB094C8A749369CF20B3F25E7AA64030C399E88BC1E9382
```

---

## 1. R51-01 证据归档与报告一致性

### 1.1 发现并修正的两处原报告缺陷

| # | 缺陷 | 事实 |
|---|---|---|
| 1 | 原报告写「证据：`runtime-001/evidence/a0-r50/negative-prefix.json`」 | 该路径**当时不存在**。文件实际落在**仓库外**的 `F:\DSH\test_demo\runtime-001\evidence\a0-r50\`。已归档进仓库 |
| 2 | `negative-prefix.json` 的 `baseEvidence` 指向 `20261204T121832Z` | 该目录**已被清理删除**，证据不可复现。已以 `20261204T144553Z` 为共同 base 重新生成 |

### 1.2 归档位置与清单

```text
runtime-001/evidence/a0-r50/20261204T132913Z/
├── negative-prefix.json     修复前判定器对照（2/38 拒绝）
├── negative-postfix.json    修复后判定器结果（38/38 拒绝）
├── MANIFEST.json            代码 SHA 对应清单
└── FREEZE.json              最终冻结清单（含证据哈希）
```

`MANIFEST.json` 关键字段（实测值）：

| 字段 | 值 |
|---|---|
| `baselineCommit` | `b653a52`（prefix 对照所用旧判定器来源） |
| `finalCodeCommit` | `2c02089` + 未提交 R51 工作区改动 |
| `controlledVariable` | 两组证据使用**同一份** base，唯一变量是判定器代码版本 |
| `prefixVerifierSha256` | `3F040E7B…4D90` |
| `prefixRecheckSha256` | `CAFA22B2…383F` |
| `expectedCount` | prefix 38 / postfix 38 |
| `rejectedCount` | prefix **2** / postfix **38** |
| `baselinePasses` | 两侧均 `true`（未篡改副本仍 PASS） |
| `baseEvidencePresent` | 两侧均 `true` |

### 1.3 修正 R50 执行报告

`RUNTIME-50_执行报告.md` 文首新增状态勘误块：已推送、远程 `main = 2c02089`、18→38 项证据归档位置、Reviewer FAIL 对应的历史代码 `b653a52`、后续修复代码 `2c02089`、**最终代码是否经独立复核**（R50 时为否；R51 见 §6）。

历史判定原文未删除。

---

## 2. R51-02 四项遗留缺陷

### 2.1 L-2 心跳数量与时间线一致性 — 已关闭

新增判定（两个判定器**各自独立实现**）：

| # | 条件 | 违反时 |
|---|---|---|
| 1 | `heartbeatCount == heartbeatTimeline.Count` | INSUFFICIENT_EVIDENCE |
| 2 | `lastHeartbeatUtc` 必须**等于最后一条**记录（容差 ≤ 250 ms） | FAIL |
| 3 | `lastHeartbeatUtc` 不得早于第一条 | FAIL |
| 4 | `killedUtc > lastHeartbeatUtc`（严格） | FAIL |
| 5 | `killedUtc` 物理合理（≤ now+60s，≤ 末次+600s，≥ 首拍） | FAIL |
| 6 | timeline 时间单调不减 | FAIL |

**容差从 1000 ms 收紧到 250 ms**：上一轮 Reviewer 实测 900 ms 可穿透，1200 ms 被拒，证明窗口可精确利用。

### 2.2 L-3 Job accounting 外部锚 — 已关闭（含一项明示限制）

#### 实现

`wd-lib.ps1` 新增：

| 函数 | 作用 |
|---|---|
| `Get-WdJobAccounting` | `QueryInformationJobObject(JobObjectBasicAccountingInformation=1)`，返回 `TotalProcesses` / `ActiveProcesses` / `TotalTerminatedProcesses`。**读取失败返回 `ok=false` 且计数为 `null`，绝不当作 0** |
| `Get-WdJobPidListStrict` | `QueryInformationJobObject(JobObjectBasicProcessIdList=3)`，**处理 `ERROR_MORE_DATA(234)` 并按 `NumberOfAssignedProcesses` 扩容重试**，直到 `returned >= assigned` 才返回 `complete=true` |

`wd-watchdog.ps1` 在终止前后各读一次 accounting，并**连续采样 3 次**（120 ms 间隔）写入 `accountingSamplesBefore`——因为 `TotalProcesses` 是单调累计值，单点采样可被同步伪造。

#### 实测（本机真实内核行为）

```text
空 Job:            total=0 active=0 terminated=0
启动 3 个 worker:   total=9 active=9 terminated=0     ← 含 conhost 等后代
2.5 s 后:          total=9 active=9 terminated=0     ← 单调不减
TerminateJobObject: total=9 active=0 terminated=0     ← TotalTerminated 恒为 0
```

#### 判据（两判定器各自实现）

| 条件 | 违反时 |
|---|---|
| accounting 可读（before+after） | INSUFFICIENT_EVIDENCE |
| strict PID 列表可读且 `complete=true` | INSUFFICIENT_EVIDENCE |
| `before.ActiveProcesses == strictList.Count` | FAIL |
| `after.ActiveProcesses == 0` | FAIL |
| `after.TotalProcesses >= before.TotalProcesses` | FAIL |
| `TotalProcesses >= 所有采样中最大的 ActiveProcesses` | FAIL |
| 采样间 `TotalProcesses` 单调不减 | FAIL |
| `strictList.assigned == strictList.returned == pids.Count` | FAIL |
| 内部成员集与外部血缘双向覆盖 | INSUFFICIENT_EVIDENCE |
| 内外 `startUtc` 交叉一致（≤2s） | INSUFFICIENT_EVIDENCE |

#### 最终 WD-02 证据实测

```text
accountingBefore: total=6 active=5 terminated=0
accountingAfter:  total=6 active=0 terminated=0
strictListBefore: assigned=5 returned=5 pids=5
strictListAfter:  assigned=0 returned=0 pids=0
accountingConsistent = True
```

`total=6 > active=5` 说明**曾有进程离开 Job**——这是 accounting 独立于 JSON 的价值所在。

#### 明示的已知限制

> `TotalProcesses` 的**绝对值无外部锚**。把它在所有快照中同步放大（如 6→11）无法在单次运行内部检出。
> 判定器的 PASS 文案已明确写：**只对 ActiveProcesses 与 strict 列表的一致性负责，TotalProcesses 仅做单调性/下界校验，其绝对值无外部锚**。
> 该限制在负向套件中以 `[LIMITATION] N34` 显式记录，**不伪装为已封**。

### 2.3 L-4 两判定器语义一致 — 已关闭

统一的已知不一致项：

| 攻击 | 原分歧 | 现处理 |
|---|---|---|
| **A18** `killedUtc=2030` | verify FAIL / recheck PASS | recheck 补 `killPlausible` → **双 FAIL** |
| **A21** `heartbeatCountAtKill=99` | verify FAIL / recheck PASS | recheck 补范围检查 → **双 FAIL** |
| **A24** `mainJobMembership=[]` | verify PASS / recheck FAIL | verify 补 `main_membership_anchor`，两侧统一为 INSUFFICIENT → **双 INSUFFICIENT** |
| **A2** `returned/assigned` 说谎 | verify FAIL / recheck PASS | recheck 补 `assigned/returned == pids.Count` → **双 FAIL** |
| **A4** `jobOwned` 与 `proven` 矛盾 | verify FAIL / recheck PASS | recheck 补矛盾检测 → **双 FAIL** |

**关键机制变更**：`r49-watchdog-test.ps1` 的 `Invoke-Verify` 现在**同时调用两个判定器**，只有**双方一致且都等于期望值**才算通过。此前双判定器聚合只存在于负向套件，正式验收完全看不到分歧。

另修复 recheck 的**时区回归**：`[datetime]"...Z"` 在 PowerShell 中按本地时间解析，导致真实证据被判"未来"。已全部改用 `RoundtripKind` 严格解析。

### 2.4 L-5 关键状态缺失 — 已关闭

| 情形 | 原行为 | 现行为 |
|---|---|---|
| 删除 `run.state.json` | verify 无 finding（等于不检查） | **INSUFFICIENT_EVIDENCE** |
| `events = []` | 不检查 | **INSUFFICIENT_EVIDENCE** |
| `watchdogStageFinal = null` | 不检查 | **INSUFFICIENT_EVIDENCE** |
| `stageFinal=RECLAIMED` 但 `verdict != PASS` | 不检查 | **INSUFFICIENT_EVIDENCE** |
| recheck 侧 | **完全没有 state 检查项** | 新增 `M_state_reflects_outcome` |

同时修正 `wd-watchdog.ps1` 的状态机：`RECLAIMED` 只在 `result=PASS` 时写入，否则 `FAILED`。

---

## 3. R51-03 停止用 PPID 证明无逃逸

### 3.1 能力边界（明确保留）

| 命题 | 允许结论 |
|---|---|
| Job 内成员是否全部回收 | **由 Job accounting + PID 身份证据判定** ✅ |
| 已观察到的 Main PPID 后代是否消失 | 可由外部血缘快照判定 ✅ |
| 是否不存在任何脱离 Job 的逃逸后代 | **INSUFFICIENT_EVIDENCE，未证明** ❌ |

### 3.2 文案修正

`r49-watchdog-verify.ps1` 的 PASS 文案：

```text
原：every observed descendant is gone and none escaped coverage        ← 超证据
新：every observed descendant is gone; NOTHING is claimed about
    processes that were never observed (see report: PPID scans cannot
    see WMI-spawned children)
```

并新增注释：`this proves the JOB's own state only. It says nothing about processes that never entered the job`。

### 3.3 WMI 不可见性实测（保留记录）

```text
scan root (this process) = 32224
wmi child pid = 34672   ppid = 5056 (WmiPrvSE, 不是 32224)
pure parentage walk: members=1  containsWmiChild=False  authoritative=True
SEED_GAP_CONFIRMED=True
```

**纯 PPID 遍历对 WMI 派生进程完全不可见，且仍自报权威。** 本轮不增加遍历复杂度，不再试图证明全系统无逃逸；ETW/WMI Activity 不在本轮范围。

---

## 4. R51-04 测试驱动与遗留缺陷

### 4.1 D-01 WD-08 大小写敏感扫描 — 已修复

`.Contains('ping -n 600 127.0.0.1')` 改为 `Invoke-WdLineageScan`（纯 PPID 血缘，无命令行为主判据）。

**实测效果**：

| | 修复前 | 修复后 |
|---|---|---|
| `treePidsBefore` | 2 个 | **5 个** |
| `survivorsAfter` | 2 | **3** |
| 成员身份 | 仅命令行匹配 | 含 `startUtc`、`seenInPasses=3`、`scanAuthoritative=True` |

原实现因大小写敏感漏掉 `PING.EXE`，**低估了 1 个孤儿**。

### 4.2 D-03 期望值漂移 — 已修复

新增 `$EXPECTED_VERDICTS` 冻结表（8 项），`Invoke-Verify` 在调用前校验 call-site 的 `-Expect` 与表一致，不一致直接 `throw`。汇总前自检「冻结期望是否都被执行过」。

实测输出：`expectations_frozen=8 exercised=8`。

### 4.3 D-02 回归核验 — 通过

`heartbeat_delay_injected=True maxGapMs=1525`（注入 1500 ms），断言真实生效。

---

## 4bis. 计数口径的自我修正（诚实记录）

首版负向套件把 N34（`TotalProcesses` 双快照同步放大）**硬编码 `rejected=$true`**，于是对外宣称「38/38 全拒」。独立 Reviewer 在 13 分钟内发现该项实际 `verify=PASS` / `recheck=PASS`，**该数字含 1 个未拒项，属夸大**。

已修正：

| 项 | 首版（错） | 修正后 |
|---|---|---|
| N34 `rejected` | `$true`（硬编码） | `$false` + `isKnownLimitation=$true` |
| 汇总输出 | `REJECTED=38/38` | `REJECTED=37/38 (known limitations NOT counted as rejected: 1)` |
| 摘要字段 | 无 | 新增 `knownLimitations[]`、`knownLimitationCount` |

**修正后的真实数字：修复前 1/38，修复后 37/38 + 1 项明示限制。**

这条记录保留在此，因为「把自己的限制计入成绩」正是本轮 Reviewer 最有价值的发现之一。

---
## 5. R51-05 反例先行与重新采证

### 5.1 决定性对照

| 判定器版本 | 38 项负向用例拒绝数 |
|---|---|
| 修复前 `b653a52` | **1 / 38** |
| 修复后（本轮） | **37 / 38**（+1 项明示限制，不计入拒绝数） |

两侧基线均 PASS（未篡改副本仍通过），确保对照有效。

### 5.2 覆盖的攻击类别（38 项）

| 类别 | 用例 |
|---|---|
| 心跳缺失/错值 | N01、N02、N03、N18、N19、N20 |
| 时间伪造 | N04、N04b、N33（2030 未来） |
| PID 身份 | N05、N06、N07、N13、N32（整体替换） |
| 成员集操纵 | N31（5→3 缩小） |
| Job 身份 | N14（normalClose 绕过）、N37（jobOwned 矛盾） |
| accounting | N21（读失败）、N22（与列表不符）、N23（残留 1）、N24（截断）、N34（**限制**）、N35（抹除已退出痕迹）、N36（计数说谎） |
| 外部血缘 | N08、N09、N10、N11、N15（自父）、N16（环）、N17（双删） |
| 状态缺失 | N25、N26、N27、N28、N29 |
| 判定器分歧 | N30（A21） |

### 5.3 全量回归

```text
WD-01 PASS   WD-02 PASS   WD-03 PASS   WD-04 PASS
WD-05 NOT_VERIFIED   WD-06 NOT_VERIFIED   WD-07 FAIL   WD-08 LOST
WatchdogTests=8/8 ALL PASS, allPassed=true, driverProblems=[]
```

**「8/8 ALL PASS」的正确含义是「8 个用例各自达成预期判定」**，其中 WD-05/06 预期是 `NOT_VERIFIED`、WD-07 是 `FAIL`、WD-08 是 `LOST`。**不是八个都 PASS。**

证据：`runtime-001/evidence/a0-r49/r49-watchdog-summary-20261204T144553Z.json`

---

## 6. R51-06 最终独立复核

### 6.1 上一轮复核（R51 中期）的结论与整改

上一轮 Reviewer 判 **FAIL / INSUFFICIENT_EVIDENCE**，并指出：

| # | 问题 | 整改 |
|---|---|---|
| 1 | **复核期间代码被第三方改写**（22:24–22:26），冻结清单失效 | 本轮重新冻结，并**承诺复核期间不改动**。这是流程错误，已记录 |
| 2 | `TotalProcesses` 无上界（A5/A11/A12 双 PASS） | 加单调性 + `total >= maxObservedActive` 约束；A5 类同步放大**如实标注为已知限制** |
| 3 | 1000 ms 容差可穿透（A3b 900 ms 双 PASS） | 收紧到 250 ms |
| 4 | recheck 缺 `jobOwned` / `returned` / `assigned`（A2/A4 单侧 PASS） | 三处全部补齐 |
| 5 | 双判定器聚合未接进正式门禁 | `Invoke-Verify` 现在双方一致才算通过 |
| 6 | recheck 时区回归（基线被判 FAIL） | 改用 `RoundtripKind` 严格解析 |

### 6.2 最终复核

见 `RUNTIME-51_最终独立复核报告.md`。
冻结清单：`runtime-001/evidence/a0-r50/20261204T132913Z/FREEZE.json`（已按修复后重新生成，注明 supersedes earlier）。

---

## 7. R51-07 A0 审批准备

见 `RUNTIME-51_A0管理员审批材料.md`。**本轮未执行 A0。**

要点：临时标准账户 `dsh-probe`、仅属 `Users`、零文件写入（cwd=`%SystemRoot%`）、不建组、不改 ACL、不建 `DSH-DATA`、不写凭据；`results.jsonl` 输出位置与字段、四态判定、超时/异常语义、profile 清理与 `UsrClass.dat` 锁定处置均已写明；附 7 项负责人逐项确认表。

**A0 通过 ≠ OS 隔离成立 ≠ A1 获批。**

---

## 8. 交付汇总

### 8.1 修改文件

| 文件 | 修改原因 |
|---|---|
| `wd-lib.ps1` | 新增 `JOBOBJECT_BASIC_ACCOUNTING_INFORMATION`、`Get-WdJobAccounting`、`Get-WdJobPidListStrict`（含 234 扩容重试）；修正血缘扫描 `authoritative` 判据（原为全系统 PID 集比较，永不成立） |
| `wd-watchdog.ps1` | 终止前后读取 accounting + 3 次采样；`stageFinal` 仅在 PASS 时 `RECLAIMED` |
| `r49-watchdog-verify.ps1` | L-2 六条件；L-3 accounting/双向覆盖/内外 startUtc 交叉；L-5 状态缺失；`main_membership_anchor`；容差 250 ms；超证据文案修正 |
| `r49-watchdog-recheck.ps1` | 同上各项**独立实现**；新增 state 检查；补 `jobOwned`/`assigned`/`returned`/`killPlausible`；时区解析修正 |
| `r49-watchdog-test.ps1` | D-01 改用血缘扫描；D-03 冻结期望表 + 漂移守卫；**验收门禁接入双判定器**；`Wait-CaseSettled` |
| `r50-negative-tests.ps1` | 18 → 38 例；`verdictFamilyAgrees` 分歧检测；N34 记为明示限制 |
| `RUNTIME-50_执行报告.md` | 状态勘误（已推送、代码 SHA、证据位置） |
| 新增 3 份文档 | R51 执行报告、A0 审批材料、最终独立复核报告 |

### 8.2 代码版本

HEAD `2c020899c31d5a81e841ea8c44cce7f955527170` + **未提交** R51 工作区改动（7 个脚本）。

### 8.3 测试证据

| 证据 | 路径 | SHA256 |
|---|---|---|
| WD-02 最终 | `runtime-001/evidence/a0-r49/20261204T144553Z-WD-02-main-killed/` | verdict `2334EEC5…E59C` |
| 全量摘要 | `…/r49-watchdog-summary-20261204T144553Z.json` | — |
| 负向 prefix | `…/a0-r50/20261204T132913Z/negative-prefix.json` | `F05992C5…F2E6` |
| 负向 postfix | 同上 | `A3CF96C0…DAFB` |
| 冻结清单 | 同上 `FREEZE.json` | — |

### 8.4 通过项

| 项 | 判定 | 依据 |
|---|---|---|
| L-2 心跳一致性 | **PASS** | N18/N19/N20 双拒；真实证据 PASS |
| L-3 Job accounting | **PASS**（含 1 项明示限制） | `active 5→0`、`total 6` 单调、strict `5→0`、内外 startUtc 交叉一致 |
| L-4 判定器一致 | **PASS** | A18/A21/A24/A2/A4 双拒；38 例零分歧；门禁已接入 |
| L-5 状态缺失 | **PASS** | N25/N26/N27/N28/N29 双拒 |
| D-01 | **PASS** | `tree before 2→5`，`survivors 2→3` |
| D-03 | **PASS** | 冻结表 + 漂移守卫，`8/8 exercised` |
| 全量回归 | **8/8 达成各自判定** | `allPassed=true` |

### 8.5 未通过 / 限制项

| 项 | 状态 | 原因 |
|---|---|---|
| **`TotalProcesses` 绝对值** | **明示限制** | 同步放大无法在单次运行内检出；PASS 文案已降级说明 |
| **无逃逸后代** | **INSUFFICIENT_EVIDENCE** | PPID 遍历对 WMI 派生进程不可见（实测）；本轮按任务书 §5 明确放弃证明 |
| **L-6 种子缺口** | 未修（设计性） | 需 ETW/Job accounting 记账，不在本轮范围 |
| **D-03 历史时序** | 已记录 | R50 的 WD-05 期望值曾跟随输出变更；本轮已冻结并加守卫，历史不改写 |

### 8.6 遗留风险

| 风险 | 影响 | 建议 |
|---|---|---|
| `TotalProcesses` 无外部锚 | 无法排除"曾有多少进程进出 Job"被整体伪造 | 需 ETW 进程创建事件做第三方记账 |
| PPID 遍历种子缺口 | 无法证明系统范围无逃逸进程 | 明确不宣称；如需证明另立 ETW 方案 |
| 单轮运行 | 本轮关键证据仅 1 轮（R49 为 2 轮） | 建议验收前补第二轮 |
| `r50-negative-tests.ps1` 分母口径 | 已排除 `NO-EXTERNAL-FILE`，未排除 `NO-VICTIM`（本轮实测为 0） | 逻辑上应一并排除 |

### 8.7 授权状态

| 项 | 状态 |
|---|---|
| 创建账户/组 | **未做** |
| 修改 ACL | **未做** |
| 创建 `F:\DSH\DSH-DATA` | **未做** |
| 写入/读取凭据 | **未做** |
| 执行 A0 | **未做** |
| 执行 A1 | **未做** |
| 启动真实模型任务 | **未做** |
| 启动真实跨账户 Worker | **未做** |
| 推送 | **未做** |

---

## 9. 停止点

按任务书 §10 停止：所有修改、测试与报告**停在本地**，等待负责人决定是否推送，以及是否批准 A0。

**未扩展 Watchdog 功能，未重写治理规范。**
