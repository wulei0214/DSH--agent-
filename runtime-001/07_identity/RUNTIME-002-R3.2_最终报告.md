# RUNTIME-002-R3.2 最终报告

**任务编号**：`DSH-RUNTIME-002-R3.2`
**基线（本轮实际检查版本）**：`main@3099cee`
**本轮提交 SHA**：`390830c699a1057a82b711a4478236ef058fc550`
**执行主体**：DSH Main Orchestrator（继续原根会话）
**执行时间**：2026-12-04 01:05 – 02:25（Asia/Shanghai）
**测试环境**：Windows 11 build 22631 / `DESKTOP-V42JQB9` / `wu'lei`（非提权，Medium IL）/ PS 5.1 / DSH `0.2.2-rc.5`

---

## 0. 六项状态（严格分开，不合并）

| 状态 | 结论 | 依据 |
|---|---|---|
| **`DESIGN_ACCEPTED_FOR_APPROVAL`** | **YES** | 56/56 一致性核验 PASS；四项缺陷全修 |
| **`TEST_PLAN_COMPLETE`** | **YES** | RUNTIME-22（§13 T32–T39 + §14 T-RV-01~10）+ RUNTIME-30（T-HB/T-JOB/T-REC） |
| **`CODE_FIXES_VERIFIED`** | **YES** | 脚本 21 → **56 项**，自测 56/56；自报项数 |
| **`ENVIRONMENT_VERIFIED`** | **NO** | 跨账户/ACL/DATA_ROOT 全部 NOT RUN |
| **`IMPLEMENTATION_AUTHORIZED`** | **NO** | 仅 A0 可提请；A1/A2/A3/A5/A6/A7 全 PENDING |
| **`INDEPENDENT_SEMANTIC_REVIEW`** | **BLOCKED（双重）** | ① provider 故障 ② 读取隔离需独立账户 |

---

## 1. 四项缺陷修复

### R3.2-01：A1 循环依赖 → 新增 A0

**循环**：A1 需跨账户测试，测试需 A1 建账户。

**解法**：`A0` = 1 个临时标准账户 `dsh-probe`
- **不进**任何隔离组、**无任何 ACL 授权**、**不建** DATA_ROOT
- 能验证：T-CROSS-01/02/04、T-STDIO-01/02、T-JOB-05/11、T-REC-05
- 验证后**立即删除**
- **A0 批准 ≠ A1 批准**

**四阶段顺序**：

```
阶段1 批 A0 → 阶段2 执行验证 → 阶段3 删 dsh-probe + 提请 A1 → 阶段4 批 A1 后建组与账户
```

**B-1/B-2/B-13 的前置从 A1 改为 A0** —— 这让三项高危风险**不再被 A1 阻塞**。

### R3.2-02：Reviewer 权限统一

| 位置 | 旧 | 新 |
|---|---|---|
| §3.3 表 | 根「无 ACE」 | 保持不变 |
| §3.3 实现要点 | 「…`DSH-WORKERS` `RX`、**`dsh-reviewer` `RX`**」 | **删除 `dsh-reviewer` `RX`** |

**核心原理（§3.3.1）**：

| 层 | 需要 | 本例 |
|---|---|---|
| 遍历检查 | 每级 `X` | ✅ `SeChangeNotifyPrivilege` 绕过 |
| 读内容 | 目标自身 `R` | ✅ 任务目录显式 `RX` |
| **枚举** | 根的 `FILE_LIST_DIRECTORY` | ❌ **未授予** |

→ **可达但不可枚举**，这是设计要的效果。

**授权必须带 `(OI)(CI)`**：因为任务目录是 `PROTECTED_DACL`，子文件不继承父 ACE。

**T-RV-03 的双向判定**：枚举失败 + 读文件成功 = PASS；两者都成功或都失败 = FAIL。

### R3.2-03：Job 机制③统一

- §8 旧流程（Main 建 Job → WMI 启动看门狗 → Main assign）**已废止**，理由：WMI 不支持句柄继承、Main 崩溃后归属不确定、与 §9.3 冲突
- **三命题分开**：不在进程树（VERIFIED）／不在 Main Job（VERIFIED）／**能操作 Worker 的 Job（UNVERIFIED）**
- **同账户 OpenProcess 实测**：自有进程/explorer/WMI 进程均成功，`winlogon` 拒绝（符合预期）——**仅证明同账户**
- **③-b 关键发现**：Main 用 `CreateProcessWithLogonW` 创建 Worker → **句柄归 Main**，不需 `OpenProcess` 就能 assign；看门狗同账户 → 可 `OpenJobObject` 打开命名 Job
- **机制③仍标 `UNVERIFIED`**，新增 T-JOB-05~14

### R3.2-04：项数统一

文档改为「**以脚本实际输出为准**」；脚本自报 `TOTAL=<实际>` 并写 `evidence/conformance/last-run.json`。

本轮实测：**`TOTAL=56 PASS=56 FAIL=0`**

---

## 2. 一致性核验 56 项

| 分组 | 项数 |
|---|---|
| A–J（R3） | 21 |
| K–R（R3.1 缺陷） | 12 |
| S–U（R3.1 交付物） | 6 |
| V（六状态） | 2 |
| W（A0 循环依赖） | 3 |
| X（Reviewer 最小授权） | 3 |
| Y（机制③统一） | 4 |
| Z（项数不写死） | 2 |
| AA（A0 入裁定表） | 3 |
| **合计** | **56** |

---

## 3. A0–A8 裁定（RUNTIME-34 更新）

| # | 裁定 |
|---|---|
| **A0** | **可提请批准**（1 个临时账户，无 ACL，可回滚）← **本轮唯一批准请求** |
| A1 | 暂缓（前置 A0 完成） |
| A2 | 暂缓（前置 A1 + P3） |
| A3 | 暂缓（前置 A1） |
| A4 | **已裁定：禁止读取（不得重开）** |
| A5 | 暂缓（前置 A2） |
| A6 | 暂缓（前置 A5） |
| A7 | 暂缓（前置 A0/A1） |
| A8 | **原则接受：首期 2W+1R（≠ 创建授权）** |

---

## 4. 固定不变事项（本轮未重开）

| 项 | 状态 |
|---|---|
| A4 禁止读取 | ✅ 不变 |
| A8 2W+1R 原则接受 | ✅ 不变 |
| **B-3** | **BLOCKED**（不变） |
| **B-6** 无网络隔离 | **未解决**（不变） |
| **B-9** WMI 逃逸 | **高危未解决**（不变） |
| **B-11** 心跳 | 设计已修 / 验证 NOT RUN（不变） |
| **B-13** 跨账户 Job | NOT RUN（前置改为 A0） |
| 独立语义审查 | BLOCKED（provider + 读取隔离） |

---

## 5. 零系统变更自证

```text
F:\DSH\DSH-DATA = False     dsh*账户 = 0     DSH*组 = 0
F:\ / F:\DSH / Harness / D:\ / E:\ deny = 0/0/0/0/0
DSH-* 凭据 = 0              D:\DSH* = False
F:\ SDDL 未变                scratch 已清理
```

本轮仅：只读调查、文档修订、脚本修订、同账户非破坏性测试（Job/OpenProcess 实测，子进程已 kill）。

---

## 6. 文件清单

| 文件 | 类型 |
|---|---|
| `RUNTIME-21_角色目录权限矩阵.md` | 修订（§3.3 重写 + §3.3.1/§3.3.2 + §9.4） |
| `RUNTIME-22_OS级隔离负向测试计划.md` | 修订（§14 T-RV-01~10） |
| `RUNTIME-23_权限变更与回滚审批材料.md` | 修订（§7.0 A0 + 四阶段 + 硬约束） |
| `RUNTIME-30_Worker生命周期保护与崩溃回收设计.md` | 修订（§8 废止 + §11 三命题/T-JOB） |
| `RUNTIME-34_A1-A8唯一裁定表.md` | 修订（新增 A0） |
| `RUNTIME-35_风险清单B-1至B-13.md` | 修订（B-1/B-2/B-13 前置改 A0） |
| `RUNTIME-32/33/002-R3.1/002-R3` | 修订（项数表述） |
| `README.md` | 修订（项数表述） |
| `impl/Test-R3Conformance.ps1` | 修订（56 项 + 自报 + last-run.json） |
| `RUNTIME-36_R3.2缺陷修复与一致性收敛报告.md` | **新增** |
| `RUNTIME-002-R3.2_最终报告.md` | **新增**（本文件） |

---

## 7. 独立审查材料包（14 项）

RUNTIME-20、21、22、23、24、26、30、31、32、33、34、35、36、本报告

---

## 8. 停止声明

**本轮到此停止。** 不进入账户创建、ACL 修改、DATA_ROOT 创建、凭据写入、网络规则配置或真实跨账户 Worker 实施。

**本轮唯一的批准请求：A0**（1 个临时验证账户，无任何 ACL 授权，验证后删除）。

等待负责人最终裁定。
