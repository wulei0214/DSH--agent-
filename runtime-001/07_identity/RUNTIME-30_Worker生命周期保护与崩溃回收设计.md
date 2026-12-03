# RUNTIME-30 Worker 生命周期保护与 Main 崩溃回收设计

**任务编号**：`DSH-RUNTIME-002-R3`
**基线**：`main@273fade`
**性质**：设计 + 非破坏性实测（**未安装服务、未建计划任务、未改系统配置**）
**状态前置**：R2 已证明 `KILL_ON_JOB_CLOSE` 在本机失效

---

## 0. 结论摘要

| 场景 | R2 状态 | R3 设计 | R3 实测状态 |
|---|---|---|---|
| 1. Main 正常超时 | ✅ 已实现 | `taskkill /T /F` + 60s 观察 | **PASS**（V3-TMO） |
| 2. Main 正常取消 | ⚠️ 部分 | 同上，封装为 Cancel 动作 | **NOT RUN** |
| 3. Main 强制结束（kill -9 等价） | ❌ 无保护 | **WMI 脱离进程树的看门狗** + Job `TerminateJobObject` | **BLOCKED**（未跨账户验证） |
| 4. 执行器异常退出 | ⚠️ 部分 | 执行器 `try/finally` + 看门狗兜底 | **PARTIAL**（同账户已验 try 路径） |
| 5. Worker 启动后 Main 失联 | ❌ 无 | **心跳文件 + 看门狗超时触发** | **BLOCKED** |
| 6. PID 重用 / 父子变化 / 子进程脱树 | ⚠️ 部分 | PID 三元组 + Job 捕获 + `taskkill /T` 兜底 | **PARTIAL** |

> **本轮硬约束：Main 崩溃回收未获真实验证 → B-3 保持 `BLOCKED`，不得标记 PASS。**

---

## 1. 为什么 `KILL_ON_JOB_CLOSE` 不可用（R2 实测复述）

```text
CreateJobObjectW            = 成功
SetInformationJobObject(KILL_ON_JOB_CLOSE) = True
AssignProcessToJobObject    = True
CloseHandle(job)
→ child_alive_after_job_close = True   ← 期望 False
```

**含义**：不能依赖「句柄关闭自动杀」。必须**显式** `TerminateJobObject`。

**根因（INFERRED，未证实）**：本机当前进程已处于某个 Job 中（实测 `IsProcessInJob=True`），嵌套 Job 下 `KILL_ON_JOB_CLOSE` 的触发语义未能按预期生效。

---

## 2. 关键实测：WMI 可创建脱离 Main 进程树的进程

### 2.1 实验

```powershell
$r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
       CommandLine='powershell.exe -NoProfile -Command "Start-Sleep -Seconds 45"' }
```

### 2.2 结果

```text
main_pid        = 9956
wmi_return      = 0
child_pid       = 26812
child_parent_pid = 5428
child_parent_name = WmiPrvSE
escaped_main_tree = True
```

**结论**：WMI 创建的进程父进程是 `WmiPrvSE.exe`，**不是 Main**，因此它在 Main 的进程树之外，**大概率也在 Main 的 Job 之外**（Job 归属未直接实测，标记为 UNVERIFIED）。

### 2.3 这个事实为什么关键

如果看门狗是 Main 的子进程，Main 被强制结束时：① 宿主的 Job 可能连带杀掉看门狗；② 看门狗自己也被杀 → 无法回收 Worker。
WMI 方式让看门狗**不是 Main 的子进程**，从而能在 Main 消失后继续工作。

**限制（必须记录）**：`Win32_Process.Create` 以**调用者身份**创建进程（同一账户 `wu'lei`），因此看门狗与 Main 同权限——它不能保护"Main 账户被完全攻陷"的场景，只能保护"Main 进程异常终止"。

---

## 3. 设计：三层生命周期保护

```text
层 1（进程内）  执行器 try/finally
   └─ 覆盖：执行器自身抛异常
层 2（Job）     执行器持有 Job 句柄，显式 TerminateJobObject
   └─ 覆盖：正常超时/取消、Worker 深层子进程
层 3（看门狗）  WMI 脱离进程树的独立监视进程
   └─ 覆盖：Main 被强杀、Main 失联、执行器被强杀
```

### 3.1 层 3：看门狗（Watchdog）设计

| 项 | 设计 |
|---|---|
| **启动方式** | `Invoke-CimMethod Win32_Process Create` → 父进程为 `WmiPrvSE`，**脱离 Main 进程树** |
| **身份 / 权限** | 与 Main 同账户（`wu'lei`）、同 Medium IL、无额外特权。**不需要管理员** |
| **持有资源** | Job 句柄（由执行器在 watch dog 启动后通过**继承句柄**或**命名 Job** 传递） |
| **监视对象** | ① Main PID 是否存活 ② 心跳文件 `heartbeat\<TASK>.json` 的 `tsUtc` 是否新鲜 |
| **触发条件** | ① Main PID 消失 **或** ② 心跳超过 `StaleSec`（建议 90s）未更新 |
| **触发动作** | `TerminateJobObject(job,1)` → `taskkill /T /F /PID <workerPid>` → 写 `watchdog-kill.json` 审计 |
| **自我终止** | 收到 Worker 正常结束信号（`done\<TASK>.flag` 出现）或自身超过 `MaxLifetimeSec`（建议 2× Timeout） |
| **故障模式** | 看门狗自身被杀 → 无保护（记录为残余风险）；看门狗误判 → 可能误杀正常 Worker（用双重条件 + 宽限期缓解） |

### 3.2 心跳协议

```text
执行器每 5s 更新：F:\DSH\DSH-DATA\tmp\worker-N\heartbeat\<TASK>.json
  { "taskId": "...", "tsUtc": "...", "mainPid": 9956, "workerPid": 12345 }

看门狗每 5s 读取：
  if (Main PID 不存在) → 立即触发
  else if (now - tsUtc > 90s) → 触发
```

**为什么需要心跳而不只看 Main PID**：Main 活着但卡死（例如被 UI 阻塞）时，PID 仍存在，但已无法清理 Worker。心跳能识别这种「假活」。

### 3.3 为什么不用其他机制

| 机制 | 结论 | 原因 |
|---|---|---|
| Windows 服务 | ❌ 不采用 | 需管理员安装；违反「不优先建设长期高权限服务」；本轮未授权 |
| 计划任务 | ❌ 不采用 | 需管理员；`schtasks /query` 非提权实测 `exit -1`；本轮未授权 |
| `KILL_ON_JOB_CLOSE` | ❌ 不可用 | 本机实测失效 |
| Main 子进程看门狗 | ❌ 不可靠 | Main 被强杀时可能连带被杀 |
| WMI 脱离树看门狗 | ✅ **采用** | 实测父进程为 `WmiPrvSE`，脱离 Main 树；不需要管理员 |

---

## 4. 六个场景的处置矩阵

| # | 场景 | 检测方 | 动作 | 状态 |
|---|---|---|---|---|
| 1 | Main 正常超时 | 执行器（轮询 deadline） | `TerminateJobObject` → `taskkill /T /F` → 60s 观察 | **PASS**（V3-TMO：4 进程全终止、12 次采样无残留、`writeAfterKill=False`） |
| 2 | Main 正常取消 | 执行器（Cancel 信号） | 同 1 | **NOT RUN**（未封装 Cancel 入口） |
| 3 | Main 强制结束 | **看门狗** | Main PID 消失 → `TerminateJobObject` + `taskkill /T /F` | **BLOCKED**（设计完成，未实测） |
| 4 | 执行器异常退出 | 执行器 `finally` + 看门狗兜底 | `Invoke-TreeKill` | **PARTIAL**（try 路径已验；finally 未单独构造异常验证） |
| 5 | Main 失联（假活） | 看门狗心跳 | 心跳过期 → 触发 | **BLOCKED** |
| 6 | PID 重用 / 父子变化 / 子进程脱树 | 执行器（PID 三元组）+ Job + `taskkill /T` | 三元组校验；Job 捕获后代；`/T` 兜底 | **PARTIAL** |

### 4.1 场景 6 的细化

| 子场景 | 机制 | 局限 |
|---|---|---|
| PID 重用 | `pid-identity-at-launch.json`（PID + 启动时间 ±1s + 属主），实测 `identityMatch=True` | 进程退出后无法自证，只能依赖启动时快照 |
| 父子关系变化 | Job 捕获（不依赖父 PID 链） | Job 需在 Worker 启动**前**建立并 assign |
| 子进程脱树（`CREATE_BREAKAWAY_FROM_JOB`） | Job 的 `JOB_OBJECT_LIMIT_BREAKAWAY_OK` 未设时，breakaway 会被拒绝 | 需确认 Job 未设 breakaway 允许位 |
| 子进程用 WMI 创建（像看门狗那样） | **Job 捕获不到** | **真实缺口**：Worker 若用 WMI 派生进程可逃出 Job。缓解：P1 禁读使 Worker 无法读 DSH 目录，但 WMI 本身不需要读权限 |

> **场景 6 的残余缺口**：Worker 可通过 `Invoke-CimMethod Win32_Process Create` 派生 Job 外进程。这需要在**网络/进程创建**层面另行限制（需管理员/EDR），本轮**未解决**，记录为 B-9。

---

## 5. 需要的受控测试（全部未执行）

| 编号 | 内容 | 前置 | 涉系统变更 |
|---|---|---|---|
| **T-REC-01** | 正常超时 → 4 进程全终止 + 60s 无残留 | 无（已执行） | 否 → **PASS** |
| **T-REC-02** | 正常取消 → 同 1 | 执行器 Cancel 入口 | 否 |
| **T-REC-03** | `Stop-Process -Force` 杀 Main → 看门狗是否触发 | 看门狗实现 + 可牺牲的测试 Main | 否（但会杀 Main，需在隔离环境） |
| **T-REC-04** | 停更心跳 → 看门狗是否在 90s 内触发 | 看门狗 + 心跳 | 否 |
| **T-REC-05** | `TerminateJobObject` 对跨账户 Worker 是否有效 | 账户 | **是**（建账户） |
| **T-REC-06** | Worker 用 WMI 派生进程是否逃出 Job | 账户 | **是** |
| **T-REC-07** | 看门狗被杀后是否还有兜底 | 看门狗 | 否 |

**T-REC-03/04 的特殊性**：需要「杀掉 Main」——本轮 Main 就是当前会话，**不能自杀**。因此这两项必须在**独立测试会话**中执行，本轮标记 `NOT RUN`。

---

## 6. B-3 状态

| 项 | 状态 | 理由 |
|---|---|---|
| **B-3 Main 崩溃回收** | **BLOCKED** | 看门狗设计完成，但 **T-REC-03/04/05 全部未执行**；`KILL_ON_JOB_CLOSE` 已实测失效；WMI 脱离树已实测但「看门狗在主死后能否继续动作」未验证 |

**不得因为「设计看起来可行」就把 B-3 改成 PASS。**

---

## 7. 残余风险

| # | 风险 | 严重性 | 说明 |
|---|---|---|---|
| B-3 | Main 崩溃回收未验证 | **高** | 见 §6 |
| **B-9** | Worker 可用 WMI 派生 Job 外进程 | **高** | Job 捕获不到；需进程创建限制（管理员/EDR） |
| B-10 | 看门狗自身被强杀 → 无兜底 | 中 | 无第二道防线 |
| B-11 | 心跳文件在 `tmp\worker-N`，若 Worker 能写则可伪造心跳阻止回收 | 中 | 心跳应由看门狗或 Main 写，**不能让 Worker 写** |
| B-12 | 看门狗与 Main 同账户，无法防御「Main 账户被完全攻陷」 | 中 | 只能防进程异常终止 |
| B-13 | `TerminateJobObject` 跨账户有效性未验证 | 中 | 理论有效（Main 是 Job 持有者） |

---

## 8. 设计定稿要点（供实施）

```text
派发时：
  1. 创建 Job（CreateJobObjectW）
  2. 以 WMI 启动看门狗，传入 jobName/taskId/workerPidPlaceholder/heartbeatPath
  3. CreateProcessWithLogonW 启动 Worker
  4. AssignProcessToJobObject(job, worker)
  5. 通知看门狗实际 workerPid（写 control 文件）
  6. 执行器循环：更新心跳、等待退出、超时则 TerminateJobObject + taskkill

看门狗：
  轮询 Main PID + 心跳时间戳
  任一异常 → TerminateJobObject + taskkill /T /F → 写审计
  正常结束（done flag）或超 MaxLifetime → 退出
```

**证据要求**：看门狗每次动作必须写 `F:\DSH\DSH-DATA\logs\watchdog\<TASK>.json`，含触发原因、时间、PID、命令、结果。
