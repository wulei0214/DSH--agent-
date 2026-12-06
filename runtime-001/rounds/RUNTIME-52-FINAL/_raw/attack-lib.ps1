# RUNTIME-52 FINAL independent attack harness (reviewer-side, read-only w.r.t. repo)
$ErrorActionPreference = 'Stop'
$Repo   = 'F:\DSH\test_demo\draft\gh-sync'
$Verify = Join-Path $Repo 'runtime-001\impl\watchdog\r49-watchdog-verify.ps1'
$Recheck= Join-Path $Repo 'runtime-001\impl\watchdog\r49-watchdog-recheck.ps1'
$Src    = Join-Path $Repo 'runtime-001\evidence\a0-r49\20261204T144553Z-WD-02-main-killed'
$Work   = 'F:\DSH\tmp\r52-attack'
$env:TEMP = 'F:\DSH\tmp\r52-temp'; $env:TMP = $env:TEMP

function New-Case {
  param([string]$Name)
  $d = Join-Path $Work $Name
  if (Test-Path $d) { cmd /c rd /s /q "$d" 2>$null }
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  Copy-Item "$Src\*" $d -Force
  Get-ChildItem $d -Filter 'verify-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
  return $d
}
function Read-J { param([string]$P) Get-Content -LiteralPath $P -Raw -Encoding UTF8 | ConvertFrom-Json }
function Write-J {
  param([string]$P, $O)
  [IO.File]::WriteAllText($P, ($O | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
}
function Out-Field {
  param([string]$Text, [string]$Name)
  $m = [regex]::Match($Text, '(?m)^' + [regex]::Escape($Name) + '=(.+?)\s*$')
  if ($m.Success) { return $m.Groups[1].Value.Trim() }
  return 'MISSING'
}
function Invoke-Judges {
  param([string]$Dir, [int]$Period = 0)
  $vArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$Verify,'-CaseDir',$Dir,'-ResultDir',$Dir)
  $rArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$Recheck,'-CaseDir',$Dir)
  if ($Period -gt 0) {
    if ((Get-Content -LiteralPath $Verify -Raw) -match 'HeartbeatPeriodMs') { $vArgs += @('-HeartbeatPeriodMs',[string]$Period) }
    if ((Get-Content -LiteralPath $Recheck -Raw) -match 'HeartbeatPeriodMs') { $rArgs += @('-HeartbeatPeriodMs',[string]$Period) }
  }
  $vOut = (& powershell.exe @vArgs 2>&1 | Out-String)
  $rOut = (& powershell.exe @rArgs 2>&1 | Out-String)
  return [pscustomobject]@{
    vStruct = Out-Field $vOut 'VERIFY_STRUCTURAL_VERDICT'
    vClaim  = Out-Field $vOut 'VERIFY_VERDICT'
    rStruct = Out-Field $rOut 'RECHECK_STRUCTURAL_VERDICT'
    rClaim  = Out-Field $rOut 'RECHECK_VERDICT'
    vOut    = $vOut
    rOut    = $rOut
  }
}
function Report {
  param([string]$Id, [string]$Desc, $Res)
  $sf = if ($Res.vStruct -eq $Res.rStruct) { 'agree' } else { 'DIVERGE' }
  $cf = if ($Res.vClaim  -eq $Res.rClaim)  { 'agree' } else { 'DIVERGE' }
  $sp = ($Res.vStruct -eq 'PASS' -and $Res.rStruct -eq 'PASS')
  $cp = ($Res.vClaim  -eq 'PASS' -and $Res.rClaim  -eq 'PASS')
  '{0,-10} struct={1}/{2}[{3}] claim={4}/{5}[{6}] STRUCT_DOUBLE_PASS={7} CLAIM_DOUBLE_PASS={8} :: {9}' -f `
    $Id, $Res.vStruct, $Res.rStruct, $sf, $Res.vClaim, $Res.rClaim, $cf, $sp, $cp, $Desc
}
