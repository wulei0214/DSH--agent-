#requires -Version 5.1
<#
  RUNTIME-53 launcher: create the named job, launch the WORKER ITSELF suspended,
  assign it to the job, resume it, then hold the job handle open.

  Why the worker itself and not a wrapper: AssignProcessToJobObject only affects
  the process it is handed. If a cmd.exe wrapper were the job root, the worker
  could die while cmd.exe lived on, and "worker gone" would be a guess. Here the
  job root pid IS the DSH worker process, and every child it spawns is born
  inside the job because the assignment happens before the first instruction.

  All parameters arrive through ONE JSON file (-ConfigPath). Passing long command
  lines through Start-Process -ArgumentList splits on spaces and silently
  truncates paths such as "F:\DeepSeek Harness\...": measured in this round as
  'CreateFileW failed for Harness\DeepSeek, win32=3'.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$ConfigPath
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'r53-events.ps1')
. (Join-Path $PSScriptRoot '..\..\..\impl\watchdog\wd-lib.ps1')
. (Join-Path $PSScriptRoot 'r53-proc.ps1')

$cfg = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json

$JobName       = [string]$cfg.jobName
$Exe           = [string]$cfg.exe
$ArgumentLine  = [string]$cfg.argumentLine
$WorkDir       = [string]$cfg.workDir
$VerdictPath   = [string]$cfg.verdictPath
$StdInPath     = if ($cfg.stdInPath)  { [string]$cfg.stdInPath }  else { $null }
$StdOutPath    = if ($cfg.stdOutPath) { [string]$cfg.stdOutPath } else { $null }
$StdErrPath    = if ($cfg.stdErrPath) { [string]$cfg.stdErrPath } else { $null }
$Fingerprint   = if ($cfg.fingerprint) { [int]$cfg.fingerprint } else { 0 }
$HoldUntilFile = if ($cfg.holdUntilFile) { [string]$cfg.holdUntilFile } else { $null }
$MaxHoldSeconds = if ($cfg.maxHoldSeconds) { [int]$cfg.maxHoldSeconds } else { 1800 }

if ($Fingerprint -le 0) { $Fingerprint = Get-Random -Minimum 100 -Maximum 60000 }

$verdict = [ordered]@{
  schema           = 1
  role             = 'launcher'
  configPath       = $ConfigPath
  jobName          = $JobName
  fingerprint      = $Fingerprint
  exe              = $Exe
  argumentLine     = $ArgumentLine
  workDir          = $WorkDir
  launcherPid      = $PID
  startedUtc       = (Get-Date).ToUniversalTime().ToString('o')
  jobCreated       = $false
  jobCreateWin32   = $null
  fingerprintSetOk = $null
  fingerprintReadBack = $null
  launched         = $false
  launchWin32      = $null
  rootPid          = $null
  rootStartUtc     = $null
  assigned         = $false
  assignWin32      = $null
  resumePrevSuspendCount = $null
  membershipAfterLaunch = $null
}

function Save-LauncherVerdict {
  $tmp = $VerdictPath + '.tmp'
  [IO.File]::WriteAllText($tmp, ($verdict | ConvertTo-Json -Depth 10),
    (New-Object System.Text.UTF8Encoding($false)))
  Move-Item -LiteralPath $tmp -Destination $VerdictPath -Force
}

$job = [IntPtr]::Zero
try {
  $job = [WD]::CreateJobObjectW([IntPtr]::Zero, $JobName)
  if ($job -eq [IntPtr]::Zero) {
    $verdict.jobCreateWin32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    Save-LauncherVerdict
    Write-Output ('LAUNCH_RESULT=FAIL_JOB_CREATE win32=' + $verdict.jobCreateWin32)
    exit 4
  }
  $verdict.jobCreated = $true

  $fpSet  = Set-WdJobFingerprint -Job $job -ActiveProcessLimit $Fingerprint
  $fpBack = Get-WdJobFingerprint -Job $job
  $verdict.fingerprintSetOk = [bool]$fpSet.ok
  $verdict.fingerprintReadBack = [ordered]@{
    ok = [bool]$fpBack.ok
    limitFlags = $fpBack.limitFlags
    activeProcessLimit = $fpBack.activeProcessLimit
  }
  if (-not $fpSet.ok -or -not $fpBack.ok -or ([uint32]$fpBack.activeProcessLimit -ne [uint32]$Fingerprint)) {
    Save-LauncherVerdict
    Write-Output 'LAUNCH_RESULT=FAIL_FINGERPRINT'
    exit 4
  }

  $p = Start-R53WorkerProcess -Exe $Exe -ArgumentLine $ArgumentLine -WorkDir $WorkDir `
         -StdInPath $StdInPath -StdOutPath $StdOutPath -StdErrPath $StdErrPath
  $verdict.launched    = [bool]$p.launched
  $verdict.launchWin32 = $p.win32
  if (-not $p.launched) {
    Save-LauncherVerdict
    Write-Output ('LAUNCH_RESULT=FAIL_LAUNCH win32=' + $p.win32)
    exit 4
  }
  $verdict.rootPid = $p.pid

  # Assign BEFORE resume: every descendant is then born inside the job.
  $assigned = [WD]::AssignProcessToJobObject($job, $p.hProcess)
  $verdict.assigned    = [bool]$assigned
  $verdict.assignWin32 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()

  $prev = [uint32]::MaxValue
  if ($assigned -and $p.hThread -ne [IntPtr]::Zero) { $prev = [WD]::ResumeThread($p.hThread) }
  $verdict.resumePrevSuspendCount = $prev

  $verdict.rootStartUtc = (Get-WdProcessTriple -ProcId $p.pid).startUtc

  $null = [WD]::CloseHandle($p.hProcess)
  if ($p.hThread -ne [IntPtr]::Zero) { $null = [WD]::CloseHandle($p.hThread) }

  # Optional extra job members. The launcher holds the only live handle to the
  # named job, so it (not Main) must add them. Each is launched suspended,
  # assigned into THIS job, then resumed, exactly like the worker root.
  $extras = @()
  $extraSpec = if ($cfg.extraMembers) { [int]$cfg.extraMembers } else { 0 }
  for ($i = 0; $i -lt $extraSpec; $i++) {
    $extraExe = Join-Path $env:SystemRoot 'System32\ping.exe'
    $ep = Start-R53WorkerProcess -Exe $extraExe -ArgumentLine '-n 900 127.0.0.1' -WorkDir $WorkDir
    if (-not $ep.launched) {
      $extras += [ordered]@{ index = $i; launched = $false; win32 = $ep.win32 }
      continue
    }
    $ea = [WD]::AssignProcessToJobObject($job, $ep.hProcess)
    $eprev = if ($ea -and $ep.hThread -ne [IntPtr]::Zero) { [WD]::ResumeThread($ep.hThread) } else { [uint32]::MaxValue }
    $etriple = Get-WdProcessTriple -ProcId $ep.pid
    $extras += [ordered]@{
      index = $i; launched = $true; pid = $ep.pid; tid = $ep.tid
      startUtc = $etriple.startUtc; image = 'ping'
      assigned = [bool]$ea; resumePrevSuspendCount = $eprev
      attribution = 'created by the launcher (Main side) into the same named job; NOT a worker descendant'
    }
    $null = [WD]::CloseHandle($ep.hProcess)
    if ($ep.hThread -ne [IntPtr]::Zero) { $null = [WD]::CloseHandle($ep.hThread) }
  }
  $verdict.extraMembers = $extras

  Start-Sleep -Milliseconds 1500
  $list = Get-WdJobPidList -Job $job
  $members = @()
  foreach ($mp in @($list.pids)) {
    $info = Get-R53ProcInfo -ProcId ([int]$mp)
    $members += [ordered]@{ pid = [int]$mp; image = $info.image; startUtc = $info.startUtc }
  }
  $verdict.membershipAfterLaunch = [ordered]@{
    observedUtc = (Get-Date).ToUniversalTime().ToString('o')
    ok = [bool]$list.ok
    count = @($list.pids).Count
    pids = @($list.pids)
    members = $members
  }
  Save-LauncherVerdict
  Write-Output ('LAUNCH_RESULT=OK rootPid=' + $p.pid + ' jobPids=' + (@($list.pids) -join ','))

  if ($HoldUntilFile) {
    $holdDeadline = (Get-Date).AddSeconds($MaxHoldSeconds)
    while ((Get-Date) -lt $holdDeadline -and -not (Test-Path -LiteralPath $HoldUntilFile)) {
      Start-Sleep -Milliseconds 200
    }
  }
  Write-Output 'LAUNCH_HOLD_RELEASED'
  exit 0
}
catch {
  $verdict.error = $_.Exception.Message
  Save-LauncherVerdict
  Write-Output ('LAUNCH_RESULT=EXCEPTION ' + $_.Exception.Message)
  exit 5
}
finally {
  if ($job -ne [IntPtr]::Zero) { $null = [WD]::CloseHandle($job) }
}
