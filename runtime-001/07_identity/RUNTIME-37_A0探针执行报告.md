# RUNTIME-37 A0 探针执行报告

**任务编号**：`DSH-RUNTIME-002`
**阶段**：`A0`（负责人有条件批准）
**基线**：`main@1d203df`（提交 `9716c12`）
**执行时间**：2026-12-04 01:20–01:40（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（**非提权**，Medium IL，Administrators deny-only）
**结论**：**`A0 = BLOCKED`（受阻于「创建账户需要管理员权限」），已准备一键可执行脚本 + 机制预演全部通过**

---

## 0. 一句话结论

> **A0 无法在当前会话完成**：本会话是非提权进程，`New-LocalUser` 与 `net user /add` 两条路径都被 Windows 以「拒绝访问（Win32 5）」拒绝，`dsh-probe` **未能创建**。
>
> 但 A0 的**机制部分已用同账户预演全部验证通过**（5/5 PASS），并且**一键脚本已就绪**：负责人只需在**管理员 PowerShell** 中运行 `runtime-001\impl\a0-probe-run.ps1`，A0 的全部项目会自动执行、留证、并自动禁用+删除 `dsh-probe`。

---

## 1. A0 受阻证据（决定性）

### 1.1 当前进程不具备管理员权限

```text
user        = DESKTOP-V42JQB9\wu'lei
sid         = S-1-5-21-3048515642-2009128839-3012265325-1001
isAdmin     = False
integrity   = Mandatory Label\Medium Mandatory Level (S-1-16-8192)
Administrators 组 = deny only
```

特权清单（仅 5 项，全部为标准用户集）：

```text
SeShutdownPrivilege            Disabled
SeChangeNotifyPrivilege        Enabled
SeUndockPrivilege              Disabled
SeIncreaseWorkingSetPrivilege  Disabled
SeTimeZonePrivilege            Disabled
```

### 1.2 两条创建路径均被拒绝

| 路径 | 结果 |
|---|---|
| `New-LocalUser -Name 'dsh-probe' …` | `Microsoft.PowerShell.Commands.AccessDeniedException`：**拒绝访问。** |
| `net user dsh-probe <pw> /add` | `System error 5 has occurred.` / `Access is denied.`（exit=2） |

### 1.3 未产生任何副作用

```text
dsh-probe exists        = False
dsh* 账户数              = 0
DSH* 组数                = 0
残留 ping/cmd 进程       = 0
F:\DSH\DSH-DATA          = False（未创建）
F:\DSH deny 数           = 0（未改 ACL）
F:\ deny 数              = 0（未改 ACL）
```

**A0 未创建账户、未改任何 ACL、未留下残留进程。**

---

## 2. 机制预演（已执行，5/5 PASS）

> **重要边界**：以下全部是**同账户**（`wu'lei`）下的机制验证，**不是**跨账户身份验证。
> 它们证明「机制可用、脚本逻辑正确」，**不能**证明「跨账户隔离成立」。

运行：`runtime-001\impl\a0-mechanism-rehearsal.ps1`
证据：`runtime-001\evidence\a0-probe\rehearsal-20261203T172616Z\`（`results.jsonl` + `summary.md`）

| 预演 | 结论 | 关键数据 |
|---|---|---|
| **R1** `CreateProcessWithLogonW` 调用链路 | **PASS** | 用不存在的账户调用 → `callSucceeded=False`、`win32=**1326**`（ERROR_LOGON_FAILURE）。证明：**API 路径可达**，非提权调用者也能进入该 API，只差一个真实账户 |
| **R2** .NET 带凭据重载 | **PASS** | 抛 `System.ComponentModel.Win32Exception`：`The user name or password is incorrect`。**在凭据校验阶段就失败，未进入 stdio 处理** → 因此 T-STDIO-01 仍 UNVERIFIED |
| **R3** Job 正确模式（挂起→入 Job→恢复→终止） | **PASS** | `descendants=2`、`aliveBefore=3`、`TerminateJobObject=True`、**`aliveAfter=0`**、`survivingPids=[]` → **整棵树被完整回收** |
| **R4** Job 错误模式（先恢复→后入 Job） | **PASS**（反证） | `descendants=4`、`aliveAfter=**4**`、`survivingPids=[26476,30484,12868,24704]` → **先产生的子进程逃出 Job，TerminateJobObject 杀不掉** |
| **R5** PID 三元组采集 | **PASS** | `pid=6340`、`startUtc=2026-12-03T17:26:32.063Z`、`owner=DESKTOP-V42JQB9\wu'lei`、`capturedWhileAlive=True` |

### 2.1 预演带来的两个硬结论

**结论 A：Job 的正确用法必须是「挂起创建 → 入 Job → 恢复线程」。**

R3 与 R4 是同一机制的正反两面：

```text
R3  挂起 → Assign → Resume      → 2 个后代全在 Job 内 → Terminate 后存活 0 ✅
R4  Resume → 子进程先产生 → Assign（太晚）→ 4 个后代在 Job 外 → Terminate 后存活 4 ❌
```

`AssignProcessToJobObject` **只作用于指定进程**；其**已存在的**子进程不会自动入 Job。
因此 A0 脚本与未来执行器都必须使用挂起模式。

**结论 B：A0 的唯一阻断点是「建账户需要管理员」，不是「机制不可行」。**

R1 的 `win32=1326` 明确区分了两种失败：

| 错误码 | 含义 | 说明 |
|---|---|---|
| **1326** | ERROR_LOGON_FAILURE | 账户不存在/密码错 → **机制没问题** |
| 5 | ERROR_ACCESS_DENIED | 权限不足 → 机制被拒 |

本次得到的是 **1326**，说明调用链完全打通。

---

## 3. 已就绪的 A0 执行脚本

**文件**：`runtime-001\impl\a0-probe-run.ps1`（20,338 B，UTF-8 BOM，PS 5.1，已通过语法检查与 P/Invoke 编译检查）

**用法（必须在管理员 PowerShell 5.1 中运行）**：

```powershell
cd F:\DSH\test_demo\runtime-001\impl
.\a0-probe-run.ps1
```

**脚本自动完成**：

| 阶段 | 行为 |
|---|---|
| 前置 | 检测是否提权；未提权则输出 `A0_ABORT=NOT_ELEVATED` 并 `exit 3`（**不创建任何东西**）——已实测该中止路径 |
| 建账户 | 生成 16 位随机密码（**仅内存**，不落盘、不进日志、不进命令行）→ `New-LocalUser dsh-probe`（标准用户，无组、无额外 ACL） |
| T-CROSS-01 | `CreateProcessWithLogonW` + `LOGON_WITH_PROFILE` 启动 `cmd.exe` → 记录 PID / owner / exitCode |
| T-CROSS-02 | 断言 owner = `COMPUTERNAME\dsh-probe`（证明身份真的切换了） |
| T-CROSS-04 | 句柄语义：`WaitForSingleObject(h,0)` → `WAIT_TIMEOUT` → `TerminateProcess` → `WAIT_OBJECT_0` |
| T-STDIO-01 | .NET 带凭据重载 + `RedirectStandardInput/Output/Error` 是否共存 |
| T-STDIO-02 | 若 01 不支持：`CreatePipe` + `STARTF_USESTDHANDLES` + `CreateProcessWithLogonW` 回退方案 |
| T-JOB-01 | 入 Job → `TerminateJobObject` → 验证进程结束 |
| T-JOB-02 | 三层进程树：挂起→入 Job→恢复→终止→验证 `aliveAfter=0` |
| T-REC-01 | PID 三元组（pid + startUtc + owner）在存活时采集 |
| ~~T-INHERIT-01~~ | **已从脚本移除**（R3 指令：A0 不得向现有 `F:\DSH` 写入任何测试内容；该事实以文档断言，不再用写文件验证） |
| 清理 | `Disable-LocalUser` → `Remove-LocalUser` → 尝试删除 `C:\Users\dsh-probe` → 断言账户已消失 |
| 留证 | `evidence\a0-probe\<UTC时间戳>\`：`results.jsonl` + `summary.json` + `summary.md`（**无 scratch 目录**） |

**安全约束（脚本内置）**：

- 不加入任何 DSH 组，不授予额外 ACL；
- **探针不写任何文件**：所有命令只产生 stdout / 走 `nul` 重定向；工作目录为 `%SystemRoot%`；
- 不引用、不遍历 `F:\DSH` 现有项目/治理材料/历史证据；
- 不触碰 `F:\DeepSeek Harness`、`app.asar`；
- 不启动任何 DSH Agent、不调模型、不写模型凭据；
- 账户单次使用：若 `dsh-probe` 已存在，**直接拒绝运行**（不复用）。

---

## 4. A0 结果矩阵（当前状态）

| 测试 | 目标 | 状态 | 原因 |
|---|---|---|---|
| **A0-SETUP** | 创建 `dsh-probe` | **BLOCKED** | 非提权，Win32 5 |
| **T-CROSS-01** | 跨账户 `CreateProcessWithLogonW` | **BLOCKED** | 依赖 A0-SETUP |
| **T-CROSS-02** | `LOGON_WITH_PROFILE` 身份切换 | **BLOCKED** | 同上 |
| **T-CROSS-03** | 无本地登录权时的行为 | **NOT RUN** | 需账户 + 改登录策略（未授权） |
| **T-CROSS-04** | 句柄等待/终止 | **BLOCKED** | 同上 |
| **T-STDIO-01** | .NET 凭据重载 + stdio 共存 | **UNVERIFIED** | R2 预演显示在凭据阶段即失败，无法判定 stdio 行为 |
| **T-STDIO-02** | `CreatePipe` + `STARTF_USESTDHANDLES` | **BLOCKED**（脚本已就绪） | 依赖账户 |
| **T-JOB-01** | `TerminateJobObject` | **BLOCKED**（机制已验证） | 同账户预演 R3 已证机制 |
| **T-JOB-02** | 三层树完整回收 | **BLOCKED**（模式已验证） | R3/R4 已证「挂起模式必需」 |
| **T-JOB-03** | Main 崩溃后 Job 回收 | **UNVERIFIED** | `KILL_ON_JOB_CLOSE` 已证不可靠；需独立守护设计（见 `RUNTIME-30_Worker生命周期保护与崩溃回收设计.md`） |
| **T-REC-01** | PID 三元组 | **BLOCKED**（逻辑已验证） | R5 已证逻辑 |
| ~~T-INHERIT-01~~ | 新账户是否继承 AU 权限 | **已移除（不在 A0 范围）** | 以文档断言：新标准账户继承 `Authenticated Users:Modify`，A0 是受控测试身份而非隔离身份 |

**统计：BLOCKED 8 / UNVERIFIED 2 / NOT RUN 1 / PASS 0（跨账户项目）**

---

## 5. 必须如实记录的边界

1. **A0 未完成**，不是「部分完成」——账户根本没创建。
2. **跨账户身份、`LOGON_WITH_PROFILE`、stdio 管道、跨账户句柄/Job 全部 UNVERIFIED**。
3. **A0 即使通过也不等于隔离成立**：如负责人所指出的，新标准账户会继承 `F:\DSH` 的 `Authenticated Users: Modify`，因此 A0 是**受控测试身份**，不是 OS 级隔离身份。
4. **`KILL_ON_JOB_CLOSE` 已被证不可靠**（R2 阶段实测），机制③（Main 崩溃回收）**仍 UNVERIFIED**。
5. 本报告中的 R3/R4 结论是**同账户机制结论**，可直接迁移到跨账户设计（Job 语义与账户无关），但**仍需在 A0 中复验一次**。

---

## 6. 下一步（只需一次提权操作）

1. 负责人（或任一管理员）打开**管理员 PowerShell 5.1**；
2. 运行：
   ```powershell
   cd F:\DSH\test_demo\runtime-001\impl
   .\a0-probe-run.ps1
   ```
3. 把 `A0_DONE=1 evidence=…` 那一行与 `evidence\a0-probe\<stamp>\` 目录回传；
4. Main 复核该证据、更新门禁、然后提交 **A1** 审批（见 `RUNTIME-38`）。

**A0 完成后本项停止，不自动创建 A1 的账户或组。**

---

## 7. 追加状态核查（2026-12-04 01:35–01:40）

负责人尝试执行 A0 后，Main 复核系统状态，发现以下事实：

| 项 | 观测值 | 时间 |
|---|---|---|
| `C:\Users\dsh-probe` **存在** | `True`；`Get-Acl` → `UnauthorizedAccessException`（属主为已删除账户的 SID，当前用户无读权限） | 创建于 **01:35:24** |
| `dsh-probe` 账户 | **不存在**（`Get-LocalUser` 为空） | 复核时 |
| `dsh*` 账户数 | **0** | 复核时 |
| A0 证据目录 | **不存在**（`evidence\a0-probe\` 下只有 01:26 的 `rehearsal-*`） | 复核时 |
| 残留探针进程 | 无 | 复核时 |

### 7.1 判读

- **账户确实被创建过并登录过**（profile 目录被创建只在首次登录发生时）；
- **账户随后被删除**；
- **但没有任何 A0 测试证据产出**——`results.jsonl` / `summary.json` 均未生成。

因此有三种可能，需负责人确认是哪一种：

| 可能 | 特征 | 影响 |
|---|---|---|
| (a) 运行了 `a0-probe-run.ps1`，在建账户后被终止性错误中断，随后手工删了账户 | 有 profile、无证据、无账户 | A0 仍未执行 |
| (b) 手工执行了 `net user /add` → `runas` → `net user /delete` | 同上 | 未跑任何 A0 测试 |
| (c) 运行了脚本但证据目录被写到了别处 | 未发现任何 `results.jsonl`（全盘搜索仅 01:26 的 rehearsal） | 证据缺失 |

### 7.2 结论

**A0 仍为 `BLOCKED`，无一条跨账户测试被实际执行。** 本轮新增的只是系统残留，不是验证结果。

### 7.3 待清理（需管理员，当前会话无权）

```powershell
takeown /F C:\Users\dsh-probe /R /D Y
icacls C:\Users\dsh-probe /grant *S-1-5-32-544:F /T
Remove-Item C:\Users\dsh-probe -Recurse -Force
```

清理后复核：`Test-Path C:\Users\dsh-probe` 应为 `False`。

### 7.4 正确执行方式（关键）

A0 脚本必须在 **管理员 PowerShell** 中运行。若当前处于 `cmd.exe`（提示符形如 `C:\Users\wu'lei>`），
**不要**直接粘贴 PowerShell 表达式（如 `Write-Output ('A0_DONE=1 evidence=' + $runDir)`）——
那是脚本内部源码，不是可执行命令，cmd 会报 `'Write-Output' 不是内部或外部命令`。

正确入口：

```bat
:: 在 cmd.exe 中输入（会弹 UAC）
powershell -NoProfile -Command "Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass' -Verb RunAs"
```

在弹出的管理员 PowerShell 中：

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1
```

成功时最后一行应为 `A0_DONE=1 evidence=F:\DSH\test_demo\runtime-001\evidence\a0-probe\<UTC时间戳>`。
把该行与对应目录回传即可。
---

## 8. A0 实际执行结果（负责人提权运行，20261203T174143Z）

### 8.1 运行确实发生了

| 项 | 值 |
|---|---|
| 证据目录 | `evidence\a0-probe\20261203T174143Z\`（`results.jsonl` 1,649 B / `summary.json` 6,179 B / `summary.md` / `scratch\`） |
| 探针 SID | `S-1-5-21-3048515642-2009128839-3012265325-**1010**` |
| 组归属 | `groups = []`（**未加入任何隔离组**，符合 A0 约束） |
| `enabled` | `true`（运行时） |
| 账户清理 | `A0-CLEANUP = PASS`，`accountDeleted = true` |

### 8.2 测试结果（逐项）

| 测试 | 状态 | 关键数据 |
|---|---|---|
| `A0-SETUP` | **PASS** | 账户创建成功，SID `…-1010`，无组 |
| `T-CROSS-01` | **FAIL** | `win32 = 3`（`ERROR_PATH_NOT_FOUND`） |
| `T-CROSS-02` | **BLOCKED** | 依赖 01 |
| `T-CROSS-04` | **BLOCKED** | `win32 = 3` |
| `T-STDIO-01` | **FAIL** | `不能对 Null 值表达式调用方法。`（`$p` 为 `$null`） |
| `T-STDIO-02` | **FAIL** | `win32 = 3` |
| `T-JOB-01/02` | **BLOCKED** | `win32 = 3` |
| `T-REC-01` | **BLOCKED** | `identity = null` |
| ~~`T-INHERIT-01`~~ | **已移除** | 该轮脚本仍含此项，故有记录；R3 起从脚本删除 |
| `A0-CLEANUP` | **PASS** | 账户已删；`profileRemoved=false`（见 §8.5） |

### 8.3 根因：这是**脚本缺陷**，不是 Windows 拒绝

**`win32 = 3` = `ERROR_PATH_NOT_FOUND`**，全部出现在「账户已成功登录之后」。

对照证据链：

| 观测 | 说明 |
|---|---|
| 机制预演 R1（**不存在的账户**，部分名 `cmd.exe`）→ `win32 = **1326**` | **登录先失败**，路径还没解析 |
| A0 实跑（**真实账户**，部分名 `cmd.exe`）→ `win32 = **3**` | 登录**成功**了，随后路径解析失败 |

**结论**：`CreateProcessWithLogonW` 的 `lpApplicationName` 语义是——**不使用 PATH 搜索**，部分名只按「当前驱动器 + 当前目录」补全。因此 `cmd.exe` 被解析为 `<workDir>\cmd.exe`（不存在）→ `ERROR_PATH_NOT_FOUND`。

这条与 MSDN 对该函数 `lpApplicationName` 的说明一致：*"The function will not use the search path."*

**所以：A0 未能验证跨账户机制，原因是我写的测试脚本传了部分路径，不是 Windows 侧限制。**

### 8.4 已修复（脚本 v2）

| 修复 | 内容 |
|---|---|
| **FIX-A** | `Invoke-AsProbe` 改为**双全路径**：`lpApplicationName = $env:ComSpec`，且 `lpCommandLine` 首 token 也是全路径 |
| **FIX-B** | `T-STDIO-01` 的 `ProcessStartInfo.FileName` 改为全路径 |
| **FIX-C** | `T-STDIO-02` 的 `CreateProcessWithLogonW` 同上 |
| **FIX-D** | `T-STDIO-01` 增加 `$null` 守卫：`Process.Start` 返回空对象时抛出明确错误，而不是「对 Null 调用方法」 |
| **FIX-E** | `A0-CLEANUP` 增加 profile 清理：`takeown /F … /R /D Y` → `icacls … /grant *S-1-5-32-544:F /T` → `Remove-Item` |

修复后脚本：`impl\a0-probe-run.ps1`（21,541 B，`SHA256 57F3460F…`，语法检查通过）。

### 8.5 残留（需管理员清理）

`C:\Users\dsh-probe` **仍存在**（`profileRemoved = false`）。原清理代码未先夺取属主，被属主 ACL 挡住；FIX-E 已修复，但**本次运行的残留需单独清理**：

```powershell
takeown /F C:\Users\dsh-probe /R /D Y
icacls C:\Users\dsh-probe /grant *S-1-5-32-544:F /T
Remove-Item C:\Users\dsh-probe -Recurse -Force
```

### 8.6 副作用核查（零越界）

| 项 | 结果 |
|---|---|
| `scratch\` 内容 | **空**（与 `win32=3` 一致——探针一个文件都没写成） |
| 残留探针进程（`A0CROSS` / `PIPESTDIO` / `DOTNETSTDIO`） | **0** |
| `dsh*` 账户 | 0 |
| `DSH*` 组 | 0 |
| `DSH-DATA` | 未创建 |
| `F:\DSH` / `F:\` Deny | 0 / 0 |
| 是否触碰现有项目、治理材料、历史证据 | **否** |

### 8.7 结论

> **A0 仍未取得任何一条跨账户机制的有效验证结果。**
> `A0-SETUP` 与 `A0-CLEANUP` 通过（说明建账户/删账户链路可用、探针未入组），
> 但 `T-CROSS` / `T-STDIO` / `T-JOB` / `T-REC` / `T-INHERIT` **全部因脚本路径缺陷而无效**。

**状态**：`A0 = BLOCKED（脚本已修复，待重跑）`
**不得**把本次结果当作「Windows 拒绝跨账户启动」的证据——恰恰相反，它证明了登录本身是成功的。

### 8.8 下一步

用修复后的脚本重跑一次（同样需要管理员 PowerShell）：

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1
```

预期：`T-CROSS-01/02/04`、`T-STDIO-01/02`、`T-JOB-01/02`、`T-REC-01` 将首次产出真实结果（`T-INHERIT-01` 已按 R3 指令移除）。