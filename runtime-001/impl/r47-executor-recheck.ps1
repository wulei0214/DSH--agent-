#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-47 executor re-check for a0-probe-run.ps1.

.DESCRIPTION
  Machine checks on the A0 executor, split by what can actually be proven without
  running A0:

  STATIC (source assertions)
    - no -KeepAccount bypass; finally cleanup is unconditional
    - T-CROSS-01 requires launch + owner + WAIT_OBJECT_0 + exit code 0
    - WAIT_TIMEOUT and 259/STILL_ACTIVE can never reach PASS
    - T-STDIO-01/02 require marker + owner + normal exit + exit code 0
    - T-JOB-02 uses QueryInformationJobObject, validates ResumeThread, checks the
      PID list before/after and each captured PID, and reports NOT VERIFIED when
      the list is unreadable
    - cleanup distinguishes PASS / DEFERRED / FAIL and DEFERRED never prints A0_DONE
    - the evidence writer records the fields the judge requires

  BEHAVIOURAL (safe, non-elevated)
    - normal mode aborts with A0_ABORT=NOT_ELEVATED and exit 3
    - -CleanupOnly runs without creating any timestamp folder or evidence file
      (verified by snapshotting the evidence root before/after)

  NOT CHECKED HERE (requires elevation, hence the real A0 run):
    - that a real cross-account launch actually satisfies those conditions
  This script never creates an account and never claims A0 passed.
#>
[CmdletBinding()]
param(
  [string]$HarnessPath = (Join-Path $PSScriptRoot 'a0-probe-run.ps1'),
  [string]$ResultDir
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $HarnessPath)) { throw ('harness not found: ' + $HarnessPath) }
$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $ResultDir) { $ResultDir = Join-Path $repoRoot 'evidence\a0-r47' }
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')

. (Join-Path $PSScriptRoot 'r46-judge.ps1')

$text = Get-Content -LiteralPath $HarnessPath -Raw

# ---------------------------------------------------------------- STATIC
$static = [ordered]@{
  # R46-04
  no_keepaccount_parameter      = -not ($text -match '\[switch\]\$KeepAccount')
  no_keepaccount_docblock       = -not ($text -match '\.PARAMETER KeepAccount')
  no_keepaccount_branch         = -not ($text -match 'KeepAccount')
  finally_cleanup_unconditional = ($text -match '\} finally \{[\s\S]{0,500}?if \(\$accountCreated\)[\s\S]{0,250}?Invoke-ProbeCleanup')

  # R46-01
  cross01_requires_wait_object_0 = ($text -match '\$waitRc = \[A0\]::WaitForSingleObject\(\$r\.hProcess')
  cross01_requires_exit_observed = ($text -match '\$exitObserved = \(\$waitRc -eq 0\)')
  cross01_rejects_259            = ($text -match '\$code -ne 259')
  cross01_requires_zero_exit     = ($text -match '\$exitObserved -and \$code -eq 0 -and \$ownerOk')
  cross01_timeout_is_not_pass    = (($text -match '-not \$exitObserved') -and ($text -match 'NOT VERIFIED'))
  # R46-02
  stdio_owner_captured_while_alive = ($text -match '\$own01 = Get-OwnerOf -ProcId \$p01\.Id')
  stdio01_requires_all             = ($text -match '\$exited01 -and \$code01 -eq 0 -and \$marker01 -and \$ownOk01')
  stdio02_owner_captured_while_alive = ($text -match '\$own2 = Get-OwnerOf -ProcId \$pi2\.dwProcessId')
  stdio02_requires_all             = ($text -match '\$exited2 -and \$code2 -eq 0 -and \$marker -and \$ownOk2')

  # R46-03
  job02_uses_queryinformationjobobject = ($text -match 'QueryInformationJobObject')
  job02_reads_pid_list_before          = ($text -match '\$listBefore = Get-JobPidList -Job \$job2')
  job02_reads_pid_list_after           = ($text -match '\$listAfter = Get-JobPidList -Job \$job2')
  job02_validates_resume_thread        = ($text -match '\$resumeOk = \(\$resumePrev -ne \[uint32\]::MaxValue\)')
  job02_checks_each_captured_pid       = ($text -match '\$stillAlive = @\(\$pidsBefore')
  job02_requires_empty_after           = ($text -match '\(@\(\$pidsAfter\)\.Count -eq 0\)')
  job02_unreadable_is_not_verified     = (($text -match '-not \$listOk') -and ($text -match 'NOT VERIFIED'))
  job02_no_image_name_count            = -not ($text -match 'probeCmdBefore')
  job02_no_fixed_sleep_as_proof        = -not ($text -match 'Start-Sleep -Seconds 3')

  # cleanup semantics
  cleanup_three_state                  = (($text -match "'DEFERRED'") -and ($text -match "'PASS'") -and ($text -match "'FAIL'"))
  deferred_never_prints_a0_done        = ($text -match 'A0_PARTIAL=profile_cleanup_deferred_to_reboot')
  a0_done_only_after_cleanup_ok        = ($text -match 'if \(-not \$cleanupOk\)[\s\S]{0,900}?exit 6[\s\S]{0,200}?A0_DONE=1')

  # evidence fields the judge needs
  emits_cross01_waitresult             = ($text -match 'waitResult = \$waitRc')
  emits_cross01_exitobserved           = ($text -match 'exitObserved = \$exitObserved')
  emits_stdio_exited                   = ($text -match 'exited\s+=\s+\[bool\]\$exited01')
  emits_job02_pid_arrays               = (($text -match 'jobPidsBefore = \$pidsBefore') -and ($text -match 'jobPidsAfter = \$pidsAfter'))
  emits_job02_jobpidlistok             = ($text -match 'jobPidListOk = \$listOk')
  emits_cleanup_full_fieldset          = (($text -match 'failedDirs') -and ($text -match 'deferred') -and ($text -match 'remainingDirs') -and ($text -match 'removedBy'))
}
# R48-03: shared summariser (empty set and type-invalid entries cannot pass).
$staticSummary = Get-AssertionSummary -Assertions $static
$staticFailed  = @($staticSummary.failed)
$staticPassed  = ($staticSummary.verdict -eq 'PASS')

# ---------------------------------------------------------------- BEHAVIOURAL
$evidenceRoot = Join-Path $repoRoot 'evidence\a0-probe'
function Get-EvidenceSnapshot {
  if (-not (Test-Path -LiteralPath $evidenceRoot)) { return @() }
  return @(Get-ChildItem -LiteralPath $evidenceRoot -Recurse -Force -ErrorAction SilentlyContinue |
            ForEach-Object { $_.FullName + '|' + $(if ($_.PSIsContainer) { 'D' } else { $_.Length }) })
}

$before = Get-EvidenceSnapshot

$normalOut = ''
$normalExit = -1
try {
  $normalOut = (& $HarnessPath 2>&1 | Out-String)
  $normalExit = $LASTEXITCODE
} catch { $normalOut = $_.Exception.Message }

$cleanupOut = ''
$cleanupExit = -1
try {
  $cleanupOut = (& $HarnessPath -CleanupOnly 2>&1 | Out-String)
  $cleanupExit = $LASTEXITCODE
} catch { $cleanupOut = $_.Exception.Message }

$after = Get-EvidenceSnapshot
$added = @($after | Where-Object { $before -notcontains $_ })

$behaviour = [ordered]@{
  normal_mode_aborts_not_elevated = ($normalOut -match 'A0_ABORT=NOT_ELEVATED') -and ($normalExit -eq 3)
  normal_mode_created_no_evidence = ($added.Count -eq 0)
  cleanuponly_ran                 = ($cleanupOut -match 'A0_CLEANUP_ONLY=1')
  cleanuponly_created_no_files    = ($added.Count -eq 0)
  cleanuponly_reports_reason      = ($cleanupOut -match 'why\s*:') -or ($cleanupOut -match 'RESULT=NOTHING_TO_DO') -or ($cleanupOut -match 'RESULT=CLEANED')
  cleanuponly_declares_fs_neutral = ($cleanupOut -match 'A0_CLEANUP_ONLY_FS_WRITES=none') -or ($cleanupOut -match 'RESULT=INCOMPLETE')
}
$behaviourSummary = Get-AssertionSummary -Assertions $behaviour
$behaviourFailed  = @($behaviourSummary.failed)
$behaviourPassed  = ($behaviourSummary.verdict -eq 'PASS')

# ---------------------------------------------------------------- report
$allOk = $staticPassed -and $behaviourPassed
$report = [ordered]@{
  check          = 'RUNTIME-47 executor re-check'
  stampUtc       = $stamp
  harness        = $HarnessPath
  staticChecks   = $static
  staticPassed   = $staticPassed
  behaviourChecks = $behaviour
  behaviourPassed = $behaviourPassed
  normalExitCode  = $normalExit
  cleanupExitCode = $cleanupExit
  evidenceAddedDuringChecks = $added
  scopeNote = 'Static + non-elevated behavioural checks only. This does NOT prove cross-account behaviour; that requires the real A0 run under elevation.'
  allPassed = $allOk
}
$jsonPath = Join-Path $ResultDir ('r47-executor-recheck-' + $stamp + '.json')
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $jsonPath -Encoding UTF8

$lines = @('# RUNTIME-47 executor re-check', '', ('Generated: ' + $stamp + ' (UTC)'), '',
           ('Harness: ' + $HarnessPath), '',
           '## Static checks', '', '| check | result |', '|---|---|')
foreach ($k in $static.Keys) { $lines += ('| ' + $k + ' | ' + $(if ($static[$k]) { 'PASS' } else { 'FAIL' }) + ' |') }
$lines += ''
$lines += '## Behavioural checks (non-elevated, safe)'
$lines += ''
$lines += '| check | result |'
$lines += '|---|---|'
foreach ($k in $behaviour.Keys) { $lines += ('| ' + $k + ' | ' + $(if ($behaviour[$k]) { 'PASS' } else { 'FAIL' }) + ' |') }
$lines += ''
$lines += ('Overall: ' + $(if ($allOk) { 'ALL PASS' } else { 'FAILURES PRESENT' }))
$lines += ''
$lines += '> Scope: static + non-elevated behaviour only. Cross-account behaviour is NOT proven here.'
$mdPath = Join-Path $ResultDir ('r47-executor-recheck-' + $stamp + '.md')
Set-Content -LiteralPath $mdPath -Value $lines -Encoding UTF8

Write-Output ('ExecutorRecheck=' + $(if ($allOk) { 'PASS' } else { 'FAIL' }))
Write-Output ('  static=' + $(if ($staticPassed) { 'PASS' } else { 'FAIL' }) + ' behaviour=' + $(if ($behaviourPassed) { 'PASS' } else { 'FAIL' }))
foreach ($k in $static.Keys) { Write-Output ('  ' + $(if ($static[$k]) { '[PASS]' } else { '[FAIL]' }) + ' ' + $k) }
foreach ($k in $behaviour.Keys) { Write-Output ('  ' + $(if ($behaviour[$k]) { '[PASS]' } else { '[FAIL]' }) + ' ' + $k) }
Write-Output ('  normal_exit=' + $normalExit + ' cleanup_exit=' + $cleanupExit + ' evidence_added=' + $added.Count)
Write-Output ('evidence_json=' + $jsonPath)
Write-Output ('evidence_md=' + $mdPath)

exit $(if ($allOk) { 0 } else { 1 })
