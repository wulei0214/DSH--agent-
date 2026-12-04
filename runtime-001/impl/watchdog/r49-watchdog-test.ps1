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
    [switch]$InjectHeartbeatDelay,
    [string[]]$WatchdogExtraArgs = @()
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
  if ($WatchdogExtraArgs) { $args += @('-WatchdogExtraArgs') + $WatchdogExtraArgs }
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

function Wait-Heartbeats {
  # Kill only after Main has demonstrably heartbeated: otherwise the lease test
  # would be indistinguishable from "Main never started". Reads Main's own
  # verdict file, which Main refreshes on every heartbeat in kill mode.
  param([string]$CaseDir, [int]$MinCount = 3, [int]$TimeoutSeconds = 30)
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  $last = $null
  while ((Get-Date) -lt $deadline) {
    $mv = Join-Path $CaseDir 'run.state.main-verdict.json'
    if (Test-Path -LiteralPath $mv) {
      try {
        $m = Get-Content -LiteralPath $mv -Raw | ConvertFrom-Json
        $last = [int]$m.heartbeatCount
        if ($last -ge $MinCount) { return [pscustomobject]@{ ok = $true; heartbeats = $last } }
      } catch { }
    }
    Start-Sleep -Milliseconds 100
  }
  return [pscustomobject]@{ ok = $false; heartbeats = $last }
}

function Invoke-WatchdogInjected {
  # Run the watchdog directly (not Start-Process) so the caller sees its output,
  # but bounded: a watchdog that never reaches a decision is a defect, and a
  # silent 10-minute wait hides it. Timeout is surfaced, never swallowed.
  param([string]$StateFile, [string]$CaseDir, [string]$ExtraArg, [int]$TimeoutSeconds = 90)
  $argList = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$WD,
    '-StateFile',$StateFile,'-EvidenceDir',$CaseDir,'-LeaseSeconds','1',$ExtraArg)
  $outPath = Join-Path $CaseDir ('injected-watchdog-' + ($ExtraArg -replace '^-','') + '.out.txt')
  $p = Start-Process -FilePath $psExe -ArgumentList $argList -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $outPath -RedirectStandardError ($outPath + '.err')
  $exited = $p.WaitForExit($TimeoutSeconds * 1000)
  if (-not $exited) {
    try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch { }
    Write-Output ('  [TIMEOUT] injected watchdog did not decide within ' + $TimeoutSeconds + 's')
    [IO.File]::WriteAllText((Join-Path $CaseDir 'injected-watchdog-timeout.json'),
      ([ordered]@{ timedOut = $true; timeoutSeconds = $TimeoutSeconds; arg = $ExtraArg; utc = (Get-Date).ToUniversalTime().ToString('o') } | ConvertTo-Json),
      (New-Object System.Text.UTF8Encoding($false)))
    return [pscustomobject]@{ timedOut = $true; exitCode = $null; output = @() }
  }
  $out = @()
  if (Test-Path -LiteralPath $outPath) { $out = @(Get-Content -LiteralPath $outPath -ErrorAction SilentlyContinue) }
  Write-Output ($out -join "`n")
  return [pscustomobject]@{ timedOut = $false; exitCode = $p.ExitCode; output = $out }
}

function Wait-WatchdogPid {
  # watchdogPid is published a few polls after RUNNING; never dereference blind.
  param([string]$CaseDir, [int]$TimeoutSeconds = 25)
  $dl = (Get-Date).AddSeconds($TimeoutSeconds)
  $last = $null
  while ((Get-Date) -lt $dl) {
    $sf = Join-Path $CaseDir 'run.state.json'
    if (Test-Path -LiteralPath $sf) {
      try {
        $s = Get-Content -LiteralPath $sf -Raw | ConvertFrom-Json
        if ($s.watchdogPid) { return [pscustomobject]@{ ok = $true; pid = [int]$s.watchdogPid } }
        $last = $s.watchdogPid
      } catch { }
    }
    Start-Sleep -Milliseconds 100
  }
  return [pscustomobject]@{ ok = $false; pid = $null; last = $last }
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
  # Kill any leftover cmd/ping tree started by these cases. The marker is the
  # ping count, which differs per scenario (normal=3, legacy=60/120, kill=600);
  # matching a single literal left WD-08's deliberate orphans alive and they
  # then contaminated the next run's WD-03 external tree. Match the tree shape.
  Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and ($_.CommandLine -match 'ping\s+-n\s+\d+\s+127\.0\.0\.1') } |
    ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch { } }
}

function Clear-ProbeTreesVerified {
  # Cleanup must be VERIFIED, otherwise a later case silently inherits leftovers.
  Stop-ProbeTrees
  $dl = (Get-Date).AddSeconds(10)
  while ((Get-Date) -lt $dl) {
    $left = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -and ($_.CommandLine -match 'ping\s+-n\s+\d+\s+127\.0\.0\.1') })
    if ($left.Count -eq 0) { return [pscustomobject]@{ clean = $true; remaining = @() } }
    Start-Sleep -Milliseconds 150
    Stop-ProbeTrees
  }
  $left = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and ($_.CommandLine -match 'ping\s+-n\s+\d+\s+127\.0\.0\.1') })
  return [pscustomobject]@{ clean = ($left.Count -eq 0); remaining = @($left | ForEach-Object { [int]$_.ProcessId }) }
}

$selected = { param($id) (-not $Only) -or ($Only -contains $id) }
$problemsFromDriver = @()

# ---------------------------------------------------------------- WD-01
if (& $selected 'WD-01') {
  Write-Output '== WD-01 Main normal exit =='
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
  $d = New-CaseDir 'WD-01-normal-exit'
  $run = Invoke-MainRun -CaseDir $d -Mode normal -RunSeconds 4
  $run.process.WaitForExit(60000) | Out-Null
  Start-Sleep -Seconds 2
  Invoke-Verify -CaseDir $d -CaseName 'WD-01' -Expect 'PASS' -Note 'normal close, no kill' | Out-Null
}

# ---------------------------------------------------------------- WD-02
if (& $selected 'WD-02') {
  Write-Output '== WD-02 Main force-killed =='
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
  $d = New-CaseDir 'WD-02-main-killed'
  $run = Invoke-MainRun -CaseDir $d -Mode kill -RunSeconds 400
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  $hb = Wait-Heartbeats -CaseDir $d -MinCount 3 -TimeoutSeconds 30
  Write-Output ('  heartbeats_before_kill=' + $hb.heartbeats + ' ok=' + $hb.ok)
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  $killProof = [ordered]@{ killedUtc = (Get-Date).ToUniversalTime().ToString('o'); heartbeatCountAtKill = $hb.heartbeats; heartbeatsOk = $hb.ok }
  [IO.File]::WriteAllText((Join-Path $d 'kill-proof.json'), ($killProof | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))
  # Wait for the watchdog to publish its verdict instead of a fixed sleep.
  $vpath = Join-Path $d 'run.state.watchdog-verdict.json'
  $dl = (Get-Date).AddSeconds(60)
  while ((Get-Date) -lt $dl -and -not (Test-Path -LiteralPath $vpath)) { Start-Sleep -Milliseconds 200 }
  Invoke-Verify -CaseDir $d -CaseName 'WD-02' -Expect 'PASS' -Note 'lease expiry -> reclaim (identity proven)' | Out-Null
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
}

# ---------------------------------------------------------------- WD-03
if (& $selected 'WD-03') {
  Write-Output '== WD-03 worker tree fully reclaimed (multi-descendant) =='
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
  $d = New-CaseDir 'WD-03-multi-descendants'
  $run = Invoke-MainRun -CaseDir $d -Mode kill -RunSeconds 400 -WorkerCount 2
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  $hb = Wait-Heartbeats -CaseDir $d -MinCount 3 -TimeoutSeconds 30
  # Record the descendant tree from the OUTSIDE before the kill: independent of
  # whatever the watchdog later reports.
  $before = @()
  Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('ping -n 600 127.0.0.1') } |
    ForEach-Object { $before += [ordered]@{ pid = [int]$_.ProcessId; parent = [int]$_.ParentProcessId; name = $_.Name; created = $_.CreationDate } }
  [IO.File]::WriteAllText((Join-Path $d 'external-tree-before-kill.json'),
    ([ordered]@{ observedUtc = (Get-Date).ToUniversalTime().ToString('o'); heartbeats = $hb.heartbeats; processes = $before } | ConvertTo-Json -Depth 6),
    (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('  external_tree_before_kill=' + $before.Count + ' heartbeats=' + $hb.heartbeats)

  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  $vpath = Join-Path $d 'run.state.watchdog-verdict.json'
  $dl = (Get-Date).AddSeconds(60)
  while ((Get-Date) -lt $dl -and -not (Test-Path -LiteralPath $vpath)) { Start-Sleep -Milliseconds 200 }

  # Independent post-check: are any of those external pids still alive?
  $after = @()
  foreach ($b in $before) { $after += [ordered]@{ pid = $b.pid; alive = [bool](Get-Process -Id $b.pid -ErrorAction SilentlyContinue) } }
  [IO.File]::WriteAllText((Join-Path $d 'external-tree-after-reclaim.json'),
    ([ordered]@{ observedUtc = (Get-Date).ToUniversalTime().ToString('o'); checks = $after; stillAlive = @($after | Where-Object { $_.alive }).Count } | ConvertTo-Json -Depth 6),
    (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('  external_still_alive_after=' + @($after | Where-Object { $_.alive }).Count)

  Invoke-Verify -CaseDir $d -CaseName 'WD-03' -Expect 'PASS' -Note 'multi-level tree, all pids gone' | Out-Null
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
}

# ---------------------------------------------------------------- WD-04
if (& $selected 'WD-04') {
  Write-Output '== WD-04 heartbeat delay must not kill =='
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
  $d = New-CaseDir 'WD-04-heartbeat-delay'
  $run = Invoke-MainRun -CaseDir $d -Mode normal -RunSeconds 8 -InjectHeartbeatDelay
  $run.process.WaitForExit(120000) | Out-Null
  # Wait for the verdict file instead of a fixed sleep.
  $vpath = Join-Path $d 'run.state.watchdog-verdict.json'
  $dl = (Get-Date).AddSeconds(45)
  while ((Get-Date) -lt $dl -and -not (Test-Path -LiteralPath $vpath)) { Start-Sleep -Milliseconds 200 }
  # Extra assertion: the delay was actually injected (otherwise the case is vacuous).
  $injSeen = $false
  try {
    $st = Read-WdState -StateFile $run.stateFile
    $injSeen = [bool](@($st.events) | Where-Object { $_.kind -eq 'heartbeat_delay_injected' })
  } catch { }
  Write-Output ('  heartbeat_delay_injected=' + $injSeen)
  Invoke-Verify -CaseDir $d -CaseName 'WD-04' -Expect 'PASS' -Note 'delay < lease, no kill (injected=' + $injSeen + ')' | Out-Null
}

# ---------------------------------------------------------------- WD-05
# The injection must be layered ON a real, opened job. A fabricated state file
# with no jobName produces "never opened anything", which is NOT the scenario
# under test (loss of job control) and would grade a different failure.
if (& $selected 'WD-05') {
  Write-Output '== WD-05 job control lost => explicit FAIL, never PASS =='
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
  $d = New-CaseDir 'WD-05-no-job-control'
  # The injected watchdog must start WITH Main: the named job is destroyed when
  # its last handle closes, so a watchdog started after Main's death cannot open
  # it (measured: win32=2 ERROR_FILE_NOT_FOUND). Injection is therefore a launch
  # argument of the real run, not a second process started later.
  $run = Invoke-MainRun -CaseDir $d -Mode kill -RunSeconds 400 -WorkerCount 1 -WatchdogExtraArgs @('-InjectNoJobControl')
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  $hb = Wait-Heartbeats -CaseDir $d -MinCount 2 -TimeoutSeconds 30

  $wdw = Wait-WatchdogPid -CaseDir $d -TimeoutSeconds 25
  $st = Read-WdState -StateFile $run.stateFile
  [IO.File]::WriteAllText((Join-Path $d 'kill-proof.json'),
    ([ordered]@{ heartbeatsBeforeKill = $hb.heartbeats; injectedWatchdogPid = $wdw.pid; jobName = $st.jobName } | ConvertTo-Json),
    (New-Object System.Text.UTF8Encoding($false)))

  # Kill Main: the injected watchdog (already running, no job control) must then
  # decide without claiming a reclaim it cannot prove.
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  $vpath = Join-Path $d 'run.state.watchdog-verdict.json'
  $dl = (Get-Date).AddSeconds(90)
  while ((Get-Date) -lt $dl -and -not (Test-Path -LiteralPath $vpath)) { Start-Sleep -Milliseconds 200 }
  if (-not (Test-Path -LiteralPath $vpath)) { $problemsFromDriver += 'WD-05' }

  # Honest expectation: nothing was reclaimed (control was simulated lost), so the
  # verdict is NOT_VERIFIED. A FAIL would mean an observed violation; here the
  # decisive observation is simply not attainable. The behaviour check (did not
  # claim success) is recorded as its own finding and is asserted below.
  Invoke-Verify -CaseDir $d -CaseName 'WD-05' -Expect 'NOT_VERIFIED' -Note 'control lost: reclamation not proven, no false claim' | Out-Null
  $vj = Get-Content (Join-Path $d ('verify-' + (Split-Path $d -Leaf) + '.json')) -Raw | ConvertFrom-Json
  if ($vj.findings.fault_injection_no_false_success.verdict -ne 'PASS') {
    $problemsFromDriver += 'WD-05:false_success_claim'
  }
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
}

# ---------------------------------------------------------------- WD-06
# Same principle: the unreadable-PID-list injection must happen against a job the
# watchdog actually OPENED. Otherwise the case measures "no handle", not
# "handle present but QueryInformationJobObject unavailable".
if (& $selected 'WD-06') {
  Write-Output '== WD-06 opened job, unreadable PID list => downgrade =='
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
  $d = New-CaseDir 'WD-06-unreadable-list'
  $run = Invoke-MainRun -CaseDir $d -Mode kill -RunSeconds 400 -WorkerCount 1 -WatchdogExtraArgs @('-InjectUnreadableList')
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  $hb = Wait-Heartbeats -CaseDir $d -MinCount 2 -TimeoutSeconds 30
  $wdw = Wait-WatchdogPid -CaseDir $d -TimeoutSeconds 25

  # Kill Main only; the injected watchdog is already holding the job handle and
  # must downgrade instead of guessing (this is the real scenario).
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  $vpath = Join-Path $d 'run.state.watchdog-verdict.json'
  $dl = (Get-Date).AddSeconds(90)
  while ((Get-Date) -lt $dl -and -not (Test-Path -LiteralPath $vpath)) { Start-Sleep -Milliseconds 200 }
  if (-not (Test-Path -LiteralPath $vpath)) { $problemsFromDriver += 'WD-06' }
  [IO.File]::WriteAllText((Join-Path $d 'kill-proof.json'),
    ([ordered]@{ heartbeatsBeforeKill = $hb.heartbeats; injectedWatchdogPid = $wdw.pid; verdictPresent = (Test-Path -LiteralPath $vpath) } | ConvertTo-Json),
    (New-Object System.Text.UTF8Encoding($false)))

  Invoke-Verify -CaseDir $d -CaseName 'WD-06' -Expect 'NOT_VERIFIED' -Note 'opened job, list unreadable: downgraded, no reclaim claimed' | Out-Null
  $vj6 = Get-Content (Join-Path $d ('verify-' + (Split-Path $d -Leaf) + '.json')) -Raw | ConvertFrom-Json
  if ($vj6.findings.fault_injection_no_false_success.verdict -ne 'PASS') {
    $problemsFromDriver += 'WD-06:false_success_claim'
  }
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
}

# ---------------------------------------------------------------- WD-07
if (& $selected 'WD-07') {
  Write-Output '== WD-07 residual PID after terminate => FAIL =='
  Stop-WdProcs
  $d = New-CaseDir 'WD-07-residual-pid'
  # Synthetic watchdog evidence: every REQUIRED field is present and well-typed
  # so the only thing left to judge is the residual pid. If this came back
  # INSUFFICIENT_EVIDENCE the case would be vacuous; it must be FAIL.
  # No real process is harmed here.
  $synthetic = [ordered]@{
    schema = 1; role = 'watchdog'; runTag = (Split-Path $d -Leaf)
    watchdogPid = $PID
    watchdogTriple = @{ pid = $PID; startUtc = (Get-Date).ToUniversalTime().ToString('o'); owner = ([Security.Principal.WindowsIdentity]::GetCurrent().Name); capturedWhileAlive = $true }
    jobOwned = $true
    jobIdentity = [ordered]@{
      attemptCount = 1; opened = $true; openWin32 = 0
      fingerprintExpected = 4242; fingerprintObserved = 4242; fingerprintOk = $true
      proven = $true; error = $null
    }
    stageFinal = 'RECLAIMED'; mainLost = $true; normalClose = $false
    selfInJob = $false
    injections = @{ noJobControl = $false; unreadableList = $false }
    reclaim = [ordered]@{
      reason = 'synthetic residual-pid case'
      jobHandlePresent = $true; identityProven = $true; identityError = $null
      jobPidListOk = $true
      jobPidsBefore = @(11111, 22222); jobPidsBeforeCount = 2
      pidsBeforeTriples = @(
        [ordered]@{ pid = 11111; startUtc = '2026-12-04T00:00:00.0000000Z'; owner = 'X\Y'; capturedWhileAlive = $true },
        [ordered]@{ pid = 22222; startUtc = '2026-12-04T00:00:01.0000000Z'; owner = 'X\Y'; capturedWhileAlive = $true }
      )
      terminateJobOk = $true; terminateWin32 = 0
      jobPidsAfter = @(22222); jobPidsAfterCount = 1
      jobEmptyObserved = $false; jobEmptyPollCount = 5
      pidsStillAlive = @(22222)
      perPidGone = @(
        [ordered]@{ pid = 11111; gone = $true;  timedOut = $false; checks = 1; aliveAfterReclaim = $false },
        [ordered]@{ pid = 22222; gone = $false; timedOut = $true;  checks = 80; aliveAfterReclaim = $true }
      )
      error = 'timeout waiting for empty job'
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
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
  $d = New-CaseDir 'WD-08-watchdog-killed'
  $run = Invoke-MainRun -CaseDir $d -Mode kill -RunSeconds 400 -WorkerCount 1
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  $hb = Wait-Heartbeats -CaseDir $d -MinCount 2 -TimeoutSeconds 30

  # Kill the WATCHDOG first, then Main: this is the "guarantee lost" scenario.
  $wdw = Wait-WatchdogPid -CaseDir $d -TimeoutSeconds 25
  $wdPid = $wdw.pid
  if (-not $wdPid) {
    Write-Output '  [BLOCKED] watchdogPid never published; cannot run WD-08'
    $script:results += [pscustomobject]@{
      case = 'WD-08'; expected = 'LOST'; actual = 'BLOCKED'; verifierExit = $null
      ok = $false; note = 'watchdogPid not published'; dir = (Split-Path $d -Leaf)
    }
  } else {
  $wdKilled = $false
  try { Stop-Process -Id $wdPid -Force -ErrorAction Stop; $wdKilled = $true } catch { }

  # Record the worker tree before Main dies, then kill Main.
  $treeBefore = @()
  Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('ping -n 600 127.0.0.1') } |
    ForEach-Object { $treeBefore += [int]$_.ProcessId }
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }

  # Wait until the watchdog process is really gone, then let any survivor settle.
  $dl = (Get-Date).AddSeconds(20)
  while ((Get-Date) -lt $dl -and (Get-Process -Id $wdPid -ErrorAction SilentlyContinue)) { Start-Sleep -Milliseconds 100 }
  Start-Sleep -Milliseconds 1500

  $survivors = @($treeBefore | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
  [IO.File]::WriteAllText((Join-Path $d 'lost-proof.json'),
    ([ordered]@{
      watchdogPid = $wdPid; watchdogKilled = $wdKilled; heartbeatsBeforeKill = $hb.heartbeats
      treePidsBefore = $treeBefore; survivorsAfter = $survivors; survivorCount = $survivors.Count
      observedUtc = (Get-Date).ToUniversalTime().ToString('o')
    } | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('  watchdog_killed=' + $wdKilled + ' tree_before=' + $treeBefore.Count + ' survivors=' + $survivors.Count)

  Invoke-Verify -CaseDir $d -CaseName 'WD-08' -Expect 'LOST' -Note 'watchdog killed: reclamation guarantee lost' | Out-Null
  }
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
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
  allPassed = ($total -gt 0) -and ($passed -eq $total) -and (@($problemsFromDriver).Count -eq 0)
  driverProblems = @($problemsFromDriver)
  results   = $results
}
$path = Join-Path $EvidenceRoot ('r49-watchdog-summary-' + $stamp + '.json')
[IO.File]::WriteAllText($path, ($summary | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))

Write-Output ''
Write-Output ('WatchdogTests=' + $passed + '/' + $total + ' ' + $(if ($summary.allPassed) { 'ALL PASS' } else { 'FAILURES PRESENT' }))
Write-Output ('evidence=' + $path)
if ($summary.allPassed) { exit 0 } else { exit 1 }
