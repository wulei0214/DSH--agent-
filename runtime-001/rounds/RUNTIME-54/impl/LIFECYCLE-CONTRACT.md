# R54 生命周期控制器接口约定（Worker-1）

实现路径：`runtime-001/rounds/RUNTIME-54/impl/lifecycle/R54.Lifecycle.psm1`

## 必需导出函数

### `New-R54LifecycleConfig`
参数：`TotalDeadlineSeconds`（默认 300）、`NoProgressSeconds`（默认 60）、`PollMilliseconds`（默认 100）、`MaxRetries`（默认 3，必须 >=0）、`ChildStatePath`、`ParentResultPath`、`CancelLogPath`。

返回 hashtable/pscustomobject，禁止 `mode: always`；`MaxRetries` 必须是有限整数。

### `New-R54ChildTracker`
参数：`ChildId`、`SessionId`、`Step`（默认 1）、`StatePath`、`StartedUtc`（可注入测试时钟）。

持久化字段至少：
`childId/sessionId/status/startedUtc/lastTokenUtc/lastToolCallUtc/lastStepChangeUtc/currentStep/stepOpen/heartbeatUtc/retryCount/retryLimit/terminalReason/endedUtc`。

初始状态 `RUNNING`。

### `Update-R54ChildProgress`
参数：`Tracker`、`Kind`（token/tool_call/step_start/step_end/heartbeat/retry/failure/complete/cancel_ack/exit）、`NowUtc`、`Message`、`RetryCount`、`ExitCode`。

规则：
- token/tool_call/step_* 均刷新对应推进时间；step_start/end 改变 `lastStepChangeUtc`；
- heartbeat **不得**单独构成推进，只能更新 heartbeatUtc；
- step_end 闭合 step；retry 不得让 step 无限开放；
- complete 写 `COMPLETED`；failure 写 `FAILED`；exit 根据 exitCode 写 `COMPLETED` 或 `FAILED`。

### `Get-R54WaitState`
参数：`Tracker`、`Config`、`NowUtc`。

返回：`status/startedUtc/elapsedSeconds/lastProgressUtc/noProgressSeconds/stalled/currentStep/stepOpen/lastTokenUtc/lastToolCallUtc/lastStepChangeUtc/heartbeatUtc`。

`stalled` 只能在 `NoProgressSeconds` 到达且 token/tool_call/step 均无推进时为 true；**不得仅凭 step 尚未结束判定**。

### `Wait-R54Child`
参数：`Tracker`、`Config`、`NowUtc`（scriptblock，便于确定性测试）、`Sleep`（scriptblock）、`OnCancel`（scriptblock）。

行为：
1. 正常终态：返回对应 `COMPLETED/FAILED/CANCELLED`，不触发取消。
2. 总 deadline：返回 `TIMED_OUT`，父侧写明确失败结果。
3. 无进展：先把 child 标为 `STALLED` 并返回 `STALLED`。
4. 触发时调用 `OnCancel`，写入 `CancelLogPath`：父侧取消时间、子侧收到取消时间、子侧最终退出状态、残留进程字段；不可得字段为 `INSUFFICIENT_EVIDENCE`。
5. 父结果至少含 `workerStatus/parentObservedStatus/failureReason/waitStartedUtc/waitEndedUtc/elapsedSeconds/lastProgressUtc/cancelLogPath`。
6. 禁止无界循环；每次等待均按注入时钟/睡眠推进。

### `Stop-R54Child`
参数：`Tracker`、`NowUtc`、`Reason`、`ResidualProcessIds`。

写取消传播记录和子终态 `CANCELLED`；`ResidualProcessIds` 非空时保留，不得宣称已清理。

## 测试要求

- 所有测试纯 PowerShell、确定性，不启动真实模型。
- 先写测试，运行得到 RED 证据，保存到 `evidence/rc-lifecycle/red-test-output.txt`。
- 实现后同一测试输出保存到 `evidence/rc-lifecycle/green-test-output.txt`。
- 至少覆盖：RC-1 永不响应、RC-2 有限重试耗尽、RC-3 父 deadline、正常长时间 token/step 推进不误判 stalled、取消传播字段、Main 可读持久化状态。