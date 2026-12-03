#requires -Version 5.1
<#
  DSH Worker lifecycle ledger writer (DSH-RUNTIME-001 phase 4).
  Append-only: never rewrites history. One JSON line per transition.
  Usage: ./Register-WorkerLifecycle.ps1 -ResultJson <result.json> [-LedgerPath <path>]
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$ResultJson,
  [string]$LedgerPath
)

$ErrorActionPreference = 'Stop'
if (-not $LedgerPath) { $LedgerPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\runs\lifecycle.jsonl' }

$r = Get-Content -LiteralPath $ResultJson -Raw | ConvertFrom-Json

function Add-LifecycleRow {
  param(
    [string]$TaskId,
    [string]$FromState,
    [string]$ToState,
    [string]$EventName,
    [string]$EvidenceDir,
    [object]$ProcessId
  )
  $row = [ordered]@{
    taskId    = $TaskId
    ts        = (Get-Date).ToUniversalTime().ToString('o')
    from      = $FromState
    to        = $ToState
    event     = $EventName
    evidence  = $EvidenceDir
    processId = $ProcessId
  }
  Add-Content -LiteralPath $LedgerPath -Value ($row | ConvertTo-Json -Compress) -Encoding UTF8
}

$tid      = $r.taskId
$status   = $r.status
$evidence = $r.evidenceDir
$procId   = $r.processId

Add-LifecycleRow -TaskId $tid -FromState '' -ToState 'DISPATCHED' -EventName 'process_started' -EvidenceDir $evidence -ProcessId $procId

switch ($status) {
  'COMPLETE' {
    Add-LifecycleRow -TaskId $tid -FromState 'DISPATCHED' -ToState 'RUNNING'   -EventName 'turn_started'        -EvidenceDir $evidence -ProcessId $procId
    Add-LifecycleRow -TaskId $tid -FromState 'RUNNING'    -ToState 'COMPLETE'  -EventName 'turn_completed'      -EvidenceDir $evidence -ProcessId $procId
    Add-LifecycleRow -TaskId $tid -FromState 'COMPLETE'   -ToState 'REVIEWING' -EventName 'handed_to_reviewer'  -EvidenceDir $evidence -ProcessId $procId
  }
  'TIMEOUT' {
    Add-LifecycleRow -TaskId $tid -FromState 'DISPATCHED' -ToState 'RUNNING' -EventName 'turn_started'                       -EvidenceDir $evidence -ProcessId $procId
    Add-LifecycleRow -TaskId $tid -FromState 'RUNNING'    -ToState 'TIMEOUT' -EventName 'deadline_exceeded_and_killed'      -EvidenceDir $evidence -ProcessId $procId
  }
  'FAILED' {
    Add-LifecycleRow -TaskId $tid -FromState 'DISPATCHED' -ToState 'RUNNING' -EventName 'turn_started' -EvidenceDir $evidence -ProcessId $procId
    Add-LifecycleRow -TaskId $tid -FromState 'RUNNING'    -ToState 'FAILED'  -EventName ("exit_code=" + $r.exitCode) -EvidenceDir $evidence -ProcessId $procId
  }
  default {
    Add-LifecycleRow -TaskId $tid -FromState 'DISPATCHED' -ToState 'FAILED' -EventName ("unexpected_status=" + $status) -EvidenceDir $evidence -ProcessId $procId
  }
}

Write-Output ("ledger appended: " + $LedgerPath)
