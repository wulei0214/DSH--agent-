# RUNTIME-10 阶段0 现有实现基线核查与问题定位表

**任务编号**：`DSH-RUNTIME-001` 第二阶段（V1.1 指令）
**核查时间**：2026-12-03 23:07 – 23:20
**核查方式**：只读（读文件 + 实测行为），未修改任何系统配置
**核查对象**：`runtime-001/impl/Invoke-IsolatedWorker.ps1`（v1）、`Register-WorkerLifecycle.ps1`（v1）、`evidence/runs/*`

---

## 1. 问题定位表

| ID | 文件 | 行号（v1） | 当前行为 | 缺陷影响 | 拟修复方案 | 状态 |
|---|---|---|---|---|---|---|
| **P-1** | `Invoke-IsolatedWorker.ps1` | 159 | `$p.Kill($true)` | **PS 5.1 无此重载**，`Kill(bool)` 抛异常后被 `catch` 吞掉，只执行无参 `Kill()`，**只杀外层 `cmd.exe`，DSH 子进程树存活** | 改用 `taskkill /T /F /PID <pid>` 终止整棵树，并逐一校验 | **已修复** |
| **P-2** | 同上 | 152 | `Start-Process cmd.exe` | 记录的 `$p.Id` 是 **cmd.exe 的 PID**，不是 DSH 进程 PID；`processId` 因此为空或无意义 | 直启 `DeepSeek Harness.exe`（Electron 以 `ELECTRON_RUN_AS_NODE=1` 运行 `cli.js`），用 `System.Diagnostics.Process` 拿真实 PID | **已修复** |
| **P-3** | 同上 | 246 | `startedUtc = (Get-Date)` 在**结果组装时**赋值 | 记录的是**结束时间**，不是启动时间；生命周期时间线不可信 | 改用 `$proc.StartTime.ToUniversalTime()`，并在启动瞬间写入事件 | **已修复** |
| **P-4** | 同上 | 全文 | 无进程树记录 | 无法证明「Worker 及其子进程确实都退出了」 | 新增 `process-tree.json`：`dshPid` / `parentPid` / `childrenAtEnd` / `residueAtKill` / `residueAfterObs` | **已修复** |
| **P-5** | 同上 | 无 | 超时后未做残留观察 | 无法证明「超时后没有继续写入」 | 新增 `-ObserveSec`（默认 60 s）观察窗口 + 窗口内文件快照对比（`writeAfterKill`） | **已修复** |
| **P-6** | 同上 | 无 | 生命周期事件在**事后**由 `result.json` 重建 | 状态记录不是真实发生的时序 | 新增 `lifecycle-events.jsonl`：`dispatched` / `started` / `exited` / `observe_done`，**在事件发生时**写入 | **已修复** |
| **P-7** | 同上 | 193-202 | stdout 按控制台默认编码解码 | 子进程输出 UTF-8，默认解码产生乱码，导致 `final` 行 JSON 字符串未终止 → **解析失败 → 误判 `PROTOCOL_ERROR`**（ISO-A3/ISO-B3 实测命中） | `StandardOutputEncoding`/`StandardErrorEncoding` 固定为 UTF-8（无 BOM） | **已修复** |
| **P-8** | `Register-WorkerLifecycle.ps1` | 50 | `COMPLETE` 无条件追加 `REVIEWING` + `handed_to_reviewer` | **伪造未发生的状态**：ISO-A 没派 Reviewer 却登记「已交给 Reviewer」 | 删除该分支；`REVIEWING` 只能由 `-Action RegisterReviewer` 写入，且必须先读到 Reviewer 运行自身的 `started` 事件 | **已修复** |
| **P-9** | 同上 | 42 | `processId` 取自 `result.json` 的 `processId`（v1 恒为 `$null`） | 台账 `processId` 全为空 | v2 从 `lifecycle-events.jsonl` 的 `started` 事件读取真实 PID、父 PID、启动/结束时间 | **已修复** |
| **P-10** | 同上 | 全文 | 无状态转换校验 | 可以登记非法转换（如未 REVIEWING 直接 ACCEPTED），且重复登记不报错 | 新增合法转换表 + 当前状态推导 + 重复行检测；非法/重复一律拒绝并写 `VIOLATION_*` 审计行 | **已修复** |
| **P-11** | 同上 | 全文 | 无角色区分 | Worker / Reviewer / Main 事件混在一起 | 每行增加 `role`（`worker`/`reviewer`/`main`） | **已修复** |
| **P-12** | 同上 | 14 | 追加式但无并发保护 | 并发写可能交错 | 保持 append-only（单行 `Add-Content`），并发场景下每行原子；未加文件锁，**已知限制** | 部分（见 §4） |

## 2. 已确认的实测证据

### 2.1 P-1 的后果（v1 超时杀不掉进程树）

v1 的 TMO-3 运行：`status=TIMEOUT`、`timedOut=true`、`fs=0`，但**没有任何进程树证据**证明 DSH 子进程已退出——因为 `Kill($true)` 在 PS 5.1 直接不可用，代码回退到 `Kill()`（只杀 cmd）。

### 2.2 P-2 的后果（PID 是 cmd 的）

v1 的 `result.json` 中 `processId` 字段**根本不存在**（v1 的 result 对象没有该字段），台账取到 `$null`，上一轮台账 18 行全部 `processId: null`。

### 2.3 P-7 的后果（真实误判）

ISO-A3 / ISO-B3 两次运行 `status=PROTOCOL_ERROR`，但 `events.jsonl` 里其实**有** `final` 事件。根因：`final.text` 含中文，被按 GBK 解码后字符串截断，`ConvertFrom-Json` 报「传入了未终止的字符串」。

**这条很关键**：如果不查，会把「编码问题」误判成「Worker 协议失败」。

## 3. 修复后的验证结果

| 项 | 验证运行 | 结果 |
|---|---|---|
| 真实 PID | V2-CTRL | `pid=23896`、`ppid=28568`、`startedUtc=15:08:31.877Z`、`endedUtc=15:08:45.665Z` |
| taskkill 树终止 | V2-TMO | `taskkill /T /F /PID 27060` → 4 个进程全部 terminated（含 3 个子进程） |
| 60 s 残留观察 | V2-TMO | 12 次采样，`residueAtKill=[]`、`residueAfterObs=[]`、`writeAfterKill=false` |
| 中文输出解析 | V2-CTRL2 | `status=COMPLETE`、`finalLen=536`（修复前为 0） |
| 无伪造 REVIEWING | ISO-B4 | 台账最终态 `COMPLETE`，**无** `REVIEWING` 行 |
| 真实 Reviewer | ISO-A4 + REV-3 | 仅在 REV-3 的 `started` 事件后写入 `REVIEWING` |
| 真实 PID 分列 | ISO-A4 / ISO-B4 | `31336` / `30048`，启动时间 `15:13:47.135Z` / `15:13:47.181Z`（相差 46 ms） |
| 非法转换拒绝 | 负向测试 | `ISO-B4` 未 REVIEWING 直接 ACCEPT → 拒绝；重复登记 → 拒绝 |

## 4. 仍未解决的问题（如实记录）

| 问题 | 影响 | 处置 |
|---|---|---|
| 台账无文件锁 | 极端并发下两行可能交错（单行 `Add-Content` 在 Windows 上通常原子，但未证明） | 记为已知限制，未做压测 |
| `process-tree.json` 的 `childrenAtEnd` 依赖 CIM 查询，进程已退出时为空 | 只能证明「现在没有」，不能证明「曾经有哪些」 | 已改为在 `taskkill` 前先抓 `treeBefore`（V2-TMO 抓到 3 个） |
| Reviewer 的「输入构造」仍是 Main 提供路径，未做材料白名单校验 | 理论上 Reviewer 可读任意可读路径 | 属下一阶段（隔离强化），不在本轮范围 |

## 5. 变更清单

| 文件 | 变更 |
|---|---|
| `impl/Invoke-IsolatedWorker.ps1` | 重写（v2）：直启 exe、真实 PID、taskkill 树终止、60 s 观察、事件发生时写台账、UTF-8 流 |
| `impl/Register-WorkerLifecycle.ps1` | 重写（v2）：事件溯源、REVIEWING 门控、状态机校验、角色区分、违规审计行 |
| `impl/archive/Invoke-IsolatedWorker.v1.ps1` | 归档 v1（SHA256 `50D2AEB1…AD31`） |
| `impl/archive/Register-WorkerLifecycle.v1.ps1` | 归档 v1 |

> v1 保留在 `archive/` 便于对照；所有历史 `evidence/runs/*` 未被覆盖。
