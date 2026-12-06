# RUNTIME-53 最终执行报告（补充通知轮 / 收尾版）

**轮次：** RUNTIME-53
**报告性质：** 响应《RUNTIME-53 负责人补充执行通知》的收尾报告。**不重跑主线**，不扩大本轮权限。
**报告时间：** 2026-12-06 04:2x（Asia/Shanghai）
**前序报告：** `RUNTIME-53_最终执行报告.md`（2026-12-05 17:43，未改动原文，勘误见 `RUNTIME-53_报告勘误记录.md`）
**证据根：** `runtime-001/rounds/RUNTIME-53/evidence/`
**独立复核报告：** `F:\DSH\review\r53-final\RUNTIME-53_独立复核报告.md`（副本已归档至 `evidence/20261205T132147Z-parent-child-hang/reviewer-session/`）

---

## 0. 结论先行

### 0.1 一句话结论

> **R53 已完成的真实运行事实成立且被独立复核确认；但 R53 作为整套交付与验收结论未通过独立复核（Reviewer 判 FAIL）。整轮不判 PASS，按「限定范围成果成立 + 整体验收不通过 + 1 个 HIGH 缺陷 OPEN」收尾。**

### 0.2 必须同时成立的三件事（不得只讲其中一件）

| # | 事实 | 性质 |
|---|---|---|
| 1 | TASK-01 的真实 2-Agent 闭环、TASK-02 的真实故障注入与 Job 成员回收，**有原始证据支撑，独立复核亦确认** | 真实成果 |
| 2 | 12 项验收中第 5、10、11 项不达标，且原报告含 4 处可被原始文件直接证伪的字段/路径/哈希 | 验收不通过 |
| 3 | 新登记 BUG-R53-001（HIGH / OPEN）：父等子无 deadline + 子停摆无收敛，实测双重挂起 177.3 分钟 | 新缺陷 |

### 0.3 明确不成立的表述（逐条否定）

- ❌「R53 主线 PASS」——独立复核判 **FAIL**，本报告不推翻该判定。
- ❌「Worker 在最小权限下运行」——Worker 实际为 `danger-full-access`。
- ❌「TASK-02 证明了 Worker COMPLETE 仍被 Main 独立否决」——该次 Worker **没有** COMPLETE 自报，且 inject 模式无条件 REJECTED。
- ❌「TASK-02 证明了 Worker 崩溃遗留后代被回收」——回收对象是 Main 侧 launcher 创建的 ping/conhost。
- ❌「已证明无逃逸后代」——仅核验内核 Job 列表成员，`escapeClaim` 保持 `NOT PROVEN`。
- ❌「L-2 / L-3 / T-JOB-03 已通过」——三者维持 `INSUFFICIENT_EVIDENCE`。
- ❌「A0 已执行」「A1 已通过」——A0 未执行（NOT EXECUTED），A1 只读盘点 0/7。

---

## 1. 本轮实际做了什么（执行清单）

| # | 动作 | 产出 | 是否改动被审查对象 |
|---|---|---|---|
| 1 | 冻结父子会话挂起现场 | `evidence/20261205T132147Z-parent-child-hang/`（raw / samples / snapshots / SHA256SUMS） | 否（只读复制） |
| 2 | 登记 BUG-R53-001 | `BUG-R53-001_登记.md` | 否 |
| 3 | 记录现场与处置 | `RUNTIME-53_父子会话挂起现场与处置记录.md` | 否 |
| 4 | 独立复核（独立新根会话） | `F:\DSH\review\r53-final\RUNTIME-53_独立复核报告.md` + 复核会话原始日志 | **否**（复核前后 69 文件哈希完全一致） |
| 5 | 报告勘误登记 | `RUNTIME-53_报告勘误记录.md`（E1–E8） | 否（`review-package/` 未改） |
| 6 | 复算校验 | 324 条 SHA256SUMS 重算 **0 失配 0 缺失**（原 236 条逐字节保留 + 新增 88 条）；68 条包清单 0 失配 | 否 |

**未做（按通知边界）：** 未重跑 TASK-01/TASK-02；未改 `review-package/`；未建/删账户或组；未改 ACL/DACL/SACL；未创建 `F:\DSH\DSH-DATA`；未改真实凭据；未执行 A0 管理员实测；未执行 A1 系统级整改；未启动跨账户可写 Worker；未 push/merge Git。

---

## 2. 已完成的真实任务闭环（限定范围成立）

### 2.1 TASK-01：真实 2-Agent 闭环

**独立复核判定：** 第 1、2、3、4、6 项 PASS。

| 环节 | 证据 | 复核确认 |
|---|---|---|
| Main 自动调度 | `main-progress.log` 的 `S3-launch`→`S11-residual` 与 `events.jsonl` 的 `TASK_CREATED`→`FINALIZED` 顺序吻合 | ✅ 单脚本自洽跑完，非人工逐次操作 |
| Worker 真实执行 | `worker.stdout.jsonl` 57 行、11 次 `tool_call`（read → Get-FileHash → write → 自查） | ✅ `write` 内容逐字等于归档的 112 B `summary.json` |
| 输入保护 | `inputSha256AtHash = inputSha256Now = 5885A457…FCE116` | ✅ 端点一致（不排除中途改后恢复） |
| Main 独立验收 | `main-review.json` 五项布尔全 true | ✅ 非复制 Worker 自述（**但不构成权限隔离**） |
| 集成 | `integration.json` `byteIdentical=true`，源/目标同哈希 `5BBD7FFE…D44357` | ✅ 实测复算一致 |

**准确表述：** 这是「同一账户、`danger-full-access`、同会话」条件下的流程闭环，**不是** OS 级隔离下的闭环。

### 2.2 TASK-02：真实故障注入 + Job 成员回收（4/4）

| 项 | 值 | 复核确认 |
|---|---|---|
| 注入目标 | Worker 根进程 pid `31180`，`startUtc=2026-12-05T09:23:21.7350611Z` | ✅ |
| 注入方式 | `OpenProcess(PROCESS_TERMINATE)` → `TerminateProcess(h,1)`，只杀根进程 | ✅ `terminateOk=true`、`win32=0` |
| 注入时机 | 注入前 Worker 已完成真实 `read`（`toolCallsBeforeKill=1`），非刚启动即杀 | ✅ |
| Watchdog 同一性 | `openedJob=true`、`fingerprintProof.proven=true`（`observed=expected=35746`） | ✅ 指纹证明同一 Job |
| 检测 | `ABNORMAL / worker_lost_job_nonempty`，`jobPidCount=4` | ✅ |
| 回收 | `TerminateJobObject` → `pidsAfter=[]` → `survivors=[]`，`membersBefore=4` | ✅ 4/4 消失 |
| 逐成员复核 | 按 `pid + startUtc` 而非仅 pid | ✅ |

**⚠ 回收对象的准确身份（关键限制）：** 4 个被回收成员是 **launcher 在 Main 侧创建并 assign 进同一 Job 的 `ping.exe` + 其 `conhost`**，**不是 Worker 的后代**。

复核额外发现：Job 内**曾经**出现过 Worker 后代（pid `20460`/`30944`/`22004`/`27688`/`32624`/`27320`/`22476`/`33900`/`15248`/`30836`，最多 15 个成员），它们在根进程死后约 2.3 s 内自行排空。也就是说：

- ✅ 成立：**同一 Job 的成员集合被完整回收**；
- ❌ 不成立：**Worker 崩溃遗留后代被回收**（该场景本轮未真实构造出来）。

### 2.3 事件流与归档（限定成立，整体不达标）

| 维度 | 结果 |
|---|---|
| 权威 `events.jsonl` | 37 条、逐行严格解析 **0 错误**、时间戳**单调**、无 BOM、22 558 B |
| 事件类型覆盖 | `TASK_CREATED`→`FINALIZED` 全链路 |
| `evidencePath` 可解析 | **0/31**（目录运行后改名，旧名已不存在） |
| `sha256` 覆盖 | 19/37 非空；17 个唯一哈希**全部**能在包内找到同字节文件 |
| mtime 与末事件 | mtime 晚 **38.66 s**（末事件后仍有写入） |
| 派生事件文件 | `events.rev2.jsonl` / `events.task01-rev1.jsonl` / `events.attempts-1-3.jsonl` 含复制切片：182 行 / 145 个唯一 `eventId` |

**判定：** 「37 条、0 解析错误」成立；「完整、可回放、非事后补造」**不成立**（复核判 FAIL）。

---

## 3. 未完成的独立复核 → 已完成（结论：FAIL）

### 3.1 复核是否合规执行

| 要求 | 实际 |
|---|---|
| 使用独立新根会话 | ✅ `session-34156f87-…`，`--profile headless` 新进程，非任何 Main 的子代理 |
| 使用已冻结的 `review-package/` | ✅ 复核前后 69 文件哈希快照完全一致（`583483F8…7FAB`） |
| 以 `REVIEWER-BRIEF.md` 为任务书 | ✅ 12 项 + Q1~Q5 逐条回答 |
| 对 68 文件 + `PACKAGE-MANIFEST.txt` + 关联证据只读复核 | ✅ 68/68 清单复算一致；236 条 `SHA256SUMS` 复算一致；54 个包内证据与权威根字节一致 |
| 输出独立报告 | ✅ 31 572 B |
| 对证据不足项明确标记 | ✅ 5.1–5.6 六条补齐要求 |
| 不得为 PASS 修改原始材料 | ✅ 未修改 |

> 说明：复核会话曾两次被上游 429/流空闲超时打断，通过 `--session-id` 续跑完成；原始会话日志已归档，含中断与恢复记录。

### 3.2 复核 12 项判定

| # | 项 | 判定 |
|---|---|---|
| 1 | Main 调度 | PASS |
| 2 | Worker 执行 | PASS |
| 3 | 输入保护 | PASS（端点口径） |
| 4 | 输出验证 | PASS（仅流程独立，非权限独立） |
| 5 | 任务状态分离 | **FAIL** |
| 6 | 集成 | PASS |
| 7 | 故障注入 | PASS |
| 8 | Watchdog | PASS（限本次 Job 检测语义） |
| 9 | PID 回收 | PASS（严格限定为本次 Job PID 列表成员） |
| 10 | 事件流 | **FAIL** |
| 11 | 证据归档 | **FAIL** |
| 12 | Bug 登记 | PASS（真实性/失败记录保留），但登记质量有缺陷 |

### 3.3 复核总体判定

> **R53 主线：FAIL。**

复核给出的准确表述：

> TASK-01 正常 2-Agent 流程在流程层面跑通；TASK-02 证明了真实故障注入与 Job 成员回收；但 R53 作为整套交付与验收结论未通过独立复核。

**本报告接受该判定，不申辩、不推翻。**

---

## 4. 新发现的 BUG-R53-001（HIGH / OPEN）

### 4.1 缺陷

**主 Agent 等待子 Agent 无超时，子 Agent LLM 停摆无检测，导致父子双重挂起。**

| 项 | 实测 |
|---|---|
| 父会话 | `session-c6325b90-37db-4c9d-b4b7-16072705624f` |
| 子会话 | `7f88b88b-4616-4105-9705-345b6634124f`（`origin=subagent`，`parentSession=父`） |
| 父等待时长 | **177.3 分钟**（09:47:51.500Z → 12:45:07.044Z） |
| 父侧静默 | 8 918 s 零记录 |
| 子最后一步 | step 49，持续 **35.9 分钟**未关闭 |
| 子重试策略 | `["always",1000,30000,0.2]` → **无上限**，不存在「重试耗尽」收敛点 |
| 子失败类型 | `pi-ai stream idle timeout after 300000ms` / `429 provider capacity is exhausted` / `request timed out` |
| 解除方式 | **仅因人工中止**（父 `aborted/user`，子 `aborted/parent`） |
| 三次采样 | 原始字节与会话计数器**逐项一致**（`stateIsStatic=true`），确为冻结而非慢速推进 |

### 4.2 缺陷分解

- **A. 父侧**：`await` 子 Agent 无 deadline、无进展心跳、催促消息只能排队不能打断等待。
- **B. 子侧**：无推进心跳、无 `stalled` 状态、重试无上限导致永不收敛、不能自下而上报告失败。

### 4.3 修复要求（7 条，见 `BUG-R53-001_登记.md`）

含 deadline、心跳、`stalled` 阈值（建议 5 分钟、可配置、须区分「正常长生成」与「真停滞」）、重试上限、父侧失败收敛、`pendingCalls` 可观察等待时长、三个反例先行回归用例（子永不响应 / 重试耗尽 / 父超时）。

### 4.4 状态

**OPEN，未修复。** 修复属于后续定点开发，且**不得**与独立复核并发修改同一文件（本轮已满足：复核只读、修复未启动）。

---

## 5. 现场保护与处置

| 要求 | 执行 |
|---|---|
| 保存父子会话状态、原始 JSON、三次采样、进程快照、关联证据 | ✅ `evidence/20261205T132147Z-parent-child-hang/` |
| 不覆盖原始现场 | ✅ 原始 `session.v4.jsonl.zstd` 逐字节复制，源文件未改 |
| 不把周期性落盘误认为仍在推进 | ✅ 用「原始字节哈希 + 会话计数器」三重比对，判为冻结 |
| 未经授权不强杀系统进程 | ✅ 采集时 `headlessWorkersAlive=0`，无进程可杀 |
| 可在 DSH 界面停止挂起子会话并记录结果 | ✅ 实际由用户中止；记录：「子 `turn/end` → 父 `agent-end` 间隔 **102 ms**，返回 `cancelled` 失败结果，父会话可继续」 |
| 父仍挂起则保留现场、用新根会话恢复 | ✅ 复核已由**新根会话**完成，未在被中止的子会话内继续 |
| 不重置/删除/重生成 R53 目录与证据 | ✅ 既有证据未改 |

**处置结论：** 「中止子会话 → 父 pending 正常返回」链路**实测有效**（0.1 s 量级返回明确失败）；但该链路**依赖人工**，这正是 BUG-R53-001 的核心问题。

---

## 6. 四态判定汇总（本轮最终）

| 项目 | 判定 | 依据 |
|---|---|---|
| **R53 整体（交付+验收）** | **FAIL** | 独立复核 12 项中第 5/10/11 项 FAIL |
| TASK-01 真实 2-Agent 流程 | **PASS（限定）** | 同账户、`danger-full-access`、流程层面 |
| TASK-02 故障注入 | **PASS** | 真实杀进程，注入前有运行证据 |
| TASK-02 Job 成员回收（4/4） | **PASS（严格限定）** | 仅限本次 Job PID 列表成员 |
| Worker 崩溃遗留后代回收 | **未证明** | 场景未构造；后代 2.3 s 自行排空 |
| 无逃逸后代 | **未证明** | `escapeClaim = NOT PROVEN` |
| 事件流完整/可回放 | **FAIL** | `evidencePath` 0/31；末事件后有写入；派生流含重复块 |
| 证据归档完整性 | **FAIL** | `SHA256SUMS` 包内 224/236 不可解析；缺开发路径证据；`wd-lib.ps1` 哈希写错 |
| 任务状态分离 | **FAIL** | 无「Worker COMPLETE 而 Main 独立否决」实例 |
| Bug 登记 | **PASS（真实性）** | 5 个 Bug 均有真实失败记录，未删失败证据；但 F-R53-04/05 证据指针错误 |
| **BUG-R53-001** | **OPEN / HIGH** | 本轮新增 |
| L-2 时间线可信性 | **INSUFFICIENT_EVIDENCE** | 未升级 |
| L-3 证据完整性/独立观察 | **INSUFFICIENT_EVIDENCE** | 未升级 |
| L-3 内核读取真实性 | **PASS（仅此一维）** | 不扩张 |
| L-4 | **LIMITED PASS** | 不扩大 |
| T-JOB-03 | **INSUFFICIENT_EVIDENCE** | 未升级 |
| A0 材料准备 | 完成 | 准备 ≠ 通过 |
| A0 管理员实测 | **NOT EXECUTED** | 无管理员权限 + 未获批准 |
| A1 只读盘点 | 完成（0/7） | 盘点 ≠ 通过 |
| A1 整改 | **NOT APPLICABLE** | 未批准 + 无管理员权限 |

---

## 7. 交付物清单（本轮新增/更新）

| 文件 | 性质 | 字节 |
|---|---|---|
| `BUG-R53-001_登记.md` | 新增 | 10 122 |
| `RUNTIME-53_父子会话挂起现场与处置记录.md` | 新增 | 8 876 → 9 873（补充进程快照澄清） |
| `RUNTIME-53_报告勘误记录.md` | 新增 | 见文件 |
| `RUNTIME-53_最终执行报告（补充通知轮）.md`（本文件） | 新增 | 见文件 |
| `evidence/20261205T132147Z-parent-child-hang/**` | 新增 | 15 个文件 + 目录内 `SHA256SUMS`（raw 4 / samples 4 / snapshots 3 / reviewer-session 4） |
| `RUNTIME-53_独立复核报告.md`（轮次根副本） | 新增 | 31 572 |
| `F:\DSH\review\r53-final\RUNTIME-53_独立复核报告.md` | 新增（独立 Reviewer 产出） | 31 572 |

**未改动：** `RUNTIME-53_最终执行报告.md`、`RUNTIME-53_Bug登记.md`、`RUNTIME-53_A0准备报告.md`、`RUNTIME-53_A1只读盘点报告.md`、`EVIDENCE-INDEX.md`、`review-package/**`、`impl/**`、`evidence/20261205T075325Z/**`。

---

## 8. Git 状态

```text
仓库：F:\DSH\test_demo\draft\gh-sync
分支：main（追踪 origin/main）
HEAD：88e84fa3dce2406a4d03e3e9cd43d2c94240faee
git status --porcelain：
  ?? runtime-001/rounds/RUNTIME-52-FINAL/
  ?? runtime-001/rounds/RUNTIME-53/
git diff --stat -- runtime-001/impl/watchdog/ ：空
stash：空
```

**未 commit、未 push、未 merge、未 rebase、未 checkout、未 reset。** 全部改动为 `RUNTIME-53/` 目录内的未跟踪文件。

---

## 9. 是否发生未经授权操作

| 禁止事项 | 是否发生 |
|---|---|
| 修改 Windows 账户或组 | 否 |
| 修改 ACL/DACL/SACL | 否 |
| 创建 DATA_ROOT | 否（`F:\DSH\DSH-DATA` 仍不存在） |
| 修改真实凭据 | 否（仅 `Test-Path`，未读内容） |
| 执行 A0 管理员实测 | 否 |
| 执行 A1 系统级整改 | 否 |
| 启动跨账户可写 Worker | 否 |
| 推送/合并 Git | 否 |
| 修改 `review-package/` | 否（前后哈希一致） |
| 重跑主线任务 | 否 |

**唯一需负责人知晓的操作：** 为完成独立复核，启动了一个 **headless 新根会话进程**（`DeepSeek Harness.exe --profile headless`），只读访问 `review-package/` 与轮次目录，写入仅限 `F:\DSH\review\r53-final\`。该进程已正常退出。

---

## 10. 需要负责人裁决

1. **R53 整体是否接受 FAIL？** 独立复核已判 FAIL，本报告接受。若接受，R53 应以「限定范围成果已确认 + 整体不通过」结项，而非 PASS。
2. **是否先修 5 处硬伤再复核？** 建议顺序：
   - E3（任务状态分离证明缺失）→ 需新做一个「Worker COMPLETE 但交付物不合格」的非 inject 用例；
   - E8b（派生事件流含重复块）→ 从包内移除派生流或明确标注；
   - E4（`evidencePath` 悬空）→ 补旧名→新名映射表；
   - E1/E2/E5/E6（哈希与索引错误）→ 按勘误记录更正；
   - E7（归档口径）→ 改为「清单提供路径+SHA256，时间戳来自元数据」。
3. **BUG-R53-001 是否立即排期修复？** HIGH / OPEN，建议按「反例先行」三用例开工，且不得与下一轮复核并发。
4. **A0 / A1 是否批准？** A0 需管理员权限 + 单独批准；A1 另需解决「`F:\` 根继承污染」与「无管理员权限」。
5. **是否补做「Worker 崩溃遗留后代回收」场景？** 当前实现下 Worker 子进程父死子亡，需改变 Worker 侧子进程生命周期管理才能测。

---

## 11. 本轮不主张的事（防止误读）

- 不主张 R53 通过；
- 不主张独立复核可以外推为对整个系统的安全结论；
- 不主张 TASK-01/TASK-02 的成功可以替代 L-2/L-3/T-JOB-03 的关闭；
- 不主张 BUG-R53-001 已被修复或已被规避；
- 不主张 A0/A1 有进展——两者状态与 R53 首轮报告完全一致。

---

**报告结束。**
