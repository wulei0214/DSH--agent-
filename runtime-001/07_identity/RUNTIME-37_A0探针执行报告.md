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
| T-INHERIT-01 | **事实核查**：新标准账户能否写 `F:\DSH` 下 scratch 目录 → 预期**能**（证明 A0 不是隔离身份） |
| 清理 | `Disable-LocalUser` → `Remove-LocalUser` → 尝试删除 `C:\Users\dsh-probe` → 断言账户已消失 |
| 留证 | `evidence\a0-probe\<UTC时间戳>\`：`results.jsonl` + `summary.json` + `summary.md` + `scratch\` |

**安全约束（脚本内置）**：

- 不加入任何 DSH 组，不授予额外 ACL；
- 测试 I/O **只**在 `evidence\a0-probe\<stamp>\scratch\` 内；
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
| **T-INHERIT-01** | 新账户是否继承 AU 权限 | **BLOCKED** | 依赖账户；预期「能写」 |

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
