#requires -Version 5.1
<#
.SYNOPSIS
  RCA driver: three experiments in one controlled run.

.DESCRIPTION
  Diagnostic only. Produces raw evidence; judgement is a separate step.

  A: holder opens the named job WHILE Main is alive -> object identity proven by
     persisted job limit + exact member-pid agreement with Main's own record.
  B: holder keeps its handle across Main's death -> is the job still alive and
     are the worker pids still enumerable/killable?
  C: observer tries to open the job AFTER Main died with nobody holding it ->
     the "no second handle" failure mode, reproduced.
#>
[CmdletBinding()]
param(
  [string]$EvidenceRoot
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'rca-lib.ps1')

if (-not $EvidenceRoot) { $EvidenceRoot = 'F:\DSH\test_demo\runtime-001\evidence\a0-r49-rca' }
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$root = Join-Path $EvidenceRoot ($stamp + '-WD02-rca2')
New-Item -ItemType Directory -Force -Path $root | Out-Null

$psExe = (Get-Command powershell.exe).Source
$summary = [ordered]@{ stampUtc = $stamp; root = $root; experiments = @() }
$sumPath = Join-Path $root 'summary.json'
function SaveSummary { Write-RcaJson -Path $sumPath -Object $summary | Out-Null }
SaveSummary

function Stop-ProbeTrees {
  Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('ping -n 120 127.0.0.1') } |
    ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch { } }
}

function Wait-MainHolding {
  param([string]$Dir, [int]$TimeoutSeconds = 40)
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $deadline) {
    $f = Join-Path $Dir 'rca-main.json'
    if (Test-Path -LiteralPath $f) {
      try { $j = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json } catch { $j = $null }
      if ($j -and $j.state -eq 'HOLDING') { return $true }
    }
    Start-Sleep -Milliseconds 200
  }
  return $false
}

# ------------------------------------------------------------------ experiment
function Invoke-Experiment {
  param(
    [string]$Name,
    [int]$WorkerCount = 1,
    [switch]$HoldAcrossDeath,
    [switch]$TerminateFromHolder,
    [switch]$ObserverAfterDeathWithNoHolder
  )

  Write-Output ('== ' + $Name + ' ==')
  Stop-ProbeTrees
  $dir = Join-Path $root $Name
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $jobName = 'Local\DSH-RCA-' + [guid]::NewGuid().ToString()

  $main = Start-Process -FilePath $psExe -PassThru -WindowStyle Hidden `
    -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'rca-main.ps1'),
      '-EvidenceDir',$dir,'-JobName',$jobName,'-FingerprintLimit','777','-WorkerCount',[string]$WorkerCount) `
    -RedirectStandardOutput (Join-Path $dir 'main-console.txt') `
    -RedirectStandardError (Join-Path $dir 'main-console.txt.err')

  $ok = Wait-MainHolding -Dir $dir -TimeoutSeconds 60
  $rec = [ordered]@{
    name = $Name; dir = $dir; jobName = $jobName; mainPid = $main.Id
    mainReachedHolding = $ok
    holderOutput = @(); observerOutput = @(); orphanPids = @()
  }

  if (-not $ok) {
    $rec.failure = 'main never reached HOLDING'
    $summary.experiments += $rec; SaveSummary
    try { Stop-Process -Id $main.Id -Force -ErrorAction SilentlyContinue } catch { }
    return
  }

  if ($HoldAcrossDeath) {
    $holdArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'rca-hold.ps1'),
      '-EvidenceDir',$dir,'-JobName',$jobName,'-MainPid',[string]$main.Id,
      '-FingerprintLimit','777','-WaitMainGoneSeconds','60')
    if ($TerminateFromHolder) { $holdArgs += '-Terminate' }

    $hold = Start-Process -FilePath $psExe -PassThru -WindowStyle Hidden -ArgumentList $holdArgs `
      -RedirectStandardOutput (Join-Path $dir 'holder-console.txt') `
      -RedirectStandardError (Join-Path $dir 'holder-console.txt.err')
    $rec.holderPid = $hold.Id

    # Poll the holder's evidence file instead of waiting on the Process object:
    # WaitForExit() on a redirected Start-Process handle blocks indefinitely here.
    function Read-Hold {
      $hf = Join-Path $dir 'rca-hold.json'
      if (-not (Test-Path -LiteralPath $hf)) { return $null }
      try { return (Get-Content -LiteralPath $hf -Raw | ConvertFrom-Json) } catch { return $null }
    }

    # 1) wait for proven identity (a second handle provably exists)
    $dl = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $dl) {
      $hj = Read-Hold
      if ($hj -and $hj.identity -and ($null -ne $hj.identity.proven)) { break }
      Start-Sleep -Milliseconds 150
    }
    $rec.identityObservedBeforeKill = (Read-Hold).identity

    # 2) kill Main (faithful crash: no chance to clean up)
    try { Stop-Process -Id $main.Id -Force -ErrorAction Stop } catch { }
    $rec.mainKilledUtc = (Get-Date).ToUniversalTime().ToString('o')

    # 3) wait for the holder to finish its post-death + terminate steps
    $dl = (Get-Date).AddSeconds(120)
    while ((Get-Date) -lt $dl) {
      $hj = Read-Hold
      if ($hj -and $hj.mainGone -and (@($hj.afterTerminate).Count -gt 0 -or -not $TerminateFromHolder)) { break }
      if (-not (Get-Process -Id $hold.Id -ErrorAction SilentlyContinue)) { break }
      Start-Sleep -Milliseconds 200
    }
    Start-Sleep -Milliseconds 400
    $rec.holderOutput = @(Get-Content -LiteralPath (Join-Path $dir 'holder-console.txt') -ErrorAction SilentlyContinue)
    $rec.holderStillRunning = [bool](Get-Process -Id $hold.Id -ErrorAction SilentlyContinue)
    if ($rec.holderStillRunning) { try { Stop-Process -Id $hold.Id -Force -ErrorAction SilentlyContinue } catch { } }
    Write-Output ($rec.holderOutput -join "`n")

    if ($ObserverAfterDeathWithNoHolder -eq $false) {
      # Orphan check right after the reclaim, before cleanup.
      Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine.Contains('ping -n 120 127.0.0.1') } |
        ForEach-Object { $rec.orphanPids += [int]$_.ProcessId }
    }
  } else {
    try { Stop-Process -Id $main.Id -Force -ErrorAction Stop } catch { }
    $rec.mainKilledUtc = (Get-Date).ToUniversalTime().ToString('o')
    Start-Sleep -Milliseconds 700
    $out = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'rca-observer.ps1') `
      -EvidenceDir $dir -JobName $jobName -Tag 'after-death-no-holder' -FingerprintLimit 777 2>&1
    $rec.observerExit = $LASTEXITCODE
    $rec.observerOutput = @($out)
    Write-Output ($out -join "`n")
    Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='PING.EXE'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -and $_.CommandLine.Contains('ping -n 120 127.0.0.1') } |
      ForEach-Object { $rec.orphanPids += [int]$_.ProcessId }
  }

  $summary.experiments += $rec
  SaveSummary
  Stop-ProbeTrees
  Write-Output ('-- orphanPids=' + ($rec.orphanPids -join ','))
  Write-Output ''
}

Invoke-Experiment -Name 'D1-holder-across-death' -WorkerCount 2 -HoldAcrossDeath -TerminateFromHolder
Invoke-Experiment -Name 'D2-no-holder-after-death' -WorkerCount 1 -ObserverAfterDeathWithNoHolder

Write-Output ('RCA_ROOT=' + $root)
Write-Output ('RCA_SUMMARY=' + $sumPath)
