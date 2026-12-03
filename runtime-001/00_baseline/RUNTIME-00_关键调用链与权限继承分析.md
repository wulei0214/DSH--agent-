# RUNTIME-00 关键调用链与权限继承分析

**任务编号**：`DSH-RUNTIME-001`

## 1. 调用链 A：workflow 子 Agent（当前默认通道，权限不隔离）

```text
Main (session-4ab60915-…, desktop/standard, danger-full-access, never)
 │
 ├─ tool: workflow(script)
 │    └─ @deepseek-ai/dsh-tool-workflow
 │         └─ @deepseek-ai/dsh-workflow-ptc  (provider: spawn)
 │              └─ @deepseek-ai/dsh-subagent-spawn-in-process
 │                   └─ 新 Session（同进程）
 │                        sandbox/mode     = danger-full-access   ← source: delegation
 │                        approval/policy   = never                ← source: delegation
 │                        tools            = 46（与父相同）
 │                        cwd              = 父会话 cwd
 │                        parentSession    = 父会话 id
 │                        delegationDepth  = 1
 │                        origin           = subagent
 │
 └─ 回收：workflow 返回 agent() 的 final.text
```

**隔离缺口定位**：

| 环节 | 是否允许指定子 Agent 权限 | 证据 |
|---|---|---|
| `tool-workflow` 参数 | 否（无 permission / cwd 字段） | 工具 schema |
| `workflow-ptc` config | 仅 `provider` | `dump-config` |
| `subagent-spawn-in-process` config | 仅 `providerName` | `dump-config` |
| `tool-subagent` config | 仅 `provider` / `toolName` | `dump-config` |
| Session 创建时 | 权限由 `delegation` 继承 | 子 Agent 会话事件 `source="delegation"` |

> 也就是说：**在当前 DSH 版本里，in-process 子 Agent 的权限是「继承」语义，不是「授予」语义**，没有参数可以覆盖。

## 2. 调用链 B：headless 进程（本轮回填的隔离通道）

```text
Main
 │
 └─ Start-Process cmd.exe
      └─ cmd /c "dsh --profile headless --patch <iso> --permission-mode read-only --json - < prompt > events.jsonl"
           │   env: USERPROFILE=<isolated>  HOME=<isolated>  DSH_PERMISSION_MODE=read-only
           │   cwd: <worker workdir>
           │
           └─ @deepseek-ai/dsh-sandbox-policy  (mode=read-only, workspaceRoot=process.cwd())
                └─ @deepseek-ai/dsh-sandbox-local  (Windows ACL restricted-token runner)
                     └─ runner: 创建受限令牌 → 以受限令牌 spawn 子进程 → KILL_ON_JOB_CLOSE job
                          └─ 结果：所有写操作 → ERROR_ACCESS_DENIED（OS 层强制）
```

**关键点**：

1. `--permission-mode` 是**启动参数**，进程级生效，**不需要改 profile**。
2. `read-only` 路径**不需要 ACL grant**，因此绕过了本机 `workspace-write` 的 Win32 5 故障。
3. `USERPROFILE`/`HOME` 可注入 → 切断 `~/.agents/AGENTS.md`、`~/.deepseek-harness/MEMORY.md`、技能目录、当日日志注入。
4. `cwd` 即进程启动目录 → 每个 Worker 一个工作区，**真实生效**（ISO-A/ISO-B 实测 `Get-Location` 各自正确）。
5. 超时由父进程轮询 `HasExited` + `Kill(true)` 实现 → **不依赖 DSH 内部**。

## 3. 权限继承语义对比

| 语义 | 场景 | 可否被调用方覆盖 |
|---|---|---|
| **继承（delegation）** | in-process 子 Agent | ❌ 无参数 |
| **授予（launch arg）** | headless 进程 `--permission-mode` | ✅ 完全可控 |
| **配置（preset）** | desktop 会话内切换 | ❌ 需 UI/宿主操作 |

这正是「为什么必须用独立进程」的技术原因。

## 4. 沙箱实现层（从 asar 提取的说明，标注来源）

`app.asar` 内含 `dsh-sandbox-local` 的设计说明片段（原文摘录，仅作理解，**不作为能力证据**）：

> "The runner creates the restricted token, spawns the wrapped argv under it with the caller's stdio passed straight through, wraps the child in a `KILL_ON_JOB_CLOSE` job, mirrors the child's exit code, and revokes its self-managed temp grant on exit."
>
> "The seam materializes the deterministic workspace SID's ACE standing (once per workspace per server lifetime — the reuse cache)… `grantWrite` reads the current DACL and skips the re-propagation when the exact ACE already stands."
>
> "The Low label now denies an Everyone-granted write outside the labeled roots, so that former gap is closed."

**这三段解释了本机现象**：

1. `workspace-write` 需要「materialize workspace SID 的 ACE」→ 即 `grantWrite` → 需要改 DACL（+ 完整性标签）。
2. `read-only` 不需要 grant → 天然可用。
3. 该实现对**完整性标签（Low label）**有依赖 → 与实测「无 `SeSecurityPrivilege`」吻合，解释 Win32 5。

> 标注：以上是**机制解释**，不是「能力已验证」。能力验证见 RUNTIME-01 的实测矩阵。

## 5. 为什么不能用「改 preset」替代独立进程

| 方案 | 阻断点 |
|---|---|
| 新建 `worker-readonly` preset | 需改 desktop profile 的 bundle/preset 配置（本轮禁止） |
| 子 Agent 指定 preset | 当前 `workflow.agent()` 无 preset 参数 |
| 会话内切 preset | 需 UI/宿主操作，Main 无工具 |

即使改 preset 成功，**in-process 子 Agent 仍是同进程**，`cwd` 无法独立，所以**仍不能替代独立进程**。

## 6. 结论

- 权限隔离的**唯一可落地路径**（本轮授权范围内）是 **headless 独立进程**。
- 它解决：权限档位、cwd、超时、记忆注入。
- 它**不解决**：可写 Worker 的「只写自己目录」（因为 `workspace-write` 不可用）。
- 后者需要 **管理员/`SeSecurityPrivilege`**，属审批事项。
