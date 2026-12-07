#requires -Version 5.1
param(
  [string]$TaskId, [string]$InputRoot, [string]$PromptPath, [string]$EvidenceRoot,
  [int]$TimeoutSeconds, [int]$NoProgressSeconds, [string]$Model
)
$ErrorActionPreference = 'Stop'
$u8 = New-Object System.Text.UTF8Encoding($false)
$sceneDir = Split-Path -Parent $PSScriptRoot

# 计数必须在最前面：即使后续读场景失败，也能观测到「被派发过」。
$callCounter = Join-Path $sceneDir ('calls-' + $TaskId + '.txt')
$n = 0
if (Test-Path -LiteralPath $callCounter) { $n = [int](Get-Content -LiteralPath $callCounter -Raw) }
$n++
[IO.File]::WriteAllText($callCounter, [string]$n, $u8)

$taskEv = Join-Path $EvidenceRoot $TaskId
New-Item -ItemType Directory -Force -Path $taskEv | Out-Null
$attempt = 1
while (Test-Path -LiteralPath (Join-Path $taskEv ('attempt-' + $attempt))) { $attempt++ }
$ad = Join-Path $taskEv ('attempt-' + $attempt)
New-Item -ItemType Directory -Force -Path $ad | Out-Null

$scenarioPath = Join-Path $sceneDir 'scenario.json'
if (-not (Test-Path -LiteralPath $scenarioPath)) { throw "fake dispatcher: scenario missing at $scenarioPath" }
$scenario = ([IO.File]::ReadAllText($scenarioPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
$mode = 'transient'
$sp = $scenario.PSObject.Properties[$TaskId]
if ($sp -and $sp.Value) { $mode = [string]$sp.Value.mode }

$deliveryPath = Join-Path $ad 'delivery.json'
$deliveryWritten = $false
$stdoutPath = Join-Path $ad 'worker.stdout.jsonl'
$stderrPath = Join-Path $ad 'worker.stderr.txt'
[IO.File]::WriteAllText($stdoutPath, '', $u8)
[IO.File]::WriteAllText($stderrPath, '', $u8)

if ($mode -eq 'ok') {
  @{ status = 'COMPLETE'; payload = 'OK' } | ConvertTo-Json | Set-Content -LiteralPath $deliveryPath -Encoding UTF8
  $deliveryWritten = $true
  $status = 'COMPLETED'
} else {
  [IO.File]::WriteAllText($stderrPath, 'dsh: RATE_LIMIT: 429: {"code":429,"message":"provider capacity is exhausted"}' + "`n", $u8)
  $status = 'FAILED'
}

$r = [ordered]@{
  schema = 'r55.dispatch-result/1'; taskId = $TaskId; runId = 'repro'; attempt = $attempt
  status = $status; lifecycleStatus = $status; workerStatus = 'INCOMPLETE'
  permissionMode = 'workspace-write'; model = $Model
  processId = 0; processStartUtc = ''; startedUtc = (Get-Date).ToUniversalTime().ToString('o')
  endedUtc = (Get-Date).ToUniversalTime().ToString('o'); elapsedSeconds = 0; noProgressSeconds = 0
  exitCode = 1; timedOut = $false; stalled = $false; failureReason = 'repro'
  finalFramePresent = $false; frames = 0; parseErrors = 0; sessionId = ''; toolCallCount = 0; deniedCount = 0
  residualProcessIds = @(); stdoutPath = $stdoutPath; stderrPath = $stderrPath
  deliveryPath = $deliveryPath; deliveryWritten = $deliveryWritten; deliverySha256 = $null
  eventsPath = ''; eventStreamSha256 = ''; lifecycleEventsPath = ''; cancelLogPath = ''
  childStatePath = ''; evidenceDir = $ad; inputRoot = $InputRoot
  createdAtUtc = (Get-Date).ToUniversalTime().ToString('o')
}
$r | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $ad 'dispatch-result.json') -Encoding UTF8
Write-Output ('DISPATCH taskId=' + $TaskId + ' attempt=' + $attempt + ' status=' + $status)
exit 1