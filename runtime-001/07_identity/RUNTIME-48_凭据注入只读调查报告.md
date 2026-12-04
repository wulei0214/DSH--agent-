# RUNTIME-48 凭据注入只读调查报告

**任务**：`DSH-RUNTIME-48` §三 凭据注入只读调查
**执行时间**：2026-12-04 13:32–13:45（Asia/Shanghai）
**执行身份**：`DESKTOP-V42JQB9\wu'lei`（非提权）
**性质**：**只读调查**。未读取、未打印、未复制、未导出任何密钥；未写入测试凭据；未修改认证配置；未发起模型请求。

> **修订 2026-12-04 13:55**：扫描器读取边界缺陷已修复（rev1 → rev2），扫描证据已重跑。
> 所有已计数族数值经复现**完全一致**；"是否使用 OS 密钥库"一项由"已验证不存在"**降级为 UNKNOWN / NOT VERIFIED**。详见 §11。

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

> `keychain` 的 14 次命中不足以证明存在 keychain 集成。
>
> **⚠ 本节结论已按 §11.6 修正**：`safeStorage`/DPAPI/CredMan 的零命中**只能说明字面名字未出现**，
> **不足以证明代码未使用这些 API**。该判定现记为 **UNKNOWN / NOT VERIFIED**。
> 仍然确定的是：**磁盘上的 `.credentials.yaml` 是明文 YAML**（§2.1 直接观测）。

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

---

## 11. 扫描器缺陷修复与证据重跑（2026-12-04 13:55）

### 11.1 修复的缺陷（rev1 → rev2）

rev1 的读取逻辑：

```javascript
const buf = Buffer.allocUnsafe(len + OVERLAP);
fs.readSync(fd, buf, 0, len, offset);   // 只填了 len 字节
const text = buf.toString('latin1');    // 却扫描 len + OVERLAP 字节
```

三处错误：

| # | 错误 | 后果 |
|---|---|---|
| 1 | `allocUnsafe` 分配 `len + OVERLAP` | 后 4096 字节是**未初始化内存** |
| 2 | 只 `readSync` 了 `len` 字节 | OVERLAP **从未真正读取** |
| 3 | 对整个缓冲 `toString` | **扫描了未初始化内存** |

### 11.2 rev2 的实现

```javascript
function readExact(fd, want, offset) {        // 循环读到 want 或 EOF
  const buf = Buffer.alloc(want);             // 零填充，且只申请 want
  ...
  return got === want ? buf : buf.subarray(0, got);
}

const primaryLen = Math.min(chunkSize, size - offset);
const want       = Math.min(primaryLen + overlap, size - offset);   // 不越界
const buf        = readExact(fd, want, offset);
scanChunkText(buf.toString('latin1'), primaryLen, counts);
```

- **只扫描实际读到的字节**：`buf.length` 即 `want`，且 `want ≤ size - offset`；
- **OVERLAP 真实读取**：`want` 包含 overlap，用于补全跨界标识符；
- **不重复计数**：匹配按**起始位置**归属，`if (m.index >= primaryLen) continue;`
- **返回值可核验**：`bytesRead` 与 `bytesScanned` 必须相等；
- **异常显式失败**：文件不存在、目标是目录、短读，均返回 `ok=false` + `error`，CLI 退出码 **3**，绝不输出"看似成功"的结果。

### 11.3 边界测试（13/13 PASS）

命令：

```powershell
node .\tools\r48-credscan-test.js "<evidence-dir>"
# BoundaryTests=13/13 ALL PASS   exit=0
```

| 用例 | 场景 | 断言 | 结果 |
|---|---|---|---|
| `B1` | 标识符完全在一个分块内 | 命中 1 | ✅ |
| `B2` | 标识符跨越分块边界 | 命中 **恰好 1**（不重复） | ✅ |
| `B3` | 文件小于一个分块 | 命中 1，chunks=1 | ✅ |
| `B4` | 文件长度恰好等于分块 | 命中 1，chunks=1 | ✅ |
| `B5` | 末块短于 OVERLAP（chunk 64 / overlap 4096） | 命中 1 | ✅ |
| `B6` | 空文件 | chunks=0、无命中 | ✅ |
| `B7` | 目标不存在 | `ok=false` + `ENOENT` | ✅ |
| `B7b` | 目标是目录 | `ok=false` + `target is a directory` | ✅ |
| `B8` | 未初始化尾区不参与扫描 | `bytesRead == bytesScanned`（36/36） | ✅ |
| `B8b` | 多分块同断言 | `1480 == 1480` | ✅ |
| `B9` | 跨三块不重复计数 | 命中 1 | ✅ |
| `B10` | overlap 之外不臆造 token | 各自 1 | ✅ |
| `B11` | token 位于 overlap 且属下一 primary 区 | 命中 **1**（非 2） | ✅ |

证据：`evidence/a0-r48/credscan-boundary/`

### 11.4 回归注入证明测试可捕获缺陷

两次人为注入，均被测试捕获（注入后还原，还原后 13/13 复通过）：

| 注入 | 模拟的缺陷 | 结果 |
|---|---|---|
| **A** 移除 `m.index >= primaryLen` 跳过 | 重叠区重复计数 | `B11` **FAIL**（hit=2）、`BoundaryTests=12/13`、**exit 1** |
| **B** 分配 `buf.length + overlap` 后整块扫描 | rev1 扫描未读取尾区 | `B8`/`B8b` **FAIL**（`bytesScanned=12324` vs `bytesRead=36`）、`10/12`、**exit 1** |

证据：`evidence/a0-r48/credscan-regression/`（含两份原始 transcript）

> 这说明测试验证的是**最终行为**，不是源码关键词。

### 11.5 修复前后扫描结果对比

目标：`F:\DeepSeek Harness\resources\app.asar`（209,083,008 字节，rev2 分块 25 个，耗时约 2 s）

| 标识符族 | rev1（缺陷版） | rev2（修复版） | 差异 |
|---|---|---|---|
| `env:DSH_*` distinct | 118 | **118** | 无 |
| `DSH_HOME` | 374 | **374** | 无 |
| `env:*API_KEY` distinct | 49 | **49** | 无 |
| `DEEPSEEK_API_KEY` | 140 | **140** | 无 |
| `env:*_TOKEN` distinct | 104 | **104** | 无 |
| `.credentials.yaml` | 35 | **35** | 无 |
| `keychain` | 14 | **14** | 无 |
| `apiKey` / `authorization` | 1458 / 1160 | **1458 / 1160** | 无 |
| `safeStorage` / `DPAPI` / `CredentialManager` / `keytar` | 0 | **0** | 无 |

**差异说明**：所有已计数族**数值完全一致**。

原因可解释：缺陷只影响**每个分块尾部 4096 字节**，25 个分块合计约 100 KB，占 209 MB 的 **0.048%**；且 `allocUnsafe` 的未初始化内存通常为零字节或复用内存，难以稳定产生可匹配的 ASCII 标识符。

> **但这不改变结论的性质**：rev1 的方法本身是**不成立**的（扫描了从未读取的内存，理论上可产生幻影命中或让结论不可复现）。
> rev2 修正了方法，**旧的计数结论在数值上被复现**，因此 §1–§3 的事实判断维持不变。

### 11.6 对零命中结论的重新评估（重要修正）

原 §2.2 把 `safeStorage` / `DPAPI` / `CredentialManager` / `keytar` 的**零命中**表述为"可判定本机 DSH 的凭据存储路径是文件，不是操作系统密钥库"。这个措辞**过强**，本轮修正为：

| 结论 | 修正后的表述 | 状态 |
|---|---|---|
| 用字符串扫描未见 `safeStorage`/`DPAPI`/`CredentialManager`/`keytar` 字样 | 事实 | **已验证** |
| 因此"代码中完全不使用这些 API" | 推断 | **UNKNOWN / NOT VERIFIED** |
| `.credentials.yaml` 为明文 YAML（前 16 字节实测 `version: 1\nrecord`） | 直接观测 | **已验证** |

**为什么不推断为"不存在"**：

1. 字符串扫描只能发现**字面出现**的名字；若通过原生模块（C++/N-API）调用 DPAPI，名字可能不在 JS 字符串中；
2. `app.asar` 只是应用包，`app.asar.unpacked` 与原生 `.node` 二进制未被本扫描覆盖；
3. 名字可能被压缩、拼接或动态构造。

**因此**：

> 关于"是否使用操作系统密钥库"的判定 = **UNKNOWN / NOT VERIFIED**（扫描范围不足以证明不存在）。
> 但**磁盘上的凭据文件确实是明文**，这一条不依赖上述推断，结论不变：
> **凭据文件本身没有加密保护**，同账户可读。

### 11.7 对本报告结论的影响

| 结论 | 是否变化 |
|---|---|
| C-CRED-1 凭据为明文 YAML 文件 | **不变**（直接观测） |
| C-CRED-2 同账户可读、read-only 非安全边界 | **不变** |
| C-CRED-3 支持环境变量且向子进程继承 | **不变**（实测） |
| C-CRED-4 Worker 必须独立账户 + 独立可吊销 key | **不变** |
| C-CRED-5 环境变量是传递方式而非隔离 | **不变** |
| "不使用 OS 密钥库" | **由"已验证"降级为 UNKNOWN / NOT VERIFIED** |

### 11.8 复用命令

```powershell
# 边界测试
node .\runtime-001\impl\tools\r48-credscan-test.js "F:\DSH\test_demo\runtime-001\evidence\a0-r48\credscan-boundary"

# 凭据标识符扫描
node .\runtime-001\impl\tools\r48-credscan.js "F:\DeepSeek Harness\resources\app.asar"
```

退出码：测试全通过 **0**，失败 **1**；扫描失败 **3**，成功 **0**。
---

## 12. 短读判据最终收紧（2026-12-04 14:20）

### 12.1 仍然存在的缺陷

rev2 的短读判据写成了：

```javascript
const buf = readExact(fd, want, offset);
if (buf.length < primaryLen) { throw new Error(...); }   // ← 过松
```

`want = primaryLen + overlap`（受文件尾限制）。于是 `primaryLen <= buf.length < want` 这种**部分短读**会被放行：**primary 区读到了，但 OVERLAP 没读全**，跨界标识符可能被漏检，却依然报告扫描成功。

### 12.2 修复

```javascript
const buf = readExact(fd, want, offset, options && options.readSync);
// Must be the FULL window: `primaryLen <= buf.length < want` means the overlap
// was not actually read, so a boundary identifier could be missed while still
// reporting success.
if (buf.length !== want) {
  throw new Error('short read at offset ' + offset +
                  ' (got ' + buf.length + ', want ' + want + ', primary ' + primaryLen + ')');
}
```

- 判据由 `< primaryLen` 改为 **`!== want`**；
- 任何未完整读取 `want` 的情况 → `ok=false` + 明确错误（含 `got` / `want` / `primary`）；
- CLI 走 `console.error('scan_failed=...')` → **退出码 3**。

### 12.3 新增测试

| 用例 | 场景 | 断言 | 结果 |
|---|---|---|---|
| `B12` | 注入"只返回 60 字节"的读取器（`primaryLen=16 ≤ 60 < want=80`） | `ok=false`、错误含 `short read` 与 `want 80` | ✅ |
| `B13` | 同一窗口**完整**读取 | `ok=true`、`bytesRead==bytesScanned`、chunks=7 | ✅ |
| `B14` | 跨界标识符在收紧判据后仍只计 1 次 | 命中 1 | ✅ |

`readExact` 增加可注入 `readSync` 参数（默认 `fs.readSync`），使短读可被**确定性复现**，而非依赖真实磁盘行为。

### 12.4 边界测试总表（16/16 PASS）

```powershell
node .\runtime-001\impl\tools\r48-credscan-test.js "<evidence-dir>"
# BoundaryTests=16/16 ALL PASS   exit=0
```

`B1`–`B14` 覆盖：块内 / 跨界恰好 1 次 / 小于块 / 恰好等于块 / 末块短于 overlap / 空文件 / 不存在 / 目录 / 未初始化尾区（字节计数相等）/ 多块字节计数 / 跨三块不重复 / overlap 属下一 primary 只计 1 / overlap 外不臆造 / **部分短读必须失败** / **完整读取通过** / **收紧后跨界仍计 1**。

### 12.5 三类回归注入（均被捕获）

| 注入 | 模拟缺陷 | 失败用例 | 退出码 |
|---|---|---|---|
| **A** 移除 `m.index >= primaryLen` 跳过 | 重叠区重复计数 | `B11`（hit=2） | **1** |
| **B** 分配 `len+overlap` 后整块扫描 | rev1 扫描未读尾区 | `B8`/`B8b`（`bytesScanned=12324` vs `bytesRead=36`） | **1** |
| **C** 把判据改回 `< primaryLen` | **本次缺陷**（overlap 未读却成功） | `B12`（`ok=true`、`error=""`） | **1** |

注入 C 是本轮缺陷的等价复现：**旧判据下 B12 直接 `ok=true`**，说明新测试确实能抓住"部分短读"。

还原后 16/16 复通过。transcript：`evidence/a0-r48/credscan-regression/injected-{A,B,C}-*.transcript.txt`

### 12.6 重扫结果（第二次回扫）

```
container=app.asar size=209083008 chunks=25   scan_exit=0
[env:DSH_*] 118   [env:*API_KEY] 49   [env:*_TOKEN] 104
DEEPSEEK_API_KEY x140   .credentials.yaml x35   keychain x14
```

与 §11.5 完全一致。**收紧短读判据不改变真实扫描结果**——说明 `app.asar` 的读取本身没有触发部分短读（该缺陷只在异常 I/O 下暴露）。

transcript：`evidence/a0-r48/credscan-fixed/asar-scan-fixed-r3.transcript.txt`

### 12.7 结论影响

| 项 | 变化 |
|---|---|
| §1–§3 事实判断（明文 YAML / 环境变量支持 / 子进程继承） | **不变** |
| §11.6 "是否使用 OS 密钥库" = UNKNOWN / NOT VERIFIED | **不变** |
| C-CRED-1 ~ C-CRED-5 | **不变** |

本轮属**方法学加固**：把一个"只在异常 I/O 下暴露、但会让结论不可信"的判据缺陷封死。