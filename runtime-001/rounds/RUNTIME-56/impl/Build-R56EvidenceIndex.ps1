#requires -Version 5.1
<#
.SYNOPSIS
  生成 R56 证据索引（SHA256 清单）。

.DESCRIPTION
  对交付物与关键证据逐文件计算 SHA256、字节数、UTC 时间戳，输出 Markdown 表格
  与机器可读 JSON。用于让负责人能独立核对每个结论的原始文件。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$RoundRoot,
  [Parameter(Mandatory)][string]$OutPath,
  [string]$EvidenceRoot = ''
)

$ErrorActionPreference = 'Stop'
$round = [IO.Path]::GetFullPath($RoundRoot)
if (-not $EvidenceRoot) { $EvidenceRoot = 'F:\DSH\tmp\r56-evidence' }
$u8 = New-Object System.Text.UTF8Encoding($false)

function Get-Entry([string]$Path, [string]$Category) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
  try { $fi = Get-Item -LiteralPath $Path -ErrorAction Stop } catch { return $null }
  try { $sha = (Get-FileHash -LiteralPath $fi.FullName -Algorithm SHA256).Hash } catch { return $null }
  return [ordered]@{
    category  = $Category
    path      = $fi.FullName
    bytes     = $fi.Length
    sha256    = $sha
    modifiedUtc = $fi.LastWriteTimeUtc.ToString('o')
  }
}

$entries = New-Object System.Collections.ArrayList

# 1) 交付物（代码 + 测试 + 文档）
foreach ($f in (Get-ChildItem -LiteralPath $round -Recurse -File | Where-Object { $_.FullName -notmatch '\\evidence\\' -and $_.FullName -notmatch '\\review\\' -and $_.Name -notmatch '^RUNTIME-56-EVIDENCE-INDEX\.' } | Sort-Object FullName)) {
  $cat = if ($f.FullName -match '\\tests\\') { 'test' }
         elseif ($f.FullName -match '\\impl\\') { 'impl' }
         elseif ($f.FullName -match '\\deliverables\\') { 'document' }
         else { 'other' }
  $e = Get-Entry -Path $f.FullName -Category $cat
  if ($e) { $null = $entries.Add($e) }
}

# 2) 测试结果证据
foreach ($p in @(
  (Join-Path $EvidenceRoot 'final-workspace\test-output.json'),
  (Join-Path $EvidenceRoot 'final-retry\test-output.json'),
  (Join-Path $round 'evidence\rc-integration\test-output.json')
)) {
  $e = Get-Entry -Path $p -Category 'test-output'
  if ($e) { $null = $entries.Add($e) }
}

# 3) 真实运行证据（每个 main-run 的关键文件）
foreach ($run in (Get-ChildItem -LiteralPath (Join-Path $EvidenceRoot 'main-runs') -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
  foreach ($name in @('main-run-summary.json', 'main-events.jsonl', 'attempt-ledger.json')) {
    $e = Get-Entry -Path (Join-Path $run.FullName $name) -Category ('run:' + $run.Name)
    if ($e) { $null = $entries.Add($e) }
  }
}

# 4) 审查证据
foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $round 'review\evidence') -Recurse -File -ErrorAction SilentlyContinue | Sort-Object FullName)) {
  $e = Get-Entry -Path $f.FullName -Category 'reviewer'
  if ($e) { $null = $entries.Add($e) }
}

# 5) 轮次内 evidence 的关键证据（四套最终结果、自检输出、e2e 汇总、失败运行留证）
$evIn = Join-Path $round 'evidence'
foreach ($rel in @(
  'final\final-workspace\test-output.json',
  'final\final-retry\test-output.json',
  'final\rc-integration-test-output.json',
  'final\selfcheck-run.txt',
  'final\final-integration-FAILED-RUN\test-output.json',
  'final\final-integration-FAILED-RUN\README.md'
)) {
  $e = Get-Entry -Path (Join-Path $evIn $rel) -Category 'round-evidence'
  if ($e) { $null = $entries.Add($e) }
}
# 6) e2e 运行的权威汇总（每个 run 的 summary + events + ledger）
foreach ($run in (Get-ChildItem -LiteralPath (Join-Path $evIn 'e2e-final\main-runs') -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
  foreach ($name in @('main-run-summary.json', 'main-events.jsonl', 'attempt-ledger.json')) {
    $e = Get-Entry -Path (Join-Path $run.FullName $name) -Category ('e2e:' + $run.Name)
    if ($e) { $null = $entries.Add($e) }
  }
}
# ---------------- Markdown ----------------
$sb = New-Object System.Text.StringBuilder
$null = $sb.AppendLine('# RUNTIME-56 证据索引（EVIDENCE-INDEX）')
$null = $sb.AppendLine()
$null = $sb.AppendLine('> 本清单由 `impl/Build-R56EvidenceIndex.ps1` 生成，逐文件给出 SHA256 与字节数。')
$null = $sb.AppendLine('> 复核方式：对任一 `path` 重算 `Get-FileHash -Algorithm SHA256` 应与 `sha256` 一致。')
$null = $sb.AppendLine()
$null = $sb.AppendLine(('生成时间（UTC）：`' + [datetime]::UtcNow.ToString('o') + '`'))
$null = $sb.AppendLine(('条目总数：**' + $entries.Count + '**'))
$null = $sb.AppendLine()

foreach ($grp in ($entries | Group-Object { $_.category } | Sort-Object Name)) {
  $null = $sb.AppendLine(('## ' + $grp.Name))
  $null = $sb.AppendLine()
  $null = $sb.AppendLine('| 文件 | 字节 | SHA256 |')
  $null = $sb.AppendLine('|---|---|---|')
  foreach ($e in $grp.Group) {
    $rel = $e.path
    if ($rel.StartsWith($round, [StringComparison]::OrdinalIgnoreCase)) { $rel = $rel.Substring($round.Length).TrimStart('\', '/') }
    $null = $sb.AppendLine(('| `' + ($rel -replace '\\', '/') + '` | ' + $e.bytes + ' | `' + $e.sha256 + '` |'))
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
  schema = 'r56.evidence-index/1'
  generatedUtc = [datetime]::UtcNow.ToString('o')
  roundRoot = $round
  evidenceRoot = [IO.Path]::GetFullPath($EvidenceRoot)
  entryCount = $entries.Count
  entries = @($entries)
}
[IO.File]::WriteAllText($jsonPath, ($payload | ConvertTo-Json -Depth 6), $u8)

Write-Output ('R56-EVIDENCE-INDEX entries=' + $entries.Count + ' md=' + $sbPath + ' json=' + $jsonPath)