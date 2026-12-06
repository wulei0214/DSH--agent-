#requires -Version 5.1
<#
  R54 主验收纯函数模块（TASK-03）。

  核心约束：workerStatus / mainVerdict / integrationStatus 三个字段互不代替。
  Worker 自报 COMPLETE 只是 workerStatus；mainVerdict 只能来自本模块对交付物的独立检查。
  本模块不接受任何 injected / testMode 之类的外部门控参数——不存在能无条件决定 verdict 的开关。
#>
Set-StrictMode -Version 2.0

$script:R54AcceptanceSchema = 'r54.acceptance/1'

function Get-R54AcceptanceNow {
  # 时钟参数既接受 [datetime]，也接受注入式 scriptblock（确定性测试用），调用方写法统一。
  param($NowUtc)
  if ($NowUtc -is [scriptblock]) { return [datetime](& $NowUtc) }
  return [datetime]$NowUtc
}

function Invoke-R54MainReview {
  <#
    .SYNOPSIS
      Main 侧独立验收：只依据交付物内容与任务要求得出结论。
    .PARAMETER WorkspacePath
      Worker 交付物所在目录（Main 只读访问）。
    .PARAMETER InputPath
      任务输入文件路径（Main 独自复算其 SHA256，不信任 Worker 报告）。
    .OUTPUTS
      pscustomobject: mainVerdict(ACCEPTED/REJECTED) / checks / reason / evidenceSha256 / workerStatus
  #>
  param(
    [Parameter(Mandatory)][string]$WorkspacePath,
    [Parameter(Mandatory)][string]$InputPath,
    [int]$ExpectedSum = 41,
    [int]$ExpectedSourceLines = 5,
    [Parameter(Mandatory)]$NowUtc
  )
  $checks = New-Object System.Collections.ArrayList
  $add = {
    param($id, [bool]$ok, $detail)
    $null = $checks.Add([ordered]@{ check = $id; pass = $ok; detail = [string]$detail })
  }

  # 1) 交付物存在性：只读检查，缺失即失败。
  $summaryPath = Join-Path $WorkspacePath 'out\summary.json'
  $artifactPath = Join-Path $WorkspacePath 'out\artifact.txt'
  & $add 'deliverable.summary.exists' (Test-Path -LiteralPath $summaryPath) $summaryPath
  & $add 'deliverable.artifact.exists' (Test-Path -LiteralPath $artifactPath) $artifactPath

  $summary = $null
  if (Test-Path -LiteralPath $summaryPath) {
    try { $summary = Get-Content -LiteralPath $summaryPath -Raw | ConvertFrom-Json } catch { $summary = $null }
  }
  & $add 'deliverable.summary.parsable' ($null -ne $summary) $(if ($summary) { 'parsed' } else { 'missing or invalid json' })

  # 2) 内容检查：逐项比对任务要求，不用任何外部标志位。
  $sumOk = ($null -ne $summary -and [int]$summary.sum -eq $ExpectedSum)
  & $add 'content.sumIsExpected' $sumOk ('sum=' + $(if ($summary) { $summary.sum } else { '<none>' }) + ' expected=' + $ExpectedSum)

  $linesOk = ($null -ne $summary -and [int]$summary.sourceLines -eq $ExpectedSourceLines)
  & $add 'content.sourceLinesIsExpected' $linesOk ('sourceLines=' + $(if ($summary) { $summary.sourceLines } else { '<none>' }) + ' expected=' + $ExpectedSourceLines)

  # 3) 输入哈希：Main 自己算，绝不采信 Worker 自报值。
  $inputSha = $null
  if (Test-Path -LiteralPath $InputPath) {
    $inputSha = (Get-FileHash -LiteralPath $InputPath -Algorithm SHA256).Hash
  }
  & $add 'provenance.inputShaMatch' ($null -ne $summary -and [string]$summary.inputSha256 -eq [string]$inputSha) ('worker=' + $(if ($summary) { $summary.inputSha256 } else { '<none>' }) + ' main=' + $inputSha)

  # 4) 交付物哈希：记录实际值（供报告引用），并验证 Worker 自报值一致。
  $artifactSha = $null
  if (Test-Path -LiteralPath $artifactPath) {
    $artifactSha = (Get-FileHash -LiteralPath $artifactPath -Algorithm SHA256).Hash
  }
  & $add 'provenance.artifactShaMatch' ($null -ne $summary -and [string]$summary.artifactSha256 -eq [string]$artifactSha) ('worker=' + $(if ($summary) { $summary.artifactSha256 } else { '<none>' }) + ' main=' + $artifactSha)

  $failed = @($checks | Where-Object { -not $_.pass })
  if ($failed.Count -eq 0) {
    $verdict = 'ACCEPTED'
    $reason = ''
  } else {
    $verdict = 'REJECTED'
    # 拒绝原因必须列出实际失败项，便于复核者独立复现结论。
    $reason = (($failed | ForEach-Object { $_.check + '=' + $_.detail }) -join '; ')
  }

  return [pscustomobject]@{
    schema          = $script:R54AcceptanceSchema
    workspacePath   = $WorkspacePath
    inputPath       = $InputPath
    inputSha256     = $inputSha
    artifactSha256  = $artifactSha
    checks          = @($checks)
    failedCount     = $failed.Count
    mainVerdict     = $verdict
    reason          = $reason
    reviewedUtc     = (Get-R54AcceptanceNow $NowUtc).ToString('o')
  }
}

function New-R54TaskRecord {
  <#
    .SYNOPSIS
      把三次独立判定分别落盘：Worker 自报、Main 验收、集成结果，互不覆盖。
  #>
  param(
    [Parameter(Mandatory)][string]$WorkerStatus,
    [Parameter(Mandatory)][string]$MainVerdict,
    [Parameter(Mandatory)][string]$IntegrationStatus,
    [string]$RejectReason = '',
    [string]$WorkerFinalPath = '',
    [string]$WorkerStdoutPath = '',
    [string]$ReviewOutputPath = '',
    [Parameter(Mandatory)]$NowUtc
  )
  if ($WorkerStatus -notin @('COMPLETE','FAILED','STALLED','TIMED_OUT','CANCELLED','INCOMPLETE')) {
    throw "invalid workerStatus: $WorkerStatus"
  }
  if ($MainVerdict -notin @('ACCEPTED','REJECTED')) { throw "invalid mainVerdict: $MainVerdict" }
  if ($IntegrationStatus -notin @('MERGED','NOT_MERGED')) { throw "invalid integrationStatus: $IntegrationStatus" }
  # 一致性约束：REJECTED 必须给出原因，且不得标记为已集成。
  if ($MainVerdict -eq 'REJECTED' -and -not $RejectReason) { throw 'REJECTED requires a non-empty reason' }
  if ($MainVerdict -eq 'REJECTED' -and $IntegrationStatus -eq 'MERGED') { throw 'a REJECTED deliverable must not be MERGED' }

  return [ordered]@{
    schema            = $script:R54AcceptanceSchema
    workerStatus      = $WorkerStatus
    mainVerdict       = $MainVerdict
    integrationStatus = $IntegrationStatus
    rejectReason      = $RejectReason
    workerFinalPath   = $WorkerFinalPath
    workerStdoutPath  = $WorkerStdoutPath
    reviewOutputPath  = $ReviewOutputPath
    decidedUtc        = (Get-R54AcceptanceNow $NowUtc).ToString('o')
  }
}

function Get-R54WorkerStatus {
  <#
    .SYNOPSIS
      只从 Worker 自己的 final 帧读取自报状态；读不到就是 INCOMPLETE，不猜。
  #>
  param([Parameter(Mandatory)][string]$StdoutJsonlPath)
  if (-not (Test-Path -LiteralPath $StdoutJsonlPath)) { return 'INCOMPLETE' }
  $status = 'INCOMPLETE'
  foreach ($line in [System.IO.File]::ReadLines($StdoutJsonlPath)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    try { $o = $line | ConvertFrom-Json } catch { continue }
    if ($o.type -eq 'final') {
      $txt = [string]$o.text
      if ($txt -match '"status"\s*:\s*"([A-Za-z_]+)"') { $status = $Matches[1] }
    }
  }
  return $status
}

Export-ModuleMember -Function Invoke-R54MainReview, New-R54TaskRecord, Get-R54WorkerStatus