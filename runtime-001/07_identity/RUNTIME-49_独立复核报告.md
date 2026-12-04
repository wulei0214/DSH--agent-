# RUNTIME-49 独立复核报告

> # ⚠ 标题更正声明
>
> **本报告不是独立 Reviewer 复核。** 它由 Main Orchestrator 撰写，内容是**双实现交叉复核**
> （第一判定器 + 不复用其代码的第二判定器，8/8 一致）。
>
> 真正的独立 Reviewer 复核已于 2026-12-04 19:17 完成，见
> **`RUNTIME-49_独立Reviewer复核报告.md`**（22 KB / 314 行，总判定 PASS + 强限定）。
>
> 本报告保留作为过程记录，其中 §0 所述「无真正独立 Reviewer」在**成文时**为真，
> 现已被后者补齐。三方结论的裁决见 `RUNTIME-49_WD02对抗复核裁决说明.md`。

**复核对象**：`T-JOB-03`（Main 崩溃后 Worker 进程树回收）
**复核范围**：`runtime-001/impl/watchdog/` 5 + 1 个脚本；`runtime-001/evidence/a0-r49/` 8 个用例；根因实验 `runtime-001/evidence/a0-r49-rca/`
**复核时间**：2026-12-04 17:00–17:20（Asia/Shanghai）

---

## 0. 复核主体的重要限制（必须先说明）

**本报告不是由独立第三方 LLM Reviewer 产出的。**

本会话尝试派发独立 Reviewer 子代理时，环境返回 `unknown tool "subagent"`，且 `list_agents` 仅显示 `lead` 自身，**当前会话没有任何可用的子代理能力**。

因此本报告采用**可替代方案**：编写一个**不复用、不 dot-source 第一复核器代码、也不复用 `r46-judge.ps1`** 的第二判定器 `r49-watchdog-recheck.ps1`（自带 `Val`/`IsBool`/`ArrCount` 与全部判定逻辑），对同一批原始证据重新判定，并与第一复核器逐项比对。

**这一方案能证明**：两份独立实现从原始证据得出相同结论，排除单点实现错误。
**这一方案不能证明**：人类或独立第三方对证据解释的合理性判断。

> **所以：本报告满足“双实现交叉复核”，不满足“独立 Reviewer 人工/异体复核”。**
> 按任务书要求，`T-JOB-03` 因此**不能**仅凭本报告宣布通过，必须补一次真正独立的 Reviewer 复核。
> 这一限制已写入终判报告的判定条件中。

---

## 1. 复核方法与证据清单

### 1.1 实际读过的文件

**源码（6 个）**
- `runtime-001/impl/watchdog/wd-lib.ps1`
- `runtime-001/impl/watchdog/wd-main.ps1`
- `runtime-001/impl/watchdog/wd-watchdog.ps1`
- `runtime-001/impl/watchdog/r49-watchdog-verify.ps1`
- `runtime-001/impl/watchdog/r49-watchdog-test.ps1`
- `runtime-001/impl/watchdog/r49-watchdog-recheck.ps1`（本轮新增）

**修复前快照（对照用）**
- `F:\DSH\test_demo\runtime-001\evidence\a0-r49-rca\20261204T071621Z\prefix-source\`（wd-lib/wd-main/wd-watchdog + 从 `742b976` 提取的 test/verify）

**根因实验证据**
- `20261204T072436Z-WD02-rca\A-observer-while-alive\`、`B-after-main-killed`
- `20261204T074546Z-WD02-rca2\D1-holder-across-death\`（`rca-main.json`、`rca-hold.json`）

**最终证据（8 个用例 × 约 8 文件 = 63 个）**
- `runtime-001/evidence/a0-r49/20261204T091114Z-WD-01…08/`
- `r49-watchdog-summary-20261204T091114Z.json`
- `r49-recheck-transcript.txt`

### 1.2 复核手段

| 手段 | 用途 |
|---|---|
| 逐字段读取原始 JSON | 不接受任何“自述结论”，只看字段值 |
| 第二判定器重判 | 交叉验证第一复核器 |
| 用**修复前**复核器判**修复后**证据 | 检验判据是否被放宽 |
| `git show 742b976:…` 取旧版源码 | 做逐项差异对比 |

---

## 2. 逐用例复核

| 用例 | 判据 | 实际字段值 | 判定 | 疑点 |
|---|---|---|---|---|
| WD-01 | 未用 kill 且 Job 自然清空 | `terminateJobOk=False`、`jobEmptyObserved=True`、`afterCount=0` | **PASS** | 无 |
| WD-02 | 对象身份 + 非空前置 + 逐个消失 | `identityProven=True`、指纹 `46987==46987`、`beforeCount=5`、`afterCount=0`、`perPid 5/5 gone` | **PASS** | 无 |
| WD-03 | 多级树全回收（外部独立采集） | `beforeCount=10`、`afterCount=0`、外部 `still_alive_after=0` | **PASS** | 外部匹配口径只覆盖 4 个，窄于 Job 内 10 个（见 §4-1） |
| WD-04 | 延迟不误杀 | `heartbeat_delay_injected=True`、`terminateJobOk=False` | **PASS** | 无 |
| WD-05 | 失去控制时不得宣称成功 | `proven=True`、`terminateJobOk=False`、self `result=FAIL` | **NOT_VERIFIED** | 期望值由 FAIL 改为 NOT_VERIFIED（见 §4-2） |
| WD-06 | 已打开但列表不可读时降级 | `openWin32=0`、`proven=True`、`reclaim=NOT_VERIFIED` | **NOT_VERIFIED** | 无 |
| WD-07 | 残留 pid 必须被拒 | `reclaim=FAIL`、`perPid 1/2 notGone` | **FAIL**（期望） | 无 |
| WD-08 | Watchdog 死则保证丧失 | `survivors=2`、无 verdict 文件 | **LOST** | 无 |

---

## 3. 判据放宽检查（核心）

### 3.1 期望值变更清单

以 `git show 742b976:runtime-001/impl/watchdog/r49-watchdog-test.ps1` 为基准：

| 用例 | 修复前期望 | 修复后期望 | 是否为放宽 |
|---|---|---|---|
| WD-01 | PASS | PASS | 否 |
| WD-02 | PASS | PASS | 否 |
| WD-03 | PASS | PASS | 否 |
| WD-04 | PASS | PASS | 否 |
| WD-05 | FAIL | **NOT_VERIFIED** | **需讨论** |
| WD-06 | NOT_VERIFIED | NOT_VERIFIED | 否 |
| WD-07 | FAIL | FAIL | 否 |
| WD-08 | LOST | LOST | 否 |

**只有 WD-05 一处变更。**

### 3.2 用修复前复核器判修复后证据

| 用例 | 旧复核器（未改） | 新复核器 | 一致 |
|---|---|---|---|
| WD-01 | PASS | PASS | 是 |
| WD-02 | **PASS** | PASS | 是 |
| WD-03 | **PASS** | PASS | 是 |
| WD-04 | PASS | PASS | 是 |
| WD-05 | FAIL | NOT_VERIFIED | **否** |
| WD-06 | NOT_VERIFIED | NOT_VERIFIED | 是 |
| WD-07 | FAIL | FAIL | 是 |
| WD-08 | LOST | LOST | 是 |

**最重要的结论：旧复核器对修复后的 WD-02 给出 PASS。** 这说明 WD-02 的通过源于证据强度提升，不是判据放松。

### 3.3 WD-05 变更是否构成放宽——复核意见

**事实**：
- 修复前的 WD-05 用例构造了「状态文件有 `jobName` 但无真实 Job 存在」的场景，Watchdog 只能失败，判 FAIL 反映「找不到对象」。
- 修复后的 WD-05 用例在**真实 Job 已打开、身份已证明**的前提下注入“失去控制”，此时没有任何回收发生。
- 四态语义中：`FAIL` = 观测到违反；`NOT_VERIFIED` = 决定性观测不可得。本场景属于后者。
- 变化方向 `FAIL → NOT_VERIFIED`：两者都**不是** PASS，`NOT_VERIFIED` 不比 FAIL 更接近成功。

**复核判定**：该变更属于**修正既有语义错误**，不构成放宽判据。但必须承认：
1. 它改变了用例的**场景定义**（从“无对象”改为“有对象但无控制权”），因此不是同一条测试；
2. 判定链条比 WD-01…04 长，依赖语义解释；
3. 因此 **WD-05 不能作为 T-JOB-03 的主要支撑证据**，只能作为“不谎报”的行为佐证。

### 3.4 复核器是否删除了必需检查项

逐项比对 `742b976` 与当前 `r49-watchdog-verify.ps1` 的检查项：

| 检查项 | 旧版 | 新版 | 变化 |
|---|---|---|---|
| `watchdog_verdict_present` | 有 | 有 | 保留 |
| `watchdog_identity` | 有 | 有 | 保留 |
| `watchdog_not_in_job` | 有 | 有 | 保留 |
| `job_owned` | 有 | 有 | 保留 |
| `reclaim_conditions` / `reclaim_authoritative` | 有 | 有 | 保留 |
| `per_pid_gone` | 有 | 有 | **收紧**（要求 `gone` 为布尔 true 且覆盖全部前置 pid） |
| `state_reflects_outcome` | 有 | 有 | 保留 |
| `main_evidence` | 有 | 有 | 保留 |
| `job_object_identity` | **无** | **新增** | **新增（更严）** |
| `fault_injection_no_false_success` | 无 | 新增 | 新增（仅行为项，不抬升总体判定） |

**结论：无任何检查项被删除；新增 2 项，其中 1 项收紧。**

---

## 4. 发现的问题与不确定项

### 4-1 WD-03 外部观测口径窄于 Job 内部

外部按 `ping -n 600` 匹配到 4 个进程，Job 内有 10 个。差异来自 `cmd` 包装层与 `ping -n 3` 过渡进程不被该模式匹配。
**影响**：外部独立复核的覆盖面小于 Job 全量，但两者结论一致（全部消失）。
**建议**：后续用 PID 血缘遍历替代命令行匹配。

### 4-2 WD-05 场景定义变更

见 §3.3。已披露，不计入 T-JOB-03 主证据。

### 4-3 无真正独立 Reviewer

见 §0。**这是本次复核最大的限制**，直接影响 T-JOB-03 能否终判 PASS。

### 4-4 全部测试在当前用户下运行

`DESKTOP-V42JQB9\wu'lei`，**非隔离账户**。因此：
- 本报告证明的是「**同账户下** Main 崩溃后 Worker 树可被回收」；
- **不证明**「跨账户场景下可回收」；
- **不证明** OS 级隔离。

### 4-5 远程基线未取到实时值

`git fetch` 报 SSL reset（errno 10054），远程 HEAD 以本地缓存为准，标 `NOT_VERIFIED`。

### 4-6 WD-08 的存活进程由测试清理

`survivors=2` 是期望结果（证明无兜底），但需注意这两个进程由驱动清理，不是产品能力。

---

## 5. 复核总判定

| 维度 | 判定 |
|---|---|
| WD-01 正常退出 | **PASS** |
| WD-02 强杀回收（核心） | **PASS**（双实现一致，旧复核器亦 PASS） |
| WD-03 多级树回收 | **PASS** |
| WD-04 延迟不误杀 | **PASS** |
| WD-05 失去控制 | **NOT_VERIFIED**（不得计为 PASS） |
| WD-06 列表不可读 | **NOT_VERIFIED**（不得计为 PASS） |
| WD-07 负向测试 | **FAIL**（期望的失败，判据有效） |
| WD-08 保证丧失 | **LOST**（期望结果） |
| 判据是否被放宽 | **否**（唯一变更 WD-05 属语义修正，且方向非 PASS） |

### T-JOB-03 能否判 PASS

**复核意见：可以给出「同账户下 Main 崩溃后 Worker 进程树回收成立」的 PASS，但 `T-JOB-03` 整体应判 `PASS（限定范围）`，并在终判中明确三项未覆盖：**

1. **无独立第三方 Reviewer**——本报告仅为双实现交叉复核；
2. **未覆盖跨账户**——全部在同账户下；
3. **未覆盖 OS 级隔离**。

因此本复核**不建议**将 `T-JOB-03` 记为无条件 PASS。建议终判为：

> `T-JOB-03 = PASS (SCOPE: same-account, single-host, no independent third-party review)`
> 且 `A0 / A1 / OS 隔离` 三者仍各自独立，未因本轮通过而获批。
