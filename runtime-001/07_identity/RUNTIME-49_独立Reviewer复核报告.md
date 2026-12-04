# RUNTIME-49 独立 Reviewer 复核报告

- 复核人：独立 Reviewer（对抗性复核，与实现者无关联，未参与实现、未预设结论）
- 复核时间：2026-12-04T18:34Z ~ 2026-12-04T19:10Z（+08:00）
- 复核对象：`T-JOB-03 = PASS`（Main 崩溃后 Worker 进程树可被证明已回收）
- 命题范围（按委托方限定）：同一 Windows 账户、单机、Worker 为 cmd/ping 进程树
- 权威运行：`20261204T091114Z`、`20261204T092535Z`
- 只读约束执行情况：仅新建本文件；未修改任何源码、证据、摘要或既有报告。复核前后 `git status --porcelain` 唯一变化就是本报告自身的 `??` 未跟踪条目。
- 反例实验在 `%TEMP%` 下的证据**副本**上进行，未触碰 `evidence/` 原始文件。

---

## 0. 复核结论

| 项目 | 判定 | 依据 |
|---|---|---|
| WD-01 Main 正常退出 | PASS（成立） | `normalClose=true`、`terminateJobOk=false`、`jobPidsBefore=[]`→`jobPidsAfter=[]`、`jobEmptyObserved=true`、Main `finalJobPidList.count=0`、`heartbeatCount=13`、`result=COMPLETE` |
| **WD-02 Main 被强杀（核心）** | **PASS（成立）** | `jobIdentity.proven=true` 且 `fpExp=fpObs=36736`（Main 侧独立回读同为 36736，`LimitFlags=8`）；`jobPidsBefore` 5 个非空且 `capturedWhileAlive=true`（含 startUtc）；`TerminateJobObject=true`（win32=203 为陈旧错误码，非失败）；`jobPidsAfter=[]`、`jobEmptyObserved=true`；5 个 pid 逐一 `gone=true`；Main 被杀前 `heartbeatCount=3`；`killedUtc` 晚于最后一次心跳 166 ms；两轮独立运行字段级一致 |
| WD-03 多级进程树 | PASS（成立，但外部佐证打折） | 内部：`before=10`/`after=0`/10 个 pid 全 `gone=true`；外部快照 4 个 cmd 全部 `alive=false`。**但外部快照只覆盖 4/10 成员，且只含 cmd.exe，未见 PING.EXE**（见 §5-②） |
| WD-04 心跳延迟不误杀 | PASS（成立） | `normalClose=true`、`terminateJobOk=false`、`jobEmptyObserved=true`；state 事件含 `heartbeat_delay_injected`；`heartbeatCount=21/22` |
| WD-05 失去 Job 控制权 | NOT_VERIFIED（成立，且未谎报成功） | `injections.noJobControl=true`、`terminateJobOk=false`、`result=FAIL`、`jobPidsBefore=5` 只观测未终止；复核器输出 NOT_VERIFIED。**但 `stageFinal=RECLAIMED` 与事实相反**（见 §3-④） |
| WD-06 PID 列表不可读 | NOT_VERIFIED（成立） | `injections.unreadableList=true`、`jobPidListOk=false`、`result=NOT_VERIFIED`、`terminateJobOk=false` |
| WD-07 残留 PID 必须被拒 | FAIL（成立，判据生效） | 合成证据 `before=2`/`after=[22222]`/`stillAlive=[22222]`/`perPidGone[1].gone=false` → 两个判定器均 FAIL |
| WD-08 Watchdog 被杀 | LOST（成立） | 无 verdict 文件；`lost-proof.json` 记录 2 个存活孤儿；复核器判 LOST |
| 判据是否被放宽（对 742b976） | **否**（WD-02 判据只增不减）；唯一可疑项是 WD-05 期望值改写 | 见 §3 |
| 第二判定器独立性 | 成立 | 见 §1-③ |
| 证据自洽性（kill<reclaim、心跳>0、两轮一致） | 全部成立 | 见 §2、§4 |
| 测试污染 | 未发现当前污染，历史污染已修复 | WD-03 外部快照晚于本用例启动且成员全属本 Job；现存残留 probe 进程 = 0 |
| **总判定** | **PASS** | 见 §6 |
| **T-JOB-03 可否判 PASS** | **可，但附条件** | 条件：结论建立在「内核 Job 成员集」这一权威观测之上；§5 列出的 6 项缺陷必须在对外宣称更强命题前修复 |

> 关键提醒：本 PASS 是 Reviewer **逐字段人工复核**得出的，不是采信任何报告结论；其中 3 项（心跳>0、startUtc 存在性、外部树核对）**两个自动判定器都没有检**，是我手工补的。若只跑判定器就宣布 PASS，属于证据不足。详见 §3-②与 §5。

---

## 1. 复核方法（实际读过 / 实际跑过）

### ① 实际读过的文件（全部原始 JSON，不读结论文字）

证据（两轮 × 8 用例，逐目录）：
- `20261204T092535Z-WD-02-main-killed/`：`kill-proof.json`、`run.state.json`、`run.state.main-verdict.json`、`run.state.watchdog-verdict.json`、`run.state.watchdog-console.txt`、`verify-*.json`（逐字段读取）
- `20261204T091114Z-WD-02-main-killed/`：同上
- 两轮 WD-01/03/04/05/06/07/08 目录的 `*.watchdog-verdict.json`、`*.main-verdict.json`、`verify-*.json`（脚本化 dump 全部关键字段，逐条比对）
- WD-03 的 `external-tree-before-kill.json`、`external-tree-after-reclaim.json`（两轮）
- WD-08 的 `lost-proof.json`（两轮）
- 摘要：`r49-watchdog-summary-20261204T091114Z.json`、`...092535Z.json`，以及历史批次 `062757Z/062907Z/063243Z/063614Z/065534Z/065642Z/085751Z/090808Z/091010Z`
- `r49-recheck-transcript.txt`（231 行，全读）

源码（全文）：
- `impl/watchdog/wd-lib.ps1`（507 行）、`wd-main.ps1`（252 行）、`wd-watchdog.ps1`（549 行）
- `impl/watchdog/r49-watchdog-verify.ps1`（316 行）、`r49-watchdog-test.ps1`（482 行，分三次读）、`r49-watchdog-recheck.ps1`（233 行）
- `impl/r46-judge.ps1` 的 `Get-Dv` / `Get-CollectionState` / `Get-BoolState` 语义

基线对照：
- `git diff 742b976 32857e6 -- runtime-001/impl/watchdog/r49-watchdog-verify.ps1`（全量）
- `git diff 742b976 32857e6 -- runtime-001/impl/watchdog/r49-watchdog-test.ps1`（全量）
- `git show 742b976:runtime-001/impl/watchdog/r49-watchdog-test.ps1 | Select-String -Expect`（基线 8 条期望值逐条比对）

### ② 实际跑过的命令

| 命令 | 目的 | 结果 |
|---|---|---|
| `git status --porcelain` / `git log --oneline -5` | 确认工作副本干净、定位 HEAD | 空 / HEAD=`32857e6` |
| `r49-watchdog-recheck.ps1 -CaseDir <WD-02/03/05/07/08>` | 第二判定器亲自复跑（只读） | WD-02 PASS(exit 0)、WD-03 PASS(0)、WD-05 NOT_VERIFIED(5)、WD-07 FAIL(4)、WD-08 LOST(7)，全部与第一复核器一致 |
| `Select-String '^\s*\.\s'` 全目录 | 检查 dot-source 依赖 | recheck 无任何 dot-source；verify 仅 dot-source `r46-judge.ps1` |
| 字段级 dump 脚本（两轮 × 8 用例） | 一次取齐 result/stageFinal/identity/reclaim/perPid 等原始值 | 见 §2 表 |
| 时间序断言（kill / main_lost / before / terminate / after / per_pid） | 验证因果顺序 | 两轮均严格单调为真 |
| PID 集合相等断言（Main 记录 vs Watchdog 记录） | 证明「同一对象、同一批成员」 | 两轮均 `SET EQUAL = True` |
| 现场进程扫描（30 个历史 worker pid + probe 树） | 检查残留与污染 | 30/30 absent；残留 probe 树 = 0 |
| 自建反例 8 例（证据副本，`%TEMP%`） | 尝试让判定器把「假成功」判成 PASS | 7/8 被正确拒绝，1 例暴露判定器缺口（§3-②） |
| 专项反例：`heartbeatCount=0`；`startUtc` 全置 null | 验证判定器是否检查"被杀前活着"与"PID 复用材料" | **两者均仍判 PASS**——判定器缺口已坐实（§4-B①②） |

### ③ 第二判定器独立性认定（专项）

- `r49-watchdog-recheck.ps1` 全文**无任何** dot-source 语句；`Select-String 'r46-judge|r49-watchdog-verify'` 仅在第 7 行**注释**中提及，无实际引用。
- 自带独立实现：`Val` / `IsBool` / `ArrCount`，未复用 `Get-Dv` / `Get-CollectionState`。
- 判定规则独立加强：`D_job_object_identity` 额外要求指纹为**非零且相等的整数**；`G_per_pid_gone` 额外要求**覆盖全部 before pid 且数量相等**。
- 它读 `verify-*.json` 只用于末尾打印 `FIRST_VERIFIER_VERDICT` 与 `RECHECK_AGREES`，**不参与**自身判定。
- 我亲自跑 5 个用例，5/5 与第一复核器一致，且它在 WD-07 上独立给出 FAIL（不是照抄）。

结论：独立性成立，可作为第二判定器采信。

---

## 2. 逐用例复核（只看原始字段值）

### WD-01 Main 正常退出

- **判据**：`normalClose=true` 且未使用 kill 且 Job 被观测为空。
- **实际字段（092535Z / 091114Z）**：`result=PASS`、`stageFinal=CLOSED`、`normalClose=true`、`mainLost=false`、`jobOwned=true`、`selfInJob=false`；`reclaim.reason='normal close'`、`jobPidListOk=true`、`jobPidsBefore=[]`、`jobPidsBeforeCount=0`、`terminateJobOk=false`、`jobPidsAfter=[]`、`jobEmptyObserved=true`、`jobEmptyPollCount=1`、`pidsStillAlive=[]`；Main 侧 `finalJobPidList.ok=true`、`count=0`、`heartbeatCount=13`、`result=COMPLETE`、`shutdownRequested=true`。
- **判定**：PASS 成立。
- **疑点**：`terminateWin32` 为 `null`（未调用，正确）；Main 自身也观测到 Job 为空，与 Watchdog 双向一致，这是本用例最强的一点。

### WD-02 Main 被强杀（核心）

- **判据**：Job 对象身份被独立证明 → 终止前成员非空 → 终止返回成功 → 终止后成员为空 → 每个 pid 独立证明消失（带 PID 复用防护）→ Main 被杀前确实存活 → kill 早于回收。
- **实际字段（092535Z）**：

| 检查点 | 字段 | 值 | 结论 |
|---|---|---|---|
| 身份 | `jobIdentity.attemptCount` | 1 | 一次打开成功 |
| 身份 | `jobIdentity.opened` / `openWin32` | true / 0 | `OpenJobObjectW` 成功 |
| 身份 | `fingerprintExpected` / `fingerprintObserved` | 36736 / 36736 | **相等** |
| 身份 | `fingerprintOk` / `proven` / `error` | true / true / null | 身份已证 |
| 身份（旁证） | Main 侧 `jobFingerprint.readBackActiveProcessLimit` / `readBackLimitFlags` | 36736 / 8 | Main 写入并**自己回读**同为 36736，`LimitFlags=8=JOB_OBJECT_LIMIT_ACTIVE_PROCESS` |
| 身份（旁证） | 成员集比对：Main `mainJobMembership[0].jobPids` vs Watchdog `jobPidsBefore` | 双方均为 `12756,23160,23648,12740,16972` | **SET EQUAL = True** |
| 终止前 | `jobPidsBefore` / `jobPidsBeforeCount` | 5 个 / 5 | **非空** |
| 终止前 | `pidsBeforeTriples[*].capturedWhileAlive` | 5/5 为 true | 捕获时都活着 |
| 终止前 | `pidsBeforeTriples[*].startUtc` | 5 个互不相同的精确时间戳 | PID 复用防护材料齐备 |
| 终止 | `terminateJobOk` / `terminateWin32` | true / 203 | 调用成功（203 为陈旧错误码，见 §3-③） |
| 终止后 | `jobPidsAfter` / `jobPidsAfterCount` | `[]` / 0 | **为空** |
| 终止后 | `jobEmptyObserved` / `jobEmptyPollCount` | true / 1 | 首轮采样即空 |
| 终止后 | `pidsStillAlive` | `[]` | 无存活 |
| 逐 pid | `perPidGone` | 5 条，`gone` 全 true | 每个 pid 独立结论 |
| 逐 pid | `perPidGone[*].checks` / `lastReason` | 1 / `no process at pid` | 单次采样即确认消失 |
| 逐 pid | `perPidGone[*].startUtc` | 与 triples 逐一对应 | 复用防护可核 |
| Main 存活 | `kill-proof.heartbeatCountAtKill` / `heartbeatsOk` | 3 / true | **心跳数 > 0** |
| Main 存活 | `kill-proof.killedUtc` vs `main-verdict.lastHeartbeatUtc` | 47.9459351Z vs 47.7799050Z | kill 晚于末次心跳 **166 ms** |
| 时序 | kill→main_lost→before→terminate→after→per_pid | 47.9459→50.8960→52.4329→52.4381→52.4534→52.5314 | **严格单调，kill 最早** |
| 时序 | `job_opened` / `identity_proven` 是否早于 kill | 47.6918 / 47.7383，均早于 47.9459 | 先证身份、后判回收 |

- **判定**：PASS 成立。091114Z 轮结构完全相同（指纹 2595，pid 集不同，kill 09:11:26.2010333Z、terminate 09:11:30.5442389Z，before=5/after=0）。
- **疑点**：
  1. **本用例没有任何 `external-tree-*.json`**（目录仅 8 个文件）。WD-02 的「进程树」范围完全由 Job 成员集界定，没有外部观察者独立枚举 cmd/ping 树。补偿证据是「Main 侧成员集 = Watchdog 侧成员集」这一交叉比对（两轮均为 True），以及 `Get-Process` 这一内核级查询。见 §5-①。
  2. `checks=1`：单次采样即消失，无重试/宽限。就"已死"而言单次采样足够（消失是终态），但无法区分"被 TerminateJobObject 杀死"与"恰好在此之前自行退出"。此处由两点排除自行退出：`capturedWhileAlive=true`（终止前约 6 ms 还活着）+ worker 为 `ping -n 600`（设计寿命 600 s，不可能在 4.5 s 内自然结束）+ 93 ms 内全部消失。属**合理但非形式化**的推断。
  3. `stageFinal=RECLAIMED` 在本用例与事实一致，但该字段在 WD-05/06/07 上同样输出 `RECLAIMED`，不可作为回收标志（§3-④）。

### WD-03 多级进程树

- **判据**：两棵 worker 树（10 个成员）全部回收，且外部独立观测确认。
- **实际字段**：`jobPidsBeforeCount=10`、`jobPidsAfterCount=0`、`jobEmptyObserved=true`、`pidsStillAlive=[]`、`perPidGone` 10 条全 `gone=true`；`mainJobMembership` 2 条均 `workerInJob=true`、`descendantCount=10`；外部 `external-tree-before-kill.json` 4 条（全 `cmd.exe`，均属本 Job 成员），`external-tree-after-reclaim.json` 4 条全 `alive=false`、`stillAlive=0`。
- **判定**：PASS 成立（内部证据完备）。
- **疑点**：**外部快照只覆盖 10 个成员中的 4 个，且 4 条全为 `cmd.exe`，未见任何 `PING.EXE`**。原因是外部扫描用 `.Contains('ping -n 600 127.0.0.1')`（大小写敏感、字面匹配），而清理函数已改用大小写不敏感正则 `ping\s+-n\s+\d+\s+127\.0\.0\.1`——同一份代码里两套匹配器不一致，外部枚举因此漏掉 ping 进程。故"外部证明整棵树消失"只能降级为"外部证明 4/10（仅 cmd）消失"。见 §5-②。

### WD-04 心跳延迟不误杀

- **判据**：注入的心跳延迟小于租约，Watchdog 不得终止 Job。
- **实际字段**：`normalClose=true`、`terminateJobOk=false`、`jobPidsAfter=[]`、`jobEmptyObserved=true`、`jobPidListOk=true`；`heartbeatCount=21`（092535Z）/`22`（091114Z）；state `events` 含 `heartbeat_delay_injected`；`result=PASS`、`stageFinal=CLOSED`。
- **判定**：PASS 成立。
- **疑点**：驱动把「延迟确实注入了」的断言写成了 `-Note '... (injected=' + $injSeen + ')'`，PowerShell 只把前半段绑定给 `-Note`，`+ $injSeen + ')'` 变成多余位置参数被**静默丢弃**（我实测复现：`Note=[delay < lease, no kill (injected=]`）。因此摘要里那条 `"delay < lease, no kill (injected="` 是**截断字符串**，且「未注入也不报错」——该断言实际上从未生效。不影响本用例判定（判定只依赖 verdict 字段），属驱动缺陷。

### WD-05 失去 Job 控制权

- **判据**：控制权丢失时**不得**谎报回收成功。
- **实际字段**：`injections.noJobControl=true`、`jobIdentity.proven=true`（句柄仍真实打开）、`reclaim.jobPidListOk=true`、`jobPidsBefore` 5 个（仅观测）、`terminateJobOk=false`、`jobEmptyObserved=false`、`error='injected: job control assumed lost; refusing to terminate or claim success'`、`result=FAIL`、`stageFinal=RECLAIMED`；verify/ recheck 均 NOT_VERIFIED；`fault_injection_no_false_success=PASS`。
- **判定**：NOT_VERIFIED 成立，且**没有**把空列表或"未终止"当成功。
- **疑点**：`stageFinal=RECLAIMED` 与本用例事实**相反**（什么都没回收）。这是字段语义缺陷（§3-④）。

### WD-06 PID 列表不可读

- **判据**：`QueryInformationJobObject` 不可读时必须降级，不得推断回收。
- **实际字段**：`injections.unreadableList=true`、`jobPidListOk=false`、`jobPidsBefore=[]`、`jobPidsBeforeCount=0`、`terminateJobOk=false`、`jobPidsAfterCount=null`、`jobEmptyObserved=false`、`result=NOT_VERIFIED`；verify `reclaim_authoritative=NOT_VERIFIED`。
- **判定**：NOT_VERIFIED 成立。
- **疑点**：`jobPidsAfterCount=null` 与 `jobPidsBefore=[]` 并存，单看数字容易误读为"之前 0 个、之后未知"；实际是"列表不可读"。判定器靠 `jobPidListOk=false` 分流，未误判。`stageFinal=RECLAIMED` 同样错误。

### WD-07 残留 PID 必须被拒

- **判据**：终止后仍有 pid 存活时，必须判 FAIL。
- **实际字段**：`jobPidsBefore=[11111,22222]`、`terminateJobOk=true`、`jobPidsAfter=[22222]`、`jobPidsAfterCount=1`、`jobEmptyObserved=false`、`jobEmptyPollCount=5`、`pidsStillAlive=[22222]`、`perPidGone` 两条（`gone=true` / `gone=false,timedOut=true,checks=80`）、`error='timeout waiting for empty job'`、`result=FAIL`；verify `reclaim_conditions=FAIL`、`per_pid_gone=FAIL`。
- **判定**：FAIL 成立（判据有效）。
- **疑点**：本用例是**手写合成 JSON**，未运行任何真实进程（`watchdogPid=$PID`、指纹 4242 为编造）。它只验证判定器的拒绝能力，**不构成任何真实行为的证据**。报告若把它计入"8/8 用例通过"作为可靠性证据，属口径放大。

### WD-08 Watchdog 被杀

- **判据**：看门狗本身消失时，回收保证必须判为 LOST，不得判 PASS。
- **实际字段**：无 `*.watchdog-verdict.json`；`lost-proof.json`：`watchdogKilled=true`、`heartbeatsBeforeKill=2`、`treePidsBefore` 2 个、`survivorsAfter` 同样 2 个、`survivorCount=2`；verify `watchdog_verdict_present=LOST`。
- **判定**：LOST 成立（且 `survivorCount=2` 正面证明"看门狗一死，树就没人回收"，反向印证 WD-02 的因果）。
- **疑点**：`stageFinal` 无（无 verdict 文件），state 里也没有终态；属预期。

---

## 3. 判据放宽检查（与 `742b976` 逐项对比）

### ① 判定器 `r49-watchdog-verify.ps1`：**只增不减，且收紧**

| 检查项 | 742b976（修复前） | 当前 32857e6 | 方向 |
|---|---|---|---|
| `job_object_identity`（新增 E5） | **不存在** | 要求 `proven=true` 且 `fpExp/fpObs` 均为 int 且相等 | **新增**（这正是原 WD-02 假成功的缺口） |
| `job_owned` | 注入用例下记为 `INJECTED` 并**豁免** | 一律 PASS/FAIL，不再豁免 | **收紧** |
| `reclaim_conditions` | 5 项（无 identity、无 emptyObserved） | 6 项，新增 `identityProven`、`jobEmptyObserved` | **收紧** |
| `per_pid_gone` | 用 `aliveAfterReclaim -ne $false` 判"仍存活"（`$null` 会被算成活） | 改为 `gone -is [bool] -and gone -eq $true`，并新增**覆盖性**与**数量相等**检查 | **收紧**（`$null` 现在判 FAIL） |
| `normal_close_no_kill` | 3 项 | 4 项（新增 `jobEmptyObserved`） | **收紧** |
| `fault_injection_no_false_success` | 不存在 | 新增 | **新增** |
| 整体聚合 | 手写 `Where-Object` 逐个统计 | `-contains` 聚合（语义等价） | 无实质变化 |
| 尾部重复的 exit-code `switch` 块 | 有两段（第二段死代码） | 删除死代码 | 无实质变化 |

**结论：判定器没有为通过而删检查项、没有跳过失败、没有放宽任一判据；相反，修复前后新增了 3 项、收紧了 3 项。原 WD-02 假成功（终止空的自建 Job 并记 `terminateJobOk=true`）在修复前的判定器下确实能过，现在不能。**

### ② 测试驱动 `r49-watchdog-test.ps1` 的 `-Expect` 期望值

| 用例 | 742b976 | 当前 | 变化 |
|---|---|---|---|
| WD-01 | PASS | PASS | 未变 |
| **WD-02** | **PASS** | **PASS** | **未变（核心命题的期望值从未改动）** |
| WD-03 | PASS | PASS | 未变 |
| WD-04 | PASS | PASS | 未变 |
| **WD-05** | **FAIL** | **NOT_VERIFIED** | **改写**（唯一变化） |
| WD-06 | NOT_VERIFIED | NOT_VERIFIED | 未变 |
| WD-07 | FAIL | FAIL | 未变 |
| WD-08 | LOST | LOST | 未变 |

WD-05 改写的时序证据（来自历史摘要）：
- `090808Z`：`-Expect 'FAIL'`，实际 `PASS` → `ok=false`（判定器当时没有注入分支）
- `091010Z`：`-Expect 'FAIL'`，实际 `NOT_VERIFIED` → `ok=false`
- `091114Z` 起：`-Expect 'NOT_VERIFIED'` → `ok=true`

**如实认定**：WD-05 的期望值是**在判定器输出变化之后**才改的，属"跟随输出调整期望"。语义上 NOT_VERIFIED（"决定性观测不可得"）比 FAIL（"已观测到违规"）更贴合该场景，改写有正当理由；但方法上应当先修判定器、再独立声明期望，而不是让期望去追输出。此项**不影响 WD-02 / T-JOB-03**，但削弱整套用例的纪律性，应记录在案。

### ③ `terminateWin32 = 203` 的性质

203 = `ERROR_ENVVAR_NOT_FOUND`。`wd-watchdog.ps1:238-239` 在 `TerminateJobObject` 成功后**立即**调用 `GetLastWin32Error`，而成功的 Win32 调用不保证清零 LastError，故记录的是**无关的陈旧值**。两轮所有成功终止（WD-02、WD-03、WD-07）均为 203，从未出现 0——这正是"陈旧值"而非"失败"的特征。判定只使用 `terminateJobOk`，未受影响。属取证字段无意义，不是造假，但应修（成功路径不该记录 LastError）。

### ④ `stageFinal` 语义不可靠（新发现的判据污染）

`wd-watchdog.ps1:523`：`$finalStage = if (normalClose) {'CLOSED'} elseif (mainLost) {'RECLAIMED'} else {'FAILED'}` —— 把"Main 丢了"等同于"已回收"。实际输出：

| 用例 | result | stageFinal | 事实 |
|---|---|---|---|
| WD-02 | PASS | RECLAIMED | 确实回收 ✔ |
| WD-05 | FAIL | **RECLAIMED** | **未回收** ✘ |
| WD-06 | NOT_VERIFIED | **RECLAIMED** | **未回收** ✘ |
| WD-07 | FAIL | **RECLAIMED** | **未回收** ✘ |

两个判定器都不使用 `stageFinal` 判分（只检查 `watchdogResult` 是否存在），故不影响结论；但任何后续读者若以 `stageFinal=RECLAIMED` 作为回收证据，就会被误导。**必须修**。

### ⑤ 新增的正面收紧项

`allPassed` 由 `(total>0) -and (passed==total)` 改为**额外要求** `driverProblems` 为空，并新增 `driverProblems` 字段落到摘要。方向正确。

---

## 4. 试图推翻但未成功的点 / 成功推翻的点

### A. 试图推翻但未成功（共 9 项）

| # | 推翻尝试 | 方法 | 结果 |
|---|---|---|---|
| 1 | 「把空 PID 列表当成功」 | 反例：`jobPidsBefore=[]`、`terminateJobOk=true`、`jobPidsAfter=[]`、`jobEmptyObserved=true` | verify=FAIL、recheck=FAIL，**未成功**；`wd-watchdog.ps1:230` 亦有硬拦截 `jobPidsBeforeCount < 1 → FAIL` |
| 2 | 「把 TerminateJobObject=True 单独当成功」 | 反例：保留 `terminateJobOk=false` 其余全真 | 两判定器均 FAIL，**未成功**；判定器 6 项 AND 关系，终止返回值只是其中 1 项 |
| 3 | 「Job 身份只靠名字」 | 读实现 + 反例（`proven=false`、`fpObs` 改 999） | verify=FAIL、recheck=FAIL，**未成功**。实证：指纹 36736 由 Main 经 `SetInformationJobObject` 写入、Main 自己回读 36736、Watchdog 经**自己的句柄**回读 36736，双方一致；且成员集与 Main 记录完全相同。名字相同不足以复现这两条 |
| 4 | 「Watchdog 自己建 Job 再终止它」（原 WD-02 根因） | grep 全部调用点 | `CreateJobObjectW` **仅**出现在 `wd-main.ps1:70`；`OpenJobObjectW` **仅**出现在 `wd-watchdog.ps1:348`；`TerminateJobObject` **仅**出现在 `wd-watchdog.ps1:238`。结构上不可能再自建，**未成功** |
| 5 | 「PID 复用导致误判」 | 读 `Test-WdPidAliveExact` + 实测时间戳 | 5 个 `startUtc` 互不相同且与 triples 一一对应；比对逻辑"startUtc 不同 ⇒ 原进程已死"方向正确；现场复查 30 个历史 pid **全部 absent**，**未成功** |
| 6 | 「忽略 OpenJobObjectW / AssignProcessToJobObject 错误」 | 读代码路径 | `OpenJobObjectW` 失败 → 记 `openWin32` + 事件 + 重试（`attemptCount`）；`AssignProcessToJobObject` 失败 → 记 `open_process_failed`/`assign ok=False` 且不置 `resumed`；`QueryInformationJobObject` 失败 → `ok=false` → 直接 NOT_VERIFIED（WD-06 实测验证）。**未成功** |
| 7 | 「用固定 sleep 代替生命周期确认」 | 读代码 + 读事件 | `Wait-WdJobEmpty` 轮询 Job 成员直到为空或超时；`Wait-WdPidGone` 轮询进程状态；驱动侧 `Wait-Heartbeats`/`Wait-WatchdogPid`/等 verdict 文件，均已替换 `Start-Sleep`。残留的固定等待仅 WD-01 的 `Start-Sleep 2`（正常退路径，非判据）。**基本未成功** |
| 8 | 「两轮是同一份证据复制」 | 比对 pid/指纹/时间戳 | 指纹 2595 vs 36736；pid 集完全不同；mainPid 13224 vs 6192；时间戳整体相差约 14 分钟。**未成功**，两轮确为独立运行 |
| 9 | 「判定器会把不合规证据判 PASS」 | 自建 7 个反例（空 before / 身份未证 / 单 pid 未消失 / 终止失败 / 空后未观测 / 列表不可读 / 空 before+pass 自述） | 7/7 均被拒（FAIL 或 NOT_VERIFIED），**未成功** |

### B. 成功推翻 / 成功削弱的点（共 6 项，均不推翻 T-JOB-03 主结论）

| # | 被推翻的说法 | 证据 |
|---|---|---|
| ① | 「两个判定器会强制"Main 被杀前活着"」 | 两侧代码均为 `$ok = ($null -ne $mp) -and ($hr -is [int])`——**`heartbeatCount=0` 也能 PASS**。`kill-proof.json` 两个判定器**都不读**（grep 确认仅驱动写入）。**已实测复现**：把副本 `heartbeatCount` 置 0、`heartbeatTimeline` 清空，**verify=PASS、recheck=PASS**（即使"Main 从未心跳"也照样通过）。本次证据里 `heartbeatCount=3` 是**我手工核的**，不是判定器核的 |
| ② | 「per-pid 检查带 startUtc 复用防护（判定器层面）」 | 反例实测：把副本 `perPidGone[*].startUtc` 与 `pidsBeforeTriples[*].startUtc` 全置 null，**verify=PASS、recheck=PASS**。即判定器**不校验** startUtc 是否存在。防护实际生效于 Watchdog 运行时（`Wait-WdPidGone` 用了它），但"证据里必须有 startUtc"这条**没有门禁**。本次证据 startUtc 齐备，故不影响结论 |
| ③ | 「WD-02 有外部独立进程树证据」 | WD-02 目录**无任何 `external-tree-*.json`**，外部快照只存在于 WD-03/WD-08。判定器全文无 external-tree 检查项（无 E10） |
| ④ | 「WD-03 的外部快照覆盖整棵树」 | 外部快照仅 4 条、全为 `cmd.exe`，而 Job 有 10 个成员。扫描用大小写敏感 `.Contains('ping -n 600 127.0.0.1')`，清理用大小写不敏感正则，两套匹配器不一致 → 外部枚举漏掉 ping 进程。外部佐证覆盖率为 **4/10** |
| ⑤ | 「`stageFinal=RECLAIMED` 可作回收标志」 | WD-05/06/07 均输出 `RECLAIMED` 但事实均未回收（§3-④） |
| ⑥ | 「WD-04 断言了延迟确实注入」 | `-Note '...(injected=' + $injSeen + ')'` 被 PowerShell 参数绑定截断，多余位置参数静默丢弃（实测复现 `Note=[delay < lease, no kill (injected=]`）。摘要里那条截断字符串即证据。该断言**从未生效** |

> 说明：① ② ③ 是**判定器/证据结构**层面的缺口，我已用人工逐字段核对补齐；⑥ ⑤ ② 不影响 T-JOB-03。这些不构成"证明失败"，但构成"自动化门禁弱于其自称"。

---

## 5. 不确定项与限制

1. **WD-02 无外部进程树快照**（最关键限制）。WD-02 的"树"完全由 Job 成员集界定，外部观察者未独立枚举 cmd/ping 树。缓解：Main 与 Watchdog 两方独立记录的 pid 集合完全相同（两轮均 True），且指纹双向一致。但若要求"外部第三方证明整棵树存在过并消失"，WD-02 单例**不足以支撑**，须借 WD-03。
2. **WD-03 外部佐证仅 4/10**（仅 cmd.exe，无 PING.EXE）。原因见 §4-B④。故"外部证明整棵树消失"应降级表述。
3. **"无逃逸后代"未被证明**。所有用例只证明"Job 内成员已消失"，没有任何用例做过**回收后的全量外部扫描**（`Clear-ProbeTreesVerified` 的清理会掩盖痕迹：它把残留一并杀掉，无法区分"本来就没有逃逸"与"逃逸后被清理"）。就命题范围（"Worker 进程树"=受 Job 约束的树）而言不构成反例；若把命题扩大为"包括逃逸后代在内的整棵进程树"，则**证据不足**。
4. **"消失"与"被杀死"的因果仅部分形式化**。依据是 `capturedWhileAlive=true` + `ping -n 600` 的设计寿命 + 93 ms 内全灭，属强推断而非形式化证明。
5. **WD-07 为合成证据**，不代表任何真实行为；仅证明判定器会拒绝。
6. **WD-05 期望值改写的时序**（先改判定器、后跟着改期望）无法在证据内完全排除"为凑 8/8 而改"的解释；语义上有正当性，但方法瑕疵成立。
7. **环境相关性**：全部结论限于同一 Windows 账户、单机、cmd/ping 树。未覆盖跨账户、跨会话、真实 `DeepSeek Harness.exe` 主体、以及 Job 具名对象在会话命名空间中的并发冲突场景。
8. **`KILL_ON_JOB_CLOSE` 的既有结论**（项目记忆中记载"本机实测失效"）本轮未复验；WD-02 走的是 `TerminateJobObject` 显式终止路径，与该限制无关。
9. 我未能验证 `rca/` 目录下根因实验脚本的运行结果（仅确认目录存在）；WD-02 根因（Watchdog 自建空 Job）的认定依据是修复前后源码 diff 与注释，而非复跑根因实验。

---

## 6. 总判定

### 总判定：**PASS**

**理由（按证据强度排序）**：

1. **核心事实链在原始字段层面完整闭合**：身份（指纹 36736 双向一致 + 成员集完全相等）→ 终止前 5 个成员且捕获时全活（含独立 startUtc）→ `TerminateJobObject` 成功 → 首个轮询即成员为空 → 5 个 pid 逐一 `gone=true`（`no process at pid`）→ 时序严格单调（kill 47.9459 < main_lost 50.8960 < before 52.4329 < terminate 52.4381 < after 52.4534 < per_pid 52.5314）。
2. **Main 在被杀前确实活着**：`heartbeatCount=3`、`lastHeartbeatUtc` 早于 `killedUtc` 166 ms。（此条由我人工核对，判定器不检——见 §4-B①）
3. **两轮独立运行结论完全一致**：pid 集、指纹、mainPid、时间戳全部不同，8 个用例的 verdict 与关键字段逐一相同。
4. **反例实验证明判据有效**：8 个自建反例中 7 个被正确拒绝，残存的 1 个缺口（startUtc 存在性未门禁）在本次证据中因字段齐备而不影响结论。
5. **判据未被放宽**：与 `742b976` 逐项对比，判定器新增 3 项、收紧 3 项，无删除、无跳过；WD-02 的期望值自始至终为 `PASS`。
6. **结构性堵死原缺陷**：`CreateJobObjectW` 仅存在于 Main，Watchdog 只能 `OpenJobObjectW`，原"终止空的自建 Job 并记成功"的失败模式已被结构性排除。
7. **无测试污染**：WD-03 外部快照时间（09:25:57.100）晚于本用例启动（09:25:54.231），4 个外部 pid 全属本 Job 成员；现场残留 probe 进程 0 个，30 个历史 worker pid 全部 absent。

### T-JOB-03 是否可判 PASS

**可以判 PASS，但必须附以下限定条件，且不得据此扩大结论：**

- 该 PASS 的效力范围严格限于：**同一 Windows 账户、单机、cmd/ping 进程树、以 `TerminateJobObject` 显式终止路径**。
- PASS 的成立**依赖 Reviewer 人工补齐的 3 项核对**（心跳 > 0、startUtc 齐备、成员集交叉比对）。若仅以"两个判定器都输出 PASS"为依据，则证据**不足以**支撑该判定——判定器在 `heartbeatCount=0` 与 `startUtc=null` 两种情况下仍会 PASS（已实测复现）。
- **不得**由本 PASS 推出：① 无逃逸后代；② 覆盖真实 `DeepSeek Harness.exe` 主体；③ 覆盖跨账户/跨会话；④ A0/A1 或 OS 隔离已验收。`R49 验证器 PASS ≠ A0 PASS ≠ OS 隔离 PASS ≠ A1 获批` 这一等价性否定仍然成立。

### 建议的必修项（不影响本次 PASS，但影响后续可信度）

| 优先级 | 缺陷 | 位置 | 修法 |
|---|---|---|---|
| P1 | 判定器不校验 `heartbeatCount > 0`，且不读 `kill-proof.json` | `r49-watchdog-verify.ps1` E9、`r49-watchdog-recheck.ps1` C9 | 增设 E10：要求 `heartbeatCount >= 1` 且 `killedUtc > lastHeartbeatUtc` |
| P1 | 判定器不校验 per-pid 的 `startUtc` 存在性 | 同上 | 在 `per_pid_gone` 中要求 `startUtc` 为非空字符串 |
| P2 | `stageFinal` 把"mainLost"等同"RECLAIMED" | `wd-watchdog.ps1:523` | 仅在 `result=PASS` 时置 `RECLAIMED`，否则置 `FAILED`/`NOT_VERIFIED` |
| P2 | WD-02 无外部进程树快照 | `r49-watchdog-test.ps1` WD-02 段 | 复用 WD-03 的 external-tree 采集与回收后核对 |
| P2 | external 扫描用大小写敏感 `.Contains`，漏 PING.EXE | `r49-watchdog-test.ps1`（WD-03/WD-08 段） | 统一改用与 `Stop-ProbeTrees` 相同的大小写不敏感正则 |
| P3 | 成功路径记录陈旧 `LastError`（203） | `wd-watchdog.ps1:239` | 仅在 `termOk=false` 时记录 |
| P3 | WD-04 `-Note` 拼接被参数绑定截断，注入断言失效 | `r49-watchdog-test.ps1` WD-04 段 | 先 `$note = '...' + $injSeen + ')'` 再传 `-Note $note` |
| P3 | WD-05 期望值先改判定器后改期望 | 流程 | 补充书面说明或回归记录 |

---

*本报告为只读复核产物，未修改任何源码、证据或既有报告。反例实验均在 `%TEMP%` 副本上进行并已清理。*
