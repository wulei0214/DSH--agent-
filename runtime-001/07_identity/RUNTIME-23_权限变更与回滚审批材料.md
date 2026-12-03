# RUNTIME-23 权限变更与回滚审批材料

**任务编号**：`DSH-RUNTIME-002`
**性质**：**审批材料**。本轮未执行任何一项变更。
**基线**：`main@7fee7b8`

---

## 1. 需要管理员批准的变更总表

| 编号 | 变更 | 目标 | 需要权限 | 影响面 | 可逆性 | 风险 |
|---|---|---|---|---|---|---|
| **C-01** | 创建本地组 `DSH-WORKERS` | 本机 | 管理员 | 新组，不影响现有 | 删组即回滚 | 低 |
| **C-02** | 创建 4 个标准账户 `dsh-worker-1…4` | 本机 | 管理员 | 每账户首次登录建 `C:\Users\dsh-worker-N` | 停用/删除 | 低-中 |
| **C-03** | 创建 1 个标准账户 `dsh-reviewer` | 本机 | 管理员 | 同上 | 停用/删除 | 低 |
| **C-04** | 5 个账户加入 `DSH-WORKERS`（Reviewer 除外） | 本机 | 管理员 | — | 移出组 | 低 |
| **C-05** | `F:\DSH` 追加 Deny ACE | `F:\DSH` | 属主（当前用户即可，**不需管理员**） | 仅 DSH-WORKERS | 删 ACE | **中**：若写错会影响 Worker 自身工作区 |
| **C-06** | `F:\DeepSeek Harness` 追加 Deny ACE | DSH 安装目录 | 属主（当前用户） | 仅 DSH-WORKERS | 删 ACE | **中**：若写错导致 Worker 无法启动 DSH |
| **C-07** | 创建 `F:\DSH\DSH-DATA` + 六目录 | F 盘 | 属主（当前用户） | 新目录 | 删目录 | 低 |
| **C-08** | `DSH-DATA` 及各子目录设 `PROTECTED_DACL` + 显式 ACE | DATA_ROOT | 属主（当前用户） | 仅 DSH 数据 | 恢复 SDDL | **中**：配错会导致 Worker 写不了自己目录 |
| **C-09** | 建凭据（`CredWrite`） | 凭据管理器 | 当前用户 | 本机凭据库 | `CredDelete` | 低-中 |
| **C-10** | （可选）`F:\` 根 Deny ACE | F 盘根 | 属主不是当前用户（SYSTEM）→ **需管理员** | 全盘所有用户 | 删 ACE | **高** |

**关键区分**：

- **C-01…C-04 必须管理员**（建账户/组）。
- **C-05…C-08 不需要管理员**：当前用户是 `F:\DSH`、`F:\DeepSeek Harness`、`F:\DSH\DSH-DATA` 的属主，属主隐含 `WRITE_DAC`。这是本方案成本低的原因。
- **C-10 需要管理员且风险高**（`F:\` 属主是 SYSTEM），**建议不做**，接受残余风险。

---

## 2. 每项变更的详细方案

### 2.1 C-01/C-04：组与成员

```powershell
# 创建（管理员）
New-LocalGroup -Name 'DSH-WORKERS' -Description 'DSH isolated worker accounts'
Add-LocalGroupMember -Group 'DSH-WORKERS' -Member 'dsh-worker-1','dsh-worker-2','dsh-worker-3','dsh-worker-4'

# 回滚
Remove-LocalGroup -Name 'DSH-WORKERS'      # 组成员关系随组删除
```

**注意**：`dsh-reviewer` **不加入**该组（否则会被父目录 Deny 连带影响）。

### 2.2 C-02/C-03：账户

```powershell
# 创建（管理员）—— 密码随机生成，仅写入凭据管理器
$pw = -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 32 | ForEach-Object {[char]$_})
$sec = ConvertTo-SecureString $pw -AsPlainText -Force
New-LocalUser -Name 'dsh-worker-1' -Password $sec -PasswordNeverExpires `
  -UserMayNotChangePassword -Description 'DSH worker slot 1'
# 依次创建 dsh-worker-2..4、dsh-reviewer

# 回滚
Disable-LocalUser -Name 'dsh-worker-1'     # 先禁用
Remove-LocalUser  -Name 'dsh-worker-1'     # 确认无用后删除
```

**副作用（必须在审批时知情）**：

| 副作用 | 说明 |
|---|---|
| `C:\Users\dsh-worker-N` | 首次登录自动创建，约 100–300 MB/账户 |
| 用户配置文件服务启动 | 需要 `User Profile Service`（默认已运行） |
| 5 个账户 × 4 槽位 | 磁盘约 0.5–1.5 GB |
| 登录审计 | 每次 Worker 启动会在安全日志留下登录事件（4624） |

**替代（若不愿建 5 个账户）**：只建 2 个（`dsh-worker-1`、`dsh-worker-2`）+ 1 个 `dsh-reviewer`，并发上限降为 2。**这是可协商的**。

### 2.3 C-05：`F:\DSH` 的 Deny ACE

```powershell
# 备份（必须第一步）
$bak = "$env:USERPROFILE\dsh-acl-backup"
New-Item -ItemType Directory -Force -Path $bak | Out-Null
icacls 'F:\DSH' /save "$bak\DSH.acl" /t /c
(Get-Acl 'F:\DSH').Sddl | Set-Content "$bak\DSH.sddl.txt"

# 变更
icacls 'F:\DSH' /deny 'DSH-WORKERS:(OI)(CI)(W,D)'

# 回滚
icacls 'F:\DSH' /remove:d 'DSH-WORKERS'
# 或整体恢复
icacls 'F:\' /restore "$bak\DSH.acl"
```

**风险**：`(OI)(CI)(W,D)` 会继承到 `DSH-DATA`——但 `DSH-DATA` 的子目录设了 `PROTECTED_DACL`，继承被阻断。**若 C-08 未先做，Worker 将无法写自己的工作区**。

**执行顺序强制**：**C-07 → C-08 → C-05/C-06**。先建好受保护的数据区，再给父目录加 Deny。

### 2.4 C-06：DSH 安装目录 Deny

```powershell
icacls 'F:\DSH' /save "$bak\DSH.acl" /t /c       # 已在上一步做
icacls 'F:\DeepSeek Harness' /save "$bak\Harness.acl" /t /c
(Get-Acl 'F:\DeepSeek Harness').Sddl | Set-Content "$bak\Harness.sddl.txt"

icacls 'F:\DeepSeek Harness' /deny 'DSH-WORKERS:(OI)(CI)(W,D)'

# 回滚
icacls 'F:\DeepSeek Harness' /remove:d 'DSH-WORKERS'
```

**为什么这条是必须的**：DSH 可执行文件与 `app.asar` 当前对 AU 可写 → Worker 可篡改 DSH → 下次 Main 启动即以 Main 身份执行恶意代码。**这是提权通道，不是理论风险。**

**副作用检查**：加 Deny 后**必须验证 Worker 仍能启动 DSH**（读+执行未被 Deny，只 Deny 了 W/D）。测试方法：以一个槽位账户跑 `dsh --help`，应正常输出。

### 2.5 C-07：DATA_ROOT 与六目录

```powershell
$root='F:\DSH\DSH-DATA'
New-Item -ItemType Directory -Force -Path $root | Out-Null
foreach($d in 'governance','evidence','worktrees','logs','tmp','cache'){
  New-Item -ItemType Directory -Force -Path "$root\$d" | Out-Null
}
```

**注意**：此时新目录会**继承 `F:\DSH` 的 AU Modify**，所以下一步必须立刻收紧。

### 2.6 C-08：`PROTECTED_DACL` + 显式 ACE

```powershell
# 以 DSH-DATA 为例
$acl = Get-Acl $root
$acl.SetAccessRuleProtection($true, $false)      # 阻断继承
# 清空并从零构建会更安全：
$acl = New-Object System.Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
  'DESKTOP-V42JQB9\wu''lei','FullControl','ContainerInherit,ObjectInherit','None','Allow')))
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
  'NT AUTHORITY\SYSTEM','FullControl','ContainerInherit,ObjectInherit','None','Allow')))
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
  'BUILTIN\Administrators','FullControl','ContainerInherit,ObjectInherit','None','Allow')))
Set-Acl -Path $root -AclObject $acl
```

**关键检查**：设置后 `(Get-Acl $root).Access | Where-Object {$_.IdentityReference -like '*Authenticated Users*'}` 必须为**空**。

### 2.7 C-09：凭据

```powershell
# 用 cmdkey 或 CredWrite；密码不落盘、不进日志
cmdkey /generic:DSH-WORKER-1 /user:DESKTOP-V42JQB9\dsh-worker-1 /pass:<随机密码>

# 回滚
cmdkey /delete:DSH-WORKER-1
```

**风险**：`cmdkey /pass:` 会把密码放在命令行（可被同机进程看到）。**更安全的做法**是用 `CredWrite` API 从 `SecureString` 写入。**这需要在实施时二选一，并在报告中说明选择了哪种及原因。**

---

## 3. 变更前备份清单

| 项 | 备份内容 | 位置 |
|---|---|---|
| `F:\DSH` ACL | `icacls /save` + SDDL 文本 | `%USERPROFILE%\dsh-acl-backup\DSH.*` |
| `F:\DeepSeek Harness` ACL | 同上 | `%USERPROFILE%\dsh-acl-backup\Harness.*` |
| `F:\DSH` 现有子目录 ACL | `icacls /save /t`（递归） | 同上 |
| 账户现状 | `net localgroup` / `Get-LocalUser` 输出 | 同上 |
| 组现状 | `Get-LocalGroup` 输出 | 同上 |

**SDDL 文本是最终保险**：即使 `icacls /restore` 失败，也能用 `Set-Acl` 逐字恢复。

---

## 4. 回滚优先级

| 顺序 | 动作 | 目的 |
|---|---|---|
| 1 | 停用所有 Worker 进程（`taskkill /T /F`） | 防止运行中的 Worker 继续写 |
| 2 | `icacls /remove:d` 撤销 Deny ACE | 恢复父目录可写性 |
| 3 | 恢复 DATA_ROOT SDDL | 恢复数据区权限 |
| 4 | 禁用账户 | 停止身份使用 |
| 5 | 删除凭据 | 清理 |
| 6 | 删除组 | 清理 |
| 7 | （可选）删除 DATA_ROOT | 需要负责人确认后 |

---

## 5. 风险与审批点

| 风险 | 严重性 | 缓解 | 审批点 |
|---|---|---|---|
| **C-06 配错导致 Worker 无法启动 DSH** | 高 | 先以最小范围测试（单个账户、单个目录），验证 `dsh --help` 正常 | 需负责人确认允许「试错」 |
| **C-08 配错导致 Worker 写不了自己工作区** | 中 | 先在一级子目录试，验证后再递归 | — |
| **C-05 Deny 继承到 DSH-DATA** | 中 | 强制顺序 C-07→C-08→C-05 | — |
| **账户密码泄露** | 高 | 随机 32 位、只在凭据管理器、不进命令行/日志 | 需明确 C-09 的实现方式 |
| **账户 profile 占用磁盘** | 低 | 5 账户约 0.5–1.5 GB | 知情即可 |
| **C-10 改 `F:\` 根** | 高 | **建议不做**，接受残余风险 | 需明确裁定 |
| **Worker 可读 `F:\DSH` 下的治理材料** | 中 | Deny 只挡 W/D，读仍允许。若要连读也挡，需改为 `(OI)(CI)(W,D,R)` 或 `(F)` | 需裁定「读」是否也要禁止 |

**关于最后一条**：本次设计只 Deny 了写和删，**Worker 仍可读** `F:\DSH\test_demo` 下的治理材料。如果要求「Worker 完全不可见」，需要 Deny 全部权限——但那会连 `F:\DSH` 的**遍历**也挡掉，导致 Worker 无法走到 `DSH-DATA`（除非单独给遍历权）。这是一个需要负责人明确的安全强度选择。

---

## 6. 管理员操作清单（一次性）

| 步骤 | 命令 | 预计耗时 |
|---|---|---|
| 1 | 创建 `DSH-WORKERS` 组 | < 1 s |
| 2 | 创建 4 个 worker 账户 + 1 个 reviewer 账户 | ~5 s |
| 3 | 4 个 worker 加入组 | ~2 s |
| 4 | （可选）`dsh-other` 测试账户 | ~2 s |

**其余全部由 Main（当前用户，属主）完成**，不需要管理员。

---

## 7. 请负责人裁定的事项

| # | 裁定项 | 选项 |
|---|---|---|
| **A1** | 是否批准创建账户与组（C-01…C-04） | 批准 / 不批准 / 减到 2 个 worker |
| **A2** | 是否批准父目录 Deny（C-05/C-06） | 批准 / 只批 C-06 / 都不批 |
| **A3** | 是否批准 DATA_ROOT 创建与 ACL（C-07/C-08） | 批准 / 暂缓 |
| **A4** | Worker 对 `F:\DSH` 是「只读」还是「完全不可见」 | 只读 / 不可见（需额外设计遍历权） |
| **A5** | 是否改 `F:\` 根 ACL（C-10） | 不改（推荐）/ 改 |
| **A6** | 凭据写入方式（`cmdkey` 还是 `CredWrite`） | 推荐 `CredWrite` |
| **A7** | 是否接受账户 profile 磁盘占用 | 接受 / 调整账户数 |
