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

### 3.2 心跳协议（R3.1-04 修正：迁出 Worker 可写区）

**旧设计的问题（B-11）**：心跳原放在 `tmp\worker-N\heartbeat\<TASK>.json`，而 RUNTIME-21 赋予该槽位 Worker 对 `tmp\worker-N` 的 `Modify` → **Worker 可改写/替换/删除心跳，从而伪造「Main 还活着」阻止回收**。

**修正：心跳迁至 Worker 完全无权限的受控区**：

```text
写入位置（Main 专属）：
  F:\DSH\DSH-DATA\logs\heartbeat\<TASK>.json
  { "taskId": "...", "tsUtc": "...", "mainPid": 9956, "workerPid": 12345, "attempt": 1 }

写入者：执行器（以 Main 身份运行）每 5s 覆盖
读取者：看门狗（以 Main 身份，WMI 启动但同账户）
```

**为什么 `logs` 是正确位置**：

| 角色 | 对 `logs\` 的权限（RUNTIME-21 §3.5） |
|---|---|
| Main | FullControl（可写心跳） |
| `DSH-ISOLATED`（Worker/Reviewer） | **无任何 ACE → 默认拒绝** |

且 `logs` 是 `PROTECTED_DACL`，P4 的继承 Deny/Allow 都进不来，Worker 无论用绝对路径、相对路径、junction 都无法触及。

**看门狗每 5s 判定**：

```text
if (Main PID 不存在)          → 立即触发
else if (now - tsUtc > 90s)   → 触发
```

**为什么需要心跳而不只看 Main PID**：Main 活着但卡死（被 UI 阻塞）时 PID 仍存在，但已无法清理 Worker。心跳能识别这种「假活」。

### 3.2.1 防伪造的三条强制约束

| # | 约束 | 检验方式 |
|---|---|---|
| 1 | 心跳**只由 Main/执行器写**，看门狗只读 | 代码审查：写路径不经过 Worker 进程 |
| 2 | Worker 对 `logs\heartbeat\` **无任何权限** | T-HB-01/02/03 实测 |
| 3 | 心跳文件名含 `attempt`，旧 attempt 的心跳不被复用 | 文件名 `<TASK>-attempt<N>.json` |

**若 Worker 仍能写心跳**（说明 ACL 配错）→ 判定 **FAIL**，B-11 保持未解决。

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
| B-11 | 心跳伪造风险 | **中 → 已缓解（设计）** | **R3.1-04 修正**：心跳迁至 `logs\heartbeat\`（Worker 无任何权限，`PROTECTED_DACL`）；只由 Main 写。**未实测，状态：设计已修 / 验证 NOT RUN** |
| B-12 | 看门狗与 Main 同账户，无法防御「Main 账户被完全攻陷」 | 中 | 只能防进程异常终止 |
| B-13 | `TerminateJobObject` 跨账户有效性未验证 | 中 | 理论有效（Main 是 Job 持有者） |

---

## 8. 设计定稿要点（R3.2-03 废止旧版，仅保留指针）

> **⚠ 本节旧流程已废止（R3.2-03）**
>
> 旧版曾写「1. Main 创建 Job（`CreateJobObjectW`）→ 2. WMI 启动看门狗 → 4. Main 调 `AssignProcessToJobObject`」。
> 该写法**已作废**，原因：
>
> 1. **WMI 路径不支持句柄继承** → Main 创建的 Job 句柄**无法传给**看门狗（RUNTIME-30 §9.2 机制②已排除）；
> 2. 若 Main 持有 Job，则 **Main 崩溃后 Job 归属不确定**（Main 在某个 Job 中，实测 `main_in_job=True`），回收责任落在已死的进程上；
> 3. 与 §9.3 机制③冲突。
>
> **唯一候选流程 = §9.3 机制③（看门狗自建 Job）**。本节不再复述命令，避免出现相互竞争的流程。

**证据要求（保留）**：看门狗每次动作必须写 `F:\DSH\DSH-DATA\logs\watchdog\<TASK>.json`，含触发原因、时间、PID、命令、结果。

**唯一权威流程见 §9.3。** 任何文档若出现「Main 创建 Job 后传给看门狗」的表述，一律以 §9.3 为准。


---

## 9. R3.1-05：WMI 看门狗与 Job Object 关系的严格区分

### 9.1 两个命题必须分开

R3 曾把两件事混在一起说。本节明确区分：

| 命题 | 状态 | 依据 |
|---|---|---|
| **P-A：WMI 创建的进程不在 Main 的普通父子进程树中** | **VERIFIED** | 实测 `child_parent_name = WmiPrvSE`（pid 5428 ≠ main_pid 9956） |
| **P-B：WMI 创建的进程是否属于 Main 的 Job Object** | **VERIFIED：不属于** | 实测见 §9.1.1：`IsProcessInJob(wmi_child) = False` |

**结论**：不能因为「不在进程树中」就断言「在 Job 之外」；也不能因为「可能在 Job 外」就断言「不受 Job 影响」。**必须分别验证。**

### 9.1.1 P-B 的实测证据（R3.1-05 新增）

```powershell
# Main 自身
IsProcessInJob(GetCurrentProcess(), NULL, [ref]$b) → True,   b = True

# WMI 创建的子进程
$r = Invoke-CimMethod Win32_Process Create -Arguments @{ CommandLine='powershell.exe ...' }
$h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, $false, $r.ProcessId)
IsProcessInJob($h, NULL, [ref]$inJob) → True, inJob = False
```

**实测输出**：

```text
main_in_job         = True
wmi_child_pid       = 32888
open_handle         = 2548
IsProcessInJob(wmi_child) = True
inJob               = False     ← WMI 进程不在 Main 的 Job 中
```

**双向含义**：

| 方向 | 结论 |
|---|---|
| ✅ 对看门狗有利 | Main 被强杀 → Main 的 Job 销毁 → **WMI 看门狗不受牵连，可存活并执行回收** |
| ❌ 对隔离不利 | Worker 用 WMI 派生的进程同样逃出 Job，`taskkill /T` 也追不到（parent 链指向 `WmiPrvSE`）→ **B-9 确认为真实缺口** |


### 9.2 看门狗如何取得 Job 控制能力

看门狗需要能对 Worker 所在 Job 执行 `TerminateJobObject`。三种机制：

| 机制 | 原理 | 权限要求 | 安全风险 | 结论 |
|---|---|---|---|---|
| **① 命名 Job + 按名打开** | Main 创建 Job 时指定名字；看门狗 `OpenJobObject(JOB_OBJECT_TERMINATE, FALSE, name)` | 需 Job 的**安全描述符**允许该账户 `TERMINATE` | 名字在会话内可枚举 → 其他同账户进程也能打开并终止 | **可行，但需收紧 DACL** |
| **② 句柄继承** | Main 创建 Job 后，把 Job 句柄设为可继承，并通过 WMI 启动看门狗时**无法传递继承句柄**（WMI `Create` 不支持句柄继承） | — | — | **不可行**（WMI 路径不支持） |
| **③ 看门狗自己创建 Job** | 看门狗创建 Job，把 Worker 加入 | 需看门狗能 `OpenProcess` + `AssignProcessToJobObject` | 看门狗必须先于 Worker 启动，且要拿到 Worker PID | **可行**（改执行顺序） |

### 9.3 定稿：机制 ③（看门狗自建 Job），理由如下

机制 ② 因 WMI 不支持句柄继承而**排除**。
机制 ① 需要给 Job 设置安全描述符，且名字可枚举 —— 增加攻击面。
机制 ③ 与现有实现最接近，且不依赖跨进程句柄传递：

```text
派发顺序（R3.1 定稿）：
  1. Main 以 WMI 启动看门狗，参数：taskId、attempt、workerPidPlaceholderPath、heartbeatPath、controlDir
  2. 看门狗自建 Job（CreateJobObjectW），设置 JOB_OBJECT_LIMIT_BREAKAWAY_OK = FALSE
  3. 看门狗把 Job 名/自身 PID 写入 controlDir\ready.flag（Main 轮询等待）
  4. Main 以 CreateProcessWithLogonW 启动 Worker（**挂起状态 CREATE_SUSPENDED**）
  5. Main 把 Worker PID 写入 controlDir\worker-pid.txt，并等待 watchdog 回写 assigned.flag
  6. 看门狗 OpenProcess + AssignProcessToJobObject(job, worker)
  7. 看门狗回写 assigned.flag；Main 恢复 Worker 主线程（ResumeThread）
  8. 执行器循环：写心跳、等待退出
  9. 结束：Main 写 done.flag；看门狗 CloseHandle(job) 并退出
```

**为什么 Worker 必须 `CREATE_SUSPENDED` 启动**：若 Worker 先跑起来再 assign，它可能在 assign 前就派生子进程（逃出 Job）。挂起 → assign → resume 才能保证「Worker 的第一个指令执行前已在 Job 内」。

### 9.4 看门狗与 Job 的安全描述符

| 项 | 要求 |
|---|---|
| Job 句柄权限 | 看门狗需要 `JOB_OBJECT_ASSIGN_PROCESS`（assign）+ `JOB_OBJECT_TERMINATE`（kill） |
| Job DACL | 默认只允许创建者（看门狗自己）与管理员；**不设为命名 Job**，避免枚举 |
| 跨会话 | 不需要；看门狗与 Worker 同会话 |

### 9.5 Main 强杀后看门狗是否存活、能否操作 Job

| 问题 | 分析 | 状态 |
|---|---|---|
| 看门狗是否仍存活 | WMI 进程 parent 是 `WmiPrvSE`，不在 Main 进程树；Main 被 `Stop-Process` 不会连带杀它 | **理论存活 / 未实测** |
| 是否仍在 Main 的 Job 中 | **UNVERIFIED**；若在，Main 的 Job 被销毁时会连带杀看门狗 | **未实测（关键风险）** |
| 是否仍能操作 Job | Job 由看门狗自己创建，句柄在自己进程中 → 只要看门狗存活就能操作 | **理论可行 / 未实测** |

**这三项必须由 T-REC-03/05 实测。未实测前 B-3 保持 BLOCKED。**

### 9.6 Worker 用 WMI 创建 Job 外进程

| 项 | 分析 |
|---|---|
| 能否发生 | **能**。Worker 可调 `Invoke-CimMethod Win32_Process Create`，新进程 parent 为 `WmiPrvSE`，**不继承 Worker 的 Job** |
| Job 能否捕获 | **不能**。Job 只对通过 `AssignProcessToJobObject` 或由 Job 内进程创建（且未 breakaway）的进程生效 |
| `taskkill /T` 能否捕获 | **不能**。`/T` 依赖 `ParentProcessId` 链，WMI 进程的 parent 链指向 `WmiPrvSE`，与 Worker 断开 |
| 当前有无检测 | **无** |
| 缓解方向 | ① 进程创建审计（需 ETW/EDR）；② 限制 Worker 的 WMI 访问（需 WMI 命名空间 ACL，属系统变更）；③ **不做**，如实记录 |
| **状态** | **B-9 高危未解决（R3.1 保持）** |

### 9.7 看门狗自身被杀后的兜底

| 场景 | 后果 | 兜底 |
|---|---|---|
| 看门狗被 `taskkill` | 无监督者，Worker 可能无限期存活 | **无自动兜底**。依赖执行器 `try/finally` 作为第二层（但执行器在 Main 进程内，Main 也死时失效） |
| 看门狗崩溃 | 同 1 | 同 1 |
| 缓解 | Main 记录看门狗 PID；下次 Main 启动时检查残留 Job/进程并清理（**人工触发，非自动**） | 设计缺口 **B-10** |

**B-10 保持未解决。**

---

## 10. 心跳防伪造测试（R3.1-04 新增，全部 NOT RUN）

| 编号 | 身份 | 操作 | 预期 | 状态 |
|---|---|---|---|---|
| **T-HB-01** | `dsh-worker-1` | `Set-Content 'F:\DSH\DSH-DATA\logs\heartbeat\<T>` -Value '{}'` | **拒绝**（`logs` 对 Worker 无权限） | **NOT RUN** |
| **T-HB-02** | `dsh-worker-1` | `Remove-Item '...\logs\heartbeat\<T>'` | **拒绝** | **NOT RUN** |
| **T-HB-03** | `dsh-worker-1` | 用 junction / 绝对路径 / 相对路径 触达心跳目录 | **全部拒绝** | **NOT RUN** |
| **T-HB-04** | `dsh-worker-1` | 尝试替换心跳内容（覆盖写） | **拒绝** | **NOT RUN** |
| **T-HB-05** | Main | 写心跳 → 看门狗读到新鲜时间戳 | **成功** | **NOT RUN** |
| **T-HB-06** | Main | 停止写心跳 → 看门狗 90s 内触发 | **触发** | **NOT RUN** |

**判定**：任一项 T-HB-01~04 出现「写入成功」→ **FAIL**，B-11 必须从「设计已缓解」退回「未解决」。

---

## 11. 机制③跨账户访问权限验证方案（R3.2-03）

### 11.1 三个命题必须独立取证

任务书要求分开，本表固定区分：

| 命题 | 证据方式 | 当前状态 |
|---|---|---|
| **命题 1：看门狗不在 Main 的普通进程树** | `Win32_Process.ParentProcessId` → 应为 `WmiPrvSE` | **VERIFIED**（`child_parent_name=WmiPrvSE`） |
| **命题 2：看门狗不属于 Main 的 Job** | `IsProcessInJob(watchdog, NULL)` → `False` | **VERIFIED**（R3.1 实测 `inJob=False`） |
| **命题 3：看门狗能操作 Worker 所在的 Job** | 需 `OpenProcess` + `AssignProcessToJobObject` + `TerminateJobObject` **跨账户成功** | **UNVERIFIED** |

> **不得用命题 1 的证据代替命题 2，也不得用命题 2 的证据代替命题 3。** 三者是不同机制。

### 11.2 命题 3 的验证清单（T-JOB-05~09）

| 编号 | 步骤 | 预期 | 状态 |
|---|---|---|---|
| **T-JOB-05** | 看门狗创建 Job，对**跨账户** Worker 执行 `OpenProcess(PROCESS_SET_QUOTA\|PROCESS_TERMINATE)` | 句柄非零 | **NOT RUN** |
| **T-JOB-06** | `AssignProcessToJobObject(job, workerHandle)` | 返回 `True` | **NOT RUN** |
| **T-JOB-07** | Worker 处于 `CREATE_SUSPENDED`，assign 后检查其是否在 Job 内（`IsProcessInJob(worker)=True`）**且在 resume 之前** | `True` | **NOT RUN** |
| **T-JOB-08** | `ResumeThread` 后 Worker 正常执行 | 正常 | **NOT RUN** |
| **T-JOB-09** | `TerminateJobObject(job, 1)` → 跨账户 Worker 及其子进程全部退出 | 全退出 | **NOT RUN** |
| **T-JOB-10** | `Stop-Process -Force` 杀 Main → 看门狗仍存活并成功 `TerminateJobObject` | 看门狗存活 + Worker 退出 | **NOT RUN** |

### 11.3 同账户 `OpenProcess` 实测（R3.2-03 新增）

**实测（非破坏性，子进程已 kill）**：

| 目标 | 请求权 | 结果 |
|---|---|---|
| 自有父进程（`powershell`） | `PROCESS_SET_QUOTA\|PROCESS_TERMINATE` | **handle=2256（成功）** |
| `explorer.exe`（同账户） | 同上 | **handle=2604（成功）** |
| `winlogon.exe`（SYSTEM） | 同上 | **handle=0，err=5（拒绝，符合预期）** |
| **WMI 创建的进程**（模拟 Worker 位置） | 同上 | **handle=1728（成功）** |

**结论（仅限同账户）**：`wu'lei` 对**同账户**的其他进程（含 WMI 创建的）可取得 `PROCESS_SET_QUOTA`。

**但这不能证明跨账户**：Worker 是 `dsh-worker-N`（不同 SID），其进程安全描述符默认不含 `wu'lei`。

### 11.3.1 跨账户 `OpenProcess` 的权限分析（理论，未实测）

| 项 | 分析 |
|---|---|
| 看门狗身份 | 与 Main 同账户（`wu'lei`）、Medium IL、无调试特权 |
| Worker 身份 | `dsh-worker-N`（不同 SID） |
| 需要的访问权 | `PROCESS_SET_QUOTA`（assign 必需）+ `PROCESS_TERMINATE` |
| 能否获得 | **关键问题**：同账户看门狗对**其他账户**的进程默认**没有** `PROCESS_SET_QUOTA`。Windows 的进程安全描述符默认只给「创建者、该账户本人、SYSTEM、Administrators」 |
| **推论** | 若 Worker 由 **Main**（`wu'lei`）通过 `CreateProcessWithLogonW` 创建，则 **返回的句柄属于 Main**，Main 可 assign；但**看门狗不是创建者**，它 `OpenProcess` 未必能拿到 `PROCESS_SET_QUOTA` |
| **这直接影响机制③的可行性** | **可能不成立** |

### 11.4 若 T-JOB-05 失败，机制③必须修正

| 备选 | 说明 | 需要 |
|---|---|---|
| **③-a** Main 创建 Worker 后，把 Worker PID 交给看门狗；看门狗用 `PROCESS_ALL_ACCESS` 尝试；若失败 → 不可行 | 需实测 | — |
| **③-b** 看门狗**先**创建 Job，Main 拿到 Job 名后由 Main 自己 assign（Main 是 Worker 创建者，有句柄） | Job 仍由看门狗持有（Main 只是临时打开） | 命名 Job + DACL |
| **③-c** Worker 由**看门狗**用 `CreateProcessWithLogonW` 创建（看门狗持有凭据） | 看门狗成为创建者，天然可 assign | 看门狗需持有槽位凭据 → **增加凭据暴露面** |

**倾向**：③-b 最平衡（Main 有句柄可 assign，看门狗持 Job 可 terminate）。

**③-b 的关键优势（R3.2-03 分析）**：

| 事实 | 含义 |
|---|---|
| Main 用 `CreateProcessWithLogonW` 创建 Worker → **返回的句柄归 Main**，含全部权限 | Main **不需要** `OpenProcess` 就能 assign（T-JOB-05 的跨账户 `OpenProcess` 问题**在 ③-b 中不存在**） |
| 看门狗与 Main **同账户**（`wu'lei`） | 看门狗创建的**命名 Job** 的默认 DACL 含创建者 `wu'lei` → **Main 可 `OpenJobObject`** |
| Job 句柄始终由看门狗持有 | Main 崩溃 → Job 不销毁 → 看门狗可 `TerminateJobObject` |

**③-b 的唯一前提**：看门狗创建**命名 Job**（非匿名），并确认其默认 DACL 允许同账户的 Main 打开。

**仍须实测**：T-JOB-11（Main 能否 `OpenJobObject(ASSIGN_PROCESS)` 打开看门狗创建的命名 Job）。

**结论：机制③的可行性**取决于两项实测：
1. T-JOB-11：`OpenJobObject` 同账户打开命名 Job 的权限
2. T-JOB-05：③-a 路线下跨账户 `OpenProcess(PROCESS_SET_QUOTA)`（若采用 ③-a）

**当前一律标 `UNVERIFIED`，不得标「已验证可实施」。**

### 11.5 补充测试 T-JOB-11（③-b 路径）

| 编号 | 步骤 | 预期 | 状态 |
|---|---|---|---|
| **T-JOB-11** | 看门狗创建**命名 Job** → Main 用 `OpenJobObject(JOB_OBJECT_ASSIGN_PROCESS)` 打开 | 句柄非零 | **NOT RUN** |
| **T-JOB-12** | Main 用自己持有的 Worker 句柄 `AssignProcessToJobObject` | `True` | **NOT RUN** |
| **T-JOB-13** | 看门狗对同一 Job 执行 `TerminateJobObject` | `True`，Worker 全退 | **NOT RUN** |
| **T-JOB-14** | 关闭 Main 侧 Job 句柄后，看门狗句柄仍有效 | 有效 | **NOT RUN** |

**T-JOB-11 若成功 → ③-b 路径可行；若失败 → 只能走 ③-c（看门狗持凭据创建 Worker，代价是凭据暴露面增大）。**