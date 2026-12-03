# RUNTIME-23 权限变更与回滚审批材料

**任务编号**：`DSH-RUNTIME-002`
**修订**：`R3`（2026-12-04，基线 `main@273fade`）
**基线**：`main@273fade`（R3 复核基线；R1/R2 历史基线见各文档修订行）
**性质**：**审批材料**。本轮未执行任何一项变更。

> **R1 修订要点**：① 组模型改为 `DSH-ISOLATED`（Worker+Reviewer）+ `DSH-WORKERS`（仅 Worker），C-04 修正 Reviewer 归属；② 新增 C-11（`F:\` 根 Deny，需管理员）与 C-12（`D:\`/`E:\` 根 Deny）；③ C-07/C-08 合并为「原子创建」（见 C-13）；④ 修正 DPAPI 安全描述；⑤ 新增槽位锁与清理证据要求。

---

## 1. 变更总表（R1 修正后）

| 编号 | 变更 | 目标 | 需要权限 | 影响面 | 可逆性 | 风险 |
|---|---|---|---|---|---|---|
| **C-01** | 创建本地组 `DSH-ISOLATED` | 本机 | 管理员 | 新组 | 删组 | 低 |
| **C-02** | 创建本地组 `DSH-WORKERS` | 本机 | 管理员 | 新组 | 删组 | 低 |
| **C-03** | 创建 **2 个**标准账户 `dsh-worker-1`、`dsh-worker-2` | 本机 | 管理员 | 每账户建 `C:\Users\dsh-worker-N` | 停用/删除 | 低-中 |
| **C-04** | 创建 1 个标准账户 `dsh-reviewer` | 本机 | 管理员 | 同上 | 停用/删除 | 低 |
| **C-05** | `dsh-worker-1`、`dsh-worker-2` 加入 `DSH-ISOLATED` **和** `DSH-WORKERS` | 本机 | 管理员 | — | 移出组 | 低 |
| **C-06** | **`dsh-reviewer` 加入 `DSH-ISOLATED`（不加入 `DSH-WORKERS`）** | 本机 | 管理员 | — | 移出组 | 低 |
| **C-07** | **原子创建** `F:\DSH\DSH-DATA` + 六目录（创建即带受保护 DACL） | F 盘 | 属主（**不需管理员**） | 仅 DSH 数据 | 删目录 | 中 |
| **C-08** | `F:\DSH` 追加 Deny `DSH-ISOLATED:(OI)(CI)(F)`（**含读禁止**，A4） | `F:\DSH` | 属主（不需管理员） | Worker+Reviewer | 删 ACE | 中 |
| **C-09** | `F:\DeepSeek Harness` 追加 Deny `DSH-ISOLATED:(OI)(CI)(W,D)` | DSH 安装目录 | 属主（不需管理员） | Worker+Reviewer | 删 ACE | **中**：配错导致 Worker 无法启动 DSH |
| **C-10** | 建凭据（`CredWrite`，**3 条**） | 凭据管理器 | 当前用户 | 本人凭据库 | `CredDelete` | 低-中 |
| **C-11** | `F:\` 根 Deny `DSH-ISOLATED:(OI)(CI)(WD,AD,D)`（**必须带继承**） | F 盘根 | **管理员**（属主是 SYSTEM） | 仅 DSH-ISOLATED | 删 ACE | 中-高 |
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
Add-LocalGroupMember -Group 'DSH-ISOLATED' -Member 'dsh-worker-1','dsh-worker-2'   # 首期 2 槽位；3/4 为未批准的扩容方案
Add-LocalGroupMember -Group 'DSH-WORKERS'  -Member 'dsh-worker-1','dsh-worker-2'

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
# 再创建 dsh-worker-2、dsh-reviewer（首期共 3 账户；dsh-worker-3/4 未批准、未实施）

# 回滚
Disable-LocalUser -Name 'dsh-worker-1'     # 先禁用
Remove-LocalUser  -Name 'dsh-worker-1'     # 确认无用后删除
```

**副作用（必须在审批时知情）**：

| 副作用 | 说明 |
|---|---|
| `C:\Users\dsh-worker-N` | 首次登录自动创建，约 100–300 MB/账户 |
| 用户配置文件服务启动 | 需要 `User Profile Service`（默认已运行） |
| **3 个账户**磁盘占用（首期） | 约 **0.3–0.9 GB**；4 槽位扩容方案为 0.5–1.5 GB（未批准） |
| 登录审计 | 每次 Worker 启动在安全日志留下 4624 事件 |

**首期定稿（A8 原则接受）**：`dsh-worker-1`、`dsh-worker-2`、`dsh-reviewer` 共 **3 个账户**，并发 Worker 上限 **2**。`dsh-worker-3/4` 为**未来扩容方案**，未批准、未实施。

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
> **前置强制（R3.1-02）**：本节备份与变更必须在 **C-07（P3）完成并通过校验之后** 执行。
> 理由：备份路径 `F:\DSH\DSH-DATA\governance\acl-backup` 由 P3 原子创建，P3 之前不存在；
> 而 P1/P2 之前 `F:\DSH`、`F:\DeepSeek Harness` 的 ACL **尚未被修改**，此时备份的正是「实施前状态」，语义正确。
> **禁止**把备份写到 `%USERPROFILE%`、`C:\` 或 `D:\`——违反「DSH 数据固定在 `F:\DSH`」与「禁止 D 盘」。

```powershell
# ── A. 确认 P3 已完成且受保护 ──
$bak = 'F:\DSH\DSH-DATA\governance\acl-backup'
if (-not (Test-Path -LiteralPath 'F:\DSH\DSH-DATA')) { throw 'P3 未完成：DATA_ROOT 不存在，停止' }
if (-not (Get-Acl 'F:\DSH\DSH-DATA').AreAccessRulesProtected) { throw 'P3 未通过：DATA_ROOT 非受保护 DACL，停止' }
New-Item -ItemType Directory -Force -Path $bak | Out-Null

# ── B. 保存实施前 ACL 快照（此刻 ACL 尚未修改）──
icacls 'F:\DSH' /save "$bak\DSH.acl" /t /c
(Get-Acl 'F:\DSH').Sddl | Set-Content "$bak\DSH.sddl.txt" -Encoding UTF8
icacls 'F:\DeepSeek Harness' /save "$bak\Harness.acl" /t /c
(Get-Acl 'F:\DeepSeek Harness').Sddl | Set-Content "$bak\Harness.sddl.txt" -Encoding UTF8
(Get-Acl 'F:\').Sddl | Set-Content "$bak\F-root.sddl.txt" -Encoding UTF8
(Get-Acl 'D:\').Sddl | Set-Content "$bak\D-root.sddl.txt" -Encoding UTF8
(Get-Acl 'E:\').Sddl | Set-Content "$bak\E-root.sddl.txt" -Encoding UTF8

# ── C. 校验快照非空（防「备份成功但内容为空」）──
foreach ($f in 'DSH.sddl.txt','Harness.sddl.txt','F-root.sddl.txt') {
  $len = (Get-Item "$bak\$f").Length
  if ($len -lt 50) { throw "备份异常：$f 仅 $len 字节" }
}

# ── D. 应用 P1 / P2 ──
icacls 'F:\DSH' /deny 'DSH-ISOLATED:(OI)(CI)(F)'
icacls 'F:\DeepSeek Harness' /deny 'DSH-ISOLATED:(OI)(CI)(W,D)'

# ── E. 回滚 ──
icacls 'F:\DSH' /remove:d 'DSH-ISOLATED'
icacls 'F:\DeepSeek Harness' /remove:d 'DSH-ISOLATED'
# 若 remove:d 不足以复原，按 SDDL 快照逐字恢复：
#   $acl = Get-Acl 'F:\DSH'
#   $acl.SetSecurityDescriptorSddlForm((Get-Content "$bak\DSH.sddl.txt" -Raw).Trim())
#   Set-Acl 'F:\DSH' $acl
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

# 变更：必须带 (OI)(CI) 继承，见 RUNTIME-21 §5.2
icacls 'F:\' /deny 'DSH-ISOLATED:(OI)(CI)(WD,AD,D)'
icacls 'D:\' /deny 'DSH-ISOLATED:(OI)(CI)(WD,AD,D)'
icacls 'E:\' /deny 'DSH-ISOLATED:(OI)(CI)(WD,AD,D)'

# 回滚
icacls 'F:\' /remove:d 'DSH-ISOLATED'
icacls 'D:\' /remove:d 'DSH-ISOLATED'
icacls 'E:\' /remove:d 'DSH-ISOLATED'
```

**为什么必须带 `(OI)(CI)`（R3 定稿，替代 R1 的「无继承」）**：

`F:\` 的 AU 继承 ACE 含 `SD`(DELETE) 且为 `InheritOnly` → **每个子对象自身就带 `DELETE`**（`F:\DSH` 实测 `DELETE=True`）。删除子对象只需子对象自己的 `DELETE`，与父目录 `DELETE_CHILD` 无关。**无继承 Deny 只能挡「在根创建」与「删根自己」，挡不住删 `F:\` 下任何子对象。**

带 `(OI)(CI)` 后 Deny 会传给所有后代——但在 `F:\DSH\DSH-DATA` 边界处被 `PROTECTED_DACL` **阻断**，因此不会锁死授权工作区。

**验证**：
- Worker 执行 `Get-ChildItem F:\` 应**成功**（`R`/`RX` 未被 Deny，且遍历由 `SeChangeNotifyPrivilege` 保证）；
- Worker 执行 `New-Item F:\x` 应**失败**（`WD`/`AD` 被 Deny）；
- Worker 执行 `Remove-Item F:\Claude` 应**失败**（继承的 `D` 被 Deny）；
- Worker 在 `F:\DSH\DSH-DATA\worktrees\<TASK>` 内写入应**成功**（PROTECTED_DACL 阻断继承）。

**执行顺序强制**：**C-07（原子创建受保护目录）→ C-08/C-09（父目录 Deny）→ C-11/C-12（盘符根 Deny）**。
先建好受保护的数据区再加盘符根 Deny，否则 Worker 连自己的工作区都进不去。


**风险**：`cmdkey /pass:` 会把密码放在命令行（可被同机进程看到）。**更安全的做法**是用 `CredWrite` API 从 `SecureString` 写入。**这需要在实施时二选一，并在报告中说明选择了哪种及原因。**

---

## 3. 变更前备份清单（R3.1-02 定稿）

> **唯一备份根**：`F:\DSH\DSH-DATA\governance\acl-backup`（由 P3 原子创建，受保护 DACL）。
> **禁止** `%USERPROFILE%`、`C:\`、`D:\`。

| 项 | 备份内容 | 位置（相对 `$bak`） |
|---|---|---|
| `F:\` 根 ACL | SDDL 文本 | `F-root.sddl.txt` |
| `D:\` 根 ACL | SDDL 文本 | `D-root.sddl.txt` |
| `E:\` 根 ACL | SDDL 文本 | `E-root.sddl.txt` |
| `F:\DSH` ACL | `icacls /save` + SDDL 文本 | `DSH.acl`、`DSH.sddl.txt` |
| `F:\DSH` 现有子目录 ACL | `icacls /save /t`（递归） | `DSH.acl`（含递归） |
| `F:\DeepSeek Harness` ACL | `icacls /save` + SDDL 文本 | `Harness.acl`、`Harness.sddl.txt` |
| 账户现状 | `Get-LocalUser` 输出 | `users.txt` |
| 组现状 | `Get-LocalGroup` 输出 | `groups.txt` |

### 3.1 备份时序（唯一正确顺序）

| 序 | 步骤 | 判据 |
|---|---|---|
| **0** | 只读前置检查：确认 `DSH-DATA` 不存在、三个目标目录 deny 数为 0 | `Test-Path`=False；deny=0 |
| **1** | **P3**：原子创建 `DSH-DATA` + 六目录（创建即带受保护 DACL） | 见 RUNTIME-21 §9.2 |
| **2** | 校验 P3 | 六目录 `AreAccessRulesProtected=True`、AU ACE=0 |
| **3** | **保存实施前 ACL 快照** 到 `governance\acl-backup` | 三个 SDDL 文件均 > 50 字节 |
| **4** | **P1/P2**：`F:\DSH` `(F)`、`F:\DeepSeek Harness` `(W,D)` | 见 §2.4 |
| **5** | **P4**：`F:\`、`D:\`、`E:\` `(OI)(CI)(WD,AD,D)` | 见 §2.5 |

> **为什么备份在 P3 之后而不是「第一步」**：备份路径依赖 P3 创建的安全目录；而在 P1/P2/P4 之前，被备份对象的 ACL 尚未被修改，所以此刻的快照就是「实施前状态」。这个顺序同时满足「原子创建」与「备份在 F 盘受保护区内」两项要求。

**SDDL 文本是最终保险**：即使 `icacls /restore` 失败，也能用 `Set-Acl` 逐字恢复。

---

## 4. 回滚优先级（R3.1 更新：首期 3 账户）

| 顺序 | 动作 | 目的 |
|---|---|---|
| 1 | 停用所有 Worker/Reviewer 进程（`taskkill /T /F`） | 防止运行中的进程继续写 |
| 2 | `icacls /remove:d 'DSH-ISOLATED'` on `F:\`、`D:\`、`E:\` | 恢复盘符根可写 |
| 3 | `icacls /remove:d 'DSH-ISOLATED'` on `F:\DSH`、`F:\DeepSeek Harness` | 恢复父目录可写 |
| 4 | 恢复 DATA_ROOT SDDL（或直接删除 DATA_ROOT） | 恢复数据区 |
| 5 | 禁用 3 个账户（`dsh-worker-1/2`、`dsh-reviewer`） | 停止身份使用 |
| 6 | `CredDelete` 删除 **3 条**凭据 | 清理 |
| 7 | 删除两个组（`DSH-ISOLATED`、`DSH-WORKERS`） | 清理 |
| 8 | （可选）删除 DATA_ROOT | 需负责人确认后 |
---

## 5. 风险与审批点（R1 修正）

| 风险 | 严重性 | 缓解 | 审批点 |
|---|---|---|---|
| **C-08/C-09 配错导致 Worker 无法启动 DSH 或无法写工作区** | 高 | 先在单个账户 + 单目录验证 `dsh --help` 与一次写入，再全量铺开 | 需确认允许「先小范围试错」 |
| **Deny 继承与 PROTECTED_DACL 顺序错** | 中 | 强制顺序：**C-07（P3）→ C-08/C-09（P1/P2）→ C-11/C-12（P4）** | — |
| **Reviewer 漏保护**（R1 已修） | 高 | `DSH-ISOLATED` 同时含 Worker 与 Reviewer | 审批时确认组设计 |
| **账户密码泄露** | 高 | 随机 32 位；`CredWrite`；不进命令行/环境变量/日志/prompt | A6 |
| **Main 进程被攻破 → 可读全部槽位凭据** | **高（最大残余风险）** | 无法用 DACL 消除；建议季度轮换 + Main 最小化运行 | 需知情 |
| **盘符根可写（C-11/C-12）** | 中 | `(OI)(CI)(WD,AD,D)` Deny；需管理员 | A5 |
| **`D:\`/`E:\` 根未处理** | 中 | 与 `F:\` 同掩码 `0x1301bf`；建议一并 Deny | A5b |
| ~~Worker 仍可读 `F:\DSH`（含治理材料）~~ | — | **已关闭（R3.1）**：A4 定稿为禁止读取，C-08/P1 掩码为 `(F)` | — |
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
| 1 | 创建 `DSH-ISOLATED` 与 `DSH-WORKERS` 组 | < 1 s |
| 2 | 创建 **`dsh-worker-1`、`dsh-worker-2`、`dsh-reviewer`**（首期 3 账户） | ~3 s |
| 3 | 2 worker 入 `DSH-ISOLATED`+`DSH-WORKERS`；reviewer 仅入 `DSH-ISOLATED` | ~2 s |
| 4 | `F:\`、`D:\`、`E:\` 根 Deny（C-11/C-12） | ~2 s |
| 5 | （可选）`dsh-other` 测试账户（T19 用） | ~2 s |

**其余（C-07…C-10）由 Main（当前用户，属主）完成**，不需要管理员。

---

## 7. A1–A8 唯一审批清单（R3 定稿）

> **本表是唯一审批口径**。其余文档若出现不同的 A 编号或把已定事项列为选项，一律作废。
> **"已裁定"的事项不再作为选项呈现。**

| # | 事项 | 状态 | 说明 | 前置条件 | 涉管理员 |
|---|---|---|---|---|---|
| **A1** | 创建 `DSH-ISOLATED`、`DSH-WORKERS` 组 + **首期 3 个账户**（`dsh-worker-1/2`、`dsh-reviewer`） | **暂缓（PENDING）** | **前置为 A0（跨账户验证身份）已完成**，见 §7.3 四阶段流程。**A8 原则接受 3 账户规模 ≠ 账户创建授权** | **A0 完成并验收** | **是** |
| **A2** | 父目录 Deny：`F:\DSH` 用 `(OI)(CI)(F)`；`F:\DeepSeek Harness` 用 `(OI)(CI)(W,D)` | **暂缓（PENDING）** | 等待权限矩阵统一（RUNTIME-21 §5.2/§12 定稿）后的最终复核 | A1 完成 + 矩阵复核 | 否（属主） |
| **A3** | 原子创建 `F:\DSH\DSH-DATA` + 六目录（创建即带受保护 DACL） | **暂缓（PENDING）** | 等待原子创建与完整 DACL 设计通过（T28） | A1 完成 | 否（属主） |
| **A4** | Worker/Reviewer 对现有 `F:\DSH` 项目、代码、治理材料、历史证据的读取 | **已裁定：禁止读取（不得重开）** | 既定约束第 3、4 条。P1 掩码 `(F)`；测试 T32–T35。**不再作为选项** | — | 否 |
| **A5** | `F:\` 根 Deny `(OI)(CI)(WD,AD,D)` | **暂缓（PENDING）** | 等待 P4 继承语义与影响范围验证（T26、T39） | A2 完成 | **是** |
| **A6** | `D:\`、`E:\` 根同类 Deny | **暂缓（PENDING）** | 等待 P4 规则与影响范围验证（T27a/b） | A5 完成 | **是** |
| **A7** | Worker 凭据与网络边界 | **暂缓（PENDING）** | 等待凭据/网络方案统一（RUNTIME-26 §11）。**当前无任何强制网络隔离** | RUNTIME-26 §11 定稿 | 否（存储）+ 是（防火墙） |
| **A8** | 账户 profile 磁盘占用 | **原则接受（ACCEPTED IN PRINCIPLE）** | 见 §7.1：最小槽位规模 2、复用污染控制见 RUNTIME-21 §10 | — | 否 |

### 7.0 A0：跨账户验证身份（R3.2-01 新增，用于打破循环依赖）

> **问题**：原设计 A1 的前置是「跨账户链路验证通过」，但该验证需要账户 → **循环依赖**。

**唯一解法：先用一个最小化、可回滚的验证身份完成验证，再提请正式账户池。**

| 项 | A0 设计 |
|---|---|
| **编号** | `A0` |
| **内容** | 创建 **1 个** 临时本地标准账户 `dsh-probe`（**不属于** `DSH-ISOLATED`、**不属于** `DSH-WORKERS`、**不授予任何 ACL**），仅用于跨账户启动/stdio/身份/句柄测试 |
| **规模** | **1 个账户**（不是 3 个，不是 4 个） |
| **权限** | 标准用户；无特权；无任何目录 ACL 授权 |
| **可回滚** | `Disable-LocalUser dsh-probe` → `Remove-LocalUser dsh-probe`（测试后立即执行） |
| **不需要什么** | **不需要**创建 `DSH-ISOLATED`/`DSH-WORKERS` 组；**不需要**修改任何 ACL；**不需要**创建 DATA_ROOT |
| **能验证什么** | T-CROSS-01（`CreateProcessWithLogonW` 跨账户启动）、T-CROSS-02（`LOGON_WITH_PROFILE`）、T-CROSS-04（句柄等待/终止）、T-STDIO-01/02（凭据重载 + stdio）、T-JOB-05（跨账户 `AssignProcessToJobObject`）、T-REC-05（跨账户 `TerminateJobObject`） |
| **不能验证什么** | 任何依赖 `DSH-ISOLATED` 组或 DATA_ROOT ACL 的隔离测试（T01–T39 全部） |
| **批准边界** | **A0 批准 ≠ A1 批准**。验证完成后必须删除 `dsh-probe`，再单独提请 A1 |

### 7.0.1 为什么 A0 是安全的

| 维度 | 说明 |
|---|---|
| 影响面 | 1 个标准账户，无任何 ACL 授权 → 它能做的只是「以自己身份运行程序」，与任何普通新建用户等价 |
| 不触碰 ACL | **完全不需要**修改 `F:\`、`F:\DSH`、`F:\DeepSeek Harness` 或任何目录的 ACL |
| 不创建 DATA_ROOT | 不需要 |
| 可回滚 | 删除账户即完全回滚（唯一残留是 `C:\Users\dsh-probe`，删除账户后可手动清理） |
| 最坏情况 | 即使验证失败，也没有任何权限边界被改变 |

### 7.0.2 四阶段审批顺序（R3.2-01 定稿）

```text
阶段 1  负责人批准 A0（1 个临时验证账户 dsh-probe，无 ACL 授权）
   ↓
阶段 2  执行跨账户验证测试（T-CROSS-01/02/04、T-STDIO-01/02、T-JOB-05、T-REC-05）
       退出判据：全部通过 → 进入阶段 3；任一失败 → 停止，回滚 dsh-probe，提交分析
   ↓
阶段 3  删除 dsh-probe（可回滚验证完成）；提交 A1 正式账户池审批
   ↓
阶段 4  A1 批准后才允许创建 DSH-ISOLATED/DSH-WORKERS 组 + 3 账户
   ↓
（此后才进入 A3 → A2 → A5 → A6 的实施序列）
```

### 7.0.3 硬约束

| # | 约束 |
|---|---|
| 1 | **A0 的 `dsh-probe` 不得加入任何隔离组**，不得获得任何目录 ACL 授权 |
| 2 | **A0 完成后必须删除账户**，不得复用为正式 Worker |
| 3 | **A0 批准 ≠ A1 批准**，不得把验证账户授权自动扩大为账户池授权 |
| 4 | 阶段 3 的 A1 提请必须附阶段 2 的完整证据（Token、PID、stdio、Job 操作、退出码） |
| 5 | 任一阶段失败 → 停止，不得跳过前置继续 |
### 7.1 A8 补充：最小槽位规模与复用污染控制

| 项 | 定稿 |
|---|---|
| **最小槽位规模** | **2 个 worker 槽位（`dsh-worker-1`、`dsh-worker-2`）+ 1 个 `dsh-reviewer`**，共 3 个账户。并发上限 = 2。若后续需 4 并发，再追加 `dsh-worker-3/4` |
| 磁盘占用估算 | 每账户 profile 约 100–300 MB → 3 账户约 **0.3–0.9 GB**（4 槽位则 0.5–1.5 GB） |
| **复用污染控制** | ① 槽位锁（`FileMode.CreateNew` 独占）保证同槽位不并发；② 每任务独立 `DSH_HOME=tmp\worker-N\home\<TASK-ID>\.dsh`；③ 任务结束**清空** `tmp\worker-N\home` 与 `temp`；④ `worktrees\<TASK-ID>` 每任务新建，不复用；⑤ 释放前四项校验（进程树无残留、临时目录为空、锁已删、任务目录 SHA256 已留档） |
| 残留风险 | 槽位 profile 中 `C:\Users\dsh-worker-N\AppData\Local\Temp` 可能残留；由任务结束清理覆盖 |

### 7.2 审批状态总览

| 状态 | 条目 |
|---|---|
| **已裁定（不得重开）** | A4（禁止读取） |
| **原则接受** | A8 |
| **暂缓（等待前置）** | A1、A2、A3、A5、A6、A7 |
| **可立即批准** | **无**——所有变更项都有前置依赖 |

> **结论**：本轮**不请求任何即时批准**。全部变更项均处于 `PENDING`，需在前置验证完成后逐项提请。
