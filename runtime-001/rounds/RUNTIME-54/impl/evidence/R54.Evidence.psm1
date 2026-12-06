#requires -Version 5.1
<#
  R54 事件流与证据归档模块（TASK-04 / RC-10）。

  设计要点：
  - 权威流只追加，事件 eventId 唯一、sequence 单调、带 prevHash 哈希链；
  - 事件时间字段是 timestampUtc，绝不使用文件 mtime 冒充事件时间；
  - 目录改名后用 PATH_MAPPING 解析旧路径，而不是改写历史事件；
  - 派生流只保留原 eventId/hash 并写 DERIVED-MANIFEST.json，不把复制切片当独立事件；
  - 包清单以包根相对路径记录 path+sha256+bytes，清单自身的 SHA256 写入包外 AnchorPath。
#>
Set-StrictMode -Version 2.0

$script:R54EventSchema = 'r54.event/1'
$script:R54ManifestSchema = 'r54.manifest/1'

function Get-R54EvNow {
  param($NowUtc)
  if ($NowUtc -is [scriptblock]) { return [datetime](& $NowUtc) }
  return [datetime]$NowUtc
}

function Format-R54Utc {
  # 事件时间统一以 UTC ISO 存盘：本机时区偏移会让同一时刻出现不同字符串，复核时难以比较。
  param($NowUtc)
  return (Get-R54EvNow $NowUtc).ToUniversalTime().ToString('o')
}

function Get-R54FileSha256 {
  param([Parameter(Mandatory)][string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Invoke-R54Sha256Text {
  param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    return ([System.BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '')
  } finally { $sha.Dispose() }
}

function Read-R54EventLines {
  param([Parameter(Mandatory)][string]$Path)
  $out = New-Object System.Collections.ArrayList
  if (-not (Test-Path -LiteralPath $Path)) { return , $out }
  foreach ($line in [System.IO.File]::ReadLines($Path)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    try { $null = $out.Add(($line | ConvertFrom-Json)) } catch { }
  }
  return , $out
}

function New-R54EventStream {
  param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][string]$RunId,
    [string]$DerivedFrom = '',
    [Parameter(Mandatory)]$NowUtc
  )
  $full = [System.IO.Path]::GetFullPath($Path)
  $dir = Split-Path -Parent $full
  if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  # 已有非空权威流不得被重写：重跑必须换路径或先归档，避免历史证据被覆盖。
  if ((Test-Path -LiteralPath $full) -and (Get-Item -LiteralPath $full).Length -gt 0) {
    throw "authoritative event stream already exists and is non-empty: $full"
  }
  $stream = [pscustomobject]@{
    Schema      = $script:R54EventSchema
    Path        = $full
    RunId       = $RunId
    DerivedFrom = $DerivedFrom
    Sequence    = 0
    LastHash    = 'GENESIS'
    Finalized   = $false
    FinalRecord = $null
  }
  Set-Content -LiteralPath $full -Value '' -Encoding UTF8 -NoNewline
  return $stream
}

function Add-R54AuthoritativeEvent {
  param(
    [Parameter(Mandatory)]$Stream,
    [Parameter(Mandatory)][string]$EventType,
    [string]$Status = '',
    [string]$TaskId = '',
    [string]$AgentId = '',
    [string]$EvidencePath = '',
    [string]$Sha256 = '',
    $Fields = $null,
    [Parameter(Mandatory)]$NowUtc
  )
  if ($Stream.Finalized) { throw "event stream finalized, append rejected: $($Stream.Path)" }
  $now = Get-R54EvNow $NowUtc
  $Stream.Sequence = $Stream.Sequence + 1
  $seq = $Stream.Sequence

  $payload = [ordered]@{}
  if ($null -ne $Fields) {
    $props = if ($Fields -is [hashtable]) { $Fields.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Name = $_.Key; Value = $_.Value } } }
             else { $Fields.PSObject.Properties }
    foreach ($p in $props) { $payload[$p.Name] = $p.Value }
  }

  $ev = [ordered]@{
    schema       = $script:R54EventSchema
    eventId      = 'ev-' + [guid]::NewGuid().ToString('N')
    runId        = $Stream.RunId
    sequence     = $seq
    eventType    = $EventType
    status       = $Status
    taskId       = $TaskId
    agentId      = $AgentId
    timestampUtc = Format-R54Utc $NowUtc
    evidencePath = $EvidencePath
    sha256       = $Sha256
    fields       = $payload
    prevHash     = $Stream.LastHash
  }
  # 事件哈希只覆盖「结构化字段」，timestampUtc 参与哈希但绝不来自文件系统时间。
  $hashInput = ($ev | ConvertTo-Json -Depth 12 -Compress)
  $ev['eventHash'] = Invoke-R54Sha256Text -Text $hashInput
  $Stream.LastHash = $ev['eventHash']

  $line = $ev | ConvertTo-Json -Depth 12 -Compress
  Add-Content -LiteralPath $Stream.Path -Value $line -Encoding UTF8
  return ($ev | ConvertTo-Json -Depth 12 | ConvertFrom-Json)
}

function Add-R54PathMapping {
  param(
    [Parameter(Mandatory)]$Stream,
    [Parameter(Mandatory)][string]$OldPath,
    [Parameter(Mandatory)][string]$NewPath,
    [string]$Reason = '',
    [Parameter(Mandatory)]$NowUtc
  )
  return Add-R54AuthoritativeEvent -Stream $Stream -EventType 'PATH_MAPPING' -NowUtc $NowUtc -Fields @{
    oldPath = $OldPath; newPath = $NewPath; reason = $Reason
  }
}

function Complete-R54EventStream {
  param(
    [Parameter(Mandatory)]$Stream,
    [Parameter(Mandatory)]$NowUtc
  )
  if ($Stream.Finalized) { throw "event stream already finalized: $($Stream.Path)" }
  $now = Get-R54EvNow $NowUtc
  $fileSha = Get-R54FileSha256 -Path $Stream.Path
  $rec = [ordered]@{
    schema        = $script:R54EventSchema
    eventId       = 'fin-' + [guid]::NewGuid().ToString('N')
    runId         = $Stream.RunId
    eventType     = 'EVENT_STREAM_FINALIZED'
    timestampUtc  = Format-R54Utc $NowUtc
    eventCount    = $Stream.Sequence
    lastEventHash = $Stream.LastHash
    streamSha256BeforeFinalize = $fileSha
  }
  $line = $rec | ConvertTo-Json -Depth 8 -Compress
  Add-Content -LiteralPath $Stream.Path -Value $line -Encoding UTF8
  $Stream.Finalized = $true
  $Stream.FinalRecord = $rec
  return $rec
}

function Copy-R54DerivedEvents {
  param(
    [Parameter(Mandatory)]$SourceStream,
    [Parameter(Mandatory)][string]$DestinationPath,
    [string]$Reason = ''
  )
  $dest = [System.IO.Path]::GetFullPath($DestinationPath)
  $dir = Split-Path -Parent $dest
  if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $all = Read-R54EventLines -Path $SourceStream.Path
  # 派生文件逐行原样复制：保留原 eventId / eventHash，绝不重新编号、绝不重算哈希。
  $lines = New-Object System.Collections.ArrayList
  foreach ($e in $all) {
    if ($e.eventType -eq 'EVENT_STREAM_FINALIZED') { continue }
    $null = $lines.Add(($e | ConvertTo-Json -Depth 12 -Compress))
  }
  Set-Content -LiteralPath $dest -Value $lines -Encoding UTF8

  $manifest = [ordered]@{
    schema          = $script:R54ManifestSchema
    derivedNature   = 'DERIVED_COPY_NOT_AUTHORITATIVE'
    reason          = $Reason
    sourceStream    = $SourceStream.Path
    sourceSha256    = Get-R54FileSha256 -Path $SourceStream.Path
    derivedPath     = $dest
    derivedSha256   = Get-R54FileSha256 -Path $dest
    copiedEventCount = $lines.Count
    note            = 'eventId/eventHash preserved verbatim; this file is a derived slice, not an independent event source'
  }
  $mp = Join-Path $dir 'DERIVED-MANIFEST.json'
  $manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $mp -Encoding UTF8
  return [pscustomobject]@{
    derivedPath = $dest
    manifestPath = $mp
    copiedEventCount = $lines.Count
    derivedSha256 = $manifest['derivedSha256']
  }
}

function Get-R54PathMappings {
  param([Parameter(Mandatory)]$Stream)
  $maps = New-Object System.Collections.ArrayList
  foreach ($e in (Read-R54EventLines -Path $Stream.Path)) {
    if ($e.eventType -eq 'PATH_MAPPING') {
      $null = $maps.Add([pscustomobject]@{ OldPath = [string]$e.fields.oldPath; NewPath = [string]$e.fields.newPath; Reason = [string]$e.fields.reason })
    }
  }
  return , $maps
}

function Resolve-R54EventEvidencePath {
  <#
    .SYNOPSIS
      解析事件证据路径：原路径有效即用；否则按映射链解析；包根相对路径按包根解析。
    .OUTPUTS
      resolved / path / method / external
  #>
  param(
    [Parameter(Mandatory)]$Event,
    $PathMappings = @(),
    [string]$PackageRoot = ''
  )
  $rawProp = $Event.PSObject.Properties['evidencePath']
  $raw = if ($rawProp) { [string]$rawProp.Value } else { '' }
  if ([string]::IsNullOrWhiteSpace($raw)) {
    return [pscustomobject]@{ resolved = $false; path = ''; method = 'NO_EVIDENCE_PATH'; external = $false }
  }
  if (Test-Path -LiteralPath $raw) {
    return [pscustomobject]@{ resolved = $true; path = [System.IO.Path]::GetFullPath($raw); method = 'DIRECT'; external = $false }
  }
  # 映射链：允许 A->B->C 多跳，且映射既可能是文件也可能是目录前缀（目录改名必须整段替换）。
  $cur = $raw
  $hops = 0
  while ($hops -lt 8) {
    $next = $null
    foreach ($m in @($PathMappings)) {
      if (-not $m) { continue }
      $op = [string]$m.OldPath
      $np = [string]$m.NewPath
      if ([string]::IsNullOrWhiteSpace($op)) { continue }
      if ($cur -eq $op) { $next = $np; break }
      $prefix = $op.TrimEnd('\', '/')
      if ($cur.StartsWith($prefix + '\') -or $cur.StartsWith($prefix + '/')) {
        $suffix = $cur.Substring($prefix.Length).TrimStart('\', '/')
        $next = Join-Path $np $suffix
        break
      }
    }
    if (-not $next) { break }
    $cur = $next
    if (Test-Path -LiteralPath $cur) {
      return [pscustomobject]@{ resolved = $true; path = [System.IO.Path]::GetFullPath($cur); method = 'MAPPING'; external = $false }
    }
    $hops++
  }
  if ($PackageRoot) {
    $rel = $raw -replace '^[\\/]+', ''
    $candidate = Join-Path $PackageRoot $rel
    if (Test-Path -LiteralPath $candidate) {
      return [pscustomobject]@{ resolved = $true; path = [System.IO.Path]::GetFullPath($candidate); method = 'PACKAGE_RELATIVE'; external = $false }
    }
  }
  return [pscustomobject]@{ resolved = $false; path = $cur; method = 'UNRESOLVED'; external = $false }
}

function Write-R54PackageManifest {
  <#
    .SYNOPSIS
      生成以包根为基准的清单；清单自身哈希写入包外 AnchorPath。
  #>
  param(
    [Parameter(Mandatory)][string]$PackageRoot,
    [Parameter(Mandatory)][string]$ManifestPath,
    [string]$AnchorPath = '',
    [string[]]$ExternalDependencies = @(),
    [string[]]$Exclude = @(),
    [string[]]$StaticReviewOnly = @()
  )
  $rootFull = [System.IO.Path]::GetFullPath($PackageRoot)
  if (-not (Test-Path -LiteralPath $rootFull)) { throw "package root missing: $rootFull" }
  $manifestFull = [System.IO.Path]::GetFullPath($ManifestPath)

  $entries = New-Object System.Collections.ArrayList
  $files = Get-ChildItem -LiteralPath $rootFull -Recurse -File | Sort-Object FullName
  foreach ($f in $files) {
    if ($f.FullName -eq $manifestFull) { continue }
    $rel = $f.FullName.Substring($rootFull.Length).TrimStart('\', '/') -replace '\\', '/'
    $skip = $false
    foreach ($ex in $Exclude) {
      if ($rel -like $ex) { $skip = $true; break }
    }
    if ($skip) { continue }
    $sha = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
    $mode = if ($StaticReviewOnly -contains $rel) { 'STATIC_REVIEW_ONLY' } else { 'RUNNABLE' }
    $null = $entries.Add([ordered]@{ path = $rel; sha256 = $sha; bytes = $f.Length; mode = $mode })
  }

  $ext = New-Object System.Collections.ArrayList
  foreach ($e in $ExternalDependencies) {
    if ([string]::IsNullOrWhiteSpace($e)) { continue }
    $parts = $e -split '\|'
    $p = $parts[0]
    $acq = if ($parts.Count -gt 1) { $parts[1] } else { 'unspecified' }
    $sha = Get-R54FileSha256 -Path $p
    $null = $ext.Add([ordered]@{
      path = $p; sha256 = $sha; bytes = $(if (Test-Path -LiteralPath $p) { (Get-Item -LiteralPath $p).Length } else { $null })
      acquisition = $acq; available = [bool](Test-Path -LiteralPath $p)
    })
  }

  $manifest = [ordered]@{
    schema          = $script:R54ManifestSchema
    packageRoot     = $rootFull
    generatedUtc    = [datetime]::UtcNow.ToString('o')
    pathBase        = 'PACKAGE_ROOT_RELATIVE'
    entryCount      = $entries.Count
    entries         = @($entries)
    externalDeps    = @($ext)
    excluded        = @($Exclude)
    note            = 'PACKAGE-MANIFEST lists paths relative to package root; this manifest itself is anchored outside the package.'
  }
  $json = $manifest | ConvertTo-Json -Depth 10
  Set-Content -LiteralPath $manifestFull -Value $json -Encoding UTF8
  $manifestSha = Get-R54FileSha256 -Path $manifestFull

  $anchorPath = if ($AnchorPath) { [System.IO.Path]::GetFullPath($AnchorPath) } else { $manifestFull + '.sha256' }
  $anchorDir = Split-Path -Parent $anchorPath
  if ($anchorDir) { New-Item -ItemType Directory -Force -Path $anchorDir | Out-Null }
  $anchorLine = "$manifestSha  $(Split-Path -Leaf $manifestFull)"
  Set-Content -LiteralPath $anchorPath -Value $anchorLine -Encoding UTF8

  return [pscustomobject]@{
    manifestPath = $manifestFull
    manifestSha256 = $manifestSha
    anchorPath = $anchorPath
    entryCount = $entries.Count
    externalCount = $ext.Count
  }
}

function Test-R54PackageConsistency {
  param(
    [Parameter(Mandatory)][string]$PackageRoot,
    [Parameter(Mandatory)][string]$ManifestPath,
    [string]$AnchorPath = '',
    [hashtable]$ExternalRootMap = @{},
    [string[]]$RequiredFiles = @(),
    [string]$EventStreamPath = ''
  )
  $rootFull = [System.IO.Path]::GetFullPath($PackageRoot)
  $checks = New-Object System.Collections.ArrayList
  $add = {
    param($id, $state, $detail)
    $null = $checks.Add([ordered]@{ check = $id; state = $state; detail = [string]$detail })
  }

  if (-not (Test-Path -LiteralPath $ManifestPath)) {
    & $add 'manifest.exists' 'FAIL' "manifest missing: $ManifestPath"
    return [pscustomobject]@{ checks = @($checks); verdict = 'FAIL'; passCount = 0; failCount = 1; insufficientCount = 0 }
  }
  & $add 'manifest.exists' 'PASS' $ManifestPath

  $manifest = $null
  try { $manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json } catch { $manifest = $null }
  if (-not $manifest) {
    & $add 'manifest.parsable' 'FAIL' 'manifest is not valid json'
    return [pscustomobject]@{ checks = @($checks); verdict = 'FAIL'; passCount = 0; failCount = 2; insufficientCount = 0 }
  }
  & $add 'manifest.parsable' 'PASS' ('entries=' + $manifest.entryCount)
  & $add 'manifest.pathBase' $(if ($manifest.pathBase -eq 'PACKAGE_ROOT_RELATIVE') { 'PASS' } else { 'FAIL' }) ('pathBase=' + $manifest.pathBase)

  # 1) 条目存在 + 哈希一致
  $missing = New-Object System.Collections.ArrayList
  $mismatch = New-Object System.Collections.ArrayList
  $listed = New-Object System.Collections.Generic.HashSet[string]
  foreach ($e in @($manifest.entries)) {
    $full = Join-Path $rootFull ($e.path -replace '/', '\')
    $null = $listed.Add([string]$e.path)
    if (-not (Test-Path -LiteralPath $full)) { $null = $missing.Add($e.path); continue }
    $actual = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash
    if ($actual -ne $e.sha256) { $null = $mismatch.Add($e.path) }
  }
  & $add 'entries.allPresent' $(if ($missing.Count -eq 0) { 'PASS' } else { 'FAIL' }) ('missing=' + $missing.Count + ' ' + (($missing | Select-Object -First 5) -join ','))
  & $add 'entries.hashMatch' $(if ($mismatch.Count -eq 0) { 'PASS' } else { 'FAIL' }) ('mismatch=' + $mismatch.Count + ' ' + (($mismatch | Select-Object -First 5) -join ','))

  # 2) 无漏列：包内每个文件都要出现在清单里（除声明排除与本清单自身）
  $manifestFull = [System.IO.Path]::GetFullPath($ManifestPath)
  $excluded = @($manifest.excluded)
  $unlisted = New-Object System.Collections.ArrayList
  foreach ($f in (Get-ChildItem -LiteralPath $rootFull -Recurse -File)) {
    if ($f.FullName -eq $manifestFull) { continue }
    $rel = $f.FullName.Substring($rootFull.Length).TrimStart('\', '/') -replace '\\', '/'
    $skip = $false
    foreach ($ex in $excluded) { if ($rel -like $ex) { $skip = $true; break } }
    if ($skip) { continue }
    if (-not $listed.Contains($rel)) { $null = $unlisted.Add($rel) }
  }
  & $add 'entries.noUnlistedFiles' $(if ($unlisted.Count -eq 0) { 'PASS' } else { 'FAIL' }) ('unlisted=' + $unlisted.Count + ' ' + (($unlisted | Select-Object -First 5) -join ','))

  # 3) 必需文件在位
  $reqMissing = New-Object System.Collections.ArrayList
  foreach ($r in $RequiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $rootFull ($r -replace '/', '\')))) { $null = $reqMissing.Add($r) }
  }
  & $add 'required.allPresent' $(if ($reqMissing.Count -eq 0) { 'PASS' } else { 'FAIL' }) ('missing=' + (($reqMissing) -join ','))

  # 4) 清单自锚定：包外 anchor 记录的哈希必须等于清单实际哈希
  if ($AnchorPath) {
    if (Test-Path -LiteralPath $AnchorPath) {
      $line = (Get-Content -LiteralPath $AnchorPath -Raw).Trim()
      $anchorSha = ($line -split '\s+')[0]
      $actualSha = (Get-FileHash -LiteralPath $manifestFull -Algorithm SHA256).Hash
      & $add 'manifest.selfAnchored' $(if ($anchorSha -eq $actualSha) { 'PASS' } else { 'FAIL' }) ('anchor=' + $anchorSha + ' actual=' + $actualSha)
    } else {
      & $add 'manifest.selfAnchored' 'INSUFFICIENT_EVIDENCE' "anchor missing: $AnchorPath"
    }
  } else {
    & $add 'manifest.selfAnchored' 'INSUFFICIENT_EVIDENCE' 'no AnchorPath provided'
  }

  # 5) 外部依赖可解析
  $extBad = New-Object System.Collections.ArrayList
  foreach ($d in @($manifest.externalDeps)) {
    $p = [string]$d.path
    if ($ExternalRootMap -and $ExternalRootMap.ContainsKey($p)) { $p = $ExternalRootMap[$p] }
    if (-not (Test-Path -LiteralPath $p)) { $null = $extBad.Add([string]$d.path + ' (missing)'); continue }
    $actual = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
    if ($actual -ne $d.sha256) { $null = $extBad.Add([string]$d.path + ' (hash mismatch)') }
  }
  & $add 'external.resolvableAndHashed' $(if ($extBad.Count -eq 0) { 'PASS' } else { 'FAIL' }) ('bad=' + (($extBad | Select-Object -First 5) -join ','))

  # 6) 事件流：唯一 eventId、路径可解析、最终写入记录存在
  if ($EventStreamPath) {
    if (-not (Test-Path -LiteralPath $EventStreamPath)) {
      & $add 'events.streamExists' 'FAIL' "missing: $EventStreamPath"
    } else {
      & $add 'events.streamExists' 'PASS' $EventStreamPath
      $evs = Read-R54EventLines -Path $EventStreamPath
      $ids = New-Object System.Collections.Generic.HashSet[string]
      $dups = New-Object System.Collections.ArrayList
      foreach ($e in $evs) {
        $id = [string]$e.eventId
        if (-not $ids.Add($id)) { $null = $dups.Add($id) }
      }
      & $add 'events.uniqueEventIds' $(if ($dups.Count -eq 0) { 'PASS' } else { 'FAIL' }) ('total=' + $evs.Count + ' duplicates=' + $dups.Count)

      $finals = @($evs | Where-Object { $_.eventType -eq 'EVENT_STREAM_FINALIZED' })
      & $add 'events.finalRecordPresent' $(if ($finals.Count -eq 1) { 'PASS' } else { 'FAIL' }) ('final records=' + $finals.Count)

      $maps = Get-R54PathMappings -Stream ([pscustomobject]@{ Path = $EventStreamPath })
      $unresolved = New-Object System.Collections.ArrayList
      foreach ($e in $evs) {
        $epProp = $e.PSObject.Properties['evidencePath']
        if (-not $epProp -or [string]::IsNullOrWhiteSpace([string]$epProp.Value)) { continue }
        $r = Resolve-R54EventEvidencePath -Event $e -PathMappings $maps -PackageRoot $rootFull
        if (-not $r.resolved) { $null = $unresolved.Add([string]$e.eventId + ':' + [string]$epProp.Value) }
      }
      & $add 'events.evidencePathsResolvable' $(if ($unresolved.Count -eq 0) { 'PASS' } else { 'FAIL' }) ('unresolved=' + $unresolved.Count + ' ' + (($unresolved | Select-Object -First 5) -join ','))
    }
  }

  $fail = @($checks | Where-Object { $_.state -eq 'FAIL' }).Count
  $insuf = @($checks | Where-Object { $_.state -eq 'INSUFFICIENT_EVIDENCE' }).Count
  $pass = @($checks | Where-Object { $_.state -eq 'PASS' }).Count
  $verdict = if ($fail -gt 0) { 'FAIL' } elseif ($insuf -gt 0) { 'INSUFFICIENT_EVIDENCE' } else { 'PASS' }
  return [pscustomobject]@{ checks = @($checks); verdict = $verdict; passCount = $pass; failCount = $fail; insufficientCount = $insuf }
}

Export-ModuleMember -Function New-R54EventStream, Add-R54AuthoritativeEvent, Add-R54PathMapping, `
  Complete-R54EventStream, Copy-R54DerivedEvents, Resolve-R54EventEvidencePath, `
  Write-R54PackageManifest, Test-R54PackageConsistency, Get-R54PathMappings, Get-R54FileSha256