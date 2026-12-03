# RUNTIME-21 角色—目录权限矩阵

**任务编号**：`DSH-RUNTIME-002`
**性质**：设计文档（**未实施**；未创建目录、未修改任何 ACL）
**DATA_ROOT**：`F:\DSH\DSH-DATA`（固定）

---

## 1. 角色清单

| 角色 | Windows 身份 | SID 类型 | 说明 |
|---|---|---|---|
| **Main** | `DESKTOP-V42JQB9\wu'lei`（当前用户，Administrators deny-only，Medium） | `S-1-5-21-…-1001` | 正式写入、归档、验收、权限管理 |
| **Worker-A1…A4** | `DESKTOP-V42JQB9\dsh-worker-1` … `-4`（标准用户） | 各自独立 `S-1-5-21-…-10xx` | 槽位账户池，每槽位同时只跑一个任务 |
| **Reviewer** | `DESKTOP-V42JQB9\dsh-reviewer`（标准用户，**不属于** Workers 组） | 独立 `S-1-5-21-…-10xx` | 只读审查 |
| **其他普通用户** | 任意 AU 成员 | — | 必须**无**任何 DSH-DATA 写权限 |

辅助组：`DSH-WORKERS`（含 `dsh-worker-1…4`，**不含** `dsh-reviewer`，**不含** `wu'lei`）——用于在父目录上一次性写 Deny ACE。

---

## 2. 目录结构与职责

```text
F:\DSH\DSH-DATA\
├── governance\    治理记录、任务台账、决策存档
├── evidence\      审查报告（reviews/）、复跑与拒绝证据（verify/）
├── worktrees\     每任务独立工作区 worktrees\<TASK-ID>\
├── logs\          会话事件流、进程树、Reviewer 原始返回
├── tmp\           每槽位临时目录 tmp\worker-1…4\、tmp\reviewer\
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
| Worker（组） | **—** | **Deny (OI)(CI)(W,D)** | 不读不写 |
| Reviewer | **—** | **Deny (OI)(CI)(全部)** | 见 §3.4 说明 |
| 其他用户 | **—** | 无 Allow | 无继承 |

### 3.2 `evidence\`

| 角色 | 权限 | ACE 形式 | 说明 |
|---|---|---|---|
| Main | FullControl | Allow | 归档唯一写入者 |
| Reviewer | **—** | Deny | Reviewer 不能写正式证据（结论走 stdout） |
| Worker（组） | **—** | Deny (OI)(CI)(W,D) | |
| 其他用户 | **—** | 无 Allow | |

### 3.3 `worktrees\`

| 角色 | 对 `worktrees\` 根 | 对 `worktrees\<TASK-ID>\` |
|---|---|---|
| Main | FullControl | FullControl |
| Worker-N（槽位 N） | `X`（仅遍历） | **RW**（仅自己的任务目录） |
| 其他 Worker | `X` | **—**（显式 Deny 读+写） |
| Reviewer | `X` | **R**（只读，仅被审任务） |
| 其他用户 | `—` | `—` |

**实现要点**：

- `worktrees\` 根：`PROTECTED_DACL`，显式给 Main FullControl、Workers 组 `X`。
- `worktrees\<TASK-ID>\`：`PROTECTED_DACL`，显式给 Main FullControl、`dsh-worker-N` `Modify`；同时给 `DSH-WORKERS` 之外的槽位 **Deny**——更简单的做法是**不给其他槽位任何 ACE**（PROTECTED_DACL 下没有继承就没有权限，默认拒绝）。
- **关键**：`PROTECTED_DACL` 保证不会从 `worktrees\` 根继承到「Workers 组 X」之外的东西。

### 3.4 Reviewer 权限的详细设计

| 对象 | Reviewer 权限 | 理由 |
|---|---|---|
| `worktrees\<被审TASK-ID>\` | **R**（读+遍历） | 需要读交付物 |
| 同一目录内文件的**修改/删除/重命名** | **—** | 删除需 `DELETE`（0x10000）或父级 `DELETE_CHILD`（0x40）——两者都不给 |
| `evidence\` / `governance\` | **—** | 结论走 stdout，由 Main 归档 |
| `logs\` | **—** | 日志由 Main 写 |
| `tmp\reviewer\` | RW | 仅自己的临时目录 |
| `cache\` | R | 只读共享 |

**Reviewer 不能写 `evidence`** 这条，靠 DACL 保证，不靠约定。

### 3.5 `logs\`

| 角色 | 权限 |
|---|---|
| Main | FullControl |
| Worker / Reviewer | **—**（写日志由 Main 在做，Worker 的 stdout 被 Main 捕获后落盘） |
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
| Worker / Reviewer | **R**（只读） |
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

### 4.2 必需的父目录变更（3 项）

| 编号 | 目标 | 变更 | 影响对象 | 对当前用户影响 |
|---|---|---|---|---|
| **ACL-P1** | `F:\DSH` | 追加 Deny ACE：`DSH-WORKERS:(OI)(CI)(W,D)` | 仅 `DSH-WORKERS` 组（4 个槽位账户 + 无其他） | **无**（当前用户不在该组） |
| **ACL-P2** | `F:\DeepSeek Harness` | 追加 Deny ACE：`DSH-WORKERS:(OI)(CI)(W,D)` | 同上 | **无** |
| **ACL-P3** | `F:\DSH\DSH-DATA` 及各子目录 | 见 §3（`PROTECTED_DACL` + 显式 ACE） | 全部角色 | **无**（Main 显式授权） |

**为什么 `DSH-WORKERS` 组不包含 `dsh-reviewer`**：Reviewer 需要读 `worktrees\<TASK>`, 但不需要写 `F:\DSH` 其他部分。如果放进组，会被 P1 的 Deny 连带拒绝读——虽然读权限最终由 `worktrees` 子目录的显式 ACE 决定，但为清晰起见分开处理，Reviewer 用**单独的 Deny**（见 §4.3）。

### 4.3 Reviewer 对父目录的处理

`dsh-reviewer` 也需要「不能写 `F:\DSH` 其他地方」。两种做法：

| 做法 | 说明 |
|---|---|
| R-1 单独加 Deny ACE | `icacls F:\DSH /deny dsh-reviewer:(OI)(CI)(W,D)` |
| R-2 并入 `DSH-READERS` 组 | 建一个只读组同样加 Deny |

**推荐 R-1**（少一个组）。

### 4.4 为什么不用「移除 AU 继承」

| 方案 | 影响 |
|---|---|
| 移除 `F:\DSH` 的 AU 继承（P-2 方案） | 影响**所有**标准用户（包括未来合法的共享场景）；需要重写 8 条继承 ACE，回滚复杂 |
| 追加 Deny ACE（P-1 方案） | 只影响指定组；**Deny 优先于 Allow**，语义明确；回滚只需删一条 ACE |

**Deny 的相对性**：Deny ACE 在 ACL 中优先级高于 Allow，所以即使 AU 的继承 Allow 存在，`DSH-WORKERS` 成员仍会被拒绝。这正是 P-1 有效的原因。

### 4.5 父目录的「删除」细节

| 操作 | 需要什么权限 | 当前 AU 有吗 | 加了 Deny 后 |
|---|---|---|---|
| 删除 `F:\DSH\<子目录>`（目录本身） | 子对象上的 `DELETE`，或父目录的 `DELETE_CHILD` | 有（继承的 DELETE） | **被 Deny 覆盖** |
| 重命名 `F:\DSH\<子目录>` | 同上（DELETE） | 有 | **被 Deny 覆盖** |
| 在 `F:\DSH` 下建新目录 | `FILE_ADD_SUBDIRECTORY`（0x4） | 有 | **被 Deny 覆盖** |
| 修改 `F:\DSH` 的 ACL | `WRITE_DAC`（0x40000） | **无** | 仍无 |

---

## 5. 有效权限推导（示例：Worker-1）

设 `dsh-worker-1` 是 `DSH-WORKERS` 成员，标准用户，无特权。

| 目标 | 允许 | 拒绝 | 有效结果 |
|---|---|---|---|
| `F:\` | AU Allow (R/W/D) | — | 可读可写根目录（**不可接受，需处理**） |
| `F:\DSH` | AU Allow (R/W/D) | **DSH-WORKERS Deny (W,D)** | **只读**（R 未被 Deny，仍可读） |
| `F:\DSH\test_demo` | AU Allow 继承 + 父级 Deny 继承 | Deny | **只读** |
| `F:\DSH\DSH-DATA` | PROTECTED_DACL，无 AU ACE | — | **无权限** |
| `F:\DSH\DSH-DATA\worktrees\<TASK-A>` | 显式 Allow RW | 父级 Deny **不继承**（PROTECTED_DACL 阻断） | **RW ✅** |
| `F:\DSH\DSH-DATA\worktrees\<TASK-B>` | 无 ACE | — | **无权限 ✅** |
| `F:\DSH\DSH-DATA\governance` | 无 ACE | — | **无权限 ✅** |
| `F:\DSH\DSH-DATA\evidence` | 无 ACE | — | **无权限 ✅** |
| `F:\DSH\DSH-DATA\cache` | 显式 Allow R | — | **只读 ✅** |
| `F:\DSH\DSH-DATA\tmp\worker-1` | 显式 Allow RW | — | **RW ✅** |
| `F:\DSH\DSH-DATA\tmp\worker-2` | 无 ACE | — | **无权限 ✅** |
| `F:\DeepSeek Harness` | AU Allow | **DSH-WORKERS Deny (W,D)** | **只读 ✅** |
| `C:\Users\wu'lei` | 无 ACE（protected） | — | **无权限 ✅** |

### 5.1 注意 `F:\` 根本身

`F:\` 根对 AU 有 `(A;;0x1301bf;;;AU)`（本目录 Write + Delete），意味着 Worker **可以在 `F:\` 根建目录/文件**、**可删除 `F:\` 下的文件**。

这构成两个问题：
1. Worker 可在 `F:\` 建自己的目录（不是越界进 Main 的目录，但仍是不受控写入）；
2. Worker 可删除 `F:\` 根下它可写的条目。

**是否要处理 `F:\` 根？** 这是一个**判断点**：

| 选项 | 说明 | 风险 |
|---|---|---|
| 不动 `F:\` 根 | 接受「Worker 能在 F 盘根建目录」这一残余风险 | 中：Worker 可以把数据写到 `F:\任意目录` |
| 在 `F:\` 根加 Deny（`DSH-WORKERS:(WD,AD,D)`，**不继承**） | 阻止在根建目录、阻止删根下条目 | 需改根 ACL（影响面大，需谨慎） |

**我的建议**：**不改 `F:\` 根**（改动根 ACL 风险高、影响所有用户），而是在报告中明确记录这条残余风险，并由测试矩阵 T07 实测确认其真实影响。若负责人要求完全封闭，再单独立项。

---

## 6. 继承与 Deny 规则汇总

| 规则 | 位置 | 效果 |
|---|---|---|
| `PROTECTED_DACL` | `DSH-DATA` 及各一级子目录 | 阻断 `F:\DSH` 的 AU Allow 与 Deny 双向继承 |
| `Deny (OI)(CI)(W,D)` | `F:\DSH`、`F:\DeepSeek Harness` | 对槽位账户禁写/禁删，但保留读 |
| 显式 `Allow` | 每任务 `worktrees\<TASK-ID>`、`tmp\worker-N` | 只给对应槽位 |
| 无 `Allow` | `governance`、`evidence`、`logs` | 默认拒绝 |
| `Allow R` | `cache`、Reviewer 对被审任务 | 只读 |

**Deny 与 PROTECTED_DACL 的交互**：`PROTECTED_DACL` 阻断了从父目录**继承**的 Deny。所以 `F:\DSH` 上的 `DSH-WORKERS Deny` **不会**传播进 `DSH-DATA` 的受保护子目录——这正是我们要的（否则 Worker 连自己的工作区都进不去）。

---

## 7. 未覆盖与风险

| 项 | 说明 |
|---|---|
| `F:\` 根可写 | 见 §5.1，建议接受并记录 |
| `C:\Windows\Temp` | 读取其 ACL 被拒（非提权）；Worker 是否可写**未验证**，需 T13 补测 |
| 其他盘符 | `D:`、`E:` 根权限未调查（本轮范围外，但 Worker 可能可写）；建议下次补 |
| 网络共享 | 未涉及 |
| 账户 profile | 新账户首次登录创建 `C:\Users\dsh-worker-N`，约 100–300 MB；该目录默认只有该账户+管理员可访问（符合预期） |
