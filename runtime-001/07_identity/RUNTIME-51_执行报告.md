# RUNTIME-51 执行报告

> **R52 勘误块（2026-12-05，勘误编号 E1–E8）**
>
> 依据：RUNTIME-51 独立对抗复核报告（仓库外 `F:\DSH\review\r51-final\RUNTIME-51_FINAL_v2_独立对抗复核报告.md`，25154 B，SHA256 `3D7E5EB672696B94C30B36968C1D643B45648D655425664E305BBB2450351282`）、提交 `4d2c6ca`（父 `2c02089`）、`FREEZE.json` v2、`negative-prefix.json` / `negative-postfix.json` 实测重算、`r49-watchdog-verify.ps1` / `r49-watchdog-recheck.ps1` 源码。
>
> | 编号 | 勘误内容 | 落点 |
> |---|---|---|
> | E1 | 代码哈希以 git 对象 `4d2c6ca` 重算；负向证据哈希改为实测值 | §0 代码哈希表、§8.3 |
> | E2 | 删除不存在的《最终独立复核报告》引用，改正「新增 3 份文档」 | §6.2、§8.1 |
> | E3 | 「双向覆盖」改为与代码一致的单向 `jobPids ⊆ externalPids` + 内核计数尺寸比较 | §2.2、§8.1 |
> | E4 | L-2/L-3/L-4 由 PASS 改为未关闭；T-JOB-03 维持 INSUFFICIENT_EVIDENCE | §2.1–§2.3 标题、§8.4 |
> | E5 | 限定「38 例零分歧」推论，不构成语义等价证明 | §2.3、§8.4 |
> | E6 | 更正 `FREEZE.json` worktreeNote（改动已提交为 `4d2c6ca`，冻结时工作树干净） | `FREEZE.json`（另一文件） |
> | E7 | `MANIFEST.json` 标注作废（R50 时代 18 例口径） | `MANIFEST.json`（另一文件） |
> | E8 | 本报告 §8.4 与《最终复核状态说明》统一结论 | §8.4、《状态说明》§7 |
>
> 历史原文未删除，均以「原文 → 修正」保留在对应小节。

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

**R51 交付代码 SHA256（提交 `4d2c6ca`，父 `2c02089`）** —— R52 勘误 E1，逐项重算：

```text
wd-lib.ps1                34450  0B234BEC2B4032FE18A8BE6D01661AE00A38DC4CBC57A0DB73F06A556393001D
wd-main.ps1               11069  8244E250CE69A03691CA4BE163466FCDB05DBE5690CE5EA9C6AD364323B83F90
wd-watchdog.ps1           29949  4E27E87435C2C001C05FA09089A15501A73641FDD2B6A72D9E5A63B92B1D235B
r49-watchdog-verify.ps1   60337  3C85FFC853F647CCD2A9352C6F6F4BFDDA55FA6F9CBFE2B74E4D9EBDBFE88830
r49-watchdog-recheck.ps1  35980  B76E1E468DB3936E3E05A5A0C5D72C7D3CB9AE5F5E7FF94AE62754BE13670EF3
r49-watchdog-test.ps1     42988  A61DE2D675901A5D379327AA90E95B6E7B177A833662B64EB8C455FE5730A282
r50-negative-tests.ps1    29814  218F22BE357828F3B177336B59005E31E54BDC6E9B2CE973EDA167BA5CDFFC84
```

**以 git 对象 `4d2c6ca` 为准；工作树在 R52 可能已被后续修复改动，不得用工作树哈希冒充 R51 冻结值。**（R52 实测：当前工作树这 7 个文件仍与 `FREEZE.json` 一致，但结论仍以 git 对象为准。）上表与 `FREEZE.json` 的 7 项逐字节一致，均由 R52 用 `Get-FileHash` 复算。

> 原文（开工基线 `2c02089` 值，保留追溯）：`wd-lib.ps1 27717 7D27F8BA…5A96`、`wd-main.ps1 11069 8244E250…3F90`、`wd-watchdog.ps1 23635 8ED54C58…7E3A`、`verify 41310 D294012E…4352`、`recheck 21451 D30239F3…AF65E`、`test 38735 F68935E5…4E11`、`r50-negative 16718 9697D874…9382`。其中 6 项（`wd-lib`、`wd-main`、`verify`、`recheck`、`test`、`r50-negative`）等于基线 `2c02089` 的 blob 哈希；`wd-watchdog.ps1` 的 23635/8ED54C58 既非 `2c02089`（23086/B46AD0…ADDF6）也非交付版，属 R51 早期迭代值。

> 行尾说明：仓库 `core.autocrlf=true`，`wd-watchdog.ps1` 与 `r50-negative-tests.ps1` 的 git blob 为 LF（29270 B / `225BC716…2D0E`、29254 B / `6ED55390…BF51`），R51 冻结落地为 CRLF，故为 29949 B / 29814 B。R52 已把 LF blob 按 CRLF 转换后复算，结果与 `FREEZE.json` 逐字节一致。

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
├── negative-prefix.json     修复前判定器对照（1/38 拒绝）
├── negative-postfix.json    修复后判定器结果（37/38 拒绝 + N34 明示限制）
├── MANIFEST.json            【R52 勘误 E7：R50 时代 18 例口径清单，已作废，勿用于 R51/R52 结论】
└── FREEZE.json              最终冻结清单（R51，7 文件，含证据哈希）
```

`MANIFEST.json` 关键字段（R52 实测；**该清单已由 R52 标注 `void: true` 作废**）：

| 字段 | 实测值 | R52 说明 |
|---|---|---|
| `baselineCommit` | `b653a52` | R50 时代代码，非 R51 交付 `4d2c6ca` |
| `finalCodeCommit` | `2c02089` | R50 时代代码；R51 交付为 `4d2c6ca` |
| `controlledVariable` | 两组证据使用**同一份** base，唯一变量是判定器代码版本 | — |
| `prefixVerifierSha256` | `3F040E7B…4D90` | 旧判定器（不可重跑） |
| `prefixRecheckSha256` | `CAFA22B2…383F` | 旧判定器（不可重跑） |
| `expectedCount` | prefix 18 / postfix 18 | 18 例口径，与 R51 的 38 例套件冲突 |
| `rejectedCount` | prefix **1** / postfix **18** | 18 例口径 |
| `baselinePasses` | 两侧均 `true`（未篡改副本仍 PASS） | — |
| `baseEvidencePresent` | 两侧均 `true` | — |

> **R52 勘误 E7**：`MANIFEST.json` 记录的是 R50 时代代码（`b653a52`/`2c02089`）与 18 例口径，其脚本哈希（`7D27F8BA…`/`D294012E…` 等）与 `FREEZE.json` 的 R51 冻结值冲突，不能用于任何 R51/R52 结论。该文件已加 `void: true` / `voidReason` / `voidedBy: "RUNTIME-52"`，原字段保留。原文把本表当作 R51 清单并写 `expectedCount 38/38`、`rejectedCount 2/38`（原文 → 修正为实测值）。

### 1.3 修正 R50 执行报告

`RUNTIME-50_执行报告.md` 文首新增状态勘误块：已推送、远程 `main = 2c02089`、18→38 项证据归档位置、Reviewer FAIL 对应的历史代码 `b653a52`、后续修复代码 `2c02089`、**最终代码是否经独立复核**（R50 时为否；R51 见 §6）。

历史判定原文未删除。

---

## 2. R51-02 四项遗留缺陷

### 2.1 L-2 心跳数量与时间线一致性 — 关闭结论已被 R51 反例推翻（R52 勘误 E4，见 §8.4）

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

### 2.2 L-3 Job accounting 外部锚 — 关闭结论已被 R51 反例推翻（R52 勘误 E4，见 §8.4）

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
| 单向覆盖：每个 `jobPidsBefore` 成员都必须出现在外部血缘快照的 `externalPids` 中（`jobPids ⊆ externalPids`） | INSUFFICIENT_EVIDENCE |
| 尺寸比较：`accountingBefore.activeProcesses` 不得大于 `jobPids` 数；`strictListBefore` 的每个 pid 都必须出现在 `jobPids` 中（防成员集被缩小） | INSUFFICIENT_EVIDENCE |
| 内外 `startUtc` 交叉一致（≤2s） | INSUFFICIENT_EVIDENCE |

> **R52 勘误 E3（原文 → 修正）**：原文写「内部成员集与外部血缘双向覆盖」，与代码不符。`r49-watchdog-verify.ps1` / `r49-watchdog-recheck.ps1` 的实际判据是**单向**的：`jobPidsBefore` 必须是 `externalPids` 的子集；随后用内核 `accountingBefore.activeProcesses` 与 `strictListBefore` 做尺寸比较，检测成员集被缩小。外部集合是 Main 的完整后代树，**合法包含非 Job 进程**（conhost、watchdog、辅助 shell），因此「外部集合中多出的非 Job 进程」不构成缺陷，代码也不因此判失败。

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

### 2.3 L-4 两判定器语义一致 — 关闭结论已被 R51 反例推翻（R52 勘误 E4/E5，见 §8.4）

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

**R52 勘误 E5（限定推论）**：原文以「38 例零分歧」支撑「判定器语义一致」。38 例零分歧只说明**在这 38 个输入上未观察到 verify/recheck 分歧**，不构成语义等价证明。第 39 个反例（只改写 watchdog JSON、不改 Main 记录）得 `verify=INSUFFICIENT_EVIDENCE` / `recheck=PASS`，已证伪该推论。L-4 的最终判定以 RUNTIME-52 修复与独立复核为准（当前未关闭）。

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

### 6.2 最终复核（R52 勘误 E2）

**R51 冻结时独立复核尚未完成。** v0（21:59–22:34）判 FAIL，但针对更早代码版本；v1/v2 均停滞、报告未落盘，详见《RUNTIME-51_最终复核状态说明.md》。

原文引用的 `RUNTIME-51_最终独立复核报告.md` —— **该文件不存在**（R52 全仓库检索无此文件，原文 → 删除）。2026-12-05，由后续会话完成的对抗复核报告位于**仓库外**：

| 项 | 值 |
|---|---|
| 路径 | `F:\DSH\review\r51-final\RUNTIME-51_FINAL_v2_独立对抗复核报告.md` |
| 字节 | 25154 B |
| SHA256 | `3D7E5EB672696B94C30B36968C1D643B45648D655425664E305BBB2450351282`（R52 用 `Get-FileHash` 复算确认） |

冻结清单：`runtime-001/evidence/a0-r50/20261204T132913Z/FREEZE.json`（已按修复后重新生成，注明 supersedes earlier；其 `worktreeNote` 由 R52 按 E6 更正）。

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
| `r49-watchdog-verify.ps1` | L-2 六条件；L-3 accounting/单向覆盖（`jobPids ⊆ externalPids`）/尺寸比较/内外 startUtc 交叉；L-5 状态缺失；`main_membership_anchor`；容差 250 ms；超证据文案修正 |
| `r49-watchdog-recheck.ps1` | 同上各项**独立实现**；新增 state 检查；补 `jobOwned`/`assigned`/`returned`/`killPlausible`；时区解析修正 |
| `r49-watchdog-test.ps1` | D-01 改用血缘扫描；D-03 冻结期望表 + 漂移守卫；**验收门禁接入双判定器**；`Wait-CaseSettled` |
| `r50-negative-tests.ps1` | 18 → 38 例；`verdictFamilyAgrees` 分歧检测；N34 记为明示限制 |
| `RUNTIME-50_执行报告.md` | 状态勘误（已推送、代码 SHA、证据位置） |
| `RUNTIME-51_执行报告.md`（新增） | 本轮执行报告 |
| `RUNTIME-51_A0管理员审批材料.md`（新增） | A0 审批准备材料 |
| `RUNTIME-51_最终复核状态说明.md`（新增） | 如实说明最终独立复核未完成 |
| `RUNTIME-51_独立复核报告.md`（新增，v0） | 21:59–22:34 的复核，判 FAIL（针对更早代码版本，非最终冻结版） |
| `RUNTIME-51_独立Reviewer复核报告.md`（新增） | 同时间窗的另一版复核记录（157 行） |

> **R52 勘误 E2**：原文「新增 3 份文档 | R51 执行报告、A0 审批材料、最终独立复核报告」与事实不符——「最终独立复核报告」从未存在；R51 实际新增 5 份文档、修改 1 份（含 2 份历史复核记录）。上表以提交 `4d2c6ca` 的 `git show --name-status` 为准。

### 8.2 代码版本（R52 勘误 E6 同步）

R51 交付代码已提交为 `4d2c6cadf962698e2a523b747ac869f4e2473492`（提交信息 `feat(r51): L-2/L-3/L-4/L-5 关闭 + Job accounting 外部锚 + 38 项负向测试；最终独立复核未完成`，父提交 `2c020899c31d5a81e841ea8c44cce7f955527170`），修改 7 个脚本。

**原文「HEAD `2c02089` + 未提交 R51 工作区改动」与事实不符**：`4d2c6ca` 在冻结（`FREEZE.json` v2，2026-12-04T15:09Z）前已提交，冻结时工作树干净。R52 已按 E6 同步更正 `FREEZE.json` 的 `worktreeNote`。

### 8.3 测试证据

| 证据 | 路径 | SHA256 |
|---|---|---|
| WD-02 最终 | `runtime-001/evidence/a0-r49/20261204T144553Z-WD-02-main-killed/` | verdict `2334EEC5A50C10BDFD23AFCEFFBB971DA6EDA7CF010E1EE13C5F1697E116E59C`（14899 B） |
| 全量摘要 | `…/r49-watchdog-summary-20261204T144553Z.json` | — |
| 负向 prefix | `…/a0-r50/20261204T132913Z/negative-prefix.json` | `B4699D2339F282BB2725D2402A71F2C27E2770969A0A4A3FF3700711E6B59FB9`（17205 B） |
| 负向 postfix | 同上 | `1BEEFDF2A0865808A41D31953EC60D2611BF45764F07E8C5FBE373B392315593`（17524 B） |
| 冻结清单 | 同上 `FREEZE.json` | （R51 v2） |

> **R52 勘误 E1（逐项重算）**：上表负向证据哈希由 R52 用 `Get-FileHash` 重新计算，与 `FREEZE.json` 的 `negativeEvidence` 一致。原文值 `F05992C5…F2E6` / `A3CF96C0…DAFB` 系 R51 早期迭代/误抄，**与实际文件不符**（原文 → 修正）。

### 8.4 判定状态与统一结论（R52 勘误 E4/E5/E8）

| 项 | 状态 | 依据 |
|---|---|---|
| L-5 状态缺失 | **PASS（保留）** | N25/N26/N27/N28/N29 双拒；删 `run.state.json`、`events=[]`、`stageFinal=null`、`RECLAIMED` 但 `result=FAIL` 四场景双判 `INSUFFICIENT_EVIDENCE` |
| 38 项负向测试 | **PASS（覆盖范围有限）** | 37/38 拒绝 + `N34` 明示限制（`TotalProcesses` 双快照同步放大）；`N34` 未伪装为拒绝 |
| WD-02 内核读取真实性 | **PASS** | `QueryInformationJobObject` 计数为真实内核读数：`total=6 ≥ active=5`、`active 5→0`、strict `5→0`；但非不可伪造的锚 |
| L-2 心跳一致性 | **未关闭 / INSUFFICIENT_EVIDENCE**（以 RUNTIME-52 修复与独立复核为准） | 原判 PASS 已被 R51 反例推翻：7 条心跳压平为同一微秒级时间戳后 verify/recheck 双 PASS（单调性判据接受相等），liveness 退化为单次心跳 |
| L-3 Job accounting 外部锚 | **未关闭 / INSUFFICIENT_EVIDENCE**（同上） | 原判 PASS 已被推翻：成员集 5→3 并同步修改 `accountingBefore`、`strictListBefore`、3 个采样、Main 的 `mainJobMembership` 后双 PASS；再从 external 删除同样 pid 清痕仍双 PASS |
| L-4 判定器语义一致 | **未关闭 / INSUFFICIENT_EVIDENCE**（同上） | 原判 PASS 已被推翻：38 例零分歧仅说明该批输入未观察到分歧；第 39 例（只改 watchdog JSON、不改 Main 记录）得 `verify=INSUFFICIENT_EVIDENCE` / `recheck=PASS` |
| T-JOB-03 | **INSUFFICIENT_EVIDENCE** | 不得因 L-5/38 项负向/WD-02 等局部项目 PASS 而自动升级 |
| 无逃逸后代 | **未证明** | 纯 PPID 遍历对 WMI 派生进程不可见；本轮不宣称系统范围无逃逸 |
| D-01 | **PASS** | `tree before 2→5`，`survivors 2→3` |
| D-03 | **PASS** | 冻结表 + 漂移守卫，`8/8 exercised` |
| 全量回归 | **8/8 达成各自判定** | `allPassed=true`（WD-05/06 预期 `NOT_VERIFIED`、WD-07 预期 `FAIL`、WD-08 预期 `LOST`） |

> **R52 勘误 E4/E5**：原表把 L-2/L-3/L-4 判 PASS，并用「38 例零分歧」支撑 L-4，属超出证据的结论（原文 → 修正）。R51 的三组反例（时间线压平、成员集连同 accounting/strict/采样/Main 记录同步缩小、第 39 例分歧）已推翻其关闭结论；最终以 RUNTIME-52 的修复与独立复核为准。

**统一结论（与《RUNTIME-51_最终复核状态说明》§7 逐条一致）**：

1. **L-5 PASS**；
2. **38 项负向测试 PASS，但覆盖范围有限**（37/38 拒绝 + `N34` 明示限制）；
3. **WD-02 内核读取真实性 PASS**；
4. **L-2 / L-3 / L-4 未关闭**（`INSUFFICIENT_EVIDENCE`），以 RUNTIME-52 修复及独立复核结果为准；
5. **T-JOB-03 维持 `INSUFFICIENT_EVIDENCE`**，不得因局部项目 PASS 自动升级；
6. **无逃逸后代仍未证明**。

### 8.5 未通过 / 限制项

| 项 | 状态 | 原因 |
|---|---|---|
| **`TotalProcesses` 绝对值** | **明示限制** | 同步放大无法在单次运行内检出；PASS 文案已降级说明 |
| **无逃逸后代** | **INSUFFICIENT_EVIDENCE** | PPID 遍历对 WMI 派生进程不可见（实测）；本轮按任务书 §5 明确放弃证明 |
| **T-JOB-03** | **INSUFFICIENT_EVIDENCE** | 维持原判，不因 L-5/38 项负向/WD-02 等局部项目 PASS 而升级；最终以 RUNTIME-52 修复与独立复核为准 |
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
