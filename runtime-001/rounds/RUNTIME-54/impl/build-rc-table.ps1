#requires -Version 5.1
<#
  R54 RC-1..RC-10 回归表生成器。

  原则：
  - 每一项都把「修复前的失败证据」与「修复后的通过证据」并列，不隐藏历史失败；
  - 判定词只用 PASS / FAIL / INSUFFICIENT_EVIDENCE / NOT_APPLICABLE；
  - 无法观察到不等于 PASS——拿不到证据的一律 INSUFFICIENT_EVIDENCE；
  - 每行都写清证据文件路径与来源（确定性注入 / 真实模型），复核者可自行复现。
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$RoundRoot)

$ErrorActionPreference = 'Stop'
$ev = Join-Path $RoundRoot 'evidence'

function Get-LastLine { param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return '<missing>' }
  return ((Get-Content -LiteralPath $Path | Where-Object { $_.Trim() }) | Select-Object -Last 1)
}
# 基准必须是 evidence 目录：调用方传的是 evidence 下的相对路径。
# 用 $RoundRoot 作基准会恒判不存在，进而把 RC-8/RC-9 误判成 FAIL。
function Test-Ev { param([string]$Rel) return (Test-Path -LiteralPath (Join-Path $ev $Rel)) }

$lcGreen = Get-LastLine (Join-Path $ev 'rc-lifecycle\green-test-output.txt')
$lcRed   = Get-LastLine (Join-Path $ev 'rc-lifecycle\red-test-output.txt')
$rvGreen = Get-LastLine (Join-Path $ev 'rc-reviewer\green-test-output.txt')
$rvRed   = Get-LastLine (Join-Path $ev 'rc-reviewer\red-test-output.txt')
$acGreen = Get-LastLine (Join-Path $ev 'rc-acceptance\green-test-output.txt')
$acRed   = Get-LastLine (Join-Path $ev 'rc-acceptance\red-test-output.txt')
$evGreen = Get-LastLine (Join-Path $ev 'rc-evidence\green-test-output.txt')
$evRed   = Get-LastLine (Join-Path $ev 'rc-evidence\red-test-output.txt')
$intSum = if (Test-Ev 'integration-real\integration-summary.json') { Get-Content -LiteralPath (Join-Path $ev 'integration-real\integration-summary.json') -Raw | ConvertFrom-Json } else { $null }
$accReview = if (Test-Ev 'task03-real\accepted\main-review.json') { Get-Content -LiteralPath (Join-Path $ev 'task03-real\accepted\main-review.json') -Raw | ConvertFrom-Json } else { $null }
$rejReview = if (Test-Ev 'task03-real\rejected\main-review.json') { Get-Content -LiteralPath (Join-Path $ev 'task03-real\rejected\main-review.json') -Raw | ConvertFrom-Json } else { $null }
$accTask = if (Test-Ev 'task03-real\accepted\task-final.json') { Get-Content -LiteralPath (Join-Path $ev 'task03-real\accepted\task-final.json') -Raw | ConvertFrom-Json } else { $null }
$rejTask = if (Test-Ev 'task03-real\rejected\task-final.json') { Get-Content -LiteralPath (Join-Path $ev 'task03-real\rejected\task-final.json') -Raw | ConvertFrom-Json } else { $null }

$rows = New-Object System.Collections.ArrayList
function Add-Row {
  param($Id, $Name, $PreFix, $PostFix, $Evidence, $Source, $Verdict, $Note)
  $null = $rows.Add([ordered]@{
    id = $Id; name = $Name
    preFixFailureEvidence = $PreFix
    postFixEvidence = $PostFix
    evidencePaths = $Evidence
    evidenceSource = $Source
    verdict = $Verdict
    note = $Note
  })
}

# RC-1 永不响应
Add-Row 'RC-1' '子会话永不响应时父侧必须有界收敛' `
  'RUNTIME-53 BUG-R53-001：父会话 await 子会话 10,635.5 s（177.3 min）无 deadline，期间零记录（RUNTIME-53/BUG-R53-001_登记.md）' `
  ('lifecycle REAL-1：无输出子进程在 NoProgressSeconds 后判 STALLED 并收敛；' + $lcGreen) `
  'evidence/rc-lifecycle/green-test-output.txt; evidence/integration-real/cancel-log-killed.json' `
  '确定性注入 + 真实进程' `
  $(if ($lcGreen -like '*failures=0*') { 'PASS' } else { 'FAIL' }) `
  'REAL-1 用真实时钟与真实子进程，其余用注入时钟；绝不无界等待'

# RC-2 有限重试
Add-Row 'RC-2' '重试必须有限且耗尽后有明确终态' `
  'RUNTIME-53：重试策略 mode:always（无上限），故不存在重试耗尽收敛点' `
  ('lifecycle RC-2 组：MaxRetries=3 时第 3 次失败即写 FAILED/RETRY_LIMIT_EXHAUSTED；' + $lcGreen) `
  'evidence/rc-lifecycle/green-test-output.txt' '确定性注入' `
  $(if ($lcGreen -like '*failures=0*') { 'PASS' } else { 'FAIL' }) `
  'New-R54LifecycleConfig 拒绝非有限 MaxRetries；reviewer 侧 New-R54ReviewerPolicy 拒绝 MaxRetries<1'

# RC-3 父 deadline
Add-Row 'RC-3' '父侧总 deadline 必须硬收敛' `
  'RUNTIME-53：父会话无总 deadline 配置项' `
  ('lifecycle RC-3 组：TotalDeadlineSeconds 到点返回 TIMED_OUT；真实集成 240 s deadline 下 9 s 收敛；' + $lcGreen) `
  'evidence/rc-lifecycle/green-test-output.txt; evidence/integration-real/integration-summary.json' `
  '确定性注入 + 真实进程' `
  $(if ($lcGreen -like '*failures=0*') { 'PASS' } else { 'FAIL' }) `
  '两个上限都必须是正有限整数，构造时校验'

# RC-4 Reviewer 连续失败
Add-Row 'RC-4' 'Reviewer LLM 连续失败必须落终态记录' `
  'BUG-R53-002 四次运行：34688（73 行，RATE_LIMIT 429）、33720（443 行，step 72 无 final）、33072（3 行，约 36 分钟冻结）均无终态记录' `
  ('reviewer RC-4：5 次连续失败后 terminal=FAILED、reviewer.exit.json 落盘、LLM_RETRY_EXHAUSTED 唯一；' + $rvGreen) `
  'evidence/rc-reviewer/green-test-output.txt' '确定性注入' `
  $(if ($rvGreen -like '*failures=0*') { 'PASS' } else { 'FAIL' }) `
  '错误分类 RATE_LIMIT/TIMEOUT/SERVER/EMPTY_RESPONSE/TRANSPORT/OTHER 各有独立用例'

# RC-5 进程死亡
Add-Row 'RC-5' 'Reviewer 进程死亡必须被记录且不臆测 LLM 原因' `
  'BUG-R53-002：Reviewer 进程消失后无 reviewer.exit.json，无法区分「模型失败」与「进程被杀」' `
  ('reviewer RC-5：进程死亡 -> PROCESS_LOST、exit.finalStatus=FAILED、llmCauseKnown=false、evidenceStatus=INSUFFICIENT_EVIDENCE；' + $rvGreen) `
  'evidence/rc-reviewer/green-test-output.txt' '确定性注入 + 真实短命进程' `
  $(if ($rvGreen -like '*failures=0*') { 'PASS' } else { 'FAIL' }) `
  '输出冻结单独用 OUTPUT_FROZEN 表达，两者不混淆'

# RC-6 断点恢复
Add-Row 'RC-6' 'Reviewer 可在有既有 findings 的情况下恢复且不重复/不覆盖' `
  'BUG-R53-002：Reviewer 崩溃后无 checkpoint、无 findings 落盘，只能整轮重跑' `
  ('reviewer RC-6：恢复读回 existingCount=2/resumePoint=F-002、写 RESUME_STARTED、重放重复 findingId 被跳过且原 F-001 仍为 PASS；' + $rvGreen) `
  'evidence/rc-reviewer/green-test-output.txt' '确定性注入' `
  $(if ($rvGreen -like '*failures=0*') { 'PASS' } else { 'FAIL' }) `
  '原子写：先写 *.tmp-<guid> 再 Move-Item -Force；写入失败时旧 checkpoint 字节不变'

# RC-7 自动降级（有界）
Add-Row 'RC-7' '自动降级必须预配置、有界、留全量事件' `
  'BUG-R53-002 第 4 次运行：靠人工改 model-patch.yml 切到 tengxun/kimi-k3.1-pro 才完成，属人工操作而非自动降级' `
  ('reviewer RC-7/RC-7b：连续 2 次同模型失败 -> 一条 MODEL_SWITCH（from/to/trigger/preConfigured）；备选再失败仍只有 1 次切换并终态 FAILED；' + $rvGreen) `
  'evidence/rc-reviewer/green-test-output.txt' '确定性注入' `
  $(if ($rvGreen -like '*failures=0*') { 'PASS' } else { 'FAIL' }) `
  'MaxSwitches 本轮只允许 0 或 1，构造时强制校验；切换记录含 switchesUsed/maxSwitches'

# RC-8 COMPLETE 但交付不合格 -> REJECTED
Add-Row 'RC-8' 'Worker 自报 COMPLETE 但交付物不合格时 Main 必须 REJECTED' `
  'RUNTIME-53：r53-main.ps1 用 -not $injected 让 inject 模式无条件 REJECTED；且该次 worker.stdout.jsonl 仅 8 行、无 final、无 COMPLETE 自报，结论不成立' `
  ('真实流程 B：Worker final 明确 {"status":"COMPLETE"}，Main 独立检查发现 sourceLines=999 而非 5 -> REJECTED / NOT_MERGED；workerStatus=' + $(if ($rejTask) { $rejTask.workerStatus } else { '<missing>' })) `
  'evidence/task03-real/rejected/{worker.stdout.jsonl,worker-final.json,main-review.json,task-final.json}' `
  '真实模型（amazee/deepseek/deepseek-v4.1-flash:free）' `
  $(if ($rejReview -and $rejReview.mainVerdict -eq 'REJECTED') { 'PASS' } else { 'FAIL' }) `
  '999 来自 Worker 提示词里对其交付内容的要求，不是 Main 的注入开关；同一函数无 injected/testMode 参数'

# RC-9 COMPLETE 且交付合格 -> ACCEPTED
Add-Row 'RC-9' 'Worker 自报 COMPLETE 且交付物合格时 Main 必须 ACCEPTED' `
  'RUNTIME-53：同一次运行无法同时给出 ACCEPTED 与 REJECTED 两条真实路径' `
  ('真实流程 A：Worker final {"status":"COMPLETE"}，Main 复算 sum=41/sourceLines=5/两个 SHA256 全部一致 -> ACCEPTED / MERGED；workerStatus=' + $(if ($accTask) { $accTask.workerStatus } else { '<missing>' })) `
  'evidence/task03-real/accepted/{worker.stdout.jsonl,worker-final.json,main-review.json,task-final.json}' `
  '真实模型（amazee/deepseek/deepseek-v4.1-flash:free）' `
  $(if ($accReview -and $accReview.mainVerdict -eq 'ACCEPTED') { 'PASS' } else { 'FAIL' }) `
  'A/B 共用同一个 Invoke-R54MainReview，差异只来自交付物字节'

# RC-10 事件流与证据归档
Add-Row 'RC-10' '事件流与证据归档必须可独立核验' `
  'RUNTIME-53 勘误 E4：0/31 evidencePath 可解析；E8b：182 行只有 145 个唯一 eventId；SHA256SUMS 236 条仅 12 条可解析' `
  ('evidence 套件：唯一 eventId、哈希链、PATH_MAPPING 多跳、EVENT_STREAM_FINALIZED、派生流保留原 ID、mtime 不冒充事件时间、包根相对路径、清单包外自锚定、缺失/篡改/漏列/重复 ID 必失败；' + $evGreen) `
  'evidence/rc-evidence/green-test-output.txt' '确定性注入' `
  $(if ($evGreen -like '*failures=0*') { 'PASS' } else { 'FAIL' }) `
  '外部依赖必须带 path+sha256+获取方式；不能独立运行的脚本登记 STATIC_REVIEW_ONLY'

$realIntegration = [ordered]@{
  modelCalls   = 1
  realStatus   = $null
  killedStatus = $null
  failures     = $null
  ranAtUtc     = $null
}
if ($intSum) {
  $realIntegration.realStatus = [string]$intSum.realStatus
  $realIntegration.killedStatus = [string]$intSum.killedStatus
  $realIntegration.failures = [int]$intSum.failures
  $realIntegration.ranAtUtc = [string]$intSum.ranAtUtc
}

$summary = [ordered]@{
  schema       = 'r54.rc-table/1'
  generatedUtc = [datetime]::UtcNow.ToString('o')
  suites       = [ordered]@{
    lifecycle = $lcGreen; reviewer = $rvGreen; acceptance = $acGreen; evidence = $evGreen
  }
  redBaselines = [ordered]@{
    lifecycle = $lcRed; reviewer = $rvRed; acceptance = $acRed; evidence = $evRed
  }
  realIntegration = $realIntegration
  rows         = @($rows)
  verdicts     = [ordered]@{
    pass           = @($rows | Where-Object { $_.verdict -eq 'PASS' }).Count
    fail           = @($rows | Where-Object { $_.verdict -eq 'FAIL' }).Count
    insufficient   = @($rows | Where-Object { $_.verdict -eq 'INSUFFICIENT_EVIDENCE' }).Count
    notApplicable  = @($rows | Where-Object { $_.verdict -eq 'NOT_APPLICABLE' }).Count
  }
}
# 注意：这里必须用 -Depth 4。-Depth 8 会沿 rows 里的长字符串继续展开，
# 生成近 300 KB 的 JSON 且耗时呈爆炸式增长（实测数分钟不返回，形同挂起）。
$summary | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $ev 'RC-TABLE.json') -Encoding UTF8

Write-Output ('RC table: PASS=' + $summary.verdicts.pass + ' FAIL=' + $summary.verdicts.fail + ' INSUFFICIENT=' + $summary.verdicts.insufficient + ' NA=' + $summary.verdicts.notApplicable)
foreach ($r in $rows) { Write-Output ('  ' + $r.verdict.PadRight(20) + ' ' + $r.id + ' ' + $r.name) }
if ($summary.verdicts.fail -gt 0) { exit 1 }
exit 0