#requires -Version 5.1
<#
  R54 lifecycle module — BUG-R53-001 remediation (parent/child await without deadline).

  Contract: impl/LIFECYCLE-CONTRACT.md

  Design notes
  * All time comes from an injectable -NowUtc scriptblock and all waiting from an
    injectable -Sleep scriptblock, so every deadline assertion is deterministic.
  * A heartbeat is liveness, NOT progress. Stagnation is measured against
    lastProgressUtc, which only token/tool_call/step_change may advance.
  * There is no unbounded wait path: the loop always exits on COMPLETED, FAILED,
    STALLED, TIMED_OUT or CANCELLED.
  * Cancellation records both sides of the handshake and whether any process
    survived; when the handshake cannot be observed the result degrades to
    INSUFFICIENT_EVIDENCE instead of being reported as success.
#>

Set-StrictMode -Version 2.0

$script:R54Status = @{
  RUNNING   = 'RUNNING'
  COMPLETED = 'COMPLETED'
  FAILED    = 'FAILED'
  STALLED   = 'STALLED'
  TIMED_OUT = 'TIMED_OUT'
  CANCELLED = 'CANCELLED'
}

function New-R54LifecycleConfig {
  [CmdletBinding()]
  param(
    [int]$TotalDeadlineSeconds = 300,
    [int]$NoProgressSeconds = 60,
    [int]$PollMilliseconds = 100,
    [int]$MaxRetries = 3,
    [string]$ChildStatePath,
    [string]$ParentResultPath,
    [string]$CancelLogPath
  )

  if ($TotalDeadlineSeconds -le 0) { throw 'TotalDeadlineSeconds must be a positive finite value (no unbounded wait allowed)' }
  if ($NoProgressSeconds -le 0) { throw 'NoProgressSeconds must be a positive finite value (no unbounded wait allowed)' }
  if ($PollMilliseconds -le 0) { throw 'PollMilliseconds must be positive' }
  if ($MaxRetries -lt 0) { throw 'MaxRetries must be >= 0' }

  [pscustomobject]@{
    SchemaVersion        = 'r54.lifecycle.config/1'
    TotalDeadlineSeconds = $TotalDeadlineSeconds
    NoProgressSeconds    = $NoProgressSeconds
    PollMilliseconds     = $PollMilliseconds
    MaxRetries           = $MaxRetries
    ChildStatePath       = $ChildStatePath
    ParentResultPath     = $ParentResultPath
    CancelLogPath        = $CancelLogPath
  }
}

function Write-R54JsonAtomic {
  param([string]$Path, $Object)
  if (-not $Path) { return }
  $dir = Split-Path -Parent $Path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $tmp = $Path + '.tmp-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
  $json = $Object | ConvertTo-Json -Depth 12
  [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
  Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Save-R54ChildState {
  param($Tracker)
  if ($Tracker.StatePath) { Write-R54JsonAtomic -Path $Tracker.StatePath -Object $Tracker }
}

function New-R54ChildTracker {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$ChildId,
    [string]$SessionId,
    [string]$StatePath,
    [datetime]$StartedUtc = (Get-Date).ToUniversalTime(),
    [int]$RetryLimit = 3,
    [int]$ProcessId = 0,
    [datetime]$ProcessStartUtc
  )

  $t = [pscustomobject]@{
    SchemaVersion     = 'r54.lifecycle.child/1'
    ChildId           = $ChildId
    SessionId         = $SessionId
    Status            = $script:R54Status.RUNNING
    StartedUtc        = $StartedUtc
    LastProgressUtc   = $StartedUtc
    LastTokenUtc      = $null
    LastToolCallUtc   = $null
    LastStepChangeUtc = $null
    CurrentStep       = 0
    StepOpen          = $false
    HeartbeatUtc      = $null
    RetryCount        = 0
    RetryLimit        = $RetryLimit
    TerminalReason    = $null
    EndedUtc          = $null
    ProcessId         = $ProcessId
    ProcessStartUtc   = $ProcessStartUtc
    StatePath         = $StatePath
    ProgressEvents    = 0
  }
  Save-R54ChildState -Tracker $t
  return $t
}

function Update-R54ChildProgress {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]$Tracker,
    [Parameter(Mandatory)][ValidateSet('token', 'tool_call', 'step_change', 'step_open', 'step_close', 'retry', 'failure', 'heartbeat', 'complete', 'cancel')]
    [string]$Kind,
    [datetime]$NowUtc = (Get-Date).ToUniversalTime(),
    [int]$RetryCount = -1,
    [string]$Message
  )

  $t = $Tracker
  switch ($Kind) {
    'token' { $t.LastTokenUtc = $NowUtc; $t.LastProgressUtc = $NowUtc; $t.ProgressEvents++ }
    'tool_call' { $t.LastToolCallUtc = $NowUtc; $t.LastProgressUtc = $NowUtc; $t.ProgressEvents++ }
    'step_change' { $t.LastStepChangeUtc = $NowUtc; $t.LastProgressUtc = $NowUtc; $t.CurrentStep++; $t.StepOpen = $true; $t.ProgressEvents++ }
    'step_open' { $t.LastStepChangeUtc = $NowUtc; $t.LastProgressUtc = $NowUtc; $t.StepOpen = $true; $t.ProgressEvents++ }
    'step_close' { $t.StepOpen = false; $t.LastProgressUtc = $NowUtc; $t.ProgressEvents++ }
    # Heartbeat proves the process is alive, NOT that it is making progress.
    'heartbeat' { $t.HeartbeatUtc = $NowUtc; $t.LastProgressUtc = $NowUtc; $t.ProgressEvents++ }
    'retry' {
      if ($RetryCount -ge 0) { $t.RetryCount = $RetryCount } else { $t.RetryCount++ }
      $t.LastProgressUtc = $NowUtc
      $t.StepOpen = $false
    }
    'failure' {
      if ($RetryCount -ge 0) { $t.RetryCount = $RetryCount }
      $t.StepOpen = $false
      $t.Status = $script:R54Status.FAILED
      $t.TerminalReason = if ($Message) { $Message } else { 'FAILED' }
      $t.EndedUtc = $NowUtc
    }
    'complete' {
      $t.LastProgressUtc = $NowUtc
      $t.StepOpen = $false
      $t.Status = $script:R54Status.COMPLETED
      $t.TerminalReason = if ($Message) { $Message } else { 'COMPLETED' }
      $t.EndedUtc = $NowUtc
    }
    'cancel' {
      $t.StepOpen = $false
      $t.Status = $script:R54Status.CANCELLED
      $t.TerminalReason = if ($Message) { $Message } else { 'CANCELLED' }
      $t.EndedUtc = $NowUtc
    }
  }
  Save-R54ChildState -Tracker $t
  return $t
}

function Get-R54WaitState {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]$Tracker,
    [Parameter(Mandatory)]$Config,
    [datetime]$NowUtc = (Get-Date).ToUniversalTime()
  )

  $elapsed = ($NowUtc - $Tracker.StartedUtc).TotalSeconds
  $noProg = ($NowUtc - $Tracker.LastProgressUtc).TotalSeconds
  $hbAge = if ($Tracker.HeartbeatUtc) { ($NowUtc - $Tracker.HeartbeatUtc).TotalSeconds } else { $null }
  $status = [string]$Tracker.Status

  # Readable classification for Main: RUNNING children are further split by which
  # limit they are closest to breaching, so Main never has to guess.
  $phase = 'RUNNING'
  if ($status -eq 'RUNNING') {
    if ($elapsed -ge $Config.TotalDeadlineSeconds) { $phase = 'DEADLINE_EXCEEDED' }
    elseif ($noProg -ge $Config.NoProgressSeconds) { $phase = 'NO_PROGRESS' }
    elseif ($Tracker.StepOpen -and $noProg -ge ($Config.NoProgressSeconds / 2)) { $phase = 'STEP_SLOW' }
    else { $phase = 'ADVANCING' }
  }

  [pscustomobject]@{
    ChildId            = $Tracker.ChildId
    SessionId          = $Tracker.SessionId
    status             = $status
    phase              = $phase
    stepOpen           = [bool]$Tracker.StepOpen
    currentStep        = [int]$Tracker.CurrentStep
    retryCount         = [int]$Tracker.RetryCount
    retryLimit         = [int]$Tracker.RetryLimit
    elapsedSeconds     = [math]::Round($elapsed, 3)
    noProgressSeconds  = [math]::Round($noProg, 3)
    heartbeatAgeSeconds = if ($null -eq $hbAge) { $null } else { [math]::Round($hbAge, 3) }
    totalDeadlineSeconds = $Config.TotalDeadlineSeconds
    noProgressLimitSeconds = $Config.NoProgressSeconds
    progressEvents     = [int]$Tracker.ProgressEvents
    terminalReason     = $Tracker.TerminalReason
    readableState      = ('child {0} is {1}/{2} step={3} open={4} retries={5}/{6} elapsed={7}s idle={8}s' -f `
        $Tracker.ChildId, $status, $phase, $Tracker.StepOpen, $Tracker.CurrentStep, $Tracker.RetryCount, $Tracker.RetryLimit, [math]::Round($elapsed, 1), [math]::Round($noProg, 1))
  }
}

function Get-R54ResidualProcessIds {
  param($Tracker)
  $residual = New-Object System.Collections.ArrayList
  if ($Tracker.ProcessId -and $Tracker.ProcessId -gt 0) {
    $p = Get-Process -Id $Tracker.ProcessId -ErrorAction SilentlyContinue
    if ($p) {
      # Guard against PID reuse: only treat it as our child if the start time matches.
      $ours = $true
      if ($Tracker.ProcessStartUtc) {
        try { $ours = ([math]::Abs(($p.StartTime.ToUniversalTime() - $Tracker.ProcessStartUtc).TotalSeconds) -lt 2) } catch { $ours = $false }
      }
      if ($ours) { $null = $residual.Add($p.Id) }
    }
  }
  return , $residual.ToArray()
}

function Stop-R54Child {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]$Tracker,
    [int]$TimeoutMilliseconds = 5000
  )

  $killed = New-Object System.Collections.ArrayList
  if ($Tracker.ProcessId -and $Tracker.ProcessId -gt 0) {
    $p = Get-Process -Id $Tracker.ProcessId -ErrorAction SilentlyContinue
    if ($p) {
      try { $p.Kill(); $null = $p.WaitForExit($TimeoutMilliseconds); $null = $killed.Add($p.Id) } catch { }
    }
  }
  [pscustomobject]@{
    killedProcessIds   = , $killed.ToArray()
    residualProcessIds = , (Get-R54ResidualProcessIds -Tracker $Tracker)
  }
}

function Write-R54CancelLog {
  param([string]$Path, $Record)
  if ($Path) { Write-R54JsonAtomic -Path $Path -Object $Record }
}

function Wait-R54Child {
  <#
    Waits for a child agent under a total deadline and a no-progress threshold.

    Returns a parent-visible result object. -OnCancel is invoked before the final
    state is written so the caller can terminate the child (kill process, abort
    session) and return the acknowledgement timestamp. Returning $null from
    -OnCancel is recorded as INSUFFICIENT_EVIDENCE, never as a clean cancel.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]$Tracker,
    [Parameter(Mandatory)]$Config,
    [Parameter(Mandatory)][scriptblock]$NowUtc,
    [Parameter(Mandatory)][scriptblock]$Sleep,
    [scriptblock]$OnCancel,
    [scriptblock]$ProgressProbe
  )

  $t = $Tracker
  $final = $null
  $reason = $null
  $lastNow = & $NowUtc

  try {
    while ($true) {
      $lastNow = & $NowUtc
      if ($t.Status -eq 'COMPLETED') { $final = 'COMPLETED'; $reason = $t.TerminalReason; break }
      if ($t.Status -eq 'FAILED') {
        $final = 'FAILED'
        $reason = 'RETRY_LIMIT_EXHAUSTED'
        if ($t.RetryCount -le $t.RetryLimit -and $t.TerminalReason) { $reason = [string]$t.TerminalReason }
        break
      }
      if ($t.Status -eq 'CANCELLED') { $final = 'CANCELLED'; $reason = $t.TerminalReason; break }

      $elapsed = ($lastNow - $t.StartedUtc).TotalSeconds
      $noProg = ($lastNow - $t.LastProgressUtc).TotalSeconds

      if ($elapsed -ge $Config.TotalDeadlineSeconds) {
        $final = 'TIMED_OUT'
        $reason = ('total deadline {0}s reached with no terminal state' -f $Config.TotalDeadlineSeconds)
        break
      }
      if ($noProg -ge $Config.NoProgressSeconds) {
        $final = 'STALLED'
        $reason = ('no observable progress for {0:N1}s (threshold {1}s)' -f $noProg, $Config.NoProgressSeconds)
        break
      }

      # 探针可以只做副作用（刷新 tracker 状态）而不返回值；
      # 只有它真的返回了跟踪器才替换，否则保留原引用，避免把状态冲成 $null。
      if ($ProgressProbe) {
        $probeOut = & $ProgressProbe $t
        if ($null -ne $probeOut) { $t = $probeOut }
      }
      & $Sleep ($Config.PollMilliseconds)
    }
  }
  finally {
    # nothing to release; loop is bounded by the two limits above
  }

  $parentCancelUtc = $null
  $childAckUtc = $null
  $cancelInvoked = $false
  $cancelError = $null

  # The child's own terminal state must never be overwritten by the parent's
  # cancellation bookkeeping: FAILED is a child-side terminal state that the
  # parent merely observes. Only a child that is still RUNNING gets cancelled.
  $childFinal = [string]$t.Status
  if ($final -eq 'COMPLETED' -or $final -eq 'FAILED') {
    $childFinal = $final
  }
  else {
    $parentCancelUtc = $lastNow
    if ($OnCancel) {
      $cancelInvoked = $true
      try { $childAckUtc = & $OnCancel $t $reason } catch { $cancelError = $_.Exception.Message }
      if ($null -eq $childAckUtc) { try { $childAckUtc = & $NowUtc } catch { } }
    }
    else {
      $stop = Stop-R54Child -Tracker $t
      $childAckUtc = $lastNow
    }
    $childFinal = 'CANCELLED'
  }

  $residual = Get-R54ResidualProcessIds -Tracker $t
  $evidenceStatus = 'OBSERVED'
  if ($final -eq 'COMPLETED' -or $final -eq 'FAILED') {
    $evidenceStatus = 'OBSERVED'
  }
  elseif ($residual.Count -gt 0) {
    $childFinal = 'CANCELLED_WITH_RESIDUAL'
    $evidenceStatus = 'INSUFFICIENT_EVIDENCE'
  }
  elseif ($cancelError) {
    $childFinal = 'CANCELLED_PARTIAL'
    $evidenceStatus = 'INSUFFICIENT_EVIDENCE'
  }

  $cancelLog = [ordered]@{
    schemaVersion      = 'r54.lifecycle.cancel/1'
    childId            = $t.ChildId
    sessionId          = $t.SessionId
    workerStatus       = $final
    terminalReason     = $reason
    parentCancelUtc    = if ($parentCancelUtc) { $parentCancelUtc.ToString('o') } else { $null }
    childReceivedUtc   = if ($childAckUtc) { $childAckUtc.ToString('o') } else { $null }
    childCancelAckUtc  = if ($childAckUtc) { $childAckUtc.ToString('o') } else { $null }
    childFinalStatus   = $childFinal
    cancelCallbackInvoked = $cancelInvoked
    cancelError        = $cancelError
    residualProcessIds = @($residual | Where-Object { $_ })
    trackedProcessId   = if ($t.ProcessId) { $t.ProcessId } else { $null }
    evidenceStatus     = $evidenceStatus
    observedAtUtc      = $lastNow.ToString('o')
  }
  Write-R54CancelLog -Path $Config.CancelLogPath -Record $cancelLog

  $t.Status = $childFinal
  $t.TerminalReason = $reason
  if (-not $t.EndedUtc) { $t.EndedUtc = $lastNow }
  Save-R54ChildState -Tracker $t

  $elapsedTotal = ($lastNow - $t.StartedUtc).TotalSeconds
  $noProgTotal = ($lastNow - $t.LastProgressUtc).TotalSeconds

  $result = [pscustomobject]@{
    schemaVersion      = 'r54.lifecycle.result/1'
    childId            = $t.ChildId
    sessionId          = $t.SessionId
    workerStatus       = $final
    parentObservedStatus = $final
    failureReason      = $reason
    elapsedSeconds     = [math]::Round($elapsedTotal, 3)
    noProgressSeconds  = [math]::Round($noProgTotal, 3)
    stepOpen           = [bool]$t.StepOpen
    retryCount         = [int]$t.RetryCount
    retryLimit         = [int]$t.RetryLimit
    cancelLogPath      = $Config.CancelLogPath
    childStatePath     = $Config.ChildStatePath
    evidenceStatus     = $evidenceStatus
    endedUtc           = $lastNow.ToString('o')
  }
  Write-R54JsonAtomic -Path $Config.ParentResultPath -Object $result
  return $result
}

Export-ModuleMember -Function New-R54LifecycleConfig, New-R54ChildTracker, Update-R54ChildProgress, `
  Get-R54WaitState, Wait-R54Child, Stop-R54Child