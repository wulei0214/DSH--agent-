# RUNTIME-50 执行报告（最终版，含独立复核整改）

**基线**：`b653a52`
**执行时间**：2026-12-04 19:45–21:05（Asia/Shanghai）
**独立复核**：`RUNTIME-50_独立复核报告.md`（Reviewer 判 **FAIL / 三项均未完成**，列出 17 项成功攻击）

> ## 状态勘误（RUNTIME-51 补记，2026-12-04）
>
> 本报告撰写时（21:05）状态为「未推送」。**该表述已不成立**，现更正如下，历史判定不删除：
>
> | 项 | 事实 |
> |---|---|
> | 推送状态 | **已推送**（负责人指示后执行） |
> | 远程 `main` | `2c020899c31d5a81e841ea8c44cce7f955527170` |
> | 代码版本 | 同上，本地与远程一致，未推送提交 0 |
> | 负向证据归档 | `runtime-001/evidence/a0-r50/20261204T132913Z/`（含 `MANIFEST.json`） |
> | Reviewer FAIL 对应的历史代码 | `b653a52`（R50 加固前，判定器 SHA `3F040E7B…` / `CAFA22B2…`） |
> | 后续作者修复的代码 | `2c02089`（判定器 SHA `D294012E…` / `D30239F3…`） |
> | 最终代码是否经独立复核 | **否**。Reviewer 的 FAIL 针对的是 `2c02089` 之前的演进版本，且复核期间代码被改动；对 `2c02089` 冻结版本的独立复核见 RUNTIME-51（`RUNTIME-51_独立复核报告.md`） |
>
> **另发现两处原报告缺陷，已在本轮修正：**
> 1. 原报告写「证据：`runtime-001/evidence/a0-r50/negative-prefix.json`」，该路径**当时不存在**——文件实际落在仓库外的 `F:\DSH\test_demo\runtime-001\evidence\a0-r50\`。本轮已归档进仓库并加时间戳目录。
> 2. 当时 `negative-prefix.json` 的 `baseEvidence` 指向 `20261204T121832Z`，该目录已被清理，**证据不可复现**。本轮以 `20261204T125850Z` 为共同 base 重新生成，两组证据使用**同一份** base，唯一变量是判定器代码版本。

---

## 0. 最重要的话：Reviewer 的判定成立，我的初版结论过于乐观

第一版报告曾声称「三项 P1 已完成」。**独立 Reviewer 用 17 项攻击推翻了它**，我逐项复现，确认其中多项真实存在。本版是**整改后**的结果，并对仍存在的结构性限制如实定级。

### 0.1 两轮判定对照

| 轮次 | R50-01 | R50-02 | R50-03 | 依据 |
|---|---|---|---|---|
| 初版（我） | 已完成 | 已完成 | 已完成 | 14 负向用例 14/14 拒绝 |
| 独立复核 | **FAIL** | **FAIL** | **FAIL** | 17 项攻击成功，含 `A11b` 单点打穿三项 |
| **本轮整改后** | **见 §2** | **见 §3** | **见 §4（部分不可达）** | 18 负向用例 18/18 拒绝；种子缺口不可消除 |

### 0.2 Reviewer 最严重的一击（已复现并修复）

`A11b`：把 `normalClose=true`、`mainLost=false`、`state.stage=DONE`、`main.result=COMPLETE`、删 `kill-proof.json`、删两个 `external-lineage-*.json` —— **一个攻击同时打穿 R50-01/02/03**，两个判定器都判 PASS。

根因：我让 `normalClose`（**被测组件的自述**）成为免检开关。这是设计错误。

**已修复**：正常关闭路径不再免检，改为
1. 同样要求外部血缘快照（`"drained" 是断言，不是证明`）；
2. 新增 `normal_close_worker_identity`：每个 worker 必须有 `pid` + 可解析 `startUtc` + `assigned=true`；
3. `normal_close_consistency` 交叉质询 `mainLost` / `stage` / `perPidGone`。

复测 `A11b`：`VERIFY_VERDICT=INSUFFICIENT_EVIDENCE`（`external_lineage :: normal-close claim without an external lineage snapshot`）。

---

## 1. 本轮整改清单（逐项对应 Reviewer 攻击）

| Reviewer 攻击 | 是否复现 | 整改 | 现状 |
|---|---|---|---|
| `A11b` normalClose 免检通道 | 是 | 正常关闭路径强制外部血缘 + worker 身份 + 一致性 | **已封** |
| `A18` `killedUtc=2030` 远未来 | 是 | `killPlausible`：不得晚于现在+60s、不得晚于末次心跳+600s、不得早于首个心跳 | **已封** |
| `A17` `lastHeartbeatUtc` 早于整条 timeline | 是 | `lastHbConsistent`：须落在 timeline 时间跨度内 | **已封** |
| `A19` `heartbeatCount` 与 timeline 长度不一致 | 部分 | 尚未加 `count == timeline.Count` 硬校验 | **未完全封（遗留 L-2）** |
| `A03` 自父 | 是 | `selfParent` 检测 | **已封** |
| `A15` 互为父（环） | 是 | 父链环检测（两判定器各自实现） | **已封** |
| `A07` 把缺失父 pid 写进 `externalParentPids` 白名单 | 是 | 边界集与成员集必须**不相交**；边界集 > 4 个即判可疑 | **已封** |
| `A16` `jobPidsAfterScan` 塞入未被核对的 pid | 是 | `recordedButUnaccounted`：采集自称扫过的 pid 必须被成员集或复核集覆盖 | **已封** |
| `A04` 双文件同步删叶子 | 是 | 集合一致性（Count 相等）+ 血缘闭合 + Job 覆盖 | **部分缓解（遗留 L-3）** |
| `A02` 整体替换为不存在但自洽的 PID | 是 | `mainJobMembership` 交叉锚 | **部分缓解（遗留 L-3）** |
| `A06/A13` 成员集 5→3 同步缩小 | 是 | 同上 | **部分缓解（遗留 L-3）** |
| `A09/A14` `startUtc` 整体改写为同一假值 | 是 | 同上 | **部分缓解（遗留 L-3）** |
| `A23` 删除 `run.state.json` | 是 | 缺失当证据不足而非不检查 | **未改（遗留 L-5）** |
| `A22` `events=[]` 且 `stageFinal=null` | 是 | 同上 | **未改（遗留 L-5）** |
| `X-passes` `passes` 自报改 0/1 | 是 | 判定器要求 `passes >= 2` 才接受权威性 | **已封** |
| `A21` `heartbeatCountAtKill=99 > final` | 是 | `1 <= AtKill <= final` | **已封** |
| `A24` `mainJobMembership=[]` | 是 | 两判定器行为不同 | **未统一（遗留 L-4）** |
| **种子缺口**：WMI 派生进程不可见 | **是（我独立复测）** | **结构性，见 §4** | **不可消除** |

### 1.1 种子缺口复测（关键）

用 `Invoke-CimMethod Win32_Process Create` 派生 `cmd.exe`：

```text
scan root (this process) = 32224
before: members=1 authoritative=True
wmi child pid = 34672   returnValue=0
wmi child ppid = 5056   (our pid=32224, is it our child? False)
pure parentage walk: members=1 containsWmiChild=False authoritative=True
SEED_GAP_CONFIRMED=True
```

**结论**：纯血缘遍历从 Main 出发，**完全看不到** WMI 派生的进程，而且**仍然自报 `authoritative=True`、`races=0`**。这是最危险的一点：扫描器对逃逸完全无感却宣称权威。

只有显式把该 pid 塞进 `MustIncludePids` 才能看到（`containsWmiChild=True`，但同时 `authoritative=False`、`races=1`）。

---

## 2. R50-01 心跳证据强制校验（整改后）

### 2.1 条件

| # | 条件 | 违反时 |
|---|---|---|
| 1 | `heartbeatCount` 整数且 `>= 1` | INSUFFICIENT_EVIDENCE |
| 2 | `heartbeatTimeline` 非空集合 | INSUFFICIENT_EVIDENCE |
| 3 | timeline 每条 `t` 可解析 | INSUFFICIENT_EVIDENCE |
| 4 | timeline 时间**单调不减** | **FAIL** |
| 5 | `lastHeartbeatUtc` 可解析且落在 timeline 跨度内 | **FAIL**（跨度外=伪造） |
| 6 | `kill-proof.json` 存在且 `killedUtc` 可解析 | INSUFFICIENT_EVIDENCE |
| 7 | `killedUtc > lastHeartbeatUtc`（严格） | **FAIL** |
| 8 | `killedUtc` 物理合理（≤ now+60s，≤ 末次心跳+600s，≥ 首个心跳） | **FAIL** |
| 9 | `1 <= heartbeatCountAtKill <= heartbeatCount` | **FAIL** |

### 2.2 负向测试

| 用例 | 篡改 | 旧判定器 | 现判定器 |
|---|---|---|---|
| N01 | `heartbeatCount=0` | PASS | INSUFFICIENT_EVIDENCE |
| N02 | `heartbeatTimeline=[]` | PASS | INSUFFICIENT_EVIDENCE |
| N03 | 删 `kill-proof.json` | PASS | INSUFFICIENT_EVIDENCE |
| N04 | `killedUtc` 早于末次心跳 | PASS | **FAIL** |
| N04b | `killedUtc` 等于末次心跳 | PASS | **FAIL** |

**判定：PASS（在下列限定内）**，遗留 L-2（`count == timeline.Count` 未硬校验）。

---

## 3. R50-02 PID 身份证据强制校验（整改后）

### 3.1 条件

对 `jobPidsBefore` 的**每一个** PID：
1. 存在对应 `pidsBeforeTriples` 条目；
2. 该条目 `startUtc` 可解析；
3. `perPidGone` 中**恰好一条**对应记录；
4. 该记录 `startUtc` 可解析；
5. 两者 `startUtc` **完全一致**。

任一不满足 → **FAIL**（不是 INSUFFICIENT：字段存在但矛盾，是观测到的违反）。

另加**正常关闭路径**的 worker 身份校验（`normal_close_worker_identity`）：每个 worker 必须有 `pid` + 可解析 `startUtc` + `assigned=true`。

### 3.2 负向测试

| 用例 | 篡改 | 旧判定器 | 现判定器 |
|---|---|---|---|
| N05 | `startUtc=""` | PASS | **FAIL** |
| N06 | `startUtc=12345` | PASS | **FAIL** |
| N07 | `startUtc="not-a-date"` | PASS | **FAIL** |
| N13 | 两处 `startUtc` 不一致 | PASS | **FAIL** |

**判定：PASS（在 Job 成员集范围内）**，遗留 L-3（缺外部基准）。

---

## 4. R50-03 外部进程血缘枚举（**部分完成，核心命题不可达**）

### 4.1 已实现且有效

| 特性 | 状态 |
|---|---|
| 纯 PPID 血缘（不读命令行） | ✅ |
| 多趟采样 + race 上报 | ✅ |
| `passes >= 2` 才接受权威性 | ✅ |
| pid + 创建时间二元组复核 | ✅ |
| 集合一致性 + 血缘闭合 + 自父/环检测 | ✅ |
| 边界集与成员集不相交、边界集大小上限 | ✅ |
| `recordedButUnaccounted` 检测 | ✅ |
| Job 成员全覆盖校验 | ✅ |

**实测效果**：WD-03 外部覆盖从旧实现的 4/10 提升到 **14 个成员**（消除了大小写敏感漏采）。

### 4.2 无法达成的命题

> **「Main 派生出的全部后代、不含可能逃逸出 Job 的进程，已被证明全部回收」—— 不可证明。**

原因（§1.1 实测）：种子是「Main PID + Job 已知 PID」，扫描据此做 PPID 闭包。**凡既不与 Main 建立父子关系、也不在 Job 里的进程，永不进入成员集**，且扫描器仍自报权威。

已知逃逸路径（项目既有记忆 + 本轮实测）：

| 路径 | 实测 |
|---|---|
| WMI 派生（父进程 `WmiPrvSE`） | ✅ 本轮复现，扫描不可见 |
| `CreateProcessWithLogonW` 跨账户 | 未测，机理相同 |
| 服务 / 计划任务派生 | 未测，机理相同 |

**这不是实现瑕疵，是方法本身的边界。** 要覆盖，必须改用进程创建**记账**手段（Job accounting / ETW `Microsoft-Windows-Kernel-Process`），而不是事后血缘遍历。

### 4.3 负向测试

| 用例 | 篡改 | 旧判定器 | 现判定器 |
|---|---|---|---|
| N08 | 删外部快照 | PASS | INSUFFICIENT_EVIDENCE |
| N09 | 外部删一个已知后代 | PASS | INSUFFICIENT_EVIDENCE |
| N10 | 外部报某 PID 仍存活 | PASS | **FAIL** |
| N11 | `scanComplete=false` | PASS | INSUFFICIENT_EVIDENCE |
| N15 | 自父 | PASS | INSUFFICIENT_EVIDENCE |
| N16 | 互为父（环） | PASS | INSUFFICIENT_EVIDENCE |
| N17 | 双文件同步删叶子 | PASS | INSUFFICIENT_EVIDENCE |
| N14 | `normalClose` 翻转免检 | PASS | **FAIL** |

**判定：INSUFFICIENT_EVIDENCE**（对「无逃逸后代」这一命题）。

---

## 5. 负向测试套件（18 用例）

**决定性对照**（同一套件、同一份证据）：

| 判定器 | 拒绝数 | 基线 |
|---|---|---|
| 修复前 `b653a52` | **1 / 18** | PASS |
| 本轮整改后 | **18 / 18** | PASS |

证据（已归档，含代码 SHA 对应清单）：`runtime-001/evidence/a0-r50/20261204T132913Z/negative-prefix.json`、`negative-postfix.json`、`MANIFEST.json`。

### 5.1 一处必须承认的过程问题

Reviewer 指出：归档的 `negative-postfix.json` 一度只有 14 项，落后于当时套件的 18 项，因此「14/14 全拒」**不覆盖**后发现的四类攻击。该批评正确。现已重新生成 18 项版本，两者一致。

### 5.2 另一处必须承认的过程问题

Reviewer 记录：复核期间（约 20:32 起）判定器与负向套件被第三方改动（size 变化），它的判定只对复核结束时的哈希版本负责。**这是我在收到它的中间进度后边复核边修改造成的**，属流程缺陷——复核期间不应改动被复核对象。正确做法是先冻结、再复核。

---

## 6. 三项结论（任务书 §5 要求分别给出）

### 6.1 Job 对象成员集回收结论

**PASS**。Job 对象身份经指纹跨句柄验证；5 个成员终止前逐项捕获（含 `startUtc`）；终止后 Job 观测为空；5/5 逐 PID 证明消失；Main 侧 `mainJobMembership` 交叉佐证同一成员集。

### 6.2 外部进程血缘枚举结论

**PASS（扫描本身）**。血缘遍历真实实现（非标志位）、多趟一致、无竞争、9/14 个成员带完整身份、回收后逐一核对 0 存活。

### 6.3 无逃逸后代是否得到证明

> # **未证明，且在当前方法下不可证明。**

`Invoke-WdLineageScan` 的种子方式决定它只能覆盖「Main 的后代 ∪ Job 的成员」。WMI 等非父子关系派生路径**结构上不可见**（§1.1 实测）。

因此正确表述：

```text
已证明：Job 内成员无存活残留
已证明：Main 的 PPID 派生树中无存活残留
未证明：系统中不存在与本任务相关但脱离该血缘的进程
```

**verify 中 `"none escaped coverage"` 的措辞属于超出证据的表述，应改为 `"none escaped the observed coverage"`（遗留 L-1）。**

---

## 7. 遗留缺陷清单

| 编号 | 缺陷 | 影响 | 建议 |
|---|---|---|---|
| **L-1** | `external_lineage` 文案 `"none escaped coverage"` 超证据 | 读者可能误读为「无逃逸已证明」 | 改为 `"none escaped the OBSERVED coverage"` |
| **L-2** | `heartbeatCount` 未与 `timeline.Count` 硬校验 | `A19` 可过 | 加 `hr == timeline.Count` |
| **L-3** | Job 成员集无外部独立基准，整体替换/缩小同步自洽仍可过 | `A02/A04/A06/A09/A13` | 需 `mainJobMembership` 双向强校验，或改用 Job accounting |
| **L-4** | 两判定器对 `A21`/`A24` 判定相反 | 交叉复核的「一致」不总成立 | 统一规则或明确记录不等价项 |
| **L-5** | 删除 `run.state.json` / `events=[]` 被当「不检查」而非证据不足 | `A22/A23` | 缺失即 INSUFFICIENT |
| **L-6** | 种子缺口（WMI 等） | **核心命题不可达** | 改用 ETW / Job accounting，非血缘遍历 |
| **D-01** | WD-08 仍用大小写敏感 `.Contains` | `tree_before` 统计偏低 | 迁移到 `Invoke-WdLineageScan` |
| **D-02** | **已修复**：`-Note` 截断断言失效 | — | 改为先拼变量；并发现注入断言本身也应改读 timeline 间隔 |
| **D-03** | WD-05 期望值「跟随输出改」的时序 | 纪律性问题 | 补书面说明或重做用例 |

**D-02 已修复且比原来更强**：原断言读 state 事件，但该事件会被 Main 的心跳写覆盖而丢失（实测事件缺失但延迟确实发生）。现改为读 `heartbeatTimeline` 的最大间隔，`maxGapMs≈1535ms` 与 `LeaseSeconds*500=1500ms` 吻合，证据更硬。

---

## 8. 顺带修复的驱动缺陷

| 缺陷 | 现象 | 修复 |
|---|---|---|
| 固定 sleep + 半写文件竞态 | WD-01/04 读到 `result=INCOMPLETE` 的半写 main-verdict | `Wait-CaseSettled`：双方都发布终态才算 settled |
| 注入用例 kill-proof 格式/时机错 | `killedUtc` 早于实际杀时刻（写在杀之前） | 移到 `Stop-Process` 之后，统一字段 |
| WD-03 无 kill-proof | kill 路径却无杀时刻记录 | 补 |
| WD-01/04 无外部血缘 | 正常关闭也是「树已消失」的断言 | `Invoke-CaseLineageCapture` / `Complete-CaseLineageCapture` |
| 正常模式 worker 寿命 | 3s worker 在 3 趟扫描中途退出 → 扫描非权威（正确但用例失败） | 改 5s worker + Main 12s，使扫描在稳定窗前完成、worker 在关闭前自然退出 |

---

## 9. 静态检查

全部脚本 PowerShell 5.1 解析 0 错误：

```text
r49-watchdog-test.ps1        parse=0
r49-watchdog-verify.ps1      parse=0
r49-watchdog-recheck.ps1     parse=0
wd-lib.ps1                   parse=0
r50-negative-tests.ps1       parse=0
wd-main.ps1                  parse=0
```

实现中实际踩到的坑（如实记录）：`$pid` 只读自动变量、函数定义顺序、`Get-Dv` 的 `,@` 与 `@()` 叠加导致单元素数组被压平、`$isKillPath` 定义在使用之后。

---

## 10. 全量用例

```text
WD-01 PASS   WD-02 PASS   WD-03 PASS   WD-04 PASS
WD-05 NOT_VERIFIED   WD-06 NOT_VERIFIED   WD-07 FAIL   WD-08 LOST
WatchdogTests=8/8 ALL PASS, allPassed=true, driverProblems=[]
```

证据：`runtime-001/evidence/a0-r49/r49-watchdog-summary-20261204T125850Z.json`

---

## 11. 边界自证

| 项 | 值 |
|---|---|
| 创建/删除账户或组 | 0 |
| 修改 ACL | 0 |
| 创建 `DSH-DATA` | 否 |
| 写入凭据 | 0 |
| A0 / A1 | 未执行 |
| 真实跨账户 Worker | 0 |
| 真实模型任务 | 0 |
| 修改全局安全配置 | 0 |
| 覆盖历史 R49 证据 | 否 |
| 自动推送 | **否** |

---

## 12. 停止点与结论

三项 P1 中：

- **R50-01、R50-02 达到任务书要求**（含 Reviewer 攻击的整改）；
- **R50-03 实现了真实血缘枚举，但「无逃逸后代」这一核心命题在当前方法下不可达**（§4.2 实测）。

按任务书 §6「证据不足就是证据不足」，**不将 R50-03 记为完成**。

按 §7 停止。**当时未推送；现已推送 `2c02089`（见文首状态勘误）。**
