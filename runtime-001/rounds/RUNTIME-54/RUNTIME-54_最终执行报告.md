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
| TASK-06 | Main 独立验收 + 冻结包 + 独立 Reviewer 复核 | 见第五节 | `RUNTIME-54_独立复核报告.md` |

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

### 5.3 哈希口径（本轮必须固定）

仓库 `.gitattributes` 声明 `*.md/*.txt/*.json/*.jsonl text eol=lf`，叠加本机 `core.autocrlf=true`，
工作区是 CRLF、入库是 LF。因此：

- **所有清单哈希按 Git 入库字节（LF）计算**，不按工作区字节计算；
- 取入库字节的方法：`git checkout-index --prefix=<tmp> -a -f` 后对副本计算，
  或 `git cat-file blob <rev>:<path>`；
- R53 的教训：按工作区 CRLF 生成的清单在干净 clone 里 210/323 条失配（行尾差异，非篡改）。

### 5.4 结项声明（严格措辞）

- **Worker COMPLETE ≠ Main ACCEPTED ≠ Integration MERGED**：三者分别落盘、互不替代，
  本轮的 B 流程就是 `COMPLETE + REJECTED + NOT_MERGED` 的真实实例。
- **Reviewer 未完成前，R54 不得宣告最终通过**：只有在独立 Reviewer 出具报告后，本报告才补齐结论。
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

## 九、判定用语约定

每项只用四种值：`PASS` / `FAIL` / `INSUFFICIENT_EVIDENCE` / `NOT_APPLICABLE`。

- **无法观察到不等于 PASS**：锚文件缺失返回 `INSUFFICIENT_EVIDENCE`，整体 verdict 不判 PASS；
  Reviewer 进程死亡时 `llmCauseKnown=false`，不臆测 LLM 原因。
- **未验证就说未验证**：第八节的遗留项均未验证或未覆盖，不并入通过项。
