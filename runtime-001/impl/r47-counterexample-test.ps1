#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-47 counter-example test for the A0 evidence judge.

.DESCRIPTION
  Feeds synthetic record sets through the SAME judgment functions that judge the
  real historical evidence (r46-judge.ps1), then asserts the returned verdict.

  This checks the FINAL VERDICT, not whether the source text contains a keyword:
  a rule that merely mentions "terminateJobOk" would still fail these tests if
  the code path ignored its value.

  The fixtures live only in this script. No historical evidence file is read for
  writing or modified in any way.
#>
[CmdletBinding()]
param([string]$ResultDir)

$ErrorActionPreference = 'Stop'

$judgePath = Join-Path $PSScriptRoot 'r46-judge.ps1'
if (-not (Test-Path -LiteralPath $judgePath)) { throw ('judge library not found: ' + $judgePath) }
. $judgePath

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $ResultDir) { $ResultDir = Join-Path $repoRoot 'evidence\a0-r47' }
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')

$cases = @()

function Add-Case {
  param([string]$Id, [string]$Target, $Detail, [string]$Expect, [string]$Note)
  $script:cases += [pscustomobject]@{ Id = $Id; Target = $Target; Detail = $Detail; Expect = $Expect; Note = $Note }
}

# ---------------------------------------------------------------- T-JOB-02 (R47-01)
$jobBase = @{
  assignOk = $true; resumeOk = $true; terminateJobOk = $true; ownerIsProbe = $true
  jobPidListOk = $true; jobPidsBefore = @(101,102,103); jobPidsAfter = @()
  pidsStillAliveAfterKill = @()
}

# 1. PID list present but terminateJobOk=false -> must not PASS
$d = [pscustomobject]$jobBase.Clone(); $d.terminateJobOk = $false
Add-Case 'JOB02-01' 'T-JOB-02' $d 'FAIL' 'PID list present but terminateJobOk=false'

# 2. PID list present but PIDs remain after terminate -> must not PASS
$d = [pscustomobject]$jobBase.Clone(); $d.jobPidsAfter = @(101)
Add-Case 'JOB02-02' 'T-JOB-02' $d 'FAIL' 'PIDs still present in the job after TerminateJobObject'

# 3. resumeOk=true but assignOk=false -> must not PASS
$d = [pscustomobject]$jobBase.Clone(); $d.assignOk = $false
Add-Case 'JOB02-03' 'T-JOB-02' $d 'FAIL' 'resumeOk=true but assignOk=false'

# 4. ownerIsProbe=false -> must not PASS
$d = [pscustomobject]$jobBase.Clone(); $d.ownerIsProbe = $false
Add-Case 'JOB02-04' 'T-JOB-02' $d 'FAIL' 'ownerIsProbe=false'

# 5. jobPidListOk=false -> must not PASS (cannot observe)
$d = [pscustomobject]$jobBase.Clone(); $d.jobPidListOk = $false
Add-Case 'JOB02-05' 'T-JOB-02' $d 'NOT_VERIFIED' 'jobPidListOk=false: PID list unreadable'

# 6. jobPidsBefore empty -> must not PASS
$d = [pscustomobject]$jobBase.Clone(); $d.jobPidsBefore = @()
Add-Case 'JOB02-06' 'T-JOB-02' $d 'FAIL' 'jobPidsBefore empty: no tree was exercised'

# 6b. descendants alive after kill -> must not PASS
$d = [pscustomobject]$jobBase.Clone(); $d.pidsStillAliveAfterKill = @(102)
Add-Case 'JOB02-07' 'T-JOB-02' $d 'FAIL' 'pidsStillAliveAfterKill not empty'

# 6c. resumeOk=false -> not verified
$d = [pscustomobject]$jobBase.Clone(); $d.resumeOk = $false
Add-Case 'JOB02-08' 'T-JOB-02' $d 'NOT_VERIFIED' 'resumeOk=false: process never resumed'

# 10. required field missing -> insufficient evidence
$d = [pscustomobject]@{ assignOk = $true; resumeOk = $true; terminateJobOk = $true; ownerIsProbe = $true; jobPidListOk = $true }
Add-Case 'JOB02-09' 'T-JOB-02' $d 'INSUFFICIENT_EVIDENCE' 'PID list / alive fields missing'

# 11. all conditions satisfied -> PASS
Add-Case 'JOB02-10' 'T-JOB-02' ([pscustomobject]$jobBase.Clone()) 'PASS' 'all conditions satisfied'

# ---------------------------------------------------------------- A0-CLEANUP (R47-02)
$cleanBase = @{
  accountDeleted = $true; profileDirsLeft = 0; removed = @('C:\Users\dsh-probe [rd]')
  failedDirs = @(); deferred = @(); remainingDirs = @()
}

# 7. failedDirs non-empty -> must not PASS
$d = [pscustomobject]$cleanBase.Clone(); $d.failedDirs = @('C:\Users\dsh-probe')
Add-Case 'CLEAN-01' 'A0-CLEANUP' $d 'FAIL' 'failedDirs not empty'

# 8. deferred non-empty -> must not PASS (DEFERRED)
$d = [pscustomobject]$cleanBase.Clone(); $d.deferred = @('C:\Users\dsh-probe')
Add-Case 'CLEAN-02' 'A0-CLEANUP' $d 'DEFERRED' 'deferred non-empty: postponed to reboot'

# 9. remainingDirs non-empty -> must not PASS
$d = [pscustomobject]$cleanBase.Clone(); $d.remainingDirs = @('C:\Users\dsh-probe')
Add-Case 'CLEAN-03' 'A0-CLEANUP' $d 'FAIL' 'remainingDirs not empty'

# 9b. account not deleted -> must not PASS
$d = [pscustomobject]$cleanBase.Clone(); $d.accountDeleted = $false
Add-Case 'CLEAN-04' 'A0-CLEANUP' $d 'FAIL' 'accountDeleted=false'

# 9c. profile folder still in the dsh-probe* namespace -> must not PASS
$d = [pscustomobject]$cleanBase.Clone(); $d.profileDirsLeft = 1
Add-Case 'CLEAN-05' 'A0-CLEANUP' $d 'FAIL' 'profileDirsLeft=1'

# 10b. required cleanup field missing -> insufficient evidence
$d = [pscustomobject]@{ accountDeleted = $true; profileDirsLeft = 0 }
Add-Case 'CLEAN-06' 'A0-CLEANUP' $d 'INSUFFICIENT_EVIDENCE' 'removed/failedDirs/deferred/remainingDirs missing'

# 11b. everything clean -> PASS
Add-Case 'CLEAN-07' 'A0-CLEANUP' ([pscustomobject]$cleanBase.Clone()) 'PASS' 'account deleted, nothing left'

# 12. deferred satisfied but not yet finished -> DEFERRED (not PASS)
$d = [pscustomobject]@{ accountDeleted = $true; profileDirsLeft = 0; removed = @()
                        failedDirs = @(); deferred = @('C:\Users\dsh-probe -> a0-stale-...'); remainingDirs = @() }
Add-Case 'CLEAN-08' 'A0-CLEANUP' $d 'DEFERRED' 'deferral is not completion'

# ---------------------------------------------------------------- extra guards
# T-CROSS-01: WAIT_TIMEOUT must not PASS
$d = [pscustomobject]@{ owner = 'DESKTOP-V42JQB9\dsh-probe'; waitResult = 258; exitCode = 259; exitObserved = $false }
Add-Case 'CROSS-01' 'T-CROSS-01' $d 'NOT_VERIFIED' 'WAIT_TIMEOUT / 259 is STILL_ACTIVE'

# T-STDIO-01: marker captured but owner null must not PASS
$d = [pscustomobject]@{ owner = $null; markerSeen = $true; exitCode = 0; exited = $true }
Add-Case 'STDIO-01' 'T-STDIO-01' $d 'FAIL' 'marker captured but owner=null'

# T-STDIO-02: owner present, exit code 0, marker, exited -> PASS
$d = [pscustomobject]@{ owner = 'DESKTOP-V42JQB9\dsh-probe'; markerSeen = $true; exitCode = 0; exited = $true }
Add-Case 'STDIO-02' 'T-STDIO-02' $d 'PASS' 'all stdio conditions satisfied'

# ---------------------------------------------------------------- run
$results = @()
$passCount = 0
foreach ($c in $cases) {
  $v = switch ($c.Target) {
    'T-JOB-02'   { Judge-Job02   -Detail $c.Detail }
    'A0-CLEANUP' { Judge-Cleanup -Detail $c.Detail }
    'T-CROSS-01' { Judge-Cross01 -Detail $c.Detail }
    'T-STDIO-01' { Judge-Stdio    -Detail $c.Detail 'T-STDIO-01' }
    'T-STDIO-02' { Judge-Stdio    -Detail $c.Detail 'T-STDIO-02' }
    default      { throw ('unknown target: ' + $c.Target) }
  }
  $ok = ($v.verdict -eq $c.Expect)
  if ($ok) { $passCount++ }
  $results += [pscustomobject]@{
    case = $c.Id; target = $c.Target; expected = $c.Expect
    actual = $v.verdict; ok = $ok; note = $c.Note; reason = $v.reason
  }
  Write-Output ('  ' + $(if ($ok) { '[PASS]' } else { '[FAIL]' }) + ' ' + $c.Id +
                ' expect=' + $c.Expect + ' actual=' + $v.verdict + '  (' + $c.Note + ')')
}

$allOk = ($passCount -eq $cases.Count)
$report = [ordered]@{
  check          = 'RUNTIME-47 counter-examples'
  stampUtc       = $stamp
  judgeLibrary   = $judgePath
  totalCases     = $cases.Count
  passedCases    = $passCount
  allPassed      = $allOk
  results        = $results
}
$jsonPath = Join-Path $ResultDir ('r47-counterexamples-' + $stamp + '.json')
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $jsonPath -Encoding UTF8

$lines = @('# RUNTIME-47 counter-example results', '', ('Generated: ' + $stamp + ' (UTC)'), '',
           ('Cases: ' + $cases.Count + '  Passed: ' + $passCount + '  AllPassed: ' + $allOk), '',
           '| case | target | expected | actual | result | note |',
           '|---|---|---|---|---|---|')
foreach ($r in $results) {
  $lines += ('| ' + $r.case + ' | ' + $r.target + ' | ' + $r.expected + ' | ' + $r.actual + ' | ' +
             $(if ($r.ok) { 'PASS' } else { 'FAIL' }) + ' | ' + $r.note + ' |')
}
$mdPath = Join-Path $ResultDir ('r47-counterexamples-' + $stamp + '.md')
Set-Content -LiteralPath $mdPath -Value $lines -Encoding UTF8

Write-Output ''
Write-Output ('CounterExamples=' + $passCount + '/' + $cases.Count + ' ' + $(if ($allOk) { 'ALL PASS' } else { 'FAILURES PRESENT' }))
Write-Output ('evidence_json=' + $jsonPath)
Write-Output ('evidence_md=' + $mdPath)

if ($allOk) { exit 0 } else { exit 1 }
