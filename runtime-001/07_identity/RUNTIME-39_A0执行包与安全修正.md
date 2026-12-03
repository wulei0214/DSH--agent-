# RUNTIME-39 A0 安全修正与管理员执行包

**任务编号**：`DSH-RUNTIME-002`
**对应指令**：A0 安全修正（TASK-01 ~ TASK-04）
**本轮实际基线**：`main@085e1a7`（指令写 `09bbb3e`，实际已推进 3 个提交，见 §0.1）
**本轮提交 SHA**：`07284029961773c55b48a5e84e45a08effbc1225`
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（非提权，Medium IL）
**性质**：**只准备执行包**。本轮**未执行 A0**、未创建账户、未改 ACL、未提权。

---

## 0. 本轮交付总览

| TASK | 状态 | 落点 |
|---|---|---|
| TASK-01 修正 A0 脚本（移除越界写入） | **DONE** | `runtime-001/impl/a0-probe-run.ps1`（**当前 v4，31,071 B**；v3 为 25,499 B，已归档 `impl/archive/a0-probe-run.v3.ps1`） |
| TASK-02 调用链副作用核查 | **DONE** | 本文 §2 |
| TASK-03 证据分级核对 | **DONE** | 本文 §3 |
| TASK-04 管理员执行包 | **DONE** | 本文 §4–§7 |

### 0.1 基线与指令不一致（必须记录）

| 项 | 值 |
|---|---|
| 指令声明的基线 | `main@09bbb3e` |
| 实际仓库 HEAD | **`main@085e1a7`** |
| 中间提交 | `998df5c`（补齐 R3 证据入库）、`c5e9090`（RUNTIME-37 状态核查）、`085e1a7`（A0 全路径缺陷修复） |

本轮以 `085e1a7` 为实际基线；指令中「基于 09bbb3e」的表述已过期，但**不影响本轮工作内容**。

---

## 1. TASK-01：脚本修正明细

### 1.1 修正项

| # | 修正 | 原因 | 验证 |
|---|---|---|---|
| **C-1** | **删除 `T-INHERIT-01` 整块**（写 `scratch\inherit-probe.txt` 到 `F:\DSH` 树内） | 违反「A0 不得向现有 `F:\DSH` 写入任何测试内容」；且该测试本身就是「用写文件验证继承权限」，属擅自扩大范围 | `Select-String 'T-INHERIT'` → **0 命中** |
| **C-2** | **删除 scratch 目录**，探针工作目录改为 `%SystemRoot%`（`C:\Windows`） | 原设计在 `F:\DSH\test_demo\runtime-001\evidence\...\scratch` 建目录并作为探针 cwd，等于在 `F:\DSH` 树内为本测试创建内容 | `Select-String 'scratch'` → 仅剩 1 处注释；`probeWorkDir` 全部指向 `$env:SystemRoot` |
| **C-3** | 探针命令全部保持**零文件写入** | 5 条命令：`echo`（stdout）、`ping > nul`、`exit 0`、`start /b ... > nul` —— **无任何文件产出** | 见 §2.2 |
| **C-4** | 新增 `-CleanupOnly` 恢复模式 | 中断后需可重复执行的清理入口 | v4 中该分支已上移至证据路径计算之前，**不创建时间戳目录/证据目录/任何文件**；实测 `CleanupOnlyVerification=PASS`（added=0 removed=0 changed=0） |
| **C-5** | `T-JOB-02` 改为**挂起模式**（`CREATE_SUSPENDED` → `AssignProcessToJobObject` → `ResumeThread`） | 原实现先运行后入 Job，已实测有 4 个子进程逃出 Job（`R4-JOB-LATE-ASSIGN`），会导致 T-JOB-02 假失败 | 见 §1.3 |
| **C-6** | 头部说明重写，明确「不做什么」与完整磁盘副作用清单 | 便于负责人一眼判断范围 | 见脚本 `.DESCRIPTION` |

### 1.2 修正后脚本身份

| 项 | 值 |
|---|---|
| 路径 | `runtime-001/impl/a0-probe-run.ps1` |
| 字节 | **31,071**（v4；v3 为 25,499） |
| SHA256 | **`7004C225BEF609D06442BE1324618ADC3ED106633417887A7E0A2A70FF6E0E28`**（v4） |
| 语法检查 | PowerShell Parser → **PARSE OK** |
| P/Invoke 编译检查 | `Add-Type` → **OK**（`CREATE_SUSPENDED=4` 可读） |
| 测试项数 | **常规 10 项**（`A0-SETUP` + 8 个 `T-*` + `A0-CLEANUP`）；另有条件分支项 `A0-SETUP-CLEANUP`（已存在账户时）与 `A0-BODY`（异常兜底），脚本内 `Add-Result` id 共 12 个 |

### 1.3 T-JOB-02 挂起模式（C-5 依据）

`RUNTIME-25` 与机制预演已实测：

| 模式 | 后代数 | `TerminateJobObject` 后存活 |
|---|---|---|
| 挂起 → Assign → Resume | 2 | **0**（`R3-JOB-SUSPENDED` PASS） |
| Resume → 子进程先产生 → Assign | 4 | **4**（`R4-JOB-LATE-ASSIGN` 反证） |

因此 T-JOB-02 必须挂起启动；否则测的是「Job 抓不住已存在子进程」，会把机制误判为不可用。

### 1.4 关于 `1326` 的表述纪律

脚本与文档均不再把 `1326` 当作成功信号：

> 机制预演用**不存在的账户**得到 `1326`（`ERROR_LOGON_FAILURE`），它只证明「API 调用链可达」，
> **不等于**跨账户启动成功。跨账户启动是否成功，只能由 `T-CROSS-01`（PID + 属主 + 退出码）判定。

---

## 2. TASK-02：调用链副作用核查

### 2.1 调用链清单（已逐项确认）

| 调用 | 作用 | 是否产生系统变更 | 是否触碰 `F:\DSH` |
|---|---|---|---|
| `Get-LocalUser` | 存在性检查 | 否 | 否 |
| `New-LocalUser`（1 次） | 建 `dsh-probe` | **是（唯一系统变更）** | 否 |
| `Disable-LocalUser` / `Remove-LocalUser` | 结束时删除 | 是（回滚性质） | 否 |
| `takeown.exe` + `icacls.exe` | **局部 ACL 操作**：仅作用于 `C:\Users\dsh-probe`（属主为已删账户 SID，不夺属主则无法删除） | 是（**严格限定该目录**） | 否（但与「既有项目 ACL 零修改」是两件事，见 §2.4） |
| `CreateProcessWithLogonW` | 跨账户启动 | 否 | 否（cwd = `%SystemRoot%`） |
| `CreateProcessW` | **未使用** | — | — |
| `CreatePipe` / `SetHandleInformation` | stdio 管道 | 否 | 否 |
| `CreateJobObjectW` / `AssignProcessToJobObject` / `TerminateJobObject` / `ResumeThread` / `IsProcessInJob` | 进程树控制 | 否（内存对象） | 否 |
| `Add-Type` | 编译 P/Invoke 定义 | 否（进程内） | 否 |
| `Add-Content` / `Set-Content` | 写 `results.jsonl` / `summary.json` / `summary.md` | 写盘 | **仅写入本次新建的 `a0-probe\<stamp>\`** |
| `Remove-Item` | 删 profile / 清理模式删账号目录 | 是 | 否 |

**结论**：脚本**不调用任何其他 `.ps1`**（`Select-String '\.ps1'` 只命中自身路径示例），调用链无隐藏脚本。

### 2.2 探针实际执行的命令（全部 5 条）

```text
1. /c "echo A0CROSS & set USERPROFILE"                        → stdout
2. /c "ping -n 6 127.0.0.1 > nul"                             → 重定向到 nul
3. /c "ping -n 20 127.0.0.1 > nul"                            → 重定向到 nul
4. /c "start /b cmd /c start /b cmd /c ping -n 40 ... > nul"  → 重定向到 nul
5. /c "exit 0"                                                → 无输出
```

**零文件写入**。因此探针账户**不可能**在 `F:\DSH`（或任何位置）留下测试文件。

### 2.3 逐项对照负责人禁令

| 禁令 | 是否遵守 | 依据 |
|---|---|---|
| 只创建临时账户 `dsh-probe` | ✅ | 仅 1 次 `New-LocalUser`；`dsh-probe` 已存在则**直接拒绝运行**（不复用） |
| 不创建正式账户、组或目录 | ✅ | 无 `New-LocalGroup`、无 `Add-LocalGroupMember`、无在建目录（除证据目录） |
| 不修改系统级安全策略 | ✅ | 无 `secedit`、无 `Lsa*`、无组策略调用 |
| 不写入真实模型密钥/API Key/凭据 | ✅ | 仅生成 16 位随机账户密码，**仅内存**；不碰 `.credentials.yaml`；无任何 API Key |
| 不启动真实 DSH Agent / 模型任务 / 外部 Worker | ✅ | 只启动 `cmd.exe`（echo/ping/exit）；**不调用 `dsh`** |
| 不修改现有 `F:\DSH` 内容及 ACL | ✅ | 探针零写入；脚本零 ACL 操作；证据只写新建的 `a0-probe\<stamp>\` |
| 结束禁用并删除 `dsh-probe` | ✅ | `Invoke-ProbeCleanup`：`Disable` → `Remove` → 删 profile |
| 异常中断有清理说明 | ✅ | `-CleanupOnly` 模式 + §6 手工步骤 |

---

## 3. TASK-03：A0 证据分级（严格区分）

### 3.1 已通过：同账户机制预演（**不代表跨账户**）

| 编号 | 内容 | 结论 |
|---|---|---|
| `R1-CPLW-CALLPATH` | `CreateProcessWithLogonW` 可由非提权进程调用；不存在账户 → `win32=1326` | **PASS（机制可达）** |
| `R2-DOTNET-CRED` | .NET 带凭据重载在凭据校验阶段失败 | **PASS（行为已记录）** |
| `R3-JOB-SUSPENDED` | 挂起→入 Job→恢复→`TerminateJobObject` → 整树存活 0 | **PASS（机制）** |
| `R4-JOB-LATE-ASSIGN` | 先恢复后入 Job → 4 个后代逃逸 | **PASS（反证）** |
| `R5-PID-TRIPLE` | PID + 启动时间 + 属主可在存活时采集 | **PASS（机制）** |

> 证据：`evidence/a0-probe/rehearsal-20261203T172616Z/results.jsonl`
> **边界**：全部为 `wu'lei` 同一账户下的机制验证，**与身份隔离无关**。

### 3.2 尚未通过：跨账户验证四项

| 类别 | 编号 | 状态 | 说明 |
|---|---|---|---|
| **跨账户身份** | `T-CROSS-01` / `T-CROSS-02` | **UNVERIFIED** | 20261203T174143Z 一轮因 `win32=3` 无效；脚本已修，待重跑 |
| **跨账户 stdio** | `T-STDIO-01` / `T-STDIO-02` | **UNVERIFIED** | v4 已改为 `ProcessStartInfo.UserName/Password/Domain` 并整体交给 `Process.Start($psi)`，重定向**真正生效**；若运行时拒绝该组合则记 `UNSUPPORTED`。同账户逻辑已验证（`STDIO-01-LOGIC` / `STDIO-02-LOGIC` = PASS），跨账户仍待 A0 |
| **跨账户 Job** | `T-JOB-01` / `T-JOB-02` | **UNVERIFIED** | Job 机制本身已证；**跨账户句柄 + 挂起模式**未证 |
| **异常退出与进程回收** | `T-REC-01` / `T-JOB-03`（Main 崩溃） | **UNVERIFIED / BLOCKED** | `T-REC-01` 待重跑；`T-JOB-03` 因 `KILL_ON_JOB_CLOSE` 实测不可靠而 **BLOCKED** |

### 3.3 必须坚持的两条判读规则

1. **`1326` ≠ 跨账户启动成功** —— 它只说明「登录被拒」，是失败的登录，不是成功的启动。
2. **`win32=3` ≠ Windows 拒绝跨账户** —— 那是脚本传部分路径所致（`CreateProcessWithLogonW` 不做 PATH 搜索）；反过来它证明**登录本身已成功**。

### 3.4 唯一已通过的「账户侧」结论

| 项 | 结论 |
|---|---|
| `A0-SETUP` PASS | 账户可创建、SID 可得（`…-1010`）、**未入任何组**（`groups=[]`） |
| `A0-CLEANUP` PASS | 账户可禁用并删除（profile 清除曾失败，已由 C-4/FIX-E 修复） |

这两项证明「建/删链路可用」，**不证明隔离**。

---

## 4. TASK-04：管理员执行包

### 4.1 交付物清单

| # | 交付物 | 位置 |
|---|---|---|
| 1 | 修订后的脚本 | `runtime-001/impl/a0-probe-run.ps1`（31,071 B / `7004C225…0E28`） |
| 2 | 变更说明 | 本文 §1 |
| 3 | 完整副作用清单 | 本文 §2 + §5 |
| 4 | 管理员执行命令 | 本文 §4.3 |
| 5 | 清理步骤（成功/失败/中断） | 本文 §6 |
| 6 | 验收结果模板 | 本文 §7 |

### 4.2 执行前提

| 项 | 要求 |
|---|---|
| 权限 | **管理员**（建本地账户必需） |
| Shell | **PowerShell 5.1**（PS 7 未验证；脚本 `#requires -Version 5.1`） |
| 执行策略 | `RemoteSigned` 已允许本地脚本；命令中仍带 `-ExecutionPolicy Bypass` |
| 前置状态 | `dsh-probe` 账户**必须不存在**（脚本会拒绝复用） |
| 残留 | `C:\Users\dsh-probe` 若存在，脚本清理阶段会接管并删除 |

### 4.3 可直接复制的执行命令

**Step 1 — 从 cmd.exe 或普通 PowerShell 提权：**

```powershell
Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass' -Verb RunAs
```

**Step 2 — 在弹出的管理员 PowerShell 中执行：**

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1
```

**Step 3 — 记录输出末行：**

```text
A0_DONE=1 evidence=F:\DSH\test_demo\runtime-001\evidence\a0-probe\<UTC时间戳>
```

> 若末行是 `A0_ABORT=NOT_ELEVATED`，说明提权失败，**不要继续**，重新执行 Step 1。

### 4.4 安全预检（建议先跑，不改系统）

```powershell
# 只做静态检查：语法 + 测试项数量 + 是否残留越界写入
powershell -NoProfile -Command "& { \$e=\$null;\$t=\$null; [void][System.Management.Automation.Language.Parser]::ParseFile('F:\DSH\test_demo\runtime-001\impl\a0-probe-run.ps1',[ref]\$t,[ref]\$e); if(\$e){'PARSE_FAIL'}else{'PARSE_OK'} }"
```

---

## 5. 完整副作用清单

### 5.1 系统变更（运行期间）

| 项 | 内容 | 恢复 |
|---|---|---|
| 本地账户 `dsh-probe` | 新建（标准用户，无组、无额外 ACL） | 脚本自动 `Disable` + `Remove` |
| `C:\Users\dsh-probe` | Windows 首次登录时创建 | 脚本先 `takeown /F` 夺属主、再 `icacls /grant *S-1-5-32-544:F` 授权，最后 `Remove-Item`；**两处 ACL 操作的作用域由参数限定为该目录**，不涉及其它路径 |
| 安全日志 | 若干 4624 登录事件 | 不可删（审计日志，**不需删**） |
| 凭据管理器 | **无写入** | — |

### 5.2 磁盘写入（唯一位置）

```text
<EvidenceRoot>\<UTC-stamp>\
├── results.jsonl
├── summary.json
└── summary.md
```

`EvidenceRoot` 默认 `runtime-001\evidence\a0-probe`。该 `<stamp>` 目录**本次运行前不存在**，属新建。
**不修改、不读取、不枚举** `F:\DSH` 下任何既有项目、治理材料、历史证据。

### 5.3 明确不发生的事

- 不创建 `F:\DSH\DSH-DATA`
- 不改任何 ACL（`F:\`、`F:\DSH`、`F:\DeepSeek Harness` 的 Deny 计数保持 0）
- 不建 `DSH-ISOLATED` / `DSH-WORKERS` 组
- 不写 API Key / 模型凭据
- 不启动 `dsh`、不跑模型任务
- 不装插件、不装服务、不改全局安全配置

---

## 6. 清理步骤

### 6.1 正常结束

脚本已自动清理。复核：

```powershell
Get-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue   # 期望：无输出
Test-Path C:\Users\dsh-probe                                    # 期望：False
```

### 6.2 失败或中断（Ctrl+C / 崩溃 / 断电）

**首选**：脚本自带恢复模式（可重复执行）

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1 -CleanupOnly
```

期望输出：

```text
A0_CLEANUP_ONLY=1 account_before=True profile_before=True
A0_CLEANUP_ONLY_DONE=1 account_after=False profile_after=False
```

**兜底（手工，管理员 PowerShell）**：

```powershell
Disable-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue
Remove-LocalUser  -Name 'dsh-probe' -ErrorAction SilentlyContinue

takeown /F C:\Users\dsh-probe /R /D Y
icacls  C:\Users\dsh-probe /grant *S-1-5-32-544:F /T
Remove-Item C:\Users\dsh-probe -Recurse -Force -ErrorAction SilentlyContinue

Get-LocalUser -Name 'dsh-probe' -ErrorAction SilentlyContinue   # 期望空
Test-Path C:\Users\dsh-probe                                    # 期望 False
```

### 6.3 中断时可能残留的探针进程

```powershell
Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" |
  Where-Object { $_.CommandLine -match 'A0CROSS|PIPESTDIO|DOTNETSTDIO|ping -n (6|20|40) 127\.0\.0\.1' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
```

---

## 7. A0 验收结果模板（执行后回填）

### 7.1 运行元信息

| 字段 | 值 |
|---|---|
| 执行时间（本地） | |
| 执行身份 | `DESKTOP-…\…`（管理员：是/否） |
| 证据目录 | `evidence\a0-probe\` |
| 探针 SID | `S-1-5-21-…-____` |
| 探针组归属 | 期望 `[]` |
| `A0_DONE` 行 | |

### 7.2 逐项结果（期望值 → 实际值）

| 编号 | 目标 | 期望 | 实际 | 判定 |
|---|---|---|---|---|
| `A0-SETUP` | 建 `dsh-probe` | PASS，`groups=[]` | | |
| `T-CROSS-01` | 跨账户启动 `cmd.exe` | PASS，PID 非空、`owner=…\dsh-probe` | | |
| `T-CROSS-02` | `LOGON_WITH_PROFILE` 身份切换 | PASS，`observedOwner` 为槽位账户 | | |
| `T-CROSS-04` | 句柄等待/终止 | PASS，`waitBefore=258`、`terminateOk=True`、`waitAfter=0` | | |
| `T-STDIO-01` | `ProcessStartInfo.UserName/Password/Domain` + `Redirect*` + `Process.Start(psi)` | PASS（捕获 `DOTNETSTDIO`）/ `UNSUPPORTED`（运行时拒绝该组合） | | |
| `T-STDIO-02` | `CreatePipe` + `STARTF_USESTDHANDLES` | PASS，捕获到 `PIPESTDIO` | | |
| `T-JOB-01` | 入 Job 后 `TerminateJobObject` | PASS，`isInJob=True`、`waitAfter=0` | | |
| `T-JOB-02` | 三层树全捕获 | PASS，`probeCmdAfter=0` | | |
| `T-REC-01` | PID 三元组 | PASS，三元组非空 | | |
| `A0-CLEANUP` | 禁用+删除账户 | PASS，`accountDeleted=True`、`profileRemoved=True` | | |

### 7.3 判定规则

| 情形 | 判定 |
|---|---|
| 全部 PASS | A0 机制验证通过 → 可提交 A1 审批 |
| `T-CROSS-01/02` FAIL 但 `win32=1326` | **登录失败**（账户/密码问题）→ 查凭据，不算机制失败 |
| `T-CROSS-01` FAIL 且 `win32=3` | **仍是路径问题** → 立即停止，回报 Main |
| `T-STDIO-01` 为 `UNSUPPORTED` 且 `T-STDIO-02` PASS | 采用 P/Invoke 管道方案，**记录为设计输入**（不得表述为「.NET 不支持重定向」） |
| `T-JOB-02` FAIL 且 `probeCmdAfter>0` | Job 未捕获后代 → 检查挂起模式是否生效 |
| `A0-CLEANUP` FAIL | **必须手工清理**（§6.2），并在报告中标红 |
| 任一项出现探针写入 `F:\DSH` | **立即停止并向负责人报告越界** |

### 7.4 回传内容

1. `A0_DONE=1 evidence=…` 那一行；
2. `<stamp>` 目录整体；
3. 若有 FAIL，附 `results.jsonl` 中对应 `detail`。

---

## 8. 本轮边界自证

```text
未创建 dsh-probe 账户            （dsh* 账户 = 0）
未创建 DSH-ISOLATED/DSH-WORKERS  （DSH* 组 = 0）
未创建 F:\DSH\DSH-DATA           （False）
未修改任何 ACL                   （F:\DSH deny=0、F:\ deny=0）
未写入任何凭据                    （DSH-* 凭据 = 0）
未执行 A0                        （无新 a0-probe 证据目录）
未启动 dsh / 模型任务             （无残留相关进程）
```

> 本轮唯一写入：`runtime-001/impl/a0-probe-run.ps1`（修改）与本文档（新建）。

---

## 9. 停止点

**本轮在执行包完成后停止。**
不自动执行 A0、不进入 A1、不创建正式账户或 ACL、不启动真实 Worker。
等待负责人复核并明确授权管理员执行 A0。

---

## 10. RUNTIME-40 定向修复后的口径同步（TASK-04）

本节用于消除 RUNTIME-39 与 v4 实现之间可能出现的口径不一致。以下四条以本节为准。

### 10.1 CleanupOnly 不产生证据目录

`-CleanupOnly` **不创建**时间戳目录、`EvidenceRoot` 或任何文件。
该分支位于 `$stamp` / `$runDir` 计算与 `New-Item` 之前；`Add-Result` 全程不被调用。
自动化证据：`a0-cleanuponly-verify.ps1` → `CleanupOnlyVerification=PASS`（`added=0 removed=0 changed=0 new_top_level=0`）。

### 10.2 `C:\Users\dsh-probe` 清理使用的 ACL 操作（准确表述）

| 操作 | 精确作用域 |
|---|---|
| `takeown /F C:\Users\dsh-probe /R /D Y` | 仅该目录树 |
| `icacls C:\Users\dsh-probe /grant *S-1-5-32-544:F /T /C` | 仅该目录树 |
| `Remove-Item C:\Users\dsh-probe -Recurse -Force` | 仅该目录树 |

原因：该目录属主是**已被删除账户的 SID**，不先夺属主则删除必然失败。

### 10.3 「既有项目 ACL 零修改」与「profile 局部 ACL 操作」必须分开表述

| 主张 | 是否成立 |
|---|---|
| A0 不修改 `F:\`、`F:\DSH`、`F:\DeepSeek Harness` 的 ACL | **成立**（脚本不包含任何针对这些路径的 ACL 调用） |
| A0 全程不做任何 ACL 操作 | **不成立**（清理 profile 时会对 `C:\Users\dsh-probe` 做 takeown + icacls） |

正确说法：**既有项目与盘符根的 ACL 零修改；唯一的 ACL 操作是删除探针 profile 时对该 profile 目录本身做的局部操作。**

### 10.4 T-STDIO-01 状态与实际实现一致

| 项 | 值 |
|---|---|
| 实现路径 | `ProcessStartInfo.UserName/Password/Domain` + `Redirect*` + `Process.Start($psi)` |
| 可能状态 | `PASS`（捕获 `DOTNETSTDIO`）/ `UNSUPPORTED`（运行时拒绝该组合）/ `FAIL`（其它异常） |
| 禁止表述 | 不得写成「.NET 凭据重载不支持重定向」——v3 的该结论来自错误调用 |
| 同账户已证 | `STDIO-01-LOGIC = PASS`（重定向确实被应用并捕获 stdout） |
| 跨账户未证 | `UNVERIFIED`，待 A0 |

### 10.5 数量与身份一致性

| 项 | 值 |
|---|---|
| 脚本字节 | **31,071** |
| 脚本 SHA256 | `7004C225BEF609D06442BE1324618ADC3ED106633417887A7E0A2A70FF6E0E28` |
| 常规测试项 | **10**（`A0-SETUP` + 8 个 `T-*` + `A0-CLEANUP`） |
| 条件分支项 | `A0-SETUP-CLEANUP`、`A0-BODY`（脚本内 `Add-Result` id 共 12） |
| 测试编号 | 与本文件 §7.2 表格逐项一致 |