# 证据目录说明（env-accept-001）

本目录保存 DSH-ENV-ACCEPT-001 的**可公开**证据：命令输出、配置快照、拒绝探针事件流。

## 已发布的证据

- `command_outputs/baseline.txt` — 版本、用户、完整性级别、磁盘基线
- `command_outputs/readonly-denial-events.jsonl` — read-only 沙箱拒绝 `write` 的原始事件流
- `command_outputs/readonly-denial-prompt.txt` — 该次探针的输入
- `command_outputs/headless-toolset-events.jsonl` — headless 工具集枚举
- `config_snapshots/acl_workspace.txt` / `acl_govfix.txt` — 工作区与子目录 ACL（两者哈希相同，即无独立 ACL）
- `config_snapshots/profile-desktop-package.json` / `profile-desktop-cordis.patch.yml` — desktop profile 配置
- `config_snapshots/profile-headless-dump-config.txt` — headless 组合树（含 `subagent`/`subagent_fork`）

## 未发布的证据（有意排除）

以下为 DSH **原始会话日志**（zstd 多帧），包含会话全文、记忆注入与环境细节，属工具内部状态，
按本项目发布纪律**不纳入公开仓库**。其身份登记如下，可凭 Session ID 在本地 `~/.dsh/sessions/` 复核：

| 会话日志文件 | 字节 | SHA256 |
|---|---|---|
| `main-205249.zstd` | 2414957 | `421427BFF660206F599450B1695CDAF6A7773A3A45D4F46CDEACB6A26CBBD9D8` |
| `subagent-82d55c95-ff14-4d93-927e-02fe90f4046f.zstd` | 57765 | `A86211D636FC0513E3C95301F5E41A8F076DA66C4CDAAAE5C3CF46FAB94197C7` |
| `subagent-aec4cbd3-83d4-4bf5-be66-5edacad7bf53.zstd` | 58923 | `CCDB67A461CAC1654BE8F8119EFC8EDCC00B6B6779B6C949B3A84FEF250C3328` |

对应 Session：

- Main：`session-4ab60915-1cbe-4aad-bae9-927dd2ec95d9`
- 子 Agent P1：`82d55c95-ff14-4d93-927e-02fe90f4046f`
- 子 Agent P2：`aec4cbd3-83d4-4bf5-be66-5edacad7bf53`

复核方法：按 zstd 帧 magic `28 B5 2F FD` 逐帧解压 `session.v4.jsonl.zstd`，
解析 `session`、`request/header`、`permission/preset`、`sandbox/mode`、`approval/policy`、`tool/call` 等事件类型。
解帧脚本与解析方法见 `00_任务与证据索引.md` §2。