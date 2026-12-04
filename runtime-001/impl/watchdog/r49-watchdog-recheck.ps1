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
    # R51-02 (L-4): jobOwned and jobIdentity.proven must not contradict each other.
    # Only the first judge cross-checked these, so a hand-edited pair flipped the two
    # verdicts (A4: jobOwned=false with proven=true -> verify FAIL, recheck PASS).
    $ownedJ = Val $wd 'jobOwned'
    $ownedContra = (($ownedJ -is [bool]) -and ($proven -is [bool]) -and ($ownedJ -ne $proven))
    if ($ownedContra) { $ok = $false }
    Set-Check 'D_job_object_identity' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
      ('opened=' + $opened + ' proven=' + $proven + ' jobOwned=' + $ownedJ +
       $(if ($ownedContra) { ' <contradiction>' } else { '' }) +
       ' expected=' + $exp + ' observed=' + $obs + ' (must be equal non-zero ints)')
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

    # R51-02 (L-2) in this implementation too: count must match the beats recorded,
    # and lastHeartbeatUtc must BE the last beat (both used to be unchecked here).
    $countOk2 = $hbOk -and ($tlCount -ge 1) -and ([int64]$hb -eq [int64]$tlCount)
    $lastIsLast = $false
    if ($null -ne $lastHb) {
      $beats2 = @($tl | Where-Object { $null -ne $_ })
      $ts2 = @()
      foreach ($b in $beats2) { $v2 = ConvertTo-UtcString (Val $b 't'); if ($null -ne $v2) { $ts2 += $v2 } }
      if ($ts2.Count -gt 0) {
        $lastBeat = $ts2[$ts2.Count - 1]
        # Compare via the RoundtripKind parser: casting a UTC string with [datetime]
        # reinterprets it as LOCAL and shifts it by the machine offset.
        $lHbD = [datetime]::Parse([string]$lastHb, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        $lBtD = [datetime]::Parse([string]$lastBeat, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        $lastIsLast = ([Math]::Abs(($lHbD - $lBtD).TotalMilliseconds) -le 250)
      }
    }

    # R51-02 (L-4): the kill-path heartbeat sample used to be checked by the first
    # judge only, so an out-of-range value flipped the two judges' verdicts (A21).
    # Both judges now enforce 1 <= heartbeatCountAtKill <= heartbeatCount.
    $hbKill = if ($killProof) { Val $killProof 'heartbeatCountAtKill' } else { $null }
    $hbKillOk = $true
    if ($null -ne $hbKill -and $hbOk) {
      $hbKillOk = ((($hbKill -is [int]) -or ($hbKill -is [long])) -and
                   ([int64]$hbKill -ge 1) -and ([int64]$hbKill -le [int64]$hb))
    }

    $st = if (-not $hbOk) { 'INSUFFICIENT_EVIDENCE' }
          elseif (-not $tlOk) { 'INSUFFICIENT_EVIDENCE' }
          elseif (-not $countOk2) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($null -eq $lastHb) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($null -eq $killProof) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($null -eq $killed) { 'INSUFFICIENT_EVIDENCE' }
          elseif (-not $lastIsLast) { 'FAIL' }
          elseif (-not $orderOk) { 'FAIL' }
          elseif (-not $hbKillOk) { 'FAIL' }
          else { 'PASS' }

    # R51-02 (L-4) closure: the kill moment must also be PHYSICALLY plausible.
    # The first judge has done this since R50 (it rejects killedUtc=2030); this judge
    # did not, so the same evidence got FAIL from one and PASS from the other.
    $killPlausible2 = $true
    $why2 = @()
    if ($null -ne $killed) {
      # NOTE: cast a UTC string with [datetime] and PowerShell reinterprets it as LOCAL
      # time, which shifts it by the machine offset and made a real kill look "future".
      # Always compare DateTime objects produced by the RoundtripKind parser.
      $kDt = [datetime]::Parse([string]$killed, [System.Globalization.CultureInfo]::InvariantCulture,
               [System.Globalization.DateTimeStyles]::RoundtripKind)
      $nowU = (Get-Date).ToUniversalTime()
      if ($kDt -gt $nowU.AddSeconds(60)) { $killPlausible2 = $false; $why2 += 'in-the-future' }
      if ($null -ne $lastHb) {
        $lDt = [datetime]::Parse([string]$lastHb, [System.Globalization.CultureInfo]::InvariantCulture,
                 [System.Globalization.DateTimeStyles]::RoundtripKind)
        if ($kDt -gt $lDt.AddSeconds(600)) { $killPlausible2 = $false; $why2 += 'too-late-after-last-beat' }
      }
      $beats3 = @($tl | Where-Object { $null -ne $_ })
      if ($beats3.Count -gt 0) {
        $first3 = ConvertTo-UtcString (Val $beats3[0] 't')
        if ($null -ne $first3) {
          $fDt = [datetime]::Parse([string]$first3, [System.Globalization.CultureInfo]::InvariantCulture,
                    [System.Globalization.DateTimeStyles]::RoundtripKind)
          if ($kDt -lt $fDt) { $killPlausible2 = $false; $why2 += 'before-first-beat' }
        }
      }
    }
    if ($st -eq 'PASS' -and -not $killPlausible2) { $st = 'FAIL' }

    Set-Check 'I_main_evidence' $st ('mainPid=' + $mp + ' heartbeats=' + $hb + ' timelineCount=' + $tlCount +
      ' countMatches=' + $countOk2 +
      ' lastHeartbeatUtc=' + $(if ($lastHb) { $lastHb } else { 'MISSING' }) +
      ' killedUtc=' + $(if ($killed) { $killed } else { 'MISSING' }) +
      ' lastIsLastBeat=' + $lastIsLast +
      ' killAfterHeartbeat=' + $orderOk +
      ' killPlausible=' + $killPlausible2 + $(if ($why2.Count) { '(' + ($why2 -join ',') + ')' } else { '' }) +
      ' hbAtKill=' + $hbKill + ' hbAtKillOk=' + $hbKillOk +
      ' killProofPresent=' + [bool]$killProof)
  }

  $membership = Val $main 'mainJobMembership'
  if ($null -ne $membership) {
    $ms = @($membership | Where-Object { $null -ne $_ })
    $inJob = @($ms | Where-Object { (Val $_ 'workerInJob') -eq $true })
    # R51-02 (L-4): align with the first judge. An EMPTY membership block on the kill
    # path is missing evidence (the cross-process anchor is gone), not an observed
    # violation - the first judge says INSUFFICIENT_EVIDENCE, so this one must too.
    # Only a non-empty block that contradicts itself is a FAIL.
    if ($killPath -and $ms.Count -eq 0) {
      Set-Check 'J_main_saw_worker_in_job' 'INSUFFICIENT_EVIDENCE' `
        'mainJobMembership present but empty on kill path: cross-process anchor missing'
    } else {
      Set-Check 'J_main_saw_worker_in_job' $(if ($inJob.Count -gt 0) { 'PASS' } else { 'FAIL' }) `
        ('membershipEntries=' + $ms.Count + ' entriesWithWorkerInJob=' + $inJob.Count)
    }
  } else {
    if ($killPath) {
      Set-Check 'J_main_saw_worker_in_job' 'INSUFFICIENT_EVIDENCE' `
        'no mainJobMembership block on kill path: cross-process anchor missing'
    } else {
      Set-Check 'J_main_saw_worker_in_job' 'N/A' 'no mainJobMembership block (normal-close case)'
    }
  }
} else {
  Set-Check 'I_main_evidence' 'INSUFFICIENT_EVIDENCE' 'main verdict file absent (expected in force-kill cases)'
  Set-Check 'J_main_saw_worker_in_job' 'N/A' 'main verdict file absent'
}

# ---------------------------------------------------------------- C9b job accounting
# R51-02 (L-3), independent implementation. The first judge expresses this as
# readable/cross-checked counters; here the same facts are recomputed with different
# code so a shared mistake in one implementation cannot hide a mismatch.
$ac1 = if ($rec) { Val $rec 'accountingBefore' } else { $null }
$ac2 = if ($rec) { Val $rec 'accountingAfter' } else { $null }
$st1 = if ($rec) { Val $rec 'strictListBefore' } else { $null }
$st2 = if ($rec) { Val $rec 'strictListAfter' } else { $null }
$acApplies = ($wd -and ($normalClose -ne $true) -and ($injNoJob -ne $true) -and ($injUnread -ne $true))
if (-not $acApplies) {
  Set-Check 'L_job_accounting' 'N/A' 'not a plain reclaim case'
} elseif ($null -eq $ac1 -or $null -eq $ac2 -or $null -eq $st1 -or $null -eq $st2) {
  Set-Check 'L_job_accounting' 'INSUFFICIENT_EVIDENCE' 'accounting or strict-list block missing'
} else {
  $miss = @()
  foreach ($pair in @(@('before',$ac1), @('after',$ac2))) {
    if ((Val $pair[1] 'ok') -ne $true) { $miss += ($pair[0] + ':read-failed') }
  }
  foreach ($pair in @(@('before',$st1), @('after',$st2))) {
    if ((Val $pair[1] 'ok') -ne $true) { $miss += ($pair[0] + ':list-failed') }
    if ((Val $pair[1] 'complete') -ne $true) { $miss += ($pair[0] + ':list-truncated') }
  }
  if ($miss.Count -gt 0) {
    Set-Check 'L_job_accounting' 'INSUFFICIENT_EVIDENCE' ($miss -join ' | ')
  } else {
    $ba = Val $ac1 'activeProcesses'
    $aa = Val $ac2 'activeProcesses'
    $bt = Val $ac1 'totalProcesses'
    $at = Val $ac2 'totalProcesses'
    $sp1 = @($st1.pids | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
    $sp2 = @($st2.pids | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
    $numsOk = @($ba, $aa, $bt, $at) | ForEach-Object { ($_ -is [int]) -or ($_ -is [long]) }
    if (@($numsOk | Where-Object { -not $_ }).Count -gt 0) {
      Set-Check 'L_job_accounting' 'INSUFFICIENT_EVIDENCE' ('counter types wrong: ' + ($ba, $aa, $bt, $at -join '/'))
    } else {
      $bad2 = @()
      if ([int64]$ba -ne [int64]$sp1.Count) { $bad2 += ('before-active!=' + $sp1.Count) }
      if ([int64]$aa -ne 0) { $bad2 += ('after-active!=' + 0) }
      if ([int64]$at -lt [int64]$bt) { $bad2 += 'total-shrank' }
      if ($sp2.Count -gt 0) { $bad2 += ('after-list-nonempty=' + $sp2.Count) }
      if ([int64]$bt -lt [int64]$ba) { $bad2 += 'before-total<active' }
      $detail2 = ('beforeActive=' + $ba + ' beforeTotal=' + $bt + ' beforeList=' + $sp1.Count +
                  ' afterActive=' + $aa + ' afterTotal=' + $at + ' afterList=' + $sp2.Count)
      if ($bad2.Count -gt 0) {
        Set-Check 'L_job_accounting' 'FAIL' ($detail2 + ' | ' + ($bad2 -join '; '))
      } else {
        Set-Check 'L_job_accounting' 'PASS' ($detail2 + ' :: kernel counters agree, ActiveProcesses==0')
      }
    }
  }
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

    # R51-02 (L-3b), independent implementation: detect a SHRUNK member list.
    # "Every job pid is covered by the external set" is one-directional and lets a
    # subject drop its own members. The kernel counters and the observer's own strict
    # list are the independent sizes that catch it.
    $acB = if ($rec) { Val $rec 'accountingBefore' } else { $null }
    $stB = if ($rec) { Val $rec 'strictListBefore' } else { $null }
    if ($null -ne $acB -and (Val $acB 'ok') -eq $true) {
      $acAct = Val $acB 'activeProcesses'
      if ((($acAct -is [int]) -or ($acAct -is [long])) -and ([int64]$acAct -gt [int64]$jobPids2.Count)) {
        $bad += ('accountingActive(' + $acAct + ')>jobListCount(' + $jobPids2.Count + ')')
      }
    }
    if ($null -ne $stB -and (Val $stB 'complete') -eq $true) {
      $stPids = @($stB.pids | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
      $missJob = @($stPids | Where-Object { $jobPids2 -notcontains $_ })
      if ($missJob.Count -gt 0) { $bad += ('strictListMembersMissingFromJobList=' + ($missJob -join ',')) }
      # The reported sizes must match the array actually carried: claiming assigned=5
      # while shipping 3 pids is a truncation that "complete=true" does not cover.
      $stA = Val $stB 'assigned'
      $stR = Val $stB 'returned'
      if ((($stA -is [int]) -or ($stA -is [long])) -and ([int64]$stA -ne [int64]$stPids.Count)) {
        $bad += ('strictAssigned(' + $stA + ')!=pids(' + $stPids.Count + ')')
      }
      if ((($stR -is [int]) -or ($stR -is [long])) -and ([int64]$stR -ne [int64]$stPids.Count)) {
        $bad += ('strictReturned(' + $stR + ')!=pids(' + $stPids.Count + ')')
      }
    }

    # R51-02 (L-3d), independent: TotalProcesses has no natural upper bound, so it is
    # anchored by (a) monotonicity across the in-run samples and (b) being at least the
    # highest ActiveProcesses ever observed.
    $smpl = @($rec.accountingSamplesBefore | Where-Object { $null -ne $_ })
    if ($smpl.Count -lt 2) {
      $bad += ('accountingSamplesBefore=' + $smpl.Count + ' (need >= 2)')
    } else {
      $prevTot = $null
      $maxAct = [int64]0
      foreach ($s2 in $smpl) {
        if ((Val $s2 'ok') -ne $true) { $bad += 'sample-unreadable'; break }
        $t2 = Val $s2 'totalProcesses'
        $a2 = Val $s2 'activeProcesses'
        if ((-not ($t2 -is [int])) -and (-not ($t2 -is [long]))) { $bad += 'sample-total-type'; break }
        if ((-not ($a2 -is [int])) -and (-not ($a2 -is [long]))) { $bad += 'sample-active-type'; break }
        if ($null -ne $prevTot -and [int64]$t2 -lt [int64]$prevTot) { $bad += ('sample-total-regressed:' + $prevTot + '->' + $t2) }
        if ([int64]$a2 -gt $maxAct) { $maxAct = [int64]$a2 }
        $prevTot = $t2
      }
      $bt2 = Val $acB 'totalProcesses'
      $at2 = Val $ac2 'totalProcesses'
      if ((($bt2 -is [int]) -or ($bt2 -is [long]))) {
        if ($null -ne $prevTot -and [int64]$bt2 -lt [int64]$prevTot) { $bad += ('final-total(' + $bt2 + ')<lastSample(' + $prevTot + ')') }
        if ([int64]$bt2 -lt $maxAct) { $bad += ('total(' + $bt2 + ')<maxObservedActive(' + $maxAct + ')') }
      }
      if ((($at2 -is [int]) -or ($at2 -is [long])) -and ([int64]$at2 -lt $maxAct)) {
        $bad += ('afterTotal(' + $at2 + ')<maxObservedActive(' + $maxAct + ')')
      }
    }

    # R51-02 (L-3c), independent: job-side and external-side creation times must agree.
    # A fabricated identity set that is internally consistent on both sides is caught
    # only by comparing the two observations.
    $extStart2 = @{}
    foreach ($m in $bMem) {
      $mp3 = Val $m 'pid'
      if ($null -ne $mp3) { $extStart2[[int]$mp3] = ConvertTo-UtcString (Val $m 'startUtc') }
    }
    $xBad = @()
    foreach ($t3 in @($rec.pidsBeforeTriples | Where-Object { $null -ne $_ })) {
      $tp3 = Val $t3 'pid'
      if ($null -eq $tp3) { continue }
      $tid3 = [int]$tp3
      if (-not $extStart2.ContainsKey($tid3)) { continue }
      $jS = ConvertTo-UtcString (Val $t3 'startUtc')
      $eS = $extStart2[$tid3]
      if (($null -eq $jS) -or ($null -eq $eS)) { $xBad += ('pid=' + $tid3 + ':unparseable'); continue }
      $jD = [datetime]::Parse([string]$jS, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
      $eD = [datetime]::Parse([string]$eS, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
      if ([Math]::Abs(($jD - $eD).TotalSeconds) -gt 2) { $xBad += ('pid=' + $tid3 + ':job-vs-ext-mismatch') }
    }
    if ($xBad.Count -gt 0) { $bad += ('identityCrossMismatch=' + ($xBad -join ';')) }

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

# ---------------------------------------------------------------- C11 state agreement
# R51-02 (L-5), independent implementation. The first judge treats a missing state
# file as INSUFFICIENT; this judge previously had NO state check at all, so deleting
# run.state.json simply removed a constraint (reviewer attack A23). Both judges must
# now refuse to treat absent state as "nothing to check".
if ($null -eq $state) {
  Set-Check 'M_state_reflects_outcome' 'INSUFFICIENT_EVIDENCE' 'run.state.json missing or unparseable'
} else {
  $mBad = @()
  $mStage = Val $state 'stage'
  $mRes   = Val $state 'watchdogResult'
  $mFinal = Val $state 'watchdogStageFinal'
  $mEvents = Val $state 'events'
  if (-not ($mStage -is [string]) -or [string]::IsNullOrWhiteSpace([string]$mStage)) { $mBad += ('stage=' + $mStage) }
  if (-not ($mRes -is [string]) -or [string]::IsNullOrWhiteSpace([string]$mRes)) { $mBad += ('watchdogResult=' + $mRes) }
  if (-not ($mFinal -is [string]) -or [string]::IsNullOrWhiteSpace([string]$mFinal)) { $mBad += ('watchdogStageFinal=' + $mFinal) }
  $mEvCount = if ($null -eq $mEvents -or $mEvents -is [string]) { -1 } else { @($mEvents).Count }
  if ($mEvCount -lt 1) { $mBad += ('events=' + $mEvCount) }
  if (($mRes -is [string]) -and ($mFinal -is [string])) {
    if ($mRes -eq 'PASS' -and $mFinal -notin @('RECLAIMED','CLOSED')) { $mBad += ('PASS-with-stage=' + $mFinal) }
    if ($mRes -ne 'PASS' -and $mFinal -eq 'RECLAIMED') { $mBad += ('RECLAIMED-without-PASS=' + $mRes) }
  }
  if ($mBad.Count -gt 0) {
    Set-Check 'M_state_reflects_outcome' 'INSUFFICIENT_EVIDENCE' ('stage=' + $mStage + ' result=' + $mRes + ' final=' + $mFinal + ' events=' + $mEvCount + ' | ' + ($mBad -join '; '))
  } else {
    Set-Check 'M_state_reflects_outcome' 'PASS' ('stage=' + $mStage + ' result=' + $mRes + ' final=' + $mFinal + ' events=' + $mEvCount)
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
