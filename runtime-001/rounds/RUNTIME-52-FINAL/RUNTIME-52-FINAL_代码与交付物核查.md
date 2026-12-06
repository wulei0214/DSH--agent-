# RUNTIME-52-FINAL 代码与交付物核查（TASK-01）

- 验收对象：RUNTIME-52
- 目标分支：`round/runtime-52`
- 报告中 HEAD：`1c47c0acd7916b29611d16c92c9d24e3c8ef5f09`
- 实测 HEAD：`88e84fa3dce2406a4d03e3e9cd43d2c94240faee`
- 验收执行者：lead（Main Orchestrator）
- 复核者：独立 Reviewer 会话（见 `RUNTIME-52-FINAL_Reviewer独立复核报告.md`）
- 执行时间：2026-12-05T12:15–13:30 +08:00
- 工作仓库：`F:\DSH\test_demo\draft\gh-sync`（`wulei0214/DSH--agent-` 的同步工作树）

> 本轮为只读验收。除本目录（`RUNTIME-52-FINAL/`）外未修改任何仓库文件；`git status --short` 在本轮开始与结束时均为空。

---

## 0. 结论摘要

| 检查项 | 结论 |
|---|---|
| 交付文件数量与清单 | **PASS（受限）**——67 个文件在盘，包内 65 条哈希；但与报告"64 份"不符 |
| SHA256SUMS 对当前工作树 | **PASS**——65/65 全部匹配 |
| SHA256SUMS 对报告 HEAD `1c47c0a` | **FAIL**——65 条中 48 条不匹配 |
| Git Bundle 独立还原能力 | **FAIL**——bundle 只含 `7c70f53`，且依赖 base `4d2c6ca`，空仓库无法独立 fetch |
| 4 个 patch 还原代码 | **PASS**——在 `4d2c6ca` 上 `git am` 依次应用后 tree == `83fbe53`（`6c03c86…`） |
| cumulative.diff 还原代码 | **FAIL（口径）**——还原出 `7c70f53`，不是报告 HEAD `1c47c0a` |
| CODE_MANIFEST blob 哈希 | **PASS（受限）**——76 条中 70 条与真实 git blob 一致；6 条不匹配项是该文件自身被后续提交重建 |
| CODE_MANIFEST 的 `pushed` 字段 | **FAIL**——记为 `true`，与报告"未推送"及实测一致矛盾（实测已推送） |
| FINAL-REPORT 核心脚本哈希表 | **FAIL**——`r52-negative-tests.ps1` 声称 59,779 B / `BE0F6819…`，仓库任何提交中都不存在该版本 |
| 提交数量表述 | **FAIL**——实为 7 个提交，FINAL-REPORT 只列 6 行 |
| 引用不存在的证据文件 | **PASS（受限）**——83 个外部路径引用中 2 个指向 `F:\Claude\temp\r52-review*` 下的 `r46-judge.ps1`（仓库外、已不存在） |

**TASK-01 综合判定：`FAIL`**

理由：交付包的哈希清单在其自述的 HEAD 上不成立（48/65），bundle 无法独立还原本轮版本，FINAL-REPORT 的核心脚本哈希指向一个从未存在过的字节序列。这三项都直接命中任务书 TASK-01 的验证要求 1/2/3/5。

---

## 1. 实测命令与原始结果

原始日志：`_raw/T00-baseline.log`、`_raw/T01-consistency.log`。以下为摘录。

### 1.1 基线（实测）

```powershell
cd F:\DSH\test_demo\draft\gh-sync
git status --short        # 空，exit 0
git log -3 --oneline      # 88e84fa / 1c47c0a / dc9abea
git rev-parse HEAD        # 88e84fa3dce2406a4d03e3e9cd43d2c94240faee
git branch --show-current # main
git diff --stat           # 空
git show-ref
# 88e84fa… refs/heads/main
# 1c47c0a… refs/heads/round/runtime-52
# 88e84fa… refs/remotes/origin/main
git rev-parse origin/main # 88e84fa3dce2406a4d03e3e9cd43d2c94240faee
```

差异（详见执行报告 §1）：

| 项 | 报告声称 | 实测 |
|---|---|---|
| 分支 | `round/runtime-52` | `main` |
| HEAD | `1c47c0a` | `88e84fa` |
| 推送 | 未推送 | `origin/main` == `main`，**已推送** |
| 工作区 | 干净 | 干净 ✓ |

`round/runtime-52` 的 tip 仍是 `1c47c0a`，是 `main` 的祖先；`main` 在其之上多了 `88e84fa` 一个提交（reflog: `merge round/runtime-52: Fast-forward` 后 `commit: fix(r52): 重建 CODE_MANIFEST 与 SHA256SUMS…`）。

### 1.2 SHA256SUMS 双重复验

当前工作树：

```
entries=65  ok=65  bad=0  missing=0
```

报告 HEAD `1c47c0a`（`git archive` 导出后复算）：

```
entries=65  ok=17  bad=48  missing=0
```

包内 `SHA256SUMS.txt` 头部自述 `base=4d2c6ca head=1c47c0acd7916b29611d16c92c9d24e3c8ef5f09`。在该 HEAD 上 48/65 不成立，说明这份清单是在 `1c47c0a` **之后**重新生成的（`88e84fa` 的提交信息也自述"重建 CODE_MANIFEST 与 SHA256SUMS"）。

包内 `01_CODE/git-status.txt` 自身记录了 6 个未提交修改：

```
 M runtime-001/rounds/RUNTIME-52/01_CODE/CODE_MANIFEST.json
 M runtime-001/rounds/RUNTIME-52/01_CODE/commit-list.txt
 M runtime-001/rounds/RUNTIME-52/01_CODE/git-diff-stat.txt
 M runtime-001/rounds/RUNTIME-52/01_CODE/git-log.txt
 M runtime-001/rounds/RUNTIME-52/01_CODE/git-status.txt
 M runtime-001/rounds/RUNTIME-52/04_VERIFICATION/SHA256SUMS.txt
```

即：封板提交 `dc9abea` 之后，哈希体系就已经处于"自指不自洽"状态，`88e84fa` 是对它的补救。

### 1.3 Git Bundle

```
bytes=249676
sha256=D2CD659F365F085EE7F3DD1640D0462CFA7ECF2362B1DE15F13FCA2A5DB19C04
git bundle list-heads → 7c70f5347ded64f21e661c7cb5f3c408e1382983 refs/heads/round/runtime-52
git bundle verify     → exit 0，"requires this ref: 4d2c6cadf962698e2a523b747ac869f4e2473492"
```

在全新空仓库中 fetch：

```
error: Repository lacks these prerequisite commits: 4d2c6cadf962698e2a523b747ac869f4e2473492
fetch_exit=1
```

`1c47c0a`、`dc9abea` 在该仓库中均 `git cat-file -t` 失败。**结论：bundle 既不含报告 HEAD，也不能独立使用**（需要先有 base `4d2c6ca`）。报告 §8 称"本地 bundle 与完整补丁可让负责人独立取得本轮代码"——补丁可以（见 1.4），bundle 不行。

### 1.4 Patch 与 cumulative diff

4 个 patch 的 `From` 头分别指向 `b85d4f3`、`a9e746f`、`c40a952`、`83fbe53`。在临时 clone 的 `4d2c6ca` 上依次 `git am`：

```
0001 apply_check=0 am=0 -> HEAD=02b7f36
0002 apply_check=1 am=0 -> HEAD=ecec5fd   (apply --check 因前序已含该 hunk，am 正常)
0003 apply_check=0 am=0 -> HEAD=e13dcab
0004 apply_check=0 am=0 -> HEAD=66ca30d
treeAfterPatches = 6c03c865988f584cb86315fbb86a53b9d5dce486
treeAt83fbe53    = 6c03c865988f584cb86315fbb86a53b9d5dce486   equal=True
```

**代码部分可完整重建**，这是本轮交付最扎实的一环。

`cumulative.diff`（1,170,030 B，70 个 `diff --git` 段）在 `4d2c6ca` 上 `git apply` 后：

```
appliedTree = c93d3130b9139d3592906ef892db063a1992d8b5
7c70f53 tree = c93d3130b9139d3592906ef892db063a1992d8b5   EQUAL=True
1c47c0a tree = 908ad8d649db61b6ed22f97c95a87646616548bf   EQUAL=False
```

即累计 diff 覆盖的是 `7c70f53`（文档+代码定稿）而非封板后的 `1c47c0a`。它比 4 patch 多覆盖了 `7c70f53` 的 66 个文档文件，但**不含** `dc9abea` 与 `1c47c0a` 的交付包文件。这与"累计 diff 能还原到报告中的代码版本"存在口径落差：代码版本（`83fbe53` 的 tree）可还原，交付包版本（`1c47c0a`）不可还原。

### 1.5 CODE_MANIFEST.json

```
committedFiles = 76
pushed   = True
branch   = main
headCommit = 1c47c0acd7916b29611d16c92c9d24e3c8ef5f09
commitsInRound = 7
hashConvention: judgeHashes[].blobSha256 / committedFiles[].blobSha256 为 git BLOB 的 SHA256；
                worktree* 为 Windows 检出字节（core.autocrlf=true 差异）
```

逐条以真实 git blob 复核（`git hash-object` → `git cat-file blob` → SHA256）：

```
ok=70  bad=6
```

6 条不匹配全部是 manifest 自身及被封板重建的 5 个清单文件（`CODE_MANIFEST.json`、`commit-list.txt`、`git-diff-stat.txt`、`git-log.txt`、`git-status.txt`、`SHA256SUMS.txt`）——它们记录的是 `1c47c0a` 时的字节，而磁盘上是 `88e84fa` 的字节。属可解释的自指滞后，不是伪造。

`pushed=True` 这一字段与实测一致（已推送），但与 `FINAL-REPORT.md` 第 7 行"未推送"直接矛盾——该字段在 `1c47c0a` 时写入，说明**推送发生在报告写就之后**，而报告未更新。

### 1.6 核心脚本哈希

磁盘实测：

| 文件 | 字节 | SHA256 |
|---|---|---|
| `r49-watchdog-verify.ps1` | 98,727 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| `r49-watchdog-recheck.ps1` | 62,101 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
| `r52-negative-tests.ps1` | 59,865 | `B89F9F110E754848C7A2D6D704C22846E88A0EA64DA9E8697CF845E9DA1D488C` |
| `wd-main.ps1` | 11,729 | `F6F1D3793B2421288FBFC773138E72BC4195E80E2399A99F4772CE0B72D10C34` |

`FINAL-REPORT.md` §2 声称 `r52-negative-tests.ps1` = **59,779 B / `BE0F6819EDE48D25530BBAE0A4DCDD425CBAD7368C7FE5C1213598EF71328373`**。

对全部提交做 `git cat-file -s` 追踪：

```
b85d4f3 47780
a9e746f 53151
c40a952 56004
83fbe53 58801
7c70f53 58801
dc9abea 58801
1c47c0a 58801
88e84fa 58801
```

全历史 `git rev-list --all` 扫描 59,779 字节的版本：**不存在**。

结论：FINAL-REPORT 该行的字节数与 SHA256 **在任何提交中都不成立**。其余 3 个脚本的哈希与磁盘一致。

### 1.7 文件覆盖与外部引用

- 盘上 67 个文件，`SHA256SUMS` 列 65 条——缺列的恰好是 `RUNTIME-52.bundle`（249,676 B）与 `SHA256SUMS.txt` 自身。这是合理自指排除（bundle 无法自哈希，清单不自列），但报告 §3/§5 写的是"64 份文件哈希"，与实测 65 条不符。
- 83 个外部绝对路径引用中 2 个不存在：`F:\Claude\temp\r52-review\...\r46-judge.ps1` 与 `F:\Claude\temp\r52-review2\...\r46-judge.ps1`。二者是 Reviewer 会话的临时工作副本，仓库外，已随临时目录清理。属引用悬空，不影响仓库内 `runtime-001\impl\r46-judge.ps1`（16,872 B，`BCEEE213…8633`，已被 git 跟踪）。

---

## 2. 逐项对照任务书验证要求

| # | 要求 | 结果 | 证据 |
|---|---|---|---|
| 1 | SHA256SUMS 能否独立复验 | **部分成立**：对工作树 65/65；对自述 HEAD 48/65 不符 | §1.2 |
| 2 | Bundle 能否独立验证 | **不成立**：缺 base，空仓库 fetch 失败；且只含 `7c70f53` | §1.3 |
| 3 | Bundle/patch/累计 diff 能否还原报告版本 | **代码可还原**（patch→`83fbe53` tree `6c03c86…`）；**交付包版本不可还原**（bundle→`7c70f53` 且不自足，cumulative→`7c70f53`） | §1.3/1.4 |
| 4 | 交付文件是否缺失/重复/过期/矛盾 | **有矛盾**：`git-status.txt` 自记 6 个未提交改动；`pushed` 字段与报告"未推送"冲突；`FINAL-REPORT` 核心脚本哈希过期 | §1.2/1.5/1.6 |
| 5 | 文档中提交 SHA/文件 SHA/测试数量是否真实 | **提交 SHA 真实**（7 个全部存在且关系正确）；**文件 SHA 有 1 处不存在**；**测试数量真实**（62/62、42/62、13 双 PASS、7 分歧均复现） | §1.6、§3 |
| 6 | 是否有报告引用不存在的证据文件 | **有 2 处**（仓库外 Reviewer 临时副本路径） | §1.7 |

---

## 3. 独立复现的测试数字

在 `F:\DSH\tmp\r52-temp` 重定向 TEMP 后重跑 62 例套件（`_raw/T02-postfix-62.json`，耗时 91 s，exit 0）：

```
BASE_EVIDENCE=20261204T144553Z-WD-02-main-killed
NEGATIVE_CASES=62 REJECTED=62/62 (known limitations NOT counted: 1, skipped: 0)
VERDICT_AGREEMENT: structural divergences=0 claim divergences=0
CLAIM_DOUBLE_PASS=0
STRUCTURAL_DOUBLE_PASS=4   (L3-F/G/H/I 伪造独立性声明)
DOUBLE_FAIL_OR_INSUFFICIENT_AGREED=58
KNOWN-LIMITATION N34
```

包内 `negative-tests-postfix.json`：`total=62 rejected=62 claimDoublePass=0 structuralDoublePass=4 structDiv=0 claimDiv=0`；`negative-tests-prefix.json`：`total=62 rejected=42 claimDoublePass=13 structDiv=7 claimDiv=7`。

**这些数字全部可复现，报告如实记载。** 但数字的含义有限（见 L-4 报告）。

---

## 4. 对报告表述的具体纠正

| 编号 | 报告位置 | 表述 | 实测 |
|---|---|---|---|
| D-1 | FINAL-REPORT §2 | `r52-negative-tests.ps1` 59,779 B / `BE0F6819…` | 59,865 B / `B89F9F11…`；前者从未存在 |
| D-2 | FINAL-REPORT §3 | "64 份文件哈希" | 65 条（67 文件减 bundle 与自身） |
| D-3 | FINAL-REPORT §3 | "6 个提交" | 7 个（`4d2c6ca..round/runtime-52` = 7） |
| D-4 | FINAL-REPORT 封面 | "最终 HEAD `dc9abea`" | 包内其余文档与 manifest 用 `1c47c0a`；三者不一致 |
| D-5 | execution-report §0 | "分支 main 领先 origin/main 1 个提交，未推送" | 已推送，`origin/main == main` |
| D-6 | FINAL-REPORT §7 | "未推送" | 已推送 |
| D-7 | FINAL-REPORT §6 | "最终 HEAD `dc9abea`" | `1c47c0a`（FINAL 头）/ `88e84fa`（实测） |

这些是**文档层**缺陷（过期、互相矛盾、数字笔误），不是代码层缺陷。但任务书 TASK-01 的第 4/5 项正是要求交付文件之间不矛盾、文档中的 SHA 与数量真实，因此计入 FAIL。

---

## 5. 未覆盖范围（如实声明）

1. 未验证 `independent-review-round1.md`（58,610 B）与 `independent-review.md`（47,850 B）两份子会话报告是否真由独立会话产生——只能确认文件存在、字节与 manifest 一致。
2. 未验证 `03_ORCHESTRATION/*.jsonl` 中 19 条 Main 事件是否与实际调度一致——无第三方日志可对照。
3. 未验证 `command-results.jsonl` 中 6 条命令的 `durationMs` 是否真实——只能核对其 `logSha256` 与 `raw-logs/` 文件匹配（6/6 匹配）。
4. 未能访问 GitHub 远端做独立比对（`git ls-remote` 首次失败、重试成功返回 `88e84fa`，与本地 `origin/main` 一致，但无法验证远端是否有其他分支或保护规则）。
5. 未验证 `F:\Claude\temp\r52-prefix\*`（C03 修复前判定器副本）——该路径已不存在，故"修复前 42/62"只能用包内 `negative-tests-prefix.json` 陈述，无法端到端重跑。此项应按 TASK-02 要求记为 `INSUFFICIENT_EVIDENCE`。

---

## 附录：证据索引（任务书 §七 要求字段）

| 项 | 值 |
|---|---|
| 验收对象 HEAD（实测） | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| 报告声称 HEAD | `1c47c0acd7916b29611d16c92c9d24e3c8ef5f09` |
| 验收时间 | 2026-12-05T12:14:37 - 14:05 +08:00 |
| 执行者 | lead（Main Orchestrator） |
| 复核者 | Reviewer-2（盲审） |
| 本文件 SHA256（附录追加前） | `26329931BCFC9BF225188ADA4A06C913E5CFF32B29E218217281C3DE31EE7A54` |
| 原始日志目录 | `_raw/` |
| 判定器 verify SHA256 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| 判定器 recheck SHA256 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
