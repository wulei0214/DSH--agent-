# RUNTIME-53 Bug 登记

**结论：** 本轮**发现 5 个真实 Bug**，全部有原始证据、复现步骤和影响范围。**未发现「无法归档」的 Bug。**
**性质：** 这些 Bug 是在真实运行中被暴露出来的，不是构造的攻击。所有失败证据均保留，未删除任何一次失败运行。

---

## 总览

| ID | 标题 | 严重度 | 状态 | 证据 |
|---|---|---|---|---|
| F-R53-01 | workspace-write 沙箱在本机完全不可用（Win32 5） | **高** | 未修复（已绕过） | `05_reports/defect-workspace-write.txt` |
| F-R53-02 | 本机 Worker 被杀后其子进程不存活，无法用「Worker 派生孤儿」演示回收 | **中** | 已定位，改用 Job 内其他成员演示 | `02_task-02_attempt1_natural-drain/` |
| F-R53-03 | 任务目录跨运行复用导致读取陈旧 verdict（用旧 worker pid 驱动整条链路） | **高** | **已修复** | `02_task-02_attempt2-3_stale-verdict-pollution/` |
| F-R53-04 | Watchdog 用本地时间比较 UTC deadline，首采即误判 TIMEOUT | **高** | **已修复** | `02_task-01_firstnormal-run_rev1/` 之前的失败运行 |
| F-R53-05 | `Start-Process -ArgumentList` 按空格切分参数，路径被截断 | **中** | **已修复** | `launcher.stdout.txt` 中的 `CreateFileW failed for Harness\DeepSeek` |

---

## F-R53-01：workspace-write 沙箱在本机完全不可用

**严重度：** 高（阻断 R53 主线在最小权限下运行）

**观察到的现象**

任何在 `workspace-write` 权限模式下调用 `pwsh` 工具的尝试，都在**命令真正执行之前**失败：

```text
Error: sandbox-local: windows-acl workspace grant failed:
Win32Error: SetNamedSecurityInfoW failed (Win32 5):
grantWrite(F:\DSH\...\workspace)
```

`Win32 5` = `ERROR_ACCESS_DENIED`。命令一次也没有运行，所以不是命令本身的问题。

**复现步骤**

1. 在任意工作区（含 `F:\DSH\tmp\r53-smoke\workspace`、轮次证据目录）以 `workspace-write` 启动 headless Worker；
2. 让 Worker 执行 `Get-FileHash -Algorithm SHA256 -LiteralPath input.txt`；
3. 观察：Worker 的 `--json` 流里 `pwsh` 调用返回上述错误，命令未执行。

**影响范围**

- 本机上**所有**依赖 `pwsh` 执行命令的 `workspace-write` 任务；
- R53 主线的 Worker 因此只能使用 `danger-full-access`，**这本身削弱了本轮"最小权限"的论证强度**，已在执行报告中如实标注；
- 不影响 `read` / `write` / `glob` / `grep` 等文件工具（它们走另一条文件系统后端）。

**已排查**

| 检查 | 结果 |
|---|---|
| 目录 ACL 是否缺少当前用户 | 否：`Authenticated Users` = `Modify`，`Users` = `ReadAndExecute`，均继承 |
| 换工作区（`F:\DSH\tmp`、轮次目录） | 同样失败 |
| 换权限模式为 `danger-full-access` | **立即正常**（同一命令、同一目录） |
| 会话 `IsInRole(Administrator)` | `False` |

**根因判断（不足以定论）**

`workspace-write` 模式要求在启动前给工作区**授予写权限**（`SetNamedSecurityInfoW` grantWrite）。当前用户既是 `F:\DSH` 属主、又是 `Authenticated Users`（已有 `Modify`），但仍然拿不到 `WRITE_DAC`。合理解释是：`SetNamedSecurityInfoW` 需要**显式** `WRITE_DAC`，而 `Modify` **不含** `WRITE_DAC`；属主身份只对 `F:\DSH` 本身有效，对 `F:\DSH` 之下由继承得来的子目录无效。

> 这是推测，本轮**未做** `WRITE_DAC` 实测（需要改 ACL 或提权，超出授权）。**保持未证实状态。**

**建议**

1. 沙箱授权前先检测 `WRITE_DAC`，失败时给出可操作的诊断（而不是只说 grant failed）；
2. 或改为「无需改 ACL」的授权实现（例如仅用 Job + 令牌约束）；
3. 与既有记忆条目「DSH 在 workspace-write 权限模式下 pwsh 工具会因 Windows ACL 授权失败」一致，说明这是**本机复现的长期问题**，不是本轮新引入。

**证据文件：** `05_reports/defect-workspace-write.txt`

---

## F-R53-02：Worker 被杀后其子进程不存活

**严重度：** 中（影响"用 Worker 派生孤儿演示回收"的可选方案，不影响回收机制本身）

**观察到的现象**

两次注入尝试（attempt1、attempt2）中，Main 只终止 Worker 根进程（`TerminateProcess`，不用 `TerminateJobObject`），Job 成员数变化为：

```text
attempt1: 4 → 0      （约 2.5 秒内排空）
attempt2: 10 → 4 → 0 （约 3 秒内排空）
```

即 Worker 派生的子进程（`uvx.exe`、Blender MCP 的 `python.exe`、Worker 自己 spawn 的 `ping.exe`）**随根进程一起退出**，Job 随即为空。Watchdog 于是正确判定为 `NORMAL_CLOSE`（不是误判）。

**复现步骤**

1. `Mode=inject` 让 Worker 用 `Start-Process` 派生 `ping -n 900`；
2. 等 `out/helper.pid` 出现；
3. `TerminateProcess(workerRootPid)`；
4. 观察 Job PID 列表在 2~3 秒内归零。

**影响范围**

- 无法用「Worker 自己派生的孤儿进程」来演示回收；
- **但回收机制本身未被推翻**：`TerminateJobObject` 对仍在 Job 内的成员有效（见下方 TASK-02 最终运行）；
- 说明本机 `dsh headless` Worker 的子进程有「父死子亡」的清理行为（可能来自 Node/Electron 的进程管理或 MCP 客户端的 shutdown 回调）。

**当前处置（必须如实说明）**

R53 的 TASK-02 改用 **launcher 在 Main 侧创建、并加入同一个具名 Job 的额外成员**（`extraMembers=2`，`ping.exe`）作为「必须在回收后消失」的验证对象。

- 这些成员**确实是本次 Job 的成员**（由 `AssignProcessToJobObject` 加入，`launcher-verdict.json` 记录 `assigned=true` + `pid` + `startUtc`）；
- 但它们**不是 Worker 的派生进程**，报告里必须按「Main 侧创建的 Job 成员」表述，**不得**描述为「Worker 残留」；
- 因此 TASK-02 证明的是「**Job 成员回收**」，而**不是**「Worker 崩溃遗留后代回收」。

**证据文件：** `02_task-02_attempt1_natural-drain/`、`02_task-02_attempt2-3_stale-verdict-pollution/`

---

## F-R53-03：任务目录跨运行复用导致陈旧 verdict

**严重度：** 高（会让整条链路基于错误状态运行，且**看起来**像成功）

**观察到的现象**

早期版本 `$taskDir = '02_task-02'` 固定。第二次运行注入时：

1. `launcher-verdict.json` 与 `watchdog-verdict.json` 仍是**上一次**运行留下的；
2. Main 读到旧 verdict，拿到**上一次**的 `rootPid`/`watchdog` 状态；
3. 于是对**一个已经不存在的 Job** 做 witness 分配：
   ```text
   WITNESS_STARTED [not-assigned] openJobWin32=1008
   FAILURE_INJECTED [fail] win32=87
   ```
   `1008` = `ERROR_NO_TOKEN`（此处表现为 Job 名已不存在），`87` = `ERROR_INVALID_PARAMETER`。

**复现步骤**

1. 同一 `RunStamp` 下连续运行两次 `-Mode inject`；
2. 第二次运行不清理 `02_task-02` 目录；
3. 观察 `WITNESS_STARTED` 的 `openJobWin32=1008`。

**影响范围**

- 任何「固定目录 + 多次运行」的组合都会读到陈旧状态；
- 最危险的是它**不会报错**，而是给出一个看似合理但错误的结论。

**修复（已实施）**

1. `$taskDir` 加入 `$RunId`，每次运行唯一：
   ```powershell
   $taskDir = Join-Path $evidenceDir ('02_' + $TaskId.ToLower().Replace('_','-') + '_' + $RunId)
   ```
2. 启动时**拒绝**在已有 `launcher-verdict.json` / `watchdog-verdict.json` 的目录里运行：
   ```powershell
   foreach ($stale in @('launcher-verdict.json','watchdog-verdict.json')) {
     if (Test-Path (Join-Path $taskDir $stale)) { throw 'stale evidence in a fresh run directory' }
   }
   ```
3. 顺带修了 `$RunId` **在赋值前被使用**的顺序缺陷（原写法拼出空后缀，所有运行共用 `02_task-02_`）。

**验证**

修复后连续运行 TASK-01 / TASK-02 各一次，`task-final.json` 中 `runId` 与目录名一一对应，未再出现 `1008`。

**证据文件：** `02_task-02_attempt2-3_stale-verdict-pollution/`

---

## F-R53-04：Watchdog 用本地时间比较 UTC deadline，首采即误判 TIMEOUT

**严重度：** 高（会让每次正常运行都被误判为超时并触发不必要的 Job 回收）

**观察到的现象**

TASK-01 第一次运行，Worker 刚启动 1 秒 Watchdog 就报：

```text
WATCHDOG_DETECTED [timeout] maxSeconds=420 jobPidCount=4
RECLAIM_COMPLETED [RECLAIMED]
```

而 `maxSeconds=420`。

**根因**

```powershell
$startedUtc = (Get-Date).ToUniversalTime()   # UTC
$deadline   = $startedUtc.AddSeconds($MaxSeconds)
...
if ((Get-Date) -ge $deadline) { ... }        # 本地时间（UTC+8）
```

本机时区为 UTC+8，本地时间**永远**比 UTC deadline「更晚」，于是第一次采样就成立。

**为什么这是有价值的发现**

它精确复现了 R52 遗留的 L-2「时间线可信性」问题的现实版本：**混用 UTC 与本地时间会让时间判据恒真**，而且不会报错。本轮是在真实运行中撞上的，不是构造的。

**修复（已实施）**

把所有时间比较统一到 UTC：

```powershell
$lostAt = (Get-Date).ToUniversalTime()
$elapsedSinceLoss = (((Get-Date).ToUniversalTime()) - $lostAt).TotalSeconds
if (((Get-Date).ToUniversalTime()) -ge $deadline) { ... }
```

**验证**

修复后 TASK-01 运行 176 秒，Watchdog 全程 `workerAlive=true`，最终 `NORMAL_CLOSE`，未再出现误判。

**证据文件：** 首次失败运行的 `watchdog-verdict.json`（已随 `02_task-01_firstnormal-run_rev1/` 前的失败目录保留；若目录已归档，见 `01_orchestration/events.attempts-1-3.jsonl` 中的 `WATCHDOG_DETECTED [timeout]` 记录）

---

## F-R53-05：`Start-Process -ArgumentList` 按空格切分参数

**严重度：** 中（导致 launcher 完全无法启动，但失败是显式的）

**观察到的现象**

```text
LAUNCH_RESULT=EXCEPTION CreateFileW failed for Harness\DeepSeek, win32=3
```

路径 `F:\DeepSeek Harness\...` 被空格切成 `F:\DeepSeek` 和 `Harness\...`，于是 `CreateFileW` 去找 `Harness\DeepSeek`（`win32=3` = `ERROR_PATH_NOT_FOUND`）。

**根因**

```powershell
$launchArgs = @('-File', $launcherPath, '-ArgumentLine', $workerArgLine, ...)
Start-Process -FilePath $psExe -ArgumentList $launchArgs
```

PowerShell 的 `-ArgumentList` 在拼接成命令行时不做引号保护，含空格的数组元素会被直接展开。

**修复（已实施）**

所有 launcher / watchdog 参数改为经**单个 JSON 配置文件**传递：

```powershell
$launcherConfig = Join-Path $taskDir 'launcher-config.json'
# ... 写入 jobName / exe / argumentLine / workDir / verdictPath / stdInPath ...
Start-Process -FilePath $psExe `
  -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $launcherScript + '" -ConfigPath "' + $launcherConfig + '"')
```

**验证**

修复后 `launcher-verdict.json` 的 `exe` 字段完整保留 `F:\DeepSeek Harness\DeepSeek Harness.exe`，`launched=true`、`assigned=true`。

**证据文件：** `02_task-01_firstnormal-run_rev1/launcher.stdout.txt`（`CreateFileW failed for Harness\DeepSeek, win32=3`）

---

## 回溯：这些 Bug 是否影响最终结论

| Bug | 是否影响最终 PASS 判定 | 说明 |
|---|---|---|
| F-R53-01 | **是（限制）** | Worker 用了 `danger-full-access`，因此本轮**不能**声称"在最小权限下运行" |
| F-R53-02 | **是（限制）** | TASK-02 的回收对象是 Main 创建的 Job 成员，**不是** Worker 残留后代 |
| F-R53-03 | 否 | 已修复，最终运行目录唯一 |
| F-R53-04 | 否 | 已修复，最终运行 Watchdog 行为正确 |
| F-R53-05 | 否 | 已修复，最终运行 launcher 正常 |

**本轮未删除任何失败运行的原始证据**，共保留 5 个尝试目录（attempt1 / attempt2-3 / attempt4 / attempt5 / firstnormal-run_rev1）+ 2 个 rev2 运行 + 2 个最终运行。
