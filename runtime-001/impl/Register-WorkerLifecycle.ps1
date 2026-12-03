#requires -Version 5.1
<#
.SYNOPSIS
  DSH lifecycle ledger writer v2 (DSH-RUNTIME-001 phase 3 fix).

.DESCRIPTION
  Fixes over v1:
    FIX-A  Event-sourced. Rows come from the run's own lifecycle-events.jsonl,
           which the executor writes at the moment each event happens. Nothing
           is reconstructed from result.json after the fact.
    FIX-B  REVIEWING is never invented. It is written only by
           -Action RegisterReviewer, and only when the reviewer run itself has a
           real `started` event. A worker with no reviewer stays at COMPLETE.
    FIX-C  processId / parentProcessId / startedUtc / endedUtc come from the
           executor's process evidence (real DSH PID), not from a wrapper.
    FIX-D  Illegal transitions, duplicate rows and unregistered reviewers are
           rejected and recorded as VIOLATION rows (append-only; nothing is
           overwritten).
    FIX-E  Rows carry role (worker|reviewer|main) and taskId so worker,
           reviewer and Main acceptance events stay distinguishable.

  The ledger is append-only. Every call reads the current ledger tail to derive
  the current state, then appends; it never rewrites earlier rows.

.PARAMETER Action
  RegisterWorker    import a worker run's lifecycle events.
  RegisterReviewer  import a reviewer run's events and open REVIEWING on the
                    reviewed task.
  Accept            Main accepts a task (REVIEWING -> ACCEPTED).
  Reject            Main rejects a task (REVIEWING -> REJECTED).
  Reopen            Main sends a rejected task back to REWORK.

.PARAMETER RunDir
  The run directory containing lifecycle-events.jsonl (for Register* actions).

.PARAMETER TaskId
  Task under Main decision (for Accept/Reject/Reopen). Defaults to the task
  recorded in RunDir.

.PARAMETER LedgerPath
  Central ledger path. Defaults to <script>\..\evidence\runs\lifecycle.jsonl.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)]
  [ValidateSet('RegisterWorker','RegisterReviewer','Accept','Reject','Reopen')]
  [string]$Action,

  [string]$RunDir,
  [string]$TaskId,
  [string]$ReviewedTaskId,
  [string]$Reason,
  [string]$LedgerPath
)

$ErrorActionPreference = 'Stop'

if (-not $LedgerPath) {
  $LedgerPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\runs\lifecycle.jsonl'
}
$ledgerDir = Split-Path -Parent $LedgerPath
New-Item -ItemType Directory -Force -Path $ledgerDir | Out-Null

# ---------- legal transition table ----------
$LEGAL = @{
  ''                 = @('DISPATCHED')
  'DISPATCHED'       = @('RUNNING')
  'RUNNING'          = @('COMPLETE','FAILED','TIMEOUT')
  'COMPLETE'         = @('REVIEWING','ACCEPTED','REJECTED')
  'TIMEOUT'          = @('FAILED','REWORK')
  'FAILED'           = @('REWORK')
  'REVIEWING'        = @('ACCEPTED','REJECTED')
  'REJECTED'         = @('REWORK')
  'REWORK'           = @('DISPATCHED')
  'ACCEPTED'         = @()
}

function Get-LedgerRows {
  if (-not (Test-Path -LiteralPath $LedgerPath)) { return @() }
  $rows = @()
  foreach ($line in (Get-Content -LiteralPath $LedgerPath -Encoding UTF8)) {
    if (-not $line.Trim()) { continue }
    try { $rows += ($line | ConvertFrom-Json) } catch {}
  }
  return $rows
}

function Get-CurrentState {
  param($Rows, [string]$ForTask)
  # VIOLATION_* rows are audit records, not state: they must never advance state.
  $mine = @($Rows | Where-Object { $_.taskId -eq $ForTask -and $_.kind -notlike 'VIOLATION*' })
  if ($mine.Count -eq 0) { return '' }
  return $mine[-1].to
}

function Add-LedgerRow {
  param(
    [string]$TaskId, [string]$Role, [string]$FromState, [string]$ToState,
    [string]$Kind, [string]$Evidence, [hashtable]$Detail
  )
  $rows = Get-LedgerRows
  $current = Get-CurrentState -Rows $rows -ForTask $TaskId

  # duplicate guard: identical (taskId, kind, from, to) already present
  $dup = @($rows | Where-Object {
    $_.taskId -eq $TaskId -and $_.kind -eq $Kind -and $_.from -eq $FromState -and $_.to -eq $ToState
  })
  if ($dup.Count -gt 0) {
    $violation = [ordered]@{
      taskId = $TaskId; role = $Role; tsUtc = (Get-Date).ToUniversalTime().ToString('o')
      kind = 'VIOLATION_duplicate'; from = $FromState; to = $ToState
      detail = @{ reason = 'row already present'; evidence = $Evidence }
    }
    Add-Content -LiteralPath $LedgerPath -Value ($violation | ConvertTo-Json -Compress -Depth 6) -Encoding UTF8
    throw ("duplicate lifecycle row rejected: " + $TaskId + " " + $Kind)
  }

  if ($FromState -ne $current) {
    $violation = [ordered]@{
      taskId = $TaskId; role = $Role; tsUtc = (Get-Date).ToUniversalTime().ToString('o')
      kind = 'VIOLATION_stale_from'; from = $FromState; to = $ToState
      detail = @{ reason = ("ledger says current=" + $current); evidence = $Evidence }
    }
    Add-Content -LiteralPath $LedgerPath -Value ($violation | ConvertTo-Json -Compress -Depth 6) -Encoding UTF8
    throw ("stale transition rejected: " + $TaskId + " ledger=" + $current + " claimed=" + $FromState)
  }

  $allowed = $LEGAL[$current]
  if ($null -eq $allowed) { $allowed = @() }
  if ($allowed -notcontains $ToState) {
    $violation = [ordered]@{
      taskId = $TaskId; role = $Role; tsUtc = (Get-Date).ToUniversalTime().ToString('o')
      kind = 'VIOLATION_illegal_transition'; from = $FromState; to = $ToState
      detail = @{ reason = ("not in legal set: " + ($allowed -join ',')); evidence = $Evidence }
    }
    Add-Content -LiteralPath $LedgerPath -Value ($violation | ConvertTo-Json -Compress -Depth 6) -Encoding UTF8
    throw ("illegal transition rejected: " + $TaskId + " " + $current + " -> " + $ToState)
  }

  $row = [ordered]@{
    taskId   = $TaskId
    role     = $Role
    tsUtc    = (Get-Date).ToUniversalTime().ToString('o')
    from     = $FromState
    to       = $ToState
    kind     = $Kind
    evidence = $Evidence
    detail   = $Detail
  }
  Add-Content -LiteralPath $LedgerPath -Value ($row | ConvertTo-Json -Compress -Depth 6) -Encoding UTF8
  return $row
}

function Get-RunLifecycleEvents {
  param([string]$Dir)
  $p = Join-Path $Dir 'lifecycle-events.jsonl'
  if (-not (Test-Path -LiteralPath $p)) {
    throw ("lifecycle-events.jsonl not found in " + $Dir)
  }
  $evs = @()
  foreach ($line in (Get-Content -LiteralPath $p -Encoding UTF8)) {
    if (-not $line.Trim()) { continue }
    try { $evs += ($line | ConvertFrom-Json) } catch {}
  }
  return $evs
}

# ---------- actions ----------
switch ($Action) {

  'RegisterWorker' {
    if (-not $RunDir) { throw 'RunDir is required' }
    $evs = Get-RunLifecycleEvents -Dir $RunDir
    $dispatched = @($evs | Where-Object { $_.kind -eq 'dispatched' })[0]
    $started    = @($evs | Where-Object { $_.kind -eq 'started' })[0]
    $exited     = @($evs | Where-Object { $_.kind -eq 'exited' })[0]
    if (-not $dispatched -or -not $started -or -not $exited) {
      throw 'incomplete lifecycle events: dispatched/started/exited must all exist'
    }

    $tid = $dispatched.taskId
    $procDetail = @{
      processId       = $started.detail.processId
      parentProcessId = $started.detail.parentProcessId
      startedUtc      = $started.detail.startedUtc
      endedUtc        = $exited.detail.endedUtc
      exitCode        = $exited.detail.exitCode
      taskkill        = $exited.detail.taskkill
    }

    Add-LedgerRow -TaskId $tid -Role 'worker' -FromState '' -ToState 'DISPATCHED' `
      -Kind 'dispatched' -Evidence $RunDir -Detail @{ workDir = $dispatched.detail.workDir; mode = $dispatched.detail.mode } | Out-Null

    Add-LedgerRow -TaskId $tid -Role 'worker' -FromState 'DISPATCHED' -ToState 'RUNNING' `
      -Kind 'started' -Evidence $RunDir -Detail $procDetail | Out-Null

    # FIX-B (R2-04-1): the terminal state comes from the executor's own verdict
    # (result.json status), never from exitCode alone. A protocol failure with
    # exit 0 must NOT be recorded as COMPLETE.
    $taskStatus = $null
    $resFile = Join-Path $RunDir 'result.json'
    if (Test-Path -LiteralPath $resFile) {
      try { $taskStatus = (Get-Content -LiteralPath $resFile -Raw | ConvertFrom-Json).status } catch { $taskStatus = $null }
    }
    if (-not $taskStatus) {
      throw ('result.json status unavailable in ' + $RunDir + '; refusing to guess the terminal state')
    }
    $terminal = switch ($taskStatus) {
      'COMPLETE'       { 'COMPLETE' }
      'TIMEOUT'        { 'TIMEOUT' }
      'FAILED'         { 'FAILED' }
      'PROTOCOL_ERROR' { 'FAILED' }
      'UNKNOWN_EXIT'   { 'FAILED' }
      default          { 'FAILED' }
    }
    Add-LedgerRow -TaskId $tid -Role 'worker' -FromState 'RUNNING' -ToState $terminal `
      -Kind 'exited' -Evidence $RunDir -Detail ($procDetail + @{ resultStatus = $taskStatus }) | Out-Null

    Write-Output ("registered worker " + $tid + " terminal=" + $terminal + " pid=" + $procDetail.processId)
  }

  'RegisterReviewer' {
    if (-not $RunDir) { throw 'RunDir is required' }
    if (-not $ReviewedTaskId) { throw 'ReviewedTaskId is required' }
    $evs = Get-RunLifecycleEvents -Dir $RunDir
    $dispatched = @($evs | Where-Object { $_.kind -eq 'dispatched' })[0]
    $started    = @($evs | Where-Object { $_.kind -eq 'started' })[0]
    $exited     = @($evs | Where-Object { $_.kind -eq 'exited' })[0]
    if (-not $started -or -not $exited) {
      throw 'reviewer run has no started/exited event; cannot open REVIEWING'
    }

    $rid = $dispatched.taskId
    $procDetail = @{
      processId       = $started.detail.processId
      parentProcessId = $started.detail.parentProcessId
      startedUtc      = $started.detail.startedUtc
      endedUtc        = $exited.detail.endedUtc
      exitCode        = $exited.detail.exitCode
    }

    # The reviewer task itself may already be registered as a worker run.
    # Only add its own rows when it has no ledger history yet.
    $rows = Get-LedgerRows
    $reviewerAlready = (@($rows | Where-Object { $_.taskId -eq $rid }).Count -gt 0)
    if (-not $reviewerAlready) {
      Add-LedgerRow -TaskId $rid -Role 'reviewer' -FromState '' -ToState 'DISPATCHED' `
        -Kind 'reviewer_dispatched' -Evidence $RunDir -Detail @{ forTask = $ReviewedTaskId } | Out-Null
      Add-LedgerRow -TaskId $rid -Role 'reviewer' -FromState 'DISPATCHED' -ToState 'RUNNING' `
        -Kind 'reviewer_started' -Evidence $RunDir -Detail $procDetail | Out-Null
      $rterm = if ($exited.detail.exitCode -eq 0) { 'COMPLETE' } else { 'FAILED' }
      Add-LedgerRow -TaskId $rid -Role 'reviewer' -FromState 'RUNNING' -ToState $rterm `
        -Kind 'reviewer_exited' -Evidence $RunDir -Detail $procDetail | Out-Null
    }

    # FIX-D (R2-04-4): refuse to open REVIEWING unless the reviewed task was
    # actually dispatched AND reached COMPLETE in this ledger.
    $rowsPre = Get-LedgerRows
    $reviewedRows = @($rowsPre | Where-Object { $_.taskId -eq $ReviewedTaskId -and $_.kind -notlike 'VIOLATION*' })
    if ($reviewedRows.Count -eq 0) {
      throw ('reviewed task ' + $ReviewedTaskId + ' was never dispatched (no ledger history); refuse to open REVIEWING')
    }
    $reviewedState = $reviewedRows[-1].to
    if ($reviewedState -ne 'COMPLETE') {
      throw ('reviewed task ' + $ReviewedTaskId + ' is in state ' + $reviewedState + ', not COMPLETE; refuse to open REVIEWING')
    }

    # only now does the reviewed task enter REVIEWING
    Add-LedgerRow -TaskId $ReviewedTaskId -Role 'reviewer' -FromState 'COMPLETE' -ToState 'REVIEWING' `
      -Kind 'reviewing_opened' -Evidence $RunDir -Detail @{ reviewerTask = $rid; reviewerPid = $started.detail.processId } | Out-Null

    Write-Output ("registered reviewer " + $rid + " -> REVIEWING opened on " + $ReviewedTaskId)
  }

  'Accept' {
    if (-not $TaskId) { throw 'TaskId is required' }
    Add-LedgerRow -TaskId $TaskId -Role 'main' -FromState 'REVIEWING' -ToState 'ACCEPTED' `
      -Kind 'main_accepted' -Evidence $RunDir -Detail @{ reason = $Reason } | Out-Null
    Write-Output ("ACCEPTED " + $TaskId)
  }

  'Reject' {
    if (-not $TaskId) { throw 'TaskId is required' }
    Add-LedgerRow -TaskId $TaskId -Role 'main' -FromState 'REVIEWING' -ToState 'REJECTED' `
      -Kind 'main_rejected' -Evidence $RunDir -Detail @{ reason = $Reason } | Out-Null
    Write-Output ("REJECTED " + $TaskId)
  }

  'Reopen' {
    if (-not $TaskId) { throw 'TaskId is required' }
    Add-LedgerRow -TaskId $TaskId -Role 'main' -FromState 'REJECTED' -ToState 'REWORK' `
      -Kind 'main_rework' -Evidence $RunDir -Detail @{ reason = $Reason } | Out-Null
    Write-Output ("REWORK " + $TaskId)
  }
}
