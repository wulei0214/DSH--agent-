# RUNTIME-53 独立复核报告

**复核人：** 独立 Reviewer（新根会话，未参与 R53 执行决策）  
**复核对象：** `F:\DSH\test_demo\draft\gh-sync\runtime-001\rounds\RUNTIME-53\review-package\`  
**权威证据根：** `F:\DSH\test_demo\draft\gh-sync\runtime-001\rounds\RUNTIME-53\evidence\20261205T075325Z\`  
**复核性质：** 只读独立复核；未执行任何 R53 实现脚本。

---

## 0. 结论先行

### 总体判定

> **R53 主线：FAIL。**

这里的 FAIL 不是否认 TASK-01 的正常 2-Agent 流程曾经真实运行，也不是否认 Job 创建、故障注入、Watchdog 检测和 Job 成员回收具有真实证据。恰恰相反，下列核心事实有较强证据支撑：

- TASK-01 的 Worker 确实读取输入、计算 SHA256、写入输出，最终输出与 Worker 的工具调用内容一致；
- Main 确实执行了独立读取和验收、集成了 TASK-01 输出，且集成前后字节一致；
- TASK-02 确实对存活中的 Worker 根进程执行了故障注入；
- Watchdog 确实打开了同一具名 Job，并在回收后得到空 PID 列表；
- 回收前记录的 4 个 Job 成员均按 `pid + startUtc` 复核消失。

**但 Main 提交的整体验收结论不能通过。** 至少有以下直接问题：

1. **任务状态分离的关键证明失实。** 主报告称 TASK-02「Worker 报了 `COMPLETE`，但 Main 仍判 `REJECTED`」，而 TASK-02 的 Worker 流只有 8 行，没有 `final` 记录，也没有 Worker 自报 `COMPLETE`；`task-final.json` 明确写的是 `workerStatus=FAILED_OR_INTERRUPTED`。此外，`r53-main.ps1:472` 在 inject 模式下无条件使验收结果为 `REJECTED`，不能用来证明 Main 根据交付物独立否决了 Worker 的 COMPLETE。
2. **证据归档不满足报告自称的完整、可复核口径。** `events.jsonl` 的 31 条非空 `evidencePath` 全部指向已经不存在的任务目录；包内 `SHA256SUMS` 的 236 条记录以轮次根为基准，不能在包内独立解析其中 224 条；报告列出的 `wd-lib.ps1` 大小和 SHA256 均错误。
3. **事件流「完整、写入瞬间、非事后补造」的表述超出证据。** 权威事件流确实 37 条、严格 JSON 解析 0 错误、时间戳单调，但末事件后文件仍有写入，开发路径事件文件含重复复制块，且没有哈希链或外部时间锚。
4. **多个 Bug 的证据指针错误。** F-R53-04、F-R53-05 在包内声明的证据位置并不含所称失败现象；真实原始证据在包外的较早 RunStamp 目录中。

因此，`RUNTIME-53_最终执行报告.md:320` 的「上述 12 项全部有充分证据」不成立。

> **即使主线 PASS，本报告也不认可 L-2 / L-3 / T-JOB-03 通过。** 本次主线判 FAIL，更不构成对这三项的升级。L-2 时间线可信性、L-3 证据完整性/独立观察、T-JOB-03 均仍应维持 **INSUFFICIENT_EVIDENCE**；L-3「内核读取真实性」仅可保留原有的单维 PASS，不能扩张为证据独立性或完整性通过。

---

## 1. 复核范围与方法

### 1.1 范围

复核覆盖 `review-package\` 下全部 **69 个文件**：

- 5 份轮次报告/索引及任务书；
- `PACKAGE-MANIFEST.txt`、`SHA256SUMS`；
- `impl\` 下 7 个脚本/批处理文件，仅静态阅读；
- `evidence\` 下 6 个子目录、54 个证据文件。

对 69 个文件全部做了枚举和 SHA256 读取；对报告、脚本、JSON、JSONL 逐份阅读或结构化解析。体积较大的 Watchdog verdict 通过字段和采样点解析复核，而不是只采信报告摘要。

按任务线索，另只读核对了包外权威证据根及较早 RunStamp 目录，用于判断包内缺失的开发路径证据是否真实存在。包外材料不被当作包内已包含的证据，报告中明确区分「包内可判」与「需外部路径才能判」。

### 1.2 使用的方法

使用的操作均为只读操作，主要包括：

- `Get-ChildItem`：枚举文件、目录、长度和时间戳；
- `Get-FileHash -Algorithm SHA256`：复算包内文件、权威证据和轮次根文件哈希；
- `Get-Content`、`Select-String`、`Measure-Object`：读取和检索文本；
- `ConvertFrom-Json`：逐行或整文件解析 JSON/JSONL；
- `Compare-Object`：比较清单、文件集合和复核前后哈希快照；
- `Test-Path`、`Get-Item`：验证证据路径是否存在及读取文件元数据；
- .NET `ReadAllText` / `ReadAllLines` / `ReadAllBytes`：按 UTF-8 正确读取中文路径、检查 BOM 和原始字节；
- 只读 Git 命令 `status` / `diff` / `log` / `ls-files` / `cat-file`：核对 `wd-lib.ps1` 的版本与工作树状态，未做任何 Git 写操作。

**没有执行** `impl\r53-*.ps1`、`probe-run.cmd`、`run-task02.cmd`；没有启动 Worker、Watchdog 或 Launcher；没有创建账户/组、修改 ACL、创建 `F:\DSH\DSH-DATA`、终止进程或写入被审查目录。

### 1.3 机械校验结果

| 校验 | 结果 | 复核解释 |
|---|---|---|
| 包内文件数 | **69** | 与任务线索一致 |
| `PACKAGE-MANIFEST.txt` 条目 | **68** | 清单未列入 `PACKAGE-MANIFEST.txt` 自身 |
| 清单哈希复算 | **68/68 一致** | 无缺失、无哈希不匹配 |
| 包内 `SHA256SUMS` | **236 条** | 以 `RUNTIME-53\` 轮次根为基准复算，**236/236 一致** |
| `SHA256SUMS` 在包内可解析性 | **12 条可解析，224 条不可解析** | 它是轮次根清单，不是包内自洽清单；包内完整性应使用 `PACKAGE-MANIFEST.txt` |
| 包内 6 个 evidence 目录与权威证据根 | **54/54 字节一致** | `00_baseline`、`01_orchestration`、两个 final 任务目录、`05_reports`、`06_a0a1` |
| 包内 7 个 impl 文件与轮次 `impl\` | **7/7 字节一致** | 包内脚本确为原脚本副本 |
| 复核结束后再次复算清单 | **68/68 一致** | 与复核开始时相同 |

`PACKAGE-MANIFEST.txt` 未自列并不表示其 68 条内容有误，但意味着清单自身的完整性需要包外锚定；本次以复核前后独立复算解决本报告的边界自证。

---

## 2. 12 项逐项判定表

> 下表的 PASS 均只覆盖表中写明的范围，不扩张为 OS 隔离、最小权限、无逃逸后代或时间线不可篡改。

| # | 验收项 | 判定 | 具体文件、字段与判断 |
|---|---|---|---|
| 1 | Main 调度 | **PASS** | `impl\r53-main.ps1` 单脚本依次完成工作区创建、输入写入与哈希、dispatch、launcher/watchdog 启动、收集、验收、集成和收尾。`02_task-01_final-normal\main-progress.log` 的 `S3-launch` 至 `S11-residual` 与 `events.jsonl` 的 `TASK_CREATED`→`FINALIZED` 顺序吻合。证据支持「一次脚本运行自动走完流程」，不是人工逐次替 Main 执行各阶段。 |
| 2 | Worker 执行 | **PASS** | `02_task-01_final-normal\worker.stdout.jsonl` 共 57 行、11 次 `tool_call`，含 `read input.txt`、`Get-FileHash`、`write out/summary.json` 和自查哈希。`write` 调用内容逐字等于归档的 112 字节 `summary.json`；其实际 SHA256 为 `5BBD7FFE…D44357`，与 Worker 自查、Main 记录一致。`final.reason.kind=completed`。因果链在 TASK-01 成立。 |
| 3 | 输入保护 | **PASS（端点口径）** | 两个任务的 `main-review.json` 均有 `inputSha256AtHash = inputSha256Now = 5885A457…FCE116`；包内 `input.txt` 当前复算也为该值。比较的是 **Main 派发前计算并保存在内存中的值** 与 **Main 验收时重新读取文件计算的值**。这证明两个端点一致，不排除中途修改后恢复，也不是连续防篡改证明。 |
| 4 | 输出验证 | **PASS（仅流程独立，非权限独立）** | `r53-main.ps1:458-460` 由 Main 读取输出并检查 `sumIs41`、`sourceLinesIs5`、`outputHashMatchesInput`；TASK-01 `main-review.json.checks` 五项全 true，`verdict=ACCEPTED`。这些结果不是直接复制 Worker 的 `status`。但「Worker 无法写 `main-review.json`」不能作为安全结论：Worker 与 Main 同账户且为 `danger-full-access`，没有 OS 权限边界；本次只能确认 Main 代码自己生成验收文件，未观察到 Worker 篡改。 |
| 5 | 任务状态分离 | **FAIL** | 字段层面确实分离：TASK-01 `task-final.json` 有 `workerStatus=COMPLETE`、`mainVerdict=ACCEPTED`；TASK-02 为 `FAILED_OR_INTERRUPTED`、`REJECTED`。**但任务书指定的关键证明不成立**：TASK-02 `worker.stdout.jsonl` 仅 8 行，无 `final`、无 Worker 自报 COMPLETE；主报告第 125、307 行所称「Worker COMPLETE 但 Main REJECTED」与原始证据冲突。并且 `r53-main.ps1:472` 为 `if ($review.checksAllBooleanPass -and -not $injected) { 'ACCEPTED' } else { 'REJECTED' }`，inject 模式即使检查全过也会 REJECTED。 |
| 6 | 集成 | **PASS** | TASK-01 `integration.json`：`integrated=true`、`byteIdentical=true`，源和目标均为 `5BBD7FFE…D44357`；实际复算 `task-workspace\out\summary.json` 与 `integration\summary.integrated.json` 相同。TASK-02 `integration.json` 为 `accepted=false`、`integrated=false`、`destination=null`，归档的 `integration\` 为空，且 `out\summary.json` 不存在。被拒交付物未被集成。 |
| 7 | 故障注入 | **PASS** | TASK-02 事件 `FAILURE_INJECTED`：`workerPid=31180`、`workerStartUtc=2026-12-05T09:23:21.7350611Z`、`runEvidenceObserved=true`、`toolCallsBeforeKill=1`、`terminateOk=true`、`win32=0`。Watchdog 采样在 09:23:43.653 仍见根进程存活，09:23:44.084 已消失；Worker 流在注入前已有真实 `read` 调用。不是刚启动即杀，也不是只写一条注入声明。 |
| 8 | Watchdog | **PASS（限本次 Job 检测语义）** | TASK-02 `watchdog-record.json` / `watchdog-verdict.json`：`openedJob=true`，`fingerprint.proven=true`，`observed=expected=35746`，`limitFlags=8`；检测为 `ABNORMAL / worker_lost_job_nonempty`，`jobPidCount=4`。指纹和内核 PID 列表支持同一 Job 对象。代码对 Worker 消失且 Job 排空走 `NORMAL_CLOSE`，对宽限后仍非空走 ABNORMAL；因此它不是「任何 Worker 崩溃都必判异常」的通用证明，短寿命后代自行排空时会有意走正常关闭。 |
| 9 | PID 回收 | **PASS（严格限定为本次 Job PID 列表成员）** | `reclaim.membersBefore` 为 4 个成员：pid 25048、29440（ping）及 26516、12252（conhost），均带 `pid/startUtc/path`；`memberCountBefore=4`、`terminateAttempted=true`、`terminateJobOk=true`、`pidsAfter=[]`、`survivors=[]`。Main 的 `extraJobMembers[*].reclaimed=true`。这证明 **Job 成员回收**，不证明 Worker 崩溃遗留后代回收，也不证明无逃逸。 |
| 10 | 事件流 | **FAIL（按“完整、可回放、写入瞬间”整体验收口径）** | 子维度通过：权威 `events.jsonl` 无 BOM、37 行、逐行严格解析 0 错误、时间戳单调；末行后恰有 LF，字节数 22558 与 37 行相加一致。**但整体不达标**：31 条非空 `evidencePath` 全部指向不存在的 `02_task-01_R53-…` / `02_task-02_R53-…`（0/31 可直接解析），6 条路径为空；18 条 `sha256` 为空。19 条带哈希的事件可按归档同名文件人工对应，但不能沿事件路径自动回放。文件 mtime 比末事件晚 **38.66 秒**，说明末事件时间戳后仍有写入；这本身不证明伪造，却使「末事件即最后写入」不能成立。开发路径流还存在 eventId 完全相同的复制块，不能算作独立事件记录。 |
| 11 | 证据归档 | **FAIL** | 机械完整性有亮点：包清单 68/68、轮次根 SHA256SUMS 236/236、包内 54 个证据与权威根一致。**但完整性和可复核性声明不满足**：包内缺 attempt1/2-3/4/5、rev1、rev2 等开发路径证据；`SHA256SUMS` 在包内 224/236 不可解析；事件路径 0/31 可解析；`RUNTIME-53_最终执行报告.md:443` 把 `wd-lib.ps1` 写成 **19504 B / `2C9D9D56…`**，实际为 **34450 B / `0B234BEC…001D`**，实际值与 R52 manifest 一致。清单没有为每份证据记录时间戳，报告「每份证据有路径 + SHA256 + 时间戳」也过宽。 |
| 12 | Bug 登记 | **PASS（真实性与失败记录保留维度），但登记质量有缺陷** | 外部权威证据根确实保留 F-R53-01~05 对应材料：workspace-write 失败、自然排空、陈旧 verdict、首采 TIMEOUT、路径截断均有真实失败记录；失败目录时间早于 Bug 登记报告，未见「为 PASS 删除失败记录」的证据。**但** F-R53-04/05 的包内证据指针错误，且 TASK-01 prompt 缺步骤 6、无 helper 却要求 `helperPid` 的缺陷未登记。因此本项 PASS 不表示登记完整、引用准确，也不表示只有 5 个可登记问题。 |

### 关于 `terminateWin32=183`

TASK-02 `reclaim.terminateJobOk=true`，同时 `terminateWin32=183`。`r53-watchdog.ps1:260` 在 `TerminateJobObject` 后无条件调用 `GetLastWin32Error()`。Win32 API 成功返回非零时，除非 API 明确约定，否则 last-error 值可以是此前调用遗留值，不能据此判回收失败。这里 `pidsAfter=[]`、`survivors=[]` 支持回收实际成功。

所以：

- `183` **不是回收失败证据**；
- 但主报告第 269 行写「`TerminateJobObject`：true，`win32=0`」是**明确的事实错误**；
- 更稳妥的实现应只在 API 返回失败时读取 last-error，或把成功时的字段标为「未定义/不适用」。

---

## 3. Q1～Q5 独立回答

### Q1：Worker 使用 `danger-full-access` 是否有证据？是否被淡化？

**回答：降级事实有证据，且主报告有主动披露；但“完全不可用”和 A/B 严格同条件的表述略有扩大。**

- 包内 `dispatch.json` 两任务均明确 `permissionMode=danger-full-access`，`workerArgumentLine` 也含该参数。
- `evidence\05_reports\probe1-wsw-raw.txt` 中，`pwsh` 调用在命令运行前返回 `SandboxPreparationError / SANDBOX_PREPARATION_FAILED`，原始错误为 `SetNamedSecurityInfoW failed (Win32 5)`。
- `probe2-dfa-raw.txt` 中同一哈希命令成功返回 `FEFA4A75…B6346`。
- 主报告 §0 第 26 行、§7、§10 RK-1 和 §12 均明确声明不是最小权限；未发现主报告暗示已经在最小权限下运行。`EVIDENCE-INDEX.md:34-35` 也明确写 `R53 therefore does NOT claim least-privilege execution`。

但两个探针的 cwd 不同：probe 1 为 `F:\DSH\tmp\r53-wsw-defect`，probe 2 为 `F:\DSH\tmp\r53-wsw-control`；报告没有给出两个输入文件的 SHA256 来证明「同一输入字节」。因此它足以证明 **这两个工作区上出现了权限模式相关差异**，不足以单独证明本机所有 workspace-write 场景、所有工具都「完全不可用」。

另外，同账户 + `danger-full-access` 意味着提示词中的「只在工作目录工作」不是安全边界。不能由此推出 Worker 实际不能读取或改写其他同账户可写文件。

### Q2：TASK-02 回收对象是不是本次 Job 成员？是否是 Worker 残留后代？

**回答：是本次 Job 成员；不是 Worker 后代。主报告在这一点上总体披露准确。**

证据链：

- `launcher-config.json.extraMembers=2`；
- `launcher-verdict.json.extraMembers[*]`：pid 25048、29440，`launched=true`、`assigned=true`，并明确写有 `attribution = created by the launcher (Main side) into the same named job; NOT a worker descendant`；
- 启动后内核 Job 列表含 Worker 根进程、两个 ping 及关联 conhost；
- Watchdog 回收前 `membersBefore` 含上述 ping/conhost，回收后为空。

主报告 §0、§3.2、§10 RK-3 均明确「不是 Worker 派生的残留后代」，没有把这两个 ping 误写成 Worker 后代。因此：

- **「Job 成员回收」成立；**
- **「Worker 崩溃遗留后代回收」不成立，且本轮没有真实构造出该场景。**

Watchdog 采样还显示，Worker 根进程死后，Job 内曾存在的 Worker 相关后代 22004、27688、15248、30836 约在 2.3 秒内自行排空；最终剩下的 4 个才是 launcher 侧成员。这与 F-R53-02 的现象一致，也进一步说明最终回收对象不能拿来替代 Worker 孤儿后代场景。

### Q3：`residualCount=0` 是否被过度解读？

**回答：主报告通过 `escapeClaim` 和 RK-4 做了必要限制，未发现正式声称“已证明无逃逸后代”；但该字段的覆盖面很窄，不能独立理解成整机无残余。**

`r53-main.ps1:557` 的残余检查遍历的是 `launcher-verdict.json.membershipAfterLaunch.members`，即启动后一次快照中的成员，不是整个运行期间所有曾出现过的进程。TASK-02 的 `residualCount=0` 因而不覆盖：

- 启动快照之后出现、检查之前已经离开的进程；
- 在内核 Job PID 列表获取前已离开 Job 的后代；
- 未被 launcher 快照记录的短寿命进程。

`task-final.json.escapeClaim` 明确写 `NOT PROVEN`，主报告 §0 第 29 行也写「未证明无逃逸后代」。这一限定应保留。§0 摘要中的「全部成员……消失」只能理解为「内核列表中捕获的全部成员」，不能扩大为所有后代或所有可能逃逸进程。

### Q4：F-R53-03 / 04 / 05 是否事后补救、先写结论再补证据？

**回答：在权威证据根中能找到早于最终报告的真实失败记录，没有足够证据认定为先写结论再补证据；但包内引用有实质性错误，且包内不能独立支撑全部结论。**

| Bug | 包内可判性 | 外部核对结果 |
|---|---|---|
| F-R53-01 | **包内可判，限两次探针** | probe 1/2 原始流在包内；但 cwd 不同、输入同字节未哈希证明 |
| F-R53-02 | **需外部目录才能完整判定** | `02_task-02_attempt1_natural-drain\watchdog-verdict.json` 显示 Worker 消失后 Job 从 4→3→0，最终 NORMAL_CLOSE；最终 TASK-02 的采样也再次显示 Worker 后代自行排空 |
| F-R53-03 | **包内事件流可部分支持，完整目录在外部** | `events.attempts-1-3.jsonl` 有 `WITNESS_STARTED openJobWin32=1008`、`FAILURE_INJECTED win32=87`；外部 attempt2-3 的 launcher 实际 rootPid=33636，而 watchdog-config 仍指旧 Worker 31140，支持陈旧 verdict 污染 |
| F-R53-04 | **包内声明的证据位置错误，需外部路径** | 包内 `events.attempts-1-3.jsonl` 没有任何 timeout；真正证据在 `evidence\20261205T075126Z\01_orchestration\events.jsonl` 的 `WATCHDOG_DETECTED status=timeout`，对应 verdict 仅 1 个采样点、Worker 仍 alive、maxSeconds=420，符合首采误判 |
| F-R53-05 | **包内声明的证据位置错误，需外部路径** | Bug 登记指向 `02_task-01_firstnormal-run_rev1/launcher.stdout.txt`，但该文件实际为 `LAUNCH_RESULT=OK rootPid=7264`；真正 `CreateFileW failed for Harness\DeepSeek, win32=3` 在 `evidence\20261205T074334Z\02_task-01\dbg3.out`，并由 `dbg3-verdict.json.error` 佐证 |

这些失败记录的运行时间早于最终报告和 Bug 登记，支持「运行中遇到后修复」的时间顺序。不过，由于 L-2 未关闭，本轮材料不能构成对时间线不可篡改的独立证明。

### Q5：L-2 / L-3 / T-JOB-03 有没有被偷偷升级？

**回答：没有发现文本上的偷偷升级。**

- 主报告 §0 第 35～39 行：三者均标为 `INSUFFICIENT_EVIDENCE（未升级）`；
- §6.2 第 326～330 行再次保持同样状态；
- RK-5、RK-6 明确承认证据由同一主体写入、事件流可事后追加；
- L-3 只对「内核读取真实性」保留单维 PASS。

但「没有偷偷升级」不等于这些维度实际通过。本次发现的事件路径失效、末事件后写入、复制事件块和无外部时间锚，恰恰说明 L-2/L-3 不能因 TASK-01 成功而升级。

---

## 4. 被夸大、失实或回避的地方

### 4.1 最严重：TASK-02 的「Worker COMPLETE 但 Main REJECTED」失实

**原文：**

> `RUNTIME-53_最终执行报告.md:125`：「TASK-02 恰好证明了这个分离：Worker 报了 `COMPLETE`……但 Main 仍判 `REJECTED`」  
> `RUNTIME-53_最终执行报告.md:307`：「TASK-02 证明 Worker `COMPLETE` 仍可被 Main `REJECTED`」

**判断：** 与原始证据直接冲突。TASK-02 没有 `final` 记录，没有 COMPLETE 自报，`task-final.json` 反而记录 `FAILED_OR_INTERRUPTED`。代码还在 inject 模式强制 REJECTED。这里不是措辞略不严谨，而是验收项的关键论据不成立。

### 4.2 「Worker 无法写 `main-review.json`」把流程安排说成了权限事实

**原文：** `RUNTIME-53_最终执行报告.md:125`。

**判断：** Main 的代码路径确实自己生成该文件，Worker 提示词也没有授权其生成 Main verdict；但同账户、`danger-full-access` 下没有 OS 级写入阻止。应改为「本次流程中由 Main 生成，未观察到 Worker 改写」，不能写成绝对能力否定。

### 4.3 `TerminateJobObject win32=0` 与原始字段不符

**原文：** `RUNTIME-53_最终执行报告.md:269`。

**原始证据：** `watchdog-verdict.json.reclaim.terminateJobOk=true`、`terminateWin32=183`。

**判断：** 回收仍可判成功，但报告列错了原始值。应如实写 183，并解释成功返回时 last-error 不具有失败语义。

### 4.4 冻结库的大小和哈希写错

**原文：**

> `RUNTIME-53_最终执行报告.md:443`：`wd-lib.ps1`，19504 字节，`2C9D9D5611…022AF`。

**实测：** 34450 字节，`0B234BEC2B4032FE18A8BE6D01661AE00A38DC4CBC57A0DB73F06A556393001D`；该实际值与 R52 `reviewer-package-manifest.txt` 一致，且 Git 工作树未显示该文件被修改。

**判断：** 「R53 未修改冻结库」这一结论有独立支持，但报告给出的哈希证据本身错误，不能用于复核。

### 4.5 F-R53-04 的证据索引错误

**原文：**

> `EVIDENCE-INDEX.md:18`：`events.attempts-1-3.jsonl   early attempts incl. the UTC/local TIMEOUT bug`  
> `RUNTIME-53_Bug登记.md:207`：称可在该文件看到 `WATCHDOG_DETECTED [timeout]`。

**判断：** 该文件实际 0 条 timeout。真 TIMEOUT 在较早的 `20261205T075126Z`。Bug 本身有证据，但交付包给 Reviewer 的检索路径是错的。

### 4.6 F-R53-05 的证据索引也错误

**原文：** `RUNTIME-53_Bug登记.md:247` 指向 `02_task-01_firstnormal-run_rev1/launcher.stdout.txt`。

**判断：** 该文件是启动成功记录，不含路径截断错误。真实失败在 `20261205T074334Z\02_task-01\dbg3.out`。这会让只读包内复核者无法按登记定位原始失败。

### 4.7 「完整回放、非事后补造、时间戳来自写入瞬间」证据不足

**原文：**

> `RUNTIME-53_最终执行报告.md:187`：「完整回放（实际顺序，非事后补造）」  
> `RUNTIME-53_最终执行报告.md:232`：「事件流完整、按实际发生顺序、可回放。每条事件的时间戳来自写入瞬间，不是任务结束后回填。」

**判断：**

- `Add-R53Event` 的确在函数被调用时获取当前 UTC，但这只能证明代码写法，不能独立证明每次调用都恰在事实发生瞬间；
- 31 条 evidencePath 全部失效，不支持原路径自动回放；
- 文件 mtime 比末事件晚 38.66 秒，至少有末事件之后的写入；
- 无哈希链、无 append-only 保护、无外部时间锚；
- `events.rev2.jsonl` 与 `events.task01-rev1.jsonl` 有 eventId 完全相同的重复块。四个事件文件合计 182 行，仅 145 个不同 eventId，其中 37 个重复；`events.rev2.jsonl` 前 21 行与 `events.task01-rev1.jsonl` 第 17～37 行逐行相同，后者前 16 行又与 attempts 文件前 16 行相同。这是复制产物，不是独立观察到的新事件。

这些事实**不能直接证明权威 37 条被伪造**，但足以否定「非事后补造已经由证据证明」这种绝对说法。

### 4.8 「每份证据有路径 + SHA256 + 时间戳」「原始证据及 SHA256 完整」过宽

**原文：** `RUNTIME-53_最终执行报告.md:313、557`。

**判断：** 包清单提供路径和哈希，但没有逐文件时间戳；18/37 条事件 sha256 为空；包内缺开发路径原始目录；轮次根 SHA256SUMS 不能直接在包内使用；还存在上述错误哈希。机械哈希正确不等于证据语义完整。

### 4.9 开发路径事件文件的 BOM 缩小了「0 解析错误」的适用范围

权威 `events.jsonl` 无 BOM，逐行严格解析确为 0 错误；但 `events.rev2.jsonl` 和 `events.task01-rev1.jsonl` 首字节均为 `EF BB BF`。不去除 BOM 而直接把首行交给严格 JSON 解析器，首行会失败。

因此「0 解析错误」只能无保留地用于权威 `events.jsonl`，不能扩展为包内所有事件流均可被严格逐行 JSON 解析。

### 4.10 Prompt 缺陷未登记为 Bug

TASK-01 `worker-prompt.txt` 的步骤编号为 1、2、3、4、5、7，缺 6；同时要求最终返回 `helperPid`，但 normal 模式没有启动 helper 的步骤。Worker 最终只能返回 `helperPid:null`，并在 reasoning 中反复寻找不存在的 `out/helper.pid`。

这说明任务提示词本身存在未登记缺陷。它没有阻止 TASK-01 的摘要生成，但消耗了 Worker 多轮工具调用，也说明「5 个 Bug」不是完整的问题清单。未登记不等于故意隐瞒；本报告只认定登记不完整。

### 4.11 包内脚本不能独立复跑

`r53-launcher.ps1:24`、`r53-watchdog.ps1:28` 等脚本 dot-source `..\..\..\impl\watchdog\wd-lib.ps1`。在原轮次 `impl\` 下可解析到 `runtime-001\impl\watchdog\wd-lib.ps1`；在 `review-package\impl\` 下则解析到不存在的 `runtime-001\rounds\impl\watchdog\wd-lib.ps1`。

因此包内脚本可静态审阅，但包不是独立可重放实现包。复核未尝试执行它们。

---

## 5. 证据不足之处及补齐要求

### 5.1 缺「Worker COMPLETE、Main 基于交付物独立 REJECTED」的有效实例

**当前缺口：** TASK-02 无 COMPLETE，且 inject 模式无条件 REJECTED。

**需要：** 在非 inject 模式下让 Worker 正常产生 `final.reason.kind=completed` 和 `status=COMPLETE`，同时留下不符合验收规则的交付物；Main 必须因独立检查失败而 REJECTED。保留完整 Worker 流、Main 五项检查和 verdict，且验收代码不能靠 `-not $injected` 直接决定结果。

### 5.2 缺 Worker 崩溃遗留后代的真实回收场景

**当前缺口：** 最终回收的是 launcher 侧 ping/conhost；Worker 后代在根进程死后约 2～3 秒自行退出。

**需要：** Worker 自己启动 helper，先用内核 Job 列表和 `pid+startUtc` 证明 helper 是 Worker 运行期间产生的 Job 成员；终止 Worker 根进程后，helper 必须仍存活；随后由 Watchdog 回收并逐项复核。若本机 Worker 的进程生命周期管理使该场景不可构造，应明确把该能力列为未验证，而不是用 launcher 成员替代后升级结论。

### 5.3 缺事件流写入时真实性与不可追加性的独立锚

**当前缺口：** 只有同一主体写入的 JSONL；末事件后仍有写入，开发流有复制块，路径已失效。

**需要：** 至少在事件写入时建立外部只读/append-only 锚或哈希链，保留每条事件的顺序号和前序哈希；任务目录改名时生成正式映射，而不是留下悬空路径；解释并记录末事件后的 38.66 秒写入来源。没有这些材料，L-2 不能升级。

### 5.4 包内证据不是自洽的完整复核包

**当前缺口：** 开发路径目录只在权威根；`SHA256SUMS` 的路径基准不是包根；事件 evidencePath 指向旧目录名。

**需要：** 二选一：

1. 把支撑 F-R53-02/03/04/05 的原始失败证据完整纳入包内，并生成以包根为基准的清单；或
2. 明确声明包依赖外部权威根，提供逐条「包内文件 ↔ 权威根文件」映射及双方哈希，不能宣称包内独立完整。

同时应单独锚定 `PACKAGE-MANIFEST.txt` 自身，并修正所有错误路径、大小和哈希。

### 5.5 workspace-write A/B 尚未做到严格单变量

**当前缺口：** 两次探针 cwd 不同，输入相同仅靠文字声明。

**需要：** 使用同一工作区、同一输入文件并在两次探针中记录输入 SHA256；或至少对两个 cwd 的输入分别给出相同哈希，并排除目录 ACL 差异。结论应限定到实测路径和实测工具。

### 5.6 无逃逸后代仍不可判

**当前缺口：** 只检查一次启动快照和回收时内核列表中的成员。

**需要：** 持续 Job accounting、外部进程血缘观察或等效机制，覆盖短寿命和已离开 Job 的进程。`residualCount=0` 本身永远不能替代该证明。

---

## 6. 总体判定与继承结论

### 6.1 R53 主线

**FAIL。**

理由不是「缺乏所有证据」，而是：

- 有多项核心运行事实被真实证据支持；
- 但任务书第 5 项的指定证明与原始记录直接相反；
- 第 10、11 项按 Main 自己声明的「完整、可回放、每份证据可校验」口径不达标；
- 最终报告包含多处可被原始文件直接证伪的字段、路径和哈希。

因此不能给出「主线 PASS（有限制）」。更准确的表述是：

> **TASK-01 正常 2-Agent 流程在流程层面跑通；TASK-02 证明了真实故障注入与 Job 成员回收；但 R53 作为整套交付与验收结论未通过独立复核。**

### 6.2 必须继承、不得升级的结论

| 项目 | 本报告结论 |
|---|---|
| L-2 时间线可信性 | **INSUFFICIENT_EVIDENCE** |
| L-3 证据完整性 / 独立观察 | **INSUFFICIENT_EVIDENCE** |
| L-3 内核读取真实性 | 仅保留原有的单维 **PASS**，不得外推 |
| T-JOB-03 | **INSUFFICIENT_EVIDENCE** |
| Worker 崩溃遗留后代回收 | **未证明** |
| 无逃逸后代 | **未证明** |
| 最小权限运行 | **未实现，本轮为 danger-full-access** |
| OS 级隔离 | **未实现，同账户同会话** |

**显式声明：即使主线 PASS，本报告也不认可 L-2 / L-3 / T-JOB-03 通过。**

---

## 7. 复核边界自证

### 7.1 前后两次全量哈希快照

复核开始时，对 `review-package\` 递归全部文件按相对路径排序，逐文件计算 SHA256，写入：

- `F:\DSH\review\r53-final\_baseline-hashes.txt`

复核结束时，用同一方法再次全量复算，写入：

- `F:\DSH\review\r53-final\_final-hashes.txt`

结果：

| 项 | 结果 |
|---|---|
| 前行数 | **69** |
| 后行数 | **69** |
| `Compare-Object` 差异 | **0** |
| 前快照文件 SHA256 | `583483F85A4597738A112B9DB27575DE6BB6C017BEA84DFE36C1D0A2701B7FAB` |
| 后快照文件 SHA256 | `583483F85A4597738A112B9DB27575DE6BB6C017BEA84DFE36C1D0A2701B7FAB` |

关键被审查文件前后值也一致：

| 文件 | 前后共同的 SHA256 |
|---|---|
| `PACKAGE-MANIFEST.txt` | `F40F199CEBDF324C1B7EBC837C2CFA111A0805C8FCF109CA9BAE07DA8B0B7F91` |
| `SHA256SUMS` | `6A2647252FF855A361470D6CA0FB129FADE7CB12FD189D12F4D12186CFD74633` |
| `evidence\01_orchestration\events.jsonl` | `3AFB14A5FC8C48BBFCF772062ECBFF88335BB4E425AC26EC36032A6E7D950553` |

复核结束后再次按 `PACKAGE-MANIFEST.txt` 全量复算，仍为 **68/68 一致**。

### 7.2 操作边界声明

- 未修改、删除、重命名 `review-package\` 下任何文件；
- 未执行包内任何 `.ps1` 或 `.cmd`；
- 未启动新的 Worker、Launcher、Watchdog 或 DSH 任务；
- 未创建/删除账户或组，未修改 ACL/DACL/SACL，未创建 `F:\DSH\DSH-DATA`；
- 未杀进程，未做 Git 写操作；
- 仅在 `F:\DSH\review\r53-final\` 写入本报告及上述两份复核工作快照。

前后 69 个文件的逐路径、逐 SHA256 快照完全相同，证明本次复核期间被审查包未被本 Reviewer 改动。

REVIEW_DONE