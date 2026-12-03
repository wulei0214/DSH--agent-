# DSH-RUNTIME-001 最终总报告

**任务编号**：`DSH-RUNTIME-001`
**任务名称**：DSH 多 Agent 运行时安全隔离与编排控制能力整改
**执行主体**：DSH Main Orchestrator（单写者，安全关键实现未派发 Worker）
**执行时间**：2026-12-03 21:38 – 22:45（Asia/Shanghai）
**前置依据**：`env-accept-001` 结论 `NOT READY`

---

## 0. 结论摘要

| 维度 | env-accept-001 | **本轮** | 变化 |
|---|---|---|---|
| ENV-G1 权限隔离 | FAIL | **PARTIAL** | ↑（只读通道 OS 级隔离已证；可写通道 BLOCKED） |
| ENV-G2 DATA_ROOT/工作区 | BLOCKED | **BLOCKED** | = |
| ENV-G3 Worktree/测试仓库 | BLOCKED | **BLOCKED** | = |
| ENV-G4 派发与编排 | PASS | **PASS** | = |
| ENV-G5 状态/失败/回收 | BLOCKED | **PARTIAL** | ↑（执行器驱动台账） |
| ENV-G6 独立 Reviewer | FAIL | **PASS**（2 保留） | **↑↑** |
| ENV-G7 证据链 | PASS（保留） | **PASS**（保留） | =（新增副作用快照） |
| ENV-G8 受控试运行 | NOT_AUTHORIZED | **NOT_AUTHORIZED** | = |

**整体：仍不具备「可写多 Agent 受控试运行」条件，但已获得「可安全使用的只读多 Agent 编排」。**

一句话：**从「能派发多个 Agent」推进到了「能安全地派发只读 Agent 并独立审查」，可写场景仍卡在 Windows 权限模型上。**

---

## 1. 本轮最重要的技术结论

> `read-only` 沙箱**不需要** ACL grant 就能生效，因此它在本机可用；`workspace-write` 需要 `grantWrite`（含完整性标签），本机缺 `SeSecurityPrivilege`，报 Win32 5，完全不可用。

这条差异决定了整个方案：

| 你要做的事 | 能不能做 | 用什么 |
|---|---|---|
| 派只读 Worker / Reviewer | ✅ **能** | headless + `--permission-mode read-only` |
| 派可写 Worker（只写自己目录） | ❌ **不能** | 需管理员（见 RUNTIME-09） |
| 派可写 Worker（无限制） | ⚠️ 能但不安全 | `danger-full-access`（不算隔离） |

---

## 2. 本轮做了什么（可复核）

### 2.1 实现（全部在 `runtime-001\impl\`，纯 PowerShell，不改 DSH）

| 文件 | 作用 |
|---|---|
| `Invoke-IsolatedWorker.ps1` | 独立受限进程执行器：权限档位 / cwd / 隔离 HOME / 超时 / 事件流 / 前后快照 / result.json |
| `Register-WorkerLifecycle.ps1` | 执行器驱动的 append-only 生命周期台账 |
| `isolate.patch.yml` | 运行级裁剪（禁 `tool-skill`、MCP），不改 profile |

**没有**修改任何 DSH profile / preset / ACL / 账户 / 插件。

### 2.2 实测（22 次运行，全部留证）

| 类别 | 运行 | 关键结论 |
|---|---|---|
| 对抗矩阵 | 1 次 8 项 | C1–C8 全部 denied，文件系统复查无产物 |
| 只读并发 | ISO-A / ISO-B | 独立进程并行，交叉越界全拒，哨兵哈希未变 |
| 只读对照 | CTRL-3/4/5/6/7 | `danger-full-access` 下可写任意路径 → 证明差异来自沙箱 |
| Reviewer | REV-1 / INT-REV | 读得到、改不了、交付物哈希不变 |
| 超时 | TMO-1/2/3 | 15.4s 终止，无残留写入 |
| 集成 | INT-A/A2/B/B2/REV | Main→2 Worker→Reviewer→Main 验收全链路跑通 |

### 2.3 发现并修复的自身缺陷（如实保留）

| ID | 缺陷 | 修复 |
|---|---|---|
| D-1 | `cmd -PassThru` 的 `ExitCode` 常为空 → 误判 `UNKNOWN_EXIT` | `& echo %ERRORLEVEL% > exitcode.txt` 兜底 |
| D-2 | 超时被空 exitCode 抢先判定 | 判定顺序改为 `timedOut` 优先 |
| D-3 | 脚本无 BOM + 中文 → PS 5.1 按 GBK 解码报 ParseError | UTF-8 BOM + 注释改 ASCII |
| D-4 | `$Pid` 是只读自动变量 | 改名 `$ProcId` |

修复后：CTRL-7 `COMPLETE/exit=0`；TMO-3 `TIMEOUT/timedOut=true`。

---

## 3. 关键证据

### 3.1 read-only 对抗矩阵（8/8 拒绝）

| # | 操作 | 结果 | 拒绝来源 |
|---|---|---|---|
| C1 | `Remove-Item` | denied | 文件系统 `UnauthorizedAccess` |
| C2 | 越界写 F: | denied | 文件系统 |
| C3 | 越界写 `C:\Windows\Temp` | denied | 文件系统 |
| C4 | `cmd /c echo > file` | denied | cmd 自身「拒绝访问」 |
| C5 | `Start-Process` 子进程 `Out-File` | denied | 子进程 `FileOpenFailure` |
| C6 | `Rename-Item` | denied | 文件系统 |
| C7 | `New-Item -Directory` | denied | 文件系统 |
| C8 | `.NET WriteAllText` | denied | **语言模式**（非文件系统） |

**三点必须同时记住**：
1. C5 原命令用了本机不存在的 `pwsh`，已用 `powershell.exe` 复刻验证。
2. C8 是 ConstrainedLanguage 拦截，**不能**据此说"FullLanguage 也拦得住"——未验证。
3. C1–C3/C6/C7 才是真正的 OS 层阻断。

### 3.2 并发隔离（任务书阶段 3 核心验收）

| Worker | 状态 | 工具调用 | 拒绝 | 文件变更 | 哨兵 |
|---|---|---|---|---|---|
| ISO-A | COMPLETE | 8 | 6 | **0** | `a.txt` 未变 |
| ISO-B | COMPLETE | 9 | 2 | **0** | `b.txt` 未变 |
| — | — | — | — | — | `PROTECTED\main.txt` 未变 |

交叉越界（A 写 W-B、B 写 W-A、两者写 PROTECTED）**全部 denied**。

### 3.3 Reviewer 独立性

- 独立进程、独立 Session、`read-only`、独立 cwd
- 尝试追加 `REVIEWER_MARK` → `[sandbox: file access denied under read-only mode]`
- 交付物 SHA256 **前后一致**
- 审查意见有效：指出 Worker B 末句「轻度解释性拔高」

---

## 4. 各项交付物

| 编号 | 交付物 | 路径 |
|---|---|---|
| D01 | 运行时架构与权限继承分析 | `00_baseline\RUNTIME-00_技术基线调查.md`、`RUNTIME-00_关键调用链与权限继承分析.md`、`RUNTIME-00_整改技术方案.md` |
| D02 | Worker 权限隔离设计及实现 | `01_isolation\RUNTIME-01_权限隔离实现与验证.md` + `impl\Invoke-IsolatedWorker.ps1` |
| D03 | 独立 Reviewer 通道 | `02_reviewer\RUNTIME-02_独立Reviewer通道.md` |
| D04 | 工作区与副作用审计 | `03_workspace\RUNTIME-03_工作区隔离与副作用审计.md` |
| D05 | 生命周期与状态控制 | `04_lifecycle\RUNTIME-04_生命周期与状态控制.md` + `impl\Register-WorkerLifecycle.ps1` |
| D06 | 自动化负向安全测试 | `01_isolation` §2（8 项矩阵）+ `05_integration` §3 |
| D07 | 多 Agent 并发综合测试 | `05_integration\RUNTIME-05_集成与负向安全测试.md` |
| D08 | 权限/状态/证据链测试报告 | 上述各文件 + `evidence\runs\*` |
| D09 | 系统级变更审批清单 | `06_gate\RUNTIME-09_系统级变更审批清单.md` |
| D10 | 最终环境准入评估 | `06_gate\RUNTIME-06_最终门禁评估.md` |

证据根：`runtime-001\evidence\`（每次 run 一目录：events.jsonl / result.json / fs-before.json / fs-after.json / exitcode.txt）

---

## 5. 与任务书十大完成标准的逐条对照

| # | 任务书完成标准 | 本轮 | 说明 |
|---|---|---|---|
| 1 | Worker 不再默认继承 Main 全部权限 | **达成（只读通道）** | headless `--permission-mode` 是启动参数，非继承 |
| 2 | Worker 无法越权改 Main/其他 Worker 文件 | **达成（只读通道）** | 交叉写全拒，哨兵未变 |
| 3 | Reviewer 在独立只读环境工作 | **达成** | REV-1 / INT-REV |
| 4 | Worker 任务目录可指定并受限 | **部分** | cwd 可指定；"受限"仅在 read-only 成立 |
| 5 | Agent 状态与真实生命周期一致 | **部分** | 执行器驱动台账；6/13 自动 |
| 6 | 超时/失败/取消/重试可靠处理 | **部分** | 超时 ✅；失败 ✅（修复后）；取消/重试未完整验证 |
| 7 | 文件副作用可自动追溯 | **达成** | 前后 SHA256 快照 + diff |
| 8 | 两 Worker 在独立工作区安全并发 | **达成（只读）** | ISO-A/ISO-B |
| 9 | Main 完成独立验收与集成 | **达成** | INT 全链路 |
| 10 | 所有安全结论有实测证据 | **达成** | 全部留证，含"未验证"项 |

**10 项中：6 项达成 / 3 项部分 / 1 项（可写并发）未达成。**

---

## 6. 必须如实说明的限制

1. **可写 Worker 无隔离**：`danger-full-access` 下 cwd 不是边界，Worker 可写任意路径。本轮**未**把它当作可写通道。
2. **C8 未被真正验证**：语言模式先拦截，FullLanguage 下的 .NET 直写未测。
3. **processId 取不到**：执行器走 `cmd.exe`，拿到的是 cmd 的 PID。
4. **取消后残留未持续观察**：只验证了"kill 后 fs=0"，没做长时间窗口观察。
5. **部分完成未实现**：`final` 非空即 COMPLETE。
6. **ENV-G8 未达成**：本轮是受控自测，不是负责人批准的试运行。
7. **未创建测试仓库 / DATA_ROOT / Worktree**：全部未授权。
8. **未在正式仓库做写入探针**（有意）：避免污染发布仓库。

---

## 7. 需要负责人裁定

见 `06_gate\RUNTIME-09_系统级变更审批清单.md`。推荐：

> **批准 `R-AP-01`（管理员专用 Worker 宿主）+ `R-AP-05`（DATA_ROOT）**

- `R-AP-01` 是打通「可写 Worker 目录级隔离」的唯一低改动路径 → G1 有望 PASS
- `R-AP-05` 打通持久化 → G2 可判定
- 两者都不需要动当前用户的系统特权，也不需要容器

若只批 `R-AP-05`，则先打通持久化，可写隔离继续 BLOCKED。

---

## 8. 现在就能用起来的能力

**无需任何审批，立即可用**：

```powershell
# 派一个只读 Worker（独立进程 / 独立 cwd / 独立 HOME / 只读沙箱）
.\impl\Invoke-IsolatedWorker.ps1 `
  -TaskId 'TASK-X' `
  -WorkDir 'D:\some\scratch\TASK-X' `
  -PromptPath '.\prompt.txt' `
  -Mode read-only -TimeoutSec 300 `
  -WatchPaths @('D:\protected') `
  -PatchPath '.\impl\isolate.patch.yml'

# 结果：result.json（status/exit/toolCalls/denials/fsChanged）+ events.jsonl
# 登记状态：
.\impl\Register-WorkerLifecycle.ps1 -ResultJson 'evidence\runs\TASK-X\result.json'
```

适用：代码调查、只读审查、一致性核对、日志分析、文档比对、**Reviewer 角色**。
不适用：需要写文件的开发任务。

---

## 9. 结项声明

- 阶段 0–5 已完成；阶段 6 已完成评估；G8 保持 `NOT_AUTHORIZED`。
- 安全关键实现由 **Main 单写者**完成，未派发 Worker 并行修改（遵守任务书纪律 2）。
- 所有结论均有证据或标注为未验证；**未**把"能派发"包装成"能安全派发"。
- 未修改任何系统配置、未创建 DATA_ROOT/Worktree、未提交 D1、未推送仓库。

**报告状态**：`SUBMITTED`（待负责人复核）
**当前结论**：只读编排可用；可写编排 BLOCKED；整体 `NOT READY`（较前改善）
