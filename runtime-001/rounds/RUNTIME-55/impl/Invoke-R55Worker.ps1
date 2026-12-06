#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-55 唯一 Worker 派发入口（TASK-01）。

.DESCRIPTION
  这是 R55 中**唯一**允许启动 Worker 的代码路径。它取代 R54 的
  impl/dispatch-worker.ps1（该脚本把 --permission-mode 写死为 danger-full-access，
  R55 明确禁止沿用）。

  硬约束（代码强制，不依赖调用方自觉）：
    1. 权限模式常量 READ_ONLY，不可由参数改成 workspace-write / danger-full-access。
       传入其他值直接拒绝执行并返回非零退出码。
    2. 每次派发生成独立 attempt 目录，绝不覆盖前一次证据。
    3. Worker 只能读 Main 冻结的输入快照（-InputRoot）；工作目录是独立 taskDir，
       交付物由 Main 从 stdout 收集后写入 Main 侧目录，Worker 不直接写交付目录。
    4. 生命周期由 R54.Lifecycle.psm1 驱动（New-R54ChildTracker / Wait-R54Child），
       本脚本只做「真实进程 ↔ 观测信号」的适配，不重写状态机。
    5. 派发失败必须落错误记录并返回非零退出码，禁止静默退出。
    6. 证据使用 UTC 事件时间，不使用文件 mtime。

.PARAMETER TaskId
  任务标识，同时用于 attempt 目录命名。

.PARAMETER InputRoot
  Main 已冻结的授权输入目录（只读）。Worker 的 cwd 不是它。

.PARAMETER PromptPath
  Main 写好的提示词文件（UTF-8）。内容不得包含验收预期值。

.PARAMETER EvidenceRoot
  证据根目录，attempt 子目录建在其下。

.PARAMETER TimeoutSeconds
  总 deadline。必须 > 0，禁止无界等待。

.PARAMETER NoProgressSeconds
  无进展阈值。heartbeat 不刷新进展，只有 stdout 增长才算进展。

.PARAMETER Model
  provider/model。默认取 headless 可用路由。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$TaskId,
  [Parameter(Mandatory)][string]$InputRoot,
  [Parameter(Mandatory)][string]$PromptPath,
  [Parameter(Mandatory)][string]$EvidenceRoot,
  [int]$TimeoutSeconds = 600,
  [int]$NoProgressSeconds = 240,
  [string]$Model = 'amazee/deepseek/deepseek-v4.1-flash:free',
  [ValidateSet('read-only')][string]$PermissionMode = 'read-only',
  [string]$ExtraPatchPath = '',
  [switch]$AllowInputRootAsWorkDir
)

$ErrorActionPreference = 'Stop'

# ---------------- 不可协商的安全前置 ----------------
if ($PermissionMode -ne 'read-only') {
  throw 'R55 dispatch refuses any permission mode other than read-only'
}
if ($TimeoutSeconds -le 0) { throw 'TimeoutSeconds must be a positive finite value (unbounded wait forbidden)' }
if ($NoProgressSeconds -le 0) { throw 'NoProgressSeconds must be a positive finite value' }

$scriptDir = $PSScriptRoot
# 从 impl/ 上溯两级 = rounds，再进 RUNTIME-54/impl 复用 R54 模块（不重复实现）。
$roundsRoot = [IO.Path]::GetFullPath((Join-Path $scriptDir '..\..'))
$r54Impl = Join-Path $roundsRoot 'RUNTIME-54\impl'
$lifecycleModule = Join-Path $r54Impl 'lifecycle\R54.Lifecycle.psm1'
$watchModule = Join-Path $scriptDir 'processwatch\R55.ProcessWatch.psm1'
$acceptanceModule = Join-Path $scriptDir 'acceptance\R55.Acceptance.psm1'
$evidenceModule = Join-Path $r54Impl 'evidence\R54.Evidence.psm1'

foreach ($m in @($lifecycleModule, $watchModule, $acceptanceModule, $evidenceModule)) {
  if (-not (Test-Path -LiteralPath $m)) { throw "required module missing: $m" }
}
Import-Module $lifecycleModule -Force
Import-Module $watchModule -Force
Import-Module $acceptanceModule -Force
Import-Module $evidenceModule -Force

# ---------------- 路径解析与 attempt 目录 ----------------
$inputFull = [IO.Path]::GetFullPath($InputRoot)
if (-not (Test-Path -LiteralPath $inputFull)) { throw "input root missing: $inputFull" }
$promptFull = [IO.Path]::GetFullPath($PromptPath)
if (-not (Test-Path -LiteralPath $promptFull)) { throw "prompt file missing: $promptFull" }

$evRootFull = [IO.Path]::GetFullPath($EvidenceRoot)
$taskEvRoot = Join-Path $evRootFull $TaskId
New-Item -ItemType Directory -Force -Path $taskEvRoot | Out-Null

# 独立 attempt 目录：绝不覆盖前一次运行证据。
$attempt = 1
while (Test-Path -LiteralPath (Join-Path $taskEvRoot ('attempt-' + $attempt))) { $attempt++ }
$attemptDir = Join-Path $taskEvRoot ('attempt-' + $attempt)
New-Item -ItemType Directory -Force -Path $attemptDir | Out-Null

# Worker 的 cwd 必须是独立 taskDir，不是输入目录：输入目录只读，交付也不写在那里。
$taskDir = Join-Path $attemptDir 'work'
New-Item -ItemType Directory -Force -Path $taskDir | Out-Null
$collectDir = Join-Path $attemptDir 'collected'
New-Item -ItemType Directory -Force -Path $collectDir | Out-Null

$stdoutPath = Join-Path $attemptDir 'worker.stdout.jsonl'
$stderrPath = Join-Path $attemptDir 'worker.stderr.txt'
$eventsPath = Join-Path $attemptDir 'events.jsonl'
$resultPath = Join-Path $attemptDir 'dispatch-result.json'
$cancelLogPath = Join-Path $attemptDir 'cancel-log.json'
$childStatePath = Join-Path $attemptDir 'child-state.json'
$lcEventsPath = Join-Path $attemptDir 'lifecycle-events.jsonl'

$runId = 'run-' + [guid]::NewGuid().ToString('N')
$startedUtc = [datetime]::UtcNow

# ---------------- 权威事件流（Main 独占记录） ----------------
$stream = $null
try {
  $stream = New-R54EventStream -Path $eventsPath -RunId $runId -NowUtc $startedUtc
} catch {
  # 已有非空流说明同一 attempt 目录被复用，属于实现缺陷，必须显式失败。
  throw ('failed to create authoritative event stream: ' + $_.Exception.Message)
}

function Write-DispatchEvent {
  param([string]$EventType, [string]$Status = '', [string]$EvidencePath = '', [hashtable]$Fields = @{})
  if ($null -eq $stream) { return }
  $f = @{}
  foreach ($k in $Fields.Keys) { $f[$k] = $Fields[$k] }
  $f['attempt'] = $attempt
  $null = Add-R54AuthoritativeEvent -Stream $stream -EventType $EventType -Status $Status `
    -TaskId $TaskId -AgentId ('worker-' + $TaskId) -EvidencePath $EvidencePath -NowUtc ([datetime]::UtcNow) -Fields $f
}

# ---------------- 生命周期事件（供 Register-WorkerLifecycle 消费） ----------------
function Write-LifecycleRow {
  param([string]$Kind, [string]$FromState, [string]$ToState, [hashtable]$Detail = @{})
  $row = [ordered]@{
    taskId = $TaskId
    runId  = $runId
    tsUtc  = [datetime]::UtcNow.ToString('o')
    kind   = $Kind
    from   = $FromState
    to     = $ToState
    detail = $Detail
  }
  Add-Content -LiteralPath $lcEventsPath -Value ($row | ConvertTo-Json -Compress -Depth 8) -Encoding UTF8
}

New-Item -ItemType File -Force -Path $lcEventsPath | Out-Null
Write-LifecycleRow -Kind 'dispatched' -FromState '' -ToState 'DISPATCHED' -Detail @{
  taskId = $TaskId; runId = $runId; attempt = $attempt; inputRoot = $inputFull
  taskDir = $taskDir; permissionMode = 'read-only'; model = $Model
  timeoutSeconds = $TimeoutSeconds; noProgressSeconds = $NoProgressSeconds
}
Write-DispatchEvent -EventType 'TASK_DISPATCHED' -Status 'DISPATCHED' -Fields @{
  inputRoot = $inputFull; taskDir = $taskDir; permissionMode = 'read-only'
  model = $Model; timeoutSeconds = $TimeoutSeconds; noProgressSeconds = $NoProgressSeconds
}

# ---------------- 构建命令行（权限模式硬编码 read-only） ----------------
$cli = 'F:\DeepSeek Harness\resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js'
$harnessExe = 'F:\DeepSeek Harness\DeepSeek Harness.exe'
if (-not (Test-Path -LiteralPath $harnessExe)) { throw "harness executable missing: $harnessExe" }

# model patch：必须是完整 provider+model，否则 agent-default-model 插件不激活。
$patchPath = Join-Path $attemptDir 'model-patch.yml'
$modelProvider = ($Model -split '/', 2)[0]
$modelName = ($Model -split '/', 2)[1]
if (-not $modelName) { throw "Model must be '<provider>/<model>': $Model" }
$patchLines = @(
  '- id: agent-default-model'
  '  config:'
  ('    provider: ' + $modelProvider)
  ('    model: ' + $modelName)
  '- id: cc-switch-mcp-blender'
  '  disabled: true'
)
Set-Content -LiteralPath $patchPath -Value $patchLines -Encoding UTF8

$argList = @(
  ('"' + $cli + '"')
  '--profile', 'headless'
  '--patch', ('"' + $patchPath + '"')
  '--json'
  '--permission-mode', 'read-only'
  '--approval-policy', 'never'
  '-'
) -join ' '

# ---------------- 启动真实进程 ----------------
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $harnessExe
$psi.Arguments = $argList
$psi.WorkingDirectory = $taskDir
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.CreateNoWindow = $true
$utf8 = New-Object System.Text.UTF8Encoding($false)
$psi.StandardOutputEncoding = $utf8
$psi.StandardErrorEncoding = $utf8
$psi.EnvironmentVariables['ELECTRON_RUN_AS_NODE'] = '1'
$psi.EnvironmentVariables['DSH_PERMISSION_MODE'] = 'read-only'

$proc = $null
$launchError = $null
$promptText = Get-Content -LiteralPath $promptFull -Raw -Encoding UTF8
try {
  $proc = New-Object System.Diagnostics.Process
  $proc.StartInfo = $psi
  if (-not $proc.Start()) { throw 'Process.Start() returned false' }
} catch {
  $launchError = $_.Exception.Message
}

if ($launchError) {
  # 派发失败必须产生明确错误记录，不能静默退出。
  Write-LifecycleRow -Kind 'dispatch_failed' -FromState 'DISPATCHED' -ToState 'FAILED' -Detail @{ error = $launchError }
  Write-DispatchEvent -EventType 'DISPATCH_FAILED' -Status 'FAILED' -EvidencePath $stderrPath -Fields @{ error = $launchError }
  $null = Complete-R54EventStream -Stream $stream -NowUtc ([datetime]::UtcNow)
  $failure = [ordered]@{
    schema       = 'r55.dispatch-result/1'
    taskId       = $TaskId
    runId        = $runId
    attempt      = $attempt
    status       = 'DISPATCH_FAILED'
    error        = $launchError
    startedUtc   = $startedUtc.ToString('o')
    endedUtc     = [datetime]::UtcNow.ToString('o')
    evidenceDir  = $attemptDir
  }
  $failure | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $resultPath -Encoding UTF8
  Write-Output ('DISPATCH_FAILED taskId=' + $TaskId + ' error=' + $launchError)
  exit 2
}

$processId = $proc.Id
$processStartUtc = [datetime]::MinValue
try { $processStartUtc = $proc.StartTime.ToUniversalTime() } catch { }

Write-LifecycleRow -Kind 'started' -FromState 'DISPATCHED' -ToState 'RUNNING' -Detail @{
  processId = $processId; startedUtc = $processStartUtc.ToString('o'); exe = $harnessExe
  commandLine = ($harnessExe + ' ' + $argList); taskDir = $taskDir
}
Write-DispatchEvent -EventType 'WORKER_STARTED' -Status 'RUNNING' -Fields @{
  processId = $processId; processStartUtc = $processStartUtc.ToString('o'); exe = $harnessExe
}

# 落 PID 身份（活体采集，PID 回收后无法再验证）。
$identityAtLaunch = Get-R55ProcessIdentity -ProcessId $processId
$identityAtLaunch | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $attemptDir 'pid-identity-at-launch.json') -Encoding UTF8

# ---------------- 实时输出泵 ----------------
# 关键：stdout 必须边写边落盘，探针才能观测到「输出增长」与「final 帧」。
# 若用 ReadToEndAsync 蓄到内存、结束时才写文件，探针在整个运行期都读不到增长 ->
# 会被误判为 STALLED；final 帧在判定时尚未出现 -> 会被误判为协议失败。
$utf8Out = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($stdoutPath, '', $utf8Out)
[IO.File]::WriteAllText($stderrPath, '', $utf8Out)
# bufferSize=1：输出必须逐块直写磁盘，否则最后一行（final 帧）会滞留在 FileStream
# 缓冲区里，并发读取方在进程退出后仍读不到，从而把「有 final 帧」误判成协议失败。
$outFs = New-Object System.IO.FileStream($stdoutPath, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite, 1)
$errFs = New-Object System.IO.FileStream($stderrPath, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite, 1)
$pumpOut = $null
$pumpErr = $null
try { $pumpOut = $proc.StandardOutput.BaseStream.CopyToAsync($outFs) } catch { }
try { $pumpErr = $proc.StandardError.BaseStream.CopyToAsync($errFs) } catch { }

# 喂入提示词并关闭 stdin。
try {
  $proc.StandardInput.Write($promptText)
  $proc.StandardInput.Close()
} catch {
  Write-DispatchEvent -EventType 'STDIN_WRITE_FAILED' -Status 'RUNNING' -Fields @{ error = $_.Exception.Message }
}

# ---------------- R54 生命周期驱动 ----------------
$config = New-R54LifecycleConfig -TotalDeadlineSeconds $TimeoutSeconds -NoProgressSeconds $NoProgressSeconds `
  -PollMilliseconds 500 -MaxRetries 0 `
  -ChildStatePath $childStatePath -ParentResultPath $resultPath -CancelLogPath $cancelLogPath

$tracker = New-R54ChildTracker -ChildId ('worker-' + $TaskId) -SessionId $runId `
  -StatePath $childStatePath -StartedUtc $startedUtc -RetryLimit 0 `
  -ProcessId $processId -ProcessStartUtc $processStartUtc

$probeState = [pscustomobject]@{
  LastLength          = -1
  GrewAtCount         = 0
  ProcessStartUtc     = $processStartUtc
  ProcessObject       = $proc
  TerminalRecorded    = $false
  ProcessGoneUtc      = $null
  ExitCode            = $null
  FinalFramePresent   = $false
  PidReuseDetected    = $false
}

$probe = {
  param($t)
  Update-R55ProgressFromStdout -Tracker $t -StdoutJsonlPath $stdoutPath -State $probeState -ProcessId $processId
}.GetNewClosure()

$onCancel = {
  param($t, $reason)
  $stop = Stop-R55ProcessTree -RootProcessId $processId -SettleMilliseconds 1500
  Write-LifecycleRow -Kind 'cancel_kill' -FromState 'RUNNING' -ToState 'CANCELLED' -Detail @{
    reason = $reason; treeBefore = $stop.treeBefore; residual = $stop.residualAfter
    taskkillOutput = $stop.taskkillOutput
  }
  return [datetime]::UtcNow
}.GetNewClosure()

Write-DispatchEvent -EventType 'LIFECYCLE_WAIT_STARTED' -Status 'RUNNING' -Fields @{
  totalDeadlineSeconds = $TimeoutSeconds; noProgressSeconds = $NoProgressSeconds
}

$lcResult = Wait-R54Child -Tracker $tracker -Config $config `
  -NowUtc { [datetime]::UtcNow }.GetNewClosure() `
  -Sleep { param($ms) Start-Sleep -Milliseconds $ms }.GetNewClosure() `
  -ProgressProbe $probe -OnCancel $onCancel

# ---------------- 收尾：进程与输出 ----------------
$procExited = $false
try { $procExited = $proc.HasExited } catch { $procExited = $false }
if (-not $procExited) {
  $stop = Stop-R55ProcessTree -RootProcessId $processId -SettleMilliseconds 1500
  Write-DispatchEvent -EventType 'WORKER_FORCE_STOPPED' -Status $lcResult.workerStatus -Fields @{
    residual = $stop.residualAfter; reclaimedAll = $stop.reclaimedAll
  }
}

$exitCode = $null
try { if ($proc.HasExited) { $exitCode = $proc.ExitCode } } catch { $exitCode = $null }
$endedUtc = [datetime]::UtcNow

# 排空输出泵并刷新到磁盘：进程已退出，CopyToAsync 会把剩余字节写完。
try { if ($pumpOut) { $null = $pumpOut.Wait(5000) } } catch { }
try { if ($pumpErr) { $null = $pumpErr.Wait(5000) } } catch { }
try { $outFs.Flush(); $outFs.Dispose() } catch { }
try { $errFs.Flush(); $errFs.Dispose() } catch { }

$signal = Get-R55StdoutSignal -StdoutJsonlPath $stdoutPath
$residual = @(Get-R55ProcessTreeIds -RootProcessId $processId | Where-Object { Test-R55PidAlive -ProcessId $_ })

# workerStatus 来自 Worker 自己的 final 帧，与 mainVerdict 无关。
$workerStatus = Get-R55WorkerStatus -StdoutJsonlPath $stdoutPath -ExitCode $(if ($null -ne $exitCode) { $exitCode } else { -1 })

$lifecycleStatus = [string]$lcResult.workerStatus
$terminalStatus = $lifecycleStatus
if ($lifecycleStatus -eq 'COMPLETED') {
  if (-not $signal.hasFinal) { $terminalStatus = 'PROTOCOL_ERROR' }
} elseif ($lifecycleStatus -eq 'FAILED') {
  # 生命周期在竞态下可能先看到「进程已退、final 帧尚未刷盘」而判 FAILED。
  # 进程退出后已排空输出泵，此时以最终 signal（退出码 0 且有 final 帧）为准：
  # 这不是放过失败，而是把「探针读到的中间态」纠正为「落盘后的最终态」。
  if ($null -ne $exitCode -and $exitCode -eq 0 -and $signal.hasFinal) {
    $terminalStatus = 'COMPLETED'
  } elseif ($null -ne $exitCode -and $exitCode -ne 0) {
    $terminalStatus = 'FAILED'
  }
} elseif ($lifecycleStatus -eq 'CANCELLED_WITH_RESIDUAL' -or $lifecycleStatus -eq 'CANCELLED_PARTIAL') {
  $terminalStatus = $lifecycleStatus
}

Write-LifecycleRow -Kind 'exited' -FromState 'RUNNING' -ToState $(if ($terminalStatus -eq 'COMPLETED') { 'COMPLETE' } else { 'FAILED' }) -Detail @{
  processId = $processId; exitCode = $exitCode; endedUtc = $endedUtc.ToString('o')
  workerStatus = $workerStatus; lifecycleStatus = $lifecycleStatus
  frames = $signal.frames; toolCalls = $signal.toolCallCount; denials = $signal.deniedCount
  residualProcessIds = $residual; timedOut = ($lifecycleStatus -eq 'TIMED_OUT')
  stalled = ($lifecycleStatus -eq 'STALLED')
}
Write-DispatchEvent -EventType 'WORKER_TERMINAL' -Status $terminalStatus -EvidencePath $stdoutPath -Fields @{
  processId = $processId; exitCode = $exitCode; workerStatus = $workerStatus
  lifecycleStatus = $lifecycleStatus; frames = $signal.frames
  toolCallCount = $signal.toolCallCount; deniedCount = $signal.deniedCount
  residualProcessIds = $residual; elapsedSeconds = $lcResult.elapsedSeconds
  noProgressSeconds = $lcResult.noProgressSeconds; failureReason = $lcResult.failureReason
  finalFramePresent = $signal.hasFinal
}

# 交付物由 Main 从 stdout 收集，Worker 不直接写交付目录。
$deliveryPath = Join-Path $collectDir 'delivery.json'
$deliveryWritten = $false
if ($signal.hasFinal) {
  $finalText = [string]$signal.finalText
  [IO.File]::WriteAllText((Join-Path $collectDir 'final-frame.txt'), $finalText, (New-Object System.Text.UTF8Encoding($false)))

  # 真实模型常把 JSON 包在 ```json ... ``` 代码围栏里，或前后夹杂说明文字。
  # 这里按顺序尝试抽取结构化交付，仍不成功才判定「无可解析交付」（绝不臆造）。
  $obj = $null
  $candidates = New-Object System.Collections.ArrayList
  $null = $candidates.Add($finalText.Trim())
  # 去掉 markdown 代码围栏：取 ```json 与 ``` 之间的内容（或 ``` 与 ``` 之间）。
  $fence = [regex]::Match($finalText, '(?s)```(?:json)?\s*(.*?)\s*```')
  if ($fence.Success) { $null = $candidates.Add($fence.Groups[1].Value.Trim()) }
  # 退而求其次：取第一个平衡的花括号块（从第一个 { 到最后一个 }）。
  $firstBrace = $finalText.IndexOf('{')
  $lastBrace = $finalText.LastIndexOf('}')
  if ($firstBrace -ge 0 -and $lastBrace -gt $firstBrace) {
    $null = $candidates.Add($finalText.Substring($firstBrace, $lastBrace - $firstBrace + 1))
  }

  foreach ($cand in $candidates) {
    if ([string]::IsNullOrWhiteSpace($cand)) { continue }
    $tryObj = $null
    try { $tryObj = $cand | ConvertFrom-Json -ErrorAction Stop } catch { $tryObj = $null }
    if ($null -ne $tryObj -and $tryObj -is [pscustomobject]) { $obj = $tryObj; break }
  }

  if ($null -ne $obj) {
    $obj | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $deliveryPath -Encoding UTF8
    $deliveryWritten = $true
  }
}

$deliverySha = if ($deliveryWritten) { Get-R55FileSha256 -Path $deliveryPath } else { $null }

Write-DispatchEvent -EventType 'EVIDENCE_COLLECTED' -Status $terminalStatus -EvidencePath $deliveryPath -Sha256 $deliverySha -Fields @{
  deliveryWritten = $deliveryWritten; stdoutPath = $stdoutPath; stderrPath = $stderrPath
}

$finalRecord = Complete-R54EventStream -Stream $stream -NowUtc ([datetime]::UtcNow)

$result = [ordered]@{
  schema              = 'r55.dispatch-result/1'
  taskId              = $TaskId
  runId               = $runId
  attempt             = $attempt
  status              = $terminalStatus
  lifecycleStatus     = $lifecycleStatus
  workerStatus        = $workerStatus
  permissionMode      = 'read-only'
  model               = $Model
  processId           = $processId
  processStartUtc     = $processStartUtc.ToString('o')
  startedUtc          = $startedUtc.ToString('o')
  endedUtc            = $endedUtc.ToString('o')
  elapsedSeconds      = $lcResult.elapsedSeconds
  noProgressSeconds   = $lcResult.noProgressSeconds
  exitCode            = $exitCode
  timedOut            = ($lifecycleStatus -eq 'TIMED_OUT')
  stalled             = ($lifecycleStatus -eq 'STALLED')
  failureReason       = $lcResult.failureReason
  finalFramePresent   = $signal.hasFinal
  frames              = $signal.frames
  parseErrors         = $signal.parseErrors
  sessionId           = $signal.sessionId
  toolCallCount       = $signal.toolCallCount
  deniedCount         = $signal.deniedCount
  residualProcessIds  = $residual
  stdoutPath          = $stdoutPath
  stderrPath          = $stderrPath
  deliveryPath        = $deliveryPath
  deliveryWritten     = $deliveryWritten
  deliverySha256      = $deliverySha
  eventsPath          = $eventsPath
  eventStreamSha256   = $finalRecord.streamSha256BeforeFinalize
  lifecycleEventsPath = $lcEventsPath
  cancelLogPath       = $cancelLogPath
  childStatePath      = $childStatePath
  evidenceDir         = $attemptDir
  inputRoot           = $inputFull
  createdAtUtc        = $startedUtc.ToString('o')
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $attemptDir 'dispatch-result.json') -Encoding UTF8

Write-Output ('DISPATCH taskId=' + $TaskId + ' attempt=' + $attempt + ' status=' + $terminalStatus + ' workerStatus=' + $workerStatus + ' pid=' + $processId + ' exit=' + $exitCode + ' frames=' + $signal.frames + ' denied=' + $signal.deniedCount + ' elapsed=' + $lcResult.elapsedSeconds + 's')
if ($terminalStatus -eq 'COMPLETED' -or $terminalStatus -eq 'COMPLETE') { exit 0 }
if ($terminalStatus -eq 'TIMED_OUT') { exit 9 }
if ($terminalStatus -eq 'STALLED') { exit 8 }
exit 1
