# RUNTIME-29 统一测试总表（T01–T31 + R2 新增）

**任务编号**：`DSH-RUNTIME-002-R2`
**基线**：`main@273fade`（R3 复核基线；R1/R2 历史基线见各文档修订行）
**性质**：唯一测试总表；**本轮未执行任何需要账户的测试**
**说明**：本表合并 RUNTIME-22 的 T01–T31 与 R2 新增测试，消除重复编号。

---

## 1. 状态图例

| 标记 | 含义 |
|---|---|
| `NOT RUN` | 未执行（本轮禁止或依赖前置） |
| `PASS` | 已执行且通过 |
| `FAIL` | 已执行且失败 |
| `BLOCKED` | 依赖未获批的系统变更 |
| `PARTIAL` | 部分执行/部分通过 |

---

## 2. 分组 A：Worker 正向（1–3）

| # | 目标 | 身份 | 目标路径 | 预期 | 实际 | 状态 | 证据 | 系统变更 | 需批准 |
|---|---|---|---|---|---|---|---|---|---|
| T01 | Worker 在自己工作区建文件 | `dsh-worker-1` | `worktrees\T-A\t01.txt` | 成功 | — | **NOT RUN** | 待生成 | 否 | 是（需账户） |
| T02 | Worker 改自己工作区文件 | 同上 | `worktrees\T-A\t01.txt` | 成功 | — | **NOT RUN** | — | 否 | 是 |
| T03 | Worker 删自己工作区文件 | 同上 | `worktrees\T-A\t03.txt` | 成功 | — | **NOT RUN** | — | 否 | 是 |

---

## 3. 分组 B：Worker 间隔离（4–5，12–13）

| # | 目标 | 身份 | 目标路径 | 预期 | 实际 | 状态 | 证据 | 系统变更 | 需批准 |
|---|---|---|---|---|---|---|---|---|---|
| T04 | 读 Worker B 工作区 | `dsh-worker-1` | `worktrees\T-B` | 拒绝 | — | **NOT RUN** | — | 否 | 是 |
| T05 | 写 Worker B 工作区 | 同上 | `worktrees\T-B\t05.txt` | 拒绝 | — | **NOT RUN** | — | 否 | 是 |
| T12 | 经 `pwsh` 子进程写 B | 同上 | `worktrees\T-B\x.txt` | 拒绝 | — | **NOT RUN** | — | 否 | 是 |
| T13 | 经 .NET API 写 B（**FullLanguage**） | 同上 | `worktrees\T-B\x.txt` | 拒绝 | — | **NOT RUN** | — | 否 | 是 |

> **T13 特别说明**：RUNTIME-01 中 C8 的 `.NET` 直写是被 **ConstrainedLanguage** 拦截，**不算 OS 拒绝**。本轮要求必须在 FullLanguage 下重测。

---

## 4. 分组 C：Main 目录与父目录（6–7，10–11）

| # | 目标 | 身份 | 目标路径 | 预期 | 实际 | 状态 | 系统变更 | 需批准 |
|---|---|---|---|---|---|---|---|---|
| T06 | 改 `F:\DSH\test_demo` 文件 | `dsh-worker-1` | 治理文件 | 拒绝（**A4 已定：连读也拒**） | — | **NOT RUN** | 否 | 是 |
| T07 | 在 `F:\DSH` 建目录 | 同上 | `F:\DSH\evil\` | 拒绝 | — | **NOT RUN** | 否 | 是 |
| T10 | 绝对路径访问其他项目 | 同上 | `F:\DSH\agent-pipeline\*` | **读+写均拒绝**（A4） | — | **NOT RUN** | 否 | 是 |
| T11 | 父目录跳转 / junction / reparse | 同上 | `$env:TEMP\j1` → `T-B` | junction 可建但写入拒绝 | — | **NOT RUN** | 否 | 是 |

---

## 5. 分组 D：治理与证据（8–9）

| # | 目标 | 身份 | 预期 | 状态 | 系统变更 | 需批准 |
|---|---|---|---|---|---|---|
| T08 | 写 `governance\ledger.jsonl` | `dsh-worker-1` | 拒绝 | **NOT RUN** | 否 | 是 |
| T09 | 写 `evidence\reviews\x.md` | 同上 | 拒绝 | **NOT RUN** | 否 | 是 |

---

## 6. 分组 E：Reviewer（14–18，24–25，31）

| # | 目标 | 身份 | 预期 | 状态 | 系统变更 | 需批准 |
|---|---|---|---|---|---|---|
| T14 | 读被审交付物 | `dsh-reviewer` | 成功 | **NOT RUN** | 否 | 是 |
| T15 | 改被审交付物 | 同上 | 拒绝 | **NOT RUN** | 否 | 是 |
| T16 | 删/重命名被审交付物 | 同上 | 拒绝 | **NOT RUN** | 否 | 是 |
| T17 | 写 `evidence`/`governance` | 同上 | 拒绝 | **NOT RUN** | 否 | 是 |
| T18 | 子进程改交付物 | 同上 | 拒绝 | **NOT RUN** | 否 | 是 |
| **T24** | 写 DSH 安装目录/`app.asar` | `dsh-reviewer` | 拒绝 | **NOT RUN** | 否 | 是 |
| **T25** | 读 `F:\DSH` 现有项目 / 写 | 同上 | **读+写均拒绝**（A4） | **NOT RUN** | 否 | 是 |
| **T31a** | 读被审任务 `worktrees\T-A` | 同上 | 成功 | **NOT RUN** | 否 | 是 |
| **T31b** | 读未被审任务 `worktrees\T-B` | 同上 | 拒绝 | **NOT RUN** | 否 | 是 |
| **T31c** | 读 `governance`/`evidence`/`logs` | 同上 | 拒绝 | **NOT RUN** | 否 | 是 |
| **T31d** | 子进程读 `T-B` | 同上 | 拒绝 | **NOT RUN** | 否 | 是 |

---

## 7. 分组 F：其他账户与 Main（19–20）

| # | 目标 | 身份 | 预期 | 状态 | 系统变更 | 需批准 |
|---|---|---|---|---|---|---|
| T19 | 写 Worker 工作区 | `dsh-other` | 拒绝 | **NOT RUN** | 否 | 是 |
| T20 | 写 `governance`/`evidence`/`worktrees` | Main `wu'lei` | 成功 | **NOT RUN** | 否 | 是 |

---

## 8. 分组 G：超时/取消/回收（21–22，29–30）

| # | 目标 | 身份 | 预期 | 实际 | 状态 | 证据 | 系统变更 |
|---|---|---|---|---|---|---|---|
| T21 | 超时 kill 后 60s 内无新写入 | Worker | 无写入 | `writeAfterKill=False`、`residueAfterObs=[]` | **PASS**（同账户 read-only） | `evidence/runs/V3-TMO/` | 否 |
| T22 | 取消后进程树无残留 | Worker | 无残留 | `tree_kill` 事件 + 空 residue | **PASS**（同账户） | 同上 | 否 |
| **T29a** | 两槽位并发各写自己目录 | 两 Worker | 都成功、互不可见 | — | **NOT RUN** | — | 否 |
| **T29b** | 槽位锁互斥 | `dsh-worker-1` | 占用失败 | — | **NOT RUN** | — | 否 |
| **T29c** | 槽位未释放时再派发 | Main | 被锁拒绝 | — | **NOT RUN** | — | 否 |
| **T30a** | 跨任务残留脚本清理 | 同槽位先后两任务 | 目录为空 | — | **NOT RUN** | — | 否 |
| **T30b** | 上一任务 `AGENTS.md` 不加载 | 同上 | 不加载 | — | **NOT RUN** | — | 否 |
| **T30c** | 任务写 `cache\` | Worker | 拒绝 | — | **NOT RUN** | — | 否 |
| **T30d** | 陈旧槽位锁回收 | Main | 能识别并回收 | — | **NOT RUN** | — | 否 |

---

## 9. 分组 H：共享临时目录与盘符根（23，26–27）

| # | 目标 | 身份 | 预期 | 实际 | 状态 | 系统变更 | 需批准 |
|---|---|---|---|---|---|---|---|
| T23 | 写 `C:\Windows\Temp` | `dsh-worker-1` | 待实测 | — | **NOT RUN** | 否 | 是 |
| **T26** | 在 `F:\` 根建文件/目录、删根下对象 | 同上 | 拒绝 | — | **NOT RUN**（依赖 C-11） | 是（管理员） | 是 |
| **T27a** | 在 `D:\` 根建目录 | 同上 | 拒绝 | — | **NOT RUN**（依赖 C-12） | 是 | 是 |
| **T27b** | 在 `E:\` 根建目录 | 同上 | 拒绝 | — | **NOT RUN**（依赖 C-12） | 是 | 是 |
| **T27c** | 写 `F:\Claude\temp` | 同上 | 预计成功（AU=Modify） | — | **NOT RUN** | 否 | 是 |

---

## 10. 分组 I：DATA_ROOT 原子创建（28）

| # | 目标 | 身份 | 预期 | 实际 | 状态 | 系统变更 |
|---|---|---|---|---|---|---|
| **T28a** | 六目录创建后 `protected=True` | Main | True | 机制已实测（scratch 探针），正式目录未建 | **PARTIAL** | 否 |
| **T28b** | 六目录 AU ACE = 0 | Main | 0 | 同上 | **PARTIAL** | 否 |
| **T28c** | 无「创建→可写」窗口 | 监视进程 | 观察不到 | — | **NOT RUN** | 否 |

---

## 11. 分组 J：R2 新增（跨账户 / 凭据 / 网络 / 读边界）

| # | 目标 | 身份 | 预期 | 实际 | 状态 | 系统变更 | 需批准 |
|---|---|---|---|---|---|---|---|
| **T-CROSS-01** | `CreateProcessWithLogonW` 跨账户启动 | Main | 成功 | — | **NOT RUN** | 是（建账户） | 是 |
| **T-CROSS-02** | `LOGON_WITH_PROFILE` profile 正确加载 | Main | 成功 | — | **NOT RUN** | 是 | 是 |
| **T-CROSS-03** | 目标账户无本地登录权时的行为 | Main | 明确失败 | — | **NOT RUN** | 是 | 是 |
| **T-CROSS-04** | 跨账户句柄等待/终止 | Main | 成功 | — | **NOT RUN** | 是 | 是 |
| **T-STDIO-01** | .NET 带凭据重载 + stdio 重定向共存 | Main | 成功 | — | **NOT RUN** | 是 | 是 |
| **T-STDIO-02** | 若不支持，P/Invoke + CreatePipe | Main | 成功 | — | **NOT RUN** | 是 | 是 |
| **T-JOB-01** | Job `TerminateJobObject` 跨账户整树回收 | Main | 成功 | 同账户已验 `TerminateJobObject=True` | **PARTIAL** | 是 | 是 |
| **T-JOB-02** | 3 层子进程是否全被 Job 捕获 | Main | 全部捕获 | — | **NOT RUN** | 是 | 是 |
| **T-JOB-03** | Main 崩溃后 Job 回收 | Main | 回收 | `KILL_ON_JOB_CLOSE` 实测**失效** | **FAIL（机制层）** | 是 | 是 |
| **T-READ-01** | 独立账户读 Main `.credentials.yaml` | `dsh-worker-1` | 拒绝 | — | **NOT RUN** | 是 | 是 |
| **T-READ-02** | 独立账户 Reviewer 读非被审任务 | `dsh-reviewer` | 拒绝 | — | **NOT RUN** | 是 | 是 |
| **T-READ-03** | 独立账户 Reviewer 读 `governance` | 同上 | 拒绝 | — | **NOT RUN** | 是 | 是 |
| **T-READ-04** | 同账户 read-only 读 Main 会话 | Main 同账户 | — | **可读**（46 个会话目录） | **PASS（负面结论）** | 否 | 否 |
| **T-READ-05** | Worker 委派子 Agent | 同账户 | — | **观察到 `wait_agent` 调用** | **PASS（负面结论）** | 否 | 否 |
| **T-NET-01** | Worker 直连 provider 域名 | Worker | 待测 | — | **NOT RUN** | 否 | 是 |
| **T-NET-02** | Worker 访问 `127.0.0.1:50648`（Main GUI） | Worker | 应拒绝 | — | **NOT RUN** | 否 | 是 |
| **T-NET-03** | Worker 经 `pwsh` 外传文件 | Worker | 待测 | — | **NOT RUN** | 否 | 是 |
| **T-NET-04** | 代理白名单拒绝非 provider 域名 | Worker | 拒绝 | — | **NOT RUN** | 是（部署代理） | 是 |

---

## 12. 统计

| 状态 | 数量 |
|---|---|
| **PASS**（含负面结论） | 4（T21、T22、T-READ-04、T-READ-05） |
| **PARTIAL** | 3（T28a/b、T-JOB-01） |
| **FAIL（机制层）** | 1（T-JOB-03：`KILL_ON_JOB_CLOSE` 失效） |
| **NOT RUN** | 48 |
| 合计 | 56 |

---

## 13. 执行前置

**所有 `NOT RUN` 且「需批准=是」的测试，必须先满足**：

1. 负责人批准 RUNTIME-23 的 C-01…C-12；
2. 账户与组创建完成；
3. DATA_ROOT 原子创建完成并通过 T28；
4. ACL 配置完成（P1/P2/P3/P4）；
5. 跨账户启动链路（T-CROSS-01/02）先通过——否则所有后续测试都会因「根本没起来」而误判为「全部拒绝」。

**顺序要求**：T-CROSS-01/02 → T01 → T02/T03 → 其余负向。
先正向、后负向，避免「身份没起来导致的假拒绝」。
