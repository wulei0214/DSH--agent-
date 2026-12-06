# RUNTIME-55 架构与调用链分析

## 1. 总体结构（星型）

```text
                     用户（只提交一个任务）
                              │
                     Main Orchestrator (Invoke-R55Main.ps1)
                     /        │         \
                Worker-A  Worker-B   Worker-C        （真实 headless 只读进程）
                     \        │         /
                      Main 汇总 + 独立验收（契约驱动）
                              │
                     权威事件流 + 证据归档（R54.Evidence 复用）
                              │
              独立 Reviewer（新根会话，只读冻结包）
                              │
                          最终交付
```

Main 是唯一任务负责人：拆分、派发、监控、验收、归档都由 Main 完成，用户不逐个启动 Worker。

## 2. 组件与职责

| 组件 | 文件 | 职责 | 复用关系 |
|---|---|---|---|
| Main Orchestrator | `impl/Invoke-R55Main.ps1` | 拆分决策、契约生成、派发调度、阶段屏障、失败/超时处理、分类重试、Main 验收、事件归档、汇总 | 调用下面的模块 |
| 唯一派发入口 | `impl/Invoke-R55Worker.ps1` | 启动唯一只读 Worker，接生命周期，收集 stdout，落盘证据 | 调用 R54.Lifecycle + R55.ProcessWatch |
| 进程观测适配器 | `impl/processwatch/R55.ProcessWatch.psm1` | 进程存活/输出增长/终态三信号、进程树回收、stdout 解析、瞬时故障分类 | 复用 R54.Reviewer 分类器 |
| 契约与验收 | `impl/acceptance/R55.Acceptance.psm1` | 输入快照清单、任务契约生成+冻结、契约哈希绑定验收、三态记录 | 独立模块（替代 R54.Acceptance 的覆写缺陷） |
| 生命周期状态机 | `RUNTIME-54/impl/lifecycle/R54.Lifecycle.psm1` | 总 deadline、无进展阈值、heartbeat、取消传播、终态 | **原样复用，未改一行** |
| 事件流与证据 | `RUNTIME-54/impl/evidence/R54.Evidence.psm1` | 权威事件流、eventId/哈希链、路径映射、包清单+自锚定、一致性检查 | **原样复用，未改一行** |
| Reviewer 可靠性 | `RUNTIME-54/impl/reviewer/R54.Reviewer.psm1` | 错误分类、有界重试、降级、断点恢复、进程巡检 | **复用其 Get-R54ErrorCategory** |

## 3. 关键调用链

### 3.1 派发到终态（一次 Worker 生命周期）

```text
Invoke-R55Main.RunOneTask
  ├─ New-R55TaskContract            # 派发前：对输入目录算 manifestSha256，写契约，冻结 contractSha256
  ├─ Start-Job → Invoke-R55Worker.ps1
  │    ├─ 安全前置：PermissionMode 只能是 read-only，否则 throw
  │    ├─ New-R54EventStream        # 权威事件流（Main 侧最终以 main-events 为准，此处记录 Worker 级事件）
  │    ├─ System.Diagnostics.Process.Start（--permission-mode read-only，硬编码）
  │    ├─ 异步输出泵 CopyToAsync → worker.stdout.jsonl（bufferSize=1，实时刷盘）
  │    ├─ New-R54ChildTracker + Wait-R54Child      # R54 生命周期驱动
  │    │     └─ ProgressProbe = Update-R55ProgressFromStdout
  │    │           ├─ 输出增长 → Update-R54ChildProgress -Kind token（真实进展）
  │    │           └─ 进程退出 → 宽限期后读 final 帧 → complete / failure
  │    │     └─ OnCancel = Stop-R55ProcessTree（taskkill /T /F + 残留复采）
  │    ├─ Get-R55StdoutSignal        # 帧数/tool/结构化拒绝/final
  │    ├─ Get-R55WorkerStatus        # 只读 final 帧得 workerStatus
  │    └─ 落盘 dispatch-result.json / delivery.json（代码围栏剥离后解析）
  └─ 收割：读 dispatch-result.json（不信 job 文本）
       ├─ 若失败：Get-R55TransientFailureCategory → 瞬时则重试（有上限）
       └─ 若 COMPLETED：Invoke-R55ContractAcceptance（期望值只来自契约）
```

### 3.2 Main 独立验收

```text
Invoke-R55ContractAcceptance
  ├─ Assert-R55ContractHash        # 契约哈希不符/空 → throw（证据完整性失败）
  ├─ 读契约、读 delivery.json（UTF-8）
  ├─ 重算输入 manifest，比对 input.manifestUnchanged（输入被动过 → FAIL）
  └─ 遍历 contract.acceptance.checks，按 kind 逐项判定
       → New-R55AcceptanceResult：failed=0 → ACCEPTED，否则 REJECTED
```

关键点：`Invoke-R55ContractAcceptance` 的参数只有
`ContractPath / ContractSha256 / DeliveryPath / NowUtc`——**没有** `ExpectedSum`、`testMode`、
`inject`、`forceVerdict`。这正是 R54 §八 遗留 #9 所指「期望值可被调用方覆写」的修复。

### 3.3 状态三分离

```text
workerStatus      ← Get-R55WorkerStatus（只读 Worker final 帧；读不到 = INCOMPLETE）
mainVerdict       ← Invoke-R55ContractAcceptance（只依据契约 + 交付物）
integrationStatus ← 仅当 mainVerdict == ACCEPTED 才 MERGED
```

三者分别落盘；`New-R55TaskRecord` 强制：REJECTED 必须有原因、非 ACCEPTED 不得 MERGED。
Worker 自报 COMPLETE 永远不会让 mainVerdict 变 ACCEPTED。

## 4. 与 R54 的差异（为什么不是重复实现）

| 维度 | R54 | R55 |
|---|---|---|
| 唯一派发入口 | `dispatch-worker.ps1` 写死 `danger-full-access` | `Invoke-R55Worker.ps1` 硬编码 `read-only`，参数层拒绝其他模式 |
| 生命周期 | 只被测试脚本调用 | 真实进程经 ProcessWatch 桥接进 `Wait-R54Child` |
| 验收期望值 | `ExpectedSum/ExpectedSourceLines` 可传参覆写 | 只来自冻结契约 + 哈希绑定，无 Expected* 参数 |
| 证据 | 单次运行目录 | attempt-N 递增，绝不覆盖 |
| 失败分类 | 无 | 分类重试（瞬时 vs 业务），有硬上限 |
| 进程退出码 | `Start-Process -PassThru` 读不到 | `System.Diagnostics.Process.ExitCode` 可靠 |
| 输出实时性 | 结束时一次性写盘 | 异步输出泵实时刷盘（bufferSize=1） |

R54 的 Lifecycle / Evidence / Reviewer 三模块被**原样复用**（`Test-R55Lifecycle.ps1`
逐条断言它们的导出仍存在并被 R55 入口消费），未重写。

## 5. 边界（不夸大）

- **同账户执行**：Worker 与 Main 同一 Windows 账户，应用层约束不是 OS 边界。
- **read-only 只拒绝写、不做读隔离**：证据见 `evidence/rc-permission/`（Worker 读取了授权外文件）。
- **本机 headless 沙箱**：`workspace-write` 在本机历史上有 ACL 故障，R55 只用 read-only，不依赖 workspace-write。
- **真实模型额度有限**：确定性测试覆盖逻辑，真实模型只做少量代表性串联/并行。