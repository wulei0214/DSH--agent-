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
  [string]$ResultDir,
  # RUNTIME-52 (L-2): the configured heartbeat period of the run being judged.
  # It is NOT a constant of the judge: the caller supplies the actual cadence used
  # by the WD-02 driver (wd-main -HeartbeatMs). When neither this parameter nor an
  # evidence field heartbeatPeriodMs is available, the cadence check reports
  # INSUFFICIENT_EVIDENCE instead of silently accepting any interval.
  [int]$HeartbeatPeriodMs = 0,
  # RUNTIME-52 (second review, X1b): the trust anchor for "the evidence was written by a
  # legitimate observer" must come from the OPERATOR, never from the evidence. Without
  # this parameter the independence findings fail closed (INSUFFICIENT_EVIDENCE), because
  # "not owned by me" is not proof of a separate, trustworthy observer - an attacker can
  # move the evidence into any directory they control.
  [string]$TrustedObserverSid
)

$ErrorActionPreference = 'Stop'

. (Join-Path (Split-Path -Parent $PSScriptRoot) 'r46-judge.ps1')

if (-not $ResultDir) { $ResultDir = $CaseDir }
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null

$caseName = Split-Path $CaseDir -Leaf
$findings = [ordered]@{}
$problems = @()

function Test-UtcField {
  # Returns PARSED datetime or $null. Rejects non-strings, empty, unparseable.
  param($Value)
  if ($Value -isnot [string]) { return $null }
  if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
  $d = [datetime]::MinValue
  $styles = [System.Globalization.DateTimeStyles]::RoundtripKind
  if ([datetime]::TryParse($Value, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$d)) { return $d }
  return $null
}
function Add-Finding {
  param([string]$Name, [string]$Verdict, [string]$Reason, [string]$Scope = 'structural')
  # RUNTIME-52: every finding declares whether it judges the RECORD's internal
  # consistency (structural) or whether the record can be trusted as independent
  # evidence (independence). The two aggregates are reported separately so a
  # structural PASS can never be read as a proof of authenticity.
  $findings[$Name] = [ordered]@{ verdict = $Verdict; scope = $Scope; reason = $Reason }
}

function Get-JsonOrNull {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  try { return (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json) } catch { return $null }
}

function Get-EvidenceOwnerState {
  # RUNTIME-52 (second review X1b): returns an analysis object instead of a boolean so
  # the caller can FAIL CLOSED. X1b showed that "owner != me -> independent" is wrong:
  # an attacker can place the evidence in a directory they own under another identity,
  # or make Get-Acl throw, and the gate then silently granted PASS.
  #   sameAsJudge : the judge itself can rewrite the evidence
  #   readable    : owner could be read at all
  #   owner       : the observed NTFS owner
  param([string]$Dir)
  $me = $null
  try { $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name } catch { $me = $null }
  $owners = @()
  $readable = $false
  try {
    $owners += (Get-Acl -LiteralPath $Dir).Owner
    $readable = $true
  } catch { }
  foreach ($fn in @('run.state.watchdog-verdict.json', 'run.state.main-verdict.json', 'kill-proof.json', 'run.state.json')) {
    $p = Join-Path $Dir $fn
    if (Test-Path -LiteralPath $p) {
      try { $owners += (Get-Acl -LiteralPath $p).Owner; $readable = $true } catch { }
    }
  }
  $owner = $null
  foreach ($o in $owners) { if (-not [string]::IsNullOrWhiteSpace([string]$o)) { $owner = [string]$o; break } }
  $same = ($null -ne $me) -and ($owner -eq $me)
  return [pscustomobject]@{ sameAsJudge = $same; readable = $readable; owner = $owner; judge = $me }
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
  # RUNTIME-52 (second review X7): the second judge requires a DOMAIN\user shaped owner.
  # This judge accepted any non-empty string, so removing the backslash made the two
  # judges disagree on identical input. Align on the stricter, parseable form.
  $ownOk = ($own -is [string]) -and ([string]$own -match '^[^\\\s]+\\[^\\\s]+$')
  # RUNTIME-52 (second review R11'/X14): capturedWhileAlive must be a real boolean, as
  # the second judge requires; the string "true" used to pass here and split the verdicts.
  $ok = ($null -ne $wp) -and ($alive -is [bool]) -and ($alive -eq $true) -and $ownOk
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
    } elseif (-not ($opened -is [bool])) {
      # RUNTIME-52 (second review R11'/X11): "true" as a STRING passed here because
      # "true" -ne $true is false, while the second judge rejects it. Type contract
      # must be identical in both judges: non-boolean is missing evidence.
      Add-Finding 'job_object_identity' 'INSUFFICIENT_EVIDENCE' ('opened=' + $opened + ' is not a boolean (' + $(if ($null -ne $opened) { $opened.GetType().Name } else { 'null' }) + ')')
      $problems += 'job object identity: opened flag is not a boolean'
    } elseif (($fpExp -isnot [int]) -or ($fpObs -isnot [int]) -or ([int]$fpExp -eq 0) -or ([int]$fpExp -ne [int]$fpObs) -or ($opened -ne $true)) {
      # RUNTIME-52 (review R11): a record that claims proven=true but carries a
      # zero/mismatched fingerprint or opened=false is an OBSERVED contradiction, so it
      # is FAIL in both judges (the second judge already judged it FAIL).
      Add-Finding 'job_object_identity' 'FAIL' ('proven=true contradicts opened=' + $opened + ' expected=' + $fpExp + ' observed=' + $fpObs + ' (need non-zero equal ints and opened=true)')
      $problems += 'identity fingerprint values invalid or object not opened by name'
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
  # RUNTIME-52 (second review R14): the directory must not contradict "no kill occurred".
  # kill-proof.json is written by the test driver, not by the subject, so its presence
  # is an observation the normal-close claim cannot argue with.
  $ncKillFile = Get-ChildItem -LiteralPath $CaseDir -Filter 'kill-proof.json' -File -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($ncKillFile) {
    $ncKp = Get-JsonOrNull $ncKillFile.FullName
    $ncKpDt = Test-UtcField (Get-Dv $ncKp 'killedUtc')
    Add-Finding 'normal_close_vs_kill_proof' 'FAIL' `
      ('normalClose=true claims no kill, but ' + $ncKillFile.Name + ' records Main killed at ' + $(if ($ncKpDt) { $ncKpDt.ToString('o') } else { '(unparseable)' }) +
       ' :: the normal-close branch cannot certify a case the driver actually killed')
    $problems += 'normal-close claim contradicted by the driver kill-proof file'
  } else {
    Add-Finding 'normal_close_vs_kill_proof' 'PASS' 'no kill-proof file: nothing contradicts the normal-close claim'
  }
  # RUNTIME-52 (R14): a normal close must end with Main itself reporting completion.
  # An INCOMPLETE main verdict is a subject record saying the run did not finish.
  if ($main) {
    $ncRes = Get-Dv $main 'result'
    $ncFin = Get-Dv $main 'finishedUtc'
    if (($ncRes -eq 'COMPLETE') -and ($null -ne (Test-UtcField $ncFin))) {
      Add-Finding 'normal_close_main_completed' 'PASS' ('main.result=COMPLETE finishedUtc=' + $ncFin)
    } else {
      Add-Finding 'normal_close_main_completed' 'FAIL' ('main.result=' + $ncRes + ' finishedUtc=' + $ncFin + ' :: a normal close requires Main to report completion')
      $problems += 'normal-close claim but Main did not report a completed run'
    }
  }
  # Normal close: the job must be observed EMPTY and no kill may have been used.
  # IMPORTANT: normalClose is the SUBJECT'S OWN CLAIM, so it can never be a gate that
  # switches checks off. Everything a kill-path case must prove about identity is
  # re-required here, and the claim itself must survive cross-examination against
  # the other evidence (a flipped flag used to bypass per-pid identity and the whole
  # external-lineage requirement - measured, and reported by the R50 reviewer).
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

    # Cross-examine the normalClose claim against everything else.
    $ncStage = if ($state) { Get-Dv $state 'stage' } else { $null }
    $ncMainLost = Get-Dv $wd 'mainLost'
    $ncBad = @()
    if ($ncMainLost -eq $true) { $ncBad += 'mainLost=true contradicts normalClose=true' }
    if ($ncStage -eq 'RUNNING') { $ncBad += 'state.stage=RUNNING contradicts a completed normal close' }
    $ncPerPid = Get-Dv $rec 'perPidGone'
    $ncSurvivors = @()
    if ($null -ne $ncPerPid) {
      $ncSurvivors = @(@($ncPerPid) | Where-Object { (Get-Dv $_ 'gone') -eq $false })
      if ($ncSurvivors.Count -gt 0) { $ncBad += ('perPidGone reports ' + $ncSurvivors.Count + ' survivor(s)') }
    }
    Add-Finding 'normal_close_consistency' $(if ($ncBad.Count -eq 0) { 'PASS' } else { 'FAIL' }) `
      $(if ($ncBad.Count -eq 0) { 'normalClose agrees with mainLost/stage/per-pid evidence' } else { ($ncBad -join ' | ') })
    if ($ncBad.Count -gt 0) { $problems += 'normal-close claim contradicts other evidence' }

    # A normal close still has to account for IDENTITY of every worker it claims to
    # have drained. Without this, flipping one flag erases all per-pid requirements.
    $ncWorkers = @(Get-Dv $wd 'workers')
    if ($ncWorkers.Count -eq 0 -and $state) { $ncWorkers = @(Get-Dv $state 'workers') }
    $ncIdBad = @()
    foreach ($nw in $ncWorkers) {
      if ($null -eq $nw) { continue }
      $npid = Get-Dv $nw 'pid'
      $ntr = Get-Dv $nw 'triple'
      $ntsu = Get-Dv $ntr 'startUtc'
      if ($null -eq $npid) { $ncIdBad += 'worker-without-pid'; continue }
      if ($null -eq (Test-UtcField $ntsu)) { $ncIdBad += ('pid=' + $npid + ':no-valid-startUtc') }
      if ((Get-Dv $nw 'assigned') -ne $true) { $ncIdBad += ('pid=' + $npid + ':never-assigned-to-job') }
    }
    Add-Finding 'normal_close_worker_identity' $(if ($ncIdBad.Count -eq 0) { 'PASS' } else { 'FAIL' }) `
      ('workers=' + $ncWorkers.Count + $(if ($ncIdBad.Count) { ' | ' + ($ncIdBad -join '; ') } else { ' :: every worker has pid + valid startUtc + assigned=true' }))
    if ($ncIdBad.Count -gt 0) { $problems += 'normal close: worker identity evidence incomplete' }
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
        $triplesRaw = Get-Dv $rec 'pidsBeforeTriples'; $triples = if ($null -eq $triplesRaw) { @() } else { @($triplesRaw) }
        # Every entry must be a real result: gone must be a boolean true, and the
        # per-pid results must cover exactly the pids seen before the kill.
        $badEntries = @($entries | Where-Object {
          $g = Get-Dv $_ 'gone'
          -not ($g -is [bool] -and $g -eq $true)
        })
        $entryPids = @($entries | ForEach-Object { [int](Get-Dv $_ 'pid') })
        $uncovered = @($pidsBefore | Where-Object { $entryPids -notcontains [int]$_ })
        # RUNTIME-52 (L-4): a per-pid record that no longer matches the member list is
        # an OBSERVED contradiction between two records the subject wrote, not missing
        # evidence. It used to be INSUFFICIENT_EVIDENCE here while the second judge
        # called the same input FAIL, which is exactly the divergence class TASK-03 is
        # about (case 39). Both judges now report FAIL.
        $countMismatch = ($before -eq 'NONEMPTY') -and (($entries.Count -ne $pidsBefore.Count) -or ($uncovered.Count -gt 0))

        # ---- R50-02: identity evidence is mandatory, per PID ----
        # A pid number alone is not identity. Each member must carry a parseable
        # creation time, and the per-pid result must agree with the triple captured
        # BEFORE the kill. Any single PID missing identity fails the whole case:
        # a partially identified tree cannot be distinguished from pid reuse.
        $identityBad = @()
        $tripleByPid = @{}
        foreach ($t in $triples) {
          $tp = Get-Dv $t 'pid'
          if ($null -ne $tp) { $tripleByPid[[int]$tp] = $t }
        }
        foreach ($memberPid in @($pidsBefore)) {
          $ipid = [int]$memberPid
          $tri = if ($tripleByPid.ContainsKey($ipid)) { $tripleByPid[$ipid] } else { $null }
          if ($null -eq $tri) { $identityBad += ('pid=' + $ipid + ':no-before-triple'); continue }
          $tsu = Get-Dv $tri 'startUtc'
          if ($null -eq (Test-UtcField $tsu)) { $identityBad += ('pid=' + $ipid + ':before-startUtc-invalid'); continue }
          $ent = @($entries | Where-Object { [int](Get-Dv $_ 'pid') -eq $ipid })
          if ($ent.Count -ne 1) { $identityBad += ('pid=' + $ipid + ':perPidEntries=' + $ent.Count); continue }
          $esu = Get-Dv $ent[0] 'startUtc'
          $edt = Test-UtcField $esu
          if ($null -eq $edt) { $identityBad += ('pid=' + $ipid + ':perPid-startUtc-invalid'); continue }
          if ($edt.ToString('o') -ne ([datetime](Test-UtcField $tsu)).ToString('o')) {
            $identityBad += ('pid=' + $ipid + ':startUtc-mismatch')
          }
        }

        $st = if ($entries.Count -eq 0) { 'INSUFFICIENT_EVIDENCE' }
              elseif ($identityBad.Count -gt 0) { 'FAIL' }
              elseif ($badEntries.Count -gt 0) { 'FAIL' }
              elseif ($countMismatch) { 'FAIL' }
              else { 'PASS' }
        Add-Finding 'per_pid_gone' $st ('entries=' + $entries.Count + ' pidsBefore=' + $pidsBefore.Count +
          ' notGone=' + $badEntries.Count + ' uncovered=' + $uncovered.Count +
          ' identityBad=' + $identityBad.Count + $(if ($identityBad.Count) { ' [' + ($identityBad -join '; ') + ']' } else { '' }))
        if ($st -ne 'PASS') { $problems += 'not every captured pid proven gone with valid identity' }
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

# R50-01 scope: the "Main was killed" evidence chain only applies to the KILL path.
# A normal-close case has no kill moment at all, so demanding kill-proof.json there
# would reject correct evidence. The discriminator is the watchdog's own normalClose
# flag plus the absence of a main_lost event - never an assumption.
# Defined ONCE, before any finding that branches on it.
#
# RUNTIME-52 (second review R14): normalClose is the SUBJECT'S OWN CLAIM, so it must
# not be the only discriminator. A kill that really happened leaves files the normal
# close path never produces: kill-proof.json is written by the driver, and a normal
# close writes a COMPLETE main verdict with finishedUtc. If such a file exists, the
# "no kill occurred" claim is contradicted by the directory itself, and the case is
# treated as a kill path (the strict branch) regardless of the flag.
$killProofFileForScope = Get-ChildItem -LiteralPath $CaseDir -Filter 'kill-proof.json' -File -ErrorAction SilentlyContinue | Select-Object -First 1
$killProofForScope = if ($killProofFileForScope) { Get-JsonOrNull $killProofFileForScope.FullName } else { $null }
$ncContradiction = @()
if ($killProofForScope) {
  $kpKilled = Test-UtcField (Get-Dv $killProofForScope 'killedUtc')
  if ($null -ne $kpKilled) { $ncContradiction += ('kill-proof.json records a kill at ' + $kpKilled.ToString('o')) }
}
$isKillPath = $false
if ($wd) {
  $nc = Get-Dv $wd 'normalClose'
  $ml = Get-Dv $wd 'mainLost'
  if ($nc -ne $true) { $isKillPath = $true }
  if ($ml -eq $true) { $isKillPath = $true }
  # A claimed normal close that the directory contradicts is judged as a kill path.
  if (($nc -eq $true) -and ($ncContradiction.Count -gt 0)) { $isKillPath = $true }
}
# ---------------------------------------------------------------- E7b job accounting
# R51-02 (L-3): the Job member set needs an anchor that does NOT come from JSON the
# subject produced. Windows maintains counters inside the job object; reading them
# through a handle is an independent observation. This finding consumes those
# counters and cross-checks them against the recorded PID lists.
# Rules:
#   - any failed/unreadable/truncated accounting read -> INSUFFICIENT_EVIDENCE
#     (never "0 processes" by default)
#   - before: ActiveProcesses must equal the strict list size and cover every pid
#   - after : ActiveProcesses must be exactly 0 and the list must be empty
#   - contradictions between accounting and PID lists -> FAIL
# NOTE: this proves the JOB's own state only. It says nothing about processes that
# never entered the job; see E8 for that (deliberately limited) claim.
$acctB = if ($rec) { Get-Dv $rec 'accountingBefore' } else { $null }
$acctA = if ($rec) { Get-Dv $rec 'accountingAfter' } else { $null }
$strictB = if ($rec) { Get-Dv $rec 'strictListBefore' } else { $null }
$strictA = if ($rec) { Get-Dv $rec 'strictListAfter' } else { $null }
# Injection flags are needed by several findings; resolve them ONCE, before any use.
$injNoJobCtlA = if ($wd) { Get-Dv (Get-Dv $wd 'injections') 'noJobControl' } else { $null }
$injUnreadA   = if ($wd) { Get-Dv (Get-Dv $wd 'injections') 'unreadableList' } else { $null }

if ($wd -and $mode -ne $true -and $injNoJobCtlA -ne $true -and $injUnreadA -ne $true) {
  $acctBad = @()
  if ($null -eq $acctB) { $acctBad += 'accountingBefore absent' }
  if ($null -eq $acctA) { $acctBad += 'accountingAfter absent' }
  if ($null -eq $strictB) { $acctBad += 'strictListBefore absent' }
  if ($null -eq $strictA) { $acctBad += 'strictListAfter absent' }

  if ($acctBad.Count -gt 0) {
    Add-Finding 'job_accounting' 'INSUFFICIENT_EVIDENCE' ($acctBad -join ' | ')
    $problems += 'job accounting evidence missing'
  } else {
    # Readability first: a failed read is missing evidence, not a zero count.
    $readBad = @()
    if ((Get-Dv $acctB 'ok') -ne $true) { $readBad += ('before-read-failed: ' + [string](Get-Dv $acctB 'error')) }
    if ((Get-Dv $acctA 'ok') -ne $true) { $readBad += ('after-read-failed: ' + [string](Get-Dv $acctA 'error')) }
    if ((Get-Dv $strictB 'ok') -ne $true) { $readBad += ('before-list-failed: ' + [string](Get-Dv $strictB 'error')) }
    if ((Get-Dv $strictA 'ok') -ne $true) { $readBad += ('after-list-failed: ' + [string](Get-Dv $strictA 'error')) }
    if ((Get-Dv $strictB 'complete') -ne $true) { $readBad += 'before-list-truncated' }
    if ((Get-Dv $strictA 'complete') -ne $true) { $readBad += 'after-list-truncated' }

    if ($readBad.Count -gt 0) {
      Add-Finding 'job_accounting' 'INSUFFICIENT_EVIDENCE' ($readBad -join ' | ')
      $problems += 'job accounting unreadable or PID list truncated'
    } else {
      $beforeActive = Get-Dv $acctB 'activeProcesses'
      $afterActive  = Get-Dv $acctA 'activeProcesses'
      $beforeTotal  = Get-Dv $acctB 'totalProcesses'
      $afterTotal   = Get-Dv $acctA 'totalProcesses'
      $sBp = @($strictB.pids | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
      $sAp = @($strictA.pids | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })

      $typeOk = (($beforeActive -is [int]) -or ($beforeActive -is [long])) -and
                (($afterActive -is [int]) -or ($afterActive -is [long])) -and
                (($beforeTotal -is [int]) -or ($beforeTotal -is [long])) -and
                (($afterTotal -is [int]) -or ($afterTotal -is [long]))
      if (-not $typeOk) {
        Add-Finding 'job_accounting' 'INSUFFICIENT_EVIDENCE' ('counter types wrong: active=' + $beforeActive + '/' + $afterActive + ' total=' + $beforeTotal + '/' + $afterTotal)
        $problems += 'job accounting counters of wrong type'
      } else {
        $mismatch = @()
        if ([int64]$beforeActive -ne [int64]$sBp.Count) {
          $mismatch += ('before-active(' + $beforeActive + ')!=strictList(' + $sBp.Count + ')')
        }
        if ([int64]$beforeTotal -lt [int64]$beforeActive) {
          $mismatch += ('before-total(' + $beforeTotal + ')<active(' + $beforeActive + ')')
        }
        if ([int64]$afterActive -ne 0) { $mismatch += ('after-active=' + $afterActive + ' (must be 0)') }
        if ([int64]$afterTotal -lt [int64]$beforeTotal) { $mismatch += ('after-total(' + $afterTotal + ')<before(' + $beforeTotal + ')') }
        if ($sAp.Count -ne 0) { $mismatch += ('after-strict-list-not-empty:' + ($sAp -join ',')) }

        # ---- R51-02 (L-3d): TotalProcesses needs an independent UPPER/LOWER anchor ----
        # TotalProcesses is a monotonic lifetime counter (verified on this host: it only
        # grows; TotalTerminatedProcesses stays 0). Without a bound, a subject can edit
        # before/after to any self-consistent values and erase the trace of a process
        # that left the job. Two things make that detectable:
        #   (a) the counter can never DECREASE across the samples taken during the run;
        #   (b) it must be at least the highest ActiveProcesses ever observed, because
        #       every process that was active at some point was counted.
        $samples = @($rec.accountingSamplesBefore | Where-Object { $null -ne $_ })
        if ($samples.Count -lt 2) {
          $mismatch += ('accountingSamplesBefore=' + $samples.Count + ' (need >= 2 for monotonicity)')
        } else {
          $prevTotal = $null
          $maxActive = 0
          $prevT = $null
          foreach ($sample in $samples) {
            $stOk = Get-Dv $sample 'ok'
            if ($stOk -ne $true) { $mismatch += 'a-sample-unreadable'; break }
            $stTotal = Get-Dv $sample 'totalProcesses'
            $stActive = Get-Dv $sample 'activeProcesses'
            $stTime = Test-UtcField (Get-Dv $sample 't')
            if ((($stTotal -isnot [int]) -and ($stTotal -isnot [long]))) { $mismatch += 'sample-total-type'; break }
            if ((($stActive -isnot [int]) -and ($stActive -isnot [long]))) { $mismatch += 'sample-active-type'; break }
            if ($null -ne $prevTotal -and [int64]$stTotal -lt [int64]$prevTotal) {
              $mismatch += ('sample-total-regressed:' + $prevTotal + '->' + $stTotal)
            }
            if ([int64]$stActive -gt [int64]$maxActive) { $maxActive = [int64]$stActive }
            $prevTotal = $stTotal
            if ($null -ne $prevT -and $null -ne $stTime -and $stTime -lt $prevT) {
              $mismatch += 'sample-timestamps-not-monotonic'
            }
            if ($null -ne $stTime) { $prevT = $stTime }
          }
          # The final before-sample must not undercut the series it belonged to.
          if ($null -ne $prevTotal -and [int64]$beforeTotal -lt [int64]$prevTotal) {
            $mismatch += ('final-total(' + $beforeTotal + ')<last-sample(' + $prevTotal + ')')
          }
          if ([int64]$beforeTotal -lt [int64]$maxActive) {
            $mismatch += ('total(' + $beforeTotal + ')<maxObservedActive(' + $maxActive + ')')
          }
          # Lifetime total can never be less than the current live count at the end.
          if ([int64]$afterTotal -lt [int64]$maxActive) {
            $mismatch += ('afterTotal(' + $afterTotal + ')<maxObservedActive(' + $maxActive + ')')
          }
        }

        # Accounting must agree with the ordinary (subject-reported) list too.
        $plainPids = @($rec.jobPidsBefore | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
        $notInStrict = @($plainPids | Where-Object { $sBp -notcontains $_ })
        if ($notInStrict.Count -gt 0) { $mismatch += ('jobPidsBefore-not-in-strict-list:' + ($notInStrict -join ',')) }

        # The strict list must be internally consistent too: the API reports how many it
        # was asked about and how many it returned; a mismatch means it was truncated
        # even though "complete" was claimed.
        $stAssign = Get-Dv $strictB 'assigned'
        $stReturn = Get-Dv $strictB 'returned'
        if ((($stAssign -is [int]) -or ($stAssign -is [long]))) {
          if ([int64]$stAssign -ne [int64]$sBp.Count) { $mismatch += ('strictAssigned(' + $stAssign + ')!=pids(' + $sBp.Count + ')') }
          if ((($stReturn -is [int]) -or ($stReturn -is [long])) -and ([int64]$stReturn -ne [int64]$sBp.Count)) {
            $mismatch += ('strictReturned(' + $stReturn + ')!=pids(' + $sBp.Count + ')')
          }
        }

        $detail = ('beforeActive=' + $beforeActive + ' beforeTotal=' + $beforeTotal + ' beforeStrictCount=' + $sBp.Count +
                   ' afterActive=' + $afterActive + ' afterTotal=' + $afterTotal + ' afterStrictCount=' + $sAp.Count)
        if ($mismatch.Count -gt 0) {
          Add-Finding 'job_accounting' 'FAIL' ($detail + ' | ' + ($mismatch -join '; '))
          $problems += 'job accounting contradicts the PID lists'
        } else {
          # R51-02 (L-3e): state exactly what the PASS rests on. TotalProcesses is a
          # lifetime counter with no external absolute reference, so a value inflated
          # consistently in every snapshot cannot be detected from inside one run. The
          # PASS therefore rests on ActiveProcesses reaching 0 and on agreement with
          # the strict PID list - not on the plausibility of TotalProcesses.
          Add-Finding 'job_accounting' 'PASS' ($detail +
            ' :: ActiveProcesses reached 0 and agrees with the strict PID list;' +
            ' TotalProcesses only checked for monotonicity/boundedness, its absolute value has no external anchor')
        }
      }
    }
  }
} elseif ($wd) {
  Add-Finding 'job_accounting' 'N/A' 'normal-close or injection case: accounting reclaim check not applicable'
}

# ---------------------------------------------------------------- E8 external lineage
# R50-03: the Job member list alone cannot answer "did anything escape the job?".
# It only answers "who is IN the job right now". Proving the WORKER TREE is gone
# additionally requires an observation taken from OUTSIDE the job:
#   - before the kill: the full descendant set with pid + ppid + creation time
#   - after  reclaim : the same set re-checked one by one
# Rules enforced here:
#   * missing / incomplete / non-authoritative scan  -> INSUFFICIENT_EVIDENCE
#     (never "assume disappeared")
#   * a member observed still alive                  -> FAIL
#   * external set must COVER every pid the job reported (superset-or-equal)
#   * the creator must mark the scan complete and not flag races
$extBefore = Get-JsonOrNull (Join-Path $CaseDir 'external-lineage-before-kill.json')
$extAfter  = Get-JsonOrNull (Join-Path $CaseDir 'external-lineage-after-reclaim.json')

$injNoJobCtl2 = if ($wd) { Get-Dv (Get-Dv $wd 'injections') 'noJobControl' } else { $null }
$injUnread2   = if ($wd) { Get-Dv (Get-Dv $wd 'injections') 'unreadableList' } else { $null }
$isInjection  = ($injNoJobCtl2 -eq $true) -or ($injUnread2 -eq $true)

if ($isInjection) {
  Add-Finding 'external_lineage' 'N/A' 'injection case: no reclaim performed, external lineage not required'
} elseif (-not $isKillPath) {
  # Normal close: the workers drained on their own and Main closed itself. A kill
  # timestamp is meaningless, but the TREE is still claimed to be gone - so the same
  # external question applies: could a descendant have survived? Claiming "drained"
  # is not proof of it. Requiring the lineage snapshot here too closes the last
  # self-declared bypass (a flipped normalClose used to skip this check entirely).
  $extB2 = Get-JsonOrNull (Join-Path $CaseDir 'external-lineage-before-kill.json')
  $extA2 = Get-JsonOrNull (Join-Path $CaseDir 'external-lineage-after-reclaim.json')
  if ($null -eq $extB2 -or $null -eq $extA2) {
    Add-Finding 'external_lineage' 'INSUFFICIENT_EVIDENCE' `
      'normal-close claim without an external lineage snapshot: "drained" is asserted, not proven'
    $problems += 'normal close lacks external lineage evidence'
  } else {
    $bM2 = @($extB2.members | Where-Object { $null -ne $_ })
    $aC2 = @($extA2.checks | Where-Object { $null -ne $_ })
    $alive2 = @($aC2 | Where-Object { (Get-Dv $_ 'alive') -eq $true })
    $bOk2 = (Get-Dv $extB2 'scanComplete') -eq $true
    $bAut2 = (Get-Dv $extB2 'scanAuthoritative') -eq $true
    $aOk2 = (Get-Dv $extA2 'scanComplete') -eq $true
    $bad2 = @()
    if (-not $bOk2) { $bad2 += 'before-incomplete' }
    if (-not $aOk2) { $bad2 += 'after-incomplete' }
    if (-not $bAut2) { $bad2 += 'before-not-authoritative' }
    if ($bM2.Count -eq 0) { $bad2 += 'before-empty' }
    if ($bM2.Count -ne $aC2.Count) { $bad2 += ('setChanged=' + $bM2.Count + '/' + $aC2.Count) }
    if ($alive2.Count -gt 0) {
      Add-Finding 'external_lineage' 'FAIL' ('normal-close claim but external shows survivors: ' + (@($alive2 | ForEach-Object { Get-Dv $_ 'pid' }) -join ','))
      $problems += 'normal close contradicted by surviving external members'
    } elseif ($bad2.Count -gt 0) {
      Add-Finding 'external_lineage' 'INSUFFICIENT_EVIDENCE' ('normal-close lineage gap: ' + ($bad2 -join ' | '))
      $problems += 'normal-close external lineage incomplete'
    } else {
      Add-Finding 'external_lineage' 'PASS' ('normal close corroborated externally: members=' + $bM2.Count + ' stillAlive=0')
    }
  }
} elseif ($null -eq $extBefore -or $null -eq $extAfter) {
  Add-Finding 'external_lineage' 'INSUFFICIENT_EVIDENCE' `
    ('no external lineage evidence: before=' + [bool]$extBefore + ' after=' + [bool]$extAfter +
     ' :: Job member list alone cannot prove no descendant escaped the job')
  $problems += 'external lineage evidence missing: cannot rule out escaped descendants'
} else {
  $bComplete = Get-Dv $extBefore 'scanComplete'
  $bAuthoritative = Get-Dv $extBefore 'scanAuthoritative'
  # Direct property reads: Get-Dv keeps arrays with a leading comma, and wrapping
  # that in @() collapses a single-element array into the element itself.
  $bMembers = @($extBefore.members | Where-Object { $null -ne $_ })
  $bRaces   = @($extBefore.raceWarnings | Where-Object { $null -ne $_ })
  $aComplete = Get-Dv $extAfter 'scanComplete'
  $aChecks  = @($extAfter.checks | Where-Object { $null -ne $_ })

  $extProblems = @()
  if (-not (($bComplete -is [bool]) -and $bComplete)) { $extProblems += 'before.scanComplete!=true' }
  if (-not (($aComplete -is [bool]) -and $aComplete)) { $extProblems += 'after.scanComplete!=true' }
  if (-not (($bAuthoritative -is [bool]) -and $bAuthoritative)) { $extProblems += 'before.scanAuthoritative!=true' }
  if ($bMembers.Count -eq 0) { $extProblems += 'before.members empty' }
  if ($bRaces.Count -gt 0) { $extProblems += ('raceWarnings=' + $bRaces.Count) }

  # Every job-reported member must appear in the external pre-kill set.
  $jobPids = @()
  if ($rec) { $jpRaw = Get-Dv $rec 'jobPidsBefore'; if ($null -ne $jpRaw) { $jobPids = @($jpRaw | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) } }
  $extPids = @($bMembers | ForEach-Object { [int](Get-Dv $_ 'pid') })
  $notInExt = @($jobPids | Where-Object { $extPids -notcontains [int]$_ })
  if ($jobPids.Count -gt 0 -and $notInExt.Count -gt 0) {
    $extProblems += ('jobPidsNotCoveredByExternal=' + ($notInExt -join ','))
  }

  # ---- R51-02 (L-3b): detect a SHRUNK member list ----
  # Only checking "every job pid is in the external set" lets a subject shrink its own
  # list: 5 recorded, 3 claimed, all 3 covered, the 2 dropped ones unnoticed.
  #
  # The external set is the whole Main DESCENDANT tree and legitimately contains
  # non-job processes (conhost.exe, the watchdog, helper shells), so "external member
  # not in the job list" is NOT evidence of a defect on its own.
  #
  # The reliable size anchor is the KERNEL counter: accountingBefore.activeProcesses is
  # how many processes the job actually had live. If that exceeds the number of pids
  # the subject reported, the list was shrunk - and no label can fake this, because the
  # counter is maintained by Windows inside the job object.
  $acctBForSize = if ($rec) { Get-Dv $rec 'accountingBefore' } else { $null }
  $strictBForSize = if ($rec) { Get-Dv $rec 'strictListBefore' } else { $null }
  if ($null -ne $acctBForSize -and (Get-Dv $acctBForSize 'ok') -eq $true) {
    $acctActive = Get-Dv $acctBForSize 'activeProcesses'
    if ((($acctActive -is [int]) -or ($acctActive -is [long]))) {
      if ([int64]$acctActive -gt [int64]$jobPids.Count) {
        $extProblems += ('accountingActive(' + $acctActive + ')>jobListCount(' + $jobPids.Count + ')')
      }
    }
  }
  # Same question via the strict (truncation-checked) PID list: it is read by the
  # observer itself, so its size must agree with the subject's claimed member count.
  if ($null -ne $strictBForSize -and (Get-Dv $strictBForSize 'complete') -eq $true) {
    $strictPids = @($strictBForSize.pids | Where-Object { $null -ne $_ })
    $missingFromJob = @($strictPids | ForEach-Object { [int]$_ } | Where-Object { $jobPids -notcontains $_ })
    if ($missingFromJob.Count -gt 0) {
      $extProblems += ('strictListMembersMissingFromJobList=' + ($missingFromJob -join ','))
    }
  }

  # ---- R51-02 (L-3c): cross-check identity across the two observations ----
  # A pid+startUtc pair is only meaningful if BOTH sides agree on it. Each side being
  # internally consistent is not enough: a wholly fabricated identity set passes every
  # single-sided check. Compare per-pid creation times between the job's record and
  # the external snapshot.
  $extStartByPid = @{}
  foreach ($m in $bMembers) {
    $mp = Get-Dv $m 'pid'
    $ms = Get-Dv $m 'startUtc'
    if ($null -ne $mp) { $extStartByPid[[int]$mp] = Test-UtcField $ms }
  }
  $idCrossBad = @()
  $jobTriples = @()
  if ($rec) { $jobTriples = @($rec.pidsBeforeTriples | Where-Object { $null -ne $_ }) }
  foreach ($t in $jobTriples) {
    $tp = Get-Dv $t 'pid'
    if ($null -eq $tp) { continue }
    $tid = [int]$tp
    if (-not $extStartByPid.ContainsKey($tid)) { continue }   # absence handled above
    $jobStart = Test-UtcField (Get-Dv $t 'startUtc')
    $extStart = $extStartByPid[$tid]
    if (($null -eq $jobStart) -or ($null -eq $extStart)) { $idCrossBad += ('pid=' + $tid + ':unparseable'); continue }
    if ([Math]::Abs(([datetime]$jobStart - [datetime]$extStart).TotalSeconds) -gt 2) {
      $idCrossBad += ('pid=' + $tid + ':job=' + $jobStart.ToString('o') + ' ext=' + $extStart.ToString('o'))
    }
  }
  if ($idCrossBad.Count -gt 0) {
    $extProblems += ('identityCrossMismatch=' + ($idCrossBad -join ';'))
  }

  # Every external member must have identity (pid + startUtc parseable).
  $extIdentityBad = @()
  foreach ($m in $bMembers) {
    $mpid = Get-Dv $m 'pid'
    $msu = Get-Dv $m 'startUtc'
    if ($null -eq $mpid) { $extIdentityBad += 'pid-missing'; continue }
    if ($null -eq (Test-UtcField $msu)) { $extIdentityBad += ('pid=' + $mpid + ':startUtc-invalid') }
  }
  if ($extIdentityBad.Count -gt 0) { $extProblems += ('extIdentityBad=' + ($extIdentityBad -join ';')) }

  # RUNTIME-52 (review R3): a "before the kill" snapshot cannot contain a process that
  # started after the snapshot was taken. Without this, a member added after the kill
  # could be used to shift the window / trigger a judge discrepancy.
  $scanUtc = Test-UtcField (Get-Dv $extBefore 'scanUtc')
  if ($null -ne $scanUtc) {
    $lateMembers = @()
    foreach ($m in $bMembers) {
      $msu2 = Test-UtcField (Get-Dv $m 'startUtc')
      if (($null -ne $msu2) -and ($msu2 -gt $scanUtc.AddSeconds(2))) { $lateMembers += [string](Get-Dv $m 'pid') }
    }
    if ($lateMembers.Count -gt 0) { $extProblems += ('memberStartedAfterScan=' + ($lateMembers -join ',')) }
  }

  # ---- R50-03d: self-consistency of the external set ----
  # An external scan that silently drops members is indistinguishable from one that
  # found fewer members, UNLESS the evidence is internally cross-checked:
  #   (a) the after-scan must re-check exactly the same set the before-scan found
  #       (a count mismatch means the set changed between observations), and
  #   (b) the member set must be parent-closed, EXCEPT where the parent is known to
  #       have already exited (a parent can die first and the child is re-parented;
  #       that is normal, not a hole) or where the parent is a declared boundary.
  # Neither check trusts a flag; both are recomputed from the raw member list.
  $aCount = $aChecks.Count
  if ($bMembers.Count -ne $aCount) {
    $extProblems += ('setChanged:before=' + $bMembers.Count + ':afterChecks=' + $aCount)
  }

  $boundaryPids = @()
  $bndRaw = $extBefore.externalParentPids
  if ($null -ne $bndRaw) { $boundaryPids = @($bndRaw | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) }
  # A boundary whitelist that also lists MEMBERS would let a missing interior node
  # be laundered as "boundary". Boundary and member sets must be disjoint.
  $bndOverlap = @($boundaryPids | Where-Object { $extPids -contains [int]$_ })
  if ($bndOverlap.Count -gt 0) { $extProblems += ('boundaryOverlapsMember=' + ($bndOverlap -join ',')) }
  # A boundary whitelist larger than a small constant is just a dumping ground; the
  # real tree has one boundary parent (Main's parent).
  if ($boundaryPids.Count -gt 4) { $extProblems += ('boundaryTooLarge=' + $boundaryPids.Count) }

  # Members the capture SAYS it saw must all be accounted for after the reclaim.
  # jobPidsAfterScan is the capture's own record of what it scanned; anything listed
  # there that is neither a member nor re-checked is an unaccounted process.
  $scanRecorded = @()
  $srsRaw = $extBefore.jobPidsAfterScan
  if ($null -ne $srsRaw) { $scanRecorded = @($srsRaw | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) }
  $rechkAll = @($aChecks | ForEach-Object { [int](Get-Dv $_ 'pid') })
  $unaccounted = @($scanRecorded | Where-Object { ($extPids -notcontains [int]$_) -and ($rechkAll -notcontains [int]$_) })
  if ($unaccounted.Count -gt 0) { $extProblems += ('recordedButUnaccounted=' + ($unaccounted -join ',')) }

  # Parents that the capture recorded as already gone at scan time. A member whose
  # parent is one of these is re-parented, not unaccounted for.
  $exitedParents = @()
  $exRaw = $extBefore.exitedParentPids
  if ($null -ne $exRaw) { $exitedParents = @($exRaw | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) }

  $orphans = @()
  $reparented = @()
  $selfParent = @()
  $parentOf = @{}
  foreach ($m in $bMembers) {
    $mpid = Get-Dv $m 'pid'
    $mppid = Get-Dv $m 'ppid'
    if ($null -eq $mpid) { continue }
    if ($null -ne $mppid) { $parentOf[[int]$mpid] = [int]$mppid }
    if ($null -eq $mppid) {
      # A member with no observed parent is only acceptable if it is a scan root.
      if ($boundaryPids -notcontains [int]$mpid) { $orphans += ('pid=' + $mpid + ':no-parent-and-not-root') }
      continue
    }
    # Self-parenting is impossible in a real process tree: it means the record is
    # fabricated or corrupt, so it must never pass silently.
    if ([int]$mppid -eq [int]$mpid) { $selfParent += ('pid=' + $mpid + ':self-parent') ; continue }
    if (($extPids -notcontains [int]$mppid) -and ($boundaryPids -notcontains [int]$mppid)) {
      if ($exitedParents -contains [int]$mppid) {
        $reparented += ('pid=' + $mpid + ':parent=' + $mppid + ':exited')
      } else {
        $orphans += ('pid=' + $mpid + ':parent=' + $mppid + ':absent-and-not-declared-exited')
      }
    }
  }

  # Cycle detection: walking parents must terminate. A 2+ node cycle is impossible
  # in a real process tree and indicates fabricated lineage.
  $cycles = @()
  foreach ($start in @($parentOf.Keys)) {
    $seen = New-Object 'System.Collections.Generic.HashSet[int]'
    $cur = [int]$start
    $steps = 0
    while ($parentOf.ContainsKey($cur) -and $steps -le ($parentOf.Count + 1)) {
      if (-not $seen.Add($cur)) { $cycles += ('cycle-from=' + $start + ':at=' + $cur); break }
      $cur = [int]$parentOf[$cur]
      $steps++
    }
  }
  if ($selfParent.Count -gt 0) { $extProblems += ('selfParent=' + ($selfParent -join ';')) }
  if ($cycles.Count -gt 0) { $extProblems += ('lineageCycle=' + ($cycles -join ';')) }
  if ($orphans.Count -gt 0) { $extProblems += ('lineageNotClosed=' + ($orphans -join ';')) }
  # Re-parented members are recorded but not treated as a defect; they still had to
  # pass the identity + gone checks above, which is what actually matters.
  $boundaryPids = $boundaryPids
  $reparentedCount = $reparented.Count

  # Every external member must be re-checked after reclaim; still-alive is FAIL.
  $extAlive = @()
  $checkedPids = @($aChecks | ForEach-Object { [int](Get-Dv $_ 'pid') })
  $notRechecked = @($extPids | Where-Object { $checkedPids -notcontains [int]$_ })
  foreach ($c in $aChecks) {
    if ((Get-Dv $c 'alive') -eq $true) { $extAlive += [int](Get-Dv $c 'pid') }
  }
  if ($notRechecked.Count -gt 0) { $extProblems += ('notRechecked=' + ($notRechecked -join ',')) }
  if ($extAlive.Count -gt 0) { $extProblems += ('stillAlive=' + ($extAlive -join ',')) }

  $detail = ('extBefore=' + $bMembers.Count + ' extAfterChecks=' + $aChecks.Count +
             ' jobPidsCovered=' + ($jobPids.Count - $notInExt.Count) + '/' + $jobPids.Count +
             ' extStillAlive=' + $extAlive.Count +
             ' complete=' + $bComplete + '/' + $aComplete +
             ' authoritative=' + $bAuthoritative)

  if ($extAlive.Count -gt 0) {
    Add-Finding 'external_lineage' 'FAIL' ($detail + ' :: external observation shows survivors after reclaim')
    $problems += 'external lineage observed processes still alive after reclaim'
  } elseif ($extProblems.Count -gt 0) {
    Add-Finding 'external_lineage' 'INSUFFICIENT_EVIDENCE' ($detail + ' :: ' + ($extProblems -join ' | '))
    $problems += 'external lineage evidence incomplete or non-authoritative'
  } else {
    Add-Finding 'external_lineage' 'PASS' ($detail + ' :: every observed descendant is gone; NOTHING is claimed about processes that were never observed (see report: PPID scans cannot see WMI-spawned children)')
  }
}

# ---------------------------------------------------------------- E8b descendant accounting (L-3)
# RUNTIME-52 (L-3): the job member list is the subject's own claim about who was in
# the job; the external snapshot is an observation of Main's descendant tree. A
# process observed inside the job's time window, descending from Main, that is not a
# declared helper (the watchdog itself or a conhost) and is absent from jobPidsBefore
# is an UNACCOUNTED process: the member set is then incomplete, whatever the JSON
# says about accounting counters.
# This is a heuristic - the external scan cannot label a process as "in the job" - so
# a hit is INSUFFICIENT_EVIDENCE (the accounting gap itself is the finding).
if (-not $wd) {
  Add-Finding 'l3_descendant_accounting' 'N/A' 'no watchdog verdict'
} elseif ($isInjection) {
  Add-Finding 'l3_descendant_accounting' 'N/A' 'injection case: no reclaim window'
} elseif (-not $isKillPath) {
  Add-Finding 'l3_descendant_accounting' 'N/A' 'normal close: no kill window'
} elseif ($null -eq $extBefore) {
  Add-Finding 'l3_descendant_accounting' 'INSUFFICIENT_EVIDENCE' 'no external snapshot: descendant accounting unavailable'
} else {
  $acctJobPids = @()
  if ($rec) { $acctJobPids = @($rec.jobPidsBefore | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) }
  $acctMainPid = if ($main) { Get-Dv $main 'mainPid' } else { $null }
  $acctWdPid = if ($main) { Get-Dv $main 'watchdogPid' } else { $null }
  if ($null -eq $acctWdPid -and $state) { $acctWdPid = Get-Dv $state 'watchdogPid' }
  $acctStart = $null
  if ($main) { $acctStart = Test-UtcField (Get-Dv (Get-Dv $main 'mainTriple') 'startUtc') }
  if ($null -eq $acctStart -and $state) { $acctStart = Test-UtcField (Get-Dv $state 'mainStartUtc') }
  # Review finding R3: $killProof is only assigned later in this file, so reading it
  # here silently yielded $null and disabled the "after the kill" upper bound. Read the
  # kill proof locally instead.
  $acctKp = $null
  $acctKpFile = Get-ChildItem -LiteralPath $CaseDir -Filter 'kill-proof.json' -File -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($acctKpFile) { $acctKp = Get-JsonOrNull $acctKpFile.FullName }
  $acctEnd = Test-UtcField (Get-Dv $acctKp 'killedUtc')
  $unaccounted = @()
  foreach ($m in @($extBefore.members | Where-Object { $null -ne $_ })) {
    $mp2 = Get-Dv $m 'pid'
    if ($null -eq $mp2) { continue }
    $mpid = [int]$mp2
    if (($null -ne $acctMainPid) -and ($mpid -eq [int]$acctMainPid)) { continue }
    if (($null -ne $acctWdPid) -and ($mpid -eq [int]$acctWdPid)) { continue }
    if ((Get-Dv $m 'name') -eq 'conhost.exe') { continue }
    if ($acctJobPids -contains $mpid) { continue }
    $mStart = Test-UtcField (Get-Dv $m 'startUtc')
    if ($null -eq $mStart) { continue }   # identity is handled by E8
    if (($null -ne $acctStart) -and ($mStart -lt $acctStart.AddSeconds(-5))) { continue }
    if (($null -ne $acctEnd) -and ($mStart -gt $acctEnd.AddSeconds(5))) { continue }
    $unaccounted += ('pid=' + $mpid + ' name=' + (Get-Dv $m 'name') + ' ppid=' + (Get-Dv $m 'ppid') + ' startUtc=' + $mStart.ToString('o'))
  }
  if ($unaccounted.Count -gt 0) {
    Add-Finding 'l3_descendant_accounting' 'INSUFFICIENT_EVIDENCE' `
      ('observed non-job Main descendants inside the job window are absent from jobPidsBefore: ' + ($unaccounted -join ' | ') +
       ' :: member-set completeness is not accounted for. HEURISTIC WARNING: name/ppid/startUtc and the external snapshot are subject-writable, so this check can be evaded by a subject that rewrites them; a PASS here is not proof of completeness.') 
    $problems += 'unaccounted Main descendants observed during the job window'
  } else {
    Add-Finding 'l3_descendant_accounting' 'PASS' `
      ('every non-conhost, non-watchdog descendant observed in the window is either a job member or Main; jobPids=' + $acctJobPids.Count + ' extMembers=' + @($extBefore.members).Count +
       ' :: HEURISTIC ONLY (name/ppid/startUtc/external are subject-writable; see review findings R5/R6)')
  }
}

# ---------------------------------------------------------------- E8c evidence independence (L-3)
# RUNTIME-52 (L-3): the kernel counters are real reads, but they are written into the
# SAME subject-writable JSON that holds the member list. Independence is a property of
# the channel, not of the numbers: the writer, the reader and the judged party must
# not be the same principal, and the path must not be writable by the judged party.
# None of that exists in single-account evidence, so this finding stays
# INSUFFICIENT_EVIDENCE and no amount of internal consistency can lift it to PASS.
if ($wd -and $rec -and $isKillPath -and -not $isInjection) {
  $prov = Get-Dv $rec 'evidenceProvenance'
  $provBad = @()
  # RUNTIME-52: the decisive independence fact is observed by THIS judge, not taken
  # from the JSON: the NTFS owner of the evidence versus the identity running the
  # judgment. A claimed provenance block cannot lift this - if they match, the subject
  # can rewrite every file the judge reads. (Review finding R1: the JSON owner string
  # is subject-writable, so it is no longer the basis of this decision.)
  $samePrincipal = Get-EvidenceOwnerState $CaseDir
  $subjectOwner = $null
  if ($main) { $subjectOwner = Get-Dv (Get-Dv $main 'mainTriple') 'owner' }
  if (-not $samePrincipal.readable -or [string]::IsNullOrWhiteSpace([string]$samePrincipal.owner)) {
    $provBad += 'evidence ownership could not be read: independence cannot be established (fail closed)'
  } elseif ($samePrincipal.sameAsJudge) {
    $provBad += ('judge and evidence files share the SAME owner principal (' + $samePrincipal.owner + '): every evidence file is writable by the judged party')
  } elseif ([string]::IsNullOrWhiteSpace([string]$TrustedObserverSid)) {
    # X1b: a different owner is NOT evidence of a legitimate observer. Only an operator
    # supplied trust anchor can promote this to PASS.
    $provBad += ('evidence owner (' + $samePrincipal.owner + ') differs from the judge, but no -TrustedObserverSid was supplied: a foreign-owned directory is not a trusted channel (fail closed)')
  } elseif ($samePrincipal.owner -ne $TrustedObserverSid) {
    $provBad += ('evidence owner (' + $samePrincipal.owner + ') is not the operator-trusted observer (' + $TrustedObserverSid + ')')
  }
  if (-not ($subjectOwner -is [string]) -or [string]::IsNullOrWhiteSpace([string]$subjectOwner)) {
    $provBad += 'subject principal (mainTriple.owner) missing: independence cannot be established'
  }
  if ($null -eq $prov) {
    $provBad += 'no evidenceProvenance block on the reclaim record'
  } else {
    $channel    = Get-Dv $prov 'channel'
    $writerSid  = Get-Dv $prov 'writerSid'
    $readerSid  = Get-Dv $prov 'readerSid'
    $subjectSid = Get-Dv $prov 'subjectSid'
    if (-not ($channel -is [string]) -or ($channel -notin @('kernel-live', 'os-channel'))) {
      $provBad += ('channel=' + $channel + ' (need kernel-live|os-channel)')
    }
    foreach ($pair in @(@('writerSid', $writerSid), @('readerSid', $readerSid), @('subjectSid', $subjectSid))) {
      if (-not ($pair[1] -is [string]) -or [string]::IsNullOrWhiteSpace([string]$pair[1])) { $provBad += ($pair[0] + ' missing') }
    }
    if (($writerSid -is [string]) -and ($subjectSid -is [string]) -and ($writerSid -eq $subjectSid)) {
      $provBad += 'writerSid == subjectSid: the evidence is written by the party under judgement'
    }
    if (($readerSid -is [string]) -and ($subjectSid -is [string]) -and ($readerSid -eq $subjectSid)) {
      $provBad += 'readerSid == subjectSid: the judge reads a file the subject can rewrite'
    }
    $provAcl = Get-Dv $prov 'aclIsolated'
    if ($provAcl -isnot [bool]) {
      # RUNTIME-52 (second review R13/X13): the string "true" used to pass. Strict boolean.
      $provBad += ('aclIsolated is not a boolean (' + $(if ($null -ne $provAcl) { $provAcl.GetType().Name } else { 'null' }) + ')')
    } elseif ($provAcl -ne $true) { $provBad += 'aclIsolated != true: the evidence path is writable by the subject' }
    # RUNTIME-52 (R13): aclIsolated is a CLAIM. Independently of it, the judge tests
    # whether the evidence directory is writable right now by creating and removing a
    # probe file. In the single-account deployment the judge IS the subject, so a
    # successful write proves the subject can rewrite the evidence and the claim that
    # the path is isolated is false. When the judge runs as a different (reviewer)
    # principal, a successful write means that reviewer principal can alter the
    # evidence, which also disqualifies it as a read-only channel.
    $aclProbeOk = $false
    $aclProbeErr = $null
    $probePath = Join-Path $CaseDir ('.r52-write-probe-' + [guid]::NewGuid().ToString('N'))
    try {
      [IO.File]::WriteAllText($probePath, 'probe')
      $aclProbeOk = $true
      Remove-Item -LiteralPath $probePath -Force -ErrorAction SilentlyContinue
    } catch { $aclProbeErr = $_.Exception.Message }
    if ($aclProbeOk) {
      $provBad += ('WRITE PROBE SUCCEEDED: the judge process can create files in the evidence directory, so the evidence is not a read-only isolated channel' + $(if ($samePrincipal.sameAsJudge) { ' (judge == subject account)' } else { '' }))
    }
    if ($null -eq (Test-UtcField (Get-Dv $prov 'collectedAtUtc'))) { $provBad += 'collectedAtUtc missing/unparseable' }
    $nonce = Get-Dv $prov 'nonce'
    if (-not ($nonce -is [string]) -or [string]::IsNullOrWhiteSpace([string]$nonce)) { $provBad += 'nonce missing' }
    $seq = Get-Dv $prov 'sequence'
    if (-not ((($seq -is [int]) -or ($seq -is [long]))) -or ([int64]$seq -lt 1)) { $provBad += 'sequence missing/not >= 1' }
  }
  if ($provBad.Count -gt 0) {
    Add-Finding 'l3_evidence_independence' 'INSUFFICIENT_EVIDENCE' `
      ('evidence channel independence :: ' + ($provBad -join ' | ') +
       ' :: missing preconditions: (1) an observer principal distinct from the judged subject, (2) an evidence path the subject cannot write (OS ACL isolation), (3) a nonce/sequence bound to that channel, (4) a live kernel-query channel rather than a post-run JSON audit. Copies of the same JSON in the same account/directory are NOT an independent channel.') 'independence'
    $problems += 'job membership evidence is not independent of the subject'
  } else {
    Add-Finding 'l3_evidence_independence' 'PASS' `
      ('evidence channel independence :: channel=' + $channel + ' writerSid=' + $writerSid + ' subjectSid=' + $subjectSid + ' aclIsolated=true (strict bool) nonce=' + $nonce + ' writeProbe=denied') 'independence'
  }
} elseif ($wd) {
  Add-Finding 'l3_evidence_independence' 'N/A' 'not a plain reclaim case' 'independence'
}

# ---------------------------------------------------------------- E10 state agreement
# R51-02 (L-5): a missing or empty run.state.json was previously "not checked",
# which silently turned absent evidence into no finding at all. Absent evidence is
# INSUFFICIENT_EVIDENCE - never a silent pass.
if ($null -eq $state) {
  Add-Finding 'state_reflects_outcome' 'INSUFFICIENT_EVIDENCE' 'run.state.json missing or unparseable: state machine observation unavailable'
  $problems += 'shared state missing'
} else {
  $stage = Get-Dv $state 'stage'
  $wdResult = Get-Dv $state 'watchdogResult'
  $wdFinal  = Get-Dv $state 'watchdogStageFinal'
  $stEvents = Get-CollectionState $state 'events'
  $stBad = @()
  if (-not ($wdResult -is [string]) -or [string]::IsNullOrWhiteSpace([string]$wdResult)) { $stBad += ('watchdogResult=' + $wdResult) }
  if (-not ($wdFinal -is [string]) -or [string]::IsNullOrWhiteSpace([string]$wdFinal)) { $stBad += ('watchdogStageFinal=' + $wdFinal) }
  if (-not ($stage -is [string]) -or [string]::IsNullOrWhiteSpace([string]$stage)) { $stBad += ('stage=' + $stage) }
  # An empty event log means the run left no observable trail: the terminal state
  # cannot be corroborated, so it is missing evidence rather than a clean result.
  if ($stEvents -ne 'NONEMPTY') { $stBad += ('events=' + $stEvents) }

  # The watchdog's own terminal stage must not contradict its verdict.
  if (($wdResult -is [string]) -and ($wdFinal -is [string])) {
    if ($wdResult -eq 'PASS' -and $wdFinal -ne 'RECLAIMED' -and $wdFinal -ne 'CLOSED') {
      $stBad += ('verdict=PASS but stageFinal=' + $wdFinal)
    }
    if ($wdResult -ne 'PASS' -and $wdFinal -eq 'RECLAIMED') {
      # R50 reviewer finding: stageFinal used to say RECLAIMED even when the verdict
      # was FAIL/NOT_VERIFIED, i.e. "main was lost" was recorded as "reclaimed".
      $stBad += ('stageFinal=RECLAIMED while verdict=' + $wdResult)
    }
  }

  $detail = ('state.stage=' + $stage + ' watchdogResult=' + $wdResult +
             ' watchdogStageFinal=' + $wdFinal + ' events=' + $stEvents)
  if ($stBad.Count -gt 0) {
    Add-Finding 'state_reflects_outcome' 'INSUFFICIENT_EVIDENCE' ($detail + ' | ' + ($stBad -join '; '))
    $problems += 'shared state missing required terminal fields or contradicts the verdict'
  } else {
    Add-Finding 'state_reflects_outcome' 'PASS' $detail
  }
}

# ---------------------------------------------------------------- E9 main evidence
# R50-01: "Main was alive before it was killed" must be PROVEN by the evidence, not
# assumed. Four independent facts are required, all from raw fields:
#   1. heartbeatCount is an integer >= 1        (a heartbeat actually happened)
#   2. heartbeatTimeline is a non-empty array   (per-beat record exists)
#   3. lastHeartbeatUtc parses as a timestamp
#   4. killedUtc parses AND is strictly later than lastHeartbeatUtc
# Missing kill-proof.json is fatal: without it the kill moment is unknown.

$killProof = $null
$kpFile = Get-ChildItem -LiteralPath $CaseDir -Filter 'kill-proof.json' -File -ErrorAction SilentlyContinue | Select-Object -First 1
if ($kpFile) { $killProof = Get-JsonOrNull $kpFile.FullName }

# R50-01 scope: the "Main was killed" evidence chain only applies to the KILL path.
# A normal-close case has no kill moment at all, so demanding kill-proof.json there
# would reject correct evidence. The discriminator is the watchdog's own normalClose
# flag plus the absence of a main_lost event - never an assumption.
$isKillPath = $false
if ($wd) {
  $nc = Get-Dv $wd 'normalClose'
  $ml = Get-Dv $wd 'mainLost'
  if ($nc -ne $true) { $isKillPath = $true }
  if ($ml -eq $true) { $isKillPath = $true }
}

if ($null -eq $main) {
  Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' 'main verdict file missing (expected when Main was force-killed)'
} elseif (-not $isKillPath) {
  # Normal-close path: what must hold is that Main was alive long enough to do its
  # work and then closed itself. A kill timestamp is meaningless here.
  $mpN = Get-Dv $main 'mainPid'
  $hrN = Get-Dv $main 'heartbeatCount'
  $tlN = Get-CollectionState $main 'heartbeatTimeline'
  $hbOkN = (($hrN -is [int]) -or ($hrN -is [long])) -and ([int64]$hrN -ge 1)
  $resN = Get-Dv $main 'result'
  $okN = $hbOkN -and ($tlN -eq 'NONEMPTY') -and ($resN -eq 'COMPLETE')
  Add-Finding 'main_evidence' $(if ($okN) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }) `
    ('normal-close path: mainPid=' + $mpN + ' heartbeats=' + $hrN + ' timeline=' + $tlN +
     ' mainResult=' + $resN + ' (kill-proof not required: no kill occurred)')
  if (-not $okN) { $problems += 'normal close: Main liveness or clean completion not proven' }
} else {
  $mp = Get-Dv $main 'mainPid'
  $hr = Get-Dv $main 'heartbeatCount'
  $tl = Get-Dv $main 'heartbeatTimeline'
  $lastHb = Get-Dv $main 'lastHeartbeatUtc'
  $killedRaw = if ($killProof) { Get-Dv $killProof 'killedUtc' } else { $null }
  $hbAtKill = if ($killProof) { Get-Dv $killProof 'heartbeatCountAtKill' } else { $null }

  $hbIntOk   = (($hr -is [int]) -or ($hr -is [long])) -and ([int64]$hr -ge 1)
  $tlState   = Get-CollectionState $main 'heartbeatTimeline'
  $tlOk      = ($tlState -eq 'NONEMPTY')
  $lastHbDt  = Test-UtcField $lastHb
  $killedDt  = Test-UtcField $killedRaw

  # The timeline is the per-beat record; lastHeartbeatUtc must be consistent with it.
  # Otherwise a forged lastHeartbeatUtc can make any killedUtc look "later".
  $tlTimes = @()
  $tlBeats = @($main.heartbeatTimeline | Where-Object { $null -ne $_ })
  if ($tlOk) {
    foreach ($beat in $tlBeats) {
      $bt = Test-UtcField (Get-Dv $beat 't')
      if ($null -ne $bt) { $tlTimes += $bt }
    }
  }
  $tlAllParse = ($tlOk) -and ($tlTimes.Count -eq $tlBeats.Count)
  $tlFirst = if ($tlTimes.Count -gt 0) { $tlTimes[0] } else { $null }
  $tlLast  = if ($tlTimes.Count -gt 0) { $tlTimes[$tlTimes.Count - 1] } else { $null }
  # RUNTIME-52 (L-2): STRICTLY increasing. The R51 rule used "not less than", which
  # accepted N identical timestamps and collapsed the whole liveness proof to a
  # single beat. Equal timestamps are now a FAIL, not a pass.
  $tlStrict = $true
  $tlStrictBad = @()
  for ($i = 1; $i -lt $tlTimes.Count; $i++) {
    if ($tlTimes[$i] -le $tlTimes[$i - 1]) {
      $tlStrict = $false
      $tlStrictBad += ('idx=' + $i + ':delta_ms=' + [int64](($tlTimes[$i] - $tlTimes[$i - 1]).TotalMilliseconds))
    }
  }
  # The beat ordinal must be 1..N in order: a renumbered or duplicated series is not
  # a sequence of distinct beats even if the timestamps happen to be ordered.
  $tlOrdinalOk = $true
  $tlOrdinalBad = @()
  if ($tlOk) {
    for ($i = 0; $i -lt $tlBeats.Count; $i++) {
      $bn = Get-Dv $tlBeats[$i] 'n'
      if (-not ((($bn -is [int]) -or ($bn -is [long]))) -or ([int64]$bn -ne ($i + 1))) {
        $tlOrdinalOk = $false
        $tlOrdinalBad += ('idx=' + $i + ':n=' + $bn)
      }
    }
  }

  # RUNTIME-52 (L-2): cadence. The CALLER's -HeartbeatPeriodMs is the run's actual
  # configuration and therefore wins; the evidence field is only a fallback. If the two
  # disagree materially the record contradicts the run configuration and the case is
  # FAIL, so a subject cannot lower its own bar by writing heartbeatPeriodMs. With no
  # period at all the check is INSUFFICIENT_EVIDENCE - the judge never hard-codes one.
  # (Review finding R2: evidence used to override the caller.)
  $hbPeriodRaw = Get-Dv $main 'heartbeatPeriodMs'
  $hbPeriodEvidence = [int64]0
  $hbPeriodCaller = [int64]0
  if ((($hbPeriodRaw -is [int]) -or ($hbPeriodRaw -is [long])) -and ([int64]$hbPeriodRaw -ge 50) -and ([int64]$hbPeriodRaw -le 60000)) {
    $hbPeriodEvidence = [int64]$hbPeriodRaw
  }
  if (($HeartbeatPeriodMs -ge 50) -and ($HeartbeatPeriodMs -le 60000)) { $hbPeriodCaller = [int64]$HeartbeatPeriodMs }
  $hbPeriod = [int64]0
  $hbPeriodSource = 'none'
  $hbPeriodConflict = $false
  if ($hbPeriodCaller -gt 0) {
    $hbPeriod = $hbPeriodCaller
    $hbPeriodSource = 'caller:-HeartbeatPeriodMs'
    if (($hbPeriodEvidence -gt 0) -and ([Math]::Abs($hbPeriodEvidence - $hbPeriodCaller) -gt [Math]::Max(50, $hbPeriodCaller * 0.2))) {
      $hbPeriodConflict = $true
    }
  } elseif ($hbPeriodEvidence -gt 0) {
    $hbPeriod = $hbPeriodEvidence
    $hbPeriodSource = 'evidence:heartbeatPeriodMs'
  }
  $intervalBad = @()
  if (($hbPeriod -gt 0) -and $tlStrict) {
    # Floor at half the configured period (timer jitter / Start-Sleep granularity);
    # the ceiling only rejects absurd stalls, it is not a performance assertion.
    $minGapMs = $hbPeriod * 0.5
    $maxGapMs = [Math]::Max($hbPeriod * 20, 5000)
    for ($i = 1; $i -lt $tlTimes.Count; $i++) {
      $gapMs = ($tlTimes[$i] - $tlTimes[$i - 1]).TotalMilliseconds
      if ($gapMs -lt $minGapMs) {
        $intervalBad += ('idx=' + $i + ':gap_ms=' + [int64]$gapMs + '<min=' + [int64]$minGapMs)
      } elseif ($gapMs -gt $maxGapMs) {
        $intervalBad += ('idx=' + $i + ':gap_ms=' + [int64]$gapMs + '>max=' + [int64]$maxGapMs)
      }
    }
  }

  # RUNTIME-52 (L-2): cross-check the beat record against observations that the beat
  # loop itself does not write: Main's process start time (captured while alive) and
  # the state event that announces the RUNNING stage. A beat before Main existed, or
  # before the run reached RUNNING, is a timeline contradicting the event order.
  $anchorMissing = @()
  $anchorViolation = @()
  $mainStartRaw = Get-Dv (Get-Dv $main 'mainTriple') 'startUtc'
  $mainStartDt = Test-UtcField $mainStartRaw
  if ($null -eq $mainStartDt) {
    $anchorMissing += 'mainTriple.startUtc missing/unparseable'
  } elseif ($null -ne $tlFirst) {
    if ($tlFirst -lt $mainStartDt.AddSeconds(-2)) {
      $anchorViolation += ('firstBeat(' + $tlFirst.ToString('o') + ')<mainStart(' + $mainStartDt.ToString('o') + ')')
    }
    if ($tlFirst -gt $mainStartDt.AddSeconds(300)) {
      $anchorViolation += 'firstBeat more than 300s after mainStart'
    }
  }
  $runEventDt = $null
  if ($state) {
    foreach ($ev in @($state.events)) {
      if ($null -eq $ev) { continue }
      if ((Get-Dv $ev 'kind') -eq 'running') { $runEventDt = Test-UtcField (Get-Dv $ev 't') }
    }
  }
  if (($null -ne $runEventDt) -and ($null -ne $tlFirst)) {
    if ($tlFirst -lt $runEventDt.AddMilliseconds(-50)) {
      $anchorViolation += ('firstBeat(' + $tlFirst.ToString('o') + ')<runningEvent(' + $runEventDt.ToString('o') + ')')
    }
    if ($tlFirst -gt $runEventDt.AddSeconds(60)) {
      $anchorViolation += 'firstBeat more than 60s after the running event'
    }
  }

  # The driver sampled heartbeatCountAtKill BEFORE the kill. Beat number
  # heartbeatCountAtKill must therefore already exist at kill time.
  $hbKillBad = @()
  if (($null -ne $hbAtKill) -and ((($hbAtKill -is [int]) -or ($hbAtKill -is [long]))) -and
      ($null -ne $killedDt) -and ($tlTimes.Count -gt 0)) {
    $ki = [int64]$hbAtKill - 1
    if (($ki -ge 0) -and ($ki -lt $tlTimes.Count)) {
      if ($tlTimes[$ki] -ge $killedDt) {
        $hbKillBad += ('beat[' + $hbAtKill + ']=' + $tlTimes[$ki].ToString('o') + ' not before killedUtc=' + $killedDt.ToString('o'))
      }
    }
  }

  # R51-02 (L-2): the declared heartbeat COUNT must equal the recorded beats. A count
  # larger than the timeline means beats were claimed but not evidenced; a smaller
  # count means beats were dropped from the record. Either way the liveness proof is
  # incomplete, so this is INSUFFICIENT_EVIDENCE rather than a pass.
  $hbCountMatches = $false
  if ((($hr -is [int]) -or ($hr -is [long])) -and ($tlOk)) {
    $hbCountMatches = ([int64]$hr -eq [int64]$tlBeats.Count)
  }

  # R51-02 (L-2): lastHeartbeatUtc must BE the last recorded beat (to the second),
  # not merely somewhere inside the span. Wider tolerance let a forged value slip in.
  $lastHbConsistent = $false
  if (($null -ne $lastHbDt) -and ($null -ne $tlLast)) {
    $deltaMs = [Math]::Abs(($lastHbDt - $tlLast).TotalMilliseconds)
    $lastHbConsistent = ($deltaMs -le 250)
  }
  # It must also not precede the first beat.
  $lastHbInSpan = $true
  if (($null -ne $lastHbDt) -and ($null -ne $tlFirst)) {
    if ($lastHbDt -lt $tlFirst) { $lastHbInSpan = $false }
  }
  # The kill must be plausible: not in the future, and not absurdly long after the
  # last beat. A far-future killedUtc trivially satisfies "killed > heartbeat".
  $nowUtc = (Get-Date).ToUniversalTime()
  $killPlausible = $true
  if ($null -ne $killedDt) {
    if ($killedDt -gt $nowUtc.AddSeconds(60)) { $killPlausible = $false }
    if (($null -ne $lastHbDt) -and ($killedDt -gt $lastHbDt.AddSeconds(600))) { $killPlausible = $false }
    if (($null -ne $tlFirst) -and ($killedDt -lt $tlFirst)) { $killPlausible = $false }
  }

  $orderOk   = ($null -ne $lastHbDt) -and ($null -ne $killedDt) -and ($killedDt -gt $lastHbDt)
  # The driver samples heartbeatCount BEFORE the kill and Main keeps beating
  # afterwards, so the final count is >= the sampled one. Requiring equality
  # would reject correct evidence; requiring a sane ordering does not.
  $agreeOk   = $true
  if ($null -ne $hbAtKill) {
    $agreeOk = (($hbAtKill -is [int]) -or ($hbAtKill -is [long])) -and
               ([int64]$hbAtKill -ge 1) -and ([int64]$hbAtKill -le [int64]$hr)
  }

  $parts = @(
    'mainPid=' + $mp,
    'heartbeats=' + $hr + $(if ($hbIntOk) { '' } else { '<1-or-not-int' }),
    'timeline=' + $tlState + $(if ($tlOk) { '' } else {'<bad'}),
    'strictIncrease=' + $tlStrict + $(if ($tlStrictBad.Count) { '[' + ($tlStrictBad -join ';') + ']' } else { '' }),
    'ordinals=' + $tlOrdinalOk + $(if ($tlOrdinalBad.Count) { '[' + ($tlOrdinalBad -join ';') + ']' } else { '' }),
    'periodMs=' + $hbPeriod + '(' + $hbPeriodSource + ')',
    'lastHeartbeatUtc=' + $(if ($lastHbDt) { $lastHbDt.ToString('o') } else { 'MISSING/UNPARSEABLE' }),
    'killedUtc=' + $(if ($killedDt) { $killedDt.ToString('o') } else { 'MISSING/UNPARSEABLE' }),
    'killAfterHeartbeat=' + $orderOk,
    'killProofPresent=' + [bool]$killProof,
    'heartbeatAtKillAgrees=' + $agreeOk
  )

  if (-not $hbIntOk) {
    Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' (($parts -join ' ') + ' :: heartbeatCount must be an integer >= 1')
    $problems += 'heartbeat count absent or < 1: Main liveness before kill is not proven'
  } elseif (-not $tlOk) {
    Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' (($parts -join ' ') + ' :: heartbeatTimeline must be a non-empty array')
    $problems += 'heartbeat timeline missing or empty'
  } elseif ($null -eq $lastHbDt) {
    Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' (($parts -join ' ') + ' :: lastHeartbeatUtc unparseable')
    $problems += 'lastHeartbeatUtc missing or unparseable'
  } elseif ($null -eq $killProof) {
    Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' (($parts -join ' ') + ' :: kill-proof.json missing, kill moment unknown')
    $problems += 'kill-proof.json missing: cannot prove Main was killed after its last heartbeat'
  } elseif ($null -eq $killedDt) {
    # Reaching here means kill-proof exists but carries no usable killedUtc.
    # For the injection cases the driver intentionally writes a kill-proof with a
    # real timestamp; an unparseable one means the evidence is broken, not that the
    # case is a failure.
    Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' (($parts -join ' ') + ' :: killedUtc unparseable')
    $problems += 'killedUtc missing or unparseable'
  } elseif (-not $tlAllParse) {
    Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' (($parts -join ' ') + ' :: heartbeatTimeline contains unparseable timestamps')
    $problems += 'heartbeat timeline has unparseable entries'
  } elseif (-not $tlStrict) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') +
      ' :: heartbeatTimeline is not STRICTLY increasing (equal timestamps are not distinct beats)')
    $problems += 'heartbeat timeline is not strictly increasing'
  } elseif (-not $tlOrdinalOk) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: heartbeat ordinals are not 1..N in order')
    $problems += 'heartbeat timeline ordinals are not a distinct 1..N sequence'
  } elseif (-not $hbCountMatches) {
    # R51-02 (L-2)
    Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' (($parts -join ' ') +
      ' :: heartbeatCount(' + $hr + ') != heartbeatTimeline.Count(' + $tlBeats.Count + ')')
    $problems += 'declared heartbeat count does not match the recorded beats'
  } elseif (-not $lastHbConsistent) {
    # R51-02 (L-2): must equal the LAST beat, not merely sit inside the span.
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') +
      ' :: lastHeartbeatUtc is not the last recorded beat (last=' + $(if ($tlLast) { $tlLast.ToString('o') } else { 'none' }) + ')')
    $problems += 'lastHeartbeatUtc contradicts the final timeline entry (forged or corrupted)'
  } elseif (-not $lastHbInSpan) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: lastHeartbeatUtc precedes the first recorded beat')
    $problems += 'lastHeartbeatUtc is before the timeline started'
  } elseif (-not $orderOk) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: killedUtc is NOT strictly after lastHeartbeatUtc')
    $problems += 'killedUtc not after lastHeartbeatUtc: the kill did not follow a live heartbeat'
  } elseif (-not $killPlausible) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: killedUtc is implausible (future / absurdly late / before first beat)')
    $problems += 'killedUtc is not a physically plausible kill moment'
  } elseif (-not $agreeOk) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: heartbeatCountAtKill is not a sane pre-kill sample (need 1 <= AtKill <= final)')
    $problems += 'kill-proof pre-kill heartbeat sample is out of range versus the final count'
  } elseif ($anchorMissing.Count -gt 0) {
    Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' (($parts -join ' ') + ' :: cannot anchor the timeline: ' + ($anchorMissing -join '; '))
    $problems += 'timeline has no process-start anchor'
  } elseif ($anchorViolation.Count -gt 0) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: timeline contradicts the event order: ' + ($anchorViolation -join '; '))
    $problems += 'heartbeat timeline contradicts Main start / running-event order'
  } elseif ($hbPeriodConflict) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') +
      ' :: evidence heartbeatPeriodMs (' + $hbPeriodEvidence + ') contradicts the run configuration supplied by the caller (' + $hbPeriodCaller + ')')
    $problems += 'evidence declares a heartbeat period that contradicts the run configuration'
  } elseif ($hbPeriod -eq 0) {
    # RUNTIME-52 (L-2): refusing to hard-code a cadence. Without the configured
    # period neither this judge nor any reader can say whether the intervals are sane.
    Add-Finding 'main_evidence' 'INSUFFICIENT_EVIDENCE' (($parts -join ' ') +
      ' :: configured heartbeat period unknown (no heartbeatPeriodMs in evidence, no -HeartbeatPeriodMs argument): cadence cannot be validated')
    $problems += 'heartbeat cadence cannot be validated without the configured period'
  } elseif ($intervalBad.Count -gt 0) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') +
      ' :: heartbeat intervals violate the configured cadence: ' + ($intervalBad -join '; '))
    $problems += 'heartbeat intervals are not consistent with the configured period'
  } else {
    # RUNTIME-52 (L-2): state exactly what this PASS covers and what it does not.
    Add-Finding 'main_evidence' 'PASS' (($parts -join ' ') +
      ' :: RECORD-LEVEL ONLY: the beat sequence is strictly increasing at the configured cadence, the count matches, the last beat equals lastHeartbeatUtc, and the sequence is ordered against Main start, the RUNNING event and the driver''s kill sample. It does NOT prove the beats were really emitted - Main writes this record itself (see l2_clock_independence).')
  }
}

# ---------------------------------------------------------------- E9a clock independence (L-2)
# RUNTIME-52 (L-2): a strictly increasing JSON series is a consistency property of a
# file the SUBJECT writes. It is not proof that heartbeats were emitted. That would
# require an observation taken by a DIFFERENT principal and sealed before the subject
# could rewrite it. Neither exists in single-account evidence, so this finding is
# INSUFFICIENT_EVIDENCE and can never become PASS by accident.
if ($wd -and $isKillPath -and $null -eq $main) {
  Add-Finding 'l2_clock_independence' 'INSUFFICIENT_EVIDENCE' 'no Main verdict: no beat record to cross-examine' 'independence'
} elseif ($wd -and $isKillPath) {
  $indepBad = @()
  # RUNTIME-52 (review R1 + second review X1b): ownership is filesystem-observed and the
  # gate FAILS CLOSED. Same owner => subject writable. Different owner without an
  # operator-supplied trust anchor => not demonstrably independent.
  $l2OwnerState = Get-EvidenceOwnerState $CaseDir
  if (-not $l2OwnerState.readable -or [string]::IsNullOrWhiteSpace([string]$l2OwnerState.owner)) {
    $indepBad += 'evidence ownership unreadable: independence cannot be established (fail closed)'
  } elseif ($l2OwnerState.sameAsJudge) {
    $indepBad += ('judge and evidence files share the SAME owner principal (' + $l2OwnerState.owner + '): the subject can rewrite the beat record')
  } elseif ([string]::IsNullOrWhiteSpace([string]$TrustedObserverSid)) {
    $indepBad += ('evidence owner (' + $l2OwnerState.owner + ') differs from the judge but no -TrustedObserverSid was supplied: fail closed')
  } elseif ($l2OwnerState.owner -ne $TrustedObserverSid) {
    $indepBad += ('evidence owner (' + $l2OwnerState.owner + ') is not the operator-trusted observer (' + $TrustedObserverSid + ')')
  }
  $hi = Get-Dv $main 'heartbeatIndependence'
  if ($null -eq $hi) {
    $indepBad += 'no heartbeatIndependence block: no observer outside Main ever sampled the beat counter'
  } else {
    $obsPid  = Get-Dv $hi 'observerPid'
    $obsSid  = Get-Dv $hi 'observerSid'
    $subjSid = Get-Dv $hi 'subjectSid'
    $mainPidForObserver = Get-Dv $main 'mainPid'
    if (-not ((($obsPid -is [int]) -or ($obsPid -is [long])))) { $indepBad += 'observerPid missing/not an integer' }
    elseif ($null -ne $mainPidForObserver -and [int64]$obsPid -eq [int64]$mainPidForObserver) { $indepBad += 'observerPid == mainPid (Main observed itself)' }
    if (-not ($obsSid -is [string]) -or [string]::IsNullOrWhiteSpace([string]$obsSid)) { $indepBad += 'observerSid missing' }
    if (-not ($subjSid -is [string]) -or [string]::IsNullOrWhiteSpace([string]$subjSid)) { $indepBad += 'subjectSid missing' }
    if (($obsSid -is [string]) -and ($subjSid -is [string]) -and -not [string]::IsNullOrWhiteSpace([string]$obsSid) -and ($obsSid -eq $subjSid)) {
      $indepBad += ('observerSid == subjectSid (' + $subjSid + '): the same principal can rewrite the observation')
    }
    if ((Get-Dv $hi 'sealed') -ne $true) { $indepBad += 'sealed != true: the observer record is not tamper-evident' }
    $samples = @($hi.samples | Where-Object { $null -ne $_ })
    if ($samples.Count -lt 3) { $indepBad += ('observer samples=' + $samples.Count + ' (need >= 3)') }
    $prevU = $null; $prevM = $null; $prevC = $null; $firstU = $null; $firstM = $null
    foreach ($s in $samples) {
      $su = Test-UtcField (Get-Dv $s 'utc')
      $sm = Get-Dv $s 'monoMs'
      $sc = Get-Dv $s 'count'
      if ($null -eq $su) { $indepBad += 'an observer sample has an unparseable utc'; break }
      if (-not ((($sm -is [int]) -or ($sm -is [long])))) { $indepBad += 'an observer sample has no monoMs'; break }
      if (-not ((($sc -is [int]) -or ($sc -is [long])))) { $indepBad += 'an observer sample has no count'; break }
      if ($null -ne $prevU -and $su -le $prevU) { $indepBad += 'observer sample utc is not strictly increasing'; break }
      if ($null -ne $prevM -and [int64]$sm -le [int64]$prevM) { $indepBad += 'observer sample monoMs is not strictly increasing'; break }
      if ($null -ne $prevC -and [int64]$sc -lt [int64]$prevC) { $indepBad += 'observer sample count decreased'; break }
      if ($null -eq $firstU) { $firstU = $su; $firstM = [int64]$sm }
      $prevU = $su; $prevM = [int64]$sm; $prevC = [int64]$sc
    }
    if ($samples.Count -ge 2 -and $null -ne $firstU -and $null -ne $prevU) {
      $wallMs = ($prevU - $firstU).TotalMilliseconds
      $monoMs = $prevM - $firstM
      if ([Math]::Abs($wallMs - $monoMs) -gt [Math]::Max(1000, [Math]::Abs($wallMs) * 0.05)) {
        $indepBad += ('observer wall delta (' + [int64]$wallMs + 'ms) and monotonic delta (' + [int64]$monoMs + 'ms) disagree: clock rollback or forged series')
      }
    }
    if (($null -ne $prevU) -and ($null -ne $killedDt) -and ($prevU -gt $killedDt)) {
      $indepBad += 'last observer sample is after the kill: it cannot have observed the pre-kill state'
    }
    $finalHb = Get-Dv $main 'heartbeatCount'
    if (($null -ne $prevC) -and ((($finalHb -is [int]) -or ($finalHb -is [long]))) -and ($prevC -gt [int64]$finalHb)) {
      $indepBad += ('last observed count (' + $prevC + ') exceeds the final heartbeatCount (' + $finalHb + ')')
    }
  }
  # Monotonic-clock material inside the beat record itself (wall clock alone cannot
  # distinguish a clock rollback from a fabricated series).
  $monoBad = @()
  if ($tlTimes.Count -lt 1) {
    $monoBad += 'no timeline to check'
  } else {
    $prevMono = $null
    for ($mi = 0; $mi -lt $tlBeats.Count; $mi++) {
      $mm = Get-Dv $tlBeats[$mi] 'monoMs'
      if (-not ((($mm -is [int]) -or ($mm -is [long])))) { $monoBad += ('beat idx=' + $mi + ' has no monoMs'); break }
      if ($null -ne $prevMono -and [int64]$mm -le [int64]$prevMono) { $monoBad += 'beat monoMs is not strictly increasing'; break }
      $prevMono = [int64]$mm
    }
    if ($monoBad.Count -eq 0 -and $tlBeats.Count -ge 2 -and $tlTimes.Count -ge 2) {
      $wallSpan = ($tlTimes[$tlTimes.Count - 1] - $tlTimes[0]).TotalMilliseconds
      $monoSpan = [int64](Get-Dv $tlBeats[$tlBeats.Count - 1] 'monoMs') - [int64](Get-Dv $tlBeats[0] 'monoMs')
      if ([Math]::Abs($wallSpan - $monoSpan) -gt [Math]::Max(1000, [Math]::Abs($wallSpan) * 0.05)) {
        $monoBad += ('beat wall span (' + [int64]$wallSpan + 'ms) and monotonic span (' + [int64]$monoSpan + 'ms) disagree')
      }
    }
  }
  $indepBad += $monoBad
  $indepDetail = 'clock/observer independence'
  if ($indepBad.Count -gt 0) {
    Add-Finding 'l2_clock_independence' 'INSUFFICIENT_EVIDENCE' ($indepDetail + ' :: ' + ($indepBad -join ' | ') +
      ' :: missing preconditions: (1) an observer process outside Main, (2) a distinct principal (SID) for that observer, (3) a sealed append-only observation record, (4) per-beat monotonic timestamps. Without them a strictly increasing record is consistency, not proof of emission.') 'independence'
    $problems += 'heartbeat record has no independent clock/observer: emission is not proven'
  } else {
    Add-Finding 'l2_clock_independence' 'PASS' ($indepDetail + ' :: distinct observer principal, >=3 sealed samples, monotonic clock agreement') 'independence'
  }
} elseif ($wd) {
  # RUNTIME-52 (second review R14): the normal-close path used to emit NO independence
  # finding, so its claim verdict collapsed onto the structural verdict and a flipped
  # normalClose flag produced claim PASS with no independent channel at all. The claim
  # layer must be fail-closed on every path: "Main finished by itself" is still a
  # statement written by the subject.
  $ncOwn = Get-EvidenceOwnerState $CaseDir
  $ncWhy = @()
  if (-not $ncOwn.readable -or [string]::IsNullOrWhiteSpace([string]$ncOwn.owner)) { $ncWhy += 'evidence ownership unreadable (fail closed)' }
  elseif ($ncOwn.sameAsJudge) { $ncWhy += ('judge and evidence files share the SAME owner principal (' + $ncOwn.owner + ')') }
  elseif ([string]::IsNullOrWhiteSpace([string]$TrustedObserverSid)) { $ncWhy += 'no -TrustedObserverSid: no operator-trusted observer for this run' }
  elseif ($ncOwn.owner -ne $TrustedObserverSid) { $ncWhy += ('evidence owner (' + $ncOwn.owner + ') is not the operator-trusted observer') }
  $ncHi = Get-Dv $main 'heartbeatIndependence'
  if ($null -eq $ncHi) { $ncWhy += 'no heartbeatIndependence block on the normal-close path' }
  if ($ncWhy.Count -gt 0) {
    Add-Finding 'l2_clock_independence' 'INSUFFICIENT_EVIDENCE' ('normal-close path :: ' + ($ncWhy -join ' | ') + ' :: a self-reported completion is not an independently observed one') 'independence'
    $problems += 'normal-close: completion is self-reported, not independently observed'
  } else {
    Add-Finding 'l2_clock_independence' 'PASS' 'normal-close path :: operator-trusted observer with sealed samples' 'independence'
  }
}

# ---------------------------------------------------------------- E9b main-side anchor
# R51-02 (L-4): the two judges used to disagree on this: one ignored mainJobMembership
# entirely (attack A24, emptying it changed nothing), the other failed on an empty
# block. Unified rule, applied in BOTH judges:
#   - kill path: Main's own job-membership record is a REQUIRED anchor. Missing,
#     empty, or disagreeing with the watchdog's member set => INSUFFICIENT_EVIDENCE
#     (it is the only cross-process corroboration of the member list).
#   - normal-close / injection: not applicable.
if ($wd -and $null -ne $main -and $isKillPath) {
  $mj = $null
  if ($main.PSObject.Properties['mainJobMembership']) { $mj = $main.mainJobMembership }
  $mjEntries = if ($null -eq $mj) { @() } else { @($mj | Where-Object { $null -ne $_ }) }
  if ($mjEntries.Count -eq 0) {
    Add-Finding 'main_membership_anchor' 'INSUFFICIENT_EVIDENCE' 'mainJobMembership missing or empty on the kill path: member list has no cross-process anchor'
    $problems += 'Main-side membership anchor missing'
  } else {
    $mjPids = @()
    foreach ($e in $mjEntries) {
      $jp = $e.jobPids
      if ($null -eq $jp) { continue }
      foreach ($p in @($jp)) { if ($null -ne $p) { $mjPids += [int]$p } }
    }
    $mjPids = @($mjPids | Sort-Object -Unique)
    # RUNTIME-52 (L-4): the anchor must also ASSERT job membership. A record that
    # lists the pids but says workerInJob=false contradicts itself, so it cannot serve
    # as a cross-process anchor (the recheck judge applies the same rule).
    $mjHasInJob = @($mjEntries | Where-Object { (Get-Dv $_ 'workerInJob') -eq $true }).Count -gt 0
    $wdPids = @()
    if ($rec) { $wdPids = @($rec.jobPidsBefore | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) }
    $onlyWd = @($wdPids | Where-Object { $mjPids -notcontains $_ })
    $onlyMj = @($mjPids | Where-Object { $wdPids -notcontains $_ })
    if ($mjPids.Count -eq 0) {
      Add-Finding 'main_membership_anchor' 'INSUFFICIENT_EVIDENCE' 'mainJobMembership carries no pids'
      $problems += 'Main-side membership anchor has no pids'
    } elseif (-not $mjHasInJob) {
      Add-Finding 'main_membership_anchor' 'INSUFFICIENT_EVIDENCE' `
        ('mainJobMembership lists ' + $mjPids.Count + ' pids but no entry records workerInJob=true: the anchor contradicts itself')
      $problems += 'Main-side membership anchor does not assert job membership'
    } elseif ($onlyWd.Count -gt 0 -or $onlyMj.Count -gt 0) {
      # The two processes observed the same job at slightly different times, so a
      # late-exiting member can legitimately appear in one list only. Disagreement
      # beyond that (wd pids NOT in Main's record at all) means the recording is not
      # trustworthy, so it cannot serve as an anchor.
      Add-Finding 'main_membership_anchor' 'INSUFFICIENT_EVIDENCE' `
        ('mainSide=' + ($mjPids -join ',') + ' watchdog=' + ($wdPids -join ',') +
         ' onlyWatchdog=' + ($onlyWd -join ',') + ' onlyMain=' + ($onlyMj -join ','))
      $problems += 'watchdog and Main disagree on the job member set'
    } else {
      Add-Finding 'main_membership_anchor' 'PASS' ('both sides record the same ' + $mjPids.Count + ' pids: ' + ($mjPids -join ','))
    }
  }
} elseif ($wd) {
  Add-Finding 'main_membership_anchor' 'N/A' 'not a kill-path case or Main verdict absent'
}

# ---------------------------------------------------------------- overall
# RUNTIME-52: two aggregates, deliberately kept apart.
#   structuralVerdict = the RECORD's internal consistency (is the JSON coherent and
#                       cross-checked against other observations?)
#   verdict           = the CLAIM (can this evidence actually prove the property?),
#                       which also requires evidence independence (scope=independence).
# A structural PASS is never a proof of authenticity; this is why the split exists.
function Get-AggregateVerdict {
  param($Map)
  $vals = @($Map.Keys | ForEach-Object { $Map[$_].verdict })
  if ($vals -contains 'LOST') { return 'LOST' }
  elseif ($vals -contains 'FAIL') { return 'FAIL' }
  elseif ($vals -contains 'NOT_VERIFIED') { return 'NOT_VERIFIED' }
  elseif ($vals -contains 'INSUFFICIENT_EVIDENCE') { return 'INSUFFICIENT_EVIDENCE' }
  else { return 'PASS' }
}
$overall = Get-AggregateVerdict $findings
$structuralFindings = [ordered]@{}
foreach ($k in $findings.Keys) {
  if ($findings[$k].scope -ne 'independence') { $structuralFindings[$k] = $findings[$k] }
}
$structuralVerdict = Get-AggregateVerdict $structuralFindings

$report = [ordered]@{
  check     = 'RUNTIME-49 watchdog evidence verification (rev3, RUNTIME-52)'
  case      = $caseName
  stampUtc  = (Get-Date).ToUniversalTime().ToString('o')
  heartbeatPeriodMs = $HeartbeatPeriodMs
  evidence  = [ordered]@{
    watchdogVerdict = if ($wdFile) { $wdFile.Name } else { $null }
    mainVerdict     = if ($mainFile) { $mainFile.Name } else { $null }
    stateFile       = if ($stateFile) { $stateFile.Name } else { $null }
  }
  findings  = $findings
  problems  = $problems
  structuralVerdict = $structuralVerdict
  verdict   = $overall
}

$outPath = Join-Path $ResultDir ('verify-' + $caseName + '.json')
[IO.File]::WriteAllText($outPath, ($report | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))

Write-Output ('VERIFY_CASE=' + $caseName)
foreach ($k in $findings.Keys) {
  Write-Output ('  [' + $findings[$k].verdict + '] (' + $findings[$k].scope + ') ' + $k + ' :: ' + $findings[$k].reason)
}
Write-Output ('VERIFY_STRUCTURAL_VERDICT=' + $structuralVerdict)
Write-Output ('VERIFY_VERDICT=' + $overall)
Write-Output ('evidence=' + $outPath)

switch ($overall) {
  'PASS' { exit 0 }
  'NOT_VERIFIED' { exit 5 }
  'INSUFFICIENT_EVIDENCE' { exit 6 }
  'LOST' { exit 7 }
  default { exit 4 }
}
