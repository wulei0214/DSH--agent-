# RUNTIME-56 Worker 任务书（Main 派发用）

> 本文由 Main 编写，派发前冻结。Worker 只能在自己的**文件所有权**内写代码。
> 两个 Worker 的写作用域**完全不重叠**，故可并行；Main 独占集成文件。

---

## 公共约束（对 A、B 均生效）

- **工作目录**：`F:\DSH\tmp\r56-wt`（独立 Git Worktree，分支 `feature/runtime-56`）
  你只能在该目录内写文件；该目录之外的一切写入都会被沙箱拒绝，**不要尝试**。
- **权限**：`--permission-mode workspace-write`。这是 cwd 根沙箱，不是 OS 账户隔离。
- **语言**：PowerShell 5.1 脚本。注释用中文，标识符用英文。
- **编码（极重要）**：`.ps1`/`.psm1` 含中文注释时**必须带 UTF-8 BOM**。
  无 BOM 会被 PowerShell 5.1 按 GBK 解析，中文注释会吞掉换行并把下一个语句并进注释，
  导致「变量不存在 / 方法调用失败」等诡异错误。写文件后用下面方式确认并补 BOM：
  ```powershell
  $p = '<your file>'
  $b = [IO.File]::ReadAllBytes($p)
  if (-not ($b[0] -eq 239 -and $b[1] -eq 187 -and $b[2] -eq 191)) {
    $t = [Text.Encoding]::UTF8.GetString($b)
    [IO.File]::WriteAllText($p, $t, (New-Object Text.UTF8Encoding($true)))
  }
  ```
- **数组解包坑**：`$x = f` 后若 `f` 返回单元素，`$x[0]` 会取到该字符串的首字符。
  需要按数组用就写 `[string[]]@(f)` 或 `[object[]]@(...)`。
- **不要**修改 `RUNTIME-54`、`RUNTIME-55` 目录下任何文件（它们是已冻结的历史）。
- **不要**创建运行时依赖外部网络的东西；测试必须零模型调用、可离线重跑。
- **不要**动 `.gitignore`、`.gitattributes`、`README.md`。

---

## Worker A：工作区所有权与越界守卫

### 输出文件（只允许写这两个）
1. `runtime-001/rounds/RUNTIME-56/impl/workspace/R56.Workspace.psm1`
2. `runtime-001/rounds/RUNTIME-56/tests/Test-R56Workspace.ps1`

### 必须实现的模块函数（`Export-ModuleMember` 全导出）

| 函数 | 语义 |
|---|---|
| `New-R56WriteScope -Root <dir> -Paths <string[]>` | 规范化作用域。`*` 结尾表示前缀匹配。返回对象含 `root`、`paths`、`normalized`。 |
| `Test-R56PathInScope -Scope <obj> -Path <string>` | 相对/绝对路径统一按 `/` 归一后判定是否落在作用域内。大小写不敏感。 |
| `New-R56ScopeSnapshot -Root <dir> -Scope <obj>` | 对作用域内所有文件算 `path`/`sha256`/`bytes`，并给出 `manifestSha256`（按 `path:sha` 顺序拼接后 SHA256）。 |
| `Compare-R56ScopeSnapshot -Before <obj> -After <obj>` | 返回 `added`、`modified`、`deleted`、`changed`（三者并集，排序后稳定）。 |
| `Get-R56OutOfScopeChanges -Root <dir> -Scope <obj> -StatusPorcelain <string[]>` | 从 `git status --porcelain` 行里提取真实变更路径，筛出**不在作用域内**的路径。必须忽略非状态行（如 git 用法帮助文本）。 |
| `New-R56Lease -LeaseDir <dir> -TaskId <t> -Scope <obj>` | 单写者租约：同一作用域同一时刻只允许一个持有者。若已存在他人租约则抛错。租约文件写 `taskId`/`paths`/`pid`/`createdUtc`。 |
| `Remove-R56Lease -LeaseDir <dir> -TaskId <t>` | 释放本任务租约；不存在则安静返回。 |

### 必须写的测试（`Test-R56Workspace.ps1`）

测试自己建临时目录（建议 `$env:TEMP` 下或 `R56` 证据目录），结尾清理。至少覆盖：

- `SCOPE-in` / `SCOPE-out`：前缀通配 `dir/*` 正确接受 `dir/a.txt`、拒绝 `dir2/a.txt`。
- `SCOPE-nested`：`dir` 形式接受 `dir/sub/a.txt`，拒绝 `dirx/a.txt`。
- `SNAPSHOT-stable`：同一目录两次快照 `manifestSha256` 相同。
- `SNAPSHOT-detects-modify`：改一个字节后 `modified` 含该文件。
- `SNAPSHOT-detects-add` / `SNAPSHOT-detects-delete`。
- `OUTOFSCOPE-detects-dirty-outside`：porcelain 里给 ` M outside/x.txt`，作用域只含 `inside/*`，必须只报 `outside/x.txt`。
- `OUTOFSCOPE-ignores-garbage`：porcelain 里混入 `usage: git [...]` 这类非状态行，必须不被当成路径。
- `LEASE-single-writer`：同作用域第二个租约必须抛错（用 try/catch 断言）。
- `LEASE-release-then-acquire`：释放后可再获取。
- `LEASE-different-scope-both-ok`：不同作用域两个租约可共存（若你的设计不允许，请改成文档化的明确失败并说明理由）。

### 测试协议（必须遵守，Main 要靠它汇总）
- 脚本接受 `-ModulePath`、`-OutDir` 两个可选参数，缺省指向本模块。
- 每条用例输出一行：`PASS <id> :: <detail>` 或 `FAIL <id> :: <detail>`。
- 结尾输出一行：`R56-WORKSPACE-SUMMARY failures=<n> total=<n>`。
- 把结果同时写到 `$OutDir/test-output.json`（`{schema,ranAtUtc,failures,total,results:[{id,pass,detail,atUtc}]}`）。
- 失败时 `exit 1`，全通过 `exit 0`。

---

## Worker B：有界重试与终态台账

### 输出文件（只允许写这两个）
1. `runtime-001/rounds/RUNTIME-56/impl/retry/R56.Retry.psm1`
2. `runtime-001/rounds/RUNTIME-56/tests/Test-R56Retry.ps1`

### 背景（这是你要修的缺陷，必须理解）

`RUNTIME-55/impl/Invoke-R55Main.ps1` 的重试循环：

```
while ($pending.Count -gt 0 -or $running.Count -gt 0) {
  foreach ($p in @($pending) {        # <-- 每轮循环
    $attemptIndex = 0                  # <-- 又被重置为 0
    while ($attemptIndex -lt $MaxWorkerAttempts) { $attemptIndex++ ... }
  }
  ...
  if (transient) { $pending.Add($r.plan) }   # 回到 pending，下一轮 attemptIndex 重新从 0 开始
}
```

⇒ `attemptIndex` 只活在单次 `foreach` 迭代内，**跨轮次不累计**，`MaxWorkerAttempts` 形同虚设。

另一个缺陷：`DISPATCH_FAILED` / `SKIPPED_DEPENDENCY_FAILED` / `SKIPPED_DEADLOCK_GUARD`
的结果对象不带 `mainVerdict`，所以聚合时
`$rejected = @($results.Values | Where-Object { $_.mainVerdict -eq 'REJECTED' })` 抓不到它们，
存在失败子任务时仍可能算出「零失败」。

### 必须实现的模块函数

| 函数 | 语义 |
|---|---|
| `New-R56AttemptLedger -LedgerPath <file>` | 创建/加载**持久化**台账。已存在则读取，不重置。 |
| `Get-R56AttemptCount -Ledger <obj> -TaskId <t>` | 读该任务已发生的派发次数（跨进程可恢复）。 |
| `Register-R56Attempt -Ledger <obj> -TaskId <t> -Category <c>` | 计数 +1 并落盘；返回新的 `attemptNumber`。**绝不能**因调用方循环而重置。 |
| `Test-R56RetryAllowed -LedgerPath <file> -TaskId <t> -MaxAttempts <n> -Category <c>` | `attempts < MaxAttempts` 且分类属于瞬时集合才允许重试。超限返回 `$false` + `reason='EXHAUSTED'`。 |
| `Get-R56TransientCategory -StderrText <s>` | 从文本里识别 `RATE_LIMIT`/`TIMEOUT`/`SERVER`/`EMPTY_RESPONSE`/`TRANSPORT`，其余为 `OTHER`。 |
| `New-R56TerminalRecord -TaskId <t> -WorkerStatus <s> -MainVerdict <v> -IntegrationStatus <i> -Reason <r>` | 三态分列落盘对象。**硬约束**：`WorkerStatus` 只允许 `COMPLETE/FAILED/STALLED/TIMED_OUT/CANCELLED/INCOMPLETE`；`MainVerdict` 只允许 `ACCEPTED/REJECTED/INSUFFICIENT_EVIDENCE`；`IntegrationStatus` 只允许 `MERGED/NOT_MERGED`。`REJECTED` 必须有非空 `Reason`；非 `ACCEPTED` 不得 `MERGED`。违规抛错。 |
| `Get-R56RunOutcome -Records <obj[]>` | 聚合判定。**关键**：任何 `WorkerStatus` 不属于成功、或 `MainVerdict` 不是 `ACCEPTED`、或出现 `SKIPPED*`，都必须让整体不是成功。返回 `{overall: 'PASS'|'FAIL'|'INSUFFICIENT_EVIDENCE', counts:{...}, blockers:[...]}`，且**不得**把未完成项忽略。 |
| `New-R56Deadline -StartUtc <dt> -TimeoutSeconds <n> -NoProgressSeconds <n>` | 返回 deadline 对象；`TimeoutSeconds<=0` 或 `NoProgressSeconds<=0` 必须抛错（禁止无界等待）。 |
| `Test-R56DeadlineExceeded -Deadline <obj> -NowUtc <dt>` | 超过总 deadline 返回 true。 |

### 必须写的测试（`Test-R56Retry.ps1`）——含针对上述两个缺陷的反例断言

- `LEDGER-monotonic`：连续 `Register-R56Attempt` 5 次，`Get-R56AttemptCount` 必须等于 5。
- `LEDGER-survives-reload`：落盘后重新 `New-R56AttemptLedger`，计数保持（证明不随内存循环重置）。
- `RETRY-cap-enforced` ⭐：`MaxAttempts=2`，连续 3 次 `Register` 后 `Test-R56RetryAllowed` 必须为 `$false` 且 `reason='EXHAUSTED'`。**这是 R56-D-01 的回归断言。**
- `RETRY-not-reset-by-loop` ⭐：模拟「每次循环新建 ledger 对象但指向同一文件」，计数必须持续累计、不得回到 0。**这是 D-01 的根因断言。**
- `RETRY-transient-allowed`：`RATE_LIMIT` 且未超限 → 允许。
- `RETRY-business-denied`：`OTHER` 即使未超限也**不**允许重试。
- `CLASSIFY-*`：5 类瞬时可识别；普通文本为 `OTHER`。
- `TERMINAL-rejects-bad-enum`：非法 workerStatus / mainVerdict / integrationStatus 抛错。
- `TERMINAL-rejected-requires-reason`：`REJECTED` 无 reason 抛错。
- `TERMINAL-no-merged-for-rejected`：`REJECTED`+`MERGED` 抛错。
- `OUTCOME-skipped-not-success` ⭐：记录里含一个 `SKIPPED_DEPENDENCY_FAILED`，整体必须是 `FAIL`（不得 PASS）。**这是 R56-D-02 的回归断言。**
- `OUTCOME-all-accepted-passes`：全部 ACCEPTED/COMPLETE/MERGED → `PASS`。
- `OUTCOME-insufficient-evidence`：存在 `INSUFFICIENT_EVIDENCE` → 整体 `INSUFFICIENT_EVIDENCE`。
- `DEADLINE-rejects-zero`：`TimeoutSeconds=0` 抛错。
- `DEADLINE-exceeded`：`NowUtc` 超过 deadline 判 true。

### 测试协议
与 Worker A 完全相同，只是最后一行为 `R56-RETRY-SUMMARY failures=<n> total=<n>`。

---

## 交付方式（A、B 相同）

完成后，**最后一条消息**只输出一个 JSON 对象（放在 ```json 围栏里也可以）：

```json
{
  "status": "COMPLETE",
  "module": "<你写的 .psm1 相对路径>",
  "test": "<你写的测试相对路径>",
  "testSummaryLine": "<测试输出的 SUMMARY 行原文>",
  "testExitCode": 0,
  "functionCount": 9,
  "filesWritten": ["...", "..."],
  "notes": "<任何你需要 Main 知道的限制>"
}
```

如果无法完成，输出 `{"status":"FAILED","reason":"..."}`，并说明卡在哪一步。
**不要**谎报 COMPLETE——Main 会独立复跑你的测试并核对函数导出，谎报会被判 REJECTED。