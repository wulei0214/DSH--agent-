# RUNTIME-54 证据索引（EVIDENCE-INDEX）

本索引说明**每个结论对应哪个证据文件**，以及如何自行复现。
所有哈希按 **Git 入库 blob 原始字节** 计算（`hashBasis=GIT_COMMITTED_BLOB_RAW`），见 `PACKAGE-MANIFEST.txt`。`runtime-001/rounds/RUNTIME-54/evidence/**` 已被 `.gitattributes` 设为 `-text`，Git 不对其做行尾规范化，证据字节与运行时字节一致。

## 一、如何复现

在仓库根执行（不需要网络、不需要真实模型）：

```powershell
# 四套确定性测试，共 150 项
powershell -NoProfile -File runtime-001/rounds/RUNTIME-54/tests/Test-R54Lifecycle.ps1
powershell -NoProfile -File runtime-001/rounds/RUNTIME-54/tests/Test-R54Reviewer.ps1
powershell -NoProfile -File runtime-001/rounds/RUNTIME-54/tests/Test-R54Acceptance.ps1
powershell -NoProfile -File runtime-001/rounds/RUNTIME-54/tests/Test-R54Evidence.ps1
```

期望末行分别为：

```
R54-LIFECYCLE-SUMMARY failures=0 total=27
R54-REVIEWER-SUMMARY failures=0 total=56
R54-ACCEPTANCE-SUMMARY failures=0 total=22
R54-EVIDENCE-SUMMARY failures=0 total=45
```

校验本包完整性：

```powershell
# 清单条目哈希 vs 实际文件（包根内执行）
$m = Get-Content PACKAGE-MANIFEST.txt -Raw | ConvertFrom-Json
$bad = 0
foreach ($e in $m.entries) {
  $p = $e.path -replace '/','\'
  if (-not (Test-Path $p)) { $bad++; continue }
  if ((Get-FileHash $p -Algorithm SHA256).Hash -ne $e.sha256) { $bad++ }
}
"entries=$($m.entryCount) bad=$bad"

# 清单自锚定（锚文件在包外）
# 锚文件：runtime-001/rounds/RUNTIME-54-PACKAGE-ANCHOR.sha256
```

## 二、按任务索引

### TASK-01 生命周期（BUG-R53-001）

| 结论 | 证据 |
|---|---|
| 接口约定（deadline / 无进展 / 终态 / 取消四要素） | `impl/LIFECYCLE-CONTRACT.md` |
| 实现 | `impl/lifecycle/R54.Lifecycle.psm1` |
| 测试 RED（模块缺失，exit 2） | `evidence/rc-lifecycle/red-test-output.txt` |
| 测试 GREEN（27/27） | `evidence/rc-lifecycle/green-test-output.txt` |
| 逐项结果（含每用例 detail） | `evidence/rc-lifecycle/test-output.json` |
| 真实进程受控收敛 | `evidence/integration-real/child-state.json`、`parent-result.json` |
| 真实进程被杀后收敛 + 取消字段 | `evidence/integration-real/cancel-log-killed.json` |
| 修复说明 | `BUG-R53-001_修复记录.md` |

### TASK-02 Reviewer 可靠性（BUG-R53-002）

| 结论 | 证据 |
|---|---|
| 接口约定（9 个导出） | `impl/REVIEWER-CONTRACT.md` |
| 实现 | `impl/reviewer/R54.Reviewer.psm1` |
| 修复前原始证据（29 文件，哈希全对） | `evidence/BUG-R53-002-original/`（含 `SOURCE-HASHES.json`） |
| 缺陷登记 | `BUG-R53-002_登记.md` |
| 测试 RED | `evidence/rc-reviewer/red-test-output.txt` |
| 测试 GREEN（56/56） | `evidence/rc-reviewer/green-test-output.txt` |
| RC-4 重试耗尽终态 | `evidence/rc-reviewer/rig-rc4/reviewer.exit.json`、`reviewer-events.jsonl` |
| RC-7 一次有界降级 | `evidence/rc-reviewer/rig-rc7/reviewer-events.jsonl`（`MODEL_SWITCH`） |
| RC-7b 不越界切换 | `evidence/rc-reviewer/rig-rc7b/reviewer-events.jsonl` |
| RC-6 断点恢复 + 去重 | `evidence/rc-reviewer/rig-rc6/{findings.jsonl,checkpoint.json,reviewer-events.jsonl}` |
| checkpoint 原子写 | `evidence/rc-reviewer/rig-checkpoint/` |
| 进程死亡 / 输出冻结 | `evidence/rc-reviewer/rig-rc5/`、`rig-frozen/` |
| 修复说明 | `BUG-R53-002_修复记录.md` |
| 断点恢复专项 | `RUNTIME-54_Reviewer断点恢复报告.md` |

### TASK-03 任务状态分离

| 结论 | 证据 |
|---|---|
| 接口约定 + 纯函数 | `impl/ACCEPTANCE-CONTRACT.md`、`impl/acceptance/R54.Acceptance.psm1` |
| 测试 RED | `evidence/rc-acceptance/red-test-output.txt` |
| 测试 GREEN（22/22） | `evidence/rc-acceptance/green-test-output.txt` |
| 确定性 ACCEPTED | `evidence/rc-acceptance/rig-accepted/{main-review.json,task-final.json}` |
| 确定性 REJECTED | `evidence/rc-acceptance/rig-rejected/{main-review.json,task-final.json}` |
| **真实流程 A：COMPLETE→ACCEPTED** | `evidence/task03-real/accepted/` |
| ↳ Worker 完整输出 | `worker.stdout.jsonl`（33 帧） |
| ↳ Worker 自报 | `worker-final.json` → `{"status":"COMPLETE"}` |
| ↳ Main 检查 | `main-review.json` → `mainVerdict=ACCEPTED`，7/7 PASS |
| ↳ 三字段落盘 | `task-final.json` → `COMPLETE / ACCEPTED / MERGED` |
| ↳ 交付物与哈希 | `out/summary.json`、`out/artifact.txt`、`deliverable-hashes.json` |
| **真实流程 B：COMPLETE→REJECTED** | `evidence/task03-real/rejected/` |
| ↳ Worker 自报 | `worker-final.json` → `{"status":"COMPLETE"}` |
| ↳ Main 检查 | `main-review.json` → `mainVerdict=REJECTED`，失败项 `content.sourceLinesIsExpected` |
| ↳ 三字段落盘 | `task-final.json` → `COMPLETE / REJECTED / NOT_MERGED` |
| ↳ 不合格交付物 | `out/summary.json`（`sourceLines=999`） |
| 验证报告 | `RUNTIME-54_任务状态分离验证报告.md` |

### TASK-04 事件流与证据归档

| 结论 | 证据 |
|---|---|
| 接口约定（8 个导出） | `impl/EVENTS-CONTRACT.md` |
| 实现 | `impl/evidence/R54.Evidence.psm1` |
| 测试 RED | `evidence/rc-evidence/red-test-output.txt` |
| 测试 GREEN（45/45） | `evidence/rc-evidence/green-test-output.txt` |
| 权威流示例（哈希链） | `evidence/rc-evidence/rig/events.jsonl` |
| 派生流 + 派生清单 | `evidence/rc-evidence/rig/derived/{events-slice.jsonl,DERIVED-MANIFEST.json}` |
| 映射后仍可解析 | `evidence/rc-evidence/rig/third-name/proof.txt` |
| 负向：重复 ID / 缺最终记录 | `evidence/rc-evidence/rig/package/{dup-events.jsonl,nofinal-events.jsonl}` |
| 整改报告 | `RUNTIME-54_事件流与证据归档整改报告.md` |

### TASK-05 故障注入与回归

| 结论 | 证据 |
|---|---|
| RC-1..RC-10 机器可读全表 | `evidence/RC-TABLE.json` |
| RC 表生成日志 | `evidence/rc-table.log` |
| 真实模型集成验证（9/9，1 次调用） | `evidence/integration-real/integration-summary.json` |
| 集成运行日志 | `evidence/integration-real/run.log` |
| ASAR 内实现检索（定位重试/子代理代码） | `evidence/dsh-asar-search.txt` |
| headless 可行性探针 | `evidence/headless-probe2/` |
| 故障注入报告 | `RUNTIME-54_故障注入与恢复报告.md` |

## 三、环境与基线证据

| 结论 | 证据 |
|---|---|
| 仓库/分支/HEAD、R53 证据哈希、远程推送未执行 | `evidence/baseline-probe.json`、`RUNTIME-54_基线记录.md` |
| headless CLI 真实路径 | `RUNTIME-54_基线记录.md` 第 58 行 |
| headless 可用 provider（无 `tengxun`） | `evidence/task03-real/dispatch-accepted.log`（`NO_ADAPTER` 记录） |

## 四、包完整性证据

| 结论 | 证据 |
|---|---|
| 清单（path/sha256/bytes/mode，包根相对） | `PACKAGE-MANIFEST.txt` |
| 清单条目全表 | `SHA256SUMS` |
| 清单自身哈希（包外锚定） | `../RUNTIME-54-PACKAGE-ANCHOR.sha256`（**包外**） |
| 构建方式与哈希口径 | `impl/build-package.ps1` 顶部注释 |

## 五、阅读顺序建议（给独立复核者）

1. `RUNTIME-54_基线记录.md` — 先确认起点事实与边界；
2. `RUNTIME-54_最终执行报告.md` — 全局结论与遗留；
3. 四个 `evidence/rc-*/green-test-output.txt` — 亲手跑一遍测试；
4. `evidence/RC-TABLE.json` — 逐项看修复前/后证据并列；
5. `evidence/task03-real/{accepted,rejected}/main-review.json` — 验证状态分离；
6. `PACKAGE-MANIFEST.txt` + 锚文件 — 验证包完整性与自锚定。

## 六、明确的证据缺口（不掩饰）

| 缺口 | 说明 |
|---|---|
| 无 OS 级隔离证据 | 全部执行在同一 Windows 账户，未做跨账户/ACL/Job Object 回收验证；本轮授权范围也不含这些操作 |
| 无长时浸泡数据 | 未做小时级稳定性测试 |
| 真实模型覆盖面窄 | 只覆盖「正常完成」与「进程被杀」，未在真实 429/超时下跑完整降级链路 |
| 无独立复核结论 | 见 `RUNTIME-54_独立复核报告.md`（由独立新根 Reviewer 出具，本包不代它下结论） |

## 七、独立复核与变异测试

> **版次提示**：独立复核验证的是 `entryCount=207`（清单 SHA256 `86210FDF…`）的版本；
> 本索引对应 `entryCount=288`（清单 SHA256 `26B32A21…`）。差异为复核后追加的变异测试与复核原始会话证据，
> **这部分未经独立复核**。详见 `RUNTIME-54_最终执行报告.md` §7.2.0。

| 结论 | 证据 |
|---|---|
| 独立 Reviewer 复核结论（PASS，新根会话、非子代理、只读） | `RUNTIME-54_独立复核报告.md`（SHA256 `753249B81679EC86695EBA3C8E8A81B755DBC6D9D5DFBBAC580D964A6C5E78D4`） |
| Reviewer 原始会话输出（380+ 帧，含其逐项核查过程） | `reviewer-run/reviewer.stdout.jsonl` |
| Reviewer 运行元数据 | `reviewer-run/reviewer-process.json`、`reviewer.pid` |
| 行为级变异测试（回应「红基线偏弱」） | `RUNTIME-54_变异测试记录.md` |
| 变异体源码与结果 | `evidence/rc-lifecycle/mutation/`、`evidence/rc-reviewer/mutation/` |
| 前几轮被限流/超时中止的 Reviewer 记录 | `reviewer-run-attempt1..6/`（如实保留，不删除） |
| 包内只读复核脚本与结果 | `impl/review-readonly.ps1`、`reviewer-run/readonly-review.json` |