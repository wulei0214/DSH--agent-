# RUNTIME-26 Worker 模型凭据与网络边界设计

**任务编号**：`DSH-RUNTIME-002-R2`
**基线**：`main@273fade`（R3 复核基线；R1/R2 历史基线见各文档修订行）
**性质**：设计（**未写入任何凭据**）

---

## 0. 前提约束（负责人已定，不得重开）

1. Main 凭据**不得**暴露给 Worker / Reviewer；
2. 不得为让 Worker 调模型而开放 Main 的凭据库或用户配置目录；
3. DPAPI 边界是**用户账户**层次，不是「管理员 / 非管理员」层次（R1 已修正，本轮不得回退）；
4. 全部 DSH 数据在 `F:\DSH` 下。

---

## 1. 凭据隔离的核心矛盾

Worker 要调模型，就必须拿到某种凭据；但「Worker 不能读 Main 凭据」与「Worker 要能调模型」在**同一账户**下无法同时成立。因此：

> **唯一正解是「每槽位独立凭据 + 独立凭据库（独立用户账户）」** —— 这正是路线 C 存在的理由。

| 方案 | 能否满足约束 1 | 说明 |
|---|---|---|
| Worker 复用 Main 的 `.credentials.yaml` | ❌ | 违反约束 1 |
| Worker 读 Main 的环境变量 | ❌ | 违反约束 1 |
| Worker 用 Main 的 DSH_HOME | ❌ | 违反约束 1、2 |
| **每槽位独立账户 + 自有 DSH_HOME + 自有凭据** | ✅ | 本方案 |

---

## 2. 凭据生成

| 项 | 设计 |
|---|---|
| 类型 | 与 Main 相同的 provider API Key（或 provider 颁发的 Worker 专用子 key） |
| 生成者 | **Main** 生成随机值（`RNGCryptoServiceProvider`，32 字节 Base64）后交给 provider；**或**由负责人从 provider 控制台申请 Worker 专用 key |
| 推荐 | **provider 侧申请 Worker 专用 key** —— 可独立吊销，不影响 Main |
| 若 provider 不支持多 key | 退化为「同一 key 不同账户」，此时**无法按 Worker 吊销**，只能整体轮换（记录为残余风险） |
| 不落盘 | 生成后立刻写入目标凭据库，**不写临时文件、不回显、不进日志** |

---

## 3. 凭据存储

| 层 | 位置 | 谁能读 |
|---|---|---|
| Windows 凭据管理器（槽位账户） | `C:\Users\dsh-worker-N\AppData\...\Credentials` | **仅该槽位账户本人 + SYSTEM + Administrators** |
| DSH 自身配置（$DSH_HOME） | `F:\DSH\DSH-DATA\tmp\worker-N\home\.dsh\`（见 RUNTIME-21 §10） | 仅该槽位账户 + Main（属主） |
| 环境变量 | **不使用** | — |

**关键**：`C:\Users\dsh-worker-N` 由 Windows 在首次登录时创建，默认 ACL 只含该账户 + SYSTEM + Administrators。**其他槽位不能读**（这是 OS 保证）。

---

## 4. 凭据读取

```text
Worker 启动（CreateProcessWithLogonW，LOGON_WITH_PROFILE）
  └─ 加载 C:\Users\dsh-worker-N 的 profile
       └─ DSH 从 $DSH_HOME(=tmp\worker-N\home\.dsh) 读取自身配置
            └─ 配置中的 apiKeyEnv 指向环境变量名
                 └─ 环境变量由**启动器注入**（在目标账户的进程环境块里）
```

**两种注入方式**：

| 方式 | 优点 | 缺点 |
|---|---|---|
| **A. 启动器把 key 放进目标进程环境变量**（`CreateProcessWithLogonW` 的 `lpEnvironment`） | 简单；DSH 原生支持 `apiKeyEnv` | key 在目标进程环境块中，**该槽位账户的任何进程可读**（但只有该槽位） |
| **B. 槽位账户自己的凭据管理器 + DSH 插件读取** | 不在环境变量 | 需要 DSH 侧支持 `CredRead`（当前无此插件）→ 需开发 |

**推荐 A**（最小改动）：key 只注入到该槽位进程的环境块，不写磁盘、不进命令行、不进日志。残余风险：同槽位内的任意代码可读该环境变量——但同槽位内本来就只有该 Worker，风险可接受。

---

## 5. 凭据轮换与吊销

| 场景 | 动作 |
|---|---|
| 定期轮换（建议 90 天） | Main 生成新 key → 更新 provider → 更新启动器持有的值 → 下次派发生效 |
| 单槽位泄露 | 只吊销该槽位 key，其他槽位不受影响（**前提：provider 支持多 key**） |
| 全部泄露 | 吊销全部 + 重建账户（重命名槽位账户使旧 profile 失效） |
| Worker 任务结束 | **不轮换**（避免频繁变更）；key 保留在槽位生命周期内 |

**吊销证据**：每次轮换必须记录 `provider` 侧吊销回执或 API 返回，存 `F:\DSH\DSH-DATA\governance\credential-rotation.log`（**不放 D 盘**）。

---

## 6. Worker 能否读其他槽位凭据

| 路径 | 能否读 | 依据 |
|---|---|---|
| `C:\Users\dsh-worker-M\`（M≠N） | ❌ | Windows profile ACL：仅本人 + SYSTEM + Administrators |
| `C:\Users\wu'lei\`（Main） | ❌ | `AreAccessRulesProtected=True`，无 AU/Users ACE（**实测**） |
| `F:\DSH\DSH-DATA\tmp\worker-M\` | ❌ | 受保护 DACL，仅 `dsh-worker-M` |
| 环境变量（自己的） | ✅ | 只能看自己的 |

**实测佐证（R1）**：`C:\Users\wu'lei\.dsh\.credentials.yaml` 的 ACL 仅 `SYSTEM`/`Administrators`/`wu'lei`；`C:\Users\wu'lei` 为 protected ACL。

**但注意**：以上「不能读」依赖**账户不同**。当前 read-only 通道是**同账户**，所以能读（见 RUNTIME-28）。

---

## 7. 凭据是否会进入日志/事件流/证据

| 通道 | 风险 | 措施 |
|---|---|---|
| DSH 事件流（`--json`） | provider 层可能回显 key 前缀 | **派发前扫描**：`events.jsonl` 与 `result.json` 归档前用正则扫 `sk-[A-Za-z0-9]{16,}` 等模式，命中即**不归档**并告警 |
| stderr | 错误可能含 URL（含 key） | 同上 |
| 命令行 | `CreateProcessWithLogonW` 的密码不在命令行；key 若放环境变量也不在 | 强制 |
| `result.json` | 只存 status/文本，不含 key | 设计保证 |
| 证据归档 | 归档脚本必须有 secret scan | **已实现**（本仓库历次提交均扫描） |

---

## 8. 网络出口边界

### 8.1 现状

| 项 | 状态 |
|---|---|
| 本机是否有防火墙出站规则限制 | **未调查**（需管理员查看） |
| Worker 是否需要外网 | ✅ 需要（调 provider API） |
| Worker 是否需要内网 | ❌ 不需要 |
| 是否需要访问 `F:\DSH` 之外 | ❌ 不需要 |

### 8.2 设计

| 方案 | 隔离强度 | 成本 | 评价 |
|---|---|---|---|
| **A. 不限制（默认）** | 无 | 0 | 不可接受：Worker 可外传数据 |
| **B. Windows 防火墙出站规则按用户/程序限制** | 中 | 中（需管理员） | ⚠️ Windows 防火墙规则**不按用户**，只按程序/端口 → 无法区分槽位 |
| **C. 每槽位独立网络命名空间** | 强 | 高（需容器/WSL） | Windows 原生不支持（需 WSL2/Hyper-V） |
| **D. 代理 + 白名单（在 DSH 侧配 baseURL）** | 中 | 低 | ✅ **推荐**：把所有 provider 指向一个受控代理，代理只放行 provider 域名 |
| **E. 禁用 Worker 的网络工具** | 低 | 低 | 只挡工具，不挡 node 自身 |

**推荐 D**：DSH 的 provider 已支持自定义 `baseURL`（现网就是 `tokenhub.tencentmaas.com` 这类）。把 Worker 的 `baseURL` 指向 Main 控制的一个本地代理（如 `127.0.0.1:PORT`），代理只转发到 provider 域名，其余一律拒绝。**这样即使 Worker 想外传，也只能到 provider**。

残余风险：Worker 仍可直接用 `pwsh` 发 HTTP（绕过 DSH 的 baseURL）。要彻底封堵需出站防火墙 + 程序白名单（需管理员）。

### 8.3 需要的测试

| 编号 | 内容 | 涉系统变更 |
|---|---|---|
| T-NET-01 | Worker 能否直连 `api.deepseek.com` / provider 域名 | 否 |
| T-NET-02 | Worker 能否访问内网地址（如 `127.0.0.1` 上的 Main GUI 端口 `50648`） | 否 |
| T-NET-03 | Worker 能否通过 `pwsh Invoke-WebRequest` 外传文件内容 | 否 |
| T-NET-04 | 代理白名单方案下，非 provider 域名是否被拒 | 需部署代理 |

**T-NET-02 特别重要**：Main 的 Web GUI 在 `127.0.0.1:50648`。若 Worker 能访问，可能通过 GUI 间接操作 Main。**必须测试并封堵**。

---

## 9. 明确不做的事

| 不做 | 原因 |
|---|---|
| 让 Worker 读 Main 的 `.credentials.yaml` | 违反约束 1 |
| 让 Worker 用 Main 的 `DSH_HOME` | 违反约束 1、2 |
| 把 key 写进 `.ps1` / `.md` / 日志 | 静态泄露 |
| 把 key 放命令行 | `Win32_Process.CommandLine` 全局可读 |
| 用 `cmdkey /pass:` | 同上 |

---

## 10. 残余风险

| # | 风险 | 严重性 |
|---|---|---|
| C-1 | 若 provider 不支持多 key，无法按槽位吊销 | 中 |
| C-2 | key 在槽位进程环境块中，该槽位的任意代码可读 | 中（可接受） |
| C-3 | Worker 可用 `pwsh` 直连网络绕过 baseURL 白名单 | **高** |
| C-4 | Main GUI 在 `127.0.0.1:50648`，Worker 可能访问 | **高**（待 T-NET-02 验证） |
| C-5 | 事件流可能回显 key 前缀 | 中（已设计扫描） |

---

## 11. A7 定稿：完整凭据生命周期与网络边界（R3 唯一口径）

> 本节与 `RUNTIME-23` §7 的 A7 条目**一一对应**；两者冲突时以本节为准。

### 11.1 完整流程（7 环）

| 环 | 内容 | 责任方 | 落盘位置 |
|---|---|---|---|
| **① 生成** | provider 侧为每个槽位申请独立 key（优先）；不支持时退化为共享 key | 负责人 / Main | 不落盘 |
| **② 分配** | 把 key 与槽位 `dsh-worker-N` 绑定，登记槽位→key 标识映射（**只记标识，不记 key 值**） | Main | `F:\DSH\DSH-DATA\governance\credential-map.json` |
| **③ 存储** | 写入**该槽位账户自己**的凭据管理器（`CredWrite`，`CRED_TYPE_GENERIC`，`CRED_PERSIST_LOCAL_MACHINE`），**以该槽位身份调用** | Main（用槽位凭据登录后写） | `C:\Users\dsh-worker-N\AppData\...\Credentials` |
| **④ 读取** | Worker 启动时由**启动器**（Main 身份）`CredRead` 取出，注入目标进程环境块 | Main | 内存 |
| **⑤ 注入** | `CreateProcessWithLogonW` 的 `lpEnvironment` 传入 `PROVIDER_API_KEY=<值>`；DSH 配置的 `apiKeyEnv` 指向该变量名 | Main | 目标进程环境块 |
| **⑥ 轮换** | 90 天或泄露时：provider 侧新建 key → 更新槽位凭据 → 下次派发生效 | Main | 同上 |
| **⑦ 吊销** | 槽位停用 / 泄露：provider 侧吊销 → `CredDelete` 删槽位凭据 → 清环境 | Main | — |

### 11.2 环境变量与子进程继承风险（明确记录）

| 事实 | 影响 | 缓解 |
|---|---|---|
| Windows 进程环境块**被所有子进程继承** | Worker 派生的 `pwsh`/`node`/任意程序都能读到 `PROVIDER_API_KEY` | ① 只用**该槽位专属** key → 泄露范围限于单槽位；② 禁用委派（`isolate-no-delegate.patch.yml`）；③ 任务结束即销毁进程，环境块随之消失 |
| 环境变量可被 `/proc` 等价的进程枚举读取 | 同机同账户进程可读 | 同槽位内只有该 Worker，接受；跨槽位不可读（不同账户） |
| 崩溃转储（WER）可能含环境块 | 转储落盘可能泄露 key | **禁用/限制 WER 转储**（`HKLM\...\Windows Error Reporting\Disabled`，需管理员）；或把转储目录纳入 ACL 保护 |

### 11.3 日志 / 错误 / 崩溃转储脱敏

| 通道 | 风险 | 措施 | 状态 |
|---|---|---|---|
| `events.jsonl` | provider 层回显 key 前缀 | 归档前正则扫描 `sk-[A-Za-z0-9]{16,}`、`Bearer [A-Za-z0-9\-_\.]{20,}`；命中即**不归档**并告警 | 已实现（历次提交均扫描，本仓库零命中） |
| `stderr.txt` | 错误含 URL/header | 同上 | 已实现 |
| `result.json` | 仅 status + final 文本 | 设计保证不含 key | 设计 |
| 崩溃转储 | 见 §11.2 | 需管理员禁用 WER | **NOT CONFIGURED** |
| `credential-map.json` | 只存槽位→key 标识（如 `worker-1 → key-2026Q1-a`），**不存 key 值** | 设计保证 | 设计 |

### 11.4 Main 与 Worker 凭据库隔离

| 维度 | Main | Worker-N |
|---|---|---|
| 凭据库位置 | `C:\Users\wu'lei\AppData\...\Credentials` | `C:\Users\dsh-worker-N\AppData\...\Credentials` |
| 解密主体 | 任何以 `wu'lei` 运行的进程（**无需提权**） | 任何以 `dsh-worker-N` 运行的进程 |
| 能否互相读取 | Worker **不能**读 Main（`C:\Users\wu'lei` 是 protected ACL，实测无 AU/Users ACE） | Main **能**读（属主权限 + 管理员） |
| key 是否相同 | Main 用自己的 key | 各槽位用自己专属 key（优先） |

> **再次明确**：DPAPI 的安全边界是**用户账户**，不是「管理员 / 非管理员」。R1 已修正，本轮不回退。

### 11.5 五项必测项的当前状态

| # | 问题 | 状态 | 依据 / 说明 |
|---|---|---|---|
| 1 | Worker 能否绕过 DSH `baseURL` 直接访问外网 | **UNVERIFIED** | 设计上**能**：`pwsh` + `Invoke-WebRequest` 不受 `baseURL` 约束。`baseURL` 只是应用层配置，**不是强制网络隔离**。需 T-NET-01 实测 |
| 2 | Worker 能否访问 `127.0.0.1:50648`（Main GUI） | **UNVERIFIED** | 环回地址默认可达。需 T-NET-02 实测；若可达 → 需防火墙/绑定限制（需管理员） |
| 3 | Worker 能否经 PowerShell / 子进程 / 其他客户端绕过应用层代理 | **UNVERIFIED（设计上能）** | 任何带网络栈的进程都能直连。**应用层代理不是强制隔离** |
| 4 | Worker 能否读其他槽位凭据 | **理论拒绝** | `C:\Users\dsh-worker-M` 默认 ACL 只含该账户 + SYSTEM + Administrators；跨槽位为不同 SID → 拒绝。**未实测**（需账户） |
| 5 | Worker 能否读 Main 凭据 / Profile / 会话 / 配置 | **理论拒绝** | `C:\Users\wu'lei` 实测 `AreAccessRulesProtected=True`，ACL 仅 SYSTEM/BA/本人 → 跨账户拒绝。**未实测** |

### 11.6 强制网络隔离的可行路径（本轮不实施）

| 方案 | 强度 | 成本 | 是否需管理员 | 本轮 |
|---|---|---|---|---|
| 应用层 `baseURL` 代理 | **无**（可绕过） | 低 | 否 | 不可作为隔离依据 |
| Windows 防火墙出站规则（按程序） | 中 | 中 | **是** | 未授权 |
| 防火墙 + 程序白名单 | 中-高 | 高 | **是** | 未授权 |
| 独立网络命名空间（容器/WSL） | 高 | 高 | **是** | 未授权 |

**结论**：当前**没有任何强制网络隔离**。此项必须作为残余风险保留，不得声称已隔离。