# `T-JOB-03` 最终判定报告

> # ⚠ 本判定已于 2026-12-04 19:10 修正
>
> 原判定为 `PASS（限定范围）`。对抗复核（`RUNTIME-49_WD02对抗复核报告.md`）发现：
> **WD-02 用例从未采集外部独立进程枚举**，验收器也不检查该项。
> 因此「Job 内的 5 个进程被回收」有证据，但「完整 Worker 进程树已回收」**不成立**。
>
> **现行判定：`INSUFFICIENT_EVIDENCE`**（见 §0）。原 PASS 判定作废，保留于 §7 作历史记录。

**判定时间**：2026-12-04 17:20 初判 / **19:10 修正**
**基线**：`main@32857e6`
**权威证据**：`runtime-001/evidence/a0-r49/20261204T092535Z-*`（8 用例）、`r49-watchdog-summary-*.json`、`r49-recheck-transcript.txt`
**对抗复核**：`RUNTIME-49_WD02对抗复核报告.md`

---

## 0. 现行判定

> # `T-JOB-03 = INSUFFICIENT_EVIDENCE`
>
> ```text
> SUB-VERIFIED:
>   - Job 对象身份正确（指纹 36736 == 36736，经内核对象属性验证）PASS
>   - Job 内成员终止与逐个消失（5/5，含 startUtc 防 PID 复用）PASS
>   - Main 正常退出不误杀（WD-01/04）PASS
>   - Watchdog 崩溃即失去保证（WD-08）PASS
>
> NOT VERIFIED:
>   - 无进程逃出 Job（需要杀 Main 前的全系统进程枚举作对照，WD-02 未采集）
>
> NOT DONE:
>   - 独立第三方 Reviewer 复核（两次子代理均阻塞，见对抗复核报告 §0）
> ```
>
> **本判定不构成 A0 获批、不构成 A1 获批、不构成 OS 隔离验收。**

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

## 2. 为什么从 PASS 降级

三项客观事实（均可由文件与代码直接验证，不依赖判断）：

1. **WD-02 没有外部快照。** `20261204T092535Z-WD-02-main-killed/` 仅 8 个文件，无 `external-tree-*.json`；`091114Z` 同样没有。
2. **测试驱动从未为 WD-02 设计外部采集。** `r49-watchdog-test.ps1` 第 216–234 行为 WD-02 全部内容，外部快照代码只在 WD-03（第 250、263 行）。
3. **两个验收器都不检查外部证据。** `Select-String -Pattern 'external|E10'` 在 `r49-watchdog-verify.ps1` 与 `r49-watchdog-recheck.ps1` 中命中 **0**。

后果：`QueryInformationJobObject` 只能回答「Job 内现在有谁」，**不能**回答「有没有进程本该在内却逃出去了」。
已知逃逸路径：WMI 派生进程（父进程 `WmiPrvSE`）、`AssignProcessToJobObject` 前已存在的子进程。

因此「Job 内 5 个进程已回收」成立，「完整 Worker 进程树已回收」不成立。

**另发现一处证据瑕疵**：`terminateWin32=203`（`ERROR_ENVVAR_NOT_FOUND`）是成功调用后读取的陈旧 LastError，有误导性，但不影响 `terminateJobOk=True` 的真实性。

---

## 3. 三个必须区分的结论

| 命题 | 本轮结论 |
|---|---|
| Watchdog 调用了终止函数 | 是（`terminateJobOk=True`），但本身不构成证据 |
| Job 内成员进程已被证明回收 | **是**（逐 PID + startUtc + Job 空 + Main 侧交叉佐证） |
| **完整 Worker 进程树已被证明回收** | **否**（无外部枚举，无法排除逃逸） |
| 测试脚本 8/8 达成各自预期 | 是 |
| `T-JOB-03` PASS | **否，降级为 INSUFFICIENT_EVIDENCE** |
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
| 7 | **`RUNTIME-49_WD02对抗复核报告.md`** | **对抗复核，导致本次降级** |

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

## 7. 历史判定（已作废，仅存档）

```text
【已作废】T-JOB-03 = PASS (SCOPE: same-account, single-host, cmd/ping worker)
  作废时间：2026-12-04 19:10
  作废原因：对抗复核发现 WD-02 无外部进程枚举、验收器无 E10 检查，
            「完整进程树回收」未被证明。
  保留依据：Job 身份与 Job 成员回收的证据本身仍然有效，降级的是命题范围。
```

**判定生效条件**：任何引用本报告的материал必须使用 §0 的 `INSUFFICIENT_EVIDENCE` 判定，不得引用 §7 的作废 PASS。
