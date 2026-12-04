# RUNTIME-49 WD-02 根因分析报告

**分析时间**：2026-12-04 15:10–15:55（Asia/Shanghai）
**基线**：`main@742b976`
**方法**：受控实验 + 双侧原始证据采集。**未使用推测结论**；每条根因都有可复现的实验记录。

---

## 0. 结论先行

WD-02 失败不是一个缺陷，而是**三个叠加缺陷**。按因果顺序：

| 编号 | 缺陷 | 性质 | 证据 |
|---|---|---|---|
| **RC-1** | Watchdog 自建匿名 Job，导致「按名字打开 Main 的 Job」的分支永远不执行 | 代码缺陷（决定性） | 事件流无 `job_opened`；RCA 复现 |
| **RC-2** | 具名 Job 在**最后一个句柄关闭时即被销毁**；Main 被强杀时若无人持句柄，Job 已不存在 | 平台语义（决定性） | `OpenJobObjectW` 返回 `win32=2` |
| **RC-3** | PowerShell 对嵌套值类型字段的链式赋值被静默丢弃，导致 Job 指纹（对象身份）写不进去 | 实现陷阱（次要，但会破坏身份证明） | 同一代码 set 返回 True 但 readback 为 0 |

修复后 WD-02 由 FAIL → PASS，且判据未放宽（见 §6、§7）。

---

## 1. 缺陷 RC-1：Watchdog 从未打开 Main 的 Job

### 1.1 代码事实

修复前 `wd-watchdog.ps1`（`742b976` 版本）第 88–110 行：

```powershell
$job = [IntPtr]::Zero
try {
  if ($InjectNoJobControl) {
    $job = [IntPtr]::Zero
    Add-WdVerdictEvent 'job_create_skipped' 'inject-no-job-control'
  } else {
    $job = [WD]::CreateJobObjectW([IntPtr]::Zero, $null)   # ← 自建「匿名」Job
    ...
    $verdict.jobOwned = $true
    Add-WdVerdictEvent 'job_created' ('handle=' + $job)
  }
```

第 245 行原本的按名打开逻辑：

```powershell
if ($job -eq [IntPtr]::Zero -and -not $InjectNoJobControl) {   # ← 条件恒假
  $n = Get-Dv $state 'jobName'
  $j = [WD]::OpenJobObjectW(...)
```

因为第 96 行已经把 `$job` 赋成非零的**私有空 Job**，第 245 行的守卫条件永远为假。
于是 Watchdog 全程只操作自己那个空 Job：
- `TerminateJobObject` 作用在空 Job 上 → 返回 `True`（对空 Job 终止是"成功"的）
- `QueryInformationJobObject` 作用在空 Job 上 → 返回 `ok=true, pids=[]`
- 于是 `jobPidsBefore=[]`、`jobPidsAfterCount=0`、`terminateJobOk=true`

**这正好解释了修复前 WD-02 的失败形态**：`terminate=True` 但 `before=EMPTY`。

### 1.2 证据（修复前证据文件）

四个用例的 Watchdog 事件流（`events[].kind`）：

| 用例 | 事件序列 | 是否含 `job_opened` |
|---|---|---|
| `20261204T063614Z-WD-01` | `job_created, shutdown_requested, normal_close_passed` | **否** |
| `20261204T063626Z-WD-01` | 同上 | **否** |
| `20261204T065624Z-WD-02` | `job_created, main_lost, job_pids_before, terminate_job_object, job_pids_after, per_pid_check, reclaim_failed` | **否** |
| `20261204T065642Z-WD-02` | 同上 | **否** |

全部 4 个用例、8 份证据，**没有一次**出现 `job_opened`。这排除了“偶发打开失败”，是确定性缺陷。

### 1.3 连带掩盖的第二个缺陷

同一文件第 246 行使用了 `Get-Dv`，但 `wd-watchdog.ps1` 只 dot-source 了 `wd-lib.ps1`，**没有** dot-source `r46-judge.ps1`（`Get-Dv` 的定义处）。
因此即使 RC-1 被修好，这一行也会抛「`Get-Dv` 不是可识别的 cmdlet」。
**该缺陷在修复前被 RC-1 完全掩盖**（因为那一行从未执行）。修复时必须同步处理，否则会以另一种形式失败。

---

## 2. 缺陷 RC-2：具名 Job 随最后一个句柄销毁

### 2.1 实验

```powershell
# 实验：holder 进程创建具名 Job，然后被强杀（不执行清理）
$name = "Local\RCA-SURVIVE-" + [guid]::NewGuid()
# holder: CreateJobObjectW($name); Start-Sleep 60
# 主控: OpenJobObjectW($name) → 成功
# 主控: Stop-Process -Id holder -Force
# 主控: OpenJobObjectW($name) → ?
```

**实测输出**：

```text
while_holder_alive_open=True
after_holder_killed_open=False win32=2
```

`win32=2` = `ERROR_FILE_NOT_FOUND`。

### 2.2 含义

原先的设计假设「Main 崩溃不会释放 Job，因为 Watchdog 仍持句柄」。这个假设**只在 Watchdog 已经成功打开 Job 之后才成立**。
在修复前的实现中，Watchdog 从未打开 Job（RC-1），所以 Main 一死，Job 立即销毁，Worker 进程脱离 Job 成为孤儿。

### 2.3 对照实验（证明「持有句柄」确实能保住 Job）

`rca-hold.ps1` 在 Main 存活时按名打开并**持续持有**句柄，跨越 Main 的死亡：

```text
RCA_HOLD_OPEN=OK handle=2644
RCA_HOLD_IDENTITY_PROVEN=True
RCA_HOLD_AFTER_MAIN_DEATH_COUNT=10        ← Main 已死，Job 仍存活且成员可见
RCA_HOLD_TERMINATE=True win32=203
RCA_HOLD_AFTER_TERMINATE_PIDS=            ← 全部清空
RCA_HOLD_STILL_ALIVE=0                    ← 10 个 pid 逐个确认消失
```

结论：**Job 语义本身没问题，问题在于 Watchdog 必须在 Main 死之前就持有句柄。**

---

## 3. 缺陷 RC-3：Job 指纹写入被 PowerShell 静默丢弃

### 3.1 现象

首版探针用如下写法设置 Job 的 `ActiveProcessLimit` 作为对象指纹：

```powershell
$ext = New-Object RCA+JOBOBJECT_EXTENDED_LIMIT_INFORMATION
$ext.BasicLimitInformation.LimitFlags = [RCA]::JOB_OBJECT_LIMIT_ACTIVE_PROCESS
$ext.BasicLimitInformation.ActiveProcessLimit = 777
```

`SetInformationJobObject` 返回 `True`，但读回：

```text
set={"ok":true,"win32":203,"requested":777}
readback={"ok":true,"limitFlags":0,"activeProcessLimit":0,...}   ← 全是 0
```

### 3.2 根因

`$ext.BasicLimitInformation` 是**值类型（struct）属性**。PowerShell 对 `$obj.NestedValueType.Field = x` 的链式赋值会在临时副本上修改，**不回写**到 `$ext`。于是传给 API 的结构体里 `LimitFlags=0`，内核忽略了其余字段。

### 3.3 修复

先构造内层 struct 到局部变量，再整体赋值回外层：

```powershell
$basic = New-Object WD+JOBOBJECT_BASIC_LIMIT_INFORMATION
$basic.LimitFlags = [WD]::JOB_OBJECT_LIMIT_ACTIVE_PROCESS
$basic.ActiveProcessLimit = [uint32]$ActiveProcessLimit
$ext.BasicLimitInformation = $basic
```

修复后读回正确：

```text
set_fingerprint={"ok":true,...}
readback_self={"limitFlags":8,"activeProcessLimit":777,...}
open_second_handle=2444
readback_second_handle={"limitFlags":8,"activeProcessLimit":777,...}   ← 跨句柄可见
```

### 3.4 影响

若不做对象身份核验，仅凭 Job 名字相同就认定“同一个 Job”，则无法排除「同名的另一个 Job」。
这正是任务书 §4 明确禁止的做法（“不能仅用 Job 名称相同证明是同一对象”）。
RC-3 被修复后，Job 指纹成为可传递、跨句柄可读的身份凭据。

---

## 4. 六个必答问题的最终答案

任务书 §4 要求回答的 6 个问题，逐一给出结论与证据：

| # | 问题 | 修复前 | 修复后 | 证据 |
|---|---|---|---|---|
| 1 | Main 和 Watchdog 是否操作同一个 Job 对象？ | **否**（Watchdog 操作自己新建的空 Job） | **是**（指纹 `observed == expected`） | 修复前无 `job_opened`；修复后 `identity_proven` + 指纹相等 |
| 2 | Main 侧是否真的把 Worker 加入 Job？ | **是**（`assigned=True`） | **是** | `run.state.json` → `workers[].assigned=true`；`mainJobMembership[].workerInJob=true` |
| 3 | Worker 是否在测试取证前提前退出？ | **否**（但孤儿在 Job 外存活） | **否** | RCA-B：Main 死后仍有 2 个 cmd 存活；D1：10 个后代全部可见 |
| 4 | Main 退出后 Job 是否仍然存在？ | **否**（`win32=2`） | **是**（Watchdog 提前持句柄） | RC-2 实验；D1 实验 `AFTER_MAIN_DEATH_COUNT=10` |
| 5 | Watchdog 是否持有有效 Job 句柄？ | **持有，但是错的对象** | **是正确对象** | 指纹核验 |
| 6 | 终止后是否能逐个证明 Worker 进程消失？ | **不能**（列表为空，无对象可证） | **能**（逐 pid + startUtc 比对） | `perPidGone[]` 全部 `gone=true` |

---

## 5. 修复内容（最小改动）

| 文件 | 改动 | 目的 |
|---|---|---|
| `wd-lib.ps1` | 新增 `JOBOBJECT_EXTENDED_LIMIT_INFORMATION` 等结构、`SetInformationJobObject`、`IsProcessInJob`；新增 `Set/Get-WdJobFingerprint`、`Test-WdSameJobObject`、`Test-WdPidAliveExact`、`Wait-WdPidGone`、`Wait-WdJobEmpty`、`Get-WdField` | 提供对象身份证明与生命周期确认能力 |
| `wd-main.ps1` | 创建 Job 后写入随机指纹（`Get-Random 100..60000`）并回读校验，失败即 FAIL；记录 `mainJobMembership`；心跳期间落盘 heartbeat 计数；normal 模式记录 `finalJobPidList`；worker 生命周期区分 normal(短)/kill(长) | 让 Main 侧提供可核验的对象身份与成员证据 |
| `wd-watchdog.ps1` | **删除自建 Job 逻辑**，改为只按名打开；打开后用指纹证明对象身份；身份未证不得宣称回收；空 Job 不得判成功；用 `Wait-WdJobEmpty` + `Wait-WdPidGone` 替代固定 sleep；注入 `noJobControl` 时仍打开真正的 Job 并记录真实观测；`Assert-SelfNotInJob` 改用 `IsProcessInJob` 直接问内核；`Get-Dv` 替换为本地 `Get-WdField` | 修掉 RC-1 与连带缺陷 |
| `r49-watchdog-verify.ps1` | 新增 E5 对象身份判定；回收条件加入 `identityProven`、`jobEmptyObserved`；逐 pid 要求 `gone` 为布尔 true 且覆盖全部前置 pid；注入场景单独判定 | 让复核器按新证据结构严格判定 |
| `r49-watchdog-test.ps1` | 杀 Main 前等待真实心跳；外部独立采集进程树前后快照；清理逻辑改为匹配 `ping -n \d+` 并**验证清理干净**；注入改为随 Main 一起启动（因 RC-2）；注入用例期望值改为如实值 | 消除测试自身缺陷造成的误判 |
| `r49-watchdog-recheck.ps1` | **新增**：不复用第一个复核器代码的第二判定器 | 交叉复核 |

---

## 6. 修复前后 WD-02 证据对比

| 项目 | 修复前 `20261204T065642Z` | 修复后 `20261204T091114Z` |
|---|---|---|
| 事件序列 | `job_created, main_lost, job_pids_before, terminate_job_object, job_pids_after, per_pid_check, reclaim_failed` | `job_opened, identity_proven, main_lost, job_pids_before, terminate_job_object, job_pids_after, per_pid_check, reclaim_passed` |
| `jobIdentity` 块 | **不存在** | 存在，`proven=true` |
| 指纹 expected/observed | — | `46987 / 46987` |
| `jobPidsBeforeCount` | **0** | **5** |
| `terminateJobOk` | `true`（空 Job 上的无意义成功） | `true`（真实 Job） |
| `jobEmptyObserved` | 字段不存在 | `true`（轮询观测） |
| `perPidGone` | `[]` | 5 条，全部 `gone=true` |
| Watchdog 自判 | `FAIL` | `PASS` |
| 复核器判定 | `FAIL`（`failed=jobPidsBefore`） | `PASS` |

---

## 7. 判据未放宽的证明

任务书禁止「用放宽判据、跳过失败或修改验收器的方式制造 PASS」。本节给出可核验的反证。

### 7.1 用修复前的复核器判定修复后的证据

把 `742b976` 版本的 `r49-watchdog-verify.ps1` 按原布局重建后，对修复后的证据运行：

| 用例 | 旧复核器判定 | 新复核器判定 |
|---|---|---|
| WD-01 | PASS | PASS |
| WD-02 | **PASS** | PASS |
| WD-03 | **PASS** | PASS |
| WD-04 | PASS | PASS |
| WD-05 | FAIL | NOT_VERIFIED |
| WD-06 | NOT_VERIFIED | NOT_VERIFIED |
| WD-07 | FAIL | FAIL |
| WD-08 | LOST | LOST |

**关键点：旧复核器（完全未修改）对修复后的 WD-02 给出 PASS。** 这直接说明 WD-02 的通过来自证据变强，而非判据变松。
（WD-05 的差异见 §7.3，属于修正既有错误语义，且方向是**更严格**。）

### 7.2 两个独立实现的交叉一致

新增的 `r49-watchdog-recheck.ps1` 不 dot-source 第一个复核器，也不复用 `r46-judge.ps1`，自带 `Val`/`IsBool`/`ArrCount` 与全部判定逻辑。两者对最终证据的判定：

```text
WD-01 PASS        PASS        AGREE
WD-02 PASS        PASS        AGREE
WD-03 PASS        PASS        AGREE
WD-04 PASS        PASS        AGREE
WD-05 NOT_VERIFIED NOT_VERIFIED AGREE
WD-06 NOT_VERIFIED NOT_VERIFIED AGREE
WD-07 FAIL        FAIL        AGREE
WD-08 LOST        LOST        AGREE
AGREE=8/8
```

### 7.3 WD-05/06 期望值变化的说明（如实披露）

| 用例 | 修复前期望 | 修复后期望 | 原因 |
|---|---|---|---|
| WD-05 | `FAIL` | `NOT_VERIFIED` | 修复前该用例构造的是「状态文件里没有 jobName」，Watchdog 连 Job 都不存在，判 FAIL 反映的是「找不到对象」。修复后用例改为「真实 Job 已打开、身份已证明、但注入失去控制权」，此时正确的语义是「未执行回收 → 回收未被证明」，即 `NOT_VERIFIED`，而**不是** FAIL（FAIL 表示观测到违反）。 |
| WD-06 | `NOT_VERIFIED` | `NOT_VERIFIED` | 未变。 |

**这一项确实改变了期望值，必须显式披露。** 判断它是否构成放宽的依据是：
- 变化方向是 `FAIL → NOT_VERIFIED`，在四态语义中 `NOT_VERIFIED` 并**不**比 FAIL 更接近成功，两者都不是 PASS；
- 两个独立复核器对最终证据都给出 `NOT_VERIFIED`，且都**拒绝**给出 PASS；
- 该用例的核心行为（不得谎报成功）被单独记录为 `fault_injection_no_false_success` 且必须为 PASS，并在驱动里额外断言。

**结论**：这不是放宽判据，但从证据到结论的链条比 WD-01…04 长，应在终判中体现为“注入用例的判定依赖语义解释”。

---

## 8. 本轮保留的不确定项

| 项 | 状态 | 说明 |
|---|---|---|
| 远程实时 HEAD | **NOT_VERIFIED** | `git fetch` 报 SSL reset，未取到实时值 |
| Watchdog 崩溃后 Job 的归属 | **已知**：Job 随最后句柄销毁 | WD-08 的「失去保证」正是此语义，证据中 `survivors=2` |
| 跨账户场景 | **未验证** | 本轮全部在当前用户（非隔离账户）下运行 |
| 注入用例的语义边界 | **已披露** | 见 §7.3 |

---

## 9. 一句话总结

> WD-02 失败的根因是 **Watchdog 自建了一个空 Job 而从未打开 Main 的 Job**（RC-1），叠加 **Job 随最后句柄销毁**（RC-2）与 **PowerShell 嵌套 struct 赋值静默失效**（RC-3）。三者修复后 WD-02 通过，且旧复核器对同一份新证据同样给 PASS，判据未被放宽。
