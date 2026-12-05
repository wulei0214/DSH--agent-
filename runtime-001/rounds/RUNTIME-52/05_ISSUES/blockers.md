# RUNTIME-52 阻塞项

## B-01 L-3 防伪造闭环（INSUFFICIENT_EVIDENCE）

- 缺什么：独立观察者主体（非 Main/Watchdog 所在账户）、Job 对象 DACL 授权（允许观察者按名打开并查询）、受保护证据目录（主体不可写）、带 nonce/sequence 的 append-only 记录、独立单调时钟。
- 为什么本轮不能做：任务书 §6 明确不授权创建账户/组、修改 ACL/SACL、创建 `F:\DSH\DSH-DATA`、执行 A0/A1、启动真实跨账户 Worker。
- 已完成：能力边界拆分（A 内核读取 / B 证据独立性）、独立观察者方案设计、`evidenceProvenance` 接口契约、缺失前置条件 P1–P9、离线反例回归。见 `runtime-001/07_identity/RUNTIME-52_L3_独立证据通道设计.md`。
- 解除条件：负责人逐项批准上述操作，并在批准后单独执行；本轮不得以"同账户多份 JSON 复制"替代。

## B-02 L-2 真实心跳证明（INSUFFICIENT_EVIDENCE）

- 缺什么：独立于 Main 的心跳观察者（不同主体、密封记录、≥3 次采样、每拍 `monoMs`）。
- 现状：`wd-main.ps1` 已写入 `heartbeatPeriodMs` 与 `monoMs`（真实重跑验证），但记录仍由 Main 自己写，同主体可改写。
- 解除条件：同 B-01 的账户/ACL 前置条件，或由独立驱动器在运行期采样并密封。

## B-03 无逃逸后代（未证明）

- 缺什么：能看见 WMI 派生进程与脱离 Job 的后代的外部观测手段；`TerminateJobObject` 之后的存活检查只能覆盖"已观察到"的进程。
- 新证据：F-01 中 4 个 WPS 助手存活，说明真实环境里 worker 树可能带出非受控进程。
- 处置：维持"未证明"，不得因 R52 代码修改升级 T-JOB-03。

## B-04 真实跨账户 Worker / A1（仍阻断）

- 本轮未创建账户/组、未改 ACL、未建 DATA_ROOT、未执行 A0/A1、未启动跨账户 Worker、未推送 GitHub。
- A0/A1 的批准状态不因本轮完成而改变。
