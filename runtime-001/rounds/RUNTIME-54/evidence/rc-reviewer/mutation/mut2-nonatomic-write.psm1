#requires -Version 5.1
<#
  R54 Reviewer 可靠性模块（TASK-02 / BUG-R53-002 修复）

  目标：Reviewer 进程必须有终态记录；LLM 重试必须有界且可分类；主/备模型降级必须
  预先配置且有界；findings/checkpoint 增量落盘且可恢复；进程死亡或输出冻结可被
  Main 观测到，而不是只能靠人工发现。
#>

Set-StrictMode -Version 2.0

$script:R54ReviewerSchema = 1

function Write-R54ReviewerJsonAtomic {
  param([Parameter(Mandatory)]$Object, [Parameter(Mandatory)][string]$Path)
  $dir = Split-Path -Parent $Path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $tmp = $Path + '.tmp-' + ([guid]::NewGuid().ToString('N'))
  # 先完整写临时文件；只有写入成功才替换目标，失败时上一份有效文件保持原样。
  $json = $Object | ConvertTo-Json -Depth 20
  Set-Content -LiteralPath $tmp -Value $json -Encoding UTF8
  Copy-Item -LiteralPath $tmp -Destination $Path -Force
}

function Write-R54ReviewerEvent {
  param([Parameter(Mandatory)]$Run, [Parameter(Mandatory)][string]$Type, [Parameter(Mandatory)]$NowUtc, [hashtable]$Fields = @{})
  $ev = [ordered]@{
    schema        = $script:R54ReviewerSchema
    eventType     = $Type
    eventId       = 'rev-' + ([guid]::NewGuid().ToString('N'))
    timestampUtc  = $NowUtc.ToString('o')
    sessionId     = $Run.SessionId
    reviewerRunId = $Run.RunId
    provider      = $Run.CurrentProvider
    model         = $Run.CurrentModel
  }
  foreach ($k in $Fields.Keys) { $ev[$k] = $Fields[$k] }
  $line = $ev | ConvertTo-Json -Depth 20 -Compress
  Add-Content -LiteralPath $Run.EventPath -Value $line -Encoding UTF8
  return $ev
}

function Get-R54ErrorCategory {
  # 参数名不用 $Error：与 PowerShell 内置自动变量 $Error 冲突，且 StrictMode 下访问不存在的
  # 属性会抛异常，所以所有可选成员访问都先取 PSObject.Properties 再判空。
  param([Parameter(ValueFromPipeline)][Alias('Error')]$Failure)
  process {
    if ($null -eq $Failure) { return 'OTHER' }
    $text = ''
    $status = $null
    $inner = $null
    $resp = $null
    if ($Failure -is [System.Management.Automation.ErrorRecord]) {
      $inner = $Failure.Exception
      if ($inner) { $text = [string]$inner.Message }
    }
    elseif ($Failure -is [Exception]) {
      $inner = $Failure
      $text = $Failure.Message
    }
    elseif ($Failure -is [hashtable] -or $Failure -is [pscustomobject]) {
      foreach ($p in $Failure.PSObject.Properties) {
        if ($p.Name -match 'status|code|http') { $text += ' ' + [string]$p.Value }
        if ($p.Name -match 'message|error|body') { $text += ' ' + [string]$p.Value }
      }
    }
    else { $text = [string]$Failure }

    if ($inner) {
      # Windows PowerShell 5.1 默认未加载 System.Net.Http，不能 -is 该类型，改用类型名判断。
      if ($inner.GetType().FullName -eq 'System.Net.Http.HttpRequestException') {
        $ie = $inner.PSObject.Properties['InnerException']
        if ($ie -and $ie.Value) { $text += ' ' + [string]$ie.Value.Message }
      }
      $rp = $inner.PSObject.Properties['Response']
      if ($rp -and $rp.Value) {
        $resp = $rp.Value
        $scp = $resp.PSObject.Properties['StatusCode']
        if ($scp -and $scp.Value) { try { $status = [int]$scp.Value } catch { $status = $null } }
      }
    }

    $t = $text.ToLowerInvariant()
    if ($t -match '429' -or $t -match 'rate.?limit' -or $t -match 'too many requests' -or $t -match 'quota exceeded' -or $t -match 'capacity is exhausted') { return 'RATE_LIMIT' }
    if ($t -match 'timeout' -or $t -match 'timed out' -or $t -match 'etimedout' -or $t -match 'task canceled' -or $t -match 'aborted') { return 'TIMEOUT' }
    if ($t -match '5\d\d' -or $t -match 'internal server error' -or $t -match 'bad gateway' -or $t -match 'service unavailable' -or $t -match 'gateway timeout') { return 'SERVER' }
    if ($t -match 'empty' -or $t -match 'no content' -or $t -match 'no response' -or $t -match 'no choices' -or $t -match 'blank') { return 'EMPTY_RESPONSE' }
    if ($t -match 'econnreset' -or $t -match 'econnrefused' -or $t -match 'enotfound' -or $t -match 'socket' -or $t -match 'network' -or $t -match 'tls' -or $t -match 'ssl' -or $t -match 'proxy' -or $t -match 'dns' -or $t -match 'connection') { return 'TRANSPORT' }
    if ($null -ne $status) {
      if ($status -eq 429) { return 'RATE_LIMIT' }
      if ($status -ge 500) { return 'SERVER' }
    }
    return 'OTHER'
  }
}

function New-R54ReviewerPolicy {
  param(
    [int]$MaxRetries = 3,
    [int]$ConsecutiveFailuresToFallback = 2,
    [string]$PrimaryProvider,
    [string]$PrimaryModel,
    [string]$BackupProvider,
    [string]$BackupModel,
    [int]$MaxSwitches = 1,
    [int]$HeartbeatFreezeSeconds = 300,
    [int]$RetryBackoffMs = 1000
  )
  if ($MaxRetries -lt 1) { throw 'MaxRetries must be >= 1 (bounded retries required)' }
  if ($MaxSwitches -lt 0 -or $MaxSwitches -gt 1) { throw 'MaxSwitches must be 0 or 1 for this round' }
  if ($ConsecutiveFailuresToFallback -lt 1) { throw 'ConsecutiveFailuresToFallback must be >= 1' }
  if (-not $PrimaryProvider -or -not $PrimaryModel) { throw 'primary provider/model must be pre-configured before the run' }
  if (-not $BackupProvider -or -not $BackupModel) { throw 'backup provider/model must be pre-configured before the run' }
  return [pscustomobject]@{
    SchemaVersion                  = $script:R54ReviewerSchema
    MaxRetries                     = $MaxRetries
    ConsecutiveFailuresToFallback  = $ConsecutiveFailuresToFallback
    PrimaryProvider                = $PrimaryProvider
    PrimaryModel                   = $PrimaryModel
    BackupProvider                 = $BackupProvider
    BackupModel                    = $BackupModel
    MaxSwitches                    = $MaxSwitches
    SwitchesUsed                   = 0
    HeartbeatFreezeSeconds         = $HeartbeatFreezeSeconds
    RetryBackoffMs                 = $RetryBackoffMs
    PreConfigured                  = $true
  }
}

function New-R54ReviewerRun {
  param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$SessionId,
    [Parameter(Mandatory)]$Policy,
    [int]$ProcessId = 0,
    [datetime]$ProcessStartUtc = [datetime]::MinValue,
    [string]$RawJsonlPath = ''
  )
  $rootFull = [System.IO.Path]::GetFullPath($Root)
  New-Item -ItemType Directory -Force -Path $rootFull | Out-Null
  $run = [pscustomobject]@{
    SchemaVersion     = $script:R54ReviewerSchema
    RunId             = 'reviewer-' + ([guid]::NewGuid().ToString('N'))
    Root              = $rootFull
    SessionId         = $SessionId
    StartedUtc        = (Get-Date).ToUniversalTime().ToString('o')
    CurrentProvider   = $Policy.PrimaryProvider
    CurrentModel      = $Policy.PrimaryModel
    CurrentStep       = $null
    StepOpen          = $false
    ProcessId         = $ProcessId
    ProcessStartUtc   = $ProcessStartUtc
    RawJsonlPath      = $RawJsonlPath
    FindingsPath      = (Join-Path $rootFull 'findings.jsonl')
    CheckpointPath    = (Join-Path $rootFull 'checkpoint.json')
    EventPath         = (Join-Path $rootFull 'reviewer-events.jsonl')
    ExitPath          = (Join-Path $rootFull 'reviewer.exit.json')
    RunPath           = (Join-Path $rootFull 'reviewer.run.json')
    Policy            = $Policy
  }
  foreach ($f in @($run.FindingsPath, $run.EventPath)) {
    if (-not (Test-Path -LiteralPath $f)) { New-Item -ItemType File -Force -Path $f | Out-Null }
  }
  # 启动时绝不清理已有 findings/checkpoint，恢复能力依赖它们仍在。
  Write-R54ReviewerJsonAtomic -Object $run -Path $run.RunPath
  $null = Write-R54ReviewerEvent -Run $run -Type 'RUN_STARTED' -NowUtc ([datetime]::Parse($run.StartedUtc)) -Fields @{
    sessionId = $SessionId; processId = $ProcessId; rawJsonlPath = $RawJsonlPath
    primaryProvider = $Policy.PrimaryProvider; primaryModel = $Policy.PrimaryModel
    backupProvider = $Policy.BackupProvider; backupModel = $Policy.BackupModel
  }
  return $run
}

function Get-R54FindingIds {
  param([Parameter(Mandatory)][string]$FindingsPath)
  $ids = New-Object System.Collections.Generic.HashSet[string]
  if (Test-Path -LiteralPath $FindingsPath) {
    foreach ($line in [System.IO.File]::ReadLines($FindingsPath)) {
      if ([string]::IsNullOrWhiteSpace($line)) { continue }
      try {
        $o = $line | ConvertFrom-Json
        $id = [string]$o.findingId
        if ($id) { $null = $ids.Add($id) }
      } catch { }
    }
  }
  # 必须用一元逗号返回：HashSet 走管道会被展开，空集合变成 $null、单元素退化为字符串元素。
  return , $ids
}

function Add-R54Finding {
  param(
    [Parameter(Mandatory)]$Run,
    [Parameter(Mandatory)][string]$FindingId,
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$FindingStatus,
    [string]$EvidencePointer = '',
    [string]$ReasoningSummary = '',
    [Parameter(Mandatory)]$NowUtc
  )
  $existing = Get-R54FindingIds -FindingsPath $Run.FindingsPath
  if ($existing.Contains($FindingId)) {
    # 去重：已存在则跳过且不覆盖，保证恢复后重放不会改写既有判定。
    $null = Write-R54ReviewerEvent -Run $Run -Type 'FINDING_DUPLICATE_SKIPPED' -NowUtc $NowUtc -Fields @{ findingId = $FindingId }
    return [pscustomobject]@{ findingId = $FindingId; written = $false; reason = 'duplicate' }
  }

  $srcSha = $null
  if ($SourcePath -and (Test-Path -LiteralPath $SourcePath)) {
    try { $srcSha = (Get-FileHash -LiteralPath $SourcePath -Algorithm SHA256).Hash } catch { $srcSha = $null }
  }
  $finding = [ordered]@{
    schema           = $script:R54ReviewerSchema
    findingId        = $FindingId
    sourcePath       = $SourcePath
    sourceSha256     = $srcSha
    findingStatus    = $FindingStatus
    evidencePointer  = $EvidencePointer
    reasoningSummary = $ReasoningSummary
    reviewerSessionId = $Run.SessionId
    reviewerRunId    = $Run.RunId
    provider         = $Run.CurrentProvider
    model            = $Run.CurrentModel
    createdUtc       = $NowUtc.ToString('o')
  }
  $line = $finding | ConvertTo-Json -Depth 20 -Compress
  Add-Content -LiteralPath $Run.FindingsPath -Value $line -Encoding UTF8
  $null = Write-R54ReviewerEvent -Run $Run -Type 'FINDING_ADDED' -NowUtc $NowUtc -Fields @{
    findingId = $FindingId; findingStatus = $FindingStatus; sourceSha256 = $srcSha
  }
  return [pscustomobject]@{ findingId = $FindingId; written = $true; reason = 'added' }
}

function Save-R54Checkpoint {
  param(
    [Parameter(Mandatory)]$Run,
    [Parameter(Mandatory)]$NowUtc,
    [string]$LastCompletedFindingId = '',
    [string[]]$CompletedFindingIds = @(),
    [string]$CurrentStep = '',
    [bool]$OpenStep = $false
  )
  $cp = [ordered]@{
    schema                = $script:R54ReviewerSchema
    reviewerRunId         = $Run.RunId
    sessionId             = $Run.SessionId
    lastCompletedFindingId = $LastCompletedFindingId
    completedFindingIds   = @($CompletedFindingIds)
    currentProvider       = $Run.CurrentProvider
    currentModel          = $Run.CurrentModel
    currentStep           = $CurrentStep
    openStep              = $OpenStep
    lastEventUtc          = $NowUtc.ToString('o')
    savedUtc              = (Get-Date).ToUniversalTime().ToString('o')
  }
  Write-R54ReviewerJsonAtomic -Object $cp -Path $Run.CheckpointPath
  return $cp
}

function Resume-R54Reviewer {
  param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$SessionId,
    [Parameter(Mandatory)]$Policy,
    [Parameter(Mandatory)]$NowUtc
  )
  $rootFull = [System.IO.Path]::GetFullPath($Root)
  if (-not (Test-Path -LiteralPath $rootFull)) { throw "cannot resume, root missing: $rootFull" }
  $runPath = Join-Path $rootFull 'reviewer.run.json'
  if (-not (Test-Path -LiteralPath $runPath)) { throw "cannot resume, reviewer.run.json missing in $rootFull" }
  $run = Get-Content -LiteralPath $runPath -Raw | ConvertFrom-Json
  $run.Policy = $Policy
  $run.CurrentProvider = $Policy.PrimaryProvider
  $run.CurrentModel = $Policy.PrimaryModel

  # Get-R54FindingIds 用一元逗号返回 HashSet，这里不能再用 @() 包裹，
  # 否则会得到一个「只含 HashSet 的数组」，Count 恒为 1。
  $ids = Get-R54FindingIds -FindingsPath $run.FindingsPath
  $cp = $null
  if (Test-Path -LiteralPath $run.CheckpointPath) {
    try { $cp = Get-Content -LiteralPath $run.CheckpointPath -Raw | ConvertFrom-Json } catch { $cp = $null }
  }
  $resumePoint = ''
  if ($cp -and $cp.lastCompletedFindingId) { $resumePoint = [string]$cp.lastCompletedFindingId }

  $null = Write-R54ReviewerEvent -Run $run -Type 'RESUME_STARTED' -NowUtc $NowUtc -Fields @{
    resumedSession      = $SessionId
    existingFindingCount = $ids.Count
    resumePoint         = $resumePoint
    checkpointPresent   = [bool]$cp
    rawJsonlRetained    = (Test-Path -LiteralPath $run.RawJsonlPath)
  }
  Write-R54ReviewerJsonAtomic -Object $run -Path $run.RunPath
  return [pscustomobject]@{
    run                 = $run
    existingFindingIds  = $ids
    existingCount       = $ids.Count
    resumePoint         = $resumePoint
    checkpoint          = $cp
    resumed             = $true
    startedUtc          = $NowUtc.ToString('o')
  }
}

function Invoke-R54LlmAttempt {
  param(
    [Parameter(Mandatory)]$Run,
    [Parameter(Mandatory)][scriptblock]$AttemptScript,
    [Parameter(Mandatory)]$NowUtc,
    [Parameter(Mandatory)][scriptblock]$Sleep,
    [string]$StepId = 'review-step'
  )
  $policy = $Run.Policy
  $attempt = 0
  $consecutiveFailures = 0
  $lastCategory = 'OTHER'
  $switchedThisCall = $false

  if ($Run.StepOpen) { throw "step already open: $($Run.CurrentStep)" }
  $Run.CurrentStep = $StepId
  $Run.StepOpen = $true

  while ($attempt -lt $policy.MaxRetries) {
    $attempt++
    $started = & $NowUtc
    try {
      $result = & $AttemptScript
      $Run.StepOpen = $false
      $Run.CurrentStep = $null
      $null = Write-R54ReviewerEvent -Run $Run -Type 'LLM_ATTEMPT_OK' -NowUtc (& $NowUtc) -Fields @{
        attempt = $attempt; provider = $Run.CurrentProvider; model = $Run.CurrentModel
        stepId = $StepId; durationMs = [int]((& $NowUtc) - $started).TotalMilliseconds
      }
      return [pscustomobject]@{
        ok = $true; attempt = $attempt; result = $result
        provider = $Run.CurrentProvider; model = $Run.CurrentModel
        lastErrorCategory = $null; switchesUsed = $policy.SwitchesUsed
      }
    }
    catch {
      $err = $_
      $msg = if ($err.Exception) { $err.Exception.Message } else { [string]$err }
      $cat = Get-R54ErrorCategory -Error $err
      $lastCategory = $cat
      $consecutiveFailures++
      $null = Write-R54ReviewerEvent -Run $Run -Type 'LLM_ATTEMPT_FAILED' -NowUtc (& $NowUtc) -Fields @{
        attempt = $attempt; provider = $Run.CurrentProvider; model = $Run.CurrentModel
        stepId = $StepId; errorCategory = $cat; message = $msg
        consecutiveFailures = $consecutiveFailures
      }
      if ($attempt -ge $policy.MaxRetries) { break }

      # 降级判定：连续失败达阈值、且还有切换额度时才切换，禁止无限切换。
      if ($consecutiveFailures -ge $policy.ConsecutiveFailuresToFallback -and $policy.SwitchesUsed -lt $policy.MaxSwitches -and -not $switchedThisCall) {
        $fromProvider = $Run.CurrentProvider; $fromModel = $Run.CurrentModel
        $policy.SwitchesUsed = $policy.SwitchesUsed + 1
        $Run.CurrentProvider = $policy.BackupProvider
        $Run.CurrentModel = $policy.BackupModel
        $switchedThisCall = $true
        $null = Write-R54ReviewerEvent -Run $Run -Type 'MODEL_SWITCH' -NowUtc (& $NowUtc) -Fields @{
          fromProvider = $fromProvider; fromModel = $fromModel
          toProvider = $Run.CurrentProvider; toModel = $Run.CurrentModel
          trigger = 'CONSECUTIVE_FAILURES'; triggerFailures = $consecutiveFailures
          triggerCategory = $cat; switchesUsed = $policy.SwitchesUsed; maxSwitches = $policy.MaxSwitches
          preConfigured = $policy.PreConfigured
        }
      }
      & $Sleep ([int]$policy.RetryBackoffMs)
    }
  }

  # 有界终态：耗尽后闭合 step，写失败终态，Main 可据此判定 FAILED 而不是无限等待。
  $Run.StepOpen = $false
  $Run.CurrentStep = $null
  $null = Write-R54ReviewerEvent -Run $Run -Type 'LLM_RETRY_EXHAUSTED' -NowUtc (& $NowUtc) -Fields @{
    attempts = $attempt; maxRetries = $policy.MaxRetries; lastErrorCategory = $lastCategory
    stepId = $StepId; provider = $Run.CurrentProvider; model = $Run.CurrentModel
    switchesUsed = $policy.SwitchesUsed
  }
  $null = Write-R54ReviewerExit -Run $Run -FinalStatus 'FAILED' -ExitCode 0 -LastErrorCategory $lastCategory -NowUtc (& $NowUtc)
  return [pscustomobject]@{
    ok = $false; attempt = $attempt; result = $null
    provider = $Run.CurrentProvider; model = $Run.CurrentModel
    lastErrorCategory = $lastCategory; switchesUsed = $policy.SwitchesUsed
    terminal = 'FAILED'; stepOpen = $Run.StepOpen
  }
}

function Write-R54ReviewerExit {
  param(
    [Parameter(Mandatory)]$Run,
    [Parameter(Mandatory)][ValidateSet('COMPLETED','FAILED','STALLED','TIMED_OUT','CANCELLED')][string]$FinalStatus,
    [int]$ExitCode = 0,
    [string]$LastErrorCategory = '',
    [Parameter(Mandatory)]$NowUtc,
    [datetime]$ProcessExitUtc = [datetime]::MinValue
  )
  $exit = [ordered]@{
    schema             = $script:R54ReviewerSchema
    reviewerRunId      = $Run.RunId
    sessionId          = $Run.SessionId
    finalStatus        = $FinalStatus
    exitCode           = $ExitCode
    lastErrorCategory  = $LastErrorCategory
    llmFailureRecorded = ($FinalStatus -eq 'FAILED')
    processExitRecorded = ($ProcessExitUtc -ne [datetime]::MinValue)
    provider           = $Run.CurrentProvider
    model              = $Run.CurrentModel
    switchesUsed       = $Run.Policy.SwitchesUsed
    maxSwitches        = $Run.Policy.MaxSwitches
    currentStep        = $Run.CurrentStep
    stepOpen           = $Run.StepOpen
    processId          = $Run.ProcessId
    processStartUtc    = $Run.ProcessStartUtc
    rawJsonlPath       = $Run.RawJsonlPath
    findingsPath       = $Run.FindingsPath
    checkpointPath     = $Run.CheckpointPath
    eventPath          = $Run.EventPath
    writtenUtc         = $NowUtc.ToString('o')
    processExitUtc     = $(if ($ProcessExitUtc -ne [datetime]::MinValue) { $ProcessExitUtc.ToString('o') } else { $null })
    evidenceStatus     = 'OBSERVED'
  }
  Write-R54ReviewerJsonAtomic -Object $exit -Path $Run.ExitPath
  $null = Write-R54ReviewerEvent -Run $Run -Type 'REVIEWER_EXIT' -NowUtc $NowUtc -Fields @{
    finalStatus = $FinalStatus; exitCode = $ExitCode; lastErrorCategory = $LastErrorCategory
    llmFailureRecorded = $exit.llmFailureRecorded; processExitRecorded = $exit.processExitRecorded
  }
  return $exit
}

function Watch-R54ReviewerProcess {
  param(
    [Parameter(Mandatory)]$Run,
    [Parameter(Mandatory)][int]$TargetPid,
    [datetime]$TargetStartUtc = [datetime]::MinValue,
    [int]$PollMilliseconds = 500,
    [int]$MaxSeconds = 3600,
    [Parameter(Mandatory)]$NowUtc,
    [Parameter(Mandatory)][scriptblock]$Sleep
  )
  $started = & $NowUtc
  $lastJsonlLength = -1
  $lastOutputUtc = $started
  $lastHeartbeatRaw = ''
  if (Test-Path -LiteralPath $Run.RawJsonlPath) {
    try { $lastJsonlLength = (Get-Item -LiteralPath $Run.RawJsonlPath).Length } catch { $lastJsonlLength = -1 }
  }
  $outcome = 'RUNNING'
  $reason = ''

  while ($true) {
    $now = & $NowUtc
    if (($now - $started).TotalSeconds -ge $MaxSeconds) { $outcome = 'TIMED_OUT'; $reason = "watch exceeded ${MaxSeconds}s"; break }

    $proc = $null
    try { $proc = Get-Process -Id $TargetPid -ErrorAction Stop } catch { $proc = $null }
    if ($null -eq $proc) {
      # PID 可能被复用，启动时间不符则不能断言是原进程死亡。
      $outcome = 'PROCESS_LOST'
      $reason = 'target pid not running'
      break
    }
    if ($TargetStartUtc -ne [datetime]::MinValue) {
      $delta = [math]::Abs(($proc.StartTime.ToUniversalTime() - $TargetStartUtc).TotalSeconds)
      if ($delta -gt 2) { $outcome = 'PROCESS_LOST'; $reason = 'pid reused (start time mismatch)'; break }
    }

    $len = -1
    if (Test-Path -LiteralPath $Run.RawJsonlPath) {
      try { $len = (Get-Item -LiteralPath $Run.RawJsonlPath).Length } catch { $len = -1 }
    }
    if ($len -ge 0 -and $lastJsonlLength -ge 0 -and $len -gt $lastJsonlLength) {
      $lastJsonlLength = $len
      $lastOutputUtc = $now
      $null = Write-R54ReviewerEvent -Run $Run -Type 'HEARTBEAT' -NowUtc $now -Fields @{ jsonlBytes = $len }
    }
    elseif ($len -ge 0 -and $lastJsonlLength -lt 0) {
      $lastJsonlLength = $len
    }

    if (($now - $lastOutputUtc).TotalSeconds -ge $Run.Policy.HeartbeatFreezeSeconds) {
      $outcome = 'OUTPUT_FROZEN'
      $reason = "no jsonl growth for $([int]($now - $lastOutputUtc).TotalSeconds)s"
      break
    }
    & $Sleep $PollMilliseconds
  }

  if ($outcome -ne 'RUNNING') {
    $null = Write-R54ReviewerEvent -Run $Run -Type $outcome -NowUtc (& $NowUtc) -Fields @{
      targetPid = $TargetPid; reason = $reason
      lastJsonlBytes = $lastJsonlLength
      lastOutputUtc = $lastOutputUtc.ToString('o')
      evidenceStatus = 'OBSERVED'
    }
    # PID 轮询只能证明进程不在，不能推断 LLM 失败原因：未知即证据不足。
    Write-R54ReviewerExit -Run $Run -FinalStatus 'FAILED' -ExitCode 0 `
      -LastErrorCategory $(if ($outcome -eq 'OUTPUT_FROZEN') { 'OTHER' } else { '' }) -NowUtc (& $NowUtc) | Out-Null
  }
  return [pscustomobject]@{
    outcome = $outcome; reason = $reason
    lastJsonlBytes = $lastJsonlLength
    lastOutputUtc = $lastOutputUtc.ToString('o')
    elapsedSeconds = [math]::Round(((& $NowUtc) - $started).TotalSeconds, 3)
    llmCauseKnown = $false
    evidenceStatus = $(if ($outcome -eq 'RUNNING') { 'OBSERVED' } else { 'INSUFFICIENT_EVIDENCE' })
  }
}

Export-ModuleMember -Function Get-R54ErrorCategory, New-R54ReviewerPolicy, New-R54ReviewerRun,
  Add-R54Finding, Save-R54Checkpoint, Resume-R54Reviewer, Invoke-R54LlmAttempt,
  Write-R54ReviewerExit, Watch-R54ReviewerProcess