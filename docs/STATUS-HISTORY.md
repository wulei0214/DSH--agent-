# README 历史状态归档（RUNTIME-49 修订记录）

> 本文件保存 README 原先的「当前状态」全文（2026-12-04 13:50 之前的版本）与历次修订记录。
> README 顶部已收敛为不超过 10 行的当前状态；历史过程与**已撤回结论**保留在此，仅作记录。
> 归档不改写任何历史报告与证据文件；被撤回的结论在此仍可见，但**不得**被当作当前有效结论引用。

## RUNTIME-49 状态变更（2026-12-04 17:20）

| 项目 | R49 前 | R49 后 | 限定 |
|---|---|---|---|
| `T-JOB-03` | BLOCKED | **PASS（限定范围）** | 同账户、单机、`cmd/ping` Worker |
| RUNTIME-49 | 未开始 | 已完成 | 6 份报告 + 5 类证据 |
| `A0` | 未结项 | **未结项**（未执行） | — |
| `A1` | 未批准 | **未批准**（预检 0/7） | — |
| OS 隔离 | 未验收 | **未验收** | — |

**R49 关键事实**（详情见 `runtime-001/07_identity/RUNTIME-49_*.md`）：

- **WD-02 根因是三缺陷叠加**：RC-1 Watchdog 自建匿名 Job 导致按名打开分支恒不执行；RC-2 具名 Job 随最后句柄销毁（`win32=2`）；RC-3 PowerShell 嵌套 struct 链式赋值静默失效导致 Job 指纹写不进。
- **修复后 WD-02 由 FAIL → PASS**：`jobPidsBeforeCount` 0→5，事件序列 `job_created` → `job_opened, identity_proven`。
- **判据未放宽**：用修复前的复核器（未改一行）判定修复后的证据，WD-02 同样得到 `PASS`。
- **双实现交叉复核 8/8 一致**：新增 `r49-watchdog-recheck.ps1` 不复用第一复核器代码。
- **WD-05 期望值由 FAIL 改为 NOT_VERIFIED**（本轮唯一变更），属修正语义：该用例从「无 Job 对象」改为「有对象但注入失去控制」，两个状态都不是 PASS。已如实披露。
- **复核限制**：本会话无子代理能力（`unknown tool "subagent"`），**未获得**真正独立的第三方 Reviewer；双实现交叉复核不能替代异体复核。
- **本轮未执行**：A0、A1、账户/组创建、任何 ACL 变更、`DSH-DATA` 创建、凭据读写、真实模型请求。

## 已撤回结论清单（不得作为当前结论引用）

| 结论 | 曾出现于 | 撤回依据 | 现行口径 |
|---|---|---|---|
| A0 通过（10/10 PASS） | RUNTIME-45 §1/§2/§6 | RUNTIME-46 重判 + RUNTIME-47/RUNTIME-48 严格判据 | **A0 未结项** |
| A0-CLEANUP PASS（174143Z） | RUNTIME-37 早期记录 | RUNTIME-46 重判（profileRemoved=false） | **FAIL/INSUFFICIENT** |
| `1326` 可证明跨账户启动成功 | 早期 A0 讨论 | RUNTIME-46 §1 | `1326` 只证明 API 可达 |
| read-only 档位可作 Reviewer 安全边界 | RUNTIME-001 早期 | 实测同账户可读 Main 凭据 | **不成立**，需独立账户 + DACL |

## 原「当前状态」全文（归档）


### 规范文本线

- **V1.3.4 候选稿**：`SUBMITTED`。已按负责人 D6 指令完成 N01–N15 重新定性与 10 项定向文本修改（§3.9、§3.9.1、§3.9.3、§5.3.1、§5.3.4、§8.7.1、§8.8.3、§10.1、§10.2、§11.3.1、G10–G12）。
- **V1.3.4 未获得 `SPEC_ACCEPTED`，未冻结**：A/B/C 定向 clean-room 复验仍发现 **18 条开放 `TEXT_DEFECT`**（7 条 N 项残留：N02×3、N06、N08、N10、N11；11 条新发现 R01–R11）。按 M.5，只要仍有未关闭的 `TEXT_DEFECT` 就不得通过。
- **停止条件已触发**：已停止冻结判定，未自行宣布通过；D1 未提交。
- **D6 已执行，D7 待裁定**：D7 选项为「V1.3.5 第三批补丁 / 逐条书面接受风险 / 暂缓冻结」。

### 环境准入线（DSH-ENV-ACCEPT-001，2026-12-03 21:15）

- **整体结论：`NOT READY`**——不具备真实业务写入型多 Agent 的受控试运行条件。
- **能编排，但不能安全编排**：实测 `workflow` 可真实并发派发 2 个子 Agent（`turn/start` 差 14 ms、生命周期重叠 29.5 s、结果完整回收），但子 Agent 继承 Main 的 `danger-full-access` + `approval=never`（`source=delegation`），同 cwd、同工具集、同 ACL——**没有隔离**。
- 环境门禁（该轮）：ENV-G1 `FAIL`、ENV-G2 `BLOCKED`、ENV-G3 `BLOCKED`、ENV-G4 `PASS`、ENV-G5 `BLOCKED`、ENV-G6 `FAIL`、ENV-G7 `PASS（保留）`、ENV-G8 `NOT_AUTHORIZED`。
- **审批包待裁定**：15 项（AP-01…AP-15），推荐最小组合 `AP-15 + AP-01/02/03`。

### 运行时整改线（DSH-RUNTIME-001，2026-12-03 22:45）

- **关键突破**：`read-only` 沙箱**不需要 ACL grant** 即可生效，因此本机可用；`workspace-write` 需要 `grantWrite`（含完整性标签），本机缺 `SeSecurityPrivilege`，报 Win32 5，完全不可用。
- **已实现并验证**：独立受限进程 Worker/Reviewer 通道（`--permission-mode` + 独立 cwd + 隔离 HOME + 超时 + 前后 SHA256 快照 + 执行器驱动生命周期台账）。
- **门禁变化**：ENV-G1 `FAIL → PARTIAL`、ENV-G5 `BLOCKED → PARTIAL`、ENV-G6 `FAIL → PASS（2 保留）`；ENV-G2/G3 仍 `BLOCKED`，ENV-G8 仍 `NOT_AUTHORIZED`。
- **可安全使用**：只读 Worker / 独立 Reviewer，无需任何系统变更。
- **仍 BLOCKED**：可写 Worker 的「只写自己目录」（需管理员，见 `runtime-001/06_gate/RUNTIME-09_系统级变更审批清单.md`）。

### 运行时整改第二阶段（V1.1 指令，2026-12-03 23:40）

- **超时终止缺陷已修复**：弃用 `Process.Kill($true)`（PS 5.1 无此重载），改用 `taskkill /T /F /PID`。实测终止 4 个进程（含 3 个子进程），60 秒观察窗口 12 次采样无残留、无超时后写入。
- **生命周期台账已整改**：改为事件溯源（执行器在事件发生时写 `lifecycle-events.jsonl`），`REVIEWING` 只能由真实 Reviewer 的 `started` 事件触发；`processId` / `startedUtc` / `endedUtc` 均为真实 DSH 进程证据；非法转换与重复登记一律拒绝并写 `VIOLATION_*` 审计行。
- **R-AP-03（一次性 ACL）判定不可行**：`grantWrite` 需在同一次 `SetNamedSecurityInfoW` 中写 DACL **和 SACL（Low 完整性标签）**，而写/读 SACL 均需 `SeSecurityPrivilege`，当前账户没有（`Get-Acl -Audit` 与 `icacls /setintegritylevel` 均被拒）。即使一次性预置 ACL 也无法绕开运行时读 SACL。
- **推荐路线 C：独立 Windows 标准账户 + 目录 DACL** —— 绕开完整性标签，无需常驻高权限进程，隔离强度更高。
- **DATA_ROOT 预检通过但未创建**：目标 `F:\DSH\DSH-DATA` 不存在、F 盘可用 470.9 GB、无冲突、D 盘未使用。因权限路线未定，未创建目录（否则会继承 `Authenticated Users: Modify`，变成人尽可写的正式数据区）。
- 本仓库内容仅为文本与治理记录，不含任何环境整改、插件安装或真实业务代码。

### 路线 C 独立身份隔离设计（DSH-RUNTIME-002，2026-12-03 23:55）

- **结论：路线 C 可行（FEASIBLE，含 3 个前置条件）**，不放弃。
- **前置条件 1 — 必须改父目录 ACL**：`F:\` 根对 `Authenticated Users` 授予 `SDGXGWGR`（含 DELETE + GENERIC_WRITE）并向下继承，因此**任何新建标准账户自动获得 `F:\DSH` 全树 Modify**。最小改法是给 `F:\DSH` 加一条 `DSH-ISOLATED:(OI)(CI)(F)` Deny ACE（**A4 定稿：含读禁止**），**不需要管理员**（当前用户是属主，隐含 WRITE_DAC）。
- **前置条件 2 — 必须同时封堵 DSH 安装目录**（本轮新发现）：`DeepSeek Harness.exe` 与 `app.asar` 对 AU 可写且无 deny ACE → Worker 可篡改 DSH，下次 Main 启动即以 Main 身份执行。这是真实的提权通道。
- **前置条件 3 — 必须放弃单一 `dsh-worker` 账户**：同 SID 的进程在 DACL 看来无法区分，cwd / HOME / Session / 进程不同都不能替代独立安全身份。采用槽位账户池（**首期 `dsh-worker-1`、`dsh-worker-2` + `dsh-reviewer`，共 3 账户**；`-3/4` 为未批准的扩容方案）。
- **模型选型**：模型 A（独立标准账户）+ Job Object 进程回收；AppContainer 虽可导出 API 且 Win11 22631 支持 LPAC，但 DSH（Electron + asar）能否在容器内运行**未验证**，列为备选。
- **启动方式**：`CreateProcessWithLogonW`（advapi32 已导出），凭据用 `CredWrite`，不进命令行/环境变量/日志。
- **确认已隔离**：`C:\Users\wu'lei` 及其 `.dsh`（含 `.credentials.yaml`、`sessions`）为 protected ACL，仅 SYSTEM/Administrators/本人可访问 → Worker 拿不到 Main 凭据。
- **残余风险**：`F:\` 根仍可被 Worker 建目录/删文件（建议接受并记录）；Worker 仍可**读** `F:\DSH`（Deny 只挡 W/D，是否连读也禁需裁定）；`C:\Windows\Temp` 与其他盘符未验证。
- **本轮零变更**：未创建账户/组、未改任何 ACL（`F:\DSH`、`F:\DeepSeek Harness`、`F:\` 的 deny_count 均为 0）、未创建 DATA_ROOT、未写凭据、未执行任何 T01–T31 测试。

#### 验证器判定闭环与重跑准备（2026-12-04 13:26，基线 `c19fefe`）

- **判定逻辑抽出为共享纯函数** `impl/r46-judge.ps1`：重判器与反例测试走**同一条代码路径**，反例断言的是最终 verdict 而非源码关键词。
- **R47-01 T-JOB-02**：PASS 需八项同时成立（`assignOk`/`resumeOk`/`terminateJobOk`/`ownerIsProbe`/`jobPidListOk`/`jobPidsBefore` 非空/`jobPidsAfter` 空/`pidsStillAliveAfterKill` 空）；字段存在**不再**等同于值正确；四态区分 INSUFFICIENT / NOT_VERIFIED / FAIL / PASS。
- **R47-02 A0-CLEANUP**：PASS 需六项字段齐全且 `accountDeleted=true`、`profileDirsLeft=0`、`failedDirs`/`deferred`/`remainingDirs` 全空；**延迟清理判 `DEFERRED`，绝不当 PASS**；字段缺失时仍报告 `disqualifiers`。
- **R47-03 反例测试 21/21 PASS**（覆盖任务书 12 项 + 9 项加固），证据 `evidence/a0-r47/`。
- **R47-04 执行器复核**：静态 32 项 + 行为 6 项全 PASS；**负向自检**（反转断言）证明校验器可被证伪（`allPassed=False`、exit 1）。
- **修复一处真实缺陷**：复核脚本 `-not @(...)` 对单元素数组是单值运算，导致汇总恒为 PASS；已改按 `Count` 判定。
- **历史证据终判**：`T-CROSS-01` = INSUFFICIENT/NOT_VERIFIED；`T-STDIO-01/02`、`T-JOB-01`(第一轮) = **FAIL**（`owner=null` 已记录即"已观测不满足"）；`T-JOB-02` = INSUFFICIENT；`A0-CLEANUP` = INSUFFICIENT（缺字段，且 `profileDirsLeft>0` 已排除 PASS）。**A0 仍未结项**。
- **A0 已具备重跑条件**；`T-JOB-03` 仍 **BLOCKED**；A1 仍**未获批准**。
- **R47 测试 PASS ≠ A0 实测 PASS**：A0 结论只能来自管理员实际运行产生的 `results.jsonl`。

#### A0 结项结论撤回 + v10 判据修复（2026-12-04 13:12，基线 `876f3f6`）

- **⛔ A0「通过」结论已撤回**：按 R46 新判据重判三轮历史证据，`T-CROSS-01`（`WAIT_TIMEOUT`、`259=STILL_ACTIVE`）、`T-STDIO-01/02`（`owner=null`）、`T-JOB-02`（仅数 `cmd.exe`、无 Job PID 列表）**均不满足 PASS**。A0 **未结项**，须用 v10 重跑。
- **R46-01**：`T-CROSS-01` PASS 需同时满足「启动成功 + owner=dsh-probe + `WAIT_OBJECT_0` + 退出码可读且为 0」；超时记 `NOT VERIFIED` 并主动收尾；**`259` 永不作为退出码**；等待预算提升至 180 s（覆盖首次 profile 创建）。
- **R46-02**：`T-STDIO-01/02` PASS 需「标记 + 存活期采集的 owner=dsh-probe + 正常退出 + 退出码 0」；探针命令改为 `echo <MARKER> & ping -n 5 ... > nul` 以存活数秒，使属主可观测（`owner=null` 时**绝不 PASS**）。
- **R46-03**：`T-JOB-02` 改用 `QueryInformationJobObject(JobObjectBasicProcessIdList)` 读取 Job PID 列表，替代「按镜像名数 `cmd.exe`」与「固定 sleep」；并校验 `ResumeThread` 返回值、终止后逐个确认 PID 消失；列表不可读 → `NOT VERIFIED`。
- **R46-04**：**删除 `-KeepAccount`** 及其全部分支，`finally` 中清理不可绕过。
- **R46-05**：`r46-verify.ps1` **只读**重判历史证据（未修改任何原件），14 项断言全 PASS。
- **脚本 v10**：49,918 B / **`77A004AD…6B54`**；`r46-verify.ps1` 13,599 B / `758CEF0A…6798`。
- **A1 材料转为 `DRAFT - 不具备提交条件`**（RUNTIME-38 §8）。`T-JOB-03` 仍 **BLOCKED**。

#### A0 正式结项 + v9 三态语义（2026-12-04 12:58，基线 `a8005b1`）

- **A0 = 通过（机制可用）**：三轮功能测试全部 **10/10 PASS**（`20261204T043633Z`、`20261204T044120Z`、`20261204T045503Z`）；跨账户启动、`LOGON_WITH_PROFILE`、stdio 两条路径、Job 入组与三层树回收、PID 三元组均实测通过。
- **清理闭环已拿到证据**：重启后 `-CleanupOnly` 用 `Win32_UserProfile` 一次删掉 **2/2** → `RESULT=CLEANED`、`profiles_after=0`、`FS_WRITES=none`。**证明清理代码正确，只是必须跨越一次重启**。
- **根因定性**：探针登录后 `UsrClass.dat`（`HKU\<SID>_Classes`）被 Windows 持有至下次启动，同一次运行内不可能删除。这是 Windows profile 固有行为，非脚本缺陷、非权限问题。
- **v9 三态语义**：新增 `Test-ProfileOsLocked` 分类器（单元测试 5/5 PASS），把共享冲突判为 **DEFERRED**、其它判为 **FAIL**；`A0-CLEANUP` 变为 `PASS`/`DEFERRED`/`FAIL`；末行为 `A0_DONE`(exit 0) / `A0_PARTIAL`(exit 7) / `A0_FAIL`(exit 6)，**延迟绝不冒充成功**。
- **两阶段验收**：一次性阶段跑 A0（10 项 PASS + 账户删除）；维护阶段重启后 `-CleanupOnly`（`profiles_after=0`）。
- **A0 通过 ≠ OS 级隔离成立 ≠ A1 获批准**；`T-JOB-03`（Main 崩溃回收）仍 **BLOCKED**。
- **脚本 v9**：44,166 B / **`19A1417E…A8B2`**；契约验证 3/3 PASS。

#### 清理失败真实原因确认 + v8 兜底（2026-12-04 12:50，基线 `9d8fa81`）

- **真实原因不是权限**：提权运行已确认 ACL 侧无阻碍（`Administrators:FullControl`、无 Deny、owner 为本用户），失败是 **`UsrClass.dat` 被系统进程占用**（错误原文：`文件"UsrClass.dat"正由另一进程使用`）。`Win32_UserProfile.Delete()` 同样返回「另一个程序正在使用此文件」。
- **机理**：`UsrClass.dat` 是每用户 class hive（`HKU\<SID>_Classes`）；账户删除后 Windows 仍持有它直到**下次启动**，因此本启动内无法删除该 profile。
- **v8 兜底**：全部策略失败后把目录**改名**为 `a0-stale-<UTC戳>-<原名>`，移出 `dsh-probe*` 命名空间（后续运行不再产生 `.000/.001`，重启后可直接删）；新增 `DEFERRED_TO_REBOOT`（exit 7）与 `A0_PARTIAL`（exit 7），**不打印 `A0_DONE`**。
- **两轮 A0 功能结论已复现**：`20261204T043633Z` 与 `20261204T044120Z` 均 10/10 PASS；清理闭环是唯一待办。
- **对 A1 的设计约束（重要）**：Windows 上「每任务建临时账户、用完即删」必然留下被占用 profile → A1 应采用**常驻账户池**，只删任务目录，账户/profile 删除安排在维护窗口或重启前。
- **脚本 v8**：43,433 B / **`0F6678A2…F2FA`**；契约验证三项 PASS。

#### A0 正常模式首轮全通 + 清理缺口修复 v6（2026-12-04 12:40，基线 `fe0bb3e`）

- **A0 首轮 10 项功能测试全部 PASS**（证据 `runtime-001/evidence/a0-probe/20261204T043633Z/`）：跨账户启动 `owner=…\dsh-probe`、`LOGON_WITH_PROFILE` 生效、stdio 两条路（`ProcessStartInfo` 凭据重载 / `CreatePipe`+`STARTF_USESTDHANDLES`）均捕获标记、Job 入组与三层树回收干净（2→0）、PID 三元组可采。
- **`A0-CLEANUP` FAIL**：账户已删，但 `C:\Users\dsh-probe` 删不掉。根因是 **`LOGON_WITH_PROFILE` 加载的 `NTUSER.DAT` hive 仍挂载**（`HKU\<SID>` 存在），`rd`/`icacls`/`Remove-Item` 全部失败——不是权限问题，是文件被注册表占用。
- **v6 修复**：新增 `Remove-ProbeProfilesViaCim`，先走 `Win32_UserProfile` → `Remove-CimInstance`（该 API 先卸载 hive 再删目录并清 `ProfileList`）；清理改为 CIM→rd→takeown+icacls 三段式、最多 3 轮重试。
- **两处数据质量修正**：`T-CROSS-01` 不再把 `259`(STILL_ACTIVE) 当退出码，改记 `waitResult/rawExitCode/exitObserved`；`T-STDIO-01/02`、`T-JOB-01` 的属主改为**进程存活时采集**（原来查询太晚导致 `owner=null` 被误读为属主不对）。
- **脚本 v6**：38,302 B / **`667AE285…F3F3`**；三套验证全 PASS。
- **口径纪律**：A0 通过 = 跨账户机制可用，**不等于** OS 级隔离成立；A0 通过**不等于** A1 获批准；`T-JOB-03`（Main 崩溃回收）仍 **BLOCKED**。

#### 残留 profile 清理与 junction 根因修复 v5（2026-12-04 12:35，基线 `88fdf8d`）

- **入口**：`runtime-001/07_identity/RUNTIME-41_残留profile清理与junction根因修复.md`。
- **根因**：Windows 新 profile 内含 **10 个 junction**（`Application Data`、`Cookies`、`Local Settings`、`My Documents`、`NetHood`、`PrintHood`、`Recent`、`SendTo`、`Templates`、`「开始」菜单`），**PowerShell 5.1 的 `Remove-Item -Recurse` 删不掉**（属主+完全控制也报拒绝访问）——这才是此前每轮 `profileRemoved=false` 的真正原因，**与是否提权无关**。改用 `cmd /c rd /s /q`。
- **第二个缺陷**：Windows 在基础 profile 名被占用时会生成 `dsh-probe.<MACHINE>`、`.000`、`.001`；v4 只清理 `C:\Users\dsh-probe` 一个名字，重复运行必留垃圾。v5 用 `dsh-probe*` 通配全部清理。
- **已清理**：`C:\Users\dsh-probe`（先核实为 120 项空骨架、无用户数据，再删除）。
- **仍需管理员**：`dsh-probe.DESKTOP-V42JQB9`、`.000`、`.001` 三个目录属主为已删 SID，非提权无法读取或删除。
- **脚本 v5**：34,475 B / **`EE4343BE…7C5D`**；三套验证全 PASS。
- **口径修正**：`reason=` 严格区分「账户不存在但 profile 残留」，不再笼统称需要管理员删账户。

#### A0 执行包定向修复 v4（2026-12-04 02:05，基线 `448684a`）

- **唯一入口**：`runtime-001/07_identity/RUNTIME-40_A0执行包定向修复报告.md`。
- **发现 v3 遗留真实账户**：01:46 那次运行在 `A0-SETUP` 后中断，**未清理**，导致 `dsh-probe`（SID `…-1011`，Enabled）与 `C:\Users\dsh-probe` 至今存在；01:47 与 01:54 两次运行因「已存在」被拒绝且同样未清理。**这正是 TASK-03 要修的缺陷。**
- **TASK-01**：`-CleanupOnly` 上移至证据路径之前，**不建时间戳目录、不建 EvidenceRoot、不写任何文件**；实测 `CleanupOnlyVerification=PASS`（added=0 removed=0 changed=0 new_top_level=0）。
- **TASK-02**：`T-STDIO-01` 改为 `ProcessStartInfo.UserName/Password/Domain` + `Redirect*` + `Process.Start($psi)`，重定向**真正生效**；运行时拒绝则记 `UNSUPPORTED`，不得再表述为「.NET 不支持重定向」。同账户逻辑 `STDIO-01-LOGIC` / `STDIO-02-LOGIC` 均 PASS；跨账户仍 UNVERIFIED。
- **TASK-03**：账户创建成功即置 `$accountCreated`，测试体整体 `try/finally` 强制清理；清理失败输出 `A0_FAIL=cleanup_incomplete` + 恢复步骤 + `exit 6`，**不打印 A0_DONE**；已存在账户也先清理再退出。
- **验证脚本三件套**（均 PASS）：`a0-cleanuponly-verify.ps1`（文件系统中立性）、`a0-stdio-logic-verify.ps1`（stdio 机制逻辑）、`a0-cleanup-unit-verify.ps1`（清理契约 + 控制流静态断言）。
- **脚本身份**：`impl/a0-probe-run.ps1` **31,071 B** / **`7004C225…0E28`**；Parser OK、P/Invoke OK；常规测试项 **10**（`Add-Result` id 共 12，含两个条件分支项）。
- **执行前必做**：先以管理员运行 `.\a0-probe-run.ps1 -CleanupOnly` 清理残留账户，再跑正常模式。

#### A0 安全修正与执行包（2026-12-04 01:52，基线 `085e1a7`）

- **唯一入口**：`runtime-001/07_identity/RUNTIME-39_A0执行包与安全修正.md`。
- **移除越界写入**：删除 `T-INHERIT-01`（原会在 `F:\DSH` 树内写 `inherit-probe.txt`）；**删除 scratch 目录**，探针工作目录改为 `%SystemRoot%`；5 条探针命令全部零文件写入（仅 stdout / `> nul`）。
- **T-JOB-02 改为挂起模式**：`CREATE_SUSPENDED` → `AssignProcessToJobObject` → `ResumeThread`；否则先跑后入 Job 会有子进程逃逸（已由 `R4-JOB-LATE-ASSIGN` 反证）。
- **新增 `-CleanupOnly`**：中断后可重复执行的账户+profile 清理入口，非提权时报 `A0_CLEANUP_ONLY=NOT_ELEVATED` 并 `exit 3`。
- **脚本身份**：`runtime-001/impl/a0-probe-run.ps1` 25,499 B / `398743E1…3741`；测试项 10 个；PARSE OK、P/Invoke 编译 OK。
- **证据分级**：同账户机制预演 5/5 PASS（`rehearsal-*`）；跨账户身份/stdio/Job/异常回收 **全部 UNVERIFIED**；`T-JOB-03` 因 `KILL_ON_JOB_CLOSE` 不可靠而 **BLOCKED**。
- **判读纪律**：`1326` 只证明 API 可达，**不等于**跨账户启动成功；`win32=3` 是脚本路径缺陷，**不等于** Windows 拒绝。
- **本轮未执行 A0**：未建账户、未改 ACL、未提权、未启动 dsh。

#### A0 实跑结果与根因修复（2026-12-04 01:41，基线 `998df5c`）

- **A0 已真实执行**（`evidence/a0-probe/20261203T174143Z`）：探针 SID `…-1010`、`groups=[]`（未入任何隔离组）、`A0-SETUP=PASS`、`A0-CLEANUP=PASS`（账户已删）。
- **但全部启动类测试失败于 `win32=3`（ERROR_PATH_NOT_FOUND）** —— **是脚本缺陷，不是 Windows 拒绝**：`CreateProcessWithLogonW` **不使用 PATH 搜索**，传部分名 `cmd.exe` 只会按「当前驱动器+当前目录」补全，登录成功后即报路径不存在。
- **决定性对照**：机制预演用**不存在账户**+部分名 → `win32=1326`（登录先失败，路径未解析）；A0 实跑用**真实账户**+部分名 → `win32=3`（登录成功，随后路径失败）。
- **已修复（v2）**：`lpApplicationName` 与命令行首 token 均改为 `$env:ComSpec` 全路径；`T-STDIO-01/02` 同步；`Process.Start` 空对象守卫；`A0-CLEANUP` 增加 `takeown`+`icacls` 后再删 profile。
- **副作用为零**：`scratch\` 为空、无残留探针进程、未建组/DATA_ROOT、未改任何 ACL、未触碰现有项目。
- **残留**：`C:\Users\dsh-probe` 仍在（原清理未先夺属主），需管理员单独清理。
- **结论**：**A0 仍 BLOCKED（脚本已修，待重跑）**；未取得任何跨账户有效验证结果，且**不得**把 `win32=3` 当作 Windows 拒绝的证据。

#### A0 执行（2026-12-04 01:40，基线 `1d203df`）

- **A0 = 已执行，功能 10/10 PASS（两轮复现）**：`evidence/a0-probe/20261203T174143Z`（首轮，`win32=3` 脚本缺陷）、`20261204T043633Z` 与 `20261204T044120Z`（两轮全通）。跨账户启动、`LOGON_WITH_PROFILE`、跨账户 stdio（`ProcessStartInfo` 与 `CreatePipe` 两条路径）、跨账户 Job、PID 三元组全部实测通过。**唯一未闭环**：`A0-CLEANUP` 因 `UsrClass.dat` 在账户删除后仍被 Windows 持有至下次启动，profile 目录本启动内不可删。**A0 通过 ≠ OS 级隔离成立 ≠ A1 获批准**。执行卡见 `runtime-001/07_identity/RUNTIME-44_重启后执行卡.md`。
- **机制预演 5/5 PASS**（同账户，非跨账户）：`R1` `CreateProcessWithLogonW` 调用链可达（不存在账户 → `win32=1326` ERROR_LOGON_FAILURE，证明机制通、只缺账户）；`R2` .NET 带凭据重载在凭据阶段即抛 `Win32Exception`；`R3` **挂起→入 Job→恢复→`TerminateJobObject`** 整树回收 `aliveAfter=0`；`R4` 反证「先恢复后入 Job」有 4 个子进程逃出 Job 存活；`R5` PID 三元组可在存活时采集。
- **一键 A0 脚本已就绪**：`runtime-001/impl/a0-probe-run.ps1` —— 在**管理员 PowerShell 5.1** 中运行即自动建账户→跑 T-CROSS/T-STDIO/T-JOB/T-REC/T-INHERIT→**自动禁用并删除账户**→留证；未提权时输出 `A0_ABORT=NOT_ELEVATED` 并 `exit 3`（已实测，不产生任何副作用）。
- **A1 审批材料已提交**：`runtime-001/07_identity/RUNTIME-38_A1审批材料.md` —— 对齐 `RUNTIME-34` 定稿：`DSH-ISOLATED` + `DSH-WORKERS` 两组 + **3 账户**（`dsh-worker-1`、`dsh-worker-2`、`dsh-reviewer`），一次性管理员操作约 10 秒。
- **边界**：A0 即使通过也**不等于隔离成立**（新标准账户继承 `F:\DSH` 的 `Authenticated Users: Modify`，A0 是受控测试身份）；`KILL_ON_JOB_CLOSE` 已证不可靠，机制③仍 UNVERIFIED。
- **本轮零系统变更**：未建账户/组、未改任何 ACL、未建 DATA_ROOT、未写凭据、无残留进程。

#### R3.2 审批前最后收敛（2026-12-04 02:25，基线 `3099cee`）

- **唯一入口**：`runtime-001/07_identity/RUNTIME-002-R3.2_最终报告.md`。
- **打破 A1 循环依赖**：新增 **A0** —— 1 个临时标准账户 `dsh-probe`（**不进任何隔离组、无任何 ACL 授权、不建 DATA_ROOT**），仅用于跨账户启动/stdio/句柄/Job 验证，完成后立即删除。四阶段：批 A0 → 执行验证 → 删账户+提请 A1 → 批 A1 后建组与账户。**A0 批准 ≠ A1 批准。**
- **Reviewer 权限统一**：`worktrees\` 根**不给 `dsh-reviewer` 任何 ACE**（已清除「根 RX」的矛盾表述）。原理：`SeChangeNotifyPrivilege` 绕过遍历检查 → **可达但不可枚举**。授权须带 `(OI)(CI)`（因 `PROTECTED_DACL` 下子文件不继承），撤权用 `/remove:g` 并三步校验。
- **Job 机制③统一**：§8 旧流程（Main 建 Job → WMI 看门狗 → Main assign）**已废止**（WMI 不支持句柄继承、Main 崩溃后归属不确定）。**三命题分开**：不在进程树（VERIFIED）／不在 Main Job（VERIFIED）／**能操作 Worker 的 Job（UNVERIFIED）**。新增 ③-b 分析（Main 持 Worker 全权句柄可 assign、看门狗同账户可 `OpenJobObject`）与 T-JOB-05~14。
- **项数统一**：文档改为「**以脚本实际输出为准**」，脚本自报 `TOTAL=` 并写 `evidence/conformance/last-run.json`。本轮 **`TOTAL=59 PASS=59 FAIL=0`**。
- **状态**：DESIGN_ACCEPTED_FOR_APPROVAL = YES / TEST_PLAN_COMPLETE = YES / CODE_FIXES_VERIFIED = YES / **ENVIRONMENT_VERIFIED = NO** / **IMPLEMENTATION_AUTHORIZED = NO** / **INDEPENDENT_SEMANTIC_REVIEW = BLOCKED**。
- **本轮唯一批准请求：A0。**

#### R3.1 定向纠错（2026-12-04 02:15，基线 `7e82894`）

- **唯一入口**：`runtime-001/07_identity/RUNTIME-002-R3.1_最终报告.md`。
- **C-08 掩码纠错**：`F:\DSH` 的 Deny 从误留的 `(OI)(CI)(W,D)` 改为 **`(OI)(CI)(F)`**（A4 禁读）。
- **备份时序定稿**：备份根为 `F:\DSH\DSH-DATA\governance\acl-backup`；顺序为 **只读检查 → P3 原子创建 → 校验 → 保存快照 → P1/P2 → P4**。备份必须在 P3 之后（路径依赖）、P1 之前（状态未改）。
- **首期账户规模统一**：`dsh-worker-1`、`dsh-worker-2`、`dsh-reviewer` **共 3 账户**，并发上限 2；`-3/4` 标为**未批准的扩容方案**。
- **B-11 心跳伪造修复**：心跳从 `tmp\worker-N\`（Worker 可写）迁至 **`logs\heartbeat\`**（Worker 无任何权限、为 `PROTECTED_DACL`），只由 Main 写，新增 T-HB-01~06。
- **P-B 实测升级**：`IsProcessInJob(wmi_child) = False` → WMI 进程**不在** Main 的 Job 中。双向含义：看门狗在 Main 强杀后可存活（有利）；Worker 用 WMI 也能逃出 Job（**B-9 确认为真实缺口**）。
- **机制定稿**：看门狗**自建 Job**（机制③），Worker 必须 `CREATE_SUSPENDED` 启动 → assign → resume。
- **一致性核验**：`Test-R3Conformance.ps1` 项数随检查项增减，**以脚本实际输出为准**；R3.1 结束时为 41 项全 PASS，R3.2 扩至 51 项。
- **状态**：DESIGN_ACCEPTED_FOR_APPROVAL = YES / TEST_PLAN_COMPLETE = YES / CODE_FIXES_VERIFIED = YES / **ENVIRONMENT_VERIFIED = NO** / **IMPLEMENTATION_AUTHORIZED = NO** / **INDEPENDENT_SEMANTIC_REVIEW = BLOCKED（provider + 读取隔离双重阻塞）**。

#### R3 定向收敛（2026-12-04 01:10，基线 `273fade`）

- **唯一入口**：`runtime-001/07_identity/RUNTIME-002-R3_最终收敛报告.md`。
- **P4 定稿**：`DSH-ISOLATED:(OI)(CI)(WD,AD,D)`——**必须带继承**。理由：`F:\` 的 AU 继承 ACE 含 `DELETE` 且为 `InheritOnly`，每个子对象自身带 `DELETE`，无继承 Deny 挡不住删除/重命名子对象。
- **A4 落地为 `(F)`**：`F:\DSH` 的 P1 用 `DSH-ISOLATED:(OI)(CI)(F)`，Worker 与 Reviewer **连读也拒绝**；新增 T32–T39 八项专项测试（全部 `NOT RUN`）。
- **执行顺序强制**：P3（原子创建受保护 `DSH-DATA`）→ P1/P2 → P4；`PROTECTED_DACL` 阻断 P4 继承，避免锁死工作区。
- **Main 崩溃回收**：新增 `RUNTIME-30_Worker生命周期保护与崩溃回收设计.md`（三层保护 + WMI 脱离树看门狗）；**B-3 保持 BLOCKED**，未真实验证不得标 PASS。
- **网络**：**当前没有任何强制网络隔离**，`baseURL`/环境变量/提示词均不构成隔离，五项必测全为 `UNVERIFIED`。
- **A1–A8 唯一清单**：A4 已裁定（禁止读取），A8 原则接受，其余 6 项全部 `PENDING`。**本轮不请求任何即时批准**。
- **一致性核验**：`runtime-001/impl/Test-R3Conformance.ps1`，21/21 PASS。
- **独立 LLM 审查 BLOCKED**：provider 故障 3 次（含最小提示词），语义级审查缺位；需负责人裁定以脚本核验替代或 provider 恢复后补审。
- **状态**：DESIGN_ACCEPTED_FOR_APPROVAL = YES（附条件）/ TEST_PLAN_COMPLETE = YES / CODE_FIXES_VERIFIED = YES / **ENVIRONMENT_VERIFIED = NO** / **IMPLEMENTATION_AUTHORIZED = NO**。

#### R2 定向修订（2026-12-04 00:40，基线 `2805f7e`）

- **唯一入口**：`runtime-001/07_identity/RUNTIME-002-R2_最终实施前报告.md`。
- **read-only 只防篡改、不防泄露（实测）**：同账户只读 Worker 可读 Main 的 `.credentials.yaml`、`profiles`、46 个 `sessions`、`storages` 与 `gov-fix\V1.3.4`。因此它**不能**充当 Reviewer 的安全边界。
- **P4 纠错**：R1 的「无继承 Deny」无法阻止删除 `F:\` 下子对象（子对象自身带 `DELETE`），必须改为 `DSH-ISOLATED:(OI)(CI)(WD,AD,D)`。
- **A4 落地**：Worker/Reviewer 对 `F:\DSH` 改为 Deny `(F)`（连读也禁），不再是开放选项。
- **`KILL_ON_JOB_CLOSE` 实测失效**，须改用 `TerminateJobObject`。
- **代码整改 6 项**（均有实测）：`PROTOCOL_ERROR` 不再记 COMPLETE、`attempt-N` 独立目录、`tree_kill` 统一回收、Reviewer 前置校验、PID 三元组防复用、移除 `--expose-internals`。
- **DSH_HOME 位置修正**：从 `logs\profiles` 改到 `tmp\worker-N\home\<TASK-ID>`（`logs` 对 Worker 不可写）。
- **Reviewer 授权可撤销**：新增授权/撤销机制与证据要求。
- **状态**：DESIGN COMPLETE / TEST PLAN COMPLETE / CODE FIXES VERIFIED / ENVIRONMENT VERIFIED = **NO** / IMPLEMENTATION AUTHORIZED = **NO**。

#### R1 定向修订（2026-12-03 23:50，基线 `b4e4114`）

- **Reviewer 保护补齐**：新增 `DSH-ISOLATED` 组（Worker **+ Reviewer**），父目录/安装目录/盘符根的 Deny 对象改为该组（首期 2 Worker + 1 Reviewer）。原设计 Reviewer 不在任何 Deny 组内 → 可写 `F:\DSH` 与 `F:\DeepSeek Harness`，属真实漏洞。
- **盘符根处理**：实测 `F:\`、`D:\`、`E:\` 三根 AU 掩码均为 `0x1301bf`（含 `FILE_WRITE_DATA`/`FILE_APPEND_DATA`/`DELETE`）。方案 P4（**R3 定稿**）：`DSH-ISOLATED:(OI)(CI)(WD,AD,D)`（**必须带继承**；无继承挡不住删子对象），`F:\` 需管理员。
- **DATA_ROOT 原子创建**：改用 `Directory.CreateDirectory(path, DirectorySecurity)`，**已实测** `protected=True`、AU ACE 数 0，消除「先建后改」的继承窗口。
- **槽位复用隔离**：槽位锁（`CreateNew` 互斥）+ 每任务独立 `DSH_HOME` + 任务结束清空 `tmp\worker-N\home`/`temp`，四项可验证释放条件。
- **凭据描述修正**：DPAPI 按**用户账户**隔离——`wu'lei` 名下任何进程无需提权即可 `CredRead`，其他用户（含全部 Worker/Reviewer）不可读。原文「只有管理员可解」是错的。
- **基线标记统一**：RUNTIME-20…24 原写 `7fee7b8`，实际基于 `b4e4114`，已全部更正并加「修订：R1」行。
- **新增测试**：T24–T31（Reviewer 父目录、盘符根、原子创建瞬间 ACL、槽位并发、跨任务污染、Reviewer 最小可见范围）。
- 本仓库内容仅为文本与治理记录，不含任何环境整改、插件安装或真实业务代码。

> 三条工作线**互不背书**：V1.3.4 未冻结不阻塞环境调查；环境 ENV-G4 `PASS` 不放行真实业务写入；RUNTIME-001 的只读隔离 PASS 也不等于可写隔离成立。

