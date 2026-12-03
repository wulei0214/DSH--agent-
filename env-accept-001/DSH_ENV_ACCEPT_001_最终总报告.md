# DSH_ENV_ACCEPT_001 最终总报告

**任务编号**：`DSH-ENV-ACCEPT-001`
**任务名称**：DSH 环境准入与实际编排能力验证
**执行主体**：DSH Main Orchestrator（根会话 `session-4ab60915-1cbe-4aad-bae9-927dd2ec95d9`）
**执行时间**：2026-12-03 20:26 – 21:15（Asia/Shanghai）
**报告性质**：**一次性统筹交付**（阶段 0–5 全部完成；阶段 6 未授权、未执行）
**环境**：DSH `0.2.2-rc.5` / profile `desktop` / preset `standard` / Windows

---

## 0. 结论摘要

| 维度 | 结论 | 一句话依据 |
|---|---|---|
| **ENV-G1 权限隔离** | **FAIL** | 子 Agent 继承 `danger-full-access`+`never`；同用户 ACL 无路径隔离 |
| **ENV-G2 DATA_ROOT** | **BLOCKED** | 未批准、未创建；方案已备 |
| **ENV-G3 Worktree/测试仓库** | **BLOCKED** | Git 有能力、DSH 无工具、无测试仓库、cwd 不可指定 |
| **ENV-G4 Agent 派发与编排** | **PASS** | 实测派发 2 个子 Agent，并发重叠 29.5 s，结果完整回收 |
| **ENV-G5 状态/失败/回收** | **BLOCKED** | 回收 PASS，但 13 态仅 3 态可强制，无超时/卡死/部分完成处理 |
| **ENV-G6 独立 Reviewer** | **FAIL** | 无独立通道；子 Agent 与 Main 同权同 cwd |
| **ENV-G7 证据链** | **PASS（有保留）** | 过程证据完整；无文件副作用自动快照 |
| **ENV-G8 受控试运行** | **NOT_AUTHORIZED** | 未获批准，档位 A 方案就绪 |

**整体：`NOT READY`——不具备真实业务写入型多 Agent 的受控试运行条件。**

**五个问题的直接回答**：

1. **权限是否可控？** **否。** 能证明「read-only 会话拒绝 write」，不能证明「Worker 与 Main 权限不同」——实测两者完全相同。
2. **工作区是否可隔离？** **目录可以，权限不行。** 无 DATA_ROOT；同 ACL 下目录隔离只是路径约定。
3. **编排能力是否真实存在？** **是，但不完整。** 派发/并发/回收真实可用；状态机、失败处理、独立 Reviewer 不成立。
4. **证据链是否完整？** **过程完整，副作用缺失。** 能完整复现 Agent 做了什么，不能自动知道它改了什么文件。
5. **是否具备受控试运行条件？** **否。** 只读试运行可立即做（档位 A）；写入型需先解决 G1。

---

## 1. 本轮做了什么（可复核）

### 1.1 实际执行的探针

| # | 探针 | 结果 | 风险 |
|---|---|---|---|
| 1 | 只读沙箱拒绝 `write` | **拒绝成功，文件未产生** | 低 |
| 2 | `workflow` 并发派发 2 个子 Agent | **成功，真实并发** | 低（只读任务） |
| 3 | 解析子 Agent 会话权限事件 | **发现继承全权** | 无 |
| 4 | 临时 Git 仓库建/删 Worktree | **成功，已清理** | 低（临时目录） |
| 5 | Team 任务板全流程 | **成功（含 CAS/依赖拒绝）** | 低 |
| 6 | `job_kill` 取消运行中 workflow | **成功** | 低 |
| 7 | headless 工具集枚举 | **发现含 `subagent`** | 无 |
| 8 | 失败注入 | **失败（模型拒绝返回空）** | 无 |
| 9 | ACL / 磁盘 / 配置只读采集 | **完成** | 无 |

### 1.2 明确**没有**做的事

- ❌ 未创建 DATA_ROOT
- ❌ 未创建测试仓库或正式 Worktree
- ❌ 未修改任何 ACL / 账户 / 组
- ❌ 未切换 approval / sandbox 模式
- ❌ 未安装或启用任何插件/bundle
- ❌ 未在正式仓库（含 `draft\gh-sync`）做任何写入
- ❌ 未提交 D1、未推送仓库
- ❌ 未做写入型并发测试

### 1.3 本轮唯一的「写」动作

在 `F:\DSH\test_demo\env-accept-001\`（新建的工作区目录）内写本报告与证据；在 `draft\` 内建了临时探针脚本与临时 Git 仓库（已删除）。均已登记在 `00_任务启动与环境基线.md` §1.3。

---

## 2. 核心发现（按重要性）

### 发现 1：子 Agent 与 Main 权限完全相同（最关键）

```
子 Agent 会话首帧：{"delegationDepth":1,"origin":"subagent","parentSession":"session-4ab60915-…"}
子 Agent 权限事件：sandbox/mode = danger-full-access (source: delegation)
                  approval/policy = never (source: delegation)
子 Agent 工具数：46（与 Main 相同，含 write/edit/pwsh）
子 Agent cwd：F:\DSH\test_demo（与 Main 相同）
```

**含义**：`workflow` 派发的 Worker **不是一个受限执行者**，而是 Main 的等价副本。所谓「派一个只读 Worker」在当前架构里只能是**提示词约束**。

**对任务书的回应**：任务书要求区分「提示词约束」与「技术隔离」——这里明确是前者。

### 发现 2：并发是真的，隔离是假的

- `turn/start` 相差 **14 ms**，生命周期重叠 **29.5 秒** → **并发真实存在**
- 但两个 Worker 同 cwd、同 ACL、同权限 → **隔离不存在**

这正是任务书预警的「多 Worker 可并发，但不能隔离文件写入」（伪能力 #5）——**本轮确认命中**。

### 发现 3：没有独立 Reviewer 通道

- desktop 下 `subagent` 未注册（headless 有，属 profile 差异）
- 即使能派发子 Agent，它也继承 Main 全权，**不是独立审查者**
- 可用替代：`dsh --profile headless --permission-mode read-only` 独立进程（本轮已验证该档位能拒绝写入）

**结论**：规范 §11.3 的「独立 Reviewer」在当前编排体系内**不可实现**，只能用跨机制降级方案。

### 发现 4：read-only 档位是真实有效的

这是本轮**唯一一条硬隔离证据**：

```
write → Error: [sandbox: file access denied under read-only mode]
目标文件未产生（glob 复查：No files found）
```

**但**：它是**会话级**属性，只能启动时指定，不能对已有会话内的子 Agent 单独生效。

### 发现 5：Team 任务板是目前唯一有工具级强制的编排机制

| 机制 | 是否强制 | 证据 |
|---|---|---|
| 依赖门控 | ✅ | `not ready to claim` |
| 乐观锁 CAS | ✅ | `stale team task revision 1; current revision is 3` |
| 状态约束 | ✅ | `only an in-progress task can complete` |
| 与子 Agent 绑定 | ❌ | 认领任务不启动 Worker |

**局限**：只有 3 态（pending/in_progress/completed），没有 BLOCKED/FAILED/REWORK/ACCEPTED。

### 发现 6：能力随 profile 漂移，不能笼统说「DSH 支持 X」

| 能力 | desktop | headless |
|---|---|---|
| `subagent` / `subagent_fork` | ❌ | ✅ |
| MCP blender 工具 | 2 | 12 |
| 工具总数 | 46 | 44 |

**这意味着**：任何能力结论必须绑定「版本 / profile / preset」三元组，否则会误判（历史报告就曾误判 `subagent` 完全不可用）。

### 发现 7：失败注入在此环境下不可行

要求子 Agent「直接返回空」→ 它拒绝执行并解释原因，返回非空文本。
**后果**：`PROTOCOL_ERROR`、空返回、超时等失败路径**无法被真实触发验证**，只能依据文档推断。

---

## 3. 门禁逐项结论与依据

| 维度 | 结论 | 关键依据 | 证据位置 |
|---|---|---|---|
| ENV-G1 | **FAIL** | 子 Agent 继承全权；`Authenticated Users` 有 Modify | `01_权限与隔离能力调查.md` §2.3、§3 |
| ENV-G2 | **BLOCKED** | 无批准路径、无目录 | `02_*` |
| ENV-G3 | **BLOCKED** | 有 Git 无工具、无测试仓库、cwd 不可指定 | `03_*` |
| ENV-G4 | **PASS** | 2 子 Agent 并发，重叠 29.5 s | `04_DSH编排能力调查.md` §2 |
| ENV-G5 | **BLOCKED** | 3/13 态可强制；无超时/卡死/部分完成 | `04_编排状态与失败处理分析.md` |
| ENV-G6 | **FAIL** | 无独立 Reviewer 通道 | `04_实际编排能力缺口.md` 缺口 2 |
| ENV-G7 | **PASS（保留）** | 过程证据完整，副作用无快照 | `04_` §4 |
| ENV-G8 | **NOT_AUTHORIZED** | 未批准 | `05_负责人审批清单.md` |

---

## 4. 与 V1.3.4 的关系（必须写清）

- V1.3.4 仍为 `SPEC_ACCEPTED = NOT PASSED`，18 条开放 `TEXT_DEFECT`，D1 未提交。
- **本轮不以 V1.3.4 冻结为前置条件**（任务书明确要求），环境调查独立完成。
- **本轮结论也不能用于放行 V1.3.4**：文本验收与环境准入是两条线。
- **更不能**：因为 ENV-G4 PASS 就说「可以开始真实业务写入型多 Agent 任务」——G1 FAIL、G6 FAIL 已直接否定。

---

## 5. 需要负责人裁定（一次性）

详见 `05_负责人审批清单.md`。核心建议：

### 选项 1（推荐）：批准 `AP-15 + AP-01 + AP-02 + AP-03`

- **AP-15**：档位 A 只读试运行（2 Worker + 1 独立 Reviewer）
- **AP-01/02/03**：`D:\DSH-DATA\` 作为 DATA_ROOT + 建六目录 + 一次写入测试

**收益**：
- 可把 G2 从 BLOCKED 推到 PASS（证明台账能真实落盘）
- 可用档位 A 验证 G6 的降级方案（headless Reviewer 是否真的独立）
- 可补强 G5/G7（真实多 Agent 的验收与证据链）

**风险**：低——无 ACL 变更、无插件、无正式仓库触碰。

### 不做的话

- G2 永远 BLOCKED（证据只能放工作区临时目录）
- G6 永远 FAIL（无法证明能独立复核）
- G8 永远 NOT_AUTHORIZED
- 整个环境准入停在 `NOT READY`

---

## 6. 达到受控试运行的路线图

```text
当前：NOT READY
  │
  ├─ 批准 AP-15 ─────────────→ 可做只读试运行（验证 G6 降级方案）
  │
  ├─ 批准 AP-01/02/03 ───────→ G2 PASS（持久化可用）
  │
  ├─ 批准 AP-05/06 ──────────→ G3 可判定（测试仓库 + Worktree）
  │
  ├─ 批准 AP-08（恢复 ask）──→ 解锁后续验证
  │
  ├─ 批准 AP-10/11 ──────────→ G1 有转 PASS 的可能（唯一路径）
  │
  └─ 完成档位 B 试运行 ──────→ G8 可判定
```

**最小可推进组合**：AP-15 + AP-01/02/03（低风险，立即可做）。
**写入型受控试运行**：必须完成 AP-05/06 + AP-08 + AP-10/11。

---

## 7. 本轮的方法学说明

### 7.1 如何避免「把配置当能力」

| 配置声明 | 本轮实际验证 |
|---|---|
| `approval=ask` 存在 | 实测当前是 `never` |
| `sandbox` 组件已挂载 | **实测 read-only 能拒绝 write** |
| `subagent` 在 headless 存在 | **实测桌面没有、headless 有** |
| `workflow` 工具已注册 | **实测能派发真实子 Agent** |
| Team 工具已注册 | **实测状态机/依赖/CAS 都生效** |
| `create_worktree` 「应该支持」 | **实测未注册** |

### 7.2 如何避免「把串行当并行」

- 记录两个子 Agent 的 `createdAt`（差 2 ms）、`turn/start`（差 14 ms）、`turn/end`
- 计算生命周期重叠区间 = 29.5 s
- 不是「先后调用两个 Agent」，是 `parallel()` 同批启动

### 7.3 如何避免「把 Worker COMPLETE 当验收」

- 本轮 2 个 Worker 返回后，Main **逐项核对了**：CWD、SESSION、USER、文件可读性、目录条目
- 并**独立解压其会话日志**，核对工具调用序列（P1: pwsh×2+read；P2: pwsh×3）
- 它们自报「无法确认是否继承写权限」——Main 用会话事件**给出了答案**（继承全权），这是 Main 验收 > Worker 自述的直接例证

---

## 8. 交付物索引

| 编号 | 文件 | 对应任务书 |
|---|---|---|
| — | `00_任务启动与环境基线.md` | 阶段 0 |
| D01 | `00_当前环境快照.md` | 阶段 0 / D01 |
| — | `00_任务与证据索引.md` | §7 证据归档 |
| D02 | `01_权限与隔离能力调查.md` | 阶段 1 |
| — | `01_权限能力证据清单.md` | 阶段 1 |
| — | `01_未验证能力与风险.md` | 阶段 1 |
| D03 | `02_DATA_ROOT与工作区隔离调查.md` | 阶段 2 |
| — | `02_推荐目录与权限设计.md` | 阶段 2 |
| — | `02_实施前置条件.md` | 阶段 2 |
| D04 | `03_Git与Worktree能力调查.md` | 阶段 3 |
| — | `03_测试仓库隔离方案.md` | 阶段 3 |
| — | `03_仓库操作风险清单.md` | 阶段 3 |
| D05 | `04_DSH编排能力调查.md` | 阶段 4 |
| — | `04_工具与Agent能力矩阵.md` | 阶段 4 |
| — | `04_编排状态与失败处理分析.md` | 阶段 4 |
| — | `04_实际编排能力缺口.md` | 阶段 4 |
| D06 | `05_受控多Agent测试方案.md` | 阶段 5 |
| D07 | `05_负责人审批清单.md` | 阶段 5 |
| D08 | `08_风险与缺口总表.md` | D08 |
| D09 | `07_最终环境准入评估.md` | 阶段 7 / D09 |
| D10 | 本文件 | D10 |
| 证据 | `evidence/`（12 个文件，含 SHA256） | §7 |

---

## 9. 结项声明

- **本任务按 `NOT READY` 结项**，未强行追求全部 PASS。
- 阶段 0–5 全部完成；阶段 6 记 `NOT_AUTHORIZED`；阶段 7 评估已完成。
- 所有结论均有证据或明确标注 `UNVERIFIED`；未把推测写成事实。
- 未执行任何需要批准的環境变更或写入。
- **未提交 D1，未宣布任何规范冻结，未放行真实业务写入型多 Agent 任务。**

**下一步**：等待负责人对 `05_负责人审批清单.md` §4 的选项作出裁定。

---

**报告状态**：`SUBMITTED`（待负责人复核）
**Main 未签署**：`ENV_READONLY_GO`、`ENV_WRITE_GO`、`SPEC_ACCEPTED`、`D1 APPROVED`
**当前环境结论**：`NOT READY`
