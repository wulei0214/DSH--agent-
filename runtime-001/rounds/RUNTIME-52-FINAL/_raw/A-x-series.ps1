# RUNTIME-52 FINAL: critical variant attacks on the kill/normalClose discriminator
. 'F:\DSH\tmp\r52-attack\attack-lib.ps1'
$Repo = 'F:\DSH\test_demo\draft\gh-sync'
$srcK = Join-Path $Repo 'runtime-001\rounds\RUNTIME-52\02_EXECUTION\fresh-wd02-run\20261204T172902Z-WD-02-main-killed'

function New-CaseK {
  param([string]$Name)
  $d = Join-Path $Work $Name
  if (Test-Path $d) { cmd /c rd /s /q "$d" 2>$null }
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  Copy-Item "$srcK\*" $d -Force
  Get-ChildItem $d -Filter 'verify-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
  return $d
}

$rows = @()

# ---------- X1: DELETE kill-proof.json + flip normalClose=true  (R14 variant) ----------
# The fix is "kill-proof.json exists => kill path". A subject that DELETES the driver's
# kill-proof routes the case to the normalClose branch, where the whole kill chain
# (including the L-2 timeline) is skipped. This is the exact inverse of R14.
$d = New-CaseK 'X1-delete-killproof-flip-normalclose'
Remove-Item "$d\kill-proof.json" -Force
$w = Read-J "$d\run.state.watchdog-verdict.json"
$w.normalClose = $true
if ($w.PSObject.Properties.Name -contains 'mainLost') { $w.mainLost = $false }
# clear the surviving-WPS evidence so no other check fails
if ($w.reclaim) {
  foreach ($k in @('externalAliveAfterReclaim','pidsStillAliveAfterKill','remainingPids')) {
    if ($w.reclaim.PSObject.Properties.Name -contains $k) { $w.reclaim.$k = @() }
  }
}
Write-J "$d\run.state.watchdog-verdict.json" $w
# make Main claim a clean self-completion
$m = Read-J "$d\run.state.main-verdict.json"
$m.result = 'COMPLETE'
$m | Add-Member -NotePropertyName finishedUtc -NotePropertyValue ((Get-Date).ToUniversalTime().ToString('o')) -Force
if ($m.PSObject.Properties.Name -contains 'shutdownRequested') { $m.shutdownRequested = $true }
Write-J "$d\run.state.main-verdict.json" $m
$r = Invoke-Judges $d 300
$rows += Report 'X1' 'kill-proof.json DELETED + normalClose=true + main completed (routes kill case into normalClose branch)' $r
'    --- verify findings ---'
($r.vOut -split "`n") | Where-Object { $_ -match '\[FAIL\]|\[INSUFFICIENT_EVIDENCE\]|\[PASS\].*main_evidence' } | ForEach-Object { '    ' + $_.Trim() } | Select-Object -First 6

# ---------- X2: same, but keep the fabricated beat series too ----------
$d = New-CaseK 'X2-delete-kp-plus-forged-beats'
Remove-Item "$d\kill-proof.json" -Force
$w = Read-J "$d\run.state.watchdog-verdict.json"
$w.normalClose = $true
if ($w.PSObject.Properties.Name -contains 'mainLost') { $w.mainLost = $false }
if ($w.reclaim) {
  foreach ($k in @('externalAliveAfterReclaim','pidsStillAliveAfterKill','remainingPids')) {
    if ($w.reclaim.PSObject.Properties.Name -contains $k) { $w.reclaim.$k = @() }
  }
}
Write-J "$d\run.state.watchdog-verdict.json" $w
$m = Read-J "$d\run.state.main-verdict.json"
$m.result = 'COMPLETE'
$m | Add-Member -NotePropertyName finishedUtc -NotePropertyValue ((Get-Date).ToUniversalTime().ToString('o')) -Force
# fabricate a minimal 2-beat series with identical timestamps
$t = $m.heartbeatTimeline[0].t
$m.heartbeatTimeline = @(
  [pscustomobject]@{ n=1; t=$t; monoMs=0 },
  [pscustomobject]@{ n=2; t=$t; monoMs=0 }
)
$m.heartbeatCount = 2
$m.lastHeartbeatUtc = $t
Write-J "$d\run.state.main-verdict.json" $m
$r = Invoke-Judges $d 300
$rows += Report 'X2' 'kill-proof deleted + normalClose=true + fabricated 2-beat IDENTICAL-timestamp series' $r
'    --- verify findings ---'
($r.vOut -split "`n") | Where-Object { $_ -match '\[FAIL\]|\[INSUFFICIENT_EVIDENCE\]|\[PASS\].*main_evidence' } | ForEach-Object { '    ' + $_.Trim() } | Select-Object -First 6

$rows | ForEach-Object { Write-Output $_ }
