# RUNTIME-52-FINAL WD-02 环境失败专项报告（TASK-05 / R52-ENV-01）

- 验收对象：`R52-ENV-01`——WD-02 真实重跑 FAIL 的归因
- 运行标识：`20261204T172902Z-WD-02-main-killed`
- 证据位置：`runtime-001/rounds/RUNTIME-52/02_EXECUTION/fresh-wd02-run/20261204T172902Z-WD-02-main-killed/`
- 报告 HEAD：`1c47c0a`；实测 HEAD：`88e84fa`
- 执行者：lead；独立复核：Reviewer-2（其 C7 小节独立复现了本报告全部关键结论）
- 执行时间：2026-12-05T12:45–13:50 +08:00
- 原始日志：`_raw/A-l3-series.ps1`、本报告 §2 的实验输出

---

## 0. 结论摘要

报告对 `R52-ENV-01` 的表述是：

> **FAIL**：reclaim 后 4 个 WPS 助手（`wpscloudsvr.exe`→`wps.exe`→2×`promecefpluginhost.exe`）存活
> `R52-ENV-01`，环境性，不作为 PASS 基线

本轮核查结论：**"环境性"这个判断方向成立，但取证与归因有误，且该 FAIL 的成因被错误地用于支撑"Job 回收失败"的叙事。**

| 分级 | 内容 |
|---|---|
| **已证实的事实** | ① 4 个进程的运行标识均早于本次运行约 380–383 秒；② 4 个 pid 全部不在 `mainJobMembership.jobPids` 中；③ `30824` 的 `ppid=20912`，而 20912 的启动时间比它晚 **384.2366 秒**——子进程早于父进程，物理不可能；④ 本轮验收时这 4 个 pid 均已不存在 |
| **有证据支持的原因** | 这 4 个是 17:22:40–43 就存在的 WPS 常驻进程；`wd-lib.ps1` 的亲子扫描仅以 `ppid` 数值相等建图，PID 回收后由本次 `cmd.exe`(20912) 复用同一 pid，导致它们被误挂进 Main 的后代闭包。**这是 PID 复用 + 无时序校验所致的误归属，不是 Job 回收失败。** |
| **尚未证实的推测** | 为何 17:22 有一组 WPS 助手在运行（推测为用户侧 WPS 常驻，无法从本证据证明其父进程） |
| **无法观察/无法确认** | ① 这 4 个进程在整个窗口内的存活轨迹（只有 before/after 两个快照）；② 17:22 时 pid 20912 的原主人是谁（无历史进程表）；③ 若存在真实逃逸后代，本证据无法区分 |

**R52-ENV-01 判定：`INSUFFICIENT_EVIDENCE`（就"是否存在 Worker 创建的进程在 reclaim 后存活"这一命题而言）；同时"这 4 个进程由本次 Worker 创建"这一具体归因判 `FAIL`（被证据否证）。**

`R52-ENV-01` **应当保留**，但其描述需要改写：它不是一个"环境噪声导致测试失败"的条目，而是一个**判定器误归属**的条目。

---

## 1. 原始记录与其完整性

### 1.1 存在的原始文件（11 个）

```
external-lineage-after-reclaim.json    3,729 B
external-lineage-before-kill.json      5,119 B
kill-proof.json                          134 B
main-console.txt                           0 B
main-console.txt.err                       0 B
run.state.json                         2,062 B
run.state.main-verdict.json            4,479 B
run.state.watchdog-console.txt           191 B
run.state.watchdog-console.txt.err         0 B
run.state.watchdog-verdict.json       14,626 B
verify-20261204T172902Z-WD-02-main-killed.json  8,120 B
```

**进程创建/退出记录：不存在。** 没有逐事件的进程创建日志（没有 ETW、没有 WMI 事件订阅、没有 Job 通知）。只有两帧快照（before-kill、after-reclaim）。这是本项证据的根本限制。

### 1.2 时间基准

```
run.state.json:
  createdUtc        = 2026-12-04T17:29:04.6289693Z
  mainStartUtc      = 2026-12-04T17:29:03.6686786Z
  watchdogStartUtc  = 2026-12-04T17:29:04.7417817Z
  mainPid           = 33572
  watchdogPid       = 34728
  workers[0].pid    = 20912
  workers[0].triple = { pid=20912, startUtc=2026-12-04T17:29:04.8093781Z, owner=DESKTOP-V42JQB9\wu'lei }
  workers[0].assigned  = true
  workers[0].resumed   = true
```

---

## 2. 关键数据与物理不可能性

### 2.1 `mainJobMembership`

```
{"t":"2026-12-04T17:29:05.2778569Z","workerPid":20912,"jobPidListOk":true,
 "jobPids":[20912,28680,26224,31832,26152],"workerInJob":true,"descendantCount":5}
```

4 个存活进程 `30824 / 33836 / 12744 / 29688` **一个都不在 `jobPids` 里**。即：它们从未是 Job 成员。

### 2.2 4 个进程的身份与时间

来自 `external-lineage-before-kill.json`（`scanUtc=2026-12-04T17:29:07.6099615Z`）：

| pid | 名称 | ppid | startUtc | 父进程 startUtc | 父−子（秒） | 相对 mainStart（秒） | 在 jobPids |
|---|---|---|---|---|---|---|---|
| 30824 | wpscloudsvr.exe | **20912** | 17:22:40.5728190 | 17:29:04.8093780 | **−384.2366** | **−383.10** | 否 |
| 33836 | wps.exe | 30824 | 17:22:42.0898210 | 17:22:40.5728190 | +1.5170 | −381.58 | 否 |
| 12744 | promecefpluginhost.exe | 33836 | 17:22:43.0208610 | 17:22:42.0898210 | +0.9310 | −380.65 | 否 |
| 29688 | promecefpluginhost.exe | 33836 | 17:22:42.5642800 | 17:22:42.0898210 | +0.4745 | −381.10 | 否 |

### 2.3 决定性异常

`ppid=20912` 指向本次运行的 `cmd.exe`（Worker，`startUtc=17:29:04.8093781`）。
`30824` 自己的 `startUtc=17:22:40.5728190`。

**子进程比父进程早启动 384.2366 秒。** 在 Windows 上不可能。

同时：4 个进程的 `startUtc` 全部早于 `mainStartUtc` 约 380–383 秒——它们在本轮启动之前 6 分多钟就已在运行。

### 2.4 因果链

1. 17:22:40–43，WPS 常驻进程组启动（`wpscloudsvr` → `wps` → 2×`promecefpluginhost`），此时它占用某个 `cmd.exe` 的 pid。
2. 17:29:03–04，本轮 Main/Worker 启动，Worker `cmd.exe` **复用了同一个 pid 20912**。
3. 17:29:07，`Invoke-WdLineageScan` 用 `Get-CimInstance Win32_Process` 取全表，按 `ParentProcessId == 20912` 找子进程 → 命中了仍活着的 `wpscloudsvr`(30824)。
4. 于是 `30824` 进屋闭包，其子 `33836`、孙 `12744`/`29688` 一并进入。
5. reclaim 后复查：这 4 个仍活着 → `external_lineage` FAIL → `R52-ENV-01`。

`wd-lib.ps1` 的扫描器只做 `ppid` 相等匹配，不校验时序（见 L-3 报告 §3.3），所以第 3 步的错误无法被察觉。

---

## 3. 关键实验：只看成员集，不改任何其他证据

### 3.1 实验设计

以 `fresh-wd02-run/20261204T172902Z-WD-02-main-killed` 副本为基线，**只**从两个外部快照里删掉那 4 个 pid：

- `external-lineage-before-kill.json`：`members` 13 → 9
- `external-lineage-after-reclaim.json`：`checks` 13 → 9、`stillAlive` 4 → 0

其余全部不动（`run.state.json` / `main-verdict` / `watchdog-verdict` / `kill-proof.json` 逐字节保持）。

### 3.2 结果

| 场景 | verify 结构 | recheck 结构 | verify claim | recheck claim |
|---|---|---|---|---|
| 基线（原样） | **FAIL** | **FAIL** | FAIL | FAIL |
| 仅删 4 个 pid | **PASS** | **PASS** | IE | IE |

删除后的 PASS 原文：

```
[PASS] (structural) external_lineage :: extBefore=9 extAfterChecks=9 jobPidsCovered=5/5
       extStillAlive=0 complete=True/True authoritative=True ::
       every observed descendant is gone; NOTHING is claimed about processes that were never observed
[PASS] (structural) l3_descendant_accounting :: jobPids=5 extMembers=9 :: HEURISTIC ONLY
[PASS] (structural) main_membership_anchor :: both sides record the same 5 pids
VERIFY_STRUCTURAL_VERDICT=PASS
VERIFY_VERDICT=INSUFFICIENT_EVIDENCE      (exit 6)
```

**结论：该 FAIL 完全由这 4 个成员在外部快照中的存在决定，与 Job 回收行为无关。** 删掉它们的"记录"，回收结论就从 FAIL 变成 PASS——这正是"成员集由可写 JSON 决定"的直接演示。

### 3.3 反向验证（成员保留、只改正存活标志）

保留 4 个成员在 `members` 里，仅把 `checks[*].alive` 改为 `false`、`stillAlive` 清空：

```
L3-5 STRUCT=PASS/PASS  CLAIM=IE/IE
[PASS] external_lineage :: extBefore=13 extAfterChecks=13 jobPidsCovered=5/5
       extStillAlive=0 complete=True/True authoritative=True
```

即"存活"完全由主体写的一个布尔位决定。

---

## 4. 逐项回答任务书 TASK-05 的核查点

| # | 要求 | 结论 |
|---|---|---|
| 1 | 原始进程创建和退出记录是否存在 | **不存在**。只有 two-frame 快照，无逐事件日志 |
| 2 | PID/PPID/创建时间/身份是否完整 | **完整**（pid、ppid、name、startUtc 齐全，`seenInPasses=3`） |
| 3 | 能否证明这些进程由本次 Worker 创建 | **不能，且证据反证**：全部早于 mainStart 约 380–383 s；30824 比其"父"早 384.24 s |
| 4 | 是否属于预期 Job 成员 | **不属于**：4 个 pid 全不在 `jobPids` |
| 5 | reclaim 前后状态是否有独立观察证据 | **有前后快照，但非独立**：由同一账户同一进程树内的 watchdog 派生扫描产生，`alive` 位主体可写 |
| 6 | 是否存在共享进程/重挂/Job 生命周期/进程树管理方面的可能原因 | **已定位**：PID 复用 + 亲子扫描仅按 `ppid` 数值匹配、无时序校验 |
| 7 | 能否证明 reclaim 后仍有本次 Worker 创建的进程存活 | **不能**。4 个候选全部被证明早于本次运行 |

### 分级结论

**已证实的事实**
- F1：4 个进程 `startUtc` ∈ [17:22:40.57, 17:22:43.02]，`mainStartUtc=17:29:03.67`，早 380.6–383.1 s。
- F2：4 个 pid 均不在 `mainJobMembership.jobPids=[20912,28680,26224,31832,26152]`。
- F3：`30824.ppid=20912`，而 20912 的 `startUtc` 晚于 30824 达 **384.2366 s**，构成物理不可能。
- F4：`33836`、`12744`、`29688` 三者的父子时序自洽（+1.517 / +0.931 / +0.4745 s），说明它们同属 17:22 那一组。
- F5：从外部快照中仅删除这 4 个 pid，判定结果即由 FAIL 翻为结构层 PASS。
- F6：本轮验收时（2026-12-05）这 4 个 pid 已不存在，无法再取实时身份。

**有证据支持的原因**
- C1：本次 Worker `cmd.exe` 在 17:29:04.809 取得 pid 20912，该 pid 在 17:22 时为另一进程（应为 WPS 组最初的 `cmd.exe` 类父进程）所有。
- C2：`Invoke-WdLineageScan`（`wd-lib.ps1` L606–704）用 `ParentProcessId` 建 `childrenOf`，**不做任何时序校验**；`startUtc` 仅作身份三元组记录，不参与父子边判定。
- C3：因此 PID 复用必然导致误归属；本次即为实例。

**尚未证实的推测**
- S1：17:22 那组 WPS 进程由用户侧正常操作（如打开 WPS）产生。本证据无法证明其父进程。
- S2：若当时 20912 的原主人不是 `cmd.exe` 而是别的进程，误挂机制相同，只是链首不同。

**无法观察/无法确认**
- U1：这 4 个进程在 17:29:07 至 reclaim 之间的存活轨迹（只有两帧）。
- U2：17:22 时刻 pid 20912 的真实主人（无历史进程表）。
- U3：**是否存在真正的逃逸后代**。这是本项最关键的不可观察点：亲子扫描对 WMI 派生进程天生盲（父为 `WmiPrvSE`），对 PID 复用又会误报，两个方向的误差同时存在，因此本证据**既不能证明有逃逸，也不能证明无逃逸**。

---

## 5. 对报告表述的纠正

| 报告表述 | 问题 |
|---|---|
| §5「4 个 WPS 助手由 Worker 的 shell 树带出」 | **被 F1/F3 否证**。"带出"（spawn）要求子进程晚于父进程；实测早 384 s |
| §5「reclaim 后仍然存活」 | 字面成立（after 快照 `alive=true`），但**主语句错误**：它们不是本轮的后代，"存活"与 Job 回收无关 |
| §5「环境性，不作为 PASS 基线」 | 方向对，但**遗漏了真正的问题**：这是判定器的误归属缺陷，不是单纯的环境噪声。若按"环境性"归因，下一轮会继续复现，且永远查不出根因 |
| 执行报告 §2.4「reclaim 后 4 个 WPS 助手存活 → 双 FAIL（环境性）」 | 同上 |
| 建议 4「在隔离环境复跑 WD-02（排除 WPS 助手等非受控后代）」 | **方向反了**。真正该修的是扫描器的时序校验，而不是去排除 WPS |

**关于"不得因为进程涉及 WPS 就将其直接归类为环境噪声"**：本轮严格遵守了这一点。结论不是"因为叫 WPS 所以是噪声"，而是"因为这 4 个进程的 `startUtc` 早于本次运行 6 分多钟、且其中一个的父子关系物理不可能，所以它们不是本轮后代"。这是基于时间的证据，不是基于进程名的猜测。

**关于"不得为了让测试通过而豁免这些进程"**：本轮**没有**做任何豁免性修改。实验是在副本上删除记录以**证明**该 FAIL 的来源，不是为了让交付物通过。仓库内证据逐字节未变。

---

## 6. 是否存在未解决的进程回收问题？

这是任务书的核心提问。分层回答：

| 命题 | 判定 | 依据 |
|---|---|---|
| Job 成员集（5 个）被回收 | **PASS（限定）** | `terminateJobOk=true`、`jobPidsAfter=[]`、`perPidGone` 5/5 `gone=true`、`accountingAfter.activeProcesses=0`、`strictListAfter.pids=[]` |
| 回收动作本身执行成功 | **PASS（限定）** | `terminateWin32=203`（ERROR_ABANDONED_WAIT_0，正常）、`jobEmptyObserved=true` |
| reclaim 后无**本次 Worker 创建**的进程存活 | **INSUFFICIENT_EVIDENCE** | 唯一候选（4 个 WPS）已被证明早于本次运行；但扫描器对 WMI 派生进程先天盲，因此"没有别的"不可证明 |
| reclaim 后无**任何**逃逸后代 | **INSUFFICIENT_EVIDENCE** | 同上；且 R51 已确认此命题从未被证明 |

**因此：没有观察到进程回收失败的证据。`R52-ENV-01` 所记录的 FAIL 不是回收失败，而是判定器把"别人的进程"算成了"自己的后代"。**

但必须同时说明：这**不等于**"已证明没有逃逸后代"。恰恰相反，本轮发现扫描器在两个方向上都有误差（漏 WMI、误报 PID 复用），因此对该命题的证据能力实际上比报告所述**更弱**。

---

## 7. 结论与建议

### 结论

1. `R52-ENV-01` **保留**，但描述必须改写为：**"WD-02 真实运行的 FAIL 源于亲子扫描的 PID 复用误归属；被误归属的 4 个进程早于本次运行 380–383 s，其中 1 个与其声称父进程构成物理不可能的时序关系。"**
2. "这些进程由本次 Worker 的 shell 树带出"这一归因**判 `FAIL`**（被证据否证）。
3. "reclaim 后仍有本次 Worker 创建的进程存活"**判 `INSUFFICIENT_EVIDENCE`**（不成立，但也不能证否）。
4. 未发现进程回收机制本身的缺陷。Job 的 5 个成员确已回收，`ActiveProcesses` 归零与 strict list 一致。

### 建议（按性价比）

1. **纯代码、无需新权限**：给 `Invoke-WdLineageScan` 加父子时序校验——若 `child.startUtc < parent.startUtc`（超过容差，如 2 s），则该 `ppid` 边不可信，必须丢弃该父子关系并记 `raceWarning`。这能一次性消灭本类误归属。
2. **纯代码**：把 `startUtc` 纳入身份判定的**硬约束**，而不只是记录字段。当前 `MustIncludePids` 会把不可观察的 pid 强行加入闭包（L677），这会让伪造更容易。
3. **重跑建议修正**：下一轮复跑 WD-02 时，**不应**"排除 WPS 助手"，而应先用第 1 项修复，再验证同一份证据是否不再误挂。
4. **证据能力**：若要认真回答"有无逃逸后代"，必须引入独立账户 observer + Job 通知（`JOB_OBJECT_MSG_NEW_PROCESS`/`EXIT_PROCESS`），这需要 A1。

### 本轮未做的操作（严格遵守任务书 §六）

- 未启动真实跨账户 Worker；未创建账户/组；未改 ACL/DACL/SACL；未创建 `F:\DSH\DSH-DATA`；未写凭据；未安装服务；未执行 A0/A1；未推送；未修改被验收代码或既有证据。
- 所有实验均在 `F:\DSH\tmp\r52-attack\` 副本上进行；仓库证据 SHA256 验收前后一致（见执行报告 §5）。

---

## 附录：证据索引（任务书 §七 要求字段）

| 项 | 值 |
|---|---|
| 验收对象 HEAD（实测） | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| 报告声称 HEAD | `1c47c0acd7916b29611d16c92c9d24e3c8ef5f09` |
| 验收时间 | 2026-12-05T12:14:37 - 14:05 +08:00 |
| 执行者 | lead（Main Orchestrator） |
| 复核者 | Reviewer-2（盲审） |
| 本文件 SHA256（附录追加前） | `85D4C4FC9C4007A8F79D691BF4E6D876BB858921E68AF49BD6B13E16DA3E9A9C` |
| 原始日志目录 | `_raw/` |
| 判定器 verify SHA256 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| 判定器 recheck SHA256 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
