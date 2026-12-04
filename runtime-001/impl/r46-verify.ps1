#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-46 verification: re-judges the historical A0 evidence against the
  stricter criteria and asserts the harness enforces them.

.DESCRIPTION
  Two parts, both machine-produced:

  PART A - historical re-judgment
    Reads every results.jsonl under evidence/a0-probe/<stamp>/ and applies the
    new criteria to the RECORDED values only. It never edits or "improves" the
    historical evidence: a record that lacks the required fields is reported as
    INSUFFICIENT EVIDENCE, not as PASS.

  PART B - harness assertions
    Static assertions that a0-probe-run.ps1 actually enforces the criteria:
      - no -KeepAccount bypass exists
      - T-CROSS-01 requires WAIT_OBJECT_0 + readable exit code == 0 + owner
      - T-STDIO-01/02 require marker + owner + normal exit + exit code 0
      - T-JOB-02 uses QueryInformationJobObject (job PID list), not an
        image-name count, and has no fixed sleep as its proof
      - an unreadable job PID list produces NOT VERIFIED, never PASS
      - 259 (STILL_ACTIVE) is never accepted as an exit code

  Exit code: 0 when every assertion holds (historical judgments may still be
  INSUFFICIENT - that is an expected, reported outcome, not a failure).
#>
[CmdletBinding()]
param(
  [string]$HarnessPath = (Join-Path $PSScriptRoot 'a0-probe-run.ps1'),
  [string]$EvidenceRoot,
  [string]$ResultDir
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $EvidenceRoot) { $EvidenceRoot = Join-Path $repoRoot 'evidence\a0-probe' }
if (-not $ResultDir)    { $ResultDir    = Join-Path $repoRoot 'evidence\a0-r46' }
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')

# ---------------------------------------------------------------- helpers
function Get-DetailValue {
  param($Detail, [string]$Key)
  if ($null -eq $Detail) { return $null }
  $p = $Detail.PSObject.Properties[$Key]
  if ($null -eq $p) { return $null }
  return $p.Value
}

function Test-OwnerIsProbe {
  param($Owner)
  return ($null -ne $Owner) -and ($Owner -like '*dsh-probe')
}

$judged = @()

# ---------------------------------------------------------------- PART A
$runs = @(Get-ChildItem -LiteralPath $EvidenceRoot -Directory -ErrorAction SilentlyContinue |
          Sort-Object Name)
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

  $row = [ordered]@{ run = $run.Name; tests = [ordered]@{} }

  # --- T-CROSS-01 (R46-01)
  if ($records.ContainsKey('T-CROSS-01')) {
    $rec = $records['T-CROSS-01']; $d = $rec.detail
    $ownerOk  = Test-OwnerIsProbe (Get-DetailValue $d 'owner')
    $waitRc   = Get-DetailValue $d 'waitResult'
    $exitObs  = Get-DetailValue $d 'exitObserved'
    $exitCode = Get-DetailValue $d 'exitCode'
    if ($null -eq $exitCode) { $exitCode = Get-DetailValue $d 'rawExitCode' }
    $hasWait = ($null -ne $waitRc)
    $judgedStatus =
      if (-not $hasWait) { 'INSUFFICIENT_EVIDENCE' }
      elseif (($waitRc -ne 0) -or (-not $exitObs)) { 'NOT_VERIFIED' }
      elseif ($exitCode -ne 0) { 'FAIL' }
      elseif (-not $ownerOk) { 'INSUFFICIENT_EVIDENCE' }
      else { 'PASS' }
    $row.tests['T-CROSS-01'] = [ordered]@{
      recorded = $rec.status; reJudged = $judgedStatus
      owner = (Get-DetailValue $d 'owner'); ownerIsProbe = $ownerOk
      waitResult = $waitRc; exitObserved = $exitObs; exitCode = $exitCode
      reason =
        if (-not $hasWait) { 'no waitResult recorded: exit state was never observed' }
        elseif (($waitRc -ne 0) -or (-not $exitObs)) { 'WAIT_TIMEOUT / exit code not observed; 259 is STILL_ACTIVE, not an exit code' }
        elseif ($exitCode -ne 0) { 'non-zero exit code' }
        elseif (-not $ownerOk) { 'owner not captured as dsh-probe' }
        else { 'all criteria met' }
    }
  }

  # --- T-STDIO-01 / T-STDIO-02 (R46-02)
  foreach ($id in @('T-STDIO-01','T-STDIO-02')) {
    if (-not $records.ContainsKey($id)) { continue }
    $rec = $records[$id]; $d = $rec.detail
    $ownerOk  = Test-OwnerIsProbe (Get-DetailValue $d 'owner')
    $marker   = Get-DetailValue $d 'markerSeen'
    $exitCode = Get-DetailValue $d 'exitCode'
    $exited   = Get-DetailValue $d 'exited'
    $judgedStatus =
      if (-not $ownerOk) { 'INSUFFICIENT_EVIDENCE' }
      elseif ($null -eq $exited) { 'INSUFFICIENT_EVIDENCE' }
      elseif (-not $exited) { 'NOT_VERIFIED' }
      elseif (($exitCode -ne 0) -or (-not $marker)) { 'FAIL' }
      else { 'PASS' }
    $row.tests[$id] = [ordered]@{
      recorded = $rec.status; reJudged = $judgedStatus
      owner = (Get-DetailValue $d 'owner'); ownerIsProbe = $ownerOk
      markerSeen = $marker; exitCode = $exitCode; exited = $exited
      reason =
        if (-not $ownerOk) { 'owner is null / not dsh-probe: a captured marker alone cannot prove cross-account stdio' }
        elseif ($null -eq $exited) { 'normal-exit state was not recorded' }
        elseif (-not $exited) { 'process did not exit normally' }
        elseif (($exitCode -ne 0) -or (-not $marker)) { 'non-zero exit code or marker missing' }
        else { 'all criteria met' }
    }
  }

  # --- T-JOB-01
  if ($records.ContainsKey('T-JOB-01')) {
    $rec = $records['T-JOB-01']; $d = $rec.detail
    $ownerOk = Test-OwnerIsProbe (Get-DetailValue $d 'owner')
    $assign  = Get-DetailValue $d 'assignOk'
    $inJob   = Get-DetailValue $d 'isInJob'
    $term    = Get-DetailValue $d 'terminateJobOk'
    $wait    = Get-DetailValue $d 'waitAfterTerminate'
    $judgedStatus =
      if (-not $ownerOk) { 'INSUFFICIENT_EVIDENCE' }
      elseif ($assign -and $inJob -and $term -and ($wait -eq 0)) { 'PASS' }
      else { 'FAIL' }
    $row.tests['T-JOB-01'] = [ordered]@{
      recorded = $rec.status; reJudged = $judgedStatus
      owner = (Get-DetailValue $d 'owner'); ownerIsProbe = $ownerOk
      assignOk = $assign; isInJob = $inJob; terminateJobOk = $term; waitAfterTerminate = $wait
      reason = if (-not $ownerOk) { 'owner not captured as dsh-probe' } else { 'assign/inJob/terminate/wait checked' }
    }
  }

  # --- T-JOB-02 (R46-03)
  if ($records.ContainsKey('T-JOB-02')) {
    $rec = $records['T-JOB-02']; $d = $rec.detail
    $hasList = ($null -ne (Get-DetailValue $d 'jobPidsBefore')) -or
               ($null -ne (Get-DetailValue $d 'jobPidListOk'))
    $resumeOk = Get-DetailValue $d 'resumeOk'
    $judgedStatus =
      if (-not $hasList) { 'INSUFFICIENT_EVIDENCE' }
      elseif ($null -eq $resumeOk) { 'INSUFFICIENT_EVIDENCE' }
      elseif (-not $resumeOk) { 'NOT_VERIFIED' }
      else { 'PASS' }
    $row.tests['T-JOB-02'] = [ordered]@{
      recorded = $rec.status; reJudged = $judgedStatus
      jobPidsBefore = Get-DetailValue $d 'jobPidsBefore'
      jobPidsAfter  = Get-DetailValue $d 'jobPidsAfter'
      probeCmdBefore = Get-DetailValue $d 'probeCmdBefore'
      probeCmdAfter  = Get-DetailValue $d 'probeCmdAfter'
      resumeOk = $resumeOk
      reason =
        if (-not $hasList) { 'no job PID list: tree coverage was measured by an image-name count only, which cannot prove all descendants were reclaimed' }
        elseif ($null -eq $resumeOk) { 'ResumeThread result not recorded' }
        elseif (-not $resumeOk) { 'ResumeThread failed' }
        else { 'job PID list present' }
    }
  }

  # --- T-REC-01
  if ($records.ContainsKey('T-REC-01')) {
    $rec = $records['T-REC-01']; $d = $rec.detail
    $ident = Get-DetailValue $d 'identity'
    $ownerOk = Test-OwnerIsProbe (Get-DetailValue $ident 'owner')
    $alive   = Get-DetailValue $ident 'capturedWhileAlive'
    $row.tests['T-REC-01'] = [ordered]@{
      recorded = $rec.status
      reJudged = if ($ownerOk -and $alive) { 'PASS' } else { 'INSUFFICIENT_EVIDENCE' }
      owner = (Get-DetailValue $ident 'owner')
      capturedWhileAlive = $alive
      reason = if ($ownerOk -and $alive) { 'triple captured while alive with probe owner' } else { 'identity triple incomplete' }
    }
  }

  # --- A0-CLEANUP: re-derived from the recorded fields, not from the label.
  # A run that deleted the account but left the profile folder was never a
  # cleanup PASS, whatever the old label said.
  if ($records.ContainsKey('A0-CLEANUP')) {
    $rec = $records['A0-CLEANUP']; $d = $rec.detail
    $acctDel     = Get-DetailValue $d 'accountDeleted'
    $dirsLeft    = Get-DetailValue $d 'profileDirsLeft'
    $profRemoved = Get-DetailValue $d 'profileRemoved'
    $profExisted = Get-DetailValue $d 'profileDirExisted'
    $reJudged =
      if ($null -eq $acctDel) { 'INSUFFICIENT_EVIDENCE' }
      elseif (-not $acctDel) { 'FAIL' }
      elseif (($null -ne $dirsLeft) -and ($dirsLeft -gt 0)) { 'FAIL' }
      elseif (($null -ne $profExisted) -and $profExisted -and ($profRemoved -eq $false)) { 'FAIL' }
      elseif ($null -eq $dirsLeft) { 'INSUFFICIENT_EVIDENCE' }
      else { 'PASS' }
    $row.tests['A0-CLEANUP'] = [ordered]@{
      recorded = $rec.status; reJudged = $reJudged
      accountDeleted = $acctDel
      profileDirsLeft = $dirsLeft
      profileDirExisted = $profExisted
      profileRemoved = $profRemoved
      failedDirs = Get-DetailValue $d 'failedDirs'
      reason =
        if ($null -eq $acctDel) { 'account deletion state not recorded' }
        elseif (-not $acctDel) { 'account was not deleted' }
        elseif (($null -ne $dirsLeft) -and ($dirsLeft -gt 0)) { 'profile folder(s) left behind: not a cleanup PASS' }
        elseif (($null -eq $dirsLeft) -and ($profRemoved -eq $false)) { 'profile folder was not removed' }
        elseif ($null -eq $dirsLeft) { 'no profile-folder outcome recorded' }
        else { 'account deleted and no profile folder left' }
    }
  }

  $judged += [pscustomobject]$row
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
$assertionsPassed = -not @($assertions.Values | Where-Object { -not $_ })

# ---------------------------------------------------------------- report
$report = [ordered]@{
  check        = 'RUNTIME-46 evidence consistency'
  stampUtc     = $stamp
  harness      = $HarnessPath
  partA_historicalReJudgment = $judged
  partB_harnessAssertions = $assertions
  partB_allPassed = $assertionsPassed
}
$jsonPath = Join-Path $ResultDir ('r46-verify-' + $stamp + '.json')
$report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $jsonPath -Encoding UTF8

# Human-readable table
$lines = @('# RUNTIME-46 re-judgment of historical A0 evidence', '', "Generated: $stamp (UTC)", '')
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

if ($assertionsPassed) { exit 0 } else { exit 1 }
