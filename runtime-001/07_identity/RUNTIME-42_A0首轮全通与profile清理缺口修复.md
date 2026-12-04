# RUNTIME-42 A0 首轮全通与 profile 清理缺口修复（v6）

**任务编号**：`DSH-RUNTIME-002`
**触发**：负责人提权执行 A0 正常模式（证据 `20261204T043633Z`）
**基线**：`main@fe0bb3e`
**执行时间**：2026-12-04 12:36–12:40（Asia/Shanghai）
**性质**：A0 首轮结果判读 + 两个缺口修复。**本轮未执行 A0**、未创建账户。

---

## 1. A0 正常模式首轮结果：**10 项功能测试全部 PASS**

证据：`evidence/a0-probe/20261204T043633Z/`（`results.jsonl` 2,575 B / `summary.json` 9,246 B / `summary.md` 336 B）
探针 SID：`S-1-5-21-3048515642-2009128839-3012265325-**1012**`，`groups=[]`

| 测试 | 状态 | 关键数据 |
|---|---|---|
| `A0-SETUP` | **PASS** | SID `…-1012`、`groups=[]`、`enabled=true` |
| `T-CROSS-01` | **PASS** | `pid=23036`、`owner=DESKTOP-V42JQB9\dsh-probe` |
| `T-CROSS-02` | **PASS** | 期望与实测属主一致，`logonFlags=LOGON_WITH_PROFILE` |
| `T-CROSS-04` | **PASS** | `waitBefore=258`(WAIT_TIMEOUT) → `terminateOk=true` → `waitAfter=0` |
| `T-STDIO-01` | **PASS** | `markerSeen=true`、`stdoutLen=13`、`exitCode=0` |
| `T-STDIO-02` | **PASS** | `markerSeen=true`、`capturedLen=11`、`exitCode=0` |
| `T-JOB-01` | **PASS** | `assignOk=true`、`isInJob=true`、`terminateJobOk=true`、`waitAfterTerminate=0` |
| `T-JOB-02` | **PASS** | `probeCmdBefore=2` → `probeCmdAfter=0`（三层树全捕获） |
| `T-REC-01` | **PASS** | 三元组 `pid=26216` + `startUtc=2026-12-04T04:37:45.8518419Z` + 属主 |
| `A0-CLEANUP` | **FAIL** | `accountDeleted=true`，但 `profileDirsLeft=1`（`C:\Users\dsh-probe` 未删） |

### 1.1 这确实证明了什么

| 结论 | 证据 |
|---|---|
| **跨账户进程启动可用** | `T-CROSS-01` 拿到的 `owner` 是 `…\dsh-probe`，不是主账户 |
| **`LOGON_WITH_PROFILE` 生效** | `T-CROSS-02` 期望/实测属主一致 |
| **跨账户 stdio 两条路都能用** | `T-STDIO-01`（.NET 凭据重载 + 重定向）与 `T-STDIO-02`（`CreatePipe`+`STARTF_USESTDHANDLES`）均捕获到标记 |
| **跨账户 Job 可用** | `T-JOB-01` 入 Job 后 `TerminateJobObject` 干净终止；`T-JOB-02` 三层树 2→0 |
| **PID 三元组可采** | `T-REC-01` 在进程存活时采到 pid+startUtc+owner |

### 1.2 这**不**证明什么（必须坚持的口径）

- **不证明 OS 级隔离成立**。A0 只是「跨账户机制可用」，探针账户本身**没有任何隔离授权**，且新建标准账户仍继承 `F:\DSH` 的 `Authenticated Users:Modify`。
- **不证明 A1 已获批准**。A1 仍需单独审批（3 账户 + 2 组）。
- **不证明 `KILL_ON_JOB_CLOSE` 可用**（已实测不可靠）；`T-JOB-03`（Main 崩溃回收）仍 **BLOCKED**。

---

## 2. 两处数据质量问题（已修）

### 2.1 `T-CROSS-01` 的 `exitCode=259` 不是退出码

`259` = `STILL_ACTIVE`。原实现无条件调 `GetExitCodeProcess` 并记为 `exitCode`，会把「没等到退出」伪装成「退出码 259」。

**修复**：记录 `waitResult` / `rawExitCode` / `exitObserved`，`waitResult≠0` 时 `TerminateProcess` 收尾，并在 `detail.note` 写明 PASS 只基于「启动 + 属主」。

### 2.2 `T-STDIO-01/02`、`T-JOB-01` 的 `owner=null` 是查询太晚

`Get-OwnerOf` 在进程退出后才调用 → PID 已消失 → 返回 `null`，而 `ownerIsProbe=false` 会被误读成「属主不对」。

**修复**：三处均改为**进程存活时立即采集**属主（`T-STDIO-01` 在 `ReadToEnd` 之前、`T-STDIO-02` 在 `CloseHandle($hOutW)` 之前、`T-JOB-01` 在 `TerminateJobObject` 之前）。

---

## 3. 清理失败根因：profile 的注册表 hive 仍挂载

### 3.1 现场诊断

```text
Win32_UserProfile:
  S-1-5-21-...-1012  C:\Users\dsh-probe   Loaded=True    ← 本次探针
  S-1-5-21-...-1011  C:\Users\dsh-probe   Loaded=False   ← 早期残留条目
  S-1-5-21-...-1010  ...\.001             Loaded=False
  S-1-5-21-...-1009  ...\.000             Loaded=False
  S-1-5-21-...-1008  ...\.DESKTOP-V42JQB9 Loaded=False
  S-1-5-21-...-1007  C:\Users\dsh-probe   Loaded=False

HKU\S-1-5-21-...-1012 存在 = True
```

**机理**：`LOGON_WITH_PROFILE` 加载了 `NTUSER.DAT` 为 `HKU\<SID>`；账户删除后 hive **不会立刻卸载**，`NTUSER.DAT` 被锁 → `rd /s /q`、`icacls`、`Remove-Item` **全部失败**。

> 这解释了为什么「提权也删不掉」：不是权限问题，是**文件被注册表占用**。
> 也解释了 `A0-CLEANUP` 的 `error=null`——`rd` 失败只写 stderr，未被捕获成分支错误。

### 3.2 修复（v6）

| # | 修复 |
|---|---|
| **G1** | 新增 `Remove-ProbeProfilesViaCim`：先 `Win32_UserProfile` → `Remove-CimInstance`，该 API 会**先卸载 hive** 再删目录并清 `ProfileList` |
| **G2** | 清理改为**三段式 + 最多 3 轮重试**（每轮间隔 2 秒）：CIM → `rd` →（失败）`takeown`+`icacls`+`rd` |
| **G3** | 每轮结束后重新枚举 `dsh-probe*`，仍有残留才继续重试 |
| **G4** | `failed` 列表按「最终是否仍存在」过滤，避免把中途失败误报为最终失败 |
| **G5** | 人工恢复步骤补上 hive 卸载一行：<br>`Get-CimInstance Win32_UserProfile \| Where-Object { $_.LocalPath -like '*dsh-probe*' } \| Remove-CimInstance` |
| **G6** | 头部「磁盘副作用」补说明：清理用 `Win32_UserProfile` 卸载 hive |

### 3.3 一个附带发现

`Win32_UserProfile` 里还留着 6 条 `dsh-probe*` 条目（SID …-1007 ~ …-1012），其中多数对应目录早已删除。这些是 `ProfileList` 残留，`Remove-ProbeProfilesViaCim` 会一并清掉（它按 `LocalPath` 匹配 `*dsh-probe*`）。

---

## 4. 脚本 v6 身份

| 项 | 值 |
|---|---|
| 路径 | `runtime-001/impl/a0-probe-run.ps1` |
| 字节 | **38,302** |
| SHA256 | **`667AE2858318A8AD923FCD1C6C8D9E00410E08405B1D35FF572BCF350BA4F3F3`** |
| Parser | **PARSE OK** |
| 常规测试项 | **10**（`A0-SETUP` + 8 个 `T-*` + `A0-CLEANUP`） |

### 4.1 验证复跑（全部 PASS）

| 验证 | 结果 |
|---|---|
| `CleanupOnly` 文件系统中立性 | **PASS**（`71→71`，`added=0 removed=0 changed=0`） |
| stdio 机制逻辑 | **PASS**（`STDIO-01-LOGIC` + `STDIO-02-LOGIC`） |
| 清理契约与控制流 | **PASS**（`CLEANUP-UNIT-IDEMPOTENT` + `CLEANUP-SCOPE-ONLY-PROBE` + `CONTROLFLOW-GUARANTEED-CLEANUP`） |

---

## 5. 当前唯一未闭环项

`C:\Users\dsh-probe` 目录仍在（hive `HKU\…-1012` 仍挂载），非提权无法处理。

**管理员 PowerShell 5.1**：

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1 -CleanupOnly
```

v6 会先走 `Win32_UserProfile`，预期：

```text
profiles_before=1 elevated=True
A0_CLEANUP_ONLY_DONE=1 account_after=False profiles_after=0 removed=1 failed=0
  removed: C:\Users\dsh-probe [S-1-5-21-...-1012] [Win32_UserProfile]
A0_CLEANUP_ONLY_RESULT=CLEANED
```

清干净后**再跑一次 A0 正常模式**即可获得「10 项全 PASS + A0-CLEANUP PASS」的完整闭环证据。

---

## 6. 边界自证

| 项 | 值 |
|---|---|
| `dsh-probe` 账户 | 不存在 |
| `dsh-probe*` profile 目录 | 1（hive 锁定，待提权清理） |
| `DSH*` 组 / `DSH-DATA` | 0 / 未创建 |
| `F:\DSH` / `F:\` / `Harness` Deny | 0 / 0 / 0 |
| 本轮是否执行 A0 | **否**（只判读负责人提供的证据） |
| 是否改既有项目文件 | 否 |

---

## 7. 停止点

修复推送后停止。等负责人执行 `-CleanupOnly` 与第二轮 A0，不自动进入 A1。
