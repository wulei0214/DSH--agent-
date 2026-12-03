# RUNTIME-25 跨账户启动链路技术验证报告

**任务编号**：`DSH-RUNTIME-002-R2`
**基线**：`main@273fade`（R3 复核基线；R1/R2 历史基线见各文档修订行）
**性质**：只读技术核查 + 非侵入性实测（**未创建账户、未改 ACL**）
**时间**：2026-12-03 23:56 – 00:20
**测试环境**：Windows 11 build 22631 / `DESKTOP-V42JQB9` / 当前用户 `wu'lei`（非提权）/ PowerShell 5.1

---

## 0. 结论摘要

| 问题 | 结论 | 等级 |
|---|---|---|
| Q1 `CreateProcessWithLogonW` 能否由非提权 Main 启动独立账户进程 | **已有强证据支持可行，但跨账户实测未做** | 证据充分（API 可用 + .NET 封装存在）/ 实测 UNVERIFIED |
| Q2 Main 能否用进程句柄观察/等待/终止 Worker | **可以**（同账户已实测；跨账户句柄语义相同） | VERIFIED（同账户） |
| Q3 进程树如何可靠回收 / 是否需要 Job Object | **需要 Job Object**；但 `KILL_ON_JOB_CLOSE` 在本机嵌套 Job 场景**实测未生效**，`TerminateJobObject` 有效 | 部分 VERIFIED |
| Q4 `STARTF_USESTDHANDLES` 能否支持 stdio 通信 | **可以**（当前执行器已用重定向管道，实测 20+ 次成功） | VERIFIED |
| Q5 若不能，替代机制 | 已有可用机制，无需替代 | — |
| Q6 崩溃/异常/超时/取消/部分完成如何回收 | 现有 `taskkill /T /F` + 观察窗口；Job 作为增强 | 部分 VERIFIED |
| Q7 如何避免 PID 复用误判 | **PID + 启动时间 + 属主三元组**，见 §6 | VERIFIED（已实现并实测） |

---

## 1. Q1：`CreateProcessWithLogonW` 可用性

### 1.1 已有证据

| 证据 | 结果 |
|---|---|
| `advapi32.dll` 导出 `CreateProcessWithLogonW` | **True** |
| .NET `System.Diagnostics.Process` 提供 `Start(fileName, userName, SecureString password, domain)` 重载 | **存在 2 个带凭据的重载** |
| 当前进程是否提权 | **False**（`IsInRole(Administrator)` = False） |
| 当前进程特权 | 仅 5 项，无 `SeTcbPrivilege` / `SeAssignPrimaryToken` / `SeIncreaseQuota` / `SeSecurityPrivilege` |

**技术说明**：`CreateProcessWithLogonW` 的设计意图就是「不需要 `SeTcbPrivilege` 或 `SeAssignPrimaryToken`」——它通过 `LogonUser` 建立新登录会话再创建进程，因此**普通用户即可调用**。这是它与 `CreateProcessAsUser`（需要 `SeAssignPrimaryToken`+`SeIncreaseQuota`）的关键区别。

### 1.2 尚未验证

| 项 | 原因 | 需要的受控测试 |
|---|---|---|
| 实际以 `dsh-worker-N` 身份创建进程成功 | **需要先创建账户** → 本轮禁止 | T-CROSS-01 |
| `LOGON_WITH_PROFILE` 下 profile 是否正确加载 | 同上 | T-CROSS-02 |
| 目标账户无「本地登录」权限时的行为 | 依赖账户策略（默认允许） | T-CROSS-03 |

**等级标注**：**API 可用性 VERIFIED；跨账户行为 UNVERIFIED**。
不得据此宣称「已能跨账户启动」。

### 1.3 备选路径

| 路径 | 是否需要管理员 | 评价 |
|---|---|---|
| `Process.Start(file,args,user,SecureString,domain)`（.NET 封装） | 否 | **首选**：无需 P/Invoke，句柄可直接用 |
| P/Invoke `CreateProcessWithLogonW` | 否 | 备选：可精细控制 `STARTUPINFO` / `LOGON_WITH_PROFILE` |
| `runas /savecred` | 否 | **不采用**：凭据存入本人凭据库，任何同用户进程可读 |
| 计划任务（`schtasks /RU`） | **是** | 备选但需管理员；`schtasks /query` 非提权已实测 `exit -1` |

---

## 2. Q2：进程句柄观察 / 等待 / 终止

### 2.1 已验证（同账户，机制等价）

当前执行器 v3 实测 20+ 次：

- 通过 `System.Diagnostics.Process` 拿到 `$proc` 对象 → `.HasExited` / `.WaitForExit()` / `.Id` / `.StartTime` / `.ExitCode` 全部可用；
- `taskkill /T /F /PID <pid>` 终止整棵树 → V3-TMO 实测：`tree_kill | reason=timeout pid=29412`，`residueAtKill` 为空、`residueAfterObs` 为空、`writeAfterKill=False`。

### 2.2 跨账户的差异（需注意）

| 项 | 说明 |
|---|---|
| 句柄权限 | `CreateProcessWithLogonW` 返回的进程句柄属于**调用者**，对返回句柄的 `WaitForSingleObject`/`TerminateProcess` **不受目标账户限制** |
| 读取目标进程详细信息 | `Get-CimInstance Win32_Process` 读 `CommandLine` **可能需要权限**；`GetOwner` 已实测可读（同账户场景） |
| `taskkill /T` | 以 **Main 的身份**执行，对跨账户子进程仍适用（Main 是进程创建者，句柄有效）；但若 Worker 再派生子进程且脱离 Job，`/T` 依赖父 PID 链，**可能遗漏** |

**结论**：观察/等待**可以**；终止**`taskkill /T` 在浅层树可用**，深层树需要 Job Object 兜底。

---

## 3. Q3：进程树回收与 Job Object

### 3.1 实测结果（无系统变更）

| 测试 | 结果 |
|---|---|
| `CreateJobObjectW` | 成功（handle 非零） |
| `AssignProcessToJobObject` | **True** |
| `SetInformationJobObject(KILL_ON_JOB_CLOSE)` | 返回 True（`lastErr=203` 是 `ERROR_ENVVAR_NOT_FOUND` 残留，非失败） |
| 关闭 Job 句柄后子进程 | **仍存活** → `KILL_ON_JOB_CLOSE` **未生效** |
| `TerminateJobObject` | **True**，被 assign 的进程**立即结束** |

### 3.2 关键发现：`KILL_ON_JOB_CLOSE` 在本机未生效

**实测**：

```text
SetInformationJobObject(KILL_ON_JOB_CLOSE)=True
Assign=True
closing job handle...
child_alive_after_job_close=True   (期望 False)
```

**原因（INFERRED，未证实）**：本机当前进程已处于某个 Job 中（`IsProcessInJob=True`，实测）。Windows 的嵌套 Job 语义下，`KILL_ON_JOB_CLOSE` 的触发与「是否有其他打开的 Job 句柄」相关；也可能与 Electron 宿主已有的 Job 嵌套有关。

**结论**：**不能依赖 `KILL_ON_JOB_CLOSE`**。可行的替代是：

| 方案 | 可靠性 | 说明 |
|---|---|---|
| `TerminateJobObject` | **实测有效** | 需保留 Job 句柄直到任务结束；显式调用 |
| `taskkill /T /F` | 已实测有效（当前执行器） | 依赖父 PID 链 |
| **两者并用** | 推荐 | 先 `TerminateJobObject`，再 `taskkill /T /F` 兜底 |

### 3.3 需要的受控测试

| 编号 | 内容 | 是否涉系统变更 |
|---|---|---|
| T-JOB-01 | 跨账户 Worker 放入 Job，`TerminateJobObject` 后验证整树退出 | 需要账户（本轮禁止） |
| T-JOB-02 | Worker 派生 3 层子进程，验证 Job 是否全部捕获 | 同上 |
| T-JOB-03 | Main 崩溃（`Stop-Process -Force` 自身）后，Job 句柄关闭是否回收 | 同上 |

---

## 4. Q4：`STARTF_USESTDHANDLES` 与 stdio 通信

### 4.1 已验证

当前执行器**不使用** `STARTF_USESTDHANDLES` 的显式标志，而是用 .NET 的 `RedirectStandardInput/Output/Error = true` —— 它内部会设置 `STARTF_USESTDHANDLES` 并创建匿名管道。

实测（20+ 次运行）：

- stdin：把 prompt 写入 `StandardInput` 再 `Close()` → headless 以 `-` 读 stdin，**正常工作**；
- stdout：`ReadToEndAsync()` 得到完整 `events.jsonl`（含 `final` 事件）；
- stderr：独立捕获，用于诊断（MCP 噪声）。
- 编码：必须显式设 `StandardOutputEncoding = UTF8`，否则中文截断导致 `final` 解析失败（已在 v2 修复，实测 `V2-CTRL2` `finalLen=536`）。

### 4.2 跨账户下的注意点

| 项 | 说明 |
|---|---|
| 管道句柄继承 | `CreateProcessWithLogonW` 支持句柄继承，但需句柄**可继承**且目标账户有访问权；.NET 封装会自动处理 |
| `LOGON_WITH_PROFILE` + `RedirectStandardInput` | **可能冲突**：加载 profile 会改变环境，但管道不受影响（预期可行，未验证） |
| .NET `Process.Start(...,user,password,domain)` | **不支持**重定向 + 凭据同时使用？→ **未验证**，这是关键风险点 |

**关键 UNVERIFIED**：`.NET Process.Start` 的带凭据重载是否支持 `RedirectStandardInput/Output/Error`。
**若不支持**，必须回退到 P/Invoke `CreateProcessWithLogonW` + 手工 `CreatePipe`。

| 编号 | 内容 | 涉及系统变更 |
|---|---|---|
| T-STDIO-01 | 验证 .NET 带凭据重载 + 重定向是否共存 | 需要账户 |
| T-STDIO-02 | 若不支持，验证 P/Invoke + CreatePipe 方案 | 需要账户 |

---

## 5. Q5/Q6：替代机制与异常回收

### 5.1 替代机制（若 stdio 不可用）

| 机制 | 安全性 | 评价 |
|---|---|---|
| 命名管道（`\\.\pipe\dsh-worker-N`） | 中 | 需 ACL 限制，复杂度高 |
| 临时文件（Worker 写自己目录，Main 读） | 中 | 需保证目录 ACL 正确；与「Worker 不得写 evidence」不冲突（写自己 worktree） |
| 标准输出捕获（若可用） | **最高** | 无落盘、无残留 |

**优先级**：stdio 捕获 > 临时文件 > 命名管道。

### 5.2 异常回收矩阵

| 场景 | 检测 | 回收手段 | 已验证 |
|---|---|---|---|
| 正常结束 | `HasExited` | 无 | ✅ |
| 超时 | 轮询 deadline | `taskkill /T /F` + 60s 观察 | ✅（V3-TMO） |
| Worker 异常退出（非 0） | `ExitCode != 0` | 无需回收（已退出） | ✅ |
| 部分完成（`final` 缺失） | `status=PROTOCOL_ERROR` | 标记 FAILED，不回收（已退出） | ✅（v3 台账修复） |
| Main 崩溃 | — | Job 句柄随进程关闭；`taskkill` 无法执行 | ⚠️ 依赖 Job，未验证 |
| Worker 卡死 | 无心跳 | 只能超时 | ⚠️ 未实现心跳 |
| PID 复用 | — | 三元组核验（见 §6） | ✅ |

---

## 6. Q7：PID 复用防御

### 6.1 实现（v3 已落地并实测）

```powershell
# 启动瞬间（进程存活时）采集
$launchIdentity = @{ pid; startUtc = $proc.StartTime.ToUniversalTime(); owner = GetOwner() }
# 结束时再核验；若进程已退出，则以启动瞬间的身份为准（死 PID 无法证明复用）
```

实测（V3-CTRL2）：

```text
status=COMPLETE attempt=1 pid=22708
identityMatch=True captured=True owner=DESKTOP-V42JQB9\wu'lei
```

产出文件：`pid-identity-at-launch.json`（启动时）+ `pid-identity.json`（结束时）。

### 6.2 三元组判据

| 项 | 判据 |
|---|---|
| PID | 相同 |
| 启动时间 | 偏差 < 1000 ms（容忍时钟粒度） |
| 属主 | `Domain\User` 相同（跨账户后应为槽位账户，不是 `wu'lei`） |

任一项不匹配 → `pidReuseDetected=True`，证据作废。

---

## 7. 逐项等级表（按任务书要求）

| # | 问题 | 已有证据 | 尚未验证 | 需要的受控测试 | 涉及系统变更 | 需负责人批准 |
|---|---|---|---|---|---|---|
| 1 | `CreateProcessWithLogonW` 非提权可用 | API 导出 + .NET 重载 + 无特权 | 跨账户实际启动 | T-CROSS-01 | 需建账户 | **是** |
| 2 | 句柄观察/等待/终止 | 同账户 20+ 次实测 | 跨账户终止深层树 | T-CROSS-04 | 需建账户 | **是** |
| 3 | 进程树回收 / Job | Job assign + Terminate 有效；`KILL_ON_JOB_CLOSE` 失效 | 跨账户整树 | T-JOB-01/02/03 | 需建账户 | **是** |
| 4 | stdio 重定向 | 同账户实测完整可用 | 与「带凭据启动」共存 | T-STDIO-01 | 需建账户 | **是** |
| 5 | 替代机制 | 设计完成（临时文件/命名管道） | 未实现 | T-STDIO-02 | 否 | 否 |
| 6 | 异常/超时/取消回收 | 超时已实测；`PROTOCOL_ERROR` 已修 | Main 崩溃场景 | T-JOB-03 | 需建账户 | **是** |
| 7 | PID 复用防御 | **已实现并实测** | — | — | 否 | 否 |

---

## 8. 证据索引

| 证据 | 位置 |
|---|---|
| Job Object 实测日志 | 本报告 §3（命令与输出逐字保留） |
| 超时回收实测 | `runtime-001/evidence/runs/V3-TMO/attempt-1/`（`lifecycle-events.jsonl` 含 `tree_kill`） |
| PID 身份证据 | `runtime-001/evidence/runs/V3-CTRL2/attempt-1/pid-identity-at-launch.json` |
| stdio 实测 | 全部 `evidence/runs/*/events.jsonl` |
| `--expose-internals` 必要性 | 见 RUNTIME-27 §5 |

---

## 9. 结论

**跨账户启动链路「机制上可行」，但「实测未完成」**。关键未验证点是：

1. .NET 带凭据重载与 stdio 重定向能否共存（**最高风险**）；
2. `KILL_ON_JOB_CLOSE` 已实测失效，必须改用 `TerminateJobObject`；
3. 跨账户终止深层子进程树未验证。

以上均需在账户创建获批后才能实测，**本轮不构成 ENVIRONMENT VERIFIED**。
