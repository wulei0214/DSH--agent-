#requires -Version 5.1
<#
  RUNTIME-55 确定性派发模拟器（仅测试台用）。

  它模仿真实 Invoke-R55Worker.ps1 的产物结构（dispatch-result.json / stdout.jsonl /
  lifecycle-events.jsonl），但不启动模型、不消耗额度，用于验证：
    * Main 的 NO_SPLIT / SINGLE_WORKER / MULTI_AGENT 拆分逻辑；
    * 阶段屏障（dependsOn）与依赖失败跳过；
    * 冲突汇总、三态分离、失败/超时/空响应处理。

  注意：主验收的期望值仍只来自 Main 生成的契约；本模拟器只负责"产生交付物"，
  绝不写 mainVerdict，也不读写契约。所以它无法推翻 Main 的独立验收。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$TaskId,
  [Parameter(Mandatory)][string]$InputRoot,
  [Parameter(Mandatory)][string]$PromptPath,
  [Parameter(Mandatory)][string]$EvidenceRoot,
  [int]$TimeoutSeconds = 900,
  [int]$NoProgressSeconds = 300,
  [string]$Model = 'sim/none',
  [string]$Behavior = ''
)

$ErrorActionPreference = 'Stop'

# Behavior 从 prompt.txt 里的标记推导（模拟器专用）。空则 COMPLETE_GOOD。
if (-not $Behavior) {
  $pt = Get-Content -LiteralPath $PromptPath -Raw -Encoding UTF8
  if ($pt -match '\[BEHAVIOR:([a-z_]+)\]') { $Behavior = $Matches[1] } else { $Behavior = 'complete_good' }
}

$attempt = 1
$taskEvRoot = Join-Path $EvidenceRoot $TaskId
New-Item -ItemType Directory -Force -Path $taskEvRoot | Out-Null
while (Test-Path -LiteralPath (Join-Path $taskEvRoot ('attempt-' + $attempt))) { $attempt++ }
$attemptDir = Join-Path $taskEvRoot ('attempt-' + $attempt)
New-Item -ItemType Directory -Force -Path $attemptDir | Out-Null
$collectDir = Join-Path $attemptDir 'collected'
New-Item -ItemType Directory -Force -Path $collectDir | Out-Null
$taskDir = Join-Path $attemptDir 'work'
New-Item -ItemType Directory -Force -Path $taskDir | Out-Null

$stdoutPath = Join-Path $attemptDir 'worker.stdout.jsonl'
$stderrPath = Join-Path $attemptDir 'worker.stderr.txt'
$lcEventsPath = Join-Path $attemptDir 'lifecycle-events.jsonl'
$runId = 'simrun-' + [guid]::NewGuid().ToString('N')
$startedUtc = [datetime]::UtcNow
$processId = $PID

function Write-Lc {
  param([string]$Kind, [string]$From, [string]$To, [hashtable]$Detail = @{})
  $row = [ordered]@{ taskId = $TaskId; runId = $runId; tsUtc = [datetime]::UtcNow.ToString('o'); kind = $Kind; from = $From; to = $To; detail = $Detail }
  Add-Content -LiteralPath $lcEventsPath -Value ($row | ConvertTo-Json -Compress -Depth 8) -Encoding UTF8
}
New-Item -ItemType File -Force -Path $lcEventsPath | Out-Null
Write-Lc -Kind 'dispatched' -From '' -To 'DISPATCHED' -Detail @{ mode = 'read-only'; behavior = $Behavior }

# 生成 stdout 帧（每帧是一个对象，逐行 ConvertTo-Json 序列化，避免手工拼 JSON）
$frames = New-Object System.Collections.ArrayList
$null = $frames.Add([ordered]@{ type = 'session'; sessionId = ('session-sim-' + $TaskId) })
$null = $frames.Add([ordered]@{ type = 'status'; phase = 'turn_start'; turn = 1 })

switch ($Behavior) {
  'complete_good' {
    # 读取输入目录里的 expected.json（若存在）以给出"正确"的值；
    # 但这只是模拟器的输出，验收仍由 Main 用契约判定。
    $delObj = [ordered]@{ sum = 41; sourceLines = 5 }
    $expPath = Join-Path $InputRoot 'expected.json'
    if (Test-Path -LiteralPath $expPath) {
      $e = ([System.IO.File]::ReadAllText($expPath,[System.Text.Encoding]::UTF8) | ConvertFrom-Json)
      foreach ($p in $e.PSObject.Properties) { $delObj[$p.Name] = $p.Value }
    }
    $null = $frames.Add([ordered]@{ type = 'tool_call'; tool = 'read'; callId = 'r1' })
    $null = $frames.Add([ordered]@{ type = 'tool_result'; callId = 'r1'; status = 'success'; result = 'ok' })
    $finalText = ($delObj | ConvertTo-Json -Depth 10 -Compress)
    $null = $frames.Add([ordered]@{ type = 'final'; text = $finalText })
  }
  'complete_wrong' {
    # Worker 自报 COMPLETE，但把 sourceLines 写错（R54 的 999 场景）。
    $finalText = ([ordered]@{ sum = 41; sourceLines = 999 } | ConvertTo-Json -Depth 10 -Compress)
    $null = $frames.Add([ordered]@{ type = 'final'; text = $finalText })
  }
  'empty' {
    # 进程正常退出，但没有 final 帧（空响应/截断）。
    $null = $frames.Add([ordered]@{ type = 'text'; text = 'working... then silence' })
  }
  'nonzero' {
    $null = $frames.Add([ordered]@{ type = 'text'; text = 'about to crash' })
  }
  default {
    $null = $frames.Add([ordered]@{ type = 'text'; text = 'unknown behavior' })
  }
}

$lineStrings = New-Object System.Collections.ArrayList
foreach ($fr in $frames) { $null = $lineStrings.Add(($fr | ConvertTo-Json -Depth 10 -Compress)) }

# 写 stdout
$outText = ($lineStrings -join "`n")
[IO.File]::WriteAllText($stdoutPath, $outText + "`n", (New-Object System.Text.UTF8Encoding($false)))
[IO.File]::WriteAllText($stderrPath, '', (New-Object System.Text.UTF8Encoding($false)))

$exitCode = 0
$status = 'COMPLETED'
switch ($Behavior) {
  'empty'   { $exitCode = 0; $status = 'PROTOCOL_ERROR' }
  'nonzero' { $exitCode = 1; $status = 'FAILED' }
  'complete_wrong' { $exitCode = 0; $status = 'COMPLETED' }
  default   { $exitCode = 0; $status = 'COMPLETED' }
}

# workerStatus 从 final 帧读（与真实派发器一致）
$workerStatus = 'INCOMPLETE'
$hasFinal = $false
$finalTextOut = $null
foreach ($line in $lineStrings) {
  if ($line -notmatch '"type":"final"') { continue }
  try { $o = $line | ConvertFrom-Json } catch { continue }
  $hasFinal = $true
  $finalTextOut = [string]$o.text
}
if ($hasFinal) {
  $po = $null
  try { $po = $finalTextOut | ConvertFrom-Json } catch { $po = $null }
  if ($po -and $po.PSObject.Properties['status']) { $workerStatus = [string]$po.status }
  else { $workerStatus = 'COMPLETE' }
}

Write-Lc -Kind 'started' -From 'DISPATCHED' -To 'RUNNING' -Detail @{ processId = $processId; startedUtc = $startedUtc.ToString('o') }
Write-Lc -Kind 'exited' -From 'RUNNING' -To $(if ($status -eq 'COMPLETED') { 'COMPLETE' } else { 'FAILED' }) -Detail @{
  processId = $processId; exitCode = $exitCode; endedUtc = [datetime]::UtcNow.ToString('o'); behavior = $Behavior
}

# 交付物
$deliveryPath = Join-Path $collectDir 'delivery.json'
$deliveryWritten = $false
if ($hasFinal -and $finalTextOut) {
  [IO.File]::WriteAllText((Join-Path $collectDir 'final-frame.txt'), $finalTextOut, (New-Object System.Text.UTF8Encoding($false)))
  $obj = $null
  try { $obj = $finalTextOut | ConvertFrom-Json } catch { $obj = $null }
  if ($null -ne $obj) {
    $obj | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $deliveryPath -Encoding UTF8
    $deliveryWritten = $true
  }
}
$deliverySha = if ($deliveryWritten) { (Get-FileHash -LiteralPath $deliveryPath -Algorithm SHA256).Hash } else { $null }

$eventsPath = Join-Path $attemptDir 'events.jsonl'
$result = [ordered]@{
  schema              = 'r55.dispatch-result/1'
  taskId              = $TaskId
  runId               = $runId
  attempt             = $attempt
  status              = $status
  lifecycleStatus     = $(if ($status -eq 'COMPLETED') { 'COMPLETED' } else { 'FAILED' })
  workerStatus        = $workerStatus
  permissionMode      = 'read-only'
  model               = $Model
  processId           = $processId
  processStartUtc     = $startedUtc.ToString('o')
  startedUtc          = $startedUtc.ToString('o')
  endedUtc            = [datetime]::UtcNow.ToString('o')
  elapsedSeconds      = [math]::Round(([datetime]::UtcNow - $startedUtc).TotalSeconds, 3)
  noProgressSeconds   = 0
  exitCode            = $exitCode
  timedOut            = $false
  stalled             = $false
  failureReason       = $(if ($status -eq 'COMPLETED') { 'COMPLETED' } else { 'SIM_' + $Behavior })
  finalFramePresent   = $hasFinal
  frames              = $lineStrings.Count
  parseErrors         = 0
  sessionId           = 'session-sim-' + $TaskId
  toolCallCount       = 0
  deniedCount         = 0
  residualProcessIds  = @()
  stdoutPath          = $stdoutPath
  stderrPath          = $stderrPath
  deliveryPath        = $deliveryPath
  deliveryWritten     = $deliveryWritten
  deliverySha256      = $deliverySha
  eventsPath          = $eventsPath
  eventStreamSha256   = $null
  lifecycleEventsPath = $lcEventsPath
  cancelLogPath       = $null
  childStatePath      = $null
  evidenceDir         = $attemptDir
  inputRoot           = $InputRoot
  createdAtUtc        = $startedUtc.ToString('o')
  simulated           = $true
}
Set-Content -LiteralPath (Join-Path $attemptDir 'dispatch-result.json') -Value ($result | ConvertTo-Json -Depth 8) -Encoding UTF8
Write-Output ('SIM taskId=' + $TaskId + ' behavior=' + $Behavior + ' status=' + $status + ' workerStatus=' + $workerStatus)
if ($status -eq 'COMPLETED') { exit 0 }
exit 1
