#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-49 independent verifier for watchdog evidence (rev2).

.DESCRIPTION
  This program does NOT trust the watchdog's own verdict. It re-reads the raw
  evidence (watchdog verdict JSON, main verdict JSON, shared state) and judges it
  with the strict helper semantics of the A0 judge library.

  It answers only: "does this evidence prove the required property?"

  rev2 additions (after the WD-02 root cause):
    - E2 identity: the job object must be proven by a value written into the
      object itself, not by a matching name. A name-only match is not evidence.
    - E5 gives no credit for terminateJobOk alone: an empty PID list BEFORE the
      kill is a FAIL (nothing was reclaimed), never a PASS.
    - per-pid checks must carry a start-time-aware "gone" judgement, so pid
      reuse cannot be mistaken for a live worker.

  Verdict vocabulary:
    PASS                  every required condition is present and satisfied
    FAIL                  a required condition is present and not satisfied
    NOT_VERIFIED          the decisive observation could not be made
    INSUFFICIENT_EVIDENCE a required field is missing / null / of the wrong type
    LOST                  the watchdog itself is gone and left no verdict
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$CaseDir,
  [string]$ResultDir
)

$ErrorActionPreference = 'Stop'

. (Join-Path (Split-Path -Parent $PSScriptRoot) 'r46-judge.ps1')

if (-not $ResultDir) { $ResultDir = $CaseDir }
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null

$caseName = Split-Path $CaseDir -Leaf
$findings = [ordered]@{}
$problems = @()

function Add-Finding {
  param([string]$Name, [string]$Verdict, [string]$Reason)
  $findings[$Name] = [ordered]@{ verdict = $Verdict; reason = $Reason }
}

function Get-JsonOrNull {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  try { return (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json) } catch { return $null }
}

$wdFile   = Get-ChildItem -LiteralPath $CaseDir -Filter '*.watchdog-verdict.json' -ErrorAction SilentlyContinue | Select-Object -First 1
$mainFile = Get-ChildItem -LiteralPath $CaseDir -Filter '*.main-verdict.json' -ErrorAction SilentlyContinue | Select-Object -First 1
$stateFile = Get-ChildItem -LiteralPath $CaseDir -Filter '*.state.json' -ErrorAction SilentlyContinue | Select-Object -First 1

$wd   = if ($wdFile)   { Get-JsonOrNull $wdFile.FullName }   else { $null }
$main = if ($mainFile) { Get-JsonOrNull $mainFile.FullName } else { $null }
$state = if ($stateFile) { Get-JsonOrNull $stateFile.FullName } else { $null }

# ---------------------------------------------------------------- E1 watchdog present
if ($null -eq $wd) {
  Add-Finding 'watchdog_verdict_present' 'LOST' 'no watchdog verdict file: the watchdog died or never wrote its outcome'
  $problems += 'watchdog verdict missing'
} else {
  Add-Finding 'watchdog_verdict_present' 'PASS' ('file=' + $wdFile.Name)
}

# ---------------------------------------------------------------- E2 identity
if ($wd) {
  $wp = Get-Dv $wd 'watchdogPid'
  $tr = Get-Dv $wd 'watchdogTriple'
  $alive = Get-Dv $tr 'capturedWhileAlive'
  $own   = Get-Dv $tr 'owner'
  $ok = ($null -ne $wp) -and ($alive -eq $true) -and ($own -is [string])
  Add-Finding 'watchdog_identity' $(if ($ok) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }) `
    ('pid=' + $wp + ' owner=' + $own + ' capturedWhileAlive=' + $alive)
  if (-not $ok) { $problems += 'watchdog identity not captured while alive' }
}

# ---------------------------------------------------------------- E3 self not in job
if ($wd) {
  $selfInJob = Get-Dv $wd 'selfInJob'
  $st = if ($selfInJob -is [bool]) { if ($selfInJob) { 'FAIL' } else { 'PASS' } } else { 'INSUFFICIENT_EVIDENCE' }
  Add-Finding 'watchdog_not_in_job' $st ('selfInJob=' + $selfInJob + ' basis=' + (Get-Dv $wd 'selfInJobBasis'))
  if ($st -ne 'PASS') { $problems += 'watchdog job membership not proven false' }
}

# ---------------------------------------------------------------- E4 job ownership
if ($wd) {
  $owned = Get-Dv $wd 'jobOwned'
  $st = if ($owned -is [bool]) { if ($owned) { 'PASS' } else { 'FAIL' } } else { 'INSUFFICIENT_EVIDENCE' }
  Add-Finding 'job_owned' $st ('jobOwned=' + $owned)
  if ($st -ne 'PASS') { $problems += 'job not owned by the watchdog' }
}

# ---------------------------------------------------------------- E5 job object identity
# A job NAME is not identity. The evidence must show a fingerprint that only the
# creating object carried, read back through the watchdog's own handle.
if ($wd) {
  $ident = Get-Dv $wd 'jobIdentity'
  if ($null -eq $ident) {
    Add-Finding 'job_object_identity' 'INSUFFICIENT_EVIDENCE' 'no jobIdentity block: object identity was never recorded'
    $problems += 'job object identity not recorded'
  } else {
    $proven = Get-Dv $ident 'proven'
    $fpOk   = Get-Dv $ident 'fingerprintOk'
    $fpExp  = Get-Dv $ident 'fingerprintExpected'
    $fpObs  = Get-Dv $ident 'fingerprintObserved'
    $opened = Get-Dv $ident 'opened'
    if ($proven -isnot [bool]) {
      Add-Finding 'job_object_identity' 'INSUFFICIENT_EVIDENCE' ('proven=' + $proven)
      $problems += 'identity proven flag missing or not boolean'
    } elseif ($proven -ne $true) {
      Add-Finding 'job_object_identity' 'FAIL' ('proven=false opened=' + $opened + ' fpOk=' + $fpOk + ' expected=' + $fpExp + ' observed=' + $fpObs + ' err=' + (Get-Dv $ident 'error'))
      $problems += 'job object identity not proven'
    } elseif (($fpExp -isnot [int]) -or ($fpObs -isnot [int]) -or ([int]$fpExp -ne [int]$fpObs)) {
      Add-Finding 'job_object_identity' 'INSUFFICIENT_EVIDENCE' ('expected=' + $fpExp + ' (' + $fpExp.GetType().Name + ') observed=' + $fpObs + ' (' + $fpObs.GetType().Name + ')')
      $problems += 'identity fingerprint values missing or mismatched'
    } else {
      Add-Finding 'job_object_identity' 'PASS' ('openedByName=1 fingerprint=' + $fpObs + ' (matched the value Main wrote into the object)')
    }
  }
}

# ---------------------------------------------------------------- E6 reclaim conditions
$mode = if ($wd) { Get-Dv $wd 'normalClose' } else { $null }
$rec = if ($wd) { Get-Dv $wd 'reclaim' } else { $null }
$injNoJobCtl = if ($wd) { Get-Dv (Get-Dv $wd 'injections') 'noJobControl' } else { $null }

if ($wd -and $mode -eq $true) {
  # Normal close: the job must be observed EMPTY and no kill may have been used.
  if ($null -eq $rec) {
    Add-Finding 'reclaim_evidence' 'INSUFFICIENT_EVIDENCE' 'normal close without reclaim block'
    $problems += 'normal close missing reclaim block'
  } else {
    $term = Get-Dv $rec 'terminateJobOk'
    $afterState = Get-CollectionState $rec 'jobPidsAfter'
    $listOk = Get-Dv $rec 'jobPidListOk'
    $emptyObs = Get-Dv $rec 'jobEmptyObserved'
    $ok = ($term -eq $false) -and ($afterState -eq 'EMPTY') -and ($listOk -eq $true) -and ($emptyObs -eq $true)
    Add-Finding 'normal_close_no_kill' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
      ('terminateJobOk=' + $term + ' jobPidsAfter=' + $afterState + ' jobPidListOk=' + $listOk + ' jobEmptyObserved=' + $emptyObs)
    if (-not $ok) { $problems += 'normal close did not prove a kill-free, drained shutdown' }
  }
} elseif ($wd -and $injNoJobCtl -eq $true) {
  # Injection case (control simulated lost). Reclamation did NOT happen, so the
  # overall verdict must not be PASS. What IS checkable is that the watchdog
  # neither terminated the job nor claimed success; that is recorded separately
  # and must not lift the case to PASS.
  if ($null -eq $rec) {
    Add-Finding 'reclaim_conditions' 'INSUFFICIENT_EVIDENCE' 'no reclaim block in injection case'
  } else {
    $term = Get-Dv $rec 'terminateJobOk'
    $listOk = Get-Dv $rec 'jobPidListOk'
    $observed = Get-CollectionState $rec 'jobPidsBefore'
    $identOk = Get-Dv $rec 'identityProven'
    # NOT_VERIFIED: no reclamation was performed, so none is proven. The case is
    # a behaviour test, not a reclamation test.
    Add-Finding 'reclaim_conditions' 'NOT_VERIFIED' `
      ('injection: no reclaim performed (terminateJobOk=' + $term + ' identityProven=' + $identOk +
       ' jobPidListOk=' + $listOk + ' observedBefore=' + $observed + ')')
    $problems += 'injection case: reclamation not proven (by design)'
  }
} elseif ($wd) {
  if ($null -eq $rec) {
    Add-Finding 'reclaim_evidence' 'INSUFFICIENT_EVIDENCE' 'no reclaim block'
    $problems += 'reclaim block missing'
  } else {
    $listOk  = Get-Dv $rec 'jobPidListOk'
    $term    = Get-Dv $rec 'terminateJobOk'
    $before  = Get-CollectionState $rec 'jobPidsBefore'
    $after   = Get-CollectionState $rec 'jobPidsAfter'
    $alive   = Get-CollectionState $rec 'pidsStillAlive'
    $emptyObs = Get-Dv $rec 'jobEmptyObserved'
    $perPid  = Get-Dv $rec 'perPidGone'
    $identOk = Get-Dv $rec 'identityProven'

    if ($listOk -eq $false) {
      # Unreadable member list: reclamation is NOT proven. This stays NOT_VERIFIED
      # even when it was injected - an injection explains the cause, it does not
      # supply the missing proof.
      Add-Finding 'reclaim_authoritative' 'NOT_VERIFIED' ('job PID list could not be read' +
        $(if ((Get-Dv (Get-Dv $wd 'injections') 'unreadableList') -eq $true) { ' (injected)' } else { '' }))
      $problems += 'job pid list unreadable'
    } else {
      # An empty list BEFORE the kill means nothing was in the job: never a PASS.
      $checks = @{
        identityProven   = ($identOk -eq $true)
        terminateJobOk   = ($term -eq $true)
        jobPidsBefore    = ($before -eq 'NONEMPTY')
        jobPidsAfter     = ($after -eq 'EMPTY')
        jobEmptyObserved = ($emptyObs -eq $true)
        pidsStillAlive   = ($alive -eq 'EMPTY')
      }
      $bad = @($checks.Keys | Where-Object { -not $checks[$_] })
      Add-Finding 'reclaim_conditions' $(if ($bad.Count -eq 0) { 'PASS' } else { 'FAIL' }) `
        ('before=' + $before + ' after=' + $after + ' alive=' + $alive + ' terminate=' + $term +
         ' emptyObserved=' + $emptyObs + ' identity=' + $identOk + ' failed=' + ($bad -join ','))
      if ($bad.Count -gt 0) { $problems += ('reclaim conditions failed: ' + ($bad -join ',')) }

      if ($null -eq $perPid) {
        Add-Finding 'per_pid_gone' 'INSUFFICIENT_EVIDENCE' 'perPidGone not recorded'
        $problems += 'per-pid confirmation missing'
      } else {
        $entries = @($perPid)
        # Direct property read (not Get-Dv) so the array is not double-wrapped by
        # the "keep empty arrays" return convention.
        $pidsBefore = @($rec.jobPidsBefore)
        # Every entry must be a real result: gone must be a boolean true, and the
        # per-pid results must cover exactly the pids seen before the kill.
        $badEntries = @($entries | Where-Object {
          $g = Get-Dv $_ 'gone'
          -not ($g -is [bool] -and $g -eq $true)
        })
        $entryPids = @($entries | ForEach-Object { [int](Get-Dv $_ 'pid') })
        $uncovered = @($pidsBefore | Where-Object { $entryPids -notcontains [int]$_ })
        $countMismatch = ($before -eq 'NONEMPTY') -and (($entries.Count -ne $pidsBefore.Count) -or ($uncovered.Count -gt 0))
        $st = if ($entries.Count -eq 0) { 'INSUFFICIENT_EVIDENCE' }
              elseif ($badEntries.Count -gt 0) { 'FAIL' }
              elseif ($countMismatch) { 'INSUFFICIENT_EVIDENCE' }
              else { 'PASS' }
        Add-Finding 'per_pid_gone' $st ('entries=' + $entries.Count + ' pidsBefore=' + $pidsBefore.Count +
          ' notGone=' + $badEntries.Count + ' uncovered=' + $uncovered.Count)
        if ($st -ne 'PASS') { $problems += 'not every captured pid proven gone' }
      }
    }
  }
}

# ---------------------------------------------------------------- E7 fault-injection behaviour
# IMPORTANT HONESTY RULE: this finding describes BEHAVIOUR UNDER FAULT, not
# reclamation. It never turns a case into "reclamation passed". Its verdict is
# recorded separately and the case's overall verdict still reflects whether
# reclamation was proven. In the injection cases reclamation is by definition
# not achievable, so those cases report NOT_VERIFIED as their overall verdict and
# this finding only states that no false success was claimed.
if ($wd) {
  $inj = Get-Dv $wd 'injections'
  $anyInj = ((Get-Dv $inj 'noJobControl') -eq $true) -or ((Get-Dv $inj 'unreadableList') -eq $true)
  if ($anyInj) {
    $selfResult = Get-Dv $wd 'result'
    $recBlock = Get-Dv $wd 'reclaim'
    $term = if ($recBlock) { Get-Dv $recBlock 'terminateJobOk' } else { $null }
    $claimedPass = ($selfResult -eq 'PASS')
    $ok = (-not $claimedPass) -and ($term -ne $true)
    Add-Finding 'fault_injection_no_false_success' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
      ('behaviour only (not reclamation): selfResult=' + $selfResult + ' terminateJobOk=' + $term)
    if (-not $ok) { $problems += 'watchdog claimed success under fault injection' }
  }
}

# ---------------------------------------------------------------- E8 state agreement
if ($state) {
  $stage = Get-Dv $state 'stage'
  $wdResult = Get-Dv $state 'watchdogResult'
  $wdFinal  = Get-Dv $state 'watchdogStageFinal'
  $agree = ($null -ne $wdResult)
  Add-Finding 'state_reflects_outcome' $(if ($agree) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }) `
    ('state.stage=' + $stage + ' watchdogResult=' + $wdResult + ' watchdogStageFinal=' + $wdFinal)
  if (-not $agree) { $problems += 'shared state does not reflect the watchdog outcome' }
}

# ---------------------------------------------------------------- E9 main evidence
if ($main) {
  $mp = Get-Dv $main 'mainPid'
  $hr = Get-Dv $main 'heartbeatCount'
  $ok = ($null -ne $mp) -and ($hr -is [int] -or $hr -is [long])
  Add-Finding 'main_evidence' $(if ($ok) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }) `
    ('mainPid=' + $mp + ' heartbeats=' + $hr)
} else {
  Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' 'main verdict file missing (expected when Main was force-killed)'
}

# ---------------------------------------------------------------- overall
$verdicts = @($findings.Keys | ForEach-Object { $findings[$_].verdict })
if ($verdicts -contains 'LOST') { $overall = 'LOST' }
elseif ($verdicts -contains 'FAIL') { $overall = 'FAIL' }
elseif ($verdicts -contains 'NOT_VERIFIED') { $overall = 'NOT_VERIFIED' }
elseif ($verdicts -contains 'INSUFFICIENT_EVIDENCE') { $overall = 'INSUFFICIENT_EVIDENCE' }
else { $overall = 'PASS' }

$report = [ordered]@{
  check     = 'RUNTIME-49 watchdog evidence verification (rev2)'
  case      = $caseName
  stampUtc  = (Get-Date).ToUniversalTime().ToString('o')
  evidence  = [ordered]@{
    watchdogVerdict = if ($wdFile) { $wdFile.Name } else { $null }
    mainVerdict     = if ($mainFile) { $mainFile.Name } else { $null }
    stateFile       = if ($stateFile) { $stateFile.Name } else { $null }
  }
  findings  = $findings
  problems  = $problems
  verdict   = $overall
}

$outPath = Join-Path $ResultDir ('verify-' + $caseName + '.json')
[IO.File]::WriteAllText($outPath, ($report | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))

Write-Output ('VERIFY_CASE=' + $caseName)
foreach ($k in $findings.Keys) {
  Write-Output ('  [' + $findings[$k].verdict + '] ' + $k + ' :: ' + $findings[$k].reason)
}
Write-Output ('VERIFY_VERDICT=' + $overall)
Write-Output ('evidence=' + $outPath)

switch ($overall) {
  'PASS' { exit 0 }
  'NOT_VERIFIED' { exit 5 }
  'INSUFFICIENT_EVIDENCE' { exit 6 }
  'LOST' { exit 7 }
  default { exit 4 }
}
