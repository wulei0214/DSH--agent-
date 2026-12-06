# RUNTIME-53 父子会话挂起现场：发布说明

本目录保存 BUG-R53-001 的现场证据。

## 目录内容

| 子目录 | 内容 | 是否入库 |
|---|---|---|
| `raw/` | 父/子会话的状态缓存（`projcache.json`）与原始会话日志（`session.v4.jsonl.zstd`） | **部分**：状态缓存入库；原始会话日志**不入库**（见下） |
| `samples/` | 三次状态采样（间隔 10 s）与一致性结论 | 是 |
| `snapshots/` | 进程快照与「是否仍有 headless Worker 存活」结论 | 是 |
| `reviewer-session/` | 独立复核会话的原始日志 + 复核报告副本 + 复核前后哈希快照 | **部分**：日志不入库；其余入库 |
| `SHA256SUMS` | 本目录全部文件（含未入库文件）的哈希 | 是 |

## 未发布的证据（按项目发布纪律有意排除）

以下为 DSH **原始会话日志**与**会话状态缓存**，包含会话全文、记忆注入与环境细节，属工具内部状态。
按本项目既有发布纪律（参见 `env-accept-001/evidence/README.md`）**不纳入公开仓库**。
其身份登记如下，可凭 Session ID 在本地 `~/.dsh/sessions/` 复核：

| 文件 | 字节 | SHA256 | 说明 |
|---|---|---|---|
| `raw/parent-c6325b90.session.v4.jsonl.zstd` | 1385957 | `544F69868D426E063287BA7CEE10F31F290FA9032A143AEB68A1F152CBA819F3` | 父会话 `session-c6325b90-37db-4c9d-b4b7-16072705624f` |
| `raw/child-7f88b88b.session.v4.jsonl.zstd` | 1288754 | `803C586617EF2BEF530B904BC503C4DF9175832927E434F57BB27F64D4483DCD` | 子会话 `7f88b88b-4616-4105-9705-345b6634124f` |
| `reviewer-session/reviewer-root.session.v4.jsonl.zstd` | 2470393 | `4241B4B8F0F8DFF7CBB83FDC8ED2296DB817709FB42D32124CD572BE9FC873C9` | 独立复核会话 `session-34156f87-5d01-40ec-a799-7ac432815e82` |
| `raw/parent-c6325b90.projcache.json` | 130135 | `D0EA40B0EEB8E2CA8B44327D474566CD3A6E673226F73DD2DBE2619B53BB21DE` | 父会话状态缓存（含 `pendingCalls` / `openStep` 计数） |
| `raw/child-7f88b88b.projcache.json` | 45939 | `242D899C1F88A1424F3ACB4DECF961DE68E6B0F00827BAD92EEDEF8EEB27556F` | 子会话状态缓存 |

## 对本目录 `SHA256SUMS` 的影响

`SHA256SUMS` 登记了本目录全部 16 个文件。上述 5 个文件未入库，因此在一个干净检出中：

- 可复算：11 条；
- 不可复算：5 条（即上表所列，其哈希以上表为准）。

这 5 个文件是**现场原件**，不是派生观察。复核本缺陷必须以它们为准，`samples/` 只是对它们的派生采样。

## 为什么排除而不是全部入库

原始会话日志约 5.1 MB，且包含完整对话文本、记忆注入内容与主机环境细节。本项目此前已就同类材料确立「哈希登记 + 不公开原始字节」的处置方式，本目录沿用同一处置。

如需改为全部入库，需负责人明确指示。
