# RUNTIME-52-FINAL L-2 时间线主张复核（TASK-03）

- 验收对象：RUNTIME-52 的 L-2（心跳时间线 / liveness 证明）
- 报告 HEAD：`1c47c0a`；实测 HEAD：`88e84fa`
- 被复核判定器：`runtime-001/impl/watchdog/r49-watchdog-verify.ps1`（98,727 B / `5580538A…4679`）、`r49-watchdog-recheck.ps1`（62,101 B / `2DDB83C4…289C`）
- 生产者：`runtime-001/impl/watchdog/wd-main.ps1`（11,729 B / `F6F1D379…0C34`）
- 执行者：lead；复核者：独立 Reviewer 会话
- 执行时间：2026-12-05T12:40–13:20 +08:00
- 原始日志：`_raw/A-l2-series.ps1`、`_raw/T02-postfix-62.json`

---

## 0. 结论

| 层次 | 判定 | 依据 |
|---|---|---|
| L-2 **结构层**（kill 路径） | **PASS（强限定）** | 严格递增/序号/末拍/终止序/节奏 均实现且有回归用例；本项 8 例全部拒绝 |
| L-2 **结构层**（normalClose 路径） | **FAIL** | 该分支**完全跳过**时间线检查，等时间戳/合成序列/单调钟回退/删空 monoMs 全部结构层双 PASS |
| L-2 **主张层**（"心跳真实发生"） | **INSUFFICIENT_EVIDENCE** | 无独立观察者；`l2_clock_independence` 恒 IE；生产者即被判定主体 |

**L-2 总裁定：`INSUFFICIENT_EVIDENCE`（主张层），且结构层存在一处明确未覆盖分支。**

报告自称"TASK-01 结构层 PASS / 主张层 INSUFFICIENT_EVIDENCE"。主张层的 IE 如实、正确。但"结构层 PASS"这一半**只在 kill 路径成立**，报告未声明该限定，且其用例集也从未覆盖 normalClose 路径——这是本轮一个新的、可复现的覆盖缺口。

---

## 1. kill 路径上实现完整的检查（属实）

`r49-watchdog-verify.ps1` `main_evidence` 的 kill 分支（约 L1106–L1405）实现：

| 检查 | 代码位置 | 语义 |
|---|---|---|
| `heartbeatCount` 为 ≥1 的整数 | L1279–1281 | 计数存在 |
| `heartbeatTimeline` 非空数组 | L1142 | 逐拍记录存在 |
| **严格递增**（`-le` 即失败） | L1160–1170 | 相等时间戳 → FAIL |
| 序号必须 1..N | L1173–1183 | 重编号/重复 → FAIL |
| count == timeline.Count | L1279–1281 | 声称与记录一致 |
| `lastHeartbeatUtc` == 末拍（±250 ms） | L1285–1289 | 不得只是落在区间内 |
| `killedUtc` 严格晚于末拍 | L1305 | 终止序 |
| `killedUtc` 物理合理性（非未来 / 不晚于末拍 600 s） | L1297–1303 | 排除远未来 |
| `heartbeatCountAtKill` ∈ [1, count] | L1309–1313 | 快照序 |
| 首拍不早于 Main 启动 / `running` 事件 | L1231–1259 | 与事件序交叉验证 |
| 节奏：调用方 `-HeartbeatPeriodMs` 优先，证据字段仅回退，冲突即 FAIL | L1185–1225 | R2 修复 |
| 无周期来源 → IE（不硬编码） | L1390–1395 | fail-closed |

R51 的"非递减"缺陷（接受 N 个相同时间戳）确已修为 `-le`。L2-01…L2-08 八例在本轮重跑中全部拒绝。

**声明的边界也写得诚实**（L1402–1403）：

> `:: RECORD-LEVEL ONLY: … It does NOT prove the beats were really emitted - Main writes this record itself (see l2_clock_independence).`

---

## 2. normalClose 路径：时间线检查被整体跳过（新发现）

### 2.1 代码事实

`r49-watchdog-verify.ps1` 在 `$isKillPath` 为假时进入的分支**只有四个条件**：

```powershell
} elseif (-not $isKillPath) {
  $mpN = Get-Dv $main 'mainPid'
  $hrN = Get-Dv $main 'heartbeatCount'
  $tlN = Get-CollectionState $main 'heartbeatTimeline'
  $hbOkN = (($hrN -is [int]) -or ($hrN -is [long])) -and ([int64]$hrN -ge 1)
  $resN = Get-Dv $main 'result'
  $okN = $hbOkN -and ($tlN -eq 'NONEMPTY') -and ($resN -eq 'COMPLETE')
  Add-Finding 'main_evidence' $(if ($okN) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }) `
    ('normal-close path: mainPid=' + $mpN + ' heartbeats=' + $hrN + ' timeline=' + $tlN +
     ' mainResult=' + $resN + ' (kill-proof not required: no kill occurred)')
```

也就是说，normalClose 路径只检查：
1. `heartbeatCount` 是 ≥1 的整数；
2. `heartbeatTimeline` 是非空集合；
3. `main.result == 'COMPLETE'`。

**不检查**：严格递增、序号 1..N、count == Count、末拍一致性、节奏周期、`mainTriple.startUtc` 锚点、`running` 事件锚点。

`r49-watchdog-recheck.ps1` 同构（L~320–335）：

```powershell
if (-not $killPath) {
  $resK = Val $main 'result'
  $okK = $hbOk -and $tlOk -and ($resK -eq 'COMPLETE')
  Set-Check 'I_main_evidence' $(if ($okK) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }) ...
```

两个判定器在这一分支上一致地只做三项存在性检查。

### 2.2 实验（六个变体，全部结构层双 PASS）

基线：`02_EXECUTION/fresh-wd01-run`（真实 WD-01 正常退出运行，`normalClose=true`，无 `kill-proof.json`，未篡改时结构 PASS）。每次只改一处，跑两个判定器：

| 编号 | 篡改内容 | verify 结构 | recheck 结构 | verify claim | recheck claim |
|---|---|---|---|---|---|
| L2-A | 第 3 拍时间戳改成与第 2 拍**完全相同** | PASS | PASS | IE | IE |
| L2-B | 38 拍全部替换为完美的 300 ms **合成序列**（t 与 monoMs 自洽） | PASS | PASS | IE | IE |
| L2-C | 墙钟压成精确 300 ms 等距，**保留原始 monoMs** | PASS | PASS | IE | IE |
| L2-D | 某一拍 `monoMs` **回退**（单调钟违约） | PASS | PASS | IE | IE |
| L2-E | 全部拍**删除 monoMs** | PASS | PASS | IE | IE |
| L2-F | 只留 3 拍，同步 count 与 lastHeartbeatUtc | PASS | PASS | IE | IE |

L2-A 的 main_evidence 原文：

```
[PASS] (structural) main_evidence :: normal-close path: mainPid=27548 heartbeats=38
       timeline=NONEMPTY mainResult=COMPLETE (kill-proof not required: no kill occurred)
```

**即：在 normalClose 路径上，L-2 的全部时间线判据不生效。** 让两拍时间戳完全相同——R51 被点名的核心缺陷——结构层依然双 PASS。

### 2.3 为什么用例集没抓到

`r52-negative-tests.ps1` 的所有用例都以**同一份 kill 路径证据**为起点（L46–L53）：

```powershell
foreach ($d in (Get-ChildItem $EvidenceRoot -Directory |
                Where-Object { $_.Name -like '*-WD-02-main-killed' } | Sort-Object Name -Descending)) {
  $need = @('run.state.json','run.state.main-verdict.json','run.state.watchdog-verdict.json','kill-proof.json')
```

`Need` 里硬性要求 `kill-proof.json`，因此**基线永远是 kill 路径**。L2-01…L2-08 全部落在 kill 分支，normalClose 路径的 L-2 判据没有任何用例覆盖。

这与报告 §2.1"修复前 42/62、修复后 62/62"、"L-2 8/8 拒绝"并不矛盾——那些数字都是真的，但它们只覆盖了 kill 路径。

### 2.4 严重性评估

必须公平指出两点，避免夸大：

1. `normalClose` 路径的 claim 层仍是 IE，因为 `l2_clock_independence` 在该路径也产生 finding（二轮 R14 的修复点，确实生效）。所以**没有 claim 层双 PASS**。
2. 在单账户证据下 claim 层本来就恒 IE（诚实基线自身也是 IE），因此 normalClose 的结构层漏洞目前没有直接把某个攻击者推到"claim PASS"。

但仍有实质影响：**"结构一致性"这一层在 normalClose 路径上形同虚设**。未来若 A1 提供了独立观察者，该路径会从 IE 直接变成 PASS，而此时它接受的却是一份可以是任意伪造的时间线。这是一个应当在本轮记录、下一轮修复的**结构性缺口**，不是"可接受的边界"。

---

## 3. 墙钟与单调时钟：`monoMs` 的归属

`monoMs` 在代码中的**全部**使用点都属于 independence scope：

| 判定器 | 位置 | 所在 finding | scope |
|---|---|---|---|
| verify | L1485–1494 | `l2_clock_independence` | independence |
| recheck | L877–885 | `N_clock_independence` | independence |

verify L1451–1466 还检查 observer 采样序列的 `monoMs`，同样在 `l2_clock_independence` 内。

结论：

- `monoMs` **不参与** structural 聚合（verify L1603 明确把 `scope -ne 'independence'` 的 finding 才纳入 `structuralVerdict`）。
- 因此"墙钟与单调时钟一致"**不属于** structural PASS 的证明范围。
- 报告的表述"新字段 `heartbeatPeriodMs` / `monoMs` 在两次真实运行中均被写入并被判定器读取"（§5）**属实**（`fresh-wd01-run` 为 `n,t,monoMs`，`heartbeatPeriodMs=300`；`fresh-wd02-run` 同），但报告没有说明它们只在 independence scope 生效，容易被误读为结构层已交叉验证了两种时钟。

这是一个**表述精度**问题：技术上无错，但没有写清"读取"与"据此判定"的差别。

---

## 4. 时间线种子证据的实测

`fresh-wd01-run/run.state.main-verdict.json`：

```
heartbeatCount = 38
beat keys      = n,t,monoMs
sample: {"n":1,"t":"2026-12-05T03:42:03.xxxZ","monoMs":13}
heartbeatPeriodMs = 300
```

`fresh-wd02-run/.../run.state.main-verdict.json`：

```
heartbeatCount = 8
beat keys      = n,t,monoMs
period         = 300
sample: {"n":1,"t":"2026-12-04T17:29:05.3104427Z","monoMs":13},
        {"n":2,"t":"2026-12-04T17:29:05.6319047Z","monoMs":334},
        {"n":3,"t":"2026-12-04T17:29:05.9393177Z","monoMs":641}
```

墙钟间隔 ≈ 321/307 ms，单调钟间隔 321/307 ms，两者一致——**这一份证据本身是可信的**。

但包内与仓库中的历史基线证据（`runtime-001/evidence/a0-r49/20261204T144553Z-WD-02-main-killed`，即 62 例套件所用的 `baseEvidence`）**没有 `monoMs`，也没有 `heartbeatPeriodMs`**（beat keys 仅 `n,t`）。这解释了为什么套件必须靠 `-HeartbeatPeriodMs 300` 参数传入周期，也说明"新字段已被判定器读取"只在**两份**新鲜真实运行上成立，未在套件基线中体现。

---

## 5. 逐项回答任务书 TASK-03 的检查点

| 检查点 | 结果 | 证据 |
|---|---|---|
| 时间戳是否严格递增 | kill 路径：**是**（`-le` 判 FAIL）；normalClose 路径：**未检查** | §1、§2 |
| 相同时间戳是否被拒绝 | kill 路径：**是**（L2-A 在 kill 基线会被拒，见套件 L2-01）；normalClose 路径：**否** | §2.2 |
| 时间戳递减是否被拒绝 | kill 路径：**是**（L2-02 拒绝）；normalClose：**否** | §2.2 |
| 时间间隔是否合理 | kill 路径：**是**（L2-03，10 ms vs 300 ms 拒绝）；normalClose：**否** | §2.2 |
| 能否与终止时间/事件序交叉验证 | kill 路径：**能**（killedUtc、mainTriple.startUtc、running 事件三重锚）；normalClose：**不能**（无锚） | §1、§2 |
| 同步修改 count/timeline/last 能否制造双 PASS | kill 路径：**不能**（L2-06、L2-F 均被拒/仅结构层在 normalClose）；normalClose：**能到结构层双 PASS**（L2-F） | §2.2 |
| 墙钟与单调钟是否被正确区分 | **代码上区分**，但归入 independence scope，不参与 structural 聚合 | §3 |

---

## 6. 最终结论

**L-2 维持 `INSUFFICIENT_EVIDENCE`。**

报告给出的这条结论**是正确的**，本轮复核不推翻它。需要补充的是精确范围：

1. L-2 的结构层强度**仅覆盖 kill 路径**。在 `normalClose` 路径上，两个判定器只做三项存在性检查，严格递增、序号、节奏、锚点全部不生效；实测六种篡改（含 R51 被点名的"相同时间戳"）在该路径上全部结构层双 PASS。报告未声明这一限定，用例集也未覆盖该分支。
2. 报告的"结构层 PASS / 主张层 IE"两分法本身是诚实的、边界写得清楚（"RECORD-LEVEL ONLY…does NOT prove the beats were really emitted"）。
3. `monoMs` 与 `heartbeatPeriodMs` 确已写入并被读取，但只服务于 independence scope，不能作为结构层已交叉验证两种时钟的证据。
4. **结构层 PASS ≠ 时间真实性 PASS**：本轮严格维持这一区分。无独立时间源，L-2 主张层不得关闭。

### 建议的下一轮最小修复

1. 给 `normalClose` 分支补上与 kill 分支同等的时间线检查（至少：严格递增、序号 1..N、count == Count、末拍一致性、节奏）。这不需要任何新权限，纯代码修复。
2. 给用例集增加**以 normalClose 证据为基线**的 L-2 用例族（至少 4 例：等时间戳、合成序列、单调钟回退、删空 monoMs），否则该分支永久无回归保护。
3. 在报告与文档中显式写出"L-2 结构层仅覆盖 kill 路径"这一限定，直到第 1 项修复完成。

---

## 附录：证据索引（任务书 §七 要求字段）

| 项 | 值 |
|---|---|
| 验收对象 HEAD（实测） | `88e84fa3dce2406a4d03e3e9cd43d2c94240faee` |
| 报告声称 HEAD | `1c47c0acd7916b29611d16c92c9d24e3c8ef5f09` |
| 验收时间 | 2026-12-05T12:14:37 - 14:05 +08:00 |
| 执行者 | lead（Main Orchestrator） |
| 复核者 | Reviewer-2（盲审） |
| 本文件 SHA256（附录追加前） | `A4C431E44D10E90CB549417CFA7C6728D2DD7B4BCA00C1D898A5D8B8BB29891D` |
| 原始日志目录 | `_raw/` |
| 判定器 verify SHA256 | `5580538AE54D3D82C980927EF58BA75574F4828AA8BD0F5CBF5A0A8122D04679` |
| 判定器 recheck SHA256 | `2DDB83C45748E55AA4735ADB785F70A97CBC8A7FE52159A838D5C07F71A9289C` |
