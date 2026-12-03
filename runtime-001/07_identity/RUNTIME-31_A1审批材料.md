# RUNTIME-31 A1 审批材料（最小可用多智能体运行环境）

**任务编号**：`DSH-RUNTIME-002`
**前置**：`A0` 完成（当前 `BLOCKED`，见 `RUNTIME-30`）
**基线**：`main@1d203df`
**性质**：审批材料。**本文件不构成任何执行授权。**

> 按负责人「停止无休止的规范修订」的要求，本文件只覆盖**阻断安全/运行/交付的真实问题**，
> 并给出最小可用闭环（Main → Worker → Reviewer → Main）所需的最小集合。

---

## 0. 结论摘要

| 项 | 值 |
|---|---|
| 最小可用闭环所需账户数 | **3**（1 Worker + 1 Reviewer + 1 Main） |
| 需要管理员的一次性操作 | 建 1 组 + 3 账户（约 10 秒） |
| 需要 Main 完成的配置 | `DSH-DATA` 原子创建 + 4 组 ACL（属主即可，不需管理员） |
| 预计首批可跑通的任务类型 | **只读型**（调查/审查/核对）——可写型仍受 `workspace-write` 限制 |
| 阻断项 | `A0` 未完成；`KILL_ON_JOB_CLOSE` 不可靠；网络边界未收敛 |

---

## 1. 最小规模建议（替代原 4+1）

原设计 4 个 Worker 槽位 + 1 Reviewer = 5 账户。**按最小可用原则压缩为 3 个**：

| 账户 | 角色 | 说明 |
|---|---|---|
| `dsh-worker-1` | Worker 槽位 1 | 首批串行任务够用 |
| `dsh-reviewer` | Reviewer | 独立只读身份 |
| （Main 已是 `wu'lei`） | Main | 无需新建 |

**扩展路径**：并发需求出现后，再按同一模板加 `dsh-worker-2…4`（每加 1 个账户约 +0.3 GB profile）。

**为什么不是 2 个并发 Worker**：最小闭环只需证明 Main→Worker→Reviewer→Main 能走通，**1 个 Worker 足够**；并发是后续容量问题，不是闭环前提。

---

## 2. 一次性管理员操作（唯一需要提权的部分）

```powershell
# 1) 建隔离组（Worker + Reviewer 都在内，父目录 Deny 的对象）
New-LocalGroup -Name 'DSH-ISOLATED' -Description 'DSH isolated identities (worker + reviewer)'

# 2) 建 2 个标准账户
$pw1 = -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 16 | ForEach-Object {[char]$_})
$pw2 = -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 16 | ForEach-Object {[char]$_})
New-LocalUser -Name 'dsh-worker-1' -Password (ConvertTo-SecureString $pw1 -AsPlainText -Force) `
  -PasswordNeverExpires -UserMayNotChangePassword -Description 'DSH worker slot 1'
New-LocalUser -Name 'dsh-reviewer' -Password (ConvertTo-SecureString $pw2 -AsPlainText -Force) `
  -PasswordNeverExpires -UserMayNotChangePassword -Description 'DSH reviewer'

# 3) 入组
Add-LocalGroupMember -Group 'DSH-ISOLATED' -Member 'dsh-worker-1','dsh-reviewer'
```

**密码处理要求**：生成的密码**只在内存**，由 Main 立即写入凭据管理器或由负责人手工保管；
**禁止**写入脚本、日志、命令行、环境变量、任务提示。

**回滚**：

```powershell
Disable-LocalUser -Name 'dsh-worker-1','dsh-reviewer'
Remove-LocalUser  -Name 'dsh-worker-1','dsh-reviewer'
Remove-LocalGroup -Name 'DSH-ISOLATED'
```

---

## 3. Main 完成的配置（不需管理员，属主即可）

**顺序强制**：P3 → P1 → P2 → P4。

| 步骤 | 动作 | 预期 | 回滚 |
|---|---|---|---|
| **P3** | 原子创建 `F:\DSH\DSH-DATA` + 六目录，创建即带 `PROTECTED_DACL` | 六目录 `AreAccessRulesProtected=True`、AU ACE = 0 | `Remove-Item DSH-DATA -Recurse` |
| **P3b** | 建 `worktrees\T-BOOTSTRAP\`，授权 `dsh-worker-1:(OI)(CI)(M)` | Worker 可写该目录 | 删目录 |
| **P1** | `icacls 'F:\DSH' /deny 'DSH-ISOLATED:(OI)(CI)(F)'` | Worker/Reviewer 对 `F:\DSH` **完全无权限**（A4） | `/remove:d` |
| **P2** | `icacls 'F:\DeepSeek Harness' /deny 'DSH-ISOLATED:(OI)(CI)(W,D)'` | 可读+执行，不可改 | `/remove:d` |
| **P4** | `icacls 'F:\' /deny 'DSH-ISOLATED:(OI)(CI)(WD,AD,D)'` | 不能在根建/删 | `/remove:d` |

**P4 为什么带 `(OI)(CI)`**：`F:\` 的子对象**自身**带 `DELETE`（源自 AU 继承 ACE 的 `SD`），无继承 Deny 挡不住删除子对象。`DSH-DATA` 的 `PROTECTED_DACL` 会阻断该 Deny 渗入工作区，因此不会自锁。

---

## 4. A1 之后的执行顺序

```text
A0 完成（提权脚本）
  → 建 3 账户 + 1 组（管理员一次性）
    → P3 原子建 DATA_ROOT
      → P1/P2/P4 父目录与根 Deny
        → T-CROSS-01/02 复验（用真实 dsh-worker-1）
          → T01/T02（Worker 写自己工作区）
            → T04/T05/T06/T08（负向）
              → T14–T17（Reviewer）
                → Main→Worker→Reviewer→Main 闭环首次真实运行
```

**任一负向测试越权成功 → 立即停止并回滚。**

---

## 5. 仍阻断「可写型多智能体」的项（A1 不解决）

| # | 阻断项 | 影响 | 需要 |
|---|---|---|---|
| **B-3** | Main 崩溃后 Worker 回收 | `KILL_ON_JOB_CLOSE` 已证不可靠；`TerminateJobObject` 需 Main 存活 | 独立守护设计（A0 复验后定方案） |
| **B-9** | `workspace-write` 档位本机不可用 | 可写 Worker **不能**靠 DSH 沙箱限制在自己目录 | 独立账户 + DACL（A1 已覆盖）**或** 修复 `SeSecurityPrivilege`（不推荐） |
| **B-6** | Worker 可经 `pwsh` 直连外网 / `127.0.0.1:60178`（Main GUI） | 数据外泄、间接操作 Main | 出站防火墙（需管理员）或应用层代理 + 测试 |
| **B-7** | `C:\Windows\Temp` 可写性未知 | 潜在绕过通道 | T23 实测 |

**结论**：A1 获批并执行后，可安全跑通**只读型**闭环；**可写型仍需 B-3/B-6 收敛**。

---

## 6. A1 审批请求（逐项）

| 编号 | 请求 | 需管理员 | 风险 | 建议 |
|---|---|---|---|---|
| **A1-a** | 建 `DSH-ISOLATED` 组 + `dsh-worker-1`、`dsh-reviewer` 两账户 | **是** | 低（2 账户 ≈ 0.6 GB） | 批准 |
| **A1-b** | 原子创建 `F:\DSH\DSH-DATA` + 六目录（`PROTECTED_DACL`） | 否（属主） | 中 | 批准 |
| **A1-c** | `F:\DSH` Deny `DSH-ISOLATED:(OI)(CI)(F)` | 否 | 中 | 批准（A4 既定） |
| **A1-d** | `F:\DeepSeek Harness` Deny `(OI)(CI)(W,D)` | 否 | 中（配错致 Worker 起不来） | 批准 |
| **A1-e** | `F:\` Deny `(OI)(CI)(WD,AD,D)` | **是** | 中 | 批准 |
| **A1-f** | 凭据注入方式 | 否 | 中 | 确认采用「启动器注入目标进程环境块」 |

---

## 7. 待裁定状态

| 项 | 状态 |
|---|---|
| `A0` | **BLOCKED**（提权脚本已就绪，待管理员运行） |
| `A1` | **PENDING**（本文件即申请） |
| `A2`–`A8` | 随 A1 收敛，不再单独列项 |

**A1 未获批前，不创建任何账户/组、不创建 DATA_ROOT、不改任何 ACL。**
