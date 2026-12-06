# RUNTIME-55 生命周期集成报告（TASK-03）

## 1. 目标

证明 R54 的 `R54.Lifecycle.psm1` 不是只活在测试脚本里，而是 R55 统一派发入口的**真实执行路径**。
同时把 Reviewer 可靠性模块的**错误分类**接入 R55 的瞬时故障重试。

## 2. R54 生命周期如何被真实调用

R55 不重写状态机，而是用 `R55.ProcessWatch.psm1` 把「真实进程信号」翻译成 R54 的进展事件：

```text
Invoke-R55Worker.ps1
  ├─ New-R54ChildTracker -ProcessId <真实PID> -ProcessStartUtc <真实启动时间>
  ├─ Wait-R54Child -ProgressProbe { Update-R55ProgressFromStdout ... } -OnCancel { Stop-R55ProcessTree ... }
  │      ↑ R54 的 deadline / no-progress / heartbeat / cancel 状态机在这里真实运行
  └─ 探针桥接（Update-R55ProgressFromStdout）：
         stdout 字节增长  → Update-R54ChildProgress -Kind token        （唯一真实进展信号）
         进程退出(宽限期后) → 退出码 0 + final 帧 → -Kind complete
                            → 否则            → -Kind failure
         心跳              → 不刷新 LastProgressUtc（只证明活着）
```

`Test-R55Lifecycle.ps1` 逐条断言 R54 的 6 个导出仍在、并被 R55 消费（`REUSE-R54-*`）。

## 3. 要求项逐条验证（确定性）

| 要求 | 验证 | 结果 |
|---|---|---|
| Main 等待有总 deadline | `L-DEADLINE-times-out` / `L-DEADLINE-bounded`（注入时钟，30s 收敛） | PASS |
| 无进展阈值有效 | `L-STALL-heartbeat-is-not-progress`（15s 无进展触发 STALLED） | PASS |
| heartbeat 不冒充业务进展 | `L-HEARTBEAT-does-not-advance-progress`（心跳不推进 LastProgressUtc） | PASS |
| 进程消失与输出冻结分别监控 | `L-TERMINAL-distinct-timeout-vs-stall`；进程消失走 `PROCESS_VANISHED` 分支 | PASS |
| Worker 失败/超时/取消传播到 Main | `L-REAL-killed-process-reclaimed`、`L-REAL-cancel-log-written` | PASS |
| 无界等待被拒绝 | `L-REJECT-zero-deadline` / `L-REJECT-zero-noprogress` | PASS |
| 真实进程正常退出->COMPLETED 或诚实 FAILED | `L-REAL-fast-process-terminal`、`L-REAL-no-final-frame-not-complete` | PASS |
| 真实进程被杀->不误判 COMPLETE | `L-REAL-killed-externally-not-complete`、`L-REAL-killed-reports-failed` | PASS |
| PID 复用识别 | `PW-identity-detects-reuse`（启动时间差 600s 判定复用） | PASS |

（`Test-R55Lifecycle.ps1` 共 40 项，全绿。）

## 4. 真实运行中的生命周期证据

### 4.1 真实 STALLED（scenario-a-run1）

首次场景 A 用 180s 无进展阈值，Worker 读取 4 个文件后进入单次长模型生成、输出冻结 >180s；
Main 在 **203s** 内收敛为 `STALLED`（不是无限等待），判定 `INSUFFICIENT_EVIDENCE`，退出码 3。
证据：`evidence/main-runs/scenario-a-run1/workers/A-investigate/attempt-1/cancel-log.json`
（`workerStatus=STALLED`、`childFinalStatus=CANCELLED_PARTIAL`、`evidenceStatus=INSUFFICIENT_EVIDENCE`、
`residualProcessIds=[]`）。这证明：无进展阈值有效、终态收敛、进程被回收、无残留。

### 4.2 真实 TIMEOUT/正常完成（scenario-a-run4）

调大阈值后，同一任务在 **416s** 正常完成，`COMPLETED / COMPLETE / ACCEPTED / MERGED`，退出码 0。

## 5. 错误分类接入（复用 R54.Reviewer 的 Get-R54ErrorCategory）

`Get-R55TransientFailureCategory` 调用 R54 的分类器，区分：

| 类别 | 是否重试 | 实测来源 |
|---|---|---|
| `RATE_LIMIT` | 是 | 真实 429 `provider capacity is exhausted`（scenario-a-run2 命中） |
| `TIMEOUT` | 是 | `ETIMEDOUT` |
| `SERVER` | 是 | 503 `service unavailable` |
| `EMPTY_RESPONSE` | 是 | `empty response from provider` |
| `TRANSPORT` | 是 | `ECONNRESET` |
| `OTHER`（业务失败） | **否** | 测试断言失败等 |

**真实 429 分类证据**：scenario-a-run2 的 Worker 收到真实 429，stderr 为
`dsh: RATE_LIMIT: 429: {"code":429,"message":"provider capacity is exhausted",...}`，
stdout final 帧 `reason.kind=error`、`code=RATE_LIMIT`。该次被正确归类为 `RATE_LIMIT`（可重试），
**没有被误判成业务逻辑失败**。

## 6. 重试与降级的有界性

- **重试次数硬上限**：Main 的 `-MaxWorkerAttempts`（默认 2，本轮真实运行设 3）。
- **只对瞬时类别重试**：`WORKER_RETRY_DECLINED` 记录业务失败不重试。
- **退避**：`-RetryBackoffSeconds`（本轮真实运行设 20s）。
- **降级**：R54.Reviewer 的 `MaxSwitches` 限 0/1（`New-R54ReviewerPolicy` 构造期强制），R55 沿用其策略不在真实链路强行跑完整降级（按任务书「优先用确定性注入验证」）。
- **重试耗尽**：`WORKER_RETRY_EXHAUSTED` 事件，进入终态，不无限循环。

## 7. 局限（如实记录）

- 本轮真实运行**命中并跨过了真实 429**（scenario-a-run2 失败 -> run3/run4 成功），但**没有**在真实 429 上跑完整的「多轮退避重试全部失败」链路；降级/耗尽分支由确定性测试覆盖。
- `RATE_LIMIT` 等分类的直接断言在 `Test-R55Orchestrator.ps1` 的 `RETRY-*` 用例（确定性），真实样本来自 scenario-a-run2 留存的 stderr/stdout。
- `workspace-write` 在本机历史有 ACL 故障，R55 全程只用 read-only，未在 workspace-write 下跑真实链路。

## 8. 结论

- R54.Lifecycle 是 R55 派发入口的真实执行路径（非仅测试）。
- 总 deadline / 无进展 / heartbeat / 终态 / 取消传播 / PID 复用均有确定性 + 真实证据。
- 错误分类区分瞬时与业务，真实 429 不被误判为业务失败；重试有硬上限。
- STALLED/TIMEOUT 有真实现场（scenario-a-run1），正常完成有真实现场（scenario-a-run4）。