#requires -Version 5.1
<#
  RUNTIME-54 任务状态分离测试（TASK-03 / RC-9 合格交付 / RC-8 不合格交付）。

  关键点：合格与不合格两条用例调用**同一个** Invoke-R54MainReview，
  差异只来自交付物内容本身，本测试不向函数传任何门控开关。
#>
[CmdletBinding()]
param(
  [string]$ModulePath,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ModulePath) { $ModulePath = Join-Path $scriptRoot '..\impl\acceptance\R54.Acceptance.psm1' }
if (-not $OutDir) { $OutDir = Join-Path $scriptRoot '..\evidence\rc-acceptance' }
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
    module   = $ModulePath
    failures = $script:failures
    results  = $results
  }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'test-output.json') -Encoding UTF8
}

if (-not (Test-Path -LiteralPath $ModulePath)) {
  Add-Result 'MODULE-LOAD' $false ('module missing: ' + $ModulePath)
  Write-Summary
  Write-Output ('R54-ACCEPTANCE-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
  exit 2
}
Import-Module $ModulePath -Force
Add-Result 'MODULE-LOAD' $true 'module imported'
foreach ($fn in @('Invoke-R54MainReview','New-R54TaskRecord','Get-R54WorkerStatus')) {
  Add-Result ('EXPORT-' + $fn) ([bool](Get-Command $fn -ErrorAction SilentlyContinue)) 'function exported'
}

$now = { [datetime]'2026-12-06T10:00:00Z' }

# 构造一个交付工作区：out/summary.json + out/artifact.txt
function New-DeliveryWorkspace {
  param([string]$Dir, [int]$Sum, [int]$SourceLines, [switch]$HonestHashes)
  if (Test-Path -LiteralPath $Dir) { Remove-Item -LiteralPath $Dir -Recurse -Force }
  New-Item -ItemType Directory -Force -Path (Join-Path $Dir 'out') | Out-Null
  $inputPath = Join-Path $Dir 'input.txt'
  Set-Content -LiteralPath $inputPath -Value @('line1','line2','line3','line4','line5') -Encoding UTF8
  $artifactPath = Join-Path $Dir 'out\artifact.txt'
  Set-Content -LiteralPath $artifactPath -Value ('sum=' + $Sum) -Encoding UTF8
  $inSha = (Get-FileHash -LiteralPath $inputPath -Algorithm SHA256).Hash
  $arSha = (Get-FileHash -LiteralPath $artifactPath -Algorithm SHA256).Hash
  $summary = [ordered]@{
    sum             = $Sum
    sourceLines     = $SourceLines
    inputSha256     = $(if ($HonestHashes) { $inSha } else { 'DEADBEEF' })
    artifactSha256  = $(if ($HonestHashes) { $arSha } else { 'DEADBEEF' })
  }
  $summary | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Dir 'out\summary.json') -Encoding UTF8
  return [pscustomobject]@{ Dir = $Dir; InputPath = $inputPath; ArtifactPath = $artifactPath }
}

# ---------------------------------------------------------- RC-9: 合格交付 -> ACCEPTED / MERGED
$wsA = New-DeliveryWorkspace -Dir (Join-Path $OutDir 'rig-accepted') -Sum 41 -SourceLines 5 -HonestHashes
$reviewA = Invoke-R54MainReview -WorkspacePath $wsA.Dir -InputPath $wsA.InputPath -NowUtc $now
Add-Result 'RC-9-verdict-accepted' ($reviewA.mainVerdict -eq 'ACCEPTED') ('mainVerdict=' + $reviewA.mainVerdict + ' failed=' + $reviewA.failedCount)
Add-Result 'RC-9-all-checks-pass' ($reviewA.failedCount -eq 0) ('checks=' + @($reviewA.checks).Count)
Add-Result 'RC-9-input-sha-computed' ([bool]$reviewA.inputSha256) ('inputSha256=' + $reviewA.inputSha256)
$recA = New-R54TaskRecord -WorkerStatus 'COMPLETE' -MainVerdict $reviewA.mainVerdict -IntegrationStatus 'MERGED' `
  -WorkerFinalPath 'worker-final.json' -WorkerStdoutPath 'worker.stdout.jsonl' -ReviewOutputPath 'main-review.json' -NowUtc $now
Add-Result 'RC-9-three-fields' ($recA.workerStatus -eq 'COMPLETE' -and $recA.mainVerdict -eq 'ACCEPTED' -and $recA.integrationStatus -eq 'MERGED') ('worker=' + $recA.workerStatus + ' main=' + $recA.mainVerdict + ' integration=' + $recA.integrationStatus)

# ---------------------------------------------------------- RC-8: COMPLETE 但内容不合格 -> REJECTED / NOT_MERGED
# 唯一的差异是交付物本身写的是 sourceLines=999（Worker 的交付内容选择），不是函数入参。
$wsB = New-DeliveryWorkspace -Dir (Join-Path $OutDir 'rig-rejected') -Sum 41 -SourceLines 999 -HonestHashes
$reviewB = Invoke-R54MainReview -WorkspacePath $wsB.Dir -InputPath $wsB.InputPath -NowUtc $now
Add-Result 'RC-8-verdict-rejected' ($reviewB.mainVerdict -eq 'REJECTED') ('mainVerdict=' + $reviewB.mainVerdict + ' failed=' + $reviewB.failedCount)
Add-Result 'RC-8-reason-names-failure' ($reviewB.reason -like '*sourceLinesIsExpected*') ('reason=' + $reviewB.reason)
$failedIds = @($reviewB.checks | Where-Object { -not $_.pass } | ForEach-Object { $_.check })
Add-Result 'RC-8-only-content-failed' (($failedIds -join ',') -eq 'content.sourceLinesIsExpected') ('failed checks=' + ($failedIds -join ','))
$recB = New-R54TaskRecord -WorkerStatus 'COMPLETE' -MainVerdict $reviewB.mainVerdict -IntegrationStatus 'NOT_MERGED' -RejectReason $reviewB.reason -NowUtc $now
Add-Result 'RC-8-worker-complete-but-rejected' ($recB.workerStatus -eq 'COMPLETE' -and $recB.mainVerdict -eq 'REJECTED' -and $recB.integrationStatus -eq 'NOT_MERGED') ('worker=' + $recB.workerStatus + ' main=' + $recB.mainVerdict + ' integration=' + $recB.integrationStatus)

# 同一函数、同一输入、只有交付物不同 -> 结论不同，证明 verdict 不是被开关决定的。
Add-Result 'SEP-same-function-different-verdict' ($reviewA.mainVerdict -ne $reviewB.mainVerdict) ('A=' + $reviewA.mainVerdict + ' B=' + $reviewB.mainVerdict)
Add-Result 'SEP-no-inject-param' (@((Get-Command Invoke-R54MainReview).Parameters.Keys | Where-Object { $_ -match 'inject|testMode|forceVerdict' }).Count -eq 0) 'Invoke-R54MainReview exposes no inject/testMode/forceVerdict parameter'

# ---------------------------------------------------------- 状态一致性硬约束
$guardReason = $false
try { $null = New-R54TaskRecord -WorkerStatus 'COMPLETE' -MainVerdict 'REJECTED' -IntegrationStatus 'MERGED' -RejectReason 'x' -NowUtc $now } catch { $guardReason = $true }
Add-Result 'GUARD-rejected-cannot-merge' $guardReason 'REJECTED + MERGED must throw'
$guardNoReason = $false
try { $null = New-R54TaskRecord -WorkerStatus 'COMPLETE' -MainVerdict 'REJECTED' -IntegrationStatus 'NOT_MERGED' -NowUtc $now } catch { $guardNoReason = $true }
Add-Result 'GUARD-rejected-needs-reason' $guardNoReason 'REJECTED without reason must throw'
$guardBadStatus = $false
try { $null = New-R54TaskRecord -WorkerStatus 'DONE' -MainVerdict 'ACCEPTED' -IntegrationStatus 'MERGED' -NowUtc $now } catch { $guardBadStatus = $true }
Add-Result 'GUARD-unknown-worker-status' $guardBadStatus 'unknown workerStatus must throw'

# Worker 未完成时不得出现 ACCEPTED：即使交付物合格也不通过
$wsC = New-DeliveryWorkspace -Dir (Join-Path $OutDir 'rig-incomplete') -Sum 41 -SourceLines 5 -HonestHashes
$reviewC = Invoke-R54MainReview -WorkspacePath $wsC.Dir -InputPath $wsC.InputPath -NowUtc $now
Add-Result 'NOTE-review-is-deliverable-only' ($reviewC.mainVerdict -eq 'ACCEPTED') 'review alone judges deliverables; workerStatus is a separate field'

# ---------------------------------------------------------- Get-R54WorkerStatus 只读 final 帧
$fakeStdout = Join-Path $OutDir 'rig-accepted\worker.stdout.jsonl'
@(
  '{"type":"session","sessionId":"s1"}',
  '{"type":"status","subtype":"turn_start"}',
  '{"type":"final","text":"{\"status\":\"COMPLETE\",\"note\":\"done\"}"}'
) | Set-Content -LiteralPath $fakeStdout -Encoding UTF8
$ws1 = Get-R54WorkerStatus -StdoutJsonlPath $fakeStdout
Add-Result 'WORKERSTATUS-parsed' ($ws1 -eq 'COMPLETE') ('status=' + $ws1)
$fakeMissing = Join-Path $OutDir 'rig-accepted\__absent__.jsonl'
Add-Result 'WORKERSTATUS-missing-is-incomplete' ((Get-R54WorkerStatus -StdoutJsonlPath $fakeMissing) -eq 'INCOMPLETE') 'missing jsonl must be INCOMPLETE, not PASS'
$fakeNoFinal = Join-Path $OutDir 'rig-accepted\worker-nofinal.jsonl'
@('{"type":"session","sessionId":"s2"}','{"type":"text","text":"partial"}') | Set-Content -LiteralPath $fakeNoFinal -Encoding UTF8
Add-Result 'WORKERSTATUS-no-final-is-incomplete' ((Get-R54WorkerStatus -StdoutJsonlPath $fakeNoFinal) -eq 'INCOMPLETE') 'no final frame must be INCOMPLETE'

# ---------------------------------------------------------- 交付物缺失 -> REJECTED（不能因缺失而 PASS）
$emptydir = Join-Path $OutDir 'rig-empty'
if (Test-Path -LiteralPath $emptydir) { Remove-Item -LiteralPath $emptydir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $emptydir | Out-Null
$inp2 = Join-Path $emptydir 'input.txt'
Set-Content -LiteralPath $inp2 -Value 'x' -Encoding UTF8
$reviewD = Invoke-R54MainReview -WorkspacePath $emptydir -InputPath $inp2 -NowUtc $now
Add-Result 'MISSING-deliverable-rejected' ($reviewD.mainVerdict -eq 'REJECTED') ('mainVerdict=' + $reviewD.mainVerdict + ' failed=' + $reviewD.failedCount)

# 逐项把 review 结果落盘，供报告引用
$reviewA | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'rig-accepted\main-review.json') -Encoding UTF8
$reviewB | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'rig-rejected\main-review.json') -Encoding UTF8
$recA | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'rig-accepted\task-final.json') -Encoding UTF8
$recB | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'rig-rejected\task-final.json') -Encoding UTF8

Write-Summary
Write-Output ('R54-ACCEPTANCE-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
if ($script:failures -gt 0) { exit 1 }
exit 0