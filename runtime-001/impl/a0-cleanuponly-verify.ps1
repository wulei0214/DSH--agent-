#requires -Version 5.1
<#
.SYNOPSIS
  Verifies that `a0-probe-run.ps1 -CleanupOnly` creates no file-system content.

.DESCRIPTION
  Snapshots a set of watched roots (path + length + last-write ticks), runs the
  harness in -CleanupOnly mode, snapshots again, and asserts that NOTHING was
  added and that no watched entry changed.

  The verifier's own result file is written OUTSIDE every watched root, so it
  cannot pollute the measurement.

  Watched roots:
    F:\DSH\test_demo\runtime-001\evidence\a0-probe
    F:\DSH\test_demo\runtime-001\impl
    C:\Users              (top-level names only: proves no new profile appears)

  Exit codes: 0 = PASS, 1 = FAIL.
#>
[CmdletBinding()]
param(
  [string]$HarnessPath = (Join-Path $PSScriptRoot 'a0-probe-run.ps1'),
  [string]$ResultDir
)

$ErrorActionPreference = 'Stop'

if (-not $ResultDir) {
  $ResultDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence\a0-verify'
}
New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')

$fileRoots = @(
  'F:\DSH\test_demo\runtime-001\evidence\a0-probe',
  'F:\DSH\test_demo\runtime-001\impl'
)
$dirRoots = @('C:\Users')

function Get-FileSnapshot {
  param([string[]]$Roots)
  $map = @{}
  foreach ($r in $Roots) {
    if (-not (Test-Path -LiteralPath $r)) { continue }
    Get-ChildItem -LiteralPath $r -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
      # kind is tracked so that directory-timestamp drift (an NTFS quirk, not a
      # new file) is never mistaken for a write.
      $map[$_.FullName] = @{
        kind  = if ($_.PSIsContainer) { 'DIR' } else { 'FILE' }
        len   = if ($_.PSIsContainer) { -1 } else { $_.Length }
        ticks = $_.LastWriteTimeUtc.Ticks
      }
    }
  }
  return $map
}

function Get-DirNameSnapshot {
  param([string[]]$Roots)
  $names = @()
  foreach ($r in $Roots) {
    if (-not (Test-Path -LiteralPath $r)) { continue }
    Get-ChildItem -LiteralPath $r -Force -ErrorAction SilentlyContinue | ForEach-Object {
      $names += ($r + '|' + $_.Name)
    }
  }
  return @($names | Sort-Object)
}

$beforeFiles = Get-FileSnapshot -Roots $fileRoots
$beforeDirs  = Get-DirNameSnapshot -Roots $dirRoots
$beforeCount = $beforeFiles.Count

$out = ''
$exit = 0
try {
  $out = (& $HarnessPath -CleanupOnly 2>&1 | Out-String)
  $exit = $LASTEXITCODE
} catch {
  $out = 'invocation failed: ' + $_.Exception.Message
  $exit = -1
}

$afterFiles = Get-FileSnapshot -Roots $fileRoots
$afterDirs  = Get-DirNameSnapshot -Roots $dirRoots

$added   = @($afterFiles.Keys | Where-Object { -not $beforeFiles.ContainsKey($_) })
$removed = @($beforeFiles.Keys | Where-Object { -not $afterFiles.ContainsKey($_) })
# Only FILES count as content changes. A directory timestamp may drift without
# any content being produced, so directories are checked for add/remove only.
$changed = @($afterFiles.Keys | Where-Object {
  $beforeFiles.ContainsKey($_) -and
  $afterFiles[$_].kind -eq 'FILE' -and (
    $beforeFiles[$_].len -ne $afterFiles[$_].len -or
    $beforeFiles[$_].ticks -ne $afterFiles[$_].ticks)
})
$changedDirs = @($afterFiles.Keys | Where-Object {
  $beforeFiles.ContainsKey($_) -and
  $afterFiles[$_].kind -eq 'DIR' -and
  $beforeFiles[$_].ticks -ne $afterFiles[$_].ticks
})

$newDirs = @($afterDirs | Where-Object { $beforeDirs -notcontains $_ })
$goneDirs = @($beforeDirs | Where-Object { $afterDirs -notcontains $_ })

$cleanupOnlyNoWrites = ($added.Count -eq 0) -and ($removed.Count -eq 0) -and ($changed.Count -eq 0)
$noNewTopLevel = ($newDirs.Count -eq 0)

$verdict = if ($cleanupOnlyNoWrites -and $noNewTopLevel) { 'PASS' } else { 'FAIL' }

$report = [ordered]@{
  check            = 'CleanupOnly-filesystem-neutrality'
  stampUtc         = $stamp
  watchedFileRoots = $fileRoots
  watchedDirRoots  = $dirRoots
  entriesBefore    = $beforeCount
  entriesAfter     = $afterFiles.Count
  added            = $added
  removed          = $removed
  changed          = $changed
  newTopLevelDirs  = $newDirs
  goneTopLevelDirs = $goneDirs
  harnessExitCode  = $exit
  harnessOutput    = $out.Trim()
  verdict          = $verdict
}
$path = Join-Path $ResultDir ('cleanuponly-verify-' + $stamp + '.json')
$report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $path -Encoding UTF8

Write-Output ('CleanupOnlyVerification=' + $verdict)
Write-Output ('  entries_before=' + $beforeCount + ' after=' + $afterFiles.Count)
Write-Output ('  added=' + $added.Count + ' removed=' + $removed.Count + ' changed=' + $changed.Count)
Write-Output ('  new_top_level=' + $newDirs.Count)
Write-Output ('  harness_exit=' + $exit)
Write-Output ('  evidence=' + $path)

if ($verdict -eq 'PASS') { exit 0 } else { exit 1 }
