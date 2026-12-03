# RUNTIME-002-R3.1 最终报告

**任务编号**：`DSH-RUNTIME-002-R3.1`
**基线（本轮实际检查版本）**：`main@7e82894`
**本轮提交 SHA**：`41324bba8f2a1c8a357a4f4619fce1b1180814cf`
**执行主体**：DSH Main Orchestrator（继续原根会话）
**执行时间**：2026-12-04 00:53 – 02:15（Asia/Shanghai）
**测试环境**：Windows 11 build 22631 / `DESKTOP-V42JQB9` / `wu'lei`（非提权，Medium IL）/ PS 5.1 / DSH `0.2.2-rc.5`

---

## 0. 六项状态（严格分开）

| 状态 | 结论 | 依据 |
|---|---|---|
| **`DESIGN_ACCEPTED_FOR_APPROVAL`** | **YES** | 39/39 一致性核验 PASS；R3.1 五项缺陷全修 |
| **`TEST_PLAN_COMPLETE`** | **YES** | RUNTIME-22（T32–T39）+ RUNTIME-30（T-HB-01~06）+ RUNTIME-29 总表 |
| **`CODE_FIXES_VERIFIED`** | **YES** | 核验脚本自测全 PASS（项数以脚本实际输出为准；R3.1 时为 41 项） |
| **`ENVIRONMENT_VERIFIED`** | **NO** | 跨账户/ACL/DATA_ROOT 全部 `NOT RUN` |
| **`IMPLEMENTATION_AUTHORIZED`** | **NO** | A1/A2/A3/A5/A6/A7 全 PENDING |
| **`INDEPENDENT_SEMANTIC_REVIEW`** | **BLOCKED（双重）** | ① provider 故障 ② 读取隔离需独立账户而 A1 暂缓 |

---

## 1. 五项缺陷修复（全部完成）

| 编号 | 缺陷 | 修复 | 核验 |
|---|---|---|---|
| **R3.1-01** | C-08 仍用 `(W,D)`，与 A4 冲突 | C-08 → `(F)`；§5 过期风险标删 | K1 PASS |
| **R3.1-02** | 备份路径冲突 + 时序错 | 备份根 `F:\DSH\DSH-DATA\governance\acl-backup`；新增 §3.1 时序（**P3 后备份**） | L1/L2/M1 PASS |
| **R3.1-03** | 4/5 账户残留 | 全部统一 **3 账户**；-3/4 标「未批准」 | N1/N2 PASS |
| **R3.1-04** | 心跳可被 Worker 伪造 | 迁至 `logs\heartbeat\`；新增 T-HB-01~06 | O1/O2/Q1 PASS |
| **R3.1-05** | WMI 与 Job 关系未区分 | 拆 P-A/P-B；**P-B 实测升级 VERIFIED**；机制③定稿 | P1/P2/R1 PASS |

---

## 2. 最重要的新实测：P-B（WMI 进程不在 Main 的 Job 中）

```text
main_in_job                = True
wmi_child_pid              = 32888
IsProcessInJob(wmi_child)  = True
inJob                      = False     ← 不在 Main 的 Job 中
```

**双向结论**：

| 方向 | 影响 |
|---|---|
| ✅ 对看门狗有利 | Main 强杀 → Main Job 销毁 → WMI 看门狗**不受牵连**，可存活回收 |
| ❌ 对隔离不利 | Worker 用 WMI 派生进程同样逃出 Job，`taskkill /T` 追不到 → **B-9 确认为真实缺口** |

---

## 3. 备份时序的关键洞察

**冲突**：备份放 `%USERPROFILE%`（违反 F 盘约束）vs 放 `governance\acl-backup`（P3 前不存在）。

**正解**：

```
0 只读前置检查 → 1 P3 原子创建 → 2 校验 P3 → 3 保存实施前快照 → 4 P1/P2 → 5 P4
```

备份**必须**在 P3 之后（路径依赖），**必须**在 P1/P2/P4 之前（此时 ACL 未改，快照即「实施前状态」）。

---

## 4. 一致性核验（项数以脚本实际输出为准）

| 分组 | 来源 | 项数 |
|---|---|---|
| A–J | R3 原有 | 21 |
| K–R | R3.1 新增（对应五项缺陷） | 12 |
| S–U | R3.1 新增（交付物/A 表/风险表） | 6 |
| **合计** | | **39** |

```text
> R3.1 实际运行输出：`TOTAL=41 PASS=41 FAIL=0`（后续 R3.2 扩至 51 项）
```

### 4.1 脚本自身发现并修正的真缺陷

| 项 | 发现 | 处置 |
|---|---|---|
| T1 | RUNTIME-34 用 `≠` 而脚本匹配「不等于」 | 脚本兼容两种写法（非放宽文档） |
| J1（R3 时） | 9 份文档基线未统一 | **实际修正文档** |

---

## 5. A1–A8 唯一裁定表（RUNTIME-34）

| # | 裁定 |
|---|---|
| A1 | 暂缓 |
| A2 | 暂缓 |
| A3 | 暂缓 |
| A4 | **已裁定：禁止读取（不得重开）** |
| A5 | 暂缓 |
| A6 | 暂缓 |
| A7 | 暂缓 |
| A8 | **原则接受：首期 2W + 1R = 3 账户**（**≠ 账户创建授权**） |
| 独立审查 | 选择 (b)：provider 恢复后补做 |
| 系统实施 | **未授权** |

**本轮不请求任何即时批准。**

---

## 6. 独立语义审查：双重 BLOCKED

| 阻塞 | 说明 |
|---|---|
| **① provider 故障** | R3 三次尝试全失败（`PI_AI_ERROR`/TIMEOUT，含最小提示词） |
| **② 读取隔离不可用** | 要求「Reviewer 只能获得材料包」需独立账户 → **A1 暂缓** → 即使 provider 恢复也**无法合规执行** |

**唯一合规路径**：A1 批准 → 建 `dsh-reviewer` → provider 恢复 → 以独立账户执行。

**禁止**：用同账户 read-only 冒充读取隔离（RUNTIME-28 已实测其可读全盘）。

---

## 7. 风险清单（RUNTIME-35，13 项）

| 变化 | 风险 |
|---|---|
| **BLOCKED** | B-3 |
| **未解决（确认为真实缺口）** | B-9 |
| **未解决（设计缺口）** | B-6、B-8、B-10 |
| **设计已修 / 验证未做** | B-11 |
| **PENDING** | B-4、B-5 |
| **NOT RUN** | B-1、B-2、B-7、B-13 |

**高危 7 项**：B-1、B-2、B-3、B-4、B-5、B-6、B-9
其中 **B-6（无网络隔离）与 B-9（WMI 逃逸）是设计层面未解决**，必须让负责人明确知情。

---

## 8. 零系统变更自证

```text
F:\DSH\DSH-DATA = False        dsh*账户 = 0        DSH*组 = 0
F:\ / F:\DSH / Harness / D:\ / E:\ deny = 0/0/0/0/0
DSH-* 凭据 = 0                 D:\DSH* = False
F:\ SDDL 未变                   scratch 已清理
```

本轮仅：只读调查、文档修订、脚本修订、同账户非破坏性测试（Job 归属实测，子进程已 kill）。

---

## 9. 文件清单

| 文件 | 类型 |
|---|---|
| `RUNTIME-21_角色目录权限矩阵.md` | 修订（账户规模） |
| `RUNTIME-23_权限变更与回滚审批材料.md` | 修订（C-08/备份时序/账户规模/风险） |
| `RUNTIME-24_路线C可行性结论.md` | 修订（成本估算） |
| `RUNTIME-30_Worker生命周期保护与崩溃回收设计.md` | 修订（心跳迁移/§9 P-A·P-B/§10 测试） |
| `RUNTIME-002-R3_最终收敛报告.md` | 修订（A8 表述） |
| `README.md` | 修订（槽位池/Reviewer 组） |
| `impl/Test-R3Conformance.ps1` | 修订（项数随检查项增减，以脚本为准） |
| `RUNTIME-33_R3.1缺陷修复报告.md` | **新增** |
| `RUNTIME-34_A1-A8唯一裁定表.md` | **新增** |
| `RUNTIME-35_风险清单B-1至B-13.md` | **新增** |
| `RUNTIME-002-R3.1_最终报告.md` | **新增**（本文件） |

---

## 10. 独立审查材料包（12 项）

RUNTIME-20、21、22、23、24、26、30、31、32、33、34、35

---

## 11. 停止声明

**本轮到此停止。** 不进入账户创建、ACL 修改、DATA_ROOT 创建、凭据写入、网络规则配置或真实跨账户 Worker 实施。

等待负责人对修订后材料的最终裁定。
