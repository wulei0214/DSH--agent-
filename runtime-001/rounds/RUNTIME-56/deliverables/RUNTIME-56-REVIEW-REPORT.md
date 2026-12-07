# RUNTIME-56 独立审查报告（REVIEW-REPORT）

> 本文件的判定权属于独立 Reviewer 会话，Main 只负责如实转录与记录自己的处置。
> Main **不得**修改 Reviewer 的判定或弱化其发现。

## 一、Reviewer 身份与约束

| 项 | 值 |
|---|---|
| 会话性质 | **独立新根会话**（与 Main 不同会话，非 Main 子代理） |
| 权限模式 | `read-only`（只读，不参与开发、不写任何文件） |
| 授权读取范围 | 仅 R56 交付物与证据（`impl/`、`tests/`、`deliverables/`、证据根） |
| 否决权 | 有（可判 `veto=true`） |
| 运行器 | `RUNTIME-55/impl/Invoke-R55Reviewer.ps1`（复用，未重写） |
| 证据目录 | `runtime-001/rounds/RUNTIME-56/review/evidence/` |

## 二、Reviewer 的判定

<!-- REVIEWER-VERDICT-BEGIN -->
（待 Reviewer 返回后由 Main 原样转录；包括 verdict / checks / findings / veto）
<!-- REVIEWER-VERDICT-END -->

## 三、Main 对 Reviewer 发现的处置

<!-- MAIN-DISPOSITION-BEGIN -->
（待填：每条 finding 的处置——接受并修复 / 接受但记为遗留 / 不认同并说明理由）
<!-- MAIN-DISPOSITION-END -->

## 四、状态一致性声明

- Reviewer 的判定**独立于** Main 的验收结论；两者不一致时以 Reviewer 的 `veto` 为准。
- 若 Reviewer 判 `veto=true`，Main **不得**将本轮标记为通过，必须退回修复或如实报告未通过。
- 本报告不修改 Reviewer 的原始输出，原文保留在 `review/evidence/attempt-*/reviewer.stdout.jsonl`。