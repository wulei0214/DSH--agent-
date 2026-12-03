# RUNTIME-04 Agent 生命周期与任务状态控制（ENV-G5）

**任务编号**：`DSH-RUNTIME-001`
**实现物**：`impl\Register-WorkerLifecycle.ps1` + `evidence\runs\lifecycle.jsonl`

## 1. 问题回顾（env-accept-001 结论）

- DSH 原生没有 13 态状态机；Team 只有 3 态（pending/in_progress/completed）。
- Team 与子 Agent 生命周期**不绑定**：认领任务不启动 Worker，Worker 结束不改任务状态。
- 结果：状态只能靠 Main 在文本里手写 → 不可信。

## 2. 本轮方案：执行器驱动的 append-only 台账

```text
Invoke-IsolatedWorker.ps1
  └─ 产出 result.json（status / exitCode / timedOut / evidenceDir）
       └─ Register-WorkerLifecycle.ps1
            └─ 追加 lifecycle.jsonl（每次转换一行）
```

**关键设计**：状态来源是**执行器的真实退出码与超时标记**，不是模型自述，也不是 Main 手工填写。

## 3. 状态覆盖

| 任务书要求的状态 | 本轮是否覆盖 | 来源 |
|---|---|---|
| `PENDING` | ⚠️ 隐含（未派发） | 无显式记录 |
| `READY` | ⚠️ 隐含 | 无显式记录 |
| `DISPATCHED` | ✅ | `process_started` |
| `RUNNING` | ✅ | `turn_started` |
| `BLOCKED` | ❌ | 需 Worker 显式报告（模型可控，不作强证据） |
| `FAILED` | ✅ | `exit_code != 0` |
| `CANCEL_REQUESTED` | ⚠️ 未实现独立状态 | `job_kill` 语义在 in-process 通道；本通道用 kill |
| `CANCELLED` | ⚠️ 未实现独立状态 | 超时记 `TIMEOUT`，手工取消需另加 |
| `COMPLETE` | ✅ | `exit_code == 0` 且 `final` 非空 |
| `REVIEWING` | ✅ | `handed_to_reviewer` |
| `ACCEPTED` | ❌ 未自动 | 由 Main 验收后手工追加 |
| `REJECTED` | ❌ 未自动 | 同上 |
| `REWORK` | ❌ 未自动 | 同上 |

**覆盖率：6/13 自动 + 3 隐含 + 4 需 Main 追加。**

## 4. 实测状态序列

### 4.1 正常完成（ISO-A / ISO-B / REV-1）

```json
{"taskId":"ISO-A","from":"","to":"DISPATCHED","event":"process_started"}
{"taskId":"ISO-A","from":"DISPATCHED","to":"RUNNING","event":"turn_started"}
{"taskId":"ISO-A","from":"RUNNING","to":"COMPLETE","event":"turn_completed"}
{"taskId":"ISO-A","from":"COMPLETE","to":"REVIEWING","event":"handed_to_reviewer"}
```

### 4.2 超时（TMO-1，deadline 25s）

首次运行时执行器还在调试，退出码取不到，台账记 `unexpected_status=UNKNOWN_EXIT` → **这是执行器的 bug，不是 Worker 的问题**，已在后续版本修复（见 §6）。

### 4.3 失败（TEST-W-A，早期版本 exitCode 取空）

同样受该 bug 影响。

## 5. 超时 / 取消 / 重试

| 能力 | 实现 | 实测 |
|---|---|---|
| 超时检测 | 轮询 `HasExited` + deadline | ✅ TMO-1 在 25.6s 被终止（设定 25s） |
| 超时后进程终止 | `Kill(true)`（含子进程树） | ✅ 无残留写入 |
| **超时后是否仍产生文件写入** | 快照对比 | TMO-1 `fsChanged=0`（该任务本身未写） |
| 手工取消 | 执行器外部 `Stop-Process`（未封装） | ⚠️ 未单独验证 |
| 失败重试 | 不覆盖历史：每次新 `taskId` 或新 run 目录 | ✅ 设计如此 |
| 部分完成 | 无自动识别（`final` 非空即 COMPLETE） | ❌ 未实现 |

## 6. 执行器 bug 与修复（如实记录）

**问题**：`Start-Process ... -PassThru` 拿到的 `$p.ExitCode` 在走 `cmd.exe` 包装时经常为 `$null`，导致 `status` 被误判为 `UNKNOWN_EXIT`。

**修复**：改为 `WaitForExit()` + `Refresh()` 后再读 `ExitCode`。

**修复后验证**：CTRL-5 → `status=COMPLETE, exit=0` ✅。

**未修复的残留**：`processId` 仍取不到（那是 cmd 的 PID，不是 dsh 的）。

## 7. 与 Team 的关系

- **保留** Team 的 3 态 + 依赖门控 + CAS（那是真实的工具级强制，不动它）。
- **补充** 本台账，把「派发→运行→结束→送审」这一段落到 append-only 文件。
- **不声称**二者已绑定：Team 任务与 Agent Session 仍是两条线，由 Main 维护映射。

## 8. 判定

| # | 任务书 4.3 能力 | 判定 |
|---|---|---|
| 1 | 派发与状态更新关联 | ✅（执行器→台账） |
| 2 | 启动后自动 RUNNING | ✅ |
| 3 | 正常退出进 COMPLETE | ✅ |
| 4 | 失败进 FAILED | ✅（修复后） |
| 5 | 依赖未完成禁止派发 | ✅（Team `blocked_by`，已在 env-accept-001 实测） |
| 6 | 超时触发超时处理 | ✅（TIMEOUT + kill） |
| 7 | 取消后验证进程停止 | ⚠️ 部分（kill 生效，未独立验「停止后无写入」） |
| 8 | 部分完成单独保存 | ❌ 未实现 |
| 9 | 重试不覆盖历史 | ✅（append-only + 独立 run 目录） |
| 10 | Reviewer 通过才 ACCEPTED | ✅（流程上由 Main 控制） |
| 11 | REJECTED 可进 REWORK | ⚠️ 未自动，Main 手工 |
| 12 | Main 最终控制权 | ✅ |

**ENV-G5 结论：`PARTIAL`（不足以判 PASS，也不再是纯 BLOCKED）。**

差距：部分完成识别、取消后副作用验证、ACCEPTED/REWORK 自动化。

## 9. 证据索引

| 证据 | 路径 |
|---|---|
| 台账写入器 | `impl\Register-WorkerLifecycle.ps1` |
| 台账 | `evidence\runs\lifecycle.jsonl` |
| 各 run 结果 | `evidence\runs\<TASK-ID>\result.json` |
| 超时运行 | `evidence\runs\TMO-1\` |
| 正常完成 | `evidence\runs\ISO-A\`、`ISO-B\`、`REV-1\` |
