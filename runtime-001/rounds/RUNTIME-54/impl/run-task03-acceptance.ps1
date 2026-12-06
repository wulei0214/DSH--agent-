#requires -Version 5.1
<#
  R54 Main 独立验收执行器（真实流程用）。

  A/B 两条真实流程走同一个 Invoke-R54MainReview，没有任何门控参数；
  结论完全来自对 Worker 交付物的独立检查。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$RoundRoot
)

$ErrorActionPreference = 'Stop'
$implDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Import-Module (Join-Path $implDir 'acceptance\R54.Acceptance.psm1') -Force

$realRoot = Join-Path $RoundRoot 'evidence\task03-real'
$now = { [datetime]::UtcNow }

foreach ($case in @(
  @{ Name = 'accepted'; Expect = 'ACCEPTED'; Integration = 'MERGED' },
  @{ Name = 'rejected'; Expect = 'REJECTED'; Integration = 'NOT_MERGED' }
)) {
  $dir = Join-Path $realRoot $case.Name
  $stdout = Join-Path $dir 'worker.stdout.jsonl'
  $workerStatus = Get-R54WorkerStatus -StdoutJsonlPath $stdout
  $review = Invoke-R54MainReview -WorkspacePath $dir -InputPath (Join-Path $dir 'input.txt') -NowUtc $now

  $integration = if ($review.mainVerdict -eq 'ACCEPTED') { 'MERGED' } else { 'NOT_MERGED' }
  $rec = New-R54TaskRecord -WorkerStatus $workerStatus -MainVerdict $review.mainVerdict `
    -IntegrationStatus $integration -RejectReason $review.reason `
    -WorkerFinalPath (Join-Path $dir 'worker-final.json') `
    -WorkerStdoutPath $stdout `
    -ReviewOutputPath (Join-Path $dir 'main-review.json') -NowUtc $now

  $review | Add-Member -NotePropertyName workerStatus -NotePropertyValue $workerStatus -Force
  $review | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $dir 'main-review.json') -Encoding UTF8
  $rec | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $dir 'task-final.json') -Encoding UTF8

  # 交付物哈希清单：Main 自己算，供报告引用
  $hashes = [ordered]@{}
  foreach ($rel in @('input.txt','out\artifact.txt','out\summary.json','worker.stdout.jsonl','worker-final.json','worker-process.json')) {
    $p = Join-Path $dir $rel
    if (Test-Path -LiteralPath $p) {
      $hashes[$rel -replace '\\','/'] = [ordered]@{ sha256 = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash; bytes = (Get-Item -LiteralPath $p).Length }
    }
  }
  $hashes | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $dir 'deliverable-hashes.json') -Encoding UTF8

  $okMark = if ($review.mainVerdict -eq $case.Expect) { 'MATCH' } else { 'UNEXPECTED' }
  Write-Output ('case=' + $case.Name + ' workerStatus=' + $workerStatus + ' mainVerdict=' + $review.mainVerdict + ' integration=' + $integration + ' expected=' + $case.Expect + ' -> ' + $okMark + ' reason=' + $review.reason)
  foreach ($c in @($review.checks)) {
    Write-Output ('   ' + $(if ($c.pass) { 'PASS' } else { 'FAIL' }) + ' ' + $c.check + ' :: ' + $c.detail)
  }
}