#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-49 watchdog reliability test driver (WD-01 ... WD-08).

.DESCRIPTION
  Runs real processes with real PIDs and real exit observation. Each case writes
  its own evidence directory and then calls the INDEPENDENT verifier
  (r49-watchdog-verify.ps1) to re-judge the raw evidence - the test driver never
  declares PASS by itself.

  No account is created, no ACL is touched, no model request is made. Workers are
  plain `cmd`/`ping` trees under the current user.
#>
[CmdletBinding()]
param(
  [string]$EvidenceRoot,
  [string[]]$Only
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'wd-lib.ps1')

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $EvidenceRoot) { $EvidenceRoot = Join-Path $repoRoot 'evidence\a0-r49' }
New-Item -ItemType Directory -Force -Path $EvidenceRoot | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')

$WD = Join-Path $PSScriptRoot 'wd-watchdog.ps1'
$MAIN = Join-Path $PSScriptRoot 'wd-main.ps1'
$VERIFY = Join-Path $PSScriptRoot 'r49-watchdog-verify.ps1'
$psExe = (Get-Command powershell.exe).Source

$results = @()

function New-CaseDir {
  param([string]$Name)
  $d = Join-Path $EvidenceRoot ($stamp + '-' + $Name)
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  return $d
}

function Invoke-MainRun {
  param(
    [string]$CaseDir,
    [ValidateSet('normal','kill')][string]$Mode = 'normal',
    [int]$RunSeconds = 6,
    [int]$WorkerCount = 1,
    [switch]$InjectHeartbeatDelay
  )
  $stateFile = Join-Path $CaseDir 'run.state.json'
  $args = @(
    '-NoProfile','-ExecutionPolicy','Bypass',
    '-File',$MAIN,
    '-StateFile',$stateFile,
    '-EvidenceDir',$CaseDir,
    '-Mode',$Mode,
    '-RunSeconds',$RunSeconds,
    '-WorkerCount',$WorkerCount
  )
  if ($InjectHeartbeatDelay) { $args += '-InjectHeartbeatDelay' }
  $out = Join-Path $CaseDir 'main-console.txt'
  $p = Start-Process -FilePath $psExe -ArgumentList $args -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $out -RedirectStandardError ($out + '.err')
  return [pscustomobject]@{ process = $p; stateFile = $stateFile; console = $out }
}

function Wait-Stage {
  param([string]$StateFile, [string]$Stage, [int]$TimeoutSeconds = 30)
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $deadline) {
    try {
      $s = Read-WdState -StateFile $StateFile
      if ($s.stage -eq $Stage) { return $true }
      if ($s.stage -in @('CLOSED','RECLAIMED','FAILED')) { return $false }
    } catch { }
    Start-Sleep -Milliseconds 100
  }
  return $false
}

function Invoke-Verify {
  param([string]$CaseDir, [string]$CaseName, [string]$Expect, [string]$Note)
  $out = & $VERIFY -CaseDir $CaseDir 2>&1
  $code = $LASTEXITCODE
  $verdictLine = @($out | Select-String -Pattern '^VERIFY_VERDICT=')[-1]
  $verdict = if ($verdictLine) { ($verdictLine.Line -split '=')[1] } else { 'UNKNOWN' }
  $ok = ($verdict -eq $Expect)
  # Script scope is required: a function-local += would shadow the driver array.
  $script:results += [pscustomobject]@{
    case = $CaseName; expected = $Expect; actual = $verdict
    verifierExit = $code; ok = $ok; note = $Note; dir = (Split-Path $CaseDir -Leaf)
  }
  Write-Output ('  ' + $(if ($ok) { '[PASS]' } else { '[FAIL]' }) + ' ' + $CaseName +
                ' expect=' + $Expect + ' actual=' + $verdict + ' verify_exit=' + $code + '  (' + $Note + ')')
  return [pscustomobject]@{ verdict = $verdict; exit = $code; ok = $ok }
}

function Stop-WdProcs {
  # Clean up anything left from a case so cases cannot interfere.
  $names = @(('wd-' + 'watchdog' + '.ps1'), ('wd-' + 'main' + '.ps1'))
  foreach ($n in $names) {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -and $_.CommandLine.Contains($n) -and $_.ProcessId -ne $PID } |
      ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch { } }
  }
}

function Stop-ProbeTrees {
  # Kill any leftover cmd/ping tree started by these cases (identified by the
  # 60-ping marker in the command line) so later cases start clean.
  Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('ping -n 60 127.0.0.1') } |
    ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch { } }
}

$selected = { param($id) (-not $Only) -or ($Only -contains $id) }

# ---------------------------------------------------------------- WD-01
if (& $selected 'WD-01') {
  Write-Output '== WD-01 Main normal exit =='
  Stop-WdProcs; Stop-ProbeTrees
  $d = New-CaseDir 'WD-01-normal-exit'
  $run = Invoke-MainRun -CaseDir $d -Mode normal -RunSeconds 4
  $run.process.WaitForExit(60000) | Out-Null
  Start-Sleep -Seconds 2
  Invoke-Verify -CaseDir $d -CaseName 'WD-01' -Expect 'PASS' -Note 'normal close, no kill' | Out-Null
}

# ---------------------------------------------------------------- WD-02
if (& $selected 'WD-02') {
  Write-Output '== WD-02 Main force-killed =='
  Stop-WdProcs; Stop-ProbeTrees
  $d = New-CaseDir 'WD-02-main-killed'
  $run = Invoke-MainRun -CaseDir $d -Mode kill -RunSeconds 4
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  Start-Sleep -Seconds 2                      # let it heartbeat, then kill
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  Start-Sleep -Seconds 8                      # lease + reclaim
  Invoke-Verify -CaseDir $d -CaseName 'WD-02' -Expect 'PASS' -Note 'lease expiry -> reclaim' | Out-Null
  Stop-WdProcs; Stop-ProbeTrees
}

# ---------------------------------------------------------------- WD-03
if (& $selected 'WD-03') {
  Write-Output '== WD-03 worker tree fully reclaimed =='
  Stop-WdProcs; Stop-ProbeTrees
  $d = New-CaseDir 'WD-03-multi-descendants'
  $run = Invoke-MainRun -CaseDir $d -Mode kill -RunSeconds 4 -WorkerCount 2
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  Start-Sleep -Seconds 2
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  Start-Sleep -Seconds 8
  Invoke-Verify -CaseDir $d -CaseName 'WD-03' -Expect 'PASS' -Note 'multi-level tree, all pids gone' | Out-Null
  Stop-WdProcs; Stop-ProbeTrees
}

# ---------------------------------------------------------------- WD-04
if (& $selected 'WD-04') {
  Write-Output '== WD-04 heartbeat delay must not kill =='
  Stop-WdProcs; Stop-ProbeTrees
  $d = New-CaseDir 'WD-04-heartbeat-delay'
  $run = Invoke-MainRun -CaseDir $d -Mode normal -RunSeconds 6 -InjectHeartbeatDelay
  $run.process.WaitForExit(90000) | Out-Null
  Start-Sleep -Seconds 2
  Invoke-Verify -CaseDir $d -CaseName 'WD-04' -Expect 'PASS' -Note 'delay < lease, no kill' | Out-Null
}

# ---------------------------------------------------------------- WD-05
if (& $selected 'WD-05') {
  Write-Output '== WD-05 no job control => explicit FAIL =='
  Stop-WdProcs; Stop-ProbeTrees
  $d = New-CaseDir 'WD-05-no-job-control'
  $stateFile = Join-Path $d 'run.state.json'
  $null = New-WdState -StateFile $stateFile -JobId ([guid]::NewGuid().ToString()) -LeaseSeconds 1
  $st = Read-WdState -StateFile $stateFile
  $st.mainPid = 999999
  $st.stage = 'RUNNING'
  $st.heartbeatUtc = (Get-Date).AddSeconds(-30).ToUniversalTime().ToString('o')
  Write-WdState -StateFile $stateFile -State $st
  & $psExe -NoProfile -ExecutionPolicy Bypass -File $WD -StateFile $stateFile -EvidenceDir $d `
      -LeaseSeconds 1 -InjectNoJobControl 2>&1 | Out-Null
  Invoke-Verify -CaseDir $d -CaseName 'WD-05' -Expect 'FAIL' -Note 'no job handle: must not claim success' | Out-Null
}

# ---------------------------------------------------------------- WD-06
if (& $selected 'WD-06') {
  Write-Output '== WD-06 unreadable PID list => NOT_VERIFIED =='
  Stop-WdProcs; Stop-ProbeTrees
  $d = New-CaseDir 'WD-06-unreadable-list'
  $stateFile = Join-Path $d 'run.state.json'
  $null = New-WdState -StateFile $stateFile -JobId ([guid]::NewGuid().ToString()) -LeaseSeconds 1
  $st = Read-WdState -StateFile $stateFile
  $st.mainPid = 999999
  $st.stage = 'RUNNING'
  $st.heartbeatUtc = (Get-Date).AddSeconds(-30).ToUniversalTime().ToString('o')
  Write-WdState -StateFile $stateFile -State $st
  & $psExe -NoProfile -ExecutionPolicy Bypass -File $WD -StateFile $stateFile -EvidenceDir $d `
      -LeaseSeconds 1 -InjectUnreadableList 2>&1 | Out-Null
  Invoke-Verify -CaseDir $d -CaseName 'WD-06' -Expect 'NOT_VERIFIED' -Note 'unobservable pid list' | Out-Null
}

# ---------------------------------------------------------------- WD-07
if (& $selected 'WD-07') {
  Write-Output '== WD-07 residual PID after terminate => FAIL =='
  Stop-WdProcs
  $d = New-CaseDir 'WD-07-residual-pid'
  # Synthetic watchdog evidence: the terminal state is what matters, and the
  # independent verifier must reject it. No real process is harmed here.
  $synthetic = [ordered]@{
    schema = 1; role = 'watchdog'; runTag = (Split-Path $d -Leaf)
    watchdogPid = $PID
    watchdogTriple = @{ pid = $PID; startUtc = (Get-Date).ToUniversalTime().ToString('o'); owner = ([Security.Principal.WindowsIdentity]::GetCurrent().Name); capturedWhileAlive = $true }
    jobOwned = $true; stageFinal = 'RECLAIMED'; mainLost = $true; normalClose = $false
    selfInJob = $false
    injections = @{ noJobControl = $false; unreadableList = $false }
    reclaim = [ordered]@{
      reason = 'synthetic residual-pid case'
      jobPidListOk = $true
      jobPidsBefore = @(11111, 22222); jobPidsBeforeCount = 2
      terminateJobOk = $true
      jobPidsAfter = @(22222); jobPidsAfterCount = 1
      pidsStillAlive = @(22222)
      perPidGone = @(@{ pid = 11111; aliveAfterReclaim = $false }, @{ pid = 22222; aliveAfterReclaim = $true })
      error = $null
    }
    failure = $null; result = 'FAIL'; events = @()
  }
  $p = Join-Path $d ((Split-Path $d -Leaf) + '.watchdog-verdict.json')
  [IO.File]::WriteAllText($p, ($synthetic | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
  Invoke-Verify -CaseDir $d -CaseName 'WD-07' -Expect 'FAIL' -Note 'residual pid must be rejected' | Out-Null
}

# ---------------------------------------------------------------- WD-08
if (& $selected 'WD-08') {
  Write-Output '== WD-08 watchdog dies => guarantee lost =='
  Stop-WdProcs; Stop-ProbeTrees
  $d = New-CaseDir 'WD-08-watchdog-killed'
  $run = Invoke-MainRun -CaseDir $d -Mode kill -RunSeconds 30
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  Start-Sleep -Seconds 1
  $st = Read-WdState -StateFile $run.stateFile
  if ($st.watchdogPid) {
    try { Stop-Process -Id ([int]$st.watchdogPid) -Force -ErrorAction Stop } catch { }
  }
  Start-Sleep -Seconds 1
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  Start-Sleep -Seconds 3
  Invoke-Verify -CaseDir $d -CaseName 'WD-08' -Expect 'LOST' -Note 'watchdog killed: reclamation guarantee lost' | Out-Null
  Stop-WdProcs; Stop-ProbeTrees
}

# ---------------------------------------------------------------- summary
$passed = @($results | Where-Object { $_.ok }).Count
$total = $results.Count
$summary = [ordered]@{
  check     = 'RUNTIME-49 watchdog reliability tests'
  stampUtc  = $stamp
  evidenceRoot = $EvidenceRoot
  total     = $total
  passed    = $passed
  allPassed = ($total -gt 0) -and ($passed -eq $total)
  results   = $results
}
$path = Join-Path $EvidenceRoot ('r49-watchdog-summary-' + $stamp + '.json')
[IO.File]::WriteAllText($path, ($summary | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))

Write-Output ''
Write-Output ('WatchdogTests=' + $passed + '/' + $total + ' ' + $(if ($summary.allPassed) { 'ALL PASS' } else { 'FAILURES PRESENT' }))
Write-Output ('evidence=' + $path)
if ($summary.allPassed) { exit 0 } else { exit 1 }
