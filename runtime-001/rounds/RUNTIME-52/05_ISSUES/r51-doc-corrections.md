# RUNTIME-52 / TASK-04：R51 交付材料 E1–E8 勘误记录

- **执行**：RUNTIME-52 Worker-D
- **日期**：2026-12-05（Asia/Shanghai）
- **工作目录**：`F:\DSH\test_demo\draft\gh-sync`
- **依据**：
  1. 仓库外对抗复核报告 `F:\DSH\review\r51-final\RUNTIME-51_FINAL_v2_独立对抗复核报告.md`（25154 B，SHA256 `3D7E5EB672696B94C30B36968C1D643B45648D655425664E305BBB2450351282`，R52 用 `Get-FileHash` 复算一致）；
  2. 提交 `4d2c6cadf962698e2a523b747ac869f4e2473492`（R51 交付代码，父提交 `2c020899c31d5a81e841ea8c44cce7f955527170`）；
  3. `runtime-001/evidence/a0-r50/20261204T132913Z/FREEZE.json`（v2）；
  4. `r49-watchdog-verify.ps1` / `r49-watchdog-recheck.ps1` 源码（只读）。
- **边界**：未执行 `git push`；未修改 `runtime-001/impl/watchdog/` 下任何脚本；未修改既有 rounds 内容（`runtime-001/rounds/` 原不存在，本轮仅新建本文件所在目录）。开工时 `git status --porcelain` 为空、`HEAD=4d2c6ca`。

---

## 1. 被改文件：改前 / 改后 SHA256 与字节数

| 文件 | 改前字节 | 改前 SHA256 | 改后字节 | 改后 SHA256 |
|---|---:|---|---:|---|
| `runtime-001/07_identity/RUNTIME-51_执行报告.md` | 18978 | `754B97325FA9ECC7CAD7D0742A35A381E839C35599D451A514A784361EA71C44` | 28921 | `D24A2734D9295C635F78422B5108B70B99005BBF87381EE400999F50CAED9B49` |
| `runtime-001/07_identity/RUNTIME-51_最终复核状态说明.md` | 3921 | `F68815742678AAEB5711849334EC7188D9D134D6CFCD8784C230C9D44B763361` | 6490 | `F6F21C536E2FDD91A9C12693EF0C9FC7284B188E2C5FCF939FCC3B2ECCA05646` |
| `runtime-001/evidence/a0-r50/20261204T132913Z/FREEZE.json` | 3542 | `7643C838727984D105E83F13BE682C5E4F2C5EEDF28CE72CD401CFCE7AEFD854` | 4293 | `2EDEFF4969A4A36ACA1E994A85A9806216DBD3632C527CCF52104E4A78565852` |
| `runtime-001/evidence/a0-r50/20261204T132913Z/MANIFEST.json` | 2997 | `E3F6416930E641A3A8CA67CDE73FE983294339E131665775AD81D009F6580F94` | 3572 | `3B3744109D9E969F50A3A503F9C20BC3911A576E6B1EC475EC8BD3093D0270AC` |

- 4 个文件均在**开头**（Markdown 为引用块，JSON 为 `r52Erratum` 对象）加了 R52 勘误块，未整篇重写。
- 历史原文均保留：Markdown 用「原文 → 修正」注记；JSON 用 `worktreeNoteOriginal` / 原有字段保留追溯。
- 改前/改后哈希均由 `Get-FileHash -Algorithm SHA256` 计算；JSON 改后已过 `ConvertFrom-Json` 校验。

---

## 2. E1–E8 落点（文件 + 章节标题）

| 编号 | 文件 | 章节标题（落点） | 具体改动 |
|---|---|---|---|
| E1 | `RUNTIME-51_执行报告.md` | §0「R52 勘误块」+ 代码哈希表「R51 交付代码 SHA256（提交 `4d2c6ca`，父 `2c02089`）」 | 全表换为 `4d2c6ca` 真实字节数/SHA256；标注「以 git 对象 `4d2c6ca` 为准…不得用工作树哈希冒充 R51 冻结值」；原文基线值以「原文」保留；补 `core.autocrlf` 行尾说明 |
| E1 | `RUNTIME-51_执行报告.md` | §8.3「测试证据」 | 负向 prefix/postfix 哈希改为 `B4699D23…9FB9`（17205 B）/`1BEEFDF2…5593`（17524 B），注明「R52 勘误 E1（逐项重算）」；WD-02 verdict 补全哈希与 14899 B |
| E2 | `RUNTIME-51_执行报告.md` | §6.2「最终复核（R52 勘误 E2）」 | 删除不存在的 `RUNTIME-51_最终独立复核报告.md` 引用；改为「R51 冻结时独立复核尚未完成」+ 仓库外报告路径/字节/SHA256 |
| E2 | `RUNTIME-51_执行报告.md` | §8.1「修改文件」 | 删除「新增 3 份文档」，按提交 `4d2c6ca` 的 `git show --name-status` 列出实际 5 份新增 + 1 份修改 |
| E2 | `RUNTIME-51_执行报告.md` | §1.2「归档位置与清单」 | `MANIFEST.json` 关键字段按实测值更正，并注明该清单为 R50 时代 18 例口径、已作废（与 E7 呼应） |
| E3 | `RUNTIME-51_执行报告.md` | §2.2「L-3 Job accounting 外部锚」判据表 + E3 注 | 「内部成员集与外部血缘双向覆盖」改为「单向覆盖：`jobPids ⊆ externalPids`」+「尺寸比较：`accountingBefore.activeProcesses` / `strictListBefore`」；明确外部集合中多出的非 Job 进程不构成缺陷 |
| E3 | `RUNTIME-51_执行报告.md` | §8.1「修改文件」`r49-watchdog-verify.ps1` 行 | 「accounting/双向覆盖」改为「accounting/单向覆盖（`jobPids ⊆ externalPids`）/尺寸比较」 |
| E4 | `RUNTIME-51_执行报告.md` | §2.1 / §2.2 / §2.3 标题 | 「已关闭」改为「关闭结论已被 R51 反例推翻（R52 勘误 E4，见 §8.4）」 |
| E4 | `RUNTIME-51_执行报告.md` | §8.4「判定状态与统一结论（R52 勘误 E4/E5/E8）」 | L-2/L-3/L-4 改为「未关闭 / INSUFFICIENT_EVIDENCE（以 RUNTIME-52 修复与独立复核为准）」并写明反例；L-5 保留 PASS；T-JOB-03 维持 INSUFFICIENT_EVIDENCE |
| E5 | `RUNTIME-51_执行报告.md` | §2.3「L-4 两判定器语义一致」E5 段 | 明确 38 例零分歧只覆盖该批输入、不构成语义等价证明；第 39 例 verify=INSUFFICIENT_EVIDENCE / recheck=PASS 已证伪 |
| E5 | `RUNTIME-51_执行报告.md` | §8.4 L-4 行 + E4/E5 注 | 同上，并删除「38 例零分歧 ⇒ 语义一致」的推论 |
| E6 | `FREEZE.json` | 顶层 `worktreeNote` / `worktreeNoteCorrectedBy` / `worktreeNoteOriginal` + `r52Erratum` | 改为「7 脚本已在冻结前提交为 `4d2c6ca`（父 `2c02089`），冻结时工作树干净」；保留原文于 `worktreeNoteOriginal`；`files`/`evidence`/`negativeEvidence` 哈希未改动 |
| E7 | `MANIFEST.json` | 顶层 `void` / `voidReason` / `voidedBy` + `r52Erratum` | 标注 `void: true`、规定原文 `voidReason`、`voidedBy: "RUNTIME-52"`；原有字段全部保留 |
| E8 | `RUNTIME-51_执行报告.md` | §8.4「统一结论」6 条 | 与状态说明 §7 逐条一致 |
| E8 | `RUNTIME-51_最终复核状态说明.md` | §7「R52 统一结论（与《RUNTIME-51_执行报告》§8.4 逐条一致）」 | 同一套 6 条事实（L-5 PASS；38 项 PASS 但覆盖有限；WD-02 内核读取 PASS；L-2/L-3/L-4 未关闭；T-JOB-03 不升级；无逃逸后代未证明） |
| E8 | `RUNTIME-51_最终复核状态说明.md` | 文首「R52 勘误块」、§5、§6 | 补 R52 复核事实与「不因局部项目 PASS 升级 T-JOB-03」；说明 `4d2c6ca` 已本地提交未推送 |

> 说明：执行报告中代码哈希表物理位置在 **§0**（「开工前强制检查结果」之后），任务书称「§1」；本轮按实际位置改动并在此记录，未移动章节。

---

## 3. 哈希复核记录（全部用 `Get-FileHash` / `git cat-file` 实测）

### 3.1 负向证据（工作树实测）

```text
negative-prefix.json    17205 B  B4699D2339F282BB2725D2402A71F2C27E2770969A0A4A3FF3700711E6B59FB9
negative-postfix.json   17524 B  1BEEFDF2A0865808A41D31953EC60D2611BF45764F07E8C5FBE373B392315593
```

两者与 `FREEZE.json.negativeEvidence` 的 `prefix` / `postfix` 一致；原报告 `F05992C5…F2E6` / `A3CF96C0…DAFB` 与实际文件不符。

### 3.2 代码：git 对象 `4d2c6ca`（`git cat-file blob` 原始 LF blob）

| 文件 | blob 字节 | blob SHA256 | R51 冻结落地字节 | 落地 SHA256（= FREEZE） |
|---|---:|---|---:|---|
| `wd-lib.ps1` | 34450 | `0B234BEC2B4032FE18A8BE6D01661AE00A38DC4CBC57A0DB73F06A556393001D` | 34450 | 同左 |
| `wd-main.ps1` | 11069 | `8244E250CE69A03691CA4BE163466FCDB05DBE5690CE5EA9C6AD364323B83F90` | 11069 | 同左 |
| `wd-watchdog.ps1` | 29270 | `225BC7165516C710D01C137E2ABE86508F909CE3DE20399BD181511835C82D0E` | 29949 | `4E27E87435C2C001C05FA09089A15501A73641FDD2B6A72D9E5A63B92B1D235B` |
| `r49-watchdog-verify.ps1` | 60337 | `3C85FFC853F647CCD2A9352C6F6F4BFDDA55FA6F9CBFE2B74E4D9EBDBFE88830` | 60337 | 同左 |
| `r49-watchdog-recheck.ps1` | 35980 | `B76E1E468DB3936E3E05A5A0C5D72C7D3CB9AE5F5E7FF94AE62754BE13670EF3` | 35980 | 同左 |
| `r49-watchdog-test.ps1` | 42988 | `A61DE2D675901A5D379327AA90E95B6E7B177A833662B64EB8C455FE5730A282` | 42988 | 同左 |
| `r50-negative-tests.ps1` | 29254 | `6ED5539018149ACB6B89AAE2F5071CC0DD06F519FBD9CF5DD3B961689298BF51` | 29814 | `218F22BE357828F3B177336B59005E31E54BDC6E9B2CE973EDA167BA5CDFFC84` |

**行尾差异说明（已实测证明）**：仓库 `core.autocrlf=true` 且 `.gitattributes` 未覆盖 `*.ps1`。`wd-watchdog.ps1`、`r50-negative-tests.ps1` 的 git blob 为 LF（679 / 560 个换行），R51 冻结时的落地文件为 CRLF，故 FREEZE 记录 29949 B / 29814 B。R52 把 LF blob 按 CRLF 转换后重算，得到 `4E27E874…235B`（29949 B）与 `218F22BE…FC84`（29814 B），与 `FREEZE.json` 逐字节一致；其余 5 个文件 blob 与落地字节本来就一致。

提交元数据（`git log -1 --format='%H%n%P%n%s%n%ci' 4d2c6ca`）：

```text
4d2c6cadf962698e2a523b747ac869f4e2473492
2c020899c31d5a81e841ea8c44cce7f955527170
feat(r51): L-2/L-3/L-4/L-5 关闭 + Job accounting 外部锚 + 38 项负向测试；最终独立复核未完成
2026-12-04 23:38:31 +0800
```

### 3.3 其它被引用的哈希

```text
WD-02 run.state.watchdog-verdict.json   14899 B  2334EEC5A50C10BDFD23AFCEFFBB971DA6EDA7CF010E1EE13C5F1697E116E59C
仓库外对抗复核报告                       25154 B  3D7E5EB672696B94C30B36968C1D643B45648D655425664E305BBB2450351282
FREEZE.json（改后）                      4293 B  2EDEFF4969A4A36ACA1E994A85A9806216DBD3632C527CCF52104E4A78565852
MANIFEST.json（改后）                    3572 B  3B3744109D9E969F50A3A503F9C20BC3911A576E6B1EC475EC8BD3093D0270AC
```

### 3.4 结构校验

- `FREEZE.json`：`ConvertFrom-Json` 通过；顶层键 `r52Erratum, freezePurpose, frozenUtc, baseCommit, worktreeNote, worktreeNoteCorrectedBy, worktreeNoteOriginal, files, evidence, negativeEvidence`；`files`/`evidence`/`negativeEvidence` 内容未改（`git diff` 仅新增勘误对象与 worktreeNote 三行）。
- `MANIFEST.json`：`ConvertFrom-Json` 通过；原有 23 个字段全部保留，仅新增 `r52Erratum`、`void`、`voidReason`、`voidedBy`（共 27 个顶层键）。
- 两个 Markdown 文件为 UTF-8 无 BOM、LF 行尾；JSON 已由 CRLF 规范回 LF（符合 `.gitattributes` 的 `*.json text eol=lf`）。
- 两个 JSON 的新增字段使用 **ASCII 英文**（`non-ASCII 字节数 = 0`）：原文件即 UTF-8 无 BOM，本机 Windows PowerShell 5.1 默认按 ANSI 读取无 BOM 文件，若在 JSON 中写入中文会导致 `Get-Content -Raw | ConvertFrom-Json` 乱码/解析失败；改为 ASCII 后，`Get-Content`（默认编码）与 `-Encoding UTF8` 两种读法均可解析，已实测。
- 因此 `FREEZE.json` / `MANIFEST.json` 的字节数比“纯中文版”略大（ASCII 字符占 1 B），属预期。

---

## 4. 改后仓库状态（仅本 TASK-04 改动）

```text
 M runtime-001/07_identity/RUNTIME-51_执行报告.md
 M runtime-001/07_identity/RUNTIME-51_最终复核状态说明.md
 M runtime-001/evidence/a0-r50/20261204T132913Z/FREEZE.json
 M runtime-001/evidence/a0-r50/20261204T132913Z/MANIFEST.json
?? runtime-001/rounds/RUNTIME-52/05_ISSUES/r51-doc-corrections.md
```

> R52 为多 worker 并行轮次；`git status` 中出现的其它新增文件（如 `RUNTIME-52_L3_独立证据通道设计.md`）由其他 worker 产生，不属本任务改动。

未提交、未推送；`runtime-001/impl/watchdog/` 7 个脚本字节与哈希保持 `4d2c6ca` 原状（本轮未改）。
