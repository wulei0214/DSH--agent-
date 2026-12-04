# R50 Reviewer 进度（追加式）
start 2026-12-04T20:21:59.4031267+08:00

## T+0 启动
- 工作副本 F:\DSH\test_demo\draft\gh-sync，HEAD=b653a52（R49 旧判定器基线），新 R50 文件为工作区未提交改动
- watchdog 目录文件：r49-watchdog-verify.ps1 31935、r49-watchdog-recheck.ps1 19725、wd-lib.ps1 27717、r50-negative-tests.ps1 12772、r49-watchdog-test.ps1 33308

## T+3 已读：证据文件
- negative-prefix.json：旧判定器 14 项只拒 1 项（仅 N12），N01-N11,N13 全部 PASS → 漏洞真实
- negative-postfix.json：14/14 全拒
- WD-02 20261204T121832Z：kill-proof heartbeatCountAtKill=3、jobPidsBefore 5、jobPidsAfter 0、perPidGone 5/5
- external-lineage-before-kill：members=9, passes=3, raceWarnings=[], rootPids=[34128] 单一根；29632 的 ppid=29320 已退出
- 注意：rootPids 仅 Main PID，未见以 Job PID 为种子（待读代码确认）

## T+6 读完第一判定器 r49-watchdog-verify.ps1（605 行）
- R50-01 已实现：hbIntOk/tlOk/lastHbDt/killedDt/orderOk，缺 kill-proof 判 INSUFFICIENT
- R50-02 已实现：pidsBeforeTriples + perPidGone startUtc 双向一致性
- R50-03 已实现：coverage/identity/self-consistency/lineage-closure/notRechecked/stillAlive
- **发现可疑免检通道**： 由 normalClose 字段决定（line 480-486）；若攻击者把 normalClose 改 true，则 E6 走 normal_close_no_kill 分支（**不再检查 per_pid_gone**），external_lineage 判 N/A，main_evidence 走免 kill-proof 分支 → 可能整体 PASS。待实测
- **发现另一可疑点**：lineage closure 只检查 ppid ∈ extPids，未做根可达性 → 自环/互环不被判错；且 before/after 无成员计数锚，叶子成员同时从两文件删除可能不被发现。待实测

## T+11 复现与攻击实测完成（T+.TotalMinutes) 分钟）
- 已用 git show b653a52 取旧判定器（F:\Claude\temp\r50-repro\old），新证据复制到 %TEMP%\r50-repro\base，未改动工作副本任何文件
- 旧判定器基线：PASS（漏洞存在前提成立）
- 变异矩阵 18 项（M01-M18）：旧判定器 18/18 PASS（只 M12-M18 也全 PASS），新判定器 18/18 拒绝（INSUFFICIENT 或 FAIL）→ R50-01/02/03 的主干收紧是真的
- 攻击第一轮 A01-A10：**A03(自环)、A04(双文件同步删叶子)、A05(未来时间)、A06(缩小成员集)、A07(ppid=null+声明 boundary)、A09(改 startUtc 自洽)** 均 PASS
- 攻击第二轮 A11-A16：**A11 = normalClose=true + 删 kill-proof + 删两个 lineage 文件 + 清空 perPidGone/pidsBeforeTriples → verify=PASS**（致命免检通道）；A13/A14/A15/A16 亦 PASS
- 攻击第三轮 A17-A24：A17/A18/A19(时间内部矛盾)、A20(手工伪造最小 PASS 判决)、A22(events 清空)、A23(删 run.state.json) 均 PASS
- 新判定器唯一的跨文件锚是 recheck 的 J 项（mainJobMembership），verify 没有；A24 只有 recheck 拒绝
- 结论方向：R50-01 FAIL（normalClose 绕过 kill-proof）、R50-02 FAIL（可被清空/缩小）、R50-03 FAIL（种子覆盖不到 WMI/re-parent 逃逸，且自环与丢成员不可检）

## T+13 复现与攻击实测完成
- 已用 git show b653a52 取旧判定器到 %TEMP%\r50-repro\old；新证据复制到 %TEMP%\r50-repro\base；未改动工作副本任何其他文件
- 旧判定器基线 = PASS（漏洞存在的前提成立）
- 我自建变异矩阵 M01-M18（18 项）：旧判定器 18/18 全 PASS，新判定器 18/18 全拒 → R50-01/02/03 主干收紧属实
- 攻击第一轮 A01-A10：A03(自环)、A04(双文件同步删叶子)、A05(未来时间)、A06(缩小成员集)、A07(ppid=null+声明 boundary)、A09(改 startUtc 自洽) 均 PASS
- 攻击第二轮 A11-A16：A11 = normalClose=true + 删 kill-proof + 删两个 lineage 文件 + 清空 perPidGone/pidsBeforeTriples → verify=PASS（致命免检通道）；A13/A14/A15/A16 亦 PASS
- 攻击第三轮 A17-A24：时间内部矛盾(A17/A18/A19)、手工伪造最小 PASS 判决(A20)、events 清空(A22)、删 run.state.json(A23) 全 PASS
- verify 判定器无任何跨文件锚（mainJobMembership 只在 recheck 的 J 项），A24 仅 recheck 拒绝
- 方向：R50-01 FAIL（normalClose 绕过）、R50-02 FAIL（可清空/缩小）、R50-03 FAIL（种子覆盖不到非父子逃逸，自环/丢成员不可检）

## T+16 关键新发现
- 负向测试套件 r50-negative-tests.ps1 现有 N14(normalClose flip)/N15(自父)/N16(互环)/N17(双文件同删) 四项，注释写「Found by the R50 independent reviewer」
- 但 evidence/a0-r50/negative-postfix.json 只有 N01-N13+N04b 共 14 项，**不含 N14-N17**；negative-prefix.json 同样 14 项
- 即：现有负向证据与现有套件版本不一致（证据过期），"14/14 全拒"不能覆盖 reviewer 后来发现的四类攻击
- 实测：A11(=N14 的强化版，额外清空 perPidGone/pidsBeforeTriples) 在新判定器下仍 PASS → N14 若如实跑必然 STILL-PASS
- WMI 实测：Invoke-WdLineageScan -RootPids 从本进程出发，WMI 派生的 cmd.exe(ppid=WmiPrvSE) 完全不在 members 内且 authoritative=True races=0 → 种子方式无法覆盖「非父子关系」进程，WD-02 的「无逃逸」不成立

## T+19 对手头最新版（12:34-12:36Z 改动后）重跑，结论已校正
- C-A11(normalClose+删kill-proof+删lineage+清perPidGone) → 新加 normal_close_consistency 拦住(FAIL)，因为 state.stage=RUNNING
- **C-A11b（同一攻击 + 把 state.stage 改成 DONE）→ verify=PASS / recheck=PASS** ← 免检通道依然可通
- C-A03(自父)/C-A15(2-环) → 已被新加的环检测拒绝（作者在我复核期间补的）
- C-A04(双文件同删叶子)/C-A06(5→3缩小)/C-A09/C-A17/C-A18/C-A19/C-A22/C-A23 → 仍 PASS
- A07(把缺失父 pid 自己写进 externalParentPids 白名单) → PASS；A16(jobPidsAfterScan 多一个 pid 从未被核对) → PASS
- 判定分歧：A24(mainJobMembership 清空) verify=PASS / recheck=FAIL；A21(hbAtKill=99>final) verify=FAIL / recheck=PASS → 两个判定器并不等价，recheck 的 J 项是唯一跨文件锚
- R50-01 仍 FAIL：killedUtc=2030（伪造时间）PASS；lastHeartbeatUtc 早于整条 timeline（内部矛盾）PASS
- 开始写报告

## T+21 收口
- 报告已写：runtime-001\07_identity\RUNTIME-50_独立复核报告.md（§0-§8 全结构）
- 总判定 FAIL；R50-01 FAIL / R50-02 FAIL / R50-03 FAIL；不同意「三项 P1 已完成」
- 复核期间判定器被改动（31935→34381 等），§0/§8 只对复核结束时哈希版本负责；已在报告顶部标注
- 未改动 runtime-001 下除本进度文件与报告外的任何文件；未执行 git 网络操作
