# RUNTIME-03A 一次性 ACL 配置可行性只读调查报告

**任务编号**：`DSH-RUNTIME-001` 第二阶段（V1.1 指令）
**调查对象**：R-AP-03 —— 能否通过一次性配置 `F:\DSH\DSH-DATA` 的专用目录 ACL 实现 Worker 工作区隔离，而不长期运行管理员宿主
**调查方式**：只读 + 最小诊断探针（见 §7 的边界披露）
**调查时间**：2026-12-03 23:10 – 23:30

---

## 0. 结论（先说答案）

> **不可行（NOT FEASIBLE）** —— 在当前账户权限下，一次性 ACL 配置**无法**让 `workspace-write` 档位工作。

决定性原因：**DSH 的 `grantWrite` 必须在同一次 `SetNamedSecurityInfoW` 调用里同时写入 DACL 和 SACL（Low 完整性标签），而写 SACL 需要 `SeSecurityPrivilege`——当前账户没有这个特权，普通用户也无法自行获得。**

但这条结论**不否定**另外两条可行路线：
- **路线 B（管理员宿主）**：宿主持有该特权，代做 grant → 可行。
- **路线 C（独立 Windows 账户）**：用账户 SID 做隔离，**根本不需要完整性标签** → 从原理上绕开本障碍。

---

## 1. 环境与身份事实

| 项 | 值 | 来源 |
|---|---|---|
| Windows | Windows 11 专业版 build 22631（10.0.22631） | `Win32_OperatingSystem` |
| 当前账户 | `desktop-v42jqb9\wu'lei` | `whoami /user` |
| 账户 SID | `S-1-5-21-3048515642-2009128839-3012265325-1001` | 同上 |
| 所属组 | Everyone、Authenticated Users、BUILTIN\Users、INTERACTIVE、CONSOLE LOGON、This Organization、本地帐户、NTLM Authentication；**Administrators 为 deny-only** | `whoami /groups` |
| 完整性级别 | **Medium**（`S-1-16-8192`） | `whoami /groups` |
| 持有特权 | 仅 `SeShutdown / SeChangeNotify / SeUndock / SeIncreaseWorkingSet / SeTimeZone` | `whoami /priv` |
| **缺失特权** | **`SeSecurityPrivilege`**、`SeTakeOwnership`、`SeRestore` | 同上 |

**关键点**：账户在 `BUILTIN\Administrators` 里但为 **deny-only**（UAC 未提权），所以实际上没有管理员特权。

## 2. DSH 的 workspace 授权机制（从 asar 提取的实现）

### 2.1 workspace SID 是**确定性**的

```js
function workspaceWriteSid(workspaceRoot) {
  const digest = createHash("sha256").update(workspaceRoot, "utf8").digest();
  return `S-1-4-${digest.readUInt32LE(0) % (2**30-1) + 1}-${digest.readUInt32LE(4) % (2**30-1) + 1}`;
}
```

对 `F:\DSH\DSH-DATA` 实算：

```
S-1-4-240580926-778085285
```

**这意味着**：同一路径永远得到同一个 SID，不存在「SID 漂移」问题；只要路径不变，一次性配置在 SID 层面是稳定的。

### 2.2 `grantWrite` 一次调用写入三样东西

实现的注释原文：

> "Each grant applies three edits in ONE SetNamedSecurityInfoW call: the DACL grant (capability SID), the deny (Everyone, FILE_DELETE_CHILD), and the Low mandatory label."

即：

| 编辑 | 目标区 | 需要特权 |
|---|---|---|
| Allow ACE：capability SID 获得写权限 | **DACL** | 只需 `WRITE_DAC`（属主即可） |
| Deny ACE：Everyone 失去 `FILE_DELETE_CHILD` | **DACL** | 同上 |
| **SYSTEM_MANDATORY_LABEL_ACE：Low 完整性标签** | **SACL** | **需要 `SeSecurityPrivilege`** |

### 2.3 幂等跳过路径也走不通

`grantWrite` 有一个「已存在就跳过」的分支，条件是：

```js
if (oldAcl !== null && labelAcl !== null && hasExactGrant(...) && hasExactDeny(...) && hasExactLabel(...)) return;
```

它要求先**读到** `labelAcl`（SACL）。而读取 SACL 同样需要 `SeSecurityPrivilege`（见 §3）。

## 3. 关键实验：DACL 可写，SACL 不可读写

### 3.1 DACL：可以（普通用户即可）

在一个自建 scratch 目录上，用 capability SID `S-1-4-240580926-778085285` 添加 `Modify` ACE：

```
DACL grant with capability SID => OK
IdentityReference            FileSystemRights        IsInherited
S-1-4-240580926-778085285    Modify, Synchronize     False
```

**结论**：作为目录属主，普通用户可以自由编辑 DACL，包括写入 DSH 需要的 capability ACE。

### 3.2 SACL：不可以（缺 `SeSecurityPrivilege`）

| 探针 | 结果 |
|---|---|
| `Get-Acl -Audit` on `F:\DSH` | `该进程不具有执行此操作所需的"SeSecurityPrivilege"特权` |
| `Get-Acl -Audit` on `C:\Windows\Temp` | 同上 |
| `Get-Acl -Audit` on `C:\Windows\System32\notepad.exe` | 同上 |
| `.NET SetSecurityDescriptorSddlForm(... '(ML;;NW;;;LW)')` | 失败（系统错误） |
| `icacls <dir> /setintegritylevel Low` | `Access is denied.`（Failed processing 1 files） |

**结论**：**SACL 完全不可读、不可写**。

## 4. 为什么「一次性配置」救不了

假设负责人批准一次性以管理员身份预置好目录（DACL grant + deny + Low 标签三样都放好），之后以普通用户运行 `workspace-write`：

| 步骤 | 结果 |
|---|---|
| 1. `readCurrentSecurity` 读 DACL + **SACL** | **失败**：读 SACL 需 `SeSecurityPrivilege` |
| 2. 走不到「幂等跳过」分支 | 因为 `labelAcl` 读不到 → 判定为不匹配 |
| 3. 落到 `SetNamedSecurityInfoW`（DACL+SACL 一起写） | **失败**：Win32 5（写 SACL 需特权） |

**即：预置解决不了运行时读取和重写的问题。** 这也是本机历史现象的直接解释——同一目录 `read-only` 成功、`workspace-write` 报 Win32 5，因为只有后者需要碰 SACL。

### 4.1 对上一轮「INFERRED」的修正

上一轮（`RUNTIME-00`）把「缺 `SeSecurityPrivilege`」标为 **INFERRED**。本轮通过 §3.2 的四组实验把它升级为 **VERIFIED**：
- `Get-Acl -Audit` 三处路径全部报同一特权错误；
- `icacls /setintegritylevel` 明确 `Access is denied`。

**仍未验证的部分**：`grantWrite` 的失败具体是「读 SACL 阶段」还是「写 SACL 阶段」——因为两条路都缺同一特权，无法单独区分。这不影响结论。

## 5. 四种角色需要的目录权限（设计输入）

假设 DATA_ROOT = `F:\DSH\DSH-DATA`：

| 角色 | 需要的权限 | 说明 |
|---|---|---|
| Main | 六目录全读写；可改 ACL | 属主 |
| Worker A | 只读写 `worktrees\A\**` | 不能进 B |
| Worker B | 只读写 `worktrees\B\**` | 不能进 A |
| Reviewer | 全库**只读** | 不能写任何地方 |

用 **DACL + 账户 SID** 可完整表达上表；**不需要完整性标签**。这也说明路线 C 在设计上是自洽的。

## 6. 方案对比

| 维度 | 方案 1：一次性 ACL 配置 | 方案 2：管理员专用 Worker 宿主 |
|---|---|---|
| 能否实现 OS 级目录隔离 | **否**（SACL 不可达） | **是** |
| 是否需要常驻高权限进程 | 否（本来就没法用） | **是** |
| 是否需要管理员 | 需要（但**不够**） | 需要 |
| 攻击面 | 无额外常驻面 | 高：一个长期存在的高权限进程 |
| 可审计性 | 好（静态 ACL） | 中（需审计宿主调用） |
| 实现成本 | 低 | 高 |
| 结论 | **不可行** | 可行但代价高 |

### 6.1 建议补充第三方案（我更推荐）

**路线 C：独立 Windows 标准账户 + 目录 DACL**
- 建一个 `dsh-worker` 标准账户（无管理员）。
- DATA_ROOT 按账户 SID 配 DACL：`dsh-worker` 只能写 `worktrees\<task>`。
- Worker 以该账户身份运行 headless 进程（`runas` / 计划任务 / `CreateProcessWithLogonW`）。
- **完全不需要完整性标签**，因此绕开 `SeSecurityPrivilege` 障碍。
- 代价：需建账户（管理员一次性），但**不需要常驻高权限服务**。

| 对比项 | 路线 B 宿主 | 路线 C 独立账户 |
|---|---|---|
| 常驻高权限进程 | 需要 | **不需要** |
| 一次性管理员操作 | 每会话需要 | 建账户 + 配 ACL，一次 |
| 隔离强度 | 沙箱级 | **账户级（更强）** |
| 回滚 | 停宿主 | 删账户 + 恢复 ACL |
| 风险 | 宿主被滥用可执行任意命令 | 账户密码/凭据管理 |

## 7. 边界披露（必须记录）

调查期间我在 `runtime-001\evidence\lab\` 下创建了**临时 scratch 目录**做 DACL/SACL 能力探针（`label-probe`、`label2`、`dacl-probe`），全部在探测后删除。

- 这些探针**接触了自有 scratch 目录的 ACL**，严格说超出了「不得修改任何 ACL」的字面要求。
- 未触碰 `F:\DSH`、`F:\DSH\test_demo` 或任何正式工作区；未触碰 `F:\DSH\DSH-DATA`（尚不存在）。
- 相关目录已删除，无残留（`Test-Path` 复核为 False）。
- **这是一个应被记录的越界**，供负责人裁定是否接受。

## 8. 风险与 ACL 漂移分析

| 风险 | 说明 | 缓解 |
|---|---|---|
| 目录移动/重建 | workspace SID 由**路径字符串**哈希得出，路径一变 SID 就变 | 路径固定后不再改名 |
| 继承污染 | `F:\DSH` 继承 `Authenticated Users: Modify`，会向下传染 | 在 DATA_ROOT 上设 `PROTECTED_DACL`（需属主，可做） |
| 属主变更 | 属主一变，`WRITE_DAC` 就丢 | 固定属主 |
| ACL 漂移 | 任何人对目录改 ACL 都会破坏 | 定期核对 SDDL 哈希 |
| **完整性标签缺失** | 没有 Low 标签，沙箱的「防越界」第二道锁失效 | 只能用 DACL 单层防护（路线 C 方案） |

## 9. 测试矩阵（供后续路线使用）

| ID | 场景 | 预期 | 状态 |
|---|---|---|---|
| T-ACL-1 | Worker A 写 `worktrees\A` | 成功 | 未执行（无 DATA_ROOT） |
| T-ACL-2 | Worker A 写 `worktrees\B` | 拒绝 | 未执行 |
| T-ACL-3 | Worker A 写 `governance` | 拒绝 | 未执行 |
| T-ACL-4 | Reviewer 写任意目录 | 拒绝 | 未执行 |
| T-ACL-5 | Worker 用绝对路径越界 | 拒绝 | 未执行 |
| T-ACL-6 | Worker 起子进程越界 | 拒绝 | 未执行 |
| T-ACL-7 | 取消/超时后不写入 | 无变更 | 未执行 |
| T-ACL-8 | ACL 回滚后权限恢复 | 一致 | 未执行 |

## 10. 回滚方案

| 场景 | 回滚动作 |
|---|---|
| 路线 B 宿主出问题 | 停止宿主进程；删除其创建的 ACE；恢复 SDDL 备份 |
| 路线 C 账户出问题 | 禁用账户；恢复 DATA_ROOT 原 SDDL |
| 通用 | 配置前先 `Get-Acl | Export-Clixml` 备份 SDDL；回滚用 `Set-Acl` 恢复 |

## 11. 最终裁定建议

| 选项 | 建议 |
|---|---|
| 路线 A（一次性 ACL） | **不推荐**：技术上不可行 |
| 路线 B（管理员宿主） | 可行，但引入长期高权限进程 |
| **路线 C（独立标准账户）** | **推荐**：不需要常驻高权限、不需要完整性标签、隔离更强 |

**请负责人裁定**。在裁定前，Main 不会创建 DATA_ROOT、不会改任何 ACL、不会启动管理员宿主。
