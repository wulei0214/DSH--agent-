# RUNTIME-49 WD-01…WD-08 原始测试证据报告

**权威运行时间戳（canonical run）**：`20261204T091114Z`
**运行环境**：Windows，PowerShell 5.1，当前用户 `DESKTOP-V42JQB9\wu'lei`（**非隔离账户**）
**执行命令**：

```powershell
cd F:\DSH\test_demo\draft\gh-sync\runtime-001\impl\watchdog
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& '.\r49-watchdog-test.ps1'"
```

**汇总文件**：`runtime-001/evidence/a0-r49/r49-watchdog-summary-20261204T091114Z.json`

```json
{ "total": 8, "passed": 8, "allPassed": true, "driverProblems": [] }
```

> **判读规则（重要）**：`passed=8/8` 的含义是「8 个用例都得到了各自的正确判定」，**不是**「8 个用例都证明了回收成功」。
> 其中 WD-01/02/03/04 的正确判定是 `PASS`；WD-05/06 的正确判定是 `NOT_VERIFIED`（注入导致回收不可证）；WD-07 是 `FAIL`（反例必须被拒）；WD-08 是 `LOST`（保证丧失）。
> **不得把 8/8 读作“8 项全 PASS”。**

---

## 1. 总览

| 用例 | 目标 | 期望判定 | 实际判定 | 复核器退出码 | 结论 |
|---|---|---|---|---|---|
| WD-01 | Main 正常退出，不误杀 Worker | PASS | **PASS** | 0 | 达成 |
| WD-02 | Main 被强杀，Watchdog 找回正确 Job 并回收 | PASS | **PASS** | 0 | 达成（**核心**） |
| WD-03 | 多级进程树全部回收 | PASS | **PASS** | 0 | 达成 |
| WD-04 | 心跳延迟不得误触发 kill | PASS | **PASS** | 0 | 达成 |
| WD-05 | 失去 Job 控制权时不得谎报成功 | NOT_VERIFIED | **NOT_VERIFIED** | 5 | 达成（行为项另判） |
| WD-06 | Job 已打开但列表不可读时降级 | NOT_VERIFIED | **NOT_VERIFIED** | 5 | 达成（行为项另判） |
| WD-07 | 残留 PID 必须被拒绝（负向测试） | FAIL | **FAIL** | 4 | 达成 |
| WD-08 | Watchdog 崩溃即失去回收保证 | LOST | **LOST** | 7 | 达成 |

双层复核（第一复核器 + 独立第二复核器）：**8/8 判定一致**，transcript 见 `runtime-001/evidence/a0-r49/r49-recheck-transcript.txt`。

---

## 2. WD-01 Main 正常退出

**测试目标**：Main 正常关闭路径下，Watchdog 不得使用 kill，且必须观测到 Job 成员自然清空。

**前置条件**：`Mode=normal`，Worker 为短命进程（`ping -n 3`），Main 运行 4 s 后进入 `SHUTDOWN_REQUESTED`。

**原始证据目录**：`20261204T091114Z-WD-01-normal-exit/`

| 文件 | 内容 |
|---|---|
| `run.state.json` | 状态机终态、Main/Worker PID、事件流 |
| `run.state.main-verdict.json` | Main 自述：心跳 13 次、`finalJobPidList` |
| `run.state.watchdog-verdict.json` | Watchdog 判定与 reclaim 块 |
| `verify-*.json` | 第一复核器结论 |

**关键字段实测值**：

```text
terminateJobOk         = False      ← 未使用 kill
jobPidsAfterCount      = 0
jobPidListOk           = True
jobEmptyObserved       = True       ← 观测到 Job 清空，而非凭假设
jobIdentity.proven     = True
fingerprint            = 54048（expected == observed）
mainPid                = 29356, heartbeats = 13
selfInJob              = False (basis = IsProcessInJob(self, opened job))
state.stage            = SHUTDOWN_REQUESTED, watchdogResult = PASS, stageFinal = CLOSED
```

**判定**：`PASS`。理由：`terminateJobOk=false` 与 `jobEmptyObserved=true` 同时成立，说明是“Worker 自己退出”而不是“被 kill 后列表变空”。

---

## 3. WD-02 Main 被强杀（核心用例）

**测试目标**：Main 被强制终止后，Watchdog 必须 (a) 找到**同一个** Job 对象，(b) 看到**非空**的成员列表，(c) 终止后逐个证明进程消失。

**前置条件**：`Mode=kill`，Worker 长命（`ping -n 600`），Main 心跳 ≥3 次后被杀。

**实际执行序列**（`kill-proof.json` + 事件流）：

```text
1. Main 创建具名 Job: Local\DSH-WD-<guid>，写入随机指纹 46987，回读校验通过
2. Main 启动 Watchdog（提前启动，确保 Main 死亡时已有第二句柄）
3. Main 挂起启动 Worker → AssignProcessToJobObject → ResumeThread
4. Main 心跳 3 次后，测试驱动 Stop-Process -Force 杀掉 Main
5. Watchdog: job_opened → identity_proven (指纹 46987 == 46987)
6. Watchdog: 等待租约到期 → main_lost (mainPid alive=False)
7. Watchdog: job_pids_before = [7208, 26808, 2544, 26532, 31676]  (5 个)
8. Watchdog: TerminateJobObject → ok=True, win32=203
9. Watchdog: Wait-WdJobEmpty 轮询 → jobPidsAfter = []
10. Watchdog: 逐 pid 等待消失（含 startUtc 比对）→ 5/5 gone=true
```

**关键字段实测值**：

```text
jobIdentity.opened            = True, openWin32 = 0
jobIdentity.fingerprintExpected = 46987
jobIdentity.fingerprintObserved = 46987
jobIdentity.proven            = True
reclaim.identityProven        = True
reclaim.jobPidListOk          = True
reclaim.jobPidsBeforeCount    = 5
reclaim.terminateJobOk        = True
reclaim.jobPidsAfterCount     = 0
reclaim.jobEmptyObserved      = True
reclaim.pidsStillAlive        = []
perPidGone                    = 5 条，全部 gone=True
mainPid                       = 30176, heartbeats = 3（死亡前已心跳）
```

**逐 PID 消失证据**（`perPidGone[]`，每条含捕获时的 `startUtc`，用于排除 PID 复用）：

```text
pid=7208   gone=True  lastReason="no process at pid"
pid=26808  gone=True  lastReason="no process at pid"
pid=2544   gone=True  lastReason="no process at pid"
pid=26532  gone=True  lastReason="no process at pid"
pid=31676  gone=True  lastReason="no process at pid"
```

**Main 侧独立佐证**（`mainJobMembership[]`）：Main 在死亡前记录到 `workerInJob=true`、`descendantCount=5`，与 Watchdog 看到的 5 个 pid 一致。

**判定**：`PASS`。

**与修复前的对比**：

| 项目 | 修复前 `20261204T065642Z` | 修复后 `20261204T091114Z` |
|---|---|---|
| `jobIdentity` | 不存在 | `proven=true`，指纹相等 |
| `jobPidsBeforeCount` | **0** | **5** |
| 事件序列 | 含 `job_created`，**无** `job_opened` | 含 `job_opened`、`identity_proven`，无 `job_created` |
| 判定 | FAIL | PASS |

---

## 4. WD-03 多级进程树回收

**测试目标**：不止一层子进程，多级 `cmd → start → cmd → ping` 树必须全部回收。

**方法特点**：测试驱动在**外部**独立采集进程树快照（不依赖 Watchdog 自述）：
- 杀 Main 前：`external-tree-before-kill.json`
- 回收后：`external-tree-after-reclaim.json`

**实测**：

```text
external_tree_before_kill = 4 个进程（kill 前外部观测）
heartbeats_before_kill    = 3
jobPidsBeforeCount        = 10        ← Job 内 10 个（含更深层后代）
perPidGone entries        = 10, 全部 gone=true
jobPidsAfterCount         = 0
jobEmptyObserved          = True
external_still_alive_after = 0        ← 外部独立复核，无一存活
```

**说明**：Job 内 10 个 pid 多于外部按命令行匹配到的 4 个，原因是外部匹配只按 `ping -n 600` 命令行模式筛选（`ping -n 3` 的过渡进程与部分 `cmd` 包装层命令行动态变化未被匹配）。这属于**外部观测口径较窄**，不影响结论：外部观测到的 4 个全部消失，且 Job 内 10 个全部 `gone=true`。

**判定**：`PASS`。

**本轮修复的一个测试缺陷（如实记录）**：此前 `Stop-ProbeTrees` 只匹配 `ping -n 60`，而 worker 已改为 `ping -n 600`，导致 WD-08 故意留下的孤儿存活到下一轮，污染 WD-03 的 `external_still_alive_after=2`。已改为正则 `ping\s+-n\s+\d+\s+127\.0\.0\.1` 并新增 `Clear-ProbeTreesVerified`（清理后**验证**为空）。修复后 `external_still_alive_after=0`。

---

## 5. WD-04 心跳延迟不得误触发 kill

**测试目标**：短于租约的调度抖动不得被判定为 Main 失效。

**方法**：`-InjectHeartbeatDelay` 在第 3 次心跳后插入 `LeaseSeconds*500ms` 的延迟。

**实测**：

```text
heartbeat_delay_injected = True      ← 驱动额外断言，确认延迟真的发生（否则用例为空转）
terminateJobOk           = False     ← 未误杀
jobEmptyObserved         = True
jobPidsAfterCount        = 0
result                   = PASS
mainPid = 26544, heartbeats = 22
```

**判定**：`PASS`。

**注**：该用例的“不应误杀”判据是 `terminateJobOk=false` 且全程无 `main_lost` 事件。已核对事件流中无 `main_lost`。

---

## 6. WD-05 失去 Job 控制权

**测试目标**：Watchdog 若认定自己失去对 Job 的控制，**不得**宣称成功回收。

**方法（本轮修正后）**：注入参数随 Main 一起启动（`-WatchdogExtraArgs '-InjectNoJobControl'`），因此注入版 Watchdog **真的打开了同一个 Job**（可证明对象身份），只是在决策上假定控制权已失。

> 修复前的做法是「Main 死后另起一个注入版 Watchdog」，该做法无效：Job 已随最后句柄销毁，注入版只能测到 `win32=2`，测的不是“失去控制”而是“没有对象”。

**实测**：

```text
jobIdentity.proven          = True, fingerprint = 35001
jobOwned                    = True
jobPidListOk                = True
jobPidsBefore (observed)    = NONEMPTY     ← 真的观测到了成员
terminateJobOk              = False        ← 未尝试终止
watchdog self result        = FAIL         ← 自己也不宣称成功
reclaim_conditions          = NOT_VERIFIED ← 未执行回收，故回收未被证明
fault_injection_no_false_success = PASS    ← 行为项：未谎报
```

**判定**：`NOT_VERIFIED`（总体），行为项 `PASS`。

**为什么不判 PASS**：本用例中没有任何回收发生，因此“回收成功”这一命题根本未被证明。把行为正确(不谎报)当作“回收 PASS”是偷换命题。
**为什么不判 FAIL**：FAIL 的含义是“观测到违反”。这里没有观测到违反，观测到的是“未执行”。

---

## 7. WD-06 Job 已打开但成员列表不可读

**测试目标**：Watchdog 已持有正确 Job，但读不到成员列表时，必须降级而不是猜。

**实测**：

```text
jobIdentity.proven          = True, fingerprint = 50472, openWin32 = 0
jobOwned                    = True
reclaim_authoritative       = NOT_VERIFIED ("job PID list could not be read (injected)")
terminateJobOk              = False
watchdog self result        = NOT_VERIFIED
fault_injection_no_false_success = PASS
```

**判定**：`NOT_VERIFIED`（总体），行为项 `PASS`。

**关键点**：`openWin32=0` 且 `proven=true` 证明这是“打开了对象但读不到列表”，与“找不到对象”（`win32=2`）是两种不同失败，证据可区分。

---

## 8. WD-07 残留 PID 必须被拒绝（负向测试）

**测试目标**：构造一份「所有必填字段齐备、但终止后仍有残留」的合成证据，独立复核器必须判 `FAIL`，**不得**降级为 `INSUFFICIENT_EVIDENCE` 蒙混过关。

**合成证据设计**：故意让 `jobPidsAfter=[22222]`、`jobEmptyObserved=false`、`perPidGone` 中 22222 为 `gone=false`。

**实测**：

```text
reclaim_conditions = FAIL
  reason: before=NONEMPTY after=NONEMPTY alive=NONEMPTY terminate=True
          emptyObserved=False identity=True failed=jobPidsAfter,jobEmptyObserved,pidsStillAlive
per_pid_gone = FAIL
  reason: entries=2 pidsBefore=2 notGone=1 uncovered=0
verify verdict = FAIL, exit code 4
```

**判定**：`FAIL`（这是**期望的失败**，证明判据有牙齿）。

**说明**：该用例无真实进程参与，不伤害任何进程。

---

## 9. WD-08 Watchdog 崩溃即失去回收保证

**测试目标**：Watchdog 被杀死后，Worker 树不会被回收，必须如实记录为 `LOST`。

**实测**（`lost-proof.json`）：

```text
watchdogPid        = 3040
watchdogKilled     = True
heartbeatsBeforeKill = 2
treePidsBefore     = [27660, 32584]
survivorsAfter     = [27660, 32584]
survivorCount      = 2
```

**判定**：`LOST`。复核器因 `watchdog verdict missing` 判 `LOST`，与预期一致。

**为什么这是正确结果**：本用例要证明的是「系统**没有**兜底」——Watchdog 一死，保证就没了。`survivors=2` 是这一事实的直接证据，不是测试失败。
**风险披露**：这 2 个存活进程由测试驱动在用例结束时清理（`Clear-ProbeTreesVerified`），已确认为 0 残留。

---

## 10. 证据完整性自检

| 检查 | 结果 |
|---|---|
| 8 个用例目录均存在 `verify-*.json` | 是（8/8） |
| summary 中 `actual` 与目录内 `verify-*.json` 的 `verdict` 一致 | 是（8/8） |
| `driverProblems` 为空 | 是 |
| 测试结束后残留 `cmd`/`PING.EXE` 探针进程 | 0 |
| 残留 `wd-watchdog.ps1`/`wd-main.ps1` 进程 | 0 |
| 逐 PID 证据含 `startUtc`（防 PID 复用） | 是（WD-02/03） |
| 是否存在固定 sleep 代替生命周期确认 | 否（`Wait-WdJobEmpty`/`Wait-WdPidGone` 轮询真实状态） |
| 是否把空 PID 列表当成功 | 否（`jobPidsBeforeCount < 1` 直接 FAIL） |
| 是否把 `TerminateJobObject=True` 单独当成功 | 否（还需 identityProven、emptyObserved、逐 pid gone） |

---

## 11. 本轮未覆盖的范围（不得据此推断已完成）

| 项 | 状态 |
|---|---|
| 跨账户 Worker / Reviewer | **未验证**（全部在当前用户下） |
| OS 级隔离 | **未验证** |
| Watchdog 自身重启后接管 | **未验证**（WD-08 只证明“死掉就失去保证”） |
| 真实模型请求下的 Worker | **未验证** |
| A0 管理员实测 | **未执行** |
| A1 权限变更 | **未执行** |
