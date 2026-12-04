#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-50 negative test suite for the WD-02 judges.

.DESCRIPTION
  Each case is built by COPYING a real known-good evidence set into a scratch
  directory and then breaking exactly ONE thing. The judges are run against the
  sabotaged copy.

  A negative case PASSES when the judge REFUSES to output PASS.
  A negative case FAILS when the judge still outputs PASS (that is the defect).

  The suite is run twice:
    - against the PRE-FIX judges  -> expected: several cases FAIL (proves the gap)
    - against the POST-FIX judges -> expected: all cases reject

  No real process is started. No original evidence is touched.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$VerifyScript,
  [Parameter(Mandatory = $true)][string]$RecheckScript,
  [string]$EvidenceRoot,
  [string]$Label = 'judges',
  [string]$OutFile
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $EvidenceRoot) { $EvidenceRoot = Join-Path $repoRoot 'evidence\a0-r49' }
$scratchRoot = Join-Path $env:TEMP ('r50-neg-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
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

function New-Case {
  param([string]$Name)
  $dir = Join-Path $scratchRoot $Name
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  Copy-Item (Join-Path $source '*') $dir -Force
  # Remove any stale verify output so the judge must re-judge.
  Get-ChildItem $dir -Filter 'verify-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
  return $dir
}

function Read-J { param([string]$P) Get-Content -LiteralPath $P -Raw | ConvertFrom-Json }
function Write-J {
  param([string]$P, $O)
  [IO.File]::WriteAllText($P, ($O | ConvertTo-Json -Depth 14), (New-Object System.Text.UTF8Encoding($false)))
}

function Invoke-BothJudges {
  param([string]$Dir)
  $v = & $psExe -NoProfile -ExecutionPolicy Bypass -File $VerifyScript -CaseDir $Dir -ResultDir $Dir 2>&1
  $vVerdict = (@($v | Select-String -Pattern '^VERIFY_VERDICT=')[-1].Line) -replace '^VERIFY_VERDICT=', ''
  $r = & $psExe -NoProfile -ExecutionPolicy Bypass -File $RecheckScript -CaseDir $Dir 2>&1
  $rVerdict = (@($r | Select-String -Pattern '^RECHECK_VERDICT=')[-1].Line) -replace '^RECHECK_VERDICT=', ''
  return [pscustomobject]@{ verify = $vVerdict; recheck = $rVerdict }
}

function Add-Result {
  param([string]$Id, [string]$Desc, [string]$Expect, $Judge)
  # A negative case is satisfied when NEITHER judge says PASS.
  $okVerify  = ($Judge.verify  -ne 'PASS')
  $okRecheck = ($Judge.recheck -ne 'PASS')
  $ok = $okVerify -and $okRecheck
  $script:results += [pscustomobject]@{
    id = $Id; desc = $Desc; expect = $Expect
    verifyActual = $Judge.verify; recheckActual = $Judge.recheck
    rejected = $ok
  }
  Write-Output ('  [' + $(if ($ok) { 'REJECTED ' } else { 'STILL-PASS' }) + '] ' + $Id + ' :: ' + $Desc +
                '  verify=' + $Judge.verify + ' recheck=' + $Judge.recheck)
}

# ---------------------------------------------------------------- sanity baseline
# Before breaking anything, prove the base evidence still PASSES (otherwise the
# negative results would be meaningless).
$base = New-Case '00-baseline'
$bj = Invoke-BothJudges -Dir $base
Write-Output ('  [baseline] untouched copy: verify=' + $bj.verify + ' recheck=' + $bj.recheck)
$baselineOk = ($bj.verify -eq 'PASS')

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
  $script:results += [pscustomobject]@{ id = 'N09'; desc = 'external snapshot drops one known descendant'; expect = 'reject'; verifyActual = 'NO-EXTERNAL-FILE'; recheckActual = 'NO-EXTERNAL-FILE'; rejected = $false }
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
  $script:results += [pscustomobject]@{ id = 'N10'; desc = 'external says a pid still alive'; expect = 'reject'; verifyActual = 'NO-EXTERNAL-FILE'; recheckActual = 'NO-EXTERNAL-FILE'; rejected = $false }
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
  $script:results += [pscustomobject]@{ id = 'N11'; desc = 'external scan marked incomplete'; expect = 'reject'; verifyActual = 'NO-EXTERNAL-FILE'; recheckActual = 'NO-EXTERNAL-FILE'; rejected = $false }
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
  $script:results += [pscustomobject]@{ id='N15'; desc='self-parent'; expect='reject'; verifyActual='NO-EXTERNAL-FILE'; recheckActual='NO-EXTERNAL-FILE'; rejected=$false }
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
  $script:results += [pscustomobject]@{ id='N16'; desc='parent cycle'; expect='reject'; verifyActual='NO-EXTERNAL-FILE'; recheckActual='NO-EXTERNAL-FILE'; rejected=$false }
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
    $script:results += [pscustomobject]@{ id='N17'; desc='drop from both'; expect='reject'; verifyActual='NO-VICTIM'; recheckActual='NO-VICTIM'; rejected=$false }
    Write-Output '  [SKIP] N17'
  }
} else {
  $script:results += [pscustomobject]@{ id='N17'; desc='drop from both'; expect='reject'; verifyActual='NO-EXTERNAL-FILE'; recheckActual='NO-EXTERNAL-FILE'; rejected=$false }
  Write-Output '  [SKIP] N17'
}

# ---------------------------------------------------------------- summary
$rejectedCount = @($results | Where-Object { $_.rejected }).Count
$total = $results.Count
$sabotageCases = @($results | Where-Object { $_.verifyActual -ne 'NO-EXTERNAL-FILE' })
$sabotaged = $sabotageCases.Count
$rejectedSabotage = @($sabotageCases | Where-Object { $_.rejected }).Count

Write-Output ''
Write-Output ('BASELINE_PASSES=' + $baselineOk)
Write-Output ('NEGATIVE_CASES=' + $sabotaged + ' REJECTED=' + $rejectedSabotage + '/' + $sabotaged)
Write-Output ('JUDGE_LABEL=' + $Label)

$report = [ordered]@{
  suite        = 'RUNTIME-50 WD-02 negative tests'
  label        = $Label
  stampUtc     = (Get-Date).ToUniversalTime().ToString('o')
  baseEvidence = $source
  verifyScript = $VerifyScript
  recheckScript = $RecheckScript
  baselinePasses = $baselineOk
  total        = $sabotaged
  rejected     = $rejectedSabotage
  allRejected  = ($sabotaged -gt 0) -and ($rejectedSabotage -eq $sabotaged)
  results      = $results
}

if ($OutFile) {
  $dir = Split-Path -Parent $OutFile
  if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  [IO.File]::WriteAllText($OutFile, ($report | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('evidence=' + $OutFile)
}

Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue

if ($report.allRejected) { exit 0 } else { exit 1 }
