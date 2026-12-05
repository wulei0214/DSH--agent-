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
  [Parameter(Mandatory = $true)][string]$CaseDir,
  # RUNTIME-52 (L-2): the run's configured heartbeat period, supplied by the caller.
  # Never hard-coded; with no period the cadence is INSUFFICIENT_EVIDENCE.
  [int]$HeartbeatPeriodMs = 0,
  # RUNTIME-52 (second review X1b): operator-supplied trust anchor. Absent it, the
  # independence checks fail closed: a directory owned by somebody else is not proof of
  # a trustworthy observer (an attacker can move evidence into their own directory).
  [string]$TrustedObserverSid
)

$ErrorActionPreference = 'Stop'
$case = Split-Path $CaseDir -Leaf
$checks = [ordered]@{}
function Set-Check { param([string]$N, [string]$V, [string]$R, [string]$Scope = 'structural') $checks[$N] = [ordered]@{ verdict = $V; scope = $Scope; reason = $R } }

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
function Get-SameOwnerPrincipal {
  # RUNTIME-52 (review R1), independent implementation: decide "same principal" from the
  # NTFS owner of the evidence (a fact the subject cannot change without taking
  # ownership), never from the JSON owner field.
  # Second review X1b: returns the full state so the caller can fail closed. "Owner is
  # somebody else" must NOT be treated as an independent channel by itself.
  param([string]$Dir)
  $me = $null
  try { $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name } catch { $me = $null }
  $owner = $null
  $readable = $false
  foreach ($t in @($Dir, (Join-Path $Dir 'run.state.watchdog-verdict.json'), (Join-Path $Dir 'run.state.main-verdict.json'), (Join-Path $Dir 'kill-proof.json'))) {
    if (-not (Test-Path -LiteralPath $t)) { continue }
    try {
      $o = (Get-Acl -LiteralPath $t).Owner
      $readable = $true
      if (-not [string]::IsNullOrWhiteSpace([string]$o)) { $owner = [string]$o }
    } catch { }
  }
  $same = ($null -ne $me) -and ($null -ne $owner) -and ($owner -eq $me)
  return [pscustomobject]@{ sameAsJudge = $same; readable = $readable; owner = $owner; judge = $me }
}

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
  if (($wp -is [int]) -and (IsBool $alive) -and ($alive -eq $true) -and ($owner -is [string]) -and ([string]$owner -match '^[^\\\s]+\\[^\\\s]+$')) {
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
    # RUNTIME-52 (review R11): align the four-state family with the first judge: a
    # non-boolean "proven" is missing evidence (INSUFFICIENT), not an observed violation.
    if (-not (IsBool $proven)) {
      Set-Check 'D_job_object_identity' 'INSUFFICIENT_EVIDENCE' ('proven=' + $proven + ' is not a boolean')
    } elseif (-not (IsBool $opened)) {
      # RUNTIME-52 (second review R11'/X11): a non-boolean opened flag is a type defect in
      # the evidence (missing evidence), exactly as the first judge now classifies it.
      Set-Check 'D_job_object_identity' 'INSUFFICIENT_EVIDENCE' ('opened=' + $opened + ' is not a boolean (' + $(if ($null -ne $opened) { $opened.GetType().Name } else { 'null' }) + ')')
    } else {
      if ($ownedContra) { $ok = $false }
      Set-Check 'D_job_object_identity' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
        ('opened=' + $opened + ' proven=' + $proven + ' jobOwned=' + $ownedJ +
         $(if ($ownedContra) { ' <contradiction>' } else { '' }) +
         ' expected=' + $exp + ' observed=' + $obs + ' (must be equal non-zero ints)')
    }
  }

  # ------------------------------------------------------------- C5 normal close path
  $normalClose = Val $wd 'normalClose'
  $rec = Val $wd 'reclaim'
  if ($normalClose -eq $true) {
    # RUNTIME-52 (second review R14): the directory, not the flag, decides. A kill-proof
    # file is written by the test driver; its presence contradicts "no kill occurred".
    $ncKpFile = Get-ChildItem -LiteralPath $CaseDir -Filter 'kill-proof.json' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($ncKpFile) {
      $ncKpObj = $null
      try { $ncKpObj = Get-Content -LiteralPath $ncKpFile.FullName -Raw | ConvertFrom-Json } catch { $ncKpObj = $null }
      $ncKilled = ConvertTo-UtcString (Val $ncKpObj 'killedUtc')
      Set-Check 'E0_normal_close_vs_kill_proof' 'FAIL' ('normalClose=true but ' + $ncKpFile.Name + ' records a kill at ' + $(if ($ncKilled) { $ncKilled } else { '(unparseable)' }))
    } else {
      Set-Check 'E0_normal_close_vs_kill_proof' 'PASS' 'no kill-proof file: nothing contradicts the normal-close claim'
    }
    if ($main) {
      $ncRes2 = Val $main 'result'
      $ncFin2 = ConvertTo-UtcString (Val $main 'finishedUtc')
      if (($ncRes2 -eq 'COMPLETE') -and ($null -ne $ncFin2)) {
        Set-Check 'E0b_normal_close_main_completed' 'PASS' ('main.result=COMPLETE finishedUtc=' + $ncFin2)
      } else {
        Set-Check 'E0b_normal_close_main_completed' 'FAIL' ('main.result=' + $ncRes2 + ' finishedUtc=' + $ncFin2)
      }
    }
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
  # RUNTIME-52 (R14): a kill-proof file contradicts the normal-close claim; treat such a
  # case as the kill path so the strict branch applies (same rule as the first judge).
  if ($killProof) { $killPath = $true }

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
    # RUNTIME-52 (L-2), independent implementation. Times are first normalized to UTC
    # strings, then parsed with RoundtripKind for ordering (a bare [datetime] cast of a
    # "Z" string is reinterpreted as local time and shifts the comparison).
    $beatsR = @($tl | Where-Object { $null -ne $_ })
    $tsR = @()
    $allParseR = $true
    foreach ($b in $beatsR) {
      $tv = ConvertTo-UtcString (Val $b 't')
      if ($null -eq $tv) { $allParseR = $false } else { $tsR += $tv }
    }
    $dtR = @()
    foreach ($tv in $tsR) {
      $dtR += [datetime]::Parse([string]$tv, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
    }
    $firstR = if ($dtR.Count -gt 0) { $dtR[0] } else { $null }
    $lastBeatR = if ($dtR.Count -gt 0) { $dtR[$dtR.Count - 1] } else { $null }
    $lastR = if ($null -ne $lastHb) { [datetime]::Parse([string]$lastHb, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) } else { $null }
    $killedR = if ($null -ne $killed) { [datetime]::Parse([string]$killed, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) } else { $null }

    # (a) RUNTIME-52: STRICTLY increasing. Equal stamps are not distinct beats.
    $strictR = $true
    $strictWhy = @()
    for ($i = 1; $i -lt $dtR.Count; $i++) {
      if ($dtR[$i] -le $dtR[$i - 1]) {
        $strictR = $false
        $strictWhy += ('idx=' + $i + ':delta_ms=' + [int64](($dtR[$i] - $dtR[$i - 1]).TotalMilliseconds))
      }
    }
    # (b) the ordinal must be 1..N in order
    $ordR = $true
    for ($i = 0; $i -lt $beatsR.Count; $i++) {
      $nR = Val $beatsR[$i] 'n'
      if (-not ((($nR -is [int]) -or ($nR -is [long]))) -or ([int64]$nR -ne ($i + 1))) { $ordR = $false }
    }
    # (c) cadence: the caller's configuration wins; an evidence value that contradicts
    # it is an observed contradiction (review finding R2).
    $perR = [int64]0
    $perSrc = 'none'
    $perConflict = $false
    $perRaw = Val $main 'heartbeatPeriodMs'
    $perEv = [int64]0
    if ((($perRaw -is [int]) -or ($perRaw -is [long])) -and ([int64]$perRaw -ge 50) -and ([int64]$perRaw -le 60000)) { $perEv = [int64]$perRaw }
    if (($HeartbeatPeriodMs -ge 50) -and ($HeartbeatPeriodMs -le 60000)) {
      $perR = [int64]$HeartbeatPeriodMs; $perSrc = 'caller'
      if (($perEv -gt 0) -and ([Math]::Abs($perEv - $perR) -gt [Math]::Max(50, $perR * 0.2))) { $perConflict = $true }
    } elseif ($perEv -gt 0) {
      $perR = $perEv; $perSrc = 'evidence'
    }
    $gapWhy = @()
    if (($perR -gt 0) -and $strictR) {
      $minR = $perR * 0.5
      $maxR = [Math]::Max($perR * 20, 5000)
      for ($i = 1; $i -lt $dtR.Count; $i++) {
        $g = ($dtR[$i] - $dtR[$i - 1]).TotalMilliseconds
        if ($g -lt $minR) { $gapWhy += ('idx=' + $i + ':gap_ms=' + [int64]$g + '<min=' + [int64]$minR) }
        elseif ($g -gt $maxR) { $gapWhy += ('idx=' + $i + ':gap_ms=' + [int64]$g + '>max=' + [int64]$maxR) }
      }
    }
    # (d) count / last-beat equality / span / kill ordering
    $countOk2 = $hbOk -and ($tlCount -ge 1) -and ([int64]$hb -eq [int64]$tlCount)
    $lastIsLast = ($null -ne $lastR) -and ($null -ne $lastBeatR) -and ([Math]::Abs(($lastR - $lastBeatR).TotalMilliseconds) -le 250)
    $inSpanR = -not (($null -ne $lastR) -and ($null -ne $firstR) -and ($lastR -lt $firstR))
    $orderOk = ($null -ne $lastR) -and ($null -ne $killedR) -and ($killedR -gt $lastR)
    # (e) kill plausibility (same rule as the first judge; this one used to skip it)
    $plausibleR = $true
    $whyR = @()
    if ($null -ne $killedR) {
      if ($killedR -gt (Get-Date).ToUniversalTime().AddSeconds(60)) { $plausibleR = $false; $whyR += 'in-the-future' }
      if (($null -ne $lastR) -and ($killedR -gt $lastR.AddSeconds(600))) { $plausibleR = $false; $whyR += 'too-late-after-last-beat' }
      if (($null -ne $firstR) -and ($killedR -lt $firstR)) { $plausibleR = $false; $whyR += 'before-first-beat' }
    }
    # (f) the driver's pre-kill sample must be in range AND the beat it names must
    # already exist before the kill.
    $hbKill = if ($killProof) { Val $killProof 'heartbeatCountAtKill' } else { $null }
    $hbKillOk = $true
    if ($null -ne $hbKill -and $hbOk) {
      $hbKillOk = ((($hbKill -is [int]) -or ($hbKill -is [long]))) -and ([int64]$hbKill -ge 1) -and ([int64]$hbKill -le [int64]$hb)
    }
    $hbKillBeatOk = $true
    if ($hbKillOk -and ($null -ne $hbKill) -and ((($hbKill -is [int]) -or ($hbKill -is [long]))) -and ($null -ne $killedR) -and ($dtR.Count -gt 0)) {
      $ki2 = [int64]$hbKill - 1
      if (($ki2 -ge 0) -and ($ki2 -lt $dtR.Count) -and ($dtR[$ki2] -ge $killedR)) { $hbKillBeatOk = $false }
    }
    # (g) anchors that the beat loop does not write: Main's own start and the RUNNING event
    $anchorMissing = @()
    $anchorBad = @()
    $msR = ConvertTo-UtcString (Val (Val $main 'mainTriple') 'startUtc')
    if ($null -eq $msR) {
      $anchorMissing += 'mainTriple.startUtc'
    } else {
      $msD = [datetime]::Parse([string]$msR, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
      if (($null -ne $firstR) -and ($firstR -lt $msD.AddSeconds(-2))) { $anchorBad += 'firstBeat<mainStart' }
      if (($null -ne $firstR) -and ($firstR -gt $msD.AddSeconds(300))) { $anchorBad += 'firstBeat>300s-after-mainStart' }
    }
    $runEv = $null
    if ($state) {
      foreach ($evt in @($state.events)) {
        if ($null -eq $evt) { continue }
        if ((Val $evt 'kind') -eq 'running') { $runEv = ConvertTo-UtcString (Val $evt 't') }
      }
    }
    if (($null -ne $runEv) -and ($null -ne $firstR)) {
      $runD = [datetime]::Parse([string]$runEv, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
      if ($firstR -lt $runD.AddMilliseconds(-50)) { $anchorBad += 'firstBeat<runningEvent' }
      if ($firstR -gt $runD.AddSeconds(60)) { $anchorBad += 'firstBeat>60s-after-runningEvent' }
    }

    $st = if (-not $hbOk) { 'INSUFFICIENT_EVIDENCE' }
          elseif (-not $tlOk) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($null -eq $lastR) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($null -eq $killProof) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($null -eq $killedR) { 'INSUFFICIENT_EVIDENCE' }
          elseif (-not $allParseR) { 'INSUFFICIENT_EVIDENCE' }
          elseif (-not $strictR) { 'FAIL' }
          elseif (-not $ordR) { 'FAIL' }
          elseif (-not $countOk2) { 'INSUFFICIENT_EVIDENCE' }
          elseif (-not $lastIsLast) { 'FAIL' }
          elseif (-not $inSpanR) { 'FAIL' }
          elseif (-not $orderOk) { 'FAIL' }
          elseif (-not $plausibleR) { 'FAIL' }
          elseif (-not $hbKillOk) { 'FAIL' }
          elseif (-not $hbKillBeatOk) { 'FAIL' }
          elseif ($anchorMissing.Count -gt 0) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($anchorBad.Count -gt 0) { 'FAIL' }
          elseif ($perConflict) { 'FAIL' }
          elseif ($perR -eq 0) { 'INSUFFICIENT_EVIDENCE' }
          elseif ($gapWhy.Count -gt 0) { 'FAIL' }
          else { 'PASS' }

    Set-Check 'I_main_evidence' $st ('mainPid=' + $mp + ' heartbeats=' + $hb + ' timelineCount=' + $tlCount +
      ' countMatches=' + $countOk2 + ' strictIncrease=' + $strictR + $(if ($strictWhy.Count) { '[' + ($strictWhy -join ';') + ']' } else { '' }) +
      ' ordinals=' + $ordR + ' periodMs=' + $perR + '(' + $perSrc + ')' +
      ' lastHeartbeatUtc=' + $(if ($lastHb) { $lastHb } else { 'MISSING' }) +
      ' killedUtc=' + $(if ($killed) { $killed } else { 'MISSING' }) +
      ' lastIsLastBeat=' + $lastIsLast +
      ' killAfterHeartbeat=' + $orderOk +
      ' killPlausible=' + $plausibleR + $(if ($whyR.Count) { '(' + ($whyR -join ',') + ')' } else { '' }) +
      ' hbAtKill=' + $hbKill + ' hbAtKillOk=' + $hbKillOk + ' hbAtKillBeatBeforeKill=' + $hbKillBeatOk +
      ' anchorMissing=' + ($anchorMissing -join ',') + ' anchorBad=' + ($anchorBad -join ',') +
      ' killProofPresent=' + [bool]$killProof)
  }

  # RUNTIME-52 (L-4): Main's membership record is a cross-process anchor. It must
  # assert workerInJob=true AND its PID SET must equal the watchdog's member set.
  # R51 checked only the boolean, so an emptied/shrunk Main record still passed here.
  $membership = Val $main 'mainJobMembership'
  $ms = @()
  if ($null -ne $membership) { $ms = @($membership | Where-Object { $null -ne $_ }) }
  $mjPids = @()
  foreach ($entry in $ms) {
    $jpRaw = $entry.jobPids
    if ($null -eq $jpRaw) { continue }
    foreach ($p in @($jpRaw)) { if ($null -ne $p) { $mjPids += [int]$p } }
  }
  $mjPids = @($mjPids | Sort-Object -Unique)
  $inJob = @($ms | Where-Object { (Val $_ 'workerInJob') -eq $true })
  $wdPidsR = @()
  if ($rec -and (Val $rec 'jobPidsBefore')) { $wdPidsR = @((Val $rec 'jobPidsBefore') | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) }
  $setOnlyWd = @($wdPidsR | Where-Object { $mjPids -notcontains $_ })
  $setOnlyMj = @($mjPids | Where-Object { $wdPidsR -notcontains $_ })
  if (-not $killPath) {
    Set-Check 'J_main_saw_worker_in_job' 'N/A' 'no mainJobMembership block (normal-close case)'
  } elseif ($null -eq $membership -or $ms.Count -eq 0) {
    Set-Check 'J_main_saw_worker_in_job' 'INSUFFICIENT_EVIDENCE' `
      'mainJobMembership missing or empty on kill path: cross-process anchor missing'
  } elseif ($mjPids.Count -eq 0) {
    Set-Check 'J_main_saw_worker_in_job' 'INSUFFICIENT_EVIDENCE' 'mainJobMembership carries no pids'
  } elseif ($inJob.Count -eq 0) {
    Set-Check 'J_main_saw_worker_in_job' 'INSUFFICIENT_EVIDENCE' `
      ('mainJobMembership lists ' + $mjPids.Count + ' pids but no entry records workerInJob=true: the anchor contradicts itself')
  } elseif ($setOnlyWd.Count -gt 0 -or $setOnlyMj.Count -gt 0) {
    Set-Check 'J_main_saw_worker_in_job' 'INSUFFICIENT_EVIDENCE' `
      ('membershipEntries=' + $ms.Count + ' inJob=' + $inJob.Count +
       ' mainSide=' + ($mjPids -join ',') + ' watchdog=' + ($wdPidsR -join ',') +
       ' onlyWatchdog=' + ($setOnlyWd -join ',') + ' onlyMain=' + ($setOnlyMj -join ','))
  } else {
    Set-Check 'J_main_saw_worker_in_job' 'PASS' `
      ('membershipEntries=' + $ms.Count + ' inJob=' + $inJob.Count + ' samePidSet=' + $mjPids.Count + ':' + ($mjPids -join ','))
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
    # RUNTIME-52 (review R4): the R50 fix required an external lineage snapshot on the
    # normal-close path too. This judge had kept the old "no kill, no escape window"
    # exemption, which re-opened the bypass (flip normalClose -> this judge passes).
    # Mirror the first judge's rule so both refuse the same input.
    if ($null -eq $extB -or $null -eq $extA) {
      Set-Check 'K_external_lineage' 'INSUFFICIENT_EVIDENCE' `
        'normal-close claim without an external lineage snapshot: "drained" is asserted, not proven'
    } else {
      $ncMem = @($extB.members | Where-Object { $null -ne $_ })
      $ncChk = @($extA.checks | Where-Object { $null -ne $_ })
      $ncAlive = @($ncChk | Where-Object { (Val $_ 'alive') -eq $true })
      $ncBad = @()
      if ((Val $extB 'scanComplete') -ne $true) { $ncBad += 'before-incomplete' }
      if ((Val $extB 'scanAuthoritative') -ne $true) { $ncBad += 'before-not-authoritative' }
      if ((Val $extA 'scanComplete') -ne $true) { $ncBad += 'after-incomplete' }
      if ($ncMem.Count -eq 0) { $ncBad += 'before-empty' }
      if ($ncMem.Count -ne $ncChk.Count) { $ncBad += ('setChanged=' + $ncMem.Count + '/' + $ncChk.Count) }
      if ($ncAlive.Count -gt 0) {
        Set-Check 'K_external_lineage' 'FAIL' ('normal-close claim but external shows survivors: ' + (@($ncAlive | ForEach-Object { Val $_ 'pid' }) -join ','))
      } elseif ($ncBad.Count -gt 0) {
        Set-Check 'K_external_lineage' 'INSUFFICIENT_EVIDENCE' ('normal-close lineage gap: ' + ($ncBad -join ' | '))
      } else {
        Set-Check 'K_external_lineage' 'PASS' ('normal close corroborated externally: members=' + $ncMem.Count + ' stillAlive=0')
      }
    }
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

    # RUNTIME-52 (review R3): a pre-kill snapshot cannot contain a process that started
    # after the snapshot time.
    $scanAt = ConvertTo-UtcString (Val $extB 'scanUtc')
    if ($null -ne $scanAt) {
      $scanD = [datetime]::Parse($scanAt, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
      $late = @()
      foreach ($m in $bMem) {
        $mst = ConvertTo-UtcString (Val $m 'startUtc')
        if ($null -eq $mst) { continue }
        $mstD = [datetime]::Parse($mst, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        if ($mstD -gt $scanD.AddSeconds(2)) { $late += [string](Val $m 'pid') }
      }
      if ($late.Count -gt 0) { $bad += ('memberStartedAfterScan=' + ($late -join ',')) }
    }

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

# ---------------------------------------------------------------- C10b/L-2b clock independence
# RUNTIME-52 (L-2): an increasing JSON series is written by the subject. Proving that
# beats were EMITTED needs an observer on a different principal with a sealed record.
# Absent that material this is INSUFFICIENT_EVIDENCE - never PASS by omission.
if (-not $wd) {
  Set-Check 'N_clock_independence' 'N/A' 'no watchdog verdict' 'independence'
} elseif (-not $killPath) {
  # RUNTIME-52 (R14): a genuine normal close is still a SELF-REPORTED completion. It must
  # not be able to reach claim PASS without an operator-trusted observer.
  $ncOwnR = Get-SameOwnerPrincipal $CaseDir
  $ncWhyR = @()
  if (-not $ncOwnR.readable -or [string]::IsNullOrWhiteSpace([string]$ncOwnR.owner)) { $ncWhyR += 'evidence ownership unreadable (fail closed)' }
  elseif ($ncOwnR.sameAsJudge) { $ncWhyR += ('judge and evidence share the SAME owner principal (' + $ncOwnR.owner + ')') }
  elseif ([string]::IsNullOrWhiteSpace([string]$TrustedObserverSid)) { $ncWhyR += 'no -TrustedObserverSid supplied' }
  elseif ($ncOwnR.owner -ne $TrustedObserverSid) { $ncWhyR += 'evidence owner is not the operator-trusted observer' }
  if ($null -eq (Val $main 'heartbeatIndependence')) { $ncWhyR += 'no heartbeatIndependence block' }
  if ($ncWhyR.Count -gt 0) {
    Set-Check 'N_clock_independence' 'INSUFFICIENT_EVIDENCE' ('normal-close path :: ' + ($ncWhyR -join ' | ') + ' :: self-reported completion is not independently observed') 'independence'
  } else {
    Set-Check 'N_clock_independence' 'PASS' 'normal-close path :: operator-trusted observer' 'independence'
  }
} elseif ($null -eq $main) {
  Set-Check 'N_clock_independence' 'INSUFFICIENT_EVIDENCE' 'no Main verdict to cross-examine' 'independence'
} else {
  $clockWhy = @()
  # RUNTIME-52 (review R1 + X1b): filesystem-observed and fail closed.
  $l2Own = Get-SameOwnerPrincipal $CaseDir
  if (-not $l2Own.readable -or [string]::IsNullOrWhiteSpace([string]$l2Own.owner)) {
    $clockWhy += 'evidence ownership unreadable (fail closed)'
  } elseif ($l2Own.sameAsJudge) {
    $clockWhy += ('judge and evidence files share the SAME owner principal (' + $l2Own.owner + ')')
  } elseif ([string]::IsNullOrWhiteSpace([string]$TrustedObserverSid)) {
    $clockWhy += ('evidence owner (' + $l2Own.owner + ') differs from the judge but no -TrustedObserverSid was supplied (fail closed)')
  } elseif ($l2Own.owner -ne $TrustedObserverSid) {
    $clockWhy += ('evidence owner (' + $l2Own.owner + ') is not the operator-trusted observer (' + $TrustedObserverSid + ')')
  }
  $obs = Val $main 'heartbeatIndependence'
  if ($null -eq $obs) {
    $clockWhy += 'no heartbeatIndependence block'
  } else {
    $oPid = Val $obs 'observerPid'
    $oSid = Val $obs 'observerSid'
    $sSid = Val $obs 'subjectSid'
    if (-not ((($oPid -is [int]) -or ($oPid -is [long])))) { $clockWhy += 'observerPid missing' }
    elseif (($null -ne $mp) -and ([int64]$oPid -eq [int64]$mp)) { $clockWhy += 'observerPid == mainPid' }
    if (-not ($oSid -is [string])) { $clockWhy += 'observerSid missing' }
    elseif (-not ($sSid -is [string])) { $clockWhy += 'subjectSid missing' }
    elseif ($oSid -eq $sSid) { $clockWhy += ('observerSid == subjectSid (' + $sSid + ')') }
    if ((Val $obs 'sealed') -ne $true) { $clockWhy += 'sealed != true' }
    $obsSamples = @($obs.samples | Where-Object { $null -ne $_ })
    if ($obsSamples.Count -lt 3) { $clockWhy += ('observer samples=' + $obsSamples.Count) }
    $pu = $null; $pm = $null; $pc = $null; $fu = $null; $fm = $null
    foreach ($smp in $obsSamples) {
      $u2 = ConvertTo-UtcString (Val $smp 'utc')
      $m2 = Val $smp 'monoMs'
      $c2 = Val $smp 'count'
      if (($null -eq $u2) -or (-not ((($m2 -is [int]) -or ($m2 -is [long])))) -or (-not ((($c2 -is [int]) -or ($c2 -is [long]))))) {
        $clockWhy += 'an observer sample is unparseable/incomplete'; break
      }
      if (($null -ne $pu) -and (-not ([datetime]::Parse($u2, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) -gt [datetime]::Parse($pu, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)))) { $clockWhy += 'sample utc not strictly increasing'; break }
      if (($null -ne $pm) -and ([int64]$m2 -le [int64]$pm)) { $clockWhy += 'sample monoMs not strictly increasing'; break }
      if (($null -ne $pc) -and ([int64]$c2 -lt [int64]$pc)) { $clockWhy += 'sample count decreased'; break }
      if ($null -eq $fu) { $fu = $u2; $fm = [int64]$m2 }
      $pu = $u2; $pm = [int64]$m2; $pc = [int64]$c2
    }
    if (($null -ne $fu) -and ($null -ne $pu)) {
      $wall2 = ([datetime]::Parse($pu, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) - [datetime]::Parse($fu, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)).TotalMilliseconds
      $mono2 = $pm - $fm
      if ([Math]::Abs($wall2 - $mono2) -gt [Math]::Max(1000, [Math]::Abs($wall2) * 0.05)) { $clockWhy += 'observer wall/monotonic deltas disagree' }
    }
    if (($null -ne $pu) -and ($null -ne $killedR) -and ([datetime]::Parse($pu, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) -gt $killedR)) {
      $clockWhy += 'last observer sample after the kill'
    }
    if (($null -ne $pc) -and ($null -ne $hb) -and ((($hb -is [int]) -or ($hb -is [long]))) -and ([int64]$pc -gt [int64]$hb)) {
      $clockWhy += 'observed count exceeds heartbeatCount'
    }
  }
  if (($null -eq $beatsR) -or ($beatsR.Count -lt 1)) {
    $clockWhy += 'no timeline'
  } else {
    $pmb = $null
    foreach ($bb in $beatsR) {
      $mmb = Val $bb 'monoMs'
      if (-not ((($mmb -is [int]) -or ($mmb -is [long])))) { $clockWhy += 'a beat has no monoMs'; break }
      if (($null -ne $pmb) -and ([int64]$mmb -le [int64]$pmb)) { $clockWhy += 'beat monoMs not strictly increasing'; break }
      $pmb = [int64]$mmb
    }
    if (($null -ne $pmb) -and ($dtR.Count -ge 2)) {
      $wallB = ($dtR[$dtR.Count - 1] - $dtR[0]).TotalMilliseconds
      $monoB = [int64](Val $beatsR[$beatsR.Count - 1] 'monoMs') - [int64](Val $beatsR[0] 'monoMs')
      if ([Math]::Abs($wallB - $monoB) -gt [Math]::Max(1000, [Math]::Abs($wallB) * 0.05)) { $clockWhy += 'beat wall/monotonic spans disagree' }
    }
  }
  if ($clockWhy.Count -gt 0) {
    Set-Check 'N_clock_independence' 'INSUFFICIENT_EVIDENCE' `
      ('independence :: ' + ($clockWhy -join ' | ') + ' :: need an observer outside Main, a distinct SID, a sealed observation record and per-beat monotonic timestamps') 'independence'
  } else {
    Set-Check 'N_clock_independence' 'PASS' 'independence :: distinct observer principal, sealed samples, monotonic agreement' 'independence'
  }
}

# ---------------------------------------------------------------- C10c/L-3b descendant accounting
# RUNTIME-52 (L-3): a non-helper descendant observed inside the kill window that is
# missing from jobPidsBefore means the member set is incomplete. Heuristic, so a hit
# is INSUFFICIENT_EVIDENCE rather than FAIL.
if (-not $wd -or -not $killPath) {
  Set-Check 'O_descendant_accounting' 'N/A' 'not a kill-path case'
} elseif ($hasInj) {
  Set-Check 'O_descendant_accounting' 'N/A' 'injection case: no reclaim window'
} elseif ($null -eq $extB) {
  Set-Check 'O_descendant_accounting' 'INSUFFICIENT_EVIDENCE' 'no external snapshot'
} else {
  $jobSetR = @()
  if ($rec -and (Val $rec 'jobPidsBefore')) { $jobSetR = @((Val $rec 'jobPidsBefore') | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) }
  $mainR = Val $main 'mainPid'
  $wdR = if ($main) { Val $main 'watchdogPid' } else { $null }
  if (($null -eq $wdR) -and $state) { $wdR = Val $state 'watchdogPid' }
  $winStart = ConvertTo-UtcString (Val (Val $main 'mainTriple') 'startUtc')
  if (($null -eq $winStart) -and $state) { $winStart = ConvertTo-UtcString (Val $state 'mainStartUtc') }
  $winEnd = ConvertTo-UtcString (Val $killProof 'killedUtc')
  $wsD = if ($winStart) { [datetime]::Parse($winStart, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) } else { $null }
  $weD = if ($winEnd) { [datetime]::Parse($winEnd, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) } else { $null }
  $leftOver = @()
  foreach ($mem in @($extB.members | Where-Object { $null -ne $_ })) {
    $idM = Val $mem 'pid'
    if ($null -eq $idM) { continue }
    $idI = [int]$idM
    if (($null -ne $mainR) -and ($idI -eq [int]$mainR)) { continue }
    if (($null -ne $wdR) -and ($idI -eq [int]$wdR)) { continue }
    if ((Val $mem 'name') -eq 'conhost.exe') { continue }
    if ($jobSetR -contains $idI) { continue }
    $stM = ConvertTo-UtcString (Val $mem 'startUtc')
    if ($null -eq $stM) { continue }
    $stD = [datetime]::Parse($stM, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
    if (($null -ne $wsD) -and ($stD -lt $wsD.AddSeconds(-5))) { continue }
    if (($null -ne $weD) -and ($stD -gt $weD.AddSeconds(5))) { continue }
    $leftOver += ('pid=' + $idI + '/' + (Val $mem 'name'))
  }
  if ($leftOver.Count -gt 0) {
    Set-Check 'O_descendant_accounting' 'INSUFFICIENT_EVIDENCE' `
      ('non-job descendants in the window are not in jobPidsBefore: ' + ($leftOver -join ', ') + ' :: HEURISTIC (name/ppid/startUtc/external are subject-writable)')
  } else {
    Set-Check 'O_descendant_accounting' 'PASS' ('jobPids=' + $jobSetR.Count + ' extMembers=' + @($extB.members).Count + ' unaccounted=0 :: HEURISTIC ONLY')
  }
}

# ---------------------------------------------------------------- C10d/L-3c evidence independence
# RUNTIME-52 (L-3): independence is a property of the channel (writer/reader/ACL),
# not of the numbers. Same-account JSON is never an independent channel.
if (-not $wd -or -not $killPath -or $hasInj -or $null -eq $rec) {
  Set-Check 'P_evidence_independence' 'N/A' 'not a plain reclaim case' 'independence'
} else {
  $pv = Val $rec 'evidenceProvenance'
  $pvWhy = @()
  # RUNTIME-52: same-principal is observed by the judge, not claimed by the JSON; and a
  # foreign owner without an operator trust anchor fails closed (X1b).
  $pvOwn = Get-SameOwnerPrincipal $CaseDir
  $pvOwner = $null
  if ($main) { $pvOwner = Val (Val $main 'mainTriple') 'owner' }
  if (-not $pvOwn.readable -or [string]::IsNullOrWhiteSpace([string]$pvOwn.owner)) {
    $pvWhy += 'evidence ownership unreadable (fail closed)'
  } elseif ($pvOwn.sameAsJudge) {
    $pvWhy += ('judge and evidence files share the SAME owner principal (' + $pvOwn.owner + ')')
  } elseif ([string]::IsNullOrWhiteSpace([string]$TrustedObserverSid)) {
    $pvWhy += ('foreign evidence owner (' + $pvOwn.owner + ') without -TrustedObserverSid (fail closed)')
  } elseif ($pvOwn.owner -ne $TrustedObserverSid) {
    $pvWhy += ('evidence owner (' + $pvOwn.owner + ') is not the operator-trusted observer (' + $TrustedObserverSid + ')')
  }
  if (-not ($pvOwner -is [string]) -or [string]::IsNullOrWhiteSpace([string]$pvOwner)) { $pvWhy += 'subject principal missing' }
  if ($null -eq $pv) {
    $pvWhy += 'no evidenceProvenance block'
  } else {
    $ch = Val $pv 'channel'
    $wr = Val $pv 'writerSid'
    $rd = Val $pv 'readerSid'
    $sb = Val $pv 'subjectSid'
    if (-not (($ch -is [string]) -and (@('kernel-live', 'os-channel') -contains $ch))) { $pvWhy += ('channel=' + $ch) }
    if (-not ($wr -is [string])) { $pvWhy += 'writerSid missing' } elseif (-not ($sb -is [string])) { $pvWhy += 'subjectSid missing' } elseif ($wr -eq $sb) { $pvWhy += 'writerSid == subjectSid' }
    if (-not ($rd -is [string])) { $pvWhy += 'readerSid missing' } elseif (($sb -is [string]) -and ($rd -eq $sb)) { $pvWhy += 'readerSid == subjectSid' }
    $pvAcl = Val $pv 'aclIsolated'
    if (-not (IsBool $pvAcl)) { $pvWhy += ('aclIsolated is not a boolean (' + $(if ($null -ne $pvAcl) { $pvAcl.GetType().Name } else { 'null' }) + ')') }
    elseif ($pvAcl -ne $true) { $pvWhy += 'aclIsolated != true' }
    # RUNTIME-52 (R13): observe, do not trust. Try to create a file in the evidence
    # directory; success means this process can alter the evidence.
    $pvProbe = Join-Path $CaseDir ('.r52-write-probe-' + [guid]::NewGuid().ToString('N'))
    $pvWritable = $false
    try { [IO.File]::WriteAllText($pvProbe, 'probe'); $pvWritable = $true; Remove-Item -LiteralPath $pvProbe -Force -ErrorAction SilentlyContinue } catch { }
    if ($pvWritable) { $pvWhy += 'WRITE PROBE SUCCEEDED: evidence directory is writable by the judging process' }
    if ($null -eq (ConvertTo-UtcString (Val $pv 'collectedAtUtc'))) { $pvWhy += 'collectedAtUtc missing/unparseable' }
    if (-not ((Val $pv 'nonce') -is [string]) -or [string]::IsNullOrWhiteSpace([string](Val $pv 'nonce'))) { $pvWhy += 'nonce missing' }
    $sq = Val $pv 'sequence'
    if (-not ((($sq -is [int]) -or ($sq -is [long]))) -or ([int64]$sq -lt 1)) { $pvWhy += 'sequence missing' }
  }
  if ($pvWhy.Count -gt 0) {
    Set-Check 'P_evidence_independence' 'INSUFFICIENT_EVIDENCE' `
      ('independence :: ' + ($pvWhy -join ' | ') + ' :: need a distinct observer principal, an unwritable evidence path, a bound nonce/sequence and a live kernel channel; copies of the same JSON are not independent') 'independence'
  } else {
    Set-Check 'P_evidence_independence' 'PASS' ('independence :: channel=' + $ch + ' writer=' + $wr + ' subject=' + $sb + ' aclIsolated=true (strict bool) writeProbe=denied') 'independence'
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
# RUNTIME-52: structural (record consistency) and claim (including independence) are
# aggregated separately, mirroring the first judge's two-layer verdict.
function Get-VerdictFamily {
  param($List)
  if ($List -contains 'LOST') { return 'LOST' }
  elseif ($List -contains 'FAIL') { return 'FAIL' }
  elseif ($List -contains 'NOT_VERIFIED') { return 'NOT_VERIFIED' }
  elseif ($List -contains 'INSUFFICIENT_EVIDENCE') { return 'INSUFFICIENT_EVIDENCE' }
  else { return 'PASS' }
}
$allVals = @($checks.Keys | ForEach-Object { $checks[$_].verdict })
$structVals = @($checks.Keys | Where-Object { $checks[$_].scope -ne 'independence' } | ForEach-Object { $checks[$_].verdict })
$overall = Get-VerdictFamily $allVals
$structuralVerdict = Get-VerdictFamily $structVals

$firstVerdict = if ($firstVerify) { Val $firstVerify 'verdict' } else { $null }

Write-Output ('RECHECK_CASE=' + $case)
foreach ($k in $checks.Keys) { Write-Output ('  [' + $checks[$k].verdict + '] (' + $checks[$k].scope + ') ' + $k + ' :: ' + $checks[$k].reason) }
Write-Output ('RECHECK_STRUCTURAL_VERDICT=' + $structuralVerdict)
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
