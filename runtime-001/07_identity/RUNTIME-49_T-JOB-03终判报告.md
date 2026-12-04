# `T-JOB-03` 最终判定报告

**判定时间**：2026-12-04 17:20（Asia/Shanghai）
**基线**：`main@742b976` + 本轮整改
**权威证据**：`runtime-001/evidence/a0-r49/20261204T091114Z-*`（8 用例）、`r49-watchdog-summary-20261204T091114Z.json`、`r49-recheck-transcript.txt`
**根因证据**：`runtime-001/evidence/a0-r49-rca/`

---

## 0. 最终判定

> # `T-JOB-03 = PASS（限定范围）`
>
> **限定范围声明**：本判定成立于 **同一 Windows 账户、单机、Worker 为 `cmd/ping` 进程树、Main 与 Watchdog 同用户** 的条件下。
>
> 本判定**不覆盖**：
> - 跨账户 Worker / Reviewer；
> - OS 级隔离（DACL / 账户池）；
> - Watchdog 重启后接管；
> - 真实模型请求下的 Worker；
> - WMI 派生的 Worker 进程（已知逃逸路径）。
>
> **本判定不构成 A0 获批、不构成 A1 获批、不构成 OS 隔离验收。**

---

## 1. 判定依据（逐条可追溯）

| # | 依据 | 证据文件 | 关键字段值 |
|---|---|---|---|
| 1 | Main 正常退出不误杀 | `20261204T091114Z-WD-01-normal-exit/` | `terminateJobOk=False`、`jobEmptyObserved=True` |
| 2 | Main 强杀后对象身份被证明 | `…-WD-02-main-killed/*.watchdog-verdict.json` | `jobIdentity.proven=True`，指纹 `46987==46987` |
| 3 | 终止前 Job 成员非空 | 同上 | `jobPidsBeforeCount=5` |
| 4 | 终止后 Job 为空 | 同上 | `jobPidsAfterCount=0`、`jobEmptyObserved=True` |
| 5 | 逐 PID 消失（防 PID 复用） | 同上 → `perPidGone[]` | 5/5 `gone=True`，每条含 `startUtc` |
| 6 | 多级进程树全回收 | `…-WD-03-multi-descendants/` | Job 内 10/10 `gone=True`；外部 `still_alive_after=0` |
| 7 | 心跳抖动不误杀 | `…-WD-04-heartbeat-delay/` | `heartbeat_delay_injected=True`、`terminateJobOk=False` |
| 8 | 失去控制不谎报 | `…-WD-05-no-job-control/` | self `result=FAIL`、`terminateJobOk=False` |
| 9 | 列表不可读时降级 | `…-WD-06-unreadable-list/` | `openWin32=0`、`proven=True`、`reclaim=NOT_VERIFIED` |
| 10 | 残留必须被拒（负向） | `…-WD-07-residual-pid/` | `reclaim=FAIL`、`perPid 1/2 notGone` |
| 11 | Watchdog 死则保证丧失 | `…-WD-08-watchdog-killed/` | `survivors=2`、无 verdict 文件 → `LOST` |
| 12 | 双实现判定一致 | `r49-recheck-transcript.txt` | **AGREE=8/8** |
| 13 | 判据未被放宽 | 旧复核器判新证据 | 旧复核器对 WD-02 亦给 `PASS` |
| 14 | 无测试残留 | 运行后探测 | 探针进程 0、wd 进程 0 |

---

## 2. 根因是否确定

| 根因 | 确定性 | 证据 |
|---|---|---|
| RC-1 Watchdog 自建空 Job，从未打开 Main 的 Job | **确定**（代码路径 + 8 份证据的事件流均无 `job_opened`） | §RCA-1 |
| RC-2 具名 Job 随最后句柄销毁 | **确定**（实验 `after_holder_killed_open=False win32=2`） | §RCA-2 |
| RC-3 PowerShell 嵌套 struct 赋值静默失效 | **确定**（set 返回 True 但 readback 全 0；修正后 777 跨句柄可读） | §RCA-3 |

**没有遗留的未知根因。** 修复后 WD-02 从 `jobPidsBeforeCount=0` 变为 `5`，事件序列从 `job_created` 变为 `job_opened, identity_proven`，与根因分析一致。

---

## 3. 三个必须区分的结论

任务书反复强调不得混同。本节逐条对齐：

| 命题 | 本轮结论 |
|---|---|
| Watchdog 调用了终止函数 | **是**（`terminateJobOk=True`），但这**本身不构成证据** |
| Worker 进程树已被证明回收 | **是**（逐 PID + startUtc + Job 空 + 外部独立观测） |
| 测试脚本 PASS | **是**（8/8 达成各自正确判定） |
| `T-JOB-03` PASS | **是，但限定范围** |
| OS 隔离 PASS | **否**（未验证） |
| A0 获批 | **否**（未执行） |
| A1 获批 | **否**（未申请，预检 0/7） |
| R49 完成 | **是**（本轮 5 阶段交付完成） |

**R49 完成 ≠ A0 获批 ≠ A1 获批 ≠ OS 隔离 PASS。** 四者独立。

---

## 4. 本轮交付的六份报告

| # | 文件 | 内容 |
|---|---|---|
| 1 | `RUNTIME-49_基线核查报告.md` | 提交/文件/报告一致性，含差异清单 |
| 2 | `RUNTIME-49_WD-02根因分析报告.md` | 三根因 + 六问答案 + 修复清单 |
| 3 | `RUNTIME-49_WD测试证据报告.md` | WD-01…08 逐项原始字段值 |
| 4 | `RUNTIME-49_独立复核报告.md` | 双实现交叉复核 + 判据放宽检查 + 复核限制声明 |
| 5 | `RUNTIME-49_R49-03权限预检报告.md` | 只读权限事实 + 7 项未满足条件 |
| 6 | `RUNTIME-49_R49-04生命周期闭环定义.md` | 11 场景定义 + 覆盖度矩阵 |

---

## 5. 遗留项（必须由负责人决策）

| # | 遗留项 | 影响 | 建议 |
|---|---|---|---|
| L-1 | **无真正独立第三方 Reviewer** | 复核强度不足；双实现交叉复核不能替代异体复核 | 下一轮安排独立 Reviewer 复核 `20261204T091114Z` 证据 |
| L-2 | 远程 HEAD 未取到实时值 | 基线可能落后 | 网络恢复后补一次 `git fetch` 核对 |
| L-3 | 跨账户回收未验证 | `T-JOB-03` 不能扩展到隔离场景 | A1 落地后补测 |
| L-4 | Watchdog 重启接管未实现 | 重复触发行为未约束 | 实现“回收已完成”持久标记 |
| L-5 | WMI 派生 Worker 逃逸 Job | 真实 Worker 若用 WMI 会漏收 | Worker 启动必须走 `CREATE_SUSPENDED + Assign`，并在规范中固化 |
| L-6 | Worker 异常退出、槽位释放未验证 | 闭环覆盖 4/11 | 补齐用例 |

---

## 6. 本轮安全边界自证

| 项 | 值 |
|---|---|
| 创建/删除账户 | 0 |
| 创建/删除组 | 0 |
| 修改 ACL / DACL / SACL / Deny ACE | 0 |
| 创建 `F:\DSH\DSH-DATA` | 否 |
| 写入/读取凭据 | 0 |
| A0 管理员实测 | 未执行 |
| 真实模型请求 | 0 |
| 真实跨账户 Worker | 0 |
| 安装服务/插件/改全局安全配置 | 0 |
| 将提示词/cwd/只读模式描述为 OS 隔离 | 未发生 |

---

## 7. 终判陈述

```text
T-JOB-03 = PASS
SCOPE    = same-account, single-host, cmd/ping worker tree
BASIS    = WD-01..WD-08 (20261204T091114Z), dual-implementation agreement 8/8,
           pre-fix verifier also returns PASS on post-fix WD-02 evidence
CAVEAT   = no independent third-party reviewer; no cross-account; no OS isolation
NOT_IMPLIED = A0 approval, A1 approval, OS isolation acceptance
```

**判定生效条件**：上述 `CAVEAT` 必须在任何引用本判定的材料中一并引用，不得单独摘取 `PASS` 字样。
