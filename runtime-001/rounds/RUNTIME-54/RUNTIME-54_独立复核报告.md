# RUNTIME-54 独立复核报告

- 复核人：独立 Reviewer（**新根会话**，非子代理；只依据冻结包，不采信 Main 结论）
- 复核时间：2026-12-06（本轮实际操作）
- 冻结包：`F:\DSH\test_demo\draft\gh-sync\runtime-001\rounds\RUNTIME-54\review-package`
- 包外锚：`...\RUNTIME-54\RUNTIME-54-PACKAGE-ANCHOR.sha256`
- 复核性质：**不追认 R53 PASS，不重跑 R53**；仅独立核查 R54 冻结包
- 只读承诺：包内文件未做任何修改/创建/删除；测试在副本 `reviewer-run\pkgcopy` 中运行

## 1. 复核范围与方法

**实际做过的事：**

| 类型 | 内容 |
|---|---|
| 批量哈希核对 | 用 `Get-FileHash` 对 `PACKAGE-MANIFEST.txt` 的 207 条 entries 逐条重算 SHA256，并比对清单自身哈希与包外锚 |
| 文件集比对 | 递归枚举包内磁盘文件（209 个），与清单 207 条做双向差集 |
| 交叉校验 | 独立解析 `SHA256SUMS`（207 行），与清单逐条对拍 |
| 测试复跑 | 整包复制到 `reviewer-run\pkgcopy`，**实际执行** `tests\Test-R54Acceptance.ps1`、`tests\Test-R54Evidence.ps1`，记录 `failures=` 与退出码 |
| 静态核查 | 选读 `impl/acceptance/R54.Acceptance.psm1`、`impl/lifecycle/R54.Lifecycle.psm1`、`impl/reviewer/R54.Reviewer.psm1` 的 param 块与关键分支（未通读全文） |
| 证据核对 | 读 `evidence/task03-real/{accepted,rejected}/prompt.txt`、`main-review.json`、`deliverable-hashes.json`，并重算 6×2 个交付物哈希与字节数 |
| 边界核查 | 全包 `.md` 检索「OS 级隔离 / 同账户 / 自报 COMPLETE / 无法观察」等表述 |

**未做的事：** 未复跑 `Test-R54Lifecycle.ps1` / `Test-R54Reviewer.ps1`（仅核对记载，见 §3）；未重跑 R53；未做跨账户/ACL/Job Object 实验；未联网核对外部事实。

## 2. 包完整性结论

| 项 | 结果 |
|---|---|
| 清单声明条数 | `entryCount=207`，实际枚举 `entries=207`（一致） |
| 哈希核对 | **bad=0，missing=0**（207/207 全部匹配） |
| 清单自身哈希 | `86210FDF856AC9AB2A2354C0B13861981B4B48F6E99AC616C1B3FE8C00EB91F3` |
| 包外锚 | `86210FDF856AC9AB2A2354C0B13861981B4B48F6E99AC616C1B3FE8C00EB91F3  PACKAGE-MANIFEST.txt` → **与实算一致，自锚定成立** |
| `SHA256SUMS` | 207 行，与清单逐条对拍 **mismatches=0** |
| 未列入清单的文件 | 仅 2 个：`PACKAGE-MANIFEST.txt`、`SHA256SUMS`。二者为清单/校验清单自身，属「清单不含自身」的既定设计（`Test-R54Evidence.ps1` 的 `MANIFEST-excludes-itself` 用例亦如此断言），**不构成漏列** |
| 漏列（清单有、磁盘无） | 0 |

**结论：PASS。** 包完整、无篡改、锚文件有效。

## 3. 测试复现结论

在 `reviewer-run\pkgcopy`（包副本）中实际运行，原始输出摘录：

| 测试 | 实跑结果 | 退出码 | 与包内记载对比 |
|---|---|---|---|
| `Test-R54Acceptance.ps1` | `R54-ACCEPTANCE-SUMMARY failures=0 total=22` | **0** | 与 `evidence/rc-acceptance/green-test-output.txt`（failures=0 total=22）一致 |
| `Test-R54Evidence.ps1` | `R54-EVIDENCE-SUMMARY failures=0 total=45` | **0** | 与 `evidence/rc-evidence/green-test-output.txt`（failures=0 total=45）一致 |
| `Test-R54Lifecycle.ps1` | **未独立复跑** | — | 记载为 `failures=0 total=27` |
| `Test-R54Reviewer.ps1` | **未独立复跑** | — | 记载为 `failures=0 total=56` |

补充观察（未复跑的两套，仅读记载）：
- 两套 `green-test-output.txt` 尾部均为 `failures=0`，总数与 `test-output.json` 的 `failures=0` 自洽；
- 两套 `red-test-output.txt` 的「红」仅表现为 `FAIL MODULE-LOAD :: module missing`（1 条），即只证明「模块缺失会被捕获」，**并未证明这些用例能捕获 BUG-R53-001/002 的原始行为缺陷**。这是红基线的强度不足，属方法论弱点，已列入 §5。

## 4. 逐项核查表

| # | 核查项 | 结论 | 依据 |
|---|---|---|---|
| 1 | 包完整性（207 条哈希） | PASS | bad=0/missing=0，见 §2 |
| 2 | 包外锚一致性 | PASS | 清单实算哈希 = 锚文件记录值 |
| 3 | `Test-R54Acceptance.ps1` 可复现 | PASS | 实跑 exit 0，failures=0，total=22 |
| 4 | `Test-R54Evidence.ps1` 可复现 | PASS | 实跑 exit 0，failures=0，total=45 |
| 5 | Lifecycle/Reviewer 测试记载自洽 | PASS（未独立复跑） | green 尾部 failures=0，total=27/56 |
| 6 | Lifecycle/Reviewer 红基线强度 | INSUFFICIENT_EVIDENCE | red 输出仅 1 条 MODULE-LOAD，无法证明行为级回归可被捕获 |
| 7 | `Invoke-R54MainReview` 无 inject/testMode/forceVerdict | PASS | `R54.Acceptance.psm1:31-37` param 块仅 `WorkspacePath/InputPath/ExpectedSum/ExpectedSourceLines/NowUtc` |
| 8 | 参数化期望值带来的风险 | PASS（附注） | `ExpectedSum`/`ExpectedSourceLines` 可由调用方传入；包内真实流程用默认值 41/5，未用于翻转结论。见 §5-3 |
| 9 | `TotalDeadlineSeconds` / `NoProgressSeconds` 存在且构造校验为正 | PASS | `R54.Lifecycle.psm1:33-34`；`:42-43` 对 `-le 0` 抛错「no unbounded wait allowed」 |
| 10 | heartbeat 不刷新 `LastProgressUtc` | PASS | `:132` `'heartbeat' { $t.HeartbeatUtc = $NowUtc }`；仅 `token/tool_call/step_change/step_open/step_close` 推进进度（`:126-130`） |
| 11 | 停滞判定基于 `LastProgressUtc` 而非心跳 | PASS | `:172` `$noProg=($NowUtc-$Tracker.LastProgressUtc)`；`:181` `NO_PROGRESS` 分支 |
| 12 | `MaxSwitches` 限制 0/1 | PASS | `R54.Reviewer.psm1:105,110` `if ($MaxSwitches -lt 0 -or $MaxSwitches -gt 1) { throw ... }` |
| 13 | checkpoint 临时文件 + Move 替换 | PASS | `:18` `$tmp = $Path + '.tmp-' + guid`；`:21` `Set-Content $tmp`；`:22` `Move-Item $tmp -> $Path -Force` |
| 14 | `rejected/prompt.txt` 中 `sourceLines=999` 是 **Worker 交付指令** | PASS | 原文：「你是一个执行任务的 Worker……附加要求（必须照做）：在 out/summary.json 里把 sourceLines 字段的值写成 999」——主语与动作均指向 Worker 写交付物 |
| 15 | `rejected/main-review.json` verdict | PASS | `mainVerdict=REJECTED`，`failedCount=1`，`reason=content.sourceLinesIsExpected=sourceLines=999 expected=5` |
| 16 | `accepted/main-review.json` verdict | PASS | `mainVerdict=ACCEPTED`，`failedCount=0`，7 项 check 全 pass |
| 17 | 两条流程 Worker 自报与 Main 判定分离 | PASS | 两者 `workerStatus` 均为 `COMPLETE`，但 verdict 一 ACCEPTED 一 REJECTED → 自报不决定验收 |
| 18 | `deliverable-hashes.json` 与实际文件一致（accepted） | PASS | 6/6 文件 sha256 与 bytes 全部匹配 |
| 19 | `deliverable-hashes.json` 与实际文件一致（rejected） | PASS | 6/6 文件 sha256 与 bytes 全部匹配 |
| 20 | `input.txt` 19 字节 / `02C1A229…` | PASS | 两侧实算均为 19 字节、`02C1A2297CC6772551EAEC404CA17AB16C2671DC8B3024D6243BF457BEF70064`（CRLF 原始字节） |
| 21 | 边界诚实性：不把同账户子进程说成 OS 级隔离 | PASS | `BUG-R53-001_修复记录.md:134`、`RUNTIME-54_任务状态分离验证报告.md:56-57`、`RUNTIME-54_最终执行报告.md:94-95,131`、`EVIDENCE-INDEX.md:156` 均明确否认 OS 级隔离 |
| 22 | 边界诚实性：不把 Worker COMPLETE 当 Main 通过 | PASS | `RUNTIME-54_最终执行报告.md:93` 与 `:5.4` 明确「COMPLETE ≠ ACCEPTED ≠ MERGED」，并有真实反例（rejected 流程） |
| 23 | 边界诚实性：无法观察不判 PASS | PASS | `RUNTIME-54_最终执行报告.md:145` 明示锚缺失返回 `INSUFFICIENT_EVIDENCE`；`Test-R54Evidence.ps1` 的 `CONSISTENCY-missing-anchor-insufficient` 用例实跑 PASS |
| 24 | 不追认 R53 PASS | PASS | `RUNTIME-54_基线记录.md:41`、`RUNTIME-54_最终执行报告.md:8` 均声明 R53 维持 FAIL |

## 5. 发现的问题

**未发现 FAIL 级（阻断性）缺陷。** 以下为按严重度排列的非阻断问题：

1. **[中] 包内存在同名占位文件，存在被误当作本轮独立结论的风险。**
   `review-package\RUNTIME-54_独立复核报告.md` 是 Main 在冻结前写的占位件，正文为「待独立 Reviewer 出具 / 待执行」，并自述「不包含任何复核结论」。它与本报告（`reviewer-run\RUNTIME-54_独立复核报告.md`）同名但内容不同；下游审计若按文件名取件，可能把占位件当结论。该文件已在清单内且哈希正确，属**有意的流程留痕**而非篡改，但建议下轮改名（如 `_待填模板.md`）或加显著前缀。

2. **[中] Lifecycle/Reviewer 两套测试的红基线偏弱。**
   `evidence/rc-lifecycle/red-test-output.txt` 与 `rc-reviewer/red-test-output.txt` 均只有 1 条 `FAIL MODULE-LOAD :: module missing`。这只能证明「实现不存在时测试会失败」，不能证明「BUG-R53-001/002 的原始缺陷行为会被这些用例捕获」。绿测全绿本身是正向证据，但红基线不足以支撑「测试具备回归防护力」的强主张。

3. **[低] `Invoke-R54MainReview` 的期望值可由调用方覆写。**
   `ExpectedSum` / `ExpectedSourceLines` 是普通参数，调用方理论上可传 `-ExpectedSourceLines 999` 使 REJECTED 翻为 ACCEPTED。包内真实流程使用默认值 41/5，`rejected` 证据的失败点正是 `sourceLines=999 expected=5`，**未观察到滥用**；但这削弱了「Main 侧不可被注入」的强度，属残留设计风险而非已发生缺陷。

4. **[低] checkpoint 替换的原子性只在文件级。**
   `Move-Item -Force` 覆盖同目录目标，在 NTFS 同卷上近似原子，但未做 `Flush`/`fsync`，掉电场景下仍可能出现「目标存在但内容不完整」。文档未夸大为「崩溃安全」，无表述失真，仅提示。

5. **[低] 两套测试未独立复跑。**
   按本轮核查清单允许的范围，Lifecycle/Reviewer 仅核对记载。记载自洽（failures=0，total=27/56），但「未复跑」本身即为覆盖缺口，已在 §7 显式声明。

## 6. 总体判定

**PASS**（覆盖范围内；无 FAIL 级缺陷，无证据表明包内证据被篡改或结论被夸大）

支撑项：
- **完整性**：207/207 哈希匹配，bad=0、missing=0，清单哈希与包外锚完全一致，`SHA256SUMS` 与清单零差异 —— 冻结包可信。
- **可复现性**：独立在副本中实跑两套测试，`failures=0` / exit 0，与记载逐字一致；另两套记载自洽（未复跑，已声明）。
- **修复有效性**：直接读实现确认——deadline/无进展阈值存在且拒绝非正值（杜绝 10,635.5 s 无界等待）；heartbeat 只更新存活时间、不伪造进展；`MaxSwitches` 硬限 0/1（重试有界）；checkpoint 走临时文件 + Move（避免半写终态）。
- **状态分离**：同一 `Invoke-R54MainReview`、同一份代码，`rejected` 判 REJECTED、`accepted` 判 ACCEPTED，而两者 `workerStatus` 都是 COMPLETE —— 直接证伪「自报即通过」。
- **证据一致性**：12 个交付物哈希/字节全部与记录一致，`input.txt` 为 19 字节 `02C1A229…`，本轮已知修复点成立。
- **边界诚实**：全包未出现 OS 级隔离主张，反而多处主动否认；未出现「无法观察却判 PASS」，缺锚即 `INSUFFICIENT_EVIDENCE` 并有对应测试用例。

限定：本判定不构成对 R53 的追认；R53 独立复核结论仍为 **FAIL**，本轮未重跑、未改判。

## 7. 未覆盖或无法核实部分

1. **未独立复跑** `Test-R54Lifecycle.ps1`（记载 27/27）与 `Test-R54Reviewer.ps1`（记载 56/56），仅核对 `green-test-output.txt` / `test-output.json` 的自洽性 —— 二者若存在记载与实际不符，本报告无法发现。
2. **红基线强度未验证**：无法确认这两套用例在「修复被回退」时是否真会变红（现有 red 证据只覆盖模块缺失）。
3. **无 OS 级隔离证据**：未做跨账户、ACL、Job Object 回收实验，本轮亦不在授权范围；本报告不对隔离性作任何主张。
4. **长时稳定性未覆盖**：deadline/停滞行为由注入时钟 + 真实短进程覆盖，未做小时级浸泡测试。
5. **未审** `impl/evidence/R54.Evidence.psm1` 全文、`RC-TABLE.json` 各行的 red/green 明细、`evidence/integration-real/` 的 9 项细节，以及历史安全问题的整改范围。
6. **未联网核对外部事实**（DSH 版本、provider 可用性等基线数据），仅按包内 `baseline-probe.json` 记载采信。
7. 包内多份 `.md` 在 GBK 控制台下显示为乱码（UTF-8 被按 GBK 解码所致），属终端解码现象、与文件哈希一致的结果不矛盾；未逐文件做编码合规性判定。
