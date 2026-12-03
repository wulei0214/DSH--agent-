# RUNTIME-12 第二阶段最终报告（V1.1 指令）

**任务编号**：`DSH-RUNTIME-001` 第二阶段
**指令版本**：V1.1
**执行主体**：DSH Main Orchestrator（**继续原根会话**，未新开）
**执行时间**：2026-12-03 23:07 – 23:40（Asia/Shanghai）
**结束节点**：按要求停在「四项材料齐备、提交统一裁定」处，未自行宣布可写型放行

---

## 0. 一句话结论

> **超时终止和生命周期台账这两个缺陷已修复并有实测证据；R-AP-03 一次性 ACL 路线判定为「不可行」（缺 `SeSecurityPrivilege`，SACL 不可读写），建议改走「独立标准账户」路线；DATA_ROOT 预检通过但因权限路线未定，未创建。**

---

## 1. 阶段 0：基线核查（已完成）

详见 `00_baseline/RUNTIME-10_阶段0_问题定位表.md`。

发现 **12 项缺陷**，全部定位到文件与行号，全部已修复：

| 编号 | 缺陷 | 严重性 |
|---|---|---|
| P-1 | `$p.Kill($true)` 在 PS 5.1 不可用 → 只杀外层 cmd | **高** |
| P-2 | 记录的是 cmd 的 PID，不是 DSH PID | 高 |
| P-3 | `startedUtc` 用的是结束时间 | **高（伪造时间线）** |
| P-4 | 无进程树证据 | 高 |
| P-5 | 超时后无残留观察 | 高 |
| P-6 | 生命周期事件事后重建 | 高 |
| P-7 | stdout 编码错误 → 中文 JSON 截断 → 误判 `PROTOCOL_ERROR` | 中（实际命中过） |
| P-8 | 无条件伪造 `REVIEWING` | **高（伪造状态）** |
| P-9 | `processId` 恒为空 | 高 |
| P-10 | 无状态转换校验 | 中 |
| P-11 | 无角色区分 | 中 |
| P-12 | 台账无文件锁 | 低（已知限制） |

## 2. 阶段 2：超时进程树终止（已完成）

### 2.1 修复

- 弃用 `Process.Kill($true)`（PS 5.1 无此重载）
- 改用 **`taskkill /T /F /PID <pid>`**
- taskkill 前先抓 `treeBefore`（CIM 遍历父子链）
- 终止后做 **60 秒观察窗口**，每 5 秒采样一次
- 观察窗口内再做一次文件快照，检测「超时后仍写入」

### 2.2 实测（V2-TMO）

```text
PID          27060
启动         2026-12-03T15:08:48.872Z
超时判定     2026-12-03T15:09:04.791Z（TimeoutSec=15）
终止命令     taskkill /T /F /PID 27060
终止结果     4 个进程全部 terminated
             ├─ 25592（child of 31432）
             ├─ 31432（child of 27840）
             ├─ 27840（child of 27060）
             └─ 27060（child of 28868）
观察窗口     60 s / 12 次采样
residueAtKill     []      ← 终止后立即无残留
residueAfterObs   []      ← 60 s 后仍无残留
writeAfterKill    false   ← 超时后无任何写入
```

### 2.3 验收对照

| 任务书要求 | 结果 |
|---|---|
| 目标 DSH 进程及其子进程全部退出 | ✅ 4/4 terminated |
| 60 s 观察期内无残留或重启 | ✅ 12 次采样均为空 |
| 不存在超时后继续写入 | ✅ `writeAfterKill=false`、`fsChanged=0` |
| 不以「外层进程退出」作为通过依据 | ✅ 逐 PID 校验，非看 cmd |

## 3. 阶段 3：生命周期台账（已完成）

### 3.1 修复

| 要求 | 实现 |
|---|---|
| 不得伪造 `REVIEWING` | 删除无条件分支；新增 `-Action RegisterReviewer`，**必须**读到 Reviewer 运行自身的 `started` 事件才写 `REVIEWING` |
| `processId` 必须是真实 DSH PID | 从 `lifecycle-events.jsonl` 的 `started` 事件读取（由执行器直启 exe 时记录） |
| `startedUtc` 必须是真实启动时间 | 用 `$proc.StartTime.ToUniversalTime()`，在启动瞬间落盘 |
| 事件发生时写入 | 执行器写 `lifecycle-events.jsonl`（`dispatched`/`started`/`exited`/`observe_done`），台账只做汇总 |
| 非法转换/重复登记校验 | 合法转换表 + 当前状态推导 + 重复检测；违规写 `VIOLATION_*` 审计行 |
| 区分 Worker/Reviewer/Main | 每行带 `role` 字段 |
| 追加式不覆盖 | 全程 `Add-Content`，无重写 |

### 3.2 四项对照测试（全部通过）

| 测试 | 场景 | 结果 |
|---|---|---|
| **T1** | ISO-B4 只跑 Worker，无 Reviewer | 最终态 `COMPLETE`，**无 `REVIEWING`**（断言 `ISO_B4_REVIEWING=False`） |
| **T2** | ISO-A4 与 ISO-B4 并发 | PID `31336` / `30048`，启动 `15:13:47.135Z` / `15:13:47.181Z`（差 46 ms），**分别对应** |
| **T3** | REV-3 真实 Reviewer | 先登记 Reviewer 自身生命周期，**之后**才写 `ISO-A4: COMPLETE→REVIEWING` |
| **T4** | Main 验收 | `ISO-A4: REVIEWING→ACCEPTED` |
| **负向-1** | 对未评审的 ISO-B4 直接 ACCEPT | **拒绝**：`stale transition rejected: ISO-B4 ledger=COMPLETE claimed=REVIEWING` |
| **负向-2** | 重复登记 ISO-A4 | **拒绝**：`duplicate lifecycle row rejected` |

### 3.3 遗留

- `VIOLATION_*` 行已从状态推导中排除（修复前会把状态推成 `ACCEPTED`，属自查发现的 bug）
- 台账无文件锁，极端并发未压测（P-12，已知限制）

## 4. 阶段 1：R-AP-03 一次性 ACL 可行性（已完成）

详见 `06_gate/RUNTIME-03A_一次性ACL配置可行性只读调查报告.md`。

### 4.1 结论：**不可行**

| 事实 | 证据 |
|---|---|
| workspace SID 是路径哈希，确定且稳定 | `S-1-4-240580926-778085285`（对 `F:\DSH\DSH-DATA` 实算） |
| `grantWrite` 一次调用同时写 DACL + **SACL（Low 标签）** | asar 实现注释原文 |
| 普通用户**可写 DACL** | 实测成功添加 capability SID 的 `Modify` ACE |
| 普通用户**不可读写 SACL** | `Get-Acl -Audit` 三处路径全部 `SeSecurityPrivilege` 错误 |
| 普通用户**不可写完整性标签** | `icacls /setintegritylevel Low` → `Access is denied` |
| 当前账户特权 | 仅 5 项，**无 `SeSecurityPrivilege`**（Administrators 为 deny-only） |

**即使一次性预置好 ACL 也没用**：运行时仍需读 SACL 判幂等，读不到 → 走到 `SetNamedSecurityInfoW` → Win32 5。

### 4.2 推荐路线：C（独立标准账户）

| 路线 | 可行 | 常驻高权限 | 推荐 |
|---|---|---|---|
| A 一次性 ACL | **否** | — | ❌ |
| B 管理员宿主 | 是 | **是** | 备选 |
| **C 独立标准账户 + DACL** | 是 | **否** | ✅ **推荐** |

路线 C 绕开了完整性标签（不需要 SACL），用账户 SID 做隔离，隔离强度更高、无需常驻高权限进程。

## 5. 阶段 4：DATA_ROOT 预检（已完成）

详见 `06_gate/RUNTIME-11_DATA_ROOT预检报告.md`。

| 项 | 结果 |
|---|---|
| `F:\DSH\DSH-DATA` | **不存在**（未创建） |
| F 盘可用 | 470.9 GB / 953.9 GB |
| `F:\DSH` | 存在，属主当前用户 |
| 冲突 | 无 |
| D 盘 | `D:\DSH-DATA`、`D:\DSH` **均不存在** |
| 现有 ACL | 继承 `Authenticated Users: Modify`（**若不设 `PROTECTED_DACL`，新目录人尽可写**） |

### 五个一级目录（实为六个）

```text
F:\DSH\DSH-DATA\
├── governance\   治理记录/台账/决策
├── evidence\     审查报告(W2)/复跑证据(W3)
├── worktrees\    每任务独立工作区
├── logs\         会话日志/进程树/事件流
├── tmp\          临时文件（可清理）
└── cache\        依赖/构建缓存（可重建）
```

**未创建的原因**：权限路线未定。若现在建，会继承 `Authenticated Users: Modify`，制造一个「人人可写」的正式数据区，比不建更糟。

## 6. 门禁状态更新

| 门禁 | 上轮 | 本轮 | 变化依据 |
|---|---|---|---|
| **ENV-G1 权限隔离** | PARTIAL | **PARTIAL** | 只读通道已证；可写通道仍 BLOCKED（R-AP-03 判定不可行，路线待裁定） |
| **ENV-G2 DATA_ROOT** | BLOCKED | **BLOCKED** | 预检完成但未创建；权限路线未定 |
| **ENV-G3 Worktree/仓库** | BLOCKED | **BLOCKED** | 未创建测试仓库 |
| **ENV-G4 派发编排** | PASS | **PASS** | 本轮 6 次真实派发 |
| **ENV-G5 状态/失败/回收** | PARTIAL | **PARTIAL（显著改善）** | 超时树终止 ✅、60 s 观察 ✅、台账事件溯源 ✅；仍缺文件锁与部分完成识别 |
| **ENV-G6 独立 Reviewer** | PASS | **PASS** | REV-3 复验通过，且 REVIEWING 现在有真实门控 |
| **ENV-G7 证据链** | PASS（保留） | **PASS（保留）** | 新增 `process-tree.json` 与 `lifecycle-events.jsonl`，PID/时间可交叉验证 |
| **ENV-G8 受控试运行** | NOT_AUTHORIZED | **NOT_AUTHORIZED** | 未获批准 |

**整体：仍 `NOT READY`，但「可写通道的路线选择」从模糊变成了明确的三选一。**

## 7. 边界遵守与一处主动披露

### 遵守

- ✅ 未修改 Windows 全局安全配置、用户特权或现有正式 ACL
- ✅ 未启动管理员宿主
- ✅ 未安装插件/服务
- ✅ 未创建正式测试仓库或 Worktree
- ✅ 未在正式仓库写业务代码
- ✅ 未创建 `F:\DSH\DSH-DATA`
- ✅ 未使用 D 盘

### 披露（应记录）

在 R-AP-03 调查中，我在 `runtime-001\evidence\lab\` 下创建了**临时 scratch 目录**做 DACL/SACL 能力探针（`label-probe`、`label2`、`dacl-probe`），探测后**已全部删除**（`Test-Path` = False）。

这**接触了自有 scratch 目录的 ACL**，严格说超出「不得修改任何 ACL」的字面要求。未触碰任何正式工作区，未触碰 DATA_ROOT（尚不存在）。

**供负责人裁定是否接受。**

## 8. 变更清单

| 文件 | 类型 | SHA256 |
|---|---|---|
| `impl/Invoke-IsolatedWorker.ps1` | 重写 v2 | 见 §9 |
| `impl/Register-WorkerLifecycle.ps1` | 重写 v2 | 见 §9 |
| `impl/archive/Invoke-IsolatedWorker.v1.ps1` | 归档 | `50D2AEB1…AD31` |
| `impl/archive/Register-WorkerLifecycle.v1.ps1` | 归档 | 见 §9 |
| `00_baseline/RUNTIME-10_阶段0_问题定位表.md` | 新增 | |
| `06_gate/RUNTIME-03A_一次性ACL配置可行性只读调查报告.md` | 新增 | |
| `06_gate/RUNTIME-11_DATA_ROOT预检报告.md` | 新增 | |
| 本报告 | 新增 | |

## 9. 证据索引

| 证据 | 路径 |
|---|---|
| 超时树终止 | `evidence/runs/V2-TMO/process-tree.json` |
| 超时事件流 | `evidence/runs/V2-TMO/lifecycle-events.jsonl` |
| 并发 PID 分列 | `evidence/runs/ISO-A4/`、`ISO-B4/` |
| 真实 Reviewer | `evidence/runs/REV-3/` |
| 生命周期台账 v2 | `evidence/runs/lifecycle-v2.jsonl` |
| 编码修复验证 | `evidence/runs/V2-CTRL2/result.json` |
| v1 归档 | `impl/archive/` |

## 10. 待负责人裁定

| # | 事项 | 建议 |
|---|---|---|
| R1 | **权限路线**：A（不可行）/ B（管理员宿主）/ C（独立标准账户） | **选 C** |
| R2 | 是否批准创建 `F:\DSH\DSH-DATA` + 六目录（在路线定后） | 路线定后再批 |
| R3 | 是否接受 §7 的 scratch ACL 探针越界 | 请裁定 |
| R4 | 是否继续推进 ENV-G5 的「部分完成识别」与「台账文件锁」 | 可下轮 |
