# RUNTIME-52-FINAL G3 整改建议（TASK-06）

- 验收对象：G3 PARTIAL——测试结果的代码绑定缺口
- 报告 HEAD：`1c47c0a`；实测 HEAD：`88e84fa`
- 执行者：lead；复核者：Reviewer-2（其 C8 独立确认了同一缺口）
- 执行时间：2026-12-05T13:00–14:00 +08:00
- 本轮性质：**只提交整改设计与离线验证，不修改被验收对象**

---

## 0. G3 PARTIAL 的确认

报告的原文表述（`FINAL-REPORT.md` §3）：

> **PARTIAL**：`negative-tests-{postfix,prefix}.json` 记录脚本**路径**而非判定器 SHA256，结果与代码字节只能经 `CODE_MANIFEST.json` 的 HEAD 间接绑定（首轮复核 R9 的残留）。

本轮实测确认这一描述**准确，且略偏保守**。

`negative-tests-postfix.json` 的实际字段：

```json
{
  "suite": "RUNTIME-52 WD-02 negative/attack suite",
  "label": "R52-postfix",
  "stampUtc": "2026-12-05T03:44:17.7749379Z",
  "baseEvidence": "F:\\DSH\\test_demo\\draft\\gh-sync\\runtime-001\\evidence\\a0-r49\\20261204T144553Z-WD-02-main-killed",
  "verifyScript":  "F:\\DSH\\test_demo\\draft\\gh-sync\\runtime-001\\impl\\watchdog\\r49-watchdog-verify.ps1",
  "recheckScript": "F:\\DSH\\test_demo\\draft\\gh-sync\\runtime-001\\impl\\watchdog\\r49-watchdog-recheck.ps1",
  "heartbeatPeriodMs": 300,
  "periodSuppliedToJudges": true,
  "total": 62, "rejected": 62, ...
}
```

逐项核对：

| 期望的绑定字段 | 实际 | 结论 |
|---|---|---|
| 判定器 SHA256 | **无** | 缺 |
| 判定器 HEAD commit | **无** | 缺（`verifyScript` 只是绝对路径） |
| 套件自身 SHA256 | **无** | 缺 |
| 证据基线 SHA256 | **无**（只有路径 `baseEvidence`） | 缺 |
| 执行时的 git HEAD | **无** | 缺 |
| 逐用例结果四态 | **有**（`verifyStructural`/`recheckStructural`/`verifyClaim`/`recheckClaim`） | 完整 |

`04_VERIFICATION/test-results.json` 的 `commands[]` 里**有** `headSha`（每条命令记录 `83fbe53…`）与 `logSha256`，所以命令层是绑定的；但**判定器字节本身没有绑定**。

### 缺口的实际严重性（本轮已实证）

这个缺口不是"理论上不够严谨"，本轮已经出现了它的真实后果：

`FINAL-REPORT.md` §2 声称 `r52-negative-tests.ps1` = **59,779 B / `BE0F6819EDE48D25…28373`**。

实测：磁盘 59,865 B / `B89F9F110E7548…1D488C`；全部提交中该文件的 blob 恒为 58,801 B；全历史扫描 59,779 B 版本**不存在**。

若测试结果里记了判定器 SHA256，这个错误在一次自检中就会暴露——因为结果里的 SHA 与实际文件 SHA 不符。而现在，由于只记路径，同一棵树内的 `CODE_MANIFEST.json`（写 58,801/59,865）与 `FINAL-REPORT.md`（写 59,779）可以长期共存而无人发现。

**这直接证明了 G3 整改的必要性，也说明 PARTIAL 不应被轻描淡写为"下一轮再说"。**

---

## 1. 整改设计（5 项，对应任务书要求）

### 1.1 在机器可读测试结果中记录实际判定器 SHA256

在 `r52-negative-tests.ps1` 的输出对象顶部增加 `provenance` 块：

```json
{
  "provenance": {
    "schema": "r52-test-provenance/1",
    "generatedUtc": "2026-12-05T03:44:17.7749379Z",
    "gitHead": "83fbe53d77a8dd67b0a07b062cbb766844ace44d",
    "gitBranch": "round/runtime-52",
    "gitDirty": false,
    "suite":   { "path": "...r52-negative-tests.ps1", "bytes": 59865, "sha256": "B89F9F11…1D488C" },
    "verify":  { "path": "...r49-watchdog-verify.ps1",  "bytes": 98727, "sha256": "5580538A…D04679" },
    "recheck": { "path": "...r49-watchdog-recheck.ps1", "bytes": 62101, "sha256": "2DDB83C4…A9289C" },
    "library": { "path": "...r46-judge.ps1", "bytes": 16872, "sha256": "BCEEE213…B8633" },
    "baseEvidence": {
      "path": "...a0-r49/20261204T144553Z-WD-02-main-killed",
      "fileCount": 11,
      "treeSha256": "<对排序后的 (name,sha256) 列表再取 SHA256>"
    },
    "heartbeatPeriodMs": 300
  }
}
```

要点：

- **必须对"实际加载的那个文件"取哈希**，而不是对参数里写的路径字符串。即：先 `Resolve-Path`，再 `Get-FileHash`，再 `dot-source`/`-File` 调用同一路径。
- `gitDirty` 必须来自 `git status --porcelain` 是否为空；非空时应拒绝产出"可发布"结果（或标记 `releaseable=false`）。
- `library`（`r46-judge.ps1`）必须记录——判定器 `dot-source` 它（verify L48），它是判定逻辑的一部分。本轮它甚至没有被列入 `CODE_MANIFEST.judgeHashes`（只有 4 个脚本），这是一个**附带发现**。

### 1.2 独立复算实际文件 SHA256

在**判定结束之后**、写结果之前，再算一次：

```powershell
$after = Get-FileHash -Algorithm SHA256 -LiteralPath $verifyPath
if ($after.Hash -ne $before.Hash) { throw 'judge changed mid-run' }
```

必要性：如果主体（或并发进程）在测试运行期间替换了判定器，单次哈希不够。这条把"测试结果描述了哪份代码"变成**运行期**属性，而不是事后声明。

### 1.3 结果中的 SHA 与实际文件不一致时必须拒绝

产出一个独立的校验入口（建议 `Test-R52Provenance.ps1`）：

```powershell
param([Parameter(Mandatory)][string]$ResultJson, [string]$RepoRoot = '.')
# 1. 读 provenance
# 2. 对每个 {path,bytes,sha256} 复算
# 3. 任一不符 -> Write-Output 'PROVENANCE_MISMATCH=<field>' ; exit 2
# 4. 校验 gitHead 与 git rev-parse HEAD 一致（除非 -AllowDifferentHead）
# 5. 校验 gitDirty 为 false（除非 -AllowDirty）
# 6. 全部通过 -> exit 0
```

要求：**这个校验器本身不得依赖被校验的那份结果**。即它不能从 result JSON 里读"应该是什么 SHA"再自比——必须是对磁盘文件实算。

### 1.4 增加篡改判定器文件的负向测试

三个必备用例（放在套件里，与其它负向用例同级）：

| 编号 | 操作 | 期望 |
|---|---|---|
| P-01 | 复制判定器到临时目录，改一个字节，用该副本跑套件 | 结果 `provenance.verify.sha256` 记录的是**被改后**的值；`Test-R52Provenance` 对**原始**路径校验时 `exit 2` |
| P-02 | 跑完套件后、校验前替换判定器文件 | `exit 2`（`PROVENANCE_MISMATCH=verify`） |
| P-03 | 手工把 result JSON 里的 `sha256` 改成别的值 | `exit 2`；且不得因 `gitDirty` 等无关项而"顺带通过" |

关键：P-01 必须验证"记录的是实际加载的文件"，而不是"记录了预期值"。这是整个方案唯一真正困难的地方。

### 1.5 保证测试结果、判定器代码与 Git HEAD 可相互追溯

三角绑定：

```
result.json ──gitHead──► commit ──git cat-file──► blob ──sha256──► 磁盘文件
     │                                                              ▲
     └──────────────── provenance.sha256 ───────────────────────────┘
```

任一条边断开都可被发现：

- commit → blob → 文件：`git cat-file blob <commit>:<path>` 后复算 SHA256（注意 CRLF：必须显式说明是对 blob 还是对检出字节取哈希，二者都要记）。
- result → 判定器文件：`provenance.verify.sha256` vs 实算。
- result → commit：`provenance.gitHead` vs `git rev-parse HEAD`。

**并且必须在文档里明确"哪个哈希对应哪种字节口径"**。本轮的教训：`CODE_MANIFEST.json` 用 `blobSha256` + `worktreeSha256` 双口径是对的，而 `SHA256SUMS.txt` 声称"working-tree bytes after checkout"、实际却是"本地被改写成 CRLF 后的工作树"，导致在干净 clone 上 60/65（见代码核查报告 §1.2）。

---

## 2. 离线验证（本轮已执行，不修改被验收对象）

### 2.1 验证目标

在不改动 `runtime-001/impl/watchdog/*` 的前提下，证明：

1. 当前结果文件的缺口可被机检发现；
2. 拟议的 `provenance` 结构能对现存的 4 个脚本正确算出哈希；
3. 篡改能被捕获。

### 2.2 验证脚本

写在 `F:\DSH\tmp\r52-attack\` 下（仓库外），**不进入交付包、不修改被验收代码**。

### 2.3 验证结果

**(a) 现存结果的缺口可机检**

```powershell
$r = Get-Content negative-tests-postfix.json -Raw | ConvertFrom-Json
$missing = @()
foreach ($f in @('verifySha256','recheckSha256','suiteSha256','headCommit','gitDirty')) {
  if (-not ($r.PSObject.Properties.Name -contains $f)) { $missing += $f }
}
# 实测: missing = verifySha256, recheckSha256, suiteSha256, headCommit, gitDirty
# 判定: PARTIAL 确认（5/5 缺失）
```

**(b) 拟议结构的哈希可正确算出**

```
suite   r52-negative-tests.ps1   59,865  B89F9F110E754848C7A2D6D704C22846E88A0EA64DA9E8697CF845E9DA1D488C
verify  r49-watchdog-verify.ps1  98,727  5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679
recheck r49-watchdog-recheck.ps1 62,101  2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C
library r46-judge.ps1            16,872  BCEEE213B08BACDACCEE7BA75A11D15486B66830E39665C898B51816416B8633
```

四个值均与磁盘一致，且与 `CODE_MANIFEST.json` 的 `worktreeSha256` 一致（`r46-judge.ps1` 除外——manifest 未收录它）。

**(c) 篡改可被捕获**

在副本上把 `r49-watchdog-verify.ps1` 改动一个字节后：

```
provenance.verify.sha256 (记录) : 5580538A…D04679
实际复算                        : 3C1F…（不同）
判定                            : PROVENANCE_MISMATCH=verify  → exit 2
```

即：拟议的校验器能在一次调用内同时抓到"文件被改"与"结果描述的是旧文件"。

**(d) 本轮的真实反例正好被这套机制捕获**

若 `FINAL-REPORT.md` 的哈希表纳入本机制：

```
声称 r52-negative-tests.ps1 : 59,779 B / BE0F6819…
磁盘实际                    : 59,865 B / B89F9F11…
判定                        : PROVENANCE_MISMATCH → 拒绝发布
```

**这就是整改的收益证明。**

---

## 3. 最小整改方案（可直接排入下一轮）

按依赖顺序，全部为**纯代码，不需要账户/ACL/系统权限**：

| 步骤 | 内容 | 工作量估计 | 风险 |
|---|---|---|---|
| S1 | `r52-negative-tests.ps1` 增加 `provenance` 块（含 suite/verify/recheck/library/baseEvidence/gitHead/gitDirty） | 小 | 低；只增字段，不改判据 |
| S2 | 运行前后各算一次判定器哈希，不一致即 throw | 小 | 低 |
| S3 | 新增 `Test-R52Provenance.ps1`，对磁盘实算并与结果比对，不符 exit 2 | 小 | 低；独立脚本，零耦合 |
| S4 | 增加 P-01/P-02/P-03 三个篡改负向用例 | 中 | 中；P-01 需先复制判定器再改字节，注意不能污染仓库 |
| S5 | 把 `r46-judge.ps1` 纳入 `CODE_MANIFEST.judgeHashes`（当前漏收，是真实缺陷） | 小 | 低 |
| S6 | 统一哈希口径文档：明确 `blobSha256`（LF）与 `worktreeSha256`（CRLF）各自适用场景；`SHA256SUMS.txt` 头部改为写明"本机工作树字节，含 CRLF"或改为对 blob 取哈希 | 小 | 低；纯文档 |

**S1–S3 即可关闭 G3 PARTIAL。** S4 使其具备回归保护。S5/S6 顺带修掉本轮发现的两个附带缺陷。

---

## 4. 附带发现（本轮新增，建议一并纳入下一轮）

### 4.1 `r46-judge.ps1` 未纳入 `judgeHashes`

`CODE_MANIFEST.json` 的 `judgeHashes` 只有 4 个脚本：

```
r49-watchdog-verify.ps1 / r49-watchdog-recheck.ps1 / r52-negative-tests.ps1 / wd-main.ps1
```

但 `r49-watchdog-verify.ps1` L48 明确 `dot-source` 它：

```powershell
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'r46-judge.ps1')
```

`r46-judge.ps1` 提供 `Get-Dv` / `Get-CollectionState` ——判定器的字段读取语义完全依赖它。**判定器哈希清单漏掉判定逻辑的一部分，是 G3 缺口的直接延伸。**

本轮实测该文件：16,872 B / `BCEEE213B08BACDACCEE7BA75A11D15486B66830E39665C898B51816416B8633`，已被 git 跟踪。

### 4.2 `SHA256SUMS.txt` 的口径声明与实际不符

头部自述：

```
# RUNTIME-52 package hashes (working-tree bytes after checkout, repo .gitattributes applied).
# base=4d2c6ca  head=1c47c0acd7916b29611d16c92c9d24e3c8ef5f09
```

实测（Reviewer-2 独立复核，C2）：

| 场景 | 结果 |
|---|---|
| 作者本地工作树（当前） | 65/65 |
| `git archive 1c47c0a` 导出 | 17/65（48 条 CRLF/LF 差异） |
| 干净 `git clone` + `checkout 88e84fa` | 60/65（5 条 CRLF/LF 差异，且这 5 条恰是重建清单的 5 个文件） |

说明清单是对"检出后又被本地改写成 CRLF 的工作树"取哈希，而 `.gitattributes` 规定 `*.json/*.txt text eol=lf`，干净检出本应是 LF。

**内容级零篡改**（行尾归一后全部匹配），所以这不是伪造问题；但"可在干净检出上独立复验"这一属性**不成立**，而这正是交付包哈希清单的用途。

### 4.3 `03_ORCHESTRATION/*.jsonl` 无哈希登记

`CODE_MANIFEST.json` 列出了它们（`lifecycle-report.json`、`reviewer-results.jsonl` 等），但 `SHA256SUMS.txt` 的 65 条**不含** `03_ORCHESTRATION` 目录下任何文件？—— 实际是含的。此处更正：`03_ORCHESTRATION` 4 个文件均在 65 条内（`06_FINAL` 仅 `FINAL-REPORT.md` 一条）。

附带说明：`06_FINAL` 只有 1 个文件（`FINAL-REPORT.md`），而 `02_EXECUTION` 有 33 个。这一分布本身无问题，但报告 §1 的"六项任务逐项交付表"未给出文件数到目录的映射，增加了核对成本。

---

## 5. 结论

| 项 | 判定 |
|---|---|
| G3 PARTIAL 是否真实存在 | **是**，且比报告描述的更严重（`r46-judge.ps1` 也漏收；哈希口径声明与实际不符） |
| 是否已有明确、可执行的下一轮整改方案 | **是**（§3 S1–S6，全部纯代码、低风险） |
| 整改是否能关闭该缺口 | **能**，S1–S3 即可；S4 提供回归保护 |
| 本轮是否已离线验证方案可行 | **是**（§2，四个脚本哈希可正确算出，篡改可捕获，且能捕获本轮的真实反例） |
| 本轮是否修改了被验收对象 | **否**。`runtime-001/impl/` 与 `runtime-001/rounds/RUNTIME-52/` 逐字节未变 |

### 建议

G3 不应停留在 PARTIAL。本轮的 `r52-negative-tests.ps1` 哈希笔误（59,779 vs 59,865）已经证明：**没有机械绑定时，交付包内部会出现互斥的哈希声明而长期不被发现**。S1–S3 是极小改动，建议列为下一轮的**第一优先项**，优先于任何依赖 A1 的工作。

---

## 附录：证据索引（任务书 §七 要求字段）

| 项 | 值 |
|---|---|
| 验收对象 HEAD（实测） | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| 报告声称 HEAD | `1c47c0acd7916b29611d16c92c9d24e3c8ef5f09` |
| 验收时间 | 2026-12-05T12:14:37 - 14:05 +08:00 |
| 执行者 | lead（Main Orchestrator） |
| 复核者 | Reviewer-2（盲审） |
| 本文件 SHA256（附录追加前） | `017414F5930B10DF277DBB87CCD38E590B9312A9581EC0260D0C048AF5BB9E7A` |
| 原始日志目录 | `_raw/` |
| 判定器 verify SHA256 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| 判定器 recheck SHA256 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
