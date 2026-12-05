# RUNTIME-52 执行报告（v3，含两轮独立复核整改）

- 轮次：RUNTIME-52（P1 / 安全证明链整改）
- 基线：`4d2c6ca`（RUNTIME-51 冻结提交）
- 代码提交（分支 `round/runtime-52`，**未推送**）：
  - `b85d4f3` 首版判定器修复 + 52 例攻击套件
  - `a9e746f` 首轮复核 R1–R4/R11 整改 + 4 例回归
  - `c40a952` 二轮复核 X1b/X7 整改（fail-closed 信任锚）+ 2 例回归
  - `83fbe53d77a8dd67b0a07b062cbb766844ace44d` 二轮复核 R14/R13/R11′ 整改 + 4 例回归（**当前 HEAD**）
- 日期：2026-12-05（Asia/Shanghai）
- 结论口径：只使用 PASS / FAIL / INSUFFICIENT_EVIDENCE / NOT_APPLICABLE

## 0. 开工基线核验（实测）

| 项 | 实测值 |
|---|---|
| `git status --short` | 空 |
| `git rev-parse HEAD` | `4d2c6cadf962698e2a523b747ac869f4e2473492` |
| `git diff --stat` | 空 |
| 分支 | `main` 领先 `origin/main` 1 个提交（`4d2c6ca` 未推送），无 stash |

## 1. 本轮改了什么

### 1.1 `r49-watchdog-verify.ps1`（第一判定器）

**L-2 心跳**
- 严格递增（`-le`，相等即 FAIL）、序号 1..N、数量一致、末拍==`lastHeartbeatUtc`、`killedUtc` 晚于末拍、`heartbeatCountAtKill` 所指拍早于终止、首拍不早于 Main 启动/`running` 事件。
- 节奏周期不硬编码：**调用方 `-HeartbeatPeriodMs` 优先**，证据字段仅回退，两者差 > max(50 ms, 20%) 判 FAIL，无来源判 INSUFFICIENT。
- 独立性 `l2_clock_independence`：要求异主体观察者 + ≥3 密封采样 + 墙钟/单调钟一致 + 每拍 `monoMs`。**normalClose 路径也产生该 finding**（二轮 R14：原来该路径无独立性要求，导致 claim≡结构）。

**L-3 成员集**
- `l3_descendant_accounting`：时间窗内非 Main/Watchdog/conhost 的未记账后代判"记账不完整"（启发式，PASS 文案已标注可被 name/startUtc 绕过）。
- `l3_evidence_independence`：`channel/writerSid/readerSid/subjectSid/aclIsolated/nonce/sequence` + **NTFS 属主实测** + **`-TrustedObserverSid` 信任锚**（无锚/异主 → INSUFFICIENT）+ **写探针**（判定器尝试在证据目录建文件，成功即证明目录可写 → 不算隔离通道）+ `aclIsolated` 必须为严格布尔。

**L-4 判定器一致性**
- `normalClose` 不再单独决定分支：目录里存在 driver 写的 `kill-proof.json` 即视为 kill 路径；E6 新增 `normal_close_vs_kill_proof`（有 kill-proof → FAIL）与 `normal_close_main_completed`（Main 必须 `result=COMPLETE` 且有 `finishedUtc`）。
- `job_object_identity`：`opened` 非布尔 → INSUFFICIENT；`proven=true` 但指纹 0/不等或 `opened=false` → FAIL。
- `watchdog_identity`：`capturedWhileAlive` 必须严格布尔；owner 必须为 `DOMAIN\user` 形。
- per-pid 记录与成员集数量不符 → FAIL；`main_membership_anchor` 需存在 `workerInJob=true`。
- pre-kill 快照含 `startUtc > scanUtc` 的成员 → 异常。

**输出分层**：每个 finding 带 `scope`；报告含 `structuralVerdict` 与 `verdict`。

### 1.2 `r49-watchdog-recheck.ps1`（第二判定器，独立实现）

同判据、独立代码：L-2 全部规则；L-4 PID 集合等式（`mainJobMembership` = `jobPidsBefore` 且 `workerInJob=true`）；normalClose 的 kill-proof 互斥（`E0_normal_close_vs_kill_proof`）与完成性（`E0b`）；normalClose 外部谱系（缺/空/不匹配 → INSUFFICIENT，存活 → FAIL）；normalClose 路径的 `N_clock_independence` fail-closed；`D_job_object_identity` 的 `proven`/`opened` 非布尔 → INSUFFICIENT；`P_evidence_independence` 严格布尔 + 写探针。

### 1.3 `wd-main.ps1`：记录 `heartbeatPeriodMs` 与每拍 `monoMs`。

### 1.4 `r52-negative-tests.ps1`（新增，62 例）

38 例 R50/R51 原样保留 + 24 例新增：L2-01…08、L3-A/B/A3/A4/F/G/H/I、L4-39/40/41/42/43/44/45/46/47。

## 2. 功能实跑（G2）

### 2.1 修复后（`83fbe53`，C02，退出码 0，85.9 s）

| 指标 | 值 |
|---|---|
| 可执行用例 | 62 |
| 结构性拒绝 | 62 / 62 |
| claim 层双 PASS | 0（口径限制见 §3.7） |
| 分歧（结构 / claim） | 0 / 0 |
| 双 FAIL 或双 INSUFFICIENT 一致 | 58 |
| 结构双 PASS 但 claim INSUFFICIENT | 4（L3-F/G/H/I，伪造独立性声明） |
| 已知限制 | N34 |

### 2.2 修复前（`4d2c6ca` 判定器，同套 62 例，C03，退出码 1）

| 指标 | 值 |
|---|---|
| 结构性拒绝 | 42 / 62 |
| claim 层双 PASS | **13**（L2-01/03/05/06/07/08、L3-A/F/G/H、L4-42/45、L3-I） |
| 分歧 | 7（L2-02、L4-39/40/43/44/46/47） |

修复前完整复现了 R51 复核的缺陷、首轮复核的缺陷（含 R1 伪造 owner）与二轮复核的 R14（normalClose 洗白）、R13（aclIsolated 字符串）、X1b（外来属主）。

### 2.3 两轮独立复核与整改

| 轮 | 编号 | 缺陷 | 提交 | 回归 | 当前 |
|---|---|---|---|---|---|
| 1 | R1 | 独立性可被 JSON owner 翻转 | a9e746f | L3-G | 已修 |
| 1 | R2 | 节奏周期被主体压过调用方 | a9e746f | L2-08 | 已修 |
| 1 | R3 | `$acctEnd` 未赋值；未来进程 | a9e746f | L4-42 | 已修 |
| 1 | R4 | recheck normalClose 豁免谱系 | a9e746f | L4-43 | 已修 |
| 1 | R5/R6 | 后代记账可被 name/startUtc 绕过 | — | — | **未修**（启发式声明） |
| 1 | R7 | 叶子成员同步删除结构层过 | — | — | 部分（claim 拒） |
| 1 | R11 | jobIdentity 四态不对称 | a9e746f | X8 | 已修一半 |
| 2 | X1b | 外来属主 = 独立（fail-open） | c40a952 | L3-H | 已修 |
| 2 | X7 | owner 无 `\` 分歧 | c40a952 | L4-44 | 已修 |
| 2 | **R14** | normalClose 洗白 claim 双 PASS | 83fbe53 | L4-45 | 已修 |
| 2 | **R13** | aclIsolated 纯声明/字符串可过 | 83fbe53 | L3-I | 已修 |
| 2 | R11′ | opened/capturedWhileAlive 字符串分歧 | 83fbe53 | L4-46/47 | 已修 |

Reviewer 15 个攻击在 `83fbe53` 上复跑：X2/X3/X3b/X8 双 FAIL；其余双 INSUFFICIENT；B0 诚实基线 PASS/IE。全部零分歧。

### 2.4 真实进程重跑

- **WD-02**（`20261204T172902Z`）：新字段确认写入；reclaim 后 4 个 WPS 助手存活 → 双 FAIL（环境性，`R52-ENV-01`）。
- **WD-01 normal-close**（`20261205T034218Z`）：`kill-proof` 不存在、`main.result=COMPLETE`、`finishedUtc` 存在 → 结构 **PASS**、claim **INSUFFICIENT**（无独立观察者）。证明新门禁不是"恒拒"。

## 3. 证明能力边界

1. **L-2 claim = INSUFFICIENT**：能证明记录严格递增、节奏符合配置、顺序一致；不能证明心跳真实发生。
2. **L-3 claim = INSUFFICIENT**：内核读取真实；证据与成员集同处主体可写目录。
3. **后代记账是启发式**：R5/R6 未修，结构层可被绕过。
4. **L-4 PASS 仅指"同输入同四态"**（62 例 + Reviewer 15 例零分歧），不等于语义等价。
5. **无逃逸后代未证明**。
6. **R12 未完成**：无"真实运行 → claim PASS"的端到端证据（需可信观察者账户）。
7. **"claim 双 PASS=0" 是口径而非证据**：单账户下诚实基线也到不了 claim PASS；有效信号是结构性拒绝、逐例四态与 Reviewer 独立攻击。

## 4. TASK-04 E1～E8

见 `05_ISSUES/r51-doc-corrections.md`。E1 哈希重算；E2 删除不存在引用；E3 单向覆盖；E4/E8 L-2/L-3/L-4 未关闭、L-5 PASS、T-JOB-03 不升级；E5 删除零分歧推论；E6 worktreeNote 更正；E7 MANIFEST 作废标注。

## 5. TASK-05 交付包

`runtime-001/rounds/RUNTIME-52/`：`00_TASK`…`06_FINAL`；6 条真实命令记录（参数/起止/耗时/退出码/HEAD/日志 SHA256）；`git format-patch` 4 个提交 + 累计 diff；本地 Git Bundle；两轮独立复核报告原文与 Reviewer 攻击日志；WD-01/WD-02 真实运行证据。

## 6. 未完成 / 失败 / 受限

| 项 | 状态 |
|---|---|
| L-3 防伪造闭环（OS 隔离） | INSUFFICIENT_EVIDENCE，需 A1 |
| R5/R6 后代记账启发式绕过 | 未修（已声明） |
| L-2 真实心跳证明 | INSUFFICIENT_EVIDENCE |
| 无逃逸后代 | 未证明 |
| R52-ENV-01 WD-02 真实重跑 | FAIL（环境） |
| R12 端到端 claim PASS | 未完成 |
| negative-tests 结果绑定代码 SHA | 未完成（按路径 + CODE_MANIFEST） |
| A0/A1 | 仍阻断；本轮未建账户/组、未改 ACL、未建 DATA_ROOT、未启动跨账户 Worker、未推送 GitHub |

## 7. 任务结论

| 任务 | 结论 |
|---|---|
| TASK-01 | 结构层 PASS / claim INSUFFICIENT_EVIDENCE |
| TASK-02 | INSUFFICIENT_EVIDENCE |
| TASK-03 | PASS（同输入同四态口径） |
| TASK-04 | PASS |
| TASK-05 | PASS |
| TASK-06 | PASS |

T-JOB-03 不由本轮升级。
