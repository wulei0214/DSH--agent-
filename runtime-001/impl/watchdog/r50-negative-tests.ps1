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
  param([string]$Id, [string]$Desc, [string]$Expect, $Judge, [switch]$AllowBothPass)
  # A negative case is satisfied when NEITHER judge says PASS.
  $okVerify  = ($Judge.verify  -ne 'PASS')
  $okRecheck = ($Judge.recheck -ne 'PASS')
  $ok = $okVerify -and $okRecheck
  # R51-02 (L-4): the two judges must also AGREE on the non-passing verdict family.
  # Divergent verdicts mean one implementation lacks a check the other has - that is
  # a judge defect even when both happen to refuse a PASS.
  $fam = { param($v)
    if ($v -eq 'PASS') { 'PASS' }
    elseif ($v -eq 'LOST') { 'LOST' }
    elseif ($v -eq 'FAIL') { 'FAIL' }
    elseif ($v -eq 'NOT_VERIFIED') { 'NOT_VERIFIED' }
    elseif ($v -eq 'INSUFFICIENT_EVIDENCE') { 'INSUFFICIENT' }
    else { 'OTHER' }
  }
  $fv = & $fam $Judge.verify
  $fr = & $fam $Judge.recheck
  $agrees = ($fv -eq $fr)
  $script:results += [pscustomobject]@{
    id = $Id; desc = $Desc; expect = $Expect
    verifyActual = $Judge.verify; recheckActual = $Judge.recheck
    verdictFamilyAgrees = $agrees
    rejected = $ok
  }
  $mark = if ($ok -and $agrees) { 'REJECTED ' } elseif ($ok) { 'REJECT-DIVERGE' } else { 'STILL-PASS' }
  Write-Output ('  [' + $mark + '] ' + $Id + ' :: ' + $Desc +
                '  verify=' + $Judge.verify + ' recheck=' + $Judge.recheck +
                $(if (-not $agrees) { '  <-- judges diverge' } else { '' }))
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
  $script:results += [pscustomobject]@{ id='N31'; desc='membership shrunk'; expect='reject'; verifyActual='NOT-APPLICABLE'; recheckActual='NOT-APPLICABLE'; verdictFamilyAgrees=$true; rejected=$false }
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
$j34 = Invoke-BothJudges -Dir $d
# HONESTY: this case is NOT rejected by the judges. Counting it as "rejected" would
# inflate the headline number (the R51 reviewer caught exactly that). It is recorded as
# a known limitation, kept OUT of the rejected count, and reported separately.
$script:results += [pscustomobject]@{
  id = 'N34'; desc = 'TotalProcesses inflated in BOTH snapshots (KNOWN LIMITATION, cannot be detected in-run)'
  expect = 'documented-limitation'
  verifyActual = $j34.verify; recheckActual = $j34.recheck
  verdictFamilyAgrees = ($j34.verify -eq $j34.recheck)
  rejected = $false
  isKnownLimitation = $true
}
Write-Output ('  [LIMITATION] N34 :: NOT rejected (verify=' + $j34.verify + ' recheck=' + $j34.recheck + ') - TotalProcesses inflation is undetectable in-run; recorded as a known limitation, excluded from the rejected count')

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

# ---------------------------------------------------------------- summary
$rejectedCount = @($results | Where-Object { $_.rejected }).Count
$total = $results.Count
$sabotageCases = @($results | Where-Object { $_.verifyActual -ne 'NO-EXTERNAL-FILE' })
$sabotaged = $sabotageCases.Count
$rejectedSabotage = @($sabotageCases | Where-Object { $_.rejected }).Count
$diverged = @($sabotageCases | Where-Object { $_.verdictFamilyAgrees -eq $false })

Write-Output ''
Write-Output ('BASELINE_PASSES=' + $baselineOk)
$limitCount = @($sabotageCases | Where-Object { $_.isKnownLimitation -eq $true }).Count
Write-Output ('NEGATIVE_CASES=' + $sabotaged + ' REJECTED=' + $rejectedSabotage + '/' + $sabotaged +
              ' (known limitations NOT counted as rejected: ' + $limitCount + ')')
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
  knownLimitations = @($sabotageCases | Where-Object { $_.isKnownLimitation -eq $true } | ForEach-Object { $_.id })
  knownLimitationCount = $limitCount
  # R51-02 (L-4): a run only counts as clean when both judges refused AND agreed on
  # the verdict family. Divergence points at a missing check in one implementation.
  divergences  = @($diverged | ForEach-Object { [ordered]@{ id = $_.id; verify = $_.verifyActual; recheck = $_.recheckActual } })
  divergenceCount = @($diverged).Count
  allRejected  = ($sabotaged -gt 0) -and ($rejectedSabotage -eq $sabotaged) -and (@($diverged).Count -eq 0)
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
