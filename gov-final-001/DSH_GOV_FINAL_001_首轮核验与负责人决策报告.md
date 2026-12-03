# DSH_GOV_FINAL_001 首轮核验与负责人决策报告

**任务编号**：`DSH-GOV-FINAL-001`
**报告性质**：第一批（P0 + P1 + 环境只读调查）阶段报告，供项目负责人决策
**执行主体**：DSH Main Orchestrator（本会话根 Agent）
**执行时间**：2026-12-03 17:08 – 18:10（Asia/Shanghai）
**规范基线**：GitHub `wulei0214/DSH--agent-`，`main`，HEAD `61d7a1aff0d9590155be40cbae0554469b4161ed`
**本报告位置说明**：`DATA_ROOT` 尚未获批（APPROVAL-03 PENDING），本报告与配套证据只写入工作区 `F:\DSH\test_demo\gov-final-001\`，**未创建任何正式 DATA_ROOT / governance / evidence 目录**，也未自称正式归档。
**交付形式说明**：按任务书 16.2，首轮只提交这一份合并报告；任务书 4.3/5.6 列出的 P0/P1 分册（`P0_规范基线身份核验报告.md` 等）待 DATA_ROOT 获批后，再按第 15 章目录结构拆分归档，本轮不冒充已归档。

---

## 0. 结论摘要

| 项目 | 状态 | 一句话依据 |
|---|---|---|
| P0 规范基线身份（G0） | **PASS** | 远端与本地 R3 文件逐字节一致，SHA256 = 任务书基线值；提交链完整；勘误未改正文 |
| P1 R3 增量复核（R3-01 / R3-02） | **PASS** | G.6 语义与 §5.3.1/5.3.2/5.3.4/G11/阶段 B/§18/附录 A 一致；W1–W3 十二处表述一致 |
| P1 A/B/C 历史抽样证据 | **有原始返回，但关闭证据不完整** | 三份原始返回已从会话日志中逐字恢复；20 条发现中 5 条无处置记录，其中 4 条仍原样留在 R3 正文（2 条阻断、2 条登记为 FOLLOW_UP） |
| P1 文本冻结 | **FAIL（未达 `SPEC_ACCEPTED`）** | §5.3.2 拓扑“默认”冲突与 §3.9.3 第 5 点“独立复核”未定义，均未关闭 |
| D1 正式发布 | **PENDING（本轮不提交审批）** | P1 未通过，按任务书 6.1 不具备提交条件 |
| G1 权限隔离 | **FAIL** | 当前会话 `danger-full-access` + `approval=never`，无经验证的 OS/ACL 隔离 |
| G2 DATA_ROOT | **BLOCKED** | 负责人未批准路径；无 `governance/evidence/worktrees` 结构 |
| G3 Git / Worktree | **BLOCKED** | 工作区不是 Git 仓库；`create_worktree` 工具未注册；bundle 未启用 |
| `ENV_READONLY_GO` | **NOT GRANTED** | G1 FAIL，只读准入亦不成立 |
| `ENV_WRITE_GO` | **NO-GO** | G1/G2/G3 均未通过 |
| 受控试运行（P5） | **不允许启动** | 前置门禁未满足 |

**一句话总结**：规范文件本身可以证明是 R3、没有被勘误改坏（G0 通过），R3 这一轮的增量修改也自洽；但“R3 是否已冻结”这个问题的答案是**否**——历史抽样里有 2 条真实文本缺陷一直没关，另有 3 条没有任何处置记录，因此不能标 `SPEC_ACCEPTED`，D1 也不能进入审批。

---

## 1. P0 规范基线身份核验（G0）

### 1.1 远端状态

| 检查项 | 实测 | 期望 | 结论 |
|---|---|---|---|
| 默认分支 | `main` | `main` | PASS |
| 远端 HEAD | `61d7a1aff0d9590155be40cbae0554469b4161ed` | `61d7a1a` | PASS |
| 分支/标签 | 仅 `refs/heads/main`；无 tag | 无额外规范修订 | PASS |
| 提交总数 | 4（`76b68b` → `824979d` → `500251a` → `61d7a1a`） | 链清晰 | PASS |
| `61d7a1a` 在历史中 | 是，且为 HEAD | 是 | PASS |
| `500251a` 为 `61d7a1a` 祖先 | 是 | 是 | PASS |

`git ls-remote` 与 GitHub API 两个独立通道结果一致；fresh clone 的 `git log` 与远端一致。

### 1.2 R3 文件字节身份

路径：`gov-fix/V1.3.3-R3/DSH_多智能体研发协作治理规范_V1_3_3.md`

| 项目 | 任务书基线 | 实测（fresh clone） | 本地工作区副本 | 结论 |
|---|---|---|---|---|
| 字节数 | 204,761 | 204,761 | 204,761 | PASS |
| UTF-8 逻辑行（ReadAllLines） | 2,334 | 2,334 | 2,334 | PASS |
| 原始 LF 数 | 2,334 | 2,334 | 2,334 | PASS |
| CRLF | 0 | 0（CR 字节数 0） | 0 | PASS |
| BOM | 无 | 无（首 3 字节 `23 20 44`） | 无 | PASS |
| 文件末尾换行 | 有 | 有（末 4 字节 `89 2A 2A 0A`） | 有 | PASS |
| U+FFFD 替换符 | 0 | 0 | 0 | PASS |
| SHA256 | `C3F249944B12F90A3A7FDE96B51135601E83811771DDE01A515073032F56C671` | 完全一致 | 完全一致 | PASS |
| Git Blob SHA | `164d5aabfab5b1e2c310a2e1d4521b857d632a61` | 一致 | — | PASS |

本地副本与 fresh clone **逐字节相同**（长度、SHA256、逐字节比较三项均一致），说明本地交付包没有在推送后被改写。

### 1.3 提交链与勘误范围

| 检查项 | 实测 | 结论 |
|---|---|---|
| `500251a` 与 `61d7a1a` 中 R3 正文 Blob | 均为 `164d5aab…`，`git diff 500251a 61d7a1a -- R3正文` 为空 | PASS（正文未被勘误修改） |
| 勘误提交改动文件 | 4 个：`04_Main独立复核报告.md`（+3/−3）、`05_未解决事项清单.md`（+2/−2）、`README.md`（+8/−1）、新增 `POST_commit勘误.diff`（+71/−0） | PASS（仅记录层） |
| 勘误提交是否含规范正文 | 否 | PASS |
| 历史版本保护 | V1.3.2 仍 `F777444C…E9C2`；R1 仍 `48DB34F9…960B2E`；R2 仍 `8194167D…B29F4` | PASS |

### 1.4 README、04、05 三份交付记录一致性

| 记录 | 版本 | 提交号 | 状态 | 哈希 |
|---|---|---|---|---|
| 根 `README.md` | V1.3.3 R3 | **未记录任何提交号** | `SUBMITTED` | `C3F24994…C671` |
| `04_Main独立复核报告.md` | R3 | `500251a` | `SUBMITTED` | `C3F24994…C671` |
| `05_未解决事项清单.md` | R3 | `500251a` | D1 待批 | `C3F24994…C671` |
| `gov-fix/V1.3.3-R3/README.md` | R3 | `500251a` | `SUBMITTED` | `C3F24994…C671` |

三份 R3 记录互相一致，均未把 `SUBMITTED` 改为 `SPEC_ACCEPTED` 或“已发布”。

**发现的记录层小问题（不构成 G0 阻断）**：

1. 根 `README.md` 完全没有记录 R3 交付提交号，状态与哈希虽对，但无法从根 README 独立定位到具体提交。
2. R3 的三份记录只引用 `500251a`，**没有任何一处记录勘误提交 `61d7a1a` 的 SHA**（全仓库检索 `61d7a1a` 命中 0）。当前 HEAD 已是 `61d7a1a`，记录与实际 HEAD 之间存在一个“仅记录层提交”的差。建议在 P2 版本登记时补记勘误提交号，避免后续 G0 引用时误判 HEAD。

**G0 结论：PASS。** 文件路径、版本、字节、哈希、行数、BOM、换行、提交链、勘误范围全部满足任务书 4.2 验收标准。

---

## 2. P1 A/B/C 历史抽样证据核验

### 2.1 证据可得性：原始返回存在，但不在仓库内

任务书 5.2 要求收集 A/B/C 抽样原始返回。实际清点结果：

| 证据 | 仓库内 | 实测位置 | 结论 |
|---|---|---|---|
| A/B/C 原始返回 | **无独立文件** | DSH 会话日志（zstd 多帧） | 可恢复、可逐字核对 |
| R1 缺陷记录与修订对照 | 有 | `gov-fix/V1.3.2-R1/01–05` | 完整 |
| R2 修订记录 | 有 | `gov-fix/V1.3.3-R2/01–05` | 完整 |
| R3 修订与复核记录 | 有 | `gov-fix/V1.3.3-R3/01–05` | 完整 |

**原始返回的会话身份（已逐字恢复）**：

| 抽样 | Session ID | 创建时间（UTC） | Preset | 实际模型 | 工具调用数 | 返回字数 |
|---|---|---|---|---|---|---|
| A | `session-87c7aee3-825c-4576-9d66-c8b425ba91f0` | 2026-12-03T07:48:24Z | standard | `deepseek-account/deepseek-flash` | **0** | 1,228 |
| B | `session-5d8e057f-a3d9-483e-a199-b589df6890c5` | 2026-12-03T07:49:39Z | standard | `deepseek-account/deepseek-flash` | **0** | 1,258 |
| C | `session-b1fa3b6a-22a1-4570-96cf-91046564cc71` | 2026-12-03T07:49:50Z | standard | `deepseek-account/deepseek-flash` | **0** | 1,417 |

**证据质量保留项（必须记录，不能省略）**：

1. 三个抽样会话**不是 clean-room**。它们收到了工作区记忆、`~/.agents/AGENTS.md`、技能目录与当日日志摘要，而附录 M.3 要求“只收到任务编号、抽样字母、摘录原文和 M.4 返回格式”。这不符合 M.3 的隔离要求，属于抽样方法偏差；但三会话工具调用均为 0，且返回内容只围绕摘录，未见引用其他章节或历史评审结论。
2. 三会话运行时权限为 `danger-full-access` / `approval=never`（会话事件 seq 3–6 切换）。因工具调用为 0，未产生实际写入；但“在非只读权限下做只读审查”本身与 §3.9 的受控只读要求不符。
3. 抽样执行时间（15:48–15:50）早于 R1 修订（16:12），因此 **A/B/C 审查对象是 V1.3.2 原文，不是 R3**。它们只能作为“R1/R2/R3 需要关闭哪些缺陷”的输入，不能作为 R3 的直接验收证据。
4. 三份原始返回**没有归档为文件**，只存在于会话日志。若不做本报告的摘录，后续无法在 DATA_ROOT 之外复核。

### 2.2 A/B/C 发现与 R1/R2/R3 关闭情况的逐条对照

抽样共提出 **20 条**发现（A 7、B 7、C 6），R1 修复记录为 **14 项**（A01–A04、B01–B04、C01–C06）。逐条映射如下（“位置”均为 R3 行号）：

| 编号 | 抽样发现（摘要） | R1/R2 处置 | R3 现状 | 判定 |
|---|---|---|---|---|
| A① | §3.9 只读允许清单与 §3.9.3/3.9.4 要求写证据冲突 | A01 新增写入边界分层表，明确治理证据写入属核验记录例外 | L207–215 表格与例外说明均在 | **已关闭** |
| A② | “受控只读探测”与“写入型负向探针”性质冲突 | A01/A02 明确无 L1 时不得做写入型探针，只能 `NOT TESTED` | L215、L250 | **已关闭** |
| A③ | 探针清单缺别名/嵌套/动态注册，但判定要求覆盖 | A02 补齐清单 | L236、L245–246 | **已关闭** |
| A④ | “由 Main/安全 Reviewer 独立复核”未定义“独立”，且构成循环 | **无处置记录** | L248 原文未改；“独立”与“安全 Reviewer”均未定义；§3.9.2 又禁止 Reviewer 派发 | **未关闭（TEXT_DEFECT）** |
| A⑤ | §8.7.1 失败进 `REJECTED` 或 `BLOCKED` 无区分规则 | A03 新增状态分流规则 | L724–729 | **已关闭** |
| A⑥ | §8.7.2 “integrity/SHA256 或 commit SHA”二选一，与 G8 并列要求冲突 | A04 按来源分别记录、并存均记录 | L733–734、G8 L1474 | **已关闭** |
| A⑦ | 摘录内未定义 G1/G3、`_verify` 位置、负责人授权主体与批准载体 | 无处置记录 | G1/G3 在 §16.4；`_verify` 在 §13.2 L1168；负责人定义在 §0.4 L61 | **不认定为缺陷（抽样摘录边界造成）**；但“批准载体”确无定义，登记为 FOLLOW_UP |
| B① | §5.3.2 星型标“（默认）”、混合拓扑又标“默认适用：大多数跨模块研发批次”，重叠时无优先级规则 | **无处置记录** | L388 与 L390 **原样并存**，无优先级规则；G11 仍要求记录并校验拓扑 | **未关闭（TEXT_DEFECT）** |
| B② | §5.3.1 “不拆分”与“委派一个 Worker”并存，`NO` 能否单 Worker 委派不明 | B01 拆出 `orchestration_mode`；R2-01 给出组合规则；R3-01 修正 G.6 | L357、L365–378、L1876 | **已关闭** |
| B③ | “并发数不超过 3.8”章节号与数值同形 | B02 改为 `§3.8`，并同步 5 处同类 | L404 | **已关闭** |
| B④ | §5.3.4 要求记录“预期节省的时间/上下文及其不确定性”，§5.3.1 又禁止编造固定门槛；无基线时怎么填未定 | **无处置记录** | L413 仍要求该字段；L382 仍禁止编造固定门槛；未给“无基线”填写规则 | **未关闭（歧义，偏 FOLLOW_UP）** |
| B⑤ | `HUMAN_REVIEW` 被列为路由档位，但强制要求 provider/model 等字段，人工任务无豁免 | B03 明确其为人工审批路径，字段标 `N/A` | L765–767、L773 | **已关闭** |
| B⑥ | fallback 必然造成“声明≠实际”，与“不一致即 MISMATCH 并暂停”冲突 | B04 新增 `ROUTE_FALLBACK_APPROVED` 独立状态 | L781–783、G10 L1476 | **已关闭** |
| B⑦ | §10.2 台账字段两处口径不一（“启动/结束运行时事件”vs“turn/start 与 turn/end 时间”；“版本/commit/hash”vs“preset/guard 版本”），未说明同列还是多列 | B04 仅同步了路由状态字段，未处理这两处口径 | L950 字段清单与 L952 正文清单仍并存 | **未关闭（冗余/歧义，偏 FOLLOW_UP）** |
| C① | 终态定义使 `ACCEPTED` 成非终态，可经 `BLOCKED→READY→RUNNING` 绕开“已验收不得重开” | C01 收窄为“任意未验收非终态”，ACCEPTED 出边仅 MERGED/ROLLED_BACK | L916–917、L924、L927 | **已关闭** |
| C② | `PARTIAL` 要求退回整改，但无 `SUBMITTED→REWORK` 合法边 | C02 固定 `PARTIAL→SUBMITTED→VERIFYING`，由 Main 决定 | L934、L938 | **已关闭** |
| C③ | `PROTOCOL_ERROR` 二选一无判据；`RUNNING→FAILED` 触发条件未覆盖协议失败 | C03 拆行并统一落 `FAILED`，保留原始回合 | L908、L912、L942 | **已关闭** |
| C④ | §11.3.1 冒号清单既可读作“以下任务”定义，也可读作“建议使用”的宾语 | C04 改为独立列表 + 明确“其他 L2 任务建议” | L1039–1048 | **已关闭** |
| C⑤ | 风险接受主体标准缺失，“重大风险”无判定标准 | C05 定义四种 disposition 与 S1/S2 权限 | L1060–1064 | **已关闭** |
| C⑥ | G12 “未关闭”未映射到 disposition 枚举 | C06 按 FIX_REQUIRED/OPEN/NOT_A_BUG/ACCEPTED_RISK 映射 | L1478 | **已关闭** |

**统计**：20 条抽样发现中，15 条有明确修复并已在 R3 复核到位（由 R1 的 14 项修复覆盖，其中 A02 同时覆盖 A②/A③）；**5 条没有任何处置记录**（A④、B①、B④、B⑦，以及属抽样边界的 A⑦）。其中 **4 条仍原样留在 R3 正文**（A④、B①、B④、B⑦）；A④ 与 B① 构成阻断性 `TEXT_DEFECT`，B④、B⑦ 判为 FOLLOW_UP 级别的歧义/冗余。

这一点直接冲击 P1 冻结条件“所有 R1/R2 `TEXT_DEFECT` 均已关闭”：R1 报告写“14 项定点缺陷全部有明确处理结论，无未采纳项”——这 14 项确实都关了，但**抽样总共提出 20 条**，剩下 5 条从未进入任何缺陷清单，也没有“不采纳/属设计偏好”的书面记录。按任务书 5.2，证据缺失不得推定通过，必须列为 `NOT VERIFIED`。

### 2.3 未关闭项的具体文本证据

**B①（§5.3.2，TEXT_DEFECT，阻断冻结）**

- L388：`| **中心辐射 / 星型（默认）** | … | 常规批次… |`
- L390：`| **混合拓扑** | … | 大多数跨模块研发批次 | … |`

两行都宣称“默认”，列头为“默认适用”，没有优先级规则。对一个“跨模块研发批次”，执行者无法判断默认拓扑到底是星型还是混合。G11 又要求“实际拓扑与计划一致”，计划阶段即无法唯一确定。

**为什么附录 G.6 的“默认优先 `STAR`”不能消解这条**：G.6 属“给项目负责人看的大白话说明（帮助理解，不替代正文）”，其自身定位就不构成规范条款；且 §5.3.2 表格仍把“大多数跨模块研发批次”放在 HYBRID 的“默认适用”列。正文层面没有给出“两者重叠时谁优先”的规则，抽样 B 也因此把它标为 `TEXT_DEFECT`。这是抽样 B ① 的原样复现，不是本轮新发现。

**A④（§3.9.3 第 5 点，TEXT_DEFECT，阻断冻结）**

- L248：`由 Main/安全 Reviewer 独立复核事件链…`
- “独立”未定义；“安全 Reviewer”不是 §3 定义的角色（§3 只有 Main / Architecture / Development / Testing / Reviewer / Documentation / Integration）。
- 同一节第 2–4 点把“发起探针”和“复核事件链”分开，但没规定谁有资格复核、独立性如何判定。
- §3.9.2 又规定 Reviewer 默认禁止“任务派发/二级委派”，与“安全 Reviewer”这一角色的可执行性存在张力。

**B④ / B⑦（歧义，建议 FOLLOW_UP，不单独阻断）**

- B④：L413 要求“预期节省的时间/上下文及其不确定性”，L382 禁止“在尚无数据时…编造固定 token 百分比或时长门槛”。执行者可写“无基线，未量化”，因此不构成不可执行，但规范未给填写规则。
- B⑦：L950 一处字段清单、L952 又一段“还必须记录”，两处字段名不完全对齐；可同时记录，不构成矛盾，属冗余。

**A⑦（不认定为缺陷）**：G1/G3 定义在 §16.4，`_verify` 在 §13.2，负责人在 §0.4；抽样会话只拿到摘录，因此“摘录内未定义”是抽样边界，不是正文缺陷。但“负责人批准的书面载体”确实全篇未定义，登记为 FOLLOW_UP。

---

## 3. R3 增量定向复核（R3-01 / R3-02）

### 3.1 R3-01：G.6 的 `NO_SPLIT` / `SPLIT` / `SINGLE_WORKER` / `MULTI_AGENT` / `SERIAL` 语义

| 位置（R3） | 表述 | 一致性 |
|---|---|---|
| 附录 G.6 L1876 | 原子任务走 `NO_SPLIT + MAIN_ONLY` 或 `NO_SPLIT + SINGLE_WORKER`，两种情况均不使用 `SERIAL`；有依赖的多任务才用 `SPLIT + MULTI_AGENT + SERIAL`（≥2 Worker、逐项放行） | 基准 |
| §5.3.1 组合表 L371–378 | `NO_SPLIT+MAIN_ONLY`、`NO_SPLIT+SINGLE_WORKER`、`SPLIT+MULTI_AGENT`（≥2）合法；其余三种禁止 | 一致 |
| §5.3.1 两维度定义 L363–367 | `SERIAL` 只描述 `SPLIT` 批次内部多任务排序，不等于单 Worker 完成一个完整任务 | 一致 |
| §5.3.2 串行行 L389 | 明确“仅描述多个任务之间的排序” | 一致 |
| §5.3.4 L413 | 记录 `task_split`/`orchestration_mode`/Worker 数/拓扑（仅 `SPLIT`） | 一致 |
| G11 L1477 | 校验组合规则，非法组合示例正确 | 一致 |
| 阶段 B L1268 | 计划阶段即记录两维度，拓扑仅 `SPLIT` | 一致 |
| §18 模板 L1528–1530 | 任务拆分 / 编排模式 / 实际拓扑（`NO_SPLIT` 填“不适用”） | 一致 |
| 附录 A L1633 | 先定拆分与执行模式，`SPLIT` 批次再选拓扑 | 一致 |

全文检索：`串行派给单个 Worker` = **0**；未发现 `SERIAL` 与 `SINGLE_WORKER` 的混用残留。

**R3-01 结论：PASS。** 本轮修正点本身正确，且与 9 处引用条款一致。

### 3.2 R3-02：W1 / W2 / W3 写入范围、Reviewer 权限与证据归档责任

| 位置（R3） | 表述 | 一致性 |
|---|---|---|
| §2.2 L107 | 复跑日志与只读准入探针证据只写 W3 | 一致 |
| §2.2.1 W3 L113 | W3 = 统一归档的验证类证据（复跑日志、探针记录、拒绝事件链、快照与 Hash、副作用检查） | 权威定义 |
| §2.2.1 L117 | W2 仅正式审查报告、W3 仅验证证据；Reviewer 提供记录、Main 复核归档、Reviewer 无 W3 写入权；W1–W3 均不构成业务写入授权 | 一致 |
| §3.9 Reviewer 行 L211 | 探测结果交 Main 复核后归档 W3，Reviewer 不直接写入 | 一致 |
| §3.9 Main 行 L212 | W2/W3 分别标注“正式审查报告”/“验证证据” | 一致 |
| §3.9.3 第 5 条 L248 | 归档含快照/Hash/副作用检查；Reviewer 提供、Main 归档、无 W3 写入权 | 一致 |
| §3.9.4 Main 行 L256 | 仍为 W1–W3 三项，未新增 | 一致 |
| §11.3.3 L1074 | 审查报告归 W2；探针/拒绝链/快照归 W3，不得混用 | 一致 |
| §13.2 目录树 L1165 | W3 注释含复跑日志、探针、拒绝链、快照 | 一致 |
| §13.2 目录注 L1174 | W2 仅正式报告、W3 仅验证证据，不得混用 | 一致 |
| G2 L1468 | Main 写入范围与 W1–W3 一致 | 一致 |
| G9 L1475 | 拒绝事件链、日志、快照归档 W3 且可复核 | 一致 |

**交叉核对结论**：

- **W3 没有被错误解释为业务代码写入权限**。L115 的只读清单未变；L117 明确 W1–W3 不构成业务源码/测试数据/生产数据写入授权；§3.9.4 仍写“不得写业务文件”。G2/G9/G11 三行均未把 W3 当业务写权限。
- **§10 与 §11 无冲突**。状态机 `ACCEPTED` 出边仅 `MERGED`/`ROLLED_BACK`；`PARTIAL` 路径唯一；`PROTOCOL_ERROR` 唯一落 `FAILED`；§11.4 验收条件与 §10.1 映射一致。
- **R3 增量未引入新的跨章节矛盾。**

### 3.3 对 R3 自带复核报告的两点证据质量提示（不改变结论）

1. `02_跨章节一致性检查报告.md` 把 G11 标为 L1475，实际 L1475 是 G9 行，G11 在 L1477；把 §18 模板标为 L1526–1528，实际对应 L1528–1530。属**行号漂移**（R3 比 R2 多 2 行），内容锚点仍能对上，不影响结论，但报告行号不应直接作为复核依据。
2. `04_Main独立复核报告.md` 的“G2 L1468、G9 L1475”与实测一致。
3. **独立性口径**：R3 的 04/02 两份复核报告均由 Main 自己出具（Main 未参与正文写入），属规范 §11.3 意义上的“Main 独立验收”，**不是第三方独立 Reviewer 复核**。任务书 5.2 要求收集“R3-01、R3-02 独立复核结论”，本报告只能确认“Main 独立复核”这一点；若负责人要求第三方独立复核，需另派 Reviewer（属新增任务，本轮未做）。

### 3.4 范围外观察（不纳入本轮判定，仅登记）

复核 §16.4 时顺带看到一处**与本轮 R3 修改无关**的用词不一致：G5 行（L1471）写“标为 `NOT PASSED`”，而 §16.4/M.6 与任务书允许的状态集是 `PASS` / `PASS WITH RESERVATIONS` / `FAIL` / `BLOCKED` / `NOT TESTED` / `NOT APPLICABLE`，其中没有 `NOT PASSED`。该处不在本轮指定的复核范围（R3-01/R3-02、G2/G9/G11、§10/§11）内，**不作为冻结阻断项**，也不要求本轮修改；是否并入后续补丁由负责人在 D5 中一并决定。

### 3.5 增量复核结论

**R3-01 与 R3-02 本身 PASS；但它们只覆盖 R3 自己改的两处，不能替代对历史抽样关闭情况的核验。** 也就是说：R3 这一轮没有改错，但 R3 不等于“所有旧缺陷都已关闭”。

---

## 4. 当前 DSH 环境只读调查

### 4.1 CLI / Profile / 权限 / 模型

| 项 | 实测值 | 取证方式 |
|---|---|---|
| DSH CLI 版本 | `0.2.2-rc.5` | `dsh --version`；`@deepseek-ai/dsh/package.json` 同为 `0.2.2-rc.5` |
| Profile | `desktop` | `DSH_PROFILE`；`~/.dsh/profiles/desktop` |
| Agent preset | `standard` | 会话日志首帧 `agentPreset` |
| 会话 ID | `session-fb790727-910a-44e9-b295-4e05e6618019` | `DSH_SESSION_ID` |
| 工作目录 | `F:\DSH\test_demo` | 会话首帧 `cwd` |
| 委派深度 | 0 | 会话首帧 `delegationDepth` |
| 权限模式 | **`danger-full-access`**（会话开始为 `workspace-write`，seq 6 切到 `danger-full-access`） | 会话事件 `permission/preset`、`sandbox/mode` |
| 审批策略 | **`never`**（会话开始为 `ask`，seq 8 切换） | 会话事件 `approval/policy`；系统提示“approval prompts are disabled” |
| 模型路由（会话开始） | `amazee / deepseek/deepseek-v4.1-flash:free` | `model/selection` seq 3 |
| 模型路由（当前） | `deepseek-account / deepseek-flash`（seq 652 切换） | `model/selection` seq 652；当前系统提示 |
| maxTokens / 上下文 | 65,536 / 1,048,576 | `request/header`、`request/context` |
| GUI | `http://127.0.0.1:64338` | `DSH_WEB_URL` |
| Node（shell） | `v24.14.0` | `node -v` |
| Node（运行时声明） | `24.21.0` | `resources/runtime/versions.json` |

**权限事实说明**：本项目前处于 `danger-full-access`/`never`。审批被禁用意味着任何需要审批的操作会被自动拒绝，本轮因此**没有、也无法**发起权限变更或提权请求；这与任务书 16.1 的禁止项一致。

### 4.2 工具与多智能体能力

本会话注册工具 **46 个**（会话日志 `request/header` 实测）。关键结论：

| 能力 | 状态 | 证据 |
|---|---|---|
| `workflow` | **已注册**（本会话未做行为验证） | 工具清单；`workflow-ptc` 配置已挂载 |
| `team_task_create/get/list/update` | **已注册**（本会话未做行为验证） | 工具清单；会话事件 `team/mode enabled=true` |
| `send_message` / `wait_agent` / `list_agents` | **已注册**（本会话未做行为验证） | 工具清单 |
| `subagent` / `subagent_fork` | **未注册** | 46 个工具中不存在；与出厂 standard preset 声明不符（历史已知缺口，非本轮引入） |
| `create_worktree` | **未注册** | 工具清单无；`@deepseek-ai/dsh-experimental-tool-worktree` bundle `enabled:false, installed:false` |
| `interrupt_agent` | **未注册** | `tool-subagent-control` 配置 `interrupt: false` |
| `bash` / `apply_patch` | **未注册** | 仅有 `pwsh` |
| `plugin_manager` 变更操作 | **不可用** | 审批 `never`，变更类动作会被自动拒绝 |
| MCP | `blender` 一个 Server，2 个工具 | 工具清单 `mcp__blender__*` |

> 状态口径：这里只证明“工具已注册/未注册”，**不证明行为可用**。G4/G5/G6 的真实执行能力必须另做行为测试，本轮不据此判定任何门禁通过。

**判定**：本会话的多 Agent 通道只有 `workflow` 与 Team 任务板；`subagent` 直连通道仍不可用。这对 G4/G5 的“自包含派单”“多 Agent 并行”验收方式有直接影响，但不影响本轮只读调查。

### 4.3 沙箱与文件隔离能力

| 项 | 事实 |
|---|---|
| 沙箱实现 | `@deepseek-ai/dsh-sandbox-local` 已挂载；Windows 使用 ACL restricted-token runner |
| 强制等级 | 文档明确 Windows ACL rung 报告 **`partial`**（硬链接别名、读取不受限、AppContainer ACL 边界）——即 Windows 上无法宣称“full”强制 |
| 当前模式 | `danger-full-access`：文件沙箱**不限制**可用操作 |
| `workspace-write` 在本工作区 | 历史实测失败：`SetNamedSecurityInfoW grantWrite` 返回 Win32 5，`pwsh` 完全无法执行；本轮因禁止改权限**未复测**，状态记为 `NOT TESTED` |
| 只读模式 | DSH 支持 `read-only` 沙箱模式，但本会话未启用；是否满足 §3.9 的 L1 要求**未验证** |

**G1 判断依据**：当前环境既不是只读，也没有经验证的 OS/ACL 隔离；Windows 后端自报 `partial`；`approval=never` 让审批通道失效。按规范 §3.9 与 G1 行，**G1 = FAIL**，且不得把任何 Agent 标为“OS 技术只读”。

### 4.4 DATA_ROOT 与持久化

| 检查项 | 实测 |
|---|---|
| 负责人批准的 DATA_ROOT | **无**（未获批） |
| `F:\Claude\governance` / `evidence` / `worktrees` | 均不存在 |
| `F:\DSH\DATA_ROOT` | 不存在 |
| 工作区 `governance` | 不存在 |
| 现有磁盘 | C: 64.7 GB 可用；D: 184.3 GB；F: 461.4 GB |
| 当前 TEMP | `F:\Claude\temp`（DSH spill 目录写在该处，如 `dsh-spill-*`） |
| 工作区持久化现状 | 仅 `.deepseek-harness`（MEMORY + 日志，69,307 B）与 `.memsearch`；无治理台账 |

**结论**：G2 = `BLOCKED`。规范要求的 `governance/evidence/worktrees/logs/tmp/cache` 均未建立；缓存也未重定向到任何获批路径（当前 TEMP 在 `F:\Claude\temp`，与治理路径无区分）。

**候选路径（仅调查，未创建，供 APPROVAL-03 决策）**：

| 候选 | 优点 | 风险 |
|---|---|---|
| `F:\DSH\data\<项目>\` | 与 DSH 工具目录同盘、空间充足（461 GB）、非系统盘、仓库外 | 与 DSH 安装/缓存同根，需明确子目录边界 |
| `D:\DSH-DATA\<项目>\` | 与工具目录分离更彻底、184 GB 可用 | 跨盘，备份与权限策略需单独定义 |
| `F:\Claude\…` | — | **任务书 12 章明确禁止**用作正式 DATA_ROOT，不列入候选 |

### 4.5 Git 与 Worktree

| 检查项 | 实测 |
|---|---|
| 工作区是否 Git 仓库 | **否**（`git rev-parse --is-inside-work-tree` 退出码 128） |
| 分支 / HEAD | 不适用 |
| `create_worktree` 工具 | 未注册 |
| worktree bundle | `enabled:false / installed:false` |
| Worker 实际 `cwd` / Git root | 无法验证（无 Git 仓库、无 worktree 工具） |

**结论**：G3 = `BLOCKED`。当前既没有测试仓库，也没有可用的独立工作目录机制；按规范不得在共享目录下执行并行写入任务。

### 4.6 插件与 Profile 现状（只读清点）

| 项 | 数量 / 事实 |
|---|---|
| Profile bundles | **14 个**（3 个官方基础层 + 11 个第三方/本地层） |
| 第三方/本地 bundle 已启用 | **11 个**：`dsh-easyrewrite` 3.0.1、`dsh-reasoning-only-guard` 0.1.0、`dshmarket` 1.73.17、`dsh-memory-palace` 1.8.6、`dsh-our-free-model` 2.9.0、`@zilliz/memsearch-dsh` 0.1.12、`dsh-context` 0.89.0、`dsh-cost-meter` 1.9.100、`dsh-mole` 0.1.7、`@local/blender-mcp`（link）、`@tt-a1i/archify-dsh` 1.2.0 |
| `@deepseek-ai/dsh-subagent-claude-code` | 已安装但 `incompatible-version`（本地 rc.1 对运行时 rc.5），`enabled:false` |
| 本轮插件变更 | **无**（未安装、未启用、未升级、未卸载） |

按规范 §8.7/G8，这些已启用插件若要进入正式验收，需要逐个记录不可变身份与审查记录；本轮只清点，不评价其安全性。

---

## 5. G1 / G2 / G3 当前状态与依据

| 门禁 | 状态 | 依据 | 缺失证据 |
|---|---|---|---|
| G1 权限隔离 | **FAIL** | `danger-full-access` + `approval=never`；无经验证 OS/ACL 隔离；Windows ACL 后端自报 `partial`；`workspace-write` 在本工作区历史失败（本轮未复测） | 无 L1 负向探针；无拒绝事件链；无 canary Hash 对比 |
| G2 DATA_ROOT 与持久化 | **BLOCKED** | 负责人未批准路径；六大目录均不存在；缓存未重定向 | 无台账落盘验证；无备份/恢复测试 |
| G3 Git 与 Worktree | **BLOCKED** | 工作区非 Git 仓库；`create_worktree` 未注册；bundle 未启用 | 无 Worker 实际 cwd/Git root/HEAD 证据 |

按任务书 10.3，当前只能落到**结论三：暂缓正式启用**；写入型多 Agent 研发维持 `NO-GO`。

---

## 6. 需要项目负责人批准 / 裁定的事项

> 以下事项均保持 `PENDING`，本报告不把它们视为已批准。

### 6.1 立即需要裁定：P1 文本缺陷处置（新增决策点，建议编号 D5）

P1 未达到 `SPEC_ACCEPTED`，原因是 2 条历史抽样 `TEXT_DEFECT` 未关闭（B①、A④），另有 3 条无处置记录（B④、B⑦、A⑦/批准载体）。请选择：

- **选项 1（推荐）：批准最小补丁 `V1.3.3-R4`**，只改三处，不碰其他章节：
  1. §5.3.2（L388/L390）：给“星型”与“混合拓扑”的默认关系加一句优先级规则，或把列头“默认适用”改为“典型适用”并明确“全局默认拓扑 = 星型”。
  2. §3.9.3 第 5 点（L248）：把“Main/安全 Reviewer 独立复核”改为可判定表述，例如“由未发起本次探针的 Main 或未参与探针执行的 Reviewer 复核；复核人身份、与探针执行者的关系、复核时间记入 W3”。
  3. §5.3.4（L413）：补一句“无基线数据时记录‘无基线/未量化’并说明不确定性，不要求给出固定百分比或时长”。
  补丁后重算 SHA256，只复验 §5.3.2/G11 与 §3.9.3 两点，并更新 G0 登记。
- **选项 2：书面裁定这 5 条为非阻断**（`DESIGN_PROPOSAL` / `FOLLOW_UP`），由负责人写明理由并签字。这样 R3 文本可保持不动，但必须在冻结报告中记录“2 条为已裁定接受的歧义”，不能写成“无缺陷”。
- **选项 3：暂缓冻结**，保留 R3 候选状态，先做补丁或先补抽样。

**Main 的意见**：B① 是真实的内部矛盾（两个“默认”并存、G11 无法唯一判定），建议选 1；A④ 也建议一并改，因为“安全 Reviewer”不是已定义角色。

### 6.2 APPROVAL-03：DATA_ROOT 路径批准

请批准一个仓库外绝对路径（候选见 4.4）。批准后 Main 才建立 `<DATA_ROOT>\<项目>\{governance,evidence,worktrees,logs,tmp,cache}`，并把本报告与证据迁入正式归档。**未批准前不创建任何目录。**

### 6.3 APPROVAL-02：G1 权限隔离整改方向（本轮只需方向性批准）

本轮只调查、未实施。若要进入 P3 整改，需要负责人批准：
- 把会话权限从 `danger-full-access`/`never` 切到 `read-only`（或 `workspace-write`）+ `ask`；
- 先修复本工作区 `workspace-write` 的 Win32 5 ACL 故障（走 `diagnose-windows-sandbox-acl`），否则 `workspace-write` 不可用；
- 批准一个隔离 canary 目录做负向探针。
**在获得批准前，Main 不会修改任何权限或 ACL。**

### 6.4 APPROVAL-04：G3 测试仓库与 Worktree

需要负责人指定一个独立、可回滚、无真实业务数据的测试仓库路径与基线；并决定是否启用 `@deepseek-ai/dsh-experimental-tool-worktree` bundle（属于插件/能力变更，需单独批准）。**本轮未创建仓库、未启用 bundle。**

### 6.5 APPROVAL-05：是否允许启用 `subagent` 直连通道

当前 `subagent`/`subagent_fork` 未注册。若后续 G4/G5 需要该通道，需要单独调查 preset 为何未注册，并可能需要改 preset（能力变更）。本轮不建议动，先走 `workflow`/Team。

---

## 7. 不需要负责人处理的事项

以下已由 Main 独立完成并留存证据，无需负责人逐项核对：

1. P0 文件身份、提交链、勘误范围、三份记录一致性核验（第 1 节）。
2. R3-01/R3-02 增量复核与 12 处 W 白名单交叉比对（第 3 节）。
3. A/B/C 原始返回的恢复与 20 条发现逐条映射（第 2 节）。
4. DSH 版本、Profile、preset、权限、模型路由、工具清单、插件清单、沙箱能力、DATA_ROOT/Git 现状清点（第 4 节）。
5. G1/G2/G3 状态判定与证据缺口登记（第 5 节）。
6. 本轮所有禁止项的执行情况：未改权限、未装插件、未建 DATA_ROOT、未建 Worktree、未做写入探针、未启动业务写入型多 Agent 任务。

---

## 8. 下一阶段启动条件

| 阶段 | 能否启动 | 前置条件 |
|---|---|---|
| P2（D1 审批） | **否** | P1 达到 `SPEC_ACCEPTED`（需 D5 裁定） |
| P3（G1/G2/G3 整改） | **仅调查完成，实施否** | APPROVAL-02/03/04 |
| P4（G4–G13） | **否** | G0 PASS 已有；但 G1/G2/G3 未达测试条件，G4/G5/G6/G9 无法真实执行 |
| P5（受控试运行） | **否** | D1 + G1 + G2 + G3 + G4–G11 全部满足 |
| P6 | **否** | 上述均未完成 |

**首轮结论：P0 通过；P1 未通过；环境维持 NO-GO；D1 不提交。** 等待负责人对 6.1 的裁定。

---

## 附录 A：本轮使用的关键命令与原始输出摘要

```text
gh api repos/wulei0214/DSH--agent-/commits/main
  → 61d7a1aff0d9590155be40cbae0554469b4161ed

git ls-remote https://github.com/wulei0214/DSH--agent-.git
  → 61d7a1aff0d9590155be40cbae0554469b4161ed  HEAD
  → 61d7a1aff0d9590155be40cbae0554469b4161ed  refs/heads/main

git log --format='%H %P'
  → 61d7a1a… 500251a…
  → 500251a… 824979d…
  → 824979d… 76b68ba…
  → 76b68ba… (root)

git rev-parse HEAD:gov-fix/V1.3.3-R3/DSH_…_V1_3_3.md
  → 164d5aabfab5b1e2c310a2e1d4521b857d632a61
git rev-parse 500251a:gov-fix/V1.3.3-R3/DSH_…_V1_3_3.md
  → 164d5aabfab5b1e2c310a2e1d4521b857d632a61

git diff 500251a 61d7a1a -- <R3正文>   → 空

SHA256 (fresh clone 与本地副本) = C3F249944B12F90A3A7FDE96B51135601E83811771DDE01A515073032F56C671
bytes = 204761; ReadAllLines = 2334; LF = 2334; CR = 0; BOM = none; tail = 89 2A 2A 0A

dsh --version → 0.2.2-rc.5

会话事件（session-fb790727…）：
  seq 3  model/selection  amazee / deepseek/deepseek-v4.1-flash:free
  seq 6  permission/preset danger-full-access
  seq 7  sandbox/mode      danger-full-access
  seq 8  approval/policy   never
  seq 0  session           agentPreset=standard, delegationDepth=0, cwd=F:\DSH\test_demo
  seq 652 model/selection  deepseek-account / deepseek-flash

工具清单：46 个（含 workflow、team_task_*、send_message、wait_agent；不含 subagent、create_worktree）
```

## 附录 B：证据位置

| 证据 | 位置 |
|---|---|
| 本报告 | `F:\DSH\test_demo\gov-final-001\DSH_GOV_FINAL_001_首轮核验与负责人决策报告.md` |
| fresh clone（只读核验用） | `F:\Claude\temp\gov-verify-001`（系统 TEMP，非治理目录，可随时清理） |
| A 抽样原始返回 | 会话 `session-87c7aee3-…` 最后一条 assistant 消息（1,228 字，0 工具调用） |
| B 抽样原始返回 | 会话 `session-5d8e057f-…` 最后一条 assistant 消息（1,258 字，0 工具调用） |
| C 抽样原始返回 | 会话 `session-b1fa3b6a-…` 最后一条 assistant 消息（1,417 字，0 工具调用） |
| R1/R2/R3 修订记录 | 仓库 `gov-fix/V1.3.2-R1/`、`gov-fix/V1.3.3-R2/`、`gov-fix/V1.3.3-R3/` |
| 会话日志 | `C:\Users\wu'lei\.dsh\sessions\--F-DSH-test_demo--\<session-id>\session.v4.jsonl.zstd` |

---

## 附录 C：A/B/C 抽样原始返回（逐字转录，未改写）

> 以下为三份原始返回的逐字内容，仅去掉 Markdown 渲染差异。会话身份见 2.1。

### C.1 抽样 A（§3.9 / §8.7 / §16.4 G8、G9）

**1. 可执行性**：有条件——须先存在经验证的 L1 隔离，并具备可用的负责人审批路径；否则在 §3.9 门禁下只能做“受控只读探测”，§3.9.3 与 §8.7 的完整流程无法执行完。

**2. 具体歧义或矛盾**
① §3.9“此时仅允许受控只读能力探测和流程演练”是限定范围的允许清单；但 §3.9.3 第1点、第5点要求“导出或保存实际工具定义列表”“归档”，§3.9.4 又允许 Main 写“专属 `_verify` 证据目录”。留下这些证据需要写入，并不在该允许清单里，因此具体执行时只能违规写入或无法留下证据。
② §3.9“受控只读能力探测”与 §3.9.3 第2点“对文件写入、编辑、删除……发起安全负向探针”在性质上冲突：写入型探针并非只读；在 danger-full-access 下，探针可能真的写入。
③ §3.9.3 第2点的探针清单未包含“别名/嵌套/动态注册”，但第3点要求这些路径“均明确拒绝”，§16.4 G9 也要求“嵌套/动态……负向测试通过”，因此探针项目与判定条件不一致。
④ §3.9.3 第5点“由 Main/安全 Reviewer 独立复核”未定义“独立”，而且该复核是 Reviewer 认证的前提，构成循环；§3.9.2 还禁止 Reviewer 派发。
⑤ §8.7.1“任一步失败进入 `REJECTED` 或 `BLOCKED`”没有给出区分规则，因此同一失败可被评为两种状态，G8 证据无法复核。
⑥ §8.7.2 第2点“integrity/SHA256 或 Git commit SHA”允许二选一，§16.4 G8 却以并列方式要求“来源/版本/commit/包哈希”，因此准入判定标准不一致。
⑦ 本摘录内没有定义 §3.9.4 与 §8.7.3 引用的 `G1`、`G3`，也没有给出 `_verify` 目录位置，以及 §8.7.1 与 §16.4 中“负责人”的授权主体和批准载体。

**3. 当前环境下的阻断点**（danger-full-access、审批禁用）
- §3.9 高权限门禁：不得把任何 Agent 标记为“OS 技术只读”；§3.9.4 各角色 L1 目标行 → `BLOCKED`。
- §3.9.3：无法取得“获批的隔离 canary 目录”（审批通道不可用）→ `NOT TESTED`。
- §16.4 G9：依赖 §3.9.3 → `BLOCKED`。
- §8.7.1 与 §16.4 G8：没有负责人批准通道，只能停在 CANDIDATE/REVIEWED → `BLOCKED`。
- §3.9.4 Main 证据写入：与 §3.9 的允许清单冲突 → `BLOCKED`。

**4. 反馈分类**：①–⑦ 全部为 `TEXT_DEFECT`（无法执行 / 内部矛盾 / 判定标准不一致）；没有 `DESIGN_PROPOSAL`。

### C.2 抽样 B（§5.3 / §8.8 / §10.2）

1. **可执行性**：有条件。条件如下：需提供 §3.8、3.9、6.2、7.2、9.2、8.5、11.5、13.2、13.3 的正文，G1/G3 与插件准入门禁的定义，以及 DATA_ROOT 实际路径；缺少任一项，相关条款就只能判为 NOT TESTED/BLOCKED，阈值类判定无法执行。

2. **具体歧义或矛盾**：
- §5.3.2：星型拓扑标注为“（默认）”，混合拓扑又标注“默认适用：大多数跨模块研发批次”；两者适用范围重叠时，没有优先级规则。
- §5.3.1 首行：决策栏写的是“不拆分”，同一格却写“若需要实际实现则委派一个 Worker”；该格与 §5.3.4“选择 NO…是有效决策”并存时，选择 NO 是否允许委派单个 Worker 并不明确。
- §5.3.3 第 7 条：“并发数不超过 3.8 和当前环境承载范围”——章节号与数值同形，容易误读为并发上限是 3.8 个。
- §5.3.4 要求记录“预期节省的时间/上下文及其不确定性”，而 §5.3.1 禁止“在尚无数据时…编造固定 token 百分比或时长门槛”；没有基线时该字段如何填写，未作规定。
- §8.8.1 与 §8.8.2：HUMAN_REVIEW 被列为“路由档位”，但 §8.8.2 强制任务包与台账记录 provider/model/reasoning_effort/maxTokens；由人执行的任务没有这些字段，又未给豁免。
- §8.8.3 第 3、4 条：第 3 条要求声明与实际不一致就暂停高风险派单，第 4 条又允许在批准列表内 fallback；fallback 必然造成声明与实际不一致，此时是否仍记 ROUTE_MISMATCH 并暂停，未定。
- §10.2：前段写“启动/结束运行时事件”，后段写“运行时 turn/start 与 turn/end 时间”；“版本/commit/hash”与“preset/guard 版本”精度不同，未说明是同一列还是多列。

3. **当前环境下的阻断点**：
- §5.3.3 第 7 条（3.8 未提供）→ NOT TESTED。
- §5.3.3 条件 2、6 与额外安全条件（6.2、9.2、3.9、G1/G3、插件门禁未提供）→ BLOCKED。
- §5.3.1 末句（7.2 未提供）→ NOT TESTED。
- §5.3.2 Mesh 行（“宿主确实支持消息归因与轨迹持久化”无从判定）→ NOT TESTED。
- §8.8.2、§8.8.3（需该版本 schema、Host Session 元数据或可信 trace）→ NOT TESTED。
- §8.8.4 与 §10.2（8.5/11.5、13.2/13.3、DATA_ROOT 未提供，且无“可信计费字段”判定依据）→ BLOCKED。

4. **反馈分类**：第 2 项的 7 条全部为 `TEXT_DEFECT`；无 `DESIGN_PROPOSAL`。

### C.3 抽样 C（§10.1 / §11.3 / §16.4 G12）

1. **可执行性**：有条件。条件：`3.9` 只读方案可被验证、`DATA_ROOT` 与归档目录已就绪、存在集成/合并通道、L0–L2 与 S1/S2 分级在别处可查，且 11.3.1「以下任务」清单可唯一确定。

2. **具体歧义或矛盾**
- **§10.1**：「终态为 `MERGED`、`CANCELLED`、`ROLLED_BACK`」使 `ACCEPTED` 属非终态，叠加「任意非终态→`BLOCKED`」「`BLOCKED`→`READY`」，形成 `ACCEPTED→BLOCKED→READY→…→RUNNING` 的合法路径，绕开「`ACCEPTED → RUNNING`（已验收任务不得重开…）」。
- **§10.1**：映射表 `PARTIAL` 要求「剩余部分**新建任务**，或退回整改」，但合法流转表只有「VERIFYING→REWORK」，无 `SUBMITTED→REWORK`；若在 `SUBMITTED` 直接退回，则无合法边。
- **§10.1**：PROTOCOL_ERROR 段写「置为 `FAILED` 或按实际情况保持 `VERIFYING` 后转 `FAILED`」，两种处置无选择判据；且回合在 `RUNNING` 结束时，流转表 `RUNNING→FAILED` 的触发仅「Worker 报告或主 Agent 判定超时、超预算」，未覆盖协议失败。
- **§11.3.1**：「对以下任务…**必须**采用 2–3 个…视角；其他 L2 任务建议使用：认证/授权、隐私/敏感数据…」——冒号清单既像「以下任务」的定义，又像「建议使用」的宾语，“必须”的适用范围无法确定；§16.4 G12「高风险 L2（适用时）」沿用该不确定范围。
- **§11.3.1-4/6**：「`ACCEPTED_RISK`（需负责人批准的风险除外）」与「重大风险接受权仍属于项目负责人」均未给“需负责人批准/重大”的判定标准，风险能否由 Main 接受不可判定。
- **§16.4 G12**：「有证据支持的 S1/S2 **未关闭**时不得 ACCEPTED」中“未关闭”未与 11.3.1-4 的 disposition 枚举（`ACCEPTED_RISK`／`NOT_A_BUG`／`OPEN` 等）建立对应，门禁是否满足不可判定。

3. **当前环境下的阻断点**
- §11.3.1-2「OS/guard 只读未验证」→ 只能产出“逻辑独立审查”；据 §16.4 G12「Reviewer 权限边界可证明」，未证明前只能 `BLOCKED` / `NOT TESTED`。
- §11.3-2「在验证 Worktree、被提交 SHA 上自行复跑」：无 Worktree／提交 SHA 时 `NOT TESTED`。
- §11.3.3「写入 `DATA_ROOT\<项目>\evidence\reviews\<TASK-ID>\`」：`DATA_ROOT` 未获批或目录不存在时 `BLOCKED`。
- §10.1「`MERGED`…依据 Integration 证据」：无集成分支与合并验证通道时 `NOT TESTED`。

4. **反馈分类**：以上六条均为 `TEXT_DEFECT`（内部矛盾或导致误执行的歧义）；无 `DESIGN_PROPOSAL`。

---

**报告状态**：`SUBMITTED`（待负责人裁定 6.1–6.5）
**Main 未签署**：`SPEC_ACCEPTED`、`D1 APPROVED`、`ENV_READONLY_GO`、`ENV_WRITE_GO`
**当前写入型多 Agent 研发结论**：`NO-GO`
