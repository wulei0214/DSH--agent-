#requires -Version 5.1
<#
  RUNTIME-55 Main Orchestrator 确定性测试（TASK-02）。

  用确定性派发模拟器（tests/fixtures/Invoke-R55SimulatedWorker.ps1）验证 Main 自身的编排逻辑，
  不消耗模型额度、不依赖真实账号。核心主张：
    * NO_SPLIT / SINGLE_WORKER / MULTI_AGENT 三种拆分决策都成立；
    * 阶段屏障 dependsOn 生效，依赖失败的下游被 SKIP 而不是空转；
    * 多 Worker 冲突被汇总，而不是被某个 Worker 覆盖；
    * Worker 自报 COMPLETE 但值不符 -> Main REJECTED（三态分离）；
    * 空响应/非零退出 -> 不判 ACCEPTED，不无限等待；
    * 每个子任务有独立契约，契约哈希在派发前冻结。
#>
[CmdletBinding()]
param(
  [string]$RoundRoot,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $RoundRoot) { $RoundRoot = [IO.Path]::GetFullPath((Join-Path $scriptRoot '..')) }
if (-not $OutDir) { $OutDir = Join-Path $RoundRoot 'evidence\rc-orchestrator' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$results = New-Object System.Collections.ArrayList
$script:failures = 0
function Add-Result {
  param([string]$Id, [bool]$Pass, [string]$Detail)
  $null = $results.Add([ordered]@{ id = $Id; pass = $Pass; detail = $Detail; atUtc = (Get-Date).ToUniversalTime().ToString('o') })
  if (-not $Pass) { $script:failures++ }
  Write-Output (('{0} {1} :: {2}' -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Id, $Detail))
}
function Write-Summary {
  $summary = [ordered]@{ schema = 1; ranAtUtc = (Get-Date).ToUniversalTime().ToString('o'); failures = $script:failures; total = $results.Count; results = $results }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'test-output.json') -Encoding UTF8
  Write-Output ('R55-ORCHESTRATOR-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
}

$mainScript = Join-Path $RoundRoot 'impl\Invoke-R55Main.ps1'
$simScript = Join-Path $scriptRoot 'fixtures\Invoke-R55SimulatedWorker.ps1'
if (-not (Test-Path -LiteralPath $mainScript)) { Add-Result 'MAIN-SCRIPT' $false $mainScript; Write-Summary; exit 2 }
if (-not (Test-Path -LiteralPath $simScript)) { Add-Result 'SIM-SCRIPT' $false $simScript; Write-Summary; exit 2 }
Add-Result 'MAIN-SCRIPT-EXISTS' $true $mainScript
Add-Result 'SIM-SCRIPT-EXISTS' $true $simScript

$work = Join-Path $OutDir ('work-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null

function New-InputDir {
  param([string]$Name, [hashtable]$Expected = @{})
  $d = Join-Path $work ('in-' + $Name)
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  Set-Content -LiteralPath (Join-Path $d 'data.md') -Value ('# ' + $Name) -Encoding UTF8
  if ($Expected.Count -gt 0) {
    Set-Content -LiteralPath (Join-Path $d 'expected.json') -Value ($Expected | ConvertTo-Json) -Encoding UTF8
  }
  return $d
}

function Invoke-Main {
  param([string]$TaskFile, [string]$RunId, [int]$MaxParallel = 2)
  $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $mainScript `
    -TaskFile $TaskFile -RoundRoot (Join-Path $work 'round') -MainRunId $RunId `
    -MaxParallel $MaxParallel -DispatcherScript $simScript 2>&1
  $code = $LASTEXITCODE
  $summaryPath = Join-Path $work ('round\evidence\main-runs\' + $RunId + '\main-run-summary.json')
  $summary = $null
  if (Test-Path -LiteralPath $summaryPath) { $summary = ([System.IO.File]::ReadAllText($summaryPath,[System.Text.Encoding]::UTF8) | ConvertFrom-Json) }
  return [pscustomobject]@{ exitCode = $code; output = @($out | ForEach-Object { [string]$_ }); summary = $summary; summaryPath = $summaryPath }
}

# ---------------------------------------------------------------- A. NO_SPLIT：Main 自己做，不派发
$taskA = Join-Path $work 'task-nosplit.json'
@{
  taskId = 'NOSPLIT-1'; objective = 'answer directly'; splitDecision = 'NO_SPLIT'; subtasks = @()
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $taskA -Encoding UTF8
$rA = Invoke-Main -TaskFile $taskA -RunId 'run-nosplit'
Add-Result 'NO_SPLIT-exit-zero' ($rA.exitCode -eq 0) ('exit=' + $rA.exitCode)
Add-Result 'NO_SPLIT-dispatched-zero' ($null -ne $rA.summary -and $rA.summary.dispatchedCount -eq 0) ('dispatched=' + $(if ($rA.summary) { $rA.summary.dispatchedCount } else { 'null' }))
Add-Result 'NO_SPLIT-decision-recorded' ($rA.summary.splitDecision -eq 'NO_SPLIT') ('decision=' + $rA.summary.splitDecision)

# ---------------------------------------------------------------- B. SINGLE_WORKER 正常
$inB = New-InputDir 'b' -Expected @{ sum = 41; sourceLines = 5 }
$taskB = Join-Path $work 'task-single.json'
@{
  taskId = 'SINGLE-1'; objective = 'sum inputs'; splitDecision = 'SINGLE_WORKER'
  subtasks = @(@{
    id = 'B1'; objective = 'sum'; inputRoot = $inB; prompt = 'compute sum [BEHAVIOR:complete_good]'
    checks = @(
      @{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }
      @{ id = 'c.lines'; kind = 'jsonFieldEquals'; field = 'sourceLines'; value = 5 }
    )
    timeoutSeconds = 60; noProgressSeconds = 60
  })
} | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $taskB -Encoding UTF8
$rB = Invoke-Main -TaskFile $taskB -RunId 'run-single'
Add-Result 'SINGLE-exit-zero' ($rB.exitCode -eq 0) ('exit=' + $rB.exitCode)
$b1 = $rB.summary.results | Where-Object { $_.id -eq 'B1' }
Add-Result 'SINGLE-accepted' ($b1.mainVerdict -eq 'ACCEPTED') ('verdict=' + $b1.mainVerdict + ' reason=' + $b1.rejectReason)
Add-Result 'SINGLE-integration-merged' ($b1.integrationStatus -eq 'MERGED') ('integration=' + $b1.integrationStatus)
Add-Result 'SINGLE-worker-complete' ($b1.workerStatus -eq 'COMPLETE') ('worker=' + $b1.workerStatus)
Add-Result 'SINGLE-contract-sha-frozen' ((-not [string]::IsNullOrWhiteSpace($b1.contractSha256)) -and $b1.contractSha256.Length -eq 64) ('sha=' + $b1.contractSha256)

# ---------------------------------------------------------------- C. Worker 自报 COMPLETE 但值不符 -> REJECTED
$inC = New-InputDir 'c'
$taskC = Join-Path $work 'task-wrong.json'
@{
  taskId = 'WRONG-1'; objective = 'sum'; splitDecision = 'SINGLE_WORKER'
  subtasks = @(@{
    id = 'C1'; objective = 'sum'; inputRoot = $inC; prompt = 'compute [BEHAVIOR:complete_wrong]'
    checks = @(
      @{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }
      @{ id = 'c.lines'; kind = 'jsonFieldEquals'; field = 'sourceLines'; value = 5 }
    )
    timeoutSeconds = 60; noProgressSeconds = 60
  })
} | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $taskC -Encoding UTF8
$rC = Invoke-Main -TaskFile $taskC -RunId 'run-wrong'
$c1 = $rC.summary.results | Where-Object { $_.id -eq 'C1' }
Add-Result 'WRONG-worker-says-complete' ($c1.workerStatus -eq 'COMPLETE') ('worker=' + $c1.workerStatus)
Add-Result 'WRONG-main-rejects' ($c1.mainVerdict -eq 'REJECTED') ('verdict=' + $c1.mainVerdict)
Add-Result 'WRONG-not-merged' ($c1.integrationStatus -eq 'NOT_MERGED') ('integration=' + $c1.integrationStatus)
Add-Result 'WRONG-exit-nonzero' ($rC.exitCode -ne 0) ('exit=' + $rC.exitCode)
Add-Result 'WRONG-reason-names-lines' ($c1.rejectReason -match 'sourceLines|c\.lines') ('reason=' + $c1.rejectReason)

# ---------------------------------------------------------------- D. 空响应 & 非零退出：不判 ACCEPTED
$inD = New-InputDir 'd'
$taskD = Join-Path $work 'task-fail.json'
@{
  taskId = 'FAIL-1'; objective = 'sum'; splitDecision = 'SINGLE_WORKER'
  subtasks = @(
    @{ id = 'D-empty'; objective = 'x'; inputRoot = $inD; prompt = 'go [BEHAVIOR:empty]'
       checks = @(@{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }); timeoutSeconds = 60; noProgressSeconds = 60 }
    @{ id = 'D-nonzero'; objective = 'x'; inputRoot = $inD; prompt = 'go [BEHAVIOR:nonzero]'
       checks = @(@{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }); timeoutSeconds = 60; noProgressSeconds = 60 }
  )
} | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $taskD -Encoding UTF8
$rD = Invoke-Main -TaskFile $taskD -RunId 'run-fail' -MaxParallel 2
$dEmpty = $rD.summary.results | Where-Object { $_.id -eq 'D-empty' }
$dNonzero = $rD.summary.results | Where-Object { $_.id -eq 'D-nonzero' }
Add-Result 'FAIL-empty-not-accepted' ($dEmpty.mainVerdict -ne 'ACCEPTED') ('verdict=' + $dEmpty.mainVerdict + ' status=' + $dEmpty.status)
Add-Result 'FAIL-nonzero-not-accepted' ($dNonzero.mainVerdict -ne 'ACCEPTED') ('verdict=' + $dNonzero.mainVerdict + ' status=' + $dNonzero.status)
Add-Result 'FAIL-no-infinite-wait' ($rD.exitCode -ne 0) ('exit=' + $rD.exitCode)
Add-Result 'FAIL-both-terminal-states' (($dEmpty.status -in @('PROTOCOL_ERROR', 'FAILED')) -and ($dNonzero.status -eq 'FAILED')) ('empty=' + $dEmpty.status + ' nonzero=' + $dNonzero.status)

# ---------------------------------------------------------------- E. MULTI_AGENT 阶段屏障（依赖成功）
$inE = New-InputDir 'e' -Expected @{ sum = 41; sourceLines = 5 }
$taskE = Join-Path $work 'task-multi-barrier.json'
@{
  taskId = 'MULTI-B'; objective = 'two-stage'; splitDecision = 'MULTI_AGENT'
  subtasks = @(
    @{ id = 'E1'; objective = 'stage1'; inputRoot = $inE; prompt = 'stage1 [BEHAVIOR:complete_good]'
       checks = @(@{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }); timeoutSeconds = 60; noProgressSeconds = 60 }
    @{ id = 'E2'; objective = 'stage2 depends on E1'; inputRoot = $inE; prompt = 'stage2 [BEHAVIOR:complete_good]'; dependsOn = @('E1')
       checks = @(@{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }); timeoutSeconds = 60; noProgressSeconds = 60 }
  )
} | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $taskE -Encoding UTF8
$rE = Invoke-Main -TaskFile $taskE -RunId 'run-multi-barrier' -MaxParallel 2
$e1 = $rE.summary.results | Where-Object { $_.id -eq 'E1' }
$e2 = $rE.summary.results | Where-Object { $_.id -eq 'E2' }
Add-Result 'BARRIER-both-accepted' (($e1.mainVerdict -eq 'ACCEPTED') -and ($e2.mainVerdict -eq 'ACCEPTED')) ('E1=' + $e1.mainVerdict + ' E2=' + $e2.mainVerdict)
Add-Result 'BARRIER-dispatched-two' ($rE.summary.dispatchedCount -eq 2) ('dispatched=' + $rE.summary.dispatchedCount)
Add-Result 'BARRIER-exit-zero' ($rE.exitCode -eq 0) ('exit=' + $rE.exitCode)

# ---------------------------------------------------------------- F. 依赖失败 -> 下游 SKIP，不空转
$inF = New-InputDir 'f'
$taskF = Join-Path $work 'task-multi-depfail.json'
@{
  taskId = 'MULTI-F'; objective = 'dep fails'; splitDecision = 'MULTI_AGENT'
  subtasks = @(
    @{ id = 'F1'; objective = 'stage1 fails'; inputRoot = $inF; prompt = 'stage1 [BEHAVIOR:nonzero]'
       checks = @(@{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }); timeoutSeconds = 60; noProgressSeconds = 60 }
    @{ id = 'F2'; objective = 'needs F1'; inputRoot = $inF; prompt = 'stage2 [BEHAVIOR:complete_good]'; dependsOn = @('F1')
       checks = @(@{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }); timeoutSeconds = 60; noProgressSeconds = 60 }
  )
} | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $taskF -Encoding UTF8
$rF = Invoke-Main -TaskFile $taskF -RunId 'run-multi-depfail' -MaxParallel 2
$f1 = $rF.summary.results | Where-Object { $_.id -eq 'F1' }
$f2 = $rF.summary.results | Where-Object { $_.id -eq 'F2' }
Add-Result 'DEPFAIL-upstream-not-accepted' ($f1.mainVerdict -ne 'ACCEPTED') ('F1=' + $f1.mainVerdict + ' status=' + $f1.status)
Add-Result 'DEPFAIL-downstream-skipped' ($f2.status -eq 'SKIPPED_DEPENDENCY_FAILED') ('F2 status=' + $f2.status)
Add-Result 'DEPFAIL-downstream-not-accepted' ($f2.mainVerdict -ne 'ACCEPTED') ('F2 verdict=' + $f2.mainVerdict)
Add-Result 'DEPFAIL-no-hang' ($rF.exitCode -ne 0) ('exit=' + $rF.exitCode)

# ---------------------------------------------------------------- G. 并行冲突汇总（两 Worker 结论不一致）
$inG = New-InputDir 'g'
$taskG = Join-Path $work 'task-conflict.json'
@{
  taskId = 'CONFLICT-1'; objective = 'two reviewers disagree'; splitDecision = 'MULTI_AGENT'
  subtasks = @(
    @{ id = 'G-good'; objective = 'reviewer A'; inputRoot = $inG; prompt = 'A [BEHAVIOR:complete_good]'
       checks = @(@{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }); timeoutSeconds = 60; noProgressSeconds = 60 }
    @{ id = 'G-bad'; objective = 'reviewer B'; inputRoot = $inG; prompt = 'B [BEHAVIOR:complete_wrong]'
       checks = @(
         @{ id = 'c.sum'; kind = 'jsonFieldEquals'; field = 'sum'; value = 41 }
         @{ id = 'c.lines'; kind = 'jsonFieldEquals'; field = 'sourceLines'; value = 5 }
       ); timeoutSeconds = 60; noProgressSeconds = 60 }
  )
} | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $taskG -Encoding UTF8
$rG = Invoke-Main -TaskFile $taskG -RunId 'run-conflict' -MaxParallel 2
$gGood = $rG.summary.results | Where-Object { $_.id -eq 'G-good' }
$gBad = $rG.summary.results | Where-Object { $_.id -eq 'G-bad' }
Add-Result 'CONFLICT-one-accepted-one-rejected' (($gGood.mainVerdict -eq 'ACCEPTED') -and ($gBad.mainVerdict -eq 'REJECTED')) ('good=' + $gGood.mainVerdict + ' bad=' + $gBad.mainVerdict)
Add-Result 'CONFLICT-summary-counts' (($rG.summary.acceptedCount -eq 1) -and ($rG.summary.rejectedCount -eq 1)) ('accepted=' + $rG.summary.acceptedCount + ' rejected=' + $rG.summary.rejectedCount)
Add-Result 'CONFLICT-partial-integration' ($rG.exitCode -ne 0) ('exit=' + $rG.exitCode)

# ---------------------------------------------------------------- H. 契约在派发前冻结：Worker 无法改契约
$b1Contract = $b1.contractPath
$contractFrozenBefore = $false
if (Test-Path -LiteralPath $b1Contract) {
  $frozenSha = (Get-FileHash -LiteralPath $b1Contract -Algorithm SHA256).Hash
  $contractFrozenBefore = ($frozenSha -eq $b1.contractSha256)
}
Add-Result 'CONTRACT-frozen-sha-matches-disk' $contractFrozenBefore ('expected=' + $b1.contractSha256)
$accB = $null
if (Test-Path -LiteralPath $b1.acceptancePath) { $accB = Get-Content -LiteralPath $b1.acceptancePath -Raw | ConvertFrom-Json }
Add-Result 'CONTRACT-acceptance-bound-to-sha' ($null -ne $accB -and $accB.contractSha256 -eq $b1.contractSha256) ('accSha=' + $(if ($accB) { $accB.contractSha256 } else { 'null' }))
Add-Result 'CONTRACT-acceptance-expectation-contract-only' ($null -ne $accB -and $accB.expectationSource -eq 'CONTRACT_ONLY') 'expectation source is contract, not caller'

# ---------------------------------------------------------------- I. 每个子任务独立契约
$eContracts = @(@($rE.summary.results) | ForEach-Object { $_.contractPath })
$eShas = @(@($rE.summary.results) | ForEach-Object { $_.contractSha256 })
Add-Result 'MULTI-independent-contracts' (($eContracts.Count -eq 2) -and ($eContracts[0] -ne $eContracts[1])) ('paths=' + ($eContracts -join ' | '))
Add-Result 'MULTI-independent-shas' (($eShas.Count -eq 2) -and ($eShas[0] -ne $eShas[1])) ('shas=' + ($eShas -join ' | '))

# ---------------------------------------------------------------- J. 瞬态故障分类重试（有硬上限）
# 复用 R55.ProcessWatch 的分类器：429/503 可重试，业务失败不重试。
Import-Module (Join-Path $RoundRoot 'impl\processwatch\R55.ProcessWatch.psm1') -Force
$catDir = Join-Path $work 'cat'
New-Item -ItemType Directory -Force -Path $catDir | Out-Null
$catOut = Join-Path $catDir 'o.jsonl'; Set-Content -LiteralPath $catOut -Value '{"type":"text","text":"x"}' -Encoding UTF8
$catErr = Join-Path $catDir 'e.txt'
Set-Content -LiteralPath $catErr -Value 'dsh: RATE_LIMIT: 429: {"code":429,"message":"provider capacity is exhausted"}' -Encoding UTF8
$fx429 = Get-R55TransientFailureCategory -StdoutJsonlPath $catOut -StderrPath $catErr -ExitCode 1
Add-Result 'RETRY-429-is-rate-limit' ($fx429.category -eq 'RATE_LIMIT' -and $fx429.retryable) ('cat=' + $fx429.category + ' retryable=' + $fx429.retryable)
Set-Content -LiteralPath $catErr -Value '503 service unavailable' -Encoding UTF8
$fx503 = Get-R55TransientFailureCategory -StdoutJsonlPath $catOut -StderrPath $catErr -ExitCode 1
Add-Result 'RETRY-503-is-server' ($fx503.category -eq 'SERVER' -and $fx503.retryable) ('cat=' + $fx503.category)
Set-Content -LiteralPath $catErr -Value 'test assertion failed: expected 41 got 40' -Encoding UTF8
$fxBiz = Get-R55TransientFailureCategory -StdoutJsonlPath $catOut -StderrPath $catErr -ExitCode 1
Add-Result 'RETRY-business-not-retryable' ($fxBiz.category -eq 'OTHER' -and -not $fxBiz.retryable) ('cat=' + $fxBiz.category + ' retryable=' + $fxBiz.retryable)
Add-Result 'RETRY-429-not-business-failure' ($fx429.category -ne 'OTHER') 'a real 429 is never classified as a business failure'

# ---------------------------------------------------------------- K. 权威事件流覆盖完整时间线
$mainEvents = $rE.summary.mainEventsPath
if (Test-Path -LiteralPath $mainEvents) {
  $me = @(Get-Content -LiteralPath $mainEvents -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json })
  $types = @($me | ForEach-Object { $_.eventType })
  Add-Result 'EVENTS-has-task-received' ($types -contains 'TASK_RECEIVED') 'TASK_RECEIVED present'
  Add-Result 'EVENTS-has-split-decided' ($types -contains 'SPLIT_DECIDED') 'SPLIT_DECIDED present'
  Add-Result 'EVENTS-has-contract-frozen' ($types -contains 'CONTRACT_FROZEN') 'CONTRACT_FROZEN present'
  Add-Result 'EVENTS-has-dispatch' ($types -contains 'WORKER_DISPATCH_REQUESTED') 'WORKER_DISPATCH_REQUESTED present'
  Add-Result 'EVENTS-has-terminal-observed' ($types -contains 'WORKER_TERMINAL_OBSERVED') 'WORKER_TERMINAL_OBSERVED present'
  Add-Result 'EVENTS-has-main-verdict' ($types -contains 'MAIN_VERDICT') 'MAIN_VERDICT present'
  Add-Result 'EVENTS-has-integration' ($types -contains 'MAIN_INTEGRATION') 'MAIN_INTEGRATION present'
  $finals = @($me | Where-Object { $_.eventType -eq 'EVENT_STREAM_FINALIZED' })
  Add-Result 'EVENTS-finalized-once' ($finals.Count -eq 1) ('finals=' + $finals.Count)
  $ids = @($me | ForEach-Object { $_.eventId } | Sort-Object -Unique)
  Add-Result 'EVENTS-unique-ids' ($ids.Count -eq $me.Count) ('events=' + $me.Count + ' unique=' + $ids.Count)
} else {
  Add-Result 'EVENTS-main-events-exists' $false ('missing: ' + $mainEvents)
}

Write-Summary
if ($script:failures -gt 0) { exit 1 }
exit 0
