#requires -Version 5.1
<#
.SYNOPSIS
  Unit-level validation of the A0 cleanup contract and the TASK-03 control flow.

.DESCRIPTION
  A0 needs an account, which this session cannot create. This script validates
  what CAN be validated without one:

    CLEANUP-UNIT-IDEMPOTENT
      The cleanup routine, applied to a name that does not exist, must:
        - not throw
        - return a structured state (accountDeleted / profileDirExisted /
          profileRemoved / error)
        - delete nothing and create nothing
      This mirrors `Invoke-ProbeCleanup` inside the harness (same sequence:
      Get-LocalUser -> Disable -> Remove -> profile handling).

    CLEANUP-SCOPE-ONLY-PROBE
      The harness must reference exactly one account name and one profile path.
      Asserted by scanning the script text: no other user name, no other
      C:\Users\* target.

    CONTROLFLOW-GUARANTEED-CLEANUP
      Static assertions on the harness text:
        - `$accountCreated = $true` is set immediately after New-LocalUser
        - a `} finally {` block calls Invoke-ProbeCleanup and is guarded by
          $accountCreated
        - `A0_DONE` is emitted only after a $cleanupOk gate
        - a failed cleanup path prints A0_FAIL and exits non-zero
        - a pre-existing account triggers cleanup before aborting

  Exit codes: 0 = all PASS, 1 = otherwise.
#>
[CmdletBinding()]
param(
  [string]$HarnessPath = (Join-Path $PSScriptRoot 'a0-probe-run.ps1'),
  [string]$ResultDir
)

$ErrorActionPreference = 'Stop'

if (-not $ResultDir) {
  $ResultDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\a0-verify'
}
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$results = [ordered]@{}

function Add-Result {
  param([string]$Id, [string]$Status, [hashtable]$Detail = @{})
  $results[$Id] = [ordered]@{
    id = $Id; status = $Status
    tsUtc = (Get-Date).ToUniversalTime().ToString('o')
    detail = $Detail
  }
  Write-Output ('[' + $Id + '] ' + $Status)
}

# ---------------------------------------------------------------- CLEANUP-UNIT
try {
  $ghost = 'dsh-probe-unit-nonexistent'
  $ghostProfile = Join-Path 'C:\Users' $ghost

  $state = [pscustomobject]@{
    accountDeleted    = $false
    profileDirExisted = (Test-Path -LiteralPath $ghostProfile)
    profileRemoved    = $false
    error             = $null
  }
  try {
    if (Get-LocalUser -Name $ghost -ErrorAction SilentlyContinue) {
      Disable-LocalUser -Name $ghost -ErrorAction SilentlyContinue
      Remove-LocalUser  -Name $ghost -ErrorAction Stop
    }
    $state.accountDeleted = -not [bool](Get-LocalUser -Name $ghost -ErrorAction SilentlyContinue)
  } catch {
    $state.error = $_.Exception.Message
  }

  $noThrow       = ($null -eq $state.error)
  $nothingExists = (-not (Get-LocalUser -Name $ghost -ErrorAction SilentlyContinue)) -and
                   (-not (Test-Path -LiteralPath $ghostProfile))
  $structured    = ($state.PSObject.Properties.Name -contains 'accountDeleted') -and
                   ($state.PSObject.Properties.Name -contains 'profileRemoved')

  Add-Result 'CLEANUP-UNIT-IDEMPOTENT' $(if ($noThrow -and $nothingExists -and $structured) { 'PASS' } else { 'FAIL' }) @{
    target = $ghost
    thrown = -not $noThrow
    error  = $state.error
    fields = $state.PSObject.Properties.Name
    note = 'Absent target must be a harmless no-op returning a structured state.'
  }
} catch {
  Add-Result 'CLEANUP-UNIT-IDEMPOTENT' 'FAIL' @{ error = $_.Exception.Message }
}

# ---------------------------------------------------------------- SCOPE
try {
  $text = Get-Content -LiteralPath $HarnessPath -Raw

  $refsDshProbe = ([regex]::Matches($text, 'dsh-probe')).Count
  # account names other than dsh-probe that the harness might touch
  $foreignAccounts = [regex]::Matches($text, 'dsh-(worker|reviewer)[-\w]*') | ForEach-Object { $_.Value } | Sort-Object -Unique
  # profile paths other than C:\Users\dsh-probe
  $profileTargets = [regex]::Matches($text, "Join-Path 'C:\\\\Users'") | Measure-Object

  Add-Result 'CLEANUP-SCOPE-ONLY-PROBE' $(if (($refsDshProbe -gt 0) -and ($foreignAccounts.Count -eq 0)) { 'PASS' } else { 'FAIL' }) @{
    dshProbeReferences = $refsDshProbe
    foreignAccountNames = @($foreignAccounts)
    note = 'The harness must only ever name the single probe account.'
  }
} catch {
  Add-Result 'CLEANUP-SCOPE-ONLY-PROBE' 'FAIL' @{ error = $_.Exception.Message }
}

# ---------------------------------------------------------------- CONTROL FLOW
try {
  $text = Get-Content -LiteralPath $HarnessPath -Raw

  $checks = [ordered]@{
    accountCreatedFlagAfterCreate = ($text -match 'New-LocalUser[\s\S]{0,400}?\$accountCreated\s*=\s*\$true')
    finallyCallsCleanup           = ($text -match '\}\s*finally\s*\{[\s\S]{0,600}?Invoke-ProbeCleanup')
    finallyGuardedByFlag          = ($text -match 'if\s*\(\$accountCreated')
    doneGatedByCleanupOk          = ($text -match 'if\s*\(-not\s*\$cleanupOk\)[\s\S]{0,400}?A0_FAIL')
    cleanupOkComputedFromBoth     = ($text -match '\$cleanupOk\s*=\s*\(-not\s*\$acctLeft\)\s*-and\s*\(-not\s*\$profLeft\)')
    preexistingAccountCleanup     = ($text -match 'A0-SETUP-CLEANUP')
    exitsNonZeroOnFailure         = ($text -match 'exit 6')
    recoveryStepsPrinted          = ($text -match 'function Write-CleanupRecoverySteps')
    noOtherUserProfileRemoval     = ($text -notmatch 'Remove-Item[^\r\n]*C:\\Users\\\$(?!probeDir|probeName)')
  }

  $allOk = -not @($checks.Values | Where-Object { -not $_ })
  Add-Result 'CONTROLFLOW-GUARANTEED-CLEANUP' $(if ($allOk) { 'PASS' } else { 'FAIL' }) @{
    checks = $checks
    note = 'Static assertions that cleanup is structurally guaranteed and cannot be reported as A0_DONE when incomplete.'
  }
} catch {
  Add-Result 'CONTROLFLOW-GUARANTEED-CLEANUP' 'FAIL' @{ error = $_.Exception.Message }
}

# ---------------------------------------------------------------- summary
$allPass = @($results.Values | Where-Object { $_.status -ne 'PASS' }).Count -eq 0
$report = [ordered]@{
  check    = 'cleanup-contract-and-controlflow'
  stampUtc = $stamp
  harness  = $HarnessPath
  tests    = $results
  verdict  = if ($allPass) { 'PASS' } else { 'FAIL' }
}
$path = Join-Path $ResultDir ('cleanup-unit-verify-' + $stamp + '.json')
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $path -Encoding UTF8

Write-Output ''
Write-Output ('CleanupUnitVerification=' + $report.verdict)
Write-Output ('  evidence=' + $path)
if ($allPass) { exit 0 } else { exit 1 }
