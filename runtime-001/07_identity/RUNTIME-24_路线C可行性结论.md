# RUNTIME-24 路线 C 可行性结论

**任务编号**：`DSH-RUNTIME-002`
**修订**：`R3`（2026-12-04，基线 `main@273fade`；R1/R2 修订见归档）
**结论日期**：2026-12-03
**基线**：`main@273fade`
**性质**：只读调查 + 设计结论；**未执行任何变更**

> **R1 修订要点**：① Reviewer 纳入 `DSH-ISOLATED`，父目录与安装目录保护不再漏角色；② `F:\` 根写入风险给出可执行方案（P4，需管理员），并查明 `D:\`、`E:\` 同样可写；③ DATA_ROOT 改为原子创建（已实测 `Directory.CreateDirectory(path, security)` 可行）；④ 槽位复用隔离与污染清理方案成型；⑤ 修正 DPAPI 安全描述。

---

## 0. 结论

> **路线 C：可行（FEASIBLE，含 3 个前置条件）**
>
> 但必须满足以下条件，否则不可宣称隔离成立：
> 1. **必须修改父目录 ACL** —— 不加 Deny 的话，任何新标准账户自动获得 `F:\DSH` 全树的 Modify。
> 2. **必须同时封堵 DSH 安装目录** —— `DeepSeek Harness.exe` 与 `app.asar` 当前对 AU 可写，构成提权通道。
> 3. **必须放弃「单一 dsh-worker 账户」方案** —— 同 SID 无法靠 DACL 区分 Worker 间权限。

**不需要放弃路线 C。**

**R1 补充的前置条件 4**：**必须封堵盘符根目录**。实测 `F:\`、`D:\`、`E:\` 三个根对 AU 均为 `0x1301bf`（含 `FILE_WRITE_DATA` / `FILE_APPEND_DATA` / `DELETE`），Worker 可在三盘根任意创建与删除。`F:\` 需管理员才能改（属主是 SYSTEM，当前用户无 `WRITE_DAC`）。

**成本**：绝大多数 ACL 变更由当前用户（属主）完成（`F:\DSH`、`F:\DeepSeek Harness`、`DSH-DATA`），建账户/组 + 改三个盘符根 ACL 需要一次性管理员操作。

---

## 1. 关键证据（全部为本轮只读实测）

### 1.1 父目录继承是真的

`F:\` 根 SDDL：

```text
O:SYG:SYD:
 (A;OICIIO;SDGXGWGR;;;AU)
 (A;;0x1301bf;;;AU)
 (A;;FA;;;SY)(A;OICIIO;GA;;;SY)
 (A;OICIIO;GA;;;BA)(A;;FA;;;BA)
 (A;;0x1200a9;;;BU)(A;OICIIO;GXGR;;;BU)
```

`SDGXGWGR` = DELETE + GENERIC_EXECUTE + GENERIC_WRITE + GENERIC_READ，`OICIIO` 表示容器与对象继承、仅继承。

**推论**：任何 AU 成员（= 任何新建标准账户）在 `F:\DSH` 及其全部子目录上获得 **Modify 含 DELETE**。

实测确认：`F:\DSH`、`F:\DSH\test_demo` 等 8 条 ACE **全部继承、0 条显式、0 条 deny**，`AreAccessRulesProtected=False`。

### 1.2 DSH 安装目录可被 AU 写（提权通道）

| 路径 | AU 权限 | 是否可写 |
|---|---|---|
| `F:\DeepSeek Harness\DeepSeek Harness.exe` | `Modify, Synchronize`（继承） | **是** |
| `F:\DeepSeek Harness\resources\app.asar` | `Modify, Synchronize`（继承） | **是** |
| deny ACE 数量 | 0 | — |

**后果**：Worker 账户可替换 DSH 可执行文件或篡改 asar → 下次 Main 启动 DSH 时以 **Main 身份**执行恶意代码。

**这是本轮最重要的发现**，上一轮（RUNTIME-01/第二阶段）未覆盖。

### 1.3 DACL 可改，SACL 不可改（与 R-AP-03 一致）

| 能力 | 当前用户 | 依据 |
|---|---|---|
| 写 DACL（含 capability SID） | ✅ | 实测成功 |
| 读/写 SACL、完整性标签 | ❌ | `SeSecurityPrivilege` 缺失 |

**对路线 C 的意义**：路线 C 只用 DACL，**不需要 SACL** → 完全绕开 R-AP-03 的障碍。

### 1.4 身份相关能力

| 能力 | 状态 |
|---|---|
| `CreateProcessWithLogonW` | ✅ advapi32 已导出 |
| `CreateRestrictedToken` | ✅ 已导出（但只减权、不改 SID，不满足要求） |
| `CreateAppContainerProfile` | ✅ userenv.dll 已导出；Win11 22631 支持 LPAC |
| `New-LocalUser` / `net localgroup` | ✅ 可用（需管理员） |
| `GetOwner`（非提权读取进程属主） | ✅ 实测可用 |
| `schtasks /query`（非提权） | ❌ 返回 `exit -1` |

### 1.5 主账户配置目录已隔离

| 路径 | ACL | Worker 可读？ |
|---|---|---|
| `C:\Users\wu'lei` | `protected=True`，仅 SYSTEM/Administrators/本人 | **否** |
| `C:\Users\wu'lei\.dsh` | 同上继承 | **否** |
| `C:\Users\wu'lei\.dsh\.credentials.yaml` | 同上 | **否** |
| `C:\Users\wu'lei\.dsh\sessions` | 同上 | **否** |

**这是好消息**：Worker 拿不到 Main 的凭据与会话日志，不需要额外处理。

---

## 2. 四个前置条件详解

### 2.1 前置条件 1：父目录 ACL

| 变更 | 是否需要管理员 | 风险 |
|---|---|---|
| `F:\DSH` 加 `DSH-ISOLATED:(OI)(CI)(F)` Deny（**含读禁止**，A4） | **不需要**（当前用户是属主） | 中 |

**为什么不需要管理员**：`F:\DSH` 的 owner 是 `wu'lei`，属主隐含 `WRITE_DAC`。

### 2.2 前置条件 2：DSH 安装目录

| 变更 | 是否需要管理员 | 风险 |
|---|---|---|
| `F:\DeepSeek Harness` 加同样的 Deny | **不需要**（属主是 `wu'lei`） | 中（配错会导致 Worker 无法启动 DSH） |

### 2.3 前置条件 3：放弃单账户方案

**必须**为每个并发 Worker 槽位建独立账户。理由（已论证）：

- 同 SID 的进程在 DACL 看来完全相同；
- 无论 cwd、HOME、Session、进程如何不同，OS 只看 SID；
- 因此 `dsh-worker` 单账户方案**从原理上无法区分 Worker A 与 Worker B**。

---

## 3. 成本估算

| 项 | 成本 | 说明 |
|---|---|---|
| 一次性管理员操作 | **~5 秒** | 建 2 组 + **首期 3 账户** + 加组（4 槽位扩容另计） |
| ACL 配置 | ~5 分钟 | 6 个目录 + 2 个父目录 + 备份 |
| 执行器改造 | ~2 小时 | `Invoke-IsolatedWorker.ps1` 增加 `CreateProcessWithLogonW` 分支 |
| 测试执行（T01–T23） | ~2–3 小时 | 23 项，含超时观察 |
| 磁盘占用 | **0.3–0.9 GB** | 首期 3 个账户 profile；4 槽位扩容为 0.5–1.5 GB（未批准） |
| 长期维护 | 低 | 槽位账户复用，不按任务创建 |

**对比路线 B（管理员宿主）**：建一个常驻高权限进程 + IPC 接口 + 白名单 + 审计 → 成本高得多，且引入长期攻击面。

---

## 4. 未解决风险（R1 更新）

| # | 风险 | 严重性 | R1 处置 |
|---|---|---|---|
| **R1** | `F:\` 根对 AU 可写（建目录/删文件） | 中 | **方案 P4/C-11**：`DSH-ISOLATED:(OI)(CI)(WD,AD,D)` Deny（**必须带继承**），需管理员；未批准则记录为残余风险 |
| **R1b** | `D:\`、`E:\` 根同样可写（实测 `0x1301bf`） | 中 | 同 P4 方案（C-12），需管理员 |
| **R2** | ~~Worker/Reviewer 仍可读 `F:\DSH`~~ | — | **已关闭**：A4 定稿为禁止读取，P1 掩码 `(F)` |
| **R3** | `C:\Windows\Temp` ACL 读取被拒（无 `READ_CONTROL`），可写性未知 | 中 | 列入 T23/T26 实测 |
| **R4** | `F:\Claude\temp` 等共享目录 `AU=Modify` | 中 | 记录为非预期可写位置；不处理 |
| **R5** | `CreateProcessWithLogonW` 非提权能否成功**未实测** | 中 | 实施第一步验证 |
| **R6** | **Main 进程被攻破 → 可读全部槽位凭据** | **高** | DPAPI 按用户隔离，同用户进程可读；无法用 DACL 消除。建议季度轮换 |
| **R7** | AppContainer 内能否运行 DSH | 低 | 不在本轮路线 |
| **R8** | 账户 profile 磁盘占用 0.5–1.5 GB | 低 | 已知 |
| **R9** | 槽位复用残留 | 低 | 已给方案（每任务 `DSH_HOME` + 清空 `tmp\worker-N` + 槽位锁），待 T29/T30 验证 |

| # | 风险 | 严重性 | 处置 |
|---|---|---|---|
| **R1** | **`F:\` 根对 AU 可写**（建目录/删文件），Worker 可在 F 盘根任意位置创建目录 | 中 | 建议接受并记录；改造根 ACL 风险高（须管理员，影响全盘） |
| **R2** | Worker 仍可**读** `F:\DSH` 下的治理材料（Deny 只挡 W/D） | 中 | 需负责人裁定「只读」还是「完全不可见」 |
| **R3** | `C:\Windows\Temp` ACL 读取被拒（非提权），Worker 是否可写**未验证** | 中 | 列入 T23 补测 |
| **R4** | 其他盘符（`D:`、`E:`）根权限未调查 | 中 | 本轮范围外；建议下次补 |
| **R5** | `CreateProcessWithLogonW` 在非提权下能否成功**未实测** | 中 | 列入实施第一步验证 |
| **R6** | AppContainer 内能否运行 DSH（Electron + asar）**未验证** | 低 | 不在本轮路线内 |
| **R7** | 账户 profile 首次登录创建，约 100–300 MB/账户 | 低 | 已知副作用 |
| **R8** | 凭据传递方式未定（`cmdkey` 会暴露命令行 vs `CredWrite` 需 P/Invoke） | 中 | 审批项 A6 |
| **R9** | 槽位账户复用时，上一任务 profile 中可能残留临时文件 | 低 | 每任务清理 profile 的 `Temp`，或用独立 `tmp` |

---

## 5. 是否需要改 `F:\DSH` 父目录权限

**必须改。** 这是本结论的核心判断。

| 不改的后果 | 说明 |
|---|---|
| Worker 可写 `F:\DSH\test_demo` | 治理材料与证据可被篡改 |
| Worker 可写 `F:\DSH\agent-pipeline` 等 | 其他项目可被破坏 |
| Worker 可在 `F:\DSH` 下建目录 | 不受控写入 |

**最小改法**：一条 Deny ACE（`DSH-ISOLATED:(OI)(CI)(F)`，含读禁止）。
**不需要**重写整个 ACL，**不需要**移除 AU 继承，**不需要**管理员。

---

## 6. 是否放弃路线 C

**不放弃。** 理由：

| 对比 | 路线 C（独立账户） | 路线 B（管理员宿主） |
|---|---|---|
| 是否需要常驻高权限进程 | **否** | **是** |
| 隔离强度 | **账户级（更强）** | 沙箱级 |
| 一次性管理员操作 | 建账户/组（~10 s） | 建宿主 + 服务（复杂度高） |
| 长期攻击面 | 低（无额外常驻进程） | **高**（宿主是常驻高权限） |
| 与 R-AP-03 障碍的关系 | **无关**（只用 DACL） | 需 SACL（本机不可行？宿主以管理员运行则可行） |
| 实现成本 | 中 | 高 |

**路线 C 在「无常驻高权限进程」这一点上明显优于路线 B**，符合负责人「能用一次性、可审计、可回滚的权限配置解决的问题，不优先建设长期高权限服务」的原则。

---

## 7. ENV-G1 现状（R1 更新）

| 项 | 状态 |
|---|---|
| 只读通道 | **PASS（已有证据，2026-12-03 结论）** |
| 可写通道 | **BLOCKED**（设计完成，未实施、未测试） |
| ENV-G1 整体 | **PARTIAL**（维持不变） |

**升级条件（R1 修订，共 12 项，全部满足才可考虑）**：

1. Worker A/B 使用**可区分的真实 Windows 身份**（SID 不同）；
2. A 能写自己工作区、不能读/写 B 的；
3. Worker **与 Reviewer** 均不能写 Main 项目目录、治理数据、正式证据；
4. Reviewer 能读**仅被指定**的待审交付物，不能读其他任务目录；
5. Reviewer 不能改/删/重命名/覆盖任何交付物；
6. Reviewer 不能自行写正式证据归档（结论走 stdout）；
7. `F:\DSH` 父目录及现有子目录**没有可绕过的继承权限**；
8. **`F:\`（及 `D:\`、`E:\`）盘符根不可被 Worker 创建/删除对象**，或该残余风险被负责人书面接受；
9. 绝对路径、相对路径、子进程、`pwsh`、.NET、原生 API、reparse point 全部拒绝；
10. Main 正常工作不受破坏；
11. 超时/取消/进程树回收不造成边界失效；
12. 配置、测试、回滚均有可复核证据。

**本轮只完成设计，不构成任何一项。**

| 项 | 状态 |
|---|---|
| 只读通道 | **PASS（已有证据，2026-12-03 结论）** |
| 可写通道 | **BLOCKED**（本次设计完成，未实施、未测试） |
| ENV-G1 整体 | **PARTIAL**（维持不变） |

**升级条件**（只有全部满足才能考虑）：

1. Worker A/B 使用可区分的真实 Windows 身份（SID 不同）；
2. A 能写自己工作区、不能读/写 B 的；
3. Worker 不能写 Main 项目目录、治理数据、正式证据；
4. Reviewer 能读待审交付物、不能改/删/重命名/覆盖；
5. Reviewer 不能自行写正式证据归档；
6. `F:\DSH` 父目录及现有子目录无可绕过继承；
7. 绝对路径、相对路径、子进程、pwsh、.NET、原生 API、reparse point 全部拒绝；
8. Main 正常工作不受破坏；
9. 超时/取消/进程树回收不造成边界失效；
10. 配置、测试、回滚均有可复核证据。

**本轮只完成设计，不构成任何一项。**

---

## 8. 下一步

1. 负责人裁定 RUNTIME-23 §7 的 A1–A7。
2. 批准后按 RUNTIME-22 §7 的顺序执行。
3. 执行完毕由负责人独立审查，再决定 ENV-G1 是否升级。

**本轮到此停止。不创建账户、不修改 ACL、不创建 DATA_ROOT、不执行可写 Worker 测试。**
