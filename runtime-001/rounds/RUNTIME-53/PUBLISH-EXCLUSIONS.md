# RUNTIME-53 发布排除清单（原始会话日志）

以下文件**不纳入公开仓库**，原因与 `env-accept-001/evidence/README.md` 一致：DSH 原始会话日志
（zstd 多帧）包含会话全文、记忆注入与环境细节，属工具内部状态。

本机可按 Session ID 在 `~/.dsh/sessions/` 复核，或从以下哈希验证本地副本未被改动。

| 文件 | 字节 | SHA256 | 复核方式 |
|---|---|---|---|
| `evidence/20261205T132147Z-parent-child-hang/raw/parent-c6325b90.session.v4.jsonl.zstd` | 1385957 | `544F69868D426E063287BA7CEE10F31F290FA9032A143AEB68A1F152CBA819F3` | 父会话 `session-c6325b90-37db-4c9d-b4b7-16072705624f` |
| `evidence/20261205T132147Z-parent-child-hang/raw/child-7f88b88b.session.v4.jsonl.zstd` | 1288754 | `803C586617EF2BEF530B904BC503C4DF9175832927E434F57BB27F64D4483DCD` | 子会话 `7f88b88b-4616-4105-9705-345b6634124f` |
| `evidence/20261205T132147Z-parent-child-hang/reviewer-session/reviewer-root.session.v4.jsonl.zstd` | 2470393 | `4241B4B8F0F8DFF7CBB83FDC8ED2296DB817709FB42D32124CD572BE9FC873C9` | 独立复核会话 `session-34156f87-5d01-40ec-a799-7ac432815e82` |
| `evidence/20261205T132147Z-parent-child-hang/raw/parent-c6325b90.projcache.json` | 130135 | `D0EA40B0EEB8E2CA8B44327D474566CD3A6E673226F73DD2DBE2619B53BB21DE` | 父会话状态缓存 |
| `evidence/20261205T132147Z-parent-child-hang/raw/child-7f88b88b.projcache.json` | 45939 | `242D899C1F88A1424F3ACB4DECF961DE68E6B0F00827BAD92EEDEF8EEB27556F` | 子会话状态缓存 |

**影响：** `evidence/20261205T132147Z-parent-child-hang/SHA256SUMS` 共 16 条，干净检出中可复算 11 条、不可复算 5 条（即上表）。
`runtime-001/rounds/RUNTIME-53/SHA256SUMS` 共 325 条，其中上述 5 条同样不可复算，其余 320 条可复算。

如需改为全部入库，需负责人明确指示。
