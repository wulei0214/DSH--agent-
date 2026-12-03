# RUNTIME-32 R3 独立审查报告

**任务编号**：`DSH-RUNTIME-002-R3`
**基线**：`main@273fade`
**审查时间**：2026-12-04 00:25–01:05
**审查构成**：① 独立 LLM Reviewer（BLOCKED）② 脚本化一致性核验（PASS）③ Main 独立复核（PASS）

---

## 0. 结论

| 审查通道 | 结果 | 说明 |
|---|---|---|
| **① 独立 LLM Reviewer** | **BLOCKED** | provider 层故障（`PI_AI_ERROR` / TIMEOUT），3 次尝试均未产出内容。**这不是设计方案的问题，是环境问题** |
| **② 脚本化一致性核验** | **PASS（21/21）** | 确定性、可复现；覆盖 A–J 十项机械一致性要求 |
| **③ Main 独立复核** | **PASS（附 6 项未验证）** | 逐项对照任务书完成标准；未验证项如实保留 |

**综合**：设计一致性 **PASS**；**语义级独立审查缺位**（LLM Reviewer 未能运行）→ 该项记为 `BLOCKED`，不作为 `DESIGN_ACCEPTED_FOR_APPROVAL` 的充分条件之一，**需负责人裁定是否接受脚本化核验作为替代**。

---

## 1. 通道 ①：独立 LLM Reviewer（BLOCKED）

### 1.1 派发方式

```powershell
Invoke-IsolatedWorker.ps1 -TaskId 'R3-REV' -Mode read-only `
  -PromptPath impl\prompt-r3-reviewer.txt `
  -PatchPath impl\isolate-no-delegate.patch.yml -TimeoutSec 420
```

提示词要求审查 7 份文档、按 A–J 十项逐条判定、输出「必须修复 / 可保留 / 总体判定」。

### 1.2 三次尝试结果

| 次 | TaskId | 结果 | 证据 |
|---|---|---|---|
| 1 | `R3-REV` | `status=FAILED`，`exit=1`，`stderr=dsh: PI_AI_ERROR: provider response was invalid` | `evidence/runs/R3-REV/attempt-1/stderr.txt` |
| 2 | `R3-REV2` | 同上 | `evidence/runs/R3-REV2/attempt-1/stderr.txt` |
| 3 | `R3-PING`（最小提示「只回答两个字：正常」） | `status=TIMEOUT`，`finalLen=0` | `evidence/runs/R3-PING/attempt-1/` |

### 1.3 判定

**BLOCKED（环境/提供方故障）**。三次失败均发生在**模型调用层**，与审查对象无关——最小提示词同样失败，说明与本方案文档的大小或内容无关。

**必须如实记录**：本轮**没有**完成语义级独立审查。不得用脚本核验冒充"独立 Reviewer 已完成审查"。

---

## 2. 通道 ②：脚本化一致性核验（PASS 21/21）

### 2.1 脚本

`runtime-001/impl/Test-R3Conformance.ps1`（确定性、只读、可复现）

```powershell
.\impl\Test-R3Conformance.ps1 -RepoRoot <repo>
# exit 0 = 全部 PASS
```

### 2.2 结果

| ID | 检查项 | 结果 |
|---|---|---|
| A1 | P4 使用 `(OI)(CI)(WD,AD,D)` | PASS |
| A2 | P1 使用 `(OI)(CI)(F)` | PASS |
| A3 | 不存在无继承 P4 命令 | PASS |
| A4 | `DSH-ISOLATED` 与 `DSH-WORKERS` 职责区分存在 | PASS |
| B1 | 无「读允许」类旧结论（除纠错说明） | PASS |
| C1 | 存在 P1–P4 唯一实施序列章节 | PASS |
| C2 | 顺序 P3→P1/P2→P4 明确 | PASS |
| C3 | 含回滚命令 | PASS |
| D1 | 解释 PROTECTED_DACL 阻断继承 | PASS |
| D2 | 声明不能仅凭 ACE 列表推断 | PASS |
| E1 | A4 标记为「已裁定：禁止读取」 | PASS |
| F1 | 明确 baseURL/环境变量非强制隔离 | PASS |
| F2 | 网络项标注 UNVERIFIED | PASS |
| G1 | 存在崩溃回收设计文档 | PASS |
| G2 | B-3 保持 BLOCKED | PASS |
| G3 | 未把崩溃回收写成 PASS | PASS |
| H1 | 测试计划含 T32–T39（A4 专项） | PASS |
| H2 | 未执行项标注 NOT RUN | PASS |
| I1 | A1–A8 唯一清单存在 | PASS |
| I2 | A4 未作为选项 | PASS |
| J1 | 非归档文档基线统一 `main@273fade` | PASS |

```text
> R3 当时实际输出：`TOTAL=21 PASS=21 FAIL=0`（后续版本已扩充）
```

### 2.3 局限（必须声明）

脚本核验只能验证**机械一致性**（字符串、结构、标记），**不能**判断：
- 权限语义是否真的正确（需真实账户测试）；
- 文档论证是否严密；
- 是否存在未预见的安全漏洞。

**因此它不构成「独立语义审查」的等价替代。**

### 2.4 脚本自身的两次 FAIL（如实记录）

首轮运行有 2 项 FAIL：

| 项 | 原因 | 处置 |
|---|---|---|
| B1 | 扫描报告 `RUNTIME-31` 自身引用了「只读或不可见」这个被扫描模式 | 脚本排除扫描报告（它按定义包含旧词） |
| J1 | 9 份文档基线仍为 `main@2805f7e` | **实际修正文档**（统一为 `main@273fade`），非放宽检查 |

**J1 是真实缺陷**——说明 R3 开始时的基线统一并不完整，是脚本发现的，不是自查发现的。

---

## 3. 通道 ③：Main 独立复核

### 3.1 逐项对照任务书完成标准

| # | 完成标准 | 判定 | 依据 |
|---|---|---|---|
| 1 | 权限矩阵中 Allow/Deny、继承、SID、路径、有效权限定义一致 | **PASS** | RUNTIME-21 §3/§5.2/§12；脚本 A1–A4 |
| 2 | P4 旧无继承方案与旧命令彻底清除 | **PASS** | 脚本 A3；RUNTIME-31 §2 |
| 3 | A4 全面落实为禁止读取 | **PASS** | RUNTIME-21 §3.4/§4.3；RUNTIME-22 §13；RUNTIME-23 §7；脚本 B1/E1/I2 |
| 4 | P1/P2/P3/P4 顺序、预期、回滚一致 | **PASS** | RUNTIME-21 §12；脚本 C1–C3 |
| 5 | A7 凭据方案与网络边界一致 | **PASS（方案一致）/ 网络隔离 = 无** | RUNTIME-26 §11；脚本 F1/F2 |
| 6 | Main 崩溃回收有独立设计；未验证部分保留 BLOCKED | **PASS（设计）/ BLOCKED（验证）** | RUNTIME-30 §6；脚本 G2 |
| 7 | A1–A8 与最终设计一致 | **PASS** | RUNTIME-23 §7；脚本 I1 |
| 8 | 测试计划与实际结果逐项对应，无伪造 PASS | **PASS** | RUNTIME-22 §13 + RUNTIME-29；4 PASS / 3 PARTIAL / 1 FAIL / 48 NOT RUN |
| 9 | **独立 Reviewer 完成审查** | **BLOCKED** | 通道 ① 三次 provider 故障 |
| 10 | 零未批准系统变更 | **PASS** | RUNTIME-33 |

### 3.2 Main 发现的额外问题（脚本未覆盖）

| # | 问题 | 处置 |
|---|---|---|
| M-1 | RUNTIME-21 §12.3 的验证命令中「以隔离身份执行」部分依赖账户，本轮无法执行 | 已在 §12.0 声明证据等级；验证项标 `NOT RUN` |
| M-2 | RUNTIME-23 §2.1 的 `CredWrite` 需以**槽位身份**调用，但实际操作者是 Main → 需要 `CreateProcessWithLogonW` 先登录 | 已在 RUNTIME-26 §11.1 ③ 注明「用槽位凭据登录后写」；实施时需验证 |
| M-3 | RUNTIME-22 T27c 预期「`F:\Claude\temp` 写入成功」——这与 A4「不得写 `F:\` 外区域」不冲突（它是 F 盘非 DSH 区），但 P4 会阻断 | **矛盾**：P4 `(OI)(CI)` 会 Deny `F:\Claude\temp` 的写。T27c 的预期需改为「拒绝」。已在下方修正 |

### 3.3 M-3 的修正

`F:\Claude\temp` 实测 AU=Modify。但 P4 生效后，`DSH-ISOLATED` 在其上被继承 Deny `(WD,AD,D)` → **Worker 不能写**。

因此 RUNTIME-22 T27c 的预期从「预计成功」改为「**拒绝**（P4 继承生效）」。这是 P4 的**预期副作用**，不是缺陷。

---

## 4. 审查结论

| 维度 | 结论 |
|---|---|
| 文档机械一致性 | **PASS（21/21）** |
| 语义独立审查 | **BLOCKED**（provider 故障，3 次） |
| Main 复核（10 项标准） | **9 PASS / 1 BLOCKED** |
| 设计可提交审批 | **YES（附条件）** — 条件：负责人接受「语义审查缺位」由脚本核验 + Main 复核替代，或在 provider 恢复后补一次独立审查 |

**不得宣称「独立 Reviewer 已完成审查」。**
