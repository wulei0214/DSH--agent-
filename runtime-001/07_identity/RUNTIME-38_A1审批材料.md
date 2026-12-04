# RUNTIME-38 A1 审批材料（对齐 RUNTIME-34 唯一裁定表）

**任务编号**：`DSH-RUNTIME-002`
**基线**：`main@9716c12`
**前置**：`A0` 完成并验收（当前 **BLOCKED**，见 `RUNTIME-37`）
**口径**：**以 `RUNTIME-34_A1-A8唯一裁定表.md` 为准**；本文只补 A1 的**执行细节与回滚**，不改裁定内容
**性质**：审批材料。**本文件不构成任何执行授权。**

---

## 0. 与 RUNTIME-34 的对齐声明

| 项 | RUNTIME-34 裁定 | 本文是否沿用 |
|---|---|---|
| A1 规模 | `DSH-ISOLATED` + `DSH-WORKERS` 两组，**首期 3 账户**：`dsh-worker-1`、`dsh-worker-2`、`dsh-reviewer` | **完全沿用，不缩减** |
| A1 前置 | A0 完成并验收 | 沿用 |
| A4 | 禁止读取（不得重开） | 沿用（P1 掩码 `(F)`） |
| A8 | 首期 2 Worker + 1 Reviewer = 3 账户，约 0.3–0.9 GB | 沿用 |

> **说明**：最小闭环（Main→Worker→Reviewer→Main）技术上 1 个 Worker 即可跑通，但既然 `RUNTIME-34` 已定稿为 **2 Worker + 1 Reviewer**，本文**不提议缩减**，避免产生新的裁定分歧。

---

## 1. A1 执行清单

### 1.1 需管理员的一次性操作（约 10 秒）

```powershell
# 1) 两个隔离组
New-LocalGroup -Name 'DSH-ISOLATED' -Description '所有受隔离身份（Worker + Reviewer）'
New-LocalGroup -Name 'DSH-WORKERS'  -Description '仅 Worker 槽位'

# 2) 三个标准账户（密码只在内存，生成后立即交负责人/Main 保管）
$pw1 = -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 16 | ForEach-Object {[char]$_})
$pw2 = -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 16 | ForEach-Object {[char]$_})
$pw3 = -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 16 | ForEach-Object {[char]$_})

New-LocalUser -Name 'dsh-worker-1' -Password (ConvertTo-SecureString $pw1 -AsPlainText -Force) `
  -PasswordNeverExpires -UserMayNotChangePassword -Description 'DSH worker slot 1'
New-LocalUser -Name 'dsh-worker-2' -Password (ConvertTo-SecureString $pw2 -AsPlainText -Force) `
  -PasswordNeverExpires -UserMayNotChangePassword -Description 'DSH worker slot 2'
New-LocalUser -Name 'dsh-reviewer' -Password (ConvertTo-SecureString $pw3 -AsPlainText -Force) `
  -PasswordNeverExpires -UserMayNotChangePassword -Description 'DSH reviewer'

# 3) 入组：Worker 进两组，Reviewer 只进 ISOLATED（不得进 WORKERS）
Add-LocalGroupMember -Group 'DSH-ISOLATED' -Member 'dsh-worker-1','dsh-worker-2','dsh-reviewer'
Add-LocalGroupMember -Group 'DSH-WORKERS'  -Member 'dsh-worker-1','dsh-worker-2'
```

**密码处置强制要求**：

| 要求 | 说明 |
|---|---|
| 只在内存 | 生成后立刻由负责人抄录或写入受控存储，**不落脚本/日志/命令行/环境变量** |
| 不进任务提示 | Worker prompt 中不得出现任何密码 |
| 一次性记录 | 建完后清空变量、`[GC]::Collect()` |

### 1.2 回滚（任一时刻可执行）

```powershell
# 停所有槽位进程
taskkill /T /F /IM "DeepSeek Harness.exe"      # 仅在确认无 Main 会话时使用
# 撤 Deny
icacls 'F:\' /remove:d 'DSH-ISOLATED'
icacls 'F:\DSH' /remove:d 'DSH-ISOLATED'
icacls 'F:\DeepSeek Harness' /remove:d 'DSH-ISOLATED'
# 删组与账户
Remove-LocalGroup -Name 'DSH-WORKERS'
Remove-LocalGroup -Name 'DSH-ISOLATED'
Disable-LocalUser -Name 'dsh-worker-1','dsh-worker-2','dsh-reviewer'
Remove-LocalUser  -Name 'dsh-worker-1','dsh-worker-2','dsh-reviewer'
```

**回滚顺序**：撤 Deny → 删组/账户。若先删组，Deny ACE 会变成**孤儿 SID**（仍生效但无人匹配），必须先撤 ACE。

---

## 2. A1 之后的配置顺序（A2/A3 的具体落点）

按 `RUNTIME-34` 的前置链：`A1 → A3（DATA_ROOT，需组已存在）→ A2（父目录 Deny）→ A5 → A6`。

| 步骤 | 裁定编号 | 动作 | 校验 |
|---|---|---|---|
| 1 | A1 | 建 2 组 + 3 账户 | `Get-LocalGroup` / `Get-LocalUser` 可见 |
| 2 | A3 | 原子创建 `DSH-DATA` + 六目录（`PROTECTED_DACL`），并在 `worktrees` 根写 `DSH-WORKERS:RX`、`cache` 写 `DSH-ISOLATED:RX` | 六目录 `AreAccessRulesProtected=True`、AU ACE=0 |
| 3 | A3b | 建 `worktrees\T-BOOTSTRAP\`，授权 `dsh-worker-1:(OI)(CI)(M)` | `Get-Acl` 可见该显式 ACE |
| 4 | A2 | `F:\DSH` Deny `(F)`；`F:\DeepSeek Harness` Deny `(W,D)` | `deny_count=2`；Workers 仍可 `dsh --version` |
| 5 | A5 | `F:\` Deny `(OI)(CI)(WD,AD,D)` | `deny_count=1`；Worker 仍可 `Get-ChildItem F:\` |
| 6 | A6 | `D:\`、`E:\` 同掩码 | 同上 |

**强制顺序理由**：带 `(OI)(CI)` 的 `F:\` Deny 会向下传播；`DSH-DATA` 必须先具备 `PROTECTED_DACL`，否则 Deny 渗入工作区导致 Worker 写不了自己的目录。

---

## 3. A1 验收标准（Main 判定，不以 Worker 自述为准）

| # | 标准 | 判定方式 |
|---|---|---|
| 1 | 3 账户 SID 互不相同且均非管理员 | `whoami /user`、`whoami /groups`（Administrators 不得为 enabled） |
| 2 | `dsh-reviewer` **不在** `DSH-WORKERS` | `Get-LocalGroupMember` |
| 3 | Worker 能写 `worktrees\T-BOOTSTRAP` | T01/T02 |
| 4 | Worker 读 `F:\DSH\test_demo` **被拒** | T06（A4 边界） |
| 5 | Reviewer 读被审目录成功、写失败 | T14/T15 |
| 6 | Reviewer 读 `governance` 被拒 | T17 |
| 7 | Main 正常读写不受影响 | T20 |
| 8 | 跨账户 `CreateProcessWithLogonW` 在真实账户下复验通过 | T-CROSS-01/02（A0 已预演，需真实账户复验） |

**任一负向测试越权成功 → 立即回滚，A1 判 FAIL。**

---

## 4. A1 不解决的阻断项（如实保留）

| # | 阻断项 | 现状 | 影响 |
|---|---|---|---|
| **B-3** | Main 崩溃后 Worker 回收 | `KILL_ON_JOB_CLOSE` 已证不可靠（`RUNTIME-25`），`TerminateJobObject` 需 Main 存活 | Main 崩溃时 Worker 可能残留；设计见 `RUNTIME-30_Worker生命周期保护与崩溃回收设计.md` |
| **B-6** | Worker 可直连外网 / Main GUI（`127.0.0.1:60178`） | 应用层 `baseURL` **不是**强制隔离 | 数据外泄、间接操作 Main |
| **B-7** | `C:\Windows\Temp` 可写性 | 未实测 | 潜在绕过通道 |
| **B-9** | `workspace-write` 档位本机不可用（缺 `SeSecurityPrivilege`） | 只读通道可用；可写靠账户+DACL | 可写 Worker 不走 DSH 沙箱，靠 OS ACL |

**结论**：A1 执行后能安全跑通**只读型**闭环；**可写型**需 B-6/B-3 收敛。

---

## 5. 审批请求（对齐 RUNTIME-34）

| 编号 | 请求 | 涉管理员 | 建议 |
|---|---|---|---|
| **A1** | `DSH-ISOLATED` + `DSH-WORKERS` 两组 + 3 账户（`dsh-worker-1/2`、`dsh-reviewer`） | **是** | 批准（A0 验收后） |
| **A3** | `DSH-DATA` 原子创建 + 六目录 DACL + `T-BOOTSTRAP` | 否（属主） | 批准（A1 后） |
| **A2** | `F:\DSH` Deny `(F)` + `F:\DeepSeek Harness` Deny `(W,D)` | 否 | 批准（A3 后） |
| **A5** | `F:\` Deny `(OI)(CI)(WD,AD,D)` | **是** | 批准（A2 后） |
| **A6** | `D:\`、`E:\` 同掩码 | **是** | 批准（A5 后） |
| **A7** | 凭据注入 + 网络边界 | 否 / **是**（防火墙） | 凭据走环境块注入；网络暂标 UNVERIFIED |

---

## 6. 当前状态

| 项 | 状态 |
|---|---|
| `A0` | **BLOCKED**（一键脚本 `runtime-001\impl\a0-probe-run.ps1` 已就绪，待管理员运行） |
| `A1` | **PENDING**（本文为执行细节补充） |
| `A2`/`A3`/`A5`/`A6`/`A7` | **PENDING**（前置未满足） |
| `A4` | **已裁定：禁止读取**（不得重开） |

**A1 未获批前，不创建任何账户/组、不创建 DATA_ROOT、不改任何 ACL。**

---

## 7. A0 结项情况（2026-12-04 补充）

### 7.1 A0 功能验证：**已撤回**（RUNTIME-46 重判为证据不足）

| 证据目录 | 结果 |
|---|---|
| `evidence/a0-probe/20261204T043633Z/` | 10 项功能测试全 PASS，`A0-CLEANUP` FAIL |
| `evidence/a0-probe/20261204T044120Z/` | 10 项功能测试全 PASS，`A0-CLEANUP` FAIL |

两轮均实测到：

| 结论 | 证据字段 |
|---|---|
| 跨账户启动可用 | `T-CROSS-01.owner = DESKTOP-V42JQB9\dsh-probe` |
| `LOGON_WITH_PROFILE` 生效 | `T-CROSS-02.observedOwner` == `expectedOwner` |
| 跨账户 stdio 两条路皆可 | `T-STDIO-01.markerSeen=true`（`ProcessStartInfo` 凭据重载 + 重定向）、`T-STDIO-02.markerSeen=true`（`CreatePipe`+`STARTF_USESTDHANDLES`） |
| 跨账户 Job 可用 | `T-JOB-01.isInJob=true`、`waitAfterTerminate=0`；`T-JOB-02.probeCmdAfter=0`（三层树全回收） |
| PID 三元组可采 | `T-REC-01.identity` = pid + startUtc + owner |

> ⛔ **本节 7.1 的结论已于 2026-12-04 13:12 撤回（RUNTIME-46）。**
> 按 `RUNTIME-46` 新判据重判三轮历史证据：`T-CROSS-01`（`WAIT_TIMEOUT`/`259=STILL_ACTIVE`）、`T-STDIO-01/02`（`owner=null`）、`T-JOB-02`（仅数 `cmd.exe`、无 Job PID 列表）**均不满足 PASS 条件**。
> **A0 未结项**；必须用 v10 脚本（`77A004AD…6B54`）重跑取得合格证据后，本材料才具备提交条件。
> 仍成立：`T-CROSS-02`（属主身份）、`T-CROSS-04`（句柄终止）、`T-JOB-01`（后两轮）、`T-REC-01`。
**A0 ≠ OS 级隔离成立**：探针账户未入任何隔离组、无任何 ACL 授权，且新建标准账户仍继承 `F:\DSH` 的 `Authenticated Users:Modify`。
**A0 通过 ≠ A1 已获批准**。

### 7.2 A0 遗留的清理问题（已定性，不影响机制结论）

`A0-CLEANUP` 未能删除 `C:\Users\<probe>` 目录，根因经提权实测确认为：

> **`UsrClass.dat`（每用户 class hive `HKU\<SID>_Classes`）在账户删除后仍被 Windows 持有，直到下次启动。**

证据：`Remove-Item` 原文 `文件"UsrClass.dat"正由另一进程使用`；`Win32_UserProfile.Delete()` 同样报 `另一个程序正在使用此文件`。
已排除：权限（`Administrators:FullControl`、无 Deny）、junction（v5 以 `rd /s /q` 解决）、主 hive 未卸载（`HKU\<SID>` 已不存在）。

**处置**：重启一次使系统释放 `UsrClass.dat`，再执行 `-CleanupOnly` 即可清空；本轮已按此路线推进。

### 7.3 由此产生的 A1 硬约束（必须写入设计）

> **「每个任务新建一个临时账户、用完即删」的模式在 Windows 上不可持续**——必然留下被 `UsrClass.dat` 锁定的 profile 目录，且每次运行还会因重名产生 `.000/.001` 副本。

因此 A1 的账户模型必须调整为：

| 约束 | 内容 |
|---|---|
| **C-A1-1 账户池常驻** | `dsh-worker-1`、`dsh-worker-2`、`dsh-reviewer` **一次性创建后长期存在**，不随任务建删 |
| **C-A1-2 不按任务删账户** | 任务结束只清任务目录（worktree / 交付物），账户与 profile 保留 |
| **C-A1-3 删除账户须在维护窗口** | 若确需回收账户，安排在重启前或维护窗口，并在重启后清 profile 残留 |
| **C-A1-4 槽位数量固定** | 首期固定 3 账户，不动态扩容；扩容需另行审批（对齐 `RUNTIME-34`） |
| **C-A1-5 保留 `a0-stale-*` 清理规程** | 若出现被占用 profile，改名移出命名空间，重启后删除 |

> 这五条不改变 A1 的规模与权限矩阵，只改变了**生命周期语义**：从"一次性"改为"常驻 + 维护窗口回收"。
> 因此 A1 的执行清单（§1.1）与回滚（§1.2）内容不变，但**审批时须连同本节一并确认**。

### 7.4 A0 最终验收清单（待重启后的闭环运行回填）

| 项 | 状态 |
|---|---|
| 10 项功能测试 | ✅ 已两轮复现 |
| `A0-CLEANUP` | ⏳ 待重启后闭环 |
| 账户删除 | ✅ 已确认（两轮均 `accountDeleted=true`） |
| 零越界（未改既有 ACL / 未建组 / 未建 DATA_ROOT） | ✅ 已自证 |
| 证据入库 | ✅ `evidence/a0-probe/` + `evidence/a0-verify/` |
---

## 8. RUNTIME-46 之后的 A1 前置条件（状态同步）

### 8.1 A1 的前置条件不再满足

`RUNTIME-46` 重判后，A1 的入口条件从「A0 通过」变回「A0 待重跑」：

| 前置条件 | 状态 |
|---|---|
| A0 跨账户机制取得合格证据 | ⛔ **未满足**（`T-CROSS-01` / `T-STDIO-01/02` / `T-JOB-02` 均 UNVERIFIED） |
| A0 脚本判据符合 R46 要求 | ✅ 满足（v10，`77A004AD…6B54`，14 项断言全 PASS） |
| 历史证据未被篡改 | ✅ 满足（`r46-verify.ps1` 只读重判，原件未动） |
| 账户池常驻约束（C-A1-1~C-A1-5） | ✅ 已在 §7.3 写明 |

### 8.2 因此

> **本材料当前状态：`DRAFT - 不具备提交条件`。**
> 需先用 v10 重跑 A0 取得合格证据，再由负责人复核后转为 `READY FOR APPROVAL`。

### 8.3 重跑后 A1 规模与矩阵不变

`RUNTIME-34` 的裁定（`DSH-ISOLATED` + `DSH-WORKERS` 两组、首期 3 账户
`dsh-worker-1`/`dsh-worker-2`/`dsh-reviewer`、§7.3 五条常驻约束）**不受本轮影响**，
仅「入口条件」与「A0 状态」同步更新。
