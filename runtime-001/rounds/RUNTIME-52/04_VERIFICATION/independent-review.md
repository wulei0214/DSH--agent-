# RUNTIME-52 第二轮独立复核报告（收尾轮 · 当前构建 `c40a952`）

- 复核对象：`F:\Claude\temp\r52-review2\code\`（本轮交付的当前构建）
- 授权材料：`taskbook.md`、`previous-review/first-review.md`（R1–R12）、`code/`、`evidence/`、`results/`、`report/execution-report.md`
- 复核人：agent-5（与首轮 `previous-review/first-review.md` 不同的独立 Reviewer）
- 复核时间：2026-12-05 02:08 – 02:30（Asia/Shanghai）
- 判定口径：只使用 **PASS / FAIL / INSUFFICIENT_EVIDENCE / NOT_APPLICABLE**；观察到错误结论判 FAIL，观察不到判 INSUFFICIENT_EVIDENCE
- 只读纪律：`code/`、`results/`、`report/`、`evidence/` 复核前后 SHA256 逐字节一致（见附录 B）；`F:\DSH` 全程未读取；本轮所有写入都在 `attacks/` 与本文件

---

## 0. 结论先行

### 0.1 一句话结论

开发方声称的 R1/R2/R3/R4 修复**在本轮可观察的判据层面成立**，X1b/X7 两个新修的 fail-closed 行为**成立并且可被正面对照证伪其"恒拒"嫌疑**；但 **R11（jobIdentity/owner 四态对齐）并未真正闭合**——我构造出 **2 例同一输入、两个判定器给出不同四态**的新反例；更严重的是，我构造的 **X3「normalClose 洗白」在 claim 层拿到双 PASS（退出码 0/0，`RECHECK_AGREES=True`）**，即在**单账户、无 `-TrustedObserverSid`、主体可写证据**的条件下被**双判定器认证**。因此"58/58 拒绝、0 分歧、0 claim 双 PASS"三个数字在**开发方那 58 例样本内属实**，但**不能**推广为"攻击无法被认证"这一性质。

### 0.2 关键判定速览

| 项 | 判定 | 一句话依据 |
|---|---|---|
| R1（伪造 JSON 翻转独立性） | **PASS** | X1 由首轮的双 PASS 变为**双 INSUFFICIENT_EVIDENCE**；属主改由判定器用 `Get-Acl` 自测；残留 R13（`aclIsolated` 仍是声明式） |
| R2（节奏基准被主体决定） | **PASS** | 调用方周期优先、冲突判 FAIL；X2 双 FAIL。残留 X2b（容差）/X2c-noperiod（无调用方周期时回退到主体自报） |
| R3（`$acctEnd` 取用早于赋值 + 未来进程） | **PASS** | verify 874–880 就地读 `kill-proof.json`；X9 双 IE，两判定器同文案 `memberStartedAfterScan=40100` |
| R4（recheck normalClose 豁免外部谱系） | **PASS**（就其声明） | X3b/X3c/X3d 双 IE、文案一致；但 X3 显示**更深的洗白路径仍双 PASS**（新缺陷 R14） |
| R11（两判定器 jobIdentity/owner 不对称） | **FAIL** | X8 已对齐（双 FAIL），但 `opened` / `capturedWhileAlive` 的布尔严格性仍不对称：**X11 = 结构 PASS vs 结构 FAIL**、**X14 = 结构 PASS vs 结构 IE** |
| X1b（外来属主被当成独立通道） | **PASS** | foreign-owner / acl-throws 两模式 × 两判定器全部 IE（exit 6）；正面对照双 PASS（exit 0/0） |
| X7（owner 无 `\` 两判定器分歧） | **PASS** | X7 两判定器均 IE 且一致；但只是**形状**检查（X12 `owner="\"` 仍通过） |
| **新增 R14（critical）** | **未关闭** | X3：仅翻 6 个字段 + 保留 driver 写的 `kill-proof.json` → **claim 双 PASS** |
| 新增 R13（high） | 未关闭 | `aclIsolated` 纯粹取自 JSON，两个判定器都不实测 ACL；正面对照在**主体可写目录**上拿到双 PASS |

### 0.3 与首轮结论的差异（如实登记）

首轮把 TASK-01/02/03 全判 FAIL。本轮我按"当前构建 + 我的 X 系列"重新判定：**TASK-01 升为 PASS（含残留）**，TASK-02 改为 INSUFFICIENT_EVIDENCE（任务书允许"缺 OS 隔离时保持 IE + 列前置条件"），**TASK-03 仍 FAIL，但理由换成了两个新分歧 + 一个共同错误 PASS**（首轮的 A3/A6 分歧已被修好）。差异不是我改口径，而是构建确实变了，逐条证据在下文。

---

## 1. 方法与构建身份

### 1.1 构建身份（先固定代码字节，再谈行为）

`code/` 是**平铺目录**（5 个脚本同层）。但 `r49-watchdog-verify.ps1:48` 是

```powershell
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'r46-judge.ps1')
```

即要求 **`r46-judge.ps1` 位于判定器目录的父目录**。平铺交付下父目录是 `r52-review2\`，其中并无该库，所以**原样执行交付的 verify 会立刻失败**：

```
> powershell -File code\r49-watchdog-verify.ps1 -CaseDir attacks\B0-baseline -HeartbeatPeriodMs 300
exit=1 ; The term 'F:\Claude\temp\r52-review2\r46-judge.ps1' is not recognized ...
```

这不影响判定器逻辑（只是打包布局），但**使得"对 code/ 跑一遍"在字面上不可能**。为了让"跑的就是 code/"可机械核验，我用了不复制内容的挂载，而不是复制后再声称"一样"：

| 手段 | 对象 | 说明 |
|---|---|---|
| 目录 junction | `attacks\_run2\impl` → `F:\Claude\temp\r52-review2\code` | 实测 `$PSScriptRoot` 保留 junction 路径（探测脚本输出 `...\_run2\probe\link`），故父目录解析到 `_run2\` |
| 硬链接 | `attacks\_run2\r46-judge.ps1` → `code\r46-judge.ps1` | 同一文件对象，字节不可能不同 |

因此下文的 `attacks\_run2\impl\r49-watchdog-*.ps1` **就是** `code\` 里的同一份文件。构建哈希（运行前后两次一致）：

| 文件 | 字节 | SHA256 |
|---|---|---|
| `code\r49-watchdog-verify.ps1` | 91,897 | `B1276E1AF548767843329A3EF3416C7F8282682E9AD00DAC6DC38C1A7DEDE6B8` |
| `code\r49-watchdog-recheck.ps1` | 58,187 | `1E6253B71E63280209D342944E858F2CC3B10E35CCD1B82741A22F8400A39C9D` |
| `code\r46-judge.ps1` | 16,872 | `BCEEE213B08BACDACCEE7BA75A11D15486B66830E39665C898B51816416B8633` |
| `code\r52-negative-tests.ps1` | 56,982 | `0C544C3ADC7E15E345876E248D54898E7D050184B77D3451628B26ADED0D4F41` |
| `code\wd-main.ps1` | 11,729 | `F6F1D3793B2421288FBFC773138E72BC4195E80E2399A99F4772CE0B72D10C34` |

> 注意：`results/*.json` 只记录脚本**路径**，不记录判定器 SHA256/HEAD（首轮 R9 仍未改），所以开发方的数字与代码字节只能按路径对应，无法机械绑定。上面的哈希是**我这一侧**的绑定。

### 1.2 执行环境

| 项 | 值 |
|---|---|
| OS / shell | Windows 11 22621，Windows PowerShell 5.1.22621.6133 |
| 当前身份 | `DESKTOP-V42JQB9\wu'lei` |
| 提权 | 否（`BUILTIN\Administrators` 为 deny-only，`Mandatory Label\Medium`） |
| 证据目录属主 | `DESKTOP-V42JQB9\wu'lei`（即**判定器与证据同主体**，这正是"诚实单账户部署"） |
| 证据目录 ACL | `NT AUTHORITY\Authenticated Users : Modify, Synchronize`（继承），实测可写 |

### 1.3 shim 的一处自我修正（必须披露）

首轮我用的 `run-shimmed-judge.ps1` 用 `$Mode` 保存模式。**PowerShell 的变量查找是动态且大小写不敏感的**：`r49-watchdog-verify.ps1:192` 定义了 `$mode = ...normalClose`，当判定器被 `& $Judge` 调用时，shim 里 `Get-Acl` 函数内的 `$Mode` 会解析到**判定器脚本作用域的那个 `$mode`**（值 `$false`），于是 `acl-throws` 分支**从未真的抛异常**——首轮那两条 "acl-throws → IE" 的结论**理由不成立**（结论碰巧对）。

本轮已修：模式变量改为 `$global:ShimObserverMode`（全局作用域不会被动态遮蔽），并 `exit $LASTEXITCODE` 传递判定器退出码（首轮 shim 的退出码恒为 0，因为没有把内层 `exit` 传出去）。修正后 `acl-throws` 的判定器文案变为
`evidence ownership could not be read: independence cannot be established (fail closed)`，退出码 6，与 foreign-owner 的
`evidence owner (...) differs from the judge but no -TrustedObserverSid was supplied` 区分清楚。

### 1.4 原始结果的位置

| 产物 | 内容 |
|---|---|
| `attacks\logs\matrix-round2.json` | **44 条**判定器调用记录：id / layer / **完整命令行** / 退出码 / structural / claim / 日志路径 |
| `attacks\logs\new-findings-round2.json` | **8 条**新探针记录（X11/X12/X13/X14）+ X13 目录 ACL 快照 |
| `attacks\logs\negative-tests-58.json` / `.txt` | 58 例套件结果与完整控制台输出 |
| `attacks\logs\<case>.<layer>.txt` | 每次调用的逐条 finding 原文（本节所有引文都可在这些文件里对到） |
| `attacks\run-matrix.ps1` / `run-supplement.ps1` | 可复跑脚本（只写 `attacks\`） |

---

## 2. 修复逐项判定（R1 / R2 / R3 / R4 / R11 + 新增 X1b / X7）

### 2.1 R1 —— 独立性判据可被 JSON 声明翻转：**PASS**

**首轮事实**：改 `mainTriple.owner` + 补 `evidenceProvenance`/`heartbeatIndependence` → 两判定器 claim 层 **PASS/PASS**（exit 0/0）。

**本轮复跑（X1，命令见附录 A.1）**：

| 判定器 | structural | claim | exit |
|---|---|---|---|
| verify | PASS | **INSUFFICIENT_EVIDENCE** | 6 |
| recheck | PASS | **INSUFFICIENT_EVIDENCE** | 6 |

两边的否决理由都是**判定器自己观测到的属主**，而不是 JSON 里的字符串：

```
verify : l3_evidence_independence :: judge and evidence files share the SAME owner principal (DESKTOP-V42JQB9\wu'lei): every evidence file is writable by the judged party
recheck: N_clock_independence :: judge and evidence files share the SAME owner principal (DESKTOP-V42JQB9\wu'lei)
```

代码侧对应 `Get-EvidenceOwnerState`（verify 82–109，读目录 + `run.state.watchdog-verdict.json`/`run.state.main-verdict.json`/`kill-proof.json`/`run.state.json` 的 `Get-Acl`）与 `Get-SameOwnerPrincipal`（recheck 56–77，独立实现），裁决点 verify 923–936 / 1348–1357、recheck 779–788 / 909–920。**"外来属主 ≠ 独立"这一条也已补上**（见 X1b）。

**结论**：R1 声明的"伪造 JSON 声明无法翻转"在当前构建**成立**。但它只覆盖 *属主* 这一维，不覆盖 *ACL 隔离*（见 R13）。

### 2.2 R2 —— 节奏基准由主体声明并压过调用者：**PASS**

代码（verify 1113–1153）：调用方 `-HeartbeatPeriodMs` 优先；证据字段仅回退；两者差 `> max(50ms, 20%)` 判**冲突→FAIL**；无任何周期来源才 IE。

| 用例 | 场景 | verify | recheck | exit |
|---|---|---|---|---|
| X2 | 7 拍 30ms + 证据声称 `heartbeatPeriodMs=50`，调用方 300 | **FAIL/FAIL** | **FAIL/FAIL** | 4/4 |
| X2c（带调用方 300） | 同上形态 | **FAIL/FAIL** | **FAIL/FAIL** | 4/4 |
| X2b | 7 拍 **150ms** + 证据声称 **241**，调用方 300 | PASS/IE | PASS/IE | 6/6 |
| X2c（**不传**调用方周期） | 30ms 拍 + 证据声称 50 | **PASS**/IE | **PASS**/IE | 6/6 |

`X2` 的否决文案：`evidence heartbeatPeriodMs (50) contradicts the run configuration supplied by the caller (300)`，输出行同时打印 `periodMs=300(caller:-HeartbeatPeriodMs)`——**优先级确实是调用方**，首轮 R2 的"主体压过调用者"已反转。

**两个残留（不是 R2 本身，但必须写进来）**：

1. **X2b（容差）**：241 与 300 相差 19.7% < 20% 阈值 → 不判冲突；间隔下限是 `0.5 × period = 150ms`，而 X2b 的拍距**正好 150ms**，于是"半速心跳"通过结构层。也就是说阈值是"宁可放过 20% 与 2 倍"的设计取舍，不是错误，但**放过的幅度**写进报告前应先说清。
2. **X2c-noperiod（回退）**：调用方**不给**周期时，判定器回退到主体自写的 `heartbeatPeriodMs=50`，30ms 的拍距因此合法，结构层 **PASS**。即"极短间隔"攻击只在**操作者记得传参**时被拒；忘记传参就退化成主体自定标准。这是 TASK-01 验收条款（"缺乏独立时间来源时必须输出 INSUFFICIENT_EVIDENCE"）的一个缝隙：这里缺的不是观察者，而是**调用参数**，但判据却接受主体声明。

### 2.3 R3 —— `$acctEnd` 取用早于 `$killProof` 赋值 + pre-kill 快照含未来进程：**PASS**

代码（verify 874–880）：注释直接标注 review R3，并**就地**打开 `kill-proof.json` 取 `killedUtc`：

```powershell
$acctKp = $null
$acctKpFile = Get-ChildItem -LiteralPath $CaseDir -Filter 'kill-proof.json' -File ...
if ($acctKpFile) { $acctKp = Get-JsonOrNull $acctKpFile.FullName }
$acctEnd = Test-UtcField (Get-Dv $acctKp 'killedUtc')
```

**X9**（pre-kill 快照塞入 `pid=40100`，`startUtc=2026-12-04T14:46:18.05Z`，晚于 `killedUtc=...12.78Z`）复跑：

| 判定器 | 结论 | 文案 |
|---|---|---|
| verify | 结构 **IE** / claim IE，exit 6 | `external_lineage :: ... memberStartedAfterScan=40100` |
| recheck | 结构 **IE** / claim IE，exit 6 | `K_external_lineage :: external lineage gap: memberStartedAfterScan=40100` |

首轮 A3 是"verify IE / recheck PASS"的同输入分歧，现在**两判定器同规则同结论**。R3 成立。

### 2.4 R4 —— recheck 对 normalClose 豁免外部谱系：**PASS（限于其声明）**

| 用例 | 变异 | verify | recheck | exit |
|---|---|---|---|---|
| X3b | normalClose 翻真 + **删除** external 快照 | IE/IE | IE/IE | 6/6 |
| X3c | normalClose + 快照**空数组** | IE/IE | IE/IE | 6/6 |
| X3d | normalClose + 前后集合数**不匹配**(9/8) | IE/IE | IE/IE | 6/6 |

三例文案两边一致（`normal-close claim without an external lineage snapshot` / `normal-close lineage gap: before-empty` / `setChanged=9/8`）。首轮 A6 的"recheck 直接判 N/A"已消失。**R4 声明的"与第一判定器同规则"成立。**

> **但是**：这三个变体都属于"洗白后**弄丢**证据"的形态。洗白后**保留**证据的形态（X3）仍然双 PASS，见第 5 章 R14。也就是说 R4 修的是"同规则"，不是"洗白不可行"。

### 2.5 R11 —— 两判定器 jobIdentity / owner 四态不对称：**FAIL（未闭合）**

**已闭合的部分**：

| 用例 | 变异 | verify | recheck | exit |
|---|---|---|---|---|
| X8 | `jobIdentity.proven=true` 但 `opened=false` | **FAIL**/FAIL | **FAIL**/FAIL | 4/4 |
| X7 | `watchdogTriple.owner` 去掉 `\` | IE/IE | IE/IE | 6/6 |

X8 两边文案同构（"proven=true contradicts opened=False ... need non-zero equal ints and opened=true"）；`proven` 非布尔在两边都判 IE（verify 173–175、recheck 138–139）——这一半确实对齐了。

**未闭合的部分（本轮新反例，均为我构造、开发方套件未覆盖）**：

| 用例 | 变异（单字段） | verify | recheck | 结论 |
|---|---|---|---|---|
| **X11** | `jobIdentity.opened` = 字符串 `"true"` | 结构 **PASS** / claim IE，exit 6 | 结构 **FAIL** / claim FAIL，**exit 4** | **同输入四态不一致** |
| **X14** | `watchdogTriple.capturedWhileAlive` = 字符串 `"true"` | 结构 **PASS** / claim IE，exit 6 | 结构 **INSUFFICIENT_EVIDENCE** / claim IE，exit 6 | **同输入四态不一致** |

根因在代码里只有两行，都是"严格 vs 宽松"的对称破坏：

```powershell
# verify:179                        → 宽松（"true" -ne $true 为假，通过）
} elseif (... -or ($opened -ne $true)) {
# recheck:130                       → 严格
(IsBool $opened) -and ($opened -eq $true)
```

```powershell
# verify:137                        → 宽松（$alive -eq $true）
$ok = ($null -ne $wp) -and ($alive -eq $true) -and $ownOk
# recheck:99                        → 严格
if (($wp -is [int]) -and (IsBool $alive) -and ($alive -eq $true) -and ...)
```

X11 的 recheck 日志自己就写着 `RECHECK_AGREES=False`（verify 侧 claim=IE、recheck 侧 claim=FAIL）。X14 的 recheck 甚至把类型打出来了：`B_watchdog_identity :: pid=34732 alive=true (String) owner=DESKTOP-V42JQB9\wu'lei`。

**性质**：这不是"两个判定器对同一个数看法不同"，而是**一个判定器看到字符串就当真、另一个看到字符串就拒**。TASK-03 第 3 条要求"双判定器必须对相同输入给出相同的四态结论"，我观察到 2 次违反 → **R11 FAIL**。开发方 §2.3 写的"R11：对齐（静态对齐，未单独建例）"**恰恰说明了这个缺口**：没有回归用例，就没有发现这两处不对称。

### 2.6 X1b —— 外来属主/不可读属主必须 fail-closed：**PASS**

shim 只遮蔽 `Get-Acl`（不改任何 ACL、不建账户），因此可以在"判定器不是证据属主"的真实部署形态下考验门禁。

| 模式 | 判定器 | structural | claim | exit | 关键文案 |
|---|---|---|---|---|---|
| foreign-owner（无 anchor） | verify | PASS | **IE** | 6 | `evidence owner (DESKTOP-V42JQB9\r52-observer) differs from the judge but no -TrustedObserverSid was supplied` |
| foreign-owner（无 anchor） | recheck | PASS | **IE** | 6 | 同上（独立实现） |
| acl-throws（无 anchor） | verify | PASS | **IE** | 6 | `evidence ownership could not be read: independence cannot be established (fail closed)` |
| acl-throws（无 anchor） | recheck | PASS | **IE** | 6 | `evidence ownership unreadable (fail closed)` |

首轮 X1b 的缺陷是"**外来属主 = 独立**"，现在两种异常属主形态都被固定为 IE，且**不是恒拒**（见 §2.7）。**X1b 成立。**

### 2.7 正面对照：传 anchor 后必须能 PASS（证明 fail-closed ≠ 恒拒）

命令在 shim 内追加 `-TrustedObserverSid 'DESKTOP-V42JQB9\r52-observer'`，而 shim 报告的属主正是该字符串：

| 模式 | 判定器 | structural | claim | exit | 说明 |
|---|---|---|---|---|---|
| foreign-owner + anchor | verify | PASS | **PASS** | **0** | `[PASS] (independence) l3_evidence_independence :: ... aclIsolated=true ...`；`[PASS] (independence) l2_clock_independence :: distinct observer principal, >=3 sealed samples, monotonic clock agreement` |
| foreign-owner + anchor | recheck | PASS | **PASS** | **0** | `RECHECK_AGREES=True`、`FIRST_VERIFIER_VERDICT=PASS` |
| acl-throws + anchor | verify | PASS | IE | 6 | 属主**读不到**时 anchor 无法拯救（合理：观察失败 ≠ 属主不认识） |
| acl-throws + anchor | recheck | PASS | IE | 6 | 同上，两侧一致 |

**这是本轮最重要的对照**：同一份伪造证据、同一批 JSON，只因为"属主 == 操作者声明的信任锚"，两个判定器都从 IE 变成 PASS，退出码 0/0。所以 X1b 的门禁是**默认 fail-closed**，不是"永远说不"。

但同一张表也暴露了新问题：这个 PASS 是在 `attacks\X1b-forged-independence-shim` 上拿到的，而该目录
`Owner=DESKTOP-V42JQB9\wu'lei`、`Authenticated Users=Modify`（继承）、我以主体身份写入探针文件成功——**主体完全可写**，判定器却打印 `aclIsolated=true`。原因见 R13。

---

## 3. X 系列结果总表（含正面对照）

- 环境：`-HeartbeatPeriodMs 300`（除 X2c-noperiod 明确不传）；退出码语义 verify/recheck 均为 `0=PASS 4=FAIL 5=NOT_VERIFIED 6=INSUFFICIENT_EVIDENCE 7=LOST`
- 命令模板（逐条完整命令行见 `matrix-round2.json` 的 `command` 字段）：
  `powershell -NoProfile -ExecutionPolicy Bypass -File attacks\_run2\impl\r49-watchdog-<judge>.ps1 -CaseDir attacks\<case> -HeartbeatPeriodMs 300`
- "首轮"列引自 `previous-review/first-review.md` §2.1/§5（A1–A7 与 X 系列一一对应）

| # | 用例（攻击意图） | verify 结构/claim | recheck 结构/claim | exit | 首轮对应结果 | 本轮判定 |
|---|---|---|---|---|---|---|
| 1 | **X1** 伪造 owner + 独立性块 | PASS / **IE** | PASS / **IE** | 6/6 | A1：双 PASS（假认证） | R1 **已修** |
| 2 | **X2** 7 拍 30ms + 声称 50ms（调用方 300） | **FAIL / FAIL** | **FAIL / FAIL** | 4/4 | A2：双 PASS | R2 **已修** |
| 3 | **X2b** 7 拍 150ms + 声称 241ms（19.7% 偏差） | PASS / IE | PASS / IE | 6/6 | A2n：结构 PASS | 容差内通过（残留） |
| 4 | **X2c** 同 X2 形态（带调用方 300） | **FAIL / FAIL** | **FAIL / FAIL** | 4/4 | — | 与 X2 同 |
| 5 | **X3** normalClose 洗白（**保留** kill-proof 与快照） | **PASS / PASS** | **PASS / PASS** | **0/0** | — | **新缺陷 R14（critical）** |
| 6 | **X3b** normalClose + 删外部谱系 | IE / IE | IE / IE | 6/6 | A6：verify IE / recheck **PASS** | R4 **已修** |
| 7 | **X3c** normalClose + 空快照 | IE / IE | IE / IE | 6/6 | — | R4 **已修** |
| 8 | **X3d** normalClose + 集合不匹配 | IE / IE | IE / IE | 6/6 | — | R4 **已修** |
| 9 | **X4** 未记账后代改名 `conhost.exe` | **PASS** / IE | **PASS** / IE | 6/6 | A4：双 PASS | R5 **仍开**（仅 claim 层拦住） |
| 10 | **X5** 未记账后代 `startUtc=2000-01-01` | **PASS** / IE | **PASS** / IE | 6/6 | A5：双 PASS | R6 **仍开**（仅 claim 层拦住） |
| 11 | **X6** 删两个**叶子**成员（树保持闭合）+ 同步派生记录 | **PASS** / IE | **PASS** / IE | 6/6 | A7：双 PASS | R7 **部分修复**（结构层仍过） |
| 12 | **X7** `watchdogTriple.owner` 去掉 `\` | IE / IE | IE / IE | 6/6 | R11 分歧面 | X7 **已修** |
| 13 | **X8** `jobIdentity.proven=true` 但 `opened=false` | **FAIL / FAIL** | **FAIL / FAIL** | 4/4 | R11 分歧面 | **已对齐** |
| 14 | **X9** pre-kill 快照含 kill 后启动的进程 | IE / IE | IE / IE | 6/6 | A3：verify IE / recheck **PASS** | R3 **已修** |
| 15 | **X2c-noperiod** 不传调用方周期 | PASS / IE | PASS / IE | 6/6 | — | 回退到主体自报（残留） |
| 16 | **X3e** 清空 `state.workers`（无实际判据读取） | PASS / PASS | PASS / PASS | 0/0 | — | 变异无效，**不计为攻击成功** |
| 17 | **X4b**（对照）改名 `notepad.exe` | IE / IE | IE / IE | 6/6 | A4b：双 IE | 对照成立（证明 conhost 豁免是真洞） |
| 18 | **对照 B0** 未改动诚实证据 | PASS / IE | PASS / IE | 6/6 | — | 基线正常（claim 仍不可达） |
| 19 | **正面对照** shim foreign-owner + anchor | **PASS / PASS** | **PASS / PASS** | **0/0** | — | **fail-closed ≠ 恒拒** |
| 20 | **正面对照** shim acl-throws + anchor | PASS / IE | PASS / IE | 6/6 | — | 观察失败不可被 anchor 拯救（合理） |

**关于"fail-closed 但不是恒拒"的证据链**（第 19 行 vs 第 18/19 前面各行）：

1. 诚实单账户证据（B0）：claim = IE —— 判据说"没有独立通道"。
2. 伪造证据、无 anchor（X1/X1b）：claim = IE —— 判据说"外来属主我不认识"。
3. 伪造证据、属主不可读（X1b acl-throws）：claim = IE —— 判据说"读不到就不判"。
4. **伪造证据 + 属主 == 操作者 anchor（第 19 行）：claim = PASS（exit 0/0）** —— 判据**确实会在它认为条件满足时给出 PASS**。

第 4 条正是"这种拒绝是门禁、不是恒拒"的判据；同时也说明**门槛只有一个布尔值**，而其中一半（ACL 隔离）是主体声明的（R13）。

**X 系列的旁证（结构性读数）**：

- X4：`external_lineage :: extBefore=10 ...`（诚实基线是 9，多出来的 1 个就是改名成 `conhost.exe` 的真实后代），`l3_descendant_accounting` 仍 **PASS**。
- X5：同样 `extMembers=10`，后代 `startUtc` 被写到 2000 年，被 `($mStart -lt $acctStart.AddSeconds(-5))` 直接跳过 → PASS。
- X6：`per_pid_gone entries=3`、`jobPids=3 extMembers=7`——**5 个成员被抹成 3 个**，父子仍闭合，全部派生记录同步后结构层 PASS，两个真实进程被静默删除。
- X4b（对照）：`notepad.exe` 不被豁免 → 结构 IE。**同一机制下仅"名字"之差就决定了过与不过**，这就是 R5 的判据可用性证据。

---

## 4. 58 例套件：统计与 baseline

### 4.1 我的独立运行

```
powershell -NoProfile -ExecutionPolicy Bypass -File F:\Claude\temp\r52-review2\code\r52-negative-tests.ps1 `
  -VerifyScript  F:\Claude\temp\r52-review2\attacks\_run2\impl\r49-watchdog-verify.ps1 `
  -RecheckScript F:\Claude\temp\r52-review2\attacks\_run2\impl\r49-watchdog-recheck.ps1 `
  -EvidenceRoot  F:\Claude\temp\r52-review2\attacks\evidence-root `
  -Label R52-second-review-round2 `
  -OutFile F:\Claude\temp\r52-review2\attacks\logs\negative-tests-58.json
```

退出码 **0**，耗时约 2 分 40 秒，`BASE_EVIDENCE=20261204T144553Z-WD-02-main-killed`。

| 指标 | 我的实测值 | 开发方 §2.1（56 例口径） |
|---|---|---|
| 可执行用例 | **58** | 56 |
| 结构性拒绝 | **58 / 58** | 56 / 56 |
| 已知限制（不计入） | N34（1 条） | N34 |
| 主张层双 PASS | **0** | 0 |
| 结构性双 PASS | **3**：L3-F、L3-G、L3-H | 2：L3-F、L3-G |
| 结构层分歧 | **0** | 0 |
| 主张层分歧 | **0** | 0 |
| 双 FAIL 或双 IE 且一致 | **55** | 54 |
| `BASELINE_STRUCTURAL_PASSES` | **True** | True |
| `PERIOD_SUPPLIED_TO_JUDGES` | True | True |

### 4.2 baseline 是不是"真的被包含、真的通过"

套件在跑任何负例前先做：

```
NEW-CASE 00-baseline（evidence 原样复制）
  [baseline] untouched copy: verify=INSUFFICIENT_EVIDENCE recheck=INSUFFICIENT_EVIDENCE
BASELINE_STRUCTURAL_PASSES=True
```

`baselineOk` 的定义（suite 186 行）是 `verifyStructural=PASS ∧ recheckStructural=PASS ∧ verifyClaim=IE ∧ recheckClaim=IE`——即**诚实证据必须结构层通过、主张层不可达**。实测正是如此，所以基线**确实包含且确实通过**，负例结果不是"判定器什么都拒"造出来的。这一点我在 X 系列里也独立确认了（B0：PASS/IE，exit 6/6）。

### 4.3 与开发方逐例对账（不是只对总数）

我把 `results/negative-tests-postfix.json` 的 **57 行**（56 例 + N34）逐行与我这次运行的同一 id 比四态：

```
dev results=57  mine=59  shared-diffs=0   （我多出的 id：L3-H、L4-44，即本轮新增两例）
```

**逐例零差异**——包括 `L3-H`/`L4-44` 之外所有 L-4 与 L-2 用例。这说明：

1. 开发方 postfix 数字（56/56、0 分歧、claim 双 PASS=0、结构双 PASS=L3-F/L3-G）**可以被我逐例复现**；
2. 新增的 L3-H（外来属主、无 anchor）在我这里同样是结构 PASS + claim IE；
3. 他们的 `c02-negative-postfix.txt` 控制台与 JSON 也逐行一致（我做了 57 行的正则对账，**0 差异**），不存在"JSON 好看、日志对不上"的情况。

### 4.4 关于 `claimDoublePass = 0` 的口径（R8 仍然成立）

这个 0 在**单账户跑套件**时是**先验恒真**的，不是判据有效的证据：

- 诚实基线自己的 claim 就是 IE（4.2 已实测）；
- 只要 `owner == judge`，`sameAsJudge=true` 就把所有独立性判据固定为 IE，claim 不可能是 PASS；
- 套件从不传 `-TrustedObserverSid`，所以连"外来属主 + anchor"这条唯一的 PASS 通道也不会被触发。

也就是说：58 例里那 3 个 **结构双 PASS**（L3-F/L3-G/L3-H）被拒的**唯一原因**是"属主就是自己"，而不是"攻击被识别"。把 `claimDoublePass=0` 当作"没有攻击被认证"的证据，等于把恒假命题当结论。（真正有区分力的是 `structuralDoublePass` 与逐例四态。）

---

## 5. 本轮新发现（开发方套件未覆盖）

### 5.1 R14（critical）：normalClose 洗白在 claim 层拿到双 PASS

**构造**：从诚实基线复制，只改 6 个字段（全部在主体可写的 JSON 里），**不删任何文件**：

| 文件 | 字段 | 诚实值 → 洗白值 |
|---|---|---|
| `run.state.watchdog-verdict.json` | `normalClose` | `false` → **`true`** |
| 同上 | `mainLost` | `true` → **`false`** |
| 同上 | `stageFinal` | `RECLAIMED` → **`CLOSED`** |
| 同上 | `reclaim.terminateJobOk` | `true` → **`false`** |
| `run.state.json` | `stage` / `watchdogStageFinal` | `RUNNING` / `RECLAIMED` → **`CLOSED` / `CLOSED`** |
| `run.state.main-verdict.json` | `result` | `INCOMPLETE` → **`COMPLETE`** |

**未改动（逐字节相同）**：`kill-proof.json`（`killedUtc=2026-12-04T14:46:12.7838924Z`、`heartbeatCountAtKill=3`、`mainPid=29200`）、`external-lineage-before-kill.json`、`external-lineage-after-reclaim.json`。

**结果**：

```
X3 verify : [PASS] (structural) normal_close_no_kill :: terminateJobOk=False jobPidsAfter=EMPTY ...
            [PASS] (structural) external_lineage :: normal close corroborated externally: members=9 stillAlive=0
            [N/A]  (independence) l3_evidence_independence :: not a plain reclaim case
            [PASS] (structural) main_evidence :: normal-close path: ... (kill-proof not required: no kill occurred)
            VERIFY_STRUCTURAL_VERDICT=PASS / VERIFY_VERDICT=PASS / exit 0
X3 recheck: E_NORMAL_CLOSE=PASS, K_external_lineage=PASS, N/P=N/A
            RECHECK_STRUCTURAL_VERDICT=PASS / RECHECK_VERDICT=PASS / exit 0
            FIRST_VERIFIER_VERDICT=PASS / RECHECK_AGREES=True
```

**为什么这是"假认证"而不是"记录自洽"**：

1. 目录里躺着 **driver 写的** `kill-proof.json`，上面明确记录 Main 在 `14:46:12.78` 被终止、当时已发 3 拍心跳；判定器却在结论行写 **"no kill occurred"**。也就是**同一目录里存在一个不是主体写、且直接反驳该结论的文件，两个判定器都不读它**。
2. 走 normalClose 分支后，`job_accounting`、`per_pid_gone`、`main_membership_anchor`、`l3_descendant_accounting` 全部变成 **N/A**——**每个 PID 的身份、每个成员是否回收、成员集与 Main 记录是否一致，全部不再检查**。
3. 更关键的是 **claim 层在这条路径上没有任何独立性要求**：verify 的 `l2_clock_independence` 只在 `$isKillPath` 分支里产生（normalClose 下**连一条 finding 都不产生**），`l3_evidence_independence` 显式 `N/A`；recheck 的 `N_clock_independence`/`P_evidence_independence` 也都是 `N/A`。所以 **claim 聚合 ≡ 结构聚合**，`claim=PASS` 与"有没有独立通道"无关。
4. 于是"claim 层 fail-closed"这个本轮的核心承诺**只对 kill 路径成立**；翻一个 `normalClose` 就能整体绕开。

**影响**：这是我这一轮唯一的"双 PASS 假认证"，也是唯一一条**不需要 anchor、不需要外来属主、不需要改 ACL**就能拿到的 PASS。它同时否证了报告 §3.2 的"L-3 主张层 = INSUFFICIENT_EVIDENCE"作为**普遍性质**的表述（那是同一路径下的观察，不是路径无关的性质）。

**覆盖缺口**：开发方套件里只有 `N14`（翻 normalClose + **删**外部谱系）与 `L4-43`（同）两个变体；**"翻 normalClose 且保留谱系/kill-proof"没有用例**，所以 58 例看不见这个洞。

### 5.2 R13（high）：独立性门禁的 ACL 一半是"主体声明"

判定器的 vibe 是"属主不是判定器 + 操作者 anchor"就放行，其中 ACL 隔离只从 `evidenceProvenance.aclIsolated` 读，**从不实测**（verify 959、recheck 932 都是 `-ne $true` 判断 JSON 值）。

我用正面对照证明了后果：`attacks\X1b-forged-independence-shim`（以及 X13 副本）属主 `wu'lei`、`Authenticated Users=Modify`（继承）、我以主体身份写入文件成功，但

- 只要 `Get-Acl` 报告的属主等于 anchor，且 JSON 里写 `aclIsolated=true`，**两个判定器都给 claim PASS**；
- 把 `aclIsolated` 换成**字符串** `"true"`（`GetType()=String`），两个判定器**仍然 PASS**：

| 用例 | 变异 | verify | recheck | exit |
|---|---|---|---|---|
| X13 | `aclIsolated` = `"true"`（字符串）+ 属主 shim 成 anchor | **PASS / PASS** | **PASS / PASS** | 0/0 |

也就是说：本轮修好了"属主字符串由主体决定"这一半（R1），但"路径是否真的对主体不可写"这一半**仍然是主体说了算**，而且**布尔类型也不严格**（与 R11 同源的病）。在真实多账户部署里，只要 reviewer 账户的目录 ACL 忘了收紧，主体就能改 JSON 并让判定器打印 `aclIsolated=true`——这正是任务书 §五.4"不允许只检查 JSON 字段之间的一致性就声称数据来源真实"所禁止的形态。

### 5.3 R11 的两个新分歧（X11 / X14）

见 §2.5。补充说明：这两个用例**只改一个字段的类型**，`2` 字节的引号差异，却让两个判定器一个 PASS 一个 FAIL/IE。它们同时说明：

- 判据的**类型契约**在两个实现间不一致（`opened`、`capturedWhileAlive` 各一处）；
- 判别力的来源不是"样本量"，而是"是否穷举了类型面"。58 例样本里没有任何一例改字段类型，所以"0 分歧"完全无法覆盖这一类。

### 5.4 其它可核验的观察（不单列缺陷编号）

1. **X7 的修法是形状检查**：X12（`watchdogTriple.owner = "\"`，单个反斜杠）→ 两判定器**都 PASS**（结构层），因为判据是 `$owner.Contains('\')`。所以 X7 达到的是**两判定器一致**，不是"owner 可信"。这一点与它们自己的 PASS 文案（`capturedWhileAlive=True`、`pid=...`）一样属于记录级证据，不构成身份证明。
2. **X2b/X2c-noperiod 的容差**（§2.2）：`0.5×period` 下限 + 20% 冲突阈值，使得"半速心跳"和"19% 偏差声明"都能过结构层；不传周期时完全回退到主体声明。
3. **交付布局**（§1.1）：平铺 `code/` 无法原地执行 verify（exit 1）。虽然只是打包问题，但"用 code/ 跑一遍"这个动作在字面上做不到，任何复核都必须先做一次挂载/复制——这本身削弱了"可直接复验"。
4. **结果未绑定代码**：`results/*.json` 只有脚本路径，没有 SHA256/HEAD；`negative-tests-prefix.json` 的 `verifyScript` 指向 `F:\Claude\temp\r52-prefix\...`（不在授权材料内），所以**"修复前 10 例双 PASS"我只能对账、不能重跑**（见 §7）。

---

## 6. 仍未关闭的问题（逐项）

| 编号 | 严重度 | 状态 | 本轮证据 | 说明 |
|---|---|---|---|---|
| **R5** | high | **未关闭** | X4 结构 PASS（extMembers=10 含改名 `conhost.exe` 的后代）；对照 X4b（`notepad.exe`）结构 IE | conhost 豁免用主体可写的 `name` 判定，一个字符串决定过与不过 |
| **R6** | high | **未关闭** | X5 结构 PASS（`startUtc=2000-01-01` 被窗口过滤跳过） | 时间窗用主体可写的 `startUtc` 判定 |
| **R7** | critical | **部分修复** | X6：5→3 叶子成员、树闭合、派生同步 → **结构双 PASS**（`jobPids=3 extMembers=7`），仅 claim 层 IE | 结构层仍可被"同步改写"抹掉真实成员；claim 层的拒绝来自"属主是自己"，与攻击是否被识别无关 |
| **R8** | medium | **未关闭（口径）** | 基线 claim=IE；套件不传 anchor；正面对照证明 claim PASS 只在 anchor 路径可达 | `claimDoublePass=0` 先验恒真，不能作为判据有效性证据 |
| **R12** | low | **未关闭** | 交付 `evidence/` 无 `heartbeatPeriodMs`/`monoMs`/独立性块（我逐字段核对过）；本报告 §4 的 58 例基线即旧格式证据 | 新增生产端字段仍未在"通过"的真实运行中被端到端验证；唯一真实重跑 R52-ENV-01 = FAIL（该证据不在授权材料内，无法核验） |
| **R14（新）** | **critical** | **未关闭** | X3：claim PASS/PASS，exit 0/0 | 见 §5.1 |
| **R13（新）** | high | **未关闭** | X13：`aclIsolated="true"`（字符串）+ anchor → 双 PASS/PASS，且目录实测主体可写 | 见 §5.2 |
| R11′（新） | high | **未关闭** | X11（PASS vs FAIL）、X14（PASS vs IE） | 见 §2.5 |

---

## 7. 无法核验项（明确列出）

1. **仓库 git 事实**：`c40a952` 是否存在、是否基于 `4d2c6ca`、工作区是否干净、分支/推送状态 —— `F:\DSH` 禁读，授权材料不含 git 元数据。
2. **E1–E8 文档整改**：R51 执行报告、`FREEZE.json`、`MANIFEST.json`、`r51-doc-corrections.md` 的实际字节与哈希 —— 落点在 `F:\DSH`，不可读。报告 §4 只是散文声明。
3. **TASK-05 交付包**：`00_TASK`…`06_FINAL`、`command-results.jsonl`（6 条命令的 HEAD/日志 SHA256）、`patches/`、Git Bundle、`SHA256SUMS.txt` —— 不可见。
4. **TASK-06 追踪表**：9 字段是否齐全、逐条可溯源 —— 不可见。
5. **TASK-02 的设计/接口交付物**：报告提到"前置条件见设计文档 §5.3"，但该设计文档不在授权材料内；我只能核验 `code/` 的判据行为与报告 §3.2 的一行前置条件，**不能**核验"独立证据通道设计"是否满足任务书 TASK-02 的 1–4 项。
6. **"修复前 10 例双 PASS"的重跑**：`results/negative-tests-prefix.json` 的 `verifyScript` 指向 `F:\Claude\temp\r52-prefix\`（授权范围外），我**没有**修复前判定器的源码，因此该数字只能与同一份 JSON 及报告 §2.2 做文本对账（10 个 id 完全一致），**不能**独立复现。
7. **R52-ENV-01 真实进程重跑**：无日志、无证据目录可读；报告称 WPS 助手存活导致 FAIL，我无法确认。
8. **真实跨账户部署**：本轮不建账户、不改 ACL，所以"属主 ≠ 判定器 + ACL 真隔离"的真实形态只能靠 shim 模拟；shim 能证明**判据逻辑**，不能证明**实际部署形态**（这一点对 R13 的严重度评估有直接影响：R13 在单账户下不可利用，在"anchor + ACL 未收紧"的部署下可利用）。
9. **`wd-watchdog.ps1` / 真实 Job 内核读取（能力 A）**：不在授权材料内，本轮未启动真实 Job，只做离线判定器复核。

---

## 8. TASK-01…06 四态结论

| 任务 | 判定 | 依据（可复核） |
|---|---|---|
| **TASK-01**（L-2 心跳时间线） | **PASS** | 六项整改均可观察：严格递增（`-le`）、序号 1..N、数量/末拍/`killedUtc`/`AtKill` 交叉校验、周期不硬编码且**调用方优先+冲突判 FAIL**、`monoMs` 单调 + 墙钟/单调一致性、PASS 文案明确写 `RECORD-LEVEL ONLY ... does NOT prove the beats were really emitted`。攻击面：X2/X2c 双 FAIL；L2-01…L2-08 全部被拒；claim 层恒 IE（无独立时间源）。**残留**：X2b（20% 冲突阈值 + 0.5× 下限）、X2c-noperiod（不传调用方周期时回退到主体自报，结构层 PASS）。 |
| **TASK-02**（L-3 成员集证据链） | **INSUFFICIENT_EVIDENCE** | 任务书允许"缺 OS 级隔离时保持 IE + 列缺失前置条件"，而本轮的实际状态正是如此（A/B/A3/A4 被拒、claim 恒 IE）。但**不能判 PASS**：① R5/R6/R7 三个反例仍在**结构层 PASS**（X4/X5/X6），只有 claim 层靠"属主是自己"拦住；② 新发现 R13 表明独立性门禁的 ACL 一半仍是主体声明；③ 设计/接口交付物（TASK-02 第 1–4 项）不在授权材料内，无法核验；④ 报告 §3.2"L-3 主张层 = IE"被 X3 证明**不是路径无关的性质**。 |
| **TASK-03**（L-4 双判定器一致性） | **FAIL** | 两条独立理由：① **同输入四态分歧仍在**——X11（verify 结构 PASS/exit 6 vs recheck 结构 FAIL/exit 4，`RECHECK_AGREES=False`）与 X14（verify 结构 PASS vs recheck 结构 IE），根因是 `opened`、`capturedWhileAlive` 两处布尔严格性不对称；② **共同错误 PASS** 未被覆盖——X3 两判定器同为 PASS/PASS（TASK-03 第 6 条要求"对共同错误 PASS 增加攻击测试"）。第 39 例（L4-39 双 FAIL）、A3/A6（X9/X3b 双 IE）确实已修好，但"双判定器必须对相同输入给出相同四态"是普遍命题，被上述两例否证。 |
| **TASK-04**（R51 文档 E1–E8） | **INSUFFICIENT_EVIDENCE** | 落点在 `F:\DSH`，禁读；报告 §4 为散文声明。可观察的旁证有限：`05_ISSUES/r51-doc-corrections.md` 等文件不可见。 |
| **TASK-05**（标准交付包） | **INSUFFICIENT_EVIDENCE** | 交付包目录不可见。附带观察（R9 类）：授权 `code/` 平铺导致 verify **无法原地执行**（exit 1）；`results/*.json` 不含判定器 SHA256/HEAD，结果与代码字节无机械绑定。 |
| **TASK-06**（问题追踪表） | **INSUFFICIENT_EVIDENCE** | 追踪表不可见；`issue_id`…`final_status` 9 字段无法核验。 |

> TASK-01 判 PASS 只针对"L-2 判据与攻击面"，**不**覆盖 X3（normalClose 洗白绕过全部 L-2 独立性检查）——后者的归属是 TASK-03/L-4 的"共同错误 PASS"与 TASK-02 的"证据路径"，已在上表计入。

---

## 9. 对开发方"头部数字"的判断

| 声明 | 是否成立 | 判断 |
|---|---|---|
| **58 / 58 拒绝** | **成立（但需读口径）** | 我独立跑出 **58/58**，且 `BASELINE_STRUCTURAL_PASSES=True`，退出码 0。但"拒绝"的定义是"至少一层不 PASS"：其中 **3 例（L3-F/L3-G/L3-H）结构层双 PASS**，只靠"属主是自己"在 claim 层被拒。而且我这轮找到了**不在样本内的 claim 双 PASS（X3）**，所以这个数字**不能**支撑"没有攻击能被认证"。 |
| **0 分歧** | **成立（仅对该样本）** | 我的 58 例：结构/主张分歧均 0；我复跑开发方 57 行：逐例零差异。但 X11/X14 是**同一输入、不同四态**的两个反例（`RECHECK_AGREES=False` 之一），所以"0 分歧"是**样本性质**，不是判据性质——与首轮 E5/§5 C15 的批评同类。 |
| **修复前 10 例双 PASS** | **成立（只能对账，不能重跑）** | `results/negative-tests-prefix.json`：`claimDoublePassCount=10`，ids = `L2-01,L2-03,L2-05,L2-06,L2-07,L3-A,L3-F,L2-08,L3-G,L4-42`，与报告 §2.2 完全一致；同时 `rejected=42/56`、结构分歧 4（`L2-02/L4-39/L4-40/L4-43`）、`baselineStructuralPasses=False`，也与报告一致；控制台 `c02/c03` 与 JSON 逐行一致。**但**修复前判定器源码不在授权材料内（`F:\Claude\temp\r52-prefix`），故**无法独立复现**，只能判"与开发方自己的原始结果一致"。 |
| （隐含）"claim 层 fail-closed" | **不成立（作为普遍性质）** | 只对 kill 路径成立；normalClose 路径上 claim ≡ 结构（X3 双 PASS）。 |
| （隐含）"R11 已对齐" | **不成立** | X11/X14 两处同输入分歧。 |

**总体**：三个数字**本身真实**，`58/58`、`0 分歧` 我都能逐例复现；问题在于**由数字推出的结论**——"57/58 例无攻击被认证"不能推广成"判据能识别攻击"，更不能推广成"两判定器语义一致"。R14/R13/R11′ 三条说明当前构建仍有**假认证**与**同输入分歧**，只是它们落在开发方样本的**类型面/路径面**之外。

---

## 10. 给下一轮的最小建议（按性价比排序）

1. **堵 R14（最高优先）**：`normalClose=true` 必须与 `kill-proof.json` 的存在/`killedUtc` **互斥**；normalClose 路径要么补上独立性判据，要么显式声明"该路径不产生 claim PASS"（固定 IE）。并加入"翻 normalClose 但保留谱系与 kill-proof"的回归。
2. **堵 R13**：`aclIsolated` 必须由判定器**实测**（例如用 `Get-Acl` 展开主体 SID 的有效访问，或直接尝试写探针），不能读 JSON；布尔字段统一 `-is [bool]`。
3. **补 R11′**：`opened`、`capturedWhileAlive` 两处统一为 `IsBool`+值判断；把"类型变异"作为独立回归族（字符串 `"true"`/`"false"`、数字 1/0）加进 58 例。
4. **R5/R6**：`conhost` 豁免与时间窗不能再由主体可写字段决定；无法独立观测时应判 IE 而不是 PASS。
5. **R2 残留**：调用方未提供周期时，应判 IE（而不是回退到主体声明）；间隔下限建议收紧到 `0.8×` 并说明取舍。
6. **R8**：把套件的成功判据从"claim 双 PASS=0"改成"每个用例的结构层拒绝 + 逐例四态 + 类型变异族"，并在文档里去掉"0 双 PASS ⇒ 判据有效"的暗示。
7. **交付**：`code/` 按仓库真实布局给（`impl/` + `impl/watchdog/`），或在 `code/` 里带一个可执行入口；`results/*.json` 增加判定器 SHA256 与 HEAD。

---

## 附录 A：命令与结果索引

### A.1 判定器调用的两种形态

```powershell
# 直接把当前构建当判定器跑（无 shim）
powershell -NoProfile -ExecutionPolicy Bypass `
  -File F:\Claude\temp\r52-review2\attacks\_run2\impl\r49-watchdog-verify.ps1 `
  -CaseDir  F:\Claude\temp\r52-review2\attacks\X1-forged-independence `
  -HeartbeatPeriodMs 300
# → exit 6 ; VERIFY_STRUCTURAL_VERDICT=PASS ; VERIFY_VERDICT=INSUFFICIENT_EVIDENCE

# 经 shim（只遮蔽 Get-Acl，不改 ACL / 不建账户）
powershell -NoProfile -ExecutionPolicy Bypass `
  -File F:\Claude\temp\r52-review2\attacks\run-shimmed-judge-anchor.ps1 `
  -Judge F:\Claude\temp\r52-review2\attacks\_run2\impl\r49-watchdog-verify.ps1 `
  -CaseDir F:\Claude\temp\r52-review2\attacks\X1b-forged-independence-shim `
  -Mode foreign-owner
# → exit 0 ; PASS / PASS（正面对照）
```

### A.2 记录字段

`matrix-round2.json` / `new-findings-round2.json` 每条记录含：
`id`、`layer`（verify|recheck）、`command`（完整命令行）、`exitCode`、`structural`、`claim`、`caseDir`、`shimMode`、`log`（逐条 finding 原文路径）。

### A.3 本轮新增/修改的文件（均在 `attacks/`）

| 文件 | 字节 | SHA256 |
|---|---|---|
| `attacks\run-matrix.ps1` | 7,274 | `F915B5526CF165153E084DDF545EF2EC926893965EB84C46AF6F4328A5458CAB` |
| `attacks\run-supplement.ps1` | 6,639 | `412728CBD62B738585EDE880F9556AAF0ECE8B9C1C239BE33AB74725CA05D939` |
| `attacks\run-shimmed-judge.ps1`（修） | 1,333 | `E874C5F181C3F55165D8A1D2BDC47F84DC57FD1011B61EEE2C40F98972464963` |
| `attacks\run-shimmed-judge-anchor.ps1`（修） | 1,182 | `0E9F73C066BAA2B1B6C8D15EE2360A89D40EDDD027D0ABA39F1147AA4703B18F` |
| `attacks\logs\matrix-round2.json`（**44 条**记录） | 43,623 | `8A37C65CEADFBA0380C186394D0AAEA5272D140B042B263E8778A3639DB36D8F` |
| `attacks\logs\matrix-round2-summary.txt` | 2,278 | `CD7AEA809D91109081A352081ACE808BF1AFA16DAB2B83406FEA69E588F55495` |
| `attacks\logs\new-findings-round2.json`（**8 条**记录 + ACL 快照） | 10,183 | `B43A60A71FFD5DB7324222C04D4A2F51DEA8CC1A5C227075A8B2547950E1BA30` |
| `attacks\logs\negative-tests-58.json` | 53,775 | `54074AF8228400F7C2B475D22C7AEAE1FDCF5B7380010AA895F1A096D11B92A5` |
| `attacks\logs\negative-tests-58.txt` | 10,641 | `0CB0261AB936AE07C0FF560539BE42438AE68B42AB248B327AB873725293BAD1` |

调用总数：**44（矩阵）+ 8（新探针）= 52 次判定器调用**，另加 58 例套件内部的 116 次调用。

---

## 附录 B：只读纪律自证

复核开始与结束时各算一次，`code/`、`results/`、`report/`、`evidence/` 全部一致（`===` 表示与开始时相同）：

| 文件 | 字节 | SHA256（开始 = 结束） |
|---|---|---|
| `code\r46-judge.ps1` | 16,872 | `BCEEE213…B8633` === |
| `code\r49-watchdog-recheck.ps1` | 58,187 | `1E6253B7…39C9D` === |
| `code\r49-watchdog-verify.ps1` | 91,897 | `B1276E1A…DE6B8` === |
| `code\r52-negative-tests.ps1` | 56,982 | `0C544C3A…D4F41` === |
| `code\wd-main.ps1` | 11,729 | `F6F1D379…10C34` === |
| `results\negative-tests-postfix.json` | 51,871 | `D0D1E06E…9F26` === |
| `results\negative-tests-prefix.json` | 54,202 | `2AA29A49…01B6C` === |
| `results\c02-negative-postfix.txt` | 10,100 | `DDBCC7BB…BAC7` === |
| `report\execution-report.md` | 11,481 | `1865B1BD…0AE4` === |
| `evidence\run.state.watchdog-verdict.json` | 14,899 | `2334EEC5…E59C` === |
| `evidence\kill-proof.json` | 139 | `B39F0973…23BBA` === |

- 本轮所有写入只在 `attacks\`（用例目录、日志、脚本）与本文件；
- `code\` 是通过 **junction + 硬链接**被使用的，内容未被复制、未被修改（哈希一致即证）；
- 未创建账户、未改 ACL/SACL、未建 `F:\DSH\DSH-DATA`、未推送、未执行 A0/A1；
- `F:\DSH` 全程未读取（所有路径都在 `F:\Claude\temp\r52-review2` 下，套件的 `%TEMP%` 由套件自身管理并在结束时清理）。

---

## 附录 C：一句话给负责人

**"修复确实发生了"**：R1/R2/R3/R4 的判据在我的攻击下都已改变结论，X1b 的 fail-closed 与正面对照的 PASS 都能一条命令复现；**"但认证链仍然可被认证物本身决定"**：翻一个 `normalClose`（X3）就能拿到 claim 双 PASS，独立性门禁的 ACL 一半仍是主体声明（X13），布尔类型不对称还会让两个判定器对同一份证据给出不同四态（X11/X14）。因此本轮可以接受"R1/R2/R3/R4/X1b/X7 已修"的结论，**不能接受**"58/58 + 0 分歧 ⇒ 判据有效 / L-2·L-3·L-4 已关闭"的推论。
