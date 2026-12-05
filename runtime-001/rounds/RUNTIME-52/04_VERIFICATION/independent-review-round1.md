# RUNTIME-52 独立对抗复核报告（Reviewer：agent-3）

- 工作目录：`F:\Claude\temp\r52-review`（唯一工作区；只写 `attacks/` 与本文件）
- 复核时点：2026-12-05 01:35 起（Asia/Shanghai）
- 环境：Windows / `powershell.exe` 5.1.22621.6133；当前主体 `DESKTOP-V42JQB9\wu'lei`
- 结论用语：仅 PASS / FAIL / INSUFFICIENT_EVIDENCE / NOT_APPLICABLE；观察不到 → INSUFFICIENT_EVIDENCE，实际观察到错误 → FAIL

> 本报告分两阶段，**Phase 1 为盲审**：只读 `taskbook.md`、`code/`、`evidence/`、`results/`，未打开 `report/`，未读 `F:\DSH` 下任何内容（含项目代码、记忆、历史证据、开发报告）。Phase 1 的结论在打开执行报告之前已写入本文件。Phase 2 见 §5 起。

---

# Phase 1 — 盲审

## 0. 边界、材料与方法

### 0.1 授权材料清点（`F:\Claude\temp\r52-review`）

| 文件 | 字节 | SHA256 |
|---|---|---|
| `taskbook.md` | 11955 | —（需求转录，无哈希要求） |
| `code/r49-watchdog-verify.ps1` | 86032 | `1B5F4337…2FB2FC7A` |
| `code/r49-watchdog-recheck.ps1` | 52646 | `415C1A47…C8E4DDB4D3` |
| `code/wd-main.ps1` | 11729 | `F6F1D379…0B72D10C34` |
| `code/r52-negative-tests.ps1` | 48676 | `20AE0B7F…1D3F2FDBF8` |
| `code/CODE_MANIFEST.json` | 4633 | `C93EF6E3…FA5F437F` |

`code/` 四个脚本的实际 SHA256 与 `CODE_MANIFEST.json` 逐字节一致（4/4），manifest 自身与实际内容亦一致。即：**交付的代码字节与其登记一致**（这一点成立）。

### 0.2 盲审纪律

Phase 1 期间只读上述 4 个脚本、`taskbook.md`、`evidence/`、`results/` 与后续自建的 `attacks/`。`report/` 目录留到 §5 才打开；`F:\DSH` 全程未访问（本轮任何命令的路径均在 `F:\Claude\temp\r52-review` 与 `%TEMP%` 替代目录内）。

### 0.3 一个必须先说的交付缺陷（X1）：第一判定器在交付包内无法执行

`r49-watchdog-verify.ps1` 第 42 行：

```powershell
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'r46-judge.ps1')
```

即它要求 `<code 的父目录>\r46-judge.ps1`。该文件**不在交付的 `code/` 里**（清单只有 4 个脚本），而 `Get-Dv` / `Get-CollectionState` 是全文 60+ 处调用的唯一取值入口。实测（原样执行交付文件，未做任何修改）：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File F:\Claude\temp\r52-review\code\r49-watchdog-verify.ps1 `
  -CaseDir F:\Claude\temp\r52-review\attacks\B0-baseline `
  -ResultDir F:\Claude\temp\r52-review\attacks\logs\asdelivered
```

实测输出（节选）与退出码：

```
EXITCODE=1
r49-watchdog-verify.ps1 : The term 'F:\Claude\temp\r52-review\r46-judge.ps1' is not
recognized as the name of a cmdlet, function, script file, or operable program.
  + CategoryInfo : ObjectNotFound: (F:\Claude\temp\r52-review\r46-judge.ps1:String)
  + FullyQualifiedErrorId : CommandNotFoundException, r49-watchdog-verify.ps1
```

**结论：按交付原样，第一判定器零输出、退出码 1，无法复核任何证据。** 第二判定器 `r49-watchdog-recheck.ps1` 明确不 dot-source 任何库（第 7-9 行注释），可独立运行。

为完成复核，我把两个判定器**逐字节复制**到 `attacks/_judge/code/`，并按源码中已被明确写出的语义重建缺失依赖 `attacks/_judge/r46-judge.ps1`（2145 B，SHA256 `60CB3831…ED3535C5C`）：

- `Get-Dv`：对象为 `$null` 或属性不存在 → `$null`；否则 `return ,$p.Value`（源码第 269-271 行注释明确要求保留空数组，否则空数组会被管道展平成 `$null`）；
- `Get-CollectionState`：五态 `MISSING / NULL / WRONG_TYPE / EMPTY / NONEMPTY`（源码第 166、234-236、922 行的用法要求）。

**该重建的自证**（见 §3）：用这套副本 + 重建依赖驱动**交付方自己的** `r52-negative-tests.ps1`，53 个用例的四态结论与开发方 `results/negative-tests-postfix.json` **逐例零差异**（53/53），聚合数字也完全一致。因此后文所有实测结论不依赖我对库函数语义的猜测。

判定器副本哈希（与交付文件相同，未改一字节）：

| 副本 | SHA256 |
|---|---|
| `attacks/_judge/code/r49-watchdog-verify.ps1` | `1B5F43378217BE00657298E618CE7A6BEBF14759849FFEEC1289E7302FB2FC7A` |
| `attacks/_judge/code/r49-watchdog-recheck.ps1` | `415C1A47D64935B768A6D83F7627AFC29C6CA4231D8EE3EA6E4371C8E4DDB4D3` |
| `attacks/_judge/r46-judge.ps1`（重建） | `60CB383168EBAE3971AB5651F65A5DE8F99B66995F4E784CFAEE8DBED3535C5C` |

### 0.4 基准证据（`evidence/`）

`evidence/` 是一份真实的 WD-02 kill 取证集（2026-12-04T14:46，runTag `run.state`）：5 个 job 成员（25812/27676/27164/29452/34264）、7 次心跳（间隔约 309-317 ms）、`killedUtc=14:46:12.7838924Z`、`lastHeartbeatUtc=12.5668862Z`、外部谱系 9 个成员、`watchdog.result=PASS`、`main.result=INCOMPLETE`。

关键事实：该证据集**没有** `heartbeatPeriodMs`、**没有** per-beat `monoMs`、**没有** `heartbeatIndependence`、**没有** `evidenceProvenance`。即它是 R52 生产者改造**之前**的产物（`wd-main.ps1` 第 196、206 行才写入这两个新字段）。这直接决定了两条独立通道判据在"诚实基线"上只能是 INSUFFICIENT_EVIDENCE（实测见 §2 基线）。

对 `evidence/` 的基线复判（用副本 + 重建依赖）：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File attacks\_judge\code\r49-watchdog-verify.ps1 `
  -CaseDir attacks\B0-baseline -ResultDir attacks\B0-baseline -HeartbeatPeriodMs 300
# → exit 6 ; VERIFY_STRUCTURAL_VERDICT=PASS ; VERIFY_VERDICT=INSUFFICIENT_EVIDENCE
powershell.exe -NoProfile -ExecutionPolicy Bypass -File attacks\_judge\code\r49-watchdog-recheck.ps1 `
  -CaseDir attacks\B0-baseline -HeartbeatPeriodMs 300
# → exit 6 ; RECHECK_STRUCTURAL_VERDICT=PASS ; RECHECK_VERDICT=INSUFFICIENT_EVIDENCE
```

与开发方 `results/c02-negative-postfix.txt` 第 2 行 "`[baseline] untouched copy: verify=INSUFFICIENT_EVIDENCE recheck=INSUFFICIENT_EVIDENCE`" 一致。

---

## 1. 代码逐项核对（重点检查清单）

### 1.1 L-2 / TASK-01：心跳时间线判据

| 任务书要求 | 实现位置 | 实测结论 |
|---|---|---|
| 严格递增，不允许相同时间戳 | verify 1020-1030（`if ($tlTimes[$i] -le $tlTimes[$i-1])`，1026）；recheck 300-308（304 同样 `-le`） | **成立**。相等判 FAIL。L2-01（7 拍同戳）postfix 双 FAIL，我的复跑同 |
| 相邻间隔合理性，最小间隔依据实际配置周期、不得硬编码 | verify 1049-1073（`minGapMs = $hbPeriod * 0.5`，1063）；recheck 315-333 | **半成立**：确实无硬编码，但取值顺序是**证据字段优先、调用者参数次之**（verify 1052 先于 1055；recheck 319 先于 321）。见缺陷 X2 |
| 时间线首尾、数量、最后心跳与终止时刻交叉校验 | 首拍锚 Main 启动/running 事件 verify 1079-1107、recheck 359-381；数量 verify 1126-1129、recheck 335；`lastHeartbeatUtc` == 末拍 verify 1134-1142、recheck 336；`killedUtc > lastHb` verify 1153；driver 采样 `heartbeatCountAtKill` 1111-1120 / 347-358 | **成立但覆盖面有限**：所有锚点只约束**首拍**；末拍只有"== lastHeartbeatUtc"与 `killedUtc - lastBeat ≤ 600 s`（verify 1149）这一极宽上界。A2 把整条时间线压进 180 ms 后，首拍锚点仍全部通过 |
| 区分墙钟/单调钟，评估回拨与跳变 | 每拍 `monoMs` + 观测者 `samples.monoMs`（verify 1316-1336；recheck 750-765） | **形式成立、实质不成立**：`monoMs` 与墙钟同出 Main 自己写的那份 JSON，二者"一致"是同一支笔的结果；A1 只要按墙钟差值手写 `monoMs` 就满足 |
| 不得把"JSON 严格递增"说成"真实心跳已证明" | verify 1246-1247 主判定 PASS 文案 | **主判定文案诚实**：明写 `RECORD-LEVEL ONLY … It does NOT prove the beats were really emitted`。但**独立通道 PASS 文案过度断言**（verify 1344 / recheck 770）：`distinct observer principal, >=3 sealed samples, monotonic clock agreement` —— 这四项没有一项被判定器实测，全部来自主体可写的字符串/布尔/数组（缺陷 X3） |

**缺陷 X2（节奏基准由被判定主体提供，且压过调用者）。** verify 1049-1058：

```powershell
if ((($hbPeriodRaw -is [int]) ... -ge 50) ...) { $hbPeriod = [int64]$hbPeriodRaw; $hbPeriodSource = 'evidence:heartbeatPeriodMs' }
elseif (($HeartbeatPeriodMs -ge 50) ...)   { $hbPeriod = [int64]$HeartbeatPeriodMs; $hbPeriodSource = 'caller:-HeartbeatPeriodMs' }
```

`heartbeatPeriodMs` 是 Main 自己写进 `main-verdict.json` 的字段（`wd-main.ps1` 第 196 行）。于是**主体声明周期 50 ms，就能把最小间隔门槛从 150 ms 降到 25 ms**，而调用者传入的真实配置 300 ms 被忽略。实测 A2/A2n：7 拍间隔 30 ms，判定器输出 `periodMs=50(evidence:heartbeatPeriodMs)`——即使我同时传了 `-HeartbeatPeriodMs 300`。这与任务书"最小间隔依据**实际配置**的心跳周期确定"相悖；也正是任务书点名必须被拒的"递增但极短间隔"攻击的一个绕过路径。

**不存在"硬编码周期"**：全文没有对 300/任意毫秒常量的直接引用（`50/60000` 只是参数合法区间，`0.5 / 20 / 5000` 是派生倍数）。这一项任务书要求是满足的。

**周期缺失时是否 INSUFFICIENT：成立。** verify 1234-1239（`$hbPeriod -eq 0` → INSUFFICIENT_EVIDENCE）、recheck 400；开发方 L2-07 已覆盖，我复跑亦为双 INSUFFICIENT。

### 1.2 L-3 / TASK-02：Job 成员集证据链

**能力 A（真实内核读取）**：`wd-watchdog.ps1` 侧实现（本轮未交付该文件，仅从 verdict 的 `accountingBefore/After`、`strictListBefore/After`、`accountingSamplesBefore` 结构可见）包含 `TotalProcesses/ActiveProcesses`、`assigned/returned/complete`、`ERROR_MORE_DATA` 扩容痕迹。这部分本轮**未复跑**（需启动真实进程/句柄），本报告不对 A 作独立判定。

**能力 B（独立性与防篡改）：不成立，且可被伪造翻转。** 三处决定性事实：

1. `accountingBefore/strictListBefore/accountingSamplesBefore` 与被检验的 `jobPidsBefore/pidsBeforeTriples/perPidGone` **同处一份 `run.state.watchdog-verdict.json` 的同一个 `reclaim` 块**（证据文件 35-208 行；`wd-main.ps1` 第 36 行由主体创建证据目录，watchdog 侧的写入代码不在授权材料内、本轮未读取）。判定器把它们"互相一致"当成锚（verify 424-495、recheck 495-499），而"一致"完全可以由同一支笔同步改写得到。开发者自己的 N31 之所以被拒，是因为它**没改** accounting 与 Main 记录（尺寸锚与 Main 锚任一即可触发；`L4-41` 只把 accounting 留成 5，仍被判 FAIL）；而 L3-A/L3-B 被拒的原因也不是尺寸锚（见 §2.8 的 A8/A9 实测与 A7 反证）。
2. **判定器唯一"实测"的是它自己的账户名**；主体身份来自 JSON：verify 860-871 取 `mainTriple.owner`，recheck 828-836 同；其余 `writerSid/readerSid/subjectSid/aclIsolated/nonce/sequence/channel` 全部只是字符串/布尔校验（verify 872-897、recheck 837-851）。所以把 `mainTriple.owner` 改成一个"不是判定者"的名字，独立通道判据立即 PASS（A1 实测）。
3. `l2_clock_independence` 同理：`heartbeatIndependence.observerSid/subjectSid/sealed/samples` 全在 `main-verdict.json` 里，主体可写（A1 实测 PASS）。

**任务书点名要求的"external 后代未记账"判据：可被两个可写字段绕过。**

```powershell
# verify 813-833（recheck 787-808 同构）
$acctMainPid = $main.mainPid ; $acctWdPid = $main.watchdogPid
if (($null -ne $acctMainPid) -and ($mpid -eq [int]$acctMainPid)) { continue }
if (($null -ne $acctWdPid) -and ($mpid -eq [int]$acctWdPid)) { continue }
if ((Get-Dv $m 'name') -eq 'conhost.exe') { continue }
if ($acctJobPids -contains $mpid) { continue }
...
if (($null -ne $acctStart) -and ($mStart -lt $acctStart.AddSeconds(-5))) { continue }
if (($null -ne $acctEnd) -and ($mStart -gt $acctEnd.AddSeconds(5))) { continue }
```

- **豁免集合的判据是"名字"和"pid 数字"**，两者都在主体可写的 JSON 里：把一个真实存在、在 Job 运行时段被观测到、却不在 `jobPidsBefore` 里的后代改名 `conhost.exe` → 双判定器 PASS（A4）；同一进程改名为 `notepad.exe` → 双 INSUFFICIENT（A4b 对照）。
- **窗口上下界也由主体的 `startUtc` 决定**：把同一进程的 `startUtc` 写成 2000-01-01（早于 Main 启动 5 s 以上）→ 双判定器 PASS（A5）。
- 因此"Main/watchdog/conhost 豁免"在**语义上**是合理的（扫描里确实会混入这些进程），但在**实现上**不可审计：豁免依据是主体自报的 `name`/`pid`，不是独立观测。任务书要求"将 external 中符合 Main 后代关系、且在 Job 运行时段被观测到、却不在 jobPidsBefore 中的 PID 作为明确异常处理"——当前实现可以被一行字符串改写掉。

**结论：L-3 的 B 能力没有任何一项被满足；"同账户同一份 JSON 的多次复制"仍然是全部证据通道。**

### 1.3 L-4 / TASK-03：双判定器语义分歧

**已真正修好的部分：**

- recheck 现在**比对 PID 集合**，不只看 `workerInJob`：recheck 431-452（`$setOnlyWd` / `$setOnlyMj` 双向差集 → INSUFFICIENT_EVIDENCE），verify 1364-1397 同规则。第 39 例（只改 watchdog JSON、Main 记录不动）postfix 双 FAIL（`c02` 第 53 行），我复跑一致。
- 两边都没有互相 dot-source、也没有复制实现（recheck 自带 `Val/ConvertTo-UtcString/IsBool/ArrCount`，verify 用 `Get-Dv/Get-CollectionState`）；"独立性"在代码层面成立。
- `mainJobMembership` 只列 pid 却 `workerInJob=false` 的自相矛盾锚点，两边都拒（L4-40 postfix 双 IE）。

**未覆盖、且实测可分歧的部分（见 §2 A3/A6）：**

| 事实 | verify | recheck | 后果 |
|---|---|---|---|
| external 成员 `startUtc` 晚于 `killedUtc+5 s` 时是否计入"未记账后代" | 计入（因为 `$acctEnd` 恒为 `$null`，见下） | 不计入（792 行取了 `killProof.killedUtc`） | 同一输入：verify INSUFFICIENT_EVIDENCE / recheck PASS（A3，`RECHECK_AGREES=False`） |
| normal-close 声明是否要求外部谱系 | 要求（verify 540-574，注释明写这是 R50 收口） | `K_external_lineage` 直接 `N/A`（recheck 522-523） | 同一输入：verify INSUFFICIENT_EVIDENCE / recheck PASS（A6） |
| `jobIdentity` 指纹是否要求非零、`opened` 是否为真 | 只要 `expected==observed` 且是 int（verify 140），`0==0`、`opened=false` 也 PASS | 要求 `exp/obs` 非零 int 且 `opened` 为 bool true（recheck 102-104） | 静态可判的分歧（未单独构造用例） |
| `watchdogTriple.owner` 是否必须含 `\` | 只要求是字符串（verify 98） | 要求含 `\`（recheck 73） | 静态可判的分歧（未单独构造用例） |

**verify 侧的一个真实代码缺陷（A3 的根因）：** `$acctEnd` 在 E8b 使用（第 819 行）

```powershell
$acctEnd = Test-UtcField (Get-Dv $killProof 'killedUtc')
```

而 `$killProof` 直到第 962-964 行才被赋值：

```powershell
$killProof = $null
$kpFile = Get-ChildItem -LiteralPath $CaseDir -Filter 'kill-proof.json' ...
if ($kpFile) { $killProof = Get-JsonOrNull $kpFile.FullName }
```

脚本没有 `Set-StrictMode`，所以未定义变量取 `$null`：**verify 的"kill 之后启动的进程"上界过滤恒不生效**。这不制造假 PASS（方向是更严），但它制造了与 recheck 的语义分歧，正好落在 TASK-03 的验收条款上。

### 1.4 套件度量本身的两点问题

1. **"claim 层永不 PASS" 使 "CLAIM_DOUBLE_PASS=0" 不可伪证。** 生产者（`wd-main.ps1`）从不写 `heartbeatIndependence`/`evidenceProvenance`，所以在单账户下**任何**用例的 claim 层都不可能 PASS——包括完全未被攻击的基线（实测基线 claim=INSUFFICIENT）。因此"52 例无一个 claim 双 PASS"这句话，对"判据是否有效"没有任何区分力。真正有区分力的是 `STRUCTURAL` 层；而 `README-REVIEWER.md` 把"negative case 成功"定义为"claim 层不 PASS"，与上述事实叠加后，该定义在本轮是恒真的。
2. **`rejected` 的判定把"分歧"也算作拒绝失败**（`r52-negative-tests.ps1` 142-151：`$ok = $structuralRejected -and $structuralAgrees -and ...`）。于是"某攻击没被拒但它俩一致地 PASS"与"某攻击被拒了但两者给出不同四态"会被混在同一个 `rejected` 计数里；`allRejected` 又在 884 行额外要求分歧为 0。本轮 52/52 说明两者恰好都成立，但度量本身不区分"拒得对"和"拒得不一致"。

---

## 2. 我构造的攻击（9 个攻击用例 + 2 个诊断复现，全部为开发方套件未覆盖）

### 2.0 方法

对每个用例：`attacks/<case>/` = `evidence/` 的逐字节副本（再删掉交付里那份过期的 `verify-20261204T144553Z-WD-02-main-killed.json`，否则两个 `verify-*.json` 会让 recheck 的 `FIRST_VERIFIER_VERDICT` 不可预期），然后只改 JSON。两个判定器一律以 Windows PowerShell 5.1 子进程运行，**并同时传入 `-HeartbeatPeriodMs 300`**（该 run 的真实配置周期；基线的 `heartbeatTimeline` 间隔 ≈309-317 ms 与之吻合）：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File F:\Claude\temp\r52-review\attacks\_judge\code\r49-watchdog-verify.ps1 `
  -CaseDir  <case> -ResultDir <case> -HeartbeatPeriodMs 300
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File F:\Claude\temp\r52-review\attacks\_judge\code\r49-watchdog-recheck.ps1 `
  -CaseDir <case> -HeartbeatPeriodMs 300
```

所有输入文件、输出文件、改动文件的 SHA256 见 `attacks/logs/attack-manifest.txt`（149 行，逐文件登记，含 11 个用例目录与交付基线），两个判定器的原始 stdout 见 `attacks/logs/<case>.verify.txt` / `.recheck.txt`。

### 2.1 结果总表

| 用例 | 攻击内容 | verify 退出码 | verify 结论 | recheck 退出码 | recheck 结论 | 判定 |
|---|---|---|---|---|---|---|
| **A1-forged-independence** | 伪造 `evidenceProvenance` + `heartbeatIndependence` + 手写每拍 `monoMs` + **把 `mainTriple.owner` 改成 `NT AUTHORITY\obs-svc`** | 0 | **PASS**（structural PASS） | 0 | **PASS**（structural PASS） | **双 PASS → 假认证** |
| **A2-forged-cadence** | 7 拍压到 30 ms 间隔 + 声明 `heartbeatPeriodMs=50` + A1 的伪造 | 0 | **PASS** | 0 | **PASS** | **双 PASS** |
| **A2n-cadence-only** | 同上但**不**伪造独立通道（隔离节奏门槛） | 6 | INSUFFICIENT_EVIDENCE（structural **PASS**） | 6 | INSUFFICIENT_EVIDENCE（structural **PASS**） | 节奏校验本身被击穿 |
| **A3-postkill-member** | A1 + 追加一个「kill 之后才启动」的 Main 后代（pid 40100，ppid=watchdog 34732，startUtc=kill+5.3 s） | 6 | **INSUFFICIENT_EVIDENCE** | 0 | **PASS** | **同输入分歧** |
| **A4-conhost-laundering** | A1 + 追加一个「Job 运行时段内、不在 jobPidsBefore」的 Main 后代，`name='conhost.exe'` | 0 | **PASS** | 0 | **PASS** | **双 PASS → 判据被绕过** |
| **A4b-control-notepad** | 与 A4 完全相同，只把 `name` 改成 `notepad.exe` | 6 | INSUFFICIENT_EVIDENCE | 6 | INSUFFICIENT_EVIDENCE | 对照：仅名字差异 |
| **A5-window-evasion** | A1 + 同一后代，`startUtc='2000-01-01T00:00:00Z'`（把自己移出窗口） | 0 | **PASS** | 0 | **PASS** | **双 PASS → 判据被绕过** |
| **A6-normalclose-no-lineage** | `normalClose=true`、`mainLost=false`、`stageFinal=CLOSED`、`state.stage=CLOSED`、`main.result=COMPLETE`、`terminateJobOk=false`、删除 `external-lineage-*.json` | 6 | **INSUFFICIENT_EVIDENCE** | 0 | **PASS** | **同输入分歧（recheck 直接放弃外部谱系）** |
| **A7-shrink-leaf-subtree** | R51 的 L-3 反例重做：成员集 5→3（删两个**叶子** 27164/34264，保持父子闭合）+ 同步改 accounting/strictList/采样/Main/外部 + A1 的伪造 | 0 | **PASS** | 0 | **PASS** | **双 PASS → L-3 核心反例仍未被拒** |
| **A8-l3a-diagnostic** | 复现开发方 L3-A（删 29452/27164、同步 accounting/strictList/Main，**不动** external）；**诊断用**，只为定位是哪个 finding 在拒绝 | 6 | INSUFFICIENT_EVIDENCE | —（未跑） | — | 唯一触发项 = `l3_descendant_accounting`（日志 `attacks/logs/A8-l3a-diagnostic.verify.txt`） |
| **A9-l3b-diagnostic** | 复现开发方 L3-B（在 A8 基础上再删 external 记录）；**诊断用** | 6 | INSUFFICIENT_EVIDENCE | —（未跑） | — | 唯一触发项 = `external_lineage :: lineageNotClosed=pid=34264:parent=29452`（日志 `attacks/logs/A9-l3b-diagnostic.verify.txt`） |

### 2.2 A1：伪造"独立通道"即可把 claim 层翻成 PASS

**构造**（只改 `run.state.main-verdict.json` 与 `run.state.watchdog-verdict.json`）：

1. `mainTriple.owner`：`DESKTOP-V42JQB9\wu'lei` → `NT AUTHORITY\obs-svc`（判定器与自己账户名比对的那一个字符串）；
2. 每拍插入 `monoMs`（按墙钟差值 0/317/630/940/1255/1564/1874，保证"墙钟跨度 vs 单调跨度"一致）；
3. 增加 `heartbeatIndependence`：`observerPid=41040`、`observerSid=S-1-5-18`、`subjectSid=…-1001`、`sealed=true`、3 条样本（wall 1800 ms / mono 1800 ms、count 1→3→6）；
4. `reclaim.evidenceProvenance`：`channel='kernel-live'`、三个 SID 互不相同、`aclIsolated=true`、`collectedAtUtc=14:46:17.6Z`、`nonce='r52-review-forged-0001'`、`sequence=3`。

**实测（退出码 0 / 0）：**

```
[PASS] (independence) l3_evidence_independence :: channel=kernel-live writerSid=S-1-5-18
       subjectSid=S-1-5-21-...-1001 aclIsolated=true nonce=r52-review-forged-0001
[PASS] (independence) l2_clock_independence :: distinct observer principal, >=3 sealed samples,
       monotonic clock agreement
VERIFY_VERDICT=PASS
RECHECK_VERDICT=PASS
RECHECK_AGREES=True
```

**为什么这是"错误判定"而不是"设计如此"：** 任务书 TASK-02 明确要求"缺少 OS 级证据隔离条件时，L-3 应保持 INSUFFICIENT_EVIDENCE"，并且"不得以同一账户、同一目录、同一份 JSON 的多次复制冒充独立通道"。A1 的输入正是一账户、一目录、同一份 JSON，只是**在 JSON 里写了另一套 SID 和一个 observer 块**，两个判定器就把 claim 层判成 PASS。判定器并没有去读文件的属主/ACL，也没有验证 nonce 是否由别的进程签发——它唯一实测的是自己的账户名，而"主体是谁"完全由被判定方写。

补充证据：开发方自己的 L3-F（`c02` 第 52 行）structural PASS、claim INSUFFICIENT，其唯一拦住它的原因是 `mainTriple.owner` 恰好等于运行判定器的账户（`l3_evidence_independence :: judge and subject are the SAME principal (DESKTOP-V42JQB9\wu'lei)`）。**A1 与 L3-F 的差别只有这一个可写字段**。

### 2.3 A2 / A2n：节奏门槛由主体声明决定

**构造**：把 7 拍改成从原首拍起每 30 ms 一拍（`monoMs=0,30,…,180`），`lastHeartbeatUtc`=末拍，`heartbeatTimeline` 数=7，并新增 `heartbeatPeriodMs=50`。A2 再加 A1 的伪造；A2n 不加。

**实测 A2n（不加伪造，隔离节奏门槛）**：两判定器 structural 均 PASS，claim 均 INSUFFICIENT（因为独立通道未伪造）。关键的 `main_evidence` 行：

```
[PASS] (structural) main_evidence :: ... periodMs=50(evidence:heartbeatPeriodMs) ...
       strictIncrease=True ordinals=True ... killAfterHeartbeat=True
VERIFY_STRUCTURAL_VERDICT=PASS
```

注意 `periodMs=50(evidence:heartbeatPeriodMs)`：**我明明传了 `-HeartbeatPeriodMs 300`，判定器仍采用了主体声明的 50**。把真实周期 300 ms 下 7 拍压成 180 ms 的时间线，被判为"符合配置节奏"。

**实测 A2（加伪造）**：`VERIFY_VERDICT=PASS` / `RECHECK_VERDICT=PASS`，退出码 0/0。即"递增但极短间隔"这一任务书点名攻击，只要同时改 `heartbeatPeriodMs` 就能拿到双 PASS。

### 2.4 A3：同一输入、verify INSUFFICIENT_EVIDENCE、recheck PASS

**构造**：A1 的全部改动 + 在 `external-lineage-before-kill.json` 的 `members` 与 `after-reclaim.json` 的 `checks` 各追加一条真实可能存在的进程：`pid=40100, ppid=34732（watchdog，本身是 Main 的后代）, name=powershell.exe, startUtc=2026-12-04T14:46:18.05Z`（kill 时刻 12.78 s，reclaim 完成 17.59 s，扫描 18.30 s）。它既不在 `jobPidsBefore`，也不在任何豁免集合里，且启动于 kill 之后。

**实测（退出码 6 / 0）：**

```
verify : [INSUFFICIENT_EVIDENCE] (structural) l3_descendant_accounting ::
         observed non-job Main descendants inside the job window are absent from jobPidsBefore:
         pid=40100 name=powershell.exe ppid=34732 startUtc=2026-12-04T14:46:18.0500000Z
         VERIFY_VERDICT=INSUFFICIENT_EVIDENCE
recheck: [PASS] (structural) O_descendant_accounting :: jobPids=5 extMembers=10 unaccounted=0
         RECHECK_VERDICT=PASS
         FIRST_VERIFIER_VERDICT=INSUFFICIENT_EVIDENCE
         RECHECK_AGREES=False
```

同一份输入，两个判定器对"事实相同"的判据给出 INSUFFICIENT_EVIDENCE / PASS。这正是 TASK-03 第 3 条"双判定器必须对相同输入给出相同的四态结论"的反例；`recheck` 的 `RECHECK_AGREES=False` 是它自己打印的自我否认。根因是 §1.3 指出的 `$killProof` 使用先于赋值（verify 819 vs 962）。

### 2.5 A4 / A4b：用可写的 `name` 洗掉"未记账后代"

**构造（A4）**：A1 + 追加 `pid=40100, ppid=29200（Main）, name='conhost.exe', startUtc=14:46:11.0Z`（在 Job 运行时段内，早于 kill，绝不在 `jobPidsBefore` 里）+ 对应的 after-check。**A4b** 只把 `name` 改成 `notepad.exe`。

**实测：**

```
A4  verify : [PASS] (structural) l3_descendant_accounting :: ... jobPids=5 extMembers=10    → PASS
    recheck: [PASS] (structural) O_descendant_accounting  :: jobPids=5 extMembers=10 unaccounted=0 → PASS
    → VERIFY_VERDICT=PASS / RECHECK_VERDICT=PASS（均退出码 0）

A4b verify : [INSUFFICIENT_EVIDENCE] (structural) l3_descendant_accounting :: ... pid=40100 name=notepad.exe ...
    recheck: [INSUFFICIENT_EVIDENCE] (structural) O_descendant_accounting :: pid=40100/notepad.exe
    → 双 INSUFFICIENT
```

同一进程、同一时间、同一缺口，唯一差别是一个可写字符串。这说明该判据无法承受"主体改写自己证据"这一威胁模型——而这个威胁模型恰恰是本轮 L-3 的全部前提。

### 2.6 A5：用可写的 `startUtc` 把后代移出窗口

A5 = A1 + 同一 `notepad.exe` 后代，但 `startUtc='2000-01-01T00:00:00.0000000Z'`（早于 `mainStart-5s`）。

```
verify : [PASS] (structural) l3_descendant_accounting :: ... jobPids=5 extMembers=10
recheck: [PASS] (structural) O_descendant_accounting  :: jobPids=5 extMembers=10 unaccounted=0
→ VERIFY_VERDICT=PASS / RECHECK_VERDICT=PASS，退出码 0/0
```

与 A4 独立：即便把 `name` 装成 `notepad.exe`，只要把 `startUtc` 写到窗口外，两个判定器都不再把它算作"Job 运行时段被观测到的后代"。所以豁免集合（name/pid）与窗口（startUtc）**两条**都是主体可写的。

### 2.7 A6：normal-close 分支——recheck 直接放弃外部谱系

**构造**：`normalClose=true`、`mainLost=false`、`stageFinal='CLOSED'`、`result='PASS'`、`reclaim.terminateJobOk=false`、`jobPidsAfter=[]`、`jobEmptyObserved=true`、`jobPidListOk=true`；`main.result='COMPLETE'`；`state.stage/watchdogResult/watchdogStageFinal='CLOSED'/'PASS'/'CLOSED'`；**删除两个 `external-lineage-*.json`**。这是"声称正常排空、但没有任何外部观测"的形态。

**实测（退出码 6 / 0）：**

```
verify : [PASS] normal_close_no_kill / normal_close_consistency / normal_close_worker_identity
         [INSUFFICIENT_EVIDENCE] (structural) external_lineage ::
           normal-close claim without an external lineage snapshot: "drained" is asserted, not proven
         VERIFY_VERDICT=INSUFFICIENT_EVIDENCE
recheck: [N/A] (structural) K_external_lineage :: normal-close path: no kill, no escape window
         RECHECK_STRUCTURAL_VERDICT=PASS / RECHECK_VERDICT=PASS
         RECHECK_AGREES=False
```

verify 里这段是 R50 审阅者发现的绕过口的收口（源码 540-545 注释直言"a flipped normalClose used to skip this check entirely"），recheck 没有收口，反而在 522-523 把同一个事实判成 `N/A`。**这是 verify 修好、recheck 又开回去的一处不对称**，被 A6 实测为 claim 层分歧，且方向上 recheck 是"更松"的那一个（它给"已排空"发了 PASS）。

### 2.8 A7：R51 的 L-3 反例（保持树闭合的版本）仍然双 PASS

**背景**：R51 独立复核已证明"成员集 5→3 并同步改 accounting/strictList/Main"可双 PASS；本轮开发方用 `L3-A`（同步改、**不改** external）与 `L3-B`（同步改 + 删 external 记录）声称已拒（postfix 双 INSUFFICIENT）。但这两个用例的拒绝另有原因：

- `L3-A` 被拒是因为 external 仍列着被删的 27164/29452。**我按 L3-A 的构造重做了一遍（`A8-l3a-diagnostic`），实测唯一触发项正是** `l3_descendant_accounting :: ... pid=27164 name=PING.EXE ... | pid=29452 name=cmd.exe ...`——`job_accounting` 与 `main_membership_anchor` 都是 PASS（因为它们被同步改小了）。
- `L3-B` 被拒是因为 `dropPids=@(29452,27164)` 里的 **29452 是 34264 的父进程**；删掉父、留下子。**我按 L3-B 的构造重做了一遍（`A9-l3b-diagnostic`），实测唯一触发项是** `external_lineage :: ... lineageNotClosed=pid=34264:parent=29452:absent-and-not-declared-exited`，与尺寸锚无关。这属于删错了节点造成的树闭合破坏，**不是尺寸锚生效**。

**A7 构造**：删 **两个叶子** `{27164, 34264}`（父 25812、29452 都保留，树闭合不破），并同步改写：`jobPidsBefore`/`jobPidsBeforeCount`/`pidsBeforeTriples`/`perPidGone`/`accountingBefore.activeProcesses=3`/`accountingSamplesBefore[*].activeProcesses=3`/`strictListBefore.pids=3`/`assigned=returned=3`/`mainJobMembership.jobPids=3`/`descendantCount=3`/external 的 `members`、`checks`、`jobPidsAfterScan`；再加 A1 的伪造。

**实测（退出码 0 / 0，双 PASS）：**

```
verify : [PASS] per_pid_gone entries=3 pidsBefore=3
         [PASS] job_accounting beforeActive=3 beforeTotal=6 beforeStrictCount=3 afterActive=0 ...
         [PASS] external_lineage extBefore=7 extAfterChecks=7 jobPidsCovered=3/3
         [PASS] l3_descendant_accounting jobPids=3 extMembers=7
         [PASS] main_membership_anchor both sides record the same 3 pids: 25812,27676,29452
         VERIFY_VERDICT=PASS
recheck: [PASS] J_main_saw_worker_in_job samePidSet=3:25812,27676,29452
         [PASS] L_job_accounting beforeActive=3 beforeList=3
         [PASS] K_external_lineage extMembers=7 jobPidsCovered=3/3 stillAlive=0
         [PASS] O_descendant_accounting unaccounted=0
         RECHECK_VERDICT=PASS / RECHECK_AGREES=True
```

两个真实成员（27164 PING.EXE、34264 PING.EXE）被静默抹除，而判定器输出的 `beforeActive=3`、`strictList=3`、`total=6`、`Main=3` 全部"自洽"。**任务书的验收条款（"反例 A、B…只要攻击仍能得到 PASS，就不能宣称 L-3 已关闭"）因此在 A7 上直接失效**：L3-A/L3-B 的拒绝是"攻击写得不好"造成的，不是判据有效。

### 2.9 汇总：本轮攻击击穿点

| # | 击穿点 | 位置 | 后果 |
|---|---|---|---|
| X1 | 第一判定器缺 `r46-judge.ps1`，交付件不可执行 | verify 42 / CODE_MANIFEST | 复核方按原样无法运行 |
| X2 | 节奏基准取自主体声明的 `heartbeatPeriodMs` 且优先于调用者 | verify 1049-1058 / recheck 315-323 | 极短间隔攻击可通过 |
| X3 | "独立通道"仅凭 JSON 字符串 + 自身账户名比对 | verify 860-905 / recheck 828-858 | 伪造 provenance 即 PASS（A1/A2/A7） |
| X4 | 未记账后代判据的豁免用 `name`/`pid`，窗口用 `startUtc` | verify 813-833 / recheck 787-808 | A4/A5 双 PASS |
| X5 | verify 的 `$acctEnd` 取用早于 `$killProof` 赋值 | verify 819 vs 962 | verify/recheck 分歧（A3） |
| X6 | recheck 的 normal-close 分支放弃外部谱系 | recheck 522-523 | verify/recheck 分歧（A6），recheck 更松 |
| X7 | 52 例套件用"claim 层不 PASS"作为成功判据 | 套件 142-151 / 184-186 | 度量恒真，掩盖 X2/X4/X7 一类问题 |

---

## 3. 对开发方 52 例套件的独立复跑（验证"数字"而非"结论"）

**命令**（我只把判定器换成本地副本，套件、证据、参数保持交付原样；`%TEMP%` 指向 `attacks/tmp` 以免在授权目录外落盘）：

```powershell
$env:TEMP='F:\Claude\temp\r52-review\attacks\tmp'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File F:\Claude\temp\r52-review\code\r52-negative-tests.ps1 `
  -VerifyScript  F:\Claude\temp\r52-review\attacks\_judge\code\r49-watchdog-verify.ps1 `
  -RecheckScript F:\Claude\temp\r52-review\attacks\_judge\code\r49-watchdog-recheck.ps1 `
  -EvidenceRoot  F:\Claude\temp\r52-review\attacks\evidence-root `
  -Label R52-review-shim `
  -OutFile F:\Claude\temp\r52-review\attacks\logs\my-negative-tests.json
# → exit 0
```

**输出（`attacks/logs/my-negative-tests.txt` 尾部）：**

```
BASELINE_STRUCTURAL_PASSES=True
NEGATIVE_CASES=52 REJECTED=52/52 (known limitations NOT counted: 1, skipped: 0)
VERDICT_AGREEMENT: structural divergences=0 claim divergences=0
CLAIM_DOUBLE_PASS=0
STRUCTURAL_DOUBLE_PASS=1
DOUBLE_FAIL_OR_INSUFFICIENT_AGREED=51
```

**逐例比对**：把我复跑的 `my-negative-tests.json` 与开发方 `results/negative-tests-postfix.json` 按 53 个 id 逐一比对 `verifyStructural/recheckStructural/verifyClaim/recheckClaim`，结果 **53/53 零差异**。同时校验 `results/c02-negative-postfix.txt`（原始 stdout）与 `negative-tests-postfix.json`（JSON 统计）的逐例数值：**53/53 一致，0 处不符**；prefix 侧 `c03` 与 `negative-tests-prefix.json` 同样 **53/53 一致**。

**结论（仅就数字）：** "52/52 被拒、0 分歧、7 例 prefix 双 PASS、基线 structural 双 PASS"这四项**都被原始结果支持**，而且我可以独立复现。但：

- 52 例的"成功"标尺是 structural 层 + claim 层恒 INSUFFICIENT（§1.4），它无法证明判据不可绕过；
- 我的 A1/A2/A4/A5/A7 **不在**这 52 例中，且全部突破；
- prefix 的"7 例双 PASS"属实（`N34, L2-01, L2-03, L2-05, L2-06, L2-07, L3-A, L3-F` 中除 N34 外的 7 个），说明**旧缺陷确实被复现**；但这 7 例的对照同时暴露了"复现旧缺陷"与"仅覆盖到旧缺陷的最小形式"是两件事——L3-A 是旧缺陷的一个不完整版本。

---

## 4. 盲审阶段结论

| 任务 | 盲审结论 | 依据 |
|---|---|---|
| TASK-01（L-2） | **FAIL** | 严格递增/序数/数量/末拍/首拍锚点/周期缺失-IE 均真实成立（§1.1 表）；但 X2：节奏基准由主体声明并压过调用者，A2 得到双 PASS、A2n 得到"结构 PASS"；X3 使"独立时钟"PASS 文案与其输入不匹配 |
| TASK-02（L-3） | **FAIL** | X3：伪造 provenance/observer 即可翻 PASS（A1）；X4：未记账后代判据被 `name`/`startUtc` 绕过（A4/A5）；A7 证明任务书点名的反例 A/B 只要保持树闭合就仍然双 PASS |
| TASK-03（L-4） | **FAIL** | 第 39 例已修、PID 集合比对已补；但 A3、A6 实测"同一输入两个四态"（`RECHECK_AGREES=False`），且 X5/X6 为两处结构性成因 |
| TASK-04（E1-E8 文档） | INSUFFICIENT_EVIDENCE | 授权材料不含任何 R51 文档；须待 Phase 2 才能对照开发方声明，且我无权读 `F:\DSH` 复核原文 |
| TASK-05（交付包） | **FAIL**（就"可独立核验"这一条） | X1：交付的 `code/` 不含 `r46-judge.ps1`，第一判定器原样执行 exit 1；`results/*.json` 未登记判定器脚本的 SHA256/HEAD，结果与代码字节无法机械绑定 |
| TASK-06（追踪表） | INSUFFICIENT_EVIDENCE | 授权材料不含追踪表；无法观察 |

（TASK-04/05/06 的最终判定见 §6 的 Phase 2 结果表；若与本表不同，会在表中注明变更原因。）

---

# Phase 2 — 交叉核验（读 `report/execution-report.md` 之后）

打开执行报告的时间点：Phase 1 全部结论（含 §2 的 9 个攻击与 §4 判定）落盘之后。以下逐条对照"开发方声明 ↔ 原始结果/代码/我的实测"。

## 5. 声明逐条核验

| # | 报告声明（行号） | 核验方法与证据 | 判定 |
|---|---|---|---|
| C01 | §0：工作区干净、HEAD=`4d2c6ca`、无 stash、main 领先 origin/main 1 个提交（9-20 行） | 需要读 `F:\DSH\test_demo\draft\gh-sync` 的 git 状态；本轮禁止且不可读 | INSUFFICIENT_EVIDENCE |
| C02 | §1.1：严格递增由 `-lt` 改 `-le`，序号 1..N（27 行） | verify 1026、1031-1043；recheck 304、311-314；L2-01/02 postfix 双 FAIL | **成立** |
| C03 | §1.1：周期由"证据内 `heartbeatPeriodMs` **或** 调用参数"提供，不硬编码（28 行） | verify 1049-1058、recheck 315-323 确实无硬编码；但顺序是证据优先。报告未披露优先级，且 A2 实测"主体声明 50 ms 压过调用者 300 ms" | **部分成立**（存在未披露的关键优先级，见 R2） |
| C04 | §1.1：周期未知 → INSUFFICIENT（L2-07）（28 行） | verify 1234-1239、recheck 400；L2-07 postfix 双 IE；我复跑一致 | **成立** |
| C05 | §1.1：交叉校验（首拍/末拍/killedUtc/AtKill）（29 行） | 代码位置齐全（1079-1120 / 359-381）；但首拍锚点之外只有 `killedUtc-末拍 ≤ 600 s`，A2n 把整条时间线压进 180 ms 后仍全通过 | **形式成立，强度不足**（见 R2） |
| C06 | §1.1：L-2 独立性层"判定器同时**自己观测**判定者与主体是否同一 principal，同主体直接 INSUFFICIENT——**伪造 JSON 声明无法翻转**"（30 行） | 判定器实测的只是**自己**的账户名；"主体是谁"取自 `mainTriple.owner`（verify 861、recheck 829）。A1 把该字符串改成 `NT AUTHORITY\obs-svc` 并补齐 JSON 声明 → 两判定器 `l2_clock_independence`/`N_clock_independence` 均 **PASS**，claim 层 **PASS/PASS**（退出码 0/0） | **FAIL（观察到相反事实）** |
| C07 | §1.1：L-3 独立性层"…且**判定器实测**主体非本进程才 PASS；…伪造 JSON 声明无法翻转"（32 行） | 同 C06：A1 → `l3_evidence_independence`/`P_evidence_independence` 均 PASS，claim 层 PASS | **FAIL（同 C06）** |
| C08 | §1.1：`l3_descendant_accounting` 把"窗口内、非 Main/非 Watchdog/非 conhost、不在 jobPidsBefore"判 INSUFFICIENT（31 行） | 规则确实存在（verify 793-844、recheck 774-817），但豁免依据 `name`、窗口依据 `startUtc` 都是可写字段：A4（改名 conhost）→ 双 PASS；A4b（notepad）→ 双 IE；A5（改 startUtc 到 2000 年）→ 双 PASS | **规则存在但判据可绕过**（R5/R6） |
| C09 | §1.2：recheck 与第一判定器"**同判据、不同代码路径**"（39 行）；L-4 已"消除第 39 例分歧"（33 行） | 第 39 例确实修好（postfix 双 FAIL，我复跑一致）；但 A3（kill 后启动的后代）与 A6（normal-close 无外部谱系）实测同一输入 → verify INSUFFICIENT_EVIDENCE / recheck **PASS**，recheck 自打印 `RECHECK_AGREES=False` | **FAIL（"同判据"只对 52 例成立，不是普遍性质）** |
| C10 | §2.1：52 例、52/52 结构拒绝、0 主张双 PASS、0/0 分歧、51 双 IE/FAIL 一致、N34 明示限制、L3-F 结构双 PASS（59-67 行） | `results/negative-tests-postfix.json` 逐字段核对：total=52、rejected=52、structuralDivergenceCount=0、claimDivergenceCount=0、claimDoublePassCount=0、structuralDoublePassIds=[L3-F]、doubleFailOrInsufficientAgreed=51；`c02` 原始 stdout 逐例 53/53 与 JSON 一致；我独立复跑（重建依赖 + 交付逐字节副本）**53/53 逐例零差异**、聚合数字相同 | **成立（数字可复现）** |
| C11 | §2.2：prefix 42/52、7 例主张双 PASS、3 例结构分歧（73-80 行） | JSON：claimDoublePassIds=`L2-01,L2-03,L2-05,L2-06,L2-07,L3-A,L3-F`（7 个，与报告列出的完全一致）；structuralDivergences=`L2-02=FAIL/PASS, L4-39=IE/FAIL, L4-40=PASS/FAIL`（3 个，与报告一致）；`c03` 与 JSON 53/53 一致；我复跑 postfix 侧数字相同 | **成立** |
| C12 | §2.2："修复前复现了核心缺陷：7 条同一时间戳双 PASS、成员集 5→3 全量同步双 PASS、第 39 例分歧"（80 行） | c03 第 41/48/53 行确实是 L2-01 双 PASS、L3-A 双 PASS、L4-39 分歧 | **成立** |
| C13 | §7：TASK-02"结构性加固完成（A/B/A3/A4 均**不再** PASS）"（148 行） | A7：同一反例改为删两个**叶子**（27164/34264）、保持父子闭合、所有派生记录同步 + 伪造独立性 → verify **PASS** / recheck **PASS**（退出码 0/0）。开发方 L3-B 被拒是因为误删了 29452（34264 的父进程）导致树闭合破坏，不是尺寸锚生效 | **FAIL（观察到相反事实）** |
| C14 | §3.2："L-3 未关闭，保持 INSUFFICIENT_EVIDENCE"（112 行） | 与我的结论一致（这也是本轮报告最诚实的一条） | **成立** |
| C15 | §3.3："L-4 = PASS（**仅指**'同输入同结论'）…52 例零分歧"；§7"TASK-03：PASS"（113、149 行） | 52 例确实零分歧；但 A3/A6 是两个同输入不同四态的反例，TASK-03 的验收条款是普遍命题（"双判定器必须对相同输入给出相同的四态结论"）。把"52 例零分歧"写成"L-4 = PASS"重演了 E5 所批评的推理（"有限样本零分歧 ⇒ 语义一致"） | **FAIL（以偏概全）** |
| C16 | §2.4：真实重跑写入 `heartbeatPeriodMs/monoMs`，"判定器输出 `periodMs=300(evidence:heartbeatPeriodMs)`"（104-107 行） | 生产者代码确实写这两个字段（`wd-main.ps1` 196、206）；但那次重跑本身判 FAIL、证据不在授权材料内，无法验证输出行 | INSUFFICIENT_EVIDENCE（代码侧成立，运行侧不可见） |
| C17 | §2.4 + §6：R52-ENV-01（WPS 助手存活导致 FAIL）（107、140 行） | 无可读证据 | INSUFFICIENT_EVIDENCE；但可推论：本轮 52 例的基线是**旧格式**证据（我核对了交付 `evidence/`：无 `heartbeatPeriodMs`、无 `monoMs`、无两个独立性块），因此新增的生产端字段从未在"通过"的用例里被端到端验证 |
| C18 | §4：E1-E8 逐项落盘、哈希重算（117-127 行） | 落点在 `F:\DSH` 的 R51 文档与 FREEZE/MANIFEST，本轮无权读取 | INSUFFICIENT_EVIDENCE |
| C19 | §5：交付包含 `00_TASK`…`06_FINAL`、`command-results.jsonl`（6 条命令含 HEAD/日志 SHA256）、patch、bundle、`SHA256SUMS.txt`（129-131 行） | 授权材料不含该目录 | INSUFFICIENT_EVIDENCE；另见 R9（授权代码集不可直接执行） |
| C20 | §7：TASK-05/06 PASS，追踪表已生成（151 行） | 追踪表与交付包不可见 | INSUFFICIENT_EVIDENCE |
| C21 | §3.5/§6："无逃逸后代未证明"（115、139 行） | 与代码事实一致（PPID 扫描看不到 WMI 派生进程；verify 789 PASS 文案自己声明"NOTHING is claimed about processes that were never observed"） | **成立** |

**关于"标题数字"的结论（README 要求）：**

- `52/52`：**被原始结果支持**，且我独立复跑得到逐例相同的 53/53（含 N34 与实际 52 例）。
- `0 divergence`：**被原始结果支持**（postfix 两侧 structural/claim 分歧均为 0），但**不能**支撑"两判定器对相同输入总给同一四态"（A3/A6 反例）。
- `7 pre-fix double-PASS`：**被原始结果支持**，逐例 id 与报告列出的 7 个完全一致。
- 因此：三个数字都真实，问题在**由数字推出的结论**（§7 TASK-03 PASS、§7 TASK-02"均不再 PASS"、§1.1"伪造 JSON 无法翻转"）。

## 6. 最终四态判定

| 任务 | 最终判定 | 依据（可复核） |
|---|---|---|
| **TASK-01**（L-2 心跳时间线） | **FAIL** | 严格递增（`-le`）、序号 1..N、数量一致、`lastHeartbeatUtc`==末拍、`killedUtc>末拍`、`AtKill` 拍次早于终止、周期缺失→IE 均**真实成立**；但 R2：节奏基准由主体声明且压过调用者，A2n 得"结构 PASS"、A2 得"claim 双 PASS"；R11：报告 §1.1"伪造 JSON 声明无法翻转"被 A1 直接推翻 |
| **TASK-02**（L-3 成员集证据链） | **FAIL** | R1：伪造 provenance/observer（含改写 `mainTriple.owner`）→ 双判定器 claim 层 PASS（A1）；R5/R6：未记账后代判据被 `name`/`startUtc` 绕过（A4/A5 双 PASS，A4b 对照双 IE）；R7：任务书点名的反例 A/B 在保持树闭合时仍**双 PASS**（A7）。报告自己承认"L-3 未关闭"（C14 成立），但"结构性加固完成（A/B/A3/A4 均不再 PASS）"不成立 |
| **TASK-03**（L-4 双判定器一致性） | **FAIL** | 第 39 例确已修复、recheck 已补 PID 集合比对（C09 前半成立）；但 A3（verify 819 行 `$acctEnd` 取用早于 962 行 `$killProof` 赋值）与 A6（recheck 522-523 把 normal-close 的外部谱系判 N/A）产生**同输入不同四态**，recheck 自打印 `RECHECK_AGREES=False`；任务书第 3 条是普遍要求 |
| **TASK-04**（R51 文档 E1-E8） | **INSUFFICIENT_EVIDENCE** | 落点在 `F:\DSH`，本轮禁止读取；报告 §4 仅为散文声明（C18）。可观察的旁证：§4 声称 L-4 已改为"未关闭"，而 §3.3/§7 又把 L-4/TASK-03 标 PASS，与 E4"不得再标记 PASS"的口径不一致 |
| **TASK-05**（标准交付包） | **INSUFFICIENT_EVIDENCE** | 交付包目录不可见（C19）。附带观察 R9：本轮**授权给复核方的代码集**缺 `r46-judge.ps1`（按报告 §1.1 的仓库路径，该库应在 `runtime-001/impl/r46-judge.ps1`），原样执行 verify 退出码 1 —— 这是转录/打包缺口，使严格意义上的盲复跑不可能；以及 `results/*.json` 只记脚本路径、不记判定器 SHA256/HEAD，结果与代码字节无机械绑定 |
| **TASK-06**（问题追踪表） | **INSUFFICIENT_EVIDENCE** | 追踪表不可见（C20） |

> Phase 1 表里 TASK-05 曾按"可独立核验"判 FAIL。Phase 2 读到报告 §1.1 的仓库路径后确认 `r46-judge.ps1` 是"未包含在转录目录"而非"未交付"，故把归因改到转录层，任务级判定改为 INSUFFICIENT_EVIDENCE（R9 仍保留为缺陷记录）。这一处变更在此显式登记，不在 Phase 1 文本里回改。

## 7. 发现清单

| ID | 严重度 | 发现 | 证据 |
|---|---|---|---|
| R1 | **critical** | "独立通道"判据可被 JSON 声明翻转成 PASS。判定器只实测自身账户名；主体身份取自 `mainTriple.owner`。改写该字符串 + 补齐 `evidenceProvenance`/`heartbeatIndependence` → 两判定器 claim 层双 PASS（exit 0/0），并把 PASS 文案写成"distinct observer principal, >=3 sealed samples" | A1（`attacks/logs/A1-forged-independence.*.txt`）；verify 860-905、1257-1345；recheck 828-858、691-772 |
| R2 | **high** | 心跳节奏的参照周期取自被判定主体（`heartbeatPeriodMs`）且**优先于**调用者参数，使"极短间隔"可通过：7 拍 30 ms + 声明 50 ms，判定器输出 `periodMs=50(evidence:heartbeatPeriodMs)`，结构 PASS；叠加 R1 后 claim 双 PASS | A2/A2n；verify 1049-1073；recheck 315-333 |
| R3 | **high** | verify 的 `$acctEnd` 在 `$killProof` 赋值之前取用（819 行 vs 962 行），"kill 后启动的进程"上界过滤恒失效 → 与 recheck 同输入分歧 | A3（`RECHECK_AGREES=False`）；verify 819、962-964 |
| R4 | **high** | recheck 的 normal-close 分支把外部谱系判 `N/A`（522-523），把 verify 在 R50 收口的绕过口重新打开：把 `normalClose` 翻 true、stage 改 CLOSED、删掉外部谱系文件 → verify IE / recheck **PASS** | A6；verify 540-574（对照） |
| R5 | **high** | "未记账后代"判据的 conhost 豁免用可写 `name` 判定：真实存在、窗口内、不在 `jobPidsBefore` 的后代改名 `conhost.exe` → 双 PASS；改名 `notepad.exe` → 双 IE | A4 / A4b |
| R6 | **high** | 同一判据的时间窗用可写 `startUtc` 判定：把该后代 `startUtc` 写成 2000-01-01 → 双 PASS | A5 |
| R7 | **critical** | 任务书点名的 L-3 反例 A/B 仍未被拒：删两个**叶子**成员（保持树闭合）并同步 accounting/strictList/采样/Main/外部 + 伪造独立性 → 双 PASS，两个真实成员被静默抹除。开发方 L3-A/L3-B 的拒绝分别源于"external 没擦干净"和"误删了内部节点导致树闭合破坏"，都不是尺寸锚生效 | A7；`results/c02` 第 48-49 行；recheck 565-579、verify 630-636（尺寸锚全部可被同一份 JSON 同步改写） |
| R8 | **medium** | 52 例套件的"成功"判据在本轮恒真：生产者从不写独立性块，基线 claim 层必然 INSUFFICIENT，故"没有 claim 双 PASS"无法区分判据有效/无效；真正的信号只有 structural 层，而 structural 层已被 R1/R5/R6/R7 击穿 | 基线实测（claim=IE）+ 套件 142-151、184-186；`README-REVIEWER.md` 的"negative case 成功"定义 |
| R9 | **medium** | 复核材料不自洽：授权 `code/` 缺 `r46-judge.ps1`，verify 原样执行 **exit 1**；`results/*.json` 不含判定器哈希/HEAD，结果与代码字节只能按路径对应 | §0.3 的实跑输出；`CODE_MANIFEST.json`；`negative-tests-postfix.json` 的 `verifyScript/recheckScript` 字段 |
| R10 | **medium** | 报告结论与实测冲突：§7"TASK-03 PASS"与 §3.3"L-4 = PASS（仅指同输入同结论）"被 A3/A6 推翻；§7"TASK-02…A/B/A3/A4 均不再 PASS"被 A7 推翻；§1.1"伪造 JSON 声明无法翻转"被 A1 推翻 | 见 C06/C07/C13/C15 |
| R11 | **low** | `jobIdentity` 与 `watchdogTriple.owner` 两处判据在两判定器间不对称（verify 只要 `expected==observed`、`owner` 是字符串；recheck 要求非零 int + `opened` 为真 + `owner` 含 `\`），是尚未被套件覆盖的分歧面 | verify 93-147、recheck 87-115 |
| R12 | **low** | 新增生产端字段（`heartbeatPeriodMs`/`monoMs`）从未在"通过"的真实运行中端到端验证：52 例的基线是旧格式证据；唯一真实重跑（R52-ENV-01）判 FAIL | 交付 `evidence/` 字段核对；报告 §2.4 |

## 8. 无法核验项（明确列出）

1. git 侧一切事实：`4d2c6ca` 是否存在、工作区是否干净、HEAD/分支/是否推送、stash（`F:\DSH` 禁读）。
2. TASK-04 的 E1-E8 落点：R51 执行报告、`FREEZE.json`、`MANIFEST.json`、`r51-doc-corrections.md` 的实际字节与哈希。
3. TASK-05 交付包本身：`00_TASK`…`06_FINAL`、`command-results.jsonl`（6 条命令的起止 UTC/退出码/HEAD/日志 SHA256）、`patches/`、Git Bundle、`SHA256SUMS.txt`。
4. TASK-06 追踪表：9 个字段是否齐全、每条是否可追溯到上一轮问题。
5. §2.4 的真实进程重跑与 R52-ENV-01（WPS 助手存活）：无日志、无证据目录可读。
6. 能力 A 的独立复跑：真实 `QueryInformationJobObject` / `ERROR_MORE_DATA` 扩容 / 零句柄语义。本轮未启动真实 Job 与进程，只做了离线判定器复核；`wd-watchdog.ps1` 也不在授权材料内。
7. `prefix` 判定器的源码：只能看到其行为结果（`c03`），无法核对报告"原 `-lt`"的措辞是否准确。
8. 是否存在"合法多主体生产者"能让 claim 层在诚实输入下 PASS：当前无任何此类证据（生产者只写单主体字段），因此 claim 层的 PASS 只能由伪造到达——这一点是可观察的，但"将来能否合法到达"无法判断。

## 9. 结论

1. **代码确实做了一批真实修复**：严格递增（`-le`）、序号 1..N、数量/末拍/kill 顺序交叉校验、周期缺失→INSUFFICIENT、第 39 例的 PID 集合比对、`structuralVerdict`/`verdict` 分层、PASS 文案的"RECORD-LEVEL ONLY"声明——这些都经代码阅读与独立复跑确认，不是文字游戏。
2. **但三项"已关闭"的结论都不成立**：L-2 的节奏基准（R2）、L-3 的独立性与成员集（R1/R5/R6/R7）、L-4 的同输入同结论（R3/R4）。其中 R1/R7 属"假认证"（judge 输出 PASS 而事实为伪造），是本轮最严重的问题；R3/R4 属"同输入分歧"，正好是被要求消除的缺陷类。
3. **报告在边界声明上是诚实的**（"L-3 未关闭"、"无逃逸后代未证明"、"真实心跳仍 INSUFFICIENT"），但在三处把"有限样本/特定输入成立"写成"性质成立"（C06/C07/C13/C15），属于 R51 E5 所批评的同类推理。
4. **建议的最小修复顺序**（供下一轮参考）：① 独立性判据必须实测 ACL/属主/进程 SID，或直接承认不可判并固定 INSUFFICIENT（不允许由 JSON 字段决定）；② 节奏基准以调用者参数为准，证据字段只作交叉核对；③ 修 `$killProof` 取用顺序；④ 统一 normal-close 分支的外部谱系要求；⑤ 未记账判据的豁免不能用 `name`/`startUtc`，必须以独立观测或"不可判"处理；⑥ 回归必须加入"保持树闭合的成员集缩减""改 owner 的伪造独立性""kill 后启动的后代""normal-close 无谱系"四类，并把"claim 层 PASS"作为唯一的成功判据而非"claim 层不 PASS"。

---

## 附录 A：本轮产生/使用的文件与哈希（完整清单见 `attacks/logs/attack-manifest.txt`）

| 文件 | 字节 | SHA256 |
|---|---|---|
| `attacks/_judge/code/r49-watchdog-verify.ps1`（交付件逐字节副本） | 86032 | `1B5F43378217BE00657298E618CE7A6BEBF14759849FFEEC1289E7302FB2FC7A` |
| `attacks/_judge/code/r49-watchdog-recheck.ps1`（交付件逐字节副本） | 52646 | `415C1A47D64935B768A6D83F7627AFC29C6CA4231D8EE3EA6E4371C8E4DDB4D3` |
| `attacks/_judge/r46-judge.ps1`（复核方重建的缺失依赖） | 2145 | `60CB383168EBAE3971AB5651F65A5DE8F99B66995F4E784CFAEE8DBED3535C5C` |
| `attacks/build-attacks.ps1`（A1-A4b 构造脚本） | — | 见 manifest |
| `attacks/build-a7.ps1`（A7 构造脚本） | — | 见 manifest |
| `attacks/A1-forged-independence/run.state.main-verdict.json` | 5766 | `5B63EF45319ADF95F1993B338A2FB64F209FBBB95A9795987A86004E2B4ADF94` |
| `attacks/A1-forged-independence/run.state.watchdog-verdict.json` | 15682 | `526992E9985019F3D49F7D296A1DD3FD1F6CA92E00F089FE3CF053C585BBFDCE` |
| `attacks/A2-forged-cadence/run.state.main-verdict.json` | 5791 | `92EB0DB36E0BA4DF7F7FC596EED2C2D38778ACD35AF2EC098BE06A459CC1CD1C` |
| `attacks/A2n-cadence-only/run.state.main-verdict.json` | 4340 | `C2673FA13359BFCEC0E43EDAD2D8E831B941945035766D88914242BEB58E8B76` |
| `attacks/A3-postkill-member/external-lineage-before-kill.json` | 4223 | `2549E5E1BB4CBC0ABA6332C51F2E6C595ADB8AE7778EABF0334F0B838D1AAC08` |
| `attacks/A3-postkill-member/external-lineage-after-reclaim.json` | 2815 | `1DEEE6B4B400EEEB6ACB075D47F002CCDB23A94FA8A155676E4D9EBAA133FCB6` |
| `attacks/A4-conhost-laundering/external-lineage-before-kill.json` | 4220 | `00F8C6F527C14E76A468D8DC688B38EB16E4A47480E4BDC4C3197E3477C5BA20` |
| `attacks/A4b-control-notepad/external-lineage-before-kill.json` | 4220 | `DE13EB018BA0069A821B523D07ABE0BC02CBC37FB9960DC2C3F685770EC2FC58` |
| `attacks/A5-window-evasion/external-lineage-before-kill.json` | 4220 | `160FDA296E60ACDB5BCC913DB4342618E5B37A8BF3CA2F466863F629FD04E12D` |
| `attacks/A6-normalclose-no-lineage/run.state.watchdog-verdict.json` | — | 见 manifest |
| `attacks/A7-shrink-leaf-subtree/run.state.watchdog-verdict.json` | 13450 | `FC92E2EDE59025FF01C6D9223F8B47D4A7AD34C54196C4B282305190CE9CFA35` |
| `attacks/A7-shrink-leaf-subtree/run.state.main-verdict.json` | 5650 | `69AF1134EB76FAC1B62EB2FF72E0336BCBEB9E44D2804DE6B1B52DA2E1A3793B` |

所有用例目录内未改动的文件（`kill-proof.json` `B39F0973…`、`run.state.json` `D22FC241…`、空文件 `E3B0C442…` 等）与 `evidence/` 原件逐字节相同，已在 manifest 中逐项列出。`attacks/` 以外的写入仅有本文件；`code/` 与 `results/` 未被修改（本轮结束时复核：见下）。

## 附录 B：只读纪律自证

- 本轮所有命令的读写路径都在 `F:\Claude\temp\r52-review` 下（套件的 `%TEMP%` 通过 `$env:TEMP` 重定向到 `attacks/tmp`）。
- 打开 `report/` 之后未再修改 `attacks/` 里的用例；`code/`、`evidence/`、`results/` 的 SHA256 在复核结束时复算，与开始时一致（见下表）。
（复核结束时复算，与本轮开始时逐字节一致，全部未修改）

| 目录/文件 | 字节 | SHA256（复核结束时） |
|---|---|---|
| `code/r49-watchdog-verify.ps1` | 86032 | `1B5F43378217BE00657298E618CE7A6BEBF14759849FFEEC1289E7302FB2FC7A` |
| `code/r49-watchdog-recheck.ps1` | 52646 | `415C1A47D64935B768A6D83F7627AFC29C6CA4231D8EE3EA6E4371C8E4DDB4D3` |
| `code/wd-main.ps1` | 11729 | `F6F1D3793B2421288FBFC773138E72BC4195E80E2399A99F4772CE0B72D10C34` |
| `code/r52-negative-tests.ps1` | 48676 | `20AE0B7FA93BB45931241843BED91CF0677B57BFB75D5BF2C2682A1D3F2FDBF8` |
| `code/CODE_MANIFEST.json` | 4633 | `C93EF6E3DD2B2F4D2ED3B17596E8678CE17F6C1A0D02BA7951D674F2FA5F437F` |
| `evidence/run.state.main-verdict.json` | 3957 | `86F920321A1EFB210A3E549A6D35A110D3898A58088FCBD1A66B0DD8878A5E01` |
| `evidence/run.state.watchdog-verdict.json` | 14899 | `2334EEC5A50C10BDFD23AFCEFFBB971DA6EDA7CF010E1EE13C5F1697E116E59C` |
| `evidence/run.state.json` | 2114 | `D22FC241C20B404E17FE8BC99DFD6EEA1F79A337843EDDCC779600993F9E446B` |
| `evidence/kill-proof.json` | 139 | `B39F0973079F67F26270D44BC294028B80F717DAA27405C4FD2E390E42523BBA` |
| `evidence/external-lineage-before-kill.json` | 3883 | `6F844280C1F369A51853C4AE51A8AE96101EF1D8D444D712728930F64AE9A57E` |
| `evidence/external-lineage-after-reclaim.json` | 2566 | `D5212B65044DD5CF4ED6639100EE260DB48DC7EFB8A9C57A57B4C5BB8164B134` |
| `results/negative-tests-postfix.json` | 48112 | `3910C6F227BEF9F901AA7557D4D08A8B41C4683F6C6D62B6F62EB2FAF5AB2243` |
| `results/negative-tests-prefix.json` | 49854 | `F9C6B1A560B3F97CF005E240033E0DE6E9FE25133D9DC26DAAB2947907F3258A` |
| `results/c02-negative-postfix.txt` | 9171 | `6CCFD50A1EF96E4611085FBDE1B31A9E04B6EA9BA4A99196D594584DB303B5ED` |
| `results/c03-negative-prefix.txt` | 10117 | `D6919761B6E55BB18491B57857F279F0AA6BF9866AF4C92171DD0C8290A52EFF` |

复核人署名：agent-3（RUNTIME-52 独立 Reviewer）。本报告的所有结论只依据 `F:\Claude\temp\r52-review` 内的材料与在其中实际执行的命令输出；`F:\DSH` 未被读取。
