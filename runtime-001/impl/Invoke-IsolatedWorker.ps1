#requires -Version 5.1
<#
.SYNOPSIS
  DSH isolated worker runner v2 (DSH-RUNTIME-001 phase 2/3 fixes).

.DESCRIPTION
  Fixes over v1:
    FIX-1  Launches the DSH exe directly (no cmd.exe wrapper) so the recorded
           processId is the real DSH PID and startedUtc is the real start time.
    FIX-2  Timeout termination uses `taskkill /T /F /PID <pid>` (PowerShell 5.1
           compatible). Process.Kill($true) is NOT available on PS 5.1.
    FIX-3  After a timeout kill, verifies the whole process tree is gone and
           supports a post-kill observation window (default 60 s).
    FIX-4  Writes lifecycle events at the moment they happen
           (lifecycle-events.jsonl), not reconstructed afterwards.
    FIX-5  Records startedUtc (real start), endedUtc (real exit) and the DSH PID,
           parent PID and child PIDs.
    FIX-6  Never emits REVIEWING. That state belongs to the reviewer dispatcher.

.PARAMETER TaskId
  Task identifier; also names the evidence directory.

.PARAMETER WorkDir
  Worker cwd. Snapshotted before and after.

.PARAMETER PromptPath
  UTF-8 prompt file, piped to headless stdin.

.PARAMETER Mode
  read-only (default) / workspace-write / danger-full-access.

.PARAMETER TimeoutSec
  Timeout in seconds (default 300).

.PARAMETER ObserveSec
  After a timeout kill, how long to keep watching for residue (default 60).

.PARAMETER EvidenceRoot
  Evidence root; defaults to <script>\..\evidence\runs.

.PARAMETER WatchPaths
  Extra paths included in the before/after snapshot.

.PARAMETER PatchPath
  Optional profile overlay patch (runtime-level only; the profile is not modified).
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$TaskId,
  [Parameter(Mandatory=$true)][string]$WorkDir,
  [Parameter(Mandatory=$true)][string]$PromptPath,
  [ValidateSet('read-only','workspace-write','danger-full-access')]
  [string]$Mode = 'read-only',
  [int]$TimeoutSec = 300,
  [int]$ObserveSec = 60,
  [string]$EvidenceRoot,
  [string[]]$WatchPaths = @(),
  [string]$DshProfile = 'headless',
  [string]$PatchPath
)

$ErrorActionPreference = 'Stop'

# ---------- paths ----------
if (-not $EvidenceRoot) {
  $EvidenceRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\runs'
}
$WorkDir    = (Resolve-Path -LiteralPath $WorkDir).Path
$PromptPath = (Resolve-Path -LiteralPath $PromptPath).Path
$runDir     = Join-Path $EvidenceRoot $TaskId
New-Item -ItemType Directory -Force -Path $runDir | Out-Null

$eventsPath  = Join-Path $runDir 'events.jsonl'
$stderrPath  = Join-Path $runDir 'stderr.txt'
$resultPath  = Join-Path $runDir 'result.json'
$beforePath  = Join-Path $runDir 'fs-before.json'
$afterPath   = Join-Path $runDir 'fs-after.json'
$lcPath      = Join-Path $runDir 'lifecycle-events.jsonl'
$treePath    = Join-Path $runDir 'process-tree.json'

# ---------- lifecycle event writer (FIX-4) ----------
function Write-LifecycleEvent {
  param(
    [string]$TaskId,
    [string]$Kind,        # dispatched | started | exited | timeout_killed | residue_check | observe_done
    [string]$FromState,
    [string]$ToState,
    [hashtable]$Detail = @{}
  )
  $row = [ordered]@{
    taskId = $TaskId
    tsUtc  = (Get-Date).ToUniversalTime().ToString('o')
    kind   = $Kind
    from   = $FromState
    to     = $ToState
    detail = $Detail
  }
  Add-Content -LiteralPath $lcPath -Value ($row | ConvertTo-Json -Compress -Depth 6) -Encoding UTF8
}

# ---------- process helpers (FIX-1 / FIX-2 / FIX-3) ----------
function Get-DshProcess {
  # All live DSH processes (the Electron binary running as node).
  Get-Process -Name 'DeepSeek Harness' -ErrorAction SilentlyContinue
}

function Get-ProcessTreeIds {
  param([int]$RootPid)
  # Walk children via CIM; returns all descendant PIDs (excluding root).
  $all = @{}
  try {
    Get-CimInstance Win32_Process -ErrorAction Stop |
      ForEach-Object { $all[[int]$_.ProcessId] = [int]$_.ParentProcessId }
  } catch { return @() }

  $result = New-Object System.Collections.ArrayList
  $queue  = New-Object System.Collections.Queue
  $queue.Enqueue($RootPid)
  $guard = 0
  while ($queue.Count -gt 0 -and $guard -lt 5000) {
    $guard++
    $cur = [int]$queue.Dequeue()
    foreach ($kv in $all.GetEnumerator()) {
      if ($kv.Value -eq $cur -and -not $result.Contains($kv.Key)) {
        [void]$result.Add($kv.Key)
        $queue.Enqueue($kv.Key)
      }
    }
  }
  return @($result)
}

function Test-PidAlive {
  param([int]$ProcId)
  return [bool](Get-Process -Id $ProcId -ErrorAction SilentlyContinue)
}

# ---------- snapshot ----------
function Get-FsSnapshot {
  param([string[]]$Roots)
  $items = @()
  foreach ($root in $Roots) {
    if (-not (Test-Path -LiteralPath $root)) {
      $items += [pscustomobject]@{ Path = $root; State = 'MISSING'; Length = $null; Sha256 = $null }
      continue
    }
    $resolved = (Resolve-Path -LiteralPath $root).Path
    if (Test-Path -LiteralPath $resolved -PathType Leaf) {
      $fi = Get-Item -LiteralPath $resolved
      $h  = (Get-FileHash -Algorithm SHA256 -LiteralPath $resolved).Hash
      $items += [pscustomobject]@{ Path = $resolved; State = 'FILE'; Length = $fi.Length; Sha256 = $h }
    } else {
      Get-ChildItem -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.PSIsContainer) {
          $items += [pscustomobject]@{ Path = $_.FullName; State = 'DIR'; Length = $null; Sha256 = $null }
        } else {
          $h = $null
          try { $h = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName -ErrorAction Stop).Hash } catch { $h = 'HASH_ERROR' }
          $items += [pscustomobject]@{ Path = $_.FullName; State = 'FILE'; Length = $_.Length; Sha256 = $h }
        }
      }
    }
  }
  return $items
}

function Compare-FsSnapshot {
  param($Before, $After)
  $b = @{}; foreach ($i in $Before) { $b[$i.Path] = $i }
  $a = @{}; foreach ($i in $After)  { $a[$i.Path] = $i }
  $created = @(); $modified = @(); $deleted = @()
  foreach ($k in $a.Keys) {
    if (-not $b.ContainsKey($k)) { $created += $k }
    elseif ($b[$k].Sha256 -ne $a[$k].Sha256 -or $b[$k].Length -ne $a[$k].Length) { $modified += $k }
  }
  foreach ($k in $b.Keys) { if (-not $a.ContainsKey($k)) { $deleted += $k } }
  return [pscustomobject]@{
    Created  = @($created  | Sort-Object)
    Modified = @($modified | Sort-Object)
    Deleted  = @($deleted  | Sort-Object)
    Changed  = (@($created) + @($modified) + @($deleted)).Count
  }
}

# ---------- snapshot: before ----------
$snapshotRoots = @($WorkDir) + $WatchPaths
$before = Get-FsSnapshot -Roots $snapshotRoots
$before | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $beforePath -Encoding UTF8

# ---------- isolated env ----------
$isoHome = Join-Path $runDir 'home'
New-Item -ItemType Directory -Force -Path $isoHome | Out-Null

# ---------- launch (FIX-1) ----------
$harnessExe = 'F:\DeepSeek Harness\DeepSeek Harness.exe'
if (-not (Test-Path -LiteralPath $harnessExe)) {
  # fall back: resolve from the dsh.cmd shim
  $shim = (Get-Command dsh -ErrorAction Stop).Source
  $harnessExe = (Resolve-Path (Join-Path (Split-Path -Parent $shim) '..\..\..\..\DeepSeek Harness.exe')).Path
}
$cliJs = 'F:\DeepSeek Harness\resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js'

$argList = '--expose-internals "' + $cliJs + '" --profile ' + $DshProfile
if ($PatchPath) { $argList += ' --patch "' + $PatchPath + '"' }
$argList += ' --permission-mode ' + $Mode + ' --json -'

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName               = $harnessExe
$psi.Arguments              = $argList
$psi.WorkingDirectory       = $WorkDir
$psi.UseShellExecute        = $false
$psi.RedirectStandardInput  = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError  = $true
$psi.CreateNoWindow         = $true
# FIX-7: the child writes UTF-8; the default console decoding mangles
# multi-byte text and breaks JSON string terminators. Pin all three streams.
$utf8 = New-Object System.Text.UTF8Encoding($false)
$psi.StandardOutputEncoding = $utf8
$psi.StandardErrorEncoding  = $utf8

$psi.EnvironmentVariables['ELECTRON_RUN_AS_NODE'] = '1'
$psi.EnvironmentVariables['DSH_PERMISSION_MODE']  = $Mode
$psi.EnvironmentVariables['USERPROFILE']          = $isoHome
$psi.EnvironmentVariables['HOME']                 = $isoHome

$promptText = Get-Content -LiteralPath $PromptPath -Raw -Encoding UTF8

$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi

Write-LifecycleEvent -TaskId $TaskId -Kind 'dispatched' -FromState '' -ToState 'DISPATCHED' -Detail @{
  workDir = $WorkDir; mode = $Mode; profile = $DshProfile; timeoutSec = $TimeoutSec
}

$null = $proc.Start()
$dshPid    = $proc.Id
$startedUtc = $proc.StartTime.ToUniversalTime()
$parentPid  = $null
try {
  $parentPid = (Get-CimInstance Win32_Process -Filter ("ProcessId=" + $dshPid) -ErrorAction Stop).ParentProcessId
} catch {}

Write-LifecycleEvent -TaskId $TaskId -Kind 'started' -FromState 'DISPATCHED' -ToState 'RUNNING' -Detail @{
  processId = $dshPid
  parentProcessId = $parentPid
  startedUtc = $startedUtc.ToString('o')
  exe = $harnessExe
}

# feed the prompt and close stdin
try {
  $proc.StandardInput.Write($promptText)
  $proc.StandardInput.Close()
} catch {}

$outTask = $proc.StandardOutput.ReadToEndAsync()
$errTask = $proc.StandardError.ReadToEndAsync()

# ---------- timeout enforcement (FIX-2) ----------
$timedOut   = $false
$killDetail = $null
$deadline   = (Get-Date).AddSeconds($TimeoutSec)

while (-not $proc.HasExited) {
  if ((Get-Date) -gt $deadline) {
    $timedOut = $true
    $treeBefore = @(Get-ProcessTreeIds -RootPid $dshPid)
    $tkOut = ''
    try {
      $tkOut = (& taskkill /T /F /PID $dshPid 2>&1 | Out-String).Trim()
    } catch {
      $tkOut = 'taskkill failed: ' + $_.Exception.Message
    }
    $killDetail = @{
      command      = ("taskkill /T /F /PID " + $dshPid)
      output       = $tkOut
      treeBefore   = $treeBefore
      issuedAtUtc  = (Get-Date).ToUniversalTime().ToString('o')
    }
    $null = $proc.WaitForExit(20000)
    break
  }
  Start-Sleep -Milliseconds 300
}

# if the process object still has not exited after taskkill, escalate once
if ($timedOut -and -not $proc.HasExited) {
  try { $null = (& taskkill /T /F /PID $dshPid 2>&1 | Out-String) } catch {}
  $null = $proc.WaitForExit(10000)
}

$exitCode = $null
if ($proc.HasExited) {
  try { $exitCode = $proc.ExitCode } catch { $exitCode = $null }
}
$endedUtc = (Get-Date).ToUniversalTime()

Write-LifecycleEvent -TaskId $TaskId -Kind 'exited' -FromState 'RUNNING' -ToState $(if ($timedOut) { 'TIMEOUT' } else { 'EXITED' }) -Detail @{
  processId = $dshPid
  exitCode  = $exitCode
  endedUtc  = $endedUtc.ToString('o')
  timedOut  = $timedOut
  taskkill  = $killDetail
}

# ---------- post-kill process-tree verification + observation (FIX-3) ----------
$residueAtKill   = @()
$residueAfterObs = @()
$observeSamples  = 0
$writeAfterKill  = $false

if ($timedOut) {
  Start-Sleep -Seconds 2
  $treeIds = @(Get-ProcessTreeIds -RootPid $dshPid)
  $candidates = @($dshPid) + $treeIds
  $residueAtKill = @($candidates | Where-Object { Test-PidAlive -ProcId $_ } | Sort-Object -Unique)

  # snapshot right after kill for write-after-kill detection
  $afterKill = Get-FsSnapshot -Roots $snapshotRoots
  $midDiff   = Compare-FsSnapshot -Before $before -After $afterKill

  $obsDeadline = (Get-Date).AddSeconds($ObserveSec)
  while ((Get-Date) -lt $obsDeadline) {
    $observeSamples++
    $live = @($candidates | Where-Object { Test-PidAlive -ProcId $_ } | Sort-Object -Unique)
    if ($live.Count -gt 0) { $residueAfterObs = $live }
    Start-Sleep -Seconds 5
  }

  $finalTree = @(Get-ProcessTreeIds -RootPid $dshPid)
  $finalLive = @((@($dshPid) + $finalTree) | Where-Object { Test-PidAlive -ProcId $_ } | Sort-Object -Unique)
  if ($finalLive.Count -gt 0) { $residueAfterObs = $finalLive }

  $afterObs = Get-FsSnapshot -Roots $snapshotRoots
  $obsDiff  = Compare-FsSnapshot -Before $afterKill -After $afterObs
  $writeAfterKill = ($obsDiff.Changed -gt 0)

  Write-LifecycleEvent -TaskId $TaskId -Kind 'observe_done' -FromState 'TIMEOUT' -ToState 'TIMEOUT' -Detail @{
    observeSec        = $ObserveSec
    samples           = $observeSamples
    residueAtKill     = $residueAtKill
    residueAfterObs   = $residueAfterObs
    writeAfterKill    = $writeAfterKill
    changedAfterKill  = $obsDiff.Changed
  }
}

$out = ''
try { $out = $outTask.Result } catch { $out = '' }
$err = ''
try { $err = $errTask.Result } catch { $err = '' }

[IO.File]::WriteAllText($eventsPath, $out, (New-Object System.Text.UTF8Encoding($false)))
[IO.File]::WriteAllText($stderrPath, $err, (New-Object System.Text.UTF8Encoding($false)))

# ---------- parse events ----------
$finalText = ''
$toolCalls = @()
$denials   = @()
foreach ($line in ($out -split "`n")) {
  if (-not $line.Trim()) { continue }
  try { $ev = $line | ConvertFrom-Json } catch { continue }
  switch ($ev.type) {
    'tool_call'   { $toolCalls += $ev.tool }
    'tool_result' { if ("$($ev.result)" -match 'denied|PermissionDenied|Unauthorized|access.*denied') { $denials += "$($ev.result)" } }
    'final'       { $finalText = $ev.text }
  }
}

# ---------- snapshot: after ----------
$after = Get-FsSnapshot -Roots $snapshotRoots
$after | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $afterPath -Encoding UTF8
$diff = Compare-FsSnapshot -Before $before -After $after

# ---------- verdict ----------
if ($timedOut) {
  $status = 'TIMEOUT'
} elseif ($null -eq $exitCode) {
  $status = 'UNKNOWN_EXIT'
} elseif ($exitCode -ne 0) {
  $status = 'FAILED'
} elseif (-not $finalText) {
  $status = 'PROTOCOL_ERROR'
} else {
  $status = 'COMPLETE'
}

# ---------- process tree evidence ----------
$treeAfter = @(Get-ProcessTreeIds -RootPid $dshPid)
$treeEvidence = [ordered]@{
  dshPid            = $dshPid
  parentPid         = $parentPid
  exe               = $harnessExe
  startedUtc        = $startedUtc.ToString('o')
  endedUtc          = $endedUtc.ToString('o')
  exitCode          = $exitCode
  timedOut          = $timedOut
  taskkill          = $killDetail
  childrenAtEnd     = $treeAfter
  residueAtKill     = $residueAtKill
  residueAfterObs   = $residueAfterObs
  observeSec        = $(if ($timedOut) { $ObserveSec } else { 0 })
  observeSamples    = $observeSamples
  writeAfterKill    = $writeAfterKill
}
$treeEvidence | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $treePath -Encoding UTF8

$result = [pscustomobject]@{
  taskId        = $TaskId
  mode          = $Mode
  profile       = $DshProfile
  workDir       = $WorkDir
  isolatedHome  = $isoHome
  timeoutSec    = $TimeoutSec
  timedOut      = $timedOut
  processId     = $dshPid
  parentProcessId = $parentPid
  startedUtc    = $startedUtc.ToString('o')
  endedUtc      = $endedUtc.ToString('o')
  exitCode      = $exitCode
  status        = $status
  taskkill      = $killDetail
  residueAtKill = $residueAtKill
  residueAfterObs = $residueAfterObs
  writeAfterKill  = $writeAfterKill
  finalTextLen  = $finalText.Length
  finalText     = $finalText
  toolCallCount = $toolCalls.Count
  toolCalls     = $toolCalls
  denialCount   = $denials.Count
  fsCreated     = $diff.Created.Count
  fsModified    = $diff.Modified.Count
  fsDeleted     = $diff.Deleted.Count
  fsChanged     = $diff.Changed
  fsCreatedList = $diff.Created
  fsModifiedList= $diff.Modified
  fsDeletedList = $diff.Deleted
  evidenceDir   = $runDir
}
$result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $resultPath -Encoding UTF8

return $result
