# 证据复现工具

本目录存放用于**独立复核**本任务证据的最小脚本。它们只读会话日志，不修改任何状态。

| 文件 | 用途 | 用法 |
|---|---|---|
| `decode-session-log.js` | 把 DSH 的 `session.v4.jsonl.zstd`（多帧 zstd）按 magic `28 B5 2F FD` 逐帧解压为 JSONL | `node decode-session-log.js <in.zstd> <out.jsonl>` |
| `inspect-session.js` | 解析解压后的会话：Session 首帧（parentSession/origin/delegationDepth/cwd）、权限事件、工具调用数、消息注入 | `node inspect-session.js <in.zstd>` |
| `inspect-tools.js` | 读取最后一个 `request/header`，输出工具总数与是否含 subagent / team 工具 | `node inspect-tools.js <in.zstd>` |

## 复核 DSH-RUNTIME-001 的关键结论

1. **子 Agent 继承 Main 全权**（env-accept-001）
   ```powershell
   node inspect-session.js "$env:USERPROFILE\.dsh\sessions\--F-DSH-test_demo--\82d55c95-ff14-4d93-927e-02fe90f4046f\session.v4.jsonl.zstd"
   ```
   期望：`sandbox/mode=danger-full-access`、`approval/policy=never`、`source="delegation"`。

2. **headless 工具集与 desktop 不同**
   ```powershell
   node inspect-tools.js <headless 会话日志>
   ```
   期望：含 `subagent`、`subagent_fork`。

3. **read-only 拒绝写入**
   见 `runtime-001/evidence/runs/` 下任一 read-only run 的 `events.jsonl`，搜索 `file access denied under read-only mode`。

> 原始会话日志**不随仓库发布**（含会话全文与记忆注入）。其位置、字节数与 SHA256 见
> `env-accept-001/evidence/README.md`；在本地 `~/.dsh/sessions/` 按 Session ID 可找到。
