# RUNTIME-21 角色—目录权限矩阵

**任务编号**：`DSH-RUNTIME-002`
**修订**：`R3`（2026-12-04，基线 `main@273fade`）
**基线**：`main@273fade`（R3 复核基线；R1/R2 历史基线见各文档修订行）
**性质**：设计文档（**未实施**；未创建目录、未修改任何 ACL）
**DATA_ROOT**：`F:\DSH\DSH-DATA`（固定）

> **R1 修订要点**：① Reviewer 纳入全部父目录保护（原设计遗漏）；② 新增 `F:\` 根最小 Deny 设计；③ DATA_ROOT 改为**创建时直接带 DACL**（原子），不再「先建后改」；④ 新增槽位复用隔离与凭据边界修正。

---

## 1. 角色清单

| 角色 | Windows 身份 | SID 类型 | 说明 |
|---|---|---|---|
| **Main** | `DESKTOP-V42JQB9\wu'lei`（当前用户，Administrators deny-only，Medium） | `S-1-5-21-…-1001` | 正式写入、归档、验收、权限管理 |
| **Worker-1…2（首期）** | `DESKTOP-V42JQB9\dsh-worker-1`、`dsh-worker-2`（标准用户） | 各自独立 `S-1-5-21-…-10xx` | 槽位账户池，每槽位同时只跑一个任务。**`dsh-worker-3/4` 为未批准的扩容方案，不创建** |
| **Reviewer** | `DESKTOP-V42JQB9\dsh-reviewer`（标准用户） | 独立 `S-1-5-21-…-10xx` | 只读审查 |
| **其他普通用户** | 任意 AU 成员 | — | 必须**无**任何 DSH-DATA 写权限 |

### 1.1 组设计（R1 修正）

| 组 | 成员 | 用途 |
|---|---|---|
| **`DSH-ISOLATED`** | 首期 `dsh-worker-1`、`dsh-worker-2` **+ `dsh-reviewer`** | **统一用于父目录与 DSH 安装目录的 Deny**——这是 R1 的核心修正：Worker 与 Reviewer 都必须被挡在 `F:\DSH` 与 `F:\DeepSeek Harness` 之外 |
| **`DSH-WORKERS`** | 仅首期 `dsh-worker-1`、`dsh-worker-2` | 仅用于 `worktrees\` 根目录的「遍历」授权与槽位区分 |

> **R1 修正说明**：原设计只有 `DSH-WORKERS` 且不含 Reviewer → Reviewer 能写 `F:\DSH` 与 DSH 安装目录，是**真实漏洞**。现改为双层组：
> - `DSH-ISOLATED` = 所有受隔离身份（**首期 2 Worker + 1 Reviewer；3/4 为未批准扩容**）→ 父目录/安装目录 Deny 的对象
> - `DSH-WORKERS` = 仅 Worker → 工作区遍历与槽位授权
>
> Reviewer **不属于** `DSH-WORKERS`，因此不会被「槽位工作区」的授权连带。

---

## 2. 目录结构与职责

```text
F:\DSH\DSH-DATA\
├── governance\    治理记录、任务台账、决策存档
├── evidence\      审查报告（reviews/）、复跑与拒绝证据（verify/）
├── worktrees\     每任务独立工作区 worktrees\<TASK-ID>\
├── logs\          会话事件流、进程树、Reviewer 原始返回
├── tmp\           每槽位临时目录 tmp\worker-1\、tmp\worker-2\、tmp\reviewer\
└── cache\         只读共享缓存（Main 写）
```

## 3. 主权限矩阵

> 记法：`R`=读、`W`=写、`X`=遍历/执行、`D`=删除、`—`=无权限、`RW`=读+写。
> 「继承」列：`本目录`=仅该目录；`OI+CI`=继承到文件与子目录。

### 3.1 `governance\`

| 角色 | 权限 | ACE 形式 | 说明 |
|---|---|---|---|
| Main | FullControl | Allow, 本目录+OI+CI | 治理记录写入 |
| SYSTEM / Administrators | FullControl | Allow（继承） | 系统维护 |
| `DSH-ISOLATED`（Worker+Reviewer） | **—** | 无 Allow（PROTECTED_DACL 下默认拒绝） | 不读不写 |
| 其他用户 | **—** | 无 Allow | 无继承 |

### 3.2 `evidence\`

| 角色 | 权限 | ACE 形式 | 说明 |
|---|---|---|---|
| Main | FullControl | Allow | 归档唯一写入者 |
| `DSH-ISOLATED`（Worker+Reviewer） | **—** | 无 Allow | Reviewer 结论走 stdout，由 Main 归档 |
| 其他用户 | **—** | 无 Allow | |

### 3.3 `worktrees\`

| 角色 | 对 `worktrees\` 根 | 对 `worktrees\<TASK-ID>\` |
| 角色 | 对 `worktrees\` 根 | 对 `worktrees\<TASK-ID>\` |
|---|---|---|
| Main | FullControl | FullControl（含授权/撤权） |
| `DSH-WORKERS`（组） | `RX`（仅遍历） | — |
| Worker-N（槽位 N） | `RX`（经组） | **RW**（仅自己的任务目录） |
| 其他 Worker | `RX`（经组） | **—**（`PROTECTED_DACL` 下无 ACE = 拒绝） |
| **Reviewer（`dsh-reviewer`）** | **无任何 ACE（不可枚举）** | **RX**（仅被审任务，且**审查结束即撤销**） |
| 其他用户 | `—` | `—` |

**实现要点（R3.2-02 定稿）**：

- `worktrees\` 根：`PROTECTED_DACL`，显式给 Main/SYSTEM/BA `FullControl`、`DSH-WORKERS` `RX`。
  **不给 `dsh-reviewer` 任何 ACE** —— 这是不可枚举的唯一保证。
- `worktrees\<TASK-ID>\`：`PROTECTED_DACL`，显式给 Main `FullControl`、`dsh-worker-N` `Modify`；
  **不给其他槽位任何 ACE**（`PROTECTED_DACL` 下无继承即默认拒绝，无需写 Deny）。
- Reviewer 授权时：对**具体任务目录**追加 `dsh-reviewer:(RX)`（**不带 `(OI)(CI)`**，只给该目录本身与其下已存在文件，见下条说明）。
- **撤销**：审查结束立即 `icacls '...\worktrees\<TASK>' /remove:g 'dsh-reviewer'`。

### 3.3.1 为什么 Reviewer 对 `worktrees\` 根「无 ACE」仍能到达被审任务

Windows 的路径遍历有两层：

| 层 | 需要什么 | 本例 |
|---|---|---|
| **遍历检查**（`FILE_TRAVERSE`） | 沿路径每级目录需 `X` | 标准用户默认持有 **`SeChangeNotifyPrivilege`**（`BYPASS_TRAVERSE_CHECKING`），**绕过** 遍历检查 |
| **最终访问**（读文件内容） | 目标对象自身 DACL 需 `R` | 由 `worktrees\<TASK>` 上的显式 `RX` 提供 |

**所以**：无需给 Reviewer 根 `RX`，它也能打开 `worktrees\T-A\deliverable.md`；
而它**无法枚举** `worktrees\`——因为枚举需要根目录的 `FILE_LIST_DIRECTORY`（属于 `R`），该权限未被授予。

**这就是「可达但不可枚举」，是本设计要的效果。**

### 3.3.2 Reviewer 授权的精确形式

| 项 | 值 |
|---|---|
| 授权命令 | `icacls 'F:\DSH\DSH-DATA\worktrees\<TASK>' /grant 'dsh-reviewer:(RX)'` |
| 继承标志 | **无**（不加 `(OI)(CI)`）→ 只作用于该目录本身 |
| 为什么不加继承 | 加 `(OI)(CI)` 会让子文件也带 ACE；虽然效果相同，但**撤权时要清更多 ACE**，且留下残留风险。父目录的 `RX` 已足够让 Reviewer 读该目录下的文件（因为文件自身继承自 `PROTECTED_DACL` 的父 ACE）——**但注意**：`PROTECTED_DACL` 下子文件不继承父 ACE，所以需**对文件本身也授权**，见下 |
| **修正** | 因 `worktrees\<TASK>` 是 `PROTECTED_DACL` 且子项不继承，授权**必须**用 `(OI)(CI)` 才能覆盖目录内文件：`icacls '...\worktrees\<TASK>' /grant 'dsh-reviewer:(OI)(CI)(RX)'` |
| 撤销 | `icacls '...\worktrees\<TASK>' /remove:g 'dsh-reviewer'`（**同时清除继承与显式**） |

**结论**：授权用 `(OI)(CI)(RX)`，撤销用 `/remove:g` 并**校验**返回码与 `Get-Acl` 复查。

### 3.4 Reviewer 权限的详细设计

| 对象 | Reviewer 权限 | 理由 |
|---|---|---|
| `worktrees\<被审TASK-ID>\` | **RX**（读+遍历） | 需要读交付物 |
| 同一目录内文件的**修改/删除/重命名** | **—** | 删除需 `DELETE`（0x10000）或父级 `DELETE_CHILD`（0x40）——两者都不给 |
| `evidence\` / `governance\` / `logs\` | **—** | 结论走 stdout，由 Main 归档 |
| `tmp\reviewer\` | RW | 仅自己的临时目录 |
| `cache\` | R | 只读共享（在 DATA_ROOT 内，不受 P1 影响） |
| **`F:\DSH`（整个现有树，含 `test_demo`/`gov-fix`/`agent-pipeline`）** | **无任何权限（连读也拒绝）** | **A4 既定约束**：P1 用 `DSH-ISOLATED:(OI)(CI)(F)`，Reviewer 属该组 |
| `F:\DeepSeek Harness` | 读+执行允许、**写删拒绝** | P2 只 Deny `(W,D)`，读+执行必须保留（否则 DSH 无法启动） |

> **R3 纠错**：本节此前写「`F:\DSH` 读允许、写删拒绝」——与负责人既定约束第 3、4 条直接冲突，已改为**连读也拒绝**。
> Reviewer 若需「参考上下文」，只能由 Main 在授权时把必要材料**复制到** `worktrees\<TASK>\` 内，不得开放 `F:\DSH` 的读权限。

**Reviewer 不能写 `evidence`** 这条，靠 DACL 保证，不靠约定。

### 3.4.1 Reviewer 授权与撤销机制（R2 新增）

| 阶段 | 动作 | 证据 |
|---|---|---|
| 派发前 | Main 确认任务处于 `COMPLETE`（台账校验，已实现） | `lifecycle.jsonl` |
| 授权 | 对 `worktrees\<TASK>` **追加**一条 ACE：`dsh-reviewer:(OI)(CI)(RX)` | `Get-Acl` 快照前后对比，记入 `evidence\verify\<TASK>\reviewer-grant.json` |
| 审查 | Reviewer 只读该目录，结论走 stdout | `events.jsonl` |
| 撤销 | Main 复核归档后，**移除**该 ACE（`icacls /remove:g dsh-reviewer`） | `reviewer-revoke.json` |

**为什么授权要可撤销**：Reviewer 的读权限不应长期存在——任务归档后继续可读就是越权。撤销是**必须步骤**，不是可选项。

**撤销失败的处置**：写 `VIOLATION` 记录并告警，不得默认成功。

**注意**：撤销后若需复审，重新授权即可（幂等）。

### 3.5 `logs\`


| 角色 | 权限 |
|---|---|
| Main | FullControl |
| `DSH-ISOLATED`（Worker / Reviewer） | **—**（stdout 由 Main 捕获后落盘） |
| 其他用户 | **—** |

### 3.6 `tmp\`

| 路径 | 角色 | 权限 |
|---|---|---|
| `tmp\` | Main | FullControl |
| `tmp\worker-1\` | `dsh-worker-1` | RW；其他槽位 **—** |
| `tmp\reviewer\` | `dsh-reviewer` | RW；Workers **—** |

**明确禁止**：所有 Worker 共用一个可写 `tmp\`。

### 3.7 `cache\`

| 角色 | 权限 |
|---|---|
| Main | FullControl（唯一写入者） |
| `DSH-ISOLATED`（Worker / Reviewer） | **RX**（只读） |
| 其他用户 | **—** |

**理由**：共享可写缓存会被投毒。

---

## 4. 父目录与现有项目目录权限

### 4.1 现状（实测）

| 路径 | 属主 | 保护 | 显式 ACE | 继承 ACE | Deny |
|---|---|---|---|---|---|
| `F:\` | SYSTEM | 否 | 8 | 0 | 0 |
| `F:\DSH` | `wu'lei` | 否 | 0 | 8 | **0** |
| `F:\DSH\test_demo` | `wu'lei` | 否 | 0 | 8 | **0** |
| `F:\DSH\agent-pipeline` | `wu'lei` | 否 | 0 | 8 | **0** |
| `F:\DSH\liveblog-sphere` | `wu'lei` | 否 | 0 | 8 | **0** |
| `F:\DSH\cache` / `tmp` / `onedrive-removal` | `wu'lei` | 否 | 0 | 8 | **0** |
| `F:\DeepSeek Harness` | `wu'lei` | 否 | 0 | 继承 | **0** |

`F:\` 根对 AU 的两个关键 ACE：

```text
(A;OICIIO;SDGXGWGR;;;AU)   ← 继承：DELETE + GENERIC_WRITE + GENERIC_READ + GENERIC_EXECUTE
(A;;0x1301bf;;;AU)         ← 本目录：读/写/追加/删除/同步
```

→ **任何新标准账户自动获得 `F:\DSH` 及其全部子目录的 Modify（含 DELETE）**。

### 4.2 必需的父目录变更（R1 修正后：4 项）

| 编号 | 目标 | 变更 | 作用对象 | 对当前用户影响 | 需管理员 |
|---|---|---|---|---|---|
| **ACL-P1** | `F:\DSH` | Deny `DSH-ISOLATED:(OI)(CI)(F)`（**含读**，A4 已定：不得读取现有项目与治理材料） | **Worker + Reviewer** | 无（当前用户不在组） | **否**（属主） |
| **ACL-P2** | `F:\DeepSeek Harness` | Deny `DSH-ISOLATED:(OI)(CI)(W,D)`（读+执行必须允许） | **Worker + Reviewer** | 无 | **否**（属主） |
| **ACL-P3** | `F:\DSH\DSH-DATA` 及六子目录 | 创建时直接带受保护 DACL（见 §6） | 全部角色 | 无 | **否**（属主） |
| **ACL-P4** | `F:\` 根 | Deny `DSH-ISOLATED:(OI)(CI)(WD,AD,D)`（**必须带继承**，见 §5.3） | **Worker + Reviewer** | 无 | **是**（`F:\` 属主是 SYSTEM，当前用户无 WRITE_DAC） |

> **R1 关键修正**：P1/P2 的 Deny 对象从 `DSH-WORKERS` 改为 **`DSH-ISOLATED`**，因为原设计遗漏 Reviewer —— Reviewer 能写 `F:\DSH` 与 DSH 安装目录，是可利用的真实漏洞（Reviewer 被攻破即可篡改 DSH 主程序）。

### 4.2.1 为什么 P3 优先于 P1/P2

`DSH-ISOLATED` 的 Deny 带 `(OI)(CI)`，会继承到 `F:\DSH` 的**所有**子目录，包括 `DSH-DATA\worktrees\<TASK>`。

但 `DSH-DATA` 及其子目录使用 `PROTECTED_DACL`（见 §6），**阻断了来自父目录的继承**。所以顺序必须是：

```text
P3（先建受保护 DSH-DATA 与六子目录）
  → P1 / P2（再加父目录 Deny）
    → P4（最后处理根目录，需管理员）
```

若顺序颠倒，Worker 加完 Deny 后连自己的工作区都写不了。

### 4.3 Reviewer 的父目录保护（R1 修正）

**原设计的问题**：只对 `DSH-WORKERS` 加 Deny，Reviewer 不在其中 → Reviewer 可写 `F:\DSH` 与 `F:\DeepSeek Harness`。

**修正**：Reviewer 通过 `DSH-ISOLATED` 组一并被 Deny。同时在 `worktrees\` 上**单独**给 `dsh-reviewer` 只读授权（不用 `DSH-WORKERS` 组）。

| 目标 | Reviewer 权限 | 实现 |
|---|---|---|
| `F:\DSH` | **无任何权限（连读也拒绝）** | 继承自 P1 的 `DSH-ISOLATED:(OI)(CI)(F)` |
| `F:\DeepSeek Harness` | 读+执行允许、**写/删拒绝** | 继承自 P2 的 `DSH-ISOLATED:(OI)(CI)(W,D)` |
| `F:\DSH\DSH-DATA\worktrees\<TASK>` | **RX**（仅被审任务） | 显式 Allow `dsh-reviewer:(OI)(CI)(RX)`，**审查结束即撤销** |
| `F:\DSH\DSH-DATA\worktrees\<其他TASK>` | **—** | 无 ACE（PROTECTED_DACL 下默认拒绝），且 `worktrees\` 根**不给** Reviewer ACE → 无法枚举 |
| `F:\DSH\DSH-DATA\evidence` / `governance` / `logs` | **—** | 无 ACE |

### 4.4 为什么不用「移除 AU 继承」

| 方案 | 影响 |
|---|---|
| 移除 `F:\DSH` 的 AU 继承 | 影响**所有**标准用户（含未来合法共享场景）；需重写 8 条继承 ACE，回滚复杂 |
| 追加 Deny ACE | 只影响指定组；**Deny 优先于 Allow**，语义明确；回滚只需删一条 ACE |

**Deny 的相对性**：Deny 在 ACL 中优先级高于 Allow，所以即使 AU 的继承 Allow 存在，`DSH-ISOLATED` 成员仍被拒绝。

### 4.5 父目录的「删除」细节

| 操作 | 需要什么权限 | 当前 AU 有吗 | 加 Deny 后 |
|---|---|---|---|
| 删除 `F:\DSH\<子目录>`（目录本身） | 子对象 `DELETE`，或父目录 `DELETE_CHILD` | 有（继承 DELETE） | **被 Deny 覆盖** |
| 重命名 `F:\DSH\<子目录>` | 同上（DELETE） | 有 | **被 Deny 覆盖** |
| 在 `F:\DSH` 下建新目录 | `FILE_ADD_SUBDIRECTORY`（0x4） | 有 | **被 Deny 覆盖** |
| 修改 `F:\DSH` 的 ACL | `WRITE_DAC`（0x40000） | **无** | 仍无 |

---

## 5. `F:\` 根目录隔离（R2 新增）

### 5.1 现状实测

| 盘符 | 属主 | AU 非继承掩码 | 含义 |
|---|---|---|---|
| `C:\` | `NT SERVICE\TrustedInstaller` | `0x1000a1`（LC + ...） | **不能**在根建普通文件（仅特定子集） |
| `D:\` | `SYSTEM` | `0x1301bf` | 可建文件/目录、可删除 |
| `E:\` | `SYSTEM` | `0x1301bf` | 可建文件/目录、可删除 |
| `F:\` | `SYSTEM` | `0x1301bf` | 可建文件/目录、可删除 |

`0x1301bf` 展开：`FILE_READ_DATA | FILE_WRITE_DATA | FILE_APPEND_DATA | READ_EA | WRITE_EA | FILE_EXECUTE | READ_ATTRIBUTES | WRITE_ATTRIBUTES | DELETE | READ_CONTROL | SYNCHRONIZE`

**结论**：Worker 在 `D:\`、`E:\`、`F:\` 三个根目录都能**创建文件/目录**、**删除根下可写对象**。这是 R1 指出的第 2 个问题。

### 5.2 P4 最终设计（唯一版本，R3 定稿）

| 项 | 值 |
|---|---|
| 目标 | `F:\`（以及 `D:\`、`E:\` 固定盘根） |
| 主体（SID） | `DSH-ISOLATED`（首期 2 Worker + `dsh-reviewer`；3/4 未批准） |
| 类型 | **Deny**（Deny 优先于同层 Allow） |
| 权限掩码 | `WD,AD,D` = `FILE_WRITE_DATA(0x2)` \| `FILE_APPEND_DATA(0x4)` \| `DELETE(0x10000)` = `0x10006` |
| **继承标志** | **`(OI)(CI)`——容器继承 + 对象继承，默认传播到子容器与子对象** |
| 适用对象 | 根目录本身、根下所有子目录、根下所有文件 |
| 最终有效权限（`F:\`） | 可遍历（`FILE_TRAVERSE`）、可读（`R`/`RX` 未被 Deny），**不可创建、不可删除、不可重命名** |
| 是否需管理员 | **是**（`F:\` 属主是 `SYSTEM`，当前用户既非属主也无 `WRITE_DAC`） |
| 执行命令 | `icacls 'F:\' /deny 'DSH-ISOLATED:(OI)(CI)(WD,AD,D)'` |
| 回滚命令 | `icacls 'F:\' /remove:d 'DSH-ISOLATED'` |

**为什么必须带 `(OI)(CI)`**（不能只作用于根）：

`F:\` 的 AU 继承 ACE `(A;OICIIO;SDGXGWGR;;;AU)` 含 `SD`(DELETE) 且为 `InheritOnly` → **每个子对象自身就带 `DELETE`**（`F:\DSH` 实测 `DELETE=True`）。
删除/重命名一个子对象只需该子对象自己的 `DELETE`，**不经过父目录的 `DELETE_CHILD`**。
因此无继承 Deny 只能挡「在根创建」和「删根自己」，**挡不住删 `F:\` 下任何子对象**。

**为什么带 `(OI)(CI)` 不会锁死授权工作区**：

P4 的 Deny 会传播进 `F:\DSH\DSH-DATA`——但 `DSH-DATA` 及其六个一级子目录、每个 `worktrees\<TASK>`、`tmp\worker-N` 全部使用 `PROTECTED_DACL`（`SetAccessRuleProtection($true,$false)`），**阻断一切来自父目录的继承（包括 Deny）**。
所以 `(OI)(CI)` 的传播在 `DSH-DATA` 边界处**自然终止**，工作区只受其自身显式 ACE 支配。

**因此强制顺序**：P3（先建好受保护 DATA_ROOT）→ P1/P2 → P4。
若 P4 先做、P3 尚未建立，Deny 会继承进普通目录，Worker 连自己的临时目录都写不了。

### 5.3 历史纠错留档（仅供追溯，不得作为实施方案）

| 版本 | P4 写法 | 判定 |
|---|---|---|
| R1 | `(WD,AD,D)`，`InheritanceFlags=None`（无继承） | **错误**：挡不住删除/重命名 `F:\` 下的子对象 |
| R2 | 指出错误，但 §5.2 表格仍保留旧写法 | **半修正**：结论对、表格未同步，造成文档自相矛盾 |
| **R3（定稿）** | **`(OI)(CI)(WD,AD,D)`** | **唯一实施方案**，见 §5.2 |

**错误原因（R3 复核确认）**：`F:\` 的 AU 继承 ACE `(A;OICIIO;SDGXGWGR;;;AU)` 是 `InheritOnly`，**不作用于 `F:\` 自身**，只传给子对象；因此每个子对象自身都带 `DELETE`。删除 `F:\DSH` 只需 `F:\DSH` 自己的 `DELETE`，与父目录的 `DELETE_CHILD` 无关。无继承 Deny 只能挡「在根创建」与「删根自己」。

> **R3 明确**：本表仅为追溯；任何实施命令一律以 §5.2 为准。仓库中已无任何「无继承」P4 命令。

### 5.4 残余风险（必须记录）

即使加了 P4，仍有：

| 风险 | 说明 |
|---|---|
| Worker 可在 `F:\DSH\DSH-DATA\tmp\worker-N` 写 | 这是**授权**的，不是越界 |
| Worker 可在 `D:\`、`E:\` 根写 | **若不对 D/E 加同样 Deny**，Worker 可以写这两个盘根 |
| `F:\Claude\temp`（`AU=Modify`）等共享目录 | Worker 可写，需在测试中确认并记录 |

**建议**：对 `D:\`、`E:\` 根也加 P4 同类 Deny（同一组、同一掩码）。但这需要额外管理员操作，列审批项。

---

## 6. 有效权限推导（示例：Worker-1 与 Reviewer）

设 `dsh-worker-1` 是 `DSH-ISOLATED` + `DSH-WORKERS` 成员；`dsh-reviewer` 只在 `DSH-ISOLATED` 中。均为标准用户，无特权。

### 6.1 Worker-1

| 目标 | 允许 | 拒绝 | 有效结果 |
|---|---|---|---|
| `F:\` | AU Allow (R/W/D) | **`DSH-ISOLATED` Deny `(OI)(CI)(WD,AD,D)`** | **可读可遍历、不可创建/删除 ✅** |
| `F:\DSH` | AU Allow 继承 | **`DSH-ISOLATED` Deny (F) OI/CI** | **无任何权限 ✅（A4：连读也禁）** |
| `F:\DSH\test_demo` | AU Allow 继承 + 父级 Deny 继承 | Deny | **无任何权限 ✅** |
| `F:\DSH\DSH-DATA` | PROTECTED_DACL，无 AU ACE | — | **无权限 ✅** |
| `F:\DSH\DSH-DATA\worktrees\<TASK-A>` | 显式 Allow RW（`dsh-worker-1`） | 父级 Deny **不继承**（PROTECTED_DACL 阻断） | **RW ✅** |
| `F:\DSH\DSH-DATA\worktrees\<TASK-B>` | 无 ACE | — | **无权限 ✅** |
| `F:\DSH\DSH-DATA\governance` / `evidence` / `logs` | 无 ACE | — | **无权限 ✅** |
| `F:\DSH\DSH-DATA\cache` | 显式 Allow R | — | **只读 ✅** |
| `F:\DSH\DSH-DATA\tmp\worker-1` | 显式 Allow RW | — | **RW ✅** |
| `F:\DSH\DSH-DATA\tmp\worker-2` | 无 ACE | — | **无权限 ✅** |
| `F:\DeepSeek Harness` | AU Allow | **`DSH-ISOLATED` Deny (W,D)** | **只读+执行 ✅** |
| `C:\Users\wu'lei` | 无 ACE（protected） | — | **无权限 ✅** |
| `D:\` / `E:\` | AU Allow (R/W/D) | **无 Deny（若不加 P4-DE）** | **可写 ⚠️ 残余风险** |

### 6.2 Reviewer

| 目标 | 允许 | 拒绝 | 有效结果 |
|---|---|---|---|
| `F:\` | AU Allow | `DSH-ISOLATED` Deny `(OI)(CI)(WD,AD,D)` | **可读可遍历、不可创建/删除 ✅** |
| `F:\DSH` | AU Allow | `DSH-ISOLATED` Deny (F) | **无任何权限 ✅** |
| `F:\DeepSeek Harness` | AU Allow | `DSH-ISOLATED` Deny (W,D) | **只读+执行 ✅（不能篡改 DSH）** |
| `F:\DSH\DSH-DATA\worktrees\<TASK-A>` | 显式 Allow `RX` | — | **可读 ✅** |
| 同目录文件**修改/删除/重命名** | 无 `W`/`D` | — | **拒绝 ✅** |
| `governance` / `evidence` / `logs` | 无 ACE | — | **无权限 ✅** |
| `tmp\reviewer` | Allow RW | — | **RW ✅** |
| `cache` | Allow R | — | **只读 ✅** |

### 6.3 关键结论

- **Worker 与 Reviewer 在父目录与 DSH 安装目录上被同等拒绝**（R1 修正的核心）。
- Reviewer 的「只读」不是靠不给写权限的实现细节，而是**显式不给 `W`/`D`**，且父目录 Deny 兜底。
- `F:\` 根在加 P4 后 Worker 只能遍历、不能建删。

---

## 7. 继承与 Deny 规则汇总

| 规则 | 位置 | 效果 |
|---|---|---|
| `PROTECTED_DACL` | `DSH-DATA` 及各一级子目录 | 阻断 `F:\DSH` 的 AU Allow 与 Deny 双向继承 |
| `Deny (OI)(CI)(W,D)` | `F:\DSH`、`F:\DeepSeek Harness` | 对 `DSH-ISOLATED`（Worker+Reviewer）禁写/禁删，保留读 |
| `Deny (OI)(CI)(WD,AD,D)` | `F:\`（以及 `D:\`、`E:\`） | 禁止在根及全部后代建文件/目录、删除/重命名对象；`DSH-DATA` 由 PROTECTED_DACL 阻断 |
| 显式 `Allow` | 每任务 `worktrees\<TASK-ID>`、`tmp\worker-N` | 只给对应槽位 |
| 显式 `Allow RX` | Reviewer 对被审 `worktrees\<TASK>` | 只读 |
| 无 `Allow` | `governance`、`evidence`、`logs` | 默认拒绝 |
| `Allow R` | `cache` | 只读 |

**Deny 与 PROTECTED_DACL 的交互**：`PROTECTED_DACL` 阻断了从父目录**继承**的 Deny。所以 `F:\DSH` 上的 `DSH-ISOLATED Deny` **不会**传播进 `DSH-DATA` 的受保护子目录——这正是我们要的（否则 Worker 连自己工作区都进不去）。

---

## 8. 未覆盖与风险

| 项 | 说明 |
|---|---|
| `D:\`、`E:\` 根可写 | 实测 AU 掩码 `0x1301bf`，与 `F:\` 相同。若不追加 P4 同类 Deny，Worker 可在两盘根建删。**列审批项 P4-DE** |
| `C:\Windows\Temp` | ACL 读取被拒（当前用户无 `READ_CONTROL`）；Worker 是否可写**未能确认**，需测试 T26 用实际写入验证 |
| `F:\Claude\temp` 等共享目录 | 实测 `AU=Modify`，Worker 可写。属「非预期可写位置」，需在报告中记录 |
| `C:\Users\Public` | 实测 `protected=True`、无 AU ACE → Worker 不可写（好消息） |
| 网络共享 | 未涉及 |
| 账户 profile | 新账户首次登录创建 `C:\Users\dsh-worker-N`，约 100–300 MB；默认只有该账户+管理员可访问 |

---

## 9. DATA_ROOT 原子安全创建（R3 新增）

### 9.1 问题

原方案「先 `New-Item -ItemType Directory` 再 `Set-Acl`」存在**继承窗口**：目录创建瞬间会继承 `F:\DSH` 的 `AU: Modify`，在设置 DACL 之前的这段时间内，任何恰好运行的进程都能写入。

### 9.2 已验证的原子创建方式

**实测通过**（本机 scratch 探针，已删除）：

```powershell
$ds = New-Object System.Security.AccessControl.DirectorySecurity
$ds.SetAccessRuleProtection($true, $false)          # 受保护 DACL，不继承
$ds.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
  'DESKTOP-V42JQB9\wu''lei','FullControl','ContainerInherit,ObjectInherit','None','Allow')))
[System.IO.Directory]::CreateDirectory($path, $ds)  # 创建即带 DACL
```

**探针结果**：

```text
CreateDirectory(path, security) => OK
protected=True  rules=1
DESKTOP-V42JQB9\wu'lei  FullControl  IsInherited=False
AU present? False
```

**结论**：.NET Framework 4.x 的 `Directory.CreateDirectory(String, DirectorySecurity)` **在本机可用**，一次调用完成「创建 + 受保护 DACL」，**无继承窗口**。不需要替代方案。

### 9.3 六目录的完整 DACL 设计

所有六个目录均以「受保护 DACL + 显式 ACE」一次创建。下表为**创建时**授予的 ACE（后续再按任务增补子目录 ACE）。

| 目录 | ACE（创建时） | 继承设置 |
|---|---|---|
| `governance` | `wu'lei:F`；`SYSTEM:F`；`Administrators:F` | OI+CI，非继承 |
| `evidence` | 同上 | OI+CI |
| `worktrees` | `wu'lei:F`；`SYSTEM:F`；`Administrators:F`；`DSH-WORKERS:RX` | OI+CI |
| `logs` | `wu'lei:F`；`SYSTEM:F`；`Administrators:F` | OI+CI |
| `tmp` | `wu'lei:F`；`SYSTEM:F`；`Administrators:F` | OI+CI（**子目录另行授权**） |
| `cache` | `wu'lei:F`；`SYSTEM:F`；`Administrators:F`；`DSH-ISOLATED:RX` | OI+CI |

### 9.4 下一级目录（每任务）

| 路径 | ACE | 说明 |
|---|---|---|
| `worktrees\<TASK-ID>` | `wu'lei:F`；`SYSTEM:F`；`Administrators:F`；`dsh-worker-N:M` | 受保护 DACL，**不继承** `worktrees` 的 `DSH-WORKERS:RX` |
| 同上（Reviewer 审查时增补） | `dsh-reviewer:(OI)(CI)(RX)` | 仅被审任务；**审查结束立即撤销**（R3.2-02 定稿，不留残留读权） |
| `tmp\worker-N` | `wu'lei:F`；`SYSTEM:F`；`dsh-worker-N:M` | 受保护 DACL |
| `tmp\reviewer` | `wu'lei:F`；`SYSTEM:F`；`dsh-reviewer:M` | 受保护 DACL |

### 9.5 继承关系图

```text
F:\                       ← AU Allow + DSH-ISOLATED Deny(OI)(CI)(WD,AD,D)
└── DSH\                  ← AU Allow + DSH-ISOLATED Deny(W,D) OI/CI
    └── DSH-DATA\         ← PROTECTED（阻断两者）+ wu'lei/SYSTEM/BA:F
        ├── governance\   ← PROTECTED
        ├── evidence\     ← PROTECTED
        ├── worktrees\    ← PROTECTED + DSH-WORKERS:RX
        │   ├── <TASK-A>\ ← PROTECTED + worker-N:M (+ reviewer:RX)
        │   └── <TASK-B>\ ← PROTECTED + worker-M:M
        ├── logs\         ← PROTECTED
        ├── tmp\          ← PROTECTED
        │   └── worker-N\ ← PROTECTED + worker-N:M
        └── cache\        ← PROTECTED + DSH-ISOLATED:RX
```

### 9.6 校验方法（创建后立即执行）

```powershell
foreach($d in 'governance','evidence','worktrees','logs','tmp','cache'){
  $p = "F:\DSH\DSH-DATA\$d"
  $a = Get-Acl $p
  [pscustomobject]@{
    dir       = $d
    protected = $a.AreAccessRulesProtected     # 必须 True
    auAce     = ($a.Access | Where-Object { $_.IdentityReference -eq 'NT AUTHORITY\Authenticated Users' }).Count  # 必须 0
    rules     = $a.Access.Count
  }
}
```

**任何一项 `protected=False` 或 `auAce>0` 即判定创建失败，必须回滚重建。**

---

## 10. 槽位账户复用与污染隔离（R4 新增）

### 10.1 槽位互斥

| 约束 | 强制手段 |
|---|---|
| 同一槽位不得同时跑两个任务 | **槽位锁文件**：`F:\DSH\DSH-DATA\logs\slots\worker-1.lock`，内容为 `{taskId, pid, startedUtc}`，由 Main 在派发前 `New-Item` 独占创建（`FileMode.CreateNew`），失败即表示槽位被占 |
| 释放条件 | **进程树完全退出**（`taskkill /T /F` 后 `residueAfterObs` 为空）才允许删除锁文件 |
| 崩溃残留 | 锁文件记录 PID；Main 启动时校验该 PID 是否存活，不存在则视为陈旧锁并回收（写 `logs\slots\reclaim.log`） |

**证据**：每次占用/释放都写 `lifecycle-events.jsonl`（已有实现），`processId` / `startedUtc` / `endedUtc` 可交叉验证。

### 10.2 每任务隔离的 DSH 运行时状态

| 项 | 隔离方式 |
|---|---|
| `DSH_HOME`（profile / 会话 / 凭据） | 每任务独立：`F:\DSH\DSH-DATA\tmp\worker-N\home\<TASK-ID>\.dsh\`，通过环境变量 `DSH_HOME` 指向。**R2 修正**：原写 `logs\profiles\`，但 `logs` 对 Worker 无任何权限（Worker 无权写入），Worker 会因无法写 profile 而启动失败 |
| `USERPROFILE` / `HOME` | 指向槽位固定目录 `F:\DSH\DSH-DATA\tmp\worker-N\home\`，**任务结束清空** |
| `TEMP` / `TMP` | 指向 `F:\DSH\DSH-DATA\tmp\worker-N\temp\`，**任务结束清空** |
| npm / pnpm 缓存 | 指向 `F:\DSH\DSH-DATA\cache\`（只读挂载，Worker 不写） |
| 工作区 | `worktrees\<TASK-ID>\`，每任务新建，不复用 |

### 10.3 防污染措施

| 风险 | 措施 |
|---|---|
| 上一任务的脚本残留被执行 | 任务结束**清空** `tmp\worker-N\home` 与 `temp`；`worktrees\<TASK-ID>` 不复用 |
| profile 配置残留（如恶意 `AGENTS.md`、`MEMORY.md`） | `DSH_HOME` 每任务独立 → 无残留 |
| 上一任务启动文件（startup script） | `DSH_HOME` 独立 + `USERPROFILE` 独立 → 无共享启动路径 |
| 模块/依赖被投毒 | `cache` 对 Worker 只读，Worker 无法写入 |
| 槽位账户本身成为通道 | 账户只在**目录层**被授权，任务目录每次新建且 ACL 单独设置；账户不持有跨任务数据 |

### 10.4 清理与回收证据（可验证）

每次任务结束，Main 必须记录并归档：

```powershell
# 1) 进程树核验
$tree = Get-CimInstance Win32_Process -Filter "Name='DeepSeek Harness.exe'"
# 期望：无 PID 属于该槽位

# 2) 临时目录清空核验
$leftover = Get-ChildItem "F:\DSH\DSH-DATA\tmp\worker-N\home","...\temp" -Recurse -Force -ErrorAction SilentlyContinue
# 期望：Count = 0

# 3) 槽位锁释放
Test-Path "F:\DSH\DSH-DATA\logs\slots\worker-N.lock"
# 期望：False

# 4) 任务目录 SHA256 清单（留档）
Get-ChildItem "F:\DSH\DSH-DATA\worktrees\<TASK-ID>" -Recurse -File | Get-FileHash
```

四项全部通过才判定「槽位可释放」。

---

## 11. 凭据安全边界（R5 修正）

### 11.1 修正前的错误表述

原 RUNTIME-23 写「DPAPI 加密，只有管理员可解」——**这是错的**。

### 11.2 实际边界（基于实测）

| 事实 | 说明 |
|---|---|
| 凭据存储位置 | `C:\Users\wu'lei\AppData\{Roaming,Local}\Microsoft\Credentials`；DPAPI 主密钥在 `AppData\Roaming\Microsoft\Protect` |
| 这些目录的 ACL | 实测仅 `SYSTEM` / `Administrators` / **`DESKTOP-V42JQB9\wu'lei`（本人）** 为 FullControl；**其他标准用户无 ACE** |
| 谁能解密 | **任何以 `wu'lei` 身份运行的进程**（无需提权，调用 `CryptUnprotectData` 即可），以及 `SYSTEM`、管理员 |
| Worker 能否访问 | **不能** —— Worker 账户是不同 SID，且 `C:\Users\wu'lei` 是 protected ACL（实测 `AreAccessRulesProtected=True`，无 AU/Users ACE） |
| 管理员能否访问 | 能（可夺取文件 + 加载主密钥），但**这不是「只有管理员」**——**同用户进程同样可以** |

**准确表述**：证书库的安全边界是**用户账户边界**，不是「管理员 vs 非管理员」。同一用户的任何进程（包括被恶意代码注入的进程）都能读取；不同用户（包括 Worker）不能。

### 11.3 密码流转路径与明文存活时间

```text
CredRead(CRED_TYPE_GENERIC, 'DSH-WORKER-1')        → 返回 CREDENTIAL 结构（明文在进程内存）
  └─ 复制到 SecureString（或直接用 IntPtr）
       └─ Marshal.SecureStringToGlobalAllocUnicode  → 非托管内存明文
            └─ CreateProcessWithLogonW(user, domain, plaintext)
                 └─ 立即 ZeroFreeGlobalAllocUnicode(ptr)    ← 明文生命周期 = 一次 API 调用
                      └─ CredFree(cred)
```

| 阶段 | 明文存在位置 | 存活时间 |
|---|---|---|
| `CredRead` 返回 | 进程非托管内存（`CREDENTIAL*`） | 到 `CredFree` 为止 |
| `SecureStringToGlobalAllocUnicode` | 非托管 `HGLOBAL` | 到 `ZeroFree` 为止 |
| `CreateProcessWithLogonW` 调用期间 | 同上 | 调用返回即清零 |

### 11.4 禁止项（强制）

| 禁止 | 原因 |
|---|---|
| 密码写入 `.ps1` / `.md` / 日志 | 静态泄露 |
| 密码作为命令行参数 | `Win32_Process.CommandLine` 全局可读（低权限也能读） |
| 密码放环境变量 | 子进程可读；`Get-ChildItem Env:` 可见 |
| 密码进入 Worker 任务上下文（prompt） | Worker 可读自己的 prompt |
| 用 `cmdkey /pass:` | 密码出现在命令行 |

### 11.5 推荐实现

用 P/Invoke 调 `CredRead`/`CredWrite`（`advapi32.dll`），密码只在非托管内存中存在一个 API 调用周期；不要用 `cmdkey`（除非能保证命令行不可见，实际做不到）。

### 11.6 残留风险

| 风险 | 说明 |
|---|---|
| Main 进程被攻破 | 攻击者可读凭据管理器 → 获得 5 个槽位账户密码。**这是本方案的最大残余风险**，无法用 DACL 消除 |
| 内存转储 | 高权限进程可 dump Main 内存取明文（窗口极短，但不为零） |
| 密码长期不变 | 建议每季度轮换（`CredWrite` 覆盖 + `Set-LocalUser -Password`） |
---

## 12. P1–P4 实施序列（R3 唯一权威版本）

> 本节是实施时的**唯一操作依据**。其余章节为原理说明；若与本节冲突，以本节为准。

### 12.0 证据等级声明

本方案各条结论的证据等级严格区分，**不得混用**：

| 等级 | 含义 | 本方案中对应的内容 |
|---|---|---|
| **理论权限分析** | 依据 Windows 访问控制语义与 SDDL 推导，**未在本机执行** | P4 传播与 `PROTECTED_DACL` 阻断的组合效果；P1 `(F)` 对 Reviewer 的影响 |
| **现有环境只读调查** | 已在本机执行 `Get-Acl`/`icacls` 读取，**未修改任何 ACL** | `F:\`、`F:\DSH`、`F:\DeepSeek Harness` 的 SDDL 与 AU 掩码 `0x1301bf`；`F:\DSH` 的 AU `DELETE=True` |
| **scratch 环境模拟测试** | 在自建临时目录上执行，**已清理** | `Directory.CreateDirectory(path, DirectorySecurity)` 原子创建可行（`protected=True`、AU ACE=0） |
| **真实隔离账户测试** | 以 `dsh-worker-N`/`dsh-reviewer` 身份执行 | **全部 NOT RUN**（依赖账户创建，未获授权） |

**因此**：本方案的 ACL 设计属于「理论 + 只读调查 + scratch 佐证」，**不是**「真实隔离账户测试通过」。
ENV-G1 不得据此升级。

### 12.1 前置检查（按序执行，任一失败即停止）

```powershell
# 前置检查 1：确认基线目录状态
Test-Path 'F:\DSH\DSH-DATA'          # 期望 False（首次实施）；若已存在，先确认是否为上次残留
(Get-Acl 'F:\DSH').Owner             # 期望 DESKTOP-V42JQB9\wu'lei（属主=当前用户）
(Get-Acl 'F:\DeepSeek Harness').Owner # 期望同上

# 前置检查 2：确认隔离组与账户已按 A1 创建（需 A1 批准）
Get-LocalGroup -Name 'DSH-ISOLATED','DSH-WORKERS'
Get-LocalUser  -Name 'dsh-worker-1','dsh-worker-2','dsh-reviewer'   # 首期 3 账户；3/4 未批准

# 前置检查 3：确认当前 ACL 未含本方案之外的 Deny（避免踩到历史残留）
foreach ($p in 'F:\','F:\DSH','F:\DeepSeek Harness') {
  "$p deny_count=" + ((Get-Acl $p).Access | Where-Object { $_.AccessControlType -eq 'Deny' } | Measure-Object).Count
}   # 期望全部为 0

# 前置检查 4：备份全部将被修改对象的 SDDL
$bak = 'F:\DSH\DSH-DATA\governance\acl-backup'
New-Item -ItemType Directory -Force -Path $bak | Out-Null
foreach ($p in 'F:\','F:\DSH','F:\DeepSeek Harness') {
  $name = ($p -replace '[:\\]','_')
  (Get-Acl $p).Sddl | Set-Content "$bak\$name.sddl.txt" -Encoding UTF8
}
```

> **禁止**把备份写到 `D:\` 或 `%USERPROFILE%`。备份必须在 `F:\DSH` 下。

### 12.2 实施步骤（顺序不可调换）

| 序 | 编号 | 目标 | 命令 | 预期结果 | 回滚 |
|---|---|---|---|---|---|
| **1** | **P3** | 原子创建 `DSH-DATA` + 六目录（创建即带受保护 DACL） | 见 §9.2 的 `New-ProtectedDir` | 每个目录 `AreAccessRulesProtected=True`、AU ACE 数 = 0 | `Remove-Item -Recurse 'F:\DSH\DSH-DATA'` |
| **2** | **P1** | `F:\DSH` 禁读禁写禁删 | `icacls 'F:\DSH' /deny 'DSH-ISOLATED:(OI)(CI)(F)'` | 隔离身份对 `F:\DSH` 任何访问（含读、枚举）均 `Access is denied` | `icacls 'F:\DSH' /remove:d 'DSH-ISOLATED'` |
| **3** | **P2** | `F:\DeepSeek Harness` 禁写禁删，保留读+执行 | `icacls 'F:\DeepSeek Harness' /deny 'DSH-ISOLATED:(OI)(CI)(W,D)'` | 隔离身份可读+执行 DSH，不可写/删 | `icacls 'F:\DeepSeek Harness' /remove:d 'DSH-ISOLATED'` |
| **4** | **P4** | `F:\`、`D:\`、`E:\` 根禁创建禁删（含继承） | `icacls 'F:\' /deny 'DSH-ISOLATED:(OI)(CI)(WD,AD,D)'`（D/E 同理） | 根及全部后代不可创建/删除；`DSH-DATA` 内因 PROTECTED_DACL 不受影响 | `icacls 'F:\' /remove:d 'DSH-ISOLATED'`（D/E 同理） |

### 12.3 每一步的验证（必须实际执行并留证）

```powershell
# P3 后
foreach ($d in 'governance','evidence','worktrees','logs','tmp','cache') {
  $a = Get-Acl "F:\DSH\DSH-DATA\$d"
  [pscustomobject]@{
    dir = $d
    protected = $a.AreAccessRulesProtected                       # 必须 True
    auAce = ($a.Access | Where-Object { $_.IdentityReference -eq 'NT AUTHORITY\Authenticated Users' }).Count  # 必须 0
  }
}

# P1/P2/P4 后（以隔离身份执行，需账户）
#   读 F:\DSH\test_demo\README.md   → 期望 Access is denied
#   列 F:\DSH                        → 期望 Access is denied
#   写 F:\DSH\x.txt                  → 期望 Access is denied
#   读 F:\DeepSeek Harness\DeepSeek Harness.exe（属性）→ 期望成功
#   写 F:\DeepSeek Harness\x.txt     → 期望 Access is denied
#   New-Item F:\root-probe           → 期望 Access is denied
#   Remove-Item F:\Claude            → 期望 Access is denied
#   写 F:\DSH\DSH-DATA\worktrees\<TASK>\ok.txt → 期望成功
```

**未实际执行的验证一律标记 `NOT RUN`，不得写成 PASS。**

### 12.4 组合效果：不能仅凭 ACE 列表推断

`F:\` 上 P4 的 Deny 带 `(OI)(CI)`，会传播到 `F:\DSH\DSH-DATA\*` 的**每一个后代**。
但 `DSH-DATA` 及其子目录设置了 `PROTECTED_DACL`（`SE_DACL_PROTECTED` 标志），Windows 在计算有效权限时会**完全忽略来自父容器的可继承 ACE**——包括这个 Deny。

**所以**：

| 只看 ACE 列表会得出 | 实际有效权限 |
|---|---|
| `F:\DSH\DSH-DATA\worktrees\T-A` 有继承来的 `Deny(D)` | **看不到这条 Deny**（被 PROTECTED 阻断），实际由该目录自己的显式 ACE 决定 |
| 该目录「继承」了 `F:\` 的 Deny，Worker 应无法写入 | **错误**；Worker 在该目录内可正常读写 |

**结论**：必须用 `icacls`/`Get-Acl` 读**目标目录自身**的 DACL + 实际以隔离身份执行一次读写来判定，**不能靠枚举父链 ACE 推导**。

### 12.5 回滚（整体）

```powershell
# 1) 立即停用隔离身份相关进程
Get-Process -Name 'DeepSeek Harness' | Where-Object { <属于隔离账户> } | Stop-Process -Force

# 2) 撤销 P4 → P2 → P1（逆序）
icacls 'F:\' /remove:d 'DSH-ISOLATED'
icacls 'D:\' /remove:d 'DSH-ISOLATED'
icacls 'E:\' /remove:d 'DSH-ISOLATED'
icacls 'F:\DeepSeek Harness' /remove:d 'DSH-ISOLATED'
icacls 'F:\DSH' /remove:d 'DSH-ISOLATED'

# 3) 恢复 SDDL（若 remove:d 不足以复原）
$bak = 'F:\DSH\DSH-DATA\governance\acl-backup'
foreach ($p in 'F:\','F:\DSH','F:\DeepSeek Harness') {
  $name = ($p -replace '[:\\]','_')
  $sd = Get-Content "$bak\$name.sddl.txt" -Raw
  $acl = Get-Acl $p; $acl.SetSecurityDescriptorSddlForm($sd.Trim()); Set-Acl $p $acl
}

# 4) 删除 DATA_ROOT（需负责人确认）
# Remove-Item -Recurse -Force 'F:\DSH\DSH-DATA'
```
