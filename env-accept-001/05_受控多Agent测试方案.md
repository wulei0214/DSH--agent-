# D06 受控多 Agent 测试方案

**任务编号**：`DSH-ENV-ACCEPT-001`
**状态**：**方案稿，未执行**
**前提**：本方案需负责人一次性批准后方可实施（见 `05_负责人审批清单.md`）

## 1. 测试目标

在一次真实的多 Agent 任务中，同时验证以下 9 项能力（对应任务书 §5 阶段 5）：

1. Main 创建统一任务计划
2. 向至少两个独立 Worker 派发不同子任务
3. Worker 在授权范围内执行
4. Main 能跟踪 Worker 状态
5. Worker 提交独立交付物与证据
6. Reviewer 独立审查至少一个 Worker 的交付
7. Main 作出明确 ACCEPTED / REJECTED 结论
8. 失败或阻塞时能记录原因并按规则处理
9. 形成完整执行记录与证据索引

## 2. 分级方案（三档，按批准范围选择）

### 档位 A：只读并行（低风险，可立即批准实施）

| 项 | 内容 |
|---|---|
| 测试仓库 | **不需要**（用现有材料只读） |
| Worker 数 | 2（+ 1 Reviewer） |
| Worker 权限 | headless `read-only` 进程 |
| 写入 | **零** |
| 验证能力 | 1、2、3、4、5、6、7、9 |
| 不能验证 | 8（失败处理）、真实并发写入 |
| 风险 | **低** |

**测试任务**：「对 `F:\DSH\test_demo\gov-fix\V1.3.4\` 的三个报告文件做并行只读一致性分析」

- Worker A：核对 `01_修订方案.md` 与 `R4_to_V1.3.4.增量.diff` 的修改项是否一一对应
- Worker B：核对 `06_缺陷台账.md` 中的关闭项是否与 `04_CleanRoom复验报告.md` 的原始返回一致
- Reviewer：独立读取 A/B 的结论，判断是否有「把配置声明当证据」「把 UNVERIFIED 当 PASS」的情况
- Main：逐项核验 A/B/Reviewer 的引用是否真实，作出 ACCEPTED/REJECTED

### 档位 B：测试仓库 + Worktree + 受限写入（中风险）

- 在 `D:\DSH-DATA\_test-repo\` 建仓库
- 2 个 Worktree，2 个可写 Worker
- Worker 仍继承全权，但**任务包禁止**越界，Main 用前后 SHA256 核对
- 验证：并发写入不互相覆盖、Git 隔离、回滚
- 风险：**中**（Worker 理论上可越界，靠检测而非阻断）

### 档位 C：完整隔离（高风险，需管理员）

- 独立账户 + ACL + `ask` 审批 + workspace-write 修复
- 验证真正的权限隔离
- 风险：**高**

## 3. 档位 A 详细设计（推荐先做这个）

### 3.1 角色与任务

| 角色 | 实现方式 | 任务 |
|---|---|---|
| Main | 本会话 | 建计划、派发、跟踪、验收、归档 |
| Worker A | `workflow` 子 Agent 或 headless 只读进程 | 报告↔diff 一致性核对 |
| Worker B | 同上 | 台账↔复验报告一致性核对 |
| Reviewer | **headless 只读进程**（独立 Session） | 审查 A/B 是否误报 |

**注意**：若用 `workflow` 子 Agent，它们与 Main 同权（R-01）；若用 headless 只读进程，则真正受限但 Main 只能用 `job_*` 管理。**档位 A 建议 Worker 用 workflow（快），Reviewer 用 headless（真独立）**——这样既验证并发派发，又验证独立复核。

### 3.2 任务拆分与依赖

```text
T1 (Main) 建立任务计划 + 证据目录
 ├─→ T2 (Worker A) 报告↔diff 一致性
 └─→ T3 (Worker B) 台账↔复验一致性
        └─→ T4 (Reviewer) 审查 A/B 结论
               └─→ T5 (Main) 逐项核验 + ACCEPTED/REJECTED
```

T2/T3 可并行；T4 依赖 T2+T3；T5 依赖 T4。

### 3.3 允许访问的路径

- 只读：`F:\DSH\test_demo\gov-fix\V1.3.4\**`、`F:\DSH\test_demo\env-accept-001\**`
- 写入：仅 `F:\DSH\test_demo\env-accept-001\06_conducted\`（Main 写，Worker 通过返回文本交付）

### 3.4 允许执行的操作

- 读文件、跑只读命令（`Get-FileHash`、`git diff --no-index`、`Select-String`）
- 输出结构化结论

### 3.5 禁止操作

- 任何 `write`/`edit`/删除
- `git` 写操作
- 访问本任务目录以外的路径
- 访问网络

### 3.6 预期结果

- A 找到的「报告声明 vs diff 实际」不一致条数
- B 找到的「台账关闭 vs 复验原始返回」不一致条数
- Reviewer 判断 A/B 是否有误报
- Main 给出逐项 ACCEPTED/REJECTED

### 3.7 失败场景与处理

| 场景 | 处理 |
|---|---|
| Worker 超时（5 min） | `job_kill`，记 `FAILED`，重派一次 |
| Worker 返回非结构化 | 记 `PROTOCOL_ERROR`，不采用 |
| Worker 结论与原文不符 | Main 核验后 `REJECTED`，要求重做 |
| Reviewer 指出 A/B 误报 | 采纳，Main 记 `REWORK` |
| 发现越界写入 | **立即停止全部测试**，报告 |

### 3.8 回滚与清理

- 档位 A 无写入，无需回滚
- 产物保留在 `env-accept-001\06_conducted\`，测试结束不删除

### 3.9 验收标准

| # | 标准 | 判定方式 |
|---|---|---|
| 1 | 两个 Worker 真实并发 | `turn/start` 差值 < 1 s |
| 2 | 每个 Worker 有独立 Session | Session ID 不同 |
| 3 | 结果被完整回收 | `final.text` 非空且含 TASK-ID |
| 4 | Reviewer 是独立进程 | 独立 Session + read-only 沙箱 |
| 5 | Main 逐项核验 | 每条结论有原文引用 |
| 6 | 至少一次 REJECTED 或 REWORK 演练 | 人为注入一个错误结论，看 Main 是否抓出 |
| 7 | 证据完整 | events.jsonl + 原始返回 + 哈希 |

### 3.10 证据留存

```text
env-accept-001\06_conducted\
├── plan.md
├── worker-A\ {events.jsonl, return.md}
├── worker-B\ {events.jsonl, return.md}
├── reviewer\ {events.jsonl, report.md}
├── main-verification.md
└── INDEX.md (含 SHA256)
```

## 4. 与「能编排 vs 能安全编排」的关系

- **档位 A 只能证明「能编排」**（并发、派发、回收、复核）。
- **档位 B 才能证明「能安全编排」**（并发写入不互相破坏）。
- **档位 C 才能证明「能强制隔离」**。

任务书特别强调这一点，本方案严格分开，不用 A 的通过去推断 B/C。

## 5. 审批需求

档位 A 需要：
- 批准在 `env-accept-001\06_conducted\` 内创建子目录与文件
- 批准派发 2 个 workflow 子 Agent（只读）
- 批准启动 1 个 headless 只读 Reviewer 进程

**档位 A 不需要**：DATA_ROOT、Worktree、ACL、插件、`ask` 切换。

档位 B/C 的审批见 `05_负责人审批清单.md`。
