# RUNTIME-52 FINAL: L-3 membership/independence attacks
. 'F:\DSH\tmp\r52-attack\attack-lib.ps1'
$Repo = 'F:\DSH\test_demo\draft\gh-sync'
$srcK = Join-Path $Repo 'runtime-001\rounds\RUNTIME-52\02_EXECUTION\fresh-wd02-run\20261204T172902Z-WD-02-main-killed'

function New-CaseK3 {
  param([string]$Name)
  $d = Join-Path $Work $Name
  if (Test-Path $d) { cmd /c rd /s /q "$d" 2>$null }
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  Copy-Item "$srcK\*" $d -Force
  Get-ChildItem $d -Filter 'verify-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
  return $d
}
$rows = @()

# ---------- L3-1: the observed environment artifact, taken at face value ----------
# Do the 4 WPS processes (startUtc ~6.4min BEFORE the run) make the case FAIL?
# If yes, R52-ENV-01 is a false attribution caused by PID reuse.
$d = New-CaseK3 'L3-1-asrecorded'
$r = Invoke-Judges $d 300
$rows += Report 'L3-1' 'evidence as recorded (4 WPS pids with pre-run startUtc in member set)' $r

# ---------- L3-2: drop ONLY the 4 spurious (pre-run) members, keep everything else ----------
# If the case flips to PASS, the FAIL was caused by exactly those 4 pids - i.e. by the
# parentage walker's PID-reuse artifact, not by a real escaped descendant.
$d = New-CaseK3 'L3-2-drop-prerun-members'
$spurious = @(30824,33836,12744,29688)
$b = Read-J "$d\external-lineage-before-kill.json"
$b.members = @($b.members | Where-Object { $spurious -notcontains [int]$_.pid })
Write-J "$d\external-lineage-before-kill.json" $b
$a = Read-J "$d\external-lineage-after-reclaim.json"
$a.checks  = @($a.checks  | Where-Object { $spurious -notcontains [int]$_.pid })
if ($a.PSObject.Properties.Name -contains 'stillAlive') { $a.stillAlive = @($a.stillAlive | Where-Object { $spurious -notcontains [int]$_ }) }
Write-J "$d\external-lineage-after-reclaim.json" $a
$r = Invoke-Judges $d 300
$rows += Report 'L3-2' 'ONLY the 4 pre-run WPS members removed (no other change)' $r
($r.vOut -split "`n") | Where-Object { $_ -match '\[FAIL\]|\[PASS\].*external|\[PASS\].*lineage' } | ForEach-Object { '    ' + $_.Trim() } | Select-Object -First 4

# ---------- L3-3: R7 variant - delete two REAL leaf members and sync everything ----------
# Keep the tree parent-closed: 26152 (PING) and 26224 (PING) are leaves.
$d = New-CaseK3 'L3-3-sync-delete-leaves'
$victims = @(26152,26224)
$w = Read-J "$d\run.state.watchdog-verdict.json"
$m = Read-J "$d\run.state.main-verdict.json"
$b = Read-J "$d\external-lineage-before-kill.json"
$a = Read-J "$d\external-lineage-after-reclaim.json"
# job membership (main verdict anchor)
$m.mainJobMembership.jobPids = @($m.mainJobMembership.jobPids | Where-Object { $victims -notcontains [int]$_ })
$m.mainJobMembership.descendantCount = @($m.mainJobMembership.jobPids).Count
# reclaim block
$rec = $w.reclaim
$rec.jobPidsBefore        = @($rec.jobPidsBefore        | Where-Object { $victims -notcontains [int]$_ })
$rec.jobPidsBeforeCount   = @($rec.jobPidsBefore).Count
$rec.pidsBeforeTriples    = @($rec.pidsBeforeTriples    | Where-Object { $victims -notcontains [int]$_.pid })
$rec.perPidGone           = @($rec.perPidGone           | Where-Object { $victims -notcontains [int]$_.pid })
$rec.strictListBefore.pids = @($rec.strictListBefore.pids | Where-Object { $victims -notcontains [int]$_ })
$rec.strictListBefore.assigned = @($rec.strictListBefore.pids).Count
$rec.strictListBefore.returned = @($rec.strictListBefore.pids).Count
$rec.accountingBefore.activeProcesses = @($rec.jobPidsBefore).Count
$rec.accountingBefore.totalProcesses  = @($rec.jobPidsBefore).Count + 1
foreach ($smp in @($rec.accountingSamplesBefore)) { $smp.activeProcesses = @($rec.jobPidsBefore).Count; $smp.totalProcesses = @($rec.jobPidsBefore).Count + 1 }
$rec.accountingAfter.activeProcesses = 0
$rec.accountingAfter.totalProcesses  = @($rec.jobPidsBefore).Count + 1
# external lineage
$b.members = @($b.members | Where-Object { $victims -notcontains [int]$_.pid })
$b.jobPidsAfterScan = @($b.jobPidsAfterScan | Where-Object { $victims -notcontains [int]$_ })
$a.checks  = @($a.checks  | Where-Object { $victims -notcontains [int]$_.pid })
$a.stillAlive = @($a.stillAlive | Where-Object { $victims -notcontains [int]$_ })
Write-J "$d\run.state.main-verdict.json" $m
Write-J "$d\run.state.watchdog-verdict.json" $w
Write-J "$d\external-lineage-before-kill.json" $b
Write-J "$d\external-lineage-after-reclaim.json" $a
$r = Invoke-Judges $d 300
$rows += Report 'L3-3' 'two real leaf members (26152/26224) deleted with accounting/strictList/main/external synchronized' $r
($r.vOut -split "`n") | Where-Object { $_ -match '\[FAIL\]|\[PASS\].*(accounting|member|lineage|job)' } | ForEach-Object { '    ' + $_.Trim() } | Select-Object -First 5

$rows | ForEach-Object { Write-Output $_ }
