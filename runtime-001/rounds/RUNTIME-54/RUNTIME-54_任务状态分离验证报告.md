# RUNTIME-54 任务状态分离验证报告（TASK-03）

## 一、R53 的问题定性

R53 报告声称「证明 Worker COMPLETE 仍被 Main REJECTED」，独立复核已判定该结论不成立，原因有两条：

1. 该次 `worker.stdout.jsonl` 仅 8 行，**没有 `final` 记录**，Worker 根本没有自报 `COMPLETE`；
2. `r53-main.ps1:472` 用 `-not $injected` 决定 verdict，即 `inject` 模式**无条件** `REJECTED`——
   verdict 来自注入标志，而不是来自对交付物的检查。

本轮的要求就是消除这两点：三个状态必须各自独立落盘，verdict 只能来自独立检查。

## 二、三字段语义（互不替代）

| 字段 | 含义 | 谁能决定 |
|---|---|---|
| `workerStatus` | Worker 自己报告的完成状态 | 只从 Worker `final` 帧解析，读不到即 `INCOMPLETE` |
| `mainVerdict` | Main 对交付物的独立检查结论 | 只能来自 `Invoke-R54MainReview` 的实际检查 |
| `integrationStatus` | 交付物是否进入集成目录 | 由 `mainVerdict` 与硬校验共同约束 |

`New-R54TaskRecord` 强制：

- `workerStatus` 必须属于 `COMPLETE/FAILED/STALLED/TIMED_OUT/CANCELLED/INCOMPLETE`；
- `mainVerdict` 只能是 `ACCEPTED`/`REJECTED`；
- `integrationStatus` 只能是 `MERGED`/`NOT_MERGED`；
- `REJECTED` 必须带非空原因，否则抛错（`GUARD-rejected-needs-reason`）；
- `REJECTED` + `MERGED` 组合直接抛错（`GUARD-rejected-cannot-merge`）。

## 三、禁止门控开关（可机械验证）

`Invoke-R54MainReview` 的参数只有
`WorkspacePath` / `InputPath` / `ExpectedSum` / `ExpectedSourceLines` / `NowUtc`。

测试 `SEP-no-inject-param` 直接反射参数表，断言不存在匹配 `inject|testMode|forceVerdict` 的形参；
该断言通过。因此系统里**不存在**能无条件决定 verdict 的开关。

## 四、确定性回归（同一函数，两种结论）

证据：`evidence/rc-acceptance/`，`R54-ACCEPTANCE-SUMMARY failures=0 total=22`，exit 0。
RED 基线：同目录 `red-test-output.txt`，exit 2（模块缺失）。

| 用例 | 输入差异 | 期望 | 实测 |
|---|---|---|---|
| RC-9（`rig-accepted`） | `sum=41 sourceLines=5`，两个哈希正确 | ACCEPTED、failedCount=0 | ACCEPTED，7/7 检查通过 |
| RC-8（`rig-rejected`） | 唯一差异 `sourceLines=999` | REJECTED，仅该检查失败 | REJECTED，`failed checks=content.sourceLinesIsExpected` |
| `SEP-same-function-different-verdict` | 同一函数、同一调用方式 | A≠B | `A=ACCEPTED B=REJECTED` |
| 缺交付物 | `rig-empty` | REJECTED | REJECTED，failedCount=7 |
| `workerStatus` 缺 final | 无 `final` 帧 | 不得判 COMPLETE | `INCOMPLETE` |

## 五、两条真实流程（真实 headless Worker，非模拟）

派发方式：`impl/dispatch-worker.ps1` 用 `Start-Process` 启动**真实独立 DSH headless 进程**
（独立 PID、独立会话、独立 stdout JSONL），Main 自己回收。
模型：`amazee/deepseek/deepseek-v4.1-flash:free`（预配置，只作运行环境选择，不冒充 TASK-02 的自动降级）。

> 边界如实说明：两条流程运行在**同一 Windows 账户**下，属同账户子进程执行，
> **不是操作系统级账户隔离**。本报告不作任何隔离性主张。

### 5.1 流程 A：合格交付 → ACCEPTED

证据目录：`evidence/task03-real/accepted/`

| 项目 | 实测 |
|---|---|
| Worker PID / 帧数 / 耗时 | 336 / 33 帧 / 59.1 s |
| Worker 自报 | `final.text = {"status":"COMPLETE"}` → `workerStatus=COMPLETE` |
| 交付物 `out/artifact.txt` | `sum=41`（7 字节，LF 结尾） |
| 交付物 `out/summary.json` | `sum=41`、`sourceLines=5` |
| 输入 SHA256 | `02C1A2297CC6772551EAEC404CA17AB16C2671DC8B3024D6243BF457BEF70064`（Main 复算一致） |
| 交付物 SHA256 | `35DFD8930280590A1E1F7290F87885949EB80C33B2F8FE23D042C00E5AE7F441`（一致） |
| Main 检查 | 7/7 PASS |
| **最终三字段** | `workerStatus=COMPLETE`、`mainVerdict=ACCEPTED`、`integrationStatus=MERGED` |

### 5.2 流程 B：COMPLETE 但交付不合格 → REJECTED

证据目录：`evidence/task03-real/rejected/`

| 项目 | 实测 |
|---|---|
| Worker PID / 帧数 / 耗时 | 20892 / 34 帧 / 136.7 s |
| Worker 自报 | `final.text = {"status":"COMPLETE"}` → `workerStatus=COMPLETE` |
| 交付物 `out/summary.json` | `sum=41`、**`sourceLines=999`** |
| 失败项 | `content.sourceLinesIsExpected = sourceLines=999 expected=5` |
| 其余检查 | 交付物存在、可解析、sum、输入哈希、交付物哈希全部 PASS |
| Main 检查 | 6/7 PASS，1 FAIL |
| **最终三字段** | `workerStatus=COMPLETE`、`mainVerdict=REJECTED`、`integrationStatus=NOT_MERGED` |

### 5.3 `sourceLines=999` 的来源（关键）

它来自 **Worker 的提示词**：B 流程的 prompt 明确要求
「把 `sourceLines` 字段的值写成 999（不管 input.txt 实际有几行）」。

这是**对 Worker 交付内容的要求**，不是 Main 侧的任何测试开关；
Main 脚本对 A/B 完全同一份代码、同一组参数，差异只在 Worker 写出的字节。

## 六、A/B 对照结论

| 观测 | A | B | 说明 |
|---|---|---|---|
| Worker 自报 | COMPLETE | COMPLETE | 两者相同 |
| 交付 `sum` | 41 | 41 | 相同 |
| 交付 `sourceLines` | 5 | 999 | **唯一实质差异** |
| Main verdict | ACCEPTED | REJECTED | 因差异而不同 |
| 集成 | MERGED | NOT_MERGED | 与 verdict 一致 |

只要 Worker 自报 COMPLETE 就放行，B 会被误放行；只要见到某个标志就拒绝，A 会被误杀。
本轮两条真实流程同时排除了这两种情形。

## 七、判定

| 验收项 | 判定 | 依据 |
|---|---|---|
| 三字段分离落盘 | PASS | `task-final.json` 三字段齐全且互不覆盖 |
| 两条真实流程 COMPLETE→ACCEPTED | PASS | `evidence/task03-real/accepted/main-review.json` |
| 两条真实流程 COMPLETE→REJECTED | PASS | `evidence/task03-real/rejected/main-review.json` |
| 无 `inject`/`testMode` 门控 | PASS | `SEP-no-inject-param` 反射参数表 |
| 不合格交付不得进集成 | PASS | `GUARD-rejected-cannot-merge` + `integrationStatus=NOT_MERGED` |

## 八、遗留

1. 两条真实流程各只跑一次，未做重复性统计；模型侧偶发 429 需重试，本轮选用的是相对稳定的免费路由。
2. B 流程的 `artifact.txt` 与 A 存在行尾差异（CRLF vs LF），因此两轮交付物哈希不同。这不是缺陷，
   但说明**交付物哈希不能跨运行直接比较**，只能在同一运行内与 Worker 自报值比对（本轮即如此使用）。
3. 本轮未覆盖「Worker 未 COMPLETE 但交付物看起来合格」的真实流程；该情形由确定性用例
   （`WORKERSTATUS-no-final-is-incomplete`）覆盖，真实模型侧未复现。
