#requires -Version 5.1
<#
  Test-R56Retry.ps1 —— RUNTIME-56 Worker B 确定性测试（零模型调用、可离线重跑）

  覆盖 R56.Retry.psm1 的 9 个导出函数，并含本轮两个真实缺陷的回归反例：
    RETRY-cap-enforced      ⭐ R56-D-01：重试上限必须真的封顶
    RETRY-not-reset-by-loop ⭐ R56-D-01：每轮新建 ledger 对象计数不得回 0
    OUTCOME-skipped-not-success ⭐ R56-D-02：SKIPPED 子任务不得被算成成功

  输出协议：
    每条用例一行  PASS <id> :: <detail>   /   FAIL <id> :: <detail>
    末行          R56-RETRY-SUMMARY failures=<n> total=<n>
    结果同时落 $OutDir/test-output.json，失败 exit 1，全通过 exit 0
#>

[CmdletBinding()]
param(
  [string]$ModulePath,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $PSCommandPath
$roundRoot = Split-Path -Parent $scriptDir
if (-not $ModulePath) { $ModulePath = Join-Path $roundRoot 'impl\retry\R56.Retry.psm1' }
if (-not $OutDir) { $OutDir = Join-Path $roundRoot 'evidence\retry' }

$ModulePath = [IO.Path]::GetFullPath($ModulePath)
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (-not (Test-Path -LiteralPath $OutDir)) { $null = New-Item -ItemType Directory -Force -Path $OutDir }

$script:results = New-Object System.Collections.ArrayList
$script:failures = 0

function Add-Case {
  param(
    [Parameter(Mandatory)][string]$Id,
    [Parameter(Mandatory)][bool]$Pass,
    [string]$Detail = ''
  )
  $at = (Get-Date).ToUniversalTime().ToString('o')
  $null = $script:results.Add([ordered]@{
      id     = $Id
      pass   = $Pass
      detail = $Detail
      atUtc  = $at
    })
  if (-not $Pass) { $script:failures++ }
  $tag = if ($Pass) { 'PASS' } else { 'FAIL' }
  Write-Output ('{0} {1} :: {2}' -f $tag, $Id, $Detail)
}

# 断言工具：返回是否通过，并把实际值压进 detail，方便 Main 复跑时定位。
function Test-Condition {
  param([bool]$Condition, [string]$Detail)
  return $Condition
}

# 期望抛错的用例：返回 (threw, message)
function Invoke-ExpectThrow {
  param([Parameter(Mandatory)][scriptblock]$Action)
  try {
    $null = & $Action
    return [pscustomobject]@{ threw = $false; message = '' }
  } catch {
    return [pscustomobject]@{ threw = $true; message = $_.Exception.Message }
  }
}

$workDir = Join-Path $env:TEMP ('R56-retry-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Force -Path $workDir
$moduleName = $null

try {
  # ---------------- 模块加载 ----------------
  if (-not (Test-Path -LiteralPath $ModulePath)) { throw "module missing: $ModulePath" }
  # 用 -PassThru 拿到实际加载的模块对象，不依赖文件名/模块名（便于 Main 用副本复跑）
  $module = Import-Module $ModulePath -Force -PassThru -ErrorAction Stop |
    Select-Object -First 1
  if (-not $module) { throw "module failed to load: $ModulePath" }
  $moduleName = $module.Name

  $required = @(
    'New-R56AttemptLedger', 'Get-R56AttemptCount', 'Register-R56Attempt',
    'Test-R56RetryAllowed', 'Get-R56TransientCategory', 'New-R56TerminalRecord',
    'Get-R56RunOutcome', 'New-R56Deadline', 'Test-R56DeadlineExceeded'
  )
  $exported = @($module.ExportedFunctions.Keys)
  $missing = @($required | Where-Object { $exported -notcontains $_ })
  Add-Case 'MODULE-exports' ($missing.Count -eq 0) `
    ("module=$moduleName exported=$($exported.Count) missing=$($missing -join ',')")

  # =====================================================================
  # 1. 台账单调性
  # =====================================================================
  $ledgerPath = Join-Path $workDir 'ledger-monotonic.json'
  $ledger = New-R56AttemptLedger -LedgerPath $ledgerPath
  $nums = @()
  foreach ($i in 1..5) {
    $nums += Register-R56Attempt -Ledger $ledger -TaskId 'T-MONO' -Category 'RATE_LIMIT'
  }
  $count = Get-R56AttemptCount -Ledger $ledger -TaskId 'T-MONO'
  Add-Case 'LEDGER-monotonic' (($nums -join ',') -eq '1,2,3,4,5' -and $count -eq 5) `
    ("attemptNumbers=$($nums -join ',') count=$count expect count=5")

  # =====================================================================
  # 2. 重新加载后计数保持（不随进程/对象重建重置）
  # =====================================================================
  $reloadLedger = New-R56AttemptLedger -LedgerPath $ledgerPath
  $reloadCount = Get-R56AttemptCount -Ledger $reloadLedger -TaskId 'T-MONO'
  Add-Case 'LEDGER-survives-reload' ($reloadCount -eq 5) `
    ("reloadedCount=$reloadCount expect=5 file=$ledgerPath")

  # 另一个任务在既有台账里必须从 1 开始，不受其他任务计数影响
  $otherFirst = Register-R56Attempt -Ledger $reloadLedger -TaskId 'T-OTHER' -Category 'TIMEOUT'
  $monoAfter = Get-R56AttemptCount -Ledger $reloadLedger -TaskId 'T-MONO'
  Add-Case 'LEDGER-per-task-isolated' ($otherFirst -eq 1 -and $monoAfter -eq 5) `
    ("otherFirst=$otherFirst monoStill=$monoAfter")

  # =====================================================================
  # 3. ⭐ R56-D-01 回归：重试上限必须真的封顶
  # =====================================================================
  $capPath = Join-Path $workDir 'ledger-cap.json'
  $capLedger = New-R56AttemptLedger -LedgerPath $capPath
  $maxAttempts = 2
  # 先记满 2 次（都在上限内），第 3 次记完后必须判定为耗尽
  $c1 = Register-R56Attempt -Ledger $capLedger -TaskId 'T-CAP' -Category 'RATE_LIMIT'
  $c2 = Register-R56Attempt -Ledger $capLedger -TaskId 'T-CAP' -Category 'RATE_LIMIT'
  $allowedAt2 = (Test-R56RetryAllowed -LedgerPath $capPath -TaskId 'T-CAP' -MaxAttempts $maxAttempts -Category 'RATE_LIMIT')
  $c3 = Register-R56Attempt -Ledger $capLedger -TaskId 'T-CAP' -Category 'RATE_LIMIT'
  $allowedAt3 = (Test-R56RetryAllowed -LedgerPath $capPath -TaskId 'T-CAP' -MaxAttempts $maxAttempts -Category 'RATE_LIMIT')

  $capOk = ($c1 -eq 1 -and $c2 -eq 2 -and $c3 -eq 3) -and
           ($allowedAt2.allowed -eq $false) -and
           ($allowedAt2.reason -eq 'EXHAUSTED') -and
           ($allowedAt3.allowed -eq $false) -and
           ($allowedAt3.reason -eq 'EXHAUSTED') -and
           ([int]$allowedAt3.attempts -eq 3)
  Add-Case 'RETRY-cap-enforced' $capOk `
    ("attempts=$c1,$c2,$c3 at2.allowed=$($allowedAt2.allowed)/$($allowedAt2.reason) at3.allowed=$($allowedAt3.allowed)/$($allowedAt3.reason) expect both False/EXHAUSTED (max=$maxAttempts)")

  # 即使分类是瞬时类别，超限也必须拒绝（分类不能绕过上限）
  $capRate = Test-R56RetryAllowed -LedgerPath $capPath -TaskId 'T-CAP' -MaxAttempts 5 -Category 'RATE_LIMIT'
  $capDenied = Test-R56RetryAllowed -LedgerPath $capPath -TaskId 'T-CAP' -MaxAttempts $maxAttempts -Category 'RATE_LIMIT'
  Add-Case 'RETRY-cap-independent-of-category' ($capRate.allowed -eq $true -and $capDenied.allowed -eq $false) `
    ("raisedCapAllowed=$($capRate.allowed) originalCapAllowed=$($capDenied.allowed)")

  # =====================================================================
  # 4. ⭐ R56-D-01 根因回归：每轮新建 ledger 对象不得让计数回到 0
  # =====================================================================
  $loopPath = Join-Path $workDir 'ledger-loop.json'
  $loopCounts = New-Object System.Collections.ArrayList
  $loopRounds = 6
  for ($round = 1; $round -le $loopRounds; $round++) {
    # 模拟 R55 的 while/foreach：每轮都重新 New-R56AttemptLedger，且每轮都注册一次
    $fresh = New-R56AttemptLedger -LedgerPath $loopPath
    $n = Register-R56Attempt -Ledger $fresh -TaskId 'T-LOOP' -Category 'RATE_LIMIT'
    $null = $loopCounts.Add([int64]$n)
  }
  $expectedSeq = (1..$loopRounds) -join ','
  $actualSeq = ($loopCounts -join ',')
  $loopTrivial = (($loopCounts | Sort-Object -Unique).Count -eq 1) -and ([int64]$loopCounts[0] -eq 1)

  # 上限 3、每轮新建 ledger 对象指向同一文件：允许次数必须恰好 3 次，之后一律拒绝。
  # 若计数真的被循环重置（D-01 症状），这里会每轮都 allow，allowedTrueCount 会等于轮数。
  $loopCapPath = Join-Path $workDir 'ledger-loop-cap.json'
  $loopAllowed = New-Object System.Collections.ArrayList
  for ($round = 1; $round -le $loopRounds; $round++) {
    $fresh2 = New-R56AttemptLedger -LedgerPath $loopCapPath
    $decision = Test-R56RetryAllowed -LedgerPath $loopCapPath -TaskId 'T-LOOPCAP' -MaxAttempts 3 -Category 'RATE_LIMIT'
    $null = $loopAllowed.Add([bool]$decision.allowed)
    $null = Register-R56Attempt -Ledger $fresh2 -TaskId 'T-LOOPCAP' -Category 'RATE_LIMIT'
  }
  $allowedTrueCount = @($loopAllowed | Where-Object { $_ }).Count
  $loopOk = (($actualSeq -eq $expectedSeq) -and (-not $loopTrivial) -and ($allowedTrueCount -eq 3))
  Add-Case 'RETRY-not-reset-by-loop' $loopOk `
    ("freshLedgerEachRound counts=$actualSeq expect=$expectedSeq allowedTrueCount=$allowedTrueCount expect=3 (cap=3, rounds=$loopRounds)")

  # =====================================================================
  # 5. ⭐ 反例：不持久化就无法封顶 —— 证明台账必须落盘
  # =====================================================================
  $volatilePath = Join-Path $workDir 'ledger-volatile.json'
  $volatileLedger = New-R56AttemptLedger -LedgerPath $volatilePath
  for ($i = 1; $i -le 5; $i++) { $null = Register-R56Attempt -Ledger $volatileLedger -TaskId 'T-VOL' -Category 'SERVER' }
  $volatileStateOnDisk = (Get-Content -LiteralPath $volatilePath -Raw -Encoding UTF8 | ConvertFrom-Json)
  $onDisk = [int64]$volatileStateOnDisk.attempts.'T-VOL'
  $volatileCheck = Test-R56RetryAllowed -LedgerPath $volatilePath -TaskId 'T-VOL' -MaxAttempts 3 -Category 'SERVER'
  Add-Case 'LEDGER-state-is-persisted' ($onDisk -eq 5 -and $volatileCheck.allowed -eq $false) `
    ("onDiskAttempts=$onDisk diskDenied=$(-not $volatileCheck.allowed) reason=$($volatileCheck.reason)")

  # 分类不匹配 (NOT_TRANSIENT)
  $transPath = Join-Path $workDir 'ledger-transient.json'
  $transLedger = New-R56AttemptLedger -LedgerPath $transPath
  $null = Register-R56Attempt -Ledger $transLedger -TaskId 'T-TR' -Category 'RATE_LIMIT'
  $tr = Test-R56RetryAllowed -LedgerPath $transPath -TaskId 'T-TR' -MaxAttempts 3 -Category 'RATE_LIMIT'
  Add-Case 'RETRY-transient-allowed' ($tr.allowed -eq $true -and $tr.reason -eq 'ALLOWED') `
    ("category=RATE_LIMIT attempts=$($tr.attempts)/$($tr.maxAttempts) allowed=$($tr.allowed) reason=$($tr.reason)")

  $null = Register-R56Attempt -Ledger $transLedger -TaskId 'T-BIZ' -Category 'OTHER'
  $biz = Test-R56RetryAllowed -LedgerPath $transPath -TaskId 'T-BIZ' -MaxAttempts 5 -Category 'OTHER'
  Add-Case 'RETRY-business-denied' ($biz.allowed -eq $false -and $biz.reason -eq 'NOT_TRANSIENT') `
    ("category=OTHER attempts=$($biz.attempts)/$($biz.maxAttempts) allowed=$($biz.allowed) reason=$($biz.reason)")

  # =====================================================================
  # 6. 瞬时故障分类
  # =====================================================================
  $classCases = [ordered]@{
    'CLASSIFY-rate-limit'      = @{ text = 'dsh: RATE_LIMIT: 429: {"code":429,"message":"provider capacity is exhausted"}'; want = 'RATE_LIMIT' }
    'CLASSIFY-timeout'         = @{ text = 'request timed out after 120000ms'; want = 'TIMEOUT' }
    'CLASSIFY-server'          = @{ text = 'upstream returned HTTP 503 service unavailable'; want = 'SERVER' }
    'CLASSIFY-empty-response'  = @{ text = 'model returned an empty response body'; want = 'EMPTY_RESPONSE' }
    'CLASSIFY-transport'       = @{ text = 'Error: read ECONNRESET (socket hang up)'; want = 'TRANSPORT' }
    'CLASSIFY-other'           = @{ text = 'checks failed: status expected COMPLETE got FAILED'; want = 'OTHER' }
    'CLASSIFY-empty-text'      = @{ text = ''; want = 'OTHER' }
  }
  foreach ($id in $classCases.Keys) {
    $case = $classCases[$id]
    $got = Get-R56TransientCategory -StderrText $case.text
    Add-Case $id ($got -eq $case.want) ("got=$got want=$($case.want) text='$($case.text)'")
  }

  # =====================================================================
  # 7. 终态记录：枚举硬校验与不变量
  # =====================================================================
  $good = New-R56TerminalRecord -TaskId 'T-OK' -WorkerStatus 'COMPLETE' -MainVerdict 'ACCEPTED' `
    -IntegrationStatus 'MERGED' -Reason 'all checks passed'
  $goodOk = ($good.workerStatus -eq 'COMPLETE' -and $good.mainVerdict -eq 'ACCEPTED' -and
             $good.integrationStatus -eq 'MERGED' -and $good.taskId -eq 'T-OK')
  Add-Case 'TERMINAL-accepts-valid' $goodOk `
    ("worker=$($good.workerStatus) verdict=$($good.mainVerdict) integration=$($good.integrationStatus)")

  $badWs = Invoke-ExpectThrow { New-R56TerminalRecord -TaskId 'T-BAD' -WorkerStatus 'SUCCEEDED' -MainVerdict 'ACCEPTED' -IntegrationStatus 'MERGED' }
  $badMv = Invoke-ExpectThrow { New-R56TerminalRecord -TaskId 'T-BAD' -WorkerStatus 'COMPLETE' -MainVerdict 'PASS' -IntegrationStatus 'NOT_MERGED' }
  $badInt = Invoke-ExpectThrow { New-R56TerminalRecord -TaskId 'T-BAD' -WorkerStatus 'COMPLETE' -MainVerdict 'ACCEPTED' -IntegrationStatus 'INTEGRATED' }
  Add-Case 'TERMINAL-rejects-bad-enum' ($badWs.threw -and $badMv.threw -and $badInt.threw) `
    ("badWorkerStatus.threw=$($badWs.threw) badMainVerdict.threw=$($badMv.threw) badIntegration.threw=$($badInt.threw)")

  $noReason = Invoke-ExpectThrow { New-R56TerminalRecord -TaskId 'T-NR' -WorkerStatus 'FAILED' -MainVerdict 'REJECTED' -IntegrationStatus 'NOT_MERGED' }
  $emptyReason = Invoke-ExpectThrow { New-R56TerminalRecord -TaskId 'T-NR' -WorkerStatus 'FAILED' -MainVerdict 'REJECTED' -IntegrationStatus 'NOT_MERGED' -Reason '   ' }
  Add-Case 'TERMINAL-rejected-requires-reason' ($noReason.threw -and $emptyReason.threw) `
    ("missingReason.threw=$($noReason.threw) blankReason.threw=$($emptyReason.threw)")

  $mergedRejected = Invoke-ExpectThrow { New-R56TerminalRecord -TaskId 'T-MR' -WorkerStatus 'FAILED' -MainVerdict 'REJECTED' -IntegrationStatus 'MERGED' -Reason 'x' }
  $mergedInsuff = Invoke-ExpectThrow { New-R56TerminalRecord -TaskId 'T-MI' -WorkerStatus 'INCOMPLETE' -MainVerdict 'INSUFFICIENT_EVIDENCE' -IntegrationStatus 'MERGED' }
  Add-Case 'TERMINAL-no-merged-for-rejected' ($mergedRejected.threw -and $mergedInsuff.threw) `
    ("rejected+MERGED.threw=$($mergedRejected.threw) insufficient+MERGED.threw=$($mergedInsuff.threw)")

  $skippedMerged = Invoke-ExpectThrow { New-R56TerminalRecord -TaskId 'T-SM' -WorkerStatus 'INCOMPLETE' -MainVerdict 'ACCEPTED' -IntegrationStatus 'MERGED' -SkippedCode 'SKIPPED_DEADLOCK_GUARD' }
  Add-Case 'TERMINAL-skipped-cannot-be-accepted' $skippedMerged.threw `
    ("skipped+ACCEPTED+MERGED.threw=$($skippedMerged.threw)")

  # =====================================================================
  # 8. ⭐ R56-D-02 回归：SKIPPED 不得算成功
  # =====================================================================
  # 8a 正规终态记录：一个达标 + 一个 SKIPPED_DEPENDENCY_FAILED
  $recOk = New-R56TerminalRecord -TaskId 'task-a' -WorkerStatus 'COMPLETE' -MainVerdict 'ACCEPTED' `
    -IntegrationStatus 'MERGED' -Reason 'checks passed'
  $recSkipped = New-R56TerminalRecord -TaskId 'task-b' -WorkerStatus 'INCOMPLETE' -MainVerdict 'INSUFFICIENT_EVIDENCE' `
    -IntegrationStatus 'NOT_MERGED' -SkippedCode 'SKIPPED_DEPENDENCY_FAILED' -Reason 'dependency ghost not found'
  $outSkipped = Get-R56RunOutcome -Records @($recOk, $recSkipped)
  $blockersHasSkip = @($outSkipped.blockers | Where-Object { $_ -match 'SKIPPED' }).Count -gt 0
  Add-Case 'OUTCOME-skipped-not-success' ($outSkipped.overall -eq 'FAIL' -and $blockersHasSkip -and [int]$outSkipped.counts.skipped -eq 1) `
    ("overall=$($outSkipped.overall) expect=FAIL skippedCount=$($outSkipped.counts.skipped) blockers=$($outSkipped.blockers -join ',')")

  # 8b 复刻 R55 的真实形状：SKIPPED 结果对象**根本没有 mainVerdict**
  #    旧聚合用 Where mainVerdict -eq REJECTED 抓不到它 -> 零失败 -> 被报 MERGED。这里必须 FAIL。
  $r55Shape = [pscustomobject]@{
    taskId = 'task-legacy'
    status = 'SKIPPED_DEPENDENCY_FAILED'
    accepted = $false
  }
  $outLegacy = Get-R56RunOutcome -Records @($recOk, $r55Shape)
  $legacyBlockers = @($outLegacy.blockers | Where-Object { $_ -match 'SKIPPED' }).Count -gt 0
  Add-Case 'OUTCOME-legacy-skipped-without-verdict-fails' ($outLegacy.overall -eq 'FAIL' -and $legacyBlockers) `
    ("overall=$($outLegacy.overall) skippedBlockerPresent=$legacyBlockers legacyRecordHasNoMainVerdict=$(-not ($r55Shape.PSObject.Properties['mainVerdict'])) blockers=$($outLegacy.blockers -join ',')")

  # 8c DISPATCH_FAILED 也不得被当成成功
  $dispatchFailed = [pscustomobject]@{ taskId = 'task-df'; status = 'DISPATCH_FAILED'; workerStatus = 'FAILED' }
  $outDf = Get-R56RunOutcome -Records @($recOk, $dispatchFailed)
  Add-Case 'OUTCOME-dispatch-failed-not-success' ($outDf.overall -eq 'FAIL' -and $outDf.failureCount -ge 1) `
    ("overall=$($outDf.overall) expect=FAIL failureCount=$($outDf.failureCount) blockers=$($outDf.blockers -join ',')")

  # =====================================================================
  # 9. 全通过 / 证据不足
  # =====================================================================
  $recOk2 = New-R56TerminalRecord -TaskId 'task-c' -WorkerStatus 'COMPLETE' -MainVerdict 'ACCEPTED' `
    -IntegrationStatus 'MERGED' -Reason 'ok'
  $outPass = Get-R56RunOutcome -Records @($recOk, $recOk2)
  Add-Case 'OUTCOME-all-accepted-passes' ($outPass.overall -eq 'PASS' -and [int]$outPass.counts.passed -eq 2 -and $outPass.blockers.Count -eq 0) `
    ("overall=$($outPass.overall) passed=$($outPass.counts.passed) blockers=$($outPass.blockers.Count)")

  $recInsuff = New-R56TerminalRecord -TaskId 'task-d' -WorkerStatus 'INCOMPLETE' -MainVerdict 'INSUFFICIENT_EVIDENCE' `
    -IntegrationStatus 'NOT_MERGED' -Reason 'missing evidence fields'
  $outInsuff = Get-R56RunOutcome -Records @($recOk, $recInsuff)
  Add-Case 'OUTCOME-insufficient-evidence' ($outInsuff.overall -eq 'INSUFFICIENT_EVIDENCE' -and [int]$outInsuff.counts.insufficientEvidence -eq 1) `
    ("overall=$($outInsuff.overall) insufficient=$($outInsuff.counts.insufficientEvidence) blockers=$($outInsuff.blockers -join ',')")

  # 缺 mainVerdict 必须降级成证据不足，而不是被当成通过（D-02 的同源漏洞）
  $recNoVerdict = [pscustomobject]@{ taskId = 'task-e'; workerStatus = 'COMPLETE' }
  $outNoVerdict = Get-R56RunOutcome -Records @($recNoVerdict)
  Add-Case 'OUTCOME-missing-verdict-not-pass' ($outNoVerdict.overall -eq 'INSUFFICIENT_EVIDENCE') `
    ("overall=$($outNoVerdict.overall) expect=INSUFFICIENT_EVIDENCE")
  Add-Case 'OUTCOME-empty-records-not-pass' ((Get-R56RunOutcome -Records @()).overall -eq 'INSUFFICIENT_EVIDENCE') `
    ("overall=$((Get-R56RunOutcome -Records @()).overall) expect=INSUFFICIENT_EVIDENCE")

  # =====================================================================
  # 10. Deadline：禁止无界等待
  # =====================================================================
  $z1 = Invoke-ExpectThrow { New-R56Deadline -StartUtc ([datetime]::UtcNow) -TimeoutSeconds 0 -NoProgressSeconds 60 }
  $z2 = Invoke-ExpectThrow { New-R56Deadline -StartUtc ([datetime]::UtcNow) -TimeoutSeconds 60 -NoProgressSeconds 0 }
  $z3 = Invoke-ExpectThrow { New-R56Deadline -StartUtc ([datetime]::UtcNow) -TimeoutSeconds -5 -NoProgressSeconds -5 }
  Add-Case 'DEADLINE-rejects-zero' ($z1.threw -and $z2.threw -and $z3.threw) `
    ("timeout0.threw=$($z1.threw) noprogress0.threw=$($z2.threw) negative.threw=$($z3.threw)")

  $start = [datetime]::UtcNow
  $d = New-R56Deadline -StartUtc $start -TimeoutSeconds 30 -NoProgressSeconds 10
  $before = Test-R56DeadlineExceeded -Deadline $d -NowUtc $start.AddSeconds(29)
  $after = Test-R56DeadlineExceeded -Deadline $d -NowUtc $start.AddSeconds(31)
  $atBoundary = Test-R56DeadlineExceeded -Deadline $d -NowUtc $start.AddSeconds(30)
  Add-Case 'DEADLINE-exceeded' (($before -eq $false) -and ($after -eq $true) -and ($atBoundary -eq $false)) `
    ("at29=$before at31=$after atBoundary30=$atBoundary expect False/True/False")

  $d2 = New-R56Deadline -StartUtc $start -TimeoutSeconds 1 -NoProgressSeconds 1
  Add-Case 'DEADLINE-now-honoured' ((Test-R56DeadlineExceeded -Deadline $d2 -NowUtc $start.AddSeconds(2)) -eq $true) `
    ("timeout1s at+2s exceeded=$((Test-R56DeadlineExceeded -Deadline $d2 -NowUtc $start.AddSeconds(2)))")

  # =====================================================================
  # 11. 首次派发许可与「重试许可」必须解耦（Main 集成阶段发现的真实缺陷）
  #     把首次许可耦合到瞬时分类，会让 OTHER 类任务连第一次都派发不出去。
  # =====================================================================
  $freshLedger = Join-Path $workDir 'first-attempt-ledger.json'
  $firstOther = Test-R56RetryAllowed -LedgerPath $freshLedger -TaskId 'first-other' -MaxAttempts 3 -Category 'OTHER'
  Add-Case 'RETRY-first-attempt-allowed-for-business' ($firstOther.allowed -eq $true -and $firstOther.reason -eq 'FIRST_ATTEMPT' -and [int]$firstOther.attempts -eq 0) `
    ("allowed=$($firstOther.allowed) reason=$($firstOther.reason) attempts=$($firstOther.attempts) expect allowed/ FIRST_ATTEMPT /0")

  # 首次之后，业务类失败仍然不得重试——不能因为放开首次就把「不重试业务失败」也放开。
  $lfb = New-R56AttemptLedger -LedgerPath $freshLedger
  $null = Register-R56Attempt -Ledger $lfb -TaskId 'first-other' -Category 'OTHER'
  $secondOther = Test-R56RetryAllowed -LedgerPath $freshLedger -TaskId 'first-other' -MaxAttempts 3 -Category 'OTHER'
  Add-Case 'RETRY-business-still-not-retried-after-first' ($secondOther.allowed -eq $false -and $secondOther.reason -eq 'NOT_TRANSIENT') `
    ("allowed=$($secondOther.allowed) reason=$($secondOther.reason) attempts=$($secondOther.attempts) expect False/NOT_TRANSIENT/1")

  # 首次许可同样不能绕过上限：上限为 0 时仍必须拒绝。
  $zeroCapThrew = $false
  try { $null = Test-R56RetryAllowed -LedgerPath $freshLedger -TaskId 'x' -MaxAttempts 0 -Category 'OTHER' } catch { $zeroCapThrew = $true }
  Add-Case 'RETRY-first-attempt-cannot-bypass-cap' $zeroCapThrew ("maxAttempts=0 threw=$zeroCapThrew expect True")
}
catch {
  Add-Case 'HARNESS-unhandled-error' $false ("$($_.Exception.Message) @ $($_.InvocationInfo.PositionMessage)")
}
finally {
  try { if ($moduleName) { Remove-Module -Name $moduleName -Force -ErrorAction SilentlyContinue } } catch { }
  try { if (Test-Path -LiteralPath $workDir) { Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
}

# ---------------- 汇总与落盘 ----------------
$total = $script:results.Count
$failures = $script:failures
$summaryLine = 'R56-RETRY-SUMMARY failures={0} total={1}' -f $failures, $total

$payload = [ordered]@{
  schema   = 'r56.test-output/1'
  suite    = 'retry'
  module   = $ModulePath
  ranAtUtc = (Get-Date).ToUniversalTime().ToString('o')
  failures = $failures
  total    = $total
  summary  = $summaryLine
  results  = @($script:results)
}
$jsonPath = Join-Path $OutDir 'test-output.json'
$json = $payload | ConvertTo-Json -Depth 10
[IO.File]::WriteAllText($jsonPath, $json, (New-Object Text.UTF8Encoding($false)))

Write-Output $summaryLine
Write-Output ('RESULT-JSON ' + $jsonPath)
if ($failures -gt 0) { exit 1 } else { exit 0 }