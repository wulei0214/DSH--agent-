#requires -Version 5.1
<#
  RUNTIME-53 event writer / evidence helpers.

  One JSONL line per event, appended at the moment the fact is observed. The
  file is never rewritten and never back-filled at the end of the run, so its
  line order is the timeline.

  Event fields follow the R52 03_ORCHESTRATION record (ts/actor/event/detail)
  plus the R53-required set (eventId/timestampUtc/runId/taskId/agentId/
  eventType/status/evidencePath/sha256).

  Two processes (Main and Watchdog) append to the same file, so the append is
  a shared-write FileStream with retries instead of AppendAllText (which opens
  with FileShare.Read and would fail with a sharing violation).
#>

function Add-R53Event {  param(
    [Parameter(Mandatory = $true)][string]$EventFile,
    [Parameter(Mandatory = $true)][string]$RunId,
    [string]$TaskId = '-',
    [string]$AgentId = 'main',
    [Parameter(Mandatory = $true)][string]$EventType,
    [string]$Status = 'observed',
    [string]$EvidencePath = $null,
    [string]$Sha256 = $null,
    [hashtable]$Fields = @{}
  )

  $ev = [ordered]@{
    eventId      = [guid]::NewGuid().ToString()
    timestampUtc = (Get-Date).ToUniversalTime().ToString('o')
    runId        = $RunId
    taskId       = $TaskId
    agentId      = $AgentId
    eventType    = $EventType
    status       = $Status
    evidencePath = $EvidencePath
    sha256       = $Sha256
  }
  foreach ($k in ($Fields.Keys | Sort-Object)) { $ev[$k] = $Fields[$k] }

  $line  = ($ev | ConvertTo-Json -Depth 8 -Compress) + "`n"
  $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($line)

  $dir = Split-Path -Parent $EventFile
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
  }

  for ($i = 0; $i -lt 100; $i++) {
    try {
      $fs = [IO.File]::Open($EventFile, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
      try { $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Dispose() }
      return $ev
    } catch {
      Start-Sleep -Milliseconds 20
    }
  }
  throw ('could not append event after 100 tries: ' + $EventFile)
}

function Get-R53Sha256 {
  param([Parameter(Mandatory = $true)][string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Get-R53ProcInfo {
  # Image name + start time + path, captured only while the process is alive.
  # A dead pid yields alive=false and no start time: never a "recycled" guess.
  param([Parameter(Mandatory = $true)][int]$ProcId)
  $p = Get-Process -Id $ProcId -ErrorAction SilentlyContinue
  if (-not $p) {
    return [ordered]@{ pid = $ProcId; alive = $false; image = $null; startUtc = $null; path = $null }
  }
  $path = $null
  try { $path = $p.Path } catch { $path = $null }
  return [ordered]@{
    pid      = $ProcId
    alive    = $true
    image    = $p.ProcessName
    startUtc = $p.StartTime.ToUniversalTime().ToString('o')
    path     = $path
  }
}

function Get-R53ProcessSnapshot {
  # pid -> (ppid, image, startUtc) for every visible process.
  $rows = @{}
  foreach ($p in Get-Process -ErrorAction SilentlyContinue) {
    $ppid = $null
    try {
      $ci = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $p.Id) -ErrorAction SilentlyContinue
      if ($ci) { $ppid = [int]$ci.ParentProcessId }
    } catch { $ppid = $null }
    $startUtc = $null
    try { $startUtc = $p.StartTime.ToUniversalTime().ToString('o') } catch { $startUtc = $null }
    $rows[[int]$p.Id] = [ordered]@{
      pid      = [int]$p.Id
      ppid     = $ppid
      image    = $p.ProcessName
      startUtc = $startUtc
    }
  }
  return $rows
}
