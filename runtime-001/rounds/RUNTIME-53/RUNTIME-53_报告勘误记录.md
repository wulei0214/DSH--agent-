# RUNTIME-53 报告勘误记录（补充通知轮）

**性质：** 勘误登记。**不修改 `review-package/` 内任何文件**（该目录已冻结，64 项清单哈希不变）。
**触发来源：** 独立复核报告（`F:\DSH\review\r53-final\RUNTIME-53_独立复核报告.md`）+ 本次补充通知轮的独立复算。
**登记时间：** 2026-12-06 04:1x（Asia/Shanghai）

> 本文件只登记「原报告写的与原始证据不符」的地方，并给出可复算的实测值。原件保留原样，不做静默改写。

---

## E1 `wd-lib.ps1` 的大小与 SHA256 写错

| 项 | 原报告 §8.3（第 443 行） | 实测 |
|---|---|---|
| 字节 | 19 504 | **34 450** |
| SHA256 | `2C9D9D56111A36002CC9F746C9E09A430734DF67B372F4D0D19ECF62669022AF` | **`0B234BEC2B4032FE18A8BE6D01661AE00A38DC4CBC57A0DB73F06A556393001D`** |

实测值与 R52 `reviewer-package-manifest.txt` 的 `0B234BEC…` 一致，且 `git diff --stat -- runtime-001/impl/watchdog/` 为空——**「未修改冻结库」这一结论本身成立**，错的是报告引用的哈希证据。

**处置：** 以实测值为准。凡引用该哈希的地方按本行更正。

---

## E2 `TerminateJobObject` 的 `win32` 值写错

原报告 §5.3（第 269 行）写「`TerminateJobObject`：**true**，`win32=0`」。
TASK-02 `watchdog-verdict.json` 实际为 `terminateJobOk=true`、**`terminateWin32=183`**。

**判断：** 回收结论仍成立（`pidsAfter=[]`、`survivors=[]`、`membersBefore=4`），但 `183` 是 API 成功返回后 `GetLastWin32Error()` 的遗留值，报告不该写 0。

**处置：** 更正为 183，并注明「成功返回时 last-error 不具失败语义」；实现层建议只在失败分支读 last-error。

---

## E3 「TASK-02 证明 Worker COMPLETE 仍被 Main REJECTED」不成立

原报告 §2.3（第 125 行）与 §6.1（第 307 行）把 TASK-02 当作「Worker 报 COMPLETE、Main 独立判 REJECTED」的证明。

**实测：**

| 证据 | 值 |
|---|---|
| `02_task-02_final-inject\worker.stdout.jsonl` | 8 行，**无 `"type":"final"` 记录**，无 `status":"COMPLETE"` 文本 |
| `02_task-02_final-inject\task-final.json` | `workerStatus = FAILED_OR_INTERRUPTED` |
| `impl\r53-main.ps1:472` | `$review.verdict = if ($review.checksAllBooleanPass -and -not $injected) { 'ACCEPTED' } else { 'REJECTED' }` |

即：该次 Worker 从未自报 COMPLETE；且 inject 模式下验收**无条件** REJECTED。

**处置：** 「任务状态分离」在**字段设计层面**成立（`workerStatus` 与 `mainVerdict` 是两个字段、两条代码路径），但**本轮没有**「Worker COMPLETE 而 Main 基于交付物否决」的有效实例。该项应降级为「字段分离成立 / 关键证明缺失」。

---

## E4 事件流的 `evidencePath` 全部不可解析

`events.jsonl` 37 条中 31 条有非空 `evidencePath`，全部指向 `...\02_task-01_R53-20261205T092013Z\` / `...\02_task-02_R53-20261205T092319Z\`——这些目录在运行后被改名为 `02_task-01_final-normal` / `02_task-02_final-inject`。

**实测：** `0/31` 可解析（`Test-Path` 全部 False）。

**处置：** 事件流不能「按路径自动回放」。按 `sha256` 字段仍可人工对应：19 条带哈希，17 个唯一哈希全部能在包内找到同字节文件（本次已逐条核验）。建议补一份「旧目录名 → 新目录名」映射表。

---

## E5 `EVIDENCE-INDEX.md` 把 F-R53-04 的 TIMEOUT 证据指错文件

`EVIDENCE-INDEX.md:18` 称 `events.attempts-1-3.jsonl` 是「early attempts incl. the UTC/local TIMEOUT bug」。
**实测：** 该文件 **0 条** `timeout`。

真正的首采误判证据在：
`evidence\20261205T075126Z\01_orchestration\events.jsonl` → `WATCHDOG_DETECTED status="timeout"`（`maxSeconds=420`，`jobPidCount=4`），对应 `02_task-01\watchdog-verdict.json` 仅 1 个采样点且 `workerAlive=true`。

**处置：** F-R53-04 现象成立，索引指向需更正。

---

## E6 `RUNTIME-53_Bug登记.md` 把 F-R53-05 的证据指错文件

Bug 登记第 247 行指向 `02_task-01_firstnormal-run_rev1/launcher.stdout.txt`。
**实测：** 该文件内容是 `LAUNCH_RESULT=OK rootPid=7264` / `LAUNCH_HOLD_RELEASED`——是**成功**记录。

真正的路径截断证据在：
`evidence\20261205T074334Z\02_task-01\dbg3.out` → `LAUNCH_RESULT=EXCEPTION CreateFileW failed for Harness\DeepSeek, win32=3`
旁证：`dbg3-verdict.json` 的 `exe = "F:\DeepSeek"`、`error = "CreateFileW failed for Harness\DeepSeek, win32=3"`。

**处置：** F-R53-05 现象成立，证据指针需更正。

---

## E7 「每份证据有路径 + SHA256 + 时间戳」表述过宽

原报告 §6.1（第 313 行）与 §13（第 557 行）如此表述。

**实测：**

- `PACKAGE-MANIFEST.txt` 只有「哈希 + 路径」，**无逐文件时间戳**；
- `events.jsonl` 37 条中仅 19 条有非空 `sha256`（18 条为空）；
- 包内 `SHA256SUMS` 是**轮次根**清单：236 条中在 `review-package\` 内可解析 12 条、不可解析 **224** 条。

**处置：** 改为「包清单提供路径与 SHA256；时间戳来自文件系统元数据与事件流，不是清单字段」。包内完整性应以 `PACKAGE-MANIFEST.txt`（68/68 一致）为准，`SHA256SUMS` 需在轮次根使用。

---

## E8 包内脚本不可独立执行；开发流含重复事件

**E8a 脚本可执行性：** `impl\r53-launcher.ps1:24` 与 `impl\r53-watchdog.ps1:28` dot-source `..\..\..\impl\watchdog\wd-lib.ps1`。在原轮次 `impl\` 下解析到 `runtime-001\impl\watchdog\wd-lib.ps1`（存在）；在 `review-package\impl\` 下解析到 `runtime-001\rounds\impl\watchdog\wd-lib.ps1`（**不存在**）。因此包内脚本可静态审阅，**不可直接复跑**。

**E8b 重复事件：** 四个事件文件合计 182 行、只有 **145 个不同 `eventId`**，重复 37 个。`events.rev2.jsonl` 前 21 行与 `events.task01-rev1.jsonl` 第 17–37 行逐行相同；后者前 16 行又与 `events.attempts-1-3.jsonl` 前 16 行相同。这是**复制切片**产物，不是独立观察到的新事件。

**处置：** 权威事件流只认 `evidence\01_orchestration\events.jsonl`（37 条，0 解析错误，时间戳单调）。其余三个文件标注为「派生/复制切片，仅供阅读，不作独立证据」。

---

## 补充：`events.jsonl` 末事件后仍有写入

`events.jsonl` mtime = `2026-12-05T09:24:33.910Z`，末事件 `FINALIZED` = `2026-12-05T09:23:55.252Z`，**mtime 晚 38.66 s**。

这不证明伪造（可能来自收尾脚本的一次打开/关闭或末行补写），但确实使「末事件即最后写入」不能成立。原报告 §4（第 232 行）「每条事件的时间戳来自写入瞬间，不是任务结束后回填」应改为「`Add-R53Event` 在调用瞬间取 UTC；文件本身无哈希链或 append-only 保护，末次写入时间晚于末事件 38.66 s」。

---

## 勘误汇总表

| ID | 影响 | 是否影响 R53 已确认的限定范围成果 |
|---|---|---|
| E1 | 报告哈希证据错误 | 否（结论成立，引用错） |
| E2 | 报告字段值错误 | 否（回收结论成立） |
| E3 | 关键证明不成立 | **是**（12 项中「任务状态分离」需降级） |
| E4 | 回放链断裂 | **是**（「可回放」需限定） |
| E5 | 索引指错 | 否（现象成立） |
| E6 | 索引指错 | 否（现象成立） |
| E7 | 表述过宽 | **是**（「每份证据有路径+哈希+时间戳」不成立） |
| E8 | 包不自洽/重复事件 | **是**（包不可独立复跑；派生流不作独立证据） |
| 末次写入 | 时间线口径 | **是**（L-2 相关，不升级） |

**结论：** E3、E4、E7、E8 与末次写入这 5 项，是独立复核判 R53 主线 FAIL 的直接依据。E1/E2/E5/E6 是可更正的引用错误，不推翻已确认的运行事实。

---

**勘误记录结束。**
