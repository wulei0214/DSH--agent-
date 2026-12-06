# RUNTIME-54 基线记录

**核查时间：** 2026-12-06T07:56:04Z（Asia/Shanghai 2026-12-06 15:56）  
**任务性质：** R53 后续定点整改；不重跑 R53，不追认 R53 PASS。  
**结构化原始输出：** `evidence/baseline-probe.json`

## 1. 仓库与分支

| 项 | 实测 |
|---|---|
| 仓库路径 | `F:\DSH\test_demo\draft\gh-sync` |
| 执行前分支 | `main` |
| 本轮工作分支 | `feature/runtime-54` |
| HEAD | `07e154615192f38dfd1a90c5c0ae47261e10f7b0` |
| `origin/main` | `07e154615192f38dfd1a90c5c0ae47261e10f7b0` |
| 与任务书参考基线一致 | 是 |
| 未提交文件（建 R54 目录前） | 无 |
| 远程推送 | **未执行**；本轮不授权推送或合并 |

基线命令输出摘要：

```text
07e1546 fix(r53): 哈希清单改为入库字节口径，干净检出 323/323 全对
4bd9bbf docs(r53): R53 收尾交付——限定范围成果、独立复核 FAIL、BUG-R53-001 与挂起现场
88e84fa fix(r52): 重建 CODE_MANIFEST 与 SHA256SUMS（哈希按 git blob 口径、路径不再转义），自检 76/76 与 65/65 全对
```

已在 `07e1546` 上创建短生命周期分支 `feature/runtime-54`。未执行 reset、checkout 覆盖、清理工作区或远程写入。

## 2. R53 原始证据与交付物

下列文件均存在，哈希见 `evidence/baseline-probe.json`：

- `BUG-R53-001_登记.md`
- `RUNTIME-53_独立复核报告.md`
- `RUNTIME-53_报告勘误记录.md`
- `PUBLISH-EXCLUSIONS.md`
- `evidence/20261205T132147Z-parent-child-hang/`（原始父子会话、采样、进程快照、SHA256SUMS）
- `review-package/`（R53 冻结复核包，本轮不修改）

R53 独立复核结论继承为 **FAIL**，不追认 PASS。L-2、L-3（证据完整性/独立观察）、T-JOB-03 均继续保持 `INSUFFICIENT_EVIDENCE`；L-3 内核读取真实性仅保留单维 PASS。

## 3. BUG-R53-002 原始材料定位

任务书所称「负责人 2026-12-06 提交的现场登记材料」在轮次目录尚无正式登记文件。核查定位到原始运行目录：

`F:\DSH\tmp\r53-reviewer`

其中包含 4 次 Reviewer 进程的 PID、stdout JSONL、stderr、恢复提示词及模型切换 overlay。已按原字节复制到：

`runtime-001/rounds/RUNTIME-54/evidence/BUG-R53-002-original/`

29 个文件复制前后 SHA256 全部一致，逐项记录在同目录 `SOURCE-HASHES.json`。原目录未删除、未改写；R53 原始 Reviewer 轨迹未被覆盖。

## 4. 运行环境事实

- DSH 可执行文件：`F:\DeepSeek Harness\DeepSeek Harness.exe`
- DSH CLI：`resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js`
- headless 调用必须显式带 `--profile headless`，加 `--patch` 时也不能省略。
- 本轮为同账户、同会话编排；不宣称 OS 级隔离。
- `workspace-write` 在本机曾因 `SetNamedSecurityInfoW failed (Win32 5)` 无法准备沙箱；本轮不修改 ACL，也不将其描述为安全边界。
- 真实模型集成只做短时验证；故障分支优先使用确定性注入。

## 5. 写入纪律

- Main 独占：`RUNTIME-54_*.md`、`BUG-R53-002_登记.md`、`SHA256SUMS`、`EVIDENCE-INDEX.md`、最终冻结包。
- Worker 按任务书指定的独立子目录写入；同一文件同一时间只有一个写者。
- R53 目录与原始 Reviewer 目录只读，不参与本轮写入。
- 最终独立 Reviewer 使用独立新根会话，只读冻结交付包。