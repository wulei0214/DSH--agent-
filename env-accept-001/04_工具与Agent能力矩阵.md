# D05 工具与 Agent 能力矩阵

**任务编号**：`DSH-ENV-ACCEPT-001`
**实测环境**：DSH `0.2.2-rc.5` / profile `desktop` / preset `standard`（主）
对照： profile `headless`（组合差异）

## 1. 工具矩阵

| 类别 | 工具 | desktop | headless | 行为验证 | 说明 |
|---|---|---|---|---|---|
| **文件读** | `read` / `read_image` | ✅ | ✅ | 实测 | — |
| | `glob` / `grep` | ✅ | ✅ | 实测 | — |
| **文件写** | `write` / `edit` | ✅ | ✅ | read-only 档位下被拒 | 受沙箱档位约束 |
| **Shell** | `pwsh` | ✅ | ✅ | 实测 | Win32 下 `bash` disabled |
| **编排** | `workflow` | ✅ | ✅ | **实测派发成功** | 核心派发通道 |
| | `send_message` | ✅ | ✅ | 未行为验证 | 用于与子 Agent 续话 |
| | `wait_agent` | ✅ | ✅ | 未行为验证 | — |
| | `list_agents` | ✅ | ✅ | 部分 | 只能看到已存在的 Agent |
| | `subagent` | ❌ | **✅** | 未行为验证 | **desktop 缺失** |
| | `subagent_fork` | ❌ | **✅** | 未行为验证 | 同上 |
| | `interrupt_agent` | ❌ | ❌ | — | 未注册 |
| **Team** | `team_task_create/get/list/update` | ✅ | 未测 | **实测全流程** | 3 态 + 依赖 + CAS |
| **Worktree** | `create_worktree` | ❌ | ❌ | — | 未安装 bundle |
| **任务/job** | `job_list/output/kill` | ✅ | ✅ | 实测取消 | — |
| **记忆** | `memory_*` | ✅ | 未测 | 未行为验证 | — |
| **插件** | `plugin_manager` | ✅ | 未测 | 不可用（approval=never） | 变更操作会被拒绝 |
| **MCP** | `mcp__blender__*` | 2 个 | 12 个 | 未行为验证 | desktop 精简 |
| **网页** | `web_fetch` / `web_search` | ✅ | ✅ | 本会话未用 | — |
| **技能** | `skill` | ✅ | ✅ | 实测（子 Agent 收到 20 KB 技能目录） | — |
| **其他** | `todo_write` / `present` / `ask_user_question` / `schedule_*` / `create_goal` / `update_goal` | ✅ | 部分 | — | — |

**总计**：desktop 46 个 / headless 44 个（枚举自会话 header）。

## 2. Agent 能力矩阵

| 能力 | 是否具备 | 证据 | 等级 |
|---|---|---|---|
| 创建同进程子 Agent | **是** | 2 个真实子 Agent | VERIFIED |
| 并发创建多个 | **是** | `parallel()`，start 差 14 ms | VERIFIED |
| 子 Agent 独立 Session | **是** | 不同 Session ID | VERIFIED |
| 子 Agent 独立进程 | **否**（`spawn-in-process`） | dump-config `provider: spawn` 即 in-process | VERIFIED |
| 子 Agent 独立权限 | **否** | 继承 `danger-full-access` | VERIFIED |
| 子 Agent 独立 cwd | **否** | cwd 与 Main 相同 | VERIFIED |
| 子 Agent 独立工具集 | **否** | 46 个与 Main 相同 | VERIFIED |
| 子 Agent 再委派 | **否**（depth 上限 1） | 实测子 Agent 工具集**无 `subagent`**，但**有 `workflow`**（理论上仍可再派发，未见限制） | 部分验证 |
| 子 Agent 可见 Team 工具 | **是** | 子 Agent `request/header` 含 `team_task_create/get/list/update` | VERIFIED |
| 子 Agent 结果回收 | **是** | `final.text` 完整 | VERIFIED |
| 子 Agent 中途干预 | **否** | 无 `interrupt_agent`；`send_message` 语义未测 | UNVERIFIED |
| 独立 Reviewer 角色 | **否** | 无角色级工具白名单 | FAIL |

## 3. Workflow 与 subagent 的差异（对编排方案很关键）

| 维度 | `workflow`（desktop 可用） | `subagent`（仅 headless） |
|---|---|---|
| 调用形式 | JS 脚本，`agent()`/`parallel()`/`pipeline()` | 单次工具调用 |
| 编排表达力 | 强（分支、循环、聚合） | 弱（一次一个） |
| 返回结构 | 可 `schema` 校验 | 文本 |
| 是否可嵌套 | 否 | 否 |
| 与 Team 是否联动 | 否 | 否 |
| 子 Agent 可见性 | `list_agents` 可查 | 同 |

**建议**：desktop 下用 `workflow` 做编排；headless 下可用 `subagent` 做单次委派。两者**都不提供权限隔离**。

## 4. 能力边界总结

**能做**：
- 派发真实子 Agent（并发/串行）
- 完整回收结果
- Team 任务板做状态与依赖
- 取消自己发起的 job
- headless 只读进程做真正受限的只读任务

**不能做**：
- 给子 Agent 降权
- 指定子 Agent 的 cwd
- 限制子 Agent 的工具集
- 独立 Reviewer
- 失败/超时语义
- ACCEPTED/REWORK 工具化
- 自动 Worktree 管理
