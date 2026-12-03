# RUNTIME-002-R2 最终实施前报告与零系统变更自证

**任务编号**：`DSH-RUNTIME-002-R2`
**基线**：`main@273fade`（R3 复核基线；R1/R2 历史基线见各文档修订行）
**本轮提交 SHA**：`108d20c597e8eb122b246a26d06db47e0dd669f1`
**执行主体**：DSH Main Orchestrator（继续原根会话）
**时间**：2026-12-03 23:54 – 2026-12-04 00:40（Asia/Shanghai）
**测试环境**：Windows 11 build 22631 / `DESKTOP-V42JQB9` / 用户 `wu'lei`（非提权，Medium IL）/ PowerShell 5.1 / DSH `0.2.2-rc.5`

---

## 0. 状态声明（严格区分，不得互相替代）

| 状态 | 结论 | 依据 |
|---|---|---|
| **DESIGN COMPLETE** | **YES** | RUNTIME-20～26 设计闭环；权限矩阵、凭据、网络、启动链路均有设计 |
| **TEST PLAN COMPLETE** | **YES** | RUNTIME-29 统一总表：56 项，编号唯一，逐项标注前置/身份/预期/证据/是否需批准 |
| **CODE FIXES VERIFIED** | **YES**（本执行器 + 台账范围内） | RUNTIME-27：6 项整改，全部有实测证据（详见下表） |
| **ENVIRONMENT VERIFIED** | **NO** | 跨账户启动、ACL、DATA_ROOT 全部 `NOT RUN`（依赖未批准的账户/ACL 变更） |
| **IMPLEMENTATION AUTHORIZED** | **NO** | 等待负责人对 RUNTIME-23 的 A1–A8 裁定 |

**结论：`NOT READY`（实施前设计完成，环境未验证）**

---

## 1. 本轮完成了什么

### 1.1 代码级整改（6 项，全部实测）

| # | 整改 | 证据 | 结果 |
|---|---|---|---|
| 1 | `PROTOCOL_ERROR` 不再记为 `COMPLETE` | `UNIT-PROTOCOL` → `RUNNING->FAILED`，`resultStatus=PROTOCOL_ERROR` | ✅ |
| 2 | 每次派发独立 `attempt-N` 目录 | `V3-CTRL2/attempt-1` 与 `attempt-2` 并存，前者未被覆盖 | ✅ |
| 3 | 异常/超时统一走 `Invoke-TreeKill`，写 `tree_kill` 事件 | `V3-TMO`：`tree_kill reason=timeout pid=29412`，`residueAtKill/AfterObs` 均空，`writeAfterKill=False` | ✅ |
| 4 | Reviewer 登记前校验被审任务已派发且 `COMPLETE` | 对 `NEVER-DISPATCHED` → 拒绝；对 `V3-CTRL2` → 允许 | ✅ |
| 5 | PID 三元组（PID + 启动时间 + 属主）防复用 | `pid-identity-at-launch.json`：`identityMatch=True`、`owner=DESKTOP-V42JQB9\wu'lei` | ✅ |
| 6 | 移除 `--expose-internals` | 不带该参数完整 headless 运行 `exit=0`、`has_final=True` | ✅ |

文件哈希：
- `impl/Invoke-IsolatedWorker.ps1` — 18,658 B — `B2CA7035…C678`
- `impl/Register-WorkerLifecycle.ps1` — 12,508 B — `7C81EB08…6B7E`

### 1.2 关键调查结论（4 项）

| # | 结论 | 等级 |
|---|---|---|
| 1 | **`read-only` 只防篡改、不防泄露**：同账户只读 Worker 实测可读 Main 的 `.credentials.yaml`、`profiles`、46 个 `sessions` 目录、`storages`，以及 `gov-fix\V1.3.4` | **VERIFIED（负面结论）** |
| 2 | **`KILL_ON_JOB_CLOSE` 在本机失效**：`SetInformationJobObject` 返回 True，但关闭 Job 句柄后子进程仍存活；`TerminateJobObject` 有效 | **VERIFIED** |
| 3 | **R1 的 P4「无继承」Deny 逻辑错误**：`F:\` 的子对象自身带 `DELETE`，无继承 Deny 无法阻止删除子对象，必须带 `(OI)(CI)` | **VERIFIED（纠错）** |
| 4 | **只读 Worker 默认可委派**：观察到 `wait_agent` 调用，需强制带 `isolate-no-delegate.patch.yml` | **VERIFIED** |

### 1.3 文档治理（7 项）

| 项 | 处理 |
|---|---|
| 旧「管理员宿主」作为当前推荐 | **已降级**为路线 B 备选（RUNTIME-24） |
| 旧 Reviewer 权限漏洞设计 | **已修**：Reviewer 纳入 `DSH-ISOLATED`，且对 `F:\DSH` 连读也禁 |
| 旧 DPAPI 描述「只有管理员可解」 | **已修**：按用户账户隔离（RUNTIME-21 §11、RUNTIME-23 §5.1） |
| A4 被重列为开放选项 | **已关闭**：A4 为既定约束，写入 P1 掩码 `(F)` |
| 审批编号 | **统一为 A1–A8**（RUNTIME-23 §7） |
| ACL 备份位置 | **改到** `F:\DSH\DSH-DATA\governance\acl-backup\`（原 `%USERPROFILE%` 违反「数据在 F:\DSH 下」） |
| 临时权限探针申报 | **新增规则**：事前申报允许范围、回滚、清理证据（本报告 §5） |

---

## 2. 仍未解决的问题（不伪装成 PASS）

| # | 问题 | 影响 | 需要 |
|---|---|---|---|
| **B-1** | 跨账户启动**完全未实测** | 整个路线 C 的地基 | T-CROSS-01/02（需建账户） |
| **B-2** | `.NET` 带凭据重载 + stdio 重定向能否共存**未验证** | 若不能，需改 P/Invoke + CreatePipe | T-STDIO-01/02（需建账户） |
| **B-3** | `KILL_ON_JOB_CLOSE` 失效 | Main 崩溃时 Worker 可能残留 | T-JOB-03；改用 `TerminateJobObject` |
| **B-4** | ACL 全部未配置 | Worker 无任何隔离 | A1–A6 批准 |
| **B-5** | DATA_ROOT 未创建 | 无受保护数据区 | A3 批准 |
| **B-6** | Worker 可经 `pwsh` 直连外网 / Main GUI（`127.0.0.1:50648`） | 数据外泄、间接操作 Main | T-NET-01/02/03 |
| **B-7** | `C:\Windows\Temp` 可写性未知（ACL 读取被拒） | 潜在绕过通道 | T23 |
| **B-8** | Main 进程被攻破 → 可读全部槽位凭据 | **最高残余风险**，DACL 无法消除 | 知情 + 季度轮换 |

---

## 3. 权限矩阵的最终形态（4 条规则）

| 规则 | 目标 | 掩码 | 继承 | 需管理员 | 关键点 |
|---|---|---|---|---|---|
| **P3** | `F:\DSH\DSH-DATA` + 六子目录 | 创建时 `SetAccessRuleProtection($true,$false)` + 显式 ACE | 受保护 | 否 | 已实测 `protected=True`、AU=0 |
| **P1** | `F:\DSH` | `DSH-ISOLATED:(OI)(CI)(F)` | `(OI)(CI)` | 否 | **含读**（A4） |
| **P2** | `F:\DeepSeek Harness` | `DSH-ISOLATED:(OI)(CI)(W,D)` | `(OI)(CI)` | 否 | 必须保留读+执行 |
| **P4** | `F:\`（及 `D:\`、`E:\`） | `DSH-ISOLATED:(OI)(CI)(WD,AD,D)` | `(OI)(CI)` | **是** | **R2 纠错：必须带继承** |

**强制顺序**：P3 → P1/P2 → P4。

---

## 4. 唯一文档入口

| 用途 | 文件 |
|---|---|
| **本轮总入口（先看这个）** | `RUNTIME-002-R2_最终实施前报告.md`（本文件） |
| 权限矩阵 | `RUNTIME-21_角色目录权限矩阵.md` |
| 测试总表 | `RUNTIME-29_统一测试总表.md` |
| 审批清单（A1–A8） | `RUNTIME-23_权限变更与回滚审批材料.md` |
| 可行性结论 | `RUNTIME-24_路线C可行性结论.md` |
| 启动链路验证 | `RUNTIME-25_跨账户启动链路技术验证报告.md` |
| 凭据与网络 | `RUNTIME-26_Worker模型凭据与网络边界设计.md` |
| 代码整改 | `RUNTIME-27_执行器与台账整改报告.md` |
| 只读通道验证 | `RUNTIME-28_只读通道安全验证报告.md` |
| 架构设计 | `RUNTIME-20_独立Windows身份隔离架构设计.md` |
| 测试计划（详细） | `RUNTIME-22_OS级隔离负向测试计划.md` |
| R1 摘要（历史） | `RUNTIME-002-R1_修订摘要.md` |

**当前只有一个入口：本文件。** 其余为支撑文档，不得各自宣称「当前版本」。

---

## 5. 临时权限探针规则（本轮新增）

本轮执行了以下 scratch 探针，**全部为自建临时目录、全部已清理**：

| 探针 | 位置 | 目的 | 清理 |
|---|---|---|---|
| Job Object 测试 | 启动临时 `powershell.exe` 子进程 | 验证 `KILL_ON_JOB_CLOSE` / `TerminateJobObject` | 进程已 kill |
| `--expose-internals` 测试 | `evidence\ws\NOEXP` | 验证可移除 | 保留为证据（仅 prompt + 输出） |
| read-only 读边界 | `evidence\ws\R2READ2` | 验证读边界 | 保留为证据 |
| 原子创建 DACL | `runtime-001\evidence\lab2\atomic-probe` | 验证 `CreateDirectory(path,security)` | **已删除**（`Test-Path` = False） |
| 盘符根 Deny 语义 | 无（纯 ACL 分析，未修改） | 分析 | — |

**申报规则（写入流程）**：
1. 探针必须事前在任务包中声明：路径、目的、预期、回滚、清理验证方式；
2. 只允许在 `runtime-001\evidence\` 下自建目录；
3. **禁止**触碰 `F:\DSH`（上级）、`F:\DeepSeek Harness`、任何盘符根的真实 ACL；
4. 清理后必须 `Test-Path` = False 并在报告中留证；
5. **禁止**把 ACL 备份或探针文件放到 D 盘。

---

## 6. 零系统变更自证

```text
F:\DSH\DSH-DATA exists              = False
本地账户含 dsh*                     = 0
本地组含 DSH*                       = 0
F:\DSH deny_count                   = 0
F:\DeepSeek Harness deny_count      = 0
F:\ deny_count                      = 0
D:\ deny_count                      = 0
E:\ deny_count                      = 0
凭据管理器 DSH-* 条目                = 0
F:\ 根 ACL SDDL 未变                 = 是
D:\、E:\ ACL 未变                    = 是
```

**本轮对系统只做了「读」和「临时子进程启停」，未做任何持久性权限变更。**

---

## 7. 需要负责人裁定

见 `RUNTIME-23` §7：

| # | 事项 | 推荐 |
|---|---|---|
| A1 | 建 2 组 + 5 账户 | 批准 |
| A2 | 父目录 Deny（P1 含读 / P2） | 批准 |
| A3 | DATA_ROOT 原子创建 | 批准 |
| A4 | Worker/Reviewer 对 `F:\DSH` | **已定为「连读也禁」**，无需再选 |
| A5 | `F:\` 根 Deny（需管理员） | 批准 |
| A6 | `D:\`、`E:\` 根 Deny（需管理员） | 批准 |
| A7 | 凭据注入方式（环境变量 vs 凭据管理器插件） | 环境变量（最小改动） |
| A8 | 接受 5 个 profile 磁盘占用（0.5–1.5 GB） | 确认 |

---

## 8. 提交信息

- 基线：`main@2805f7e`
- 本轮提交：`108d20c`（`main@2805f7e` → `main@108d20c`）
- 新增文档：RUNTIME-25、26、27、28、29、本报告
- 修订文档：RUNTIME-20、21、22、23、24
- 代码：`impl/Invoke-IsolatedWorker.ps1`（v3）、`impl/Register-WorkerLifecycle.ps1`（v3）
- 归档：`impl/archive/*.v2.ps1`、`*.v3.ps1`

**本任务完成后停止，等待负责人审查和下一步明确授权。**
