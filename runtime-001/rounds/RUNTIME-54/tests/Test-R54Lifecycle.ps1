#requires -Version 5.1
<#
  RUNTIME-54 lifecycle tests (RC-1, RC-2, RC-3, RC-5 + no-false-positive + cancel propagation).

  Deterministic: time is injected through -NowUtc and -Sleep scriptblocks, so every
  assertion is reproducible without wall-clock waits. One real subprocess case uses
  the real clock to prove cancellation actually terminates a child that never
  produces output.

  Clock plumbing note: a DateTime is a value type, so GetNewClosure() would give the
  read and advance closures two independent copies and the clock would never move.
  The rig therefore holds the clock in a hashtable (reference type) shared by both.
#>
[CmdletBinding()]
param(
  [string]$ModulePath,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ModulePath) { $ModulePath = Join-Path $scriptRoot '..\impl\lifecycle\R54.Lifecycle.psm1' }
if (-not $OutDir) { $OutDir = Join-Path $scriptRoot '..\evidence\rc-lifecycle' }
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
  $summary = [ordered]@{
    schema   = 1
    ranAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    module   = $ModulePath
    failures = $script:failures
    results  = $results
  }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'test-output.json') -Encoding UTF8
}

if (-not (Test-Path -LiteralPath $ModulePath)) {
  Add-Result 'MODULE-LOAD' $false ('module missing: ' + $ModulePath)
  Write-Summary
  exit 2
}

Import-Module $ModulePath -Force
Add-Result 'MODULE-LOAD' $true 'module imported'

foreach ($fn in @('New-R54LifecycleConfig','New-R54ChildTracker','Update-R54ChildProgress','Get-R54WaitState','Wait-R54Child','Stop-R54Child')) {
  Add-Result ('EXPORT-' + $fn) ([bool](Get-Command $fn -ErrorAction SilentlyContinue)) 'function exported'
}

# ---------------------------------------------------------------- helpers
function New-TestRig {
  param([string]$Name, [int]$Total = 120, [int]$NoProgress = 10, [int]$MaxRetries = 3)
  $dir = Join-Path $OutDir ('rig-' + $Name)
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $cfg = New-R54LifecycleConfig -TotalDeadlineSeconds $Total -NoProgressSeconds $NoProgress `
    -PollMilliseconds 1 -MaxRetries $MaxRetries `
    -ChildStatePath (Join-Path $dir 'child-state.json') `
    -ParentResultPath (Join-Path $dir 'parent-result.json') `
    -CancelLogPath (Join-Path $dir 'cancel-log.json')
  $tracker = New-R54ChildTracker -ChildId ('child-' + $Name) -SessionId ('session-' + $Name) `
    -StatePath (Join-Path $dir 'child-state.json') -StartedUtc ([datetime]'2026-12-06T00:00:00Z')
  [pscustomobject]@{
    Dir     = $dir
    Config  = $cfg
    Tracker = $tracker
    Clock   = @{ Now = [datetime]'2026-12-06T00:00:00Z' }
  }
}

# ---------------------------------------------------------------- RC-1 never responds
$rig = New-TestRig -Name 'rc1' -Total 600 -NoProgress 30
$now = { $rig.Clock.Now }.GetNewClosure()
$sleep = { param($ms) $rig.Clock.Now = $rig.Clock.Now.AddSeconds(1) }.GetNewClosure()
$cancelCalls = New-Object System.Collections.ArrayList
$onCancel = { param($tracker, $reason) $null = $cancelCalls.Add($reason); return $rig.Clock.Now }.GetNewClosure()
$r = Wait-R54Child -Tracker $rig.Tracker -Config $rig.Config -NowUtc $now -Sleep $sleep -OnCancel $onCancel
Add-Result 'RC-1-status-stalled' ([string]$r.parentObservedStatus -eq 'STALLED') ('status=' + $r.parentObservedStatus + ' reason=' + $r.failureReason)
Add-Result 'RC-1-bounded' ([double]$r.elapsedSeconds -le 31) ('elapsed=' + $r.elapsedSeconds + 's (threshold 30s, total 600s)')
$cancelLog = Get-Content -LiteralPath $rig.Config.CancelLogPath -Raw | ConvertFrom-Json
Add-Result 'RC-1-cancel-log-fields' (($null -ne $cancelLog.parentCancelUtc) -and ($null -ne $cancelLog.childCancelAckUtc) -and ($null -ne $cancelLog.childFinalStatus)) ('parentCancel=' + $cancelLog.parentCancelUtc + ' childAck=' + $cancelLog.childCancelAckUtc + ' childFinal=' + $cancelLog.childFinalStatus)
Add-Result 'RC-1-cancel-invoked' (@($cancelCalls).Count -eq 1) ('onCancel calls=' + @($cancelCalls).Count)

# ---------------------------------------------------------------- RC-2 retry exhaustion -> FAILED
$rig2 = New-TestRig -Name 'rc2' -Total 600 -NoProgress 30 -MaxRetries 3
Update-R54ChildProgress -Tracker $rig2.Tracker -Kind retry -NowUtc ([datetime]'2026-12-06T00:00:10Z') -RetryCount 4 | Out-Null
Update-R54ChildProgress -Tracker $rig2.Tracker -Kind failure -NowUtc ([datetime]'2026-12-06T00:00:11Z') -Message 'RetryLimitExhausted' | Out-Null
$now2 = { $rig2.Clock.Now }.GetNewClosure()
$sleep2 = { param($ms) $rig2.Clock.Now = $rig2.Clock.Now.AddSeconds(1) }.GetNewClosure()
$r2 = Wait-R54Child -Tracker $rig2.Tracker -Config $rig2.Config -NowUtc $now2 -Sleep $sleep2
Add-Result 'RC-2-status-failed' ([string]$r2.parentObservedStatus -eq 'FAILED') ('status=' + $r2.parentObservedStatus + ' reason=' + $r2.failureReason)
Add-Result 'RC-2-reason' ($r2.failureReason -notlike 'no observable progress*') ('reason=' + $r2.failureReason)
Add-Result 'RC-2-step-closed' (-not [bool]$r2.stepOpen) ('stepOpen=' + $r2.stepOpen)
$state2 = Get-Content -LiteralPath $rig2.Config.ChildStatePath -Raw | ConvertFrom-Json
Add-Result 'RC-2-state-persisted' ([string]$state2.Status -eq 'FAILED') ('persisted Status=' + $state2.Status)

# ---------------------------------------------------------------- RC-3 parent total deadline -> TIMED_OUT then CANCELLED
$rig3 = New-TestRig -Name 'rc3' -Total 20 -NoProgress 600
$now3 = { $rig3.Clock.Now }.GetNewClosure()
$sleep3 = { param($ms) $rig3.Clock.Now = $rig3.Clock.Now.AddSeconds(1) }.GetNewClosure()
$onCancel3 = { param($tracker, $reason) return $rig3.Clock.Now }.GetNewClosure()
$r3 = Wait-R54Child -Tracker $rig3.Tracker -Config $rig3.Config -NowUtc $now3 -Sleep $sleep3 -OnCancel $onCancel3
Add-Result 'RC-3-timed-out' ([string]$r3.parentObservedStatus -eq 'TIMED_OUT') ('status=' + $r3.parentObservedStatus + ' reason=' + $r3.failureReason)
Add-Result 'RC-3-bounded' ([double]$r3.elapsedSeconds -le 21) ('elapsed=' + $r3.elapsedSeconds + 's (total deadline 20s)')
$log3 = Get-Content -LiteralPath $rig3.Config.CancelLogPath -Raw | ConvertFrom-Json
Add-Result 'RC-3-child-cancelled' ([string]$log3.childFinalStatus -eq 'CANCELLED') ('childFinalStatus=' + $log3.childFinalStatus)
Add-Result 'RC-3-cancel-times' (($null -ne $log3.parentCancelUtc) -and ($null -ne $log3.childCancelAckUtc)) ('parent=' + $log3.parentCancelUtc + ' ack=' + $log3.childCancelAckUtc)

# 配置层必须拒绝「无界」取值。仅靠调用期观察 TIMED_OUT 无法发现校验被移除：
# 变异实验证明，若删掉 TotalDeadlineSeconds/NoProgressSeconds 的 -le 0 抛错，
# 其余 27 项断言仍全绿。因此这里直接对构造器的拒绝行为做断言。
$rejectZeroTotal = $false
try { $null = New-R54LifecycleConfig -TotalDeadlineSeconds 0 -NoProgressSeconds 60 } catch { $rejectZeroTotal = $true }
Add-Result 'RC-3-rejects-zero-deadline' $rejectZeroTotal 'TotalDeadlineSeconds=0 must be rejected (0 would mean unbounded)'
$rejectNegTotal = $false
try { $null = New-R54LifecycleConfig -TotalDeadlineSeconds -5 -NoProgressSeconds 60 } catch { $rejectNegTotal = $true }
Add-Result 'RC-3-rejects-negative-deadline' $rejectNegTotal 'negative deadline must be rejected'
$rejectZeroNoProgress = $false
try { $null = New-R54LifecycleConfig -TotalDeadlineSeconds 300 -NoProgressSeconds 0 } catch { $rejectZeroNoProgress = $true }
Add-Result 'RC-3-rejects-zero-noprogress' $rejectZeroNoProgress 'NoProgressSeconds=0 must be rejected'
$rejectNegMaxRetries = $false
try { $null = New-R54LifecycleConfig -TotalDeadlineSeconds 300 -NoProgressSeconds 60 -MaxRetries -1 } catch { $rejectNegMaxRetries = $true }
Add-Result 'RC-3-rejects-negative-maxretries' $rejectNegMaxRetries 'MaxRetries<0 must be rejected'

# ---------------------------------------------------------------- no false positive: long normal generation completes
$rig4 = New-TestRig -Name 'rc4' -Total 600 -NoProgress 30
$now4 = { $rig4.Clock.Now }.GetNewClosure()
$sleep4 = { param($ms) $rig4.Clock.Now = $rig4.Clock.Now.AddSeconds(1) }.GetNewClosure()
$t4 = $rig4.Tracker
while ($rig4.Clock.Now -lt [datetime]'2026-12-06T00:08:00Z') {
  Update-R54ChildProgress -Tracker $t4 -Kind token -NowUtc $rig4.Clock.Now | Out-Null
  $rig4.Clock.Now = $rig4.Clock.Now.AddSeconds(1)
}
Update-R54ChildProgress -Tracker $t4 -Kind complete -NowUtc $rig4.Clock.Now -Message 'COMPLETED' | Out-Null
$r4 = Wait-R54Child -Tracker $t4 -Config $rig4.Config -NowUtc $now4 -Sleep $sleep4
Add-Result 'NORMAL-completed' ([string]$r4.parentObservedStatus -eq 'COMPLETED') ('status=' + $r4.parentObservedStatus)
Add-Result 'NORMAL-not-false-stall' ([double]$r4.noProgressSeconds -lt 30) ('noProgress=' + $r4.noProgressSeconds + 's, elapsed=' + $r4.elapsedSeconds + 's')

# ---------------------------------------------------------------- RC-5 heartbeat only must not count as progress
$rig5 = New-TestRig -Name 'rc5' -Total 600 -NoProgress 30
$now5 = { $rig5.Clock.Now }.GetNewClosure()
$sleep5 = { param($ms) $rig5.Clock.Now = $rig5.Clock.Now.AddSeconds(1) }.GetNewClosure()
$t5 = $rig5.Tracker
$hb = { param($tracker) Update-R54ChildProgress -Tracker $tracker -Kind heartbeat -NowUtc $rig5.Clock.Now | Out-Null; $rig5.Clock.Now = $rig5.Clock.Now.AddSeconds(1); return $tracker }.GetNewClosure()
$r5 = Wait-R54Child -Tracker $t5 -Config $rig5.Config -NowUtc $now5 -Sleep $sleep5 -ProgressProbe $hb
Add-Result 'HEARTBEAT-heartbeat-not-progress' ([string]$r5.parentObservedStatus -eq 'STALLED') ('status=' + $r5.parentObservedStatus + ' noProgress=' + $r5.noProgressSeconds + 's')
Add-Result 'HEARTBEAT-heartbeat-observed' ($null -ne $t5.HeartbeatUtc) ('heartbeatUtc=' + $t5.HeartbeatUtc)

# ---------------------------------------------------------------- REAL subprocess: never produces output
# Total deadline is deliberately far above the no-progress threshold: this case must
# exercise the STALLED path (a child that never emits anything), not the parent
# deadline path, which RC-3 already covers.
$realDir = Join-Path $OutDir 'rig-real'
New-Item -ItemType Directory -Force -Path $realDir | Out-Null
$realCfg = New-R54LifecycleConfig -TotalDeadlineSeconds 30 -NoProgressSeconds 2 -PollMilliseconds 250 `
  -ChildStatePath (Join-Path $realDir 'child-state.json') `
  -ParentResultPath (Join-Path $realDir 'parent-result.json') `
  -CancelLogPath (Join-Path $realDir 'cancel-log.json')
$realProc = Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile','-Command','Start-Sleep -Seconds 120' -PassThru -WindowStyle Hidden
$realTracker = New-R54ChildTracker -ChildId 'child-real' -SessionId 'session-real' `
  -StatePath (Join-Path $realDir 'child-state.json') -ProcessId $realProc.Id -ProcessStartUtc $realProc.StartTime.ToUniversalTime()
$realNow = { (Get-Date).ToUniversalTime() }.GetNewClosure()
$realSleep = { param($ms) Start-Sleep -Milliseconds $ms }.GetNewClosure()
$realRes = Wait-R54Child -Tracker $realTracker -Config $realCfg -NowUtc $realNow -Sleep $realSleep
Add-Result 'REAL-1-status-stalled' ([string]$realRes.parentObservedStatus -eq 'STALLED') ('status=' + $realRes.parentObservedStatus + ' elapsed=' + $realRes.elapsedSeconds + 's')
$alive = Get-Process -Id $realProc.Id -ErrorAction SilentlyContinue
Add-Result 'REAL-2-child-terminated' ($null -eq $alive) ('alive=' + [bool]$alive)
$realLog = Get-Content -LiteralPath $realCfg.CancelLogPath -Raw | ConvertFrom-Json
Add-Result 'REAL-3-cancel-times' (($null -ne $realLog.parentCancelUtc) -and ($null -ne $realLog.childCancelAckUtc)) ('parent=' + $realLog.parentCancelUtc + ' ack=' + $realLog.childCancelAckUtc)
Add-Result 'REAL-4-no-residual' (@($realLog.residualProcessIds).Count -eq 0) ('residual=' + (@($realLog.residualProcessIds) -join ','))

Write-Summary
Write-Output ('R54-LIFECYCLE-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
if ($script:failures -gt 0) { exit 1 }
exit 0
