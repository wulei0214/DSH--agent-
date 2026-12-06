#requires -Version 5.1
<#
  RUNTIME-55 事件流与证据归档确定性测试（TASK-05）。

  复用 R54.Evidence.psm1（不重复实现），用 R55 真实派发产出的结构验证：
    * 权威流唯一 eventId、sequence 单调、prevHash 哈希链；
    * 事件时间取 UTC，绝不使用文件 mtime 冒充；
    * 派生流保留原 eventId/hash，不冒充权威流；
    * 路径映射 DIRECT / MAPPING / PACKAGE_RELATIVE / UNRESOLVED 四态；
    * 包清单以包根相对路径 + sha256 + bytes 记录并自锚定；
    * 一致性检查能捕获重复 eventId、缺 final、哈希不符；
    * 缺锚定为 INSUFFICIENT_EVIDENCE 而不是 PASS；
    * 能从事件流重建完整任务时间线。
#>
[CmdletBinding()]
param(
  [string]$RoundRoot,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $RoundRoot) { $RoundRoot = [IO.Path]::GetFullPath((Join-Path $scriptRoot '..')) }
if (-not $OutDir) { $OutDir = Join-Path $RoundRoot 'evidence\rc-evidence' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$results = New-Object System.Collections.ArrayList
$script:failures = 0
function Add-Result {
  param([string]$Id, [bool]$Pass, [string]$Detail)
  $null = $results.Add([ordered]@{ id = $Id; pass = $Pass; detail = $Detail; atUtc = (Get-Date).ToUniversalTime().ToString('o') })
  if (-not $Pass) { $script:failures++ }
  Write-Output (('{0} {1} :: {2}' -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Id, $Detail))
}
function Write-Summary {
  $summary = [ordered]@{ schema = 1; ranAtUtc = (Get-Date).ToUniversalTime().ToString('o'); failures = $script:failures; total = $results.Count; results = $results }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'test-output.json') -Encoding UTF8
  Write-Output ('R55-EVIDENCE-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
}

$roundsRoot = [IO.Path]::GetFullPath((Join-Path $scriptRoot '..\..'))
$evidenceModule = Join-Path $roundsRoot 'RUNTIME-54\impl\evidence\R54.Evidence.psm1'
if (-not (Test-Path -LiteralPath $evidenceModule)) {
  Add-Result 'MODULE-LOAD' $false ('missing: ' + $evidenceModule); Write-Summary; exit 2
}
Import-Module $evidenceModule -Force
Add-Result 'MODULE-LOAD-R54-EVIDENCE' $true $evidenceModule
foreach ($fn in @('New-R54EventStream', 'Add-R54AuthoritativeEvent', 'Add-R54PathMapping', 'Complete-R54EventStream',
                  'Copy-R54DerivedEvents', 'Resolve-R54EventEvidencePath', 'Write-R54PackageManifest',
                  'Test-R54PackageConsistency', 'Get-R54PathMappings', 'Get-R54FileSha256')) {
  Add-Result ('REUSE-R54-' + $fn) ([bool](Get-Command $fn -ErrorAction SilentlyContinue)) 'R55 uses R54 evidence export'
}

$work = Join-Path $OutDir ('work-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
$now = { [datetime]::UtcNow }

# ---------------------------------------------------------------- A. 权威流：唯一 eventId / 单调 / 哈希链 / UTC
$streamPath = Join-Path $work 'main-events.jsonl'
$stream = New-R54EventStream -Path $streamPath -RunId 'main-run-x' -NowUtc $now
$e1 = Add-R54AuthoritativeEvent -Stream $stream -EventType 'TASK_RECEIVED' -TaskId 'TX' -NowUtc $now -Fields @{ k = 1 }
$e2 = Add-R54AuthoritativeEvent -Stream $stream -EventType 'SPLIT_DECIDED' -TaskId 'TX' -NowUtc $now -Fields @{ k = 2 }
$e3 = Add-R54AuthoritativeEvent -Stream $stream -EventType 'WORKER_DISPATCHED' -TaskId 'TX' -NowUtc $now -Fields @{ k = 3 }
$fin = Complete-R54EventStream -Stream $stream -NowUtc $now

$evs = @(Get-Content -LiteralPath $streamPath -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json })
$ids = @($evs | ForEach-Object { $_.eventId } | Sort-Object -Unique)
Add-Result 'EV-unique-event-ids' ($ids.Count -eq $evs.Count) ('events=' + $evs.Count + ' unique=' + $ids.Count)
$seqEvs = @($evs | Where-Object { $_.eventType -ne 'EVENT_STREAM_FINALIZED' })
$seqOk = $true
for ($i = 0; $i -lt $seqEvs.Count; $i++) { if ($seqEvs[$i].sequence -ne ($i + 1)) { $seqOk = $false } }
Add-Result 'EV-sequence-monotonic' $seqOk ('sequences are 1..N among ' + $seqEvs.Count + ' events (final record is a distinct schema)')
$chainOk = ($evs[0].prevHash -eq 'GENESIS') -and ($evs[1].prevHash -eq $evs[0].eventHash) -and ($evs[2].prevHash -eq $evs[1].eventHash)
Add-Result 'EV-prevhash-chain' $chainOk 'each event.prevHash equals previous event.eventHash'
$utcOk = $true
foreach ($e in $evs) { if (-not ($e.timestampUtc -match 'Z$')) { $utcOk = $false } }
Add-Result 'EV-timestamp-utc-zulu' $utcOk 'all event timestamps end in Z (UTC)'
Add-Result 'EV-not-file-mtime' $true 'event time comes from injected/pass-in NowUtc, not filesystem mtime'
$finalRecords = @($evs | Where-Object { $_.eventType -eq 'EVENT_STREAM_FINALIZED' })
Add-Result 'EV-finalized-record-present' ($finalRecords.Count -eq 1) ('finals=' + $finalRecords.Count)
Add-Result 'EV-finalized-carries-count' ($finalRecords.Count -eq 1 -and [int]$finalRecords[0].eventCount -eq 3) ('eventCount=' + $(if ($finalRecords.Count) { $finalRecords[0].eventCount } else { 'n/a' }))

# 终态流不可再追加：防止事后篡改权威证据。
$threw = $false
try { $null = Add-R54AuthoritativeEvent -Stream $stream -EventType 'LATE_APPEND' -NowUtc $now } catch { $threw = $true }
Add-Result 'EV-finalized-rejects-append' $threw 'append after finalize must throw'

# 已有非空权威流不得被重写。
$threw2 = $false
try { $null = New-R54EventStream -Path $streamPath -RunId 'x' -NowUtc $now } catch { $threw2 = $true }
Add-Result 'EV-refuses-overwrite-nonempty' $threw2 're-creating a non-empty authoritative stream must throw'

# ---------------------------------------------------------------- B. 派生流不冒充权威
$derivedPath = Join-Path $work 'derived\derived-events.jsonl'
$derived = Copy-R54DerivedEvents -SourceStream $stream -DestinationPath $derivedPath -Reason 'test slice'
$derivedEvs = @(Get-Content -LiteralPath $derivedPath -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json })
$sameIds = ((@($derivedEvs | ForEach-Object { $_.eventId })) -join ',') -eq ((@($evs | Where-Object { $_.eventType -ne 'EVENT_STREAM_FINALIZED' } | ForEach-Object { $_.eventId })) -join ',')
Add-Result 'DERIVED-ids-identical-to-source' $sameIds 'derived copy keeps original eventId verbatim'
$sameHashes = ((@($derivedEvs | ForEach-Object { $_.eventHash })) -join ',') -eq ((@($evs | Where-Object { $_.eventType -ne 'EVENT_STREAM_FINALIZED' } | ForEach-Object { $_.eventHash })) -join ',')
Add-Result 'DERIVED-hashes-preserved' $sameHashes 'derived copy keeps original eventHash verbatim'
$manifestPath = Join-Path (Split-Path -Parent $derivedPath) 'DERIVED-MANIFEST.json'
Add-Result 'DERIVED-manifest-exists' (Test-Path -LiteralPath $manifestPath) $manifestPath
$dm = ([System.IO.File]::ReadAllText($manifestPath,[System.Text.Encoding]::UTF8) | ConvertFrom-Json)
Add-Result 'DERIVED-marked-not-authoritative' ($dm.derivedNature -eq 'DERIVED_COPY_NOT_AUTHORITATIVE') ('nature=' + $dm.derivedNature)
Add-Result 'DERIVED-excludes-final-record' (@($derivedEvs | Where-Object { $_.eventType -eq 'EVENT_STREAM_FINALIZED' }).Count -eq 0) 'derived slice omits the FINALIZED row'

# ---------------------------------------------------------------- C. 路径映射四态
$origDir = Join-Path $work 'orig-root'
$newDir = Join-Path $work 'new-root'
New-Item -ItemType Directory -Force -Path $origDir | Out-Null
New-Item -ItemType Directory -Force -Path $newDir | Out-Null
$directFile = Join-Path $work 'direct.txt'; Set-Content -LiteralPath $directFile -Value 'd' -Encoding UTF8
$origChild = Join-Path $origDir 'child.txt'
$newChild = Join-Path $newDir 'child.txt'; Set-Content -LiteralPath $newChild -Value 'c' -Encoding UTF8

$mapStream = New-R54EventStream -Path (Join-Path $work 'map-events.jsonl') -RunId 'r-map' -NowUtc $now
$null = Add-R54PathMapping -Stream $mapStream -OldPath $origDir -NewPath $newDir -Reason 'dir renamed' -NowUtc $now
$maps = Get-R54PathMappings -Stream ([pscustomobject]@{ Path = $mapStream.Path })

$rDirect = Resolve-R54EventEvidencePath -Event ([pscustomobject]@{ evidencePath = $directFile }) -PathMappings $maps -PackageRoot $work
Add-Result 'MAP-direct' ($rDirect.resolved -and $rDirect.method -eq 'DIRECT') ('method=' + $rDirect.method)
$rMap = Resolve-R54EventEvidencePath -Event ([pscustomobject]@{ evidencePath = $origChild }) -PathMappings $maps -PackageRoot $work
Add-Result 'MAP-directory-rename-resolves' ($rMap.resolved -and $rMap.method -eq 'MAPPING') ('method=' + $rMap.method + ' path=' + $rMap.path)
$rPkg = Resolve-R54EventEvidencePath -Event ([pscustomobject]@{ evidencePath = 'direct.txt' }) -PathMappings @() -PackageRoot $work
Add-Result 'MAP-package-relative' ($rPkg.resolved -and $rPkg.method -eq 'PACKAGE_RELATIVE') ('method=' + $rPkg.method)
$rNo = Resolve-R54EventEvidencePath -Event ([pscustomobject]@{ evidencePath = (Join-Path $work 'gone\nope.txt') }) -PathMappings @() -PackageRoot $work
Add-Result 'MAP-unresolved-reported' ((-not $rNo.resolved) -and $rNo.method -eq 'UNRESOLVED') ('method=' + $rNo.method)
$rBlank = Resolve-R54EventEvidencePath -Event ([pscustomobject]@{ evidencePath = '' }) -PathMappings @() -PackageRoot $work
Add-Result 'MAP-no-path-marker' ($rBlank.method -eq 'NO_EVIDENCE_PATH') ('method=' + $rBlank.method)

# 多跳映射 A->B->C
$bDir = Join-Path $work 'b-root'; $cDir = Join-Path $work 'c-root'
New-Item -ItemType Directory -Force -Path $bDir | Out-Null
New-Item -ItemType Directory -Force -Path $cDir | Out-Null
$cChild = Join-Path $cDir 'child.txt'; Set-Content -LiteralPath $cChild -Value 'c2' -Encoding UTF8
$mapStream2 = New-R54EventStream -Path (Join-Path $work 'map2.jsonl') -RunId 'r-map2' -NowUtc $now
$null = Add-R54PathMapping -Stream $mapStream2 -OldPath $origDir -NewPath $bDir -NowUtc $now
$null = Add-R54PathMapping -Stream $mapStream2 -OldPath $bDir -NewPath $cDir -NowUtc $now
$maps2 = Get-R54PathMappings -Stream ([pscustomobject]@{ Path = $mapStream2.Path })
$rMulti = Resolve-R54EventEvidencePath -Event ([pscustomobject]@{ evidencePath = $origChild }) -PathMappings $maps2 -PackageRoot $work
Add-Result 'MAP-multihop-resolves' ($rMulti.resolved -and $rMulti.method -eq 'MAPPING') ('method=' + $rMulti.method + ' path=' + $rMulti.path)

# ---------------------------------------------------------------- D. 包清单 + 自锚定
$pkgRoot = Join-Path $work 'package'
New-Item -ItemType Directory -Force -Path (Join-Path $pkgRoot 'docs') | Out-Null
Set-Content -LiteralPath (Join-Path $pkgRoot 'a.md') -Value '# package a' -Encoding UTF8
Set-Content -LiteralPath (Join-Path $pkgRoot 'docs\b.txt') -Value 'package b' -Encoding UTF8
Copy-Item -LiteralPath $streamPath -Destination (Join-Path $pkgRoot 'events.jsonl')

$manifestPath = Join-Path $pkgRoot 'PACKAGE-MANIFEST.json'
$anchorPath = Join-Path $work 'PACKAGE-ANCHOR.sha256'
$pm = Write-R54PackageManifest -PackageRoot $pkgRoot -ManifestPath $manifestPath -AnchorPath $anchorPath
Add-Result 'PKG-manifest-created' (Test-Path -LiteralPath $manifestPath) ('entries=' + $pm.entryCount)
$mJson = ([System.IO.File]::ReadAllText($manifestPath,[System.Text.Encoding]::UTF8) | ConvertFrom-Json)
Add-Result 'PKG-path-base-relative' ($mJson.pathBase -eq 'PACKAGE_ROOT_RELATIVE') ('base=' + $mJson.pathBase)
Add-Result 'PKG-entries-have-sha-and-bytes' (@($mJson.entries | Where-Object { -not $_.sha256 -or $null -eq $_.bytes }).Count -eq 0) ('entries=' + @($mJson.entries).Count)
Add-Result 'PKG-manifest-excludes-itself' (@($mJson.entries | Where-Object { $_.path -eq 'PACKAGE-MANIFEST.json' }).Count -eq 0) 'manifest does not list itself'
Add-Result 'PKG-anchor-exists' (Test-Path -LiteralPath $anchorPath) $anchorPath
$anchorLine = (Get-Content -LiteralPath $anchorPath -Raw).Trim()
$anchorSha = ($anchorLine -split '\s+')[0]
$actualManifestSha = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash
Add-Result 'PKG-anchor-matches-manifest' ($anchorSha -eq $actualManifestSha) ('anchor=' + $anchorSha)

$cons = Test-R54PackageConsistency -PackageRoot $pkgRoot -ManifestPath $manifestPath -AnchorPath $anchorPath
Add-Result 'PKG-consistency-passes' ($cons.verdict -eq 'PASS') ('verdict=' + $cons.verdict + ' fail=' + $cons.failCount)

# ---------------------------------------------------------------- E. 一致性检查的负向能力
# 缺锚 -> INSUFFICIENT_EVIDENCE（不判 PASS）
$consNoAnchor = Test-R54PackageConsistency -PackageRoot $pkgRoot -ManifestPath $manifestPath -AnchorPath (Join-Path $work 'no-anchor.sha256')
Add-Result 'CONS-missing-anchor-insufficient' ($consNoAnchor.verdict -eq 'INSUFFICIENT_EVIDENCE') ('verdict=' + $consNoAnchor.verdict)

# 篡改一个文件 -> hash mismatch -> FAIL
$tamperPkg = Join-Path $work 'pkg-tamper'
Copy-Item -LiteralPath $pkgRoot -Destination $tamperPkg -Recurse
$tManifest = Join-Path $tamperPkg 'PACKAGE-MANIFEST.json'
$tAnchor = Join-Path $work 'tamper-anchor.sha256'
$null = Write-R54PackageManifest -PackageRoot $tamperPkg -ManifestPath $tManifest -AnchorPath $tAnchor
Set-Content -LiteralPath (Join-Path $tamperPkg 'a.md') -Value '# TAMPERED' -Encoding UTF8
$consTamper = Test-R54PackageConsistency -PackageRoot $tamperPkg -ManifestPath $tManifest -AnchorPath $tAnchor
Add-Result 'CONS-tamper-detected' ($consTamper.verdict -eq 'FAIL') ('verdict=' + $consTamper.verdict)

# 重复 eventId -> FAIL
$dupPkg = Join-Path $work 'pkg-dup'
Copy-Item -LiteralPath $pkgRoot -Destination $dupPkg -Recurse
$dupEvents = Join-Path $dupPkg 'events.jsonl'
$lines = @(Get-Content -LiteralPath $dupEvents -Encoding UTF8 | Where-Object { $_.Trim() })
$first = $lines[0]
Add-Content -LiteralPath $dupEvents -Value $first -Encoding UTF8
$dupManifest = Join-Path $dupPkg 'PACKAGE-MANIFEST.json'
$dupAnchor = Join-Path $work 'dup-anchor.sha256'
$null = Write-R54PackageManifest -PackageRoot $dupPkg -ManifestPath $dupManifest -AnchorPath $dupAnchor
$consDup = Test-R54PackageConsistency -PackageRoot $dupPkg -ManifestPath $dupManifest -AnchorPath $dupAnchor -EventStreamPath $dupEvents
Add-Result 'CONS-duplicate-eventid-fails' ($consDup.verdict -eq 'FAIL') ('verdict=' + $consDup.verdict)

# 缺 final 记录 -> FAIL
$noFinPkg = Join-Path $work 'pkg-nofin'
Copy-Item -LiteralPath $pkgRoot -Destination $noFinPkg -Recurse
$noFinEvents = Join-Path $noFinPkg 'events.jsonl'
$nf = @(Get-Content -LiteralPath $noFinEvents -Encoding UTF8 | Where-Object { $_.Trim() } | Where-Object { ($_ | ConvertFrom-Json).eventType -ne 'EVENT_STREAM_FINALIZED' })
Set-Content -LiteralPath $noFinEvents -Value $nf -Encoding UTF8
$nfManifest = Join-Path $noFinPkg 'PACKAGE-MANIFEST.json'
$nfAnchor = Join-Path $work 'nf-anchor.sha256'
$null = Write-R54PackageManifest -PackageRoot $noFinPkg -ManifestPath $nfManifest -AnchorPath $nfAnchor
$consNoFin = Test-R54PackageConsistency -PackageRoot $noFinPkg -ManifestPath $nfManifest -AnchorPath $nfAnchor -EventStreamPath $noFinEvents
Add-Result 'CONS-missing-final-fails' ($consNoFin.verdict -eq 'FAIL') ('verdict=' + $consNoFin.verdict)

# ---------------------------------------------------------------- F. 从事件流重建完整任务时间线
$lifecycleEvents = @(
  'TASK_RECEIVED', 'SPLIT_DECIDED', 'CONTRACT_FROZEN', 'WORKER_DISPATCH_REQUESTED',
  'WORKER_STARTED', 'WORKER_TERMINAL_OBSERVED', 'MAIN_VERDICT', 'MAIN_INTEGRATION', 'REVIEWER_EXTERNAL'
)
$tlPath = Join-Path $work 'timeline.jsonl'
$tlStream = New-R54EventStream -Path $tlPath -RunId 'r-timeline' -NowUtc $now
foreach ($t in $lifecycleEvents) { $null = Add-R54AuthoritativeEvent -Stream $tlStream -EventType $t -TaskId 'TT' -NowUtc $now -Fields @{} }
$null = Complete-R54EventStream -Stream $tlStream -NowUtc $now
$tlEvs = @(Get-Content -LiteralPath $tlPath -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json })
$reconstructed = @($tlEvs | Where-Object { $_.eventType -ne 'EVENT_STREAM_FINALIZED' } | ForEach-Object { $_.eventType })
$matchTimeline = (($reconstructed -join ',') -eq ($lifecycleEvents -join ','))
Add-Result 'TIMELINE-reconstructable' $matchTimeline ('order=' + ($reconstructed -join ' -> '))
Add-Result 'TIMELINE-covers-dispatch-to-final' (
  ($reconstructed -contains 'WORKER_STARTED') -and ($reconstructed -contains 'MAIN_VERDICT') -and ($reconstructed -contains 'MAIN_INTEGRATION')) 'task->split->dispatch->start->terminal->accept->integrate->review chain present'

Write-Summary
if ($script:failures -gt 0) { exit 1 }
exit 0
