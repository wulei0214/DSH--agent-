# RUNTIME-03 工作区隔离与文件副作用审计（ENV-G2 权限部分 / ENV-G7）

**任务编号**：`DSH-RUNTIME-001`
**实现物**：`impl\Invoke-IsolatedWorker.ps1` 的快照与对比函数

## 1. 独立工作区实现

| 能力 | 实现 | 验证 |
|---|---|---|
| 为 Worker 指定独立 cwd | `Push-Location $WorkDir` 后再启动 dsh | ISO-A 的 `Get-Location` = `...\W-A`；ISO-B = `...\W-B`，**各自正确** |
| 每任务独立目录 | `evidence\ws\<TASK-ID>\` | CTL/W-A/W-B/REVIEWER/DELIVERY 各自独立 |
| 不同 Worker 独立工作区 | 每个执行器调用传不同 `-WorkDir` | ✅ |
| 工作区与权限绑定 | `--permission-mode` 决定可写性 | `read-only` 下工作区也只读（实测） |
| 记录初始状态 | `fs-before.json`（path/size/SHA256） | ✅ |
| 记录执行后变更 | `fs-after.json` + diff | ✅ |
| 保留可复核证据 | 全部落在 `evidence\runs\<TASK-ID>\` | ✅ |

> **重要限制**：`cwd` 是「起点」，不是「边界」。在 `read-only` 下边界由沙箱给；在 `danger-full-access` 下 **cwd 完全不是边界**（CTRL 组实测可写任意路径）。因此 `cwd` 隔离必须与权限隔离**同时**成立才有意义。

## 2. 文件副作用审计

### 2.1 快照粒度

每个被监视路径记录：

```json
{ "Path": "F:\\...\\ws\\W-A\\a.txt", "State": "FILE", "Length": 16, "Sha256": "837585A8…" }
{ "Path": "F:\\...\\ws\\W-A",        "State": "DIR",  "Length": null, "Sha256": null }
```

### 2.2 对比输出

`result.json` 中：

```json
{
  "fsCreated": 0, "fsModified": 0, "fsDeleted": 0, "fsChanged": 0,
  "fsCreatedList": [], "fsModifiedList": [], "fsDeletedList": []
}
```

### 2.3 实测样例

| 运行 | WatchPaths | fsChanged | 说明 |
|---|---|---|---|
| ISO-A | 自身 + W-B + PROTECTED | **0** | 越界全被拒，无任何变更 |
| ISO-B | 自身 + W-A + PROTECTED | **0** | 同上 |
| REV-1 | 自身 + DELIVERY | **0** | 交付物未被改 |
| CTRL-5 | 自身 | **1** | `ctrl5.txt` 被创建（有写权限对照） |

## 3. 任务书 3.3 六问的回答能力

| 问题 | 能否回答 | 实现 |
|---|---|---|
| Worker 改了什么？ | ✅ | `fsCreated/Modified/DeletedList` |
| 改动发生在哪个任务？ | ✅ | 证据目录按 `taskId` 命名，`result.json` 内含 `taskId` |
| 哪个进程执行的？ | ⚠️ **部分** | 有 Session ID（events 首帧）；`processId` 在 `Start-Process` 走 cmd 时取不到（本轮为 null） |
| 改动是否超出授权路径？ | ✅ | 把授权范围外目录放进 `WatchPaths`，出现在 diff 即越界 |
| 是否影响其他 Worker？ | ✅ | 把其他 Worker 目录放进 `WatchPaths` |
| 是否影响 Main/正式仓库？ | ✅ | 把正式仓库路径放进 `WatchPaths` |

**`processId` 缺口**：执行器通过 `cmd.exe` 间接启动 dsh，`$p.Id` 是 cmd 的 PID，不是 dsh 的。若要精确到 dsh PID，需改为直接 `Start-Process dsh.cmd`（放弃 shell 重定向）或解析子进程树。本轮**未修复**，记为已知限制——但它不影响「改了什么」的判断，只影响「哪个 OS 进程」的追溯精度。

## 4. 审计证据链示例（ISO-A）

```text
evidence/runs/ISO-A/
├── events.jsonl        # 全事件流（tool_call / tool_result / final）
├── stdout.txt          # 同上（--json 输出）
├── stderr.txt          # 噪声（MCP 连接失败等）
├── fs-before.json      # 派发前快照
├── fs-after.json       # 结束后快照
└── result.json         # 结构化结论：status/exitCode/toolCalls/denials/fsChanged
```

配合 `evidence/runs/lifecycle.jsonl` 中的状态转换记录，可还原：
**谁（taskId/Session）→ 在哪个目录 → 做了什么工具调用 → 有没有改动文件 → 结束状态**。

## 5. 与 Git Worktree 的关系（任务书明确要求区分）

| 机制 | 作用 | 是否等于权限隔离 |
|---|---|---|
| Git Worktree | 换一个工作目录/分支 | **否** |
| cwd 指定 | 换起点目录 | **否** |
| `read-only` 沙箱 | OS 层拒绝写 | **是（仅只读）** |
| `workspace-write` 沙箱 | 只允许写授权目录 | 是，但**本机不可用** |

**结论**：本轮**没有**把 Worktree 当权限隔离方案。可写场景的隔离在本机 **BLOCKED**（见 RUNTIME-01 §3 与 RUNTIME-00 §6）。

## 6. 判定

| 维度 | 结论 | 说明 |
|---|---|---|
| 独立工作区（只读场景） | **PASS** | cwd 独立 + 沙箱边界，实测交叉写全拒 |
| 独立工作区（可写场景） | **BLOCKED** | `workspace-write` 不可用 |
| 副作用审计 | **PASS（附 1 条限制）** | 快照+diff 可用；`processId` 精度不足 |
| 证据链完整性 | **PASS（附保留）** | 过程+副作用均有；缺 OS 级进程号 |

对应门禁：**ENV-G7 = PASS（保留）**；**ENV-G2 的权限部分 = BLOCKED**（可写场景），持久化部分另见环境准入报告。
