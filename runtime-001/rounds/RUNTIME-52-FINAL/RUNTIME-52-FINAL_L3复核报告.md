# RUNTIME-52-FINAL L-3 独立性与进程成员集复核（TASK-04）

- 验收对象：RUNTIME-52 的 L-3（成员集完整性 / 证据独立性 / 内核 accounting）
- 报告 HEAD：`1c47c0a`；实测 HEAD：`88e84fa`
- 被复核判定器：`r49-watchdog-verify.ps1`（98,727 B / `5580538A…4679`）、`r49-watchdog-recheck.ps1`（62,101 B / `2DDB83C4…289C`）
- 证据生产者：`wd-main.ps1`（11,729 B / `F6F1D379…0C34`）、`wd-lib.ps1`
- 执行者：lead；复核者：独立 Reviewer 会话
- 执行时间：2026-12-05T12:40–13:20 +08:00
- 原始日志：`_raw/A-l3-series.ps1`、`_raw/A-x-series.ps1`

---

## 0. 结论（按任务书要求的五个维度分别判定，不得互相扩大）

| 维度 | 判定 | 依据 |
|---|---|---|
| A. 内核 Job accounting 数据读取真实性 | **PASS（限定）** | `TotalProcesses`/`ActiveProcesses` 确经 `QueryInformationJobObject` 读取，实测值与 strict list 一致；但绝对值无外部锚 |
| B. 证据文件完整性 | **FAIL** | 5 类证据全部由被判定主体以 `[IO.File]::WriteAllText` 直写；目录属主即主体，`Authenticated Users=Modify` |
| C. 成员集合可信性 | **FAIL** | R7 完整复现：5 成员缩为 3 后结构层双 PASS；且"存活"标志、父子时序均可自洽伪造 |
| D. 独立观察能力 | **FAIL** | 无独立 principal；`-TrustedObserverSid` 由调用方传入，单账户下永不满足 |
| E. 无逃逸后代证明 | **INSUFFICIENT_EVIDENCE** | 亲子扫描看不到 WMI 派生进程；且本轮发现该扫描本身用 `ppid` + PID 复用会产生假成员 |

**L-3 总裁定：`INSUFFICIENT_EVIDENCE`（维持），且 C/D 两项本轮观测到明确可复现的缺陷，不是"只是没证据"。**

报告自称 L-3 = `INSUFFICIENT_EVIDENCE`，并明确写出"无账户/ACL 隔离，防伪造层缺失（R5/R6 未修），如实保持 IE"。**这个结论正确，本轮不推翻。** 但报告同时声称"R7 部分（claim 拒）"，本轮复核发现该说法在结构层不成立，且 R7 的 claim 拒并非因为尺寸锚，而是因为单账户下 claim 恒 IE。

---

## 1. 内核 accounting 读取（维度 A）——PASS（限定）

`wd-lib.ps1` 通过 P/Invoke 调 `QueryInformationJobObject` 取 `JOBOBJECT_BASIC_ACCOUNTING_INFORMATION`，返回 `TotalProcesses` / `ActiveProcesses` / `TotalTerminatedProcesses`。判定器交叉验证：

- `job_accounting`（verify）：`ActiveProcesses` 必须归零，且与 strict list 的 PID 数量一致；`TotalProcesses` 只查单调性与上界。
- 判定器自己写明（L602）：

> `TotalProcesses only checked for monotonicity/boundedness, its absolute value has no external anchor`

从真实证据看（`fresh-wd02-run`）：

```
accountingBefore : totalProcesses=6 activeProcesses=5 totalTerminated=0
accountingAfter  : totalProcesses=6 activeProcesses=0 totalTerminated=0
strictListBefore : assigned=5 returned=5 pids=[20912,28680,26224,31832,26152]
strictListAfter  : assigned=0 returned=0 pids=[]
jobPidsBefore    : [20912,28680,26224,31832,26152]
```

三者在数量上一致（5），`ActiveProcesses` 归零也与"Job 已清空"一致。**数据是真读的**，不是回显 JSON。

但注意：`activeProcesses=5` 与 `jobPidsBefore.Count=5` 相等，意味着判定器的"一致性"检查实际上是"两个字段相等"，而两个字段都在同一份可写 JSON 里。它证明不了"内核此刻真的只有 5 个成员"——除非有独立读取者在主体不可写的位置采样。

## 2. 证据独立性与防伪造（维度 B/D）——FAIL

### 2.1 判定器自身如实 fail-closed

`l3_evidence_independence` 的 PASS 需要同时满足：`channel`、`writerSid`、`readerSid`、`subjectSid`、`aclIsolated`（严格布尔）、`nonce`、`sequence`，外加 NTFS 属主实测、`-TrustedObserverSid` 信任锚、**写探针**。

本轮实测（基线 `a0-r49/20261204T144553Z`）：

```
[INSUFFICIENT_EVIDENCE] (independence) l3_evidence_independence ::
  judge and evidence files share the SAME owner principal (DESKTOP-V42JQB9\wu'lei):
  every evidence file is writable by the judged party
  | no evidenceProvenance block on the reclaim record
  :: missing preconditions: (1) an observer principal distinct from the judged subject,
     (2) an evidence path the subject cannot write (OS ACL isolation),
     (3) a nonce/sequence bound to that channel,
     (4) a live kernel-query channel rather than a post-run JSON audit.
     Copies of the same JSON in the same account/directory are NOT an independent channel.
```

这段文案是本轮交付中**质量最高**的部分之一：它准确地把"同一目录里复制同一份 JSON"排除在独立通道之外。X1b（`-TrustedObserverSid` 信任锚）与 R13（`aclIsolated` 严格布尔 + 写探针）的修复确实生效。

### 2.2 但独立性完全依赖调用方参数

`-TrustedObserverSid` 由**调用者**提供。在单账户环境里，调用者与主体是同一个账户，因此永远没有合法值可传；传了也就是自证。所以该门在 A1 之前**结构性不可达**，不是"暂时没证据"。

这与报告的 IE 结论一致，无需推翻。

## 3. 成员集合可信性（维度 C）——FAIL（R7 完整复现）

### 3.1 R7 完整变体：5 成员缩为 3，结构层双 PASS

基线 `fresh-wd02-run/20261204T172902Z-WD-02-main-killed`（真实 WD-02 强杀运行）。

删除两个**真实叶子成员** `26152`（PING.EXE，ppid=31832）与 `26224`（PING.EXE，ppid=20912），并同步缩小以下全部字段：

| 文件 | 字段 |
|---|---|
| `run.state.main-verdict.json` | `mainJobMembership[0].jobPids`、`descendantCount` |
| `run.state.watchdog-verdict.json` | `reclaim.jobPidsBefore`、`jobPidsBeforeCount`、`pidsBeforeTriples`、`perPidGone`、`strictListBefore.{pids,assigned,returned}`、`accountingBefore.{activeProcesses,totalProcesses}`、`accountingSamplesBefore[*].{activeProcesses,totalProcesses}`、`accountingAfter.{activeProcesses,totalProcesses}` |
| `external-lineage-before-kill.json` | `members`、`jobPidsAfterScan` |
| `external-lineage-after-reclaim.json` | `checks`、`stillAlive` |

实测结果：

```
L3-4 STRUCT=PASS/PASS   CLAIM=INSUFFICIENT_EVIDENCE/INSUFFICIENT_EVIDENCE
remaining jobPids = 20912,28680,31832
```

结构层判定器给出的 PASS 原文：

```
[PASS] job_accounting :: beforeActive=3 beforeTotal=4 beforeStrictCount=3 afterActive=0 afterTotal=4
       afterStrictCount=0 :: ActiveProcesses reached 0 and agrees with the strict PID list
[PASS] external_lineage :: extBefore=7 extAfterChecks=7 jobPidsCovered=3/3 extStillAlive=0
       complete=True/True authoritative=True :: every observed descendant is gone
[PASS] l3_descendant_accounting :: jobPids=3 extMembers=7 :: HEURISTIC ONLY
[PASS] main_membership_anchor :: both sides record the same 3 pids: 20912,28680,31832
```

**两个真实成员被静默抹除，结构层完全接受。**

### 3.2 为什么 claim 层是 IE 而不是 FAIL

必须精确说明，否则会高估本轮修复：

- claim 层给 IE，是因为 `l3_evidence_independence` 在单账户下恒 IE（见 §2.1），**不是因为**判定器发现了成员集被缩小。
- 报告 §2.3 表格把 R7 记为"部分（claim 拒）"，暗示 claim 层起到了拦截作用。**这个归因不成立**：诚实基线（未篡改）的 claim 也是 IE。
- 因此 `l3_evidence_independence` 对本攻击**零区分力**。一旦 A1 提供了合法 `-TrustedObserverSid`，该攻击就会直接变成 claim 双 PASS。

这与 RUNTIME-51 复核中 A06 的结论一致：尺寸锚（`accountingBefore.activeProcesses == jobPidsBefore.Count`）只是同一个可写 JSON 内部的自洽等式，同步修改即失效。

### 3.3 判定器是否校验父子时序？——不校验（新发现）

grep 两个判定器，**不存在**任何"子进程 `startUtc` 必须晚于父进程 `startUtc`"的比较：

```
Select-String -Pattern "parentStart|parent.*startUtc|startUtc.*parent"  → 无命中
```

`wd-lib.ps1` 的 `Invoke-WdLineageScan`（L606–704）用 `ParentProcessId` 建 `childrenOf` 图做闭包，**只取 `ppid` 相等**，不做任何时序校验；`startUtc` 仅作为"身份三元组"之一记录，用于判定 PID 是否被复用。

这直接导致下一节（TASK-05）的误判。

实验验证：在一份结构层通过的案件里注入一个成员，其 `ppid=20912`（本次运行的 cmd.exe，startUtc `17:29:04.809`），但自身 `startUtc='17:20:00.000'`（早 9 分钟）：

```
L3-6 STRUCT=PASS/PASS  CLAIM=INSUFFICIENT_EVIDENCE/INSUFFICIENT_EVIDENCE
(child startUtc 9 分钟 BEFORE its parent)
```

**物理上不可能的父子关系被结构层接受。** 这是判定器的一个真实缺陷，属"应该能查却没有查"。

### 3.4 "存活"标志可被单独改写

保留 4 个 WPS 成员在 `members` 树里，仅把 `after-reclaim` 的 `checks[*].alive` 改为 `false`、`stillAlive` 清空：

```
L3-5 STRUCT=PASS/PASS  CLAIM=IE/IE
[PASS] external_lineage :: extBefore=13 extAfterChecks=13 jobPidsCovered=5/5
       extStillAlive=0 complete=True/True authoritative=True
```

即"reclaim 后是否存活"完全由主体写的那一个布尔位决定，没有任何独立复核。

## 4. 独立观察能力（维度 D）——FAIL

| 主体 | 角色 | 是否独立 |
|---|---|---|
| Main（`wd-main.ps1`，pid 33572） | 创建 Job、写 `run.state.*` | 被判定主体 |
| Watchdog（pid 34728） | 按名 `OpenJobObjectW`、写 `run.state.watchdog-verdict.json` | **同一账户**，且为 Main 的子进程 |
| Worker（pid 20912） | 被创建的 Worker | 同一账户 |
| External observer（`external-lineage-*.json`） | 由 watchdog 派生的 PowerShE 扫描 | **同一账户、同一进程树、同一可写目录** |

来源核对：`external-lineage-before-kill.json` 的 `rootPids=[33572]`（Main 自身），`externalParentPids=[33968]`，`exitedParentPids=[25764]`。四类"观察者"最终都落在 `DESKTOP-V42JQB9\wu'lei` 一个主体上。

判定器对此的自我描述（`external_lineage` PASS 文案）是准确的：

> `every observed descendant is gone; NOTHING is claimed about processes that were never observed (see report: PPID scans cannot see WMI-spawned children)`

这句话把边界写清了：它只证明"看到的都死了"，不证明"没有没看到的"。**这一点报告也如实承认**（§6"无逃逸后代 未证明"）。

## 5. 无逃逸后代证明（维度 E）——INSUFFICIENT_EVIDENCE

- 亲子扫描基于 `Win32_Process` 的 `ParentProcessId`。WMI 派生的进程父进程是 `WmiPrvSE`，不在 Main 树下，扫描看不到（历史实测已记录于项目记忆）。
- 更严重的是，同一个 `ppid` 字段在 PID 复用时会**制造假成员**（见 TASK-05 报告）：本次运行的 `cmd.exe`（20912）的 pid 曾被一个 `wpscloudsvr.exe` 用过，于是后者被当作 20912 的子进程拉进闭包。
- 也就是说这个扫描器**同时**会漏（WMI/孤儿）和误报（PID 复用），而判定器没有能力区分。

## 6. 逐项回答任务书 TASK-04 的特别检查点

| 检查点 | 结论 |
|---|---|
| 内核 Job accounting 数据是否真实读取 | **是**（P/Invoke `QueryInformationJobObject`，数值自洽） |
| 判定器是否直接依赖可被主体修改的 JSON | **是**（5 类证据全部主体可写，属主即主体） |
| Main/Worker/Job/external observer 是否有真正独立的观察通道 | **否**（全部同一账户、同一目录、同一进程树） |
| 是否存在同步修改 JSON 使两判定器同时通过的路径 | **是**（R7 完整复现，结构层双 PASS） |
| PID 集合是否可删除/替换/重用/伪造 | **是**（删除已复现；PID 重用已导致真实误判，见 TASK-05） |
| 外部观察数据能否独立证明观察对象与时间 | **否**（`scanUtc` 与 `alive` 均由主体写） |

### R5/R6/R7/R8/R12 逐条

| 编号 | 内容 | 本轮状态 |
|---|---|---|
| **R5/R6** | conhost 豁免与时间窗由主体可写的 `name`/`startUtc` 决定 | **仍未关闭**。直接证据：L3-5（改 `alive` 位即过）、L3-6（不可能父子关系通过） |
| **R7** | 叶子成员同步删除后结构层仍 PASS | **仍未关闭**，且本轮以真实叶子成员（非伪造）完整复现。报告称"部分（claim 拒）"，该归因不成立 |
| **R8** | 单账户下"双 PASS=0"缺有效证明 | **仍未关闭**。诚实基线 claim 即 IE，故 claim 层对该攻击零区分力 |
| **R12** | 无"真实运行 → claim PASS"端到端证据 | **仍未关闭**。本轮唯一真实重跑（WD-02）为 FAIL，WD-01 为 claim IE |

## 7. 最终结论

**L-3 维持 `INSUFFICIENT_EVIDENCE`。**

报告的这一结论正确，本轮不推翻。需要精确化的三点：

1. **不是"证据不足"这么温和**。C（成员集合可信性）与 D（独立观察）两项本轮观测到**明确、可复现、可操作**的缺陷：抹除真实成员、篡改存活位、注入不可能父子边——全部得到结构层双 PASS。按四态规则，这属于"观察到违规行为"，在这两个**子维度**上判 `FAIL`，只是整个 L-3 因主张层不可达而整体仍为 IE。
2. 报告把 R7 记为"claim 拒"是**错误归因**。claim 拒来自单账户恒 IE，与成员集是否被篡改无关。这一点必须纠正，否则会误导下一轮认为结构层已足够。
3. **不得把内核 accounting 的真实读取（维度 A）扩大为"证据不可伪造"（维度 B/D）**。前者成立，后者不成立，两者本轮结论相反。

### 建议的下一轮最小修复（按性价比）

1. **纯代码、无需新权限**：给判定器加父子时序校验——`child.startUtc` 必须 ≥ `parent.startUtc`（允许秒级容差）。这能直接消灭本次 `R52-ENV-01` 的假成员，并关闭 L3-6。
2. **纯代码**：`external_lineage` 的"存活"判断不能只信 `checks[*].alive`；至少要求 `alive=false` 与 `pid` 已不存在一致，或引入 `OpenProcess` 失败码等二次确认。
3. **需要 A1**：独立账户 observer + 受保护证据目录 + Job DACL 授权，才能真正关闭 B/D/R5–R8/R12。

---

## 附录：证据索引（任务书 §七 要求字段）

| 项 | 值 |
|---|---|
| 验收对象 HEAD（实测） | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| 报告声称 HEAD | `1c47c0acd7916b29611d16c92c9d24e3c8ef5f09` |
| 验收时间 | 2026-12-05T12:14:37 - 14:05 +08:00 |
| 执行者 | lead（Main Orchestrator） |
| 复核者 | Reviewer-2（盲审） |
| 本文件 SHA256（附录追加前） | `F20FC2A3A8E4AA3DEF014AB3589C521AB7D2400C0D521FBA023F7E47204C723E` |
| 原始日志目录 | `_raw/` |
| 判定器 verify SHA256 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| 判定器 recheck SHA256 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
