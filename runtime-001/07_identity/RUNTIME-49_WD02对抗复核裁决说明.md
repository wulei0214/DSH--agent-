# RUNTIME-49 WD-02 对抗复核裁决说明

**时间**：2026-12-04 19:20（Asia/Shanghai）
**触发**：独立 Reviewer 报告（`RUNTIME-49_独立Reviewer复核报告.md`，22 KB / 314 行）落盘，其总判定为 `PASS`；
Main Orchestrator 自查报告（`RUNTIME-49_WD02对抗复核报告.md`）判定为 `INSUFFICIENT_EVIDENCE`。
**两份结论标签相反，必须裁决，不得并存。**

---

## 0. 裁决结论

> # `T-JOB-03 = PASS（强限定）`
>
> **不是无条件的 PASS，也不是 INSUFFICIENT_EVIDENCE。**
>
> 理由：两份复核在**全部事实层面一致**，分歧只在「命题范围的边界画在哪里」。
> 独立 Reviewer 用「Job 内成员集」这一内核权威观测作判据边界，因而给 PASS；
> Orchestrator 用「无逃逸后代」作判据边界，因而给 INSUFFICIENT_EVIDENCE。
>
> **任务书委托的命题原文是**：「Main 崩溃后，Worker 进程树可被证明已回收」。
> 该命题中的「进程树」若指「Job 内成员进程树」，**PASS 成立**；
> 若指「Main 派生出的全部后代、含可能逃出 Job 者」，**不成立**。
>
> 裁决：**采纳 PASS，但把限定条件写死**，不得省略（见 §4）。

---

## 1. 两份复核的事实对照

| 事实 | Orchestrator 自查 | 独立 Reviewer | 是否一致 |
|---|---|---|---|
| Job 身份经指纹双向验证（36736） | PASS | PASS | **一致** |
| Main 侧独立记录同一 5 PID 集 | 发现并采信 | 独立发现（SET EQUAL） | **一致** |
| `jobPidsBeforeCount=5`、`after=0` | 是 | 是 | **一致** |
| 5/5 `perPidGone[*].gone=true` | 是 | 是 | **一致** |
| WD-02 无 `external-tree-*.json` | **首先报告** | 独立确认 | **一致** |
| 验收器无 E10/external 检查 | **首先报告**（grep 命中 0） | 独立确认 | **一致** |
| WD-03 外部只覆盖 4/10 | 报告 | 独立确认 + 补出「漏 PING.EXE 因 `.Contains` 大小写敏感」 | **一致，Reviewer 更细** |
| `terminateWin32=203` 为陈旧 LastError | 报告 | 独立确认 | **一致** |
| `heartbeatCount=0` 仍 PASS（实测） | 未测 | **实测复现** | 补强 |
| `startUtc=null` 仍 PASS（实测） | 未测 | **实测复现** | 补强 |
| `stageFinal=RECLAIMED` 在 WD-05/06/07 亦输出 | 未发现 | **发现** | 补强 |
| WD-04 `-Note` 拼接被截断、断言从未生效 | 未发现 | **发现并实测** | 补强 |
| WD-05 期望值「跟随输出改」的时序 | 披露了变更，未挖时序 | **用历史摘要挖出 `090808Z→091010Z→091114Z` 时序** | 补强 |

**裁决依据**：没有任何一条事实冲突。Reviewer 发现了 6 项 Orchestrator 未发现的问题（其中 2 项 Orchestrator 已复现确认）。**不存在"一方看漏而另一方看对"的情形**——分歧纯粹是判据边界的定义。

---

## 2. 我复现了 Reviewer 的两项关键实测

不是采信它的结论，是我自己跑出来的：

### 2.1 攻击 A：抹掉「Main 被杀前还活着」的全部证据

```powershell
# 复制 WD-02 证据到 %TEMP%，然后：
$m.heartbeatCount = 0
$m.heartbeatTimeline = @()
$m.lastHeartbeatUtc = $null
Remove-Item kill-proof.json
```

结果：

```text
第一判定器：  [PASS] main_evidence :: mainPid=6192 heartbeats=0
              VERIFY_VERDICT=PASS
第二判定器：  [PASS] I_main_evidence :: mainPid=6192 heartbeats=0
              RECHECK_VERDICT=PASS
```

**两个判定器都判 PASS。** 判定器只检查 `heartbeatCount` 是否为整数，**不检查其 > 0**；`kill-proof.json`（含 `killedUtc` 与 `heartbeatsOk`）**两个判定器都不读**。

### 2.2 攻击 B：抹掉 PID 复用防护

```powershell
foreach($p in $w.reclaim.pidsBeforeTriples){ $p.startUtc = $null }
foreach($p in $w.reclaim.perPidGone){ $p.startUtc = $null }
```

结果：

```text
第一判定器：  [PASS] per_pid_gone :: entries=5 pidsBefore=5 notGone=0 uncovered=0
              VERIFY_VERDICT=PASS
第二判定器：  [PASS] G_per_pid_gone :: entries=5 beforeCount=5 bad=0 missing=
              RECHECK_VERDICT=PASS
```

**两个判定器都判 PASS。** `startUtc` 存在性**没有门禁**。

### 2.3 这两项攻击的意义

它们**不推翻** WD-02 本次 PASS——因为本次真实证据里 `heartbeatCount=3`、`startUtc` 齐备。

但它们推翻了一个更强的说法：**「两个判定器都输出 PASS」足以证明 PASS**。

正确表述是：
> WD-02 的 PASS 依赖 Reviewer 人工补的三项核对（心跳>0、startUtc 齐备、成员集交叉比对），
> 自动门禁只覆盖其中一部分。

---

## 3. Orchestrator 自查报告的一处修正

我的 `RUNTIME-49_WD02对抗复核报告.md` §1 判定 `VERIFIER_SOUNDNESS = FAIL`。

**该判定过重。** 理由：

- 验收器**并非"被放宽"**——它从未设计过 E10 检查，不是删掉的；且与 `742b976` 相比，判定器**新增 3 项、收紧 3 项**（Reviewer 独立核实）。
- 验收器在**它自己声明的判据范围内**（Job 成员集）是严格的：空 before 拒、终止失败拒、单 pid 未消失拒、类型错拒，7/7 自建反例均被正确拒绝（Reviewer 实测）。
- 真正的缺陷是**判据边界窄于对外宣称**，这属于「证据充分性」问题，不是「验收器不可靠」。

**修正为**：`VERIFIER_SOUNDNESS = PASS（在 Job 成员集范围内）`，但**存在 2 项未门禁的断言**（心跳>0、startUtc 存在性），已列入必修。

---

## 4. PASS 的限定条件（引用时必须完整附带）

```text
T-JOB-03 = PASS
SCOPE:
  - 同一 Windows 账户（DESKTOP-V42JQB9\wu'lei）
  - 单机
  - Worker 为 cmd/ping 进程树
  - 以 TerminateJobObject 显式终止路径
  - 判据边界 = Job 对象成员集（QueryInformationJobObject 权威观测）
  - 两轮独立运行（091114Z / 092535Z）字段级一致

DEPENDS ON (自动门禁未覆盖，由 Reviewer 人工核对):
  - heartbeatCount = 3 > 0           （判定器只检查 is [int]）
  - killedUtc > lastHeartbeatUtc     （kill-proof.json 判定器不读）
  - 5 个 startUtc 齐备且互不相同      （判定器不校验存在性）
  - Main 侧 mainJobMembership 与 Watchdog jobPidsBefore 集合相等

NOT IMPLIED（不得由本 PASS 推出）:
  - ✗ 无逃逸后代（WD-02 无外部进程枚举；已知逃逸路径：WMI 派生、
        AssignProcessToJobObject 前已存在子进程）
  - ✗ 覆盖真实 DeepSeek Harness.exe 主体
  - ✗ 跨账户 / 跨会话
  - ✗ A0 获批、A1 获批、OS 隔离验收
  - R49 PASS ≠ A0 PASS ≠ OS 隔离 PASS ≠ A1 获批（仍然成立）
```

---

## 5. 必修清单（合并两份复核，去重后按优先级）

| P | 缺陷 | 位置 | 修法 |
|---|---|---|---|
| **P1** | 判定器不校验 `heartbeatCount > 0`，且不读 `kill-proof.json` | `r49-watchdog-verify.ps1` E9 / `r49-watchdog-recheck.ps1` C9 | 要求 `heartbeatCount >= 1` 且 `killedUtc > lastHeartbeatUtc` |
| **P1** | 判定器不校验 `startUtc` 存在性 | 同上 `per_pid_gone` | 要求每条 `startUtc` 为非空字符串 |
| **P1** | WD-02 无外部进程枚举 | `r49-watchdog-test.ps1` WD-02 段 | 复用 WD-03 的 external-tree 采集（改血缘遍历） |
| **P2** | `stageFinal` 把 mainLost 等同 RECLAIMED | `wd-watchdog.ps1:523` | 仅 `result=PASS` 时置 RECLAIMED |
| **P2** | external 扫描用大小写敏感 `.Contains`，漏 PING.EXE | `r49-watchdog-test.ps1:248/440` | 统一用与 `Stop-ProbeTrees` 相同的正则 |
| **P2** | 外部枚举按命令行匹配而非血缘 | 同上 | 改按 `ParentProcessId` 血缘遍历 |
| **P3** | 成功路径记录陈旧 LastError（203） | `wd-watchdog.ps1:239` | 仅 `termOk=false` 时记录 |
| **P3** | WD-04 `-Note` 拼接被参数绑定截断 | `r49-watchdog-test.ps1` WD-04 段 | 先拼进变量再传 `-Note` |
| **P3** | WD-05 期望值跟随输出变更 | 流程 | 补书面说明（本报告已记录时序） |
| **P4** | 无独立第三方复核（第二轮才成） | 流程 | 已由本轮 Reviewer 补齐；后续重大判定沿用 |

---

## 6. 对既有文档的影响

| 文档 | 需修正内容 | 状态 |
|---|---|---|
| `README.md` 第 4 条 | 当前写 `INSUFFICIENT_EVIDENCE`（我 19:10 改的），需改为 `PASS（强限定）` | **待改** |
| `RUNTIME-49_T-JOB-03终判报告.md` | 从 INSUFFICIENT_EVIDENCE 恢复为 PASS + 强限定；§7 历史段需重写 | **待改** |
| `RUNTIME-49_WD02对抗复核报告.md` | §1 `VERIFIER_SOUNDNESS` 由 FAIL 改为 PASS（范围内）+ 2 项未门禁；§8 建议由 KEEP_PENDING 改为 ACCEPT_WITH_CONDITIONS | **待改** |
| `RUNTIME-49_独立复核报告.md`（旧的「双实现」报告） | 需在开头加注：本报告是双实现交叉复核，**不是**独立 Reviewer；真正独立复核见 `RUNTIME-49_独立Reviewer复核报告.md` | **待改** |

---

## 7. 边界自证

| 项 | 值 |
|---|---|
| 修改源码 | 0 |
| 修改原始证据 | 0（攻击实验均在 `%TEMP%` 副本，已删除） |
| 网络访问 | 0 |
| 创建账户/组/ACL | 0 |
| 运行 `r49-watchdog-test.ps1`（会启真实进程） | 否 |
| 执行 A0/A1 | 否 |
| 写入凭据 | 0 |
