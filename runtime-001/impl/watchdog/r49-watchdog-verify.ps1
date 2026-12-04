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
              elseif ($countMismatch) { 'INSUFFICIENT_EVIDENCE' }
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
$isKillPath = $false
if ($wd) {
  $nc = Get-Dv $wd 'normalClose'
  $ml = Get-Dv $wd 'mainLost'
  if ($nc -ne $true) { $isKillPath = $true }
  if ($ml -eq $true) { $isKillPath = $true }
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

  # Every external member must have identity (pid + startUtc parseable).
  $extIdentityBad = @()
  foreach ($m in $bMembers) {
    $mpid = Get-Dv $m 'pid'
    $msu = Get-Dv $m 'startUtc'
    if ($null -eq $mpid) { $extIdentityBad += 'pid-missing'; continue }
    if ($null -eq (Test-UtcField $msu)) { $extIdentityBad += ('pid=' + $mpid + ':startUtc-invalid') }
  }
  if ($extIdentityBad.Count -gt 0) { $extProblems += ('extIdentityBad=' + ($extIdentityBad -join ';')) }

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
    Add-Finding 'external_lineage' 'PASS' ($detail + ' :: every observed descendant is gone and none escaped coverage')
  }
}

# ---------------------------------------------------------------- E10 state agreement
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
  $tlMono  = $true
  for ($i = 1; $i -lt $tlTimes.Count; $i++) {
    if ($tlTimes[$i] -lt $tlTimes[$i - 1]) { $tlMono = $false; break }
  }
  # lastHeartbeatUtc must sit at or after the last recorded beat and not precede
  # the first one. A value outside the timeline's span is forged.
  $lastHbConsistent = $true
  if (($null -ne $lastHbDt) -and ($null -ne $tlFirst) -and ($null -ne $tlLast)) {
    if ($lastHbDt -lt $tlFirst) { $lastHbConsistent = $false }
    if ($lastHbDt -gt $tlLast.AddSeconds(5)) { $lastHbConsistent = $false }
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
  } elseif (-not $tlMono) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: heartbeatTimeline is not chronological')
    $problems += 'heartbeat timeline goes backwards'
  } elseif (-not $lastHbConsistent) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: lastHeartbeatUtc is inconsistent with the heartbeat timeline span')
    $problems += 'lastHeartbeatUtc contradicts the recorded timeline (forged or corrupted)'
  } elseif (-not $orderOk) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: killedUtc is NOT strictly after lastHeartbeatUtc')
    $problems += 'killedUtc not after lastHeartbeatUtc: the kill did not follow a live heartbeat'
  } elseif (-not $killPlausible) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: killedUtc is implausible (future / absurdly late / before first beat)')
    $problems += 'killedUtc is not a physically plausible kill moment'
  } elseif (-not $agreeOk) {
    Add-Finding 'main_evidence' 'FAIL' (($parts -join ' ') + ' :: heartbeatCountAtKill is not a sane pre-kill sample (need 1 <= AtKill <= final)')
    $problems += 'kill-proof pre-kill heartbeat sample is out of range versus the final count'
  } else {
    Add-Finding 'main_evidence' 'PASS' ($parts -join ' ')
  }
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
