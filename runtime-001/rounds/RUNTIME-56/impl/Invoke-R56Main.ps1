#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-56 Main 编排器（真实开发闭环的 Main 侧）。

.DESCRIPTION
  相对 R55 的 Invoke-R55Main.ps1，本编排器修掉两个**在 R56 实测中被证实**的缺陷：

  D-01 重试计数被循环重置
       R55 在 foreach ($p in $pending) 内写 $attemptIndex = 0，
       子任务回到 pending 后下一轮又从 0 开始，MaxWorkerAttempts 形同虚设。
       本实现把计数交给 R56.Retry 的**持久化台账**，跨轮次、跨进程累计。
       派发前先用 Test-R56RetryAllowed 做准入，用尽即拒绝，不靠循环变量兜底。

  D-02 未完成子任务不计入判定
       R55 的 SKIPPED_*/DISPATCH_FAILED 结果对象没有 mainVerdict，
       聚合时被漏掉，存在未完成任务仍可算出「零失败」。
       本实现所有终态都经 New-R56TerminalRecord 落成三态记录，
       再由 Get-R56RunOutcome 统一聚合，SKIPPED 一律阻断 PASS。
       而且「整体成功」还额外要求 exit 语义一致：有阻断项时退出码非 0。

  同时保持 R55 的正确约束：
    * 期望值只来自 Main 冻结的契约（复用 R55.Acceptance，不接受调用方覆写）；
    * 阶段屏障（dependsOn）串行/并行，依赖失败即 SKIPPED 并落终态；
    * Main 必须独立验收，不能把 Worker 自报当结论；
    * 每个 Worker 有自己的 deadline，Main 绝不做无界等待。

.PARAMETER TaskFile
  任务定义 JSON。

.PARAMETER RoundRoot
  R56 轮次根。

.PARAMETER MainRunId
  运行标识，缺省按 UTC 生成。

.PARAMETER MaxParallel
  同时运行的 Worker 上限。

.PARAMETER MaxWorkerAttempts
  单个子任务**总派发次数上限**（跨轮次由台账强制）。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$TaskFile,
  [Parameter(Mandatory)][string]$RoundRoot,
  [string]$MainRunId = '',
  [int]$MaxParallel = 2,
  [int]$MaxWorkerAttempts = 3,
  [int]$RetryBackoffSeconds = 5,
  [int]$MaxDependencyRounds = 50,
  [string]$DispatcherScript = '',
  [string]$EvidenceRoot = '',
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$scriptDir = $PSScriptRoot
$roundsRoot = [IO.Path]::GetFullPath((Join-Path $scriptDir '..\..'))
$r54Impl = Join-Path $roundsRoot 'RUNTIME-54\impl'
$r55Impl = Join-Path $roundsRoot 'RUNTIME-55\impl'

$modules = @{
  workspace  = Join-Path $scriptDir 'workspace\R56.Workspace.psm1'
  retry      = Join-Path $scriptDir 'retry\R56.Retry.psm1'
  acceptance = Join-Path $r55Impl 'acceptance\R55.Acceptance.psm1'
  evidence   = Join-Path $r54Impl 'evidence\R54.Evidence.psm1'
}
foreach ($k in $modules.Keys) {
  if (-not (Test-Path -LiteralPath $modules[$k])) { throw ("required module missing ({0}): {1}" -f $k, $modules[$k]) }
}
Import-Module $modules.retry -Force
Import-Module $modules.workspace -Force
Import-Module $modules.acceptance -Force
Import-Module $modules.evidence -Force

$dispatcher = if ($DispatcherScript) { [IO.Path]::GetFullPath($DispatcherScript) } else { Join-Path $scriptDir 'Invoke-R56Worker.ps1' }
if (-not (Test-Path -LiteralPath $dispatcher)) { throw "dispatcher missing: $dispatcher" }

$u8 = New-Object System.Text.UTF8Encoding($false)
if (-not $MainRunId) { $MainRunId = 'main-' + [datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ') }

$roundFull = [IO.Path]::GetFullPath($RoundRoot)
$evRoot = if ($EvidenceRoot) { [IO.Path]::GetFullPath($EvidenceRoot) } else { Join-Path $roundFull 'evidence' }
$mainRunDir = Join-Path $evRoot ('main-runs\' + $MainRunId)
New-Item -ItemType Directory -Force -Path $mainRunDir | Out-Null
$workerEvRoot = Join-Path $mainRunDir 'workers'
New-Item -ItemType Directory -Force -Path $workerEvRoot | Out-Null
$ledgerPath = Join-Path $mainRunDir 'attempt-ledger.json'

$mainEventsPath = Join-Path $mainRunDir 'main-events.jsonl'
$mainStream = New-R54EventStream -Path $mainEventsPath -RunId $MainRunId -NowUtc ([datetime]::UtcNow)

function Write-MainEvent {
  param([string]$EventType, [string]$Status = '', [string]$TaskId = '', [string]$EvidencePath = '', [string]$Sha256 = '', [hashtable]$Fields = @{})
  $null = Add-R54AuthoritativeEvent -Stream $mainStream -EventType $EventType -Status $Status `
    -TaskId $TaskId -AgentId 'main' -EvidencePath $EvidencePath -Sha256 $Sha256 `
    -NowUtc ([datetime]::UtcNow) -Fields $Fields
}

# ---------------- 1. 读任务、定拆分 ----------------
if (-not (Test-Path -LiteralPath $TaskFile)) { throw "task file missing: $TaskFile" }
$taskDef = ([IO.File]::ReadAllText($TaskFile, [Text.Encoding]::UTF8) | ConvertFrom-Json)

$taskId = if ($taskDef.PSObject.Properties['taskId']) { [string]$taskDef.taskId } else { 'TASK' }
$splitDecision = if ($taskDef.PSObject.Properties['splitDecision']) { [string]$taskDef.splitDecision } else { 'SINGLE_WORKER' }
if (@('NO_SPLIT', 'SINGLE_WORKER', 'MULTI_AGENT') -notcontains $splitDecision) { throw "invalid splitDecision: $splitDecision" }

$workRoot = if ($taskDef.PSObject.Properties['workRoot']) { [string]$taskDef.workRoot } else { '' }
if ($splitDecision -ne 'NO_SPLIT') {
  if ([string]::IsNullOrWhiteSpace($workRoot)) { throw 'task definition must declare workRoot for worker dispatch' }
  $workRoot = [IO.Path]::GetFullPath($workRoot)
  if (-not (Test-Path -LiteralPath $workRoot -PathType Container)) { throw "workRoot missing: $workRoot" }
}

$subtasks = @()
if ($taskDef.PSObject.Properties['subtasks']) { $subtasks = @($taskDef.subtasks) }

Write-MainEvent -EventType 'TASK_RECEIVED' -Status 'ACCEPTED' -TaskId $taskId -Fields @{
  splitDecision = $splitDecision; objective = [string]$taskDef.objective
  subtaskCount = $subtasks.Count; maxParallel = $MaxParallel; maxWorkerAttempts = $MaxWorkerAttempts
  workRoot = $workRoot
}

if ($splitDecision -eq 'NO_SPLIT') {
  Write-MainEvent -EventType 'SPLIT_DECIDED' -Status 'NO_SPLIT' -TaskId $taskId -Fields @{
    reason = 'task answered by Main directly; no worker dispatch'
  }
  $fin = Complete-R54EventStream -Stream $mainStream -NowUtc ([datetime]::UtcNow)
  $sum = [ordered]@{
    schema = 'r56.main-run/1'; mainRunId = $MainRunId; taskId = $taskId
    splitDecision = 'NO_SPLIT'; dispatchedCount = 0; overall = 'PASS'
    results = @(); mainEventsPath = $mainEventsPath
    eventStreamSha256 = $fin.streamSha256BeforeFinalize
  }
  $sum | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $mainRunDir 'main-run-summary.json') -Encoding UTF8
  Write-Output ('R56_MAIN ' + $MainRunId + ' split=NO_SPLIT dispatched=0')
  exit 0
}

if ($subtasks.Count -eq 0) { throw 'SINGLE_WORKER / MULTI_AGENT requires at least one subtask' }
Write-MainEvent -EventType 'SPLIT_DECIDED' -Status $splitDecision -TaskId $taskId -Fields @{
  subtasks = @($subtasks | ForEach-Object { [string]$_.id })
  structure = 'STAR: main -> workers -> main -> reviewer'
}

# ---------------- 2. 逐子任务生成并冻结契约 ----------------
$plans = New-Object System.Collections.ArrayList
foreach ($st in $subtasks) {
  $sid = [string]$st.id
  if ([string]::IsNullOrWhiteSpace($sid)) { throw 'every subtask needs an id' }
  if (@($plans | Where-Object { $_.id -eq $sid }).Count -gt 0) { throw "duplicate subtask id: $sid" }
  $promptText = [string]$st.prompt
  if ([string]::IsNullOrWhiteSpace($promptText)) { throw "subtask $sid has no prompt" }

  $subDir = Join-Path $mainRunDir ('tasks\' + $sid)
  New-Item -ItemType Directory -Force -Path $subDir | Out-Null
  $promptPath = Join-Path $subDir 'prompt.txt'
  [IO.File]::WriteAllText($promptPath, $promptText, $u8)

  $checks = @()
  if ($st.PSObject.Properties['checks']) { $checks = @($st.checks) }
  if ($checks.Count -eq 0) { throw "subtask $sid must declare acceptance checks (expectations are contract-only)" }

  $requiredFields = @()
  if ($st.PSObject.Properties['requiredOutputFields']) { $requiredFields = @($st.requiredOutputFields | ForEach-Object { [string]$_ }) }

  # 契约的 inputRoot 必须是本任务被授权的写作用域所在目录；此处用 workRoot，
  # 由 workspace 模块再做精确的作用域判定与越界检测。
  $contractInfo = New-R55TaskContract -ContractPath (Join-Path $subDir 'task-contract.json') -TaskId $sid -RunId $MainRunId `
    -Objective ([string]$st.objective) -InputRoot $workRoot -Checks $checks `
    -RequiredOutputFields $requiredFields -SplitDecision $splitDecision -ParentTaskId $taskId `
    -NowUtc ([datetime]::UtcNow)

  $scope = @()
  if ($st.PSObject.Properties['writeScope']) { $scope = @($st.writeScope | ForEach-Object { [string]$_ }) }
  if ($scope.Count -eq 0) { throw "subtask $sid must declare writeScope (single-writer ownership)" }

  $dependsOn = @()
  if ($st.PSObject.Properties['dependsOn']) { $dependsOn = @($st.dependsOn | ForEach-Object { [string]$_ }) }

  $null = $plans.Add([pscustomobject]@{
    id                = $sid
    objective         = [string]$st.objective
    promptPath        = $promptPath
    contractPath      = $contractInfo.contractPath
    contractSha256    = $contractInfo.contractSha256
    checks            = $checks
    writeScope        = $scope
    dependsOn         = $dependsOn
    subDir            = $subDir
    timeoutSeconds    = if ($st.PSObject.Properties['timeoutSeconds']) { [int]$st.timeoutSeconds } else { 1200 }
    noProgressSeconds = if ($st.PSObject.Properties['noProgressSeconds']) { [int]$st.noProgressSeconds } else { 480 }
    model             = if ($st.PSObject.Properties['model']) { [string]$st.model } else { 'amazee/deepseek/deepseek-v4.1-flash:free' }
  })

  Write-MainEvent -EventType 'CONTRACT_FROZEN' -Status 'FROZEN' -TaskId $sid -EvidencePath $contractInfo.contractPath `
    -Sha256 $contractInfo.contractSha256 -Fields @{
    splitDecision = $splitDecision; writeScope = $scope; dependsOn = $dependsOn
    checkIds = @($checks | ForEach-Object { [string]$_.id })
    timeoutSeconds = $plans[$plans.Count - 1].timeoutSeconds
  }
}

# 依赖合法性：不允许引用不存在的任务，也不允许成环。
foreach ($p in $plans) {
  foreach ($d in $p.dependsOn) {
    if (@($plans | Where-Object { $_.id -eq $d }).Count -eq 0) {
      throw ("subtask '{0}' depends on unknown subtask '{1}' (declared dependencies must exist)" -f $p.id, $d)
    }
  }
}

if ($DryRun) {
  $fin = Complete-R54EventStream -Stream $mainStream -NowUtc ([datetime]::UtcNow)
  $plans | Select-Object id, contractPath, contractSha256, dependsOn, writeScope |
    ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $mainRunDir 'dry-run-plan.json') -Encoding UTF8
  Write-Output ('R56_MAIN_DRYRUN tasks=' + $plans.Count + ' plan=' + (Join-Path $mainRunDir 'dry-run-plan.json'))
  exit 0
}

# ---------------- 3. 阶段化派发（台账驱动，不允许无限重试） ----------------
$results = [ordered]@{}
foreach ($p in $plans) { $results[$p.id] = $null }
$pending = New-Object System.Collections.ArrayList
foreach ($p in $plans) { $null = $pending.Add($p) }
$running = New-Object System.Collections.ArrayList
$retryCategory = @{}   # taskId -> 上次失败的真实分类（供准入闸使用）
$dispatchCount = 0
$rounds = 0

function Set-SkippedResult {
  param($Plan, [string]$Status, [string]$Reason)
  # 关键：SKIPPED 也必须落成完整的「三态记录」，
  # 否则聚合阶段会漏掉它（这正是 R55 D-02 的根因）。
  # 注意：聚合取的是 $_.terminal，因此这里必须真的生成 terminal 对象，
  # 只写 skippedCode 字段是不够的（R56 集成测试一开始就踩到这个坑）。
  $terminal = New-R56TerminalRecord -TaskId $Plan.id -WorkerStatus 'INCOMPLETE' `
    -MainVerdict 'INSUFFICIENT_EVIDENCE' -IntegrationStatus 'NOT_MERGED' `
    -Reason $Reason -SkippedCode $Status
  return [pscustomobject]@{
    id                = $Plan.id
    status            = $Status
    workerStatus      = 'INCOMPLETE'
    mainVerdict       = 'INSUFFICIENT_EVIDENCE'
    integrationStatus = 'NOT_MERGED'
    reason            = $Reason
    skippedCode       = $Status
    evidenceDir       = ''
    contractPath      = $Plan.contractPath
    contractSha256    = $Plan.contractSha256
    acceptancePath    = ''
    changedFiles      = @()
    outOfScopePaths   = @()
    objective         = $Plan.objective
    terminal          = $terminal
  }
}

while ($pending.Count -gt 0 -or $running.Count -gt 0) {
  $rounds++
  # 关键区分（R56 实测踩到）：
  #   MaxDependencyRounds 只能约束「调度空转」（既无就绪任务也无在跑任务时的死锁守卫），
  #   绝不能当成总轮数上限。每轮只 sleep 500ms，把 50 当成总轮数会让一个需要几分钟的
  #   真实 Worker 在第 25 秒就被判定超限、running 里还在跑的进程被直接丢弃。
  # 真正的总时长由每个 Worker 自己的 TimeoutSeconds 与 Main 侧 deadline 保证（有界，不会无限等）。
  if ($rounds -gt $MaxDependencyRounds -and $running.Count -eq 0) {
    foreach ($p in @($pending)) {
      $results[$p.id] = Set-SkippedResult -Plan $p -Status 'SKIPPED_ROUND_LIMIT' -Reason ('dependency scheduling exceeded ' + $MaxDependencyRounds + ' rounds with no worker running')
      Write-MainEvent -EventType 'TASK_SKIPPED' -Status 'SKIPPED_ROUND_LIMIT' -TaskId $p.id -Fields @{ rounds = $rounds }
      $null = $pending.Remove($p)
    }
    break
  }

  # 1) 派发就绪任务
  $started = $false
  foreach ($p in @($pending)) {
    if ($running.Count -ge $MaxParallel) { break }
    $blocked = $false; $depFailed = $null
    foreach ($d in $p.dependsOn) {
      if ($null -eq $results[$d]) { $blocked = $true; break }
      if ($results[$d].mainVerdict -ne 'ACCEPTED') { $depFailed = $d; break }
    }
    if ($depFailed) {
      $results[$p.id] = Set-SkippedResult -Plan $p -Status 'SKIPPED_DEPENDENCY_FAILED' -Reason ('upstream dependency {0} not accepted (verdict={1})' -f $depFailed, $results[$depFailed].mainVerdict)
      Write-MainEvent -EventType 'TASK_SKIPPED' -Status 'SKIPPED_DEPENDENCY_FAILED' -TaskId $p.id -Fields @{
        dependsOn = $p.dependsOn; failedDependency = $depFailed; upstreamVerdict = $results[$depFailed].mainVerdict
      }
      $null = $pending.Remove($p)
      continue
    }
    if ($blocked) { continue }

    # 台账准入：次数上限由 R56.Retry 强制；分类只用于「是否值得再试一次」，
# 这里传入该任务**上次失败的真实分类**（由收割段记录），
# 而不是硬编码 OTHER —— 用 OTHER 会让瞬时故障任务永远拿不到第二次派发机会（Reviewer F-05）。
    $gateCategory = if ($retryCategory.ContainsKey($p.id)) { [string]$retryCategory[$p.id] } else { 'OTHER' }
    $gate = Test-R56RetryAllowed -LedgerPath $ledgerPath -TaskId $p.id -MaxAttempts $MaxWorkerAttempts -Category $gateCategory
    if (-not $gate.allowed) {
      $results[$p.id] = Set-SkippedResult -Plan $p -Status 'SKIPPED_ATTEMPTS_EXHAUSTED' -Reason ('attempt cap reached: ' + $gate.attempts + '/' + $MaxWorkerAttempts + ' (' + $gate.reason + ')')
      Write-MainEvent -EventType 'WORKER_RETRY_EXHAUSTED' -Status 'EXHAUSTED' -TaskId $p.id -Fields @{
        attempts = $gate.attempts; maxAttempts = $MaxWorkerAttempts; gateReason = $gate.reason
      }
      $null = $pending.Remove($p)
      continue
    }

    $dispatchCount++
    # 计数登记放在 Main 侧，且**先登记再派发**。
    # 理由（R56 实测得出）：把登记交给派发器实现，任何未登记台账的派发器
    # （比如测试用的假派发器、或派发器在登记前就崩溃）都会让准入闸永远看到
    # attempts=0，从而无限重试 —— 这正是 D-01 的真实成因。
    # Main 作为唯一权威，必须在派发动作发起的同一处完成登记。
    $ledger = New-R56AttemptLedger -LedgerPath $ledgerPath
    $attemptNo = Register-R56Attempt -Ledger $ledger -TaskId $p.id -Category 'OTHER'
    Write-MainEvent -EventType 'WORKER_DISPATCH_REQUESTED' -Status 'DISPATCHING' -TaskId $p.id -Fields @{
      attemptsUsed = $gate.attempts; attemptNumber = $attemptNo; maxAttempts = $MaxWorkerAttempts
      contractSha256 = $p.contractSha256; model = $p.model
      timeoutSeconds = $p.timeoutSeconds; writeScope = $p.writeScope
    }

    $dispatchStartedUtc = [datetime]::UtcNow

    # 关键实现约束（R56 实测得出，不是风格偏好）：
    #   用 Start-Job 派发会让 Worker 的 sandbox 准备失败：
    #   "sandbox-local: windows-acl workspace grant failed: Win32Error 5:
    #    SetNamedSecurityInfoW failed (grantWrite(<workRoot>))"
    #   —— Start-Job 的宿主安全上下文无法完成 workspace ACL 授权，Worker 全程零写入。
    #   改用 Start-Process 单独起一个 pwsh（继承调用方令牌，ACL 授权可完成），
    #   既能真实并行，也保住 workspace-write 沙箱。
    $attemptTag = 'a' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $wrapDir = Join-Path $workerEvRoot ('_wrap\' + $p.id)
    New-Item -ItemType Directory -Force -Path $wrapDir | Out-Null
    $wrapScript = Join-Path $wrapDir ($attemptTag + '.dispatch.ps1')
    $resultFile = Join-Path $wrapDir ($attemptTag + '.result.json')
    $dispatchArgs = [ordered]@{
      TaskId            = $p.id
      WorkRoot          = $workRoot
      WriteScope        = [string[]]$p.writeScope
      PromptPath        = $p.promptPath
      EvidenceRoot      = $workerEvRoot
      LedgerPath        = $ledgerPath
      MaxAttempts       = $MaxWorkerAttempts
      TimeoutSeconds    = $p.timeoutSeconds
      NoProgressSeconds = $p.noProgressSeconds
      Model             = $p.model
    }
    $argJsonPath = Join-Path $wrapDir ($attemptTag + '.args.json')
    ($dispatchArgs | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $argJsonPath -Encoding UTF8
    $wrapBody = @"
`$ErrorActionPreference = 'Stop'
`$a = ([IO.File]::ReadAllText('$($argJsonPath -replace '\\','\\')', [Text.Encoding]::UTF8) | ConvertFrom-Json)
`$ht = [ordered]@{}
foreach (`$pr in `$a.PSObject.Properties) { `$ht[`$pr.Name] = `$pr.Value }
`$ht.WriteScope = [string[]]@(`$a.writeScope)
try {
  & '$($dispatcher -replace '\\','\\')' @ht
  `$code = `$LASTEXITCODE
} catch {
  `$code = 3
  Write-Output ('DISPATCH_WRAPPER_ERROR ' + `$_.Exception.Message)
}
`$payload = [ordered]@{ exitCode = `$code; atUtc = [datetime]::UtcNow.ToString('o') }
try { (`$payload | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath '$($resultFile -replace '\\','\\')' -Encoding UTF8 } catch { }
exit `$code
"@
    [IO.File]::WriteAllText($wrapScript, $wrapBody, $u8)

    $shell = (Get-Command powershell.exe -ErrorAction SilentlyContinue)
    $shellPath = if ($shell) { $shell.Source } else { 'powershell.exe' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $shellPath
    $psi.Arguments = ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $wrapScript + '"')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $workRoot
    $psProc = $null
    try { $psProc = New-Object System.Diagnostics.Process; $psProc.StartInfo = $psi; if (-not $psProc.Start()) { throw 'Start() false' } }
    catch {
      $results[$p.id] = Set-SkippedResult -Plan $p -Status 'SKIPPED_DISPATCH_FAILED' -Reason ('launcher failed: ' + $_.Exception.Message)
      Write-MainEvent -EventType 'TASK_DISPATCH_FAILED' -Status 'SKIPPED_DISPATCH_FAILED' -TaskId $p.id -Fields @{ error = $_.Exception.Message }
      $null = $pending.Remove($p)
      continue
    }

    $null = $running.Add([pscustomobject]@{
      plan = $p; proc = $psProc; resultFile = $resultFile
      startedUtc = $dispatchStartedUtc
      deadlineUtc = $dispatchStartedUtc.AddSeconds($p.timeoutSeconds + 180)
    })
    $null = $pending.Remove($p)
    $started = $true
    break
  }

  if ($running.Count -eq 0 -and $pending.Count -gt 0 -and -not $started) {
    foreach ($p in @($pending)) {
      $results[$p.id] = Set-SkippedResult -Plan $p -Status 'SKIPPED_DEADLOCK_GUARD' -Reason 'no dispatchable task and no running worker'
      Write-MainEvent -EventType 'TASK_SKIPPED' -Status 'SKIPPED_DEADLOCK_GUARD' -TaskId $p.id -Fields @{}
      $null = $pending.Remove($p)
    }
    break
  }

  # 2) 收割
  # 用索引倒序删除，而不是 foreach + Remove($r)：
  # ArrayList 的 Remove 依赖引用/Equals 匹配，在 @($running) 展开后拿到的对象
  # 未必与集合里那个实例等价，删除可能静默失败 —— 那样 running 永远不空、
  # 主循环永远不结束，最后只能靠 round limit 收场（R56 实测踩到）。
  for ($ri = $running.Count - 1; $ri -ge 0; $ri--) {
    $r = $running[$ri]
    $done = $false
    try { $done = [bool]$r.proc.HasExited } catch { $done = $true }
    if (-not $done -and [datetime]::UtcNow -gt $r.deadlineUtc) {
      try { $null = (& taskkill /T /F /PID $r.proc.Id 2>&1 | Out-String) } catch { }
      try { $null = $r.proc.WaitForExit(15000) } catch { }
      Write-MainEvent -EventType 'DISPATCH_DEADLINE_EXCEEDED' -Status 'TIMED_OUT' -TaskId $r.plan.id -Fields @{
        deadlineUtc = $r.deadlineUtc.ToString('o'); processId = $r.proc.Id
      }
      $done = $true
      $deadlineHit = $true
    } else { $deadlineHit = $false }
    if (-not $done) { continue }

    $jobOut = $null
    try { $null = $r.proc.WaitForExit(5000) } catch { }
    try { $jobOut = @($r.proc.StandardOutput.ReadToEnd()) } catch { $jobOut = @() }
    $launcherErr = ''
    try { $launcherErr = [string]$r.proc.StandardError.ReadToEnd() } catch { }
    $running.RemoveAt($ri)

    # 读派发器产出的权威结果文件，不采信 job 的 stdout 文本。
    $taskEv = Join-Path $workerEvRoot $r.plan.id
    $attemptDirs = @()
    if (Test-Path -LiteralPath $taskEv) { $attemptDirs = @(Get-ChildItem -LiteralPath $taskEv -Directory -Filter 'attempt-*' | Sort-Object Name) }
    $dr = $null
    $drPath = ''
    if ($attemptDirs.Count -gt 0) {
      $last = $attemptDirs[$attemptDirs.Count - 1].FullName
      $cand = Join-Path $last 'dispatch-result.json'
      if (Test-Path -LiteralPath $cand) {
        $drPath = $cand
        try { $dr = ([IO.File]::ReadAllText($cand, [Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { $dr = $null }
      }
    }

    if ($null -eq $dr) {
      $results[$r.plan.id] = Set-SkippedResult -Plan $r.plan -Status 'SKIPPED_DISPATCH_FAILED' -Reason ('no dispatch-result.json produced' + $(if ($deadlineHit) { ' (main deadline)' } else { '' }))
      $results[$r.plan.id].evidenceDir = $taskEv
      Write-MainEvent -EventType 'TASK_DISPATCH_FAILED' -Status 'SKIPPED_DISPATCH_FAILED' -TaskId $r.plan.id -Fields @{
        launcherOutput = @($jobOut | Select-Object -First 20); launcherError = $launcherErr
        mainDeadlineHit = $deadlineHit
      }
      continue
    }

    Write-MainEvent -EventType 'WORKER_TERMINAL_OBSERVED' -Status ([string]$dr.status) -TaskId $r.plan.id -EvidencePath $drPath -Fields @{
      workerStatus = $dr.workerStatus; lifecycleStatus = $dr.lifecycleStatus; processId = $dr.processId
      exitCode = $dr.exitCode; timedOut = $dr.timedOut; stalled = $dr.stalled
      finalFramePresent = $dr.finalFramePresent; frames = $dr.frames; deniedCount = $dr.deniedCount
      changedCount = $dr.changedCount; outOfScopeCount = @($dr.outOfScopePaths).Count
      attemptNumber = $dr.attemptNumber; elapsedSeconds = $dr.elapsedSeconds
    }

    # 3) 瞬时故障决定是否回队（台账计数已由派发器登记，这里只决定「要不要再试一次」）
    $backToPending = $false
    if ([string]$dr.status -ne 'COMPLETED') {
      $stderrText = ''
      if ($dr.stderrPath -and (Test-Path -LiteralPath ([string]$dr.stderrPath))) {
        $stderrText = [IO.File]::ReadAllText([string]$dr.stderrPath, [Text.Encoding]::UTF8)
      }
      $cat = Get-R56TransientCategory -StderrText $stderrText
      $retryCategory[$r.plan.id] = $cat
      $gate2 = Test-R56RetryAllowed -LedgerPath $ledgerPath -TaskId $r.plan.id -MaxAttempts $MaxWorkerAttempts -Category $cat
      if ($gate2.allowed) {
        Write-MainEvent -EventType 'WORKER_RETRY_SCHEDULED' -Status 'RETRYING' -TaskId $r.plan.id -Fields @{
          category = $cat; attemptsUsed = $gate2.attempts; maxAttempts = $MaxWorkerAttempts
          backoffSeconds = $RetryBackoffSeconds
        }
        # 计数已在派发器侧持久化登记，这里不再重置任何变量（D-01 修复点）。
        if ($RetryBackoffSeconds -gt 0) { Start-Sleep -Seconds $RetryBackoffSeconds }
        $backToPending = $true
      } else {
        Write-MainEvent -EventType 'WORKER_RETRY_DECLINED' -Status 'NOT_RETRYABLE' -TaskId $r.plan.id -Fields @{
          category = $cat; attemptsUsed = $gate2.attempts; gateReason = $gate2.reason
        }
      }
    }
    if ($backToPending) { $null = $pending.Add($r.plan); continue }

    # 4) Main 独立验收（期望值只来自冻结契约）
    $verdict = 'INSUFFICIENT_EVIDENCE'
    $reason = ''
    $acceptancePath = Join-Path $r.plan.subDir 'main-acceptance.json'
    $acceptance = $null

    if ([string]$dr.status -ne 'COMPLETED') {
      $reason = ('worker terminal status ' + [string]$dr.status + ' (' + [string]$dr.failureReason + ')')
      Write-MainEvent -EventType 'MAIN_ACCEPTANCE_SKIPPED' -Status 'INSUFFICIENT_EVIDENCE' -TaskId $r.plan.id -Fields @{ reason = $reason }
    } elseif (@($dr.outOfScopePaths).Count -gt 0) {
      $verdict = 'REJECTED'
      $reason = ('worker wrote outside its authorized scope: ' + ((@($dr.outOfScopePaths) | Select-Object -First 5) -join '; '))
      Write-MainEvent -EventType 'MAIN_VERDICT' -Status 'REJECTED' -TaskId $r.plan.id -Fields @{ reason = $reason; outOfScope = @($dr.outOfScopePaths) }
    } elseif (-not [bool]$dr.deliveryWritten) {
      $reason = 'worker produced no parsable structured delivery'
      Write-MainEvent -EventType 'MAIN_ACCEPTANCE_SKIPPED' -Status 'INSUFFICIENT_EVIDENCE' -TaskId $r.plan.id -Fields @{ reason = $reason }
    } else {
      try {
        $acceptance = Invoke-R55ContractAcceptance -ContractPath $r.plan.contractPath `
          -ContractSha256 $r.plan.contractSha256 -DeliveryPath ([string]$dr.deliveryPath) -NowUtc ([datetime]::UtcNow)
        $verdict = [string]$acceptance.mainVerdict
        if ($verdict -ne 'ACCEPTED') { $reason = [string]$acceptance.reason }
        $acceptance | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $acceptancePath -Encoding UTF8
      } catch {
        $verdict = 'INSUFFICIENT_EVIDENCE'
        $reason = 'acceptance could not be performed: ' + $_.Exception.Message
      }
      Write-MainEvent -EventType 'MAIN_VERDICT' -Status $verdict -TaskId $r.plan.id -EvidencePath $acceptancePath -Fields @{
        contractSha256 = $r.plan.contractSha256; workerStatus = [string]$dr.workerStatus
        failedCount = if ($acceptance) { $acceptance.failedCount } else { 0 }
        reason = $reason
      }
    }

    $terminal = New-R56TerminalRecord -TaskId $r.plan.id -WorkerStatus ([string]$dr.workerStatus) `
      -MainVerdict $verdict -IntegrationStatus $(if ($verdict -eq 'ACCEPTED') { 'MERGED' } else { 'NOT_MERGED' }) -Reason $reason

    $results[$r.plan.id] = [pscustomobject]@{
      id                = $r.plan.id
      status            = [string]$dr.status
      workerStatus      = [string]$dr.workerStatus
      mainVerdict       = [string]$terminal.mainVerdict
      integrationStatus = [string]$terminal.integrationStatus
      reason            = $reason
      evidenceDir       = [string]$dr.evidenceDir
      contractPath      = $r.plan.contractPath
      contractSha256    = $r.plan.contractSha256
      acceptancePath    = $acceptancePath
      changedFiles      = @($dr.changedFiles)
      outOfScopePaths   = @($dr.outOfScopePaths)
      attemptNumber     = [int]$dr.attemptNumber
      objective         = $r.plan.objective
      terminal          = $terminal
    }
  }

  if ($running.Count -gt 0) { Start-Sleep -Milliseconds 500 }
}

# ---------------- 4. 聚合判定（SKIPPED 必须阻断 PASS） ----------------
$records = @($results.Values | Where-Object { $_ } | ForEach-Object { $_.terminal })
$outcome = Get-R56RunOutcome -Records $records

# 兄弟缺陷（D-02 的另一面）：若有子任务根本没跑完（pending 里还有残留），
# 上面的 records 里就不会有它们，聚合可能算出「零失败」。这里显式补记。
$unresolved = @($pending)
if ($unresolved.Count -gt 0) {
  $extra = New-Object System.Collections.ArrayList
  foreach ($p in $unresolved) {
    $null = $extra.Add((New-R56TerminalRecord -TaskId $p.id -WorkerStatus 'INCOMPLETE' `
      -MainVerdict 'INSUFFICIENT_EVIDENCE' -IntegrationStatus 'NOT_MERGED' `
      -Reason 'task never reached a terminal state'))
    Write-MainEvent -EventType 'TASK_UNRESOLVED' -Status 'INSUFFICIENT_EVIDENCE' -TaskId $p.id -Fields @{}
  }
  $merged = New-Object System.Collections.ArrayList
  foreach ($r in $records) { $null = $merged.Add($r) }
  foreach ($r in $extra) { $null = $merged.Add($r) }
  $records = @($merged)
  $outcome = Get-R56RunOutcome -Records $records
  $null = $pending.Clear()
}

Write-MainEvent -EventType 'MAIN_INTEGRATION' -Status $(if ($outcome.overall -eq 'PASS') { 'MERGED' } else { 'PARTIAL' }) -TaskId $taskId -Fields @{
  overall = $outcome.overall; acceptedCount = $outcome.counts.accepted
  rejectedCount = $outcome.counts.rejected; insufficientCount = $outcome.counts.insufficientEvidence
  skippedCount = $outcome.counts.skipped; dispatchedCount = $dispatchCount
  blockers = @($outcome.blockers)
}

$fin = Complete-R54EventStream -Stream $mainStream -NowUtc ([datetime]::UtcNow)

$summaryObj = [ordered]@{
  schema            = 'r56.main-run/1'
  mainRunId         = $MainRunId
  taskId            = $taskId
  splitDecision     = $splitDecision
  objective         = [string]$taskDef.objective
  workRoot          = $workRoot
  maxParallel       = $MaxParallel
  maxWorkerAttempts = $MaxWorkerAttempts
  dispatchedCount   = $dispatchCount
  overall           = $outcome.overall
  counts            = $outcome.counts
  blockers          = @($outcome.blockers)
  mainRunDir        = $mainRunDir
  mainEventsPath    = $mainEventsPath
  ledgerPath        = $ledgerPath
  eventStreamSha256 = $fin.streamSha256BeforeFinalize
  completedUtc      = [datetime]::UtcNow.ToString('o')
  results           = @($results.Values | Where-Object { $_ } | ForEach-Object {
    [ordered]@{
      id = $_.id; status = $_.status; workerStatus = $_.workerStatus
      mainVerdict = $_.mainVerdict; integrationStatus = $_.integrationStatus
      reason = $_.reason; evidenceDir = $_.evidenceDir
      contractPath = $_.contractPath; contractSha256 = $_.contractSha256
      acceptancePath = $_.acceptancePath; changedFiles = @($_.changedFiles)
      outOfScopePaths = @($_.outOfScopePaths); attemptNumber = $_.attemptNumber
      objective = $_.objective
    }
  })
}
$summaryObj | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $mainRunDir 'main-run-summary.json') -Encoding UTF8

Write-Output ('R56_MAIN ' + $MainRunId + ' split=' + $splitDecision + ' dispatched=' + $dispatchCount + ' overall=' + $outcome.overall)
foreach ($r in $results.Values) {
  if (-not $r) { continue }
  Write-Output ('  ' + $r.id + ' status=' + $r.status + ' worker=' + $r.workerStatus + ' verdict=' + $r.mainVerdict + ' integration=' + $r.integrationStatus)
}

if ($outcome.overall -eq 'PASS') { exit 0 }
if ($outcome.overall -eq 'INSUFFICIENT_EVIDENCE') { exit 4 }
exit 3