# RUNTIME-54 事件流与证据归档整改报告（TASK-04 / RC-10）

## 一、R53 的问题（来自 `RUNTIME-53_报告勘误记录.md`）

| 编号 | 事实 |
|---|---|
| E4 | 31 个事件中 **0 个** `evidencePath` 可解析（0/31） |
| E8b | 182 行事件只有 **145 个**唯一 `eventId`（重复 37 个） |
| 复核结论 | `SHA256SUMS` 共 236 条，仅 12 条可解析；包清单无法自证 |

另外两项流程性问题：`PACKAGE-MANIFEST.txt` 未自锚定（无法在包内自证）、
部分交付脚本在包内移动后路径失效但未登记。

## 二、整改设计（`impl/EVENTS-CONTRACT.md` → `impl/evidence/R54.Evidence.psm1`）

### 2.1 权威流只追加，且不可被重写

`New-R54EventStream` 遇到**已存在且非空**的路径直接抛错（`STREAM-no-overwrite`）。
重跑必须换路径或先归档，历史证据不会被静默覆盖——R53 里事件被反复追加写坏 ID 唯一性，正是缺这条。

### 2.2 唯一 ID + 哈希链 + 单调序号

每条事件含：`schema / eventId / runId / sequence / eventType / status / taskId / agentId /
timestampUtc / evidencePath / sha256 / fields / prevHash / eventHash`。

- `eventId` 用 `ev-<guid:N>`，进程内唯一；
- `sequence` 单调递增；
- `prevHash` 指向上一条 `eventHash`，首条为 `GENESIS`；
- `eventHash` = SHA256(本条事件的结构化 JSON)。

实测：`seq=1,2,3`；`prevHash` 链逐条相等；哈希长度 64。

### 2.3 事件时间必须来自事件本身，不能用 mtime

`timestampUtc` 由调用方传入的事件时钟生成，统一转 UTC ISO（`…Z`）。

实测（`EVENT-mtime-not-event-time`）：事件写入后把文件 mtime 改成 `2020-01-01`，
事件里的 `timestampUtc` 仍为 `2026-12-06T12:00:00.0000000Z`，不受影响。

> 附带修掉一个真实缺陷：早期实现直接 `$now.ToString('o')` 输出带 `+08:00` 偏移，
> 同一时刻会出现不同字符串，复核时难以比较。已改为统一 UTC。

### 2.4 目录改名用 PATH_MAPPING 解析，不改写历史事件

`Add-R54PathMapping -OldPath -NewPath -Reason` 写 `PATH_MAPPING` 事件；
`Resolve-R54EventEvidencePath` 按「原路径 → 映射链（支持多跳）→ 包根相对」三级解析。

实测：

- 改名后解析方式从 `DIRECT` 变 `MAPPING` 且成功（`PATH-mapping-resolves-after-rename`）；
- 连续两次改名（A→B→C）仍可解析（`PATH-multi-hop`）；
- 权威流内所有带 `evidencePath` 的事件全部可解析（`unresolved=0`）；
- 引用不存在文件的事件必须判未解析（`PATH-unknown-unresolved`）。

> 修掉的真实缺陷：早期只做「整串相等」匹配，目录改名后**子文件**一律解析失败。
> 现改为前缀匹配 + 后缀重拼，文件与目录两种映射都成立。

### 2.5 明确最终写入记录，之后拒绝追加

`Complete-R54EventStream` 追加 `EVENT_STREAM_FINALIZED`，含 `eventCount` / `lastEventHash` /
`streamSha256BeforeFinalize`；之后任何 `Add-R54AuthoritativeEvent` 抛错。

实测：`FINAL-single-final-record`（恰好 1 条）、`FINAL-append-rejected`（追加被拒）。

### 2.6 派生流不得冒充独立事件

`Copy-R54DerivedEvents` 逐行原样复制（保留原 `eventId` 与 `eventHash`），并写 `DERIVED-MANIFEST.json`：

- `derivedNature = DERIVED_COPY_NOT_AUTHORITATIVE`
- `sourceStream` + `sourceSha256`
- `derivedPath` + `derivedSha256`
- `copiedEventCount`

实测：`DERIVED-ids-and-hashes-preserved`（逐条比对原流）、`DERIVED-excludes-final-record`、
`DERIVED-no-new-ids`（不生成新 ID）。

### 2.7 包清单以包根为基准，清单自身包外锚定

`Write-R54PackageManifest` 生成：

- 每条：`path`（**包根相对**，正斜杠）/ `sha256` / `bytes` / `mode`
- `pathBase = PACKAGE_ROOT_RELATIVE`
- 自身**不列入**自身（避免自引用循环）
- 外部依赖：`path` / `sha256` / `bytes` / `acquisition` / `available`
- 不能独立运行的脚本登记 `STATIC_REVIEW_ONLY`
- 清单自身的 SHA256 写入**包外** `AnchorPath`

实测：`MANIFEST-root-relative-paths`（无绝对路径、无前导反斜杠）、
`MANIFEST-excludes-itself`、`MANIFEST-static-review-only-marked`、`MANIFEST-anchor-outside-package`。

### 2.8 一致性校验（`Test-R54PackageConsistency`）

逐项返回 `PASS` / `FAIL` / `INSUFFICIENT_EVIDENCE`，覆盖 13 项：

清单存在、可解析、`pathBase` 正确、条目全部存在、哈希全部一致、无漏列文件、
必需文件在位、清单自锚定、外部依赖可解析且哈希一致、事件流存在、`eventId` 唯一、
最终写入记录存在、事件路径全部可解析。

实测（干净包）：`verdict=PASS pass=13 fail=0 insuff=0`。

## 三、负向用例：必须失败的情形真的失败

| 注入 | 期望 | 实测 |
|---|---|---|
| 删除清单内某文件 | FAIL | `CONSISTENCY-missing-file-fails` → FAIL |
| 篡改文件内容但保留清单哈希 | FAIL | `CONSISTENCY-tampered-hash-fails` → FAIL |
| 放入未登记文件 | FAIL | `CONSISTENCY-unlisted-file-fails` → FAIL |
| 锚文件缺失 | 不得 PASS | `CONSISTENCY-missing-anchor-insufficient` → `INSUFFICIENT_EVIDENCE`，整体 verdict ≠ PASS |
| 外部依赖哈希变更 | FAIL | `CONSISTENCY-external-hash-fails` → FAIL |
| 重复 `eventId` | FAIL | `CONSISTENCY-duplicate-event-id-fails` → FAIL（`duplicates=1`） |
| 缺最终写入记录 | FAIL | `CONSISTENCY-missing-final-fails` → FAIL |

**锚缺失返回 `INSUFFICIENT_EVIDENCE` 而不是 PASS**，是本轮刻意保留的语义：
「观察不到」不等于「通过」。

## 四、测试证据

| 阶段 | 文件 | 结果 |
|---|---|---|
| RED | `evidence/rc-evidence/red-test-output.txt` | `FAIL MODULE-LOAD :: module missing`，exit 2 |
| GREEN | `evidence/rc-evidence/green-test-output.txt` | `R54-EVIDENCE-SUMMARY failures=0 total=45`，exit 0 |

45 项 = MODULE-LOAD + 8 个 EXPORT + 事件流 6 + 路径映射 5 + 最终记录 3 + 派生 5
+ 清单 5 + 一致性 12（含 7 项负向）。

## 五、本轮修掉的真实缺陷

| 缺陷 | 现象 | 修正 |
|---|---|---|
| 映射只支持整串相等 | 目录改名后子文件解析失败（`unresolved=2`） | 前缀匹配 + 后缀重拼，支持多跳 |
| 时间未归一化 | `timestampUtc` 带 `+08:00`，同刻不同串 | 统一 `ToUniversalTime().ToString('o')` |
| StrictMode 下读缺失属性 | `evidencePath` 不存在时 `PropertyNotFoundException` | 改用 `PSObject.Properties[...]` 预判 |

## 六、与验收要求的对应

| 要求 | 落地 | 证据 |
|---|---|---|
| 权威/派生分离 | `DERIVED_COPY_NOT_AUTHORITATIVE` + 独立清单 | 派生 5 项 |
| 唯一 `eventId` | GUID + 校验器查重 | 事件流 3 项、负向 2 项 |
| `evidencePath` 可解析 | 三级解析（直接/映射/包根） | 路径映射 5 项 |
| 目录改名路径映射 | `PATH_MAPPING` 多跳 | `PATH-multi-hop` |
| 明确最终写入记录 | `EVENT_STREAM_FINALIZED` + 之后拒绝追加 | 最终记录 3 项 |
| 不以 mtime 当事件时间 | 事件自带 UTC 时间，改 mtime 不影响 | `EVENT-mtime-not-event-time` |
| 包清单以包根为基准 | `pathBase = PACKAGE_ROOT_RELATIVE` | `MANIFEST-root-relative-paths` |
| 外部依赖 path+SHA256+获取方式 | `externalDeps` 四字段 | `MANIFEST-external-recorded` |
| 清单自锚定 | 包外 `AnchorPath` | `manifest.selfAnchored` |
| 无悬挂引用 / 无哈希失配 | 一致性 13 项 + 7 项负向 | `CONSISTENCY-*` |
| 不可运行脚本登记 | `STATIC_REVIEW_ONLY` | `MANIFEST-static-review-only-marked` |
| 哈希按 Git 入库字节 | 见 `RUNTIME-54_最终执行报告.md` 的哈希口径章节 | 冻结包构建记录 |

## 七、遗留

1. 本轮 45 项全部为确定性用例，未在**超大**事件流（万级）上做性能验证；哈希链是 O(n) 追加，未测吞吐上限。
2. 映射链硬限 8 跳，超限即判未解析——防止环形映射导致死循环，但极深改名链需人工归档。
3. `Test-R54PackageConsistency` 只校验「包内自洽 + 外部依赖可解析」，**不判断内容是否正确**；
   内容正确性由独立 Reviewer 的语义复核承担。
4. 冻结包的实际构建与自锚定结果见 `RUNTIME-54_最终执行报告.md`；本报告只覆盖模块级整改与测试。
