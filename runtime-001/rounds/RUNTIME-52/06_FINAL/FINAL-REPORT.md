# RUNTIME-52 最终报告

- 轮次：RUNTIME-52（P1 / 安全证明链整改）
- 基线：`4d2c6ca`（RUNTIME-51 冻结提交）
- 最终 HEAD：`dc9abeaddf58d52687abdf17eecf74e3bbe6d75f`（分支 `round/runtime-52`）
- 工作树：干净（`git status --short` 为空）
- **推送状态：未推送**（本轮 0 次 `git push`；按任务书 §六 与全局规则，推送需负责人单独批准）
- 日期：2026-12-05（Asia/Shanghai）

## 1. 六项任务逐项交付表

| 任务 | 交付物 | 结论 | 依据 |
|---|---|---|---|
| TASK-01 L-2 | `r49-watchdog-verify.ps1`/`recheck.ps1` 的 L-2 判据；`wd-main.ps1` 新增 `heartbeatPeriodMs`+`monoMs`；用例 L2-01…L2-08 | 结构层 **PASS** / 主张层 **INSUFFICIENT_EVIDENCE** | 8 例攻击全部被拒（含同时间戳、递减、10 ms 间隔、伪造周期）；无独立时间源，不虚构证明 |
| TASK-02 L-3 | 判据 `l3_descendant_accounting`、`l3_evidence_independence`；设计文档 `RUNTIME-52_L3_独立证据通道设计.md`；用例 L3-A/B/A3/A4/F/G/H/I | **INSUFFICIENT_EVIDENCE** | A/B/A3/A4 不再得到 PASS；但无账户/ACL 隔离，防伪造层缺失（R5/R6 未修），如实保持 IE |
| TASK-03 L-4 | recheck 补 `main_membership_anchor` PID 集合；两判定器类型契约对齐；用例 L4-39…47 | **PASS**（口径：同输入同四态） | 62 例 + Reviewer 15 例，分歧 0；第 39 例双 FAIL。明确不等于语义等价 |
| TASK-04 E1–E8 | `RUNTIME-51_执行报告.md`、`RUNTIME-51_最终复核状态说明.md`、`FREEZE.json`、`MANIFEST.json`、`r51-doc-corrections.md` | **PASS** | 逐项落盘，哈希用 `Get-FileHash` 重算；E1/E2/E3/E4/E5/E6/E7/E8 均有落点 |
| TASK-05 交付包 | `runtime-001/rounds/RUNTIME-52/`（00_TASK…06_FINAL）、`command-results.jsonl`、4 个 patch + 累计 diff、`RUNTIME-52.bundle`、`SHA256SUMS.txt` | **PASS** | 6 条命令记录含参数/起止 UTC/耗时/退出码/HEAD/日志 SHA256；64 份文件哈希 |
| TASK-06 追踪机制 | `05_ISSUES/issue-tracking.md`（9 字段） | **PASS** | 17 条问题逐条溯源到轮次、证据路径与 SHA、回归用例与四态 |

## 2. 修改文件清单与提交

| 提交 | 内容 | 文件数 |
|---|---|---|
| `b85d4f3` | L-2 严格递增/节奏/锚点、L-3 后代记账与独立性门、L-4 集合对齐、52 例套件 | 4 |
| `a9e746f` | 首轮复核 R1–R4/R11 整改 + 4 例回归 | 3 |
| `c40a952` | 二轮复核 X1b（fail-closed 信任锚）/X7 整改 + 2 例回归 | 3 |
| `83fbe53` | 二轮复核 R14/R13/R11′ 整改 + 4 例回归（62 例） | 3 |
| `7c70f53` | R51 勘误 E1–E8、L-3 设计文档、标准交付包、两轮复核记录 | 66 |
| `dc9abea` | 交付包封板（manifest/bundle/SHA256SUMS/编排索引） | 4 |

核心脚本最终哈希：

| 文件 | 字节 | SHA256 |
|---|---|---|
| `r49-watchdog-verify.ps1` | 98,727 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| `r49-watchdog-recheck.ps1` | 62,101 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
| `r52-negative-tests.ps1` | 59,779 | `BE0F6819EDE48D25530BBAE0A4DCDD425CBAD7368C7FE5C1213598EF71328373` |
| `wd-main.ps1` | 11,729 | `F6F1D3793B2421288FBFC773138E72BC4195E80E2399A99F4772CE0B72D10C34` |

## 3. 三道门禁分别判定

### G1 代码门禁 — **PASS**

- 修改文件与任务范围一致（仅 `impl/watchdog/` 4 个脚本 + 交付文档 + 交付包）。
- Git 状态干净，6 个提交、SHA 完整，`patches/` 含 `git format-patch` 与累计 diff，另有 249,676 B 本地 bundle（`bundle verify` 通过，见 `01_CODE/bundle-verify.txt`）。
- 无未登记改动；单写者：判定器与套件仅 lead 写，R51 文档由 Worker-D、设计文档由 Worker-B，文件集合互不重叠（`lifecycle-report.json` 的 `fileOwnership` / `writeConflicts=[]`）。

### G2 功能门禁 — **PASS（附口径）**

| 检查 | 结果 |
|---|---|
| L-2 攻击用例 | 8/8 拒绝（结构层） |
| L-3 攻击用例 | A/B/A3/A4/F/G/H/I 无 claim PASS；4 例结构层仍 PASS（伪造独立性声明） |
| L-4 第 39 例及扩展 | 双 FAIL，0 分歧 |
| L-5 回归 | N25–N28 仍被拒 |
| 既有 38 项负向测试 | 37 拒绝 + N34 明示限制 |
| Reviewer 独立攻击 | 首轮 12 条 + 二轮 15 条，全部拒绝或 IE；B0 诚实基线未过拒 |

修复前同套 62 例：42/62 拒绝、**13 例 claim 双 PASS**、7 例分歧 —— 缺陷可复现。修复后：62/62、0 双 PASS、0 分歧。

**必须与数字同读的边界**：`claim 双 PASS = 0` 在单账户下先验成立（诚实基线自身 claim 即为 IE），**不能**单独作为判据有效性的证据；决定性信号是结构性拒绝、逐例四态与 Reviewer 的独立攻击。

### G3 编排门禁 — **PASS（一项 PARTIAL）**

- Main 调度记录：`03_ORCHESTRATION/main-orchestrator.jsonl`（19 条事件）。
- Worker 生命周期：`worker-events.jsonl` + `lifecycle-report.json`（3 个 Worker，均 COMPLETE 且被 Main 接收为输入而非结论）。
- Reviewer 独立：两个独立子会话，各自只读 `F:\Claude\temp\r52-review*` 的授权副本，报告原文入包（`independent-review-round1.md` 59,171 B、`independent-review.md` 47,850 B）。
- 超时/重试/失败/回收：已记录（含一次 workflow 进程清理失败，产物完好并人工复核）。
- 交付包与原始日志 SHA 对应：`command-results.jsonl` 每条含 HEAD + 日志 SHA256；`SHA256SUMS.txt` 覆盖 64 份文件。
- **PARTIAL**：`negative-tests-{postfix,prefix}.json` 记录脚本**路径**而非判定器 SHA256，结果与代码字节只能经 `CODE_MANIFEST.json` 的 HEAD 间接绑定（首轮复核 R9 的残留）。

## 4. 两轮独立复核与整改闭环

| 轮 | 结论 | 整改 |
|---|---|---|
| 首轮（`b85d4f3`） | TASK-01/02/03 均 FAIL；12 条发现 R1–R12 | `a9e746f`、`c40a952` |
| 二轮（`c40a952`） | R1/R2/R3/R4/X1b/X7 成立；R11 未闭合；新增 R13/R14（critical） | `83fbe53` |

二轮复核最关键的发现 **R14**：翻转 6 个 `normalClose` 相关字段、**保留** driver 写的 `kill-proof.json`，两个判定器在 claim 层给出 **双 PASS（exit 0/0）**，无需信任锚。本轮已修：`kill-proof.json` 存在即视为 kill 路径，并新增 `normal_close_vs_kill_proof`（有 kill-proof → FAIL）与 `normal_close_main_completed`；normalClose 路径补齐 fail-closed 的独立性 finding。复跑为**双 FAIL**。

**R13**（`aclIsolated` 纯声明、字符串 `"true"` 也过）：改为严格布尔 + 判定器**实测写探针**（能在证据目录建文件即判定"非只读隔离通道"）。复跑为双 INSUFFICIENT。

**R11′**（`opened`/`capturedWhileAlive` 为字符串 `"true"` 导致两判定器分歧）：统一为 `-is [bool]`；owner 改为 `DOMAIN\user` 正则。复跑双 INSUFFICIENT，0 分歧。

## 5. 真实运行证据

| 用例 | 结果 | 处置 |
|---|---|---|
| WD-02 强杀（`20261204T172902Z`） | **FAIL**：reclaim 后 4 个 WPS 助手（`wpscloudsvr.exe`→`wps.exe`→2×`promecefpluginhost.exe`）存活 | `R52-ENV-01`，环境性，不作为 PASS 基线 |
| WD-01 正常退出（`20261205T034218Z`） | 结构 **PASS** / claim **INSUFFICIENT**（无独立观察者） | 证明新门禁是 fail-closed 而非恒拒 |

新字段 `heartbeatPeriodMs` / `monoMs` 在两次真实运行中均被写入并被判定器读取（`periodMs=300(evidence:heartbeatPeriodMs)`）。

## 6. A0 / A1 是否仍被阻断 — **仍阻断**

本轮**未**执行以下任何一项：创建 Windows 账户或组、修改 ACL/SACL、创建 `F:\DSH\DSH-DATA`、写入真实凭据、安装服务或插件、启动真实跨账户 Worker、执行 A0 或 A1、修改全局安全配置、推送 GitHub。

代码与文档中没有任何需要上述权限才能运行的部分；L-3 的防伪造闭环与 L-2 的真实心跳证明都**必须**等待 A1（常驻账户池 + Job DACL 授权 + 受保护证据目录）批准后才可能实现。

## 7. 失败问题与下一轮建议

### 仍未关闭

| 编号 | 内容 | 需要什么 |
|---|---|---|
| R5 / R6 | 后代记账的 conhost 豁免与时间窗由主体可写的 `name`/`startUtc` 决定，结构层可通过 | OS 级不可写证据（A1） |
| R7 | 叶子成员同步删除后结构层仍 PASS（claim 层已拦） | 同上 |
| R12 | 无"真实运行 → claim PASS"的端到端证据 | 可信观察者账户 |
| R9 残留 | 套件结果未绑定判定器 SHA256 | 下一轮在套件里写入哈希 |

### 下一轮最小建议（按性价比）

1. 在 `r52-negative-tests.ps1` 的输出里增加 `verifySha256`/`recheckSha256`/`headCommit`，把结果与代码字节机械绑定。
2. 把"类型变异"（字符串 `"true"`/`"false"`、数字 `1`/`0`）做成独立回归族——本轮两次发现都源自类型面未穷举。
3. 申请 A1（账户池 + Job DACL + 受保护目录），完成 L-3 的独立观察者与 L-2 的独立心跳采样。
4. 在隔离环境复跑 WD-02（排除 WPS 助手等非受控后代），否则真实用例会持续 FAIL 且无法区分环境与缺陷。
5. 明确 `normalClose` 路径的语义：本轮已 fail-closed，下一轮应决定是否为其提供独立完成性证据（例如 driver 签名的完成记录）。

## 8. 结论

- **代码、行为与证据三者已可相互验证**：每份结论都能追到具体提交、具体命令、具体退出码与具体哈希。
- **本轮没有把任何未证明的能力写成 PASS**：L-2/L-3 主张层、无逃逸后代、T-JOB-03 均保持 INSUFFICIENT_EVIDENCE。
- **两轮对抗复核都发现了真实缺陷并被修复**，且修复后有 Reviewer 样本原样复跑作为回归。
- **未推送**：本地 `RUNTIME-52.bundle`（249,676 B）与完整补丁可让负责人独立取得本轮代码。
