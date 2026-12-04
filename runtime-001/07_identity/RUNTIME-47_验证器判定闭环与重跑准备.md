# RUNTIME-47 A0 验证器判定闭环与最终重跑准备

**任务编号**：`DSH-RUNTIME-47`
**基线**：`main@c19fefe`
**执行时间**：2026-12-04 13:19–13:26（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（非提权，Medium IL）
**性质**：验证器判据修复 + 反例测试 + 执行器复核 + 历史证据终判。**未执行 A0**、未创建账户/组、未改 ACL、未建 `DATA_ROOT`。

---

## 0. 结论速览

| 问题 | 状态 |
|---|---|
| R47-01 T-JOB-02 重判逻辑（字段存在≠值正确） | ✅ 已修，反例 10 例覆盖 |
| R47-02 A0-CLEANUP 重判逻辑（含 DEFERRED） | ✅ 已修，反例 8 例覆盖 |
| R47-03 反例测试 | ✅ **21/21 PASS**（覆盖 12 项要求 + 9 项加固） |
| R47-04 执行器复核 | ✅ 静态 32 项 + 行为 6 项 **全 PASS**（含负向自检） |
| 三轮历史证据终判 | ✅ 已重判，**A0 无一项合格 PASS** |
| **A0 是否可重跑** | ✅ **具备条件**（见 §6.1） |
| `T-JOB-03` | ⛔ 仍 **BLOCKED** |
| A1 | ⛔ 仍**未获批准** |

---

## 1. R47-01：T-JOB-02 重判逻辑修复

### 1.1 原判据的漏洞

旧版只要「PID 列表字段存在 + `resumeOk=true`」就判 PASS —— **把字段存在当成值正确**：

```powershell
$hasList = ($null -ne (Get-DetailValue $d 'jobPidsBefore')) -or
           ($null -ne (Get-DetailValue $d 'jobPidListOk'))
$judgedStatus = if (-not $hasList) { 'INSUFFICIENT_EVIDENCE' }
                elseif ($null -eq $resumeOk) { 'INSUFFICIENT_EVIDENCE' }
                elseif (-not $resumeOk) { 'NOT_VERIFIED' }
                else { 'PASS' }
```

`terminateJobOk=false`、`jobPidsAfter` 非空、`ownerIsProbe=false` 全都会被判 PASS。

### 1.2 新判据（八项全满足才 PASS）

| 条件 | 字段 |
|---|---|
| 已入 Job | `assignOk = true` |
| 已恢复线程 | `resumeOk = true` |
| 终止成功 | `terminateJobOk = true` |
| 属主为探针 | `ownerIsProbe = true` |
| PID 列表可读 | `jobPidListOk = true` |
| 终止前非空 | `jobPidsBefore` 至少 1 个 |
| 终止后为空 | `jobPidsAfter` 为 0 |
| 捕获 PID 均已消失 | `pidsStillAliveAfterKill` 为空 |

**四态区分**：

| 状态 | 触发条件 |
|---|---|
| `INSUFFICIENT_EVIDENCE` | 八项字段任一缺失（并列出 `missingFields`） |
| `NOT_VERIFIED` | `jobPidListOk=false`（无法观测）或 `resumeOk=false`（树未产生） |
| `FAIL` | `assignOk=false` / `ownerIsProbe≠true` / `terminateJobOk=false` / `jobPidsBefore` 为空 / `jobPidsAfter` 非空 / `pidsStillAliveAfterKill` 非空 |
| `PASS` | 全部满足 |

判定顺序刻意先「不可观测」后「已观测违规」，保证不会把无法观测误报成 FAIL、也不会把违规漏判成 PASS。

---

## 2. R47-02：A0-CLEANUP 重判逻辑修复

### 2.1 原判据的漏洞

旧版只看 `accountDeleted` + `profileDirsLeft`，**完全不看 `failedDirs` / `deferred` / `remainingDirs`**，且没有 `DEFERRED` 状态。

### 2.2 新判据

必需字段（缺一即 `INSUFFICIENT_EVIDENCE`）：
`accountDeleted`、`profileDirsLeft`、`removed`、`failedDirs`、`deferred`、`remainingDirs`

| 状态 | 触发条件 |
|---|---|
| `FAIL` | `accountDeleted≠true`；或 `failedDirs` 非空；或 `remainingDirs` 非空；或 `profileDirsLeft>0`（仍在 `dsh-probe*` 命名空间内） |
| `DEFERRED` | 上述均不违规，但 `deferred` 非空 —— **延迟不等于完成** |
| `PASS` | 账户已删 + `profileDirsLeft=0` + `failedDirs` 空 + `deferred` 空 + `remainingDirs` 空 |
| `INSUFFICIENT_EVIDENCE` | 必需字段缺失；同时**仍报告可观测的不合格项**（`disqualifiers`），避免"字段缺失"被误读成"可能通过" |

**关键语义**：真正的延迟清理会把目录**改名移出** `dsh-probe*` 命名空间，所以 `profileDirsLeft` 应为 0。若 `profileDirsLeft>0` 且 `deferred` 非空，判 **FAIL**（自相矛盾）。

---

## 3. R47-03：反例测试（21/21 PASS）

工具：`impl/r47-counterexample-test.ps1`（8,698 B / `ABB55F…3A4A`）

**方法**：反例与真实历史证据走**同一套判定函数**（`r46-judge.ps1`），断言的是**最终 verdict**，不是源码里是否出现某个关键词。fixture 只存在于测试脚本内，**未触碰任何历史证据文件**。

### 3.1 覆盖任务书 12 项要求

| # | 任务书要求 | 用例 | 期望 | 实际 |
|---|---|---|---|---|
| 1 | PID 列表存在但 `terminateJobOk=false` | `JOB02-01` | FAIL | **FAIL** ✅ |
| 2 | 终止后仍有 PID | `JOB02-02` | FAIL | **FAIL** ✅ |
| 3 | `resumeOk=true` 但 `assignOk=false` | `JOB02-03` | FAIL | **FAIL** ✅ |
| 4 | `ownerIsProbe=false` | `JOB02-04` | FAIL | **FAIL** ✅ |
| 5 | `jobPidListOk=false` | `JOB02-05` | NOT_VERIFIED | **NOT_VERIFIED** ✅ |
| 6 | `jobPidsBefore` 为空 | `JOB02-06` | FAIL | **FAIL** ✅ |
| 7 | `failedDirs` 非空 | `CLEAN-01` | FAIL | **FAIL** ✅ |
| 8 | `deferred` 非空 | `CLEAN-02` | DEFERRED | **DEFERRED** ✅ |
| 9 | `remainingDirs` 非空 | `CLEAN-03` | FAIL | **FAIL** ✅ |
| 10 | 必要字段缺失 | `JOB02-09` / `CLEAN-06` | INSUFFICIENT | **INSUFFICIENT** ✅ |
| 11 | 全部满足 | `JOB02-10` / `CLEAN-07` / `STDIO-02` | PASS | **PASS** ✅ |
| 12 | 延迟条件满足但未完成 | `CLEAN-08` | DEFERRED | **DEFERRED** ✅ |

### 3.2 额外加固 9 例

| 用例 | 场景 | 期望 | 实际 |
|---|---|---|---|
| `JOB02-07` | `pidsStillAliveAfterKill` 非空 | FAIL | ✅ |
| `JOB02-08` | `resumeOk=false` | NOT_VERIFIED | ✅ |
| `CLEAN-04` | `accountDeleted=false` | FAIL | ✅ |
| `CLEAN-05` | `profileDirsLeft=1` | FAIL | ✅ |
| `CROSS-01` | `WAIT_TIMEOUT` + `259` | NOT_VERIFIED | ✅ |
| `STDIO-01` | 有标记但 `owner=null` | FAIL | ✅ |

**结果**：`CounterExamples=21/21 ALL PASS`
证据：`evidence/a0-r47/r47-counterexamples-20261204T052200Z.{json,md}`

---

## 4. R47-04：A0 执行器复核

工具：`impl/r47-executor-recheck.ps1`（9,396 B / `209F74…CD3E`）

### 4.1 静态断言 32 项 —— 全部 PASS

| 类别 | 断言 |
|---|---|
| R46-04 | `no_keepaccount_parameter` / `no_keepaccount_docblock` / `no_keepaccount_branch` / `finally_cleanup_unconditional` |
| R46-01 | `cross01_requires_wait_object_0` / `cross01_requires_exit_observed` / `cross01_rejects_259` / `cross01_requires_zero_exit` / `cross01_timeout_is_not_pass` |
| R46-02 | `stdio_owner_captured_while_alive` / `stdio01_requires_all` / `stdio02_owner_captured_while_alive` / `stdio02_requires_all` |
| R46-03 | `job02_uses_queryinformationjobobject` / `reads_pid_list_before` / `reads_pid_list_after` / `validates_resume_thread` / `checks_each_captured_pid` / `requires_empty_after` / `unreadable_is_not_verified` / `no_image_name_count` / `no_fixed_sleep_as_proof` |
| 清理语义 | `cleanup_three_state` / `deferred_never_prints_a0_done` / `a0_done_only_after_cleanup_ok` |
| 证据字段 | `emits_cross01_waitresult` / `emits_cross01_exitobserved` / `emits_stdio_exited` / `emits_job02_pid_arrays` / `emits_job02_jobpidlistok` / `emits_cleanup_full_fieldset` |

### 4.2 行为断言 6 项 —— 全部 PASS（非提权、安全）

| 断言 | 观测 |
|---|---|
| `normal_mode_aborts_not_elevated` | `A0_ABORT=NOT_ELEVATED`，exit **3** |
| `normal_mode_created_no_evidence` | 前后快照 `evidence_added=0` |
| `cleanuponly_ran` | 输出 `A0_CLEANUP_ONLY=1` |
| `cleanuponly_created_no_files` | `evidence_added=0` |
| `cleanuponly_reports_reason` | 输出 `why :` 行 |
| `cleanuponly_declares_fs_neutral` | `FS_WRITES=none` / `INCOMPLETE` |

### 4.3 负向自检（验证校验器本身不是恒真）

故意把 `job02_no_image_name_count` 断言反转后运行：

```
allPassed=False  staticPassed=False
failed_check=job02_no_image_name_count
neg_exit=1
```

证据：`evidence/a0-r47/negative-selftest/`

> 这一步很重要：**证明校验器会失败**，不是永远打印 PASS。

### 4.4 一处实际缺陷已修

复检发现 `r47-executor-recheck.ps1` 的汇总逻辑有 bug：

```powershell
$staticPassed = -not @($static.Values | Where-Object { -not $_ })   # ❌
```

`-not @(...)` 是**单值运算**，单元素数组会被当作其唯一元素处理 —— 即使某项为 `$false`、其余为 `$true`，也会得出 `True`。已改为按 `Count` 判定，并经负向自检确认。

> 同时 `emits_stdio_exited` 断言因空格不匹配误报 FAIL，已改为 `exited\s+=\s+\[bool\]\$exited01`。

---

## 5. 三轮历史证据最终重判

工具：`impl/r46-verify.ps1`（6,828 B / `CB061B…A9D9`，已改为复用 `r46-judge.ps1`）
证据：`evidence/a0-r46/r46-verify-20261204T052200Z.{json,md}`

**只读重判，未修改任何历史 `results.jsonl`。**

### 5.1 终判表

| 测试 | `043633Z` | `044120Z` | `045503Z` |
|---|---|---|---|
| `T-CROSS-01` | **INSUFFICIENT_EVIDENCE** | **NOT_VERIFIED** | **NOT_VERIFIED** |
| `T-STDIO-01` | **FAIL**（owner=null） | **FAIL**（owner=null） | **FAIL**（owner=null） |
| `T-STDIO-02` | **FAIL**（owner=null） | **FAIL**（owner=null） | **FAIL**（owner=null） |
| `T-JOB-01` | **FAIL**（owner=null） | PASS | PASS |
| `T-JOB-02` | **INSUFFICIENT_EVIDENCE** | **INSUFFICIENT_EVIDENCE** | **INSUFFICIENT_EVIDENCE** |
| `T-REC-01` | PASS | PASS | PASS |
| `A0-CLEANUP` | **INSUFFICIENT_EVIDENCE** | **INSUFFICIENT_EVIDENCE** | **INSUFFICIENT_EVIDENCE** |

`20261203T174143Z` 全部为 **INSUFFICIENT_EVIDENCE**（该轮 `win32=3`，无有效字段）。

### 5.2 判据收紧带来的口径变化（如实记录）

| 项 | R46 旧判 | R47 新判 | 原因 |
|---|---|---|---|
| `T-STDIO-01/02` | INSUFFICIENT_EVIDENCE | **FAIL** | `owner` 字段**已记录且值为 `null`** → 属"已观测到不满足"，不是"字段缺失" |
| `T-JOB-01`（043633Z） | INSUFFICIENT_EVIDENCE | **FAIL** | 同上（`owner=null` 已记录） |
| `A0-CLEANUP`（三轮） | FAIL | **INSUFFICIENT_EVIDENCE** | 缺 `removed`/`deferred`/`remainingDirs` 三个必需字段；但 `disqualifiers` 仍记录 `profileDirsLeft=1`、`failedDirs` 非空 —— **无论如何都不可能是 PASS** |

### 5.3 A0 最终状态

| 项 | 结论 |
|---|---|
| **A0** | ⛔ **未结项**。无一项跨账户测试取得合格 PASS |
| 有合格证据的项 | `T-CROSS-02`（属主身份，三轮一致）、`T-CROSS-04`（句柄终止）、`T-JOB-01`（后两轮）、`T-REC-01`（三轮） |
| `T-JOB-03`（Main 崩溃回收） | ⛔ **BLOCKED**（`KILL_ON_JOB_CLOSE` 不可靠，需独立看门狗；本轮未涉及） |
| OS 级隔离 | 未验证（探针无任何隔离授权） |
| A1 | ⛔ **未获批准** |

---

## 6. 交付报告要求项

### 6.1 A0 是否具备重新执行条件

**具备。** 条件清单：

| 前置条件 | 状态 |
|---|---|
| 执行器判据符合 R46/R47 | ✅ 32 项静态断言全 PASS |
| 执行器行为正确（非提权路径） | ✅ 6 项行为断言全 PASS |
| 校验器能被证伪 | ✅ 负向自检 exit=1 |
| 反例测试覆盖判据 | ✅ 21/21 PASS |
| 残留探针账户 | 0（`dsh*` 账户 = 0） |
| 残留 `dsh-probe*` 目录 | 1（`C:\Users\dsh-probe`，`UsrClass.dat` 锁定，重启后可清） |
| `DSH*` 组 / `DATA_ROOT` | 0 / 未创建 |

> 残留目录不影响重跑：v10 会用 `dsh-probe*` 通配枚举并在提权下走 `Win32_UserProfile` 删除；若仍被占用则记 `DEFERRED`，不阻断测试项。

### 6.2 管理员执行 A0 的准确命令

**Step 1** — 提权（会弹 UAC）：

```powershell
Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass' -Verb RunAs
```

**Step 2** — 在管理员 PowerShell 中执行：

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1
```

### 6.3 三种结果的判断方式

| 末行 | 退出码 | 含义 | 判定动作 |
|---|---|---|---|
| `A0_DONE=1 evidence=...` | 0 | 10 项跑完、账户与 profile 全部清除 | 用 `r46-verify.ps1` 复核该证据目录，确认 `T-CROSS-01`/`T-STDIO-01/02`/`T-JOB-02` 均为 PASS |
| `A0_PARTIAL=profile_cleanup_deferred_to_reboot` | 7 | 测试完成、账户已删，profile 因 `UsrClass.dat` 锁定延迟 | **测试结论仍有效**；清理按维护流程在重启后处理 |
| `A0_FAIL=cleanup_incomplete` | 6 | 真实清理失败 | 按输出 `why:` 行处理；**不得当作成功** |
| `A0_ABORT=NOT_ELEVATED` | 3 | 未提权 | 重新提权 |

**逐项复核口径**（重跑后必须用验证器看，不看控制台颜色）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\r46-verify.ps1
```

### 6.4 `T-JOB-03` 是否仍 BLOCKED

**是，仍 BLOCKED。** 本轮未涉及 Main 崩溃回收，未做任何相关验证，不得宣称解决。

### 6.5 A1 是否仍未获批准

**是，仍未获批准。** `RUNTIME-38` 状态保持 `DRAFT - 不具备提交条件`，A1 规模与权限矩阵不变，仅入口条件待 A0 合格证据满足。

---

## 7. 交付物清单

| # | 交付物 | 位置 | 字节 / SHA256（LF blob） |
|---|---|---|---|
| 1 | 判定库（共享纯函数） | `runtime-001/impl/r46-judge.ps1` | 13,507 / `2FE04332…75F2` |
| 2 | 历史证据重判器（已复用判定库） | `runtime-001/impl/r46-verify.ps1` | 6,828 / `CB061BAD…A9D9` |
| 3 | 反例测试脚本 | `runtime-001/impl/r47-counterexample-test.ps1` | 8,698 / `ABB55FF4…3A4A` |
| 4 | 执行器复核脚本 | `runtime-001/impl/r47-executor-recheck.ps1` | 9,396 / `209F7410…CD3E` |
| 5 | A0 执行器（v10，未改动） | `runtime-001/impl/a0-probe-run.ps1` | 49,918 / `77A004AD…6B54` |
| 6 | 反例测试结果 | `evidence/a0-r47/r47-counterexamples-*.{json,md}` | — |
| 7 | 执行器复核结果 + 负向自检 | `evidence/a0-r47/r47-executor-recheck-*.{json,md}`<br>`evidence/a0-r47/negative-selftest/` | — |
| 8 | 历史证据终判 | `evidence/a0-r46/r46-verify-20261204T052200Z.{json,md}` | — |
| 9 | 本报告 | `RUNTIME-47_验证器判定闭环与重跑准备.md` | — |

### 7.1 测试结果汇总

| 测试 | 结果 |
|---|---|
| `r47-counterexample-test.ps1` | **21/21 PASS**，exit 0 |
| `r47-executor-recheck.ps1` | 静态 32/32 + 行为 6/6 PASS，exit 0 |
| 负向自检（断言反转） | `allPassed=False`，exit **1**（证明校验器可被证伪） |
| `r46-verify.ps1` | 14 项断言 PASS，历史重判完成，exit 0 |
| Parser（5 个脚本） | 全部 **PARSE OK** |

### 7.2 未解决事项

| 项 | 状态 |
|---|---|
| A0 跨账户实测 | 待管理员重跑（本任务禁止执行） |
| `C:\Users\dsh-probe` 残留 | `UsrClass.dat` 锁定，重启后清 |
| `T-JOB-03` Main 崩溃回收 | **BLOCKED** |
| OS 级隔离 | 未验证 |
| A1 审批 | 未提交 |

---

## 8. 边界自证

| 项 | 值 |
|---|---|
| 是否创建账户/组 | 否（`dsh*` 账户 0、`DSH*` 组 0） |
| 是否修改 ACL | 否（`F:\DSH` / `F:\` / `Harness` Deny 均 0） |
| 是否创建 `DATA_ROOT` | 否 |
| 是否执行 A0 正常模式 | **否** |
| 是否修改历史原始证据 | **否**（重判器只读） |
| 是否新增治理规范轮次 | 否 |
| 是否扩展 A1 设计 | 否 |

---

## 9. 停止点与后续路径

本轮已完成代码修复、反例测试、执行器复核、历史证据终判、文档同步与提交推送，**至此停止**。

固定路径（与负责人指示一致）：

| 步骤 | 内容 | 入口条件 |
|---|---|---|
| **R47** | 验证器修复 + 反例测试 | ✅ 本轮完成 |
| **A0** | 一次正式管理员实测 | 负责人授权 → §6.2 命令 |
| **A1** | 独立审批（账户池 + 2 组 + 3 账户） | A0 取得合格证据 |
| **最小真实编排闭环** | Main 拆任务 → 派发 → 隔离 Worker 执行 → 证据落盘 → Reviewer 复核 → Main ACCEPTED → MERGED | 隔离边界验证通过 |

> 近期完成标准应是「一个能真正跑通的闭环」，不是「规范写完」。
> 本轮的 R47 测试 PASS **只代表验证器可信**，**不代表 A0 实测通过**；A0 结论只能来自管理员实际运行产生的 `results.jsonl`。
