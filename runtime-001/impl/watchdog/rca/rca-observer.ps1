#requires -Version 5.1
<#
.SYNOPSIS
  RCA observer: reproduces EXACTLY what the real Watchdog does to acquire the
  job (OpenJobObjectW by name) and records the raw outcome of every call.

.DESCRIPTION
  Diagnostic only. Two modes:
    - before crash: called while Main is alive -> proves object identity by
      fingerprint + membership while both sides can be observed at once.
    - after crash:  called after Main was force-killed -> proves whether the
      named job still exists once Main's handle is gone.

  Never writes a PASS/FAIL verdict; it only records observations.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$EvidenceDir,
  [Parameter(Mandatory = $true)][string]$JobName,
  [Parameter(Mandatory = $true)][string]$Tag,
  [int]$FingerprintLimit = 777,
  [switch]$Terminate,
  [int]$WaitForMainPid = 0,
  [int]$WaitForMainGoneSeconds = 0
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'rca-lib.ps1')

New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$obsPid = $PID
$path = Join-Path $EvidenceDir ('rca-observer-' + $Tag + '.json')

$evidence = [ordered]@{
  role        = 'rca-observer'
  tag         = $Tag
  observerPid = $obsPid
  observerTriple = Get-RcaTriple -ProcId $obsPid
  jobName     = $JobName
  fingerprintExpected = $FingerprintLimit
  open        = $null
  fingerprint = $null
  identity    = [ordered]@{ fingerprintMatch = $null; membershipMatch = $null; proven = $null; basis = @() }
  waitMainGone = $null
  lists       = @()
  terminate   = $null
  after       = @()
  perPid      = @()
}

function Save { Write-RcaJson -Path $path -Object $evidence | Out-Null }
Save

if ($WaitForMainPid -gt 0 -and $WaitForMainGoneSeconds -gt 0) {
  $deadline = (Get-Date).AddSeconds($WaitForMainGoneSeconds)
  $gone = $false
  while ((Get-Date) -lt $deadline) {
    if (-not (Test-RcaAlive -ProcId $WaitForMainPid)) { $gone = $true; break }
    Start-Sleep -Milliseconds 100
  }
  $evidence.waitMainGone = [ordered]@{
    mainPid = $WaitForMainPid
    gone = $gone
    observedUtc = (Get-Date).ToUniversalTime().ToString('o')
  }
  Save
}

# ---- exactly the call the real watchdog makes
$job = [RCA]::OpenJobObjectW([RCA]::JOB_OBJECT_ALL_ACCESS, $false, $JobName)
$w32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
$evidence.open = [ordered]@{
  calledUtc = (Get-Date).ToUniversalTime().ToString('o')
  access = ('0x{0:X}' -f [RCA]::JOB_OBJECT_ALL_ACCESS)
  ok = ($job -ne [IntPtr]::Zero)
  handle = $job.ToString()
  win32 = $w32
  win32Name = try { ([ComponentModel.Win32Exception]$w32).Message } catch { $null }
}
Save

if ($job -eq [IntPtr]::Zero) {
  Write-Output ('RCA_OPEN=FAILED win32=' + $w32 + ' tag=' + $Tag)
  Write-Output ('RCA_EVIDENCE=' + $path)
  exit 5
}

$fp = Get-RcaJobFingerprint -Job $job
$evidence.fingerprint = $fp

$listBefore = Get-RcaJobPidList -Job $job
$triples = @()
foreach ($p in @($listBefore.pids)) { $triples += (Get-RcaTriple -ProcId ([int]$p)) }
$snap = [ordered]@{
  t = (Get-Date).ToUniversalTime().ToString('o')
  phase = 'after_open'
  listOk = $listBefore.ok
  pids = @($listBefore.pids)
  count = @($listBefore.pids).Count
  triples = $triples
  error = $listBefore.error
}
$evidence.lists += $snap

# Identity: fingerprint must equal what Main set.
$fpMatch = $false
if ($fp.ok) {
  $fpMatch = ([uint32]$fp.activeProcessLimit -eq [uint32]$FingerprintLimit) -and
             (([uint32]$fp.limitFlags -band [RCA]::JOB_OBJECT_LIMIT_ACTIVE_PROCESS) -ne 0)
}
$evidence.identity.fingerprintMatch = [bool]$fpMatch
$evidence.identity.basis += ('fingerprint: expected activeProcessLimit=' + $FingerprintLimit +
  ' observed=' + $fp.activeProcessLimit + ' limitFlags=0x' + ('{0:X}' -f [uint32]$fp.limitFlags))
$evidence.identity.membershipBasis = 'see lists[].pids + triples[] (pid+startUtc)'
$evidence.identity.proven = [bool]$fpMatch
Save

Write-Output ('RCA_OPEN=OK handle=' + $job + ' tag=' + $Tag)
Write-Output ('RCA_FINGERPRINT_MATCH=' + $fpMatch + ' observed=' + $fp.activeProcessLimit)
Write-Output ('RCA_JOB_PIDS=' + (@($listBefore.pids) -join ','))
Write-Output ('RCA_JOB_PID_COUNT=' + @($listBefore.pids).Count)
Write-Output ('RCA_EVIDENCE=' + $path)

if ($Terminate) {
  # Re-read right before termination so "before" is the authoritative list.
  $preT = Get-RcaJobPidList -Job $job
  $prePids = @($preT.pids)
  $preTriples = @()
  foreach ($p in $prePids) { $preTriples += (Get-RcaTriple -ProcId ([int]$p)) }
  $evidence.lists += [ordered]@{
    t = (Get-Date).ToUniversalTime().ToString('o'); phase = 'immediately_before_terminate'
    listOk = $preT.ok; pids = $prePids; count = $prePids.Count; triples = $preTriples; error = $preT.error
  }

  $termOk = [RCA]::TerminateJobObject($job, 1)
  $termWin32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
  $evidence.terminate = [ordered]@{
    calledUtc = (Get-Date).ToUniversalTime().ToString('o')
    ok = [bool]$termOk
    win32 = $termWin32
    pidsBeforeTerminate = $prePids
    pidsBeforeCount = $prePids.Count
  }
  Save

  # Poll the job until empty or timeout; also poll each pid.
  $deadline = (Get-Date).AddSeconds(20)
  $afterPids = @()
  while ($true) {
    $l = Get-RcaJobPidList -Job $job
    $afterPids = @($l.pids)
    $evidence.after += [ordered]@{
      t = (Get-Date).ToUniversalTime().ToString('o')
      listOk = $l.ok; pids = $afterPids; count = $afterPids.Count; error = $l.error
    }
    if (-not $l.ok) { break }
    if ($afterPids.Count -eq 0) { break }
    if ((Get-Date) -ge $deadline) { break }
    Start-Sleep -Milliseconds 150
  }
  foreach ($p in $prePids) {
    $evidence.perPid += [ordered]@{
      pid = [int]$p
      aliveAfterTerminate = (Test-RcaAlive -ProcId ([int]$p))
      checkedUtc = (Get-Date).ToUniversalTime().ToString('o')
    }
  }
  Save
  Write-Output ('RCA_TERMINATE=' + $termOk + ' win32=' + $termWin32)
  Write-Output ('RCA_PIDS_AFTER=' + ($afterPids -join ','))
}

Save
Write-Output ('RCA_EVIDENCE=' + $path)
exit 0
