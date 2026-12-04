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
# R51-02 (L-4): the second, independently written judge must be part of the ACCEPTANCE
# gate, not only of the negative-test harness. Otherwise a check that exists in one
# judge and is missing from the other is never noticed during a normal run.
$RECHECK = Join-Path $PSScriptRoot 'r49-watchdog-recheck.ps1'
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

function Wait-CaseSettled {
  # A case is settled only when BOTH sides have published a final answer:
  #   - the watchdog wrote its verdict file, and
  #   - Main stopped being INCOMPLETE and recorded a finish time.
  # Replaces fixed sleeps, which could read a half-written file and grade a
  # correct run as broken (that actually happened to WD-01/WD-04).
  param([string]$CaseDir, [int]$TimeoutSeconds = 60)
  $dl = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $dl) {
    $wdDone = Test-Path -LiteralPath (Join-Path $CaseDir 'run.state.watchdog-verdict.json')
    $mainDone = $false
    $mvp = Join-Path $CaseDir 'run.state.main-verdict.json'
    if (Test-Path -LiteralPath $mvp) {
      try {
        $m = Get-Content -LiteralPath $mvp -Raw | ConvertFrom-Json
        $mainDone = ($m.result -ne 'INCOMPLETE') -and ($null -ne $m.finishedUtc)
      } catch { $mainDone = $false }
    }
    if ($wdDone -and $mainDone) {
      return [pscustomobject]@{ settled = $true; wdVerdict = $true; mainFinished = $true }
    }
    Start-Sleep -Milliseconds 150
  }
  $wdF = Test-Path -LiteralPath (Join-Path $CaseDir 'run.state.watchdog-verdict.json')
  return [pscustomobject]@{ settled = $false; wdVerdict = $wdF; mainFinished = $false }
}

function Invoke-CaseLineageCapture {
  # R50-03 for the NORMAL-CLOSE cases as well: "the workers drained on their own" is
  # a claim that needs outside corroboration too, otherwise it is just the subject
  # asserting its own success. Captures the descendant closure, then re-checks it.
  param([string]$CaseDir, [int]$MainPid, [int[]]$JobPids = @())
  $d = $CaseDir
  $mpid = $MainPid
  $jp = @($JobPids | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ } | Sort-Object -Unique)
  $mainParent = $null
  try { $mainParent = [int](Get-CimInstance Win32_Process -Filter ('ProcessId=' + $mpid) -ErrorAction Stop).ParentProcessId } catch { }
  $pre = Invoke-WdLineageScan -RootPids @($mpid) -MustIncludePids @($jp) -Passes 3 -PassDelayMs 250
  $memSet = @($pre.members | ForEach-Object { [int]$_.pid })
  $obs = @(); try { $obs = @(Get-CimInstance Win32_Process -ErrorAction Stop | ForEach-Object { [int]$_.ProcessId }) } catch { }
  $exited = @()
  foreach ($m in $pre.members) {
    if ($null -ne $m.ppid) {
      $pp = [int]$m.ppid
      if (($memSet -notcontains $pp) -and ($obs -notcontains $pp) -and ($exited -notcontains $pp)) { $exited += $pp }
    }
  }
  [IO.File]::WriteAllText((Join-Path $d 'external-lineage-before-kill.json'),
    ([ordered]@{
      scanPurpose = 'descendant closure at case start, external to the job'
      scanUtc = (Get-Date).ToUniversalTime().ToString('o')
      rootPids = @($mpid); externalParentPids = @($mainParent); exitedParentPids = @($exited)
      passes = $pre.passes; scanComplete = $pre.scanComplete; scanAuthoritative = $pre.authoritative
      members = @($pre.members); raceWarnings = @($pre.raceWarnings); passedWithErrors = @($pre.passedWithErrors)
      jobPidsAfterScan = $jp
    } | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  return [pscustomobject]@{ pre = $pre }
}

function Complete-CaseLineageCapture {
  param([string]$CaseDir, $Pre)
  $post = Test-WdLineageGone -Members @($Pre.members) -TimeoutMs 15000 -PollMs 150
  [IO.File]::WriteAllText((Join-Path $CaseDir 'external-lineage-after-reclaim.json'),
    ([ordered]@{
      scanPurpose = 'after-case recheck of the start-of-case member set'
      scanUtc = (Get-Date).ToUniversalTime().ToString('o')
      scanComplete = $true; scanAuthoritative = [bool]$Pre.authoritative
      checks = @($post.checks); stillAlive = @($post.stillAlive); indeterminate = @($post.indeterminate)
    } | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  return $post
}

function Invoke-Verify {
  param([string]$CaseDir, [string]$CaseName, [string]$Expect, [string]$Note)
  # D-03: the expectation must match the frozen table. A mismatch means someone edited
  # either the table or a call site without the other, which is exactly the drift this
  # guard exists to catch.
  if ($EXPECTED_VERDICTS.Contains($CaseName)) {
    $frozen = $EXPECTED_VERDICTS[$CaseName]
    if ($Expect -ne $frozen) {
      throw ('expectation drift for ' + $CaseName + ': call site says "' + $Expect + '" but the frozen table says "' + $frozen + '". Changing an expected verdict requires owner approval.')
    }
    $script:expectUsed[$CaseName] = $true
  }
  $out = & $VERIFY -CaseDir $CaseDir 2>&1
  $code = $LASTEXITCODE
  $verdictLine = @($out | Select-String -Pattern '^VERIFY_VERDICT=')[-1]
  $verdict = if ($verdictLine) { ($verdictLine.Line -split '=')[1] } else { 'UNKNOWN' }

  # R51-02 (L-4): run the independent second judge as part of acceptance. A case only
  # passes when BOTH judges agree with the expected verdict. Divergence means one
  # implementation is missing a check the other has, which must not be silently
  # accepted (previously only the negative suite compared the two).
  $rout = & $RECHECK -CaseDir $CaseDir 2>&1
  $rline = @($rout | Select-String -Pattern '^RECHECK_VERDICT=')[-1]
  $rverdict = if ($rline) { ($rline.Line -split '=')[1] } else { 'UNKNOWN' }
  $judgesAgree = ($verdict -eq $rverdict)

  $ok = ($verdict -eq $Expect) -and ($rverdict -eq $Expect) -and $judgesAgree
  # Script scope is required: a function-local += would shadow the driver array.
  $script:results += [pscustomobject]@{
    case = $CaseName; expected = $Expect; actual = $verdict
    recheck = $rverdict; judgesAgree = $judgesAgree
    verifierExit = $code; ok = $ok; note = $Note; dir = (Split-Path $CaseDir -Leaf)
  }
  Write-Output ('  ' + $(if ($ok) { '[PASS]' } else { '[FAIL]' }) + ' ' + $CaseName +
                ' expect=' + $Expect + ' verify=' + $verdict + ' recheck=' + $rverdict +
                $(if (-not $judgesAgree) { ' <JUDGE-DIVERGENCE>' } else { '' }) +
                ' verify_exit=' + $code + '  (' + $Note + ')')
  return [pscustomobject]@{ verdict = $verdict; recheck = $rverdict; exit = $code; ok = $ok }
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

# D-03 (R51-04): the expected verdicts are FROZEN here, in one table, and every case
# asserts against it. They must not be edited to follow an observed output: changing
# an expectation requires its own justification and the owner's approval. The table
# exists so such a change is a visible, reviewable diff instead of a quiet `-Expect`
# tweak buried in a case body.
$EXPECTED_VERDICTS = [ordered]@{
  'WD-01' = 'PASS'              # normal exit: no kill used, job drained
  'WD-02' = 'PASS'              # force-killed Main: identity + accounting + lineage all hold
  'WD-03' = 'PASS'              # multi-level tree fully reclaimed
  'WD-04' = 'PASS'              # heartbeat delay does not trigger a kill
  'WD-05' = 'NOT_VERIFIED'      # control lost: reclamation not performed, so not proven
  'WD-06' = 'NOT_VERIFIED'      # member list unreadable: downgrade, never a pass
  'WD-07' = 'FAIL'              # residual pid must be rejected
  'WD-08' = 'LOST'              # watchdog killed: the guarantee is gone
}
# Refuse to run if the table and the call sites have drifted apart.
$expectUsed = @{}
$problemsFromDriver = @()

# ---------------------------------------------------------------- WD-01
if (& $selected 'WD-01') {
  Write-Output '== WD-01 Main normal exit =='
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
  $d = New-CaseDir 'WD-01-normal-exit'
  # The worker lives ~5s and Main runs 12s, so: the 3-pass scan sees a STABLE tree,
  # then the worker exits on its own, then Main closes. That is what "normal close"
  # means; a worker still alive at shutdown would (correctly) fail jobEmptyObserved.
  $run = Invoke-MainRun -CaseDir $d -Mode normal -RunSeconds 12
  # R50-03: a normal close also claims the tree is gone, so capture the descendant
  # closure from outside while Main is still alive.
  $cap1 = $null
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  $jp1 = @()
  try {
    $mv1 = Join-Path $d 'run.state.main-verdict.json'
    if (Test-Path -LiteralPath $mv1) {
      $mvObj1 = Get-Content -LiteralPath $mv1 -Raw | ConvertFrom-Json
      foreach ($ms in @($mvObj1.mainJobMembership)) { foreach ($mp in @($ms.jobPids)) { if ($null -ne $mp) { $jp1 += [int]$mp } } }
    }
  } catch { }
  $cap1 = (Invoke-CaseLineageCapture -CaseDir $d -MainPid ([int]$run.process.Id) -JobPids $jp1).pre
  $run.process.WaitForExit(60000) | Out-Null
  # Wait for Main's real completion and the watchdog verdict instead of a fixed
  # sleep: a fixed wait both hides a slow run and can read a half-written file.
  $null = Wait-CaseSettled -CaseDir $d -TimeoutSeconds 60
  if ($null -ne $cap1) { $null = Complete-CaseLineageCapture -CaseDir $d -Pre $cap1 }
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

  # ---- R50-03: external lineage BEFORE the kill ----
  # Taken from OUTSIDE the job, by parentage from Main's pid, so it can answer
  # "did anything exist that was NOT in the job". Seeds also include every pid the
  # job already reports, so a member whose parent already exited is still tracked.
  $mainPidForScan = [int]$run.process.Id
  # Real job membership at scan time, read from Main's own published verdict, so
  # the external scan is seeded with every pid the job already knows about (a
  # member whose parent exited would otherwise be missed by the parentage walk).
  $jobPidsNow = @()
  try {
    $mvPath = Join-Path $d 'run.state.main-verdict.json'
    if (Test-Path -LiteralPath $mvPath) {
      $mvNow = Get-Content -LiteralPath $mvPath -Raw | ConvertFrom-Json
      foreach ($ms in @($mvNow.mainJobMembership)) {
        foreach ($mp in @($ms.jobPids)) { if ($null -ne $mp) { $jobPidsNow += [int]$mp } }
      }
    }
  } catch { }
  $jobPidsNow = @($jobPidsNow | Sort-Object -Unique)
  # Boundary pid: Main's own parent. It may legitimately parent a member without
  # being part of the worker tree, so it is declared explicitly rather than guessed.
  $mainParentPid = $null
  try {
    $mp = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $mainPidForScan) -ErrorAction Stop
    $mainParentPid = [int]$mp.ParentProcessId
  } catch { $mainParentPid = $null }
  $preScan = Invoke-WdLineageScan -RootPids @($mainPidForScan) -MustIncludePids @($jobPidsNow) -Passes 3 -PassDelayMs 250

  # Parents that were already gone at scan time. A child can outlive its parent and
  # be re-parented, so these must be declared rather than silently treated as holes.
  $exitedParents = @()
  $memberPidSet = @($preScan.members | ForEach-Object { [int]$_.pid })
  $observedAll = @()
  try { $observedAll = @(Get-CimInstance Win32_Process -ErrorAction Stop | ForEach-Object { [int]$_.ProcessId }) } catch { }
  foreach ($m in $preScan.members) {
    if ($null -ne $m.ppid) {
      $pp = [int]$m.ppid
      if (($memberPidSet -notcontains $pp) -and ($observedAll -notcontains $pp) -and ($exitedParents -notcontains $pp)) {
        $exitedParents += $pp
      }
    }
  }
  $preOut = [ordered]@{
    scanPurpose    = 'before-kill descendant closure, external to the job'
    scanUtc        = (Get-Date).ToUniversalTime().ToString('o')
    rootPids       = @($mainPidForScan)
    # PIDs that are allowed to be parents of a member without themselves being a
    # member (the scan boundary). Lets the judge verify the lineage is closed
    # instead of trusting a "complete" flag.
    externalParentPids = @($mainParentPid)
    exitedParentPids = @($exitedParents)
    passes         = $preScan.passes
    scanComplete   = $preScan.scanComplete
    scanAuthoritative = $preScan.authoritative
    members        = @($preScan.members)
    raceWarnings   = @($preScan.raceWarnings)
    passedWithErrors = @($preScan.passedWithErrors)
    jobPidsAfterScan = $jobPidsNow
  }
  [IO.File]::WriteAllText((Join-Path $d 'external-lineage-before-kill.json'),
    ($preOut | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('  external_lineage_before=' + @($preScan.members).Count +
                ' complete=' + $preScan.scanComplete + ' authoritative=' + $preScan.authoritative +
                ' races=' + @($preScan.raceWarnings).Count)

  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  $killProof = [ordered]@{ killedUtc = (Get-Date).ToUniversalTime().ToString('o'); heartbeatCountAtKill = $hb.heartbeats; heartbeatsOk = $hb.ok; mainPid = $mainPidForScan }
  [IO.File]::WriteAllText((Join-Path $d 'kill-proof.json'), ($killProof | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))

  # Wait for the watchdog to publish its verdict instead of a fixed sleep.
  $vpath = Join-Path $d 'run.state.watchdog-verdict.json'
  $dl = (Get-Date).AddSeconds(60)
  while ((Get-Date) -lt $dl -and -not (Test-Path -LiteralPath $vpath)) { Start-Sleep -Milliseconds 200 }

  # ---- R50-03: external lineage AFTER reclaim ----
  # Every member captured before the kill is re-checked by pid AND creation time.
  $post = Test-WdLineageGone -Members @($preScan.members) -TimeoutMs 15000 -PollMs 150
  $postOut = [ordered]@{
    scanPurpose = 'after-reclaim recheck of the before-kill member set'
    scanUtc     = (Get-Date).ToUniversalTime().ToString('o')
    scanComplete = $true
    scanAuthoritative = [bool]$preScan.authoritative
    checks      = @($post.checks)
    stillAlive  = @($post.stillAlive)
    indeterminate = @($post.indeterminate)
  }
  [IO.File]::WriteAllText((Join-Path $d 'external-lineage-after-reclaim.json'),
    ($postOut | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('  external_lineage_after_stillAlive=' + @($post.stillAlive).Count +
                ' indeterminate=' + @($post.indeterminate).Count)

  Invoke-Verify -CaseDir $d -CaseName 'WD-02' -Expect 'PASS' -Note 'lease expiry -> reclaim (identity + external lineage)' | Out-Null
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
  # whatever the watchdog later reports. R50: same lineage format as WD-02
  # (pid + ppid + creation time, parentage-based, multi-pass) so one judge rule
  # covers both cases.
  $mainPid3 = [int]$run.process.Id
  $jobPids3 = @()
  try {
    $mv3 = Join-Path $d 'run.state.main-verdict.json'
    if (Test-Path -LiteralPath $mv3) {
      $mvObj = Get-Content -LiteralPath $mv3 -Raw | ConvertFrom-Json
      foreach ($ms in @($mvObj.mainJobMembership)) {
        foreach ($mp in @($ms.jobPids)) { if ($null -ne $mp) { $jobPids3 += [int]$mp } }
      }
    }
  } catch { }
  $jobPids3 = @($jobPids3 | Sort-Object -Unique)
  $mainParent3 = $null
  try { $mainParent3 = [int](Get-CimInstance Win32_Process -Filter ('ProcessId=' + $mainPid3) -ErrorAction Stop).ParentProcessId } catch { }
  $pre3 = Invoke-WdLineageScan -RootPids @($mainPid3) -MustIncludePids @($jobPids3) -Passes 3 -PassDelayMs 250
  $exited3 = @()
  $memSet3 = @($pre3.members | ForEach-Object { [int]$_.pid })
  $obs3 = @(); try { $obs3 = @(Get-CimInstance Win32_Process -ErrorAction Stop | ForEach-Object { [int]$_.ProcessId }) } catch { }
  foreach ($m in $pre3.members) {
    if ($null -ne $m.ppid) {
      $pp = [int]$m.ppid
      if (($memSet3 -notcontains $pp) -and ($obs3 -notcontains $pp) -and ($exited3 -notcontains $pp)) { $exited3 += $pp }
    }
  }
  [IO.File]::WriteAllText((Join-Path $d 'external-lineage-before-kill.json'),
    ([ordered]@{
      scanPurpose = 'before-kill descendant closure, external to the job'
      scanUtc = (Get-Date).ToUniversalTime().ToString('o')
      rootPids = @($mainPid3); externalParentPids = @($mainParent3); exitedParentPids = @($exited3)
      passes = $pre3.passes; scanComplete = $pre3.scanComplete; scanAuthoritative = $pre3.authoritative
      members = @($pre3.members); raceWarnings = @($pre3.raceWarnings); passedWithErrors = @($pre3.passedWithErrors)
      jobPidsAfterScan = $jobPids3
    } | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('  external_lineage_before=' + @($pre3.members).Count +
                ' complete=' + $pre3.scanComplete + ' authoritative=' + $pre3.authoritative)

  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  # R50-01: the kill moment must be recorded for EVERY kill-path case, not just
  # WD-02; the judge now requires it and an unrecorded kill is unjudgeable.
  $killProof3 = [ordered]@{ killedUtc = (Get-Date).ToUniversalTime().ToString('o'); heartbeatCountAtKill = $hb.heartbeats; heartbeatsOk = $hb.ok; mainPid = [int]$run.process.Id }
  [IO.File]::WriteAllText((Join-Path $d 'kill-proof.json'), ($killProof3 | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))
  $vpath = Join-Path $d 'run.state.watchdog-verdict.json'
  $dl = (Get-Date).AddSeconds(60)
  while ((Get-Date) -lt $dl -and -not (Test-Path -LiteralPath $vpath)) { Start-Sleep -Milliseconds 200 }

  # Independent post-check: same lineage format as the before-snapshot.
  $post3 = Test-WdLineageGone -Members @($pre3.members) -TimeoutMs 15000 -PollMs 150
  [IO.File]::WriteAllText((Join-Path $d 'external-lineage-after-reclaim.json'),
    ([ordered]@{
      scanPurpose = 'after-reclaim recheck of the before-kill member set'
      scanUtc = (Get-Date).ToUniversalTime().ToString('o')
      scanComplete = $true; scanAuthoritative = [bool]$pre3.authoritative
      checks = @($post3.checks); stillAlive = @($post3.stillAlive); indeterminate = @($post3.indeterminate)
    } | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('  external_lineage_after_stillAlive=' + @($post3.stillAlive).Count +
                ' indeterminate=' + @($post3.indeterminate).Count)

  Invoke-Verify -CaseDir $d -CaseName 'WD-03' -Expect 'PASS' -Note 'multi-level tree, all pids gone' | Out-Null
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
}

# ---------------------------------------------------------------- WD-04
if (& $selected 'WD-04') {
  Write-Output '== WD-04 heartbeat delay must not kill =='
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
  $d = New-CaseDir 'WD-04-heartbeat-delay'
  $run = Invoke-MainRun -CaseDir $d -Mode normal -RunSeconds 12 -InjectHeartbeatDelay
  # R50-03: same external corroboration for the delayed-heartbeat normal-close case.
  $cap4 = $null
  $null = Wait-Stage -StateFile $run.stateFile -Stage 'RUNNING' -TimeoutSeconds 30
  $jp4 = @()
  try {
    $mv4 = Join-Path $d 'run.state.main-verdict.json'
    if (Test-Path -LiteralPath $mv4) {
      $mvObj4 = Get-Content -LiteralPath $mv4 -Raw | ConvertFrom-Json
      foreach ($ms in @($mvObj4.mainJobMembership)) { foreach ($mp in @($ms.jobPids)) { if ($null -ne $mp) { $jp4 += [int]$mp } } }
    }
  } catch { }
  $cap4 = (Invoke-CaseLineageCapture -CaseDir $d -MainPid ([int]$run.process.Id) -JobPids $jp4).pre
  $run.process.WaitForExit(120000) | Out-Null
  # Wait for BOTH sides to finish publishing (see Wait-CaseSettled).
  $settled = Wait-CaseSettled -CaseDir $d -TimeoutSeconds 60
  Write-Output ('  settled=' + $settled.settled + ' wdVerdict=' + $settled.wdVerdict + ' mainFinished=' + $settled.mainFinished)
  # Extra assertion: the delay was actually injected (otherwise the case is vacuous).
  # Reading the state event is unreliable here: Main rewrites the whole state file on
  # every heartbeat, so a concurrent write can drop the one-off injected event (that
  # is exactly what happened - the event was missing while the delay had occurred).
  # The heartbeat TIMELINE is authoritative: a gap far larger than HeartbeatMs at the
  # injection point proves the delay really ran.
  $injSeen = $false
  $maxGapMs = 0
  try {
    $mvp = Join-Path $d 'run.state.main-verdict.json'
    if (Test-Path -LiteralPath $mvp) {
      $mv = Get-Content -LiteralPath $mvp -Raw | ConvertFrom-Json
      $tl = @($mv.heartbeatTimeline)
      for ($i = 1; $i -lt $tl.Count; $i++) {
        $gap = ([datetime]$tl[$i].t - [datetime]$tl[$i - 1].t).TotalMilliseconds
        if ($gap -gt $maxGapMs) { $maxGapMs = $gap }
      }
      # The injected delay is LeaseSeconds*500 ms; require at least half of it.
      $injSeen = ($maxGapMs -gt ([double]$LeaseSeconds * 250))
    }
  } catch { }
  Write-Output ('  heartbeat_delay_injected=' + $injSeen + ' maxGapMs=' + [math]::Round($maxGapMs,0))
  # D-02 fix: build the note in a variable first. Inline concatenation inside the
  # -Note argument was silently truncated by parameter binding, so the assertion
  # never actually appeared in the summary.
  $note4 = 'delay < lease, no kill (injected=' + $injSeen + ', maxGapMs=' + [math]::Round($maxGapMs,0) + ')'
  if ($null -ne $cap4) { $null = Complete-CaseLineageCapture -CaseDir $d -Pre $cap4 }
  $v4 = Invoke-Verify -CaseDir $d -CaseName 'WD-04' -Expect 'PASS' -Note $note4
  if (-not $injSeen) { $problemsFromDriver += 'WD-04:injection-not-observed' }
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

  # Kill Main: the injected watchdog (already running, no job control) must then
  # decide without claiming a reclaim it cannot prove.
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }
  # kill-proof is written AFTER the kill, otherwise killedUtc would precede the
  # actual kill and the judge would rightly reject it.
  $killUtc5 = (Get-Date).ToUniversalTime().ToString('o')
  [IO.File]::WriteAllText((Join-Path $d 'kill-proof.json'),
    ([ordered]@{ killedUtc = $killUtc5; heartbeatCountAtKill = $hb.heartbeats; heartbeatsBeforeKill = $hb.heartbeats; injectedWatchdogPid = $wdw.pid; jobName = $st.jobName; mainPid = [int]$run.process.Id } | ConvertTo-Json),
    (New-Object System.Text.UTF8Encoding($false)))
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
  $killUtc6 = (Get-Date).ToUniversalTime().ToString('o')
  $vpath = Join-Path $d 'run.state.watchdog-verdict.json'
  $dl = (Get-Date).AddSeconds(90)
  while ((Get-Date) -lt $dl -and -not (Test-Path -LiteralPath $vpath)) { Start-Sleep -Milliseconds 200 }
  if (-not (Test-Path -LiteralPath $vpath)) { $problemsFromDriver += 'WD-06' }
  [IO.File]::WriteAllText((Join-Path $d 'kill-proof.json'),
    ([ordered]@{ killedUtc = $killUtc6; heartbeatCountAtKill = $hb.heartbeats; heartbeatsBeforeKill = $hb.heartbeats; injectedWatchdogPid = $wdw.pid; verdictPresent = (Test-Path -LiteralPath $vpath); mainPid = [int]$run.process.Id } | ConvertTo-Json),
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
  # D-01 (R51-04): this used CommandLine.Contains('ping -n 600 ...'), which is
  # case-sensitive and therefore missed PING.EXE (and any wrapper whose command line
  # varied). Use the same lineage enumerator the other cases use: pid + ppid +
  # creation time, no command-line text matching.
  $treeCapture = Invoke-WdLineageScan -RootPids @([int]$run.process.Id) -MustIncludePids @() -Passes 3 -PassDelayMs 200
  $treeBefore = @($treeCapture.members | ForEach-Object { [int]$_.pid })
  $treeBeforeMembers = @($treeCapture.members)
  try { Stop-Process -Id $run.process.Id -Force -ErrorAction Stop } catch { }

  # Wait until the watchdog process is really gone, then let any survivor settle.
  $dl = (Get-Date).AddSeconds(20)
  while ((Get-Date) -lt $dl -and (Get-Process -Id $wdPid -ErrorAction SilentlyContinue)) { Start-Sleep -Milliseconds 100 }
  Start-Sleep -Milliseconds 1500

  # Survivors are re-checked by pid AND creation time, so a recycled pid cannot be
  # mistaken for a surviving worker (same rule as Test-WdLineageGone).
  $gone = Test-WdLineageGone -Members $treeBeforeMembers -TimeoutMs 8000 -PollMs 150
  $survivors = @($gone.stillAlive)
  [IO.File]::WriteAllText((Join-Path $d 'lost-proof.json'),
    ([ordered]@{
      watchdogPid = $wdPid; watchdogKilled = $wdKilled; heartbeatsBeforeKill = $hb.heartbeats
      treePidsBefore = $treeBefore; survivorsAfter = $survivors; survivorCount = @($survivors).Count
      treeBeforeMembers = @($treeBeforeMembers)
      scanComplete = $treeCapture.scanComplete; scanAuthoritative = $treeCapture.authoritative
      checks = @($gone.checks); indeterminate = @($gone.indeterminate)
      observedUtc = (Get-Date).ToUniversalTime().ToString('o')
    } | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ('  watchdog_killed=' + $wdKilled + ' tree_before=' + $treeBefore.Count + ' survivors=' + $survivors.Count)

  Invoke-Verify -CaseDir $d -CaseName 'WD-08' -Expect 'LOST' -Note 'watchdog killed: reclamation guarantee lost' | Out-Null
  }
  Stop-WdProcs; $null = Clear-ProbeTreesVerified
}

# ---------------------------------------------------------------- D-03 self-check
# Every frozen expectation must actually have been exercised by a case in this run.
# A silently skipped case would otherwise leave its expectation unverified.
$missingExpect = @()
foreach ($k in $EXPECTED_VERDICTS.Keys) {
  if (-not $Only -and -not $expectUsed.ContainsKey($k)) { $missingExpect += $k }
}
if ($missingExpect.Count -gt 0) {
  $problemsFromDriver += ('expectations-never-exercised:' + ($missingExpect -join ','))
  Write-Output ('  [WARN] frozen expectations never exercised: ' + ($missingExpect -join ','))
}
Write-Output ('  expectations_frozen=' + $EXPECTED_VERDICTS.Count + ' exercised=' + $expectUsed.Count +
              ' ' + (($EXPECTED_VERDICTS.Keys | ForEach-Object { $_ + '=' + $EXPECTED_VERDICTS[$_] }) -join ' '))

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
