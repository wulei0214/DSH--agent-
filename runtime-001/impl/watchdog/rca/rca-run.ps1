#requires -Version 5.1
<#
.SYNOPSIS
  RCA driver: reproduces WD-02 shape twice, once with the observer running while
  Main is ALIVE (identity can be cross-checked on both sides) and once after Main
  is force-killed (does the named job still exist?).

.DESCRIPTION
  Diagnostic only. Produces raw evidence; judgement happens in a separate step.
#>
[CmdletBinding()]
param(
  [string]$EvidenceRoot
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'rca-lib.ps1')

if (-not $EvidenceRoot) { $EvidenceRoot = 'F:\DSH\test_demo\runtime-001\evidence\a0-r49-rca' }
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$root = Join-Path $EvidenceRoot ($stamp + '-WD02-rca')
New-Item -ItemType Directory -Force -Path $root | Out-Null

$psExe = (Get-Command powershell.exe).Source
$summary = [ordered]@{ stampUtc = $stamp; root = $root; runs = @() }

function Stop-ProbeTrees {
  Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('ping -n 120 127.0.0.1') } |
    ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch { } }
}

# ---------------------------------------------------------------- experiment A
# Observer runs while Main is alive => same-object identity can be proven.
Write-Output '== RCA-A: observer while Main alive =='
Stop-ProbeTrees
$dirA = Join-Path $root 'A-observer-while-alive'
New-Item -ItemType Directory -Force -Path $dirA | Out-Null
$jobNameA = 'Local\DSH-RCA-A-' + [guid]::NewGuid().ToString()
$mainA = Start-Process -FilePath $psExe -PassThru -WindowStyle Hidden `
  -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'rca-main.ps1'),
    '-EvidenceDir',$dirA,'-JobName',$jobNameA,'-FingerprintLimit','777','-WorkerCount','1') `
  -RedirectStandardOutput (Join-Path $dirA 'main-console.txt') `
  -RedirectStandardError (Join-Path $dirA 'main-console.txt.err')

$deadline = (Get-Date).AddSeconds(30)
while ((Get-Date) -lt $deadline) {
  $f = Join-Path $dirA 'rca-main.json'
  if (Test-Path $f) {
    try { $j = Get-Content $f -Raw | ConvertFrom-Json } catch { $j = $null }
    if ($j -and $j.state -eq 'HOLDING') { break }
  }
  Start-Sleep -Milliseconds 200
}

$obsA = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'rca-observer.ps1') `
  -EvidenceDir $dirA -JobName $jobNameA -Tag 'A-while-alive' -FingerprintLimit 777 2>&1
$obsAExit = $LASTEXITCODE
Write-Output ($obsA -join "`n")

$summary.runs += [ordered]@{
  experiment = 'A-observer-while-main-alive'
  mainPid = $mainA.Id
  jobName = $jobNameA
  observerExit = $obsAExit
  observerOutput = @($obsA)
}
Write-RcaJson -Path (Join-Path $root 'summary.json') -Object $summary | Out-Null

# ---------------------------------------------------------------- experiment B
# Kill Main, then run the observer: is the named job still openable?
Write-Output '== RCA-B: observer after Main killed =='
try { Stop-Process -Id $mainA.Id -Force -ErrorAction Stop } catch { }
Start-Sleep -Milliseconds 500          # let the process object settle
$mainAGone = -not (Test-RcaAlive -ProcId $mainA.Id)

$obsB = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'rca-observer.ps1') `
  -EvidenceDir $dirA -JobName $jobNameA -Tag 'B-after-main-killed' -FingerprintLimit 777 2>&1
$obsBExit = $LASTEXITCODE
Write-Output ($obsB -join "`n")

$summary.runs += [ordered]@{
  experiment = 'B-observer-after-main-killed'
  mainPidGone = $mainAGone
  jobName = $jobNameA
  observerExit = $obsBExit
  observerOutput = @($obsB)
}
Write-RcaJson -Path (Join-Path $root 'summary.json') -Object $summary | Out-Null

# Did the worker survive Main's death? (the orphan gap WD-02 must prove or disprove)
$orphans = @()
Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -and $_.CommandLine.Contains('ping -n 120 127.0.0.1') } |
  ForEach-Object { $orphans += [pscustomobject]@{ pid = $_.ProcessId; parent = $_.ParentProcessId; name = $_.Name } }
$summary.runs += [ordered]@{ experiment = 'C-orphans-after-main-death'; orphans = $orphans; count = $orphans.Count }
Write-RcaJson -Path (Join-Path $root 'summary.json') -Object $summary | Out-Null

Write-Output ('RCA_ORPHANS_AFTER_MAIN_DEATH=' + $orphans.Count)
Stop-ProbeTrees
Write-Output ('RCA_ROOT=' + $root)
Write-Output ('RCA_SUMMARY=' + (Join-Path $root 'summary.json'))
