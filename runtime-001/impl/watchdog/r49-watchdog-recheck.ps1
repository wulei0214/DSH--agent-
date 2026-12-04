#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-49 SECOND, INDEPENDENT judge (recheck).

.DESCRIPTION
  Deliberately does NOT dot-source r49-watchdog-verify.ps1 nor r46-judge.ps1:
  an independent second implementation is the only honest substitute when no
  separate reviewer agent is available. It re-derives every verdict from the raw
  evidence files with its own logic, then compares its verdict against the first
  verifier's saved verdict.

  It refuses to accept the watchdog's or the first verifier's own words:
  every check below recomputes from field VALUES in the raw JSON.

  Verdicts: PASS / FAIL / NOT_VERIFIED / INSUFFICIENT_EVIDENCE / LOST
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$CaseDir
)

$ErrorActionPreference = 'Stop'
$case = Split-Path $CaseDir -Leaf
$checks = [ordered]@{}
function Set-Check { param([string]$N, [string]$V, [string]$R) $checks[$N] = [ordered]@{ verdict = $V; reason = $R } }

function Read-JsonFile {
  param([string]$Pattern)
  $f = Get-ChildItem -LiteralPath $CaseDir -Filter $Pattern -File -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $f) { return $null }
  try { return (Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json) } catch { return $null }
}

# Own helpers (not borrowed): read a property, preserving arrays.
function Val { param($O, [string]$N) if ($null -eq $O) { return $null }; $p = $O.PSObject.Properties[$N]; if ($null -eq $p) { return $null }; return , $p.Value }
function IsBool { param($V) return ($V -is [bool]) }
function ArrCount { param($V) if ($null -eq $V) { return -1 }; if ($V -is [string]) { return -1 }; return @($V).Count }

$wd = Read-JsonFile '*.watchdog-verdict.json'
$main = Read-JsonFile '*.main-verdict.json'
$state = Read-JsonFile '*.state.json'
$firstVerify = Read-JsonFile 'verify-*.json'

# ---------------------------------------------------------------- C1 presence
if ($null -eq $wd) {
  Set-Check 'A_raw_watchdog_verdict' 'LOST' 'no watchdog verdict file exists'
} else {
  Set-Check 'A_raw_watchdog_verdict' 'PASS' 'watchdog verdict file present'
}

$overall = 'PASS'

if ($wd) {
  # ------------------------------------------------------------- C2 identity of watchdog
  $wp = Val $wd 'watchdogPid'
  $triple = Val $wd 'watchdogTriple'
  $alive = Val $triple 'capturedWhileAlive'
  $owner = Val $triple 'owner'
  if (($wp -is [int]) -and (IsBool $alive) -and ($alive -eq $true) -and ($owner -is [string]) -and $owner.Contains('\')) {
    Set-Check 'B_watchdog_identity' 'PASS' ('pid=' + $wp + ' owner=' + $owner + ' capturedWhileAlive=True')
  } else {
    Set-Check 'B_watchdog_identity' 'INSUFFICIENT_EVIDENCE' ('pid=' + $wp + ' alive=' + $alive + ' (' + $(if ($null -eq $alive) { 'null' } else { $alive.GetType().Name }) + ') owner=' + $owner)
  }

  # ------------------------------------------------------------- C3 self not in job
  $self = Val $wd 'selfInJob'
  if (IsBool $self) {
    Set-Check 'C_watchdog_not_in_watched_job' $(if ($self) { 'FAIL' } else { 'PASS' }) ('selfInJob=' + $self + ' basis=' + (Val $wd 'selfInJobBasis'))
  } else {
    Set-Check 'C_watchdog_not_in_watched_job' 'INSUFFICIENT_EVIDENCE' ('selfInJob=' + $self)
  }

  # ------------------------------------------------------------- C4 job object identity
  # Independent rule: proven must be boolean true AND the fingerprint values must
  # be integers that are EQUAL and non-zero. A name match earns nothing here.
  $ident = Val $wd 'jobIdentity'
  $inj = Val $wd 'injections'
  $injNoJob = Val $inj 'noJobControl'
  $injUnread = Val $inj 'unreadableList'
  $hasInj = ($injNoJob -eq $true) -or ($injUnread -eq $true)
  if ($null -eq $ident) {
    Set-Check 'D_job_object_identity' $(if ($hasInj) { 'INJECTED' } else { 'INSUFFICIENT_EVIDENCE' }) 'no jobIdentity block'
  } else {
    $proven = Val $ident 'proven'
    $exp = Val $ident 'fingerprintExpected'
    $obs = Val $ident 'fingerprintObserved'
    $opened = Val $ident 'opened'
    $ok = (IsBool $proven) -and ($proven -eq $true) -and
          ($exp -is [int]) -and ($obs -is [int]) -and ($exp -ne 0) -and ($exp -eq $obs) -and
          (IsBool $opened) -and ($opened -eq $true)
    Set-Check 'D_job_object_identity' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
      ('opened=' + $opened + ' proven=' + $proven + ' expected=' + $exp + ' observed=' + $obs + ' (must be equal non-zero ints)')
  }

  # ------------------------------------------------------------- C5 normal close path
  $normalClose = Val $wd 'normalClose'
  $rec = Val $wd 'reclaim'
  if ($normalClose -eq $true) {
    if ($null -eq $rec) {
      Set-Check 'E_normal_close_no_kill' 'INSUFFICIENT_EVIDENCE' 'normalClose true but no reclaim block'
    } else {
      $term = Val $rec 'terminateJobOk'
      $afterCount = ArrCount (Val $rec 'jobPidsAfter')
      $emptyObs = Val $rec 'jobEmptyObserved'
      $listOk = Val $rec 'jobPidListOk'
      $ok = (IsBool $term) -and ($term -eq $false) -and ($afterCount -eq 0) -and ($emptyObs -eq $true) -and ($listOk -eq $true)
      Set-Check 'E_normal_close_no_kill' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
        ('terminateJobOk=' + $term + ' jobPidsAfterCount=' + $afterCount + ' jobEmptyObserved=' + $emptyObs + ' jobPidListOk=' + $listOk)
    }
  } else {
    Set-Check 'E_normal_close_no_kill' 'N/A' 'not a normal-close case'
  }

  # ------------------------------------------------------------- C6 reclaim (kill path)
  $mainLost = Val $wd 'mainLost'
  if ($mainLost -eq $true -and $normalClose -ne $true) {
    if ($null -eq $rec) {
      Set-Check 'F_reclaim_conditions' 'INSUFFICIENT_EVIDENCE' 'mainLost but no reclaim block'
      Set-Check 'G_per_pid_gone' 'INSUFFICIENT_EVIDENCE' 'no reclaim block'
    } else {
      $listOk = Val $rec 'jobPidListOk'
      $identOk = Val $rec 'identityProven'
      $term = Val $rec 'terminateJobOk'
      $before = Val $rec 'jobPidsBefore'
      $beforeCount = ArrCount $before
      $afterCount = ArrCount (Val $rec 'jobPidsAfter')
      $emptyObs = Val $rec 'jobEmptyObserved'
      $aliveCount = ArrCount (Val $rec 'pidsStillAlive')

      if ($injUnread -eq $true -and $listOk -ne $true) {
        # Reclamation is not provable: the decisive observation (job membership)
        # was never readable. An injection explains WHY, it does not supply proof.
        Set-Check 'F_reclaim_conditions' 'NOT_VERIFIED' 'injected unreadable list: reclamation not provable'
      } elseif ($injNoJob -eq $true -and $term -ne $true) {
        # Control was simulated lost: nothing was reclaimed, so reclamation is not
        # proven. The correct verdict is NOT_VERIFIED, not PASS.
        Set-Check 'F_reclaim_conditions' 'NOT_VERIFIED' 'injected loss of control: no reclaim performed, none proven'
      } else {
        $ok = ($listOk -eq $true) -and ($identOk -eq $true) -and ($term -eq $true) -and
              ($beforeCount -ge 1) -and ($afterCount -eq 0) -and ($emptyObs -eq $true) -and ($aliveCount -eq 0)
        Set-Check 'F_reclaim_conditions' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
          ('listOk=' + $listOk + ' identityProven=' + $identOk + ' terminate=' + $term + ' beforeCount=' + $beforeCount +
           ' afterCount=' + $afterCount + ' emptyObserved=' + $emptyObs + ' stillAlive=' + $aliveCount)
      }

      # Per-pid: every pid in jobPidsBefore must appear exactly once with gone=true,
      # and its recorded startUtc must be non-empty (pid-reuse guard material).
      # SKIP when the case is an injection where NO reclaim was performed or where
      # the member list was never readable: requiring per-pid proof there would
      # demand evidence the scenario makes impossible by design.
      $reclaimNotAttempted = (($injNoJob -eq $true) -and ($term -ne $true)) -or
                             (($injUnread -eq $true) -and ($listOk -ne $true))
      $perPid = Val $rec 'perPidGone'
      $entries = if ($null -eq $perPid) { @() } else { @($perPid) }
      if ($reclaimNotAttempted) {
        Set-Check 'G_per_pid_gone' 'N/A' ('no reclaim attempted by design (injNoJob=' + $injNoJob + ' injUnread=' + $injUnread + ')')
      } elseif ($entries.Count -eq 0) {
        Set-Check 'G_per_pid_gone' 'INSUFFICIENT_EVIDENCE' 'no per-pid entries'      } else {
        $bad = @()
        foreach ($e in $entries) {
          $g = Val $e 'gone'
          if (-not ((IsBool $g) -and ($g -eq $true))) { $bad += ('pid=' + (Val $e 'pid') + ' gone=' + $g) }
        }
        $covered = @($entries | ForEach-Object { [int](Val $_ 'pid') })
        $missing = @()
        if ($beforeCount -ge 1) {
          foreach ($p in @($before)) { if ($covered -notcontains [int]$p) { $missing += [int]$p } }
        }
        $ok = ($bad.Count -eq 0) -and ($missing.Count -eq 0) -and ($entries.Count -eq $beforeCount)
        Set-Check 'G_per_pid_gone' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
          ('entries=' + $entries.Count + ' beforeCount=' + $beforeCount + ' bad=' + $bad.Count + ' missing=' + ($missing -join ','))
      }
    }
  } else {
    Set-Check 'F_reclaim_conditions' 'N/A' 'not a main-lost case'
    Set-Check 'G_per_pid_gone' 'N/A' 'not a main-lost case'
  }

  # ------------------------------------------------------------- C8 no false success
  $selfResult = Val $wd 'result'
  if ($hasInj) {
    $term = if ($rec) { Val $rec 'terminateJobOk' } else { $null }
    $ok = ($selfResult -ne 'PASS') -and ($term -ne $true)
    Set-Check 'H_no_false_success' $(if ($ok) { 'PASS' } else { 'FAIL' }) ('selfResult=' + $selfResult + ' terminateJobOk=' + $term)
  } else {
    Set-Check 'H_no_false_success' 'N/A' 'not an injection case'
  }
}

# ---------------------------------------------------------------- C9 main side
if ($main) {
  $mp = Val $main 'mainPid'
  $hb = Val $main 'heartbeatCount'
  $ok = ($mp -is [int]) -and (($hb -is [int]) -or ($hb -is [long]))
  Set-Check 'I_main_evidence' $(if ($ok) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }) ('mainPid=' + $mp + ' heartbeats=' + $hb)
  $membership = Val $main 'mainJobMembership'
  if ($null -ne $membership) {
    $ms = @($membership)
    $inJob = @($ms | Where-Object { (Val $_ 'workerInJob') -eq $true })
    Set-Check 'J_main_saw_worker_in_job' $(if ($inJob.Count -gt 0) { 'PASS' } else { 'FAIL' }) `
      ('membershipEntries=' + $ms.Count + ' entriesWithWorkerInJob=' + $inJob.Count)
  } else {
    Set-Check 'J_main_saw_worker_in_job' 'N/A' 'no mainJobMembership block (normal-close or killed-before-write)'
  }
} else {
  Set-Check 'I_main_evidence' 'INSUFFICIENT_EVIDENCE' 'main verdict file absent (expected in force-kill cases)'
  Set-Check 'J_main_saw_worker_in_job' 'N/A' 'main verdict file absent'
}

# ---------------------------------------------------------------- overall
$vals = @($checks.Keys | ForEach-Object { $checks[$_].verdict })
if ($vals -contains 'LOST') { $overall = 'LOST' }
elseif ($vals -contains 'FAIL') { $overall = 'FAIL' }
elseif ($vals -contains 'NOT_VERIFIED') { $overall = 'NOT_VERIFIED' }
elseif ($vals -contains 'INSUFFICIENT_EVIDENCE') { $overall = 'INSUFFICIENT_EVIDENCE' }
else { $overall = 'PASS' }

$firstVerdict = if ($firstVerify) { Val $firstVerify 'verdict' } else { $null }

Write-Output ('RECHECK_CASE=' + $case)
foreach ($k in $checks.Keys) { Write-Output ('  [' + $checks[$k].verdict + '] ' + $k + ' :: ' + $checks[$k].reason) }
Write-Output ('RECHECK_VERDICT=' + $overall)
Write-Output ('FIRST_VERIFIER_VERDICT=' + $firstVerdict)
Write-Output ('RECHECK_AGREES=' + ($overall -eq $firstVerdict))

switch ($overall) {
  'PASS' { exit 0 }
  'NOT_VERIFIED' { exit 5 }
  'INSUFFICIENT_EVIDENCE' { exit 6 }
  'LOST' { exit 7 }
  default { exit 4 }
}
