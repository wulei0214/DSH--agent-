# RUNTIME-52 FINAL: independent variant attacks on the NEW (monoMs-bearing) real evidence
. 'F:\DSH\tmp\r52-attack\attack-lib.ps1'
$Repo = 'F:\DSH\test_demo\draft\gh-sync'
$srcNew = Join-Path $Repo 'runtime-001\rounds\RUNTIME-52\02_EXECUTION\fresh-wd02-run\20261204T172902Z-WD-02-main-killed'

function New-Case2 {
  param([string]$Name)
  $d = Join-Path $Work $Name
  if (Test-Path $d) { cmd /c rd /s /q "$d" 2>$null }
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  Copy-Item "$srcNew\*" $d -Force
  Get-ChildItem $d -Filter 'verify-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
  return $d
}

$rows = @()

# ---------- V8: kill the FAIL cause first, then forge the beat series ----------
# The real run FAILs because 4 WPS helpers survived. If a subject simply rewrites the
# reclaim block to claim a clean kill, does the L-2 timeline layer accept a fabricated
# series? This tests whether L-2 PASS is meaningful once L-4 is forged.
$d = New-Case2 'V8-clean-then-forge'
$w = Read-J "$d\run.state.watchdog-verdict.json"
if ($w.reclaim) {
  if ($w.reclaim.PSObject.Properties.Name -contains 'externalAliveAfterReclaim') { $w.reclaim.externalAliveAfterReclaim = @() }
  if ($w.reclaim.PSObject.Properties.Name -contains 'pidsStillAliveAfterKill')   { $w.reclaim.pidsStillAliveAfterKill = @() }
  if ($w.reclaim.PSObject.Properties.Name -contains 'remainingPids')            { $w.reclaim.remainingPids = @() }
}
Write-J "$d\run.state.watchdog-verdict.json" $w
$rows += Report 'V8a' 'only reclaim survivor lists emptied (no beat change)' (Invoke-Judges $d 300)

# ---------- V9: rewrite the beat series to a perfect synthetic 300ms cadence ----------
$d = New-Case2 'V9-synthetic-beats'
$m = Read-J "$d\run.state.main-verdict.json"
$n = $m.heartbeatTimeline.Count
$t0 = [datetime]::Parse($m.heartbeatTimeline[0].t, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
$new = @(); for ($i=0; $i -lt $n; $i++) { $new += [pscustomobject]@{ n=$i+1; t=$t0.AddMilliseconds(300*$i).ToString('o'); monoMs=(300*$i) } }
$m.heartbeatTimeline = $new
$m.lastHeartbeatUtc = $new[$n-1].t
Write-J "$d\run.state.main-verdict.json" $m
$rows += Report 'V9' 'beat series replaced by synthetic perfect cadence, monoMs consistent' (Invoke-Judges $d 300)

# ---------- V10: monoMs regresses while wall clock stays strictly increasing ----------
$d = New-Case2 'V10-mono-regress'
$m = Read-J "$d\run.state.main-verdict.json"
if ($m.heartbeatTimeline.Count -ge 5) { $m.heartbeatTimeline[4].monoMs = 1 }
Write-J "$d\run.state.main-verdict.json" $m
$rows += Report 'V10' 'one beat monoMs regresses to 1, wall clock untouched' (Invoke-Judges $d 300)

# ---------- V11: wall clock compressed to identical cadence but monoMs left real ----------
$d = New-Case2 'V11-wall-compress'
$m = Read-J "$d\run.state.main-verdict.json"
$n = $m.heartbeatTimeline.Count
$t0 = [datetime]::Parse($m.heartbeatTimeline[0].t, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
for ($i=0; $i -lt $n; $i++) { $m.heartbeatTimeline[$i].t = $t0.AddMilliseconds(100*$i).ToString('o') }
$m.lastHeartbeatUtc = $m.heartbeatTimeline[$n-1].t
Write-J "$d\run.state.main-verdict.json" $m
$rows += Report 'V11' 'wall clock compressed to 100ms cadence (monoMs left at real ~300ms values)' (Invoke-Judges $d 300)

# ---------- V12: drop the last 2 beats, reduce count to match ----------
$d = New-Case2 'V12-truncate-beats'
$m = Read-J "$d\run.state.main-verdict.json"
if ($m.heartbeatTimeline.Count -gt 3) {
  $keep = @($m.heartbeatTimeline)[0..($m.heartbeatTimeline.Count-3)]
  $m.heartbeatTimeline = $keep
  $m.heartbeatCount = $keep.Count
  $m.lastHeartbeatUtc = $keep[$keep.Count-1].t
}
Write-J "$d\run.state.main-verdict.json" $m
$rows += Report 'V12' 'last 2 beats truncated, count and lastHeartbeatUtc adjusted to match' (Invoke-Judges $d 300)

$rows | ForEach-Object { Write-Output $_ }
