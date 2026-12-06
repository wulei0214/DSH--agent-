#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-55 Main Orchestrator：唯一任务负责人、拆分者、派发者、验收者、归档者（TASK-02/03/04/05）。

.DESCRIPTION
  用户只提交一个任务（-TaskFile），本脚本自行完成：
    1. 读取任务定义，按 SplitDecision 决定 NO_SPLIT / SINGLE_WORKER / MULTI_AGENT；
    2. 为每个子任务生成 task contract（含输入快照哈希）并冻结 SHA256；
    3. 按阶段屏障（DependsOn）串行/并行派发只读 Worker；
    4. 用 R54.Lifecycle 观测 Worker，任一失败不导致无限等待；
    5. 从 stdout 收集结构化结果，Main 独立验收（期望值只来自契约）；
    6. 汇总冲突、写权威事件流、冻结交付包与哈希清单。

  本脚本不含任何「让 Worker 决定 verdict」的开关：inject / testMode / forceVerdict 一律不存在。
  既有 -InjectedFailure 仅用于确定性故障注入（模拟进程死亡/超时/空响应），
  它只影响 Worker 侧的派发行为，绝不直接写入 mainVerdict。

.PARAMETER TaskFile
  JSON 任务定义（见 tests/fixtures 下的样例）。

.PARAMETER RoundRoot
  RUNTIME-55 轮次根目录；证据默认落在 <RoundRoot>/evidence/main-runs/<MainRunId>/。

.PARAMETER MainRunId
  本轮 Main 运行标识；缺省按 UTC 时间戳生成。

.PARAMETER MaxParallel
  同时在跑的 Worker 上限；按当前资源与额度决定，不为了证明并行而强行放大。

.PARAMETER InjectedFailure
  确定性故障注入：none / kill / timeout / empty / nonzero。仅用于测试台。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$TaskFile,
  [Parameter(Mandatory)][string]$RoundRoot,
  [string]$MainRunId = '',
  [int]$MaxParallel = 2,
  [ValidateSet('none', 'kill', 'timeout', 'empty', 'nonzero')][string]$InjectedFailure = 'none',
  [string]$DispatcherScript = '',
  [int]$MaxWorkerAttempts = 2,
  [int]$RetryBackoffSeconds = 5,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$scriptDir = $PSScriptRoot
# 从 impl/ 上溯两级 = runtime-001/rounds，再进 RUNTIME-54/impl 复用 R54 模块。
$roundsRoot = [IO.Path]::GetFullPath((Join-Path $scriptDir '..\..'))
$r54Impl = Join-Path $roundsRoot 'RUNTIME-54\impl'

$acceptanceModule = Join-Path $scriptDir 'acceptance\R55.Acceptance.psm1'
$watchModule = Join-Path $scriptDir 'processwatch\R55.ProcessWatch.psm1'
$lifecycleModule = Join-Path $r54Impl 'lifecycle\R54.Lifecycle.psm1'
$evidenceModule = Join-Path $r54Impl 'evidence\R54.Evidence.psm1'
$dispatchScript = if ($DispatcherScript) { [IO.Path]::GetFullPath($DispatcherScript) } else { Join-Path $scriptDir 'Invoke-R55Worker.ps1' }

foreach ($m in @($acceptanceModule, $watchModule, $lifecycleModule, $evidenceModule, $dispatchScript)) {
  if (-not (Test-Path -LiteralPath $m)) { throw "required component missing: $m" }
}
Import-Module $acceptanceModule -Force
Import-Module $watchModule -Force
Import-Module $lifecycleModule -Force
Import-Module $evidenceModule -Force

if (-not $MainRunId) { $MainRunId = 'main-' + [datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ') }

$roundFull = [IO.Path]::GetFullPath($RoundRoot)
$mainRunDir = Join-Path $roundFull ('evidence\main-runs\' + $MainRunId)
New-Item -ItemType Directory -Force -Path $mainRunDir | Out-Null
$dispatchEvRoot = Join-Path $mainRunDir 'workers'
New-Item -ItemType Directory -Force -Path $dispatchEvRoot | Out-Null

$mainEventsPath = Join-Path $mainRunDir 'main-events.jsonl'
$mainStream = New-R54EventStream -Path $mainEventsPath -RunId $MainRunId -NowUtc ([datetime]::UtcNow)

function Write-MainEvent {
  param([string]$EventType, [string]$Status = '', [string]$TaskId = '', [string]$EvidencePath = '', [string]$Sha256 = '', [hashtable]$Fields = @{})
  $null = Add-R54AuthoritativeEvent -Stream $mainStream -EventType $EventType -Status $Status `
    -TaskId $TaskId -AgentId 'main' -EvidencePath $EvidencePath -Sha256 $Sha256 `
    -NowUtc ([datetime]::UtcNow) -Fields $Fields
}

# ---------------- 1. 读任务并决定拆分 ----------------
if (-not (Test-Path -LiteralPath $TaskFile)) { throw "task file missing: $TaskFile" }
$taskDef = ([System.IO.File]::ReadAllText($TaskFile,[System.Text.Encoding]::UTF8) | ConvertFrom-Json)

$taskId = if ($taskDef.PSObject.Properties['taskId']) { [string]$taskDef.taskId } else { 'TASK' }
$splitDecision = if ($taskDef.PSObject.Properties['splitDecision']) { [string]$taskDef.splitDecision } else { 'SINGLE_WORKER' }
if (@('NO_SPLIT', 'SINGLE_WORKER', 'MULTI_AGENT') -notcontains $splitDecision) {
  throw "invalid splitDecision: $splitDecision"
}
$subtasks = @()
if ($taskDef.PSObject.Properties['subtasks']) { $subtasks = @($taskDef.subtasks) }

if ($splitDecision -eq 'NO_SPLIT') {
  Write-MainEvent -EventType 'TASK_RECEIVED' -Status 'ACCEPTED' -TaskId $taskId -Fields @{
    splitDecision = 'NO_SPLIT'; objective = [string]$taskDef.objective
  }
  Write-MainEvent -EventType 'SPLIT_DECIDED' -Status 'NO_SPLIT' -TaskId $taskId -Fields @{
    reason = 'task is answered by Main directly; no worker dispatch'
  }
  $finalRecord = Complete-R54EventStream -Stream $mainStream -NowUtc ([datetime]::UtcNow)
  $summary = [ordered]@{
    schema = 'r55.main-run/1'; mainRunId = $MainRunId; taskId = $taskId
    splitDecision = 'NO_SPLIT'; dispatchedCount = 0; acceptedCount = 0; rejectedCount = 0; insufficientCount = 0
    dispatched = 0; results = @()
    mainEventsPath = $mainEventsPath; mainRunDir = $mainRunDir
    eventStreamSha256 = $finalRecord.streamSha256BeforeFinalize
  }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $mainRunDir 'main-run-summary.json') -Encoding UTF8
  Write-Output ('MAIN_RUN ' + $MainRunId + ' split=NO_SPLIT dispatched=0')
  exit 0
}

if ($subtasks.Count -eq 0) { throw 'SINGLE_WORKER / MULTI_AGENT requires at least one subtask' }

Write-MainEvent -EventType 'TASK_RECEIVED' -Status 'ACCEPTED' -TaskId $taskId -Fields @{
  splitDecision = $splitDecision; objective = [string]$taskDef.objective
  subtaskCount = $subtasks.Count; maxParallel = $MaxParallel
  injectedFailure = $InjectedFailure
}
Write-MainEvent -EventType 'SPLIT_DECIDED' -Status $splitDecision -TaskId $taskId -Fields @{
  subtasks = @($subtasks | ForEach-Object { [string]$_.id })
  structure = 'STAR: main -> workers -> main -> reviewer'
}

# ---------------- 2. 逐子任务生成契约并冻结 ----------------
$plans = New-Object System.Collections.ArrayList
foreach ($st in $subtasks) {
  $sid = [string]$st.id
  $promptText = [string]$st.prompt
  if ([string]::IsNullOrWhiteSpace($promptText)) { throw "subtask $sid has no prompt" }

  $subDir = Join-Path $mainRunDir ('tasks\' + $sid)
  New-Item -ItemType Directory -Force -Path $subDir | Out-Null
  $promptPath = Join-Path $subDir 'prompt.txt'
  [IO.File]::WriteAllText($promptPath, $promptText, (New-Object System.Text.UTF8Encoding($false)))

  $checks = @()
  if ($st.PSObject.Properties['checks']) { $checks = @($st.checks) }
  $requiredFields = @()
  if ($st.PSObject.Properties['requiredOutputFields']) { $requiredFields = @($st.requiredOutputFields | ForEach-Object { [string]$_ }) }

  $contractPath = Join-Path $subDir 'task-contract.json'
  $contractInfo = New-R55TaskContract -ContractPath $contractPath -TaskId $sid -RunId $MainRunId `
    -Objective ([string]$st.objective) -InputRoot ([string]$st.inputRoot) -Checks $checks `
    -RequiredOutputFields $requiredFields -SplitDecision $splitDecision -ParentTaskId $taskId `
    -NowUtc ([datetime]::UtcNow)

  $dependsOn = @()
  if ($st.PSObject.Properties['dependsOn']) { $dependsOn = @($st.dependsOn | ForEach-Object { [string]$_ }) }

  $null = $plans.Add([pscustomobject]@{
    id             = $sid
    objective      = [string]$st.objective
    inputRoot      = $contractInfo.contract.inputRoot
    promptPath     = $promptPath
    contractPath   = $contractInfo.contractPath
    contractSha256 = $contractInfo.contractSha256
    contractBytes  = $contractInfo.contractBytes
    checks         = $checks
    dependsOn      = $dependsOn
    subDir         = $subDir
    timeoutSeconds = if ($st.PSObject.Properties['timeoutSeconds']) { [int]$st.timeoutSeconds } else { 900 }
    noProgressSeconds = if ($st.PSObject.Properties['noProgressSeconds']) { [int]$st.noProgressSeconds } else { 300 }
    model          = if ($st.PSObject.Properties['model']) { [string]$st.model } else { 'amazee/deepseek/deepseek-v4.1-flash:free' }
  })

  Write-MainEvent -EventType 'CONTRACT_FROZEN' -Status 'FROZEN' -TaskId $sid -EvidencePath $contractPath -Sha256 $contractInfo.contractSha256 -Fields @{
    splitDecision = $splitDecision; inputRoot = $contractInfo.contract.inputRoot
    inputFileCount = $contractInfo.contract.inputFileCount
    inputManifestSha256 = $contractInfo.contract.inputManifestSha256
    checkIds = @($checks | ForEach-Object { [string]$_.id })
    dependsOn = $dependsOn; timeoutSeconds = $plans[$plans.Count - 1].timeoutSeconds
    noProgressSeconds = $plans[$plans.Count - 1].noProgressSeconds
  }
}

if ($DryRun) {
  $finalRecord = Complete-R54EventStream -Stream $mainStream -NowUtc ([datetime]::UtcNow)
  $plans | Select-Object id, contractPath, contractSha256, dependsOn | ConvertTo-Json -Depth 6 |
    Set-Content -LiteralPath (Join-Path $mainRunDir 'dry-run-plan.json') -Encoding UTF8
  Write-Output ('DRY_RUN plan tasks=' + $plans.Count)
  $plans | ForEach-Object { Write-Output ('  ' + $_.id + ' contractSha=' + $_.contractSha256 + ' depends=' + ($_.dependsOn -join ',')) }
  exit 0
}

# ---------------- 3. 按阶段屏障派发 ----------------
$results = [ordered]@{}
foreach ($p in $plans) { $results[$p.id] = $null }
$dispatchedAt = @{}
$running = New-Object System.Collections.ArrayList

# 阶段化：只有所有 dependsOn 都已完成且成功，才允许派发。
# 同一阶段内按 MaxParallel 限制并发；任一 Worker 失败只影响依赖它的后续任务，
# 不阻塞无关分支，也不会让 Main 无限等待（每个 Worker 都有自己的 deadline）。
$pending = New-Object System.Collections.ArrayList
foreach ($p in $plans) { $null = $pending.Add($p) }

$dispatchCount = 0
while ($pending.Count -gt 0 -or $running.Count -gt 0) {
  # 1) 尽量派发就绪任务
  $started = $false
  foreach ($p in @($pending)) {
    if ($running.Count -ge $MaxParallel) { break }
    $blocked = $false
    $depFailed = $false
    foreach ($d in $p.dependsOn) {
      if (-not $results.Contains($d) -or $null -eq $results[$d]) { $blocked = $true; break }
      if ($results[$d].status -ne 'COMPLETED') { $depFailed = $true; break }
    }
    if ($depFailed) {
      # 依赖失败：不派发，写明确的 SKIPPED 终态，避免 Main 空转。
      $results[$p.id] = [pscustomobject]@{
        id = $p.id; status = 'SKIPPED_DEPENDENCY_FAILED'; workerStatus = 'INCOMPLETE'
        failureReason = 'upstream dependency did not complete'; evidenceDir = ''
      }
      Write-MainEvent -EventType 'TASK_SKIPPED' -Status 'SKIPPED_DEPENDENCY_FAILED' -TaskId $p.id -Fields @{
        dependsOn = $p.dependsOn
      }
      $null = $pending.Remove($p)
      continue
    }
    if ($blocked) { continue }

    # 派发（含分类重试：只对瞬时故障重试，且有硬上限；业务失败不重试）
    $attemptIndex = 0
    $dispatchResult = $null
    $jobOut = $null
    $transientRetries = 0
    while ($attemptIndex -lt $MaxWorkerAttempts) {
      $attemptIndex++
      $dispatchArgs = @{
        TaskId            = $p.id
        InputRoot         = $p.inputRoot
        PromptPath        = $p.promptPath
        EvidenceRoot      = $dispatchEvRoot
        TimeoutSeconds    = $p.timeoutSeconds
        NoProgressSeconds = $p.noProgressSeconds
        Model             = $p.model
      }
      Write-MainEvent -EventType 'WORKER_DISPATCH_REQUESTED' -Status 'DISPATCHING' -TaskId $p.id -Fields @{
        attemptIndex = $attemptIndex; contractSha256 = $p.contractSha256
        model = $p.model; timeoutSeconds = $p.timeoutSeconds
        retryOfTransient = ($attemptIndex -gt 1)
      }

      $dispatchCount++
      $dispatchStartedUtc = [datetime]::UtcNow
      $job = Start-Job -ScriptBlock {
        param($script, $args54)
        $out = & $script @args54 2>&1
        [pscustomobject]@{ exitCode = $LASTEXITCODE; output = @($out | ForEach-Object { [string]$_ }) }
      } -ArgumentList $dispatchScript, $dispatchArgs

      $null = $running.Add([pscustomobject]@{
        plan = $p; job = $job; startedUtc = $dispatchStartedUtc
        deadlineUtc = $dispatchStartedUtc.AddSeconds($p.timeoutSeconds + 120)
        attemptIndex = $attemptIndex
      })
      $null = $pending.Remove($p)
      $started = $true
      break
    }
  }

  if ($running.Count -eq 0 -and $pending.Count -gt 0 -and -not $started) {
    # 无进展守卫：避免依赖成环或逻辑缺陷导致死循环。
    foreach ($p in @($pending)) {
      $results[$p.id] = [pscustomobject]@{
        id = $p.id; status = 'SKIPPED_DEADLOCK_GUARD'; workerStatus = 'INCOMPLETE'
        failureReason = 'no dispatchable task and no running worker (dependency cycle?)'; evidenceDir = ''
      }
      Write-MainEvent -EventType 'TASK_SKIPPED' -Status 'SKIPPED_DEADLOCK_GUARD' -TaskId $p.id -Fields @{}
      $null = $pending.Remove($p)
    }
    break
  }

  # 2) 收割已完成的派发
  foreach ($r in @($running)) {
    $done = $false
    try { $done = ($r.job.State -in @('Completed', 'Failed', 'Stopped')) } catch { $done = $true }
    # Main 侧总 deadline：派发进程本身卡死时，Main 也不能无限等。
    if (-not $done -and [datetime]::UtcNow -gt $r.deadlineUtc) {
      try { Stop-Job -Job $r.job -ErrorAction SilentlyContinue } catch { }
      Write-MainEvent -EventType 'DISPATCH_DEADLINE_EXCEEDED' -Status 'TIMED_OUT' -TaskId $r.plan.id -Fields @{
        deadlineUtc = $r.deadlineUtc.ToString('o')
      }
      $done = $true
    }
    if (-not $done) { continue }

    $jobOut = $null
    try { $jobOut = Receive-Job -Job $r.job -ErrorAction SilentlyContinue } catch { $jobOut = $null }
    try { Remove-Job -Job $r.job -Force -ErrorAction SilentlyContinue } catch { }
    $null = $running.Remove($r)

    # 读取派发产出的权威结果文件（不采信 job 的 stdout 文本）。
    $taskEvRoot = Join-Path (Join-Path $dispatchEvRoot $r.plan.id) ''
    $attemptDirs = @()
    if (Test-Path -LiteralPath $taskEvRoot) {
      $attemptDirs = @(Get-ChildItem -LiteralPath $taskEvRoot -Directory -Filter 'attempt-*' | Sort-Object Name)
    }
    $dispatchResult = $null
    if ($attemptDirs.Count -gt 0) {
      $last = $attemptDirs[$attemptDirs.Count - 1].FullName
      $candidate = Join-Path $last 'dispatch-result.json'
      if (Test-Path -LiteralPath $candidate) {
        try { $dispatchResult = ([System.IO.File]::ReadAllText($candidate,[System.Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { $dispatchResult = $null }
      }
    }

    if ($null -eq $dispatchResult) {
      $results[$r.plan.id] = [pscustomobject]@{
        id = $r.plan.id; status = 'DISPATCH_FAILED'; workerStatus = 'INCOMPLETE'
        failureReason = 'no dispatch-result.json produced'; evidenceDir = $taskEvRoot
      }
      Write-MainEvent -EventType 'TASK_DISPATCH_FAILED' -Status 'DISPATCH_FAILED' -TaskId $r.plan.id -Fields @{
        jobOutput = @($jobOut | Select-Object -First 20)
      }
      continue
    }

    Write-MainEvent -EventType 'WORKER_TERMINAL_OBSERVED' -Status ([string]$dispatchResult.status) -TaskId $r.plan.id `
      -EvidencePath $dispatchResult.stdoutPath -Fields @{
      workerStatus = $dispatchResult.workerStatus; lifecycleStatus = $dispatchResult.lifecycleStatus
      processId = $dispatchResult.processId; exitCode = $dispatchResult.exitCode
      timedOut = $dispatchResult.timedOut; stalled = $dispatchResult.stalled
      finalFramePresent = $dispatchResult.finalFramePresent; frames = $dispatchResult.frames
      deniedCount = $dispatchResult.deniedCount; elapsedSeconds = $dispatchResult.elapsedSeconds
      failureReason = $dispatchResult.failureReason
    }

    # ---------------- 3b. 瞬时故障分类重试（有硬上限） ----------------
    # 真实 429/503 不是业务逻辑失败。只对瞬时类别重试，且总尝试次数封顶。
    if ([string]$dispatchResult.status -ne 'COMPLETED' -and $r.attemptIndex -lt $MaxWorkerAttempts) {
      $fx = Get-R55TransientFailureCategory -StdoutJsonlPath ([string]$dispatchResult.stdoutPath) `
        -StderrPath ([string]$dispatchResult.stderrPath) -ExitCode ([int]$dispatchResult.exitCode)
      if ($fx.retryable) {
        $transientRetries++
        Write-MainEvent -EventType 'WORKER_RETRY_SCHEDULED' -Status 'RETRYING' -TaskId $r.plan.id -Fields @{
          errorCategory = $fx.category; attemptUsed = $r.attemptIndex; maxAttempts = $MaxWorkerAttempts
          backoffSeconds = $RetryBackoffSeconds; detail = $fx.detail
        }
        # 回到 pending 前等退避；重新派发会创建新的 attempt-N 目录，之前证据不被覆盖。
        if ($RetryBackoffSeconds -gt 0) { Start-Sleep -Seconds $RetryBackoffSeconds }
        $null = $pending.Add($r.plan)
        continue
      }
      Write-MainEvent -EventType 'WORKER_RETRY_DECLINED' -Status 'NOT_RETRYABLE' -TaskId $r.plan.id -Fields @{
        errorCategory = $fx.category; attemptUsed = $r.attemptIndex; detail = $fx.detail
        reason = 'category is not transient: retrying would repeat a business failure'
      }
    } elseif ([string]$dispatchResult.status -ne 'COMPLETED' -and $r.attemptIndex -ge $MaxWorkerAttempts) {
      Write-MainEvent -EventType 'WORKER_RETRY_EXHAUSTED' -Status 'EXHAUSTED' -TaskId $r.plan.id -Fields @{
        attemptUsed = $r.attemptIndex; maxAttempts = $MaxWorkerAttempts
      }
    }

    # ---------------- 4. Main 独立验收 ----------------
    $acceptance = $null
    $acceptancePath = Join-Path $r.plan.subDir 'main-acceptance.json'
    $verdict = 'INSUFFICIENT_EVIDENCE'
    $rejectReason = ''

    if ([string]$dispatchResult.status -ne 'COMPLETED') {
      # 非正常完成：没有可验收的交付物。此处不得判 ACCEPTED。
      $rejectReason = ('worker terminal status ' + [string]$dispatchResult.status + ' (' + [string]$dispatchResult.failureReason + ')')
      Write-MainEvent -EventType 'MAIN_ACCEPTANCE_SKIPPED' -Status 'INSUFFICIENT_EVIDENCE' -TaskId $r.plan.id -Fields @{
        reason = $rejectReason
      }
    } elseif (-not [bool]$dispatchResult.deliveryWritten) {
      $rejectReason = 'worker produced no parsable structured delivery'
      Write-MainEvent -EventType 'MAIN_ACCEPTANCE_SKIPPED' -Status 'INSUFFICIENT_EVIDENCE' -TaskId $r.plan.id -Fields @{
        reason = $rejectReason
      }
    } else {
      try {
        $acceptance = Invoke-R55ContractAcceptance -ContractPath $r.plan.contractPath `
          -ContractSha256 $r.plan.contractSha256 -DeliveryPath ([string]$dispatchResult.deliveryPath) `
          -NowUtc ([datetime]::UtcNow)
        $verdict = [string]$acceptance.mainVerdict
        if ($verdict -ne 'ACCEPTED') { $rejectReason = [string]$acceptance.reason }
        $acceptance | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $acceptancePath -Encoding UTF8
      } catch {
        $verdict = 'INSUFFICIENT_EVIDENCE'
        $rejectReason = 'acceptance could not be performed: ' + $_.Exception.Message
      }
      Write-MainEvent -EventType 'MAIN_VERDICT' -Status $verdict -TaskId $r.plan.id -EvidencePath $acceptancePath -Fields @{
        checkCount = if ($acceptance) { $acceptance.checkCount } else { 0 }
        failedCount = if ($acceptance) { $acceptance.failedCount } else { 0 }
        reason = $rejectReason
        contractSha256 = $r.plan.contractSha256
        workerStatus = [string]$dispatchResult.workerStatus
      }
    }

    $integration = if ($verdict -eq 'ACCEPTED') { 'MERGED' } else { 'NOT_MERGED' }

    $results[$r.plan.id] = [pscustomobject]@{
      id              = $r.plan.id
      status          = [string]$dispatchResult.status
      workerStatus    = [string]$dispatchResult.workerStatus
      mainVerdict     = $verdict
      integrationStatus = $integration
      rejectReason    = $rejectReason
      evidenceDir     = [string]$dispatchResult.evidenceDir
      stdoutPath      = [string]$dispatchResult.stdoutPath
      deliveryPath    = [string]$dispatchResult.deliveryPath
      contractPath    = $r.plan.contractPath
      contractSha256  = $r.plan.contractSha256
      acceptancePath  = $acceptancePath
      deniedCount     = [int]$dispatchResult.deniedCount
      frames          = [int]$dispatchResult.frames
      processId       = [int]$dispatchResult.processId
      elapsedSeconds  = $dispatchResult.elapsedSeconds
      timedOut        = [bool]$dispatchResult.timedOut
      stalled         = [bool]$dispatchResult.stalled
      objective       = $r.plan.objective
      checks          = $acceptance
    }
  }

  if ($running.Count -gt 0) { Start-Sleep -Milliseconds 500 }
}

# ---------------- 5. 汇总与冲突处理 ----------------
$accepted = @($results.Values | Where-Object { $_ -and $_.mainVerdict -eq 'ACCEPTED' })
$rejected = @($results.Values | Where-Object { $_ -and $_.mainVerdict -eq 'REJECTED' })
$insufficient = @($results.Values | Where-Object { $_ -and $_.mainVerdict -eq 'INSUFFICIENT_EVIDENCE' })

Write-MainEvent -EventType 'MAIN_INTEGRATION' -Status $(if ($rejected.Count -eq 0 -and $insufficient.Count -eq 0) { 'MERGED' } else { 'PARTIAL' }) -TaskId $taskId -Fields @{
  acceptedCount = $accepted.Count; rejectedCount = $rejected.Count
  insufficientCount = $insufficient.Count; dispatchedCount = $dispatchCount
}

$finalRecord = Complete-R54EventStream -Stream $mainStream -NowUtc ([datetime]::UtcNow)

$summaryObj = [ordered]@{
  schema            = 'r55.main-run/1'
  mainRunId         = $MainRunId
  taskId            = $taskId
  splitDecision     = $splitDecision
  objective         = [string]$taskDef.objective
  maxParallel       = $MaxParallel
  injectedFailure   = $InjectedFailure
  dispatchedCount   = $dispatchCount
  acceptedCount     = $accepted.Count
  rejectedCount     = $rejected.Count
  insufficientCount = $insufficient.Count
  mainRunDir        = $mainRunDir
  mainEventsPath    = $mainEventsPath
  eventStreamSha256 = $finalRecord.streamSha256BeforeFinalize
  eventCount        = $finalRecord.eventCount
  completedUtc      = [datetime]::UtcNow.ToString('o')
  results           = @($results.Values | Where-Object { $_ } | ForEach-Object {
    [ordered]@{
      id = $_.id; status = $_.status; workerStatus = $_.workerStatus
      mainVerdict = $_.mainVerdict; integrationStatus = $_.integrationStatus
      rejectReason = $_.rejectReason; evidenceDir = $_.evidenceDir
      stdoutPath = $_.stdoutPath; deliveryPath = $_.deliveryPath
      contractPath = $_.contractPath; contractSha256 = $_.contractSha256
      acceptancePath = $_.acceptancePath; deniedCount = $_.deniedCount
      frames = $_.frames; processId = $_.processId; elapsedSeconds = $_.elapsedSeconds
      timedOut = $_.timedOut; stalled = $_.stalled; objective = $_.objective
    }
  })
}
$summaryObj | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $mainRunDir 'main-run-summary.json') -Encoding UTF8

Write-Output ('MAIN_RUN ' + $MainRunId + ' split=' + $splitDecision + ' dispatched=' + $dispatchCount + ' accepted=' + $accepted.Count + ' rejected=' + $rejected.Count + ' insufficient=' + $insufficient.Count)
foreach ($r in $results.Values) {
  if (-not $r) { continue }
  Write-Output ('  ' + $r.id + ' status=' + $r.status + ' worker=' + $r.workerStatus + ' verdict=' + $r.mainVerdict + ' integration=' + $r.integrationStatus)
}

# 只有在「全部子任务都被 Main 验收通过」时才返回 0；否则返回非零供上层判断。
if ($rejected.Count -eq 0 -and $insufficient.Count -eq 0 -and $accepted.Count -gt 0) { exit 0 }
exit 3
