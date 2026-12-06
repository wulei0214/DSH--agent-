# RUNTIME-53 A0 准备报告（只读准备，未执行任何管理员操作）

**性质：** 准备工作。**本轮未执行**任何管理员实测，**未创建/修改**账户、组、ACL、DATA_ROOT、凭据或全局安全配置。
**生成时间（UTC）：** 2026-12-05T09:26Z
**执行身份：** `desktop-v42jqb9\wu'lei`，`IsInRole(Administrator)=False`
**原始采集：** `evidence/20261205T075325Z/06_a0a1/a1-readonly-inventory.txt`

---

## 0. 一句话结论

> **A0 未通过（NOT EXECUTED），本轮只完成材料整理与前置条件确认。**
> A0 需要的管理员权限在当前会话不可用（`IsInRole(Administrator)=False`），且任务书 §6.1 明确禁止未经批准执行管理员实测。因此本轮把 A0 收敛为「可执行、可回滚、逐步有预期证据」的执行包，等待负责人单独批准。

---

## 1. A0 是什么（复述，避免与 A1 混淆）

| 项 | 内容 |
|---|---|
| A0 目的 | 用**一个临时标准账户**验证跨账户启动链路（CreateProcessWithLogonW / stdio / 句柄继承 / Job 归属），验证完立即删除 |
| A0 账户 | `dsh-probe`（1 个），**不进任何隔离组**、**不授予任何 ACL**、**不创建 DATA_ROOT** |
| A0 不验证 | 权限隔离、Reviewer 只读、常驻账户池——那些是 A1 |
| A0 批准 ≠ A1 批准 | 是。两者必须分别取得负责人批准 |
| 历史状态 | RUNTIME-45 曾宣告 A0 结项，但 RUNTIME-46/47/48 的复核把 T-CROSS-01 判为 INSUFFICIENT_EVIDENCE / NOT_VERIFIED，A0 至今**未真正结项** |

---

## 2. 本轮已确认可用的机制前提（来自既有轮次，本轮未复跑）

| 机制 | 既有结论 | 本轮是否复跑 |
|---|---|---|
| `CreateProcessWithLogonW` 可由**非提权**进程调用 | 可用（RUNTIME-25 已验证） | 否 |
| 账户不存在时的错误码 | `Win32 1326 ERROR_LOGON_FAILURE`（可区分「机制不通」与「缺账户」） | 否 |
| `CREATE_SUSPENDED` → `AssignProcessToJobObject` → `ResumeThread` | 正确顺序；先恢复后入 Job 会导致后代全部逃逸 | **是**（R53 主线两侧均用此顺序，实测 Job 内成员数 4~11，见 TASK-01/02 的 `launcher-verdict.json`） |
| `KILL_ON_JOB_CLOSE` | 本机实测**失效**，必须用 `TerminateJobObject` | 否（本轮未用该 flag） |
| Windows 用户 profile 删除 | PowerShell `Remove-Item -Recurse` 对 10 个 junction 报「拒绝访问」，必须 `cmd /c rd /s /q` | 否 |
| `UsrClass.dat` 持有 | 账户删除后 profile 目录本次启动内删不掉，须改名 `a0-stale-*` 移出命名空间 | 否 |

---

## 3. A0 执行前置条件（全部满足才可开工）

| # | 前置条件 | 当前状态 | 判定 |
|---|---|---|---|
| P1 | 负责人**单独书面批准** A0 管理员实测 | 未取得 | **未满足** |
| P2 | 执行会话具备管理员权限 | `IsInRole(Administrator)=False` | **未满足** |
| P3 | 探针账户名 `dsh-probe` 未被占用 | `dsh*` 账户数 = 0 | 满足 |
| P4 | 探针账户不进任何 DSH 隔离组 | `DSH*` 组数 = 0 | 满足（无组可进） |
| P5 | 探针不写 `F:\DSH`、不建 scratch | 脚本约束已存在 | 满足（脚本层） |
| P6 | 证据目录可写且不与既有证据冲突 | 本轮轮次目录可用 | 满足 |
| P7 | 维护窗口可用（删账户后需重启才能彻底清理 profile） | 未确认 | **未满足** |
| P8 | 回滚方案已复核 | 见 §5 | 满足 |

**结论：P1 / P2 / P7 未满足 → A0 不可执行。**

---

## 4. A0 执行步骤（获批后照此执行，每步带预期证据）

| 步骤 | 操作 | 预期证据 | 失败判据 |
|---|---|---|---|
| S1 | 记录开工基线（`git status`、HEAD、当前账户、`dsh*` 账户数） | `00_baseline/a0-baseline.txt` | 基线无法记录 |
| S2 | 创建 `dsh-probe`（`net user dsh-probe <随机密码> /add`），**不加组** | `net user dsh-probe` 输出 + SID | 账户已存在 / 创建失败 |
| S3 | 验证账户确实不在任何 DSH 组、未被授予任何 ACL | `whoami /groups` 对探针会话的输出 | 出现组成员身份 |
| S4 | 用 `CreateProcessWithLogonW` 启动 `cmd.exe /c echo`，检查 stdout 回读 | 探针进程 pid + `startUtc` + 输出文本 | 启动失败或 stdio 不通 |
| S5 | 用 `CREATE_SUSPENDED` 启动子进程 → 加入自建 Job → 恢复 → `TerminateJobObject` → 读 Job PID 列表 | Job 内 PID 列表前后对比（前非空、后为空） | 存在存活成员 |
| S6 | 验证 WMI 派生进程不在 Job 内的已知缺口（记录，不判 PASS） | `IsProcessInJob(wmi_child)` 结果 | —（预期为 False，属已知缺口） |
| S7 | 删除账户：`net user dsh-probe /delete` | 删除返回码 + `dsh*` 账户数 = 0 | 删除失败 |
| S8 | 清理 profile：优先 `cmd /c rd /s /q`，失败则改名 `a0-stale-*` | profile 目录数 = 0 或 遗留清单 | 留下未登记的目录 |
| S9 | 汇总判定（四态），写报告 | `A0 执行报告` + `SHA256SUMS` | 任一必填字段缺失 → INSUFFICIENT_EVIDENCE |

**硬约束（沿用既有结论）：**

- `-CleanupOnly` 必须在任何证据路径计算之前返回（否则会建时间戳目录）；
- 账户创建成功即置 `$accountCreated`，`try/finally` 强制清理；
- 清理不完整必须输出 `A0_FAIL` 且**绝不**打印 `A0_DONE`；
- 探针只跑 `cmd.exe` 的 `echo` / `ping` / `exit`，零文件写入，工作目录固定 `%SystemRoot%`。

---

## 5. 回滚方案

| 变更 | 回滚方式 | 回滚后验证 |
|---|---|---|
| 创建 `dsh-probe` 账户 | `net user dsh-probe /delete` | `dsh_account_count=0` |
| 探针 profile 目录 | `cmd /c rd /s /q "C:\Users\dsh-probe*"`；被 `UsrClass.dat` 占用则改名 `a0-stale-dsh-probe` 并登记，重启后清 | profile 目录不再以 `dsh-probe` 名义存在 |
| 自建 Job Object | 句柄关闭即销毁（具名 Job 随最后句柄消失，已实测） | `OpenJobObjectW` 返回 `win32=2` |
| 探针进程 | `TerminateJobObject` / `TerminateProcess` | Job PID 列表为空 |
| **未发生**的变更 | 本轮未创建组、未改 ACL、未建 DATA_ROOT、未动凭据 → 无需回滚 | — |

**不可逆风险（已登记）：** 若 S2 创建账户后 S7 因故失败，会在 `%USERPROFILE%` 留下 `dsh-probe` profile，且本次启动内无法删除（`UsrClass.dat` 占用），须排入维护窗口。这是 A0 唯一已知的不可完全即时回滚点。

---

## 6. 需要负责人批准的操作清单

| # | 操作 | 影响面 | 是否可回滚 | 批准状态 |
|---|---|---|---|---|
| A0-1 | 以管理员身份创建临时标准账户 `dsh-probe` | 本机账户库 +1 | 可（删除） | **待批准** |
| A0-2 | 用该账户启动受限探针进程（仅 `echo`/`ping`/`exit`，工作目录 `%SystemRoot%`） | 无文件写入 | 可（终止进程） | **待批准** |
| A0-3 | 删除 `dsh-probe` 并清理 profile | 账户库 -1 | 删除本身不可逆，但目标就是清理 | **待批准** |
| A0-4 | 若 profile 清理失败，允许改名 `a0-stale-*` 并在下次重启后删除 | 文件系统 | 可 | **待批准** |

**A0-1 ~ A0-4 均未执行。** 需负责人逐项或整包批准。

---

## 7. 本轮边界自证

| 项 | 值 |
|---|---|
| 创建/删除 Windows 账户 | **0** |
| 创建/删除 Windows 组 | **0** |
| 修改 ACL / DACL / SACL | **0** |
| 创建 `F:\DSH\DSH-DATA` | **否** |
| 读取或修改凭据内容 | **0**（仅 `Test-Path` 判断文件是否存在） |
| 安装服务/插件、改全局安全配置 | **0** |
| 真实跨账户 Worker | **0** |
| 执行 A0 管理员实测 | **未执行** |

---

## 8. 判定

| 项目 | 判定 |
|---|---|
| A0 材料整理 | **完成** |
| A0 前置条件 | **P1/P2/P7 未满足** |
| A0 实测 | **NOT EXECUTED**（禁止在未批准下执行） |
| A0 是否通过 | **否**——准备完成 ≠ A0 通过 |
