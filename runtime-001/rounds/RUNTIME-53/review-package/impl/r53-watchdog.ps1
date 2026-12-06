#requires -Version 5.1
<#
  RUNTIME-53 Watchdog.

  Scope: ONE worker tree, identified by (jobName + job fingerprint) and by the
  worker ROOT process (pid + startUtc). It is NOT a lease/watchdog for Main.

  Behaviour
    1. Open the named job the Main created and prove object identity through the
       ActiveProcessLimit fingerprint (a same-named re-creation cannot carry it).
    2. Poll the worker root process. "Alive" means same pid AND same start time:
       a recycled pid is treated as "the original process is gone" (F-04 lesson).
    3. Worker gone + job empty      -> NORMAL_CLOSE, no reclaim.
    4. Worker gone + job non-empty  -> ABNORMAL, reclaim the job.
    5. MaxSeconds exceeded          -> TIMEOUT, reclaim the job.

  Reclaim = capture every job member's identity BEFORE termination, terminate the
  job, wait for the kernel PID list to go empty, then re-check each captured
  member (pid + startUtc) so a recycled pid is never reported as a survivor.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$ConfigPath
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'r53-events.ps1')
. (Join-Path $PSScriptRoot '..\..\..\impl\watchdog\wd-lib.ps1')
. (Join-Path $PSScriptRoot 'r53-proc.ps1')

$cfg = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json

$JobName       = [string]$cfg.jobName
$Fingerprint   = [uint32]$cfg.fingerprint
$WorkerPid     = [int]$cfg.workerPid
$WorkerStartUtc = if ($cfg.workerStartUtc) { [string]$cfg.workerStartUtc } else { $null }
$EvidenceDir   = [string]$cfg.evidenceDir
$EventFile     = [string]$cfg.eventFile
$RunId         = [string]$cfg.runId
$TaskId        = if ($cfg.taskId) { [string]$cfg.taskId } else { '-' }
$MaxSeconds    = if ($cfg.maxSeconds) { [int]$cfg.maxSeconds } else { 300 }
$GraceSeconds  = if ($cfg.graceSeconds) { [int]$cfg.graceSeconds } else { 10 }
$ReadyFile     = if ($cfg.readyFile) { [string]$cfg.readyFile } else { $null }

$verdictPath = Join-Path $EvidenceDir 'watchdog-verdict.json'

function Save-Verdict {
  param($Verdict)
  [IO.File]::WriteAllText($verdictPath, ($Verdict | ConvertTo-Json -Depth 10),
    (New-Object System.Text.UTF8Encoding($false)))
}

$verdict = [ordered]@{
  schema          = 1
  role            = 'watchdog'
  runId           = $RunId
  taskId          = $TaskId
  watchdogPid     = $PID
  watchdogStartUtc = (Get-Date).ToUniversalTime().ToString('o')
  jobName         = $JobName
  fingerprint     = $Fingerprint
  openedJob       = $false
  openWin32       = $null
  fingerprintProof = $null
  worker          = [ordered]@{ pid = $WorkerPid; startUtc = $WorkerStartUtc }
  samples         = @()
  detection       = $null
  reclaim         = $null
  outcome         = 'INCOMPLETE'
  failure         = $null
}

# All wall-clock arithmetic stays in UTC. Mixing a UTC deadline with a local
# DateTime comparison made every run hit TIMEOUT on its first sample (local time
# in this zone is UTC+8, i.e. always "later" than a UTC deadline) 鈥?defect
# F-R53-01, found by the first TASK-01 run and fixed here.
$startedUtc = (Get-Date).ToUniversalTime()
$job = [IntPtr]::Zero

try {
  $job = [WD]::OpenJobObjectW([WD]::JOB_OBJECT_ALL_ACCESS, $false, $JobName)
  if ($job -eq [IntPtr]::Zero) {
    $verdict.openWin32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    $verdict.outcome = 'FAIL_OPEN_JOB'
    $verdict.failure = ('OpenJobObjectW failed, win32=' + $verdict.openWin32)
    Save-Verdict $verdict
    Add-R53Event -EventFile $EventFile -RunId $RunId -TaskId $TaskId -AgentId 'watchdog' `
      -EventType 'WATCHDOG_STARTED' -Status 'fail' -EvidencePath $verdictPath `
      -Fields @{ jobName = $JobName; win32 = $verdict.openWin32 }
    exit 4
  }
  $verdict.openedJob = $true

  $fp = Test-WdSameJobObject -Job $job -ExpectedActiveProcessLimit $Fingerprint
  $verdict.fingerprintProof = [ordered]@{
    proven = [bool]$fp.proven; observable = [bool]$fp.observable
    observed = $fp.observed; expected = $fp.expected
    limitFlags = $fp.limitFlags; error = $fp.error
  }

  Add-R53Event -EventFile $EventFile -RunId $RunId -TaskId $TaskId -AgentId 'watchdog' `
    -EventType 'WATCHDOG_STARTED' -Status 'ok' -EvidencePath $verdictPath `
    -Fields @{
      jobName = $JobName
      fingerprintProven = [bool]$fp.proven
      fingerprintObserved = $fp.observed
      workerPid = $WorkerPid
      watchScope = 'worker-root pid + startUtc; job membership via kernel PID list'
    }

  if ($ReadyFile) {
    [IO.File]::WriteAllText($ReadyFile, ($verdict.watchdogStartUtc),
      (New-Object System.Text.UTF8Encoding($false)))
  }

  # ---------------------------------------------------------------- watch loop
  $deadline = $startedUtc.AddSeconds($MaxSeconds)
  $normal = $false
  $lostAt = $null
  while ($true) {
    $alive = Test-WdPidAliveExact -ProcId $WorkerPid -ExpectedStartUtc $WorkerStartUtc
    $list = Get-WdJobPidList -Job $job
    $verdict.samples += [ordered]@{
      t = (Get-Date).ToUniversalTime().ToString('o')
      workerAlive = [bool]$alive.alive
      workerStartMatches = $alive.startMatches
      jobPidCount = if ($list.ok) { @($list.pids).Count } else { $null }
      jobPids = if ($list.ok) { @($list.pids) } else { @() }
      jobListOk = [bool]$list.ok
    }

    if (-not $alive.alive -and $list.ok -and @($list.pids).Count -eq 0) {
      $normal = $true
      $verdict.detection = [ordered]@{
        t = (Get-Date).ToUniversalTime().ToString('o')
        kind = 'NORMAL_CLOSE'
        workerAlive = $false
        workerReason = $alive.reason
        jobPidCount = 0
      }
      $verdict.outcome = 'NORMAL_CLOSE'
      Add-R53Event -EventFile $EventFile -RunId $RunId -TaskId $TaskId -AgentId 'watchdog' `
        -EventType 'WATCHDOG_NORMAL_CLOSE' -Status 'ok' -EvidencePath $verdictPath `
        -Fields @{ workerPid = $WorkerPid; workerReason = $alive.reason; jobPidCount = 0 }
      break
    }

    if (-not $alive.alive) {
      # Worker root is gone. Hold a grace window so an ordinary exit (whose
      # children drain within a moment) is not misread as a crash, then require
      # a job that is STILL non-empty to call it abnormal.
      if (-not $lostAt) {
        $lostAt = (Get-Date).ToUniversalTime()
        Add-R53Event -EventFile $EventFile -RunId $RunId -TaskId $TaskId -AgentId 'watchdog' `
          -EventType 'WATCHDOG_WORKER_GONE' -Status 'grace_period' -EvidencePath $verdictPath `
          -Fields @{
            workerPid = $WorkerPid; workerReason = $alive.reason
            jobPidCount = if ($list.ok) { @($list.pids).Count } else { $null }
            graceSeconds = $GraceSeconds
          }
      }
      $elapsedSinceLoss = (((Get-Date).ToUniversalTime()) - $lostAt).TotalSeconds
      $jobCount = if ($list.ok) { @($list.pids).Count } else { -1 }

      if ($elapsedSinceLoss -ge $GraceSeconds -and $jobCount -gt 0) {
        $verdict.detection = [ordered]@{
          t = (Get-Date).ToUniversalTime().ToString('o')
          kind = 'ABNORMAL'
          workerAlive = $false
          workerReason = $alive.reason
          workerLastStartUtc = $alive.currentStartUtc
          graceSeconds = $GraceSeconds
          jobListOk = [bool]$list.ok
          jobPids = @($list.pids)
          jobPidCount = @($list.pids).Count
        }
        Add-R53Event -EventFile $EventFile -RunId $RunId -TaskId $TaskId -AgentId 'watchdog' `
          -EventType 'WATCHDOG_DETECTED' -Status 'worker_lost_job_nonempty' -EvidencePath $verdictPath `
          -Fields @{
            workerPid = $WorkerPid
            workerReason = $alive.reason
            jobPidCount = $verdict.detection.jobPidCount
            jobPids = $verdict.detection.jobPids
          }
        break
      }

      if ($elapsedSinceLoss -ge (2 * $GraceSeconds)) {
        # Gone and the job drained (or its membership became unreadable).
        $normal = $true
        $verdict.detection = [ordered]@{
          t = (Get-Date).ToUniversalTime().ToString('o')
          kind = if ($jobCount -eq 0) { 'NORMAL_CLOSE' } else { 'NORMAL_CLOSE_UNOBSERVABLE' }
          workerAlive = $false
          workerReason = $alive.reason
          jobListOk = [bool]$list.ok
          jobPidCount = if ($list.ok) { @($list.pids).Count } else { $null }
        }
        $verdict.outcome = [string]$verdict.detection.kind
        Add-R53Event -EventFile $EventFile -RunId $RunId -TaskId $TaskId -AgentId 'watchdog' `
          -EventType 'WATCHDOG_NORMAL_CLOSE' -Status ([string]$verdict.detection.kind) -EvidencePath $verdictPath `
          -Fields @{ workerPid = $WorkerPid; workerReason = $alive.reason; jobListOk = [bool]$list.ok }
        break
      }
    }

    if (((Get-Date).ToUniversalTime()) -ge $deadline) {
      $verdict.detection = [ordered]@{
        t = (Get-Date).ToUniversalTime().ToString('o')
        kind = 'TIMEOUT'
        workerAlive = $true
        jobListOk = [bool]$list.ok
        jobPids = if ($list.ok) { @($list.pids) } else { @() }
        jobPidCount = if ($list.ok) { @($list.pids).Count } else { $null }
        maxSeconds = $MaxSeconds
      }
      Add-R53Event -EventFile $EventFile -RunId $RunId -TaskId $TaskId -AgentId 'watchdog' `
        -EventType 'WATCHDOG_DETECTED' -Status 'timeout' -EvidencePath $verdictPath `
        -Fields @{ maxSeconds = $MaxSeconds; jobPidCount = $verdict.detection.jobPidCount }
      break
    }

    Start-Sleep -Milliseconds 400
  }

  Save-Verdict $verdict

  # ---------------------------------------------------------------- reclaim
  if (-not $normal) {
    $before = Get-WdJobPidList -Job $job
    $members = @()
    foreach ($mp in @($before.pids)) {
      $info = Get-R53ProcInfo -ProcId ([int]$mp)
      $members += [ordered]@{
        pid = [int]$mp; alive = $info.alive; image = $info.image
        startUtc = $info.startUtc; path = $info.path
      }
    }
    $reclaim = [ordered]@{
      startedUtc   = (Get-Date).ToUniversalTime().ToString('o')
      listBeforeOk = [bool]$before.ok
      membersBefore = $members
      memberCountBefore = $members.Count
      terminateAttempted = $false
      terminateJobOk = $null
      terminateWin32 = $null
      emptyAfterUtc = $null
      samplesAfter  = @()
      pidsAfter     = @()
      survivors     = @()
      outcome       = 'INCOMPLETE'
    }
    Add-R53Event -EventFile $EventFile -RunId $RunId -TaskId $TaskId -AgentId 'watchdog' `
      -EventType 'RECLAIM_STARTED' -Status 'in_progress' -EvidencePath $verdictPath `
      -Fields @{ jobName = $JobName; memberCountBefore = $members.Count; members = $members }

    $tr = [WD]::TerminateJobObject($job, 1)
    $reclaim.terminateAttempted = $true
    $reclaim.terminateJobOk = [bool]$tr
    $reclaim.terminateWin32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()

    $empt = Wait-WdJobEmpty -Job $job -TimeoutMs 20000 -PollMs 100
    $reclaim.samplesAfter = @($empt.samples)
    $reclaim.pidsAfter = @($empt.pids)
    if ($empt.empty) {
      $reclaim.emptyAfterUtc = (Get-Date).ToUniversalTime().ToString('o')
    }

    # Re-check each captured member: pid + recorded startUtc, so a recycled pid
    # never masquerades as a survivor (and a real survivor is never hidden).
    foreach ($m in $members) {
      $chk = Test-WdPidAliveExact -ProcId $m.pid -ExpectedStartUtc $m.startUtc
      if ($chk.alive) {
        $reclaim.survivors += [ordered]@{
          pid = $m.pid; image = $m.image; startUtc = $m.startUtc
          reason = $chk.reason; currentStartUtc = $chk.currentStartUtc
        }
      }
    }

    $reclaim.outcome = if ($empt.empty -and $reclaim.survivors.Count -eq 0) { 'RECLAIMED' }
                       elseif (-not $empt.empty) { 'JOB_NOT_EMPTY' }
                       else { 'SURVIVORS' }
    $verdict.reclaim = $reclaim
    $verdict.outcome = if ($verdict.detection.kind -eq 'TIMEOUT') { 'RECLAIMED_AFTER_TIMEOUT' } else { $reclaim.outcome }
    Save-Verdict $verdict

    Add-R53Event -EventFile $EventFile -RunId $RunId -TaskId $TaskId -AgentId 'watchdog' `
      -EventType 'RECLAIM_COMPLETED' -Status $reclaim.outcome -EvidencePath $verdictPath `
      -Fields @{
        terminateJobOk = $reclaim.terminateJobOk
        memberCountBefore = $reclaim.memberCountBefore
        jobEmptyAfter = [bool]$empt.empty
        pidsAfter = $reclaim.pidsAfter
        survivorCount = $reclaim.survivors.Count
        survivors = $reclaim.survivors
      }
  }

  Save-Verdict $verdict
  exit 0
}
catch {
  $verdict.outcome = 'FAIL_EXCEPTION'
  $verdict.failure = $_.Exception.Message + ' @ ' + $_.InvocationInfo.PositionMessage
  Save-Verdict $verdict
  exit 5
}
finally {
  if ($job -ne [IntPtr]::Zero) { $null = [WD]::CloseHandle($job) }
}
