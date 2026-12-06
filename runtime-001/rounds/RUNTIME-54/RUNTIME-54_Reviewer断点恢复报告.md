# RUNTIME-54 Reviewer 断点恢复报告（TASK-02 / 恢复专项）

## 一、R53 的恢复能力事实

四次 Reviewer 运行（PID 34688 / 33720 / 33072 / 24560）全部**没有**任何可恢复状态：

| 缺口 | 事实 |
|---|---|
| 无 checkpoint | 进程消失后无法知道审到哪一条 |
| 无增量 findings | 已完成的判定随进程一起丢失，只能整轮重跑 |
| 无恢复事件 | 重启后无法区分「新开一轮」与「续跑」 |
| 无原始输出保留纪律 | 会话 JSONL 与结果文件没有绑定关系 |

结果是：一次崩溃 = 全部工作作废，且无法判断是模型失败还是进程失败。

## 二、恢复机制设计

实现：`impl/reviewer/R54.Reviewer.psm1`；约定：`impl/REVIEWER-CONTRACT.md`。

### 2.1 运行目录结构（一次运行一个目录）

```
<runRoot>/
  reviewer.run.json        运行元数据（runId/sessionId/policy/pid/rawJsonlPath/各文件路径）
  findings.jsonl           增量判定，追加写，一行一条
  checkpoint.json          断点（原子写）
  reviewer-events.jsonl    事件流（追加写，eventId = rev-<guid>）
  reviewer.exit.json       终态记录
  reviewer.stdout.jsonl    原始 --json 输出（只读，不被改写）
```

### 2.2 原子写（不破坏上一个有效版本）

```powershell
Write-R54ReviewerJsonAtomic:
  $tmp = "$Path.tmp-$([guid]::NewGuid().ToString('N'))"
  Set-Content -LiteralPath $tmp -Value $json -Encoding UTF8
  Move-Item -LiteralPath $tmp -Destination $Path -Force
```

先写临时文件再原子替换。写入失败时**旧的 checkpoint 保持字节不变**，不会留下半个文件。

实测（`rig-checkpoint`）：

| 断言 | 结果 |
|---|---|
| `CHECKPOINT-no-temp-left` | 残留 tmp 文件 0 个 |
| `CHECKPOINT-valid-json` | `lastCompleted=F-002` |
| `CHECKPOINT-failed-write-detected` | 写入到「文件下的子目录」被感知为失败 |
| `CHECKPOINT-previous-intact` | 失败后旧内容**字节完全相同** |
| `CHECKPOINT-no-partial-file` | 目标路径没有被创建出半个文件 |

### 2.3 findingId 去重（不覆盖既有判定）

`Add-R54Finding` 先读回既有 `findingId` 集合（`HashSet[string]`），命中则：

- 写 `FINDING_DUPLICATE_SKIPPED` 事件（含 `findingId`）；
- 返回 `written=false, reason=duplicate`；
- **不追加、不改写**原行。

实测（`rig-rc6`）：重放 `F-001`（原为 `PASS`，重放内容试图写成 `FAIL` + 篡改 `evidencePointer`）后：

| 断言 | 结果 |
|---|---|
| `RC-6-dedup-skip` | `written=False reason=duplicate` |
| `RC-6-no-overwrite` | 行数不变；`F-001` 仍为 `PASS` |
| `RC-6-checkpoint-kept` | checkpoint 字节不变 |
| `RC-6-raw-jsonl-retained` | 原始 JSONL 字节不变（44 → 44） |

### 2.4 恢复入口要求显式

`Resume-R54Reviewer` 的前置条件：

- run 根目录必须存在；
- `reviewer.run.json` 必须存在；
- 否则显式抛错 `cannot resume, …missing`。

**不允许静默新建**——静默新建会让「恢复失败」看起来像「正常开新轮」，正是 R53 无法分辨状态的原因。

### 2.5 恢复事件必须落盘完整

`RESUME_STARTED` 事件字段：`resumedSession` / `existingFindingCount` / `resumePoint` /
`checkpointPresent` / `rawJsonlRetained`。

实测真实事件（`rig-rc6/reviewer-events.jsonl`）：

```json
{"eventType":"RESUME_STARTED","eventId":"rev-79bcc06956c84391b39ee7b1ced4444f",
 "timestampUtc":"2026-12-06T08:03:00.0000000+08:00","sessionId":"s-rc6a",
 "reviewerRunId":"reviewer-de5591e4b06240b98a7b13860e5f1099",
 "resumedSession":"s-rc6b","checkpointPresent":true,"rawJsonlRetained":true,
 "resumePoint":"F-002","existingFindingCount":2}
```

`existingFindingCount=2` 与 `findings.jsonl` 实际 2 行一致；`resumePoint=F-002` 与 checkpoint 的
`lastCompletedFindingId` 一致；`rawJsonlRetained=true` 与实际文件存在一致。

## 三、逐步恢复流程（可复现）

| 步骤 | 动作 | 观测 |
|---|---|---|
| 1 | 新建运行，写 `F-001`（PASS）、`F-002`（FAIL） | `findings.jsonl` 2 行 |
| 2 | `Save-R54Checkpoint -LastCompletedFindingId F-002 -CompletedFindingIds F-001,F-002` | `checkpoint.json` 落盘 |
| 3 | 模拟崩溃：丢弃进程内存状态 | 磁盘上仍有 2 条 findings + 1 个 checkpoint |
| 4 | `Resume-R54Reviewer -Root <同一目录> -SessionId s-rc6b` | `existingCount=2`、`resumePoint=F-002`、写 `RESUME_STARTED` |
| 5 | 重放 `F-001` | 被跳过，事件记 `FINDING_DUPLICATE_SKIPPED` |
| 6 | 校验原判定 | `F-001` 仍 `PASS`，行数仍 2，checkpoint 不变，原始 JSONL 不变 |

## 四、测试证据

| 阶段 | 文件 | 结果 |
|---|---|---|
| RED | `evidence/rc-reviewer/red-test-output.txt` | `FAIL MODULE-LOAD :: module missing`，exit 2 |
| GREEN | `evidence/rc-reviewer/green-test-output.txt` | `R54-REVIEWER-SUMMARY failures=0 total=56`，exit 0 |

与恢复直接相关的用例（9 + 5 项）：

- `RC-6-resumed` / `RC-6-existing-count` / `RC-6-resume-point`
- `RC-6-resume-started-event` / `RC-6-resume-event-fields`
- `RC-6-dedup-skip` / `RC-6-no-overwrite` / `RC-6-raw-jsonl-retained` / `RC-6-checkpoint-kept`
- `CHECKPOINT-no-temp-left` / `CHECKPOINT-valid-json` / `CHECKPOINT-failed-write-detected`
  / `CHECKPOINT-previous-intact` / `CHECKPOINT-no-partial-file`

## 五、配套的终态与巡检（恢复的前提）

没有终态记录就无法判断「该不该恢复」，因此同时补齐：

| 能力 | 实现 | 实测 |
|---|---|---|
| 进程终态 | `Write-R54ReviewerExit` 校验五种终态并落盘 | `RC-4-exit-record`、`RC-5-exit-record` |
| 区分模型失败/进程退出 | `llmFailureRecorded` + `processExitRecorded` 两字段 | `RC-5-llm-cause-not-guessed`（`llmCauseKnown=false`） |
| 进程消失 | `Watch-R54ReviewerProcess` → `PROCESS_LOST` | `RC-5-process-lost` |
| 输出冻结 | 同上 → `OUTPUT_FROZEN` | `FROZEN-detected`、`FROZEN-event` |
| 证据不足如实标注 | `evidenceStatus=INSUFFICIENT_EVIDENCE` | `RC-5-evidence-insufficient` |

## 六、判定

| 验收项 | 判定 | 依据 |
|---|---|---|
| Reviewer 进程终态记录 | PASS | `RC-4-exit-record`、`RC-5-exit-record` |
| 有界可配重试 + 错误分类 | PASS | RC-4 组 + 6 类分类用例 |
| 预配置降级、切换有界、留全量事件 | PASS | RC-7 / RC-7b |
| 增量 findings + 原子 checkpoint | PASS | RC-6 组 + CHECKPOINT 组 |
| findingId 去重不覆盖 | PASS | `RC-6-dedup-skip`、`RC-6-no-overwrite` |
| `RESUME_STARTED` 落盘 | PASS | `RC-6-resume-started-event`、`RC-6-resume-event-fields` |
| 原始 JSONL 保留 | PASS | `RC-6-raw-jsonl-retained` |
| 巡检覆盖进程/输出（非仅 400 s 轮询） | PASS | `PROCESS_LOST` / `OUTPUT_FROZEN` 双通道 |

## 七、遗留

1. 恢复以「run 目录」为粒度，不支持跨目录/跨机器迁移；`reviewer.run.json` 内是绝对路径。
2. `RESUME_STARTED` 不校验「崩溃前未闭合的 step」是否已正确处理，只记录 `checkpointPresent`；
   若崩溃发生在 step 中途，续跑需要上层显式决定是否重做该 step。本轮未做该自动决策。
3. 去重只按 `findingId`；同一事实若换了 ID 仍会重复记录，需上层保证 ID 语义稳定。
4. 巡检仍是外部观察者，不是内核级回收；拿不到证据时返回 `INSUFFICIENT_EVIDENCE`，不冒充已收敛。
