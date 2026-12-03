# RUNTIME-20 独立 Windows 身份隔离架构设计

**任务编号**：`DSH-RUNTIME-002`
**修订**：`R2`（2026-12-04 00:30，基线 `main@2805f7e`）
**R2 架构原则变化**：① Worker/Reviewer 对 `F:\DSH` **连读也禁止**（A4 既定）→ P1 掩码改 `(F)`；② 盘符根 Deny **必须带 `(OI)(CI)`**（R1 的「无继承」无法阻止删除子对象，见 RUNTIME-21 §5.3）；③ `DSH_HOME` 改到 `tmp\worker-N\home\<TASK-ID>`（`logs` 对 Worker 不可写）；④ Reviewer 授权必须可撤销（新增 §3.4.1 机制）；⑤ read-only 通道**只防篡改不防泄露**（实测，见 RUNTIME-28）。
**基线**：`main@273fade`（R3 复核基线；R1/R2 历史基线见各文档修订行）
**设计性质**：安全架构设计 + 只读调查；**不是系统权限变更授权**
**时间**：2026-12-03 23:32 – 23:55

---

## 0. 结论摘要

| 问题 | 结论 |
|---|---|
| 路线 C（独立标准账户 + DACL）能否表达所需边界？ | **模型上可以**（DACL 完全能表达身份维度）；但当前 `F:\` 根 ACL 会让**任何新标准账户**自动获得 `F:\DSH` 及其全部子目录的 Modify |
| 父目录 ACL 是否必须改？ | **是，必须改**。只保护 `F:\DSH\DSH-DATA` 不够——`F:\` 根对 `Authenticated Users` 授予 Modify 且可继承 |
| 是否存在**提权通道**？ | **有，且是严重问题**：`F:\DeepSeek Harness\DeepSeek Harness.exe` 与 `app.asar` 对 AU 可写 → Worker 可替换 DSH 二进制，下次 Main 启动即以 Main 身份执行 |
| 推荐身份模型 | **模型 A（每角色独立标准账户）**，配合 `CreateProcessWithLogonW` + 凭据管理器 |
| 是否需要管理员 | **需要一次性管理员操作**（建账户、改 `F:\DSH` 与 DSH 安装目录 ACL） |
| 是否可放弃路线 C | **不必放弃**，但必须把「父目录 + DSH 安装目录」纳入变更范围 |

---

## 1. 身份模型比较

### 1.1 模型 A：每角色独立 Windows 标准账户（推荐）

```text
dsh-worker-a   → Worker A（任务 1）
dsh-worker-b   → Worker B（任务 2）
dsh-reviewer   → Reviewer
```

| 维度 | 评估 |
|---|---|
| 身份区分 | ✅ 每个账户独立 SID，DACL 可按 SID 精确授权 |
| 并发扩展 | ⚠️ 每并发 Worker 一个账户；建议**固定 4 账户池按槽位复用**（A1–A4），并发上限 = 账户数 |
| 凭据传递 | 用 Windows 凭据管理器（DPAPI）存取；`CreateProcessWithLogonW` 用内存中的明文只在调用瞬间存在，**不写脚本、不写日志、不进命令行、不进环境变量** |
| 子进程继承 | ✅ Windows Token 随进程创建继承；`pwsh`/`cmd`/.NET 子进程都是同一 Token，**无法自行提权** |
| 进程回收 | `taskkill /T /F /PID` 已有实测；账户本身不需回收（槽位复用） |
| 权限残留 | 槽位复用时上一任务的目录必须**归档后置为只读**，新任务用新目录 `worktrees\<TASK-ID>`，靠**目录**隔离而非账户隔离 |
| 成本 | 4 个账户 + 一次性 ACL 配置 |

**关键**：账户池是**槽位**语义（`dsh-worker-1..4`），不是**任务**语义。任务间靠不同目录 + 不同 ACL 隔离；同一槽位的两个任务不能在时间上重叠。

### 1.2 模型 B：受限令牌 / AppContainer（作为增强，不单独使用）

| 机制 | 本机可用性 | 评估 |
|---|---|---|
| `CreateRestrictedToken` | ✅ advapi32 已导出 | 只减权，**不改变用户 SID**；同 SID 的 Worker 之间仍无法靠 DACL 区分 → **不满足 §2 要求** |
| AppContainer（`CreateAppContainerProfile`） | ✅ userenv.dll 已导出；Win11 22631 支持 LPAC | 每个 AppContainer 有独立 SID（`S-1-15-2-…`），**可区分**；但 AppContainer 对文件系统的访问默认极窄，需要 capability SID 授权；DSH 在 AppContainer 内能否启动（Electron + asar + node）**未验证** |
| Job Object | ✅ | 只做进程树回收，不做文件隔离 |

**结论**：模型 B 的 AppContainer 路径**理论可行且有独立 SID**，但对 DSH 这种 Electron 应用风险高（可能直接起不来），且需要大量 capability 授权 → 记为**备选**，不作为首选。

### 1.3 模型 C：虚拟化（VM / 容器）

隔离最强，但 DSH 需在 VM 内运行、需要文件同步机制、成本最高。**不推荐本轮**。

### 1.4 选型结论

> **模型 A（独立标准账户池，槽位 1–4）+ 模型 B 的 Job Object 做进程回收。**
> 不采用 AppContainer（DSH 兼容性未验证）；不采用单一 `dsh-worker` 账户（无法区分 Worker 间）。

---

## 2. Token 与权限继承模型

### 2.1 每个 Worker 进程的 Token 应具备

| 项 | 期望值 | 采集方式 |
|---|---|---|
| 用户 SID | 对应槽位账户 SID（`S-1-5-21-…-10xx`） | `whoami /user`、`[WindowsIdentity]::GetCurrent().User` |
| 组 SID | Users、Authenticated Users、Everyone、INTERACTIVE、CONSOLE LOGON 等 | `whoami /groups` |
| Restricted SIDs | 无（标准账户不加 restricting SIDs） | `whoami /groups` 中是否出现 `Restricted` 标记 |
| Integrity Level | **Medium**（默认）；**不得**为 High | `whoami /groups` 中 `Mandatory Label\Medium` |
| 特权 | 默认标准用户集（`SeChangeNotify`、`SeShutdown`、`SeUndock`、`SeIncreaseWorkingSet`、`SeTimeZone`）；**不得有** `SeSecurityPrivilege`/`SeTakeOwnership`/`SeDebug`/`SeImpersonate` | `whoami /priv` |
| 是否管理员 | **false** | `[WindowsPrincipal].IsInRole(Administrator)` |
| PID / 父 PID | 真实 DSH PID + 启动器 PID | `Get-CimInstance Win32_Process` |
| 实际运行账户 | 槽位账户名 | `Win32_Process.GetOwner()`（已实测可非提权调用） |

### 2.2 继承关系

```text
Main (wu'lei, 管理员组 deny-only, Medium)
  └─ 启动器 (wu'lei)  → CreateProcessWithLogonW(账户=槽位, 密码)
       └─ dsh.exe (Token = 槽位账户, Medium, 无提权特权)
            └─ pwsh / cmd / node 子进程  → 同一 Token（Windows 强制）
```

**Windows 保证**：子进程默认继承父进程 Token，且标准用户无法通过任何 API 改变自身 Token 的用户 SID（`CreateProcessWithTokenW` 需要 `SeImpersonate`；`CreateProcessWithLogonW` 需要凭据）。**这是 OS 级保证，不是 DSH 保证。**

### 2.3 为何不能靠「不同进程 / 不同 Session / 不同 HOME / 不同 cwd」代替

| 手段 | 为什么不够 |
|---|---|
| 不同进程 | 同一 SID，DACL 无法区分 → 能互相写 |
| 不同 Session | Session 只影响桌面/窗口站，不影响文件 DACL |
| 不同 `USERPROFILE` | 只改应用层路径解析，OS 不据此鉴权 |
| 不同 cwd | cwd 只是相对路径起点，绝对路径可绕过 |

**只有用户 SID 不同，DACL 才能区分。** 这是本设计的核心论点。

---

## 3. 进程启动方式比较

| 方式 | 需要什么 | 优点 | 缺点 | 结论 |
|---|---|---|---|---|
| **`CreateProcessWithLogonW`** | 账户明文密码（内存中） | 不建服务、不建计划任务；直接得到目标账户 Token；父进程是启动器 | 密码需临时在内存；需 `LOGON_WITH_PROFILE` 才能加载用户 profile | ✅ **推荐** |
| `runas /savecred` | 首次人工输入 | 简单 | `/savecred` 把凭据存进凭据管理器且**任何同用户进程可用**；无 `/savecred` 则交互式，不能自动化 | ❌ 不用于自动化 |
| 计划任务（`schtasks /RU`） | 创建任务（可存密码） | 稳定、可远程管理 | 需管理员创建；任务定义本身是攻击面；`schtasks` 查询在非提权下已失败（`exit -1`） | 备选 |
| 服务 | 管理员安装 | 最稳 | 常驻高权限 → 违反负责人「不优先建设长期高权限服务」原则 | ❌ |
| AppContainer + `PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES` | 复杂 | 独立 SID、无密码 | DSH 兼容性未验证 | 备选 |

### 3.1 推荐启动链

```text
Main (Dsh shell)
  └─ Start-IsolatedWorker.ps1  (以 wu'lei 运行)
       ├─ 从凭据管理器读取槽位账户密码（DPAPI，Scope=LocalMachine 或 CurrentUser）
       ├─ CreateProcessWithLogonW(
       │      user=DSH-WORKER-1, domain=., password=<内存>,
       │      LOGON_WITH_PROFILE,
       │      cmdline = "DeepSeek Harness.exe --expose-internals <cli.js> --profile headless ...",
       │      cwd = F:\DSH\DSH-DATA\worktrees\<TASK-ID>)
       ├─ 记录真实 PID / 父 PID / 启动时间
       ├─ Job Object 绑定（KILL_ON_JOB_CLOSE）
       └─ 超时 → taskkill /T /F /PID
```

**为什么不用 `runas`**：`runas` 无法在脚本里提供密码（除非 `/savecred`，而那会把凭据暴露给同用户任意进程），且无法拿到稳定 PID 做进程树回收。

### 3.2 凭据安全方案

| 风险 | 措施 |
|---|---|
| 密码写入脚本/日志/环境变量 | **禁止**。密码只存在于 `SecureString` → `Marshal.SecureStringToGlobalAllocUnicode` → 用完立即 `ZeroFreeGlobalAllocUnicode` |
| 密码出现在命令行 | `CreateProcessWithLogonW` 的密码是**参数**不是命令行，`Win32_Process.CommandLine` 看不到；但仍需在报告中说明 |
| 密码被其他进程读取 | 用凭据管理器（`CredRead`/`CredWrite`，`CRED_TYPE_GENERIC`，`CRED_PERSIST_LOCAL_MACHINE`）；只有本机 SYSTEM/管理员可解 |
| 账户被 Worker 自己利用 | 槽位账户是标准用户，无 `SeImpersonate`、无管理员组，无法读凭据管理器中的他人条目 |
| 账户留存在系统 | 槽位固定 4 个，不按任务创建；任务结束不删账户（删除会丢 profile） |

---

## 4. 父目录 ACL 问题（本任务最关键的部分）

### 4.1 实测事实

`F:\` 根 SDDL：

```text
O:SYG:SYD:
 (A;OICIIO;SDGXGWGR;;;AU)      ← 继承给所有子对象：DELETE + GENERIC_EXECUTE/WRITE/READ
 (A;;0x1301bf;;;AU)            ← 对 F:\ 自身：Read/Write/Append/Delete/Synchronize
 (A;;FA;;;SY) (A;OICIIO;GA;;;SY)
 (A;OICIIO;GA;;;BA) (A;;FA;;;BA)
 (A;;0x1200a9;;;BU) (A;OICIIO;GXGR;;;BU)
```

**含义**：任何 **Authenticated Users** 成员（= 任何新建的标准账户）在 `F:\` 下：

| 能力 | 有无 | 依据 |
|---|---|---|
| 读/写/删除 `F:\DSH` 下的文件 | **有** | AU Modify 继承 |
| 在 `F:\DSH` 下创建文件/子目录 | **有** | `FILE_ADD_FILE`/`FILE_ADD_SUBDIRECTORY`（0x2/0x4） |
| 删除 `F:\DSH` 下的子目录（其本身） | **有** | 子对象继承 `DELETE`（0x10000） |
| 删除 `F:\DSH` 下的子目录（通过父级 DELETE_CHILD） | **无** | 0x40 不在掩码内 |
| 修改 `F:\DSH` 的 ACL | **无** | 无 `WRITE_DAC`（0x40000） |
| 取得所有权 | **无** | 无 `WRITE_OWNER`（0x80000） |

`F:\DSH` 本身：`protected=False`、8 条全部继承、0 条显式、**0 条 deny**。
`F:\DSH\test_demo` 等现有子目录：同样 `protected=False`、8 条继承、0 显式、0 deny。

### 4.2 严重问题：DSH 安装目录对 AU 可写

| 路径 | AU 权限 | 后果 |
|---|---|---|
| `F:\DeepSeek Harness\DeepSeek Harness.exe` | **Modify** | Worker 可**替换 DSH 可执行文件** |
| `F:\DeepSeek Harness\resources\app.asar` | **Modify** | Worker 可**篡改 DSH 代码** |

**这是一条真实的提权通道**：Worker 篡改 `app.asar` → 下次 Main 启动 DSH → 恶意代码以 **Main 的身份**执行。

**必须在路线 C 的变更范围内修复**，否则「Worker 不能写 Main 的目录」这条根本不成立——Worker 能写 Main 运行的程序本身。

### 4.3 现有项目目录影响面

| 目录 | 内容 | 若收紧 AU 权限的影响 |
|---|---|---|
| `F:\DSH\test_demo` | 当前工作区（治理材料 + 证据） | 当前用户是属主，**不受影响**；其他标准用户失去写权限（本来也不该有） |
| `F:\DSH\agent-pipeline` | 其他项目 | 同上 |
| `F:\DSH\liveblog-sphere` | 其他项目 | 同上 |
| `F:\DSH\cache` / `tmp` | 缓存/临时 | 当前用户不受影响 |
| `F:\DSH\onedrive-removal` | 备份数据 | 同上 |

**关键判断**：这些目录的属主都是 `wu'lei`（当前用户），`WRITE_DAC` 隐含在属主身份里。收紧 AU 权限**不会影响当前用户的正常使用**——它只影响「其他标准账户」。这是可以做的最小改动。

### 4.4 可选方案

| 方案 | 做法 | 影响 | 评价 |
|---|---|---|---|
| P-1 在 `F:\DSH` 上加 **Deny ACE**（针对隔离身份组） | `icacls F:\DSH /deny DSH-ISOLATED:(OI)(CI)(F)` | 只影响隔离组；当前用户不受影响 | ✅ **推荐**：最小、可回滚。**R3 定稿：含读禁止，掩码 `(F)`** |
| P-2 把 `F:\DSH` 的 AU 继承改为显式（`PROTECTED_DACL` + 显式 ACE） | 移除 AU 继承，显式给 SYSTEM/Administrators/wu'lei | 影响**所有**标准账户；若将来有合法共享需求会冲突 | 更强但影响面大 |
| P-3 只保护 `DSH-DATA` | 不动父目录 | **不够**：Worker 仍能写 `test_demo` 等，也能写 DSH 安装目录 | ❌ |

**推荐 P-1 + 单独处理 DSH 安装目录**（对安装目录也用 P-1 同样的 Deny ACE）。

### 4.5 为什么 `PROTECTED_DACL` 不自动解决问题

`PROTECTED_DACL`（`AreAccessRulesProtected = true`）只**阻止继承进入该目录**，它不阻止：

- 通过父目录的 `DELETE_CHILD` 删除该目录（本例 AU 无 0x40，但其他场景可能有）；
- 通过**绝对路径**访问该目录（访问控制仍按目标对象自己的 DACL 判定，这点是对的）；
- 对**同级目录**（`test_demo` 等）的访问——它们仍继承 AU Modify；
- 对 **DSH 安装目录**的写入。

所以必须分别处理：`DSH-DATA` 用 PROTECTED_DACL；父目录 `F:\DSH` 用 Deny ACE；DSH 安装目录单独用 Deny ACE。

---

## 5. Reviewer 的受控输出通道

**约束**：Reviewer 不得写 `evidence`/`governance`，也不得写 Worker 交付目录。

**设计**：

```text
Reviewer 进程（dsh-reviewer，只读）
  └─ 通过 stdin 收到任务 + 待审文件路径（只读打开）
  └─ 审查结论通过 **stdout** 返回（--json 的 final 事件）
       └─ Main 捕获 stdout → 写入 logs\<TASK-ID>\reviewer-raw.jsonl
       └─ Main 复核后，若采纳 → 由 Main 写入 evidence\reviews\<TASK-ID>\
```

**实测支持**：上一轮 REV-1 / INT-REV / REV-3 的 Reviewer 全部**没有写过任何文件**（`fsChanged=0`），结论完全通过 `final` 事件返回。这条通道已被证明可用。

**Reviewer 权限**：对 `worktrees\<TASK-ID>` 只读；对 `evidence`/`governance` **无任何权限**；对 `tmp`/`cache` 无权限（避免留下中间产物）。

---

## 6. tmp / cache 的共享问题

| 目录 | 建议 | 理由 |
|---|---|---|
| `tmp` | **每槽位一个子目录** `tmp\worker-1\`，ACL 只给该槽位 | 共享可写目录会成为越界通道（Worker A 写入、Worker B 读取或替换） |
| `cache` | **只读共享**（Main 写，所有 Worker 读） | 缓存内容若能被 Worker 写，可被投毒 |

**明确**：不允许「所有 Worker 共用一个可写 tmp」。

---

## 7. 未解决 / 待验证

| 项 | 状态 | 说明 |
|---|---|---|
| AppContainer 内能否运行 DSH（Electron + asar） | **未验证** | 需实际尝试，风险高 |
| `CreateProcessWithLogonW` 在非提权下能否成功 | **未验证** | 文档上普通用户可调用；需实测 |
| 新账户首次登录会创建 `C:\Users\<acct>` profile（约 100–300 MB） | **已知副作用** | 需在审批材料中说明 |
| `schtasks` 非提权下查询失败（`exit -1`） | 已观察到 | 计划任务路线可靠性存疑 |
| `C:\Windows\Temp` ACL 读取被拒 | 已观察到 | 需在测试矩阵中单独验证 Worker 是否可写 |
