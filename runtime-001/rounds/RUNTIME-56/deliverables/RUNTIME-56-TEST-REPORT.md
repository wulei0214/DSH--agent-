# RUNTIME-56 测试报告（TEST-REPORT）

> 全部命令均为本轮**实际执行**，输出原文落在证据目录。本文只摘录结论行，
> 每条结论都能按"证据路径"复核。

## 一、测试总览

| 套件 | 用例数 | 失败 | 退出码 | 证据 |
|---|---|---|---|---|
| `Test-R56Workspace.ps1` | 14 | 0 | 0 | `F:\DSH\tmp\r56-evidence\final-workspace\test-output.json` |
| `Test-R56Retry.ps1` | 35 | 0 | 0 | `F:\DSH\tmp\r56-evidence\final-retry\test-output.json` |
| `Test-R56Integration.ps1` | 16 | 0 | 0 | `...\RUNTIME-56\evidence\final\rc-integration-test-output.json` |
| `Test-R56SelfCheck.ps1` | 17 | 0 | 0 | `evidence/final/selfcheck-run.txt`（真实运行输出已落证） |
| **合计** | **82** | **0** | — | — |

## 二、执行命令（可复现）

```powershell
$R56 = 'F:\DSH\tmp\r56-wt\runtime-001\rounds\RUNTIME-56'

# 1) 工作区所有权与越界守卫
& "$R56\tests\Test-R56Workspace.ps1" -OutDir 'F:\DSH\tmp\r56-evidence\final-workspace'
# 末行：R56-WORKSPACE-SUMMARY failures=0 total=14

# 2) 有界重试与终态台账
& "$R56\tests\Test-R56Retry.ps1" -OutDir 'F:\DSH\tmp\r56-evidence\final-retry'
# 末行：R56-RETRY-SUMMARY failures=0 total=35

# 3) 编排器集成（假派发器，零模型调用）
$env:R56_SCENARIO_DIR = "$R56\evidence\rc-integration"
& "$R56\tests\Test-R56Integration.ps1" -RoundRoot $R56
# 末行：R56-INTEGRATION-SUMMARY failures=0 total=16

# 4) 模块一致性自检（真实 Worker 产出，Main 修复 BOM 后执行）
& "$R56\impl\Test-R56SelfCheck.ps1"
# 末行：R56-SELFCHECK-SUMMARY failures=0 total=17
```

> **必须注意（Reviewer F-07）**：`Test-R56Integration.ps1` 依赖环境变量 `R56_SCENARIO_DIR` 指向剧本目录；
> 忘记设置会让假派发器找不到剧本，**整套测试会失败**（实测 failures=3/13）。
> 本轮曾因此产生过一份 `failures=3` 的集成结果，事后用干净目录重跑得到 `failures=0/16`。
> 两份都在仓库里：失败的那份是真实的错误用法记录，不作为通过依据。

## 三、针对两个真实缺陷的回归断言

### 3.1 D-01「重试计数被重置」

| 断言 | 说明 | 结果 |
|---|---|---|
| `RETRY-cap-enforced` | `MaxAttempts=2` 时第 3 次必须 `allowed=False`/`EXHAUSTED` | PASS |
| `RETRY-not-reset-by-loop` | 每轮新建 ledger 对象仍须累计计数 | PASS |
| `LEDGER-monotonic` / `LEDGER-survives-reload` | 连续 5 次计数=5；落盘后重载保持 | PASS |
| `I04-retry-bounded-by-cap` | 编排器层：`MaxWorkerAttempts=2` 实际派发次数 ≤ 2 | PASS（实测 2 次） |
| `I04-retry-actually-happened` | 必须**恰好**派发 2 次（0/1 次都不算验证了上限） | PASS（calls-t=2） |

**关于 D-01 的"修复前反例"——如实更正**：

本报告早先版本写过"首次运行 I04 报 `actual dispatch calls=25`，该失败输出保留在
`evidence/rc-integration` 的历史运行中"。**这句话不可核实**：
现存 `evidence/rc-integration/calls-t.txt` 只有 `2`，该目录是重跑后覆盖过的，
没有保留任何 25 次派发的记录。

**可核实的事实是这两条**：

1. `evidence/final/final-integration-FAILED-RUN/test-output.json`（`failures=3/total=13`）
   记录了修复前的空转断言形态：`I04-retry-bounded-by-cap` 在 `actual dispatch calls=0`
   的情况下**照样 PASS**——说明旧断言根本不能证明"重试有界"，这正是 D-01/F-08 的实证。
2. 修复后 `I04-retry-actually-happened` 要求 `$tCalls -eq 2`，实测 `calls-t=2`；
   若计数仍被重置，该断言会因派发次数 ≠ 2 而失败。

因此 D-01 的结论**不依赖"25 次"这个数字**；该数字已从报告移除，避免不可核实的断言。

### 3.2 D-02「未完成子任务不计入判定」

| 断言 | 说明 | 结果 |
|---|---|---|
| `OUTCOME-skipped-not-success` | 含 `SKIPPED_*` 的记录整体必须非 PASS | PASS |
| `OUTCOME-missing-verdict-not-pass` | 缺 `mainVerdict` 必须降级为证据不足 | PASS |
| `OUTCOME-empty-records-not-pass` | 空记录集合不得判 PASS | PASS |
| `TERMINAL-rejected-requires-reason` | `REJECTED` 必须有原因 | PASS |
| `TERMINAL-no-merged-for-rejected` | 非 ACCEPTED 不得 MERGED | PASS |
| `I03-skipped-blocks-pass` | 编排器层：依赖失败后 `skippedCount>=1` 且整体非 PASS | PASS |

**修复前实测反例**：首次运行观测到 `TASK_DISPATCH_FAILED` 与 `MAIN_INTEGRATION MERGED`
同时出现（`accepted=0 rejected=0 insufficient=0`），证明未完成任务会被算成"零失败"。

## 四、真实端到端（T-07）的实际结果

| 阶段 | 事实 |
|---|---|
| Worker 是否真实写入 | **是**。`Test-R56SelfCheck.ps1` 17,738 字节落盘，`changedFiles` 命中 |
| Worker 自报状态 | 未产出 final 帧（在多余探索中耗尽 900s deadline）→ `TIMED_OUT` |
| Main 独立验收 | **判不合格**：脚本有 4 处语法错误，且缺少 UTF-8 BOM |
| 根因 | PowerShell 5.1 按 GBK 解析无 BOM 的中文注释，导致括号失配 |
| Main 处置 | 补 BOM 后语法通过；独立执行 17/17 全通过，exit 0 |
| 最终判定 | `ACCEPTED`（附条件：需补 BOM，Worker 未能自测） |

**这一条最能说明三态分离是有实效的**：如果直接采信 Worker 的"我写完了"，就会把一个
跑不起来的脚本当成交付。Main 独立执行才暴露出问题。

## 五、失败与未覆盖（如实列出）

| 项 | 状态 | 原因 |
|---|---|---|
| Worker 自行运行测试 | **不能证明** | `workspace-write` 下 `pwsh` 工具必然 `SANDBOX_PREPARATION_FAILED`（Win32Error 5），见环境约束记录 |
| Worker 多轮 429 浸泡 | 未做 | 免费通道配额有限，仅做有界重试验证 |
| OS 级账户隔离 | 未做 | 本轮无管理员权限，且未被授权创建账户 |
| 真实并发双 Worker 成功案例 | **未达成** | 两个 Worker 首次并行派发时均因 429 未产出；后续改为串行验证。并行调度逻辑由集成测试 I03 覆盖，但**缺真实双 Worker 同时成功的现场** |

## 六、环境级失败记录

| 现象 | 错误原文（节选） | 归属 |
|---|---|---|
| AC 沙箱准备失败 | `sandbox-local: windows-acl workspace grant failed: Win32Error 5: SetNamedSecurityInfoW failed ... grantWrite(F:\DSH\tmp\r56-wt)` | DSH 宿主侧 |
| temp 物化失败 | `sandbox-local: windows-acl temp grant materialization failed ... grantWrite(F:\Claude\temp\dsh-HPnaTS)` | DSH 宿主侧 |
| 修复后仍失败 | 同上，`dsh-XXXXXX` 目录名每次不同 | 未能修复，已停止重试 |

ACL 修复尝试与回滚材料：`F:\DSH\tmp\r56-acl-recovery\`。
按诊断技能的停止条件（temp 授权连续两次失败）**未做第三次修复尝试**。