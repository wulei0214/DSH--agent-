# RUNTIME-55 基线记录

**任务编号：** DSH-RUNTIME-55
**前置版本：** RUNTIME-54（远程 `feature/runtime-54` @ `8c1958c`）
**本轮分支：** `feature/runtime-55`
**记录时间（UTC）：** 2026-12-06T17:00Z 左右（本地 2026-12-07 01:00 前后）

## 1. 仓库与分支实测

| 项 | 实测值 |
|---|---|
| 仓库路径 | `F:\DSH\test_demo\draft\gh-sync` |
| 执行前分支 | `feature/runtime-54` |
| 执行前 HEAD | `8c1958c74142e114fcead8ac43187103d4688b44` |
| `origin/main` | `07e154615192f38dfd1a90c5c0ae47261e10f7b0` |
| `origin/feature/runtime-54` | `8c1958c74142e114fcead8ac43187103d4688b44` |
| 本轮工作分支 | `feature/runtime-55`（自 `8c1958c` 创建） |
| 工作区状态 | 干净，仅 `tasks/` 为历史遗留未跟踪目录（R54 的 plan/todo 草稿，本轮不清理、不提交） |
| 远程推送 | **未执行** |
| 合并 main | **未执行** |

基线命令输出摘要：

```text
$ git branch --show-current
feature/runtime-54
$ git rev-parse HEAD
8c1958c74142e114fcead8ac43187103d4688b44
$ git rev-parse origin/main
07e154615192f38dfd1a90c5c0ae47261e10f7b0
$ git ls-remote --heads origin
8c1958c74142e114fcead8ac43187103d4688b44  refs/heads/feature/runtime-54
07e154615192f38dfd1a90c5c0ae47261e10f7b0  refs/heads/main
```

### 1.1 main 与 R54 的提交关系

`origin/main` 停在 `07e1546`（R53 收尾）。`feature/runtime-54` 在其之上多出 3 个提交：

```text
8c1958c fix(runtime-54): 构建器排除复核临时副本，恢复清单可复现性
4a497c3 chore(runtime-54): 入库包外锚文件（冻结清单自锚定证据）
93bbf15 docs(runtime-54): 入库独立复核原始证据与版本差异说明
```

`git merge-base --is-ancestor 8c1958c origin/main` 返回非零 -> **R54 未合并到 main**，与任务书口径一致。

## 2. 本轮未做的系统操作（边界）

按任务书 §2.2，以下全部**未执行**：

1. 未创建/修改 Windows 账户或用户组。
2. 未修改 ACL / DACL / SACL。
3. 未创建 `F:\DSH\DSH-DATA`。
4. 未修改真实凭据、DPAPI 或系统安全配置。
5. 未安装服务、插件或系统级依赖。
6. 未启动跨账户可写 Worker。
7. 未执行 A0/A1。
8. 未推送 R55 远程分支。
9. 未合并 `main`。

## 3. 运行环境事实（本轮实测，不是沿用 R54 记载）

| 项 | 实测值 |
|---|---|
| DSH 安装路径 | `F:\DeepSeek Harness` |
| DSH 可执行文件 | `F:\DeepSeek Harness\DeepSeek Harness.exe`（246,341,104 B） |
| 版本 | `v24.21.0`（Electron/Node 运行时口径） |
| CLI 入口 | `resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js` |
| headless 可用 provider | `amazee` / `nvidia` / `runcrate`（与桌面 profile 不同，无 `tengxun`） |
| 本轮真实调用用模型 | `amazee/deepseek/deepseek-v4.1-flash:free` |

### 3.1 权限预设的关键发现（影响 TASK-01 设计）

实测 `dsh-permission-presets` 的默认预设表**只有两个条目**：

```text
"workspace-write"   -> sandbox: workspace-write, approval: ask
"danger-full-access" -> sandbox: danger-full-access, approval: never
```

`read-only` **不在默认预设表里**。但 `dsh-sandbox-policy` 的 `SANDBOX_MODES` 包含
`read-only`，且 `dsh-fs-sandbox` 对 `read-only` 有硬拒绝实现：

```text
if (mode === "read-only") throw new FsError(
  `cannot write "${target.displayPath}": file access denied under read-only mode`,
  "FS_SANDBOX_DENIED");
```

实测验证（真实 headless 进程 + 真实模型）：

```text
$ dsh --profile headless --json --permission-mode read-only --approval-policy never -
{"type":"session",...}
{"type":"tool_result","status":"error","result":"Error: [sandbox: file access denied under read-only mode]", "error":{"name":"FsError","code":"FS_SANDBOX_DENIED"}}
{"type":"final","text":"{\"attempts\":2,\"denied\":2}"}
```

**结论：** `--permission-mode read-only` 可被 CLI 接受并真实生效（拒绝来源是文件沙箱的结构化
`FS_SANDBOX_DENIED`，不是提示词禁令）。R55 因此**不需要**新增预设表条目，也不需要改 profile。

### 3.2 `read-only` 的真实边界（必须如实记录，不得夸大）

`read-only` 只**拒绝写**，**不做读隔离**。R55 的真实负向测试（`evidence/rc-permission/`）中，
Worker 在 read-only 下成功读取了授权范围外的 `other.txt`（内容 `OTHER TASK SECRET`）。

因此 R55 的隔离主张严格限定为：

- **写隔离**：read-only 下所有写操作被结构化拒绝，磁盘真值不变（已实测）。
- **读范围**：由 Main 在提示词与契约层限定（`jsonPathsSubsetOfInputs` 只接受授权快照内路径），
  这是**应用层约束**，不是操作系统级读隔离。

不得把上述任一描述为「OS 级隔离」。

### 3.3 PowerShell 5.1 编码事实

`.ps1/.psm1` 含中文时必须带 UTF-8 BOM；无 BOM 会被按 GBK 解析，中文注释破坏语法。
本轮实测到 `edit` 工具会剥离 BOM，因此每次编辑后必须用
`[System.IO.File]::WriteAllText($p,$t,(New-Object System.Text.UTF8Encoding($true)))` 补回。
该现象在本轮造成过 `isSandboxDenial` 变量「未设置」的伪错误（实为注释被错解）。

## 4. 写入纪律

- **Main 独占**：`RUNTIME-55_*.md`、`EVIDENCE-INDEX.md`、`SHA256SUMS`、冻结包构建。
- **Worker**：只读授权输入目录；交付通过 stdout final 帧返回，由 Main 落盘到 `collected/`。
- **Reviewer**：只读冻结包；不写任何交付物。
- 同一文件同一时间只有一个写者。

## 5. 阶段门禁结果（截至本文件撰写）

| 阶段 | 状态 | 依据 |
|---|---|---|
| 0 基线收尾 | 完成 | 本文件 + `RUNTIME-54_结项勘误与发布补充.md` |
| 1 唯一只读派发入口 | **通过** | `evidence/rc-permission/`：4 次结构化拒绝、磁盘真值不变 |
| 2 拆分与生命周期接入 | 通过（确定性） | `evidence/rc-orchestrator/`、`rc-lifecycle/` |
| 3 验收与事件归档 | 通过（确定性） | `evidence/rc-acceptance/`、`rc-evidence/` |
| 4 单 Worker 真实任务 | 进行中 | `evidence/scenario-a/` |
| 5 多 Worker 真实任务 | 待执行 | — |
| 6 独立 Reviewer | 待执行 | — |
| 7 冻结包与最终验收 | 待执行 | — |