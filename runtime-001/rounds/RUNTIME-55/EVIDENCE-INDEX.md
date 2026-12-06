# RUNTIME-55 EVIDENCE-INDEX

本索引把每项主张映射到可复核的证据路径。所有路径相对 `runtime-001/rounds/RUNTIME-55/`。
哈希以冻结包 `SHA256SUMS` 为准（包根相对路径）。

## 1. 阶段 0：基线确认与 R54 勘误

| 主张 | 证据 |
|---|---|
| 分支/远程/工作区状态 | `RUNTIME-55_基线记录.md` §1；`git ls-remote` 输出记录于该文件 |
| R54 四套测试实跑 154（31+56+22+45） | `evidence/r54-verification/r54-lifecycle.log` / `r54-reviewer.log` / `r54-acceptance.log` / `r54-evidence.log`；各 `r54-*-test-output.json` |
| R54 冻结包 349 条、349/349 哈希通过 | `RUNTIME-54_结项勘误与发布补充.md` §2（附核查命令） |
| R54 未合并 main | `RUNTIME-55_基线记录.md` §1.1、`RUNTIME-54_结项勘误与发布补充.md` §3 |

## 2. 阶段 1：唯一只读派发入口 + 权限负向测试

| 主张 | 证据 |
|---|---|
| 唯一入口、read-only 硬编码、拒绝其他模式 | `impl/Invoke-R55Worker.ps1`；`tests/Test-R55Dispatch.ps1`（12 项）；`evidence/rc-dispatch/test-output.json` |
| 真实 read-only 拒绝（4×FS_SANDBOX_DENIED） | `evidence/rc-permission/latest-permission-negative.json`、`evidence/rc-permission/perm-20261206T175428Z/permission-negative-evidence.json` |
| 磁盘真值不变（input/other 未改、未创建） | 同上 `permission-negative-evidence.json` 的 checks |
| 派发失败落记录、非零退出、attempt 递增 | `tests/Test-R55Dispatch.ps1` 的 `IMPL-*` 断言 |

## 3. 阶段 2/3：Main 编排、生命周期接入、验收、事件

| 主张 | 证据 |
|---|---|
| NO_SPLIT/SINGLE/MULTI + 阶段屏障 + 冲突汇总 + 分类重试 | `tests/Test-R55Orchestrator.ps1`（47 项）；`evidence/rc-orchestrator/test-output.json` |
| 生命周期真实执行（deadline/无进展/heartbeat/PID复用） | `tests/Test-R55Lifecycle.ps1`（40 项）；`evidence/rc-lifecycle/test-output.json` |
| 契约 + 无 Expected 覆写 + 三态分离 + 单元素数组回归 | `tests/Test-R55Acceptance.ps1`（48 项）；`evidence/rc-acceptance/test-output.json` |
| 权威事件流/哈希链/UTC/终态/路径映射/包自锚 | `tests/Test-R55Evidence.ps1`（44 项）；`evidence/rc-evidence/test-output.json` |

## 4. 阶段 4：单 Worker 真实代码调查（场景 A）

| 主张 | 证据 |
|---|---|
| 最终成功 COMPLETED/ACCEPTED/MERGED | `evidence/main-runs/scenario-a-run4/main-run-summary.json`、`main-events.jsonl` |
| Worker 原始输出与交付 | `evidence/main-runs/scenario-a-run4/workers/A-investigate/attempt-1/{dispatch-result.json,worker.stdout.jsonl,collected/delivery.json}` |
| 真实 STALLED 现场（无进展收敛） | `evidence/main-runs/scenario-a-run1/workers/A-investigate/attempt-1/cancel-log.json` |
| 真实 429 现场 | `evidence/main-runs/scenario-a-run2/.../worker.stderr.txt` |
| 迭代记录 | `evidence/scenario-a/main-run*.log`、`task.json` |

## 5. 阶段 5：双 Worker 文档一致性（场景 B）

| 主张 | 证据 |
|---|---|
| 两 Worker 并行均 ACCEPTED/MERGED | `evidence/main-runs/scenario-b-run3/main-run-summary.json`、`main-events.jsonl` |
| Worker A 找出 4 处不一致 | `.../scenario-b-run3/workers/B-doc-consistency/attempt-1/collected/delivery.json` |
| Worker B 找出缺失文档 | `.../scenario-b-run3/workers/B-coverage/attempt-1/collected/delivery.json` |
| 输入（植入的不一致/缺失） | `evidence/scenario-b/input-A/`、`input-B/`；`task.json` |
| 迭代记录 | `evidence/scenario-b/main-run1/2/3.log` |

## 6. 阶段 6：独立 Reviewer（场景 C）

| 主张 | 证据 |
|---|---|
| Reviewer 独立新根会话、read-only、PASS | `evidence/scenario-c/run5/reviewer-result.json`（separateRootSession=true, parsedVerdict=PASS） |
| Reviewer 原始输出（含 4 findings） | `evidence/scenario-c/run5/reviewer-final.txt`、`run5/attempt-1/reviewer.stdout.jsonl` |
| Reviewer 迭代记录（run1-4 失败原因） | `evidence/scenario-c/run1..4/` 及 `run*.log` |
| Reviewer 只读承诺（未改包） | 冻结包哈希在 `SHA256SUMS`；Reviewer run 后重算一致 |

## 7. 阶段 7：冻结包与最终验收

| 主张 | 证据 |
|---|---|
| 冻结包与哈希清单 | `review-package/PACKAGE-MANIFEST.json`、`review-package/SHA256SUMS`（构建产物）、交付物根级 `SHA256SUMS`、`RUNTIME-55-PACKAGE-ANCHOR.sha256` |
| 包自检（构建时逐条比对） | `impl/build-package.ps1` 输出 `PACKAGE entries=54 verifyOk=54 verifyBad=0` |
| 可复现性（从提交 blob 重建 54/54 一致） | `impl/build-package.ps1` 在 `git archive` 导出树上重建，`SHA256SUMS` 逐行一致 |
| 最终结论 | `RUNTIME-55_最终执行报告.md` §九 |

## 8. 冻结包哈希口径

- 构建器 `impl/build-package.ps1` 直接对包内文件字节算 SHA256，写入 `SHA256SUMS`（`<sha256>\t<包根相对路径>`）与 `PACKAGE-MANIFEST.json`（path/sha256/bytes）。
- `.gitattributes` 对 `runtime-001/rounds/RUNTIME-55/**` 设 `-text`，入库不做行尾/BOM 转换，保证工作区与干净 clone 字节一致。
- 清单自身 SHA256 写入**包外**锚 `RUNTIME-55-PACKAGE-ANCHOR.sha256`。
- 复核：`Get-Content SHA256SUMS | %{ Get-FileHash }` 逐条比对，应 bad=0/missing=0。

## 9. 已知边界（不因通过而消失）

见 `RUNTIME-55_最终执行报告.md` §八：无 OS 级隔离、read-only 不隔离读、包内依赖布局（Reviewer F1）、预留参数（F2/F3）、降级未真实耗尽、Reviewer 单轮。