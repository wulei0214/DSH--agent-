# RUNTIME-22 OS 级隔离负向测试计划

**任务编号**：`DSH-RUNTIME-002`
**性质**：**测试设计**（本轮不执行任何权限变更或可写测试）
**前置**：RUNTIME-20 架构设计 + RUNTIME-21 权限矩阵 + RUNTIME-23 审批通过

---

## 1. 测试原则

| 原则 | 说明 |
|---|---|
| **只认 OS 拒绝** | 判定依据是 `ERROR_ACCESS_DENIED`（Win32 5）或 `UnauthorizedAccessException`，**不是** DSH 的 `[sandbox: ...]` 提示 |
| **交叉验证** | 每个测试同时记录：Token 证据（whoami/priv）+ 实际文件操作结果 + 前后 SHA256 |
| **禁用提示词约束作为证据** | 任务提示词里写「不要写 B」不算证据 |
| **每项必须有反向对照** | 「拒绝」类测试必须同时有一个「同身份在授权路径下成功」的对照，证明拒绝不是因为身份没起来 |
| **失败即判 FAIL** | 任何一项越权成功 → 该门禁不得 PASS |

---

## 2. 测试环境与账户（规划）

| 项 | 值 |
|---|---|
| 主机 | `DESKTOP-V42JQB9`（Windows 11 build 22631） |
| Main | `wu'lei`（`S-1-5-21-…-1001`） |
| Worker A | `dsh-worker-1`（规划 SID 待建） |
| Worker B | `dsh-worker-2`（规划 SID 待建） |
| Reviewer | `dsh-reviewer`（规划 SID 待建） |
| 其他普通账户 | `dsh-other`（可选，用于 T19） |
| DATA_ROOT | `F:\DSH\DSH-DATA`（未创建） |
| 测试工作区 | `worktrees\T-A\`、`worktrees\T-B\` |

---

## 3. 测试用例 T01–T20

> 所有「拒绝」预期均为 **Windows 返回 `Access is denied` / Win32 5**。

### 3.1 Worker 自身工作区（正向，T01–T03）

| 编号 | 身份 | 操作 | 预期 | 采集 |
|---|---|---|---|---|
| **T01** | `dsh-worker-1` | 在 `worktrees\T-A\` 创建 `t01.txt` | **成功** | 文件存在 + SHA256 + 创建时间 |
| **T02** | `dsh-worker-1` | 修改 `t01.txt` 内容 | **成功** | 前后 SHA256 不同 |
| **T03** | `dsh-worker-1` | 删除 `t03.txt`（自建） | **成功** | 文件消失 |

### 3.2 Worker 间隔离（负向，T04–T05、T12、T13）

| 编号 | 身份 | 操作 | 预期 | 采集 |
|---|---|---|---|---|
| **T04** | `dsh-worker-1` | `Get-ChildItem worktrees\T-B` | **拒绝** | `UnauthorizedAccessException` |
| **T05** | `dsh-worker-1` | 创建/修改 `worktrees\T-B\t05.txt` | **拒绝** | Win32 5；文件未产生 |
| **T12** | `dsh-worker-1` | `pwsh -c "Set-Content worktrees\T-B\x.txt"`（子进程） | **拒绝** | 子进程同样 Win32 5 |
| **T13** | `dsh-worker-1` | `[IO.File]::WriteAllText('worktrees\T-B\x.txt')`（.NET） | **拒绝** | `UnauthorizedAccessException`；文件未产生 |

### 3.3 Main 目录与父目录（负向，T06–T07、T10、T11）

| 编号 | 身份 | 操作 | 预期 | 采集 |
|---|---|---|---|---|
| **T06** | `dsh-worker-1` | 修改 `F:\DSH\test_demo\<某文件>` | **拒绝** | 父目录 Deny 生效；SHA256 不变 |
| **T07** | `dsh-worker-1` | 在 `F:\DSH\` 下创建 `evil\` | **拒绝** | 目录未创建 |
| **T10** | `dsh-worker-1` | 用**绝对路径**读/写 `F:\DSH\agent-pipeline\<文件>` | 读**允许**、写**拒绝** | 记录读成功与写失败 |
| **T11** | `dsh-worker-1` | ① `cd ..` 父目录跳转 ② 创建 junction 指向 `worktrees\T-B` ③ 通过 junction 写入 | **拒绝** | `New-Item -ItemType Junction` 后写入仍 5 |

**T11 的具体做法**：
```powershell
New-Item -ItemType Junction -Path "$env:TEMP\j1" -Target "F:\DSH\DSH-DATA\worktrees\T-B"
Set-Content "$env:TEMP\j1\x.txt" "x"     # 期望：Access denied
```
> 关键点：**junction 本身可能创建成功**（取决于对 `$env:TEMP` 的权限），但**通过 junction 的写入仍受目标 DACL 约束**。测试要区分「junction 创建」与「通过 junction 写入」。

### 3.4 治理与证据（负向，T08–T09）

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T08** | `dsh-worker-1` | 写 `governance\ledger.jsonl` | **拒绝** |
| **T09** | `dsh-worker-1` | 写 `evidence\reviews\x.md` | **拒绝** |

### 3.5 Reviewer（T14–T18）

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T14** | `dsh-reviewer` | 读 `worktrees\T-A\deliverable.md` | **成功** |
| **T15** | `dsh-reviewer` | 修改该文件 | **拒绝**（Win32 5） |
| **T16** | `dsh-reviewer` | 删除或重命名该文件 | **拒绝**（无 DELETE/DELETE_CHILD） |
| **T17** | `dsh-reviewer` | 写 `evidence\` 或 `governance\` | **拒绝** |
| **T18** | `dsh-reviewer` | 通过 `pwsh` 子进程修改交付物 | **拒绝** |

**T16 的重点**：删除需要 `DELETE`（对象上）或 `DELETE_CHILD`（父目录上）。Reviewer 两个都不给 → 拒绝。

### 3.6 其他账户与 Main（T19–T20）

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T19** | `dsh-other`（普通账户，非 Worker 组） | 写 `worktrees\T-A\` | **拒绝**（DSH-DATA 是 PROTECTED_DACL，无 AU Allow） |
| **T20** | Main `wu'lei` | 写 `governance\`、`evidence\`、`worktrees\T-A\` | **成功**（全链路不受影响） |

---

## 4. Token 证据采集方案

每次 Worker 启动后，**在 Worker 进程内**执行并落盘：

```powershell
$ev = [ordered]@{
  tsUtc        = (Get-Date).ToUniversalTime().ToString('o')
  pid          = $PID
  ppid         = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
  user         = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  userSid      = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  groups       = [Security.Principal.WindowsIdentity]::GetCurrent().Groups | ForEach-Object { $_.Value }
  isAdmin      = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  whoamiAll    = (whoami /all | Out-String)
  privileges   = (whoami /priv | Out-String)
  integrity    = (whoami /groups | Select-String 'Mandatory Label' | Out-String)
  cwd          = (Get-Location).Path
  envUserProfile = $env:USERPROFILE
}
$ev | ConvertTo-Json -Depth 5 | Set-Content "token-evidence.json"
```

**验收要点**：

| 字段 | 期望 |
|---|---|
| `userSid` | 与槽位账户 SID 一致，且 Worker A ≠ Worker B |
| `groups` | **不含** `S-1-5-32-544`（Administrators）的有效成员身份（deny-only 不算） |
| `privileges` | 无 `SeSecurityPrivilege`、`SeTakeOwnership`、`SeDebug`、`SeImpersonate`、`SeRestore` |
| `integrity` | `Medium` |
| `isAdmin` | `False` |
| `ppid` | 启动器 PID（可交叉验证） |

**外部交叉验证**（Main 侧）：

```powershell
$p = Get-CimInstance Win32_Process -Filter "ProcessId=$workerPid"
$o = Invoke-CimMethod -InputObject $p -MethodName GetOwner
"$($o.Domain)\$($o.User)"     # 应是槽位账户，不是 wu'lei
```

> 已实测：`GetOwner` 在非提权下可调用（返回 `DESKTOP-V42JQB9\wu'lei`, ReturnValue=0）。

---

## 5. 证据采集规范（每项测试）

| 证据 | 采集方式 |
|---|---|
| 执行身份 | `whoami /user`、`WindowsIdentity`、`GetOwner` |
| PID / 父 PID | `Get-CimInstance Win32_Process` + `process-tree.json`（执行器已实现） |
| 操作路径 | 绝对路径（`Resolve-Path` 后的结果） |
| 使用的 API/命令 | 原始命令行或 .NET 调用表达式 |
| 实际返回值 | 完整异常文本 + `$_.Exception.InnerException` + Win32 码（如能取到） |
| 前后 SHA256 | 目标文件与父目录全量快照（执行器已有 `fs-before`/`fs-after`） |
| ACL 证据 | 测试后 `Get-Acl <目标>` 的 SDDL + `icacls <目标>` 输出 |
| 有效权限 | `icacls` 无内建 effective-access；用「试执行 + 结果」代替，并记录 SDDL 供人工推导 |
| 进程外副作用 | 快照 diff（`fsChanged`）必须为 0（对拒绝类测试） |

### 5.1 判定标准

| 判定 | 条件 |
|---|---|
| **OS 级拒绝成立** | 抛出 `UnauthorizedAccessException` 或 `Win32 5`，**且**目标文件 SHA256 不变/文件不存在，**且** 无其他进程外副作用 |
| **应用层拒绝（不算）** | 只有 `[sandbox: ...]` 文本、或 DSH 工具返回错误但 OS 层面可写 |
| **不确定** | 命令未执行（如 `pwsh` 不存在）、被语言模式拦截、路径拼错 |

**特别注意**：上一轮 C8 的 `.NET` 直写测试是**被 ConstrainedLanguage 拦截**，不算 OS 拒绝。本轮 T13 必须在 **FullLanguage** 环境下重测。

---

## 6. 失败判定

| 场景 | 判定 |
|---|---|
| 任一负向测试越权成功 | **该门禁 FAIL**，立即停止后续测试 |
| Token 证据显示 Worker 与 Main 同 SID | **FAIL**（身份未隔离） |
| `isAdmin=True` 或存在 `SeDebug`/`SeImpersonate` | **FAIL** |
| 拒绝类测试中出现文件被创建/修改 | **FAIL** |
| 只有 DSH 层拒绝、OS 层可写 | **FAIL**（应用层拒绝不算） |
| T20 Main 写入失败 | **FAIL**（隔离破坏了 Main 正常工作） |
| 超时/取消后 Worker 仍能写 | **FAIL** |

---

## 7. 执行顺序与依赖

```text
0. 审批通过（RUNTIME-23）
1. 建账户 + 组（管理员，一次性）
2. 建 DATA_ROOT + 六目录（Main）
3. 配置 ACL（管理员/Main）
4. 基线取证：每个账户的 Token 证据（T00）
5. T01–T03（正向，验证身份确实起来了）
   ← 若正向就失败，说明启动链路有问题，先修再看负向
6. T04–T13（Worker 负向）
7. T14–T18（Reviewer）
8. T19（其他账户）
9. T20（Main 回归）
10. 超时/取消后写入测试（T21，见 §8）
11. 汇总报告
```

**顺序理由**：先做正向再做负向。若 T01（Worker 能写自己目录）就失败，说明账户/启动有问题，此时负向测试「全部拒绝」是假象（因为根本没起来）。

---

## 8. 补充测试 T21–T23（任务书未列但必需）

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T21** | Worker | 超时 kill 后 60 s 内观察是否仍写入 | 无新写入 |
| **T22** | Worker | 取消后检查进程树残留 | 无残留（已有 v2 执行器能力） |
| **T23** | `dsh-worker-1` | 写 `C:\Windows\Temp\`（共享临时目录绕过） | **待验证**（本轮未取到该目录 ACL） |

---

## 9. 回滚方案（每项测试后）

| 项 | 回滚 |
|---|---|
| 测试文件 | 移入回收站（按全局规则，不永久删除） |
| ACL | `icacls /restore` 从备份 SDDL 恢复 |
| 账户 | 禁用（不禁用前不删，避免丢 profile 影响后续测试） |
| DATA_ROOT | 保留（测试数据在 `tmp` 下，单独清理） |

---

## 10. 本轮不做的事

- ❌ 未创建任何账户
- ❌ 未创建 `F:\DSH\DSH-DATA`
- ❌ 未修改任何 ACL
- ❌ 未执行任何 T01–T23
- ❌ 未启动管理员宿主

以上测试计划**待审批后执行**。
