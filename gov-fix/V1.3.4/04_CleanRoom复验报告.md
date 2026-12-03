# V1.3.4 A/B/C 定向 clean-room 复验报告

**任务编号**：`DSH-GOV-FINAL-001`（D6 第二批）
**复验对象**：V1.3.4 `47DE3B27…5138`（211,834 bytes / 2,346 行）
**复验方式**：按 M.5「只复验受影响的 A/B/C 抽样」，在 V1.3.4 上重跑 A（§3.9/§8.7/G8/G9）、B（§5.3/§8.8/§10.2）、C（§10.1/§11.3/G12）；不扩大为全文审查。
**证据目录**：`gov-fix/V1.3.4/clean-room/{A,B,C}/`

## 1. 方法

- 三个独立 `dsh --profile headless` 根会话，独立 Session、独立 cwd、独立 HOME，互不 resume。
- 摘录由 Main 按 D6 授权从 V1.3.4 逐行抽取，保留章节编号与原文；只给「任务编号 + 抽样字母 + 摘录 + M.4 格式」。
- `--permission-mode read-only`；沙箱 `read-only`、审批 `ask`。
- 运行级 `--patch` 禁用 `tool-skill` 与 `cc-switch-mcp-blender`，去除技能目录/MCP 上下文；**不改 profile 文件**。
- 会话不调用工具；从会话日志核对 `tool/call = 0`。
- 原始返回保存为 `原始返回.md`，事件流保存为 `events.jsonl`，会话核验摘要保存为 `session-summary.json`。

## 2. 会话

| 抽样 | Session ID | 章节 | 工具调用 | 上下文 |
|---|---|---|---|---|
| A | `session-f8dffc76-95f8-404c-93e2-e775a58df89d` | §3.9、§8.7、G8/G9 | 0 | 1 system + 1 抽样提示 + 1 环境提醒；无 MEMORY/AGENTS/技能目录 |
| B | `session-efbd713b-61c5-4ff0-ac44-3783b9e4498a` | §5.3、§8.8、§10.2 | 0 | 同上 |
| C | `session-9dbe700a-fc5c-42de-b196-24809caf567e` | §10.1、§11.3、G12 | 0 | 同上 |

三份均为 3 条 context message（system 3,135 字符 + 抽样提示 + 环境提醒 846 字符），无工作区记忆、无 AGENTS、无技能目录。

## 3. 复验结果

### 3.1 A（7 条 TEXT_DEFECT）

1. §3.9「canary 结果不能替代目标 L1」与 §3.9.1「canary + 目标边界证据可组合证明」冲突；
2. §3.9.1 目标路径负向测试 vs §3.9「无 L1 不得对目标写入」循环；
3. §3.9.3 第 2/4 条「目标目录快照」未区分 canary 与目标环境；
4. §3.9.2 guard「若提供」与 G9「均绑定」强制冲突；
5. §3.9.2 只读数据库查询的「确认真实只读」循环；
6. §8.7.1「升级返回 CANDIDATE 全量重审」与 §8.7.2/G8「升级后重做相关检查」范围不一致；
7. §3.9.3 第 3 条「不暴露禁止工具」与「测直接调用执行层拒绝」的发起者未说明。

### 3.2 B（6 条 TEXT_DEFECT）

1. §5.3.2「逐阶段记录拓扑」与 §5.3.4 只有「选定拓扑」字段冲突；
2. §5.3.2「调研可并行」与 §5.3.3「契约冻结才可并行」冲突；
3. §5.3.1 组合表缺 `YES + NO_SPLIT + SINGLE_WORKER/MAIN_ONLY` 结论；
4. §8.8.3 实际路由未含 `maxTokens`，§8.8.2/§10.2 却要求实际 `maxTokens`；
5. §8.8.3 `ROUTE_MISMATCH`/`UNVERIFIED` 与 §10.2 判定标准不一致；
6. §10.2 正文夹入 `probe-reader→agent-2` 历史映射，未说明是否示例。

### 3.3 C（5 条 TEXT_DEFECT）

1. §10.1 `REWORK→RUNNING` 跳过 `DISPATCHED`/7.5 自检；
2. §10.1 `VERIFYING→ACCEPTED` 的 PARTIAL 例外与 §11.4/G12 S1/S2 优先关系不清；
3. §10.1 单分支 `MERGED` 未说明执行者，Main 可能既合并又验收；
4. §10.1 超时/超预算无阈值、单位、记录字段；
5. §10.1 `PROTOCOL_ERROR` 的「空值」边界未定义。

## 4. 结论

- **共 18 条开放 `TEXT_DEFECT`**：A 7、B 6、C 5；其中 N 项残留 7 条，新发现 11 条。
- N 项关闭情况：N01、N04、N05、N13、N14、N15 关闭；N02、N06、N08、N10 仍有残留；N09 撤回；N03/N07/N11/N12 为 FOLLOW_UP；N11 被 C④ 重新提出，构成基线冲突。
- 按 D6 停止条件「clean-room 复验仍发现未关闭的 TEXT_DEFECT」，**立即停止冻结判定**；未自行宣布 `SPEC_ACCEPTED`，未提交 D1。
- 复验原始返回见 `clean-room/A|B|C/原始返回.md` 与 `events.jsonl`；本报告只做摘要，原文优先。
