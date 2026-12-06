# RUNTIME-55 事件流与证据归档报告（TASK-05）

## 1. 权威事件流（Main 独占记录，复用 R54.Evidence）

Main 在 `Invoke-R55Main.ps1` 中创建 `main-events.jsonl`（`New-R54EventStream`），
全程由 Main 追加、从不改写历史行、完成后 `Complete-R54EventStream` 写 `EVENT_STREAM_FINALIZED`。
Worker 级事件另有 `attempt-*/events.jsonl`（每 attempt 一份，独立）。

**权威流事件序列（scenario-b-run3 实测类型顺序）：**

```text
TASK_RECEIVED → SPLIT_DECIDED → CONTRACT_FROZEN ×N → WORKER_DISPATCH_REQUESTED ×N
→ (WORKER_RETRY_SCHEDULED / DECLINED / EXHAUSTED，如触发)
→ WORKER_TERMINAL_OBSERVED ×N → MAIN_VERDICT ×N → MAIN_INTEGRATION → EVENT_STREAM_FINALIZED
```

## 2. 事件完整性属性（确定性测试 Test-R55Evidence.ps1，44 项全绿）

| 要求 | 验证用例 | 结果 |
|---|---|---|
| 唯一 eventId | `EV-unique-event-ids`、`EVENTS-unique-ids` | PASS |
| sequence 单调递增 | `EV-sequence-monotonic` | PASS |
| prevHash 哈希链 | `EV-prevhash-chain`（GENESIS → 逐条前序哈希） | PASS |
| 事件时间 UTC，不用 mtime | `EV-timestamp-utc-zulu`、`EV-not-file-mtime` | PASS |
| 完成后写 EVENT_STREAM_FINALIZED | `EV-finalized-record-present`、`EV-finalized-carries-count` | PASS |
| 终态后拒绝追加 | `EV-finalized-rejects-append` | PASS |
| 不覆盖非空权威流 | `EV-refuses-overwrite-nonempty` | PASS |
| 派生流不冒充权威 | `DERIVED-ids-identical-to-source`、`DERIVED-hashes-preserved`、`DERIVED-marked-not-authoritative` | PASS |
| 路径映射四态 | `MAP-direct/MAPPING/PACKAGE_RELATIVE/UNRESOLVED/NO_EVIDENCE_PATH`、`MAP-multihop-resolves` | PASS |
| 包清单路径+sha256+bytes | `PKG-entries-have-sha-and-bytes`、`PKG-path-base-relative` | PASS |
| 清单自锚定 | `PKG-anchor-matches-manifest`、`PKG-manifest-excludes-itself` | PASS |
| 一致性负向能力 | `CONS-tamper-detected`、`CONS-duplicate-eventid-fails`、`CONS-missing-final-fails` | PASS |
| 缺锚=INSUFFICIENT_EVIDENCE | `CONS-missing-anchor-insufficient` | PASS |
| 可重建完整时间线 | `TIMELINE-reconstructable`、`TIMELINE-covers-dispatch-to-final` | PASS |

## 3. 从事件流重建的任务时间线（TASK-05 要求的能力）

`TIMELINE-reconstructable` 断言：从事件流按 sequence 可还原

```text
任务创建 → 任务拆分 → 契约冻结 → Worker 派发 → Worker 启动 → Worker 运行
→ Worker 终态 → Main 验收 → Main 整合 → (Reviewer 复核) → 最终交付
```

实测重建顺序：`TASK_RECEIVED -> SPLIT_DECIDED -> CONTRACT_FROZEN -> WORKER_DISPATCH_REQUESTED ->
WORKER_STARTED -> WORKER_TERMINAL_OBSERVED -> MAIN_VERDICT -> MAIN_INTEGRATION -> (REVIEWER)`。

## 4. Worker 原始输出保留

- 每个 attempt 的 `worker.stdout.jsonl`、`worker.stderr.txt` 保留**原始字节**（UTF-8，不被改写）。
- Worker 结构化交付单独落 `collected/delivery.json`；final 帧原文落 `collected/final-frame.txt`。
- `dispatch-result.json` 记录：processId、processStartUtc、exitCode、frames、deniedCount、
  workerStatus、lifecycleStatus、deliverySha256、eventsPath、eventStreamSha256 等。

## 5. evidencePath 可解析

`Resolve-R54EventEvidencePath` 支持 DIRECT / MAPPING(多跳) / PACKAGE_RELATIVE / UNRESOLVED 四态；
`Test-R55Evidence.ps1` 断言事件流里每个非空 evidencePath 都可解析（`events.evidencePathsResolvable`，
`Test-R54PackageConsistency` 的一部分）。不可解析记为 UNRESOLVED 而不是当作有效。

## 6. 冻结交付包

冻结包由 `impl/build-package.ps1` 构建（见最终执行报告与 `SHA256SUMS`），原则：
- 清单以**包根相对路径**记录 `path + sha256 + bytes`（`Write-R54PackageManifest`）。
- 清单自身 SHA256 写入**包外**锚文件（`-PACKAGE-ANCHOR.sha256`）。
- R55 新建 `.gitattributes`：`runtime-001/rounds/RUNTIME-55/**` 的证据目录 `-text`，保原始字节。
- 包构建排除复核者的临时副本目录（`pkgcopy*`/`pkg-copy`/`repro*` 等），保证可复现。
- 哈希按入库字节（git blob）计算，见最终报告哈希口径说明。

## 7. 真实运行的事件流样本

每个真实场景的 main-run 目录下都有 `main-events.jsonl`。以 scenario-b-run3 为例，事件流含
`TASK_RECEIVED`（1）、`SPLIT_DECIDED`（1）、`CONTRACT_FROZEN`（2）、`WORKER_DISPATCH_REQUESTED`（2）、
`WORKER_TERMINAL_OBSERVED`（2）、`MAIN_VERDICT`（2）、`MAIN_INTEGRATION`（1）、`EVENT_STREAM_FINALIZED`（1）。
`main-run-summary.json` 记录 `eventStreamSha256` 与 `eventCount`。

## 8. 结论

- 权威事件流唯一、带哈希链、UTC 时间、终态冻结、可从流重建完整时间线。
- 派生流不冒充权威；路径映射四态健全；包清单自锚定、可复现。
- evidencePath 可解析；缺锚正确降级为 INSUFFICIENT_EVIDENCE。
- 全部由 44 项确定性测试 + 真实运行事件流佐证。