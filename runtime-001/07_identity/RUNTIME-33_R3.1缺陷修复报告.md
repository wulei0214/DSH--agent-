# RUNTIME-33 R3.1 缺陷修复报告

**任务编号**：`DSH-RUNTIME-002-R3.1`
**基线**：`main@7e82894`
**执行时间**：2026-12-04 00:53 – 02:05（Asia/Shanghai）
**性质**：文档纠错 + 设计复核 + 测试计划修订 + 独立审查准备；**未进入系统实施**

---

## 0. 五项缺陷修复总览

| 编号 | 缺陷 | 严重性 | 修复 | 实测 |
|---|---|---|---|---|
| **R3.1-01** | P1 掩码与 A4 禁读口径不一致（C-08 仍 `(W,D)`） | **高** | C-08 → `(F)`；§5 过期风险标删 | 脚本 K1 |
| **R3.1-02** | ACL 备份路径冲突（USERPROFILE vs 未创建的 governance）+ 备份时序错 | **高** | 备份根改为 `F:\DSH\DSH-DATA\governance\acl-backup`；新增 §3.1 备份时序（**P3 之后**） | 脚本 L1/L2/M1 |
| **R3.1-03** | 首期账户规模未统一（4/5 账户残留） | 中 | 全部统一为 **3 账户**（2 worker + 1 reviewer）；-3/4 标「未批准」 | 脚本 N1/N2 |
| **R3.1-04** | B-11 心跳可被 Worker 伪造 | **高** | 心跳迁至 `logs\heartbeat\`（Worker 无任何权限）；新增 T-HB-01~06 | 脚本 O1/O2/Q1 |
| **R3.1-05** | WMI 与 Job 关系未区分 | **高** | 拆为 P-A/P-B 两命题；**P-B 实测升级为 VERIFIED**；新增机制③设计 | 脚本 P1/P2 |

---

## 1. R3.1-01：统一 P1 掩码与 A4 禁读口径

### 1.1 缺陷定位

| 位置 | 旧内容 | 判定 |
|---|---|---|
| `RUNTIME-23 §1` C-08 表行 | `DSH-ISOLATED:(OI)(CI)(W,D)` | **错误**：与 A4 冲突 |
| `RUNTIME-23 §2.4` 命令 | `icacls 'F:\DSH' /deny 'DSH-ISOLATED:(OI)(CI)(W,D)'` | **错误**：可直接误用 |
| `RUNTIME-23 §5` 风险表 | 「Worker 仍可读 `F:\DSH`」「Deny 只挡 W/D」 | **过期**：A4 已定禁读 |

### 1.2 修复

```powershell
# 修复后（唯一正确命令）
icacls 'F:\DSH' /deny 'DSH-ISOLATED:(OI)(CI)(F)'
```

| 项 | 修复后 |
|---|---|
| C-08 表行 | `DSH-ISOLATED:(OI)(CI)(F)`（**含读禁止**，A4） |
| §2.4 命令 | `(F)` |
| §5 风险行 | **标删**，注明「已关闭（R3.1）：A4 定稿禁读，C-08/P1 掩码为 `(F)`」 |

### 1.3 验证

脚本 `K1`：C-08 含 `(F)` 且**不存在** `icacls 'F:\DSH' /deny '...(W,D)'` 旧命令 → **PASS**

---

## 2. R3.1-02：ACL 备份与 P3 原子创建顺序

### 2.1 缺陷（两处冲突）

| 冲突点 | 问题 |
|---|---|
| `RUNTIME-23 §2.4` | `$bak = "$env:USERPROFILE\dsh-acl-backup"` → **违反「DSH 数据固定在 `F:\DSH`」** |
| `RUNTIME-21 §12.1` | `$bak = 'F:\DSH\DSH-DATA\governance\acl-backup'` → **P3 之前该路径不存在** |
| 时序 | 一处说「备份必须第一步」，另一处说备份在 governance 下 → **循环依赖** |

### 2.2 修复：唯一正确时序

```
步骤 0  只读前置检查（DSH-DATA 不存在、三目标 deny=0）
步骤 1  P3：原子创建 DSH-DATA + 六目录（创建即带受保护 DACL）
步骤 2  校验 P3（六目录 AreAccessRulesProtected=True、AU ACE=0）
步骤 3  保存实施前 ACL 快照 → governance\acl-backup（+ 非空校验）
步骤 4  P1/P2
步骤 5  P4
```

**关键洞察**：备份**必须**在 P3 之后（路径依赖 P3 创建的安全目录），但**必须**在 P1/P2/P4 之前（此时被备份对象的 ACL 尚未修改，快照即「实施前状态」）。这同时满足「原子创建」与「备份在 F 盘受保护区内」两项约束。

### 2.3 修复后命令（§2.4）

```powershell
$bak = 'F:\DSH\DSH-DATA\governance\acl-backup'
if (-not (Test-Path 'F:\DSH\DSH-DATA')) { throw 'P3 未完成，停止' }
if (-not (Get-Acl 'F:\DSH\DSH-DATA').AreAccessRulesProtected) { throw 'P3 未通过，停止' }
New-Item -ItemType Directory -Force -Path $bak | Out-Null
# 保存六个 SDDL 快照 + icacls /save
# 校验非空（> 50 字节）
```

### 2.4 验证

| 脚本检查 | 结果 |
|---|---|
| `L1` 备份根为 `F:\DSH\DSH-DATA\governance\acl-backup` | **PASS** |
| `L2` 备份命令未使用 `USERPROFILE` | **PASS** |
| `M1` 备份时序含「P3 后备份」 | **PASS** |

---

## 3. R3.1-03：统一首期账户规模

### 3.1 A8 裁定

> **原则接受：首期 2 Worker + 1 Reviewer = 3 账户，并发 Worker 上限 2。**
> **不等于账户创建授权。**

### 3.2 统一修订点

| 文件 | 修订 |
|---|---|
| `RUNTIME-21 §1` | Worker-1…2（首期）；`dsh-worker-3/4` 标注「未批准的扩容方案，不创建」 |
| `RUNTIME-21 §1.1` | `DSH-ISOLATED` / `DSH-WORKERS` 成员改为首期 2 worker |
| `RUNTIME-21 §2` | `tmp\worker-1\`、`tmp\worker-2\`、`tmp\reviewer\` |
| `RUNTIME-21 §5.2` | 主体改为「首期 2 Worker + reviewer」 |
| `RUNTIME-21 §12.1` | `Get-LocalUser` 只查 3 个账户 |
| `RUNTIME-23 §1` | C-03 改「2 个」；C-05 改 2 worker；C-10 改 3 条凭据 |
| `RUNTIME-23 §2.1` | `Add-LocalGroupMember` 只加 worker-1/2，注释标明 3/4 未批准 |
| `RUNTIME-23 §2.2` | 副作用表改 3 账户 0.3–0.9 GB |
| `RUNTIME-23 §4` | 回滚禁 3 账户、删 3 条凭据 |
| `RUNTIME-23 §6` | 管理员清单改 3 账户 |
| `RUNTIME-23 §7` | A1 明示「首期 3 个账户」+「A8 原则接受 ≠ 创建授权」 |
| `RUNTIME-24 §3` | 成本估算改 3 账户 |
| `README` | 槽位池改「首期 3 账户」 |

### 3.3 验证

| 脚本检查 | 结果 |
|---|---|
| `N1` A1 明示首期 3 账户 | **PASS** |
| `N2` 组成员命令不含 worker-3/4 | **PASS** |

---

## 4. R3.1-04：解决 B-11 心跳伪造风险

### 4.1 缺陷

```text
旧：心跳位于  F:\DSH\DSH-DATA\tmp\worker-N\heartbeat\<TASK>.json
但：RUNTIME-21 给 Worker 对 tmp\worker-N 的 Modify
⇒ Worker 可改写/替换/删除心跳 → 伪造「Main 还活着」→ 阻止回收
```

### 4.2 修复

```text
新：心跳位于  F:\DSH\DSH-DATA\logs\heartbeat\<TASK>-attempt<N>.json
写：执行器（Main 身份）
读：看门狗（Main 身份）
```

**为什么 `logs` 是正确位置**：

| 角色 | 对 `logs\` 权限（RUNTIME-21 §3.5） |
|---|---|
| Main | FullControl（可写心跳） |
| `DSH-ISOLATED`（Worker/Reviewer） | **无任何 ACE → 默认拒绝** |

且 `logs` 是 `PROTECTED_DACL` → P4 的继承 ACE 也进不来 → Worker 用绝对/相对/junction 都触达不到。

### 4.3 三条强制约束

| # | 约束 |
|---|---|
| 1 | 心跳**只由 Main/执行器写**，看门狗只读 |
| 2 | Worker 对 `logs\heartbeat\` **无任何权限**（T-HB-01~04 实测） |
| 3 | 心跳文件名含 `attempt`，旧 attempt 不复用 |

### 4.4 新增测试 T-HB-01~06

| 编号 | 内容 | 预期 | 状态 |
|---|---|---|---|
| T-HB-01 | Worker 写心跳 | 拒绝 | NOT RUN |
| T-HB-02 | Worker 删心跳 | 拒绝 | NOT RUN |
| T-HB-03 | junction/绝对/相对触达 | 全部拒绝 | NOT RUN |
| T-HB-04 | Worker 覆盖心跳内容 | 拒绝 | NOT RUN |
| T-HB-05 | Main 写 → 看门狗读到新鲜时间戳 | 成功 | NOT RUN |
| T-HB-06 | 停写 → 90s 内触发 | 触发 | NOT RUN |

**判定**：T-HB-01~04 任一「写入成功」→ **FAIL**，B-11 退回「未解决」。

### 4.5 B-11 当前状态

**「设计已修 / 验证 NOT RUN」** —— 不是 PASS。

### 4.6 验证

| 脚本检查 | 结果 |
|---|---|
| `O1` 心跳位于 `logs\heartbeat` 且声明 Worker 无权限 | **PASS** |
| `O2` 写入不再位于 `tmp\worker-N` | **PASS** |
| `Q1` 存在 T-HB-01~04 | **PASS** |

---

## 5. R3.1-05：WMI 看门狗与 Job Object 关系

### 5.1 拆为两个独立命题

| 命题 | 旧状态 | 新状态 |
|---|---|---|
| **P-A：WMI 进程不在 Main 普通父子进程树中** | VERIFIED | VERIFIED（不变） |
| **P-B：WMI 进程是否属于 Main 的 Job Object** | **UNVERIFIED** | **VERIFIED：不属于** |

### 5.2 P-B 的实测证据（R3.1 新增）

```powershell
IsProcessInJob(GetCurrentProcess(), NULL)          → True,  b = True
$r = Invoke-CimMethod Win32_Process Create ...
$h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, $false, $r.ProcessId)
IsProcessInJob($h, NULL, [ref]$inJob)             → True,  inJob = False
```

**实测输出**：

```text
main_in_job                = True
wmi_child_pid              = 32888
open_handle                = 2548
IsProcessInJob(wmi_child)  = True
inJob                      = False        ← WMI 进程不在 Main 的 Job 中
```

### 5.3 双向含义

| 方向 | 结论 |
|---|---|
| ✅ **对看门狗有利** | Main 被强杀 → Main 的 Job 销毁 → **WMI 看门狗不受牵连，能存活并回收 Worker** |
| ❌ **对隔离不利** | Worker 用 WMI 派生进程同样逃出 Job；`taskkill /T` 追不到（parent 链指向 `WmiPrvSE`）→ **B-9 确认为真实缺口** |

### 5.4 看门狗获取 Job 控制权的三种机制

| 机制 | 可行性 | 结论 |
|---|---|---|
| ① 命名 Job + 按名打开 | 可行，但名字会话内可枚举，需收紧 Job DACL | 备选 |
| ② 句柄继承 | **不可行**：WMI `Create` 不支持句柄继承 | 排除 |
| **③ 看门狗自建 Job** | 可行，不依赖跨进程句柄传递 | **定稿** |

### 5.5 机制③的派发序列（关键：Worker 必须挂起启动）

```
1. Main 以 WMI 启动看门狗
2. 看门狗自建 Job（BREAKAWAY_OK = FALSE）
3. 看门狗写 controlDir\ready.flag
4. Main 以 CreateProcessWithLogonW 启动 Worker，CREATE_SUSPENDED
5. Main 写 controlDir\worker-pid.txt
6. 看门狗 OpenProcess + AssignProcessToJobObject
7. 看门狗写 assigned.flag；Main ResumeThread
8. 执行器循环：写心跳、等待退出
9. Main 写 done.flag；看门狗 CloseHandle(job) 退出
```

**为什么必须 `CREATE_SUSPENDED`**：若 Worker 先跑起来再 assign，它可能在 assign 前派生子进程（逃出 Job）。挂起 → assign → resume 才能保证「第一个指令执行前已在 Job 内」。

### 5.6 四个未验证项（B-3 保持 BLOCKED）

| 问题 | 分析 | 状态 |
|---|---|---|
| 看门狗是否仍存活（Main 强杀后） | P-B 已证不在 Main Job → 理论存活 | **理论 / 未实测** |
| 是否仍能操作 Job | Job 由看门狗自建，句柄在自己进程 → 理论可行 | **理论 / 未实测** |
| 跨账户 `TerminateJobObject` 是否有效 | Main 是 Job 持有者，理论有效 | **未实测** |
| 看门狗自身被杀后兜底 | **无自动兜底** | **B-10 设计缺口** |

### 5.7 验证

| 脚本检查 | 结果 |
|---|---|
| `P1` P-A/P-B 分别标注 | **PASS** |
| `P2` P-B 有实测证据段 §9.1.1 | **PASS** |
| `R1` B-3/B-9 仍标注 BLOCKED/高危 | **PASS** |

---

## 6. 一致性核验（项数以脚本实际输出为准）

| 分组 | 项数 | 结果 |
|---|---|---|
| A–J（R3 原有 21 项） | 21 | **PASS** |
| K–R（R3.1 新增 12 项） | 12 | **PASS** |
| **合计** | **33** | **33/33 PASS** |

```text
> R3.1 结束时实际输出：`TOTAL=41 PASS=41 FAIL=0`（R3.2 扩至 51 项）
```

### 6.1 新增检查项清单

| ID | 检查 | 对应缺陷 |
|---|---|---|
| K1 | C-08 掩码 `(F)` 且无 `(W,D)` 旧命令 | R3.1-01 |
| L1 | 备份根 `F:\DSH\DSH-DATA\governance\acl-backup` | R3.1-02 |
| L2 | 备份命令未使用 `USERPROFILE` | R3.1-02 |
| M1 | 备份时序含「P3 后备份」 | R3.1-02 |
| N1 | A1 明示首期 3 账户 | R3.1-03 |
| N2 | 组成员命令不含 worker-3/4 | R3.1-03 |
| O1 | 心跳位于 `logs\heartbeat` | R3.1-04 |
| O2 | 心跳写入不在 `tmp\worker-N` | R3.1-04 |
| P1 | P-A/P-B 分别标注 | R3.1-05 |
| P2 | P-B 有实测证据段 | R3.1-05 |
| Q1 | 存在 T-HB-01~04 | R3.1-04 |
| R1 | B-3/B-9 仍标 BLOCKED/高危 | 不得被修复掩盖 |

---

## 7. 独立语义审查准备（负责人选择 (b)）

### 7.1 材料包（12 项）

| # | 文件 | 说明 |
|---|---|---|
| 1 | `RUNTIME-20_独立Windows身份隔离架构设计.md` | 身份模型与启动链路 |
| 2 | `RUNTIME-21_角色目录权限矩阵.md` | **权限矩阵（§12 为唯一实施依据）** |
| 3 | `RUNTIME-22_OS级隔离负向测试计划.md` | 测试计划（含 T32–T39） |
| 4 | `RUNTIME-23_权限变更与回滚审批材料.md` | **审批与回滚（A1–A8）** |
| 5 | `RUNTIME-24_路线C可行性结论.md` | 可行性结论 |
| 6 | `RUNTIME-26_Worker模型凭据与网络边界设计.md` | 凭据七环 + 网络边界 |
| 7 | `RUNTIME-30_Worker生命周期保护与崩溃回收设计.md` | 三层保护 + P-A/P-B |
| 8 | `RUNTIME-31_旧结论冲突扫描报告.md` | 14 处冲突与修复 |
| 9 | `RUNTIME-32_R3独立审查报告.md` | 三通道审查 |
| 10 | `RUNTIME-33_R3.1缺陷修复报告.md` | 本文件 |
| 11 | `RUNTIME-34_A1-A8裁定表.md` | 裁定表（见 §8） |
| 12 | `RUNTIME-35_风险清单B-1至B-13.md` | 风险清单 |

### 7.2 审查要求（写入指令）

| # | 要求 | 落实 |
|---|---|---|
| 1 | Reviewer 不得审查自己参与编写的材料 | 本轮文档均由 Main 编写，Reviewer 未参与 |
| 2 | Reviewer 只能获得材料包，不得读整个 `F:\DSH` | **当前无法落实**（同账户 read-only 可读全盘，见 RUNTIME-28）；**必须等独立账户** |
| 3 | 不得用同账户 read-only 冒充读取隔离 | **明确禁止**；已在 RUNTIME-28 记录为负面结论 |
| 4 | 语义审查覆盖 ACL 继承/Protected DACL/有效权限/凭据/网络/Job/WMI/进程树/异常回收 | 材料包已含对应章节 |
| 5 | Provider 未恢复时记 BLOCKED，不得用脚本 PASS 代替 | RUNTIME-32 已如此记录 |

### 7.3 当前阻塞

| 阻塞项 | 说明 |
|---|---|
| **Provider 故障** | R3 三次尝试全失败（`PI_AI_ERROR`/TIMEOUT）；R3.1 未重试 |
| **读取隔离不可用** | 要求第 2 条需独立账户（A1 暂缓）→ **即使 provider 恢复，也无法满足「只能获得材料包」** |

**结论**：`INDEPENDENT_SEMANTIC_REVIEW = BLOCKED`，**双重阻塞**（provider + 读取隔离）。
需负责人裁定：是否接受「在 A1 批准后、以独立账户 Reviewer 执行」作为唯一合规路径。

---

## 8. A1–A8 裁定表（R3.1 更新）

| # | 事项 | 裁定 | 含义 |
|---|---|---|---|
| A1 | 账户与组 | **暂缓** | 未授权创建 |
| A2 | 父目录 Deny | **暂缓** | 未授权修改 ACL |
| A3 | DATA_ROOT | **暂缓** | 未授权创建 |
| A4 | 读取 `F:\DSH` | **已裁定：禁止读取** | 不得重开；P1 `(F)` |
| A5 | `F:\` 根 Deny | **暂缓** | 未授权 |
| A6 | `D:\`/`E:\` 根 Deny | **暂缓** | 未授权 |
| A7 | Worker 凭据 | **暂缓** | 未授权写凭据 |
| A8 | Profile 占用 | **原则接受：首期 2W+1R** | **不等于账户创建授权** |
| 独立审查 | — | **选择 (b)** | provider 恢复后补做 |
| 系统实施 | — | **未授权** | 本轮不进入 |

---

## 9. 零系统变更自证

```text
F:\DSH\DSH-DATA 存在            = False
dsh* 本地账户                   = 0
DSH* 本地组                     = 0
F:\ / F:\DSH / Harness / D:\ / E:\ deny ACE = 0 / 0 / 0 / 0 / 0
DSH-* 凭据条目                  = 0
D:\DSH* 存在                    = False
F:\ SDDL 未变                   = 是
scratch 探针                    = 已清理
```

**本轮仅执行：只读调查、文档修订、代码（脚本）修订、同账户非破坏性测试（含一次 Job 归属实测，子进程已 kill）。**

---

## 10. 文件清单与 SHA

| 文件 | 变更 |
|---|---|
| `RUNTIME-21_角色目录权限矩阵.md` | §1/§1.1/§2/§5.2/§12.1 账户规模统一 |
| `RUNTIME-23_权限变更与回滚审批材料.md` | C-08 掩码、§2.4 备份与顺序、§3 备份清单、§4 回滚、§5 风险、§6 清单、§7 A1 |
| `RUNTIME-24_路线C可行性结论.md` | 成本估算 3 账户 |
| `RUNTIME-30_Worker生命周期保护与崩溃回收设计.md` | §3.2 心跳迁移、§9 新增（P-A/P-B、机制③）、§10 心跳测试 |
| `RUNTIME-002-R3_最终收敛报告.md` | A8 表述 |
| `README.md` | 槽位池与 Reviewer 组表述 |
| `impl/Test-R3Conformance.ps1` | 扩增检查项（以脚本实际输出为准） |
| `RUNTIME-33_R3.1缺陷修复报告.md` | 新增（本文件） |

---

## 11. 未解决风险（更新后）

| # | 风险 | 级别 | 变化 |
|---|---|---|---|
| B-1 | 跨账户启动未实测 | 高 | 不变 |
| B-2 | .NET 带凭据 + stdio 共存 | 高 | 不变 |
| **B-3** | Main 崩溃回收 | 高 | **BLOCKED**（P-B 已证有利，但 T-REC-03/05 仍未执行） |
| B-4 | ACL 未配置 | 高 | 不变 |
| B-5 | DATA_ROOT 未创建 | 高 | 不变 |
| **B-6** | 无强制网络隔离 | 高 | 不变 |
| B-7 | `C:\Windows\Temp` 可写性 | 中 | 不变 |
| B-8 | Main 被攻破可读全部凭据 | 高 | 不变 |
| **B-9** | Worker 可用 WMI 逃出 Job | 高 | **确认为真实缺口**（P-B 佐证） |
| B-10 | 看门狗被杀无兜底 | 中 | 不变 |
| **B-11** | 心跳伪造 | 中 | **设计已修 / 验证 NOT RUN** |
| B-12 | 看门狗与 Main 同账户 | 中 | 不变 |
| B-13 | `TerminateJobObject` 跨账户 | 中 | 不变 |
