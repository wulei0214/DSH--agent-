#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-49 independent verifier for watchdog evidence.

.DESCRIPTION
  This program does NOT trust the watchdog's own verdict. It re-reads the raw
  evidence (watchdog verdict JSON, main verdict JSON, shared state) and re-judges
  it with the same strict helper semantics used by the A0 judge library.

  It answers only: "does this evidence prove the required property?"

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
  Add-Finding 'watchdog_not_in_job' $st ('selfInJob=' + $selfInJob)
  if ($st -ne 'PASS') { $problems += 'watchdog job membership not proven false' }
}

# ---------------------------------------------------------------- E4 job ownership
if ($wd) {
  $owned = Get-Dv $wd 'jobOwned'
  $inj = Get-Dv $wd 'injections'
  $injNoJob = Get-Dv $inj 'noJobControl'
  if ($injNoJob -eq $true) {
    Add-Finding 'job_owned' 'INJECTED' 'inject-no-job-control case: ownership intentionally absent'
  } else {
    $st = if ($owned -is [bool]) { if ($owned) { 'PASS' } else { 'FAIL' } } else { 'INSUFFICIENT_EVIDENCE' }
    Add-Finding 'job_owned' $st ('jobOwned=' + $owned)
    if ($st -ne 'PASS') { $problems += 'job not owned by the watchdog' }
  }
}

# ---------------------------------------------------------------- E5 reclaim conditions
$mode = if ($wd) { Get-Dv $wd 'normalClose' } else { $null }
$mainLost = if ($wd) { Get-Dv $wd 'mainLost' } else { $null }
$rec = if ($wd) { Get-Dv $wd 'reclaim' } else { $null }

if ($wd -and $mode -eq $true) {
  # Normal close: no kill may have been used.
  if ($null -eq $rec) {
    Add-Finding 'reclaim_evidence' 'INSUFFICIENT_EVIDENCE' 'normal close without reclaim block'
    $problems += 'normal close missing reclaim block'
  } else {
    $term = Get-Dv $rec 'terminateJobOk'
    $afterState = Get-CollectionState $rec 'jobPidsAfter'
    $listOk = Get-Dv $rec 'jobPidListOk'
    $ok = ($term -eq $false) -and ($afterState -eq 'EMPTY') -and ($listOk -eq $true)
    Add-Finding 'normal_close_no_kill' $(if ($ok) { 'PASS' } else { 'FAIL' }) `
      ('terminateJobOk=' + $term + ' jobPidsAfter=' + $afterState + ' jobPidListOk=' + $listOk)
    if (-not $ok) { $problems += 'normal close did not prove a kill-free shutdown' }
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
    $perPid  = Get-Dv $rec 'perPidGone'

    if ($listOk -eq $false) {
      Add-Finding 'reclaim_authoritative' 'NOT_VERIFIED' 'job PID list could not be read'
      $problems += 'job pid list unreadable'
    } else {
      $checks = @{
        terminateJobOk   = ($term -eq $true)
        jobPidsBefore    = ($before -eq 'NONEMPTY')
        jobPidsAfter     = ($after -eq 'EMPTY')
        pidsStillAlive   = ($alive -eq 'EMPTY')
      }
      $bad = @($checks.Keys | Where-Object { -not $checks[$_] })
      Add-Finding 'reclaim_conditions' $(if ($bad.Count -eq 0) { 'PASS' } else { 'FAIL' }) `
        ('before=' + $before + ' after=' + $after + ' alive=' + $alive + ' terminate=' + $term + ' failed=' + ($bad -join ','))
      if ($bad.Count -gt 0) { $problems += ('reclaim conditions failed: ' + ($bad -join ',')) }

      if ($null -eq $perPid) {
        Add-Finding 'per_pid_gone' 'INSUFFICIENT_EVIDENCE' 'perPidGone not recorded'
        $problems += 'per-pid confirmation missing'
      } else {
        $entries = @($perPid)
        $stillUp = @($entries | Where-Object { (Get-Dv $_ 'aliveAfterReclaim') -ne $false })
        $emptyEvidence = ($entries.Count -eq 0) -and ($before -eq 'NONEMPTY')
        $st = if ($emptyEvidence) { 'INSUFFICIENT_EVIDENCE' } elseif ($stillUp.Count -gt 0) { 'FAIL' } else { 'PASS' }
        Add-Finding 'per_pid_gone' $st ('entries=' + $entries.Count + ' stillAlive=' + $stillUp.Count)
        if ($st -ne 'PASS') { $problems += 'not every captured pid proven gone' }
      }
    }
  }
}

# ---------------------------------------------------------------- E6 state agreement
if ($state) {
  $stage = Get-Dv $state 'stage'
  $wdResult = Get-Dv $state 'watchdogResult'
  $wdFinal  = Get-Dv $state 'watchdogStageFinal'
  $agree = ($null -ne $wdResult)
  Add-Finding 'state_reflects_outcome' $(if ($agree) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }) `
    ('state.stage=' + $stage + ' watchdogResult=' + $wdResult + ' watchdogStageFinal=' + $wdFinal)
  if (-not $agree) { $problems += 'shared state does not reflect the watchdog outcome' }
}

# ---------------------------------------------------------------- E7 main evidence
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
if ($findings['watchdog_verdict_present'].verdict -eq 'LOST') {
  $overall = 'LOST'
} elseif (@($findings.Keys | Where-Object { $findings[$_].verdict -eq 'FAIL' }).Count -gt 0) {
  $overall = 'FAIL'
} elseif (@($findings.Keys | Where-Object { $findings[$_].verdict -eq 'NOT_VERIFIED' }).Count -gt 0) {
  $overall = 'NOT_VERIFIED'
} elseif (@($findings.Keys | Where-Object { $findings[$_].verdict -eq 'INSUFFICIENT_EVIDENCE' }).Count -gt 0) {
  $overall = 'INSUFFICIENT_EVIDENCE'
} else {
  $overall = 'PASS'
}

$report = [ordered]@{
  check     = 'RUNTIME-49 watchdog evidence verification'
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

switch ($overall) {
  'PASS' { exit 0 }
  'NOT_VERIFIED' { exit 5 }
  'INSUFFICIENT_EVIDENCE' { exit 6 }
  'LOST' { exit 7 }
  default { exit 4 }
}
