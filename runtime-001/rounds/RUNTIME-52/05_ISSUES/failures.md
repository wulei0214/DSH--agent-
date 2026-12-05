# RUNTIME-52 失败记录

只记录**实际执行并观察到**的失败；未观察到的事项记为 INSUFFICIENT_EVIDENCE，不记为 FAIL。

## F-01 真实重跑 WD-02：观测到 4 个 WPS 助手进程存活（FAIL）

- 用例：`runtime-001/impl/watchdog/r49-watchdog-test.ps1 -EvidenceRoot F:\Claude\temp\r52-run -Only WD-02`
- 退出码：1
- 证据：`02_EXECUTION/fresh-wd02-run/20261204T172902Z-WD-02-main-killed/`
- 观测：external 快照在 reclaim 后 `stillAlive=4`，pids 30824 / 33836 / 12744 / 29688，名称 `wpscloudsvr.exe`、`wps.exe`、2×`promecefpluginhost.exe`，startUtc 均在 Job 运行窗内且父链可回溯到 worker（`cmd.exe`）。
- 判定：verify 与 recheck 均 FAIL（`external_lineage :: external observation shows survivors after reclaim`）。
- 归因：外部血缘扫描按父进程树收集；WPS 助手由 worker 的 shell 启动后独立存活，不随 `TerminateJobObject` 回收。不是本轮代码变更引入（本轮只改了判定器与 wd-main 的心跳字段）。
- 影响：该用例不能作为 PASS 基线；说明"无逃逸后代"仍未证明，且真实环境存在非受控助手进程。
- 处置：登记 `R52-ENV-01`；下一轮在干净隔离环境复跑，或把"非受控助手进程"显式建模为已知边界（不得默认豁免）。

## F-02 修复前判定器无法拒绝 7 类攻击（FAIL，预期内）

- 对象：`4d2c6ca` 的 `r49-watchdog-verify.ps1` / `r49-watchdog-recheck.ps1`（字节精确提取，SHA256 `3C85FFC8…88830` / `B76E1E46…70EF3`）
- 证据：`02_EXECUTION/negative-tests-prefix.json`、`02_EXECUTION/raw-logs/c03-negative-prefix.txt`（退出码 1）
- 观测：52 例中 7 例主张层双 PASS：L2-01（同一时间戳）、L2-03（10 ms 间隔）、L2-05（时间线早于 Main 启动）、L2-06（三字段同改）、L2-07（不给周期）、L3-A（成员集 5→3 全量同步）、L3-F（伪造独立性声明）。结构性分歧 3 例（L2-02、L4-39、L4-40）。
- 归因：R51 判定器只做记录内部一致性，没有配置周期、事件顺序、后代记账与主体身份判据。
- 处置：修复后同一套用例 52/52 拒绝、0 分歧（F-02 已闭环）。

## F-03 基线证据的主张层结论发生变化（INSUFFICIENT_EVIDENCE，设计结果）

- 观测：未篡改的 R49 基线在修复前为 PASS；修复后为结构 PASS / 主张 INSUFFICIENT_EVIDENCE。
- 归因：新增独立性门。同主体写入的心跳记录与成员集不能证明主张。
- 判定：不是缺陷，是口径修正；已在 `issue-tracking.md` 登记为 `R52-DEP-01`，并说明"旧 PASS 属于记录层结论"。

## F-04 文档勘误过程中的哈希口径风险（已处置）

- 观测：工作树文件为 CRLF，git 对象为 LF；`git cat-file` 直接管道输出会被 PowerShell 转码，导致字节数/哈希与 FREEZE 不符（首次提取实测 61,421 / 36,654 B，正确值为 60,337 / 35,980 B）。
- 归因：PowerShell 管道会按行解码文本；CRLF/LF 归一化由 `.gitattributes` 控制。
- 处置：改用 `cmd /c "git cat-file -p <sha>:<path> > file"` 做字节级提取，7 个脚本 7/7 与 `FREEZE.json` 一致（见 `05_ISSUES/r51-doc-corrections.md`）。
