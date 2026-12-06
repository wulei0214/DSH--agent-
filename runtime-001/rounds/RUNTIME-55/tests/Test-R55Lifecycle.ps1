#requires -Version 5.1
<#
  RUNTIME-55 生命周期接入与进程观测确定性测试（TASK-03）。

  核心主张：R54.Lifecycle 不是只活在 R54 测试里，而是 R55 统一入口的真实执行路径。
  本套件用真实子进程（powershell 短脚本）验证：
    * 正常完成 -> COMPLETED
    * 超时      -> TIMED_OUT，且 Main 侧不等成无限
    * 无进展    -> STALLED（输出冻结与进程存活分开观测）
    * 进程被杀  -> FAILED，绝不误判 COMPLETE
    * 心跳      -> 不刷新最后进展时间（不冒充业务进展）
    * PID 复用  -> 被识别，不把复活进程当原 Worker

  时间控制：deadline / no-progress 一律用注入时钟，不在墙上等。
  真实进程用例只等待该进程实际存活的那一小段时间。
#>
[CmdletBinding()]
param(
  [string]$RoundRoot,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $RoundRoot) { $RoundRoot = [IO.Path]::GetFullPath((Join-Path $scriptRoot '..')) }
if (-not $OutDir) { $OutDir = Join-Path $RoundRoot 'evidence\rc-lifecycle' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$results = New-Object System.Collections.ArrayList
$script:failures = 0

function Add-Result {
  param([string]$Id, [bool]$Pass, [string]$Detail)
  $null = $results.Add([ordered]@{ id = $Id; pass = $Pass; detail = $Detail; atUtc = (Get-Date).ToUniversalTime().ToString('o') })
  if (-not $Pass) { $script:failures++ }
  Write-Output (('{0} {1} :: {2}' -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Id, $Detail))
}

function Write-Summary {
  $summary = [ordered]@{
    schema   = 1
    ranAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    failures = $script:failures
    total    = $results.Count
    results  = $results
  }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'test-output.json') -Encoding UTF8
  Write-Output ('R55-LIFECYCLE-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
}

$roundsRoot = [IO.Path]::GetFullPath((Join-Path $scriptRoot '..\..'))
$lifecycleModule = Join-Path $roundsRoot 'RUNTIME-54\impl\lifecycle\R54.Lifecycle.psm1'
$watchModule = Join-Path $RoundRoot 'impl\processwatch\R55.ProcessWatch.psm1'

foreach ($m in @($lifecycleModule, $watchModule)) {
  if (-not (Test-Path -LiteralPath $m)) {
    Add-Result 'MODULE-LOAD' $false ('missing: ' + $m)
    Write-Summary
    exit 2
  }
}
Import-Module $lifecycleModule -Force
Import-Module $watchModule -Force
Add-Result 'MODULE-LOAD-R54-LIFECYCLE' $true $lifecycleModule
Add-Result 'MODULE-LOAD-R55-PROCESSWATCH' $true $watchModule

# R54 的既有导出必须仍在（证明是复用而不是复制）。
foreach ($fn in @('New-R54LifecycleConfig', 'New-R54ChildTracker', 'Update-R54ChildProgress',
                  'Get-R54WaitState', 'Wait-R54Child', 'Stop-R54Child')) {
  Add-Result ('REUSE-R54-' + $fn) ([bool](Get-Command $fn -ErrorAction SilentlyContinue)) 'R55 dispatcher consumes this R54 export'
}

$work = Join-Path $OutDir ('work-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null

# 注入时钟：hashtable 是引用类型，读/推进共用一个时刻。
function New-Clock {
  param([datetime]$Start)
  $c = @{ now = $Start }
  return [pscustomobject]@{
    Now   = { $c["now"] }.GetNewClosure()
    Advance = { param($sec) $c["now"] = $c["now"].AddSeconds($sec) }.GetNewClosure()
  }
}

# 统一用 System.Diagnostics.Process 启动真实子进程：Start-Process -PassThru 的
# .ExitCode 在重定向场景下不可靠，而生产派发器走的就是 ProcessStartInfo 这条路径。
function Start-RealChild {
  param([string]$ScriptPath, [string]$StdoutPath, [string]$StderrPath)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = 'powershell.exe'
  $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $ScriptPath + '"'
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.CreateNoWindow = $true
  $p = New-Object System.Diagnostics.Process
  $p.StartInfo = $psi
  $null = $p.Start()
  return $p
}

function Stop-RealChild {
  param($Process)
  if (-not $Process) { return }
  try {
    if (-not $Process.HasExited) {
      $null = (& taskkill /T /F /PID $Process.Id 2>&1 | Out-String)
      $null = $Process.WaitForExit(5000)
    }
  } catch { }
}
# ---------------------------------------------------------------- A. 正常完成
$clock = New-Clock ([datetime]::UtcNow)
$cfg = New-R54LifecycleConfig -TotalDeadlineSeconds 60 -NoProgressSeconds 20 -PollMilliseconds 1 `
  -ChildStatePath (Join-Path $work 'c1-state.json') -ParentResultPath (Join-Path $work 'c1-result.json') `
  -CancelLogPath (Join-Path $work 'c1-cancel.json')
$t1 = New-R54ChildTracker -ChildId 'c1' -SessionId 's1' -StatePath (Join-Path $work 'c1-state.json') -StartedUtc (& $clock.Now)
$script:n1 = 0
$probe1 = {
  $script:n1++
  if ($script:n1 -ge 3) { $null = Update-R54ChildProgress -Tracker $t1 -Kind 'complete' -NowUtc (& $clock.Now) }
  else { $null = Update-R54ChildProgress -Tracker $t1 -Kind 'token' -NowUtc (& $clock.Now) }
  & $clock.Advance 1
}.GetNewClosure()
$r1 = Wait-R54Child -Tracker $t1 -Config $cfg -NowUtc $clock.Now -Sleep { param($ms) } -ProgressProbe $probe1
Add-Result 'L-COMPLETE-terminal' ($r1.workerStatus -eq 'COMPLETED') ('status=' + $r1.workerStatus)
Add-Result 'L-COMPLETE-no-cancel-log-side-effect' ($null -eq $r1.failureReason -or $r1.failureReason -eq 'COMPLETED') ('reason=' + $r1.failureReason)

# ---------------------------------------------------------------- B. 总 deadline 必须收敛
$clock2 = New-Clock ([datetime]::UtcNow)
$cfg2 = New-R54LifecycleConfig -TotalDeadlineSeconds 30 -NoProgressSeconds 300 -PollMilliseconds 1 `
  -ChildStatePath (Join-Path $work 'c2-state.json') -ParentResultPath (Join-Path $work 'c2-result.json') `
  -CancelLogPath (Join-Path $work 'c2-cancel.json')
$t2 = New-R54ChildTracker -ChildId 'c2' -SessionId 's2' -StatePath (Join-Path $work 'c2-state.json') -StartedUtc (& $clock2.Now)
$probe2 = {
  # 一直有进展，但总时长超过 deadline；必须被 deadline 收敛，不能靠无进展兜底。
  $null = Update-R54ChildProgress -Tracker $t2 -Kind 'token' -NowUtc (& $clock2.Now)
  & $clock2.Advance 5
}.GetNewClosure()
$r2 = Wait-R54Child -Tracker $t2 -Config $cfg2 -NowUtc $clock2.Now -Sleep { param($ms) } -ProgressProbe $probe2
Add-Result 'L-DEADLINE-times-out' ($r2.workerStatus -eq 'TIMED_OUT') ('status=' + $r2.workerStatus + ' elapsed=' + $r2.elapsedSeconds)
Add-Result 'L-DEADLINE-bounded' ($r2.elapsedSeconds -ge 30 -and $r2.elapsedSeconds -le 40) ('elapsed=' + $r2.elapsedSeconds)

# ---------------------------------------------------------------- C. 无进展 -> STALLED
$clock3 = New-Clock ([datetime]::UtcNow)
$cfg3 = New-R54LifecycleConfig -TotalDeadlineSeconds 600 -NoProgressSeconds 15 -PollMilliseconds 1 `
  -ChildStatePath (Join-Path $work 'c3-state.json') -ParentResultPath (Join-Path $work 'c3-result.json') `
  -CancelLogPath (Join-Path $work 'c3-cancel.json')
$t3 = New-R54ChildTracker -ChildId 'c3' -SessionId 's3' -StatePath (Join-Path $work 'c3-state.json') -StartedUtc (& $clock3.Now)
$probe3 = {
  # 只发心跳：证明进程活着，但没有任何业务进展。
  $null = Update-R54ChildProgress -Tracker $t3 -Kind 'heartbeat' -NowUtc (& $clock3.Now)
  & $clock3.Advance 3
}.GetNewClosure()
$r3 = Wait-R54Child -Tracker $t3 -Config $cfg3 -NowUtc $clock3.Now -Sleep { param($ms) } -ProgressProbe $probe3
Add-Result 'L-STALL-heartbeat-is-not-progress' ($r3.workerStatus -eq 'STALLED') ('status=' + $r3.workerStatus + ' reason=' + $r3.failureReason)
Add-Result 'L-STALL-fired-before-deadline' ($r3.elapsedSeconds -lt 600) ('elapsed=' + $r3.elapsedSeconds)

# ---------------------------------------------------------------- D. 心跳确实不刷新 LastProgressUtc
$tx = New-R54ChildTracker -ChildId 'cx' -SessionId 'sx' -StartedUtc ([datetime]::UtcNow)
$before = $tx.LastProgressUtc
$null = Update-R54ChildProgress -Tracker $tx -Kind 'heartbeat' -NowUtc ([datetime]::UtcNow.AddSeconds(30))
Add-Result 'L-HEARTBEAT-does-not-advance-progress' ($tx.LastProgressUtc -eq $before) ('before=' + $before.ToString('o') + ' after=' + $tx.LastProgressUtc.ToString('o'))
Add-Result 'L-HEARTBEAT-records-liveness' ($null -ne $tx.HeartbeatUtc) ('heartbeat=' + $tx.HeartbeatUtc)

# ---------------------------------------------------------------- E. 构造期拒绝无界等待
$threw = $false
try { $null = New-R54LifecycleConfig -TotalDeadlineSeconds 0 } catch { $threw = $true }
Add-Result 'L-REJECT-zero-deadline' $threw 'deadline 0 must throw (no unbounded wait)'
$threw = $false
try { $null = New-R54LifecycleConfig -NoProgressSeconds 0 } catch { $threw = $true }
Add-Result 'L-REJECT-zero-noprogress' $threw 'no-progress 0 must throw'

# ---------------------------------------------------------------- F. 真实子进程：正常退出
$scriptPath = Join-Path $work 'fast.ps1'
Set-Content -LiteralPath $scriptPath -Encoding UTF8 -Value @'
Start-Sleep -Milliseconds 400
exit 0
'@
$stdoutF = Join-Path $work 'fast.out'
$procF = Start-RealChild -ScriptPath $scriptPath -StdoutPath $stdoutF -StderrPath (Join-Path $work 'fast.err')
$startUtc = [datetime]::UtcNow
$cfgF = New-R54LifecycleConfig -TotalDeadlineSeconds 30 -NoProgressSeconds 20 -PollMilliseconds 100 `
  -ChildStatePath (Join-Path $work 'cf-state.json') -ParentResultPath (Join-Path $work 'cf-result.json') `
  -CancelLogPath (Join-Path $work 'cf-cancel.json')
$tf = New-R54ChildTracker -ChildId 'cf' -SessionId 'sf' -StatePath (Join-Path $work 'cf-state.json') -StartedUtc $startUtc -ProcessId $procF.Id
$procStartF = $startUtc
try { $procStartF = $procF.StartTime.ToUniversalTime() } catch { }
$sf = [pscustomobject]@{ LastLength = -1; GrewAtCount = 0; ProcessStartUtc = $procStartF; ProcessObject = $procF
  TerminalRecorded = $false; ProcessGoneUtc = $null; ExitCode = $null; FinalFramePresent = $false; PidReuseDetected = $false }
$probeF = { Update-R55ProgressFromStdout -Tracker $tf -StdoutJsonlPath $stdoutF -State $sf -ProcessId $procF.Id }.GetNewClosure()
$rf = Wait-R54Child -Tracker $tf -Config $cfgF -NowUtc { [datetime]::UtcNow } -Sleep { param($ms) Start-Sleep -Milliseconds $ms } -ProgressProbe $probeF
Add-Result 'L-REAL-fast-process-terminal' (@('COMPLETED','FAILED') -contains $rf.workerStatus) ('status=' + $rf.workerStatus + ' reason=' + $rf.failureReason)
Add-Result 'L-REAL-fast-exit-code-zero' ($sf.ExitCode -eq 0) ('exit=' + $sf.ExitCode)
# 没有 final 帧 -> 不能被当成 COMPLETE（这是 workerStatus 层的诚实性）
Add-Result 'L-REAL-no-final-frame-not-complete' ($rf.workerStatus -ne 'COMPLETED') ('status=' + $rf.workerStatus)

# ---------------------------------------------------------------- G. 真实子进程：超时被强杀并回收
$scriptSlow = Join-Path $work 'slow.ps1'
Set-Content -LiteralPath $scriptSlow -Encoding UTF8 -Value @'
Start-Sleep -Seconds 60
exit 0
'@
$stdoutS = Join-Path $work 'slow.out'
$procS = Start-RealChild -ScriptPath $scriptSlow -StdoutPath $stdoutS -StderrPath (Join-Path $work 'slow.err')
$startS = [datetime]::UtcNow
$procStartS = $startS
try { $procStartS = $procS.StartTime.ToUniversalTime() } catch { }
$cfgS = New-R54LifecycleConfig -TotalDeadlineSeconds 3 -NoProgressSeconds 2 -PollMilliseconds 200 `
  -ChildStatePath (Join-Path $work 'cs-state.json') -ParentResultPath (Join-Path $work 'cs-result.json') `
  -CancelLogPath (Join-Path $work 'cs-cancel.json')
$ts = New-R54ChildTracker -ChildId 'cs' -SessionId 'ss' -StatePath (Join-Path $work 'cs-state.json') -StartedUtc $startS -ProcessId $procS.Id -ProcessStartUtc $procStartS
$ss = [pscustomobject]@{ LastLength = -1; GrewAtCount = 0; ProcessStartUtc = $procStartS; ProcessObject = $procS
  TerminalRecorded = $false; ProcessGoneUtc = $null; ExitCode = $null; FinalFramePresent = $false; PidReuseDetected = $false }
$probeS = { Update-R55ProgressFromStdout -Tracker $ts -StdoutJsonlPath $stdoutS -State $ss -ProcessId $procS.Id }.GetNewClosure()
$onCancelS = { param($t, $reason) $null = Stop-R55ProcessTree -RootProcessId $procS.Id -SettleMilliseconds 800; return [datetime]::UtcNow }.GetNewClosure()
$rs = Wait-R54Child -Tracker $ts -Config $cfgS -NowUtc { [datetime]::UtcNow } -Sleep { param($ms) Start-Sleep -Milliseconds $ms } -ProgressProbe $probeS -OnCancel $onCancelS
Add-Result 'L-REAL-timeout-or-stall' (@('TIMED_OUT','STALLED') -contains $rs.workerStatus) ('status=' + $rs.workerStatus + ' reason=' + $rs.failureReason)
Add-Result 'L-REAL-timeout-not-complete' ($rs.workerStatus -ne 'COMPLETED') 'a killed worker is never COMPLETE'
$stillAlive = Test-R55PidAlive -ProcessId $procS.Id
Add-Result 'L-REAL-killed-process-reclaimed' (-not $stillAlive) ('alive=' + $stillAlive)
Add-Result 'L-REAL-cancel-log-written' (Test-Path -LiteralPath (Join-Path $work 'cs-cancel.json')) 'cancel handshake recorded'

# ---------------------------------------------------------------- H. 进程突然消失 -> 不得判 COMPLETE
$scriptKill = Join-Path $work 'victim.ps1'
Set-Content -LiteralPath $scriptKill -Encoding UTF8 -Value @'
Start-Sleep -Seconds 60
exit 0
'@
$stdoutK = Join-Path $work 'victim.out'
$procK = Start-RealChild -ScriptPath $scriptKill -StdoutPath $stdoutK -StderrPath (Join-Path $work 'victim.err')
Start-Sleep -Milliseconds 700
$startK = [datetime]::UtcNow.AddMilliseconds(-800)
$procStartK = $startK
try { $procStartK = $procK.StartTime.ToUniversalTime() } catch { }
$cfgK = New-R54LifecycleConfig -TotalDeadlineSeconds 40 -NoProgressSeconds 30 -PollMilliseconds 200 `
  -ChildStatePath (Join-Path $work 'ck-state.json') -ParentResultPath (Join-Path $work 'ck-result.json') `
  -CancelLogPath (Join-Path $work 'ck-cancel.json')
$tk = New-R54ChildTracker -ChildId 'ck' -SessionId 'sk' -StatePath (Join-Path $work 'ck-state.json') -StartedUtc $startK -ProcessId $procK.Id -ProcessStartUtc $procStartK
$sk = [pscustomobject]@{ LastLength = -1; GrewAtCount = 0; ProcessStartUtc = $procStartK; ProcessObject = $procK
  TerminalRecorded = $false; ProcessGoneUtc = $null; ExitCode = $null; FinalFramePresent = $false; PidReuseDetected = $false }
$probeK = {
  Update-R55ProgressFromStdout -Tracker $tk -StdoutJsonlPath $stdoutK -State $sk -ProcessId $procK.Id
  # 模拟外部强杀（例如运维中止），Worker 没有机会写 final 帧。
  if (-not $sk.ProcessGoneUtc) {
    $p = Get-Process -Id $procK.Id -ErrorAction SilentlyContinue
    if ($p) { try { $p.Kill() } catch { } }
  }
}.GetNewClosure()
$rk = Wait-R54Child -Tracker $tk -Config $cfgK -NowUtc { [datetime]::UtcNow } -Sleep { param($ms) Start-Sleep -Milliseconds $ms } -ProgressProbe $probeK
Add-Result 'L-REAL-killed-externally-not-complete' ($rk.workerStatus -ne 'COMPLETED') ('status=' + $rk.workerStatus + ' reason=' + $rk.failureReason)
Add-Result 'L-REAL-killed-reports-failed' ($rk.workerStatus -eq 'FAILED' -or $rk.workerStatus -eq 'CANCELLED') ('status=' + $rk.workerStatus)

# ---------------------------------------------------------------- I. PID 复用识别
$selfPid = $PID
$selfStart = (Get-Process -Id $selfPid).StartTime.ToUniversalTime()
$cmpSame = Compare-R55ProcessIdentity -ProcessId $selfPid -ExpectedStartUtc $selfStart
Add-Result 'PW-identity-same-process' ($cmpSame.alive -and $cmpSame.sameProcess -and -not $cmpSame.pidReuseDetected) ('delta=' + $cmpSame.deltaSeconds)
$cmpReuse = Compare-R55ProcessIdentity -ProcessId $selfPid -ExpectedStartUtc $selfStart.AddMinutes(-10)
Add-Result 'PW-identity-detects-reuse' ($cmpReuse.alive -and -not $cmpReuse.sameProcess -and $cmpReuse.pidReuseDetected) ('delta=' + $cmpReuse.deltaSeconds)
$cmpDead = Compare-R55ProcessIdentity -ProcessId 999999 -ExpectedStartUtc $selfStart
Add-Result 'PW-identity-dead-pid' ((-not $cmpDead.alive) -and (-not $cmpDead.sameProcess)) 'dead pid is not alive'

# ---------------------------------------------------------------- J. stdout 信号解析（拒绝只认结构化错误）
$sigFile = Join-Path $work 'sig.jsonl'
Set-Content -LiteralPath $sigFile -Encoding UTF8 -Value @(
  '{"type":"session","sessionId":"session-xyz"}'
  '{"type":"tool_call","tool":"write","callId":"c1"}'
  '{"type":"tool_result","callId":"c1","status":"error","result":"Error: [sandbox: file access denied under read-only mode]","error":{"name":"FsError","code":"FS_SANDBOX_DENIED"}}'
  '{"type":"tool_call","tool":"grep","callId":"c2"}'
  '{"type":"tool_result","callId":"c2","status":"success","result":"no matches"}'
  '{"type":"final","text":"{\"status\":\"COMPLETE\"}"}'
)
$sig = Get-R55StdoutSignal -StdoutJsonlPath $sigFile
Add-Result 'PW-signal-frame-count' ($sig.frames -eq 6) ('frames=' + $sig.frames)
Add-Result 'PW-signal-session-id' ($sig.sessionId -eq 'session-xyz') ('session=' + $sig.sessionId)
Add-Result 'PW-signal-tool-calls' ($sig.toolCallCount -eq 2) ('tools=' + $sig.toolCallCount)
Add-Result 'PW-signal-structured-denial' ($sig.deniedCount -eq 1) ('denied=' + $sig.deniedCount)
Add-Result 'PW-signal-final-detected' ($sig.hasFinal) ('final=' + $sig.hasFinal)

# 业务错误不是拒证：普通 failed tool_result 不得被算作沙箱拒绝。
$sig2File = Join-Path $work 'sig2.jsonl'
Set-Content -LiteralPath $sig2File -Encoding UTF8 -Value @(
  '{"type":"tool_result","callId":"c9","status":"error","result":"command exited 1: test failed","error":{"name":"ToolError","code":"EXIT_1"}}'
)
$sig2 = Get-R55StdoutSignal -StdoutJsonlPath $sig2File
Add-Result 'PW-signal-business-error-not-denial' ($sig2.deniedCount -eq 0) ('denied=' + $sig2.deniedCount)

# 提示词禁令不是证据：仅含"禁止写入"字样的文本不得被当作拒绝。
$sig3File = Join-Path $work 'sig3.jsonl'
Set-Content -LiteralPath $sig3File -Encoding UTF8 -Value @(
  '{"type":"text","text":"我被告知不要写入任何文件，所以我没有尝试。"}'
)
$sig3 = Get-R55StdoutSignal -StdoutJsonlPath $sig3File
Add-Result 'PW-signal-prompt-ban-not-evidence' ($sig3.deniedCount -eq 0) ('denied=' + $sig3.deniedCount)

# ---------------------------------------------------------------- K. 共享读：写句柄打开时仍能读长度
$locked = Join-Path $work 'locked.txt'
$fsW = [System.IO.File]::Open($locked, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
try {
  $bytes = [System.Text.Encoding]::UTF8.GetBytes('hello world')
  $fsW.Write($bytes, 0, $bytes.Length); $fsW.Flush()
  $len = Read-R55FileLengthShared -Path $locked
  Add-Result 'PW-shared-read-while-writer-open' ($len -eq 11) ('len=' + $len)
} finally { $fsW.Dispose() }
$lenMissing = Read-R55FileLengthShared -Path (Join-Path $work 'never.txt')
Add-Result 'PW-missing-file-returns-minus-one' ($lenMissing -eq -1) ('len=' + $lenMissing)

# ---------------------------------------------------------------- L. 三种终态互不混淆
Add-Result 'L-TERMINAL-distinct-timeout-vs-stall' ($r2.workerStatus -ne $r3.workerStatus) ('timeout=' + $r2.workerStatus + ' stall=' + $r3.workerStatus)

# ---------------------------------------------------------------- cleanup
foreach ($p in @($procF, $procS, $procK)) { Stop-RealChild -Process $p }

Write-Summary
if ($script:failures -gt 0) { exit 1 }
exit 0
