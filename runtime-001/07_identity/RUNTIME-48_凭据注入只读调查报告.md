# RUNTIME-48 凭据注入只读调查报告

**任务**：`DSH-RUNTIME-48` §三 凭据注入只读调查
**执行时间**：2026-12-04 13:32–13:45（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（非提权）
**性质**：**只读调查**。未读取、未打印、未复制、未导出任何密钥；未写入测试凭据；未修改认证配置；未发起模型请求。

---

## 0. 安全声明（本次调查做了什么、没做什么）

| 做了 | 方式 |
|---|---|
| 确认凭据文件**位置与元数据** | `Test-Path` / `Get-Item`（大小、时间） |
| 判定凭据文件**是否加密** | 只读**前 16 字节**并解码，判断格式（YAML vs DPAPI 二进制头） |
| 扫描 DSH 安装包中的**标识符** | `tools/r48-credscan.js` 分块扫描 `app.asar`，**只输出变量名/API 名**，不输出上下文、不输出值 |
| 实测**环境变量继承** | 用无害变量 `DSH_R48_PROBE`，**不是凭据** |

| **没做** | 说明 |
|---|---|
| 读取 `.credentials.yaml` 全文 | 任何时刻都未读取超过前 16 字节 |
| 打印/复制/导出任何密钥 | 扫描器内置过滤，拒绝记录像密钥的 token |
| 把 Main 凭据给 Worker | 无账户、无写入、无复制 |
| 写入测试凭据 | 未创建任何凭据文件 |
| 修改认证配置 | `profiles/*` 未改动 |
| 启动模型请求 | 未调用 `dsh`、未发起网络请求 |

---

## 1. 凭据存放在哪里？

**位置**：`%USERPROFILE%\.dsh\.credentials.yaml`

| 项 | 观测值 |
|---|---|
| 是否存在 | **是** |
| 大小 | **955 字节** |
| 最后修改 | 2026-12-04 00:37:07 |
| 同目录其它凭据类文件 | **无**（仅此一个） |

DSH 用 `DSH_HOME` 定位数据根；当前进程中 `DSH_HOME` 存在（见 §4 实测），`~/.dsh` 即其默认值。

---

## 2. 是否使用 `.credentials.yaml` / Credential Manager / DPAPI？

### 2.1 实测判定：**明文 YAML，未加密**

只读前 16 字节解码为：

```
hex = 76 65 72 73 69 6f 6e 3a 20 31 0a 72 65 63 6f 72 64
文本 = "version: 1\nrecord"
```

| 判据 | 结果 |
|---|---|
| 是否以 `version:` / YAML 结构开头 | **是** |
| 是否 DPAPI blob（`01 00 00 00 d0 8c 9d df ...` 头） | **否** |
| 是否有同目录加密旁证文件 | 无 |

**结论：凭据以明文 YAML 存储，既不使用 DPAPI，也不使用 Windows Credential Manager，也不使用 OS keychain。**

### 2.2 安装包侧证据（标识符扫描）

`tools/r48-credscan.js` 对 `app.asar`（209,083,008 字节）分块扫描标识符：

| 标识符族 | 命中 |
|---|---|
| `.credentials.yaml`（文件名） | **35 次** |
| `safeStorage`（Electron 加密 API） | **0** |
| `DPAPI` / `CryptProtectData` / `CryptUnprotectData` | **0** |
| `CredRead*` / `CredWrite*` / `CredEnumerate*`（Credential Manager） | **0** |
| `keychain` / `libsecret` / `secret-service`（跨平台 keychain） | 14 次（**仅在字符串层命中，未见对应读取 API 调用**） |

> `keychain` 的 14 次命中不足以证明存在 keychain 集成；与 `safeStorage`/DPAPI/CredMan 的**零命中**对照，可判定本机 DSH 的凭据存储路径是**文件**，不是操作系统密钥库。

---

## 3. 是否支持通过环境变量传入凭据？

**支持，且是 DSH 识别的主要备用通道之一。**

扫描到的环境变量名（仅名字，不含值）：

| 变量名 | 命中次数 |
|---|---|
| `DEEPSEEK_API_KEY` | **140** |
| `OPENAI_API_KEY` | 28 |
| `ANTHROPIC_API_KEY` | 25 |
| `GEMINI_API_KEY` / `GOOGLE_API_KEY` / `GOOGLE_GENAI_API_KEY` | 34 / 29 / 10 |
| `AZURE_OPENAI_API_KEY` | 18 |
| `OPENROUTER_API_KEY` | 8 |
| `GROQ_API_KEY` / `MISTRAL_API_KEY` / `XAI_API_KEY` / `KIMI_API_KEY` 等 | 各 5–8 |
| `*_API_KEY` 族合计 | **49 个不同变量名** |

另检出 `authorization` / `Authorization` / `bearer` / `Bearer` 等 HTTP 认证标识符（`apiKey` 字段出现 1458 次），说明 provider 层同时接受**配置文件字段**与**环境变量**两条来源。

> **判读**：环境变量注入**在机制上可行**。但这**不等于**「凭据注入是安全的」——见 §6 风险。

---

## 4. 环境变量是否会被子进程继承？

**会，且已实测。**

### 4.1 通用继承（无害变量实测）

```
inherited_by_cmd        = inherit-check-value
inherited_by_powershell = inherit-check-value
```

用 `cmd.exe` 与 `powershell.exe` 两个子进程验证；变量清理后 `cleaned=True`。

### 4.2 DSH 确实向工具子进程注入环境（关键证据）

当前会话的 shell 工具进程里存在以下 **DSH 注入**的变量（仅列名字）：

```
DSH_HOME
DSH_INSTALL_DIR
DSH_NODE_EXECUTABLE
DSH_PROFILE
DSH_PROFILE_DIR
DSH_SESSION_ID
DSH_SHELL
DSH_WEB_URL
```

**这直接证明**：DSH 会把自己的环境变量传给子进程（工具进程）。因此若凭据通过环境变量注入，**它同样会出现在每一个工具子进程的环境块里**。

---

## 5. 是否存在进程环境 / 日志 / 崩溃报告泄露风险？

| 通道 | 风险 | 依据 |
|---|---|---|
| **进程环境块** | **高（同账户）** | 同账户进程可用 `PROCESS_VM_READ` 读取他人环境块；Worker 与 Main 若同账户则互读无障碍 |
| **进程环境块（跨账户）** | 低 | 跨标准账户默认被 DACL 拒绝；需 `SeDebugPrivilege` 才能读 |
| **工具子进程环境** | **高** | §4.2 已证 DSH 把 `DSH_*` 传给子进程；凭据变量会一并继承 |
| **明文凭据文件** | **高** | `~/.dsh/.credentials.yaml` 是明文 YAML（§2.1）；同账户只读 Worker 实测可读（见项目记忆：read-only 档位只防篡改不防泄露） |
| **日志** | 中 | 若 provider 错误信息回显请求头，可能带出 token；未见专门脱敏证据 |
| **崩溃报告** | 中 | Electron 崩溃转储可能包含进程内存 |

**关键结论**：环境变量注入把凭据从"一个文件"扩散到"每一层子进程的内存与环境块"，**在跨进程可见性上比文件更差**，除非 Worker 是**不同账户**。

---

## 6. 能否在不复制 Main 真实密钥的情况下，为独立账户提供独立认证？

**能，前提是使用"独立、可撤销、权限受限"的第三方凭据，而不是复制 Main 的。**

| 方案 | 是否需复制 Main 密钥 | 可撤销 | 权限受限 | 评价 |
|---|---|---|---|---|
| **A. 为 Worker 单独申请一把 API Key** | **否** | 是（单独吊销） | 是（可限定配额/模型） | **推荐** |
| B. 把 Main 的 key 复制给 Worker | 是 | 只能整体吊销 | 否 | **禁止**（违反本任务边界） |
| C. 环境变量注入同一把 key | 是 | 同上 | 否 | 不建议 |
| D. 共享 `.credentials.yaml`（复制或软链） | 是 | 否 | 否 | **禁止** |
| E. 让 Worker 以 Main 身份运行 | 是（隐式） | 否 | 否 | **禁止**（等于没有隔离） |

---

## 7. 是否支持为 Worker 使用独立、可撤销、权限受限的凭据？

**机制上支持**，因为 DSH 的 provider 配置是 **per-profile** 的：

- 凭据来源优先级含环境变量（§3），而环境变量是**按进程**设置的；
- `profiles/desktop`、`profiles/headless`、`profiles/web` 三套 profile 已存在；
- Worker 用 `headless` profile，与 Main 的 `desktop` profile 分离。

因此可行组合：

```
Worker 账户（独立 SID）
  └─ 独立 profile（headless）
       └─ 环境变量提供 Worker 专属 API Key（来自独立申请、可单独吊销）
            └─ 该环境变量只存在于 Worker 进程树内
```

**前提**：Worker 必须**不同账户**——否则同账户只读进程可读 Main 的明文凭据文件（已有实测结论）。

---

## 8. 若不支持/不宜用环境变量注入，推荐的安全替代方案

按优先级：

| 方案 | 机制 | 优点 | 代价 |
|---|---|---|---|
| **S1（推荐）独立账户 + 独立 key + 环境变量** | Worker 在自己的进程树里拿到自己的 key | 不复制 Main 密钥；可单独吊销；跨账户不可读 | 需为 Worker 单独申请 key（A1 后的运维项） |
| **S2 独立账户 + Worker 专属凭据文件（受保护 DACL）** | Worker profile 目录内单独 `.credentials.yaml`，仅该 SID 可读 | 文件级隔离清晰；便于轮换 | 需设计轮换与备份（属 A1/A2 范围） |
| **S3 短期令牌（token broker）** | Main 侧签发短时令牌，Worker 只持有短期凭证 | 泄露窗口最小 | 需新增组件，超出当前阶段 |
| **S4 禁止 Worker 联网** | Worker 不持任何模型凭据，模型调用全部由 Main 代理 | 攻击面最小 | 需改执行器架构（超出 A0/A1 范围） |

**对本项目的建议**：A1 落地时采用 **S1**；若 A1 后发现 key 轮换成本高，再评估 **S2**。**S4** 作为长期安全上限，需另立设计。

---

## 9. 必须写进 A1 的结论（供审批材料引用）

| 编号 | 结论 |
|---|---|
| **C-CRED-1** | DSH 凭据以**明文 YAML** 存于 `%USERPROFILE%\.dsh\.credentials.yaml`，无 DPAPI / Credential Manager / keychain 保护 |
| **C-CRED-2** | 同账户下，任何只读进程均可读取该文件；**read-only 档位不是安全边界** |
| **C-CRED-3** | DSH 接受环境变量形式的 provider 凭据，且**会向子进程继承**（已实测 `DSH_*` 注入） |
| **C-CRED-4** | 因此 Worker **必须使用独立账户**，且凭据必须是**独立申请、可单独吊销**的 key，**禁止复制 Main 密钥** |
| **C-CRED-5** | 环境变量注入只是"传递方式"，**不构成"凭据隔离"**；隔离来自账户边界与 DACL |

---

## 10. 证据与复现

| 项 | 路径 |
|---|---|
| 扫描器 | `runtime-001/impl/tools/r48-credscan.js` |
| 复现命令 | `node runtime-001/impl/tools/r48-credscan.js "F:\DeepSeek Harness\resources\app.asar"` |
| 继承实测 | 本文 §4.1（无害变量，已清理） |
| 凭据文件元数据 | 本文 §1（仅元数据与前 16 字节格式判定） |

> 本报告不含任何密钥、token、密码或可用于认证的片段。扫描器输出仅包含变量名与 API 标识符。
