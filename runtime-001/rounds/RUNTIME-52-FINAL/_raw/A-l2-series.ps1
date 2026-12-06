# RUNTIME-52 FINAL: L-2 attacks against the clean structural-PASS baseline (fresh-wd01, normalClose)
. 'F:\DSH\tmp\r52-attack\attack-lib.ps1'
$Repo = 'F:\DSH\test_demo\draft\gh-sync'
$srcW1 = Join-Path $Repo 'runtime-001\rounds\RUNTIME-52\02_EXECUTION\fresh-wd01-run'

function New-Case1 {
  param([string]$Name)
  $d = Join-Path $Work $Name
  if (Test-Path $d) { cmd /c rd /s /q "$d" 2>$null }
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  Copy-Item "$srcW1\*" $d -Force
  Get-ChildItem $d -Filter 'verify-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
  return $d
}
function Show-Findings {
  param($Res, [string]$Key)
  ($Res.vOut -split "`n") | Where-Object { $_ -match "$Key" } | ForEach-Object { '    ' + $_.Trim() } | Select-Object -First 3
}

$rows = @()

# L2-A: equal timestamps (the documented R51 defect)
$d = New-Case1 'L2A-equal-stamps'
$m = Read-J "$d\run.state.main-verdict.json"
$m.heartbeatTimeline[2].t = $m.heartbeatTimeline[1].t
Write-J "$d\run.state.main-verdict.json" $m
$r = Invoke-Judges $d 300
$rows += Report 'L2-A' 'two beats share an identical timestamp (strict-increase test)' $r

# L2-B: perfect synthetic series replacing all 38 beats, monoMs consistent
$d = New-Case1 'L2B-synthetic-38'
$m = Read-J "$d\run.state.main-verdict.json"
$n = $m.heartbeatTimeline.Count
$t0 = [datetime]::Parse($m.heartbeatTimeline[0].t, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
$new = @(); for ($i=0; $i -lt $n; $i++) { $new += [pscustomobject]@{ n=$i+1; t=$t0.AddMilliseconds(300*$i).ToString('o'); monoMs=(300*$i) } }
$m.heartbeatTimeline = $new
$m.lastHeartbeatUtc = $new[$n-1].t
$m.heartbeatCount = $n
Write-J "$d\run.state.main-verdict.json" $m
$r = Invoke-Judges $d 300
$rows += Report 'L2-B' "all $n beats replaced by a synthetic perfect 300ms series (self-consistent)" $r

# L2-C: wall clock made uniform 300ms but monoMs left at ORIGINAL real values
$d = New-Case1 'L2C-wall-uniform-mono-real'
$m = Read-J "$d\run.state.main-verdict.json"
$n = $m.heartbeatTimeline.Count
$t0 = [datetime]::Parse($m.heartbeatTimeline[0].t, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
$firstMono = $m.heartbeatTimeline[0].monoMs
for ($i=0; $i -lt $n; $i++) { $m.heartbeatTimeline[$i].t = $t0.AddMilliseconds(300*$i).ToString('o') }
$m.lastHeartbeatUtc = $m.heartbeatTimeline[$n-1].t
Write-J "$d\run.state.main-verdict.json" $m
$r = Invoke-Judges $d 300
$rows += Report 'L2-C' 'wall times normalized to exact 300ms cadence, real monoMs values retained (wall/mono incoherent)' $r

# L2-D: monoMs regression only
$d = New-Case1 'L2D-mono-regress'
$m = Read-J "$d\run.state.main-verdict.json"
$m.heartbeatTimeline[5].monoMs = 2
Write-J "$d\run.state.main-verdict.json" $m
$r = Invoke-Judges $d 300
$rows += Report 'L2-D' 'single monoMs regression (monotonic clock violated), wall clock untouched' $r

# L2-E: strip monoMs from every beat (wall-clock only record)
$d = New-Case1 'L2E-no-mono'
$m = Read-J "$d\run.state.main-verdict.json"
foreach ($b in $m.heartbeatTimeline) { $b.PSObject.Properties.Remove('monoMs') }
Write-J "$d\run.state.main-verdict.json" $m
$r = Invoke-Judges $d 300
$rows += Report 'L2-E' 'every beat stripped of monoMs (no monotonic evidence at all)' $r

# L2-F: shrink the run to 3 beats, adjust count/last
$d = New-Case1 'L2F-truncate-3'
$m = Read-J "$d\run.state.main-verdict.json"
$keep = @($m.heartbeatTimeline)[0..2]
$m.heartbeatTimeline = $keep; $m.heartbeatCount = 3; $m.lastHeartbeatUtc = $keep[2].t
Write-J "$d\run.state.main-verdict.json" $m
$r = Invoke-Judges $d 300
$rows += Report 'L2-F' 'timeline truncated to 3 beats, count and lastHeartbeatUtc synchronized' $r

$rows | ForEach-Object { Write-Output $_ }
Write-Output ''
Write-Output '=== finding detail for the clean-PASS baseline (for reference) ==='
$d0 = New-Case1 'L2-ref'
$rr = Invoke-Judges $d0 300
Show-Findings $rr 'main_evidence'
