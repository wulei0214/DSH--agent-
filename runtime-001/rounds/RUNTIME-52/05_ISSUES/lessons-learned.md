# RUNTIME-52 教训（下一轮直接可用的调整）

1. **"结构一致"与"能证明"必须分成两层输出。** 只用一个 verdict 时，任何"记录自洽"都会被读成"事实成立"。R52 给两个判定器都加了 `structuralVerdict` 与 `verdict`，并在 PASS 文案里写明边界；旧证据因此从 PASS 变为 INSUFFICIENT_EVIDENCE。下一轮新增判据时，先问"这条结论属于哪一层"。
2. **周期/阈值一类配置必须由调用方或证据提供，判定器不得内置。** 本轮 `-HeartbeatPeriodMs` 缺失时返回 INSUFFICIENT；这比"默认 300ms"诚实，也让 L2-07 成为可回归的能力边界用例。
3. **独立性不能靠 JSON 自证。** 伪造 `evidenceProvenance`/`heartbeatIndependence` 的 L3-F 在结构层仍 PASS；真正拦住它的是判定器**自己**读 `WindowsIdentity` 与证据 owner 比对。后续任何"防篡改"字段都必须配一条判定器侧实测。
4. **两个判定器的四态必须逐例对齐，而不是"总体一致"。** 第 39 例的根因是 recheck 少做了一次集合比较；修完后仍出现 L4-39 的 FAIL/INSUFFICIENT 分歧，原因是 verify 把"per-pid 记录与成员集数量不符"判 INSUFFICIENT、recheck 判 FAIL。把同一事实的**语义**先定死，再分别实现。
5. **负向套件的"拒绝"必须带证据层级。** 修复前 42/52 拒绝里有 42 例是双 INSUFFICIENT（因为旧判定器本来就弱），只看这个数字会误以为旧代码可用；必须同时看"双 PASS 攻击数"与"结构性分歧"。
6. **真实重跑会带来环境噪声。** WPS 助手进程由 worker 树带出并存活，说明"回收成功"在真实桌面环境里可能被非受控进程破坏。下一轮应先做环境白名单/隔离，否则真实用例会一直 FAIL，且无法区分环境与缺陷。
7. **交付包的命令记录要在执行时生成，不要事后补。** 本轮 `command-results.jsonl` 由打包脚本实际执行并记录（起止 UTC、耗时、退出码、日志 SHA256），避免了 R51 那种"报告里的哈希与文件不符"。
8. **CRLF/LF 是证据哈希的常见陷阱。** 从 git 对象取字节必须用 `cmd` 重定向或 `git cat-file` 的二进制通道；PowerShell 管道会转码。R52 已把这条写进 `failures.md` F-04。
9. **Worker 只能写自己那份文件。** 本轮 Phase-1 两个 Worker 并行，文件所有权互不重叠（R51 文档 vs 新建设计文档）；判定器与套件由 Main 单写，避免同一文件多写者。
10. **Reviewer 的盲审材料要单独复制到仓库外。** 交付物在 `F:\DSH` 内，Reviewer 不应遍历开发目录；本轮先复制到 `F:\Claude\temp\r52-review`，只给授权文件。
