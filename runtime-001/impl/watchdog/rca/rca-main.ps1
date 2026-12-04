#requires -Version 5.1
<#
.SYNOPSIS
  RCA actor: creates a NAMED job, sets an unguessable-ish fingerprint limit,
  launches a suspended worker tree, assigns it, resumes it, then holds.

.DESCRIPTION
  Diagnostic only. Writes everything it observes; never writes a verdict.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$EvidenceDir,
  [Parameter(Mandatory = $true)][string]$JobName,
  [int]$FingerprintLimit = 777,
  [int]$WorkerCount = 1,
  [switch]$NoAssign
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'rca-lib.ps1')

New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$actorPid = $PID
$actorTriple = Get-RcaTriple -ProcId $actorPid

$evidence = [ordered]@{
  role              = 'rca-main'
  actorPid          = $actorPid
  actorTriple       = $actorTriple
  jobName           = $JobName
  fingerprintLimit  = $FingerprintLimit
  inAmbientJob      = $null
  create            = $null
  fingerprintSet    = $null
  fingerprintReadBack = $null
  workers           = @()
  snapshots         = @()
  state             = 'STARTING'
}
$path = Join-Path $EvidenceDir 'rca-main.json'

function Save {
  Write-RcaJson -Path $path -Object $evidence | Out-Null
}

# Ambient job membership of this process (informational: nested-job context).
try {
  $h = [RCA]::OpenProcess([RCA]::PROCESS_QUERY_LIMITED_INFORMATION, $false, $actorPid)
  if ($h -ne [IntPtr]::Zero) {
    $inJob = $false
    $okIn = [RCA]::IsProcessInJob($h, [IntPtr]::Zero, [ref]$inJob)
    $null = [RCA]::CloseHandle($h)
    $evidence.inAmbientJob = [ordered]@{ ok = [bool]$okIn; value = [bool]$inJob }
  }
} catch {
  $evidence.inAmbientJob = [ordered]@{ ok = $false; value = $null; error = $_.Exception.Message }
}
$job = [RCA]::CreateJobObjectW([IntPtr]::Zero, $JobName)
$w32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
$evidence.create = [ordered]@{
  ok = ($job -ne [IntPtr]::Zero)
  handle = $job.ToString()
  win32 = $w32
}
if ($job -eq [IntPtr]::Zero) {
  $evidence.state = 'CREATE_FAILED'
  Save
  exit 4
}

$fp = Set-RcaJobFingerprint -Job $job -ActiveProcessLimit $FingerprintLimit
$evidence.fingerprintSet = $fp
$evidence.fingerprintReadBack = Get-RcaJobFingerprint -Job $job
$evidence.state = 'JOB_READY'
Save

# Launch + assign + resume.
for ($i = 0; $i -lt $WorkerCount; $i++) {
  $cmd = '/c "start /b cmd /c start /b cmd /c ping -n 120 127.0.0.1 > nul & ping -n 120 127.0.0.1 > nul"'
  $p = Start-RcaSuspended -CommandLine $cmd -WorkDir $env:SystemRoot
  if (-not $p.launched) {
    $evidence.workers += [pscustomobject]@{ launched = $false; win32 = $p.win32 }
    $evidence.state = 'WORKER_LAUNCH_FAILED'
    Save
    exit 4
  }
  $tripleWhileSuspended = Get-RcaTriple -ProcId $p.pid
  $inJobBefore = $null
  $okIn = [RCA]::IsProcessInJob($p.hProcess, $job, [ref]$inJobBefore)

  $assigned = $false
  $assignWin32 = 0
  if (-not $NoAssign) {
    $assigned = [RCA]::AssignProcessToJobObject($job, $p.hProcess)
    $assignWin32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
  }
  $inJobAfter = $null
  $okInAfter = [RCA]::IsProcessInJob($p.hProcess, $job, [ref]$inJobAfter)

  $prev = [uint32]::MaxValue
  if ($assigned -and $p.hThread -ne [IntPtr]::Zero) { $prev = [RCA]::ResumeThread($p.hThread) }

  $evidence.workers += [pscustomobject]@{
    index = $i
    pid = $p.pid
    tid = $p.tid
    tripleWhileSuspended = $tripleWhileSuspended
    isInJobCallBefore = [ordered]@{ ok = [bool]$okIn; value = $inJobBefore }
    assigned = [bool]$assigned
    assignWin32 = $assignWin32
    isInJobCallAfter = [ordered]@{ ok = [bool]$okInAfter; value = $inJobAfter }
    resumePrevSuspendCount = ([string]$prev)
    resumed = ($prev -ne [uint32]::MaxValue)
  }
  Save
  $null = [RCA]::CloseHandle($p.hProcess)
  if ($p.hThread -ne [IntPtr]::Zero) { $null = [RCA]::CloseHandle($p.hThread) }
}

# Snapshot job membership repeatedly: do descendants join the job?
# NOTE: only the first two snapshots capture full triples. Get-RcaTriple issues
# three CIM queries per pid; doing that 12 times over a growing tree made the
# probe itself the bottleneck (it looked like a hang). Pid sets are enough to see
# membership growth, and startUtc correctness is proven on the first snapshots.
for ($n = 0; $n -lt 12; $n++) {
  Start-Sleep -Milliseconds 250
  $l = Get-RcaJobPidList -Job $job
  $triples = @()
  if ($n -lt 2) {
    foreach ($pp in @($l.pids)) { $triples += (Get-RcaTriple -ProcId ([int]$pp)) }
  }
  $evidence.snapshots += [pscustomobject]@{
    n = $n
    t = (Get-Date).ToUniversalTime().ToString('o')
    listOk = $l.ok
    pids = @($l.pids)
    count = @($l.pids).Count
    triples = $triples
    error = $l.error
  }
  if ($n -eq 2 -or $n -eq 11) { Save }
}

$evidence.state = 'HOLDING'
Save
Write-Output ('RCA_MAIN_PID=' + $actorPid)
Write-Output ('RCA_JOB_NAME=' + $JobName)
Write-Output ('RCA_MAIN_EVIDENCE=' + $path)

# Hold until killed. (The handle dies with this process: faithful "Main crash".)
while ($true) { Start-Sleep -Milliseconds 200 }
