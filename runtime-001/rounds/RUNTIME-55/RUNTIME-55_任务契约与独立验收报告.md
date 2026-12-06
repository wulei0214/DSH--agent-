# RUNTIME-55 任务契约与独立验收报告（TASK-04）

## 1. 解决的问题（R54 遗留 #9）

R54 的 `Invoke-R54MainReview` 把期望值做成普通参数 `-ExpectedSum` / `-ExpectedSourceLines`，
调用方理论上可传 `-ExpectedSourceLines 999` 把 REJECTED 翻成 ACCEPTED。R55 用**任务契约 + 哈希绑定**消除该通道。

## 2. 任务契约（派发前生成并冻结）

`New-R55TaskContract` 在 Worker 派发**之前**生成契约并落盘，返回 `contractSha256`：

```text
契约内容 = {
  schema, taskId, runId, parentTaskId, splitDecision, objective,
  createdUtc,
  inputRoot, inputFileCount, inputManifestSha256, inputs[]   # 输入快照逐文件 path/sha256/bytes
  outputSchemaRef, requiredOutputFields,
  acceptance: { checks: [ {id, kind, field|value|values|pattern|min|fields} ] }
}
```

- **输入绑定**：`inputManifestSha256` 是对授权输入目录逐文件 `path:sha256;` 连成的哈希；
  验收时 Main 重算并比对，输入被改动即 FAIL。
- **契约绑定**：`contractSha256` 由契约文件字节算出；验收时 `-ContractSha256` 强制比对，不符即抛错。
- **期望值只来自契约**：`checks` 里的 `value`/`values`/`pattern`/`min`/`fields` 是唯一期望值来源。

## 3. 无覆写通道（结构性保证）

`Invoke-R55ContractAcceptance` 的参数只有
`ContractPath / ContractSha256 / DeliveryPath / NowUtc`——**没有** `ExpectedSum`、`ExpectedSourceLines`、
`Expected*`、`testMode`、`inject`、`forceVerdict`、`Injected`。`New-R55TaskContract` 也没有这些参数。

`Test-R55Acceptance.ps1` 的 `ACCEPT-no-expected-override-params` / `CONTRACT-no-expected-override-params`
用反射检查参数名，断言这些通道**不存在**。这与 R54 的报告遗留 #9 形成对照：R54 是「接受风险、记录在案」，
R55 是「结构性移除」。

## 4. 独立验收流程

```text
Invoke-R55ContractAcceptance
  1. Assert-R55ContractHash          契约哈希不符/空 → throw（证据完整性失败，非业务 REJECTED）
  2. 读交付物（UTF-8）；缺失/不可解析 → delivery.exists/delivery.parsable FAIL
  3. 重算输入 manifest                → input.manifestUnchanged
  4. 遍历 contract.acceptance.checks   → 每项记 {check, state, expected, actual, detail}
  5. New-R55AcceptanceResult           → failed=0 ⇒ ACCEPTED，否则 REJECTED（reason 列出每项实际/预期）
```

支持的检查类型（kind）：`jsonFieldEquals` / `jsonFieldIn` / `jsonFieldNonEmpty` / `jsonArrayMinLength` /
`jsonFieldMatchesRegex` / `jsonPathsSubsetOfInputs`（防伪证据路径）/ `jsonArrayOfObjectsRequireFields`。
未知 kind 一律 FAIL（不得静默通过）。

## 5. 三状态独立保存

`New-R55TaskRecord` 强制：

| 字段 | 来源 | 约束 |
|---|---|---|
| `workerStatus` | `Get-R55WorkerStatus`（只读 Worker final 帧；读不到=INCOMPLETE） | 合法值集合校验 |
| `mainVerdict` | `Invoke-R55ContractAcceptance`（契约 + 交付物） | ACCEPTED/REJECTED/INSUFFICIENT_EVIDENCE |
| `integrationStatus` | 仅 mainVerdict=ACCEPTED 才 MERGED | 非 ACCEPTED 不得 MERGED；REJECTED 必须有原因 |

Worker 自报 COMPLETE 不会、也不能决定 mainVerdict。真实反例见场景 A run3（worker=COMPLETE，但因交付
不可解析而 INSUFFICIENT_EVIDENCE）与场景 B run1（worker=COMPLETE，但契约要求的不一致项为 0 而 REJECTED）。

## 6. 确定性测试（Test-R55Acceptance.ps1，48 项全绿）

| 组 | 覆盖 |
|---|---|
| A 契约生成 | 文件落盘、SHA 可复算、输入清单、单份检查表、taskId/runId 绑定 |
| B 无覆写通道 | 反射断言无 Expected*/testMode/inject/forceVerdict |
| C 通过路径 | ACCEPTED、全 check PASS、expected/actual 逐项记录、expectationSource=CONTRACT_ONLY |
| D 拒绝路径 | sourceLines 999 → REJECTED、reason 点名 c.lines；**SEPARATION: worker COMPLETE 仍 REJECTED** |
| E 契约篡改 | 契约哈希不符抛错；空哈希被拒（不得跳过绑定） |
| F 输入改写 | input.manifestUnchanged FAIL → REJECTED |
| G 交付缺失/坏 JSON | 不判 ACCEPTED |
| H workerStatus 读取 | 无 final→INCOMPLETE、文件缺失→INCOMPLETE、final=FAILED 被尊重 |
| I 三态记录 | REJECTED 不得 MERGED、REJECTED 需原因、非法 workerStatus 抛错 |
| J 证据路径防伪 | 越权绝对路径 outside=1 判 REJECTED、findings 缺字段/空数组 FAIL |
| K 未知 kind/空 checks | 必须失败 |
| L 单元素数组回归 | 单元素数组不得解包崩溃 .Count；空数组正确判 < min |

> 组 L 是**真实运行发现的缺陷回归**：场景 B run2 中 `missingDeliverables` 只有 1 个元素，
> `if(present){@($v)}else{@()}` 把单元素数组解包成裸字符串，StrictMode 下 `.Count` 抛错。
> 修复为显式 `[object[]]@($f.value)`，并补 2 条回归断言（`ARRAY-single-element-no-throw`、`ARRAY-empty-fails-minlength`）。

## 7. 真实运行佐证（三态分离落地）

| 运行 | workerStatus | mainVerdict | integrationStatus | 说明 |
|---|---|---|---|---|
| scenario-a-run1 | INCOMPLETE | INSUFFICIENT_EVIDENCE | NOT_MERGED | 真实 STALLED，无交付 |
| scenario-a-run2 | INCOMPLETE | INSUFFICIENT_EVIDENCE | NOT_MERGED | 真实 429 |
| scenario-a-run3 | COMPLETE | INSUFFICIENT_EVIDENCE | NOT_MERGED | 交付被代码围栏污染，不可解析 |
| **scenario-a-run4** | **COMPLETE** | **ACCEPTED** | **MERGED** | 正常完成 |
| scenario-b-run1 | COMPLETE | REJECTED | NOT_MERGED | 契约要求的不一致项为 0（设计缺陷，已修正输入） |
| **scenario-b-run3** | **COMPLETE** | **ACCEPTED**（两 Worker 均） | **MERGED** | 并行正常 |

以上证明：workerStatus 与 mainVerdict 是两条独立输入，真实运行中出现过多组合。

## 8. 结论

- 期望值只来自派发前冻结的契约，无任何 Expected*/testMode/inject 覆写通道（结构性，非约定）。
- 验收逐项记录 expected/actual/state 与失败原因，可独立复现。
- 三状态分别落盘、互不替代；真实运行覆盖 COMPLETE/ACCEPTED、COMPLETE/REJECTED、COMPLETE/INSUFFICIENT_EVIDENCE 等组合。
- R54 §八 遗留 #9（期望值可覆写）在 R55 被**结构性移除**。