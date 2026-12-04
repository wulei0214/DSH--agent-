#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-49 independent Worker-tree Watchdog.

.DESCRIPTION
  This process is the sole owner of the Job Object that contains the workers, so a
  Main crash can no longer release the job handle. It is NOT placed in the job it
  watches (verified: it never assigns its own PID and asserts this).

  State machine (state file, JSON):
    CREATED            -> watchdog has created the job, Main has not started
    ATTACHED           -> Main reported suspended workers; watchdog assigns+resumes
    RUNNING            -> Main heartbeats; watchdog only observes
    SHUTDOWN_REQUESTED -> Main asked for a normal close; watchdog waits for exit
    CLOSED             -> normal close, no kill performed
    RECLAIMED          -> Main lost; watchdog terminated the job and verified
    FAILED             -> watchdog could not guarantee reclamation
    LOST               -> watchdog itself was killed (recorded by the verifier)

  Main death detection uses a LEASE: the heartbeat timestamp must be older than
  `leaseSeconds` before the watchdog treats Main as gone. A short delay therefore
  must not trigger a kill (WD-04).

  Reclamation evidence is authoritative, never inferred:
    - job PID list BEFORE TerminateJobObject  (must be non-empty)
    - TerminateJobObject return value
    - job PID list AFTER (must be empty)
    - each captured PID re-checked as gone
    - QueryInformationJobObject failure => NOT VERIFIED, never PASS
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$StateFile,
  [Parameter(Mandatory = $true)][string]$EvidenceDir,
  [double]$LeaseSeconds = 3,
  [int]$PollMs = 200,
  [int]$ReclaimTimeoutSeconds = 20,
  # Fault injection for the reliability tests. These are recorded in the verdict.
  [switch]$InjectNoJobControl,
  [switch]$InjectUnreadableList
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'wd-lib.ps1')

New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$watchdogPid = $PID
$watchdogTriple = Get-WdProcessTriple -ProcId $watchdogPid
$runTag = [IO.Path]::GetFileNameWithoutExtension($StateFile)

$verdict = [ordered]@{
  schema          = 1
  role            = 'watchdog'
  runTag          = $runTag
  watchdogPid     = $watchdogPid
  watchdogTriple  = $watchdogTriple
  jobOwned        = $false
  stageFinal      = $null
  mainLost        = $false
  normalClose     = $false
  selfInJob       = $null
  injections      = [ordered]@{
    noJobControl   = [bool]$InjectNoJobControl
    unreadableList = [bool]$InjectUnreadableList
  }
  reclaim         = $null
  failure         = $null
  result          = $null
  events          = @()
}

function Add-WdVerdictEvent {
  param([string]$Kind, [string]$Detail = '')
  $verdict.events += [pscustomobject]@{
    t = (Get-Date).ToUniversalTime().ToString('o'); actor = 'watchdog'; kind = $Kind; detail = $Detail
  }
}

function Save-WdVerdict {
  $verdict.stageFinal = $verdict.stageFinal
  $path = Join-Path $EvidenceDir ($runTag + '.watchdog-verdict.json')
  [IO.File]::WriteAllText($path, ($verdict | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
  return $path
}

# ---------------------------------------------------------------- acquire job
$job = [IntPtr]::Zero
$jobName = $null
try {
  if ($InjectNoJobControl) {
    # Simulated loss of job control: keep a null handle on purpose.
    $job = [IntPtr]::Zero
    Add-WdVerdictEvent 'job_create_skipped' 'inject-no-job-control'
  } else {
    $job = [WD]::CreateJobObjectW([IntPtr]::Zero, $null)
    if ($job -eq [IntPtr]::Zero) {
      throw ('CreateJobObjectW failed, win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error())
    }
    $verdict.jobOwned = $true
    Add-WdVerdictEvent 'job_created' ('handle=' + $job)
  }
} catch {
  $verdict.failure = 'job creation failed: ' + $_.Exception.Message
  $verdict.result = 'FAIL'
  $verdict.stageFinal = 'FAILED'
  $path = Save-WdVerdict
  Write-Output ('WATCHDOG_RESULT=FAIL evidence=' + $path)
  exit 4
}

# Record watchdog identity into the shared state so Main can see it.
try {
  # Field-only update: never reset `stage` here, or a late watchdog start would
  # roll the state machine back from RUNNING to CREATED.
  Update-WdStateFields -StateFile $StateFile -Fields @{
    watchdogPid = $watchdogPid
    watchdogStartUtc = $watchdogTriple.startUtc
  } | Out-Null
} catch {
  Add-WdVerdictEvent 'state_write_failed' $_.Exception.Message
}

# ---------------------------------------------------------------- helpers
function Get-StateOrNull {
  try { return (Read-WdState -StateFile $StateFile) } catch { return $null }
}

function Test-MainAlive {
  param($State)
  if ($null -eq $State -or $null -eq $State.mainPid) { return $false }
  return (Test-WdPidAlive -ProcId ([int]$State.mainPid))
}

function Invoke-Reclaim {
  param($State, [string]$Reason)

  $verdict.mainLost = $true
  Add-WdVerdictEvent 'main_lost' $Reason

  $reclaim = [ordered]@{
    reason            = $Reason
    jobPidListOk      = $false
    jobPidsBefore     = @()
    jobPidsBeforeCount = 0
    terminateJobOk    = $false
    jobPidsAfter      = @()
    jobPidsAfterCount = 0
    pidsStillAlive    = @()
    perPidGone        = @()
    error             = $null
  }

  if ($InjectUnreadableList) {
    $reclaim.jobPidListOk = $false
    $reclaim.error = 'injected: QueryInformationJobObject unavailable'
    $verdict.reclaim = $reclaim
    $verdict.result = 'NOT_VERIFIED'
    Add-WdVerdictEvent 'reclaim_not_verified' 'injected unreadable pid list'
    return
  }
  if ($job -eq [IntPtr]::Zero) {
    $reclaim.error = 'no job handle: cannot reclaim'
    $verdict.reclaim = $reclaim
    $verdict.result = 'FAIL'
    Add-WdVerdictEvent 'reclaim_failed' 'no job handle'
    return
  }

  $before = Get-WdJobPidList -Job $job
  $reclaim.jobPidListOk = $before.ok
  if (-not $before.ok) {
    $reclaim.error = $before.error
    $verdict.reclaim = $reclaim
    $verdict.result = 'NOT_VERIFIED'
    Add-WdVerdictEvent 'reclaim_not_verified' $before.error
    return
  }
  $reclaim.jobPidsBefore = @($before.pids)
  $reclaim.jobPidsBeforeCount = @($before.pids).Count
  Add-WdVerdictEvent 'job_pids_before' (($before.pids) -join ',')

  $termOk = [WD]::TerminateJobObject($job, 1)
  $reclaim.terminateJobOk = [bool]$termOk
  Add-WdVerdictEvent 'terminate_job_object' ('ok=' + $termOk)

  $deadline = (Get-Date).AddSeconds($ReclaimTimeoutSeconds)
  $after = Get-WdJobPidList -Job $job
  while ($after.ok -and @($after.pids).Count -gt 0 -and (Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds $PollMs
    $after = Get-WdJobPidList -Job $job
  }
  $reclaim.jobPidsAfter = @($after.pids)
  $reclaim.jobPidsAfterCount = @($after.pids).Count
  Add-WdVerdictEvent 'job_pids_after' (($after.pids) -join ',')

  $stillAlive = @()
  $perPid = @()
  foreach ($p in @($before.pids)) {
    $alive = Test-WdPidAlive -ProcId ([int]$p)
    $perPid += [pscustomobject]@{ pid = [int]$p; aliveAfterReclaim = $alive }
    if ($alive) { $stillAlive += [int]$p }
  }
  $reclaim.pidsStillAlive = @($stillAlive)
  $reclaim.perPidGone = @($perPid)
  Add-WdVerdictEvent 'per_pid_check' ('alive=' + (@($stillAlive).Count))

  $strictFail =
    (-not $reclaim.terminateJobOk) -or
    ($reclaim.jobPidsBeforeCount -lt 1) -or
    ($reclaim.jobPidsAfterCount -ne 0) -or
    (@($stillAlive).Count -ne 0)
  $verdict.reclaim = $reclaim
  if ($strictFail) {
    $verdict.result = 'FAIL'
    Add-WdVerdictEvent 'reclaim_failed' 'a required reclaim condition was not satisfied'
  } else {
    $verdict.result = 'PASS'
    Add-WdVerdictEvent 'reclaim_passed' ('before=' + $reclaim.jobPidsBeforeCount + ' after=0')
  }
}

# Prove the watchdog is not inside the job it watches (requirement 3.2.10).
function Assert-SelfNotInJob {
  if ($job -eq [IntPtr]::Zero) { $verdict.selfInJob = 'unknown'; return }
  $list = Get-WdJobPidList -Job $job
  if (-not $list.ok) { $verdict.selfInJob = 'unknown'; return }
  $verdict.selfInJob = (@($list.pids) -contains $watchdogPid)
}

# ---------------------------------------------------------------- main loop
$exitCode = 0
$deadlineOverall = (Get-Date).AddMinutes(10)
$finished = $false

try {
  while (((Get-Date) -lt $deadlineOverall) -and (-not $finished)) {
    $state = Get-StateOrNull
    if ($null -eq $state) {
      Start-Sleep -Milliseconds $PollMs
      continue
    }

    # Acquire the named job as soon as Main published its name.
    if ($job -eq [IntPtr]::Zero -and -not $InjectNoJobControl) {
      $n = Get-Dv $state 'jobName'
      if ($n -is [string] -and $n.Length -gt 0) {
        $j = [WD]::OpenJobObjectW([WD]::JOB_OBJECT_ALL_ACCESS, $false, $n)
        if ($j -ne [IntPtr]::Zero) {
          $job = $j
          $jobName = $n
          $verdict.jobOwned = $true
          Add-WdVerdictEvent 'job_opened' ('name=' + $n + ' handle=' + $j)
        } else {
          $w32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
          Add-WdVerdictEvent 'job_open_failed' ('name=' + $n + ' win32=' + $w32)
        }
      }
    }

    switch ($state.stage) {
      'CREATED' {
        Start-Sleep -Milliseconds $PollMs
      }
      'ATTACHED' {
        $changed = $false
        $workers = @($state.workers)
        foreach ($w in $workers) {
          if ($w.assigned -and $w.resumed) { continue }
          if ($InjectNoJobControl) {
            Add-WdVerdictEvent 'assign_skipped' ('pid=' + $w.pid + ' injection')
            continue
          }
          $hProc = [WD]::OpenProcess(
            ([WD]::PROCESS_SET_QUOTA -bor [WD]::PROCESS_TERMINATE -bor [WD]::PROCESS_QUERY_LIMITED_INFORMATION),
            $false, [int]$w.pid)
          if ($hProc -eq [IntPtr]::Zero) {
            Add-WdVerdictEvent 'open_process_failed' ('pid=' + $w.pid + ' win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error())
            continue
          }
          $assigned = [WD]::AssignProcessToJobObject($job, $hProc)
          $null = [WD]::CloseHandle($hProc)
          $w | Add-Member -NotePropertyName assigned -NotePropertyValue ([bool]$assigned) -Force
          Add-WdVerdictEvent 'assign' ('pid=' + $w.pid + ' ok=' + $assigned)

          if ($assigned) {
            $hThread = [WD]::OpenThread([WD]::THREAD_SUSPEND_RESUME, $false, [int]$w.tid)
            if ($hThread -ne [IntPtr]::Zero) {
              $prev = [WD]::ResumeThread($hThread)
              $null = [WD]::CloseHandle($hThread)
              $resumed = ($prev -ne [uint32]::MaxValue)
              $w | Add-Member -NotePropertyName resumed -NotePropertyValue ([bool]$resumed) -Force
              $w | Add-Member -NotePropertyName resumePrevSuspendCount -NotePropertyValue $prev -Force
              Add-WdVerdictEvent 'resume' ('pid=' + $w.pid + ' prev=' + $prev)
            } else {
              Add-WdVerdictEvent 'open_thread_failed' ('tid=' + $w.tid + ' win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error())
            }
          }
          $changed = $true
        }
        if ($changed) {
          try {
            $fresh = Read-WdState -StateFile $StateFile
            $fresh.workers = $workers
            Write-WdState -StateFile $StateFile -State $fresh
          } catch { }
        }
        Start-Sleep -Milliseconds $PollMs
      }
      'RUNNING' {
        $hb = [datetime]::Parse($state.heartbeatUtc).ToUniversalTime()
        $age = ((Get-Date).ToUniversalTime() - $hb).TotalSeconds
        $mainAlive = Test-MainAlive -State $state

        if ($age -gt $LeaseSeconds -and -not $mainAlive) {
          Assert-SelfNotInJob
          Invoke-Reclaim -State $state -Reason ('lease expired (age=' + [math]::Round($age, 2) + 's, mainPid alive=False)')
          $finished = $true
        }
        if ($age -gt $LeaseSeconds -and $mainAlive) {
          # Lease expired but the Main process still exists: do not kill on a
          # scheduling hiccup; keep observing and record it.
          Add-WdVerdictEvent 'lease_expired_but_main_alive' ('age=' + [math]::Round($age, 2))
        }
        Start-Sleep -Milliseconds $PollMs
      }
      'SHUTDOWN_REQUESTED' {
        $verdict.normalClose = $true
        Add-WdVerdictEvent 'shutdown_requested' 'normal close path'
        # Wait for the workers to exit on their own; no kill on this path.
        $deadline = (Get-Date).AddSeconds($ReclaimTimeoutSeconds)
        while ((Get-Date) -lt $deadline) {
          $left = if ($job -ne [IntPtr]::Zero) { Get-WdJobPidList -Job $job } else { [pscustomobject]@{ ok = $false; pids = @() } }
          if ($left.ok -and @($left.pids).Count -eq 0) { break }
          Start-Sleep -Milliseconds $PollMs
        }
        $left = if ($job -ne [IntPtr]::Zero) { Get-WdJobPidList -Job $job } else { [pscustomobject]@{ ok = $false; pids = @() } }
        $verdict.reclaim = [ordered]@{
          reason = 'normal close'
          jobPidListOk = $left.ok
          jobPidsBefore = @()
          jobPidsBeforeCount = 0
          terminateJobOk = $false
          jobPidsAfter = @($left.pids)
          jobPidsAfterCount = @($left.pids).Count
          pidsStillAlive = @()
          perPidGone = @()
          error = if ($left.ok) { $null } else { $left.error }
        }
        if (-not $left.ok) {
          $verdict.result = 'NOT_VERIFIED'
          Add-WdVerdictEvent 'normal_close_not_verified' $left.error
        } elseif (@($left.pids).Count -eq 0) {
          $verdict.result = 'PASS'
          Add-WdVerdictEvent 'normal_close_passed' 'workers exited without a kill'
        } else {
          $verdict.result = 'FAIL'
          Add-WdVerdictEvent 'normal_close_failed' ('pids=' + (@($left.pids) -join ','))
        }
        $finished = $true
      }
      'CLOSED' { $finished = $true }
      'RECLAIMED' { $finished = $true }
      'FAILED' { $finished = $true }
      default { Start-Sleep -Milliseconds $PollMs }
    }
  }
} catch {
  $verdict.failure = 'watchdog loop error: ' + $_.Exception.Message
  $verdict.result = 'FAIL'
  Add-WdVerdictEvent 'loop_error' $_.Exception.Message
}

# ---------------------------------------------------------------- finalise
if ($null -eq $verdict.result) {
  $verdict.result = 'NOT_VERIFIED'
  Add-WdVerdictEvent 'watchdog_timeout' 'watchdog ended without a verdict'
}
if ($null -eq $verdict.selfInJob) { Assert-SelfNotInJob }

$finalStage = if ($verdict.normalClose) { 'CLOSED' } elseif ($verdict.mainLost) { 'RECLAIMED' } else { 'FAILED' }
if ($verdict.result -eq 'FAIL' -and -not $verdict.mainLost -and -not $verdict.normalClose) { $finalStage = 'FAILED' }
$verdict.stageFinal = $finalStage

# Keep Main's view consistent with the watchdog's outcome.
try {
  $s = Read-WdState -StateFile $StateFile
  $s | Add-Member -NotePropertyName watchdogResult -NotePropertyValue $verdict.result -Force
  $s | Add-Member -NotePropertyName watchdogStageFinal -NotePropertyValue $finalStage -Force
  Write-WdState -StateFile $StateFile -State $s
} catch { }

$path = Save-WdVerdict
if ($job -ne [IntPtr]::Zero) { $null = [WD]::CloseHandle($job) }

Write-Output ('WATCHDOG_RESULT=' + $verdict.result)
Write-Output ('WATCHDOG_STAGE=' + $finalStage)
Write-Output ('WATCHDOG_PID=' + $watchdogPid)
Write-Output ('WATCHDOG_SELF_IN_JOB=' + $verdict.selfInJob)
Write-Output ('evidence=' + $path)

switch ($verdict.result) {
  'PASS'                  { exit 0 }
  'NOT_VERIFIED'          { exit 5 }
  'INSUFFICIENT_EVIDENCE' { exit 6 }
  default                 { exit 4 }
}
