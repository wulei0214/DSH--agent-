# RUNTIME-51 A0 管理员执行审批材料

**性质**：**审批材料（只读准备）**。本轮**未执行** A0，未创建任何账户、组或 ACL。
**申请事项**：请负责人批准由**管理员** PowerShell 实际运行一次 A0 跨账户探针。
**基线**：`2c020899c31d5a81e841ea8c44cce7f955527170` + R51 工作区改动（未提交）

---

## 0. 一句话说明

A0 只做一件事：**用一个临时标准账户 `dsh-probe` 验证"能否以另一账户身份启动进程并观察其退出"**。
它不建立隔离、不授予任何 DSH 权限、不改任何 ACL、不碰 `F:\DSH\DSH-DATA`、不写凭据。

**A0 通过 ≠ OS 级隔离成立 ≠ A1 获批。** 三者独立。

---

## 1. 当前状态（只读核对，2026-12-04）

| 项 | 值 |
|---|---|
| 当前用户是否管理员 | **否**（`IsInRole(Administrator)` = False） |
| `dsh*` 账户 | **0** |
| `DSH*` 组 | **0** |
| `F:\DSH\DSH-DATA` | **不存在** |
| `a0-probe-run.ps1` | 49,918 B / `77A004AD9B15B6060428DA7B18AB873517EF019EA16FD1F8A772F745064A6B54` |
| `r46-judge.ps1`（判定器） | 16,872 B / `BCEEE213B08BACDACCEE7BA75A11D15486B66830E39665C898B51816416B8633` |
| `r46-verify.ps1`（重判器） | 7,075 B / `816BF7D6CBBCD1A347F7DA99326CC2D7285204FE8598323D673F10BA72C95226` |

> 因为当前不是管理员，A0 **无法在本会话执行**，必须先由负责人批准并在管理员 PowerShell 中运行。

---

## 2. 将创建的临时账户

| 项 | 值 |
|---|---|
| 账户名 | `dsh-probe`（固定名，非随机） |
| 账户类型 | **本地标准用户**（`LocalUser`） |
| 密码 | 运行时随机生成，仅存在于本次进程内存 |
| 所属组 | **仅 `Users`**（Windows 默认）。**不加入**任何 `DSH*` 组，**不加入** Administrators |
| 特殊权限 | **无**。不授予任何 ACL、任何目录权限、任何服务登录权 |
| 生命周期 | 创建 → 跑完 6 项测试 → 立即禁用并删除 |
| Profile 位置 | `C:\Users\dsh-probe*`（Windows 首次登录时自动创建） |

**不会做的事**（脚本头部已声明，见 `a0-probe-run.ps1` §"does NOT"）：

- 不创建/修改 `DSH-ISOLATED`、`DSH-WORKERS` 或任何组；
- 不给 `dsh-probe` 授予 `F:\DSH`、`F:\DeepSeek Harness` 或任何路径的额外权限；
- 不修改任何 ACL / DACL / SACL；
- 不创建 `F:\DSH\DSH-DATA`；
- 不写入或读取任何真实凭据；
- 不启动真实模型请求；
- 不安装服务或修改全局安全配置。

---

## 3. 需要执行的具体命令

### 3.1 打开管理员 PowerShell

```powershell
Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass' -Verb RunAs
```

### 3.2 执行 A0

```powershell
Set-Location 'F:\DSH\test_demo\draft\gh-sync\runtime-001\impl'
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1
```

### 3.3 用判定器重判原始证据（A0 结论只认这一步的输出）

```powershell
Set-Location 'F:\DSH\test_demo\draft\gh-sync\runtime-001\impl'
powershell -NoProfile -ExecutionPolicy Bypass -File .\r46-verify.ps1
```

### 3.4 如清理未完成，重启后补一次恢复

```powershell
Set-Location 'F:\DSH\test_demo\draft\gh-sync\runtime-001\impl'
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1 -CleanupOnly
```

---

## 4. 会启动的进程及其生命周期

脚本用 `CreateProcessWithLogonW` / `ProcessStartInfo.UserName` 以 `dsh-probe` 身份启动 **`cmd.exe`**，执行的都是**零文件写入**的内建命令：

| 测试 | 启动内容 | 工作目录 | 生命周期 |
|---|---|---|---|
| `T-CROSS-01` | `cmd.exe /c echo <marker>` | `%SystemRoot%` | 秒级，超时 30 s |
| `T-STDIO-01` | `cmd.exe /c echo <marker>`（`ProcessStartInfo` 凭据重载 + 重定向） | `%SystemRoot%` | 秒级 |
| `T-STDIO-02` | 同上（`CreateProcessWithLogonW` + `CreatePipe` + `STARTF_USESTDHANDLES`） | `%SystemRoot%` | 秒级 |
| `T-JOB-01` | 三层 `cmd` 树，入 Job 后 `TerminateJobObject` | `%SystemRoot%` | 秒级 |
| `T-JOB-02` | 挂起创建 → assign → resume → 终止 | `%SystemRoot%` | 秒级 |
| `T-REC-01` | 账户/Profile 记录核对 | — | — |

**全部进程的总寿命以秒计**；脚本对每个进程设 30 s 超时并强制回收。

**关键约束**（已写入脚本并在 R49 记录）：探针进程的工作目录固定为 `%SystemRoot%`，**不创建 scratch 目录、不读写 `F:\DSH`**。

---

## 5. 可能影响的目录和资源

| 资源 | 影响 | 可逆性 |
|---|---|---|
| 本地账户数据库 | 新增 1 个 `dsh-probe`，随后删除 | 可逆（脚本自动删） |
| `C:\Users\dsh-probe*` | Windows 自动创建 profile | **可能延迟删除**（见 §7） |
| `HKU\<SID>_Classes`（`UsrClass.dat`） | 系统持有至下次启动 | 需重启后才能删（已知行为） |
| `F:\DSH` 及其子目录 | **不读不写**（工作目录是 `%SystemRoot%`） | 无影响 |
| 证据目录 | 新建 `runtime-001/evidence/a0-probe/<UTC戳>/` | 保留（这是产物） |
| 现有 ACL | **不修改** | 无影响 |
| `F:\DSH\DSH-DATA` | **不创建** | 无影响 |

---

## 6. `results.jsonl` 输出位置与字段

**位置**：`runtime-001/evidence/a0-probe/<UTC时间戳>/results.jsonl`（每次运行一个新时间戳目录，不覆盖历史）

**同时产出**：`summary.json`、`summary.md`（同目录）

**字段**（每行一条测试记录）：

| 字段 | 含义 |
|---|---|
| `test` | 测试项 ID（`T-CROSS-01` / `T-STDIO-01` / `T-STDIO-02` / `T-JOB-01` / `T-JOB-02` / `T-REC-01` / `A0-CLEANUP`） |
| `owner` | 子进程属主（应含 `dsh-probe`） |
| `waitResult` | `WaitForSingleObject` 返回值（**258 是超时，不是退出码**） |
| `exitCode` | 真实退出码（**259 = STILL_ACTIVE，不是退出码**） |
| `jobPidListOk` | `QueryInformationJobObject` 是否成功 |
| `jobPidsBefore` / `jobPidsAfter` | 终止前后 Job 成员 |
| `pidsStillAliveAfterKill` | 终止后仍存活的 PID |
| `assignOk` / `resumeOk` / `terminateJobOk` | 各 API 返回值 |
| `accountDeleted` / `profileDirsLeft` / `failedDirs` / `deferred` / `remainingDirs` | 清理结果（`A0-CLEANUP`） |

---

## 7. 成功 / 失败 / 超时的判定

判定**不用人眼看输出**，用 `r46-verify.ps1` 重判 `results.jsonl`。四态语义：

| 判定 | 含义 |
|---|---|
| `PASS` | 所有必需条件均已观测且满足 |
| `FAIL` | 已观测到明确的违反 |
| `NOT_VERIFIED` | 决定性观测无法完成 |
| `INSUFFICIENT_EVIDENCE` | 必需字段缺失 / `$null` / 类型错误 |

**严格类型规则**（R48 定稿）：布尔字段必须 `-is [bool]` 且为 true，`$null`/`"true"`/`1` 一律视为证据无效。

各项要求：

| 测试 | PASS 条件 |
|---|---|
| `T-CROSS-01` | 属主 = `dsh-probe` 且在**存活期**采集 + 正常退出 + 退出码 0 |
| `T-STDIO-01/02` | 标记被捕获 + 属主正确 + 退出码 0 |
| `T-JOB-01/02` | 八项同时成立：`assignOk`/`resumeOk`/`terminateJobOk`/`ownerIsProbe`/`jobPidListOk`/`jobPidsBefore` 非空/`jobPidsAfter` 空/`pidsStillAliveAfterKill` 空 |
| `T-REC-01` | 记录齐全 |
| `A0-CLEANUP` | 六字段齐全且 `accountDeleted=true`、`profileDirsLeft=0`、`failedDirs`/`deferred`/`remainingDirs` 全空 |

**超时判定**：`waitResult = 258`（`WAIT_TIMEOUT`）**不是**成功；`exitCode = 259`（`STILL_ACTIVE`）**不是**退出码。二者历史上曾被误判为 PASS（R46 已撤回）。

**脚本自身退出码**：

| 码 | 末行 | 含义 |
|---|---|---|
| 0 | `A0_DONE` | 全部完成且清理干净 |
| 7 | `A0_PARTIAL=profile_cleanup_deferred_to_reboot` | 测试完成，profile 延迟到重启后清理 |
| 6 | `A0_FAIL` | 清理失败，需人工恢复 |
| 3 | — | 未提权（管理员检查失败），**无副作用** |
| 4 / 5 | — | 前置条件不满足 |

---

## 8. 异常退出后的账户与 Profile 清理

### 8.1 脚本自动清理

脚本用 `try/finally` 包裹测试体：账户一旦创建成功即置 `$accountCreated`，无论成功、失败还是异常，`finally` 都强制清理。
**清理不完整时输出 `A0_FAIL` + `exit 6`，绝不打印 `A0_DONE`。**

### 8.2 手动清理（管理员）

```powershell
# 1) 删除账户
net user dsh-probe /delete

# 2) 删除 profile 目录（注意通配：Windows 会生成 dsh-probe.MACHINE / .000 / .001）
cmd /c rd /s /q "C:\Users\dsh-probe"
Get-ChildItem 'C:\Users' -Directory -Filter 'dsh-probe*' | ForEach-Object { cmd /c rd /s /q $_.FullName }

# 3) 核对已清空
Get-LocalUser | Where-Object { $_.Name -like 'dsh-probe*' }
Get-ChildItem 'C:\Users' -Directory -Filter 'dsh-probe*'
```

---

## 9. 清理失败时的处理办法（已知且已实测）

**`UsrClass.dat` 锁定**：账户删除后，`HKU\<SID>_Classes` hive 仍被 Windows 持有**至下次启动**，导致 `C:\Users\dsh-probe` 在本次启动内**无法删除**（`Remove-Item` / `rd` / `Win32_UserProfile.Delete()` 全部报"另一个程序正在使用此文件"）。

**处置**：

1. 脚本会把它判定为 `deferred` 而非失败，输出 `A0_PARTIAL` + `exit 7`；
2. 不要反复重试删除（会生成 `.000`/`.001` 副本）；
3. 把残留目录改名移出命名空间，避免下次运行重名冲突：

```powershell
Rename-Item 'C:\Users\dsh-probe' 'a0-stale-<UTC戳>'
```

4. **重启后**执行 `-CleanupOnly` 或手动删净；
5. 清理残留目录时**必须用 `cmd /c rd /s /q`** —— PowerShell 5.1 的 `Remove-Item -Recurse` 即使属主+完全控制也删不掉 profile 内的 10 个 junction。

---

## 10. 请负责人逐项确认

| # | 确认项 | 状态 |
|---|---|---|
| A-1 | 批准创建**一个**临时本地标准账户 `dsh-probe` | ☐ 待确认 |
| A-2 | 批准该账户仅属 `Users` 组，无任何额外权限 | ☐ 待确认 |
| A-3 | 批准以该账户身份启动 `cmd.exe` 执行 echo/ping/exit（零文件写入，cwd=`%SystemRoot%`） | ☐ 待确认 |
| A-4 | 知悉 Windows 会在 `C:\Users\dsh-probe*` 创建 profile，且可能要重启后才能删净 | ☐ 待确认 |
| A-5 | 批准脚本在测试后自动删除该账户 | ☐ 待确认 |
| A-6 | 知悉本操作**不**修改任何 ACL、**不**创建 `DSH-DATA`、**不**写入凭据 | ☐ 待确认 |
| A-7 | 知悉 **A0 通过 ≠ OS 隔离成立 ≠ A1 获批** | ☐ 待确认 |

**负责人签字**：__________________　**日期**：__________________

---

## 11. 本轮边界自证

| 项 | 值 |
|---|---|
| 是否创建账户/组 | **否** |
| 是否修改 ACL | **否** |
| 是否创建 `F:\DSH\DSH-DATA` | **否** |
| 是否写入/读取凭据 | **否** |
| 是否启动真实模型任务 | **否** |
| 是否启动真实跨账户 Worker | **否** |
| 是否执行 A0 | **否** |
| 是否执行 A1 | **否** |
| 是否推送 | **否** |

**本材料仅为审批准备。在负责人逐项确认 §10 之前，A0 不得执行。**
