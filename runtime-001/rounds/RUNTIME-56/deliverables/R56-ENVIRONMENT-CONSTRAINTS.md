# RUNTIME-56 环境约束实测记录（关键边界）

> 本文记录本轮**实测得到**、而不是推测的环境事实。它们直接决定了 R56 的架构取舍，
> 也是「哪些能力本轮不能证明」的原始依据。

## 一、沙箱模式下的工具可用性矩阵（实测）

测试方法：真实启动 headless Worker（`--profile headless --patch <model-patch> --json`），
在同一 cwd 下依次调用不同工具，观察 `tool_result` 的 `status` / `error.code`。

| 权限模式 | `write` 工具 | `pwsh` 工具 | 工作目录外写入 |
|---|---|---|---|
| `read-only` | 拒绝（预期） | 拒绝（预期） | 拒绝 |
| `workspace-write` | **成功** | **失败**（`SANDBOX_PREPARATION_FAILED`） | 拒绝（`file access denied under workspace-write mode`） |
| `danger-full-access` | 成功 | **成功** | 不设限 |

### 1.1 `workspace-write` 下 pwsh 失败的确凿证据

`write` 工具成功：
```
CALL write   -> RES completed ok        (probe-write.txt 实际落盘，内容校验通过)
```
同一进程内紧接着调用 `pwsh`：
```
CALL pwsh    -> RES error SANDBOX_PREPARATION_FAILED
Error: sandbox-local: windows-acl workspace grant failed: Win32Error: SetNamedSecurityInfoW failed
       (Win32 5): grantWrite(F:\DSH\tmp\r56-wt)
```

修复 worktree 的 `WRITE_OWNER` 后，错误前移到 temp 物化阶段：
```
Error: sandbox-local: windows-acl temp grant materialization failed and its cleanup also failed:
       Win32Error: SetNamedSecurityInfoW failed (Win32 5): grantWrite(F:\Claude\temp\dsh-HPnaTS)
```

### 1.2 已尝试的修复与结果（`diagnose-windows-sandbox-acl`）

| 目标路径 | 修复前 WRITE_OWNER | 修复后 WRITE_OWNER | 验证 | 原操作重试结果 |
|---|---|---|---|---|
| `F:\DSH\tmp\r56-wt` | False | True | verified | 仍失败（错误前移到 temp 阶段） |
| `F:\Claude\temp`（= `$env:TEMP`） | False | True | verified | 仍失败（`dsh-<6位随机>` 子目录 `grantWrite` Win32 5） |

**已达技能规定的停止条件**：temp 授权连续两次失败即停止再修复，不做第三次尝试。
两个目录的 ACL 变更均有备份与回滚脚本：
`F:\DSH\tmp\r56-acl-recovery\acl-backup-*.json(.ps1)`，
报告：`acl-report-611b1e81….jsonl`（worktree）、`acl-report-0dc4f16c….jsonl`（temp）。

### 1.3 结论

- 在**本机当前账户 + 默认 TEMP** 组合下，`workspace-write` 的 ACL 物化链路无法完成，
  `pwsh` 工具被确定性阻断（每次错误里的 `dsh-XXXXXX` 目录名不同，说明是每次新建临时目录时失败）。
- 这不是 R56 代码能修的问题（发生在 DSH 沙箱宿主准备阶段）。
- 与项目记忆中已记载的现象一致：「workspace-write 模式下 pwsh 工具会因 Windows ACL 授权失败
  （Win32Error 5，SetNamedSecurityInfoW grantWrite 工作区）而完全无法执行」。

## 二、由此确定的设计取舍

任务书 TASK-03 要求 Worker「实际修改代码、补充测试、**运行验证**」。
在实测约束下，这三件事**不可能由同一个 workspace-write Worker 全部完成**：

- 它能改代码（`write`/`edit` 可用）、能写测试文件；
- 但它**无法运行** `pwsh`，所以无法自测、也无法用 shell 校验产物。

因此 R56 采用如下分工，并如实标注：

| 环节 | 承担者 | 依据 |
|---|---|---|
| 代码/测试文件的编写 | Worker（`workspace-write`，cwd=Worktree） | `write` 工具可用，且沙箱阻止越界写入 |
| 测试的实际执行 | **Main**（本会话，`danger-full-access`） | Worker 侧 pwsh 被确定性阻断 |
| 交付物验收 | **Main**（读契约 + 独立复跑） | 不能采信 Worker 自报，且 Worker 本来就无法自报测试结果 |

这条分工**不是**为了绕过验收标准，而是环境约束下的唯一可行路径；
并且它恰好强化了任务书 TASK-05 的要求——Main 必须独立运行验收，不能复制 Worker 的 PASS。

## 三、必须如实声明的边界（不得扩大解读）

1. `workspace-write` 是**基于 cwd 的路径沙箱**，不是 OS 级账户隔离。同账户、同一令牌。
2. Git 分支与 Worktree 是**开发协作边界**，不是安全隔离。
3. `read-only` 只拒写、不做读隔离（R55 已实测，本轮未推翻该结论）。
4. 本轮**未**解决 `workspace-write` 下 pwsh 不可用的问题；这是 DSH 宿主侧缺陷，
   只能靠切换到 `danger-full-access` 绕过，而后者不提供沙箱约束。
5. 因此「Worker 自主运行测试」这一能力，**本轮不能证明**。