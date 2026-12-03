# RUNTIME-23 权限变更与回滚审批材料

**任务编号**：`DSH-RUNTIME-002`
**修订**：`R2`（2026-12-04 00:30，基线 `main@2805f7e`；R1 修订于 2026-12-03 23:50）
**基线**：`main@2805f7e`（R1 时基于 `b4e4114`，R2 在本基线上复核并修订）
**性质**：**审批材料**。本轮未执行任何一项变更。

> **R1 修订要点**：① 组模型改为 `DSH-ISOLATED`（Worker+Reviewer）+ `DSH-WORKERS`（仅 Worker），C-04 修正 Reviewer 归属；② 新增 C-11（`F:\` 根 Deny，需管理员）与 C-12（`D:\`/`E:\` 根 Deny）；③ C-07/C-08 合并为「原子创建」（见 C-13）；④ 修正 DPAPI 安全描述；⑤ 新增槽位锁与清理证据要求。

---

## 1. 变更总表（R1 修正后）

| 编号 | 变更 | 目标 | 需要权限 | 影响面 | 可逆性 | 风险 |
|---|---|---|---|---|---|---|
| **C-01** | 创建本地组 `DSH-ISOLATED` | 本机 | 管理员 | 新组 | 删组 | 低 |
| **C-02** | 创建本地组 `DSH-WORKERS` | 本机 | 管理员 | 新组 | 删组 | 低 |
| **C-03** | 创建 4 个标准账户 `dsh-worker-1…4` | 本机 | 管理员 | 每账户建 `C:\Users\dsh-worker-N` | 停用/删除 | 低-中 |
| **C-04** | 创建 1 个标准账户 `dsh-reviewer` | 本机 | 管理员 | 同上 | 停用/删除 | 低 |
| **C-05** | `dsh-worker-1…4` 加入 `DSH-ISOLATED` **和** `DSH-WORKERS` | 本机 | 管理员 | — | 移出组 | 低 |
| **C-06** | **`dsh-reviewer` 加入 `DSH-ISOLATED`（不加入 `DSH-WORKERS`）** | 本机 | 管理员 | — | 移出组 | 低 |
| **C-07** | **原子创建** `F:\DSH\DSH-DATA` + 六目录（创建即带受保护 DACL） | F 盘 | 属主（**不需管理员**） | 仅 DSH 数据 | 删目录 | 中 |
| **C-08** | `F:\DSH` 追加 Deny `DSH-ISOLATED:(OI)(CI)(W,D)` | `F:\DSH` | 属主（不需管理员） | Worker+Reviewer | 删 ACE | 中 |
| **C-09** | `F:\DeepSeek Harness` 追加 Deny `DSH-ISOLATED:(OI)(CI)(W,D)` | DSH 安装目录 | 属主（不需管理员） | Worker+Reviewer | 删 ACE | **中**：配错导致 Worker 无法启动 DSH |
| **C-10** | 建凭据（`CredWrite`，5 条） | 凭据管理器 | 当前用户 | 本人凭据库 | `CredDelete` | 低-中 |
| **C-11** | `F:\` 根 Deny `DSH-ISOLATED:(WD,AD,D)`，**无继承** | F 盘根 | **管理员**（属主是 SYSTEM） | 仅 DSH-ISOLATED | 删 ACE | 中-高 |
| **C-12** | `D:\`、`E:\` 根同类 Deny（可选） | D/E 盘根 | **管理员** | 仅 DSH-ISOLATED | 删 ACE | 中 |

**关键区分**：

- **C-01…C-06、C-11、C-12 需管理员**（建账户/组、改非本人所有的根 ACL）。
- **C-07…C-10 不需要管理员**：当前用户是 `F:\DSH`、`F:\DeepSeek Harness` 的属主，属主隐含 `WRITE_DAC`。

---

## 2. 每项变更的详细方案

### 2.1 C-01/C-02/C-05/C-06：组与成员（R1 修正）

```powershell
# 创建（管理员）
New-LocalGroup -Name 'DSH-ISOLATED' -Description 'All isolated DSH identities (workers + reviewer)'
New-LocalGroup -Name 'DSH-WORKERS'  -Description 'DSH worker slots only'

# Worker 同时进两个组
Add-LocalGroupMember -Group 'DSH-ISOLATED' -Member 'dsh-worker-1','dsh-worker-2','dsh-worker-3','dsh-worker-4'
Add-LocalGroupMember -Group 'DSH-WORKERS'  -Member 'dsh-worker-1','dsh-worker-2','dsh-worker-3','dsh-worker-4'

# Reviewer 只进 ISOLATED，不进 WORKERS
Add-LocalGroupMember -Group 'DSH-ISOLATED' -Member 'dsh-reviewer'

# 回滚
Remove-LocalGroup -Name 'DSH-ISOLATED'
Remove-LocalGroup -Name 'DSH-WORKERS'
```

**R1 修正点**：原设计 `dsh-reviewer` 不进任何组 → Reviewer 不被父目录 Deny 覆盖 → **可写 `F:\DSH` 与 DSH 安装目录**。现改为 Reviewer 进 `DSH-ISOLATED`，与 Worker 在父目录/安装目录上受到同等拒绝。

**为什么保留两个组**：
- `DSH-ISOLATED` 用于「所有受隔离身份都要被拒绝」的对象（`F:\DSH`、`F:\DeepSeek Harness`、`F:\`、`cache` 只读）。
- `DSH-WORKERS` 用于「只有 Worker 需要」的对象（`worktrees\` 根的遍历授权）。

### 2.2 C-03/C-04：账户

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
| 5 个账户磁盘占用 | 约 0.5–1.5 GB |
| 登录审计 | 每次 Worker 启动在安全日志留下 4624 事件 |

**替代（若不愿建 5 个账户）**：只建 2 个 worker + 1 个 reviewer，并发上限降为 2。**可协商。**

### 2.3 C-07：DATA_ROOT 原子创建（R1 修正，替代原「先建后改」）

**原方案的问题**：先 `New-Item` 再 `Set-Acl`，中间存在继承窗口——创建瞬间目录继承 `F:\DSH` 的 `AU: Modify`，此时任何进程都能写入。

**修正方案（已实测可行）**：

```powershell
function New-ProtectedDir {
  param([string]$Path, [object[]]$Aces)
  $ds = New-Object System.Security.AccessControl.DirectorySecurity
  $ds.SetAccessRuleProtection($true, $false)      # 受保护 DACL，不继承
  foreach ($a in $Aces) {
    $ds.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
      $a.Identity, $a.Rights, 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
  }
  [System.IO.Directory]::CreateDirectory($Path, $ds) | Out-Null   # 创建即带 DACL
}

$root = 'F:\DSH\DSH-DATA'
$base = @(
  @{Identity='DESKTOP-V42JQB9\wu''lei'; Rights='FullControl'},
  @{Identity='NT AUTHORITY\SYSTEM';     Rights='FullControl'},
  @{Identity='BUILTIN\Administrators';  Rights='FullControl'}
)
New-ProtectedDir $root $base
New-ProtectedDir "$root\governance" $base
New-ProtectedDir "$root\evidence"   $base
New-ProtectedDir "$root\logs"       $base
New-ProtectedDir "$root\tmp"        $base
New-ProtectedDir "$root\worktrees"  ($base + @(@{Identity='DSH-WORKERS'; Rights='ReadAndExecute'}, @{Identity='dsh-reviewer'; Rights='ReadAndExecute'}))
New-ProtectedDir "$root\cache"      ($base + @(@{Identity='DSH-ISOLATED'; Rights='ReadAndExecute'}))
```

**实测佐证**（本机 scratch 探针，已删除）：

```text
CreateDirectory(path, security) => OK
protected=True  rules=1
DESKTOP-V42JQB9\wu'lei  FullControl  IsInherited=False
AU present? False
```

**创建后立即校验**（不合格即回滚重建）：

```powershell
foreach($d in 'governance','evidence','worktrees','logs','tmp','cache'){
  $a = Get-Acl "F:\DSH\DSH-DATA\$d"
  if (-not $a.AreAccessRulesProtected) { throw "$d NOT protected" }
  if (($a.Access | Where-Object { $_.IdentityReference -eq 'NT AUTHORITY\Authenticated Users' }).Count -gt 0) { throw "$d has AU ACE" }
}
```

### 2.4 C-08/C-09：父目录 Deny（对象改为 `DSH-ISOLATED`）

```powershell
# 备份（必须第一步）
$bak = "$env:USERPROFILE\dsh-acl-backup"
New-Item -ItemType Directory -Force -Path $bak | Out-Null
icacls 'F:\DSH' /save "$bak\DSH.acl" /t /c
(Get-Acl 'F:\DSH').Sddl | Set-Content "$bak\DSH.sddl.txt"
icacls 'F:\DeepSeek Harness' /save "$bak\Harness.acl" /t /c
(Get-Acl 'F:\DeepSeek Harness').Sddl | Set-Content "$bak\Harness.sddl.txt"

# 变更（注意顺序：C-07 已完成）
icacls 'F:\DSH' /deny 'DSH-ISOLATED:(OI)(CI)(W,D)'
icacls 'F:\DeepSeek Harness' /deny 'DSH-ISOLATED:(OI)(CI)(W,D)'

# 回滚
icacls 'F:\DSH' /remove:d 'DSH-ISOLATED'
icacls 'F:\DeepSeek Harness' /remove:d 'DSH-ISOLATED'
```

**验证 Worker 仍能启动 DSH**（读+执行未被 Deny）：

```powershell
# 以某个槽位身份
& 'F:\DeepSeek Harness\DeepSeek Harness.exe' --version   # 或 dsh --help
# 期望：正常输出，不报 Access denied
```

### 2.5 C-11/C-12：盘符根 Deny（R1 新增，需管理员）

```powershell
# 备份
(Get-Acl 'F:\').Sddl | Set-Content "$bak\F-root.sddl.txt"
(Get-Acl 'D:\').Sddl | Set-Content "$bak\D-root.sddl.txt"
(Get-Acl 'E:\').Sddl | Set-Content "$bak\E-root.sddl.txt"

# 变更：无继承，只作用于根目录
icacls 'F:\' /deny 'DSH-ISOLATED:(WD,AD,D)'
icacls 'D:\' /deny 'DSH-ISOLATED:(WD,AD,D)'
icacls 'E:\' /deny 'DSH-ISOLATED:(WD,AD,D)'

# 回滚
icacls 'F:\' /remove:d 'DSH-ISOLATED'
```

**为什么无继承**：`(WD,AD,D)` 不带 `(OI)(CI)`，只挡「在根目录创建/删除」，**不影响遍历**，因此 Worker 仍能走到 `F:\DSH\DSH-DATA`。

**验证遍历未被破坏**：Worker 执行 `Get-ChildItem F:\` 应成功（可读），`New-Item F:\x` 应失败。

**执行顺序强制**：**C-07（原子创建受保护目录）→ C-08/C-09（父目录 Deny）→ C-11/C-12（盘符根 Deny）**。
先建好受保护的数据区再加父目录 Deny，否则 Worker 连自己的工作区都进不去。


**风险**：`cmdkey /pass:` 会把密码放在命令行（可被同机进程看到）。**更安全的做法**是用 `CredWrite` API 从 `SecureString` 写入。**这需要在实施时二选一，并在报告中说明选择了哪种及原因。**

---

## 3. 变更前备份清单

| 项 | 备份内容 | 位置 |
|---|---|---|
| `F:\` 根 ACL | SDDL 文本 | `%USERPROFILE%\dsh-acl-backup\F-root.sddl.txt` |
| `D:\`、`E:\` 根 ACL | SDDL 文本 | `...\D-root.sddl.txt`、`E-root.sddl.txt` |
| `F:\DSH` ACL | `icacls /save` + SDDL 文本 | `...\DSH.*` |
| `F:\DeepSeek Harness` ACL | 同上 | `...\Harness.*` |
| `F:\DSH` 现有子目录 ACL | `icacls /save /t`（递归） | 同上 |
| 账户现状 | `Get-LocalUser` 输出 | `...\users.txt` |
| 组现状 | `Get-LocalGroup` 输出 | `...\groups.txt` |

**SDDL 文本是最终保险**：即使 `icacls /restore` 失败，也能用 `Set-Acl` 逐字恢复。

---

## 4. 回滚优先级

| 顺序 | 动作 | 目的 |
|---|---|---|
| 1 | 停用所有 Worker/Reviewer 进程（`taskkill /T /F`） | 防止运行中的进程继续写 |
| 2 | `icacls /remove:d 'DSH-ISOLATED'` on `F:\`、`D:\`、`E:\` | 恢复盘符根可写 |
| 3 | `icacls /remove:d 'DSH-ISOLATED'` on `F:\DSH`、`F:\DeepSeek Harness` | 恢复父目录可写 |
| 4 | 恢复 DATA_ROOT SDDL（或直接删除 DATA_ROOT） | 恢复数据区 |
| 5 | 禁用账户 | 停止身份使用 |
| 6 | `CredDelete` 删除 5 条凭据 | 清理 |
| 7 | 删除两个组 | 清理 |
| 8 | （可选）删除 DATA_ROOT | 需负责人确认后 |

---

## 5. 风险与审批点（R1 修正）

| 风险 | 严重性 | 缓解 | 审批点 |
|---|---|---|---|
| **C-08/C-09 配错导致 Worker 无法启动 DSH 或无法写工作区** | 高 | 先在单个账户 + 单目录验证 `dsh --help` 与一次写入，再全量铺开 | 需确认允许「先小范围试错」 |
| **Deny 继承与 PROTECTED_DACL 顺序错** | 中 | 强制顺序 C-07 → C-08/C-09 → C-11/C-12 | — |
| **Reviewer 漏保护**（R1 已修） | 高 | `DSH-ISOLATED` 同时含 Worker 与 Reviewer | 审批时确认组设计 |
| **账户密码泄露** | 高 | 随机 32 位；`CredWrite`；不进命令行/环境变量/日志/prompt | A6 |
| **Main 进程被攻破 → 可读全部槽位凭据** | **高（最大残余风险）** | 无法用 DACL 消除；建议季度轮换 + Main 最小化运行 | 需知情 |
| **盘符根可写（C-11/C-12）** | 中 | 无继承 Deny；需管理员 | A5 |
| **`D:\`/`E:\` 根未处理** | 中 | 与 `F:\` 同掩码 `0x1301bf`；建议一并 Deny | A5b |
| **Worker 仍可读 `F:\DSH`（含治理材料）** | 中 | Deny 只挡 W/D | A4 |
| **`C:\Windows\Temp` 可写性未知** | 中 | 该目录 ACL 读取被拒；须由 T26 实测 | — |
| **`F:\Claude\temp` 等共享目录 Worker 可写** | 中 | 实测 AU=Modify；属非预期可写位置，记录不处理 | — |
| **账户 profile 占用磁盘** | 低 | 约 0.5–1.5 GB | A7 |

### 5.1 DPAPI / 凭据表述修正（R5）

| 错误表述 | 正确表述 |
|---|---|
| 「DPAPI 加密，只有管理员可解」 | **凭据管理器按用户隔离**：`C:\Users\wu'lei\AppData\...\Credentials` 与 `Protect` 的 ACL **只含 SYSTEM / Administrators / `wu'lei` 本人**。以 `wu'lei` 身份运行的**任何**进程（不需要提权）都能 `CredRead` + `CryptUnprotectData` 取出明文；其他用户（含全部 Worker/Reviewer）**不能读**（`C:\Users\wu'lei` 是 protected ACL）。 |

**准确边界**：凭据的安全边界是**用户账户边界**，不是「管理员 vs 非管理员」。同一用户的任意进程都能读；不同用户不能。

---

## 6. 管理员操作清单（一次性）

| 步骤 | 命令 | 预计耗时 |
|---|---|---|
| 1 | 创建 `DSH-ISOLATED` 与 `DSH-WORKERS` 组 | < 1 s |
| 2 | 创建 4 worker + 1 reviewer 账户 | ~5 s |
| 3 | 4 worker 入两组、reviewer 入 ISOLATED | ~2 s |
| 4 | `F:\`、`D:\`、`E:\` 根 Deny（C-11/C-12） | ~2 s |
| 5 | （可选）`dsh-other` 测试账户（T19 用） | ~2 s |

**其余（C-07…C-10）由 Main（当前用户，属主）完成**，不需要管理员。

---

## 7. 请负责人裁定的事项（R1 更新）

| # | 裁定项 | 选项 |
|---|---|---|
| **A1** | 是否批准创建两个组 + 5 个账户 | 批准 / 不批准 / 减到 2 个 worker |
| **A2** | 是否批准父目录 Deny（C-08/C-09，对象 `DSH-ISOLATED`） | 批准 / 只批安装目录 / 都不批 |
| **A3** | 是否批准 DATA_ROOT 原子创建（C-07） | 批准 / 暂缓 |
| **A4** | Worker/Reviewer 对 `F:\DSH` 是「只读」还是「完全不可见」 | 只读（推荐）/ 不可见（需额外设计遍历） |
| **A5** | 是否批准 `F:\` 根 Deny（C-11，需管理员） | 批准（推荐）/ 不批（接受可写根） |
| **A6** | 是否批准 `D:\`、`E:\` 根 Deny（C-12，需管理员） | 批准（推荐）/ 不批（记录风险） |
| **A7** | 凭据写入方式 | `CredWrite`（推荐）/ `cmdkey`（不推荐） |
| **A8** | 是否接受账户 profile 磁盘占用 | 接受 / 调整账户数 |