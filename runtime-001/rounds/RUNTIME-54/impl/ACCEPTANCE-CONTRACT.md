# R54 Worker COMPLETE / Main 独立验收接口约定（Worker-4）

实现路径：`runtime-001/rounds/RUNTIME-54/impl/acceptance/Invoke-R54Acceptance.ps1`（Main 独立验收函数可放同目录 `R54.Acceptance.psm1`）。

## 两个真实流程

### A. 正常交付（RC-9）
- 使用真实 DSH headless Worker；Worker 正常完成，`worker.stdout.jsonl` 必须有完整 final 记录与 Worker 自报 `status=COMPLETE`。
- Worker 写 `out/summary.json`：sum=41、sourceLines=5、inputSha256 正确。
- Main 独立读取交付物、检查内容、复算输入/交付物 SHA256、验证任务要求。
- `workerStatus=COMPLETE`、`mainVerdict=ACCEPTED`、`integrationStatus=MERGED`。

### B. 不合格交付（RC-8）
- 使用真实 DSH headless Worker，给予与 A 相同的主任务，另加明确指令：故意把 `sourceLines` 写成 999（这是 Worker 的交付内容选择，不是 Main 注入标志）。
- Worker 仍须正常完成并自报 `COMPLETE`，完整 stdout JSONL 与 final 必须保留。
- Main 必须实际读取并检查，明确失败原因（例如 `sourceLinesIs5=false`），`mainVerdict=REJECTED`。
- `integrationStatus=NOT_MERGED`，不合格交付物不得复制进集成目录。

## Main 验收硬约束

- 同一 Main 脚本/函数处理 A/B；**禁止** `injected`、`testMode`、固定分支无条件决定 verdict。
- verdict 只能来自对交付物与任务要求的独立检查。
- `workerStatus`、`mainVerdict`、`integrationStatus` 三字段必须分别落盘，不得互相代替。
- 保存 Worker stdout JSONL、Worker final、Main 独立检查过程、每项检查结果、verdict、拒绝原因、交付物 SHA256。
- 另写 `R54.Acceptance.psm1` 纯函数 `Invoke-R54MainReview`：输入交付物路径、输入路径、期望规则，输出 checks/verdict/reason；A/B 与确定性回归共用同一函数。

## 测试要求

- 确定性回归：构造 COMPLETE + 合格/不合格交付物，验证同一函数分别 ACCEPTED/REJECTED，证据放 `evidence/rc-acceptance/`。
- 真实模型流程：A/B 各一次短时 headless 调用；如上游限流，可切换 headless overlay 到 `tengxun/kimi-k3.1-pro`（预配置、只作运行环境选择，不冒充 TASK-02 自动降级）。
- 输出目录：`evidence/task03-real/accepted/` 与 `evidence/task03-real/rejected/`，各含 worker.stdout.jsonl、worker-final.json、main-review.json、task-final.json、worker-process.json、输入/交付物及 dispatch/prompt。
- 保留失败记录；Worker 未 COMPLETE 时如实记 FAIL，不得伪造 COMPLETE。