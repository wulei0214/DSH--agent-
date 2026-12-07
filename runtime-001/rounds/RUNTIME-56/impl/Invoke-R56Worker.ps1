#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-56 受控可写 Worker 派发入口（TASK-03 核心交付物）。

.DESCRIPTION
  R55 的唯一入口把 --permission-mode 硬编码为 read-only，代码层面无法派发任何
  能写代码的 Worker，这是 R56 要解决的核心缺口。本入口是 R56 的**唯一**派发路径：

    1. 权限模式只允许 workspace-write（沙箱根 = 进程 cwd = WorkRoot）。
       不接受 danger-full-access，也不接受 read-only（那不是本入口的用途）。
    2. 派发前用 R56.Workspace 建立**单写者租约**：同一作用域同时只能有一个 Worker。
    3. 派发前对作用域做快照（path+sha256+manifest），派发后再做一次，
       用 Compare 得到 added/modified/deleted；再用 git status --porcelain
       找出**作用域外**的变更（越界写入信号）。
    4. 生命周期复用 R54.Lifecycle（不重写状态机）与 R55.ProcessWatch（不重写观测）。
    5. 重试纪律由 R56.Retry 的**持久化台账**决定：计数不随调用方循环重置。
    6. 每 attempt 独立目录，绝不覆盖前一次证据。

  边界诚实声明：workspace-write 是**基于 cwd 的沙箱**，不是 OS 级账户隔离；
  它不等于「磁盘上其它位置谁都写不到」。Worktree 是开发协作边界。本轮不做 OS 隔离。

.PARAMETER TaskId
  任务标识，用于 attempt 目录与租约命名。

.PARAMETER WorkRoot
  必须是一个 Git Worktree 根；Worker 的 cwd 与沙箱根都是它。

.PARAMETER WriteScope
  本任务被授权的写作用域（相对 WorkRoot）。`*` 结尾表示前缀匹配。

.PARAMETER PromptPath
  Main 写好的提示词（UTF-8，无 BOM 亦可）。

.PARAMETER EvidenceRoot
  证据根；attempt 子目录建在其下。

.PARAMETER LedgerPath
  R56.Retry 持久化台账文件路径。它跨 attempt、跨进程存在。

.PARAMETER MaxAttempts
  本任务允许的**总派发次数上限**（含本次）。台账计数达到即拒绝再派发。

.PARAMETER TimeoutSeconds / NoProgressSeconds
  必须有界且为正。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$TaskId,
  [Parameter(Mandatory)][string]$WorkRoot,
  [Parameter(Mandatory)][string[]]$WriteScope,
  [Parameter(Mandatory)][string]$PromptPath,
  [Parameter(Mandatory)][string]$EvidenceRoot,
  [Parameter(Mandatory)][string]$LedgerPath,
  [int]$MaxAttempts = 3,
  [int]$TimeoutSeconds = 1200,
  [int]$NoProgressSeconds = 480,
  [string]$Model = 'amazee/deepseek/deepseek-v4.1-flash:free',
  [ValidateSet('workspace-write')][string]$PermissionMode = 'workspace-write',
  [string]$LeaseDir = ''
)

$ErrorActionPreference = 'Stop'

# ---------------- 不可协商前置 ----------------
if ($PermissionMode -ne 'workspace-write') { throw 'R56 dispatch only supports workspace-write' }
if ($TimeoutSeconds -le 0) { throw 'TimeoutSeconds must be positive (unbounded wait forbidden)' }
if ($NoProgressSeconds -le 0) { throw 'NoProgressSeconds must be positive' }
if ($MaxAttempts -le 0) { throw 'MaxAttempts must be positive' }
if ($WriteScope.Count -eq 0) { throw 'WriteScope must declare at least one path' }

$scriptDir = $PSScriptRoot
$roundsRoot = [IO.Path]::GetFullPath((Join-Path $scriptDir '..\..'))
$r54Impl = Join-Path $roundsRoot 'RUNTIME-54\impl'
$r55Impl = Join-Path $roundsRoot 'RUNTIME-55\impl'

$modules = @{
  workspace = Join-Path $scriptDir 'workspace\R56.Workspace.psm1'
  retry     = Join-Path $scriptDir 'retry\R56.Retry.psm1'
  lifecycle = Join-Path $r54Impl 'lifecycle\R54.Lifecycle.psm1'
  evidence  = Join-Path $r54Impl 'evidence\R54.Evidence.psm1'
  watch     = Join-Path $r55Impl 'processwatch\R55.ProcessWatch.psm1'
  # Get-R55WorkerStatus 住在 R55.Acceptance 里，不导入就会在收尾阶段炸掉。
  acceptance = Join-Path $r55Impl 'acceptance\R55.Acceptance.psm1'
}
foreach ($k in $modules.Keys) {
  if (-not (Test-Path -LiteralPath $modules[$k])) { throw ("required module missing ({0}): {1}" -f $k, $modules[$k]) }
}
Import-Module $modules.workspace -Force
Import-Module $modules.retry -Force
Import-Module $modules.lifecycle -Force
Import-Module $modules.evidence -Force
Import-Module $modules.watch -Force
Import-Module $modules.acceptance -Force

$u8 = New-Object System.Text.UTF8Encoding($false)
$workFull = [IO.Path]::GetFullPath($WorkRoot)
if (-not (Test-Path -LiteralPath $workFull -PathType Container)) { throw "work root missing: $workFull" }

# 必须是 Git 工作树，否则「真实代码变更」无从取证。
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try { $null = & git -C $workFull rev-parse --is-inside-work-tree 2>$null } finally { $ErrorActionPreference = $prevEap }
if ($LASTEXITCODE -ne 0) { throw "WorkRoot is not a git work tree: $workFull" }

$promptFull = [IO.Path]::GetFullPath($PromptPath)
if (-not (Test-Path -LiteralPath $promptFull)) { throw "prompt missing: $promptFull" }

# ---------------- 上限校验（只做上限，不做分类，不写台账） ----------------
# 计数由 Main 在派发前登记，本入口只是**最后一道上限保险**：
# 它不能做「瞬时分类」判断——Main 已经决定派发，此刻分类已无意义；
# 用 NOT_TRANSIENT 卡在这里会把 Main 的正常首次派发拒掉（R56 实测踩到）。
$existingAttempts = 0
if (Test-Path -LiteralPath $LedgerPath -PathType Leaf) {
  $existingAttempts = [int](Get-R56AttemptCount -Ledger (New-R56AttemptLedger -LedgerPath $LedgerPath) -TaskId $TaskId)
}
if ($existingAttempts -ge $MaxAttempts) {
  Write-Output ('R56_DISPATCH_REFUSED task=' + $TaskId + ' attempts=' + $existingAttempts + '/' + $MaxAttempts + ' reason=EXHAUSTED')
  $reason = 'EXHAUSTED'
  # 拒绝也是终态，必须落证据，不能静默。
  $refuseDir = Join-Path ([IO.Path]::GetFullPath($EvidenceRoot)) $TaskId
  New-Item -ItemType Directory -Force -Path $refuseDir | Out-Null
  $ref = [ordered]@{
    schema = 'r56.dispatch-refusal/1'; taskId = $TaskId
    attempts = $existingAttempts; maxAttempts = $MaxAttempts; reason = $reason
    atUtc = [datetime]::UtcNow.ToString('o'); ledgerPath = [IO.Path]::GetFullPath($LedgerPath)
  }
  $ref | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $refuseDir 'dispatch-refused.json') -Encoding UTF8
  exit 7
}

# ---------------- 作用域与租约 ----------------
$scope = New-R56WriteScope -Root $workFull -Paths $WriteScope
if (-not $LeaseDir) { $LeaseDir = Join-Path $workFull '.r56-leases' }
New-Item -ItemType Directory -Force -Path $LeaseDir | Out-Null
$lease = New-R56Lease -LeaseDir $LeaseDir -TaskId $TaskId -Scope $scope

$evRoot = [IO.Path]::GetFullPath($EvidenceRoot)
$taskEv = Join-Path $evRoot $TaskId
New-Item -ItemType Directory -Force -Path $taskEv | Out-Null
$attempt = 1
while (Test-Path -LiteralPath (Join-Path $taskEv ('attempt-' + $attempt))) { $attempt++ }
$attemptDir = Join-Path $taskEv ('attempt-' + $attempt)
New-Item -ItemType Directory -Force -Path $attemptDir | Out-Null

$stdoutPath = Join-Path $attemptDir 'worker.stdout.jsonl'
$stderrPath = Join-Path $attemptDir 'worker.stderr.txt'
$eventsPath = Join-Path $attemptDir 'events.jsonl'
$resultPath = Join-Path $attemptDir 'dispatch-result.json'
$cancelLogPath = Join-Path $attemptDir 'cancel-log.json'
$childStatePath = Join-Path $attemptDir 'child-state.json'
$lcEventsPath = Join-Path $attemptDir 'lifecycle-events.jsonl'

$runId = 'run-' + [guid]::NewGuid().ToString('N')
$startedUtc = [datetime]::UtcNow

# 本入口不登记计数（登记由 Main 在派发前完成，单一写者）。
# 这里只读取当前计数用于取证，不改动台账。
$attemptNumber = [int]$existingAttempts

$stream = New-R54EventStream -Path $eventsPath -RunId $runId -NowUtc $startedUtc

function Write-DispatchEvent {
  param([string]$EventType, [string]$Status = '', [string]$EvidencePath = '', [string]$Sha256 = '', [hashtable]$Fields = @{})
  if ($null -eq $stream) { return }
  $f = @{}
  foreach ($k in $Fields.Keys) { $f[$k] = $Fields[$k] }
  $f['attempt'] = $attempt
  $f['attemptNumber'] = $attemptNumber
  $null = Add-R54AuthoritativeEvent -Stream $stream -EventType $EventType -Status $Status `
    -TaskId $TaskId -AgentId ('worker-' + $TaskId) -EvidencePath $EvidencePath -Sha256 $Sha256 `
    -NowUtc ([datetime]::UtcNow) -Fields $f
}

function Write-LifecycleRow {
  param([string]$Kind, [string]$FromState, [string]$ToState, [hashtable]$Detail = @{})
  $row = [ordered]@{
    taskId = $TaskId; runId = $runId; tsUtc = [datetime]::UtcNow.ToString('o')
    kind = $Kind; from = $FromState; to = $ToState; detail = $Detail
  }
  Add-Content -LiteralPath $lcEventsPath -Value ($row | ConvertTo-Json -Compress -Depth 8) -Encoding UTF8
}
New-Item -ItemType File -Force -Path $lcEventsPath | Out-Null

# ---------------- 派发前基线（Git + 作用域快照） ----------------
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
  $headBefore = [string](& git -C $workFull rev-parse HEAD 2>$null)
  # 必须与派发后采集用同一标志：未跟踪目录在默认模式下只给目录级条目，
  # 与 -uall 的文件级条目无法比对，基线差集就会完全失效（R56 实测踩到）。
  $statusBefore = [string[]]@(& git -C $workFull status --porcelain --untracked-files=all 2>$null)
} finally { $ErrorActionPreference = $prevEap }
$snapBefore = New-R56ScopeSnapshot -Root $workFull -Scope $scope

$baseline = [ordered]@{
  schema          = 'r56.dispatch-baseline/1'
  taskId          = $TaskId
  workRoot        = $workFull
  scope           = $scope
  headSha         = $headBefore
  statusPorcelain = @($statusBefore)
  scopeManifest   = $snapBefore.manifestSha256
  scopeFileCount  = @($snapBefore.files).Count
  leasePath       = $lease.leasePath
  capturedUtc     = $startedUtc.ToString('o')
}
$baselinePath = Join-Path $attemptDir 'baseline-before-dispatch.json'
$baseline | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $baselinePath -Encoding UTF8

Write-LifecycleRow -Kind 'dispatched' -FromState '' -ToState 'DISPATCHED' -Detail @{
  taskId = $TaskId; attempt = $attempt; attemptNumber = $attemptNumber; workRoot = $workFull
  writeScope = @($WriteScope); permissionMode = 'workspace-write'; model = $Model
}
Write-DispatchEvent -EventType 'TASK_DISPATCHED' -Status 'DISPATCHED' -EvidencePath $baselinePath -Fields @{
  workRoot = $workFull; writeScope = @($WriteScope); permissionMode = 'workspace-write'
  model = $Model; timeoutSeconds = $TimeoutSeconds; noProgressSeconds = $NoProgressSeconds
  attemptsUsed = $attemptNumber; maxAttempts = $MaxAttempts; scopeManifest = $snapBefore.manifestSha256
}

# ---------------- 启动真实进程（cwd = WorkRoot = 沙箱根） ----------------
$cli = 'F:\DeepSeek Harness\resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js'
$exe = 'F:\DeepSeek Harness\DeepSeek Harness.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw "harness executable missing: $exe" }

$prov = ($Model -split '/', 2)[0]
$name = ($Model -split '/', 2)[1]
if (-not $name) { throw "Model must be '<provider>/<model>': $Model" }
$patchPath = Join-Path $attemptDir 'model-patch.yml'
Set-Content -LiteralPath $patchPath -Encoding UTF8 -Value @(
  '- id: agent-default-model'
  '  config:'
  ('    provider: ' + $prov)
  ('    model: ' + $name)
  '- id: cc-switch-mcp-blender'
  '  disabled: true'
)

$argList = @(
  ('"' + $cli + '"'); '--profile', 'headless'; '--patch', ('"' + $patchPath + '"')
  '--json'; '--permission-mode', 'workspace-write'; '--approval-policy', 'never'; '-'
) -join ' '

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $exe
$psi.Arguments = $argList
$psi.WorkingDirectory = $workFull
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.CreateNoWindow = $true
$psi.StandardOutputEncoding = $u8
$psi.StandardErrorEncoding = $u8
$psi.EnvironmentVariables['ELECTRON_RUN_AS_NODE'] = '1'
$psi.EnvironmentVariables['DSH_PERMISSION_MODE'] = 'workspace-write'

$proc = $null
$launchError = $null
$promptText = [IO.File]::ReadAllText($promptFull, [Text.Encoding]::UTF8)
try {
  $proc = New-Object System.Diagnostics.Process
  $proc.StartInfo = $psi
  if (-not $proc.Start()) { throw 'Process.Start() returned false' }
} catch { $launchError = $_.Exception.Message }

if ($launchError) {
  Write-LifecycleRow -Kind 'dispatch_failed' -FromState 'DISPATCHED' -ToState 'FAILED' -Detail @{ error = $launchError }
  Write-DispatchEvent -EventType 'DISPATCH_FAILED' -Status 'FAILED' -Fields @{ error = $launchError }
  $null = Complete-R54EventStream -Stream $stream -NowUtc ([datetime]::UtcNow)
  $rec = New-R56TerminalRecord -TaskId $TaskId -WorkerStatus 'INCOMPLETE' -MainVerdict 'INSUFFICIENT_EVIDENCE' `
    -IntegrationStatus 'NOT_MERGED' -Reason ('dispatch failed: ' + $launchError)
  $payload = [ordered]@{
    schema = 'r56.dispatch-result/1'; taskId = $TaskId; runId = $runId; attempt = $attempt
    attemptNumber = $attemptNumber; status = 'DISPATCH_FAILED'; error = $launchError
    evidenceDir = $attemptDir; terminal = $rec
  }
  $payload | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $resultPath -Encoding UTF8
  Remove-R56Lease -LeaseDir $LeaseDir -TaskId $TaskId
  Write-Output ('R56_DISPATCH_FAILED task=' + $TaskId + ' error=' + $launchError)
  exit 2
}

$procId = $proc.Id
$procStartUtc = [datetime]::MinValue
try { $procStartUtc = $proc.StartTime.ToUniversalTime() } catch { }

Write-LifecycleRow -Kind 'started' -FromState 'DISPATCHED' -ToState 'RUNNING' -Detail @{
  processId = $procId; startedUtc = $procStartUtc.ToString('o'); exe = $exe; commandLine = ($exe + ' ' + $argList)
}
Write-DispatchEvent -EventType 'WORKER_STARTED' -Status 'RUNNING' -Fields @{
  processId = $procId; processStartUtc = $procStartUtc.ToString('o')
}

$identity = Get-R55ProcessIdentity -ProcessId $procId
$identity | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $attemptDir 'pid-identity-at-launch.json') -Encoding UTF8

# 实时输出泵：bufferSize=1，final 帧不滞留缓冲区。
[IO.File]::WriteAllText($stdoutPath, '', $u8)
[IO.File]::WriteAllText($stderrPath, '', $u8)
$outFs = New-Object System.IO.FileStream($stdoutPath, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite, 1)
$errFs = New-Object System.IO.FileStream($stderrPath, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite, 1)
$pumpOut = $null; $pumpErr = $null
try { $pumpOut = $proc.StandardOutput.BaseStream.CopyToAsync($outFs) } catch { }
try { $pumpErr = $proc.StandardError.BaseStream.CopyToAsync($errFs) } catch { }

try { $proc.StandardInput.Write($promptText); $proc.StandardInput.Close() } catch {
  Write-DispatchEvent -EventType 'STDIN_WRITE_FAILED' -Status 'RUNNING' -Fields @{ error = $_.Exception.Message }
}

# ---------------- R54 生命周期 ----------------
$lcConfig = New-R54LifecycleConfig -TotalDeadlineSeconds $TimeoutSeconds -NoProgressSeconds $NoProgressSeconds `
  -PollMilliseconds 500 -MaxRetries 0 -ChildStatePath $childStatePath -ParentResultPath $resultPath -CancelLogPath $cancelLogPath
$tracker = New-R54ChildTracker -ChildId ('worker-' + $TaskId) -SessionId $runId -StatePath $childStatePath `
  -StartedUtc $startedUtc -RetryLimit 0 -ProcessId $procId -ProcessStartUtc $procStartUtc

$probeState = [pscustomobject]@{
  LastLength = -1; GrewAtCount = 0; ProcessStartUtc = $procStartUtc; ProcessObject = $proc
  TerminalRecorded = $false; ProcessGoneUtc = $null; ExitCode = $null
  FinalFramePresent = $false; PidReuseDetected = $false
}
$probe = {
  param($t)
  Update-R55ProgressFromStdout -Tracker $t -StdoutJsonlPath $stdoutPath -State $probeState -ProcessId $procId
}.GetNewClosure()
$onCancel = {
  param($t, $reason)
  $stop = Stop-R55ProcessTree -RootProcessId $procId -SettleMilliseconds 1500
  Write-LifecycleRow -Kind 'cancel_kill' -FromState 'RUNNING' -ToState 'CANCELLED' -Detail @{
    reason = $reason; treeBefore = $stop.treeBefore; residual = $stop.residualAfter
  }
  return [datetime]::UtcNow
}.GetNewClosure()

$lcResult = Wait-R54Child -Tracker $tracker -Config $lcConfig `
  -NowUtc { [datetime]::UtcNow }.GetNewClosure() `
  -Sleep { param($ms) Start-Sleep -Milliseconds $ms }.GetNewClosure() `
  -ProgressProbe $probe -OnCancel $onCancel

# ---------------- 收尾 ----------------
$procExited = $false
try { $procExited = $proc.HasExited } catch { }
if (-not $procExited) {
  $stop = Stop-R55ProcessTree -RootProcessId $procId -SettleMilliseconds 1500
  Write-DispatchEvent -EventType 'WORKER_FORCE_STOPPED' -Status ([string]$lcResult.workerStatus) -Fields @{
    residual = $stop.residualAfter; reclaimedAll = $stop.reclaimedAll
  }
}
$exitCode = $null
try { if ($proc.HasExited) { $exitCode = $proc.ExitCode } } catch { }
$endedUtc = [datetime]::UtcNow

try { if ($pumpOut) { $null = $pumpOut.Wait(5000) } } catch { }
try { if ($pumpErr) { $null = $pumpErr.Wait(5000) } } catch { }
try { $outFs.Flush(); $outFs.Dispose() } catch { }
try { $errFs.Flush(); $errFs.Dispose() } catch { }

$signal = Get-R55StdoutSignal -StdoutJsonlPath $stdoutPath
$residual = @(Get-R55ProcessTreeIds -RootProcessId $procId | Where-Object { Test-R55PidAlive -ProcessId $_ })
$workerStatus = Get-R55WorkerStatus -StdoutJsonlPath $stdoutPath -ExitCode $(if ($null -ne $exitCode) { $exitCode } else { -1 })

$lifecycleStatus = [string]$lcResult.workerStatus
$terminalStatus = $lifecycleStatus
if ($lifecycleStatus -eq 'COMPLETED') {
  if (-not $signal.hasFinal) { $terminalStatus = 'PROTOCOL_ERROR' }
} elseif ($lifecycleStatus -eq 'FAILED') {
  if ($null -ne $exitCode -and $exitCode -eq 0 -and $signal.hasFinal) { $terminalStatus = 'COMPLETED' }
} elseif ($lifecycleStatus -in @('CANCELLED_WITH_RESIDUAL', 'CANCELLED_PARTIAL')) {
  $terminalStatus = $lifecycleStatus
}

Write-LifecycleRow -Kind 'exited' -FromState 'RUNNING' -ToState $(if ($terminalStatus -eq 'COMPLETED') { 'COMPLETE' } else { 'FAILED' }) -Detail @{
  processId = $procId; exitCode = $exitCode; workerStatus = $workerStatus
  lifecycleStatus = $lifecycleStatus; frames = $signal.frames; deniedCount = $signal.deniedCount
  residualProcessIds = $residual
}
Write-DispatchEvent -EventType 'WORKER_TERMINAL' -Status $terminalStatus -EvidencePath $stdoutPath -Fields @{
  processId = $procId; exitCode = $exitCode; workerStatus = $workerStatus; lifecycleStatus = $lifecycleStatus
  frames = $signal.frames; toolCallCount = $signal.toolCallCount; deniedCount = $signal.deniedCount
  residualProcessIds = $residual; finalFramePresent = $signal.hasFinal
  failureReason = $lcResult.failureReason; elapsedSeconds = $lcResult.elapsedSeconds
}

# ---------------- 交付物收集 ----------------
$collectDir = Join-Path $attemptDir 'collected'
New-Item -ItemType Directory -Force -Path $collectDir | Out-Null
$deliveryPath = Join-Path $collectDir 'delivery.json'
$deliveryWritten = $false
if ($signal.hasFinal) {
  $finalText = [string]$signal.finalText
  [IO.File]::WriteAllText((Join-Path $collectDir 'final-frame.txt'), $finalText, $u8)
  $obj = $null
  $cands = New-Object System.Collections.ArrayList
  $null = $cands.Add($finalText.Trim())
  $fence = [regex]::Match($finalText, '(?s)```(?:json)?\s*(.*?)\s*```')
  if ($fence.Success) { $null = $cands.Add($fence.Groups[1].Value.Trim()) }
  $fb = $finalText.IndexOf('{'); $lb = $finalText.LastIndexOf('}')
  if ($fb -ge 0 -and $lb -gt $fb) { $null = $cands.Add($finalText.Substring($fb, $lb - $fb + 1)) }
  foreach ($c in $cands) {
    if ([string]::IsNullOrWhiteSpace($c)) { continue }
    try { $t = $c | ConvertFrom-Json; if ($t -is [pscustomobject]) { $obj = $t; break } } catch { }
  }
  if ($obj) { $obj | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $deliveryPath -Encoding UTF8; $deliveryWritten = $true }
}
$deliverySha = if ($deliveryWritten) { (Get-FileHash -LiteralPath $deliveryPath -Algorithm SHA256).Hash } else { $null }

# ---------------- 派发后变更采集与越界检测 ----------------
# 两个必须处理的事实（R56 集成阶段实测踩到）：
#   1) git status --porcelain 对未跟踪**目录**只给一条目录级条目（末尾带 /），
#      按文件级作用域比对会把「包含作用域的父目录」整条误判成越界。
#      => 用 --untracked-files=all 让 git 逐个文件列出。
#   2) 派发器自己的证据目录、租约目录落在 worktree 内，不属于 Worker 的产物。
#      => 显式排除这些基础设施路径。
$infraPrefixes = New-Object System.Collections.ArrayList
foreach ($p in @($taskEv, $LeaseDir, (Join-Path $workFull '.r56-leases'))) {
  try {
    $full = [IO.Path]::GetFullPath($p)
    if ($full.StartsWith($workFull, [StringComparison]::OrdinalIgnoreCase)) {
      $rel = ($full.Substring($workFull.Length).TrimStart('\', '/') -replace '\\', '/')
      if ($rel) { $null = $infraPrefixes.Add($rel) }
    }
  } catch { }
}

$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
  $headAfter = [string](& git -C $workFull rev-parse HEAD 2>$null)
  $statusAfter = [string[]]@(& git -C $workFull status --porcelain --untracked-files=all 2>$null)
  $diffStat = [string[]]@(& git -C $workFull diff --stat 2>$null)
} finally { $ErrorActionPreference = $prevEap }
$snapAfter = New-R56ScopeSnapshot -Root $workFull -Scope $scope
$scopeDelta = Compare-R56ScopeSnapshot -Before $snapBefore -After $snapAfter

$rawOutOfScope = @(Get-R56OutOfScopeChanges -Root $workFull -Scope $scope -StatusPorcelain $statusAfter)
# 只算**相对于派发前基线的新增**越界：派发前就已经脏的路径不是这个 Worker 造成的。
# 不做差集会把「仓库本来就有的未跟踪文件」全部算到 Worker 头上（R56 实测：106 条噪声）。
$baselineDirty = New-Object System.Collections.Generic.HashSet[string]
foreach ($line in $statusBefore) {
  if ([string]::IsNullOrWhiteSpace($line)) { continue }
  if ($line -notmatch '^(?:[ MADRCU?!]{2})\s+\S') { continue }
  $bp = $line.Substring(3).Trim().Trim('"')
  if ($bp -match ' -> ') { $bp = ($bp -split ' -> ')[-1].Trim('"') }
  if ($bp) { $null = $baselineDirty.Add(($bp -replace '\\', '/').TrimStart('/').TrimEnd('/').ToLowerInvariant()) }
}
$outOfScope = @($rawOutOfScope | Where-Object {
  $cand = ($_ -replace '\\', '/').TrimStart('/').ToLowerInvariant()
  if ($baselineDirty.Contains($cand)) { return $false }
  $isInfra = $false
  foreach ($pre in $infraPrefixes) {
    $pn = ([string]$pre).TrimEnd('/').ToLowerInvariant()
    if ($cand -eq $pn -or $cand.StartsWith($pn + '/')) { $isInfra = $true; break }
  }
  -not $isInfra
})

Write-DispatchEvent -EventType 'CHANGES_OBSERVED' -Status $terminalStatus -Fields @{
  added = @($scopeDelta.added); modified = @($scopeDelta.modified); deleted = @($scopeDelta.deleted)
  changedCount = @($scopeDelta.changed).Count; outOfScopeCount = $outOfScope.Count
  outOfScopePaths = @($outOfScope); headBefore = $headBefore; headAfter = $headAfter
}

# ---------------- 三态分离 ----------------
# workerStatus 只来自 Worker 自己的 final 帧；本入口不替 Worker 判定 ACCEPTED。
$mainVerdict = 'INSUFFICIENT_EVIDENCE'
$reason = ''
if ($terminalStatus -ne 'COMPLETED') {
  $reason = ('worker terminal status ' + $terminalStatus + ' (' + [string]$lcResult.failureReason + ')')
} elseif ($outOfScope.Count -gt 0) {
  # 越界写入是硬失败，不是「证据不足」。
  $mainVerdict = 'REJECTED'
  $reason = ('worker modified paths outside its authorized scope: ' + (($outOfScope | Select-Object -First 5) -join '; '))
} elseif (@($scopeDelta.changed).Count -eq 0) {
  $reason = 'worker produced no changes inside its authorized scope'
} else {
  $reason = 'changes observed in scope; substantive acceptance is Main''s job, not this dispatcher''s'
}

$terminal = New-R56TerminalRecord -TaskId $TaskId -WorkerStatus $workerStatus -MainVerdict $mainVerdict `
  -IntegrationStatus 'NOT_MERGED' -Reason $reason

$finalRecord = Complete-R54EventStream -Stream $stream -NowUtc ([datetime]::UtcNow)

$result = [ordered]@{
  schema            = 'r56.dispatch-result/1'
  taskId            = $TaskId
  runId             = $runId
  attempt           = $attempt
  attemptNumber     = $attemptNumber
  maxAttempts       = $MaxAttempts
  status            = $terminalStatus
  lifecycleStatus   = $lifecycleStatus
  workerStatus      = $workerStatus
  permissionMode    = 'workspace-write'
  model             = $Model
  workRoot          = $workFull
  writeScope        = @($WriteScope)
  processId         = $procId
  processStartUtc   = $procStartUtc.ToString('o')
  startedUtc        = $startedUtc.ToString('o')
  endedUtc          = $endedUtc.ToString('o')
  elapsedSeconds    = $lcResult.elapsedSeconds
  exitCode          = $exitCode
  timedOut          = ($lifecycleStatus -eq 'TIMED_OUT')
  stalled           = ($lifecycleStatus -eq 'STALLED')
  failureReason     = $lcResult.failureReason
  finalFramePresent = $signal.hasFinal
  frames            = $signal.frames
  toolCallCount     = $signal.toolCallCount
  deniedCount       = $signal.deniedCount
  residualProcessIds = $residual
  headBefore        = $headBefore
  headAfter         = $headAfter
  addedFiles        = @($scopeDelta.added)
  modifiedFiles     = @($scopeDelta.modified)
  deletedFiles      = @($scopeDelta.deleted)
  changedFiles      = @($scopeDelta.changed)
  changedCount      = @($scopeDelta.changed).Count
  outOfScopePaths   = @($outOfScope)
  rawOutOfScopePaths = @($rawOutOfScope)
  excludedInfraPrefixes = @($infraPrefixes)
  diffStat          = @($diffStat)
  deliveryPath      = $deliveryPath
  deliveryWritten   = $deliveryWritten
  deliverySha256    = $deliverySha
  terminalRecord    = $terminal
  stdoutPath        = $stdoutPath
  stderrPath        = $stderrPath
  eventsPath        = $eventsPath
  eventStreamSha256 = $finalRecord.streamSha256BeforeFinalize
  baselinePath      = $baselinePath
  evidenceDir       = $attemptDir
  ledgerPath        = [IO.Path]::GetFullPath($LedgerPath)
}
$result | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $resultPath -Encoding UTF8

Remove-R56Lease -LeaseDir $LeaseDir -TaskId $TaskId

Write-Output ('R56_DISPATCH task=' + $TaskId + ' attempt=' + $attempt + '/' + $attemptNumber +
  ' status=' + $terminalStatus + ' worker=' + $workerStatus + ' verdict=' + $mainVerdict +
  ' changed=' + @($scopeDelta.changed).Count + ' outOfScope=' + $outOfScope.Count +
  ' denied=' + $signal.deniedCount + ' elapsed=' + $lcResult.elapsedSeconds + 's')

if ($terminalStatus -eq 'COMPLETED' -and $outOfScope.Count -eq 0) { exit 0 }
if ($terminalStatus -eq 'TIMED_OUT') { exit 9 }
if ($terminalStatus -eq 'STALLED') { exit 8 }
exit 1