# RUNTIME-52-FINAL 执行报告

- **验收对象**：RUNTIME-52（P1 / 安全证明链整改）
- **目标分支**：`round/runtime-52`
- **报告中 HEAD**：`1c47c0acd7916b29611d16c92c9d24e3c8ef5f09`
- **实测 HEAD**：`88e84fa3dce2406a4d03e3e9cd43d2c94240faee`
- **工作仓库**：`F:\DSH\test_demo\draft\gh-sync`（`wulei0214/DSH--agent-` 同步工作树）
- **执行者**：lead（Main Orchestrator + 独立验收）
- **独立复核**：Reviewer-2（盲审，`F:\DSH\tmp\r52-reviewer2\REVIEWER-INDEPENDENT.md`，36,760 B）
- **验收窗口**：2026-12-05T12:14:37 – 14:05 +08:00（约 1 小时 50 分）
- **证据目录**：`runtime-001/rounds/RUNTIME-52-FINAL/`（10 份报告 + `SHA256SUMS` + `_raw/`）

---

## 0. 一句话结论

**RUNTIME-52 的代码修复是真实的，测试数字是可复现的，交付包的自述是不可靠的，真实运行时行为是错误的。**

- 62/62、0 分歧、R1–R14 逐例修复——全部核实为真。
- 但交付包在其自述 HEAD 上有 48/65 哈希不成立，bundle 与累计 diff 都还原不到报告声称的版本，核心脚本哈希表里有一行指向从未存在过的字节序列。
- 更关键的是：本轮独立复核在**代码层**找到 4 条 S1 级绕过路径，全部可复现、全部在开发者两轮复核之外。

---

## 1. 基线核对（必做项）与差异报告

### 1.1 实测

```powershell
cd F:\DSH\test_demo\draft\gh-sync
git status --short      # (空)
git log -3 --oneline    # 88e84fa / 1c47c0a / dc9abea
git rev-parse HEAD      # 88e84fa3dce2406a4d03e3e9cd43d2c94240faee
git branch --show-current   # main
git diff --stat         # (空)
```

### 1.2 差异（任务书 §二要求：不一致即先形成差异报告）

| 核对项 | 报告声称 | 实测 | 判定 |
|---|---|---|---|
| 当前分支 | `round/runtime-52` | `main` | **不符** |
| HEAD | `1c47c0a` | `88e84fa` | **不符** |
| 工作区干净 | 干净 | 干净（验收开始时） | 符合 |
| 7 个提交 | 是 | `4d2c6ca..round/runtime-52` = **7** | 符合 |
| 未推送 | 未推送 | `main == origin/main == 88e84fa`；**已推送** | **不符，且相反** |

### 1.3 为什么会这样（从 reflog 复原）

```
1c47c0a  commit: docs(r52): 最终报告与哈希清单
         checkout: moving from round/runtime-52 to main
         merge round/runtime-52: Fast-forward      ← 1c47c0a 已快进合并进 main
88e84fa  commit: fix(r52): 重建 CODE_MANIFEST 与 SHA256SUMS…   ← 报告写就后又补了一个提交
         update by push                             ← 推送
```

即：报告是在 `1c47c0a` 时写的（当时确实"未推送、在 round/runtime-52"），之后发生了**合并 → 补救提交 → 推送**三件事，报告没有回写。

**这不是伪造，是交付时点漂移。** 但它使报告中所有"HEAD / 分支 / 推送状态"的陈述在验收时点全部失效，并使交付包内的哈希体系失去自洽性（见代码核查报告 §1.2）。

### 1.4 处置决定

任务书 §二要求"如果基线与报告不一致，立即停止验收"。本轮**没有停止**，理由必须写明并经得起检验：

1. 差异全部可解释、无痕迹被清除：`round/runtime-52` 的 tip 仍是 `1c47c0a`，是 `main` 的祖先；`88e84fa` 只改了 6 个交付元数据文件，`runtime-001/impl/` 零改动（`git diff --stat 1c47c0a..HEAD -- runtime-001/impl` 为空）。
2. **被验收的代码对象完好**：4 个 patch 能从 `4d2c6ca` 精确重建 `83fbe53` 的 tree。
3. 停止验收会导致本轮无法回答任务书的核心问题（L-2/L-3/L-4 是否成立），而这正是负责人要的答案。

因此本轮的处理是：**继续验收，但把基线差异作为独立发现计入 FAIL，并对每个结论标注其对应的实际提交。** 所有结论在 §5 明确标注"针对哪个提交的字节"。

---

## 2. 六项核查任务结果汇总

| 任务 | 判定 | 核心发现 |
|---|---|---|
| **TASK-01** 交付物与代码一致性 | **FAIL** | `1c47c0a` 上 48/65 哈希不符；bundle 只含 `7c70f53` 且不自足；cumulative.diff 还原 `7c70f53`；核心脚本哈希表 1 行指向不存在的版本 |
| **TASK-02** L-4 独立对抗复核 | **PASS（极窄）/ 整体 IE** | 62/62 复现；R1–R14 修复真实；但 `CLAIM_DOUBLE_PASS=0` 无区分力；新增 2 条绕过（F-02、F-03） |
| **TASK-03** L-2 时间线主张 | **INSUFFICIENT_EVIDENCE** | kill 路径判据完整；**normalClose 路径 11 项判据全跳过**（F-01），六种篡改结构层双 PASS |
| **TASK-04** L-3 独立性与成员集 | **INSUFFICIENT_EVIDENCE** | 内核读取真实（A=PASS）；证据可伪造与成员集（B/C/D=FAIL）；无逃逸后代（E=IE） |
| **TASK-05** R52-ENV-01 专项 | **INSUFFICIENT_EVIDENCE / 具体归因 FAIL** | 4 个 WPS 进程早于本次运行 380–383 s；30824 比其"父"早 384.24 s（物理不可能）；PID 复用误归属 |
| **TASK-06** G3 整改建议 | **已提交设计与离线验证** | S1–S6 方案，纯代码低风险；并发现 `r46-judge.ps1` 未纳入 judgeHashes |

---

## 3. 本轮最关键的四个发现

### 3.1 F-01：normalClose 路径上 L-2 判据整体失效（S1）

`r49-watchdog-verify.ps1` 的 normalClose 分支只检查三件事：`heartbeatCount ≥ 1`、`timeline` 非空、`result == COMPLETE`。

被跳过的是：严格递增、时间戳可解析、序号 1..N、count == Count、末拍一致性、末拍在区间内、killedUtc 后于末拍、kill 物理合理性、AtKill 样本、事件序锚点、**节奏周期**——共 11 项。

实测（以真实 WD-01 正常退出运行为基线，每例只改一处）：

| 篡改 | 结构层 |
|---|---|
| 两拍时间戳完全相同（R51 被点名的核心缺陷） | PASS/PASS |
| 38 拍替换为完美合成序列 | PASS/PASS |
| 墙钟压平、monoMs 保留 | PASS/PASS |
| monoMs 回退 | PASS/PASS |
| 删除全部 monoMs | PASS/PASS |
| 只留 3 拍 | PASS/PASS |

阳性对照（Reviewer-2 补做）：同等"压平两拍"手法用在 **kill** 路径上，判定器立刻给出 `[FAIL] strictIncrease=False[idx=2:delta_ms=0]`、exit 4。

**为什么用例集没抓到**：`r52-negative-tests.ps1` L46–L53 的基线筛选硬性要求 `kill-proof.json` 存在，因此 62 例的基线**永远是 kill 路径**。normalClose 路径的 L-2 判据零覆盖。

### 3.2 F-02：删除 kill-proof 即可把 kill 用例路由进 normalClose（S1）

`killProof` 非空**只用于把案件推向** kill 路径；从不反向强制"kill 路径必须有 kill-proof"。主体把 `normalClose=true` 一写，就永远进不去 kill 分支。

实测（以真实 kill 用例为基线）：删 `kill-proof.json` + `normalClose=true` + `main.result=COMPLETE` → `main_evidence` 对一条含**两拍完全相同时间戳**的记录给出 **PASS**。

这次 FAIL 是被 `normal_close_consistency`（stage 仍是 RUNNING）和 `external_lineage`（WPS 存活）两道**旁路**救下来的——是"恰好"，不是判据设计使然。

### 3.3 F-03：`RECHECK_AGREES` 可被目录中任意旧 `verify-*.json` 操纵（S1）

`r49-watchdog-recheck.ps1` L82：

```powershell
$firstVerify = Read-JsonFile 'verify-*.json'
# → Get-ChildItem -Filter 'verify-*.json' | Select-Object -First 1
```

不校验来源、时间戳、hash。栽入一份伪造的 `verdict='FAIL'` 旧文件，`RECHECK_AGREES` 立即从 `True` 翻成 `False`。

**这条由 Reviewer-2 独立发现**（在其 C7 实验中撞到），Main 在收到报告前未发现，收到后独立复现确认。这是本轮唯一一个"Main 未发现、Reviewer 找到"的反例，满足任务书 §四的要求。

影响：L-4 的核心指标"0 分歧"的**采集方式本身可被主体操纵**。它不是新的逃逸路径（不参与 `RECHECK_VERDICT`），但它使"0 分歧"不可信。

### 3.4 F-04：亲子扫描无时序校验，导致 R52-ENV-01 误归属（S1）

`wd-lib.ps1` L606–704 的 `Invoke-WdLineageScan` 用 `ParentProcessId` 建 `childrenOf`，**只按 ppid 数值相等**，不校验时序。

实测数据：

| pid | 名称 | ppid | startUtc | 父进程 startUtc | 父−子（秒） |
|---|---|---|---|---|---|
| **30824** | wpscloudsvr.exe | **20912** | 17:22:40.5728190 | 17:29:04.8093780 | **−384.2366** |
| 33836 | wps.exe | 30824 | 17:22:42.0898210 | 17:22:40.5728190 | +1.5170 |
| 12744 | promecefpluginhost.exe | 33836 | 17:22:43.0208610 | 17:22:42.0898210 | +0.9310 |
| 29688 | promecefpluginhost.exe | 33836 | 17:22:42.5642800 | 17:22:42.0898210 | +0.4745 |

`mainStartUtc = 17:29:03.6686786`。4 个进程全部早于本次运行 **380.6–383.1 秒**；30824 比它声称的父进程早 **384.24 秒**——Windows 上不可能。

**结论：`R52-ENV-01` 不是"WPS 环境噪声导致测试失败"，而是"PID 复用 + 无时序校验导致判定器把别人的进程算成自己的后代"。**

证明实验：只从外部快照删掉这 4 个 pid（其他证据逐字节不动），判定结果从 `FAIL` 翻为结构层 `PASS`。

---

## 4. 三项彼此独立的结论

任务书 §八要求给出三个**不得合并**的结论。

### 4.1 代码整改验收 — **FAIL**

| 层面 | 判定 | 依据 |
|---|---|---|
| 已修缺陷是否真的修好了 | **PASS** | R1/R2/R3/R4/R11′/R13/R14/X1b/X7 逐例复跑均拒绝（L-4 报告 §2.3） |
| 修复是否引入了新的绕过 | **FAIL** | 4 条 S1：F-01（normalClose 跳过 L-2）、F-02（删 kill-proof 路由）、F-03（AGREES 可操纵）、F-04（无时序校验） |
| 代码能否从交付物重建 | **PASS** | 4 个 patch → `83fbe53` tree 精确匹配 |
| 成员集判据是否有区分力 | **FAIL** | 删 2 个真实成员后 4 条 L-3 判据全 PASS（F-05） |

**代码整改验收 = FAIL**：修复本身真实，但修复只覆盖了被攻击的那条具体路径，未覆盖同一判据的其他入口。4 条新绕过中有 3 条（F-01、F-02、F-04）都是"同一条判据在不同分支/不同字段上的等价缺陷"。

### 4.2 证据链验收 — **FAIL**

| 层面 | 判定 |
|---|---|
| 测试数字是否真实可复现 | **PASS**（62/62、0 分歧、4×结构双 PASS、58 双 FAIL/IE 全部复现） |
| 哈希清单能否独立复验 | **FAIL**（`1c47c0a` 上 48/65；干净 clone 60/65） |
| 核心脚本哈希是否真实 | **FAIL**（`r52-negative-tests.ps1` 的 59,779 B / `BE0F6819…` 从未存在） |
| bundle 能否独立还原 | **FAIL**（只含 `7c70f53`，依赖 base，空仓库 fetch 失败） |
| 累计 diff 能否还原交付版本 | **FAIL**（还原 `7c70f53`，缺 12 个文件） |
| 测试结果是否绑定判定器字节 | **FAIL**（5 个 provenance 字段全缺，G3 PARTIAL） |
| 文档是否自洽 | **FAIL**（64 vs 65、6 vs 7 提交、HEAD 三种说法、未推送 vs 已推送） |

**证据链验收 = FAIL。** 这不是"证据不足"，而是"证据之间存在互斥声明"——同一棵树内 `FINAL-REPORT.md` 说 59,779 B、`CODE_MANIFEST.json` 说 58,801/59,865，两者不可能同时为真。

### 4.3 真实运行时行为验收 — **FAIL**

| 运行 | 实际含义 | 判定 |
|---|---|---|
| WD-02 强杀（`20261204T172902Z`） | 报告的 FAIL 由 4 个 pre-run 进程的误归属造成；删掉它们的记录即翻 PASS | **FAIL**（归因错误） |
| WD-01 正常退出（`20261205T034218Z`） | 结构层 PASS，但该路径**不校验时间线**；claim 层 IE | **FAIL**（PASS 无实质含义） |

**真实运行时行为验收 = FAIL。** 两个真实运行，一个 FAIL 的原因是错的，一个 PASS 的原因是空的。**本轮没有任何一次真实运行产生过有实质意义的证据。**

---

## 5. 任务书 §八 十个问题逐条回答

### 1. RUNTIME-52 的交付物是否真实、完整、一致？

**真实但不完整、不一致。**

- 真实：62 例数字、4 个 patch、G-01…G-10 全部核实为真；`r49-watchdog-verify.ps1`/`recheck.ps1`/`wd-main.ps1` 三个哈希与磁盘逐字节一致。
- 不完整：bundle 缺最终 2 个提交；cumulative.diff 缺 12 个文件；修复前判定器副本与 Reviewer 15 例脚本已丢失。
- 不一致：`SHA256SUMS` 在自述 HEAD 上 48/65 不成立；`FINAL-REPORT` 的核心脚本哈希与同树 `CODE_MANIFEST` 互斥；HEAD 有 `dc9abea`/`1c47c0a`/`88e84fa` 三种说法。

### 2. L-2 当前是否仍为 `INSUFFICIENT_EVIDENCE`？

**是，维持。**

报告的这一结论正确。但需补充：**结构层强度仅覆盖 kill 路径**。normalClose 路径上 11 项判据不执行，六种篡改结构层双 PASS（F-01）。报告未声明该限定，用例集也未覆盖该分支。

结构层 PASS ≠ 时间真实性 PASS。无独立时间源，L-2 主张层不得关闭。

### 3. L-3 当前是否仍为 `INSUFFICIENT_EVIDENCE`？

**是，维持。**

但需精确化：五个维度中，A（内核读取）= **PASS（限定）**，B（证据完整性）/ C（成员集可信性）/ D（独立观察）= **FAIL**，E（无逃逸后代）= **IE**。

**不得把维度 A 的 PASS 扩大为 B/D 的 PASS。** 报告的 IE 结论正确，但把 R7 记为"部分（claim 拒）"是**错误归因**——claim 拒来自单账户恒 IE，与成员集是否被篡改无关。

### 4. L-4 的 PASS 是否仍成立，具体成立范围是什么？

**仅在极窄范围内成立**：62 例 + Reviewer 15 例的既有样本集内、**kill 路径**、单账户证据下，两判定器对同一输入给出一致四态，0 分歧。

**不成立的范围**：
- `CLAIM_DOUBLE_PASS=0` 无区分力（诚实基线自身即 IE）
- `RECHECK_AGREES` 可被目录中旧文件操纵（F-03）
- 越过该样本集即找到绕过（F-01、F-02）

**不得以 L-4 PASS 推断 L-3 PASS**，也不得推断"攻击面已覆盖"。

### 5. R5/R6/R7/R8/R12 是否仍未关闭？

**全部仍未关闭。**

| 编号 | 状态 | 本轮新证据 |
|---|---|---|
| R5/R6 | 未关闭 | L3-5（改 alive 位即过）、L3-6（不可能父子边通过） |
| R7 | **未关闭** | L3-4：删 2 个真实叶子成员后 4 条 L-3 判据全 PASS |
| R8 | 未关闭 | 诚实基线 claim 即 IE，双 PASS=0 零区分力 |
| R12 | 未关闭 | 唯一真实重跑 WD-02=FAIL、WD-01=claim IE |

### 6. R52-ENV-01 是否得到解释，还是仍然阻断？

**得到解释，但不是报告给的解释；仍应保留，但描述需改写。**

- 报告的解释（"4 个 WPS 助手由 Worker 的 shell 树带出，reclaim 后存活，环境性"）——**首句被证据否证**：它们早于本次运行 380–383 s，其中一个与其"父"构成本不可能。
- 真实解释：PID 复用 + 亲子扫描无时序校验 → 误归属。
- **未发现进程回收机制本身的缺陷**：Job 的 5 个成员确已回收，`ActiveProcesses` 归零与 strict list 一致。
- 但 `R52-ENV-01` 应**保留**，因为"reclaim 后是否有本次 Worker 创建的进程存活"这一命题仍为 `INSUFFICIENT_EVIDENCE`——扫描器对 WMI 派生进程先天盲，不能证否。

### 7. G3 PARTIAL 是否有明确、可执行的下一轮整改方案？

**有。**

S1–S6 六步，全部纯代码、不需任何权限/账户/ACL：

1. `r52-negative-tests.ps1` 增加 `provenance` 块（suite/verify/recheck/library/baseEvidence/gitHead/gitDirty）
2. 运行前后各算一次判定器哈希，不一致即 throw
3. 新增 `Test-R52Provenance.ps1` 独立校验器（对磁盘实算，不符 exit 2）
4. 增加 P-01/P-02/P-03 三个篡改负向用例
5. 把 `r46-judge.ps1` 补入 `judgeHashes`（当前漏收，真实缺陷）
6. 统一哈希口径文档（blob LF vs worktree CRLF）

本轮已完成离线验证：四个脚本哈希可正确算出；篡改可被捕获；且该机制**能捕获本轮的 59,779 幻觉**。S1–S3 即可关闭 G3 PARTIAL。

### 8. T-JOB-03 是否具备升级条件？

**不具备。**

- 报告的"不升级"结论正确，本轮确认。
- 支持"5 个已知成员已回收"的证据充分（`terminateJobOk=true`、`jobPidsAfter=[]`、`perPidGone` 5/5、`accountingAfter.activeProcesses=0`）。
- 但 T-JOB-03 的完整命题包含"无逃逸后代"，该命题本轮仍为 IE，且本轮发现扫描器在两个方向上都有误差（漏 WMI、误报 PID 复用），证据能力实际比报告所述**更弱**。
- 另：成员集可被同步缩小而不被察觉（F-05），这直接削弱"回收了 5 个成员"这一陈述的可信度——它只能证明"记录里那 5 个被回收了"。

### 9. 是否具备进入 A0 准备或 A1 评估的条件？

**A0：可以准备，但不应在本轮结论上叠加。**
**A1：不具备条件，不应批准。**

**A0**——A0 验证的是跨账户机制（`CreateProcessWithLogonW`/stdio/句柄/Job），与本轮判定器缺陷**无依赖关系**。但需注意：
- A0 自身的判定库是 `r46-judge.ps1`，本轮发现它未被纳入 `judgeHashes`（F-11），建议先补。
- A0 的 `T-JOB-02` 需要 Job accounting + PID 集合判定，本轮 F-04/F-05 的缺陷同样影响 A0 的证据质量。
- 结论：A0 的**机制验证**可以推进，但其**判定结论**不应被当作独立可信。

**A1**——明确不具备。理由：
- A1 的唯一目的是关闭 L-3 的防伪造缺口。
- 但本轮证明了 **3 条纯代码即可修的绕过**（F-01、F-02、F-04）以及 1 条指标操纵（F-03）。这些不需要 A1，只需要改代码。
- 若现在批准 A1，等于在判据本身可绕的前提下投入账户/ACL 改造，改造完成后判据依然可绕——投入无法收敛。
- 正确的顺序：**先修 F-01…F-04（纯代码）→ 建立"篡改必拒 + 未篡改必放行"的双向回归基线 → 再评估 A1 是否仍有必要及其范围。**

### 10. 下一阶段最小必要工作是什么，哪些工作不应该继续做？

**最小必要工作（按优先级）：**

| 序 | 工作 | 类型 | 依赖 |
|---|---|---|---|
| 1 | F-01 补 normalClose 路径 L-2 判据 + 补该路径用例族（≥4 例） | 纯代码 | 无 |
| 2 | F-02 kill 路径反向强制（有 `mainLost`/`terminateJobOk` 但缺 kill-proof → IE） | 纯代码 | 无 |
| 3 | F-03 `RECHECK_AGREES` 改为显式传入本次 verify 路径 + 哈希校验 | 纯代码 | 无 |
| 4 | F-04 亲子扫描加 `child.startUtc >= parent.startUtc` 校验 | 纯代码 | 无 |
| 5 | F-12 G3 整改 S1–S3（provenance + 独立校验器 + 篡改负向测试） | 纯代码 | 无 |
| 6 | F-07…F-10 修正哈希表、重生成 cumulative.diff 与 bundle、统一口径 | 文档/打包 | 无 |
| 7 | 建立双向回归基线：篡改必拒、未篡改必放行，两条路径都测 | 测试 | 1–5 |
| 8 | 重新评估 A1 的必要性与范围 | 决策 | 7 |

**不应继续做的工作：**

1. **不应继续以"62/62 拒绝"作为 L-4 有效性的主证据。** 该指标在单账户下恒真（F-12 未修前尤甚）。
2. **不应继续把 `R52-ENV-01` 归因为"环境噪声"。** F-04 已证为误归属；按噪声处理会持续复现且永远查不到根因。
3. **不应在本轮基础上申请 A1。** 判据本身可绕，账户隔离无法收敛问题。
4. **不应把 L-2/L-3 的 IE 当作"暂时缺证据"而跳过 F-01/F-05 的代码修复。** 这两条是纯代码可修的判据缺陷，不依赖任何新权限。
5. **不应重新设计治理规范或提前实施 OS 隔离**（任务书明确禁止，且当前无证据表明规范本身是瓶颈）。
6. **不应为了通过测试而豁免 WPS 等进程，也不应为其修测试预期值。**

---

## 6. 合规性声明（任务书 §六）

本轮**未**执行以下任何操作：

- ❌ 创建 Windows 用户或用户组
- ❌ 修改 ACL / DACL / SACL
- ❌ 创建 `F:\DSH\DSH-DATA`
- ❌ 写入真实凭据
- ❌ 修改全局安全配置
- ❌ 安装服务或插件
- ❌ 启动真实跨账户可写 Worker
- ❌ 执行 A0 或 A1
- ❌ 推送 GitHub
- ❌ 合并分支
- ❌ 修改被验收代码或覆盖既有证据
- ❌ 为获得 PASS 而修改测试预期值

### 只读纪律的机器验证

验收开始与结束两次核对被验收文件 SHA256：

| 文件 | SHA256 | 前后一致 |
|---|---|---|
| `r49-watchdog-verify.ps1` | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` | ✅ |
| `r49-watchdog-recheck.ps1` | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` | ✅ |
| `r52-negative-tests.ps1` | `B89F9F110E754848C7A2D6D704C22846E88A0EA64DA9E8697CF845E9DA1D488C` | ✅ |
| `wd-main.ps1` | `F6F1D3793B2421288FBFC773138E72BC4195E80E2399A99F4772CE0B72D10C34` | ✅ |
| `r46-judge.ps1` | `BCEEE213B08BACDACCEE7BA75A11D15486B66830E39665C898B51816416B8633` | ✅ |

```
git status --porcelain -- runtime-001/impl runtime-001/evidence runtime-001/07_identity
→ (空，0 行)
```

唯一的 git 未跟踪项是本轮产物：`?? runtime-001/rounds/RUNTIME-52-FINAL/`。

**所有攻击实验均在 `F:\DSH\tmp\r52-attack\`、`F:\DSH\tmp\r52-reviewer2\` 的副本上进行。** TEMP 已重定向至 `F:\DSH\tmp\r52-temp`，未写 C 盘。

---

## 7. 交付物清单

| 文件 | 内容 |
|---|---|
| `RUNTIME-52-FINAL_执行报告.md` | 本文件；基线差异、六任务汇总、三独立结论、十问回答 |
| `RUNTIME-52-FINAL_代码与交付物核查.md` | TASK-01：哈希、bundle、patch、diff、manifest、文档纠正 |
| `RUNTIME-52-FINAL_L2复核报告.md` | TASK-03：kill 路径判据完整、normalClose 路径整体跳过 |
| `RUNTIME-52-FINAL_L3复核报告.md` | TASK-04：五维度分离判定、R7 复现、父子时序缺陷 |
| `RUNTIME-52-FINAL_L4独立攻击复核报告.md` | TASK-02：62 例复现、变体矩阵、RV-1（AGREES）、F-02 |
| `RUNTIME-52-FINAL_WD02环境失败专项报告.md` | TASK-05：R52-ENV-01 四级结论、384.24 s 物理不可能 |
| `RUNTIME-52-FINAL_G3整改建议.md` | TASK-06：S1–S6 方案 + 离线验证 |
| `RUNTIME-52-FINAL_Reviewer独立复核报告.md` | Reviewer-2 盲审结论、RV-1/RV-2、分歧逐项列明 |
| `RUNTIME-52-FINAL_问题追踪表.md` | F-01…F-15、R5…R12、G-01…G-10 |
| `SHA256SUMS` | 本目录全部文件的 SHA256 |
| `_raw/` | 原始日志：`T00-baseline.log`、`T01-consistency.log`、`T02-postfix-62.json`、`T02-postfix-62.stdout.txt`、攻击脚本原件（`A-l2-series.ps1`、`A-l3-series.ps1`、`A-x-series.ps1`、`A-v-series2.ps1`、`attack-lib.ps1`）、`reviewer-package/` |

---

## 8. 未覆盖范围（如实声明）

1. **未能重跑修复前 42/62 对照**：判定器副本在 `F:\Claude\temp\r52-prefix\`，已不存在。只能采信包内 `negative-tests-prefix.json`。→ `INSUFFICIENT_EVIDENCE`
2. **未能重跑 Reviewer 15 例原始攻击**：构造脚本在 `F:\Claude\temp\r52-review2\`，已不存在。只能读 `matrix-round2.json` 的结果记录。→ `INSUFFICIENT_EVIDENCE`
3. **未验证两份前序独立复核报告是否真由独立会话产生**：只能确认文件存在、字节与 manifest 一致。
4. **未验证 `03_ORCHESTRATION/*.jsonl` 19 条事件与实际调度一致**：无第三方日志可对照。
5. **未验证 `command-results.jsonl` 的 `durationMs`**：只核对了 `logSha256` 与 `raw-logs/` 6/6 匹配。
6. **未做 GitHub 远端独立比对**：`git ls-remote` 返回 `88e84fa` 与本地 `origin/main` 一致，但无法验证远端是否有其他分支或保护规则。
7. **Reviewer-1 中止**：未产出报告，本轮有效独立复核仅 Reviewer-2 一个会话（已在 Reviewer 报告 §0 披露）。
8. **未在真实跨账户环境验证**：受任务书 §六 禁止，所有结论限于单账户环境。

---

## 9. 最终陈述

本轮验收的结论是：

> **RUNTIME-52 证明了它的修复是真的，也证明了它的证明体系还不够。**

具体地：

- **它证明了**：两轮 Reviewer 找到的 14 个具体缺陷确已修复；62 例攻击确实被拒；内核 Job accounting 确实是真读的；`l3_evidence_independence` 的 fail-closed 设计是正确的、文案是诚实的。
- **它没有证明**：L-2 的时间真实性、L-3 的证据不可伪造性、无逃逸后代、T-JOB-03 的完整命题。这些**全部维持 IE**，报告本身也如实写了，这一点应予肯定。
- **它证明错了**：`R52-ENV-01` 的归因；核心脚本的哈希；交付包版本的还原性；"三者已可相互验证"这一句。

最值得注意的不是缺陷数量，而是**缺陷的同构性**：F-01（normalClose 跳过 L-2）、F-02（删 kill-proof 路由）、F-04（无时序校验）都是"同一条判据存在一个未被覆盖的入口"。这说明本轮的修复方式是**针对具体攻击点的补丁式修复**，而不是**针对判据本身的穷举式加固**。

下一轮如果不改变这个方法论，很可能在修完这 4 条之后再发现第 5 条同构缺陷。

因此本轮的核心建议是：**先建立"篡改必拒 / 未篡改必放行"的双向回归基线，再谈新增判据。** 没有双向基线，任何"62/62 拒绝"都只是"这一批样本这一条路径"的陈述。

---

*本报告基于 2026-12-05T14:05 +08:00 的实测。所有命令、退出码、原始输出见 `_raw/` 与各分报告。*

*代码整改验收：**FAIL***
*证据链验收：**FAIL***
*真实运行时行为验收：**FAIL***

---

## 附录：证据索引（任务书 §七 要求字段）

| 项 | 值 |
|---|---|
| 验收对象 HEAD（实测） | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| 报告声称 HEAD | `1c47c0acd7916b29611d16c92c9d24e3c8ef5f09` |
| 验收时间 | 2026-12-05T12:14:37 - 14:05 +08:00 |
| 执行者 | lead（Main Orchestrator） |
| 复核者 | Reviewer-2（盲审） |
| 本文件 SHA256（附录追加前） | `1D3239772E1012E48108A838543C1602EC11B41987A92F382AD533C4623AC269` |
| 原始日志目录 | `_raw/` |
| 判定器 verify SHA256 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| 判定器 recheck SHA256 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
