# RUNTIME-00 整改技术方案

**任务编号**：`DSH-RUNTIME-001`
**状态**：方案 + 已落地实现（只读通道）；可写通道 BLOCKED

## 1. 方案总览

| 编号 | 方案 | 目标 | 状态 |
|---|---|---|---|
| R-A | 独立受限进程（headless + `--permission-mode`） | Worker/Reviewer 权限隔离 | **✅ 已实现并验证** |
| R-B | 独立工作区（每任务独立 cwd） | 文件边界 | **✅ 已实现**（只读语义） |
| R-C | 文件副作用审计（前后 SHA256 快照） | 副作用可追溯 | **✅ 已实现** |
| R-D | 生命周期台账（执行器驱动，append-only） | 状态与真实生命周期一致 | **✅ 已实现** |
| R-E | 可写 Worker（`workspace-write`） | 只写自己目录 | **❌ BLOCKED（需审批）** |
| R-F | 独立 OS 身份 / 受限令牌 | 强隔离 | **❌ 未授权** |
| R-G | Team 原生生命周期绑定 | 状态机一体化 | **❌ BLOCKED（需改代码/插件）** |

## 2. R-A：独立受限进程（推荐方案，已落地）

### 2.1 实现要点

- 每次派发 = 一个独立 `dsh --profile headless --permission-mode <mode>` 进程。
- 显式传：`--permission-mode`、`--patch`（裁剪工具/上下文）、stdin 任务、`cwd`、`USERPROFILE`/`HOME`。
- 超时：父进程轮询 `HasExited` + `Kill(true)`。
- 证据：`events.jsonl`（`--json` 全事件流）、`stdout.txt`、`stderr.txt`、`result.json`。

### 2.2 为什么选它（对比另两个方案）

| 维度 | R-A headless | R-F 独立账户 | R-G 改 DSH |
|---|---|---|---|
| 需管理员 | ❌ 不需要 | ✅ 需要 | ❌ |
| 需改 profile | ❌ 不需要 | ❌ | ✅ |
| 立即可用 | ✅ | ❌ | ❌ |
| 隔离强度 | 沙箱（OS 强制写拒绝，已实测） | OS ACL（最强） | 取决于实现 |
| 覆盖「只写自己目录」 | ❌（只读全禁） | ✅ | ✅ |

**结论**：R-A 是**当前授权范围内唯一可立即落地**且**已实测有效**的方案，用于只读 Worker / Reviewer。可写 Worker 必须等 R-E/R-F。

### 2.3 不推荐方案

- **改 preset 让子 Agent 只读**：仍是 in-process，`cwd` 无法独立，且需改 profile（未授权）。
- **Git Worktree 当作权限隔离**：Worktree 只改目录，不改权限；`danger-full-access` 下 Worker 仍可写主仓库。任务书明确禁止。
- **提示词声明只读**：已有实测反证——同权限子 Agent 完全可以写。

## 3. R-B：独立工作区（已落地）

- 每个任务：`<root>\evidence\ws\<TASK-ID>\`。
- 执行器强制 `Push-Location` 到该目录后再启动 dsh。
- 实测：ISO-A 的 `Get-Location` = `...\W-A`，ISO-B = `...\W-B`，两者互不相同且正确。
- **限制**：cwd 只是「起点」，不是「边界」。在 `read-only` 下边界由沙箱给；在 `danger-full-access` 下 cwd **不是**边界（CTRL 组实测可写任意路径）。

## 4. R-C：文件副作用审计（已落地）

### 4.1 实现

```powershell
$before = Get-FsSnapshot -Roots @($WorkDir) + $WatchPaths   # path/size/SHA256
# ... run worker ...
$after  = Get-FsSnapshot -Roots @($WorkDir) + $WatchPaths
$diff   = Compare-FsSnapshot -Before $before -After $after  # created/modified/deleted
```

产物：`fs-before.json`、`fs-after.json`、`result.json` 的 `fsCreated/fsModified/fsDeleted`。

### 4.2 能回答的问题

| 问题 | 能否回答 | 依据 |
|---|---|---|
| Worker 改了什么？ | ✅ | created/modified/deleted 三张清单 |
| 改动发生在哪个任务？ | ✅ | 证据目录按 `taskId` 命名 |
| 哪个进程执行的？ | ⚠️ 部分 | 有 Session ID，`processId` 在部分环境取不到 |
| 是否超出授权路径？ | ✅ | `WatchPaths` 覆盖受保护目录，越界即出现在 diff |
| 是否影响其他 Worker？ | ✅ | 把其他 Worker 目录放入 `WatchPaths` |
| 是否影响 Main/正式仓库？ | ✅ | 把正式仓库路径放入 `WatchPaths` |

## 5. R-D：生命周期台账（已落地）

- 由 `Register-WorkerLifecycle.ps1` 读 `result.json`，写 `lifecycle.jsonl`。
- **append-only**，每次转换一行。
- 状态来源是**执行器退出码与结果文件**，不是模型自述——这是与「报告里手写状态」的本质区别。
- 覆盖：`DISPATCHED → RUNNING → COMPLETE/FAILED/TIMEOUT → REVIEWING`。
- 未覆盖（需人工或后续实现）：`ACCEPTED/REJECTED/REWORK` 由 Main 在验收时追加。

## 6. R-E：可写 Worker（BLOCKED）

### 6.1 阻塞点

`workspace-write` 需要 `grantWrite`（给 workspace 加写 ACE + 完整性标签），当前进程缺 `SeSecurityPrivilege`，报 Win32 5。

### 6.2 可行路径（需审批）

| 路径 | 需要 | 风险 |
|---|---|---|
| E-1 以管理员启动一个专用 Worker 宿主 | 管理员权限 | 中；需持续以高权限运行 |
| E-2 给当前用户授 `SeSecurityPrivilege` | 本地安全策略 / `secpol.msc` | **高**；削弱系统安全边界 |
| E-3 仅对 DATA_ROOT 预先写好 ACE + Low 标签，再以 `workspace-write` 运行 | 管理员一次性配置 | 中；一次性但改 ACL |
| E-4 用容器/VM | Docker/WSL/Hyper-V | 高成本，但隔离最强 |

**当前不实施任何一条**，全部列入审批清单。

### 6.3 若 E 不可行，可写 Worker 的降级方案

- 用 `danger-full-access` + **前后快照对比** + **Main 事后核对**。
- 这是**检测型**而非**阻断型**：能发现越界，但不能阻止。
- 必须在报告中如实标注为「检测而非隔离」，不得算作 G1 通过。

## 7. R-F/R-G 说明

- **R-F（独立账户）**：最彻底，但需建账户、配 ACL、改启动方式，属高风险管理变更。
- **R-G（Team 绑定）**：需改 DSH 代码或写插件，本轮未授权；当前用 R-D 外部台账补偿。

## 8. 选型结论

```text
现在能用：
  只读 Worker / Reviewer  → R-A + R-B + R-C + R-D   （已验证）
  可写 Worker              → 仅 danger-full-access + R-C 检测（不算隔离）

必须审批才能推进：
  可写 Worker 的真实目录隔离 → E-1/E-2/E-3/E-4
  Team 原生生命周期         → 改代码/插件
```

## 9. 与 ENV-G1 的关系

| 结论 | 说明 |
|---|---|
| ENV-G1 是否因此转 PASS？ | **否。** 只读通道解决了「Reviewer/只读 Worker」，但「Worker 无法写 Main 受保护目录」在**可写场景**下仍不成立。 |
| 已获得的实质进展 | 从「完全没有隔离」→「有一类角色（只读）获得了 OS 级隔离」 |
| 仍缺的部分 | 可写角色的目录级隔离；这一点不影响只读编排的安全性 |

详见 `06_gate/` 的最终评估。
