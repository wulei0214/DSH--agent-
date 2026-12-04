# RUNTIME-49 执行状态报告（部分完成，如实记录）

**基线**：`main@35e0606`
**执行时间**：2026-12-04 14:18–15:00（Asia/Shanghai）
**性质**：运行时可靠性工程进行中。**未执行 A0**、未创建账户/组、未改 ACL、未建 `DATA_ROOT`、未发起模型请求。

---

## 0. 一句话结论

> **R49-02（T-JOB-03 Watchdog）已实现但未通过可靠性验收。**
> `WD-01`（Main 正常退出）**PASS**；`WD-02`…`WD-08` **未取得合格证据**，其中 `WD-02` 当前为 `FAIL`。
> **`T-JOB-03` 仍为 BLOCKED，不得据此宣称 Main 崩溃回收已解决。**

---

## 1. 交付现状

| 任务 | 状态 | 说明 |
|---|---|---|
| R49-01 A0 实测准备 | 部分完成 | 见 §3 |
| R49-02 Watchdog 实现 | **已实现，验收未通过** | 见 §2 |
| R49-03 A1 权限预检 | 未完成 | 本轮未开展 |
| R49-04 闭环测试定义 | 未完成 | 本轮未开展 |

> 本轮把主要工作量投入到 R49-02 的实现与调试，R49-03 / R49-04 未展开。按「不得把未完成说成完成」的纪律，在此明确标注为**未完成**。

---

## 2. R49-02 Watchdog 实现与测试真实结果

### 2.1 已实现

| 文件 | 作用 |
|---|---|
| `impl/watchdog/wd-lib.ps1` | Job Object P/Invoke（`CreateJobObjectW`/`OpenJobObjectW`/`AssignProcessToJobObject`/`TerminateJobObject`/`QueryInformationJobObject`）、状态机文件读写、PID 三元组采集、`Get-WdJobPidList` |
| `impl/watchdog/wd-watchdog.ps1` | 独立 Watchdog 进程：按名字打开具名 Job、租约判活、`TerminateJobObject`、终止前后 PID 列表、逐 PID 确认消失、注入开关、显式 verdict |
| `impl/watchdog/wd-main.ps1` | 演示用 Main：创建具名 Job、挂起启动 Worker 树、入 Job 后恢复、心跳、正常关闭或被强杀 |
| `impl/watchdog/r49-watchdog-verify.ps1` | **独立复核器**：只读证据、按严格类型重新判定，不信任 Watchdog 自述 |
| `impl/watchdog/r49-watchdog-test.ps1` | WD-01…WD-08 驱动：真实进程、真实 PID、真实退出观察 |

### 2.2 架构要点（已修正的两个真实缺陷）

1. **具名 Job 交接**：原设计靠 PID/TID 跨进程 `OpenProcess`/`Assign`，实测不可靠且复杂。改为 Main 创建 `Local\DSH-WD-<guid>` 具名 Job，Watchdog 用 `OpenJobObjectW` 按名字接管——Main 崩溃不会释放 Job（Watchdog 仍持句柄）。
2. **状态机回退竞态**：Watchdog 启动时会写 `stage=CREATED`，若晚于 Main 的 `stage=RUNNING`，会把状态机**回退**。已改为字段级更新（`Update-WdStateFields`），不触碰 `stage`。
3. **`break` 只跳 `switch`**：主循环用 `switch ($state.stage)`，其中的 `break` 只退出 switch，导致 Watchdog 永不结束。已改为 `$finished` 标志 + `while (... -and -not $finished)`。

### 2.3 测试结果（真实）

| 用例 | 场景 | 实测 | 说明 |
|---|---|---|---|
| `WD-01` | Main 正常退出 | **PASS** | 独立复核器判定 `VERIFY_VERDICT=PASS`；Watchdog 正常关闭、未使用 kill |
| `WD-02` | Main 被强制终止 | **FAIL** | Watchdog 正确识别 Main 失效并执行 `TerminateJobObject`（`terminateJobOk=true`），但**终止前 Job PID 列表为空**（`jobPidsBefore=[]`），无法证明"回收了 Worker 树" |
| `WD-03`…`WD-08` | — | **未取得合格证据** | 受 WD-02 同一根因阻塞，未继续 |

`WD-02` 的复核器输出（`verify-*.json`）：

```text
[PASS] watchdog_verdict_present
[PASS] watchdog_identity        pid=22260 owner=DESKTOP-V42JQB9\wu'lei capturedWhileAlive=True
[PASS] watchdog_not_in_job      selfInJob=False
[PASS] job_owned                jobOwned=True
[FAIL] reclaim_conditions       before=EMPTY after=EMPTY alive=EMPTY terminate=True failed=jobPidsBefore
[PASS] per_pid_gone             entries=0 stillAlive=0
[PASS] state_reflects_outcome   state.stage=RUNNING watchdogResult=FAIL
VERIFY_VERDICT=FAIL
```

### 2.4 未解决的技术问题

**Worker 最终不在 Job 内**：Main 侧 `AssignProcessToJobObject` 返回 `True`（事件 `worker_assigned: assigned=True prev=1`），但 Watchdog 在回收时读到的 Job PID 列表为空。

可能原因（尚未验证，按纪律不猜结论）：

1. Main 与 Watchdog 打开的**不是同一个 Job 对象**（命名空间或安全描述符导致），虽有句柄但成员列表不同；
2. Worker 树早已退出（`ping -n 60` 期间被其它测试清理逻辑或父 cmd 退出带走）；
3. Job 在 Main 退出时被销毁（说明 Watchdog 的句柄并未真正持有该 Job）。

**下一步排查方向**：在 Main 创建 Job 后立即用 `Get-WdJobPidList` 自检非空并写证据；Watchdog 打开后也立即自检一次，两侧对比即可判定是"对象不同"还是"成员丢失"。

---

## 3. R49-01 A0 实测准备（部分完成）

| 检查项 | 结果 |
|---|---|
| `a0-probe-run.ps1` 身份与 R47 报告一致 | **是**（49,918 B / `77A004AD…6B54`） |
| `r46-judge.ps1` / `r46-verify.ps1` 在位 | 是（16,872 B / 7,075 B，严格类型版） |
| `dsh*` 账户残留 | **0** |
| `C:\Users\dsh-probe*` 残留 | **1**（`UsrClass.dat` 锁定，需重启后清理） |
| `DSH*` 组 / `DATA_ROOT` | 0 / 未创建 |
| 管理员执行包 | 见下 |

**管理员执行命令**（等负责人授权后执行）：

```powershell
Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass' -Verb RunAs
```

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1
```

**执行后必须以 R48 判定器复核原始证据**：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\r46-verify.ps1
```

---

## 4. 边界自证

| 项 | 值 |
|---|---|
| 账户 / 组 | 未创建、未删除（`dsh*`=0、`DSH*`=0） |
| ACL / Deny ACE | 未修改（`F:\DSH`/`F:\`/`Harness` 均 0） |
| `F:\DSH\DSH-DATA` | 未创建 |
| 真实凭据 | 未写入、未读取 |
| 真实 Worker / 模型请求 | 未启动 |
| A0 正常模式 | 未执行 |

测试使用的进程仅为当前用户下的 `cmd.exe` / `PING.EXE` 树，未涉及跨账户。

---

## 5. 停止点与下一步

本轮到此停止。**`T-JOB-03` 仍为 BLOCKED**，`WD-02` 的根因（Job 成员为空）必须先解决，才能继续 `WD-03`…`WD-08`。

顺序建议：

1. 修复 Job 成员取证（Main/Watchdog 双侧自检打印）；
2. 重跑 `WD-02`、`WD-03`；
3. 完成 `WD-04`…`WD-08`；
4. 再补 R49-03 权限预检与 R49-04 闭环定义；
5. 全部通过后再谈 A0 管理员实测。
