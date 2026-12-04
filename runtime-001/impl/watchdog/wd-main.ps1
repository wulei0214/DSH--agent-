#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-49 demo "Main": creates a NAMED job, launches a suspended worker tree,
  assigns it itself, and heartbeats until it closes normally or is killed.

.DESCRIPTION
  Handover design (revised): the Job Object is created with a name in the
  per-session namespace (`Local\DSH-WD-<jobId>`). Main keeps it alive while it
  runs; the Watchdog OPENS it by name and holds its own handle. Therefore:
    - a Main crash cannot release the job (the Watchdog still holds a handle);
    - no cross-process handle duplication or PID/TID handover is needed;
    - the Watchdog still performs TerminateJobObject and PID-list verification.

  Main never writes a PASS verdict; verification is a separate program.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$StateFile,
  [Parameter(Mandatory = $true)][string]$EvidenceDir,
  [ValidateSet('normal', 'kill')][string]$Mode = 'normal',
  [int]$RunSeconds = 6,
  [double]$LeaseSeconds = 3,
  [int]$HeartbeatMs = 300,
  [int]$WorkerCount = 1,
  [switch]$InjectHeartbeatDelay,
  # Extra args handed to the Watchdog process (fault injection for WD-05/06).
  # Injection MUST happen from the start: the named job dies with its last
  # handle, so a watchdog started after Main's death can never open it (win32=2).
  [string[]]$WatchdogExtraArgs = @()
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'wd-lib.ps1')

New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$runTag = [IO.Path]::GetFileNameWithoutExtension($StateFile)
$mainPid = $PID
$mainTriple = Get-WdProcessTriple -ProcId $mainPid
$jobId = [guid]::NewGuid().ToString()
$jobName = 'Local\DSH-WD-' + $jobId

$mainVerdict = [ordered]@{
  schema            = 1
  role              = 'main'
  runTag            = $runTag
  mode              = $Mode
  mainPid           = $mainPid
  mainTriple        = $mainTriple
  jobName           = $jobName
  jobOwned          = $false
  jobFingerprint    = $null
  workers           = @()
  heartbeatCount    = 0
  heartbeatTimeline = @()
  lastHeartbeatUtc  = $null
  shutdownRequested = $false
  finishedUtc       = $null
  result            = 'INCOMPLETE'
  failure           = $null
}

function Save-MainVerdict {
  $path = Join-Path $EvidenceDir ($runTag + '.main-verdict.json')
  [IO.File]::WriteAllText($path, ($mainVerdict | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
  return $path
}

# ---------------------------------------------------------------- named job
$job = [WD]::CreateJobObjectW([IntPtr]::Zero, $jobName)
if ($job -eq [IntPtr]::Zero) {
  $mainVerdict.failure = ('CreateJobObjectW failed, win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error())
  $mainVerdict.result = 'FAIL'
  $path = Save-MainVerdict
  Write-Output ('MAIN_RESULT=FAIL evidence=' + $path)
  exit 4
}
$mainVerdict.jobOwned = $true

# Object identity: publish a value only THIS job object carries, so the watchdog
# can prove it opened the same object and not a same-named re-creation.
# A dedicated number per run; 1..64 keeps it far away from any real limit use.
$jobFingerprint = Get-Random -Minimum 100 -Maximum 60000
$fpSet = Set-WdJobFingerprint -Job $job -ActiveProcessLimit $jobFingerprint
$fpBack = Get-WdJobFingerprint -Job $job
$mainVerdict.jobFingerprint = [ordered]@{
  requested = $jobFingerprint
  setOk = [bool]$fpSet.ok
  setWin32 = $fpSet.win32
  readBackOk = [bool]$fpBack.ok
  readBackLimitFlags = $fpBack.limitFlags
  readBackActiveProcessLimit = $fpBack.activeProcessLimit
}
if (-not $fpSet.ok -or -not $fpBack.ok -or ([uint32]$fpBack.activeProcessLimit -ne [uint32]$jobFingerprint)) {
  $mainVerdict.failure = 'job fingerprint could not be established; identity would be unprovable'
  $mainVerdict.result = 'FAIL'
  $path = Save-MainVerdict
  Write-Output ('MAIN_RESULT=FAIL evidence=' + $path)
  exit 4
}

# ---------------------------------------------------------------- state + watchdog
$null = New-WdState -StateFile $StateFile -JobId $jobId -LeaseSeconds $LeaseSeconds
Set-WdStage -StateFile $StateFile -Stage 'CREATED' -Fields @{
  mainPid = $mainPid; mainStartUtc = $mainTriple.startUtc; jobName = $jobName
  jobFingerprint = $jobFingerprint
} | Out-Null

$wdExe = (Get-Command powershell.exe).Source
$wdConsole = Join-Path $EvidenceDir ($runTag + '.watchdog-console.txt')
$wdArgs = @(
  '-NoProfile', '-ExecutionPolicy', 'Bypass',
  '-File', (Join-Path $PSScriptRoot 'wd-watchdog.ps1'),
  '-StateFile', $StateFile,
  '-EvidenceDir', $EvidenceDir,
  '-LeaseSeconds', $LeaseSeconds
)
if ($WatchdogExtraArgs) { $wdArgs += $WatchdogExtraArgs }
$mainVerdict.watchdogExtraArgs = @($WatchdogExtraArgs)
$wd = Start-Process -FilePath $wdExe -ArgumentList $wdArgs -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $wdConsole -RedirectStandardError ($wdConsole + '.err')
$mainVerdict.watchdogPid = $wd.Id
Add-WdEvent -StateFile $StateFile -Actor 'main' -Kind 'watchdog_started' -Detail ('pid=' + $wd.Id + ' extra=' + (@($WatchdogExtraArgs) -join ' '))

# ---------------------------------------------------------------- workers
# The worker tree is a plain cmd/start/ping tree under the current user (no
# accounts, no ACLs, no model calls). Its lifetime differs by scenario:
#   normal -> short-lived, so it can exit on its own and prove "no kill needed"
#   kill   -> long-lived, so it is still running when Main is force-killed
$workerCmd = if ($Mode -eq 'normal') {
  # Long enough that an external lineage scan can observe a STABLE tree (a 3s worker
  # exits mid-scan, which correctly yields "non-authoritative" and would make the
  # case fail for a timing reason). The normal-close property under test is "no kill
  # is used", not "the worker is short-lived", so a longer worker does not weaken it.
  '/c "start /b cmd /c start /b cmd /c ping -n 5 127.0.0.1 > nul & ping -n 5 127.0.0.1 > nul"'
} else {
  '/c "start /b cmd /c start /b cmd /c ping -n 600 127.0.0.1 > nul & ping -n 600 127.0.0.1 > nul"'
}
for ($i = 0; $i -lt $WorkerCount; $i++) {
  $p = Start-WdSuspendedProcess -CommandLine $workerCmd -WorkDir $env:SystemRoot
  if (-not $p.launched) {
    $mainVerdict.failure = ('worker launch failed, win32=' + $p.win32)
    $mainVerdict.result = 'FAIL'
    $path = Save-MainVerdict
    Write-Output ('MAIN_RESULT=FAIL evidence=' + $path)
    exit 4
  }
  # Assign BEFORE resume, so every descendant is born inside the job.
  $assigned = [WD]::AssignProcessToJobObject($job, $p.hProcess)
  $prev = if ($assigned -and $p.hThread -ne [IntPtr]::Zero) { [WD]::ResumeThread($p.hThread) } else { [uint32]::MaxValue }
  $null = [WD]::CloseHandle($p.hProcess)
  if ($p.hThread -ne [IntPtr]::Zero) { $null = [WD]::CloseHandle($p.hThread) }

  $triple = Get-WdProcessTriple -ProcId $p.pid
  $mainVerdict.workers += [pscustomobject]@{
    pid = $p.pid; tid = $p.tid; triple = $triple
    assigned = [bool]$assigned
    resumePrevSuspendCount = $prev
    resumed = ($prev -ne [uint32]::MaxValue)
  }
  Add-WdEvent -StateFile $StateFile -Actor 'main' -Kind 'worker_assigned' -Detail ('pid=' + $p.pid + ' assigned=' + $assigned + ' prev=' + $prev)

  if (-not $assigned) {
    $mainVerdict.failure = ('AssignProcessToJobObject failed, win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error())
  }
}

$state = Read-WdState -StateFile $StateFile
$state.workers = @($mainVerdict.workers)
Write-WdState -StateFile $StateFile -State $state

# Main-side proof that the worker is really inside the job we created (before
# any crash, while everything is observable). Recorded per worker.
$mainMembershipProof = @()
foreach ($w in @($mainVerdict.workers)) {
  $l = Get-WdJobPidList -Job $job
  $mainMembershipProof += [pscustomobject]@{
    t = (Get-Date).ToUniversalTime().ToString('o')
    workerPid = $w.pid
    jobPidListOk = $l.ok
    jobPids = @($l.pids)
    workerInJob = (@($l.pids) -contains [int]$w.pid)
    descendantCount = @($l.pids).Count
  }
}
$mainVerdict.mainJobMembership = @($mainMembershipProof)
$path = Save-MainVerdict

# ---------------------------------------------------------------- run
Set-WdStage -StateFile $StateFile -Stage 'RUNNING' -Fields @{} | Out-Null
Add-WdEvent -StateFile $StateFile -Actor 'main' -Kind 'running' ('mode=' + $Mode)

# RUNTIME-52 (L-2): record the configured cadence and a monotonic timestamp per beat.
# Without them a judge can only check "the JSON is ordered", not "the intervals match
# the configured period"; with them a wall-clock rollback becomes detectable.
$mainVerdict.heartbeatPeriodMs = $HeartbeatMs
$hbStopwatch = [System.Diagnostics.Stopwatch]::StartNew()

$runUntil = (Get-Date).AddSeconds($RunSeconds)
$hbIndex = 0
$lastVerdictSave = Get-Date
while ((Get-Date) -lt $runUntil) {
  $null = Update-WdHeartbeat -StateFile $StateFile
  $hbIndex++
  $mainVerdict.heartbeatCount = $hbIndex
  $mainVerdict.heartbeatTimeline += [pscustomobject]@{ n = $hbIndex; t = (Get-Date).ToUniversalTime().ToString('o'); monoMs = $hbStopwatch.ElapsedMilliseconds }
  $mainVerdict.lastHeartbeatUtc = (Get-Date).ToUniversalTime().ToString('o')
  # Persist the heartbeat count so an external observer (and the test driver)
  # can prove Main was alive before it was killed. Without this, a kill test
  # would leave heartbeatCount=0 and be indistinguishable from "never started".
  if (((Get-Date) - $lastVerdictSave).TotalMilliseconds -ge 250) {
    $null = Save-MainVerdict
    $lastVerdictSave = Get-Date
  }
  if ($InjectHeartbeatDelay -and $hbIndex -eq 3) {
    Add-WdEvent -StateFile $StateFile -Actor 'main' -Kind 'heartbeat_delay_injected' ('ms=' + [int]($LeaseSeconds * 500))
    Start-Sleep -Milliseconds ([int]($LeaseSeconds * 500))
  } else {
    Start-Sleep -Milliseconds $HeartbeatMs
  }
}

if ($Mode -eq 'normal') {
  $null = Update-WdHeartbeat -StateFile $StateFile
  Set-WdStage -StateFile $StateFile -Stage 'SHUTDOWN_REQUESTED' -Fields @{} | Out-Null
  $mainVerdict.shutdownRequested = $true
  Add-WdEvent -StateFile $StateFile -Actor 'main' -Kind 'shutdown_requested' 'normal close'

  $deadline = (Get-Date).AddSeconds(40)
  while ((Get-Date) -lt $deadline) {
    $s = Read-WdState -StateFile $StateFile
    if ($s.stage -eq 'CLOSED' -or $s.watchdogResult) { break }
    Start-Sleep -Milliseconds 150
  }
  # Final membership snapshot: proves the workers exited on their own (empty job
  # BEFORE any handle is closed), so "normal close" is a fact, not an assumption.
  $finalList = if ($job -ne [IntPtr]::Zero) { Get-WdJobPidList -Job $job } else { [pscustomobject]@{ ok = $false; pids = @(); error = 'null handle' } }
  $mainVerdict.finalJobPidList = [ordered]@{
    observedUtc = (Get-Date).ToUniversalTime().ToString('o')
    ok = $finalList.ok
    pids = @($finalList.pids)
    count = @($finalList.pids).Count
    error = $finalList.error
  }
  $mainVerdict.finishedUtc = (Get-Date).ToUniversalTime().ToString('o')
  $mainVerdict.result = 'COMPLETE'
  if ($job -ne [IntPtr]::Zero) { $null = [WD]::CloseHandle($job) }
} else {
  $mainVerdict.finishedUtc = (Get-Date).ToUniversalTime().ToString('o')
  $mainVerdict.result = 'AWAITING_KILL'
  $path = Save-MainVerdict
  Write-Output ('MAIN_PID=' + $mainPid)
  Write-Output ('MAIN_HEARTBEATS=' + $hbIndex)
  Write-Output ('MAIN_RESULT=AWAITING_KILL evidence=' + $path)
  while ($true) { Start-Sleep -Seconds 1 }
}

$path = Save-MainVerdict
Write-Output ('MAIN_PID=' + $mainPid)
Write-Output ('MAIN_RESULT=' + $mainVerdict.result)
Write-Output ('evidence=' + $path)
exit 0
