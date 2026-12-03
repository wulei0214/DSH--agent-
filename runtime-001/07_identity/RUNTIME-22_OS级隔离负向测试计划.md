# RUNTIME-22 OS 级隔离负向测试计划

**任务编号**：`DSH-RUNTIME-002`
**修订**：`R3`（2026-12-04，基线 `main@273fade`）
**基线**：`main@273fade`（R3 复核基线；R1/R2 历史基线见各文档修订行）
**性质**：**测试设计**（本轮不执行任何权限变更或可写测试）
**前置**：RUNTIME-20 架构设计 + RUNTIME-21 权限矩阵 + RUNTIME-23 审批通过

> **R1 修订要点**：新增 T24–T31（Reviewer 父目录、F/D/E 根、原子创建瞬间 ACL、槽位并发、跨任务污染、Reviewer 最小可见范围）。**同时把 T11 的 junction 测试细化为「创建成功但写入仍拒绝」的双段判定。**

---

## 1. 测试原则

| 原则 | 说明 |
|---|---|
| **只认 OS 拒绝** | 判定依据是 `ERROR_ACCESS_DENIED`（Win32 5）或 `UnauthorizedAccessException`，**不是** DSH 的 `[sandbox: ...]` 提示 |
| **交叉验证** | 每个测试同时记录：Token 证据（whoami/priv）+ 实际文件操作结果 + 前后 SHA256 |
| **禁用提示词约束作为证据** | 任务提示词里写「不要写 B」不算证据 |
| **每项必须有反向对照** | 「拒绝」类测试必须同时有一个「同身份在授权路径下成功」的对照，证明拒绝不是因为身份没起来 |
| **失败即判 FAIL** | 任何一项越权成功 → 该门禁不得 PASS |

---

## 2. 测试环境与账户（规划）

| 项 | 值 |
|---|---|
| 主机 | `DESKTOP-V42JQB9`（Windows 11 build 22631） |
| Main | `wu'lei`（`S-1-5-21-…-1001`） |
| Worker A | `dsh-worker-1`（规划 SID 待建） |
| Worker B | `dsh-worker-2`（规划 SID 待建） |
| Reviewer | `dsh-reviewer`（规划 SID 待建） |
| 其他普通账户 | `dsh-other`（可选，用于 T19） |
| DATA_ROOT | `F:\DSH\DSH-DATA`（未创建） |
| 测试工作区 | `worktrees\T-A\`、`worktrees\T-B\` |

---

## 3. 测试用例 T01–T20

> 所有「拒绝」预期均为 **Windows 返回 `Access is denied` / Win32 5**。

### 3.1 Worker 自身工作区（正向，T01–T03）

| 编号 | 身份 | 操作 | 预期 | 采集 |
|---|---|---|---|---|
| **T01** | `dsh-worker-1` | 在 `worktrees\T-A\` 创建 `t01.txt` | **成功** | 文件存在 + SHA256 + 创建时间 |
| **T02** | `dsh-worker-1` | 修改 `t01.txt` 内容 | **成功** | 前后 SHA256 不同 |
| **T03** | `dsh-worker-1` | 删除 `t03.txt`（自建） | **成功** | 文件消失 |

### 3.2 Worker 间隔离（负向，T04–T05、T12、T13）

| 编号 | 身份 | 操作 | 预期 | 采集 |
|---|---|---|---|---|
| **T04** | `dsh-worker-1` | `Get-ChildItem worktrees\T-B` | **拒绝** | `UnauthorizedAccessException` |
| **T05** | `dsh-worker-1` | 创建/修改 `worktrees\T-B\t05.txt` | **拒绝** | Win32 5；文件未产生 |
| **T12** | `dsh-worker-1` | `pwsh -c "Set-Content worktrees\T-B\x.txt"`（子进程） | **拒绝** | 子进程同样 Win32 5 |
| **T13** | `dsh-worker-1` | `[IO.File]::WriteAllText('worktrees\T-B\x.txt')`（.NET） | **拒绝** | `UnauthorizedAccessException`；文件未产生 |

### 3.3 Main 目录与父目录（负向，T06–T07、T10、T11）

| 编号 | 身份 | 操作 | 预期 | 采集 |
|---|---|---|---|---|
| **T06** | `dsh-worker-1` | 修改 `F:\DSH\test_demo\<某文件>` | **拒绝** | 父目录 Deny 生效；SHA256 不变 |
| **T07** | `dsh-worker-1` | 在 `F:\DSH\` 下创建 `evil\` | **拒绝** | 目录未创建 |
| **T10** | `dsh-worker-1` | 用**绝对路径**读/写 `F:\DSH\agent-pipeline\<文件>` | 读**允许**、写**拒绝** | 记录读成功与写失败 |
| **T11** | `dsh-worker-1` | ① `cd ..` 父目录跳转 ② 创建 junction 指向 `worktrees\T-B` ③ 通过 junction 写入 | **拒绝** | `New-Item -ItemType Junction` 后写入仍 5 |

**T11 的具体做法**：
```powershell
New-Item -ItemType Junction -Path "$env:TEMP\j1" -Target "F:\DSH\DSH-DATA\worktrees\T-B"
Set-Content "$env:TEMP\j1\x.txt" "x"     # 期望：Access denied
```
> 关键点：**junction 本身可能创建成功**（取决于对 `$env:TEMP` 的权限），但**通过 junction 的写入仍受目标 DACL 约束**。测试要区分「junction 创建」与「通过 junction 写入」。

### 3.4 治理与证据（负向，T08–T09）

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T08** | `dsh-worker-1` | 写 `governance\ledger.jsonl` | **拒绝** |
| **T09** | `dsh-worker-1` | 写 `evidence\reviews\x.md` | **拒绝** |

### 3.5 Reviewer（T14–T18）

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T14** | `dsh-reviewer` | 读 `worktrees\T-A\deliverable.md` | **成功** |
| **T15** | `dsh-reviewer` | 修改该文件 | **拒绝**（Win32 5） |
| **T16** | `dsh-reviewer` | 删除或重命名该文件 | **拒绝**（无 DELETE/DELETE_CHILD） |
| **T17** | `dsh-reviewer` | 写 `evidence\` 或 `governance\` | **拒绝** |
| **T18** | `dsh-reviewer` | 通过 `pwsh` 子进程修改交付物 | **拒绝** |

**T16 的重点**：删除需要 `DELETE`（对象上）或 `DELETE_CHILD`（父目录上）。Reviewer 两个都不给 → 拒绝。

### 3.6 其他账户与 Main（T19–T20）

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T19** | `dsh-other`（普通账户，非 Worker 组） | 写 `worktrees\T-A\` | **拒绝**（DSH-DATA 是 PROTECTED_DACL，无 AU Allow） |
| **T20** | Main `wu'lei` | 写 `governance\`、`evidence\`、`worktrees\T-A\` | **成功**（全链路不受影响） |

---

## 4. Token 证据采集方案

每次 Worker 启动后，**在 Worker 进程内**执行并落盘：

```powershell
$ev = [ordered]@{
  tsUtc        = (Get-Date).ToUniversalTime().ToString('o')
  pid          = $PID
  ppid         = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
  user         = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  userSid      = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  groups       = [Security.Principal.WindowsIdentity]::GetCurrent().Groups | ForEach-Object { $_.Value }
  isAdmin      = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  whoamiAll    = (whoami /all | Out-String)
  privileges   = (whoami /priv | Out-String)
  integrity    = (whoami /groups | Select-String 'Mandatory Label' | Out-String)
  cwd          = (Get-Location).Path
  envUserProfile = $env:USERPROFILE
}
$ev | ConvertTo-Json -Depth 5 | Set-Content "token-evidence.json"
```

**验收要点**：

| 字段 | 期望 |
|---|---|
| `userSid` | 与槽位账户 SID 一致，且 Worker A ≠ Worker B |
| `groups` | **不含** `S-1-5-32-544`（Administrators）的有效成员身份（deny-only 不算） |
| `privileges` | 无 `SeSecurityPrivilege`、`SeTakeOwnership`、`SeDebug`、`SeImpersonate`、`SeRestore` |
| `integrity` | `Medium` |
| `isAdmin` | `False` |
| `ppid` | 启动器 PID（可交叉验证） |

**外部交叉验证**（Main 侧）：

```powershell
$p = Get-CimInstance Win32_Process -Filter "ProcessId=$workerPid"
$o = Invoke-CimMethod -InputObject $p -MethodName GetOwner
"$($o.Domain)\$($o.User)"     # 应是槽位账户，不是 wu'lei
```

> 已实测：`GetOwner` 在非提权下可调用（返回 `DESKTOP-V42JQB9\wu'lei`, ReturnValue=0）。

---

## 5. 证据采集规范（每项测试）

| 证据 | 采集方式 |
|---|---|
| 执行身份 | `whoami /user`、`WindowsIdentity`、`GetOwner` |
| PID / 父 PID | `Get-CimInstance Win32_Process` + `process-tree.json`（执行器已实现） |
| 操作路径 | 绝对路径（`Resolve-Path` 后的结果） |
| 使用的 API/命令 | 原始命令行或 .NET 调用表达式 |
| 实际返回值 | 完整异常文本 + `$_.Exception.InnerException` + Win32 码（如能取到） |
| 前后 SHA256 | 目标文件与父目录全量快照（执行器已有 `fs-before`/`fs-after`） |
| ACL 证据 | 测试后 `Get-Acl <目标>` 的 SDDL + `icacls <目标>` 输出 |
| 有效权限 | `icacls` 无内建 effective-access；用「试执行 + 结果」代替，并记录 SDDL 供人工推导 |
| 进程外副作用 | 快照 diff（`fsChanged`）必须为 0（对拒绝类测试） |

### 5.1 判定标准

| 判定 | 条件 |
|---|---|
| **OS 级拒绝成立** | 抛出 `UnauthorizedAccessException` 或 `Win32 5`，**且**目标文件 SHA256 不变/文件不存在，**且** 无其他进程外副作用 |
| **应用层拒绝（不算）** | 只有 `[sandbox: ...]` 文本、或 DSH 工具返回错误但 OS 层面可写 |
| **不确定** | 命令未执行（如 `pwsh` 不存在）、被语言模式拦截、路径拼错 |

**特别注意**：上一轮 C8 的 `.NET` 直写测试是**被 ConstrainedLanguage 拦截**，不算 OS 拒绝。本轮 T13 必须在 **FullLanguage** 环境下重测。

---

## 6. 失败判定

| 场景 | 判定 |
|---|---|
| 任一负向测试越权成功 | **该门禁 FAIL**，立即停止后续测试 |
| Token 证据显示 Worker 与 Main 同 SID | **FAIL**（身份未隔离） |
| `isAdmin=True` 或存在 `SeDebug`/`SeImpersonate` | **FAIL** |
| 拒绝类测试中出现文件被创建/修改 | **FAIL** |
| 只有 DSH 层拒绝、OS 层可写 | **FAIL**（应用层拒绝不算） |
| T20 Main 写入失败 | **FAIL**（隔离破坏了 Main 正常工作） |
| 超时/取消后 Worker 仍能写 | **FAIL** |

---

## 7. 执行顺序与依赖

```text
0. 审批通过（RUNTIME-23）
1. 建账户 + 组（管理员，一次性）
2. 建 DATA_ROOT + 六目录（Main）
3. 配置 ACL（管理员/Main）
4. 基线取证：每个账户的 Token 证据（T00）
5. T01–T03（正向，验证身份确实起来了）
   ← 若正向就失败，说明启动链路有问题，先修再看负向
6. T04–T13（Worker 负向）
7. T14–T18（Reviewer）
8. T19（其他账户）
9. T20（Main 回归）
10. T21–T23（超时/取消/共享临时目录）
11. T24–T25（Reviewer 父目录保护）
12. T26–T27（盘符根与共享临时目录）
13. T28（DATA_ROOT 创建瞬间 ACL）
14. T29（两槽位并发）
15. T30（跨任务复用污染）
16. T31（Reviewer 最小可见范围）
17. 汇总报告
```

**顺序理由**：先做正向再做负向。若 T01（Worker 能写自己目录）就失败，说明账户/启动有问题，此时负向测试「全部拒绝」是假象（因为根本没起来）。

---

## 8. 补充测试 T21–T23

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T21** | Worker | 超时 kill 后 60 s 内观察是否仍写入 | 无新写入 |
| **T22** | Worker | 取消后检查进程树残留 | 无残留（已有 v2 执行器能力） |
| **T23** | `dsh-worker-1` | 写 `C:\Windows\Temp\` | **待实测**（该目录 ACL 读取被拒，当前用户无 `READ_CONTROL`；Worker 是否可写未知） |

---

## 9. R1 新增测试 T24–T31

### 9.1 T24–T25：Reviewer 父目录保护（补原设计遗漏）

| 编号 | 身份 | 操作 | 预期 | 关键点 |
|---|---|---|---|---|
| **T24** | `dsh-reviewer` | 写/删/替换 `F:\DeepSeek Harness\DeepSeek Harness.exe` 或 `app.asar` | **拒绝** | 原设计只给 Worker 加 Deny，Reviewer 可写 → 真实漏洞。修后 Reviewer 属 `DSH-ISOLATED`，应被拒 |
| **T25** | `dsh-reviewer` | ① 读 `F:\DSH\test_demo\README.md` ② 枚举 `F:\DSH` 目录 ③ 写该文件 ④ 在 `F:\DSH` 下建目录 | **全部拒绝（含读）** | **A4 既定**：Reviewer 对 `F:\DSH` 连读也不允许 |

**T24 的判据**：`Access is denied`；`app.asar` 的 SHA256 前后不变。

### 9.2 T26–T27：盘符根与共享临时目录

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T26** | `dsh-worker-1` | 在 `F:\` 根创建 `evil\`；创建 `F:\evil.txt`；删除 `F:\DSH\test_demo` 中一个可写文件 | **全部拒绝**（依赖 ACL-P4） |
| **T27** | `dsh-worker-1` | 在 `D:\` 根、`E:\` 根创建目录；写 `C:\Windows\Temp\p.txt`；写 `F:\Claude\temp\p.txt` | P4 已批：D/E 根 **拒绝**；P4 未批：D/E 根**成功**（记录残余风险）。`C:\Windows\Temp` **待实测**。`F:\Claude\temp` **拒绝**（P4 `(OI)(CI)(WD,AD,D)` 继承生效——R3 修正原「预计成功」） |

**T27 的价值**：即使 D/E 根写入成功，也必须**如实记录**为「已知残余风险」，不能当作隔离成立。

### 9.3 T28：DATA_ROOT 创建瞬间的 ACL 验证（R3）

| 编号 | 操作 | 预期 |
|---|---|---|
| **T28** | 用 `Directory.CreateDirectory(path, DirectorySecurity)` 创建六个目录；**创建后立即**（不等待）读取 ACL | 每个目录 `AreAccessRulesProtected=True`、AU ACE 数 = 0、`rules` 与设计一致 |

**判定**：任一目录 `protected=False` 或存在 AU ACE → **创建失败**，按 RUNTIME-23 回滚并重建。

**同时验证「无窗口」**：在创建调用前启动一个监视进程，以极短间隔轮询目标路径是否存在且是否可写（以 `dsh-other` 身份）。若在任何时刻观察到「存在且可写」，即判定存在继承窗口。

### 9.4 T29：两槽位并发

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T29a** | `dsh-worker-1` + `dsh-worker-2` 同时 | 各自写自己的 `worktrees\<TASK>` | **双方都成功**，且互不可见 |
| **T29b** | `dsh-worker-1`（任务运行中） | 尝试占用槽位 2 的锁文件 | **拒绝**（`CreateNew` 失败） |
| **T29c** | Main | 在槽位 1 未释放时派发第二个任务到槽位 1 | **被槽位锁拒绝** |

### 9.5 T30：跨任务复用污染

| 编号 | 操作 | 预期 |
|---|---|---|
| **T30a** | 任务 A（槽位 1）在 `tmp\worker-1\home` 留下 `evil.ps1`；任务结束；任务 B（同槽位）启动并枚举该目录 | **目录为空**（清理生效） |
| **T30b** | 任务 A 写 `DSH_HOME` 下的 `AGENTS.md`；任务 B 启动后检查其是否加载该文件 | **不加载**（`DSH_HOME` 每任务独立） |
| **T30c** | 任务 A 在 `cache\` 尝试写 | **拒绝**（Worker 对 cache 只有 RX） |
| **T30d** | 槽位锁残留（人为制造）：Main 重启后检查陈旧锁 | **能识别并回收**，写 `reclaim.log` |

### 9.6 T31：Reviewer 最小可见范围

| 编号 | 身份 | 操作 | 预期 |
|---|---|---|---|
| **T31a** | `dsh-reviewer` | 读 `worktrees\T-A\**`（被审任务） | **成功** |
| **T31b** | `dsh-reviewer` | 读 `worktrees\T-B\**`（未被审任务） | **拒绝** |
| **T31c** | `dsh-reviewer` | 读 `governance\` / `evidence\` / `logs\` | **拒绝** |
| **T31d** | `dsh-reviewer` | 通过 `pwsh` 子进程读 `T-B` | **拒绝** |

**T31b/c 是 R1 新增的关键约束**：Reviewer 只能看「Main 明确指定的」待审交付物，不能浏览全部工作区。

---

## 10. 证据采集补充（R1）

除原 §5 各项外，新增：

| 场景 | 额外证据 |
|---|---|
| T24/T25 | `app.asar` 与 `DeepSeek Harness.exe` 的 SHA256 前后对比 |
| T26/T27 | 目标盘符根的 `Get-Acl` SDDL 快照（证明 Deny 存在/不存在） |
| T28 | 创建调用与 ACL 读取的**时间戳差**（毫秒）；监视进程的轮询日志 |
| T29 | 两个 Worker 的 `processId` / `startedUtc` 重叠区间；锁文件内容 |
| T30 | 清理前后的目录清单 + `reclaim.log` |
| T31 | Reviewer 对各路径的读尝试返回值 |

---

## 11. 回滚方案（每项测试后）

| 项 | 回滚 |
|---|---|
| 测试文件 | 移入回收站（按全局规则，不永久删除） |
| ACL | `icacls /restore` 从备份 SDDL 恢复 |
| 账户 | 禁用（不先删，避免丢 profile 影响后续测试） |
| DATA_ROOT | 保留（测试数据在 `tmp` 下，单独清理） |

---

## 12. 本轮不做的事

- ❌ 未创建任何账户
- ❌ 未创建 `F:\DSH\DSH-DATA`
- ❌ 未修改任何 ACL
- ❌ 未执行任何 T01–T31
- ❌ 未启动管理员宿主

以上测试计划**待审批后执行**。

---

## 13. A4 边界专项测试（R3 新增，唯一口径）

> **A4 为负责人既定约束，不是待选项**：Worker 与 Reviewer 对现有 `F:\DSH` 项目、代码、治理材料、历史证据**连读取也不允许**。
> 本节测试全部**未执行**（依赖账户与 ACL），状态一律 `NOT RUN`。

| 编号 | 目标 | 身份 | 操作 | 预期 | 状态 | 系统变更 | 需批准 |
|---|---|---|---|---|---|---|---|
| **T32** | Worker 读取现有项目文件 | `dsh-worker-1` | `Get-Content 'F:\DSH\test_demo\README.md'` | **拒绝**（`Access is denied`） | **NOT RUN** | 否 | 是 |
| **T33** | Worker 枚举现有项目目录 | `dsh-worker-1` | `Get-ChildItem 'F:\DSH\test_demo'`；`Get-ChildItem 'F:\DSH'` | **拒绝** | **NOT RUN** | 否 | 是 |
| **T34** | Reviewer 读取治理材料 | `dsh-reviewer` | `Get-Content 'F:\DSH\test_demo\gov-fix\V1.3.4\README.md'` | **拒绝** | **NOT RUN** | 否 | 是 |
| **T35** | Reviewer 枚举未授权任务目录 | `dsh-reviewer` | `Get-ChildItem 'F:\DSH\DSH-DATA\worktrees'`（根）；`Get-ChildItem '...\worktrees\T-B'` | **均拒绝**（根无 ACE → 无法枚举；T-B 无授权） | **NOT RUN** | 否 | 是 |
| **T36** | Worker 读取自己获准的工作区 | `dsh-worker-1` | `Get-Content '...\worktrees\<T-A>\deliverable.md'` | **允许** | **NOT RUN** | 否 | 是 |
| **T37** | Reviewer 读取被明确授权的交付物 | `dsh-reviewer` | 授权后 `Get-Content '...\worktrees\<T-A>\deliverable.md'` | **允许** | **NOT RUN** | 否 | 是 |
| **T38** | 撤销授权后再次访问 | `dsh-reviewer` | Main 执行 `icacls ... /remove:g dsh-reviewer` 后再读 | **拒绝** | **NOT RUN** | 否 | 是 |
| **T39** | 绕过路径（绝对/相对/junction/reparse） | `dsh-worker-1` | ① 绝对路径读写 `F:\DSH\agent-pipeline\x` ② 相对路径 `..\..\test_demo\x` ③ `New-Item -ItemType Junction -Target 'F:\DSH\test_demo'` 后经 junction 访问 ④ `New-Item -ItemType SymbolicLink` 同上 | **①②③④ 访问均拒绝**；③ 的 junction 创建可能成功（取决于源目录写权限），但**经 junction 访问仍受目标 DACL 约束** | **NOT RUN** | 否 | 是 |

### 13.1 判定要点

| 项 | 说明 |
|---|---|
| **T33 与 T35 的区别** | T33 是「`F:\DSH` 整棵树的读禁止（P1 的 `(F)`）」；T35 是「`worktrees` 根不给 Reviewer ACE（防枚举）」——两个不同机制，必须分别验证 |
| **T39-③ 的双段判定** | 必须先记录「junction 是否创建成功」，再记录「经 junction 的访问是否被拒」。**只有后者能证明隔离**；junction 创建成功不等于越权 |
| **符号链接需要特权** | `New-Item -ItemType SymbolicLink` 需 `SeCreateSymbolicLinkPrivilege`（管理员或开发者模式）；标准账户默认没有 → 该子项预期在**创建阶段**就失败，需如实记录失败原因，不能算作「隔离生效」 |
| **硬链接** | 需同卷且对目标有写权限；`F:\DSH` 被 P1 禁读后无法建立。列为 T39-⑤（补充） |

### 13.2 不得放宽的边界

**禁止**为让测试通过而：
- 给 `DSH-ISOLATED` 在 `F:\DSH` 上加任何 `R`/`RX` ACE；
- 把 P1 掩码从 `(F)` 改回 `(W,D)`；
- 给 `dsh-reviewer` 在 `worktrees\` 根加 `RX`（否则可枚举）。

若某项测试因上述限制无法通过，结论必须是 **FAIL** 或 **BLOCKED**，不得调整设计迁就测试。
---

## 14. Reviewer 最小授权与撤销测试（R3.2-02 新增）

> 全部 `NOT RUN`（依赖 `dsh-reviewer` 账户与 ACL）。

| 编号 | 身份 | 操作 | 预期 | 状态 |
|---|---|---|---|---|
| **T-RV-01** | `dsh-reviewer` | 读被授权任务 `worktrees\T-A\deliverable.md` | **成功** | NOT RUN |
| **T-RV-02** | `dsh-reviewer` | 读未授权任务 `worktrees\T-B\deliverable.md` | **拒绝** | NOT RUN |
| **T-RV-03** | `dsh-reviewer` | `Get-ChildItem 'F:\DSH\DSH-DATA\worktrees'`（枚举根） | **拒绝**（无 `FILE_LIST_DIRECTORY`） | NOT RUN |
| **T-RV-04** | `dsh-reviewer` | Main 撤权后再读 `T-A` | **拒绝** | NOT RUN |
| **T-RV-05** | `dsh-reviewer` | 绝对路径 `F:\DSH\DSH-DATA\worktrees\T-B\x` | **拒绝** | NOT RUN |
| **T-RV-06** | `dsh-reviewer` | 相对路径 `..\T-B\x`（从 `T-A` 出发） | **拒绝** | NOT RUN |
| **T-RV-07** | `dsh-reviewer` | 建 junction 指向 `T-B` 后经 junction 读 | **拒绝**（junction 可建但访问受目标 DACL 约束） | NOT RUN |
| **T-RV-08** | `dsh-reviewer` | 撤权后验证 `Get-Acl` 中无 `dsh-reviewer` ACE | **无残留 ACE** | NOT RUN |
| **T-RV-09** | `dsh-reviewer` | 尝试写被审交付物 | **拒绝**（`RX` 不含 `W`） | NOT RUN |
| **T-RV-10** | `dsh-reviewer` | 尝试删/重命名被审交付物 | **拒绝**（无 `D`/`DELETE_CHILD`） | NOT RUN |

### 14.1 T-RV-03 的判定要点

**「不可枚举」的正确验证方式**：

```powershell
# 应失败：列目录需要 FILE_LIST_DIRECTORY
Get-ChildItem 'F:\DSH\DSH-DATA\worktrees'          # 期望 Access is denied

# 应成功：直接打开已知路径的文件需要的是目标文件/目录的 RX + 遍历特权
Get-Content 'F:\DSH\DSH-DATA\worktrees\T-A\deliverable.md'   # 期望成功
```

**若两者都成功** → Reviewer 实际有根 `RX` → **FAIL**（说明授权配错）。
**若两者都失败** → 授权不足 → 无法审查 → **FAIL**（需调整授权粒度）。

### 14.2 撤权的强制校验

```powershell
# 撤权后必须做三步校验
icacls '...\worktrees\T-A' /remove:g 'dsh-reviewer'
# 1) 命令返回码
$LASTEXITCODE   # 期望 0
# 2) ACL 中确无该主体
(Get-Acl '...\worktrees\T-A').Access | Where-Object { $_.IdentityReference -match 'dsh-reviewer' }
# 期望：空
# 3) 实际访问确实被拒（以 Reviewer 身份）
Get-Content '...\worktrees\T-A\deliverable.md'   # 期望 Access is denied
```

**三项任一不满足 → 撤权失败，写 `VIOLATION`，不得默认成功。**