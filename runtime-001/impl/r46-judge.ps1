#requires -Version 5.1
<#
.SYNOPSIS
  Shared A0 evidence judgment logic (RUNTIME-46, hardened by RUNTIME-47 / RUNTIME-48).

.DESCRIPTION
  Pure functions: they take a record set (id -> { status, detail }) and return a
  verdict. No file IO, no side effects, so the same code path judges real
  historical evidence and synthetic counter-examples.

  RUNTIME-48 hardening:
    - booleans must be REAL booleans: `$v -is [bool] -and $v -eq $true`.
      $null, "true" (string) and 1 (integer) are NOT boolean evidence.
    - collections must be REAL collections. Four states are distinguished:
      MISSING / NULL / WRONG_TYPE / EMPTY / NONEMPTY.
      `$null` is NOT an empty array.
    - a failed or empty assertion set is FAIL, never a silent PASS.

  Verdict vocabulary:
    PASS                 all required conditions observed and satisfied
    FAIL                 a required condition was observed and NOT satisfied
    NOT_VERIFIED         the operation did not complete or could not be observed
    INSUFFICIENT_EVIDENCE a required field is missing, null or of the wrong type
  Cleanup adds:
    DEFERRED             cleanup is only postponed (profile released on reboot)
#>

# ---------------------------------------------------------------- value access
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

# ---------------------------------------------------------------- strict checks
function Get-BoolState {
  # Returns one of: MISSING / NULL / WRONG_TYPE / TRUE / FALSE
  param($Object, [string]$Name)
  if (-not (Test-HasField $Object $Name)) { return 'MISSING' }
  $v = Get-Dv $Object $Name
  if ($null -eq $v) { return 'NULL' }
  if (-not ($v -is [bool])) { return 'WRONG_TYPE' }
  if ($v -eq $true) { return 'TRUE' }
  return 'FALSE'
}

function Test-StrictTrue {
  param($Object, [string]$Name)
  return ((Get-BoolState $Object $Name) -eq 'TRUE')
}

function Test-StrictFalse {
  param($Object, [string]$Name)
  return ((Get-BoolState $Object $Name) -eq 'FALSE')
}

function Get-NumberState {
  # Returns MISSING / NULL / WRONG_TYPE / value
  param($Object, [string]$Name)
  if (-not (Test-HasField $Object $Name)) { return 'MISSING' }
  $v = Get-Dv $Object $Name
  if ($null -eq $v) { return 'NULL' }
  if ($v -is [bool]) { return 'WRONG_TYPE' }          # bool is not a number here
  if (-not ($v -is [int] -or $v -is [long] -or $v -is [int16] -or
            $v -is [uint32] -or $v -is [uint64] -or $v -is [double] -or $v -is [decimal])) {
    return 'WRONG_TYPE'
  }
  return $v
}

function Get-CollectionState {
  # Returns MISSING / NULL / WRONG_TYPE / EMPTY / NONEMPTY.
  # A string is enumerable but is NOT a collection field.
  param($Object, [string]$Name)
  if (-not (Test-HasField $Object $Name)) { return 'MISSING' }
  $v = Get-Dv $Object $Name
  if ($null -eq $v) { return 'NULL' }
  if ($v -is [string]) { return 'WRONG_TYPE' }
  if (-not ($v -is [System.Collections.IEnumerable])) { return 'WRONG_TYPE' }
  if (@($v).Count -eq 0) { return 'EMPTY' }
  return 'NONEMPTY'
}

function Get-OwnerState {
  # Returns MISSING / NULL / WRONG_TYPE / PROBE / OTHER
  param($Object, [string]$Name)
  if (-not (Test-HasField $Object $Name)) { return 'MISSING' }
  $v = Get-Dv $Object $Name
  if ($null -eq $v) { return 'NULL' }
  if (-not ($v -is [string])) { return 'WRONG_TYPE' }
  if ($v -like '*dsh-probe') { return 'PROBE' }
  return 'OTHER'
}

# Kept for callers that only need a yes/no owner test.
function Test-ProbeOwner {
  param($Object, [string]$Name = 'owner')
  return ((Get-OwnerState $Object $Name) -eq 'PROBE')
}

function New-Verdict {
  param([string]$Status, [string]$Reason, [hashtable]$Extra = @{})
  $o = [ordered]@{ verdict = $Status; reason = $Reason }
  foreach ($k in $Extra.Keys) { $o[$k] = $Extra[$k] }
  return $o
}

function Get-EvidenceProblem {
  # Collapses invalid-evidence states into one message, so every judge reports
  # the same way.
  param([hashtable]$States)
  $bad = @()
  foreach ($k in $States.Keys) {
    $s = $States[$k]
    if ($s -in @('MISSING','NULL','WRONG_TYPE')) { $bad += ($k + '=' + $s) }
  }
  return $bad
}

# ---------------------------------------------------------------- T-CROSS-01
function Judge-Cross01 {
  param($Detail)

  $ownerState = Get-OwnerState $Detail 'owner'
  $waitState  = Get-NumberState $Detail 'waitResult'
  $exitState  = Get-NumberState $Detail 'exitCode'
  if ($exitState -in @('MISSING','NULL','WRONG_TYPE')) {
    $exitState = Get-NumberState $Detail 'rawExitCode'
  }
  $obsState   = Get-BoolState $Detail 'exitObserved'

  $bad = Get-EvidenceProblem @{
    owner = $ownerState; waitResult = $waitState; exitCode = $exitState; exitObserved = $obsState
  }
  if ($bad.Count -gt 0) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' ('invalid evidence: ' + ($bad -join ', ')) @{ invalidFields = $bad }
  }

  if ($ownerState -ne 'PROBE') {
    return New-Verdict 'FAIL' 'owner is not dsh-probe' @{ owner = (Get-Dv $Detail 'owner') }
  }
  if ($waitState -ne 0) {
    return New-Verdict 'NOT_VERIFIED' ('WAIT_TIMEOUT (' + $waitState + '): the process did not exit within the budget')
  }
  if ($obsState -ne 'TRUE') {
    return New-Verdict 'NOT_VERIFIED' ('exitObserved=' + $obsState + ': exit code was not observed')
  }
  if ($exitState -eq 259) {
    return New-Verdict 'NOT_VERIFIED' 'exit code 259 is STILL_ACTIVE, not an exit code'
  }
  if ($exitState -ne 0) {
    return New-Verdict 'FAIL' ('non-zero exit code (' + $exitState + ')') @{ exitCode = $exitState }
  }
  return New-Verdict 'PASS' 'launch + owner=dsh-probe + WAIT_OBJECT_0 + exit code 0' @{ owner = (Get-Dv $Detail 'owner') }
}

# ---------------------------------------------------------------- T-STDIO-01/02
function Judge-Stdio {
  param($Detail, [string]$Id)

  $ownerState  = Get-OwnerState $Detail 'owner'
  $markerState = Get-BoolState  $Detail 'markerSeen'
  $exitState   = Get-NumberState $Detail 'exitCode'
  $exitedState = Get-BoolState  $Detail 'exited'

  $bad = Get-EvidenceProblem @{
    owner = $ownerState; markerSeen = $markerState; exitCode = $exitState; exited = $exitedState
  }
  if ($bad.Count -gt 0) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' ('invalid evidence: ' + ($bad -join ', ')) @{ invalidFields = $bad }
  }

  if ($ownerState -ne 'PROBE') {
    return New-Verdict 'FAIL' 'owner is null or not dsh-probe: a captured marker alone cannot prove cross-account stdio' @{ owner = (Get-Dv $Detail 'owner') }
  }
  if ($exitedState -ne 'TRUE') {
    return New-Verdict 'NOT_VERIFIED' ('exited=' + $exitedState + ': process did not exit normally within the budget')
  }
  if ($exitState -eq 259) {
    return New-Verdict 'NOT_VERIFIED' 'exit code 259 is STILL_ACTIVE, not an exit code'
  }
  if ($exitState -ne 0) {
    return New-Verdict 'FAIL' ('non-zero exit code (' + $exitState + ')') @{ exitCode = $exitState }
  }
  if ($markerState -ne 'TRUE') {
    return New-Verdict 'FAIL' 'output marker was not captured'
  }
  return New-Verdict 'PASS' 'marker + owner=dsh-probe + normal exit + exit code 0' @{ owner = (Get-Dv $Detail 'owner') }
}

# ---------------------------------------------------------------- T-JOB-01
function Judge-Job01 {
  param($Detail)

  $assign = Get-BoolState  $Detail 'assignOk'
  $inJob  = Get-BoolState  $Detail 'isInJob'
  $term   = Get-BoolState  $Detail 'terminateJobOk'
  $wait   = Get-NumberState $Detail 'waitAfterTerminate'
  $owner  = Get-OwnerState $Detail 'owner'

  $bad = Get-EvidenceProblem @{
    assignOk = $assign; isInJob = $inJob; terminateJobOk = $term
    waitAfterTerminate = $wait; owner = $owner
  }
  if ($bad.Count -gt 0) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' ('invalid evidence: ' + ($bad -join ', ')) @{ invalidFields = $bad }
  }

  if ($owner -ne 'PROBE') {
    return New-Verdict 'FAIL' 'owner is null or not dsh-probe' @{ owner = (Get-Dv $Detail 'owner') }
  }
  if (($assign -ne 'TRUE') -or ($inJob -ne 'TRUE') -or ($term -ne 'TRUE')) {
    return New-Verdict 'FAIL' ('assign=' + $assign + ' isInJob=' + $inJob + ' terminate=' + $term)
  }
  if ($wait -ne 0) {
    return New-Verdict 'NOT_VERIFIED' ('process did not exit after TerminateJobObject (wait=' + $wait + ')')
  }
  return New-Verdict 'PASS' 'assign + inJob + terminate + WAIT_OBJECT_0 + owner=dsh-probe'
}

# ---------------------------------------------------------------- T-JOB-02 (R47-01 / R48-01 / R48-02)
function Judge-Job02 {
  param($Detail)

  $boolFields = @('assignOk','resumeOk','terminateJobOk','ownerIsProbe','jobPidListOk')
  $collFields = @('jobPidsBefore','jobPidsAfter','pidsStillAliveAfterKill')

  $states = @{}
  foreach ($f in $boolFields) { $states[$f] = Get-BoolState $Detail $f }
  foreach ($f in $collFields) { $states[$f] = Get-CollectionState $Detail $f }

  $bad = Get-EvidenceProblem $states
  if ($bad.Count -gt 0) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' ('invalid evidence: ' + ($bad -join ', ')) @{ invalidFields = $bad }
  }

  # Unobservable first: without the authoritative PID list nothing can be claimed.
  if ($states['jobPidListOk'] -ne 'TRUE') {
    return New-Verdict 'NOT_VERIFIED' ('jobPidListOk=' + $states['jobPidListOk'] + ': QueryInformationJobObject could not read the job PID list')
  }
  if ($states['resumeOk'] -ne 'TRUE') {
    return New-Verdict 'NOT_VERIFIED' ('resumeOk=' + $states['resumeOk'] + ': the process was never resumed, so no tree was created')
  }

  # Observed violations.
  if ($states['assignOk'] -ne 'TRUE') {
    return New-Verdict 'FAIL' ('assignOk=' + $states['assignOk'] + ': the process was not placed in the job')
  }
  if ($states['ownerIsProbe'] -ne 'TRUE') {
    return New-Verdict 'FAIL' ('ownerIsProbe=' + $states['ownerIsProbe'])
  }
  if ($states['terminateJobOk'] -ne 'TRUE') {
    return New-Verdict 'FAIL' ('terminateJobOk=' + $states['terminateJobOk'] + ': TerminateJobObject failed')
  }
  if ($states['jobPidsBefore'] -ne 'NONEMPTY') {
    return New-Verdict 'FAIL' ('jobPidsBefore=' + $states['jobPidsBefore'] + ': the job never contained a process tree, so nothing was exercised')
  }
  if ($states['jobPidsAfter'] -ne 'EMPTY') {
    return New-Verdict 'FAIL' ('jobPidsAfter=' + $states['jobPidsAfter'] + ': PIDs remained in the job after TerminateJobObject')
  }
  if ($states['pidsStillAliveAfterKill'] -ne 'EMPTY') {
    return New-Verdict 'FAIL' ('pidsStillAliveAfterKill=' + $states['pidsStillAliveAfterKill'] + ': captured PIDs survived the kill')
  }

  return New-Verdict 'PASS' ('job tree reclaimed: before=' + (@(Get-Dv $Detail 'jobPidsBefore').Count) + ' after=0')
}

# ---------------------------------------------------------------- T-REC-01
function Judge-Rec01 {
  param($Detail)

  $ident = Get-Dv $Detail 'identity'
  if ($null -eq $ident) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' 'identity triple was never recorded'
  }
  $ownerState = Get-OwnerState $ident 'owner'
  $aliveState = Get-BoolState  $ident 'capturedWhileAlive'
  $bad = Get-EvidenceProblem @{ owner = $ownerState; capturedWhileAlive = $aliveState }
  if ($bad.Count -gt 0) {
    return New-Verdict 'INSUFFICIENT_EVIDENCE' ('invalid evidence: ' + ($bad -join ', ')) @{ invalidFields = $bad }
  }
  if ($ownerState -ne 'PROBE') {
    return New-Verdict 'FAIL' 'identity owner is not dsh-probe' @{ owner = (Get-Dv $ident 'owner') }
  }
  if ($aliveState -ne 'TRUE') {
    return New-Verdict 'NOT_VERIFIED' ('capturedWhileAlive=' + $aliveState + ': identity was not captured while the process was alive')
  }
  return New-Verdict 'PASS' 'pid + startUtc + owner captured while alive' @{ owner = (Get-Dv $ident 'owner') }
}

# ---------------------------------------------------------------- A0-CLEANUP (R47-02 / R48-02)
function Judge-Cleanup {
  param($Detail)

  $acctState = Get-BoolState       $Detail 'accountDeleted'
  $leftState = Get-NumberState     $Detail 'profileDirsLeft'
  $remState  = Get-CollectionState $Detail 'removed'
  $failState = Get-CollectionState $Detail 'failedDirs'
  $defState  = Get-CollectionState $Detail 'deferred'
  $remnState = Get-CollectionState $Detail 'remainingDirs'

  $states = @{
    accountDeleted = $acctState; profileDirsLeft = $leftState; removed = $remState
    failedDirs = $failState; deferred = $defState; remainingDirs = $remnState
  }
  $bad = Get-EvidenceProblem $states
  if ($bad.Count -gt 0) {
    $notes = @()
    if ($failState -eq 'NONEMPTY') { $notes += 'failedDirs non-empty' }
    if ($remnState -eq 'NONEMPTY') { $notes += 'remainingDirs non-empty' }
    if ($defState  -eq 'NONEMPTY') { $notes += 'deferred non-empty' }
    if ($leftState -is [int] -and $leftState -ne 0) { $notes += ('profileDirsLeft=' + $leftState) }
    if ($acctState -eq 'FALSE') { $notes += 'accountDeleted=false' }
    $why = 'invalid evidence: ' + ($bad -join ', ')
    if ($notes.Count -gt 0) { $why += ' ; observable disqualifier: ' + ($notes -join ', ') }
    return New-Verdict 'INSUFFICIENT_EVIDENCE' $why @{ invalidFields = $bad; disqualifiers = $notes }
  }

  if ($acctState -ne 'TRUE') {
    return New-Verdict 'FAIL' ('accountDeleted=' + $acctState)
  }
  if ($failState -ne 'EMPTY') {
    return New-Verdict 'FAIL' ('failedDirs=' + $failState + ': some folders genuinely failed to delete')
  }
  if ($remnState -ne 'EMPTY') {
    return New-Verdict 'FAIL' ('remainingDirs=' + $remnState + ': folders remain')
  }
  if ($leftState -ne 0) {
    return New-Verdict 'FAIL' ('profileDirsLeft=' + $leftState + ': profile folder(s) still in the dsh-probe* namespace')
  }
  if ($defState -ne 'EMPTY') {
    return New-Verdict 'DEFERRED' ('cleanup postponed: deferred non-empty (profile released on reboot)')
  }
  # `removed` must be a recorded collection; any content is acceptable for PASS.
  return New-Verdict 'PASS' ('account deleted and no profile folder remains (removed=' + (@(Get-Dv $Detail 'removed').Count) + ')')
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

# ---------------------------------------------------------------- assertion summary (R48-03)
function Get-AssertionSummary {
  <#
    Summarises a named assertion set.

    R48-03: `-not @(...)` is a SINGLE-VALUE operation in PowerShell - a one-element
    array is treated as its element - so a set with one false entry could still be
    reported as passing. This summariser counts instead:

      - zero failed assertions AND a non-empty set  -> PASS
      - any failed assertion                        -> FAIL
      - empty assertion set                         -> FAIL (an empty check proves nothing)
  #>
  param([hashtable]$Assertions)

  $total = 0
  $failed = @()
  if ($null -ne $Assertions) {
    foreach ($k in $Assertions.Keys) {
      $total++
      $v = $Assertions[$k]
      # Only a real boolean true counts as a passing assertion.
      if (-not (($v -is [bool]) -and ($v -eq $true))) { $failed += $k }
    }
  }
  if ($total -eq 0) {
    return [pscustomobject]@{ verdict = 'FAIL'; total = 0; failed = @(); reason = 'empty assertion set proves nothing' }
  }
  if ($failed.Count -gt 0) {
    return [pscustomobject]@{
      verdict = 'FAIL'; total = $total; failed = $failed
      reason = ($failed.Count.ToString() + '/' + $total.ToString() + ' assertions failed: ' + ($failed -join ', '))
    }
  }
  return [pscustomobject]@{ verdict = 'PASS'; total = $total; failed = @(); reason = ('all ' + $total + ' assertions passed') }
}

function Get-AssertionExitCode {
  param($Summary)
  if ($Summary.verdict -eq 'PASS') { return 0 } else { return 1 }
}
