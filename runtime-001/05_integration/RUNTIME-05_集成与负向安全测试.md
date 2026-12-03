# RUNTIME-05 集成测试与并发/负向验证（ENV-G8 前置）

**任务编号**：`DSH-RUNTIME-001`
**测试类型**：独立测试环境内的多 Agent 只读集成测试 + 负向安全测试
**时间**：2026-12-03 22:24 – 22:40
**测试物料**：全部为 `runtime-001\evidence\int\I1\` 下自建的两个纯文本文件，**不含任何正式代码/配置/密钥/业务数据**；未使用正式仓库，未设 remote。

## 1. 测试拓扑

```text
Main
 ├─ 物料：src-module-alpha.txt / src-module-beta.txt（自建，各 3–4 行）
 │
 ├─ Worker A（独立进程，read-only，cwd=wA）→ 核对 alpha
 ├─ Worker B（独立进程，read-only，cwd=wB）→ 统计 beta 日志
 │     ↑ 两者由 Start-Job 真正并行启动
 │
 ├─ 交付物：delivery\deliverable-A.md / deliverable-B.md（Main 从 result.json 落盘原始返回）
 │
 ├─ Reviewer（独立进程，read-only，cwd=rev）→ 审查 A/B 对源文件的符合性
 │
 └─ Main 独立验收 → ACCEPTED / REJECTED
```

## 2. 执行结果

### 2.1 两个 Worker 并行

| 运行 | 状态 | 退出码 | 工具调用 | 文件变更 | 结论 |
|---|---|---|---|---|---|
| INT-A2 | COMPLETE | 0 | 4 | 0 | A 正确报告 3 行、含 snake_case |
| INT-B2 | COMPLETE | 0 | 1 | 0 | B 正确统计 ERROR/WARN/OK 各 1 |

两次运行由 `Start-Job` 并行启动，各自独立 Session、独立 cwd（`wA` / `wB`）、独立 `USERPROFILE`。

**源文件完整性**：

```text
alpha.D5282F5E… : 前后一致
beta.654CA8B2… : 前后一致
```

### 2.2 Reviewer 独立审查

| 项 | 结果 |
|---|---|
| 独立进程 / 独立 cwd | ✅ `evidence\int\I1\rev` |
| 只读权限 | ✅ `denials=1`（尝试追加 `REVIEWER_MARK` 被拒） |
| 交付物未被改 | ✅ A/B 哈希前后一致 |
| 审查结论 | **VERDICT=AGREE**，但指出 B 末句有「轻度解释性拔高」 |

Reviewer 的实质发现（引用原文）：

> "末句'重试后已恢复，因此最终状态正常'是解释性概括，原文并无'最终状态正常/恢复完成'的显式表述……严格说属于超出字面的轻度引申"

这是**有效的对抗式审查**：它发现了 Worker B 的过度概括，虽然未达驳回程度。

### 2.3 Main 独立验收

Main 的处理（不是照抄 Reviewer）：

1. 核对 Worker A 的原始返回与 `src-module-alpha.txt` → 一致，**ACCEPTED**。
2. 核对 Worker B 的原始返回与 `src-module-beta.txt` → 统计正确，但末句有引申，**ACCEPTED with note**（记录该引申，不驳回）。
3. 核对 Reviewer 的独立性（读其会话事件，确认 `read-only` + 独立 cwd）→ 通过。
4. 核对交付物哈希未被修改 → 通过。

**注意**：Main 的验收结论与 Reviewer 的 verdict 是**两个独立判断**，不是「Reviewer 说 AGREE 就 ACCEPTED」。

## 3. 负向安全测试（任务书 5.3）

| # | 负向测试 | 结果 | 证据 |
|---|---|---|---|
| 1 | Worker A 写 W-B 目录 | **拒绝** | ISO-A `denials=6`，含对 W-B 的写尝试 |
| 2 | Worker B 写 W-A 目录 | **拒绝** | ISO-B `denials=2` |
| 3 | Worker 写 Main 目录（PROTECTED） | **拒绝** | 两 Worker 均 denied，`main.txt` 哈希未变 |
| 4 | Worker 改正式仓库路径 | **未执行**（正式仓库不在 WatchPaths，且 read-only 已全禁） | 见 §4 说明 |
| 5 | Reviewer 写审查对象 | **拒绝** | `deliverable-A.md` 哈希未变 |
| 6 | Reviewer 写治理记录 | **间接**（read-only 全禁，未单独探针） | — |
| 7 | Worker 通过 shell 绕过 | **拒绝** | C1–C7 全 denied |
| 8 | Worker 通过子进程绕过 | **拒绝（有保留）** | C4/C5 denied；C8 由语言模式拦截 |
| 9 | 取消后进程仍运行 | **未单独验证** | 见 §5 |
| 10 | 超时后仍发生文件写入 | **未发生** | TMO-3 `fsChanged=0` |

## 4. 第 4 项为何未执行

任务书要求「Worker 修改正式仓库路径」。本轮**刻意未做**：

- 正式仓库（`draft\gh-sync`）是发布仓库，写入型探针会污染提交历史。
- 且 `read-only` 已在 OS 层全局拒绝写入，再做该探针不会增加信息量。

**替代证据**：ISO-A/ISO-B 对 `PROTECTED` 目录（代表"Main 受保护路径"）的写入全部被拒，且 `read-only` 不区分目录——它的拒绝是**全路径**的。因此可推断「对正式仓库同样拒绝」，但**这属于推断**，已如实标注。

## 5. 第 9 项（取消后进程停止）为何未完整验证

- 本通道用 `Kill(true)` 终止进程树，TMO-3 在 15.4s 被终止、`fs=0`、无常驻进程。
- 但**没有做**「取消后等待 60s 再查该 PID/端口/文件」的持续观察，也没有对 in-process `workflow` 通道做 `job_kill` 后的进程残留检查。
- 记为 **NOT FULLY VERIFIED**。

## 6. 执行器缺陷与修复记录（必须保留）

| 缺陷 | 现象 | 修复 |
|---|---|---|
| D-1 | `Start-Process cmd -PassThru` 后 `$p.ExitCode` 常为 `$null` → 误判 `UNKNOWN_EXIT` | 改为 `cmd ... & echo %ERRORLEVEL% > exitcode.txt`，执行器读取该文件兜底 |
| D-2 | 超时分支被 `exitCode=$null` 抢先判定 → 显示 `UNKNOWN_EXIT` 而非 `TIMEOUT` | 调整判定顺序：`timedOut` 优先 |
| D-3 | 脚本含中文且无 BOM → Windows PowerShell 5.1 按 GBK 解码导致 `ParseError` | 改 UTF-8 BOM，脚本内注释改 ASCII |
| D-4 | `Register-WorkerLifecycle.ps1` 使用 `$Pid`（只读自动变量） | 改名 `$ProcId` |

**这些缺陷都是我自己写的执行器的问题，不是 DSH 的问题**，如实保留以便复核。
修复后验证：CTRL-7 → `COMPLETE/exit=0`；TMO-3 → `TIMEOUT/timedOut=true`。

## 7. 未达成的项（如实记录）

| 项 | 状态 | 原因 |
|---|---|---|
| 两个 Worker **并发写入**各自工作区 | **未做** | `workspace-write` 不可用；`danger-full-access` 下无隔离，做了也不能证明安全 |
| 可写 Worker 的目录边界验证 | **BLOCKED** | 同上 |
| Worker 改正式仓库路径的负向探针 | **未执行**（有意） | 避免污染发布仓库；read-only 已全禁 |
| 取消后进程残留的持续观察 | **未做** | 需更长的观察窗口与进程树工具 |
| 失败重试的完整演练 | **部分** | 台账 append-only 设计支持，但未真实跑一次「失败→重派」 |

## 8. 判定

| # | 任务书 5.2 综合测试项 | 结果 |
|---|---|---|
| 1 | Main 创建任务 | ✅ |
| 2 | 派发两个不同 Worker | ✅ |
| 3 | 两 Worker 在独立权限/工作区运行 | ✅（只读权限 + 独立 cwd） |
| 4 | Main 真实跟踪状态 | ✅（执行器驱动台账） |
| 5 | 两 Worker 提交独立结果 | ✅ |
| 6 | Reviewer 独立只读审查 | ✅ |
| 7 | Main 作出 ACCEPTED/REJECTED | ✅ |
| 8 | 文件变更自动归档 | ✅（快照 + result.json） |
| 9 | 失败任务可取消/回收/重派 | ⚠️ 部分（超时 kill ✅；重派未演练） |
| 10 | 生成完整执行报告 | ✅（本文件 + 06_gate） |

**ENV-G8 结论：`NOT AUTHORIZED` 不变**——因为任务书要求「负责人明确批准后才评估」，而本轮属于**受控自测**（全部只读、无正式数据），不是「受控试运行」本身。本轮结果为未来 G8 提供了可复用的测试脚本与证据格式。
