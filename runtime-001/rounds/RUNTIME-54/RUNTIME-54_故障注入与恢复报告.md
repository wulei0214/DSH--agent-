# RUNTIME-54 故障注入与恢复报告（TASK-05）

## 一、方法

1. **先确定性注入**：RC-1..RC-10 全部先用注入时钟/注入脚本块做确定性复现，秒级完成、可重复。
2. **保留修复前失败证据**：每个 RC 都并列「修复前失败事实」与「修复后通过证据」，历史失败不删除、不改写。
3. **同一输入、同一判据重测**：修复后重跑同一套断言，判据不变，只允许结论变化。
4. **不删除失败用例**：全部失败用例保留在测试文件中。
5. **最后只做一次短时真实模型集成验证**：控制成本。

## 二、修复前失败证据（保留，不隐藏）

| 编号 | 修复前失败证据 | 来源 |
|---|---|---|
| RC-1 | 父会话 await 子会话 10 635.5 s 无 deadline，期间零记录 | `RUNTIME-53/BUG-R53-001_登记.md` |
| RC-2 | 重试策略 `mode: always`，无上限，不存在耗尽收敛点 | 同上 |
| RC-3 | 无总 deadline 配置项 | 同上 |
| RC-4 | 四次 Reviewer 运行（73/443/3/13 行）均无终态记录 | `BUG-R53-002_登记.md` + `evidence/BUG-R53-002-original/`（29 文件，哈希全对） |
| RC-5 | Reviewer 进程消失后无 `reviewer.exit.json` | 同上 |
| RC-6 | 崩溃后无 checkpoint、无 findings，只能整轮重跑 | 同上 |
| RC-7 | 第 4 次运行靠**人工改配置**切模型，非自动降级 | 同上 |
| RC-8 | `r53-main.ps1:472` 用 `-not $injected` 无条件 REJECTED；且该次无 final、无 COMPLETE 自报 | `RUNTIME-53_报告勘误记录.md` E3 |
| RC-9 | 同一次运行无法同时给出 ACCEPTED 与 REJECTED 两条真实路径 | R53 独立复核 |
| RC-10 | 0/31 `evidencePath` 可解析；182 行仅 145 唯一 eventId；SHA256SUMS 236 条仅 12 可解析 | `RUNTIME-53_报告勘误记录.md` E4/E8b |

## 三、修复后回归结果（RC-1..RC-10）

机器可读全表：`evidence/RC-TABLE.json`；日志：`evidence/rc-table.log`。

```
RC table: PASS=10 FAIL=0 INSUFFICIENT=0 NA=0
```

| 编号 | 项目 | 判定 | 证据来源 | 证据路径 |
|---|---|---|---|---|
| RC-1 | 子会话永不响应时父侧有界收敛 | PASS | 确定性 + 真实进程 | `evidence/rc-lifecycle/green-test-output.txt`、`evidence/integration-real/cancel-log-killed.json` |
| RC-2 | 重试有限且耗尽有终态 | PASS | 确定性 | `evidence/rc-lifecycle/green-test-output.txt` |
| RC-3 | 父侧总 deadline 硬收敛 | PASS | 确定性 + 真实进程 | 同上、`evidence/integration-real/integration-summary.json` |
| RC-4 | Reviewer 连续失败落终态 | PASS | 确定性 | `evidence/rc-reviewer/green-test-output.txt` |
| RC-5 | 进程死亡被记录、不臆测原因 | PASS | 确定性 + 真实短命进程 | 同上 |
| RC-6 | 断点恢复不重复不覆盖 | PASS | 确定性 | 同上 |
| RC-7 | 自动降级预配置有界留痕 | PASS | 确定性 | 同上 |
| RC-8 | COMPLETE 但交付不合格 → REJECTED | PASS | **真实模型** | `evidence/task03-real/rejected/` |
| RC-9 | COMPLETE 且交付合格 → ACCEPTED | PASS | **真实模型** | `evidence/task03-real/accepted/` |
| RC-10 | 事件流与证据归档可独立核验 | PASS | 确定性 | `evidence/rc-evidence/green-test-output.txt` |

## 四、确定性注入清单（故障类型 → 注入手段 → 断言）

| 故障 | 注入手段 | 关键断言 |
|---|---|---|
| 子进程永不响应 | 真实子进程无输出 / 注入时钟跨越阈值 | 判 `STALLED`，父结果 `failureReason` 含阈值；不无界等待 |
| 重试耗尽 | 注入恒定失败的 `AttemptScript` | 尝试次数 == `MaxRetries`；写 `FAILED`；事件数匹配 |
| 父 deadline 到点 | 注入时钟跳跃 | 返回 `TIMED_OUT`；`elapsed` ≥ deadline；父结果落盘 |
| 长时间 token 推进误判 | 按 `token` 事件持续推进 | `stalled=false`，不误判 |
| 心跳冒充推进 | 只发 `heartbeat` | `LastProgressUtc` 不动，`HeartbeatUtc` 动 |
| LLM 各类错误 | 构造 429/超时/503/空响应/ECONNRESET/未知异常 | 分类落到 6 个固定值 |
| 降级触发 | 连续 N 次同模型失败 | 一条 `MODEL_SWITCH`，含 from/to/trigger/switchesUsed |
| 降级越界 | `MaxSwitches=2` / 无备选 / `MaxRetries=0` | 构造时抛错 |
| Reviewer 进程死亡 | 真实短命进程（`ping`）被杀 | `PROCESS_LOST` + `INSUFFICIENT_EVIDENCE` |
| 输出冻结 | 本进程在但 JSONL 不增长 | `OUTPUT_FROZEN` |
| checkpoint 写失败 | 目标路径设为「文件下的子目录」 | 写失败被感知；旧 checkpoint 字节不变；无残留 tmp |
| finding 重放 | 用已存在的 `findingId` 再写 | `written=false reason=duplicate`，原判定不被改写 |
| 事件 ID 重复 | 在流里复制一条既有事件 | 校验器判 FAIL（`duplicates=1`） |
| 缺最终记录 | 过滤掉 `EVENT_STREAM_FINALIZED` | 校验器判 FAIL |
| 证据路径失效 | 目录改名 / 引用不存在文件 | 改名后 `MAPPING` 成功；不存在的判 `UNRESOLVED` |
| 包被篡改/漏列/缺文件 | 改内容、加未登记文件、删文件 | 一致性校验逐项 FAIL |
| 锚缺失 | 指向不存在的 anchor | `INSUFFICIENT_EVIDENCE`，整体 ≠ PASS |

## 五、真实模型集成验证（仅 1 次调用）

证据：`evidence/integration-real/`，脚本 `impl/run-integration-real.ps1`。

```
R54-INTEGRATION-SUMMARY failures=0 total=9 modelCalls=1
```

| 用例 | 结果 |
|---|---|
| 真实 DSH headless 进程启动 | `pid=28556` |
| 真实 Worker 正常完成 | `workerStatus=COMPLETED`，elapsed 9 s（deadline 240 s 未触发） |
| Main 可读持久化状态 | `status=COMPLETED`、`terminalReason=workerFinalStatus=COMPLETE` |
| Worker 确实产出 final | 8 帧，`final={"status":"COMPLETE","probe":"integration"}` |
| 真实进程被强杀后收敛 | `workerStatus=STALLED`，`no observable progress for 5.2s (threshold 5s)` |
| 取消传播字段 | `parentCancelUtc=2026-12-06T10:15:22.3974869Z`，`evidenceStatus=OBSERVED` |
| 不无界等待 | elapsed 9 s / 4.5 s，远小于上限 |

## 六、成本控制说明

按要求「不要求 R54 每个 TASK 都启动一次真实模型」：

- TASK-01 / TASK-02 / TASK-04 全部使用确定性注入，**零真实模型调用**；
- TASK-03 需要真实 Worker 证明状态分离，共 2 次真实调用（A/B 各 1 次，另有 2 次路由探测失败，均如实记录在 `evidence/task03-real/`）；
- TASK-05 收尾集成验证 1 次真实调用。

合计真实模型会话数：3 次有效 + 2 次探测（失败，已记录原因：`NO_ADAPTER` 与 503 `provider_unavailable`）。

## 七、本轮修掉的真实现缺陷（注入过程中暴露）

这些不是测试写错，而是实现或脚本的真实问题，全部已修并回归：

1. `Wait-R54Child` 在 `ProgressProbe` 无返回值时把 tracker 冲成 `$null` → 加返回值判定。
2. 真实集成里「进程退出」被一律当成任务失败 → 改为先读 Worker final 的 status，避免把真实 `COMPLETE` 记成 `FAILED`。
3. 进度计数器放在脚本作用域，`&` 调用后不可见 → 改用引用类型 hashtable 共享。
4. 读子进程 stdout 撞独占锁 → 用 `FileShare.ReadWrite` 打开。
5. `Get-R54FindingIds` 返回值被管道展开 → 一元逗号返回。
6. `Write-R54ReviewerExit` 返回值泄漏进调用方输出 → 调用处 `$null =` 抑制。
7. RC 表生成用 `ConvertTo-Json -Depth 8` 导致近 300 KB 且耗时爆炸（实测数分钟不返回）→ 改 `-Depth 4`。
8. RC 表路径判定基准用错（`$RoundRoot` 应为 `$ev`）导致 RC-8/RC-9 误判 FAIL → 已修正并复核。

## 八、判定与遗留

**判定：TASK-05 PASS。** RC-1..RC-10 全项 PASS（10/10），每项都有修复前失败证据与修复后通过证据并列，集成验证 1 次真实调用 9/9 通过。

遗留：

1. 真实模型验证只覆盖「正常完成」与「进程被杀」两种，未在真实上游 429/超时下跑完整降级链路（该链路由确定性用例覆盖）。
2. 未做小时级浸泡；上限行为由注入时钟 + 真实短进程共同覆盖。
3. 两次路由探测失败说明 headless profile 的 provider 集合与桌面 profile 不同（headless 无 `tengxun`），
   这是环境事实，已记录在基线记录中，不是本轮缺陷。
