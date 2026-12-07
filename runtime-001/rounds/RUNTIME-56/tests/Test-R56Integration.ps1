#requires -Version 5.1
<#
  R56 编排器确定性集成测试（零模型调用）。

  目的：不依赖真实模型与网络，验证 Invoke-R56Main.ps1 的编排行为本身：
    * 单任务正常完成 -> Main 独立验收 -> PASS
    * 交付不满足契约 -> REJECTED -> 整体非 PASS
    * 依赖失败 -> SKIPPED 且阻断 PASS（R56-D-02 回归）
    * 瞬时故障 -> 有界重试 -> 用尽后落 SKIPPED_ATTEMPTS_EXHAUSTED（R56-D-01 回归）
    * 依赖声明不存在 -> 冻结阶段即拒绝（不允许静默放过）
    * 同一子任务被派发次数不超过 MaxWorkerAttempts

  用 -DispatcherScript 指向一个假派发器：它不启真实模型，只按剧本产出
  dispatch-result.json，从而让编排逻辑可被确定性观测。
#>
[CmdletBinding()]
param(
  [string]$RoundRoot,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $RoundRoot) { $RoundRoot = [IO.Path]::GetFullPath((Join-Path $scriptRoot '..')) }
if (-not $OutDir) { $OutDir = Join-Path $RoundRoot 'evidence\rc-integration' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$u8 = New-Object System.Text.UTF8Encoding($false)
$main = Join-Path $RoundRoot 'impl\Invoke-R56Main.ps1'
if (-not (Test-Path -LiteralPath $main)) { throw "missing R56Main: $main" }

$results = New-Object System.Collections.ArrayList
$script:failures = 0
function Add-Case {
  param([string]$Id, [bool]$Pass, [string]$Detail)
  $null = $results.Add([ordered]@{ id = $Id; pass = $Pass; detail = $Detail; atUtc = (Get-Date).ToUniversalTime().ToString('o') })
  if (-not $Pass) { $script:failures++ }
  Write-Output (('{0} {1} :: {2}' -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Id, $Detail))
}

$work = Join-Path $OutDir 'work'
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
New-Item -ItemType Directory -Force -Path $work | Out-Null

# 被测 workRoot 必须是个 git 工作树（契约与变更采集都依赖它）。
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
  $null = & git -C $work init -q 2>&1
  $null = & git -C $work config user.email 'r56@test.local' 2>&1
  $null = & git -C $work config user.name 'r56-test' 2>&1
} finally { $ErrorActionPreference = $prevEap }
[IO.File]::WriteAllText((Join-Path $work 'seed.txt'), "seed`n", $u8)
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
  $null = & git -C $work add -A 2>&1
  $null = & git -C $work commit -q -m 'seed' 2>&1
} finally { $ErrorActionPreference = $prevEap }

# ---------------- 假派发器 ----------------
# 剧本由 scenario.json 控制（放在 -ScenarioDir 下）。每次被调用都累加 calls-<TaskId>.txt。
$fake = Join-Path $OutDir 'fake-dispatch.ps1'
$fakeSrc = @'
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
'@
# 必须带 BOM：假派发器正文含中文注释。PowerShell 5.1 对无 BOM 文件按 GBK 解析，
# 中文注释会吞掉换行并把下一条语句并进注释，导致变量未赋值/对象字段变 null
# （本轮实测：outOfScopePaths 被写成 null 而非 []，误触发 REJECTED）。
[IO.File]::WriteAllText($fake, $fakeSrc, (New-Object Text.UTF8Encoding($true)))

function New-TaskFile {
  param([string]$Path, $Obj)
  $Obj | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $Path -Encoding UTF8
}

function New-Subtask {
  param([string]$Id, [string]$Mode, $Deliver, [string[]]$DependsOn = @(), [string[]]$Scope = @('out/*'))
  $st = [ordered]@{
    id = $Id
    objective = ("subtask {0}" -f $Id)
    prompt = ("do {0}" -f $Id)
    writeScope = @($Scope)
    checks = @(@{ id = 'status-ok'; kind = 'jsonFieldEquals'; field = 'status'; value = 'COMPLETE' })
    requiredOutputFields = @('status')
    timeoutSeconds = 60
    noProgressSeconds = 60
  }
  if ($DependsOn.Count -gt 0) { $st['dependsOn'] = @($DependsOn) }
  return $st
}

$scenario = [ordered]@{}
function Set-Scenario([string]$TaskId, [string]$Mode, $Deliver, [string[]]$OutOfScope = @()) {
  $entry = [ordered]@{ mode = $Mode; deliver = $Deliver }
  if ($OutOfScope.Count -gt 0) { $entry["outOfScope"] = @($OutOfScope) }
  $scenario[$TaskId] = $entry
}

function Invoke-MainRun {
  param([string]$TaskFile, [string]$RunId, [int]$MaxAttempts = 3)
  $round = Join-Path $OutDir ('round-' + $RunId)
  New-Item -ItemType Directory -Force -Path $round | Out-Null
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $out = & $main -TaskFile $TaskFile -RoundRoot $round -MainRunId $RunId `
      -MaxParallel 2 -MaxWorkerAttempts $MaxAttempts -RetryBackoffSeconds 0 `
      -DispatcherScript $fake -EvidenceRoot (Join-Path $round 'evidence') 2>&1
    $code = $LASTEXITCODE
  } finally { $ErrorActionPreference = $prev }
  $sum = Join-Path $round ('evidence\main-runs\' + $RunId + '\main-run-summary.json')
  $obj = $null
  if (Test-Path -LiteralPath $sum) { $obj = ([IO.File]::ReadAllText($sum, [Text.Encoding]::UTF8) | ConvertFrom-Json) }
  return [pscustomobject]@{ exitCode = $code; output = @($out | ForEach-Object { [string]$_ }); summary = $obj; round = $round }
}

function Get-Calls([string]$TaskId) {
  $f = Join-Path $OutDir ('calls-' + $TaskId + '.txt')
  if (Test-Path -LiteralPath $f) { return [int](Get-Content -LiteralPath $f -Raw) }
  return 0
}

try {
  # ============ I-01 单任务成功 -> PASS ============
  $scenario.Clear()
  Set-Scenario 'a' 'ok' ([ordered]@{ status = 'COMPLETE' })
  $scenario | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $OutDir 'scenario.json') -Encoding UTF8
  Remove-Item (Join-Path $OutDir 'calls-a.txt') -Force -ErrorAction SilentlyContinue
  $t1 = Join-Path $OutDir 'task-i01.json'
  New-TaskFile $t1 ([ordered]@{
    taskId = 'I01'; objective = 'single ok'; splitDecision = 'SINGLE_WORKER'; workRoot = $work
    subtasks = @(New-Subtask -Id 'a' -Mode 'ok' -Deliver ([ordered]@{ status = 'COMPLETE' }))
  })
  $r1 = Invoke-MainRun -TaskFile $t1 -RunId 'i01'
  Add-Case 'I01-single-ok-passes' ($r1.exitCode -eq 0 -and $r1.summary -and $r1.summary.overall -eq 'PASS' -and [int]$r1.summary.dispatchedCount -eq 1) `
    ("exit={0} overall={1} dispatched={2}" -f $r1.exitCode, $(if ($r1.summary) { $r1.summary.overall } else { 'n/a' }), $(if ($r1.summary) { $r1.summary.dispatchedCount } else { 'n/a' }))
  Add-Case 'I01-single-ok-accepted-and-merged' ($r1.summary -and @($r1.summary.results)[0].mainVerdict -eq 'ACCEPTED' -and @($r1.summary.results)[0].integrationStatus -eq 'MERGED') `
    ("verdict={0} integration={1}" -f $(if ($r1.summary) { @($r1.summary.results)[0].mainVerdict }), $(if ($r1.summary) { @($r1.summary.results)[0].integrationStatus }))

  # ============ I-02 契约不符 -> REJECTED ============
  $scenario.Clear()
  Set-Scenario 'b' 'ok' ([ordered]@{ status = 'WRONG' })
  $scenario | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $OutDir 'scenario.json') -Encoding UTF8
  Remove-Item (Join-Path $OutDir 'calls-b.txt') -Force -ErrorAction SilentlyContinue
  $t2 = Join-Path $OutDir 'task-i02.json'
  New-TaskFile $t2 ([ordered]@{
    taskId = 'I02'; objective = 'contract mismatch'; splitDecision = 'SINGLE_WORKER'; workRoot = $work
    subtasks = @(New-Subtask -Id 'b' -Mode 'ok' -Deliver ([ordered]@{ status = 'WRONG' }))
  })
  $r2 = Invoke-MainRun -TaskFile $t2 -RunId 'i02'
  Add-Case 'I02-contract-mismatch-rejected' ($r2.exitCode -ne 0 -and $r2.summary -and $r2.summary.overall -eq 'FAIL' -and @($r2.summary.results)[0].mainVerdict -eq 'REJECTED') `
    ("exit={0} overall={1} verdict={2}" -f $r2.exitCode, $(if ($r2.summary) { $r2.summary.overall }), $(if ($r2.summary) { @($r2.summary.results)[0].mainVerdict }))
  Add-Case 'I02-rejected-not-merged' ($r2.summary -and @($r2.summary.results)[0].integrationStatus -eq 'NOT_MERGED') `
    ("integration={0}" -f $(if ($r2.summary) { @($r2.summary.results)[0].integrationStatus }))

  # ============ I-03 依赖失败 -> SKIPPED 阻断 PASS（D-02 回归） ============
  $scenario.Clear()
  Set-Scenario 'p' 'fail' $null
  Set-Scenario 'q' 'ok' ([ordered]@{ status = 'COMPLETE' })
  $scenario | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $OutDir 'scenario.json') -Encoding UTF8
  Remove-Item (Join-Path $OutDir 'calls-p.txt'),(Join-Path $OutDir 'calls-q.txt') -Force -ErrorAction SilentlyContinue
  $t3 = Join-Path $OutDir 'task-i03.json'
  New-TaskFile $t3 ([ordered]@{
    taskId = 'I03'; objective = 'dependency failure'; splitDecision = 'MULTI_AGENT'; workRoot = $work
    subtasks = @(
      (New-Subtask -Id 'p' -Mode 'fail' -Deliver $null),
      (New-Subtask -Id 'q' -Mode 'ok' -Deliver ([ordered]@{ status = 'COMPLETE' }) -DependsOn @('p'))
    )
  })
  $r3 = Invoke-MainRun -TaskFile $t3 -RunId 'i03'
  $qRec = $null
  if ($r3.summary) { $qRec = @($r3.summary.results | Where-Object { $_.id -eq 'q' })[0] }
  Add-Case 'I03-dependency-skip-not-pass' ($r3.exitCode -ne 0 -and $r3.summary -and $r3.summary.overall -ne 'PASS') `
    ("exit={0} overall={1} (must not be PASS: dependent q was skipped)" -f $r3.exitCode, $(if ($r3.summary) { $r3.summary.overall }))
  Add-Case 'I03-skipped-task-recorded' ($null -ne $qRec -and ([string]$qRec.status) -like 'SKIPPED*') `
    ("q status={0}" -f $(if ($qRec) { $qRec.status } else { '<missing>' }))
  Add-Case 'I03-skipped-blocks-pass' ($r3.summary -and [int]$r3.summary.counts.skipped -ge 1) `
    ("skippedCount={0}" -f $(if ($r3.summary) { $r3.summary.counts.skipped }))
  Add-Case 'I03-skipped-not-called' ((Get-Calls 'q') -eq 0) ("q dispatcher calls={0} (must be 0: dependency failed)" -f (Get-Calls 'q'))

  # ============ I-04 瞬时故障有界重试后耗尽（D-01 回归） ============
  $scenario.Clear()
  Set-Scenario 't' 'transient' $null
  $scenario | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $OutDir 'scenario.json') -Encoding UTF8
  Remove-Item (Join-Path $OutDir 'calls-t.txt') -Force -ErrorAction SilentlyContinue
  $t4 = Join-Path $OutDir 'task-i04.json'
  New-TaskFile $t4 ([ordered]@{
    taskId = 'I04'; objective = 'transient exhaust'; splitDecision = 'SINGLE_WORKER'; workRoot = $work
    subtasks = @(New-Subtask -Id 't' -Mode 'transient' -Deliver $null)
  })
  $r4 = Invoke-MainRun -TaskFile $t4 -RunId 'i04' -MaxAttempts 2
  $tCalls = Get-Calls 't'
# 必须"真实发生过重试"才算验证了有界重试：0 次或 1 次派发都不能证明"上限生效"，
  # 只能证明没派发或没重试（Reviewer F-08）。
  Add-Case 'I04-retry-actually-happened' ($tCalls -eq 2) ("MaxWorkerAttempts=2 actual dispatch calls={0} (expect exactly 2: first + one retry)" -f $tCalls)
  Add-Case 'I04-retry-bounded-by-cap' ($tCalls -le 2) ("MaxWorkerAttempts=2 actual dispatch calls={0} (must be <=2)" -f $tCalls)
  $tRec = $null
  if ($r4.summary) { $tRec = @($r4.summary.results | Where-Object { $_.id -eq 't' })[0] }
  Add-Case 'I04-exhausted-recorded' ($null -ne $tRec) ("record status={0} verdict={1}" -f $(if ($tRec) { $tRec.status } else { '<missing>' }), $(if ($tRec) { $tRec.mainVerdict } else { '<missing>' }))
  Add-Case 'I04-exhausted-not-pass' ($r4.exitCode -ne 0 -and $r4.summary -and $r4.summary.overall -ne 'PASS') `
    ("exit={0} overall={1}" -f $r4.exitCode, $(if ($r4.summary) { $r4.summary.overall }))

  # ============ I-05 依赖声明不存在 -> 冻结阶段拒绝 ============
  $scenario.Clear()
  Set-Scenario 'x' 'ok' ([ordered]@{ status = 'COMPLETE' })
  $scenario | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $OutDir 'scenario.json') -Encoding UTF8
  $t5 = Join-Path $OutDir 'task-i05.json'
  New-TaskFile $t5 ([ordered]@{
    taskId = 'I05'; objective = 'unknown dependency'; splitDecision = 'MULTI_AGENT'; workRoot = $work
    subtasks = @( (New-Subtask -Id 'x' -Mode 'ok' -Deliver ([ordered]@{ status = 'COMPLETE' }) -DependsOn @('ghost')) )
  })
  $threw = $false
  try { $null = Invoke-MainRun -TaskFile $t5 -RunId 'i05' } catch { $threw = $true }
  # 编排器用 throw 表达「依赖声明非法」；这里接受 throw 或 非零退出且无成功汇总。
  $r5 = $null
  if (-not $threw) { $r5 = Invoke-MainRun -TaskFile $t5 -RunId 'i05b' }
  $rejectedUnknown = $threw -or ($r5 -and $r5.exitCode -ne 0 -and -not ($r5.summary -and $r5.summary.overall -eq 'PASS'))
  Add-Case 'I05-unknown-dependency-refused' ([bool]$rejectedUnknown) ("threw={0} exit={1}" -f $threw, $(if ($r5) { $r5.exitCode } else { 'n/a' }))

  # ============ I-06 越界写入 -> REJECTED（真实驱动，不是字段存在性） ============
  # 剧本声明 outOfScope，假派发器把它写进 dispatch-result.outOfScopePaths，
  # 从而真实走到编排器的「越界 -> REJECTED」分支（Reviewer F-08 指出的空转断言修正）。
  $scenario.Clear()
  Set-Scenario 'o' 'ok' ([ordered]@{ status = 'COMPLETE' }) -OutOfScope @('outside/escaped.txt')
  $scenario | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $OutDir 'scenario.json') -Encoding UTF8
  Remove-Item (Join-Path $OutDir 'calls-o.txt') -Force -ErrorAction SilentlyContinue
  $t6 = Join-Path $OutDir 'task-i06.json'
  New-TaskFile $t6 ([ordered]@{
    taskId = 'I06'; objective = 'out of scope write'; splitDecision = 'SINGLE_WORKER'; workRoot = $work
    subtasks = @(New-Subtask -Id 'o' -Mode 'ok' -Deliver ([ordered]@{ status = 'COMPLETE' }))
  })
  $r6 = Invoke-MainRun -TaskFile $t6 -RunId 'i06'
  $o6 = $null
  if ($r6.summary) { $o6 = @($r6.summary.results | Where-Object { $_.id -eq 'o' })[0] }
  Add-Case 'I06-outofscope-rejected' ($null -ne $o6 -and $o6.mainVerdict -eq 'REJECTED') `
    ("verdict={0} expect REJECTED" -f $(if ($o6) { $o6.mainVerdict } else { '<missing>' }))
  Add-Case 'I06-outofscope-not-merged' ($null -ne $o6 -and $o6.integrationStatus -eq 'NOT_MERGED') `
    ("integration={0} expect NOT_MERGED" -f $(if ($o6) { $o6.integrationStatus } else { '<missing>' }))
  Add-Case 'I06-outofscope-blocks-pass' ($r6.exitCode -ne 0 -and $r6.summary -and $r6.summary.overall -ne 'PASS') `
    ("exit={0} overall={1} expect not PASS" -f $r6.exitCode, $(if ($r6.summary) { $r6.summary.overall }))
}
finally {
  Remove-Item Env:\R56_SCENARIO_DIR -ErrorAction SilentlyContinue
}

$total = $results.Count
$failures = $script:failures
$summaryLine = 'R56-INTEGRATION-SUMMARY failures={0} total={1}' -f $failures, $total
$payload = [ordered]@{
  schema = 'r56.integration-test-output/1'; ranAtUtc = (Get-Date).ToUniversalTime().ToString('o')
  failures = $failures; total = $total; summary = $summaryLine; results = @($results)
}
$jsonPath = Join-Path $OutDir 'test-output.json'
[IO.File]::WriteAllText($jsonPath, ($payload | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding($false)))
Write-Output $summaryLine
Write-Output ('RESULT-JSON ' + $jsonPath)
if ($failures -gt 0) { exit 1 } else { exit 0 }