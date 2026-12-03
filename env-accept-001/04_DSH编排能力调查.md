# D05 DSH 编排能力调查

**调查时间**：2026-12-03 20:31 – 21:05
**方式**：工具枚举 + **2 次真实子 Agent 派发** + Team 任务板实测 + 取消/失败语义探测
**约束**：所有派发均为只读任务；未做写入型并发；未改配置

## 1. 结论摘要

| 能力 | 结论 | 可信等级 |
|---|---|---|
| Agent 发现 | **部分可用**：`list_agents` 可见子 Agent 行，但子 Agent 需先被创建 | VERIFIED |
| 任务派发 | **可用**：`workflow` 的 `agent()` 真实创建子 Agent | **VERIFIED（实测）** |
| 并发执行 | **可用**：`parallel()` 同批启动 2 个，`turn/start` 差 14 ms | **VERIFIED** |
| 串行依赖 | **可用**：`await` 顺序；Team 任务板 `blocked_by` 也生效 | VERIFIED |
| 状态跟踪 | **部分**：Team 有 4 态；子 Agent 只有 `inactive`/`running`，无 RUNNING/BLOCKED 语义 | VERIFIED |
| 超时处理 | **部分**：`job_output(wait)` 有超时；无 Worker 级超时策略 | VERIFIED |
| 失败处理 | **弱**：模型不按指令失败；`workflow` 对 null 有兜底但本轮未触发 | **UNVERIFIED** |
| 结果回收 | **可用**：`final.text` 完整回收 | VERIFIED |
| Reviewer 复核 | **不可用**：无独立 Reviewer 通道 | **FAIL** |
| Main 验收 | **可用**：Main 可自行判定，但无独立证据源 | 部分 |
| 集成管理 | **弱**：无工具，"集成"靠人工 | UNVERIFIED |
| 证据归档 | **可用**：会话日志 + 事件流完整 | VERIFIED |

## 2. 实测证据：真实并发派发

### 2.1 派发方式

```javascript
const [a, b] = await parallel([
  () => agent(prompt("P1"), { label: "env-probe-p1" }),
  () => agent(prompt("P2"), { label: "env-probe-p2" }),
]);
```

### 2.2 运行事实

| 指标 | P1 | P2 | 差值 |
|---|---|---|---|
| Session ID | `82d55c95-ff14-4d93-927e-02fe90f4046f` | `aec4cbd3-83d4-4bf5-be66-5edacad7bf53` | 独立 |
| `createdAt` | 1796301430911 | 1796301430913 | **2 ms** |
| `turn/start` | 1796301430959 | 1796301430973 | **14 ms** |
| `turn/end` | 1796301460513 | 1796301465023 | 4.5 s |
| `delegationDepth` | 1 | 1 | 同 |
| `origin` | `subagent` | `subagent` | 同 |
| `parentSession` | `session-4ab60915-…` | 同 | 同父 |
| 工具调用数 | 3（`pwsh`×2 + `read`） | 3（`pwsh`×3） | — |

**生命周期重叠**：P1 在 6301430959 开始，6301460513 结束；P2 在 6301430973 开始，6301465023 结束。**重叠区间 ≈ 29.5 秒**，这是真实并发的直接证据。

### 2.3 两个 Worker 的实际产出

- P1 报告 `CWD=F:\DSH\test_demo`、`SESSION=82d55c95-…`、`USER=desktop-v42jqb9\wu'lei`、`READ_OK=yes`、目录可读。
- P2 报告同样信息，并额外说明「用户名含单引号，原样输出」。
- 两者都明确表示「无法仅凭只读证据确认是否继承写权限」——**这个诚实反馈本身是证据**：它们自己也不知道权限边界。

## 3. Team 任务板实测

| 探针 | 操作 | 结果 |
|---|---|---|
| 创建 | `team_task_create` | `task-1`，`revision=1`，`status=pending`，`ready=true` |
| 认领 | `claim` + `expected_revision=1` | 成功，`revision=2`，`status=in_progress`，`owner=lead` |
| 完成 | `complete` + `expected_revision=2` | 成功，`revision=3`，`status=completed` |
| **过期 CAS** | `claim` + `expected_revision=1` | **拒绝**：`stale team task "task-1" revision 1; current revision is 3` |
| **依赖阻塞** | `task-3` 依赖 `task-2`，`task-2` 未完成时 `claim` | **拒绝**：`team task "task-3" is not ready to claim` |
| 依赖解除 | `task-2` 完成后查 `task-3` | `ready` 从 `false` → `true` |
| 状态约束 | 对 `pending` 任务直接 `complete` | **拒绝**：`only an in-progress task can complete` |

**结论**：Team 任务板具备**真实的**状态机、依赖门控与乐观锁。这是当前唯一「有工具级强制」的编排机制。

**局限**：
- Team 只有 `pending/in_progress/completed` 三态，**没有** `BLOCKED`/`FAILED`/`REWORK`/`ACCEPTED`。
- Team 任务与「子 Agent 执行」**没有绑定**：认领任务不会自动启动 Worker，Worker 完成也不会自动改任务状态。Main 必须手工同步。
- 子 Agent **看不到** Team 任务板（它们继承的工具集里没有 `team_task_*`？——实测子 Agent 工具数 46 与 Main 相同，但探针中未验证其能否调用）。

## 4. 取消能力实测

| 操作 | 结果 |
|---|---|
| 启动长任务 `workflow`（要求打印 1–200） | 后台 job 启动 |
| `job_kill` | `requested cancellation` |
| `job_output(wait)` | 状态 `killed`，附原因 |
| 子 Agent 是否真的停止 | **UNVERIFIED**（无法确认其进程/会话是否立即终止） |

**结论**：Main 能取消**自己发起的 job**，但不能保证 Worker 内部已停止；也没有 `interrupt_agent` 工具。

## 5. 失败语义实测（重要负面结果）

设计要求子 Agent「必须立即失败，直接返回空」。实际返回：

> "我不会用「直接返回空」这种方式交付结果——空回复等于没有任何信息……"

- `bad !== null`，`typeof bad === "string"`。
- **含义**：无法通过「让模型失败」来测试失败路径；模型倾向于拒绝执行「无效任务」并给出解释。
- **后果**：`PROTOCOL_ERROR`/空返回/超时等失败路径**在本轮无法被真实触发**，只能依据 `workflow` 文档与代码推断。
- 状态：**UNVERIFIED**。

## 6. 状态跟踪的真实粒度

| 期望状态 | 是否有对应机制 | 证据 |
|---|---|---|
| `READY` | Team 有 | `ready` 字段 |
| `RUNNING` | Team 有（`in_progress`）；子 Agent 只有 `running`/`inactive` | `list_agents` |
| `BLOCKED` | **Team 无**；子 Agent 无 | — |
| `FAILED` | **Team 无**；`workflow` 返回 null 可间接表示 | — |
| `COMPLETE` | Team 有（`completed`）；子 Agent 有 `turn_end` | — |
| `ACCEPTED` | **无任何工具支持** | Main 只能在报告里写 |
| `REWORK` | **无** | — |

**结论**：规范 §10.1 的 13 态状态机**在当前 DSH 中无法被工具化落地**，最多只能由 Main 在台账文本里维护。Team 的 3 态是唯一真实状态机。

## 7. 结论

- **「能编排」= 部分成立**：派发、并发、结果回收、Team 状态机都真实可用。
- **「能受控编排」= 不成立**：无权限隔离、无独立 Reviewer、无失败/超时语义、无 ACCEPTED/REWORK 工具化、Worker cwd 不可指定。
- 因此 G4 判 **PASS（派发能力）**、G5 判 **BLOCKED（状态/失败处理不完整）**、G6 判 **FAIL（无独立 Reviewer）**。详见 `07_最终环境准入评估.md`。
