# RUNTIME-46 A0 结项证据一致性修复报告

**任务编号**：`DSH-RUNTIME-46`
**基线**：`main@876f3f6`
**执行时间**：2026-12-04 13:05–13:12（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（非提权，Medium IL）
**性质**：代码判据修复 + 历史证据重判 + 报告修订。**未执行 A0 正常模式**、未创建账户/组、未改 ACL、未建 `DATA_ROOT`。

---

## 0. 一句话结论

> **此前 RUNTIME-45 的「A0 结项」结论不成立。按新判据重判，三轮历史证据中
> `T-CROSS-01`、`T-STDIO-01/02`、`T-JOB-02` 全部不满足 PASS 条件，
> A0 结项必须撤回，改为「待按 v10 重跑」。**

这是本轮最重要的产出：不是修补措辞，而是**撤回了我自己先前给出的结论**。

---

## 1. R46-01：T-CROSS-01 退出状态判定

### 1.1 原实现的问题

```powershell
$waitRc = [A0]::WaitForSingleObject($r.hProcess, 60000)
$code = 0
$null = [A0]::GetExitCodeProcess($r.hProcess, [ref]$code)
Add-Result 'T-CROSS-01' 'PASS' @{ ... }
```

- **无条件写 `'PASS'`**，与 `$waitRc` / `$code` 无关；
- 第一轮直接把 `exitCode=259` 记成退出码；
- 第二、三轮补了 `waitResult/exitObserved`，但**仍然是 `PASS`**。

实测三轮值：

| 轮次 | waitResult | rawExitCode | exitObserved | 原状态 |
|---|---|---|---|---|
| `20261204T043633Z` | 未记录 | **259** | 未记录 | PASS |
| `20261204T044120Z` | **258** | **259** | **false** | PASS |
| `20261204T045503Z` | **258** | **259** | **false** | PASS |

`258` = `WAIT_TIMEOUT`，`259` = `STILL_ACTIVE`。**没有任何一轮真正观测到进程正常退出。**

### 1.2 原因分析

`echo A0CROSS & set USERPROFILE` 本身毫秒级退出，但它是**该账户的第一次登录**——`LOGON_WITH_PROFILE` 需要创建 profile，耗时可能达数十秒。旧实现只给 60 s，且没有考虑首次登录成本。

### 1.3 新判据（v10）

| 条件 | 实现 |
|---|---|
| 启动成功 | `$r.launched` |
| owner = `dsh-probe` | 启动后**存活期**采集 |
| `WaitForSingleObject` 返回 `WAIT_OBJECT_0` | `$waitRc -eq 0` |
| `GetExitCodeProcess` 调用成功 | `$exitCallOk` |
| 退出码为 0 | `$code -eq 0` |

判定：

```powershell
$crossStatus = if ($exitObserved -and $code -eq 0 -and $ownerOk) { 'PASS' }
               elseif (-not $exitObserved) { 'NOT VERIFIED' }
               else { 'FAIL' }
```

- 超时 → `NOT VERIFIED`（并主动 `TerminateProcess` 收尾）
- 退出码不可读或非 0 → `NOT VERIFIED` / `FAIL`
- **`259` 永不作为退出码接受**
- 等待预算提升到 **180 s**（覆盖首次 profile 创建）

---

## 2. R46-02：T-STDIO-01/02 身份证据

### 2.1 原实现的问题

三轮证据的 `owner` **全是 `null`**，`ownerIsProbe` **全是 `false`**，但状态仍是 `PASS`。

| 轮次 | T-STDIO-01 owner | T-STDIO-02 owner | markerSeen | 原状态 |
|---|---|---|---|---|
| `20261204T043633Z` | **null** | **null** | true | PASS |
| `20261204T044120Z` | **null** | **null** | true | PASS |
| `20261204T045503Z` | **null** | **null** | true | PASS |

### 2.2 原因分析

探针命令是 `echo DOTNETSTDIO` / `echo PIPESTDIO`——**毫秒级退出**。`Get-OwnerOf` 走 `Get-CimInstance Win32_Process`，一次查询耗时数十毫秒，`PID` 早已消失 → 返回 `null`。

> **`owner=null` 不等于属主错误，但它也绝不是「跨账户成功」的证据。**
> 在 `owner=null` 的情况下把 `markerSeen=true` 判为 PASS，等于用「标记被捕获」冒充「跨账户 stdio 可用」。

### 2.3 新判据与实现

| 条件 | 实现 |
|---|---|
| 标记被捕获 | `$out01 -match 'DOTNETSTDIO'` / `$text -match 'PIPESTDIO'` |
| owner = `dsh-probe`（**存活期采集**） | 启动后立即 `Get-OwnerOf` |
| 正常退出 | `WaitForExit` / `WaitForSingleObject` 返回 0 |
| 退出码为 0 | `ExitCode` / `GetExitCodeProcess` |

**关键改动**：探针命令改为**存活数秒**，让属主可观测：

```text
/c "echo DOTNETSTDIO & ping -n 5 127.0.0.1 > nul"
/c "echo PIPESTDIO   & ping -n 5 127.0.0.1 > nul"
```

标记仍输出到 stdout，`ping > nul` 保证零文件写入，进程存活约 4 s，退出码仍为 0。

判定：

```powershell
$st01 = if ($exited01 -and $code01 -eq 0 -and $marker01 -and $ownOk01) { 'PASS' }
        elseif (-not $exited01) { 'NOT VERIFIED' }
        else { 'FAIL' }
```

**owner 为空或不匹配 → 绝不 PASS。**

---

## 3. R46-03：T-JOB-02 进程树回收

### 3.1 原实现的问题

```powershell
Start-Sleep -Seconds 3
$before = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | 属主过滤)
...
Start-Sleep -Seconds 3
$after  = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | 属主过滤)
Add-Result 'T-JOB-02' $(if ($term2 -and $after.Count -eq 0) { 'PASS' } ...)
```

三重缺陷：

| 缺陷 | 说明 |
|---|---|
| **只数 `cmd.exe`** | 漏掉 `PING.EXE`、`conhost.exe` 及其它后代 |
| **固定 3 秒等待** | 不是证据，只是猜测 |
| **未校验 `ResumeThread`** | 恢复失败也照样往下走 |

三轮证据：`probeCmdBefore` 分别为 2 / 1 / 1，`probeCmdAfter` 均为 0——**这只证明 cmd.exe 数量归零，不证明整树回收**。

### 3.2 新判据（v10）

新增 P/Invoke 与调用：

```csharp
[StructLayout(LayoutKind.Sequential)]
public struct JOBOBJECT_BASIC_PROCESS_ID_LIST {
  public uint NumberOfAssignedProcesses;
  public uint NumberOfProcessIdsInList;
  public IntPtr ProcessIdList;
}

[DllImport("kernel32.dll", SetLastError=true)]
public static extern bool QueryInformationJobObject(
  IntPtr job, int infoClass, IntPtr info, int infoLength, out int returnLength);
```

```powershell
function Get-JobPidList -Job $job   # 返回 @{ ok; pids; error }
```

PASS 条件（**全部**满足）：

| 条件 | 字段 |
|---|---|
| `AssignProcessToJobObject` 成功 | `assignOk` |
| `ResumeThread` 返回有效值（非 `0xFFFFFFFF`） | `resumePrevSuspendCount` / `resumeOk` |
| `TerminateJobObject` 成功 | `terminateJobOk` |
| 终止前 Job PID 列表非空 | `jobPidsBefore` / `jobPidsBeforeCount` |
| 终止后 Job PID 列表为空 | `jobPidsAfter` / `jobPidsAfterCount` |
| 终止前捕获的每个 PID 均已消失 | `pidsStillAliveAfterKill` 为空 |
| owner = `dsh-probe` | `ownerIsProbe` |

**轮询替代固定 sleep**：

```powershell
$deadline = (Get-Date).AddSeconds(20)
while ($listBefore.ok -and @($listBefore.pids).Count -lt 3 -and (Get-Date) -lt $deadline) {
  Start-Sleep -Milliseconds 200
  $listBefore = Get-JobPidList -Job $job2
}
```

**`QueryInformationJobObject` 失败 → `NOT VERIFIED`，绝不 PASS。**

---

## 4. R46-04：删除清理绕过开关

`-KeepAccount` 已彻底移除：

| 原位置 | 处理 |
|---|---|
| `.PARAMETER KeepAccount` 文档块 | 删除 |
| `[switch]$KeepAccount` 参数 | 删除 |
| `} elseif ($KeepAccount) { Add-Result 'A0-CLEANUP' 'SKIPPED' ... }` | 删除 |

现在 `finally` 只有一条路径：

```powershell
} finally {
  # TASK-03 / R46-04: guaranteed cleanup once the account exists. There is no
  # bypass switch - any run that created the probe account must clean it up.
  if ($accountCreated) {
    $stFinal = Invoke-ProbeCleanup -ReportResult -Elevated:$isAdmin
    ...
  }
}
```

静态断言：`KeepAccount` 在脚本中出现次数 = **0**。

---

## 5. R46-05：历史证据重判（未修改任何原始证据）

工具：`impl/r46-verify.ps1`（13,599 B / `758CEF0A…6798`）
输出：`evidence/a0-r46/r46-verify-20261204T051139Z.{json,md}`

**该脚本只读取 `results.jsonl` 中已记录的值并按新判据重判，不写回、不修改任何历史证据。**

### 5.1 重判表

| 测试 | `043633Z` 记录→重判 | `044120Z` 记录→重判 | `045503Z` 记录→重判 |
|---|---|---|---|
| `A0-SETUP` | PASS → PASS | PASS → PASS | PASS → PASS |
| `T-CROSS-01` | PASS → **INSUFFICIENT_EVIDENCE** | PASS → **NOT_VERIFIED** | PASS → **NOT_VERIFIED** |
| `T-CROSS-02` | PASS → PASS | PASS → PASS | PASS → PASS |
| `T-CROSS-04` | PASS → PASS | PASS → PASS | PASS → PASS |
| `T-STDIO-01` | PASS → **INSUFFICIENT_EVIDENCE** | PASS → **INSUFFICIENT_EVIDENCE** | PASS → **INSUFFICIENT_EVIDENCE** |
| `T-STDIO-02` | PASS → **INSUFFICIENT_EVIDENCE** | PASS → **INSUFFICIENT_EVIDENCE** | PASS → **INSUFFICIENT_EVIDENCE** |
| `T-JOB-01` | PASS → **INSUFFICIENT_EVIDENCE** | PASS → PASS | PASS → PASS |
| `T-JOB-02` | PASS → **INSUFFICIENT_EVIDENCE** | PASS → **INSUFFICIENT_EVIDENCE** | PASS → **INSUFFICIENT_EVIDENCE** |
| `T-REC-01` | PASS → PASS | PASS → PASS | PASS → PASS |
| `A0-CLEANUP` | FAIL → FAIL | FAIL → FAIL | FAIL → FAIL |

补充：`20261203T174143Z` 的 `A0-CLEANUP` 原记录 **PASS**，重判为 **FAIL**
（`accountDeleted=true` 但 `profileDirExisted=true`/`profileRemoved=false`）——
**这条旧 PASS 本身是错的**，已在新表中纠正。

### 5.2 逐条理由（机器生成）

| 测试 | 理由 |
|---|---|
| `T-CROSS-01`（043633Z） | 未记录 `waitResult`：退出状态从未被观测 |
| `T-CROSS-01`（044120Z/045503Z） | `WAIT_TIMEOUT` / 退出码未观测；`259` 是 `STILL_ACTIVE` 不是退出码 |
| `T-STDIO-01/02` | `owner` 为 `null`：只捕获标记不能证明跨账户 stdio |
| `T-JOB-01`（043633Z） | `owner` 未采到 `dsh-probe` |
| `T-JOB-02` | 无 Job PID 列表：树覆盖仅用镜像名计数，无法证明全部后代已回收 |
| `A0-CLEANUP`（174143Z） | profile 目录未被移除 |

### 5.3 结论口径

| 结论 | 状态 |
|---|---|
| **A0 结项** | **撤回**（RUNTIME-45 的「通过」不成立） |
| 跨账户机制「已证明」 | **不成立**：`T-CROSS-01` / `T-STDIO` / `T-JOB-02` 均无合格证据 |
| 仍成立的部分 | `T-CROSS-02`（属主身份）、`T-CROSS-04`（句柄终止）、`T-JOB-01`（044120Z/045503Z）、`T-REC-01` |
| `T-JOB-03`（Main 崩溃回收） | **BLOCKED**，本轮未涉及、未解决 |
| OS 级隔离 | **未验证**（A0 探针无任何隔离授权） |
| A1 | **未批准** |

---

## 6. 交付物清单

| # | 交付物 | 位置 |
|---|---|---|
| 1 | 修订后的 A0 脚本 v10 | `runtime-001/impl/a0-probe-run.ps1`（**49,918 B / `77A004AD…6B54`**） |
| 2 | 自动化验证脚本 + 报告 | `runtime-001/impl/r46-verify.ps1`（13,599 B / `758CEF0A…6798`）<br>`runtime-001/evidence/a0-r46/` |
| 3 | 三轮历史证据重判表 | 本文 §5 + `evidence/a0-r46/r46-verify-*.md` |
| 4 | RUNTIME-45 修订版 | `RUNTIME-45_A0正式结项报告.md`（已加撤回声明，改名为「结项条件评估」口径） |
| 5 | RUNTIME-38 同步修订 | `RUNTIME-38_A1审批材料.md` §7 状态与前置条件 |
| 6 | 本报告 | `RUNTIME-46_证据一致性修复报告.md` |

---

## 7. 自动化验证结果

`r46-verify.ps1` 的 PART B（脚本判据静态断言）**14 项全部 PASS**：

| 断言 | 结果 |
|---|---|
| `no_keepaccount_bypass` | PASS |
| `finally_cleanup_unconditional` | PASS |
| `cross01_requires_wait_object_0` | PASS |
| `cross01_rejects_259` | PASS |
| `cross01_requires_zero_exit` | PASS |
| `stdio_requires_owner` | PASS |
| `stdio_requires_normal_exit_and_zero` | PASS |
| `stdio02_requires_owner_and_exit` | PASS |
| `job02_uses_queryinformationjobobject` | PASS |
| `job02_no_image_name_count` | PASS |
| `job02_no_fixed_sleep_as_proof` | PASS |
| `job02_unreadable_list_is_not_verified` | PASS |
| `job02_checks_still_alive_pids` | PASS |
| `resume_thread_result_validated` | PASS |

其它门禁：

| 检查 | 结果 |
|---|---|
| Parser（`a0-probe-run.ps1`） | **PARSE OK** |
| P/Invoke 编译（含新结构体与 `QueryInformationJobObject`） | **ADD_TYPE=OK** |
| 非提权正常路径 | `A0_ABORT=NOT_ELEVATED`，exit 3，无副作用 |
| `-CleanupOnly` 路径 | 正常输出结构化 `why` 行，exit 5（非提权应然） |
| 契约验证三件套 | `CLEANUP-UNIT-IDEMPOTENT` / `CLEANUP-SCOPE-ONLY-PROBE` / `CONTROLFLOW-GUARANTEED-CLEANUP` 均 **PASS** |

---

## 8. 未验证项（必须保留，不得宣称）

| 项 | 状态 | 说明 |
|---|---|---|
| `T-CROSS-01` 跨账户正常退出 + 退出码 0 | **UNVERIFIED** | 需 v10 重跑 |
| `T-STDIO-01` 跨账户 + 属主 + 退出码 0 | **UNVERIFIED** | 需 v10 重跑 |
| `T-STDIO-02` 跨账户 + 属主 + 退出码 0 | **UNVERIFIED** | 需 v10 重跑 |
| `T-JOB-02` 全树回收（Job PID 列表） | **UNVERIFIED** | 需 v10 重跑 |
| `T-JOB-03` Main 崩溃回收 | **BLOCKED** | `KILL_ON_JOB_CLOSE` 不可靠，需独立看门狗 |
| `A0-CLEANUP` 同run内清理 | **FAIL/DEFERRED** | `UsrClass.dat` 锁定，需跨越重启 |
| OS 级隔离 | **未验证** | 探针无隔离授权 |
| A1 | **未批准** | 需负责人签署 |

---

## 9. 边界自证

| 项 | 值 |
|---|---|
| 是否创建账户/组 | **否**（`dsh*` 账户 0、`DSH*` 组 0） |
| 是否修改 ACL | **否**（`F:\DSH` / `F:\` / `Harness` Deny 均 0） |
| 是否创建 `DATA_ROOT` | **否**（`F:\DSH\DSH-DATA` 不存在） |
| 是否执行 A0 正常模式 | **否** |
| 是否修改历史原始证据 | **否**（`r46-verify.ps1` 只读） |
| 是否读取现有 `F:\DSH` 项目/治理材料 | 否（仅本任务授权的脚本、RUNTIME-38/45、A0 探针证据） |
| 是否重开 A1 账户池/组模型/权限矩阵设计 | **否** |

---

## 10. 停止点

代码修复、历史证据重判、自动化验证、报告修订、提交推送完成后**立即停止**。

**未**自动执行 A0 正常模式，**未**创建 A1 账户/组，**未**修改 ACL，**未**创建 `DATA_ROOT`。

A0 结项与 A1 批准，由负责人根据本报告的最终证据单独决定。
