# RUNTIME-53 发布排除清单（原始会话日志）

以下文件**不纳入公开仓库**，原因与 `env-accept-001/evidence/README.md` 一致：DSH 原始会话日志
（zstd 多帧）与会话状态缓存包含会话全文、记忆注入与环境细节，属工具内部状态。

本机可按 Session ID 在 `~/.dsh/sessions/` 复核，或从以下哈希验证本地副本未被改动。

| 文件 | 字节 | SHA256 | 复核方式 |
|---|---|---|---|
| `evidence/20261205T132147Z-parent-child-hang/raw/parent-c6325b90.session.v4.jsonl.zstd` | 1385957 | `544F69868D426E063287BA7CEE10F31F290FA9032A143AEB68A1F152CBA819F3` | 父会话 `session-c6325b90-37db-4c9d-b4b7-16072705624f` |
| `evidence/20261205T132147Z-parent-child-hang/raw/child-7f88b88b.session.v4.jsonl.zstd` | 1288754 | `803C586617EF2BEF530B904BC503C4DF9175832927E434F57BB27F64D4483DCD` | 子会话 `7f88b88b-4616-4105-9705-345b6634124f` |
| `evidence/20261205T132147Z-parent-child-hang/reviewer-session/reviewer-root.session.v4.jsonl.zstd` | 2470393 | `4241B4B8F0F8DFF7CBB83FDC8ED2296DB817709FB42D32124CD572BE9FC873C9` | 独立复核会话 `session-34156f87-5d01-40ec-a799-7ac432815e82` |
| `evidence/20261205T132147Z-parent-child-hang/raw/parent-c6325b90.projcache.json` | 130135 | `D0EA40B0EEB8E2CA8B44327D474566CD3A6E673226F73DD2DBE2619B53BB21DE` | 父会话状态缓存 |
| `evidence/20261205T132147Z-parent-child-hang/raw/child-7f88b88b.projcache.json` | 45939 | `242D899C1F88A1424F3ACB4DECF961DE68E6B0F00827BAD92EEDEF8EEB27556F` | 子会话状态缓存 |

## 清单口径

- `runtime-001/rounds/RUNTIME-53/SHA256SUMS`：**323 条**，只覆盖**已入库**文件，全部可在干净检出中复算。
- `evidence/20261205T132147Z-parent-child-hang/SHA256SUMS`：**11 条**，同样只覆盖已入库文件。
- 上述 5 个未入库文件**不在任何清单内**，其哈希以本文件表格为准。

## 哈希口径（重要）

两份清单的哈希按**入库字节**（git blob，`.gitattributes` 的 `eol=lf` 已应用）计算，
等价于 `git clone` 后的文件字节。Windows 工作区里 PowerShell 写出的 CRLF 文件，
本地 `Get-FileHash` 会与清单不一致——这是行尾差异，不是篡改。
校验请用 `git checkout-index` 到临时目录后再算。

如需改为全部入库，需负责人明确指示。
