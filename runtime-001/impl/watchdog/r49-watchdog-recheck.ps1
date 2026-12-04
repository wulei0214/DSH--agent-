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
function ConvertTo-UtcString {
  param($V)
  if ($V -isnot [string]) { return $null }
  if ([string]::IsNullOrWhiteSpace($V)) { return $null }
  $d = [datetime]::MinValue
  $ok = [datetime]::TryParse($V, [System.Globalization.CultureInfo]::InvariantCulture,
          [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$d)
  if (-not $ok) { return $null }
  return $d.ToUniversalTime().ToString('o')
}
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

      # R50 harden (independent): the normal-close claim must not contradict the
      # rest of the evidence, or flipping normalClose would skip per-pid checks.
      $ncBad2 = @()
      if ((Val $wd 'mainLost') -eq $true) { $ncBad2 += 'mainLost=true' }
      $stg = if ($state) { Val $state 'stage' } else { $null }
      if ($stg -eq 'RUNNING') { $ncBad2 += ('stage=' + $stg) }
      $ncPP = Val $rec 'perPidGone'
      if ($null -ne $ncPP) {
        $sv = @(@($ncPP) | Where-Object { (Val $_ 'gone') -eq $false })
        if ($sv.Count -gt 0) { $ncBad2 += ('perPidSurvivors=' + $sv.Count) }
      }
      Set-Check 'E2_normal_close_consistency' $(if ($ncBad2.Count -eq 0) { 'PASS' } else { 'FAIL' }) `
        $(if ($ncBad2.Count -eq 0) { 'normalClose agrees with mainLost/stage/per-pid' } else { ($ncBad2 -join ' | ') })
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

        # R50-02 (independent implementation): every member needs a parseable
        # creation time BOTH in the pre-kill triple and in the per-pid result, and
        # the two must agree. A pid alone cannot distinguish a reused number.
        $idBad = @()
        $tripRaw = Val $rec 'pidsBeforeTriples'; $trip = if ($null -eq $tripRaw) { @() } else { @($tripRaw) }
        $tripMap = @{}
        foreach ($t in $trip) {
          $tp = Val $t 'pid'
          if ($null -ne $tp) { $tripMap[[int]$tp] = $t }
        }
        foreach ($p in @($before)) {
          $ip = [int]$p
          if (-not $tripMap.ContainsKey($ip)) { $idBad += ('pid=' + $ip + ':no-triple'); continue }
          $bt = ConvertTo-UtcString (Val $tripMap[$ip] 'startUtc')
          if ($null -eq $bt) { $idBad += ('pid=' + $ip + ':before-startUtc-bad'); continue }
          $one = @($entries | Where-Object { [int](Val $_ 'pid') -eq $ip })
          if ($one.Count -ne 1) { $idBad += ('pid=' + $ip + ':entries=' + $one.Count); continue }
          $at = ConvertTo-UtcString (Val $one[0] 'startUtc')
          if ($null -eq $at) { $idBad += ('pid=' + $ip + ':perPid-startUtc-bad'); continue }
          if ($at -ne $bt) { $idBad += ('pid=' + $ip + ':startUtc-mismatch') }
        }

        $ok = ($bad.Count -eq 0) -and ($missing.Count -eq 0) -and ($entries.Count -eq $beforeCount) -and ($idBad.Count -eq 0)
        Set-Check 'G_per_pid_gone' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
          ('entries=' + $entries.Count + ' beforeCount=' + $beforeCount + ' bad=' + $bad.Count +
           ' missing=' + ($missing -join ',') + ' identityBad=' + $idBad.Count +
           $(if ($idBad.Count) { ' [' + ($idBad -join '; ') + ']' } else { '' }))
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
# R50-01 (independent implementation): liveness before the kill must be PROVEN.

$killProof = $null
$kp = Get-ChildItem -LiteralPath $CaseDir -Filter 'kill-proof.json' -File -ErrorAction SilentlyContinue | Select-Object -First 1
if ($kp) { try { $killProof = Get-Content -LiteralPath $kp.FullName -Raw | ConvertFrom-Json } catch { $killProof = $null } }

if ($main) {
  $mp = Val $main 'mainPid'
  $hb = Val $main 'heartbeatCount'
  $tl = Val $main 'heartbeatTimeline'
  $lastHb = ConvertTo-UtcString (Val $main 'lastHeartbeatUtc')
  $killed = if ($killProof) { ConvertTo-UtcString (Val $killProof 'killedUtc') } else { $null }

  # Same scope rule as the first judge: the kill chain only applies to the kill path.
  $wdNormal = if ($wd) { Val $wd 'normalClose' } else { $null }
  $wdLost = if ($wd) { Val $wd 'mainLost' } else { $null }
  $killPath = ($wdNormal -ne $true) -or ($wdLost -eq $true)

  $hbOk = (($hb -is [int]) -or ($hb -is [long])) -and ([int64]$hb -ge 1)
  $tlCount = if ($null -eq $tl -or $tl -is [string]) { -1 } else { @($tl).Count }
  $tlOk = $tlCount -ge 1

  if (-not $killPath) {
    $resK = Val $main 'result'
    $okK = $hbOk -and $tlOk -and ($resK -eq 'COMPLETE')
    Set-Check 'I_main_evidence' $(if ($okK) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }) `
      ('normal-close path: mainPid=' + $mp + ' heartbeats=' + $hb + ' timelineCount=' + $tlCount +
       ' mainResult=' + $resK + ' (kill-proof not required)')
  } else {
    $orderOk = ($null -ne $lastHb) -and ($null -ne $killed) -and ([datetime]$killed -gt [datetime]$lastHb)
    $st = if (-not $hbOk) { 'INSUFFICIENT_EVIDENCE' }
          elseif (-not $tlOk) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($null -eq $lastHb) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($null -eq $killProof) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($null -eq $killed) { 'INSUFFICIENT_EVIDENCE' }
          elseif (-not $orderOk) { 'FAIL' }
          else { 'PASS' }

    Set-Check 'I_main_evidence' $st ('mainPid=' + $mp + ' heartbeats=' + $hb + ' timelineCount=' + $tlCount +
      ' lastHeartbeatUtc=' + $(if ($lastHb) { $lastHb } else { 'MISSING' }) +
      ' killedUtc=' + $(if ($killed) { $killed } else { 'MISSING' }) +
      ' killAfterHeartbeat=' + $orderOk + ' killProofPresent=' + [bool]$killProof)
  }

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

# ---------------------------------------------------------------- C10 external lineage
# R50-03 (independent implementation): the job member list answers "who is in the
# job", never "who escaped it". Without an observation taken from OUTSIDE the job,
# the worker TREE is not proven gone - only the job's members are.
$extB = Read-JsonFile 'external-lineage-before-kill.json'
$extA = Read-JsonFile 'external-lineage-after-reclaim.json'
if ($wd) {
  $selfInj = Val $wd 'injections'
  $isInjK = ((Val $selfInj 'noJobControl') -eq $true) -or ((Val $selfInj 'unreadableList') -eq $true)
  if ($isInjK) {
    Set-Check 'K_external_lineage' 'N/A' 'injection case: no reclaim performed'
  } elseif (($wdNormal -eq $true) -and ($wdLost -ne $true)) {
    Set-Check 'K_external_lineage' 'N/A' 'normal-close path: no kill, no escape window'
  } elseif ($null -eq $extB -or $null -eq $extA) {
    Set-Check 'K_external_lineage' 'INSUFFICIENT_EVIDENCE' `
      ('before=' + [bool]$extB + ' after=' + [bool]$extA + ' :: job members only, tree escape not excluded')
  } else {
    $bOk = (Val $extB 'scanComplete') -eq $true
    $bAuth = (Val $extB 'scanAuthoritative') -eq $true
    $aOk = (Val $extA 'scanComplete') -eq $true
    $bMem = @($extB.members | Where-Object { $null -ne $_ })
    $aChk = @($extA.checks | Where-Object { $null -ne $_ })
    $races = @($extB.raceWarnings | Where-Object { $null -ne $_ })

    $bad = @()
    if (-not $bOk) { $bad += 'before-incomplete' }
    if (-not $aOk) { $bad += 'after-incomplete' }
    if (-not $bAuth) { $bad += 'before-not-authoritative' }
    if ($bMem.Count -eq 0) { $bad += 'before-empty' }
    if ($races.Count -gt 0) { $bad += ('races=' + $races.Count) }

    $extPids = @($bMem | ForEach-Object { [int](Val $_ 'pid') })
    $jobPids2 = @()
    if ($rec) { $jp2Raw = $rec.jobPidsBefore; if ($null -ne $jp2Raw) { $jobPids2 = @($jp2Raw | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) } }
    $uncov = @($jobPids2 | Where-Object { $extPids -notcontains [int]$_ })
    if ($jobPids2.Count -gt 0 -and $uncov.Count -gt 0) { $bad += ('uncovered=' + ($uncov -join ',')) }

    $aliveExt = @($aChk | Where-Object { (Val $_ 'alive') -eq $true } | ForEach-Object { [int](Val $_ 'pid') })
    $rechkPids = @($aChk | ForEach-Object { [int](Val $_ 'pid') })
    $notRe = @($extPids | Where-Object { $rechkPids -notcontains [int]$_ })
    if ($notRe.Count -gt 0) { $bad += ('notRechecked=' + ($notRe -join ',')) }

    # R50-03 (independent): a silently shortened member set must be caught by
    # internal consistency, not by trusting the "complete" flag.
    if ($bMem.Count -ne $aChk.Count) { $bad += ('setChanged=' + $bMem.Count + '/' + $aChk.Count) }
    $bnd = @()
    if ($null -ne (Val $extB 'externalParentPids')) {
      $bnd = @((Val $extB 'externalParentPids') | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
    }
    # A parent that had already exited at scan time is a legitimate re-parenting,
    # not a hole; the capture declares those pids explicitly.
    $exP = @()
    if ($null -ne (Val $extB 'exitedParentPids')) {
      $exP = @((Val $extB 'exitedParentPids') | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
    }
    $orph = @()
    $parOf = @{}
    $selfP = @()
    foreach ($m in $bMem) {
      $mp2 = Val $m 'pid'
      $pp2 = Val $m 'ppid'
      if ($null -eq $mp2) { continue }
      if ($null -ne $pp2) { $parOf[[int]$mp2] = [int]$pp2 }
      if ($null -eq $pp2) {
        if ($bnd -notcontains [int]$mp2) { $orph += ('pid=' + $mp2 + ':no-parent') }
        continue
      }
      # A process cannot be its own parent; such a record is fabricated or corrupt.
      if ([int]$pp2 -eq [int]$mp2) { $selfP += ('pid=' + $mp2); continue }
      if (($extPids -notcontains [int]$pp2) -and ($bnd -notcontains [int]$pp2) -and ($exP -notcontains [int]$pp2)) {
        $orph += ('pid=' + $mp2 + ':parent=' + $pp2 + ':absent-undeclared')
      }
    }
    if ($selfP.Count -gt 0) { $bad += ('selfParent=' + ($selfP -join ',')) }
    # Cycle detection: a real process tree is acyclic; a walk that revisits a node
    # means the lineage was fabricated.
    $cyc = @()
    foreach ($s2 in @($parOf.Keys)) {
      $seen2 = New-Object 'System.Collections.Generic.HashSet[int]'
      $cur2 = [int]$s2; $n2 = 0
      while ($parOf.ContainsKey($cur2) -and $n2 -le ($parOf.Count + 1)) {
        if (-not $seen2.Add($cur2)) { $cyc += ('from=' + $s2 + ':at=' + $cur2); break }
        $cur2 = [int]$parOf[$cur2]; $n2++
      }
    }
    if ($cyc.Count -gt 0) { $bad += ('lineageCycle=' + ($cyc -join ';')) }
    if ($orph.Count -gt 0) { $bad += ('lineageOpen=' + ($orph -join ';')) }

    if ($aliveExt.Count -gt 0) {
      Set-Check 'K_external_lineage' 'FAIL' ('external members still alive: ' + ($aliveExt -join ','))
    } elseif ($bad.Count -gt 0) {
      Set-Check 'K_external_lineage' 'INSUFFICIENT_EVIDENCE' ('external lineage gap: ' + ($bad -join ' | '))
    } else {
      Set-Check 'K_external_lineage' 'PASS' ('extMembers=' + $bMem.Count + ' jobPidsCovered=' +
        ($jobPids2.Count - $uncov.Count) + '/' + $jobPids2.Count + ' stillAlive=0')
    }
  }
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
