# RUNTIME-53 A1 七项前置条件只读盘点报告

**性质：** **只读盘点。** 本轮**未创建**任何账户或组，**未修改**任何 ACL/DACL/SACL，**未创建** `F:\DSH\DSH-DATA`，**未读取**任何凭据内容。
**采集时间（UTC）：** 2026-12-05T09:24:54Z
**采集身份：** `desktop-v42jqb9\wu'lei`（SID `S-1-5-21-3048515642-2009128839-3012265325-1001`），`IsInRole(Administrator)=False`
**原始采集文件：** `evidence/20261205T075325Z/06_a0a1/a1-readonly-inventory.txt`（本报告的每条数字均来自该文件，可由命令复现）

---

## 0. 结论

> **A1 前置条件 0/7 满足。**
> 结构性障碍仍然成立：`F:\` 盘符根对 `NT AUTHORITY\Authenticated Users` 授予了带 `(OI)(CI)` 的 `Modify`，`F:\DSH` 上的这组 ACE 全部 `IsInherited=True`、`denyCount=0`。任何只在 `F:\DSH` 下做子目录 ACL 的方案都不构成隔离。
> 且当前会话**无管理员权限**，无法创建账户/组——A1 的实际整改在本轮**不具备执行条件**，本轮也不批准整改。

---

## 1. 七项前置条件逐项盘点

| # | 前置条件 | 期望 | 实测 | 判定 |
|---|---|---|---|---|
| 1 | 常驻 `dsh-*` 账户池 | 存在 ≥1 个 worker 账户 | `dsh_account_count=0` | **未满足** |
| 2 | `DSH-*` 隔离组 | 存在 `DSH-WORKERS` / `DSH-REVIEWERS` 等 | `dsh_group_count=0` | **未满足** |
| 3 | `DATA_ROOT=F:\DSH\DSH-DATA` 存在且 `PROTECTED_DACL` | 存在 + `AreAccessRulesProtected=True` | `exists=False` | **未满足** |
| 4 | 盘符根继承污染被阻断 | `DSH-DATA` 不继承 `F:\` 的 AU `Modify` | `F:\` 的 AU ACE `inherited=False`（源），`F:\DSH` 的 AU ACE `inherited=True`（污染已传递） | **未满足** |
| 5 | `F:\DSH` 对 Worker/Reviewer 不可写 | 至少一组 Deny 或移除 AU `Modify` | `denyCount=0`；AU `Modify,Synchronize` + `-536805376`（含 DELETE） | **未满足** |
| 6 | ACL 快照可回滚 | `F:\DSH\DSH-DATA\governance\acl-backup` 存在 | `exists=False` | **未满足** |
| 7 | 具备执行整改的权限 | 当前会话可建账户/改 ACL | `IsInRole(Administrator)=False` | **未满足** |

**7 项全部未满足。**

---

## 2. 实测 ACL 明细（原始值）

### 2.1 `F:\`（盘符根，属主 `NT AUTHORITY\SYSTEM`）

```text
AreAccessRulesProtected = False
Owner                   = NT AUTHORITY\SYSTEM
denyCount               = 0

NT AUTHORITY\Authenticated Users  Allow  -536805376        inherited=False  ContainerInherit, ObjectInherit
NT AUTHORITY\Authenticated Users  Allow  Modify, Synchronize inherited=False  None
NT AUTHORITY\SYSTEM               Allow  FullControl       inherited=False  None
NT AUTHORITY\SYSTEM               Allow  268435456         inherited=False  ContainerInherit, ObjectInherit
BUILTIN\Administrators            Allow  268435456         inherited=False  ContainerInherit, ObjectInherit
BUILTIN\Administrators            Allow  FullControl       inherited=False  None
BUILTIN\Users                     Allow  ReadAndExecute, Synchronize  inherited=False  None
BUILTIN\Users                     Allow  -1610612736       inherited=False  ContainerInherit, ObjectInherit
```

### 2.2 `F:\DSH`（属主 `DESKTOP-V42JQB9\wu'lei`）

```text
AreAccessRulesProtected = False
Owner                   = DESKTOP-V42JQB9\wu'lei
denyCount               = 0

BUILTIN\Administrators            Allow  FullControl       inherited=True   None
BUILTIN\Administrators            Allow  268435456         inherited=True   ContainerInherit, ObjectInherit
NT AUTHORITY\SYSTEM               Allow  FullControl       inherited=True   None
NT AUTHORITY\SYSTEM               Allow  268435456         inherited=True   ContainerInherit, ObjectInherit
NT AUTHORITY\Authenticated Users  Allow  Modify, Synchronize inherited=True   None
NT AUTHORITY\Authenticated Users  Allow  -536805376        inherited=True   ContainerInherit, ObjectInherit
BUILTIN\Users                     Allow  ReadAndExecute, Synchronize  inherited=True  None
BUILTIN\Users                     Allow  -1610612736      inherited=True   ContainerInherit, ObjectInherit
```

**全部 8 条 ACE 的 `inherited=True`**，说明 `F:\DSH` 的权限完全来自 `F:\`，`F:\DSH` 自身没有额外授权——也就没有阻断继承。

### 2.3 语义解读（与既有结论一致，本轮只读复核确认）

`-536805376` 是 `FileSystemRights` 组合值，包含 `Delete` / `WriteData` / `AppendData` / `DeleteSubdirectoriesAndFiles` 等，且 `Inherit=ContainerInherit,ObjectInherit`。

两条硬约束因此成立：

1. **`DSH-DATA` 必须原子创建即 `PROTECTED_DACL`**，否则继承 `F:\` 的 AU `Modify`，隔离立即失效。
2. **在 `F:\DSH` 上加「无继承」的 Deny 挡不住删除/重命名子对象**——每个子对象自身就带有来自根的 `DELETE`（`SD`）位。必须用 `(OI)(CI)` 的 Deny，并依赖 `DSH-DATA` 的 protected DACL 避免把自己锁死。

---

## 3. 权限与执行条件盘点

| 检查项 | 实测 | 含义 |
|---|---|---|
| `whoami` | `desktop-v42jqb9\wu'lei` | 当前即 Main 身份 |
| `IsInRole(Administrator)` | **False** | 无法 `net user /add`、无法对 `F:\` 施加 ACE |
| `Get-Acl('F:\DSH')` 可读 | OK，`ruleCount=8` | DACL 可读 ≠ 可写 DACL |
| `F:\DSH` 属主 | `wu'lei` | 当前用户是 `F:\DSH` 属主（意味着对该目录 DACL 有隐式 `WRITE_DAC`），但**不含 `F:\` 根** |
| `F:\` 属主 | `NT AUTHORITY\SYSTEM` | 与既有结论一致：改 `F:\` 需要管理员 |
| `.dsh\.credentials.yaml` | 存在（**内容未读取**） | DSH 凭据为本地文件；跨账户 Worker 必须用独立可吊销 key |
| 未授权系统级变更 | **0 次** | 本报告全部为读取 |

---

## 4. 风险与缺口清单

| # | 缺口 | 影响 | 建议整改 | 整改前后验证方法 |
|---|---|---|---|---|
| G-1 | `dsh*` 账户池 = 0 | 无法跨账户启动，Worker 与 Main 同账户 | 经批准后创建**常驻**账户池（不要每任务建删，见 §5 的 profile 坑） | `Get-LocalUser -Name 'dsh*'` 计数 |
| G-2 | `DSH*` 组 = 0 | 无法按角色授权 | 创建 `DSH-WORKERS` / `DSH-REVIEWERS` | `Get-LocalGroup -Name 'DSH*'` |
| G-3 | `F:\DSH\DSH-DATA` 未建 | 无授权落点 | `Directory.CreateDirectory(path, DirectorySecurity)` 原子创建 + `PROTECTED_DACL` | `(Get-Acl).AreAccessRulesProtected -eq $true` 且 AU 不在 DACL 中 |
| G-4 | `F:\` 对 AU 授予 `(OI)(CI) Modify` | 继承污染，子目录隔离失效 | **不要**删根 ACE；用 `DSH-DATA` 的 protected DACL 阻断 | 建 `DSH-DATA` 后 `icacls` 检查无 `Authenticated Users` |
| G-5 | `F:\DSH` Deny = 0，AU 完全可写 | Worker 可读写全部项目/治理/历史证据 | 批准后按 P3 → P1/P2 → P4 顺序施加 | 以标准用户身份尝试写 `F:\DSH\probe.txt`，应 `Access Denied` |
| G-6 | 无 ACL 快照 | 变更不可回滚 | 先建 DATA_ROOT 再存快照到 `governance\acl-backup` | 快照文件存在 + 可 `icacls /restore` 演练（在副本上） |
| G-7 | 当前会话无管理员权限 | A1 整改无法执行 | 需提权的维护窗口 | `IsInRole(Administrator)=True` |
| G-8 | 「可达但不可枚举」容易被误当隔离 | 不给父目录 `RX` 也能打开已知路径文件 | 授权任务目录时必须带 `(OI)(CI)`，并明确记录该限制 | 标准用户能读被授权文件、不能 `dir` 父目录 |

---

## 5. 已知踩坑（必须先于整改解决，否则整改会反复失败）

1. **profile 删除**：新 profile 含 10 个 junction，PowerShell `Remove-Item -Recurse` 即使属主+完全控制也报「拒绝访问」，必须 `cmd /c rd /s /q`（删重解析点本身）。
2. **`UsrClass.dat` 占用**：账户删除后本次启动内 profile 目录删不掉，重名会生成 `.000`/`.001` 副本。**因此 A1 必须用常驻账户池，不能每任务建删。**
3. **`KILL_ON_JOB_CLOSE` 失效**：关闭 Job 句柄后子进程仍存活，必须 `TerminateJobObject`。
4. **具名 Job 随最后句柄销毁**：watchdog 必须在 Main 存活期间就打开并持句柄；Main 死后才去打开必然 `win32=2`。
5. **执行顺序强制**：P3（原子创建受保护目录）→ P1/P2 → P4。备份必须在 `DSH-DATA` 创建之后、改父目录 ACL 之前。

---

## 6. 需要负责人批准的操作清单

| # | 操作 | 影响面 | 回滚方案 | 批准状态 |
|---|---|---|---|---|
| A1-1 | 创建常驻账户池 `dsh-worker-1..N` + `dsh-reviewer` | 账户库 +N | 删除账户（需维护窗口清 profile） | **待批准** |
| A1-2 | 创建组 `DSH-WORKERS` / `DSH-REVIEWERS` 并加成员 | 组库 +2 | 删除组 | **待批准** |
| A1-3 | 原子创建 `F:\DSH\DSH-DATA`（`PROTECTED_DACL`，属主 Main） | 文件系统 +1 目录 | 删除目录（内容为本轮产物） | **待批准** |
| A1-4 | 在 `F:\DSH` 施加 `(OI)(CI)` Deny 阻断 AU 写/删 | **全局影响 `F:\DSH` 下所有项目** | 先存 ACL 快照，用 `icacls /restore` 回滚 | **待批准（高风险）** |
| A1-5 | 授予 `DSH-WORKERS` 仅任务子目录 `(OI)(CI) Modify`；`DSH-REVIEWERS` 仅 `(OI)(CI) Read` | 任务目录 ACL | 撤销 ACE | **待批准** |
| A1-6 | 保存 ACL 快照到 `F:\DSH\DSH-DATA\governance\acl-backup` | 文件系统 | 删除快照 | **待批准** |
| A1-7 | 配置真实跨账户 Worker（独立可吊销 key） | 凭据 | 吊销 key | **待批准** |

**A1-1 ~ A1-7 均未执行。** 本轮 A1 只读盘点结束，不进入整改。

---

## 7. 本轮边界自证

| 项 | 值 |
|---|---|
| 创建/删除账户 | **0** |
| 创建/删除组 | **0** |
| 修改 ACL / DACL / SACL / Deny ACE | **0** |
| 创建 `F:\DSH\DSH-DATA` | **否** |
| 修改盘符根或父目录权限 | **否** |
| 读取或修改凭据内容 | **0**（仅 `Test-Path`） |
| 启动真实跨账户可写 Worker | **0** |
| 安装服务/插件 | **0** |

---

## 8. 判定

| 项目 | 判定 |
|---|---|
| A1 七项前置条件只读盘点 | **完成**（事实已采集，可复现） |
| A1 前置条件满足度 | **0/7** |
| 是否可进入 A1 整改 | **不可**：无管理员权限 + 需负责人批准 + G-4 结构性障碍需先有结论 |
| 是否影响 R53 主线 | **不影响**。R53 主线在**同账户**条件下完成，且报告已明确同账户 ≠ OS 级隔离 |
