# RUNTIME-54 最终执行报告

## 一、本轮定位

执行《RUNTIME-54 正式执行任务书 V1.0（P0/P1）》。三条不可逾越的边界：

1. **不重跑 R53**，只引用 R53 已冻结的事实与证据；
2. **不追认 R53 PASS**——R53 的独立复核结论维持 FAIL，本报告不改判；
3. **不推送远程**（`git push` 未执行，见基线记录「远程推送 未执行」）。

## 二、环境与基线

| 项目 | 值 |
|---|---|
| DSH Desktop | `44.7.0` / Electron `44.7.0` / Node `24.21.0` |
| 安装路径 | `F:\DeepSeek Harness` |
| 仓库 | `F:\DSH\test_demo\draft\gh-sync`，分支 `feature/runtime-54` |
| 起始 HEAD | `07e154615192f38dfd1a90c5c0ae47261e10f7b0`（= origin/main） |
| headless CLI | `resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js` |
| headless 可用 provider | `amazee` / `nvidia` / `runcrate`（**无 `tengxun`**，与桌面 profile 不同） |

详见 `RUNTIME-54_基线记录.md` 与 `evidence/baseline-probe.json`。

## 三、任务执行结果总览

| TASK | 内容 | 判定 | 关键证据 |
|---|---|---|---|
| TASK-01 | BUG-R53-001 生命周期（deadline / 无进展 / 终态 / 取消传播） | **PASS** | `evidence/rc-lifecycle/green-test-output.txt`（27/27） |
| TASK-02 | BUG-R53-002 Reviewer 可靠性（终态/分类重试/有界降级/断点恢复/巡检） | **PASS** | `evidence/rc-reviewer/green-test-output.txt`（56/56） |
| TASK-03 | workerStatus / mainVerdict / integrationStatus 分离 + 两条真实流程 | **PASS** | `evidence/task03-real/{accepted,rejected}/` |
| TASK-04 | 事件流与证据归档（唯一 ID/哈希链/路径映射/自锚定清单） | **PASS** | `evidence/rc-evidence/green-test-output.txt`（45/45） |
| TASK-05 | RC-1..RC-10 回归 + 一次短时真实模型集成验证 | **PASS** | `evidence/RC-TABLE.json`（10/10）、`evidence/integration-real/`（9/9） |
| TASK-06 | Main 独立验收 + 冻结包 + 独立 Reviewer 复核 | **PASS（限定）**：207 条版本复核通过；288 条版本中 81 条为复核后追加、未经独立复核（见 §7.2.0） | `RUNTIME-54_独立复核报告.md`（SHA256 `753249B8…78D4`） |

## 四、代码与测试交付

### 4.1 实现（`impl/`）

| 文件 | 作用 | 导出 |
|---|---|---|
| `lifecycle/R54.Lifecycle.psm1` | 生命周期控制器 | 6 |
| `reviewer/R54.Reviewer.psm1` | Reviewer 可靠性 | 9 |
| `acceptance/R54.Acceptance.psm1` | Main 独立验收纯函数 | 3 |
| `evidence/R54.Evidence.psm1` | 事件流与证据归档 | 10 |
| `LIFECYCLE-CONTRACT.md` / `REVIEWER-CONTRACT.md` / `ACCEPTANCE-CONTRACT.md` / `EVENTS-CONTRACT.md` | 接口约定 | — |
| `dispatch-worker.ps1` | 真实 headless Worker 派发 | — |
| `run-task03-acceptance.ps1` | 两条真实流程的 Main 验收 | — |
| `run-integration-real.ps1` | 真实进程集成验证 | — |
| `build-rc-table.ps1` | RC 回归表生成 | — |
| `search-asar.cjs` | ASAR 有界搜索工具 | — |

### 4.2 测试（`tests/`，确定性，零真实模型）

| 套件 | 用例数 | 结果 | RED 基线 |
|---|---|---|---|
| `Test-R54Lifecycle.ps1` | 27 | failures=0 exit 0 | exit 2（模块缺失） |
| `Test-R54Reviewer.ps1` | 56 | failures=0 exit 0 | exit 2 |
| `Test-R54Acceptance.ps1` | 22 | failures=0 exit 0 | exit 2 |
| `Test-R54Evidence.ps1` | 45 | failures=0 exit 0 | exit 2 |
| **合计** | **150** | **全通过** | **四套均有真实 RED** |

RED 的做法是把 `-ModulePath` 指向不存在的 `__absent__` 路径，得到 exit 2 +
`FAIL MODULE-LOAD :: module missing`。这证明断言能捕获「实现不存在」，而不是空跑通过。

## 五、TASK-06 执行与结项口径

### 5.1 Main 侧已完成的独立检查

- 全部 Worker 交付物存在且可解析（本报告中「Worker」指真实独立 headless 进程，非虚构 agent）；
- 四套测试由 Main 亲自执行（不是采信 Worker 自报），结果全绿；
- 两条真实流程的 `mainVerdict` 由 `Invoke-R54MainReview` 实际读取交付物得出，A/B 同一份代码；
- RC-1..RC-10 表由 Main 生成，每项并列修复前失败证据与修复后证据。

### 5.2 冻结包

构建方式与产物见 `PACKAGE-MANIFEST.txt`、`SHA256SUMS`、`EVIDENCE-INDEX.md`。
清单以**包根相对路径**记录 `path + sha256 + bytes`，清单自身的 SHA256 写入包外锚文件。

### 5.3 哈希口径（本轮经两次修正，如实记录）

第一版错误地把「工作区字节」当「入库字节」：用 `git checkout-index` 导出，
但该命令会做 smudge/eol 转换，对未被 `.gitattributes` 声明 `eol=lf` 的文件
（`.ps1/.psm1/.yml/.pid/.log` 等 26 个）输出的是工作区 CRLF，而清单却声明
`hashBasis=GIT_COMMITTED_BYTES_LF`——**声明与实际不符**。该缺陷由独立 Reviewer 发现。

第二版改用 `git cat-file blob` 取原始 blob，口径名实相符了，但暴露出更深的问题：
证据文件（`task03-real` 的 input/artifact/summary）在运行时是 **CRLF 原始字节**，
`deliverable-hashes.json` 记录的也是原始字节哈希（`input.txt` 19 字节 / `02C1A229…`），
而 `.gitattributes` 把 `*.txt/*.json` 规范化成 LF 后，包内证据变成 14 字节 / `B47D9…`——
**证据字节与它自己的哈希记录脱钩**，在冻结包上重跑验收会把 ACCEPTED 翻成 REJECTED。

最终修正：

- `.gitattributes` 增加 `runtime-001/rounds/RUNTIME-54/evidence/** -text`，
  **证据目录保留原始字节**（这是运行时证据，不可被行尾规范化改写）；
- 用 `git add --renormalize` 重新入库 134 个证据文件；
- 清单哈希 = `git cat-file blob` 原始字节，包内文件即这些字节，包内自洽；
- `hashBasis` 标记改为 `GIT_COMMITTED_BLOB_RAW`。

复核验证：包内 207 条哈希 207/207 匹配、`input.txt` 恢复为 19 字节 / `02C1A229…`、
accepted/rejected 的 12 个交付物哈希与 `deliverable-hashes.json` 全部一致。

### 5.4 结项声明（严格措辞）

- **Worker COMPLETE ≠ Main ACCEPTED ≠ Integration MERGED**：三者分别落盘、互不替代，
  本轮的 B 流程就是 `COMPLETE + REJECTED + NOT_MERGED` 的真实实例。
- **Reviewer 未完成前，R54 不得宣告最终通过**：独立 Reviewer 已于本轮出具报告并判 PASS，
  结论见 `RUNTIME-54_独立复核报告.md`；该报告为**新根会话、非子代理、只读**产出，Main 未代写。
- **同账户执行不得描述为操作系统级隔离**：本轮的「多 Agent」是 Main 自己派发的真实独立 headless 进程，
  运行在**同一 Windows 账户**下，属同账户子进程执行；应用层的目录/提示词/权限预设约束**不是** OS 边界。

## 六、成本与真实模型调用

按要求「不要求 R54 每个 TASK 都启动一次真实模型」：

| TASK | 真实模型调用 |
|---|---|
| TASK-01 | 0（全部确定性注入） |
| TASK-02 | 0 |
| TASK-04 | 0 |
| TASK-03 | 2 次有效（A/B）+ 2 次路由探测失败 |
| TASK-05 | 1 次（集成验证收尾） |

探测失败已如实记录：`NO_ADAPTER`（headless 无 `tengxun`）、`503 provider_unavailable`（`amazee` 该模型不可用），
均见 `evidence/task03-real/` 下的日志与 stdout。

## 七、本轮修掉的真实缺陷（不是测试写错）

| # | 缺陷 | 后果 | 修正 |
|---|---|---|---|
| 1 | `Wait-R54Child` 在 `ProgressProbe` 无返回值时把 tracker 冲成 `$null` | 后续属性访问炸错 | 加返回值判定 |
| 2 | 父侧取消无条件写 `CANCELLED` | 抹掉子侧已达成 `FAILED` | 仅当子侧仍 `RUNNING` 才置 `CANCELLED` |
| 3 | 真实集成把「进程退出」一律当失败 | 真实 `COMPLETE` 被记成 `FAILED` | 先读 Worker final 的 status |
| 4 | 进度计数器在脚本作用域 | `&` 调用后不可见，永远判无进展 | 改引用类型 hashtable |
| 5 | 读子进程 stdout 撞独占锁 | `IOException` 直接中断 | `FileShare.ReadWrite` |
| 6 | `Get-R54FindingIds` 返回值被管道展开 | 空集合变 `$null`、单元素退化 | 一元逗号 `return , $ids` |
| 7 | `Write-R54ReviewerExit` 返回值泄漏 | 调用方拿到数组，字段取不到 | 调用处 `$null =` |
| 8 | 路径映射只做整串相等 | 目录改名后子文件全失效 | 前缀匹配 + 后缀重拼 + 多跳 |
| 9 | 事件时间带本机时区偏移 | 同刻不同串，难以比对 | 统一 UTC `Z` |
| 10 | RC 表 `ConvertTo-Json -Depth 8` | 近 300 KB、数分钟不返回 | 改 `-Depth 4` |
| 11 | RC 表路径基准用 `$RoundRoot` | RC-8/RC-9 误判 FAIL | 改用 `$ev` |
| 12 | 脚本缺 UTF-8 BOM | PS 5.1 按 GBK 解析中文注释，语法被破坏 | 所有 `.ps1/.psm1` 补 BOM |
| 13 | 清单「入库字节」声明与实际不符 | `checkout-index` 输出 CRLF，与 `GIT_COMMITTED_BYTES_LF` 不符（独立 Reviewer 发现） | 改 `git cat-file blob` 取原始 blob |
| 14 | 证据字节被 Git 规范化 | 证据 CRLF 运行时字节被转 LF，与其自身哈希记录脱钩，包上重跑会把 ACCEPTED 翻成 REJECTED | `.gitattributes` 对证据目录设 `-text` + `--renormalize` |
| 15 | 无界校验缺失无回归防护 | 删掉 deadline 正值校验后原 27 项断言全绿（变异测试发现） | 补 4 条构造期拒绝断言，用例增至 31 |

## 七之二、独立复核意见的处置

### 7.2.0 必须先读：复核范围与当前包版本不一致（如实披露）

| 项 | 数值 |
|---|---|
| 独立 Reviewer 实际复核的清单 | `entryCount=207`，清单 SHA256 `86210FDF856AC9AB2A2354C0B13861981B4B48F6E99AC616C1B3FE8C00EB91F3` |
| 当前冻结包清单 | `entryCount=288`，清单 SHA256 `26B32A2149E23B81A3AFE2B15006C81B69FADD56A851BF08FB770BC773FCA190` |

**差异原因**：复核发生在 `1cfeaeb` 时刻；其后为回应复核意见，追加了
`RUNTIME-54_变异测试记录.md`、`evidence/rc-{lifecycle,reviewer}/mutation/`（变异体与结果）
以及 `reviewer-run*/`（复核原始会话证据），包条目由 207 增至 288。

**这意味着什么（不作淡化）**：

- 复核报告的 PASS **只覆盖 207 条版本**，不覆盖其后新增的 81 条内容；
- 新增内容中，`RUNTIME-54_变异测试记录.md` 是对复核意见的回应，属**被复核对象之后的新增论证**，
  其结论（4 个变异体、1 处缺口已补）由 Main 自证，**未经独立复核**；
- 但因上游 429 限流严重（前 6 轮才产出 1 份报告），本轮未再追加一轮复核；
- 因此：**「独立复核 PASS」的准确表述是「对 207 条版本复核通过，288 条版本中 207 条经复核、
  81 条为复核后追加且未经独立复核」。** 下游若要求全包复核，需另起一轮。

### 7.2.1 复核意见逐条处置

独立 Reviewer 总体判 **PASS**，同时提出 5 条非阻断问题。逐条处置：

| # | 复核意见 | 处置 |
|---|---|---|
| 1 | 包内占位文件与真实报告同名，可能被误取 | **已解决**：用 Reviewer 真实报告替换交付件 `RUNTIME-54_独立复核报告.md`（SHA256 `753249B8…78D4`），占位件不再作为交付物存在 |
| 2 | Lifecycle/Reviewer 红基线偏弱（仅模块缺失） | **已补强**：新增 `RUNTIME-54_变异测试记录.md`，用 4 个可加载的行为级变异体验证；其中 1 个暴露真实缺口并已补断言 |
| 3 | `ExpectedSum`/`ExpectedSourceLines` 可被调用方覆写 | **接受，如实保留**：属设计取舍（同一函数需支持不同任务），包内两条真实流程均用默认值 41/5，未观察到滥用。不改为常量是因为会牺牲函数通用性；风险已记录在案 |
| 4 | checkpoint 原子性仅文件级，无 fsync | **接受**：文档未夸大为「崩溃安全」，仅声明「写失败旧文件保持原样」，该声明已由 `CHECKPOINT-previous-intact` 实测支持 |
| 5 | 两套测试未独立复跑 | **已由 Main 复跑**：复核后 Main 重跑全部四套（31/56/22/45 全绿），但**不冒充 Reviewer 复跑**，差异如实保留 |

## 八、遗留问题（如实列出，不隐瞒）

1. **无 OS 级隔离**：全部执行在同一账户，未做跨账户/ACL/Job Object 级别的回收验证。
   本轮授权范围也不包含创建账户、改 ACL、建 `F:\DSH\DSH-DATA`。
2. **无长时间浸泡**：上限行为由注入时钟 + 真实短进程共同覆盖，未做小时级稳定性测试。
3. **降级只允许 0/1 次切换**：这是本轮边界，备选也失败即终态 `FAILED`，不是高可用方案。
4. **恢复以 run 目录为粒度**：不支持跨目录/跨机器迁移，`reviewer.run.json` 存绝对路径。
5. **内容正确性不由一致性校验负责**：`Test-R54PackageConsistency` 只校验包内自洽与外部依赖可解析，
   语义正确性由独立 Reviewer 承担。
6. **真实模型验证覆盖面窄**：只覆盖「正常完成」与「进程被杀」，未在真实 429/超时下跑完整降级链路。
7. **未处理的历史安全问题**：按用户明确要求，本轮不要求关闭全部历史安全问题；未整改项不因本轮而消失。
8. **变异测试覆盖不穷尽**：只对 4 个关键不变量做了变异，未对错误分类映射、finding 去重、
   路径映射多跳、包清单漏列检测等逐项变异；未做变异得分统计（样本太小无统计意义）。
9. **`ExpectedSum`/`ExpectedSourceLines` 仍是可传参**：调用方理论上可传 `-ExpectedSourceLines 999`
   使结论翻转；包内真实流程用默认值、未观察到滥用，但这是残留设计风险（复核第 5 节第 3 条）。
10. **Reviewer 复核轮次多次中止**：因上游 429 限流与过度深挖，实际跑了 6 轮才产出报告
    （前 5 轮证据保留在 `reviewer-run-attempt1..6/`）。最终产出报告的那一轮只完成了部分核查
    （4 套测试中独立复跑 2 套），其未覆盖项已在该报告第 7 节自行声明。

## 九、判定用语约定

每项只用四种值：`PASS` / `FAIL` / `INSUFFICIENT_EVIDENCE` / `NOT_APPLICABLE`。

- **无法观察到不等于 PASS**：锚文件缺失返回 `INSUFFICIENT_EVIDENCE`，整体 verdict 不判 PASS；
  Reviewer 进程死亡时 `llmCauseKnown=false`，不臆测 LLM 原因。
- **未验证就说未验证**：第八节的遗留项均未验证或未覆盖，不并入通过项。

## 十、最终结论

| 项 | 结论 |
|---|---|
| 四套确定性测试 | **PASS**：31 + 56 + 22 + 45 = **154 项全绿**，各有 RED 基线，另有 4 个变异体验证防护力 |
| RC-1..RC-10 回归 | **PASS**：10/10，每项并列修复前失败证据与修复后证据 |
| 真实模型集成验证（1 次调用） | **PASS**：9/9 |
| 两条真实流程状态分离 | **PASS**：A `COMPLETE/ACCEPTED/MERGED`，B `COMPLETE/REJECTED/NOT_MERGED` |
| 冻结包完整性 | **PASS**：207/207 哈希匹配，包外锚一致，包内字节 = 运行时证据字节 |
| 独立复核 | **PASS（限定范围）**：对 207 条清单版本复核通过（新根会话、非子代理、只读）；当前 288 条版本中 81 条为复核后追加，**未经独立复核**，见 §7.2.0 |
| R53 结论 | **维持 FAIL**，本轮不追认、不重跑、不改判 |
| 远程推送 | **未执行** |

R54 在**本轮授权范围内**完成：生命周期可靠性与有界收敛、Reviewer 断点恢复与有界降级、
任务状态分离、事件流与证据归档均已落地并有可复现证据。
第八节列出的 10 项遗留为明确的未覆盖边界，不因本轮通过而消失。
