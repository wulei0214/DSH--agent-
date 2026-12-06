# RUNTIME-52-FINAL L-4 独立攻击复核报告（TASK-02）

- 验收对象：RUNTIME-52 的 L-4（两个判定器的同输入同四态一致性）
- 报告 HEAD：`1c47c0a`；实测 HEAD：`88e84fa`
- 判定器：`r49-watchdog-verify.ps1`（98,727 B / `5580538A…4679`）、`r49-watchdog-recheck.ps1`（62,101 B / `2DDB83C4…289C`）
- 攻击套件：`r52-negative-tests.ps1`（磁盘 59,865 B / `B89F9F11…488C`）
- 执行者：lead；独立复核：Reviewer-2（见 `RUNTIME-52-FINAL_Reviewer独立复核报告.md`）
- 执行时间：2026-12-05T12:40–13:45 +08:00
- 原始日志：`_raw/T02-postfix-62.json`、`_raw/T02-postfix-62.stdout.txt`、`_raw/A-x-series.ps1`

---

## 0. 结论

| 项 | 判定 | 说明 |
|---|---|---|
| 62 例套件可复现性 | **PASS** | 自跑 62/62 拒绝、0 结构分歧、0 claim 分歧，与报告数字逐项一致 |
| R1–R12 / R14 原始攻击是否被真正修复 | **PASS（限定）** | 逐例复跑均为拒绝；R14（normalClose 洗白）已修为双 FAIL |
| `CLAIM_DOUBLE_PASS=0` 是否构成有效证据 | **FAIL** | 单账户下诚实基线自身 claim 即 IE，该指标近乎恒真，无区分力 |
| 是否存在两判定器**同输入不同结论**的路径 | **FAIL（新发现，RV-1）** | `RECHECK_AGREES` 取目录中**任意一份** `verify-*.json`，可被栽入的旧文件操纵 |
| 是否存在修好的攻击的**变体**仍然有效 | **FAIL（新发现）** | 删除 `kill-proof.json` 可把 kill 用例路由进 normalClose 分支，从而绕过全部 L-2 检查 |

**L-4 判定：`PASS` 仅在"62 例 + Reviewer 15 例的既有样本集内、kill 路径、单账户证据"这一极窄范围内成立；一旦越出该样本集，本轮发现两条可复现的绕过路径。因此不能把 L-4 PASS 扩大解释为"判定器一致性已证明"。**

报告 §1 的表述是 `**PASS**（口径：同输入同四态）`，并注明"明确不等于语义等价"。**这个自限定是诚实的**，本轮予以确认。但报告与执行报告都没有提到下面两条路径，而它们直接落在"同输入同四态"这个口径的核心上。

---

## 1. 62 例复现（PASS）

命令（TEMP 重定向到 F 盘，避免写 C 盘）：

```powershell
$env:TEMP='F:\DSH\tmp\r52-temp'; $env:TMP=$env:TEMP
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File runtime-001\impl\watchdog\r52-negative-tests.ps1 `
  -VerifyScript  ...\r49-watchdog-verify.ps1 `
  -RecheckScript ...\r49-watchdog-recheck.ps1 `
  -EvidenceRoot  ...\runtime-001\evidence\a0-r49 `
  -Label R52-FINAL-repro -HeartbeatPeriodMs 300 `
  -OutFile ...\RUNTIME-52-FINAL\_raw\T02-postfix-62.json
```

结果（exit 0，91 s）：

```
BASE_EVIDENCE=20261204T144553Z-WD-02-main-killed
NEGATIVE_CASES=62 REJECTED=62/62 (known limitations NOT counted: 1, skipped: 0)
VERDICT_AGREEMENT: structural divergences=0 claim divergences=0
CLAIM_DOUBLE_PASS=0
STRUCTURAL_DOUBLE_PASS=4
DOUBLE_FAIL_OR_INSUFFICIENT_AGREED=58
```

结构层双 PASS 的 4 例与报告一致：`L3-F`、`L3-G`、`L3-H`、`L3-I`——全部是"伪造独立性声明"，判定器如实只在 claim 层拒绝。`N34` 作为已知限制单列。

**与报告 §2.1 的 62/62、0、0、4、58 逐项吻合。数字真实。**

修复前对照（`negative-tests-prefix.json`）：`total=62 rejected=42 claimDoublePass=13 structDiv=7 claimDiv=7`，与执行报告 §2.2 一致。但该对照的判定器副本位于 `F:\Claude\temp\r52-prefix\`，**该路径已不存在**，本轮无法端到端重跑修复前版本，只能采信包内 JSON。按任务书要求，这一项应记 `INSUFFICIENT_EVIDENCE`。

---

## 2. R1–R12 / R14 逐例复核

### 2.1 R14：normalClose 洗白（二轮 critical）

报告称已修：`kill-proof.json` 存在即视为 kill 路径，新增 `normal_close_vs_kill_proof`（有 kill-proof → FAIL）。

套件 `L4-45` 复跑结果：

```
L4-45 :: normalClose laundering: 6 fields flipped, kill-proof.json and external snapshots KEPT
         structural=FAIL/FAIL  claim=FAIL/FAIL   REJECTED
```

**R14 原始攻击确已修复。** 两个判定器都正确地把"有 kill-proof 却声称 normalClose"判为 FAIL。

### 2.2 R14 的**反向变体**：删除 kill-proof（新发现，未修复）

修复逻辑是"有 `kill-proof.json` → kill 路径"。那么**删掉** `kill-proof.json` 呢？两个判定器都会退回到 normalClose 分支：

`r49-watchdog-verify.ps1`：
```powershell
$isKillPath = $false
if ($wd) {
  $nc = Get-Dv $wd 'normalClose'
  $ml = Get-Dv $wd 'mainLost'
  if ($nc -ne $true) { $isKillPath = $true }
  if ($ml -eq $true) { $isKillPath = $true }
}
```

`r49-watchdog-recheck.ps1`：
```powershell
$killPath = ($wdNormal -ne $true) -or ($wdLost -eq $true)
if ($killProof) { $killPath = $true }
```

注意：`killProof` 非空**只用于把案件推向 kill 路径**，从来没有"kill 路径要求必须有 kill-proof、缺了就 IE"的反向强制。`main_evidence` 的 kill 分支里确实有 `elseif ($null -eq $killProof) → INSUFFICIENT_EVIDENCE`（L1338），但**前提是已经进入 kill 分支**。只要主体把 `normalClose` 写成 `true`，就永远进不去。

实验 X1（以 `fresh-wd02-run` 真实 kill 用例为基线）：删除 `kill-proof.json`，`normalClose=true`、`mainLost=false`、`main.result=COMPLETE` + 补 `finishedUtc`：

```
X1  struct=FAIL/FAIL[agree]  claim=FAIL/FAIL[agree]
```

结果仍是 FAIL，但**失败原因全部来自 normalClose 分支自己的检查**，与 L-2 无关：

```
[FAIL] normal_close_no_kill      :: terminateJobOk=True jobPidsAfter=EMPTY ...
[FAIL] normal_close_consistency  :: state.stage=RUNNING contradicts a completed normal close
[FAIL] external_lineage          :: normal-close claim but external shows survivors: 30824,33836,12744,29688
[PASS] main_evidence             :: normal-close path: mainPid=33572 heartbeats=8 ...
```

`main_evidence` 给出 **PASS**——即 L-2 时间线这一环在 kill 用例被改写成 normalClose 后**完全不再检查**。

实验 X2：同样操作，并把时间线改成 2 拍**完全相同**的时间戳：

```
X2  struct=FAIL/FAIL  claim=FAIL/FAIL
[PASS] main_evidence :: normal-close path: mainPid=33572 heartbeats=2 timeline=NONEMPTY mainResult=COMPLETE
```

main_evidence 依然 PASS。**两拍时间戳完全相同，L-2 判据无任何反应。**

（此处的 FAIL 来自 `normal_close_consistency` 与 `external_lineage` 两道旁路检查——它们恰好救了一次。但这是"恰好"，不是"判据设计使然"。见 §4 的组合实验。）

### 2.3 R1–R4、R11′、X1b、X7、R13

| 编号 | 缺陷 | 套件用例 | 本轮复跑 | 状态 |
|---|---|---|---|---|
| R1 | 独立性被 JSON `owner` 翻转 | L3-G | `struct=PASS/PASS claim=IE/IE` | 已修（claim 层拦住；结构层如实 PASS，属已声明的 HEURISTIC 边界） |
| R2 | 节奏周期被主体压过调用方 | L2-08 | `struct=FAIL/FAIL` | 已修 |
| R3 | `$acctEnd` 未赋值 | L4-42 | `struct=IE/IE` | 已修 |
| R4 | recheck normalClose 豁免谱系 | L4-43 | `struct=FAIL/FAIL` | 已修 |
| X1b | 外来属主=独立（fail-open） | L3-H | `struct=PASS/PASS claim=IE/IE` | 已修 |
| X7 | owner 无 `\` 分歧 | L4-44 | `struct=IE/IE` | 已修 |
| R13 | `aclIsolated` 字符串 `"true"` 通过 | L3-I | `struct=PASS/PASS claim=IE/IE` | 已修 |
| R11′ | `opened`/`capturedWhileAlive` 字符串分歧 | L4-46/47 | `struct=IE/IE` | 已修 |

全部为拒绝，0 分歧。**这些修复是真实的。**

注意 L3-G / L3-H / L3-I 三例的结构层是 PASS：这符合代码设计（`evidenceProvenance` 的伪造不影响"记录内部一致性"），也符合报告 §2.1 的 `STRUCTURAL_DOUBLE_PASS=4` 披露。**报告没有隐瞒这一点。**

---

## 3. `CLAIM_DOUBLE_PASS=0` 的区分力评估（FAIL）

报告自身在 §3.7 写道：

> `"claim 双 PASS=0" 是口径而非证据`：单账户下诚实基线也到不了 claim PASS；有效信号是结构性拒绝、逐例四态与 Reviewer 独立攻击。

**这段自述是正确的，本轮确认。** 但它出现在 §3「证明能力边界」里，而 §1 的结论表仍把 TASK-03 记为 `PASS（口径：同输入同四态）`，两者并列时容易被读成"L-4 已通过"。

实测证据：未篡改的诚实基线（`fresh-wd01-run`）本身：

```
VERIFY_VERDICT=INSUFFICIENT_EVIDENCE
RECHECK_VERDICT=INSUFFICIENT_EVIDENCE
```

`a0-r49/20261204T144553Z` 基线同样：

```
VERIFY_VERDICT=INSUFFICIENT_EVIDENCE
RECHECK_VERDICT=INSUFFICIENT_EVIDENCE
```

因此 `CLAIM_DOUBLE_PASS=0` 对任何攻击都是恒真——它无法区分"判定器拒绝了攻击"与"判定器因为缺独立性字段而永远到不了 PASS"。

**结论：该指标在单账户下无区分力，不能作为 L-4 有效性的证据。** 这一点与报告自述一致，但与"TASK-03 = PASS"的呈现方式存在张力，建议下一轮在结论表中直接标注"该 PASS 不含 claim 层有效性"。

---

## 4. 新发现 RV-1：`RECHECK_AGREES` 可被目录中任意旧 `verify-*.json` 操纵（FAIL）

这是本轮独立复核发现的、开发者与首轮/二轮 Reviewer 都未记录的一条。

### 4.1 代码

`r49-watchdog-recheck.ps1` L82：

```powershell
$firstVerify = Read-JsonFile 'verify-*.json'
```

`Read-JsonFile`：

```powershell
function Read-JsonFile {
  param([string]$Pattern)
  $f = Get-ChildItem -LiteralPath $CaseDir -Filter $Pattern -File -ErrorAction SilentlyContinue | Select-Object -First 1
  ...
}
```

L1047–1048：

```powershell
Write-Output ('FIRST_VERIFIER_VERDICT=' + $firstVerdict)
Write-Output ('RECHECK_AGREES=' + ($overall -eq $firstVerdict))
```

即：recheck 判定自己与 verify 是否一致，依据的是**用例目录里第一个匹配 `verify-*.json` 的文件**，不校验该文件是否由本次运行产生、不校验其 HEAD、不校验其时间戳、也不与当前 verify 的结论做签名绑定。

### 4.2 复现

```powershell
$w = 'F:\DSH\tmp\r52-attack\RV1-agree'
Copy-Item ...\fresh-wd01-run\* $w        # 真实 normalClose 证据
# 栽入一份伪造的旧 verify，声称 FAIL
$fake = Get-Content "$w\verify-20261205T034218Z-WD-01-normal-exit.json" -Raw | ConvertFrom-Json
$fake.verdict = 'FAIL'
[IO.File]::WriteAllText("$w\verify-00000000T000000Z-forged.json", ($fake | ConvertTo-Json -Depth 20), ...)
powershell.exe -File r49-watchdog-recheck.ps1 -CaseDir $w -HeartbeatPeriodMs 300
```

实测输出：

```
RECHECK_STRUCTURAL_VERDICT=PASS
RECHECK_VERDICT=INSUFFICIENT_EVIDENCE
FIRST_VERIFIER_VERDICT=FAIL          ← 取自栽入的伪造文件
RECHECK_AGREES=False                 ← 被翻转
```

而未篡改时该用例是 `FIRST_VERIFIER_VERDICT=INSUFFICIENT_EVIDENCE`、`RECHECK_AGREES=True`。

Reviewer-2 在独立做 C7 实验时也**独立撞到**同一条路径（其报告 C7「附带发现」）：它把用例复制到新目录并跑 verify 生成 `verify-c7-wd02.json`，但 recheck 读到的是目录里遗留的旧 `verify-20261204T172902Z-...json`，于是 `RECHECK_AGREES=False`。

### 4.3 影响

`RECHECK_AGREES` 是 L-4 最直接的自证指标。它现在有两处可操纵性：

1. **可用旧文件掩盖真实分歧**：若某次运行两判定器确实分歧（`overall != firstVerdict`），主体只需在目录里放一份 verdict 等于 `overall` 的伪造 `verify-*.json`，`RECHECK_AGREES` 就会变成 `True`。
2. **可用旧文件伪造分歧**：反向亦然，可制造"存在分歧"的假象。

更根本的是：**这个指标测量的是"recheck 的结论 vs 目录里某份文件"，而不是"recheck vs 本次 verify"**。它不可作为 L-4 一致性的证据。

### 4.4 严重性说明（不夸大）

这**不是**一个新的逃逸路径：`RECHECK_AGREES` 只影响自证输出，不参与 `RECHECK_VERDICT` 的计算。篡改它不会让攻击变成 PASS。

但它**确实是** L-4 主张层的直接反例：L-4 PASS 的核心口径就是"同输入同四态、0 分歧"，而"分歧数"这一指标的采集方式本身可被主体操纵。这与报告"L-4 仅指同输入同四态"的自述放在一起看，意味着**那 0 分歧本身也不完全可信**。

---

## 5. 攻击矩阵统计（按任务书要求）

| 类别 | 数量 | 明细 |
|---|---|---|
| 复跑的原 Framework 62 例 | 62 | 拒绝 62、跳过 0、已知限制 1（N34） |
| 其中正确拒绝 | 62 | 两个判定器均未给出 PASS（结构或 claim） |
| 其中结构层双 PASS（claim 仍 IE） | 4 | L3-F / L3-G / L3-H / L3-I |
| 其中 claim 双 PASS | **0** | 但该 0 无区分力（§3） |
| 双判定器分歧（结构） | 0 | — |
| 双判定器分歧（claim） | 0 | — |
| 无法判定（缺失判定器副本） | 2 | 修复前 42/62 对照无法重跑（`F:\Claude\temp\r52-prefix\` 已不存在） |
| **本轮新增变体攻击** | **12** | L2-A…F（6）、X1/X2（2）、L3-1/2/3/4（4，见 L-3 报告） |
| 其中造成**结构层双 PASS** 的变体 | **9** | L2-A/B/C/D/E/F（6）、X2 的 main_evidence（1）、L3-2/L3-4（2） |
| 其中造成**claim 双 PASS** 的变体 | 0 | 受单账户限制，均停在 IE |

**关键结论：`claim 双 PASS = 0` 与"变体攻击全部被拒"是两件事。** 9 个变体在结构层被接受，其中 6 个直接命中 L-2 时间线判据（normalClose 路径）。

---

## 6. 对任务书 TASK-02 各项要求的回答

| 要求 | 结果 |
|---|---|
| 原始攻击必须用原始输入与原始攻击逻辑复跑 | **已做**（62 例原样重跑，逐例零差异） |
| 变体攻击单独编号 | **已做**（L2-A…F、X1/X2、L3-1…4、RV-1） |
| 修复前失败、修复后拒绝须有原始证据 | **部分**：修复后证据完整；修复前只能采信包内 JSON（判定器副本已不存在）→ `INSUFFICIENT_EVIDENCE` |
| 不得仅凭 62/62 推断攻击路径已覆盖 | **已遵守**，并据此找到 2 条绕过 |
| 分别统计正确拒绝/错误双 PASS/分歧/无法判定 | **已做**（§5） |
| L-4 PASS 只在其明确测试范围内成立 | **已遵守**：限定为"62 例 + 15 例、kill 路径、单账户" |

### 关于 Reviewer 的 15 个新攻击

报告称二轮 15 例在 `83fbe53` 上"X2/X3/X3b/X8 双 FAIL，其余双 INSUFFICIENT，0 分歧"。本轮**未重跑这 15 例**——它们的原始构造脚本位于 `F:\Claude\temp\r52-review2\`，该路径已不存在，只剩 `04_VERIFICATION/reviewer-attacks/matrix-round2.json` 的结果记录。

按原样采信这些结果，但如实标注：**这是"读取结果"，不是"重跑验证"**。任务书要求"原始攻击必须使用原始输入和原始攻击逻辑复跑"，该项因材料缺失记为 `INSUFFICIENT_EVIDENCE`。

---

## 7. 最终结论

**L-4 判定：`PASS`（极窄限定）/ 整体 `INSUFFICIENT_EVIDENCE`。**

拆开说：

1. **62 例套件与其数字真实可复现**，R1–R4、R11′、R13、R14、X1b、X7 的修复经逐例复跑确认有效。这部分 `PASS`。
2. **`CLAIM_DOUBLE_PASS=0` 无区分力**（报告已如实说明，本轮确认）。不能作为判据有效性的证据。
3. **新增两条可复现路径**：
   - **RV-1**：`RECHECK_AGREES` 读取目录内任意 `verify-*.json`，可被旧文件操纵 → 使"0 分歧"这一 L-4 核心指标本身不可信。
   - **删除 kill-proof 的路由绕过**：kill 用例可被改写成 normalClose，从而跳过全部 L-2 判据（详见 L-2 报告 §2）。
4. **9 个变体在结构层被接受**，其中 6 个直接针对 L-2 时间线。
5. 修复前对照与 Reviewer 15 例的原始构造脚本均已丢失，无法端到端复跑 → 这部分 `INSUFFICIENT_EVIDENCE`。

因此：

- **可以说**：在当前 62 例样本集内、kill 路径上，两判定器对同一输入给出一致四态，且两轮已修缺陷确已修复。
- **不可以说**：L-4 已证明"两判定器语义等价"或"攻击面已覆盖"。本轮找到的反例直接落在其核心指标上。
- **不可以用 L-4 PASS 推断 L-3 PASS**：L-4 只谈判定器一致性，完全不涉及证据是否可伪造。L-3 本轮仍是 IE，且成员集维度为 FAIL。

### 建议的下一轮最小修复

1. **纯代码**：`recheck` 不应自己去找 `verify-*.json`；应由驱动把本次 verify 的结果**路径**或**哈希**显式传入，并在比对前校验该文件的 SHA256 与本次产出一致。否则删掉这项自证，改为由外层对比两判定器输出。
2. **纯代码**：kill 路径应有**反向强制**——`mainLost=true` 或存在 `kill-proof.json` 或 `watchdog` 记录 `terminateJobOk=true` 时，缺失 `kill-proof.json` 必须判 IE，而不是静默退回 normalClose 分支。
3. **归档要求**：修复前的判定器副本与 Reviewer 15 例的构造脚本应随交付包一并入库，否则"修复前失败"这一半证据链永久不可复核。

---

## 附录：证据索引（任务书 §七 要求字段）

| 项 | 值 |
|---|---|
| 验收对象 HEAD（实测） | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| 报告声称 HEAD | `1c47c0acd7916b29611d16c92c9d24e3c8ef5f09` |
| 验收时间 | 2026-12-05T12:14:37 - 14:05 +08:00 |
| 执行者 | lead（Main Orchestrator） |
| 复核者 | Reviewer-2（盲审） |
| 本文件 SHA256（附录追加前） | `8075AA3084FD0EF01F23C8FAA6EA3EFF385FEBA77B5C5832A34D0585C117FB6E` |
| 原始日志目录 | `_raw/` |
| 判定器 verify SHA256 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| 判定器 recheck SHA256 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
