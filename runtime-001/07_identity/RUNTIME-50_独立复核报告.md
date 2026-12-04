# RUNTIME-50 独立复核报告

- 复核者：独立 Reviewer（agent-3），立场为**找问题**，不为确认交付成果而取证
- 工作副本：`F:\DSH\test_demo\draft\gh-sync`，基线 `HEAD=b653a52`，R50 改动为**工作区未提交修改**（`git status` 显示 4 个 M 文件 + 大量未跟踪证据目录）
- 复核对象文件的实测身份（复核结束时）：

| 文件 | 字节 | SHA256 前 16 | mtimeUtc |
|---|---|---|---|
| `r49-watchdog-verify.ps1` | 34,381 | `63105426F6619DD8…` | 2026-12-04T12:34:56Z |
| `r49-watchdog-recheck.ps1` | 21,451 | `D30239F365AC08D5…` | 2026-12-04T12:36:25Z |
| `wd-lib.ps1` | 27,717 | `7D27F8BA5006DF56…` | 2026-12-04T11:55:43Z |
| `r50-negative-tests.ps1` | 16,718 | `9697D8741FF4A5F9…` | 2026-12-04T12:35:27Z |
| `r49-watchdog-test.ps1` | 34,490 | `98C09352B5C15207…` | 2026-12-04T12:41:01Z |

> **过程事实必须写明**：本复核进行中（20:32 起）这三个判定器文件与负向套件被**改动过**（mtime 从最初读到的 31935/19725/12772 B 变为 34381/21451/16718 B）。我因此在 §3/§5 分别给出"快照时点"与"最新版"两套结论；**§0 与 §8 的判定一律针对复核结束时（上述哈希）的最新版**。这也意味着交付方在复核期间修改判据——该行为本身应记录，但不影响对其当前状态的判定。

---

## 0. 三项 P1 判定表

| 项 | 判定 | 一句话理由 |
|---|---|---|
| **R50-01** 心跳证据强制校验 | **FAIL** | 主干四项（count≥1 / timeline 非空 / lastHeartbeat 可解析 / killedUtc 严格在后）确实收紧了，但**时间只与自身比较、不与任何外部锚比较**：`killedUtc` 改成 2030 年仍 PASS，`lastHeartbeatUtc` 改到整条 timeline 之前（内部自相矛盾）仍 PASS，`heartbeatCount=7` 而 timeline 只剩 3 条仍 PASS。此外整条 kill 证据链可被 `normalClose=true` 整体绕过（见下）。 |
| **R50-02** PID 身份证据强制校验 | **FAIL** | "每个 PID 必须带可解析 startUtc、perPidGone 必须与 pidsBeforeTriples 逐 pid 一致"确已实现且能拒绝单点篡改。但**身份对本身没有外部基准**：把 `jobPidsBefore` 与 `pidsBeforeTriples`、`perPidGone` 一起改成同一组**不存在的 PID**（自洽伪造），verify/recheck 双双 PASS；把成员集从 5 个缩小到 3 个（job+triples+perPid+external 同步删）也 PASS；改写某成员 startUtc 而 `run.state.json` 仍记真值也 PASS。防 PID 复用只在"证据未自洽伪造"时有效。 |
| **R50-03** WD-02 外部进程血缘枚举 | **FAIL** | 扫描器实现是真的（PPID 建树、3 趟采样、race 上报、`Test-WdLineageGone` 按 pid+创建时间复核），不是纯标志位。但：(a) **种子方式无法覆盖"从未与 Main/Job 建立父子关系"的进程**——我实测 WMI 派生的 cmd.exe（ppid=WmiPrvSE）完全不在 members 内且 `authoritative=True, races=0`；(b) `passes=0`、`passes=1` 直接改 JSON 仍 PASS（趟数是自报的，未校验）；(c) 叶子成员从 before+after 同时删除仍 PASS（无成员集锚）；(d) 把缺失的父 pid 自写进 `externalParentPids` 白名单即闭合血缘，PASS。**因此"无逃逸后代"未被证明**（详见 §7）。 |

**总判定：FAIL。不同意"三项 P1 已完成"。**

---

## 1. 实际读过的文件与实际跑过的命令

### 1.1 完整读过（内容级）
- `runtime-001\impl\watchdog\r49-watchdog-verify.ps1`（605 行快照版全文；最新版按 diff 定位关键分支）
- `runtime-001\impl\watchdog\wd-lib.ps1` 第 450–712 行（`Get-WdField` / `Invoke-WdLineageScan` / `Test-WdLineageGone` / `Start-WdSuspendedProcess`）
- `runtime-001\impl\watchdog\r49-watchdog-test.ps1` 第 255–348 行（WD-02 血缘采集与回收后复核的驱动部分）
- `runtime-001\impl\watchdog\r50-negative-tests.ps1` 第 1–90、225–344 行（套件框架 + N14/N15/N16/N17 及其 skip 分支）
- `runtime-001\impl\watchdog\r49-watchdog-recheck.ps1` 参数块与关键检查项定位（`J_main_saw_worker_in_job`、`K_external_lineage`、`I_main_evidence`）

### 1.2 证据文件（逐字段读）
- `evidence\a0-r49\20261204T121832Z-WD-02-main-killed\`：`run.state.json`、`run.state.watchdog-verdict.json`、`run.state.main-verdict.json`、`kill-proof.json`、`external-lineage-before-kill.json`、`external-lineage-after-reclaim.json`、`verify-*.json`
- `evidence\a0-r50\negative-prefix.json`、`negative-postfix.json`

### 1.3 实际执行过的命令（全部在 %TEMP%，未改动工作副本任何文件）
```powershell
git -C <repo> show b653a52:runtime-001/impl/watchdog/r49-watchdog-verify.ps1   # 取旧判定器
git -C <repo> show b653a52:runtime-001/impl/watchdog/r49-watchdog-recheck.ps1
git -C <repo> show b653a52:runtime-001/impl/watchdog/wd-lib.ps1
git -C <repo> diff b653a52 -- runtime-001/impl/watchdog/r49-watchdog-verify.ps1
# 变异矩阵（自写脚本）：
%TEMP%\r50-repro\mutate.ps1       # M01-M18 变异 + A01-A10 攻击，新旧判定器对跑
%TEMP%\r50-repro\attack2.ps1      # A11-A16
%TEMP%\r50-repro\attack3b.ps1     # A17-A24（verify / recheck / old 三方对跑）
%TEMP%\r50-repro\current.ps1      # C-* 对最新版重跑
# WMI 逃逸实测（真实进程）：
. wd-lib.ps1; Invoke-WdLineageScan -RootPids @($PID) -Passes 3 -PassDelayMs 200
Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{CommandLine='cmd.exe /c ping -n 20 127.0.0.1 > nul'}
```
未执行任何 git 网络操作，未访问 GitHub，未修改 `runtime-001` 下除本报告与进度文件之外的任何文件。

---

## 2. 修复前漏洞复现（证明漏洞真实存在）

方法：`git show b653a52:…` 取出旧判定器到 `%TEMP%\r50-repro\old\`，把 `20261204T121832Z-WD-02-main-killed` 原始证据复制到 `%TEMP%\r50-repro\base\`，每个变异只改一处，**先确认基线为 PASS**（否则变异实验无意义），再逐项变异。

**基线**：旧判定器对未改动证据 `VERIFY_VERDICT=PASS`（exit 0）。基线成立。

**18 项变异，旧判定器 18/18 全部仍然 PASS**：

| ID | 变异 | 旧判定器 |
|---|---|---|
| M01 | `heartbeatCount = 0` | **PASS** |
| M02 | 删除 `kill-proof.json` | **PASS** |
| M03 | `heartbeatTimeline = []` 且 count=0 | **PASS** |
| M04 | `killedUtc` 早于 `lastHeartbeatUtc` | **PASS** |
| M05 | `killedUtc = "not-a-time"` | **PASS** |
| M06 | 删除 `lastHeartbeatUtc` | **PASS** |
| M07 | 某 PID `startUtc = ""` | **PASS** |
| M08 | 某 PID `startUtc = 20261204`（错类型） | **PASS** |
| M09 | 某 PID `startUtc = "yesterday-ish"` | **PASS** |
| M10 | `perPidGone` 与 `pidsBeforeTriples` 的 startUtc 不一致 | **PASS** |
| M11 | `perPidGone` 某条 startUtc 为空串 | **PASS** |
| M12 | 删除 `external-lineage-before-kill.json` | **PASS** |
| M13 | 删除 `external-lineage-after-reclaim.json` | **PASS** |
| M14 | 外部快照丢掉 Job 已知成员 29632 | **PASS** |
| M15 | 外部回收后复核把某成员标 `alive=true` | **PASS** |
| M16 | `raceWarnings` 非空 | **PASS** |
| M17 | `scanComplete=false` | **PASS** |
| M18 | `scanAuthoritative=false` | **PASS** |

**结论**：RUNTIME-49 Reviewer 指出的漏洞是**真实存在**的，不是误报。旧判定器对"心跳缺失/伪造时间/PID 无身份/外部血缘缺失或矛盾"全部无感，唯一的拒绝来自 `gone` 布尔本身（原 N12）。

---

## 3. 新判定器拒绝验证（逐项 verdict）

同一批变异对**当时快照**的 R50 判定器（`r49-watchdog-verify.ps1` 31,935 B，12:15Z）重跑：

| ID | 变异 | 新 verify | 是否拒绝 |
|---|---|---|---|
| M01 | heartbeatCount=0 | INSUFFICIENT_EVIDENCE | ✅ |
| M02 | 删 kill-proof | INSUFFICIENT_EVIDENCE | ✅ |
| M03 | timeline=[] + count=0 | INSUFFICIENT_EVIDENCE | ✅ |
| M04 | killedUtc < lastHeartbeat | FAIL | ✅ |
| M05 | killedUtc 不可解析 | INSUFFICIENT_EVIDENCE | ✅ |
| M06 | 删 lastHeartbeatUtc | INSUFFICIENT_EVIDENCE | ✅ |
| M07 | startUtc="" | FAIL | ✅ |
| M08 | startUtc 整数 | FAIL | ✅ |
| M09 | startUtc 不可解析 | FAIL | ✅ |
| M10 | perPid 与 triple 时间不符 | FAIL | ✅ |
| M11 | perPid startUtc 空串 | FAIL | ✅ |
| M12 | 删 before 血缘 | INSUFFICIENT_EVIDENCE | ✅ |
| M13 | 删 after 血缘 | INSUFFICIENT_EVIDENCE | ✅ |
| M14 | 外部丢 Job 成员 | INSUFFICIENT_EVIDENCE | ✅ |
| M15 | 外部显示存活 | FAIL | ✅ |
| M16 | raceWarnings 非空 | INSUFFICIENT_EVIDENCE | ✅ |
| M17 | scanComplete=false | INSUFFICIENT_EVIDENCE | ✅ |
| M18 | scanAuthoritative=false | INSUFFICIENT_EVIDENCE | ✅ |

**18/18 全部拒绝。R50-01/R50-02/R50-03 的主干收紧是真实的，不是文档层面的宣称。**

同时核对交付方自己的负向证据：
- `negative-prefix.json`：14 项只拒 1 项（仅 N12）→ 与我 §2 的复现方向一致（其标签写 `PRE-FIX-CONTROL`，verifyScript 指向 `F:\Claude\temp\r50-prefix-impl\`，非仓库路径，可信度中等但结论方向与我独立复现一致）
- `negative-postfix.json`：14 项全拒，与其当时判据一致

**但**：`negative-postfix.json` 只有 N01–N13+N04b 共 14 项，**不含** 套件当前版本里已存在的 `N14 normalClose flip` / `N15 self-parent` / `N16 parent cycle` / `N17 drop from both`。即**已归档的负向证据与当前套件版本不一致（证据过期）**，不能用"14/14 全拒"证明这四类也已被拒。

---

## 4. R50-03 深度检查：是真实血缘还是标志位

### 4.1 结论：**是真实血缘实现，不是加标志位**
`wd-lib.ps1:475 Invoke-WdLineageScan` 的实际行为：
- `Get-CimInstance Win32_Process` 取 `ProcessId/ParentProcessId/Name/CreationDate`，**不依赖 CommandLine**（`CommandLine` 虽被 Select 但未参与判据；`name` 仅作记录字段）
- 用 `childrenOf[$ppid]` 建父子索引，从 `RootPids` + `MustIncludePids` 做 BFS 闭包（`:528-546`）
- 多趟采样，逐 pid 记 `seenInPasses`；`seenInPasses < 趟数` 记 race，`races.Count > 0` 则 `authoritative=false`（`:561-586`）
- 某趟 CIM 失败 → `scanComplete=false`（`:591`）
- `Test-WdLineageGone`（`:600`）按 **pid + CreationDate 双匹配**判定存活；pid 相同但创建时间不同 → 判"原进程已死、pid 被复用"

这一点是**实质性实现**，值得肯定。`after` 证据 `checks` 也确实是逐成员 9 条全量核对（不是抽样）。

### 4.2 但判定器侧存在三处"自报即信"
| 问题 | 证据 | 实测结果 |
|---|---|---|
| `passes` 完全自报，未与任何东西交叉校验 | `verify` 只读 `scanComplete`/`scanAuthoritative`/`members`/`raceWarnings`，从不读 `passes` | 把 `passes` 改成 `0` 或 `1` → **PASS** |
| "成员集不变"用 before.Count == after.checks.Count 作代理 | 两次观测同步删除一个叶子后计数仍相等 | 删除 24700（conhost，叶子）from before+after → **PASS** |
| 血缘闭合靠 `externalParentPids` 自声明 | `verify:411` 直接采信该数组为 boundary | 把缺失的父 pid `29632` 写入 `externalParentPids` 并把该成员 `ppid` 置 null → **PASS** |

### 4.3 编译器侧进步（复核期间新增，应记录）
最新版 `verify:422-460` 增加了自父检测（`:436`）与父链环检测（2 节点以上环）；我的 A03（`ppid=自身`）与 A15（2 环）在最新版由 PASS 转为 `INSUFFICIENT_EVIDENCE`，**该两项攻击已被修复**。这是判据补强，不是放松。

---

## 5. 我对新判定器的攻击与结果

共设计并实测 **24 个**篡改场景。以下"最新版结果"针对 §0 表中的哈希版本。

### 5.1 成功的攻击（判定器仍给 PASS）

| ID | 攻击 | verify | recheck | 性质 |
|---|---|---|---|---|
| **A11b** | **`normalClose=true` + 删 `kill-proof.json` + 删两个 lineage 文件 + 清空 `perPidGone`/`pidsBeforeTriples`/`jobPidsBefore` + `main.result=COMPLETE` + `state.stage=DONE`** | **PASS** | **PASS** | **致命**：整条 kill 路径的 R50-01/02/03 证据被一次性免检 |
| A02 | `jobPidsBefore`+`pidsBeforeTriples`+`perPidGone` 全改为一组**不存在的 PID**（40001–40005）且三者自洽，external 同步对齐 | PASS(快照版) | — | 自洽伪造无外部基准 |
| A04 | 叶子成员从 before+after **同时删除** | PASS | PASS | 无成员集锚 |
| A06 / A13 | 声称的 Job 成员集 5→3，job/triples/perPid/external 同步缩小；`mainJobMembership` 仍写 5 个 | PASS | PASS | Job 成员数无独立锚（recheck 的 J 项只看"有没有至少一条 workerInJob"，不看集合大小） |
| A09 / A14 | 把某成员 `startUtc` 在 triple+perPid 内改成同一假值，`run.state.json` 仍记真值 | PASS | PASS | **verify 完全不读 `run.state.json` 的 triple** |
| A07 | 成员 `ppid` 置 null，并把该 pid 塞进 `externalParentPids` 白名单 | PASS | PASS | 血缘闭合可自声明 |
| A16 | `jobPidsAfterScan` 额外塞一个从未被核对过的 pid 43999 | PASS | PASS | 该字段被采集但两个判定器都不读 |
| A17 | `lastHeartbeatUtc` 改到**整条 timeline 之前**（内部自相矛盾） | PASS | PASS | 只查可解析与 > killedUtc 的反面 |
| A18 | `killedUtc = 2030-06-01`（远未来） | PASS | PASS | 时间无"不晚于现在"上界 |
| A19 | `heartbeatCount=7` 但 timeline 只剩 3 条 | PASS | PASS | count 与 timeline 长度无一致性校验 |
| A22 | `events=[]` + `stageFinal=null` | PASS | PASS | 事件轨迹完全不被使用 |
| A23 | 删除 `run.state.json` | PASS | PASS | 缺失即"不检查"而非"证据不足" |
| X-passes | `passes=0` / `passes=1` | PASS | PASS | 多趟采样可自报 |
| X-impostor | 在外部成员里加一个 `ppid=34128`（真实根）、`alive=false` 的**完全虚构成员** | PASS | PASS | 只增成员不受罚 |

### 5.2 未成功的攻击（已被拒绝，说明这两处收紧有效）
| ID | 攻击 | 最新版 verify |
|---|---|---|
| A03 | 成员 `ppid = 自身`（自环） | INSUFFICIENT_EVIDENCE ✅ |
| A15 | 两个虚构成员互为父（2 环） | INSUFFICIENT_EVIDENCE ✅ |
| A08 | after 里对同一 pid 重复 check，另一成员漏检 | INSUFFICIENT_EVIDENCE ✅（`notRechecked` 生效） |
| A10 | `killedUtc` 等于 `lastHeartbeatUtc` | FAIL ✅ |
| A21 | `heartbeatCountAtKill=99 > 最终 count` | FAIL ✅（但 **recheck 判 PASS** ——两判定器不等价） |
| A24 | `mainJobMembership=[]` | **PASS**（recheck 判 FAIL）——⚠️ 见 §5.3 |
| orphan 对照 | 成员父 pid 不存在且未声明 | INSUFFICIENT_EVIDENCE ✅ |

### 5.3 两个判定器**不等价**（第二判定器独立性可疑之处）
| 场景 | verify | recheck |
|---|---|---|
| A24 `mainJobMembership` 清空 | **PASS** | FAIL |
| A21 `heartbeatCountAtKill=99` | FAIL | **PASS** |

`recheck` 的 `J_main_saw_worker_in_job` 是**两个判定器中唯一的跨文件锚**（拿 `main-verdict.json` 的 `mainJobMembership` 去对 `watchdog-verdict.json`），而第一判定器没有这一项；反过来 `recheck` 缺 `heartbeatCountAtKill` 的合理性检查。二者"互相独立"是事实（`recheck` 确实没 dot-source `verify` 或 `r46-judge`），但**独立不等于等价**，任一方单独 PASS 都不足以定案——这与交付方宣称的"双判定器"给人的置信感不符。

---

## 6. 判据放宽检查（b653a52 vs 当前，是否只有收紧）

方法：`git diff b653a52 -- <file>` 逐条看被删除/改写的条件。

### 6.1 结论：**没有发现把判据改宽的改动**，但发现**一个被反复使用的免检分支**。

被删除的旧代码仅 3 处（`git diff` 中 `^-` 且非注释）：
1. `per_pid_gone` 的旧 reason 字符串（改为携带 `identityBad` 明细）→ 收紧
2. 旧 `main_evidence` 的 `$ok = ($null -ne $mp) -and ($hr -is [int] -or …)` → 替换为 R50-01 五段式判定 → **显著收紧**
3. 旧 `main_evidence` 的缺失分支文本 → 收紧

新增项（`normal_close_consistency`、`selfParent`、`lineageCycle`、`identityBad`、`setChanged`、`notRechecked`、`extIdentityBad`）**全部是加严**。`isKillPath` 判别式在两处（`:322`、`:522`）重复定义，逻辑一致，无矛盾。

### 6.2 `isKillPath` / `normalClose` 是否被滥用为免检通道 —— **是**
`isKillPath` 的判定完全来自**被判定对象自己写的两个字段**：
```powershell
$nc = Get-Dv $wd 'normalClose'      # watchdog 自己写的
$ml = Get-Dv $wd 'mainLost'         # watchdog 自己写的
if ($nc -ne $true) { $isKillPath = $true }
if ($ml -eq $true) { $isKillPath = $true }
```
一旦 `normalClose=true`：
- `E6` 走 `normal_close_no_kill` 分支 → **`per_pid_gone`（R50-02 的全部身份校验）、`reclaim_conditions`（成员非空/终止成功）完全不再执行**
- `E8 external_lineage` → 直接 `N/A`（R50-03 全部校验消失）
- `E9 main_evidence` 走正常关闭分支 → **`kill-proof.json`、`killedUtc`、`heartbeatCountAtKill` 全部不要求**

最新版新增的 `normal_close_consistency` 只检查三点：`mainLost!=true`、`state.stage!='RUNNING'`、`perPidGone` 无 `gone=false`。**前两点都写在同一个攻击者完全控制的证据目录里**。我的 A11 因 `state.stage=RUNNING` 被拦；**A11b 只把 `stage` 改成 `DONE` 就恢复 PASS**（`state_reflects_outcome` 只要求 `watchdogResult` 非空，不校验 `stage` 是否与 `normalClose` 自洽）。因此这条通道**只是从"零门槛"变成"一字段门槛"**，不构成有效的免检阻断。

这是本次复核**最重要的单点发现**：R50-01/02/03 三项在 kill 路径上做得再严，只要 `normalClose` 可被翻转并配套改一个 `stage` 字段，三项全部不生效。

---

## 7. "无逃逸后代"是否得到证明

### 明确回答：**没有得到证明。**

三条独立理由：

**(1) 种子结构上无法覆盖"从未与 Main/Job 建立父子关系"的进程。**
`r49-watchdog-test.ps1:281`：
```powershell
$preScan = Invoke-WdLineageScan -RootPids @($mainPidForScan) -MustIncludePids @($jobPidsNow) -Passes 3 -PassDelayMs 250
```
闭包 = Main 的后代 ∪ Job 已知 PID 的后代。一个进程若 (a) 不是 Main 的后代、(b) 不在 Job 里——例如 WMI/服务派生的进程、被显式 re-parent 的进程、经 `CreateProcessWithLogonW` 以其他账户启动的进程——**永远不会进入 members**，扫描也不会报 race。

**我用真实进程实测了这一缺口**（不是推理）：
```
root=32028
before members=2
wmiChild=17796         (Invoke-CimMethod Win32_Process Create)
wmiChild ppid=5056  name=cmd.exe      ← WmiPrvSE，不是 32028
after members=2  containsWmiChild=False
authoritative=True  races=0
```
即：**扫描器对该逃逸进程完全无感，还自报 `authoritative=True`、`races=0`**。这与项目记忆中已确认的"WMI 派生进程既不在父子树也不在 Job"完全吻合（`CreateProcessWithLogonW` 路径同理）。

**(2) 成员集没有独立锚，"少看见几个"与"本来就只有几个"不可区分。**
before/after 的一致性检查只有 `bMembers.Count == aChecks.Count`；两者同步删除即通过（A04 实测 PASS）。`jobPidsAfterScan` 虽被采集却无人读取（A16 实测 PASS）。`externalParentPids` 由采集端自声明（A07 实测 PASS）。因此"外部扫描覆盖了应当覆盖的全集"这一命题**没有任何独立证据支撑**。

**(3) 实测证据本身也显示过一次"父进程先退"的情形。**
`external-lineage-before-kill.json` 中 pid 29632（cmd.exe）的 `ppid=29320`，而 29320 记录在 `exitedParentPids`。这说明采集时确实发生过祖先先退；一旦这种情形发生，**该子树的祖先链就断了**，`childrenOf` 闭包对"在断链之前就已脱离的兄弟节点"不可见。

**因此**：`external_lineage` 的 PASS 只能证明"**被观察到的这 9 个成员**在回收后都不在了"，不能证明"**Worker 树没有成员逃逸**"。把前者当作后者，正是 RUNTIME-49 Reviewer 反对的那个逻辑跳跃，**R50 没有消除它，只是把缺失的外部观测补上了一层**。而交付方 `verify` 的 reason 文案 `every observed descendant is gone and none escaped coverage` 中的 "none escaped coverage" 属于**超出证据的表述**。

---

## 8. 总判定 + 是否同意"三项 P1 已完成"

### 总判定：**FAIL**

| 项 | 判定 | 不通过的决定性理由 |
|---|---|---|
| R50-01 | **FAIL** | `killedUtc` 可改为任意未来时间仍 PASS；`lastHeartbeatUtc` 可早于整条 timeline 仍 PASS；`heartbeatCount` 与 timeline 长度可不一致仍 PASS；整链可被 `normalClose=true` 绕过（A11b PASS） |
| R50-02 | **FAIL** | 身份三元组无外部基准：全部替换为不存在的 PID 且自洽即 PASS（A02）；成员集可 5→3 缩小（A06/A13）；`startUtc` 可整体改写而 `run.state.json` 的真值不被使用（A09/A14）；`perPidGone`/`triples` 可被清空并经 `normalClose` 免检（A11b） |
| R50-03 | **FAIL** | 种子方式结构上无法发现非父子关系进程（WMI 实测逃逸、扫描自报 authoritative）；`passes` 自报可改为 0/1；成员集可同步删减；血缘闭合可自声明；"无逃逸"未被证明 |

### 是否同意"三项 P1 已完成"：**不同意**

已确认**真实进步**（应如实记入）：
- 18 项单点篡改从"旧判定器 18/18 PASS"变为"新判定器 18/18 拒绝"，R50-01/02/03 的主干判据确有实质收紧，非文档宣称
- `Invoke-WdLineageScan` 是真血缘实现（PPID 闭包 + 多趟采样 + race 上报 + pid/创建时间双匹配），不是标志位
- 复核期间作者补上了自父/父链环检测，我的 A03/A15 由 PASS 转拒绝
- 负向套件已扩到 N17，方向正确

但**不足以判 PASS**，因为：
1. 三项都存在**可复现的 PASS 级绕过**（A11b 一个攻击同时打穿三项）
2. "无逃逸后代"在**结构上**未被证明，且我用真实 WMI 进程演示了逃逸进程对扫描器不可见
3. 两个判定器**互不等价**，任一方 PASS 都不能独立定案
4. 已归档的负向证据（`negative-postfix.json`）**落后于当前套件**（缺 N14–N17），"14/14 全拒"不覆盖复核者后来发现的四类攻击

### 建议的最小整改（按优先级）
1. **封死 `normalClose` 通道**：`normalClose=true` 时必须由**独立于该证据目录**的观测证明"Job 自然排空"（如 Job accounting 的 `TotalProcesses`/`ActiveProcesses` 归零时刻），否则一律 INSUFFICIENT_EVIDENCE；至少要求 `state.stage` 与 `normalClose` 的**产生方**不同源
2. **给成员集加独立锚**：用 Main 自己写的 `mainJobMembership` 与 watchdog 的 `jobPidsBefore` **双向**互相校验（现在只有 recheck 单向且不校验大小），两个判定器都加
3. **时间加外部上界**：`killedUtc` 不得晚于 `verify` 运行时刻 + 容差；`heartbeatCount` 必须等于 `heartbeatTimeline.Count`；`lastHeartbeatUtc` 必须等于 timeline 末项
4. **`passes` 参与判据**：`passes < 3` 直接 INSUFFICIENT_EVIDENCE
5. **正视种子缺口**：在文档与判据中把 R50-03 的结论限定为"被观测成员集已清空"，**删除 "none escaped coverage" 之类超证据表述**；若要真正证明无逃逸，需要 Job accounting（`JOBOBJECT_BASIC_ACCOUNTING_INFORMATION`）或全程 ETW 进程事件，而非父子遍历
6. **重跑负向套件并归档**：让 `negative-postfix.json` 与当前 `r50-negative-tests.ps1`（N01–N17）一致，否则证据与代码版本不符

---

### 附：本复核的边界
- 未执行任何 git 网络操作；未修改 `runtime-001` 下除本报告与进度文件外的任何文件
- 所有变异与攻击均在 `%TEMP%\r50-repro\` 的副本上进行
- WMI 逃逸实测启动了 1 个 `cmd.exe /c ping`（真实进程），测试后已 `Stop-Process`；未创建账户/组/ACL/`DSH-DATA`，未写凭据
- 复核期间判定器文件被第三方改动，已在 §0 顶部与 §3/§5 分别标注时点；§0/§8 只对复核结束时哈希版本的判定负责
