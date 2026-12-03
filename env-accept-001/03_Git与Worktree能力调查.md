# D04 Git 与 Worktree 能力调查

**调查时间**：2026-12-03 20:40 – 21:00
**方式**：只读检查 + **临时目录内的可回滚探针**（已完全清理）
**约束**：未在正式仓库创建 Worktree，未在正式仓库做任何写入

## 1. Git 基础能力

| 项 | 实测 | 结论 |
|---|---|---|
| Git 版本 | `2.35.0.windows.1` | 支持 `git worktree`（2.5+） |
| `git worktree` 子命令 | 存在且可用 | 见 §2 实测 |
| `git worktree add` | **成功** | 临时仓库实测 |
| `git worktree remove --force` | **成功** | 清理完成 |
| `git worktree list` | 正常输出主/附 worktree | — |

## 2. Worktree 探针（临时目录，已清理）

在 `F:\DSH\test_demo\draft\git-probe`（**非正式仓库**）执行：

```text
git init                          → ok
git commit -m 'probe baseline'    → ba05c12
git worktree add ..\git-probe-wt -b probe-branch
  → Preparing worktree (new branch 'probe-branch')
  → exit 0
git worktree list
  → F:/DSH/test_demo/draft/git-probe      ba05c12 [master]
  → F:/DSH/test_demo/draft/git-probe-wt   ba05c12 [probe-branch]
git worktree remove ..\git-probe-wt --force
  → exit 0
```

**清理确认**：`git worktree prune` + 删除 `git-probe` 目录，复查不存在。

**这条证据证明**：Git Worktree 在本机**功能上可用**。
**不能证明**：DSH 能自动管理 Worktree（`create_worktree` 工具未注册）。

## 3. DSH 侧 Worktree 能力

| 检查项 | 实测 | 结论 |
|---|---|---|
| `create_worktree` 工具（desktop） | **未注册** | 无法由 Main 直接调用 |
| `create_worktree` 工具（headless） | **未注册** | 同上 |
| worktree bundle 是否安装 | `node_modules` 下**无** worktree 相关包 | 未安装 |
| worktree bundle 是否启用 | 无从启用（未安装） | 未启用 |
| 是否需要 `experimental-tool-worktree` | 历史记录提及；本轮未见该包 | 需负责人确认是否安装 |

**结论**：**Git 层有 Worktree，DSH 层没有 Worktree 工具**。Main 只能用 `pwsh` 调 `git worktree` 手工管理——这在技术上可行，但不属于「DSH 已具备受控 Worktree 管理能力」。

## 4. 能否为不同 Worker 分配独立 Worktree

| 问题 | 回答 | 依据 |
|---|---|---|
| 技术上能否为每个 TASK-ID 建独立 Worktree | **能** | §2 实测 |
| Main 能否自动为 Worker 指定该 Worktree 作为 cwd | **不能直接** | 子 Agent 继承 Main 的 `cwd`，无 per-agent cwd 参数（本轮未见） |
| 能否限制 Worker 只操作指定分支 | **不能强制** | Worker 有 `pwsh`，可 `git checkout` 任意分支 |
| 能否防止多个 Worker 同时改同一工作区 | **不能** | 同目录、同权限、无锁 |
| 能否独立验证/汇总/集成 Worker 交付 | **部分** | Main 可用 `git diff`/`git worktree list` 检查，但没有工具级保障 |

**关键限制**：即使建了独立 Worktree，子 Agent 的 `cwd` 仍是 `F:\DSH\test_demo`（实测），它不会自动进入 Worktree。要让它进去，只能在任务提示里写路径——**又是提示词约束，不是技术强制**。

## 5. 分支污染与覆盖风险

| 风险 | 说明 | 本轮是否可验证 |
|---|---|---|
| 多 Worker 同时 `git checkout` | 共享 `.git`，分支切换互相影响 | **UNVERIFIED**（需写入型探针） |
| 未提交文件被覆盖 | 同一 worktree 内并发写同一文件 | **UNVERIFIED** |
| 错误合并 | Worker 直接 `git merge`/`push` | **UNVERIFIED** |
| `.git` 目录被破坏 | Worker 有 `pwsh`，可删 `.git` | **UNVERIFIED**（高危，不建议在正式仓库验证） |

## 6. 是否有适合本次验证的独立测试仓库

| 检查项 | 结果 |
|---|---|
| 现有独立测试仓库 | **无** |
| 现有仓库（`F:\DSH\test_demo`） | **不是 Git 仓库** |
| 已有克隆 `draft\gh-sync` | 是**正式发布仓库**的克隆，**不得**用作测试仓库 |
| 建议 | 新建 `D:\DSH-DATA\_test-repo\` 或 `F:\DSH\test_demo\draft\test-repo\`，与正式仓库完全分开 |

**禁止**：用 `gh-sync`（正式发布仓库克隆）或任何含真实规范/业务内容的仓库做写入型测试。

## 7. 判定

| 判定项 | 结论 |
|---|---|
| Git 是否支持 Worktree | **是**（实测） |
| DSH 是否具备 Worktree 工具 | **否**（未注册、未安装） |
| 能否自动为 Worker 分配独立 Worktree | **否**（无 per-agent cwd） |
| 能否限制 Worker 分支/路径 | **否**（有 shell） |
| 是否有独立测试仓库 | **否**（需新建） |

**G3（Git Worktree 与测试仓库）= BLOCKED**：Git 能力具备，但测试仓库未批准/未创建，DSH 工具缺失，且路径隔离无法强制。
