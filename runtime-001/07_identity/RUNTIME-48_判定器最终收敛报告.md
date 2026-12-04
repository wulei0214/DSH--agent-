# RUNTIME-48 判定器最终收敛与后续验证准备

**任务编号**：`DSH-RUNTIME-48`
**基线**：`main@db7de45800329658914c65777bf233a51e19bd2e`
**执行时间**：2026-12-04 13:32–13:52（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（非提权，Medium IL）
**性质**：代码整改 + 反例/负向测试 + 只读凭据调查 + 状态收敛。
**未执行 A0**、未创建账户/组、未改 ACL、未建 `DATA_ROOT`、未写入凭据、未发起模型请求。

---

## 0. 结论速览

| 项 | 状态 |
|---|---|
| R48-01 严格布尔校验 | ✅ 已实现（`-is [bool]` + 值判定） |
| R48-02 严格集合校验 | ✅ 已实现（MISSING/NULL/WRONG_TYPE/EMPTY/NONEMPTY 五态） |
| R48-03 历史验证器汇总逻辑 | ✅ 已修复，并抽出共享 `Get-AssertionSummary` |
| R48-04 反例测试 | ✅ **28/28 PASS**（要求 ≥16） |
| R48-05 负向自检 | ✅ 六态全覆盖 + 反转证明可失败 |
| 凭据注入只读调查 | ✅ 完成（无密钥读取/打印/复制） |
| README 状态收敛 | ✅ 10 行内 + 历史归档 `docs/STATUS-HISTORY.md` |
| **A0** | ⛔ **未结项**（历史证据无合格 PASS） |
| `T-JOB-03` | ⛔ **仍 BLOCKED** |
| **A1** | ⛔ **仍未获批准** |

> **R48 验证器 PASS ≠ A0 PASS ≠ OS 隔离 PASS ≠ A1 获批。**

---

## 1. R48-01：严格布尔值校验

### 1.1 原缺陷

旧判定用 `Test-IsTrue` / `Test-IsFalse`：

```powershell
function Test-IsTrue { param($Value) return ($Value -eq $true) }
```

问题：**只把明确 `$false` 当作不满足**，而 `$null`、`"true"`、`1` 等都不是 `$true`，会被 `-eq $true` 判为 false → 落进 `NOT_VERIFIED` 或 `FAIL`，看似安全；但反向的 `Test-IsFalse` 对 `$null` / `"false"` / `0` 也返回 false，导致"必须为 false 的字段"在异常输入下被**放行**。更严重的是 `($Value -eq $true)` 对字符串 `"true"` 在 PowerShell 中实际为 `True`（类型强制），于是**字符串 "true" 会被当成布尔真**。

**实测确认**：`"true" -eq $true` → `True`。

### 1.2 新实现

```powershell
function Get-BoolState {
  param($Object, [string]$Name)
  if (-not (Test-HasField $Object $Name)) { return 'MISSING' }
  $v = Get-Dv $Object $Name
  if ($null -eq $v) { return 'NULL' }
  if (-not ($v -is [bool])) { return 'WRONG_TYPE' }
  if ($v -eq $true) { return 'TRUE' }
  return 'FALSE'
}
```

- 必须 `-is [bool]` 才继续判断值；
- `MISSING` / `NULL` / `WRONG_TYPE` 三者统一定性为**证据无效** → `INSUFFICIENT_EVIDENCE`；
- 仅 `FALSE` 才是"已观测到不满足" → `FAIL`。

### 1.3 覆盖字段

| 测试 | 布尔字段 |
|---|---|
| `T-CROSS-01` | `exitObserved` |
| `T-STDIO-01/02` | `markerSeen`、`exited` |
| `T-JOB-01` | `assignOk`、`isInJob`、`terminateJobOk` |
| `T-JOB-02` | `assignOk`、`resumeOk`、`terminateJobOk`、`ownerIsProbe`、`jobPidListOk` |
| `T-REC-01` | `identity.capturedWhileAlive` |
| `A0-CLEANUP` | `accountDeleted` |

### 1.4 数值字段也收紧

`waitResult` / `exitCode` / `profileDirsLeft` / `waitAfterTerminate` 统一走 `Get-NumberState`：
`bool` 不算数字，字符串不算数字，`$null` 不算 0。

---

## 2. R48-02：严格集合字段校验

### 2.1 五态区分

```powershell
function Get-CollectionState {   # MISSING / NULL / WRONG_TYPE / EMPTY / NONEMPTY
  if (-not (Test-HasField ...)) { return 'MISSING' }
  $v = Get-Dv ...
  if ($null -eq $v) { return 'NULL' }
  if ($v -is [string]) { return 'WRONG_TYPE' }     # 字符串可枚举，但不是集合字段
  if (-not ($v -is [System.Collections.IEnumerable])) { return 'WRONG_TYPE' }
  if (@($v).Count -eq 0) { return 'EMPTY' }
  return 'NONEMPTY'
}
```

**关键点**：`$null` ≠ 空数组。只有 `EMPTY` 才能作为"空列表证据"。

### 2.2 覆盖字段与判定

| 字段 | PASS 要求 |
|---|---|
| `failedDirs` | `EMPTY` |
| `deferred` | `EMPTY`（非空 → `DEFERRED`） |
| `remainingDirs` | `EMPTY` |
| `removed` | 必须是**合法集合**（内容不限） |
| `jobPidsBefore`（T-JOB-02） | `NONEMPTY` |
| `jobPidsAfter` | `EMPTY` |
| `pidsStillAliveAfterKill` | `EMPTY` |

### 2.3 一个技术坑（已修）

`Get-Dv` 若直接 `return $p.Value`，**空数组会被管道展开成 `$null`**，导致"记录为空"与"从未记录"无法区分。

修法：`return ,$p.Value`（逗号运算符阻止展开）。

> 这个坑很隐蔽：不做这一步，R48-02 的五态区分根本无法成立。

---

## 3. R48-03：历史验证器汇总逻辑修复

### 3.1 原缺陷

```powershell
$assertionsPassed = -not @($assertions.Values | Where-Object { -not $_ })
```

PowerShell 中 `@(...)` 产生数组，而 `-not <数组>` 是**单值运算**：单元素数组会被当作其唯一元素处理。
结果：**某项为 `$false`、其余为 `$true` 时，汇总仍可能得出 `True`**。

### 3.2 新实现（共享）

```powershell
function Get-AssertionSummary {
  # 空集合 -> FAIL（空检查证明不了任何事）
  # 任一失败 -> FAIL（列出失败项）
  # 全部为真布尔 true 且集合非空 -> PASS
}
```

**规则**：

| 情形 | 结果 | 退出码 |
|---|---|---|
| 零失败 + 集合非空 | PASS | 0 |
| 单项失败 | FAIL | 1 |
| 多项失败 | FAIL | 1 |
| 空断言集合 | **FAIL** | 1 |
| 非布尔值（如 `"true"`） | 计入失败 | 1 |

`r46-verify.ps1` 与 `r47-executor-recheck.ps1` 均已改为调用它，退出码统一由 `Get-AssertionExitCode` 给出。

---

## 4. R48-04：反例测试（28/28 PASS）

工具：`impl/r48-counterexample-test.ps1`
证据：`evidence/a0-r48/r48-counterexamples-20261204T053858Z.{json,md}`
命令与退出码：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\r48-counterexample-test.ps1
# CounterExamples=28/28 ALL PASS   exit=0
```

**测试断言的是最终 verdict + 退出码**，全部调用真实共享判定函数，不检查源码关键词。

### 4.1 任务书 16 项覆盖

| # | 要求 | 用例 | 期望 | 实际 |
|---|---|---|---|---|
| 1 | 必需布尔字段缺失 | `R48-01` | INSUFFICIENT_EVIDENCE | ✅ |
| 2 | 必需布尔字段 `$null` | `R48-02` | INSUFFICIENT_EVIDENCE | ✅ |
| 3 | 必需布尔字段字符串 `"true"` | `R48-03` | INSUFFICIENT_EVIDENCE | ✅ |
| 4 | 必需布尔字段整数 `1` | `R48-04` | INSUFFICIENT_EVIDENCE | ✅ |
| 5 | 必需布尔字段明确 false | `R48-05` | FAIL | ✅ |
| 6 | CLEANUP 集合字段缺失 | `R48-06` | INSUFFICIENT_EVIDENCE | ✅ |
| 7 | CLEANUP 集合字段 `$null` | `R48-07` | INSUFFICIENT_EVIDENCE | ✅ |
| 8 | CLEANUP 集合字段字符串 | `R48-08` | INSUFFICIENT_EVIDENCE | ✅ |
| 9 | CLEANUP 集合字段合法空数组 | `R48-09` | PASS | ✅ |
| 10 | CLEANUP 集合字段非空数组 | `R48-10` | FAIL | ✅ |
| 11 | `deferred` 非空 | `R48-11` | DEFERRED | ✅ |
| 12 | `remainingDirs` 非空 | `R48-12` | FAIL | ✅ |
| 13 | T-JOB-02 终止后仍有 PID | `R48-13` | FAIL | ✅ |
| 14 | T-JOB-02 终止前 PID 列表为空 | `R48-14` | FAIL | ✅ |
| 15 | 单项断言失败 | `R48-15` | FAIL / exit 1 | ✅ |
| 16 | 多项断言失败 | `R48-16` | FAIL / exit 1 | ✅ |

### 4.2 额外加固 12 项

`R48-17`…`R48-28`：正常数据 PASS、全真断言 PASS、未验证条件 NOT_VERIFIED、清理全清 PASS、`WAIT_TIMEOUT/259` NOT_VERIFIED、`owner=null` INSUFFICIENT、`markerSeen="true"` INSUFFICIENT、stdio 全条件 PASS、**空断言集合 FAIL/exit 1**、`removed` 空但合法 PASS、`profileDirsLeft=1` FAIL、`accountDeleted="true"` INSUFFICIENT。

---

## 5. R48-05：负向自检（六态 + 可失败证明）

工具：`impl/r48-negative-selftest.ps1`
证据：`evidence/a0-r48/negative-selftest/r48-negative-selftest-20261204T053858Z.{json,md}`

| 状态 | 用例 | 期望 | 实际 | 退出码 |
|---|---|---|---|---|
| 正常数据 | `NS-1-normal` | PASS | **PASS** | 0 |
| 单项人为反转 | `NS-2-single-fail` | FAIL | **FAIL** | 0 |
| 多项人为反转 | `NS-3-multi-fail` | FAIL | **FAIL** | 0 |
| 缺失字段 | `NS-4-insufficient` | INSUFFICIENT_EVIDENCE | **INSUFFICIENT_EVIDENCE** | 0 |
| 未验证条件 | `NS-5-not-verified` | NOT_VERIFIED | **NOT_VERIFIED** | 0 |
| 延迟清理 | `NS-6-deferred` | DEFERRED | **DEFERRED** | 0 |

整体 `NegativeSelfCheck=PASS exit=0`。

### 5.1 反转证明（自检会失败）

把 `NS-1` 的期望从 `PASS` 改为 `FAIL` 后重跑：

```
NegativeSelfCheck=FAIL exit=1
{"id":"NS-1-normal","expect":"FAIL","actual":"PASS","caseExit":1,"ok":false}
```

证据：`evidence/a0-r48/negative-selftest/inverted/`

> 这一步与 R47 的负向自检同一目的：**证明校验器不是恒真**。

---

## 6. 三轮历史证据严格终判

工具：`impl/r46-verify.ps1`（已接入严格判定库与共享汇总）
证据：`evidence/a0-r46/r46-verify-20261204T053858Z.{json,md}`
**只读重判，历史 `results.jsonl` 未被修改。**

| 测试 | `20261203T174143Z` | `20261204T043633Z` | `20261204T044120Z` | `20261204T045503Z` |
|---|---|---|---|---|
| `T-CROSS-01` | INSUFFICIENT | INSUFFICIENT | **NOT_VERIFIED** | **NOT_VERIFIED** |
| `T-STDIO-01` | INSUFFICIENT | INSUFFICIENT | INSUFFICIENT | INSUFFICIENT |
| `T-STDIO-02` | INSUFFICIENT | INSUFFICIENT | INSUFFICIENT | INSUFFICIENT |
| `T-JOB-01` | INSUFFICIENT | INSUFFICIENT | PASS | PASS |
| `T-JOB-02` | INSUFFICIENT | INSUFFICIENT | INSUFFICIENT | INSUFFICIENT |
| `T-REC-01` | INSUFFICIENT | PASS | PASS | PASS |
| `A0-CLEANUP` | INSUFFICIENT | INSUFFICIENT | INSUFFICIENT | INSUFFICIENT |

### 6.1 理由示例（机器生成）

`20261204T045503Z / T-STDIO-01`：

```json
{ "recorded": "PASS", "reJudged": "INSUFFICIENT_EVIDENCE",
  "reason": "invalid evidence: exited=MISSING, owner=NULL" }
```

`T-STDIO` 由 R47 的 `FAIL` 回到 `INSUFFICIENT_EVIDENCE`，原因是 R48 把"字段值为 `$null`/字段缺失"定性为**证据无效**而非"已观测不满足"。两种口径都不允许 PASS；R48 的口径更符合任务书对"缺失、null、错误类型"的统一处理。

### 6.2 A0 状态（不变）

| 项 | 结论 |
|---|---|
| A0 | ⛔ **未结项** |
| 合格 PASS 项 | `T-CROSS-02`、`T-CROSS-04`、`T-JOB-01`（后两轮）、`T-REC-01`（三轮） |
| `T-JOB-03` | ⛔ **BLOCKED** |
| OS 级隔离 | 未验证 |
| A1 | ⛔ 未获批准 |

---

## 7. 凭据注入只读调查（摘要）

完整报告：`RUNTIME-48_凭据注入只读调查报告.md`

| 问题 | 结论 |
|---|---|
| 凭据存放位置 | `%USERPROFILE%\.dsh\.credentials.yaml`（955 B） |
| 存储机制 | **明文 YAML**（前 16 字节为 `version: 1\nrecord`；非 DPAPI blob） |
| 是否用 Credential Manager / DPAPI / keychain | **均无**（`safeStorage`/DPAPI/CredMan 命中 0） |
| 是否支持环境变量注入 | **支持**（`DEEPSEEK_API_KEY` 命中 140 次，49 个 `*_API_KEY` 名） |
| 子进程是否继承 | **是，已实测**（DPH 注入 `DSH_HOME`/`DSH_PROFILE`/`DSH_SESSION_ID` 等被工具子进程看到） |
| 泄露风险 | 同账户进程可读明文凭据文件；环境变量会扩散到每层子进程 |
| 能否不复制 Main 密钥 | **能**（Worker 单独申请可吊销 key） |
| 推荐方案 | **S1：独立账户 + 独立 key + 环境变量**；S2 作为轮换优化；S4 为长期上限 |

**安全声明**：未读取超过前 16 字节、未打印/复制/导出任何密钥、未写入测试凭据、未改认证配置、未发起模型请求。

---

## 8. README 当前状态收敛

**收敛结果**（`## 当前状态` 正文 **10 行**）：

```
1. V1.3.4 尚未冻结（存在未关闭的 TEXT_DEFECT，未获 SPEC_ACCEPTED）。
2. 运行时 OS 隔离尚未验收：隔离依赖独立账户 + DACL，相关变更一项也未落地。
3. RUNTIME-47 已完成（判定器闭环 + 21 例反例）；RUNTIME-48 本轮执行（严格类型判定 + 凭据调查 + 状态收敛）。
4. A0 未结项：跨账户测试尚无合格 PASS 证据；T-JOB-03（Main 崩溃回收）仍 BLOCKED。
5. A1 未获批准：账户池、DSH-ISOLATED、DSH-WORKERS、首期 3 账户均未创建。
6. R48 验证器 PASS ≠ A0 PASS ≠ OS 隔离 PASS ≠ A1 获批；A0 结论只能来自管理员实际运行的 results.jsonl。
> 历史过程与已撤回结论见 docs/STATUS-HISTORY.md
> 当前有效结论以本 6 行与各 RUNTIME 报告为准，历史文件的结论不再具备效力。
```

**历史归档**：`docs/STATUS-HISTORY.md`（原「当前状态」全文 + 已撤回结论清单）

| 已撤回结论 | 现行口径 |
|---|---|
| A0 通过（10/10 PASS） | **A0 未结项** |
| `A0-CLEANUP` PASS（174143Z） | FAIL / INSUFFICIENT |
| `1326` 证明跨账户启动成功 | 仅证明 API 可达 |
| read-only 可作 Reviewer 安全边界 | 不成立 |

**未删除、未覆盖、未篡改**任何历史报告与证据文件。

---

## 9. 修改文件清单

| # | 文件 | 字节 | SHA256（LF blob） | 变更 |
|---|---|---|---|---|
| 1 | `runtime-001/impl/r46-judge.ps1` | **16,872** | `BCEEE213…8633` | 严格布尔/集合/数值判定 + `Get-AssertionSummary` |
| 2 | `runtime-001/impl/r46-verify.ps1` | **7,075** | `816BF7D6…5226` | 接入共享汇总与严格判定 |
| 3 | `runtime-001/impl/r47-executor-recheck.ps1` | **9,602** | `C84FAF5B…9C3A` | 接入共享汇总 |
| 4 | `runtime-001/impl/r48-counterexample-test.ps1` | **9,741** | `76E0269A…A472` | 新增，28 例反例 |
| 5 | `runtime-001/impl/r48-negative-selftest.ps1` | **5,209** | `9FB4807E…F4C0` | 新增，六态负向自检 |
| 6 | `runtime-001/impl/tools/r48-credscan.js` | **2,943** | `AE2A5F48…05A6` | 新增，凭据标识符扫描器 |
| 7 | `runtime-001/07_identity/RUNTIME-48_判定器最终收敛报告.md` | — | — | 本文 |
| 8 | `runtime-001/07_identity/RUNTIME-48_凭据注入只读调查报告.md` | — | — | 凭据调查 |
| 9 | `docs/STATUS-HISTORY.md` | — | — | 新增，历史归档 |
| 10 | `README.md` | — | — | 状态收敛至 10 行 |
| 11 | `runtime-001/impl/a0-probe-run.ps1` | 49,918 | `77A004AD…6B54` | **未改动** |

### 9.1 身份说明

字节数与 SHA256 均为 **LF 仓库 blob 身份**（`git cat-file blob` 实测）；Windows 检出会因 `core.autocrlf` 转为 CRLF，字节数增加（每行 +1），内容一致。

---

## 10. 测试命令、退出码与证据路径

| 测试 | 命令 | 退出码 | 证据 |
|---|---|---|---|
| 反例套件（28 例） | `powershell -NoProfile -ExecutionPolicy Bypass -File .\r48-counterexample-test.ps1` | **0** | `evidence/a0-r48/r48-counterexamples-20261204T053858Z.{json,md}` |
| 负向自检（六态） | `... -File .\r48-negative-selftest.ps1` | **0** | `evidence/a0-r48/negative-selftest/r48-negative-selftest-20261204T053858Z.{json,md}` |
| 负向自检反转证明 | 同上（期望改 `FAIL`） | **1** | `evidence/a0-r48/negative-selftest/inverted/` |
| 历史终判 | `... -File .\r46-verify.ps1` | **0** | `evidence/a0-r46/r46-verify-20261204T053858Z.{json,md}` |
| 执行器复核 | `... -File .\r47-executor-recheck.ps1` | **0** | `evidence/a0-r47/r47-executor-recheck-20261204T053859Z.{json,md}` |
| 凭据标识符扫描 | `node .\tools\r48-credscan.js "F:\DeepSeek Harness\resources\app.asar"` | 0 | 本文 §7 + 报告 |

---

## 11. 未解决事项

| 项 | 状态 | 说明 |
|---|---|---|
| A0 跨账户实测 | 待授权 | 需管理员执行（本任务禁止） |
| `C:\Users\dsh-probe` 残留 | 待重启清理 | `UsrClass.dat` 锁定 |
| `T-JOB-03` Main 崩溃回收 | **BLOCKED** | 需独立看门狗，另案 |
| OS 级隔离 | 未验证 | 依赖 A1 落地 |
| A1 账户池 / 组 / ACL | 未创建、未修改 | 需独立审批 |
| 凭据方案落地 | 待确认 | S1 推荐，需负责人拍板 |

---

## 12. 边界自证

| 项 | 值 |
|---|---|
| 创建/删除账户 | 否（`dsh*` 账户 0） |
| 创建/删除组 | 否（`DSH*` 组 0） |
| `F:\DSH\DSH-DATA` | 未创建 |
| ACL / Deny ACE 修改 | 否（`F:\DSH` / `F:\` / `Harness` Deny 均 0） |
| 系统安全策略 | 未修改 |
| 真实凭据写入 | 否 |
| 真实 Worker / Reviewer | 未启动 |
| 真实模型任务 | 未发起 |
| A0 正常模式 | 未执行 |
| 历史证据篡改 | 否（只读重判） |

---

## 13. 停止点

RUNTIME-48 完成并提交后**立即停止**，等待负责人独立复核。

不推进 A0、不推进 A1、不创建账户、不修改 ACL。

**最终验收原则：RUNTIME-48 PASS ≠ A0 PASS ≠ OS 隔离 PASS ≠ A1 获批。**
