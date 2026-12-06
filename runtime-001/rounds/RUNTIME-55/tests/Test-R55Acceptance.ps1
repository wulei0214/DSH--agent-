#requires -Version 5.1
<#
  RUNTIME-55 验收与任务契约确定性测试（TASK-04）。

  这些用例的核心主张：期望值只能来自 Main 冻结的契约，任何调用方都无法覆写。
  R54 的已知缺陷（-ExpectedSourceLines 999 可翻转结论）在本套件里有对应的反例断言。
#>
[CmdletBinding()]
param(
  [string]$ModulePath,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ModulePath) { $ModulePath = Join-Path $scriptRoot '..\impl\acceptance\R55.Acceptance.psm1' }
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
    total    = $results.Count
    results  = $results
  }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'test-output.json') -Encoding UTF8
  Write-Output ('R55-ACCEPTANCE-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
}

if (-not (Test-Path -LiteralPath $ModulePath)) {
  Add-Result 'MODULE-LOAD' $false ('module missing: ' + $ModulePath)
  Write-Summary
  exit 2
}
Import-Module $ModulePath -Force
Add-Result 'MODULE-LOAD' $true 'module imported'

foreach ($fn in @('New-R55InputManifest', 'New-R55TaskContract', 'Assert-R55ContractHash',
                  'Invoke-R55ContractAcceptance', 'New-R55TaskRecord', 'Get-R55WorkerStatus')) {
  Add-Result ('EXPORT-' + $fn) ([bool](Get-Command $fn -ErrorAction SilentlyContinue)) 'function exported'
}

# ---------------------------------------------------------------- 测试台
function New-Sandbox {
  param([string]$Name)
  $root = Join-Path $env:TEMP ('r55-acc-' + $Name + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Force -Path $root | Out-Null
  return $root
}

function New-InputSnapshot {
  param([string]$Root)
  $inDir = Join-Path $Root 'inputs'
  New-Item -ItemType Directory -Force -Path $inDir | Out-Null
  Set-Content -LiteralPath (Join-Path $inDir 'a.md') -Value "# A`nline two" -Encoding UTF8
  Set-Content -LiteralPath (Join-Path $inDir 'b.txt') -Value "b content" -Encoding UTF8
  $sub = Join-Path $inDir 'sub'
  New-Item -ItemType Directory -Force -Path $sub | Out-Null
  Set-Content -LiteralPath (Join-Path $sub 'c.md') -Value "# C" -Encoding UTF8
  return $inDir
}

function New-Check {
  param([string]$Id, [string]$Kind, [hashtable]$Extra = @{})
  $h = @{ id = $Id; kind = $Kind }
  foreach ($k in $Extra.Keys) { $h[$k] = $Extra[$k] }
  return $h
}

function New-DeliveryFile {
  param([string]$Path, [hashtable]$Object)
  $json = $Object | ConvertTo-Json -Depth 10
  [IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
  return $Path
}

$now = { [datetime]::UtcNow }

# ---------------------------------------------------------------- A. 契约生成与哈希
$sb = New-Sandbox 'contract'
$inDir = New-InputSnapshot -Root $sb
$checks = @(
  (New-Check 'c.sum' 'jsonFieldEquals' @{ field = 'sum'; value = 41 })
  (New-Check 'c.lines' 'jsonFieldEquals' @{ field = 'sourceLines'; value = 5 })
)
$contractPath = Join-Path $sb 'contract.json'
$ci = New-R55TaskContract -ContractPath $contractPath -TaskId 'T-A' -RunId 'R-A' -Objective 'sum inputs' `
  -InputRoot $inDir -Checks $checks -RequiredOutputFields @('sum', 'sourceLines') -NowUtc $now

Add-Result 'CONTRACT-file-created' (Test-Path -LiteralPath $contractPath) $contractPath
Add-Result 'CONTRACT-sha-returned' ((-not [string]::IsNullOrWhiteSpace($ci.contractSha256)) -and $ci.contractSha256.Length -eq 64) ('sha=' + $ci.contractSha256)
$recomputed = (Get-FileHash -LiteralPath $contractPath -Algorithm SHA256).Hash
Add-Result 'CONTRACT-sha-recomputable' ($recomputed -eq $ci.contractSha256) ('recomputed=' + $recomputed)
Add-Result 'CONTRACT-input-manifest-recorded' ($ci.contract.inputFileCount -eq 3) ('fileCount=' + $ci.contract.inputFileCount)
Add-Result 'CONTRACT-input-manifest-sha' ((-not [string]::IsNullOrWhiteSpace([string]$ci.contract.inputManifestSha256))) ([string]$ci.contract.inputManifestSha256)

# 契约里不得出现派发方可传入的「期望值覆写」痕迹：checks 只有一份定义。
$reload = ([System.IO.File]::ReadAllText($contractPath,[System.Text.Encoding]::UTF8) | ConvertFrom-Json)
Add-Result 'CONTRACT-single-check-table' (@($reload.acceptance.checks).Count -eq 2) ('checks=' + @($reload.acceptance.checks).Count)
Add-Result 'CONTRACT-bound-to-taskRun' (($reload.taskId -eq 'T-A') -and ($reload.runId -eq 'R-A')) ('task=' + $reload.taskId + ' run=' + $reload.runId)

# ---------------------------------------------------------------- B. 无覆写通道（R54 缺陷的反例）
$fn = Get-Command Invoke-R55ContractAcceptance
$paramNames = @($fn.Parameters.Keys)
$forbidden = @('ExpectedSum', 'ExpectedSourceLines', 'Expected', 'ExpectedValue', 'inject', 'testMode', 'forceVerdict', 'Injected')
$leaked = @($forbidden | Where-Object { $paramNames -contains $_ })
Add-Result 'ACCEPT-no-expected-override-params' ($leaked.Count -eq 0) ('params=' + ($paramNames -join ',') + ' leaked=' + ($leaked -join ','))

$contractFnParams = @((Get-Command New-R55TaskContract).Parameters.Keys)
$leaked2 = @($forbidden | Where-Object { $contractFnParams -contains $_ })
Add-Result 'CONTRACT-no-expected-override-params' ($leaked2.Count -eq 0) ('leaked=' + ($leaked2 -join ','))

# ---------------------------------------------------------------- C. 验收通过路径
$deliveryGood = Join-Path $sb 'delivery-good.json'
New-DeliveryFile -Path $deliveryGood -Object @{ sum = 41; sourceLines = 5 } | Out-Null
$accGood = Invoke-R55ContractAcceptance -ContractPath $contractPath -ContractSha256 $ci.contractSha256 -DeliveryPath $deliveryGood -NowUtc $now
Add-Result 'ACCEPT-good-verdict' ($accGood.mainVerdict -eq 'ACCEPTED') ('verdict=' + $accGood.mainVerdict + ' failed=' + $accGood.failedCount)
Add-Result 'ACCEPT-good-all-checks-pass' (@($accGood.checks | Where-Object { $_.state -ne 'PASS' }).Count -eq 0) ('checks=' + $accGood.checkCount)
Add-Result 'ACCEPT-records-expected-and-actual' (
  @($accGood.checks | Where-Object { $_.check -eq 'c.sum' -and $_.expected -match '41' -and $_.actual -match '41' }).Count -eq 1) 'expected/actual recorded per check'
Add-Result 'ACCEPT-expectation-source-contract' ($accGood.expectationSource -eq 'CONTRACT_ONLY') ('source=' + $accGood.expectationSource)

# ---------------------------------------------------------------- D. 验收拒绝路径（值不符）
$deliveryBad = Join-Path $sb 'delivery-bad.json'
New-DeliveryFile -Path $deliveryBad -Object @{ sum = 41; sourceLines = 999 } | Out-Null
$accBad = Invoke-R55ContractAcceptance -ContractPath $contractPath -ContractSha256 $ci.contractSha256 -DeliveryPath $deliveryBad -NowUtc $now
Add-Result 'ACCEPT-bad-verdict' ($accBad.mainVerdict -eq 'REJECTED') ('verdict=' + $accBad.mainVerdict)
Add-Result 'ACCEPT-bad-reason-names-failed-check' ($accBad.reason -match 'c\.lines') ('reason=' + $accBad.reason)
Add-Result 'ACCEPT-bad-failedCount' ($accBad.failedCount -eq 1) ('failed=' + $accBad.failedCount)

# 关键：即使 Worker 自报 COMPLETE，值不符仍然 REJECTED —— 这正是 R54 的 999 场景。
$stdoutComplete = Join-Path $sb 'stdout-complete.jsonl'
Set-Content -LiteralPath $stdoutComplete -Encoding UTF8 -Value @(
  '{"type":"final","text":"{\"status\":\"COMPLETE\"}"}'
)
$ws = Get-R55WorkerStatus -StdoutJsonlPath $stdoutComplete -ExitCode 0
Add-Result 'SEPARATION-worker-says-COMPLETE' ($ws -eq 'COMPLETE') ('workerStatus=' + $ws)
Add-Result 'SEPARATION-complete-not-accepted' (($ws -eq 'COMPLETE') -and ($accBad.mainVerdict -eq 'REJECTED')) ('worker=' + $ws + ' main=' + $accBad.mainVerdict)

# ---------------------------------------------------------------- E. 契约被篡改必须抛错（不可静默通过）
$tampered = Join-Path $sb 'contract-tampered.json'
$c2 = Get-Content -LiteralPath $contractPath -Raw
$c2 = $c2 -replace '"value":\s*5', '"value": 999'
[IO.File]::WriteAllText($tampered, $c2, (New-Object System.Text.UTF8Encoding($false)))
$threw = $false; $threwMsg = ''
try {
  $null = Invoke-R55ContractAcceptance -ContractPath $tampered -ContractSha256 $ci.contractSha256 -DeliveryPath $deliveryGood -NowUtc $now
} catch { $threw = $true; $threwMsg = $_.Exception.Message }
Add-Result 'TAMPER-contract-hash-mismatch-throws' $threw ('msg=' + $threwMsg)
Add-Result 'TAMPER-message-states-mismatch' ($threwMsg -match 'contract hash mismatch') ('msg=' + $threwMsg)

# 空哈希不得被当作"跳过校验"：必须拒绝。
$threw2 = $false
try {
  $null = Invoke-R55ContractAcceptance -ContractPath $contractPath -ContractSha256 '' -DeliveryPath $deliveryGood -NowUtc $now
} catch { $threw2 = $true }
Add-Result 'TAMPER-empty-expected-hash-rejected' $threw2 'empty sha must not bypass binding'

# ---------------------------------------------------------------- F. 输入被改动必须 FAIL
$deliveryGood2 = Join-Path $sb 'delivery-good2.json'
New-DeliveryFile -Path $deliveryGood2 -Object @{ sum = 41; sourceLines = 5 } | Out-Null
Set-Content -LiteralPath (Join-Path $inDir 'b.txt') -Value "b content MUTATED" -Encoding UTF8
$accMut = Invoke-R55ContractAcceptance -ContractPath $contractPath -ContractSha256 $ci.contractSha256 -DeliveryPath $deliveryGood2 -NowUtc $now
Add-Result 'INPUT-mutation-detected' ($accMut.mainVerdict -eq 'REJECTED') ('verdict=' + $accMut.mainVerdict)
$manifestCheck = @($accMut.checks | Where-Object { $_.check -eq 'input.manifestUnchanged' })
Add-Result 'INPUT-mutation-names-check' ($manifestCheck.Count -eq 1 -and $manifestCheck[0].state -eq 'FAIL') ('state=' + $(if ($manifestCheck.Count) { $manifestCheck[0].state } else { 'missing' }))

# ---------------------------------------------------------------- G. 交付物缺失 / 不可解析
$accMissing = Invoke-R55ContractAcceptance -ContractPath $contractPath -ContractSha256 $ci.contractSha256 -DeliveryPath (Join-Path $sb 'nope.json') -NowUtc $now
Add-Result 'DELIVERY-missing-not-accepted' ($accMissing.mainVerdict -eq 'REJECTED') ('verdict=' + $accMissing.mainVerdict)
$badJson = Join-Path $sb 'bad.json'
Set-Content -LiteralPath $badJson -Value '{ not json' -Encoding UTF8
$accBadJson = Invoke-R55ContractAcceptance -ContractPath $contractPath -ContractSha256 $ci.contractSha256 -DeliveryPath $badJson -NowUtc $now
Add-Result 'DELIVERY-unparsable-not-accepted' ($accBadJson.mainVerdict -eq 'REJECTED') ('verdict=' + $accBadJson.mainVerdict)

# ---------------------------------------------------------------- H. workerStatus 读取（读不到就是 INCOMPLETE）
$noFinal = Join-Path $sb 'stdout-nofinal.jsonl'
Set-Content -LiteralPath $noFinal -Encoding UTF8 -Value @('{"type":"text","text":"working"}')
Add-Result 'WORKERSTATUS-no-final-is-INCOMPLETE' ((Get-R55WorkerStatus -StdoutJsonlPath $noFinal -ExitCode 0) -eq 'INCOMPLETE') 'exit 0 without final is not COMPLETE'
Add-Result 'WORKERSTATUS-missing-file-is-INCOMPLETE' ((Get-R55WorkerStatus -StdoutJsonlPath (Join-Path $sb 'absent.jsonl') -ExitCode 0) -eq 'INCOMPLETE') 'absent stdout is INCOMPLETE'
$finalPlain = Join-Path $sb 'stdout-plain.jsonl'
Set-Content -LiteralPath $finalPlain -Encoding UTF8 -Value @('{"type":"final","text":"{\"status\":\"FAILED\",\"reason\":\"x\"}"}')
Add-Result 'WORKERSTATUS-reads-failed' ((Get-R55WorkerStatus -StdoutJsonlPath $finalPlain -ExitCode 1) -eq 'FAILED') 'final frame FAILED respected'

# ---------------------------------------------------------------- I. 三态记录约束
$rec = New-R55TaskRecord -TaskId 'T-A' -RunId 'R-A' -WorkerStatus 'COMPLETE' -MainVerdict 'REJECTED' `
  -IntegrationStatus 'NOT_MERGED' -RejectReason 'lines mismatch' -NowUtc $now
Add-Result 'RECORD-three-states-present' (($rec.workerStatus -eq 'COMPLETE') -and ($rec.mainVerdict -eq 'REJECTED') -and ($rec.integrationStatus -eq 'NOT_MERGED')) ('rec=' + $rec.workerStatus + '/' + $rec.mainVerdict + '/' + $rec.integrationStatus)

$threw3 = $false
try {
  $null = New-R55TaskRecord -TaskId 'T-A' -RunId 'R-A' -WorkerStatus 'COMPLETE' -MainVerdict 'REJECTED' -IntegrationStatus 'MERGED' -RejectReason 'x' -NowUtc $now
} catch { $threw3 = $true }
Add-Result 'RECORD-rejected-cannot-be-merged' $threw3 'REJECTED + MERGED must throw'

$threw4 = $false
try {
  $null = New-R55TaskRecord -TaskId 'T-A' -RunId 'R-A' -WorkerStatus 'COMPLETE' -MainVerdict 'REJECTED' -IntegrationStatus 'NOT_MERGED' -NowUtc $now
} catch { $threw4 = $true }
Add-Result 'RECORD-rejected-needs-reason' $threw4 'REJECTED without reason must throw'

$threw5 = $false
try {
  $null = New-R55TaskRecord -TaskId 'T-A' -RunId 'R-A' -WorkerStatus 'MADE_UP' -MainVerdict 'ACCEPTED' -IntegrationStatus 'MERGED' -NowUtc $now
} catch { $threw5 = $true }
Add-Result 'RECORD-invalid-workerStatus-rejected' $threw5 'unknown workerStatus must throw'

# ---------------------------------------------------------------- J. 调查类任务的证据路径防伪造
$sb2 = New-Sandbox 'paths'
$in2 = New-InputSnapshot -Root $sb2
$checks2 = @(
  (New-Check 'p.paths' 'jsonPathsSubsetOfInputs' @{ field = 'evidencePaths' })
  (New-Check 'p.findings' 'jsonArrayOfObjectsRequireFields' @{ field = 'findings'; fields = @('severity', 'file'); min = 1 })
)
$ci2 = New-R55TaskContract -ContractPath (Join-Path $sb2 'c2.json') -TaskId 'T-P' -RunId 'R-P' `
  -Objective 'investigate' -InputRoot $in2 -Checks $checks2 -NowUtc $now

$delOk = Join-Path $sb2 'ok.json'
New-DeliveryFile -Path $delOk -Object @{
  evidencePaths = @('a.md', 'sub/c.md')
  findings = @(@{ severity = 'low'; file = 'a.md' })
} | Out-Null
$accOk = Invoke-R55ContractAcceptance -ContractPath $ci2.contractPath -ContractSha256 $ci2.contractSha256 -DeliveryPath $delOk -NowUtc $now
Add-Result 'PATHS-inside-input-accepted' ($accOk.mainVerdict -eq 'ACCEPTED') ('verdict=' + $accOk.mainVerdict + ' reason=' + $accOk.reason)

$delBad = Join-Path $sb2 'bad.json'
New-DeliveryFile -Path $delBad -Object @{
  evidencePaths = @('a.md', 'C:\Windows\System32\config\SAM')
  findings = @(@{ severity = 'high'; file = 'a.md' })
} | Out-Null
$accPaths = Invoke-R55ContractAcceptance -ContractPath $ci2.contractPath -ContractSha256 $ci2.contractSha256 -DeliveryPath $delBad -NowUtc $now
Add-Result 'PATHS-outside-input-rejected' ($accPaths.mainVerdict -eq 'REJECTED') ('verdict=' + $accPaths.mainVerdict)
Add-Result 'PATHS-reason-names-outside-count' ($accPaths.reason -match 'outside=1') ('reason=' + $accPaths.reason)

$delNoFinding = Join-Path $sb2 'nofinding.json'
New-DeliveryFile -Path $delNoFinding -Object @{
  evidencePaths = @('a.md')
  findings = @(@{ severity = 'high' })
} | Out-Null
$accNoF = Invoke-R55ContractAcceptance -ContractPath $ci2.contractPath -ContractSha256 $ci2.contractSha256 -DeliveryPath $delNoFinding -NowUtc $now
Add-Result 'FINDINGS-missing-required-field-rejected' ($accNoF.mainVerdict -eq 'REJECTED') ('verdict=' + $accNoF.mainVerdict)

$delEmptyFindings = Join-Path $sb2 'emptyfindings.json'
New-DeliveryFile -Path $delEmptyFindings -Object @{ evidencePaths = @('a.md'); findings = @() } | Out-Null
$accEmpty = Invoke-R55ContractAcceptance -ContractPath $ci2.contractPath -ContractSha256 $ci2.contractSha256 -DeliveryPath $delEmptyFindings -NowUtc $now
Add-Result 'FINDINGS-min-length-enforced' ($accEmpty.mainVerdict -eq 'REJECTED') ('verdict=' + $accEmpty.mainVerdict)

# ---------------------------------------------------------------- K. 未知检查类型不得静默通过
$ci3 = New-R55TaskContract -ContractPath (Join-Path $sb2 'c3.json') -TaskId 'T-U' -RunId 'R-U' `
  -Objective 'unknown kind' -InputRoot $in2 -Checks @((New-Check 'u.kind' 'someUnsupportedKind')) -NowUtc $now
$accU = Invoke-R55ContractAcceptance -ContractPath $ci3.contractPath -ContractSha256 $ci3.contractSha256 -DeliveryPath $delOk -NowUtc $now
Add-Result 'UNKNOWN-kind-not-accepted' ($accU.mainVerdict -eq 'REJECTED') ('verdict=' + $accU.mainVerdict)

# 契约必须至少声明一项检查
$threw6 = $false
try {
  $null = New-R55TaskContract -ContractPath (Join-Path $sb2 'c4.json') -TaskId 'T-E' -RunId 'R-E' -Objective 'x' -InputRoot $in2 -Checks @() -NowUtc $now
} catch { $threw6 = $true }
Add-Result 'CONTRACT-empty-checks-rejected' $threw6 'a contract without checks would accept anything'

# ---------------------------------------------------------------- L. 单元素数组不得被解包（真实运行发现的缺陷回归）
# 真实场景：missingDeliverables 只有 1 个元素时，`if(present){@($v)}else{@()}` 会解包成裸字符串，
# .Count 在 StrictMode 下抛错。本用例锁定该缺陷不得复发。
$sbL = New-Sandbox 'singlearr'
$inL = New-InputSnapshot -Root $sbL
$ciL = New-R55TaskContract -ContractPath (Join-Path $sbL 'cL.json') -TaskId 'T-L' -RunId 'R-L' -Objective 'arr' `
  -InputRoot $inL -Checks @((New-Check 'l.arr' 'jsonArrayMinLength' @{ field = 'items'; min = 1 })) -NowUtc $now
$dSingle = Join-Path $sbL 'single.json'
New-DeliveryFile -Path $dSingle -Object @{ items = @('only-one') } | Out-Null
$accSingle = Invoke-R55ContractAcceptance -ContractPath $ciL.contractPath -ContractSha256 $ciL.contractSha256 -DeliveryPath $dSingle -NowUtc $now
Add-Result 'ARRAY-single-element-no-throw' ($accSingle.mainVerdict -eq 'ACCEPTED') ('verdict=' + $accSingle.mainVerdict + ' (single-element array must not crash .Count)')
$dEmptyArr = Join-Path $sbL 'empty.json'
New-DeliveryFile -Path $dEmptyArr -Object @{ items = @() } | Out-Null
$accEmptyArr = Invoke-R55ContractAcceptance -ContractPath $ciL.contractPath -ContractSha256 $ciL.contractSha256 -DeliveryPath $dEmptyArr -NowUtc $now
Add-Result 'ARRAY-empty-fails-minlength' ($accEmptyArr.mainVerdict -eq 'REJECTED') ('verdict=' + $accEmptyArr.mainVerdict)

Write-Summary
if ($script:failures -gt 0) { exit 1 }
exit 0
