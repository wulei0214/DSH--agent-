#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-48 negative self-check: six states, with captured output and exit codes.

.DESCRIPTION
  Runs the real shared judge on six fixtures and records, per case:
    - the fixture
    - the verdict the judge returned
    - the expected verdict
    - the exit code this check would emit for that case
    - the raw judge output line

  States covered (R48-05):
    1 normal data                      -> PASS
    2 single artificial inversion      -> FAIL
    3 multiple artificial inversions   -> FAIL
    4 missing field                    -> INSUFFICIENT_EVIDENCE
    5 unverifiable condition           -> NOT_VERIFIED
    6 deferred cleanup                 -> DEFERRED

  Exit code: 0 only when all six match; 1 otherwise. The script also writes the
  transcript so the run can be re-inspected without re-executing.
#>
[CmdletBinding()]
param([string]$ResultDir)

$ErrorActionPreference = 'Stop'

$judgePath = Join-Path $PSScriptRoot 'r46-judge.ps1'
if (-not (Test-Path -LiteralPath $judgePath)) { throw ('judge library not found: ' + $judgePath) }
. $judgePath

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $ResultDir) { $ResultDir = Join-Path $repoRoot 'evidence\a0-r48\negative-selftest' }
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')

function New-Job02 {
  [pscustomobject]@{
    assignOk = $true; resumeOk = $true; terminateJobOk = $true; ownerIsProbe = $true
    jobPidListOk = $true; jobPidsBefore = @(101,102,103); jobPidsAfter = @()
    pidsStillAliveAfterKill = @()
  }
}
function New-Clean {
  [pscustomobject]@{
    accountDeleted = $true; profileDirsLeft = 0; removed = @('C:\Users\dsh-probe [rd]')
    failedDirs = @(); deferred = @(); remainingDirs = @()
  }
}

$cases = @()

# 1 normal data -> PASS
$cases += [pscustomobject]@{
  id = 'NS-1-normal'; state = 'normal data'
  target = 'T-JOB-02'; input = (New-Job02); expect = 'PASS'
}
# 2 single inversion -> FAIL
$d = New-Job02; $d.terminateJobOk = $false
$cases += [pscustomobject]@{
  id = 'NS-2-single-fail'; state = 'single artificial inversion (terminateJobOk=false)'
  target = 'T-JOB-02'; input = $d; expect = 'FAIL'
}
# 3 multiple inversions -> FAIL
$d = New-Job02; $d.terminateJobOk = $false; $d.assignOk = $false; $d.ownerIsProbe = $false
$cases += [pscustomobject]@{
  id = 'NS-3-multi-fail'; state = 'multiple artificial inversions (assign/terminate/owner)'
  target = 'T-JOB-02'; input = $d; expect = 'FAIL'
}
# 4 missing field -> INSUFFICIENT_EVIDENCE
$d = New-Job02; $d.PSObject.Properties.Remove('jobPIdListOk')
$d.PSObject.Properties.Remove('jobPidListOk')
$cases += [pscustomobject]@{
  id = 'NS-4-insufficient'; state = 'required field missing (jobPidListOk absent)'
  target = 'T-JOB-02'; input = $d; expect = 'INSUFFICIENT_EVIDENCE'
}
# 5 unverifiable -> NOT_VERIFIED
$d = New-Job02; $d.resumeOk = $false
$cases += [pscustomobject]@{
  id = 'NS-5-not-verified'; state = 'condition could not be observed (resumeOk=false)'
  target = 'T-JOB-02'; input = $d; expect = 'NOT_VERIFIED'
}
# 6 deferred -> DEFERRED
$d = New-Clean; $d.deferred = @('C:\Users\dsh-probe -> a0-stale-...')
$cases += [pscustomobject]@{
  id = 'NS-6-deferred'; state = 'cleanup postponed to reboot'
  target = 'A0-CLEANUP'; input = $d; expect = 'DEFERRED'
}

$rows = @()
$transcript = @()
$transcript += '# RUNTIME-48 negative self-check transcript'
$transcript += ''
$transcript += ('Generated: ' + $stamp + ' (UTC)')
$transcript += ''

$allOk = $true
foreach ($c in $cases) {
  $verdict = switch ($c.target) {
    'T-JOB-02'   { (Judge-Job02   -Detail $c.input).verdict }
    'A0-CLEANUP' { (Judge-Cleanup -Detail $c.input).verdict }
    default      { throw ('unknown target: ' + $c.target) }
  }
  $ok = ($verdict -eq $c.expect)
  $caseExit = if ($ok) { 0 } else { 1 }
  if (-not $ok) { $allOk = $false }

  $line = ('[' + $c.id + '] target=' + $c.target + ' state="' + $c.state + '" expect=' + $c.expect +
           ' actual=' + $verdict + ' exit=' + $caseExit + ' -> ' + $(if ($ok) { 'PASS' } else { 'FAIL' }))
  Write-Output $line
  $transcript += $line

  $rows += [pscustomobject]@{
    id = $c.id; state = $c.state; target = $c.target
    expect = $c.expect; actual = $verdict; caseExit = $caseExit; ok = $ok
  }
}

$overallExit = if ($allOk) { 0 } else { 1 }
$transcript += ''
$transcript += ('overall=' + $(if ($allOk) { 'PASS' } else { 'FAIL' }) + ' exit=' + $overallExit)
Write-Output ''
Write-Output ('NegativeSelfCheck=' + $(if ($allOk) { 'PASS' } else { 'FAIL' }) + ' exit=' + $overallExit)

$report = [ordered]@{
  check      = 'RUNTIME-48 negative self-check'
  stampUtc   = $stamp
  judgeLibrary = $judgePath
  cases      = $rows
  allPassed  = $allOk
  exitCode   = $overallExit
}
$jsonPath = Join-Path $ResultDir ('r48-negative-selftest-' + $stamp + '.json')
$report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $jsonPath -Encoding UTF8
$mdPath = Join-Path $ResultDir ('r48-negative-selftest-' + $stamp + '.md')
Set-Content -LiteralPath $mdPath -Value $transcript -Encoding UTF8

Write-Output ('evidence_json=' + $jsonPath)
Write-Output ('evidence_md=' + $mdPath)
exit $overallExit
