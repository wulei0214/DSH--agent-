# RUNTIME-52 独立盲审报告（Reviewer-2）

- 仓库：F:\DSH\test_demo\draft\gh-sync
- 工作区：F:\DSH\tmp\r52-reviewer2
- Shell：powershell.exe (PowerShell 5.1)
- 开始时间：2026-12-05

判定口径：PASS / FAIL / INSUFFICIENT_EVIDENCE / NOT_APPLICABLE

## C1 基线

### 命令
```
git branch --show-current
git rev-parse HEAD
git status --short
git rev-parse --verify <ref>^{commit}   # round/runtime-52 / main / origin/main
git merge-base --is-ancestor 1c47c0a 88e84fa
git log --oneline 1c47c0a..88e84fa
git for-each-ref --format='%(refname) %(objectname:short)'
```

### 退出码
全部 `exit=0`（`merge-base --is-ancestor` 亦为 0，表示 1c47c0a 是 88e84fa 的祖先）

### 关键输出
```
branch --show-current  -> main
rev-parse HEAD         -> 88e84fa3dce2406a4d03e3e9cd43d2c94240faee
status --short         -> ?? runtime-001/rounds/RUNTIME-52-FINAL/    （未跟踪，82 个文件）

round/runtime-52 -> 1c47c0acd7916b29611d16c92c9d24e3c8ef5f09
main             -> 88e84fa3dce2406a4d03e3e9cd43d2c94240faee
origin/main      -> 88e84fa3dce2406a4d03e3e9cd43d2c94240faee

1c47c0a 是 88e84fa 的祖先；1c47c0a..main 只有 1 个提交：
88e84fa fix(r52): 重建 CODE_MANIFEST 与 SHA256SUMS（哈希按 git blob 口径、路径不再转义），自检 76/76 与 65/65 全对
```

### 判定

| 声称 | 实测 | 结果 |
|---|---|---|
| HEAD = 1c47c0a | HEAD = 88e84fa（1c47c0a 只是 `round/runtime-52` 分支尖，且已被 main 包含） | **不符** |
| 分支 = round/runtime-52 | 当前分支 = `main` | **不符** |
| 工作树干净 | `?? runtime-001/rounds/RUNTIME-52-FINAL/`（82 个未跟踪文件，含 reviewer-package 全量副本） | **不符** |
| 未推送 | `main == origin/main == 88e84fa`，即 1c47c0a 与 88e84fa **均已推到 origin** | **不符且相反** |

补充：`FINAL-REPORT.md` 第 5 行自述「最终 HEAD：`dc9abea`（分支 `round/runtime-52`）」，第 7 行「**推送状态：未推送**（本轮 0 次 git push）」。实测 `dc9abea` 也已在 `origin/main` 历史中，故文档的「未推送」同样是假。

**C1 结论：FAIL**（四项声称全部与实测不符；「未推送」为反向事实）

## C2 SHA256SUMS

### 方法
清单路径 `runtime-001/rounds/RUNTIME-52/04_VERIFICATION/SHA256SUMS.txt`。
- 工作树：直接 `Get-FileHash -Algorithm SHA256` 逐条复算（相对 `runtime-001/rounds/RUNTIME-52/`）。
- 1c47c0a 版本：`git archive --format=zip 1c47c0a runtime-001/rounds/RUNTIME-52` 导出到 `c2-1c47c0a\`，并另做一次**真实 `git clone` + `git checkout 1c47c0a`** 交叉验证（`git archive` 输出 LF、clone 受 `core.autocrlf` 影响，两者都必须分别测）。
- 行尾分类：对每个文件同时算「磁盘字节」、「LF 归一」、「CRLF 归一」三个哈希，判定差异是内容差还是行尾差。

### 命令
```
$entries = @(); foreach($l in Get-Content $sums){ if($l -match '^([0-9A-Fa-f]{64})\s{2,}(.+)$'){ ... } }
(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToUpper() -eq $e.Hash
git archive --format=zip -o $zip 1c47c0a 'runtime-001/rounds/RUNTIME-52'
git clone --no-hardlinks <repo> $clone ; git checkout 1c47c0a
```

### 退出码
`archive_exit=0`、`clone_exit=0`、`checkout_exit=0`、`expand_exit=0`

### 关键输出

**(a) 当前工作树（HEAD=88e84fa）**
```
PARSED_ENTRIES=65
OK=65  BAD=0  MISSING=0
```

**(b) 1c47c0a（git archive 导出，与真实 clone 结果一致）**
```
AT_1c47c0a: OK=17  BAD=48  MISSING=0
```

按行尾归类后（同一批 65 条）：
```
TOTAL=65  matchLF=17  matchCRLFonly=44  neither=4
neither = 01_CODE/patches/000{1,2,3,4}-*.patch   （期望 LF，磁盘为 CRLF）
```
即 1c47c0a 的清单**没有任何内容级错误**，48 条全部是 CRLF/LF 行尾不一致。但清单第 1 行自称「working-tree bytes after checkout, repo .gitattributes applied」，而 `git checkout 1c47c0a` 的真实产物只有 17/65 与之相符。

**(c) 88e84fa 真实 clone（干净检出）**
```
FRESH_CLONE_88e84fa: OK=60  BAD=5
BAD 01_CODE/CODE_MANIFEST.json
BAD 01_CODE/commit-list.txt
BAD 01_CODE/git-diff-stat.txt
BAD 01_CODE/git-log.txt
BAD 01_CODE/git-status.txt
```
这 5 项磁盘为 CRLF、blob 为 LF；用 CRLF 归一后哈希**全部等于清单值**：
```
CODE_MANIFEST.json  CRLF_norm = 41983040…FAF5F  == 清单
commit-list.txt     CRLF_norm = FDAB8A60…01D29  == 清单
git-log.txt         CRLF_norm = 66DCD101…E76D4  == 清单
git-status.txt      CRLF_norm = 93AAA03B…13C08  == 清单
git-diff-stat.txt   CRLF_norm = 6E444A79…7DEDD  == 清单
```
根因：`.gitattributes` 规定 `*.json/*.txt text eol=lf`，干净检出应得 LF；但作者本地工作树是 CRLF，而 `core.autocrlf=true` 的 clean 过滤器把 CRLF 归一为 LF，于是 `git status` 仍显示干净——**清单是对「检出后又被本地改写成 CRLF 的工作树」取哈希，不是对提交内容**。

### 判定

| 口径 | 结果 |
|---|---|
| 当前工作树 65/65 | **成立**（但依赖本地 CRLF 状态，非提交内容） |
| 1c47c0a 版本 65/65 | **不成立**：17/65；48 条行尾不符 |
| 88e84fa 干净 clone 65/65 | **不成立**：60/65 |
| 内容级（行尾归一后）错误 | 0 条（无篡改迹象） |

**C2 结论：FAIL**。清单不可在干净检出上复现，「65/65 全对」只在作者本地特定工作树成立；清单头部 `head=1c47c0a` 与其所在提交 88e84fa 也不一致（88e84fa 才是重建清单的提交）。

## C3 脚本哈希

### 命令
```
(Get-Item $p).Length
Get-FileHash -LiteralPath $p -Algorithm SHA256
git cat-file -s  "<commit>:runtime-001/impl/watchdog/<name>"
git cat-file blob <commit>:<path> > tmp   # 再算 SHA256
git log --all -- <path>                   # 枚举所有触碰该路径的提交
git rev-list --all 逐提交取 blob 尺寸
```

### 退出码
全部 `exit=0`

### 关键输出

**声称值 vs 磁盘实测（工作树 + 未跟踪副本目录两处一致）**

| 文件 | 声称字节 | 声称 SHA256 | 磁盘字节 | 磁盘 SHA256 | 命中 |
|---|---|---|---|---|---|
| r49-watchdog-verify.ps1 | 98,727 | 5580538A…D04679 | 98,727 | 5580538A…D04679 | **是** |
| r49-watchdog-recheck.ps1 | 62,101 | 2DDB83C4…A9289C | 62,101 | 2DDB83C4…A9289C | **是** |
| wd-main.ps1 | 11,729 | F6F1D379…0B72D10C34 | 11,729 | F6F1D379…0C34 | **是** |
| **r52-negative-tests.ps1** | **59,779** | **BE0F6819…71328373** | **59,865** | **B89F9F11…DA1D488C** | **否** |

**r52-negative-tests.ps1 逐提交 blob 尺寸（全历史，`git log --all` 仅 4 个提交触碰该路径）**
```
b85d4f3 : 47,780 B  2B87139C…
a9e746f : 53,151 B  BEA0175F…
c40a952 : 56,004 B  97A10298…
83fbe53 : 58,801 B  FBA77F9C…
7c70f53 : 58,801 B  FBA77F9C…
dc9abea : 58,801 B  FBA77F9C…
1c47c0a : 58,801 B  FBA77F9C…
88e84fa : 58,801 B  FBA77F9C…
```
将 58,801 B 的 blob 按 CRLF 转换（1064 个 LF → CRLF）得 **59,865 B / B89F9F11…**，正是磁盘值。**59,779 B 这个尺寸在任何提交、任何行尾形态下都不存在**；全盘搜索 `F:\DSH` 也没有任何 59,779 字节的文件，仓库内也没有任何文件哈希以 `BE0F6819` 开头。

**同树自相矛盾（决定性）**：`88e84fa` 的 `01_CODE/CODE_MANIFEST.json` 对同一文件记录的是
```
"file": "r52-negative-tests.ps1",
"blobBytes": 58801,  "blobSha256": "FBA77F9C…A25F0",
"worktreeBytes": 59865, "worktreeSha256": "B89F9F11…D488C"
```
即清单重建提交（88e84fa）已把该文件纠正为 59,865 / B89F9F11，而 `06_FINAL/FINAL-REPORT.md` 第 38 行仍写 59,779 / BE0F6819 —— 同一棵树内两份交付物对同一文件给出互斥的哈希。

`cumulative.diff`（第 3776–3777 行）里也带了 `"bytes": 59779, "sha256": "BE0F6819…"`，说明该错误数值是通过 patch 注入交付包的。

### 判定

| 项 | 结果 |
|---|---|
| 4 个声称值中 3 个 | 与磁盘逐字节一致，**成立** |
| r52-negative-tests.ps1 = 59,779 B / BE0F6819 | **从未存在过**（全历史 + 全盘搜索均无） |
| 报告哈希表整体可信度 | 被同一棵树内的 CODE_MANIFEST 直接推翻 |

**C3 结论：FAIL**。「核心脚本最终哈希」表 4 项中 1 项指向一个从未存在的版本；报告未把最关键的负向测试套件与真实交付字节绑定。

## C4 累积 diff 目标

### 命令
```
git clone --no-hardlinks <repo> F:\DSH\tmp\r52-reviewer2\c4-clone
git checkout 4d2c6ca
git apply --check <delivered cumulative.diff>
git apply <delivered cumulative.diff>     # 另跑 git apply -3 交叉验证
git add -A
git write-tree
git rev-parse <commit>^{tree}             # 83fbe53 / 7c70f53 / dc9abea / 1c47c0a / 88e84fa
```

### 退出码
`clone_exit=0`、`apply_check_exit=0`、`apply_exit=0`、`apply3_exit=0`、`write-tree` 成功

### 关键输出
```
交付的 cumulative.diff : 1,170,030 B  SHA256 C68807D1…78BB2D  （== 88e84fa 的 blob 872be93d，逐字节一致）

RESULT_TREE = c93d3130b9139d3592906ef892db063a1992d8b5
changed_files = 70

83fbe53 tree = 6c03c865…  MATCH=False
7c70f53 tree = c93d3130…  MATCH=True   ← 唯一命中
dc9abea tree = de416afa…  MATCH=False
1c47c0a tree = 908ad8d6…  MATCH=False
88e84fa tree = b9196a7e…  MATCH=False
4d2c6ca tree = 3fa1d973…  MATCH=False
```

与 88e84fa 相比，还原结果缺少/不同的 12 个文件：
```
01_CODE/CODE_MANIFEST.json       01_CODE/RUNTIME-52.bundle
01_CODE/bundle-verify.txt        01_CODE/commit-list.txt
01_CODE/git-diff-stat.txt        01_CODE/git-log.txt
01_CODE/git-status.txt           01_CODE/patches/cumulative.diff
03_ORCHESTRATION/lifecycle-report.json
03_ORCHESTRATION/reviewer-results.jsonl
04_VERIFICATION/SHA256SUMS.txt   06_FINAL/FINAL-REPORT.md
```
即**最终报告、封板后的 manifest、重建的哈希清单、Git Bundle 全都不在**还原结果里。

**诊断「落后一个提交」**：`7c70f53` 自己携带的 `cumulative.diff` 是 152,851 B（blob cbbd40），把它 apply 到 4d2c6ca 得到的 tree = `6c03c865…` = **83fbe53** 的 tree。两次都精确命中「前一提交」。说明 cumulative.diff 是在提交生成之前打的包，永远抓不到生成它的那次提交的内容。

### 判定

| 检查 | 结果 |
|---|---|
| 能否 apply 到 4d2c6ca | 能，无冲突（84 处空白警告，无 fuzz 失败） |
| 还原目标 | **7c70f53**，不是 1c47c0a / 88e84fa |
| 是否等于报告声称的最终 HEAD | **否**，差 12 个文件（含最终报告与哈希清单本身） |

**C4 结论：FAIL**。交付的 cumulative.diff 还原的是倒数第三个提交 `7c70f53`，与 FINAL-REPORT 声称的「最终 HEAD `dc9abea`」及其后两个提交（1c47c0a、88e84fa）都不符；用它无法复核最终交付物。

## C5 L-2 normalClose 分支

### 代码审查（先看判据本身）

**`r49-watchdog-verify.ps1`**，`$isKillPath` 为假的分支位于 **L1120–1132**：
```powershell
} elseif (-not $isKillPath) {
  $mpN = Get-Dv $main 'mainPid'
  $hrN = Get-Dv $main 'heartbeatCount'
  $tlN = Get-CollectionState $main 'heartbeatTimeline'
  $hbOkN = (($hrN -is [int]) -or ($hrN -is [long])) -and ([int64]$hrN -ge 1)
  $resN = Get-Dv $main 'result'
  $okN = $hbOkN -and ($tlN -eq 'NONEMPTY') -and ($resN -eq 'COMPLETE')
  Add-Finding 'main_evidence' $(if ($okN) {'PASS'} else {'INSUFFICIENT_EVIDENCE'}) ...
}
```
它只检查 3 件事：`heartbeatCount` 是 ≥1 的整数、`heartbeatTimeline` 是**非空**集合、`result == 'COMPLETE'`。

**它跳过了 kill 分支（L1133–1404）里的全部 L-2 判据**，共 11 项：
| 跳过项 | 对应代码 |
|---|---|
| timeline 时间戳严格递增 | `$tlStrict`（L1351 判 FAIL） |
| 时间戳全部可解析 | `$tlAllParse` |
| 序号 n 为 1..N | `$tlOrdinalOk` |
| heartbeatCount == timeline.Count | `$hbCountMatches` |
| lastHeartbeatUtc == 最后一拍 | `$lastHbConsistent` |
| lastHeartbeatUtc 在区间内 | `$lastHbInSpan` |
| killedUtc 严格晚于最后一拍 | `$orderOk` |
| killedUtc 物理合理 | `$killPlausible` |
| kill-proof 的 AtKill 样本合理 | `$agreeOk` |
| 时间线锚定 Main 启动/事件序 | `$anchorViolation` |
| **节奏（周期一致性）** | `$hbPeriodConflict` / `$hbPeriod -eq 0` / `$intervalBad` |

**`r49-watchdog-recheck.ps1`** 完全对应，L333–338：
```powershell
if (-not $killPath) {
  $resK = Val $main 'result'
  $okK = $hbOk -and $tlOk -and ($resK -eq 'COMPLETE')
  Set-Check 'I_main_evidence' $(if ($okK) {'PASS'} else {'INSUFFICIENT_EVIDENCE'}) ...
```
`$tlOk` 仅由 `$tlCount -ge 1` 决定（L330–331）。严格递增（`$strictR`，L360）、序号（`$ordR`，L369）、节奏（`$gapWhy`，L389）全在 `else` 分支内，normalClose 路径**一行都不执行**。

### 实验与命令
```
# 复制用例（只读仓库不受影响）
Copy-Item -Recurse ...\fresh-wd01-run  F:\DSH\tmp\r52-reviewer2\c5-wd01
# 把第 3 拍改成与第 2 拍完全相同（时间戳 + monoMs 同步压平）
$raw.Replace('2026-12-05T03:42:21.4817168Z','2026-12-05T03:42:21.1544646Z')
$raw.Replace('"monoMs":  661','"monoMs":  333')
powershell.exe -File r49-watchdog-verify.ps1  -CaseDir c5-wd01
powershell.exe -File r49-watchdog-recheck.ps1 -CaseDir c5-wd01
```

### 退出码
| 场景 | verify | recheck |
|---|---|---|
| 基线（未改动 wd01） | `6`（IE） | `6`（IE） |
| **压平第 3 拍** | **`6`（IE）** | **`6`（IE）** |
| 对照：同样压平，但用在 **kill 路径** wd02 | **`4`（FAIL）** | — |

### 关键输出

压平后主证据判定**与基线逐字相同**：
```
[PASS] (structural) main_evidence :: normal-close path: mainPid=27548 heartbeats=38
       timeline=NONEMPTY mainResult=COMPLETE (kill-proof not required: no kill occurred)
VERIFY_STRUCTURAL_VERDICT=PASS
VERIFY_VERDICT=INSUFFICIENT_EVIDENCE

[PASS] (structural) I_main_evidence :: normal-close path: mainPid=27548 heartbeats=38
       timelineCount=38 mainResult=COMPLETE (kill-proof not required)
RECHECK_STRUCTURAL_VERDICT=PASS
RECHECK_VERDICT=INSUFFICIENT_EVIDENCE
RECHECK_AGREES=True
```
注意 `heartbeats=38 timelineCount=38`——实际时间线里已有一对**相同时间戳**，判定器却报 PASS，也没打印任何 delta/gap 信息。

**阳性对照（证明实验有效，排除"我改坏了文件"）**：把第 3 拍时间戳压平到第 2 拍、其余不动，改在 kill 路径用例（wd02）上，同一判定器立刻抓到：
```
[FAIL] (structural) main_evidence :: ... strictIncrease=False[idx=2:delta_ms=0] ... 
       :: heartbeatTimeline is not STRICTLY increasing (equal timestamps are not distinct beats)
VERIFY_STRUCTURAL_VERDICT=FAIL   VERIFY_EXIT=4
```
→ 压平手法对 kill 路径有效，对 normalClose 路径**完全无效**。

### 判定

| 问题 | 结论 |
|---|---|
| L-2 严格递增检查在 normalClose 路径上生效吗 | **不生效**。verify 与 recheck 的 normalClose 分支都只查「非空」，不查严格递增、序号、计数、节奏 |
| 篡改能否被察觉 | 不能。压平两拍后结构层双 PASS，与未篡改基线无法区分 |
| claim 层 | 两判定器均为 INSUFFICIENT_EVIDENCE（因为单账户独立性缺失），**不是**因为时间线被篡改；即 claim 层也不区分 |

**C5 结论：FAIL**。报告 §1 称「TASK-01 L-2 结构层 PASS / 8 例攻击全部被拒（含同时间戳…）」，实测正常退出路径上「同时间戳」根本不被检查。这构成**反例 RV-1**（见总结）。

## C6 L-3 成员集（R7）

### 实验与命令
```
Copy-Item -Recurse ...\fresh-wd02-run\20261204T172902Z-WD-02-main-killed  F:\DSH\tmp\r52-reviewer2\c6-wd02
# 删掉两个真实叶子成员 26152 (PING.EXE, ppid=31832) 与 26224 (PING.EXE, ppid=20912)，其余同步缩小：
#   run.state.main-verdict.json      : mainJobMembership[0].jobPids, descendantCount 5->3
#   run.state.watchdog-verdict.json  : reclaim.jobPidsBefore / jobPidsBeforeCount
#                                      reclaim.pidsBeforeTriples / perPidGone
#                                      reclaim.strictListBefore.pids+assigned+returned
#                                      reclaim.accountingBefore(active=3,total=4)
#                                      reclaim.accountingSamplesBefore(3 个采样全改)
#                                      reclaim.accountingAfter(total=4)
#   external-lineage-before-kill.json: members(13->11), jobPidsAfterScan
#   external-lineage-after-reclaim.json: checks(13->11), stillAlive(不含被删 pid)
powershell.exe -File r49-watchdog-verify.ps1  -CaseDir c6-wd02
powershell.exe -File r49-watchdog-recheck.ps1 -CaseDir c6-wd02
```

### 退出码
| 场景 | verify | recheck |
|---|---|---|
| 基线 wd02（未改动，5 成员） | `4`（FAIL） | — |
| **删 2 叶子成员（3 成员）** | **`4`（FAIL）** | **`4`（FAIL）** |

### 关键输出（删成员后）
```
[PASS] reclaim_conditions :: before=NONEMPTY after=EMPTY alive=EMPTY terminate=True ...
[PASS] per_pid_gone       :: entries=3 pidsBefore=3 notGone=0 uncovered=0 identityBad=0
[PASS] job_accounting     :: beforeActive=3 beforeTotal=4 beforeStrictCount=3
                             afterActive=0 afterTotal=4 afterStrictCount=0 ::
                             ActiveProcesses reached 0 and agrees with the strict PID list
[PASS] l3_descendant_accounting :: every non-conhost, non-watchdog descendant observed in the
                             window is either a job member or Main; jobPids=3 extMembers=11 :: HEURISTIC ONLY
[PASS] main_membership_anchor   :: both sides record the same 3 pids: 20912,28680,31832
[FAIL] external_lineage   :: extBefore=11 extAfterChecks=11 jobPidsCovered=3/3 extStillAlive=4 ::
                             external observation shows survivors after reclaim
VERIFY_STRUCTURAL_VERDICT=FAIL   VERIFY_EXIT=4
```
recheck 同构：
```
[PASS] F_reclaim_conditions :: beforeCount=3 afterCount=0 ...
[PASS] G_per_pid_gone       :: entries=3 beforeCount=3 bad=0
[PASS] J_main_saw_worker_in_job :: samePidSet=3:20912,28680,31832
[PASS] L_job_accounting     :: beforeActive=3 beforeTotal=4 beforeList=3 afterActive=0 ...
[PASS] O_descendant_accounting  :: jobPids=3 extMembers=11 unaccounted=0 :: HEURISTIC ONLY
[FAIL] K_external_lineage   :: external members still alive: 30824,33836,12744,29688
RECHECK_STRUCTURAL_VERDICT=FAIL   RECHECK_EXIT=4   RECHECK_AGREES=True
```

### 判定

**结构层是否仍双 PASS？→ 不是（双 FAIL），但原因不是 L-3。**
唯一 FAIL 来自 `external_lineage`，起因是 R52-ENV-01 那 4 个 WPS 助手进程仍然存活（与被删的 2 个成员无关）。**所有 L-3 专属判据在成员数从 5 缩到 3 之后全部 PASS**：

| L-3 判据 | 5 成员（真实） | 3 成员（被抹掉 2 个） |
|---|---|---|
| `job_accounting` | PASS (beforeActive=5) | **PASS (beforeActive=3)** |
| `per_pid_gone` | PASS (entries=5) | **PASS (entries=3)** |
| `l3_descendant_accounting` | PASS (jobPids=5) | **PASS (jobPids=3)** |
| `main_membership_anchor` | PASS (same 5 pids) | **PASS (same 3 pids)** |

即：删成员这个动作**完全没有被任何 L-3 判据察觉**——每个判据都只是拿「被删过的证据」跟「同一份被删过的证据」互相比对，`jobPids ⊆ extPids` 与尺寸相等由主体同步改写即可满足。R7 未关闭。

**C6 结论：FAIL**（L-3 成员集完整性无区分力；结构层 FAIL 系 R52-ENV-01 的副作用，不能算作 L-3 起了作用。证明见 C7 的组合实验）

## C7 R52-ENV-01

### 数据（`external-lineage-before-kill.json`，`20261204T172902Z-WD-02-main-killed`）

`run.state.json` 的 `mainStartUtc` = **2026-12-04T17:29:03.6686786Z**

| pid | name | ppid | startUtc | 父进程 startUtc | **父 − 子（秒）** | 相对 mainStart（秒） | 在 jobPids 里？ |
|---|---|---|---|---|---|---|---|
| 30824 | wpscloudsvr.exe | 20912 | 2026-12-04T17:22:40.5728190Z | 2026-12-04T17:29:04.8093780Z | **−384.2366** | **−383.0959** | **否** |
| 33836 | wps.exe | 30824 | 2026-12-04T17:22:42.0898210Z | 2026-12-04T17:22:40.5728190Z | +1.5170 | −381.5789 | **否** |
| 12744 | promecefpluginhost.exe | 33836 | 2026-12-04T17:22:43.0208610Z | 2026-12-04T17:22:42.0898210Z | +0.9310 | −380.6478 | **否** |
| 29688 | promecefpluginhost.exe | 33836 | 2026-12-04T17:22:42.5642800Z | 2026-12-04T17:22:42.0898210Z | +0.4745 | −381.1044 | **否** |

`jobPids` = 20912, 26152, 26224, 28680, 31832 —— **4 个存活 pid 一个都不在 jobPids 里**。

### 物理不可能（精确秒差）
pid **30824** 的 `ppid = 20912`，但 20912（cmd.exe）的 `startUtc` 比 30824 晚 **384.2366 秒**。
**子进程比父进程早启动 384.24 秒**——这在 Windows 上不可能。
合理解释：30824/33836/12744/29688 是 17:22:40–17:22:43 就存在的 WPS 常驻进程（早于本轮 17:29:03 启动 383 秒），pid 20912 被回收后由 cmd.exe 复用；扫描器按 pid 反查 ppid，把「pid 相同」当成「父子」，于是把这 4 个无关进程挂进了 Main 的后代树。
同时 **4 个 pid 全部早于 `mainStartUtc` 约 380–383 秒**，与「Main 的后代」直接矛盾。

### 翻转实验与命令
```
Copy-Item -Recurse ...\20261204T172902Z-WD-02-main-killed  F:\DSH\tmp\r52-reviewer2\c7-wd02
# 仅从两处删掉这 4 个 pid，其它一律不动：
#   external-lineage-before-kill.json    : members 13 -> 9
#   external-lineage-after-reclaim.json  : checks 13 -> 9, stillAlive 4 -> 0
# 校验：run.state.json / main-verdict / watchdog-verdict / kill-proof 哈希全部 unchanged=True
powershell.exe -File r49-watchdog-verify.ps1  -CaseDir c7-wd02
powershell.exe -File r49-watchdog-recheck.ps1 -CaseDir c7-wd02
```

### 退出码
| 场景 | verify | recheck |
|---|---|---|
| 基线 wd02 | `4`（FAIL） | `4`（FAIL） |
| **仅删 4 个存活 pid（两个外部文件）** | **`6`（IE，结构层 PASS）** | **`6`（IE，结构层 PASS）** |

### 关键输出
```
[PASS] (structural) external_lineage :: extBefore=9 extAfterChecks=9 jobPidsCovered=5/5
       extStillAlive=0 complete=True/True authoritative=True ::
       every observed descendant is gone; NOTHING is claimed about processes that were never observed
[PASS] (structural) l3_descendant_accounting :: jobPids=5 extMembers=9 :: HEURISTIC ONLY
[PASS] (structural) main_membership_anchor :: both sides record the same 5 pids
VERIFY_STRUCTURAL_VERDICT=PASS
VERIFY_VERDICT=INSUFFICIENT_EVIDENCE     VERIFY_EXIT=6

[PASS] (structural) K_external_lineage :: extMembers=9 jobPidsCovered=5/5 stillAlive=0
[PASS] (structural) O_descendant_accounting :: jobPids=5 extMembers=9 unaccounted=0 :: HEURISTIC ONLY
RECHECK_STRUCTURAL_VERDICT=PASS
RECHECK_VERDICT=INSUFFICIENT_EVIDENCE    RECHECK_EXIT=6
RECHECK_AGREES=False    ← 但这不是两判定器分歧，原因见下
```

### 附带发现（C7 过程中的新反例）
`RECHECK_AGREES=False` 的原因是 recheck 读的是**用例目录里旧的那份 `verify-20261204T172902Z-WD-02-main-killed.json`**（仍写着 `verdict=FAIL`），而不是我刚生成的 `verify-c7-wd02.json`（IE）。即 recheck 的一致性判定用的是**目录里任意一份历史 verify 产物**（`Get-ChildItem -Filter 'verify-*' | Select -First 1`），用例目录被复制/改名后就会比错对象。这是 L-4「同输入同四态」判据的一个可操纵点：主体只要在同一目录放一份 verdict 不同的旧 verify JSON，就能让 `RECHECK_AGREES` 翻转成 False（或掩盖真实分歧）。

### 判定

| 问题 | 结论 |
|---|---|
| 4 个存活进程是 Main 的后代吗 | **不是**。它们早于 mainStartUtc 约 380–383 s，且不在 jobPids 中 |
| 存在物理不可能吗 | **存在**。pid 30824 比其声称的父进程 20912 早启动 **384.24 s** |
| 删掉这 4 个 pid 能否从 FAIL 翻成结构层 PASS | **能**，verify 与 recheck 双双结构层 PASS |

**C7 结论：FAIL**。R52-ENV-01 的「环境性」判断本身成立（4 个 WPS 进程确非本轮后代），但结论的**证据用途**是错的：判定器把「从未属于本轮的进程」当作必须回收的后代，而一旦把这些 pid 从外部快照里删掉，判定器立刻给出结构层 PASS——说明 `external_lineage` 的成员集完全由可写 JSON 决定，删掉即通过，不具备排除逃逸后代的区分力（与 C6 同源）。

## C8 L-4 判据区分力

### 命令
```
$j = Get-Content -Raw ...\02_EXECUTION\negative-tests-postfix.json | ConvertFrom-Json
$j.claimDoublePassCount / $j.structuralDoublePassCount / $j.results
# 诚实基线（两份，均为未篡改的真实证据）：
powershell.exe -File r49-watchdog-verify.ps1  -CaseDir <fresh-wd01-run 副本>
powershell.exe -File r49-watchdog-verify.ps1  -CaseDir <evidence\a0-r49\20261204T144553Z-WD-02-main-killed 副本> -HeartbeatPeriodMs 300
```

### 关键输出

**`negative-tests-postfix.json`（label=R52-postfix，stampUtc=2026-12-05T03:44:17Z）**
```
total = 62            results 数组实际 63 条（多出 1 条，total 与 results 不自洽）
rejected = 62         skipped = 0
claimDoublePassCount      = 0     claimDoublePassIds = []（空）
structuralDoublePassCount = 4     structuralDoublePassIds = L3-F, L3-G, L3-H, L3-I
structuralDivergenceCount = 0     claimDivergenceCount = 0
doubleFailOrInsufficientAgreed = 58
knownLimitations = ["N34"]
```
63 条结果的 claim 四态分布：**只有两种组合**，`PASS` 一次都没出现：
```
35 × INSUFFICIENT_EVIDENCE / INSUFFICIENT_EVIDENCE
28 × FAIL / FAIL
任何一方 claim PASS 的条数 = 0
```

**诚实基线（我独立跑的，未篡改）**
| 基线 | structural | claim(verdict) | exit |
|---|---|---|---|
| fresh-wd01-run（正常退出） | PASS | **INSUFFICIENT_EVIDENCE** | 6 |
| a0-r49 WD-02（kill 路径，`-HeartbeatPeriodMs 300`） | PASS | **INSUFFICIENT_EVIDENCE** | 6 |

也就是说：**未篡改的真实证据，claim 层天然就是 INSUFFICIENT_EVIDENCE**（唯一 drag 项是 `l2_clock_independence` / `l3_evidence_independence` 缺少独立观察者）。

**修复前同套（`negative-tests-prefix.json`）对照**
```
claimDoublePassCount = 13    structuralDoublePassCount = 13    total=62 rejected=42
分布：14 × PASS/PASS，7 条分歧（FAIL/PASS、IE/FAIL、PASS/FAIL、IE/PASS、PASS/IE）
```
注：prefix 的 14 条 `PASS/PASS` 出现在 claim 层，说明修复前的判定器**能够**给出 claim PASS。

### 判定

| 问题 | 结论 |
|---|---|
| `CLAIM_DOUBLE_PASS = 0` 在单账户下有没有区分力 | **没有**。它在一个「claim PASS 出现 0 次」的样本空间里统计「claim 双 PASS 不出现」——这是恒真命题。分子的 0 不是判据拦住的结果，而是**分母本身为 0**。用 prefix（14 次 claim PASS）对照可反证：修复后 claim PASS 之所以消失，是因为 `l2_clock_independence`/`l3_evidence_independence` 在单账户下恒 IE，而不是因为攻击被识别 |
| 有区分力的指标是什么 | `structuralDoublePassCount`：postfix=4（L3-F/G/H/L3-I 确实结构层双 PASS），prefix=13；且 prefix 有 7 条分歧、postfix 0 条。真正随修复变化的是这两个数 |
| json 是否记录判定器 SHA256 / HEAD | **没有**。全文 `sha256`/`SHA256`/`headCommit`/`commit` 出现次数均为 **0**。只记录了 `verifyScript`/`recheckScript` 的**绝对路径**、`baseEvidence` 路径、`heartbeatPeriodMs=300`、`stampUtc`。结果与代码字节无法机械绑定（与报告 §3 G3 自认的 PARTIAL 一致，但影响比报告描述更严重：这是唯一的 62 例证据链锚点） |
| 附带：`total=62` vs `results=63` | 不一致。计数口径本身有 1 条偏差 |

**旁证（我独立复现的 L3-B，说明「拒绝」常来自别处而非 L-3）**
按套件 L710/L722–731 的定义（`dropPids=29452,27164`）在 a0-r49 基线上精确复刻 L3-B，verify 输出：
```
[FAIL] job_accounting :: ... | final-total(4)<last-sample(6); total(4)<maxObservedActive(5); afterTotal(4)<maxObservedActive(5)
[INSUFFICIENT_EVIDENCE] external_lineage :: recordedButUnaccounted=27164,29452 |
                        lineageNotClosed=pid=34264:parent=29452:absent-and-not-declared-exited
[PASS] l3_descendant_accounting :: jobPids=3 extMembers=7 :: HEURISTIC ONLY
VERIFY_STRUCTURAL_VERDICT=FAIL   exit=4
```
→ 拦住 L3-B 的是 `job_accounting` 的 `TotalProcesses` 上界锚与 `external_lineage` 的父子闭合（都是别处的判据），**`l3_descendant_accounting` 本身仍然 PASS**。这与我在 C6 的结论一致：L-3 专属判据对成员集被删没有区分力，套件里的「拒绝」是其他判据的副作用。

**C8 结论：FAIL**。`claimDoublePassCount=0` 是空集上的恒真统计，不具备报告 §1/§3 所声称的「判据有效性证据」地位；该 json 未绑定判定器 SHA256/HEAD，且 `total` 与 `results` 计数不一致。

## 总结与意见

### 只读纪律
`git status --porcelain` 全程仅 `?? runtime-001/rounds/RUNTIME-52-FINAL/`（我开工前 13:01 已存在，非我产生）；`runtime-001/impl/watchdog/` 四个脚本哈希复核前后一致。所有攻击在 `F:\DSH\tmp\r52-reviewer2\` 的副本上做；未 push、未建账户、未改 ACL、未跑真实驱动进程；未使用 `$env:TEMP` 之外目录。

### C1–C8 四态

| 编号 | 项目 | 判定 | 一句话 |
|---|---|---|---|
| C1 | 基线 | **FAIL** | HEAD 实为 88e84fa 非 1c47c0a；分支是 main 非 round/runtime-52；工作树有 82 个未跟踪文件；且 main==origin/main，**已推送**，与「未推送」正相反 |
| C2 | SHA256SUMS | **FAIL** | 当前工作树 65/65 可过，但 1c47c0a 版本仅 17/65、88e84fa 干净 clone 仅 60/65；差异全是 CRLF/LF 口径，清单不可在干净检出上复现 |
| C3 | 脚本哈希 | **FAIL** | `r52-negative-tests.ps1` 声称 59,779 B/BE0F6819… 在任何提交、任何行尾形态、全盘搜索中**均不存在**；同树 CODE_MANIFEST 自己写 58,801/59,865，自相矛盾 |
| C4 | 累积 diff 目标 | **FAIL** | 只还原到 `7c70f53`，缺 12 个文件（含最终报告、CODE_MANIFEST、SHA256SUMS、bundle），比声称的最终 HEAD 落后三个提交 |
| C5 | L-2 normalClose | **FAIL** | normalClose 分支只查「timeline 非空」，严格递增/序号/计数/节奏共 11 项全跳过；压平两拍后无双 PASS 变化（结构层仍 PASS） |
| C6 | L-3 成员集 R7 | **FAIL** | 删 2 个真实叶子成员并同步缩小后，`job_accounting`/`per_pid_gone`/`l3_descendant_accounting`/`main_membership_anchor` **全 PASS**，无任何 L-3 判据察觉 |
| C7 | R52-ENV-01 | **FAIL** | 4 个存活 pid 均早于 mainStartUtc 约 380–383 s 且不在 jobPids；pid 30824 比其声称父进程 20912 早 **384.24 s**（物理不可能）；仅删这 4 个 pid 即令结构层由 FAIL 翻 **PASS** |
| C8 | L-4 区分力 | **FAIL** | `claimDoublePassCount=0` 是空集恒真（63 条中 claim PASS 出现 0 次）；`structuralDoublePassCount=4`；json 无任何 SHA256/HEAD；`total=62` 与 `results=63` 不一致 |

### 反例 RV-1（最小、可复现，一条命令级）

**标题**：normalClose 路径不检查 heartbeatTimeline 严格递增，压平时间戳不被察觉。

**复现步骤**
```powershell
# 1. 准备（只读仓库，实验在副本）
$env:TEMP='F:\DSH\tmp\r52-reviewer2\temp'
Copy-Item -Recurse `
  'F:\DSH\test_demo\draft\gh-sync\runtime-001\rounds\RUNTIME-52\02_EXECUTION\fresh-wd01-run' `
  'F:\DSH\tmp\r52-reviewer2\rv1'
$mv='F:\DSH\tmp\r52-reviewer2\rv1\run.state.main-verdict.json'

# 2. 把第 3 拍改成与第 2 拍完全相同（时间戳 + monoMs）
$raw=[IO.File]::ReadAllText($mv)
$raw=$raw.Replace('2026-12-05T03:42:21.4817168Z','2026-12-05T03:42:21.1544646Z')
$raw=$raw.Replace('"monoMs":  661','"monoMs":  333')
[IO.File]::WriteAllText($mv,$raw,(New-Object Text.UTF8Encoding($false)))

# 3. 跑两个判定器
$wd='F:\DSH\test_demo\draft\gh-sync\runtime-001\impl\watchdog'
powershell.exe -NoProfile -File "$wd\r49-watchdog-verify.ps1"  -CaseDir 'F:\DSH\tmp\r52-reviewer2\rv1'
powershell.exe -NoProfile -File "$wd\r49-watchdog-recheck.ps1" -CaseDir 'F:\DSH\tmp\r52-reviewer2\rv1'
```

**实测结果**：verify `exit=6`（结构层 PASS / claim IE），recheck `exit=6`（结构层 PASS / claim IE），主证据行仍是
`[PASS] main_evidence :: normal-close path: mainPid=27548 heartbeats=38 timeline=NONEMPTY mainResult=COMPLETE`，
与**未篡改基线逐字相同**。

**阳性对照（证明不是我把文件改坏了）**：同样手法用在 kill 路径用例上，立刻被抓：
`[FAIL] main_evidence :: ... strictIncrease=False[idx=2:delta_ms=0] ... heartbeatTimeline is not STRICTLY increasing`，`exit=4`。

**含义**：FINAL-REPORT §1 声称「8 例攻击全部被拒（含同时间戳）」只在 kill 路径成立；正常退出路径上这一族攻击完全穿透。而正常退出恰恰是本轮唯一「结构层 PASS」的真实运行（fresh-wd01），也就是唯一被用来证明「新门禁是 fail-closed 而非恒拒」的样本——它的结构层 PASS 不含严格递增检查。

### 三项独立结论

**① 代码整改验收：FAIL**
理由是 L-2/L-3/L-4 三条核心整改在两个判定器上都存在「只在 kill 路径生效」或「只与被删过的证据自比」的结构性缺口（C5/C6/C7/C8 各自独立复现）。报告把 TASK-01/03 记为 PASS、TASK-02 记为 IE，但 TASK-01 的 PASS 口径（「8 例攻击全部被拒」）不覆盖 normalClose 路径；TASK-03 的 PASS 口径（「同输入同四态」）未覆盖「recheck 读取目录里任意一份历史 verify 文件」这一可操纵点（C7 附带发现 `RECHECK_AGREES=False` 即由此产生）。

**② 证据链验收：FAIL**
C1（HEAD/分支/推送状态三项不实）、C2（清单不可在干净检出复现）、C3（关键脚本哈希指向不存在的版本，且与同树 manifest 冲突）、C4（累积 diff 还原到错误提交）四项互相独立地否证了「每份结论都能追到具体提交与具体哈希」。这不是措辞问题：`FINAL-REPORT.md` 与同树 `CODE_MANIFEST.json` 对同一文件给出互斥哈希，二者必有一错，且错的那个是给读者的那份。

**③ 真实运行时行为验收：FAIL**
唯一「结构层 PASS」的真实运行（fresh-wd01 正常退出）经 RV-1 证明其结构层 PASS 不校验时间线严格递增；唯一 kill 路径真实运行（wd02）的结构层 FAIL 由环境进程造成、删掉 4 个 pid 即翻 PASS（C7），所以它既不能证明有缺陷也不能证明无缺陷。两次真实运行合起来**没有**提供任何一条「门禁抓住了真实缺陷」或「门禁在真实数据上正确放行」的证据。报告 §5 已如实写明「WD-01 结构 PASS / claim IE」与「WD-02 环境性 FAIL」，但由此得出的「证明新门禁是 fail-closed 而非恒拒」不成立——fail-closed 的证据应是「篡改被拒」，而篡改未被拒。

### 对「是否具备进入 A0 准备 / A1 评估」的意见

**不具备进入 A1 的条件；A0 可以继续，但不能把本轮结论当作 A0 的输入。**

- **A0（1 个临时标准账户的机制探针）**：与本轮缺陷无关，可以继续。A0 验证的是 `CreateProcessWithLogonW`/stdio/句柄/Job 四个机制能否在跨账户下工作，不依赖本轮的 L-2/L-3/L-4 判据。但必须注意：本轮 `FINAL-REPORT.md` §6 与 §8 关于「代码与文档中没有任何需要上述权限才能运行的部分」的表述，在 C3/C4 之后已不可作为 A0 的信任前提；若 A0 的判定要用 `r46-judge.ps1` 系列，需先修 C8 指出的「结果未绑定判定器 SHA256」。
- **A1（常驻账户池 + Job DACL + 受保护证据目录）**：**不应现在批准**。A1 的目的正是关闭 L-3 的防伪造缺口，而本轮的三条整改在单账户下就已可绕过（C5 压平时间戳、C6 删叶子成员、C7 删外部 pid）。在没有先把「判据本身对已观测篡改敏感」这件事做成可复现的门禁之前投入 A1，等于用一个尚未验证的判据去验收一套昂贵的账户/ACL 设施。建议顺序改为：
  1. 先用 RV-1 与 C6/C7 的最小用例做**回归基线**（要求：篡改必须被拒，未篡改必须放行，且两条路径都要测）；
  2. 修 C1–C4 的交付元数据（HEAD/分支/推送状态、清单口径、脚本哈希、累积 diff 目标提交），否则后续任何一轮都无法自证；
  3. 再由负责人评估 A1。

一句话：本轮交付的**问题定位与自我披露质量**高于其**修复有效性**——报告主动写出了 R5/R6/R7/R9/R12 未关闭，这是诚实的；但 `§1` 六项任务表把 TASK-01/03 记为 PASS、`§8` 称「代码、行为与证据三者已可相互验证」，与 C1–C8 的实测不符，属**结论层面的夸大**，不能用「边界已注明」来抵销。
