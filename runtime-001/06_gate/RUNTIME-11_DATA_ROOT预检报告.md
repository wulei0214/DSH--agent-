# RUNTIME-11 DATA_ROOT 预检报告（`F:\DSH\DSH-DATA`）

**任务编号**：`DSH-RUNTIME-001` 第二阶段
**预检时间**：2026-12-03 23:28
**预检方式**：**只读**。未创建任何目录、未修改任何 ACL、未写入任何测试文件。
**目标路径**：`F:\DSH\DSH-DATA`（负责人 V1.1 指令固定）

---

## 0. 结论

| 项 | 结果 |
|---|---|
| F 盘可用 | ✅ 953.9 GB 总量，**470.9 GB 可用**（已用 482.9 GB） |
| `F:\DSH` 存在 | ✅ |
| 目标路径当前状态 | **不存在**（`F:\DSH\DSH-DATA` = False） |
| 与现有内容冲突 | **无** |
| D 盘是否被使用 | **否**（`D:\DSH-DATA` = False、`D:\DSH` = False） |
| 是否可承载 Worker 工作区 | 磁盘层面可以；**权限层面取决于路线裁定**（见 RUNTIME-03A） |
| 是否需要管理员才能创建 | **不需要**（属主是当前用户，可在 `F:\DSH` 下建子目录） |
| 建议 | **可进入创建审批**，但需先定权限路线 |

## 1. 磁盘与路径

| 检查项 | 值 |
|---|---|
| 卷 | `F:`，NTFS，Fixed |
| 总容量 | 953.9 GB |
| 已用 | 482.9 GB |
| 可用 | **470.9 GB** |
| `F:\DSH` 存在 | 是，属主 `DESKTOP-V42JQB9\wu'lei` |
| `F:\DSH` 现有子项 | `agent-pipeline`、`cache`、`liveblog-sphere`、`onedrive-removal`、`test_demo`、`tmp` |
| `F:\DSH\DSH-DATA` | **不存在** |
| `F:\DSH-DATA`（同级备选） | 不存在（不采用） |
| `D:\DSH-DATA` / `D:\DSH` | **均不存在**（符合「D 盘不得存放 DSH 数据」） |

## 2. 现有 ACL 与继承

`F:\DSH` 当前 ACL（全部继承自 `F:\`）：

| 主体 | 权限 | 继承 |
|---|---|---|
| BUILTIN\Administrators | FullControl | 是 |
| NT AUTHORITY\SYSTEM | FullControl | 是 |
| **NT AUTHORITY\Authenticated Users** | **Modify, Synchronize** | 是 |
| BUILTIN\Users | ReadAndExecute, Synchronize | 是 |

**含义**：若直接在 `F:\DSH` 下建 `DSH-DATA` 而不设 `PROTECTED_DACL`，新目录会**继承 `Authenticated Users: Modify`**——即本机任何登录用户都能写。这对「Worker 隔离」是致命的：隔离要靠 DACL 收敛，而默认继承是放开的。

## 3. 规划的六个一级目录

| # | 名称 | 用途 | 建议权限边界 |
|---|---|---|---|
| 1 | `governance` | 治理记录、任务台账、决策存档（W1） | Main 读写；Worker/Reviewer 只读 |
| 2 | `evidence` | 审查报告（W2）、复跑与拒绝证据（W3） | Main 读写；Reviewer 可写 `reviews`；Worker 无 |
| 3 | `worktrees` | 每任务独立工作区（`<TASK-ID>` 子目录） | 每 Worker 只写自己的子目录 |
| 4 | `logs` | 会话日志、进程树、事件流归档 | Main 读写；其余只读 |
| 5 | `tmp` | 临时文件、scratch、可清理 | 各角色可写；**定期清理** |
| 6 | `cache` | 依赖缓存、构建缓存 | 各角色可写；**可重建** |

**完整路径**：

```text
F:\DSH\DSH-DATA\
├── governance\
├── evidence\
├── worktrees\
├── logs\
├── tmp\
└── cache\
```

## 4. 与现有工作区的关系

| 项 | 说明 |
|---|---|
| 当前工作区 | `F:\DSH\test_demo`（非 Git 仓库） |
| 冲突 | `test_demo` 与 `DSH-DATA` 是**同级**目录，不冲突 |
| 建议 | `test_demo` 继续作为「临时/调查」区；`DSH-DATA` 作为「正式数据」区；二者不互相引用 |
| 迁移 | 不迁移任何现有内容（本轮不涉及） |

## 5. 创建前置条件（需负责人批准）

| # | 条件 | 需要什么 |
|---|---|---|
| 1 | 批准创建 `F:\DSH\DSH-DATA` 与六个子目录 | 负责人一句话批准 |
| 2 | 决定权限路线（A/B/C） | 见 RUNTIME-03A；推荐路线 C |
| 3 | 若走路线 C：建 `dsh-worker` 标准账户 | 管理员一次性操作 |
| 4 | 若走路线 C：按 SID 配 DACL 并设 `PROTECTED_DACL` | 管理员一次性操作 |
| 5 | 写入测试（创建→读回→SHA256） | 负责人批准后执行 |
| 6 | ACL 备份与回滚脚本 | 与创建同步准备 |

## 6. 明确未做的事

- ❌ 未创建 `F:\DSH\DSH-DATA` 或任何子目录
- ❌ 未修改 `F:\DSH` 的 ACL
- ❌ 未写任何测试文件
- ❌ 未使用 D 盘
- ❌ 未建 `dsh-worker` 账户

## 7. 结论

**预检通过**：路径可用、空间充足、无冲突、D 盘未使用。

**但不能直接创建**：权限路线未定。若现在创建，目录会继承 `Authenticated Users: Modify`，反而制造一个「人人可写」的正式数据区——比不建更糟。

**建议**：先裁定 RUNTIME-03A 的权限路线，再批准创建。
