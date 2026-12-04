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
  jobIdentity     = $null
  stageFinal      = $null
  mainLost        = $false
  normalClose     = $false
  selfInJob       = $null
  selfInJobBasis  = $null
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
# ROOT CAUSE (R49 WD-02, proven by RCA): this block used to create its OWN
# anonymous job unconditionally. Because `$job` was then non-zero, the
# "open the named job" branch further down (guarded by `$job -ne Zero`) never
# ran — the watchdog watched an EMPTY private job, terminated that empty job,
# and reported terminateJobOk=true with an empty PID list. It never touched
# Main's job. The watchdog must NEVER create the job it is supposed to reclaim:
# only Main creates it, the watchdog only OPENS it by name and proves identity.
$job = [IntPtr]::Zero
$jobName = $null
$jobFingerprintExpected = $null
$jobIdentity = [ordered]@{
  attemptCount   = 0
  opened         = $false
  openWin32      = $null
  fingerprintExpected = $null
  fingerprintObserved = $null
  fingerprintOk  = $null
  membershipRegions = @()      # pid sets read from the job, cross-checked with state
  proven         = $false
  error          = $null
}
if ($InjectNoJobControl) {
  # Simulated loss of job control. The handle is still opened on purpose (so the
  # case exercises the REAL object and identity path); only the reclaim decision
  # pretends control is absent. A case that never opens the job would test
  # "no handle", which is a different scenario.
  Add-WdVerdictEvent 'job_control_injected_lost' 'inject-no-job-control (handle still opened for identity evidence)'
}
$verdict.jobIdentity = $jobIdentity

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
    reason             = $Reason
    jobHandlePresent   = ($job -ne [IntPtr]::Zero)
    identityProven     = [bool]$jobIdentity.proven
    identityError      = $jobIdentity.error
    jobPidListOk       = $false
    jobPidsBefore      = @()
    jobPidsBeforeCount = 0
    pidsBeforeTriples  = @()
    terminateJobOk     = $false
    terminateWin32     = $null
    jobPidsAfter       = @()
    jobPidsAfterCount  = $null
    jobEmptyObserved   = $false
    jobEmptyPollCount  = 0
    pidsStillAlive     = @()
    perPidGone         = @()
    # R51-02 (L-3): kernel-maintained counters, read through OUR OWN job handle.
    # This is the external anchor for the member set: it comes from the job object,
    # not from anything either party serialised to JSON.
    accountingBefore   = $null
    accountingSamplesBefore = @()
    strictListBefore   = $null
    strictListAfter    = $null
    error              = $null
  }

  if ($InjectUnreadableList) {
    $reclaim.jobPidListOk = $false
    $reclaim.error = 'injected: QueryInformationJobObject unavailable'
    $verdict.reclaim = $reclaim
    $verdict.result = 'NOT_VERIFIED'
    Add-WdVerdictEvent 'reclaim_not_verified' 'injected unreadable pid list'
    return
  }
  # Injected loss of control: the handle exists and identity is provable, but the
  # watchdog must not act as if it can reclaim. Record the REAL observation of the
  # member list (it is readable) so the evidence says "job had N processes and we
  # deliberately did not terminate them", not "the list was unreadable".
  if ($InjectNoJobControl) {
    $observed = if ($job -ne [IntPtr]::Zero) { Get-WdJobPidList -Job $job } else { [pscustomobject]@{ ok = $false; pids = @(); error = 'no handle' } }
    $reclaim.jobPidListOk = [bool]$observed.ok
    $reclaim.jobPidsBefore = @($observed.pids)
    $reclaim.jobPidsBeforeCount = @($observed.pids).Count
    $reclaim.error = 'injected: job control assumed lost; refusing to terminate or claim success'
    $verdict.reclaim = $reclaim
    $verdict.result = 'FAIL'
    Add-WdVerdictEvent 'reclaim_failed' ('inject-no-job-control: no reclaim attempted; observedPids=' + (@($observed.pids) -join ','))
    return
  }
  if ($job -eq [IntPtr]::Zero) {
    $reclaim.error = 'no job handle: cannot reclaim'
    $verdict.reclaim = $reclaim
    $verdict.result = 'FAIL'
    Add-WdVerdictEvent 'reclaim_failed' 'no job handle'
    return
  }
  # A kill against an unproven object is never a reclaim. This is the guard that
  # the previous revision lacked: it terminated a private empty job and counted
  # the successful call as evidence.
  if (-not $jobIdentity.proven) {
    $reclaim.error = 'job object identity not proven: refusing to claim reclamation'
    $verdict.reclaim = $reclaim
    $verdict.result = 'NOT_VERIFIED'
    Add-WdVerdictEvent 'reclaim_not_verified' ('identity not proven: ' + [string]$jobIdentity.error)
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

  # ---- R51-02 (L-3): independent accounting observation BEFORE termination ----
  # Sample the counters REPEATEDLY, not once. TotalProcesses is a monotonic lifetime
  # counter (verified on this host: it only ever grows, TotalTerminatedProcesses stays
  # 0), so a single before/after pair can be forged by editing both numbers to any
  # self-consistent values. A series of samples taken while the run progresses cannot
  # be flattened that way without contradicting itself.
  $acctSamples = @()
  for ($si = 0; $si -lt 3; $si++) {
    $s = Get-WdJobAccounting -Job $job
    $acctSamples += [ordered]@{
      t = (Get-Date).ToUniversalTime().ToString('o')
      ok = [bool]$s.ok
      totalProcesses  = $s.totalProcesses
      activeProcesses = $s.activeProcesses
      totalTerminated = $s.totalTerminated
      error = $s.error
    }
    if ($si -lt 2) { Start-Sleep -Milliseconds 120 }
  }
  $acctB = Get-WdJobAccounting -Job $job
  $reclaim.accountingBefore = [ordered]@{
    ok = [bool]$acctB.ok
    totalProcesses  = $acctB.totalProcesses
    activeProcesses = $acctB.activeProcesses
    totalTerminated = $acctB.totalTerminated
    error = $acctB.error
  }
  $reclaim.accountingSamplesBefore = @($acctSamples)
  $strictB = Get-WdJobPidListStrict -Job $job
  $reclaim.strictListBefore = [ordered]@{
    ok = [bool]$strictB.ok
    complete = [bool]$strictB.complete
    assigned = $strictB.assigned
    returned = $strictB.returned
    pids = @($strictB.pids)
    error = $strictB.error
  }
  Add-WdVerdictEvent 'accounting_before' ('ok=' + $acctB.ok + ' total=' + $acctB.totalProcesses +
    ' active=' + $acctB.activeProcesses + ' terminated=' + $acctB.totalTerminated +
    ' strictListComplete=' + $strictB.complete + ' assigned=' + $strictB.assigned)

  # Capture pid + start time for each member WHILE it is alive, so a later
  # "gone" check cannot be satisfied by pid reuse.
  $triples = @()
  foreach ($p in @($before.pids)) { $triples += (Get-WdProcessTriple -ProcId ([int]$p)) }
  $reclaim.pidsBeforeTriples = @($triples)
  Add-WdVerdictEvent 'job_pids_before' (($before.pids) -join ',')

  # An empty job at reclaim time is NOT success: it proves nothing was in the job
  # to begin with. Fail loudly instead of terminating an empty object.
  if (@($before.pids).Count -lt 1) {
    $reclaim.error = 'job contained no processes before termination: nothing was reclaimed'
    $verdict.reclaim = $reclaim
    $verdict.result = 'FAIL'
    Add-WdVerdictEvent 'reclaim_failed' 'job was already empty before TerminateJobObject'
    return
  }

  $termOk = [WD]::TerminateJobObject($job, 1)
  $termWin32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
  $reclaim.terminateJobOk = [bool]$termOk
  $reclaim.terminateWin32 = $termWin32
  Add-WdVerdictEvent 'terminate_job_object' ('ok=' + $termOk + ' win32=' + $termWin32)

  # Wait for the JOB to report empty (lifecycle fact, not a fixed sleep).
  $empty = Wait-WdJobEmpty -Job $job -TimeoutMs ($ReclaimTimeoutSeconds * 1000) -PollMs $PollMs
  $reclaim.jobEmptyObserved = [bool]$empty.empty
  $reclaim.jobEmptyPollCount = @($empty.samples).Count
  $reclaim.jobPidsAfter = @($empty.pids)
  $reclaim.jobPidsAfterCount = if ($empty.ok) { @($empty.pids).Count } else { $null }
  if (-not $empty.ok -and $empty.error) { $reclaim.error = $empty.error }
  Add-WdVerdictEvent 'job_pids_after' ('pids=' + (@($empty.pids) -join ',') + ' polls=' + $reclaim.jobEmptyPollCount)

  # Per-pid confirmation, start-time aware, each waited on rather than assumed.
  $stillAlive = @()
  $perPid = @()
  foreach ($t in @($triples)) {
    $w = Wait-WdPidGone -ProcId ([int]$t.pid) -ExpectedStartUtc $t.startUtc -TimeoutMs 8000 -PollMs 100
    $perPid += [pscustomobject]@{
      pid                = [int]$t.pid
      startUtc           = $t.startUtc
      gone               = [bool]$w.gone
      timedOut           = [bool]$w.timedOut
      checks             = $w.checks
      lastReason         = $w.last.reason
      aliveAfterReclaim  = -not [bool]$w.gone
    }
    if (-not $w.gone) { $stillAlive += [int]$t.pid }
  }
  $reclaim.pidsStillAlive = @($stillAlive)
  $reclaim.perPidGone = @($perPid)
  Add-WdVerdictEvent 'per_pid_check' ('checked=' + @($perPid).Count + ' alive=' + (@($stillAlive).Count))

  # ---- R51-02 (L-3): independent accounting observation AFTER termination ----
  $acctA = Get-WdJobAccounting -Job $job
  $reclaim.accountingAfter = [ordered]@{
    ok = [bool]$acctA.ok
    totalProcesses  = $acctA.totalProcesses
    activeProcesses = $acctA.activeProcesses
    totalTerminated = $acctA.totalTerminated
    error = $acctA.error
  }
  $strictA = Get-WdJobPidListStrict -Job $job
  $reclaim.strictListAfter = [ordered]@{
    ok = [bool]$strictA.ok
    complete = [bool]$strictA.complete
    assigned = $strictA.assigned
    returned = $strictA.returned
    pids = @($strictA.pids)
    error = $strictA.error
  }
  Add-WdVerdictEvent 'accounting_after' ('ok=' + $acctA.ok + ' total=' + $acctA.totalProcesses +
    ' active=' + $acctA.activeProcesses + ' terminated=' + $acctA.totalTerminated +
    ' strictListComplete=' + $strictA.complete + ' assigned=' + $strictA.assigned)

  # ---- R51-02 (L-3) verdict inputs: accounting must be READABLE and CONSISTENT ----
  # A failed accounting read is never treated as "zero processes"; it is a missing
  # observation. Windows does not reliably populate TotalTerminatedProcesses, so
  # that counter is recorded but NOT required to be non-zero (documented behaviour,
  # verified on this host: it stayed 0 after a successful terminate).
  $acctProblems = @()
  if (-not $acctB.ok) { $acctProblems += ('before-unreadable:' + [string]$acctB.error) }
  if (-not $acctA.ok) { $acctProblems += ('after-unreadable:' + [string]$acctA.error) }
  if (-not $strictB.ok) { $acctProblems += ('before-list-failed:' + [string]$strictB.error) }
  if (-not $strictA.ok) { $acctProblems += ('after-list-failed:' + [string]$strictA.error) }
  if (-not $strictB.complete) { $acctProblems += 'before-list-truncated' }
  if (-not $strictA.complete) { $acctProblems += 'after-list-truncated' }

  $acctConsistent = $null
  if ($acctProblems.Count -eq 0) {
    $acctProblems = @()
    # Before: accounting active count must equal the strict list size and both must
    # cover the same members the ordinary read returned.
    $strictBPids = @($strictB.pids | ForEach-Object { [int]$_ })
    $plainBPids  = @($before.pids | ForEach-Object { [int]$_ })
    if ([int64]$acctB.activeProcesses -ne [int64]$strictBPids.Count) {
      $acctProblems += ('before-active(' + $acctB.activeProcesses + ')!=list(' + $strictBPids.Count + ')')
    }
    $missingInStrict = @($plainBPids | Where-Object { $strictBPids -notcontains $_ })
    if ($missingInStrict.Count -gt 0) {
      $acctProblems += ('before-list-does-not-cover:' + ($missingInStrict -join ','))
    }
    if ([int64]$acctB.totalProcesses -lt [int64]$acctB.activeProcesses) {
      $acctProblems += ('before-total(' + $acctB.totalProcesses + ')<active(' + $acctB.activeProcesses + ')')
    }
    # After: the whole point - the kernel must report zero live members.
    if ([int64]$acctA.activeProcesses -ne 0) {
      $acctProblems += ('after-active-not-zero:' + $acctA.activeProcesses)
    }
    if ([int64]$acctA.totalProcesses -lt [int64]$acctB.totalProcesses) {
      $acctProblems += ('after-total-shrank:' + $acctA.totalProcesses + '<' + $acctB.totalProcesses)
    }
    if (@($strictA.pids).Count -ne 0) {
      $acctProblems += ('after-list-not-empty:' + (@($strictA.pids) -join ','))
    }
    $acctConsistent = ($acctProblems.Count -eq 0)
  }
  $reclaim.accountingConsistent = $acctConsistent
  $reclaim.accountingProblems = @($acctProblems)
  if ($acctProblems.Count -gt 0) {
    Add-WdVerdictEvent 'accounting_inconsistent' ($acctProblems -join ' | ')
  } else {
    Add-WdVerdictEvent 'accounting_consistent' ('before=' + $acctB.activeProcesses + ' after=' + $acctA.activeProcesses)
  }

  $strictFail =
    (-not $reclaim.identityProven) -or
    (-not $reclaim.terminateJobOk) -or
    ($reclaim.jobPidsBeforeCount -lt 1) -or
    (-not $reclaim.jobEmptyObserved) -or
    (@($stillAlive).Count -ne 0) -or
    ($acctConsistent -ne $true)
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
  if ($job -eq [IntPtr]::Zero) {
    # No job handle (lost control / injection). We can still prove the negative
    # if this process is in NO job at all: then it cannot be in the watched one.
    $hSelf0 = [WD]::OpenProcess([WD]::PROCESS_QUERY_LIMITED_INFORMATION, $false, $watchdogPid)
    if ($hSelf0 -ne [IntPtr]::Zero) {
      $inAny = $false
      $ok0 = [WD]::IsProcessInJob($hSelf0, [IntPtr]::Zero, [ref]$inAny)
      $null = [WD]::CloseHandle($hSelf0)
      if ($ok0 -and -not $inAny) {
        $verdict.selfInJob = $false
        $verdict.selfInJobBasis = 'no job handle, but this process is in NO job at all'
        return
      }
    }
    $verdict.selfInJob = 'unknown'
    $verdict.selfInJobBasis = 'no job handle and ambient job membership not proven absent'
    return
  }
  # Ask the kernel directly about OUR OWN pid, not just the job's member list:
  # the list can be unreadable (injection, error) while this test still works.
  $hSelf = [WD]::OpenProcess([WD]::PROCESS_QUERY_LIMITED_INFORMATION, $false, $watchdogPid)
  if ($hSelf -ne [IntPtr]::Zero) {
    $inJob = $false
    $ok = [WD]::IsProcessInJob($hSelf, $job, [ref]$inJob)
    $null = [WD]::CloseHandle($hSelf)
    if ($ok) {
      $verdict.selfInJob = [bool]$inJob
      $verdict.selfInJobBasis = 'IsProcessInJob(self, opened job)'
      return
    }
  }
  $list = Get-WdJobPidList -Job $job
  if (-not $list.ok) { $verdict.selfInJob = 'unknown'; $verdict.selfInJobBasis = 'job list unreadable and IsProcessInJob failed'; return }
  $verdict.selfInJob = (@($list.pids) -contains $watchdogPid)
  $verdict.selfInJobBasis = 'job member list contains self'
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

    # OPEN Main's named job. This is the only way the watchdog ever gets a job
    # handle; it deliberately never creates one (see the RCA note above).
    if ($job -eq [IntPtr]::Zero) {
      $n = Get-WdField $state 'jobName'
      $expectedFp = Get-WdField $state 'jobFingerprint'
      if ($n -is [string] -and $n.Length -gt 0) {
        $jobIdentity.attemptCount++
        $j = [WD]::OpenJobObjectW([WD]::JOB_OBJECT_ALL_ACCESS, $false, $n)
        if ($j -ne [IntPtr]::Zero) {
          $job = $j
          $jobName = $n
          $jobFingerprintExpected = $expectedFp
          $jobIdentity.opened = $true
          $jobIdentity.openWin32 = 0
          $jobIdentity.fingerprintExpected = $expectedFp
          $verdict.jobOwned = $true
          Add-WdVerdictEvent 'job_opened' ('name=' + $n + ' handle=' + $j + ' expectedFingerprint=' + $expectedFp)
        } else {
          $w32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
          $jobIdentity.openWin32 = $w32
          Add-WdVerdictEvent 'job_open_failed' ('name=' + $n + ' win32=' + $w32 + ' attempt=' + $jobIdentity.attemptCount)
        }
      }
    }

    # Identity must be proven BEFORE any kill decision, not after.
    if ($job -ne [IntPtr]::Zero -and -not $jobIdentity.proven) {
      if ($null -eq $jobFingerprintExpected -or $jobFingerprintExpected -isnot [int]) {
        $jobIdentity.fingerprintOk = $null
        $jobIdentity.error = 'state carries no integer jobFingerprint; object identity cannot be proven'
        Add-WdVerdictEvent 'identity_unprovable' ('jobFingerprint=' + $jobFingerprintExpected)
      } else {
        $same = Test-WdSameJobObject -Job $job -ExpectedActiveProcessLimit ([uint32]$jobFingerprintExpected)
        $jobIdentity.fingerprintOk = [bool]$same.proven
        $jobIdentity.fingerprintObserved = $same.observed
        if ($same.proven) {
          $jobIdentity.proven = $true
          Add-WdVerdictEvent 'identity_proven' ('activeProcessLimit=' + $same.observed + ' expected=' + $same.expected)
        } else {
          $jobIdentity.error = if ($same.observable) {
            'activeProcessLimit mismatch: observed=' + $same.observed + ' expected=' + $same.expected
          } else { $same.error }
          Add-WdVerdictEvent 'identity_mismatch' ([string]$jobIdentity.error)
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

        # Normal close must prove BOTH facts, not just "main said so":
        #   1. the work actually drained (job observed empty), and
        #   2. no kill was used (terminateJobOk stays false on this path).
        $drained = if ($job -ne [IntPtr]::Zero) {
          Wait-WdJobEmpty -Job $job -TimeoutMs ($ReclaimTimeoutSeconds * 1000) -PollMs $PollMs
        } else {
          [pscustomobject]@{ empty = $false; ok = $false; pids = @(); error = 'no job handle'; samples = @() }
        }
        $verdict.reclaim = [ordered]@{
          reason            = 'normal close'
          jobPidListOk      = [bool]$drained.ok
          jobPidsBefore     = @()
          jobPidsBeforeCount = 0
          terminateJobOk    = $false
          jobPidsAfter      = @($drained.pids)
          jobPidsAfterCount = @($drained.pids).Count
          jobEmptyObserved  = [bool]$drained.empty
          jobEmptyPollCount = @($drained.samples).Count
          pidsStillAlive    = @()
          perPidGone        = @()
          error             = $drained.error
        }
        if (-not $drained.ok) {
          $verdict.result = 'NOT_VERIFIED'
          Add-WdVerdictEvent 'normal_close_not_verified' ([string]$drained.error)
        } elseif ($drained.empty) {
          $verdict.result = 'PASS'
          Add-WdVerdictEvent 'normal_close_passed' ('workers exited without a kill; polls=' + @($drained.samples).Count)
        } else {
          $verdict.result = 'FAIL'
          Add-WdVerdictEvent 'normal_close_failed' ('pids still present=' + (@($drained.pids) -join ','))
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

# A PASS is only possible when the object was proven AND the job handle was real.
# Downgrade here so no injection path or early-exit path can drift into a PASS.
if ($verdict.result -eq 'PASS') {
  if ($job -eq [IntPtr]::Zero) {
    $verdict.result = 'NOT_VERIFIED'
    Add-WdVerdictEvent 'downgrade_no_job_handle' 'PASS requires a real job handle'
  } elseif (-not $InjectNoJobControl -and -not $jobIdentity.proven) {
    $verdict.result = 'NOT_VERIFIED'
    Add-WdVerdictEvent 'downgrade_identity_unproven' 'PASS requires proven job object identity'
  }
}

# R51-02 (L-5): the terminal stage must describe what actually happened.
# The old rule mapped "Main was lost" to RECLAIMED unconditionally, so a FAILED or
# NOT_VERIFIED reclaim still reported stageFinal=RECLAIMED - which reads as success.
# Now: RECLAIMED only when the verdict is PASS; CLOSED only for a normal close;
# anything else is FAILED.
$finalStage =
  if ($verdict.result -eq 'PASS' -and $verdict.normalClose) { 'CLOSED' }
  elseif ($verdict.result -eq 'PASS' -and $verdict.mainLost) { 'RECLAIMED' }
  elseif ($verdict.mainLost) { 'FAILED' }
  else { 'FAILED' }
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
