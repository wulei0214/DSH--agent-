# RUNTIME-51 独立 Reviewer 复核报告

- 复核人：独立 Reviewer（对抗性复核，与实现者无关联）
- 复核时间：2026-12-04T21:59Z ~ 22:30Z（+08:00），时间盒内收口
- 基线：`2c020899c31d5a81e841ea8c44cce7f955527170` + R51 未提交工作区改动
- 权威运行：`evidence/a0-r49/20261204T135558Z-*`（8 用例，`allPassed=true`，`driverProblems=[]`）
- 只读约束：仅新建本报告与 `_r51_reviewer_progress.md`；未改动任何源码、证据、既有报告。
- 所有攻击均在 `%TEMP%` 下的证据**副本**上执行并清理，原始证据未被触碰。

---

## 0. 复核结论

| 项目 | 判定 | 依据 |
|---|---|---|
| Step 1 冻结哈希核对 | **7/7 一致**（承接，本轮复述） | 与 FREEZE.json 逐项 bytes+SHA256 相符 |
| **L-2** `heartbeatCount` 未对 `timeline.Count` | **已封** | 攻击 count=99 与 count=2 均 → 两判定器 `INSUFFICIENT_EVIDENCE` |
| **L-3** Job 成员集无外部独立基准 | **未封（部分缓解）** | A06（5→3 同步缩小）、A09（startUtc 全改同一假值）、内部/外部 startUtc 不一致 —— **三项均 PASS** |
| **L-4** 两判定器判定相反 | **部分已封，但出现新分叉** | A21、A24 已统一；**A18（`killedUtc=2030`）VERIFY=FAIL / RECHECK=PASS 仍分叉** |
| **L-5** 缺失 state 被当"不检查" | **已封** | 删 `run.state.json` → 两判定器 `INSUFFICIENT_EVIDENCE`；`events=[]`+`stageFinal=null` 同 |
| **D-01** WD-08 大小写敏感 `.Contains` | **已修** | 迁移到 `Invoke-WdLineageScan`（`r49-watchdog-test.ps1:719`）；`treeBeforeMembers` 现含 `PING.EXE`/`conhost.exe`，5 成员 `seenInPasses=3` |
| **D-03** WD-05 期望值跟随输出改 | **未修** | `RUNTIME-50_执行报告.md:265` 仅列缺陷表，无书面说明、未重做用例 |
| R49 遗留「WD-02 无外部快照」 | **已补** | WD-02 现有 `external-lineage-before-kill.json`（9 成员）与 `external-lineage-after-reclaim.json`（9 checks） |
| 我的攻击（16 组） | 12 组被正确拒绝，**4 组突破** | 见 §2 |
| **总判定** | **INSUFFICIENT_EVIDENCE** | 见 §4 |

**一句话**：R51 在 L-2/L-5/D-01 上整改到位，外部血缘快照补上了 R49 最关键的缺口，值得肯定；但 **L-3 仍未封，且两判定器在 A18 上出现新分叉**——意味着「Job 成员集整体替换/缩小后仍可自洽通过」，T-JOB-03 的"可被证明"仍存在未闭合的伪造通道。

---

## 1. 复核方法

### 1.1 读过的文件
- `evidence/a0-r50/20261204T132913Z/FREEZE.json`（承接 Step 1，7/7 一致）
- `evidence/a0-r49/r49-watchdog-summary-20261204T135558Z.json`（8/8，`driverProblems=[]`）
- `20261204T135558Z-WD-02-main-killed/` 全量：`external-lineage-before-kill.json`、`external-lineage-after-reclaim.json`、`kill-proof.json`、`run.state.json`、`run.state.main-verdict.json`、`run.state.watchdog-verdict.json`、`verify-*.json`
- `20261204T135558Z-WD-08-watchdog-killed/lost-proof.json`（D-01 验证）
- `impl/watchdog/r49-watchdog-verify.ps1`（52968 B）external lineage / main evidence / per-pid 相关段落
- `impl/watchdog/r49-watchdog-recheck.ps1`（28488 B）`I_main_evidence`（246–315）、`K_external_lineage`（397–490）、`M_state_reflects_outcome`（496–521）
- `impl/watchdog/r49-watchdog-test.ps1`（41885 B）lineage scan 调用点、D-01 注释段
- `07_identity/RUNTIME-50_执行报告.md`（§1 整改清单、§7 遗留缺陷清单）
- `07_identity/RUNTIME-51_A0管理员审批材料.md`

### 1.2 跑过的命令
- `r49-watchdog-verify.ps1 -CaseDir <副本>` 与 `r49-watchdog-recheck.ps1 -CaseDir <副本>` 成对执行，逐攻击记录双方 verdict
- 16 组篡改攻击（见 §2），全部在 `%TEMP%` 副本上完成
- 进程/文件清点：`Get-ChildItem`、`Select-String`

### 1.3 一处自我纠错（必须记录）
首次执行「删除 `external-lineage-after-reclaim.json`」时得到 `PASS`，与我预期不符。排查后发现**是我的攻击脚本 bug**：`prep` 块删除文件后，外层又无条件把内存中的 `$ext` 写回磁盘，文件实际并未删除。改为纯删除后复测，两判定器均正确判 `INSUFFICIENT_EVIDENCE`。
→ 结论：该项**判定器无缺陷**，是我的测试缺陷。原样记录，避免误导后续读者。

---

## 2. 攻击矩阵（16 组，全部实测）

| # | 攻击 | VERIFY | RECHECK | 结论 |
|---|---|---|---|---|
| 0 | BASELINE（未篡改） | PASS | PASS | 基线成立 |
| 1 | **L-2** `heartbeatCount=99`（timeline 仍 3） | INSUFFICIENT | INSUFFICIENT | **已封** |
| 2 | **L-2** `heartbeatCount=2`（timeline 仍 3） | INSUFFICIENT | INSUFFICIENT | **已封** |
| 3 | **L-5** 删除 `run.state.json` | INSUFFICIENT | INSUFFICIENT | **已封** |
| 4 | **L-5** `events=[]` + `stageFinal=null` | INSUFFICIENT | INSUFFICIENT | **已封** |
| 5 | **L-4/A21** `heartbeatCountAtKill=99` | FAIL | FAIL | **已封** |
| 6 | **L-4/A24** `mainJobMembership` 缺字段 | INSUFFICIENT | INSUFFICIENT | **已封** |
| 7 | **A11b** 伪装 `normalClose=true` + 删 kill-proof/ext | FAIL | FAIL | **已封**（R50 重点修复项确认有效） |
| 8 | **A18** `killedUtc=2030-01-01` | **FAIL** | **PASS** | **分叉，未封** |
| 9 | **EXT** 删 before 快照 | INSUFFICIENT | INSUFFICIENT | **已封** |
| 10 | **EXT** 删 after 快照 | INSUFFICIENT | INSUFFICIENT | **已封** |
| 11 | **EXT** after 宣称存活者 | FAIL | FAIL | **已封** |
| 12 | **L-3/A02** 成员集整体替换为不存在但自洽的 PID | FAIL | INSUFFICIENT | 部分封，但**两侧不一致** |
| 13 | **L-3/A06** 成员集 5→3 同步缩小（两文件同步） | **PASS** | **PASS** | **突破** |
| 14 | **L-3/A09** `startUtc` 全改写为同一假值 | **PASS** | **PASS** | **突破** |
| 15 | 内部 `startUtc` 与外部快照不一致 | **PASS** | **PASS** | **突破（新发现）** |

**被拒 12 组，突破 4 组。**

---

## 3. 关键突破项详述

### 3.1 L-3/A06 —— 成员集 5→3 同步缩小仍 PASS（**决定性**）

篡改内容：把 `jobPidsBefore` 从 5 个裁到 3 个（`6536,26836,20544`），同步裁剪 `pidsBeforeTriples`、`perPidGone`、`jobPidsBeforeCount=3`，并把 `mainJobMembership[0].jobPids` 一并改成同一 3 个（保持"两文件自洽"）。

判定器输出：
```
[PASS] reclaim_conditions :: before=NONEMPTY after=EMPTY alive=EMPTY terminate=True emptyObserved=True identity=True
[PASS] per_pid_gone      :: entries=3 pidsBefore=3 notGone=0 uncovered=0 identityBad=0
[PASS] external_lineage  :: extBefore=9 extAfterChecks=9 jobPidsCovered=3/3 extStillAlive=0 complete=True/True authoritative=True
VERIFY_VERDICT=PASS
RECHECK:
[PASS] K_external_lineage :: extMembers=9 jobPidsCovered=3/3 stillAlive=0
RECHECK_VERDICT=PASS
```

**问题**：外部血缘快照 `before` 明确记录了 **9 个成员**，而内部成员集被改成 3 个。判定器只检查 `jobPidsCovered = 3/3`（内部成员是否都被外部覆盖），**从不反向检查"外部观测到的 9 个成员是否都被内部成员集收录"**。因此同步缩小可以无痕通过。

对照 R50 报告第 169 行的自我声明：「WD-03 外部覆盖从旧实现的 4/10 提升到 **14 个成员**」——覆盖度确实提升了，但**判定器没有用这个提升后的覆盖度去做反向约束**。这是 L-3 未封的直接证据。

同一缺口的另一面（攻击 15）：把外部 `checks[*].startUtc` 改成与内部 `pidsBeforeTriples[*].startUtc` 完全不同的值，两判定器仍 PASS——说明**内外两侧的 startUtc 从未交叉比对**，PID 复用防护只在各自一侧内部自洽，无法抵御"整体伪造"。

### 3.2 L-3/A09 —— `startUtc` 全改同一假值仍 PASS

把 `pidsBeforeTriples[*].startUtc`、`perPidGone[*].startUtc`、`workers[*].triple.startUtc` 全部改写为 `2020-01-01T00:00:00.0000000Z`，两判定器 PASS。

实际情况中 5 个 worker 的 startUtc 各不相同（`13:56:15.3169980Z` / `16.4879210Z` / `16.5453570Z` / `16.5043880Z` / `16.5511020Z`）。全改同一值后，`Test-WdPidAliveExact` 的语义是"同 pid 且同 startUtc ⇒ 原进程仍活着"，伪造者只要保证内部一致即可通过。判定器未检查 startUtc 的**唯一性**或**与外部观测的一致性**。

### 3.3 L-4/A18 —— `killedUtc=2030` 两判定器分叉

把 `kill-proof.json` 的 `killedUtc` 改为 `2030-01-01T00:00:00.0000000Z`：
- `VERIFY = FAIL`（第一判定器有 `killPlausible`：不得晚于 now+60s）
- `RECHECK = PASS`（第二判定器无此上限检查）

这正是 L-4「交叉复核的一致性不总成立」的原样重现，只是从 A21/A24 换成了 A18。R50 修了 A21/A24 却漏了 A18 的对应项。

---

## 4. 总判定：INSUFFICIENT_EVIDENCE

**理由**：

1. **L-3 未封且是核心命题的软肋**。T-JOB-03 要证明"Worker 进程树可被证明已回收"。当前证明链的权威来源是 Job 成员集，而成员集可以被**同步缩小**（A06）或**整体替换**（A02 部分）后自洽通过。外部血缘快照本应是独立基准，但判定器只做单向覆盖检查（内部 ⊆ 外部），不做双向（外部 ⊆ 内部），因此这个基准没有被真正用于交叉验证。
2. **两侧判定器在 A18 上分叉**，说明"两个独立实现互相印证"这一方法论在当前版本仍不成立；凡两侧不一致的项，都无法用"一致即可信"来推断。
3. 已封项（L-2/L-5/D-01/A11b）整改确实有效，WD-02 外部快照也确实补上了 R49 缺口，但这些不改变上述两点。

**为什么不给 FAIL**：现有权威证据 `20261204T135558Z` 本身是真实的（未被篡改），L-3 暴露的是"伪造通道未封"，而非"现有证据是伪造的"。按四态语义，这属于"决定性观测不足以排除替代解释"，故为 `INSUFFICIENT_EVIDENCE` 而非 `FAIL`。

**T-JOB-03 是否可判 PASS**：**不可**（在补齐 L-3 反向校验与 A18 一致性之前）。若仅把命题限定为"未篡改的实际运行中 Worker 树已回收"，现有证据支持 PASS；但作为"可被证明"的通用命题，L-3 使其无法成立。

---

## 5. 不确定项与限制

1. **A02 两侧不一致（FAIL vs INSUFFICIENT）** 我未深究是哪条规则差异导致，属 L-4 的又一实例，未计入 4 组突破但应一并修。
2. **L-6（种子缺口 / WMI 派生进程不可见）** 本轮未复测。R50 已自证 `SEED_GAP_CONFIRMED=True`，若成立，则"回收"命题在"含 WMI 派生后代"的解释下不可达。这是比 L-3 更根本的限制，但超出本轮时间盒。
3. **A18 的 `killPlausible` 阈值（now+60s / 末次心跳+600s）** 未验证其取值合理性，仅验证了存在性。
4. 仅复核 `20261204T135558Z` 单轮运行；未做第二轮独立重跑交叉验证（R49 是两轮，R51 目前只见一轮）。
5. `r50-negative-tests.ps1`（23305 B）未执行，其 N18/N19（L-2）等用例的实际结果未独立确认，我只用自建攻击复现。

---

## 6. 建议

| 优先级 | 项 | 修法 |
|---|---|---|
| **P0** | L-3 反向覆盖校验 | 外部 `before.members` 的每个 pid 必须出现在内部 `jobPidsBefore` 中，缺失即 FAIL（当前只查 `jobPidsCovered=n/n`） |
| **P0** | 内外 startUtc 交叉比对 | 同一 pid 在内部 triples 与外部 members 的 `startUtc` 必须一致，不一致即 FAIL |
| **P0** | A18 一致性 | `recheck` 补 `killPlausible`（≤ now+60s、≤ 末次心跳+600s、≥ 首个心跳） |
| P1 | startUtc 唯一性 | 同一用例内 `pidsBeforeTriples[*].startUtc` 不得重复 |
| P1 | A02 分叉归因 | 查明两侧规则差异并统一 |
| P2 | D-03 | 为 WD-05 期望值变更补书面说明，或重做用例 |
| P2 | 第二轮独立重跑 | 复核结论应基于 ≥2 轮 |

---

*本报告为只读复核产物。攻击均在 `%TEMP%` 副本执行并已清理；`evidence/` 与 `impl/` 未被修改。*
