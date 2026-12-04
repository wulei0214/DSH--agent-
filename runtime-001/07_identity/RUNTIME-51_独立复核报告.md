# RUNTIME-51 独立复核报告

复核时间：2026-12-04 21:59–22:30 (+08)
复核对象：`F:\DSH\test_demo\draft\gh-sync` 工作区（基线 `2c02089`，R51 改动**未提交**）
复核方式：只读；全部篡改实验在 `F:\Claude\temp\r51-review\` 副本上进行；**全程未执行任何 git 网络操作、未访问 GitHub**。

> **复核期间判定器被第三方改动，本轮复核的完整性受到破坏。这一条应优先于本报告的其他结论阅读（见 §7.0）。**

---

## 0. 冻结哈希核对结果

### 0.1 复核开始时（21:59）

FREEZE.json：`runtime-001/evidence/a0-r50/20261204T132913Z/FREEZE.json`
`frozenUtc=2026-12-04T13:58:03Z`，`baseCommit=2c020899…527170`，worktreeNote 明确「R51 改动未提交，须判工作区」。

| 文件 | 期望 bytes | 实测 bytes | SHA256 |
|---|---|---|---|
| wd-lib.ps1 | 34035 | 34035 | ✅ |
| wd-main.ps1 | 11069 | 11069 | ✅ |
| wd-watchdog.ps1 | 29059 | 29059 | ✅ |
| r49-watchdog-verify.ps1 | 52968 | 52968 | ✅ |
| r49-watchdog-recheck.ps1 | 28488 | 28488 | ✅ |
| r49-watchdog-test.ps1 | 41885 | 41885 | ✅ |
| r50-negative-tests.ps1 | 23305 | 23305 | ✅ |

**7/7 全一致。** WD-02 的 `run.state.watchdog-verdict.json` 实测 `C4D2CFB5…58FA4`（13036 B），与 `FREEZE.evidence.watchdogVerdict` 一致。→ 复核起点合法，我复核的确实是清单版本。

### 0.2 复核结束时（22:30）—— **不一致，必须报告**

| 文件 | 期望 bytes | 实测 bytes | mtime | 结论 |
|---|---|---|---|---|
| wd-lib.ps1 | 34035 | 34035 | 21:35:46 | ✅ |
| wd-main.ps1 | 11069 | 11069 | 20:56:39 | ✅ |
| wd-watchdog.ps1 | 29059 | 29059 | 21:44:18 | ✅ |
| r49-watchdog-test.ps1 | 41885 | 41885 | 21:55:20 | ✅ |
| **r49-watchdog-verify.ps1** | 52968 | **56269** | **22:26:44** | ❌ |
| **r49-watchdog-recheck.ps1** | 28488 | **30344** | **22:24:29** | ❌ |
| **r50-negative-tests.ps1** | 23305 | **25598** | 22:2x | ❌ |

- verify 实测 `3D733917F64ACA5B84EA5F11C1D46CE6F9CEEF5EB21C5714ED937AC50C16797E` ≠ 清单 `D4B82BA6…F049F`
- recheck 实测 `9D32983C7FABF51E3230958102CAC950D0571BC3CD17A08C1814EBD8BEA1C995` ≠ 清单 `9D28B5B9…D629`

**三个受审脚本在我复核窗口内被改写（22:24–22:26），冻结清单已失效。** 交付方在给出冻结清单后继续改动受审代码，且未通知复核方。

按任务约定「不一致必须立即报告并停止」：**我在此停止对"最终版本"的判定**，本报告结论一律锚定**冻结版本**（§0.1），并对被改动后的行为单独记录（§7.0）。这也意味着**交付方无法主张"复核通过的版本就是交付版本"**——清单与实际交付已经脱钩。

---

## 1. L-2 / L-3 / L-4 / L-5 判定表

| 项 | 结论 | 依据 |
|---|---|---|
| **L-2** 心跳数量与时间线 | **部分成立 / FAIL** | `count==timeline.Count`、`lastHeartbeatUtc==末拍`、`killedUtc>lastHb`、拒绝未来时间，四项均已实现且双向（verify E9 / recheck C9）。但 1000ms 容差被实测穿透（A3b），且 `heartbeatCountAtKill` 仍是"自报"字段。 |
| **L-3** Job accounting 外部锚 | **部分成立 / FAIL** | 内核读数**真实**（实测确认 P/Invoke + 增长重试 + 失败不读成 0）。但 `TotalProcesses` **无任何上界或外部锚**，可被任意改写而双 PASS（A5/A11）。 |

| **L-4** 两判定器语义不一致 | **FAIL** | 冻结版本仍存在"一个有、一个没有"的检查：`jobOwned`、`returned/assigned` 仅 verify 检查，recheck 零引用（A2/A4 → verify=FAIL / recheck=PASS）。且"不一致则整体不得 PASS"的聚合**只存在于负向套件，不在 WD-01～08 验收门禁**。 |
| **L-5** 关键状态与事件缺失 | **PASS** | 删 `run.state.json`、`events=[]`、`stageFinal=null` 三者双侧均判 INSUFFICIENT_EVIDENCE（读码 + N25/N26/N27 实证）。 |

一句话：**L-5 真修好了；L-2 修了大半；L-3 的方向对但漏了最关键的上界；L-4 没修完。**

---

## 2. D-01 / D-03 判定

| 项 | 结论 | 依据 |
|---|---|---|
| **D-01** WD-08 大小写敏感扫描 | **PASS** | `Stop-ProbeTrees` 改用 `-match 'ping\s+-n\s+\d+\s+127\.0\.0\.1'`（PowerShell `-match` 默认大小写不敏感）并同时覆盖 `cmd.exe`/`PING.EXE`；WD-08 的树采集改用 `Invoke-WdLineageScan`（pid+ppid+创建时间），不再用 `CommandLine.Contains('ping -n 600 ...')`。注释亦说明旧写法曾让 WD-08 的故留孤儿存活并污染下一轮 WD-03。 |
| **D-03** 期望值写死 | **PASS（有保留）** | 新增 `$EXPECTED_VERDICTS` 冻结表（test.ps1:291-300），`Invoke-Verify` 对调用点传参做漂移 `throw`（226-232），并有"表内每一项必须真被执行"的自检（749-761）。我用 `git show HEAD:` 取基线版逐条比对：8 个 `-Expect` 值与冻结表**完全相同**，**没有为了迁就观测结果偷改期望**。保留：表与用例同文件，改表仍是单点改动，只是变成"可见的 diff"。 |

---

## 3. L-3 是否真实读取内核计数（关键）

**结论：是真的。这一项交付方没有造假。**

用 wd-lib.ps1 的**原函数**在我自建 Job 上实测（`F:\Claude\temp\r51-review\kernel-accounting-test.ps1`）：

| 测试 | 结果 |
|---|---|
| 调用路径 | `Get-WdJobAccounting` → `QueryInformationJobObject(JobObjectBasicAccountingInformation=1)`；`Get-WdJobPidListStrict` → `(=3)`。均为 P/Invoke，**不读任何 JSON 字段** |
| T1 真实 Job（6 成员） | `total=6 active=6`，strict 列表 6 项，**互相一致** |
| T2 强制截断 `-InitialSlots 1` | 先收 `ERROR_MORE_DATA(234)` → 按 `NumberOfAssignedProcesses` 扩容重试 → 最终 `ok=True complete=True returned=6`。**截断路径真实有效**，234 被当扩容信号，既非失败也非空 |
| T3 `TerminateJobObject` 后 | `active=0`、strict `assigned=0/returned=0` |
| T4 `[IntPtr]::Zero` | `ok=False`、`activeProcesses=$null` —— **没有把失败读成 0** |
| T5 无效句柄 | `ok=False, win32=6 (ERROR_INVALID_HANDLE)` |

WD-02 证据中 `accountingBefore{active:5,total:6}`、`accountingAfter{active:0,total:6}`，与 strict 列表 5→0 自洽，数值形态与实测吻合。**"accounting 只是 JSON 标志位"这一质疑可以排除。**

### 3.1 但 L-3 存在一个真实缺口：`TotalProcesses` 无上界

内核在此主机上 `TotalTerminatedProcesses` **不随 TerminateJobObject 递增**（我实测 6 个进程被杀后仍为 0；WD-02 证据中 5 个被杀后同样为 0）。这意味着 `TotalProcesses` 是**唯一**能反映"曾有进程离开过 job"的计数——而真实的 `total=6 vs active=5` 差值，正是"有 1 个进程曾经存在但已不在 job 内"的痕迹。

交付方在 `wd-watchdog.ps1:327-329` 明确记录了"TotalTerminated 不可靠故不要求非零"，**这个判断是对的**。但两侧判定器对 `TotalProcesses` 只做了三个方向检查：

- `beforeTotal >= beforeActive`（下界）
- `afterTotal >= beforeTotal`（单调不降）
- 无其他

**没有任何上界、也没有与真实内核再读一次做比对。** 于是：

- **A5**：`totalProcesses` 6→11（before/after 同步、自洽）→ **双 PASS**
- **A11**：`totalProcesses` 6→5 使其等于 active → **双 PASS**，把"曾有进程离开 job"这一唯一的逃逸痕迹抹掉
- **A12**：同上并把 `totalTerminated` 归零 → 双 PASS

`total` 只要能自圆其说就可任填，这条"外部锚"的锚定强度因此低于文档宣称。**L-3 不应判 PASS。**

---

## 4. 我的攻击清单与结果

基线证据：`20261204T135558Z-WD-02-main-killed` 副本。冻结版本判定器。共 20 项。

### 4.1 双 PASS（成功绕过）— 4 项

| ID | 篡改 | verify | recheck |
|---|---|---|---|
| **A5** | `totalProcesses` 6→11（before/after 同步）+ `totalTerminated=5` | **PASS** | **PASS** |
| **A11** | `totalProcesses` 6→5，等于 active（抹掉已退出进程的痕迹） | **PASS** | **PASS** |
| **A12** | 同 A11 + `totalTerminated` 归零 | **PASS** | **PASS** |
| **A3b** | `lastHeartbeatUtc` 比末拍**早 900ms**（落在 1s 容差内，且仍在 killedUtc 之前，时序自洽） | **PASS** | **PASS** |

**A3b 的对照实验很关键**：同样手法改成 1200ms → 双 FAIL（A3c）。即容差窗口被精确证实可利用，不是我的时序误差。任务书里"900ms 是否被 1s 容差放过"——**答案是放过**。

### 4.2 单侧通过（判定器分歧）— 2 项

| ID | 篡改 | verify | recheck |
|---|---|---|---|
| **A2** | `strictListBefore.returned/assigned=5` 但 `pids` 实际只有 3 个，accounting 随之改成 3 | FAIL | **PASS** |
| **A4** | `jobOwned=false`（与 `jobIdentity.proven=true` 直接矛盾） | FAIL | **PASS** |

两项都是"verify 有检查、recheck 没有"：recheck 全文对 `jobOwned`、`.returned`、`.assigned` 的引用数为 **0**。A2 的 verify 之所以失败，靠的是 `jobPidsBefore-not-in-strict-list` 这个**另一处**交叉检查捡到，而非 `returned/assigned` 本身被校验——即"我声明 returned=5"这个字段在两侧都无人核对。

### 4.3 双拒绝（防御有效）— 14 项

A1 成员集一致缩容 5→3、A6 `afterTotal` 缩水、A8 删 `complete` 字段、A9 `activeProcesses` 为字符串 `"5"`、A10 `complete=false`、A13 `killedUtc=2030`（双 FAIL，两侧都拒绝未来时间）、A3c 1200ms、N01–N30 中我抽查的 N18/N19/N20/N21/N24/N25/N26/N27/N29/N30（均双侧一致拒绝）。

其中 **A1 值得单独说明**：我把成员集从 5 缩到 3，并且把 accounting、strict 列表、jobPidsBefore、triples、perPidGone、mainJobMembership、external 两侧快照**全部同步改一致**，逻辑上已经自洽。它仍然被拒绝，靠的是 `external_lineage` 的 `setChanged:before=3:afterChecks=9` 与 `lineageNotClosed` 两个外部交叉锚。**这说明 R50 引入的外部血缘锚确实在起作用，且是有价值的真实防御。**

### 4.4 攻击统计（冻结版本）

- 双 PASS 绕过：**4**
- 单侧 PASS（分歧）：**2**
- 被拒：**14**

---

## 5. 两判定器是否仍有共同绕过

**有，且是结构性的。**

1. **`TotalProcesses` 双盲**（A5/A11/A12）。两侧对同一字段做同样宽松的三个检查，一个共同的认知盲点直接穿透两个实现。这属于 §3.1。
2. **1000ms 容差双盲**（A3b）。两侧都写 `-le 1000`，同源缺陷。
3. **`accountingConsistent` 是 watchdog 自算自报**。`wd-watchdog.ps1:338-368` 由 watchdog 自己算好 `accountingConsistent` 与 `accountingProblems` 写进 JSON，判定器读的是这两个布尔/数组。判定器虽然自己也重算了一遍（这部分没问题），但**watchdog 侧的自评字段本身是可改的**——A5 之所以双 PASS，正是因为两侧都只信"数值自洽"而不信"数值对不对"。
4. **`heartbeatCountAtKill` 全程自报**，无独立采样证据。

**另有一个更根本的问题：recheck 没有接进验收门禁。**
`r49-watchdog-test.ps1` 只调用 `$VERIFY`（第 31 行定义），**全文不调用 recheck**（仅在 213/423/501 行把 "recheck" 用作 map 字段名）。recheck 只被 `r50-negative-tests.ps1` 使用。
L-4 要求"关键判定不一致时整体不得 PASS"——该聚合写在 `r50-negative-tests.ps1:453`（`allRejected = 拒绝数==总数 AND divergences==0`），**只作用于负向套件，不作用于 WD-01～08 的验收**。因此 A2/A4 这类分歧在正式验收流程里不会被拦下：WD-02 的 PASS 只由 verify 单方给出。这不是"两判定器语义统一"的达成形态。

---

## 6. 诚实性检查（是否超证据表述）

**结论：R51-03 要求的措辞修正已经落地，这一点交付方是诚实的。**

- `git diff` 显示 verify 的 PASS 文案从
  `"every observed descendant is gone and none escaped coverage"`（超证据）
  改为
  `"every observed descendant is gone; NOTHING is claimed about processes that were never observed (see report: PPID scans cannot see WMI-spawned children)"`。
  同一处还新增注释：`"this proves the JOB's own state only. It says nothing about processes that never entered the job"`。
- recheck 侧对应措辞为 `"job members only, tree escape not excluded"`（412 行）。
- 我未在任何源码文案中找到"accounting PASS ⇒ 无逃逸后代"的等价表述。`RUNTIME-50_执行报告.md` 也已在 §6.3 与第 200 行明确写"对『无逃逸后代』这一命题：INSUFFICIENT_EVIDENCE"。

**但存在一处"隐性的超证据"**：`job_accounting` 的 PASS 文案写 `"kernel counters agree with the PID lists"`。在 A5/A11 下这句话依然成立（数值确实自洽），而它给读者的暗示强度远高于实际证明力。也就是说**问题不在措辞撒谎，而在检查不足导致 PASS 的语义被高估**。这应当在报告里降级说明，而不是仅靠读者自行理解。

---

## 7. 总判定 + 是否可以接受 R51

### 7.0 首要问题：受审代码在复核期间被改动

这是本轮复核最重要的发现，优先级高于任何单项技术判定。

- 21:59 我核对了 FREEZE.json，7/7 一致。
- 22:24–22:26，`r49-watchdog-recheck.ps1`（28488→30344 B）、`r49-watchdog-verify.ps1`（52968→56269 B）、`r50-negative-tests.ps1`（23305→25598 B）被改写。
- 22:30 我重新核对：3/7 不再匹配。

按任务约定，我在此**停止**对最终版本的判定并如实报告。此外，改动后的 recheck **把我未做任何篡改的基线证据判为 FAIL**（`R-A3b` 与 `R-BASELINE` 均 recheck=FAIL），说明改动引入了回归。初步定位：

```
recheck:314  if ([datetime]$killed -gt $nowU.AddSeconds(60)) { ... 'in-the-future' }
```

`[datetime]'2026-12-04T13:56:19.4201335Z'` 在 PowerShell 5.1 中解析为 **Kind=Local**（显示为 `21:56:19+08:00`），而 `$nowU` 是 **Kind=Utc**（`14:29:26Z`）。跨 Kind 直接比较时 `13:56Z` 被当成 `13:56 本地`，于是永远"早于 8 小时"，`killedUtc` 恒被判"未来"。这是**新引入的时区类型缺陷**，会让所有时间正常的证据在 recheck 侧全部 FAIL。

我在改动后的版本上重跑了 5 项关键攻击：A5/A11 由双 PASS 变为 **verify=PASS / recheck=FAIL**（分歧依旧存在，只是方向反了），A2/A4 变为双 FAIL，A3b 仍是 verify=PASS。**也就是说这些缺口在改动后并未被真正修掉，只是被一个新回归掩盖了**——recheck 现在对什么都 FAIL，看起来"更严格"，实则失去了区分力。

**因此本轮无法给出"针对最终交付版本"的可信判定。**

### 7.1 针对冻结版本的判定

| 项 | 判定 |
|---|---|
| 冻结哈希（复核起点） | **PASS**（7/7） |
| 冻结哈希（复核终点） | **FAIL**（3/7，验收过程中被改动） |
| L-2 | **FAIL**（容差可穿透 A3b；核心两项已实现，属部分完成） |
| L-3 | **FAIL**（内核读真实，但 TotalProcesses 无上界，A5/A11/A12 双 PASS） |
| L-4 | **FAIL**（jobOwned / returned / assigned 单侧检查；A2/A4 分歧；聚合未接入验收门禁） |
| L-5 | **PASS** |
| D-01 | **PASS** |
| D-03 | **PASS** |
| accounting 是真实内核读 | **是**（实测确认，非标志位） |
| 截断检查真实 | **是**（234 扩容重试实测有效） |
| 是否仍有共同绕过 | **是**（TotalProcesses、1000ms 容差、自评字段） |
| 是否超证据表述 | **否**（R51-03 措辞已修正；但 PASS 语义强度仍偏高，宜降级） |

### 7.2 是否可以接受 R51

**不接受。** 理由按严重性排序：

1. **受审代码在复核窗口内被改动且未告知**，冻结清单在终点失效。这不是技术问题而是流程问题，且它直接摧毁了"复核结论可追溯到具体版本"的前提。若允许这样交付，"复核通过"将无法指向任何确定的代码。
2. **L-3 的核心价值被削弱**：交付方用 Job accounting 换掉了不可靠的 PPID 血缘，方向完全正确，也确实拿到了真实内核读数——但唯独没给 `TotalProcesses` 任何上界。而这个字段恰恰是"是否有进程离开过 job"的唯一证据（因为 TotalTerminated 在本机恒为 0）。把它留成可任意自洽改写的自由变量，等于**在最关键的位置留了一个双 PASS 的洞**。
3. **L-4 未完成**：`jobOwned`/`returned`/`assigned` 仍是一侧检查一侧不检查，A2/A4 实测分歧；且"不一致不得 PASS"没有接进 WD-01～08 的正式门禁，只在负向套件里生效。
4. **L-2 的 1000ms 容差**是可利用窗口（900ms 过、1200ms 不过），对"末拍"这种本应精确相等的断言给 1 秒松弛缺乏理由。

**建议的收敛路径（按优先级）**：

1. **先冻结流程**：给出 FREEZE 后不得再改受审脚本；任何改动必须重新出清单并重新复核。本轮必须先解释 22:24–22:26 的三处改动由谁、为何发起。
2. **修掉 recheck 的时区回归**：`[datetime]` 解析后统一 `.ToUniversalTime()` 再与 `$nowU` 比较（或全部改用 `DateTimeOffset`）。当前状态会让所有正常证据 FAIL，属阻断级缺陷。
3. **给 `TotalProcesses` 加上界锚**：至少要求 `beforeTotal` 与"严格列表 + 已观测退出进程数"的独立枚举对齐；或在 reclaim 后重新打开 Job 再读一次做二级确认。否则该项应降级为 INSUFFICIENT_EVIDENCE 而非 PASS。
4. **补齐 recheck 的 `jobOwned` / `strictList.returned` / `strictList.assigned` 检查**，并校验 `returned == assigned == pids.Count`。
5. **把双判定器聚合接进 WD-01～08 门禁**：verify 与 recheck 任一非 PASS 或二者家族不一致时，用例整体不得 PASS。
6. **收紧 1000ms**：至少改成"必须严格等于末拍"或把容差降到采样间隔的一个小分数，并说明理由。
7. 负向套件的分母要排除 `NO-VICTIM` 类空转项（`r50-negative-tests.ps1:429` 只排除了 `NO-EXTERNAL-FILE`），否则"31/31"的强度被高估——虽然本轮实测 31 项里 `NO-VICTIM` 计数为 0，该逻辑缺陷仍应修。

---

## 附：复核边界自证

- 未执行 `git clone/fetch/push/pull`，未访问 github.com 或任何网络地址。
- 未修改工作区任何文件（本报告与 `_r51_reviewer_progress.md` 除外）。
- 全部 20 项篡改在 `F:\Claude\temp\r51-review\` 副本进行；测试用 Job 与子进程已 `TerminateJobObject` 并关闭句柄。
- 未创建账户/组/ACL/`DSH-DATA`，未写凭据，未起 Worker。
- 时间盒：21:59 起，22:30 收口。
