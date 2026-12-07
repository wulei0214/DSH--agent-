# RUNTIME-56 开发任务定义（Main 自主发现）

## 一、选择依据（事实，非推测）

### 1.1 现状核查（开工时实际读取）

| 项 | 值 |
|---|---|
| 仓库 | `F:\DSH\test_demo\draft\gh-sync` |
| 远程 | `https://github.com/wulei0214/DSH--agent-` |
| 分支 | `main` |
| HEAD | `5e4d22247925c8b2dbe7cdf43b74beee03da6f82` |
| 工作区 | 仅 `tasks/` 未跟踪（R54 遗留规划文件），无其他改动 |
| 历史 | R53 判 FAIL 未追认；R54/R55 已合并入 main |

### 1.2 能力缺口（来自 R55 自身报告与源码，可复核）

R55 最终报告 §八「未完成事项与边界」第 1 条明确写道：

> **无 OS 级隔离**：全部同账户子进程执行；`read-only` 只拒写、不做读隔离。

且 `runtime-001/rounds/RUNTIME-55/impl/Invoke-R55Worker.ps1` 第 52、60-62 行把权限模式**硬编码为
`read-only`**，传入其他值直接 `throw`：

```
[ValidateSet('read-only')][string]$PermissionMode = 'read-only',
if ($PermissionMode -ne 'read-only') { throw 'R55 dispatch refuses any permission mode other than read-only' }
```

结论：**R55 的编排链路在代码层面无法派发任何有写权限的 Worker**，因而 R55 的
TASK-06-A「真实代码调查」只能产出"调查"而不能产出"代码变更"。这是 R56 任务书
TASK-03「真实代码修改与本地集成」的直接阻塞点。

### 1.3 本轮实测确认的两个技术事实（决定实现方案）

1. **headless Worker 在 `--permission-mode workspace-write` 下可以真实写文件**
   （证据：`F:\DSH\tmp\r56-smoke`，`smoke.txt` 内容为 `R56-SMOKE-OK`）。
2. **`workspace-write` 是以进程 cwd 为根的沙箱**：cwd 内可写，cwd 外被结构化拒绝
   （证据：`evidence/_external/ab-c2-cwd/` 与 `evidence/_external/sp-probe/` 中的 worker 证据——cwd 内写入成功；
   final 帧原文 `sandbox: file access denied under workspace-write mode (path outside workspace F:\\DSH\\tmp\\r56-wt)`）。

⇒ 因此「受控写入」的正确边界是 **独立 Git Worktree + 以 Worktree 为 cwd**，而不是
「靠提示词要求 Worker 不要越界」。这是本轮实现的立足点。

### 1.4 发现的真实缺陷（R55 编排器）

| 编号 | 缺陷 | 位置 | 后果 |
|---|---|---|---|
| R56-D-01 | 瞬时重试计数每轮循环被重置为 0，`attemptIndex` 上限不具约束力 | `Invoke-R55Main.ps1` L230 在 `foreach ($p in @($pending))` 内、`while` 外重新赋 0 | 理论上可无限重复派发，与「不允许无限等待」冲突 |
| R56-D-02 | `DISPATCH_FAILED` / `SKIPPED_*` 的结果对象没有 `mainVerdict` 字段，不计入任何 verdict 汇总 | 同文件 L317-326、L217-226、L274-279 与 L432-436 | 存在失败子任务时仍 `MAIN_INTEGRATION` 报 `MERGED`（exit 码兜底 3，但整合状态误导） |

R56-D-02 已在本轮实测中观测到：`repro-d01` 的 `main-events.jsonl` 同时出现
`TASK_DISPATCH_FAILED` 与 `MAIN_INTEGRATION MERGED`（accepted=0/rejected=0/insufficient=0）。

## 二、本轮选定的开发任务

**为 DSH 补上「受控可写 Worker 的开发闭环」能力，并修正上述两个编排缺陷。**

具体交付三块，两块可并行、文件互不重叠：

| 模块 | 文件（独占） | 职责 |
|---|---|---|
| A. 工作区所有权与越界守卫 | `impl/workspace/R56.Workspace.psm1`<br>`tests/Test-R56Workspace.ps1` | 单写者租约、路径归属判定、作用域清单哈希、越界变更检测 |
| B. 有界重试与终态台账 | `impl/retry/R56.Retry.psm1`<br>`tests/Test-R56Retry.ps1` | 持久化计数器（不随循环重置）、瞬时分类、deadline、终态枚举、SKIPPED 必须计入判定 |
| C. 集成（Main 独占） | `impl/Invoke-R56Worker.ps1`<br>`impl/Invoke-R56Main.ps1`<br>`tests/Test-R56Integration.ps1` | 把 A/B 装进真实派发链路；三态分离；端到端 |

## 三、完成标准

1. A、B 各自有确定性测试，**零模型调用**、可任意重跑。
2. A 的测试必须包含：作用域外变更被识别为越界（正例+反例）。
3. B 的测试必须包含：**计数器单调递增、上限不可绕过**（针对 R56-D-01 的反例断言），
   以及 **SKIPPED/失败子任务不得计入成功**（针对 R56-D-02 的反例断言）。
4. C 用真实 headless Worker 在 Worktree 内完成一次真实代码修改，并留下 Git diff。
5. 不修改 `F:\DSH` 根目录、`DSH-DATA`、凭据、系统安全配置。
6. 不推送远程、不合并 main。

## 四、风险

| 风险 | 缓解 |
|---|---|
| 免费模型 429 高频 | 有界重试 + 明确终态；不无限重试；失败如实记录 |
| 两 Worker 同时写同一文件 | 文件所有权在本表已静态划分；Main 独占 C |
| Worktree 与主工作区互相污染 | Worker cwd 固定为 Worktree；越界由 workspace-write 沙箱 + A 模块双重检测 |
| 把 read-only/Worktree 说成 OS 级隔离 | 报告里显式限定：Worktree 是开发协作边界，不是 OS 级安全隔离 |