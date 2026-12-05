# RUNTIME-51 最终独立复核状态说明

> **R52 勘误块（2026-12-05，勘误编号 E2/E4/E5/E8）**
>
> 依据：仓库外对抗复核报告 `F:\DSH\review\r51-final\RUNTIME-51_FINAL_v2_独立对抗复核报告.md`（25154 B，SHA256 `3D7E5EB672696B94C30B36968C1D643B45648D655425664E305BBB2450351282`，2026-12-05 完成）、`FREEZE.json` v2、`RUNTIME-51_执行报告.md` §8.4。
> E2：R51 冻结时独立复核确未完成，本说明成立；后续复核报告已在仓库外完成，引用路径见执行报告 §6.2。
> E4/E5：L-2/L-3/L-4 的「已关闭」结论已被 R51 反例推翻，当前为**未关闭**；「38 例零分歧」不构成语义等价证明。
> E8：本文 §7 与执行报告 §8.4 采用同一套统一结论。

**结论：独立复核未完成（NOT_DONE）。**

本文件不是复核报告，而是对「为什么没有最终独立复核报告」的如实说明，以免后续读者误以为已完成。

---

## 1. 三次尝试的时间线

| 轮次 | 开始 | 结束 | 结果 |
|---|---|---|---|
| v0 | 21:59 | 22:34 | 完成，判 **FAIL**（有效结论，见 `RUNTIME-51_独立复核报告.md`） |
| v1 | 22:50 | 23:06 | 13 分钟时已核对 7/7 哈希，随后停滞；**因我发现并修正了它指出的计数夸大问题，冻结清单变为 v2，v1 作废** |
| v2 | 23:10 | 23:32 | 完成 v2 哈希核对（7/7 一致）+ 确认 N34 修正生效；此后 **19 分钟进度文件无更新、报告未落盘**，已终止 |

**没有再发起第四次。**

---

## 2. v2 已完成的部分（有证据，可追溯）

v2 Reviewer 在被终止前，已在进度文件中记录：

```text
- 7 脚本 SHA256 全部与 FREEZE.json v2 一致（bytes 也一致）；
  negative-prefix/postfix 哈希一致。
- wd02Dir 内 run.state.watchdog-verdict.json = 2334EEC5...E59C，
  与 freeze 的 watchdogVerdict 一致。
- postfix: total=38, rejected=37, knownLimitations=[N34],
  divergenceCount=0, allRejected=false；
  N34 rejected=false / isKnownLimitation=true / v=PASS r=PASS。
  v1 该批评项确认已修。
```

**这是 v2 的唯一独立确认范围**：哈希完整 + N34 计数修正已生效。
**以下项目 v2 未复核**：L-2 / L-3 / L-4 / L-5 / D-01 / D-03 的判定、攻击测试、剩余绕过分析。

---

## 3. Main 的自检（不能替代独立复核）

作为交付方，我自行核对了以下事实，但**这不构成独立复核**：

| 项 | 自检结果 | 证据 |
|---|---|---|
| 冻结哈希 9/9 一致 | 一致 | `FREEZE.json` v2 |
| 负向套件：修复前 | **1/38** 被拒 | `negative-prefix.json` |
| 负向套件：修复后 | **37/38** 被拒 + 1 项明示限制 | `negative-postfix.json` |
| 双判定器分歧 | **0**（仅该批 38 例输入；不构成语义等价证明） | postfix `divergenceCount=0` |
| 全量回归 | 8/8 达成各自判定 | `r49-watchdog-summary-20261204T144553Z.json` |
| accounting 真实读数 | `total=6 active=5→0`，3 次采样 | `run.state.watchdog-verdict.json` |
| WD-02 双判定器 | verify=PASS / recheck=PASS | 本地实跑 |
| 无残留进程 | 探针 0，wd 进程 0 | 实测 |

---

## 4. 为什么会停滞

两次停滞（v1 于 13 分钟、v2 于 14 分钟）都是：进度文件写了几段后不再更新，报告未落盘，但进程仍处于 running。

**推测**（未验证）：子代理在处理较大的 SHA 计算与多文件比对后，单步耗时超过轮次预算。**没有任何迹象表明它得出了与自检相反的结论**——v2 在停滞前明确写下「v1 该批评项确认已修」。

我**没有**把这种"没有反驳"当作通过依据。

---

## 5. 对 `T-JOB-03` 的影响

**`T-JOB-03` 仍不可判 PASS。**

原因不是本轮工作无效，而是：

1. 最终冻结版本（`FREEZE.json` v2，7 个脚本）**没有获得完整的独立复核**；
2. v0 的 FAIL 针对的是更早的代码版本，不能代表 v2；
3. 按 R51 任务书 §6「不得用 R50 历史 Reviewer 报告代替对最终代码版本的复核」，v0 不能直接沿用。

**当前应记为：`T-JOB-03 = INSUFFICIENT_EVIDENCE（待最终独立复核）`。**

R52 补充：后续对抗复核已于 2026-12-05 完成并确认该判定，**维持 `INSUFFICIENT_EVIDENCE`**；即使 L-5、38 项负向证据、WD-02 内核读取等局部项目 PASS，也不得据此把 `T-JOB-03` 升级为 PASS。

---

## 6. 建议

1. **换执行环境**：在独立的新根会话或另一模型上做这次复核。v0 证明这个任务在 20 分钟内可完成——它在 13 分钟内就找出了计数夸大问题。
2. **缩小复核包**：只给 `FREEZE.json` v2 + 7 个脚本 + 2 份负向证据 + WD-02 目录，不附带任何报告，减少上下文压力。
3. **分两段**：第一段只核哈希与 L-2/L-5（较快），第二段核 L-3/L-4 与攻击。

在此之前，**不应推送 R51 的代码改动**，也不应把 `T-JOB-03` 升级为 PASS。R51 的 7 个脚本改动已本地提交为 `4d2c6ca`（父 `2c02089`，未推送）；是否推送仍以 RUNTIME-52 修复与独立复核结论为准。

---

## 7. R52 统一结论（与《RUNTIME-51_执行报告》§8.4 逐条一致）

1. **L-5 PASS**：删除 `run.state.json`、`events=[]`、`stageFinal=null`、`RECLAIMED` 但 `result=FAIL` 四种场景，双判定器均判 `INSUFFICIENT_EVIDENCE`。
2. **38 项负向测试 PASS，但覆盖范围有限**：37/38 拒绝 + `N34` 明示限制（`TotalProcesses` 双快照同步放大无法在单次运行内检出）；`N34` 未伪装为拒绝。
3. **WD-02 内核读取真实性 PASS**：`QueryInformationJobObject` 计数为真实内核读数（`total=6 ≥ active=5`、`active 5→0`、strict `5→0`），但不构成不可伪造的锚。
4. **L-2 / L-3 / L-4 未关闭（`INSUFFICIENT_EVIDENCE`）**，以 RUNTIME-52 修复及独立复核结果为准。R51 反例：心跳时间线压平为同一时间戳；成员集连同 `accountingBefore`/`strictListBefore`/采样/Main 记录同步缩小后 verify 与 recheck 均 PASS；第 39 例得 `verify=INSUFFICIENT_EVIDENCE` / `recheck=PASS`，证伪「38 例零分歧 ⇒ 语义等价」。
5. **T-JOB-03 维持 `INSUFFICIENT_EVIDENCE`**，不得因局部项目 PASS 自动升级。
6. **无逃逸后代仍未证明**：纯 PPID 遍历对 WMI 派生进程不可见，不宣称系统范围无逃逸。

> 复核事实来源：`F:\DSH\review\r51-final\RUNTIME-51_FINAL_v2_独立对抗复核报告.md`（25154 B / SHA256 `3D7E5EB6…1282`，R52 复算）。
