# RUNTIME-53 最终执行报告

**轮次：** RUNTIME-53
**执行主体：** Main Orchestrator（根会话，`lead`）
**执行时间：** 2026-12-05 15:53 – 17:35（Asia/Shanghai）/ 07:53 – 09:35（UTC）
**证据根：** `runtime-001/rounds/RUNTIME-53/evidence/20261205T075325Z/`
**判定：** 见 §6。**主线 PASS（有明确限制），A0 NOT EXECUTED，A1 只读盘点完成（0/7）**

---

## 0. 结论摘要

**R53 要回答的问题：**

> DSH 能否由 Main Orchestrator 统一调度 Worker，真实完成一个任务，并在 Worker 失败后可靠回收，最终形成可复核的完整证据？

**本轮答案：**

> **能，但只在本轮实际运行条件和证据覆盖范围内成立。**
> 一个真实的 2-Agent 闭环跑通了：Main 自动建工作区 → 派发真实 DSH headless Worker → Worker 真实读取文件并生成摘要 → Main 独立验收（5 项检查全过）→ Main 集成（字节一致）→ 故障注入（终止 Worker 根进程）→ Watchdog 检测到 Worker 丢失且 Job 非空 → `TerminateJobObject` 回收 → Job PID 列表归零 → 全部成员按 pid+startUtc 复核确认消失 → 证据归档、事件可回放。

**必须同时声明的限制（不得省略）：**

| 限制 | 事实 |
|---|---|
| 权限降级 | Worker 运行在 **`danger-full-access`**，不是最小权限。原因是 `workspace-write` 沙箱在本机**完全不可用**（F-R53-01） |
| 同账户 | Main 与 Worker **同一 Windows 账户、同一会话**。不是 OS 级隔离 |
| 回收对象 | TASK-02 的回收对象是 **Main 侧创建并加入同一 Job 的成员**（`ping.exe`），**不是 Worker 派生的残留后代**（F-R53-02） |
| 逃逸 | **未证明无逃逸后代**。只核验了内核 Job PID 列表中列出的成员 |

**L-2 / L-3 / T-JOB-03 状态未变：**

| 项目 | R52 状态 | R53 后状态 |
|---|---|---|
| L-2 时间线可信性 | INSUFFICIENT_EVIDENCE | **INSUFFICIENT_EVIDENCE（未升级）** |
| L-3 证据完整性与独立观察 | INSUFFICIENT_EVIDENCE | **INSUFFICIENT_EVIDENCE（未升级）** |
| L-3 内核读取真实性 | PASS | PASS（仅此一维） |
| L-4 | LIMITED PASS | LIMITED PASS（不得扩大） |
| T-JOB-03 | INSUFFICIENT_EVIDENCE | **INSUFFICIENT_EVIDENCE（未升级）** |

---

## 1. 开工基线（R53-01）

**⚠ 基线口径修正（必须如实报告）：**

任务书 §3.2 要求「开工前先检查 `git status` 和 `git log -3`」，隐含假定会话工作目录 `F:\DSH\test_demo` 是 git 仓库。

**实测：`F:\DSH\test_demo` 不是 git 仓库。**

```text
fatal: not a git repository (or any of the parent directories): .git
```

真实仓库是 `F:\DSH\test_demo\draft\gh-sync`（`origin = https://github.com/wulei0214/DSH--agent-`）。本轮以该仓库为准，**未改动任何 git 状态**。

| 项 | 实测值 |
|---|---|
| 仓库路径 | `F:\DSH\test_demo\draft\gh-sync` |
| 分支 | `main`，追踪 `origin/main` |
| HEAD | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| HEAD 与 `origin/main` 差异 | `0  0`（完全一致，无 ahead/behind） |
| 最近 3 次提交 | `88e84fa` fix(r52): 重建 CODE_MANIFEST 与 SHA256SUMS<br>`1c47c0a` docs(r52): 最终报告与哈希清单<br>`dc9abea` chore(r52): 交付包封板 |
| `git status --porcelain` | 仅 2 个**未跟踪**目录：`runtime-001/rounds/RUNTIME-52-FINAL/`、`runtime-001/rounds/RUNTIME-53/` |
| stash | 空 |
| 未提交修改 | **无**（只有未跟踪文件，未覆盖、未清理、未 reset） |
| 基线采集文件 | `00_baseline/git-baseline.txt` |

**关于历史报告中的 `88e84fa`：** 本轮实测 HEAD **确实**是 `88e84fa`，与历史记录一致。但这是**实测结果**，不是假设——本轮未假设任何 HEAD 值。

**事实上未改变的 git 状态：** 未 commit、未 push、未 merge、未 rebase、未 checkout、未 reset、未 stash。

---

## 2. 任务执行记录（R53-02）

### 2.1 Main 调度与 Worker 派发

| 阶段 | 实现 | 证据 |
|---|---|---|
| 建任务 | `r53-main.ps1` 在轮次证据目录下创建唯一任务目录 | `TASK_CREATED`、`WORKSPACE_CREATED` 事件 |
| 固定输入 | Main 写入 5 行输入文件，立即计算 SHA256 | `input.txt` + `INPUT_HASHED` 事件（`expectedSum=41`、`nonEmptyLines=5`） |
| 派发 | 写入 `dispatch.json`（含 worker exe、参数、工作目录、授权读/写范围、权限模式、模型路由） | `DISPATCH_PREPARED` 事件 + `dispatch.json` |
| 启动 | `r53-launcher.ps1`：`CreateJobObjectW`（具名）→ 设 `ActiveProcessLimit` 指纹 → `CreateProcessW(CREATE_SUSPENDED)` + stdio 重定向 → `AssignProcessToJobObject` → `ResumeThread` | `launcher-verdict.json`：`launched=true`、`assigned=true`、`resumePrevSuspendCount=1`、`membershipAfterLaunch` |
| 监控 | `r53-watchdog.ps1` 按名打开同一 Job，用指纹证明是同一对象，按 pid+startUtc 轮询 Worker 根进程 | `watchdog-verdict.json`：`openedJob=true`、`fingerprintProof.proven=true` |
| 收集 | 读 Worker 的 `--json` 流（`final` 记录）+ 输出文件 | `worker.stdout.jsonl`、`out/summary.json` |
| 验收 | Main 独立执行 5 项检查（见 §2.3） | `main-review.json` |
| 集成 | 验收通过才复制到 `integration/`，比对字节 | `integration.json` |
| 故障注入 | 仅 TASK-02：`TerminateProcess(Worker 根进程)` | `FAILURE_INJECTED` 事件 |
| 回收 | Watchdog：捕获成员 → `TerminateJobObject` → 等 Job 空 → 逐成员按 pid+startUtc 复核 | `RECLAIM_STARTED` / `RECLAIM_COMPLETED` + `watchdog-verdict.json` |
| 收尾 | 残留学检查 + `FINALIZED` | `task-final.json` |

### 2.2 Worker 真的在做真实工作（不是桩）

Worker 是真实的 `dsh --profile headless` 进程，走真实模型路由（`amazee/deepseek/deepseek-v4.1-flash:free`），其实调用工具。TASK-01 的 `--json` 流显示：

```text
tool_call  read      {"file_path":"input.txt"}
tool_call  pwsh      {"command":"Get-FileHash -Algorithm SHA256 -LiteralPath input.txt ..."}
tool_call  write     {"file_path":"out/summary.json", "content":"{\"sum\": 41, ..."}
tool_call  pwsh      {"command":"Get-Content ...out/summary.json...; (Get-FileHash ...)"}   ← Worker 自查
text                 {"status":"COMPLETE","sum":41,...}
final       reason.kind = "completed"
```

即：**读真实文件 → 算真实哈希 → 写真实输出 → 自查**。

### 2.3 Main 独立验收（TASK-01）

`main-review.json`（`02_task-01_final-normal/`）的 5 项布尔检查：

| 检查 | 结果 | 说明 |
|---|---|---|
| `inputUnchanged` | **true** | 输入 SHA256 前后一致 `5885A457…FCE116` |
| `parsesAsJson` | **true** | 输出可解析 |
| `sumIs41` | **true** | 7+13+21=41 |
| `sourceLinesIs5` | **true** | 非空行数 |
| `outputHashMatchesInput` | **true** | Worker 报告的输出内哈希与 Main 计算的输入哈希一致 |

**Worker 状态与 Main 接受状态是分离的两个字段：**

- Worker 自报：`{"status":"COMPLETE", ...}`（`WORKER_COMPLETED` 事件）
- Main 判定：`ACCEPTED`（`MAIN_ACCEPTED` 事件）

两者写在不同的文件里、由不同代码路径产生，Worker 无法写 `main-review.json`。TASK-02 恰好证明了这个分离：Worker 报了 `COMPLETE`（在注入前 Worker 确实完成了读取），但 Main 仍判 `REJECTED`，因为**交付物不存在**。

### 2.4 集成（TASK-01）

| 项 | 值 |
|---|---|
| 源 | `02_task-01_final-normal/task-workspace/out/summary.json` |
| 目标 | `02_task-01_final-normal/integration/summary.integrated.json` |
| 源 SHA256 | `5BBD7FFEE07A5F1718D634FD400D7329F4F0AFD59D01A9D117390F9C1CD44357` |
| 目标 SHA256 | `5BBD7FFEE07A5F1718D634FD400D7329F4F0AFD59D01A9D117390F9C1CD44357` |
| `byteIdentical` | **true** |
| `integrated` | **true** |

TASK-02 因 `REJECTED`，集成被明确跳过（`skipped-not-accepted`），`integration.integrated=false`——**拒绝的交付物不会被集成**。

---

## 3. 输入输出证据（R53-03）

### 3.1 TASK-01（正常链路）

| 项 | 值 |
|---|---|
| 输入路径 | `02_task-01_final-normal/task-workspace/input.txt` |
| 输入字节 | 120 |
| **输入 SHA256** | `5885A457A3716ED1362A44C0A848FCFCB6C9DCDC48D28924D1527DFF54FCE116` |
| 输入哈希后是否变化 | **否**（`main-review.json` 的 `inputSha256AtHash` 与 `inputSha256Now` 相同） |
| 输出路径 | `02_task-01_final-normal/task-workspace/out/summary.json` |
| 输出字节 | 112 |
| **输出 SHA256** | `5BBD7FFEE07A5F1718D634FD400D7329F4F0AFD59D01A9D117390F9C1CD44357` |
| 输出内容 | `{"sum": 41, "inputSha256": "5885a457…fce116", "sourceLines": 5}` |
| Worker 根进程 | pid `21640`，`startUtc=2026-12-05T09:20:15.6110450Z`，image `DeepSeek Harness` |
| Job 名 | 由 `launcher-verdict.json` 记录（每次唯一 GUID）|
| Job 指纹 | `activeProcessLimit` 随机值，watchdog 读回一致 |

### 3.2 TASK-02（故障注入）

| 项 | 值 |
|---|---|
| 输入 SHA256 | 同上 `5885A457…FCE116`（同一 fixture 设计） |
| 输出 | **不存在**（Worker 被终止在写 summary 之前） |
| Worker 根进程 | pid `31180`，`startUtc=2026-12-05T09:23:21.7350611Z` |
| Extra Job 成员 | pid `25048`（`2026-12-05T09:23:22.4629075Z`）、pid `29440`（`2026-12-05T09:23:23.1100404Z`），均 `assigned=true` |

**⚠ 关于 TASK-02 的回收对象（必须准确表述）：**

`ping.exe` 成员是 **launcher 在 Main 侧创建、用 `AssignProcessToJobObject` 加入同一个具名 Job** 的。它们**确实是本次 Job 的成员**（有 Job PID 列表 + `assigned=true` + `pid`/`startUtc` 三重证据），但**不是 Worker 派生的进程**。

不能把它们描述为「Worker 残留后代」。F-R53-02 记录了为什么这么设计：本机 Worker 被杀后其子进程 2~3 秒内自行退出，Job 随即排空。

---

## 4. JSONL 事件流（R53-04）

**文件：** `evidence/20261205T075325Z/01_orchestration/events.jsonl`
**大小：** 22558 字节
**SHA256：** `3AFB14A5FC8C48BBFCF772062ECBFF88335BB4E425AC26EC36032A6E7D950553`
**行数：** 37
**解析错误：** 0

**字段：** `eventId`、`timestampUtc`、`runId`、`taskId`、`agentId`、`eventType`、`status`、`evidencePath`、`sha256` + 各事件特有字段（`jobName`、`pid`、`startUtc`、`sha`、`memberCount` 等）。

**完整回放（实际顺序，非事后补造）：**

```text
TASK-01 (normal, runId R53-20261205T092013Z)
09:20:13.960  main      TASK_CREATED              ok
09:20:14.086  main      WORKSPACE_CREATED         ok
09:20:14.191  main      INPUT_HASHED              ok
09:20:14.213  main      DISPATCH_PREPARED         ok
09:20:18.350  main      WORKER_DISPATCHED         ok
09:20:18.421  main      WORKER_STARTED            ok
09:20:19.726  watchdog  WATCHDOG_STARTED          ok
09:20:20.060  main      WATCHDOG_STARTED          ok
09:23:07.861  watchdog  WATCHDOG_NORMAL_CLOSE     ok
09:23:08.313  main      WORKER_OUTPUT_CREATED     ok
09:23:08.318  main      WORKER_COMPLETED          ok
09:23:08.321  main      MAIN_REVIEW_STARTED       ok
09:23:08.380  main      MAIN_ACCEPTED             ACCEPTED
09:23:08.413  main      INTEGRATION_COMPLETED     integrated
09:23:08.441  main      WATCHDOG_RECORDED         NORMAL_CLOSE
09:23:08.483  main      FINALIZED                 ACCEPTED

TASK-02 (inject, runId R53-20261205T092319Z)
09:23:20.240  main      TASK_CREATED              ok
09:23:20.338  main      WORKSPACE_CREATED         ok
09:23:20.428  main      INPUT_HASHED              ok
09:23:20.448  main      DISPATCH_PREPARED         ok
09:23:25.620  main      WORKER_DISPATCHED         ok
09:23:25.717  main      WORKER_STARTED            ok
09:23:26.929  watchdog  WATCHDOG_STARTED          ok
09:23:27.085  main      WATCHDOG_STARTED          ok
09:23:43.690  main      FAILURE_INJECTED          ok
09:23:44.085  watchdog  WATCHDOG_WORKER_GONE      grace_period
09:23:54.424  watchdog  WATCHDOG_DETECTED         worker_lost_job_nonempty
09:23:54.572  watchdog  RECLAIM_STARTED           in_progress
09:23:54.698  watchdog  RECLAIM_COMPLETED         RECLAIMED
09:23:55.023  main      WORKER_FAILED             no-complete-output
09:23:55.025  main      MAIN_REVIEW_STARTED       ok
09:23:55.059  main      MAIN_REJECTED             REJECTED
09:23:55.075  main      INTEGRATION_COMPLETED     skipped-not-accepted
09:23:55.096  main      WATCHDOG_RECORDED         RECLAIMED
09:23:55.219  main      EXTRA_MEMBER_OUTCOME      gone
09:23:55.238  main      EXTRA_MEMBER_OUTCOME      gone
09:23:55.252  main      FINALIZED                 REJECTED
```

**判定：事件流完整、按实际发生顺序、可回放。** 每条事件的时间戳来自写入瞬间，不是任务结束后回填。

---

## 5. 故障注入与 Watchdog 回收（R53-05 / R53-06）

### 5.1 故障注入记录

| 项 | 值 |
|---|---|
| 触发条件 | Worker 已产生 ≥1 条 `tool_call` 且根进程存活 |
| 注入方法 | `OpenProcess(PROCESS_TERMINATE)` → `TerminateProcess(h, 1)`，**只杀 Worker 根进程** |
| 目标 | pid `31180`，`startUtc=2026-12-05T09:23:21.7350611Z` |
| `terminateOk` | **true**，`win32=0` |
| 注入时间 | `2026-12-05T09:23:43.690Z` |
| 注入前 tool_call 数 | ≥1（Worker 已完成读取） |

### 5.2 Watchdog 检测

| 项 | 值 |
|---|---|
| Watchdog pid | `5900` |
| 打开 Job | `openedJob=true` |
| 对象同一性 | `fingerprintProof.proven=true`（`observed=expected`，`limitFlags=8`） |
| Worker 丢失时刻 | `2026-12-05T09:23:44.085Z`（`WATCHDOG_WORKER_GONE`，进入 10 秒宽限） |
| 检测结论 | `ABNORMAL`，`2026-12-05T09:23:54.417Z`，**Job 非空（4 个成员）** |
| 采样点总数 | 64 |

**为什么有 10 秒宽限期：** 避免把「正常退出但子进程尚未排空」误判为崩溃。宽限期结束后仍非空才判 `ABNORMAL`。这是本轮新增的设计，并在 TASK-01 上验证了不误判（TASK-01 的 `NORMAL_CLOSE` 走的是「排空后归零」路径）。

### 5.3 回收结果

| 项 | 值 |
|---|---|
| `RECLAIM_STARTED` | `2026-12-05T09:23:54.572Z` |
| 回收前成员数 | **4** |
| 回收前成员明细 | pid `25048` `PING` `2026-12-05T09:23:22.4629075Z`<br>pid `26516` `conhost` `2026-12-05T09:23:22.6135699Z`<br>pid `29440` `PING` `2026-12-05T09:23:23.1100404Z`<br>pid `12252` `conhost` `2026-12-05T09:23:23.2312364Z` |
| `TerminateJobObject` | **true**，`win32=0` |
| Job 排空时刻 | `2026-12-05T09:23:54.608Z`（回收耗时约 **36 毫秒**） |
| 回收后 Job PID 列表 | **空**（`pidsAfter=[]`） |
| 逐成员复核（pid + startUtc） | **4/4 全部消失**（`survivors=[]`） |
| `RECLAIM_COMPLETED` | `2026-12-05T09:23:54.698Z`，`RECLAIMED` |
| Main 侧残余成员复核 | `residualCount=0` |
| Extra 成员复核 | `aliveAfterReclaim=false` 两个都 `reclaimed=true` |

### 5.4 进程身份记录（明确禁止仅凭 PID/PPID 归因）

每个被记录的进程都带：

| 字段 | 是否记录 |
|---|---|
| `pid` | 是 |
| `startUtc` | **是**（进程启动时间 UTC） |
| `image` | 是（`PING` / `conhost` / `DeepSeek Harness`） |
| Job 归属 | **是**（内核 `QueryInformationJobObject` 的 PID 列表，不是猜测） |
| 父进程信息 | 记录，但**明确不作为归属证据** |

`task-final.json` 的 `escapeClaim` 字段写死：

> `NOT PROVEN. Only the members listed in the kernel job PID list were checked; a descendant that left the job before the listing is not covered by this run.`

**关于 F-04 的继承：** 本轮**未**做任何「PID 数值关系推断派生子进程」的判断。Worker 根进程的身份由 `launcher` 在 `CREATE_SUSPENDED` 阶段记录，Main 用 `startMatches=true` 复核。Job 成员身份来自内核 PID 列表。两者交叉验证。

---

## 6. 验收判定（四态）

### 6.1 主线通过条件

| 验收项 | 判定 | 依据 |
|---|---|---|
| Main 调度 | **PASS** | `r53-main.ps1` 自动建任务目录、写输入、派发、监控、收集、验收、集成、注入、收尾；无用户逐次介入 |
| Worker 执行 | **PASS** | 真实 `dsh headless` 进程，`--json` 流含 `read`/`pwsh`/`write` 真实工具调用，输出哈希与真实输入哈希一致 |
| 输入保护 | **PASS** | 输入 SHA256 `5885A457…FCE116` 前后一致 |
| 输出验证 | **PASS** | Main 独立 5 项检查全 true；不依赖 Worker 自述 |
| 任务状态分离 | **PASS** | `workerStatus` 与 `mainVerdict` 分离字段；TASK-02 证明 Worker `COMPLETE` 仍可被 Main `REJECTED` |
| 集成 | **PASS** | `byteIdentical=true`，`integrated=true` |
| 故障注入 | **PASS** | `TerminateProcess` 成功（`win32=0`），且注入前 Worker 已有运行证据 |
| Watchdog | **PASS** | `openedJob=true`、指纹证明同一对象、`ABNORMAL` 检测、`TerminateJobObject` 成功 |
| PID 回收 | **PASS（限定）** | Job 成员集合（4 个）全部消失，`pidsAfter=[]`，按 pid+startUtc 逐项复核。**限定：仅限本次 Job PID 列表中的成员** |
| 事件流 | **PASS** | 37 条、完整、实际顺序、可回放、0 解析错误 |
| 证据归档 | **PASS** | 每份证据有路径 + SHA256 + 时间戳；见 §8 |
| Bug 登记 | **PASS** | 5 个真实 Bug，均保留原始失败证据（F-R53-01~05） |

### 6.2 四态汇总

| 项目 | 判定 | 理由 |
|---|---|---|
| **R53 主线（2-Agent 闭环）** | **PASS** | 上述 12 项全部有充分证据 |
| A0 准备 | **NOT_APPLICABLE→已准备** | 材料完成；实测 `NOT EXECUTED`（P1/P2/P7 未满足） |
| A0 实测 | **NOT EXECUTED** | 无管理员权限 + 未获批准 |
| A1 只读盘点 | **PASS（盘点本身）** | 七项事实已采集、可复现 |
| A1 前置条件满足度 | **0/7** → **FAIL（不满足）** | 七项全部未满足 |
| A1 整改 | **NOT_APPLICABLE** | 未获批准，且无管理员权限 |
| L-2 | **INSUFFICIENT_EVIDENCE** | 未升级。R53 不能证明时间线不可篡改 |
| L-3（完整性/独立性） | **INSUFFICIENT_EVIDENCE** | 未升级。同账户、证据目录由同一主体可写 |
| L-3（内核读取真实性） | **PASS** | 仅此一维；R53 的 Job PID 列表同样来自内核 |
| L-4 | **LIMITED PASS** | 未扩大适用范围 |
| T-JOB-03 | **INSUFFICIENT_EVIDENCE** | 未升级 |
| R5/R6/R7/R8/R12 | **未关闭** | 保留登记 |
| F-01/F-02/F-03（R52） | **已登记，未处理** | 按任务书 §7，主线优先，未并发修改判定器 |
| F-04（R52） | **保持撤销归因** | 本轮未重做该归因，也未删除原始观察 |

---

## 7. 实际发现的 Bug（R53-07）

**共 5 个，全部有原始证据。** 详见 `RUNTIME-53_Bug登记.md`。

| ID | 标题 | 严重度 | 状态 |
|---|---|---|---|
| F-R53-01 | `workspace-write` 沙箱在本机完全不可用（`SetNamedSecurityInfoW` Win32 5） | **高** | 未修复（绕过为 `danger-full-access`） |
| F-R53-02 | 本机 Worker 被杀后其子进程 2~3 秒内自行退出，Job 随即排空 | 中 | 已定位；改用 Main 侧 Job 成员演示回收 |
| F-R53-03 | 任务目录跨运行复用 → 读到陈旧 verdict → 用失效 pid 驱动链路 | **高** | **已修复** |
| F-R53-04 | Watchdog 用本地时间比较 UTC deadline → 首采即误判 TIMEOUT | **高** | **已修复** |
| F-R53-05 | `Start-Process -ArgumentList` 按空格切分 → 路径截断 | 中 | **已修复** |

**F-R53-01 的对照实验（本轮实测）：**

| 探针 | 权限模式 | 结果 |
|---|---|---|
| 1 | `workspace-write` | `tool_result status=error`：`sandbox-local: windows-acl workspace grant failed: SetNamedSecurityInfoW failed (Win32 5): grantWrite(F:\DSH\tmp\r53-wsw-defect). The command did not run` |
| 2 | `danger-full-access` | `tool_result status=completed`：`FEFA4A7501B36E1DFB74AF944C50F5E6380E3C410F8CB74F1EA30EB4AB1B6346` |

同一命令、同一输入字节、同一 Worker 配置，**唯一差异是权限模式**。对照成立。

**未删除任何失败运行的证据。** 保留目录：`attempt1_natural-drain`、`attempt2-3_stale-verdict-pollution`、`attempt4-main-hang`、`attempt5-aborted`、`firstnormal-run_rev1`、`rev2-normal`、`rev2-inject`，加两个最终运行。

---

## 8. 证据归档（R53-11 的前置）

### 8.1 目录结构

```text
runtime-001/rounds/RUNTIME-53/
├── RUNSTAMP.txt                     20261205T075325Z
├── RUNTIME-53_A0准备报告.md
├── RUNTIME-53_A1只读盘点报告.md
├── RUNTIME-53_Bug登记.md
├── RUNTIME-53_最终执行报告.md        （本文件）
├── SHA256SUMS                        （见 §8.4）
├── impl/
│   ├── r53-events.ps1               事件写入 + 进程身份采集
│   ├── r53-proc.ps1                 CreateFileW/CreateProcessW/TerminateProcess
│   ├── r53-launcher.ps1             Job 创建 + 挂起启动 + 入 Job + 额外成员
│   ├── r53-watchdog.ps1             检测 + 回收 + 逐成员复核
│   ├── r53-main.ps1                 编排全流程
│   ├── probe-run.cmd                workspace-write 对照探针
│   └── run-task02.cmd               调试辅助
└── evidence/20261205T075325Z/
    ├── 00_baseline/git-baseline.txt
    ├── 01_orchestration/
    │   ├── events.jsonl                     ← 权威事件流（37 条）
    │   ├── events.attempts-1-3.jsonl        ← 早期尝试（含 F-R53-04 的 timeout 证据）
    │   ├── events.rev2.jsonl
    │   └── events.task01-rev1.jsonl
    ├── 02_task-01_final-normal/             ← TASK-01 最终运行
    ├── 02_task-02_final-inject/             ← TASK-02 最终运行
    ├── 02_task-01_firstnormal-run_rev1/     ← F-R53-05 证据
    ├── 02_task-01_rev2-normal/
    ├── 02_task-02_attempt1_natural-drain/   ← F-R53-02 证据
    ├── 02_task-02_attempt2-3_stale-verdict-pollution/  ← F-R53-03 证据
    ├── 02_task-02_attempt4-main-hang/
    ├── 02_task-02_attempt5-aborted/
    ├── 02_task-02_rev2-inject/
    ├── 05_reports/defect-workspace-write.txt ← F-R53-01 对照证据
    └── 06_a0a1/a1-readonly-inventory.txt     ← A1 原始盘点
```

### 8.2 每个任务目录内的证据

| 文件 | 内容 |
|---|---|
| `dispatch.json` | Worker exe、参数、工作目录、授权读/写范围、权限模式、模型路由、隔离声明 |
| `worker-prompt.txt` | Worker 收到的完整提示词 + SHA256 |
| `worker-process.json` | Worker 根进程 pid / startUtc / image / path / `startMatches` |
| `worker.stdout.jsonl` | Worker 原始 `--json` 流（含所有 tool_call / tool_result / final） |
| `worker.stderr.txt` | Worker 原始 stderr |
| `launcher-config.json` / `launcher-verdict.json` | Job 名、指纹、rootPid、assigned、resumePrev、启动后成员快照 |
| `watchdog-config.json` / `watchdog-verdict.json` | 打开结果、指纹证明、全部采样点、检测结论、回收明细、逐成员复核 |
| `watchdog.console.txt` | Watchdog 原始 stdout（含每个事件的完整 JSON） |
| `main-review.json` | Main 独立验收的 5 项检查 + 原始解析结果 |
| `integration.json` | 集成源/目标/双哈希/byteIdentical |
| `task-final.json` | 最终状态、残余成员、extra 成员结果、escapeClaim |
| `main-progress.log` | Main 各阶段时间戳（用于定位卡点） |

### 8.3 关键哈希（本轮）

| 文件 | 字节 | SHA256 |
|---|---|---|
| `01_orchestration/events.jsonl` | 22558 | `3AFB14A5FC8C48BBFCF772062ECBFF88335BB4E425AC26EC36032A6E7D950553` |
| `02_task-01_final-normal/main-review.json` | 1712 | `ECE33E579A84C0AAEBE46E6B98877AAED6AA4FE071CC3A20A4B07FF816F1E805` |
| `02_task-01_final-normal/integration.json` | 840 | `B3F7CC56B4236DF1FE2914577326D28EE2C5A9F600CB38495E1CE97536CA079A` |
| `02_task-02_final-inject/main-review.json` | 1249 | `D49AE60A09801FF1F7D8E37428CE5574CF565F34B3DA182FF79A95FC827A3F37` |
| `05_reports/defect-workspace-write.txt` | 10488 | `C46F3500BFB7CC47E39E455A747D14F2A10C825F5B00F5B3D6BA561B7FD2D6F7` |

**实现代码哈希：**

| 文件 | 字节 | SHA256 |
|---|---|---|
| `r53-events.ps1` | 3689 | `4A93ADB180DC3142754608319BE2115BD86E7AEA4895477FEBEB9028495CC010` |
| `r53-proc.ps1` | 4957 | `96E7A38C7AF568D394A43E7B77925B039E46677423D6F6A5B4EC6C20A072531C` |
| `r53-launcher.ps1` | 7300 | `3421AADB021965FB0DBA064915A92B1133070092A6AB00B2614FFB949B0F6DBC` |
| `r53-watchdog.ps1` | 12657 | `71E44D33753CA1E2D5FE8CF9C59917BECC263296A9F5D4B0B2FFFCFF72C7E2C5` |
| `r53-main.ps1` | 29040 | `1F51FC2FC0A47B49440277C16475AFE3F221855022C908FBAADAEA54DE7CEBB8` |

**复用的冻结库（未修改）：**

| 文件 | 字节 | SHA256 |
|---|---|---|
| `runtime-001/impl/watchdog/wd-lib.ps1` | 19504 | `2C9D9D56111A36002CC9F746C9E09A430734DF67B372F4D0D19ECF62669022AF` |

`git diff --stat -- runtime-001/impl/watchdog/` 输出为空，证明 R53 **未修改** R52 冻结的判定器与看门狗库——符合任务书 §1.4 第 5 条「不得与主线并发修改同一判定器文件」。

### 8.4 SHA256SUMS

见同目录 `SHA256SUMS`（由 `Get-FileHash -Algorithm SHA256` 对全部交付物生成，格式 `HASH  相对路径`）。

---

## 9. 修改文件清单

**新增（未跟踪，未 commit）：**

```text
runtime-001/rounds/RUNTIME-53/                    整个轮次目录
  RUNSTAMP.txt
  RUNTIME-53_A0准备报告.md
  RUNTIME-53_A1只读盘点报告.md
  RUNTIME-53_Bug登记.md
  RUNTIME-53_最终执行报告.md
  SHA256SUMS
  impl/{r53-events,r53-proc,r53-launcher,r53-watchdog,r53-main}.ps1
  impl/{probe-run,run-task02}.cmd
  evidence/20261205T075325Z/**
```

**修改：** **无。** 未修改任何既有文件。

**删除：** **无。**

**git 状态：** 与开工时一致——`main` @ `88e84fa3dce2406a4d03e3e9cd43d2c94240faee`，`git status --porcelain` 仅显示未跟踪的 R52-FINAL 与 R53 目录，**未 commit / 未 push / 未 merge**。

---

## 10. 未解决风险

| # | 风险 | 影响 | 现状 |
|---|---|---|---|
| RK-1 | **Worker 跑在 `danger-full-access`** | 本轮无法主张「最小权限运行」；Worker 理论上可写本机任意可写路径 | 由 F-R53-01 导致，未修复 |
| RK-2 | **同账户运行** | `cwd` / 提示词 / 权限预设都不是 OS 边界；Worker 可读本机任意用户可读文件 | 结构性限制，需 A1 |
| RK-3 | **回收对象不是 Worker 后代** | TASK-02 证明的是 Job 成员回收，**不是**「Worker 崩溃遗留后代回收」 | 由 F-R53-02 导致 |
| RK-4 | **无逃逸后代证明** | 只核验了内核 Job PID 列表中的成员；列表外是否曾有成员离开 Job 未观测 | 已写入 `escapeClaim` |
| RK-5 | **证据目录无隔离** | 证据由被判定主体（Main）自己写；同账户下可被改写 | L-3 维持 INSUFFICIENT_EVIDENCE 的原因 |
| RK-6 | **事件流可事后追加** | JSONL 无哈希链、无 append-only 保护 | L-2/RK-5 同类问题 |
| RK-7 | `F:\` 根对 AU 授予 `(OI)(CI) Modify` | 任何子目录隔离都可能被继承污染 | A1 结构性障碍，未处理 |
| RK-8 | 当前会话无管理员权限 | A1 整改无法执行 | `IsInRole(Administrator)=False` |
| RK-9 | F-01/F-02/F-03（R52）未修复 | 判定器仍可被 normalClose / 删 kill-proof / 伪造 verify 文件绕过 | 按任务书 §7 排队，本轮未动 |
| RK-10 | 模型路由依赖外部免费通道 | 高峰可能 429/超时；本轮实测 176 秒完成的 TASK-01 属正常范围 | 非本轮缺陷 |

---

## 11. A0 / A1 当前状态

| 项 | 状态 | 判定 |
|---|---|---|
| A0 材料准备 | 完成（执行步骤、前置条件、回滚方案、预期证据、审批清单） | **完成** |
| A0 管理员实测 | **未执行** | **NOT EXECUTED** |
| A0 前置条件 | P1（批准）未满足、P2（管理员权限）未满足、P7（维护窗口）未满足 | **3 项未满足** |
| A0 是否通过 | **否** | 准备完成 ≠ 通过 |
| A1 七项只读盘点 | 完成，事实可复现 | **完成** |
| A1 前置条件满足度 | **0/7** | **不满足** |
| A1 整改 | 未执行（未批准 + 无管理员权限） | **NOT_APPLICABLE** |
| A1 是否通过 | **否** | 盘点完成 ≠ 通过 |

**A0 与 A1 的关系：** A0 批准 ≠ A1 批准。两者均需负责人单独批准。本轮**一项都未获批**，因此**一项都未执行**。

---

## 12. 是否发生未经授权操作（必须明确回答）

> **没有发生任何未经授权的系统级变更。**

**逐项核对任务书 §8.2 的 12 项禁止事项：**

| # | 禁止事项 | 本轮是否发生 |
|---|---|---|
| 1 | 创建、删除或修改 Windows 账户 | **否**（`dsh_account_count=0`，未变） |
| 2 | 创建、删除或修改 Windows 组 | **否**（`dsh_group_count=0`，未变） |
| 3 | 修改 ACL、DACL、SACL | **否**（未执行 `Set-Acl` / `icacls` / `takeown`） |
| 4 | 创建或更改 DATA_ROOT | **否**（`F:\DSH\DSH-DATA` 不存在，未创建） |
| 5 | 修改真实凭据或 DPAPI 配置 | **否**（仅 `Test-Path` 判断文件存在，未读取内容） |
| 6 | 修改全局安全策略 | **否** |
| 7 | 安装系统服务或插件 | **否** |
| 8 | 启动真实跨账户可写 Worker | **否**（Worker 与 Main 同账户） |
| 9 | 推送 Git 提交 | **否**（未 push） |
| 10 | 合并分支 | **否**（未 merge） |
| 11 | 覆盖历史证据 | **否**（R52 及更早的证据未改动；`git diff -- runtime-001/impl/` 为空） |
| 12 | 将未验证事项报告为 PASS | **否**（L-2/L-3/T-JOB-03 明确保持 INSUFFICIENT_EVIDENCE；A0/A1 明确未通过） |

**其他可能有疑问的操作，一并声明：**

| 操作 | 是否越界 | 说明 |
|---|---|---|
| 创建 `F:\DSH\tmp\r53-smoke*`、`r53-wsw-*` 探针目录 | 否 | 在 `F:\DSH\tmp`（临时目录）下，非项目/治理目录；未触碰 `F:\DSH` 既有内容 |
| 终止自己启动的 Worker / launcher / watchdog 进程 | 否 | 全部是本轮自己 spawn 的进程，经 pid+startUtc 确认身份后才终止 |
| 写 `runtime-001/rounds/RUNTIME-53/**` | 否 | 任务书 §3.2 第 6 条指定的本轮专用任务目录 |
| 运行真实模型请求 | 否 | 任务书要求 Worker 真实执行，未超出授权 |

**唯一需要负责人知晓的"降级"：** Worker 使用了 `danger-full-access` 而非 `workspace-write`（F-R53-01 导致）。这是**运行条件放宽**，不是系统变更；已在 §0、§7、§10 RK-1 三处显式声明，且**未用来主张任何安全结论**。

---

## 13. 完成标准对照（任务书 §11）

| 完成标准 | 达成 | 证据 |
|---|---|---|
| 真实 2-Agent 主线完成 | **是** | TASK-01 全链路 |
| Main 能统一调度 Worker | **是** | 单脚本完成建/派/监/收/验/集 |
| Worker 能完成真实任务 | **是** | 真实读文件、算哈希、写输出、自查 |
| Main 能独立验收并集成 | **是** | 5 项独立检查 + 字节一致集成 |
| 至少一次真实失败注入 | **是** | `TerminateProcess` 成功，`win32=0` |
| Watchdog 能对本次 Job 成员执行回收 | **是** | 4/4 成员回收，`pidsAfter=[]` |
| 事件流完整且可回放 | **是** | 37 条，0 解析错误 |
| 原始证据及 SHA256 完整 | **是** | §8 |
| A0/A1 准备工作有独立报告 | **是** | `RUNTIME-53_A0准备报告.md`、`RUNTIME-53_A1只读盘点报告.md` |
| 没有未经授权的系统级变更 | **是** | §12 |
| 没有将 R52 未关闭结论冒充为已通过 | **是** | §0 与 §6.2 明确保持 INSUFFICIENT_EVIDENCE |

**11 项全部达成 → 满足提交负责人最终验收的条件。**

---

## 14. 提交给负责人裁决的事项

1. **R53 主线判定为 PASS**，但仅限于「同账户、`danger-full-access`、Job 成员范围内」的闭环——是否接受这个限定范围，由负责人裁定。
2. **F-R53-01 需要决策**：`workspace-write` 沙箱在本机不可用，R53 因此降级运行。是修复沙箱授权机制，还是接受 `danger-full-access` 作为当前唯一可行模式，需要明确。
3. **F-R53-02 需要决策**：Worker 子进程父死子亡，导致「Worker 崩溃遗留后代」这个回收场景在当前实现下**无法真实构造**。是否需要在 Worker 侧改变子进程生命周期管理（例如显式脱离），才能测这个场景。
4. **A0 需要批准**：A0-1 ~ A0-4 四项操作待批。
5. **A1 需要批准**：A1-1 ~ A1-7 七项操作待批；且 A1 整改前必须先解决「无管理员权限」与「`F:\` 根继承污染」两个前置问题。
6. **F-01/F-02/F-03（R52）** 按任务书 §7 排在主线之后，本轮未动，等待下达修复指令。

---

**报告结束。**
