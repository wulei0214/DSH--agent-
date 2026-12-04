# RUNTIME-49 R49-04 生命周期闭环定义

**性质**：**设计定义**，不是运行时验证结论。
**基线**：`main@742b976` + 本轮修复
**边界**：本文件描述“系统应当如何表现”，并逐条标注**已验证 / 未验证**。
**不得**把本文件当作运行时验证结果。

---

## 0. 阅读约定

每个场景给出四项：
1. **触发条件**
2. **期望行为（必须）**
3. **禁止行为（不得）**
4. **验证状态**：`VERIFIED`（本轮有证据）/ `NOT_VERIFIED`（本轮无证据）/ `BY_DESIGN_ONLY`（仅定义）

> **本轮 `VERIFIED` 的范围严格限定为**：同一账户、单机、Watchdog 与 Main 同用户、Worker 为 `cmd/ping` 进程树。
> 跨账户、跨会话、服务化、真实模型 Worker 一律 `NOT_VERIFIED`。

---

## 1. Main 正常退出

| 项 | 内容 |
|---|---|
| 触发 | Main 完成工作，进入 `SHUTDOWN_REQUESTED` |
| 期望行为 | ① Watchdog 进入正常关闭分支；② **不得**调用 `TerminateJobObject`；③ 等待 Worker 自然退出；④ 观测到 Job 成员数归零后才判 PASS；⑤ Main 关闭自己的 Job 句柄；⑥ 状态机经 `CLOSED` 终止 |
| 禁止行为 | 以“Main 说结束了”为依据直接判成功；用固定 sleep 代替观测 |
| 证据字段 | `normalClose=true`、`terminateJobOk=false`、`jobEmptyObserved=true`、`jobPidsAfterCount=0` |
| **验证状态** | **VERIFIED**（WD-01、WD-04） |

---

## 2. Main 崩溃

| 项 | 内容 |
|---|---|
| 触发 | Main 进程消失（强杀/异常退出），不再更新心跳 |
| 期望行为 | ① Watchdog 依**租约**判定（`heartbeatUtc` 超过 `LeaseSeconds` **且** Main PID 已不存在）；② 用**对象指纹**证明操作的是同一 Job；③ 读取**非空**成员列表；④ `TerminateJobObject`；⑤ 轮询直到 Job 为空；⑥ 对**每一个**捕获的 PID 做含 `startUtc` 的消失确认；⑦ 全部成立才判 PASS |
| 禁止行为 | 仅凭 Job 名字相同认定同一对象；空列表判成功；`terminateJobOk=true` 单独判成功；用固定 sleep 代替进程消失确认；把 PID 复用当存活 |
| 证据字段 | `jobIdentity.proven`、`fingerprintExpected==fingerprintObserved`、`jobPidsBeforeCount>=1`、`jobPidsAfterCount==0`、`jobEmptyObserved=true`、`perPidGone[]` 全 `gone=true` |
| **验证状态** | **VERIFIED**（WD-02：5/5 gone；WD-03：10/10 gone） |

**关键前置约束（本轮实测）**：Job 在**最后一个句柄关闭时即销毁**。
因此「Watchdog 在 Main 死后才去打开 Job」是**不可行**的（实测 `win32=2 ERROR_FILE_NOT_FOUND`）。
**Watchdog 必须在 Main 存活期间就持有句柄**，否则 Main 一死，Job 已不存在，Worker 全部成为孤儿。

---

## 3. Watchdog 崩溃

| 项 | 内容 |
|---|---|
| 触发 | Watchdog 进程被杀或异常退出 |
| 期望行为 | ① 系统**没有**兜底回收能力，必须**如实**表现为“保证丧失”；② 状态文件中不得出现成功类终态；③ 复核器必须判 `LOST`，**不得**因“没有 verdict 文件”而判 PASS |
| 禁止行为 | 把“Watchdog 没写 verdict”解释为“没发现问题”；把 Worker 存活解释为“正常” |
| 证据字段 | `*.watchdog-verdict.json` **不存在**；`survivorsAfter` 非空 |
| **验证状态** | **VERIFIED**（WD-08：`survivors=2`） |

**设计缺口（如实标注）**：本轮**没有**实现“Watchdog 重启后接管”。WD-08 只证明了“死了就没了”，没有证明“重启能恢复保证”。

---

## 4. Worker 异常退出

| 项 | 内容 |
|---|---|
| 触发 | 单个 Worker 在 Main 仍存活时退出 |
| 期望行为 | ① Job 成员数减少，Main 无需处理；② **不得**因此触发回收；③ 若 Worker 是最后一个成员，Job 仍存在（Main 持句柄），只是为空 |
| 禁止行为 | 把 Worker 退出误判为 Main 失效；对空 Job 调用 `TerminateJobObject` 并算作回收 |
| **验证状态** | **NOT_VERIFIED**（本轮未单独构造该用例） |

**说明**：WD-01 的短命 Worker 自然退出间接覆盖了“Worker 先于 Main 退出”的子情形，但**没有独立用例**，故不记为已验证。

---

## 5. Watchdog 重启或重复触发

| 项 | 内容 |
|---|---|
| 触发 | 同一 Job 上有第二个 Watchdog 启动，或 Watchdog 重启 |
| 期望行为 | ① 后启动者同样能按名打开并用指纹证明身份；② 若前一个已完成回收，后启动者应观测到 Job 为空并**不得**再宣称一次成功回收；③ 重复 `TerminateJobObject` 必须是幂等的，不得产生错误 PASS |
| 禁止行为 | 第二个 Watchdog 因 Job 已被销毁而报“打开失败”却仍判 PASS；两次回收各记一次成功 |
| **验证状态** | **BY_DESIGN_ONLY**（本轮未实现去重，也未测试） |

**必须承认的实现缺口**：当前实现没有“回收已完成”的持久标记，第二个 Watchdog 的行为未被约束。

---

## 6. 进程残留

| 项 | 内容 |
|---|---|
| 触发 | 回收后仍有 PID 存活 |
| 期望行为 | ① 逐 PID 检出并列出；② 判 `FAIL`；③ 不得降级为“部分成功”；④ 不得只看 Job 列表（可能已空但进程逃逸） |
| 禁止行为 | 只查 Job 列表就判成功；忽略 `pidsStillAlive` 非空 |
| 证据字段 | `pidsStillAlive=[]`、`perPidGone[]` 全 `gone=true` |
| **验证状态** | **VERIFIED**（正向：WD-02/03 无残留；反向：WD-07 残留被拒） |

**已知逃逸路径（既有结论，本轮未改）**：WMI 创建的进程（`Invoke-CimMethod Win32_Process Create`）父进程是 `WmiPrvSE`，**既不在 Main 父子树，也不在 Main 的 Job 中**。因此若 Worker 用 WMI 派生进程，`TerminateJobObject` **收不到**。
**本轮 Worker 全部用 `CreateProcessW + CREATE_SUSPENDED + AssignProcessToJobObject` 启动，未使用 WMI，因此该缺口未被触发，但也未被验证。**

---

## 7. 证据写入中断

| 项 | 内容 |
|---|---|
| 触发 | 状态文件/verdict 写入过程中进程死亡 |
| 期望行为 | ① 状态文件采用「写 `.tmp` 再 `Move-Item -Force`」的替换写，读者不看到半截文档；② verdict 文件缺失时复核器判 `LOST`，不得判 PASS |
| 禁止行为 | 直接覆盖写导致半截 JSON；把解析失败静默当作“无问题” |
| 证据字段 | `Write-WdState` 使用 tmp+move；复核器 `Get-JsonOrNull` 失败返回 `$null` → 触发 LOST |
| **验证状态** | **PARTIAL**（机制已实现，未构造写入中断用例） |

---

## 8. Main 与 Watchdog 同时异常

| 项 | 内容 |
|---|---|
| 触发 | 两者在短时间内都消失 |
| 期望行为 | ① Job 随最后一个句柄销毁；② Worker 成为孤儿并**存活**；③ 系统必须如实表达为“保证完全丧失”；④ 不得有任何组件声称回收成功 |
| 禁止行为 | 任一组件在无证据时写 PASS |
| **验证状态** | **BY_DESIGN_ONLY**（WD-08 覆盖了“先杀 Watchdog 再杀 Main”的近似情形，`survivors=2`） |

---

## 9. 清理与恢复

| 项 | 内容 |
|---|---|
| 触发 | 用例/任务结束 |
| 期望行为 | ① 清理必须**验证**为空，不得只发 `Stop-Process` 就认为干净；② 清理范围按命令行模式匹配所有 `ping -n <任意>` 变体；③ 清理失败要显式记录，不得静默 |
| 禁止行为 | 只匹配单一字面量（本轮真实踩坑：只匹配 `ping -n 60`，而 worker 已改 `ping -n 600`，导致孤儿污染下一用例） |
| 证据字段 | `Clear-ProbeTreesVerified` 返回 `clean`；用例结束后外部探测计数 = 0 |
| **验证状态** | **VERIFIED**（本轮修复后残留 = 0） |

---

## 10. 任务状态与槽位释放

| 项 | 内容 |
|---|---|
| 触发 | 任务结束（成功或失败） |
| 期望行为 | ① 任务状态从“运行中”转为终态；② 占用的 Worker 槽位必须释放；③ 释放必须以“进程已消失”为依据，不得以“已发终止调用”为依据 |
| 禁止行为 | 以 `TerminateJobObject` 返回 True 作为槽位已释放的证明 |
| **验证状态** | **BY_DESIGN_ONLY**（本轮无槽位管理实现） |

---

## 11. 证据归档与独立复核

| 项 | 内容 |
|---|---|
| 触发 | 用例完成 |
| 期望行为 | ① 原始证据（状态、verdict、console、外部观测）逐用例独立目录保存；② 复核器只读原始证据，不复用被测组件的自述结论；③ 至少两个独立实现判定一致；④ **真正的独立 Reviewer** 需另行安排 |
| 禁止行为 | 只保留结论不保留原始字段；用被测组件自己的 verdict 当复核结果 |
| **验证状态** | **PARTIAL** |

**如实说明**：
- 已做到：原始证据逐字段保存；第一复核器 + 独立第二复核器 **8/8 一致**。
- **未做到**：真正的独立第三方 Reviewer。本会话无子代理能力（`unknown tool "subagent"`），双实现交叉复核**不能替代**独立 Reviewer。

---

## 12. 状态机定义（当前实现）

```text
CREATED             Main 已建 Job 并发布名字与指纹，Watchdog 尚未打开
  ├─ ATTACHED       （预留：旧版由 Watchdog 执行 assign/resume；当前 Main 自行 assign）
  ├─ RUNNING        Main 心跳中，Watchdog 观察
  │    ├─ SHUTDOWN_REQUESTED → CLOSED        正常关闭（不 kill）
  │    └─ （租约到期且 Main 不在） → RECLAIMED  回收
  ├─ FAILED         Watchdog 无法保证回收
  └─ LOST           Watchdog 自身消失（由复核器判定，非 Watchdog 自写）
```

**`LOST` 的特殊性**：它不是 Watchdog 写的状态，而是**复核器在缺少 verdict 文件时**给出的判定。这一点必须在任何上层编排中保留，否则“沉默”会被误读为“正常”。

---

## 13. 覆盖度矩阵

| 场景 | 定义 | 运行时验证 |
|---|---|---|
| Main 正常退出 | 有 | **VERIFIED** |
| Main 崩溃 | 有 | **VERIFIED**（同账户） |
| Watchdog 崩溃 | 有 | **VERIFIED**（证明保证丧失） |
| Worker 异常退出 | 有 | **NOT_VERIFIED** |
| Watchdog 重启/重复触发 | 有 | **NOT_VERIFIED**（未实现去重） |
| 进程残留 | 有 | **VERIFIED**（含负向） |
| 证据写入中断 | 有 | **PARTIAL** |
| Main+Watchdog 同时异常 | 有 | **BY_DESIGN_ONLY** |
| 清理与恢复 | 有 | **VERIFIED** |
| 任务状态与槽位释放 | 有 | **BY_DESIGN_ONLY**（无实现） |
| 证据归档与独立复核 | 有 | **PARTIAL**（缺真正独立 Reviewer） |

**覆盖度统计**：11 项中 `VERIFIED` 4 项、`PARTIAL` 2 项、`NOT_VERIFIED` 2 项、`BY_DESIGN_ONLY` 3 项。

> **结论：闭环定义已完成，运行时验证仅覆盖约 4/11。不得把“定义完成”表述为“闭环已验证”。**

---

## 14. 与 A0 / A1 / OS 隔离的关系

| 概念 | 关系 |
|---|---|
| `T-JOB-03`（本文件主体） | Main 崩溃后 Worker 树回收。**不依赖**账户隔离即可验证 |
| `A0` | 管理员权限下的跨账户启动探针。**独立门禁**，本轮未执行 |
| `A1` | 账户池 + 组 + `DSH-DATA` + ACL。**独立门禁**，本轮仅做只读预检 |
| OS 级隔离 | 依赖 A1 落地后的 ACL 实测。**未验证** |

**四者互不蕴含**：
`T-JOB-03 PASS` ≠ `A0 获批` ≠ `A1 获批` ≠ `OS 隔离 PASS`。
