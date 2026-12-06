#requires -Version 5.1
<#
.SYNOPSIS
  RUNTIME-55 冻结交付包构建器。

.DESCRIPTION
  从 RUNTIME-55 轮次目录收集正式交付物（12 份文档 + impl + tests + 选定证据样本 + Reviewer 报告），
  复制到 review-package/，生成：
    * SHA256SUMS          —— 包根相对路径 + sha256（每行 "<sha256>\t<rel>"）
    * PACKAGE-MANIFEST.json —— path/sha256/bytes，entryCount，pathBase=PACKAGE_ROOT_RELATIVE
    * 包外锚 RUNTIME-55-PACKAGE-ANCHOR.sha256 —— 清单自身 SHA256

  排除规则（不混入正式包）：
    - 构建产物本身（review-package 旧内容、清单、锚）
    - 复核者临时副本目录 pkgcopy*/pkg-copy/pkg-clean/repro*/gitblob
    - tasks/ 草稿、*.log 临时日志（保留最终 main-run log 作为证据者除外）
  哈希口径：直接对工作区文件字节计算（R55 的 .gitattributes 对证据目录设 -text 保护原始字节，
  且所有正式文本按 UTF-8 写盘；入库后在干净 clone 上重算一致）。

.PARAMETER RoundRoot
  RUNTIME-55 轮次根目录。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$RoundRoot
)

$ErrorActionPreference = 'Stop'
$round = [System.IO.Path]::GetFullPath($RoundRoot)
$pkg = Join-Path $round 'review-package'

# 清理旧包
if (Test-Path -LiteralPath $pkg) { Remove-Item -LiteralPath $pkg -Recurse -Force }
New-Item -ItemType Directory -Force -Path $pkg | Out-Null

$excludeDirPatterns = @('review-package', 'review-package-*', 'pkgcopy*', 'pkg-copy', 'pkg-clean', 'repro*', 'gitblob')

function Should-ExcludeDir {
  param([string]$Name)
  foreach ($p in $excludeDirPatterns) { if ($Name -like $p) { return $true } }
  return $false
}

# ------- 收集文件清单（相对轮次根） -------
$manifestFiles = New-Object System.Collections.ArrayList

# 1) 顶层交付文档（*.md）+ 根级清单
Get-ChildItem -LiteralPath $round -File -Filter '*.md' | Sort-Object Name | ForEach-Object {
  $null = $manifestFiles.Add($_.FullName)
}
# 2) impl/（全部 .ps1/.psm1）
if (Test-Path (Join-Path $round 'impl')) {
  Get-ChildItem (Join-Path $round 'impl') -Recurse -File | Sort-Object FullName | ForEach-Object {
    if ($_.Extension -in '.ps1', '.psm1') { $null = $manifestFiles.Add($_.FullName) }
  }
}
# 3) tests/（全部 .ps1）
if (Test-Path (Join-Path $round 'tests')) {
  Get-ChildItem (Join-Path $round 'tests') -Recurse -File | Sort-Object FullName | ForEach-Object {
    if ($_.Extension -eq '.ps1') { $null = $manifestFiles.Add($_.FullName) }
  }
}
# 4) evidence/ 关键证据（限定：rc-* 的 test-output.json 与 green/red 输出、main-runs 的 summary+events、
#    rc-permission 的 latest、scenario-* 的 summary）——避免把巨量原始 stdout 全部塞进交付包
$evRoot = Join-Path $round 'evidence'
if (Test-Path $evRoot) {
  $evidenceWanted = @()
  foreach ($d in @('rc-acceptance', 'rc-lifecycle', 'rc-evidence', 'rc-orchestrator', 'rc-dispatch')) {
    $dir = Join-Path $evRoot $d
    if (Test-Path $dir) {
      foreach ($fname in @('test-output.json', 'green-test-output.txt', 'red-test-output.txt')) {
        $fp = Join-Path $dir $fname
        if (Test-Path $fp) { $evidenceWanted += $fp }
      }
    }
  }
  $permLatest = Join-Path $evRoot 'rc-permission\latest-permission-negative.json'
  if (Test-Path $permLatest) { $evidenceWanted += $permLatest }
  # main-runs：只收 main-events.jsonl 与 main-run-summary.json（每 run 两份）
  $mrRoot = Join-Path $evRoot 'main-runs'
  if (Test-Path $mrRoot) {
    Get-ChildItem $mrRoot -Directory | ForEach-Object {
      foreach ($fname in @('main-events.jsonl', 'main-run-summary.json')) {
        $fp = Join-Path $_.FullName $fname
        if (Test-Path $fp) { $evidenceWanted += $fp }
      }
    }
  }
  # scenario-c reviewer 结果
  $scC = Join-Path $evRoot 'scenario-c'
  if (Test-Path $scC) {
    Get-ChildItem $scC -Recurse -File -Include 'reviewer-result.json', 'reviewer-final.txt' | ForEach-Object { $evidenceWanted += $_.FullName }
  }
  foreach ($f in ($evidenceWanted | Sort-Object -Unique)) { $null = $manifestFiles.Add($f) }
}

# ------- 复制到包，保留相对结构 -------
$copied = New-Object System.Collections.ArrayList
foreach ($full in ($manifestFiles | Sort-Object -Unique)) {
  $rel = $full.Substring($round.Length).TrimStart('\', '/')
  $dest = Join-Path $pkg $rel
  $destDir = Split-Path -Parent $dest
  if ($destDir -and -not (Test-Path $destDir)) { New-Item -ItemType Directory -Force -Path $destDir | Out-Null }
  Copy-Item -LiteralPath $full -Destination $dest -Force
  $null = $copied.Add($rel)
}

# ------- 清单 + SHA256SUMS -------
$entries = New-Object System.Collections.ArrayList
$sumLines = New-Object System.Collections.ArrayList
foreach ($rel in ($copied | Sort-Object)) {
  $fp = Join-Path $pkg ($rel -replace '/', '\')
  if (-not (Test-Path -LiteralPath $fp)) { continue }
  $sha = (Get-FileHash -LiteralPath $fp -Algorithm SHA256).Hash
  $bytes = (Get-Item -LiteralPath $fp).Length
  $relSlash = $rel -replace '\\', '/'
  $null = $entries.Add([ordered]@{ path = $relSlash; sha256 = $sha; bytes = $bytes })
  $null = $sumLines.Add("$sha`t$relSlash")
}

$manifest = [ordered]@{
  schema        = 'r55.package-manifest/1'
  packageRoot   = $pkg
  pathBase      = 'PACKAGE_ROOT_RELATIVE'
  builtUtc      = [datetime]::UtcNow.ToString('o')
  entryCount    = $entries.Count
  entries       = @($entries)
  note          = 'paths relative to package root; this manifest is anchored outside the package'
}
$manifestPath = Join-Path $pkg 'PACKAGE-MANIFEST.json'
[System.IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))

$sumPath = Join-Path $pkg 'SHA256SUMS'
[System.IO.File]::WriteAllText($sumPath, (($sumLines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
# 额外在轮次根写一份 SHA256SUMS 作为「交付物 #12」（review-package 是 gitignore 的构建产物，
# 根级副本随交付物入库，内容与包内清单一致）。
$rootSumPath = Join-Path $round 'SHA256SUMS'
[System.IO.File]::WriteAllText($rootSumPath, (($sumLines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))

$manifestSha = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash
$anchorPath = Join-Path $round 'RUNTIME-55-PACKAGE-ANCHOR.sha256'
[System.IO.File]::WriteAllText($anchorPath, "$manifestSha  PACKAGE-MANIFEST.json", (New-Object System.Text.UTF8Encoding($false)))

# 自检
$ok = 0; $bad = 0
foreach ($e in $entries) {
  $fp = Join-Path $pkg ($e.path -replace '/', '\')
  if (-not (Test-Path -LiteralPath $fp)) { $bad++; continue }
  if ((Get-FileHash -LiteralPath $fp -Algorithm SHA256).Hash -eq $e.sha256) { $ok++ } else { $bad++ }
}

Write-Output ('PACKAGE entries=' + $entries.Count + ' verifyOk=' + $ok + ' verifyBad=' + $bad)
Write-Output ('manifestSha=' + $manifestSha)
Write-Output ('anchor=' + $anchorPath)
Write-Output ('sha256sums=' + $sumPath)
