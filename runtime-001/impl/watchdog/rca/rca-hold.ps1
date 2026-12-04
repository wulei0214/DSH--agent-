#requires -Version 5.1
<#
.SYNOPSIS
  RCA holder: opens the NAMED job early, holds the handle across Main's death,
  then re-reads membership and (optionally) terminates.

.DESCRIPTION
  Diagnostic only. Answers the decisive question:
    "if a second process holds a handle to the named job, does the job survive
     a Main crash, and are the worker pids still enumerable + killable?"
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$EvidenceDir,
  [Parameter(Mandatory = $true)][string]$JobName,
  [Parameter(Mandatory = $true)][int]$MainPid,
  [int]$FingerprintLimit = 777,
  [int]$WaitMainGoneSeconds = 60,
  [int]$OpenRetrySeconds = 20,
  [switch]$Terminate
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'rca-lib.ps1')

New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$path = Join-Path $EvidenceDir 'rca-hold.json'

$ev = [ordered]@{
  role = 'rca-holder'
  holderPid = $PID
  holderTriple = Get-RcaTriple -ProcId $PID
  jobName = $JobName
  fingerprintExpected = $FingerprintLimit
  openAttempts = @()
  open = $null
  identity = [ordered]@{ fingerprintMatch = $null; membershipMatch = $null; proven = $null; basis = @() }
  mainPidsObserved = @()          # what Main recorded, read back from Main's own evidence
  whileMainAlive = $null
  mainGone = $null
  afterMainDeath = @()
  terminate = $null
  afterTerminate = @()
  perPid = @()
}
function Save { Write-RcaJson -Path $path -Object $ev | Out-Null }
Save

# ---- open with retry (the job appears as soon as Main created it)
$deadline = (Get-Date).AddSeconds($OpenRetrySeconds)
$job = [IntPtr]::Zero
while ((Get-Date) -lt $deadline) {
  $job = [RCA]::OpenJobObjectW([RCA]::JOB_OBJECT_ALL_ACCESS, $false, $JobName)
  $w = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
  $ev.openAttempts += [ordered]@{ t = (Get-Date).ToUniversalTime().ToString('o'); ok = ($job -ne [IntPtr]::Zero); win32 = $w }
  if ($job -ne [IntPtr]::Zero) { break }
  Start-Sleep -Milliseconds 100
}
if ($job -eq [IntPtr]::Zero) {
  Save
  Write-Output 'RCA_HOLD_OPEN=FAILED'
  Write-Output ('RCA_EVIDENCE=' + $path)
  exit 5
}
$ev.open = [ordered]@{ ok = $true; handle = $job.ToString(); attempts = $ev.openAttempts.Count }
Save

# ---- identity while Main is still alive
$fp = Get-RcaJobFingerprint -Job $job
$lis = Get-RcaJobPidList -Job $job
$triples = @(); foreach ($p in @($lis.pids)) { $triples += (Get-RcaTriple -ProcId ([int]$p)) }
$ev.whileMainAlive = [ordered]@{
  t = (Get-Date).ToUniversalTime().ToString('o')
  listOk = $lis.ok; pids = @($lis.pids); count = @($lis.pids).Count; triples = $triples; error = $lis.error
  fingerprint = $fp
}

# cross-check against what Main itself recorded
$mainEv = Join-Path $EvidenceDir 'rca-main.json'
if (Test-Path -LiteralPath $mainEv) {
  try {
    $m = Get-Content -LiteralPath $mainEv -Raw | ConvertFrom-Json
    foreach ($w2 in @($m.workers)) { if ($w2.pid) { $ev.mainPidsObserved += [int]$w2.pid } }
    $snapPids = @()
    foreach ($s in @($m.snapshots)) { if (@($s.pids).Count -gt 0) { $snapPids = @($s.pids); break } }
    $ev.mainPidsObserved = @($snapPids)
    $ev.identity.basis += ('main recorded job pids: ' + ($snapPids -join ','))
  } catch { $ev.identity.basis += 'main evidence unreadable' }
}

$fpMatch = $false
if ($fp.ok) {
  $fpMatch = ([uint32]$fp.activeProcessLimit -eq [uint32]$FingerprintLimit) -and
             (([uint32]$fp.limitFlags -band [RCA]::JOB_OBJECT_LIMIT_ACTIVE_PROCESS) -ne 0)
}
$ev.identity.fingerprintMatch = [bool]$fpMatch
$ev.identity.basis += ('fingerprint: expected activeProcessLimit=' + $FingerprintLimit +
  ', observed=' + $fp.activeProcessLimit + ', limitFlags=0x' + ('{0:X}' -f [uint32]$fp.limitFlags))

if (@($ev.mainPidsObserved).Count -gt 0) {
  $observedHere = @(@($lis.pids) | ForEach-Object { [int]$_ })
  $expected = @(@($ev.mainPidsObserved) | ForEach-Object { [int]$_ })
  $missing = @($expected | Where-Object { $observedHere -notcontains $_ })
  $ev.identity.membershipMatch = ($missing.Count -eq 0)
  $ev.identity.basis += ('membership: main=' + ($expected -join ',') + ' holder=' + ($observedHere -join ',') +
    ' missing=' + ($missing -join ','))
} else {
  $ev.identity.membershipMatch = $null
  $ev.identity.basis += 'membership: main evidence had no non-empty snapshot'
}
$ev.identity.proven = [bool]($ev.identity.fingerprintMatch -and ($ev.identity.membershipMatch -eq $true))
Save

Write-Output ('RCA_HOLD_OPEN=OK handle=' + $job)
Write-Output ('RCA_HOLD_ALIVE_PIDS=' + (@($lis.pids) -join ','))
Write-Output ('RCA_HOLD_FP_MATCH=' + $fpMatch + ' OBSERVED_LIMIT=' + $fp.activeProcessLimit)
Write-Output ('RCA_HOLD_MEMBERSHIP_MATCH=' + $ev.identity.membershipMatch)
Write-Output ('RCA_HOLD_IDENTITY_PROVEN=' + $ev.identity.proven)

# ---- wait for Main to die, keeping the handle open
$deadline = (Get-Date).AddSeconds($WaitMainGoneSeconds)
$gone = $false
while ((Get-Date) -lt $deadline) {
  if (-not (Test-RcaAlive -ProcId $MainPid)) { $gone = $true; break }
  Start-Sleep -Milliseconds 100
}
$ev.mainGone = [ordered]@{ mainPid = $MainPid; gone = $gone; observedUtc = (Get-Date).ToUniversalTime().ToString('o') }
Save

if (-not $gone) {
  Write-Output 'RCA_HOLD_MAIN_STILL_ALIVE=True'
  Write-Output ('RCA_EVIDENCE=' + $path)
  exit 6
}

# ---- enumerate after Main death: is the job still alive because we hold it?
for ($i = 0; $i -lt 6; $i++) {
  $l2 = Get-RcaJobPidList -Job $job
  $t2 = @(); foreach ($p in @($l2.pids)) { $t2 += (Get-RcaTriple -ProcId ([int]$p)) }
  $ev.afterMainDeath += [ordered]@{
    t = (Get-Date).ToUniversalTime().ToString('o')
    listOk = $l2.ok; pids = @($l2.pids); count = @($l2.pids).Count; triples = $t2; error = $l2.error
  }
  if ($i -eq 0) { Start-Sleep -Milliseconds 300 }
}
Save
$last = $ev.afterMainDeath[-1]
Write-Output ('RCA_HOLD_AFTER_MAIN_DEATH_PIDS=' + (@($last.pids) -join ','))
Write-Output ('RCA_HOLD_AFTER_MAIN_DEATH_COUNT=' + $last.count)

if ($Terminate) {
  $pre = @($last.pids)
  $termOk = [RCA]::TerminateJobObject($job, 1)
  $tw = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
  $ev.terminate = [ordered]@{ ok = [bool]$termOk; win32 = $tw; pidsBeforeTerminate = $pre; count = $pre.Count }
  Save
  $dl2 = (Get-Date).AddSeconds(15)
  while ($true) {
    $l3 = Get-RcaJobPidList -Job $job
    $ev.afterTerminate += [ordered]@{ t = (Get-Date).ToUniversalTime().ToString('o'); listOk = $l3.ok; pids = @($l3.pids); count = @($l3.pids).Count; error = $l3.error }
    if (-not $l3.ok) { break }
    if (@($l3.pids).Count -eq 0) { break }
    if ((Get-Date) -ge $dl2) { break }
    Start-Sleep -Milliseconds 150
  }
  foreach ($p in $pre) {
    $ev.perPid += [ordered]@{ pid = [int]$p; aliveAfterTerminate = (Test-RcaAlive -ProcId ([int]$p)) }
  }
  Save
  Write-Output ('RCA_HOLD_TERMINATE=' + $termOk + ' win32=' + $tw)
  Write-Output ('RCA_HOLD_AFTER_TERMINATE_PIDS=' + (@($ev.afterTerminate[-1].pids) -join ','))
  Write-Output ('RCA_HOLD_STILL_ALIVE=' + (@($ev.perPid | Where-Object { $_.aliveAfterTerminate }).Count))
}

Save
Write-Output ('RCA_EVIDENCE=' + $path)
exit 0
