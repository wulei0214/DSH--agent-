# RUNTIME-52-FINAL 问题追踪表

- 验收对象：RUNTIME-52
- 报告 HEAD：`1c47c0a`；实测 HEAD：`88e84fa`
- 执行者：lead；复核：Reviewer-2
- 更新时间：2026-12-05T14:00 +08:00

四态：`PASS` / `FAIL` / `INSUFFICIENT_EVIDENCE` / `NOT_APPLICABLE`
严重度：**S1** 阻断下一阶段 / **S2** 必须下一轮修 / **S3** 应修 / **S4** 文档层

---

## A. 本轮新增问题（R52-FINAL 发现）

| 编号 | 严重度 | 问题 | 证据 | 判定 | 建议 |
|---|---|---|---|---|---|
| **F-01** | **S1** | `normalClose` 路径上 L-2 全部时间线判据被跳过：两个判定器只查"timeline 非空 + count≥1 + result=COMPLETE"，严格递增/序号/节奏/末拍/锚点 11 项全部不执行。压平两拍时间戳后结构层双 PASS，与未篡改逐字相同 | L-2 报告 §2.2（L2-A…F 六例）；Reviewer-2 C5（含阳性对照） | **FAIL** | 纯代码补判据 + 补 normalClose 基线用例族 |
| **F-02** | **S1** | 删除 `kill-proof.json` 可把 kill 用例路由进 normalClose 分支，从而绕过全部 L-2 检查。`killProof` 只用于**推向** kill 路径，无反向强制 | L-4 报告 §2.2（X1/X2）；`verify` L1114-1120 / `recheck` L326-333 | **FAIL** | kill 路径需反向强制：`mainLost=true` 或 `terminateJobOk=true` 时缺 kill-proof 必须判 IE |
| **F-03** | **S1** | `RECHECK_AGREES` 取目录中**任意一份** `verify-*.json`（`Select-Object -First 1`），不校验来源/时间/hash。栽入一份伪造旧文件即可把 `AGREES` 从 True 翻成 False（或反向掩盖真实分歧） | L-4 报告 §4；`recheck` L82；Main 独立复现 + Reviewer-2 独立撞到 | **FAIL** | 由驱动显式传入本次 verify 结果路径+哈希；或在比对前校验 SHA256 |
| **F-04** | **S1** | 亲子扫描（`Invoke-WdLineageScan`）只按 `ppid` 数值建图，**无任何父子时序校验**。PID 复用导致 4 个 pre-run WPS 进程被误挂进 Main 后代树，直接造成 `R52-ENV-01` 的假 FAIL | TASK-05 报告 §2；`wd-lib.ps1` L606-704；L3 报告 §3.3（L3-6 注入不可能父子边仍 PASS） | **FAIL** | 加 `child.startUtc >= parent.startUtc`（含容差）校验，违反则丢弃该边并记 raceWarning |
| **F-05** | **S2** | 成员集删除完全不被察觉：删掉真实叶子成员 26152/26224 并同步 8 处字段后，`job_accounting`/`per_pid_gone`/`l3_descendant_accounting`/`main_membership_anchor` **四条判据全部 PASS**（R7 未关闭） | L-3 报告 §3.1（L3-4）；Reviewer-2 C6（5→3 成员，4 判据全 PASS） | **FAIL** | 需独立账户 observer + 受保护证据目录（A1）；纯代码层面至少让尺寸锚不依赖同一个 JSON |
| **F-06** | **S2** | `external_lineage` 的"存活"完全由主体写的 `checks[*].alive` 布尔位决定；保留成员仅改 alive=false 即结构层 PASS | L-3 报告 §3.4（L3-5） | **FAIL** | 至少要求 alive=false 与 OpenProcess 失败码二次确认 |
| **F-07** | **S2** | `FINAL-REPORT.md` 核心脚本哈希表：`r52-negative-tests.ps1` 声称 59,779 B / `BE0F6819…`，**全历史+全盘均不存在**；同树 `CODE_MANIFEST.json` 自写 58,801/59,865，两者互斥 | 代码核查 §1.6；Reviewer-2 C3 | **FAIL** | 立即改正为 59,865 / `B89F9F11…1D488C`；并纳入 G3 机械化校验 |
| **F-08** | **S2** | `SHA256SUMS.txt` 头部声称"working-tree bytes after checkout, .gitattributes applied"，但实测：`1c47c0a` 导出 17/65、干净 clone `88e84fa` 60/65。清单是对"本地被改写成 CRLF 的工作树"取哈希 | 代码核查 §1.2；Reviewer-2 C2 | **FAIL** | 改为对 blob 取哈希，或明确注明含 CRLF |
| **F-09** | **S2** | `cumulative.diff` 还原到 `7c70f53`（倒数第三个提交），缺 12 个文件（含 FINAL-REPORT、CODE_MANIFEST、SHA256SUMS、bundle）——用它无法复核最终交付物 | 代码核查 §1.4；Reviewer-2 C4 | **FAIL** | 重新生成累计 diff 覆盖到最终提交 |
| **F-10** | **S2** | `RUNTIME-52.bundle` 只含 `7c70f53`，且依赖 base `4d2c6ca`，空仓库 fetch 失败。报告 §8 称"bundle 可让负责人独立取得本轮代码"不成立 | 代码核查 §1.3 | **FAIL** | 用 `--all` 重新打包，或改为 `git bundle create --all` 使 base 自足 |
| **F-11** | **S3** | `r46-judge.ps1`（16,872 B，被 verify `dot-source`）未纳入 `CODE_MANIFEST.judgeHashes`（只有 4 个脚本）。判定器哈希清单漏掉判定逻辑的一部分 | G3 报告 §4.1 | **FAIL** | 补入 judgeHashes |
| **F-12** | **S3** | `negative-tests-postfix.json` 未记录判定器 SHA256 / headCommit / gitDirty / 套件自身 SHA256（5 项全缺）。这是 G3 PARTIAL 的实体 | G3 报告 §0；代码核查 §1 | **FAIL** | G3 整改 S1–S3（纯代码，低风险） |
| **F-13** | **S4** | 文档层数字/表述不一致：FINAL-REPORT 说"64 份文件"（实 65）、"6 个提交"（实 7）、封面 HEAD 写 `dc9abea`（其余文档用 `1c47c0a`）、称"未推送"（实已推送） | 代码核查 §4（D-1…D-7） | **FAIL** | 统一并修正 |
| **F-14** | **S4** | 2 处引用外部不存在路径（`F:\Claude\temp\r52-review{,2}\...\r46-judge.ps1`） | 代码核查 §1.7 | **FAIL** | 改为仓库内相对路径 |
| **F-15** | **S3** | 修复前 42/62 对照与 Reviewer 15 例原始攻击的构造脚本均已丢失（`F:\Claude\temp\r52-prefix\`、`r52-review2\`），无法端到端复跑 | L-4 报告 §1/§6 | **INSUFFICIENT_EVIDENCE** | 修复前判定器副本与 15 例脚本应随包入库 |

---

## B. 继承问题（R51 及以前，本轮核实状态）

| 编号 | 内容 | R52 声称 | 本轮实测 | 判定 |
|---|---|---|---|---|
| R5 | 后代记账的 conhost 豁免与时间窗由主体可写的 `name`/`startUtc` 决定 | 未修 | **仍未关闭**（L3-5 改 alive 位即过；L3-6 不可能父子边通过） | **FAIL** |
| R6 | 同上（时间窗部分） | 未修 | **仍未关闭** | **FAIL** |
| R7 | 叶子成员同步删除后结构层仍 PASS | "部分（claim 拒）" | **仍未关闭**，且本轮以真实成员完整复现。**"claim 拒"是错误归因**：claim 拒来自单账户恒 IE，与成员集是否被篡改无关 | **FAIL** |
| R8 | 单账户下"双 PASS=0"缺有效证明 | 未关闭 | **仍未关闭**。诚实基线 claim 即 IE，该指标零区分力 | **FAIL** |
| R9 | 套件结果未绑定判定器 SHA256 | 未完成（G3 PARTIAL） | **确认存在**，见 F-12 | **FAIL** |
| R12 | 无"真实运行 → claim PASS"端到端证据 | 未完成 | **仍未关闭**。唯一真实重跑 WD-02=FAIL，WD-01=claim IE | **INSUFFICIENT_EVIDENCE** |
| L-2 claim | 心跳真实性 | IE | **维持 IE**；且结构层另发现 normalClose 分支缺口（F-01） | **INSUFFICIENT_EVIDENCE** |
| L-3 claim | 证据独立/成员可信 | IE | **维持 IE**；C/D 两维度本轮观测到可复现缺陷，子维度判 FAIL | **INSUFFICIENT_EVIDENCE**（整体） |
| 无逃逸后代 | — | 未证明 | **仍未证明**；扫描器同时有漏（WMI）与误报（PID 复用） | **INSUFFICIENT_EVIDENCE** |
| T-JOB-03 | 是否升级 | 不升级 | **不升级**。理由见执行报告 §6 | **INSUFFICIENT_EVIDENCE** |

---

## C. 本轮已验证为真、应予认可的部分

必须记录，避免验收报告只列缺陷而失真：

| 编号 | 内容 | 证据 | 判定 |
|---|---|---|---|
| G-01 | 62 例套件可复现：62/62 拒绝、0 结构分歧、0 claim 分歧、4 结构双 PASS、58 双 FAIL/IE、N34 | 自跑 `_raw/T02-postfix-62.json`，与报告逐项吻合 | **PASS** |
| G-02 | 4 个 patch 可从 `4d2c6ca` 完整重建 `83fbe53` 的 tree（`6c03c86…`） | 临时 clone `git am` 实测 | **PASS** |
| G-03 | R1/R2/R3/R4/R11′/R13/R14/X1b/X7 的修复真实有效（逐例复跑均拒绝） | L-4 报告 §2.3 | **PASS** |
| G-04 | R14 原始攻击（保留 kill-proof 翻转 6 字段）已修为双 FAIL | 套件 L4-45 | **PASS** |
| G-05 | 内核 Job accounting 确经 `QueryInformationJobObject` 真实读取，数值与 strict list 自洽 | L-3 报告 §1 | **PASS（限定）** |
| G-06 | `l3_evidence_independence` 的 fail-closed 文案与实现准确，"同目录复制 JSON 不算独立通道"被正确排除 | L-3 报告 §2.1 | **PASS** |
| G-07 | `monoMs`/`heartbeatPeriodMs` 确在两份真实运行中被写入并被读取 | L-2 报告 §4 | **PASS** |
| G-08 | 判定器如实写出自身边界（"RECORD-LEVEL ONLY…does NOT prove the beats were really emitted"、"HEURISTIC ONLY"、"NOTHING is claimed about processes that were never observed"） | 多处 PASS 文案 | **PASS** |
| G-09 | 报告主动披露 R5/R6/R7/R9/R12 未关闭、T-JOB-03 不升级、无逃逸后代未证明 | FINAL-REPORT §7、execution-report §3/§6 | **PASS** |
| G-10 | 本轮验收全程只读：`runtime-001/impl/` 与 `runtime-001/rounds/RUNTIME-52/` 逐字节未变；未建账户/改 ACL/push/执行 A0-A1 | 执行报告 §5 | **PASS** |

---

## D. 统计

| 类别 | 数量 |
|---|---|
| 本轮新增问题（F-xx） | 15 |
| 其中 S1（阻断） | 4（F-01…F-04） |
| 其中 S2（必须下轮修） | 6（F-05…F-10） |
| 其中 S3（应修） | 3（F-11、F-12、F-15） |
| 其中 S4（文档层） | 2（F-13、F-14） |
| 继承问题核实（R5…R12 + L-2/L-3/无逃逸/T-JOB-03） | 10 |
| 已确认属实、应予认可（G-xx） | 10 |

---

## E. 优先级建议（下一阶段最小必要工作）

### 第一优先（纯代码，不需任何权限，可立即做）

1. **F-01**：给 `normalClose` 分支补 L-2 判据 + 补 normalClose 基线用例族
2. **F-02**：kill 路径反向强制（缺 kill-proof → IE）
3. **F-03**：`RECHECK_AGREES` 改为显式传入本次 verify 结果 + 哈希校验
4. **F-04**：亲子扫描加时序校验
5. **F-12**：G3 整改 S1–S3（provenance 块 + 独立校验器 + 篡改负向测试）

### 第二优先（纯文档/打包）

6. **F-07…F-10**：修正哈希表、重生成 cumulative.diff 与 bundle、统一哈希口径
7. **F-11、F-13、F-14**：补 judgeHashes、统一数字与 HEAD 表述、修悬空引用

### 第三优先（需 A1，本轮不得执行）

8. **F-05、F-06、R5/R6/R7/R8/R12**：独立账户 observer + 受保护证据目录 + Job DACL 授权

### 不应继续做的工作

- 不应继续以"62/62 拒绝"作为 L-4 有效性的主证据（F-12 未修前，该指标无区分力）
- 不应继续把 `R52-ENV-01` 归因为"环境噪声"（F-04 已证为误归属）
- 不应把 L-2/L-3 的 IE 当作"暂时缺证据"而跳过 F-01/F-05 的代码修复
- 不应在本轮基础上申请 A1——A1 的目的是关闭 L-3 防伪造，而现有判据在单账户下就已可绕过

---

## 附录：证据索引（任务书 §七 要求字段）

| 项 | 值 |
|---|---|
| 验收对象 HEAD（实测） | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| 报告声称 HEAD | `1c47c0acd7916b29611d16c92c9d24e3c8ef5f09` |
| 验收时间 | 2026-12-05T12:14:37 - 14:05 +08:00 |
| 执行者 | lead（Main Orchestrator） |
| 复核者 | Reviewer-2（盲审） |
| 本文件 SHA256（附录追加前） | `220ED5F37F9443D64711E6C6E650E3EC86A0C6B6A6D245E4A5904B7CAF3331D9` |
| 原始日志目录 | `_raw/` |
| 判定器 verify SHA256 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| 判定器 recheck SHA256 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
