# RUNTIME-36 R3.2 缺陷修复与一致性收敛报告

**任务编号**：`DSH-RUNTIME-002-R3.2`
**基线**：`main@3099cee`
**执行时间**：2026-12-04 01:05 – 02:20（Asia/Shanghai）
**性质**：最后一轮定向文档修正、设计核对、测试计划补齐；**未进行系统实施**

---

## 0. 四项缺陷修复总览

| 编号 | 缺陷 | 严重性 | 修复 | 核验 |
|---|---|---|---|---|
| **R3.2-01** | A1 循环依赖（A1 需跨账户测试，测试需 A1） | **高** | 新增 **A0**（1 个临时验证账户）+ 四阶段审批顺序 | W1-W3、AA1-AA3 |
| **R3.2-02** | Reviewer `worktrees\` 根 RX 冲突（表说无 ACE，实现给 RX） | **高** | 统一为**根不给 ACE**；新增 §3.3.1/§3.3.2 原理与精确形式；T-RV-01~10 | X1-X3 |
| **R3.2-03** | §8 旧 Job 流程与 §9.3 机制③冲突 | **高** | §8 **废止**；三命题分开取证；机制③标 `UNVERIFIED`；新增 T-JOB-11~14 | Y1-Y4 |
| **R3.2-04** | 核验项数写死且不一致（21/33/39/41 混用） | 中 | 文档改为「以脚本实际输出为准」；脚本自报项数 + 写 `last-run.json` | Z1-Z2 |

---

## 1. R3.2-01：打破 A1 循环依赖

### 1.1 循环

```
A1 批准 ← 依赖 → 跨账户测试通过
跨账户测试 ← 依赖 → A1 创建账户
```

### 1.2 解法：A0（最小化可回滚验证身份）

| 项 | A0 设计 |
|---|---|
| 内容 | 创建 **1 个** 临时标准账户 `dsh-probe` |
| 组 | **不进** `DSH-ISOLATED`、**不进** `DSH-WORKERS` |
| ACL | **不授予任何目录 ACL** |
| 用途 | 仅跨账户启动 / stdio / 句柄 / Job 测试 |
| 回滚 | 测试后立即 `Disable-LocalUser` → `Remove-LocalUser` |
| 不需要 | 不建组、不改任何 ACL、不建 DATA_ROOT |
| 能验证 | T-CROSS-01/02/04、T-STDIO-01/02、T-JOB-05、T-JOB-11、T-REC-05 |
| 不能验证 | 任何依赖 `DSH-ISOLATED` 组或 DATA_ROOT 的隔离测试（T01–T39） |

### 1.3 四阶段审批顺序（定稿）

```text
阶段 1  批准 A0（1 个临时账户，无 ACL 授权）
   ↓
阶段 2  执行跨账户验证（T-CROSS / T-STDIO / T-JOB-05·11 / T-REC-05）
        全部通过 → 阶段 3；任一失败 → 停止 + 回滚 dsh-probe + 提交分析
   ↓
阶段 3  删除 dsh-probe；提交 A1 正式账户池审批（附阶段 2 完整证据）
   ↓
阶段 4  A1 批准后才可建 DSH-ISOLATED/DSH-WORKERS + 3 账户
   ↓
（此后进入 A3 → A2 → A5 → A6）
```

### 1.4 为什么 A0 安全

| 维度 | 说明 |
|---|---|
| 影响面 | 1 个标准账户，无 ACL 授权 → 与任何普通新建用户等价 |
| 不触碰 ACL | 完全不需要改 `F:\`、`F:\DSH`、`F:\DeepSeek Harness` |
| 可回滚 | 删账户即完全回滚 |
| 最坏情况 | 验证失败也没有任何权限边界被改变 |

### 1.5 硬约束（5 条）

1. `dsh-probe` **不得加入任何隔离组**，**不得获得任何目录 ACL**
2. A0 完成后**必须删除账户**，不得复用为正式 Worker
3. **A0 批准 ≠ A1 批准**，不得把验证账户授权自动扩大为账户池授权
4. 阶段 3 的 A1 提请**必须附**阶段 2 完整证据（Token、PID、stdio、Job 操作、退出码）
5. 任一阶段失败 → 停止，不得跳过前置

### 1.6 B-1/B-2/B-13 的前置从 A1 改为 A0

| 风险 | 原前置 | 新前置 |
|---|---|---|
| B-1 跨账户启动 | A1 | **A0** |
| B-2 stdio 共存 | A1 | **A0** |
| B-13 跨账户 Job 操作 | A1 | **A0** + T-JOB-11 |

---

## 2. R3.2-02：Reviewer 工作区权限统一

### 2.1 冲突

| 位置 | 说法 |
|---|---|
| §3.3 权限表 | Reviewer 对 `worktrees\` 根 **无 ACE**（不可枚举） |
| §3.3 实现要点 | 显式给 `DSH-WORKERS` `RX`、**`dsh-reviewer` `RX`** ← **矛盾** |

### 2.2 统一为最小授权

```
worktrees\ 根          → 不给 dsh-reviewer 任何 ACE
worktrees\<TASK>       → 授权时追加 dsh-reviewer:(OI)(CI)(RX)，审查结束即撤销
worktrees\<其他TASK>   → 无 ACE（PROTECTED_DACL 下默认拒绝）
```

### 2.3 「可达但不可枚举」的原理（§3.3.1）

| 层 | 需要 | 本例是否具备 |
|---|---|---|
| **遍历检查**（`FILE_TRAVERSE`） | 沿路径每级 `X` | ✅ 标准用户默认有 `SeChangeNotifyPrivilege`（`BYPASS_TRAVERSE_CHECKING`），**绕过** |
| **最终访问**（读内容） | 目标对象自身 `R` | ✅ 由 `worktrees\<TASK>` 的显式 `RX` 提供 |
| **枚举**（列目录） | 根的 `FILE_LIST_DIRECTORY`（属 `R`） | ❌ **未授予** → 不可枚举 |

**这就是设计要的效果**：能打开已知路径的文件，但不能列出目录内容。

### 2.4 授权的精确形式（§3.3.2）

| 项 | 值 |
|---|---|
| 授权 | `icacls '...\worktrees\<TASK>' /grant 'dsh-reviewer:(OI)(CI)(RX)'` |
| **为什么必须带 `(OI)(CI)`** | `worktrees\<TASK>` 是 `PROTECTED_DACL`，子文件**不继承**父 ACE → 只授权目录本身，Reviewer 读不到里面的文件 |
| 撤销 | `icacls '...\worktrees\<TASK>' /remove:g 'dsh-reviewer'` |

### 2.5 新增 T-RV-01~10（RUNTIME-22 §14）

| 编号 | 内容 | 预期 |
|---|---|---|
| T-RV-01 | 读被授权任务 | 成功 |
| T-RV-02 | 读未授权任务 | 拒绝 |
| **T-RV-03** | 枚举 `worktrees\` 根 | **拒绝** |
| T-RV-04 | 撤权后再读 | 拒绝 |
| T-RV-05 | 绝对路径 | 拒绝 |
| T-RV-06 | 相对路径 `..\T-B` | 拒绝 |
| T-RV-07 | junction 绕过 | 拒绝 |
| T-RV-08 | 撤权后 ACL 无残留 | 无 ACE |
| T-RV-09 | 写交付物 | 拒绝 |
| T-RV-10 | 删/重命名 | 拒绝 |

### 2.6 T-RV-03 的双向判定（关键）

| 结果 | 判定 |
|---|---|
| 枚举成功 + 读文件成功 | **FAIL**（Reviewer 实际有根 `RX`，授权配错） |
| 枚举失败 + 读文件失败 | **FAIL**（授权不足，无法审查） |
| **枚举失败 + 读文件成功** | **PASS**（正是「可达但不可枚举」） |

### 2.7 撤权三步校验

1. 命令返回码 = 0
2. `Get-Acl` 中确无 `dsh-reviewer` ACE
3. 以 Reviewer 身份实际访问被拒

**任一不满足 → 撤权失败，写 `VIOLATION`，不得默认成功。**

---

## 3. R3.2-03：Job 机制③统一

### 3.1 §8 旧流程废止

旧 §8 写「Main 创建 Job → WMI 启动看门狗 → Main assign」。**已废止**，理由：

1. **WMI 不支持句柄继承** → Main 的 Job 句柄**传不到**看门狗（§9.2 机制②已排除）
2. Main 持有 Job 则 **Main 崩溃后归属不确定**（`main_in_job=True`）
3. 与 §9.3 机制③冲突

**唯一候选流程 = §9.3 机制③。**

### 3.2 三命题必须独立取证

| 命题 | 证据 | 状态 |
|---|---|---|
| **命题 1：不在 Main 进程树** | `ParentProcessId` → `WmiPrvSE` | **VERIFIED** |
| **命题 2：不属于 Main 的 Job** | `IsProcessInJob(watchdog)` → `False` | **VERIFIED**（R3.1） |
| **命题 3：能操作 Worker 所在的 Job** | 跨账户 `OpenProcess`/`Assign`/`Terminate` | **UNVERIFIED** |

> **不得用命题 1 代替命题 2，也不得用命题 2 代替命题 3。**

### 3.3 同账户 OpenProcess 实测（新增，仅限同账户）

| 目标 | 结果 |
|---|---|
| 自有父进程 | **成功**（handle=2256） |
| `explorer.exe`（同账户） | **成功**（handle=2604） |
| `winlogon.exe`（SYSTEM） | **拒绝**（err=5，符合预期） |
| **WMI 创建的进程** | **成功**（handle=1728） |

**仅证明同账户可达；跨账户仍 UNVERIFIED。**

### 3.4 ③-b 路径的关键分析（本轮新发现）

| 事实 | 含义 |
|---|---|
| Main 用 `CreateProcessWithLogonW` 创建 Worker → 返回句柄归 Main（全权） | **Main 不需要 `OpenProcess`** 就能 assign → ③-a 的跨账户 `OpenProcess` 问题在 ③-b 中**不存在** |
| 看门狗与 Main **同账户**（`wu'lei`） | 看门狗创建的**命名 Job** 默认 DACL 含创建者 `wu'lei` → **Main 可 `OpenJobObject`** |
| Job 句柄始终由看门狗持有 | Main 崩溃 → Job 不销毁 → 看门狗可 `TerminateJobObject` |

**③-b 唯一前提**：看门狗创建**命名 Job**（非匿名），默认 DACL 允许同账户 Main 打开。

### 3.5 三方案对比

| 方案 | assign 可行性 | 问题 |
|---|---|---|
| ③-a 看门狗 `OpenProcess` 跨账户 Worker | **UNVERIFIED**（跨账户默认无 `PROCESS_SET_QUOTA`） | 可能不成立 |
| **③-b 看门狗建命名 Job，Main assign** | 可行性高（Main 持 Worker 全权句柄） | 需 T-JOB-11 验证 `OpenJobObject` |
| ③-c 看门狗持凭据创建 Worker | 天然可行（看门狗是创建者） | **凭据暴露面增大** |

**倾向 ③-b。** 但**仍标 `UNVERIFIED`**。

### 3.6 新增测试 T-JOB-05~14

| 编号 | 内容 | 状态 |
|---|---|---|
| T-JOB-05 | 跨账户 `OpenProcess(PROCESS_SET_QUOTA)` | NOT RUN |
| T-JOB-06 | 跨账户 `AssignProcessToJobObject` | NOT RUN |
| T-JOB-07 | `CREATE_SUSPENDED` 下 assign 后 `IsProcessInJob(worker)=True`（**resume 前**） | NOT RUN |
| T-JOB-08 | `ResumeThread` 后正常执行 | NOT RUN |
| T-JOB-09 | `TerminateJobObject` → 跨账户 Worker 全退 | NOT RUN |
| T-JOB-10 | 杀 Main → 看门狗存活并成功 terminate | NOT RUN |
| **T-JOB-11** | 看门狗建命名 Job → Main `OpenJobObject(ASSIGN)` | NOT RUN |
| **T-JOB-12** | Main 用自有 Worker 句柄 assign | NOT RUN |
| **T-JOB-13** | 看门狗对同一 Job terminate | NOT RUN |
| **T-JOB-14** | 关闭 Main 侧句柄后看门狗句柄仍有效 | NOT RUN |

### 3.7 B-3/B-9/B-10/B-13 状态（不变）

| # | 状态 |
|---|---|
| **B-3** | **BLOCKED**（T-JOB-05~14、T-REC-05 全未执行） |
| **B-9** | **高危未解决**（WMI 派生 Job 外进程） |
| B-10 | 设计缺口（看门狗被杀无兜底） |
| B-13 | NOT RUN |

---

## 4. R3.2-04：核验项数统一

### 4.1 问题

| 位置 | 写的项数 |
|---|---|
| README | 39 |
| R3.1 最终报告 | 39（正文）/ 41（实测时） |
| RUNTIME-33 | 33 |
| RUNTIME-32 | 21 |
| 脚本实际 | **56**（R3.2 新增后） |

### 4.2 修复

| 措施 | 说明 |
|---|---|
| 文档改为「**以脚本实际输出为准**」 | 不写死唯一值；保留历史实测值标注为「当时」 |
| 脚本**自报项数** | `TOTAL=<实际> PASS=<实际> FAIL=<实际>` |
| 脚本写 `evidence/conformance/last-run.json` | 机器可读：`total`/`pass`/`fail`/`checks[]` |
| 新增 Z1/Z2 检查 | 文档必须含「以脚本实际输出为准」 |

### 4.3 本轮实测

```text
TOTAL=56 PASS=56 FAIL=0
```

`last-run.json`：

```json
{ "total": 56, "pass": 56, "fail": 0,
  "summary": "TOTAL=56 PASS=56 FAIL=0" }
```

---

## 5. 一致性核验（56 项）

| 分组 | 来源 | 项数 |
|---|---|---|
| A–J | R3 原有 | 21 |
| K–R | R3.1 缺陷 | 12 |
| S–U | R3.1 交付物 | 6 |
| V | 六状态 | 2 |
| **W** | **A0 循环依赖** | **3** |
| **X** | **Reviewer 最小授权** | **3** |
| **Y** | **机制③统一** | **4** |
| **Z** | **项数不写死** | **2** |
| **AA** | **A0 入裁定表** | **3** |
| **合计** | | **56** |

---

## 6. 文件清单

| 文件 | 变更 |
|---|---|
| `RUNTIME-21_角色目录权限矩阵.md` | §3.3 重写（Reviewer 根无 ACE）+ §3.3.1/§3.3.2 + §9.4 撤权表述 |
| `RUNTIME-22_OS级隔离负向测试计划.md` | 新增 §14 T-RV-01~10 |
| `RUNTIME-23_权限变更与回滚审批材料.md` | 新增 §7.0（A0 + 四阶段 + 硬约束）；A1 前置改 A0 |
| `RUNTIME-30_Worker生命周期保护与崩溃回收设计.md` | §8 废止；新增 §11（三命题 + 同账户实测 + ③-b 分析 + T-JOB-05~14） |
| `RUNTIME-34_A1-A8唯一裁定表.md` | 新增 A0 行；「可立即批准」改为 A0 |
| `RUNTIME-35_风险清单B-1至B-13.md` | B-1/B-2/B-13 前置改 A0；B-13 补 T-JOB-11 |
| `RUNTIME-002-R3.1_最终报告.md` | 项数改为「以脚本为准」 |
| `RUNTIME-33_R3.1缺陷修复报告.md` | 同上 |
| `RUNTIME-32_R3独立审查报告.md` | 标注为「R3 当时」 |
| `RUNTIME-002-R3_最终收敛报告.md` | 同上 |
| `README.md` | 项数改为「以脚本为准」 |
| `impl/Test-R3Conformance.ps1` | 新增 W/X/Y/Z/AA + 自报项数 + `last-run.json` |
| `RUNTIME-36_R3.2缺陷修复与一致性收敛报告.md` | **新增**（本文件） |
| `RUNTIME-002-R3.2_最终报告.md` | **新增** |

---

## 7. 零系统变更自证

```text
F:\DSH\DSH-DATA = False     dsh*账户 = 0     DSH*组 = 0
F:\ / F:\DSH / Harness / D:\ / E:\ deny = 0/0/0/0/0
DSH-* 凭据 = 0              D:\DSH* = False
F:\ SDDL 未变                scratch 已清理
```

**本轮仅：只读调查、文档修订、脚本修订、同账户非破坏性测试（Job/OpenProcess 实测，子进程已 kill）。**

---

## 8. 未解决风险（不变）

| # | 风险 | 级别 | 状态 |
|---|---|---|---|
| B-1 | 跨账户启动 | 高 | NOT RUN（前置 **A0**） |
| B-2 | stdio 共存 | 高 | NOT RUN（前置 **A0**） |
| **B-3** | Main 崩溃回收 | 高 | **BLOCKED** |
| B-4 | ACL 未配置 | 高 | PENDING |
| B-5 | DATA_ROOT 未创建 | 高 | PENDING |
| **B-6** | 无网络隔离 | 高 | 未解决 |
| B-7 | `C:\Windows\Temp` | 中 | NOT RUN |
| B-8 | Main 被攻破可读凭据 | 高 | 未解决 |
| **B-9** | WMI 逃出 Job | 高 | **未解决** |
| B-10 | 看门狗被杀无兜底 | 中 | 设计缺口 |
| B-11 | 心跳伪造 | 中 | 设计已修 / 验证 NOT RUN |
| B-12 | 看门狗与 Main 同账户 | 中 | 未解决 |
| B-13 | 跨账户 Job 操作 | 中 | NOT RUN（前置 **A0** + T-JOB-11） |
