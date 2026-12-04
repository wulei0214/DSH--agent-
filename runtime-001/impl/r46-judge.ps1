#requires -Version 5.1
<#
.SYNOPSIS
  Shared A0 evidence judgment logic (RUNTIME-46, revised by RUNTIME-47).

.DESCRIPTION
  Pure functions: they take a record set (id -> { status, detail }) and return a
  verdict per test. No file IO, no side effects, so the same code path can judge
  real historical evidence and synthetic counter-examples.

  Verdict vocabulary (R47 requires these four to be distinguishable):
    PASS                 all required conditions observed and satisfied
    FAIL                 a required condition was observed and NOT satisfied
    NOT_VERIFIED         the operation did not complete or could not be observed
    INSUFFICIENT_EVIDENCE a required field was never recorded
  Cleanup adds:
    DEFERRED             cleanup is only postponed (profile folder released on reboot)

  The rule throughout: the PRESENCE of a field is never treated as evidence that
  its VALUE satisfies the condition.
#>

function Get-Dv {
  param($Object, [string]$Name)
  if ($null -eq $Object) { return $null }
  $p = $Object.PSObject.Properties[$Name]
  if ($null -eq $p) { return $null }
  # The comma keeps an EMPTY array from being unrolled to $null by the pipeline,
  # so "recorded as empty" stays distinguishable from "never recorded".
  return ,$p.Value
}

function Test-HasField {
  param($Object, [string]$Name)
  if ($null -eq $Object) { return $false }
  return ($null -ne $Object.PSObject.Properties[$Name])
}

function Test-IsTrue {
  param($Value)
  return ($Value -eq $true)
}

function Test-IsFalse {
  param($Value)
  return ($Value -eq $false)
}

function Test-ArrayEmpty {
  param($Value)
  if ($null -eq $Value) { return $null }          # unknown, not "empty"
  return (@($Value).Count -eq 0)
}

function Test-ProbeOwner {
  param($Owner)
  return ($null -ne $Owner) -and ($Owner -like '*dsh-probe')
}

function New-Verdict {
  param([string]$Status, [string]$Reason, [hashtable]$Extra = @{})
  $o = [ordered]@{ verdict = $Status; reason = $Reason }
  foreach ($k in $Extra.Keys) { $o[$k] = $Extra[$k] }
  return $o
}

# ---------------------------------------------------------------- T-CROSS-01
function Judge-Cross01 {
  param($Detail)

  if (-not (Test-HasField $Detail 'owner')) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' 'owner was never recorded: cross-account identity is unproven'
  }
  if (-not (Test-HasField $Detail 'waitResult')) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' 'no waitResult: the termination state was never observed'
  }

  $owner  = Get-Dv $Detail 'owner'
  $wait   = Get-Dv $Detail 'waitResult'
  $exitOk = if (Test-HasField $Detail 'exitCode') { Get-Dv $Detail 'exitCode' } else { Get-Dv $Detail 'rawExitCode' }
  $obs    = Get-Dv $Detail 'exitObserved'

  if ($null -eq $exitOk) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' 'no exit code field recorded'
  }
  if ($wait -ne 0) {
    return New-Verdict 'NOT_VERIFIED' ('WAIT_TIMEOUT (' + $wait + '): the process did not exit within the budget') @{ waitResult = $wait }
  }
  if (Test-IsFalse $obs) {
    return New-Verdict 'NOT_VERIFIED' 'exitObserved=false: exit code not observed' @{ waitResult = $wait }
  }
  if ($exitOk -eq 259) {
    return New-Verdict 'NOT_VERIFIED' 'exit code 259 is STILL_ACTIVE, not an exit code' @{ exitCode = $exitOk }
  }
  if ($exitOk -ne 0) {
    return New-Verdict 'FAIL' ('non-zero exit code (' + $exitOk + ')') @{ exitCode = $exitOk }
  }
  if (-not (Test-ProbeOwner $owner)) {
    return New-Verdict 'FAIL' 'owner is not dsh-probe' @{ owner = $owner }
  }
  return New-Verdict 'PASS' 'launch + owner=dsh-probe + WAIT_OBJECT_0 + exit code 0' @{ owner = $owner; exitCode = $exitOk }
}

# ---------------------------------------------------------------- T-STDIO-01/02
function Judge-Stdio {
  param($Detail, [string]$Id)

  foreach ($f in @('owner','markerSeen','exitCode')) {
    if (-not (Test-HasField $Detail $f)) {
      return New-Verdict 'INSUFFICIENT_EVIDENCE' ($f + ' was never recorded')
    }
  }

  $owner  = Get-Dv $Detail 'owner'
  $marker = Get-Dv $Detail 'markerSeen'
  $code   = Get-Dv $Detail 'exitCode'
  $exited = Get-Dv $Detail 'exited'

  if (-not (Test-ProbeOwner $owner)) {
    return New-Verdict 'FAIL' 'owner is null or not dsh-probe: a captured marker alone cannot prove cross-account stdio' @{ owner = $owner }
  }
  if ($null -eq $exited) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' 'normal-exit state was never recorded'
  }
  if (Test-IsFalse $exited) {
    return New-Verdict 'NOT_VERIFIED' 'process did not exit normally within the budget'
  }
  if ($code -eq 259) {
    return New-Verdict 'NOT_VERIFIED' 'exit code 259 is STILL_ACTIVE, not an exit code'
  }
  if ($code -ne 0) {
    return New-Verdict 'FAIL' ('non-zero exit code (' + $code + ')') @{ exitCode = $code }
  }
  if (Test-IsFalse $marker) {
    return New-Verdict 'FAIL' 'output marker was not captured'
  }
  return New-Verdict 'PASS' 'marker + owner=dsh-probe + normal exit + exit code 0' @{ owner = $owner }
}

# ---------------------------------------------------------------- T-JOB-01
function Judge-Job01 {
  param($Detail)

  foreach ($f in @('assignOk','isInJob','terminateJobOk','waitAfterTerminate','owner')) {
    if (-not (Test-HasField $Detail $f)) {
      return New-Verdict 'INSUFFICIENT_EVIDENCE' ($f + ' was never recorded')
    }
  }
  $owner = Get-Dv $Detail 'owner'
  $assign = Get-Dv $Detail 'assignOk'
  $inJob  = Get-Dv $Detail 'isInJob'
  $term   = Get-Dv $Detail 'terminateJobOk'
  $wait   = Get-Dv $Detail 'waitAfterTerminate'

  if (-not (Test-ProbeOwner $owner)) {
    return New-Verdict 'FAIL' 'owner is null or not dsh-probe' @{ owner = $owner }
  }
  if ((Test-IsFalse $assign) -or (Test-IsFalse $inJob) -or (Test-IsFalse $term)) {
    return New-Verdict 'FAIL' 'assign / in-job / terminate reported false'
  }
  if ($wait -ne 0) {
    return New-Verdict 'NOT_VERIFIED' ('process did not exit after TerminateJobObject (wait=' + $wait + ')')
  }
  return New-Verdict 'PASS' 'assign + inJob + terminate + WAIT_OBJECT_0 + owner=dsh-probe'
}

# ---------------------------------------------------------------- T-JOB-02 (R47-01)
function Judge-Job02 {
  param($Detail)

  $required = @(
    'assignOk','resumeOk','terminateJobOk','ownerIsProbe',
    'jobPidListOk','jobPidsBefore','jobPidsAfter','pidsStillAliveAfterKill'
  )
  $missing = @($required | Where-Object { -not (Test-HasField $Detail $_) })
  if ($missing.Count -gt 0) {
    # The verdict is INSUFFICIENT because the record set is incomplete, but any
    # observable disqualifier is still reported so it cannot look like "maybe it
    # passed".
    $notes = @()
    if ((Test-IsFalse (Get-Dv $Detail 'accountDeleted')) ) { $notes += 'accountDeleted=false' }
    $leftObs = Get-Dv $Detail 'profileDirsLeft'
    if ($null -ne $leftObs -and $leftObs -ne 0) { $notes += ('profileDirsLeft=' + $leftObs) }
    if ((Test-ArrayEmpty (Get-Dv $Detail 'failedDirs')) -eq $false) { $notes += 'failedDirs non-empty' }
    $why = 'missing fields: ' + ($missing -join ', ')
    if ($notes.Count -gt 0) { $why += ' ; observable disqualifier: ' + ($notes -join ', ') }
    return New-Verdict 'INSUFFICIENT_EVIDENCE' $why @{ missingFields = $missing; disqualifiers = $notes }
  }

  $assign   = Get-Dv $Detail 'assignOk'
  $resume   = Get-Dv $Detail 'resumeOk'
  $term     = Get-Dv $Detail 'terminateJobOk'
  $ownOk    = Get-Dv $Detail 'ownerIsProbe'
  $listOk   = Get-Dv $Detail 'jobPidListOk'
  $before   = Get-Dv $Detail 'jobPidsBefore'
  $after    = Get-Dv $Detail 'jobPidsAfter'
  $alive    = Get-Dv $Detail 'pidsStillAliveAfterKill'

  # Unobservable first: without the authoritative PID list nothing can be claimed.
  if (Test-IsFalse $listOk) {
    return New-Verdict 'NOT_VERIFIED' 'jobPidListOk=false: QueryInformationJobObject could not read the job PID list'
  }
  if ($null -eq $before -or $null -eq $after -or $null -eq $alive) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' 'PID list values are null'
  }
  if (Test-IsFalse $resume) {
    return New-Verdict 'NOT_VERIFIED' 'resumeOk=false: the process was never resumed, so no tree was created'
  }

  # Observed violations.
  if (Test-IsFalse $assign) {
    return New-Verdict 'FAIL' 'assignOk=false: the process was not placed in the job'
  }
  if (-not (Test-IsTrue $ownOk)) {
    return New-Verdict 'FAIL' 'ownerIsProbe is not true'
  }
  if (Test-IsFalse $term) {
    return New-Verdict 'FAIL' 'terminateJobOk=false: TerminateJobObject failed'
  }
  if ((Test-ArrayEmpty $before) -ne $false) {
    return New-Verdict 'FAIL' 'jobPidsBefore is empty: the job never contained a process tree, so nothing was exercised'
  }
  if ((Test-ArrayEmpty $after) -ne $true) {
    return New-Verdict 'FAIL' ('jobPidsAfter still contains ' + (@($after).Count) + ' pid(s)') @{ jobPidsAfter = @($after) }
  }
  if ((Test-ArrayEmpty $alive) -ne $true) {
    return New-Verdict 'FAIL' ('pidsStillAliveAfterKill is not empty: ' + (@($alive) -join ',')) @{ pidsStillAliveAfterKill = @($alive) }
  }

  return New-Verdict 'PASS' ('job tree reclaimed: before=' + (@($before).Count) + ' after=0') @{
    jobPidsBeforeCount = @($before).Count
  }
}

# ---------------------------------------------------------------- T-REC-01
function Judge-Rec01 {
  param($Detail)

  $ident = Get-Dv $Detail 'identity'
  if ($null -eq $ident) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' 'identity triple was never recorded'
  }
  $owner = Get-Dv $ident 'owner'
  $alive = Get-Dv $ident 'capturedWhileAlive'
  if (-not (Test-ProbeOwner $owner)) {
    return New-Verdict 'FAIL' 'identity owner is not dsh-probe' @{ owner = $owner }
  }
  if (-not (Test-IsTrue $alive)) {
    return New-Verdict 'NOT_VERIFIED' 'identity was not captured while the process was alive'
  }
  return New-Verdict 'PASS' 'pid + startUtc + owner captured while alive' @{ owner = $owner }
}

# ---------------------------------------------------------------- A0-CLEANUP (R47-02)
function Judge-Cleanup {
  param($Detail)

  $required = @('accountDeleted','profileDirsLeft','removed','failedDirs','deferred','remainingDirs')
  $missing = @($required | Where-Object { -not (Test-HasField $Detail $_) })
  if ($missing.Count -gt 0) {
    # The verdict is INSUFFICIENT because the record set is incomplete, but any
    # observable disqualifier is still reported so it cannot look like "maybe it
    # passed".
    $notes = @()
    if ((Test-IsFalse (Get-Dv $Detail 'accountDeleted')) ) { $notes += 'accountDeleted=false' }
    $leftObs = Get-Dv $Detail 'profileDirsLeft'
    if ($null -ne $leftObs -and $leftObs -ne 0) { $notes += ('profileDirsLeft=' + $leftObs) }
    if ((Test-ArrayEmpty (Get-Dv $Detail 'failedDirs')) -eq $false) { $notes += 'failedDirs non-empty' }
    $why = 'missing fields: ' + ($missing -join ', ')
    if ($notes.Count -gt 0) { $why += ' ; observable disqualifier: ' + ($notes -join ', ') }
    return New-Verdict 'INSUFFICIENT_EVIDENCE' $why @{ missingFields = $missing; disqualifiers = $notes }
  }

  $acct    = Get-Dv $Detail 'accountDeleted'
  $left    = Get-Dv $Detail 'profileDirsLeft'
  $removed = Get-Dv $Detail 'removed'
  $failed  = Get-Dv $Detail 'failedDirs'
  $defer   = Get-Dv $Detail 'deferred'
  $remain  = Get-Dv $Detail 'remainingDirs'

  if (-not (Test-IsTrue $acct)) {
    return New-Verdict 'FAIL' 'accountDeleted is not true'
  }
  # Observed leftovers are failures, never PASS and never DEFERRED.
  if ((Test-ArrayEmpty $failed) -eq $false) {
    return New-Verdict 'FAIL' ('failedDirs is not empty: ' + (@($failed) -join ', ')) @{ failedDirs = @($failed) }
  }
  if ((Test-ArrayEmpty $remain) -eq $false) {
    return New-Verdict 'FAIL' ('remainingDirs is not empty: ' + (@($remain) -join ', ')) @{ remainingDirs = @($remain) }
  }
  # A genuine deferral renames the folder OUT of the dsh-probe* namespace, so
  # profileDirsLeft must be 0. A folder still in the namespace is a leftover.
  if ($left -ne 0) {
    return New-Verdict 'FAIL' ('profileDirsLeft=' + $left + ': profile folder(s) still in the dsh-probe* namespace') @{ profileDirsLeft = $left }
  }
  if ((Test-ArrayEmpty $defer) -eq $false) {
    return New-Verdict 'DEFERRED' ('cleanup postponed: ' + (@($defer) -join ', ') + ' (released on reboot)') @{ deferred = @($defer) }
  }
  if ($null -eq $removed) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' 'removed list is null'
  }
  return New-Verdict 'PASS' 'account deleted and no profile folder remains' @{ removedCount = @($removed).Count }
}

# ---------------------------------------------------------------- dispatcher
function Invoke-JudgeRecords {
  param([hashtable]$Records)

  $out = [ordered]@{}
  if ($Records.ContainsKey('T-CROSS-01')) { $out['T-CROSS-01'] = Judge-Cross01 (Get-Dv $Records['T-CROSS-01'] 'detail') }
  if ($Records.ContainsKey('T-STDIO-01')) { $out['T-STDIO-01'] = Judge-Stdio  (Get-Dv $Records['T-STDIO-01'] 'detail') 'T-STDIO-01' }
  if ($Records.ContainsKey('T-STDIO-02')) { $out['T-STDIO-02'] = Judge-Stdio  (Get-Dv $Records['T-STDIO-02'] 'detail') 'T-STDIO-02' }
  if ($Records.ContainsKey('T-JOB-01'))   { $out['T-JOB-01']   = Judge-Job01  (Get-Dv $Records['T-JOB-01'] 'detail') }
  if ($Records.ContainsKey('T-JOB-02'))   { $out['T-JOB-02']   = Judge-Job02  (Get-Dv $Records['T-JOB-02'] 'detail') }
  if ($Records.ContainsKey('T-REC-01'))   { $out['T-REC-01']   = Judge-Rec01  (Get-Dv $Records['T-REC-01'] 'detail') }
  if ($Records.ContainsKey('A0-CLEANUP')) { $out['A0-CLEANUP'] = Judge-Cleanup (Get-Dv $Records['A0-CLEANUP'] 'detail') }
  return $out
}
