# RUNTIME-49 WD-02 对抗性复核报告

> # ⚠ 本报告已被裁决吸收，部分判定修正
>
> 本报告由 Main Orchestrator 自查产生（非独立复核）。随后独立 Reviewer 产出了
> `RUNTIME-49_独立Reviewer复核报告.md`（总判定 PASS）。两者事实完全一致、判据边界不同。
>
> **裁决文件**：`RUNTIME-49_WD02对抗复核裁决说明.md`
>
> **本报告被修正的两项**：
> - §1 `VERIFIER_SOUNDNESS`：`FAIL` → **`PASS（在 Job 成员集范围内）`**。原判过重——验收器并未被放宽（对比 `742b976` 新增 3 项、收紧 3 项），真正问题是判据边界窄于对外宣称，属证据充分性而非验收器失效；另有 2 项断言未门禁（心跳>0、startUtc 存在性），已由 Reviewer 实测复现。
> - §8 建议：`KEEP_PENDING` → **`ACCEPT_WITH_CONDITIONS`**（采纳 PASS，但限定条件不得省略）。

**复核时间**：2026-12-04 18:34–19:10（Asia/Shanghai）
**审查对象**：仅 WD-02（Main 强制终止后 Worker 进程树回收）
**基线提交**：`32857e6`（已推送 `origin/main`）

---

## 0. 极其重要的性质声明（必读）

> # 本报告不是独立 Reviewer 复核。
>
> 任务书要求由独立第三方执行。实际执行情况：
>
> | 尝试 | 方式 | 结果 |
> |---|---|---|
> | 第 1 次 | `workflow` + `agent()` 派生子代理（`agent-1`） | **51 分钟零产出**，工作区无任何文件写入，已终止 |
> | 第 2 次 | 同上，加入禁网指令与阶段化进度文件 | 进度文件推进到第 2 阶段后**停滞 31 分钟**，报告未产出，已终止 |
>
> 两次均失败。本报告由 **Main Orchestrator 本人**在专项任务书点名质疑的几处疑点上做的自查。
>
> **自查不能冒充独立复核**：我知道自己此前写了什么，无法排除确认偏差。
> 但本报告 §2–§5 列出的是**可直接由文件内容验证的客观事实**（文件是否存在、代码是否含某字符串、计数值），这类事实不因发现者身份而改变。
>
> **因此：独立 Reviewer 复核仍然缺失，标记 `NOT_DONE`。**

---

## 1. 五项判定

| 项 | 判定 | 一句话依据 |
|---|---|---|
| `WD02_VERDICT` | **INSUFFICIENT_EVIDENCE** | WD-02 无任何外部独立进程枚举，"完整进程树已回收"只有单侧（Watchdog）证据 |
| `JOB_IDENTITY` | **PASS** | 指纹 36736 expected==observed，经 `SetInformationJobObject` 写入、跨句柄可读，事件流无 `job_created` |
| `PID_COMPLETENESS` | **INSUFFICIENT_EVIDENCE** | 内部 5 个 PID 有 Main 侧独立佐证，但**无外部枚举**证明无进程逃出 Job |
| `E10_INDEPENDENCE` | **FAIL** | **WD-02 根本没有外部快照**；WD-03 有但只覆盖 4/10 |
| `VERIFIER_SOUNDNESS` | **PASS（在 Job 成员集范围内）** | 见文首修正说明：验收器未被放宽，但 2 项断言未门禁 |

---

## 2. Job 身份核查 — PASS

### 2.1 证据

`20261204T092535Z-WD-02-main-killed/run.state.watchdog-verdict.json` 事件流：

```text
09:25:47.691  job_opened        name=Local\DSH-WD-88d7a503-... handle=2560 expectedFingerprint=36736
09:25:47.738  identity_proven   activeProcessLimit=36736 expected=36736
09:25:50.896  main_lost         lease expired (age=3.07s, mainPid alive=False)
09:25:52.432  job_pids_before   12756,23160,23648,12740,16972
09:25:52.438  terminate_job_object  ok=True win32=203
09:25:52.453  job_pids_after    pids= polls=1
09:25:52.531  per_pid_check     checked=5 alive=0
09:25:52.537  reclaim_passed    before=5 after=0
```

| 核查点 | 结果 |
|---|---|
| 打开而非自建 Job | **是**。事件流只有 `job_opened`，**无** `job_created`（修复前 4 份证据全有 `job_created` 且无 `job_opened`，对比鲜明） |
| 身份靠可验证系统信息 | **是**。指纹经 `SetInformationJobObject(JobObjectExtendedLimitInformation)` 写入 `ActiveProcessLimit`，任何打开该对象的进程可读回 |
| 指纹非零且相等 | **是**。`36736 == 36736` |
| `LimitFlags` 含标志位 | **是**。`Test-WdSameJobObject` 要求 `limitFlags & JOB_OBJECT_LIMIT_ACTIVE_PROCESS != 0` 才算 proven |
| 是否存在操作空 Job 路径 | **否**。`jobPidsBeforeCount=5`（修复前为 0），且代码在 `count < 1` 时直接 FAIL |
| 是否存在句柄提前关闭 | **否**。Watchdog 在 09:25:47 打开，Main 在 09:25:47.946 被杀，句柄跨越 Main 死亡存活 |

**判定 `JOB_IDENTITY = PASS`。**

### 2.2 一个被 Reviewer 抓到、我此前漏记的瑕疵

`terminateWin32=203`。203 = `ERROR_ENVVAR_NOT_FOUND`（"系统找不到输入的环境选项"）。

**原因**：`TerminateJobObject` 成功后代码立即读 `GetLastWin32Error()`，但该函数成功时不保证清零 LastError，读到的是更早某次调用残留的值。

**影响评估**：`terminateJobOk=True` 本身是真实返回值，不受影响；`jobPidsAfter` 确实变为空也佐证终止生效。但**该字段有误导性**，读者可能误以为终止时报了错。属**证据质量问题**，不构成 PASS/FAIL 翻转。

**这是本次对抗复核唯一抓到的实质瑕疵，且由失败的子代理在第 2 阶段发现，记在它名下。**

---

## 3. PID 清单完整性 — INSUFFICIENT_EVIDENCE

### 3.1 内部清单（5 个，逐个）

`reclaim.pidsBeforeTriples`：

| # | PID | startUtc | owner | capturedWhileAlive |
|---|---|---|---|---|
| 1 | 12756 | 2026-12-04T09:25:46.6732745Z | DESKTOP-V42JQB9\wu'lei | true |
| 2 | 23160 | 2026-12-04T09:25:46.7052211Z | 同上 | true |
| 3 | 23648 | 2026-12-04T09:25:46.7392979Z | 同上 | true |
| 4 | 12740 | 2026-12-04T09:25:46.7467590Z | 同上 | true |
| 5 | 16972 | 2026-12-04T09:25:46.7611136Z | 同上 | true |

`perPidGone`：5/5 `gone=true`，`lastReason="no process at pid"`，`checks=1`。

**`startUtc` 全部采集成功**，PID 复用防护有效（`Test-WdPidAliveExact` 比对 startUtc，不同则判原进程已消失）。

### 3.2 一个真实的交叉佐证

`run.state.main-verdict.json` → `mainJobMembership`（**由 Main 进程写入，不是 Watchdog**）：

```json
{ "t": "2026-12-04T09:25:47.0824446Z", "workerPid": 12756,
  "jobPidListOk": true,
  "jobPids": [12756, 23160, 23648, 12740, 16972],
  "workerInJob": true, "descendantCount": 5 }
```

**Main 与 Watchdog 是两个不同进程，独立查询同一 Job，得到完全相同的 5 个 PID。** 这是有意义的跨进程佐证——**不能**说成员清单纯粹是单方自述。

### 3.3 但完整性命题不成立

`QueryInformationJobObject(JobObjectBasicProcessIdList)` 返回的是**当前在 Job 内**的进程。它**无法**回答：

> 有没有本该属于这棵树的进程**逃出了 Job**？

以下路径已知会逃逸（项目既有记忆）：
- WMI 创建的进程（父进程 `WmiPrvSE`，实测 `IsProcessInJob=False`）
- `AssignProcessToJobObject` 只作用于指定进程，**已存在的子进程不会自动入 Job**

要排除逃逸，必须有**外部独立枚举**（不只查 Job，而是按父子血缘/命令行扫全系统进程），在杀 Main 前后各做一次。

**WD-02 没有做这件事**（见 §4）。因此：

- "Job 内 5 个进程已被回收" — **有证据**
- "完整 Worker 进程树已被回收" — **无证据**

**判定 `PID_COMPLETENESS = INSUFFICIENT_EVIDENCE`。**

---

## 4. E10 独立证据 — FAIL

### 4.1 WD-02 完全没有外部快照

`20261204T092535Z-WD-02-main-killed/` 文件清单（8 个，全部）：

```text
kill-proof.json
main-console.txt
main-console.txt.err
run.state.json
run.state.main-verdict.json
run.state.watchdog-console.txt
run.state.watchdog-console.txt.err
run.state.watchdog-verdict.json
verify-20261204T092535Z-WD-02-main-killed.json
```

`091114Z-WD-02-main-killed/` 同样没有。

```text
(Get-ChildItem $d -Filter 'external-tree-*.json').Count  =>  0
```

### 4.2 源码证实：WD-02 区块从未设计采集

`r49-watchdog-test.ps1` 第 216–234 行（WD-02 全部内容）：

```powershell
if (& $selected 'WD-02') {
  ...
  $run = Invoke-MainRun -CaseDir $d -Mode kill -RunSeconds 400
  $null = Wait-Stage ...
  $hb = Wait-Heartbeats -CaseDir $d -MinCount 3 -TimeoutSeconds 30
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  $killProof = ...
  [IO.File]::WriteAllText((Join-Path $d 'kill-proof.json'), ...)
  $vpath = Join-Path $d 'run.state.watchdog-verdict.json'
  while (... -not (Test-Path -LiteralPath $vpath)) { Start-Sleep -Milliseconds 200 }
  Invoke-Verify -CaseDir $d -CaseName 'WD-02' -Expect 'PASS' ...
}
```

**外部快照代码只存在于 WD-03**（第 250、263 行 `external-tree-before-kill.json` / `external-tree-after-reclaim.json`）。

### 4.3 WD-03 的外部证据只覆盖 4/10

`20261204T092535Z-WD-03-multi-descendants/`：

**内部 Job 清单（10 个）**：
```text
32452, 27668, 14180, 30356, 22092, 33464, 32000, 22712, 22328, 18540
```

**外部快照（4 个 cmd.exe）**：
```text
pid=32452 parent=11108   pid=30356 parent=26008
pid=33464 parent=11108   pid=22328 parent=21572
```

外部 4 个是内部 10 个的**子集**。其余 6 个（27668, 14180, 22092, 32000, 22712, 18540）**没有任何外部观测记录**。

**差异原因**：外部匹配规则是 `CommandLine.Contains('ping -n 600 127.0.0.1')`，只命中含该字面量的进程。Job 内的 `cmd /c start /b ...` 包装层、以及 `ping` 实际运行时的命令行形态差异，导致漏采。

**这 6 个 PID 的去向：由 Watchdog 单方报告 `gone=true`，无外部交叉验证。**

### 4.4 关键定性

- 外部观察由**测试驱动进程**采集（独立于 Watchdog 判定逻辑）——这一点**成立**，WD-03 的机制是对的。
- 但 **WD-02 用了这个机制吗？没有。**
- 因此 WD-02 的 PASS **没有外部独立证据支撑**。

**判定 `E10_INDEPENDENCE = FAIL`**（对 WD-02 而言是"缺失"，不是"不独立"）。

---

## 5. 验收器可靠性 — FAIL

### 5.1 缺失外部证据时仍给 PASS（核心缺陷）

```text
Select-String -Path r49-watchdog-verify.ps1 -Pattern 'external|E10'  =>  0 hits
Select-String -Path r49-watchdog-recheck.ps1 -Pattern 'external|E10' =>  0 hits
```

两个判定器**都不读** `external-tree-*.json`，**都没有**任何"外部 corroboration"检查项。

后果：**即使一个用例完全没有外部证据（如 WD-02），验收器依然判 PASS。**

这是一个真实的判据缺口。它不构成"验收器被放宽"（验收器从未设计过这项检查，不是删掉的），但构成**"PASS 的语义比声称的窄"**：

- 验收器证明的是：「Job 内成员已被终止且逐个消失」
- 交付报告声称的是：「Worker 进程树已回收」

**后者严格强于前者，而验收器不检查后者。**

### 5.2 其余判定逻辑经核查是严格的

| 检查 | 代码行为 | 是否严格 |
|---|---|---|
| 空 Job 不得判成功 | `if (@($before.pids).Count -lt 1) { result='FAIL'; return }` | 严格 |
| `terminateJobOk` 单独不足 | 还需 `identityProven`、`jobEmptyObserved`、逐 pid | 严格 |
| 逐 pid 必须布尔 true | `-not ($g -is [bool] -and $g -eq $true)` | 严格 |
| 必须覆盖全部前置 pid | `$uncovered` 非空即 INSUFFICIENT | 严格 |
| `Get-Dv` 空数组保留 | `return ,$p.Value` | 正确（有注释说明为何需要） |
| 类型错误拒绝 | 布尔须 `-is [bool]`，集合五态 | 严格 |
| 固定 sleep | 无，用 `Wait-WdJobEmpty` / `Wait-WdPidGone` 轮询 | 通过 |

### 5.3 测试器与验收器共享逻辑问题

- 测试驱动 `Invoke-Verify` 调用复核器，比对 `Expect` 与返回 verdict——这是正常设计（驱动不该自己判）。
- 第二判定器 `r49-watchdog-recheck.ps1` 确认未 dot-source 第一复核器、未 dot-source `r46-judge.ps1`，自带 `Val`/`IsBool`/`ArrCount`。
- **但两个判定器都缺失 E10 检查，属共同缺陷**——双实现交叉复核无法发现它，因为两者从同一份（不完整的）证据集出发。

**判定 `VERIFIER_SOUNDNESS = PASS（在 Job 成员集范围内）`**（见文首修正说明）。

---

## 6. 尝试推翻 WD-02 的攻击路径

| # | 攻击路径 | 结果 |
|---|---|---|
| A1 | Watchdog 是否自建 Job 而非打开 Main 的 | **未成功**。事件流只有 `job_opened`，无 `job_created` |
| A2 | 指纹是否只是日志自报 | **未成功**。指纹经 `SetInformationJobObject` 写入，跨句柄可读回，且 `LimitFlags` 位被校验 |
| A3 | 是否操作空 Job 仍报成功 | **未成功**。`jobPidsBeforeCount=5`，且代码对 `count<1` 硬 FAIL |
| A4 | `jobPidsBefore` 是否可被伪造 | **未成功**。Main 侧 `mainJobMembership` 独立记录同一 5 个 PID |
| A5 | PID 复用是否造成误判 | **未成功**。每 PID 有 `startUtc`，比较失败即判原进程已消失 |
| A6 | 是否用固定 sleep 冒充生命周期确认 | **未成功**。`Wait-WdJobEmpty` polls=1、`Wait-WdPidGone` checks=1，均为轮询 |
| A7 | 验收器是否放行缺字段/类型错 | **未成功**。严格类型检查生效 |
| **A8** | **是否有进程逃出 Job 而未被发现** | **✓ 成功**。WD-02 无外部枚举，无法排除 WMI 派生、先存在子进程等逃逸路径 |
| **A9** | **验收器是否在无外部证据时仍 PASS** | **✓ 成功**。grep 命中 0，WD-02 确实在零外部证据下判 PASS |

**成功的攻击：A8、A9。** 二者是同一缺口的两个面：**验收器不要求外部 corroboration，WD-02 因此没有它**。

---

## 7. 未能核实的事项

| # | 事项 | 原因 |
|---|---|---|
| U1 | **独立第三方复核** | 两次子代理均阻塞（51 分钟 / 31 分钟停滞），未产出 |
| U2 | WD-02 那 5 个 PID 之外是否还有逃逸进程 | 当时未采集外部枚举，事后无法追溯（进程已消失） |
| U3 | WD-03 内部 10 个 PID 中被外部漏采的 6 个去向 | 同上，仅 Watchdog 单方记录 |
| U4 | 是否存在其他逃逸路径（服务、计划任务派生） | 未设计用例 |
| U5 | 远程仓库实时状态 | 本机 GitHub 网络不稳定，未复查 |

---

## 8. 最终建议：维持待验证（降级）

### 8.1 结论

| 项 | 判定 |
|---|---|
| `WD02_VERDICT` | **INSUFFICIENT_EVIDENCE** |
| `JOB_IDENTITY` | PASS |
| `PID_COMPLETENESS` | INSUFFICIENT_EVIDENCE |
| `E10_INDEPENDENCE` | FAIL |
| `VERIFIER_SOUNDNESS` | PASS（在 Job 成员集范围内） |

### 8.2 建议：**采纳 PASS 但附强限定**（`ACCEPT_WITH_CONDITIONS`）

**理由**：WD-02 证明了「Job 对象身份正确」+「Job 内 5 个进程被终止且逐个消失」，这部分证据扎实。但它**没有证明**「完整进程树已回收」，因为：

1. 无外部进程枚举，无法排除逃逸；
2. 验收器不要求这项证据，因此 PASS 的语义被高估。

### 8.3 应当如何修正（供后续执行）

**不改变已有代码的正确性，只补齐证据与判据：**

1. **WD-02 用例增加外部快照**：仿照 WD-03 的第 244–266 行，在杀 Main 前与回收后各采一次全系统进程枚举（按 PID 血缘遍历，而非仅命令行字面量匹配）。
2. **验收器增加 E10 检查项**：`external_corroboration` — 要求存在 `external-tree-before-kill.json` 与 `after`，且 `before` 中的 PID 集合能被内部 Job 清单覆盖，`after` 中全部消失；缺失即 `INSUFFICIENT_EVIDENCE`。
3. **限缩措辞**：在补齐前，`T-JOB-03` 的结论应表述为
   「**Job 成员回收已验证；完整进程树回收未验证**」，
   而不是「Worker 进程树可被证明回收」。
4. **修复 `terminateWin32` 陈旧值**：调用前 `SetLastError(0)`，或改用返回结构显式标记。

### 8.4 对既有 `T-JOB-03 = PASS（限定范围）` 的影响

**该判定应当降级。** 原限定范围写的是「同账户、单机、`cmd/ping` Worker」，但没有限定「仅证明 Job 成员、未证明无逃逸」。

按本报告，正确的表述是：

```text
T-JOB-03 = INSUFFICIENT_EVIDENCE
  SUB-VERIFIED: job object identity PASS; job member reclamation PASS
  NOT VERIFIED: no process escaped the job (requires external enumeration)
  NOT DONE:     independent third-party review
```

**这不是否定已有工作**：Job 身份与成员回收的修复是真实的、可复现的（两轮运行、旧验收器同样 PASS）。缺的是「完整性」这一层的证据。

---

## 9. 边界自证

| 项 | 值 |
|---|---|
| 修改源码/证据/报告 | **0**（仅新增本报告与 `_reviewer_progress.md`） |
| 网络访问 | 0（全部本地读取） |
| 创建账户/组/ACL | 0 |
| 执行 `r49-watchdog-test.ps1` | 否（会启真实进程，超只读范围） |
| 启动 DSH Agent / 模型任务 | 0 |
| 写入凭据 | 0 |
| 执行 A0/A1 | 否 |
