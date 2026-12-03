> **归档声明（R3）**：本文为 R1 阶段的历史摘要，其中 A5 一行的「无继承 `(WD,AD,D)`」写法**已被 R3 推翻**（P4 必须带 `(OI)(CI)`）。当前方案以 `RUNTIME-21` §5.2 为准。本文仅作追溯，不得据以实施。

# RUNTIME-002-R1 修订摘要（不超过两页）

**任务编号**：`DSH-RUNTIME-002-R1`
**基线**：`main@b4e4114`
**性质**：只读调查 + 设计修订；**未执行任何系统变更**
**日期**：2026-12-03

---

## 1. 本次修复了什么

| # | 负责人指出的问题 | 原缺陷 | 修正 | 落实位置 |
|---|---|---|---|---|
| **R1** | Reviewer 未纳入父目录与安装目录保护 | 原设计只给 `DSH-WORKERS` 加 Deny，Reviewer 不在组内 → **Reviewer 可写 `F:\DSH` 与 `F:\DeepSeek Harness`**，可篡改 DSH 主程序 | 新增 `DSH-ISOLATED` 组（4 Worker **+ Reviewer**），父目录/安装目录/盘符根的 Deny 对象改为 `DSH-ISOLATED`；保留 `DSH-WORKERS` 仅用于 `worktrees\` 遍历授权 | 21 §1.1/§4.2–4.3；23 §2.1–2.4；22 T24–T25 |
| **R2** | Worker 可在 `F:\` 根任意写入 | 原结论是「建议不改根 ACL，接受风险」——但未量化，也未查其他盘 | 实测 `F:\`、`D:\`、`E:\` 三根 AU 掩码均为 `0x1301bf`（含 `FILE_WRITE_DATA`/`FILE_APPEND_DATA`/`DELETE`）；给出 P4 方案：`DSH-ISOLATED:(WD,AD,D)` **无继承**（只挡根，不影响遍历与子树）；明确需管理员（`F:\` 属主 SYSTEM，当前用户无 `WRITE_DAC`） | 21 §5；23 C-11/C-12 |
| **R3** | DATA_ROOT 先建后设有继承窗口 | 原方案 `New-Item` → `Set-Acl`，中间窗口内任何进程可写（目录继承 `AU: Modify`） | 改用 `[System.IO.Directory]::CreateDirectory($path, $DirectorySecurity)` **创建即带受保护 DACL**。**已实测通过**：`protected=True`、`auAce=0` | 21 §9；23 §2.3；22 T28 |
| **R4** | 槽位复用污染 | 原设计未说明同槽位跨任务的隔离与清理 | 新增槽位锁（`CreateNew` 互斥）、每任务独立 `DSH_HOME`、任务结束清空 `tmp\worker-N\home`+`temp`、四项可验证的释放条件 | 21 §10；22 T29–T30 |
| **R5** | 凭据管理器安全描述不准确 | 原文写「只有管理员可解」——**错** | 修正为「按**用户账户**隔离」：`wu'lei` 名下任何进程无需提权即可 `CredRead`+`CryptUnprotectData`；其他用户因 `C:\Users\wu'lei` 是 protected ACL 而不能读。并写明明文存活路径（`CredRead` → `SecureStringToGlobalAllocUnicode` → `CreateProcessWithLogonW` → `ZeroFree`） | 21 §11；23 §5.1 |
| **文档** | 基线字段写成 `7fee7b8` 但内容基于 `b4e4114` | 版本与实际不符 | 全部 5 份文档统一为 `main@b4e4114` 并加「修订：R1」行 | 20–24 头部 |

---

## 2. 仍然存在的风险

| # | 风险 | 严重性 | 状态 |
|---|---|---|---|
| **R-1** | **Main 进程被攻破 → 可读全部 5 个槽位凭据** | **高** | 无法用 DACL 消除（DPAPI 按用户隔离）。建议季度轮换 + Main 最小化运行。**需负责人知情** |
| **R-2** | Worker/Reviewer 仍可**读** `F:\DSH` 下的治理材料（Deny 只挡 W/D） | 中 | 需裁定 A4（只读 vs 完全不可见） |
| **R-3** | `C:\Windows\Temp` 的 ACL 连读取都被拒（无 `READ_CONTROL`），**Worker 是否可写未知** | 中 | 待 T23/T26 实测 |
| **R-4** | `F:\Claude\temp` 等共享目录 `AU=Modify`，Worker 可写 | 中 | 记录为非预期可写位置；本轮不处理 |
| **R-5** | `CreateProcessWithLogonW` 在非提权下能否成功**未实测** | 中 | 列为实施第一步验证 |
| **R-6** | `D:\`、`E:\` 根若不批 C-12，Worker 仍可在两盘根建删 | 中 | 审批项 A6 |
| **R-7** | 槽位复用的清理方案未经实测（T29/T30 未执行） | 低 | 设计已给可验证判据 |
| **R-8** | 账户 profile 磁盘占用 0.5–1.5 GB | 低 | 知情即可 |

---

## 3. 最终推荐的身份与 ACL 模型

### 3.1 身份

```text
Main        wu'lei                  （属主，Administrators deny-only，Medium）
Worker×4    dsh-worker-1…4          （标准用户，各自独立 SID，属 DSH-ISOLATED + DSH-WORKERS）
Reviewer    dsh-reviewer            （标准用户，独立 SID，属 DSH-ISOLATED，不属 DSH-WORKERS）
Other       dsh-other（仅测试用）    （不属于任何组）
```

启动方式：`CreateProcessWithLogonW`；凭据用 `CredRead`/`CredWrite`（`CRED_TYPE_GENERIC`，`CRED_PERSIST_LOCAL_MACHINE`）。

### 3.2 ACL 规则（四条）

| 规则 | 目标 | 掩码 | 继承 | 需管理员 |
|---|---|---|---|---|
| **P3** | `F:\DSH\DSH-DATA` + 六子目录 | 创建时带 `PROTECTED_DACL` + 显式 ACE | 受保护（阻断） | 否 |
| **P1** | `F:\DSH` | `DSH-ISOLATED` Deny `(W,D)` | `(OI)(CI)` | 否 |
| **P2** | `F:\DeepSeek Harness` | 同上 | `(OI)(CI)` | 否 |
| **P4** | `F:\`（及 `D:\`、`E:\`） | `DSH-ISOLATED` Deny `(WD,AD,D)` | **无** | **是** |

**强制顺序**：P3 → P1/P2 → P4。先建受保护数据区，再加父目录 Deny，最后处理盘符根。

### 3.3 为什么这个模型成立

- **身份维度**：4+1 个独立 SID，DACL 可精确区分；
- **父目录**：Deny 覆盖 Worker 与 Reviewer，且不依赖「移除 AU 继承」这种高影响改动；
- **数据区**：`PROTECTED_DACL` 阻断父目录继承，任务目录只需给对应槽位一条 ACE；
- **Reviewer**：只给 `RX`，不给 `W`/`D` → 无法改、删、重命名、覆盖；结论走 stdout 由 Main 归档；
- **无 SACL**：全程只用 DACL，绕开本机缺 `SeSecurityPrivilege` 的障碍（R-AP-03 的结论仍然成立）。

---

## 4. 需要负责人批准的具体系统变更

| 批准项 | 内容 | 需管理员 | 风险 |
|---|---|---|---|
| **A1** | 创建 `DSH-ISOLATED`、`DSH-WORKERS` 两个组 + 5 个标准账户 | **是** | 低 |
| **A2** | `F:\DSH` 与 `F:\DeepSeek Harness` 加 `DSH-ISOLATED:(OI)(CI)(W,D)` Deny | 否（属主） | 中（配错导致 Worker 起不来或写不了） |
| **A3** | 原子创建 `F:\DSH\DSH-DATA` + 六目录（带受保护 DACL） | 否（属主） | 中 |
| **A4** | Worker/Reviewer 对 `F:\DSH`：只读 or 完全不可见 | — | 需裁定 |
| **A5** | `F:\` 根加 `DSH-ISOLATED:(WD,AD,D)` Deny（无继承） | **是** | 中 |
| **A6** | `D:\`、`E:\` 根加同类 Deny | **是** | 中 |
| **A7** | 凭据写入方式：`CredWrite`（推荐）/ `cmdkey` | 否 | 中 |
| **A8** | 接受 5 个账户 profile 磁盘占用 | — | 低 |

---

## 5. 本轮未做的事（自证）

```text
F:\DSH\DSH-DATA exists          = False
dsh-worker-1 / dsh-reviewer     = 不存在
DSH-ISOLATED / DSH-WORKERS 组   = 不存在
F:\DSH deny_count               = 0
F:\DeepSeek Harness deny_count  = 0
凭据 DSH-WORKER* / DSH-REVIEWER = 未写入
T01–T31                         = 未执行
```

**设计可行不等于授权实施；审批材料完成不等于 ENV-G1 通过。**
