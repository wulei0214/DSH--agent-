# RUNTIME-55 最终执行报告

## 一、当前分支与 HEAD

| 项 | 值 |
|---|---|
| 仓库 | `F:\DSH\test_demo\draft\gh-sync` |
| 分支 | `feature/runtime-55`（自 `feature/runtime-54 @ 8c1958c` 创建） |
| 起始 HEAD | `8c1958c74142e114fcead8ac43187103d4688b44` |
| 远程推送 | **未执行** |
| 合并 main | **未执行** |

## 二、任务状态总览

| 任务 | 内容 | 判定 | 关键证据 |
|---|---|---|---|
| TASK-00 | 基线确认 + R54 文档勘误 | **完成** | `RUNTIME-55_基线记录.md`、`RUNTIME-54_结项勘误与发布补充.md`；四套实跑 31+56+22+45=154 |
| TASK-01 | 唯一只读派发入口 | **PASS** | `impl/Invoke-R55Worker.ps1`；真实权限负向 4×`FS_SANDBOX_DENIED`、磁盘真值不变（`evidence/rc-permission/`） |
| TASK-02 | Main 自动拆分与派发 | **PASS** | `impl/Invoke-R55Main.ps1`；NO_SPLIT/SINGLE/MULTI + 阶段屏障（`evidence/rc-orchestrator/` 47 项） |
| TASK-03 | 生命周期与 Reviewer 接入 | **PASS** | 复用 `R54.Lifecycle`；STALLED/TIMEOUT/正常完成真实现场 + 分类重试（`evidence/rc-lifecycle/` 40 项） |
| TASK-04 | 任务契约与独立验收 | **PASS** | 契约哈希绑定、无 Expected* 覆写、三态分离（`evidence/rc-acceptance/` 48 项） |
| TASK-05 | 事件流与证据归档 | **PASS** | 复用 `R54.Evidence`；eventId/prevHash/UTC/FINALIZED（`evidence/rc-evidence/` 44 项） |
| TASK-06-A | 真实代码调查 | **PASS** | scenario-a-run4：COMPLETED/ACCEPTED/MERGED |
| TASK-06-B | 文档一致性双 Worker | **PASS** | scenario-b-run3：两 Worker 均 ACCEPTED，找出 4 处不一致 + 1 缺失 |
| TASK-06-C | 独立 Reviewer 只读复核 | **PASS（Reviewer 判 PASS）** | `evidence/scenario-c/run5/`；4 findings（1 medium+3 low） |

## 三、确定性测试结果

| 套件 | 用例数 | 结果 | 位置 |
|---|---|---|---|
| `Test-R55Acceptance.ps1` | 48 | failures=0 | `evidence/rc-acceptance/` |
| `Test-R55Lifecycle.ps1` | 40 | failures=0 | `evidence/rc-lifecycle/` |
| `Test-R55Evidence.ps1` | 44 | failures=0 | `evidence/rc-evidence/` |
| `Test-R55Orchestrator.ps1` | 47 | failures=0 | `evidence/rc-orchestrator/` |
| `Test-R55Dispatch.ps1` | 12 | failures=0 | `evidence/rc-dispatch/` |
| **合计** | **191** | **全绿** | — |

R54 复核：本轮 Main 亲跑 R54 四套测试，实跑 31/56/22/45=**154**，与 R54 §十 一致；§四 的 27/150 判为过时（见勘误文档）。

## 四、真实模型调用统计（未为凑数重复调用）

| 类别 | 调用次数 | 结果分布 |
|---|---|---|
| 权限负向测试 | 2 | 1 次初版（探索）、1 次最终（4 拒绝、磁盘不变、COMPLETED） |
| 场景 A（代码调查） | 4 | STALLED / 429 / 解析失败 / **成功** |
| 场景 B（双 Worker） | 6（3 轮×2） | run3 两 Worker **成功** |
| 场景 C（Reviewer） | 5 | 路径错/超时/429/JSON缺括号/**PASS** |
| 冒烟 | 3 | 验证派发器修复 |
| **合计** | **约 20 次** | 失败调用全部保留，不隐藏 |

失败调用如实列在各自报告（未重跑到"好看为止"）。免费通道高峰 429 严重是主要摩擦。

## 五、Worker / Reviewer 真实执行记录

- **Worker**：全部为真实 `DeepSeek Harness.exe` headless 进程，`--permission-mode read-only`，独立 PID/独立 stdout JSONL/独立 cwd，由 Main 派发、监控、回收。
- **Reviewer**：`impl/Invoke-R55Reviewer.ps1` 启动独立新根会话（`separateRootSession=True`、`isMainSubagent=False`），read-only 只读冻结包。
- 进程身份用「PID+启动时间+属主」三元组校验，防 PID 复用；进程树用 `taskkill /T /F` 回收并复采残留。

## 六、本轮修掉的真实缺陷（都来自真实运行或测试台发现）

| # | 缺陷 | 后果 | 修正 |
|---|---|---|---|
| 1 | 派发器用 `ReadToEndAsync` 蓄到内存、结束时才写盘 | 探针读不到实时增长→误判 STALLED；final 帧判定时未落盘→误判失败 | 改 `CopyToAsync` 异步输出泵 + `FileStream bufferSize=1` |
| 2 | 派生进程退出后探针立即读 stdout | 输出泵尚未刷完 final 帧，竞态误判 | 探针加 `ExitGraceMilliseconds` 宽限期；派发器以落盘后 signal 为准 |
| 3 | `Start-Process -PassThru` 读不到 ExitCode | 完成判定失败 | 改 `System.Diagnostics.Process.ExitCode` |
| 4 | Worker final 帧被 ```json 代码围栏包裹 | 交付不可解析→INSUFFICIENT_EVIDENCE | 派发器剥离围栏/取花括号块后再解析 |
| 5 | 单元素数组被 `if(present){@($v)}else{@()}` 解包 | `.Count` 在 StrictMode 抛错 | 改 `[object[]]@($f.value)`；补 2 条回归断言 |
| 6 | JSON 以 UTF-8 写、`Get-Content -Raw` 按 ANSI 读 | 中文路径乱码→契约/证据路径误判 | 全部 JSON 读取改 `[System.IO.File]::ReadAllText(...,UTF8)` |
| 7 | `Get-R55ProcessTreeIds` 用 `return ,` 返回 | 被调用方 `@()` 双包成 Object[]→传入 int 参数炸错 | 改普通数组返回 + 强制转 `[int[]]` |
| 8 | Reviewer 运行器相对路径与进程 cwd 错位 | patch 读不到→启动失败 | EvidenceDir/PromptPath 统一 `GetFullPath` |
| 9 | Reviewer 无分类重试 | 一次 429/超时就放弃 | 加瞬时故障分类重试 + 有界尝试 |
| 10 | Reviewer JSON 严格解析对模型不规整输出过脆 | 缺括号/坏转义即 PROTOCOL_ERROR | 加宽松提取回退 + 保留原文权威件 |

## 七、FAIL 与 INSUFFICIENT_EVIDENCE 清单

**确定性测试 FAIL：0**（191/191）。

**真实运行中的 INSUFFICIENT_EVIDENCE / 失败（如实保留，不掩盖）：**
- scenario-a-run1：STALLED→INSUFFICIENT_EVIDENCE（180s 无进展阈值太紧，后调大）。
- scenario-a-run2：429 RATE_LIMIT→INSUFFICIENT_EVIDENCE。
- scenario-a-run3：交付被代码围栏污染→INSUFFICIENT_EVIDENCE（后修派发器）。
- scenario-b-run1：两 Worker COMPLETE 但契约设计缺陷→一 ACCEPTED 一 REJECTED（修正输入后 run3 成功）。
- scenario-b-run2：单元素数组 Count 异常→INSUFFICIENT_EVIDENCE（修 bug 后 run3 成功）。
- scenario-c run1/2/3/4：路径/超时/429/JSON 缺括号（run5 成功）。

这些不是"失败被藏起来"，而是**真实迭代过程**——它们暴露的缺陷 7 已修复并补了确定性回归断言。

## 八、未完成事项与边界（如实列出）

1. **无 OS 级隔离**：全部同账户子进程执行；`read-only` 只拒写、不做读隔离（`evidence/rc-permission` 实测 Worker 读到授权外文件）。不得描述为 OS 级隔离。
2. **包内依赖布局（Reviewer F1）**：`review-package` 内入口按 `..\..` 找 `RUNTIME-54/impl`，脱离原轮次同级布局不可直接运行（打包布局限制，非功能缺陷，已在冻结包说明登记）。
3. **预留/死参数（Reviewer F2/F3）**：`-InjectedFailure`、`-ExtraPatchPath`、`-AllowInputRootAsWorkDir` 未接线，已登记，不改变真实链路行为。
4. **降级链路未在真实 429 上跑满**：R54.Reviewer 的 0/1 次降级由确定性测试覆盖，真实运行只验证了"429 正确分类 + 可重试"，未在真实环境耗尽多轮降级。
5. **Reviewer 单轮复核**：本轮 Reviewer 完成 1 轮 PASS；R54 曾出现多轮中止，本轮未做多 Reviewer 交叉。
6. **真实模型配额**：免费通道 429 严重，真实运行多次重试，覆盖但不做长时间浸泡。
7. **R53 维持 FAIL**：不重跑、不追认。

## 九、R55 验收标准对照（§六，14 条）

| # | 标准 | 结论 | 证据 |
|---|---|---|---|
| 1 | Main 接收单一任务并自定计划 | PASS | Invoke-R55Main 读 task.json 定 SPLIT |
| 2 | Main 自动派发，不需用户逐个启动 | PASS | scenario-a/b 全自动派发 |
| 3 | Worker 真实 read-only | PASS | rc-permission 结构化拒绝 |
| 4 | Worker 无法修改授权输入等 | PASS | 磁盘真值不变（4 项） |
| 5 | Main 检测失败/超时/无进展/退出 | PASS | rc-lifecycle 40 项 + scenario-a-run1 STALLED |
| 6 | Main 自动收集多 Worker 结果 | PASS | scenario-b-run3 两 Worker 汇总 |
| 7 | Main 独立验收交付物 | PASS | Invoke-R55ContractAcceptance |
| 8 | COMPLETE 不等于 ACCEPTED | PASS | scenario-b-run1 / a-run3 反例 |
| 9 | 处理 Worker 结论冲突 | PASS | rc-orchestrator CONFLICT 用例 + b-run3 两结果 |
| 10 | Reviewer 独立新根会话只读冻结包 | PASS | scenario-c run5 separateRootSession=True |
| 11 | 权威事件流可完整回放 | PASS | rc-evidence TIMELINE + scenario 事件流 |
| 12 | 冻结包可复现、哈希一致 | PASS | 构建器自检 + 锚 + manifest |
| 13 | 三类日常任务真实试运行 | PASS | A 成功、B 成功、C PASS |
| 14 | 保留失败与未覆盖边界，不把 INSUFFICIENT_EVIDENCE 写成 PASS | PASS | 第七、八节 |

**最终结论：PASS（授权范围内）**，但保留第八节边界——尤其「无 OS 级隔离」「read-only 不隔离读」「包内依赖布局」不因本轮通过而消失。

## 十、是否具备进入下一阶段条件

- 阶段 1~7 门禁均通过（阶段 1 真实负向测试通过；阶段 4/5 真实单/多 Worker 通过；阶段 6 Reviewer 独立 PASS）。
- **具备进入下一阶段的条件**，但下一阶段若要求 OS 级隔离、真实 429 完整降级浸泡、或多 Reviewer 交叉，需要新的授权与配额。