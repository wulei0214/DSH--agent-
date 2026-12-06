# R54 Reviewer 可靠性接口约定（Worker-2）

实现路径：`runtime-001/rounds/RUNTIME-54/impl/reviewer/R54.Reviewer.psm1`

## 必需导出函数

### `Get-R54ErrorCategory`
输入错误文本/异常/HTTP 状态，输出 `RATE_LIMIT/TIMEOUT/TRANSPORT/SERVER/EMPTY_RESPONSE/OTHER`。429→RATE_LIMIT；超时→TIMEOUT；5xx→SERVER；空响应→EMPTY_RESPONSE；连接/IO→TRANSPORT。

### `New-R54ReviewerPolicy`
参数：`MaxRetries`（默认 3，有限）、`ConsecutiveFailuresToFallback`（默认 2）、`PrimaryProvider/PrimaryModel/BackupProvider/BackupModel`、`MaxSwitches`（默认 1，必须 >=0 且 <=1 本轮）、`HeartbeatFreezeSeconds`、`RetryBackoffMs`。

主/备必须在运行前提供，禁止运行中人工写配置冒充降级。

### `New-R54ReviewerRun`
参数：`Root`、`SessionId`、`Policy`、`ProcessId`、`ProcessStartUtc`、`RawJsonlPath`。

创建目录与空文件；持久化 `reviewer.run.json`；写 `reviewer-events.jsonl` 的 `RUN_STARTED`。不得启动时清空已有 checkpoint/findings。

### `Add-R54Finding`
参数：`Run`、`FindingId`、`SourcePath`、`FindingStatus`、`EvidencePointer`、`ReasoningSummary`、`NowUtc`。

自动补 `sourceSha256`、`reviewerSessionId`、`provider/model`、`createdUtc`。

规则：`findings.jsonl` 追加；同一 findingId 已存在则**跳过且不覆盖**；每条或每组判定后原子写 `checkpoint.json`（临时文件 + Move-Item）；checkpoint 含 `lastCompletedFindingId/completedFindingIds/currentProvider/currentModel/currentStep/openStep/lastEventUtc`。

### `Save-R54Checkpoint`
原子写；必须保留原文件直至替换成功；写入失败不能破坏上一有效 checkpoint。

### `Resume-R54Reviewer`
参数：`Root`、`SessionId`、`Policy`、`NowUtc`。

读取 findings + checkpoint，按 findingId 去重，写 `RESUME_STARTED`（含恢复位置与已有数量）；已完成判定不重做、不覆盖。返回恢复状态。

### `Invoke-R54LlmAttempt`
参数：`Run`、`AttemptScript`（scriptblock，返回成功对象或抛错）、`NowUtc`、`Sleep`。

按策略有界重试，每次失败分类记录；耗尽写失败终态并闭合 `currentStep/openStep=false`；Main 可通过 `reviewer.exit.json` 或 `reviewer-events.jsonl` 判定失败。连续失败到阈值且未超过 MaxSwitches 时自动切换主/备并记录 `MODEL_SWITCH`；备用失败进入有界终态，禁止无限切换。

### `Write-R54ReviewerExit`
参数：`Run`、`FinalStatus`（COMPLETED/FAILED/STALLED/TIMED_OUT/CANCELLED）、`ExitCode`、`LastErrorCategory`、`NowUtc`、`ProcessExitUtc`。

写独立 `reviewer.exit.json`，包含任务书 4.1 全部建议字段；LLM 调用失败与进程退出分别记录。

### `Watch-R54ReviewerProcess`
参数：`Run`、`TargetPid`、`TargetStartUtc`、`PollMilliseconds`、`MaxSeconds`、`NowUtc`、`Sleep`。

监测进程存活、stdout JSONL 是否增长、heartbeat、checkpoint；死亡或输出冻结达到阈值写 `PROCESS_LOST`/`OUTPUT_FROZEN` 事件与 `reviewer.exit.json`；不能只靠 PID 轮询推断 LLM 原因（未知即 `INSUFFICIENT_EVIDENCE`）。

## 测试要求

纯 PowerShell 确定性测试；先 RED 后 GREEN，证据保存到 `evidence/rc-reviewer/`。

覆盖：RC-4 连续 5 次失败、RC-5 进程终止且退出记录、RC-6 写报告前死亡但 findings 可恢复、RC-7 连续两次同模型失败自动切预设备用、RC-8 备用再败有界终态；另测 checkpoint 原子写、去重不覆盖、RESUME_STARTED、原始 JSONL 保留。