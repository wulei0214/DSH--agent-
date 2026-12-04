#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-46 / RUNTIME-47 evidence verification: re-judges the historical A0
  evidence with the shared judge library and asserts the harness enforces the
  criteria.

.DESCRIPTION
  PART A - historical re-judgment
    Reads every results.jsonl under evidence/a0-probe/<stamp>/ and passes the
    recorded values through r46-judge.ps1. Historical files are opened read-only
    and never modified: a record that lacks a required field is reported as
    INSUFFICIENT_EVIDENCE, never as PASS.

  PART B - harness assertions
    Static assertions that a0-probe-run.ps1 actually enforces the criteria:
      - no -KeepAccount bypass exists
      - T-CROSS-01 requires WAIT_OBJECT_0 + readable exit code == 0 + owner
      - T-STDIO-01/02 require marker + owner + normal exit + exit code 0
      - T-JOB-02 uses QueryInformationJobObject (job PID list), not an
        image-name count, and does not use a fixed sleep as its proof
      - an unreadable job PID list produces NOT VERIFIED, never PASS
      - 259 (STILL_ACTIVE) is never accepted as an exit code

  Exit code: 0 when every PART B assertion holds. Historical verdicts may still be
  INSUFFICIENT / NOT_VERIFIED - that is an expected, reported outcome.
#>
[CmdletBinding()]
param(
  [string]$HarnessPath = (Join-Path $PSScriptRoot 'a0-probe-run.ps1'),
  [string]$EvidenceRoot,
  [string]$ResultDir
)

$ErrorActionPreference = 'Stop'

$judgePath = Join-Path $PSScriptRoot 'r46-judge.ps1'
if (-not (Test-Path -LiteralPath $judgePath)) { throw ('judge library not found: ' + $judgePath) }
. $judgePath

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $EvidenceRoot) { $EvidenceRoot = Join-Path $repoRoot 'evidence\a0-probe' }
if (-not $ResultDir)    { $ResultDir    = Join-Path $repoRoot 'evidence\a0-r46' }
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')

# ---------------------------------------------------------------- PART A
$judged = @()
$runs = @(Get-ChildItem -LiteralPath $EvidenceRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
foreach ($run in $runs) {
  $resultsFile = Join-Path $run.FullName 'results.jsonl'
  if (-not (Test-Path -LiteralPath $resultsFile)) { continue }

  $records = @{}
  foreach ($line in (Get-Content -LiteralPath $resultsFile)) {
    if (-not $line.Trim()) { continue }
    $o = $line | ConvertFrom-Json
    $records[$o.id] = $o
  }
  if ($records.Count -eq 0) { continue }

  $verdicts = Invoke-JudgeRecords -Records $records

  $rows = [ordered]@{}
  foreach ($id in $verdicts.Keys) {
    $v = $verdicts[$id]
    $recorded = if ($records.ContainsKey($id)) { $records[$id].status } else { $null }
    $rows[$id] = [ordered]@{
      recorded = $recorded
      reJudged = $v.verdict
      reason   = $v.reason
      evidence = [ordered]@{}
    }
    foreach ($k in $v.Keys) {
      if ($k -ne 'verdict' -and $k -ne 'reason') { $rows[$id].evidence[$k] = $v[$k] }
    }
  }
  $judged += [pscustomobject][ordered]@{ run = $run.Name; tests = $rows }
}

# ---------------------------------------------------------------- PART B
$text = Get-Content -LiteralPath $HarnessPath -Raw
$assertions = [ordered]@{
  no_keepaccount_bypass =
    -not ($text -match 'KeepAccount')
  finally_cleanup_unconditional =
    ($text -match '\} finally \{[\s\S]{0,400}?if \(\$accountCreated\)[\s\S]{0,200}?Invoke-ProbeCleanup')
  cross01_requires_wait_object_0 =
    ($text -match '\$exitObserved = \(\$waitRc -eq 0\)')
  cross01_rejects_259 =
    ($text -match '\$code -ne 259')
  cross01_requires_zero_exit =
    ($text -match '\$exitObserved -and \$code -eq 0 -and \$ownerOk')
  stdio_requires_owner =
    ($text -match '\$ownOk01\s*=\s*\(\$own01 -like')
  stdio_requires_normal_exit_and_zero =
    ($text -match '\$exited01 -and \$code01 -eq 0 -and \$marker01 -and \$ownOk01')
  stdio02_requires_owner_and_exit =
    ($text -match '\$exited2 -and \$code2 -eq 0 -and \$marker -and \$ownOk2')
  job02_uses_queryinformationjobobject =
    ($text -match 'QueryInformationJobObject')
  job02_no_image_name_count =
    -not ($text -match 'probeCmdBefore')
  job02_no_fixed_sleep_as_proof =
    -not ($text -match 'Start-Sleep -Seconds 3')
  job02_unreadable_list_is_not_verified =
    (($text -match '-not \$listOk') -and ($text -match 'NOT VERIFIED'))
  job02_checks_still_alive_pids =
    ($text -match '\$stillAlive')
  resume_thread_result_validated =
    ($text -match '\$resumeOk = \(\$resumePrev -ne \[uint32\]::MaxValue\)')
}
# R48-03: use the shared summariser. `-not @(...)` is a single-value operation in
# PowerShell, so a set containing one false entry could be reported as passing.
$assertionSummary = Get-AssertionSummary -Assertions $assertions
$assertionsPassed = ($assertionSummary.verdict -eq 'PASS')

# ---------------------------------------------------------------- report
$report = [ordered]@{
  check        = 'RUNTIME-46/47 evidence consistency'
  stampUtc     = $stamp
  harness      = $HarnessPath
  judgeLibrary = $judgePath
  partA_historicalReJudgment = $judged
  partB_harnessAssertions = $assertions
  partB_allPassed = $assertionsPassed
  partB_summary   = $assertionSummary
}
$jsonPath = Join-Path $ResultDir ('r46-verify-' + $stamp + '.json')
$report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $jsonPath -Encoding UTF8

$lines = @('# A0 historical evidence re-judgment (RUNTIME-46 / RUNTIME-47 judge)', '',
           ('Generated: ' + $stamp + ' (UTC)'), '',
           'Read-only: the historical results.jsonl files were not modified.', '')
foreach ($row in $judged) {
  $lines += ('## Run `' + $row.run + '`')
  $lines += ''
  $lines += '| test | recorded | re-judged | why |'
  $lines += '|---|---|---|---|'
  foreach ($k in $row.tests.Keys) {
    $t = $row.tests[$k]
    $lines += ('| ' + $k + ' | ' + $t.recorded + ' | **' + $t.reJudged + '** | ' + $t.reason + ' |')
  }
  $lines += ''
}
$lines += '## Harness assertions (PART B)'
$lines += ''
$lines += '| assertion | result |'
$lines += '|---|---|'
foreach ($k in $assertions.Keys) {
  $lines += ('| ' + $k + ' | ' + $(if ($assertions[$k]) { 'PASS' } else { 'FAIL' }) + ' |')
}
$lines += ''
$lines += ('Overall harness assertions: ' + $(if ($assertionsPassed) { 'ALL PASS' } else { 'FAILURES PRESENT' }))
$mdPath = Join-Path $ResultDir ('r46-verify-' + $stamp + '.md')
Set-Content -LiteralPath $mdPath -Value $lines -Encoding UTF8

Write-Output ('R46-Verification asserts=' + $(if ($assertionsPassed) { 'PASS' } else { 'FAIL' }))
foreach ($k in $assertions.Keys) {
  Write-Output ('  ' + $(if ($assertions[$k]) { '[PASS]' } else { '[FAIL]' }) + ' ' + $k)
}
Write-Output ''
Write-Output 'Re-judged historical runs:'
foreach ($row in $judged) {
  $summary = @()
  foreach ($k in $row.tests.Keys) { $summary += ($k + '=' + $row.tests[$k].reJudged) }
  Write-Output ('  ' + $row.run + ' : ' + ($summary -join ', '))
}
Write-Output ''
Write-Output ('evidence_json=' + $jsonPath)
Write-Output ('evidence_md=' + $mdPath)

exit (Get-AssertionExitCode $assertionSummary)
