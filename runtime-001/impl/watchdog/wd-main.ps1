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
  [switch]$InjectHeartbeatDelay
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
  workers           = @()
  heartbeatCount    = 0
  heartbeatTimeline = @()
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

# ---------------------------------------------------------------- state + watchdog
$null = New-WdState -StateFile $StateFile -JobId $jobId -LeaseSeconds $LeaseSeconds
Set-WdStage -StateFile $StateFile -Stage 'CREATED' -Fields @{
  mainPid = $mainPid; mainStartUtc = $mainTriple.startUtc; jobName = $jobName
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
$wd = Start-Process -FilePath $wdExe -ArgumentList $wdArgs -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $wdConsole -RedirectStandardError ($wdConsole + '.err')
$mainVerdict.watchdogPid = $wd.Id
Add-WdEvent -StateFile $StateFile -Actor 'main' -Kind 'watchdog_started' -Detail ('pid=' + $wd.Id)

# ---------------------------------------------------------------- workers
$workerCmd = '/c "start /b cmd /c start /b cmd /c ping -n 60 127.0.0.1 > nul & ping -n 60 127.0.0.1 > nul"'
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

# ---------------------------------------------------------------- run
Set-WdStage -StateFile $StateFile -Stage 'RUNNING' -Fields @{} | Out-Null
Add-WdEvent -StateFile $StateFile -Actor 'main' -Kind 'running' ('mode=' + $Mode)

$runUntil = (Get-Date).AddSeconds($RunSeconds)
$hbIndex = 0
while ((Get-Date) -lt $runUntil) {
  $null = Update-WdHeartbeat -StateFile $StateFile
  $hbIndex++
  $mainVerdict.heartbeatCount = $hbIndex
  $mainVerdict.heartbeatTimeline += [pscustomobject]@{ n = $hbIndex; t = (Get-Date).ToUniversalTime().ToString('o') }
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
  $mainVerdict.finishedUtc = (Get-Date).ToUniversalTime().ToString('o')
  $mainVerdict.result = 'COMPLETE'
  if ($job -ne [IntPtr]::Zero) { $null = [WD]::CloseHandle($job) }
} else {
  $mainVerdict.finishedUtc = (Get-Date).ToUniversalTime().ToString('o')
  $mainVerdict.result = 'AWAITING_KILL'
  $path = Save-MainVerdict
  Write-Output ('MAIN_PID=' + $mainPid)
  Write-Output ('MAIN_RESULT=AWAITING_KILL evidence=' + $path)
  while ($true) { Start-Sleep -Seconds 1 }
}

$path = Save-MainVerdict
Write-Output ('MAIN_PID=' + $mainPid)
Write-Output ('MAIN_RESULT=' + $mainVerdict.result)
Write-Output ('evidence=' + $path)
exit 0
