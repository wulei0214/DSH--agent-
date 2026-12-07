#requires -Version 5.1
<#
  R56.Retry.psm1 —— RUNTIME-56 Worker B：有界重试 + 终态台账

  本模块修两个已复现的编排缺陷：

  R56-D-01 重试计数被循环重置
    R55 的 attemptIndex 写在 foreach 内、while 外，跨轮次回到 0，
    MaxWorkerAttempts 形同虚设。这里把计数放到**文件持久化台账**：
    每次 Register 都先读盘再 +1 再落盘，调用方无论新建多少个 ledger 对象、
    无论循环多少轮，都不可能把计数读回到 0。

  R56-D-02 SKIPPED / DISPATCH_FAILED 不进 verdict 汇总
    失败子任务没有 mainVerdict，聚合时被漏掉，出现「子任务被跳过却整体 MERGED」。
    这里用三态分列的终态记录（WorkerStatus / MainVerdict / IntegrationStatus）
    并在聚合时把 SKIPPED* 当作显式阻断，任何未完成项都不允许算成功。

  设计要点：
  - 无界等待是禁止的：New-R56Deadline 对 TimeoutSeconds / NoProgressSeconds <= 0 直接抛错。
  - 枚举硬校验：非法状态值一律抛错，不允许「未知=通过」。
  - 聚合判定 FAIL > INSUFFICIENT_EVIDENCE > PASS：缺字段是「证据不足」，不是通过。
#>

$script:R56LedgerSchema = 'r56.attempt-ledger/1'
$script:R56TerminalSchema = 'r56.terminal-record/1'

$script:R56TransientCategories = @('RATE_LIMIT', 'TIMEOUT', 'SERVER', 'EMPTY_RESPONSE', 'TRANSPORT')
$script:R56WorkerStatuses = @('COMPLETE', 'FAILED', 'STALLED', 'TIMED_OUT', 'CANCELLED', 'INCOMPLETE')
$script:R56MainVerdicts = @('ACCEPTED', 'REJECTED', 'INSUFFICIENT_EVIDENCE')
$script:R56IntegrationStatuses = @('MERGED', 'NOT_MERGED')

# ---------------------------------------------------------------------------
# 内部辅助（不导出）
# ---------------------------------------------------------------------------

function Get-R56UtcNowIso {
  return ([datetime]::UtcNow.ToString('o'))
}

function Resolve-R56FullPath {
  param([Parameter(Mandatory)][string]$Path)
  if ([string]::IsNullOrWhiteSpace($Path)) { throw 'R56_BAD_PATH: empty path' }
  return [IO.Path]::GetFullPath($Path)
}

function Get-R56CanonicalValue {
  param([string]$Value, [string[]]$Allowed)
  if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
  $v = $Value.Trim().ToUpperInvariant()
  if ($Allowed -contains $v) { return $v }
  return $null
}

# 读取台账磁盘状态。AllowMissing 时文件不存在返回空状态；存在但损坏则抛错（绝不静默重置计数）。
function Read-R56LedgerState {
  param(
    [Parameter(Mandatory)][string]$LedgerPath,
    [switch]$AllowMissing
  )

  $state = [pscustomobject]@{
    LedgerPath   = $LedgerPath
    Attempts     = @{}
    History      = New-Object System.Collections.ArrayList
    CreatedAtUtc = $null
  }

  if (Test-Path -LiteralPath $LedgerPath -PathType Container) {
    throw "R56_LEDGER_CORRUPT: ledger path is a directory: $LedgerPath"
  }
  if (-not (Test-Path -LiteralPath $LedgerPath -PathType Leaf)) {
    if ($AllowMissing) { return $state }
    throw "R56_LEDGER_MISSING: $LedgerPath"
  }

  $raw = [IO.File]::ReadAllText($LedgerPath, [Text.Encoding]::UTF8)
  if ([string]::IsNullOrWhiteSpace($raw)) {
    throw "R56_LEDGER_CORRUPT: empty ledger file: $LedgerPath"
  }
  try {
    $doc = $raw | ConvertFrom-Json
  } catch {
    throw "R56_LEDGER_CORRUPT: $LedgerPath -> $($_.Exception.Message)"
  }
  if ($null -eq $doc) { throw "R56_LEDGER_CORRUPT: null document: $LedgerPath" }
  if ($doc.schema -and ([string]$doc.schema) -ne $script:R56LedgerSchema) {
    throw "R56_LEDGER_SCHEMA: expected '$($script:R56LedgerSchema)' got '$($doc.schema)'"
  }
  if ($doc.createdAtUtc) { $state.CreatedAtUtc = [string]$doc.createdAtUtc }

  if ($doc.PSObject.Properties['attempts'] -and $null -ne $doc.attempts) {
    foreach ($p in $doc.attempts.PSObject.Properties) {
      $state.Attempts[$p.Name] = [int64]$p.Value
    }
  }
  if ($doc.PSObject.Properties['history'] -and $null -ne $doc.history) {
    foreach ($h in @($doc.history)) { $null = $state.History.Add($h) }
  }

  return $state
}

# 原子落盘：先写临时文件再替换，避免半截 JSON 被下一次读取当成「0 次」。
function Write-R56LedgerState {
  param([Parameter(Mandatory)]$State)

  $path = [string]$State.LedgerPath
  $dir = Split-Path -Parent $path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    $null = New-Item -ItemType Directory -Force -Path $dir
  }

  $created = $State.CreatedAtUtc
  if (-not $created) { $created = Get-R56UtcNowIso }

  $doc = [ordered]@{
    schema       = $script:R56LedgerSchema
    createdAtUtc = [string]$created
    updatedAtUtc = Get-R56UtcNowIso
    attempts     = $State.Attempts
    history      = @($State.History)
  }
  $json = $doc | ConvertTo-Json -Depth 12

  $tmp = $path + '.tmp-' + $PID
  [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
  if (Test-Path -LiteralPath $path -PathType Leaf) {
    Remove-Item -LiteralPath $path -Force
  }
  Move-Item -LiteralPath $tmp -Destination $path -Force
}

# 从记录里按名字取第一个非空值；支持 hashtable 与 PSCustomObject。
function Get-R56RecordValue {
  param($Record, [string[]]$Names)
  if ($null -eq $Record) { return $null }
  foreach ($n in $Names) {
    if ($Record -is [System.Collections.IDictionary]) {
      if ($Record.Contains($n) -and $null -ne $Record[$n] -and ([string]$Record[$n]) -ne '') {
        return $Record[$n]
      }
    } else {
      $p = $Record.PSObject.Properties[$n]
      if ($p -and $null -ne $p.Value -and ([string]$p.Value) -ne '') { return $p.Value }
    }
  }
  return $null
}

function Get-R56RecordText {
  param($Record)
  if ($null -eq $Record) { return '' }
  $parts = New-Object System.Collections.ArrayList
  $names = @('taskId', 'workerStatus', 'mainVerdict', 'integrationStatus', 'status', 'lifecycleStatus', 'skippedCode', 'reason', 'failureReason')
  foreach ($n in $names) {
    $v = Get-R56RecordValue -Record $Record -Names @($n)
    if ($null -ne $v) { $null = $parts.Add([string]$v) }
  }
  return ($parts -join ' | ')
}

# ---------------------------------------------------------------------------
# 1. 持久化重试台账
# ---------------------------------------------------------------------------

function New-R56AttemptLedger {
  <#
    .SYNOPSIS
      创建或加载持久化派发台账。文件已存在则原样读取，**不重置**任何计数。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$LedgerPath
  )

  $path = Resolve-R56FullPath -Path $LedgerPath
  $state = Read-R56LedgerState -LedgerPath $path -AllowMissing

  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
    $state.CreatedAtUtc = Get-R56UtcNowIso
    $null = Write-R56LedgerState -State $state
  }
  if (-not $state.CreatedAtUtc) { $state.CreatedAtUtc = Get-R56UtcNowIso }

  return [pscustomobject]@{
    schema       = $script:R56LedgerSchema
    LedgerPath   = $path
    createdAtUtc = [string]$state.CreatedAtUtc
    updatedAtUtc = Get-R56UtcNowIso
    attempts     = $state.Attempts
    history      = $state.History
  }
}

function Get-R56AttemptCount {
  <#
    .SYNOPSIS
      读取某任务已发生的派发次数。以磁盘为真源，故跨进程/跨循环可恢复。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]$Ledger,
    [Parameter(Mandatory)][string]$TaskId
  )

  $path = $null
  if ($null -ne $Ledger) { $path = $Ledger.LedgerPath }
  if ([string]::IsNullOrWhiteSpace($path)) { throw 'R56_BAD_LEDGER: Ledger has no LedgerPath' }
  $path = Resolve-R56FullPath -Path ([string]$path)

  if (Test-Path -LiteralPath $path -PathType Leaf) {
    $state = Read-R56LedgerState -LedgerPath $path
    if ($state.Attempts.ContainsKey($TaskId)) { return [int64]$state.Attempts[$TaskId] }
    return [int64]0
  }

  # 台账文件被外部删除时，退回到内存视图（仍然不会把已有计数当成 0 之外的猜测）。
  if ($null -ne $Ledger.attempts) {
    if ($Ledger.attempts -is [System.Collections.IDictionary]) {
      if ($Ledger.attempts.Contains($TaskId)) { return [int64]$Ledger.attempts[$TaskId] }
    } else {
      $p = $Ledger.attempts.PSObject.Properties[$TaskId]
      if ($p -and $null -ne $p.Value) { return [int64]$p.Value }
    }
  }
  return [int64]0
}

function Register-R56Attempt {
  <#
    .SYNOPSIS
      记一次派发：读盘 -> 计数 +1 -> 原子落盘，返回新的 attemptNumber。
    .DESCRIPTION
      计数唯一的真源是台账文件。函数本身不持有任何跨调用状态，
      因此「调用方每轮新建 ledger 对象」不会让计数回到 0（R56-D-01 的根因修复）。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]$Ledger,
    [Parameter(Mandatory)][string]$TaskId,
    [Parameter(Mandatory)][string]$Category
  )

  if ([string]::IsNullOrWhiteSpace($TaskId)) { throw 'R56_BAD_TASK_ID: empty taskId' }
  if ([string]::IsNullOrWhiteSpace($Category)) { throw 'R56_BAD_CATEGORY: empty category' }
  $path = $null
  if ($null -ne $Ledger) { $path = $Ledger.LedgerPath }
  if ([string]::IsNullOrWhiteSpace($path)) { throw 'R56_BAD_LEDGER: Ledger has no LedgerPath' }
  $path = Resolve-R56FullPath -Path ([string]$path)

  $state = Read-R56LedgerState -LedgerPath $path -AllowMissing

  $n = [int64]0
  if ($state.Attempts.ContainsKey($TaskId)) { $n = [int64]$state.Attempts[$TaskId] }
  $n = $n + 1
  $state.Attempts[$TaskId] = $n

  $cat = $Category.Trim().ToUpperInvariant()
  $null = $state.History.Add([ordered]@{
      taskId        = $TaskId
      attemptNumber = $n
      category      = $cat
      atUtc         = Get-R56UtcNowIso
    })

  $null = Write-R56LedgerState -State $state

  # 同步内存视图（便于调用方直接看 .attempts），但下一轮仍以磁盘为准。
  $Ledger.attempts = $state.Attempts
  $Ledger.history = $state.History
  $Ledger.updatedAtUtc = Get-R56UtcNowIso

  return [int64]$n
}

function Test-R56RetryAllowed {
  <#
    .SYNOPSIS
      判定是否允许再派发一次。返回对象 {allowed, retryAllowed, reason, attempts, maxAttempts, category, transient}。
    .DESCRIPTION
      attempts >= MaxAttempts -> allowed=$false, reason='EXHAUSTED'（有界重试，绝不无限重试）。
      分类不属于瞬时集合 -> allowed=$false, reason='NOT_TRANSIENT'（业务失败不重试）。
      注意：返回值是对象，调用方请用 .allowed / .retryAllowed 判定，不要直接 if(对象)。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$LedgerPath,
    [Parameter(Mandatory)][string]$TaskId,
    [Parameter(Mandatory)][int]$MaxAttempts,
    [Parameter(Mandatory)][string]$Category
  )

  if ($MaxAttempts -lt 1) {
    throw "R56_BAD_MAX_ATTEMPTS: MaxAttempts must be >= 1 (got $MaxAttempts); unbounded retry is forbidden"
  }

  $path = Resolve-R56FullPath -Path $LedgerPath
  $attempts = [int64]0
  if (Test-Path -LiteralPath $path -PathType Leaf) {
    $state = Read-R56LedgerState -LedgerPath $path
    if ($state.Attempts.ContainsKey($TaskId)) { $attempts = [int64]$state.Attempts[$TaskId] }
  }

  $cat = $Category.Trim().ToUpperInvariant()
  $transient = ($script:R56TransientCategories -contains $cat)

  $allowed = $false
  $reason = ''
  if ($attempts -ge $MaxAttempts) {
    $reason = 'EXHAUSTED'
  } elseif ($attempts -eq 0) {
    # 首次派发不是「重试」：它不受瞬时分类约束。
    # 把首次许可误耦合到重试分类，会让业务类任务（OTHER）连一次都跑不起来
    # ——R56 集成阶段实测到的缺陷（首次派发被 NOT_TRANSIENT 拒绝）。
    $allowed = $true
    $reason = 'FIRST_ATTEMPT'
  } elseif (-not $transient) {
    $reason = 'NOT_TRANSIENT'
  } else {
    $allowed = $true
    $reason = 'ALLOWED'
  }

  return [pscustomobject]@{
    allowed      = $allowed
    retryAllowed = $allowed
    reason       = $reason
    attempts     = $attempts
    maxAttempts  = $MaxAttempts
    category     = $cat
    transient    = $transient
  }
}

# ---------------------------------------------------------------------------
# 2. 瞬时故障分类
# ---------------------------------------------------------------------------

function Get-R56TransientCategory {
  <#
    .SYNOPSIS
      从 stderr 文本识别瞬时故障类别；识别不出就是 OTHER（业务失败，不重试）。
  #>
  [CmdletBinding()]
  param(
    [string]$StderrText
  )

  if ([string]::IsNullOrWhiteSpace($StderrText)) { return 'OTHER' }
  $l = ([string]$StderrText).ToLowerInvariant()

  if ($l -match 'rate[ _-]?limit' -or $l -match '(?:^|[^0-9])429(?:[^0-9]|$)' -or
      $l -match 'capacity is exhausted' -or $l -match 'too many requests' -or
      $l -match 'overloaded') {
    return 'RATE_LIMIT'
  }
  if ($l -match 'timed[ _-]?out' -or $l -match 'time[ _-]?out' -or $l -match 'etimedout') {
    return 'TIMEOUT'
  }
  if ($l -match '(?:^|[^0-9])50[0234](?:[^0-9]|$)' -or $l -match 'internal server error' -or
      $l -match 'service unavailable' -or $l -match 'bad gateway' -or
      $l -match 'server error' -or $l -match 'upstream error') {
    return 'SERVER'
  }
  if ($l -match 'empty response' -or $l -match 'empty body' -or $l -match 'empty content' -or
      $l -match 'no response' -or $l -match 'response was empty' -or $l -match '0-byte') {
    return 'EMPTY_RESPONSE'
  }
  if ($l -match 'econnreset' -or $l -match 'econnrefused' -or $l -match 'econnaborted' -or
      $l -match 'epipe' -or $l -match 'socket hang up' -or $l -match 'connection reset' -or
      $l -match 'connection refused' -or $l -match 'connection aborted' -or
      $l -match 'network is unreachable' -or $l -match 'enotfound' -or $l -match 'eai_again' -or
      $l -match 'tls handshake' -or $l -match 'getaddrinfo') {
    return 'TRANSPORT'
  }

  return 'OTHER'
}

# ---------------------------------------------------------------------------
# 3. 终态记录与聚合判定
# ---------------------------------------------------------------------------

function New-R56TerminalRecord {
  <#
    .SYNOPSIS
      生成三态分列的终态记录（WorkerStatus / MainVerdict / IntegrationStatus）。
    .DESCRIPTION
      硬约束（违反即抛错）：
        - 三个枚举只允许规定取值；
        - mainVerdict=REJECTED 必须有非空 reason；
        - 非 ACCEPTED 不得 integrationStatus=MERGED；
        - 带 skippedCode 的任务不得 ACCEPTED、不得 MERGED（SKIPPED 永远不是成功）。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$TaskId,
    [Parameter(Mandatory)][string]$WorkerStatus,
    [Parameter(Mandatory)][string]$MainVerdict,
    [Parameter(Mandatory)][string]$IntegrationStatus,
    [AllowEmptyString()][string]$Reason = '',
    [AllowEmptyString()][string]$SkippedCode = ''
  )

  if ([string]::IsNullOrWhiteSpace($TaskId)) { throw 'R56_BAD_TASK_ID: empty taskId' }
  $taskId = $TaskId.Trim()

  $ws = Get-R56CanonicalValue -Value $WorkerStatus -Allowed $script:R56WorkerStatuses
  if (-not $ws) {
    throw "R56_BAD_WORKER_STATUS: '$WorkerStatus' not in [$($script:R56WorkerStatuses -join ', ')]"
  }
  $mv = Get-R56CanonicalValue -Value $MainVerdict -Allowed $script:R56MainVerdicts
  if (-not $mv) {
    throw "R56_BAD_MAIN_VERDICT: '$MainVerdict' not in [$($script:R56MainVerdicts -join ', ')]"
  }
  $integ = Get-R56CanonicalValue -Value $IntegrationStatus -Allowed $script:R56IntegrationStatuses
  if (-not $integ) {
    throw "R56_BAD_INTEGRATION_STATUS: '$IntegrationStatus' not in [$($script:R56IntegrationStatuses -join ', ')]"
  }

  $skip = ''
  if (-not [string]::IsNullOrWhiteSpace($SkippedCode)) {
    $skip = $SkippedCode.Trim().ToUpperInvariant()
    if ($skip -notmatch '^SKIPPED') {
      throw "R56_BAD_SKIPPED_CODE: '$SkippedCode' must start with SKIPPED"
    }
    if ($mv -eq 'ACCEPTED') { throw "R56_SKIPPED_CANNOT_BE_ACCEPTED: task '$taskId' skipped but ACCEPTED" }
    if ($integ -eq 'MERGED') { throw "R56_SKIPPED_CANNOT_BE_MERGED: task '$taskId' skipped but MERGED" }
  }

  $reasonText = ''
  if ($null -ne $Reason) { $reasonText = ([string]$Reason).Trim() }
  if ([string]::IsNullOrEmpty($reasonText) -and $skip) { $reasonText = $skip }
  if ($mv -eq 'REJECTED' -and [string]::IsNullOrEmpty($reasonText)) {
    throw "R56_REJECTED_REQUIRES_REASON: task '$taskId' REJECTED without reason"
  }
  if ($mv -ne 'ACCEPTED' -and $integ -eq 'MERGED') {
    throw "R56_NON_ACCEPTED_CANNOT_MERGE: task '$taskId' mainVerdict=$mv but integrationStatus=MERGED"
  }

  return [pscustomobject][ordered]@{
    schema            = $script:R56TerminalSchema
    taskId            = $taskId
    workerStatus      = $ws
    mainVerdict       = $mv
    integrationStatus = $integ
    skippedCode       = $(if ($skip) { $skip } else { $null })
    reason            = $reasonText
    createdAtUtc      = Get-R56UtcNowIso
  }
}

function Get-R56RunOutcome {
  <#
    .SYNOPSIS
      聚合终态记录，给出 overall = PASS / FAIL / INSUFFICIENT_EVIDENCE。
    .DESCRIPTION
      判定顺序 FAIL > INSUFFICIENT_EVIDENCE > PASS：
        - 任何 WorkerStatus 非 COMPLETE、MainVerdict 非 ACCEPTED、IntegrationStatus 非 MERGED 都不算成功；
        - 出现 SKIPPED*（skippedCode 或 status/workerStatus/reason 里的 SKIPPED 文本）即 FAIL；
        - 缺字段（无 mainVerdict / 无 workerStatus / 无 integrationStatus）是证据不足，不是通过；
        - 空记录集合也是 INSUFFICIENT_EVIDENCE。
  #>
  [CmdletBinding()]
  param(
    [AllowNull()][object[]]$Records
  )

  if ($null -eq $Records) { $Records = @() }
  $list = @($Records)

  $failures = New-Object System.Collections.ArrayList
  $insufficients = New-Object System.Collections.ArrayList
  $blockers = New-Object System.Collections.ArrayList

  $countTotal = 0
  $countPassed = 0
  $countAccepted = 0
  $countRejected = 0
  $countInsuffEvidence = 0
  $countSkipped = 0
  $countFailedWorkers = 0
  $countNotMerged = 0

  $idx = 0
  foreach ($rec in $list) {
    $idx++
    $countTotal++
    $label = "record-$idx"
    $rawTaskId = Get-R56RecordValue -Record $rec -Names @('taskId', 'id')
    if ($null -ne $rawTaskId -and -not [string]::IsNullOrWhiteSpace([string]$rawTaskId)) {
      $label = ([string]$rawTaskId).Trim()
    }

    $recFail = New-Object System.Collections.ArrayList
    $recInsuf = New-Object System.Collections.ArrayList

    # --- SKIPPED* 检测：任何位置出现都构成阻断（D-02 回归点）---
    $text = Get-R56RecordText -Record $rec
    $skipCode = Get-R56RecordValue -Record $rec -Names @('skippedCode', 'skipCode')
    $isSkipped = $false
    if ($skipCode -and (([string]$skipCode).ToUpperInvariant() -match '^SKIPPED')) {
      $isSkipped = $true
      $null = $recFail.Add(([string]$skipCode).Trim().ToUpperInvariant())
    } elseif ($text -match 'SKIPPED') {
      $isSkipped = $true
      $m = [regex]::Match($text.ToUpperInvariant(), 'SKIPPED[A-Z_]*')
      $code = 'SKIPPED'
      if ($m.Success -and $m.Value.Length -gt 7) { $code = $m.Value }
      $null = $recFail.Add($code)
    }

    # --- 字段解析 ---
    $rawWs = Get-R56RecordValue -Record $rec -Names @('workerStatus')
    $ws = $null
    $wsInvalid = $false
    # 派发层状态本身就宣示了一次硬失败（不是「缺证据」）：即使没有 mainVerdict 也不能算证据不足了事。
    $statusDeclaresFailure = $false
    if ($null -ne $rawWs) {
      $ws = Get-R56CanonicalValue -Value ([string]$rawWs) -Allowed $script:R56WorkerStatuses
      if (-not $ws) { $wsInvalid = $true }
      elseif ($ws -ne 'COMPLETE') { $statusDeclaresFailure = $true }
    } else {
      $rawStatus = Get-R56RecordValue -Record $rec -Names @('status', 'lifecycleStatus')
      if ($null -ne $rawStatus) {
        $st = ([string]$rawStatus).Trim().ToUpperInvariant()
        switch ($st) {
          'COMPLETED' { $ws = 'COMPLETE' }
          'COMPLETE' { $ws = 'COMPLETE' }
          'FAILED' { $ws = 'FAILED'; $statusDeclaresFailure = $true }
          'DISPATCH_FAILED' { $ws = 'FAILED'; $statusDeclaresFailure = $true }
          'STALLED' { $ws = 'STALLED'; $statusDeclaresFailure = $true }
          'TIMED_OUT' { $ws = 'TIMED_OUT'; $statusDeclaresFailure = $true }
          'TIMEOUT' { $ws = 'TIMED_OUT'; $statusDeclaresFailure = $true }
          'CANCELLED' { $ws = 'CANCELLED'; $statusDeclaresFailure = $true }
          'CANCELED' { $ws = 'CANCELLED'; $statusDeclaresFailure = $true }
          'INCOMPLETE' { $ws = 'INCOMPLETE'; $statusDeclaresFailure = $true }
          default {
            if ($st -match '^SKIPPED') { $ws = 'INCOMPLETE'; $statusDeclaresFailure = $true } else { $wsInvalid = $true }
          }
        }
      }
    }

    $rawMv = Get-R56RecordValue -Record $rec -Names @('mainVerdict')
    $mv = $null
    $mvInvalid = $false
    if ($null -ne $rawMv) {
      $mv = Get-R56CanonicalValue -Value ([string]$rawMv) -Allowed $script:R56MainVerdicts
      if (-not $mv) { $mvInvalid = $true }
    }

    $rawInteg = Get-R56RecordValue -Record $rec -Names @('integrationStatus')
    $integ = $null
    $integInvalid = $false
    if ($null -ne $rawInteg) {
      $integ = Get-R56CanonicalValue -Value ([string]$rawInteg) -Allowed $script:R56IntegrationStatuses
      if (-not $integ) { $integInvalid = $true }
    }

    if ($wsInvalid) { $null = $recFail.Add('INVALID_WORKER_STATUS') }
    if ($mvInvalid) { $null = $recFail.Add('INVALID_MAIN_VERDICT') }
    if ($integInvalid) { $null = $recFail.Add('INVALID_INTEGRATION_STATUS') }

    # --- 三态判定 ---
    if ($null -eq $rawWs -and $null -eq (Get-R56RecordValue -Record $rec -Names @('status', 'lifecycleStatus'))) {
      if (-not $wsInvalid) { $null = $recInsuf.Add('MISSING_WORKER_STATUS') }
    } elseif (-not $ws -and -not $wsInvalid) {
      $null = $recInsuf.Add('MISSING_WORKER_STATUS')
    }

    if ($null -eq $rawMv) {
      # 状态已宣示失败 -> 明确 FAIL（缺 verdict 不能把已知失败洗成「证据不足」）；
      # 状态本身也不足 -> 才是证据不足。
      if ($statusDeclaresFailure -or $wsInvalid) { $null = $recFail.Add('MISSING_MAIN_VERDICT') }
      else { $null = $recInsuf.Add('MISSING_MAIN_VERDICT') }
    } elseif ($mv -eq 'REJECTED') {
      $null = $recFail.Add('REJECTED')
    } elseif ($mv -eq 'INSUFFICIENT_EVIDENCE') {
      $null = $recInsuf.Add('INSUFFICIENT_EVIDENCE')
    }

    if ($mv -eq 'ACCEPTED') {
      if ($ws -and $ws -ne 'COMPLETE') {
        $null = $recFail.Add('WORKER_NOT_COMPLETE')
      } elseif ($null -ne $ws -and $ws -eq 'COMPLETE') {
        if ($null -eq $rawInteg) {
          $null = $recInsuf.Add('MISSING_INTEGRATION_STATUS')
        } elseif ($integ -eq 'NOT_MERGED') {
          $null = $recFail.Add('NOT_MERGED')
        }
      }
    } elseif ($null -eq $rawMv -and $statusDeclaresFailure) {
      # 没有 verdict 却已宣示硬失败（FAILED/STALLED/TIMED_OUT/CANCELLED/INCOMPLETE/SKIPPED）
      # 一律显式记 FAIL，避免「失败子任务不进 verdict 汇总」再次发生（D-02）。
      $null = $recFail.Add('WORKER_NOT_COMPLETE')
    }
    if ($null -ne $rawInteg -and $integ -eq 'MERGED' -and $mv -and $mv -ne 'ACCEPTED') {
      $null = $recFail.Add('ILLEGAL_MERGED')
    }

    # --- 计数 ---
    if ($mv -eq 'ACCEPTED') { $countAccepted++ }
    if ($mv -eq 'REJECTED') { $countRejected++ }
    if ($mv -eq 'INSUFFICIENT_EVIDENCE') { $countInsuffEvidence++ }
    if ($isSkipped) { $countSkipped++ }
    if ($ws -and $ws -ne 'COMPLETE') { $countFailedWorkers++ }
    if ($integ -eq 'NOT_MERGED') { $countNotMerged++ }

    $recFail = @($recFail | Select-Object -Unique)
    $recInsuf = @($recInsuf | Select-Object -Unique)

    if ($recFail.Count -eq 0 -and $recInsuf.Count -eq 0) {
      $countPassed++
    }
    foreach ($c in $recFail) { $null = $failures.Add("$label`:$c"); $null = $blockers.Add("$label`:$c") }
    foreach ($c in $recInsuf) { $null = $insufficients.Add("$label`:$c"); $null = $blockers.Add("$label`:$c") }
  }

  if ($countTotal -eq 0) {
    $null = $insufficients.Add('NO_RECORDS')
    $null = $blockers.Add('NO_RECORDS')
  }

  $overall = 'PASS'
  if ($failures.Count -gt 0) {
    $overall = 'FAIL'
  } elseif ($insufficients.Count -gt 0) {
    $overall = 'INSUFFICIENT_EVIDENCE'
  }

  return [pscustomobject]@{
    overall           = $overall
    failureCount      = [int]$failures.Count
    insufficientCount = [int]$insufficients.Count
    counts            = [pscustomobject][ordered]@{
      total              = $countTotal
      passed             = $countPassed
      accepted           = $countAccepted
      rejected           = $countRejected
      insufficientEvidence = $countInsuffEvidence
      skipped            = $countSkipped
      failedWorkers      = $countFailedWorkers
      notMerged          = $countNotMerged
    }
    blockers          = [string[]]@($blockers)
    failures          = [string[]]@($failures)
    insufficients     = [string[]]@($insufficients)
  }
}

# ---------------------------------------------------------------------------
# 4. 截止时间（禁止无界等待）
# ---------------------------------------------------------------------------

function New-R56Deadline {
  <#
    .SYNOPSIS
      生成 deadline 对象。TimeoutSeconds / NoProgressSeconds 任一 <= 0 直接抛错。
    .DESCRIPTION
      StartUtc 若是 Unspecified 视作 UTC；Local 会先转 UTC。
      返回 deadlineUtc 为 [datetime]（UTC），同时给 deadlineUtcIso 便于序列化。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][datetime]$StartUtc,
    [Parameter(Mandatory)][int]$TimeoutSeconds,
    [Parameter(Mandatory)][int]$NoProgressSeconds
  )

  if ($TimeoutSeconds -le 0) {
    throw "R56_BAD_DEADLINE: TimeoutSeconds must be > 0 (got $TimeoutSeconds); unbounded wait is forbidden"
  }
  if ($NoProgressSeconds -le 0) {
    throw "R56_BAD_DEADLINE: NoProgressSeconds must be > 0 (got $NoProgressSeconds); unbounded wait is forbidden"
  }

  $start = $StartUtc
  if ($start.Kind -eq [System.DateTimeKind]::Local) { $start = $start.ToUniversalTime() }
  elseif ($start.Kind -eq [System.DateTimeKind]::Unspecified) {
    $start = [datetime]::SpecifyKind($start, [System.DateTimeKind]::Utc)
  }

  $deadline = $start.AddSeconds([double]$TimeoutSeconds)
  $progressDeadline = $start.AddSeconds([double]$NoProgressSeconds)

  return [pscustomobject]@{
    schema                 = 'r56.deadline/1'
    startUtc               = $start
    startUtcIso            = $start.ToString('o')
    timeoutSeconds         = $TimeoutSeconds
    noProgressSeconds      = $NoProgressSeconds
    deadlineUtc            = $deadline
    deadlineUtcIso         = $deadline.ToString('o')
    noProgressDeadlineUtc  = $progressDeadline
    noProgressDeadlineIso  = $progressDeadline.ToString('o')
  }
}

function Test-R56DeadlineExceeded {
  <#
    .SYNOPSIS
      当前时间是否已超过总 deadline。严格大于才算超；等于边界不算。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]$Deadline,
    [datetime]$NowUtc
  )

  if ($null -eq $Deadline) { throw 'R56_BAD_DEADLINE: null deadline' }
  $dl = $Deadline.deadlineUtc
  if ($null -eq $dl) { throw 'R56_BAD_DEADLINE: deadline object has no deadlineUtc' }
  if ($dl -is [datetime]) {
    $dlUtc = $dl
  } else {
    $dlUtc = [datetime]::Parse([string]$dl, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
  }
  if ($dlUtc.Kind -eq [System.DateTimeKind]::Local) { $dlUtc = $dlUtc.ToUniversalTime() }
  elseif ($dlUtc.Kind -eq [System.DateTimeKind]::Unspecified) {
    $dlUtc = [datetime]::SpecifyKind($dlUtc, [System.DateTimeKind]::Utc)
  }

  $now = [datetime]::UtcNow
  if ($PSBoundParameters.ContainsKey('NowUtc')) {
    $now = $NowUtc
    if ($now.Kind -eq [System.DateTimeKind]::Local) { $now = $now.ToUniversalTime() }
    elseif ($now.Kind -eq [System.DateTimeKind]::Unspecified) {
      $now = [datetime]::SpecifyKind($now, [System.DateTimeKind]::Utc)
    }
  }

  return ($now -gt $dlUtc)
}

Export-ModuleMember -Function @(
  'New-R56AttemptLedger',
  'Get-R56AttemptCount',
  'Register-R56Attempt',
  'Test-R56RetryAllowed',
  'Get-R56TransientCategory',
  'New-R56TerminalRecord',
  'Get-R56RunOutcome',
  'New-R56Deadline',
  'Test-R56DeadlineExceeded'
)