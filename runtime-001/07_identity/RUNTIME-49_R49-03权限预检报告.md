# RUNTIME-49 R49-03 A1 权限预检报告

**性质**：**只读预检**。本轮**未创建**任何账户/组，**未修改**任何 ACL/DACL/SACL，**未创建** `F:\DSH\DSH-DATA`。
**采集时间**：2026-12-04 17:00 / 17:14（Asia/Shanghai）
**原始采集**：`runtime-001/evidence/a0-r49-rca/perm-precheck-raw.txt`、`r49-03-perm-precheck.txt`

---

## 0. 结论

> **当前不满足 A1 的任何一项前置条件。**
> 4 项硬前置中 **4 项未满足**：无专用账户池、无隔离组、无 `DATA_ROOT`、`F:\DSH` 对全部已认证用户可写。
> 且存在一个必须优先解决的结构性障碍：**`F:\` 盘符根对 `Authenticated Users` 授予了带 `(OI)(CI)` 的 Modify**，这使任何“在 `F:\DSH` 下做隔离”的方案都无法只靠子目录 ACL 成立。

---

## 1. 账户与组现状

| 检查项 | 实测值 | 前置要求 | 判定 |
|---|---|---|---|
| `dsh*` 本地账户数量 | **0** | 需常驻账户池 | **未满足** |
| `DSH*` 本地组数量 | **0** | 需 `DSH-ISOLATED` / `DSH-WORKERS` 等 | **未满足** |
| 现有账户 | Administrator(禁用)、DefaultAccount(禁用)、Guest(启用)、QxcSandboxOnline2CN/3CN/4CN/CN、WDAGUtilityAccount(禁用)、`wu'lei` | — | 与本任务无关 |
| 当前运行身份 | `DESKTOP-V42JQB9\wu'lei`，SID `S-1-5-21-3048515642-2009128839-3012265325-1001` | — | **当前就是 Main 身份** |

> 注：本机存在 4 个 `QxcSandboxOnline*` 账户，**与本项目无关**，不得复用、不得修改。

---

## 2. `F:\DSH` 的读取/写入边界

### 2.1 实测 ACL

```text
AreAccessRulesProtected = False          ← 继承未被阻断
BUILTIN\Administrators   FullControl               Allow  inherited=True  inherit=None
BUILTIN\Administrators   (268435456)               Allow  inherited=True  inherit=ContainerInherit,ObjectInherit
NT AUTHORITY\SYSTEM      FullControl               Allow  inherited=True  inherit=None
NT AUTHORITY\SYSTEM      (268435456)               Allow  inherited=True  inherit=ContainerInherit,ObjectInherit
NT AUTHORITY\Authenticated Users  Modify,Synchronize  Allow  inherited=True  inherit=None
NT AUTHORITY\Authenticated Users  (-536805376)     Allow  inherited=True  inherit=ContainerInherit,ObjectInherit
BUILTIN\Users            ReadAndExecute,Synchronize Allow  inherited=True  inherit=None
BUILTIN\Users            (-1610612736)             Allow  inherited=True  inherit=ContainerInherit,ObjectInherit
```

**Deny ACE 数量 = 0。**

### 2.2 语义解读

`-536805376` 是 `FileSystemRights` 的组合值，包含 `Modify` 所需的全部位（含 `Delete`、`WriteData`、`AppendData`、`WriteAttributes`、`DeleteSubdirectoriesAndFiles` 等），且 `Inherit=ContainerInherit,ObjectInherit`。

**这意味**：
> 任何成功登录的本地用户（`Authenticated Users` 成员）对 `F:\DSH` **及其所有子对象**拥有 `Modify` 权利——可创建、改写、删除任意文件与目录。

### 2.3 对 Worker/Reviewer 读取边界的直接影响

| 要求 | 现状 | 判定 |
|---|---|---|
| Worker 只能读 `DSH-DATA` 内被授权任务 | `DSH-DATA` 不存在；且 `F:\DSH` 全可写 | **无法实现** |
| Reviewer 只能读被授权交付物 | 同上 | **无法实现** |
| Worker/Reviewer 不得读现有 `F:\DSH` 项目/代码/治理材料 | 现状**完全可读可写** | **不满足** |
| 仅靠目录 ACL 即可隔离 | **不成立** | **不满足** |

### 2.4 盘符根继承问题（结构性障碍）

`F:\` 根的 ACL：

```text
NT AUTHORITY\Authenticated Users  (-536805376)  Allow  inherited=False  inherit=ContainerInherit,ObjectInherit
NT AUTHORITY\Authenticated Users  Modify,Synchronize  Allow  inherited=False  inherit=None
BUILTIN\Users  ReadAndExecute,Synchronize  Allow  inherited=False  inherit=None
BUILTIN\Users  (-1610612736)  Allow  inherited=False  inherit=ContainerInherit,ObjectInherit
```

`F:\DSH` 上的这些 ACE 全部 `IsInherited=True`，**直接来自 `F:\` 根**。

由此得出两条硬约束（与本项目既有记忆一致，本轮只读复核予以确认）：

1. **`DSH-DATA` 必须使用 `PROTECTED_DACL`**（原子创建时即设保护），否则会继承 `F:\` 的 AU Modify，隔离立即失效。
2. **仅在 `F:\DSH` 上加“无继承”的 Deny 挡不住删除/重命名子对象**：因为每个子对象**自身**就带有来自根的 `DELETE`（`SD`）位。要阻止删除必须用 `(OI)(CI)` 的 Deny，并依赖 `DSH-DATA` 的 protected DACL 避免把自己锁死。

> 本轮**未实施**上述任何 ACL 变更。此处仅为预检结论。

---

## 3. `DATA_ROOT=F:\DSH\DSH-DATA` 授权前置条件

| 前置条件 | 现状 | 缺口 |
|---|---|---|
| `F:\DSH\DSH-DATA` 存在 | **不存在** | 需创建（本轮禁止） |
| 创建时即 `PROTECTED_DACL` | 不适用 | 需用 `Directory.CreateDirectory(path, DirectorySecurity)` 原子创建 |
| 属主为 Main 账户 | 不适用 | — |
| 显式授予 `DSH-WORKERS` 仅任务子目录 `(OI)(CI) Modify` | 不适用 | 组不存在 |
| 显式授予 `DSH-REVIEWERS` 仅任务子目录 `(OI)(CI) Read` | 不适用 | 组不存在 |
| 移除 `Authenticated Users` 继承 | 不适用 | 需 protected DACL |
| 备份 ACL 到 `F:\DSH\DSH-DATA\governance\acl-backup` | 不适用 | 需先建 DATA_ROOT 再备份（顺序约束） |

**执行顺序约束（P3 → P1/P2 → P4）**：
因为备份必须保存「修改前」快照，而备份路径又在受保护目录下，所以必须：
1. 先原子创建受保护的 `DSH-DATA`（P3）
2. 校验保护生效
3. 保存 ACL 快照
4. 再改父目录 `F:\DSH` 的 ACL（P1/P2/P4）

---

## 4. 跨账户启动与凭据边界

| 检查项 | 结论 |
|---|---|
| 是否可用 `CreateProcessWithLogonW` 由非提权进程启动 | **可以**（既有 RUNTIME 阶段已验证机制可用） |
| 账户不存在时的错误码 | `1326 ERROR_LOGON_FAILURE`，可据此区分「机制不通」与「缺账户」 |
| 当前是否有可用 test 账户 | **无**（`dsh*` = 0） |
| 密码/凭据存放 | **本轮未创建、未读取任何凭据** |
| DSH 凭据现状（既有结论） | `%USERPROFILE%\.dsh\.credentials.yaml` 为**明文 YAML**；DSH 支持环境变量凭据并**向子进程继承** |
| 因此 Worker 的凭据策略 | **必须**使用独立账户 + 独立可吊销 key；**禁止**复制 Main 密钥；环境变量只算传递方式，**不构成隔离** |

**未满足项**：无独立账户 → 无法做到凭据隔离；无组 → 无法授权；无 `DATA_ROOT` → 无落点。

---

## 5. 未满足条件汇总

| # | 未满足条件 | 影响 | 解除方式 |
|---|---|---|---|
| P-1 | `dsh*` 账户池 = 0 | 无法跨账户启动、无法隔离凭据 | 需 A1 批准后创建常驻账户池 |
| P-2 | `DSH*` 组 = 0 | 无法按角色授权 | 需 A1 批准后创建 |
| P-3 | `F:\DSH\DSH-DATA` 未建 | 无授权落点 | 需批准后原子创建 + PROTECTED_DACL |
| P-4 | `F:\` 根对 AU 授予 `(OI)(CI) Modify` | 继承污染，子目录隔离失效 | 需 `PROTECTED_DACL`（非删根 ACE） |
| P-5 | `F:\DSH` 现有 Deny = 0，AU 完全可写 | Worker 可读写全部项目/治理/历史证据 | 需 A1 后按 P1/P2/P4 施加 |
| P-6 | 无 ACL 快照 | 变更不可回滚 | 需先建 DATA_ROOT 再备份 |
| P-7 | 无独立 Reviewer 复核实测能力 | 交叉验证受限 | 需补真实独立复核 |

---

## 6. 本轮边界自证

| 项 | 值 |
|---|---|
| 创建/删除账户 | **0** |
| 创建/删除组 | **0** |
| 修改 ACL / DACL / SACL / Deny ACE | **0** |
| 创建 `F:\DSH\DSH-DATA` | **否** |
| 写入或读取凭据 | **0**（未接触 `.credentials.yaml` 内容） |
| 执行 A0 管理员实测 | **未执行** |
| 真实模型请求 | **0** |
| 真实跨账户 Worker | **0** |
| 安装服务/插件/改全局安全配置 | **0** |

**验证命令与结果**：

```text
dsh_users=0   dsh_groups=0   DSH-DATA exists=False
F:\DSH AreAccessRulesProtected=False   deny=0
```

---

## 7. 判定

| 项目 | 判定 |
|---|---|
| R49-03 权限预检本身 | **已完成**（只读，事实已采集） |
| A1 前置条件是否满足 | **不满足（0/7）** |
| 是否可进入 A1 | **不可**，须负责人另行批准，且需先解决 P-4 结构性障碍 |
| 是否影响 `T-JOB-03` | **不影响**（`T-JOB-03` 不依赖 A1，但也不证明 A1 场景） |
