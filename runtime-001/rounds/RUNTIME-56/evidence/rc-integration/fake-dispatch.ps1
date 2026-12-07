#requires -Version 5.1
param(
  [Parameter(Mandatory)][string]$TaskId,
  [Parameter(Mandatory)][string]$WorkRoot,
  [Parameter(Mandatory)][string[]]$WriteScope,
  [Parameter(Mandatory)][string]$PromptPath,
  [Parameter(Mandatory)][string]$EvidenceRoot,
  [Parameter(Mandatory)][string]$LedgerPath,
  [int]$MaxAttempts = 3,
  [int]$TimeoutSeconds = 600,
  [int]$NoProgressSeconds = 300,
  [string]$Model = ''
)
$ErrorActionPreference = 'Stop'
$u8 = New-Object System.Text.UTF8Encoding($false)
$sceneDir = $env:R56_SCENARIO_DIR
$scenario = ([IO.File]::ReadAllText((Join-Path $sceneDir 'scenario.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json)

$counter = Join-Path $sceneDir ('calls-' + $TaskId + '.txt')
$n = 0
if (Test-Path -LiteralPath $counter) { $n = [int](Get-Content -LiteralPath $counter -Raw) }
$n++
[IO.File]::WriteAllText($counter, [string]$n, $u8)

$taskEv = Join-Path $EvidenceRoot $TaskId
New-Item -ItemType Directory -Force -Path $taskEv | Out-Null
$attempt = 1
while (Test-Path -LiteralPath (Join-Path $taskEv ('attempt-' + $attempt))) { $attempt++ }
$ad = Join-Path $taskEv ('attempt-' + $attempt)
New-Item -ItemType Directory -Force -Path $ad | Out-Null

$sp = $scenario.PSObject.Properties[$TaskId]
$spec = if ($sp) { $sp.Value } else { [pscustomobject]@{ mode = 'ok' } }
$mode = [string]$spec.mode
$deliverPayload = $null
if ($spec.PSObject.Properties['deliver']) { $deliverPayload = $spec.deliver }

$deliveryPath = Join-Path $ad 'delivery.json'
$deliveryWritten = $false
# 剧本可声明越界写入路径，用于真实驱动编排器的 REJECTED 分支（Reviewer F-08）。
# 必须先显式初始化为空数组：未初始化时 @($undefined) 会序列化成 [null]，
# 下游 @(...).Count 就是 1，从而把"无越界"误判成"有越界"（本轮实测踩到）。
[string[]]$outOfScope = @()
if ($spec.PSObject.Properties['outOfScope']) { $outOfScope = [string[]]@($spec.outOfScope) }
$stdoutPath = Join-Path $ad 'worker.stdout.jsonl'
$stderrPath = Join-Path $ad 'worker.stderr.txt'
[IO.File]::WriteAllText($stdoutPath, '', $u8)
[IO.File]::WriteAllText($stderrPath, '', $u8)

$status = 'COMPLETED'
if ($mode -eq 'ok') {
  if ($null -ne $deliverPayload) {
    ($deliverPayload | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $deliveryPath -Encoding UTF8
    $deliveryWritten = $true
  }
} elseif ($mode -eq 'transient') {
  [IO.File]::WriteAllText($stderrPath, 'dsh: RATE_LIMIT: 429: {"code":429,"message":"provider capacity is exhausted"}' + "`n", $u8)
  $status = 'FAILED'
} elseif ($mode -eq 'fail') {
  $status = 'FAILED'
}

# 空数组必须先落成强类型变量再进对象：PowerShell 5.1 里 [string[]]@() 直接内联
# 有时会被展平成 $null 并序列化为 [null]，下游 @(...).Count 变 1，
# 把"无越界"误判成"有越界"（本轮实测踩到）。
$outOfScopeOut = [string[]]@()
if ($outOfScope.Count -gt 0) { $outOfScopeOut = [string[]]@($outOfScope) }
$r = [ordered]@{
  schema = 'r56.dispatch-result/1'; taskId = $TaskId; attempt = $attempt; attemptNumber = $n
  maxAttempts = $MaxAttempts; status = $status; lifecycleStatus = $status; workerStatus = $(if ($mode -eq 'ok') { 'COMPLETE' } else { 'FAILED' })
  permissionMode = 'workspace-write'; model = $Model; workRoot = $WorkRoot; writeScope = @($WriteScope)
  processId = 0; processStartUtc = ''; startedUtc = (Get-Date).ToUniversalTime().ToString('o')
  endedUtc = (Get-Date).ToUniversalTime().ToString('o'); elapsedSeconds = 0
  exitCode = 0; timedOut = $false; stalled = $false; failureReason = ''
  finalFramePresent = $true; frames = 1; toolCallCount = 1; deniedCount = 0; residualProcessIds = @()
  headBefore = ''; headAfter = ''
  addedFiles = @(); modifiedFiles = @(); deletedFiles = @(); changedFiles = @()
  changedCount = 0; outOfScopePaths = $outOfScopeOut
  diffStat = @(); deliveryPath = $deliveryPath; deliveryWritten = $deliveryWritten; deliverySha256 = $null
  stdoutPath = $stdoutPath; stderrPath = $stderrPath; eventsPath = ''; eventStreamSha256 = ''
  baselinePath = ''; evidenceDir = $ad; ledgerPath = $LedgerPath
}
$r | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $ad 'dispatch-result.json') -Encoding UTF8
exit $(if ($status -eq 'COMPLETED') { 0 } else { 1 })