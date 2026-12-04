#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-48 counter-example suite for the shared A0 judge (strict typing).

.DESCRIPTION
  Every case calls the REAL shared judgment functions in r46-judge.ps1 and asserts
  the returned verdict plus the process exit code. It does not inspect source text.

  Coverage required by R48-04 (>= 16 cases):
    1  required boolean field missing
    2  required boolean field $null
    3  required boolean field string "true"
    4  required boolean field integer 1
    5  required boolean field explicit false
    6  CLEANUP collection field missing
    7  CLEANUP collection field $null
    8  CLEANUP collection field string
    9  CLEANUP collection field valid empty array
    10 CLEANUP collection field non-empty array
    11 deferred non-empty
    12 remainingDirs non-empty
    13 T-JOB-02 PIDs remain after terminate
    14 T-JOB-02 PID list empty before terminate
    15 single assertion failure
    16 multiple assertion failures
  Plus the R48-05 negative self-check states and type-safety guards.

  Exit code: 0 only when every case matches its expected verdict AND exit code.
#>
[CmdletBinding()]
param([string]$ResultDir)

$ErrorActionPreference = 'Stop'

$judgePath = Join-Path $PSScriptRoot 'r46-judge.ps1'
if (-not (Test-Path -LiteralPath $judgePath)) { throw ('judge library not found: ' + $judgePath) }
. $judgePath

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $ResultDir) { $ResultDir = Join-Path $repoRoot 'evidence\a0-r48' }
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')

$cases = @()
function Add-Case {
  param([string]$Id, [string]$Target, $Input_, [string]$ExpectVerdict, [int]$ExpectExit, [string]$Note)
  $script:cases += [pscustomobject]@{
    Id = $Id; Target = $Target; Input = $Input_
    ExpectVerdict = $ExpectVerdict; ExpectExit = $ExpectExit; Note = $Note
  }
}

# ---------------------------------------------------------------- fixtures
function New-Job02Base {
  [pscustomobject]@{
    assignOk = $true; resumeOk = $true; terminateJobOk = $true; ownerIsProbe = $true
    jobPidListOk = $true; jobPidsBefore = @(101,102,103); jobPidsAfter = @()
    pidsStillAliveAfterKill = @()
  }
}
function New-CleanBase {
  [pscustomobject]@{
    accountDeleted = $true; profileDirsLeft = 0; removed = @('C:\Users\dsh-probe [rd]')
    failedDirs = @(); deferred = @(); remainingDirs = @()
  }
}

# 1-5: strict boolean typing on T-JOB-02
$d = New-Job02Base; $d.PSObject.Properties.Remove('terminateJobOk')
Add-Case 'R48-01' 'T-JOB-02' $d 'INSUFFICIENT_EVIDENCE' 0 'required boolean field missing'

$d = New-Job02Base; $d.terminateJobOk = $null
Add-Case 'R48-02' 'T-JOB-02' $d 'INSUFFICIENT_EVIDENCE' 0 'required boolean field is $null'

$d = New-Job02Base; $d.terminateJobOk = 'true'
Add-Case 'R48-03' 'T-JOB-02' $d 'INSUFFICIENT_EVIDENCE' 0 'required boolean field is the string "true"'

$d = New-Job02Base; $d.terminateJobOk = 1
Add-Case 'R48-04' 'T-JOB-02' $d 'INSUFFICIENT_EVIDENCE' 0 'required boolean field is the integer 1'

$d = New-Job02Base; $d.terminateJobOk = $false
Add-Case 'R48-05' 'T-JOB-02' $d 'FAIL' 0 'required boolean field is explicitly false'

# 6-12: strict collection typing on A0-CLEANUP
$d = New-CleanBase; $d.PSObject.Properties.Remove('failedDirs')
Add-Case 'R48-06' 'A0-CLEANUP' $d 'INSUFFICIENT_EVIDENCE' 0 'CLEANUP collection field missing'

$d = New-CleanBase; $d.failedDirs = $null
Add-Case 'R48-07' 'A0-CLEANUP' $d 'INSUFFICIENT_EVIDENCE' 0 'CLEANUP collection field is $null (not an empty array)'

$d = New-CleanBase; $d.failedDirs = 'none'
Add-Case 'R48-08' 'A0-CLEANUP' $d 'INSUFFICIENT_EVIDENCE' 0 'CLEANUP collection field is a string'

$d = New-CleanBase; $d.failedDirs = @()
Add-Case 'R48-09' 'A0-CLEANUP' $d 'PASS' 0 'CLEANUP collection field is a valid empty array'

$d = New-CleanBase; $d.failedDirs = @('C:\Users\dsh-probe')
Add-Case 'R48-10' 'A0-CLEANUP' $d 'FAIL' 0 'CLEANUP collection field is a non-empty array'

$d = New-CleanBase; $d.deferred = @('C:\Users\dsh-probe -> a0-stale-...')
Add-Case 'R48-11' 'A0-CLEANUP' $d 'DEFERRED' 0 'deferred non-empty: postponed, not completed'

$d = New-CleanBase; $d.remainingDirs = @('C:\Users\dsh-probe')
Add-Case 'R48-12' 'A0-CLEANUP' $d 'FAIL' 0 'remainingDirs non-empty'

# 13-14: T-JOB-02 tree reclamation
$d = New-Job02Base; $d.jobPidsAfter = @(101,102)
Add-Case 'R48-13' 'T-JOB-02' $d 'FAIL' 0 'PIDs remain in the job after TerminateJobObject'

$d = New-Job02Base; $d.jobPidsBefore = @()
Add-Case 'R48-14' 'T-JOB-02' $d 'FAIL' 0 'PID list empty before terminate: no tree exercised'

# 15-16: assertion summariser (R48-03)
Add-Case 'R48-15' 'ASSERTIONS' @{ a = $true; b = $false } 'FAIL' 1 'single assertion failure'
Add-Case 'R48-16' 'ASSERTIONS' @{ a = $false; b = $false; c = $true } 'FAIL' 1 'multiple assertion failures'

# ---------------------------------------------------------------- R48-05 negative self-check states
Add-Case 'R48-17' 'T-JOB-02' (New-Job02Base) 'PASS' 0 'normal data passes'
Add-Case 'R48-18' 'ASSERTIONS' @{ a = $true; b = $true; c = $true } 'PASS' 0 'all assertions true'

$d = New-Job02Base; $d.resumeOk = $false
Add-Case 'R48-19' 'T-JOB-02' $d 'NOT_VERIFIED' 0 'condition could not be observed (never resumed)'

Add-Case 'R48-20' 'A0-CLEANUP' (New-CleanBase) 'PASS' 0 'cleanup fully clean'

# ---------------------------------------------------------------- type-safety guards
$d = [pscustomobject]@{ owner = 'DESKTOP-V42JQB9\dsh-probe'; waitResult = 258; exitCode = 259; exitObserved = $false }
Add-Case 'R48-21' 'T-CROSS-01' $d 'NOT_VERIFIED' 0 'WAIT_TIMEOUT / 259 is STILL_ACTIVE'

$d = [pscustomobject]@{ owner = $null; markerSeen = $true; exitCode = 0; exited = $true }
Add-Case 'R48-22' 'T-STDIO-01' $d 'INSUFFICIENT_EVIDENCE' 0 'owner=null is invalid evidence, marker alone cannot pass'

$d = [pscustomobject]@{ owner = 'DESKTOP-V42JQB9\dsh-probe'; markerSeen = 'true'; exitCode = 0; exited = $true }
Add-Case 'R48-23' 'T-STDIO-01' $d 'INSUFFICIENT_EVIDENCE' 0 'markerSeen is the string "true", not a boolean'

$d = [pscustomobject]@{ owner = 'DESKTOP-V42JQB9\dsh-probe'; markerSeen = $true; exitCode = 0; exited = $true }
Add-Case 'R48-24' 'T-STDIO-02' $d 'PASS' 0 'all stdio conditions satisfied with correct types'

Add-Case 'R48-25' 'ASSERTIONS' @{} 'FAIL' 1 'empty assertion set proves nothing'

$d = New-CleanBase; $d.removed = @()
Add-Case 'R48-26' 'A0-CLEANUP' $d 'PASS' 0 'removed may be empty but must be a real collection'

$d = New-CleanBase; $d.profileDirsLeft = 1
Add-Case 'R48-27' 'A0-CLEANUP' $d 'FAIL' 0 'profile folder still in the dsh-probe* namespace'

$d = New-CleanBase; $d.accountDeleted = 'true'
Add-Case 'R48-28' 'A0-CLEANUP' $d 'INSUFFICIENT_EVIDENCE' 0 'accountDeleted as string is not boolean evidence'

# ---------------------------------------------------------------- run
$results = @()
$passCount = 0
foreach ($c in $cases) {
  $verdict = $null
  $exitCode = 0
  switch ($c.Target) {
    'T-JOB-02'   { $verdict = (Judge-Job02   -Detail $c.Input).verdict }
    'A0-CLEANUP' { $verdict = (Judge-Cleanup -Detail $c.Input).verdict }
    'T-CROSS-01' { $verdict = (Judge-Cross01 -Detail $c.Input).verdict }
    'T-STDIO-01' { $verdict = (Judge-Stdio    -Detail $c.Input 'T-STDIO-01').verdict }
    'T-STDIO-02' { $verdict = (Judge-Stdio    -Detail $c.Input 'T-STDIO-02').verdict }
    'ASSERTIONS' {
      $summary  = Get-AssertionSummary -Assertions $c.Input
      $verdict  = $summary.verdict
      $exitCode = Get-AssertionExitCode $summary
    }
    default { throw ('unknown target: ' + $c.Target) }
  }
  $okVerdict = ($verdict -eq $c.ExpectVerdict)
  $okExit    = ($exitCode -eq $c.ExpectExit)
  $ok        = $okVerdict -and $okExit
  if ($ok) { $passCount++ }
  $results += [pscustomobject]@{
    case = $c.Id; target = $c.Target
    expectVerdict = $c.ExpectVerdict; actualVerdict = $verdict
    expectExit = $c.ExpectExit; actualExit = $exitCode
    ok = $ok; note = $c.Note
  }
  Write-Output ('  ' + $(if ($ok) { '[PASS]' } else { '[FAIL]' }) + ' ' + $c.Id +
                ' expect=' + $c.ExpectVerdict + '/' + $c.ExpectExit +
                ' actual=' + $verdict + '/' + $exitCode + '  (' + $c.Note + ')')
}

$allOk = ($passCount -eq $cases.Count)
$report = [ordered]@{
  check        = 'RUNTIME-48 counter-examples (strict typing)'
  stampUtc     = $stamp
  judgeLibrary = $judgePath
  totalCases   = $cases.Count
  passedCases  = $passCount
  allPassed    = $allOk
  results      = $results
}
$jsonPath = Join-Path $ResultDir ('r48-counterexamples-' + $stamp + '.json')
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $jsonPath -Encoding UTF8

$lines = @('# RUNTIME-48 counter-example results', '', ('Generated: ' + $stamp + ' (UTC)'), '',
           ('Cases: ' + $cases.Count + '  Passed: ' + $passCount + '  AllPassed: ' + $allOk), '',
           '| case | target | expected verdict | actual verdict | expected exit | actual exit | result | note |',
           '|---|---|---|---|---|---|---|---|')
foreach ($r in $results) {
  $lines += ('| ' + $r.case + ' | ' + $r.target + ' | ' + $r.expectVerdict + ' | ' + $r.actualVerdict +
             ' | ' + $r.expectExit + ' | ' + $r.actualExit + ' | ' + $(if ($r.ok) { 'PASS' } else { 'FAIL' }) +
             ' | ' + $r.note + ' |')
}
$mdPath = Join-Path $ResultDir ('r48-counterexamples-' + $stamp + '.md')
Set-Content -LiteralPath $mdPath -Value $lines -Encoding UTF8

Write-Output ''
Write-Output ('CounterExamples=' + $passCount + '/' + $cases.Count + ' ' + $(if ($allOk) { 'ALL PASS' } else { 'FAILURES PRESENT' }))
Write-Output ('evidence_json=' + $jsonPath)
Write-Output ('evidence_md=' + $mdPath)

if ($allOk) { exit 0 } else { exit 1 }
