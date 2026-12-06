#requires -Version 5.1
<#
  独立复核辅助脚本：只在冻结包内做只读检查，不运行测试套件、不写入包内。
  输出：PASS/FAIL/INSUFFICIENT_EVIDENCE 结构化结果，供独立 Reviewer 引用。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$PackageRoot,
  [string]$AnchorPath,
  [string]$OutPath
)
$ErrorActionPreference = 'Stop'
$pkg = [System.IO.Path]::GetFullPath($PackageRoot)
$checks = New-Object System.Collections.ArrayList
function Add-C { param($id, $state, $detail) $null = $checks.Add([ordered]@{ check=$id; state=$state; detail=[string]$detail }) }
function Read-J { param($p) try { Get-Content -LiteralPath $p -Raw | ConvertFrom-Json } catch { $null } }

$m = Read-J (Join-Path $pkg 'PACKAGE-MANIFEST.txt')
Add-C 'manifest.exists' $(if ($m) { 'PASS' } else { 'FAIL' }) ($m.entryCount)
$missing=0; $bad=0; $listed = New-Object System.Collections.Generic.HashSet[string]
foreach ($e in @($m.entries)) {
  $p = Join-Path $pkg ($e.path -replace '/', '\')
  $null = $listed.Add([string]$e.path)
  if (-not (Test-Path -LiteralPath $p)) { $missing++; continue }
  if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne $e.sha256) { $bad++ }
}
Add-C 'manifest.entriesPresent' $(if ($missing -eq 0) { 'PASS' } else { 'FAIL' }) ("missing=$missing/$($m.entryCount)")
Add-C 'manifest.hashesMatch' $(if ($bad -eq 0) { 'PASS' } else { 'FAIL' }) ("bad=$bad/$($m.entryCount)")

$excluded = @($m.excludes)
$unlisted = New-Object System.Collections.ArrayList
foreach ($f in (Get-ChildItem -LiteralPath $pkg -Recurse -File)) {
  $rel = ($f.FullName.Substring($pkg.Length).TrimStart('\','/') -replace '\\','/')
  if ($rel -eq 'PACKAGE-MANIFEST.txt') { continue }
  $skip = $false
  foreach ($ex in $excluded) { if ($rel -like $ex) { $skip = $true; break } }
  if (-not $skip -and -not $listed.Contains($rel)) { $null = $unlisted.Add($rel) }
}
Add-C 'manifest.noUnlisted' $(if ($unlisted.Count -eq 0) { 'PASS' } else { 'FAIL' }) ('unlisted=' + (($unlisted | Select-Object -First 5) -join ','))

if ($AnchorPath) {
  $anchorSha = ((Get-Content -LiteralPath $AnchorPath -Raw).Trim() -split '\s+')[0]
  $actual = (Get-FileHash -LiteralPath (Join-Path $pkg 'PACKAGE-MANIFEST.txt') -Algorithm SHA256).Hash
  Add-C 'manifest.selfAnchored' $(if ($anchorSha -eq $actual) { 'PASS' } else { 'FAIL' }) ("anchor=$anchorSha actual=$actual")
} else { Add-C 'manifest.selfAnchored' 'INSUFFICIENT_EVIDENCE' 'no AnchorPath' }

# A/B 哈希可复现性：deliverable-hashes.json 中的原始记录必须与冻结包字节一致
foreach ($case in @('accepted','rejected')) {
  $dir = Join-Path $pkg "evidence\task03-real\$case"
  $dh = Read-J (Join-Path $dir 'deliverable-hashes.json')
  $badFiles = 0
  foreach ($prop in $dh.PSObject.Properties) {
    $p = Join-Path $dir ($prop.Name -replace '/', '\')
    if (-not (Test-Path -LiteralPath $p)) { $badFiles++; continue }
    $actual = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
    if ($actual -ne $prop.Value.sha256) { $badFiles++ }
  }
  Add-C "task03.$case.deliverableHashesMatch" $(if ($badFiles -eq 0) { 'PASS' } else { 'FAIL' }) ("badFiles=$badFiles")
  $review = Read-J (Join-Path $dir 'main-review.json')
  Add-C "task03.$case.recordedVerdict" $(if ($review.mainVerdict) { 'PASS' } else { 'FAIL' }) ($review.mainVerdict)
  $tf = Read-J (Join-Path $dir 'task-final.json')
  Add-C "task03.$case.threeFields" $(if ($tf.workerStatus -and $tf.mainVerdict -and $tf.integrationStatus) { 'PASS' } else { 'FAIL' }) ("worker=$($tf.workerStatus) main=$($tf.mainVerdict) integ=$($tf.integrationStatus)")
}

# 在冻结包内重跑 Main 验收（只读；不改包内文件）
$acc = Join-Path $pkg 'impl\acceptance\R54.Acceptance.psm1'
Import-Module $acc -Force
foreach ($case in @('accepted','rejected')) {
  $dir = Join-Path $pkg "evidence\task03-real\$case"
  $r = Invoke-R54MainReview -WorkspacePath $dir -InputPath (Join-Path $dir 'input.txt') -NowUtc { [datetime]::UtcNow }
  $expected = if ($case -eq 'accepted') { 'ACCEPTED' } else { 'REJECTED' }
  Add-C "task03.$case.reviewReproducible" $(if ($r.mainVerdict -eq $expected) { 'PASS' } else { 'FAIL' }) ("rerun=$($r.mainVerdict) expected=$expected reason=$($r.reason)")
}

# 事件流完整性
$streamPath = Join-Path $pkg 'evidence\rc-evidence\rig\events.jsonl'
if (Test-Path -LiteralPath $streamPath) {
  $evs = @()
  foreach ($l in [System.IO.File]::ReadLines($streamPath)) { if ($l.Trim()) { try { $evs += ($l | ConvertFrom-Json) } catch {} } }
  $ids = New-Object System.Collections.Generic.HashSet[string]
  $dup = 0
  foreach ($e in $evs) { if (-not $ids.Add([string]$e.eventId)) { $dup++ } }
  Add-C 'events.uniqueIds' $(if ($dup -eq 0) { 'PASS' } else { 'FAIL' }) ("events=$($evs.Count) dup=$dup")
  # EVENT_STREAM_FINALIZED 是终结记录，按设计不参与事件哈希链（无 prevHash/eventHash），
  # 所以链条校验必须跳过它，否则会把正确实现误判成 FAIL。
  $chainEvents = @($evs | Where-Object { $_.eventType -ne 'EVENT_STREAM_FINALIZED' })
  $chain = $true
  if ($chainEvents.Count -gt 0 -and $chainEvents[0].prevHash -ne 'GENESIS') { $chain = $false }
  for ($i = 1; $i -lt $chainEvents.Count; $i++) {
    if ($chainEvents[$i].prevHash -ne $chainEvents[$i-1].eventHash) { $chain = $false; break }
  }
  Add-C 'events.hashChain' $(if ($chain) { 'PASS' } else { 'FAIL' }) ("linked=$($chainEvents.Count) excluding finalize record")
  $fin = @($evs | Where-Object { $_.eventType -eq 'EVENT_STREAM_FINALIZED' }).Count
  Add-C 'events.finalRecord' $(if ($fin -eq 1) { 'PASS' } else { 'FAIL' }) ("final=$fin")
}

$pass = @($checks | Where-Object { $_.state -eq 'PASS' }).Count
$fail = @($checks | Where-Object { $_.state -eq 'FAIL' }).Count
$ins  = @($checks | Where-Object { $_.state -eq 'INSUFFICIENT_EVIDENCE' }).Count
$verdict = if ($fail -gt 0) { 'FAIL' } elseif ($ins -gt 0) { 'INSUFFICIENT_EVIDENCE' } else { 'PASS' }
$result = [ordered]@{ schema='r54.review-readonly/1'; ranAtUtc=[datetime]::UtcNow.ToString('o'); packageRoot=$pkg; verdict=$verdict; pass=$pass; fail=$fail; insufficient=$ins; checks=$checks }
$json = $result | ConvertTo-Json -Depth 8
if ($OutPath) { Set-Content -LiteralPath $OutPath -Value $json -Encoding UTF8 }
Write-Output ("REVIEW-READONLY verdict=$verdict pass=$pass fail=$fail insuff=$ins")
foreach ($c in @($checks | Where-Object { $_.state -ne 'PASS' })) { Write-Output ("  [{0}] {1} :: {2}" -f $c.state, $c.check, $c.detail) }
if ($fail -gt 0) { exit 1 } else { exit 0 }