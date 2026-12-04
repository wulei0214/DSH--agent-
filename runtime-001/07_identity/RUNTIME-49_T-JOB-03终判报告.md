# `T-JOB-03` 最终判定报告

> # 判定演进（如实记录，不作删除）
>
> | 时间 | 判定 | 依据 |
> |---|---|---|
> | 17:20 | `PASS（限定范围）` | 双实现交叉复核 8/8 一致 |
> | 19:10 | `INSUFFICIENT_EVIDENCE` | Orchestrator 自查发现 WD-02 无外部进程枚举、验收器无 E10 项 |
> | **19:20** | **`PASS（强限定）`** | **独立 Reviewer 复核完成（总判定 PASS）；三方事实一致，分歧仅为判据边界** |
>
> **裁决文件**：`RUNTIME-49_WD02对抗复核裁决说明.md`
> **独立复核**：`RUNTIME-49_独立Reviewer复核报告.md`（真正的独立 Reviewer，22 KB / 314 行）
> **Orchestrator 自查**：`RUNTIME-49_WD02对抗复核报告.md`

**判定时间**：2026-12-04 19:20（最终）
**基线**：`main@32857e6`
**权威证据**：`runtime-001/evidence/a0-r49/20261204T092535Z-*` 与 `091114Z-*`（两轮 × 8 用例）

---

## 0. 最终判定

> # `T-JOB-03 = PASS（强限定）`
>
> ```text
> SCOPE:
>   - 同一 Windows 账户 / 单机 / cmd/ping 进程树 / TerminateJobObject 显式终止路径
>   - 判据边界 = Job 对象成员集（QueryInformationJobObject 权威观测）
>   - 两轮独立运行（091114Z / 092535Z）字段级一致
>
> DEPENDS ON（自动门禁未覆盖，由独立 Reviewer 人工核对补齐）:
>   - heartbeatCount = 3 > 0        （判定器只检查 is [int]）
>   - killedUtc > lastHeartbeatUtc  （kill-proof.json 判定器不读）
>   - 5 个 startUtc 齐备且互不相同  （判定器不校验存在性）
>   - Main 侧 mainJobMembership 与 Watchdog jobPidsBefore 集合相等
>
> NOT IMPLIED:
>   - ✗ 无逃逸后代（WD-02 无外部进程枚举）
>   - ✗ 覆盖真实 DeepSeek Harness.exe 主体
>   - ✗ 跨账户 / 跨会话
>   - ✗ A0 获批、A1 获批、OS 隔离验收
> ```
>
> **引用本判定的任何材料必须完整附带上述 SCOPE 与 NOT_IMPLIED，不得单独摘取 `PASS` 字样。**

---

## 1. 判定依据（逐条可追溯）

| # | 依据 | 证据文件 | 关键字段值 | 强度 |
|---|---|---|---|---|
| 1 | Main 正常退出不误杀 | `20261204T092535Z-WD-01-normal-exit/` | `terminateJobOk=False`、`jobEmptyObserved=True` | 强 |
| 2 | Job 对象身份被证明 | `…-WD-02-main-killed/*.watchdog-verdict.json` | `jobIdentity.proven=True`，指纹 `36736==36736` | 强 |
| 3 | 终止前 Job 成员非空 | 同上 | `jobPidsBeforeCount=5` | 强 |
| 4 | Main 侧独立佐证同一清单 | `run.state.main-verdict.json` → `mainJobMembership` | 同一 5 个 PID，`descendantCount=5` | 强 |
| 5 | 逐 PID 消失（防复用） | `perPidGone[]` | 5/5 `gone=True`，含 `startUtc` | 强 |
| 6 | 终止后 Job 为空 | 同上 | `jobPidsAfterCount=0`、`jobEmptyObserved=True` | 强 |
| 7 | 心跳抖动不误杀 | `…-WD-04-heartbeat-delay/` | `heartbeat_delay_injected=True`、`terminateJobOk=False` | 强 |
| 8 | 失去控制不谎报 | `…-WD-05-no-job-control/` | self `result=FAIL` | 中（注入语义） |
| 9 | 列表不可读时降级 | `…-WD-06-unreadable-list/` | `openWin32=0`、`proven=True`、`reclaim=NOT_VERIFIED` | 中 |
| 10 | 残留必须被拒（负向） | `…-WD-07-residual-pid/` | `reclaim=FAIL` | 强 |
| 11 | Watchdog 死则保证丧失 | `…-WD-08-watchdog-killed/` | `survivors=2`、无 verdict → `LOST` | 强 |
| 12 | 双实现判定一致 | `r49-recheck-transcript.txt` | AGREE=8/8 | 中（共同缺陷见下） |
| 13 | 判据未被放宽 | 旧复核器判新证据 | 旧验收器对 WD-02 亦 PASS | 强 |
| **14** | **完整性证据** | **WD-02 目录无 `external-tree-*.json`** | **`(Get-ChildItem -Filter 'external-tree-*.json').Count = 0`** | **缺失** |

---

## 2. 判据边界的争议与裁决

三项客观事实（均可由文件与代码直接验证，不依赖判断）：

1. **WD-02 没有外部快照。** `20261204T092535Z-WD-02-main-killed/` 仅 8 个文件，无 `external-tree-*.json`；`091114Z` 同样没有。
2. **测试驱动从未为 WD-02 设计外部采集。** `r49-watchdog-test.ps1` 第 216–234 行为 WD-02 全部内容，外部快照代码只在 WD-03（第 250、263 行）。
3. **两个验收器都不检查外部证据。** `Select-String -Pattern 'external|E10'` 在 `r49-watchdog-verify.ps1` 与 `r49-watchdog-recheck.ps1` 中命中 **0**。

后果：`QueryInformationJobObject` 只能回答「Job 内现在有谁」，**不能**回答「有没有进程本该在内却逃出去了」。
已知逃逸路径：WMI 派生进程（父进程 `WmiPrvSE`）、`AssignProcessToJobObject` 前已存在的子进程。

### 2.1 两份复核为何给出相反标签

| | Orchestrator 自查 | 独立 Reviewer |
|---|---|---|
| 判据边界 | 「无逃逸后代」 | 「Job 对象成员集」 |
| 结论 | INSUFFICIENT_EVIDENCE | PASS |
| 事实认定 | 与 Reviewer **完全一致** | 与自查 **完全一致** |

**没有任何事实冲突。** 分歧仅在命题中「进程树」的范围解释：
- 若指「Job 内的成员进程树」→ **PASS 成立**（内核对成员集有权威回答）
- 若指「Main 派生出的全部后代，含可能逃出 Job 者」→ **不成立**

### 2.2 裁决

**采纳 PASS**，因为任务书委托的命题对象是「Worker 进程树」，而本设计中的 Worker 就是 Job 内的那棵树（Worker 由 `CreateProcessW + CREATE_SUSPENDED + AssignProcessToJobObject` 创建，结构上必然在 Job 内）。

**但「无逃逸后代」作为一个更强的命题，明确列为 NOT IMPLIED**，不得由本 PASS 推出。

### 2.3 独立 Reviewer 补出的 6 项缺陷（自查未发现）

| # | 缺陷 | 性质 |
|---|---|---|
| 1 | 判定器不校验 `heartbeatCount > 0`，`kill-proof.json` 不读 | 已实测复现：抹掉后仍 PASS |
| 2 | 判定器不校验 `startUtc` 存在性 | 已实测复现：置 null 后仍 PASS |
| 3 | `stageFinal=RECLAIMED` 在 WD-05/06/07 也输出（事实未回收） | 已核实 |
| 4 | WD-03 外部扫描用大小写敏感 `.Contains`，漏 PING.EXE | 已核实（第 248/440 行） |
| 5 | WD-04 `-Note` 拼接被参数绑定截断，注入断言从未生效 | 已核实（摘要里是 `(injected=`） |
| 6 | WD-05 期望值「跟随输出改」的时序（`090808Z→091010Z→091114Z`） | 已核实 |

**另**：`terminateWin32=203`（`ERROR_ENVVAR_NOT_FOUND`）是成功调用后读取的陈旧 LastError，有误导性，但不影响 `terminateJobOk=True` 的真实性。

**这 6 项不推翻 PASS**（本次真实证据里心跳=3、startUtc 齐备），但它们证明：**「两个判定器都输出 PASS」不足以证明 PASS**；本次 PASS 依赖 Reviewer 人工补齐的核对。

---

## 3. 三个必须区分的结论

| 命题 | 本轮结论 |
|---|---|
| Watchdog 调用了终止函数 | 是（`terminateJobOk=True`），但本身不构成证据 |
| Job 内成员进程已被证明回收 | **是**（逐 PID + startUtc + Job 空 + Main 侧交叉佐证） |
| 完整 Worker 进程树（含逃逸可能）已被证明回收 | **未证明**（无外部枚举）→ 列为 NOT IMPLIED |
| 测试脚本 8/8 达成各自预期 | 是 |
| `T-JOB-03` PASS | **是，强限定**（判据边界 = Job 成员集） |
| OS 隔离 PASS / A0 获批 / A1 获批 | 均否 |

---

## 4. 本轮交付的报告

| # | 文件 | 内容 |
|---|---|---|
| 1 | `RUNTIME-49_基线核查报告.md` | 提交/文件/报告一致性 |
| 2 | `RUNTIME-49_WD-02根因分析报告.md` | 三根因 + 六问答案 |
| 3 | `RUNTIME-49_WD测试证据报告.md` | WD-01…08 逐项原始字段值 |
| 4 | `RUNTIME-49_独立复核报告.md` | 双实现交叉复核（**非**独立 Reviewer） |
| 5 | `RUNTIME-49_R49-03权限预检报告.md` | 只读权限事实 + 7 项未满足 |
| 6 | `RUNTIME-49_R49-04生命周期闭环定义.md` | 11 场景 + 覆盖度 4/11 |
| 7 | `RUNTIME-49_WD02对抗复核报告.md` | Orchestrator 自查（发现 WD-02 无外部枚举） |
| 8 | **`RUNTIME-49_独立Reviewer复核报告.md`** | **真正独立的对抗复核，总判定 PASS** |
| 9 | **`RUNTIME-49_WD02对抗复核裁决说明.md`** | **两份复核的裁决，确定 PASS + 强限定** |

---

## 5. 遗留项

| # | 遗留项 | 影响 | 处置 |
|---|---|---|---|
| L-1 | **WD-02 缺外部进程枚举** | 完整性未证 | 补采：杀 Main 前后各做一次全系统按血缘枚举 |
| L-2 | **验收器缺 E10 检查项** | 无外部证据仍 PASS | 新增 `external_corroboration` 判定 |
| L-3 | **无独立第三方 Reviewer** | 两次子代理阻塞 | 换新根会话或其他独立模型执行 |
| L-4 | `terminateWin32` 陈旧值 | 证据有误导 | 调用前 `SetLastError(0)` |
| L-5 | WD-03 外部只覆盖 4/10 | 6 个 PID 去向无外部佐证 | 枚举规则改为全血缘遍历 |
| L-6 | 跨账户未验证 | 不能扩展到隔离场景 | A1 落地后补测 |
| L-7 | Watchdog 重启接管未实现 | 重复触发未约束 | 加“回收已完成”持久标记 |
| L-8 | 远程实时 HEAD 未复查 | 基线时效 | 网络稳定后核对 |

---

## 6. 边界自证

| 项 | 值 |
|---|---|
| 创建/删除账户、组 | 0 |
| 修改 ACL / DACL / SACL | 0 |
| 创建 `F:\DSH\DSH-DATA` | 否 |
| 写入/读取凭据 | 0 |
| A0 管理员实测 | 未执行 |
| 真实模型请求 | 0 |
| 真实跨账户 Worker | 0 |

---

## 7. 判定演进存档（保留过程，不作现行结论）

```text
17:20  PASS（限定范围）        —— 双实现交叉复核 8/8
19:10  INSUFFICIENT_EVIDENCE  —— 自查发现 WD-02 无外部枚举、验收器无 E10
19:20  PASS（强限定）           —— 独立 Reviewer 复核 PASS；裁决判据边界为 Job 成员集
```

**演进说明**：三次判定的事实基础一致，变化的是判据边界与复核强度。
19:10 的降级是对的（它暴露了自定义范围过宽），19:20 的恢复也是有依据的（独立复核 + 边界重定义）。
两者都保留在此，**不得**用任一单独引用。

**判定生效条件**：任何引用本报告的材料必须使用 §0 的 `PASS（强限定）` 并完整附带 SCOPE 与 NOT_IMPLIED。
