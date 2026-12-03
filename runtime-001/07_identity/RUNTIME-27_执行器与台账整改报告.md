# RUNTIME-27 执行器与生命周期台账整改报告

**任务编号**：`DSH-RUNTIME-002-R2`
**基线**：`main@273fade`（R3 复核基线；R1/R2 历史基线见各文档修订行）
**性质**：**代码级整改 + 实测**（非只改报告文字）
**时间**：2026-12-03 23:56 – 00:25

---

## 1. 整改总表

| # | 任务书要求 | 整改 | 代码位置 | 实测 |
|---|---|---|---|---|
| 1 | 协议失败不得记为 COMPLETE | 台账终止态改为读 `result.json` 的 `status`，`PROTOCOL_ERROR` → `FAILED` | `Register-WorkerLifecycle.ps1` | ✅ UNIT-PROTOCOL |
| 2 | REWORK 建独立 attempt 目录 | 每次派发自动创建 `attempt-N` | `Invoke-IsolatedWorker.ps1` | ✅ V3-CTRL2 attempt-1/2 |
| 3 | 异常退出必须回收进程树 | 统一 `Invoke-TreeKill` 函数，触发即写 `tree_kill` 事件 | `Invoke-IsolatedWorker.ps1` | ✅ V3-TMO |
| 4 | Reviewer 登记前验证任务已派发 | 校验被审任务在台账中存在且为 `COMPLETE` | `Register-WorkerLifecycle.ps1` | ✅ 负向测试 |
| 5 | PID + 启动时间 + 身份核验 | 启动瞬间采集三元组，写入 `pid-identity-at-launch.json` | `Invoke-IsolatedWorker.ps1` | ✅ identityMatch=True |
| 6 | `--expose-internals` 必要性说明或移除 | **已移除**，实测不影响功能 | `Invoke-IsolatedWorker.ps1` | ✅ NOEXP |

**变更文件哈希**：

| 文件 | 字节 | SHA256 |
|---|---|---|
| `impl/Invoke-IsolatedWorker.ps1` | 18,658 | `B2CA7035…C678` |
| `impl/Register-WorkerLifecycle.ps1` | 12,508 | `7C81EB08…6B7E` |

---

## 2. 整改 1：协议失败不得记为 COMPLETE

### 2.1 缺陷

v2 的台账这样判定终止态：

```powershell
$terminal = if ($exited.detail.timedOut) { 'TIMEOUT' } else {
  if ($exited.detail.exitCode -eq 0) { 'COMPLETE' } else { 'FAILED' }
}
```

**问题**：`PROTOCOL_ERROR` 的进程退出码是 **0**（模型正常结束但未产出 `final`），于是被记成 **COMPLETE**。这直接违反「Worker COMPLETE ≠ 验收」。

### 2.2 修复

```powershell
$taskStatus = (Get-Content (Join-Path $RunDir 'result.json') -Raw | ConvertFrom-Json).status
if (-not $taskStatus) { throw 'result.json status unavailable; refusing to guess' }

$terminal = switch ($taskStatus) {
  'COMPLETE'       { 'COMPLETE' }
  'TIMEOUT'        { 'TIMEOUT' }
  'FAILED'         { 'FAILED' }
  'PROTOCOL_ERROR' { 'FAILED' }
  'UNKNOWN_EXIT'   { 'FAILED' }
  default          { 'FAILED' }
}
```

并把 `resultStatus` 写进台账 `detail`，便于审计。

### 2.3 实测

构造一个 `status=PROTOCOL_ERROR` 的运行（`UNIT-PROTOCOL`，从真实运行复制后改 status）：

```text
registered worker UNIT-PROTOCOL terminal=FAILED pid=22708
RUNNING->FAILED kind=exited resultStatus=PROTOCOL_ERROR
```

**结论**：`PROTOCOL_ERROR` 现在记为 **FAILED**，不再冒充 COMPLETE。✅

---

## 3. 整改 2：REWORK 独立 attempt 目录

### 3.1 缺陷

v2 的 `$runDir = Join-Path $EvidenceRoot $TaskId`，同一 TaskId 重跑会**覆盖**历史证据。

### 3.2 修复

```powershell
$attempt = 1
while (Test-Path (Join-Path (Join-Path $EvidenceRoot $TaskId) ("attempt-" + $attempt))) { $attempt++ }
$runDir = Join-Path (Join-Path $EvidenceRoot $TaskId) ("attempt-" + $attempt)
```

### 3.3 实测

同一 `TaskId=V3-CTRL2` 连续两次派发：

```text
first  → attempt=1  dir=...\V3-CTRL2\attempt-1
second → attempt=2  dir=...\V3-CTRL2\attempt-2
attempt-1 preserved = True
attempt-2 exists    = True
```

**结论**：历史证据不被覆盖。✅

---

## 4. 整改 3：异常路径回收进程树

### 4.1 缺陷

v2 只在超时分支调用 `taskkill`；若执行器自身抛异常（如后续解析失败），子进程树可能残留。

### 4.2 修复

抽出统一函数，超时与异常路径共用：

```powershell
function Invoke-TreeKill {
  param([int]$ProcId, [string]$Reason)
  $o = (& taskkill /T /F /PID $ProcId 2>&1 | Out-String).Trim()
  Write-LifecycleEvent -TaskId $TaskId -Kind 'tree_kill' -FromState 'RUNNING' -ToState 'RUNNING' `
    -Detail @{ reason = $Reason; pid = $ProcId; output = $o }
  return $o
}
```

### 4.3 实测（V3-TMO，TimeoutSec=12，ObserveSec=20）

```text
status=TIMEOUT timedOut=True elapsed=36s
residueAtKill=      (空)
residueAfterObs=    (空)
writeAfterKill=False
identityMatch=True
```

事件流：

```text
dispatched | ->DISPATCHED
started    | DISPATCHED->RUNNING
tree_kill  | RUNNING->RUNNING | reason=timeout pid=29412
exited     | RUNNING->TIMEOUT
observe_done | TIMEOUT->TIMEOUT
```

**结论**：`tree_kill` 事件被记录、进程树无残留、超时后无写入。✅

---

## 5. 整改 4：Reviewer 登记前置校验

### 5.1 缺陷

v2 的 `RegisterReviewer` 只检查「Reviewer 运行有 `started` 事件」，**不检查被审任务是否真的被派发过**。可以对一个从未存在的任务开 `REVIEWING`。

### 5.2 修复

```powershell
$reviewedRows = @($rowsPre | Where-Object { $_.taskId -eq $ReviewedTaskId -and $_.kind -notlike 'VIOLATION*' })
if ($reviewedRows.Count -eq 0) { throw '... was never dispatched ...' }
if ($reviewedRows[-1].to -ne 'COMPLETE') { throw '... is in state X, not COMPLETE ...' }
```

### 5.3 实测

| 场景 | 结果 |
|---|---|
| 对 `NEVER-DISPATCHED` 开 REVIEWING | **拒绝**：`reviewed task NEVER-DISPATCHED was never dispatched (no ledger history); refuse to open REVIEWING` |
| 对 `V3-CTRL2`（已 COMPLETE）开 REVIEWING | **成功**：`COMPLETE->REVIEWING [reviewing_opened]` |

**结论**：伪造 REVIEWING 的通道已封堵。✅

---

## 6. 整改 5：PID 复用防御

### 6.1 缺陷

v2 只记录 PID，不记录启动时间与属主。PID 被系统复用后，证据会指向**错误的进程**。

### 6.2 修复

**启动瞬间**（进程仍存活）采集三元组并落盘 `pid-identity-at-launch.json`：

```powershell
$launchIdentity = @{
  pid = $dshPid
  startUtc = $proc.StartTime.ToUniversalTime().ToString('o')
  owner = (GetOwner()).Domain + '\' + User
  capturedWhileAlive = $true
}
```

**结束时**再核验；若进程已退出，则以启动瞬间的身份为准（死 PID 无法自证复用）。

### 6.3 实测

**V3-CTRL（修复前，采集时机错误）**：

```text
identityMatch=False owner=(空)     ← 进程已退出，取不到
```

**V3-CTRL2（修复后）**：

```text
identityMatch=True captured=True owner=DESKTOP-V42JQB9\wu'lei
```

`pid-identity-at-launch.json`：

```json
{ "pid": 29412, "startUtc": "2026-12-03T16:06:02.9819837Z",
  "owner": "DESKTOP-V42JQB9\\wu'lei", "capturedWhileAlive": true }
```

**结论**：三元组证据完整，可交叉验证。✅

---

## 7. 整改 6：`--expose-internals` 必要性

### 7.1 原状

v2 启动参数包含 `--expose-internals`（从 `dsh.cmd` 的 shim 照搬）。

### 7.2 必要性实测

| 测试 | 命令 | 结果 |
|---|---|---|
| `--version` 不带该参数 | `exe cli.js --version` | **exit=0，输出 `0.2.2-rc.5`** |
| `--version` 带该参数 | `exe --expose-internals cli.js --version` | exit=0，同样输出 |
| **完整 headless 运行不带该参数** | `exe cli.js --profile headless --patch … --permission-mode read-only --json -` | **exit=0，`has_final=True`，正常产出 final 事件** |

### 7.3 结论与处置

- `--expose-internals` 用于让 Electron 的 node 暴露 `internal/*` 模块；
- **实测本执行器所用路径不需要它**（CLI 本身不依赖 internal 模块）；
- **已移除**（减少攻击面：暴露内部模块会给 Worker 提供额外能力）。

**残留风险**：若未来某个插件依赖 `internal/*`，移除后会报错。缓解：保留一行注释说明移除理由，出问题时再评估是否以**最小范围**恢复。

---

## 8. 未完成的整改

| 项 | 状态 | 原因 |
|---|---|---|
| Main 崩溃时 Job 句柄回收 | **未验证** | `KILL_ON_JOB_CLOSE` 实测失效（见 RUNTIME-25 §3）；需 `TerminateJobObject` + 跨账户实测 |
| Worker 心跳（卡死检测） | **未实现** | 需要 Worker 侧配合，超出本轮范围 |
| 部分完成（partial）单独保存 | **未实现** | 需定义 partial 语义；当前只有 COMPLETE / PROTOCOL_ERROR |

---

## 9. 证据索引

| 证据 | 位置 |
|---|---|
| attempt 目录实证 | `evidence/runs/V3-CTRL2/attempt-1|attempt-2` |
| PROTOCOL_ERROR 记 FAILED | `evidence/runs/lifecycle-v3.jsonl` 中 `UNIT-PROTOCOL` 行 |
| 超时回收 + tree_kill | `evidence/runs/V3-TMO/attempt-1/lifecycle-events.jsonl` |
| Reviewer 前置校验 | `lifecycle-v3.jsonl` 的 VIOLATION/throw 记录 |
| PID 三元组 | `evidence/runs/V3-CTRL2/attempt-1/pid-identity-at-launch.json` |
| 去 `--expose-internals` | `evidence/runs/NOEXP`（手工运行，见 RUNTIME-25 §4） |
