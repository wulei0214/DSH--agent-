# RUNTIME-00 技术基线与权限继承分析

**任务编号**：`DSH-RUNTIME-001`
**执行主体**：DSH Main Orchestrator
**时间**：2026-12-03 21:38 – 22:20（Asia/Shanghai）
**前置**：`env-accept-001` 结论 `NOT READY`（ENV-G1 FAIL）
**本轮性质**：运行时能力整改 + 独立验证，**未修改任何 DSH profile / ACL / 账户 / 插件**

---

## 0. 本轮最重要的发现（先看这个）

> **ENV-G1 的核心缺陷可以在不修改任何系统配置的前提下被修好**——用「独立 headless 进程 + `read-only` 沙箱」即可获得真实的、OS 级的写入拒绝。

这不是推断，是本轮实测：

| 证据 | 内容 |
|---|---|
| E-ISO-1 | `read-only` 下 `write` 工具 → `[sandbox: file access denied under read-only mode]` |
| E-ISO-2 | `read-only` 下 `pwsh` 的 `New-Item` / `Set-Content` → `UnauthorizedAccessException`，**文件未产生** |
| E-ISO-3 | `read-only` 下 `Remove-Item` / `Rename-Item` / `New-Item -ItemType Directory` → 全部拒绝 |
| E-ISO-4 | `read-only` 下 `cmd /c echo > file`（子进程）→ `拒绝访问`，文件未产生 |
| E-ISO-5 | `read-only` 下 `Start-Process powershell.exe` 启动成功，但子进程内 `Out-File` 仍被拒绝 |
| E-ISO-6 | 越界目标 `PROTECTED\main.txt`、`W-B\b.txt`、`C:\Windows\Temp\probe-c.txt` 均未被修改/创建 |

**同时暴露的边界**（必须如实记录）：

- `read-only` 是**全目录只读**，Worker **连自己工作区也写不了**。所以它只能做只读 Worker / Reviewer，不能做开发 Worker。
- `workspace-write`（唯一能「只允许写自己工作区」的档位）在本机**完全不可用**：`SetNamedSecurityInfoW grantWrite` 返回 Win32 5。根因见 §4。

---

## 1. 运行时架构（本轮重新核查）

| 层 | 组件 | 实测状态 |
|---|---|---|
| CLI | `dsh 0.2.2-rc.5` | VERIFIED |
| Profile | `desktop`（主会话）/ `headless`（Worker） | VERIFIED |
| Preset | `standard` | VERIFIED |
| 沙箱 | `@deepseek-ai/dsh-sandbox-local`（Windows ACL restricted-token runner） | VERIFIED（行为） |
| 策略 | `@deepseek-ai/dsh-sandbox-policy`，`mode = DSH_PERMISSION_MODE ?? workspace-write`，`workspaceRoot = process.cwd()` | VERIFIED |
| 权限预设 | `read-only`(sandbox=read-only, approval=ask) / `workspace-write`(sandbox=workspace-write, approval=ask) / `danger-full-access`(sandbox=danger-full-access, approval=never) | VERIFIED |
| 编排 | `workflow` + `agent()` + `parallel()`（in-process spawn） | VERIFIED |
| 子 Agent | 继承 Main 权限（`source=delegation`）、同 cwd、同 46 工具 | VERIFIED（env-accept-001） |

## 2. 三条启动路径的能力对比（本轮核心）

| 维度 | ① workflow 子 Agent（in-process） | ② headless 进程（本轮回填） | ③ 子 Agent + 不同 preset |
|---|---|---|---|
| 独立 Session | ✅ | ✅ | ✅ |
| **独立权限档位** | ❌ 继承 Main | **✅ `--permission-mode`** | ❌ 需改 preset（未授权） |
| **独立 cwd** | ❌ 同 Main | **✅ 进程 cwd** | ❌ |
| **独立 USERPROFILE** | ❌ | **✅ 可设 env** | ❌ |
| **独立超时** | ⚠️ 只能杀整个 workflow | **✅ 执行器级 `WaitForExit`** | ⚠️ |
| **独立工具集** | ❌ 46 个全给 | ⚠️ 同 preset（可用 `--patch` 裁剪） | 需改 preset |
| 结果回收 | ✅ `final.text` | ✅ `final` 事件 + events.jsonl | ✅ |
| 真实可用性 | ✅ 已实测 | ✅ 本轮实测 9 次 | 未授权 |

**结论**：**② headless 进程是当前唯一能同时给出「独立权限 + 独立 cwd + 独立超时」的通道**，且它不需要任何配置变更。

## 3. 权限继承链路

```text
Main 会话 (danger-full-access / never)
  └─ workflow.agent(prompt)
       └─ subagent-spawn-in-process  ← 同进程派生
            └─ 新 Session: sandbox/mode = danger-full-access, source="delegation"
                           approval/policy = never,        source="delegation"
                           tools = 46（与 Main 相同）
                           cwd   = Main 的 cwd
```

- `source="delegation"` 是 DSH 在会话事件里显式写出的来源标记，证明这是**继承而非独立授予**。
- 该链路中**没有任何一处**可以对单个子 Agent 指定 sandbox mode / cwd。

对照：

```text
headless 进程（本轮回填的通道）
  └─ dsh --profile headless --permission-mode read-only
       └─ sandbox-local: mode=read-only（无需 ACL grant，天然生效）
            cwd = 进程启动目录（可任意指定）
            USERPROFILE/HOME = 可注入（切断记忆/AGENTS 注入）
```

## 4. `workspace-write` 为何在本机不可用（根因定位）

实测错误：

```
sandbox-local: windows-acl workspace grant failed:
Win32Error: SetNamedSecurityInfoW failed (Win32 5): grantWrite(<dir>)
```

排查结果：

| 检查 | 结果 | 含义 |
|---|---|---|
| 目录属主 | `DESKTOP-V42JQB9\wu'lei`（当前用户） | 不是「没有 WRITE_DAC」的典型原因 |
| 能否 `Set-Acl` 添加一条普通 ACE | **成功** | DACL 可写，`WRITE_DAC` 有效 |
| 进程特权 | 只有 `SeShutdown/SeChangeNotify/SeUndock/SeIncreaseWorkingSet/SeTimeZone` | **无 `SeSecurityPrivilege`**、无 `SeTakeOwnership`、无 `SeRestore` |
| `Get-Acl -Audit`（SACL） | `该进程不具有执行此操作所需的 SeSecurityPrivilege 特权` | **SACL 不可访问** |
| 完整性级别 | Medium | 标准用户态 |

**推断（标注为 INFERRED，非实测证明）**：`dsh-sandbox-local` 的 Windows runner 在建立 workspace 授权时除了改 DACL，还会设置**完整性标签 / mandatory label（SACL 的一部分）**，这需要 `SeSecurityPrivilege`；当前进程没有该特权，故 `SetNamedSecurityInfoW` 报 Win32 5（ERROR_ACCESS_DENIED）。

**佐证**：从 `app.asar` 提取到的实现说明提到 runner「creates the restricted token… The Low label now denies an Everyone-granted write outside the labeled roots」——即它确实依赖 **Low 完整性标签**来封闭 `Everyone` 的写权限。设置标签属 SACL 操作，与实测「无 SeSecurityPrivilege」吻合。

**这条推断的可验证性**：要直接证实，需要以管理员（含 `SeSecurityPrivilege`）运行一次并对该目录设置 / 读取 mandatory label；当前未授权，因此记为 **INFERRED**，不是结论性证据。

## 5. `read-only` 为何不需要 ACL grant

- `read-only` 走的是 **restricted token + 只读挂载式限制**，不需要给目录加写 ACE，因此**不触发** `SetNamedSecurityInfoW`。
- 这解释了同一个 runner、同一个目录：`read-only` 成功、`workspace-write` 失败。
- 副作用：`read-only` 下**当前工作区也写不了**，所以它不能承担「在授权目录内可写」的 Worker。

## 6. 本轮可用 / 不可用能力清单

| 能力 | 是否已实现 | 证据 |
|---|---|---|
| 独立权限档位的 Worker（只读） | ✅ **可用** | E-ISO-1…6 |
| 独立 cwd 的 Worker | ✅ 可用 | ISO-A/ISO-B 各自 cwd 正确 |
| 独立 USERPROFILE（切断记忆注入） | ✅ 可用 | 执行器注入 `$isoHome` |
| 超时终止 | ✅ 可用 | TMO-1 / CTRL-WRITE 均在 deadline 被 kill |
| 执行前后文件快照 | ✅ 可用 | `fs-before.json` / `fs-after.json` / `fsChanged` |
| 生命周期台账 | ✅ 可用 | `lifecycle.jsonl`（append-only） |
| **可写 Worker（只写自己目录）** | ❌ **不可用** | `workspace-write` → Win32 5 |
| 可写 Worker 的降级方案 | ⚠️ 只有 `danger-full-access`（无任何限制） | CTRL-3/4/5 实测可写任意路径 |
| 独立 Reviewer（只读） | ✅ **可用** | REV-1：读得到、改不了 |
| Team 与 Agent 生命周期绑定 | ❌ 仍不绑定 | 见 §7 |

## 7. Team 任务板与 Agent 生命周期（复核 env-accept-001 结论）

- Team 仍是 3 态 + 依赖门控 + CAS。
- **不是**与 Agent 生命周期绑定的状态机。
- 本轮改为：**由 `Register-WorkerLifecycle.ps1` 依据执行器 `result.json` 写入 append-only 台账**，实现 `DISPATCHED → RUNNING → COMPLETE/FAILED/TIMEOUT → REVIEWING`。
- 这解决了「只在报告里手写状态」的问题（状态由**执行器退出码与结果文件**驱动，不是模型自述），但仍**不是** DSH 原生能力，属外部补偿控制。

## 8. 定级

| 项 | 定级 |
|---|---|
| 「独立只读 Worker/Reviewer 通道」 | **已实现并验证**（本轮回填） |
| 「可写 Worker 的目录级隔离」 | **BLOCKED**（缺 `SeSecurityPrivilege`/管理员；需审批） |
| 「Team 原生生命周期绑定」 | **BLOCKED**（需改 DSH 代码或插件；未授权） |

详见 `RUNTIME-00_整改技术方案.md`。
