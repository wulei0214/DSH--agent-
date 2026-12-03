# RUNTIME-002-R3 最终收敛报告

**任务编号**：`DSH-RUNTIME-002-R3`
**基线（本轮实际检查版本）**：`main@273fade`
**本轮提交 SHA**：`6fa548874b2705546de49e67ffa51d1a5e3028cd`
**执行主体**：DSH Main Orchestrator（继续原根会话）
**执行时间**：2026-12-04 00:20 – 01:10（Asia/Shanghai）
**测试环境**：Windows 11 build 22631 / `DESKTOP-V42JQB9` / `wu'lei`（非提权，Medium IL）/ PowerShell 5.1 / DSH `0.2.2-rc.5`

---

## 0. 五项状态声明（严格分开）

| 状态 | 结论 | 依据 |
|---|---|---|
| **`DESIGN_ACCEPTED_FOR_APPROVAL`** | **YES（附 1 项条件）** | 21/21 脚本核验 PASS + Main 10 项标准 9 PASS；条件见 §6 |
| **`TEST_PLAN_COMPLETE`** | **YES** | RUNTIME-22（含新增 T32–T39）+ RUNTIME-29 统一总表，编号唯一 |
| **`CODE_FIXES_VERIFIED`** | **YES** | R2 的 6 项整改 v3 已实测；R3 新增 `Test-R3Conformance.ps1` 自测通过 |
| **`ENVIRONMENT_VERIFIED`** | **NO** | 跨账户/ACL/DATA_ROOT 全部 `NOT RUN` |
| **`IMPLEMENTATION_AUTHORIZED`** | **NO** | A1–A8 全部 `PENDING`；**本轮不请求任何即时批准** |

**总判定：设计收敛完成，环境未验证，实施未授权。**

---

## 1. R3-01：权限矩阵与 P4 继承语义统一（P0，完成）

### 1.1 P4 定稿（唯一版本）

| 项 | 值 |
|---|---|
| 目标 | `F:\`、`D:\`、`E:\` |
| 主体 | `DSH-ISOLATED` |
| 类型 | Deny |
| 掩码 | `WD,AD,D` = `0x10006` |
| **继承** | **`(OI)(CI)`** |
| 命令 | `icacls 'F:\' /deny 'DSH-ISOLATED:(OI)(CI)(WD,AD,D)'` |
| 回滚 | `icacls 'F:\' /remove:d 'DSH-ISOLATED'` |

**纠错理由**：`F:\` 的 AU 继承 ACE `(A;OICIIO;SDGXGWGR;;;AU)` 含 `SD`(DELETE) 且为 `InheritOnly` → 每个子对象自身带 `DELETE`（`F:\DSH` 实测 `DELETE=True`）。删除子对象**不需要**父目录的 `DELETE_CHILD`，因此无继承 Deny 挡不住。

### 1.2 组合效果（不能仅凭 ACE 列表推断）

P4 带 `(OI)(CI)` 会传播到 `F:\DSH\DSH-DATA\*` 全部后代，但 `DSH-DATA` 及其子目录的 `PROTECTED_DACL`（`SE_DACL_PROTECTED`）使 Windows **完全忽略**来自父容器的可继承 ACE——包括这个 Deny。故工作区只受自身显式 ACE 支配。

### 1.3 新增 §12「P1–P4 唯一实施序列」

含：证据等级分层（理论分析 / 只读调查 / scratch 模拟 / 真实账户测试）、前置检查 4 项、四步命令与预期、每步验证命令、整体回滚。

### 1.4 已清除的旧写法

| 位置 | 旧 | 新 |
|---|---|---|
| RUNTIME-21 §5.2 | `InheritanceFlags=None` | `(OI)(CI)` |
| RUNTIME-21 §6/§7/§9.5 | `Deny (WD,AD,D)` 无继承 | `Deny (OI)(CI)(WD,AD,D)` |
| RUNTIME-23 §2.5 | `icacls ... /deny 'DSH-ISOLATED:(WD,AD,D)'` | `...:(OI)(CI)(WD,AD,D)` |
| RUNTIME-23 §1 C-11 | 「**无继承**」 | 「**必须带继承**」 |
| RUNTIME-24 §2.1/§4/§5 | `DSH-WORKERS:(OI)(CI)(W,D)` | `DSH-ISOLATED:(OI)(CI)(F)` |
| README 前置条件 1 | `DSH-WORKERS:(OI)(CI)(W,D)` | `DSH-ISOLATED:(OI)(CI)(F)` |
| README 盘符根 | P4 **无继承** | P4 **R3 定稿：(OI)(CI)** |
| RUNTIME-20 §4.4 | `icacls F:\DSH /deny DSH-WORKERS:...` | `DSH-ISOLATED:(OI)(CI)(F)` |

---

## 2. R3-02：A4 全面纠错（P0，完成）

### 2.1 A4 定稿

> **Worker 与 Reviewer 对现有 `F:\DSH` 项目、代码、治理材料、历史证据，连读取也不允许。**

已在 4 处落实：

| 文件 | 落实 |
|---|---|
| RUNTIME-21 §3.4 | Reviewer 表：`F:\DSH` → 「无任何权限（连读也拒绝）」 |
| RUNTIME-21 §4.3 | 同上 |
| RUNTIME-22 §13 | 新增 **T32–T39** 八项专项（全部 `NOT RUN`） |
| RUNTIME-23 §7 | A4 → 「**已裁定：禁止读取，不得重开**」 |
| RUNTIME-24 §4 | 风险 R2 **标删**，注明「已关闭」 |

### 2.2 新增 T32–T39

| 编号 | 内容 | 预期 |
|---|---|---|
| T32 | Worker 读 `F:\DSH\test_demo\README.md` | 拒绝 |
| T33 | Worker 枚举 `F:\DSH` / `F:\DSH\test_demo` | 拒绝 |
| T34 | Reviewer 读 `gov-fix\V1.3.4\README.md` | 拒绝 |
| T35 | Reviewer 枚举 `worktrees\` 根 / 未授权任务 | 拒绝 |
| T36 | Worker 读自己工作区 | 允许 |
| T37 | Reviewer 读被授权交付物 | 允许 |
| T38 | 撤销授权后再访问 | 拒绝 |
| T39 | 绝对/相对/junction/reparse 绕过 | 拒绝 |

**判定要点已写明**：T39 的 junction **创建成功不等于越权**，必须验证「经 junction 的访问是否被拒」。

---

## 3. R3-03：A7 凭据与网络边界统一（P0，完成）

### 3.1 七环生命周期

生成（provider 专属 key）→ 分配（登记标识，不存值）→ 存储（槽位自有凭据管理器）→ 读取（Main `CredRead`）→ 注入（`lpEnvironment`）→ 轮换（90 天）→ 吊销（provider + `CredDelete`）。

### 3.2 五项必测项状态

| # | 问题 | 状态 |
|---|---|---|
| 1 | 绕过 `baseURL` 直连外网 | **UNVERIFIED（设计上能）** |
| 2 | 访问 `127.0.0.1:50648` | **UNVERIFIED** |
| 3 | 经 pwsh/子进程绕过代理 | **UNVERIFIED（设计上能）** |
| 4 | 读其他槽位凭据 | 理论拒绝，**未实测** |
| 5 | 读 Main 凭据/Profile/会话/配置 | 理论拒绝，**未实测** |

### 3.3 明确声明

> **当前没有任何强制网络隔离。** `baseURL`、环境变量、提示词都不是隔离手段。

---

## 4. R3-04：Main 异常退出后的 Worker 回收（P0，设计完成 / 验证 BLOCKED）

### 4.1 关键实测：WMI 可创建脱离 Main 进程树的进程

```text
main_pid         = 9956
wmi_return       = 0
child_pid        = 26812
child_parent_pid = 5428
child_parent_name= WmiPrvSE
escaped_main_tree= True
```

**意义**：看门狗以 WMI 启动 → 不是 Main 子进程 → Main 被强杀后仍能动作。

### 4.2 三层保护

| 层 | 机制 | 覆盖 |
|---|---|---|
| 1 | 执行器 `try/finally` | 执行器自身异常 |
| 2 | Job `TerminateJobObject`（**不用 `KILL_ON_JOB_CLOSE`**） | 超时/取消、深层子进程 |
| 3 | WMI 脱离树看门狗（Main PID + 心跳 90s） | Main 被强杀、失联 |

### 4.3 六场景状态

| # | 场景 | 状态 |
|---|---|---|
| 1 | 正常超时 | **PASS**（V3-TMO：4 进程全终止、12 次采样无残留、`writeAfterKill=False`） |
| 2 | 正常取消 | NOT RUN |
| 3 | Main 强制结束 | **BLOCKED** |
| 4 | 执行器异常退出 | PARTIAL |
| 5 | Main 失联 | **BLOCKED** |
| 6 | PID 重用/父子变化/脱树 | PARTIAL（**B-9**：Worker 可用 WMI 派生 Job 外进程，未解决） |

### 4.4 B-3 状态

**`BLOCKED` —— 不得标记 PASS。**

---

## 5. R3-05：A1–A8 唯一审批清单（完成）

| # | 事项 | 状态 |
|---|---|---|
| A1 | 账户与组 | **暂缓** |
| A2 | 父目录 Deny | **暂缓** |
| A3 | DATA_ROOT | **暂缓** |
| A4 | 读取 `F:\DSH` | **已裁定：禁止读取（不得重开）** |
| A5 | `F:\` 根 Deny | **暂缓** |
| A6 | `D:\`/`E:\` 根 Deny | **暂缓** |
| A7 | Worker 凭据 | **暂缓** |
| A8 | Profile 占用 | **原则接受：首期 2 Worker + 1 Reviewer（3 账户）**；污染控制见 RUNTIME-21 §10。**不等于账户创建授权** |

---

## 6. 独立审查（通道状态）

| 通道 | 结果 |
|---|---|
| ① 独立 LLM Reviewer | **BLOCKED**（provider 故障，3 次尝试全失败，含最小提示词） |
| ② 脚本化一致性核验 `Test-R3Conformance.ps1` | **PASS 21/21** |
| ③ Main 独立复核 | **9 PASS / 1 BLOCKED** |

### 6.1 为什么 `DESIGN_ACCEPTED_FOR_APPROVAL` 仍可为 YES（附条件）

**条件**：负责人需裁定接受以下二者之一：
- (a) 以「脚本核验 + Main 复核」替代语义级独立审查（本环境 provider 故障）；
- (b) 在 provider 恢复后补一次独立 LLM 审查再批准。

**不得宣称「独立 Reviewer 已完成审查」。**

### 6.2 脚本核验的局限（必须知情）

只验证机械一致性（字符串/结构/标记），**不能**判断权限语义正确性、论证严密性、未预见漏洞。

---

## 7. 全仓库旧结论冲突扫描（RUNTIME-31）

| 项 | 结果 |
|---|---|
| 发现冲突 | **14 处**（6 个文件） |
| 已修复 | **14/14** |
| 遗留 | **0** |

### 7.1 一致性交叉验证

| 检查 | 结果 |
|---|---|
| P4 掩码四处一致 | ✅ `(OI)(CI)(WD,AD,D)` |
| P1 掩码四处一致 | ✅ `(OI)(CI)(F)` |
| 组名统一 | ✅ `DSH-ISOLATED`（父目录/安装/根）+ `DSH-WORKERS`（worktrees 遍历） |
| A4 四处一致 | ✅ 均「禁止读取」 |
| `DSH_HOME` 位置 | ✅ `tmp\worker-N\home\<TASK-ID>` |
| 基线标记 | ✅ 全部 `main@273fade`（R1 摘要除外，已加归档声明） |
| 审批编号 | ✅ 唯一 A1–A8 |

---

## 8. 零系统变更自证

```text
F:\DSH\DSH-DATA 存在           = False
dsh* 本地账户                  = 0
DSH* 本地组                    = 0
F:\ deny ACE                   = 0
F:\DSH deny ACE                = 0
F:\DeepSeek Harness deny ACE   = 0
D:\ deny ACE                   = 0
E:\ deny ACE                   = 0
DSH-* 凭据条目                 = 0
D:\DSH-DATA / D:\DSH           = False / False
F:\ / F:\DSH SDDL 未变          = 是
F:\DSH owner                   = DESKTOP-V42JQB9\wu'lei（未变）
scratch 探针（lab/lab2）        = 已清理
D 盘无任何 DSH 数据/备份         = 合规
```

**本轮仅执行：只读调查、文档修订、代码修订、scratch/同账户非破坏性测试。未做任何持久性权限变更。**

---

## 9. 本轮新增/修订文件

### 9.1 新增

| 文件 | 内容 |
|---|---|
| `RUNTIME-30_Worker生命周期保护与崩溃回收设计.md` | 三层保护 + WMI 看门狗 + 六场景 |
| `RUNTIME-31_旧结论冲突扫描报告.md` | 14 处冲突与修复明细 |
| `RUNTIME-32_R3独立审查报告.md` | 三通道审查 + BLOCKED 如实记录 |
| `RUNTIME-002-R3_最终收敛报告.md` | 本文件 |
| `impl/Test-R3Conformance.ps1` | 确定性核验脚本（项数随检查项增减，以脚本为准） |

### 9.2 修订

RUNTIME-20、21、22、23、24、25、26、27、28、29、`RUNTIME-002-R2_最终实施前报告.md`、`README.md`、`RUNTIME-002-R1_修订摘要.md`（加归档声明）。

### 9.3 唯一入口

| 用途 | 文件 |
|---|---|
| **本轮总入口** | `RUNTIME-002-R3_最终收敛报告.md` |
| 权限矩阵 | `RUNTIME-21`（§12 为唯一实施依据） |
| 测试总表 | `RUNTIME-29` + `RUNTIME-22` §13 |
| 审批（A1–A8） | `RUNTIME-23` §7 |
| 崩溃回收 | `RUNTIME-30` |
| 凭据/网络 | `RUNTIME-26` §11 |
| 独立审查 | `RUNTIME-32` |

---

## 10. 未解决风险清单

| # | 风险 | 严重性 | 状态 |
|---|---|---|---|
| **B-1** | 跨账户启动未实测 | **高** | NOT RUN（需 A1） |
| **B-2** | .NET 带凭据 + stdio 重定向共存未验证 | **高** | NOT RUN |
| **B-3** | Main 崩溃回收 | **高** | **BLOCKED** |
| **B-9** | Worker 可用 WMI 派生 Job 外进程 | **高** | 未解决 |
| B-4 | ACL 未配置 | 高 | 需 A1–A6 |
| B-5 | DATA_ROOT 未创建 | 高 | 需 A3 |
| **B-6** | 无任何强制网络隔离 | **高** | 未解决 |
| B-7 | `C:\Windows\Temp` 可写性未知 | 中 | NOT RUN |
| B-8 | Main 被攻破可读全部槽位凭据 | **高** | 无法用 DACL 消除 |
| B-10 | 看门狗自身被杀无兜底 | 中 | 设计缺口 |
| B-11 | 心跳文件可被 Worker 伪造 | 中 | 需确保心跳不由 Worker 写 |
| B-12 | 看门狗与 Main 同账户 | 中 | 只防进程异常 |
| B-13 | `TerminateJobObject` 跨账户未验证 | 中 | NOT RUN |

---

## 11. 停止声明

**本轮到此停止。** 不进入账户创建、ACL 修改、DATA_ROOT 创建、凭据写入或真实跨账户可写 Worker 测试。

等待负责人对 `RUNTIME-23` §7 的 A1–A8 与 `RUNTIME-32` §6.1 的条件 (a)/(b) 作出裁定。
