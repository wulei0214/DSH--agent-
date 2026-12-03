# RUNTIME-40 A0 执行包定向修复报告（v4）

**任务编号**：`DSH-RUNTIME-002`
**对应指令**：A0 执行包最终修正（TASK-01 ~ TASK-04）
**基线**：`main@448684a`（实际，指令写 `448684a`；其后无其它提交）
**执行时间**：2026-12-04 01:55–02:05（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（非提权，Medium IL）
**性质**：定向修复 + 可执行验证。**未执行 A0**、未创建账户（除残留核查）、未改 ACL、未提权。

---

## 0. 必须先报告的现场事实

> **发现 v3 脚本在 01:46 留下了一个仍然存在的 `dsh-probe` 账户**，且 profile 也在。

| 项 | 观测 |
|---|---|
| 账户 | `dsh-probe`，**Enabled = True**，`LastLogon = 2026/12/04 01:46:35` |
| SID | `S-1-5-21-3048515642-2009128839-3012265325-**1011**` |
| Profile | `C:\Users\dsh-probe` = **True** |
| 证据目录 | `a0-probe\20261203T174635Z\`：**只有 `results.jsonl`(250 B) + `scratch\`，`summary.json` 缺失** |

三次运行的时间线：

| 时间（本地） | 目录 | 结果 |
|---|---|---|
| 01:41:43 | `20261203T174143Z` | v3 早期，`win32=3`，**cleanup PASS**（账户已删） |
| 01:46:35 | `20261203T174635Z` | **A0-SETUP PASS（SID …-1011）后中断**，无 summary → **账户残留** |
| 01:47:27 | `20261203T174727Z` | `A0-SETUP FAIL`（已存在，拒绝复用）→ 无清理 → 账户仍在 |
| 01:54:22 | `20261203T175422Z` | 同上 |

**这正是 TASK-03 要修的缺陷**：v3 在账户创建后没有 `try/finally` 保护，中途中断即永久留下账户。

> ⚠️ **在清理该残留账户之前，不要再次执行 A0 正常模式**（会因「已存在」被拒绝，且再次留下残留）。
> 请先以管理员执行一次 `-CleanupOnly`（见 §5）。

---

## 1. TASK-01：CleanupOnly 副作用修正

### 1.1 问题

v3 的 `-CleanupOnly` 分支被放在 `$stamp` / `$runDir` 计算与 `New-Item -ItemType Directory -Path $runDir` **之后**，因此每次调用都会**创建一个时间戳证据目录**。

### 1.2 修复（C-1）

`-CleanupOnly` 分支已上移到**一切证据路径计算之前**：

| 关键点 | 修复前 | 修复后 |
|---|---|---|
| 分支位置 | 第 174 行（在 `EvidenceRoot` 默认值 212 行、`New-Item runDir` 230 行**之后**） | 第 174 行，**早于** `EvidenceRoot`（212）与 `runDir`（230） |
| `Add-Result` 写盘 | 会落到 `runDir` | CleanupOnly 全程**不调用 `Add-Result`** |
| 目录创建 | 无条件创建时间戳目录 | 仅正常模式在 `Add-Result` 首次调用时惰性创建 |

**结构断言**（实测）：

```text
CleanupOnly line=174 | EvidenceRoot default line=212 | runDir New-Item line=230
CleanupOnly 在 EvidenceRoot 之前 = True
```

### 1.3 行为契约

| 场景 | 输出 | 退出码 |
|---|---|---|
| 账户与 profile 都不存在 | `A0_CLEANUP_ONLY_RESULT=NOTHING_TO_DO` + `A0_CLEANUP_ONLY_FS_WRITES=none` | 0 |
| 清理成功 | `...RESULT=CLEANED` + `FS_WRITES=none` | 0 |
| 清理不完整（如非提权） | `...RESULT=INCOMPLETE` + `reason=` + 人工恢复步骤 | 5 |

重复执行安全：`Invoke-ProbeCleanup` 对不存在的账户是空操作。

### 1.4 自动化验证（TASK-01 第 6 条）

新增 `a0-cleanuponly-verify.ps1`：对两个 watched root 做「路径 + 类型 + 大小 + mtime」全量快照 → 执行 `-CleanupOnly` → 再快照 → 断言**新增 0 / 删除 0 / 文件内容变更 0**，并单独检查 `C:\Users` 顶层是否出现新条目。

**实测结果**：

```text
CleanupOnlyVerification=PASS
  entries_before=67 after=67
  added=0 removed=0 changed=0
  new_top_level=0
  harness_exit=5
```

> 第一次跑得到 `changed=3`，经查是**目录 mtime 漂移**（`archive`、`20261203T174727Z`、`20261203T175422Z` 三个**目录**的时间戳），不是文件写入。验证脚本已修正为「目录只判增删、文件才判内容变更」，并在报告中保留该字段 `changedDirsTimestampOnly` 以便复核。
> 这一修正是必要的：否则 NTFS 目录时间戳会被误判成「产生了文件」。

### 1.5 ACL 边界（TASK-01 第 4 条）

CleanupOnly **不对** `F:\`、`F:\DSH`、`F:\DeepSeek Harness` 做任何 ACL 操作。
唯一的局部 ACL 操作发生在 `C:\Users\dsh-probe` 内部，且仅在其存在时执行：

```text
takeown /F C:\Users\dsh-probe /R /D Y          # 使 Administrators 成为属主
icacls  C:\Users\dsh-probe /grant *S-1-5-32-544:F /T /C   # 授予 Administrators 完全控制
Remove-Item C:\Users\dsh-probe -Recurse -Force
```

理由：该目录属主是**已被删除账户的 SID**，不夺属主则 `Remove-Item` 必然失败。
**这两个操作的作用域被参数死死限定在该目录内**（`/F` 与路径参数均为 `$probeDir`），不影响其它任何路径。

---

## 2. TASK-02：T-STDIO-01 修正

### 2.1 原实现错在哪

```powershell
# v3（错误）
$psi = New-Object ProcessStartInfo
$psi.RedirectStandardOutput = $true          # 配置了
...
$p = [Process]::Start($psi.FileName, $psi.Arguments, 'dsh-probe', $sec, $domain)
#                          ↑ 这个重载根本不接收 $psi
$out = $p.StandardOutput.ReadToEnd()         # 未重定向 → 抛「对 Null 值表达式调用方法」
```

**本质**：配置对象被创建后**丢弃**，启动走的是另一条不接受重定向的凭据重载。
因此那次 `FAIL` 是**错误调用的产物**，不能解释为「.NET 凭据重载不支持重定向」——这是 v3 报告口径的错误。

### 2.2 修复（C-2）

改为把凭据写进 `ProcessStartInfo` 并整体交给 `Process.Start($psi)`：

```powershell
$psi.UserName = 'dsh-probe'
$psi.Password = $sec
$psi.Domain   = $env:COMPUTERNAME
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true          # 现在真的生效
$p = [Process]::Start($psi)
```

这样重定向与凭据**同属一个启动配置**，配置不再被丢弃。

### 2.3 结果分类（TASK-02 第 2、3 条）

| 观测 | 记录的 status |
|---|---|
| 捕获到 `DOTNETSTDIO` | `PASS` |
| 抛异常，信息含 `not supported` / `不支持` / `InvalidOperation` / `拒绝访问` | **`UNSUPPORTED`**（附原始异常） |
| 其它异常 | `FAIL`（附原始异常） |

报告与 `detail.interpretation` 明确写：

> 本项只记录**该次尝试路径**的真实结果，**不**据此推断「.NET 凭据重载不能重定向 stdio」。

### 2.4 逻辑验证（无需账户的部分）

`a0-stdio-logic-verify.ps1` 用**同一账户、不带凭据**验证两条管线的"管道/重定向是否真的能捕获 stdout"：

| 检查 | 方法 | 结果 |
|---|---|---|
| `STDIO-01-LOGIC` | `ProcessStartInfo(Redirect*) + Process.Start($psi)` 捕获 `STDIO01LOGIC` | **PASS** |
| `STDIO-02-LOGIC` | `CreateProcessW + CreatePipe + STARTF_USESTDHANDLES` 捕获 `STDIO02LOGIC` | **PASS** |

**实测**：

```text
[STDIO-01-LOGIC] PASS
[STDIO-02-LOGIC] PASS
StdioLogicVerification=PASS
```

> **边界**：这是**同账户机制验证**，证明「代码路径能捕获 stdout」。
> **不**证明：子进程真的以 `dsh-probe` 运行、`LOGON_WITH_PROFILE` 生效、`CreateProcessWithLogonW` 接受 `STARTF_USESTDHANDLES`。这三点仍需 A0 实测。

### 2.5 T-STDIO-02 独立性（TASK-02 第 4、5 条）

T-STDIO-02 **不经由** `ProcessStartInfo`，直接：

```text
CreatePipe(PIPE) → SetHandleInformation(读端不可继承)
→ STARTUPINFO{dwFlags=STARTF_USESTDHANDLES, hStdOutput=hWrite, hStdError=hWrite}
→ CreateProcessWithLogonW(LOGON_WITH_PROFILE)
→ CloseHandle(hWrite) → ReadFile(hRead) 循环
→ WaitForSingleObject + GetExitCodeProcess
```

记录字段：`pid` / `owner` / `ownerIsProbe` / `exitCode` / `capturedLen` / `markerSeen`。
**真实账户属主、退出码、捕获标记**均已纳入；跨账户结果仍待 A0。

---

## 3. TASK-03：账户异常清理保证

### 3.1 结构

```text
New-LocalUser 成功
  └─ $accountCreated = $true        ← 立即置位
       └─ try { 全部测试 }
            finally {                 ← 任何异常/早退都会到这里
              if ($accountCreated -and -not $KeepAccount) {
                  Invoke-ProbeCleanup
              }
            }
  └─ $cleanupOk = (-not $acctLeft) -and (-not $profLeft)
       ├─ false → A0_FAIL=cleanup_incomplete + 人工步骤 + exit 6（不打印 A0_DONE）
       └─ true  → A0_DONE=1 + exit 0
```

### 3.2 逐条对应

| 要求 | 实现 |
|---|---|
| 创建成功后进入统一清理保护 | `$accountCreated` 在 `New-LocalUser` 之后**紧邻**置位；测试体整体包在 `try/finally` |
| 任何异常/失败/提前退出都尝试删除 | `finally` 无条件调用 `Invoke-ProbeCleanup` |
| 创建失败但账户实际已存在 → 安全核查与清理 | 预先检查：若已存在 → 记 `A0-SETUP=FAIL(reason=pre_existing)`，**先执行清理**，记 `A0-SETUP-CLEANUP`，再 `exit 4` |
| 清理失败 → 结构化失败 + 人工恢复 | `A0_FAIL=cleanup_incomplete`、`account_left=`、`profile_left=`、`cleanup_error=`，随后打印 7 行恢复命令 |
| 清理失败不得输出 A0_DONE | `A0_DONE` 只在 `$cleanupOk` 为真时打印；否则 `exit 6` |
| 不得动非 probe 账户或其它用户目录 | 全程只有 `dsh-probe` 与 `C:\Users\dsh-probe`；静态断言无其它目标 |

### 3.3 控制流验证（自动化）

`a0-cleanup-unit-verify.ps1` 含三项：

| 检查 | 内容 | 结果 |
|---|---|---|
| `CLEANUP-UNIT-IDEMPOTENT` | 对不存在的账户名执行同一清理序列：不抛错、返回结构化状态、不产生任何东西 | **PASS** |
| `CLEANUP-SCOPE-ONLY-PROBE` | 脚本内账户名只有 `dsh-probe`，无 `dsh-worker*`/`dsh-reviewer*` 等外来账户引用 | **PASS** |
| `CONTROLFLOW-GUARANTEED-CLEANUP` | 9 条静态断言（`$accountCreated` 置位、`finally` 调清理、`A0_DONE` 受 `$cleanupOk` 门控、`exit 6`、恢复函数存在、无其它用户目录删除…） | **PASS** |

**实测**：

```text
[CLEANUP-UNIT-IDEMPOTENT] PASS
[CLEANUP-SCOPE-ONLY-PROBE] PASS
[CONTROLFLOW-GUARANTEED-CLEANUP] PASS
CleanupUnitVerification=PASS
```

> **边界**：这不是「真实账户上的异常中断回放」，而是**契约级单元验证 + 控制流静态断言**。
> 真实账户上的中断回放需要账户（A0），本轮**未执行**，标注为 `UNVERIFIED`。

---

## 4. 脚本最终身份与测试项

| 项 | 值 |
|---|---|
| 脚本 | `runtime-001/impl/a0-probe-run.ps1` |
| 字节数 | **31,071** |
| SHA256 | **`7004C225BEF609D06442BE1324618ADC3ED106633417887A7E0A2A70FF6E0E28`** |
| Parser | **PARSE OK** |
| 仓库 blob 复核 | `git cat-file blob` 实测 **31,071 B**、**`7004C225…0E28`**，与工作副本一致（`crlf_count=0`） |
| 检出差异说明 | 在 Windows 上 `git clone` 检出后文件会变成 **31,789 B / `3CA31D16…EA6E`**——这是 `.gitattributes` + `core.autocrlf` 的 LF→CRLF 转换（718 行 × 1 字节），**不是内容差异**；引用身份时以仓库 blob 为准 |
| P/Invoke 编译 | **OK**（`CREATE_SUSPENDED=4`） |

**测试项（脚本内 `Add-Result` id，共 12 个）**：

```text
A0-BODY            （异常兜底，仅出错时出现）
A0-CLEANUP         （正常清理结果）
A0-SETUP
A0-SETUP-CLEANUP   （仅「已存在」分支出现）
T-CROSS-01
T-CROSS-02
T-CROSS-04
T-JOB-01
T-JOB-02
T-REC-01
T-STDIO-01
T-STDIO-02
```

**常规 A0 运行的项数 = 10**（`A0-SETUP` + 8 个 `T-*` + `A0-CLEANUP`）；
`A0-SETUP-CLEANUP` 与 `A0-BODY` 是**条件分支项**，不计入常规 10 项。

### 4.1 验证脚本

| 脚本 | 字节 | SHA256 |
|---|---|---|
| `a0-cleanuponly-verify.ps1` | 4,869 | `36A388043219166B0B4167FEA3B868EF753BCBD8D7E9230DF756E872E647920D` |
| `a0-stdio-logic-verify.ps1` | 8,395 | `A9B4573585C7EAD635303B9DA88474B5FDDC50D1B30A82059C1B277090F6D9DA` |
| `a0-cleanup-unit-verify.ps1` | 6,557 | `F7955FE757CA0D662BB4BCD7AC043AB305C7C5A76E5D6722491B04700AC223B1` |

---

## 5. 执行前必须先做的一件事：清理残留账户

当前 `dsh-probe`（SID …-1011）**仍存在**。**管理员 PowerShell 5.1** 中执行：

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1 -CleanupOnly
```

期望末段：

```text
A0_CLEANUP_ONLY=1 account_before=True profile_before=True elevated=True
A0_CLEANUP_ONLY_DONE=1 account_after=False profile_after=False profile_removed=True
A0_CLEANUP_ONLY_RESULT=CLEANED
A0_CLEANUP_ONLY_FS_WRITES=none
```

若为 `INCOMPLETE`，按脚本打印的 7 行手工步骤处理。

### 5.1 然后再执行 A0

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1
```

成功末行应为：

```text
A0_DONE=1 evidence=F:\DSH\test_demo\runtime-001\evidence\a0-probe\<UTC戳>
```

若末行是 `A0_FAIL=cleanup_incomplete`（exit 6）→ **按返回的恢复步骤清理后再重试**，并把该输出回传。

---

## 6. 完整副作用清单（v4）

| 阶段 | 副作用 | 作用域 |
|---|---|---|
| 正常模式 · 建账户 | 新建本地标准账户 `dsh-probe`（**不入任何组**） | 本机 SAM |
| 正常模式 · 首次登录 | Windows 创建 `C:\Users\dsh-probe` | 仅该目录 |
| 正常模式 · 测试 | 启动 `cmd.exe`（`echo`/`ping > nul`/`exit 0`），**零文件写入** | 进程，无持久化 |
| 正常模式 · 证据 | 写 `evidence\a0-probe\<UTC戳>\`（3 个文件） | **仅新建目录** |
| 正常模式 · 清理 | `Disable-LocalUser` → `Remove-LocalUser` → `takeown`/`icacls` 于 `C:\Users\dsh-probe` → `Remove-Item` | 仅该账户与该目录 |
| CleanupOnly | 同上清理，**不写任何文件、不建任何目录** | 同上 |
| 两种模式 | **不**改 `F:\`、`F:\DSH`、`F:\DeepSeek Harness` 的 ACL | — |
| 两种模式 | 不建组、不建 DATA_ROOT、不写 API Key、不调 `dsh`、不装插件/服务 | — |

---

## 7. 本轮边界自证

```text
未执行 A0 正常模式           （无新 a0-probe 证据目录）
未创建账户                    （本轮未调用 New-LocalUser）
未删除/修改 dsh-probe         （非提权，无法；已如实报告残留）
未改 F:\ / F:\DSH / Harness ACL（deny 计数保持 0）
未建 DATA_ROOT / 组           （False / 0）
未写凭据                      （DSH-* 凭据 = 0）
```

> 本轮唯一写入：4 个脚本（3 新增 + 1 重写）、1 份本文档、`evidence\a0-verify\` 下 3 份验证结果 JSON。

---

## 8. 停止点

定向修复完成并推送后**立即停止**。
不自动进入管理员 A0 执行，不进入 A1。
