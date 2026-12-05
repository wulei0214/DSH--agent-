# RUNTIME-52 L-3 独立证据通道设计

**任务**：TASK-02（Worker-B，RUNTIME-52）
**对象**：L-3「Job 成员集无外部独立基准」（RUNTIME-51 终判：未关闭）
**基线**：RUNTIME-51 FREEZE v2（7 脚本，提交 `4d2c6ca`）
**本轮边界**：只写本文档。未改任何脚本、未改 RUNTIME-51 文档、未推送、未建账户/组、未改 ACL、未建 `F:\DSH\DSH-DATA`、未运行任何攻击用例或真实进程。

---

## 0. 结论（先行）

| # | 结论 | 状态 |
|---|---|---|
| 0.1 | **L-3 本轮判定必须维持 `INSUFFICIENT_EVIDENCE`**。不是因为"读不到内核数据"，而是因为"读到了也没有不可改写的载体" | **定稿** |
| 0.2 | 能力 A（真实内核读取）**成立**；能力 B（证据独立性与防篡改）**不成立**。二者必须分开判定，A 通过 ≠ B 通过 | **定稿** |
| 0.3 | 本轮只能关闭「结构化一致性」与「异常检出」；「防伪造」在账户/ACL 前置条件到位前**不可关闭** | **定稿** |
| 0.4 | 同账户、同目录下多复制几份 JSON、换文件名、加时间戳、加数字签名，**都不构成独立通道**。独立通道的必要条件是「被判定主体对该存储位置无写权限」 | **定稿** |
| 0.5 | 方案 A（独立账户 observer 运行期持句柄采样）、方案 B（Watchdog 迁入独立账户写受保护 append-only 证据）是唯一能改变 L-3 结论的两条路径，均需 A1 及管理员一次性操作；方案 C（同账户哈希链）可提高事后可检出性，**不改变 L-3 判定** | **定稿** |

### 0.1 支撑事实摘要（详见 §1）

| 事实 | 值 | 来源 |
|---|---|---|
| 证据目录由谁创建 | 被判定主体（Main 在 `wd-main.ps1:36` `New-Item -ItemType Directory`，Watchdog 在 `wd-watchdog.ps1:47` 同样兜底创建） | 代码读取 |
| 证据目录属主 | 当前账户 `DESKTOP-V42JQB9\wu'lei` | 本轮实测 `Get-Acl` |
| 证据目录授权 | `NT AUTHORITY\Authenticated Users` = `Modify, Synchronize`（继承）；`BUILTIN\Users` = `ReadAndExecute`（继承） | 本轮实测 `Get-Acl` |
| 证据落盘方式 | 5 类证据全部 `[IO.File]::WriteAllText(...)` 直写，无临时文件替换、无序号、无链、无签名 | 代码读取 |
| 写入者与主体账户关系 | Main、Watchdog、测试驱动、判定器均为**同一个交互账户**进程 | 代码读取（四处均为同账户 `Start-Process`/同进程）+ 证据内 `watchdogTriple.owner` 记录为同一用户 |
| 当前会话是否管理员 | 否（`IsInRole(Administrator)` = False） | 本轮实测 |

> 一句话：**当前 L-3 证据链里没有任何一个字节落在"被判定主体写不了"的位置**。这不是实现失误，而是账户模型未落地的必然结果。

---

## 证据强度标记（全文通用）

本文每条判断都带来源标记，禁止把推断当实测：

| 标记 | 含义 |
|---|---|
| 【实测-本轮】 | 本轮我在只读前提下实际执行的查询（`Get-Acl` / `Get-Content` / 代码行号核对） |
| 【实测-历史】 | 引用 R49/R51 已归档的实测结论，本轮**未复跑** |
| 【代码】 | 直接读脚本得出，可复核到行号 |
| 【推断-未验证】 | 基于 Windows 语义的推理，**本轮未实测**，不得作为结论引用 |

---

## 1. 现状盘点

### 1.1 Job 对象：谁创建、谁持有、谁加成员

| 项 | 事实 | 来源 |
|---|---|---|
| 创建函数与调用点 | `CreateJobObjectW([IntPtr]::Zero, 'Local\DSH-WD-<guid>')`，**仅** Main 调用（`wd-main.ps1:70`） | 【代码】 |
| 安全属性 | 第一个参数 `[IntPtr]::Zero`，即 `lpJobAttributes = NULL` → 使用创建者令牌的**默认 DACL**，未显式授权任何 SID | 【代码】 |
| 命名空间 | `Local\`（会话命名空间）→ 同会话进程按名可见，跨会话不可见 | 【代码】+ Windows 语义 |
| 句柄持有者 | Main（`wd-main.ps1:70` 起持到 `:241` `CloseHandle`，或进程死亡时由内核回收）；Watchdog（`wd-watchdog.ps1:470` `OpenJobObjectW(JOB_OBJECT_ALL_ACCESS, ...)`，持到 `:666`） | 【代码】 |
| 对象身份证明 | Main 写入 `ActiveProcessLimit` 指纹（`Set-WdJobFingerprint`，`wd-lib.ps1:455`）；Watchdog 读回比对（`Test-WdSameJobObject`，`wd-lib.ps1:508`） | 【代码】 |
| 成员加入者 | Main（`wd-main.ps1:149` `AssignProcessToJobObject`，配合 `CreateProcessW(CREATE_SUSPENDED)` → assign → `ResumeThread`） | 【代码】 |
| Watchdog 的 assign 分支 | `wd-watchdog.ps1:514` 的 `'ATTACHED'` 分支存在，但 Main 从不写 `ATTACHED` 阶段（只写 `CREATED`/`RUNNING`/`SHUTDOWN_REQUESTED`）→ **该分支实际不可达**，成员加入只有 Main 一条路径 | 【代码】 |
| 生命周期 | 具名 Job 在**最后一个句柄关闭时销毁**（历史实测：Main 被强杀且无人持句柄时 `OpenJobObjectW` 返回 `win32=2 ERROR_FILE_NOT_FOUND`） | 【实测-历史】R49 |
| `jobOwned` 字段语义 | Watchdog 把"打开了别人的 Job"记为 `jobOwned=true`（`wd-watchdog.ps1:478`），与字段名"持有/拥有"不符；E4 实际证明的是"有句柄" | 【代码】（命名缺陷，不影响判定，但会误导阅读） |

### 1.2 证据文件：写入者、写入方式、读取者、生命周期

| 文件 | 写入者 | 写入方式 | 读取者 | 生命周期 |
|---|---|---|---|---|
| `run.state.json` | **Main + Watchdog 双写**：Main 建初值（`wd-main.ps1:103`）、阶段与心跳（`:190`/`:197`/`:219`）、`workers`（`:170`）；Watchdog 写 `watchdogPid`/`startUtc`（`:124`）、终态 `watchdogResult`/`watchdogStageFinal`（`:659-662`） | `Write-WdState`：写 `.tmp` → `Move-Item -Force`（`wd-lib.ps1:196-207`，唯一的原子替换路径） | Main（`:225` 等待 `CLOSED`）、Watchdog（每轮 `Get-StateOrNull` `:457`）、两个判定器 | 全程存活，最后被 Watchdog 覆盖终态 |
| `run.state.watchdog-verdict.json` | **仅 Watchdog**（`Save-WdVerdict`，`wd-watchdog.ps1:84-86`） | `[IO.File]::WriteAllText` **直写，无原子替换**（存在半写窗口） | E1–E10、recheck C1–C… | 运行结束时生成一次（异常路径下多次 Save 未实现，仅末尾一次） |
| `run.state.main-verdict.json` | **仅 Main**（`Save-MainVerdict`，`wd-main.ps1:63-67`） | `WriteAllText` 直写；运行期每 ≥250ms 覆盖一次（`:205`） | E6/E9/E9b、recheck | 全程被反复覆盖，终值为 `COMPLETE` 或 `AWAITING_KILL` |
| `external-lineage-before-kill.json` | **仅测试驱动**（`r49-watchdog-test.ps1:200-208` / `Invoke-CaseLineageCapture`） | `WriteAllText`，内容来自 `Invoke-WdLineageScan`（`wd-lib.ps1:606`）的 3 轮 `Win32_Process` 快照 | E8、recheck K | 一次性写入（在击杀前） |
| `external-lineage-after-reclaim.json` | **仅测试驱动**（`:215-221` / `Complete-CaseLineageCapture`） | `WriteAllText`，内容来自 `Test-WdLineageGone`（`wd-lib.ps1:735`）的逐 pid 复核 | E8、recheck K | 一次性写入（在回收后） |
| `kill-proof.json` | **仅测试驱动**（`:608` / `:649`，注明"必须在击杀之后写"） | `WriteAllText` | E9 | 一次性 |
| `verify-<case>.json` / `recheck` 输出 | 判定器自身 | `WriteAllText`（`r49-watchdog-verify.ps1:1066`） | 交叉一致性；**recheck 还读 `verify-*.json` 比较结论**（`r49-watchdog-recheck.ps1:53`/`:657`） | 判定后 |

补充两条关键事实：

1. **证据目录由主体创建**：`wd-main.ps1:36` 在第一行就用 `New-Item -ItemType Directory -Force -Path $EvidenceDir` 建目录 → 目录属主即主体账户 → 主体对该目录天然拥有 `WRITE_DAC`，可任意改 DACL 与内容。**【代码】+【实测-本轮：属主=当前用户】**
2. **判定器输入集合完全相同**：`verify` 读 `*.watchdog-verdict.json` / `*.main-verdict.json` / `*.state.json` / `external-lineage-*.json` / `kill-proof.json`（`r49-watchdog-verify.ps1:66-72`、`:516-517`、`:830`）；`recheck` 读同一批（`r49-watchdog-recheck.ps1:50-53`、`:444-445`、`:252`）。**两个判定器不是两条独立通道，是同一批可改写数据的两种读法。**【代码】

### 1.3 采集—判定时序（kill 路径）

| 步 | 时刻 | 谁做 | 产物 |
|---|---|---|---|
| 1 | 运行前 | 测试驱动建 case 目录 | 目录（属主=主体账户） |
| 2 | 运行前 | Main 创建具名 Job + 写指纹 | 内核对象 |
| 3 | 运行前 | Main 写 `run.state.json`（`CREATED`）、启动 Watchdog | 状态文件 + 子进程 |
| 4 | 运行中 | Main 挂起创建 worker → assign → resume，写 `mainJobMembership` | `main-verdict.json` |
| 5 | 运行中 | 测试驱动 `Invoke-WdLineageScan`（3 轮快照）→ 写 before 文件 | `external-lineage-before-kill.json` |
| 6 | 运行中 | Main 心跳；Watchdog 只观察 | `run.state.json` |
| 7 | 击杀时刻 | 测试驱动 `Stop-Process` 杀 Main → **随后**写 `kill-proof.json` | `kill-proof.json` |
| 8 | 回收 | Watchdog：读 before 列表 → 3 次 accounting 采样（间隔 ~120ms，总窗口 ~240ms）→ 严格 PID 列表 → `TerminateJobObject` → 轮询空集 → 逐 pid 复查 → after accounting → after 严格列表 | `watchdog-verdict.json`（**此时一次性落盘**） |
| 9 | 回收后 | 测试驱动 `Test-WdLineageGone` → 写 after 文件 | `external-lineage-after-reclaim.json` |
| 10 | 判定 | verify → recheck | `verify-*.json` → recheck 读它比较 |

**要点**：内核数据只在第 8 步被"读"，而它的**唯一载体**是第 8 步末尾写出的那一个 JSON。第 8 步之前没有任何持久化的内核快照，第 8 步之后内核对象已销毁（`CloseHandle` 后 Job 立即消失）→ **无法事后重放**。

### 1.4 证据项 × 采集者 × 写入位置 × 判定者 × 可改写性（要求表）

| 证据项 | 采集者 | 写入位置 | 判定者 | 写入主体能否改写 |
|---|---|---|---|---|
| Job 存在与身份（`jobIdentity.opened/openWin32/fingerprint*`、`proven`） | Watchdog | `*.watchdog-verdict.json` → `jobIdentity` | E5（`verify:110-137`） | **能**（同账户可写；且 `fingerprintExpected` 的期望值取自主体可写的 `run.state.json`） |
| 成员集快照（`jobPidsBefore`、`pidsBeforeTriples`、`jobPidsBeforeCount`） | Watchdog | 同上 → `reclaim` | E6 / E8 / E9b（`verify:583-589`、`:1020`） | **能** |
| 内核 accounting（`accountingBefore/After` + `accountingSamplesBefore`×3） | Watchdog | 同上 → `reclaim` | E7b（`verify:361-499`） | **能**（数值是内核真值，落盘后即可改；改完仍自洽） |
| 严格 PID 列表（`strictListBefore/After`，含 `assigned`/`returned`/`complete`） | Watchdog | 同上 → `reclaim` | E7b / E8（`verify:605-621`） | **能** |
| 终止与空集观测（`terminateJobOk`、`jobEmptyObserved`、`jobPidsAfter`、`perPidGone`） | Watchdog | 同上 → `reclaim` | E6 / E7b / E8 | **能** |
| 成员入 Job 记录（`workers[].assigned/resumed/triple`、`mainJobMembership[].jobPids`） | Main | `*.main-verdict.json` | E6（worker 身份）/ E9b（`verify:996-1041`） | **能** |
| 状态机成员副本（`state.workers`） | Main | `run.state.json` | E10（`verify:782-818`） | **能**（且 Watchdog 整文件重写时会覆盖） |
| 外部血缘 before（`members[].pid/ppid/startUtc`、`raceWarnings`、`jobPidsAfterScan`、`externalParentPids`） | 测试驱动 | `external-lineage-before-kill.json` | E8（`verify:565-776`） | **能** |
| 外部血缘 after（`checks[].alive`、`stillAlive`） | 测试驱动 | `external-lineage-after-reclaim.json` | E8 | **能** |
| 击杀时刻与击杀前心跳（`killedUtc`、`heartbeatCountAtKill`） | 测试驱动 | `kill-proof.json` | E9（`verify:860-993`） | **能** |
| 心跳时间线（`heartbeatTimeline`、`lastHeartbeatUtc`、`heartbeatCount`） | Main | `*.main-verdict.json` | E9 | **能** |
| 状态机终态（`stage`、`watchdogResult`、`watchdogStageFinal`、`events`） | Main + Watchdog | `run.state.json` | E10 | **能**（双写，任何一方都可整体覆盖） |
| 自证不在 Job（`selfInJob`、`selfInJobBasis`） | Watchdog | `*.watchdog-verdict.json` | E3（`verify:95-100`） | **能** |
| 判定器结论（`findings`、`verdict`） | 判定器 | `verify-*.json` / `recheck` 输出 | 交叉比较 | **能**（recheck 读取 `verify-*.json` 仅用于结论比较，不参与判据推导） |

### 1.5 盘点得出的三个直接结论

1. **所有 14 项证据的写入位置都在主体账户可写的路径下**，没有任何一项具备"主体不可写"属性。【代码】+【实测-本轮】
2. **"独立"目前只是实现层面的独立**（Watchdog 是独立进程、外部扫描是独立进程），**不是通道层面的独立**。进程独立 ≠ 证据独立：独立进程写出的文件，主体照样能改。
3. **主判定器与重判器消费同一批文件**，因此"两侧一致"只能证明两个实现没有分歧，不能证明数据未被改写。【代码】

---

## 2. 必须区分的两种能力：A 与 B

### 2.1 能力 A：真实内核读取能力

A 回答的问题是：**我们是否真的能从内核拿到 Job 的真实状态，并且读失败时不会伪装成"0 个进程"？**

| A 项 | 实现 | 结论 | 来源 |
|---|---|---|---|
| `QueryInformationJobObject` P/Invoke | `wd-lib.ps1:108-110`，`SetLastError=true` | 存在且带错误码 | 【代码】 |
| `JobObjectBasicAccountingInformation`（infoClass=1） | `Get-WdJobAccounting`（`wd-lib.ps1:297-340`），结构体 8 字段含 `TotalProcesses`/`ActiveProcesses`/`TotalTerminatedProcesses` | 有实现 | 【代码】 |
| `JobObjectBasicProcessIdList`（infoClass=3） | `Get-WdJobPidListStrict`（`:342-409`）先写 `slots` 头，再按指针宽度取值 | 有实现 | 【代码】 |
| `ERROR_MORE_DATA` 扩容 | `win32=234` 时读回首 4 字节 `assigned` 作为所需槽位，`slots = max(slots*4, max(need+8,32))` 重试；超过 `MaxSlots` 显式失败 | 正确（不把截断当成功） | 【代码】 |
| 截断判定 | 成功返回后仍要求 `count >= assigned` 才算 `complete=true`；否则扩容重试 | 正确 | 【代码】 |
| 空集合处理 | 空 Job：`assigned=0/returned=0/complete=true`、`pids=@()` | 已实测（历史） | 【实测-历史】R51 |
| 零句柄处理 | `$Job -eq [IntPtr]::Zero` → `ok=false` 且计数字段为 `$null`（**不当 0**） | 正确 | 【代码】 |
| 短读处理 | `$ret -ne 0 -and $ret -lt $size` → `ok=false` | 保守正确 | 【代码】（注：该判据依赖 `lpReturnLength` 被填充，Windows 对此参数的填充行为未单独实测） |
| 失败不降级 | accounting 读失败 → `accountingProblems` → `accountingConsistent=null` → `strictFail=true` → `result=FAIL`；判定器侧则判 `INSUFFICIENT_EVIDENCE` | 正确（失败≠零） | 【代码】`wd-watchdog.ps1:349-392`、`verify:380-391` |
| 计数语义 | `TotalProcesses` 为生命周期累计（单调不减）；`TotalTerminatedProcesses` 在本机 **terminate 后仍为 0**，故判据不要求其非零 | 与实测一致 | 【实测-历史】R51 |
| 真实读数 | 自建 Job：空 Job `total=0/active=0`；3 worker 后 `total=9/active=9`；`TerminateJobObject` 后 `active=0`；`InitialSlots=1` 时扩容至 `assigned=9/returned=9/complete=true`；`MaxSlots=2` 时返回 `ok=false` | A 成立 | 【实测-历史】R51（本轮未复跑） |

**A 的结论：成立。** 内核读取链路真实、失败语义保守、截断与空集合都不会被误读成"干净结果"。这也是 R51 能把 `job_accounting` 判成 PASS 的原因。

### 2.2 能力 B：证据独立性与防篡改能力

B 回答的问题是：**这条证据在"被判定主体可能说谎并改写记录"的前提下，还有没有证明力？** 它必须同时满足四项，缺一不可：

| B 判据 | 要求 | 现状 | 结论 |
|---|---|---|---|
| B1 独立通道 | 证据经由主体**无法写入**的通道产生并留存（不同账户 + ACL / 内核对象持有 / 外部系统） | 全部证据写在主体自有目录；目录由主体创建（`wd-main.ps1:36`） | **不满足** |
| B2 主体不可改写 | 主体即使拿到全部路径，也无法修改/删除/替换证据 | `Authenticated Users = Modify`（含 DELETE）继承 ACE；所有者=主体账户（可 `WRITE_DAC`） | **不满足**【实测-本轮】 |
| B3 Main 与 Reviewer 不共享可改写数据 | 判定者读取的数据与主体能写的数据**不相交**（或至少判定侧有独立副本） | 两个判定器读的是同一批文件；`external-lineage-*.json`、`kill-proof.json` 也是同账户写 | **不满足** |
| B4 成员身份有独立于 JSON 的验证依据 | 除 JSON 之外，存在可复算的锚（如运行期第三方进程直读、受保护 append-only 流） | 唯一"非 JSON"的证据是内核对象，但它在 `CloseHandle` 后即销毁，运行结束后**不可重放** | **不满足** |

### 2.3 A 通过 ≠ B 通过（本轮核心论点）

- **A 是"读取机制的属性"**：`QueryInformationJobObject` 返回的是内核真值，代码路径无误，失败语义正确。A 可以用单元测试和一次自建 Job 实验证明。
- **B 是"证据载体的属性"**：证据一旦被序列化成 JSON 落到主体可写目录，"它是内核真值"这个属性就**不再可验证**——判定者拿到的只是字节。
- 两者正交：**A 全对而 B 全错，完全可能同时成立**，当前实现就是这个状态。
- 由此推出的工程规则：**A 的验收不能作为 B 的验收依据**。"`job_accounting` 判 PASS"只能说明"当时的读数是自洽的"，不能说明"这份读数没被人改过"。

### 2.4 R51 反例：5→3 同步伪造后双 PASS

**反例内容**（R51 独立 Reviewer 报告 §3.1 的 A06 + R51 终判记录中的"全量同步"变体）：

把 `watchdog-verdict.json` 的成员集从 5 个裁到 3 个，并**同步**裁剪与之同源的字段：

| 被改字段 | 位置 | 目的 | 出处 |
|---|---|---|---|
| `reclaim.jobPidsBefore`（5→3） | watchdog-verdict | 缩小宣称的成员集 | Reviewer §3.1 |
| `reclaim.pidsBeforeTriples`（同步删 2 项） | watchdog-verdict | 让逐 pid 身份记录自洽 | Reviewer §3.1 |
| `reclaim.perPidGone`（同步删 2 项） | watchdog-verdict | 让"每个都死了"自洽 | Reviewer §3.1 |
| `reclaim.jobPidsBeforeCount`（5→3） | watchdog-verdict | 数量自洽 | Reviewer §3.1 |
| `mainJobMembership[0].jobPids`（同步改 5→3） | main-verdict | 让跨进程互证继续成立 | Reviewer §3.1 |
| `reclaim.accountingBefore.activeProcesses`（5→3） | watchdog-verdict | **关键**：让内核计数与裁剪后的成员集一致 | R51 终判记录 |
| `reclaim.accountingSamplesBefore`（3 个采样同步改） | watchdog-verdict | 让单调性/上界检查继续成立 | R51 终判记录 |
| `reclaim.strictListBefore`（`assigned/returned/pids` 同步裁到 3） | watchdog-verdict | 让"严格列表"这个"独立尺寸锚"失效 | R51 终判记录 |

> 为什么要连 accounting 一起改：单独裁剪成员集的版本（N31）会被 `accountingActive > jobListCount` 的尺寸锚拒掉（见下文对照），所以"能 PASS 的伪造"必然是**全量同步**伪造。这一点本身就是 B 不成立的证据——**拒与过只取决于伪造是否彻底**。

**判定结果**：`verify` 与 `recheck` **均 PASS**（R51 独立 Reviewer 报告 §3.1 表格第 13 行、§3.1 正文）。【实测-历史】R51（本轮未复跑，仅引用归档结论）

**这个反例证明了什么、没证明什么**：

| 命题 | 是否被证明 |
|---|---|
| A（内核读取）有问题 | **否**。反例没有触碰任何内核调用；A 依然成立 |
| B（证据独立性）不成立 | **是**。所有被改字段都是同源 JSON，改完仍然自洽 |
| 判据本身"写错了" | **否**。判据在"输入未篡改"前提下是对的 |
| 「内核真值」这个说法能救 L-3 | **否**。内核真值只存在于被读出的那一瞬间；落盘后它就是普通字节 |

**关键的对照实验（同源负向用例 N31）**：只改成员集、**不改** accounting 的版本被判 `INSUFFICIENT_EVIDENCE`（`negative-postfix.json` N31：`member list shrunk 5->3 with triples/perPid reduced consistently` → `rejected=true`）。**【实测-历史】R51**

这个对照非常有信息量：

- 拒与过之间的差别**不是**"证据是否来自内核"，而是"伪造者改得够不够全"；
- 也就是说，**判据的强度取决于攻击者的彻底程度，而不取决于证据的来源**——这正是 B 不成立的判定性标志；
- 反过来看，`accountingActive > jobListCount` 这类尺寸锚**确实**提高了攻击成本（N31 因此被拒），这是 R51 的真实收益，应当保留；但它只能对抗"不彻底的伪造"，无法对抗"彻底的伪造"。

---

## 3. 独立观察者方案设计

三条候选路径。评定维度统一为：前提条件 / 权限要求 / 失败模式 / 可检测的攻击面 / 本轮能否落地。

### 3.1 方案 A：独立账户下的 observer 进程，运行期持句柄直读内核

**思路**：observer 以独立账户（复用 A1 账户池中的 `dsh-reviewer`，或新增 `dsh-observer`）启动；在 worker 启动后、Main 被杀前，按名 `OpenJobObjectW(JOB_OBJECT_QUERY)` 拿到句柄并**持有到全程结束**；每隔固定间隔直读 accounting 与 `JobObjectBasicProcessIdList`，把结果写入**受 ACL 保护的证据目录**（observer 有写权限，主体账户无写权限）。

**前提条件**：

| # | 前提 | 现状 |
|---|---|---|
| A-1 | 存在第二个账户 | **不满足**（`dsh*` 账户 = 0，当前非管理员） |
| A-2 | Job 对象显式 DACL 授予 observer SID `JOB_OBJECT_QUERY`（0x0004） | **不满足**：`CreateJobObjectW(attrs=NULL)` → 默认 DACL 只覆盖创建者账户/SYSTEM/Administrators |
| A-3 | observer 与 Main **同一会话**才能看到 `Local\` 命名空间 | **未验证**（`Local\` 为会话命名空间，跨会话不可见；跨账户同会话可见性属推断）【推断-未验证】 |
| A-4 | observer 可执行 `CreateProcessWithLogonW` 启动 | 已实测该 API 可由非提权进程调用（账户不存在时返回 1326 而非 5）【实测-历史】A0 |
| A-5 | 受保护证据目录（主体不可写） | **不满足**（无 `DSH-DATA`，无 PROTECTED_DACL 目录） |

**权限要求**：

| 对象 | 需要的权限 | 说明 |
|---|---|---|
| Job 对象 | `JOB_OBJECT_QUERY`（0x0004） | 只读 accounting + PID 列表；**不给** `JOB_OBJECT_TERMINATE`/`ASSIGN_PROCESS`（观察者不应有能力改变被观察对象） |
| 证据目录 | `FILE_ADD_FILE` + `FILE_APPEND_DATA`（不給 `DELETE`/`FILE_WRITE_DATA`/`WRITE_DAC`） | 只能新增，不能改已有 |
| 目标 worker 进程 | 若需 `startUtc`：`PROCESS_QUERY_LIMITED_INFORMATION` | **跨账户默认被进程 DACL 拒绝**（见失败模式 F3） |

**失败模式**：

| # | 失败 | 表现 | 判定后果 |
|---|---|---|---|
| F1 | Job DACL 未授权 | `OpenJobObjectW` 返回 `win32=5`（拒绝访问） | 观测缺失 → `INSUFFICIENT_EVIDENCE`（不得回退到读 JSON） |
| F2 | 会话隔离 | `win32=2`（对象不存在，实际是跨会话不可见） | 同上；且**极易被误判为"Job 已销毁"**，必须在证据里区分 win32=2/5 |
| F3 | 跨账户读不到 worker 进程 | `OpenProcess` 拒绝 → 拿不到 `startUtc`/`owner` | 只能靠 Job 侧 PID 列表（不需要目标进程句柄），**pid 复用防护退化**：需改为"句柄持有期内的 pid 不可能被同 Job 复用"论证 |
| F4 | observer 被主体杀死 | 无采样 | 缺失 → `INSUFFICIENT_EVIDENCE`；但 observer 只读、不参与回收，被杀不影响 Worker 回收 |
| F5 | observer 自身成为主体后代 | WMI 血缘里多一个非成员后代 | 外部覆盖判据需排除 observer 自身（§6.3 排除集） |

**可检测的攻击面**：

| 攻击 | 能否被本方案检出 |
|---|---|
| 事后改 JSON（当前 A06 手法） | **能**：observer 的采样在受保护目录，主体改不了 |
| 运行期同步伪造 | **能**：observer 的读数是自己读的，主体无法同步 |
| 同名 Job 替换 | **基本能**：observer 早期打开并持句柄，对象在句柄存在期间不能被同名的第二个对象取代（内核命名/生命周期语义）；但**必须**要求 observer 在首个采样前就绑定名字并记录 `openWin32`，否则替换窗口存在【推断-未验证】 |
| 伪造 `jobName` 期望值（主体写假 state 指向自己新建的 Job） | **能**：`jobName` 改由 driver 在运行前生成并作为承诺值（§6.2 C8），不从 `run.state.json` 读 |
| observer 自身被替换/冒名 | 只能靠进程 triple + 受保护目录里的写入者 SID 记录 |

**本轮能否落地**：**否**。缺 A-1/A-2/A-5 三项硬前提，任一项都需要负责人批准 + 管理员操作。本轮只能给出契约与验收判据。

---

### 3.2 方案 B：Watchdog 迁入独立账户 + 受 ACL 保护的 append-only 证据流

**思路**：把 Watchdog 从"同账户子进程"改为"独立账户进程"；它不再写单个 `watchdog-verdict.json`，而是向受保护目录写**事件流**：每条观测一个文件（或一行），带 `sequence`、`nonce`、`prevHash`、`payloadSha256`；目录 ACL 保证 Watchdog 只能新增、不能修改/删除，主体账户对该目录**完全无权**。

**前提条件**：

| # | 前提 | 现状 |
|---|---|---|
| B-1 | Watchdog 以独立账户启动（`CreateProcessWithLogonW` 或计划任务） | **不满足**（当前 `Start-Process` 同账户，`wd-main.ps1:120`） |
| B-2 | 受保护目录已存在且 DACL 正确（`PROTECTED_DACL`，AU ACE=0） | **不满足**（`F:\DSH\DSH-DATA` 不存在） |
| B-3 | Watchdog 能按名打开 Job（需要 Job DACL 授权，同 A-2） | **不满足** |
| B-4 | 追加写语义经实测确认：授予 `FILE_APPEND_DATA` 后，即便 `SetFilePointer` 到中间位置也无法覆盖既有字节 | **未验证**，必须在实施前用一个小实验确认；若不成立，改为"每条证据一个独立文件 + 目录无 `DELETE`" |
| B-5 | 原子创建目录的执行顺序（P3→P1/P2/P4） | 已有规程，未执行 |

**权限要求**：

| 对象 | Watchdog（独立账户） | 主体账户（Main/Worker） |
|---|---|---|
| 证据目录 | `FILE_ADD_FILE` + `FILE_APPEND_DATA` + `FILE_READ_ATTRIBUTES` | **无任何 ACE**（连 `FILE_LIST_DIRECTORY` 都不给，实现"可达但不可枚举"） |
| 已有证据文件 | 只读 | 无 |
| Job 对象 | `JOB_OBJECT_QUERY` + `JOB_OBJECT_TERMINATE` + `JOB_OBJECT_ASSIGN_PROCESS` | 无（主体不应能终止被观察 Job） |

**失败模式**：

| # | 失败 | 表现 | 后果 |
|---|---|---|---|
| G1 | 目录 ACL 被父目录继承 ACE 污染（`F:\` 根 AU 继承 ACE 含 DELETE） | 主体仍可删目录内文件 | L-3 结论不成立；需 `PROTECTED_DACL` + 逐项核验 AU ACE=0（已有 P3 规程） |
| G2 | 新文件属主是 Watchdog → 属主隐含 `WRITE_DAC` → 可改自己文件的 DACL 再改内容 | 追加语义被绕过 | 需 `CREATOR OWNER` 映射到管理员，或由管理员预建目录并把 owner 设为 SYSTEM |
| G3 | Watchdog 崩溃 | 事件流中断 | `INSUFFICIENT_EVIDENCE`（不能"从断点续写"） |
| G4 | 时间戳依赖系统时钟 | 时钟不可改（需 `SeSystemtimePrivilege`，本账户非管理员），但**记录值可改** | 用单调计数（`GetTickCount64`/QPC）作为主锚，UTC 只作旁证 |
| G5 | 事件流本身被"重放/回滚"（把整个目录换回旧快照） | 若目录无 `DELETE` 但父目录可改名，仍可能整体替换 | 需要父目录也不可改；或判定者保留运行前的目录签名 |

**可检测的攻击面**：

| 攻击 | 能否检出 |
|---|---|
| 事后改判据输入 | 能（主体无写权限） |
| 只删一条证据 | 能（`sequence` 断号） |
| 整段替换（同一 nonce 重放） | 能（哈希链首锚 + nonce 由 driver 承诺） |
| 伪造"更早"的时间线 | 能（单调计数不可回退；UTC 与 tick 双记） |
| 主体伪造一个新 Job 骗过 Watchdog | 取决于 `jobName` 是否 driver 承诺值（C8） |

**本轮能否落地**：**否**。B-1~B-5 全部未满足，且 B-4 的语义本身就需先做实验。

---

### 3.3 方案 C：同账户下的"密码学自证"（可实施、但不改变结论）

**思路**：不引入账户与 ACL，只做三件事：① driver 预生成 `nonce`；② 每个证据文件顶层写 `evidenceProvenance`（§6.1）；③ 每条观测带 `sequence` + `prevHash`，形成链。判定器校验链完整、nonce 一致、序号连续。

**前提条件**：无额外账户/ACL；只需要改脚本与判定器（本轮禁止）。

**能解决什么**：

- **事后单点篡改可检出**（改了 payload 但没重算链 → 断链）；
- **串用别的运行证据可检出**（`nonce` 不匹配）；
- **遗漏/删条目可检出**（`sequence` 断号）。

**不能解决什么**（必须写清，否则会被误用为"L-3 已关闭"）：

- 主体**同账户**，可以在伪造后**整链重算**（哈希链不是签名，没有密钥）；
- 即使引入 HMAC，密钥也必须放在主体不可读的地方 → 又回到账户/ACL 问题；
- 因此**方案 C 只能提高成本，不能改变判定**。

**本轮能否落地**：本轮只能写契约（**是**）；实现**否**（禁止改脚本）。

**结论**：方案 C 是方案 A/B 的**补充**，不是替代。

### 3.4 方案对比与本轮落地结论

| 维度 | A：独立账户 observer | B：Watchdog 迁独立账户 + append-only | C：同账户哈希链 |
|---|---|---|---|
| 是否需要新账户 | 是 | 是 | 否 |
| 是否需要 ACL/受保护目录 | 是 | 是 | 否 |
| 是否需要改 Job DACL | 是 | 是 | 否 |
| 能否检出"事后改 JSON" | 能 | 能 | 部分（未重算链时能） |
| 能否检出"运行期同步伪造" | **能** | **能** | **不能**（可整链重算） |
| 能否让 L-3 判 PASS | 可以（前置齐备后） | 可以 | **不可以** |
| 本轮能否实施 | 否 | 否 | 否（仅契约） |
| 主要风险 | 跨会话/跨账户可见性未验证 | append-only 语义未验证；owner 隐含 WRITE_DAC | 容易被误当成"已解决" |

**推荐**：**A 为主、C 为辅**。理由：A 只需要 observer 一个进程 + 一次 Job DACL 授权，改动面比 B 小（不需要改 Watchdog 的账户归属与全部写入路径），且与现有 `Get-WdJobAccounting`/`Get-WdJobPidListStrict` 直接复用（同一份 P/Invoke 代码在独立进程里跑，A 的能力直接继承）。B 更适合作为 A 的第二期加固（把"实时采样"升级成"不可回滚的事件流"）。

---

## 4. 证据完整性保护设计

### 4.1 证据写入者 / 读取者 / 权限主体 / 生命周期（目标态）

| 证据 | 写入者（账户） | 写入位置 | 读取者 | 该位置的权限主体 | 生命周期 |
|---|---|---|---|---|---|
| `observation-*.json`（新增） | observer（`dsh-reviewer`/`dsh-observer`） | `DSH-DATA\evidence\<runNonce>\`（受保护） | 判定器（同账户）、负责人 | SYSTEM/Administrators（owner）；observer 仅追加 | 运行期逐条追加，归档保留 |
| `watchdog-verdict.json` | Watchdog（独立账户后） | 同上 | 判定器 | 同上 | 结束时一次 |
| `main-verdict.json` | Main（主体账户） | **主体自有目录**（保持现状，明确标注"主体可写，仅用于交叉比对，不构成锚"） | 判定器 | 主体 | 运行期反复覆盖 |
| `run.state.json` | Main + Watchdog | 主体自有目录（同上标注） | 双方 | 主体 | 全程 |
| `external-lineage-*.json` | 独立 observer（**不是**测试驱动） | 受保护目录 | 判定器 | SYSTEM/Administrators | 各一次 |
| `kill-proof.json` | driver（独立于主体） | 受保护目录 | 判定器 | SYSTEM/Administrators | 一次 |
| `evidenceProvenance` 块 | 每个文件各自的写入者 | 文件顶层 | 判定器 | 同该文件 | 随文件 |

**关键变化**：把"外部血缘采集"和"击杀证明"从**同账户测试驱动**搬到**独立 observer**，否则这两类证据永远只是"主体自己说自己死了"的第二份副本。

### 4.2 nonce 与 sequence

| 项 | 设计 | 校验规则 | 失败语义 |
|---|---|---|---|
| `nonce` | 运行前由 driver 生成 128-bit（32 hex 字符）；同时提供给 Main、observer、判定器三个主体；**不写入主体可写的位置**作为期望值来源 | 每个证据文件的 `nonce` 必须与 driver 承诺值逐字符相等 | 不相等 → `FAIL`（该证据不属于本次运行，属串用/伪造，不是"缺失"） |
| `sequence` | 每个通道独立单调，从 0 开始，严格 +1 | 缺号、重号、倒退 → 断链 | 缺号 → `INSUFFICIENT_EVIDENCE`；重号/倒退 → `FAIL` |
| 绑定 | `nonce` 参与每条记录哈希：`payloadSha256 = SHA256(channel‖nonce‖sequence‖canonical(payload))` | 与文件内声明比对 | 不一致 → `FAIL` |
| 重放防护 | driver 承诺值里同时包含 `runId` 与 `startedUtc`；判定器要求 `collectedAtUtc >= startedUtc` | 早于开始时间 → `FAIL` | 同左 |

### 4.3 append-only + ACL

| 机制 | 设计 | 未验证点（必须在实施前实测） |
|---|---|---|
| 目录权限 | 主体账户**无任何 ACE**；observer 仅 `FILE_ADD_FILE`/`FILE_APPEND_DATA`/`FILE_READ_ATTRIBUTES`；不授予 `FILE_DELETE_CHILD`、`DELETE`、`WRITE_DAC` | —— |
| 已有文件 | observer 无 `FILE_WRITE_DATA`；每条观测独立文件（避免依赖"追加语义"） | 单文件追加在 `SetFilePointer` 下是否被强制到 EOF：**未验证**（F4/G2） |
| owner 问题 | 目录由管理员原子创建，owner 设为 `SYSTEM`；`CREATOR OWNER` 映射为 `SYSTEM`，使 observer 新建的文件 owner 不是自己 | 需要在测试环境确认 `CREATOR OWNER` 映射对新文件生效 |
| 防整体替换 | 父目录同样不可被主体改（否则整目录改名/换掉即可回滚） | 需与 `F:\` 继承 Deny 的既有语义一起评审（历史坑：`F:\` 的 AU 继承 ACE 含 DELETE） |

### 4.4 哈希链

```
entry[n].payloadSha256 = SHA256(channel ‖ nonce ‖ n ‖ canonical(payload_n))
entry[n].prevHash      = entry[n-1].payloadSha256        (n=0 时 prevHash = anchorHash)
anchorHash             = SHA256(nonce ‖ runId ‖ startedUtc)   ← driver 承诺，判定器独立持有
```

| 校验 | 判据 | 失败语义 |
|---|---|---|
| 锚点 | 首条 `prevHash` == `anchorHash` | 不等 → `FAIL`（链被替换） |
| 连续性 | `prevHash[n] == payloadSha256[n-1]` | 断 → `FAIL` |
| 完整性 | 每条 payload 重算哈希与声明相等 | 不等 → `FAIL` |
| 完整性（缺失） | 目录内文件集合与 `sequence` 集合一致 | 缺 → `INSUFFICIENT_EVIDENCE` |

**必须明确的局限**：哈希链只防"改而不重算"，**不防"整链重算"**。在方案 C（同账户）下，主体可以重算全部哈希 → 链完整但内容是假的。因此 §6.2 的 PASS 条件中，`channel` 必须来自 A/B 类通道，否则链再完整也不能 PASS。

### 4.5 时间源

| 时间源 | 用途 | 可信度 | 说明 |
|---|---|---|---|
| `Get-Date().ToUniversalTime()` | 记录 `collectedAtUtc` | 中 | 系统时钟；修改需 `SeSystemtimePrivilege`（管理员）。【实测-本轮】当前会话非管理员 → 主体无法改时钟。**但记录值可改** |
| `GetTickCount64()` | 单调锚（ms） | 高 | 不可回退（除重启），主体无法伪造"倒退"；用于证明采样间隔与顺序 |
| QPC（`Stopwatch`） | 高精度间隔 | 高 | 用于证明"3 个采样确实分布在不同时刻" |
| 双写规则 | 每条记录同时写 `collectedAtUtc` + `monotonicMs` | —— | 只信 UTC 会被"时间线压平"骗过（R51 L-2 反例：7 条心跳压成同一微秒仍 PASS【实测-历史】）；只信 tick 无法跨重启定位。二者必须同时存在并交叉校验 |

**要求**：`l3_evidence_independence` 的 PASS 必须包含"至少 3 个采样点、`monotonicMs` 严格递增、且采样窗口覆盖 worker 实际存活期"，否则无法排除"只在回收瞬间采一次然后整体伪造"。

### 4.6 「运行期实时内核查询」vs「运行结束后离线 JSON 审计」能力边界

| 能力 | 运行期实时内核查询（方案 A/B） | 运行结束后离线 JSON 审计（现状） |
|---|---|---|
| 证明"某时刻 Job 内有 N 个进程" | **能**（读自己的句柄，读数即证据） | 能，但只能证明"文件上是这么写的" |
| 证明"某个 pid 在某时刻属于 Job" | 能（PID 列表 + 采样时刻） | 能，但 pid 集合可被同步裁剪（A06/N31） |
| 证明"某 pid 是 Main 后代" | 部分能（需 WMI/PPID 扫描，跨账户受 F3 限制） | 能读，但样本本身可被改写 |
| 防"事后改写证据" | **能**（主体无写权限） | **不能** |
| 防"运行期同步伪造" | **能**（主体无法参与观测） | **不能**（攻击者可以等证据写完再统一改） |
| 证据缺失后能否重建 | 不能（内核对象已销毁） | 不能 |
| 能否证明"从未观测到的进程" | 不能（覆盖边界问题，与 L-3 正交） | 不能 |
| 成本 | 账户 + ACL + 一个新进程 + 判定器改造 | 零（但不可信） |

**一句话**：离线审计只能回答"文件说什么"，实时查询才能回答"内核当时是什么"。**L-3 要的是后者。**

---

## 5. 本轮的实现边界声明

### 5.1 为什么"同账户同目录下多份 JSON"不构成独立通道

| # | 理由 | 依据 |
|---|---|---|
| 1 | **可写**：主体对目录有 `Modify`（含 DELETE），对文件有写权限 | 【实测-本轮】`Get-Acl`：`Authenticated Users = Modify, Synchronize` |
| 2 | **可同步**：伪造者可以在写完后统一改多份文件，使它们彼此自洽 → "多份文件互证"退化为"一份文件的多个副本" | 【实测-历史】R51 A06 |
| 3 | **可改权**：目录属主是主体账户，主体可 `WRITE_DAC` 重写 DACL，任何"事后加的保护"都可被撤销 | 【代码】`wd-main.ps1:36` 主体建目录 +【实测-本轮】属主 |
| 4 | **可删除**：删掉不利证据（如 after 快照）在判定上只会得到 `INSUFFICIENT_EVIDENCE`，而不是 `FAIL` → 攻击者的最优策略变成"删" | 【代码】`verify:560-564`（缺失→INSUFFICIENT） |
| 5 | **换成另一个目录也不成立**：换目录不改变"同账户拥有写权限"这一事实；除非该目录所在位置有 ACL 隔离，否则只是换个路径 | 逻辑推论 |

因此：**复制、改名、加时间戳、加哈希、加签名（无独立密钥）都不构成独立通道。**

### 5.2 由此得出的判定

> **L-3 在 RUNTIME-52 必须维持 `INSUFFICIENT_EVIDENCE`。**
>
> 依据：B1–B4 四项全部不满足（§2.2）；R51 A06 反例已证明"同步伪造可双 PASS"（§2.4）；本轮无任何新增独立通道（§5.1）。
>
> 同时保留：`job_accounting` 的 A 级结论仍然成立（内核读数真实、失败不降级），可以作为**"证据自洽性"**的依据，**不能**作为"证据未被改写"的依据。

### 5.3 缺失前置条件清单（逐条）

| # | 前置条件 | 现状 | 谁批 | 依据 |
|---|---|---|---|---|
| P1 | **账户池**：至少 1 个独立观察账户（`dsh-reviewer` 或新增 `dsh-observer`），常驻不按任务建删 | 账户数 = 0 | 负责人（A1） | `RUNTIME-38_A1审批材料.md` §7.3（C-A1-1~C-A1-5） |
| P2 | **Job 对象 DACL 授权**：`CreateJobObjectW` 改用显式 `SECURITY_ATTRIBUTES`，给 observer SID `JOB_OBJECT_QUERY`；需确认 Main 作为创建者（owner）是否无需提权即可 `WRITE_DAC` | 未实施；当前 `attrs=NULL` | 负责人 + 一次实测 | §3.1 A-2 |
| P3 | **受保护证据目录**：`DSH-DATA` 原子创建 + `PROTECTED_DACL` + 主体账户无 ACE | **不存在** | 负责人 + 管理员 | `RUNTIME-38` A3；`RUNTIME-21` 权限矩阵 |
| P4 | **append-only 语义实测**：`FILE_APPEND_DATA` + `SetFilePointer` 的实际行为；`CREATOR OWNER` 映射是否让新文件 owner ≠ observer | 未验证 | 负责人（一次实验） | §4.3 |
| P5 | **跨账户可见性实测**：独立账户同会话能否 `OpenJobObjectW('Local\...')`；跨会话是否必然 `win32=2` | 未验证 | 负责人（一次实验） | §3.1 A-3/F2 |
| P6 | **observer 启动机制**：`CreateProcessWithLogonW` 已在 A0 验证可调用（非提权），但**未验证**它能启动一个长期持句柄的进程并跨账户读 Job | 部分验证 | 负责人（A1 后） | 【实测-历史】A0 |
| P7 | **driver 承诺值通道**：`nonce`/`runId`/`jobName` 必须由 driver 生成并写入主体不可写的位置 | 不存在 | 随 P3 | §6.2 C8 |
| P8 | **判定器改造**：新增 `evidenceProvenance` 校验与 `l3_evidence_independence` finding | 未实施（本轮禁止改脚本） | 我方下一轮 | §6 |
| P9 | **A1 批准** | 未批 | 负责人 | `RUNTIME-34_A1-A8唯一裁定表.md` |

> **P1 批准 ≠ P3 完成 ≠ L-3 可判 PASS**。三者是递进关系，任何一环缺失都回到 `INSUFFICIENT_EVIDENCE`。

---

## 6. 接口契约（供 R52/R53 实现）

### 6.1 `evidenceProvenance` 块

**位置**：**每个**证据文件的顶层（不是全局单例），因为每个文件的写入者/通道/读者都不同。字段名固定为下列 8 个，判定器按此名读取，不得改名。

```json
"evidenceProvenance": {
  "channel": "independent_observer_process",
  "writerSid": "S-1-5-21-...-1003",
  "readerSid": "S-1-5-21-...-1004",
  "subjectSid": "S-1-5-21-...-1001",
  "aclIsolated": true,
  "collectedAtUtc": "2026-12-05T01:23:45.6789012Z",
  "nonce": "3f9c...（32 hex）",
  "sequence": 7
}
```

| 字段 | 类型 | 必填 | 语义 | 取值约束 | 失败语义 |
|---|---|---|---|---|---|
| `channel` | string | 是 | 证据通道类别 | 枚举：`independent_observer_process` / `watchdog_protected_append_only` / `same_account_file` | 缺失/非枚举 → `INSUFFICIENT_EVIDENCE`；`same_account_file` → 该证据**不得参与** L-3 PASS |
| `writerSid` | string | 是 | 实际写入者账户 SID（`S-1-5-...`，**不是** 用户名） | 必须可解析为合法 SID 字符串 | 缺失/格式错 → `INSUFFICIENT_EVIDENCE` |
| `readerSid` | string | 是 | 判定器运行账户 SID | 同上 | 同上 |
| `subjectSid` | string | 是 | 被判定主体（Main/Worker）账户 SID | 同上 | 同上 |
| `aclIsolated` | bool | 是 | 该证据所在位置是否**实测**确认"主体账户无写权限" | 必须 `-is [bool]` 且为 `true` 才可用于 PASS；`"true"`/`1`/`$null` 一律无效 | 类型错 → `INSUFFICIENT_EVIDENCE`；`false` → 不得 PASS |
| `collectedAtUtc` | string | 是 | 采集时刻（UTC，ISO-8601 7 位小数、带 `Z`） | 必须可 `TryParse`（`RoundtripKind`）；且 `>= runStartedUtc` | 不可解析/早于开始 → `FAIL` |
| `nonce` | string | 是 | 本次运行的随机承诺值 | 32 位小写 hex；必须与 driver 承诺逐字符相等 | 不等 → `FAIL`（串用/伪造） |
| `sequence` | int | 是 | 同通道内严格递增计数，从 0 开始 | 非负整数；同通道内缺号/重号/倒退 → 断链 | 缺号 → `INSUFFICIENT_EVIDENCE`；重号/倒退 → `FAIL` |

**附加约束**：

1. `aclIsolated` **不能只信布尔**：判定器必须能读到该文件的 ACL 快照（`owner` + ACE 列表，作为 `evidenceProvenance` 的同级字段 `aclSnapshot`），并机械判定"`subjectSid` 不在任何 `Allow` ACE 中、且不在 `Owner` 中"。
2. `writerSid` 与 `readerSid` 允许相同（同一审查账户读自己写的证据），但 `writerSid != subjectSid` 是硬要求（否则等于主体自证）。
3. 8 个字段任一缺失 → 该文件的全部下游 finding 降级为 `INSUFFICIENT_EVIDENCE`（不得默认通过）。

### 6.2 `l3_evidence_independence` 判为 PASS 的必要条件

全部条件同时成立才可 PASS；任一"不满足"按表中语义降级。

| # | 条件 | 不满足时的判定 |
|---|---|---|
| C1 | 至少 3 个 L-3 相关证据文件的 `channel ∈ {independent_observer_process, watchdog_protected_append_only}` | `INSUFFICIENT_EVIDENCE` |
| C2 | 每个此类文件的 `aclIsolated` 为 `bool true` 且 `aclSnapshot` 机械校验通过（`subjectSid` 无写权限、非 owner） | `INSUFFICIENT_EVIDENCE`（校验不过）；`FAIL`（ACL 快照与实测不符） |
| C3 | `writerSid != subjectSid` 且 `readerSid != subjectSid`，三者均为合法 SID | `FAIL` |
| C4 | 所有证据的 `nonce` 与 driver 承诺值一致 | `FAIL` |
| C5 | 每个通道的 `sequence` 连续、无重号/倒退，且首条 `prevHash == anchorHash` | 缺号→`INSUFFICIENT_EVIDENCE`；断链→`FAIL` |
| C6 | 观测覆盖运行期：≥3 个采样点，`monotonicMs` 严格递增，且首末采样跨越"worker 已入 Job"到"terminate 之前" | `INSUFFICIENT_EVIDENCE`（现实现的 3 个采样只覆盖 terminate 前约 240ms，**不满足本条件**） |
| C7 | 无 L3 反向覆盖异常（§6.3 判据为 `FAIL` 级时直接 PASS 不成立） | 见 §6.3 |
| C8 | 判定器使用的全部"期望值"（`jobName`、`nonce`、`runId`、`startedUtc`）均来自 driver 承诺通道，**不**来自 `run.state.json` / `main-verdict.json` 等主体可写文件 | `INSUFFICIENT_EVIDENCE` |

**额外硬规则**：

- 不得以 `normalClose=true`、`injections.noJobControl=true`、`injections.unreadableList=true` 等**主体自报标志**关闭 L-3 检查（R50/R51 已两次踩到"翻一个 flag 绕过整组检查"的坑）。
- 判定器**不得**读取 `verify-*.json` 来决定 L-3 结论（避免"上一级判定器被污染后向下传染"）；`recheck` 现用 `verify-*.json` 仅做结论比较（`r49-watchdog-recheck.ps1:657`），该用法可保留，但不得升级为判据输入。

### 6.3 external 中的反向覆盖异常判据

**背景**：现有 E8 只做单向覆盖（`jobPidsBefore ⊆ external.members`，`verify:583-589`），因此"内部成员集被裁小"无法被发现（R51 A06 的直接成因）。必须补上反方向。

**定义**：

```
W  = 运行窗口 = [jobCreatedUtc, killUtc]           // kill 路径用 killUtc；normal-close 用 finishedUtc
D  = external.before.members 中，ppid 链可回溯到 rootPids（Main）的成员集合（后代闭包）
E  = 排除集 = {mainPid, watchdogPid, observerPid} ∪ externalParentPids
K  = 内部宣称的成员集 = jobPidsBefore ∪ strictListBefore.pids
```

**判据**：

| 编号 | 条件 | 判定 |
|---|---|---|
| R1 | `D ∩ E ≠ ∅`（排除集与后代闭包重叠） | `FAIL`（沿用 `boundaryOverlapsMember` 语义；`|E| ≤ 4`） |
| R2 | `∃ m ∈ D`：`m ∉ K`，且 `m.startUtc ∈ W`，且 `m ∉ E` | **`FAIL`（L3_ANOMALY）** |
| R3 | `∃ m ∈ D`：`m ∉ K`，`m ∉ E`，但 `m.startUtc` 缺失/不可解析 | `INSUFFICIENT_EVIDENCE`（**不得**视为通过） |
| R4 | `m ∈ E` 且 `m` 是 watchdog/observer：其 `pid + startUtc` 必须与独立记录一致（`watchdogTriple`、observer 自身 triple），且其"不在 Job 内"有独立依据（`IsProcessInJob=false` 或该时刻 strict 列表不含它） | 不一致 → `FAIL`；依据缺失 → `INSUFFICIENT_EVIDENCE` |
| R5 | `|D| > |K|` 且差额无法由 R4 类解释 | `FAIL`（这就是 A06 的形状） |
| R6 | 同一 pid 在 `K` 与 `D` 中的 `startUtc` 差 > 2s | `FAIL`（沿用 `identityCrossMismatch` 语义，`verify:645`） |

**为什么 R2 判 `FAIL` 而不是 `INSUFFICIENT_EVIDENCE`**：`D` 是"Main 的后代且在该时间窗内存在"，`K` 是"Job 宣称的成员"。一个进程既然后代关系成立、又在窗口内活着、又不在 Job 里，只有两种解释——要么它从未被加入 Job（那是 Launcher 的设计问题，应显式登记），要么它被从记录里抹掉了（伪造）。两者都必须阻断 PASS。若要放行"从未加入 Job 的后代"，必须在运行前**显式登记**（`declaredNonMembers[]`，带理由码），而不是事后靠排除集兜底。

**与现有字段的衔接**：`external-lineage-before-kill.json` 现有字段已足够支撑 R1–R6（`members[].pid/ppid/startUtc`、`externalParentPids`、`rootPids`、`jobPidsAfterScan`），**不需要改现有数据结构**；需要新增的是判定逻辑与 `declaredNonMembers`（可选）。

### 6.4 判定器实现约束（继承 R46/R48/R51 教训）

| # | 约束 | 理由 |
|---|---|---|
| 1 | 布尔字段必须 `-is [bool]` 且为 `true`；`$null`/`"true"`/`1` 一律判 `INSUFFICIENT_EVIDENCE` | PowerShell 中 `"true" -eq $true` 为真 |
| 2 | 集合字段必须区分 MISSING / NULL / WRONG_TYPE / EMPTY / NONEMPTY 五态；`$null ≠ @()` | R48 定稿 |
| 3 | 取字段必须 `return ,$p.Value`，否则单元素数组被展开成标量 | R48 定稿 |
| 4 | 断言汇总用统一的 `Get-AssertionSummary`，不得用 `-not @(...)` | 单项失败会被漏判 |
| 5 | 缺失证据 → `INSUFFICIENT_EVIDENCE`，**永远不**默认通过 | R51 L-5 修复项 |
| 6 | 证据目录缺失/不可读 → `INSUFFICIENT_EVIDENCE`，不是 `NOT_VERIFIED` | 语义区分：前者是"没有"，后者是"看不到" |

---

## 7. 结论

### 7.1 本轮可以关闭的部分

| 项 | 内容 | 关闭方式 |
|---|---|---|
| L-3a 结构化一致性 | 双向覆盖（`K ⊆ D` 且 `D \ E ⊆ K`）、跨侧 `startUtc` 比对（±2s）、`sequence`/`nonce` 字段存在性与类型 | R52 判定器实现 §6.1/§6.3 后可判 PASS/FAIL |
| L-3b 异常检出 | 成员集被裁小、`startUtc` 被统一伪造成同一值、内外 `startUtc` 不一致、排除集与成员重叠、血缘环/自父 | 同上；预期对 N31/A06/A09 类手法给出 `FAIL` 而非 `PASS` |
| L-3c 失败语义 | "读失败不得当 0"、"缺失不得当通过"、"注入标志不得关闭检查" | 现有实现已满足（§2.1），需在 R52 判定器里保持 |

**注意**：L-3a/L-3b 关闭的是"**不彻底的伪造**"。它们**不能**关闭"彻底同步伪造"——那需要 §3 的方案 A/B。

### 7.2 本轮不可关闭的部分

| 项 | 原因 | 阻塞前置 |
|---|---|---|
| L-3d 防伪造 | 主体对所有证据位置有写权限（`Authenticated Users = Modify`，owner=主体） | P1 账户池 / P3 受保护目录 / P7 承诺值通道 |
| L-3e 运行期独立观测 | 现有 3 个 accounting 采样只覆盖 terminate 前约 240ms，且由主体同账户进程采集 | P1 + P2 + P6 |
| L-3f 成员身份的独立验证 | 跨账户读不到 worker 的 `startUtc`（进程 DACL），pid 复用防护退化 | P5 实测 + 设计调整（见 §3.1 F3） |

**因此 RUNTIME-52 的 L-3 终判仍是 `INSUFFICIENT_EVIDENCE`**，`T-JOB-03` 的"可被证明"命题仍然不成立（"未篡改的实际运行中 5 个成员已回收"这一限定命题维持 R51 结论）。

### 7.3 下一轮需要负责人批准的具体操作（本轮**未执行**任何一项）

| # | 操作 | 影响面 | 可逆性 | 需谁执行 |
|---|---|---|---|---|
| 1 | 批准 **A1**：创建 `DSH-ISOLATED`/`DSH-WORKERS` 组与常驻账户池（`dsh-worker-1/2`、`dsh-reviewer`） | 本地账户数据库 + `C:\Users\dsh-*` profile | 账户可删但 profile 需重启后清（已知） | 负责人批准 → 管理员执行 |
| 2 | 批准 **A3**：原子创建 `F:\DSH\DSH-DATA` 及六子目录（`PROTECTED_DACL`），并新增 `evidence` 子目录，主体账户无 ACE | 新建目录 + DACL；不动现有 ACL | 可回滚（删目录 + 恢复 ACL 快照） | 负责人 → 管理员 |
| 3 | 批准**一次** Job DACL 实验：`CreateJobObjectW` 显式 `SECURITY_ATTRIBUTES` 给 `dsh-reviewer` SID `JOB_OBJECT_QUERY`，验证同会话跨账户 `OpenJobObjectW` 成功、跨会话失败（区分 `win32=2`/`5`） | 仅实验进程，不留常驻对象 | 完全可逆 | 负责人 → 本人（A1 后） |
| 4 | 批准**一次** append-only 语义实验：`FILE_APPEND_DATA` + `SetFilePointer`；`CREATOR OWNER` 映射后新文件 owner 归属 | 测试目录 | 完全可逆 | 负责人 → 本人 |
| 5 | 批准 observer 进程以 `dsh-reviewer` 身份启动并长期持句柄（`CreateProcessWithLogonW`，A0 已验证可调用） | 新增一个进程 | 可终止 | 负责人 → 本人 |
| 6 | 批准把 `external-lineage-*.json` 与 `kill-proof.json` 的写入者从"同账户测试驱动"改为"独立 observer" | 改脚本（本轮禁止） | 代码可回滚 | 负责人批准后另行实施 |
| 7 | 批准 R52 判定器新增 `evidenceProvenance` + `l3_evidence_independence` + §6.3 反向覆盖 | 改判定器脚本（本轮禁止） | 代码可回滚 | 负责人批准后另行实施 |

**批准顺序**：1 → 2 → 3/4（可并行实验）→ 5 → 6/7。**第 1 项批准 ≠ L-3 可判 PASS**，必须等 3/4 实验通过且 6/7 落地。

### 7.4 本轮边界自证

| 项 | 值 |
|---|---|
| 是否修改脚本 | **否** |
| 是否修改 RUNTIME-51 文档 | **否** |
| 是否新建/修改除本文档外的文件 | **否** |
| 是否 `git push` | **否** |
| 是否创建账户/组 | **否** |
| 是否修改任何 ACL | **否** |
| 是否创建 `F:\DSH\DSH-DATA` | **否** |
| 是否运行攻击用例或真实进程 | **否** |

---

## 附录 A 本轮核对记录（可复核）

| 核对项 | 结果 | 方式 |
|---|---|---|
| 证据目录属主 | `DESKTOP-V42JQB9\wu'lei`（= 当前账户 = 主体账户） | 【实测-本轮】`Get-Acl` |
| 证据目录 ACE | `BUILTIN\Administrators=FullControl`、`NT AUTHORITY\SYSTEM=FullControl`、`NT AUTHORITY\Authenticated Users=Modify, Synchronize`、`BUILTIN\Users=ReadAndExecute, Synchronize`（均 `inherited=True`） | 【实测-本轮】`Get-Acl` |
| 当前会话管理员 | `False` | 【实测-本轮】`WindowsPrincipal.IsInRole` |
| 证据目录创建者 | Main（`wd-main.ps1:36`）、Watchdog 兜底（`wd-watchdog.ps1:47`） | 【代码】 |
| 5 类证据落盘方式 | 全部 `[IO.File]::WriteAllText`，仅 `run.state.json` 走 `.tmp`+`Move` | 【代码】 |
| 判定器输入文件集合 | verify 与 recheck 消费同一批 5 类文件 | 【代码】`verify:66-72/516-517/830`、`recheck:50-53/444-445/252` |
| Main 是否写 `ATTACHED` 阶段 | 否（只写 `CREATED`/`RUNNING`/`SHUTDOWN_REQUESTED`）→ Watchdog 的 assign 分支不可达 | 【代码】`wd-main.ps1:104/190/219` |
| 现有 accounting 采样窗口 | 3 次，间隔 ~120ms，全部在 `TerminateJobObject` 之前（约 240ms 窗口） | 【代码】`wd-watchdog.ps1:236-247` |
| 仓库内 WD-02 证据样例 | `jobIdentity.proven=true/openWin32=0/fingerprint 2595`、`jobPidsBefore` 5 个 pid、**无** `accounting*` 字段（R49 期格式，早于 R51-02） | 【实测-本轮】读取 `evidence/a0-r49/20261204T091114Z-WD-02-main-killed/run.state.watchdog-verdict.json` |

## 附录 B 未验证项（不得当作结论引用）

| # | 未验证 | 影响 | 建议验证方式 |
|---|---|---|---|
| V1 | R51 A06「5→3+全量同步改写 → verify 与 recheck 双 PASS」 | 若推翻，则 B 的结论需重新论证 | 在副本目录复跑两个判定器（需负责人允许写临时目录） |
| V2 | R51 的内核实测数据（空 Job `total=0`、3 worker `total=9/active=9`、`ERROR_MORE_DATA` 扩容 `assigned=9/returned=9`） | A 的结论依赖此历史记录 | 自建 Job 复跑一次 |
| V3 | 非创建者进程以 `JOB_OBJECT_ALL_ACCESS` 打开具名 Job 成功（目前仅由 watchdog 自证） | 方案 A 的可行性依赖它 | 用独立 observer 进程复现并保存原始 evidence |
| V4 | 跨账户同会话能否看到 `Local\` 命名空间的 Job | 决定方案 A 是否可行 | P5 实验 |
| V5 | `FILE_APPEND_DATA` 在 `SetFilePointer` 下是否强制 EOF 追加 | 决定方案 B 的 append-only 是否能单文件实现 | P4 实验 |
| V6 | `CREATOR OWNER` 映射后新文件 owner 是否不是 observer | 决定"owner 隐含 WRITE_DAC"是否被堵 | P4 实验 |
| V7 | Main 作为 Job owner 是否无需提权即可 `WRITE_DAC`（给 observer SID 授权） | 决定 P2 是否必须管理员 | P2 实验 |
| V8 | `N34`（`TotalProcesses` 全局一致夸大）在同轮内是否真的不可检出 | 影响 E7b 的声明边界（现已如实标注为已知限制） | 沿用 R51 结论，不重启 |

## 附录 C 与 R52 判定器字段对照

| 判定器字段 | 来源 | 语义 |
|---|---|---|
| `evidenceProvenance.channel` | 各证据文件顶层 | 通道类别，决定该证据能否参与 PASS |
| `evidenceProvenance.writerSid` / `readerSid` / `subjectSid` | 同上 | 三方 SID，用于 C3 |
| `evidenceProvenance.aclIsolated` | 同上 | 布尔，需 `aclSnapshot` 佐证 |
| `evidenceProvenance.collectedAtUtc` | 同上 | 与 `W` 窗口比较 |
| `evidenceProvenance.nonce` | 同上 | 与 driver 承诺比对 |
| `evidenceProvenance.sequence` | 同上 | 同通道连续性 |
| `findings.l3_evidence_independence` | 判定器产出 | C1–C8 的聚合结论 |
| `findings.l3_reverse_coverage` | 判定器产出 | §6.3 R1–R6 的聚合结论 |

**命名一致性要求**：8 个字段名必须逐字符与上表一致（`channel`, `writerSid`, `readerSid`, `subjectSid`, `aclIsolated`, `collectedAtUtc`, `nonce`, `sequence`），判定器不得使用别名，以免两侧实现漂移（R51 A18 已出现过"两侧判据不一致导致分叉"的事故）。
