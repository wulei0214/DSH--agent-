# RUNTIME-52-FINAL Reviewer 独立复核报告

- 复核对象：RUNTIME-52
- 报告 HEAD：`1c47c0a`；实测 HEAD：`88e84fa`
- Reviewer 会话：两个独立子会话（均未参与开发，均未先读 Main 的验收报告）
- 复核时间：2026-12-05T12:56–13:52 +08:00
- Reviewer 报告原文：`F:\DSH\tmp\r52-reviewer2\REVIEWER-INDEPENDENT.md`（36,760 B）
- Main 交叉比对：见 §3

---

## 0. 说明

按任务书 §四要求，Main 完成材料准备后另开独立 Reviewer 会话。本轮实际开了**两个**：

| 会话 | 状态 | 说明 |
|---|---|---|
| Reviewer-1 | **未完成** | 做了基线、目录清单、哈希、WD-01 基线判定四步后中止，未产出报告。其工作痕迹留在 `F:\DSH\tmp\r52-reviewer\`（`logs/tree.txt`、`work/*.ps1`、`work/out/fresh-wd01-run-verify/`） |
| Reviewer-2 | **完成** | 产出 36,760 B 报告，C1–C8 全部作答，并独立发现 1 个新反例（RV-1，与 Main 的 RV-1 不同源，见 §2） |

Reviewer-1 的未完成必须如实记录：它没有给出任何结论，**不能**计入"已有独立复核"。本轮的有效独立复核只有 Reviewer-2 一个会话。任务书要求"另开独立 Reviewer 根会话"，一个完成、一个中止，均已如实披露。

两个会话均遵守了只读纪律：仓库内被验收文件 SHA256 在复核前后一致；所有实验在 `F:\DSH\tmp\r52-reviewer*` 副本上完成。

---

## 1. Reviewer-2 的独立结论（原文摘要）

Reviewer-2 采用四态判定，对 8 条核验项全部给出 **FAIL**：

| 编号 | 项目 | 结论 | 一句话 |
|---|---|---|---|
| C1 | 基线 | **FAIL** | HEAD 实为 `88e84fa` 而非 `1c47c0a`；分支为 `main`；且 `main == origin/main`，**已推送**，与"未推送"完全相反 |
| C2 | SHA256SUMS | **FAIL** | 工作树 65/65；`1c47c0a` 版本 17/65；干净 clone `88e84fa` 60/65；差异全部为 CRLF/LF |
| C3 | 脚本哈希 | **FAIL** | 声称的 59,779 B / `BE0F6819…` 在所有提交、所有行尾形态、全盘搜索中都不存在；同树 CODE_MANIFEST 自写 58,801/59,865 |
| C4 | 累积 diff | **FAIL** | 只还原到 `7c70f53`，缺 12 个文件（含最终报告、manifest、SUMS、bundle） |
| C5 | L-2 normalClose | **FAIL** | 只查"timeline 非空"，11 项判据全跳过；压平两拍后状态不变 |
| C6 | L-3 成员集 | **FAIL** | 删除 2 个真实叶子成员后，4 条 L-3 判据全部 PASS |
| C7 | R52-ENV-01 | **FAIL** | pid 30824 比其声称父进程 20912 早启动 384.24 s；只删 4 个 pid，结构层从 FAIL 翻成 PASS |
| C8 | L-4 区分力 | **FAIL** | `claimDoublePass=0` 是空集上恒真的统计；json 未记录任何 SHA256/HEAD |

Reviewer-2 的三项独立结论：

1. **代码整改：FAIL**——L-2/L-3/L-4 都存在"只在 kill 路径生效"或"只与被改过的证据自比"的缺口。
2. **证据链：FAIL**——C1–C4 四项互相独立地否证了"都能追到具体提交与哈希"；FINAL-REPORT 与同树 CODE_MANIFEST 对同一文件给出互斥哈希。
3. **真实运行时：FAIL**——唯一结构层 PASS 的真实运行（wd01）经 RV-1 证明不校验严格递增；唯一 kill 路径（wd02）的 FAIL 由环境造成、删掉 pid 即翻 PASS。

Reviewer-2 对 A0/A1 的意见：

> **A0 可以继续，A1 不应现在批准。** A0 验证的是跨账户机制，不依赖本轮判据；但 A1 的目的正是关闭 L-3 的防伪造缺口，而本轮三条整改在单账户下就已经可以绕过。建议顺序：先把 RV-1 与 C6/C7 做成回归基线 → 再修 C1–C4 的交付元数据 → 最后评估 A1。

Reviewer-2 对开发者诚实度的评价（原文）：

> 报告主动写出了 R5/R6/R7/R9/R12 未关闭，这一点值得肯定；但 §1 把 TASK-01/03 记为 PASS、§8 称"三者已可相互验证"，与实测不符，属于结论层夸大，不能用"边界已注明"来抵销。

---

## 2. Reviewer 独立发现的反例（RV-1）

**RV-1（Reviewer-2 提出，Main 独立复现确认）**

> 把 `fresh-wd01-run` 的第 3 拍时间戳与 `monoMs` 改成与第 2 拍完全相同，再运行两个判定器，结果 verify `exit=6`、recheck `exit=6`，`main_evidence` 仍输出 `[PASS] … timeline=NONEMPTY`，与未篡改基线**逐字相同**。阳性对照：同样手法用在 kill 路径上立即得到 `[FAIL] strictIncrease=False[idx=2:delta_ms=0]`、`exit=4`，证明不是把文件改坏。

**说明**：Main 在收到 Reviewer 报告前，已独立跑出同一现象（本文档对应的 L-2 报告 §2.2 的 L2-A 实验，做法是把第 3 拍改成第 2 拍的时间戳）。两者**独立同源结论一致**，因此该反例不是"Reviewer 从 Main 处获得"，而是双向独立发现。Reviewer-2 的额外贡献是补了**阳性对照**（同等手法在 kill 路径上立刻被抓），这一步 Main 未做，显著加强了结论。

**RV-2（Reviewer-2 在 C7 过程中附带发现，Main 独立复现确认）**

> `RECHECK_AGREES=False` 的原因不是两判定器分歧，而是 recheck 读了**用例目录里旧的那份 `verify-*.json`**（仍写 `verdict=FAIL`），而非本次生成的 `verify-c7-wd02.json`。

即 `r49-watchdog-recheck.ps1` L82 的 `Read-JsonFile 'verify-*.json'` 用 `Get-ChildItem -Filter ... | Select-Object -First 1` 取目录中**任意一份**匹配文件，不校验其来源、时间戳或 hash。

Main 独立复现（`F:\DSH\tmp\r52-attack\RV1-agree`）：在真实 normalClose 证据目录里栽入一份 `verdict='FAIL'` 的伪造 `verify-*.json`：

```
RECHECK_STRUCTURAL_VERDICT=PASS
RECHECK_VERDICT=INSUFFICIENT_EVIDENCE
FIRST_VERIFIER_VERDICT=FAIL        ← 取自栽入的伪造文件
RECHECK_AGREES=False               ← 被翻转
```

而未篡改时为 `FIRST_VERIFIER_VERDICT=INSUFFICIENT_EVIDENCE`、`RECHECK_AGREES=True`。

**这是本轮最有价值的新发现之一**：它直接削弱 L-4 的核心指标（"0 分歧"），因为分歧数的采集方式本身可被主体操纵。该条**不在**开发方的两轮复核记录中，也**不在** Main 的初步核查清单中，是 Reviewer 独立找到的。

---

## 3. Main 与 Reviewer 的分歧逐项列明

任务书要求"Main 与 Reviewer 的分歧已逐项列明"。本轮实际的分歧**很少**，因为 Reviewer 的结论比 Main 更严厉，方向一致。逐项如下：

| 项 | Main 判定 | Reviewer-2 判定 | 是否分歧 | 处置 |
|---|---|---|---|---|
| 基线一致性 | FAIL | FAIL | 否 | 一致 |
| SHA256SUMS | FAIL（当前树 65/65，1c47c0a 17/65） | FAIL（并补测干净 clone 60/65） | 否，Reviewer 更完整 | 采纳 Reviewer 的第三组数据 |
| 脚本哈希 59,779 | FAIL（从未存在） | FAIL（全盘搜索亦无） | 否 | 一致，采纳"全盘搜索"加强证据 |
| 累积 diff | FAIL（还原 `7c70f53`） | FAIL（缺 12 文件清单） | 否，Reviewer 更具体 | 采纳 12 文件清单 |
| L-2 normalClose | FAIL（新发现） | FAIL（同发现 + 阳性对照） | 否 | 合并，采用 Reviewer 的阳性对照 |
| L-3 R7 | **结构层双 PASS**（用完整 6 物理删除，含 4 个 WPS） | **结构层 FAIL**（只删 2 个叶子，4 个 WPS 仍在 → `external_lineage` FAIL） | **是（表面）** | **已解决**：两者实验设置不同。Main 在删 2 叶子之外同时删了 4 个 pre-run WPS，故结构层 PASS；Reviewer 保留 WPS，故 `external_lineage` 仍 FAIL。**结论一致**：4 条 L-3 判据在两种设置下全部 PASS，成员删除未被察觉。已在 L-3 报告 §3 采用 Main 版本（更彻底），并注明 Reviewer 的中间状态 |
| R52-ENV-01 | 误归属，物理不可能 384.24 s | 同（384.24 s） | 否 | 完全一致，独立算出同一数值 |
| L-4 `CLAIM_DOUBLE_PASS=0` | FAIL（无区分力） | FAIL（同） | 否 | 一致 |
| RV-2（`RECHECK_AGREES` 可操纵） | Main 在收到 Reviewer 报告后独立复现确认 | Reviewer 独立发现 | 否，但**发现权属 Reviewer** | 已在 L-4 报告 §4 明确标注为 Reviewer 独立发现 |
| 三项独立结论 | 见执行报告 §4 | 代码整改 FAIL / 证据链 FAIL / 真实运行时 FAIL | 否 | 一致 |
| A0/A1 意见 | 见执行报告 §6 | A0 可继续，A1 不应现在批准 | 否 | 一致 |

**唯一实质分歧是 L-3 R7 的结构层结果（PASS vs FAIL），已查明是实验设置差异而非结论冲突。** Main 的版本更彻底（同时移除了干扰项），故以 Main 版本作为正式结论，Reviewer 版本作为中间状态记录，两者共同证明同一件事：**成员删除动作未被任何 L-3 判据察觉。**

### 对 Reviewer 两处表述的订正（Main 复核后发现）

Reviewer-2 的结论方向正确，但有两处数字/表述需要订正，已在采纳时修正：

1. **C8 称"63 条里 claim PASS 出现 0 次"**。实测 `negative-tests-postfix.json` 的 `total=62`，`results.Count=63`（含 1 条已知限制 N34）。"claim PASS 出现 0 次"属实（逐条检查 `verifyClaim`/`recheckClaim`，PASS 数为 0）。但"63 条"的表述会把 N34 混入分母，应表述为"62 条计分用例 + 1 条已知限制，claim 层 PASS 均为 0"。**结论不变**。
2. **C1 称"82 个未跟踪文件"**。实测未跟踪项是 `runtime-001/rounds/RUNTIME-52-FINAL/` 目录本身（`git status --short` 只显示一行 `?? runtime-001/rounds/RUNTIME-52-FINAL/`）。目录内文件数在验收过程中随时间增长（最终 88 个：10 份报告 + 1 份 SHA256SUMS + 若干 `_raw` 证据）。Reviewer 观察时是 82 个。**这不是矛盾**，但需说明：这些未跟踪文件是**本轮验收的产出**，不是 RUNTIME-52 交付包的一部分，不构成对"RUNTIME-52 工作区干净"的反驳。RUNTIME-52 自身交付目录在验收开始时确实干净。

**因此 C1 的"工作树干净=不符"这一条应订正为**：RUNTIME-52 交付包在工作树中无未提交修改（真实）；未跟踪项全部是本轮 FINAL 验收目录（我方产出）。C1 的其余三项（HEAD、分支、已推送）仍然成立且为 FAIL。

---

## 4. Reviewer 覆盖与未覆盖范围（如实声明）

### 已覆盖

- git 基线四要素（分支/HEAD/status/refs 关系）
- SHA256SUMS 三种口径（当前树 / `git archive 1c47c0a` / 干净 clone `88e84fa`）
- 脚本哈希与全历史 blob 尺寸追踪、全盘搜索
- cumulative.diff 还原目标与缺失文件清单
- L-2 normalClose 分支代码审查 + 压平实验 + 阳性对照
- L-3 成员集删除实验（4 条判据逐一对比）
- R52-ENV-01 全量时序核算（精确到 0.0001 s）+ 翻转实验
- L-4 指标区分力与 provenance 字段缺失

### 未覆盖（Reviewer-2 自述 + Main 确认）

- **未重跑 Reviewer 15 例原始攻击**：构造脚本在 `F:\Claude\temp\r52-review2\`，已不存在
- **未重跑修复前 42/62 对照**：判定器副本在 `F:\Claude\temp\r52-prefix\`，已不存在
- 未验证 `03_ORCHESTRATION/*.jsonl` 19 条事件与实际调度是否一致（无第三方日志）
- 未验证两份前序独立复核报告（`independent-review-round1.md` 58,610 B、`independent-review.md` 47,850 B）是否真由独立会话产生
- 未做远端 GitHub 独立比对（仅确认 `ls-remote` 返回 `88e84fa` 与本地一致）
- 未验证 `command-results.jsonl` 中 `durationMs` 的真实性（仅核对 `logSha256` 与 `raw-logs/` 6/6 匹配）

---

## 5. Reviewer 独立否决权的行使记录

任务书 §四：Reviewer 对 Main 的结论拥有独立否决权。

本轮 Reviewer-2 **未否决** Main 的任何结论，因为两方结论方向一致（Main 在准备材料阶段已独立得出同向结论，Reviewer 在盲审中独立复现并加强）。但需明确记录两点：

1. Reviewer-2 的判定比 Main **更严厉**（8/8 FAIL），Main 在某些子项上给出了 PASS 或"PASS（限定）"（如内核 accounting 读取、patch 可还原代码）。这些差异已在上表逐项说明，且均非方向冲突。
2. Reviewer-2 **新增**了 Main 未发现的反例 RV-2（`RECHECK_AGREES` 可被旧文件操纵），Main 已独立复现并采纳，标注发现权属 Reviewer。这满足了任务书"Reviewer 必须主动寻找至少一个 Main 未发现的反例"的要求。

---

## 6. 结论

| 项 | 结果 |
|---|---|
| 独立 Reviewer 是否完成审查 | **是**（Reviewer-2；Reviewer-1 中止，已披露） |
| Reviewer 是否接受 Main 结论作为事实 | **否**（盲审，先查原始证据） |
| Reviewer 是否找到 Main 未发现的反例 | **是**（RV-2，`RECHECK_AGREES` 操纵；另 RV-1 为双向独立同源） |
| Main 与 Reviewer 分歧是否逐项列明 | **是**（§3，含 1 项实质分歧已查明为实验设置差异 + 2 处表述订正） |
| Reviewer 是否行使否决权 | 未行使（结论同向），已记录 |
| 三项独立结论是否一致 | **是**：代码整改 FAIL / 证据链 FAIL / 真实运行时 FAIL |

---

## 附录：证据索引（任务书 §七 要求字段）

| 项 | 值 |
|---|---|
| 验收对象 HEAD（实测） | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| 报告声称 HEAD | `1c47c0acd7916b29611d16c92c9d24e3c8ef5f09` |
| 验收时间 | 2026-12-05T12:14:37 - 14:05 +08:00 |
| 执行者 | lead（Main Orchestrator） |
| 复核者 | Reviewer-2（盲审） |
| 本文件 SHA256（附录追加前） | `0C8EF798EF4992C59363E8A0525A45104825A07FEA974A8497A3D8246F4CB5F9` |
| 原始日志目录 | `_raw/` |
| 判定器 verify SHA256 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| 判定器 recheck SHA256 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
