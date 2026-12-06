# RUNTIME-53 父子会话挂起现场与处置记录

**记录性质：** 现场保护 + 处置过程记录（**不为 BUG-R53-001 修复背书**，不重跑主线）
**记录时间：** 2026-12-05 21:5x（Asia/Shanghai）
**现场目录：** `runtime-001/rounds/RUNTIME-53/evidence/20261205T132147Z-parent-child-hang/`
**关联登记：** `BUG-R53-001_登记.md`

---

## 1. 现场是什么

R53 主线交付物落盘后，Main 为了完成「独立 Reviewer 复核」这一步，用 `workflow` 工具派生了一个**子会话**（continuable subagent）。该子会话在执行复核时停摆，父会话就一直等。

结果：**父会话 177.3 分钟没有推进，子会话第 49 步 35.9 分钟没有关闭，两边都只有人工介入才停下。**

这并不是"模型慢"，而是运行期确实存在两个相互放大的缺陷（见 `BUG-R53-001_登记.md`）。

---

## 2. 现场保护动作（做了什么、没做什么）

### 2.1 做了

| 动作 | 说明 |
|---|---|
| 复制原始会话字节 | 父/子会话的 `session.v4.jsonl.zstd` **逐字节复制**到现场目录 `raw/`，不改源文件 |
| 复制会话状态缓存 | 父/子 `projcache` JSON 原样复制到 `raw/`，保留 `turnBoundary` / `openStep` / `pendingCalls` / `llmRetry` / `subagent` 计数 |
| 三次状态采样 | 间隔 10 s 采样三次，比较原始字节哈希与会话计数器，判定现场是否仍在推进 |
| 进程快照 | `Get-CimInstance Win32_Process` 全量快照 + 结论（是否还有残留 headless Worker） |
| 生成 SHA256SUMS | 对现场目录全部文件生成哈希清单 |

### 2.2 明确没做（遵守通知第三条）

| 禁止事项 | 实际 |
|---|---|
| 覆盖原始现场 | **未覆盖**。源会话文件只读复制，`raw/` 内的副本与源字节一致 |
| 把周期性落盘误认为"仍在推进" | **未误认**。判定用"原始字节哈希 + 会话计数器"三重比对，`stateIsStatic = true` |
| 未经授权强杀系统进程 | **未强杀**。采集时已无 headless Worker 存活（`headlessWorkersAlive = 0`），无进程可杀 |
| 重置/删除/重生成 R53 任务目录与证据 | **未做**。既有 `evidence/20261205T075325Z/**` 与 5 个报告全程未改 |

---

## 3. 三次采样结论（现场是否还在动）

```text
sampleCount     = 3
intervalSeconds = 10
differingFields = []
stateIsStatic   = true
```

三次采样中：

- 父会话 `session.v4.jsonl.zstd` 的 SHA256 与字节数**完全一致**；
- 子会话同文件**完全一致**；
- 两会话 `projcache` 的 SHA256**完全一致**；
- `turnBoundary.seq`、`openStep`、`pendingCalls`、`llmRetry` 计数**逐项一致**。

**含义：** 现场是**冻结**的，不是"还在慢慢跑"。截至采集时刻，父子两侧都没有任何新的落盘推进。

### 3.1 关于进程快照里的 `DeepSeek Harness` 进程（防误读）

`snapshots/process-snapshot.txt` 里有 `DeepSeek Harness.exe pid 10904`（21:21:46）与 `powershell.exe pid 31924`。**它们不是 R53 的 Worker**，而是**采集现场这次动作自身的**父进程链：

```text
26076 (DSH 主进程)
  └─ 10904 DeepSeek Harness.exe  → runner.js -- powershell.exe
       └─ 31924 powershell.exe   → & 'F:\DSH\tmp\r53-hang-raw\freeze-site.ps1'
```

`process-snapshot.json` 中 pid 10904 的 `CommandLine` 明确写着这段 `freeze-site.ps1` 调用。因此 `process-verdict.json` 的 `headlessWorkersAlive = 0` 判定成立：**快照中没有任何带 `headless` 参数的 R53 Worker**，会话日志里 TASK-01/TASK-02 的 Worker pid（21640 / 31180）也均不在快照中。

> 若后续复核只看 `.txt` 表而没看 `.json` 的 `CommandLine`，容易把采集器自身误认成残留 Worker。此处显式澄清，避免把观察误差记成"残留进程"。

---

## 4. 采集时刻的状态（用于判断"挂在哪"）

| 会话 | turnBoundary | approvalState | 说明 |
|---|---|---|---|
| 父 `c6325b90` | `lastStepBoundary = end`，`lastTurn = 2`，`turnOpen = false` | `policy = never` | 父会话在人工中止后已闭合，turn 2 正常 `completed` |
| 子 `7f88b88b` | `lastStepBoundary = end`，`lastTurn = 1`，`turnOpen = false` | `policy = never` | 子会话 `turn/end reason = aborted/parent`，随父中止而闭合 |

> 说明：采集发生在**人工中止之后**，因此 `turnOpen = false` 是中止的结果，不是挂起期间的状态。挂起期间的真实状态只能从会话日志的时间线还原（见 §5）。

---

## 5. 从原始字节还原的挂起时间线

| UTC 时间 | 会话 | 事件 | 说明 |
|---|---|---|---|
| 09:47:50.831 | 父 | `workflow/run-start`（`runId f1fa0965…`） | 派生动作开始 |
| 09:47:51.500 | 父 | `agent-start`（`childId 7f88b88b…`） | **父开始等待子** |
| 09:47:51.492 | 子 | `turn/start`（turn 1） | 子会话启动 |
| 09:47 → 12:09 | 子 | step 1 → step 48 正常推进 | 子会话在做真实工作（含多次 429 重试） |
| 12:09:14.582 | 子 | `step/start`（step 49） | **进入最后一步** |
| 12:17:59 → 12:38:20 | 子 | 5 次 `llm/retry`（`mode: always`） | 全为空闲超时 / 429 / 请求超时 |
| 09:47:51 → 12:16:29 | 父 | **零记录**（8 918 s 静默） | 父会话完全无可观察状态 |
| 12:16:29.105 | 父 | 人工催促被排入 `next-turn` | **未打断等待** |
| 12:16:31.349 | 父 | 催促改排 `next-step` | 仍未打断 |
| 12:38 → 12:45 | 子 | 仍在重试（retry 5 之后无新的 `llm/retry`） | 停摆在 step 49 内 |
| **12:45:06.942** | 子 | `turn/end reason = aborted/parent` | 子随父中止 |
| **12:45:07.044** | 父 | `agent-end outcome = cancelled` | **父结束等待（仅因人工中止）** |
| 12:45:07.052 | 父 | `turn/end reason = aborted/user` | 父会话 turn 1 被人工中止 |
| 12:45:17 → 12:47:47 | 父 | turn 2（用户追问后正常完成） | 说明会话本身没坏，是等待没超时 |

**父等待总时长：** 10 635.5 s = **177.3 分钟**。
**子最后一步时长：** 2 152.4 s = **35.9 分钟**，且**只在父中止后才结束**。

---

## 6. 处置过程（是否执行了"停止挂起子会话"）

### 6.1 实际情况

通知第五条允许「可在 DSH 界面停止挂起的子会话，观察父 pending 是否正常返回」。**本次处置的实际情况是：**

> **人工中止由用户在 DSH 界面完成，不是本记录执行。** 记录时刻（21:2x）父/子两会话**均已闭合**（父 turn 2 `completed`，子 turn 1 `aborted/parent`）。

### 6.2 可观察的处置结果

| 观察项 | 结果 | 判定 |
|---|---|---|
| 父 pending 是否在子被中止后返回 | **是**。子 `turn/end` @ `12:45:06.942`，父 `agent-end` @ `12:45:07.044`，间隔 **102 ms** | 中止→返回链路有效，延迟 0.1 s 量级 |
| 返回的是"成功结果"还是"失败结果" | **失败**。`outcome = cancelled`，`stopReason = cancelled`，父 `tool/result` 为 `isError=true`（"workflow run was cancelled"） | 返回语义正确 |
| 父会话是否因此可继续 | **是**。父 turn 1 中止后，turn 2 正常 `completed` | 会话未损坏 |
| 子会话是否留下半成品报告 | **是**（关键）。子会话在 step 49 的 `assistant/message` 中断于 reasoning 阶段，**未产出** `RUNTIME-53_独立复核报告.md` | 复核任务**未完成** |
| 子会话是否曾写过被审查对象 | **无证据显示**。子会话日志中无 `write` / `edit` 指向 `review-package/` 的记录 | 未污染被审查对象（待独立复核确认） |

### 6.3 未做且不应做的事

- **未**为"验证 pending 返回"而再构造一次挂起（会重跑主线，违反通知）；
- **未**强杀任何系统进程；
- **未**通过新根会话去"续跑"那个子会话（子会话已 `aborted/parent`，续跑等于重做复核）。

---

## 7. 现场证据清单（含 SHA256）

| 文件 | 字节 | SHA256 |
|---|---|---|
| `raw/parent-c6325b90.session.v4.jsonl.zstd` | 1 385 957 | `544F69868D426E063287BA7CEE10F31F290FA9032A143AEB68A1F152CBA819F3` |
| `raw/child-7f88b88b.session.v4.jsonl.zstd` | 1 288 754 | `803C586617EF2BEF530B904BC503C4DF9175832927E434F57BB27F64D4483DCD` |
| `raw/parent-c6325b90.projcache.json` | 130 135 | `D0EA40B0EEB8E2CA8B44327D474566CD3A6E673226F73DD2DBE2619B53BB21DE` |
| `raw/child-7f88b88b.projcache.json` | 45 939 | `242D899C1F88A1424F3ACB4DECF961DE68E6B0F00827BAD92EEDEF8EEB27556F` |
| `samples/sample-1..3.json` | 各 3 398 | 见目录内 `SHA256SUMS` |
| `samples/sample-verdict.json` | 355 | 见目录内 `SHA256SUMS` |
| `snapshots/process-snapshot.json` | 7 741 | 见目录内 `SHA256SUMS` |
| `snapshots/process-verdict.json` | 393 | 见目录内 `SHA256SUMS` |

**说明：** 原始会话字节（`.zstd`）是**唯一真源**；`samples/` 与 `snapshots/` 是对它的**派生观察**，不替代原始字节。任何人复核本缺陷都应先解压 `raw/` 再判断，不得只读 `samples/`。

---

## 8. 恢复路径（按通知第三条执行）

通知要求：如果父会话仍然挂起，不得无限等待；保留现场后，通过**新根会话**恢复后续工作。

**实际执行：**

1. 现场已冻结（§2.1）；
2. 父/子均已闭合，不存在"仍然挂起"的会话需要处理；
3. 后续工作（独立 Reviewer 复核）**通过新根会话执行**，不使用被中止的子会话，也不在当前会话里继续等待；
4. 主线（TASK-01 / TASK-02 证据链）**未重跑**。

---

## 9. 本记录不主张的事

- **不主张** BUG-R53-001 已修复；
- **不主张** 父侧 deadline 或子侧 stalled 检测已存在（实测均不存在）；
- **不主张** "重试耗尽"分支已被复现（当前策略 `always` 下不可达）；
- **不主张** 本次挂起是模型通道单方面故障——通道 429/超时是**触发条件**，非收敛机制的缺失才是**缺陷本体**。

---

**记录结束。**
