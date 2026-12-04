# RUNTIME-45 A0 正式结项报告（含清理闭环证据）

> ## ⛔ 本报告结论已撤回（2026-12-04 13:12，RUNTIME-46）
>
> 按 `RUNTIME-46` 的更严格判据重判三轮历史证据，**本报告 §1/§2/§6 的「A0 通过」结论不成立**：
>
> | 测试 | 本报告原判 | RUNTIME-46 重判 |
> |---|---|---|
> | `T-CROSS-01` | PASS | **NOT_VERIFIED / INSUFFICIENT_EVIDENCE**（`WAIT_TIMEOUT`、`259=STILL_ACTIVE`） |
> | `T-STDIO-01` | PASS | **INSUFFICIENT_EVIDENCE**（`owner=null`） |
> | `T-STDIO-02` | PASS | **INSUFFICIENT_EVIDENCE**（`owner=null`） |
> | `T-JOB-02` | PASS | **INSUFFICIENT_EVIDENCE**（仅数 `cmd.exe`，无 Job PID 列表） |
>
> **A0 未结项**。必须用修复后的 v10 脚本（`77A004AD…6B54`）重跑一次，才可能取得合格证据。
> 本报告保留原文仅作历史记录，**不得**作为 A0 结项依据或 A1 审批依据。
>
> 仍成立的部分：`T-CROSS-02`（属主身份）、`T-CROSS-04`（句柄终止）、`T-JOB-01`（后两轮）、`T-REC-01`。
> 仍不成立：OS 级隔离、A1 批准、`T-JOB-03`（BLOCKED）。
>
> 详见 `RUNTIME-46_证据一致性修复报告.md`。

**任务编号**：`DSH-RUNTIME-002`
**基线**：`main@a8005b1`
**结项时间**：2026-12-04 12:58（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（本轮 Main 侧非提权；测试由负责人在管理员 PowerShell 5.1 执行）

---

## 1. 结项结论（一句话）

> ~~**A0 = 通过（机制可用），并附一条明确的运维前提：探针 profile 的删除必须跨越一次重启。**~~
> **（已撤回，见文首声明。现行口径：A0 未结项，待 v10 重跑。）**

| 维度 | 结论 |
|---|---|
| 跨账户进程启动 | ~~PASS~~ → **UNVERIFIED**（重判后无合格退出证据） |
| `LOGON_WITH_PROFILE` | **PASS** |
| 跨账户 stdio（两条路径） | ~~PASS~~ → **UNVERIFIED**（`owner=null`，不构成跨账户证据） |
| 跨账户 Job（入组 + 三层树回收） | 入组 ~~PASS~~ → 后两轮仍成立；**三层树回收 UNVERIFIED**（无 Job PID 列表） |
| PID 三元组采集 | **PASS** |
| 账户删除 | **PASS**（3 轮均 `accountDeleted=true`） |
| profile 目录删除 | **机制已验证，但需跨越重启**（见 §3） |

---

## 2. 三轮功能测试：全部 10/10 PASS

| 轮次 | 证据目录 | 结果 | 说明 |
|---|---|---|---|
| 第 1 轮 | `20261204T043633Z` | 10/10 PASS | 首次全通 |
| 第 2 轮 | `20261204T044120Z` | 10/10 PASS | 复现 |
| 第 3 轮 | `20261204T045503Z` | 10/10 PASS | 重启后再复现 |

三轮均实测到：

| 结论 | 关键字段 |
|---|---|
| 跨账户启动 | `T-CROSS-01.owner = DESKTOP-V42JQB9\dsh-probe` |
| `LOGON_WITH_PROFILE` | `T-CROSS-02.observedOwner == expectedOwner` |
| stdio 路径 A（.NET） | `T-STDIO-01.markerSeen=true`（`ProcessStartInfo.UserName/Password/Domain` + `Redirect*`） |
| stdio 路径 B（原生） | `T-STDIO-02.markerSeen=true`（`CreatePipe` + `STARTF_USESTDHANDLES`） |
| Job 入组 | `T-JOB-01.isInJob=true`、`waitAfterTerminate=0` |
| Job 三层树 | `T-JOB-02.probeCmdBefore=2 → probeCmdAfter=0` |
| PID 三元组 | `T-REC-01.identity` 含 pid + startUtc + owner |

### 2.1 必须同时声明的不成立项

| 不成立 | 说明 |
|---|---|
| ~~A0 通过 = OS 级隔离成立~~ | 探针账户未入任何隔离组、无任何 ACL 授权；新建标准账户仍继承 `F:\DSH` 的 `Authenticated Users:Modify` |
| ~~A0 通过 = A1 获批准~~ | A1 需单独审批（3 账户 + 2 组 + 五条常驻约束） |
| ~~A0 通过 = `KILL_ON_JOB_CLOSE` 可用~~ | 已实测不可靠；`T-JOB-03`（Main 崩溃回收）仍 **BLOCKED** |

---

## 3. 清理闭环：两阶段完成，机制已验证

### 3.1 现象（第 3 轮）

```text
A0_FAIL=cleanup_incomplete
account_left=False profile_dirs_left=1
  leftover_profile: C:\Users\dsh-probe
why : cim    | C:\Users\dsh-probe | Loaded=True ; 另一个程序正在使用此文件，进程无法访问。
why : folder | C:\Users\dsh-probe | ... Remove-Item: 文件"UsrClass.dat"正由另一进程使用 ...
why : folder | ... ; rename stale: 对路径"C:\Users\dsh-probe"的访问被拒绝。
```

### 3.2 重启后（同一份代码，`-CleanupOnly`）

```text
A0_CLEANUP_ONLY=1 account_before=False profiles_before=2 elevated=True
A0_CLEANUP_ONLY_DONE=1 account_after=False profiles_after=0 removed=2 failed=0
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9 [S-1-5-21-...-1013] [Win32_UserProfile]
  removed: C:\Users\dsh-probe [S-1-5-21-...-1012] [Win32_UserProfile]
A0_CLEANUP_ONLY_RESULT=CLEANED
A0_CLEANUP_ONLY_FS_WRITES=none
```

**这是本轮最重要的闭环证据**：

| 事实 | 意义 |
|---|---|
| 重启前 `Loaded=True`、删不掉 | 锁定来自 OS，不是权限 |
| 重启后 `Win32_UserProfile` 一次删掉 2/2 | **清理代码本身是对的** |
| 全程 `FS_WRITES=none` | CleanupOnly 不产生任何文件系统内容 |

### 3.3 结论

> **profile 清理机制已通过验证，但它必须跨越一次重启**：
> 探针登录后 `UsrClass.dat` 被 Windows 持有至下次启动，因此**同一次运行内不可能删除**。

这不是缺陷，是 Windows 用户 profile 的固有行为。A0 的设计因此明确为**两阶段验收**：

| 阶段 | 动作 | 判据 |
|---|---|---|
| 一次性阶段 | 跑 A0 | 10 项功能测试 PASS + `accountDeleted=true` |
| 维护阶段 | 重启后 `-CleanupOnly` | `profiles_after=0`、`RESULT=CLEANED` |

### 3.4 当前残留（1 个，无害）

第 3 轮又产生了一个 `C:\Users\dsh-probe`。它**不影响 A0 结论**，在下一次自然重启后执行 `-CleanupOnly` 即可清除：

```powershell
cd F:\DSH\test_demo\runtime-001\impl
powershell -NoProfile -ExecutionPolicy Bypass -File .\a0-probe-run.ps1 -CleanupOnly
```

---

## 4. v9 脚本改动的唯一目的：把"延迟"与"失败"分开

v8 把这种情况记为 `A0_FAIL`，语义过重——它不是失败，是**延迟**。
v9 新增 `Test-ProfileOsLocked` 分类器：

| 错误签名 | 判定 |
|---|---|
| `UsrClass.dat` / `另一进程` / `另一个程序正在使用此文件` / `being used by another` | **DEFERRED** |
| 其它（如纯 `Access denied`、非提权未尝试） | **FAIL** |

**分类器单元测试 5/5 PASS**（证据 `evidence/a0-verify/lock-classifier-*.md`）：

| 用例 | 期望 | 结果 |
|---|---|---|
| `UsrClass.dat` 中文错误 | DEFERRED | ✅ |
| CIM 中文占用 | DEFERRED | ✅ |
| 非提权普通失败 | FAIL | ✅ |
| 纯权限失败 | FAIL | ✅ |
| 英文占用 | DEFERRED | ✅ |

**输出语义**：

| 末行 | 含义 | 退出码 |
|---|---|---|
| `A0_DONE=1` | 账户与 profile 全部清除 | 0 |
| `A0_PARTIAL=profile_cleanup_deferred_to_reboot` | 10 项 PASS，账户已删，profile 因 OS 锁定延后 | 7 |
| `A0_FAIL=cleanup_incomplete` | 真实失败 | 6 |

`A0-CLEANUP` 状态也相应变为三态：`PASS` / `DEFERRED` / `FAIL`。

### 4.1 脚本身份

| 项 | 值 |
|---|---|
| 路径 | `runtime-001/impl/a0-probe-run.ps1` |
| 版本 | v9 |
| 字节 | **44,166** |
| SHA256 | **`19A1417E3C89E614B128D842E3B53C7F7AE248A03D9B5B14C4E0A3C92C38A8B2`** |
| 行尾 | LF（与仓库 blob 一致） |
| Parser | **PARSE OK** |
| 契约验证 | `CLEANUP-UNIT-IDEMPOTENT` / `CLEANUP-SCOPE-ONLY-PROBE` / `CONTROLFLOW-GUARANTEED-CLEANUP` 均 **PASS** |

> 字节数与 SHA256 见 §7（已回填，以仓库 blob 为准）。

---

## 5. 对 A1 的影响（已写入 RUNTIME-38 §7.3）

本轮的 OS 行为直接推出 A1 的五条硬约束：

| 编号 | 约束 |
|---|---|
| C-A1-1 | **账户池常驻**，不随任务建删 |
| C-A1-2 | 任务结束只清任务目录，不删账户/profile |
| C-A1-3 | 必须删账户时安排在维护窗口（重启前） |
| C-A1-4 | 槽位数量固定（首期 3 账户） |
| C-A1-5 | 出现被占用 profile 时改名 `a0-stale-*`，重启后删 |

**A1 的规模、组模型、权限矩阵均不变**，改变的只是生命周期语义：从"一次性"改为"常驻 + 维护窗口回收"。

---

## 6. A0 验收清单（最终）

| 项 | 状态 | 证据 |
|---|---|---|
| 跨账户启动 | ✅ PASS | 3 轮 `T-CROSS-01/02` |
| 跨账户 stdio | ✅ PASS | 3 轮 `T-STDIO-01/02` |
| 跨账户 Job | ✅ PASS | 3 轮 `T-JOB-01/02` |
| 进程回收（PID 三元组） | ✅ PASS | 3 轮 `T-REC-01` |
| 账户删除 | ✅ PASS | 3 轮 `accountDeleted=true` |
| profile 删除机制 | ✅ PASS（两阶段） | 重启后 `CLEANED`、`profiles_after=0` |
| 未改既有项目 ACL | ✅ | `F:\DSH` / `F:\` / `Harness` Deny 均 0 |
| 未建组 / 未建 DATA_ROOT | ✅ | `DSH*` 组 0、`DSH-DATA` 不存在 |
| 未写凭据 / 未跑模型任务 | ✅ | 凭据 0，仅 `cmd.exe` 探针 |
| `T-JOB-03`（Main 崩溃回收） | ⛔ **BLOCKED** | `KILL_ON_JOB_CLOSE` 不可靠，需独立看门狗（另案） |

---

## 7. 提交与身份

| 项 | 值 |
|---|---|
| 本轮提交 | `5e47c4273f54686cb18470c47e6d39b49b8811b0` |
| 脚本 | v9，Parser OK，契约验证 3/3 PASS |

### 7.1 提交回填

`5e47c4273f54686cb18470c47e6d39b49b8811b0`（仓库 blob 与工作副本逐字节一致：44,166 B / `19A1417E…A8B2`）

---

## 8. 停止点

A0 结项完成。**下一步为提交 A1 审批**，不自动创建账户/组/ACL。
