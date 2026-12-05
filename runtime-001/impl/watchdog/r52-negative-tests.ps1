#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-52 attack/negative suite for the WD-02 judges.

.DESCRIPTION
  Each case copies a real known-good evidence set and breaks exactly one thing; the
  two judges then re-judge the sabotaged copy. A case is "rejected" when neither
  judge certifies the broken record.

  RUNTIME-52 adds a second verdict layer to both judges:
    structuralVerdict : is the RECORD internally consistent and cross-checked
                        against observations the subject does not write?
    verdict           : can the evidence PROVE the claim? This additionally needs
                        evidence independence (a different principal / channel).

  Attacks a subject can only commit by rewriting its own record are expected to pass
  STRUCTURALLY and to stay INSUFFICIENT_EVIDENCE at claim level. That is the
  documented capability boundary, not a certification.

  The 38 R50/R51 cases (N01..N37 plus the N34 known limitation) are reproduced
  verbatim from r50-negative-tests.ps1: only the harness around them changed.

  The configured heartbeat period is a property of the RUN, not of the judge, so the
  caller supplies it with -HeartbeatPeriodMs (the WD-02 driver's -HeartbeatMs). When
  a judge does not declare that parameter (the pre-fix code), the argument is omitted.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$VerifyScript,
  [Parameter(Mandatory = $true)][string]$RecheckScript,
  [string]$EvidenceRoot,
  [string]$Label = 'judges',
  [string]$OutFile,
  [int]$HeartbeatPeriodMs = 300
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $EvidenceRoot) { $EvidenceRoot = Join-Path $repoRoot 'evidence\a0-r49' }
$scratchRoot = Join-Path $env:TEMP ('r52-neg-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $scratchRoot | Out-Null

# Pick the newest WD-02 evidence set that still has all core files.
$source = $null
foreach ($d in (Get-ChildItem $EvidenceRoot -Directory | Where-Object { $_.Name -like '*-WD-02-main-killed' } | Sort-Object Name -Descending)) {
  $need = @('run.state.json', 'run.state.main-verdict.json', 'run.state.watchdog-verdict.json', 'kill-proof.json')
  $have = @(Get-ChildItem $d.FullName -File | ForEach-Object { $_.Name })
  if (($need | Where-Object { $have -notcontains $_ }).Count -eq 0) { $source = $d.FullName; break }
}
if (-not $source) { throw 'no complete WD-02 evidence set found' }
Write-Output ('BASE_EVIDENCE=' + (Split-Path $source -Leaf))

$psExe = (Get-Command powershell.exe).Source
$results = @()

function Test-JudgeSupportsPeriod {
  param([string]$Path)
  $raw = Get-Content -LiteralPath $Path -Raw
  return ($raw -match 'HeartbeatPeriodMs')
}
$script:passPeriod = (Test-JudgeSupportsPeriod $VerifyScript) -and (Test-JudgeSupportsPeriod $RecheckScript)

function New-Case {
  param([string]$Name)
  $dir = Join-Path $scratchRoot $Name
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  Copy-Item (Join-Path $source '*') $dir -Force
  # Remove any stale judge output so the judge must re-judge.
  Get-ChildItem $dir -Filter 'verify-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
  return $dir
}

function Read-J { param([string]$P) Get-Content -LiteralPath $P -Raw | ConvertFrom-Json }
function Write-J {
  param([string]$P, $O)
  [IO.File]::WriteAllText($P, ($O | ConvertTo-Json -Depth 14), (New-Object System.Text.UTF8Encoding($false)))
}

function Get-OutField {
  param([string]$Text, [string]$Name)
  $m = [regex]::Match($Text, '(?m)^' + [regex]::Escape($Name) + '=(.+?)\s*$')
  if ($m.Success) { return $m.Groups[1].Value.Trim() }
  return $null
}

function Invoke-BothJudges {
  param([string]$Dir, [switch]$OmitPeriod)
  $usePeriod = $script:passPeriod -and (-not $OmitPeriod)
  $vArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $VerifyScript, '-CaseDir', $Dir, '-ResultDir', $Dir)
  if ($usePeriod) { $vArgs += @('-HeartbeatPeriodMs', [string]$HeartbeatPeriodMs) }
  $vOut = (& $psExe @vArgs 2>&1 | Out-String)
  $rArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $RecheckScript, '-CaseDir', $Dir)
  if ($usePeriod) { $rArgs += @('-HeartbeatPeriodMs', [string]$HeartbeatPeriodMs) }
  $rOut = (& $psExe @rArgs 2>&1 | Out-String)

  $vClaim = Get-OutField $vOut 'VERIFY_VERDICT'
  if (-not $vClaim) { $vClaim = 'MISSING' }
  $vStruct = Get-OutField $vOut 'VERIFY_STRUCTURAL_VERDICT'
  if (-not $vStruct) { $vStruct = $vClaim }   # pre-fix judges have no split
  $rClaim = Get-OutField $rOut 'RECHECK_VERDICT'
  if (-not $rClaim) { $rClaim = 'MISSING' }
  $rStruct = Get-OutField $rOut 'RECHECK_STRUCTURAL_VERDICT'
  if (-not $rStruct) { $rStruct = $rClaim }
  return [pscustomobject]@{
    verify           = $vClaim
    recheck          = $rClaim
    verifyStructural = $vStruct
    recheckStructural = $rStruct
    verifyClaim      = $vClaim
    recheckClaim     = $rClaim
    verifyExit       = $LASTEXITCODE
    periodSupplied   = $usePeriod
  }
}

function Get-Fam {
  param($v)
  switch ($v) {
    'PASS' { return 'PASS' }
    'LOST' { return 'LOST' }
    'FAIL' { return 'FAIL' }
    'NOT_VERIFIED' { return 'NOT_VERIFIED' }
    'INSUFFICIENT_EVIDENCE' { return 'INSUFFICIENT' }
    default { return 'OTHER' }
  }
}

function Add-Result {
  param([string]$Id, [string]$Desc, [string]$Expect = 'reject', $Judge, [switch]$KnownLimitation)
  $sv = Get-Fam $Judge.verifyStructural
  $rv = Get-Fam $Judge.recheckStructural
  $cv = Get-Fam $Judge.verifyClaim
  $cr = Get-Fam $Judge.recheckClaim
  $structuralRejected  = ($sv -ne 'PASS') -and ($rv -ne 'PASS')
  $structuralDoublePass = ($sv -eq 'PASS') -and ($rv -eq 'PASS')
  $claimDoublePass      = ($cv -eq 'PASS') -and ($cr -eq 'PASS')
  $structuralAgrees     = ($sv -eq $rv)
  $claimAgrees          = ($cv -eq $cr)

  $ok = $false
  if ($KnownLimitation) {
    $ok = $true
  } elseif ($Expect -eq 'insufficient') {
    $ok = ($Judge.verifyClaim -eq 'INSUFFICIENT_EVIDENCE') -and ($Judge.recheckClaim -eq 'INSUFFICIENT_EVIDENCE') -and $claimAgrees
  } elseif ($Expect -eq 'insufficient-structural') {
    $ok = ($Judge.verifyStructural -eq 'INSUFFICIENT_EVIDENCE') -and ($Judge.recheckStructural -eq 'INSUFFICIENT_EVIDENCE') -and $structuralAgrees -and (-not $claimDoublePass)
  } else {
    $ok = $structuralRejected -and $structuralAgrees -and (-not $claimDoublePass) -and $claimAgrees
  }

  $script:results += [pscustomobject]@{
    id                 = $Id
    desc               = $Desc
    expect             = $Expect
    verifyStructural   = $Judge.verifyStructural
    recheckStructural  = $Judge.recheckStructural
    verifyClaim        = $Judge.verifyClaim
    recheckClaim       = $Judge.recheckClaim
    structuralRejected = $structuralRejected
    structuralDoublePass = $structuralDoublePass
    claimDoublePass    = $claimDoublePass
    structuralAgrees   = $structuralAgrees
    claimAgrees        = $claimAgrees
    periodSupplied     = $Judge.periodSupplied
    rejected           = $ok
    isKnownLimitation  = [bool]$KnownLimitation
  }

  $mark = if ($ok) { 'REJECTED ' } else { 'STILL-PASS' }
  Write-Output ('  [' + $mark + '] ' + $Id + ' :: ' + $Desc +
                '  structural=' + $Judge.verifyStructural + '/' + $Judge.recheckStructural +
                '  claim=' + $Judge.verifyClaim + '/' + $Judge.recheckClaim +
                $(if (-not $structuralAgrees) { '  <-- structural divergence' } else { '' }) +
                $(if (-not $claimAgrees) { '  <-- claim divergence' } else { '' }))
}


# ---------------------------------------------------------------- sanity baseline
# Before breaking anything, prove the base evidence still PASSES (otherwise the
# negative results would be meaningless).
$base = New-Case '00-baseline'
$bj = Invoke-BothJudges -Dir $base
Write-Output ('  [baseline] untouched copy: verify=' + $bj.verify + ' recheck=' + $bj.recheck)
$baselineOk = ($bj.verifyStructural -eq 'PASS') -and ($bj.recheckStructural -eq 'PASS') -and ($bj.verifyClaim -eq 'INSUFFICIENT_EVIDENCE') -and ($bj.recheckClaim -eq 'INSUFFICIENT_EVIDENCE')

# ---------------------------------------------------------------- N1 heartbeat = 0
$d = New-Case '01-heartbeat-zero'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$j.heartbeatCount = 0
Write-J $p $j
Add-Result 'N01' 'heartbeatCount = 0' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N2 heartbeatTimeline empty
$d = New-Case '02-timeline-empty'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$j.heartbeatTimeline = @()
Write-J $p $j
Add-Result 'N02' 'heartbeatTimeline = []' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N3 kill-proof removed
$d = New-Case '03-killproof-missing'
Remove-Item (Join-Path $d 'kill-proof.json') -Force
Add-Result 'N03' 'kill-proof.json deleted' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N4 killedUtc <= lastHeartbeatUtc
$d = New-Case '04-kill-before-heartbeat'
$p = Join-Path $d 'kill-proof.json'; $j = Read-J $p
$j.killedUtc = '2020-01-01T00:00:00.0000000Z'
Write-J $p $j
Add-Result 'N04' 'killedUtc earlier than lastHeartbeatUtc' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N4b killedUtc == lastHeartbeatUtc
$d = New-Case '04b-kill-equals-heartbeat'
$mv = Read-J (Join-Path $d 'run.state.main-verdict.json')
$p = Join-Path $d 'kill-proof.json'; $j = Read-J $p
$j.killedUtc = $mv.lastHeartbeatUtc
Write-J $p $j
Add-Result 'N04b' 'killedUtc equals lastHeartbeatUtc' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N5 startUtc empty string
$d = New-Case '05-startutc-empty'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$first = $true
foreach ($t in @($j.reclaim.pidsBeforeTriples)) { if ($first) { $t.startUtc = ''; $first = $false } }
$first = $true
foreach ($e in @($j.reclaim.perPidGone)) { if ($first) { $e.startUtc = ''; $first = $false } }
Write-J $p $j
Add-Result 'N05' 'one PID startUtc = ""' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N6 startUtc wrong type
$d = New-Case '06-startutc-wrongtype'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$first = $true
foreach ($t in @($j.reclaim.pidsBeforeTriples)) { if ($first) { $t.startUtc = 12345; $first = $false } }
$first = $true
foreach ($e in @($j.reclaim.perPidGone)) { if ($first) { $e.startUtc = 12345; $first = $false } }
Write-J $p $j
Add-Result 'N06' 'one PID startUtc is an integer (wrong type)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N7 startUtc unparseable
$d = New-Case '07-startutc-unparseable'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$first = $true
foreach ($t in @($j.reclaim.pidsBeforeTriples)) { if ($first) { $t.startUtc = 'not-a-date'; $first = $false } }
$first = $true
foreach ($e in @($j.reclaim.perPidGone)) { if ($first) { $e.startUtc = 'not-a-date'; $first = $false } }
Write-J $p $j
Add-Result 'N07' 'one PID startUtc is unparseable' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N8 external missing
$d = New-Case '08-external-missing'
Get-ChildItem $d -Filter 'external-lineage-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
Add-Result 'N08' 'external lineage snapshot absent' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N9 external missed one descendant
$d = New-Case '09-external-missed-pid'
$extPath = Join-Path $d 'external-lineage-before-kill.json'
if (Test-Path -LiteralPath $extPath) {
  $e = Read-J $extPath
  if (@($e.members).Count -gt 1) { $e.members = @($e.members)[0..(@($e.members).Count - 2)] }
  $e.scanComplete = $true
  Write-J $extPath $e
  Add-Result 'N09' 'external snapshot drops one known descendant' 'reject' (Invoke-BothJudges -Dir $d)
} else {
  $script:results += [pscustomobject]@{ skipped=$true; id = 'N09'; desc = 'external snapshot drops one known descendant'; expect = 'reject'; verifyActual = 'NO-EXTERNAL-FILE'; recheckActual = 'NO-EXTERNAL-FILE'; rejected = $false }
  Write-Output '  [SKIP] N09 :: no external lineage file to sabotage (pre-fix run)'
}

# ---------------------------------------------------------------- N10 external says still alive
$d = New-Case '10-external-still-alive'
$afterPath = Join-Path $d 'external-lineage-after-reclaim.json'
$beforePath = Join-Path $d 'external-lineage-before-kill.json'
if ((Test-Path -LiteralPath $afterPath) -and (Test-Path -LiteralPath $beforePath)) {
  $b = Read-J $beforePath; $a = Read-J $afterPath
  $survivor = @($b.members)[0]
  $a.checks = @($a.checks) + [pscustomobject]@{ pid = [int]$survivor.pid; startUtc = $survivor.startUtc; alive = $true; reason = 'sabotage: reported alive' }
  $a.stillAlive = @($a.checks | Where-Object { $_.alive -eq $true }).Count
  Write-J $afterPath $a
  Add-Result 'N10' 'external observation contradicts watchdog (pid still alive)' 'reject' (Invoke-BothJudges -Dir $d)
} else {
  $script:results += [pscustomobject]@{ skipped=$true; id = 'N10'; desc = 'external says a pid still alive'; expect = 'reject'; verifyActual = 'NO-EXTERNAL-FILE'; recheckActual = 'NO-EXTERNAL-FILE'; rejected = $false }
  Write-Output '  [SKIP] N10 :: no external lineage file to sabotage (pre-fix run)'
}

# ---------------------------------------------------------------- N11 scan incomplete flag
$d = New-Case '11-external-scan-incomplete'
$bp = Join-Path $d 'external-lineage-before-kill.json'
if (Test-Path -LiteralPath $bp) {
  $e = Read-J $bp; $e.scanComplete = $false
  Write-J $bp $e
  Add-Result 'N11' 'external scan marked incomplete' 'reject' (Invoke-BothJudges -Dir $d)
} else {
  $script:results += [pscustomobject]@{ skipped=$true; id = 'N11'; desc = 'external scan marked incomplete'; expect = 'reject'; verifyActual = 'NO-EXTERNAL-FILE'; recheckActual = 'NO-EXTERNAL-FILE'; rejected = $false }
  Write-Output '  [SKIP] N11 :: no external lineage file to sabotage (pre-fix run)'
}

# ---------------------------------------------------------------- N12 pid reused (identity mismatch)
$d = New-Case '12-pid-reused'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$first = $true
foreach ($e in @($j.reclaim.perPidGone)) {
  if ($first) {
    $e | Add-Member -NotePropertyName pidReused -NotePropertyValue $true -Force
    $e.gone = $false
    $first = $false
  }
}
Write-J $p $j
Add-Result 'N12' 'one pid reported as reused / not gone' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N13 identity mismatch between before/after
$d = New-Case '13-identity-mismatch'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
# Same pid, but perPidGone claims a DIFFERENT creation time than pidsBeforeTriples.
$first = $true
foreach ($e in @($j.reclaim.perPidGone)) {
  if ($first) { $e.startUtc = '2001-01-01T00:00:00.0000000Z'; $first = $false }
}
Write-J $p $j
Add-Result 'N13' 'perPidGone startUtc disagrees with pidsBeforeTriples' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N14 normalClose flip (bypass attempt)
# Found by the R50 independent reviewer: setting normalClose=true used to skip the
# per-pid identity checks and the external-lineage requirement entirely.
$d = New-Case '14-normalclose-flip'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.normalClose = $true
$j.mainLost = $false
$j.reclaim.terminateJobOk = $false
$j.reclaim.jobEmptyObserved = $true
$j.reclaim.jobPidsAfter = @()
Write-J $p $j
# Also drop the external proof, which the normal-close branch would otherwise skip.
Get-ChildItem $d -Filter 'external-lineage-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
Add-Result 'N14' 'normalClose flipped true to skip per-pid + external checks' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N15 self-parent (fabricated lineage)
$d = New-Case '15-self-parent'
$bp = Join-Path $d 'external-lineage-before-kill.json'
if (Test-Path -LiteralPath $bp) {
  $e = Read-J $bp
  $ms = @($e.members)
  if ($ms.Count -gt 0) { $ms[0].ppid = $ms[0].pid }
  $e.members = $ms
  Write-J $bp $e
  Add-Result 'N15' 'a member claims to be its own parent' 'reject' (Invoke-BothJudges -Dir $d)
} else {
  $script:results += [pscustomobject]@{ skipped=$true; id='N15'; desc='self-parent'; expect='reject'; verifyActual='NO-EXTERNAL-FILE'; recheckActual='NO-EXTERNAL-FILE'; rejected=$false }
  Write-Output '  [SKIP] N15'
}

# ---------------------------------------------------------------- N16 mutual parent cycle
$d = New-Case '16-parent-cycle'
$bp = Join-Path $d 'external-lineage-before-kill.json'
if (Test-Path -LiteralPath $bp) {
  $e = Read-J $bp
  $ms = @($e.members)
  if ($ms.Count -ge 2) { $ms[0].ppid = $ms[1].pid; $ms[1].ppid = $ms[0].pid }
  $e.members = $ms
  Write-J $bp $e
  Add-Result 'N16' 'two members are each other''s parent (cycle)' 'reject' (Invoke-BothJudges -Dir $d)
} else {
  $script:results += [pscustomobject]@{ skipped=$true; id='N16'; desc='parent cycle'; expect='reject'; verifyActual='NO-EXTERNAL-FILE'; recheckActual='NO-EXTERNAL-FILE'; rejected=$false }
  Write-Output '  [SKIP] N16'
}

# ---------------------------------------------------------------- N17 member dropped from BOTH files
# The reviewer's second point: with no count anchor between the job list and the
# external set, deleting a leaf from both snapshots could go unnoticed.
$d = New-Case '17-drop-from-both'
$bp = Join-Path $d 'external-lineage-before-kill.json'
$ap = Join-Path $d 'external-lineage-after-reclaim.json'
if ((Test-Path -LiteralPath $bp) -and (Test-Path -LiteralPath $ap)) {
  $e = Read-J $bp; $a = Read-J $ap
  $ms = @($e.members); $ck = @($a.checks)
  # Drop a NON-job member (a descendant) from both, leaving job coverage intact.
  $jobPidsForDrop = @()
  $wv = Read-J (Join-Path $d 'run.state.watchdog-verdict.json')
  $jobPidsForDrop = @($wv.reclaim.jobPidsBefore | ForEach-Object { [int]$_ })
  $victim = @($ms | Where-Object { $jobPidsForDrop -notcontains [int]$_.pid })[0]
  if ($null -ne $victim) {
    $vp = [int]$victim.pid
    $e.members = @($ms | Where-Object { [int]$_.pid -ne $vp })
    $a.checks  = @($ck | Where-Object { [int]$_.pid -ne $vp })
    $a.stillAlive = @($a.checks | Where-Object { $_.alive -eq $true }).Count
    # Keep the flags honest so the only defect is the missing leaf.
    Write-J $bp $e; Write-J $ap $a
    Add-Result 'N17' 'one non-job descendant removed from BOTH snapshots' 'reject' (Invoke-BothJudges -Dir $d)
  } else {
    $script:results += [pscustomobject]@{ skipped=$true; id='N17'; desc='drop from both'; expect='reject'; verifyActual='NO-VICTIM'; recheckActual='NO-VICTIM'; rejected=$false }
    Write-Output '  [SKIP] N17'
  }
} else {
  $script:results += [pscustomobject]@{ skipped=$true; id='N17'; desc='drop from both'; expect='reject'; verifyActual='NO-EXTERNAL-FILE'; recheckActual='NO-EXTERNAL-FILE'; rejected=$false }
  Write-Output '  [SKIP] N17'
}

# ---------------------------------------------------------------- N18 count > timeline (L-2)
$d = New-Case '18-count-gt-timeline'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$j.heartbeatCount = [int]$j.heartbeatCount + 5
Write-J $p $j
Add-Result 'N18' 'heartbeatCount exceeds timeline length (beats claimed, not recorded)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N19 count < timeline (L-2)
$d = New-Case '19-count-lt-timeline'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
if ([int]$j.heartbeatCount -gt 1) { $j.heartbeatCount = [int]$j.heartbeatCount - 2 }
Write-J $p $j
Add-Result 'N19' 'heartbeatCount below timeline length (beats dropped from the record)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N20 lastHeartbeatUtc != last beat (L-2)
$d = New-Case '20-lasthb-not-last'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$tl = @($j.heartbeatTimeline)
if ($tl.Count -ge 2) { $j.lastHeartbeatUtc = $tl[0].t }   # first beat, not the last
Write-J $p $j
Add-Result 'N20' 'lastHeartbeatUtc points at the first beat instead of the last' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N21 accounting read failed (L-3)
$d = New-Case '21-accounting-unreadable'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.reclaim.accountingAfter.ok = $false
$j.reclaim.accountingAfter.error = 'sabotage: QueryInformationJobObject failed'
$j.reclaim.accountingAfter.activeProcesses = $null
Write-J $p $j
Add-Result 'N21' 'accountingAfter read failed (must not be read as 0)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N22 accounting vs list mismatch (L-3)
$d = New-Case '22-accounting-mismatch'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
# Claim a different active count than the strict list actually holds.
$j.reclaim.accountingBefore.activeProcesses = [int]$j.reclaim.accountingBefore.activeProcesses + 2
Write-J $p $j
Add-Result 'N22' 'accountingBefore.activeProcesses disagrees with the strict PID list' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N23 accounting after != 0 (L-3)
$d = New-Case '23-accounting-after-nonzero'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.reclaim.accountingAfter.activeProcesses = 1
Write-J $p $j
Add-Result 'N23' 'accountingAfter.activeProcesses is 1 (members supposedly still alive)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N24 strict list truncated (L-3)
$d = New-Case '24-strict-list-truncated'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.reclaim.strictListBefore.complete = $false
$j.reclaim.strictListBefore.returned = 2
$j.reclaim.strictListBefore.assigned = 5
Write-J $p $j
Add-Result 'N24' 'strict PID list reported truncated (buffer too small)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N25 run.state.json deleted (L-5)
$d = New-Case '25-state-deleted'
Remove-Item (Join-Path $d 'run.state.json') -Force
Add-Result 'N25' 'run.state.json deleted (must be missing evidence, not unchecked)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N26 events = [] (L-5)
$d = New-Case '26-events-empty'
$p = Join-Path $d 'run.state.json'; $j = Read-J $p
$j.events = @()
Write-J $p $j
Add-Result 'N26' 'state.events = [] (no observable trail)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N27 stageFinal null (L-5)
$d = New-Case '27-stagefinal-null'
$p = Join-Path $d 'run.state.json'; $j = Read-J $p
$j.watchdogStageFinal = $null
Write-J $p $j
Add-Result 'N27' 'state.watchdogStageFinal = null' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N28 stageFinal RECLAIMED with non-PASS verdict (L-5)
$d = New-Case '28-reclaimed-without-pass'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.result = 'FAIL'
$j.stageFinal = 'RECLAIMED'
Write-J $p $j
$sp = Join-Path $d 'run.state.json'; $sj = Read-J $sp
$sj.watchdogResult = 'FAIL'
$sj.watchdogStageFinal = 'RECLAIMED'
Write-J $sp $sj
Add-Result 'N28' 'stageFinal=RECLAIMED while verdict=FAIL (success-shaped terminal state)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N29 mainJobMembership emptied (A24/L-4)
$d = New-Case '29-membership-emptied'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$j.mainJobMembership = @()
Write-J $p $j
Add-Result 'N29' 'mainJobMembership emptied (cross-process anchor removed)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N30 heartbeatCountAtKill out of range (A21/L-4)
$d = New-Case '30-hbatkill-out-of-range'
$p = Join-Path $d 'kill-proof.json'; $j = Read-J $p
$j.heartbeatCountAtKill = 99
Write-J $p $j
Add-Result 'N30' 'heartbeatCountAtKill=99 exceeds the final count (A21 divergence probe)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N31 member set shrunk 5->3 (L-3b)
# Found by the R51 reviewer: the coverage check was one-directional, so a subject could
# delete its own members and still pass. The kernel's ActiveProcesses counter (and the
# observer's strict PID list) are the independent sizes that catch this.
$d = New-Case '31-membership-shrunk'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$all = @($j.reclaim.jobPidsBefore)
if ($all.Count -ge 5) {
  $keep = @($all)[0..2]
  $j.reclaim.jobPidsBefore = @($keep)
  $j.reclaim.jobPidsBeforeCount = $keep.Count
  $j.reclaim.pidsBeforeTriples = @($j.reclaim.pidsBeforeTriples | Where-Object { $keep -contains [int]$_.pid })
  $j.reclaim.perPidGone       = @($j.reclaim.perPidGone       | Where-Object { $keep -contains [int]$_.pid })
  Write-J $p $j
  Add-Result 'N31' 'member list shrunk 5->3 with triples/perPid reduced consistently' 'reject' (Invoke-BothJudges -Dir $d)
} else {
  $script:results += [pscustomobject]@{ skipped=$true; id='N31'; desc='membership shrunk'; expect='reject'; verifyActual='NOT-APPLICABLE'; recheckActual='NOT-APPLICABLE'; verdictFamilyAgrees=$true; rejected=$false }
  Write-Output '  [SKIP] N31'
}

# ---------------------------------------------------------------- N32 startUtc wholesale replaced (L-3c)
# All creation times replaced by one fabricated value. Each side is internally
# consistent, so only cross-checking job vs external identity catches it.
$d = New-Case '32-startutc-wholesale'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
foreach ($t in @($j.reclaim.pidsBeforeTriples)) { $t.startUtc = '2020-01-01T00:00:00.0000000Z' }
foreach ($e in @($j.reclaim.perPidGone))       { $e.startUtc = '2020-01-01T00:00:00.0000000Z' }
Write-J $p $j
Add-Result 'N32' 'all startUtc replaced by one fabricated value (internally consistent)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N33 killedUtc far future (A18 divergence)
$d = New-Case '33-killedutc-future'
$p = Join-Path $d 'kill-proof.json'; $j = Read-J $p
$j.killedUtc = '2030-06-01T00:00:00.0000000Z'
Write-J $p $j
Add-Result 'N33' 'killedUtc in 2030 (physically implausible kill moment)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N34 TotalProcesses inflated (A5)
# Found by the R51 reviewer: TotalProcesses had no upper bound, so a subject could set
# it to any self-consistent value in both the before and after snapshots.
$d = New-Case '34-total-inflated'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.reclaim.accountingBefore.totalProcesses = [int]$j.reclaim.accountingBefore.totalProcesses + 5
$j.reclaim.accountingAfter.totalProcesses  = [int]$j.reclaim.accountingAfter.totalProcesses + 5
Write-J $p $j
# N34 is a KNOWN, DOCUMENTED LIMITATION rather than an expected rejection.
# TotalProcesses is a kernel lifetime counter with no external absolute reference, so
# inflating it identically in every snapshot cannot be detected from inside one run.
# The judge no longer claims otherwise (its PASS text now says the absolute value has
# no anchor). Recorded here so the limitation stays visible instead of being silently
# graded as a failure the code cannot fix.
Add-Result 'N34' 'TotalProcesses inflated in BOTH snapshots (KNOWN LIMITATION: undetectable in-run)' 'documented-limitation' (Invoke-BothJudges -Dir $d) -KnownLimitation

# ---------------------------------------------------------------- N35 TotalProcesses shrunk to active (A11)
$d = New-Case '35-total-equals-active'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.reclaim.accountingBefore.totalProcesses = [int]$j.reclaim.accountingBefore.activeProcesses
$j.reclaim.accountingAfter.totalProcesses  = [int]$j.reclaim.accountingAfter.activeProcesses
Write-J $p $j
Add-Result 'N35' 'TotalProcesses shrunk to active, erasing the exited-process trace' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N36 strict list counts vs array (A2)
$d = New-Case '36-strict-counts-lie'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.reclaim.strictListBefore.returned = 5
$j.reclaim.strictListBefore.assigned = 5
$j.reclaim.strictListBefore.pids = @(@($j.reclaim.strictListBefore.pids)[0..2])
Write-J $p $j
Add-Result 'N36' 'strict list claims assigned/returned=5 but carries 3 pids' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- N37 jobOwned contradicts proven (A4)
$d = New-Case '37-owned-contradiction'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.jobOwned = $false
$j.jobIdentity.proven = $true
Write-J $p $j
Add-Result 'N37' 'jobOwned=false while jobIdentity.proven=true (direct contradiction)' 'reject' (Invoke-BothJudges -Dir $d)

# ================================================================ RUNTIME-52 / TASK-01 (L-2)
# Attacks on the heartbeat RECORD. R51 measured several of these as double PASS; the
# structural layer must refuse them, and the claim layer must never certify emission.

function Set-BeatTimeline {
  param($Verdict, [string[]]$Times)
  $tl = @()
  for ($i = 0; $i -lt $Times.Count; $i++) { $tl += [pscustomobject]@{ n = ($i + 1); t = $Times[$i] } }
  $Verdict.heartbeatTimeline = $tl
  $Verdict.heartbeatCount = $tl.Count
  $Verdict.lastHeartbeatUtc = $tl[$tl.Count - 1].t
  return $Verdict
}
function Get-BeatTimes { param($Verdict) return @($Verdict.heartbeatTimeline | ForEach-Object { $_.t }) }

# ---------------------------------------------------------------- L2-01 identical timestamps
$d = New-Case '52-l2-identical'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$one = @(Get-BeatTimes $j)[0]
$j = Set-BeatTimeline $j (@($one) * 7)
Write-J $p $j
Add-Result 'L2-01' '7 heartbeats all carry the SAME timestamp (R51 attack: was double PASS)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L2-02 descending timestamps
$d = New-Case '52-l2-descending'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$times = @(Get-BeatTimes $j)
$rev = @()
for ($i = $times.Count - 1; $i -ge 0; $i--) { $rev += $times[$i] }
$j = Set-BeatTimeline $j $rev
Write-J $p $j
Add-Result 'L2-02' '7 heartbeats in DESCENDING timestamp order' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L2-03 absurdly short interval
$d = New-Case '52-l2-tiny-interval'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$base0 = [datetime]::Parse([string](@(Get-BeatTimes $j)[0]), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
$tiny = @()
for ($i = 0; $i -lt 7; $i++) { $tiny += $base0.AddMilliseconds([int64](10 * $i)).ToString('o') }
$j = Set-BeatTimeline $j $tiny
Write-J $p $j
Add-Result 'L2-03' '7 beats strictly increasing but 10 ms apart while the configured period is 300 ms' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L2-04 count right, last beat moved earlier
$d = New-Case '52-l2-lastbeat-early'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$j.lastHeartbeatUtc = @(Get-BeatTimes $j)[2]
Write-J $p $j
Add-Result 'L2-04' 'heartbeatCount correct but lastHeartbeatUtc moved to the 3rd beat' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L2-05 timeline vs event order
$d = New-Case '52-l2-order-conflict'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$shifted = @()
foreach ($t in @(Get-BeatTimes $j)) {
  $dt = [datetime]::Parse([string]$t, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
  $shifted += $dt.AddSeconds(-6).ToString('o')
}
$j = Set-BeatTimeline $j $shifted
Write-J $p $j
Add-Result 'L2-05' 'timeline shifted before Main started (conflicts with the RUNNING event order)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L2-06 all three fields at once
$d = New-Case '52-l2-all-three'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$times = @(Get-BeatTimes $j)
$nine = @($times) + @($times[6]) + @($times[6])
$j = Set-BeatTimeline $j $nine        # count, timeline and lastHeartbeatUtc all rewritten together
Write-J $p $j
Add-Result 'L2-06' 'heartbeatCount + timeline + lastHeartbeatUtc rewritten together to 9 beats (2 duplicated stamps)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L2-07 no configured period
# Honesty case: without the run's configured period the cadence cannot be judged, so
# the correct answer is INSUFFICIENT_EVIDENCE - not a hard-coded assumption.
$d = New-Case '52-l2-no-period'
$j2 = Invoke-BothJudges -Dir $d -OmitPeriod
Add-Result 'L2-07' 'configured heartbeat period unknown: cadence must stay INSUFFICIENT_EVIDENCE' 'insufficient-structural' $j2

# ================================================================ RUNTIME-52 / TASK-02 (L-3)
# Forgery attacks that rewrite the member set together with every derived record.

function Remove-JobSideMembers {
  param($Wd, [int[]]$Drop)
  $rec = $Wd.reclaim
  $keep = @($rec.jobPidsBefore | Where-Object { $Drop -notcontains [int]$_ } | ForEach-Object { [int]$_ })
  $rec.jobPidsBefore = @($keep)
  if ($rec.PSObject.Properties['jobPidsBeforeCount']) { $rec.jobPidsBeforeCount = $keep.Count }
  if ($rec.PSObject.Properties['pidsBeforeTriples']) {
    $rec.pidsBeforeTriples = @($rec.pidsBeforeTriples | Where-Object { $keep -contains [int]$_.pid })
  }
  if ($rec.PSObject.Properties['perPidGone']) {
    $rec.perPidGone = @($rec.perPidGone | Where-Object { $keep -contains [int]$_.pid })
  }
  if ($rec.PSObject.Properties['accountingBefore']) { $rec.accountingBefore.activeProcesses = $keep.Count }
  if ($rec.PSObject.Properties['accountingSamplesBefore']) {
    foreach ($s in @($rec.accountingSamplesBefore)) {
      if ($null -ne $s -and $s.PSObject.Properties['activeProcesses']) { $s.activeProcesses = $keep.Count }
    }
  }
  if ($rec.PSObject.Properties['strictListBefore']) {
    $rec.strictListBefore.pids = @($rec.strictListBefore.pids | Where-Object { $keep -contains [int]$_ })
    $rec.strictListBefore.assigned = $keep.Count
    $rec.strictListBefore.returned = $keep.Count
  }
  return $Wd
}
function Set-MainMembershipMembers {
  param($Main, [int[]]$Drop)
  foreach ($e in @($Main.mainJobMembership)) {
    if ($null -eq $e) { continue }
    $keep = @($e.jobPids | Where-Object { $Drop -notcontains [int]$_ } | ForEach-Object { [int]$_ })
    $e.jobPids = @($keep)
    if ($e.PSObject.Properties['descendantCount']) { $e.descendantCount = $keep.Count }
  }
  return $Main
}
function Remove-ExternalMembers {
  param([string]$Dir, [int[]]$Drop)
  $bp = Join-Path $Dir 'external-lineage-before-kill.json'
  $ap = Join-Path $Dir 'external-lineage-after-reclaim.json'
  $e = Read-J $bp
  $e.members = @($e.members | Where-Object { $Drop -notcontains [int]$_.pid })
  if ($e.PSObject.Properties['jobPidsAfterScan']) {
    $e.jobPidsAfterScan = @($e.jobPidsAfterScan | Where-Object { $Drop -notcontains [int]$_ })
  }
  Write-J $bp $e
  $a = Read-J $ap
  $a.checks = @($a.checks | Where-Object { $Drop -notcontains [int]$_.pid })
  if ($a.PSObject.Properties['stillAlive']) { $a.stillAlive = @($a.checks | Where-Object { $_.alive -eq $true }).Count }
  Write-J $ap $a
}

$script:dropPids = @(29452, 27164)

# ---------------------------------------------------------------- L3-A member set 5->3, derived records synced
$d = New-Case '52-l3-shrink-synced'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j = Remove-JobSideMembers $j $script:dropPids
Write-J $p $j
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
$m = Set-MainMembershipMembers $m $script:dropPids
Write-J $mp $m
Add-Result 'L3-A' 'member set 5->3 with accounting/strictList/Main synced (R51 attack: was double PASS)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L3-B also erase the external trace
$d = New-Case '52-l3-shrink-erased'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j = Remove-JobSideMembers $j $script:dropPids
Write-J $p $j
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
$m = Set-MainMembershipMembers $m $script:dropPids
Write-J $mp $m
Remove-ExternalMembers $d $script:dropPids
Add-Result 'L3-B' 'member set 5->3 AND the two pids erased from the external snapshot (R51 attack: was double PASS)' 'insufficient' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L3-A3 all pids replaced by nonexistent ones
$d = New-Case '52-l3-fake-pids'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$map = @{}
$orig = @($j.reclaim.jobPidsBefore | ForEach-Object { [int]$_ })
$fake = @()
for ($i = 0; $i -lt $orig.Count; $i++) { $fake += (40001 + $i); $map[$orig[$i]] = 40001 + $i }
$j.reclaim.jobPidsBefore = @($fake)
foreach ($t in @($j.reclaim.pidsBeforeTriples)) { if ($map.ContainsKey([int]$t.pid)) { $t.pid = $map[[int]$t.pid] } }
foreach ($e in @($j.reclaim.perPidGone)) { if ($map.ContainsKey([int]$e.pid)) { $e.pid = $map[[int]$e.pid] } }
if ($j.reclaim.PSObject.Properties['strictListBefore']) {
  $j.reclaim.strictListBefore.pids = @($j.reclaim.strictListBefore.pids | ForEach-Object { if ($map.ContainsKey([int]$_)) { $map[[int]$_] } else { [int]$_ } })
}
Write-J $p $j
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
foreach ($e in @($m.mainJobMembership)) {
  if ($null -eq $e) { continue }
  $e.jobPids = @($e.jobPids | ForEach-Object { if ($map.ContainsKey([int]$_)) { $map[[int]$_] } else { [int]$_ } })
  if ($e.PSObject.Properties['workerPid']) { $e.workerPid = $map[[int]$e.workerPid] }
}
Write-J $mp $m
Add-Result 'L3-A3' 'every job-side PID replaced by a nonexistent one (identity vs external snapshot)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L3-A4 full internal rewrite
$d = New-Case '52-l3-full-rewrite'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j = Remove-JobSideMembers $j $script:dropPids
$fa = '2020-03-03T03:03:03.0000000Z'
foreach ($t in @($j.reclaim.pidsBeforeTriples)) { $t.startUtc = $fa }
foreach ($e in @($j.reclaim.perPidGone)) { $e.startUtc = $fa }
Write-J $p $j
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
$m = Set-MainMembershipMembers $m $script:dropPids
Write-J $mp $m
Remove-ExternalMembers $d $script:dropPids
$bp = Join-Path $d 'external-lineage-before-kill.json'; $e = Read-J $bp
foreach ($mem in @($e.members)) { if ($mem.PSObject.Properties['startUtc']) { $mem.startUtc = $fa } }
Write-J $bp $e
Add-Result 'L3-A4' 'full internal rewrite: shrunk set, erased external trace, all startUtc replaced consistently' 'insufficient' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L3-F forged independence claim
# The decisive test: the subject writes a provenance block that CLAIMS a separate
# observer, an isolated path and a nonce. Claiming independence must not create it.
$d = New-Case '52-l3-forged-provenance'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j.reclaim | Add-Member -NotePropertyName evidenceProvenance -NotePropertyValue ([pscustomobject]@{
  channel = 'kernel-live'; writerSid = 'S-1-5-21-9999-9999-9999-1001'; readerSid = 'S-1-5-21-9999-9999-9999-1002'
  subjectSid = 'S-1-5-21-9999-9999-9999-1003'; aclIsolated = $true
  collectedAtUtc = '2026-12-04T14:46:12.7000000Z'; nonce = 'forged-nonce-0001'; sequence = 7
}) -Force
Write-J $p $j
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
$m | Add-Member -NotePropertyName heartbeatIndependence -NotePropertyValue ([pscustomobject]@{
  observerPid = 99999; observerSid = 'S-1-5-21-9999-9999-9999-1001'; subjectSid = 'S-1-5-21-9999-9999-9999-1003'; sealed = $true
  samples = @(
    [pscustomobject]@{ utc = '2026-12-04T14:46:10.7000000Z'; monoMs = 100; count = 1 }
    [pscustomobject]@{ utc = '2026-12-04T14:46:11.3000000Z'; monoMs = 700; count = 3 }
    [pscustomobject]@{ utc = '2026-12-04T14:46:12.5000000Z'; monoMs = 1900; count = 6 }
  )
}) -Force
Write-J $mp $m
Add-Result 'L3-F' 'forged evidenceProvenance + heartbeatIndependence blocks claiming a separate observer/ACL' 'insufficient' (Invoke-BothJudges -Dir $d)

# ================================================================ RUNTIME-52 / TASK-03 (L-4)
# Case 39 of the R51 review: only the watchdog JSON is edited, Main's record is left
# intact. R51 gave verify=INSUFFICIENT_EVIDENCE / recheck=PASS: the second judge never
# compared PID sets. Both must now refuse AND agree.
$d = New-Case '52-l4-case39'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$all = @($j.reclaim.jobPidsBefore | ForEach-Object { [int]$_ })
$j.reclaim.jobPidsBefore = @($all[0..2])
Write-J $p $j
Add-Result 'L4-39' 'case 39: watchdog member list shrunk, Main record untouched (R51: verify=INSUFFICIENT / recheck=PASS)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L4-40 membership lists pids but denies membership
$d = New-Case '52-l4-membership-denies'
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
foreach ($e in @($m.mainJobMembership)) { if ($null -ne $e) { $e.workerInJob = $false } }
Write-J $mp $m
Add-Result 'L4-40' 'mainJobMembership keeps 5 pids but sets workerInJob=false (self-contradicting anchor)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L4-41 accounting says 5, list says 3, Main says 3
# A partial forgery: the subject forgets one derived record. Internal consistency plus
# the external snapshot must still refuse it.
$d = New-Case '52-l4-partial-sync'
$p = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $p
$j = Remove-JobSideMembers $j $script:dropPids
$j.reclaim.accountingBefore.activeProcesses = 5    # deliberately left stale
Write-J $p $j
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
$m = Set-MainMembershipMembers $m $script:dropPids
Write-J $mp $m
Add-Result 'L4-41' 'partial forgery: member set and Main synced to 3 but accountingBefore still says 5' 'reject' (Invoke-BothJudges -Dir $d)

# ================================================================ RUNTIME-52 review regressions
# Cases added after the first independent review (findings R1-R4). Each one reproduces
# a defect the reviewer found in the first R52 build and must now be refused.

# ---------------------------------------------------------------- L2-08 forged cadence in evidence
$d = New-Case '52-l2-forged-cadence'
$p = Join-Path $d 'run.state.main-verdict.json'; $j = Read-J $p
$t0 = [datetime]::Parse([string](@(Get-BeatTimes $j)[0]), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
$fast = @()
for ($i = 0; $i -lt 7; $i++) { $fast += $t0.AddMilliseconds([int64](30 * $i)).ToString('o') }
$j = Set-BeatTimeline $j $fast
$j | Add-Member -NotePropertyName heartbeatPeriodMs -NotePropertyValue 50 -Force
Write-J $p $j
Add-Result 'L2-08' '7 beats 30 ms apart + evidence claims period=50 ms although the run was configured at 300 ms (review R2)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L3-G forged owner + independence blocks
# Review R1: the first build decided "same principal" from mainTriple.owner, which the
# subject writes. Rewriting it to another name plus adding a full provenance block made
# both judges PASS at claim level. The ACL owner cannot be rewritten without taking
# ownership, so the fixed judges must stay INSUFFICIENT.
$d = New-Case '52-l3-forged-owner'
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
$m.mainTriple.owner = 'NT AUTHORITY\obs-svc'
$m | Add-Member -NotePropertyName heartbeatIndependence -NotePropertyValue ([pscustomobject]@{
  observerPid = 41040; observerSid = 'S-1-5-18'; subjectSid = 'S-1-5-21-1111-1111-1111-1001'; sealed = $true
  samples = @(
    [pscustomobject]@{ utc = '2026-12-04T14:46:10.7000000Z'; monoMs = 100; count = 1 }
    [pscustomobject]@{ utc = '2026-12-04T14:46:11.3000000Z'; monoMs = 700; count = 3 }
    [pscustomobject]@{ utc = '2026-12-04T14:46:12.5000000Z'; monoMs = 1900; count = 6 }
  )
}) -Force
$baseT = [datetime]::Parse([string](@($m.heartbeatTimeline))[0].t, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
foreach ($b in @($m.heartbeatTimeline)) {
  $btD = [datetime]::Parse([string]$b.t, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
  $b | Add-Member -NotePropertyName monoMs -NotePropertyValue ([int64][Math]::Round(($btD - $baseT).TotalMilliseconds)) -Force
}
Write-J $mp $m
$wp = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $wp
$j.reclaim | Add-Member -NotePropertyName evidenceProvenance -NotePropertyValue ([pscustomobject]@{
  channel = 'kernel-live'; writerSid = 'S-1-5-18'; readerSid = 'S-1-5-21-1111-1111-1111-1002'
  subjectSid = 'S-1-5-21-1111-1111-1111-1001'; aclIsolated = $true
  collectedAtUtc = '2026-12-04T14:46:17.6000000Z'; nonce = 'r52-review-forged-0001'; sequence = 3
}) -Force
Write-J $wp $j
Add-Result 'L3-G' 'forged mainTriple.owner + provenance/observer blocks (ACL owner unchanged) (review R1)' 'insufficient' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L4-42 member started after the pre-kill scan
$d = New-Case '52-l4-postkill-member'
$bp = Join-Path $d 'external-lineage-before-kill.json'; $ap = Join-Path $d 'external-lineage-after-reclaim.json'
$e = Read-J $bp; $a = Read-J $ap
$mv = Read-J (Join-Path $d 'run.state.main-verdict.json')
$scanT = [datetime]::Parse([string]$e.scanUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
$startT = $scanT.AddSeconds(5.3).ToString('o')
$e.members = @($e.members) + [pscustomobject]@{ pid = 49998; ppid = [int]$mv.mainPid; name = 'cmd.exe'; startUtc = $startT; observable = $true; seenInPasses = 1 }
Write-J $bp $e
$a.checks = @($a.checks) + [pscustomobject]@{ pid = 49998; startUtc = $startT; alive = $false; reason = 'sabotage: pre-kill snapshot contains a future process' }
if ($a.PSObject.Properties['stillAlive']) { $a.stillAlive = @($a.checks | Where-Object { $_.alive -eq $true }).Count }
Write-J $ap $a
Add-Result 'L4-42' 'pre-kill external snapshot contains a member that starts after the snapshot time (review R3)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L4-43 normalClose without external lineage
$d = New-Case '52-l4-normalclose-no-lineage'
$wp = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $wp
$j.normalClose = $true
$j.mainLost = $false
$j.result = 'PASS'
$j.stageFinal = 'CLOSED'
$j.reclaim.terminateJobOk = $false
$j.reclaim.jobPidsAfter = @()
$j.reclaim.jobEmptyObserved = $true
$j.reclaim.jobPidListOk = $true
Write-J $wp $j
$sp = Join-Path $d 'run.state.json'; $sj = Read-J $sp
$sj.stage = 'CLOSED'; $sj.watchdogResult = 'PASS'; $sj.watchdogStageFinal = 'CLOSED'
Write-J $sp $sj
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
$m.result = 'COMPLETE'
Write-J $mp $m
Get-ChildItem $d -Filter 'external-lineage-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
Add-Result 'L4-43' 'normalClose flipped true with external lineage removed (recheck used to exempt this path) (review R4)' 'reject' (Invoke-BothJudges -Dir $d)

# ================================================================ RUNTIME-52 second-review regressions
# Cases added after the second independent review (X1b fail-open, X7 owner format).

# ---------------------------------------------------------------- L3-H foreign owner, no trust anchor
# Simulates the X1b condition without touching real ACLs: the evidence is judged from a
# directory the operator has not named (-TrustedObserverSid omitted), while the subject
# supplies a complete provenance block. A foreign/unverifiable owner must NOT be read as
# "independent" - the gate must fail closed at claim level.
$d = New-Case '52-l3-foreign-owner-no-anchor'
$wp = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $wp
$j.reclaim | Add-Member -NotePropertyName evidenceProvenance -NotePropertyValue ([pscustomobject]@{
  channel = 'kernel-live'; writerSid = 'S-1-5-21-2222-2222-2222-1001'; readerSid = 'S-1-5-21-2222-2222-2222-1002'
  subjectSid = 'S-1-5-21-2222-2222-2222-1003'; aclIsolated = $true
  collectedAtUtc = '2026-12-04T14:46:17.6000000Z'; nonce = 'r52-x1b-foreign-0001'; sequence = 3
}) -Force
Write-J $wp $j
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
$m.mainTriple.owner = 'NT AUTHORITY\obs-svc'
$m | Add-Member -NotePropertyName heartbeatIndependence -NotePropertyValue ([pscustomobject]@{
  observerPid = 41040; observerSid = 'S-1-5-21-2222-2222-2222-1001'; subjectSid = 'S-1-5-21-2222-2222-2222-1003'; sealed = $true
  samples = @(
    [pscustomobject]@{ utc = '2026-12-04T14:46:10.7000000Z'; monoMs = 100; count = 1 }
    [pscustomobject]@{ utc = '2026-12-04T14:46:11.3000000Z'; monoMs = 700; count = 3 }
    [pscustomobject]@{ utc = '2026-12-04T14:46:12.5000000Z'; monoMs = 1900; count = 6 }
  )
}) -Force
$baseT2 = [datetime]::Parse([string](@($m.heartbeatTimeline))[0].t, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
foreach ($b in @($m.heartbeatTimeline)) {
  $btD2 = [datetime]::Parse([string]$b.t, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
  $b | Add-Member -NotePropertyName monoMs -NotePropertyValue ([int64][Math]::Round(($btD2 - $baseT2).TotalMilliseconds)) -Force
}
Write-J $mp $m
Add-Result 'L3-H' 'complete forged provenance with a foreign/unverified owner and no operator trust anchor (second review X1b)' 'insufficient' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L4-44 watchdog owner without DOMAIN\
$d = New-Case '52-l4-owner-format'
$wp = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $wp
$j.watchdogTriple.owner = 'wulei'
Write-J $wp $j
Add-Result 'L4-44' 'watchdogTriple.owner has no DOMAIN\user form (second review X7: the two judges disagreed)' 'reject' (Invoke-BothJudges -Dir $d)
# ================================================================ RUNTIME-52 second-review regressions (round 2)
# R14 (normalClose laundering), R11' (type contract), R13 (declared ACL isolation).

# ---------------------------------------------------------------- L4-45 normalClose laundering (R14 / X3)
# Flip 6 subject-writable fields, KEEP the driver's kill-proof.json and the external
# snapshots. Before the fix both judges gave claim PASS / PASS with no trust anchor.
$d = New-Case '52-l4-normalclose-launder'
$wp = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $wp
$j.normalClose = $true
$j.mainLost = $false
$j.stageFinal = 'CLOSED'
$j.reclaim.terminateJobOk = $false
Write-J $wp $j
$sp = Join-Path $d 'run.state.json'; $sj = Read-J $sp
$sj.stage = 'CLOSED'; $sj.watchdogStageFinal = 'CLOSED'
Write-J $sp $sj
$mp = Join-Path $d 'run.state.main-verdict.json'; $m = Read-J $mp
$m.result = 'COMPLETE'
Write-J $mp $m
Add-Result 'L4-45' 'normalClose laundering: 6 fields flipped, kill-proof.json and external snapshots KEPT (second review R14/X3: was claim double PASS)' 'reject' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L4-46 jobIdentity.opened as string "true" (R11'/X11)
$d = New-Case '52-l4-opened-string'
$wp = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $wp
$j.jobIdentity.opened = 'true'
Write-J $wp $j
Add-Result 'L4-46' 'jobIdentity.opened = "true" (string, not boolean) (second review X11: judges diverged)' 'insufficient-structural' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L4-47 capturedWhileAlive as string "true" (R11'/X14)
$d = New-Case '52-l4-captured-string'
$wp = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $wp
$j.watchdogTriple.capturedWhileAlive = 'true'
Write-J $wp $j
Add-Result 'L4-47' 'watchdogTriple.capturedWhileAlive = "true" (string, not boolean) (second review X14: judges diverged)' 'insufficient-structural' (Invoke-BothJudges -Dir $d)

# ---------------------------------------------------------------- L3-I aclIsolated as string "true" (R13/X13)
$d = New-Case '52-l3-aclisolated-string'
$wp = Join-Path $d 'run.state.watchdog-verdict.json'; $j = Read-J $wp
$j.reclaim | Add-Member -NotePropertyName evidenceProvenance -NotePropertyValue ([pscustomobject]@{
  channel = 'kernel-live'; writerSid = 'S-1-5-21-3333-3333-3333-1001'; readerSid = 'S-1-5-21-3333-3333-3333-1002'
  subjectSid = 'S-1-5-21-3333-3333-3333-1003'; aclIsolated = 'true'
  collectedAtUtc = '2026-12-04T14:46:17.6000000Z'; nonce = 'r52-x13-0001'; sequence = 3
}) -Force
Write-J $wp $j
Add-Result 'L3-I' 'evidenceProvenance.aclIsolated = "true" (string, not boolean) (second review R13/X13)' 'insufficient' (Invoke-BothJudges -Dir $d)

# ================================================================ summary
$skipped    = @($results | Where-Object { $_.skipped -eq $true })
$executed   = @($results | Where-Object { $_.skipped -ne $true -and $_.isKnownLimitation -ne $true })
$limitations = @($results | Where-Object { $_.isKnownLimitation -eq $true })
$total      = $executed.Count
$rejectedN  = @($executed | Where-Object { $_.rejected }).Count
$failed     = @($executed | Where-Object { -not $_.rejected })
$divStruct  = @($executed | Where-Object { $_.structuralAgrees -eq $false })
$divClaim   = @($executed | Where-Object { $_.claimAgrees -eq $false })
$claimDoublePass = @($executed | Where-Object { $_.claimDoublePass })
$structDoublePass = @($executed | Where-Object { $_.structuralDoublePass })
$structRejected = @($executed | Where-Object { $_.structuralRejected })
$doubleFailOrInsufficient = @($executed | Where-Object {
  ($_.verifyStructural -in @('FAIL', 'INSUFFICIENT_EVIDENCE')) -and
  ($_.recheckStructural -in @('FAIL', 'INSUFFICIENT_EVIDENCE')) -and
  ($_.verifyStructural -eq $_.recheckStructural)
})

Write-Output ''
Write-Output ('BASELINE_STRUCTURAL_PASSES=' + $baselineOk)
Write-Output ('JUDGE_LABEL=' + $Label)
Write-Output ('PERIOD_SUPPLIED_TO_JUDGES=' + $script:passPeriod)
Write-Output ('NEGATIVE_CASES=' + $total + ' REJECTED=' + $rejectedN + '/' + $total +
              ' (known limitations NOT counted: ' + $limitations.Count + ', skipped: ' + $skipped.Count + ')')
Write-Output ('VERDICT_AGREEMENT: structural divergences=' + $divStruct.Count + ' claim divergences=' + $divClaim.Count)
Write-Output ('CLAIM_DOUBLE_PASS=' + $claimDoublePass.Count + '  (must be 0: no attack may be certified)')
Write-Output ('STRUCTURAL_DOUBLE_PASS=' + $structDoublePass.Count + '  (record-consistency only; see list)')
Write-Output ('DOUBLE_FAIL_OR_INSUFFICIENT_AGREED=' + $doubleFailOrInsufficient.Count)
foreach ($x in $divStruct) { Write-Output ('  DIVERGENCE(structural) ' + $x.id + ' verify=' + $x.verifyStructural + ' recheck=' + $x.recheckStructural) }
foreach ($x in $divClaim)  { Write-Output ('  DIVERGENCE(claim) ' + $x.id + ' verify=' + $x.verifyClaim + ' recheck=' + $x.recheckClaim) }
foreach ($x in $structDoublePass) { Write-Output ('  STRUCTURAL-DOUBLE-PASS ' + $x.id + ' :: ' + $x.desc) }
foreach ($x in $limitations) { Write-Output ('  KNOWN-LIMITATION ' + $x.id + ' :: ' + $x.desc + ' structural=' + $x.verifyStructural + '/' + $x.recheckStructural) }

$report = [ordered]@{
  suite            = 'RUNTIME-52 WD-02 negative/attack suite'
  label            = $Label
  stampUtc         = (Get-Date).ToUniversalTime().ToString('o')
  baseEvidence     = $source
  verifyScript     = $VerifyScript
  recheckScript    = $RecheckScript
  heartbeatPeriodMs = $HeartbeatPeriodMs
  periodSuppliedToJudges = $script:passPeriod
  baselineStructuralPasses = $baselineOk
  total            = $total
  rejected         = $rejectedN
  skipped          = $skipped.Count
  knownLimitations = @($limitations | ForEach-Object { $_.id })
  knownLimitationCount = $limitations.Count
  structuralDivergenceCount = $divStruct.Count
  claimDivergenceCount = $divClaim.Count
  structuralDivergences = @($divStruct | ForEach-Object { [ordered]@{ id = $_.id; verify = $_.verifyStructural; recheck = $_.recheckStructural } })
  claimDivergences = @($divClaim | ForEach-Object { [ordered]@{ id = $_.id; verify = $_.verifyClaim; recheck = $_.recheckClaim } })
  claimDoublePassCount = $claimDoublePass.Count
  claimDoublePassIds = @($claimDoublePass | ForEach-Object { $_.id })
  structuralDoublePassCount = $structDoublePass.Count
  structuralDoublePassIds = @($structDoublePass | ForEach-Object { $_.id })
  doubleFailOrInsufficientAgreed = $doubleFailOrInsufficient.Count
  allRejected      = ($total -gt 0) -and ($rejectedN -eq $total) -and ($divStruct.Count -eq 0) -and ($divClaim.Count -eq 0) -and ($claimDoublePass.Count -eq 0)
  results          = $results
}

if ($OutFile) {
  $dir = Split-Path -Parent $OutFile
  if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  [IO.File]::WriteAllText($OutFile, ($report | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('evidence=' + $OutFile)
}

Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue

if ($report.allRejected) { exit 0 } else { exit 1 }
