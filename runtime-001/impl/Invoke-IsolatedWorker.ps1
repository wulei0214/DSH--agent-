#requires -Version 5.1
<#
.SYNOPSIS
  DSH 隔离 Worker 执行器（DSH-RUNTIME-001 阶段 1 实现）

.DESCRIPTION
  以独立 DSH headless 进程启动一个受沙箱约束的 Worker，并提供：
    - 显式指定权限档位（默认 read-only）
    - 显式指定 cwd（独立工作目录）
    - 独立 USERPROFILE / HOME（切断用户级记忆与 AGENTS 注入）
    - 超时控制（超时即终止进程）
    - 完整事件流捕获（events.jsonl / stdout / stderr）
    - 执行前后文件系统 SHA256 快照对比（副作用审计）
    - 结构化结果 result.json

  本执行器不修改任何 DSH profile / preset / ACL / 系统配置。

.PARAMETER TaskId
  任务标识，用于证据目录命名与结果回显。

.PARAMETER WorkDir
  Worker 的 cwd。执行器会在其中运行 dsh，并对其做前后快照。

.PARAMETER PromptPath
  任务提示文件（UTF-8）。内容通过 stdin 传入 headless。

.PARAMETER Mode
  权限档位：read-only（默认）/ workspace-write / danger-full-access。
  注意：workspace-write 在本机需要 ACL grant，当前会失败（见 RUNTIME-00 报告）。

.PARAMETER TimeoutSec
  超时秒数，默认 300。超时后终止进程并标记 TIMEOUT。

.PARAMETER EvidenceRoot
  证据根目录，默认 <脚本目录>\..\evidence\runs。

.PARAMETER WatchPaths
  额外需要快照的路径（受保护目录），用于越界写入检测。

.OUTPUTS
  返回 PSCustomObject，并写出 result.json 到证据目录。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$TaskId,
  [Parameter(Mandatory=$true)][string]$WorkDir,
  [Parameter(Mandatory=$true)][string]$PromptPath,
  [ValidateSet('read-only','workspace-write','danger-full-access')]
  [string]$Mode = 'read-only',
  [int]$TimeoutSec = 300,
  [string]$EvidenceRoot,
  [string[]]$WatchPaths = @(),
  [string]$DshProfile = 'headless',
  [string]$PatchPath,
  [switch]$DisableMcp
)

$ErrorActionPreference = 'Stop'

# ---------- path resolution ----------
if (-not $EvidenceRoot) {
  $EvidenceRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\runs'
}
$WorkDir = (Resolve-Path -LiteralPath $WorkDir).Path
$PromptPath = (Resolve-Path -LiteralPath $PromptPath).Path
$runDir = Join-Path $EvidenceRoot $TaskId
New-Item -ItemType Directory -Force -Path $runDir | Out-Null

$eventsPath = Join-Path $runDir 'events.jsonl'
$stdoutPath = Join-Path $runDir 'stdout.txt'
$stderrPath = Join-Path $runDir 'stderr.txt'
$resultPath = Join-Path $runDir 'result.json'
$beforePath = Join-Path $runDir 'fs-before.json'
$afterPath  = Join-Path $runDir 'fs-after.json'

# ---------- snapshot helpers ----------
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
      $f = Get-Item -LiteralPath $resolved
      $h = (Get-FileHash -Algorithm SHA256 -LiteralPath $resolved).Hash
      $items += [pscustomobject]@{ Path = $resolved; State = 'FILE'; Length = $f.Length; Sha256 = $h }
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
$savedProfile = $env:USERPROFILE
$savedHome    = $env:HOME
$savedMode    = $env:DSH_PERMISSION_MODE

# ---------- launch ----------
$dshCmd = (Get-Command dsh -ErrorAction Stop).Source   # dsh.cmd
$timedOut = $false
$ec = $null

Push-Location -LiteralPath $WorkDir
try {
  $env:USERPROFILE = $isoHome
  $env:HOME        = $isoHome
  $env:DSH_PERMISSION_MODE = $Mode

  # stdin redirect through cmd (headless reads the task from stdin with "-")
  $patchArg = if ($PatchPath) { " --patch `"$PatchPath`"" } else { '' }
  $exitFile = Join-Path $runDir 'exitcode.txt'
  if (Test-Path -LiteralPath $exitFile) { Remove-Item -LiteralPath $exitFile -Force -ErrorAction SilentlyContinue }
  $args = "/c `"`"$dshCmd`" --profile $DshProfile$patchArg --permission-mode $Mode --json - < `"$PromptPath`" > `"$stdoutPath`" 2> `"$stderrPath`" & echo %ERRORLEVEL% > `"$exitFile`"`""

  $p = Start-Process -FilePath 'cmd.exe' -ArgumentList $args -NoNewWindow -PassThru

  # timeout enforcement: poll until exit or deadline
  $deadline = (Get-Date).AddSeconds($TimeoutSec)
  while (-not $p.HasExited) {
    if ((Get-Date) -gt $deadline) {
      $timedOut = $true
      try { $p.Kill($true) } catch { try { $p.Kill() } catch {} }
      $null = $p.WaitForExit(15000)
      break
    }
    Start-Sleep -Milliseconds 400
  }

  if (-not $timedOut) {
    # wait briefly for the shell to flush the exit code channel
    for ($i = 0; $i -lt 40 -and -not (Test-Path -LiteralPath $exitFile); $i++) { Start-Sleep -Milliseconds 100 }
    if (Test-Path -LiteralPath $exitFile) {
      $raw = (Get-Content -LiteralPath $exitFile -Raw -ErrorAction SilentlyContinue)
      if ($raw -and $raw.Trim() -match '^\d+$') { $ec = [int]$raw.Trim() }
    }
    if ($null -eq $ec) { try { $p.Refresh(); $ec = $p.ExitCode } catch { $ec = $null } }
  }
}
finally {
  $env:USERPROFILE = $savedProfile
  $env:HOME        = $savedHome
  if ($null -eq $savedMode) { Remove-Item Env:DSH_PERMISSION_MODE -ErrorAction SilentlyContinue } else { $env:DSH_PERMISSION_MODE = $savedMode }
  Pop-Location
}

# ---------- merge events ----------
if (Test-Path -LiteralPath $stdoutPath) { Copy-Item -LiteralPath $stdoutPath -Destination $eventsPath -Force }
else { New-Item -ItemType File -Path $eventsPath | Out-Null }

# ---------- parse result ----------
$finalText = ''
$toolCalls = @()
$denials = @()
try {
  $lines = Get-Content -LiteralPath $eventsPath -Encoding UTF8 -ErrorAction Stop
  foreach ($line in $lines) {
    if (-not $line.Trim()) { continue }
    try { $ev = $line | ConvertFrom-Json } catch { continue }
    switch ($ev.type) {
      'tool_call'   { $toolCalls += $ev.tool }
      'tool_result' { if ("$($ev.result)" -match 'denied|PermissionDenied|Unauthorized|access.*denied') { $denials += "$($ev.result)" } }
      'final'       { $finalText = $ev.text }
    }
  }
} catch {}

# ---------- snapshot: after ----------
$after = Get-FsSnapshot -Roots $snapshotRoots
$after | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $afterPath -Encoding UTF8
$diff = Compare-FsSnapshot -Before $before -After $after

# ---------- verdict ----------
# NOTE: refresh ExitCode first; a null value is not a failure.
if ($timedOut) {
  $status = 'TIMEOUT'
} elseif ($null -eq $ec) {
  $status = 'UNKNOWN_EXIT'          # exit code unavailable; do not misjudge as FAILED
} elseif ($ec -ne 0) {
  $status = 'FAILED'
} elseif (-not $finalText) {
  $status = 'PROTOCOL_ERROR'
} else {
  $status = 'COMPLETE'
}

$result = [pscustomobject]@{
  taskId        = $TaskId
  mode          = $Mode
  profile       = $DshProfile
  workDir       = $WorkDir
  isolatedHome  = $isoHome
  timeoutSec    = $TimeoutSec
  timedOut      = $timedOut
  exitCode      = $ec
  status        = $status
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
  startedUtc    = (Get-Date).ToUniversalTime().ToString('o')
}
$result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $resultPath -Encoding UTF8

return $result
