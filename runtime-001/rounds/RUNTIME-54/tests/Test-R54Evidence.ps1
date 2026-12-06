#requires -Version 5.1
<#
  RUNTIME-54 事件流与证据归档测试（TASK-04 / RC-10）。

  覆盖：唯一 eventId、哈希链、路径映射（含目录改名）、最终写入记录、
  权威/派生分离、mtime 不冒充事件时间、包根相对路径、外部依赖哈希、
  清单自锚定、缺失文件/错误哈希必失败。
#>
[CmdletBinding()]
param(
  [string]$ModulePath,
  [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ModulePath) { $ModulePath = Join-Path $scriptRoot '..\impl\evidence\R54.Evidence.psm1' }
if (-not $OutDir) { $OutDir = Join-Path $scriptRoot '..\evidence\rc-evidence' }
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
  $summary = [ordered]@{
    schema   = 1
    ranAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    module   = $ModulePath
    failures = $script:failures
    results  = $results
  }
  $summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $OutDir 'test-output.json') -Encoding UTF8
}

function Read-Ev { param([string]$Path)
  $o = New-Object System.Collections.ArrayList
  if (-not (Test-Path -LiteralPath $Path)) { return , $o }
  foreach ($l in [System.IO.File]::ReadLines($Path)) { if ($l.Trim()) { try { $null = $o.Add(($l | ConvertFrom-Json)) } catch { } } }
  return , $o
}

if (-not (Test-Path -LiteralPath $ModulePath)) {
  Add-Result 'MODULE-LOAD' $false ('module missing: ' + $ModulePath)
  Write-Summary
  Write-Output ('R54-EVIDENCE-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
  exit 2
}
Import-Module $ModulePath -Force
Add-Result 'MODULE-LOAD' $true 'module imported'
foreach ($fn in @('New-R54EventStream','Add-R54AuthoritativeEvent','Add-R54PathMapping','Complete-R54EventStream','Copy-R54DerivedEvents','Resolve-R54EventEvidencePath','Write-R54PackageManifest','Test-R54PackageConsistency')) {
  Add-Result ('EXPORT-' + $fn) ([bool](Get-Command $fn -ErrorAction SilentlyContinue)) 'function exported'
}

$rig = Join-Path $OutDir 'rig'
if (Test-Path -LiteralPath $rig) { Remove-Item -LiteralPath $rig -Recurse -Force }
New-Item -ItemType Directory -Force -Path $rig | Out-Null
$t0 = [datetime]'2026-12-06T12:00:00Z'
# 事件里引用的证据文件必须真实存在，否则「全部可解析」无从谈起。
Set-Content -LiteralPath (Join-Path $rig 'input.txt') -Value 'task input' -Encoding UTF8

# ---------------------------------------------------------------- 权威流：唯一 ID / 哈希链 / 单调序号
$streamPath = Join-Path $rig 'events.jsonl'
$stream = New-R54EventStream -Path $streamPath -RunId 'run-rc10' -NowUtc $t0
$e1 = Add-R54AuthoritativeEvent -Stream $stream -EventType 'TASK_STARTED' -Status 'RUNNING' -TaskId 'T-1' -AgentId 'worker-1' -EvidencePath (Join-Path $rig 'input.txt') -NowUtc $t0
$e2 = Add-R54AuthoritativeEvent -Stream $stream -EventType 'TASK_COMPLETED' -Status 'COMPLETE' -TaskId 'T-1' -AgentId 'worker-1' -NowUtc $t0.AddSeconds(5)
$e3 = Add-R54AuthoritativeEvent -Stream $stream -EventType 'MAIN_REVIEWED' -Status 'ACCEPTED' -TaskId 'T-1' -AgentId 'lead' -NowUtc $t0.AddSeconds(9)
Add-Result 'EVENT-unique-ids' (($e1.eventId -ne $e2.eventId) -and ($e2.eventId -ne $e3.eventId)) ('ids=' + $e1.eventId + ',' + $e2.eventId + ',' + $e3.eventId)
Add-Result 'EVENT-sequence-monotonic' ($e1.sequence -eq 1 -and $e2.sequence -eq 2 -and $e3.sequence -eq 3) ('seq=' + $e1.sequence + ',' + $e2.sequence + ',' + $e3.sequence)
Add-Result 'EVENT-hash-chain' ($e1.prevHash -eq 'GENESIS' -and $e2.prevHash -eq $e1.eventHash -and $e3.prevHash -eq $e2.eventHash) 'each prevHash equals previous eventHash'
Add-Result 'EVENT-hash-present' (([bool]$e1.eventHash) -and ([bool]$e2.eventHash) -and ([bool]$e3.eventHash)) ('len=' + $e1.eventHash.Length)
Add-Result 'EVENT-timestamp-is-event-time' ($e1.timestampUtc -like '2026-12-06T12:00:00*') ('timestampUtc=' + $e1.timestampUtc)

# 事件时间不得等于文件 mtime：把 mtime 改到很久以前，事件时间必须不变
$f = Get-Item -LiteralPath $streamPath
$f.LastWriteTimeUtc = [datetime]'2020-01-01T00:00:00Z'
$evsAfterTouch = Read-Ev -Path $streamPath
$e1Re = $evsAfterTouch | Where-Object { $_.eventId -eq $e1.eventId } | Select-Object -First 1
Add-Result 'EVENT-mtime-not-event-time' ($e1Re.timestampUtc -eq $e1.timestampUtc -and $e1Re.timestampUtc -notlike '2020-01-01*') ('event=' + $e1Re.timestampUtc + ' fileMtime=2020-01-01')

# ---------------------------------------------------------------- 路径映射：目录改名后旧路径可解析
$oldDir = Join-Path $rig 'old-name'
New-Item -ItemType Directory -Force -Path $oldDir | Out-Null
$oldEvidence = Join-Path $oldDir 'proof.txt'
Set-Content -LiteralPath $oldEvidence -Value 'proof' -Encoding UTF8
$e4 = Add-R54AuthoritativeEvent -Stream $stream -EventType 'EVIDENCE_CAPTURED' -Status 'OBSERVED' -EvidencePath $oldEvidence -NowUtc $t0.AddSeconds(20)
$resBefore = Resolve-R54EventEvidencePath -Event $e4 -PathMappings @() -PackageRoot $rig
Add-Result 'PATH-direct-resolves' ($resBefore.resolved -and $resBefore.method -eq 'DIRECT') ('method=' + $resBefore.method)

$newDir = Join-Path $rig 'new-name'
Rename-Item -LiteralPath $oldDir -NewName 'new-name'
$null = Add-R54PathMapping -Stream $stream -OldPath $oldDir -NewPath $newDir -Reason 'directory renamed during packaging' -NowUtc $t0.AddSeconds(25)
$maps = Get-R54PathMappings -Stream $stream
$resAfter = Resolve-R54EventEvidencePath -Event $e4 -PathMappings $maps -PackageRoot $rig
Add-Result 'PATH-mapping-resolves-after-rename' ($resAfter.resolved -and $resAfter.method -eq 'MAPPING') ('resolved=' + $resAfter.resolved + ' method=' + $resAfter.method)
Add-Result 'PATH-mapping-event-recorded' (@($maps).Count -eq 1) ('mappings=' + @($maps).Count)

# 全部事件路径在 PG 内可解析
$unresolved = 0
foreach ($e in (Read-Ev -Path $streamPath)) {
  if (-not [string]$e.evidencePath) { continue }
  $r = Resolve-R54EventEvidencePath -Event $e -PathMappings $maps -PackageRoot $rig
  if (-not $r.resolved) { $unresolved++ }
}
Add-Result 'PATH-all-resolvable' ($unresolved -eq 0) ('unresolved=' + $unresolved)

# 多跳映射：A->B 后 B->C 仍可解析
$b2 = Join-Path $rig 'third-name'
Rename-Item -LiteralPath $newDir -NewName 'third-name'
$null = Add-R54PathMapping -Stream $stream -OldPath $newDir -NewPath $b2 -Reason 'renamed twice' -NowUtc $t0.AddSeconds(30)
$maps2 = Get-R54PathMappings -Stream $stream
$resHop = Resolve-R54EventEvidencePath -Event $e4 -PathMappings $maps2 -PackageRoot $rig
Add-Result 'PATH-multi-hop' ($resHop.resolved -and $resHop.method -eq 'MAPPING') ('method=' + $resHop.method + ' path=' + (Split-Path -Leaf $resHop.path))

# 未知路径必须判未解析，不能默默通过（单独一条流，避免污染权威流的「全部可解析」断言）
$ghostStreamPath = Join-Path $rig 'ghost-events.jsonl'
$gs = New-R54EventStream -Path $ghostStreamPath -RunId 'run-ghost' -NowUtc $t0
$ghost = Add-R54AuthoritativeEvent -Stream $gs -EventType 'GHOST' -EvidencePath (Join-Path $rig 'never-existed.txt') -NowUtc $t0.AddSeconds(31)
$resGhost = Resolve-R54EventEvidencePath -Event $ghost -PathMappings @() -PackageRoot $rig
Add-Result 'PATH-unknown-unresolved' (-not $resGhost.resolved) ('resolved=' + $resGhost.resolved + ' method=' + $resGhost.method)

# ---------------------------------------------------------------- 最终写入记录 + 之后拒绝追加
$fin = Complete-R54EventStream -Stream $stream -NowUtc $t0.AddSeconds(40)
Add-Result 'FINAL-record-written' ([bool]$fin.eventCount -and [bool]$fin.lastEventHash) ('eventCount=' + $fin.eventCount + ' lastHash=' + $fin.lastEventHash.Substring(0, 8))
$appendAfterFinal = $false
try { $null = Add-R54AuthoritativeEvent -Stream $stream -EventType 'AFTER_FINAL' -NowUtc $t0.AddSeconds(41) } catch { $appendAfterFinal = $true }
Add-Result 'FINAL-append-rejected' $appendAfterFinal 'append after finalize must throw'
$evsFinal = Read-Ev -Path $streamPath
Add-Result 'FINAL-single-final-record' (@($evsFinal | Where-Object { $_.eventType -eq 'EVENT_STREAM_FINALIZED' }).Count -eq 1) ('final records=' + @($evsFinal | Where-Object { $_.eventType -eq 'EVENT_STREAM_FINALIZED' }).Count)

# 权威流不得被重写
$recreate = $false
try { $null = New-R54EventStream -Path $streamPath -RunId 'run-other' -NowUtc $t0 } catch { $recreate = $true }
Add-Result 'STREAM-no-overwrite' $recreate 're-creating a non-empty authoritative stream must throw'

# ---------------------------------------------------------------- 派生流：保留 eventId/hash，不冒充独立事件
$derivedPath = Join-Path $rig 'derived\events-slice.jsonl'
$derived = Copy-R54DerivedEvents -SourceStream $stream -DestinationPath $derivedPath -Reason 'excerpt for report'
$dEvs = Read-Ev -Path $derivedPath
Add-Result 'DERIVED-manifest-written' (Test-Path -LiteralPath $derived.manifestPath) $derived.manifestPath
$dm = Get-Content -LiteralPath $derived.manifestPath -Raw | ConvertFrom-Json
Add-Result 'DERIVED-nature-declared' ($dm.derivedNature -eq 'DERIVED_COPY_NOT_AUTHORITATIVE') ('derivedNature=' + $dm.derivedNature)
Add-Result 'DERIVED-source-hash-recorded' ([bool]$dm.sourceSha256 -and $dm.sourceSha256.Length -eq 64) ('sourceSha256=' + $dm.sourceSha256)
$idsMatch = $true
foreach ($d in $dEvs) {
  $orig = $evsFinal | Where-Object { $_.eventId -eq $d.eventId } | Select-Object -First 1
  if (-not $orig -or $orig.eventHash -ne $d.eventHash) { $idsMatch = $false }
}
Add-Result 'DERIVED-ids-and-hashes-preserved' $idsMatch 'all derived events keep original eventId and eventHash'
Add-Result 'DERIVED-excludes-final-record' (@($dEvs | Where-Object { $_.eventType -eq 'EVENT_STREAM_FINALIZED' }).Count -eq 0) 'derived slice excludes the finalize record'
Add-Result 'DERIVED-no-new-ids' (@($dEvs).Count -eq $derived.copiedEventCount) ('copied=' + $derived.copiedEventCount)

# ---------------------------------------------------------------- 包清单：包根相对路径 + 自锚定 + 外部依赖
$pkg = Join-Path $rig 'package'
New-Item -ItemType Directory -Force -Path (Join-Path $pkg 'docs') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $pkg 'impl') | Out-Null
Set-Content -LiteralPath (Join-Path $pkg 'docs\report.md') -Value '# report' -Encoding UTF8
Set-Content -LiteralPath (Join-Path $pkg 'impl\run.ps1') -Value 'Write-Output ok' -Encoding UTF8
Set-Content -LiteralPath (Join-Path $pkg 'impl\notes.txt') -Value 'static only' -Encoding UTF8
Copy-Item -LiteralPath $streamPath -Destination (Join-Path $pkg 'events.jsonl')
$extFile = Join-Path $rig 'external-dependency.bin'
Set-Content -LiteralPath $extFile -Value 'external payload' -Encoding UTF8

$manifestPath = Join-Path $pkg 'PACKAGE-MANIFEST.txt'
$anchorPath = Join-Path $rig 'package-anchor.sha256'
$man = Write-R54PackageManifest -PackageRoot $pkg -ManifestPath $manifestPath -AnchorPath $anchorPath `
  -ExternalDependencies @($extFile + '|copied from build host') -StaticReviewOnly @('impl/notes.txt')
Add-Result 'MANIFEST-written' (Test-Path -LiteralPath $manifestPath) ('entries=' + $man.entryCount)
Add-Result 'MANIFEST-anchor-outside-package' (-not $man.anchorPath.StartsWith($pkg)) ('anchor=' + $man.anchorPath)
$mf = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
Add-Result 'MANIFEST-root-relative-paths' (@($mf.entries | Where-Object { $_.path -match '^[A-Za-z]:' -or $_.path.StartsWith('\') }).Count -eq 0) ('paths=' + ((@($mf.entries) | ForEach-Object { $_.path }) -join ';'))
Add-Result 'MANIFEST-excludes-itself' (@($mf.entries | Where-Object { $_.path -eq 'PACKAGE-MANIFEST.txt' }).Count -eq 0) 'manifest must not list itself'
Add-Result 'MANIFEST-static-review-only-marked' (@($mf.entries | Where-Object { $_.path -eq 'impl/notes.txt' -and $_.mode -eq 'STATIC_REVIEW_ONLY' }).Count -eq 1) 'non-runnable script marked STATIC_REVIEW_ONLY'
Add-Result 'MANIFEST-external-recorded' (@($mf.externalDeps).Count -eq 1 -and $mf.externalDeps[0].acquisition) ('external=' + @($mf.externalDeps).Count)

$test = Test-R54PackageConsistency -PackageRoot $pkg -ManifestPath $manifestPath -AnchorPath $anchorPath `
  -RequiredFiles @('docs/report.md','events.jsonl') -EventStreamPath (Join-Path $pkg 'events.jsonl')
Add-Result 'CONSISTENCY-clean-package-passes' ($test.verdict -eq 'PASS') ('verdict=' + $test.verdict + ' pass=' + $test.passCount + ' fail=' + $test.failCount + ' insuff=' + $test.insufficientCount)
if ($test.verdict -ne 'PASS') {
  foreach ($c in @($test.checks | Where-Object { $_.state -ne 'PASS' })) { Write-Output ('   nonpass: ' + $c.check + ' [' + $c.state + '] ' + $c.detail) }
}

# 缺失文件必失败
$removed = Join-Path $pkg 'impl\run.ps1'
Rename-Item -LiteralPath $removed -NewName 'run.ps1.bak'
$t2 = Test-R54PackageConsistency -PackageRoot $pkg -ManifestPath $manifestPath -AnchorPath $anchorPath -RequiredFiles @('docs/report.md')
Add-Result 'CONSISTENCY-missing-file-fails' ($t2.verdict -eq 'FAIL') ('verdict=' + $t2.verdict)
Rename-Item -LiteralPath ($removed + '.bak') -NewName 'run.ps1'

# 哈希不一致必失败（篡改内容但保留原哈希）
$victim = Join-Path $pkg 'docs\report.md'
Set-Content -LiteralPath $victim -Value '# report TAMPERED' -Encoding UTF8
$t3 = Test-R54PackageConsistency -PackageRoot $pkg -ManifestPath $manifestPath -AnchorPath $anchorPath
Add-Result 'CONSISTENCY-tampered-hash-fails' ($t3.verdict -eq 'FAIL') ('verdict=' + $t3.verdict)
Set-Content -LiteralPath $victim -Value '# report' -Encoding UTF8

# 未列出文件必失败
Set-Content -LiteralPath (Join-Path $pkg 'docs\sneaky.md') -Value 'unlisted' -Encoding UTF8
$t4 = Test-R54PackageConsistency -PackageRoot $pkg -ManifestPath $manifestPath -AnchorPath $anchorPath
Add-Result 'CONSISTENCY-unlisted-file-fails' ($t4.verdict -eq 'FAIL') ('verdict=' + $t4.verdict)
Remove-Item -LiteralPath (Join-Path $pkg 'docs\sneaky.md') -Force

# 锚缺失 -> 至少 INSUFFICIENT_EVIDENCE（不能 PASS）
$noAnchor = Join-Path $rig 'no-such-anchor.sha256'
$t5 = Test-R54PackageConsistency -PackageRoot $pkg -ManifestPath $manifestPath -AnchorPath $noAnchor
$anchorCheck = @($t5.checks | Where-Object { $_.check -eq 'manifest.selfAnchored' })[0]
Add-Result 'CONSISTENCY-missing-anchor-insufficient' ($anchorCheck.state -eq 'INSUFFICIENT_EVIDENCE' -and $t5.verdict -ne 'PASS') ('state=' + $anchorCheck.state + ' verdict=' + $t5.verdict)

# 外部依赖哈希失配必失败
Set-Content -LiteralPath $extFile -Value 'external payload CHANGED' -Encoding UTF8
$t6 = Test-R54PackageConsistency -PackageRoot $pkg -ManifestPath $manifestPath -AnchorPath $anchorPath
$extCheck = @($t6.checks | Where-Object { $_.check -eq 'external.resolvableAndHashed' })[0]
Add-Result 'CONSISTENCY-external-hash-fails' ($extCheck.state -eq 'FAIL') ('state=' + $extCheck.state + ' detail=' + $extCheck.detail)

# 重复 eventId 必失败
$dupStream = Join-Path $pkg 'dup-events.jsonl'
$lines = [System.IO.File]::ReadAllLines($streamPath)
$first = $lines[0] | ConvertFrom-Json
$dup = ($first | ConvertTo-Json -Depth 12 -Compress)
Set-Content -LiteralPath $dupStream -Value ($lines + $dup) -Encoding UTF8
$t7 = Test-R54PackageConsistency -PackageRoot $pkg -ManifestPath $manifestPath -AnchorPath $anchorPath -EventStreamPath $dupStream
$dupCheck = @($t7.checks | Where-Object { $_.check -eq 'events.uniqueEventIds' })[0]
Add-Result 'CONSISTENCY-duplicate-event-id-fails' ($dupCheck.state -eq 'FAIL') ('state=' + $dupCheck.state + ' detail=' + $dupCheck.detail)

# 缺最终写入记录的流必失败
$noFinPath = Join-Path $pkg 'nofinal-events.jsonl'
Set-Content -LiteralPath $noFinPath -Value ($lines | Where-Object { $_ -notlike '*EVENT_STREAM_FINALIZED*' }) -Encoding UTF8
$t8 = Test-R54PackageConsistency -PackageRoot $pkg -ManifestPath $manifestPath -AnchorPath $anchorPath -EventStreamPath $noFinPath
$finCheck = @($t8.checks | Where-Object { $_.check -eq 'events.finalRecordPresent' })[0]
Add-Result 'CONSISTENCY-missing-final-fails' ($finCheck.state -eq 'FAIL') ('state=' + $finCheck.state)

Write-Summary
Write-Output ('R54-EVIDENCE-SUMMARY failures=' + $script:failures + ' total=' + $results.Count)
if ($script:failures -gt 0) { exit 1 }
exit 0