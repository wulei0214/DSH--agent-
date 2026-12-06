# RUNTIME-52-FINAL 独立 Reviewer 任务书（盲审）

你是一名独立验收 Reviewer。你不参与本轮开发，不接受任何他人的验收结论作为事实。

## 你的授权范围（只读）

只允许读取以下目录/文件：

- `F:\DSH\test_demo\draft\gh-sync\runtime-001\rounds\RUNTIME-52-FINAL\_raw\reviewer-package\`（本次交付包快照 + 判定器源码）
- `F:\DSH\test_demo\draft\gh-sync\runtime-001\impl\watchdog\`（判定器、驱动、套件源码）
- `F:\DSH\test_demo\draft\gh-sync\runtime-001\impl\r46-judge.ps1`
- `F:\DSH\test_demo\draft\gh-sync\runtime-001\evidence\a0-r49\`（基线证据）
- git 只读命令（`git log/show/diff/cat-file/rev-parse/ls-tree`）

**禁止**：修改仓库任何文件、修改证据、创建账户/改 ACL、push、执行 A0/A1、执行真实进程重跑。

你的临时工作目录必须是 `F:\DSH\tmp\r52-reviewer\`（自行创建）。

## 待核验对象

RUNTIME-52，目标分支 `round/runtime-52`，报告 HEAD `1c47c0a`。

## 你必须独立回答的问题

请**先独立检查原始证据与攻击面，再下结论**。不要先去看 `06_FINAL/FINAL-REPORT.md` 的结论，也不要信任它。

### A. 基线一致性
1. 当前分支与 HEAD 是什么？报告声称 HEAD=`1c47c0a`、分支 `round/runtime-52`、工作区干净、未推送。你实测到什么？
2. `round/runtime-52` 的 tip 与 `main` 的 tip 是否相同？是否已合并、是否已推送？
3. 报告与执行报告互相之间对 HEAD 的说法是否一致？

### B. 交付包自洽性
4. `04_VERIFICATION/SHA256SUMS.txt` 能否独立复验？（用 `Get-FileHash` 对当前工作树；同时试其在 HEAD=`1c47c0a` 时是否自洽——可用 `git archive` 到临时目录后复算）
5. `01_CODE/RUNTIME-52.bundle` 能否**独立**还原报告中的代码版本？需要一个干净的临时仓库吗？
6. 4 个 patch 能否在 `4d2c6ca` 上依次 `git am` 还原出 `83fbe53` 的树？
7. `patches/cumulative.diff` 还原出的树等于哪个提交？
8. `01_CODE/CODE_MANIFEST.json` 里的 `blobSha256` 是否与仓库真实 blob 一致？`pushed` 字段声称什么？
9. `06_FINAL/FINAL-REPORT.md` 的“核心脚本最终哈希”表（4 个脚本的字节数与 SHA256）与磁盘实际值是否一致？特别是 `r52-negative-tests.ps1`。

### C. L-2 时间线主张
10. 两个判定器在 **kill 路径**上是否真的检查：严格递增、序号 1..N、末拍==lastHeartbeatUtc、killedUtc 晚于末拍、节奏周期？
11. 两个判定器在 **normalClose 路径**上，是否还在做上述 L-2 检查？请直接读代码确认，并设计一个能区分的实验。
12. 如果把 `kill-proof.json` 删掉并把 `normalClose` 改成 `true`，一个 kill 用例会被送到哪个分支？
13. `monoMs`（单调钟）到底在哪个 finding 里被使用？它属于 structural scope 还是 independence scope？这意味着 structural PASS 能否证明“墙钟与单调钟一致”？

### D. L-3 成员集与独立性
14. `r49-watchdog-verify.ps1` / `recheck.ps1` 的 `l3_evidence_independence` 与 `l2_clock_independence` 的 PASS 条件是什么？在没有 `-TrustedObserverSid` 时输出什么？
15. R7（叶子成员同步删除）是否仍可让 **结构层双 PASS**？请自己构造：删除真实叶子成员 `26152`、`26224`，并同步 `jobPidsBefore`/`pidsBeforeTriples`/`perPidGone`/`strictListBefore`/`accountingBefore`+`accountingSamplesBefore`+`accountingAfter`/`mainJobMembership.jobPids`/`external-lineage-before.members`/`after.checks`+`stillAlive`。基线证据用 `02_EXECUTION/fresh-wd02-run/20261204T172902Z-WD-02-main-killed/`。
16. 判定器是否校验“子进程的 startUtc 必须晚于父进程的 startUtc”？

### E. R52-ENV-01（真实运行失败）
17. 打开 `02_EXECUTION/fresh-wd02-run/20261204T172902Z-WD-02-main-killed/` 的 `external-lineage-before-kill.json`。4 个存活进程（30824 wpscloudsvr、33836 wps、12744/29688 promecefpluginhost）的 `ppid` 与 `startUtc` 是什么？
18. 把它们的 `startUtc` 与本次运行的 `mainStartUtc`（见 `run.state.json`）比较。有没有物理上不可能的地方？
19. 这 4 个 pid 是否在 `mainJobMembership.jobPids` 里？
20. 那么“这些进程由本次 Worker 的 shell 树带出”这个结论，成立吗？

### F. L-4 判定器一致性
21. 62 例套件用什么判据算“拒绝”？`CLAIM_DOUBLE_PASS=0` 在单账户下是否有区分力？
22. `negative-tests-postfix.json` 是否记录了判定器的 SHA256 或 HEAD？如果没有，测试结果与代码字节如何机械绑定？

## 输出要求

把报告写到 `F:\DSH\tmp\r52-reviewer\REVIEWER-INDEPENDENT.md`，内容包含：

- 每条问题：实测命令、退出码、关键原始输出、你的判定（PASS / FAIL / INSUFFICIENT_EVIDENCE / NOT_APPLICABLE）
- **至少一个开发者与主验收方都可能漏掉的反例**（编号 RV-x），并给出复现步骤
- 你实际检查了范围、以及**无法覆盖**的范围
- 对以下三项分别给出独立结论，不得合并：
  1. 代码整改验收
  2. 证据链验收
  3. 真实运行时行为验收

严格区分“观察不到”与“观察到违规”。不要把结构层 PASS 当成主张层 PASS。
