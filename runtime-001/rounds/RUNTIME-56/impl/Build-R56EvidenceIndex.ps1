#requires -Version 5.1
<#
.SYNOPSIS
  生成 R56 证据索引（SHA256 清单）。

.DESCRIPTION
  对交付物与证据逐文件计算 SHA256、字节数、UTC 时间戳，输出 Markdown 表格与机器可读 JSON。

  关键设计（R54/R55 的教训，本轮实测再次踩到）：
    * 清单必须以**入库字节**为准。本仓库的 .gitattributes 对 RUNTIME-56 设了 `-text`，
      即 git 原样保存工作区字节；因此对工作区文件算 SHA256 == 对 blob 算 SHA256。
      若不做 `-text`，eol 规范化会让干净 clone 的字节与清单脱钩
      （本轮实测：clean clone 中 268 条不符、65 条缺失）。
    * 清单只列 **git 已跟踪**的文件（`git ls-files`）。工作区里存在但被 .gitignore 排除的
      文件（如测试夹具的 `work/`、派发器 `_wrap/`）不会进清单，否则"清单里有、clone 里没有"。
    * 清单排除自身（自引用会让哈希永远无法自洽）。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$RoundRoot,
  [Parameter(Mandatory)][string]$OutPath
)

$ErrorActionPreference = 'Stop'
$round = [IO.Path]::GetFullPath($RoundRoot)
$u8 = New-Object System.Text.UTF8Encoding($false)
$selfName = 'RUNTIME-56-EVIDENCE-INDEX'

$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
  $root = (& git -C $round rev-parse --show-toplevel 2>$null | Select-Object -First 1)
} finally { $ErrorActionPreference = $prev }
if ([string]::IsNullOrWhiteSpace($root)) { throw "not a git work tree: $round" }
$root = [IO.Path]::GetFullPath($root.Trim())
$roundRel = $round.Substring($root.Length).TrimStart('\', '/') -replace '\\', '/'

# 只取 git 跟踪的文件（状态为空 = 已入库）
$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
  $tracked = @(& git -C $root ls-files -- $roundRel 2>$null | ForEach-Object { [string]$_ })
} finally { $ErrorActionPreference = $prev }

function Get-Category([string]$relInRound) {
  $r = $relInRound -replace '\\', '/'
  if ($r -match '^tests/') { return 'test' }
  if ($r -match '^impl/') { return 'impl' }
  if ($r -match '^deliverables/') { return 'document' }
  if ($r -match '^review/') { return 'reviewer' }
  if ($r -match '^evidence/') {
    $parts = $r -split '/'
    if ($parts.Length -ge 2) { return ('evidence/' + $parts[1]) }
    return 'evidence'
  }
  return 'other'
}

$entries = New-Object System.Collections.ArrayList
$skipped = 0
foreach ($relPath in ($tracked | Sort-Object)) {
  $full = Join-Path $root ($relPath -replace '/', '\')
  if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { $skipped++; continue }
  $name = Split-Path $full -Leaf
  if ($name -like ($selfName + '.*')) { continue }   # 排除索引自身

  try { $fi = Get-Item -LiteralPath $full -ErrorAction Stop } catch { $skipped++; continue }
  try { $sha = (Get-FileHash -LiteralPath $fi.FullName -Algorithm SHA256 -ErrorAction Stop).Hash } catch { $skipped++; continue }

  $relInRound = $relPath.Substring($roundRel.Length).TrimStart('/')
  $null = $entries.Add([ordered]@{
    category    = (Get-Category $relInRound)
    path        = $fi.FullName
    relPath     = $relInRound
    bytes       = $fi.Length
    sha256      = $sha
    modifiedUtc = $fi.LastWriteTimeUtc.ToString('o')
  })
}

# ---------------- Markdown ----------------
$sb = New-Object System.Text.StringBuilder
$null = $sb.AppendLine('# RUNTIME-56 证据索引（EVIDENCE-INDEX）')
$null = $sb.AppendLine()
$null = $sb.AppendLine('> 本清单由 `impl/Build-R56EvidenceIndex.ps1` 生成，逐文件给出 SHA256 与字节数。')
$null = $sb.AppendLine('> 只列 **git 已跟踪** 的文件；清单排除自身。')
$null = $sb.AppendLine('> 复核方式：对任一被列文件重算 `Get-FileHash -Algorithm SHA256`，应与 `sha256` 一致；')
$null = $sb.AppendLine('> 干净 clone 中同样应一致（.gitattributes 已对 `runtime-001/rounds/RUNTIME-56/**` 设 `-text` 保原始字节）。')
$null = $sb.AppendLine()
$null = $sb.AppendLine(('生成时间（UTC）：`' + [datetime]::UtcNow.ToString('o') + '`'))
$null = $sb.AppendLine(('条目总数：**' + $entries.Count + '**'))
if ($skipped -gt 0) { $null = $sb.AppendLine(('（跳过不可读/不存在的跟踪项：' + $skipped + '）')) }
$null = $sb.AppendLine()

foreach ($grp in ($entries | Group-Object { $_.category } | Sort-Object Name)) {
  $null = $sb.AppendLine(('## ' + $grp.Name))
  $null = $sb.AppendLine()
  $null = $sb.AppendLine('| 文件 | 字节 | SHA256 |')
  $null = $sb.AppendLine('|---|---|---|')
  foreach ($e in $grp.Group) {
    $null = $sb.AppendLine(('| `' + ($e.relPath -replace '\\', '/') + '` | ' + $e.bytes + ' | `' + $e.sha256 + '` |'))
  }
  $null = $sb.AppendLine()
}

$sbPath = [IO.Path]::GetFullPath($OutPath)
$dir = Split-Path -Parent $sbPath
if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
[IO.File]::WriteAllText($sbPath, $sb.ToString(), $u8)

# ---------------- JSON ----------------
$jsonPath = [IO.Path]::ChangeExtension($sbPath, '.json')
$payload = [ordered]@{
  schema       = 'r56.evidence-index/1'
  generatedUtc = [datetime]::UtcNow.ToString('o')
  repoRoot     = $root
  roundRoot    = $round
  entryCount   = $entries.Count
  basis        = 'tracked-files-working-tree-bytes'
  entries      = @($entries)
}
[IO.File]::WriteAllText($jsonPath, ($payload | ConvertTo-Json -Depth 6), $u8)

Write-Output ('R56-EVIDENCE-INDEX entries=' + $entries.Count + ' tracked=' + $tracked.Count + ' skipped=' + $skipped + ' md=' + $sbPath + ' json=' + $jsonPath)